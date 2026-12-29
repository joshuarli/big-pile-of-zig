//! Request-boundary allocation traffic for native statistics tooling.
//!
//! A recorder wraps exactly one chosen Allocator boundary. Only an explicit
//! stage on the current thread records successful requests. This is not a
//! process heap measurement: an arena's backing allocator sees chunk requests,
//! and allocations at other boundaries are invisible. Cross-thread frees debit
//! the freeing thread, saturating at zero. Do not stack recorders to count the
//! same request twice.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;

pub const Traffic = struct {
    live_bytes: usize = 0,
    peak_bytes: usize = 0,
    alloc_count: usize = 0,
    alloc_bytes: usize = 0,
    tracking_active: bool = false,
};

pub const WorkerScope = enum {
    worker_setup,
    par_map_results,
    par_map_item,
    fused_reduce_item,
};

const scope_count = std.enums.values(WorkerScope).len;

pub const ScopeTraffic = struct {
    alloc_count: usize = 0,
    alloc_bytes: usize = 0,

    fn record(self: *ScopeTraffic, size: usize) void {
        self.alloc_count +|= 1;
        self.alloc_bytes +|= size;
    }

    fn add(self: *ScopeTraffic, other: ScopeTraffic) void {
        self.alloc_count +|= other.alloc_count;
        self.alloc_bytes +|= other.alloc_bytes;
    }
};

pub const Sample = struct {
    traffic: Traffic = .{},
    scopes: [scope_count]ScopeTraffic = @splat(.{}),
};

/// Fold real completed worker samples. Do not retain one allocation or a
/// sample list per stage; queue-fed and replenished stages can be unbounded.
/// Call from the owner after joining workers, or protect the aggregate at the
/// collection boundary. Peak thread pressure sums per-stage peaks, not RSS.
pub const WorkerTotals = struct {
    stage_count: usize = 0,
    alloc_count: usize = 0,
    alloc_bytes: usize = 0,
    peak_thread_bytes: usize = 0,
    scopes: [scope_count]ScopeTraffic = @splat(.{}),

    pub fn collect(self: *WorkerTotals, sample: Sample) error{InactiveSample}!void {
        if (!sample.traffic.tracking_active) return error.InactiveSample;
        self.stage_count +|= 1;
        self.alloc_count +|= sample.traffic.alloc_count;
        self.alloc_bytes +|= sample.traffic.alloc_bytes;
        self.peak_thread_bytes +|= sample.traffic.peak_bytes;
        for (&self.scopes, sample.scopes) |*total, scope| total.add(scope);
    }
};

const ThreadState = struct {
    owner: ?*const Recorder = null,
    active: bool = false,
    scope: ?WorkerScope = null,
    sample: Sample = .{},

    fn allocate(self: *ThreadState, size: usize) void {
        const traffic = &self.sample.traffic;
        traffic.alloc_count +|= 1;
        traffic.alloc_bytes +|= size;
        traffic.live_bytes +|= size;
        traffic.peak_bytes = @max(traffic.peak_bytes, traffic.live_bytes);
        if (self.scope) |scope| self.sample.scopes[@backingInt(scope)].record(size);
    }

    fn deallocate(self: *ThreadState, size: usize) void {
        self.sample.traffic.live_bytes -|= size;
    }

    fn reallocate(self: *ThreadState, old: usize, new: usize) void {
        // A successful growth contributes the additional requested bytes.
        // Equal-size successful requests count, as in the reference tracker.
        // A shrink or free reduces the thread balance but is not allocation.
        if (new >= old) self.allocate(new - old) else self.deallocate(old - new);
    }
};

threadlocal var local: ThreadState = .{};

pub const StageError = error{ StageActive, InactiveStage, WrongRecorder };
pub const Balance = enum {
    /// Reset the thread balance for a new independent worker or measurement.
    fresh,
    /// Begin a new phase while retaining the preceding measured live balance.
    continuing,
};

/// The caller owns the backing allocator and keeps this recorder at a stable
/// address until all users (including worker threads) finish. Sharing it across
/// threads is safe only when the backing allocator is itself thread-safe.
/// Install one recorder at an explicit, named native allocation boundary,
/// not a global approximation and not at every nested arena.
pub const Recorder = struct {
    backing: Allocator,

    pub fn allocator(self: *Recorder) Allocator {
        return .{ .ptr = self, .vtable = &vtable };
    }

    pub fn beginStage(self: *Recorder, balance: Balance) StageError!void {
        if (local.active) return error.StageActive;
        if (balance == .continuing and local.owner != self) return error.WrongRecorder;
        const live = if (balance == .continuing) local.sample.traffic.live_bytes else 0;
        local = .{
            .owner = self,
            .active = true,
            .sample = .{ .traffic = .{
                .live_bytes = live,
                .peak_bytes = live,
                .tracking_active = true,
            } },
        };
    }

    pub fn snapshot(self: *Recorder) StageError!Sample {
        try self.requireStage();
        return local.sample;
    }

    pub fn finishStage(self: *Recorder) StageError!Sample {
        const sample = try self.snapshot();
        local.active = false;
        local.scope = null;
        return sample;
    }

    /// Explicitly drop the end-of-phase balance when a recorder's lifetime
    /// ends. Do this on each participating thread; a later fresh stage may
    /// start after a previous owner.
    pub fn clearThread(self: *Recorder) StageError!void {
        if (local.active) return error.StageActive;
        if (local.owner != self) return error.WrongRecorder;
        local = .{};
    }

    /// Returns the previous scope. A caller entering a nested item scope
    /// restores it before finishing the stage, including on early exit.
    pub fn setScope(self: *Recorder, scope: ?WorkerScope) StageError!?WorkerScope {
        try self.requireStage();
        const previous = local.scope;
        local.scope = scope;
        return previous;
    }

    fn requireStage(self: *const Recorder) StageError!void {
        if (!local.active) return error.InactiveStage;
        if (local.owner != self) return error.WrongRecorder;
    }

    fn recording(self: *const Recorder) bool {
        return local.active and local.owner == self;
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: Alignment, address: usize) ?[*]u8 {
        const self: *Recorder = @ptrCast(@alignCast(ctx));
        const memory = self.backing.rawAlloc(len, alignment, address) orelse return null;
        if (self.recording()) local.allocate(len);
        return memory;
    }

    fn resize(ctx: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, address: usize) bool {
        const self: *Recorder = @ptrCast(@alignCast(ctx));
        if (!self.backing.rawResize(memory, alignment, new_len, address)) return false;
        if (self.recording()) local.reallocate(memory.len, new_len);
        return true;
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, address: usize) ?[*]u8 {
        const self: *Recorder = @ptrCast(@alignCast(ctx));
        const moved = self.backing.rawRemap(memory, alignment, new_len, address) orelse return null;
        if (self.recording()) local.reallocate(memory.len, new_len);
        return moved;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: Alignment, address: usize) void {
        const self: *Recorder = @ptrCast(@alignCast(ctx));
        if (self.recording()) local.deallocate(memory.len);
        self.backing.rawFree(memory, alignment, address);
    }

    const vtable: Allocator.VTable = .{
        .alloc = alloc,
        .resize = resize,
        .remap = remap,
        .free = free,
    };
};

test "real growth and shrink account at the forwarded request boundary" {
    const t = std.testing;
    var storage: [512]u8 = undefined;
    var buffer = std.heap.FixedBufferAllocator.init(&storage);
    var recorder: Recorder = .{ .backing = buffer.allocator() };
    const gpa = recorder.allocator();
    const prior = try gpa.alloc(u8, 8);
    try recorder.beginStage(.fresh);
    var bytes = try gpa.alloc(u8, 16);
    @memset(bytes, 0x5a);
    try t.expect(gpa.resize(bytes, 24));
    bytes = bytes.ptr[0..24];
    try t.expect(gpa.resize(bytes, 12));
    bytes = bytes.ptr[0..12];
    bytes = gpa.remap(bytes, 20) orelse return error.TestUnexpectedResult;
    try t.expect(std.mem.allEqual(u8, bytes[0..12], 0x5a));
    gpa.free(prior);
    gpa.free(bytes);
    const sample = try recorder.finishStage();
    try recorder.clearThread();
    try t.expectEqual(Traffic{
        .live_bytes = 0,
        .peak_bytes = 24,
        .alloc_count = 3,
        .alloc_bytes = 32,
        .tracking_active = true,
    }, sample.traffic);
}

test "failed allocator requests never increase the traffic" {
    const t = std.testing;
    var storage: [32]u8 = undefined;
    var buffer = std.heap.FixedBufferAllocator.init(&storage);
    var recorder: Recorder = .{ .backing = buffer.allocator() };
    const gpa = recorder.allocator();
    try recorder.beginStage(.fresh);
    const data = try gpa.alloc(u8, 16);
    try t.expect(!gpa.resize(data, 80));
    try t.expect(gpa.remap(data, 80) == null);
    try t.expectError(error.OutOfMemory, gpa.alloc(u8, 80));
    gpa.free(data);
    const sample = try recorder.finishStage();
    try recorder.clearThread();
    try t.expectEqual(Traffic{ .peak_bytes = 16, .alloc_count = 1, .alloc_bytes = 16, .tracking_active = true }, sample.traffic);
}

test "sequential phases retain only the measured thread balance" {
    const t = std.testing;
    var recorder: Recorder = .{ .backing = t.allocator };
    const gpa = recorder.allocator();
    try recorder.beginStage(.fresh);
    const early = try gpa.alloc(u8, 64);
    const first = try recorder.finishStage();
    try t.expectEqual(Traffic{ .live_bytes = 64, .peak_bytes = 64, .alloc_count = 1, .alloc_bytes = 64, .tracking_active = true }, first.traffic);
    try recorder.beginStage(.continuing);
    const late = try gpa.alloc(u8, 32);
    gpa.free(early);
    const second = try recorder.finishStage();
    gpa.free(late);
    try recorder.clearThread();
    try t.expectEqual(Traffic{ .live_bytes = 32, .peak_bytes = 96, .alloc_count = 1, .alloc_bytes = 32, .tracking_active = true }, second.traffic);
}

test "only one recorder owns a thread stage; nested scopes preserve attribution" {
    const t = std.testing;
    var left: Recorder = .{ .backing = t.allocator };
    var right: Recorder = .{ .backing = t.allocator };
    try t.expectError(error.WrongRecorder, left.beginStage(.continuing));
    try left.beginStage(.fresh);
    try t.expectError(error.StageActive, right.beginStage(.fresh));
    try t.expectError(error.WrongRecorder, right.snapshot());
    const other = try right.allocator().alloc(u8, 8);
    right.allocator().free(other);
    const a = left.allocator();
    const none_before = try left.setScope(.worker_setup);
    try t.expect(none_before == null);
    const setup = try a.alloc(u8, 10);
    const outer = try left.setScope(.par_map_item);
    try t.expectEqual(WorkerScope.worker_setup, outer.?);
    const item = try a.alloc(u8, 20);
    _ = try left.setScope(outer);
    const more = try a.alloc(u8, 30);
    a.free(setup);
    a.free(item);
    a.free(more);
    const sample = try left.finishStage();
    try left.clearThread();
    try t.expectEqual(Traffic{ .peak_bytes = 60, .alloc_count = 3, .alloc_bytes = 60, .tracking_active = true }, sample.traffic);
    try t.expectEqual(ScopeTraffic{ .alloc_count = 2, .alloc_bytes = 40 }, sample.scopes[@backingInt(WorkerScope.worker_setup)]);
    try t.expectEqual(ScopeTraffic{ .alloc_count = 1, .alloc_bytes = 20 }, sample.scopes[@backingInt(WorkerScope.par_map_item)]);
}

const CrossThread = struct {
    recorder: *Recorder,
    parent_bytes: []u8,
    observed: ?Sample = null,

    fn work(self: *CrossThread) void {
        const r = self.recorder;
        const a = r.allocator();
        r.beginStage(.fresh) catch unreachable;
        _ = r.setScope(.worker_setup) catch unreachable;
        const first = a.alloc(u8, 32) catch unreachable;
        // The free debits this stage, not the source thread. This is why
        // these counters must never be described as concurrent-live memory.
        a.free(self.parent_bytes);
        _ = r.setScope(.par_map_item) catch unreachable;
        const second = a.alloc(u8, 16) catch unreachable;
        a.free(first);
        a.free(second);
        self.observed = r.finishStage() catch unreachable;
        r.clearThread() catch unreachable;
    }
};

test "cross-thread free saturates the freeing thread, and stages aggregate only actual samples" {
    const t = std.testing;
    var recorder: Recorder = .{ .backing = std.heap.page_allocator };
    try recorder.beginStage(.fresh);
    const bytes = try recorder.allocator().alloc(u8, 64);
    var worker: CrossThread = .{ .recorder = &recorder, .parent_bytes = bytes };
    const thread = try std.Thread.spawn(.{}, CrossThread.work, .{&worker});
    thread.join();
    const owner = try recorder.finishStage();
    try recorder.clearThread();
    const sample = worker.observed orelse return error.TestUnexpectedResult;
    try t.expectEqual(Traffic{ .live_bytes = 64, .peak_bytes = 64, .alloc_count = 1, .alloc_bytes = 64, .tracking_active = true }, owner.traffic);
    try t.expectEqual(Traffic{ .peak_bytes = 32, .alloc_count = 2, .alloc_bytes = 48, .tracking_active = true }, sample.traffic);
    var total: WorkerTotals = .{};
    try t.expectError(error.InactiveSample, total.collect(.{}));
    for (0..8192) |_| try total.collect(sample);
    try t.expectEqual(@as(usize, 8192), total.stage_count);
    try t.expectEqual(@as(usize, 8192 * 2), total.alloc_count);
    try t.expectEqual(@as(usize, 8192 * 48), total.alloc_bytes);
    try t.expectEqual(@as(usize, 8192 * 32), total.peak_thread_bytes);
    try t.expectEqual(ScopeTraffic{ .alloc_count = 8192, .alloc_bytes = 8192 * 16 }, total.scopes[@backingInt(WorkerScope.par_map_item)]);
}

test "allocation traffic and worker totals saturate rather than wrap" {
    const t = std.testing;
    const saturated = std.math.maxInt(usize);
    var state: ThreadState = .{
        .scope = .fused_reduce_item,
        .sample = .{
            .traffic = .{ .live_bytes = saturated - 1, .peak_bytes = saturated - 1, .alloc_count = saturated - 1, .alloc_bytes = saturated - 1, .tracking_active = true },
            .scopes = @splat(.{ .alloc_count = saturated - 1, .alloc_bytes = saturated - 1 }),
        },
    };
    state.allocate(3);
    state.allocate(3);
    try t.expectEqual(saturated, state.sample.traffic.live_bytes);
    try t.expectEqual(saturated, state.sample.traffic.alloc_count);
    try t.expectEqual(saturated, state.sample.traffic.alloc_bytes);
    var total: WorkerTotals = .{ .stage_count = saturated - 1 };
    try total.collect(state.sample);
    try total.collect(state.sample);
    try t.expectEqual(saturated, total.stage_count);
    try t.expectEqual(saturated, total.alloc_count);
    try t.expectEqual(saturated, total.alloc_bytes);
    try t.expectEqual(saturated, total.peak_thread_bytes);
    try t.expectEqual(saturated, total.scopes[@backingInt(WorkerScope.fused_reduce_item)].alloc_bytes);
}
