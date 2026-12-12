//! Provider-neutral ML-DSA parameter sets used by the backend facade.
//!
//! FIPS 204 fixes the encoded public-key and signature lengths per set. The
//! facade checks both before any backend call, so a backend never sees a
//! length that cannot name one of these encodings.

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
