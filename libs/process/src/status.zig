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

pub const SignalFn = *const fn (pid: pid_t, signal: u8) bool;

pub fn killProcess(pid: pid_t, signal_number: u8) bool {
    const signal: posix.SIG = @fromBackingInt(@as(u32, signal_number));
    const rc = c.kill(pid, signal);
    return rc == 0 or c.errno(rc) != .PERM;
}

pub const WaitError = error{Canceled} || std.Io.Cancelable;

pub const Status = struct {
    pid: pid_t,
    pgid: ?pid_t,
    io: std.Io,
    mutex: std.Io.Mutex = std.Io.Mutex.init,
    term: ?Term = null,
    notification: ?Term = null,
    signal_fn: SignalFn = killProcess,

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
        const rc = c.waitpid(self.pid, &raw, flags);
        if (rc != self.pid) return null;
        const status: u32 = @bitCast(raw);
        const term: Term = if (c.W.IFSIGNALED(status))
            .{ .signal = @intCast(@intFromEnum(c.W.TERMSIG(status))) }
        else if (c.W.IFSTOPPED(status))
            .{ .stopped = @intCast(@intFromEnum(c.W.STOPSIG(status))) }
        else
            .{ .exited = c.W.EXITSTATUS(status) };
        switch (term) {
            .stopped => self.notification = term,
            else => self.term = term,
        }
        return term;
    }

    pub fn tryWait(self: *Status) ?Term {
        const term = self.reap() orelse return null;
        return if (term == .stopped) null else term;
    }

    pub fn wait(self: *Status, io: std.Io, timeout: std.Io.Timeout) WaitError!?Term {
        const deadline = timeout.toDeadline(io);
        if (self.tryWait()) |term| return term;
        const pidfd: ?posix.fd_t = if (@import("builtin").os.tag == .linux) fd: {
            const linux = std.os.linux;
            const rc = linux.pidfd_open(self.pid, 0);
            break :fd if (linux.errno(rc) == .SUCCESS) @intCast(rc) else null;
        } else null;
        defer if (pidfd) |fd| {
            _ = c.close(fd);
        };
        while (true) : (if (self.tryWait()) |term| return term) {
            if (deadline == .deadline and std.Io.Clock.Timestamp.untilNow(deadline.deadline, io).raw.nanoseconds >= 0) return null;
            if (pidfd) |fd| {
                var ready = [1]posix.pollfd{.{ .fd = fd, .events = posix.POLL.IN, .revents = 0 }};
                const rc = c.poll(&ready, ready.len, 2);
                if (rc > 0) {
                    try io.checkCancel();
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
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.term != null) return false;
        return self.signal_fn(self.pid, signal_number);
    }

    pub fn signalGroup(self: *Status, signal_number: u8) bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.term != null) return false;
        const pgid = self.pgid orelse self.pid;
        const number: posix.SIG = @fromBackingInt(@as(u32, signal_number));
        const rc = c.kill(-pgid, number);
        return rc == 0 or c.errno(rc) != .PERM;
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
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const target: pid_t = if (self.pgid) |pgid| -pgid else if (self.term == null) self.pid else return;
        _ = c.kill(target, .KILL);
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
        _ = c.kill(-pgid, term_signal);
        if (try self.wait(io, .{ .duration = .{ .raw = grace, .clock = .awake } })) |term| return term;
        _ = c.kill(-pgid, kill_signal);
        const term = try self.wait(io, .none);
        _ = c.kill(-pgid, kill_signal);
        return term;
    }
};
