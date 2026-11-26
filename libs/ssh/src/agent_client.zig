//! A connection to one explicitly named ssh-agent socket.
//!
//! The caller supplies the socket path and the identity fingerprint; this
//! module reads no environment and never chooses a key on the caller's
//! behalf. One absolute deadline is created before the connect and carried
//! through every request and reply, so a peer that answers slowly one byte
//! at a time cannot extend the operation.

const std = @import("std");
const builtin = @import("builtin");
const agent = @import("agent.zig");
const signer_seam = @import("signer.zig");

const Signer = signer_seam.Signer;

pub const max_answer_bytes = 32 * 1024;
pub const max_key_blob_bytes = 1024;
pub const max_sign_data_bytes = 4096;
const max_request_bytes = 4 + 1 + 4 + max_key_blob_bytes + 4 + max_sign_data_bytes + 4;

pub const Deadline = struct {
    timestamp: ?std.Io.Timestamp = null,

    pub fn fromNow(io: std.Io, milliseconds: u64) Deadline {
        const duration: std.Io.Duration = .{
            .nanoseconds = @intCast(milliseconds * std.time.ns_per_ms),
        };
        return .{ .timestamp = std.Io.Timestamp.addDuration(
            std.Io.Timestamp.now(io, .awake),
            duration,
        ) };
    }

    pub fn remainingMs(self: Deadline, io: std.Io) Error!i32 {
        const stamp = self.timestamp orelse return std.math.maxInt(i32);
        const left = stamp.nanoseconds - std.Io.Timestamp.now(io, .awake).nanoseconds;
        if (left <= 0) return error.DeadlineExceeded;
        return @intCast(@min(@divTrunc(left, std.time.ns_per_ms), std.math.maxInt(i32)));
    }
};

pub const Error = error{
    DeadlineExceeded,
    AgentNotConnected,
    AgentIdentityNotSelected,
    AgentIdentityNotFound,
    InvalidFingerprint,
    AgentAnswerTooLong,
    EmptyAgentAnswer,
    SocketClosed,
    SocketIo,
    SocketPathTooLong,
    SignDataTooLong,
} || agent.BuildError || agent.ParseError;

pub const AgentClient = struct {
    io: std.Io,
    stream: ?std.Io.net.Stream = null,
    deadline: Deadline,

    request_storage: [max_request_bytes]u8 = undefined,
    answer_storage: [max_answer_bytes]u8 = undefined,
    key_blob_storage: [max_key_blob_bytes]u8 = undefined,
    key_blob_len: usize = 0,
    algorithm_len: usize = 0,
    fault: ?Error = null,

    /// Allocates on the heap: the answer and request buffers are tens of
    /// kilobytes, and a stack copy after connect would invalidate the
    /// slices a `Signer` holds.
    pub fn create(allocator: std.mem.Allocator) !*AgentClient {
        return allocator.create(AgentClient);
    }

    pub fn destroy(c: *AgentClient, allocator: std.mem.Allocator) void {
        c.close();
        allocator.destroy(c);
    }

    pub fn connect(c: *AgentClient, io: std.Io, path: []const u8, deadline: Deadline) Error!void {
        _ = try deadline.remainingMs(io);
        const address = std.Io.net.UnixAddress.init(path) catch return error.SocketPathTooLong;
        const stream = address.connect(io) catch return error.SocketIo;
        _ = deadline.remainingMs(io) catch |err| {
            stream.close(io);
            return err;
        };
        c.io = io;
        c.stream = stream;
        c.deadline = deadline;
        c.key_blob_len = 0;
        c.algorithm_len = 0;
        c.fault = null;
    }

    pub fn close(c: *AgentClient) void {
        if (c.stream) |stream| stream.close(c.io);
        c.stream = null;
        c.key_blob_len = 0;
    }

    pub fn publicBlob(c: *const AgentClient) ?[]const u8 {
        if (c.key_blob_len == 0) return null;
        return c.key_blob_storage[0..c.key_blob_len];
    }

    pub fn signer(c: *AgentClient) ?Signer {
        if (c.key_blob_len == 0) return null;
        return .{
            .ctx = c,
            .algorithm = c.algorithmName(),
            .public_blob = c.publicBlob().?,
            .sign = signForSigner,
        };
    }

    /// Asks for the one identity `fingerprint_text` names and keeps its blob.
    pub fn selectIdentity(c: *AgentClient, fingerprint_text: []const u8) Error!agent.Identity {
        return c.selectFallible(fingerprint_text) catch |err| {
            c.fault = err;
            return err;
        };
    }

    fn selectFallible(c: *AgentClient, fingerprint_text: []const u8) Error!agent.Identity {
        var digest: [32]u8 = undefined;
        agent.parseFingerprint(fingerprint_text, &digest) catch return error.InvalidFingerprint;
        const request = try agent.writeRequestIdentities(&c.request_storage);
        const answer = try c.exchange(request);
        var it = try agent.parseIdentitiesAnswer(answer);
        const chosen = it.selectFingerprint(&digest) catch |err| switch (err) {
            error.IdentityNotFound => return error.AgentIdentityNotFound,
            else => return err,
        };
        if (chosen.key_blob.len > max_key_blob_bytes) return error.KeyBlobTooLong;
        @memcpy(c.key_blob_storage[0..chosen.key_blob.len], chosen.key_blob);
        c.key_blob_len = chosen.key_blob.len;
        const name = (agent.Identity{ .key_blob = c.publicBlob().?, .comment = "" }).algorithm() orelse
            return error.UnexpectedAgentMessage;
        c.algorithm_len = name.len;
        return .{ .key_blob = c.publicBlob().?, .comment = chosen.comment };
    }

    pub fn sign(c: *AgentClient, message: []const u8, out: []u8) Error![]u8 {
        return c.signFallible(message, out) catch |err| {
            c.fault = err;
            return err;
        };
    }

    fn signFallible(c: *AgentClient, message: []const u8, out: []u8) Error![]u8 {
        if (c.key_blob_len == 0) return error.AgentIdentityNotSelected;
        if (message.len > max_sign_data_bytes) return error.SignDataTooLong;
        const request = try agent.writeSignRequest(
            &c.request_storage,
            c.publicBlob().?,
            message,
            agent.Flags.none,
        );
        const answer = try c.exchange(request);
        const signature = try agent.parseSignResponse(answer);
        if (signature.len > out.len) return error.NoSpaceLeft;
        @memcpy(out[0..signature.len], signature);
        return out[0..signature.len];
    }

    fn algorithmName(c: *const AgentClient) []const u8 {
        return c.key_blob_storage[4..][0..c.algorithm_len];
    }

    fn exchange(c: *AgentClient, request: []const u8) Error![]const u8 {
        const stream = c.stream orelse return error.AgentNotConnected;
        _ = try c.deadline.remainingMs(c.io);
        try writeExact(stream.socket.handle, request, c.deadline, c.io);
        var header: [4]u8 = undefined;
        try readExact(stream.socket.handle, &header, c.deadline, c.io);
        const declared = std.mem.readInt(u32, &header, .big);
        if (declared == 0) return error.EmptyAgentAnswer;
        if (declared > max_answer_bytes) return error.AgentAnswerTooLong;
        const body = c.answer_storage[0..declared];
        try readExact(stream.socket.handle, body, c.deadline, c.io);
        return body;
    }

    fn wait(fd: std.posix.fd_t, events: i16, deadline: Deadline, io: std.Io) Error!void {
        const ms = try deadline.remainingMs(io);
        var descriptors = [_]std.posix.pollfd{.{
            .fd = fd,
            .events = events,
            .revents = 0,
        }};
        const ready = std.posix.poll(&descriptors, ms) catch return error.SocketIo;
        if (ready == 0) return error.DeadlineExceeded;
        if (descriptors[0].revents & events == 0) return error.SocketIo;
    }

    fn writeExact(fd: std.posix.fd_t, bytes: []const u8, deadline: Deadline, io: std.Io) Error!void {
        var at: usize = 0;
        while (at < bytes.len) {
            try wait(fd, @intCast(std.posix.POLL.OUT), deadline, io);
            const count = writeRaw(fd, bytes[at..]) catch return error.SocketIo;
            if (count == 0) return error.SocketClosed;
            at += count;
        }
    }

    fn readExact(fd: std.posix.fd_t, bytes: []u8, deadline: Deadline, io: std.Io) Error!void {
        var at: usize = 0;
        while (at < bytes.len) {
            try wait(fd, @intCast(std.posix.POLL.IN), deadline, io);
            const count = std.posix.read(fd, bytes[at..]) catch return error.SocketIo;
            if (count == 0) return error.SocketClosed;
            at += count;
        }
    }
};

fn writeRaw(fd: std.posix.fd_t, bytes: []const u8) Error!usize {
    if (comptime builtin.os.tag == .linux) {
        const rc = std.os.linux.write(fd, bytes.ptr, bytes.len);
        if (std.os.linux.E.init(rc) != .SUCCESS) return error.SocketIo;
        return @intCast(rc);
    }
    const rc = std.posix.system.write(fd, bytes.ptr, bytes.len);
    if (rc < 0) return error.SocketIo;
    return @intCast(rc);
}

const testing = std.testing;

test "one deadline refuses an exchange after its timestamp has passed" {
    const deadline = Deadline.fromNow(testing.io, 0);
    try testing.expectError(
        error.DeadlineExceeded,
        deadline.remainingMs(testing.io),
    );
    const later = Deadline.fromNow(testing.io, 60_000);
    try testing.expect((try later.remainingMs(testing.io)) > 0);
}

fn signForSigner(ctx: ?*anyopaque, message: []const u8, out: []u8) signer_seam.Error![]u8 {
    const c: *AgentClient = @ptrCast(@alignCast(ctx.?));
    return c.sign(message, out) catch |err| switch (err) {
        error.AgentRefused => error.SignerRefused,
        error.NoSpaceLeft => error.NoSpaceLeft,
        else => error.SignerUnavailable,
    };
}
