//! ML-KEM contract across every backend.
//!
//! The output buffers are deliberately larger than the primitive needs. A
//! backend that requires an exact size or writes past the encoded length
//! fails here.

const std = @import("std");
const testing = std.testing;
const backend = @import("../backend.zig");

test "backend.kem: oversized output buffers are sliced" {
    var key = try backend.kem.kemKeygen(.mlkem768);
    defer backend.kem.freeKey(&key);

    var public_buf: [1568]u8 = undefined;
    const public = try backend.kem.kemPublic(&key, &public_buf);
    try testing.expectEqual(@as(usize, 1184), public.len);

    var peer: backend.kem.KemPeerKey = undefined;
    defer backend.kem.freeKey(&peer);
    try backend.kem.kemLoadPublic(.mlkem768, public, &peer);

    var ciphertext_buf: [1568]u8 = undefined;
    var secret_buf: [64]u8 = undefined;
    const encapsulated = try backend.kem.kemEncapsulate(
        .mlkem768,
        &peer,
        &ciphertext_buf,
        &secret_buf,
    );
    try testing.expectEqual(@as(usize, 1088), encapsulated.ciphertext.len);
    try testing.expectEqual(@as(usize, 32), encapsulated.secret.len);

    var opened_buf: [64]u8 = undefined;
    const opened = try backend.kem.kemDecapsulate(
        .mlkem768,
        &key,
        encapsulated.ciphertext,
        &opened_buf,
    );
    try testing.expectEqual(@as(usize, 32), opened.len);
    try testing.expectEqualSlices(u8, encapsulated.secret, opened);
}

test "backend.kem: rejects a non-canonical encapsulation key" {
    // AWS-LC accepts the bytes at load and rejects later. Track that provider
    // difference separately; the native and other libcrypto paths reject here.
    if (backend.active == .@"aws-lc" or backend.active == .@"aws-lc-approved")
        return error.SkipZigTest;

    var bad: [1568]u8 = @splat(0xff);
    var peer: backend.kem.KemPeerKey = undefined;
    try testing.expectError(error.LibcryptoFailed, backend.kem.kemLoadPublic(.mlkem768, bad[0..1184], &peer));
    try testing.expectError(error.LibcryptoFailed, backend.kem.kemLoadPublic(.mlkem1024, &bad, &peer));
}
