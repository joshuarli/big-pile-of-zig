const std = @import("std");

const c = std.c;
const posix = std.posix;
const fd_t = posix.fd_t;
const pid_t = posix.pid_t;
const post_fork = @import("post_fork.zig");

extern "c" fn tcsetpgrp(fd: c_int, pgrp: c_int) c_int;
extern "c" fn getgroups(count: c_int, groups: ?[*]c.gid_t) c_int;

pub const MaskError = error{InvalidSignal} || std.Io.Cancelable;

pub const SignalMask = struct {
    set: posix.sigset_t,

    pub fn empty() SignalMask {
        return .{ .set = posix.sigemptyset() };
    }

    pub fn full() SignalMask {
        return .{ .set = posix.sigfillset() };
    }

    pub fn adding(self: SignalMask, signal: u8) MaskError!SignalMask {
        if (signal == 0 or signal > @as(u8, @intCast(c.NSIG))) return error.InvalidSignal;
        var copy = self;
        posix.sigaddset(&copy.set, @as(posix.SIG, @fromBackingInt(@as(u32, signal))));
        return copy;
    }

    pub fn contains(self: SignalMask, signal: u8) bool {
        return posix.sigismember(&self.set, @fromBackingInt(@as(c_int, @intCast(signal))));
    }

    pub fn apply(self: SignalMask, how: u32) SignalMask {
        var previous: posix.sigset_t = undefined;
        posix.sigprocmask(how, &self.set, &previous);
        return .{ .set = previous };
    }

    pub fn restore(previous: SignalMask) void {
        posix.sigprocmask(posix.SIG.SETMASK, &previous.set, null);
    }

    pub fn blockAll() SignalMask {
        return full().apply(posix.SIG.BLOCK);
    }
};

pub const GroupError = error{ AccessDenied, NoSuchProcess, Unexpected };

pub fn setProcessGroup(pid: pid_t, pgid: pid_t) GroupError!void {
    const rc = c.setpgid(pid, pgid);
    switch (c.errno(rc)) {
        .SUCCESS => {},
        .ACCES, .PERM => return error.AccessDenied,
        .SRCH => return error.NoSuchProcess,
        else => return error.Unexpected,
    }
}

pub const TerminalError = error{ NotATerminal, NotAPgrpMember, Unexpected };

pub fn terminalProcessGroup(fd: fd_t) TerminalError!pid_t {
    return post_fork.terminalProcessGroup(fd) orelse error.NotATerminal;
}

pub fn setTerminalProcessGroup(fd: fd_t, pgid: pid_t) TerminalError!void {
    var blocked = SignalMask.empty().adding(@intFromEnum(posix.SIG.TTOU)) catch return error.Unexpected;
    const previous = blocked.apply(posix.SIG.BLOCK);
    defer SignalMask.restore(previous);
    while (true) {
        const rc = tcsetpgrp(fd, @intCast(pgid));
        switch (c.errno(rc)) {
            .SUCCESS => return,
            .INTR => continue,
            .NOTTY => return error.NotATerminal,
            .PERM => return error.NotAPgrpMember,
            else => return error.Unexpected,
        }
    }
}

pub fn processGroup(pid: pid_t) ?pid_t {
    return post_fork.processGroup(pid);
}

pub fn sessionId(pid: pid_t) ?pid_t {
    return post_fork.sessionId(pid);
}

pub fn isSignalIgnored(signal: u8) bool {
    if (signal == @intFromEnum(posix.SIG.KILL) or signal == @intFromEnum(posix.SIG.STOP)) return false;
    var action: posix.Sigaction = undefined;
    posix.sigaction(@fromBackingInt(@as(c_int, @intCast(signal))), null, &action);
    return action.handler.handler == posix.SIG.IGN;
}

pub fn setSignalIgnored(signal: u8) void {
    setDisposition(signal, posix.SIG.IGN);
}

pub fn setSignalDefault(signal: u8) void {
    setDisposition(signal, posix.SIG.DFL);
}

fn setDisposition(signal: u8, handler: ?posix.Sigaction.handler_fn) void {
    const action: posix.Sigaction = .{
        .handler = .{ .handler = handler },
        .mask = posix.sigemptyset(),
        .flags = 0,
    };
    posix.sigaction(@fromBackingInt(@as(c_int, @intCast(signal))), &action, null);
}

pub fn supplementaryGroups(gpa: std.mem.Allocator) ![]c.gid_t {
    const count = getgroups(0, null);
    if (count < 0) return error.Unexpected;
    const groups = try gpa.alloc(c.gid_t, @intCast(count));
    errdefer gpa.free(groups);
    const filled = getgroups(count, groups.ptr);
    if (filled < 0) return error.Unexpected;
    return gpa.realloc(groups, @intCast(filled));
}
