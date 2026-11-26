//! Laputa trust policy parsing.
//!
//! The on-disk form is a canonical, newline-terminated v1 header, a positive
//! generation, and lowercase-hex SHA-256 SubjectPublicKeyInfo blocks. Any
//! unknown field, duplicate, carriage return or noncanonical value invalidates
//! the policy.

const std = @import("std");
const spki = @import("spki.zig");

pub const Error = error{
    OutOfMemory,
    InvalidUtf8,
    MissingFinalNewline,
    CarriageReturn,
    WrongVersion,
    InvalidGeneration,
    InvalidBlockedEntry,
    DuplicateBlockedEntry,
};

pub const Policy = struct {
    generation: u64,
    blocked: []const spki.Digest,
};

fn hexDigit(byte: u8) ?u8 {
    return switch (byte) {
        '0'...'9' => byte - '0',
        'a'...'f' => byte - 'a' + 10,
        else => null,
    };
}

fn parseDigest(line: []const u8) Error!spki.Digest {
    if (line.len != "blocked-spki-sha256 ".len + 64) return error.InvalidBlockedEntry;
    if (!std.mem.startsWith(u8, line, "blocked-spki-sha256 ")) return error.InvalidBlockedEntry;
    const digits = line["blocked-spki-sha256 ".len..];
    var digest: spki.Digest = undefined;
    for (0..32) |i| {
        const high = hexDigit(digits[i * 2]) orelse return error.InvalidBlockedEntry;
        const low = hexDigit(digits[i * 2 + 1]) orelse return error.InvalidBlockedEntry;
        digest[i] = (high << 4) | low;
    }
    return digest;
}

fn canonicalGeneration(text: []const u8) Error!u64 {
    if (text.len == 0 or text[0] == '0') return error.InvalidGeneration;
    for (text) |byte| if (byte < '0' or byte > '9') return error.InvalidGeneration;
    return std.fmt.parseInt(u64, text, 10) catch error.InvalidGeneration;
}

/// Parse a complete policy document. All returned slices belong to `alloc`.
pub fn parse(alloc: std.mem.Allocator, bytes: []const u8) Error!Policy {
    if (!std.unicode.utf8ValidateSlice(bytes)) return error.InvalidUtf8;
    if (bytes.len == 0 or bytes[bytes.len - 1] != '\n') return error.MissingFinalNewline;
    if (std.mem.indexOfScalar(u8, bytes, '\r') != null) return error.CarriageReturn;

    const body = bytes[0 .. bytes.len - 1];
    var lines = std.mem.splitScalar(u8, body, '\n');
    if (!std.mem.eql(u8, lines.next() orelse return error.WrongVersion, "laputa-trust-policy-v1"))
        return error.WrongVersion;
    const header = lines.next() orelse return error.InvalidGeneration;
    const prefix = "generation ";
    if (!std.mem.startsWith(u8, header, prefix)) return error.InvalidGeneration;
    const generation = try canonicalGeneration(header[prefix.len..]);

    var blocked: std.ArrayList(spki.Digest) = .empty;
    errdefer blocked.deinit(alloc);
    while (lines.next()) |line| {
        const digest = try parseDigest(line);
        for (blocked.items) |existing| {
            if (std.mem.eql(u8, &existing, &digest)) return error.DuplicateBlockedEntry;
        }
        try blocked.append(alloc, digest);
    }
    return .{ .generation = generation, .blocked = try blocked.toOwnedSlice(alloc) };
}
