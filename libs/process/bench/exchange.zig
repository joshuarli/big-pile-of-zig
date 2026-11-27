//! Concurrent exchange and capture cost on zio's `Io`.
//!
//! Each workload runs `rounds` batches of `concurrency` exchanges as tasks in
//! one `Io.Group` on a single-executor zio runtime, the configuration the M1
//! supervisor consumer uses. It reports the parent's wall time, CPU time and
//! context switches from `getrusage(RUSAGE_SELF)` and the allocator's total
//! and peak live bytes, so the numbers exclude the children's own work.
const std = @import("std");
const process = @import("process");
const zio = @import("zio");

const c = std.c;

const Ledger = struct {
    backing: std.mem.Allocator,
    mutex: std.atomic.Mutex = .unlocked,
    live: usize = 0,
    peak: usize = 0,
    total: usize = 0,
    count: usize = 0,

    fn allocator(self: *Ledger) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    fn lock(self: *Ledger) void {
        while (!self.mutex.tryLock()) std.atomic.spinLoopHint();
    }

    fn grow(self: *Ledger, bytes: usize) void {
        self.lock();
        defer self.mutex.unlock();
        self.live += bytes;
        self.total += bytes;
        self.count += 1;
        self.peak = @max(self.peak, self.live);
    }

    fn shrink(self: *Ledger, bytes: usize) void {
        self.lock();
        defer self.mutex.unlock();
        self.live -= bytes;
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret: usize) ?[*]u8 {
        const self: *Ledger = @ptrCast(@alignCast(ctx));
        const ptr = self.backing.rawAlloc(len, alignment, ret) orelse return null;
        self.grow(len);
        return ptr;
    }

    fn resize(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret: usize) bool {
        const self: *Ledger = @ptrCast(@alignCast(ctx));
        if (!self.backing.rawResize(memory, alignment, new_len, ret)) return false;
        if (new_len > memory.len) self.grow(new_len - memory.len) else self.shrink(memory.len - new_len);
        return true;
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret: usize) ?[*]u8 {
        const self: *Ledger = @ptrCast(@alignCast(ctx));
        const ptr = self.backing.rawRemap(memory, alignment, new_len, ret) orelse return null;
        if (new_len > memory.len) self.grow(new_len - memory.len) else self.shrink(memory.len - new_len);
        return ptr;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret: usize) void {
        const self: *Ledger = @ptrCast(@alignCast(ctx));
        self.backing.rawFree(memory, alignment, ret);
        self.shrink(memory.len);
    }
};

const Workload = struct {
    name: []const u8,
    argv: []const []const u8,
    input_bytes: usize,
    expect_stdout: usize,
    concurrency: usize,
    rounds: usize,
};

const workloads = [_]Workload{
    .{ .name = "cat-1MiB-x16", .argv = &.{"cat"}, .input_bytes = 1 << 20, .expect_stdout = 1 << 20, .concurrency = 16, .rounds = 8 },
    .{ .name = "cat-64KiB-x64", .argv = &.{"cat"}, .input_bytes = 64 << 10, .expect_stdout = 64 << 10, .concurrency = 64, .rounds = 8 },
    .{ .name = "idle-200ms-x16", .argv = &.{ "sleep", "0.2" }, .input_bytes = 0, .expect_stdout = 0, .concurrency = 16, .rounds = 4 },
    .{ .name = "true-x64", .argv = &.{"true"}, .input_bytes = 0, .expect_stdout = 0, .concurrency = 64, .rounds = 8 },
};

const Task = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    workload: *const Workload,
    input: []const u8,
    failure: ?anyerror = null,

    fn run(self: *Task) void {
        self.exchange() catch |err| {
            self.failure = err;
        };
    }

    fn exchange(self: *Task) !void {
        const has_input = self.workload.input_bytes != 0;
        var child = try process.Child.spawn(self.gpa, self.io, .{
            .argv = self.workload.argv,
            .stdin = if (has_input) .pipe else .ignore,
            .stdout = .pipe,
            .stderr = .pipe,
        });
        defer child.deinit(self.io);
        const options: process.CollectOptions = .{ .timeout = .{ .duration = .{ .raw = .fromSeconds(30), .clock = .awake } } };
        var output = if (has_input)
            try child.exchange(self.gpa, self.io, self.input, options)
        else
            try child.output(self.gpa, self.io, options);
        defer output.deinit(self.gpa);
        if (!output.succeeded()) return error.ChildFailed;
        if (output.stdout.len != self.workload.expect_stdout) return error.ShortOutput;
    }
};

fn usage() c.rusage {
    var value: c.rusage = undefined;
    _ = c.getrusage(c.rusage.SELF, &value);
    return value;
}

fn micros(t: c.timeval) i64 {
    return @as(i64, t.sec) * std.time.us_per_s + t.usec;
}

pub fn main(init: std.process.Init) !void {
    var ledger: Ledger = .{ .backing = std.heap.smp_allocator };
    const gpa = ledger.allocator();
    var runtime = try zio.Runtime.init(std.heap.smp_allocator, .{});
    defer runtime.deinit();
    const io = runtime.io();
    _ = init;

    const input = try std.heap.smp_allocator.alloc(u8, 1 << 20);
    defer std.heap.smp_allocator.free(input);
    for (input, 0..) |*byte, index| byte.* = @truncate(index *% 131);

    var stdout_buffer: [1024]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buffer);
    const out = &stdout_writer.interface;
    try out.print("{s:<16} {s:>9} {s:>9} {s:>9} {s:>8} {s:>8} {s:>12} {s:>12}\n", .{ "workload", "wall_ms", "user_ms", "sys_ms", "vcsw", "ivcsw", "alloc_KiB", "peak_KiB" });

    for (&workloads) |*workload| {
        const tasks = try std.heap.smp_allocator.alloc(Task, workload.concurrency);
        defer std.heap.smp_allocator.free(tasks);
        ledger.total = 0;
        ledger.peak = ledger.live;
        const before = usage();
        const started = std.Io.Clock.Timestamp.now(io, .awake).raw.nanoseconds;
        for (0..workload.rounds) |_| {
            var group: std.Io.Group = .init;
            for (tasks) |*task| {
                task.* = .{ .gpa = gpa, .io = io, .workload = workload, .input = input[0..workload.input_bytes] };
                group.async(io, Task.run, .{task});
            }
            try group.await(io);
            for (tasks) |task| if (task.failure) |err| return err;
        }
        const elapsed = std.Io.Clock.Timestamp.now(io, .awake).raw.nanoseconds - started;
        const after = usage();
        try out.print("{s:<16} {d:>9.1} {d:>9.1} {d:>9.1} {d:>8} {d:>8} {d:>12} {d:>12}\n", .{
            workload.name,
            @as(f64, @floatFromInt(elapsed)) / std.time.ns_per_ms,
            @as(f64, @floatFromInt(micros(after.utime) - micros(before.utime))) / 1000,
            @as(f64, @floatFromInt(micros(after.stime) - micros(before.stime))) / 1000,
            @as(u64, @intCast(after.nvcsw - before.nvcsw)),
            @as(u64, @intCast(after.nivcsw - before.nivcsw)),
            ledger.total / 1024,
            ledger.peak / 1024,
        });
        try out.flush();
    }
}
