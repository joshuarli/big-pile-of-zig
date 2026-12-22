//! Grapheme clusters over UTF-8, from the tables in `libs/text`.
//!
//! Boundaries follow UAX #29 with one tailoring from UTS #51: an emoji
//! modifier joins only the emoji modifier base right before it, so a skin tone
//! anywhere else is its own cluster and is drawn as a color swatch.

const std = @import("std");

const text = @import("text");

pub const Decoded = struct {
    cp: u21,
    /// Bytes consumed.
    len: usize,
};

/// Decode the code point at the start of `bytes`, which must not be empty.
/// Ill-formed input decodes to U+FFFD and consumes everything up to and
/// including the byte that made it ill-formed, or up to the end of `bytes`.
pub fn decode(bytes: []const u8) Decoded {
    const replacement = 0xFFFD;
    const first = bytes[0];
    if (first < 0x80) return .{ .cp = first, .len = 1 };

    // Unicode Table 3-7: the lead byte fixes the length and the range of the
    // second byte. Every later byte is 80..BF.
    var low: u8 = 0x80;
    var high: u8 = 0xBF;
    const len: usize = switch (first) {
        0xC2...0xDF => 2,
        0xE0...0xEF => 3,
        0xF0...0xF4 => 4,
        else => return .{ .cp = replacement, .len = 1 },
    };
    switch (first) {
        0xE0 => low = 0xA0,
        0xED => high = 0x9F,
        0xF0 => low = 0x90,
        0xF4 => high = 0x8F,
        else => {},
    }

    var cp: u21 = first & (@as(u8, 0x7F) >> @intCast(len));
    for (1..len) |i| {
        if (i == bytes.len) return .{ .cp = replacement, .len = i };
        if (bytes[i] < low or bytes[i] > high) return .{ .cp = replacement, .len = i + 1 };
        cp = (cp << 6) | (bytes[i] & 0x3F);
        low = 0x80;
        high = 0xBF;
    }
    return .{ .cp = cp, .len = len };
}

/// Iterates code points, decoding as `decode` does.
pub const CodePointIterator = struct {
    bytes: []const u8,
    i: usize = 0,

    pub fn next(self: *CodePointIterator) ?u21 {
        if (self.i >= self.bytes.len) return null;
        const decoded = decode(self.bytes[self.i..]);
        self.i += decoded.len;
        return decoded.cp;
    }
};

pub const Grapheme = struct {
    start: usize,
    len: usize,

    pub fn bytes(self: Grapheme, str: []const u8) []const u8 {
        return str[self.start .. self.start + self.len];
    }
};

pub const GraphemeIterator = struct {
    str: []const u8,
    i: usize = 0,

    pub fn init(str: []const u8) GraphemeIterator {
        return .{ .str = str };
    }

    pub fn next(self: *GraphemeIterator) ?Grapheme {
        const start = self.i;
        if (start >= self.str.len) return null;

        const first = decode(self.str[start..]);
        var stream: text.segment.GraphemeStream = .{};
        stream.startAt(first.cp);
        var previous = first.cp;
        self.i += first.len;
        while (self.i < self.str.len) {
            const decoded = decode(self.str[self.i..]);
            if (isModifierBoundary(previous, decoded.cp) or stream.next(decoded.cp)) break;
            previous = decoded.cp;
            self.i += decoded.len;
        }
        return .{ .start = start, .len = self.i - start };
    }
};

/// Whether the tailoring breaks before `next`. A prepended character still
/// joins what follows it.
fn isModifierBoundary(previous: u21, next: u21) bool {
    return text.unicode.isEmojiModifier(next) and
        !text.unicode.isEmojiModifierBase(previous) and
        text.segment.graphemeBreak(previous) != .Prepend;
}

/// creates a grapheme iterator based on str
pub fn graphemeIterator(str: []const u8) GraphemeIterator {
    return .init(str);
}

test {
    std.testing.refAllDecls(@This());
}

test "grapheme iterator: invalid utf8 + combining mark" {
    // An invalid byte decodes to U+FFFD but consumes only one byte
    var it = graphemeIterator("ab\xff\xcc\x81");
    try std.testing.expectEqual(Grapheme{ .start = 0, .len = 1 }, it.next().?);
    try std.testing.expectEqual(Grapheme{ .start = 1, .len = 1 }, it.next().?);
    try std.testing.expectEqual(Grapheme{ .start = 2, .len = 3 }, it.next().?);
    try std.testing.expectEqual(null, it.next());

    it = graphemeIterator("\xff\xcc\x81");
    try std.testing.expectEqual(Grapheme{ .start = 0, .len = 3 }, it.next().?);
    try std.testing.expectEqual(null, it.next());
}

test "decode every scalar value and reject everything else" {
    var buf: [4]u8 = undefined;
    for (0..0x110000) |value| {
        const cp: u21 = @intCast(value);
        const len = std.unicode.utf8Encode(cp, &buf) catch continue; // surrogates
        try std.testing.expectEqual(Decoded{ .cp = cp, .len = len }, decode(buf[0..len]));
    }

    const ill_formed = [_]struct { bytes: []const u8, len: usize }{
        .{ .bytes = "\x80", .len = 1 },
        .{ .bytes = "\xc1\xbf", .len = 1 },
        .{ .bytes = "\xf5\x80", .len = 1 },
        // Truncated by the end of the input
        .{ .bytes = "\xc2", .len = 1 },
        .{ .bytes = "\xe2\x82", .len = 2 },
        .{ .bytes = "\xf0\x9f\x98", .len = 3 },
        // The byte that ends the sequence goes with it
        .{ .bytes = "\xc2a", .len = 2 },
        .{ .bytes = "\xe2\x82a", .len = 3 },
        .{ .bytes = "\xe0\x80\x80", .len = 2 }, // overlong
        .{ .bytes = "\xed\xa0\x80", .len = 2 }, // surrogate
        .{ .bytes = "\xf0\x80\x80\xaf", .len = 2 }, // overlong
        .{ .bytes = "\xf4\x90\x80\x80", .len = 2 }, // above U+10FFFF
    };
    for (ill_formed) |case| {
        try std.testing.expectEqual(Decoded{ .cp = 0xFFFD, .len = case.len }, decode(case.bytes));
    }
}

test "an emoji modifier joins only its base" {
    const cases = [_]struct { str: []const u8, clusters: usize }{
        .{ .str = "\u{1F44B}\u{1F3FF}", .clusters = 1 },
        .{ .str = "\u{1F44B}\u{1F3FF}\u{200D}\u{1F44B}", .clusters = 1 },
        .{ .str = "a\u{1F3FF}", .clusters = 2 },
        .{ .str = "\u{1F3FF}\u{1F3FF}", .clusters = 2 },
        .{ .str = "\u{1F44B}\u{FE0F}\u{1F3FF}", .clusters = 2 },
        .{ .str = "\u{1F3FF}\u{0301}", .clusters = 1 },
        // U+0600 is Prepend
        .{ .str = "\u{0600}\u{1F3FF}", .clusters = 1 },
    };
    for (cases) |case| {
        var it = graphemeIterator(case.str);
        var clusters: usize = 0;
        while (it.next()) |_| clusters += 1;
        try std.testing.expectEqual(case.clusters, clusters);
    }
}
