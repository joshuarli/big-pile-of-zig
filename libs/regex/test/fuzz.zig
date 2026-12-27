//! The linear engine against `Backtrack`, regex-lite's own algorithm, with
//! the options that ZXSH uses. `zig build fuzz` runs this and the donor's
//! properties, which hold its engines against each other.
const std = @import("std");
const regex = @import("regex");
const testing = std.testing;
const Smith = testing.Smith;

const options: regex.Options = .{ .python_classes = true, .lookaround = true };

const atoms = [_][]const u8{
    "a",    "b",    "A",    "é",   "1",      "_",         " ",         "\\n",  ".",     "[ab]",       "[^a]",      "[a-c1]",
    "\\d",  "\\w",  "\\s",  "\\D", "\\W",    "\\S",       "[\\w-]",    "[^\\s]", "[[:alpha:]]", "[^é1]", "\\x61", "\\u{e9}",
    "^",    "$",    "\\b",  "\\B", "\\A",    "\\z",       "",          "(?i)", "(?s)",  "(?m)",       "(?u)",      "(?x)",
    "(?-u)", "(?U)", "(?R)", "\\.", "[é-ü]", "[[:^digit:]]", "\\b{start}", "\\<",
};
const groups = [_][]const u8{ "(", "(", "(?:", "(?i:", "(?s-i:", "(?m:", "(?u:", "(?-u:", "(?x: ", "(?U:", "(?P<n>", "(?<m>", "(?=", "(?!", "(?<=", "(?<!" };
const counts = [_][]const u8{ "*", "+", "?", "*?", "+?", "??", "{0,2}", "{1,3}?", "{2}", "{0}", "{1,}", "{1, 2}" };
const pieces = [_][]const u8{ "a", "b", "c", "A", "B", "1", "_", " ", "-", ".", "\n", "\r\n", "é", "É", "\u{212a}", "\u{1f600}", "\u{661}", "\u{a0}" };

fn write(arena: std.mem.Allocator, smith: *Smith, out: *std.ArrayList(u8), depth: usize) !void {
    switch (if (depth == 0) 0 else smith.valueRangeAtMost(u8, 0, 4)) {
        0 => try out.appendSlice(arena, atoms[smith.index(atoms.len)]),
        1 => {
            try write(arena, smith, out, depth - 1);
            try out.append(arena, '|');
            try write(arena, smith, out, depth - 1);
        },
        2 => {
            try out.appendSlice(arena, groups[smith.index(groups.len)]);
            try write(arena, smith, out, depth - 1);
            try out.append(arena, ')');
            if (smith.value(bool)) try out.appendSlice(arena, counts[smith.index(counts.len)]);
        },
        3 => {
            try out.appendSlice(arena, atoms[smith.index(atoms.len)]);
            try out.appendSlice(arena, counts[smith.index(counts.len)]);
        },
        else => {
            try write(arena, smith, out, depth - 1);
            try write(arena, smith, out, depth - 1);
        },
    }
}

/// A pattern from the grammar above, or at times any text.
fn patternOf(arena: std.mem.Allocator, smith: *Smith) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    if (smith.valueRangeAtMost(u8, 0, 3) == 0) {
        const signs = "ab1 ()[]{}|*+?^$.\\-&~:<>=!,#PsimuxUR_wWdDsSbB09";
        for (0..smith.valueRangeAtMost(u8, 0, 12)) |_| try out.append(arena, signs[smith.index(signs.len)]);
    } else try write(arena, smith, &out, 3);
    return out.items;
}

fn hasAny(text: []const u8, parts: []const []const u8) bool {
    return for (parts) |part| {
        if (std.mem.indexOf(u8, text, part) != null) break true;
    } else false;
}

fn agreement(_: void, smith: *Smith) !void {
    const gpa = testing.allocator;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const written = try patternOf(arena, smith);
    var text: std.ArrayList(u8) = .empty;
    for (0..smith.valueRangeAtMost(u8, 0, 8)) |_| try text.appendSlice(arena, pieces[smith.index(pieces.len)]);
    errdefer std.debug.print("/{s}/ on \"{f}\"\n", .{ written, std.zig.fmtString(text.items) });

    const refused = try regex.Backtrack.refusal(gpa, written);
    // The linear engine takes a count with spaces only in this form.
    const pattern = try regex.Backtrack.unspaced(arena, written) orelse written;
    var linear = regex.Regex.compile(gpa, pattern, options) catch |err| switch (err) {
        error.OutOfMemory => return err,
        error.Unsupported, error.TooLarge => return,
        error.Invalid => {
            // It can't tell which way `a(?U)*` turns.
            if (std.mem.indexOf(u8, pattern, "U)") != null) return;
            errdefer std.debug.print("only the linear engine refuses it\n", .{});
            return testing.expect(refused != null);
        },
    };
    defer linear.deinit();
    if (refused) |message| {
        std.debug.print("only regex-lite refuses it: {s}\n", .{message});
        return error.TestUnexpectedResult;
    }
    // The assertion holds everywhere, and makes `compile` take the pattern.
    var message: []const u8 = "";
    var slow = (try regex.Backtrack.compile(gpa, try std.mem.concat(arena, u8, &.{ pattern, "(?=)" }), &message)) orelse return;
    defer slow.deinit();
    try testing.expectEqual(slow.captureCount(), linear.captureCount());

    var cache = try linear.cache(gpa);
    defer cache.deinit();
    var slow_cache: regex.Backtrack.Cache = try .init(gpa, &slow);
    defer slow_cache.deinit();
    const spans = try arena.alloc(?regex.Span, linear.captureCount());
    const found = slow.search(&slow_cache, text.items, 0) catch |err| switch (err) {
        error.BacktrackLimit => return,
        error.OutOfMemory => return err,
    };
    try testing.expectEqual(found, try linear.captures(&cache, text.items, spans));
    try testing.expectEqual(found, try linear.isMatch(&cache, text.items));
    // A repeated group that can be empty ends on another turn in the one than
    // in the other. regex-lite's two engines differ so too.
    const loose = hasAny(pattern, &.{ ")*", ")+", "){", "x" }) and
        hasAny(pattern, &.{ "*", "?", "^", "$", "{0", "\\b", "\\B", "\\A", "\\z", "\\<", "|", "()" });
    if (found) for (spans, 0..) |span, index| {
        errdefer std.debug.print("group {d}\n", .{index});
        if (index == 0 or !loose) try testing.expectEqual(slow_cache.group(index), span);
    };

    var matches = linear.findAll(&cache, text.items);
    var slow_matches: regex.Backtrack.Matches = .{ .program = &slow, .cache = &slow_cache, .haystack = text.items };
    while (slow_matches.next() catch return) |span| try testing.expectEqual(@as(?regex.Span, span), try matches.next());
    try testing.expectEqual(null, try matches.next());

    const templates = [_][]const u8{ "<$0>", "$1", "${n}-$m", "$1a$$", "${2}${", "$" };
    const template = if (loose) "<$0>" else templates[smith.index(templates.len)];
    errdefer std.debug.print("template {s}\n", .{template});
    var output: std.Io.Writer.Allocating = .init(arena);
    _ = try linear.replace(&cache, &output.writer, text.items, template, spans, null);
    var slow_output: std.Io.Writer.Allocating = .init(arena);
    try slow.replace(&slow_cache, &slow_output.writer, text.items, template);
    try testing.expectEqualStrings(slow_output.written(), output.written());
}

test "the linear engine finds what regex-lite's algorithm finds" {
    try testing.fuzz({}, agreement, .{});
}
