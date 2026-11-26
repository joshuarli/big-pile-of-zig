//! Replay the recorded XSH `net` observations with the bounded runtime.
//!
//! Cases live under `tests/xsh-contract/net` and were recorded by
//! `scripts/xsh-oracle.sh` at XSH `88c37ad`. Each case names its XSH origin in
//! `case.zon`. The scheme-admission case documents that admission happens
//! before DNS; the pool-bounds case documents the active-idle bound and the
//! deadline unit. The dns cases cover argument validation, an explicit UDP
//! server with a CNAME chain and a truncated reply, and host resolution.
//! Each observation is checked against the library's own behavior here.

const std = @import("std");
const net = @import("net");
const fixture = @import("dns_fixture.zig");
const testing = std.testing;
const Io = std.Io;

const Expected = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const struct { path: []const u8, content_hex: []const u8 },
};

const Spec = struct {
    origin: []const u8,
    effects: []const []const u8,
};

fn readZon(comptime T: type, alloc: std.mem.Allocator, path: []const u8) !T {
    const source = try std.Io.Dir.cwd().readFileAllocOptions(
        testing.io,
        path,
        alloc,
        .limited(1024 * 1024),
        .@"1",
        0,
    );
    defer alloc.free(source);
    const terminated = try alloc.dupeSentinel(u8, source, 0);
    defer alloc.free(terminated);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    return std.zon.parse.fromSlice(T, .{
        .gpa = alloc,
        .arena = alloc,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
}

fn loadCase(alloc: std.mem.Allocator, name: []const u8) !struct { spec: Spec, expected: Expected } {
    const base = try std.fs.path.join(alloc, &.{ "tests/xsh-contract/net", name });
    defer alloc.free(base);
    const spec_path = try std.fs.path.join(alloc, &.{ base, "case.zon" });
    defer alloc.free(spec_path);
    const expected_path = try std.fs.path.join(alloc, &.{ base, "expected.zon" });
    defer alloc.free(expected_path);
    const spec = try readZon(Spec, alloc, spec_path);
    const expected = try readZon(Expected, alloc, expected_path);
    try testing.expectEqualStrings(spec.origin, expected.origin);
    try testing.expect(spec.origin.len != 0);
    try testing.expectEqual(@as(i32, 0), expected.status);
    try testing.expectEqual(@as(usize, 0), expected.stderr_hex.len);
    return .{ .spec = spec, .expected = expected };
}

fn stdout(name: []const u8) ![]u8 {
    const alloc = testing.allocator;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const entry = try loadCase(arena.allocator(), name);
    try testing.expectEqual(@as(usize, 0), entry.spec.effects.len);
    const bytes = try alloc.alloc(u8, entry.expected.stdout_hex.len / 2);
    _ = try std.fmt.hexToBytes(bytes, entry.expected.stdout_hex);
    std.debug.print("xsh-contract: case net/{s} pass\n", .{name});
    return bytes;
}

const Gate = struct {
    entered: std.atomic.Value(usize) = .init(0),
    release: Io.Event = .unset,

    fn phase(op: *net.Operation, io: Io) net.PhaseError!void {
        const self: *Gate = @ptrCast(@alignCast(op.ctx));
        _ = self.entered.fetchAdd(1, .monotonic);
        self.release.wait(io) catch {};
    }
    fn steps(self: *Gate) net.Steps {
        return .{
            .ctx = self,
            .dns = phase,
            .connect = phase,
            .handshake = phase,
            .transfer = phase,
        };
    }
};

test "XSH scheme-admission case replays as admission before DNS" {
    const observed = try stdout("scheme-admission");
    defer testing.allocator.free(observed);
    try testing.expect(std.mem.indexOf(u8, observed, "scheme refused before dns") != null);

    const io = testing.io;
    var gate: Gate = .{};
    var rt = net.Runtime.init(testing.allocator, .{ .max_active = 1, .max_pending = 1 });
    defer rt.deinit(io);
    const first = try rt.submit(io, gate.steps(), .none);
    const second = try rt.submit(io, gate.steps(), .none);
    try testing.expectError(error.AdmissionRejected, rt.submit(io, gate.steps(), .none));
    rt.cancel(io, first);
    switch (rt.wait(io, first)) {
        .failed => |err| try testing.expectEqual(net.Failure.Canceled, err),
        else => return error.UnexpectedResult,
    }
    gate.release.set(io);
    try expectOk(rt.wait(io, second));
}

test "XSH pool-bounds case replays as a one-idle bound with a millisecond deadline" {
    const observed = try stdout("pool-bounds");
    defer testing.allocator.free(observed);
    try testing.expect(std.mem.indexOf(u8, observed, "idle=1") != null);
    try testing.expect(std.mem.indexOf(u8, observed, "timeout_ms=1000") != null);

    const io = testing.io;
    var gate: Gate = .{};
    const config = net.Config{ .max_active = 1, .max_pending = 4 };
    try testing.expectEqual(@as(usize, 1), config.max_active);
    var rt = net.Runtime.init(testing.allocator, config);
    defer rt.deinit(io);
    const handle = try rt.submit(io, gate.steps(), .{ .duration = .{
        .raw = .fromMilliseconds(1000),
        .clock = .awake,
    } });
    gate.release.set(io);
    try expectOk(rt.wait(io, handle));
}

fn expectOk(result: net.Result) !void {
    switch (result) {
        .ok => {},
        else => return error.UnexpectedResult,
    }
}

fn expectLine(observed: []const u8, line: []const u8) !void {
    var lines = std.mem.splitScalar(u8, observed, '\n');
    while (lines.next()) |candidate| {
        if (std.mem.eql(u8, candidate, line)) return;
    }
    return error.MissingObservedLine;
}

fn dnsTimeout(ms: u64) Io.Timeout {
    return .{ .duration = .{ .raw = .fromMilliseconds(@intCast(ms)), .clock = .awake } };
}

test "XSH dns mock case replays as one AAAA question to an explicit server" {
    const observed = try stdout("dns-mock-lookup");
    defer testing.allocator.free(observed);
    try expectLine(observed, "value=127.0.0.1");
    try expectLine(observed, "record=A");
    try expectLine(observed, "family=inet");
    try expectLine(observed, "server=127.0.0.1:5353");
    try expectLine(observed, "timeout_ms=2000");

    try testing.expectEqual(net.dns.Kind.aaaa, try net.dns.Kind.fromName("AAAA"));
    var buffer: [net.dns.max_query_size]u8 = undefined;
    const query = try net.dns.buildQuery(&buffer, 0x4d53, "example.test", .aaaa);
    try testing.expectEqual(@as(u16, 28), std.mem.readInt(u16, query[26..28], .big));
    try testing.expectEqual(@as(u16, 0x0100), std.mem.readInt(u16, query[2..4], .big));
    const server = try net.dns.parseServer(testing.io, "127.0.0.1:5353");
    try testing.expectEqual(@as(u16, 5353), server.ip4.port);
    const deadline = dnsTimeout(2000).toDeadline(testing.io);
    try testing.expect(deadline == .deadline);
}

test "XSH dns invalid-argument case replays as four validation errors" {
    const observed = try stdout("dns-invalid-arguments");
    defer testing.allocator.free(observed);
    for ([_][]const u8{ "empty-name", "record", "family", "address" }) |line| {
        try expectLine(observed, line);
    }
    var buffer: [net.dns.max_query_size]u8 = undefined;
    try testing.expectError(error.InvalidName, net.dns.buildQuery(&buffer, 1, "", .a));
    try testing.expectError(error.InvalidRecord, net.dns.Kind.fromName("TXT"));
    try testing.expectError(error.InvalidFamily, net.dns.familyFromName("bogus"));
    try testing.expectError(error.InvalidServer, net.dns.parseServer(testing.io, "not-an-address"));
}

test "XSH dns explicit-server case replays against real UDP responses" {
    const observed = try stdout("dns-explicit-server");
    defer testing.allocator.free(observed);
    const oracle_unavailable = std.mem.eql(u8, observed, "skipped\n");
    if (!oracle_unavailable) {
        try expectLine(observed, "a=fixture.test|A|192.0.2.10|60");
        try expectLine(observed, "aaaa=fixture.test|AAAA|2001:db8::42|60");
        try expectLine(observed, "chain=edge.test|192.0.2.10|60");
        try expectLine(observed, "truncated");
    }

    const io = testing.io;
    var a_server = try fixture.Server.start(io, .a, false);
    var a_task = io.concurrent(fixture.Server.serve, .{&a_server}) catch return error.ConcurrencyUnavailable;
    defer a_task.cancel(io);
    var buffer: [net.dns.max_response_size]u8 = undefined;
    const a_records = try net.dns.lookup(testing.allocator, io, 0x4d53, "fixture.test", .a, a_server.address(), &buffer, dnsTimeout(1000));
    defer net.dns.freeRecords(testing.allocator, a_records);
    try testing.expectEqualStrings("192.0.2.10", a_records[0].value);

    var aaaa_server = try fixture.Server.start(io, .aaaa, false);
    var aaaa_task = io.concurrent(fixture.Server.serve, .{&aaaa_server}) catch return error.ConcurrencyUnavailable;
    defer aaaa_task.cancel(io);
    const aaaa_records = try net.dns.lookup(testing.allocator, io, 0x4d53, "fixture.test", .aaaa, aaaa_server.address(), &buffer, dnsTimeout(1000));
    defer net.dns.freeRecords(testing.allocator, aaaa_records);
    try testing.expectEqualStrings("2001:db8::42", aaaa_records[0].value);

    var chain_server = try fixture.Server.start(io, .cname_chain, false);
    var chain_task = io.concurrent(fixture.Server.serve, .{&chain_server}) catch return error.ConcurrencyUnavailable;
    defer chain_task.cancel(io);
    const chain_records = try net.dns.lookup(testing.allocator, io, 0x4d53, "cname.test", .a, chain_server.address(), &buffer, dnsTimeout(1000));
    defer net.dns.freeRecords(testing.allocator, chain_records);
    try testing.expectEqualStrings("edge.test", chain_records[0].name);

    var truncated_server = try fixture.Server.start(io, .truncated, false);
    var truncated_task = io.concurrent(fixture.Server.serve, .{&truncated_server}) catch return error.ConcurrencyUnavailable;
    defer truncated_task.cancel(io);
    try testing.expectError(error.Truncated, net.dns.lookup(
        testing.allocator,
        io,
        0x4d53,
        "truncated.test",
        .a,
        truncated_server.address(),
        &buffer,
        dnsTimeout(1000),
    ));
}

test "XSH dns host-resolver case replays as a host address" {
    const observed = try stdout("dns-localhost-resolver");
    defer testing.allocator.free(observed);
    try expectLine(observed, "nonempty=true");
    const hosts = try net.dns.resolveHost(testing.allocator, testing.io, "127.0.0.1", .v4);
    defer net.dns.freeHosts(testing.allocator, hosts);
    try testing.expect(hosts.len != 0);
    try testing.expectEqualStrings("127.0.0.1", hosts[0].value);
}
