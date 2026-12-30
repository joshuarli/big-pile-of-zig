const std = @import("std");
const builtin = @import("builtin");

const c = std.c;
const posix = std.posix;
const fd_t = posix.fd_t;
const pid_t = posix.pid_t;

extern "c" fn tcsetpgrp(fd: c_int, pgrp: c_int) c_int;
extern "c" fn tcgetpgrp(fd: c_int) c_int;
extern "c" fn getpgrp() c_int;
extern "c" fn getpgid(pid: pid_t) pid_t;
extern "c" fn getsid(pid: pid_t) pid_t;
extern "c" fn setgroups(count: c_int, groups: [*]const c.gid_t) c_int;
extern "c" fn setresuid(real: c.uid_t, effective: c.uid_t, saved: c.uid_t) c_int;
extern "c" fn setresgid(real: c.gid_t, effective: c.gid_t, saved: c.gid_t) c_int;
extern "c" fn getgroups(count: c_int, groups: ?[*]c.gid_t) c_int;

pub const tiocsctty: c_ulong = if (builtin.os.tag == .linux)
    @intCast(std.os.linux.T.IOCSCTTY)
else
    0x20007461;

pub const Stage = enum(u32) {
    detach,
    controlling_terminal,
    descriptors,
    credentials,
    chdir,
    exec,
    signal_disposition,
    cgroup,
    confinement,
};

pub const Failure = extern struct {
    stage: Stage,
    errno: u32,
};

/// The identity a child takes as the last step before it executes.
pub const Credentials = struct {
    uid: c.uid_t,
    gid: c.gid_t,
    /// The complete supplementary group list, which replaces the inherited one.
    groups: []const c.gid_t,

    /// Sets the real, effective and saved IDs of the calling process.
    pub fn take(credentials: Credentials) posix.E {
        if (builtin.os.tag != .linux) return .OPNOTSUPP;
        const ids = credentials;
        if (setgroups(@intCast(ids.groups.len), ids.groups.ptr) != 0 or
            setresgid(ids.gid, ids.gid, ids.gid) != 0 or
            setresuid(ids.uid, ids.uid, ids.uid) != 0) return c.errno(@as(c_int, -1));
        return .SUCCESS;
    }
};

pub const Setup = struct {
    argv: [*:null]const ?[*:0]const u8,
    envp: [*:null]const ?[*:0]const u8,
    candidates: []const [*:0]const u8,
    executable_fd: ?fd_t = null,
    cwd: ?[*:0]const u8,
    report_fd: fd_t,
    child_fds: [3]fd_t,
    close_fds: []const fd_t,
    inherited_fd: ?fd_t = null,
    private_inherited_fd: ?fd_t = null,
    process_group: ?pid_t,
    join_process_group: bool,
    new_session: bool,
    controlling_tty: ?fd_t,
    foreground_tty: ?fd_t,
    groups: []const c.gid_t,
    gid: ?c.gid_t,
    uid: ?c.uid_t,
    umask: ?c.mode_t,
    address_space: ?u64 = null,
    credentials: ?Credentials = null,
    default_signals: []const u8,
    ignored_signals: []const u8,
    sigpipe_ignored: bool,
    cpu_scope: ?struct { directory: fd_t, fixture: bool } = null,
    landlock_fd: ?fd_t = null,
    signal_mask: posix.sigset_t,
};

pub fn run(setup: *const Setup) noreturn {
    if (perform(setup, true)) |failed| reportAndExit(setup.report_fd, failed);
    c._exit(0);
}

pub fn verify(setup: *const Setup) ?Failure {
    return perform(setup, false);
}

fn perform(setup: *const Setup, exec: bool) ?Failure {
    var report = setup.report_fd;
    const first_free: fd_t = 3;
    if (report < first_free) {
        report = c.fcntl(report, c.F.DUPFD_CLOEXEC, @as(c_int, first_free));
        if (report < 0) return failure(.descriptors);
    }

    if (setup.cpu_scope) |scope| {
        const code = @import("cpu_scope.zig").join(scope.directory, scope.fixture);
        if (code != .SUCCESS) return .{ .stage = .cgroup, .errno = @backingInt(code) };
    }

    for (setup.default_signals) |number| {
        setDisposition(number, posix.SIG.DFL);
    }
    for (setup.ignored_signals) |number| {
        setDisposition(number, posix.SIG.IGN);
    }
    setDisposition(@intFromEnum(posix.SIG.PIPE), if (setup.sigpipe_ignored) posix.SIG.IGN else posix.SIG.DFL);

    if (setup.new_session or setup.controlling_tty != null) {
        if (c.setsid() < 0) return failure(.detach);
        if (setup.controlling_tty) |tty| {
            if (c.ioctl(tty, tiocsctty, @as(usize, 0)) != 0) return failure(.controlling_terminal);
        }
    } else if (setup.process_group) |pgid| {
        const target: pid_t = if (setup.join_process_group) pgid else 0;
        if (c.setpgid(0, target) != 0) return failure(.detach);
    }

    if (setup.foreground_tty) |tty| {
        _ = tcsetpgrp(tty, getpgrp());
    }

    if (setup.groups.len > 0) {
        if (setgroups(@intCast(setup.groups.len), setup.groups.ptr) != 0) return failure(.credentials);
    }
    if (setup.gid) |gid| if (c.setgid(gid) != 0) return failure(.credentials);
    if (setup.uid) |uid| if (c.setuid(uid) != 0) return failure(.credentials);
    if (setup.umask) |mask| _ = c.umask(mask);
    if (builtin.os.tag == .linux) if (setup.address_space) |bytes| {
        var bound: c.rlimit = undefined;
        if (c.getrlimit(.AS, &bound) != 0) return failure(.credentials);
        bound.max = @min(bound.max, bytes);
        bound.cur = bound.max;
        if (c.setrlimit(.AS, &bound) != 0) return failure(.credentials);
    };

    for (setup.child_fds, 0..) |source, target| {
        if (source < 0) continue;
        if (source != target) {
            if (c.dup2(source, @intCast(target)) < 0) return failure(.descriptors);
        } else if (c.fcntl(source, c.F.SETFD, @as(c_int, 0)) < 0) return failure(.descriptors);
    }
    for (setup.close_fds) |fd| {
        if (fd >= 3 and fd != report) _ = c.close(fd);
    }

    if (setup.inherited_fd) |fd| {
        if (fd < 3 or fd == report or c.fcntl(fd, c.F.SETFD, @as(c_int, 0)) < 0) return failure(.descriptors);
    }
    if (setup.private_inherited_fd) |fd| {
        // Child only: never clear the caller's CLOEXEC flag. The explicit
        // private socket must not collide with the ordinary inherited FD.
        if (fd < 3 or fd == report or setup.inherited_fd == fd or setup.executable_fd == fd)
            return failure(.descriptors);
        const flags = c.fcntl(fd, c.F.GETFD);
        if (flags < 0 or flags & c.FD_CLOEXEC == 0 or c.fcntl(fd, c.F.SETFD, @as(c_int, 0)) < 0)
            return failure(.descriptors);
    }

    if (setup.cwd) |directory| {
        if (c.chdir(directory) != 0) return failure(.chdir);
    }

    posix.sigprocmask(posix.SIG.SETMASK, &setup.signal_mask, null);
    if (setup.credentials) |credentials| {
        const code = credentials.take();
        if (code != .SUCCESS) return .{ .stage = .credentials, .errno = @intFromEnum(code) };
    }
    if (!exec) return null;

    if (comptime builtin.os.tag == .linux) if (setup.landlock_fd) |ruleset| {
        const code = confine(ruleset);
        if (code != .SUCCESS) return .{ .stage = .confinement, .errno = @intFromEnum(code) };
    };

    if (builtin.os.tag == .linux) if (setup.executable_fd) |fd| {
        const linux = std.os.linux;
        const rc = linux.syscall5(.execveat, @bitCast(@as(isize, fd)), @intFromPtr(""), @intFromPtr(setup.argv), @intFromPtr(setup.envp), linux.AT.EMPTY_PATH);
        return .{ .stage = .exec, .errno = @intFromEnum(linux.errno(rc)) };
    };

    var best: posix.E = .NOENT;
    for (setup.candidates) |candidate| {
        _ = c.execve(candidate, setup.argv, setup.envp);
        const err = c.errno(@as(c_int, -1));
        if (err != .NOENT and err != .NOTDIR) best = err;
    }
    return .{ .stage = .exec, .errno = @intFromEnum(best) };
}

fn setDisposition(number: u8, handler: ?posix.Sigaction.handler_fn) void {
    const signal: posix.SIG = @fromBackingInt(@intCast(number));
    if (signal == .KILL or signal == .STOP) return;
    const action: posix.Sigaction = .{
        .handler = .{ .handler = handler },
        .mask = posix.sigemptyset(),
        .flags = 0,
    };
    posix.sigaction(signal, &action, null);
}

/// Enters the ruleset's domain without new privileges, and leaves the command
/// no descriptor above standard error.
fn confine(ruleset: fd_t) std.os.linux.E {
    const linux = std.os.linux;
    const calls = [_]usize{
        linux.prctl(@intFromEnum(linux.PR.SET_NO_NEW_PRIVS), 1, 0, 0, 0),
        linux.syscall2(.landlock_restrict_self, @as(u32, @bitCast(ruleset)), 0),
        linux.syscall3(.close_range, 3, std.math.maxInt(u32), 1 << 2),
    };
    for (calls) |rc| {
        const code = linux.errno(rc);
        if (code != .SUCCESS) return code;
    }
    return .SUCCESS;
}

fn failure(stage: Stage) Failure {
    return .{ .stage = stage, .errno = @intFromEnum(c.errno(@as(c_int, -1))) };
}

fn reportAndExit(fd: fd_t, failed: Failure) noreturn {
    _ = c.write(fd, std.mem.asBytes(&failed), @sizeOf(Failure));
    c._exit(127);
}

pub fn processGroup(pid: pid_t) ?pid_t {
    const pgid = getpgid(pid);
    return if (pgid < 0) null else pgid;
}

pub fn sessionId(pid: pid_t) ?pid_t {
    const sid = getsid(pid);
    return if (sid < 0) null else sid;
}

pub fn terminalProcessGroup(fd: fd_t) ?pid_t {
    const pgid = tcgetpgrp(fd);
    return if (pgid < 0) null else @intCast(pgid);
}
