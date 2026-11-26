//! Verification jobs whose completion survives caller abandonment.
//!
//! Ported from `pedronaugusto/cloak@cd72aa7` `src/services/Job.zig`, together
//! with its owned-input and charge model from `OwnedRequest.zig`, `Path.zig`
//! and `Budget.zig`. The caller and the executor each hold one handle. The
//! executor always runs and reaps its handle, even after the caller abandons;
//! a result produced after abandonment is freed outside the shared lock.
//! Deadlines and abandonment belong to the caller, not to this module.

const std = @import("std");
const secltrust = @import("secltrust.zig");
const Lock = @import("lock.zig").Lock;

pub const Error = secltrust.Error || std.mem.Allocator.Error || error{
    OutOfMemory,
    ServiceLimit,
    ServiceBusy,
    ServiceExecutorRequired,
    ServicePending,
    ServiceAbandoned,
    ServiceAcknowledged,
    WrongVerificationRequest,
};

pub const SubmitError = error{ ServiceBusy, ServiceExecutorRequired };

pub const Budget = struct {
    mutex: Lock = .{},
    max_jobs: usize = 64,
    max_bytes: usize = 8 * 1024 * 1024,
    jobs: usize = 0,
    bytes: usize = 0,

    pub const Counts = struct { jobs: usize, bytes: usize };

    pub fn counts(budget: *Budget) Counts {
        budget.mutex.lock();
        defer budget.mutex.unlock();
        return .{ .jobs = budget.jobs, .bytes = budget.bytes };
    }

    fn reserve(budget: *Budget, bytes: usize) Error!Charge {
        budget.mutex.lock();
        defer budget.mutex.unlock();
        if (budget.jobs >= budget.max_jobs or bytes > budget.max_bytes -| budget.bytes)
            return error.ServiceLimit;
        budget.jobs += 1;
        budget.bytes += bytes;
        return .{ .budget = budget, .bytes = bytes };
    }
};

const Charge = struct {
    budget: *Budget,
    bytes: usize,

    fn release(charge: Charge) void {
        charge.budget.mutex.lock();
        defer charge.budget.mutex.unlock();
        charge.budget.jobs -= 1;
        charge.budget.bytes -= charge.bytes;
    }
};

pub const Executor = struct {
    /// Success transfers a retained handle. The executor must run and deinit
    /// it, including during shutdown, and never stores a caller pointer.
    submit: *const fn (executor: *Executor, job: Job) SubmitError!void,
};

pub const Options = struct {
    executor: ?*Executor = null,
    budget: *Budget,
};

pub const Input = struct {
    chain: []const []const u8,
    hostname: ?[]const u8 = null,
    anchors: []const []const u8 = &.{},
    validation_time: i64,
    limits: secltrust.Limits = .{},
};

const Owned = struct {
    alloc: std.mem.Allocator,
    storage: []align(@alignOf(usize)) u8,
    chain: []const []const u8,
    hostname: ?[]const u8,
    anchors: []const []const u8,
    validation_time: i64,
    limits: secltrust.Limits,
    digest: [32]u8,

    fn add(a: usize, b: usize) Error!usize {
        return std.math.add(usize, a, b) catch error.ServiceLimit;
    }

    fn byteSize(input: Input) Error!usize {
        var total: usize = @sizeOf([]const u8) * 3;
        for (input.chain) |cert| total = try add(total, try add(cert.len, @alignOf(usize)));
        for (input.anchors) |anchor| total = try add(total, try add(anchor.len, @alignOf(usize)));
        if (input.hostname) |name| total = try add(total, try add(name.len, @alignOf(usize)));
        return total;
    }

    fn init(alloc: std.mem.Allocator, input: Input) Error!Owned {
        const storage = try alloc.alignedAlloc(u8, .of(usize), try byteSize(input));
        errdefer alloc.free(storage);
        var fixed = std.heap.FixedBufferAllocator.init(storage);
        const arena = fixed.allocator();
        const chain = try copySlices(arena, input.chain);
        const anchors = try copySlices(arena, input.anchors);
        const hostname: ?[]const u8 = if (input.hostname) |name| try arena.dupe(u8, name) else null;
        var owned = Owned{
            .alloc = alloc,
            .storage = storage,
            .chain = chain,
            .hostname = hostname,
            .anchors = anchors,
            .validation_time = input.validation_time,
            .limits = input.limits,
            .digest = undefined,
        };
        owned.digest = try digestOf(&owned);
        return owned;
    }

    fn copySlices(alloc: std.mem.Allocator, input: []const []const u8) Error![]const []const u8 {
        const copies = try alloc.alloc([]const u8, input.len);
        for (input, copies) |bytes, *copy| copy.* = try alloc.dupe(u8, bytes);
        return copies;
    }

    fn request(owned: *const Owned) secltrust.Request {
        return .{
            .chain = owned.chain,
            .hostname = owned.hostname,
            .anchors = owned.anchors,
            .validation_time = owned.validation_time,
            .limits = owned.limits,
        };
    }

    fn deinit(owned: *Owned) void {
        owned.alloc.free(owned.storage);
        owned.* = undefined;
    }
};

fn digestOf(owned: *const Owned) Error![32]u8 {
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    const parts = [_][]const []const u8{ owned.chain, owned.anchors };
    for (parts) |list| {
        var length: [8]u8 = undefined;
        std.mem.writeInt(u64, &length, @intCast(list.len), .little);
        hasher.update(&length);
        for (list) |bytes| {
            std.mem.writeInt(u64, &length, @intCast(bytes.len), .little);
            hasher.update(&length);
            hasher.update(bytes);
        }
    }
    var length: [8]u8 = undefined;
    if (owned.hostname) |name| {
        std.mem.writeInt(u64, &length, @intCast(name.len), .little);
        hasher.update(&length);
        hasher.update(name);
    } else {
        std.mem.writeInt(u64, &length, std.math.maxInt(u64), .little);
        hasher.update(&length);
    }
    var time: [8]u8 = undefined;
    std.mem.writeInt(i64, &time, owned.validation_time, .little);
    hasher.update(&time);
    std.mem.writeInt(u64, &length, @intCast(owned.limits.certificates), .little);
    hasher.update(&length);
    std.mem.writeInt(u64, &length, @intCast(owned.limits.depth), .little);
    hasher.update(&length);
    std.mem.writeInt(u64, &length, @intCast(owned.limits.receipt_bytes), .little);
    hasher.update(&length);
    return hasher.finalResult();
}

const Phase = enum { pending, running, ready, abandoned, acknowledged };

const Outcome = union(enum) {
    path: secltrust.Result,
    refused: secltrust.Error,

    fn deinit(outcome: *Outcome) void {
        switch (outcome.*) {
            .path => |*path| path.deinit(),
            .refused => {},
        }
        outcome.* = undefined;
    }
};

const State = struct {
    mutex: Lock = .{},
    refs: std.atomic.Value(usize) = .init(1),
    alloc: std.mem.Allocator,
    charge: Charge,
    inputs: Owned,
    phase: Phase = .pending,
    result: ?Outcome = null,
};

const Handle = struct {
    state: *State,

    fn retain(handle: Handle) Handle {
        _ = handle.state.refs.fetchAdd(1, .monotonic);
        return handle;
    }

    fn release(handle: Handle) void {
        if (handle.state.refs.fetchSub(1, .acq_rel) != 1) return;
        const state = handle.state;
        state.mutex.lock();
        if (state.phase == .running) @panic("trust job released while running");
        var detached = state.result;
        state.result = null;
        state.mutex.unlock();
        if (detached) |*result| result.deinit();
        state.inputs.deinit();
        state.charge.release();
        state.alloc.destroy(state);
    }
};

pub const Job = struct {
    handle: Handle,

    pub fn init(alloc: std.mem.Allocator, input: Input, options: Options) Error!Job {
        if (input.chain.len == 0 or input.chain.len > input.limits.certificates)
            return error.ServiceLimit;
        const charge = try options.budget.reserve(try Owned.byteSize(input));
        errdefer charge.release();
        var inputs = try Owned.init(alloc, input);
        errdefer inputs.deinit();
        const state = try alloc.create(State);
        errdefer alloc.destroy(state);
        state.* = .{
            .alloc = alloc,
            .charge = charge,
            .inputs = inputs,
        };
        const job: Job = .{ .handle = .{ .state = state } };
        if (options.executor) |executor| {
            const handed = job.handle.retain();
            executor.submit(executor, .{ .handle = handed }) catch |err| {
                const handed_handle: Handle = .{ .state = handed.state };
                handed_handle.release();
                job.deinit();
                return err;
            };
        } else {
            job.run();
        }
        return job;
    }

    pub fn run(job: Job) void {
        @setRuntimeSafety(true);
        const state = job.handle.state;
        state.mutex.lock();
        if (state.phase == .abandoned) {
            state.mutex.unlock();
            return;
        }
        if (state.phase != .pending) @panic("trust job executed twice");
        state.phase = .running;
        state.mutex.unlock();

        const outcome: Outcome = if (secltrust.evaluate(state.alloc, state.inputs.request())) |path|
            .{ .path = path }
        else |err|
            .{ .refused = err };

        state.mutex.lock();
        const abandoned = state.phase == .abandoned;
        if (!abandoned) {
            state.result = outcome;
            state.phase = .ready;
        }
        state.mutex.unlock();
        // Freeing the chain may block or reenter, so it runs after the lease.
        if (abandoned) {
            var detached = outcome;
            detached.deinit();
        }
    }

    pub fn abandon(job: Job) void {
        @setRuntimeSafety(true);
        const state = job.handle.state;
        state.mutex.lock();
        if (state.phase == .acknowledged) {
            state.mutex.unlock();
            return;
        }
        state.phase = .abandoned;
        var detached = state.result;
        state.result = null;
        state.mutex.unlock();
        if (detached) |*result| result.deinit();
    }

    pub fn take(job: Job, input: Input) Error!secltrust.Result {
        @setRuntimeSafety(true);
        const state = job.handle.state;
        state.mutex.lock();
        const phase = state.phase;
        state.mutex.unlock();
        try ready(phase);
        const expected = state.inputs.digest;
        var supplied = Owned{
            .alloc = state.alloc,
            .storage = undefined,
            .chain = input.chain,
            .hostname = input.hostname,
            .anchors = input.anchors,
            .validation_time = input.validation_time,
            .limits = input.limits,
            .digest = undefined,
        };
        supplied.digest = try digestOf(&supplied);
        if (!std.mem.eql(u8, &expected, &supplied.digest)) return error.WrongVerificationRequest;
        state.mutex.lock();
        defer state.mutex.unlock();
        try ready(state.phase);
        const result = state.result orelse return error.ServicePending;
        state.result = null;
        state.phase = .acknowledged;
        return switch (result) {
            .path => |path| path,
            .refused => |err| err,
        };
    }

    pub fn deinit(job: Job) void {
        job.handle.release();
    }
};

fn ready(phase: Phase) Error!void {
    return switch (phase) {
        .pending, .running => error.ServicePending,
        .abandoned => error.ServiceAbandoned,
        .acknowledged => error.ServiceAcknowledged,
        .ready => {},
    };
}
