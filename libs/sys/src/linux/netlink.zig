//! Netlink wire format and the Linux socket path XSH's `linux.netlink_*`
//! calls use. The 16-byte header, attribute padding and acknowledgment layout
//! are the kernel ABI; zoptia/zoptia0netlink was consulted as a wire and test
//! reference only, and none of its code is imported here.
//!
//! Unlike that reference, every datagram is bounded and a truncated message,
//! attribute or acknowledgment is an error rather than a shorter success.

const std = @import("std");
const builtin = @import("builtin");
pub const constants = @import("net_constants.zig");

pub const header_len = 16;
pub const max_datagram = 1024 * 1024;
pub const default_timeout_ms: u32 = 1000;
const max_messages_per_datagram = 256;
const max_ack_datagrams: usize = 64;

pub const Header = struct {
    len: usize,
    kind: u16,
    flags: u16,
    seq: u32,
    port: u32,
};

pub const Message = struct {
    header: Header,
    /// Owned by the caller. `freeMessages` releases it.
    payload: []const u8,
};

pub const Attribute = struct {
    kind: u16,
    /// Borrowed from the bytes passed to `decodeAttributes`.
    data: []const u8,
};

pub const Acknowledgment = struct {
    errno: u16,
    request_type: u16,
    seq: u32,
    port: u32,
};

/// The condition that ends a collection successfully. Exhausting the datagram
/// budget before it is met is `error.Incomplete`, never a successful result.
pub const Completion = enum {
    /// One reply datagram is enough. No terminal message is required.
    single,
    /// A successful NLMSG_ERROR acknowledgment or NLMSG_DONE must be observed.
    acknowledgment,
    /// NLMSG_DONE must be observed after the reply messages of a dump.
    multipart,
};

pub const Error = error{
    TruncatedHeader,
    TruncatedPayload,
    TruncatedAttribute,
    InvalidLength,
    MalformedAcknowledgment,
    SequenceMismatch,
    PortMismatch,
    RequestTypeMismatch,
    TooManyMessages,
    Incomplete,
};

pub const EncodeError = error{ TruncatedHeader, InvalidLength };
pub const AttributeEncodeError = error{ TruncatedAttribute, InvalidLength };

pub const SocketError = error{
    UnsupportedPlatform,
    OutOfRange,
    SystemResources,
    PermissionDenied,
    WouldBlock,
    Interrupted,
    NetworkSubsystemFailed,
};

pub const RequestError = SocketError || Error || std.mem.Allocator.Error;

pub fn decodeHeader(bytes: []const u8) Error!Header {
    if (bytes.len < header_len) return error.TruncatedHeader;
    const len = std.mem.readInt(u32, bytes[0..4], .little);
    if (len < header_len or len > bytes.len) return error.InvalidLength;
    return .{
        .len = @intCast(len),
        .kind = std.mem.readInt(u16, bytes[4..6], .little),
        .flags = std.mem.readInt(u16, bytes[6..8], .little),
        .seq = std.mem.readInt(u32, bytes[8..12], .little),
        .port = std.mem.readInt(u32, bytes[12..16], .little),
    };
}

pub fn encodeHeader(buf: []u8, kind: u16, flags: u16, seq: u32, port: u32, payload_len: usize) EncodeError!void {
    if (buf.len < header_len) return error.TruncatedHeader;
    const total = std.math.add(usize, header_len, payload_len) catch return error.InvalidLength;
    if (total > std.math.maxInt(u32)) return error.InvalidLength;
    std.mem.writeInt(u32, buf[0..4], @intCast(total), .little);
    std.mem.writeInt(u16, buf[4..6], kind, .little);
    std.mem.writeInt(u16, buf[6..8], flags, .little);
    std.mem.writeInt(u32, buf[8..12], seq, .little);
    std.mem.writeInt(u32, buf[12..16], port, .little);
}

fn deinitMessageList(alloc: std.mem.Allocator, messages: *std.ArrayList(Message)) void {
    for (messages.items) |message| {
        if (message.payload.len != 0) alloc.free(message.payload);
    }
    messages.deinit(alloc);
}

/// Release the owned payloads and the slice returned by `decodeMessages`,
/// `collect` or `Socket.request`.
pub fn freeMessages(alloc: std.mem.Allocator, messages: []Message) void {
    if (messages.len == 0) return;
    for (messages) |message| {
        if (message.payload.len != 0) alloc.free(message.payload);
    }
    alloc.free(messages);
}

/// Walk all messages in one datagram. Each message owns a copy of its payload;
/// release the result with `freeMessages`. A message shorter than its own
/// header length, truncated padding, or trailing bytes that cannot form a
/// header fails the datagram.
pub fn decodeMessages(alloc: std.mem.Allocator, datagram: []const u8, max_messages: usize) (Error || std.mem.Allocator.Error)![]Message {
    var messages: std.ArrayList(Message) = .empty;
    errdefer deinitMessageList(alloc, &messages);
    var offset: usize = 0;
    while (offset < datagram.len) {
        if (datagram.len - offset < header_len) return error.TruncatedHeader;
        const header = try decodeHeader(datagram[offset..]);
        const bytes = datagram[offset + header_len .. offset + header.len];
        const payload: []const u8 = if (bytes.len == 0) &.{} else try alloc.dupe(u8, bytes);
        messages.append(alloc, .{ .header = header, .payload = payload }) catch |err| {
            if (payload.len != 0) alloc.free(payload);
            return err;
        };
        if (messages.items.len >= max_messages) return error.TooManyMessages;
        const aligned = std.mem.alignForward(usize, header.len, 4);
        if (aligned > datagram.len - offset) {
            if (header.len != datagram.len - offset) return error.TruncatedPayload;
            offset = datagram.len;
        } else {
            offset += aligned;
        }
    }
    if (messages.items.len == 0) {
        messages.deinit(alloc);
        return &.{};
    }
    return messages.toOwnedSlice(alloc);
}

/// Netlink attributes are 16-bit length, 16-bit type, then 4-byte aligned data.
/// The caller frees the returned slice with `alloc.free`; each `data` field
/// borrows `bytes` and stays valid only while that input is alive.
pub fn decodeAttributes(alloc: std.mem.Allocator, bytes: []const u8, max_attributes: usize) (Error || std.mem.Allocator.Error)![]Attribute {
    var attributes: std.ArrayList(Attribute) = .empty;
    errdefer attributes.deinit(alloc);
    var offset: usize = 0;
    while (offset < bytes.len) {
        if (bytes.len - offset < 4) return error.TruncatedAttribute;
        const len = std.mem.readInt(u16, bytes[offset..][0..2], .little);
        if (len < 4) return error.InvalidLength;
        if (len > bytes.len - offset) return error.TruncatedAttribute;
        try attributes.append(alloc, .{
            .kind = std.mem.readInt(u16, bytes[offset + 2 ..][0..2], .little),
            .data = bytes[offset + 4 .. offset + len],
        });
        if (attributes.items.len >= max_attributes) return error.TooManyMessages;
        const aligned = std.mem.alignForward(usize, len, 4);
        if (aligned > bytes.len - offset) {
            if (len == bytes.len - offset) break;
            return error.TruncatedAttribute;
        }
        offset += aligned;
    }
    return attributes.toOwnedSlice(alloc);
}

pub fn encodeAttribute(buf: []u8, kind: u16, data: []const u8) AttributeEncodeError!usize {
    const len = std.math.add(usize, 4, data.len) catch return error.InvalidLength;
    const aligned = std.mem.alignForward(usize, len, 4);
    if (buf.len < aligned) return error.TruncatedAttribute;
    if (aligned > std.math.maxInt(u16)) return error.InvalidLength;
    @memset(buf[0..aligned], 0);
    std.mem.writeInt(u16, buf[0..2], @intCast(len), .little);
    std.mem.writeInt(u16, buf[2..4], kind, .little);
    @memcpy(buf[4 .. 4 + data.len], data);
    return aligned;
}

/// Parse the body of an NLMSG_ERROR: a 32-bit errno followed by the header of
/// the rejected request. Zero errno is success; a positive errno is the
/// kernel's negative return value made positive.
pub fn decodeAckPayload(bytes: []const u8, expected_seq: u32, expected_port: u32, expected_type: u16) Error!Acknowledgment {
    if (bytes.len < 4) return error.TruncatedPayload;
    const raw = std.mem.readInt(i32, bytes[0..4], .little);
    if (raw < -std.math.maxInt(u16) or raw > std.math.maxInt(u16)) return error.MalformedAcknowledgment;
    const embedded = try decodeHeader(bytes[4..]);
    if (embedded.kind != expected_type) return error.RequestTypeMismatch;
    if (embedded.seq != expected_seq) return error.SequenceMismatch;
    if (embedded.port != expected_port) return error.PortMismatch;
    return .{
        .errno = if (raw < 0) @intCast(-raw) else @intCast(raw),
        .request_type = embedded.kind,
        .seq = embedded.seq,
        .port = embedded.port,
    };
}

/// Parse an NLMSG_ERROR datagram. The embedded request header must match the
/// sequence, port and type the caller assigned.
pub fn decodeAcknowledgment(bytes: []const u8, expected_seq: u32, expected_port: u32, expected_type: u16) Error!Acknowledgment {
    const header = try decodeHeader(bytes);
    if (header.kind != constants.value("NLMSG_ERROR").?) return error.MalformedAcknowledgment;
    if (header.len < header_len + 4) return error.TruncatedPayload;
    return decodeAckPayload(bytes[header_len..header.len], expected_seq, expected_port, expected_type);
}

pub fn buildAcknowledgment(alloc: std.mem.Allocator, errno: u16, request_type: u16, seq: u32, port: u32) ![]u8 {
    var datagram = try alloc.alloc(u8, 2 * header_len + 4);
    std.mem.writeInt(u32, datagram[0..4], @intCast(datagram.len), .little);
    std.mem.writeInt(u16, datagram[4..6], @intCast(constants.value("NLMSG_ERROR").?), .little);
    std.mem.writeInt(u16, datagram[6..8], @intCast(constants.value("NLM_F_CAPPED") orelse 0x100), .little);
    std.mem.writeInt(u32, datagram[8..12], seq, .little);
    std.mem.writeInt(u32, datagram[12..16], port, .little);
    std.mem.writeInt(i32, datagram[16..20], -@as(i32, errno), .little);
    try encodeHeader(datagram[20..], request_type, 0, seq, port, 0);
    return datagram;
}

fn errnoError(rc: anytype) SocketError {
    return switch (std.posix.errno(rc)) {
        .INTR => error.Interrupted,
        .AGAIN => error.WouldBlock,
        .ACCES, .PERM => error.PermissionDenied,
        .NOMEM, .NOBUFS => error.SystemResources,
        else => error.NetworkSubsystemFailed,
    };
}

fn ackError(raw: i64) RequestError {
    if (raw < 0 or raw > std.math.maxInt(u16)) return error.NetworkSubsystemFailed;
    return switch (@as(u16, @intCast(raw))) {
        1, 13 => error.PermissionDenied,
        4 => error.Interrupted,
        11 => error.WouldBlock,
        12, 105 => error.SystemResources,
        else => error.NetworkSubsystemFailed,
    };
}

fn monotonicNs() RequestError!u64 {
    var ts: std.posix.timespec = undefined;
    const rc = std.posix.system.clock_gettime(std.posix.CLOCK.MONOTONIC, &ts);
    if (std.posix.errno(rc) != .SUCCESS) return error.SystemResources;
    const sec: u64 = @intCast(ts.sec);
    const base = std.math.mul(u64, sec, std.time.ns_per_s) catch return error.OutOfRange;
    return std.math.add(u64, base, @intCast(ts.nsec)) catch return error.OutOfRange;
}

fn waitReadable(fd: std.posix.socket_t, deadline_ns: ?u64) RequestError!bool {
    var poll_fd = [_]std.posix.pollfd{.{ .fd = fd, .events = std.posix.POLL.IN, .revents = 0 }};
    var timeout: i32 = -1;
    if (deadline_ns) |deadline| {
        const now = try monotonicNs();
        if (now >= deadline) return false;
        const remaining = deadline - now;
        const millis = std.math.divCeil(u64, remaining, std.time.ns_per_ms) catch return error.OutOfRange;
        if (millis > std.math.maxInt(i32)) return error.OutOfRange;
        timeout = @intCast(millis);
    }
    const ready = std.posix.poll(&poll_fd, timeout) catch |err| switch (err) {
        error.SystemResources => return error.SystemResources,
        else => return error.NetworkSubsystemFailed,
    };
    return ready != 0;
}

fn datagramTruncated(received: usize, capacity: usize) bool {
    if (builtin.os.tag == .linux) return received > capacity;
    return received >= capacity;
}

/// Collect bounded reply datagrams from `fd` until NLMSG_DONE, a successful
/// acknowledgment or `max_datagrams` datagrams. Each message owns a payload
/// copy; release the result with `freeMessages`. `timeout_ms` bounds the whole
/// collection, including blocking receives. The result is all-or-nothing: an
/// error discards replies already collected, with no partial list returned.
/// `completion` names the condition that must be observed before the budget is
/// exhausted; otherwise `error.Incomplete` is returned.
pub fn collect(
    fd: std.posix.socket_t,
    alloc: std.mem.Allocator,
    kind: u16,
    seq: u32,
    port: u32,
    max_datagrams: usize,
    completion: Completion,
    timeout_ms: ?u32,
    buffer: []u8,
) RequestError![]Message {
    if (buffer.len < header_len) return error.OutOfRange;
    var deadline_ns: ?u64 = null;
    if (timeout_ms) |millis| {
        const span = std.math.mul(u64, millis, std.time.ns_per_ms) catch return error.OutOfRange;
        deadline_ns = std.math.add(u64, try monotonicNs(), span) catch return error.OutOfRange;
    }

    const Terminal = enum { ack, done };
    var replies: std.ArrayList(Message) = .empty;
    errdefer deinitMessageList(alloc, &replies);
    var datagrams: usize = 0;
    var terminal: ?Terminal = null;
    while (datagrams < max_datagrams and terminal == null) : (datagrams += 1) {
        if (!try waitReadable(fd, deadline_ns)) return error.WouldBlock;
        const flags: u32 = @intCast(std.posix.MSG.DONTWAIT | std.posix.MSG.TRUNC);
        const received = std.posix.system.recvfrom(fd, buffer.ptr, buffer.len, flags, null, null);
        if (std.posix.errno(received) != .SUCCESS) return errnoError(received);
        const size: usize = @intCast(received);
        if (size == 0) return error.NetworkSubsystemFailed;
        if (datagramTruncated(size, buffer.len)) return error.TruncatedPayload;

        const messages = try decodeMessages(alloc, buffer[0..size], max_messages_per_datagram);
        defer freeMessages(alloc, messages);
        for (messages, 0..) |message, index| {
            if (message.header.seq != seq) return error.SequenceMismatch;
            if (message.header.port != port) return error.PortMismatch;
            if (message.header.kind == constants.value("NLMSG_DONE").?) {
                if (message.payload.len >= 4) {
                    const raw = std.mem.readInt(i32, message.payload[0..4], .little);
                    const positive: i64 = if (raw < 0) -@as(i64, raw) else raw;
                    if (positive != 0) return ackError(positive);
                }
                terminal = .done;
                break;
            }
            if (message.header.kind == constants.value("NLMSG_ERROR").?) {
                const ack = try decodeAckPayload(message.payload, seq, port, kind);
                if (ack.errno != 0) return ackError(ack.errno);
                terminal = .ack;
                break;
            }
            try replies.append(alloc, message);
            messages[index].payload = &.{};
        }
    }
    switch (completion) {
        .single => {
            if (replies.items.len == 0 and terminal == null) return error.Incomplete;
        },
        .acknowledgment => {
            if (terminal == null) return error.Incomplete;
        },
        .multipart => {
            if (terminal != .done) return error.Incomplete;
        },
    }
    if (replies.items.len == 0) {
        replies.deinit(alloc);
        return &.{};
    }
    return replies.toOwnedSlice(alloc);
}

/// Linux-only socket operations. `open` and `portId` assign the port id used
/// by every request on the socket.
pub const Socket = struct {
    fd: std.posix.socket_t,

    pub fn open(protocol: u32, groups: u32) SocketError!Socket {
        if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
        const rc = std.posix.system.socket(@intCast(constants.value("AF_NETLINK").?), std.posix.SOCK.RAW | std.posix.SOCK.CLOEXEC, protocol);
        if (std.posix.errno(rc) != .SUCCESS) return errnoError(rc);
        const fd: std.posix.socket_t = @intCast(rc);
        errdefer _ = std.posix.system.close(fd);
        var address = std.posix.sockaddr.nl{ .pid = 0, .groups = groups };
        const bind_rc = std.posix.system.bind(fd, @ptrCast(&address), @sizeOf(@TypeOf(address)));
        if (std.posix.errno(bind_rc) != .SUCCESS) return errnoError(bind_rc);
        return .{ .fd = fd };
    }

    pub fn close(self: Socket) void {
        _ = std.posix.system.close(self.fd);
    }

    pub fn portId(self: Socket) SocketError!u32 {
        if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
        var address: std.posix.sockaddr.nl = undefined;
        var len: std.posix.socklen_t = @sizeOf(@TypeOf(address));
        const rc = std.posix.system.getsockname(self.fd, @ptrCast(&address), &len);
        if (std.posix.errno(rc) != .SUCCESS) return errnoError(rc);
        return address.pid;
    }

    /// Send one request and collect reply datagrams until `completion` is met.
    /// The returned messages own their payloads; release with `freeMessages`.
    pub fn request(
        self: Socket,
        alloc: std.mem.Allocator,
        kind: u16,
        flags: u16,
        payload: []const u8,
        seq: u32,
        port: u32,
        max_datagrams: usize,
        completion: Completion,
    ) RequestError![]Message {
        if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
        return self.requestWithTimeout(alloc, kind, flags, payload, seq, port, max_datagrams, completion, null);
    }

    /// As `request`, with a whole-exchange deadline in milliseconds.
    pub fn requestWithTimeout(
        self: Socket,
        alloc: std.mem.Allocator,
        kind: u16,
        flags: u16,
        payload: []const u8,
        seq: u32,
        port: u32,
        max_datagrams: usize,
        completion: Completion,
        timeout_ms: ?u32,
    ) RequestError![]Message {
        if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
        if (payload.len > max_datagram - header_len) return error.OutOfRange;
        var frame = try alloc.alloc(u8, header_len + payload.len);
        defer alloc.free(frame);
        try encodeHeader(frame, kind, flags, seq, port, payload.len);
        @memcpy(frame[header_len..], payload);
        const sent = std.posix.system.sendto(self.fd, frame.ptr, frame.len, 0, null, 0);
        if (std.posix.errno(sent) != .SUCCESS) return errnoError(sent);
        var buffer: [16 * 1024]u8 = undefined;
        return collect(self.fd, alloc, kind, seq, port, max_datagrams, completion, timeout_ms, &buffer);
    }
};

/// Issue one Linux route request with `NLM_F_ACK` and a whole-exchange
/// deadline. Reply messages are collected only to reach the kernel's successful
/// terminal message — an `NLMSG_ERROR` acknowledgment or `NLMSG_DONE` — and are
/// then discarded. Success is reported only after that terminal was observed;
/// exhausting the datagram budget first is `error.Incomplete`.
pub fn routeRequest(
    alloc: std.mem.Allocator,
    kind: u16,
    flags: u16,
    payload: []const u8,
    timeout_ms: u32,
) RequestError!Acknowledgment {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    if (timeout_ms == 0 or timeout_ms > 60_000) return error.OutOfRange;
    var socket = try Socket.open(@intCast(constants.value("NETLINK_ROUTE").?), 0);
    defer socket.close();
    const port = try socket.portId();
    const messages = try socket.requestWithTimeout(alloc, kind, flags | @as(u16, @intCast(constants.value("NLM_F_ACK").?)), payload, 1, port, max_ack_datagrams, .acknowledgment, timeout_ms);
    defer freeMessages(alloc, messages);
    return .{ .errno = 0, .request_type = kind, .seq = 1, .port = port };
}

/// Return the payload bytes of a generic-netlink reply: a four-byte family
/// header followed by attributes. Callers pass the message payload, not the
/// datagram.
pub fn decodeFamilyId(alloc: std.mem.Allocator, payload: []const u8, max_attributes: usize) (Error || std.mem.Allocator.Error)!?u16 {
    if (payload.len < 4) return error.TruncatedPayload;
    const attributes = try decodeAttributes(alloc, payload[4..], max_attributes);
    defer alloc.free(attributes);
    for (attributes) |attribute| {
        if (attribute.kind == constants.value("CTRL_ATTR_FAMILY_ID").? and attribute.data.len >= 2) {
            return std.mem.readInt(u16, attribute.data[0..2], .little);
        }
    }
    return null;
}

pub fn genericFamilyId(alloc: std.mem.Allocator, name: []const u8) RequestError!u16 {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    if (name.len == 0 or name.len > 255) return error.OutOfRange;
    var socket = try Socket.open(@intCast(constants.value("NETLINK_GENERIC").?), 0);
    defer socket.close();
    const port = try socket.portId();
    var frame: [4 + 256]u8 = undefined;
    @memset(frame[0..4], 0);
    std.mem.writeInt(u8, frame[0..1], @intCast(constants.value("CTRL_CMD_GETFAMILY").?), .little);
    var family_name: [256]u8 = undefined;
    @memcpy(family_name[0..name.len], name);
    family_name[name.len] = 0;
    const used = try encodeAttribute(frame[4..], @intCast(constants.value("CTRL_ATTR_FAMILY_NAME").?), family_name[0 .. name.len + 1]);
    const messages = try socket.requestWithTimeout(alloc, @intCast(constants.value("GENL_ID_CTRL").?), @intCast(constants.value("NLM_F_REQUEST").?), frame[0 .. 4 + used], 1, port, 1, .single, default_timeout_ms);
    defer freeMessages(alloc, messages);
    for (messages) |message| {
        if (try decodeFamilyId(alloc, message.payload, 16)) |id| return id;
    }
    return error.NetworkSubsystemFailed;
}
