//! Independent native/OpenSSL ML-KEM differential (#199).
const std = @import("std");
const crypto = std.crypto;
const mem = std.mem;
const testing = std.testing;

const backend = @import("../backend.zig");
const backend_native = @import("native.zig");
const c_openssl = @import("../c_openssl.zig");
const c = c_openssl.openssl;
const MlKem768 = crypto.kem.ml_kem.MLKem768;
const MlKem1024 = crypto.kem.ml_kem.MLKem1024;

/// OpenSSL imports the exact expanded FIPS 203 decapsulation key that std
/// derives from the native seed. The comparison therefore shares one key pair.
fn opensslKeyFromNativeSeed(
    comptime Kem: type,
    comptime name: [*:0]const u8,
    seed: *const [Kem.seed_length]u8,
) !backend.kem.KemKey {
    var keypair = try Kem.KeyPair.generateDeterministic(seed.*);
    defer crypto.secureZero(u8, mem.asBytes(&keypair));
    var encoded = keypair.secret_key.toBytes();
    defer crypto.secureZero(u8, &encoded);
    return c.EVP_PKEY_new_raw_private_key_ex(
        null,
        name,
        null,
        &encoded,
        encoded.len,
    ) orelse error.LibcryptoFailed;
}

fn expectNativeDifferential(
    comptime Kem: type,
    comptime name: [*:0]const u8,
    comptime set: backend.ParameterSet,
    seed: *const [Kem.seed_length]u8,
) !void {
    var native_key = try backend_native.kemKeygenFromSeed(set, seed);
    defer crypto.secureZero(u8, mem.asBytes(&native_key));
    var native_public_buf: [Kem.PublicKey.encoded_length]u8 = undefined;
    const native_public = try backend_native.kemPublic(&native_key, &native_public_buf);

    var linked_key = try opensslKeyFromNativeSeed(Kem, name, seed);
    defer backend.kem.freeKey(&linked_key);
    var linked_public_buf: [Kem.PublicKey.encoded_length]u8 = undefined;
    const linked_public = try backend.kem.kemPublic(&linked_key, &linked_public_buf);
    try testing.expectEqualSlices(u8, native_public, linked_public);

    var linked_peer: backend.kem.KemPeerKey = undefined;
    try backend.kem.kemLoadPublic(set, native_public, &linked_peer);
    defer backend.kem.freeKey(&linked_peer);
    var linked_ciphertext: [Kem.ciphertext_length]u8 = undefined;
    var linked_server_secret: [Kem.shared_length]u8 = undefined;
    defer crypto.secureZero(u8, &linked_server_secret);
    const linked_server = try backend.kem.kemEncapsulate(
        set,
        &linked_peer,
        &linked_ciphertext,
        &linked_server_secret,
    );

    var native_client_secret: [Kem.shared_length]u8 = undefined;
    defer crypto.secureZero(u8, &native_client_secret);
    _ = try backend_native.kemDecapsulate(
        set,
        &native_key,
        linked_server.ciphertext,
        &native_client_secret,
    );
    var linked_client_secret: [Kem.shared_length]u8 = undefined;
    defer crypto.secureZero(u8, &linked_client_secret);
    _ = try backend.kem.kemDecapsulate(
        set,
        &linked_key,
        linked_server.ciphertext,
        &linked_client_secret,
    );
    try testing.expectEqualSlices(u8, linked_server.secret, &native_client_secret);
    try testing.expectEqualSlices(u8, linked_server.secret, &linked_client_secret);

    var native_peer: backend_native.KemPeerKey = undefined;
    try backend_native.kemLoadPublic(set, linked_public, &native_peer);
    var native_ciphertext: [Kem.ciphertext_length]u8 = undefined;
    var native_server_secret: [Kem.shared_length]u8 = undefined;
    defer crypto.secureZero(u8, &native_server_secret);
    const native_server = try backend_native.kemEncapsulate(
        set,
        &native_peer,
        &native_ciphertext,
        &native_server_secret,
    );
    var linked_native_client_secret: [Kem.shared_length]u8 = undefined;
    defer crypto.secureZero(u8, &linked_native_client_secret);
    _ = try backend.kem.kemDecapsulate(
        set,
        &linked_key,
        native_server.ciphertext,
        &linked_native_client_secret,
    );
    try testing.expectEqualSlices(u8, native_server.secret, &linked_native_client_secret);
}

// FIPS 203 §7 — two fixed seeds produce identical public keys and ML-KEM
// secrets on std and OpenSSL. Encapsulation runs in both backend directions.
test "backend.native differential: ML-KEM secrets match libcrypto in both roles" {
    if (comptime c_openssl.family != .openssl) return error.SkipZigTest;
    var prng: std.Random.DefaultPrng = .init(0x199303);
    for (0..2) |_| {
        var seed768: [MlKem768.seed_length]u8 = undefined;
        defer crypto.secureZero(u8, &seed768);
        prng.random().bytes(&seed768);
        try expectNativeDifferential(MlKem768, "ML-KEM-768", .mlkem768, &seed768);

        var seed1024: [MlKem1024.seed_length]u8 = undefined;
        defer crypto.secureZero(u8, &seed1024);
        prng.random().bytes(&seed1024);
        try expectNativeDifferential(MlKem1024, "ML-KEM-1024", .mlkem1024, &seed1024);
    }
}
