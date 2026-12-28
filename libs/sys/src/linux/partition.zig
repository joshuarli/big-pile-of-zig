//! Pure DOS/GPT partition-table encoding beneath the XSH storage contract.
//! The caller supplies geometry, existing sector bytes and UUID entropy.
//! There is no device open, seek, entropy read, ioctl or host-side write.

const std = @import("std");

pub const Guid = [16]u8;
pub const Label = enum { dos, gpt };
pub const Partition = struct {
    index: i64,
    start: i64,
    end: i64,
    size: i64,
    kind: []const u8,
    uuid: []const u8 = "",
    name: []const u8 = "",
};

pub const Table = struct {
    label: Label,
    id: []const u8,
    sector_size: u64,
    partitions: []const Partition,
};

pub const Geometry = struct {
    total_bytes: u64,
    sector_size: u64,

    fn sectors(self: Geometry, table_sector_size: u64) Error!u64 {
        if (self.sector_size != table_sector_size or self.sector_size < 512 or
            !std.math.isPowerOfTwo(self.sector_size) or self.total_bytes % self.sector_size != 0) return error.InvalidGeometry;
        const count = self.total_bytes / self.sector_size;
        if (count < 2) return error.DeviceTooSmall;
        return count;
    }
};

pub const Error = error{
    InvalidGeometry,
    DeviceTooSmall,
    TooManyPartitions,
    InvalidIndex,
    InvalidExtent,
    OverlappingPartitions,
    InvalidDosId,
    InvalidDosType,
    UnsupportedDosType,
    DosFieldOutOfRange,
    UnsupportedDosMetadata,
    InvalidDiskGuid,
    InvalidTypeGuid,
    InvalidPartitionGuid,
    DuplicateGuid,
    MissingGuidEntropy,
    InvalidGptNameEncoding,
    InvalidGptName,
};

const sector_prefix = 512;
const partition_offset = 446;
const signature_offset = 510;
const gpt_header_size = 92;
const gpt_entry_count = 128;
const gpt_entry_size = 128;
const gpt_entries_size = gpt_entry_count * gpt_entry_size;

pub const Existing = struct {
    sector0: [sector_prefix]u8 = @splat(0),
    primary_magic: [8]u8 = @splat(0),
    backup_magic: [8]u8 = @splat(0),
};

pub const DosPlan = struct {
    sector0: [sector_prefix]u8,
    /// The live adapter must probe old GPT headers in the existing
    /// read/write order; an in-memory fixture can use captured magic below.
    probe_old_gpt: bool,
    retire_primary: bool,
    retire_backup: bool,
};

pub const GptPlan = struct {
    sector0: [sector_prefix]u8,
    primary_header: [gpt_header_size]u8,
    backup_header: [gpt_header_size]u8,
    entries: [gpt_entries_size]u8,
    entry_sectors: u64,
    backup_entries_lba: u64,
};

/// Compact sparse metadata plan. DOS replaces only the first 512 bytes of
/// sector zero and clears old GPT header sectors if they were recognized.
/// GPT replaces whole sectors, with zero padding around each metadata record.
pub const Plan = union(enum) {
    dos: DosPlan,
    gpt: GptPlan,
};

fn validateExtents(partitions: []const Partition, max_index: i64, first: u64, last: u64) Error!void {
    if (partitions.len > @as(usize, @intCast(max_index))) return error.TooManyPartitions;
    var indices: std.bit_set.StaticBitSet(gpt_entry_count) = .empty;
    // Reference checks every slot and individual extent before checking
    // pairwise overlap. Preserve the first diagnostic even on mixed faults.
    for (partitions) |part| {
        if (part.index < 1 or part.index > max_index) return error.InvalidIndex;
        const index: usize = @intCast(part.index - 1);
        if (indices.isSet(index)) return error.InvalidIndex;
        indices.set(index);
        if (part.start < 0 or part.end < part.start or part.size <= 0) return error.InvalidExtent;
        const start: u64 = @intCast(part.start);
        const end: u64 = @intCast(part.end);
        const size: u64 = @intCast(part.size);
        if (end - start + 1 != size or start < first or end > last) return error.InvalidExtent;
    }
    for (partitions, 0..) |part, n| {
        for (partitions[0..n]) |previous| {
            if (part.start <= previous.end and previous.start <= part.end) return error.OverlappingPartitions;
        }
    }
}

const Bounds = struct {
    count: u64,
    entry_sectors: u64 = 0,
    first: u64,
    last: u64,
};

fn checkedBounds(geometry: Geometry, table: Table) Error!Bounds {
    const count = try geometry.sectors(table.sector_size);
    const bounds: Bounds = switch (table.label) {
        .dos => .{ .count = count, .first = 1, .last = count - 1 },
        .gpt => blk: {
            if (count < 34) return error.DeviceTooSmall;
            const entry_sectors = gpt_entries_size / geometry.sector_size + @intFromBool(gpt_entries_size % geometry.sector_size != 0);
            const first = 2 + entry_sectors;
            const last = count -| (entry_sectors + 2);
            if (last <= first) return error.DeviceTooSmall;
            break :blk .{ .count = count, .entry_sectors = entry_sectors, .first = first, .last = last };
        },
    };
    try validateExtents(table.partitions, if (table.label == .gpt) gpt_entry_count else 4, bounds.first, bounds.last);
    return bounds;
}

/// Validate geometry and all partition slots/extents before caller I/O.
/// prepare and prepareWithEntropy use this same reference-ordered check.
pub fn validate(geometry: Geometry, table: Table) Error!void {
    _ = try checkedBounds(geometry, table);
}

fn parseHex(text: []const u8, comptime T: type) ?T {
    const hex = if (std.mem.startsWith(u8, text, "0x")) text[2..] else text;
    if (hex.len == 0 or hex.len > @bitSizeOf(T) / 4) return null;
    for (hex) |byte| _ = std.fmt.charToDigit(byte, 16) catch return null;
    return std.fmt.parseInt(T, hex, 16) catch null;
}

fn parseGuid(text: []const u8) error{InvalidGuid}!Guid {
    if (text.len != 36) return error.InvalidGuid;
    var bytes: Guid = undefined;
    var n: usize = 0;
    var i: usize = 0;
    while (i < text.len) {
        switch (i) {
            8, 13, 18, 23 => {
                if (text[i] != '-') return error.InvalidGuid;
                i += 1;
            },
            else => {
                const high = std.fmt.charToDigit(text[i], 16) catch return error.InvalidGuid;
                const low = std.fmt.charToDigit(text[i + 1], 16) catch return error.InvalidGuid;
                bytes[n] = (high << 4) | low;
                n += 1;
                i += 2;
            },
        }
    }
    if (std.mem.allEqual(u8, &bytes, 0)) return error.InvalidGuid;
    return bytes;
}

const GuidInputs = struct {
    inputs: []const Guid,
    used: usize = 0,

    pub fn next(self: *GuidInputs) error{MissingGuidEntropy}!Guid {
        if (self.used == self.inputs.len) return error.MissingGuidEntropy;
        const bytes = self.inputs[self.used];
        self.used += 1;
        return bytes;
    }
};

fn resolveGuid(entropy: anytype, text: []const u8, generate: bool, comptime invalid: Error) !Guid {
    if (text.len != 0 or !generate) return parseGuid(text) catch return invalid;
    var bytes = try entropy.next();
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    return bytes;
}

fn guidWire(guid: Guid) Guid {
    return .{
        guid[3], guid[2], guid[1],  guid[0],  guid[5],  guid[4],  guid[7],  guid[6],
        guid[8], guid[9], guid[10], guid[11], guid[12], guid[13], guid[14], guid[15],
    };
}

fn gptName(name: []const u8) Error![72]u8 {
    if (!std.unicode.utf8ValidateSlice(name)) return error.InvalidGptNameEncoding;
    if (name.len > 36 * 4 or std.mem.findScalar(u8, name, 0) != null) return error.InvalidGptName;
    const count = std.unicode.calcUtf16LeLen(name) catch return error.InvalidGptNameEncoding;
    if (count > 36) return error.InvalidGptName;
    var units: [36]u16 = @splat(0);
    _ = std.unicode.utf8ToUtf16Le(&units, name) catch return error.InvalidGptNameEncoding;
    return std.mem.asBytes(&units).*;
}

fn prepareDos(count: u64, existing: Existing, table: Table) Error!DosPlan {
    var sector0 = existing.sector0;
    var had_protective = false;
    if (std.mem.eql(u8, sector0[signature_offset..][0..2], &.{ 0x55, 0xaa })) {
        for (0..4) |slot| {
            had_protective = had_protective or sector0[partition_offset + slot * 16 + 4] == 0xee;
        }
    }
    @memset(sector0[partition_offset..signature_offset], 0);
    if (table.id.len != 0) {
        const id = parseHex(table.id, u32) orelse return error.InvalidDosId;
        std.mem.writeInt(u32, sector0[440..444], id, .little);
    }
    for (table.partitions) |part| {
        if (part.start > std.math.maxInt(u32) or part.size > std.math.maxInt(u32)) return error.DosFieldOutOfRange;
        const kind = parseHex(part.kind, u8) orelse return error.InvalidDosType;
        if (kind == 0 or kind == 0x05 or kind == 0x0f or kind == 0x85) return error.UnsupportedDosType;
        if (part.name.len != 0 or part.uuid.len != 0) return error.UnsupportedDosMetadata;
        const index: usize = @intCast(part.index - 1);
        const entry = sector0[partition_offset + index * 16 ..][0..16];
        entry[0] = 0;
        entry[1..4].* = .{ 0xff, 0xff, 0xff };
        entry[4] = kind;
        entry[5..8].* = .{ 0xff, 0xff, 0xff };
        std.mem.writeInt(u32, entry[8..12], @intCast(part.start), .little);
        std.mem.writeInt(u32, entry[12..16], @intCast(part.size), .little);
    }
    sector0[signature_offset..][0..2].* = .{ 0x55, 0xaa };
    return .{
        .sector0 = sector0,
        .probe_old_gpt = had_protective and count > 2,
        .retire_primary = had_protective and count > 2 and std.mem.eql(u8, &existing.primary_magic, "EFI PART"),
        .retire_backup = had_protective and count > 2 and std.mem.eql(u8, &existing.backup_magic, "EFI PART"),
    };
}

fn protectiveMbr(count: u64) [sector_prefix]u8 {
    var bytes: [sector_prefix]u8 = @splat(0);
    const slot = bytes[partition_offset..][0..16];
    slot[1..4].* = .{ 0, 2, 0 };
    slot[4] = 0xee;
    slot[5..8].* = .{ 0xff, 0xff, 0xff };
    std.mem.writeInt(u32, slot[8..12], 1, .little);
    std.mem.writeInt(u32, slot[12..16], @intCast(@min(count - 1, std.math.maxInt(u32))), .little);
    bytes[signature_offset..][0..2].* = .{ 0x55, 0xaa };
    return bytes;
}

const HeaderSpec = struct {
    current: u64,
    backup: u64,
    first: u64,
    last: u64,
    disk_guid: Guid,
    entries_lba: u64,
    entries_crc: u32,
};

fn makeHeader(spec: HeaderSpec) [gpt_header_size]u8 {
    var bytes: [gpt_header_size]u8 = @splat(0);
    bytes[0..8].* = "EFI PART".*;
    std.mem.writeInt(u32, bytes[8..12], 0x0001_0000, .little);
    std.mem.writeInt(u32, bytes[12..16], gpt_header_size, .little);
    std.mem.writeInt(u64, bytes[24..32], spec.current, .little);
    std.mem.writeInt(u64, bytes[32..40], spec.backup, .little);
    std.mem.writeInt(u64, bytes[40..48], spec.first, .little);
    std.mem.writeInt(u64, bytes[48..56], spec.last, .little);
    bytes[56..72].* = guidWire(spec.disk_guid);
    std.mem.writeInt(u64, bytes[72..80], spec.entries_lba, .little);
    std.mem.writeInt(u32, bytes[80..84], gpt_entry_count, .little);
    std.mem.writeInt(u32, bytes[84..88], gpt_entry_size, .little);
    std.mem.writeInt(u32, bytes[88..92], spec.entries_crc, .little);
    const checksum = std.hash.Crc32.hash(&bytes);
    std.mem.writeInt(u32, bytes[16..20], checksum, .little);
    return bytes;
}

fn prepareGpt(bounds: Bounds, table: Table, entropy: anytype) !GptPlan {
    const count = bounds.count;
    const entry_sectors = bounds.entry_sectors;
    const first = bounds.first;
    const last = bounds.last;
    const disk_guid = try resolveGuid(entropy, table.id, true, error.InvalidDiskGuid);
    var identifiers: [gpt_entry_count + 1]Guid = undefined;
    identifiers[0] = disk_guid;
    var entries: [gpt_entries_size]u8 = @splat(0);
    for (table.partitions, 0..) |part, n| {
        const kind = try resolveGuid(entropy, part.kind, false, error.InvalidTypeGuid);
        const uuid = try resolveGuid(entropy, part.uuid, true, error.InvalidPartitionGuid);
        for (identifiers[0 .. n + 1]) |previous| {
            if (std.mem.eql(u8, &uuid, &previous)) return error.DuplicateGuid;
        }
        identifiers[n + 1] = uuid;
        const index: usize = @intCast(part.index - 1);
        const entry = entries[index * gpt_entry_size ..][0..gpt_entry_size];
        entry[0..16].* = guidWire(kind);
        entry[16..32].* = guidWire(uuid);
        std.mem.writeInt(u64, entry[32..40], @intCast(part.start), .little);
        std.mem.writeInt(u64, entry[40..48], @intCast(part.end), .little);
        entry[56..128].* = try gptName(part.name);
    }
    const entries_crc = std.hash.Crc32.hash(&entries);
    const backup_entries = count - entry_sectors - 1;
    return .{
        .sector0 = protectiveMbr(count),
        .primary_header = makeHeader(.{
            .current = 1,
            .backup = count - 1,
            .first = first,
            .last = last,
            .disk_guid = disk_guid,
            .entries_lba = 2,
            .entries_crc = entries_crc,
        }),
        .backup_header = makeHeader(.{
            .current = count - 1,
            .backup = 1,
            .first = first,
            .last = last,
            .disk_guid = disk_guid,
            .entries_lba = backup_entries,
            .entries_crc = entries_crc,
        }),
        .entries = entries,
        .entry_sectors = entry_sectors,
        .backup_entries_lba = backup_entries,
    };
}

/// Pure bounded encoder with a demand-driven caller entropy provider.
/// The provider's next() is called exactly when the reference would ask
/// for an empty identifier, disk first, then partitions in input order;
/// provider failures propagate before any later validation or writes.
/// No host operation is implemented by this module.
pub fn prepareWithEntropy(geometry: Geometry, existing: Existing, table: Table, entropy: anytype) !Plan {
    const bounds = try checkedBounds(geometry, table);
    return switch (table.label) {
        .dos => .{ .dos = try prepareDos(bounds.count, existing, table) },
        .gpt => .{ .gpt = try prepareGpt(bounds, table, entropy) },
    };
}

/// Pure deterministic fixture convenience using caller-supplied entropy.
pub fn prepare(geometry: Geometry, existing: Existing, table: Table, guid_inputs: []const Guid) Error!Plan {
    var entropy = GuidInputs{ .inputs = guid_inputs };
    return prepareWithEntropy(geometry, existing, table, &entropy);
}

fn writePadded(image: []u8, offset: usize, len: usize, data: []const u8) void {
    const region = image[offset..][0..len];
    @memset(region, 0);
    @memcpy(region[0..data.len], data);
}

/// Apply only to a caller-owned in-memory fixture. All geometry, partition,
/// type, UUID and name validation completes before the first byte changes.
/// No OS I/O or external entropy is performed. This is not an atomic physical
/// disk writer; real device writes remain a separate integration gate.
pub fn writeFixture(image: []u8, device_sector_size: u64, table: Table, guid_inputs: []const Guid) Error!void {
    const geometry = Geometry{ .total_bytes = image.len, .sector_size = device_sector_size };
    _ = try geometry.sectors(table.sector_size);
    // count >= 2 proves both sector size and last-sector offset fit the slice.
    const sector: usize = @intCast(device_sector_size);
    const last_offset = image.len - sector;
    const existing = Existing{
        .sector0 = image[0..sector_prefix].*,
        .primary_magic = image[sector..][0..8].*,
        .backup_magic = image[last_offset..][0..8].*,
    };
    const plan = try prepare(geometry, existing, table, guid_inputs);
    switch (plan) {
        .dos => |*dos| {
            if (dos.retire_primary) @memset(image[sector..][0..sector], 0);
            if (dos.retire_backup) @memset(image[last_offset..][0..sector], 0);
            @memcpy(image[0..sector_prefix], &dos.sector0);
        },
        .gpt => |*gpt| {
            const padded_len: usize = @intCast(gpt.entry_sectors * device_sector_size);
            const backup_offset: usize = @intCast(gpt.backup_entries_lba * device_sector_size);
            writePadded(image, 0, sector, &gpt.sector0);
            writePadded(image, 2 * sector, padded_len, &gpt.entries);
            writePadded(image, sector, sector, &gpt.primary_header);
            writePadded(image, backup_offset, padded_len, &gpt.entries);
            writePadded(image, last_offset, sector, &gpt.backup_header);
        },
    }
}

const linux_kind = "0fc63daf-8483-4772-8e79-3d69d8477de4";
const efi_kind = "c12a7328-f81f-11d2-ba4b-00a0c93ec93b";
const disk_id = "01234567-89ab-cdef-8012-3456789abcde";
const part_id = "11223344-5566-7788-99aa-bbccddeeff00";

fn expectDigest(bytes: []const u8, hex: []const u8) !void {
    var expected: [32]u8 = undefined;
    _ = try std.fmt.hexToBytes(&expected, hex);
    var actual: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &actual, .{});
    try std.testing.expectEqualSlices(u8, &expected, &actual);
}

fn sampleGpt() Table {
    return .{
        .label = .gpt,
        .id = disk_id,
        .sector_size = 512,
        .partitions = &.{
            .{
                .index = 128,
                .start = 200,
                .end = 210,
                .size = 11,
                .kind = efi_kind,
                .uuid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
                .name = "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx",
            },
            .{
                .index = 3,
                .start = 64,
                .end = 127,
                .size = 64,
                .kind = linux_kind,
                .uuid = part_id,
                .name = "root🚀",
            },
        },
    };
}

test "DOS 4096-byte sectors preserve boot and trailing data and encode sparse slots" {
    var image: [262144]u8 = @splat(0xa5);
    const dos = Table{
        .label = .dos,
        .id = "0x12345678",
        .sector_size = 4096,
        .partitions = &.{
            .{ .index = 4, .start = 63, .end = 63, .size = 1, .kind = "ef" },
            .{ .index = 1, .start = 1, .end = 1, .size = 1, .kind = "83" },
        },
    };
    try writeFixture(&image, 4096, dos, &.{});
    try expectDigest(&image, "2db2f8d9b6b6836eecb4ab8b83f9508ed5f657184b8b8df1bacf42797ec996d4");
    const before = image[440..444].*;
    var no_id = dos;
    no_id.id = "";
    try writeFixture(&image, 4096, no_id, &.{});
    try std.testing.expectEqualSlices(u8, &before, image[440..444]);
    try expectDigest(&image, "2db2f8d9b6b6836eecb4ab8b83f9508ed5f657184b8b8df1bacf42797ec996d4");
}

test "GPT matches full independent golden images and retires both headers on DOS replacement" {
    var image: [131072]u8 = @splat(0xa5);
    try writeFixture(&image, 512, sampleGpt(), &.{});
    try expectDigest(&image, "0f7a2959bf975bd2e17cfd1e317a2a9ce0afeb615ce173ead0ea2fab152fc865");
    try std.testing.expectEqual(@as(u32, 0x45973fbc), std.mem.readInt(u32, image[512 + 88 ..][0..4], .little));
    try std.testing.expectEqual(@as(u32, 0x74f9f065), std.mem.readInt(u32, image[512 + 16 ..][0..4], .little));
    try std.testing.expectEqual(@as(u32, 0x5c07fbb9), std.mem.readInt(u32, image[image.len - 512 + 16 ..][0..4], .little));
    try std.testing.expectEqualSlices(u8, image[2 * 512 ..][0..16384], image[223 * 512 ..][0..16384]);
    // Invalid DOS replacement must leave even the old GPT headers intact.
    var dos = Table{
        .label = .dos,
        .id = "wrong",
        .sector_size = 512,
        .partitions = &.{.{ .index = 4, .start = 64, .end = 127, .size = 64, .kind = "83" }},
    };
    try std.testing.expectError(error.InvalidDosId, writeFixture(&image, 512, dos, &.{}));
    try expectDigest(&image, "0f7a2959bf975bd2e17cfd1e317a2a9ce0afeb615ce173ead0ea2fab152fc865");
    dos.id = "0x87654321";
    try writeFixture(&image, 512, dos, &.{});
    try expectDigest(&image, "d07c801663604731f0b648336a8cd8c71c05932117e74411a6e02cf31104d5f9");
    try std.testing.expect(std.mem.allEqual(u8, image[512..1024], 0));
    try std.testing.expect(std.mem.allEqual(u8, image[image.len - 512 ..], 0));
}

test "GPT generated identifiers and UTF-16 names match 4096-sector golden" {
    var image: [262144]u8 = @splat(0x73);
    const table = Table{
        .label = .gpt,
        .id = "",
        .sector_size = 4096,
        .partitions = &.{.{
            .index = 1,
            .start = 6,
            .end = 58,
            .size = 53,
            .kind = linux_kind,
            .name = "λ𐐷",
        }},
    };
    const entropy = [_]Guid{ @splat(0x10), @splat(0x20) };
    try writeFixture(&image, 4096, table, &entropy);
    try expectDigest(&image, "c0903d40c58aaddbca8da7d5b0fda1b143f2e67e49d963e9f83c18bf5a8550e5");
    try std.testing.expectEqual(@as(u32, 0x3c1c0a6a), std.mem.readInt(u32, image[4096 + 88 ..][0..4], .little));
    try std.testing.expectEqual(@as(u32, 0x436085e2), std.mem.readInt(u32, image[4096 + 16 ..][0..4], .little));
    try std.testing.expectEqual(@as(u32, 0xb1e79f58), std.mem.readInt(u32, image[image.len - 4096 + 16 ..][0..4], .little));
}

test "partition validation is atomic on bad DOS geometry, indices, extents and metadata" {
    var image: [65536]u8 = @splat(0x6b);
    const good = Partition{ .index = 1, .start = 64, .end = 127, .size = 64, .kind = "83" };
    const table = Table{ .label = .dos, .id = "", .sector_size = 512, .partitions = &.{good} };
    var invalid = table;
    invalid.sector_size = 4096;
    try std.testing.expectError(error.InvalidGeometry, writeFixture(&image, 512, invalid, &.{}));
    try std.testing.expectError(error.InvalidGeometry, writeFixture(image[0 .. image.len - 1], 512, table, &.{}));
    try std.testing.expectError(error.InvalidGeometry, writeFixture(&image, 0, table, &.{}));
    try std.testing.expectError(error.DeviceTooSmall, writeFixture(image[0..512], 512, table, &.{}));
    const Case = struct { part: Partition, err: Error };
    const bad = [_]Case{
        .{ .part = .{ .index = 5, .start = 64, .end = 127, .size = 64, .kind = "83" }, .err = error.InvalidIndex },
        .{ .part = .{ .index = 2, .start = -1, .end = 127, .size = 129, .kind = "83" }, .err = error.InvalidExtent },
        .{ .part = .{ .index = 2, .start = 64, .end = 127, .size = 0, .kind = "83" }, .err = error.InvalidExtent },
        .{ .part = .{ .index = 2, .start = 64, .end = 127, .size = 65, .kind = "83" }, .err = error.InvalidExtent },
        .{ .part = .{ .index = 2, .start = 128, .end = 128, .size = 1, .kind = "83" }, .err = error.InvalidExtent },
        .{ .part = .{ .index = 2, .start = 1, .end = 2, .size = 2, .kind = "invalid" }, .err = error.InvalidDosType },
        .{ .part = .{ .index = 2, .start = 1, .end = 2, .size = 2, .kind = "05" }, .err = error.UnsupportedDosType },
        .{ .part = .{ .index = 2, .start = 1, .end = 2, .size = 2, .kind = "0f" }, .err = error.UnsupportedDosType },
        .{ .part = .{ .index = 2, .start = 1, .end = 2, .size = 2, .kind = "85" }, .err = error.UnsupportedDosType },
        .{ .part = .{ .index = 2, .start = 1, .end = 2, .size = 2, .kind = "00" }, .err = error.UnsupportedDosType },
        .{ .part = .{ .index = 2, .start = 1, .end = 2, .size = 2, .kind = "83", .uuid = part_id }, .err = error.UnsupportedDosMetadata },
        .{ .part = .{ .index = 2, .start = 1, .end = 2, .size = 2, .kind = "83", .name = "root" }, .err = error.UnsupportedDosMetadata },
    };
    for (bad) |case| {
        const parts = [_]Partition{ good, case.part };
        invalid = table;
        invalid.partitions = &parts;
        try std.testing.expectError(case.err, writeFixture(&image, 512, invalid, &.{}));
        try std.testing.expect(std.mem.allEqual(u8, &image, 0x6b));
    }
    invalid = table;
    invalid.partitions = &.{ good, good };
    try std.testing.expectError(error.InvalidIndex, writeFixture(&image, 512, invalid, &.{}));
    invalid.partitions = &.{ good, .{ .index = 2, .start = 63, .end = 64, .size = 2, .kind = "83" } };
    try std.testing.expectError(error.OverlappingPartitions, writeFixture(&image, 512, invalid, &.{}));
    try std.testing.expect(std.mem.allEqual(u8, &image, 0x6b));
}

test "GPT rejects malformed UUIDs, duplicate identifiers, invalid names and ranges without any write" {
    var image: [131072]u8 = @splat(0x6b);
    const good = Partition{
        .index = 1,
        .start = 64,
        .end = 127,
        .size = 64,
        .kind = linux_kind,
        .uuid = part_id,
    };
    var table = Table{ .label = .gpt, .id = disk_id, .sector_size = 512, .partitions = &.{good} };
    const Case = struct { part: Partition, err: Error };
    const bad = [_]Case{
        .{ .part = .{ .index = 129, .start = 128, .end = 129, .size = 2, .kind = linux_kind, .uuid = part_id }, .err = error.InvalidIndex },
        .{ .part = .{ .index = 2, .start = 1, .end = 2, .size = 2, .kind = linux_kind, .uuid = part_id }, .err = error.InvalidExtent },
        .{ .part = .{ .index = 2, .start = 223, .end = 223, .size = 1, .kind = linux_kind, .uuid = part_id }, .err = error.InvalidExtent },
        .{ .part = .{ .index = 2, .start = 128, .end = 129, .size = 3, .kind = linux_kind, .uuid = part_id }, .err = error.InvalidExtent },
        .{ .part = .{ .index = 2, .start = 127, .end = 128, .size = 2, .kind = linux_kind, .uuid = part_id }, .err = error.OverlappingPartitions },
        .{ .part = .{ .index = 2, .start = 128, .end = 129, .size = 2, .kind = "invalid", .uuid = part_id }, .err = error.InvalidTypeGuid },
        .{ .part = .{ .index = 2, .start = 128, .end = 129, .size = 2, .kind = linux_kind, .uuid = "invalid" }, .err = error.InvalidPartitionGuid },
        .{ .part = .{ .index = 2, .start = 128, .end = 129, .size = 2, .kind = linux_kind, .uuid = "00000000-0000-0000-0000-000000000000" }, .err = error.InvalidPartitionGuid },
        .{ .part = .{ .index = 2, .start = 128, .end = 129, .size = 2, .kind = linux_kind, .uuid = disk_id }, .err = error.DuplicateGuid },
        .{ .part = .{ .index = 2, .start = 128, .end = 129, .size = 2, .kind = linux_kind, .uuid = part_id }, .err = error.DuplicateGuid },
        .{ .part = .{ .index = 2, .start = 128, .end = 129, .size = 2, .kind = linux_kind }, .err = error.MissingGuidEntropy },
        .{ .part = .{ .index = 2, .start = 128, .end = 129, .size = 2, .kind = linux_kind, .uuid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", .name = "abcdefghijklmnopqrstuvwxyzabcdefghijk" }, .err = error.InvalidGptName },
        .{ .part = .{ .index = 2, .start = 128, .end = 129, .size = 2, .kind = linux_kind, .uuid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", .name = "bad\x00name" }, .err = error.InvalidGptName },
        .{ .part = .{ .index = 2, .start = 128, .end = 129, .size = 2, .kind = linux_kind, .uuid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", .name = "\xc2" }, .err = error.InvalidGptNameEncoding },
    };
    for (bad) |case| {
        const parts = [_]Partition{ good, case.part };
        table.partitions = &parts;
        try std.testing.expectError(case.err, writeFixture(&image, 512, table, &.{}));
        try std.testing.expect(std.mem.allEqual(u8, &image, 0x6b));
    }
    table.partitions = &.{good};
    table.id = "invalid";
    try std.testing.expectError(error.InvalidDiskGuid, writeFixture(&image, 512, table, &.{}));
    table.id = "";
    try std.testing.expectError(error.MissingGuidEntropy, writeFixture(&image, 512, table, &.{}));
    table.partitions = &.{.{ .index = 1, .start = 64, .end = 127, .size = 64, .kind = linux_kind }};
    const repeated = [_]Guid{ @splat(0x20), @splat(0x20) };
    try std.testing.expectError(error.DuplicateGuid, writeFixture(&image, 512, table, &repeated));
    try std.testing.expect(std.mem.allEqual(u8, &image, 0x6b));
}

test "large and minimal geometry plans stay bounded without allocating a disk image" {
    const large_count = @as(u64, std.math.maxInt(u32)) + 128;
    const geometry = Geometry{ .total_bytes = large_count * 512, .sector_size = 512 };
    const gpt = try prepare(geometry, .{}, .{ .label = .gpt, .id = disk_id, .sector_size = 512, .partitions = &.{} }, &.{});
    try std.testing.expectEqual(std.math.maxInt(u32), std.mem.readInt(u32, gpt.gpt.sector0[458..462], .little));
    try std.testing.expectEqual(large_count - 1, std.mem.readInt(u64, gpt.gpt.primary_header[32..40], .little));
    try std.testing.expectEqual(large_count - 33, gpt.gpt.backup_entries_lba);
    const too_small = Geometry{ .total_bytes = 67 * 512, .sector_size = 512 };
    try std.testing.expectError(error.DeviceTooSmall, prepare(too_small, .{}, .{ .label = .gpt, .id = disk_id, .sector_size = 512, .partitions = &.{} }, &.{}));
    const wide = Geometry{ .total_bytes = 34 * 32768, .sector_size = 32768 };
    const wide_plan = try prepare(wide, .{}, .{ .label = .gpt, .id = disk_id, .sector_size = 32768, .partitions = &.{} }, &.{});
    try std.testing.expectEqual(@as(u64, 1), wide_plan.gpt.entry_sectors);
    const overflow = @as(i64, std.math.maxInt(u32)) + 1;
    var dos = Table{
        .label = .dos,
        .id = "",
        .sector_size = 512,
        .partitions = &.{.{ .index = 1, .start = overflow, .end = overflow, .size = 1, .kind = "83" }},
    };
    try std.testing.expectError(error.DosFieldOutOfRange, prepare(geometry, .{}, dos, &.{}));
    dos.partitions = &.{.{ .index = 1, .start = 1, .end = overflow, .size = overflow, .kind = "83" }};
    try std.testing.expectError(error.DosFieldOutOfRange, prepare(geometry, .{}, dos, &.{}));
}

test "reference-ordered validation and demand-driven entropy retain first faults" {
    const Provider = struct {
        calls: usize = 0,
        fail_at: usize = std.math.maxInt(usize),

        pub fn next(self: *@This()) error{EntropyUnavailable}!Guid {
            const index = self.calls;
            self.calls += 1;
            if (index == self.fail_at) return error.EntropyUnavailable;
            return @splat(@as(u8, @intCast(index + 1)));
        }
    };
    const geometry = Geometry{ .total_bytes = 131072, .sector_size = 512 };
    const good = Partition{ .index = 1, .start = 64, .end = 80, .size = 17, .kind = linux_kind };
    const overlap = Partition{ .index = 2, .start = 70, .end = 90, .size = 21, .kind = linux_kind };
    const bad_index = Partition{ .index = 129, .start = 90, .end = 100, .size = 11, .kind = linux_kind };
    var table = Table{ .label = .gpt, .id = "", .sector_size = 512, .partitions = &.{ good, overlap, bad_index } };
    var entropy = Provider{};
    try std.testing.expectError(error.InvalidIndex, validate(geometry, table));
    try std.testing.expectError(error.InvalidIndex, prepareWithEntropy(geometry, .{}, table, &entropy));
    try std.testing.expectEqual(@as(usize, 0), entropy.calls);

    var bad = good;
    bad.kind = "malformed";
    table.partitions = &.{bad};
    try std.testing.expectError(error.InvalidTypeGuid, prepareWithEntropy(geometry, .{}, table, &entropy));
    try std.testing.expectEqual(@as(usize, 1), entropy.calls); // disk only
    entropy = .{ .fail_at = 0 };
    try std.testing.expectError(error.EntropyUnavailable, prepareWithEntropy(geometry, .{}, table, &entropy));
    try std.testing.expectEqual(@as(usize, 1), entropy.calls);

    entropy = .{};
    table.id = disk_id;
    bad.kind = linux_kind;
    bad.name = "bad\x00name";
    table.partitions = &.{bad};
    try std.testing.expectError(error.InvalidGptName, prepareWithEntropy(geometry, .{}, table, &entropy));
    try std.testing.expectEqual(@as(usize, 1), entropy.calls); // UUID before name
    entropy = .{ .fail_at = 0 };
    try std.testing.expectError(error.EntropyUnavailable, prepareWithEntropy(geometry, .{}, table, &entropy));
    try std.testing.expectEqual(@as(usize, 1), entropy.calls);
}
