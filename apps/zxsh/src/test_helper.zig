const std = @import("std");
const builtin = @import("builtin");
const c = std.c;

extern "c" fn getsid(pid: c.pid_t) c.pid_t;
extern "c" fn strerror(code: c_int) [*:0]const u8;

var trapped: std.atomic.Value(bool) = .init(false);

comptime {
    if (builtin.os.tag != .macos and builtin.os.tag != .linux) {
        @compileError("xsh-test-helper supports macOS and Linux");
    }
}

const Mode = enum {
    @"completion-output",
    @"fifo-write-acked",
    @"bytes-echo",
    @"bytes-prefix",
    @"bytes-sink-marker",
    @"delayed-marker",
    @"fork-new-session-leak",
    @"group-leak",
    @"ready-sleep",
    @"self-signal",
    session,
    @"show-argv",
    @"show-argv0",
    @"show-fds",
    @"signal-parent-after",
    @"signal-parent-sequence",
    @"signal-parent-then-sleep",
    @"trap-and-wait",
};

const Args = struct {
    remaining: []const [:0]const u8,

    fn next(self: *Args) ?[:0]const u8 {
        if (self.remaining.len == 0) return null;
        const arg = self.remaining[0];
        self.remaining = self.remaining[1..];
        return arg;
    }

    fn path(self: *Args, comptime name: []const u8) [:0]const u8 {
        return self.next() orelse fatal(name ++ " is required", .{});
    }

    fn text(self: *Args, comptime name: []const u8) []const u8 {
        const value = self.path(name);
        if (!std.unicode.utf8ValidateSlice(value)) fatal(name ++ " is required", .{});
        return value;
    }

    fn number(self: *Args, comptime T: type, comptime name: []const u8, comptime labeled: bool) T {
        const value = self.text(name);
        const signed = @typeInfo(T).int.signedness == .signed;
        const digits = if (value.len != 0 and (value[0] == '+' or (signed and value[0] == '-'))) value[1..] else value;
        if (value.len == 0) numberError(name, labeled, "cannot parse integer from empty string");
        if (digits.len == 0 or std.mem.indexOfNone(u8, digits, "0123456789") != null) {
            numberError(name, labeled, "invalid digit found in string");
        }
        return std.fmt.parseInt(T, value, 10) catch |err| switch (err) {
            error.Overflow => numberError(name, labeled, if (value[0] == '-')
                "number too small to fit in target type"
            else
                "number too large to fit in target type"),
            error.InvalidCharacter => numberError(name, labeled, "invalid digit found in string"),
        };
    }

    fn signal(self: *Args) c_int {
        const name = self.text("signal");
        const bare = if (std.mem.startsWith(u8, name, "SIG")) name[3..] else name;
        const signals = .{ "HUP", "INT", "QUIT", "TERM", "USR1", "USR2", "ALRM" };
        inline for (signals) |signal_name| {
            if (std.mem.eql(u8, bare, signal_name)) return @intFromEnum(@field(std.posix.SIG, signal_name));
        }
        fatal("unsupported signal `{s}`", .{name});
    }
};

fn numberError(comptime name: []const u8, comptime labeled: bool, message: []const u8) noreturn {
    if (labeled) fatal("invalid " ++ name ++ ": {s}", .{message});
    fatal("{s}", .{message});
}

pub fn main(init: std.process.Init.Minimal) !void {
    var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const words = try init.args.toSlice(allocator);
    var args: Args = .{ .remaining = words[1..] };
    const name = args.text("mode");
    const mode = std.meta.stringToEnum(Mode, name) orelse fatal("unknown mode `{s}`", .{name});
    signalAction(@intFromEnum(std.posix.SIG.PIPE), std.posix.SIG.IGN, "sigaction ignore failed");
    switch (mode) {
        .@"completion-output" => completionOutput(&args),
        .@"fifo-write-acked" => try fifoWrite(allocator, &args),
        .@"bytes-echo" => copyInput(if (args.next()) |arg| std.mem.eql(u8, arg, "stderr") else false, null),
        .@"bytes-prefix" => try bytesPrefix(allocator, args.number(usize, "count", false)),
        .@"bytes-sink-marker" => {
            const marker = args.path("marker");
            var count: u64 = 0;
            copyInput(false, &count);
            var buffer: [32]u8 = undefined;
            try markerWrite(allocator, marker, try std.fmt.bufPrint(&buffer, "{d}", .{count}));
        },
        .@"delayed-marker" => {
            const marker = args.path("marker");
            sleepMs(args.number(u64, "delay_ms", true));
            try markerWrite(allocator, marker, "ready");
        },
        .@"fork-new-session-leak", .@"group-leak" => try leakProcess(allocator, &args, mode == .@"fork-new-session-leak"),
        .@"ready-sleep" => {
            try markerWrite(allocator, args.path("marker"), "ready");
            sleepForever();
        },
        .@"self-signal" => {
            const signal = args.signal();
            try markerWrite(allocator, args.path("marker"), "ready");
            sendSignal(c.getpid(), signal, "kill self failed");
            sleepMs(100);
        },
        .session => {
            var buffer: [64]u8 = undefined;
            const report = try std.fmt.bufPrint(&buffer, "{d} {d}\n", .{ c.getpid(), getsid(0) });
            if (args.next()) |path| fileWrite(path, report) else writeAll(c.STDOUT_FILENO, report, null);
        },
        .@"show-argv" => for (args.remaining) |arg| try writeHexLine(allocator, arg),
        .@"show-argv0" => try writeHexLine(allocator, words[0]),
        .@"show-fds" => try showFds(allocator),
        .@"signal-parent-after", .@"signal-parent-then-sleep" => {
            const signal = args.signal();
            sleepMs(args.number(u64, "delay_ms", true));
            sendSignal(c.getppid(), signal, "kill parent failed");
            if (mode == .@"signal-parent-then-sleep") sleepMs(2000);
        },
        .@"signal-parent-sequence" => {
            const first = args.signal();
            const first_delay = args.number(u64, "first_delay_ms", true);
            const second = args.signal();
            const second_delay = args.number(u64, "second_delay_ms", true);
            sleepMs(first_delay);
            sendSignal(c.getppid(), first, "kill parent failed");
            sleepMs(second_delay);
            sendSignal(c.getppid(), second, "kill parent failed");
        },
        .@"trap-and-wait" => {
            const ready = args.path("ready");
            const caught = args.path("caught");
            signalAction(args.signal(), trap, "sigaction failed");
            try markerWrite(allocator, ready, "ready");
            while (!trapped.load(.seq_cst)) sleepMs(10);
            try markerWrite(allocator, caught, "caught");
        },
    }
}

fn fatal(comptime format: []const u8, args: anytype) noreturn {
    var buffer: [8192]u8 = undefined;
    const message = std.fmt.bufPrint(&buffer, "xsh-test-helper: " ++ format ++ "\n", args) catch "xsh-test-helper: error message too long\n";
    _ = c.write(c.STDERR_FILENO, message.ptr, message.len);
    std.process.exit(2);
}

fn osFailure(comptime operation: []const u8, code: std.posix.E) noreturn {
    fatal(operation ++ ": {s} (os error {d})", .{ std.mem.span(strerror(@intFromEnum(code))), @intFromEnum(code) });
}

fn pathFailure(comptime operation: []const u8, path: []const u8, code: std.posix.E) noreturn {
    fatal(operation ++ " {s}: {s} (os error {d})", .{ path, std.mem.span(strerror(@intFromEnum(code))), @intFromEnum(code) });
}

fn read(fd: c.fd_t, bytes: []u8, path: ?[]const u8) usize {
    while (true) {
        const count = c.read(fd, bytes.ptr, bytes.len);
        switch (std.posix.errno(count)) {
            .SUCCESS => return @intCast(count),
            .INTR => continue,
            else => |code| if (path) |name| pathFailure("read", name, code) else osFailure("read", code),
        }
    }
}

fn writeAll(fd: c.fd_t, bytes: []const u8, path: ?[]const u8) void {
    var remaining = bytes;
    while (remaining.len != 0) {
        const count = c.write(fd, remaining.ptr, remaining.len);
        switch (std.posix.errno(count)) {
            .SUCCESS => if (count > 0) {
                remaining = remaining[@intCast(count)..];
            } else fatal("failed to write whole buffer", .{}),
            .INTR => continue,
            else => |code| if (path) |name| pathFailure("write", name, code) else osFailure("write", code),
        }
    }
}

fn writeHexLine(allocator: std.mem.Allocator, arg: []const u8) !void {
    const line = try allocator.alloc(u8, arg.len * 2 + 1);
    const hex = "0123456789abcdef";
    for (arg, 0..) |byte, index| {
        line[index * 2] = hex[byte >> 4];
        line[index * 2 + 1] = hex[byte & 15];
    }
    line[line.len - 1] = '\n';
    writeAll(c.STDOUT_FILENO, line, null);
}

fn completionOutput(args: *Args) noreturn {
    const code = args.number(i32, "exit code", false);
    var remaining = args.number(usize, "byte count", false);
    const chunk: [8192]u8 = @splat('x');
    while (remaining != 0) {
        const count = @min(remaining, chunk.len);
        writeAll(c.STDOUT_FILENO, chunk[0..count], null);
        remaining -= count;
    }
    std.process.exit(@truncate(@as(u32, @bitCast(code))));
}

fn copyInput(copy_stderr: bool, sink: ?*u64) void {
    var chunk: [8192]u8 = undefined;
    while (true) {
        const count = read(c.STDIN_FILENO, &chunk, null);
        if (count == 0) return;
        if (sink) |total| {
            total.* += count;
        } else {
            writeAll(c.STDOUT_FILENO, chunk[0..count], null);
            if (copy_stderr) writeAll(c.STDERR_FILENO, chunk[0..count], null);
        }
    }
}

fn bytesPrefix(allocator: std.mem.Allocator, count: usize) !void {
    const bytes = try allocator.alloc(u8, count);
    var total: usize = 0;
    while (total != bytes.len) {
        const got = read(c.STDIN_FILENO, bytes[total..], null);
        if (got == 0) fatal("failed to fill whole buffer", .{});
        total += got;
    }
    writeAll(c.STDOUT_FILENO, bytes, null);
}

fn fileWrite(path: [:0]const u8, bytes: []const u8) void {
    const fd = c.open(path, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .CLOEXEC = true }, @as(c.mode_t, 0o666));
    if (fd < 0) osFailure("open", std.posix.errno(fd));
    defer _ = c.close(fd);
    writeAll(fd, bytes, null);
}

fn markerWrite(allocator: std.mem.Allocator, path: [:0]const u8, bytes: []const u8) !void {
    const staging = try std.fmt.allocPrintSentinel(allocator, "{s}.partial", .{path}, 0);
    fileWrite(staging, bytes);
    const renamed = c.rename(staging, path);
    if (renamed != 0) osFailure("rename", std.posix.errno(renamed));
}

fn nowMs() u64 {
    var now: c.timespec = undefined;
    const result = c.clock_gettime(.MONOTONIC, &now);
    if (result != 0) osFailure("read monotonic clock", std.posix.errno(result));
    return @intCast(now.sec * 1000 + @divTrunc(now.nsec, 1_000_000));
}

fn sleepMs(millis: u64) void {
    var request: c.timespec = .{ .sec = @intCast(millis / 1000), .nsec = @intCast((millis % 1000) * 1_000_000) };
    var leftover: c.timespec = undefined;
    while (true) {
        const result = c.nanosleep(&request, &leftover);
        switch (std.posix.errno(result)) {
            .SUCCESS => return,
            .INTR => request = leftover,
            else => |code| osFailure("sleep", code),
        }
    }
}

fn sleepForever() noreturn {
    while (true) sleepMs(1000);
}

fn trap(_: std.posix.SIG) callconv(.c) void {
    trapped.store(true, .seq_cst);
}

fn signalAction(signal: c_int, handler: ?std.posix.Sigaction.handler_fn, comptime failure: []const u8) void {
    const action: std.posix.Sigaction = .{ .handler = .{ .handler = handler }, .mask = std.posix.sigemptyset(), .flags = 0 };
    const result = c.sigaction(@enumFromInt(signal), &action, null);
    if (result != 0) osFailure(failure, std.posix.errno(result));
}

fn sendSignal(pid: c.pid_t, signal: c_int, comptime failure: []const u8) void {
    const result = c.kill(pid, @enumFromInt(signal));
    if (result != 0) osFailure(failure, std.posix.errno(result));
}

fn ignoreInterrupts() void {
    signalAction(@intFromEnum(std.posix.SIG.TERM), std.posix.SIG.IGN, "sigaction ignore failed");
    signalAction(@intFromEnum(std.posix.SIG.INT), std.posix.SIG.IGN, "sigaction ignore failed");
}

fn leakProcess(allocator: std.mem.Allocator, args: *Args, new_session: bool) !noreturn {
    const ready = args.path("ready");
    const leak = args.path("leak");
    const child = c.fork();
    if (child < 0) osFailure("fork failed", std.posix.errno(child));
    if (child == 0) {
        if (new_session) {
            const sid = c.setsid();
            if (sid < 0) osFailure("setsid failed", std.posix.errno(sid));
            var buffer: [32]u8 = undefined;
            try markerWrite(allocator, ready, try std.fmt.bufPrint(&buffer, "{d}\n", .{c.getpid()}));
            sleepMs(700);
            try markerWrite(allocator, leak, "leaked");
            sleepForever();
        }
        ignoreInterrupts();
        sleepMs(2000);
        try markerWrite(allocator, leak, "leaked");
        std.process.exit(0);
    }
    if (!new_session) try markerWrite(allocator, ready, "ready");
    ignoreInterrupts();
    sleepForever();
}

fn openFifo(fifo: [:0]const u8, deadline: u64) c.fd_t {
    while (nowMs() < deadline) {
        const flags: c.O = .{ .ACCMODE = .WRONLY, .NONBLOCK = true, .CLOEXEC = true };
        const fd = c.open(fifo, flags);
        if (fd >= 0) {
            const active = c.fcntl(fd, c.F.GETFL);
            if (active < 0) osFailure("read FIFO writer flags", std.posix.errno(active));
            const blocking = active & ~@as(c_int, @bitCast(@as(c.O, .{ .NONBLOCK = true })));
            const changed = c.fcntl(fd, c.F.SETFL, blocking);
            if (changed < 0) osFailure("set FIFO writer flags", std.posix.errno(changed));
            return fd;
        }
        const code = std.posix.errno(fd);
        if (code != .NXIO) pathFailure("open FIFO", fifo, code);
        sleepMs(10);
    }
    fatal("timed out opening FIFO {s} for writing", .{fifo});
}

fn waitForDrain(fd: c.fd_t, deadline: u64) void {
    while (nowMs() < deadline) {
        // The Darwin SDK defines FIONREAD as _IOR('f', 127, int).
        const fionread = if (builtin.os.tag == .macos) 0x4004667f else std.os.linux.T.FIONREAD;
        var unread: c_int = 0;
        const result = c.ioctl(fd, fionread, &unread);
        if (result < 0) osFailure("query unread FIFO bytes", std.posix.errno(result));
        if (unread == 0) return;
        sleepMs(1);
    }
    fatal("timed out waiting for the FIFO reader to consume a chunk", .{});
}

fn fifoWrite(allocator: std.mem.Allocator, args: *Args) !void {
    const fifo = args.path("FIFO path");
    const input = args.path("input path");
    const width = args.number(usize, "chunk width", true);
    const pause = args.number(u64, "pause_ms", true);
    if (args.next() != null) fatal("unexpected argument", .{});
    if (width == 0) fatal("chunk width must be positive", .{});
    const deadline = nowMs() + 14_000;

    const input_fd = c.open(input, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    if (input_fd < 0) pathFailure("read", input, std.posix.errno(input_fd));
    defer _ = c.close(input_fd);
    var data: std.ArrayList(u8) = .empty;
    var buffer: [8192]u8 = undefined;
    while (true) {
        const count = read(input_fd, &buffer, input);
        if (count == 0) break;
        try data.appendSlice(allocator, buffer[0..count]);
    }

    const writer = openFifo(fifo, deadline);
    defer _ = c.close(writer);
    var remaining = data.items;
    while (remaining.len != 0) {
        const count = @min(width, remaining.len);
        writeAll(writer, remaining[0..count], fifo);
        remaining = remaining[count..];
        waitForDrain(writer, deadline);
        const budget = deadline -| nowMs();
        sleepMs(@min(pause, budget));
        if (pause >= budget) fatal("timed out waiting between FIFO chunks", .{});
    }
}

fn showFds(allocator: std.mem.Allocator) !void {
    for (3..1024) |number| {
        const fd: c.fd_t = @intCast(number);
        if (c.fcntl(fd, c.F.GETFD) < 0) continue;
        const description = try describeFd(allocator, fd);
        const line = try std.fmt.allocPrint(allocator, "{d} {s}\n", .{ fd, description });
        writeAll(c.STDOUT_FILENO, line, null);
    }
}

const Descriptor = union(enum) { info: struct { mode: u32, rdev: i128 }, errno: std.posix.E };

fn descriptor(fd: c.fd_t) Descriptor {
    if (builtin.os.tag == .linux) {
        const linux = std.os.linux;
        var stat: linux.Statx = undefined;
        const code = linux.errno(linux.statx(fd, "", linux.AT.EMPTY_PATH, .{ .TYPE = true }, &stat));
        if (code != .SUCCESS) return .{ .errno = code };
        const major: u64 = stat.rdev_major;
        const minor: u64 = stat.rdev_minor;
        // Linux statx splits the device number that libc's makedev packs into dev_t.
        const device = ((major & 0xfffff000) << 32) | ((major & 0xfff) << 8) |
            ((minor & 0xffffff00) << 12) | (minor & 0xff);
        return .{ .info = .{ .mode = stat.mode, .rdev = device } };
    }
    var stat: c.Stat = undefined;
    const code = std.posix.errno(c.fstat(fd, &stat));
    if (code != .SUCCESS) return .{ .errno = code };
    return .{ .info = .{ .mode = stat.mode, .rdev = stat.rdev } };
}

fn describeFd(allocator: std.mem.Allocator, fd: c.fd_t) ![]const u8 {
    const stat = switch (descriptor(fd)) {
        .info => |info| info,
        .errno => |code| return errnoDescription(allocator, "fstat-error", code),
    };
    const kind = switch (stat.mode & c.S.IFMT) {
        c.S.IFSOCK => "socket",
        c.S.IFIFO => "pipe",
        c.S.IFREG => "file",
        c.S.IFDIR => "directory",
        c.S.IFCHR => "character-device",
        else => "other",
    };
    if (stat.mode & c.S.IFMT == c.S.IFSOCK) {
        const local = try socketAddress(allocator, fd, false);
        const peer = try socketAddress(allocator, fd, true);
        return std.fmt.allocPrint(allocator, "socket local={s} peer={s}", .{ local, peer });
    }
    if (builtin.os.tag == .macos) {
        var path: [1024]u8 = @splat(0);
        const got = c.fcntl(fd, c.F.GETPATH, &path);
        const location = if (got == 0) std.mem.sliceTo(&path, 0) else try errnoDescription(allocator, "error", std.posix.errno(got));
        return std.fmt.allocPrint(allocator, "{s} rdev={d} path={s}", .{ kind, stat.rdev, location });
    }
    return std.fmt.allocPrint(allocator, "{s} rdev={d}", .{ kind, stat.rdev });
}

fn errnoDescription(allocator: std.mem.Allocator, field: []const u8, code: std.posix.E) ![]const u8 {
    return std.fmt.allocPrint(allocator, "{s}={s} (os error {d})", .{ field, std.mem.span(strerror(@intFromEnum(code))), @intFromEnum(code) });
}

fn socketAddress(allocator: std.mem.Allocator, fd: c.fd_t, peer: bool) ![]const u8 {
    var storage: c.sockaddr.storage = std.mem.zeroes(c.sockaddr.storage);
    var len: c.socklen_t = @sizeOf(c.sockaddr.storage);
    const address: *c.sockaddr = @ptrCast(&storage);
    const got = if (peer) c.getpeername(fd, address, &len) else c.getsockname(fd, address, &len);
    if (got != 0) return errnoDescription(allocator, "error", std.posix.errno(got));
    switch (address.family) {
        c.AF.UNIX => return "unix",
        c.AF.INET => if (len >= @sizeOf(c.sockaddr.in)) {
            const inet: *const c.sockaddr.in = @ptrCast(&storage);
            return std.fmt.allocPrint(allocator, "inet:{d}", .{std.mem.bigToNative(u16, inet.port)});
        },
        c.AF.INET6 => if (len >= @sizeOf(c.sockaddr.in6)) {
            const inet: *const c.sockaddr.in6 = @ptrCast(&storage);
            return std.fmt.allocPrint(allocator, "inet6:{d}", .{std.mem.bigToNative(u16, inet.port)});
        },
        else => {},
    }
    return std.fmt.allocPrint(allocator, "family={d}", .{address.family});
}
