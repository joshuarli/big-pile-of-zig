//! System host resolution, reverse lookup and resolver configuration.
//!
//! These are the XSH no-server paths: the platform resolver (`getaddrinfo`
//! and `getnameinfo`) answers names, and `/etc/resolv.conf` names the
//! configured nameservers. Explicit UDP queries stay in `dns`.
//!
//! A lookup with a timeout runs the platform call on its own thread, as XSH
//! does; when the timeout expires first the caller returns and the thread
//! releases its result when the platform call ends.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const dns = @import("dns.zig");

/// Why a platform resolver call failed. `resolver` is the platform's own
/// message for the failure code; `system` is the errno of a resolver that
/// failed in a system call.
pub const Diagnostic = union(enum) {
    none,
    resolver: [:0]const u8,
    system: std.posix.E,
};

pub const ResolveError = error{
    OutOfMemory,
    InvalidName,
    LookupFailed,
    NotFound,
    TimedOut,
    Canceled,
    Unsupported,
};

pub const ReverseError = error{ OutOfMemory, LookupFailed, Unsupported };

/// Parses an IP literal the way XSH does: four decimal octets without
/// leading zeros, or an IPv6 address without a zone.
pub fn parseIp(text: []const u8) ?Io.net.IpAddress {
    if (parseIp4(text)) |bytes| return .{ .ip4 = .{ .bytes = bytes, .port = 0 } };
    if (std.mem.indexOfScalar(u8, text, '%') != null) return null;
    if (std.mem.indexOfScalar(u8, text, ':') == null) return null;
    const address = Io.net.Ip6Address.parse(text, 0) catch return null;
    return .{ .ip6 = .{ .bytes = address.bytes, .port = 0 } };
}

fn parseIp4(text: []const u8) ?[4]u8 {
    var bytes: [4]u8 = undefined;
    var parts = std.mem.splitScalar(u8, text, '.');
    var index: usize = 0;
    while (parts.next()) |part| : (index += 1) {
        if (index == 4 or part.len == 0 or part.len > 3) return null;
        if (part.len > 1 and part[0] == '0') return null;
        for (part) |c| if (!std.ascii.isDigit(c)) return null;
        bytes[index] = std.fmt.parseInt(u8, part, 10) catch return null;
    }
    return if (index == 4) bytes else null;
}

/// Writes an address in the RFC 5952 spelling XSH prints: dotted IPv4,
/// IPv4-mapped IPv6 as `::ffff:a.b.c.d`, and otherwise lowercase IPv6 with
/// the first longest run of two or more zero groups compressed.
pub fn formatIp(buffer: *[64]u8, address: Io.net.IpAddress) []const u8 {
    var writer = Io.Writer.fixed(buffer);
    writeIp(&writer, address) catch unreachable;
    return writer.buffered();
}

fn writeIp(writer: *Io.Writer, address: Io.net.IpAddress) Io.Writer.Error!void {
    switch (address) {
        .ip4 => |ip| try writer.print("{d}.{d}.{d}.{d}", .{ ip.bytes[0], ip.bytes[1], ip.bytes[2], ip.bytes[3] }),
        .ip6 => |ip| {
            const b = ip.bytes;
            if (std.mem.allEqual(u8, b[0..10], 0) and b[10] == 0xff and b[11] == 0xff) {
                return writer.print("::ffff:{d}.{d}.{d}.{d}", .{ b[12], b[13], b[14], b[15] });
            }
            var groups: [8]u16 = undefined;
            for (&groups, 0..) |*group, i| group.* = std.mem.readInt(u16, b[i * 2 ..][0..2], .big);
            var best_start: usize = 8;
            var best_len: usize = 0;
            var i: usize = 0;
            while (i < 8) {
                if (groups[i] != 0) {
                    i += 1;
                    continue;
                }
                const start = i;
                while (i < 8 and groups[i] == 0) i += 1;
                if (i - start > best_len) {
                    best_start = start;
                    best_len = i - start;
                }
            }
            if (best_len < 2) best_start = 8;
            i = 0;
            while (i < 8) {
                if (i == best_start) {
                    try writer.writeAll("::");
                    i += best_len;
                    continue;
                }
                if (i != 0 and i != best_start + best_len) try writer.writeAll(":");
                try writer.print("{x}", .{groups[i]});
                i += 1;
            }
        },
    }
}

/// Bounds a platform lookup. The call runs on a worker thread that keeps
/// running after the limit passes, because the platform call cannot be
/// interrupted; `worker_gpa` must be thread-safe, since the worker frees its
/// own state with it after the caller has returned.
pub const Limit = struct {
    duration: Io.Duration,
    worker_gpa: std.mem.Allocator,
};

/// The distinct addresses of `name` in resolver order, kept to `family`.
/// An IP literal answers itself without a resolver call. The slice comes
/// from `allocator`.
pub fn hostAddresses(
    allocator: std.mem.Allocator,
    io: Io,
    name: []const u8,
    family: dns.Family,
    limit: ?Limit,
    diagnostic: *Diagnostic,
) ResolveError![]Io.net.IpAddress {
    dns.validateName(name) catch return error.InvalidName;
    if (parseIp(name)) |address| {
        if (!keeps(family, address)) return error.NotFound;
        const single = try allocator.alloc(Io.net.IpAddress, 1);
        single[0] = address;
        return single;
    }
    const resolved = if (limit) |bound|
        try resolveTimed(allocator, io, name, bound, diagnostic)
    else
        try resolveSystem(allocator, name, diagnostic);
    defer allocator.free(resolved);
    var kept: std.ArrayList(Io.net.IpAddress) = .empty;
    errdefer kept.deinit(allocator);
    for (resolved) |address| {
        if (!keeps(family, address)) continue;
        for (kept.items) |seen| {
            if (sameIp(seen, address)) break;
        } else try kept.append(allocator, address);
    }
    if (kept.items.len == 0) return error.NotFound;
    return kept.toOwnedSlice(allocator);
}

fn keeps(family: dns.Family, address: Io.net.IpAddress) bool {
    return switch (family) {
        .any => true,
        .v4 => address == .ip4,
        .v6 => address == .ip6,
    };
}

fn sameIp(a: Io.net.IpAddress, b: Io.net.IpAddress) bool {
    return switch (a) {
        .ip4 => |x| b == .ip4 and std.mem.eql(u8, &x.bytes, &b.ip4.bytes),
        .ip6 => |x| b == .ip6 and std.mem.eql(u8, &x.bytes, &b.ip6.bytes),
    };
}

fn resolveSystem(allocator: std.mem.Allocator, name: []const u8, diagnostic: *Diagnostic) ResolveError![]Io.net.IpAddress {
    if (!builtin.link_libc) return error.Unsupported;
    const host = try allocator.dupeSentinel(u8, name, 0);
    defer allocator.free(host);
    const hints: std.c.addrinfo = .{
        .flags = .{},
        .family = std.c.AF.UNSPEC,
        .socktype = std.c.SOCK.STREAM,
        .protocol = 0,
        .addrlen = 0,
        .canonname = null,
        .addr = null,
        .next = null,
    };
    var list: ?*std.c.addrinfo = null;
    const status = std.c.getaddrinfo(host.ptr, null, &hints, &list);
    if (@intFromEnum(status) != 0) {
        diagnostic.* = if (status == .SYSTEM)
            .{ .system = std.posix.errno(@as(c_int, -1)) }
        else
            .{ .resolver = std.mem.span(std.c.gai_strerror(status)) };
        return error.LookupFailed;
    }
    defer if (list) |head| std.c.freeaddrinfo(head);
    var addresses: std.ArrayList(Io.net.IpAddress) = .empty;
    errdefer addresses.deinit(allocator);
    var cursor = list;
    while (cursor) |entry| : (cursor = entry.next) {
        const raw = entry.addr orelse continue;
        switch (raw.family) {
            std.c.AF.INET => {
                const in: *const std.c.sockaddr.in = @ptrCast(@alignCast(raw));
                try addresses.append(allocator, .{ .ip4 = .{ .bytes = @bitCast(in.addr), .port = 0 } });
            },
            std.c.AF.INET6 => {
                const in6: *const std.c.sockaddr.in6 = @ptrCast(@alignCast(raw));
                try addresses.append(allocator, .{ .ip6 = .{ .bytes = in6.addr, .port = 0 } });
            },
            else => {},
        }
    }
    return addresses.toOwnedSlice(allocator);
}

/// Shared by the caller and the worker; the last of the two to release it
/// frees it.
const Pending = struct {
    refs: std.atomic.Value(u8) = .init(2),
    /// Who settled the lookup: the worker with an answer, or the caller by
    /// giving up. A worker the caller gave up on must not touch `io`, whose
    /// runtime may be gone by then.
    outcome: std.atomic.Value(Outcome) = .init(.open),
    done: Io.Event = .unset,
    io: Io,
    gpa: std.mem.Allocator,
    name: []u8,
    addresses: ResolveError![]Io.net.IpAddress = &.{},
    diagnostic: Diagnostic = .none,

    const Outcome = enum(u8) { open, answered, abandoned };

    fn run(self: *Pending) void {
        self.addresses = resolveSystem(self.gpa, self.name, &self.diagnostic);
        if (self.settle(.answered)) self.done.set(self.io);
        self.release();
    }

    fn settle(self: *Pending, outcome: Outcome) bool {
        return self.outcome.cmpxchgStrong(.open, outcome, .acq_rel, .acquire) == null;
    }

    fn release(self: *Pending) void {
        if (self.refs.fetchSub(1, .acq_rel) != 1) return;
        const gpa = self.gpa;
        if (self.addresses) |addresses| gpa.free(addresses) else |_| {}
        gpa.free(self.name);
        gpa.destroy(self);
    }
};

fn resolveTimed(allocator: std.mem.Allocator, io: Io, name: []const u8, limit: Limit, diagnostic: *Diagnostic) ResolveError![]Io.net.IpAddress {
    if (!builtin.link_libc) return error.Unsupported;
    const gpa = limit.worker_gpa;
    const owned_name = try gpa.dupe(u8, name);
    const pending = gpa.create(Pending) catch {
        gpa.free(owned_name);
        return error.OutOfMemory;
    };
    pending.* = .{ .io = io, .gpa = gpa, .name = owned_name };
    defer pending.release();
    const thread = std.Thread.spawn(.{}, Pending.run, .{pending}) catch {
        _ = pending.refs.fetchSub(1, .acq_rel);
        return resolveSystem(allocator, name, diagnostic);
    };
    pending.done.waitTimeout(io, .{ .duration = .{ .raw = limit.duration, .clock = .awake } }) catch |err| {
        if (pending.settle(.abandoned)) thread.detach() else thread.join();
        return switch (err) {
            error.Timeout => error.TimedOut,
            error.Canceled => error.Canceled,
        };
    };
    // The worker may still be inside the wake, which uses `io`.
    thread.join();
    const addresses = pending.addresses catch |err| {
        diagnostic.* = pending.diagnostic;
        return err;
    };
    return allocator.dupe(Io.net.IpAddress, addresses);
}

/// The host name the platform resolver gives `address`, failing when it
/// has none. The name comes from `allocator`.
pub fn reverse(allocator: std.mem.Allocator, address: Io.net.IpAddress, diagnostic: *Diagnostic) ReverseError![]u8 {
    if (!builtin.link_libc) return error.Unsupported;
    var host: [1025]u8 = undefined;
    const status = switch (address) {
        .ip4 => |ip| blk: {
            const in: std.c.sockaddr.in = .{ .port = 0, .addr = @bitCast(ip.bytes) };
            break :blk std.c.getnameinfo(@ptrCast(&in), @sizeOf(std.c.sockaddr.in), &host, host.len, null, 0, .{ .NAMEREQD = true });
        },
        .ip6 => |ip| blk: {
            const in6: std.c.sockaddr.in6 = .{ .port = 0, .flowinfo = 0, .addr = ip.bytes, .scope_id = 0 };
            break :blk std.c.getnameinfo(@ptrCast(&in6), @sizeOf(std.c.sockaddr.in6), &host, host.len, null, 0, .{ .NAMEREQD = true });
        },
    };
    if (@intFromEnum(status) != 0) {
        diagnostic.* = .{ .resolver = std.mem.span(std.c.gai_strerror(status)) };
        return error.LookupFailed;
    }
    return allocator.dupe(u8, std.mem.sliceTo(&host, 0));
}

/// The `nameserver` entries of resolver configuration text, in order. A
/// `#` starts a comment; the first word after `nameserver` is the entry.
/// The strings borrow `text`; the slice comes from `allocator`.
pub fn parseNameservers(allocator: std.mem.Allocator, text: []const u8) error{OutOfMemory}![][]const u8 {
    var servers: std.ArrayList([]const u8) = .empty;
    errdefer servers.deinit(allocator);
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = raw[0 .. std.mem.indexOfScalar(u8, raw, '#') orelse raw.len];
        var words = std.mem.tokenizeAny(u8, line, " \t\r\x0b\x0c");
        const keyword = words.next() orelse continue;
        if (!std.mem.eql(u8, keyword, "nameserver")) continue;
        if (words.next()) |server| try servers.append(allocator, server);
    }
    return servers.toOwnedSlice(allocator);
}

pub const ServerError = ResolveError || error{NoServerAddress};

/// Parses an explicit DNS server as XSH does: `ip:port`, `[v6]:port`, a bare
/// IP on port 53, or `host[:port]` resolved through the platform resolver,
/// taking its first address.
pub fn parseServer(allocator: std.mem.Allocator, text: []const u8, diagnostic: *Diagnostic) ServerError!Io.net.IpAddress {
    dns.validateName(text) catch return error.InvalidName;
    if (socketAddress(text)) |address| return address;
    if (parseIp(text)) |address| return withPort(address, 53);
    const colon = std.mem.lastIndexOfScalar(u8, text, ':');
    const port: u16, const host = if (colon) |at| blk: {
        const value = std.fmt.parseInt(u16, text[at + 1 ..], 10) catch break :blk .{ 53, text };
        break :blk .{ value, text[0..at] };
    } else .{ 53, text };
    const addresses = try resolveSystem(allocator, host, diagnostic);
    defer allocator.free(addresses);
    if (addresses.len == 0) return error.NoServerAddress;
    return withPort(addresses[0], port);
}

fn socketAddress(text: []const u8) ?Io.net.IpAddress {
    const colon = std.mem.lastIndexOfScalar(u8, text, ':') orelse return null;
    const port = parsePort(text[colon + 1 ..]) orelse return null;
    const host = text[0..colon];
    if (host.len >= 2 and host[0] == '[' and host[host.len - 1] == ']') {
        const address = parseIp(host[1 .. host.len - 1]) orelse return null;
        return if (address == .ip6) withPort(address, port) else null;
    }
    const bytes = parseIp4(host) orelse return null;
    return .{ .ip4 = .{ .bytes = bytes, .port = port } };
}

fn parsePort(text: []const u8) ?u16 {
    if (text.len == 0) return null;
    for (text) |c| if (!std.ascii.isDigit(c)) return null;
    return std.fmt.parseInt(u16, text, 10) catch null;
}

fn withPort(address: Io.net.IpAddress, port: u16) Io.net.IpAddress {
    var result = address;
    switch (result) {
        .ip4 => |*ip| ip.port = port,
        .ip6 => |*ip| ip.port = port,
    }
    return result;
}

const testing = std.testing;

test "IP literals follow the XSH spelling rules" {
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("127.0.0.1", formatIp(&buffer, parseIp("127.0.0.1").?));
    try testing.expect(parseIp("1.2.3") == null);
    try testing.expect(parseIp("01.2.3.4") == null);
    try testing.expect(parseIp("256.0.0.1") == null);
    try testing.expect(parseIp("fe80::1%lo0") == null);
    try testing.expect(parseIp("not-an-ip-address") == null);
    try testing.expectEqualStrings("::1", formatIp(&buffer, parseIp("::1").?));
    try testing.expectEqualStrings("2001:db8::42", formatIp(&buffer, parseIp("2001:0DB8:0:0:0:0:0:42").?));
    try testing.expectEqualStrings("1:0:2::3", formatIp(&buffer, parseIp("1:0:2:0:0:0:0:3").?));
    try testing.expectEqualStrings("1:0:2:3:4:5:6:7", formatIp(&buffer, parseIp("1:0:2:3:4:5:6:7").?));
    try testing.expectEqualStrings("::ffff:192.0.2.1", formatIp(&buffer, parseIp("::ffff:c000:201").?));
    try testing.expectEqualStrings("::", formatIp(&buffer, parseIp("::").?));
}

test "nameservers come from nameserver lines, ignoring comments" {
    const text =
        \\# generated
        \\nameserver 10.0.1.1
        \\search example.test
        \\  nameserver   ::1   extra # trailing
        \\nameserver
        \\#nameserver 192.0.2.9
        \\nameserver 192.0.2.53#comment
    ;
    const servers = try parseNameservers(testing.allocator, text);
    defer testing.allocator.free(servers);
    try testing.expectEqual(@as(usize, 3), servers.len);
    try testing.expectEqualStrings("10.0.1.1", servers[0]);
    try testing.expectEqualStrings("::1", servers[1]);
    try testing.expectEqualStrings("192.0.2.53", servers[2]);
}

test "an IP literal resolves to itself and respects the family" {
    var diagnostic: Diagnostic = .none;
    const v4 = try hostAddresses(testing.allocator, testing.io, "127.0.0.1", .any, null, &diagnostic);
    defer testing.allocator.free(v4);
    try testing.expectEqual(@as(usize, 1), v4.len);
    try testing.expectError(error.NotFound, hostAddresses(testing.allocator, testing.io, "::1", .v4, null, &diagnostic));
    try testing.expectError(error.InvalidName, hostAddresses(testing.allocator, testing.io, "", .any, null, &diagnostic));
}

test "the platform resolver answers localhost with distinct addresses" {
    if (!builtin.link_libc) return error.SkipZigTest;
    var diagnostic: Diagnostic = .none;
    const addresses = try hostAddresses(testing.allocator, testing.io, "localhost", .any, null, &diagnostic);
    defer testing.allocator.free(addresses);
    try testing.expect(addresses.len >= 1);
    for (addresses, 0..) |a, i| for (addresses[i + 1 ..]) |b| try testing.expect(!sameIp(a, b));
    const timed = try hostAddresses(testing.allocator, testing.io, "localhost", .v4, .{ .duration = .fromSeconds(5), .worker_gpa = std.heap.smp_allocator }, &diagnostic);
    defer testing.allocator.free(timed);
    var buffer: [64]u8 = undefined;
    try testing.expectEqualStrings("127.0.0.1", formatIp(&buffer, timed[0]));
}

test "a bounded lookup leaves nothing behind that uses its Io" {
    if (!builtin.link_libc) return error.SkipZigTest;
    // The Io ends right after each lookup, answered or given up on.
    for (0..40) |round| {
        var threaded: Io.Threaded = .init(testing.allocator, .{});
        defer threaded.deinit();
        var diagnostic: Diagnostic = .none;
        const limit: Limit = .{ .duration = if (round % 2 == 0) .fromSeconds(5) else .fromMilliseconds(0), .worker_gpa = std.heap.smp_allocator };
        const addresses = hostAddresses(testing.allocator, threaded.io(), "localhost", .any, limit, &diagnostic) catch |err| {
            try testing.expectEqual(error.TimedOut, err);
            continue;
        };
        testing.allocator.free(addresses);
    }
}

test "reverse lookup names the loopback address" {
    if (!builtin.link_libc) return error.SkipZigTest;
    var diagnostic: Diagnostic = .none;
    const name = try reverse(testing.allocator, parseIp("127.0.0.1").?, &diagnostic);
    defer testing.allocator.free(name);
    try testing.expect(name.len != 0);
}

test "server parsing keeps ports and defaults bare addresses to 53" {
    var diagnostic: Diagnostic = .none;
    const a = try parseServer(testing.allocator, "127.0.0.1:5353", &diagnostic);
    try testing.expectEqual(@as(u16, 5353), a.ip4.port);
    const b = try parseServer(testing.allocator, "192.0.2.53", &diagnostic);
    try testing.expectEqual(@as(u16, 53), b.ip4.port);
    const c = try parseServer(testing.allocator, "[::1]:5300", &diagnostic);
    try testing.expectEqual(@as(u16, 5300), c.ip6.port);
    const d = try parseServer(testing.allocator, "::1", &diagnostic);
    try testing.expectEqual(@as(u16, 53), d.ip6.port);
    try testing.expectError(error.InvalidName, parseServer(testing.allocator, "", &diagnostic));
}
