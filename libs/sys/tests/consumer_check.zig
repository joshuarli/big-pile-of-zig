//! External-consumer compile check. Taking the address of every public
//! netlink entry point forces Zig to analyze its body, and the calls below
//! force code generation on a runtime branch the test never takes. This is
//! compiled for the native host and for both supported Linux targets.
const std = @import("std");
const sys = @import("sys");
const netlink = sys.linux.netlink;
const testing = std.testing;

comptime {
    _ = &netlink.decodeHeader;
    _ = &netlink.encodeHeader;
    _ = &netlink.decodeMessages;
    _ = &netlink.freeMessages;
    _ = &netlink.decodeAttributes;
    _ = &netlink.encodeAttribute;
    _ = &netlink.decodeAcknowledgment;
    _ = &netlink.decodeAckPayload;
    _ = &netlink.buildAcknowledgment;
    _ = &netlink.collect;
    _ = &netlink.Socket.open;
    _ = &netlink.Socket.close;
    _ = &netlink.Socket.portId;
    _ = &netlink.Socket.request;
    _ = &netlink.Socket.requestWithTimeout;
    _ = &netlink.routeRequest;
    _ = &netlink.decodeFamilyId;
    _ = &netlink.genericFamilyId;
}

fn callLive(alloc: std.mem.Allocator, sink: *u8) void {
    if (sink.* == 0) return;

    var header: [16]u8 = @splat(0);
    netlink.encodeHeader(&header, 20, 1, 1, 7, 0) catch return;
    const decoded = netlink.decodeHeader(&header) catch return;
    sink.* +%= @intCast(decoded.len & 0xff);

    var attribute: [8]u8 = @splat(0);
    const used = netlink.encodeAttribute(&attribute, 1, "lo") catch return;
    const attributes = netlink.decodeAttributes(alloc, attribute[0..used], 4) catch return;
    defer alloc.free(attributes);
    sink.* +%= @intCast(used & 0xff);

    const ack = netlink.buildAcknowledgment(alloc, 0, 20, 1, 7) catch return;
    defer alloc.free(ack);
    const parsed = netlink.decodeAcknowledgment(ack, 1, 7, 20) catch return;
    sink.* +%= @as(u8, @truncate(parsed.errno));
    const body = netlink.decodeAckPayload(ack[16..], 1, 7, 20) catch return;
    sink.* +%= @as(u8, @truncate(body.errno));

    var messages = netlink.decodeMessages(alloc, &header, 1) catch return;
    netlink.freeMessages(alloc, messages);
    messages = &.{};

    const family = netlink.decodeFamilyId(alloc, attribute[0..used], 4) catch return;
    sink.* +%= @intCast((family orelse 0) & 0xff);

    var socket = netlink.Socket.open(0, 0) catch return;
    defer socket.close();
    const port = socket.portId() catch return;
    const requested = socket.request(alloc, 20, 1, "", 1, port, 1, .single) catch return;
    netlink.freeMessages(alloc, requested);
    const replies = socket.requestWithTimeout(alloc, 20, 1, "", 1, port, 1, .single, 50) catch return;
    netlink.freeMessages(alloc, replies);

    var buffer: [64]u8 = @splat(0);
    const collected = netlink.collect(socket.fd, alloc, 20, 1, port, 1, .single, 50, &buffer) catch return;
    netlink.freeMessages(alloc, collected);

    const route = netlink.routeRequest(alloc, 20, 1, "", 50) catch return;
    sink.* +%= @as(u8, @truncate(route.errno));

    const id = netlink.genericFamilyId(alloc, "nlctrl") catch return;
    sink.* +%= @as(u8, @truncate(id));

    netlink.encodeHeader(&header, 20, 0, 1, 7, 1024 * 1024) catch return;
}

test "public netlink entry points compile as an external consumer" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var sink: u8 = 0;
    callLive(arena.allocator(), &sink);
    try testing.expectEqual(@as(u8, 0), sink);
}
