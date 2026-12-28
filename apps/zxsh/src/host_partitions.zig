const std = @import("std");
const partition = @import("sys").linux.partition;

pub const Partition = partition.Partition;

pub const Table = struct {
    label: []const u8,
    id: []const u8,
    sector_size: i64,
    partitions: []const Partition,
};

pub const Failure = union(enum) {
    message: []const u8,
    errno: std.posix.E,
    io: anyerror,
};

pub const Device = struct {
    file: std.Io.File,
    io: std.Io,
    sector: usize,
    bytes: u64,
    block: bool,

    pub fn open(io: std.Io, path: []const u8, writable: bool) union(enum) { device: Device, failure: Failure } {
        const file = std.Io.Dir.cwd().openFile(io, path, .{ .mode = if (writable) .read_write else .read_only, .allow_directory = true }) catch |err| return .{ .failure = .{ .io = err } };
        var keep = false;
        defer if (!keep) file.close(io);
        const stat = file.stat(io) catch |err| return .{ .failure = .{ .io = err } };
        const block = stat.kind == .block_device;
        var sector: u32 = 512;
        var bytes = stat.size;
        if (block) {
            const sector_code = std.posix.errno(std.c.ioctl(file.handle, 0x1268, &sector));
            if (sector_code != .SUCCESS) return .{ .failure = .{ .errno = sector_code } };
            const size_code = std.posix.errno(std.c.ioctl(file.handle, @bitCast(@as(u32, 0x80081272)), &bytes));
            if (size_code != .SUCCESS) return .{ .failure = .{ .errno = size_code } };
        } else if (stat.kind != .file) return .{ .failure = .{ .message = "device must be a regular file or block device" } };
        if (sector < 512) return .{ .failure = .{ .message = "sector size is too small" } };
        keep = true;
        return .{ .device = .{ .file = file, .io = io, .sector = sector, .bytes = bytes, .block = block } };
    }

    pub fn close(self: Device) void {
        self.file.close(self.io);
    }

    fn readAt(self: Device, dest: []u8, offset: u64) ?Failure {
        if (offset > self.bytes or dest.len > self.bytes - offset) return .{ .message = "disk read exceeds device geometry" };
        const n = self.file.readPositionalAll(self.io, dest, offset) catch |err| return .{ .io = err };
        return if (n == dest.len) null else .{ .message = "failed to fill whole buffer" };
    }

    fn writeAt(self: Device, src: []const u8, offset: u64) ?Failure {
        if (offset > self.bytes or src.len > self.bytes - offset) return .{ .message = "disk write exceeds device geometry" };
        self.file.writePositionalAll(self.io, src, offset) catch |err| return .{ .io = err };
        return null;
    }

    /// The pure encoder requests one UUID's entropy exactly when needed.
    pub fn next(self: Device) std.Io.RandomSecureError!partition.Guid {
        var bytes: partition.Guid = undefined;
        try self.io.randomSecure(&bytes);
        return bytes;
    }

    fn sync(self: Device) ?Failure {
        self.file.sync(self.io) catch |err| return .{ .io = err };
        return null;
    }

    fn reread(self: Device) ?Failure {
        const code = std.posix.errno(std.c.ioctl(self.file.handle, 0x125f, @as(c_int, 0)));
        if (code != .SUCCESS) return .{ .errno = code };
        return null;
    }
};

fn get(comptime T: type, bytes: []const u8, offset: usize) T {
    return std.mem.readInt(T, bytes[offset..][0..@sizeOf(T)], .little);
}

fn put(comptime T: type, bytes: []u8, offset: usize, value: T) void {
    std.mem.writeInt(T, bytes[offset..][0..@sizeOf(T)], value, .little);
}

fn overlaps(parts: []const Partition, candidate: Partition) bool {
    for (parts) |part| if (candidate.start <= part.end and part.start <= candidate.end) return true;
    return false;
}

fn swapGuid(bytes: [16]u8) [16]u8 {
    return .{ bytes[3], bytes[2], bytes[1], bytes[0], bytes[5], bytes[4], bytes[7], bytes[6], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15] };
}

fn formatGuid(a: std.mem.Allocator, raw: [16]u8) error{OutOfMemory}![]const u8 {
    const hex = std.fmt.bytesToHex(swapGuid(raw), .lower);
    return a.print("{s}-{s}-{s}-{s}-{s}", .{ hex[0..8], hex[8..12], hex[12..16], hex[16..20], hex[20..32] });
}

pub const Read = union(enum) { table: Table, failure: Failure };
const invalid_gpt: Failure = .{ .message = "invalid GPT geometry or checksum" };

pub fn read(device: Device, a: std.mem.Allocator) error{OutOfMemory}!Read {
    const sectors = device.bytes / device.sector;
    if (sectors == 0) return .{ .failure = .{ .message = "device is too small" } };
    const sector = try a.alloc(u8, device.sector);
    if (sectors > 1) {
        if (device.readAt(sector, device.sector)) |failure| return .{ .failure = failure };
        if (std.mem.startsWith(u8, sector, "EFI PART")) return readGpt(device, a, sector, sectors);
    }
    if (device.readAt(sector, 0)) |failure| return .{ .failure = failure };
    if (get(u16, sector, 510) != 0xaa55) return .{ .table = .{ .label = "none", .id = "", .sector_size = @intCast(device.sector), .partitions = &.{} } };
    var parts: std.ArrayList(Partition) = .empty;
    for (0..4) |i| {
        const part = sector[446 + i * 16 ..][0..16];
        const kind = part[4];
        const start: i64 = get(u32, part, 8);
        const size: i64 = get(u32, part, 12);
        if (kind == 0 and size == 0) continue;
        if (kind == 5 or kind == 15 or kind == 133) return .{ .failure = .{ .message = "extended DOS partition tables are unsupported" } };
        const end = start + size - 1;
        if (kind == 0 or start < 1 or size < 1 or end >= sectors) return .{ .failure = .{ .message = "invalid DOS partition extent" } };
        const value: Partition = .{ .index = @intCast(i + 1), .start = start, .end = end, .size = size, .kind = try a.dupe(u8, &std.fmt.bytesToHex([1]u8{kind}, .lower)) };
        if (overlaps(parts.items, value)) return .{ .failure = .{ .message = "DOS partition extents overlap" } };
        try parts.append(a, value);
    }
    return .{ .table = .{ .label = "dos", .id = try a.print("0x{x:0>8}", .{get(u32, sector, 440)}), .sector_size = @intCast(device.sector), .partitions = parts.items } };
}

fn readGpt(device: Device, a: std.mem.Allocator, header: []u8, sectors: u64) error{OutOfMemory}!Read {
    const header_len = get(u32, header, 12);
    const header_crc = get(u32, header, 16);
    const first = get(u64, header, 40);
    const last = get(u64, header, 48);
    const lba = get(u64, header, 72);
    const count = get(u32, header, 80);
    const stride = get(u32, header, 84);
    const disk = header[56..72].*;
    if (header_len < 92 or header_len > header.len or count == 0 or stride < 128 or stride % 128 != 0 or
        get(u64, header, 24) != 1 or get(u64, header, 32) != sectors - 1 or first > last or last >= sectors or
        lba < 2 or lba >= first or std.mem.allEqual(u8, &disk, 0))
        return .{ .failure = invalid_gpt };
    put(u32, header, 16, 0);
    const len = @as(u64, count) * stride;
    if (std.hash.Crc32.hash(header[0..header_len]) != header_crc or len > (first - lba) * device.sector) return .{ .failure = invalid_gpt };
    const offset = lba * device.sector;
    var crc = std.hash.Crc32.init();
    var chunk: [65536]u8 = undefined;
    var pos: u64 = 0;
    while (pos < len) {
        const n: usize = @intCast(@min(len - pos, chunk.len));
        if (device.readAt(chunk[0..n], offset + pos)) |failure| return .{ .failure = failure };
        crc.update(chunk[0..n]);
        pos += n;
    }
    if (crc.final() != get(u32, header, 88)) return .{ .failure = invalid_gpt };
    var parts: std.ArrayList(Partition) = .empty;
    var ids: std.AutoHashMapUnmanaged([16]u8, void) = .empty;
    try ids.put(a, disk, {});
    for (0..count) |i| {
        var entry: [128]u8 = undefined;
        if (device.readAt(&entry, offset + @as(u64, i) * stride)) |failure| return .{ .failure = failure };
        if (std.mem.allEqual(u8, entry[0..16], 0)) continue;
        const uuid = entry[16..32].*;
        const start = get(u64, &entry, 32);
        const end = get(u64, &entry, 40);
        if (std.mem.allEqual(u8, &uuid, 0) or ids.contains(uuid) or start < first or end > last or start > end or end > std.math.maxInt(i64)) return .{ .failure = invalid_gpt };
        try ids.put(a, uuid, {});
        var units: [36]u16 = undefined;
        var n: usize = 0;
        for (&units, 0..) |*unit, j| {
            unit.* = get(u16, &entry, 56 + 2 * j);
            if (unit.* == 0) break;
            n += 1;
        }
        var name: std.ArrayList(u8) = .empty;
        var j: usize = 0;
        while (j < n) : (j += 1) {
            const unit = units[j];
            const point: u21 = if (unit >= 0xd800 and unit <= 0xdbff and j + 1 < n and units[j + 1] >= 0xdc00 and units[j + 1] <= 0xdfff) blk: {
                j += 1;
                break :blk 0x10000 + ((@as(u21, unit) - 0xd800) << 10) + (@as(u21, units[j]) - 0xdc00);
            } else if (unit >= 0xd800 and unit <= 0xdfff) 0xfffd else unit;
            var encoded: [4]u8 = undefined;
            const bytes = std.unicode.utf8Encode(point, &encoded) catch unreachable;
            try name.appendSlice(a, encoded[0..bytes]);
        }
        const part: Partition = .{
            .index = @intCast(i + 1),
            .start = @intCast(start),
            .end = @intCast(end),
            .size = @intCast(end - start + 1),
            .kind = try formatGuid(a, entry[0..16].*),
            .uuid = try formatGuid(a, uuid),
            .name = name.items,
        };
        try parts.append(a, part);
    }
    const Extent = struct {
        fn less(_: void, left: Partition, right: Partition) bool {
            return left.start < right.start;
        }
    };
    const extents = try a.dupe(Partition, parts.items);
    std.mem.sort(Partition, extents, {}, Extent.less);
    if (extents.len > 1) for (extents[1..], extents[0 .. extents.len - 1]) |right, left| {
        if (left.end >= right.start) return .{ .failure = invalid_gpt };
    };
    return .{ .table = .{ .label = "gpt", .id = try formatGuid(a, disk), .sector_size = @intCast(device.sector), .partitions = parts.items } };
}

fn planFailure(err: anyerror, label: partition.Label) Failure {
    return switch (err) {
        error.InvalidGeometry => .{ .message = "table sector size does not match device geometry" },
        error.DeviceTooSmall => .{ .message = if (label == .gpt) "device is too small for GPT" else "device is too small for DOS" },
        error.TooManyPartitions => .{ .message = "too many partitions for table" },
        error.InvalidIndex => .{ .message = "partition index is invalid or duplicated" },
        error.InvalidExtent => .{ .message = "partition extent is invalid or outside the usable LBA range" },
        error.OverlappingPartitions => .{ .message = "partition extents overlap" },
        error.InvalidDosId => .{ .message = "invalid DOS disk identifier" },
        error.InvalidDosType => .{ .message = "invalid DOS partition type" },
        error.UnsupportedDosType => .{ .message = "empty and extended DOS partition types are unsupported" },
        error.DosFieldOutOfRange => .{ .message = "DOS partition size is out of range" },
        error.UnsupportedDosMetadata => .{ .message = "DOS partitions cannot store UUIDs or names" },
        error.InvalidDiskGuid => .{ .message = "invalid GPT id GUID" },
        error.InvalidTypeGuid => .{ .message = "invalid GPT type GUID" },
        error.InvalidPartitionGuid => .{ .message = "invalid GPT uuid GUID" },
        error.DuplicateGuid => .{ .message = "GPT UUIDs must be distinct" },
        error.InvalidGptNameEncoding => .{ .message = "GPT name must be valid UTF-8" },
        error.InvalidGptName => .{ .message = "GPT name exceeds 36 UTF-16 units or contains NUL" },
        else => .{ .io = err },
    };
}

pub fn write(device: Device, a: std.mem.Allocator, table: Table) error{OutOfMemory}!?Failure {
    return writeWith(device, a, device.sector, device.bytes, device.block, table);
}

/// Own only actual I/O ordering here. The pure sys encoder owns every
/// partition, GUID, name and metadata validation/encoding rule.
fn writeWith(writer: anytype, a: std.mem.Allocator, sector_size: usize, bytes: u64, block: bool, table: Table) error{OutOfMemory}!?Failure {
    // Keep geometry refusal ahead of an invalid label, as in XSH.
    if (table.sector_size < 0 or sector_size < 512 or table.sector_size != sector_size or
        !std.math.isPowerOfTwo(sector_size) or bytes % sector_size != 0)
        return .{ .message = "table sector size does not match device geometry" };
    const label: partition.Label = if (std.mem.eql(u8, table.label, "gpt")) .gpt else if (std.mem.eql(u8, table.label, "dos")) .dos else return .{ .message = "partition-table label must be `dos` or `gpt`" };
    const geometry = partition.Geometry{ .total_bytes = bytes, .sector_size = sector_size };
    const description = partition.Table{
        .label = label,
        .id = table.id,
        .sector_size = @intCast(table.sector_size),
        .partitions = table.partitions,
    };
    // The reference validates all slots/extents before DOS's first read or
    // GPT's first entropy request. The same pure check also protects prepare.
    partition.validate(geometry, description) catch |err| return planFailure(err, label);
    if (label == .dos) {
        const sector = try a.alloc(u8, sector_size);
        defer a.free(sector);
        if (writer.readAt(sector, 0)) |failure| return failure;
        const existing = partition.Existing{ .sector0 = sector[0..512].* };
        const plan = partition.prepareWithEntropy(geometry, existing, description, writer) catch |err| return planFailure(err, label);
        const dos = &plan.dos;
        // Preserve trailing bytes on sectors wider than the DOS metadata.
        @memcpy(sector[0..512], &dos.sector0);
        if (dos.probe_old_gpt) {
            const previous = try a.alloc(u8, sector_size);
            defer a.free(previous);
            // Preserve the old operation order exactly, including partial
            // I/O failure: probe primary, clear it if recognized, then probe
            // backup, then clear it if recognized, before writing sector0.
            const sectors = bytes / sector_size;
            for ([_]u64{ 1, sectors - 1 }) |lba| {
                const offset = lba * sector_size;
                if (writer.readAt(previous, offset)) |failure| return failure;
                if (std.mem.startsWith(u8, previous, "EFI PART")) {
                    @memset(previous, 0);
                    if (writer.writeAt(previous, offset)) |failure| return failure;
                }
            }
        }
        if (writer.writeAt(sector, 0)) |failure| return failure;
    } else {
        const plan = partition.prepareWithEntropy(geometry, .{}, description, writer) catch |err| return planFailure(err, label);
        const gpt = &plan.gpt;
        // Use the complete padded buffers in the original single-write
        // order. No CRC, GUID or GPT header fields are encoded here.
        const entries_len = std.math.cast(usize, gpt.entry_sectors * sector_size) orelse
            return .{ .message = "disk write is too large" };
        const entries = try a.alloc(u8, entries_len);
        defer a.free(entries);
        @memset(entries, 0);
        @memcpy(entries[0..gpt.entries.len], &gpt.entries);
        const sector = try a.alloc(u8, sector_size);
        defer a.free(sector);
        @memset(sector, 0);
        @memcpy(sector[0..gpt.sector0.len], &gpt.sector0);
        if (writer.writeAt(sector, 0)) |failure| return failure;
        if (writer.writeAt(entries, 2 * sector_size)) |failure| return failure;
        @memset(sector, 0);
        @memcpy(sector[0..gpt.primary_header.len], &gpt.primary_header);
        if (writer.writeAt(sector, sector_size)) |failure| return failure;
        if (writer.writeAt(entries, gpt.backup_entries_lba * sector_size)) |failure| return failure;
        @memset(sector, 0);
        @memcpy(sector[0..gpt.backup_header.len], &gpt.backup_header);
        if (writer.writeAt(sector, bytes - sector_size)) |failure| return failure;
    }
    if (writer.sync()) |failure| return failure;
    if (block) return writer.reread();
    return null;
}

const testing = std.testing;
const linux_type = "0fc63daf-8483-4772-8e79-3d69d8477de4";
const efi_type = "c12a7328-f81f-11d2-ba4b-00a0c93ec93b";
const disk_id = "01234567-89ab-cdef-8012-3456789abcde";
const part_id = "11223344-5566-7788-99aa-bbccddeeff00";

const Operation = union(enum) {
    read: struct { offset: u64, len: usize },
    write: struct { offset: u64, len: usize },
    entropy,
    sync,
    reread,
};

/// Bounded caller-memory oracle for errors and exact ordering. It never
/// opens devices or files; the block flag only tests abstract reread order.
const FakeWriter = struct {
    image: []u8,
    operations: [16]Operation = undefined,
    count: usize = 0,
    fail_at: ?usize = null,
    entropy_count: u8 = 0,

    fn record(self: *FakeWriter, event: Operation) bool {
        const index = self.count;
        self.operations[index] = event;
        self.count += 1;
        return self.fail_at == index;
    }

    fn readAt(self: *FakeWriter, out: []u8, offset: u64) ?Failure {
        if (self.record(.{ .read = .{ .offset = offset, .len = out.len } })) return .{ .io = error.InputOutput };
        const start: usize = @intCast(offset);
        if (start > self.image.len or out.len > self.image.len - start) return .{ .message = "fixture read exceeds geometry" };
        @memcpy(out, self.image[start..][0..out.len]);
        return null;
    }

    fn writeAt(self: *FakeWriter, bytes: []const u8, offset: u64) ?Failure {
        if (self.record(.{ .write = .{ .offset = offset, .len = bytes.len } })) return .{ .io = error.InputOutput };
        const start: usize = @intCast(offset);
        if (start > self.image.len or bytes.len > self.image.len - start) return .{ .message = "fixture write exceeds geometry" };
        @memcpy(self.image[start..][0..bytes.len], bytes);
        return null;
    }

    pub fn next(self: *FakeWriter) error{EntropyUnavailable}!partition.Guid {
        if (self.record(.entropy)) return error.EntropyUnavailable;
        self.entropy_count += 1;
        return @splat(self.entropy_count * 16);
    }

    fn sync(self: *FakeWriter) ?Failure {
        return if (self.record(.sync)) .{ .io = error.InputOutput } else null;
    }

    fn reread(self: *FakeWriter) ?Failure {
        return if (self.record(.reread)) .{ .errno = .BUSY } else null;
    }

    fn trace(self: *const FakeWriter) []const Operation {
        return self.operations[0..self.count];
    }
};

fn expectMessage(failure: ?Failure, expected: []const u8) !void {
    if (failure) |why| switch (why) {
        .message => |message| return testing.expectEqualStrings(expected, message),
        else => return error.TestUnexpectedResult,
    };
    return error.TestUnexpectedResult;
}

fn expectIo(failure: ?Failure, expected: anyerror) !void {
    if (failure) |why| switch (why) {
        .io => |err| return testing.expectEqual(expected, err),
        else => return error.TestUnexpectedResult,
    };
    return error.TestUnexpectedResult;
}

fn expectTrace(writer: *const FakeWriter, expected: []const Operation) !void {
    try testing.expectEqual(expected.len, writer.trace().len);
    for (expected, writer.trace()) |want, actual| try testing.expectEqualDeep(want, actual);
}

fn expectDigest(bytes: []const u8, hex: []const u8) !void {
    var expected: [32]u8 = undefined;
    _ = try std.fmt.hexToBytes(&expected, hex);
    var actual: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &actual, .{});
    try testing.expectEqualSlices(u8, &expected, &actual);
}

fn sampleGpt() Table {
    return .{
        .label = "gpt",
        .id = disk_id,
        .sector_size = 512,
        .partitions = &.{
            .{ .index = 128, .start = 200, .end = 210, .size = 11, .kind = efi_type, .uuid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", .name = "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" },
            .{ .index = 3, .start = 64, .end = 127, .size = 64, .kind = linux_type, .uuid = part_id, .name = "root🚀" },
        },
    };
}

fn sampleDos() Table {
    return .{
        .label = "dos",
        .id = "0x87654321",
        .sector_size = 512,
        .partitions = &.{.{ .index = 4, .start = 64, .end = 127, .size = 64, .kind = "83" }},
    };
}

test "partition adapter matches exact GPT then DOS bytes and operation order" {
    var image: [131072]u8 = @splat(0xa5);
    var writer = FakeWriter{ .image = &image };
    try testing.expect((try writeWith(&writer, testing.allocator, 512, image.len, false, sampleGpt())) == null);
    try expectDigest(&image, "0f7a2959bf975bd2e17cfd1e317a2a9ce0afeb615ce173ead0ea2fab152fc865");
    try expectTrace(&writer, &.{
        .{ .write = .{ .offset = 0, .len = 512 } },
        .{ .write = .{ .offset = 1024, .len = 16384 } },
        .{ .write = .{ .offset = 512, .len = 512 } },
        .{ .write = .{ .offset = 223 * 512, .len = 16384 } },
        .{ .write = .{ .offset = 255 * 512, .len = 512 } },
        .sync,
    });
    writer = .{ .image = &image };
    try testing.expect((try writeWith(&writer, testing.allocator, 512, image.len, true, sampleDos())) == null);
    try expectDigest(&image, "d07c801663604731f0b648336a8cd8c71c05932117e74411a6e02cf31104d5f9");
    try expectTrace(&writer, &.{
        .{ .read = .{ .offset = 0, .len = 512 } },
        .{ .read = .{ .offset = 512, .len = 512 } },
        .{ .write = .{ .offset = 512, .len = 512 } },
        .{ .read = .{ .offset = 255 * 512, .len = 512 } },
        .{ .write = .{ .offset = 255 * 512, .len = 512 } },
        .{ .write = .{ .offset = 0, .len = 512 } },
        .sync,
        .reread,
    });
}

test "partition adapter preserves full 4 KiB sector buffers and generated GUIDs" {
    var image: [262144]u8 = @splat(0xa5);
    var writer = FakeWriter{ .image = &image };
    const dos = Table{
        .label = "dos",
        .id = "0x12345678",
        .sector_size = 4096,
        .partitions = &.{
            .{ .index = 4, .start = 63, .end = 63, .size = 1, .kind = "ef" },
            .{ .index = 1, .start = 1, .end = 1, .size = 1, .kind = "83" },
        },
    };
    try testing.expect((try writeWith(&writer, testing.allocator, 4096, image.len, false, dos)) == null);
    try expectDigest(&image, "2db2f8d9b6b6836eecb4ab8b83f9508ed5f657184b8b8df1bacf42797ec996d4");
    try expectTrace(&writer, &.{
        .{ .read = .{ .offset = 0, .len = 4096 } },
        .{ .write = .{ .offset = 0, .len = 4096 } },
        .sync,
    });
    @memset(&image, 0x73);
    writer = .{ .image = &image };
    const gpt = Table{
        .label = "gpt",
        .id = "",
        .sector_size = 4096,
        .partitions = &.{.{
            .index = 1,
            .start = 6,
            .end = 58,
            .size = 53,
            .kind = linux_type,
            .name = "λ𐐷",
        }},
    };
    try testing.expect((try writeWith(&writer, testing.allocator, 4096, image.len, false, gpt)) == null);
    try expectDigest(&image, "c0903d40c58aaddbca8da7d5b0fda1b143f2e67e49d963e9f83c18bf5a8550e5");
    try expectTrace(&writer, &.{
        .entropy,
        .entropy,
        .{ .write = .{ .offset = 0, .len = 4096 } },
        .{ .write = .{ .offset = 8192, .len = 16384 } },
        .{ .write = .{ .offset = 4096, .len = 4096 } },
        .{ .write = .{ .offset = 59 * 4096, .len = 16384 } },
        .{ .write = .{ .offset = 63 * 4096, .len = 4096 } },
        .sync,
    });
}

test "partition adapter preserves DOS first-fault and partial I/O ordering" {
    var image: [131072]u8 = @splat(0xa5);
    var writer = FakeWriter{ .image = &image };
    try testing.expect((try writeWith(&writer, testing.allocator, 512, image.len, false, sampleGpt())) == null);
    const original = image;
    var dos = sampleDos();
    dos.id = "not-hex";
    writer = .{ .image = &image };
    try expectMessage(try writeWith(&writer, testing.allocator, 512, image.len, false, dos), "invalid DOS disk identifier");
    try expectTrace(&writer, &.{.{ .read = .{ .offset = 0, .len = 512 } }});
    try testing.expectEqualSlices(u8, &original, &image);
    writer = .{ .image = &image, .fail_at = 0 };
    try expectIo(try writeWith(&writer, testing.allocator, 512, image.len, false, dos), error.InputOutput);
    try testing.expectEqualSlices(u8, &original, &image);

    dos = sampleDos();
    writer = .{ .image = &image, .fail_at = 3 };
    try expectIo(try writeWith(&writer, testing.allocator, 512, image.len, false, dos), error.InputOutput);
    try expectTrace(&writer, &.{
        .{ .read = .{ .offset = 0, .len = 512 } },
        .{ .read = .{ .offset = 512, .len = 512 } },
        .{ .write = .{ .offset = 512, .len = 512 } },
        .{ .read = .{ .offset = 255 * 512, .len = 512 } },
    });
    // A failed later backup probe does not retroactively erase a completed
    // earlier write, and cannot publish the replacement DOS sector.
    try testing.expect(std.mem.allEqual(u8, image[512..1024], 0));
    try testing.expectEqualSlices(u8, original[0..512], image[0..512]);
    try testing.expectEqualSlices(u8, original[1024..], image[1024..]);
}

test "partition adapter preserves geometry/slot/extent and entropy failure precedence" {
    var image: [131072]u8 = @splat(0xa5);
    var writer = FakeWriter{ .image = &image };
    const first = Partition{ .index = 1, .start = 64, .end = 80, .size = 17, .kind = linux_type };
    const second = Partition{ .index = 2, .start = 70, .end = 90, .size = 21, .kind = linux_type };
    const third = Partition{ .index = 129, .start = 100, .end = 110, .size = 11, .kind = linux_type };
    var table = Table{ .label = "bad", .id = "", .sector_size = 1024, .partitions = &.{} };
    try expectMessage(try writeWith(&writer, testing.allocator, 512, image.len, false, table), "table sector size does not match device geometry");
    table.sector_size = 512;
    try expectMessage(try writeWith(&writer, testing.allocator, 512, image.len, false, table), "partition-table label must be `dos` or `gpt`");
    table.label = "gpt";
    table.partitions = &.{ first, second, third };
    try expectMessage(try writeWith(&writer, testing.allocator, 512, image.len, false, table), "partition index is invalid or duplicated");
    try expectTrace(&writer, &.{});

    var invalid = first;
    invalid.kind = "invalid";
    table.partitions = &.{invalid};
    try expectMessage(try writeWith(&writer, testing.allocator, 512, image.len, false, table), "invalid GPT type GUID");
    try expectTrace(&writer, &.{.entropy}); // only disk entropy before bad type
    writer = .{ .image = &image, .fail_at = 0 };
    try expectIo(try writeWith(&writer, testing.allocator, 512, image.len, false, table), error.EntropyUnavailable);
    try expectTrace(&writer, &.{.entropy});

    writer = .{ .image = &image };
    table.id = disk_id;
    invalid.kind = linux_type;
    invalid.name = "bad\x00name";
    table.partitions = &.{invalid};
    try expectMessage(try writeWith(&writer, testing.allocator, 512, image.len, false, table), "GPT name exceeds 36 UTF-16 units or contains NUL");
    try expectTrace(&writer, &.{.entropy}); // requested UUID before name
    try testing.expect(std.mem.allEqual(u8, &image, 0xa5));
}

test "partition adapter stops on each GPT I/O failure without a later sync or write" {
    const expected = [_]Operation{
        .{ .write = .{ .offset = 0, .len = 512 } },
        .{ .write = .{ .offset = 1024, .len = 16384 } },
        .{ .write = .{ .offset = 512, .len = 512 } },
        .{ .write = .{ .offset = 223 * 512, .len = 16384 } },
        .{ .write = .{ .offset = 255 * 512, .len = 512 } },
        .sync,
        .reread,
    };
    var image: [131072]u8 = undefined;
    for (0..expected.len) |index| {
        @memset(&image, 0xa5);
        var writer = FakeWriter{ .image = &image, .fail_at = index };
        const err = try writeWith(&writer, testing.allocator, 512, image.len, true, sampleGpt());
        if (index == expected.len - 1) {
            try testing.expectEqual(std.posix.E.BUSY, err.?.errno);
        } else {
            try expectIo(err, error.InputOutput);
        }
        try expectTrace(&writer, expected[0 .. index + 1]);
        // No unattempted metadata span is modified; all later spans remain
        // the original sentinel. Sync/reread failures leave completed writes.
        for (expected[@min(index, 5)..5]) |event| switch (event) {
            .write => |span| {
                const start: usize = @intCast(span.offset);
                try testing.expect(std.mem.allEqual(u8, image[start..][0..span.len], 0xa5));
            },
            else => {},
        };
    }
}

fn exerciseAllocations(a: std.mem.Allocator) !void {
    var image: [131072]u8 = @splat(0xa5);
    var writer = FakeWriter{ .image = &image };
    const result = writeWith(&writer, a, 512, image.len, false, sampleGpt()) catch |err| {
        try testing.expect(std.mem.allEqual(u8, &image, 0xa5));
        try expectTrace(&writer, &.{});
        return err;
    };
    try testing.expect(result == null);
}

fn exerciseDosAllocations(a: std.mem.Allocator) !void {
    var image: [131072]u8 = @splat(0xa5);
    var writer = FakeWriter{ .image = &image };
    try testing.expect((try writeWith(&writer, testing.allocator, 512, image.len, false, sampleGpt())) == null);
    const original = image;
    writer = .{ .image = &image };
    const result = writeWith(&writer, a, 512, image.len, false, sampleDos()) catch |err| {
        try testing.expectEqualSlices(u8, &original, &image);
        for (writer.trace()) |op| try testing.expect(op == .read);
        return err;
    };
    try testing.expect(result == null);
}

test "partition adapter allocation failures are atomic and temporary storage is released" {
    try testing.checkAllAllocationFailures(testing.allocator, exerciseAllocations, .{});
    try testing.checkAllAllocationFailures(testing.allocator, exerciseDosAllocations, .{});
}

test "partition adapter actual owned regular file matches published GPT and DOS byte goldens" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var bytes: [131072]u8 = @splat(0xa5);
    {
        const file = try tmp.dir.createFile(io, "owned.img", .{});
        defer file.close(io);
        try file.writePositionalAll(io, &bytes, 0);
    }
    const path = try std.Io.Dir.path.join(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "owned.img" });
    defer testing.allocator.free(path);
    const device = switch (Device.open(io, path, true)) {
        .device => |value| value,
        .failure => return error.TestUnexpectedResult,
    };
    defer device.close();
    try testing.expect(!device.block);
    try testing.expectEqual(@as(usize, 512), device.sector);
    try testing.expect((try write(device, testing.allocator, sampleGpt())) == null);
    try testing.expect(device.readAt(&bytes, 0) == null);
    try expectDigest(&bytes, "0f7a2959bf975bd2e17cfd1e317a2a9ce0afeb615ce173ead0ea2fab152fc865");
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const parsed = switch (try read(device, arena.allocator())) {
        .table => |value| value,
        .failure => return error.TestUnexpectedResult,
    };
    try testing.expectEqualStrings("gpt", parsed.label);
    try testing.expectEqualStrings(disk_id, parsed.id);
    try testing.expectEqual(@as(usize, 2), parsed.partitions.len);
    try testing.expectEqualStrings(part_id, parsed.partitions[0].uuid);
    try testing.expectEqualStrings("root🚀", parsed.partitions[0].name);
    try testing.expectEqualStrings("aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", parsed.partitions[1].uuid);
    var invalid = sampleDos();
    invalid.id = "invalid";
    try expectMessage(try write(device, testing.allocator, invalid), "invalid DOS disk identifier");
    try testing.expect(device.readAt(&bytes, 0) == null);
    try expectDigest(&bytes, "0f7a2959bf975bd2e17cfd1e317a2a9ce0afeb615ce173ead0ea2fab152fc865");
    try testing.expect((try write(device, testing.allocator, sampleDos())) == null);
    try testing.expect(device.readAt(&bytes, 0) == null);
    try expectDigest(&bytes, "d07c801663604731f0b648336a8cd8c71c05932117e74411a6e02cf31104d5f9");
    const parsed_dos = switch (try read(device, arena.allocator())) {
        .table => |value| value,
        .failure => return error.TestUnexpectedResult,
    };
    try testing.expectEqualStrings("dos", parsed_dos.label);
    try testing.expectEqualStrings("0x87654321", parsed_dos.id);
    try testing.expectEqual(@as(usize, 1), parsed_dos.partitions.len);
    try testing.expectEqual(@as(i64, 4), parsed_dos.partitions[0].index);
    try testing.expectEqualStrings("83", parsed_dos.partitions[0].kind);
}

test "partition adapter replays every pinned ordinary regular-file oracle row" {
    const oracle = @import("host_partitions_oracle.zig").Cases(Table);
    var image: [131072]u8 = undefined;
    var saved_gpt: [131072]u8 = undefined;
    var have_gpt = false;
    for (oracle.rows) |case| {
        const fixture = image[0..case.size];
        if (case.previous_gpt) {
            try testing.expect(have_gpt);
            @memcpy(fixture, saved_gpt[0..case.size]);
        } else @memset(fixture, case.fill);
        try expectDigest(fixture, case.input_sha256);
        var writer = FakeWriter{ .image = fixture };
        const failure = try writeWith(&writer, testing.allocator, 512, fixture.len, false, case.table);
        if (std.mem.eql(u8, case.status, "ok")) {
            testing.expect(failure == null) catch |err| {
                std.debug.print("partition oracle {s} failure={any}\n", .{ case.name, failure });
                return err;
            };
        } else {
            try expectMessage(failure, case.status);
        }
        expectDigest(fixture, case.output_sha256) catch |err| {
            std.debug.print("partition oracle {s}\n", .{case.name});
            return err;
        };
        if (std.mem.eql(u8, case.name, "fixed-gpt")) {
            @memcpy(&saved_gpt, fixture);
            have_gpt = true;
        }
    }
}
