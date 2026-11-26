const std = @import("std");
const builtin = @import("builtin");

pub const post_fork = @import("post_fork.zig");
pub const Status = @import("status.zig").Status;
pub const Term = @import("status.zig").Term;
pub const SignalFn = @import("status.zig").SignalFn;
pub const killProcess = @import("status.zig").killProcess;
pub const job = @import("job.zig");

const c = std.c;
const posix = std.posix;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const fd_t = posix.fd_t;
const pid_t = posix.pid_t;

comptime {
    if (builtin.os.tag == .windows) @compileError("libs/process supports POSIX targets only");
}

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
    environ_map: ?*const std.process.Environ.Map = null,
    cwd: ?[]const u8 = null,
    stdin: Stream = .inherit,
    stdout: Stream = .pipe,
    stderr: Stream = .pipe,
    process_group: ProcessGroup = .new,
    new_session: bool = false,
    controlling_tty: ?Io.File = null,
    foreground_tty: ?Io.File = null,
    supplementary_groups: []const c.gid_t = &.{},
    gid: ?c.gid_t = null,
    uid: ?c.uid_t = null,
    umask: ?c.mode_t = null,
    default_signals: []const Signal = &.{},
    ignored_signals: []const Signal = &.{},
    sigpipe_ignored: bool = false,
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
    AccessDenied,
    BadWorkingDirectory,
    NameTooLong,
    SymLinkLoop,
    FileNotFound,
    InvalidExe,
};

pub const CollectOptions = struct {
    max_bytes: usize = 8 * 1024 * 1024,
    timeout: Io.Timeout = .none,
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

pub const Child = struct {
    gpa: Allocator,
    status: *Status,
    stdin: ?Io.File,
    stdout: ?Io.File,
    stderr: ?Io.File,

    pub fn spawn(gpa: Allocator, io: Io, options: SpawnOptions) SpawnError!Child {
        if (builtin.os.tag == .windows) return error.Unsupported;
        if (options.argv.len == 0) return error.EmptyArgv;
        if (options.new_session and options.process_group != .new) return error.Unsupported;

        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();

        const argv = try arena.allocSentinel(?[*:0]const u8, options.argv.len, null);
        for (options.argv, argv) |argument, *slot| slot.* = (try arena.dupeSentinel(u8, argument, 0)).ptr;

        var env_block: std.process.Environ.PosixBlock = .empty;
        var own_env = false;
        errdefer if (own_env) env_block.deinit(gpa);
        const envp: [*:null]const ?[*:0]const u8 = if (options.environ_map) |map| blk: {
            env_block = try map.createPosixBlock(gpa, .{});
            own_env = true;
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
                        const null_file = std.Io.Dir.cwd().openFile(io, "/dev/null", .{ .mode = .read_write }) catch return error.SystemResources;
                        null_fd = null_file.handle;
                        setCloexec(null_fd.?);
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
                    if (c.pipe(&ends) != 0) return mapErrno(.PIPE);
                    all_fds[fd_count] = ends[0];
                    all_fds[fd_count + 1] = ends[1];
                    fd_count += 2;
                    const child_end = if (index == 0) ends[0] else ends[1];
                    const parent_end = if (index == 0) ends[1] else ends[0];
                    child_fds[index] = child_end;
                    child_owned[child_owned_count] = child_end;
                    child_owned_count += 1;
                    parent_files[index] = .{ .handle = parent_end, .flags = .{ .nonblocking = false } };
                    setCloexec(parent_end);
                },
            }
        }

        var report_ends: [2]fd_t = undefined;
        if (c.pipe(&report_ends) != 0) return mapErrno(.PIPE);
        defer {
            _ = c.close(report_ends[0]);
            _ = c.close(report_ends[1]);
        }
        setCloexec(report_ends[1]);

        var previous_mask: posix.sigset_t = undefined;
        const all_signals = posix.sigfillset();
        posix.sigprocmask(posix.SIG.BLOCK, &all_signals, &previous_mask);
        defer posix.sigprocmask(posix.SIG.SETMASK, &previous_mask, null);

        const setup = post_fork.Setup{
            .argv = argv.ptr,
            .envp = envp,
            .candidates = candidates,
            .cwd = cwd,
            .report_fd = report_ends[1],
            .child_fds = child_fds,
            .close_fds = all_fds[0..fd_count],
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
            .default_signals = options.default_signals,
            .ignored_signals = options.ignored_signals,
            .sigpipe_ignored = options.sigpipe_ignored,
            .previous_mask = previous_mask,
        };

        const pid = c.fork();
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
            return spawnFailure(status_record);
        }

        const status = gpa.create(Status) catch return error.OutOfMemory;
        errdefer gpa.destroy(status);
        status.* = .{
            .io = io,
            .pid = pid,
            .pgid = switch (options.process_group) {
                .new => pid,
                .inherited => null,
                .join => |pgid| pgid,
            },
        };
        return .{
            .gpa = gpa,
            .status = status,
            .stdin = parent_files[0],
            .stdout = parent_files[1],
            .stderr = parent_files[2],
        };
    }

    pub fn deinit(self: *Child, io: Io) void {
        if (self.stdin) |file| file.close(io);
        if (self.stdout) |file| file.close(io);
        if (self.stderr) |file| file.close(io);
        _ = self.status.signal(@intFromEnum(posix.SIG.KILL));
        var raw: c_int = 0;
        while (c.waitpid(self.status.pid, &raw, 0) < 0 and c.errno(@as(c_int, -1)) == .INTR) {}
        self.status.mutex.lockUncancelable(io);
        self.status.term = self.status.term orelse .{ .exited = 127 };
        self.status.mutex.unlock(io);
        self.gpa.destroy(self.status);
        self.* = undefined;
    }

    pub fn closeStdin(self: *Child, io: Io) void {
        if (self.stdin) |file| {
            file.close(io);
            self.stdin = null;
        }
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

    pub fn wait(self: *Child, io: Io, timeout: Io.Timeout) !?Term {
        return self.status.wait(io, timeout);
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

    pub fn output(self: *Child, gpa: Allocator, io: Io, options: CollectOptions) !Output {
        return collect(gpa, io, self, options, null);
    }

    pub fn exchange(self: *Child, gpa: Allocator, io: Io, input: []const u8, options: CollectOptions) !Output {
        return collect(gpa, io, self, options, input);
    }
};

const WriteResult = struct {
    fd: fd_t,
    input: []const u8,
    stop: std.atomic.Value(bool) = .init(false),
    done: std.atomic.Value(bool) = .init(false),
    err: ?anyerror = null,
    thread: ?std.Thread = null,

    fn run(self: *WriteResult) void {
        defer {
            _ = c.close(self.fd);
            self.done.store(true, .release);
        }
        var sent: usize = 0;
        while (sent < self.input.len) {
            if (self.stop.load(.acquire)) return;
            const written = c.write(self.fd, self.input.ptr + sent, self.input.len - sent);
            if (written > 0) {
                sent += @intCast(written);
                continue;
            }
            switch (c.errno(@as(c_int, -1))) {
                .INTR => continue,
                .PIPE => return,
                .AGAIN => {
                    var pause: std.posix.timespec = .{ .sec = 0, .nsec = std.time.ns_per_ms };
                    _ = std.posix.system.nanosleep(&pause, null);
                },
                else => {
                    self.err = error.WriteFailed;
                    return;
                },
            }
        }
    }

    fn finish(self: *WriteResult, io: Io, deadline: Io.Timeout) void {
        while (!self.done.load(.acquire)) {
            if (deadline == .deadline and std.Io.Clock.Timestamp.untilNow(deadline.deadline, io).raw.nanoseconds >= 0) break;
            var pause: std.posix.timespec = .{ .sec = 0, .nsec = std.time.ns_per_ms };
            _ = std.posix.system.nanosleep(&pause, null);
        }
        self.settle();
    }

    fn settle(self: *WriteResult) void {
        self.stop.store(true, .release);
        if (self.thread) |thread| {
            thread.join();
            self.thread = null;
        }
    }
};

fn collect(gpa: Allocator, io: Io, child: *Child, options: CollectOptions, input: ?[]const u8) !Output {
    var files: [2]Io.File = undefined;
    var kinds: [2]u2 = undefined;
    var count: usize = 0;
    if (child.stdout) |file| {
        files[count] = file;
        kinds[count] = 0;
        count += 1;
    }
    if (child.stderr) |file| {
        files[count] = file;
        kinds[count] = 1;
        count += 1;
    }
    child.stdout = null;
    child.stderr = null;
    defer {
        for (files[0..count]) |file| file.close(io);
    }

    var writer: ?WriteResult = null;
    if (input) |bytes| {
        if (child.stdin) |file| {
            child.stdin = null;
            const fd = file.handle;
            const flags = c.fcntl(fd, c.F.GETFL);
            const nonblocking: c_int = @bitCast(std.posix.O{ .NONBLOCK = true });
            if (flags < 0 or c.fcntl(fd, c.F.SETFL, flags | nonblocking) < 0) {
                _ = c.close(fd);
                return error.SetupFailed;
            }
            writer = .{ .fd = fd, .input = bytes };
            writer.?.thread = std.Thread.spawn(.{}, WriteResult.run, .{&writer.?}) catch {
                _ = c.close(fd);
                writer = null;
                return error.SystemResources;
            };
        }
    }
    defer if (writer) |*pending| pending.settle();
    if (child.stdin != null) child.closeStdin(io);

    var buffers: [2][]u8 = .{ &.{}, &.{} };
    var lengths: [2]usize = .{ 0, 0 };
    var ended: [2]bool = .{ false, false };
    var truncated: [2]bool = .{ false, false };
    var timed_out = false;
    defer {
        gpa.free(buffers[0]);
        gpa.free(buffers[1]);
    }
    for (files[0..count], 0..) |file, index| {
        const flags = c.fcntl(file.handle, c.F.GETFL);
        const nonblocking: c_int = @bitCast(std.posix.O{ .NONBLOCK = true });
        if (c.fcntl(file.handle, c.F.SETFL, flags | nonblocking) < 0) return error.SetupFailed;
        buffers[index] = try gpa.alloc(u8, options.max_bytes + 1);
    }

    var discard: [4096]u8 = undefined;
    const deadline = options.timeout.toDeadline(io);
    while (true) {
        var all_ended = true;
        for (files[0..count], 0..) |file, index| {
            if (ended[index]) continue;
            all_ended = false;
            const target = if (truncated[index]) discard[0..] else buffers[index];
            const offset = if (truncated[index]) 0 else lengths[index];
            const chunk = if (truncated[index]) discard.len else @min(target.len - offset, 64 * 1024);
            const n = c.read(file.handle, target.ptr + offset, chunk);
            if (n > 0) {
                if (!truncated[index]) lengths[index] += @intCast(n);
            } else if (n == 0) {
                ended[index] = true;
            } else switch (c.errno(@as(c_int, -1))) {
                .INTR, .AGAIN => {},
                else => return error.ReadFailed,
            }
            if (!truncated[index] and lengths[index] >= options.max_bytes) {
                truncated[index] = true;
                lengths[index] = options.max_bytes;
            }
        }
        if (all_ended) break;
        if (deadline == .deadline and std.Io.Clock.Timestamp.untilNow(deadline.deadline, io).raw.nanoseconds >= 0) {
            timed_out = true;
            break;
        }
        try io.sleep(.fromMilliseconds(1), .awake);
    }

    if (writer) |*pending| {
        if (timed_out) pending.settle() else pending.finish(io, deadline);
        if (pending.err) |err| return err;
    }

    var term: Term = undefined;
    if (timed_out) {
        term = child.status.tryWait() orelse child.status.reapedTerm() orelse Term{ .stopped = 0 };
    } else {
        if (try child.wait(io, deadline)) |observed| {
            term = observed;
        } else {
            timed_out = true;
            term = child.status.reapedTerm() orelse Term{ .stopped = 0 };
        }
    }
    var stdout_slice: []u8 = &.{};
    var stderr_slice: []u8 = &.{};
    for (kinds[0..count], 0..) |kind, index| {
        const exact = try gpa.realloc(buffers[index], lengths[index]);
        buffers[index] = &.{};
        if (kind == 0) stdout_slice = exact else stderr_slice = exact;
    }
    return .{
        .term = term,
        .stdout = stdout_slice,
        .stderr = stderr_slice,
        .stdout_truncated = truncated[0],
        .stderr_truncated = truncated[1],
        .timed_out = timed_out,
    };
}

fn resolveCandidates(arena: Allocator, options: SpawnOptions) ![]const [*:0]const u8 {
    const name = options.argv[0];
    if (std.mem.indexOfScalar(u8, name, '/') != null) {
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
        const prefix = if (directory.len == 0) "." else directory;
        const joined = try std.fmt.allocPrintSentinel(arena, "{s}/{s}", .{ prefix, name }, 0);
        try candidates.append(arena, joined.ptr);
    }
    return candidates.toOwnedSlice(arena);
}

fn setCloexec(fd: fd_t) void {
    const flags = c.fcntl(fd, c.F.GETFD);
    if (flags < 0) return;
    _ = c.fcntl(fd, c.F.SETFD, flags | c.FD_CLOEXEC);
}

fn readReport(fd: fd_t, buffer: []u8) usize {
    var total: usize = 0;
    while (total < buffer.len) {
        const n = c.read(fd, buffer.ptr + total, buffer.len - total);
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
