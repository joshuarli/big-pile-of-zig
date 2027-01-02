//! The tui module's escape sequences and scalar-width padding, as Rust XSH
//! defines them in stdlib/tui.xsh and src/modules/tui.rs.
const std = @import("std");
const unicode_width = @import("unicode_width/width.zig");

pub fn escape(name: []const u8) []const u8 {
    const table = [_]struct { []const u8, []const u8 }{
        .{ "reset", "\x1b[0m" },
        .{ "bold", "\x1b[1m" },
        .{ "dim", "\x1b[2m" },
        .{ "red", "\x1b[31m" },
        .{ "green", "\x1b[32m" },
        .{ "yellow", "\x1b[33m" },
        .{ "blue", "\x1b[34m" },
        .{ "magenta", "\x1b[35m" },
        .{ "cyan", "\x1b[36m" },
        .{ "white", "\x1b[37m" },
        .{ "gray", "\x1b[90m" },
        .{ "clear", "\x1b[2J" },
        .{ "home", "\x1b[H" },
        .{ "erase_line", "\x1b[2K" },
        .{ "hide_cursor", "\x1b[?25l" },
        .{ "show_cursor", "\x1b[?25h" },
    };
    for (table) |entry| if (std.mem.eql(u8, entry[0], name)) return entry[1];
    unreachable;
}

/// Scalars outside CSI sequences, not counting CR or LF.
fn visibleWidth(text: []const u8) usize {
    var width: usize = 0;
    var index: usize = 0;
    while (index < text.len) {
        const len = std.unicode.utf8ByteSequenceLength(text[index]) catch 1;
        const scalar = text[index..@min(text.len, index + len)];
        index += scalar.len;
        if (scalar.len == 1 and scalar[0] == 0x1b and index < text.len and text[index] == '[') {
            index += 1;
            while (index < text.len) {
                const inner_len = std.unicode.utf8ByteSequenceLength(text[index]) catch 1;
                const inner = text[index];
                index += inner_len;
                if (inner_len == 1 and inner >= '@' and inner <= '~') break;
            }
        } else if (!(scalar.len == 1 and (scalar[0] == '\r' or scalar[0] == '\n'))) {
            width += 1;
        }
    }
    return width;
}

pub fn pad(allocator: std.mem.Allocator, text: []const u8, width: i64, left: bool) error{OutOfMemory}![]u8 {
    const wanted: usize = std.math.cast(usize, @max(width, 0)) orelse std.math.maxInt(usize);
    const visible = visibleWidth(text);
    if (visible >= wanted) return allocator.dupe(u8, text);
    const spaces = wanted - visible;
    const out = try allocator.alloc(u8, text.len + spaces);
    if (left) {
        @memset(out[0..spaces], ' ');
        @memcpy(out[spaces..], text);
    } else {
        @memcpy(out[0..text.len], text);
        @memset(out[text.len..], ' ');
    }
    return out;
}

pub fn safeSingleLine(allocator: std.mem.Allocator, input: []const u8) error{OutOfMemory}![]u8 {
    var text: std.ArrayList(u8) = .empty;
    errdefer text.deinit(allocator);
    var chars: std.unicode.Utf8Iterator = .{ .bytes = input, .i = 0 };
    var has_base = false;
    var start: usize = 0;
    while (chars.nextCodepoint()) |cp| {
        const bytes = input[start..chars.i];
        start = chars.i;
        const bidi = switch (cp) {
            0x061c, 0x200e...0x200f, 0x202a...0x202e, 0x2066...0x206f => true,
            else => false,
        };
        const control = cp < 32 or (cp >= 127 and cp < 160) or cp == 0x2028 or cp == 0x2029;
        const width = unicode_width.scalar(cp);
        if (control) {
            try text.append(allocator, ' ');
            has_base = true;
        } else if (bidi or (width == 0 and !has_base)) {
            try text.appendSlice(allocator, "�");
            has_base = true;
        } else {
            try text.appendSlice(allocator, bytes);
            has_base = has_base or width != 0;
        }
    }
    return text.toOwnedSlice(allocator);
}

fn emojiBase(cp: u21) bool {
    return switch (cp) {
        0x2300...0x23ff, 0x2600...0x27ff, 0x1f000...0x1faff => true,
        else => false,
    };
}

fn nextBaseIsEmoji(chars: std.unicode.Utf8Iterator) bool {
    var iter = chars;
    while (iter.nextCodepoint()) |cp| {
        if (unicode_width.scalar(cp) != 0) return emojiBase(cp);
    }
    return false;
}

fn regional(cp: u21) bool {
    return cp >= 0x1f1e6 and cp <= 0x1f1ff;
}

const Cells = struct {
    text: []const u8,
    index: usize = 0,

    const Cluster = struct { text: []const u8, width: usize };

    fn next(self: *Cells) ?Cluster {
        var chars: std.unicode.Utf8Iterator = .{ .bytes = self.text, .i = self.index };
        const first = chars.nextCodepoint() orelse return null;
        var has_emoji = emojiBase(first);
        var join = false;
        var regionals: usize = @intFromBool(regional(first));
        var end = chars.i;
        while (chars.nextCodepoint()) |cp| {
            const joined = join and emojiBase(cp);
            const joiner = cp == 0x200d and has_emoji and nextBaseIsEmoji(chars);
            const zero = cp != 0x200d and unicode_width.scalar(cp) == 0;
            const modifier = cp >= 0x1f3fb and cp <= 0x1f3ff and has_emoji;
            if (!zero and !joined and !joiner and !modifier and !(regional(cp) and regionals == 1)) break;
            end = chars.i;
            if (cp == 0x200d) {
                join = true;
            } else if (joined) {
                join = false;
            }
            if (regional(cp)) regionals += 1;
            has_emoji = has_emoji or emojiBase(cp);
        }
        const bytes = self.text[self.index..end];
        self.index = end;
        return .{ .text = bytes, .width = unicode_width.cluster(bytes) };
    }
};

pub fn cellWidth(safe: []const u8) usize {
    var cells: Cells = .{ .text = safe };
    var width: usize = 0;
    while (cells.next()) |item| width +|= item.width;
    return width;
}

pub fn cellClip(allocator: std.mem.Allocator, safe: []const u8, desired: usize) error{OutOfMemory}![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var cells: Cells = .{ .text = safe };
    var remaining = desired;
    while (cells.next()) |item| {
        if (item.width > remaining) break;
        if (item.width == 0) continue;
        try out.appendSlice(allocator, item.text);
        remaining -= item.width;
    }
    return out.toOwnedSlice(allocator);
}

pub fn cellSlice(allocator: std.mem.Allocator, safe: []const u8, start: usize, desired: usize) error{OutOfMemory}![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    const end = start +| desired;
    var cells: Cells = .{ .text = safe };
    var offset: usize = 0;
    while (offset < end) {
        const item = cells.next() orelse break;
        const next = offset +| item.width;
        const lo = @max(start, offset);
        const hi = @min(end, next);
        if (lo < hi) {
            if (offset >= start and next <= end) {
                try out.appendSlice(allocator, item.text);
            } else {
                try out.appendNTimes(allocator, ' ', hi - lo);
            }
        }
        offset = next;
    }
    return out.toOwnedSlice(allocator);
}

pub fn cellPad(allocator: std.mem.Allocator, safe: []const u8, desired: usize, side: enum { left, right }) error{OutOfMemory}![]u8 {
    const spaces = desired -| cellWidth(safe);
    const size = std.math.add(usize, safe.len, spaces) catch return error.OutOfMemory;
    const out = try allocator.alloc(u8, size);
    const start = if (side == .left) spaces else 0;
    @memset(out[0..start], ' ');
    @memcpy(out[start..][0..safe.len], safe);
    @memset(out[start + safe.len ..], ' ');
    return out;
}

test "single line sanitization retains whole UTF-8 scalars" {
    const clean = try safeSingleLine(std.testing.allocator, "\u{0301}é\n中\u{202e}");
    defer std.testing.allocator.free(clean);
    try std.testing.expectEqualStrings("�é 中�", clean);
}
