//! ML-DSA-65 signing and verification. Signing is stateless over a 32-byte
//! seed; verification uses the public key derived from the same seed.

const std = @import("std");
const testingx = @import("testingx");
const crypto = @import("crypto");

const seed: [crypto.mldsa.seed_len]u8 = @splat(0x42);
const message = "crypto bench ML-DSA";
const max_signature = 4627;

pub fn benchmarkMlDsa65Sign(b: *testingx.B) !void {
    if (!crypto.mldsa.supportsSign(.mldsa65)) return;

    var out: [max_signature]u8 = undefined;
    var sink: usize = 0;
    defer b.keepAlive(sink);
    while (try b.loop()) {
        const signature = try crypto.mldsa.sign(.mldsa65, &seed, message, &out);
        sink +%= signature[0];
    }
}

pub fn benchmarkMlDsa65Verify(b: *testingx.B) !void {
    if (!crypto.mldsa.supports(.mldsa65)) return;

    const Mldsa = std.crypto.sign.mldsa.MLDSA65;
    const keypair = try Mldsa.KeyPair.generateDeterministic(seed);
    const public_key = keypair.public_key.toBytes();

    var out: [max_signature]u8 = undefined;
    const signature = try crypto.mldsa.sign(.mldsa65, &seed, message, &out);

    var sink: usize = 0;
    defer b.keepAlive(sink);
    while (try b.loop()) {
        try crypto.mldsa.verify(.mldsa65, &public_key, message, signature);
        sink +%= public_key[0];
    }
}
