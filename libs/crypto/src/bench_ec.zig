//! X25519, P-256 ECDH, and ECDSA P-256. Keys are created once; the loop
//! measures the scalar operation.

const testingx = @import("testingx");
const crypto = @import("crypto");

const alice_secret: [32]u8 = @splat(0x11);
const bob_secret: [32]u8 = @splat(0x22);
const message = "crypto bench ECDSA";

pub fn benchmarkX25519SharedSecret(b: *testingx.B) !void {
    var alice = try crypto.x25519.privateKeyFromSecret(&alice_secret);
    defer crypto.x25519.freeKey(&alice);

    var bob = try crypto.x25519.privateKeyFromSecret(&bob_secret);
    defer crypto.x25519.freeKey(&bob);
    const bob_public_bytes = try crypto.x25519.rawPublicKeyFromPrivate(&bob);
    var bob_public = try crypto.x25519.publicKeyFromRaw(&bob_public_bytes);
    defer crypto.x25519.freeKey(&bob_public);

    var out: [32]u8 = undefined;
    var sink: usize = 0;
    defer b.keepAlive(sink);
    while (try b.loop()) {
        try crypto.x25519.sharedSecretDerive(&alice, &bob_public, &out);
        sink +%= out[0];
    }
}

pub fn benchmarkP256Ecdh(b: *testingx.B) !void {
    var alice = try crypto.p256.ecdhKeyFromSecret(&alice_secret);
    defer crypto.p256.freeKey(&alice);

    const bob_public_bytes = try crypto.p256.publicFromSecret(&bob_secret);
    var bob_public = try crypto.p256.publicKeyFromRaw(&bob_public_bytes);
    defer crypto.p256.freeKey(&bob_public);

    var out: [32]u8 = undefined;
    var sink: usize = 0;
    defer b.keepAlive(sink);
    while (try b.loop()) {
        try crypto.p256.sharedSecretDerive(alice, bob_public, &out);
        sink +%= out[0];
    }
}

pub fn benchmarkEcdsaP256Sign(b: *testingx.B) !void {
    var scalar: [32]u8 = @splat(0);
    scalar[31] = 1;
    var key = try crypto.sign.privateKeyFromP256Scalar(&scalar);
    defer crypto.sign.freeKey(&key);

    var out: [72]u8 = undefined;
    var sink: usize = 0;
    defer b.keepAlive(sink);
    while (try b.loop()) {
        const signature = try crypto.sign.sign(
            key,
            .ecdsa_p256_sha256,
            message,
            &out,
            .deterministic,
        );
        sink +%= signature[0];
    }
}
