const std = @import("std");

const process = @import("process");
const zio = @import("zio");
const testing = std.testing;
const c = std.c;
const posix = std.posix;

fn timeout(ms: u64) std.Io.Timeout {
    return .{ .duration = .{ .raw = .fromMilliseconds(@intCast(ms)), .clock = .awake } };
}

var signal_calls: std.atomic.Value(u32) = .init(0);

fn countingKill(pid: process.Pid, number: process.Signal) bool {
    _ = number;
    _ = signal_calls.fetchAdd(1, .monotonic);
    _ = c.kill(pid, posix.SIG.KILL);
    return true;
}

fn waitBoth(child: *process.Child, results: *[2]?process.Term) void {
    const io = testing.io;
    results[0] = child.status.wait(io, timeout(5000)) catch null;
}

test "every reaper defers to one status owner and sees the same term" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "sleep 0.05; exit 4" },
    });
    defer child.deinit(io);

    var results: [2]?process.Term = .{ null, null };
    var group: std.Io.Group = .init;
    group.async(io, waitBoth, .{ &child, &results });
    const direct = try child.wait(io, timeout(5000));
    try group.await(io);
    try testing.expectEqual(process.Term{ .exited = 4 }, direct.?);
    try testing.expectEqual(process.Term{ .exited = 4 }, results[0].?);
    try testing.expect(child.status.isReaped());
    try testing.expectEqual(process.Term{ .exited = 4 }, child.status.reapedTerm().?);
}

test "cancellation never signals a reaped PID" {
    const io = testing.io;
    signal_calls.store(0, .monotonic);
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{"true"},
    });
    defer child.deinit(io);
    child.status.signal_fn = countingKill;

    try testing.expectEqual(process.Term{ .exited = 0 }, (try child.wait(io, timeout(5000))).?);
    const before = signal_calls.load(.monotonic);

    try testing.expect(!child.signal(@intFromEnum(posix.SIG.TERM)));
    try testing.expect(!child.signalGroup(@intFromEnum(posix.SIG.TERM)));
    _ = try child.cancel(io, .fromMilliseconds(10));
    _ = try child.cancelGroup(io, .fromMilliseconds(10));
    try testing.expectEqual(before, signal_calls.load(.monotonic));

    var victim = try process.Child.spawn(testing.allocator, io, .{ .argv = &.{ "/bin/sh", "-c", "sleep 5" } });
    defer victim.deinit(io);
    child.status.pid = victim.status.pid;
    child.status.pgid = victim.status.pgid;
    try testing.expect(!child.signal(@intFromEnum(posix.SIG.KILL)));
    try testing.expectEqual(before, signal_calls.load(.monotonic));
    try testing.expect(!victim.status.isReaped());
    try testing.expectEqual(@as(process.Term, .{ .signal = @intFromEnum(posix.SIG.TERM) }), (try victim.status.cancel(io, .fromMilliseconds(50))).?);
}

test "stop notification is published without consuming the final status" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "kill -STOP $$; sleep 1; exit 9" },
    });
    defer child.deinit(io);

    var stopped = false;
    for (0..250) |_| {
        _ = child.status.reap();
        if (child.status.lastNotification()) |notification| {
            try testing.expectEqual(process.Term{ .stopped = @intFromEnum(posix.SIG.STOP) }, notification);
            stopped = true;
            break;
        }
        try io.sleep(.fromMilliseconds(4), .awake);
    }
    try testing.expect(stopped);
    try testing.expect(!child.status.isReaped());
    try testing.expect(child.signal(@intFromEnum(posix.SIG.CONT)));
    try testing.expectEqual(process.Term{ .exited = 9 }, (try child.wait(io, timeout(5000))).?);
}

test "process runs on zio's Io" {
    var runtime = try zio.Runtime.init(testing.allocator, .{});
    defer runtime.deinit();
    const io = runtime.io();
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "printf zio; exit 5" },
    });
    defer child.deinit(io);
    var output = try child.output(testing.allocator, io, .{ .timeout = timeout(5000) });
    defer output.deinit(testing.allocator);
    try testing.expectEqual(process.Term{ .exited = 5 }, output.term);
    try testing.expectEqualStrings("zio", output.stdout);
}

test "terminal mask helpers restore the caller mask" {
    const before = process.job.SignalMask.empty().adding(@intFromEnum(posix.SIG.TTOU)) catch unreachable;
    const previous = before.apply(posix.SIG.BLOCK);
    defer process.job.SignalMask.restore(previous);
    try testing.expect(std.posix.sigismember(&before.set, .TTOU));
    try testing.expect(!std.posix.sigismember(&previous.set, .TTOU));
}
