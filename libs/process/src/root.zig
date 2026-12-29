const std = @import("std");
const builtin = @import("builtin");

pub const post_fork = @import("post_fork.zig");
pub const descriptors = @import("descriptors.zig");
pub const Status = @import("status.zig").Status;
pub const Term = @import("status.zig").Term;
pub const Usage = @import("status.zig").Usage;
pub const Reaped = @import("status.zig").Reaped;
pub const wait4 = @import("status.zig").wait4;
pub const reapAny = @import("status.zig").reapAny;
pub const SignalFn = @import("status.zig").SignalFn;
pub const killProcess = @import("status.zig").killProcess;
pub const job = @import("job.zig");
pub const CpuScope = @import("cpu_scope.zig").CpuScope;

const c = std.c;
const posix = std.posix;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const fd_t = posix.fd_t;
const pid_t = posix.pid_t;

comptime {
    const os = @import("builtin").os.tag;
    if (os != .linux and os != .macos) @compileError("libs/process supports Linux and macOS only");
}

pub const Credentials = post_fork.Credentials;
pub const Pid = pid_t;
pub const Signal = u8;

pub const Stream = union(enum) {
    inherit,
    ignore,
    pipe,
    file: Io.File,
};

pub const ProcessGroup = union(enum) {
    new,
    inherited,
    join: pid_t,
};

pub const SpawnOptions = struct {
    argv: []const []const u8,
    /// Linux only: the open file to execute, whatever its path names now. It
    /// is above the standard descriptors.
    executable_fd: ?fd_t = null,
    executable: ?[]const u8 = null,
    environ_map: ?*const std.process.Environ.Map = null,
    cwd: ?[]const u8 = null,
    stdin: Stream = .inherit,
    stdout: Stream = .pipe,
    stderr: Stream = .pipe,
    inherited_file: ?Io.File = null,
    /// One additional internal native-runner socket. It must already be
    /// CLOEXEC, remain caller-owned, and not alias any ordinary descriptor.
    private_inherited_socket: ?Io.File = null,
    process_group: ProcessGroup = .new,
    new_session: bool = false,
    controlling_tty: ?Io.File = null,
    foreground_tty: ?Io.File = null,
    supplementary_groups: []const c.gid_t = &.{},
    gid: ?c.gid_t = null,
    uid: ?c.uid_t = null,
    umask: ?c.mode_t = null,
    /// Lowers both `RLIMIT_AS` bounds of the child, on Linux.
    address_space: ?u64 = null,
    credentials: ?Credentials = null,
    /// Receives the errno of a launch that failed after the fork.
    refusal: ?*posix.E = null,
    default_signals: []const Signal = &.{},
    ignored_signals: []const Signal = &.{},
    /// Starts the child with no signal blocked instead of with those that the
    /// calling thread blocks.
    clear_signal_mask: bool = false,
    sigpipe_ignored: bool = false,
    cpu_scope: ?*CpuScope = null,
    /// A Landlock ruleset (Linux only) that the child enters just before exec,
    /// with no_new_privs set and no descriptor above standard error left open.
    /// The caller keeps the descriptor, which must be 3 or more.
    landlock_ruleset: ?Io.File = null,
    own_cpu_scope: bool = true,
};

pub const SpawnError = Allocator.Error || error{
    EmptyArgv,
    Unsupported,
    ResourceLimitReached,
    SystemResources,
    ProcessFdQuotaExceeded,
    SystemFdQuotaExceeded,
    DetachFailed,
    ControllingTerminalFailed,
    CredentialsFailed,
    CgroupJoinFailed,
    AccessDenied,
    BadWorkingDirectory,
    NameTooLong,
    SymLinkLoop,
    FileNotFound,
    InvalidExe,
    /// An argument, the working directory, or an environment key or value
    /// contains a NUL byte, which a C string cannot carry.
    ContainsNul,
};

/// What exceeding `max_bytes` or reaching the deadline does to the child.
pub const Enforcement = enum {
    /// Bytes beyond `max_bytes` are read and discarded, and the deadline
    /// only ends capture: the child stays the caller's to signal.
    report,
    /// The first byte beyond `max_bytes` on a captured stream, or the
    /// deadline, sends `SIGKILL` to the child's process group at once (to
    /// the child alone when it leads none). Capture stops there and the
    /// child is reaped, so an unbounded writer cannot hold the caller. This
    /// is XSH's capture-limit and timeout policy.
    kill_group,
    /// Kill the group on overflow. On timeout leave the output pipes open
    /// on the child so the caller can terminate it without breaking its writes.
    kill_on_overflow,
};

/// When a capture that neither overflowed nor timed out is complete.
pub const CaptureEnd = enum {
    /// Every captured stream has reached end of file and the child has
    /// exited, so a descendant that keeps a stream open holds the capture.
    end_of_file,
    /// The child has exited and what its streams held at that moment has
    /// been read; a descendant that keeps a stream open does not hold the
    /// capture. The exit is checked every 10 ms while the streams are idle.
    /// This is XSH's capture.
    child_exit,
};

pub const CollectOptions = struct {
    max_bytes: usize = 8 * 1024 * 1024,
    timeout: Io.Timeout = .none,
    enforcement: Enforcement = .report,
    end: CaptureEnd = .end_of_file,
    checkpoint: ?Checkpoint = null,
};

/// Runs while a child is awaited, at least every 10 ms until it is reaped,
/// so the caller can signal the child it owns: XSH relays a cancellation
/// signal to the child's process group from here.
pub const Checkpoint = struct {
    context: *anyopaque,
    run: *const fn (context: *anyopaque, status: *Status) void,
    /// When true after `run`, the operation returns `error.Interrupted`
    /// and leaves the child and any open pipes with the caller.
    interrupted: ?*const fn (context: *anyopaque) bool = null,
    /// A descriptor that can be read once `run` has something new to look at,
    /// such as one that a signal handler writes to. It is asked for before
    /// `run`, so what comes after `run` looked still ends the wait at once.
    /// It has to be one that is not readable yet, or the wait would spin.
    wake: ?*const fn (context: *anyopaque) ?fd_t = null,

    fn check(self: Checkpoint, status: *Status) error{Interrupted}!void {
        self.run(self.context, status);
        if (self.interrupted) |pending| if (pending(self.context)) return error.Interrupted;
    }
};

pub const Output = struct {
    term: Term,
    stdout: []u8,
    stderr: []u8,
    stdout_truncated: bool,
    stderr_truncated: bool,
    timed_out: bool,

    pub fn succeeded(self: Output) bool {
        return self.term.succeeded() and !self.timed_out;
    }

    pub fn deinit(self: *Output, gpa: Allocator) void {
        gpa.free(self.stdout);
        gpa.free(self.stderr);
        self.* = undefined;
    }
};

fn samePrivateExecutable(fd: fd_t) bool {
    if (comptime builtin.os.tag != .linux) return false;
    const linux = std.os.linux;
    const descriptor_flags = c.fcntl(fd, c.F.GETFD);
    const open_flags = c.fcntl(fd, c.F.GETFL);
    if (fd < 3 or descriptor_flags < 0 or descriptor_flags & c.FD_CLOEXEC == 0 or open_flags < 0) return false;
    const open: linux.O = @bitCast(@as(u32, @intCast(open_flags)));
    if (!open.PATH) return false;
    const own = c.open("/proc/self/exe", .{ .PATH = true, .CLOEXEC = true });
    if (own < 0) return false;
    defer _ = c.close(own);
    const requested: linux.STATX = .{ .TYPE = true, .INO = true };
    var left: linux.Statx = undefined;
    var right: linux.Statx = undefined;
    if (posix.errno(c.statx(own, "", 0x1000, requested, &left)) != .SUCCESS or
        posix.errno(c.statx(fd, "", 0x1000, requested, &right)) != .SUCCESS) return false;
    if (!left.mask.TYPE or !left.mask.INO or !right.mask.TYPE or !right.mask.INO or left.ino == 0 or right.ino == 0) return false;
    return left.mode & 0o170000 == 0o100000 and right.mode & 0o170000 == 0o100000 and
        left.ino == right.ino and left.dev_major == right.dev_major and left.dev_minor == right.dev_minor;
}

fn validPrivateSocket(options: SpawnOptions, fd: fd_t) bool {
    if (comptime builtin.os.tag != .linux) return false;
    const linux = std.os.linux;
    if (fd < 3 or options.executable_fd == null or options.executable_fd == fd or options.landlock_ruleset != null or
        !samePrivateExecutable(options.executable_fd.?)) return false;
    if (options.cpu_scope) |scope| if (scope.directory == fd) return false;
    for ([_]?Io.File{ options.inherited_file, options.controlling_tty, options.foreground_tty, options.landlock_ruleset }) |file| {
        if (file) |value| if (value.handle == fd) return false;
    }
    for ([_]Stream{ options.stdin, options.stdout, options.stderr }) |stream| {
        if (stream == .file and stream.file.handle == fd) return false;
    }
    const flags = c.fcntl(fd, c.F.GETFD);
    if (flags < 0 or flags & c.FD_CLOEXEC == 0) return false;
    var kind: c_int = 0;
    var size: c.socklen_t = @sizeOf(c_int);
    if (c.getsockopt(fd, c.SOL.SOCKET, linux.SO.TYPE, &kind, &size) != 0 or size != @sizeOf(c_int) or
        kind != @as(c_int, @intCast(c.SOCK.STREAM))) return false;
    var domain: c_int = 0;
    size = @sizeOf(c_int);
    if (c.getsockopt(fd, c.SOL.SOCKET, linux.SO.DOMAIN, &domain, &size) != 0 or size != @sizeOf(c_int) or
        domain != @as(c_int, @intCast(c.AF.UNIX))) return false;
    const PeerCredentials = extern struct { pid: pid_t, uid: c.uid_t, gid: c.gid_t };
    var cred: PeerCredentials = undefined;
    size = @sizeOf(PeerCredentials);
    if (c.getsockopt(fd, c.SOL.SOCKET, linux.SO.PEERCRED, &cred, &size) != 0 or size != @sizeOf(PeerCredentials)) return false;
    // The private inherited socket is created by this spawning process,
    // not an arbitrary received socket.
    return cred.pid == c.getpid() and cred.uid == c.geteuid();
}

test "private socket requires an owned stream and pinned same native executable" {
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    const testing = std.testing;
    const own = c.open("/proc/self/exe", .{ .PATH = true, .CLOEXEC = true });
    try testing.expect(own >= 3);
    defer _ = c.close(own);
    const other = c.open("/dev/null", .{ .PATH = true, .CLOEXEC = true });
    try testing.expect(other >= 3);
    defer _ = c.close(other);
    var ends: [2]fd_t = undefined;
    try testing.expectEqual(posix.E.SUCCESS, descriptors.socketPair(c.AF.UNIX, c.SOCK.STREAM, 0, &ends));
    defer {
        _ = c.close(ends[0]);
        _ = c.close(ends[1]);
    }
    const socket: Io.File = .{ .handle = ends[1], .flags = .{ .nonblocking = false } };
    var options: SpawnOptions = .{ .argv = &.{"self"}, .executable_fd = own, .private_inherited_socket = socket };
    try testing.expect(validPrivateSocket(options, ends[1]));
    options.executable_fd = other;
    try testing.expect(!validPrivateSocket(options, ends[1]));
    options.executable_fd = null;
    try testing.expect(!validPrivateSocket(options, ends[1]));
    options.executable_fd = own;
    options.inherited_file = socket;
    try testing.expect(!validPrivateSocket(options, ends[1]));
    options.inherited_file = null;
    try testing.expect(!validPrivateSocket(options, other));
    try testing.expect(c.fcntl(ends[1], c.F.SETFD, @as(c_int, 0)) >= 0);
    defer _ = c.fcntl(ends[1], c.F.SETFD, @as(c_int, c.FD_CLOEXEC));
    try testing.expect(!validPrivateSocket(options, ends[1]));
}

pub const Child = struct {
    gpa: Allocator,
    status: *Status,
    stdin: ?Io.File,
    stdout: ?Io.File,
    stderr: ?Io.File,
    cpu_scope: ?CpuScope = null,

    pub fn spawn(gpa: Allocator, io: Io, options: SpawnOptions) SpawnError!Child {
        if (options.argv.len == 0) return error.EmptyArgv;
        try refuseNul(options);
        if (options.new_session and options.process_group != .new) return error.Unsupported;
        if (options.landlock_ruleset) |file| if (builtin.os.tag != .linux or file.handle < 3) return error.Unsupported;
        if (options.private_inherited_socket) |file| {
            if (builtin.os.tag != .linux or !validPrivateSocket(options, file.handle)) return error.Unsupported;
        }

        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();

        const argv = try arena.allocSentinel(?[*:0]const u8, options.argv.len, null);
        for (options.argv, argv) |argument, *slot| slot.* = (try arena.dupeSentinel(u8, argument, 0)).ptr;

        const envp: [*:null]const ?[*:0]const u8 = if (options.environ_map) |map| blk: {
            const env_block = try map.createPosixBlock(arena, .{});
            break :blk @ptrCast(env_block.slice.ptr);
        } else @ptrCast(c.environ);

        const candidates = try resolveCandidates(arena, options);
        const cwd: ?[*:0]const u8 = if (options.cwd) |directory|
            (try arena.dupeSentinel(u8, directory, 0)).ptr
        else
            null;

        var child_fds: [3]fd_t = .{ -1, -1, -1 };
        var all_fds: [8]fd_t = undefined;
        var child_owned: [8]fd_t = undefined;
        var child_owned_count: usize = 0;
        var fd_count: usize = 0;
        var parent_files: [3]?Io.File = .{ null, null, null };
        const streams = [3]Stream{ options.stdin, options.stdout, options.stderr };
        var null_fd: ?fd_t = null;
        errdefer {
            for (all_fds[0..fd_count]) |fd| _ = c.close(fd);
        }

        for (streams, 0..) |stream, index| {
            switch (stream) {
                .inherit => continue,
                .ignore => {
                    if (null_fd == null) {
                        const null_file = std.Io.Dir.cwd().openFile(io, "/dev/null", .{ .mode = .read_write }) catch |err| return switch (err) {
                            error.ProcessFdQuotaExceeded, error.SystemFdQuotaExceeded => |quota| quota,
                            else => error.SystemResources,
                        };
                        null_fd = null_file.handle;
                        child_owned[child_owned_count] = null_fd.?;
                        child_owned_count += 1;
                        all_fds[fd_count] = null_fd.?;
                        fd_count += 1;
                    }
                    child_fds[index] = null_fd.?;
                },
                .file => |file| child_fds[index] = file.handle,
                .pipe => {
                    var ends: [2]fd_t = undefined;
                    const code = descriptors.pipe(&ends);
                    if (code != .SUCCESS) return mapErrno(code);
                    all_fds[fd_count] = ends[0];
                    all_fds[fd_count + 1] = ends[1];
                    fd_count += 2;
                    const child_end = if (index == 0) ends[0] else ends[1];
                    const parent_end = if (index == 0) ends[1] else ends[0];
                    child_fds[index] = child_end;
                    child_owned[child_owned_count] = child_end;
                    child_owned_count += 1;
                    parent_files[index] = .{ .handle = parent_end, .flags = .{ .nonblocking = false } };
                },
            }
        }

        var report_ends: [2]fd_t = undefined;
        const report_code = descriptors.pipe(&report_ends);
        if (report_code != .SUCCESS) return mapErrno(report_code);
        defer {
            _ = c.close(report_ends[0]);
            _ = c.close(report_ends[1]);
        }

        var previous_mask: posix.sigset_t = undefined;
        const all_signals = posix.sigfillset();
        _ = c.pthread_sigmask(posix.SIG.BLOCK, &all_signals, &previous_mask);
        defer {
            var replaced: posix.sigset_t = undefined;
            _ = c.pthread_sigmask(posix.SIG.SETMASK, &previous_mask, &replaced);
        }

        const setup = post_fork.Setup{
            .argv = argv.ptr,
            .envp = envp,
            .executable_fd = options.executable_fd,
            .candidates = candidates,
            .cwd = cwd,
            .report_fd = report_ends[1],
            .child_fds = child_fds,
            .close_fds = all_fds[0..fd_count],
            .inherited_fd = if (options.inherited_file) |file| file.handle else null,
            .private_inherited_fd = if (options.private_inherited_socket) |file| file.handle else null,
            .process_group = switch (options.process_group) {
                .new => 0,
                .inherited => null,
                .join => |pgid| pgid,
            },
            .join_process_group = options.process_group == .join,
            .new_session = options.new_session,
            .controlling_tty = if (options.controlling_tty) |file| file.handle else null,
            .foreground_tty = if (options.foreground_tty) |file| file.handle else null,
            .groups = options.supplementary_groups,
            .gid = options.gid,
            .uid = options.uid,
            .umask = options.umask,
            .address_space = options.address_space,
            .credentials = options.credentials,
            .default_signals = options.default_signals,
            .ignored_signals = options.ignored_signals,
            .sigpipe_ignored = options.sigpipe_ignored,
            .cpu_scope = if (options.cpu_scope) |scope| .{ .directory = scope.directory, .fixture = scope.fixture } else null,
            .landlock_fd = if (options.landlock_ruleset) |file| file.handle else null,
            .signal_mask = if (options.clear_signal_mask) posix.sigemptyset() else previous_mask,
        };

        const status = try gpa.create(Status);
        errdefer gpa.destroy(status);
        const pid = descriptors.fork();
        if (pid < 0) return mapErrno(c.errno(@as(c_int, -1)));
        if (pid == 0) post_fork.run(&setup);

        _ = c.close(report_ends[1]);
        report_ends[1] = -1;
        for (child_owned[0..child_owned_count]) |fd| _ = c.close(fd);
        var status_record: post_fork.Failure = undefined;
        const bytes_read = readReport(report_ends[0], std.mem.asBytes(&status_record));
        if (bytes_read == @sizeOf(post_fork.Failure)) {
            var raw: c_int = 0;
            while (c.waitpid(pid, &raw, 0) < 0 and c.errno(@as(c_int, -1)) == .INTR) {}
            if (status_record.stage == .cgroup) if (options.cpu_scope) |scope| {
                scope.join_failure = .{ .pid = pid, .errno = @fromBackingInt(@intCast(status_record.errno)) };
            };
            if (options.refusal) |refusal| refusal.* = @fromBackingInt(@intCast(status_record.errno));
            return spawnFailure(status_record);
        }

        status.* = .{
            .io = io,
            .pid = pid,
            .pgid = switch (options.process_group) {
                .new => pid,
                .inherited => null,
                .join => |pgid| pgid,
            },
        };
        status.track();
        return .{
            .gpa = gpa,
            .status = status,
            .stdin = parent_files[0],
            .stdout = parent_files[1],
            .stderr = parent_files[2],
            .cpu_scope = if (options.own_cpu_scope) (if (options.cpu_scope) |scope| scope.take() else null) else null,
        };
    }

    /// Transfers responsibility for waiting to the caller. No concurrent waiters may remain.
    pub fn releasePid(self: *Child, io: Io) Pid {
        std.debug.assert(self.cpu_scope == null);
        const pid = self.status.pid;
        self.releaseResources(io);
        self.* = undefined;
        return pid;
    }

    fn releaseResources(self: *Child, io: Io) void {
        if (self.stdin) |file| file.close(io);
        if (self.stdout) |file| file.close(io);
        if (self.stderr) |file| file.close(io);
        self.status.untrack();
        self.gpa.destroy(self.status);
        if (self.cpu_scope) |*scope| scope.deinit();
    }

    pub fn deinit(self: *Child, io: Io) void {
        _ = self.status.signal(@intFromEnum(posix.SIG.KILL));
        var raw: c_int = 0;
        while (!self.status.isLost() and c.waitpid(self.status.pid, &raw, 0) < 0 and c.errno(@as(c_int, -1)) == .INTR) {}
        self.status.mutex.lockUncancelable(io);
        self.status.term = self.status.term orelse .{ .exited = 127 };
        self.status.mutex.unlock(io);
        self.releaseResources(io);
        self.* = undefined;
    }

    pub fn closeStdin(self: *Child, io: Io) void {
        if (self.stdin) |file| {
            file.close(io);
            self.stdin = null;
        }
    }

    pub fn releaseToReaper(self: *Child, input: []const u8) !void {
        std.debug.assert(self.stdout == null);
        std.debug.assert(self.stderr == null);
        std.debug.assert(self.stdin != null or input.len == 0);
        const owned = try std.heap.page_allocator.dupe(u8, input);
        errdefer std.heap.page_allocator.free(owned);
        if (self.stdin) |*file| try setNonblocking(file);
        const fd = if (self.stdin) |file| file.handle else null;
        const thread = try std.Thread.spawn(.{}, reapDetached, .{ self.status.pid, fd, owned, self.cpu_scope });
        thread.detach();
        self.status.untrack();
        self.gpa.destroy(self.status);
        self.* = undefined;
    }

    pub fn takeStdout(self: *Child) ?Io.File {
        const file = self.stdout;
        self.stdout = null;
        return file;
    }

    pub fn takeStderr(self: *Child) ?Io.File {
        const file = self.stderr;
        self.stderr = null;
        return file;
    }

    pub fn takeStdin(self: *Child) ?Io.File {
        const file = self.stdin;
        self.stdin = null;
        return file;
    }

    /// Prepares the stdin pipe for `feedStdin`.
    pub fn unblockStdin(self: *Child) error{SetupFailed}!void {
        try setNonblocking(&self.stdin.?);
    }

    /// Writes the part of `input` that the stdin pipe takes without waiting and
    /// returns the rest. The pipe closes after the last byte, or once the child
    /// no longer reads it.
    pub fn feedStdin(self: *Child, io: Io, input: []const u8) ![]const u8 {
        const file = self.stdin orelse return &.{};
        const sent = if (input.len == 0) 0 else file.writeStreaming(io, &.{}, &.{input[0..@min(input.len, read_chunk)]}, 1) catch |err| switch (err) {
            error.WouldBlock => return input,
            error.BrokenPipe => input.len,
            else => |other| return other,
        };
        if (sent == input.len) self.closeStdin(io);
        return input[sent..];
    }

    pub fn wait(self: *Child, io: Io, timeout: Io.Timeout) !?Term {
        return self.status.wait(io, timeout);
    }

    /// Like `wait`, running `checkpoint` before each poll of the child.
    pub fn waitChecking(self: *Child, io: Io, timeout: Io.Timeout, checkpoint: ?Checkpoint) !?Term {
        const active = checkpoint orelse return self.wait(io, timeout);
        const deadline = timeout.toDeadline(io);
        while (true) {
            const wake = if (active.wake) |next| next(active.context) else null;
            try active.check(self.status);
            if (try self.status.waitWoken(io, nextWait(io, deadline, exit_poll), wake)) |term| return term;
            if (expired(io, deadline)) return null;
        }
    }

    pub fn tryWait(self: *Child) ?Term {
        return self.status.tryWait();
    }

    pub fn result(self: *Child) ?Term {
        return self.status.reapedTerm();
    }

    pub fn signal(self: *Child, signal_number: Signal) bool {
        return self.status.signal(signal_number);
    }

    pub fn signalGroup(self: *Child, signal_number: Signal) bool {
        return self.status.signalGroup(signal_number);
    }

    pub fn cancel(self: *Child, io: Io, grace: Io.Duration) !?Term {
        return self.status.cancel(io, grace);
    }

    pub fn cancelGroup(self: *Child, io: Io, grace: Io.Duration) !?Term {
        return self.status.cancelGroup(io, grace);
    }

    pub fn killGroup(self: *Child, io: Io) !Term {
        return self.status.killGroup(io);
    }

    pub fn output(self: *Child, gpa: Allocator, io: Io, options: CollectOptions) !Output {
        return collect(gpa, io, self, options, null);
    }

    pub fn exchange(self: *Child, gpa: Allocator, io: Io, input: []const u8, options: CollectOptions) !Output {
        return collect(gpa, io, self, options, input);
    }
};

fn reapDetached(pid: pid_t, stdin: ?fd_t, input: []const u8, cpu_scope: ?CpuScope) void {
    defer std.heap.page_allocator.free(input);
    var scope = cpu_scope;
    defer if (scope) |*quota| quota.deinit();
    var pending = stdin;
    defer if (pending) |fd| {
        _ = c.close(fd);
    };
    if (pending != null) {
        const signals = job.SignalMask.empty().adding(@intFromEnum(posix.SIG.PIPE)) catch unreachable;
        _ = signals.apply(posix.SIG.BLOCK);
    }
    var offset: usize = 0;
    var status: c_int = 0;
    while (true) {
        if (pending) |fd| {
            const waited = c.waitpid(pid, &status, @intCast(c.W.NOHANG));
            if (waited > 0 or (waited < 0 and c.errno(waited) != .INTR)) return;
            if (offset < input.len) {
                const count = c.write(fd, input[offset..].ptr, input.len - offset);
                if (count > 0) {
                    offset += @intCast(count);
                    continue;
                }
                switch (c.errno(count)) {
                    .INTR => continue,
                    .AGAIN => {
                        var writable = [1]posix.pollfd{.{ .fd = fd, .events = posix.POLL.OUT, .revents = 0 }};
                        _ = c.poll(&writable, writable.len, 10);
                        continue;
                    },
                    else => {},
                }
            }
            _ = c.close(fd);
            pending = null;
        } else {
            const waited = c.waitpid(pid, &status, 0);
            if (waited >= 0 or c.errno(waited) != .INTR) return;
        }
    }
}

/// One captured output pipe. Bytes beyond `max_bytes` are read into
/// `discard`, so a child is never blocked on a full pipe the caller stopped
/// keeping.
const Capture = struct {
    file: Io.File,
    bytes: std.ArrayList(u8) = .empty,
    discard: []u8,
    discarding: bool = false,
    truncated: bool = false,
    target: [1][]u8 = .{&.{}},

    fn arm(self: *Capture, gpa: Allocator, batch: *Io.Batch, index: u32, max_bytes: usize) Allocator.Error!void {
        try self.prepare(gpa, max_bytes);
        batch.addAt(index, .{ .file_read_streaming = .{ .file = self.file, .data = &self.target } });
    }

    fn prepare(self: *Capture, gpa: Allocator, max_bytes: usize) Allocator.Error!void {
        const kept = self.bytes.items.len;
        self.discarding = kept == max_bytes;
        if (self.discarding) {
            self.target[0] = self.discard;
        } else {
            const room = @min(read_chunk, max_bytes - kept);
            if (self.bytes.capacity - kept < room) {
                const grown = @min(max_bytes, @max(kept + room, self.bytes.capacity *| 2));
                try self.bytes.ensureTotalCapacityPrecise(gpa, grown);
            }
            self.target[0] = self.bytes.unusedCapacitySlice()[0..room];
        }
    }

    /// Reads what the pipe holds now without waiting for more, stopping at
    /// the first byte past `max_bytes`.
    fn drainReady(self: *Capture, gpa: Allocator, max_bytes: usize) !void {
        while (!self.truncated) {
            try self.prepare(gpa, max_bytes);
            const target = self.target[0];
            const count = c.read(self.file.handle, target.ptr, target.len);
            if (count < 0) switch (c.errno(count)) {
                .INTR => continue,
                .AGAIN => return,
                else => return error.ReadFailed,
            };
            if (count == 0) return;
            self.record(@intCast(count));
        }
    }

    fn record(self: *Capture, count: usize) void {
        if (count == 0) return;
        if (self.discarding) {
            self.truncated = true;
        } else {
            self.bytes.items.len += count;
        }
    }

    fn take(self: *Capture, gpa: Allocator) Allocator.Error![]u8 {
        return self.bytes.toOwnedSlice(gpa);
    }
};

/// The caller's input and how much of it the child has accepted.
const Feed = struct {
    file: Io.File,
    input: []const u8,
    sent: usize = 0,
    source: [1][]const u8 = .{&.{}},

    fn arm(self: *Feed, batch: *Io.Batch) void {
        self.source[0] = self.input[self.sent..];
        batch.addAt(stdin_slot, .{ .file_write_streaming = .{ .file = self.file, .data = &self.source } });
    }
};

const read_chunk = 64 * 1024;
const stdin_slot: u32 = 2;

/// `std.Io.Threaded` performs a lone batched operation without a timeout as a
/// direct `operate`, which returns `WouldBlock` on the nonblocking pipes this
/// loop requires instead of waiting for readiness. Every wait therefore
/// carries a finite horizon; reaching it without a caller deadline only
/// starts the next wait.
const wait_horizon: Io.Duration = .fromSeconds(3600);

const exit_poll: Io.Duration = .fromMilliseconds(10);

fn setNonblocking(file: *Io.File) error{SetupFailed}!void {
    const flags = c.fcntl(file.handle, c.F.GETFL);
    const nonblocking: c_int = @bitCast(posix.O{ .NONBLOCK = true });
    if (flags < 0 or c.fcntl(file.handle, c.F.SETFL, flags | nonblocking) < 0) return error.SetupFailed;
    file.flags = .{ .nonblocking = true };
}

fn expired(io: Io, deadline: Io.Timeout) bool {
    return deadline == .deadline and Io.Clock.Timestamp.untilNow(deadline.deadline, io).raw.nanoseconds >= 0;
}

fn nextWait(io: Io, deadline: Io.Timeout, horizon_duration: Io.Duration) Io.Timeout {
    const horizon = (Io.Timeout{ .duration = .{ .raw = horizon_duration, .clock = .awake } }).toDeadline(io);
    if (deadline != .deadline) return horizon;
    if (deadline.deadline.clock != horizon.deadline.clock) return deadline;
    return if (deadline.deadline.raw.nanoseconds < horizon.deadline.raw.nanoseconds) deadline else horizon;
}

/// Drains stdout and stderr and feeds `input` from the calling task through
/// one `Io.Batch`: every descriptor is serviced on readiness, so neither a
/// full output pipe nor an unread stdin can stall the others, and no thread
/// is involved. Pending operations are cancelled before any descriptor is
/// closed, on every return path.
fn collect(gpa: Allocator, io: Io, child: *Child, options: CollectOptions, input: ?[]const u8) !Output {
    var discard: [2][read_chunk / 2]u8 = undefined;
    var captures: [2]?Capture = .{ null, null };
    if (child.takeStdout()) |file| captures[0] = .{ .file = file, .discard = &discard[0] };
    if (child.takeStderr()) |file| captures[1] = .{ .file = file, .discard = &discard[1] };
    var keep_pipes = false;
    var interrupted = false;
    defer for (&captures, 0..) |*slot, index| if (slot.*) |*capture| {
        if (keep_pipes or interrupted) {
            const pipe = if (index == 0) &child.stdout else &child.stderr;
            pipe.* = capture.file;
        } else capture.file.close(io);
        capture.bytes.deinit(gpa);
    };

    var feed: ?Feed = null;
    if (input) |bytes| {
        if (child.takeStdin()) |file| {
            if (bytes.len == 0) file.close(io) else feed = .{ .file = file, .input = bytes };
        }
    } else child.closeStdin(io);
    defer if (feed) |*pending| {
        if (interrupted) child.stdin = pending.file else pending.file.close(io);
    };

    var storage: [3]Io.Operation.Storage = undefined;
    var batch: Io.Batch = .init(&storage);
    defer batch.cancel(io);

    var active: usize = 0;
    for (&captures, 0..) |*slot, index| if (slot.*) |*capture| {
        try setNonblocking(&capture.file);
        try capture.arm(gpa, &batch, @intCast(index), options.max_bytes);
        active += 1;
    };
    if (feed) |*pending| {
        try setNonblocking(&pending.file);
        pending.arm(&batch);
        active += 1;
    }

    const deadline = options.timeout.toDeadline(io);
    var timed_out = false;
    var exited = false;
    var write_failure: ?anyerror = null;
    const horizon = if (options.end == .child_exit or options.checkpoint != null) exit_poll else wait_horizon;
    collecting: while (active > 0) {
        if (options.checkpoint) |checkpoint| checkpoint.check(child.status) catch |err| {
            interrupted = true;
            return err;
        };
        if (options.end == .child_exit and child.status.tryWait() != null) {
            exited = true;
            break;
        }
        batch.awaitConcurrent(io, nextWait(io, deadline, horizon)) catch |err| switch (err) {
            error.Timeout => if (expired(io, deadline)) {
                timed_out = true;
                break;
            } else continue,
            else => |other| return other,
        };
        while (batch.next()) |completion| {
            if (completion.index == stdin_slot) {
                const pending = &feed.?;
                const settled = if (completion.result.file_write_streaming) |count| settled: {
                    pending.sent += count;
                    break :settled pending.sent == pending.input.len;
                } else |err| switch (err) {
                    error.WouldBlock => false,
                    error.BrokenPipe => true,
                    else => failed: {
                        write_failure = error.WriteFailed;
                        break :failed true;
                    },
                };
                if (settled) {
                    pending.file.close(io);
                    feed = null;
                    active -= 1;
                } else pending.arm(&batch);
                continue;
            }
            const capture = &captures[completion.index].?;
            if (completion.result.file_read_streaming) |count| {
                capture.record(count);
                if (capture.truncated and options.enforcement != .report) break :collecting;
            } else |err| switch (err) {
                error.EndOfStream => {
                    active -= 1;
                    continue;
                },
                error.WouldBlock => {},
                else => return error.ReadFailed,
            }
            try capture.arm(gpa, &batch, completion.index, options.max_bytes);
        }
        // zio drops operations it cancelled when another one completed in
        // the same wait and re-raises the cancellation later; an operation
        // still counted but no longer in the batch was cancelled.
        if (active > 0 and batch.submitted.head == .none and batch.pending.head == .none) return error.Canceled;
    }
    if (exited) {
        batch.cancel(io);
        while (batch.next()) |completion| {
            if (completion.index == stdin_slot) continue;
            const capture = &captures[completion.index].?;
            if (completion.result.file_read_streaming) |count| capture.record(count) else |err| switch (err) {
                error.EndOfStream, error.WouldBlock => {},
                else => return error.ReadFailed,
            }
        }
        for (&captures) |*slot| if (slot.*) |*capture| try capture.drainReady(gpa, options.max_bytes);
    }
    const overflowed = for (captures) |slot| {
        if (slot) |capture| if (capture.truncated) break true;
    } else false;
    const enforce = (options.enforcement == .kill_group and timed_out) or (options.enforcement != .report and overflowed);
    if (enforce) child.status.sendGroupKill();
    // Pending reads target capture buffers that `take` shrinks; they must
    // finish or be cancelled first.
    batch.cancel(io);
    if (write_failure) |err| return err;

    var term: Term = undefined;
    if (enforce) {
        term = try child.status.killGroup(io);
    } else if (timed_out) {
        term = child.status.tryWait() orelse child.status.reapedTerm() orelse Term{ .stopped = 0 };
    } else {
        const waited = child.waitChecking(io, deadline, options.checkpoint) catch |err| {
            interrupted = err == error.Interrupted;
            return err;
        };
        if (waited) |observed| {
            term = observed;
        } else {
            timed_out = true;
            term = if (options.enforcement == .kill_group)
                try child.status.killGroup(io)
            else
                child.status.reapedTerm() orelse Term{ .stopped = 0 };
        }
    }
    const stdout_bytes: []u8 = if (captures[0]) |*capture| try capture.take(gpa) else &.{};
    errdefer gpa.free(stdout_bytes);
    const stderr_bytes: []u8 = if (captures[1]) |*capture| try capture.take(gpa) else &.{};
    keep_pipes = timed_out and !enforce and options.enforcement == .kill_on_overflow;
    return .{
        .term = term,
        .stdout = stdout_bytes,
        .stderr = stderr_bytes,
        .stdout_truncated = if (captures[0]) |capture| capture.truncated else false,
        .stderr_truncated = if (captures[1]) |capture| capture.truncated else false,
        .timed_out = timed_out,
    };
}

fn refuseNul(options: SpawnOptions) error{ContainsNul}!void {
    for (options.argv) |argument| try refuseNulIn(argument);
    if (options.executable) |name| try refuseNulIn(name);
    if (options.cwd) |directory| try refuseNulIn(directory);
    if (options.environ_map) |map| {
        for (map.keys(), map.values()) |key, value| {
            try refuseNulIn(key);
            try refuseNulIn(value);
        }
    }
}

fn refuseNulIn(bytes: []const u8) error{ContainsNul}!void {
    if (std.mem.findScalar(u8, bytes, 0) != null) return error.ContainsNul;
}

fn resolveCandidates(arena: Allocator, options: SpawnOptions) ![]const [*:0]const u8 {
    const name = options.executable orelse options.argv[0];
    if (std.mem.findScalar(u8, name, '/') != null) {
        const single = try arena.alloc([*:0]const u8, 1);
        single[0] = (try arena.dupeSentinel(u8, name, 0)).ptr;
        return single;
    }
    const path_value = if (options.environ_map) |map|
        map.get("PATH") orelse "/usr/local/bin:/usr/bin:/bin"
    else if (c.getenv("PATH")) |value|
        std.mem.span(value)
    else
        "/usr/local/bin:/usr/bin:/bin";
    var candidates: std.ArrayList([*:0]const u8) = .empty;
    var it = std.mem.splitScalar(u8, path_value, ':');
    while (it.next()) |directory| {
        const joined = if (directory.len == 0) try arena.dupeSentinel(u8, name, 0) else try arena.printSentinel("{s}/{s}", .{ directory, name }, 0);
        try candidates.append(arena, joined.ptr);
    }
    return candidates.toOwnedSlice(arena);
}

fn readReport(fd: fd_t, buffer: []u8) usize {
    var total: usize = 0;
    while (total < buffer.len) {
        const n = c.read(fd, buffer.ptr + total, buffer.len - total);
        if (n < 0 and c.errno(n) == .INTR) continue;
        if (n <= 0) break;
        total += @intCast(n);
    }
    return total;
}

fn mapErrno(err: posix.E) SpawnError {
    return switch (err) {
        .NOENT => error.FileNotFound,
        .ACCES, .PERM => error.AccessDenied,
        .AGAIN => error.ResourceLimitReached,
        .NOMEM => error.SystemResources,
        .MFILE => error.ProcessFdQuotaExceeded,
        .NFILE => error.SystemFdQuotaExceeded,
        .NOEXEC => error.InvalidExe,
        .NAMETOOLONG => error.NameTooLong,
        .LOOP => error.SymLinkLoop,
        .NOTDIR => error.BadWorkingDirectory,
        else => error.SystemResources,
    };
}

fn spawnFailure(failure: post_fork.Failure) SpawnError {
    const err: posix.E = @fromBackingInt(@intCast(failure.errno));
    return switch (failure.stage) {
        .detach => error.DetachFailed,
        .controlling_terminal => error.ControllingTerminalFailed,
        .credentials => error.CredentialsFailed,
        .cgroup => error.CgroupJoinFailed,
        .chdir => switch (err) {
            .NOENT, .NOTDIR => error.BadWorkingDirectory,
            .NAMETOOLONG => error.NameTooLong,
            .LOOP => error.SymLinkLoop,
            else => error.AccessDenied,
        },
        .exec => switch (err) {
            .NOENT, .NOTDIR => error.FileNotFound,
            .ACCES, .PERM => error.AccessDenied,
            .NOEXEC => error.InvalidExe,
            else => mapErrno(err),
        },
        else => mapErrno(err),
    };
}

comptime {
    _ = @import("tests.zig");
}
