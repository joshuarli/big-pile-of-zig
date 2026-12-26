//! Linux namespace execution for `linux.run_in_namespaces`.

const std = @import("std");
const builtin = @import("builtin");
const process = @import("process");

pub const Propagation = enum {
    unchanged,
    private,
    shared,
    slave,
};

pub const Step = enum(u8) {
    exec = 0,
    unshare = 1,
    join = 2,
    setgroups_file = 3,
    uid_map = 4,
    gid_map = 5,
    fork = 6,
    propagation = 7,
    mount_proc = 8,
    root_directory = 9,
    chroot = 10,
    working_directory = 11,
    setgroups = 12,
    setgid = 13,
    setuid = 14,
    credentials = 15,
};

pub const Plan = struct {
    executable: []const u8,
    argv: []const []const u8,
    environ: *const std.process.Environ.Map,
    plan_cwd: ?[]const u8 = null,
    stdin_fd: ?std.posix.fd_t = null,
    stdout_fd: ?std.posix.fd_t = null,
    stderr_fd: ?std.posix.fd_t = null,
    inherited_fd: ?std.posix.fd_t = null,
    sigpipe_ignored: bool = false,
    /// Signals the command starts with at their default action.
    default_signals: []const u8 = &.{},
    unshare_flags: u32 = 0,
    join: []const []const u8 = &.{},
    map_root_user: bool = false,
    propagation: Propagation = .unchanged,
    mount_proc: ?[]const u8 = null,
    fork: bool = false,
    root: ?[]const u8 = null,
    cwd: ?[]const u8 = null,
    drop_groups: bool = false,
    uid: ?u32 = null,
    gid: ?u32 = null,
    credentials: ?process.Credentials = null,
};

pub const Outcome = union(enum) {
    exited: struct { code: u8, usage: process.Usage },
    signaled: struct { signal: u8, usage: process.Usage },
    exec_failed,
    open_failed: struct { path: []const u8, errno: i32 },
    step_failed: struct { step: Step, errno: i32 },
    nul_in_path: []const u8,
};

pub fn cloneFlag(name: []const u8) ?u32 {
    if (std.mem.eql(u8, name, "mnt")) return 0x00020000;
    if (std.mem.eql(u8, name, "uts")) return 0x04000000;
    if (std.mem.eql(u8, name, "ipc")) return 0x08000000;
    if (std.mem.eql(u8, name, "net")) return 0x40000000;
    if (std.mem.eql(u8, name, "pid")) return 0x20000000;
    if (std.mem.eql(u8, name, "user")) return 0x10000000;
    if (std.mem.eql(u8, name, "cgroup")) return 0x02000000;
    if (std.mem.eql(u8, name, "time")) return 0x00000080;
    return null;
}

pub fn formatStepMessage(allocator: std.mem.Allocator, step: Step, errno_val: i32, mount_proc: ?[]const u8) error{OutOfMemory}![]u8 {
    const what: []const u8 = switch (step) {
        .exec => "exec failed",
        .unshare => "unshare failed",
        .join => "reassociate to namespaces failed",
        .setgroups_file => "write failed /proc/self/setgroups",
        .uid_map => "write failed /proc/self/uid_map",
        .gid_map => "write failed /proc/self/gid_map",
        .fork => "fork failed",
        .propagation => "cannot change root filesystem propagation",
        .mount_proc => return std.fmt.allocPrint(allocator, "mount {s} failed: {s}", .{ mount_proc orelse "/proc", strerrorSlice(errno_val) }),
        .root_directory => "change directory by root file descriptor failed",
        .chroot => "chroot failed",
        .working_directory => "change directory by working directory file descriptor failed",
        .setgroups => "setgroups failed",
        .setgid => "setgid() failed",
        .setuid => "setuid() failed",
        .credentials => "cannot apply the child credentials",
    };
    return std.fmt.allocPrint(allocator, "{s}: {s}", .{ what, strerrorSlice(errno_val) });
}

pub fn formatOpenMessage(allocator: std.mem.Allocator, path: []const u8, errno_val: i32) error{OutOfMemory}![]u8 {
    return std.fmt.allocPrint(allocator, "cannot open {s}: {s}", .{ path, strerrorSlice(errno_val) });
}

extern "c" fn strerror(errnum: c_int) [*:0]const u8;

fn strerrorSlice(errno_val: i32) []const u8 {
    return std.mem.span(strerror(@intCast(errno_val)));
}

const ErrorPacket = extern struct {
    step: u8,
    errno: i32,
};

pub fn run(scratch: std.mem.Allocator, plan: Plan) error{OutOfMemory}!Outcome {
    if (comptime builtin.os.tag != .linux) unreachable;
    return runLinux(scratch, plan);
}

fn runLinux(scratch: std.mem.Allocator, plan: Plan) error{OutOfMemory}!Outcome {
    const linux = std.os.linux;

    const root_fd: ?std.posix.fd_t = if (plan.root) |path| switch (openReadonly(scratch, path)) {
        .fd => |fd| fd,
        .nul => return .{ .nul_in_path = path },
        .errno => |code| return .{ .open_failed = .{ .path = path, .errno = code } },
    } else null;
    defer if (root_fd) |fd| {
        _ = std.c.close(fd);
    };

    const cwd_fd: ?std.posix.fd_t = if (plan.cwd) |path| switch (openReadonly(scratch, path)) {
        .fd => |fd| fd,
        .nul => return .{ .nul_in_path = path },
        .errno => |code| return .{ .open_failed = .{ .path = path, .errno = code } },
    } else null;
    defer if (cwd_fd) |fd| {
        _ = std.c.close(fd);
    };

    var join_fds = try scratch.alloc(std.posix.fd_t, plan.join.len);
    var opened_joins: usize = 0;
    defer for (join_fds[0..opened_joins]) |fd| {
        _ = std.c.close(fd);
    };
    for (plan.join, 0..) |path, idx| {
        switch (openReadonly(scratch, path)) {
            .fd => |fd| {
                join_fds[idx] = fd;
                opened_joins += 1;
            },
            .nul => return .{ .nul_in_path = path },
            .errno => |code| return .{ .open_failed = .{ .path = path, .errno = code } },
        }
    }

    const mount_proc_z: ?[:0]const u8 = if (plan.mount_proc) |path| blk: {
        if (std.mem.indexOfScalar(u8, path, 0) != null) return .{ .nul_in_path = path };
        break :blk try scratch.dupeSentinel(u8, path, 0);
    } else null;

    const plan_cwd_z: ?[:0]const u8 = if (plan.plan_cwd) |path| blk: {
        if (std.mem.indexOfScalar(u8, path, 0) != null) return .{ .nul_in_path = path };
        break :blk try scratch.dupeSentinel(u8, path, 0);
    } else null;

    const exec_z = try scratch.dupeSentinel(u8, plan.executable, 0);
    var argv_ptrs = try scratch.alloc(?[*:0]const u8, plan.argv.len + 1);
    for (plan.argv, 0..) |arg, idx| {
        argv_ptrs[idx] = (try scratch.dupeSentinel(u8, arg, 0)).ptr;
    }
    argv_ptrs[plan.argv.len] = null;

    var env_list: std.ArrayList(?[*:0]const u8) = .empty;
    var env_it = plan.environ.iterator();
    while (env_it.next()) |entry| {
        const line = try std.fmt.allocPrintSentinel(scratch, "{s}={s}", .{ entry.key_ptr.*, entry.value_ptr.* }, 0);
        try env_list.append(scratch, line.ptr);
    }
    try env_list.append(scratch, null);

    var uid_map_buf: [64]u8 = undefined;
    var gid_map_buf: [64]u8 = undefined;
    const uid_map: []const u8 = if (plan.map_root_user)
        std.fmt.bufPrint(&uid_map_buf, "0 {d} 1\n", .{std.c.geteuid()}) catch unreachable
    else
        "";
    const gid_map: []const u8 = if (plan.map_root_user)
        std.fmt.bufPrint(&gid_map_buf, "0 {d} 1\n", .{std.c.getegid()}) catch unreachable
    else
        "";

    var err_pipe: [2]std.posix.fd_t = undefined;
    const pipe_rc = linux.pipe2(&err_pipe, .{ .CLOEXEC = true });
    if (linux.errno(pipe_rc) != .SUCCESS) {
        return .{ .step_failed = .{ .step = .fork, .errno = @intFromEnum(linux.errno(pipe_rc)) } };
    }

    const pid = std.c.fork();
    if (pid < 0) {
        const code: i32 = @intFromEnum(std.posix.errno(pid));
        _ = std.c.close(err_pipe[0]);
        _ = std.c.close(err_pipe[1]);
        return .{ .step_failed = .{ .step = .fork, .errno = code } };
    }

    if (pid == 0) {
        _ = std.c.close(err_pipe[0]);
        if (plan.inherited_fd) |fd| {
            if (fd < 3 or std.c.fcntl(fd, std.c.F.SETFD, @as(c_int, 0)) < 0) sendChildError(err_pipe[1], .exec, @intFromEnum(std.posix.E.BADF));
        }
        childApplyAndExec(
            err_pipe[1],
            exec_z.ptr,
            @ptrCast(argv_ptrs.ptr),
            @ptrCast(env_list.items.ptr),
            plan_cwd_z,
            plan.stdin_fd,
            plan.stdout_fd,
            plan.stderr_fd,
            plan.sigpipe_ignored,
            plan.default_signals,
            plan.unshare_flags,
            join_fds[0..opened_joins],
            plan.map_root_user,
            uid_map,
            gid_map,
            plan.fork,
            plan.propagation,
            mount_proc_z,
            root_fd,
            cwd_fd,
            plan.drop_groups,
            plan.uid,
            plan.gid,
            plan.credentials,
        );
    }

    _ = std.c.close(err_pipe[1]);
    var packet: ErrorPacket = undefined;
    const packet_bytes = std.mem.asBytes(&packet);
    var read_total: usize = 0;
    while (read_total < packet_bytes.len) {
        const n = std.c.read(err_pipe[0], packet_bytes.ptr + read_total, packet_bytes.len - read_total);
        if (n < 0) {
            if (std.posix.errno(n) == .INTR) continue;
            break;
        }
        if (n == 0) break;
        read_total += @intCast(n);
    }
    _ = std.c.close(err_pipe[0]);

    var wait_status: c_int = 0;
    var charged = std.mem.zeroes(std.c.rusage);
    while (true) {
        const waited = process.wait4(pid, &wait_status, 0, &charged);
        if (waited < 0 and std.posix.errno(waited) == .INTR) continue;
        break;
    }

    if (read_total == packet_bytes.len) {
        const step: Step = @enumFromInt(packet.step);
        if (step == .exec) return .exec_failed;
        return .{ .step_failed = .{ .step = step, .errno = packet.errno } };
    }

    if (std.c.W.IFSIGNALED(@bitCast(wait_status))) {
        return .{ .signaled = .{ .signal = @intCast(@intFromEnum(std.c.W.TERMSIG(@bitCast(wait_status)))), .usage = .of(charged) } };
    }
    if (std.c.W.IFEXITED(@bitCast(wait_status))) {
        return .{ .exited = .{ .code = @intCast(std.c.W.EXITSTATUS(@bitCast(wait_status))), .usage = .of(charged) } };
    }
    return .{ .exited = .{ .code = 1, .usage = .of(charged) } };
}

fn openReadonly(scratch: std.mem.Allocator, path: []const u8) union(enum) { fd: std.posix.fd_t, nul, errno: i32 } {
    if (std.mem.indexOfScalar(u8, path, 0) != null) return .nul;
    const path_z = scratch.dupeSentinel(u8, path, 0) catch return .{ .errno = @intFromEnum(std.posix.E.NOMEM) };
    const fd = std.c.open(path_z.ptr, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    if (fd < 0) return .{ .errno = @intFromEnum(std.posix.errno(fd)) };
    return .{ .fd = fd };
}

fn sendChildError(pipe_fd: std.posix.fd_t, step: Step, errno_val: i32) noreturn {
    var packet: ErrorPacket = .{ .step = @intFromEnum(step), .errno = errno_val };
    const bytes = std.mem.asBytes(&packet);
    var written: usize = 0;
    while (written < bytes.len) {
        const n = std.c.write(pipe_fd, bytes.ptr + written, bytes.len - written);
        if (n <= 0) break;
        written += @intCast(n);
    }
    std.c._exit(127);
}

fn writeChildFile(pipe_fd: std.posix.fd_t, path: [*:0]const u8, bytes: []const u8, step: Step) void {
    const fd = std.c.open(path, .{ .ACCMODE = .WRONLY, .CLOEXEC = true });
    if (fd < 0) sendChildError(pipe_fd, step, @intFromEnum(std.posix.errno(fd)));
    defer _ = std.c.close(fd);
    const n = std.c.write(fd, bytes.ptr, bytes.len);
    if (n < 0) sendChildError(pipe_fd, step, @intFromEnum(std.posix.errno(n)));
    if (@as(usize, @intCast(n)) != bytes.len) sendChildError(pipe_fd, step, @intFromEnum(std.posix.E.IO));
}

/// A copy of a descriptor doesn't have its close-on-exec mark, the descriptor itself does.
fn keepAs(fd: std.posix.fd_t, target: std.posix.fd_t) void {
    _ = if (fd == target) std.c.fcntl(fd, std.c.F.SETFD, @as(c_int, 0)) else std.c.dup2(fd, target);
}

fn childApplyAndExec(
    pipe_fd: std.posix.fd_t,
    exec_z: [*:0]const u8,
    argv: [*:null]const ?[*:0]const u8,
    envp: [*:null]const ?[*:0]const u8,
    plan_cwd_z: ?[:0]const u8,
    stdin_fd: ?std.posix.fd_t,
    stdout_fd: ?std.posix.fd_t,
    stderr_fd: ?std.posix.fd_t,
    sigpipe_ignored: bool,
    default_signals: []const u8,
    unshare_flags: u32,
    join_fds: []const std.posix.fd_t,
    map_root_user: bool,
    uid_map: []const u8,
    gid_map: []const u8,
    do_fork: bool,
    propagation: Propagation,
    mount_proc_z: ?[:0]const u8,
    root_fd: ?std.posix.fd_t,
    cwd_fd: ?std.posix.fd_t,
    drop_groups: bool,
    uid: ?u32,
    gid: ?u32,
    credentials: ?process.Credentials,
) noreturn {
    const linux = std.os.linux;

    if (stdin_fd) |fd| keepAs(fd, 0);
    if (stdout_fd) |fd| keepAs(fd, 1);
    if (stderr_fd) |fd| keepAs(fd, 2);

    const default: std.posix.Sigaction = .{ .handler = .{ .handler = std.posix.SIG.DFL }, .mask = std.posix.sigemptyset(), .flags = 0 };
    for (default_signals) |signal| _ = std.c.sigaction(@enumFromInt(signal), &default, null);
    if (!sigpipe_ignored) _ = std.c.sigaction(.PIPE, &default, null);

    if (unshare_flags != 0) {
        const rc = linux.syscall1(.unshare, unshare_flags);
        const err = linux.errno(rc);
        if (err != .SUCCESS) sendChildError(pipe_fd, .unshare, @intFromEnum(err));
    }

    for (join_fds) |fd| {
        const rc = linux.syscall2(.setns, @bitCast(@as(isize, fd)), 0);
        const err = linux.errno(rc);
        if (err != .SUCCESS) sendChildError(pipe_fd, .join, @intFromEnum(err));
    }

    if (map_root_user) {
        writeChildFile(pipe_fd, "/proc/self/setgroups", "deny", .setgroups_file);
        writeChildFile(pipe_fd, "/proc/self/uid_map", uid_map, .uid_map);
        writeChildFile(pipe_fd, "/proc/self/gid_map", gid_map, .gid_map);
    }

    if (do_fork) {
        const sub = std.c.fork();
        if (sub < 0) sendChildError(pipe_fd, .fork, @intFromEnum(std.posix.errno(sub)));
        if (sub > 0) {
            _ = std.c.close(pipe_fd);
            var status: c_int = 0;
            while (true) {
                const waited = std.c.waitpid(sub, &status, 0);
                if (waited < 0 and std.posix.errno(waited) == .INTR) continue;
                if (waited < 0) std.c._exit(1);
                break;
            }
            if (std.c.W.IFSIGNALED(@bitCast(status))) {
                const sig = std.c.W.TERMSIG(@bitCast(status));
                var empty_mask: std.c.sigset_t = undefined;
                _ = std.c.sigemptyset(&empty_mask);
                var sa: std.c.Sigaction = .{
                    .handler = .{ .handler = std.c.SIG.DFL },
                    .mask = empty_mask,
                    .flags = 0,
                };
                _ = std.c.sigaction(sig, &sa, null);
                var mask: std.c.sigset_t = undefined;
                _ = std.c.sigemptyset(&mask);
                _ = std.c.sigaddset(&mask, sig);
                _ = std.c.sigprocmask(std.c.SIG.UNBLOCK, &mask, null);
                _ = std.c.kill(std.c.getpid(), sig);
                std.c._exit(@intCast(128 + @intFromEnum(sig)));
            }
            if (std.c.W.IFEXITED(@bitCast(status))) {
                std.c._exit(@intCast(std.c.W.EXITSTATUS(@bitCast(status))));
            }
            std.c._exit(1);
        }
    }

    const ms_rec: u32 = 0x4000;
    const prop_flag: u32 = switch (propagation) {
        .unchanged => 0,
        .private => 1 << 18,
        .slave => 1 << 19,
        .shared => 1 << 20,
    };
    if (prop_flag != 0) {
        const rc = linux.mount("none", "/", null, ms_rec | prop_flag, 0);
        const err = linux.errno(rc);
        if (err != .SUCCESS) sendChildError(pipe_fd, .propagation, @intFromEnum(err));
    }

    if (mount_proc_z) |target| {
        const ms_flags: u32 = 2 | 4 | 8; // MS_NOSUID | MS_NODEV | MS_NOEXEC
        const rc = linux.mount("proc", target.ptr, "proc", ms_flags, 0);
        const err = linux.errno(rc);
        if (err != .SUCCESS) sendChildError(pipe_fd, .mount_proc, @intFromEnum(err));
    }

    if (root_fd) |fd| {
        const rc_cd = linux.syscall1(.fchdir, @bitCast(@as(isize, fd)));
        const err_cd = linux.errno(rc_cd);
        if (err_cd != .SUCCESS) sendChildError(pipe_fd, .root_directory, @intFromEnum(err_cd));
        const rc_ch = linux.syscall1(.chroot, @intFromPtr(@as([*:0]const u8, ".")));
        const err_ch = linux.errno(rc_ch);
        if (err_ch != .SUCCESS) sendChildError(pipe_fd, .chroot, @intFromEnum(err_ch));
    }

    if (cwd_fd) |fd| {
        const rc = linux.syscall1(.fchdir, @bitCast(@as(isize, fd)));
        const err = linux.errno(rc);
        if (err != .SUCCESS) sendChildError(pipe_fd, .working_directory, @intFromEnum(err));
    } else if (plan_cwd_z) |dir| {
        _ = std.c.chdir(dir.ptr);
    }

    if (drop_groups) {
        const rc = linux.syscall2(.setgroups, 0, 0);
        const err = linux.errno(rc);
        if (err != .SUCCESS) sendChildError(pipe_fd, .setgroups, @intFromEnum(err));
    }

    if (gid) |g| {
        if (std.c.setgid(g) != 0) sendChildError(pipe_fd, .setgid, std.c._errno().*);
    }

    if (uid) |u| {
        if (std.c.setuid(u) != 0) sendChildError(pipe_fd, .setuid, std.c._errno().*);
    }

    if (credentials) |identity| {
        const code = identity.take();
        if (code != .SUCCESS) sendChildError(pipe_fd, .credentials, @intFromEnum(code));
    }

    _ = std.c.execve(exec_z, argv, envp);
    sendChildError(pipe_fd, .exec, std.c._errno().*);
}
