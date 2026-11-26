//! The fixed and extendable hashes XSH's `hash` module exposes. Every
//! implementation is the pinned std.crypto one except SM3, which is the
//! unmodified deatil/zig-sm3 snapshot beside this file.

const std = @import("std");
const testing = std.testing;

const crypto = std.crypto.hash;

pub const SM3 = @import("sm3.zig").SM3;

pub const Algorithm = enum {
    md5,
    sha1,
    sha224,
    sha256,
    sha384,
    sha512,
    sha3_224,
    sha3_256,
    sha3_384,
    sha3_512,
    shake128,
    shake256,
    blake2b,
    blake3,
    sm3,

    /// The length of a fixed-output digest. XOFs have no fixed length: their
    /// caller chooses it, so they return null here.
    pub fn fixedLength(self: Algorithm) ?usize {
        return switch (self) {
            .md5 => crypto.Md5.digest_length,
            .sha1 => crypto.Sha1.digest_length,
            .sha224 => crypto.sha2.Sha224.digest_length,
            .sha256 => crypto.sha2.Sha256.digest_length,
            .sha384 => crypto.sha2.Sha384.digest_length,
            .sha512 => crypto.sha2.Sha512.digest_length,
            .sha3_224 => crypto.sha3.Sha3_224.digest_length,
            .sha3_256 => crypto.sha3.Sha3_256.digest_length,
            .sha3_384 => crypto.sha3.Sha3_384.digest_length,
            .sha3_512 => crypto.sha3.Sha3_512.digest_length,
            .blake2b => crypto.blake2.Blake2b512.digest_length,
            .blake3 => 32,
            .sm3 => SM3.digest_length,
            .shake128, .shake256 => null,
        };
    }
};

fn fixed(comptime H: type, input: []const u8, out: []u8) void {
    var digest: [H.digest_length]u8 = undefined;
    H.hash(input, &digest, .{});
    @memcpy(out[0..H.digest_length], &digest);
}

/// Write the digest into `out`. A fixed-output algorithm needs at least its
/// `fixedLength` bytes; an XOF fills exactly `out.len` bytes. Assume `out` is
/// large enough for any fixed output.
pub fn hash(algorithm: Algorithm, input: []const u8, out: []u8) void {
    if (algorithm.fixedLength()) |length| std.debug.assert(out.len >= length);
    switch (algorithm) {
        .md5 => fixed(crypto.Md5, input, out),
        .sha1 => fixed(crypto.Sha1, input, out),
        .sha224 => fixed(crypto.sha2.Sha224, input, out),
        .sha256 => fixed(crypto.sha2.Sha256, input, out),
        .sha384 => fixed(crypto.sha2.Sha384, input, out),
        .sha512 => fixed(crypto.sha2.Sha512, input, out),
        .sha3_224 => fixed(crypto.sha3.Sha3_224, input, out),
        .sha3_256 => fixed(crypto.sha3.Sha3_256, input, out),
        .sha3_384 => fixed(crypto.sha3.Sha3_384, input, out),
        .sha3_512 => fixed(crypto.sha3.Sha3_512, input, out),
        .shake128 => crypto.sha3.Shake128.hash(input, out, .{}),
        .shake256 => crypto.sha3.Shake256.hash(input, out, .{}),
        .blake2b => fixed(crypto.blake2.Blake2b512, input, out),
        .blake3 => crypto.Blake3.hash(input, out[0..32], .{}),
        .sm3 => fixed(SM3, input, out),
    }
}

/// Allocate and return the digest with `allocator`; the caller owns the
/// result. `length` is the XOF output length in bytes and is ignored for
/// fixed-output algorithms.
pub fn hashAlloc(
    allocator: std.mem.Allocator,
    algorithm: Algorithm,
    input: []const u8,
    length: usize,
) ![]u8 {
    const out_len = algorithm.fixedLength() orelse length;
    const out = try allocator.alloc(u8, out_len);
    errdefer allocator.free(out);
    hash(algorithm, input, out);
    return out;
}

pub fn hexLower(allocator: std.mem.Allocator, bytes: []const u8) ![]u8 {
    const out = try allocator.alloc(u8, bytes.len * 2);
    const digits = "0123456789abcdef";
    for (bytes, 0..) |byte, i| {
        out[i * 2] = digits[byte >> 4];
        out[i * 2 + 1] = digits[byte & 0xf];
    }
    return out;
}

fn expectDigest(algorithm: Algorithm, input: []const u8, expected: []const u8) !void {
    const out = try hashAlloc(testing.allocator, algorithm, input, expected.len / 2);
    defer testing.allocator.free(out);
    const hex = try hexLower(testing.allocator, out);
    defer testing.allocator.free(hex);
    try testing.expectEqualStrings(expected, hex);
}

test "published fixed-digest vectors" {
    try expectDigest(.md5, "abc", "900150983cd24fb0d6963f7d28e17f72");
    try expectDigest(.sha1, "abc", "a9993e364706816aba3e25717850c26c9cd0d89d");
    try expectDigest(.sha224, "abc", "23097d223405d8228642a477bda255b32aadbce4bda0b3f7e36c9da7");
    try expectDigest(.sha256, "abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    try expectDigest(.sha384, "abc", "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7");
    try expectDigest(.sha512, "abc", "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f");
    try expectDigest(.sha3_224, "abc", "e642824c3f8cf24ad09234ee7d3c766fc9a3a5168d0c94ad73b46fdf");
    try expectDigest(.sha3_256, "abc", "3a985da74fe225b2045c172d6bd390bd855f086e3e9d525b46bfe24511431532");
    try expectDigest(.sha3_384, "abc", "ec01498288516fc926459f58e2c6ad8df9b473cb0fc08c2596da7cf0e49be4b298d88cea927ac7f539f1edf228376d25");
    try expectDigest(.sha3_512, "abc", "b751850b1a57168a5693cd924b6b096e08f621827444f70d884f5d0240d2712e10e116e9192af3c91a7ec57647e3934057340b4cf408d5a56592f8274eec53f0");
    try expectDigest(.blake2b, "abc", "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d17d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923");
    try expectDigest(.blake3, "abc", "6437b3ac38465133ffb63b75273a8db548c558465d79db03fd359c6cd5bd9d85");
    try expectDigest(.sm3, "abc", "66c7f0f462eeedd9d1f2d46bdc10e4e24167c4875cf2f7a2297da02b8f4ba8e0");
}

test "published extendable-output vectors" {
    try expectDigest(.shake128, "abc", "5881092dd818bf5cf8a3ddb793fbcba74097d5c526a6d35f97b83351940f2cc8");
    try expectDigest(.shake256, "abc", "483366601360a8771c6863080cc4114d8db44530f8f1e1ee4f94ea37e78b5739d5a15bef186a5386c75744c0527e1faa9f8726e462a12a4feb06bd8801e751e4");
}
