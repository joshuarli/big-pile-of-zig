//! The TLS 1.2 pseudorandom function: P_hash over HMAC with the suite hash.
//!
//! A(0) = seed, A(i) = HMAC(secret, A(i-1)), and P_hash concatenates
//! HMAC(secret, A(i) || seed). TLS 1.2 joins two seed parts in every call, so
//! they stay separate here and the writer never builds a combined buffer.
//! RFC 5246 §5, RFC 2104 §2.
const std = @import("std");
const testing = std.testing;
const hmac = @import("../hmac.zig");
const suite = @import("suite.zig");

pub fn derive(
    hash: suite.Hash,
    secret: []const u8,
    label: []const u8,
    seed1: []const u8,
    seed2: []const u8,
    out: []u8,
) void {
    switch (hash) {
        .sha256 => pHash(suite.hashType(.sha256), secret, label, seed1, seed2, out),
        .sha384 => pHash(suite.hashType(.sha384), secret, label, seed1, seed2, out),
    }
}

fn pHash(
    comptime H: type,
    secret: []const u8,
    label: []const u8,
    seed1: []const u8,
    seed2: []const u8,
    out: []u8,
) void {
    std.debug.assert(out.len > 0);
    const Mac = hmac.Hmac(H);
    var keyed: Mac = .init(secret);
    defer keyed.secureZero();

    var a: [Mac.mac_length]u8 = undefined;
    defer std.crypto.secureZero(u8, &a);
    keyed.mac(&a, .{ label, seed1, seed2 });
    var written: usize = 0;
    while (written < out.len) {
        var block: [Mac.mac_length]u8 = undefined;
        defer std.crypto.secureZero(u8, &block);
        keyed.mac(&block, .{ &a, label, seed1, seed2 });
        const take = @min(block.len, out.len - written);
        @memcpy(out[written..][0..take], block[0..take]);
        written += take;
        keyed.mac(&a, .{&a});
    }
}

fn hex(comptime s: []const u8) [s.len / 2]u8 {
    var out: [s.len / 2]u8 = undefined;
    _ = std.fmt.hexToBytes(&out, s) catch unreachable;
    return out;
}

// RFC 5246 §5 — the TLS 1.2 PRF known answer circulated on the IETF TLS
// list, with a seed split into two parts to exercise the join.
test "TLS 1.2 PRF matches the published SHA-256 vector" {
    var out: [100]u8 = undefined;
    derive(
        .sha256,
        &hex("9bbe436ba940f017b17652849a71db35"),
        "test label",
        &hex("a0ba9f936cda311827a6f796ffd5198c"),
        "",
        &out,
    );
    try testing.expectEqualSlices(
        u8,
        &hex("e3f229ba727be17b8d122620557cd453c2aab21d07c3d495329b52d4e61edb5a6b301791e90d35c9c9a46b4e14baf9af0fa022f7077def17abfd3797c0564bab4fbc91666e9def9b97fce34f796789baa48082d122ee42c5a72e5a5110fff70187347b66"),
        &out,
    );
}

// RFC 5246 §5 — lengths spanning HMAC block boundaries, plus the two values
// the handshake derives: 12-byte verify_data and 48-byte master secret.
test "TLS 1.2 PRF spans block boundaries for both suite hashes" {
    const secret: [16]u8 = hex("9bbe436ba940f017b17652849a71db35");
    const seed1: [32]u8 = @splat(0xa0);
    const seed2: [32]u8 = @splat(0x5b);
    for ([_]usize{ 1, 12, 31, 32, 33, 48, 72, 100, 136 }) |len| {
        var first: [136]u8 = undefined;
        var second: [136]u8 = undefined;
        derive(.sha256, &secret, "key expansion", &seed1, &seed2, first[0..len]);
        derive(.sha384, &secret, "master secret", &seed1, &seed2, second[0..len]);
        var reference256: [136]u8 = undefined;
        var reference384: [136]u8 = undefined;
        reference(std.crypto.auth.hmac.sha2.HmacSha256, &secret, "key expansion", &seed1, &seed2, reference256[0..len]);
        reference(std.crypto.auth.hmac.sha2.HmacSha384, &secret, "master secret", &seed1, &seed2, reference384[0..len]);
        try testing.expectEqualSlices(u8, reference256[0..len], first[0..len]);
        try testing.expectEqualSlices(u8, reference384[0..len], second[0..len]);
    }
}

fn reference(
    comptime Mac: type,
    secret: []const u8,
    label: []const u8,
    seed1: []const u8,
    seed2: []const u8,
    out: []u8,
) void {
    var a: [Mac.mac_length]u8 = undefined;
    var seed_msg: [512]u8 = undefined;
    @memcpy(seed_msg[0..label.len], label);
    @memcpy(seed_msg[label.len..][0..seed1.len], seed1);
    @memcpy(seed_msg[label.len + seed1.len ..][0..seed2.len], seed2);
    Mac.create(&a, seed_msg[0 .. label.len + seed1.len + seed2.len], secret);
    var written: usize = 0;
    while (written < out.len) {
        var msg: [512 + Mac.mac_length]u8 = undefined;
        @memcpy(msg[0..Mac.mac_length], &a);
        @memcpy(msg[Mac.mac_length..][0 .. label.len + seed1.len + seed2.len], seed_msg[0 .. label.len + seed1.len + seed2.len]);
        var block: [Mac.mac_length]u8 = undefined;
        Mac.create(&block, msg[0 .. Mac.mac_length + label.len + seed1.len + seed2.len], secret);
        const take = @min(block.len, out.len - written);
        @memcpy(out[written..][0..take], block[0..take]);
        written += take;
        Mac.create(&a, &a, secret);
    }
}
