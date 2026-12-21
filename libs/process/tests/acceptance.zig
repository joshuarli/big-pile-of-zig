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

test "spawn releases its copied environment and passes it to the child" {
    const io = testing.io;
    var environment: std.process.Environ.Map = .init(testing.allocator);
    defer environment.deinit();
    try environment.put("PROCESS_TEST_VALUE", "present");
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "printf %s \"$PROCESS_TEST_VALUE\"" },
        .environ_map = &environment,
        .stdout = .pipe,
    });
    defer child.deinit(io);
    var output = try child.output(testing.allocator, io, .{ .timeout = timeout(5000) });
    defer output.deinit(testing.allocator);
    try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
    try testing.expectEqualStrings("present", output.stdout);
}

test "environment allocation failures release spawn allocations" {
    const io = testing.io;
    var environment: std.process.Environ.Map = .init(testing.allocator);
    defer environment.deinit();
    const long_value: [16384]u8 = @splat('x');
    try environment.put("PROCESS_TEST_VALUE", &long_value);
    var failing = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = 1 });
    if (process.Child.spawn(failing.allocator(), io, .{
        .argv = &.{ "/bin/sh", "-c", "exit 0" },
        .environ_map = &environment,
    })) |spawned| {
        var child = spawned;
        child.deinit(io);
        return error.TestUnexpectedResult;
    } else |err| {
        try testing.expectEqual(error.OutOfMemory, err);
    }
    try testing.expect(failing.has_induced_failure);
    try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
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

const BlockedExchange = struct {
    io: std.Io,
    child: *process.Child,
    input: []const u8,
    result: ?process.Output = null,
    failure: ?anyerror = null,

    fn run(self: *BlockedExchange) void {
        self.result = self.child.exchange(testing.allocator, self.io, self.input, .{ .timeout = timeout(5000) }) catch |err| {
            self.failure = err;
            return;
        };
    }
};

test "cancellation during blocked input settles the exchange on one status owner" {
    var runtime = try zio.Runtime.init(testing.allocator, .{});
    defer runtime.deinit();
    const io = runtime.io();

    const input = try testing.allocator.alloc(u8, 1 << 20);
    defer testing.allocator.free(input);
    @memset(input, 'x');

    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "sleep", "30" },
        .stdin = .pipe,
        .stdout = .pipe,
        .stderr = .ignore,
    });
    defer child.deinit(io);
    const stdin_fd = child.stdin.?.handle;

    var blocked = BlockedExchange{ .io = io, .child = &child, .input = input };
    var group: std.Io.Group = .init;
    group.async(io, BlockedExchange.run, .{&blocked});

    try io.sleep(.fromMilliseconds(50), .awake);
    const cancelled = try child.cancel(io, .fromMilliseconds(100));
    try testing.expect(cancelled != null);
    try group.await(io);
    try testing.expect(blocked.failure == null);

    var output = blocked.result.?;
    defer output.deinit(testing.allocator);
    try testing.expect(!output.timed_out);
    try testing.expect(output.term == .signal);
    try testing.expectEqual(@as(c_int, -1), c.fcntl(stdin_fd, c.F.GETFD));
    try testing.expect(child.status.isReaped());
}

const CanceledExchange = struct {
    io: std.Io,
    child: *process.Child,
    input: []const u8,
    failure: ?anyerror = null,

    fn run(self: *CanceledExchange) void {
        _ = self.child.exchange(testing.allocator, self.io, self.input, .{}) catch |err| {
            self.failure = err;
        };
    }
};

fn assertTaskCancellationReleasesWriter(argv: []const []const u8, stdout: process.Stream, stderr: process.Stream) !void {
    var runtime = try zio.Runtime.init(testing.allocator, .{});
    defer runtime.deinit();
    const io = runtime.io();

    const input = try testing.allocator.alloc(u8, 1 << 20);
    defer testing.allocator.free(input);
    @memset(input, 'x');

    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = argv,
        .stdin = .pipe,
        .stdout = stdout,
        .stderr = stderr,
    });
    defer child.deinit(io);
    const stdin_fd = child.stdin.?.handle;

    var blocked = CanceledExchange{ .io = io, .child = &child, .input = input };
    var group: std.Io.Group = .init;
    group.async(io, CanceledExchange.run, .{&blocked});
    try io.sleep(.fromMilliseconds(100), .awake);

    const started = std.Io.Clock.Timestamp.now(io, .awake).raw.nanoseconds;
    group.cancel(io);
    const elapsed = std.Io.Clock.Timestamp.now(io, .awake).raw.nanoseconds - started;
    try testing.expect(elapsed < 2 * std.time.ns_per_s);
    try testing.expectEqual(@as(?anyerror, error.Canceled), blocked.failure);
    try testing.expectEqual(@as(c_int, -1), c.fcntl(stdin_fd, c.F.GETFD));
}

test "cancelling the owning task releases a blocked writer after output EOF" {
    try assertTaskCancellationReleasesWriter(
        &.{ "/bin/sh", "-c", "exec 1>&- 2>&-; sleep 30" },
        .pipe,
        .pipe,
    );
}

test "cancelling the owning task releases a blocked writer with uncaptured outputs" {
    try assertTaskCancellationReleasesWriter(&.{ "sleep", "30" }, .ignore, .ignore);
}

test "waiting on a child yields cooperatively to sibling tasks on one executor" {
    var runtime = try zio.Runtime.init(testing.allocator, .{ .executors = .exact(1) });
    defer runtime.deinit();
    const io = runtime.io();

    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "exec sleep 30" },
        .stdout = .ignore,
        .stderr = .ignore,
    });
    defer child.deinit(io);

    const State = struct {
        io: std.Io,
        child: *process.Child,
        term: ?process.Term = null,
        sibling_ran: bool = false,

        fn waiter(self: *@This()) void {
            self.term = self.child.wait(self.io, timeout(5000)) catch null;
        }

        fn signaler(self: *@This()) void {
            self.sibling_ran = true;
            _ = self.child.signalGroup(@intFromEnum(posix.SIG.TERM));
        }
    };

    var state = State{ .io = io, .child = &child };
    var group: std.Io.Group = .init;
    group.async(io, State.waiter, .{&state});
    group.async(io, State.signaler, .{&state});
    try group.await(io);

    try testing.expect(state.sibling_ran);
    try testing.expect(state.term != null);
    try testing.expectEqual(@as(u8, @intFromEnum(posix.SIG.TERM)), state.term.?.signal);
}
