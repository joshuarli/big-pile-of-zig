//! Crypto primitives with a native or libcrypto backend behind one interface.
const backend = @import("backend.zig");

pub const Backend = backend.Backend;
pub const active = backend.active;
pub const approved_only = backend.approved_only;

pub const AeadAlgorithm = backend.AeadAlgorithm;
pub const CurveId = backend.CurveId;
pub const SignatureAlgorithm = backend.SignatureAlgorithm;
pub const ParameterSet = backend.ParameterSet;

pub const aead = backend.aead;
pub const x25519 = backend.x25519;
pub const p256 = backend.p256;
pub const p384 = backend.p384;
pub const sign = backend.sign;
pub const kem = backend.kem;
pub const mldsa = backend.mldsa;
pub const sha2 = backend.sha2;
pub const ecdsa = @import("ecdsa.zig");
pub const entropy = @import("entropy.zig");

pub const supportsAlg = backend.supportsAlg;
pub const supportsCurve = backend.supportsCurve;
pub const supportsScheme = backend.supportsScheme;
pub const supportsParameterSet = backend.supportsParameterSet;
