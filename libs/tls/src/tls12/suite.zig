//! TLS 1.2 cipher suites and their primitives.
//!
//! Only ECDHE key exchange with an AEAD is registered. Static RSA key
//! exchange, CBC and export suites are absent by construction: a code point
//! that is not in this enum cannot be selected. RFC 5246 §8, RFC 5289,
//! RFC 7905.
const std = @import("std");
const testing = std.testing;
const backend = @import("../crypto/backend.zig");
const CipherSuite13 = @import("../cipher_suite.zig").CipherSuite;

pub const Hash = enum { sha256, sha384 };

pub fn hashType(hash: Hash) type {
    return switch (hash) {
        .sha256 => backend.sha2.Sha256,
        .sha384 => backend.sha2.Sha384,
    };
}

pub fn digestLen(hash: Hash) usize {
    return switch (hash) {
        .sha256 => 32,
        .sha384 => 48,
    };
}

pub const Authentication = enum { ecdsa, rsa };

pub const Suite = enum(u16) {
    ecdhe_ecdsa_with_aes_128_gcm_sha256 = 0xc02b,
    ecdhe_ecdsa_with_aes_256_gcm_sha384 = 0xc02c,
    ecdhe_rsa_with_aes_128_gcm_sha256 = 0xc02f,
    ecdhe_rsa_with_aes_256_gcm_sha384 = 0xc030,
    ecdhe_rsa_with_chacha20_poly1305_sha256 = 0xcca8,
    ecdhe_ecdsa_with_chacha20_poly1305_sha256 = 0xcca9,

    pub fn fromWire(value: u16) ?Suite {
        return std.enums.fromInt(Suite, value);
    }

    pub fn hash(self: Suite) Hash {
        return switch (self) {
            .ecdhe_ecdsa_with_aes_128_gcm_sha256,
            .ecdhe_rsa_with_aes_128_gcm_sha256,
            .ecdhe_rsa_with_chacha20_poly1305_sha256,
            .ecdhe_ecdsa_with_chacha20_poly1305_sha256,
            => .sha256,
            .ecdhe_ecdsa_with_aes_256_gcm_sha384,
            .ecdhe_rsa_with_aes_256_gcm_sha384,
            => .sha384,
        };
    }

    pub fn authentication(self: Suite) Authentication {
        return switch (self) {
            .ecdhe_ecdsa_with_aes_128_gcm_sha256,
            .ecdhe_ecdsa_with_aes_256_gcm_sha384,
            .ecdhe_ecdsa_with_chacha20_poly1305_sha256,
            => .ecdsa,
            .ecdhe_rsa_with_aes_128_gcm_sha256,
            .ecdhe_rsa_with_aes_256_gcm_sha384,
            .ecdhe_rsa_with_chacha20_poly1305_sha256,
            => .rsa,
        };
    }

    /// The TLS 1.3 suite with the same AEAD and hash, used to key the shared
    /// AEAD backend. The backend primitive does not distinguish the two
    /// protocol versions; nonce and additional data are supplied per record.
    pub fn aeadSuite(self: Suite) CipherSuite13 {
        return switch (self) {
            .ecdhe_ecdsa_with_aes_128_gcm_sha256,
            .ecdhe_rsa_with_aes_128_gcm_sha256,
            => .aes_128_gcm_sha256,
            .ecdhe_ecdsa_with_aes_256_gcm_sha384,
            .ecdhe_rsa_with_aes_256_gcm_sha384,
            => .aes_256_gcm_sha384,
            .ecdhe_rsa_with_chacha20_poly1305_sha256,
            .ecdhe_ecdsa_with_chacha20_poly1305_sha256,
            => .chacha20_poly1305_sha256,
        };
    }

    /// key_block parts: two AEAD keys and two fixed IVs. AEAD suites have no
    /// MAC keys and a four-byte fixed IV (RFC 5246 §6.3, RFC 5288 §3).
    pub fn keyBlockLen(self: Suite) usize {
        const key_len: usize = switch (self.aeadSuite()) {
            .aes_128_gcm_sha256 => 16,
            .aes_256_gcm_sha384, .chacha20_poly1305_sha256 => 32,
        };
        return 2 * key_len + 2 * 4;
    }

    pub fn keyLen(self: Suite) usize {
        return switch (self.aeadSuite()) {
            .aes_128_gcm_sha256 => 16,
            .aes_256_gcm_sha384, .chacha20_poly1305_sha256 => 32,
        };
    }
};

/// Offered in preference order. Every entry is ECDHE plus AEAD.
pub const offered = [_]Suite{
    .ecdhe_ecdsa_with_aes_128_gcm_sha256,
    .ecdhe_rsa_with_aes_128_gcm_sha256,
    .ecdhe_ecdsa_with_chacha20_poly1305_sha256,
    .ecdhe_rsa_with_chacha20_poly1305_sha256,
    .ecdhe_ecdsa_with_aes_256_gcm_sha384,
    .ecdhe_rsa_with_aes_256_gcm_sha384,
};

pub const empty_renegotiation_info_scsv: u16 = 0x00ff;

// RFC 5246 §8.1, RFC 5289 §2, RFC 7905 §2 — ECDHE-only AEAD code points.
test "TLS 1.2 suites map to their wire values and primitives" {
    try testing.expectEqual(@as(u16, 0xc02b), @intFromEnum(Suite.ecdhe_ecdsa_with_aes_128_gcm_sha256));
    try testing.expectEqual(@as(u16, 0xc02f), @intFromEnum(Suite.ecdhe_rsa_with_aes_128_gcm_sha256));
    try testing.expectEqual(@as(u16, 0xcca8), @intFromEnum(Suite.ecdhe_rsa_with_chacha20_poly1305_sha256));
    try testing.expectEqual(@as(u16, 0xcca9), @intFromEnum(Suite.ecdhe_ecdsa_with_chacha20_poly1305_sha256));
    try testing.expectEqual(null, Suite.fromWire(0x002f)); // RSA-with-AES-128-CBC-SHA
    try testing.expectEqual(null, Suite.fromWire(0x1301)); // TLS 1.3
    try testing.expectEqual(Hash.sha384, Suite.ecdhe_rsa_with_aes_256_gcm_sha384.hash());
    try testing.expectEqual(@as(usize, 40), Suite.ecdhe_ecdsa_with_aes_128_gcm_sha256.keyBlockLen());
    try testing.expectEqual(@as(usize, 72), Suite.ecdhe_ecdsa_with_aes_256_gcm_sha384.keyBlockLen());
}
