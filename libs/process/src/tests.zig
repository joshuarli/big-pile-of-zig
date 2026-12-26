const std = @import("std");

const process = @import("root.zig");
const testing = std.testing;
const c = std.c;

fn timeout(ms: u64) std.Io.Timeout {
    return .{ .duration = .{ .raw = .fromMilliseconds(@intCast(ms)), .clock = .awake } };
}

const cleanup_budget_ns: u64 = 100 * std.time.ns_per_ms;

/// Wakes from a timer of `ms` started with the measured operation and returns
/// when it woke. A virtualized host can deliver every timer late by more than
/// the cleanup budget, so the budget is measured from this reference wake-up
/// rather than from the nominal deadline.
fn referenceWake(io: std.Io, ms: u64) std.Io.Cancelable!i96 {
    try io.sleep(.fromMilliseconds(@intCast(ms)), .awake);
    return std.Io.Clock.awake.now(io).nanoseconds;
}

fn bulk(alloc: std.mem.Allocator, len: usize) ![]u8 {
    const bytes = try alloc.alloc(u8, len);
    errdefer alloc.free(bytes);
    for (bytes, 0..) |*byte, index| byte.* = @truncate(index *% 31);
    return bytes;
}

fn fdOpen(fd: c_int) bool {
    return c.fcntl(fd, c.F.GETFD) >= 0;
}

fn openFdCount() usize {
    var count: usize = 0;
    for (0..256) |index| {
        if (fdOpen(@intCast(index))) count += 1;
    }
    return count;
}

fn termBlocked() bool {
    var current: std.posix.sigset_t = undefined;
    const none = std.posix.sigemptyset();
    _ = c.pthread_sigmask(std.posix.SIG.BLOCK, &none, &current);
    return std.posix.sigismember(&current, .TERM);
}

const ConcurrentSpawn = struct {
    blocked: std.atomic.Value(bool) = .init(false),
    failed: std.atomic.Value(bool) = .init(false),

    fn run(self: *ConcurrentSpawn) void {
        var threaded: std.Io.Threaded = .init_single_threaded;
        const io = threaded.io();
        for (0..25) |_| {
            var child = process.Child.spawn(std.heap.smp_allocator, io, .{ .argv = &.{ "/bin/sh", "-c", ":" } }) catch {
                self.failed.store(true, .release);
                return;
            };
            defer child.deinit(io);
            if (termBlocked()) self.blocked.store(true, .release);
            _ = child.wait(io, timeout(2000)) catch {
                self.failed.store(true, .release);
                return;
            };
        }
    }
};

test "concurrent spawns leave each thread's signal mask as it was" {
    try testing.expect(!termBlocked());
    var state: ConcurrentSpawn = .{};
    var threads: [4]std.Thread = undefined;
    for (&threads) |*thread| thread.* = try std.Thread.spawn(.{}, ConcurrentSpawn.run, .{&state});
    for (threads) |thread| thread.join();
    try testing.expect(!state.failed.load(.acquire));
    try testing.expect(!state.blocked.load(.acquire));
    try testing.expect(!termBlocked());
}

test "a child blocks what its thread blocks, or no signal when asked" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var blocked = std.posix.sigemptyset();
    std.posix.sigaddset(&blocked, .USR2);
    var previous: std.posix.sigset_t = undefined;
    std.posix.sigprocmask(std.posix.SIG.BLOCK, &blocked, &previous);
    defer std.posix.sigprocmask(std.posix.SIG.SETMASK, &previous, null);
    for ([_]bool{ false, true }, [_][]const u8{ "SigBlk:\t0000000000000800\n", "SigBlk:\t0000000000000000\n" }) |clear, mask| {
        var child = try process.Child.spawn(testing.allocator, testing.io, .{
            .argv = &.{ "grep", "SigBlk", "/proc/self/status" },
            .stdin = .ignore,
            .clear_signal_mask = clear,
        });
        defer child.deinit(testing.io);
        var output = try child.output(testing.allocator, testing.io, .{});
        defer output.deinit(testing.allocator);
        try testing.expectEqualStrings(mask, output.stdout);
    }
}

/// Starts a command just as another thread has opened a descriptor, and keeps it running.
const Neighbor = struct {
    const wait_ms = 300; // on macOS the thread in the gap holds the fork back, and has to go on

    threadlocal var opens: ?usize = null;
    var gap: std.atomic.Value(bool) = .init(false);
    var started: std.atomic.Value(bool) = .init(false);
    var at: usize = 0;

    fn inGap() void {
        const count = opens orelse return;
        opens = count + 1;
        if (count != at) return;
        gap.store(true, .release);
        _ = reached(&started, wait_ms);
    }

    fn reached(flag: *const std.atomic.Value(bool), limit_ms: usize) bool {
        for (0..limit_ms) |_| {
            if (flag.load(.acquire)) return true;
            testing.io.sleep(.fromMilliseconds(1), .awake) catch return false;
        }
        return flag.load(.acquire);
    }
};

const InGap = struct {
    done: std.atomic.Value(bool) = .init(false),
    result: anyerror!void = {},

    /// Echoes its input through a command: the start, the end of the input and that of the output each wait for a pipe.
    fn run(self: *InGap) void {
        defer self.done.store(true, .release);
        Neighbor.opens = 0;
        self.result = echo();
    }

    fn echo() !void {
        var child = try process.Child.spawn(testing.allocator, testing.io, .{ .argv = &.{"/bin/cat"}, .stdin = .pipe });
        defer child.deinit(testing.io);
        var output = try child.exchange(testing.allocator, testing.io, "echo", .{});
        defer output.deinit(testing.allocator);
        try testing.expectEqualStrings("echo", output.stdout);
    }
};

test "a command that another thread starts meanwhile holds no pipe open" {
    process.descriptors.in_gap = &Neighbor.inGap;
    defer process.descriptors.in_gap = null;
    for (0..4) |at| { // the pipes of standard input, output and error, and the one that tells whether the exec failed
        Neighbor.at = at;
        Neighbor.gap.store(false, .release);
        Neighbor.started.store(false, .release);
        var state: InGap = .{};
        const thread = try std.Thread.spawn(.{}, InGap.run, .{&state});
        const met = Neighbor.reached(&Neighbor.gap, 5000);
        var neighbor = try process.Child.spawn(testing.allocator, testing.io, .{ .argv = &.{ "/bin/sleep", "60" } });
        Neighbor.started.store(true, .release);
        const done = Neighbor.reached(&state.done, 5000);
        neighbor.deinit(testing.io); // ends what the other thread waits for
        thread.join();
        try testing.expect(met);
        try testing.expect(done);
        try state.result;
    }
}

test "a new pipe, socket and socket pair are close-on-exec" {
    var ends: [2]c.fd_t = undefined;
    try testing.expectEqual(.SUCCESS, process.descriptors.pipe(&ends));
    try expectMarked(&ends);
    try testing.expectEqual(.SUCCESS, process.descriptors.socketPair(c.AF.UNIX, c.SOCK.STREAM, 0, &ends));
    try expectMarked(&ends);
    try testing.expectEqual(.SUCCESS, process.descriptors.socket(c.AF.UNIX, c.SOCK.STREAM, 0, &ends[0]));
    try expectMarked(ends[0..1]);
}

fn expectMarked(fds: []const c.fd_t) !void {
    for (fds) |fd| {
        const flags = c.fcntl(fd, c.F.GETFD);
        _ = c.close(fd);
        try testing.expect(flags >= 0 and flags & c.FD_CLOEXEC != 0);
    }
}

test "released pid retains its exit status for the caller" {
    var child = try process.Child.spawn(testing.allocator, testing.io, .{
        .argv = &.{ "/bin/sh", "-c", "exit 23" },
    });
    const pid = child.releasePid(testing.io);
    var raw: c_int = 0;
    while (true) {
        const rc = c.waitpid(pid, &raw, 0);
        if (rc < 0 and c.errno(rc) == .INTR) continue;
        try testing.expectEqual(pid, rc);
        break;
    }
    try testing.expect(c.W.IFEXITED(@bitCast(raw)));
    try testing.expectEqual(@as(u32, 23), c.W.EXITSTATUS(@bitCast(raw)));
}

test "spawn reports exit status and captured streams" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "printf out; printf err >&2; exit 7" },
    });
    defer child.deinit(io);
    var output = try child.output(testing.allocator, io, .{ .timeout = timeout(2000) });
    defer output.deinit(testing.allocator);
    try testing.expectEqual(@as(u32, 7), output.term.exited);
    try testing.expectEqualStrings("out", output.stdout);
    try testing.expectEqualStrings("err", output.stderr);
}

test "spawn inherits an explicitly selected file without changing parent flags" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const file = try tmp.dir.createFile(io, "observation", .{ .read = true });
    defer file.close(io);
    const initial = c.fcntl(file.handle, c.F.GETFD);
    try testing.expect(initial >= 0);
    try testing.expect(c.fcntl(file.handle, c.F.SETFD, initial | c.FD_CLOEXEC) >= 0);
    var number: [16]u8 = undefined;
    const fd = try std.fmt.bufPrint(&number, "{d}", .{file.handle});
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "eval \"printf child >&$1\"", "sh", fd },
        .inherited_file = file,
    });
    defer child.deinit(io);
    var output = try child.output(testing.allocator, io, .{ .timeout = timeout(2000) });
    defer output.deinit(testing.allocator);
    try testing.expectEqual(@as(u32, 0), output.term.exited);
    try testing.expect(c.fcntl(file.handle, c.F.GETFD) & c.FD_CLOEXEC != 0);
    var buffer: [5]u8 = undefined;
    try testing.expectEqual(@as(usize, 5), try file.readPositionalAll(io, &buffer, 0));
    try testing.expectEqualStrings("child", &buffer);
}

test "spawn resolves a bare program on PATH and honours cwd" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "pwd", },
        .cwd = "/tmp",
    });
    defer child.deinit(io);
    var output = try child.output(testing.allocator, io, .{ .timeout = timeout(2000) });
    defer output.deinit(testing.allocator);
    try testing.expectEqual(@as(u32, 0), output.term.exited);
    const trimmed = std.mem.trimEnd(u8, output.stdout, "\r\n");
    try testing.expect(std.mem.eql(u8, trimmed, "/tmp") or std.mem.eql(u8, trimmed, "/private/tmp"));
}

test "spawn passes the supplied name as argv zero" {
    const io = testing.io;
    var env: std.process.Environ.Map = .init(testing.allocator);
    defer env.deinit();
    try env.put("PATH", "/bin");
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "sh", "-c", "printf %s \"$0\"" },
        .environ_map = &env,
    });
    defer child.deinit(io);
    var output = try child.output(testing.allocator, io, .{ .timeout = timeout(2000) });
    defer output.deinit(testing.allocator);
    try testing.expectEqual(@as(u32, 0), output.term.exited);
    try testing.expectEqualStrings("sh", output.stdout);
}

test "a child enters its Landlock ruleset and keeps no other descriptor" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    const linux = std.os.linux;
    const io = testing.io;
    // Every file right of ABI 1 and no rule, so that nothing can be opened.
    const handled: u64 = (1 << 13) - 1;
    const made = linux.syscall3(.landlock_create_ruleset, @intFromPtr(&handled), @sizeOf(u64), 0);
    if (linux.errno(made) != .SUCCESS) return error.SkipZigTest;
    const ruleset: std.Io.File = .{ .handle = @intCast(made), .flags = .{ .nonblocking = false } };
    defer ruleset.close(io);
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const file = try tmp.dir.createFile(io, "open", .{});
    defer file.close(io);
    try testing.expect(c.fcntl(file.handle, c.F.SETFD, @as(c_int, 0)) >= 0);
    // The program itself may not be read either: exec is what the ruleset denies.
    try testing.expectError(error.AccessDenied, process.Child.spawn(testing.allocator, io, .{
        .argv = &.{"/bin/true"},
        .landlock_ruleset = ruleset,
    }));

    const root = linux.open("/", .{ .PATH = true, .CLOEXEC = true }, 0);
    try testing.expectEqual(linux.E.SUCCESS, linux.errno(root));
    defer _ = linux.close(@intCast(root));
    const Rule = extern struct { access: u64 align(4), parent: i32 };
    const rule: Rule = .{ .access = 1 << 0 | 1 << 2 | 1 << 3, .parent = @intCast(root) };
    try testing.expectEqual(linux.E.SUCCESS, linux.errno(linux.syscall4(.landlock_add_rule, @intCast(made), 1, @intFromPtr(&rule), 0)));
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "ls /proc/self/fd | wc -l; echo x 2>/dev/null >made || echo denied; grep NoNewPrivs /proc/self/status" },
        .cwd = "/tmp",
        .landlock_ruleset = ruleset,
    });
    defer child.deinit(io);
    var output = try child.output(testing.allocator, io, .{ .timeout = timeout(5000) });
    defer output.deinit(testing.allocator);
    // Its three streams, and the directory that `ls` reads.
    try testing.expectEqualStrings("4\ndenied\nNoNewPrivs:\t1\n", output.stdout);
}

test "failed spawn returns a typed error and leaves no child" {
    const io = testing.io;
    const result = process.Child.spawn(testing.allocator, io, .{
        .argv = &.{"/definitely/not/a/real/program"},
    });
    try testing.expectError(error.FileNotFound, result);
}

test "a NUL byte in argv, cwd or the environment is refused before fork" {
    const io = testing.io;
    const before = openFdCount();
    try testing.expectError(error.ContainsNul, process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/echo", "a\x00b" },
    }));
    try testing.expectError(error.ContainsNul, process.Child.spawn(testing.allocator, io, .{
        .argv = &.{"/bin/echo"},
        .cwd = "/tmp\x00/elsewhere",
    }));
    var map: std.process.Environ.Map = .init(testing.allocator);
    defer map.deinit();
    try map.put("KEY", "value\x00hidden");
    try testing.expectError(error.ContainsNul, process.Child.spawn(testing.allocator, io, .{
        .argv = &.{"/bin/echo"},
        .environ_map = &map,
    }));
    try testing.expectEqual(before, openFdCount());
}

test "spawn under descriptor exhaustion reports the descriptor quota and leaks nothing" {
    const io = testing.io;
    const old = try std.posix.getrlimit(.NOFILE);
    try std.posix.setrlimit(.NOFILE, .{ .cur = 64, .max = old.max });
    defer std.posix.setrlimit(.NOFILE, old) catch {};
    var held: std.ArrayList(c_int) = .empty;
    defer {
        for (held.items) |fd| _ = c.close(fd);
        held.deinit(testing.allocator);
    }
    while (true) {
        const fd = c.open("/dev/null", .{});
        if (fd < 0) break;
        try held.append(testing.allocator, fd);
    }
    // Room for some of the pipes, not all, so a failure lands mid-setup.
    for (0..3) |_| _ = c.close(held.pop().?);
    const before = openFdCount();
    for ([_]process.Stream{ .pipe, .ignore }) |stream| {
        try testing.expectError(error.ProcessFdQuotaExceeded, process.Child.spawn(testing.allocator, io, .{
            .argv = &.{"/bin/echo"},
            .stdin = stream,
            .stdout = stream,
            .stderr = .pipe,
        }));
        try testing.expectEqual(before, openFdCount());
    }
}

test "cancelling a child in an inherited process group signals only its pid" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{ .argv = &.{ "/bin/sleep", "2" }, .process_group = .inherited });
    defer child.deinit(io);
    const term = (try child.cancelGroup(io, .fromMilliseconds(100))).?;
    try testing.expect(term == .signal);
    try testing.expectEqual(@intFromEnum(std.posix.SIG.TERM), term.signal);
}

fn startedDescendant(child: *process.Child) !c.pid_t {
    var buffer: [32]u8 = undefined;
    var len: usize = 0;
    while (std.mem.indexOfScalar(u8, buffer[0..len], '\n') == null) {
        if (len == buffer.len) return error.StreamTooLong;
        const count = c.read(child.stdout.?.handle, buffer[len..].ptr, buffer.len - len);
        if (count <= 0) return error.EndOfStream;
        len += @intCast(count);
    }
    return std.fmt.parseInt(c.pid_t, buffer[0..std.mem.indexOfScalar(u8, buffer[0..len], '\n').?], 10);
}

fn awaitGone(io: std.Io, pid: c.pid_t) !bool {
    for (0..500) |_| {
        if (c.kill(pid, @enumFromInt(0)) != 0) return true;
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    return false;
}

test "a group whose leader exits within the grace is not killed" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "trap '' TERM; sleep 30 >/dev/null 2>&1 & trap 'exit 0' TERM; echo $!; while :; do :; done" },
        .stderr = .ignore,
    });
    defer child.deinit(io);
    const descendant = try startedDescendant(&child);
    defer _ = c.kill(descendant, .KILL);
    const term = (try child.cancelGroup(io, .fromSeconds(5))).?;
    try testing.expectEqual(@as(u32, 0), term.exited);
    try io.sleep(.fromMilliseconds(100), .awake);
    try testing.expectEqual(@as(c_int, 0), c.kill(descendant, @enumFromInt(0)));
}

test "a group whose leader outlives the grace is killed" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "trap '' TERM; sleep 30 >/dev/null 2>&1 & echo $!; while :; do :; done" },
        .stderr = .ignore,
    });
    defer child.deinit(io);
    const descendant = try startedDescendant(&child);
    defer _ = c.kill(descendant, .KILL);
    const term = (try child.cancelGroup(io, .fromMilliseconds(100))).?;
    try testing.expect(term == .signal);
    try testing.expectEqual(@intFromEnum(std.posix.SIG.KILL), term.signal);
    try testing.expect(try awaitGone(io, descendant));
}

test "exit status 255 and an unexpired deadline are reported as such" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{ .argv = &.{ "/bin/sh", "-c", "printf done; exit 255" } });
    defer child.deinit(io);
    var output = try child.output(testing.allocator, io, .{ .timeout = timeout(5000) });
    defer output.deinit(testing.allocator);
    try testing.expectEqual(@as(u32, 255), output.term.exited);
    try testing.expectEqualStrings("done", output.stdout);
    try testing.expect(!output.timed_out);
}

test "a deadline bounds an exchange with a child that never reads stdin" {
    const io = testing.io;
    const input = try bulk(testing.allocator, 1 << 20);
    defer testing.allocator.free(input);
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "sleep", "3" },
        .stdin = .pipe,
        .stdout = .pipe,
        .stderr = .ignore,
    });
    defer child.deinit(io);

    const started = std.Io.Clock.awake.now(io).nanoseconds;
    var reference = try io.concurrent(referenceWake, .{ io, 100 });
    var output = try child.exchange(testing.allocator, io, input, .{ .timeout = timeout(100) });
    defer output.deinit(testing.allocator);
    const finished = std.Io.Clock.awake.now(io).nanoseconds;
    const woke = try reference.await(io);
    const elapsed: u64 = @intCast(finished - started);
    std.debug.print("process deadline: {d} ms, {d} ms after the reference timer\n", .{
        elapsed / std.time.ns_per_ms,
        @divTrunc(finished - woke, std.time.ns_per_ms),
    });
    try testing.expect(output.timed_out);
    try testing.expect(elapsed >= 100 * std.time.ns_per_ms);
    try testing.expect(finished - woke < cleanup_budget_ns);
    try testing.expect(elapsed < 2 * std.time.ns_per_s);
}

test "an early stdin close abandons the input without a write error" {
    const io = testing.io;
    const input = try bulk(testing.allocator, 1 << 20);
    defer testing.allocator.free(input);
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "exit 0" },
        .stdin = .pipe,
        .stdout = .pipe,
        .stderr = .ignore,
    });
    defer child.deinit(io);

    const started = std.Io.Clock.awake.now(io).nanoseconds;
    var output = try child.exchange(testing.allocator, io, input, .{ .timeout = timeout(2000) });
    defer output.deinit(testing.allocator);
    const elapsed: u64 = @intCast(std.Io.Clock.awake.now(io).nanoseconds - started);
    try testing.expect(!output.timed_out);
    try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
    try testing.expect(elapsed < 5 * cleanup_budget_ns);
}

test "exchange writes all input when no output pipes are captured" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "wc -c | tr -d ' ' | grep -qx 5" },
        .stdin = .pipe,
        .stdout = .ignore,
        .stderr = .ignore,
    });
    defer child.deinit(io);
    var output = try child.exchange(testing.allocator, io, "hello", .{ .timeout = timeout(2000) });
    defer output.deinit(testing.allocator);
    try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
    try testing.expect(!output.timed_out);
}

test "allocation failure while arming capture settles every descriptor" {
    const io = testing.io;
    const input = try bulk(testing.allocator, 1 << 20);
    defer testing.allocator.free(input);
    const baseline = openFdCount();
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "sleep", "3" },
        .stdin = .pipe,
        .stdout = .pipe,
        .stderr = .ignore,
    });
    defer child.deinit(io);
    const stdin_fd = child.stdin.?.handle;
    const stdout_fd = child.stdout.?.handle;

    var failing_state = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = 0 });
    const failing = failing_state.allocator();
    try testing.expectError(error.OutOfMemory, child.exchange(failing, io, input, .{ .timeout = timeout(2000) }));

    try testing.expect(!fdOpen(stdin_fd));
    try testing.expect(!fdOpen(stdout_fd));
    try testing.expectEqual(baseline, openFdCount());
    try testing.expect(failing_state.has_induced_failure);
    try testing.expectEqual(@as(usize, 0), failing_state.allocated_bytes);
}

const TermOnce = struct {
    calls: usize = 0,

    fn checkpoint(self: *TermOnce) process.Checkpoint {
        return .{ .context = self, .run = run };
    }

    fn run(context: *anyopaque, status: *process.Status) void {
        const self: *TermOnce = @ptrCast(@alignCast(context));
        self.calls += 1;
        if (self.calls == 1) _ = status.signalGroup(@intFromEnum(std.posix.SIG.TERM));
    }
};

test "waiting across a deadline releases the exit notification descriptor" {
    const io = testing.io;
    const before = openFdCount();
    {
        var child = try process.Child.spawn(testing.allocator, io, .{
            .argv = &.{ "/bin/sh", "-c", "exec sleep 30" },
            .stdout = .ignore,
            .stderr = .ignore,
        });
        defer child.deinit(io);
        const running = openFdCount();
        try testing.expect(try child.wait(io, timeout(1)) == null);
        try testing.expectEqual(running, openFdCount());
        var relay: TermOnce = .{};
        const term = (try child.waitChecking(io, timeout(5000), relay.checkpoint())).?;
        try testing.expectEqual(@as(u8, @intFromEnum(std.posix.SIG.TERM)), term.signal);
    }
    try testing.expectEqual(before, openFdCount());
}

test "a wait checkpoint can signal the child it awaits" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "exec sleep 30" },
        .stdout = .ignore,
        .stderr = .ignore,
    });
    defer child.deinit(io);
    var relay: TermOnce = .{};
    const term = (try child.waitChecking(io, timeout(5000), relay.checkpoint())).?;
    try testing.expectEqual(@as(u8, @intFromEnum(std.posix.SIG.TERM)), term.signal);
    try testing.expect(relay.calls >= 1);
}

/// A signal that comes right after the checkpoint has looked for one.
const LateSignal = struct {
    pipes: [2][2]std.posix.fd_t,
    calls: usize = 0,
    seen: usize = 0,

    fn init() !LateSignal {
        var self: LateSignal = .{ .pipes = undefined };
        for (&self.pipes) |*pipe| if (std.c.pipe(pipe) != 0) return error.PipeFailed;
        return self;
    }

    fn deinit(self: *LateSignal) void {
        for (self.pipes) |pipe| for (pipe) |fd| {
            _ = std.c.close(fd);
        };
        self.* = undefined;
    }

    fn checkpoint(self: *LateSignal) process.Checkpoint {
        return .{ .context = self, .run = run, .wake = wake };
    }

    fn wake(context: *anyopaque) ?std.posix.fd_t {
        const self: *LateSignal = @ptrCast(@alignCast(context));
        return self.pipes[self.seen][0];
    }

    fn run(context: *anyopaque, _: *process.Status) void {
        const self: *LateSignal = @ptrCast(@alignCast(context));
        self.calls += 1;
        if (self.calls != 1) return;
        _ = std.c.write(self.pipes[0][1], "!", 1);
        self.seen = 1;
    }
};

test "a wait looks again for what came after its checkpoint, also when the child has ended" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "exit 0" },
        .stderr = .ignore,
    });
    defer child.deinit(io);
    // The end of its output shows that it has ended, or is about to.
    var byte: [1]u8 = undefined;
    while (std.c.read(child.stdout.?.handle, &byte, 1) > 0) {}
    var late: LateSignal = try .init();
    defer late.deinit();
    const term = (try child.waitChecking(io, timeout(5000), late.checkpoint())).?;
    try testing.expectEqual(@as(u8, 0), term.exited);
    try testing.expect(late.calls >= 2);
}

test "what can be read ends a wait before its time, and no term is lost" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "exec sleep 600" },
        .stdout = .ignore,
        .stderr = .ignore,
    });
    defer child.deinit(io);
    var pipe: [2]std.posix.fd_t = undefined;
    if (std.c.pipe(&pipe) != 0) return error.PipeFailed;
    defer for (pipe) |fd| {
        _ = std.c.close(fd);
    };
    _ = std.c.write(pipe[1], "!", 1);
    // Without a time limit this returns only because of the pipe.
    try testing.expect(try child.status.waitWoken(io, .none, pipe[0]) == null);
    _ = child.signalGroup(@intFromEnum(std.posix.SIG.KILL));
    try testing.expect(try child.status.waitWoken(io, .none, pipe[0]) == null);
    const term = (try child.wait(io, timeout(5000))).?;
    try testing.expectEqual(@as(u8, @intFromEnum(std.posix.SIG.KILL)), term.signal);
    try testing.expect(child.status.tryWaitWoken(pipe[0]) == null);
    try testing.expect(child.status.tryWaitWoken(null) != null);
}

test "a capture checkpoint can signal the child it collects" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "exec sleep 30" },
        .stderr = .ignore,
    });
    defer child.deinit(io);
    var relay: TermOnce = .{};
    var output = try child.output(testing.allocator, io, .{ .timeout = timeout(5000), .end = .child_exit, .checkpoint = relay.checkpoint() });
    defer output.deinit(testing.allocator);
    try testing.expect(!output.timed_out);
    try testing.expectEqual(@as(u8, @intFromEnum(std.posix.SIG.TERM)), output.term.signal);
}

test "interrupting an exchange leaves its child and open pipes owned" {
    const Pause = struct {
        fn run(_: *anyopaque, _: *process.Status) void {}
        fn requested(_: *anyopaque) bool {
            return true;
        }
    };
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/cat" },
        .stdin = .pipe,
    });
    defer child.deinit(io);
    try testing.expectError(error.Interrupted, child.exchange(testing.allocator, io, "first", .{
        .checkpoint = .{ .context = &child, .run = Pause.run, .interrupted = Pause.requested },
        .timeout = timeout(5000),
    }));
    var output = try child.exchange(testing.allocator, io, "second", .{ .timeout = timeout(5000) });
    defer output.deinit(testing.allocator);
    try testing.expect(!output.timed_out);
    try testing.expect(output.term.succeeded());
    try testing.expectEqualStrings("second", output.stdout);
}

test "a child that reapAny took is lost to its owner" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{ .argv = &.{ "/bin/sh", "-c", "exit 7" }, .process_group = .new });
    defer child.deinit(io);
    const reaped = while (true) {
        if (try process.reapAny()) |found| break found;
        try io.sleep(.fromMilliseconds(1), .awake);
    };
    try testing.expectEqual(child.status.pid, reaped.pid);
    try testing.expectEqual(process.Term{ .exited = 7 }, reaped.term);
    try testing.expect(child.status.isLost());
    // The real status is gone; the owner sees a failure and signals nothing.
    try testing.expect(!(try child.wait(io, .none)).?.succeeded());
    try testing.expect(!child.signalGroup(@intFromEnum(std.posix.SIG.KILL)));
    try testing.expectError(error.NoChild, process.reapAny());
}

test "a child reaped behind its owner's back ends the owner's wait" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{ .argv = &.{ "/bin/sh", "-c", ":" } });
    defer child.deinit(io);
    var raw: c_int = 0;
    try testing.expectEqual(child.status.pid, c.waitpid(child.status.pid, &raw, 0));
    try testing.expect((try child.wait(io, .none)) != null);
    try testing.expect(child.status.isLost());
}
