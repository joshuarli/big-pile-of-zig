const std = @import("std");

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
        self.file.writePositionalAll(self.io, src, offset) catch |err| return .{ .io = err };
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
    return std.fmt.allocPrint(a, "{s}-{s}-{s}-{s}-{s}", .{ hex[0..8], hex[8..12], hex[12..16], hex[16..20], hex[20..32] });
}

fn parseGuid(io: std.Io, str: []const u8, generate: bool) ![16]u8 {
    var bytes: [16]u8 = undefined;
    if (generate and str.len == 0) {
        try io.randomSecure(&bytes);
        bytes[6] = (bytes[6] & 15) | 64;
        bytes[8] = (bytes[8] & 63) | 128;
    } else {
        if (str.len != 36 or str[8] != '-' or str[13] != '-' or str[18] != '-' or str[23] != '-') return error.InvalidGuid;
        var hex: [32]u8 = undefined;
        var index: usize = 0;
        for (str, 0..) |byte, i| switch (i) {
            8, 13, 18, 23 => {},
            else => {
                if (!std.ascii.isHex(byte)) return error.InvalidGuid;
                hex[index] = byte;
                index += 1;
            },
        };
        _ = std.fmt.hexToBytes(&bytes, &hex) catch return error.InvalidGuid;
        if (std.mem.allEqual(u8, &bytes, 0)) return error.InvalidGuid;
    }
    return swapGuid(bytes);
}

const Read = union(enum) { table: Table, failure: Failure };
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
    return .{ .table = .{ .label = "dos", .id = try std.fmt.allocPrint(a, "0x{x:0>8}", .{get(u32, sector, 440)}), .sector_size = @intCast(device.sector), .partitions = parts.items } };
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
            .index = @intCast(i + 1), .start = @intCast(start), .end = @intCast(end), .size = @intCast(end - start + 1),
            .kind = try formatGuid(a, entry[0..16].*), .uuid = try formatGuid(a, uuid), .name = name.items,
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

fn parseHex(comptime T: type, text: []const u8, max: usize) ?T {
    const digits = if (std.mem.startsWith(u8, text, "0x")) text[2..] else text;
    if (digits.len == 0 or digits.len > max) return null;
    for (digits) |digit| if (!std.ascii.isHex(digit)) return null;
    return std.fmt.parseInt(T, digits, 16) catch null;
}

pub fn write(device: Device, a: std.mem.Allocator, table: Table) error{OutOfMemory}!?Failure {
    if (table.sector_size != device.sector or !std.math.isPowerOfTwo(device.sector) or device.bytes % device.sector != 0) return .{ .message = "table sector size does not match device geometry" };
    const gpt = std.mem.eql(u8, table.label, "gpt");
    if (!gpt and !std.mem.eql(u8, table.label, "dos")) return .{ .message = "partition-table label must be `dos` or `gpt`" };
    const sectors = device.bytes / device.sector;
    const entry_sectors = std.math.divCeil(u64, 128 * 128, device.sector) catch unreachable;
    if (sectors < 2 or (gpt and (sectors < 34 or sectors <= 2 * entry_sectors + 4))) return .{ .message = if (gpt) "device is too small for GPT" else "device is too small for DOS" };
    const first = if (gpt) 2 + entry_sectors else 1;
    const last = if (gpt) sectors - entry_sectors - 2 else sectors - 1;
    const max: i64 = if (gpt) 128 else 4;
    if (table.partitions.len > max) return .{ .message = "too many partitions for table" };
    var indices: std.bit_set.StaticBitSet(128) = .empty;
    for (table.partitions) |part| {
        if (part.index < 1 or part.index > max or indices.isSet(@intCast(part.index - 1))) return .{ .message = "partition index is invalid or duplicated" };
        indices.set(@intCast(part.index - 1));
        if (part.start < first or part.end < part.start or part.end > last or part.size != part.end - part.start + 1) return .{ .message = "partition extent is invalid or outside the usable LBA range" };
    }
    for (table.partitions, 0..) |part, i| if (overlaps(table.partitions[0..i], part)) return .{ .message = "partition extents overlap" };
    if (if (gpt) try writeGpt(device, a, table, sectors, entry_sectors) else try writeDos(device, a, table, sectors)) |failure| return failure;
    device.file.sync(device.io) catch |err| return .{ .io = err };
    if (device.block) {
        const code = std.posix.errno(std.c.ioctl(device.file.handle, 0x125f, @as(c_int, 0)));
        if (code != .SUCCESS) return .{ .errno = code };
    }
    return null;
}

fn writeDos(device: Device, a: std.mem.Allocator, table: Table, sectors: u64) error{OutOfMemory}!?Failure {
    const sector = try a.alloc(u8, device.sector);
    if (device.readAt(sector, 0)) |failure| return failure;
    const protective = get(u16, sector, 510) == 0xaa55 and (sector[450] == 0xee or sector[466] == 0xee or sector[482] == 0xee or sector[498] == 0xee);
    @memset(sector[446..510], 0);
    if (table.id.len != 0) put(u32, sector, 440, parseHex(u32, table.id, 8) orelse return .{ .message = "invalid DOS disk identifier" });
    for (table.partitions) |part| {
        if (part.start > std.math.maxInt(u32) or part.size > std.math.maxInt(u32)) return .{ .message = "DOS partition size is out of range" };
        const kind = parseHex(u8, part.kind, 2) orelse return .{ .message = "invalid DOS partition type" };
        if (kind == 0 or kind == 5 or kind == 15 or kind == 133) return .{ .message = "empty and extended DOS partition types are unsupported" };
        if (part.uuid.len != 0 or part.name.len != 0) return .{ .message = "DOS partitions cannot store UUIDs or names" };
        const entry = sector[446 + @as(usize, @intCast(part.index - 1)) * 16 ..][0..16];
        @memset(entry[1..4], 0xff);
        entry[4] = kind;
        @memset(entry[5..8], 0xff);
        put(u32, entry, 8, @intCast(part.start));
        put(u32, entry, 12, @intCast(part.size));
    }
    put(u16, sector, 510, 0xaa55);
    if (protective and sectors > 2) {
        const previous = try a.alloc(u8, device.sector);
        for ([_]u64{ 1, sectors - 1 }) |lba| {
            const offset = lba * device.sector;
            if (device.readAt(previous, offset)) |failure| return failure;
            if (std.mem.startsWith(u8, previous, "EFI PART")) {
                @memset(previous, 0);
                if (device.writeAt(previous, offset)) |failure| return failure;
            }
        }
    }
    return device.writeAt(sector, 0);
}

fn writeGpt(device: Device, a: std.mem.Allocator, table: Table, sectors: u64, entry_sectors: u64) error{OutOfMemory}!?Failure {
    const disk = parseGuid(device.io, table.id, true) catch |err| return if (err == error.InvalidGuid) .{ .message = "invalid GPT id GUID" } else .{ .io = err };
    var ids: std.AutoHashMapUnmanaged([16]u8, void) = .empty;
    try ids.put(a, disk, {});
    const entries = try a.alloc(u8, @intCast(entry_sectors * device.sector));
    @memset(entries, 0);
    for (table.partitions) |part| {
        const kind = parseGuid(device.io, part.kind, false) catch return .{ .message = "invalid GPT type GUID" };
        const uuid = parseGuid(device.io, part.uuid, true) catch |err| return if (err == error.InvalidGuid) .{ .message = "invalid GPT uuid GUID" } else .{ .io = err };
        if (ids.contains(uuid)) return .{ .message = "GPT UUIDs must be distinct" };
        try ids.put(a, uuid, {});
        const entry = entries[@as(usize, @intCast(part.index - 1)) * 128 ..][0..128];
        entry[0..16].* = kind;
        entry[16..32].* = uuid;
        put(u64, entry, 32, @intCast(part.start));
        put(u64, entry, 40, @intCast(part.end));
        const name = std.unicode.utf8ToUtf16LeAlloc(a, part.name) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidUtf8 => return .{ .message = "GPT name must be valid UTF-8" },
        };
        if (name.len > 36 or std.mem.indexOfScalar(u16, name, 0) != null) return .{ .message = "GPT name exceeds 36 UTF-16 units or contains NUL" };
        for (name, 0..) |unit, i| put(u16, entry, 56 + 2 * i, std.mem.littleToNative(u16, unit));
    }
    const sector = try a.alloc(u8, device.sector);
    @memset(sector, 0);
    sector[448] = 2;
    sector[450] = 0xee;
    @memset(sector[451..454], 0xff);
    put(u32, sector, 454, 1);
    put(u32, sector, 458, @intCast(@min(sectors - 1, std.math.maxInt(u32))));
    put(u16, sector, 510, 0xaa55);
    if (device.writeAt(sector, 0)) |failure| return failure;
    const crc = std.hash.Crc32.hash(entries[0 .. 128 * 128]);
    for ([_]u64{ 1, sectors - 1 }, [_]u64{ sectors - 1, 1 }, [_]u64{ 2, sectors - entry_sectors - 1 }) |here, there, lba| {
        @memset(sector, 0);
        sector[0..8].* = "EFI PART".*;
        put(u32, sector, 8, 0x10000);
        put(u32, sector, 12, 92);
        put(u64, sector, 24, here);
        put(u64, sector, 32, there);
        put(u64, sector, 40, 2 + entry_sectors);
        put(u64, sector, 48, sectors - entry_sectors - 2);
        sector[56..72].* = disk;
        put(u64, sector, 72, lba);
        put(u32, sector, 80, 128);
        put(u32, sector, 84, 128);
        put(u32, sector, 88, crc);
        put(u32, sector, 16, std.hash.Crc32.hash(sector[0..92]));
        if (device.writeAt(entries, lba * device.sector)) |failure| return failure;
        if (device.writeAt(sector, here * device.sector)) |failure| return failure;
    }
    return null;
}
