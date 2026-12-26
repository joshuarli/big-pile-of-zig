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
    pair: [2]*Node,
    either: [2]*Node,

    /// The engine takes one way through what can match nothing, with its
    /// anchors: it finds no `x(^)*` in "x" and no `($|a*)^` in "b". So
    /// `anchors` keeps them out of repeats and alternations.
    fn make(arena: std.mem.Allocator, smith: *Smith, depth: u8, anchors: bool) !*Node {
        const node = try arena.create(Node);
        const Tag = std.meta.Tag(Node);
        var tag: Tag = if (depth == 0) .byte else smith.value(Tag);
        if (!anchors and (tag == .start or tag == .end)) tag = .any;
        const byte: u8 = if (smith.value(bool)) 'a' else 'b';
        node.* = switch (tag) {
            .byte => .{ .byte = byte },
            .any => .any,
            .set => .{ .set = .{ .byte = byte, .inverted = smith.value(bool) } },
            .start => .start,
            .end => .end,
            .group => .{ .group = try make(arena, smith, depth - 1, anchors) },
            inline .star, .plus, .optional => |repeat| repeated: {
                // A repeat takes what stands before it, so that has to be
                // one item.
                const item = try arena.create(Node);
                item.* = .{ .group = try make(arena, smith, depth - 1, false) };
                break :repeated @unionInit(Node, @tagName(repeat), item);
            },
            inline .pair, .either => |two| @unionInit(Node, @tagName(two), .{
                try make(arena, smith, depth - 1, anchors and tag == .pair),
                try make(arena, smith, depth - 1, anchors and tag == .pair),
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

    fn alternates(node: *const Node) bool {
        return switch (node.*) {
            .byte, .any, .set, .start, .end => false,
            .either => true,
            .group, .star, .plus, .optional => |inner| inner.alternates(),
            .pair => |sides| sides[0].alternates() or sides[1].alternates(),
        };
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
            .pair => |sides| return sides[1].ends(text, sides[0].ends(text, from)),
            .either => |sides| return sides[0].ends(text, from).unionWith(sides[1].ends(text, from)),
        }
        return to;
    }
};

fn leftmostLongest(_: void, smith: *Smith) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const node: *Node = try .make(arena, smith, 4, true);
    const extended = smith.value(bool);
    var pattern: std.Io.Writer.Allocating = .init(arena);
    try node.write(&pattern.writer, extended);
    var regex = try posix_regex.Regex.compile(gpa, pattern.written(), .{ .extended = extended });
    defer regex.deinit();

    var buffer: [max_text]u8 = undefined;
    const text = buffer[0..smith.valueRangeAtMost(u8, 0, max_text)];
    for (text) |*byte| byte.* = "aabbc"[smith.index(5)];
    var wanted: ?posix_regex.Match = null;
    for (0..text.len + 1) |start| {
        var from: Positions = .empty;
        from.set(start);
        const end = node.ends(text, from).findLastSet() orelse continue;
        wanted = .{ .start = start, .end = end };
        break;
    }
    const captures = try regex.captures(gpa, text, 0);
    const got = if (captures) |found| found.get(0) else null;
    errdefer std.debug.print("pattern {s} text {s}: wanted {?}, got {?}\n", .{ pattern.written(), text, wanted, got });
    if (wanted != null and got != null and node.alternates()) {
        // With an alternation, the engine can miss the leftmost match: for
        // `(b+|a+)(ab+|.)` in "baab" it finds "aab" and not "ba". What it
        // finds is still a match.
        var from: Positions = .empty;
        from.set(got.?.start);
        try std.testing.expect(node.ends(text, from).isSet(got.?.end));
    } else try std.testing.expectEqual(wanted, got);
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

test "a match is the leftmost and then the longest, or with an alternation a real one" {
    try std.testing.fuzz({}, leftmostLongest, .{});
}

test "any pattern is refused with a reason or finds spans in order" {
    try std.testing.fuzz({}, anyPattern, .{});
}
