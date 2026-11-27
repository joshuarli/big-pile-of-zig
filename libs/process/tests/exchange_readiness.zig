//! Readiness-driven exchange: every pipe at once, exact capture limits,
//! descendant-held outputs, allocation failure and repeated settle cycles.
//! Scenarios adapted from Bun `test/js/bun/spawn/` at `cf13671` (see
//! `docs/bun-supplement.md`); the assertions follow XSH's process contract.
const std = @import("std");

const process = @import("process");
const zio = @import("zio");
const testing = std.testing;
const c = std.c;
const posix = std.posix;

fn timeout(ms: u64) std.Io.Timeout {
    return .{ .duration = .{ .raw = .fromMilliseconds(@intCast(ms)), .clock = .awake } };
}

fn bulk(gpa: std.mem.Allocator, len: usize) ![]u8 {
    const bytes = try gpa.alloc(u8, len);
    for (bytes, 0..) |*byte, index| byte.* = @truncate(index *% 131 +% index / 251);
    return bytes;
}

fn openFdCount() usize {
    var count: usize = 0;
    for (0..512) |index| {
        if (c.fcntl(@intCast(index), c.F.GETFD) >= 0) count += 1;
    }
    return count;
}

fn noUnreapedChildren() bool {
    var raw: c_int = 0;
    const flags: c_int = @intCast(c.W.NOHANG);
    return c.waitpid(-1, &raw, flags) < 0 and c.errno(@as(c_int, -1)) == .CHILD;
}

/// Wakes from a timer of `ms` started with the measured operation and returns
/// when it woke. A virtualized host can deliver every timer late by more than
/// the cleanup budget, so the budget is measured from this reference wake-up.
fn referenceWake(io: std.Io, ms: u64) std.Io.Cancelable!i96 {
    try io.sleep(.fromMilliseconds(@intCast(ms)), .awake);
    return std.Io.Clock.awake.now(io).nanoseconds;
}

fn spawnShell(io: std.Io, script: []const u8, stdin: process.Stream) !process.Child {
    return process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", script },
        .stdin = stdin,
        .stdout = .pipe,
        .stderr = .pipe,
    });
}

fn teeAllPipes(io: std.Io) !void {
    const input = try bulk(testing.allocator, 1 << 20);
    defer testing.allocator.free(input);
    var child = try spawnShell(io, "tee /dev/stderr", .pipe);
    defer child.deinit(io);
    var output = try child.exchange(testing.allocator, io, input, .{ .timeout = timeout(15000) });
    defer output.deinit(testing.allocator);
    try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
    try testing.expect(!output.timed_out);
    try testing.expectEqualSlices(u8, input, output.stdout);
    try testing.expectEqualSlices(u8, input, output.stderr);
}

test "stdin, stdout and stderr all past pipe capacity complete together" {
    try teeAllPipes(testing.io);
    var runtime = try zio.Runtime.init(testing.allocator, .{});
    defer runtime.deinit();
    try teeAllPipes(runtime.io());
}

test "exactly max_bytes is kept without truncation and one more byte truncates" {
    const io = testing.io;
    for ([_]struct { script: []const u8, stderr: bool }{
        .{ .script = "head -c 4096 /dev/zero", .stderr = false },
        .{ .script = "head -c 4096 /dev/zero >&2", .stderr = true },
    }) |case| {
        for ([_]usize{ 4096, 4095, 0 }) |limit| {
            var child = try spawnShell(io, case.script, .ignore);
            defer child.deinit(io);
            var output = try child.output(testing.allocator, io, .{ .max_bytes = limit, .timeout = timeout(5000) });
            defer output.deinit(testing.allocator);
            const kept = if (case.stderr) output.stderr else output.stdout;
            const truncated = if (case.stderr) output.stderr_truncated else output.stdout_truncated;
            try testing.expectEqual(limit, kept.len);
            try testing.expectEqual(limit < 4096, truncated);
            try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
        }
    }
}

test "a child that exits after reading a prefix abandons the rest of the input" {
    const io = testing.io;
    const input = try bulk(testing.allocator, 1 << 20);
    defer testing.allocator.free(input);
    var child = try spawnShell(io, "head -c 10", .pipe);
    defer child.deinit(io);
    var output = try child.exchange(testing.allocator, io, input, .{ .timeout = timeout(5000) });
    defer output.deinit(testing.allocator);
    try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
    try testing.expect(!output.timed_out);
    try testing.expectEqualSlices(u8, input[0..10], output.stdout);
}

test "a descendant holding stdout ends capture at the deadline after the child was reaped" {
    const io = testing.io;
    var child = try spawnShell(io, "sleep 30 & echo held", .ignore);
    defer {
        _ = child.status.cancelGroup(io, .fromMilliseconds(100)) catch {};
        child.deinit(io);
    }
    try testing.expectEqual(process.Term{ .exited = 0 }, (try child.wait(io, timeout(5000))).?);

    const started = std.Io.Clock.awake.now(io).nanoseconds;
    var output = try child.output(testing.allocator, io, .{ .timeout = timeout(150) });
    defer output.deinit(testing.allocator);
    const elapsed: u64 = @intCast(std.Io.Clock.awake.now(io).nanoseconds - started);
    try testing.expect(output.timed_out);
    try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
    try testing.expectEqualStrings("held\n", output.stdout);
    std.debug.print("descendant capture: {d} ms\n", .{elapsed / std.time.ns_per_ms});
    try testing.expect(elapsed < 150 * std.time.ns_per_ms + 100 * std.time.ns_per_ms);
}

test "every allocation failure in an exchange settles descriptors, memory and the child" {
    const io = testing.io;
    const input = try bulk(testing.allocator, 300 * 1024);
    defer testing.allocator.free(input);
    const baseline = openFdCount();
    var fail_index: usize = 0;
    while (true) : (fail_index += 1) {
        try testing.expect(fail_index < 256);
        var child = try spawnShell(io, "cat; head -c 70000 /dev/zero >&2", .pipe);
        var failing_state = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = fail_index });
        const outcome = child.exchange(failing_state.allocator(), io, input, .{ .timeout = timeout(10000) });
        child.deinit(io);
        if (outcome) |result| {
            var output = result;
            defer output.deinit(failing_state.allocator());
            try testing.expect(!failing_state.has_induced_failure);
            try testing.expectEqualSlices(u8, input, output.stdout);
            try testing.expectEqual(@as(usize, 70000), output.stderr.len);
            break;
        } else |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            try testing.expect(failing_state.has_induced_failure);
            try testing.expectEqual(@as(usize, 0), failing_state.allocated_bytes - failing_state.freed_bytes);
        }
        try testing.expectEqual(baseline, openFdCount());
    }
    try testing.expect(fail_index >= 2);
    try testing.expectEqual(baseline, openFdCount());
    try testing.expect(noUnreapedChildren());
}

const Cycle = struct {
    io: std.Io,
    input: []const u8,
    kind: enum { success, timeout, cancel },
    failure: ?anyerror = null,

    fn run(self: *Cycle) void {
        self.exchange() catch |err| {
            self.failure = err;
        };
    }

    fn exchange(self: *Cycle) !void {
        const script = switch (self.kind) {
            .success => "cat",
            .timeout, .cancel => "exec sleep 30",
        };
        var child = try spawnShell(self.io, script, .pipe);
        defer child.deinit(self.io);
        if (self.kind == .cancel) {
            const canceled = try child.cancel(self.io, .fromMilliseconds(500));
            try testing.expect(canceled.? == .signal);
        }
        var output = try child.exchange(testing.allocator, self.io, self.input, .{ .timeout = timeout(if (self.kind == .success) 10000 else 50) });
        defer output.deinit(testing.allocator);
        switch (self.kind) {
            .success => {
                try testing.expect(!output.timed_out);
                try testing.expectEqualSlices(u8, self.input, output.stdout);
            },
            .timeout => try testing.expect(output.timed_out),
            .cancel => {
                try testing.expect(!output.timed_out);
                try testing.expect(output.term == .signal);
            },
        }
    }
};

test "repeated success, timeout and cancel cycles return to the settled state on zio" {
    var runtime = try zio.Runtime.init(testing.allocator, .{});
    defer runtime.deinit();
    const io = runtime.io();
    const input = try bulk(testing.allocator, 256 * 1024);
    defer testing.allocator.free(input);

    const baseline = openFdCount();
    var cycles: [12]Cycle = undefined;
    for (0..4) |_| {
        var group: std.Io.Group = .init;
        for (&cycles, 0..) |*cycle, index| {
            cycle.* = .{ .io = io, .input = input, .kind = @enumFromInt(index % 3) };
            group.async(io, Cycle.run, .{cycle});
        }
        try group.await(io);
        for (cycles) |cycle| if (cycle.failure) |err| return err;
        try testing.expectEqual(baseline, openFdCount());
        try testing.expect(noUnreapedChildren());
    }
}
