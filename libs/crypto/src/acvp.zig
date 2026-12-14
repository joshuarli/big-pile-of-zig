//! Line-oriented `name = value` fixtures for NIST ACVP text blocks.
//!
//! Test support only. The public module does not import this file.

const std = @import("std");

/// The value after `name =`. An empty field is a valid empty value.
pub fn field(line: []const u8, comptime name: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, line, name)) return null;
    const rest = std.mem.trimStart(u8, line[name.len..], " ");
    if (rest.len == 0) return null;
    if (rest[0] != '=') return null;
    return std.mem.trim(u8, rest[1..], " ");
}

/// Decode hex into `dest`, which may be larger than the encoded value.
/// Returns the decoded length.
pub fn decodeInto(dest: []u8, text: []const u8) !usize {
    if (text.len % 2 != 0) return error.InvalidHex;
    const length = text.len / 2;
    if (length > dest.len) return error.InvalidLength;
    _ = try std.fmt.hexToBytes(dest[0..length], text);
    return length;
}

/// Decode hex into exactly `dest.len` bytes.
pub fn decodeExact(dest: []u8, text: []const u8) !void {
    if (text.len % 2 != 0) return error.InvalidHex;
    if (dest.len != text.len / 2) return error.InvalidLength;
    _ = try std.fmt.hexToBytes(dest, text);
}

/// Find `name` in one block and decode it into exactly `dest.len` bytes.
pub fn decodeField(dest: []u8, block: []const u8, comptime name: []const u8) !void {
    var lines = std.mem.splitScalar(u8, block, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \r");
        if (field(line, name)) |value| return decodeExact(dest, value);
    }
    return error.MissingField;
}

/// Find `name` in one block and decode it into a buffer of any size no smaller
/// than the value. Returns the decoded length.
pub fn decodeVariable(dest: []u8, block: []const u8, comptime name: []const u8) !usize {
    var lines = std.mem.splitScalar(u8, block, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \r");
        if (field(line, name)) |value| return decodeInto(dest, value);
    }
    return error.MissingField;
}

/// Find `name` in one block and return its text.
pub fn textField(block: []const u8, comptime name: []const u8) ?[]const u8 {
    var lines = std.mem.splitScalar(u8, block, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \r");
        if (field(line, name)) |value| return value;
    }
    return null;
}
