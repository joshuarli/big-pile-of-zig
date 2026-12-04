const std = @import("std");
const xsh = @import("xsh.zig");

const testing = std.testing;

const Effect = struct {
    path: []const u8,
    content_hex: []const u8,
};

const Expected = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const Effect,
};

const Recorded = struct {
    expected: Expected,
    stdout: []u8,
    stderr: []u8,
};

fn readFile(allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAllocOptions(
        testing.io,
        path,
        allocator,
        .limited(4 * 1024 * 1024),
        .@"1",
        0,
    );
}

fn recorded(path: []const u8, allocator: std.mem.Allocator) !Recorded {
    const source = try readFile(allocator, path);
    const terminated = try allocator.dupeSentinel(u8, source, 0);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    const expected = try std.zon.parse.fromSlice(Expected, .{
        .gpa = allocator,
        .arena = allocator,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
    try testing.expect(expected.origin.len != 0);
    const stdout = try allocator.alloc(u8, expected.stdout_hex.len / 2);
    _ = try std.fmt.hexToBytes(stdout, expected.stdout_hex);
    const stderr = try allocator.alloc(u8, expected.stderr_hex.len / 2);
    _ = try std.fmt.hexToBytes(stderr, expected.stderr_hex);
    return .{ .expected = expected, .stdout = stdout, .stderr = stderr };
}

fn appendLine(out: *std.ArrayList(u8), allocator: std.mem.Allocator, line: []const u8) !void {
    try out.appendSlice(allocator, line);
    try out.append(allocator, '\n');
}

fn appendJoined(
    out: *std.ArrayList(u8),
    allocator: std.mem.Allocator,
    name: []const u8,
    parts: []const []const u8,
) !void {
    try out.appendSlice(allocator, name);
    try out.append(allocator, '=');
    for (parts, 0..) |part, index| {
        if (index != 0) try out.append(allocator, '|');
        try out.appendSlice(allocator, part);
    }
    try out.append(allocator, '\n');
}

fn appendWrapped(
    out: *std.ArrayList(u8),
    allocator: std.mem.Allocator,
    name: []const u8,
    text: []const u8,
    width: usize,
) !void {
    const lines = try xsh.wrap(allocator, text, width, .{});
    defer {
        for (lines) |line| allocator.free(line);
        allocator.free(lines);
    }
    try appendJoined(out, allocator, name, lines);
}

fn appendFields(
    out: *std.ArrayList(u8),
    allocator: std.mem.Allocator,
    name: []const u8,
    text: []const u8,
    delimiter: []const u8,
) !void {
    const parts = try xsh.fields(allocator, text, delimiter, .{});
    try appendJoined(out, allocator, name, parts);
}

fn appendCase(
    out: *std.ArrayList(u8),
    allocator: std.mem.Allocator,
    name: []const u8,
    text: []const u8,
) !void {
    const lower = try xsh.lower(allocator, text, .{});
    defer allocator.free(lower);
    const upper = try xsh.upper(allocator, text, .{});
    defer allocator.free(upper);
    try out.appendSlice(allocator, name);
    try out.appendSlice(allocator, ".lower=");
    try appendLine(out, allocator, lower);
    try out.appendSlice(allocator, name);
    try out.appendSlice(allocator, ".upper=");
    try appendLine(out, allocator, upper);
}

fn appendHexDump(out: *std.ArrayList(u8), allocator: std.mem.Allocator, bytes: []const u8) !void {
    const digits = "0123456789abcdef";
    try out.appendSlice(allocator, "bytes-lower=0000000");
    for (bytes) |byte| {
        try out.append(allocator, ' ');
        try out.append(allocator, digits[byte >> 4]);
        try out.append(allocator, digits[byte & 0xf]);
    }
    try out.append(allocator, '\n');
}

test "XSH wrap cases replay with scalar width" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const case = try recorded("tests/xsh-contract/text/wrap-scalar-width/expected.zon", allocator);
    try testing.expectEqual(@as(i32, 0), case.expected.status);

    var out: std.ArrayList(u8) = .empty;
    try appendWrapped(&out, allocator, "ascii", "one two three four", 7);
    try appendWrapped(&out, allocator, "overlong", "abcdefghij", 3);
    try appendWrapped(&out, allocator, "spaces", "  a   b  ", 5);
    try appendWrapped(&out, allocator, "unicode", "héllo wörld", 4);
    try appendWrapped(&out, allocator, "cjk", "日本語 test", 2);
    try appendWrapped(&out, allocator, "emoji", "😀😀😀", 2);
    try appendWrapped(&out, allocator, "blank", "a\n\nb", 5);
    try appendWrapped(&out, allocator, "trailing", "a\n", 5);
    try appendWrapped(&out, allocator, "newline", "\n", 5);
    try appendWrapped(&out, allocator, "empty", "", 5);
    try appendWrapped(&out, allocator, "normalized", "  café  日本 😀  ", 72);
    try testing.expectEqualStrings(case.stdout, out.items);
    std.debug.print("xsh-contract: case text/wrap-scalar-width pass\n", .{});
}

test "XSH rejects a non-positive wrap width" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const case = try recorded("tests/xsh-contract/text/wrap-rejects-nonpositive-width/expected.zon", allocator);
    try testing.expectEqual(@as(i32, 3), case.expected.status);
    try testing.expect(std.mem.indexOf(u8, case.stderr, "text-wrap") != null);
    try testing.expect(std.mem.indexOf(u8, case.stderr, "width must be positive") != null);
    try testing.expectError(error.NonPositiveWidth, xsh.wrap(allocator, "abc", 0, .{}));
    std.debug.print("xsh-contract: case text/wrap-rejects-nonpositive-width pass\n", .{});
}

test "XSH whitespace trim and fields cases replay" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const case = try recorded("tests/xsh-contract/text/whitespace-trim-fields/expected.zon", allocator);
    try testing.expectEqual(@as(i32, 0), case.expected.status);

    var out: std.ArrayList(u8) = .empty;
    const trims = [_]struct { name: []const u8, text: []const u8 }{
        .{ .name = "ascii", .text = " \t alpha \r\n " },
        .{ .name = "nbsp", .text = "\u{00a0}héllo\u{2028}" },
        .{ .name = "ideographic", .text = "\u{3000}日本\u{3000}" },
        .{ .name = "zero-width", .text = "\u{200b}alpha\u{200b}" },
    };
    for (trims) |item| {
        const value = xsh.trim(item.text, .{});
        try out.appendSlice(allocator, item.name);
        try out.appendSlice(allocator, "=[");
        try out.appendSlice(allocator, value);
        try out.appendSlice(allocator, "]\n");
    }
    try appendFields(&out, allocator, "runs", "  alpha \t beta \n gamma ", "");
    try appendFields(&out, allocator, "literal", "a:b::c", ":");
    try appendFields(&out, allocator, "multi", " alpha::beta::gamma ", "::");
    try appendFields(&out, allocator, "none", "alpha beta", ",");
    try appendFields(&out, allocator, "whitespace-alias", "a b", "");
    try appendFields(&out, allocator, "multibyte", "aéb", "é");
    try testing.expectEqualStrings(case.stdout, out.items);
    std.debug.print("xsh-contract: case text/whitespace-trim-fields pass\n", .{});
}

test "XSH full Unicode case mapping cases replay" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const case = try recorded("tests/xsh-contract/text/case-mapping/expected.zon", allocator);
    try testing.expectEqual(@as(i32, 0), case.expected.status);

    var out: std.ArrayList(u8) = .empty;
    try appendCase(&out, allocator, "ascii", "HeLLo");
    try appendCase(&out, allocator, "sharp-s", "Straße ß");
    try appendCase(&out, allocator, "dotted-i", "İ I");
    try appendCase(&out, allocator, "sigma", "ΟΣ ΑΣ ΟΣΑ");
    try appendCase(&out, allocator, "ligature", "ﬃ ﬁ");
    try testing.expectEqualStrings(case.stdout, out.items);
    std.debug.print("xsh-contract: case text/case-mapping pass\n", .{});
}

test "policy alternatives stay explicit" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const byte_lines = try xsh.wrap(allocator, "héllo", 2, .{ .width_unit = .bytes });
    defer {
        for (byte_lines) |line| allocator.free(line);
        allocator.free(byte_lines);
    }
    const byte_want = [_][]const u8{ "hé", "ll", "o" };
    try testing.expectEqual(byte_want.len, byte_lines.len);
    for (byte_want, byte_lines) |want, got| try testing.expectEqualStrings(want, got);

    try testing.expectEqualStrings("\u{00a0}x\u{00a0}", xsh.trim("\u{00a0}x\u{00a0}", .{ .whitespace = .ascii }));
    const ascii_fields = try xsh.fields(allocator, "a\u{00a0}b c", "", .{ .whitespace = .ascii });
    const field_want = [_][]const u8{ "a\u{00a0}b", "c" };
    try testing.expectEqual(field_want.len, ascii_fields.len);
    for (field_want, ascii_fields) |want, got| try testing.expectEqualStrings(want, got);

    const ascii_upper = try xsh.upper(allocator, "a\u{00e1}\xff", .{ .mapping = .ascii_only });
    try testing.expectEqualSlices(u8, &.{ 0x41, 0xc3, 0xa1, 0xff }, ascii_upper);
}

test "XSH invalid UTF-8 policies replay" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const case = try recorded("tests/xsh-contract/text/invalid-utf8-policy/expected.zon", allocator);
    try testing.expectEqual(@as(i32, 0), case.expected.status);
    const raw = try readFile(allocator, "tests/xsh-contract/text/invalid-utf8-policy/inputs/invalid.bin");

    var out: std.ArrayList(u8) = .empty;
    try testing.expectError(error.InvalidUtf8, xsh.utf8Text(allocator, raw, .{}));
    try appendLine(&out, allocator, "utf8=err,");
    try testing.expectError(error.InvalidUtf8, xsh.utf8Text(allocator, raw, .{ .invalid = .strict }));
    try appendLine(&out, allocator, "as-str=err,");
    const lossy = try xsh.utf8Text(allocator, raw, .{ .invalid = .lossy });
    try out.appendSlice(allocator, "display=");
    try appendLine(&out, allocator, lossy);
    const lowered = try xsh.lower(allocator, raw, .{ .mapping = .ascii_only });
    try appendHexDump(&out, allocator, lowered);
    try testing.expectEqualStrings(case.stdout, out.items);
    std.debug.print("xsh-contract: case text/invalid-utf8-policy pass\n", .{});
}

fn wrapAllocationCase(allocator: std.mem.Allocator, text: []const u8) !void {
    const lines = try xsh.wrap(allocator, text, 4, .{});
    defer {
        for (lines) |line| allocator.free(line);
        allocator.free(lines);
    }
}

test "wrap frees every line when an allocation fails" {
    try testing.checkAllAllocationFailures(testing.allocator, wrapAllocationCase, .{"one two three"});
    try testing.checkAllAllocationFailures(testing.allocator, wrapAllocationCase, .{"a\n\nb\n"});
}
