//! Policy tests for the narrow TLS 1.2 client. These drive only the public
//! Sans-I/O API with hand-built ServerHello records: no server is needed.
//! RFC 5246 §7.4.1.3, RFC 5746 §3.4, RFC 7627 §3, RFC 8446 §4.1.3,
//! RFC 9846 §4.2.3.
const std = @import("std");
const testing = std.testing;
const wire = @import("../wire.zig");
const client_mod = @import("Client.zig");
const Client = client_mod.Client;
const suite_mod = @import("suite.zig");

const Writer = wire.Writer;
const Reader = wire.Reader;

fn client() Client {
    return .init(.{
        .host_name = "localhost",
        .client_random = @splat(0x11),
    });
}

fn serverHelloRecord(out: []u8, random: [32]u8, suite: u16, extensions: []const u8) ![]const u8 {
    var body: [512]u8 = undefined;
    var w: Writer = .init(&body);
    try w.append(u16, 0x0303);
    try w.appendSlice(&random);
    try w.append(u8, 0);
    try w.append(u16, suite);
    try w.append(u8, 0);
    try w.append(u16, @intCast(extensions.len));
    try w.appendSlice(extensions);
    var msg: [1024]u8 = undefined;
    var mw: Writer = .init(&msg);
    try mw.append(u8, 2);
    try mw.append(u24, @intCast(w.end));
    try mw.appendSlice(w.buffered());
    const record = mw.buffered();
    if (out.len < 5 + record.len) return error.BufferTooShort;
    out[0] = 22;
    out[1] = 0x03;
    out[2] = 0x03;
    std.mem.writeInt(u16, out[3..5], @intCast(record.len), .big);
    @memcpy(out[5..][0..record.len], record);
    return out[0 .. 5 + record.len];
}

fn emsExtension() [4]u8 {
    return .{ 0, 23, 0, 0 };
}

// RFC 5246 §7.4.1.2, RFC 5746 §3.4, RFC 7627 §3 — the first flight offers
// only ECDHE-AEAD suites, the secure-renegotiation SCSV and an empty EMS
// extension. There is no path to a static RSA key exchange.
test "ClientHello offers ECDHE-AEAD, SCSV and EMS only" {
    var c = client();
    defer c.deinit();
    var out: [2048]u8 = undefined;
    const record = try c.start(&out);
    try testing.expectEqual(@as(u8, 22), record[0]);
    try testing.expectEqual(@as(u16, 0x0303), std.mem.readInt(u16, record[1..3], .big));

    var r: Reader = .init(record[5..]);
    try testing.expectEqual(@as(u8, 1), try r.read(u8));
    const body = try r.readSlice(try r.read(u24));
    var m: Reader = .init(body);
    try testing.expectEqual(@as(u16, 0x0303), try m.read(u16));
    try testing.expectEqualSlices(u8, &@as([32]u8, @splat(0x11)), try m.readSlice(32));
    try testing.expectEqual(@as(u8, 0), try m.read(u8));
    const suites = try m.readSlice(try m.read(u16));
    var s: Reader = .init(suites);
    var count: usize = 0;
    while (s.remaining().len != 0) {
        const value = try s.read(u16);
        if (value == suite_mod.empty_renegotiation_info_scsv) continue;
        try testing.expect(suite_mod.Suite.fromWire(value) != null);
        count += 1;
    }
    try testing.expectEqual(suite_mod.offered.len, count);
    try testing.expectEqualSlices(u8, &.{0}, try m.readSlice(try m.read(u8)));

    const extensions = try m.readSlice(try m.read(u16));
    var e: Reader = .init(extensions);
    var saw_ems = false;
    var saw_renegotiation = false;
    while (e.remaining().len != 0) {
        const kind = try e.read(u16);
        const data = try e.readSlice(try e.read(u16));
        if (kind == 23) {
            saw_ems = true;
            try testing.expectEqual(@as(usize, 0), data.len);
        }
        if (kind == 0xff01) {
            saw_renegotiation = true;
            try testing.expectEqualSlices(u8, &.{0}, data);
        }
    }
    try testing.expect(saw_ems);
    try testing.expect(saw_renegotiation);
}

// RFC 8446 §4.1.3, RFC 9846 §4.2.3 — a TLS 1.2 ServerHello carrying the
// downgrade sentinel must be rejected, even by a client that never offered
// TLS 1.3.
test "downgraded TLS 1.3 ServerHello is rejected" {
    for ([_][]const u8{ "DOWNGRD\x01", "DOWNGRD\x00" }) |sentinel| {
        var c = client();
        defer c.deinit();
        var out: [4096]u8 = undefined;
        _ = try c.start(&out);
        var random: [32]u8 = @splat(0x55);
        @memcpy(random[24..], sentinel);
        const ems = emsExtension();
        const record = try serverHelloRecord(&out, random, 0xc02b, &ems);
        try testing.expectError(error.ProtocolVersion, c.handleRecord(record, &out));
    }
}

// RFC 7627 §3 — a server that declines the extended master secret is refused
// rather than falling back to the weaker master-secret derivation.
test "extended master secret is required" {
    var c = client();
    defer c.deinit();
    var out: [4096]u8 = undefined;
    _ = try c.start(&out);
    const record = try serverHelloRecord(&out, @splat(0x33), 0xc02b, &.{});
    try testing.expectError(error.ExtendedMasterSecretRequired, c.handleRecord(record, &out));
}

// RFC 5246 §8 — a static RSA key exchange suite is not implemented and must
// never be selected, even if a hostile server sends its code point.
test "static RSA key exchange is rejected" {
    for ([_]u16{ 0x002f, 0x0035, 0x009c }) |suite| {
        var c = client();
        defer c.deinit();
        var out: [4096]u8 = undefined;
        _ = try c.start(&out);
        const ems = emsExtension();
        const record = try serverHelloRecord(&out, @splat(0x44), suite, &ems);
        try testing.expectError(error.IllegalParameter, c.handleRecord(record, &out));
    }
}
