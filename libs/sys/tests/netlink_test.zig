//! Deterministic netlink receive-path regressions and the read-only live
//! probes. The live cases report an explicit not-run on hosts without Linux
//! netlink or without permission to use it.
const std = @import("std");
const builtin = @import("builtin");
const sys = @import("sys");
const netlink = sys.linux.netlink;
const testing = std.testing;

fn appendMessage(alloc: std.mem.Allocator, list: *std.ArrayList(u8), kind: u16, seq: u32, port: u32, payload: []const u8) !void {
    const total = netlink.header_len + payload.len;
    const aligned = std.mem.alignForward(usize, total, 4);
    const start = list.items.len;
    try list.resize(alloc, start + aligned);
    @memset(list.items[start..], 0);
    try netlink.encodeHeader(list.items[start .. start + netlink.header_len], kind, 0, seq, port, payload.len);
    @memcpy(list.items[start + netlink.header_len .. start + total], payload);
}

fn nlmsg(kind: []const u8) u16 {
    return @intCast(netlink.constants.value(kind).?);
}

const Pair = struct {
    fd: std.posix.socket_t,
    peer: std.posix.socket_t,
};

fn makePair() !Pair {
    var fds: [2]std.posix.socket_t = undefined;
    const rc = std.posix.system.socketpair(std.posix.AF.UNIX, std.posix.SOCK.DGRAM, 0, &fds);
    if (std.posix.errno(rc) != .SUCCESS) return error.SystemResources;
    return .{ .fd = fds[0], .peer = fds[1] };
}

fn closePair(pair: Pair) void {
    _ = std.posix.system.close(pair.fd);
    _ = std.posix.system.close(pair.peer);
}

fn sendDatagram(fd: std.posix.socket_t, bytes: []const u8) !void {
    const sent = std.posix.system.sendto(fd, bytes.ptr, bytes.len, 0, null, 0);
    if (std.posix.errno(sent) != .SUCCESS) return error.SystemResources;
}

fn monotonicNs() !u64 {
    var ts: std.posix.timespec = undefined;
    const rc = std.posix.system.clock_gettime(std.posix.CLOCK.MONOTONIC, &ts);
    if (std.posix.errno(rc) != .SUCCESS) return error.SystemResources;
    const sec: u64 = @intCast(ts.sec);
    const base = try std.math.mul(u64, sec, std.time.ns_per_s);
    return try std.math.add(u64, base, @intCast(ts.nsec));
}

test "aligned multi-message datagram decodes every message" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var datagram: std.ArrayList(u8) = .empty;
    defer datagram.deinit(alloc);
    try appendMessage(alloc, &datagram, 20, 1, 7, &.{0x11});
    try appendMessage(alloc, &datagram, 21, 1, 7, &.{0x22});

    const messages = try netlink.decodeMessages(alloc, datagram.items, 8);
    try testing.expectEqual(@as(usize, 2), messages.len);
    try testing.expectEqual(@as(u16, 20), messages[0].header.kind);
    try testing.expectEqualSlices(u8, &.{0x11}, messages[0].payload);
    try testing.expectEqual(@as(u16, 21), messages[1].header.kind);
    try testing.expectEqualSlices(u8, &.{0x22}, messages[1].payload);
}

test "owned decode releases every allocation when allocation fails" {
    var datagram: std.ArrayList(u8) = .empty;
    defer datagram.deinit(testing.allocator);
    try appendMessage(testing.allocator, &datagram, 20, 1, 7, "payload");

    for (0..3) |fail_index| {
        var failing = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = fail_index });
        const result = netlink.decodeMessages(failing.allocator(), datagram.items, 8);
        if (result) |messages| {
            netlink.freeMessages(failing.allocator(), messages);
        } else |err| {
            try testing.expectEqual(error.OutOfMemory, err);
        }
        try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
    }
}

test "collection crosses datagrams and stops at NLMSG_DONE" {
    const alloc = testing.allocator;
    const pair = try makePair();
    defer closePair(pair);
    var first: std.ArrayList(u8) = .empty;
    defer first.deinit(alloc);
    try appendMessage(alloc, &first, 20, 1, 7, &.{});
    var second: std.ArrayList(u8) = .empty;
    defer second.deinit(alloc);
    try appendMessage(alloc, &second, 20, 1, 7, &.{0x42});
    try appendMessage(alloc, &second, nlmsg("NLMSG_DONE"), 1, 7, &.{});
    try sendDatagram(pair.peer, first.items);
    try sendDatagram(pair.peer, second.items);

    var buffer: [256]u8 = undefined;
    const messages = try netlink.collect(pair.fd, alloc, 20, 1, 7, 4, .multipart, 1000, &buffer);
    defer netlink.freeMessages(alloc, messages);
    try testing.expectEqual(@as(usize, 2), messages.len);
    try testing.expectEqualSlices(u8, &.{0x42}, messages[1].payload);
}

test "an acknowledgment in a later datagram is required for acknowledgment completion" {
    const alloc = testing.allocator;
    const pair = try makePair();
    defer closePair(pair);
    var data: std.ArrayList(u8) = .empty;
    defer data.deinit(alloc);
    try appendMessage(alloc, &data, 20, 1, 7, &.{0x11});
    try sendDatagram(pair.peer, data.items);
    const ack = try netlink.buildAcknowledgment(alloc, 0, 20, 1, 7);
    defer alloc.free(ack);
    try sendDatagram(pair.peer, ack);

    var buffer: [256]u8 = undefined;
    const messages = try netlink.collect(pair.fd, alloc, 20, 1, 7, 4, .acknowledgment, 1000, &buffer);
    defer netlink.freeMessages(alloc, messages);
    try testing.expectEqual(@as(usize, 1), messages.len);
    try testing.expectEqualStrings(&.{0x11}, messages[0].payload);
}

test "budget exhaustion before the required terminal is incomplete" {
    const alloc = testing.allocator;
    var buffer: [256]u8 = undefined;
    for ([_]netlink.Completion{ .acknowledgment, .multipart }) |completion| {
        const pair = try makePair();
        defer closePair(pair);
        var data: std.ArrayList(u8) = .empty;
        defer data.deinit(alloc);
        try appendMessage(alloc, &data, 20, 1, 7, &.{0x11});
        try sendDatagram(pair.peer, data.items);
        try testing.expectError(error.Incomplete, netlink.collect(pair.fd, alloc, 20, 1, 7, 1, completion, 1000, &buffer));
    }
    {
        const pair = try makePair();
        defer closePair(pair);
        var data: std.ArrayList(u8) = .empty;
        defer data.deinit(alloc);
        try appendMessage(alloc, &data, 20, 1, 7, &.{0x11});
        try sendDatagram(pair.peer, data.items);
        const messages = try netlink.collect(pair.fd, alloc, 20, 1, 7, 1, .single, 1000, &buffer);
        defer netlink.freeMessages(alloc, messages);
        try testing.expectEqual(@as(usize, 1), messages.len);
    }
}

test "a multipart dump spanning datagrams needs its DONE before success" {
    const alloc = testing.allocator;
    var buffer: [256]u8 = undefined;
    {
        const pair = try makePair();
        defer closePair(pair);
        var first: std.ArrayList(u8) = .empty;
        defer first.deinit(alloc);
        var second: std.ArrayList(u8) = .empty;
        defer second.deinit(alloc);
        try appendMessage(alloc, &first, 20, 1, 7, &.{0x11});
        try appendMessage(alloc, &second, 20, 1, 7, &.{0x22});
        try appendMessage(alloc, &second, nlmsg("NLMSG_DONE"), 1, 7, &.{});
        try sendDatagram(pair.peer, first.items);
        try sendDatagram(pair.peer, second.items);
        const messages = try netlink.collect(pair.fd, alloc, 20, 1, 7, 4, .multipart, 1000, &buffer);
        defer netlink.freeMessages(alloc, messages);
        try testing.expectEqual(@as(usize, 2), messages.len);
    }
    {
        const pair = try makePair();
        defer closePair(pair);
        var first: std.ArrayList(u8) = .empty;
        defer first.deinit(alloc);
        var second: std.ArrayList(u8) = .empty;
        defer second.deinit(alloc);
        try appendMessage(alloc, &first, 20, 1, 7, &.{0x11});
        try appendMessage(alloc, &second, 20, 1, 7, &.{0x22});
        try sendDatagram(pair.peer, first.items);
        try sendDatagram(pair.peer, second.items);
        try testing.expectError(error.Incomplete, netlink.collect(pair.fd, alloc, 20, 1, 7, 2, .multipart, 1000, &buffer));
    }
}

test "collection validates sequence and peer on every message" {
    const alloc = testing.allocator;
    var buffer: [256]u8 = undefined;
    {
        const pair = try makePair();
        defer closePair(pair);
        var datagram: std.ArrayList(u8) = .empty;
        defer datagram.deinit(alloc);
        try appendMessage(alloc, &datagram, 20, 2, 7, &.{});
        try sendDatagram(pair.peer, datagram.items);
        try testing.expectError(error.SequenceMismatch, netlink.collect(pair.fd, alloc, 20, 1, 7, 1, .single, 1000, &buffer));
    }
    {
        const pair = try makePair();
        defer closePair(pair);
        var datagram: std.ArrayList(u8) = .empty;
        defer datagram.deinit(alloc);
        try appendMessage(alloc, &datagram, 20, 1, 8, &.{});
        try sendDatagram(pair.peer, datagram.items);
        try testing.expectError(error.PortMismatch, netlink.collect(pair.fd, alloc, 20, 1, 7, 1, .single, 1000, &buffer));
    }
}

test "an oversized datagram is reported as truncated" {
    const alloc = testing.allocator;
    const pair = try makePair();
    defer closePair(pair);
    var datagram: std.ArrayList(u8) = .empty;
    defer datagram.deinit(alloc);
    try appendMessage(alloc, &datagram, 20, 1, 7, &.{});
    try appendMessage(alloc, &datagram, 20, 1, 7, &.{});
    try sendDatagram(pair.peer, datagram.items);
    var buffer: [16]u8 = undefined;
    try testing.expectError(error.TruncatedPayload, netlink.collect(pair.fd, alloc, 20, 1, 7, 1, .single, 1000, &buffer));
}

test "a deadline bounds a blocking receive" {
    const alloc = testing.allocator;
    const pair = try makePair();
    defer closePair(pair);
    var buffer: [128]u8 = undefined;
    const started = try monotonicNs();
    try testing.expectError(error.WouldBlock, netlink.collect(pair.fd, alloc, 20, 1, 7, 1, .single, 30, &buffer));
    const elapsed = try monotonicNs() - started;
    try testing.expect(elapsed >= 15 * std.time.ns_per_ms);
    try testing.expect(elapsed < 2 * std.time.ns_per_s);
}

test "permission errors are unavailable, never a protocol result" {
    const alloc = testing.allocator;
    var buffer: [256]u8 = undefined;
    {
        const pair = try makePair();
        defer closePair(pair);
        const datagram = try netlink.buildAcknowledgment(alloc, 13, 20, 1, 7);
        defer alloc.free(datagram);
        try sendDatagram(pair.peer, datagram);
        try testing.expectError(error.PermissionDenied, netlink.collect(pair.fd, alloc, 20, 1, 7, 1, .single, 1000, &buffer));
    }
    {
        const pair = try makePair();
        defer closePair(pair);
        var datagram: std.ArrayList(u8) = .empty;
        defer datagram.deinit(alloc);
        var done_payload: [4]u8 = undefined;
        std.mem.writeInt(i32, &done_payload, -13, .little);
        try appendMessage(alloc, &datagram, nlmsg("NLMSG_DONE"), 1, 7, &done_payload);
        try sendDatagram(pair.peer, datagram.items);
        try testing.expectError(error.PermissionDenied, netlink.collect(pair.fd, alloc, 20, 1, 7, 1, .single, 1000, &buffer));
    }
}

test "generic-netlink family ids are decoded after the four-byte header" {
    const alloc = testing.allocator;
    var bytes: [12]u8 = @splat(0);
    bytes[0] = 3;
    bytes[1] = 2;
    bytes[2] = 1;
    std.mem.writeInt(u16, bytes[4..6], 8, .little);
    std.mem.writeInt(u16, bytes[6..8], nlmsg("CTRL_ATTR_FAMILY_ID"), .little);
    std.mem.writeInt(u16, bytes[8..10], 42, .little);
    const id = try netlink.decodeFamilyId(alloc, &bytes, 8);
    try testing.expectEqual(@as(u16, 42), id.?);
    try testing.expectError(error.TruncatedPayload, netlink.decodeFamilyId(alloc, bytes[0..2], 8));
}

test "payload copies survive the receive buffer going out of scope" {
    const alloc = testing.allocator;
    const pair = try makePair();
    defer closePair(pair);
    var datagram: std.ArrayList(u8) = .empty;
    defer datagram.deinit(alloc);
    try appendMessage(alloc, &datagram, 20, 1, 7, "stable payload");
    try sendDatagram(pair.peer, datagram.items);

    var owned: ?[]sys.linux.netlink.Message = null;
    {
        var buffer: [256]u8 = undefined;
        owned = try netlink.collect(pair.fd, alloc, 20, 1, 7, 1, .single, 1000, &buffer);
    }
    defer netlink.freeMessages(alloc, owned.?);
    try testing.expectEqual(@as(usize, 1), owned.?.len);
    try testing.expectEqualStrings("stable payload", owned.?[0].payload);
}

test "live Linux nlctrl and RTM_GETLINK are read-only" {
    if (builtin.os.tag != .linux) {
        std.debug.print("sys netlink live: not-run (host is not Linux)\n", .{});
        return;
    }
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const family = netlink.genericFamilyId(alloc, "nlctrl") catch |err| switch (err) {
        error.PermissionDenied => {
            std.debug.print("sys netlink live: not-run (nlctrl permission denied)\n", .{});
            return;
        },
        else => return err,
    };
    try testing.expect(family != 0);

    var request: [16]u8 = @splat(0);
    const flags: u16 = @intCast(netlink.constants.value("NLM_F_REQUEST").? | netlink.constants.value("NLM_F_DUMP").?);
    const ack = netlink.routeRequest(alloc, nlmsg("RTM_GETLINK"), flags, &request, 1000) catch |err| switch (err) {
        error.PermissionDenied => {
            std.debug.print("sys netlink live: not-run (RTM_GETLINK permission denied)\n", .{});
            return;
        },
        else => return err,
    };
    try testing.expectEqual(@as(u16, 0), ack.errno);
    std.debug.print("sys netlink live: nlctrl={d} RTM_GETLINK=ran\n", .{family});
}
