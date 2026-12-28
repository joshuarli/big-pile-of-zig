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

/// The fields of `text`, one per line, as the stream parser and the slice
/// parser find them. A malformed text gives null for both.
fn bothParsers(arena: std.mem.Allocator, text: []const u8) !?[]const u8 {
    var streamed: std.Io.Writer.Allocating = .init(arena);
    const reader: std.Io.Reader = .fixed(text);
    var stream = csv.zero_allocs.stream.init(reader, std.Io.Writer, .{});
    const stream_ok = while (!stream.done()) {
        stream.next(&streamed.writer) catch break false;
        try streamed.writer.writeAll(if (stream.atRowEnd()) "$\n" else "|\n");
    } else true;

    var sliced: std.Io.Writer.Allocating = .init(arena);
    var slices = csv.zero_allocs.slice.fieldsInit(text, .{});
    while (slices.next()) |item| {
        try item.field.decode(&sliced.writer);
        try sliced.writer.writeAll(if (item.row_end) "$\n" else "|\n");
    }
    try std.testing.expectEqual(stream_ok, slices.err == null);
    if (!stream_ok) return null;
    try std.testing.expectEqualStrings(sliced.written(), streamed.written());
    return streamed.written();
}

test "a field can end anywhere in a chunk" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const padding: [140]u8 = @splat('x');
    for (0..padding.len) |length| {
        const pad = padding[0..length];
        for ([_][]const u8{ "", "a", "\"", "a\"", "\r", "\r\n", "a\",\"b" }) |second| {
            var output: std.Io.Writer.Allocating = .init(alloc);
            try csv.writer.rowStr(&output.writer, &.{ pad, second }, .{});
            try csv.writer.rowStr(&output.writer, &.{ "", "end" }, .{});
            const wanted = try std.mem.concat(alloc, u8, &.{ pad, "|\n", second, "$\n|\nend$\n" });
            try std.testing.expectEqualStrings(wanted, (try bothParsers(alloc, output.written())).?);
        }
        for ([_][]const u8{ "\rx", "\r", "\"\"x", "\"\"x\n", "\"" }) |stray| {
            const text = try std.mem.concat(alloc, u8, &.{ pad, if (stray[0] == '"') "," else "", stray });
            try std.testing.expectEqual(null, try bothParsers(alloc, text));
        }
        _ = arena.reset(.retain_capacity);
    }
}

test "decoding frees every row it made when memory runs out" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn run(gpa: std.mem.Allocator) !void {
            const document = try csv.xsh.decode(gpa, "a,b\n\"x\"\"y\",1\nz,2\n", .{});
            document.deinit(gpa);
        }
    }.run, .{});
}

fn readMaps(gpa: std.mem.Allocator, maps: enum { copied, shared }) !void {
    switch (maps) {
        inline else => |kind| try readRows(gpa, if (kind == .copied) csv.allocs.map else csv.allocs.map_temporary),
    }
}

fn readRows(gpa: std.mem.Allocator, comptime maps: type) !void {
    var parser = try maps.init(gpa, std.Io.Reader.fixed("a,b\n\"x\"\"y\",1\nlong enough to grow a row past its first guess,2\n"), .{});
    defer parser.deinit();
    while (parser.next()) |row| row.deinit();
    if (parser.err) |err| return err;
}

test "a map row frees its header copy when memory runs out" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, readMaps, .{.copied});
    try std.testing.checkAllAllocationFailures(std.testing.allocator, readMaps, .{.shared});
}
