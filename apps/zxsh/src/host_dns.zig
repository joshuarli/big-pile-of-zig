//! The `dns` module of XSH over `net.resolver` and `net.dns`: argument
//! checks, error kinds and messages, and the rows each call returns.

const std = @import("std");
const net = @import("net");
const Io = std.Io;

pub const Failure = struct { kind: []const u8, message: []const u8 };

/// One value of a returned row: a list of strings has one text cell per row,
/// and a record row lists its fields in record order.
pub const Cell = union(enum) { text: []const u8, int: i64 };

pub const Answer = union(enum) {
    rows: []const []const Cell,
    failure: Failure,
};

pub const Error = error{OutOfMemory};

extern "c" fn strerror(errnum: c_int) [*:0]const u8;

fn fail(kind: []const u8, message: []const u8) Answer {
    return .{ .failure = .{ .kind = kind, .message = message } };
}

fn osMessage(arena: std.mem.Allocator, code: std.posix.E) Error![]const u8 {
    const number = @intFromEnum(code);
    return std.fmt.allocPrint(arena, "{s} (os error {d})", .{ std.mem.span(strerror(@intCast(number))), number });
}

fn nameFailure(name: []const u8) ?Answer {
    if (name.len == 0) return fail("dns-name", "name cannot be empty");
    if (std.mem.indexOfScalar(u8, name, 0) != null) return fail("dns-name", "name cannot contain NUL");
    return null;
}

fn resolverFailure(arena: std.mem.Allocator, kind: []const u8, diagnostic: net.resolver.Diagnostic) Error!Answer {
    return switch (diagnostic) {
        .resolver => |text| fail(kind, try std.fmt.allocPrint(arena, "failed to lookup address information: {s}", .{text})),
        .system => |code| fail(if (kind.len != 0) kind else switch (code) {
            .TIMEDOUT => "dns-timeout",
            .NOENT => "dns-not-found",
            else => "dns-lookup",
        }, try osMessage(arena, code)),
        .none => fail(kind, "failed to lookup address information"),
    };
}

fn familyFromName(text: []const u8) ?net.dns.Family {
    const any = [_][]const u8{ "any", "Any", "ANY" };
    const v4 = [_][]const u8{ "4", "v4", "V4", "ipv4", "IPv4", "IPV4" };
    const v6 = [_][]const u8{ "6", "v6", "V6", "ipv6", "IPv6", "IPV6" };
    for (any) |spelling| if (std.mem.eql(u8, text, spelling)) return .any;
    for (v4) |spelling| if (std.mem.eql(u8, text, spelling)) return .v4;
    for (v6) |spelling| if (std.mem.eql(u8, text, spelling)) return .v6;
    return null;
}

fn ipText(arena: std.mem.Allocator, address: Io.net.IpAddress) Error![]const u8 {
    var buffer: [64]u8 = undefined;
    return arena.dupe(u8, net.resolver.formatIp(&buffer, address));
}

fn addresses(arena: std.mem.Allocator, io: Io, name: []const u8, family: net.dns.Family, limit: ?net.resolver.Limit) Error!union(enum) { found: []Io.net.IpAddress, failure: Answer } {
    var diagnostic: net.resolver.Diagnostic = .none;
    const found = net.resolver.hostAddresses(arena, io, name, family, limit, &diagnostic) catch |err| return .{ .failure = switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidName => nameFailure(name).?,
        error.NotFound => fail("dns-not-found", "no addresses found"),
        error.TimedOut => fail("dns-timeout", "DNS lookup timed out"),
        error.Canceled => fail("dns", "DNS lookup worker stopped"),
        error.Unsupported => fail("dns-lookup", "the platform resolver is unavailable"),
        error.LookupFailed => try resolverFailure(arena, if (diagnostic == .system) "" else "dns-lookup", diagnostic),
    } };
    return .{ .found = found };
}

/// `dns.lookup`: the platform resolver without a server, otherwise one UDP
/// query to `server`. `timeout_ms` bounds either path.
pub fn lookup(arena: std.mem.Allocator, io: Io, name: []const u8, record: []const u8, server: []const u8, timeout_ms: u64) Error!Answer {
    if (nameFailure(name)) |failure| return failure;
    const kind = net.dns.Kind.fromName(record) catch return fail("dns-record", "record must be `A` or `AAAA`");
    if (server.len != 0) return lookupServer(arena, io, name, kind, server, timeout_ms);
    const family: net.dns.Family = if (kind == .a) .v4 else .v6;
    const limit: net.resolver.Limit = .{ .duration = .fromMilliseconds(@intCast(@min(timeout_ms, std.math.maxInt(i64)))), .worker_gpa = std.heap.smp_allocator };
    const found = switch (try addresses(arena, io, name, family, limit)) {
        .found => |found| found,
        .failure => |failure| return failure,
    };
    const rows = try arena.alloc([]const Cell, found.len);
    for (found, rows) |address, *row| row.* = try arena.dupe(Cell, &.{
        .{ .text = name },
        .{ .text = kind.name() },
        .{ .int = 0 },
        .{ .text = try ipText(arena, address) },
    });
    return .{ .rows = rows };
}

fn queryNameFailure(name: []const u8) ?Answer {
    var end = name.len;
    while (end != 0 and name[end - 1] == '.') end -= 1;
    const text = name[0..end];
    if (text.len == 0) return fail("dns-name", "name cannot be empty");
    if (text.len > 253) return fail("dns-name", "DNS name is too long");
    var labels = std.mem.splitScalar(u8, text, '.');
    while (labels.next()) |label| {
        if (label.len == 0) return fail("dns-name", "DNS label cannot be empty");
        if (label.len > 63) return fail("dns-name", "DNS label is too long");
    }
    return null;
}

fn lookupServer(arena: std.mem.Allocator, io: Io, name: []const u8, kind: net.dns.Kind, server_text: []const u8, timeout_ms: u64) Error!Answer {
    var diagnostic: net.resolver.Diagnostic = .none;
    const server = net.resolver.parseServer(arena, server_text, &diagnostic) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.InvalidName => nameFailure(server_text).?,
        error.NoServerAddress => fail("dns-server", "no server addresses found"),
        else => try resolverFailure(arena, "dns-server", diagnostic),
    };
    if (queryNameFailure(name)) |failure| return failure;
    if (timeout_ms == 0) return fail("dns-server", "cannot set a 0 duration timeout");
    var id_bytes: [2]u8 = undefined;
    io.random(&id_bytes);
    const id = std.mem.readInt(u16, &id_bytes, .little);
    var buffer: [net.dns.max_response_size]u8 = undefined;
    const timeout: Io.Timeout = .{ .duration = .{ .raw = .fromMilliseconds(@intCast(@min(timeout_ms, std.math.maxInt(i64)))), .clock = .awake } };
    const records = net.dns.lookup(arena, io, id, name, kind, server, &buffer, timeout) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.OperationTimedOut => fail("dns-timeout", try osMessage(arena, .AGAIN)),
        error.Canceled => fail("dns-timeout", "DNS lookup was canceled"),
        error.PeerMismatch => fail("dns-response", "DNS response came from a different server"),
        error.IdMismatch => fail("dns-response", "DNS response ID mismatch"),
        error.NotAResponse => fail("dns-response", "expected a DNS query response"),
        error.Truncated => fail("dns-truncated", "truncated DNS response"),
        error.NotFound => fail("dns-not-found", "no records found"),
        error.ServerFailure => fail("dns-server", "DNS server failure"),
        error.ResponseCode => fail("dns-response", try std.fmt.allocPrint(arena, "DNS response code {d}", .{buffer[3] & 0x0f})),
        error.QuestionMismatch => fail("dns-response", "DNS response question mismatch"),
        error.SocketFailed, error.InvalidServer => fail("dns-server", "DNS socket failed"),
        error.InvalidName, error.LabelTooLong, error.NameTooLong, error.QueryTooLong => fail("dns-name", "DNS name is too long"),
        else => fail("dns-response", "malformed DNS response"),
    };
    const rows = try arena.alloc([]const Cell, records.len);
    for (records, rows) |entry, *row| row.* = try arena.dupe(Cell, &.{
        .{ .text = entry.name },
        .{ .text = kind.name() },
        .{ .int = entry.ttl },
        .{ .text = entry.value },
    });
    return .{ .rows = rows };
}

/// `dns.resolve_host`: every distinct address of `name` the platform resolver
/// gives, kept to `family`.
pub fn resolveHost(arena: std.mem.Allocator, io: Io, name: []const u8, family_name: []const u8) Error!Answer {
    const family = familyFromName(family_name) orelse return fail("dns-family", "family must be `any`, `ipv4`, or `ipv6`");
    const found = switch (try addresses(arena, io, name, family, null)) {
        .found => |found| found,
        .failure => |failure| return failure,
    };
    const rows = try arena.alloc([]const Cell, found.len);
    for (found, rows) |address, *row| row.* = try arena.dupe(Cell, &.{
        .{ .text = try ipText(arena, address) },
        .{ .text = if (address == .ip4) "ipv4" else "ipv6" },
        .{ .text = name },
    });
    return .{ .rows = rows };
}

/// `dns.reverse`: the one name the platform resolver gives `addr`.
pub fn reverse(arena: std.mem.Allocator, addr: []const u8) Error!Answer {
    const address = net.resolver.parseIp(addr) orelse return fail("dns-address", "invalid IP address");
    var diagnostic: net.resolver.Diagnostic = .none;
    const name = net.resolver.reverse(arena, address, &diagnostic) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.Unsupported => fail("dns-reverse", "the platform resolver is unavailable"),
        error.LookupFailed => fail("dns-reverse", switch (diagnostic) {
            .resolver => |text| text,
            else => "reverse lookup failed",
        }),
    };
    const rows = try arena.alloc([]const Cell, 1);
    rows[0] = try arena.dupe(Cell, &.{.{ .text = name }});
    return .{ .rows = rows };
}

/// `dns.nameservers`: the `nameserver` entries of `/etc/resolv.conf`.
pub fn nameservers(arena: std.mem.Allocator) Error!Answer {
    const text = switch (try readConfig(arena, "/etc/resolv.conf")) {
        .text => |text| text,
        .errno => |code| return fail("dns-nameservers", try osMessage(arena, code)),
    };
    if (!std.unicode.utf8ValidateSlice(text)) return fail("dns-nameservers", "stream did not contain valid UTF-8");
    const servers = try net.resolver.parseNameservers(arena, text);
    const rows = try arena.alloc([]const Cell, servers.len);
    for (servers, rows) |server, *row| row.* = try arena.dupe(Cell, &.{.{ .text = server }});
    return .{ .rows = rows };
}

const max_config_bytes = 16 * 1024 * 1024;

fn readConfig(arena: std.mem.Allocator, path: [:0]const u8) Error!union(enum) { text: []const u8, errno: std.posix.E } {
    const fd = while (true) {
        const opened = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
        const code = std.posix.errno(opened);
        if (code == .INTR) continue;
        if (code != .SUCCESS) return .{ .errno = code };
        break opened;
    };
    defer _ = std.c.close(fd);
    var bytes: std.ArrayList(u8) = .empty;
    var chunk: [4096]u8 = undefined;
    while (bytes.items.len < max_config_bytes) {
        const count = std.c.read(fd, &chunk, chunk.len);
        const code = std.posix.errno(count);
        if (code == .INTR) continue;
        if (code != .SUCCESS) return .{ .errno = code };
        if (count == 0) break;
        try bytes.appendSlice(arena, chunk[0..@intCast(count)]);
    }
    return .{ .text = bytes.items };
}

const testing = std.testing;

fn expectFailure(answer: Answer, kind: []const u8, message: []const u8) !void {
    switch (answer) {
        .rows => return error.TestUnexpectedResult,
        .failure => |failure| {
            try testing.expectEqualStrings(kind, failure.kind);
            try testing.expectEqualStrings(message, failure.message);
        },
    }
}

test "dns arguments fail in XSH's order with its kinds" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    try expectFailure(try lookup(arena, io, "", "TXT", "", 1000), "dns-name", "name cannot be empty");
    try expectFailure(try lookup(arena, io, "a\x00b", "A", "", 1000), "dns-name", "name cannot contain NUL");
    try expectFailure(try lookup(arena, io, "example.test", "TXT", "\x00", 1000), "dns-record", "record must be `A` or `AAAA`");
    try expectFailure(try lookup(arena, io, "a..test", "A", "127.0.0.1\x00", 1000), "dns-name", "name cannot contain NUL");
    try expectFailure(try lookup(arena, io, "a..test", "A", "127.0.0.1:53", 1000), "dns-name", "DNS label cannot be empty");
    try expectFailure(try lookup(arena, io, ".", "A", "127.0.0.1:53", 1000), "dns-name", "name cannot be empty");
    try expectFailure(try lookup(arena, io, "example.test", "A", "127.0.0.1:53", 0), "dns-server", "cannot set a 0 duration timeout");
    try expectFailure(try lookup(arena, io, "127.0.0.1", "AAAA", "", 1000), "dns-not-found", "no addresses found");
    try expectFailure(try resolveHost(arena, io, "", "aNy"), "dns-family", "family must be `any`, `ipv4`, or `ipv6`");
    try expectFailure(try resolveHost(arena, io, "", "IPv4"), "dns-name", "name cannot be empty");
    try expectFailure(try reverse(arena, "1.2.3"), "dns-address", "invalid IP address");
}

test "an IP literal answers lookup and resolve_host without a resolver" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const records = (try lookup(arena, testing.io, "192.0.2.7", "a", "", 1000)).rows;
    try testing.expectEqual(@as(usize, 1), records.len);
    try testing.expectEqualStrings("192.0.2.7", records[0][0].text);
    try testing.expectEqualStrings("A", records[0][1].text);
    try testing.expectEqual(@as(i64, 0), records[0][2].int);
    const hosts = (try resolveHost(arena, testing.io, "2001:0db8::0001", "6")).rows;
    try testing.expectEqualStrings("2001:db8::1", hosts[0][0].text);
    try testing.expectEqualStrings("ipv6", hosts[0][1].text);
    try testing.expectEqualStrings("2001:0db8::0001", hosts[0][2].text);
}
