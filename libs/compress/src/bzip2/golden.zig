//! Reference and behavioral vectors for bzip2. The nine compressed fixtures
//! were written by the system `bzip2` at levels 1–9 from `referencePlain`;
//! decoding them proves agreement in the reference-to-this-port direction.
//! The oracle harness proves the other direction against `bzip2` and `bz2`.

const std = @import("std");
const testing = std.testing;
const Io = std.Io;
const bzip2 = @import("root.zig");
const fx = @import("fixtures");
const fastmem = @import("fastmem");

const reference_streams = [_][]const u8{
    fx.large_ref_1_bz2,
    fx.large_ref_2_bz2,
    fx.large_ref_3_bz2,
    fx.large_ref_4_bz2,
    fx.large_ref_5_bz2,
    fx.large_ref_6_bz2,
    fx.large_ref_7_bz2,
    fx.large_ref_8_bz2,
    fx.large_ref_9_bz2,
};

const line = "bzip2 reference corpus line: the quick brown fox jumps over the lazy dog 0123456789\n";
const reference_len = 1_150_000;

fn referencePlain(alloc: std.mem.Allocator) ![]u8 {
    const plain = try alloc.alloc(u8, reference_len);
    const unit = @import("../repeat.zig").repeatString(line, 1200);
    var at: usize = 0;
    while (at < plain.len) {
        const n = @min(unit.len, plain.len - at);
        fastmem.copy(u8, plain[at..][0..n], unit[0..n]);
        at += n;
    }
    return plain;
}

fn roundTrip(alloc: std.mem.Allocator, plain: []const u8, level: u4) ![]u8 {
    const encoded = try bzip2.encode.compress(alloc, plain, .{ .level = level });
    defer alloc.free(encoded);
    return bzip2.decode.decompress(alloc, encoded, .{});
}

test "golden decode: bzip2 reference streams at levels 1-9" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const plain = try referencePlain(alloc);
    for (reference_streams, 1..) |stream, level| {
        const decoded = try bzip2.decode.decompress(alloc, stream, .{});
        try testing.expectEqual(plain.len, decoded.len);
        try testing.expectEqualSlices(u8, plain, decoded);
        _ = level;
    }
}

test "round trip: levels 1-9 over empty, short and multi-block inputs" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const empty = "";
    const short = "bzip2 round trip\n";
    const large = try referencePlain(alloc);
    const inputs = [_][]const u8{ empty, short, large };
    for (inputs) |plain| {
        for (1..10) |level| {
            const decoded = try roundTrip(alloc, plain, @intCast(level));
            try testing.expectEqualSlices(u8, plain, decoded);
        }
    }
}

test "concatenated streams decode in order through both entry points" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const first = try alloc.dupe(u8, "first stream: bzip2 levels\n");
    const second = try alloc.dupe(u8, "second stream: concatenated decode\n");
    const a = try bzip2.encode.compress(alloc, first, .{ .level = 1 });
    const b = try bzip2.encode.compress(alloc, second, .{ .level = 9 });
    const joined = try std.mem.concat(alloc, u8, &.{ a, b });

    const plain = try bzip2.decode.decompress(alloc, joined, .{});
    const want = try std.mem.concat(alloc, u8, &.{ first, second });
    try testing.expectEqualSlices(u8, want, plain);

    var input: Io.Reader = .fixed(joined);
    var output: std.Io.Writer.Allocating = .init(alloc);
    try bzip2.Reader.streamAll(alloc, &input, &output.writer, .{});
    try testing.expectEqualSlices(u8, want, output.written());

    const big = @import("../repeat.zig").repeatString(line, 12000);
    const multi = try bzip2.encode.compress(alloc, big, .{ .level = 1, .concatenated = true });
    const multi_plain = try bzip2.decode.decompress(alloc, multi, .{});
    try testing.expectEqualSlices(u8, big, multi_plain);
}

fn rejected(alloc: std.mem.Allocator, bytes: []const u8) bool {
    if (bzip2.decode.decompress(alloc, bytes, .{})) |plain| {
        alloc.free(plain);
        return false;
    } else |_| return true;
}

test "malformed and truncated streams fail with errors" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const good = try bzip2.encode.compress(alloc, "integrity checks on every block\n", .{ .level = 6 });

    const bad_magic = try alloc.dupe(u8, good);
    bad_magic[0] = 'X';
    try testing.expectError(error.InvalidMagic, bzip2.decode.decompress(alloc, bad_magic, .{}));

    const bad_level = try alloc.dupe(u8, good);
    bad_level[3] = '0';
    try testing.expectError(error.InvalidBlockSize, bzip2.decode.decompress(alloc, bad_level, .{}));

    try testing.expectError(
        error.UnexpectedEof,
        bzip2.decode.decompress(alloc, good[0 .. good.len - 12], .{}),
    );
    try testing.expectError(error.UnexpectedEof, bzip2.decode.decompress(alloc, &.{}, .{}));

    const trailing = try std.mem.concat(alloc, u8, &.{ good, "junk" });
    try testing.expectError(error.TrailingData, bzip2.decode.decompress(alloc, trailing, .{}));

    const flipped = try alloc.dupe(u8, good);
    flipped[flipped.len / 2] ^= 0x40;
    try testing.expect(rejected(alloc, flipped));

    try testing.expectError(
        error.InvalidBlockSize,
        bzip2.encode.compress(alloc, "x", .{ .level = 0 }),
    );
}

test "diagnostics carry the failure phase and bit offset" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const good = try bzip2.encode.compress(alloc, "diagnostic window\n", .{ .level = 1 });
    const broken = try alloc.dupe(u8, good);
    broken[broken.len / 2] ^= 0x20;

    var diagnostics: bzip2.Diagnostics = .{};
    var input: Io.Reader = .fixed(broken);
    var output: Io.Writer.Discarding = .init(&.{});
    var failed = false;
    bzip2.Reader.streamAll(alloc, &input, &output.writer, .{ .diagnostics = &diagnostics }) catch {
        failed = true;
    };
    try testing.expect(failed);
    try testing.expect(diagnostics.bit_offset > 0);
    try testing.expect(diagnostics.byteOffset() < broken.len);
}

const Trickle = struct {
    source: []const u8,
    pos: usize = 0,
    buffer: [3]u8 = undefined,
    reader: Io.Reader,

    fn init(self: *Trickle, source: []const u8) void {
        self.* = .{
            .source = source,
            .reader = .{ .vtable = &vtable, .buffer = &self.buffer, .seek = 0, .end = 0 },
        };
    }

    const vtable: Io.Reader.VTable = .{ .stream = stream };

    fn stream(r: *Io.Reader, w: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        const self: *Trickle = @alignCast(@fieldParentPtr("reader", r));
        if (self.pos == self.source.len) return error.EndOfStream;
        const n = @min(@as(usize, 1), @backingInt(limit));
        const written = try w.write(self.source[self.pos..][0..n]);
        self.pos += written;
        return written;
    }
};

test "streaming: one-byte reads, failed reads and short output" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const plain = "a stream that crosses several refills: bzip2 reads one byte at a time\n";
    const encoded = try bzip2.encode.compress(alloc, plain, .{ .level = 6 });

    var trickle: Trickle = undefined;
    trickle.init(encoded);
    var output: std.Io.Writer.Allocating = .init(alloc);
    try bzip2.Reader.streamAll(alloc, &trickle.reader, &output.writer, .{});
    try testing.expectEqualStrings(plain, output.written());

    var failing: Io.Reader = Io.Reader.failing;
    var sink: Io.Writer.Discarding = .init(&.{});
    try testing.expectError(error.ReadFailed, bzip2.Reader.streamAll(alloc, &failing, &sink.writer, .{}));

    var second: Trickle = undefined;
    second.init(encoded);
    var small: [4]u8 = undefined;
    var short_output: Io.Writer = .fixed(&small);
    try testing.expectError(
        error.WriteFailed,
        bzip2.Reader.streamAll(alloc, &second.reader, &short_output, .{}),
    );
}

const BoundedAllocator = struct {
    child: std.mem.Allocator,
    max: usize,

    fn allocator(self: *BoundedAllocator) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &vtable };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret: usize) ?[*]u8 {
        const self: *BoundedAllocator = @ptrCast(@alignCast(ctx));
        if (len > self.max) return null;
        return self.child.vtable.alloc(self.child.ptr, len, alignment, ret);
    }

    fn resize(ctx: *anyopaque, buf: []u8, alignment: std.mem.Alignment, new_len: usize, ret: usize) bool {
        const self: *BoundedAllocator = @ptrCast(@alignCast(ctx));
        if (new_len > self.max) return false;
        return self.child.vtable.resize(self.child.ptr, buf, alignment, new_len, ret);
    }

    fn remap(ctx: *anyopaque, buf: []u8, alignment: std.mem.Alignment, new_len: usize, ret: usize) ?[*]u8 {
        const self: *BoundedAllocator = @ptrCast(@alignCast(ctx));
        if (new_len > self.max) return null;
        return self.child.vtable.remap(self.child.ptr, buf, alignment, new_len, ret);
    }

    fn free(ctx: *anyopaque, buf: []u8, alignment: std.mem.Alignment, ret: usize) void {
        const self: *BoundedAllocator = @ptrCast(@alignCast(ctx));
        self.child.vtable.free(self.child.ptr, buf, alignment, ret);
    }

    const vtable: std.mem.Allocator.VTable = .{
        .alloc = alloc,
        .resize = resize,
        .remap = remap,
        .free = free,
    };
};

test "allocation failure returns an error instead of panicking" {
    const encoded = try bzip2.encode.compress(testing.allocator, "allocation bound", .{ .level = 6 });
    defer testing.allocator.free(encoded);
    var bounded = BoundedAllocator{ .child = testing.allocator, .max = 1024 };
    const alloc = bounded.allocator();
    var input: Io.Reader = .fixed(encoded);
    var output: std.Io.Writer.Allocating = .init(alloc);
    defer output.deinit();
    try testing.expectError(
        error.OutOfMemory,
        bzip2.Reader.streamAll(alloc, &input, &output.writer, .{}),
    );
}

fn encodeAndDecode(alloc: std.mem.Allocator, plain: []const u8) !void {
    const encoded = try bzip2.encode.compress(alloc, plain, .{ .level = 1 });
    defer alloc.free(encoded);
    const decoded = try bzip2.decode.decompress(alloc, encoded, .{});
    defer alloc.free(decoded);
    try testing.expectEqualStrings(plain, decoded);
}

test "encoding and decoding survive allocation failure" {
    try testing.checkAllAllocationFailures(testing.allocator, encodeAndDecode, .{"she sells sea shells by the sea shore, aaaaaaaaaa\n"});
}
