//! Descriptors that no command inherits by accident.
//!
//! A descriptor that is opened first and marked close-on-exec afterwards is open
//! in every command that another thread forks in between. A pipe then doesn't end
//! before that command does. Linux opens and marks in one call. macOS has no such
//! call for pipes and sockets, so there `gate` keeps `fork` out of the gap.
//!
//! `gate` is held only here and in `fork`, across calls that don't block. The
//! child of a `fork` never takes it: it runs `post_fork` and then execs.

const std = @import("std");
const builtin = @import("builtin");

const c = std.c;
const posix = std.posix;
const fd_t = posix.fd_t;

const marks_at_once = builtin.os.tag == .linux;

const Gate = struct {
    mutex: if (marks_at_once) void else c.pthread_mutex_t = if (marks_at_once) {} else .{},

    fn enter(self: *Gate) void {
        if (!marks_at_once) std.debug.assert(c.pthread_mutex_lock(&self.mutex) == .SUCCESS);
    }

    fn leave(self: *Gate) void {
        if (!marks_at_once) std.debug.assert(c.pthread_mutex_unlock(&self.mutex) == .SUCCESS);
    }
};

var gate: Gate = .{};

/// Runs in tests while a new descriptor is open and, on macOS, not yet marked.
pub var in_gap: if (builtin.is_test) ?*const fn () void else void = if (builtin.is_test) null else {};

pub fn pipe(ends: *[2]fd_t) posix.E {
    gate.enter();
    defer gate.leave();
    const code = c.errno(if (marks_at_once) c.pipe2(ends, .{ .CLOEXEC = true }) else c.pipe(ends));
    return if (code == .SUCCESS) mark(ends) else code;
}

pub fn socket(domain: c_uint, kind: c_uint, protocol: c_uint, fd: *fd_t) posix.E {
    gate.enter();
    defer gate.leave();
    const opened = c.socket(domain, if (marks_at_once) kind | c.SOCK.CLOEXEC else kind, protocol);
    const code = c.errno(opened);
    if (code != .SUCCESS) return code;
    fd.* = opened;
    return mark(fd[0..1]);
}

pub fn accept(listener: fd_t, fd: *fd_t) posix.E {
    gate.enter();
    defer gate.leave();
    const opened = if (marks_at_once) c.accept4(listener, null, null, c.SOCK.CLOEXEC) else c.accept(listener, null, null);
    const code = c.errno(opened);
    if (code != .SUCCESS) return code;
    fd.* = opened;
    return mark(fd[0..1]);
}

pub fn socketPair(domain: c_uint, kind: c_uint, protocol: c_uint, ends: *[2]fd_t) posix.E {
    gate.enter();
    defer gate.leave();
    const code = c.errno(c.socketpair(domain, if (marks_at_once) kind | c.SOCK.CLOEXEC else kind, protocol, ends));
    return if (code == .SUCCESS) mark(ends) else code;
}

/// `fork` for a child that execs. No descriptor from this file is unmarked in it.
pub fn fork() posix.pid_t {
    gate.enter();
    const pid = c.fork();
    if (pid != 0) gate.leave();
    return pid;
}

/// Closes all of `fds` when it fails.
fn mark(fds: []const fd_t) posix.E {
    if (builtin.is_test) if (in_gap) |run| run();
    if (marks_at_once) return .SUCCESS;
    for (fds) |fd| {
        const code = c.errno(c.fcntl(fd, c.F.SETFD, @as(c_int, c.FD_CLOEXEC)));
        if (code == .SUCCESS) continue;
        for (fds) |open| _ = c.close(open);
        return code;
    }
    return .SUCCESS;
}
