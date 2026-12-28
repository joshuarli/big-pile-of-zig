//! Pure plan for XSH's Linux swap-header initialization. Caller owns the
//! regular-file bytes, geometry and entropy. No file/device/syscall,
//! random source, swap activation or privileged operation is performed.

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
    if (page_size < 4096 or page_size > 65536 or !std.math.isPowerOfTwo(page_size)) {
        return error.InvalidPageSize;
    }
    const pages = size / page_size;
    if (pages < 10) return error.SwapAreaTooSmall;
    const last_page = std.math.cast(u32, pages - 1) orelse return error.LastPageOutOfRange;
    var layout = Layout{
        .header = @splat(0),
        .magic_offset = @as(u64, page_size) - magic.len,
    };
    std.mem.writeInt(u32, layout.header[0..4], 1, .little);
    std.mem.writeInt(u32, layout.header[4..8], last_page, .little);
    @memcpy(layout.header[uuid_offset..][0..entropy.len], &entropy);
    return layout;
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
