const std = @import("std");
const csv = @import("csv");

const boundary_input =
    ",012345,,8901234,678901,34567890123456,890123456789012345678,,,\r\n" ++
    ",,012345678901234567890123456789012345678901234567890123456789\r\n" ++
    ",012345678901234567890123456789012345678901234567890123456789\r\n,";

test "zig_csv chunk-boundary cases cross the 64-byte window" {
    var storage: [150]u8 = undefined;
    const reader = std.Io.Reader.fixed(boundary_input);
    var parser = csv.zero_allocs.stream.init(reader, std.Io.Writer, .{});
    var count: usize = 0;
    while (!parser.done()) {
        var out: std.Io.Writer = .fixed(&storage);
        try parser.next(&out);
        count += 1;
    }
    try std.testing.expectEqual(@as(usize, 17), count);
}

test "a quoted final field at EOF is completed" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var storage: [64]u8 = undefined;
    const reader = std.Io.Reader.fixed("\"hello, world\"");
    var parser = csv.zero_allocs.stream.init(reader, std.Io.Writer, .{});
    var count: usize = 0;
    while (!parser.done()) {
        var out: std.Io.Writer = .fixed(&storage);
        try parser.next(&out);
        try std.testing.expectEqualStrings("hello, world", out.buffered());
        count += 1;
    }
    try std.testing.expectEqual(@as(usize, 1), count);

    var doc = try csv.xsh.decode(alloc, "name\n\"Ada, B\"", .{});
    defer doc.deinit(alloc);
    try std.testing.expectEqual(@as(usize, 1), doc.records.len);
    try std.testing.expectEqualStrings("Ada, B", doc.records[0].fields[0].?);
}

test "streaming rows with a malformed later record fail after earlier rows" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const result = csv.xsh.decode(alloc, "name,age\nAda,37\nBo\n", .{});
    try std.testing.expectError(error.Syntax, result);
}

test "a one-column table keeps its empty rows" {
    const alloc = std.testing.allocator;
    const names = [_][]const u8{"a"};
    const wanted = [_]csv.xsh.Field{ "\"\nN\t\t", "", "", "" };
    var rows: [wanted.len]csv.xsh.NamedRow = undefined;
    for (&rows, 0..) |*row, i| row.* = .{ .names = &names, .fields = wanted[i..][0..1] };

    const text = try csv.xsh.encode(alloc, null, true, &rows, .{});
    defer alloc.free(text);
    try std.testing.expectEqualStrings("a\n\"\"\"\nN\t\t\"\n\"\"\n\"\"\n\"\"\n", text);
    var doc = try csv.xsh.decode(alloc, text, .{});
    defer doc.deinit(alloc);
    try std.testing.expectEqual(wanted.len, doc.records.len);
    for (wanted, doc.records) |field, record| try std.testing.expectEqualStrings(field.?, record.fields[0].?);

    const null_row = [_]csv.xsh.NamedRow{.{ .names = &names, .fields = &.{null} }};
    const from_null = try csv.xsh.encode(alloc, null, true, &null_row, .{});
    defer alloc.free(from_null);
    try std.testing.expectEqualStrings("a\n\"\"\n", from_null);

    // TSV has no quotes to tell the row from a blank line.
    try std.testing.expectError(error.UnsupportedValue, csv.xsh.encode(alloc, null, true, &rows, .{ .format = .tsv }));
}

test "TSV keeps a null apart from an empty field" {
    const alloc = std.testing.allocator;
    const names = [_][]const u8{ "a", "b", "c" };
    const rows = [_]csv.xsh.NamedRow{.{ .names = &names, .fields = &.{ null, "", "\\N" } }};
    const text = try csv.xsh.encode(alloc, null, true, &rows, .{ .format = .tsv });
    defer alloc.free(text);
    try std.testing.expectEqualStrings("a\tb\tc\n\\N\t\t\\\\N\n", text);
    var doc = try csv.xsh.decode(alloc, text, .{ .format = .tsv });
    defer doc.deinit(alloc);
    try std.testing.expectEqual(null, doc.records[0].fields[0]);
    try std.testing.expectEqualStrings("", doc.records[0].fields[1].?);
    try std.testing.expectEqualStrings("\\N", doc.records[0].fields[2].?);
}

test "formula escaping covers a leading tab and carriage return" {
    const alloc = std.testing.allocator;
    const names = [_][]const u8{ "a", "b", "c" };
    const rows = [_]csv.xsh.NamedRow{.{ .names = &names, .fields = &.{ "\t=1", "\r=1", "x\t=1" } }};
    const text = try csv.xsh.encode(alloc, null, false, &rows, .{ .escape_formulas = true });
    defer alloc.free(text);
    try std.testing.expectEqualStrings("\"'\t=1\",\"'\r=1\",x\t=1\n", text);
}
