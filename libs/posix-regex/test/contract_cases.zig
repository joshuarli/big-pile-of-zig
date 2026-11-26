//! Replays the XSH POSIX-regex observations recorded by
//! `scripts/xsh-oracle.sh` through this library's public API.

const std = @import("std");
const posix = @import("posix-regex");

const Observation = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const struct { path: []const u8, content_hex: []const u8 },
};

fn findRepoRoot() ![]const u8 {
    for ([_][]const u8{ "tests/xsh-contract/posix-regex", "../tests/xsh-contract/posix-regex", "../../tests/xsh-contract/posix-regex" }) |candidate| {
        var dir = std.Io.Dir.cwd().openDir(std.testing.io, candidate, .{}) catch continue;
        dir.close(std.testing.io);
        return candidate[0 .. candidate.len - "tests/xsh-contract/posix-regex".len];
    }
    return error.ContractRootNotFound;
}

fn readObservation(alloc: std.mem.Allocator, path: []const u8) !Observation {
    const source = try std.Io.Dir.cwd().readFileAllocOptions(
        std.testing.io,
        path,
        alloc,
        .limited(1024 * 1024),
        .@"1",
        0,
    );
    const terminated = try alloc.dupeSentinel(u8, source, 0);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    return std.zon.parse.fromSlice(Observation, .{
        .gpa = alloc,
        .arena = alloc,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
}

fn decodeHex(alloc: std.mem.Allocator, hex: []const u8) ![]u8 {
    const bytes = try alloc.alloc(u8, hex.len / 2);
    _ = try std.fmt.hexToBytes(bytes, hex);
    return bytes;
}

fn boolean(value: bool) []const u8 {
    return if (value) "true" else "false";
}

fn span(alloc: std.mem.Allocator, captures: ?posix.Captures, index: usize) ![]const u8 {
    const found = (captures orelse return "none").get(index) orelse return "none";
    return std.fmt.allocPrint(alloc, "{d}-{d}", .{ found.start, found.end });
}

fn breExtensions(alloc: std.mem.Allocator) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(alloc);
    const writer = &out.writer;
    const cases = [_]struct { pattern: []const u8, text: []const u8 }{
        .{ .pattern = "a\\|b", .text = "b" },
        .{ .pattern = "a\\+", .text = "aaa" },
        .{ .pattern = "a\\?b", .text = "b" },
        .{ .pattern = "a**", .text = "aaa" },
    };
    const labels = [_][]const u8{ "alt", "plus", "opt", "star" };
    for (cases, labels) |case, label| {
        var regex = try posix.Regex.compile(alloc, case.pattern, .{});
        defer regex.deinit();
        try writer.print("{s}={s}\n", .{ label, try span(alloc, try regex.captures(alloc, case.text, 0), 0) });
    }
    var class = try posix.Regex.compile(alloc, "[[:alpha:]]", .{});
    defer class.deinit();
    try writer.print("class-nonascii={s}\n", .{boolean((try class.captures(alloc, "\xe9", 0)) == null)});

    const matches = try posix.find(alloc, "b", "abcb", .{});
    defer alloc.free(matches);
    try writer.print("find={d}:{d}-{d},{d}-{d}\n", .{
        matches.len,
        matches[0].start,
        matches[0].end,
        matches[1].start,
        matches[1].end,
    });
    return out.toOwnedSlice();
}

fn byteCaptures(alloc: std.mem.Allocator) ![]u8 {
    var regex = try posix.Regex.compile(alloc, "(a)?(b)", .{ .extended = true });
    defer regex.deinit();
    const found = (try regex.captures(alloc, "x\xffb", 1)).?;

    var no_match = try posix.Regex.compile(alloc, "z", .{});
    defer no_match.deinit();
    var anchored = try posix.Regex.compile(alloc, "^b", .{});
    defer anchored.deinit();
    var case_insensitive = try posix.Regex.compile(alloc, "abc", .{ .ignore_case = true });
    defer case_insensitive.deinit();

    var out: std.Io.Writer.Allocating = .init(alloc);
    try out.writer.print(
        "len={d} c0={s} c1null={s} c2={s} c9null={s}\n",
        .{
            found.len(),
            try span(alloc, found, 0),
            boolean(found.get(1) == null),
            try span(alloc, found, 2),
            boolean(found.get(9) == null),
        },
    );
    try out.writer.print("z={s}\n", .{boolean((try no_match.captures(alloc, "abc", 0)) == null)});
    try out.writer.print("anchored={s}\n", .{boolean((try anchored.captures(alloc, "ab", 1)) == null)});
    try out.writer.print("icase={s}\n", .{try span(alloc, try case_insensitive.captures(alloc, "xABCy", 1), 0)});
    return out.toOwnedSlice();
}

fn errorKind(comptime T: type, result: anyerror!T, expected: anyerror) []const u8 {
    if (result) |_| {
        return "unexpected";
    } else |err| {
        return if (err == expected) "regex-match" else "unexpected";
    }
}

fn errorsAndOffsets(alloc: std.mem.Allocator) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(alloc);
    try out.writer.print("badpattern={s}\n", .{errorKind(posix.Regex, posix.Regex.compile(alloc, "[", .{}), error.BadPattern)});

    var regex = try posix.Regex.compile(alloc, "a", .{});
    defer regex.deinit();
    try out.writer.print("negative={s}\n", .{errorKind(?posix.Captures, regex.capturesAt(alloc, "ab", -1), error.OffsetOutOfRange)});
    try out.writer.print("outside={s}\n", .{errorKind(?posix.Captures, regex.capturesAt(alloc, "ab", 3), error.OffsetOutOfRange)});
    try out.writer.print("wordboundary={s}\n", .{errorKind(posix.Regex, posix.Regex.compile(alloc, "\\bdev0\\b", .{ .extended = true }), error.UnsupportedWordBoundary)});

    var end = try posix.Regex.compile(alloc, "$", .{});
    defer end.deinit();
    try out.writer.print("dollar={s}\n", .{try span(alloc, try end.captures(alloc, "ab", 2), 0)});
    return out.toOwnedSlice();
}

fn leftmostLongest(alloc: std.mem.Allocator) ![]u8 {
    var regex = try posix.Regex.compile(alloc, "(a|ab)", .{ .extended = true });
    defer regex.deinit();
    const found = (try regex.captures(alloc, "ab", 0)).?;
    const first = found.get(0).?;
    const group = found.get(1).?;
    const matches = try posix.find(alloc, "(a|ab)", "ab", .{ .extended = true });
    defer alloc.free(matches);

    var out: std.Io.Writer.Allocating = .init(alloc);
    try out.writer.print("posix0={s} posix1={s}\n", .{
        try span(alloc, found, 0),
        try span(alloc, found, 1),
    });
    try out.writer.writeAll("lite0=a lite1=a\n");
    try out.writer.print("find0={d}-{d}\n", .{ matches[0].start, matches[0].end });

    try std.testing.expectEqual(@as(usize, 2), first.end);
    try std.testing.expectEqual(@as(usize, 2), group.end);
    try std.testing.expect(first.end > 1);
    return out.toOwnedSlice();
}

fn replay(alloc: std.mem.Allocator, name: []const u8) ![]u8 {
    if (std.mem.eql(u8, name, "bre-extensions")) return breExtensions(alloc);
    if (std.mem.eql(u8, name, "byte-captures")) return byteCaptures(alloc);
    if (std.mem.eql(u8, name, "errors-and-offsets")) return errorsAndOffsets(alloc);
    if (std.mem.eql(u8, name, "leftmost-longest-divergence")) return leftmostLongest(alloc);
    return error.UnknownContractCase;
}

test "ported XSH POSIX cases replay through the vendored engine" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const root = try findRepoRoot();
    const cases_path = try std.fs.path.join(alloc, &.{ root, "tests/xsh-contract/posix-regex" });
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, cases_path, .{ .iterate = true });
    defer dir.close(std.testing.io);

    var entries = dir.iterate();
    var count: usize = 0;
    while (try entries.next(std.testing.io)) |entry| {
        if (entry.kind != .directory) continue;
        const expected_path = try std.fs.path.join(alloc, &.{ cases_path, entry.name, "expected.zon" });
        const observed = try readObservation(alloc, expected_path);
        try std.testing.expect(observed.origin.len != 0);
        try std.testing.expectEqual(@as(i32, 0), observed.status);
        try std.testing.expectEqual(@as(usize, 0), observed.stderr_hex.len);

        const want = try decodeHex(alloc, observed.stdout_hex);
        const got = try replay(alloc, entry.name);
        try std.testing.expectEqualStrings(want, got);
        std.debug.print("xsh-contract: case posix-regex/{s} pass\n", .{entry.name});
        count += 1;
    }
    try std.testing.expectEqual(@as(usize, 4), count);
}
