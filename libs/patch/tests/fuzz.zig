//! Diffs, patches and merges against what they claim to do, on Zig's
//! coverage-guided fuzzer. `zig build fuzz` runs each target once over its
//! seeds. The git and GNU patch corpora hold the bytes they have to print.

const std = @import("std");
const patch = @import("patch");
const parallax = patch.parallax;
const Smith = std.testing.Smith;
const gpa = std.testing.allocator;

const max_lines = 9;

/// A text of few different lines, so that hunks have repeated context.
const Text = struct {
    buffer: [max_lines * 4]u8 = undefined,

    fn fill(self: *Text, smith: *Smith) []const u8 {
        const lines = [_][]const u8{ "a\n", "b\n", "\n", " \n", "-\n", "+a\n", "c {\n", "a\r\n", "@@\n" };
        var used: usize = 0;
        for (0..smith.valueRangeAtMost(u8, 0, max_lines)) |_| {
            const line = lines[smith.index(lines.len)];
            @memcpy(self.buffer[used..][0..line.len], line);
            used += line.len;
        }
        // The last line can lack its newline.
        if (used > 1 and self.buffer[used - 2] != '\n' and smith.value(bool)) used -= 1;
        return self.buffer[0..used];
    }

    /// `base` with a few of its lines changed.
    fn edit(self: *Text, base: []const u8, smith: *Smith) []const u8 {
        var used: usize = 0;
        var lines = std.mem.splitScalar(u8, base, '\n');
        while (lines.next()) |line| {
            if (lines.peek() == null and line.len == 0) break;
            const text: []const u8 = switch (smith.valueRangeAtMost(u8, 0, 9)) {
                0 => continue,
                1 => "x",
                2 => "y",
                3 => "a",
                else => line,
            };
            @memcpy(self.buffer[used..][0..text.len], text);
            self.buffer[used + text.len] = '\n';
            used += text.len + 1;
        }
        return self.buffer[0..used];
    }
};

/// The fewest lines that a script from `old` to `new` removes and adds.
fn distance(old: parallax.Lines, new: parallax.Lines) u32 {
    var row: [max_lines + 1]u32 = undefined;
    for (&row, 0..) |*cell, column| cell.* = @intCast(column);
    for (0..old.len()) |i| {
        var corner = row[0];
        row[0] += 1;
        for (0..new.len()) |j| {
            const same = std.mem.eql(u8, old.get(@intCast(i)), new.get(@intCast(j)));
            const next = if (same) corner else @min(row[j], row[j + 1]) + 1;
            corner = row[j + 1];
            row[j + 1] = next;
        }
    }
    return row[new.len()];
}

fn scripts(_: void, smith: *Smith) !void {
    var texts: [2]Text = undefined;
    const old = texts[0].fill(smith);
    const new = texts[1].fill(smith);
    var differ: parallax.Differ = .init(gpa);
    defer differ.deinit();
    const options: parallax.Options = .{
        .algorithm = smith.value(parallax.Algorithm),
        .minimal = smith.value(bool),
        .indent_heuristic = smith.value(bool),
        .max_work = .fromRaw(smith.valueRangeAtMost(u8, 0, 3)),
    };
    const diff = try differ.lines(old, new, options);
    var at_old: u32 = 0;
    var at_new: u32 = 0;
    var ops = diff.ops();
    while (ops.next()) |op| switch (op) {
        .equal => |same| {
            try std.testing.expectEqual(at_old, same.old);
            try std.testing.expectEqual(at_new, same.new);
            try std.testing.expectEqualStrings(diff.old.span(same.old, same.len), diff.new.span(same.new, same.len));
            at_old += same.len;
            at_new += same.len;
        },
        .delete => |gone| at_old += gone.len,
        .insert => |added| at_new += added.len,
        .replace => |change| {
            try std.testing.expectEqual(at_old, change.old_start);
            try std.testing.expectEqual(at_new, change.new_start);
            at_old += change.old_len;
            at_new += change.new_len;
        },
    };
    try std.testing.expectEqual(diff.old.len(), at_old);
    try std.testing.expectEqual(diff.new.len(), at_new);
    const stat = diff.stat();
    const fewest = distance(diff.old, diff.new);
    try std.testing.expect(stat.added + stat.removed >= fewest);
    if (options.algorithm == .myers and options.minimal and options.max_work.raw() == 0) {
        try std.testing.expectEqual(fewest, stat.added + stat.removed);
    }

    // The tokens of a change cover its lines.
    for (diff.changes) |change| {
        const refined = try differ.refine(diff, change, .{
            .tokens = smith.value(parallax.Tokens),
            .cleanup = smith.value(parallax.Cleanup),
        });
        try expectCovered(diff.old, change.old_start, change.old_len, refined.old);
        try expectCovered(diff.new, change.new_start, change.new_len, refined.new);
    }
}

fn expectCovered(lines: parallax.Lines, start: u32, len: u32, spans: []const parallax.Span) !void {
    var at = lines.start(start);
    const end = at + lines.span(start, len).len;
    for (spans) |span| {
        try std.testing.expectEqual(at, span.start);
        try std.testing.expect(span.len > 0);
        at += span.len;
        if (std.mem.findScalar(u8, lines.text[span.start..at], '\n')) |newline| try std.testing.expectEqual(span.len - 1, newline);
    }
    try std.testing.expectEqual(end, at);
}

fn bothWays(_: void, smith: *Smith) !void {
    var texts: [2]Text = undefined;
    const old = texts[0].fill(smith);
    const new = texts[1].fill(smith);
    var differ: parallax.Differ = .init(gpa);
    defer differ.deinit();
    const diff = try differ.lines(old, new, .{ .algorithm = smith.value(parallax.Algorithm) });
    const contexts = [_]u32{ 0, 1, 2, 3, std.math.maxInt(u32) };
    const functions = smith.value(bool);
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try parallax.writeUnified(&out.writer, diff, .{
        .hunks = .{
            .context = contexts[smith.index(contexts.len)],
            .inter_hunk_context = contexts[smith.index(contexts.len)],
            .function_context = functions,
        },
        .function_names = smith.value(bool),
        .files = .{ .old = "old", .new = "new" },
        .suppress_blank_empty = smith.value(bool),
    }, .{});
    errdefer std.debug.print("old \"{f}\" new \"{f}\"\n{s}", .{ std.zig.fmtString(old), std.zig.fmtString(new), out.written() });
    var parsed = try parallax.patch.parse(gpa, out.written(), .{});
    defer parsed.deinit();
    if (std.mem.eql(u8, old, new)) return std.testing.expectEqual(0, parsed.files.len);
    try std.testing.expectEqual(1, parsed.files.len);
    inline for (.{ .{ old, new, false }, .{ new, old, true } }) |way| {
        var applied: std.Io.Writer.Allocating = .init(gpa);
        defer applied.deinit();
        try parallax.patch.apply(gpa, &applied.writer, way[0], parsed.files[0], .{
            // A hunk cut at a function has less context at one end, which GNU
            // patch takes for an end of the file unless there is some fuzz.
            .fuzz = if (functions) max_lines else 0,
            .max_offset = 0,
            .reverse = way[2],
        }, null);
        try std.testing.expectEqualStrings(way[1], applied.written());
    }

    // XSH's own call gives the same hunks, for any context.
    const given = try patch.diffUnified(gpa, old, new, smith.valueRangeAtMost(i64, 0, std.math.maxInt(i64)), .{});
    defer gpa.free(given.text);
    var whole = try parallax.patch.parse(gpa, given.text, .{});
    defer whole.deinit();
    try std.testing.expectEqual(given.files, whole.files.len);
}

fn anyPatch(_: void, smith: *Smith) !void {
    var texts: Text = undefined;
    const base = texts.fill(smith);
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    const w = &out.writer;
    try w.writeAll("--- old\n+++ new\n");
    for (0..smith.valueRangeAtMost(u8, 1, 3)) |_| {
        const large = smith.valueRangeAtMost(u8, 0, 15) == 0;
        const start = if (large) smith.value(u32) else smith.valueRangeAtMost(u8, 0, 9);
        var counts: [2]u32 = @splat(0);
        var body: std.Io.Writer.Allocating = .init(gpa);
        defer body.deinit();
        for (0..smith.valueRangeAtMost(u8, 0, 6)) |_| {
            const line = [_][]const u8{ " a\n", "-a\n", "+a\n", " b\n", "-b\n", "+b\n", "\n", "\\ No newline at end of file\n", " \n" };
            const text = line[smith.index(line.len)];
            if (text[0] != '+' and text[0] != '\\') counts[0] += 1;
            if (text[0] != '-' and text[0] != '\\') counts[1] += 1;
            try body.writer.writeAll(text);
        }
        if (smith.valueRangeAtMost(u8, 0, 7) == 0) counts[smith.index(2)] = smith.value(u32);
        try w.print("@@ -{d},{d} +{d},{d} @@\n{s}", .{ start, counts[0], start, counts[1], body.written() });
    }
    for (0..smith.valueRangeAtMost(u8, 0, 2)) |_| out.written()[smith.index(out.written().len)] = smith.value(u8);

    var diagnostics: parallax.patch.Diagnostics = .{};
    var parsed = parallax.patch.parse(gpa, out.written(), .{ .diagnostics = &diagnostics }) catch {
        return std.testing.expect(diagnostics.line > 0);
    };
    defer parsed.deinit();
    for (parsed.files) |file| {
        var results: [9]parallax.patch.HunkResult = undefined;
        if (file.hunks.len > results.len) continue;
        var applied: std.Io.Writer.Allocating = .init(gpa);
        defer applied.deinit();
        var hint = false;
        const reverse = smith.value(bool);
        try parallax.patch.apply(gpa, &applied.writer, base, file, .{
            .fuzz = smith.valueRangeAtMost(u8, 0, 3),
            .max_offset = if (smith.value(bool)) smith.value(u32) else null,
            .reverse = reverse,
            .rejects = .skip,
            .reversed_hint = &hint,
        }, results[0..file.hunks.len]);
        // Each hunk that applied changes the length by what it adds and takes.
        var wanted: i64 = @intCast(base.len);
        var ends = false;
        for (file.hunks, results[0..file.hunks.len]) |hunk, result| for (hunk.lines) |line| {
            if (line.no_newline) ends = true;
            if (result == .rejected or line.kind == .context) continue;
            const len: i64 = @intCast(line.text.len);
            wanted += if ((line.kind == .added) != reverse) len else -len;
        };
        if (!ends and std.mem.endsWith(u8, base, "\n")) try std.testing.expectEqual(wanted, @as(i64, @intCast(applied.written().len)));
    }
}

fn merges(_: void, smith: *Smith) !void {
    var texts: [3]Text = undefined;
    const base = texts[0].fill(smith);
    const ours = texts[1].edit(base, smith);
    const theirs = texts[2].edit(base, smith);
    const options: parallax.merge.Options = .{
        .algorithm = smith.value(parallax.Algorithm),
        .style = smith.value(parallax.merge.Style),
        .level = smith.value(parallax.merge.Level),
    };
    errdefer std.debug.print("base \"{f}\" ours \"{f}\" theirs \"{f}\" {any}\n", .{ std.zig.fmtString(base), std.zig.fmtString(ours), std.zig.fmtString(theirs), options });
    var merged = try parallax.merge.mergeAlloc(gpa, base, ours, theirs, .{ .merge = options });
    defer merged.deinit();
    // Where one side changed nothing, the other is the answer.
    if (std.mem.eql(u8, ours, base)) try std.testing.expectEqualStrings(theirs, merged.bytes);
    if (std.mem.eql(u8, theirs, base)) try std.testing.expectEqualStrings(ours, merged.bytes);

    // The markers read back: each side alone is the merge resolved that way.
    var conflicts: u32 = 0;
    var side_ours: std.Io.Writer.Allocating = .init(gpa);
    defer side_ours.deinit();
    var side_theirs: std.Io.Writer.Allocating = .init(gpa);
    defer side_theirs.deinit();
    var parts = parallax.merge.parseMarkers(merged.bytes, .{});
    while (try parts.next()) |part| switch (part) {
        .text => |text| {
            try side_ours.writer.writeAll(text);
            try side_theirs.writer.writeAll(text);
        },
        .conflict => |conflict| {
            conflicts += 1;
            try std.testing.expectEqual(options.style != .merge, conflict.base != null);
            try side_ours.writer.writeAll(conflict.ours);
            try side_theirs.writer.writeAll(conflict.theirs);
        },
    };
    try std.testing.expectEqual(merged.conflicts, conflicts);
    inline for (.{ .{ .ours, &side_ours }, .{ .theirs, &side_theirs } }) |side| {
        var resolved = try parallax.merge.mergeAlloc(gpa, base, ours, theirs, .{ .merge = options, .write = .{ .resolve = side[0] } });
        defer resolved.deinit();
        // The marker after a last line without a newline gives it one.
        try std.testing.expectEqualStrings(
            std.mem.trimEnd(u8, resolved.bytes, "\n"),
            std.mem.trimEnd(u8, side[1].written(), "\n"),
        );
    }

    // Which side is ours decides nothing in a merge without a conflict.
    var swapped = try parallax.merge.mergeAlloc(gpa, base, theirs, ours, .{ .merge = options });
    defer swapped.deinit();
    if (merged.conflicts == 0 and swapped.conflicts == 0) try std.testing.expectEqualStrings(merged.bytes, swapped.bytes);
}

test "a script turns the old lines into the new ones" {
    try std.testing.fuzz({}, scripts, .{});
}

test "a patch applies both ways" {
    try std.testing.fuzz({}, bothWays, .{});
}

test "any patch applies or is refused, hunk by hunk" {
    try std.testing.fuzz({}, anyPatch, .{});
}

test "a merge keeps both sides" {
    try std.testing.fuzz({}, merges, .{});
}
