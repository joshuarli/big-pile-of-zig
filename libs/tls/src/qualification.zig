//! Qualification-only view of the native primitives.
//!
//! This module exists so tools outside the tls module root can drive the
//! exact production implementation without copying it. It is not exported
//! to consumers and adds no API to the library's root module.
pub const native = @import("crypto/backend_native.zig");
pub const Certificate = @import("certificate_parser.zig");
pub const CipherSuite = @import("cipher_suite.zig").CipherSuite;
pub const SignatureScheme = @import("signature_scheme.zig").SignatureScheme;
