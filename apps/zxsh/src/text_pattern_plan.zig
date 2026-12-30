//! Checked wire representation of an immutable text-pattern plan.
const std = @import("std");
const text = @import("text_pattern.zig");

pub const none = std.math.maxInt(u32);

pub const Plan = struct {
    pattern: text.Pattern,
    fields: []const u32,
    strings: []const []const u8,

    pub fn field(self: Plan, hole: usize) u32 {
        return self.fields[hole * 2];
    }

    pub fn name(self: Plan, hole: usize) ?[]const u8 {
        const index = self.fields[hole * 2 + 1];
        return if (index == none) null else self.strings[index];
    }
};

/// A length-prefixed extra slice contains a segment-string base, a kind
/// string, and a pair (field index, name-string index) per hole. Segment
/// entries are contiguous in the string pool. Kind bytes are tag values;
/// the explicit u8 enum and validation permit zero-allocation typed access.
pub fn decode(strings: []const []const u8, extra: []const u32, index: usize) ?Plan {
    if (index >= extra.len) return null;
    const rest = extra[index + 1 ..];
    const size = extra[index];
    if (size < 2 or size > rest.len) return null;
    const words = rest[0..size];
    const base = words[0];
    const tag_index = words[1];
    if (base >= strings.len or tag_index >= strings.len) return null;
    const tags = strings[tag_index];
    const mappings = words[2..];
    if (mappings.len % 2 != 0 or tags.len != mappings.len / 2) return null;
    if (tags.len >= strings.len - base) return null;
    for (tags) |tag| if (tag > @backingInt(text.HoleKind.float)) return null;
    const pattern: text.Pattern = .{
        .segments = strings[base..][0 .. tags.len + 1],
        .holes = std.mem.bytesAsSlice(text.HoleKind, tags),
    };
    pattern.validate() catch return null;
    var i: usize = 0;
    while (i < mappings.len) : (i += 2) {
        const field_index = mappings[i];
        const name_index = mappings[i + 1];
        if ((field_index == none) != (name_index == none)) return null;
        if (name_index != none and (name_index >= strings.len or strings[name_index].len == 0 or !std.unicode.utf8ValidateSlice(strings[name_index]))) return null;
    }
    return .{ .pattern = pattern, .fields = mappings, .strings = strings };
}

test "encoded text plan admits only complete verified shapes" {
    const strings = [_][]const u8{ "", "=", "", "\x00\x01", "key", "value", "bad" };
    const words = [_]u32{ 6, 0, 3, 0, 4, 1, 5 };
    const decoded = decode(&strings, &words, 0).?;
    try std.testing.expect(try decoded.pattern.matches("foo=12"));
    try std.testing.expect(!(try decoded.pattern.matches("foo=a")));
    try std.testing.expectEqual(@as(u32, 1), decoded.field(1));
    try std.testing.expectEqualStrings("value", decoded.name(1).?);
    try std.testing.expect(decode(&strings, &words, words.len) == null);
    try std.testing.expect(decode(&strings, words[0 .. words.len - 1], 0) == null);
    var bad = words;
    bad[0] = none;
    try std.testing.expect(decode(&strings, &bad, 0) == null);
    bad = words;
    bad[1] = none;
    try std.testing.expect(decode(&strings, &bad, 0) == null);
    bad = words;
    bad[2] = 6;
    try std.testing.expect(decode(&strings, &bad, 0) == null);
    bad = words;
    bad[4] = none;
    try std.testing.expect(decode(&strings, &bad, 0) == null);
    bad = words;
    bad[4] = 99;
    try std.testing.expect(decode(&strings, &bad, 0) == null);
}
