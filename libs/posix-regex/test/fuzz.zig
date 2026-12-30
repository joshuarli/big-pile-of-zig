//! The engine against a plain matcher that follows the POSIX rule word for
//! word, on Zig's coverage-guided fuzzer. `zig build fuzz` runs each target
//! once over its seeds.

const std = @import("std");
const posix_regex = @import("posix-regex");
const Smith = std.testing.Smith;
const gpa = std.testing.allocator;

const max_text = 12;
/// The positions of a text, its end among them.
const Positions = std.bit_set.Integer(max_text + 1);

const Node = union(enum) {
    byte: u8,
    any,
    set: struct { byte: u8, inverted: bool },
    start,
    end,
    group: *Node,
    star: *Node,
    plus: *Node,
    optional: *Node,
    counted: struct { inner: *Node, min: u8, max: ?u8 },
    pair: [2]*Node,
    either: [2]*Node,

    /// Generate anchors at any depth, including repeated nullable
    /// alternations. Counted repetitions are deliberately small; nested
    /// counts and unbounded tails still exercise the expression algebra.
    fn make(arena: std.mem.Allocator, smith: *Smith, depth: u8) !*Node {
        const node = try arena.create(Node);
        const Tag = std.meta.Tag(Node);
        const tag: Tag = if (depth == 0) .byte else smith.value(Tag);
        const byte: u8 = if (smith.value(bool)) 'a' else 'b';
        node.* = switch (tag) {
            .byte => .{ .byte = byte },
            .any => .any,
            .set => .{ .set = .{ .byte = byte, .inverted = smith.value(bool) } },
            .start => .start,
            .end => .end,
            .group => .{ .group = try make(arena, smith, depth - 1) },
            inline .star, .plus, .optional => |repeat| repeated: {
                // A repeat takes what stands before it, so that has to be
                // one item.
                const item = try arena.create(Node);
                item.* = .{ .group = try make(arena, smith, depth - 1) };
                break :repeated @unionInit(Node, @tagName(repeat), item);
            },
            .counted => blk: {
                const item = try arena.create(Node);
                item.* = .{ .group = try make(arena, smith, depth - 1) };
                const min = smith.valueRangeAtMost(u8, 0, 3);
                break :blk .{ .counted = .{
                    .inner = item,
                    .min = min,
                    .max = if (smith.value(bool)) null else smith.valueRangeAtMost(u8, min, 3),
                } };
            },
            inline .pair, .either => |two| @unionInit(Node, @tagName(two), .{
                try make(arena, smith, depth - 1),
                try make(arena, smith, depth - 1),
            }),
        };
        // In a pair, an alternation is one item only inside a group.
        if (node.* == .pair) for (&node.pair) |*side| if (side.*.* == .either) {
            const item = try arena.create(Node);
            item.* = .{ .group = side.* };
            side.* = item;
        };
        return node;
    }

    fn write(node: *const Node, out: *std.Io.Writer, extended: bool) !void {
        const escape: []const u8 = if (extended) "" else "\\";
        switch (node.*) {
            .byte => |byte| try out.writeByte(byte),
            .any => try out.writeByte('.'),
            .set => |set| try out.print("[{s}{c}]", .{ if (set.inverted) "^" else "", set.byte }),
            // Without a group, a BRE takes these as text in most places.
            .start => try out.writeAll(if (extended) "^" else "\\(^\\)"),
            .end => try out.writeAll(if (extended) "$" else "\\($\\)"),
            .group => |inner| {
                try out.print("{s}(", .{escape});
                try inner.write(out, extended);
                try out.print("{s})", .{escape});
            },
            .star, .plus, .optional => |inner| {
                try inner.write(out, extended);
                try out.writeAll(switch (node.*) {
                    .star => "*",
                    .plus => if (extended) "+" else "\\+",
                    else => if (extended) "?" else "\\?",
                });
            },
            .counted => |repeat| {
                try repeat.inner.write(out, extended);
                try out.print("{s}{{{d}", .{ escape, repeat.min });
                if (repeat.max) |max| {
                    if (max != repeat.min) try out.print(",{d}", .{max});
                } else try out.writeByte(',');
                try out.print("{s}}}", .{escape});
            },
            .pair => |sides| for (sides) |side| try side.write(out, extended),
            .either => |sides| {
                try sides[0].write(out, extended);
                try out.print("{s}|", .{escape});
                try sides[1].write(out, extended);
            },
        }
    }

    /// Every position where a match of `node` that starts at one of `from`
    /// can end.
    fn ends(node: *const Node, text: []const u8, from: Positions) Positions {
        var to: Positions = .empty;
        var starts = from.iterator(.{});
        switch (node.*) {
            .byte => |byte| while (starts.next()) |at| {
                if (at < text.len and text[at] == byte) to.set(at + 1);
            },
            .any => while (starts.next()) |at| {
                if (at < text.len) to.set(at + 1);
            },
            .set => |set| while (starts.next()) |at| {
                if (at < text.len and (text[at] == set.byte) != set.inverted) to.set(at + 1);
            },
            .start => to.setValue(0, from.isSet(0)),
            .end => to.setValue(text.len, from.isSet(text.len)),
            .group => |inner| return inner.ends(text, from),
            .star, .plus => |inner| {
                if (node.* == .star) to = from;
                var next = inner.ends(text, from);
                while (!next.subsetOf(to)) {
                    to.setUnion(next);
                    next = inner.ends(text, to);
                }
            },
            .optional => |inner| return from.unionWith(inner.ends(text, from)),
            .counted => |repeat| {
                // First require exactly min occurrences. Finite counts
                // retain only endpoints reachable within [min, max].
                // Never substitute an unrestricted closure for a finite count.
                var exact = from;
                for (0..repeat.min) |_| exact = repeat.inner.ends(text, exact);
                to = exact;
                if (repeat.max) |max| {
                    for (repeat.min..max) |_| {
                        exact = repeat.inner.ends(text, exact);
                        to.setUnion(exact);
                    }
                } else {
                    // Only the unbounded suffix takes a least fixed point.
                    var next = repeat.inner.ends(text, to);
                    while (!next.subsetOf(to)) {
                        to.setUnion(next);
                        next = repeat.inner.ends(text, to);
                    }
                }
            },
            .pair => |sides| return sides[1].ends(text, sides[0].ends(text, from)),
            .either => |sides| return sides[0].ends(text, from).unionWith(sides[1].ends(text, from)),
        }
        return to;
    }
};

fn leftmostLongestOracle(node: *const Node, text: []const u8) ?posix_regex.Match {
    for (0..text.len + 1) |start| {
        var from: Positions = .empty;
        from.set(start);
        const end = node.ends(text, from).findLastSet() orelse continue;
        return .{ .start = start, .end = end };
    }
    return null;
}

fn leftmostLongest(_: void, smith: *Smith) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const node: *Node = try .make(arena, smith, 4);
    const extended = smith.value(bool);
    var pattern: std.Io.Writer.Allocating = .init(arena);
    try node.write(&pattern.writer, extended);
    var regex = try posix_regex.Regex.compile(gpa, pattern.written(), .{ .extended = extended });
    defer regex.deinit();

    var buffer: [max_text]u8 = undefined;
    const text = buffer[0..smith.valueRangeAtMost(u8, 0, max_text)];
    for (text) |*byte| byte.* = "aabbc"[smith.index(5)];
    const wanted = leftmostLongestOracle(node, text);
    const captures = try regex.captures(gpa, text, 0);
    const got = if (captures) |found| found.get(0) else null;
    errdefer std.debug.print("pattern {s} text {s}: wanted {?}, got {?}\n", .{ pattern.written(), text, wanted, got });
    try std.testing.expectEqual(wanted, got);
    // A group lies inside the match.
    if (captures) |found| for (1..found.len()) |index| {
        const group = found.get(index) orelse continue;
        try std.testing.expect(group.start >= got.?.start and group.start <= group.end and group.end <= got.?.end);
    };
}

fn anyPattern(_: void, smith: *Smith) !void {
    var storage: [14]u8 = undefined;
    const pattern = storage[0..smith.valueRangeAtMost(u8, 0, storage.len)];
    for (pattern) |*byte| {
        const alphabet = "aab.*+?()[]|^$\\{}1,-:=";
        byte.* = if (smith.valueRangeAtMost(u8, 0, 7) == 0) smith.value(u8) else alphabet[smith.index(alphabet.len)];
    }
    var buffer: [8]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    for (text) |*byte| if (byte.* == 0) {
        byte.* = 'a';
    };
    const flags: posix_regex.Flags = .{
        .extended = smith.value(bool),
        .ignore_case = smith.value(bool),
        .host_dialect = smith.value(bool),
    };
    const refusal = try posix_regex.refusal(gpa, pattern, flags);
    defer if (refusal) |message| gpa.free(message);
    var regex = posix_regex.Regex.compile(gpa, pattern, flags) catch {
        return std.testing.expect(refusal.?.len > 0);
    };
    defer regex.deinit();
    try std.testing.expectEqual(null, refusal);

    const found = try posix_regex.find(gpa, pattern, text, flags);
    defer gpa.free(found);
    var from: usize = 0;
    for (found) |match| {
        try std.testing.expect(match.start >= from and match.start <= match.end and match.end <= text.len);
        const captures = (try regex.captures(gpa, text, from)) orelse return error.MatchLost;
        try std.testing.expectEqual(match, captures.get(0).?);
        from = if (match.end > match.start) match.end else match.end + 1;
    }
}

fn expectEnds(node: *const Node, text: []const u8, start: usize, expected: []const usize) !void {
    var from: Positions = .empty;
    from.set(start);
    var wanted: Positions = .empty;
    for (expected) |end| wanted.set(end);
    try std.testing.expectEqual(wanted, node.ends(text, from));
}

test "position oracle respects finite counts and nullable unbounded closure" {
    var a: Node = .{ .byte = 'a' };
    var start: Node = .start;
    var nullable: Node = .{ .either = .{ &start, &a } };
    var group: Node = .{ .group = &nullable };
    var counted: Node = .{ .counted = .{ .inner = &group, .min = 2, .max = 2 } };
    try expectEnds(&counted, "aaa", 0, &.{ 0, 1, 2 });
    try expectEnds(&counted, "aaa", 1, &.{3});
    counted.counted.min = 1;
    try expectEnds(&counted, "aaa", 0, &.{ 0, 1, 2 });
    counted.counted.min = 0;
    counted.counted.max = 0;
    try expectEnds(&counted, "aaa", 2, &.{2});
    counted.counted.min = 2;
    counted.counted.max = null;
    try expectEnds(&counted, "aaa", 0, &.{ 0, 1, 2, 3 });
    try expectEnds(&counted, "aaa", 3, &.{});

    var b: Node = .{ .byte = 'b' };
    var any: Node = .any;
    var two_b: Node = .{ .counted = .{ .inner = &b, .min = 2, .max = 2 } };
    var optional: Node = .{ .optional = &two_b };
    var pair: Node = .{ .pair = .{ &optional, &any } };
    var twice: Node = .{ .counted = .{ .inner = &pair, .min = 2, .max = 2 } };
    var nested: Node = .{ .pair = .{ &twice, &any } };
    try std.testing.expectEqual(posix_regex.Match{ .start = 0, .end = 3 }, leftmostLongestOracle(&nested, "abbb").?);
}

test "counted syntax is escaped in BRE and unescaped in ERE" {
    var start: Node = .start;
    var group: Node = .{ .group = &start };
    var repeat: Node = .{ .counted = .{ .inner = &group, .min = 2, .max = 2 } };
    const formats = [_]struct { extended: bool, max: ?u8, expected: []const u8 }{
        .{ .extended = true, .max = 2, .expected = "(^){2}" },
        .{ .extended = true, .max = 3, .expected = "(^){2,3}" },
        .{ .extended = true, .max = null, .expected = "(^){2,}" },
        .{ .extended = false, .max = 2, .expected = "\\(\\(^\\)\\)\\{2\\}" },
        .{ .extended = false, .max = 3, .expected = "\\(\\(^\\)\\)\\{2,3\\}" },
        .{ .extended = false, .max = null, .expected = "\\(\\(^\\)\\)\\{2,\\}" },
    };
    for (formats) |format| {
        repeat.counted.max = format.max;
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        try repeat.write(&out.writer, format.extended);
        try std.testing.expectEqualStrings(format.expected, out.written());
    }
}

test "nullable anchors and nested counts preserve the original GNU witnesses" {
    // Independent BRE and ERE regexec oracle yields these exact spans,
    // including the zero-length match which grep -o cannot display.
    const cases = [_]struct { pattern: []const u8, text: []const u8, extended: bool, end: usize }{
        .{ .pattern = "x(^)*", .text = "x", .extended = true, .end = 1 },
        .{ .pattern = "($|.*)^", .text = "ba", .extended = true, .end = 0 },
        .{ .pattern = "($|a*)^", .text = "b", .extended = true, .end = 0 },
        .{ .pattern = "((b{2})?.){2}.", .text = "abbb", .extended = true, .end = 3 },
        .{ .pattern = "x\\(\\(^\\)\\)*", .text = "x", .extended = false, .end = 1 },
        .{ .pattern = "\\(\\($\\)\\|.*\\)\\(^\\)", .text = "ba", .extended = false, .end = 0 },
        .{ .pattern = "\\(\\($\\)\\|a*\\)\\(^\\)", .text = "b", .extended = false, .end = 0 },
        .{ .pattern = "\\(\\(b\\{2\\}\\)\\?.\\)\\{2\\}.", .text = "abbb", .extended = false, .end = 3 },
    };
    for (cases) |case| {
        var regex = try posix_regex.Regex.compile(gpa, case.pattern, .{ .extended = case.extended });
        defer regex.deinit();
        const want: ?posix_regex.Match = .{ .start = 0, .end = case.end };
        const captures = try regex.captures(gpa, case.text, 0);
        const got = if (captures) |found| found.get(0) else null;
        errdefer std.debug.print("pattern {s} text {s}: wanted {?}, got {?}\n", .{ case.pattern, case.text, want, got });
        try std.testing.expectEqual(want, got);
    }
}

test "a match is the leftmost and then the longest" {
    try std.testing.fuzz({}, leftmostLongest, .{});
}

test "any pattern is refused with a reason or finds spans in order" {
    try std.testing.fuzz({}, anyPattern, .{});
}
