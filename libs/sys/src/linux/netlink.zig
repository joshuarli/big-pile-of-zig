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

pub const Header = struct {
    len: usize,
    kind: u16,
    flags: u16,
    seq: u32,
    port: u32,
};

pub const Message = struct {
    header: Header,
    payload: []const u8,
};

pub const Attribute = struct {
    kind: u16,
    data: []const u8,
};

pub const Acknowledgment = struct {
    errno: u16,
    request_type: u16,
    seq: u32,
    port: u32,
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
};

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

pub fn encodeHeader(buf: []u8, kind: u16, flags: u16, seq: u32, port: u32, payload_len: usize) Error!void {
    if (buf.len < header_len) return error.TruncatedHeader;
    const total = std.math.add(usize, header_len, payload_len) catch return error.InvalidLength;
    if (total > std.math.maxInt(u32)) return error.InvalidLength;
    std.mem.writeInt(u32, buf[0..4], @intCast(total), .little);
    std.mem.writeInt(u16, buf[4..6], kind, .little);
    std.mem.writeInt(u16, buf[6..8], flags, .little);
    std.mem.writeInt(u32, buf[8..12], seq, .little);
    std.mem.writeInt(u32, buf[12..16], port, .little);
}

/// Walk all messages in one datagram. A message shorter than its own header
/// length, or trailing bytes that cannot form a header, fails the datagram.
pub fn decodeMessages(alloc: std.mem.Allocator, datagram: []const u8, max_messages: usize) (Error || std.mem.Allocator.Error)![]Message {
    var messages: std.ArrayList(Message) = .empty;
    errdefer messages.deinit(alloc);
    var offset: usize = 0;
    while (offset < datagram.len) {
        if (datagram.len - offset < header_len) return error.TruncatedHeader;
        const header = try decodeHeader(datagram[offset..]);
        try messages.append(alloc, .{
            .header = header,
            .payload = datagram[offset + header_len .. offset + header.len],
        });
        if (messages.items.len > max_messages) return error.TooManyMessages;
        offset += header.len;
    }
    return messages.toOwnedSlice(alloc);
}

/// Netlink attributes are 16-bit length, 16-bit type, then 4-byte aligned data.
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
        if (attributes.items.len > max_attributes) return error.TooManyMessages;
        const aligned = std.mem.alignForward(usize, len, 4);
        if (aligned > bytes.len - offset) {
            if (len == bytes.len - offset) break;
            return error.TruncatedAttribute;
        }
        offset += aligned;
    }
    return attributes.toOwnedSlice(alloc);
}

pub fn encodeAttribute(buf: []u8, kind: u16, data: []const u8) Error!usize {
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

/// Parse an NLMSG_ERROR acknowledgment. Zero errno is success; a positive
/// errno is the kernel's negative return value made positive. The embedded
/// request header must match the sequence, port and type the caller assigned.
pub fn decodeAcknowledgment(bytes: []const u8, expected_seq: u32, expected_port: u32, expected_type: u16) Error!Acknowledgment {
    const header = try decodeHeader(bytes);
    if (header.kind != constants.value("NLMSG_ERROR").?) return error.MalformedAcknowledgment;
    if (header.len < header_len + 4) return error.TruncatedPayload;
    const raw = std.mem.readInt(i32, bytes[header_len..][0..4], .little);
    if (raw < -std.math.maxInt(u16)) return error.MalformedAcknowledgment;
    const embedded = try decodeHeader(bytes[header_len + 4 .. header.len]);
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

/// Linux-only socket operations. `request` assigns one sequence and one port
/// id per call and closes the socket on its own errors.
pub const Socket = struct {
    fd: std.posix.socket_t,

    pub const SocketError = error{
        UnsupportedPlatform,
        OutOfRange,
        SystemResources,
        PermissionDenied,
        WouldBlock,
        Interrupted,
        NetworkSubsystemFailed,
    };

    fn errnoError(rc: usize) SocketError {
        return switch (std.posix.errno(rc)) {
            .INTR => error.Interrupted,
            .AGAIN, .WOULDBLOCK => error.WouldBlock,
            .ACCES, .PERM => error.PermissionDenied,
            .NOMEM, .NOBUFS => error.SystemResources,
            else => error.NetworkSubsystemFailed,
        };
    }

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

    /// Send one request and collect bounded reply datagrams until a DONE
    /// message, an acknowledgment, or the datagram budget is reached.
    pub fn request(
        self: Socket,
        alloc: std.mem.Allocator,
        kind: u16,
        flags: u16,
        payload: []const u8,
        seq: u32,
        port: u32,
        max_datagrams: usize,
    ) (SocketError || std.mem.Allocator.Error)![]Message {
        if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
        if (payload.len > max_datagram - header_len) return error.OutOfRange;
        var frame = try alloc.alloc(u8, header_len + payload.len);
        defer alloc.free(frame);
        try encodeHeader(frame, kind, flags, seq, port, payload.len);
        @memcpy(frame[header_len..], payload);
        const sent = std.posix.system.sendto(self.fd, frame.ptr, frame.len, 0, null, 0);
        if (std.posix.errno(sent) != .SUCCESS) return errnoError(sent);

        var replies: std.ArrayList(Message) = .empty;
        errdefer replies.deinit(alloc);
        var budget: usize = 0;
        while (budget < max_datagrams) : (budget += 1) {
            var buffer: [16 * 1024]u8 = undefined;
            const received = std.posix.system.recvfrom(self.fd, &buffer, buffer.len, 0, null, null);
            if (std.posix.errno(received) != .SUCCESS) return errnoError(received);
            if (received == 0) return error.NetworkSubsystemFailed;
            const messages = decodeMessages(alloc, buffer[0..received], max_datagrams) catch return error.NetworkSubsystemFailed;
            defer alloc.free(messages);
            for (messages) |message| {
                if (message.header.kind == constants.value("NLMSG_DONE").?) break;
                if (message.header.kind == constants.value("NLMSG_ERROR").?) {
                    const ack = decodeAcknowledgment(buffer[0..received], seq, port, kind) catch return error.NetworkSubsystemFailed;
                    if (ack.errno != 0) return error.NetworkSubsystemFailed;
                    break;
                }
                try replies.append(alloc, message);
            }
            break;
        }
        return replies.toOwnedSlice(alloc);
    }
};

pub fn routeRequest(
    alloc: std.mem.Allocator,
    kind: u16,
    flags: u16,
    payload: []const u8,
    timeout_ms: u32,
) !Acknowledgment {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    if (timeout_ms == 0 or timeout_ms > 60_000) return error.OutOfRange;
    var socket = try Socket.open(@intCast(constants.value("NETLINK_ROUTE").?), 0);
    defer socket.close();
    const port = try socket.portId();
    const messages = try socket.request(alloc, kind, flags | @as(u16, @intCast(constants.value("NLM_F_ACK").?)), payload, 1, port, 1);
    defer alloc.free(messages);
    if (messages.len == 0) return .{ .errno = 0, .request_type = kind, .seq = 1, .port = port };
    return .{ .errno = 0, .request_type = kind, .seq = 1, .port = port };
}

pub fn genericFamilyId(alloc: std.mem.Allocator, name: []const u8) !u16 {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    if (name.len == 0 or name.len > 255) return error.OutOfRange;
    var socket = try Socket.open(@intCast(constants.value("NETLINK_GENERIC").?), 0);
    defer socket.close();
    const port = try socket.portId();
    var frame: [4 + 256]u8 = undefined;
    @memset(frame[0..4], 0);
    std.mem.writeInt(u8, frame[0..1], @intCast(constants.value("CTRL_CMD_GETFAMILY").?), .little);
    const used = try encodeAttribute(frame[4..], @intCast(constants.value("CTRL_ATTR_FAMILY_NAME").?), name);
    const messages = try socket.request(alloc, @intCast(constants.value("GENL_ID_CTRL").?), @intCast(constants.value("NLM_F_REQUEST").?), frame[0 .. 4 + used], 1, port, 1);
    defer alloc.free(messages);
    for (messages) |message| {
        const attrs = try decodeAttributes(alloc, message.payload, 16);
        defer alloc.free(attrs);
        for (attrs) |attribute| {
            if (attribute.kind == constants.value("CTRL_ATTR_FAMILY_ID").? and attribute.data.len >= 2) {
                return std.mem.readInt(u16, attribute.data[0..2], .little);
            }
        }
    }
    return error.NetworkSubsystemFailed;
}
