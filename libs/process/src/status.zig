const std = @import("std");

const c = std.c;
const posix = std.posix;
const pid_t = posix.pid_t;

pub const Term = union(enum) {
    exited: u32,
    signal: u8,
    stopped: u8,

    pub fn succeeded(self: Term) bool {
        return switch (self) {
            .exited => |code| code == 0,
            else => false,
        };
    }
};

/// What the kernel charged to a reaped child and the descendants it waited for.
pub const Usage = struct {
    user_ns: i64,
    system_ns: i64,
    max_rss_bytes: i64,

    pub fn of(raw: c.rusage) Usage {
        // `ru_maxrss` counts bytes on Darwin and KiB elsewhere.
        const unit: i64 = if (@import("builtin").os.tag.isDarwin()) 1 else 1024;
        return .{ .user_ns = nanoseconds(raw.utime), .system_ns = nanoseconds(raw.stime), .max_rss_bytes = @as(i64, raw.maxrss) *| unit };
    }

    fn nanoseconds(time: c.timeval) i64 {
        return @as(i64, time.sec) *| std.time.ns_per_s +| @as(i64, time.usec) * std.time.ns_per_us;
    }

    /// Adds the CPU times and keeps the larger peak.
    pub fn combined(self: Usage, other: Usage) Usage {
        return .{ .user_ns = self.user_ns +| other.user_ns, .system_ns = self.system_ns +| other.system_ns, .max_rss_bytes = @max(self.max_rss_bytes, other.max_rss_bytes) };
    }
};

pub const SignalFn = *const fn (pid: pid_t, signal: u8) bool;

pub fn killProcess(pid: pid_t, signal_number: u8) bool {
    const signal: posix.SIG = @fromBackingInt(@as(u32, signal_number));
    const rc = c.kill(pid, signal);
    return rc == 0 or c.errno(rc) != .PERM;
}

pub const WaitError = error{Canceled} || std.Io.Cancelable;

// Diagnostic-only observation of decisions the existing wait path already
// made. No extra wait, poll, signal or clock call. Sticky terminal/suppression
// facts describe all slices of one waitChecking call; cause and poll bits
// describe only the final waitWoken slice.
pub const WaitObservation = struct {
    pub const Cause = enum(u8) { none, term, wake, deadline };
    cause: Cause = .none,
    terminal_observed: bool = false,
    terminal_suppressed: bool = false,
    suppression_revents: u16 = 0,
    pidfd_revents: u16 = 0,
    wake_revents: u16 = 0,

    fn beginSlice(self: *WaitObservation) void {
        self.cause = .none;
        self.pidfd_revents = 0;
        self.wake_revents = 0;
    }
};

/// Every live `Status`, so that `reapAny` can tell the owner of the child it
/// reaped. The lock also keeps a signal from reaching a pid that `reapAny`
/// has just freed; it is taken before a status's own lock.
var live: std.DoublyLinkedList = .{};
var live_lock: std.Io.Mutex = .init;
/// Threads that share the lock can run different `Io` implementations, whose
/// wake-ups do not reach each other.
const live_io = std.Io.Threaded.global_single_threaded.io();

pub const Reaped = struct { pid: pid_t, term: Term };

/// Reaps one child that has exited, whoever started it, or returns null when
/// none has. A `Status` that owned the child becomes `lost`.
pub fn reapAny() error{ NoChild, Unexpected }!?Reaped {
    live_lock.lockUncancelable(live_io);
    defer live_lock.unlock(live_io);
    var raw: c_int = 0;
    const pid = while (true) {
        const rc = c.waitpid(-1, &raw, @intCast(c.W.NOHANG));
        if (rc == 0) return null;
        switch (c.errno(rc)) {
            .SUCCESS => break rc,
            .INTR => {},
            .CHILD => return error.NoChild,
            else => return error.Unexpected,
        }
    };
    var cursor = live.first;
    while (cursor) |node| : (cursor = node.next) {
        const status: *Status = @alignCast(@fieldParentPtr("node", node));
        if (status.pid != pid) continue;
        status.mutex.lockUncancelable(status.io);
        defer status.mutex.unlock(status.io);
        if (status.term == null) status.lose();
    }
    return .{ .pid = pid, .term = decode(raw) };
}

pub const wait4 = if (@import("builtin").os.tag.isDarwin()) @extern(*const fn (pid_t, ?*c_int, c_int, ?*c.rusage) callconv(.c) pid_t, .{ .name = "wait4" }) else c.wait4;

fn decode(raw: c_int) Term {
    const status: u32 = @bitCast(raw);
    if (c.W.IFSIGNALED(status)) return .{ .signal = @intCast(@intFromEnum(c.W.TERMSIG(status))) };
    if (c.W.IFSTOPPED(status)) return .{ .stopped = @intCast(@intFromEnum(c.W.STOPSIG(status))) };
    return .{ .exited = c.W.EXITSTATUS(status) };
}

pub const Status = struct {
    pid: pid_t,
    pgid: ?pid_t,
    io: std.Io,
    mutex: std.Io.Mutex = std.Io.Mutex.init,
    term: ?Term = null,
    notification: ?Term = null,
    signal_fn: SignalFn = killProcess,
    /// Something else reaped the child, so its real status is unknown. `term`
    /// then holds a stand-in failure, and nothing signals the pid or group,
    /// which the system may have given to another process.
    lost: bool = false,
    /// Set once the child is reaped here.
    usage: ?Usage = null,
    node: std.DoublyLinkedList.Node = .{},

    /// Lets `reapAny` find this status, which must stay at its address until
    /// `untrack`.
    pub fn track(self: *Status) void {
        live_lock.lockUncancelable(live_io);
        defer live_lock.unlock(live_io);
        live.append(&self.node);
    }

    pub fn untrack(self: *Status) void {
        live_lock.lockUncancelable(live_io);
        defer live_lock.unlock(live_io);
        live.remove(&self.node);
    }

    fn lose(self: *Status) void {
        self.lost = true;
        self.term = .{ .exited = 127 };
    }

    pub fn isLost(self: *Status) bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.lost;
    }

    fn lock(self: *Status) void {
        live_lock.lockUncancelable(live_io);
        self.mutex.lockUncancelable(self.io);
    }

    fn unlock(self: *Status) void {
        self.mutex.unlock(self.io);
        live_lock.unlock(live_io);
    }

    pub fn isReaped(self: *Status) bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.term != null;
    }

    pub fn reapedTerm(self: *Status) ?Term {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.term;
    }

    pub fn lastNotification(self: *Status) ?Term {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.notification;
    }

    pub fn reap(self: *Status) ?Term {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.term) |term| return term;
        var raw: c_int = 0;
        const flags: c_int = @intCast(c.W.NOHANG | c.W.UNTRACED);
        var charged: c.rusage = undefined;
        const rc = wait4(self.pid, &raw, flags, &charged);
        if (rc < 0 and c.errno(rc) == .CHILD) {
            self.lose();
            return self.term;
        }
        if (rc != self.pid) return null;
        const term = decode(raw);
        switch (term) {
            .stopped => self.notification = term,
            else => {
                self.term = term;
                self.usage = .of(charged);
            },
        }
        return term;
    }

    pub fn tryWait(self: *Status) ?Term {
        const term = self.reap() orelse return null;
        return if (term == .stopped) null else term;
    }

    pub fn wait(self: *Status, io: std.Io, timeout: std.Io.Timeout) WaitError!?Term {
        return self.waitWoken(io, timeout, null);
    }

    /// Like `tryWait`, but null while `wake` can be read: the caller has to look
    /// at what came before the end of the child.
    pub fn tryWaitWoken(self: *Status, wake: ?posix.fd_t) ?Term {
        return self.tryWaitWokenObserved(wake, null);
    }

    fn tryWaitWokenObserved(self: *Status, wake: ?posix.fd_t, observed: ?*WaitObservation) ?Term {
        const term = self.tryWait() orelse return null;
        if (observed) |out| out.terminal_observed = true;
        const fd = wake orelse return term;
        var ready = [1]posix.pollfd{.{ .fd = fd, .events = posix.POLL.IN, .revents = 0 }};
        if (c.poll(&ready, ready.len, 0) > 0) {
            if (observed) |out| {
                out.terminal_suppressed = true;
                out.suppression_revents |= @bitCast(ready[0].revents);
            }
            return null;
        }
        return term;
    }

    /// Like `wait`, but returns null as soon as `wake` can be read.
    pub fn waitWoken(self: *Status, io: std.Io, timeout: std.Io.Timeout, wake: ?posix.fd_t) WaitError!?Term {
        return self.waitWokenObserved(io, timeout, wake, null);
    }

    pub fn waitWokenObserved(self: *Status, io: std.Io, timeout: std.Io.Timeout, wake: ?posix.fd_t, observed: ?*WaitObservation) WaitError!?Term {
        if (observed) |out| out.beginSlice();
        const deadline = timeout.toDeadline(io);
        if (self.tryWaitWokenObserved(wake, observed)) |term| {
            if (observed) |out| out.cause = .term;
            return term;
        }
        const pidfd: ?posix.fd_t = if (@import("builtin").os.tag == .linux) fd: {
            const linux = std.os.linux;
            const rc = linux.pidfd_open(self.pid, 0);
            break :fd if (linux.errno(rc) == .SUCCESS) @intCast(rc) else null;
        } else null;
        defer if (pidfd) |fd| {
            _ = c.close(fd);
        };
        while (true) : (if (self.tryWaitWokenObserved(wake, observed)) |term| {
            if (observed) |out| out.cause = .term;
            return term;
        }) {
            if (deadline == .deadline and std.Io.Clock.Timestamp.untilNow(deadline.deadline, io).raw.nanoseconds >= 0) {
                if (observed) |out| out.cause = .deadline;
                return null;
            }
            if (pidfd != null or wake != null) {
                // `poll` skips a negative descriptor.
                var ready = [2]posix.pollfd{
                    .{ .fd = pidfd orelse -1, .events = posix.POLL.IN, .revents = 0 },
                    .{ .fd = wake orelse -1, .events = posix.POLL.IN, .revents = 0 },
                };
                const rc = c.poll(&ready, ready.len, 2);
                if (rc > 0) {
                    try io.checkCancel();
                    if (ready[1].revents != 0) {
                        if (observed) |out| {
                            out.cause = .wake;
                            out.pidfd_revents = @bitCast(ready[0].revents);
                            out.wake_revents = @bitCast(ready[1].revents);
                        }
                        return null;
                    }
                    // The child ended first, whatever comes before it is reaped.
                    if (self.tryWait()) |term| {
                        if (observed) |out| {
                            out.cause = .term;
                            out.terminal_observed = true;
                            out.pidfd_revents = @bitCast(ready[0].revents);
                            out.wake_revents = @bitCast(ready[1].revents);
                        }
                        return term;
                    }
                    continue;
                }
                if (rc == 0 or c.errno(rc) == .INTR) {
                    try io.sleep(.zero, .awake);
                    continue;
                }
            }
            try io.sleep(.fromMilliseconds(2), .awake);
        }
    }

    pub fn signal(self: *Status, signal_number: u8) bool {
        self.lock();
        defer self.unlock();
        if (self.term != null) return false;
        return self.signal_fn(self.pid, signal_number);
    }

    pub fn signalGroup(self: *Status, signal_number: u8) bool {
        self.lock();
        defer self.unlock();
        if (self.term != null) return false;
        const pgid = self.pgid orelse self.pid;
        const number: posix.SIG = @fromBackingInt(@as(u32, signal_number));
        const rc = c.kill(-pgid, number);
        const delivered = rc == 0 or c.errno(rc) != .PERM;
        self.signalLeavers(pgid, number);
        return delivered;
    }

    /// Signals the children that were started in the group `pgid` and are in
    /// another one now. That other group is never signalled. `SIGKILL` goes to
    /// every child, which one that moves between the look and the signal needs
    /// and which the others do not notice. The caller holds both locks.
    fn signalLeavers(self: *Status, pgid: pid_t, number: posix.SIG) void {
        var cursor = live.first;
        while (cursor) |node| : (cursor = node.next) {
            const status: *Status = @alignCast(@fieldParentPtr("node", node));
            if (status.pgid != pgid) continue;
            if (status != self) status.mutex.lockUncancelable(status.io);
            defer if (status != self) status.mutex.unlock(status.io);
            if (status.term != null) continue;
            if (number == .KILL or @import("post_fork.zig").processGroup(status.pid) != pgid) _ = status.signal_fn(status.pid, @intCast(@intFromEnum(number)));
        }
    }

    pub fn cancel(self: *Status, io: std.Io, grace: std.Io.Duration) WaitError!?Term {
        _ = self.signal(@intFromEnum(posix.SIG.TERM));
        if (try self.wait(io, .{ .duration = .{ .raw = grace, .clock = .awake } })) |term| return term;
        _ = self.signal(@intFromEnum(posix.SIG.KILL));
        return self.wait(io, .none);
    }

    /// Sends `SIGKILL` to the process group at once, with no grace period,
    /// or to the child alone when it leads no group, then reaps the child.
    /// The group is signalled even after the leader was reaped, because
    /// descendants can outlive it.
    pub fn killGroup(self: *Status, io: std.Io) WaitError!Term {
        self.sendGroupKill();
        return (try self.wait(io, .none)).?;
    }

    pub fn sendGroupKill(self: *Status) void {
        self.lock();
        defer self.unlock();
        if (self.lost) return;
        const pgid = self.pgid orelse {
            if (self.term == null) _ = c.kill(self.pid, .KILL);
            return;
        };
        _ = c.kill(-pgid, .KILL);
        self.signalLeavers(pgid, .KILL);
    }

    /// Sends `SIGTERM` to the process group, or to the child alone when it
    /// leads no group, and waits up to `grace` for the leader. The group is
    /// sent `SIGKILL` only if the leader is still running when the grace
    /// period ends, so a descendant that ignores `SIGTERM` outlives a leader
    /// that exits within it.
    pub fn cancelGroup(self: *Status, io: std.Io, grace: std.Io.Duration) WaitError!?Term {
        const pgid = self.pgid orelse return self.cancel(io, grace);
        const term_signal: posix.SIG = @fromBackingInt(@as(u32, @intFromEnum(posix.SIG.TERM)));
        const kill_signal: posix.SIG = @fromBackingInt(@as(u32, @intFromEnum(posix.SIG.KILL)));
        self.killOwnGroup(pgid, term_signal);
        if (try self.wait(io, .{ .duration = .{ .raw = grace, .clock = .awake } })) |term| return term;
        self.killOwnGroup(pgid, kill_signal);
        const term = try self.wait(io, .none);
        self.killOwnGroup(pgid, kill_signal);
        return term;
    }

    fn killOwnGroup(self: *Status, pgid: pid_t, number: posix.SIG) void {
        self.lock();
        defer self.unlock();
        if (self.lost) return;
        _ = c.kill(-pgid, number);
        self.signalLeavers(pgid, number);
    }
};

test "diagnostic wait distinguishes ready wake, cached term suppression, and deadline" {
    const io = std.testing.io;
    var status: Status = .{ .pid = c.getpid(), .pgid = null, .io = io, .term = .{ .exited = 7 } };
    var pipe: [2]posix.fd_t = undefined;
    try std.testing.expectEqual(@as(c_int, 0), c.pipe(&pipe));
    defer for (pipe) |fd| {
        _ = c.close(fd);
    };
    try std.testing.expectEqual(@as(isize, 1), c.write(pipe[1], "!", 1));

    var observed: WaitObservation = .{};
    try std.testing.expect(try status.waitWokenObserved(io, .none, pipe[0], &observed) == null);
    try std.testing.expectEqual(WaitObservation.Cause.wake, observed.cause);
    try std.testing.expect(observed.terminal_observed and observed.terminal_suppressed);
    try std.testing.expect(observed.suppression_revents != 0 and observed.wake_revents != 0);

    // Scope deadline zero in this independent observation unit control only;
    // the frozen ending fixture and its 300 ms limit never change.
    observed = .{};
    const due: std.Io.Timeout = .{ .deadline = std.Io.Clock.Timestamp.now(io, .awake) };
    try std.testing.expect(try status.waitWokenObserved(io, due, pipe[0], &observed) == null);
    try std.testing.expectEqual(WaitObservation.Cause.deadline, observed.cause);
    try std.testing.expect(observed.terminal_observed and observed.terminal_suppressed);
    try std.testing.expect(observed.suppression_revents != 0);
    try std.testing.expectEqual(@as(u16, 0), observed.wake_revents);

    // The cached term remains intact after both prior null returns.
    observed = .{};
    const term = (try status.waitWokenObserved(io, .none, null, &observed)).?;
    try std.testing.expectEqual(@as(u32, 7), term.exited);
    try std.testing.expectEqual(WaitObservation.Cause.term, observed.cause);
    try std.testing.expect(observed.terminal_observed and !observed.terminal_suppressed);
}
