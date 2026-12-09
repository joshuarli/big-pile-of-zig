//! ssh.exec over an owned session: XSH's option admission, then one command
//! driven through the libs/ssh channel machinery on the session's socket,
//! with capture limits, file streams, deadlines, cancellation and
//! submission certainty as XSH's client reports them.
const std = @import("std");
const builtin = @import("builtin");
const ssh = @import("ssh");
const host_ssh = @import("host_ssh.zig");
const ssh_client = @import("ssh_client.zig");

const Failure = host_ssh.Failure;
const Connection = ssh_client.Connection;

pub const EnvEntry = struct { name: []const u8, value: ?[]const u8 };

pub const Value = union(enum) {
    null,
    int: i64,
    str: []const u8,
    path: []const u8,
    bytes: []const u8,
    record: []const EnvEntry,
    other,
};

pub const Option = struct { name: []const u8, value: Value };

/// Reports whether the running command must be cancelled.
pub const Interrupt = struct {
    context: *const anyopaque,
    check: *const fn (*const anyopaque) bool,

    fn fired(self: Interrupt) bool {
        return self.check(self.context);
    }
};

pub const Status = union(enum) { exited: u32, signaled: []const u8, missing };

/// A command's outcome; `stdout` and `stderr` are owned by the caller's gpa.
pub const Output = struct { status: Status, stdout: []u8, stderr: []u8 };

pub const Outcome = union(enum) { output: Output, failure: Failure };

const Request = struct {
    timeout_ms: ?u64 = null,
    max_output: usize = ssh.exec.default_max_output,
    stdin: ?[]const u8 = null,
    stdin_path: ?[]const u8 = null,
    env: []const EnvEntry = &.{},
    stdout_path: ?[]const u8 = null,
    stderr_path: ?[]const u8 = null,
};

const Refusal = error{Refused};

const Reader = struct {
    arena: std.mem.Allocator,
    options: []const Option,
    failure: Failure = undefined,

    fn get(self: *const Reader, name: []const u8) Value {
        for (self.options) |option| if (std.mem.eql(u8, option.name, name)) return option.value;
        return .null;
    }

    fn refuse(self: *Reader, variant: host_ssh.Variant, comptime format: []const u8, args: anytype) (Refusal || error{OutOfMemory}) {
        self.failure = .{ .variant = variant, .message = try std.fmt.allocPrint(self.arena, format, args) };
        return error.Refused;
    }

    fn positive(self: *Reader, name: []const u8) (Refusal || error{OutOfMemory})!?u64 {
        return switch (self.get(name)) {
            .null => null,
            .int => |number| if (number > 0) @intCast(number) else self.refuse(.Options, "{s} must be positive", .{name}),
            else => self.refuse(.Options, "{s} must be Int", .{name}),
        };
    }

    fn path(self: *Reader, name: []const u8) (Refusal || error{OutOfMemory})!?[]const u8 {
        return switch (self.get(name)) {
            .null => null,
            .path => |bytes| bytes,
            else => self.refuse(.Options, "{s} must be Path", .{name}),
        };
    }
};

fn admit(reader: *Reader) (Refusal || error{OutOfMemory})!Request {
    var request: Request = .{};
    request.timeout_ms = try reader.positive("timeout_ms");
    if (try reader.positive("max_output")) |limit| request.max_output = @intCast(@min(limit, std.math.maxInt(usize)));
    request.stdin = switch (reader.get("stdin")) {
        .null => null,
        .bytes => |bytes| bytes,
        else => return reader.refuse(.Options, "stdin must be Bytes", .{}),
    };
    request.stdin_path = try reader.path("stdin_path");
    request.env = switch (reader.get("env")) {
        .null => &.{},
        .record => |entries| entries: {
            for (entries) |entry| if (entry.value == null) return reader.refuse(.Options, "env.{s} must be Str", .{entry.name});
            break :entries entries;
        },
        else => return reader.refuse(.Options, "env must be a Record of Str", .{}),
    };
    request.stdout_path = try reader.path("stdout_path");
    request.stderr_path = try reader.path("stderr_path");
    return request;
}

/// Rust's `{:?}` rendering of a string.
fn debugQuoted(arena: std.mem.Allocator, text: []const u8) error{OutOfMemory}![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.append(arena, '"');
    const view = std.unicode.Utf8View.init(text) catch return std.fmt.allocPrint(arena, "\"{s}\"", .{text});
    var it = view.iterator();
    while (it.nextCodepoint()) |code| switch (code) {
        '"' => try out.appendSlice(arena, "\\\""),
        '\\' => try out.appendSlice(arena, "\\\\"),
        '\n' => try out.appendSlice(arena, "\\n"),
        '\r' => try out.appendSlice(arena, "\\r"),
        '\t' => try out.appendSlice(arena, "\\t"),
        0 => try out.appendSlice(arena, "\\0"),
        else => if (code < 0x20 or code == 0x7f)
            try out.print(arena, "\\u{{{x}}}", .{code})
        else {
            var buffer: [4]u8 = undefined;
            const length = std.unicode.utf8Encode(code, &buffer) catch unreachable;
            try out.appendSlice(arena, buffer[0..length]);
        },
    };
    try out.append(arena, '"');
    return out.items;
}

fn portableName(name: []const u8) bool {
    if (name.len == 0 or name.len > ssh.exec.max_environment_name) return false;
    if (name[0] != '_' and !std.ascii.isAlphabetic(name[0])) return false;
    for (name[1..]) |c| if (c != '_' and !std.ascii.isAlphanumeric(c)) return false;
    return true;
}

fn environmentRefusal(arena: std.mem.Allocator, env: []const EnvEntry) error{OutOfMemory}!?[]const u8 {
    if (env.len > ssh.exec.max_environment) {
        const message = try std.fmt.allocPrint(arena, "invalid environment: more than {d} variables", .{ssh.exec.max_environment});
        return message;
    }
    for (env) |entry| {
        if (!portableName(entry.name)) {
            const message = try std.fmt.allocPrint(arena, "invalid environment: {s} is not a portable variable name", .{try debugQuoted(arena, entry.name)});
            return message;
        }
        const value = entry.value.?;
        if (std.mem.indexOfScalar(u8, value, 0) != null or value.len > ssh.exec.max_environment_value) {
            const message = try std.fmt.allocPrint(arena, "invalid environment: the value of {s} has a NUL byte or exceeds {d} bytes", .{ entry.name, ssh.exec.max_environment_value });
            return message;
        }
    }
    return null;
}

const Opened = union(enum) { fd: std.c.fd_t, errno: std.posix.E };

fn openFile(arena: std.mem.Allocator, path: []const u8, write: bool) error{OutOfMemory}!Opened {
    const terminated = try arena.dupeSentinel(u8, path, 0);
    const flags: std.c.O = if (write)
        .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .NONBLOCK = true, .CLOEXEC = true }
    else
        .{ .ACCMODE = .RDONLY, .NONBLOCK = true, .CLOEXEC = true };
    const fd = while (true) {
        const opened = std.c.open(terminated, flags, @as(std.c.mode_t, 0o666));
        const code = std.posix.errno(opened);
        if (code == .INTR) continue;
        if (code != .SUCCESS) return .{ .errno = code };
        break opened;
    };
    const current = std.c.fcntl(fd, std.c.F.GETFL);
    const nonblock: c_int = @bitCast(std.c.O{ .NONBLOCK = true });
    _ = std.c.fcntl(fd, std.c.F.SETFL, current & ~nonblock);
    return .{ .fd = fd };
}

const Files = struct {
    stdin: ?std.c.fd_t = null,
    stdout: ?std.c.fd_t = null,
    stderr: ?std.c.fd_t = null,

    fn close(self: Files) void {
        inline for (.{ self.stdin, self.stdout, self.stderr }) |fd| if (fd) |open| {
            _ = std.c.close(open);
        };
    }
};

/// Run `command` as XSH's `ssh.exec` does. Failure messages and a signal
/// name are allocated in `arena`; captured output in `gpa`.
pub fn exec(gpa: std.mem.Allocator, arena: std.mem.Allocator, connection: *Connection, command: []const u8, options: []const Option, interrupt: Interrupt) error{OutOfMemory}!Outcome {
    var reader: Reader = .{ .arena = arena, .options = options };
    const request = admit(&reader) catch |err| switch (err) {
        error.Refused => return .{ .failure = reader.failure },
        error.OutOfMemory => return error.OutOfMemory,
    };
    var files: Files = .{};
    defer files.close();
    if (request.stdin_path) |path| switch (try openFile(arena, path, false)) {
        .fd => |fd| files.stdin = fd,
        .errno => |code| return local(arena, "cannot open {s}: {s}", path, code),
    };
    if (request.stdout_path) |path| switch (try openFile(arena, path, true)) {
        .fd => |fd| files.stdout = fd,
        .errno => |code| return local(arena, "cannot create {s}: {s}", path, code),
    };
    if (request.stderr_path) |path| switch (try openFile(arena, path, true)) {
        .fd => |fd| files.stderr = fd,
        .errno => |code| return local(arena, "cannot create {s}: {s}", path, code),
    };
    if (!connection.usable) return .{ .failure = .{ .variant = .Unusable, .message = "SSH connection is unusable after an earlier failure" } };
    if (try environmentRefusal(arena, request.env)) |message| return .{ .failure = .{ .variant = .Options, .message = message } };

    var driver: Driver = .{
        .gpa = gpa,
        .arena = arena,
        .connection = connection,
        .command = command,
        .request = request,
        .files = files,
        .interrupt = interrupt,
        .started = now(),
    };
    defer driver.deinit();
    driver.run() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Stopped => {
            connection.usable = false;
            _ = std.c.shutdown(connection.fd, 2);
            return .{ .failure = driver.failure };
        },
    };
    const stdout = try driver.stdout.toOwnedSlice(gpa);
    errdefer gpa.free(stdout);
    return .{ .output = .{ .status = driver.status, .stdout = stdout, .stderr = try driver.stderr.toOwnedSlice(gpa) } };
}

fn local(arena: std.mem.Allocator, comptime format: []const u8, path: []const u8, code: std.posix.E) error{OutOfMemory}!Outcome {
    return .{ .failure = .{ .variant = .Local, .message = try std.fmt.allocPrint(arena, format, .{ path, try host_ssh.osError(arena, code) }) } };
}

fn now() u64 {
    var spec: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &spec);
    return @as(u64, @intCast(spec.sec)) * std.time.ms_per_s + @as(u64, @intCast(spec.nsec)) / std.time.ns_per_ms;
}

const Stop = error{Stopped};

const interrupt_poll_ms: u64 = 50;
const cancel_wait_ms: u64 = 2_000;
const input_chunk: usize = 64 * 1024;

const Phase = enum { opening, environment, starting, running, closed };

const Driver = struct {
    gpa: std.mem.Allocator,
    arena: std.mem.Allocator,
    connection: *Connection,
    command: []const u8,
    request: Request,
    files: Files,
    interrupt: Interrupt,
    started: u64,
    failure: Failure = undefined,
    phase: Phase = .opening,
    channel: u32 = 0,
    channel_open: bool = false,
    env_sent: usize = 0,
    request_pending: bool = false,
    submitted: bool = false,
    awaiting_command: bool = false,
    last_progress: u64 = 0,
    stdin_offset: usize = 0,
    stdin_eof: bool = false,
    pending: std.ArrayList(u8) = .empty,
    eof_sent: bool = false,
    eof_received: bool = false,
    close_sent: bool = false,
    status: Status = .missing,
    stdout: std.ArrayList(u8) = .empty,
    stderr: std.ArrayList(u8) = .empty,
    scratch: [16 * 1024]u8 = undefined,

    fn deinit(self: *Driver) void {
        std.crypto.secureZero(u8, self.pending.allocatedSlice());
        self.pending.deinit(self.gpa);
        self.stdout.deinit(self.gpa);
        self.stderr.deinit(self.gpa);
        if (self.channel_open) _ = self.connection.client.clearChannelExitResult(self.channel);
        self.* = undefined;
    }

    fn certainty(self: *const Driver) host_ssh.Certainty {
        return if (self.submitted) .submitted else .not_submitted;
    }

    fn when(self: *const Driver) []const u8 {
        return if (self.submitted) "after" else "before";
    }

    fn stop(self: *Driver, variant: host_ssh.Variant, certainty_: host_ssh.Certainty, comptime format: []const u8, args: anytype) (Stop || error{OutOfMemory}) {
        self.failure = .{ .variant = variant, .certainty = certainty_, .message = try std.fmt.allocPrint(self.arena, format, args) };
        return error.Stopped;
    }

    fn transport(self: *Driver, detail: []const u8) (Stop || error{OutOfMemory}) {
        return self.stop(.Transport, self.certainty(), "SSH transport failed {s} submission: {s}", .{ self.when(), detail });
    }

    fn timeout(self: *Driver) (Stop || error{OutOfMemory}) {
        return self.stop(.Timeout, self.certainty(), "SSH operation timed out {s} submission", .{self.when()});
    }

    fn protocol(self: *Driver, err: anyerror) (Stop || error{OutOfMemory}) {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return self.stop(.Protocol, self.certainty(), "SSH protocol error: {s}", .{@errorName(err)});
    }

    fn deadline(self: *const Driver) ?u64 {
        const limit = self.request.timeout_ms orelse return null;
        return self.started +| limit;
    }

    fn checkLimits(self: *Driver) (Stop || error{OutOfMemory})!void {
        if (self.interrupt.fired()) return self.cancel();
        const current = now();
        if (self.deadline()) |limit| if (current >= limit) return self.timeout();
        if (!self.awaiting_command and current -| self.last_progress >= self.connection.timeout_ms) return self.timeout();
    }

    fn waitMs(self: *const Driver) c_int {
        var wait: u64 = interrupt_poll_ms;
        const current = now();
        if (self.deadline()) |limit| wait = @min(wait, limit -| current);
        if (!self.awaiting_command) wait = @min(wait, (self.last_progress + self.connection.timeout_ms) -| current);
        return @intCast(wait);
    }

    fn run(self: *Driver) (Stop || error{OutOfMemory})!void {
        self.last_progress = now();
        while (true) {
            try self.checkLimits();
            if (self.connection.client.openSessionChannel()) |id| {
                self.channel = id;
                self.channel_open = true;
                break;
            } else |err| switch (err) {
                error.cannotAcceptWrite, error.NotReady => if (!try self.pumpOnce()) try self.waitIo(),
                else => return self.protocol(err),
            }
        }
        while (self.phase != .closed) {
            try self.checkLimits();
            if (try self.pumpOnce()) continue;
            if (try self.advance()) continue;
            try self.waitIo();
        }
    }

    /// Exchange bytes with the socket or handle one transport event.
    fn pumpOnce(self: *Driver) (Stop || error{OutOfMemory})!bool {
        const client = &self.connection.client;
        const event = client.getNextEvent() catch |err| switch (err) {
            error.NotReady => return false,
            else => return self.protocol(err),
        };
        switch (event) {
            .ReadyToProduce => |count| return self.produce(count),
            .ReadyToConsume => |count| return self.consume(count),
            .ReadyToConsumeAndProduce => |counts| {
                const produced = try self.produce(counts.produce);
                const consumed = try self.consume(counts.consume);
                return produced or consumed;
            },
            .Event => |code| {
                try self.handle(code);
                return true;
            },
        }
    }

    fn exitStatus(self: *Driver) error{OutOfMemory}!?Status {
        const result = self.connection.client.channelExitResult(self.channel) orelse return null;
        return switch (result) {
            .Status => |value| .{ .exited = value },
            .Signal => |signal| .{ .signaled = try self.arena.dupe(u8, signal.signal_name) },
            .NoResult => .missing,
        };
    }

    fn handle(self: *Driver, code: anytype) (Stop || error{OutOfMemory})!void {
        const client = &self.connection.client;
        switch (code) {
            .ChannelOpened => |id| {
                if (id == self.channel) self.phase = .environment;
            },
            .ChannelOpenFailure => |failure| {
                const description = try self.arena.dupe(u8, failure.description);
                const reason = failure.reason_code;
                client.clearEvent(code) catch |err| return self.protocol(err);
                self.channel_open = false;
                return self.stop(.Channel, self.certainty(), "SSH channel failed: channel open failed ({d}): {s}", .{ reason, description });
            },
            .RxData => |data| if (data.channel == self.channel) try self.deliver(.stdout, data.data),
            .RxExtendedData => |data| if (data.channel == self.channel and data.data_type == 1) try self.deliver(.stderr, data.data),
            .ChannelEof => |id| if (id == self.channel) {
                self.eof_received = true;
            },
            .ChannelClosed => |id| if (id == self.channel) {
                self.status = try self.exitStatus() orelse .missing;
                self.phase = .closed;
            },
            .EndSession => |reason| return switch (reason) {
                .ServerDisconnect => |disconnect| self.transport(try std.fmt.allocPrint(self.arena, "server disconnected (reason {d}): {s}", .{ disconnect.code, disconnect.description })),
                else => self.transport("connection closed"),
            },
            else => {},
        }
        client.clearEvent(code) catch |err| return self.protocol(err);
    }

    fn deliver(self: *Driver, stream: enum { stdout, stderr }, data: []const u8) (Stop || error{OutOfMemory})!void {
        const file = if (stream == .stdout) self.files.stdout else self.files.stderr;
        if (file) |fd| {
            var written: usize = 0;
            while (written < data.len) {
                const count = std.c.write(fd, data[written..].ptr, data.len - written);
                const code = std.posix.errno(count);
                if (code == .INTR) continue;
                if (code != .SUCCESS) return self.stop(.Transport, .submitted, "SSH transport failed after submission: {s} write failed: {s}", .{ @tagName(stream), try host_ssh.osError(self.arena, code) });
                written += @intCast(count);
            }
            return;
        }
        const capture = if (stream == .stdout) &self.stdout else &self.stderr;
        if (data.len > self.request.max_output - capture.items.len)
            return self.stop(.OutputLimit, .submitted, "{s} exceeded the capture limit", .{@tagName(stream)});
        try capture.appendSlice(self.gpa, data);
    }

    /// Move the command forward: its requests, stdin and the channel's close.
    fn advance(self: *Driver) (Stop || error{OutOfMemory})!bool {
        const client = &self.connection.client;
        switch (self.phase) {
            .opening, .closed => return false,
            .running => return self.feed(),
            .environment, .starting => {},
        }
        if (self.request_pending) {
            const status = client.channelRequestStatus(self.channel) orelse return self.transport("connection closed");
            switch (status.outcome) {
                .Pending => return false,
                .Accepted, .NoReply => {},
                .Rejected => return self.stop(.Rejected, .not_submitted, "server rejected the {s} request", .{@tagName(status.kind)}),
                .EndedUnacknowledged => return self.transport("connection closed"),
            }
            client.clearChannelRequest(self.channel) catch |err| return self.protocol(err);
            self.request_pending = false;
            if (self.phase == .starting) {
                self.phase = .running;
                self.awaiting_command = true;
            }
            return true;
        }
        if (self.env_sent < self.request.env.len) {
            const entry = self.request.env[self.env_sent];
            client.sendChannelEnvRequest(self.channel, entry.name, entry.value.?) catch |err| switch (err) {
                error.cannotAcceptWrite => return false,
                else => return self.protocol(err),
            };
            self.env_sent += 1;
            self.request_pending = true;
            return true;
        }
        self.submitted = true;
        client.sendChannelExecRequest(self.channel, self.command, true) catch |err| switch (err) {
            error.cannotAcceptWrite => {
                self.submitted = false;
                return false;
            },
            else => return self.protocol(err),
        };
        self.phase = .starting;
        self.request_pending = true;
        return true;
    }

    fn feed(self: *Driver) (Stop || error{OutOfMemory})!bool {
        const client = &self.connection.client;
        if (self.close_sent) return false;
        if (self.eof_received and self.eof_sent) {
            client.sendChannelClose(self.channel) catch |err| switch (err) {
                error.cannotAcceptWrite => return false,
                else => return self.protocol(err),
            };
            self.close_sent = true;
            return true;
        }
        if (self.eof_sent) return false;
        if (self.pending.items.len == 0 and !self.stdin_eof) try self.refill();
        if (self.pending.items.len != 0) {
            const buffer = client.getChannelWriteBuffer(self.channel) catch |err| return self.protocol(err);
            if (buffer.len == 0) return false;
            const count = @min(buffer.len, self.pending.items.len);
            @memcpy(buffer[0..count], self.pending.items[0..count]);
            client.channelWriteComplete(self.channel, count) catch |err| switch (err) {
                error.cannotAcceptWrite => return false,
                else => return self.protocol(err),
            };
            self.pending.replaceRangeAssumeCapacity(0, count, &.{});
            return true;
        }
        if (!self.stdin_eof) return false;
        client.sendChannelEof(self.channel) catch |err| switch (err) {
            error.cannotAcceptWrite => return false,
            else => return self.protocol(err),
        };
        self.eof_sent = true;
        return true;
    }

    fn refill(self: *Driver) (Stop || error{OutOfMemory})!void {
        if (self.request.stdin) |head| if (self.stdin_offset < head.len) {
            const count = @min(head.len - self.stdin_offset, input_chunk);
            try self.pending.appendSlice(self.gpa, head[self.stdin_offset..][0..count]);
            self.stdin_offset += count;
            return;
        };
        const fd = self.files.stdin orelse {
            self.stdin_eof = true;
            return;
        };
        try self.pending.ensureTotalCapacity(self.gpa, input_chunk);
        while (true) {
            const count = std.c.read(fd, self.pending.allocatedSlice().ptr, input_chunk);
            const code = std.posix.errno(count);
            if (code == .INTR) continue;
            if (code == .AGAIN) return;
            if (code != .SUCCESS) return self.transport(try std.fmt.allocPrint(self.arena, "stdin read failed: {s}", .{try host_ssh.osError(self.arena, code)}));
            if (count == 0) self.stdin_eof = true;
            self.pending.items.len = @intCast(count);
            return;
        }
    }

    fn produce(self: *Driver, count: usize) (Stop || error{OutOfMemory})!bool {
        const client = &self.connection.client;
        const bytes = client.peek(count) catch |err| return self.protocol(err);
        const flags: c_int = if (builtin.os.tag == .linux) std.c.MSG.NOSIGNAL else 0;
        while (true) {
            const written = std.c.send(self.connection.fd, bytes.ptr, bytes.len, flags);
            const code = std.posix.errno(written);
            if (code == .INTR) continue;
            if (code == .AGAIN) return false;
            if (code != .SUCCESS) return self.transport(try host_ssh.osError(self.arena, code));
            if (written == 0) return self.transport("write returned zero");
            self.last_progress = now();
            client.consumed(@intCast(written)) catch |err| return self.protocol(err);
            return true;
        }
    }

    fn consume(self: *Driver, count: usize) (Stop || error{OutOfMemory})!bool {
        while (true) {
            const got = std.c.read(self.connection.fd, &self.scratch, @min(count, self.scratch.len));
            const code = std.posix.errno(got);
            if (code == .INTR) continue;
            if (code == .AGAIN) return false;
            if (code != .SUCCESS) return self.transport(try host_ssh.osError(self.arena, code));
            if (got == 0) return self.peerClosed();
            self.last_progress = now();
            self.connection.client.write(self.scratch[0..@intCast(got)]) catch |err| return self.protocol(err);
            return true;
        }
    }

    /// The peer ended the connection. A command whose completion and end of
    /// output already arrived still returns its result.
    fn peerClosed(self: *Driver) (Stop || error{OutOfMemory})!bool {
        if (self.phase == .running and self.eof_received) if (try self.exitStatus()) |status| {
            self.status = status;
            self.connection.usable = false;
            _ = std.c.shutdown(self.connection.fd, 2);
            self.phase = .closed;
            return true;
        };
        return self.transport("connection closed");
    }

    fn waitIo(self: *Driver) (Stop || error{OutOfMemory})!void {
        var events: i16 = std.c.POLL.IN;
        if (self.connection.client.getNextEvent()) |ready| switch (ready) {
            .ReadyToProduce, .ReadyToConsumeAndProduce => events |= std.c.POLL.OUT,
            else => {},
        } else |_| {}
        var poll = [_]std.c.pollfd{.{ .fd = self.connection.fd, .events = events, .revents = 0 }};
        const count = std.c.poll(&poll, 1, self.waitMs());
        const code = std.posix.errno(count);
        if (code != .SUCCESS and code != .INTR) return self.transport(try host_ssh.osError(self.arena, code));
    }

    /// Stop the command: after submission one remote TERM, then at most two
    /// seconds for the server to report the command's end.
    fn cancel(self: *Driver) (Stop || error{OutOfMemory}) {
        if (!self.submitted) return self.stop(.Canceled, .not_submitted, "SSH operation cancelled before submission", .{});
        const client = &self.connection.client;
        const limit = now() + cancel_wait_ms;
        var term_sent = self.phase != .running;
        while (now() < limit and self.phase != .closed) {
            if (client.channelExitResult(self.channel) != null) break;
            if (!term_sent) {
                if (client.sendChannelSignal(self.channel, "TERM")) |_| {
                    term_sent = true;
                } else |err| switch (err) {
                    error.cannotAcceptWrite => {},
                    else => break,
                }
            }
            const progressed = self.cancelPump() catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Stopped => break,
            };
            if (!progressed) {
                var poll = [_]std.c.pollfd{.{ .fd = self.connection.fd, .events = std.c.POLL.IN, .revents = 0 }};
                _ = std.c.poll(&poll, 1, @intCast(@min(interrupt_poll_ms, limit -| now())));
            }
        }
        return self.stop(.Canceled, .submitted, "SSH operation cancelled after submission", .{});
    }

    fn cancelPump(self: *Driver) (Stop || error{OutOfMemory})!bool {
        const client = &self.connection.client;
        const event = client.getNextEvent() catch |err| switch (err) {
            error.NotReady => return false,
            else => return error.Stopped,
        };
        switch (event) {
            .ReadyToProduce => |count| return self.produce(count),
            .ReadyToConsume => |count| return self.consume(count),
            .ReadyToConsumeAndProduce => |counts| return (try self.produce(counts.produce)) or (try self.consume(counts.consume)),
            .Event => |code| {
                switch (code) {
                    .RxData, .RxExtendedData => client.clearEvent(code) catch return error.Stopped,
                    else => try self.handle(code),
                }
                return true;
            },
        }
    }
};

const testing = std.testing;

fn expectRefusal(options: []const Option, message: []const u8) !void {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var reader: Reader = .{ .arena = arena_state.allocator(), .options = options };
    try testing.expectError(error.Refused, admit(&reader));
    try testing.expectEqual(host_ssh.Variant.Options, reader.failure.variant);
    try testing.expectEqualStrings(message, reader.failure.message);
}

test "ssh.exec options are refused in XSH's order with its messages" {
    try expectRefusal(&.{.{ .name = "timeout_ms", .value = .{ .str = "1" } }}, "timeout_ms must be Int");
    try expectRefusal(&.{.{ .name = "timeout_ms", .value = .{ .int = 0 } }}, "timeout_ms must be positive");
    try expectRefusal(&.{ .{ .name = "stdin", .value = .{ .str = "x" } }, .{ .name = "max_output", .value = .{ .int = -1 } } }, "max_output must be positive");
    try expectRefusal(&.{.{ .name = "stdin", .value = .{ .str = "x" } }}, "stdin must be Bytes");
    try expectRefusal(&.{.{ .name = "stdin_path", .value = .{ .str = "x" } }}, "stdin_path must be Path");
    try expectRefusal(&.{.{ .name = "env", .value = .{ .record = &.{.{ .name = "A", .value = null }} } }}, "env.A must be Str");
    try expectRefusal(&.{.{ .name = "env", .value = .{ .int = 1 } }}, "env must be a Record of Str");
    try expectRefusal(&.{.{ .name = "stderr_path", .value = .{ .int = 1 } }}, "stderr_path must be Path");
}

test "an environment the client will not send names the variable as Rust prints it" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("invalid environment: \"1BAD\" is not a portable variable name", (try environmentRefusal(arena, &.{.{ .name = "1BAD", .value = "x" }})).?);
    try testing.expectEqualStrings("invalid environment: \"a\\\"b\\n\" is not a portable variable name", (try environmentRefusal(arena, &.{.{ .name = "a\"b\n", .value = "x" }})).?);
    try testing.expectEqualStrings("invalid environment: the value of LC_X has a NUL byte or exceeds 4096 bytes", (try environmentRefusal(arena, &.{.{ .name = "LC_X", .value = "a\x00" }})).?);
    try testing.expect((try environmentRefusal(arena, &.{.{ .name = "LC_XSH", .value = "ok" }})) == null);
}
