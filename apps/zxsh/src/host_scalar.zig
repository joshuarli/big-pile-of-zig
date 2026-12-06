//! Scalar standard-library operations whose results XSH defines through Rust's
//! standard library: monotonic readings, fixed-precision float text, UTF-8
//! validation failures and Unicode word splitting.
const std = @import("std");

var monotonic_origin: std.atomic.Value(u64) = .init(0);

fn uptimeNs() u64 {
    var spec: std.c.timespec = undefined;
    std.debug.assert(std.c.clock_gettime(if (@import("builtin").os.tag.isDarwin()) .UPTIME_RAW else .MONOTONIC, &spec) == 0);
    return @as(u64, @intCast(spec.sec)) * std.time.ns_per_s + @as(u64, @intCast(spec.nsec));
}

/// Nanoseconds since the first reading in this process, as Rust's
/// `Instant`-based `time.monotonic`; null past the signed range.
pub fn monotonicNs() ?i64 {
    const now = uptimeNs() | 1;
    const origin = monotonic_origin.cmpxchgStrong(0, now, .acq_rel, .acquire) orelse now;
    return std.math.cast(i64, now -| origin);
}

/// Longest `Float.format` text: the integer digits of the largest finite
/// double, a sign, a point and the maximum precision.
pub const max_format_len = 309 + 2 + max_precision;
pub const max_precision = 100;

extern "c" fn snprintf(?[*]u8, usize, [*:0]const u8, ...) c_int;

/// Rust's `{:.*}` rendering of a finite value, which rounds the exact binary
/// value half to even as the host printf does. Assumes `precision` is at most
/// `max_precision` and `value` is finite.
pub fn formatFixed(buffer: *[max_format_len + 1]u8, value: f64, precision: u8) []const u8 {
    std.debug.assert(precision <= max_precision);
    std.debug.assert(std.math.isFinite(value));
    const written = snprintf(buffer, buffer.len, "%.*f", @as(c_int, precision), value);
    std.debug.assert(written > 0);
    return buffer[0..@intCast(written)];
}

/// XSH's display of a non-finite Float.
pub fn nonFinite(value: f64) []const u8 {
    std.debug.assert(!std.math.isFinite(value));
    if (std.math.isNan(value)) return "NaN";
    return if (value > 0) "Infinity" else "-Infinity";
}

/// Where Rust's `str::from_utf8` stops: the valid prefix length, and the
/// length of the invalid sequence, null when the input ends inside one.
pub const Utf8Failure = struct { valid_up_to: usize, invalid_len: ?u8 };

pub fn utf8Failure(bytes: []const u8) ?Utf8Failure {
    var index: usize = 0;
    while (index < bytes.len) {
        const first = bytes[index];
        const width: u8 = switch (first) {
            0x00...0x7F => 1,
            0xC2...0xDF => 2,
            0xE0...0xEF => 3,
            0xF0...0xF4 => 4,
            else => return .{ .valid_up_to = index, .invalid_len = 1 },
        };
        var position: u8 = 1;
        while (position < width) : (position += 1) {
            if (index + position >= bytes.len) return .{ .valid_up_to = index, .invalid_len = null };
            const byte = bytes[index + position];
            const low: u8, const high: u8 = if (position == 1) switch (first) {
                0xE0 => .{ 0xA0, 0xBF },
                0xED => .{ 0x80, 0x9F },
                0xF0 => .{ 0x90, 0xBF },
                0xF4 => .{ 0x80, 0x8F },
                else => .{ 0x80, 0xBF },
            } else .{ 0x80, 0xBF };
            if (byte < low or byte > high) return .{ .valid_up_to = index, .invalid_len = position };
        }
        index += width;
    }
    return null;
}

/// Rust's `Utf8Error` display.
pub fn utf8Message(buffer: []u8, failure: Utf8Failure) []const u8 {
    return if (failure.invalid_len) |len|
        std.fmt.bufPrint(buffer, "invalid utf-8 sequence of {d} bytes from index {d}", .{ len, failure.valid_up_to }) catch unreachable
    else
        std.fmt.bufPrint(buffer, "incomplete utf-8 byte sequence from index {d}", .{failure.valid_up_to}) catch unreachable;
}

pub const utf8_message_len = 96;

/// Splits valid UTF-8 at Unicode White_Space, as Rust's `split_whitespace`.
pub const Words = struct {
    text: []const u8,
    index: usize = 0,

    pub fn next(words: *Words) ?[]const u8 {
        var start: ?usize = null;
        while (words.index < words.text.len) {
            const at = words.index;
            const len = std.unicode.utf8ByteSequenceLength(words.text[at]) catch 1;
            const scalar = std.unicode.utf8Decode(words.text[at..][0..len]) catch 0xFFFD;
            words.index += len;
            if (isWhiteSpace(scalar)) {
                if (start) |begin| return words.text[begin..at];
            } else if (start == null) start = at;
        }
        const begin = start orelse return null;
        return words.text[begin..];
    }
};

fn isWhiteSpace(c: u21) bool {
    return switch (c) {
        0x09...0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000 => true,
        else => false,
    };
}

test "utf8Failure matches Rust's Utf8Error positions" {
    try std.testing.expectEqual(@as(?Utf8Failure, null), utf8Failure("plain \xc3\xa9"));
    try std.testing.expectEqual(@as(?Utf8Failure, .{ .valid_up_to = 1, .invalid_len = 1 }), utf8Failure("a\xff"));
    try std.testing.expectEqual(@as(?Utf8Failure, .{ .valid_up_to = 0, .invalid_len = null }), utf8Failure("\xc3"));
    try std.testing.expectEqual(@as(?Utf8Failure, .{ .valid_up_to = 0, .invalid_len = 1 }), utf8Failure("\xe0\x80\x80"));
    try std.testing.expectEqual(@as(?Utf8Failure, .{ .valid_up_to = 0, .invalid_len = 2 }), utf8Failure("\xe1\x80A"));
    try std.testing.expectEqual(@as(?Utf8Failure, .{ .valid_up_to = 2, .invalid_len = 3 }), utf8Failure("ok\xf0\x90\x80A"));
    try std.testing.expectEqual(@as(?Utf8Failure, .{ .valid_up_to = 0, .invalid_len = 1 }), utf8Failure("\xed\xa0\x80"));
}

test "Words splits at Unicode white space" {
    var words: Words = .{ .text = " a\u{3000}b\u{85}\tc " };
    try std.testing.expectEqualStrings("a", words.next().?);
    try std.testing.expectEqualStrings("b", words.next().?);
    try std.testing.expectEqualStrings("c", words.next().?);
    try std.testing.expectEqual(@as(?[]const u8, null), words.next());
}
