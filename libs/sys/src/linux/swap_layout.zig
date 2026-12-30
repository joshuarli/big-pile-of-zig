//! Pure plan for XSH's Linux swap-header initialization. Caller owns the
//! image, geometry and entropy. No device acquisition, random source,
//! swap activation or privileged operation is performed. An optional writer
//! adapter operates only through a caller-supplied driver.

const std = @import("std");

pub const header_offset: u64 = 1024;
pub const header_size: usize = 129 * 4;
pub const uuid_offset: usize = 12;
pub const magic = "SWAPSPACE2";
pub const UuidEntropy = [16]u8;

pub const Error = error{ InvalidPageSize, SwapAreaTooSmall, LastPageOutOfRange };

pub const Patch = struct {
    offset: u64,
    bytes: []const u8,
};

const zero_prefix: [header_offset]u8 = @splat(0);

pub const Layout = struct {
    header: [header_size]u8,
    magic_offset: u64,

    /// Ordered ordinary byte patches, with no implicit file operation. The
    /// middle patch is a view into this caller-owned layout's lifetime.
    pub fn patches(self: *const Layout) [3]Patch {
        return .{
            .{ .offset = 0, .bytes = &zero_prefix },
            .{ .offset = header_offset, .bytes = &self.header },
            .{ .offset = self.magic_offset, .bytes = magic },
        };
    }
};

/// Match the reference's Linux little-endian targets and floor(size/page).
/// Reject unsupported page geometry and overflow of the on-wire u32 final
/// page instead of silently truncating a huge area. Entropy is copied
/// verbatim, as in XSH; it is not reformatted as a UUID version.
pub fn prepare(size: u64, page_size: u32, entropy: UuidEntropy) Error!Layout {
    return fromValidated(try validatedLastPage(size, page_size), page_size, entropy);
}

fn validatedLastPage(size: u64, page_size: u32) Error!u32 {
    if (page_size < 4096 or page_size > 65536 or !std.math.isPowerOfTwo(page_size)) {
        return error.InvalidPageSize;
    }
    const pages = size / page_size;
    if (pages < 10) return error.SwapAreaTooSmall;
    return std.math.cast(u32, pages - 1) orelse error.LastPageOutOfRange;
}

fn fromValidated(last_page: u32, page_size: u32, entropy: UuidEntropy) Layout {
    var layout = Layout{
        .header = @splat(0),
        .magic_offset = @as(u64, page_size) - magic.len,
    };
    std.mem.writeInt(u32, layout.header[0..4], 1, .little);
    std.mem.writeInt(u32, layout.header[4..8], last_page, .little);
    @memcpy(layout.header[uuid_offset..][0..entropy.len], &entropy);
    return layout;
}

/// Write metadata through an already-owned, seekable image driver. The
/// caller supplies the actual image size and page size, and owns acquisition,
/// error translation and the driver's lifetime. Match XSH's ordered entropy,
/// seek/write, flush and sync operations. All geometry validation precedes
/// entropy. On an I/O failure, stop immediately; like XSH, do not roll back
/// bytes already written, including any partial write by the driver.
pub fn writeWith(size: u64, page_size: u32, driver: anytype) !void {
    const last_page = try validatedLastPage(size, page_size);
    const layout = fromValidated(last_page, page_size, try driver.entropy());
    for (layout.patches()) |patch| {
        try driver.seek(patch.offset);
        try driver.writeAll(patch.bytes);
    }
    try driver.flush();
    try driver.sync();
}

/// Apply an already-validated layout only to a mutable byte slice. Every
/// validation finishes before the first byte is changed. The unused gap
/// between header and end-of-page marker, partial final pages, and all
/// payload bytes remain unchanged.
pub fn writeFixture(image: []u8, page_size: u32, entropy: UuidEntropy) Error!void {
    const layout = try prepare(image.len, page_size, entropy);
    for (layout.patches()) |patch| {
        // prepare validates minimum size and supported page size; each
        // static patch ends no later than the first complete page.
        const start: usize = @intCast(patch.offset);
        @memcpy(image[start..][0..patch.bytes.len], patch.bytes);
    }
}

const testing = std.testing;
const fixed_entropy: UuidEntropy = .{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 255 };

fn initialByte(index: usize) u8 {
    return @intCast((index * 31 + 17) % 251);
}

fn fillPattern(bytes: []u8) void {
    for (bytes, 0..) |*byte, index| byte.* = initialByte(index);
}

/// Independent byte-by-byte contract oracle, including untouched gaps.
fn expectedByte(index: usize, page_size: u32, last_page: u32) u8 {
    if (index < 1024) return 0;
    if (index == 1024) return 1;
    if (index >= 1028 and index < 1032) return @truncate(last_page >> @as(u5, @intCast((index - 1028) * 8)));
    if (index >= 1036 and index < 1052) return fixed_entropy[index - 1036];
    if (index < 1540) return 0;
    if (index >= page_size - 10 and index < page_size) return "SWAPSPACE2"[index - (page_size - 10)];
    return initialByte(index);
}

fn expectImage(image: []u8, page_size: u32) !void {
    const last_page: u32 = @intCast(image.len / page_size - 1);
    for (image, 0..) |byte, index| try testing.expectEqual(expectedByte(index, page_size, last_page), byte);
}

test "swap layout preserves all unowned bytes for each page size and partial tail" {
    var buffer: [11 * 65536 + 19]u8 = undefined;
    for ([_]u32{ 4096, 8192, 16384, 32768, 65536 }) |page| {
        for ([_]usize{ 10, 11 }) |pages| {
            for ([_]usize{ 0, 1, 19 }) |extra| {
                const len = pages * @as(usize, page) + extra;
                const image = buffer[0..len];
                fillPattern(image);
                try writeFixture(image, page, fixed_entropy);
                try expectImage(image, page);
            }
        }
    }
}

test "oracle regular-file lengths match exact independent layout and no partial failure" {
    // This is the same deterministic input pattern used by the separate
    // pinned Rust regular-file oracle, with the only random region replaced
    // by fixed_entropy before comparison.
    var buffer: [1024 * 1024]u8 = undefined;
    const page: u32 = 4096;
    for ([_]usize{ 0, page, 10 * page - 1, 10 * page, 10 * page + 1, 11 * page - 1, 11 * page, buffer.len }) |len| {
        const image = buffer[0..len];
        fillPattern(image);
        if (len < page * 10) {
            try testing.expectError(error.SwapAreaTooSmall, writeFixture(image, page, fixed_entropy));
            for (image, 0..) |byte, index| try testing.expectEqual(initialByte(index), byte);
        } else {
            try writeFixture(image, page, fixed_entropy);
            try expectImage(image, page);
        }
    }
}

test "swap bounds and invalid geometry refuse before writes" {
    var image: [40960]u8 = undefined;
    fillPattern(&image);
    for ([_]u32{ 0, 512, 4095, 4097, 131072 }) |page| {
        try testing.expectError(error.InvalidPageSize, writeFixture(&image, page, fixed_entropy));
        for (image, 0..) |byte, index| try testing.expectEqual(initialByte(index), byte);
    }
    const page: u32 = 4096;
    const max_area = (@as(u64, std.math.maxInt(u32)) + 1) * page;
    const large = try prepare(max_area + page - 1, page, fixed_entropy);
    try testing.expectEqual(std.math.maxInt(u32), std.mem.readInt(u32, large.header[4..8], .little));
    try testing.expectError(error.LastPageOutOfRange, prepare(max_area + page, page, fixed_entropy));
    try testing.expectError(error.LastPageOutOfRange, prepare(std.math.maxInt(u64), page, fixed_entropy));
}

test "swap fixture is recognized by the independent block-signature scanner" {
    const signatures = @import("device_signatures.zig");
    var image: [40960]u8 = @splat(0x68);
    try writeFixture(&image, 4096, fixed_entropy);
    const found = signatures.scanBytes(&image);
    try testing.expectEqual(@as(usize, 1), found.items().len);
    const item = found.items()[0];
    try testing.expectEqual(@as(u64, 4086), item.offset);
    try testing.expectEqual(signatures.Format.swap, item.format);
    try testing.expectEqual(signatures.Kind.filesystem, item.kind);
    try testing.expectEqualStrings("SWAPSPACE2", item.magic);
}

const WriteFixture = struct {
    const Action = enum { entropy, seek, write, flush, sync };
    const expected = [_]Action{ .entropy, .seek, .write, .seek, .write, .seek, .write, .flush, .sync };

    image: []u8,
    fail_at: ?usize = null,
    trace: [expected.len]Action = undefined,
    count: usize = 0,
    pos: u64 = 0,

    fn record(self: *WriteFixture, action: Action) error{Injected}!void {
        const index = self.count;
        self.trace[index] = action;
        self.count += 1;
        if (self.fail_at == index) return error.Injected;
    }

    fn entropy(self: *WriteFixture) !UuidEntropy {
        try self.record(.entropy);
        return fixed_entropy;
    }

    fn seek(self: *WriteFixture, offset: u64) !void {
        try self.record(.seek);
        self.pos = offset;
    }

    fn writeAll(self: *WriteFixture, bytes: []const u8) !void {
        try self.record(.write);
        const start: usize = @intCast(self.pos);
        @memcpy(self.image[start..][0..bytes.len], bytes);
        self.pos += bytes.len;
    }

    fn flush(self: *WriteFixture) !void {
        try self.record(.flush);
    }

    fn sync(self: *WriteFixture) !void {
        try self.record(.sync);
    }
};

test "ordered swap writer validates before entropy, then stops on every first fault" {
    const page: u32 = 4096;
    var image: [10 * page + 19]u8 = undefined;
    fillPattern(&image);
    var driver: WriteFixture = .{ .image = &image };
    try testing.expectError(error.SwapAreaTooSmall, writeWith(10 * page - 1, page, &driver));
    try testing.expectError(error.InvalidPageSize, writeWith(image.len, 4097, &driver));
    try testing.expectError(error.LastPageOutOfRange, writeWith((@as(u64, std.math.maxInt(u32)) + 2) * page, page, &driver));
    try testing.expectEqual(@as(usize, 0), driver.count);
    for (image, 0..) |byte, i| try testing.expectEqual(initialByte(i), byte);

    for (0..WriteFixture.expected.len) |failure| {
        fillPattern(&image);
        driver = .{ .image = &image, .fail_at = failure };
        try testing.expectError(error.Injected, writeWith(image.len, page, &driver));
        try testing.expectEqualSlices(WriteFixture.Action, WriteFixture.expected[0 .. failure + 1], driver.trace[0..driver.count]);
        for (image, 0..) |byte, i| {
            const applied = (failure > 2 and i < 1024) or (failure > 4 and i >= 1024 and i < 1540) or
                (failure > 6 and i >= page - 10 and i < page);
            try testing.expectEqual(if (applied) expectedByte(i, page, 9) else initialByte(i), byte);
        }
    }
    fillPattern(&image);
    driver = .{ .image = &image };
    try writeWith(image.len, page, &driver);
    try testing.expectEqualSlices(WriteFixture.Action, &WriteFixture.expected, driver.trace[0..driver.count]);
    try expectImage(&image, page);
}

test "ordered swap writer preserves exact owned regular-file size and bytes" {
    const page: u32 = 4096;
    const len = 11 * page + 19;
    var image: [len]u8 = undefined;
    fillPattern(&image);
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const file = try tmp.dir.createFile(testing.io, "owned-swap-image", .{ .read = true });
    defer file.close(testing.io);
    try file.writePositionalAll(testing.io, &image, 0);

    const Driver = struct {
        writer: std.Io.File.Writer,

        fn entropy(_: *@This()) !UuidEntropy {
            return fixed_entropy;
        }

        fn seek(self: *@This(), offset: u64) !void {
            try self.writer.seekTo(offset);
        }

        fn writeAll(self: *@This(), bytes: []const u8) !void {
            try self.writer.interface.writeAll(bytes);
        }

        fn flush(self: *@This()) !void {
            try self.writer.flush();
        }

        fn sync(self: *@This()) !void {
            try self.writer.file.sync(self.writer.io);
        }
    };
    var buffer: [0]u8 = undefined;
    var driver: Driver = .{ .writer = file.writer(testing.io, &buffer) };
    try writeWith((try file.stat(testing.io)).size, page, &driver);
    try testing.expectEqual(@as(u64, len), (try file.stat(testing.io)).size);
    try testing.expectEqual(@as(usize, len), try file.readPositionalAll(testing.io, &image, 0));
    try expectImage(&image, page);
}
