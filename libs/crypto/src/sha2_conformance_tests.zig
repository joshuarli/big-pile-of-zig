//! NIST CAVP SHA-2 vectors (FIPS 180-4), byte-oriented.
//!
//! The archive carries selected short and long message cases for SHA-256 and
//! SHA-384. `Len` is in bits, as in the CAVP file; the message text is hex.

const std = @import("std");
const testing = std.testing;
const acvp = @import("acvp.zig");
const fixtures = @import("fixtures");
const backend = @import("backend.zig");

const max_message = 16 * 1024;

fn run(comptime Hash: type, text: []const u8, expected_count: usize) !void {
    var count: usize = 0;
    var blocks = std.mem.splitSequence(u8, text, "\n\n");
    while (blocks.next()) |block| {
        if (std.mem.trim(u8, block, " \r\n").len == 0) continue;

        const len_text = acvp.textField(block, "Len") orelse return error.MissingField;
        const bit_len = try std.fmt.parseInt(usize, len_text, 10);
        if (bit_len % 8 != 0) return error.NonByteLength;
        const byte_len = bit_len / 8;
        if (byte_len > max_message) return error.MessageTooLong;

        var message: [max_message]u8 = undefined;
        if (byte_len > 0) {
            const msg_text = acvp.textField(block, "Msg") orelse return error.MissingField;
            try acvp.decodeExact(message[0..byte_len], msg_text);
        }

        const md_text = acvp.textField(block, "MD") orelse return error.MissingField;
        var expected: [Hash.digest_length]u8 = undefined;
        try acvp.decodeExact(&expected, md_text);

        var digest: [Hash.digest_length]u8 = undefined;
        Hash.hash(message[0..byte_len], &digest, .{});
        try testing.expectEqualSlices(u8, &expected, &digest);
        count += 1;
    }
    try testing.expectEqual(expected_count, count);
}

test "sha2: NIST CAVP SHA-256 vectors" {
    try run(backend.sha2.Sha256, fixtures.sha2_cavp.get("sha256-short.txt"), 7);
    try run(backend.sha2.Sha256, fixtures.sha2_cavp.get("sha256-long.txt"), 2);
}

test "sha2: NIST CAVP SHA-384 vectors" {
    try run(backend.sha2.Sha384, fixtures.sha2_cavp.get("sha384-short.txt"), 8);
    try run(backend.sha2.Sha384, fixtures.sha2_cavp.get("sha384-long.txt"), 2);
}
