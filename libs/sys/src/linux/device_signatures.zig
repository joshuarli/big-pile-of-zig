//! Pure, read-only storage signature recognition matching XSH's
//! `linux.block_signatures` contract. The caller supplies immutable file
//! geometry and a positioned byte reader; no devices, paths, ioctls or
//! writes are opened here. Recognition does not establish filesystem
//! consistency.

const std = @import("std");

pub const Format = enum { dos, gpt, ext2, ext3, ext4, xfs, squashfs, btrfs, iso9660, vfat, swap };
pub const Kind = enum {
    filesystem,
    partition_table,

    pub fn name(self: Kind) []const u8 {
        return switch (self) {
            .filesystem => "filesystem",
            .partition_table => "partition-table",
        };
    }
};

pub const Match = struct {
    offset: u64,
    format: Format,
    kind: Kind,
    /// Static exact magic bytes; the source reader's buffer is never retained.
    magic: []const u8,
};

/// Upper bound on all distinct probes, including every swap/btrfs copy.
pub const max_matches = 24;

pub const Matches = struct {
    storage: [max_matches]Match = undefined,
    len: usize = 0,

    pub fn items(self: *const Matches) []const Match {
        return self.storage[0..self.len];
    }

    /// Maintain sorted unique offsets as we discover witnesses.
    fn add(self: *Matches, offset: u64, format: Format, kind: Kind, magic: []const u8) void {
        var index: usize = 0;
        while (index < self.len and self.storage[index].offset < offset) : (index += 1) {}
        if (index < self.len and self.storage[index].offset == offset) return;
        std.debug.assert(self.len < max_matches);
        var cursor = self.len;
        while (cursor > index) : (cursor -= 1) self.storage[cursor] = self.storage[cursor - 1];
        self.storage[index] = .{ .offset = offset, .format = format, .kind = kind, .magic = magic };
        self.len += 1;
    }
};

/// Adapter for a complete caller-owned immutable byte slice.
pub const BytesReader = struct {
    bytes: []const u8,

    pub fn readAt(self: BytesReader, offset: u64, out: []u8) error{}!bool {
        const start = std.math.cast(usize, offset) orelse return false;
        if (start > self.bytes.len or out.len > self.bytes.len - start) return false;
        @memcpy(out, self.bytes[start..][0..out.len]);
        return true;
    }
};

/// Probe a regular-file image represented by bytes, whose effective logical
/// sector size is 512 in the XSH contract.
pub fn scanBytes(bytes: []const u8) Matches {
    return scan(BytesReader{ .bytes = bytes }, bytes.len, 512) catch unreachable;
}

fn readWithin(reader: anytype, size: u64, offset: u64, out: []u8) !bool {
    if (offset > size or out.len > size - offset) return false;
    return reader.readAt(offset, out);
}

fn le(comptime T: type, bytes: []const u8, offset: usize) T {
    return std.mem.readInt(T, bytes[offset..][0..@sizeOf(T)], .little);
}

fn probe(reader: anytype, size: u64, found: *Matches, offset: u64, format: Format, kind: Kind, magic: []const u8) !void {
    var storage: [10]u8 = undefined;
    std.debug.assert(magic.len <= storage.len);
    const bytes = storage[0..magic.len];
    if (try readWithin(reader, size, offset, bytes) and std.mem.eql(u8, bytes, magic)) {
        found.add(offset, format, kind, magic);
    }
}

/// Independently checksum one claimed GPT header and its partition array.
/// Arithmetic is checked before any positioned read. At most one logical
/// sector and one 4096-byte array chunk are retained on the stack; entry
/// arrays are streamed, never allocated. The caller controls read budgets.
fn validGptHeader(reader: anytype, size: u64, sector_size: u16, lba: u64) !bool {
    const sector: u64 = sector_size;
    const offset = std.math.mul(u64, lba, sector) catch return false;
    var backing: [4096]u8 = undefined;
    const header = backing[0..sector_size];
    if (!try readWithin(reader, size, offset, header)) return false;
    if (!std.mem.eql(u8, header[0..8], "EFI PART") or le(u32, header, 8) != 0x00010000) return false;

    const header_size = le(u32, header, 12);
    const alternate = le(u64, header, 32);
    const first_usable = le(u64, header, 40);
    const last_usable = le(u64, header, 48);
    const entries_lba = le(u64, header, 72);
    const entries_count: u64 = le(u32, header, 80);
    const entry_size: u64 = le(u32, header, 84);
    const sectors = size / sector;
    if (header_size < 92 or header_size > sector_size or
        le(u32, header, 20) != 0 or le(u64, header, 24) != lba or
        alternate == 0 or alternate == lba or alternate >= sectors or
        first_usable <= 1 or first_usable > last_usable or last_usable >= sectors or
        entries_count == 0 or entry_size < 128 or entry_size % 128 != 0 or
        !std.math.isPowerOfTwo(entry_size / 128)) return false;

    const entries_bytes = std.math.mul(u64, entries_count, entry_size) catch return false;
    const entries_offset = std.math.mul(u64, entries_lba, sector) catch return false;
    const entries_end = std.math.add(u64, entries_offset, entries_bytes) catch return false;
    if (entries_end > size) return false;

    const header_crc = le(u32, header, 16);
    @memset(header[16..20], 0);
    if (std.hash.Crc32.hash(header[0..header_size]) != header_crc) return false;

    var crc = std.hash.Crc32.init();
    var remaining = entries_bytes;
    var next_offset = entries_offset;
    var array_chunk: [4096]u8 = undefined;
    while (remaining != 0) {
        const count: usize = @intCast(@min(remaining, array_chunk.len));
        const bytes = array_chunk[0..count];
        if (!try readWithin(reader, size, next_offset, bytes)) return false;
        crc.update(bytes);
        remaining -= count;
        next_offset += count; // Bounded by the checked entries_end above.
    }
    return crc.final() == le(u32, header, 88);
}

/// `reader.readAt(offset: u64, out: []u8) !bool` must fill every requested
/// byte and return true, or return false for a short read. It may report
/// its own I/O or budget errors; these propagate, never become a missing
/// signature. Reads are confined to the supplied immutable size. Logical
/// sectors must be a power of two in 512..4096. No heap allocation or
/// implicit host operation is performed by the scanner.
pub fn scan(reader: anytype, size: u64, sector_size: u16) !Matches {
    if (sector_size < 512 or sector_size > 4096 or !std.math.isPowerOfTwo(sector_size)) return error.InvalidSectorSize;
    var found = Matches{};

    var features: [12]u8 = undefined;
    var ext_format: Format = .ext2;
    if (try readWithin(reader, size, 1024 + 0x5c, &features)) {
        if (le(u32, &features, 4) & 0xc0 != 0 or le(u32, &features, 8) & 0x28 != 0) {
            ext_format = .ext4;
        } else if (le(u32, &features, 0) & 4 != 0) {
            ext_format = .ext3;
        }
    }
    try probe(reader, size, &found, 1024 + 0x38, ext_format, .filesystem, "\x53\xef");
    try probe(reader, size, &found, 0, .xfs, .filesystem, "XFSB");
    try probe(reader, size, &found, 0, .squashfs, .filesystem, "hsqs");
    try probe(reader, size, &found, 16 * 2048 + 1, .iso9660, .filesystem, "CD001");

    for ([_]u64{ 64 * 1024, 64 * 1024 * 1024, 256 * 1024 * 1024 * 1024 }) |superblock| {
        try probe(reader, size, &found, superblock + 0x40, .btrfs, .filesystem, "_BHRfS_M");
    }
    for ([_]u64{ 4096, 8192, 16384, 32768, 65536 }) |page| {
        try probe(reader, size, &found, page - 10, .swap, .filesystem, "SWAPSPACE2");
        try probe(reader, size, &found, page - 10, .swap, .filesystem, "SWAP-SPACE");
    }

    var boot: [512]u8 = undefined;
    if (try readWithin(reader, size, 0, &boot)) {
        const marker = std.mem.eql(u8, boot[510..512], "\x55\xaa");
        const bpb_sector = le(u16, &boot, 11);
        const valid_fat = marker and bpb_sector >= 512 and bpb_sector <= 4096 and
            std.math.isPowerOfTwo(bpb_sector) and std.math.isPowerOfTwo(boot[13]) and
            le(u16, &boot, 14) != 0 and boot[16] != 0;
        if (valid_fat) {
            try probe(reader, size, &found, 54, .vfat, .filesystem, "FAT12   ");
            try probe(reader, size, &found, 54, .vfat, .filesystem, "FAT16   ");
            try probe(reader, size, &found, 82, .vfat, .filesystem, "FAT32   ");
        }
        if (marker) {
            for (0..4) |index| {
                const entry = boot[446 + index * 16 ..][0..16];
                if ((entry[0] == 0 or entry[0] == 0x80) and entry[4] != 0 and
                    le(u32, entry, 8) != 0 and le(u32, entry, 12) != 0)
                {
                    try probe(reader, size, &found, 510, .dos, .partition_table, "\x55\xaa");
                    break;
                }
            }
        }
    }

    const sector: u64 = sector_size;
    if (size >= sector * 2) {
        const last = size / sector - 1;
        for ([_]u64{ 1, last }) |lba| {
            if (try validGptHeader(reader, size, sector_size, lba)) {
                found.add(lba * sector, .gpt, .partition_table, "EFI PART");
            }
        }
    }
    return found;
}

const fixture = @import("device_signatures_fixture.zig");
const testing = std.testing;

/// The exact sparse patches generated by the independent regular-file XSH
/// oracle. Even the 256 GiB btrfs backup location uses no large allocation.
const SparseReader = struct {
    size: u64,
    patches: []const fixture.Patch,

    pub fn readAt(self: SparseReader, offset: u64, out: []u8) error{InvalidFixture}!bool {
        if (offset > self.size or out.len > self.size - offset) return false;
        const end = offset + out.len;
        @memset(out, 0);
        for (self.patches) |patch| {
            const patch_end = std.math.add(u64, patch.offset, patch.bytes.len) catch return error.InvalidFixture;
            if (patch_end > self.size) return error.InvalidFixture;
            const start = @max(offset, patch.offset);
            const stop = @min(end, patch_end);
            if (start >= stop) continue;
            const from: usize = @intCast(start - patch.offset);
            const to: usize = @intCast(start - offset);
            const count: usize = @intCast(stop - start);
            @memcpy(out[to..][0..count], patch.bytes[from..][0..count]);
        }
        return true;
    }
};

fn expectCase(case: fixture.Case) !void {
    const actual = try scan(SparseReader{ .size = case.size, .patches = case.patches }, case.size, case.sector_size);
    testing.expectEqual(case.expected.len, actual.items().len) catch |err| {
        std.debug.print("signature fixture {s}\n", .{case.name});
        return err;
    };
    for (case.expected, actual.items()) |expected, observed| {
        try testing.expectEqual(expected.offset, observed.offset);
        try testing.expectEqualStrings(expected.filesystem, @tagName(observed.format));
        try testing.expectEqualStrings(expected.kind, observed.kind.name());
        try testing.expectEqualSlices(u8, expected.magic, observed.magic);
    }
}

test "regular-file signatures exactly match all pinned XSH fixture records" {
    for (fixture.cases) |case| try expectCase(case);
}

test "4 KiB logical-sector geometry model controls are independent of device access" {
    for (fixture.geometry_cases) |case| try expectCase(case);
}

test "read budget failure during primary GPT array cannot yield partial success" {
    const Reader = struct {
        source: SparseReader,

        pub fn readAt(self: @This(), offset: u64, out: []u8) !bool {
            if (offset == 2 * 4096 and out.len == 4096) return error.BudgetExhausted;
            return self.source.readAt(offset, out);
        }
    };
    const case = fixture.geometry_cases[0];
    const reader = Reader{ .source = .{ .size = case.size, .patches = case.patches } };
    try testing.expectError(error.BudgetExhausted, scan(reader, case.size, case.sector_size));
}

test "bounded bytes reader handles every short prefix and exact magic" {
    var bytes: [512]u8 = @splat(0);
    @memcpy(bytes[0..4], "XFSB");
    for (0..bytes.len + 1) |count| {
        const matches = scanBytes(bytes[0..count]);
        try testing.expectEqual(@as(usize, if (count >= 4) 1 else 0), matches.items().len);
    }
    const matches = scanBytes(&bytes);
    try testing.expectEqual(Format.xfs, matches.items()[0].format);
    try testing.expectEqualStrings("XFSB", matches.items()[0].magic);
    var destination: [2]u8 = undefined;
    const reader = BytesReader{ .bytes = &bytes };
    try testing.expect(!try reader.readAt(std.math.maxInt(u64), &destination));
    try testing.expect(!try reader.readAt(511, &destination));
}

test "invalid sector geometry and reader failure are explicit" {
    const reader = BytesReader{ .bytes = "" };
    for ([_]u16{ 0, 511, 513, 8192 }) |sector| {
        try testing.expectError(error.InvalidSectorSize, scan(reader, 0, sector));
    }
    const broken = struct {
        pub fn readAt(_: @This(), _: u64, _: []u8) error{ReadFailed}!bool {
            return error.ReadFailed;
        }
    }{};
    try testing.expectError(error.ReadFailed, scan(broken, 4096, 512));
}
