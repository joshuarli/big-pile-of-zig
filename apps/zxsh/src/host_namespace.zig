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

const kind_names = [_][]const u8{ "mnt", "uts", "ipc", "net", "pid", "user", "cgroup", "time" };

/// One namespace that a process holds, with the process of the lowest number
/// that the caller may look at.
pub const Held = struct {
    inode: u64,
    kind: []const u8,
    path: [:0]const u8,
    count: i64,
    pid: i64,
    parent_pid: i64,
    uid: i64,
    command: []const u8,
    /// The parent pid or user namespace, and the user namespace that owns this
    /// one. Zero stands for none and for one that the caller may not see.
    parent: u64 = 0,
    owner: u64 = 0,
    netnsid: ?i64 = null,
    mounted_at: []const []const u8 = &.{},

    fn before(_: void, a: Held, b: Held) bool {
        return if (a.inode != b.inode) a.inode < b.inode else std.mem.order(u8, a.kind, b.kind) == .lt;
    }
};

const Link = struct { kind: []const u8, inode: u64 };
const Bound = struct { kind: []const u8, inode: u64, target: []const u8 };

/// The namespaces of all processes, or those of `only` with the count of every
/// process. Processes that end meanwhile, or that the caller may not look at,
/// are left out.
pub fn held(arena: std.mem.Allocator, only: ?i64) error{OutOfMemory}!union(enum) { namespaces: []Held, errno: std.posix.E } {
    const proc = std.c.opendir("/proc") orelse return .{ .errno = std.posix.errno(@as(c_int, -1)) };
    defer _ = std.c.closedir(proc);
    var pids: std.ArrayList(i64) = .empty;
    while (std.c.readdir(proc)) |entry| {
        const name = std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&entry.name)), 0);
        try pids.append(arena, std.fmt.parseInt(i64, name, 10) catch continue);
    }
    std.mem.sort(i64, pids.items, {}, std.sort.asc(i64));
    var found: std.ArrayList(Held) = .empty;
    var wanted: [kind_names.len]Link = undefined;
    const filter: ?[]const Link = if (only) |pid| links(pid, &wanted) else null;
    for (pids.items) |pid| {
        var storage: [kind_names.len]Link = undefined;
        var holder: ?Holder = null;
        for (links(pid, &storage)) |link| {
            const known = for (found.items) |*namespace| {
                if (namespace.inode == link.inode and std.mem.eql(u8, namespace.kind, link.kind)) break namespace;
            } else null;
            if (known) |namespace| {
                namespace.count += 1;
                continue;
            }
            if (holder == null) holder = try Holder.read(arena, pid);
            const process_facts = holder orelse break;
            try found.append(arena, .{
                .inode = link.inode, .kind = link.kind, .count = 1, .pid = pid,
                .path = try std.fmt.allocPrintSentinel(arena, "/proc/{d}/ns/{s}", .{ pid, link.kind }, 0),
                .parent_pid = process_facts.parent, .uid = process_facts.uid, .command = process_facts.command,
            });
        }
    }
    const bound = try boundFiles(arena);
    var kept: usize = 0;
    for (found.items) |namespace| {
        if (filter) |allowed| if (for (allowed) |link| {
            if (link.inode == namespace.inode and std.mem.eql(u8, link.kind, namespace.kind)) break false;
        } else true) continue;
        found.items[kept] = namespace;
        try describe(arena, &found.items[kept], bound);
        kept += 1;
    }
    std.mem.sort(Held, found.items[0..kept], {}, Held.before);
    return .{ .namespaces = found.items[0..kept] };
}

fn describe(arena: std.mem.Allocator, namespace: *Held, bound: []const Bound) error{OutOfMemory}!void {
    var targets: std.ArrayList([]const u8) = .empty;
    for (bound) |file| if (file.inode == namespace.inode and std.mem.eql(u8, file.kind, namespace.kind)) try targets.append(arena, file.target);
    namespace.mounted_at = targets.items;
    const fd = std.c.open(namespace.path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    if (fd < 0) return;
    defer _ = std.c.close(fd);
    const get_owner = 0xb701;
    const get_parent = 0xb702;
    if (std.mem.eql(u8, namespace.kind, "pid") or std.mem.eql(u8, namespace.kind, "user")) namespace.parent = relatedInode(fd, get_parent);
    namespace.owner = relatedInode(fd, get_owner);
    if (std.mem.eql(u8, namespace.kind, "net")) namespace.netnsid = networkId(fd);
}

/// What `/proc/PID/ns` names, as in `net:[4026531840]`.
fn links(pid: i64, storage: *[kind_names.len]Link) []const Link {
    var count: usize = 0;
    for (kind_names) |kind| {
        var path_buffer: [48]u8 = undefined;
        const path = std.fmt.bufPrintSentinel(&path_buffer, "/proc/{d}/ns/{s}", .{ pid, kind }, 0) catch unreachable;
        var target: [64]u8 = undefined;
        const size = std.c.readlink(path, &target, target.len);
        if (size <= 0) continue;
        const file = parseName(target[0..@intCast(size)]) orelse continue;
        storage[count] = .{ .kind = kind, .inode = file.inode };
        count += 1;
    }
    return storage[0..count];
}

fn parseName(text: []const u8) ?Link {
    const open = std.mem.indexOf(u8, text, ":[") orelse return null;
    if (!std.mem.endsWith(u8, text, "]") or text.len < open + 3) return null;
    return .{ .kind = text[0..open], .inode = std.fmt.parseInt(u64, text[open + 2 .. text.len - 1], 10) catch return null };
}

const Holder = struct {
    parent: i64,
    uid: i64,
    command: []const u8,

    fn read(arena: std.mem.Allocator, pid: i64) error{OutOfMemory}!?Holder {
        const stat = try procFile(arena, pid, "stat") orelse return null;
        // The name before it can hold spaces and parentheses.
        const name_end = std.mem.lastIndexOfScalar(u8, stat, ')') orelse return null;
        var fields = std.mem.tokenizeAny(u8, stat[name_end + 1 ..], " \n");
        _ = fields.next();
        const parent = std.fmt.parseInt(i64, fields.next() orelse return null, 10) catch return null;
        var path_buffer: [32]u8 = undefined;
        const path = std.fmt.bufPrintSentinel(&path_buffer, "/proc/{d}", .{pid}, 0) catch unreachable;
        var facts: std.os.linux.Statx = undefined;
        if (std.os.linux.errno(std.os.linux.statx(std.os.linux.AT.FDCWD, path, 0, .{ .UID = true }, &facts)) != .SUCCESS) return null;
        const words = try arena.dupe(u8, try procFile(arena, pid, "cmdline") orelse "");
        std.mem.replaceScalar(u8, words, 0, ' ');
        const command = std.mem.trimEnd(u8, words, " ");
        return .{ .parent = parent, .uid = facts.uid, .command = if (command.len != 0) command else name: {
            const comm = try procFile(arena, pid, "comm") orelse return null;
            break :name try std.fmt.allocPrint(arena, "[{s}]", .{std.mem.trimEnd(u8, comm, " \t\r\n")});
        } };
    }
};

fn procFile(arena: std.mem.Allocator, pid: i64, name: []const u8) error{OutOfMemory}!?[]u8 {
    var path_buffer: [48]u8 = undefined;
    return readFile(arena, std.fmt.bufPrintSentinel(&path_buffer, "/proc/{d}/{s}", .{ pid, name }, 0) catch unreachable);
}

fn readFile(arena: std.mem.Allocator, path: [:0]const u8) error{OutOfMemory}!?[]u8 {
    const fd = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    if (fd < 0) return null;
    defer _ = std.c.close(fd);
    var text: std.ArrayList(u8) = .empty;
    while (true) {
        try text.ensureUnusedCapacity(arena, 4096);
        const space = text.unusedCapacitySlice();
        const count = std.c.read(fd, space.ptr, space.len);
        switch (std.posix.errno(count)) {
            .SUCCESS => if (count == 0) return text.items else {
                text.items.len += @intCast(count);
            },
            .INTR => {},
            else => return null,
        }
    }
}

/// The inode of the namespace that `request` gives for `fd`.
fn relatedInode(fd: std.posix.fd_t, request: u32) u64 {
    const linux = std.os.linux;
    const rc = linux.ioctl(fd, request, 0);
    if (linux.errno(rc) != .SUCCESS) return 0;
    const related: std.posix.fd_t = @intCast(rc);
    defer _ = std.c.close(related);
    var facts: linux.Statx = undefined;
    return if (linux.errno(linux.statx(related, "", linux.AT.EMPTY_PATH, .{ .INO = true }, &facts)) == .SUCCESS) facts.ino else 0;
}

/// The number that this network namespace has for the one behind `fd`.
fn networkId(fd: std.posix.fd_t) ?i64 {
    const new_id = 88;
    const get_id = 90;
    const attribute_id = 1;
    const attribute_fd = 3;
    var socket: std.posix.fd_t = undefined;
    if (process.descriptors.socket(std.c.AF.NETLINK, std.c.SOCK.RAW, 0, &socket) != .SUCCESS) return null;
    defer _ = std.c.close(socket);
    const Header = extern struct { length: u32, kind: u16, flags: u16, sequence: u32, port: u32 };
    const Attribute = extern struct { length: u16, kind: u16, value: i32 };
    const Request = extern struct { header: Header, family: u32 = 0, attribute: Attribute };
    const request: Request = .{
        .header = .{ .length = @sizeOf(Request), .kind = get_id, .flags = 1, .sequence = 1, .port = 0 },
        .attribute = .{ .length = 8, .kind = attribute_fd, .value = fd },
    };
    if (std.c.send(socket, &request, @sizeOf(Request), 0) < 0) return null;
    var buffer: [256]u8 align(4) = undefined;
    const received = std.c.recv(socket, &buffer, buffer.len, 0);
    if (received < @sizeOf(Header) + 4) return null;
    const reply = buffer[0..@intCast(received)];
    if (std.mem.bytesToValue(Header, reply[0..@sizeOf(Header)]).kind != new_id) return null;
    var at: usize = @sizeOf(Header) + 4;
    while (at + 4 <= reply.len) {
        const length = std.mem.bytesToValue(u16, reply[at..][0..2]);
        if (length < 4) return null;
        if (std.mem.bytesToValue(u16, reply[at + 2 ..][0..2]) == attribute_id and at + 8 <= reply.len) {
            const id = std.mem.bytesToValue(i32, reply[at + 4 ..][0..4]);
            return if (id == -1) null else id;
        }
        at += std.mem.alignForward(usize, length, 4);
    }
    return null;
}

/// Where namespace files are bound, in the order of the mount table.
fn boundFiles(arena: std.mem.Allocator) error{OutOfMemory}![]const Bound {
    const table = try readFile(arena, "/proc/self/mountinfo") orelse return &.{};
    var bound: std.ArrayList(Bound) = .empty;
    var lines = std.mem.splitScalar(u8, table, '\n');
    while (lines.next()) |line| {
        const separator = std.mem.indexOf(u8, line, " - ") orelse continue;
        if (!std.mem.startsWith(u8, line[separator + 3 ..], "nsfs ")) continue;
        var fields = std.mem.splitScalar(u8, line[0..separator], ' ');
        for (0..3) |_| _ = fields.next();
        const file = parseName(fields.next() orelse continue) orelse continue;
        try bound.append(arena, .{ .kind = file.kind, .inode = file.inode, .target = fields.next() orelse continue });
    }
    return bound.items;
}
