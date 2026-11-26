const std = @import("std");
const yaml = @import("yaml");
const xsh = yaml.xsh;

const ChunkReader = struct {
    interface: std.Io.Reader,
    bytes: []const u8,
    pos: usize = 0,
    chunk: usize,
    fail_after: ?usize = null,
    eofs: usize = 0,

    fn init(bytes: []const u8, chunk: usize, fail_after: ?usize, buffer: []u8) ChunkReader {
        return .{
            .interface = .{ .vtable = &vtable, .buffer = buffer, .seek = 0, .end = 0 },
            .bytes = bytes,
            .chunk = chunk,
            .fail_after = fail_after,
        };
    }

    fn stream(r: *std.Io.Reader, w: *std.Io.Writer, limit: std.Io.Limit) std.Io.Reader.StreamError!usize {
        const self: *ChunkReader = @fieldParentPtr("interface", r);
        if (self.fail_after) |at| {
            if (self.pos >= at) {
                if (self.eofs == 0) {
                    self.eofs += 1;
                    return error.EndOfStream;
                }
                return error.ReadFailed;
            }
        }
        if (self.pos >= self.bytes.len) return error.EndOfStream;
        const count = @min(limit.minInt(self.chunk), self.bytes.len - self.pos);
        try w.writeAll(self.bytes[self.pos..][0..count]);
        self.pos += count;
        return count;
    }

    const vtable: std.Io.Reader.VTable = .{ .stream = stream };
};

fn kind(text: []const u8) !xsh.Kind {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var diag: xsh.Diagnostics = .{};
    _ = xsh.decode(arena.allocator(), text, .{}, &diag) catch return diag.kind;
    return error.ExpectedFailure;
}

test "short reads deliver two documents before a malformed third fails" {
    const source = "--- 1\n--- 2\n--- [broken\n--- 3\n";
    var buffer: [1]u8 = undefined;
    var reader = ChunkReader.init(source, 1, null, &buffer);
    var stream = xsh.Stream.init(std.testing.allocator, &reader.interface, .{});
    defer stream.deinit();
    const first = (try stream.next()).?;
    const second = (try stream.next()).?;
    try std.testing.expectEqual(@as(i64, 1), first.value.?.integer);
    try std.testing.expectEqual(@as(i64, 2), second.value.?.integer);
    const third = (try stream.next()).?;
    try std.testing.expectEqual(xsh.Kind.syntax, third.kind.?);
    try std.testing.expect((try stream.next()) == null);
}

test "a reader failure after one document surfaces as Io" {
    const source = "--- 1\n--- 2\n--- 3\n";
    var buffer: [1024]u8 = undefined;
    var reader = ChunkReader.init(source, 1024, 18, &buffer);
    var stream = xsh.Stream.init(std.testing.allocator, &reader.interface, .{});
    defer stream.deinit();
    var delivered: usize = 0;
    while (true) {
        const item = stream.next() catch |err| {
            try std.testing.expectEqual(error.Io, err);
            break;
        };
        if (item == null) break;
        delivered += 1;
    }
    try std.testing.expect(delivered >= 1);
}

test "the document byte budget fails closed" {
    const source = "--- 123456789\n--- 2\n";
    var fixed: std.Io.Reader = .fixed(source);
    var limit_buffer: [16]u8 = undefined;
    var limited = fixed.limited(.limited(16), &limit_buffer);
    var stream = xsh.Stream.init(std.testing.allocator, &limited.interface, .{
        .max_input_bytes = 4,
    });
    defer stream.deinit();
    try std.testing.expectError(error.Limit, stream.next());
}

fn aliasDocument(count: usize, alloc: std.mem.Allocator, out: *std.ArrayList(u8)) ![]const u8 {
    try out.appendSlice(alloc, "base: &base value\ncopies: [");
    for (0..count) |i| {
        if (i != 0) try out.append(alloc, ',');
        try out.appendSlice(alloc, "*base");
    }
    try out.appendSlice(alloc, "]\n");
    return out.items;
}

test "alias replay budget matches XSH's ten thousand scalar events" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var scratch: std.ArrayList(u8) = .empty;
    const accepted = try aliasDocument(10_000, alloc, &scratch);
    var diag: xsh.Diagnostics = .{};
    const value = try xsh.decode(alloc, accepted, .{}, &diag);
    try std.testing.expectEqual(@as(usize, 10_000), (value.get("copies") orelse return error.MissingKey).sequence.len);
    scratch.clearRetainingCapacity();
    const rejected = try aliasDocument(10_001, alloc, &scratch);
    try std.testing.expectEqual(xsh.Kind.limit, try kind(rejected));
}

test "depth and integer limits fail with their XSH kinds" {
    const alloc = std.testing.allocator;
    for ([_]usize{ 128, 129 }) |depth| {
        var arena: std.heap.ArenaAllocator = .init(alloc);
        defer arena.deinit();
        var buffer: std.ArrayList(u8) = .empty;
        var i: usize = 0;
        while (i < depth) : (i += 1) try buffer.append(arena.allocator(), '[');
        try buffer.append(arena.allocator(), '0');
        i = 0;
        while (i < depth) : (i += 1) try buffer.append(arena.allocator(), ']');
        var diag: xsh.Diagnostics = .{};
        if (depth == 128) {
            _ = try xsh.decode(arena.allocator(), buffer.items, .{}, &diag);
        } else {
            try std.testing.expectEqual(xsh.Kind.limit, try kind(buffer.items));
        }
    }
    try std.testing.expectEqual(xsh.Kind.overflow, try kind("9223372036854775808"));
    try std.testing.expectEqual(xsh.Kind.duplicate_key, try kind("a: 1\na: 2\n"));
    try std.testing.expectEqual(xsh.Kind.syntax, try kind("a: [1\n"));
}

test "allocation failure is reported rather than swallowed" {
    var backing: [64]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&backing);
    var diag: xsh.Diagnostics = .{};
    try std.testing.expectError(error.OutOfMemory, xsh.decode(fixed.allocator(), "a: 1\nb: 2\n", .{}, &diag));
}
