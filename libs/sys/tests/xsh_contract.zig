//! Replays the XSH cases recorded under `tests/xsh-contract/sys`. The five
//! Linux-only probes record one normalized marker on both hosts; their real
//! behavior is asserted by the unit and privileged lanes instead.
const std = @import("std");
const sys = @import("sys");
const contract = @import("xsh_contract");
const testing = std.testing;

const normalized_marker = "not-run: Linux-only observation normalized\n";

fn verify(alloc: std.mem.Allocator, name: []const u8, produce: *const fn (std.mem.Allocator, std.Io, *std.Io.Writer) anyerror!void) !void {
    const case = try contract.load(alloc, testing.io, ".", "sys", name);
    try testing.expectEqual(@as(i32, 0), case.observation.status);
    try testing.expectEqual(@as(usize, 0), case.observation.stderr.len);
    var out: std.Io.Writer.Allocating = .init(alloc);
    defer out.deinit();
    try produce(alloc, testing.io, &out.writer);
    const actual = out.toOwnedSlice() catch return error.OutOfMemory;
    try testing.expectEqualStrings(case.observation.stdout, actual);
    std.debug.print("xsh-contract: case sys/{s} pass\n", .{name});
}

fn verifyNormalized(alloc: std.mem.Allocator, name: []const u8) !void {
    const case = try contract.load(alloc, testing.io, ".", "sys", name);
    try testing.expectEqual(@as(i32, 0), case.observation.status);
    try testing.expectEqual(@as(usize, 0), case.observation.stderr.len);
    try testing.expectEqualStrings(normalized_marker, case.observation.stdout);
    std.debug.print("sys/{s}: not-run (normalized Linux-only observation)\n", .{name});
}

fn netlinkConstants(_: std.mem.Allocator, _: std.Io, w: *std.Io.Writer) !void {
    const c = sys.linux.net_constants;
    try w.print("{d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d}\n", .{
        c.value("AF_INET").?, c.value("AF_INET6").?, c.value("AF_NETLINK").?,
        c.value("SOCK_STREAM").?, c.value("SOCK_DGRAM").?, c.value("SOCK_RAW").?,
        c.value("SOCK_CLOEXEC").?, c.value("SOCK_NONBLOCK").?, c.value("NLM_F_DUMP").?,
        c.value("NLM_F_ROOT").?, c.value("NLM_F_MATCH").?, c.value("SIOCGIFFLAGS").?,
        c.value("SIOCETHTOOL").?, c.value("IFREQ_SIZE").?, c.value("ARPREQ_SIZE").?,
        c.value("ICMP_FILTER").?, c.value("TCP_NODELAY").?, c.value("IPV6_V6ONLY").?,
    });
}

fn netlinkHeader(alloc: std.mem.Allocator, io: std.Io, w: *std.Io.Writer) !void {
    const packet = try contract.readInput(alloc, io, ".", "sys", "netlink-header", "packet.bin");
    const header = try sys.linux.netlink.decodeHeader(packet);
    try w.print("{d} {d} {d} {d} {d}\n", .{ header.len, header.kind, header.flags, header.seq, header.port });
    for (packet[16..header.len], 0..) |byte, index| {
        if (index != 0) try w.writeByte(',');
        try w.print("{d}", .{byte});
    }
    try w.writeByte('\n');
}

fn netlinkAttributes(alloc: std.mem.Allocator, io: std.Io, w: *std.Io.Writer) !void {
    const bytes = try contract.readInput(alloc, io, ".", "sys", "netlink-attributes", "attributes.bin");
    const attributes = try sys.linux.netlink.decodeAttributes(alloc, bytes, 16);
    for (attributes) |attribute| {
        try w.print("{d}:", .{attribute.kind});
        for (attribute.data, 0..) |byte, index| {
            if (index != 0) try w.writeByte(',');
            try w.print("{d}", .{byte});
        }
        try w.writeByte('\n');
    }
}

fn netlinkAck(alloc: std.mem.Allocator, io: std.Io, w: *std.Io.Writer) !void {
    const bytes = try contract.readInput(alloc, io, ".", "sys", "netlink-ack", "ack.bin");
    const ack = try sys.linux.netlink.decodeAcknowledgment(bytes, 1, 4242, 20);
    const embedded = try sys.linux.netlink.decodeHeader(bytes[20..]);
    try w.print("{d} {d} {d} {d} {d}\n", .{ ack.errno, ack.request_type, embedded.flags, ack.seq, ack.port });
}

fn daemonSignals(alloc: std.mem.Allocator, _: std.Io, w: *std.Io.Writer) !void {
    var first = true;
    for ([_][]const u8{ "KILL", "STOP", "CHLD" }) |name| {
        if (!first) try w.writeByte(' ');
        first = false;
        const numbers = sys.unix.daemon.setup(alloc, &.{name}) catch {
            try w.writeAll("-1");
            continue;
        };
        sys.unix.daemon.freeSetup(alloc, numbers);
        try w.writeByte('0');
    }
    try w.writeByte('\n');
}

fn pollCode(alloc: std.mem.Allocator, requests: []const sys.unix.poll.Request) i32 {
    const entries = sys.unix.poll.validate(alloc, requests) catch return -1;
    sys.unix.poll.free(alloc, entries);
    return 0;
}

fn pollValidation(alloc: std.mem.Allocator, _: std.Io, w: *std.Io.Writer) !void {
    const negative = [_]sys.unix.poll.Request{.{ .fd = -1, .events = &.{"readable"} }};
    const oversized = [_]sys.unix.poll.Request{.{ .fd = 2147483648, .events = &.{"readable"} }};
    const unknown = [_]sys.unix.poll.Request{.{ .fd = 0, .events = &.{"unknown"} }};
    const duplicate = [_]sys.unix.poll.Request{
        .{ .fd = 0, .events = &.{} },
        .{ .fd = 0, .events = &.{"readable"} },
    };
    try w.print("{d} {d}\n", .{ pollCode(alloc, &negative), pollCode(alloc, &oversized) });
    try w.print("{d} {d}\n", .{ pollCode(alloc, &unknown), pollCode(alloc, &duplicate) });
}

test "XSH sys contract: netlink constants" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try verify(arena.allocator(), "netlink-constants", netlinkConstants);
}

test "XSH sys contract: netlink header" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try verify(arena.allocator(), "netlink-header", netlinkHeader);
}

test "XSH sys contract: netlink attributes" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try verify(arena.allocator(), "netlink-attributes", netlinkAttributes);
}

test "XSH sys contract: netlink acknowledgment" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try verify(arena.allocator(), "netlink-ack", netlinkAck);
}

test "XSH sys contract: daemon signal validation" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try verify(arena.allocator(), "daemon-signals", daemonSignals);
}

test "XSH sys contract: poll request validation" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try verify(arena.allocator(), "poll-validation", pollValidation);
}

test "XSH sys contract: Linux sampling marker" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try verifyNormalized(arena.allocator(), "sampling");
}

test "XSH sys contract: malformed Linux sampling marker" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try verifyNormalized(arena.allocator(), "sampling-malformed");
}

test "XSH sys contract: utmp marker" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try verifyNormalized(arena.allocator(), "utmp");
}

test "XSH sys contract: IPC argument validation marker" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try verifyNormalized(arena.allocator(), "ipc-validation");
}

test "XSH sys contract: capability invariants marker" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try verifyNormalized(arena.allocator(), "capabilities");
}
