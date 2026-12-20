//! Crypto provider selection.
//!
//! The default `native` backend selects pure-Zig primitives and does not import
//! the facade. `auto` detects the libcrypto family from its headers.
const std = @import("std");
const testing = std.testing;
const assert = std.debug.assert;
const build_options = @import("build_options");

pub const native_selected = build_options.crypto == .native;
// ziglint-ignore: Z028 — native must not resolve the libcrypto module import.
const c_openssl = if (native_selected) struct {} else @import("c_openssl.zig");

pub const ParameterSet = @import("mlkem_parameters.zig").ParameterSet;
const MldsaParameterSet = @import("mldsa_parameters.zig").ParameterSet;
pub const AeadAlgorithm = @import("types.zig").AeadAlgorithm;
pub const CurveId = @import("types.zig").CurveId;
pub const SignatureAlgorithm = @import("types.zig").SignatureAlgorithm;
const backend_native = @import("backend/native.zig");
// ziglint-ignore: Z028 — native must not import any libcrypto backend.
const backend_aws_lc = if (native_selected) struct {} else @import("backend/aws_lc.zig");
// ziglint-ignore: Z028 — native must not import any libcrypto backend.
const backend_boringssl = if (native_selected) struct {} else @import("backend/boringssl.zig");
// ziglint-ignore: Z028 — native must not import any libcrypto backend.
const backend_openssl = if (native_selected) struct {} else @import("backend/openssl.zig");

/// Libcrypto uses runtime dispatch (#138). The default native backend uses
/// std's compile-time-selected SHA-256 and SHA-384 implementation.
// ziglint-ignore: Z028 — the non-native arm owns the libcrypto SHA import.
pub const sha2 = if (native_selected) backend_native.sha2 else @import("sha2.zig");

pub const Backend = enum {
    native,
    openssl,
    @"aws-lc",
    boringssl,
    @"openssl-approved",
    @"aws-lc-approved",
};

/// Native selection wins without reading libcrypto headers. Auto and
/// explicit libcrypto selections resolve against the selected header family.
pub const active: Backend = if (native_selected)
    (if (approved_only)
        @compileError("-Dcrypto-approved-only=true is unsupported with native")
    else
        .native)
else
    activeLibcrypto();

fn activeLibcrypto() Backend {
    const detected: Backend = switch (c_openssl.family) {
        .openssl => if (approved_only) .@"openssl-approved" else .openssl,
        .@"aws-lc" => if (approved_only) .@"aws-lc-approved" else .@"aws-lc",
        .boringssl => if (approved_only)
            @compileError("-Dcrypto-approved-only=true is unsupported with BoringSSL")
        else
            .boringssl,
    };
    if (build_options.crypto != .auto) {
        const requested: Backend = switch (build_options.crypto) {
            .openssl => .openssl,
            .@"aws-lc" => .@"aws-lc",
            .boringssl => .boringssl,
            .auto, .native => unreachable,
        };
        const detected_family: Backend = switch (detected) {
            .openssl, .@"openssl-approved" => .openssl,
            .@"aws-lc", .@"aws-lc-approved" => .@"aws-lc",
            .boringssl => .boringssl,
            .native => unreachable,
        };
        if (requested != detected_family) {
            @compileError("-Dcrypto=" ++ @tagName(requested) ++
                " does not match the selected libcrypto headers");
        }
    }
    return detected;
}

/// True when the build restricts negotiation to approved algorithms.
///
/// This is an algorithm-policy switch, not a validation claim. tls is not a
/// FIPS 140-3 validated module: signature verification, the TLS key schedule,
/// all randomness, and on OpenSSL the transcript hash and EC key construction
/// run outside the linked module. `PRODUCTION_READINESS.md` lists the split.
pub const approved_only: bool = build_options.crypto_approved_only;

/// The one module the facades below read through. Selection is a build-time
/// fact, so this is a single binding rather than per-primitive tables.
const Impl = switch (active) {
    .native => backend_native,
    .openssl, .@"openssl-approved" => backend_openssl,
    .@"aws-lc", .@"aws-lc-approved" => backend_aws_lc,
    .boringssl => backend_boringssl,
};

/// The KEM module itself, exported as `crypto.kem`.
pub const kem = Impl;

pub fn supportsAlg(algorithm: AeadAlgorithm) bool {
    return Impl.supportsAlg(algorithm);
}

pub fn supportsCurve(curve: CurveId) bool {
    return switch (curve) {
        .x25519 => Impl.supportsCurve(curve),
        .p256 => Impl.supportsCurve(curve),
        .p384 => Impl.supportsCurve(curve),
    };
}

pub fn supportsScheme(scheme: SignatureAlgorithm) bool {
    return Impl.supportsScheme(scheme);
}

pub fn supportsParameterSet(parameter_set: ParameterSet) bool {
    return Impl.supportsParameterSet(parameter_set);
}

pub const x25519 = struct {
    pub const Error = Impl.Error;
    pub const pkey = Impl.x25519_pkey;

    pub inline fn privateKeyFromSecret(secret: *const [32]u8) Error!pkey {
        return Impl.privateKeyFromSecret(secret);
    }

    pub inline fn publicKeyFromRaw(public_key: *const [32]u8) Error!pkey {
        return Impl.publicKeyFromRaw(public_key);
    }

    pub inline fn rawPublicKeyFromPrivate(key: *const pkey) Error![32]u8 {
        return Impl.rawPublicKeyFromPrivate(key);
    }

    pub inline fn sharedSecretDerive(
        ours: *const pkey,
        peer: *const pkey,
        out: *[32]u8,
    ) Error!void {
        return Impl.sharedSecretDerive(ours, peer, out);
    }

    pub inline fn freeKey(key: *pkey) void {
        Impl.x25519FreeKey(key);
    }
};

pub const p256 = struct {
    pub const Error = Impl.Error;
    /// A libcrypto pointer or an inline native key, depending on the backend.
    pub const pkey = Impl.EcKey;

    pub inline fn privateKeyFromSecret(secret: *const [32]u8) Error!pkey {
        return Impl.p256PrivateKeyFromSecret(secret);
    }

    pub inline fn publicKeyFromRaw(public_key: *const [65]u8) Error!pkey {
        return Impl.p256PublicKeyFromRaw(public_key);
    }

    pub inline fn rawPublicKeyFromPrivate(key: pkey) Error![65]u8 {
        return Impl.p256RawPublicKeyFromPrivate(key);
    }

    /// One fixed-base multiplication, SEC1-encoded (#134).
    pub inline fn publicFromSecret(secret: *const [32]u8) Error![65]u8 {
        return Impl.p256PublicFromSecret(secret);
    }

    /// The scalar alone, for ECDH (#134).
    pub inline fn ecdhKeyFromSecret(secret: *const [32]u8) Error!pkey {
        return Impl.p256EcdhKeyFromSecret(secret);
    }

    pub inline fn sharedSecretDerive(ours: pkey, peer: pkey, out: *[32]u8) Error!void {
        return Impl.p256SharedSecretDerive(ours, peer, out);
    }

    pub inline fn freeKey(key: *pkey) void {
        Impl.freeEcKey(key);
    }
};

pub const p384 = struct {
    pub const Error = Impl.Error;
    /// A libcrypto pointer or an inline native key, depending on the backend.
    pub const pkey = Impl.EcKey;

    pub inline fn privateKeyFromSecret(secret: *const [48]u8) Error!pkey {
        return Impl.p384PrivateKeyFromSecret(secret);
    }

    pub inline fn publicKeyFromRaw(public_key: *const [97]u8) Error!pkey {
        return Impl.p384PublicKeyFromRaw(public_key);
    }

    pub inline fn rawPublicKeyFromPrivate(key: pkey) Error![97]u8 {
        return Impl.p384RawPublicKeyFromPrivate(key);
    }

    pub inline fn sharedSecretDerive(ours: pkey, peer: pkey, out: *[48]u8) Error!void {
        return Impl.p384SharedSecretDerive(ours, peer, out);
    }

    pub inline fn freeKey(key: *pkey) void {
        Impl.freeEcKey(key);
    }
};

fn slicesOverlap(a: []const u8, b: []const u8) bool {
    if (a.len == 0 or b.len == 0) return false;
    const a_start = @intFromPtr(a.ptr);
    const b_start = @intFromPtr(b.ptr);
    return a_start < b_start + b.len and b_start < a_start + a.len;
}

pub const aead = struct {
    pub const Error = Impl.AeadError || error{InputAliasesOutput};
    pub const Context = Impl.AeadContext;
    pub const tag_len = Impl.aead_tag_len;
    pub const nonce_len = Impl.aead_nonce_len;

    pub inline fn init(suite: AeadAlgorithm, key_bytes: []const u8) Error!Context {
        return Impl.aeadInit(suite, key_bytes);
    }

    pub inline fn deinit(ctx: *Context) void {
        Impl.aeadDeinit(ctx);
        ctx.* = undefined;
    }

    pub inline fn encrypt(
        ctx: *Context,
        ciphertext: []u8,
        tag: *[tag_len]u8,
        plaintext: []const u8,
        ad: []const u8,
        npub: *const [nonce_len]u8,
    ) Error!void {
        return Impl.aeadEncrypt(ctx, ciphertext, tag, plaintext, ad, npub);
    }

    pub inline fn decrypt(
        ctx: *Context,
        plaintext: []u8,
        ciphertext: []const u8,
        tag: *const [tag_len]u8,
        ad: []const u8,
        npub: *const [nonce_len]u8,
    ) Error!void {
        if (plaintext.ptr != ciphertext.ptr and slicesOverlap(plaintext, ciphertext))
            return error.InputAliasesOutput;
        return Impl.aeadDecrypt(ctx, plaintext, ciphertext, tag, ad, npub);
    }
};

pub const sign = struct {
    pub const RsaPssSha256 = backend_native.RsaPssSha256;
    pub const Error = Impl.SignatureError;
    /// A private key loaded from a file or from raw scalar bytes, minus what
    /// only one backend can name (#218). `signature.PrivateKey.fromPemAuto`
    /// adds its own `UnsupportedKeyScheme` on top.
    pub const LoadError = if (native_selected)
        backend_native.KeyLoadError
    else
        Impl.SignatureError;
    /// `privateKeyFromP256Scalar` only: native can name an out-of-range scalar,
    /// and libcrypto reports the same input as a provider failure (#88).
    pub const ScalarKeyError = if (native_selected)
        backend_native.ScalarKeyError
    else
        Impl.SignatureError;
    pub const SignError = Impl.SignError;
    pub const NonceMode = Impl.NonceMode;

    /// A libcrypto pointer or an inline native key, depending on the backend.
    pub const pkey = Impl.EcKey;
    pub inline fn privateKeyFromDer(der: []const u8) LoadError!pkey {
        return Impl.privateKeyFromDer(der);
    }

    pub inline fn privateKeyFromPem(pem: []const u8) LoadError!pkey {
        return Impl.privateKeyFromPem(pem);
    }

    pub const KeySchemeError = Impl.KeySchemeError;

    pub inline fn keyScheme(key: pkey) KeySchemeError!SignatureAlgorithm {
        return Impl.keyScheme(key);
    }

    pub inline fn privateKeyPairsWithCertificate(
        key: pkey,
        leaf_cert_der: []const u8,
    ) error{InvalidEncoding}!bool {
        return Impl.privateKeyPairsWithCertificate(key, leaf_cert_der);
    }

    pub inline fn privateKeyFromP256Scalar(scalar: *const [32]u8) ScalarKeyError!pkey {
        return Impl.privateKeyFromP256Scalar(scalar);
    }

    pub inline fn freeKey(key: *pkey) void {
        Impl.freeEcKey(key);
    }

    pub inline fn sign(
        key: pkey,
        scheme: SignatureAlgorithm,
        msg: []const u8,
        out: []u8,
        nonce_mode: NonceMode,
    ) SignError![]const u8 {
        return Impl.signatureSign(key, scheme, msg, out, nonce_mode);
    }
};

/// FIPS 204 ML-DSA verification over raw public-key bytes.
///
/// One stateless call: no key handle crosses this seam, and the backend frees
/// its `EVP_PKEY` and `EVP_MD_CTX` inside the call. Every set is pure ML-DSA
/// with the empty FIPS 204 context, so there is no context parameter.
pub const mldsa = struct {
    pub const ParameterSet = MldsaParameterSet;

    /// FIPS 204 §3.2 — every parameter set takes a 32-byte private seed.
    pub const seed_len = 32;

    pub const VerifyError = error{
        InvalidEncoding,
        SignatureVerificationFailed,
        LibcryptoFailed,
    };

    pub const SignError = error{
        BufferTooShort,
        LibcryptoFailed,
    };

    /// Comptime-known. False when the selected headers lack the symbols.
    pub inline fn supports(parameter_set: MldsaParameterSet) bool {
        return Impl.mldsaSupports(parameter_set);
    }

    /// Comptime-known. False when the selected headers lack the signing
    /// loader or its seed parameter.
    pub inline fn supportsSign(parameter_set: MldsaParameterSet) bool {
        return Impl.mldsaSignSupports(parameter_set);
    }

    /// FIPS 204 ML-DSA.Sign, pure mode, empty context string.
    /// `seed` is the 32-byte FIPS 204 private seed. Every backend hedges:
    /// libcrypto uses the provider RNG and native draws from the entropy
    /// seam, so signatures are interoperable but not byte-identical across
    /// calls or backends. The signature length is checked here before any
    /// backend call; the returned slice is exactly `signatureLen(parameter_set)`.
    pub fn sign(
        parameter_set: MldsaParameterSet,
        seed: *const [seed_len]u8,
        message: []const u8,
        out: []u8,
    ) SignError![]const u8 {
        const signature_len = @as(usize, parameter_set.signatureLen());
        if (out.len < signature_len) return error.BufferTooShort;
        return Impl.mldsaSign(parameter_set, seed, message, out[0..signature_len]);
    }

    /// FIPS 204 ML-DSA.Verify, pure mode, empty context string.
    /// The two encoded lengths are checked here before any backend call, so a
    /// backend never sees an input that cannot name a FIPS 204 encoding.
    pub fn verify(
        parameter_set: MldsaParameterSet,
        public_key: []const u8,
        message: []const u8,
        signature: []const u8,
    ) VerifyError!void {
        if (public_key.len != @as(usize, parameter_set.publicKeyLen()) or
            signature.len != @as(usize, parameter_set.signatureLen()))
            return error.InvalidEncoding;
        return Impl.mldsaVerify(parameter_set, public_key, message, signature);
    }
};

// docs/research/PROVIDER_INTERFACE.md §1 — the selected headers identify the
// libcrypto family. The explicit FIPS option narrows OpenSSL or AWS-LC to its
// FIPS capability identity without changing the linked library.
test "active backend matches the crypto option and selected libcrypto headers" {
    if (comptime native_selected) {
        try testing.expectEqual(Backend.native, active);
    } else {
        switch (c_openssl.family) {
            .openssl => try testing.expect(active == .openssl or active == .@"openssl-approved"),
            .@"aws-lc" => try testing.expect(active == .@"aws-lc" or active == .@"aws-lc-approved"),
            .boringssl => try testing.expectEqual(Backend.boringssl, active),
        }
    }

    // Field names remain stable public metadata values.
    try testing.expectEqualStrings("native", @tagName(@as(@TypeOf(active), .native)));
    try testing.expectEqualStrings("openssl", @tagName(@as(@TypeOf(active), .openssl)));
    try testing.expectEqualStrings("aws-lc", @tagName(@as(@TypeOf(active), .@"aws-lc")));
    try testing.expectEqualStrings("boringssl", @tagName(@as(@TypeOf(active), .boringssl)));
    try testing.expectEqualStrings(
        "openssl-approved",
        @tagName(@as(@TypeOf(active), .@"openssl-approved")),
    );
    try testing.expectEqualStrings(
        "aws-lc-approved",
        @tagName(@as(@TypeOf(active), .@"aws-lc-approved")),
    );
}

// The AWS-LC and BoringSSL X25519 paths use their flat curve25519 API with a
// value handle; keep it from silently regressing to the OpenSSL EVP_PKEY
// pointer shape.
test "x25519 handle shape matches active backend" {
    const evp_pointer_size = @sizeOf(*anyopaque);
    switch (active) {
        .openssl, .@"openssl-approved" => try testing.expectEqual(
            evp_pointer_size,
            @sizeOf(x25519.pkey),
        ),
        .native, .@"aws-lc", .@"aws-lc-approved", .boringssl => {
            try testing.expect(@sizeOf(x25519.pkey) > evp_pointer_size);
        },
    }
}

test "aead context shape matches active backend" {
    if (comptime native_selected) {
        try testing.expectEqual(@sizeOf(backend_native.AeadContext), @sizeOf(aead.Context));
        return;
    }
    switch (active) {
        .openssl, .@"openssl-approved" => try testing.expectEqual(
            @sizeOf(backend_openssl.AeadContext),
            @sizeOf(aead.Context),
        ),
        .@"aws-lc", .@"aws-lc-approved", .boringssl => try testing.expect(
            @sizeOf(aead.Context) != @sizeOf(backend_openssl.AeadContext),
        ),
        .native => unreachable,
    }
}

test "aws-lc aead deinit clears inline context" {
    if (comptime native_selected) return error.SkipZigTest;
    if (active != .@"aws-lc" and active != .@"aws-lc-approved") return error.SkipZigTest;

    const key: [16]u8 = @splat(0xab);
    var ctx = try backend_aws_lc.aeadInit(.aes_128_gcm, &key);
    backend_aws_lc.aeadDeinit(&ctx);

    for (std.mem.asBytes(&ctx)) |byte| try testing.expectEqual(@as(u8, 0), byte);
}

test "primitive availability follows the active provider" {
    const key: [32]u8 = @splat(0xab);
    for (std.enums.values(AeadAlgorithm)) |algorithm| {
        try testing.expectEqual(
            !approved_only or algorithm != .chacha20_poly1305,
            supportsAlg(algorithm),
        );
        if (supportsAlg(algorithm)) {
            var ctx = try aead.init(algorithm, key[0..algorithm.keyLen()]);
            defer aead.deinit(&ctx);
        }
    }
    for (std.enums.values(CurveId)) |curve| {
        try testing.expectEqual(!approved_only or curve != .x25519, supportsCurve(curve));
    }
    for (std.enums.values(SignatureAlgorithm)) |scheme| {
        const expected = switch (scheme) {
            .ecdsa_p256_sha256, .ecdsa_p384_sha384 => true,
            .rsa_pss_sha256, .rsa_pss_sha384, .rsa_pss_sha512 => active != .native,
            else => false,
        };
        try testing.expectEqual(expected, supportsScheme(scheme));
    }
    for (std.enums.values(ParameterSet)) |parameter_set| {
        // Both sets are implemented on every backend.
        try testing.expect(supportsParameterSet(parameter_set));
    }
}
