//! Interface requests and netlink exchanges that own their socket.
const std = @import("std");
const linux = std.os.linux;
const LinuxSocket = @import("host_net.zig").LinuxSocket;
const constants = @import("sys").linux.netlink.constants;
const E = std.posix.E;

const interface_name_len = 16;
const interface_request_len = @sizeOf(linux.ifreq);
/// Ethtool command structures are at most a few pages: string tables and statistics.
const max_payload = 64 * 1024;

/// The bytes that the kernel reads and writes for `request`, from a closed list of fixed
/// structures; null for any other request.
fn requestLen(request: i64) ?usize {
    const interface_requests = [_][]const u8{
        "SIOCGIFNAME",    "SIOCGIFFLAGS",   "SIOCSIFFLAGS",   "SIOCGIFADDR",    "SIOCSIFADDR",
        "SIOCGIFDSTADDR", "SIOCSIFDSTADDR", "SIOCGIFBRDADDR", "SIOCSIFBRDADDR", "SIOCGIFNETMASK",
        "SIOCSIFNETMASK", "SIOCGIFMETRIC",  "SIOCSIFMETRIC",  "SIOCGIFMTU",     "SIOCSIFMTU",
        "SIOCSIFNAME",    "SIOCGIFHWADDR",  "SIOCSIFHWADDR",  "SIOCGIFTXQLEN",  "SIOCSIFTXQLEN",
        "SIOCGIFINDEX",   "SIOCGIFMAP",     "SIOCGMIIPHY",    "SIOCGMIIREG",
    };
    for (interface_requests) |name| if (constants.value(name) == request) return interface_request_len;
    for ([_][]const u8{ "SIOCGARP", "SIOCSARP", "SIOCDARP" }) |name| if (constants.value(name) == request) return 68;
    if (constants.value("SIOCGIWNAME") == request) return 32;
    for ([_][]const u8{ "SIOCINQ", "SIOCOUTQ" }) |name| if (constants.value(name) == request) return 4;
    return null;
}

pub const Answer = union(enum) { bytes: []const u8, invalid: []const u8, errno: E };

/// Runs one of the listed requests on a private copy of `input` and returns its first `wanted` bytes.
pub fn ioctl(arena: std.mem.Allocator, fd: i32, request: i64, input: []const u8, wanted: i64) error{OutOfMemory}!Answer {
    const out_len = std.math.cast(usize, wanted) orelse return .{ .invalid = "out_len must be non-negative" };
    if (constants.value("SIOCETHTOOL") == request) {
        if (input.len <= interface_name_len or input.len - interface_name_len > max_payload)
            return .{ .invalid = std.fmt.comptimePrint("input is a {d}-byte interface name followed by 1 to {d} payload bytes", .{ interface_name_len, max_payload }) };
        const payload = try arena.alignedAlloc(u8, .of(u64), input.len - interface_name_len);
        if (out_len > payload.len) return .{ .invalid = "out_len must not exceed the payload" };
        @memcpy(payload, input[interface_name_len..]);
        var named: [interface_request_len]u8 align(@alignOf(u64)) = @splat(0);
        @memcpy(named[0..interface_name_len], input[0..interface_name_len]);
        named[interface_name_len..][0..@sizeOf(usize)].* = @bitCast(@intFromPtr(payload.ptr));
        const code = linux.errno(linux.ioctl(fd, @intCast(request), @intFromPtr(&named)));
        return if (code == .SUCCESS) .{ .bytes = payload[0..out_len] } else .{ .errno = code };
    }
    const size = requestLen(request) orelse
        return .{ .invalid = try std.fmt.allocPrint(arena, "ioctl request 0x{x} is not in the guarded catalogue", .{@as(u64, @bitCast(request))}) };
    if (input.len > size or out_len > size)
        return .{ .invalid = try std.fmt.allocPrint(arena, "this request's structure is {d} bytes; input and out_len must not exceed it", .{size}) };
    const buffer = try arena.alignedAlloc(u8, .of(u64), size);
    @memset(buffer, 0);
    @memcpy(buffer[0..input.len], input);
    const code = linux.errno(linux.ioctl(fd, @intCast(request), @intFromPtr(buffer.ptr)));
    return if (code == .SUCCESS) .{ .bytes = buffer[0..out_len] } else .{ .errno = code };
}

fn constant(comptime T: type, comptime name: []const u8) T {
    return comptime value: {
        @setEvalBranchQuota(200_000);
        break :value @intCast(constants.value(name).?);
    };
}

/// The id of the generic netlink family `name`.
pub fn familyId(arena: std.mem.Allocator, io: std.Io, name: []const u8) error{OutOfMemory}!union(enum) { id: u16, errno: E } {
    const opened = LinuxSocket.openNetlink(constant(u32, "NETLINK_GENERIC"), 0);
    if (linux.errno(opened) != .SUCCESS) return .{ .errno = linux.errno(opened) };
    const fd: i32 = @intCast(opened);
    defer _ = linux.close(fd);
    const attribute_len = 4 + name.len + 1;
    const payload = try arena.alignedAlloc(u8, .of(u32), 4 + std.mem.alignForward(usize, attribute_len, 4));
    @memset(payload, 0);
    payload[0] = constant(u8, "CTRL_CMD_GETFAMILY");
    payload[1] = 1;
    std.mem.writeInt(u16, payload[4..6], @intCast(attribute_len), .native);
    std.mem.writeInt(u16, payload[6..8], constant(u16, "CTRL_ATTR_FAMILY_NAME"), .native);
    @memcpy(payload[8..][0..name.len], name);
    const replies = switch (try LinuxSocket.exchange(arena, io, fd, constant(u16, "GENL_ID_CTRL"), constant(u16, "NLM_F_REQUEST"), payload, 0, 5000)) {
        .errno => |code| return .{ .errno = code },
        .messages => |messages| messages,
    };
    for (replies) |reply| {
        var rest = if (reply.payload.len > 4) reply.payload[4..] else "";
        while (rest.len >= 4) {
            const length = std.mem.readInt(u16, rest[0..2], .native);
            const kind = std.mem.readInt(u16, rest[2..4], .native) & 0x3fff;
            if (length < 4 or length > rest.len) break;
            if (kind == constant(u16, "CTRL_ATTR_FAMILY_ID") and length >= 6) return .{ .id = std.mem.readInt(u16, rest[4..6], .native) };
            rest = rest[@min(std.mem.alignForward(usize, length, 4), rest.len)..];
        }
    }
    return .{ .errno = .NOENT };
}

pub const RouteRequest = struct {
    kind: u16,
    flags: u16,
    payload: []const u8,

    pub const max_len = 16 * 1024;
    const header_len = 16;
    const max_reply = header_len + 4 + max_len;
    const added = constant(u16, "NLM_F_REQUEST") | constant(u16, "NLM_F_ACK");
    const allowed = added | constant(u16, "NLM_F_REPLACE") | constant(u16, "NLM_F_EXCL") | constant(u16, "NLM_F_CREATE") | constant(u16, "NLM_F_APPEND");
    var next_sequence: std.atomic.Value(u32) = .init(1);

    /// Why this call does not send the request, or null.
    pub fn refusal(self: RouteRequest, arena: std.mem.Allocator) error{OutOfMemory}!?[]const u8 {
        if (self.kind < 16) {
            const reason = try std.fmt.allocPrint(arena, "message_type {d} is a netlink control message, not a route-netlink request", .{self.kind});
            return reason;
        }
        if (self.flags & ~allowed != 0) {
            const reason = try std.fmt.allocPrint(arena, "flags 0x{x} may only add NLM_F_REPLACE, NLM_F_EXCL, NLM_F_CREATE, or NLM_F_APPEND", .{self.flags});
            return reason;
        }
        const dump = constant(u16, "NLM_F_REPLACE") | constant(u16, "NLM_F_EXCL");
        if (self.flags & dump == dump) return "NLM_F_REPLACE with NLM_F_EXCL selects a dump, whose multipart reply this call rejects; use linux.network_dump";
        if (header_len + self.payload.len > max_len) return std.fmt.comptimePrint("a route-netlink request is limited to {d} bytes", .{max_len});
        return null;
    }

    pub const Outcome = union(enum) {
        acknowledged: struct { errno: u32, sequence: u32, port: u32 },
        errno: E,
        /// The kernel's reply is not one acknowledgement of this request.
        refused: struct { kind: []const u8, message: []const u8 },

        fn malformed(message: []const u8) Outcome {
            return .{ .refused = .{ .kind = "linux-netlink-malformed-reply", .message = message } };
        }

        fn multipart(message: []const u8) Outcome {
            return .{ .refused = .{ .kind = "linux-netlink-multipart-reply", .message = message } };
        }

        const wrong_sequence: Outcome = .{ .refused = .{ .kind = "linux-netlink-wrong-sequence", .message = "netlink reply does not carry this request's sequence number" } };
        const wrong_port: Outcome = .{ .refused = .{ .kind = "linux-netlink-wrong-port", .message = "netlink reply does not carry this socket's port id" } };
        const oversized: Outcome = .{ .refused = .{ .kind = "linux-netlink-oversized-reply", .message = "netlink reply exceeds the acknowledgement size limit" } };
    };

    /// Sends the request on a socket of its own and waits for the kernel's acknowledgement.
    pub fn send(self: RouteRequest, arena: std.mem.Allocator, io: std.Io, timeout_ms: u32) error{OutOfMemory}!Outcome {
        const started = std.Io.Clock.Timestamp.now(io, .awake);
        const opened = LinuxSocket.openNetlink(constant(u32, "NETLINK_ROUTE"), 0);
        if (linux.errno(opened) != .SUCCESS) return .{ .errno = linux.errno(opened) };
        const fd: i32 = @intCast(opened);
        defer _ = linux.close(fd);
        var local: linux.sockaddr.nl = undefined;
        var local_len: linux.socklen_t = @sizeOf(linux.sockaddr.nl);
        const named = linux.errno(linux.getsockname(fd, @ptrCast(&local), &local_len));
        if (named != .SUCCESS) return .{ .errno = named };
        const sequence = @max(1, next_sequence.fetchAdd(1, .monotonic));
        const frame = try arena.alloc(u8, header_len + self.payload.len);
        std.mem.writeInt(u32, frame[0..4], @intCast(frame.len), .native);
        std.mem.writeInt(u16, frame[4..6], self.kind, .native);
        std.mem.writeInt(u16, frame[6..8], self.flags | added, .native);
        std.mem.writeInt(u32, frame[8..12], sequence, .native);
        std.mem.writeInt(u32, frame[12..16], local.pid, .native);
        @memcpy(frame[header_len..], self.payload);
        const kernel: linux.sockaddr.nl = .{ .pid = 0, .groups = 0 };
        const sent = linux.sendto(fd, frame.ptr, frame.len, 0, @ptrCast(&kernel), @sizeOf(linux.sockaddr.nl));
        if (linux.errno(sent) != .SUCCESS) return .{ .errno = linux.errno(sent) };
        const reply = try arena.alloc(u8, max_reply);
        while (true) {
            const elapsed = started.durationTo(.now(io, .awake)).raw.toMilliseconds();
            if (elapsed >= timeout_ms) return .{ .errno = .TIMEDOUT };
            var waiting: std.posix.pollfd = .{ .fd = fd, .events = std.posix.POLL.IN, .revents = 0 };
            const ready = linux.poll(@ptrCast(&waiting), 1, @intCast(timeout_ms - elapsed));
            switch (linux.errno(ready)) {
                .SUCCESS => if (ready == 0) continue,
                .INTR => continue,
                else => |code| return .{ .errno = code },
            }
            var sender: linux.sockaddr.nl = undefined;
            var sender_len: linux.socklen_t = @sizeOf(linux.sockaddr.nl);
            const received = linux.recvfrom(fd, reply.ptr, reply.len, linux.MSG.TRUNC | linux.MSG.DONTWAIT, @ptrCast(&sender), &sender_len);
            switch (linux.errno(received)) {
                .SUCCESS => {},
                .INTR, .AGAIN => continue,
                else => |code| return .{ .errno = code },
            }
            if (received > reply.len) return .oversized;
            if (sender.pid != 0 or sender.groups != 0) return .malformed("netlink response sender is not the kernel");
            return self.acknowledgement(reply[0..received], sequence, local.pid);
        }
    }

    /// Decode one recorded fake-kernel reply through the same bounded strict
    /// acknowledgement parser as the real route request. Never opens a socket.
    pub fn recordedAcknowledgement(self: RouteRequest, datagram: []const u8, sequence: u32, port: u32) Outcome {
        if (datagram.len > max_reply) return .oversized;
        return self.acknowledgement(datagram, sequence, port);
    }

    fn acknowledgement(self: RouteRequest, datagram: []const u8, sequence: u32, port: u32) Outcome {
        if (datagram.len < header_len) return .malformed("netlink reply header is truncated");
        const length = word(datagram, 0);
        if (length < header_len or length > datagram.len) return .malformed("netlink reply length is invalid");
        const kind = half(datagram, 4);
        const flags = half(datagram, 6);
        if (word(datagram, 8) != sequence) return .wrong_sequence;
        if (word(datagram, 12) != port) return .wrong_port;
        if (flags & constant(u16, "NLM_F_MULTI") != 0) return .multipart("netlink reply is flagged as multipart");
        if (kind == constant(u16, "NLMSG_DONE")) return .multipart("netlink reply is a multipart terminator");
        if (kind != constant(u16, "NLMSG_ERROR")) return .malformed("netlink reply is not an acknowledgement");
        const trailing = datagram[@min(std.mem.alignForward(usize, length, 4), datagram.len)..];
        if (std.mem.indexOfNone(u8, trailing, "\x00") != null) return if (trailing.len >= header_len)
            .multipart("netlink reply holds more than one message")
        else
            .malformed("netlink reply is followed by stray bytes");
        // NLM_F_ACK_TLVS, which shares its bit with NLM_F_EXCL.
        if (flags & 0x200 != 0) return .malformed("netlink reply carries extended acknowledgement that was not requested");
        const payload = datagram[header_len..length];
        if (payload.len < 20) return .malformed("netlink error acknowledgment is truncated");
        if (word(payload, 12) != sequence) return .wrong_sequence;
        if (word(payload, 16) != port) return .wrong_port;
        if (half(payload, 8) != self.kind) return .malformed("netlink acknowledgment names a different request type");
        const status: i32 = @bitCast(word(payload, 0));
        if (status > 0) return .malformed("netlink error code is positive");
        if (status == std.math.minInt(i32)) return .malformed("netlink error code is outside the supported range");
        return .{ .acknowledged = .{ .errno = @abs(status), .sequence = sequence, .port = port } };
    }

    fn word(bytes: []const u8, offset: usize) u32 {
        return std.mem.readInt(u32, bytes[offset..][0..4], .native);
    }

    fn half(bytes: []const u8, offset: usize) u16 {
        return std.mem.readInt(u16, bytes[offset..][0..2], .native);
    }
};

test "a route reply is one acknowledgement of its own request" {
    const request: RouteRequest = .{ .kind = 18, .flags = 0, .payload = "" };
    var reply: [36]u8 = @splat(0);
    std.mem.writeInt(u32, reply[0..4], reply.len, .native);
    std.mem.writeInt(u16, reply[4..6], 2, .native);
    std.mem.writeInt(u32, reply[8..12], 7, .native);
    std.mem.writeInt(u32, reply[12..16], 9, .native);
    std.mem.writeInt(i32, reply[16..20], -19, .native);
    std.mem.writeInt(u16, reply[24..26], 18, .native);
    std.mem.writeInt(u32, reply[28..32], 7, .native);
    std.mem.writeInt(u32, reply[32..36], 9, .native);
    try std.testing.expectEqual(19, request.acknowledgement(&reply, 7, 9).acknowledged.errno);
    try std.testing.expectEqualStrings("linux-netlink-wrong-sequence", request.acknowledgement(&reply, 8, 9).refused.kind);
    try std.testing.expectEqualStrings("linux-netlink-wrong-port", request.acknowledgement(&reply, 7, 8).refused.kind);
    try std.testing.expectEqualStrings("linux-netlink-malformed-reply", request.acknowledgement(reply[0..20], 7, 9).refused.kind);
    std.mem.writeInt(u16, reply[6..8], 2, .native);
    try std.testing.expectEqualStrings("linux-netlink-multipart-reply", request.acknowledgement(&reply, 7, 9).refused.kind);
}
