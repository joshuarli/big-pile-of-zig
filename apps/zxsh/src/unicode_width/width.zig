// Copyright 2012-2025 The Rust Project Developers. Licensed under the MIT license in LICENSE.
const std = @import("std");
const ranges = @import("ranges.zig");
const tables = @embedFile("width.bin");
const middle_start = 136;
const leaves_start = middle_start + 16 * 64;
const emoji_start = leaves_start + 163 * 32;

const Mode = enum(u16) {
    plain = 0,
    line_feed = 1,
    modifier = 2,
    regional = 3,
    regionals = 4,
    emoji = 5,
    joined = 0x1006,
    joined_keycap = 0x1007,
    joined_regional = 9,
    joined_regionals_even = 10,
    joined_regionals_odd = 11,
    tag_end = 16,
    tag_digit1 = 17,
    tag_digit2 = 18,
    tag_digit3 = 19,
    tag_letter1 = 25,
    tag_letter2 = 26,
    tag_letter3 = 27,
    tag_letter4 = 28,
    tag_letter5 = 29,
    tag_letter6 = 30,
    kirat_e = 32,
    kirat_ai = 33,
    vs123 = 0x0200,
    text_variant = 0x4000,
    emoji_variant = 0x8000,
    alef = 0x30ff,
    lamed = 0x3800,
    joined_lamed = 0x3c00,
    buginese_ya = 0x3801,
    joined_buginese_ya = 0x3c01,
    joined_buginese_i_ya = 0x3c02,
    tifinagh = 0x3803,
    joined_tifinagh = 0x3c03,
    tifinagh_joiner = 0x3c04,
    lisu = 0x3c05,
    turkic_i = 0x3806,
    joined_turkic_i = 0x3c06,
    khmer = 0x3c07,
    _,

    fn has(self: Mode, mask: u16) bool {
        return @intFromEnum(self) & mask == mask;
    }

    fn variant(self: Mode, variation: Mode) Mode {
        const bits = @intFromEnum(self);
        return @enumFromInt(if (self.has(0x2000) or (variation == .emoji_variant and bits & 0x9000 == 0x1000))
            bits | @intFromEnum(variation)
        else
            @intFromEnum(variation));
    }
};

const Width = struct { cells: isize, mode: Mode = .plain };

fn lookup(cp: u21) Width {
    const page = tables[cp >> 13];
    const leaf = tables[middle_start + @as(usize, page) * 64 + (cp >> 7 & 63)];
    const packed_width = tables[leaves_start + @as(usize, leaf) * 32 + (cp >> 2 & 31)];
    const width = packed_width >> @as(u3, @intCast(2 * (cp & 3))) & 3;
    if (width < 3) return .{ .cells = width };
    return switch (cp) {
        0x000a => .{ .cells = 1, .mode = .line_feed },
        0x05dc => .{ .cells = 1, .mode = .lamed },
        0x0622...0x0882 => .{ .cells = 1, .mode = .alef },
        0x1780...0x17af => .{ .cells = 1, .mode = .khmer },
        0x17d8 => .{ .cells = 3 },
        0x1a10 => .{ .cells = 1, .mode = .buginese_ya },
        0x2d31...0x2d6f => .{ .cells = 1, .mode = .tifinagh },
        0xa4fc...0xa4fd => .{ .cells = 1, .mode = .lisu },
        0xfe01 => .{ .cells = 0, .mode = .vs123 },
        0xfe0e => .{ .cells = 0, .mode = .text_variant },
        0xfe0f => .{ .cells = 0, .mode = .emoji_variant },
        0x10c03 => .{ .cells = 1, .mode = .turkic_i },
        0x16d67 => .{ .cells = 1, .mode = .kirat_e },
        0x16d68 => .{ .cells = 1, .mode = .kirat_ai },
        0x1f1e6...0x1f1ff => .{ .cells = 1, .mode = .regional },
        0x1f3fb...0x1f3ff => .{ .cells = 2, .mode = .modifier },
        else => .{ .cells = 2, .mode = .emoji },
    };
}

pub fn scalar(cp: u21) usize {
    return if (cp < 0xa0) 1 else @intCast(lookup(cp).cells);
}

fn inRanges(cp: u21, ordered: []const [2]u21) bool {
    var lo: usize = 0;
    var hi = ordered.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (cp < ordered[mid][0]) {
            hi = mid;
        } else if (cp > ordered[mid][1]) {
            lo = mid + 1;
        } else return true;
    }
    return false;
}

fn emojiVariant(cp: u21) bool {
    const page: usize = switch (cp >> 10) {
        0 => 0, 8 => 1, 9 => 2, 10 => 3, 12 => 4, 124 => 5, 125 => 6,
        else => return false,
    };
    const bits = tables[emoji_start + page * 128 + (cp >> 3 & 127)];
    return bits >> @as(u3, @truncate(cp)) & 1 != 0;
}

fn contextual(cp: u21, next: Mode) Width {
    var mode = next;
    if (mode.has(0x8000)) {
        if (emojiVariant(cp)) return .{ .cells = if (@intFromEnum(mode) & 0xb000 == 0x9000) 0 else 2, .mode = .emoji };
        mode = if (mode.has(0x2000)) @enumFromInt(@intFromEnum(mode) & ~@as(u16, 0x8000)) else .plain;
    }
    if (cp <= 0xa0) return switch (cp) {
        '\n' => .{ .cells = 1, .mode = .line_feed },
        '\r' => .{ .cells = if (mode == .line_feed) 0 else 1 },
        else => .{ .cells = 1 },
    };
    if (mode == .plain) return lookup(cp);
    switch (cp) {
        0xfe0f => return .{ .cells = 0, .mode = mode.variant(.emoji_variant) },
        0xfe0e => return .{ .cells = 0, .mode = mode.variant(.text_variant) },
        0xfe01 => return .{ .cells = 0, .mode = mode.variant(.vs123) },
        else => {},
    }
    if (mode.has(0x4000)) {
        if (inRanges(cp, &ranges.text_presentation)) return .{ .cells = 1 };
        mode = @enumFromInt(@intFromEnum(mode) & ~@as(u16, 0x4000));
    } else if (mode.has(0x0200)) {
        switch (cp) {
            0x2018, 0x2019, 0x201c, 0x201d => return .{ .cells = 2 },
            else => mode = @enumFromInt(@intFromEnum(mode) & ~@as(u16, 0x0200)),
        }
    }
    if (mode.has(0x0800)) switch (cp) {
        0x200d => return .{ .cells = 0, .mode = @enumFromInt(@intFromEnum(mode) | 0x0400) },
        0x034f, 0x17b4...0x17b5, 0x180b...0x180d, 0x180f, 0xfe00...0xfe0f, 0xe0100...0xe01ef => return .{ .cells = 0, .mode = mode },
        else => {},
    };
    switch (mode) {
        .alef => switch (cp) {
            0x0644, 0x06b5...0x06b8, 0x076a, 0x08a6, 0x08c7 => return .{ .cells = 0 },
            else => if (lookup(cp).cells == 0 and !inRanges(cp, &ranges.non_transparent_zero_width)) return .{ .cells = 0, .mode = .alef },
        },
        .joined_lamed => if (cp == 0x05d0) return .{ .cells = 0 },
        .khmer => if (cp == 0x17d2) return .{ .cells = -1 },
        .joined_buginese_ya => if (cp == 0x1a17) return .{ .cells = 0, .mode = .joined_buginese_i_ya },
        .joined_buginese_i_ya => if (cp == 0x1a15) return .{ .cells = 0 },
        .tifinagh, .joined_tifinagh, .tifinagh_joiner => switch (cp) {
            0x2d7f => if (mode != .tifinagh_joiner) return .{ .cells = 1, .mode = .tifinagh_joiner },
            0x2d31...0x2d65, 0x2d6f => if (mode != .tifinagh) return .{ .cells = if (mode == .tifinagh_joiner) -1 else 0 },
            else => {},
        },
        .lisu => if (cp >= 0xa4f8 and cp <= 0xa4fb) return .{ .cells = 0 },
        .joined_turkic_i => if (cp == 0x10c32) return .{ .cells = 0 },
        .kirat_e => switch (cp) {
            0x16d63, 0x16d69 => return .{ .cells = 0 },
            0x16d67 => return .{ .cells = 0, .mode = .kirat_ai },
            0x16d68 => return .{ .cells = 1, .mode = .kirat_e },
            else => {},
        },
        .kirat_ai => if (cp == 0x16d63) return .{ .cells = 0 },
        else => {},
    }
    switch (cp) {
        0x200d => switch (mode) {
            .emoji, .regionals, .joined_regionals_even, .joined_regionals_odd, .modifier => return .{ .cells = 0, .mode = .joined },
            else => {},
        },
        0x20e3 => if (mode == .joined) return .{ .cells = 0, .mode = .joined_keycap },
        0x1f1e6...0x1f1ff => switch (mode) {
            .regional, .regionals => return .{ .cells = 1, .mode = .regionals },
            .joined => return .{ .cells = 1, .mode = .joined_regional },
            .joined_regional, .joined_regionals_odd => return .{ .cells = -1, .mode = .joined_regionals_even },
            .joined_regionals_even => return .{ .cells = 3, .mode = .joined_regionals_odd },
            else => {},
        },
        0x1f3fb...0x1f3ff => if (mode == .joined) return .{ .cells = 0, .mode = .modifier },
        0xe007f => if (mode == .joined) return .{ .cells = 0, .mode = .tag_end },
        0xe0061...0xe007a => switch (mode) {
            .tag_end => return .{ .cells = 0, .mode = .tag_letter1 },
            .tag_letter1, .tag_letter2, .tag_letter3, .tag_letter4, .tag_letter5 =>
                return .{ .cells = 0, .mode = @enumFromInt(@intFromEnum(mode) + 1) },
            else => {},
        },
        0xe0030...0xe0039 => switch (mode) {
            .tag_end, .tag_letter1, .tag_letter2, .tag_letter3, .tag_letter4 => return .{ .cells = 0, .mode = .tag_digit1 },
            .tag_digit1, .tag_digit2 => return .{ .cells = 0, .mode = @enumFromInt(@intFromEnum(mode) + 1) },
            else => {},
        },
        0x1f3f4 => switch (mode) {
            .tag_letter3, .tag_letter4, .tag_letter5, .tag_letter6, .tag_digit3 => return .{ .cells = 0, .mode = .emoji },
            else => {},
        },
        else => {},
    }
    if (mode == .modifier and inRanges(cp, &ranges.emoji_modifiers)) return .{ .cells = 0, .mode = .emoji };
    const width = lookup(cp);
    if (mode == .joined and width.mode == .emoji) return .{ .cells = 0, .mode = .emoji };
    return width;
}

pub fn cluster(text: []const u8) usize {
    var end = text.len;
    var cells: isize = 0;
    var mode: Mode = .plain;
    while (end != 0) {
        var start = end - 1;
        while (text[start] & 0xc0 == 0x80) start -= 1;
        const cp = std.unicode.utf8Decode(text[start..end]) catch unreachable;
        const width = contextual(cp, mode);
        cells = cells +| width.cells;
        mode = width.mode;
        end = start;
    }
    return @intCast(@max(cells, 0));
}
