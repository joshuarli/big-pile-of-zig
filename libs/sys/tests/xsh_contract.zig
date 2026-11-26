//! Replays the XSH cases recorded under `tests/xsh-contract/sys`. Every case
//! names its origin in `case.zon`; Linux-only cases report not-run elsewhere.
const std = @import("std");
const builtin = @import("builtin");
const sys = @import("sys");
const contract = @import("xsh_contract");
const testing = std.testing;

const linux_only = [_][]const u8{
    "capabilities", "ipc-validation", "sampling", "sampling-malformed", "utmp",
};

fn isLinuxOnly(name: []const u8) bool {
    for (linux_only) |entry| if (std.mem.eql(u8, entry, name)) return true;
    return false;
}

fn verify(alloc: std.mem.Allocator, name: []const u8, produce: *const fn (std.mem.Allocator, std.Io, *std.Io.Writer) anyerror!void) !void {
    const case = try contract.load(alloc, testing.io, ".", "sys", name);
    try testing.expectEqual(@as(i32, 0), case.observation.status);
    try testing.expectEqual(@as(usize, 0), case.observation.stderr.len);
    if (isLinuxOnly(name) and builtin.os.tag != .linux) {
        std.debug.print("sys/{s}: not-run (Linux-only XSH case)\n", .{name});
        return;
    }
    var out: std.Io.Writer.Allocating = .init(alloc);
    defer out.deinit();
    try produce(alloc, testing.io, &out.writer);
    const actual = out.toOwnedSlice() catch return error.OutOfMemory;
    try testing.expectEqualStrings(case.observation.stdout, actual);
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

fn procPath(alloc: std.mem.Allocator, name: []const u8) ![]const u8 {
    return std.fs.path.join(alloc, &.{ "tests/xsh-contract/sys", name, "inputs" });
}

fn sampling(alloc: std.mem.Allocator, io: std.Io, w: *std.Io.Writer) !void {
    const path = try procPath(alloc, "sampling");
    const snapshot = try sys.linux.sampling.sample(alloc, io, path, .{
        .ticks_per_second = 100,
        .page_size = 4096,
    });
    try sys.linux.sampling.formatProbe(snapshot, w);
}

fn samplingMalformed(alloc: std.mem.Allocator, io: std.Io, w: *std.Io.Writer) !void {
    const path = try procPath(alloc, "sampling-malformed");
    if (sys.linux.sampling.sample(alloc, io, path, .{})) |_| {
        try w.writeAll("unexpected-ok\n");
    } else |_| {
        try w.writeAll("error\n");
    }
}

fn utmp(alloc: std.mem.Allocator, io: std.Io, w: *std.Io.Writer) !void {
    const bytes = try contract.readInput(alloc, io, ".", "sys", "utmp", "utmp.bin");
    const records = try sys.unix.sessions.decode(alloc, bytes);
    try sys.unix.sessions.formatProbe(records, w);
}

fn errnoOf(result: sys.linux.ipc.Error!void) i32 {
    if (result) |_| {
        return 0;
    } else |err| {
        return sys.linux.ipc.errno(err);
    }
}

fn ipcValidation(_: std.mem.Allocator, _: std.Io, w: *std.Io.Writer) !void {
    const bad_name = errnoOf(sys.linux.ipc.validateName("/xsh\x00suffix"));
    const bad_queue = errnoOf(sys.linux.ipc.validateName("/missing\x00suffix"));
    try w.print("{d} {d}\n", .{ bad_name, bad_queue });
    var first = true;
    for ([_][2]i64{ .{ -1, 0 }, .{ 0, -1 }, .{ 2147483648, 0 }, .{ 0, 2147483648 } }) |pair| {
        if (!first) try w.writeByte(' ');
        first = false;
        const code = errnoOf(sys.linux.ipc.validateSycl(pair[0], pair[1]));
        try w.print("{d}", .{code});
    }
    try w.writeByte('\n');
}

fn capabilities(alloc: std.mem.Allocator, _: std.Io, w: *std.Io.Writer) !void {
    const state = try sys.linux.capabilities.privileges(alloc);
    var sorted = true;
    const sets = [_][]const u32{
        numList(alloc, state.status.effective),
        numList(alloc, state.status.permitted),
        numList(alloc, state.status.inheritable),
        numList(alloc, state.status.bounding),
        numList(alloc, state.status.ambient),
    };
    for (sets) |set| {
        var previous: i64 = -1;
        for (set) |number| {
            const value: i64 = @intCast(number);
            if (value <= previous) sorted = false;
            previous = value;
        }
    }
    var subset = true;
    const effective = state.status.effective;
    const permitted = state.status.permitted;
    if (effective & ~permitted != 0) subset = false;
    var ambient_ok = true;
    if (state.status.ambient & ~(permitted & state.status.inheritable) != 0) ambient_ok = false;
    try w.print("sorted={s}\nsubset={s}\nambient={s}\nlast={s}\n", .{
        boolText(sorted), boolText(subset), boolText(ambient_ok),
        boolText(state.last_capability >= 0 and state.last_capability < 64),
    });
}

fn numList(alloc: std.mem.Allocator, mask: u64) []u32 {
    var list: std.ArrayList(u32) = .empty;
    for (0..64) |bit| {
        if (mask >> @intCast(bit) & 1 == 1) list.append(alloc, @intCast(bit)) catch return &.{};
    }
    return list.toOwnedSlice(alloc) catch &.{};
}

fn boolText(value: bool) []const u8 {
    return if (value) "true" else "false";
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

test "XSH sys contract: Linux sampling" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try verify(arena.allocator(), "sampling", sampling);
}

test "XSH sys contract: malformed Linux sampling" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try verify(arena.allocator(), "sampling-malformed", samplingMalformed);
}

test "XSH sys contract: utmp records" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try verify(arena.allocator(), "utmp", utmp);
}

test "XSH sys contract: IPC argument validation" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try verify(arena.allocator(), "ipc-validation", ipcValidation);
}

test "XSH sys contract: capability invariants" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try verify(arena.allocator(), "capabilities", capabilities);
}
