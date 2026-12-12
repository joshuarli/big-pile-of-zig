//! Provider-neutral ML-DSA parameter sets used by the backend facade.
//!
//! FIPS 204 fixes the encoded public-key and signature lengths per set. The
//! facade checks both before any backend call, so a backend never sees a
//! length that cannot name one of these encodings.

const std = @import("std");
const SignatureScheme = @import("../signature_scheme.zig").SignatureScheme;

pub const ParameterSet = enum {
    mldsa44,
    mldsa65,
    mldsa87,

    /// The largest encoded public key, for caller buffers that hold one set
    /// at a time (tls's leaf-key buffer uses this value).
    pub const max_public_key_len = 2592;

    /// The largest encoded signature, for caller buffers that hold one set at
    /// a time.
    pub const max_signature_len = 4627;

    /// The TLS code point that names this set, in chains and CertificateVerify.
    pub fn signatureScheme(self: ParameterSet) SignatureScheme {
        return switch (self) {
            .mldsa44 => .mldsa44,
            .mldsa65 => .mldsa65,
            .mldsa87 => .mldsa87,
        };
    }

    pub fn publicKeyLen(self: ParameterSet) u16 {
        return switch (self) {
            .mldsa44 => 1312,
            .mldsa65 => 1952,
            .mldsa87 => 2592,
        };
    }

    pub fn signatureLen(self: ParameterSet) u16 {
        return switch (self) {
            .mldsa44 => 2420,
            .mldsa65 => 3309,
            .mldsa87 => 4627,
        };
    }
};

/// The classical chain schemes plus each ML-DSA set `supports` reports. A
/// backend whose headers lack the provider symbols drops the scheme instead of
/// advertising one it cannot verify.
pub fn chainSchemes(
    comptime classical: []const SignatureScheme,
    comptime supports: fn (ParameterSet) bool,
) []const SignatureScheme {
    comptime {
        var out: [classical.len + std.enums.values(ParameterSet).len]SignatureScheme = undefined;
        @memcpy(out[0..classical.len], classical);
        var len = classical.len;
        for (std.enums.values(ParameterSet)) |set| {
            if (supports(set)) {
                out[len] = set.signatureScheme();
                len += 1;
            }
        }
        const schemes = out[0..len].*;
        return &schemes;
    }
}
