//! NIST ACVP ML-DSA signature verification vectors for FIPS 204.
//!
//! The vectors use the external pure interface with a context string. The
//! package facade is empty-context by design for TLS, so this test drives the
//! std primitive that the native backend calls, with the vector's context.
//!
//! FIPS 204 §5.3 binds the context into the verified message. A case marked
//! `expected = false` must return `SignatureVerificationFailed`.

const std = @import("std");
const testing = std.testing;
const acvp = @import("../acvp.zig");
const fixtures = @import("fixtures");
const ml_dsa = std.crypto.sign.mldsa;

const max_message = 8192;
const max_context = 255;

fn runSet(comptime MLDSA: type, text: []const u8) !usize {
    var count: usize = 0;
    var blocks = std.mem.splitSequence(u8, text, "\n\n");
    while (blocks.next()) |block| {
        if (std.mem.trim(u8, block, " \r\n").len == 0) continue;

        var public_key_bytes: [MLDSA.PublicKey.encoded_length]u8 = undefined;
        var signature_bytes: [MLDSA.Signature.encoded_length]u8 = undefined;
        var message: [max_message]u8 = undefined;
        var context: [max_context]u8 = undefined;
        try acvp.decodeField(&public_key_bytes, block, "pk");
        try acvp.decodeField(&signature_bytes, block, "signature");
        const message_len = try acvp.decodeVariable(&message, block, "message");
        const context_len = try acvp.decodeVariable(&context, block, "context");
        const expected = acvp.textField(block, "expected") orelse return error.MissingField;

        const public_key = try MLDSA.PublicKey.fromBytes(public_key_bytes);
        const expected_ok = std.mem.eql(u8, expected, "true");
        if (!expected_ok and !std.mem.eql(u8, expected, "false")) return error.InvalidExpected;

        // An invalid encoding is a rejection for a negative vector, not a
        // harness failure. FIPS 204 §5.5 requires the verifier to reject it.
        const signature = MLDSA.Signature.fromBytes(signature_bytes) catch |err| {
            if (expected_ok) return err;
            count += 1;
            continue;
        };

        const verified = signature.verifyWithContext(
            message[0..message_len],
            public_key,
            context[0..context_len],
        );
        if (expected_ok) {
            try verified;
            if (context_len > 0) {
                var wrong_context = context;
                wrong_context[0] ^= 1;
                try testing.expectError(
                    error.SignatureVerificationFailed,
                    signature.verifyWithContext(
                        message[0..message_len],
                        public_key,
                        wrong_context[0..context_len],
                    ),
                );
            }
        } else {
            try testing.expectError(error.SignatureVerificationFailed, verified);
        }
        count += 1;
    }
    return count;
}

test "native ML-DSA matches ACVP FIPS 204 vectors" {
    const archive = fixtures.mldsa_acvp;
    try testing.expectEqual(@as(usize, 2), try runSet(ml_dsa.MLDSA44, archive.get("mldsa44.txt")));
    try testing.expectEqual(@as(usize, 2), try runSet(ml_dsa.MLDSA65, archive.get("mldsa65.txt")));
    try testing.expectEqual(@as(usize, 2), try runSet(ml_dsa.MLDSA87, archive.get("mldsa87.txt")));
}
