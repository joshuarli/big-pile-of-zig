//! Hashes and password hashes for XSH: pinned std.crypto, the unmodified
//! deatil/zig-sm3 snapshot, and the ported jcollie/zig-passlib schemes.
//!
//! Fixed and extendable hashes are in `hash`, the numeric checksums in
//! `checksum`, and the `crypt` formats in `crypt`. The library has no runtime
//! and no global state: the caller owns the allocator and `std.Io` used by
//! password hashing.

pub const hash = @import("hash.zig");
pub const checksum = @import("checksum.zig");
pub const crypt = @import("crypt.zig");
pub const SM3 = hash.SM3;

/// passlib 1.7.4's known-answer table from the pinned donor snapshot, parsed
/// by `tests/vectors_test.zig`.
pub const known_vectors = @embedFile("passlib/tests/vectors/known.zon");

test {
    _ = @import("sm3.zig");
    _ = hash;
    _ = checksum;
    _ = crypt;
}
