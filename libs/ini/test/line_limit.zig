const std = @import("std");
const ini = @import("ini");

test "configured line limit accepts the boundary and rejects longer lines" {
    const alloc = std.testing.allocator;

    var source = std.Io.Reader.fixed("a=123456\nb = 2\n");
    var parser = ini.parseWithOptions(alloc, &source, ";#", .{ .max_line_bytes = 8 });
    defer parser.deinit();
    try std.testing.expectEqualStrings("123456", (try parser.next()).?.property.value);
    try std.testing.expectEqualStrings("2", (try parser.next()).?.property.value);
    try std.testing.expectEqual(@as(?ini.Record, null), try parser.next());

    var over_source = std.Io.Reader.fixed("a = 1\n123456789\nb = 2\n");
    var over = ini.parseWithOptions(alloc, &over_source, ";#", .{ .max_line_bytes = 8 });
    defer over.deinit();
    try std.testing.expectEqualStrings("1", (try over.next()).?.property.value);
    try std.testing.expectError(error.LineTooLong, over.next());

    var eof_source = std.Io.Reader.fixed("12345678");
    var eof = ini.parseWithOptions(alloc, &eof_source, ";#", .{ .max_line_bytes = 8 });
    defer eof.deinit();
    try std.testing.expectEqualStrings("12345678", (try eof.next()).?.enumeration);

    var eof_over_source = std.Io.Reader.fixed("123456789");
    var eof_over = ini.parseWithOptions(alloc, &eof_over_source, ";#", .{ .max_line_bytes = 8 });
    defer eof_over.deinit();
    try std.testing.expectError(error.LineTooLong, eof_over.next());

    var default_source = std.Io.Reader.fixed("a = ok\n");
    var default = ini.parse(alloc, &default_source, ";#");
    defer default.deinit();
    try std.testing.expectEqualStrings("ok", (try default.next()).?.property.value);
}

const Chunked = struct {
    interface: std.Io.Reader,
    buffer: [16]u8 = undefined,
    remaining: []const u8,

    fn init(data: []const u8, storage: *Chunked) void {
        storage.* = .{ .interface = undefined, .remaining = data };
        storage.interface = .{
            .vtable = &.{ .stream = stream },
            .buffer = &storage.buffer,
            .seek = 0,
            .end = 0,
        };
    }

    fn stream(
        reader: *std.Io.Reader,
        writer: *std.Io.Writer,
        limit: std.Io.Limit,
    ) std.Io.Reader.StreamError!usize {
        const self: *Chunked = @alignCast(@fieldParentPtr("interface", reader));
        const dest = limit.slice(try writer.writableSliceGreedy(1));
        const count = @min(dest.len, @min(self.remaining.len, 1));
        if (count == 0) return error.EndOfStream;
        @memcpy(dest[0..count], self.remaining[0..count]);
        self.remaining = self.remaining[count..];
        writer.advance(count);
        return count;
    }
};

test "short reads deliver the same records" {
    var source: Chunked = undefined;
    Chunked.init("a = 1\nb = 2\n", &source);
    var parser = ini.parseWithOptions(std.testing.allocator, &source.interface, ";#", .{});
    defer parser.deinit();
    try std.testing.expectEqualStrings("1", (try parser.next()).?.property.value);
    try std.testing.expectEqualStrings("2", (try parser.next()).?.property.value);
    try std.testing.expectEqual(@as(?ini.Record, null), try parser.next());
}

test "XSH decode applies the configured line limit and document budget" {
    const alloc = std.testing.allocator;
    try std.testing.expectError(
        error.LineTooLong,
        ini.xsh.decode(alloc, "a = xxxxxxxxx\n", .{ .max_line_bytes = 8 }),
    );
    try std.testing.expectError(
        error.Limit,
        ini.xsh.decode(alloc, "a = 1\n", .{ .max_document_bytes = 2 }),
    );
    try std.testing.expectError(error.Encoding, ini.xsh.decode(alloc, "a = \xff\n", .{}));
}

test "decode fails closed when allocation is exhausted" {
    var storage: [32]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&storage);
    _ = ini.xsh.decode(fixed.allocator(), "[section]\nkey = value\n", .{}) catch |err| {
        try std.testing.expectEqual(error.WriteFailed, err);
        return;
    };
    return error.ExpectedAllocationFailure;
}
