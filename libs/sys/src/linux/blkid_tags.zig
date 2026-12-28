//! Shallow, ordered filesystem/table tag hints matching linux.blkid's
//! historical contract; intentionally not strict signature validation.
//! Caller owns descriptors, read-at source, page-size and name codec.
const std = @import("std");

pub const Format = enum { none, swap, ext2, ext3, ext4, xfs, vfat, btrfs, iso9660, squashfs };
pub const Table = enum { none, dos, gpt };
pub fn Text(comptime capacity: usize) type {
    return struct {
        bytes: [capacity]u8 = undefined,
        len: usize = 0,

        pub fn items(self: *const @This()) []const u8 {
            return self.bytes[0..self.len];
        }

        fn set(self: *@This(), data: []const u8) void {
            std.debug.assert(data.len <= capacity);
            @memcpy(self.bytes[0..data.len], data);
            self.len = data.len;
        }
    };
}

pub const Info = struct {
    format: Format = .none,
    uuid: Text(36) = .{},
    label: Text(96) = .{},
    table: Table = .none,
    partition_uuid: Text(36) = .{},
};

fn uuid(raw: [16]u8) Text(36) {
    if (std.mem.allEqual(u8, &raw, 0)) return .{};
    var result: Text(36) = .{};
    const hex = std.fmt.bytesToHex(raw, .lower);
    const output = std.fmt.bufPrint(&result.bytes, "{s}-{s}-{s}-{s}-{s}", .{ hex[0..8], hex[8..12], hex[12..16], hex[16..20], hex[20..32] }) catch unreachable;
    result.len = output.len;
    return result;
}
fn gptUuid(raw: [16]u8) Text(36) {
    return uuid(.{ raw[3], raw[2], raw[1], raw[0], raw[5], raw[4], raw[7], raw[6], raw[8], raw[9], raw[10], raw[11], raw[12], raw[13], raw[14], raw[15] });
}
fn trimWhitespace(point: u21) bool {
    return switch (point) {
        0x09...0x0d, 0x20, 0x85, 0xa0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000 => true,
        else => false,
    };
}
const LabelMode = enum { c_string, volume };
fn readLabel(alloc: std.mem.Allocator, raw: []const u8, mode: LabelMode, comptime codec: anytype) error{OutOfMemory}!Text(96) {
    const input = if (mode == .c_string) raw[0..std.mem.findScalar(u8, raw, 0) orelse raw.len] else raw;
    const decoded = try codec(alloc, input);
    defer alloc.free(decoded);
    const view = std.unicode.Utf8View.init(decoded) catch unreachable;
    var it = view.iterator();
    var first: ?usize = if (mode == .c_string) 0 else null;
    var end: usize = 0;
    var offset: usize = 0;
    while (it.nextCodepoint()) |point| {
        if (!trimWhitespace(point) and !(mode == .volume and point == 0)) {
            if (first == null) first = offset;
            end = it.i;
        }
        offset = it.i;
    }
    const begin = first orelse return .{};
    const result = decoded[begin..end];
    if (mode == .volume and std.mem.eql(u8, result, "NO NAME")) return .{};
    var label: Text(96) = .{};
    label.set(result);
    return label;
}
fn checkedRead(reader: anytype, offset: u64, bytes: []u8) !void {
    if (!try reader.readAt(offset, bytes)) return error.ShortSwapRead;
}
fn secondaryRead(reader: anytype, offset: u64, bytes: []u8) bool {
    // The historical non-swap tag detectors suppress read errors and
    // continue probing the next filesystem. Allocation errors are not reads.
    return reader.readAt(offset, bytes) catch false;
}
fn le32(bytes: []const u8, offset: usize) u32 {
    return std.mem.readInt(u32, bytes[offset..][0..4], .little);
}

/// Return first matching filesystem, preserving Rust's priority and its
/// different swap vs secondary-probe IO failure policy. Fixed-size stack
/// probes never derive allocation sizes or offsets from disk metadata.
pub fn filesystem(alloc: std.mem.Allocator, reader: anytype, metadata_size: u64, page: usize, comptime codec: anytype) !Info {
    if (page < 10) return error.InvalidPageSize;
    if (metadata_size >= page) {
        var magic: [10]u8 = undefined;
        try checkedRead(reader, page - 10, &magic);
        if (std.mem.eql(u8, &magic, "SWAPSPACE2")) {
            var id: [16]u8 = undefined;
            var label_bytes: [16]u8 = undefined;
            try checkedRead(reader, 1024 + 12, &id);
            try checkedRead(reader, 1024 + 28, &label_bytes);
            return .{ .format = .swap, .uuid = uuid(id), .label = try readLabel(alloc, &label_bytes, .c_string, codec) };
        }
    }
    var sector: [512]u8 = undefined;
    if (secondaryRead(reader, 1024, &sector) and std.mem.eql(u8, sector[0x38..0x3a], "\x53\xef")) {
        const format: Format = if (le32(&sector, 0x60) & 0xc0 != 0 or le32(&sector, 0x64) & 0x28 != 0)
            .ext4
        else if (le32(&sector, 0x5c) & 4 != 0)
            .ext3
        else
            .ext2;
        return .{ .format = format, .uuid = uuid(sector[0x68..0x78].*), .label = try readLabel(alloc, sector[0x78..0x88], .c_string, codec) };
    }
    if (secondaryRead(reader, 0, &sector) and std.mem.eql(u8, sector[0..4], "XFSB"))
        return .{ .format = .xfs, .uuid = uuid(sector[0x20..0x30].*), .label = try readLabel(alloc, sector[0x6c..0x78], .c_string, codec) };
    // Deliberately independently reread the boot sector, as Rust does.
    if (secondaryRead(reader, 0, &sector) and !std.mem.eql(u8, sector[3..7], "NTFS") and std.mem.eql(u8, sector[510..512], "\x55\xaa")) fat: {
        const serial_off: usize, const label_off: usize = if (std.mem.eql(u8, sector[82..90], "FAT32   ") or std.mem.eql(u8, sector[54..59], "MSDOS"))
            .{ 67, 71 }
        else if (std.mem.eql(u8, sector[54..62], "FAT16   ") or std.mem.eql(u8, sector[54..62], "FAT12   "))
            .{ 39, 43 }
        else
            break :fat;
        const serial = le32(&sector, serial_off);
        var result: Info = .{ .format = .vfat, .label = try readLabel(alloc, sector[label_off..][0..11], .volume, codec) };
        const formatted = std.fmt.bufPrint(&result.uuid.bytes, "{X:0>4}-{X:0>4}", .{ serial >> 16, serial & 0xffff }) catch unreachable;
        result.uuid.len = formatted.len;
        return result;
    }
    if (secondaryRead(reader, 64 * 1024, &sector) and std.mem.eql(u8, sector[0x40..0x48], "_BHRfS_M"))
        return .{ .format = .btrfs, .uuid = uuid(sector[0x20..0x30].*) };
    var descriptor: [2048]u8 = undefined;
    if (secondaryRead(reader, 16 * 2048, &descriptor) and descriptor[0] == 1 and std.mem.eql(u8, descriptor[1..6], "CD001") and descriptor[6] == 1)
        return .{ .format = .iso9660, .label = try readLabel(alloc, descriptor[40..72], .volume, codec) };
    var magic: [4]u8 = undefined;
    if (secondaryRead(reader, 0, &magic) and std.mem.eql(u8, &magic, "hsqs")) return .{ .format = .squashfs };
    return .{};
}

/// The historical blkid table hint independently reopens the path, reads
/// exact 512-byte sectors, prefers superficial GPT magic, and otherwise
/// accepts DOS marker. It does not authenticate headers or entry arrays.
/// Host supplies the separately reopened descriptor.
pub fn partitionHint(reader: anytype, info: *Info) void {
    var first: [512]u8 = undefined;
    if (!secondaryRead(reader, 0, &first)) return;
    var second: [512]u8 = undefined;
    if (secondaryRead(reader, 512, &second) and std.mem.startsWith(u8, &second, "EFI PART")) {
        info.table = .gpt;
        info.partition_uuid = gptUuid(second[56..72].*);
    } else if (std.mem.eql(u8, first[510..512], "\x55\xaa")) info.table = .dos;
}

const testing = std.testing;
const MockReader = struct {
    const Failure = enum { none, short_magic, failed_magic, failed_secondary, swap_label_short };
    failure: Failure = .none,
    calls: usize = 0,
    pub fn readAt(self: *MockReader, offset: u64, out: []u8) error{ReadFailure}!bool {
        self.calls += 1;
        @memset(out, 0);
        if (offset == 4086 and out.len == 10) switch (self.failure) {
            .short_magic => return false,
            .failed_magic => return error.ReadFailure,
            .swap_label_short => @memcpy(out, "SWAPSPACE2"),
            else => {},
        };
        if (self.failure == .swap_label_short and offset == 1052) return false;
        if (self.failure == .failed_secondary and offset == 1024) return error.ReadFailure;
        if (offset == 0 and out.len == 4) @memcpy(out, "hsqs");
        return true;
    }
};

fn identityCodec(alloc: std.mem.Allocator, bytes: []const u8) error{OutOfMemory}![]u8 {
    return alloc.dupe(u8, bytes);
}

test "blkid swap errors propagate while secondary read failures are ignored" {
    var reader: MockReader = .{ .failure = .failed_magic };
    try testing.expectError(error.ReadFailure, filesystem(testing.allocator, &reader, 4096, 4096, identityCodec));
    try testing.expectEqual(@as(usize, 1), reader.calls);
    reader = .{ .failure = .short_magic };
    try testing.expectError(error.ShortSwapRead, filesystem(testing.allocator, &reader, 4096, 4096, identityCodec));
    reader = .{ .failure = .swap_label_short };
    try testing.expectError(error.ShortSwapRead, filesystem(testing.allocator, &reader, 4096, 4096, identityCodec));
    try testing.expectEqual(@as(usize, 3), reader.calls);
    reader = .{ .failure = .failed_secondary };
    try testing.expectEqual(Format.squashfs, (try filesystem(testing.allocator, &reader, 0, 4096, identityCodec)).format);
    reader = .{ .failure = .failed_magic };
    try testing.expectEqual(Format.squashfs, (try filesystem(testing.allocator, &reader, 4095, 4096, identityCodec)).format);
    try testing.expectError(error.InvalidPageSize, filesystem(testing.allocator, &reader, 4096, 9, identityCodec));
}
