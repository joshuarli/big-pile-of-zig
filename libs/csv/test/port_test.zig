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
