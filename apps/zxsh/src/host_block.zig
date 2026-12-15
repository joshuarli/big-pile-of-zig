//! Block-device control and the on-disk signatures `linux.block_signatures`
//! recognizes, as pinned XSH's `modules/linux/block_control.rs` defines them.
const std = @import("std");
const host_stat = @import("host_stat.zig");
const source = @import("source.zig");

const linux = std.os.linux;
const posix = std.posix;

pub const BLKROSET: u32 = 0x125d;
pub const BLKROGET: u32 = 0x125e;
pub const BLKRRPART: u32 = 0x125f;
pub const BLKFLSBUF: u32 = 0x1261;
pub const BLKSSZGET: u32 = 0x1268;
pub const BLKGETSIZE64: u32 = 0x8008_1272;
pub const BLKPBSZGET: u32 = 0x127b;
pub const FITRIM: u32 = 0xc018_5879;
pub const FIFREEZE: u32 = 0xc004_5877;
pub const FITHAW: u32 = 0xc004_5878;

pub const TrimRange = extern struct { start: u64, len: u64, minlen: u64 };

pub const Failure = union(enum) { errno: posix.E, message: []const u8 };

pub const Signature = struct { offset: u64, filesystem: []const u8, kind: []const u8, magic: []const u8 };

pub fn open(path: [*:0]const u8, write: bool) union(enum) { fd: posix.fd_t, errno: posix.E } {
    const fd = std.c.open(path, .{ .ACCMODE = if (write) .RDWR else .RDONLY, .NONBLOCK = true, .CLOEXEC = true });
    const code = std.c.errno(fd);
    return if (code != .SUCCESS) .{ .errno = code } else .{ .fd = fd };
}

pub fn ioctl(fd: posix.fd_t, request: u32, arg: usize) posix.E {
    while (true) {
        const code = linux.errno(linux.ioctl(fd, request, arg));
        if (code != .INTR) return code;
    }
}

/// Opens a signature operand: a regular file or a block device.
pub fn signatureFile(path: [*:0]const u8, write: bool) union(enum) { fd: posix.fd_t, failure: Failure } {
    const fd = switch (open(path, write)) {
        .fd => |fd| fd,
        .errno => |code| return .{ .failure = .{ .errno = code } },
    };
    const stat = switch (host_stat.descriptor(fd)) {
        .stat => |stat| stat,
        .errno => |code| {
            _ = std.c.close(fd);
            return .{ .failure = .{ .errno = code } };
        },
    };
    const kind = stat.mode & posix.S.IFMT;
    if (kind != posix.S.IFREG and kind != posix.S.IFBLK) {
        _ = std.c.close(fd);
        return .{ .failure = .{ .message = "path must be a regular file or block device" } };
    }
    return .{ .fd = fd };
}

/// Reads exactly `buffer.len` bytes at `offset`; false when the file ends first.
pub fn readAt(fd: posix.fd_t, buffer: []u8, offset: u64) error{Os}!bool {
    var done: usize = 0;
    while (done < buffer.len) {
        const count = linux.pread(fd, buffer[done..].ptr, buffer.len - done, @intCast(offset + done));
        switch (linux.errno(count)) {
            .SUCCESS => {},
            .INTR => continue,
            else => |code| {
                last_errno = code;
                return error.Os;
            },
        }
        if (count == 0) return false;
        done += count;
    }
    return true;
}

pub fn writeAt(fd: posix.fd_t, bytes: []const u8, offset: u64) posix.E {
    var done: usize = 0;
    while (done < bytes.len) {
        const count = linux.pwrite(fd, bytes[done..].ptr, bytes.len - done, @intCast(offset + done));
        switch (linux.errno(count)) {
            .SUCCESS => done += count,
            .INTR => {},
            else => |code| return code,
        }
    }
    return .SUCCESS;
}

/// The errno behind the last `error.Os` from this file's readers.
pub threadlocal var last_errno: posix.E = .SUCCESS;

fn le16(bytes: []const u8) u16 {
    return std.mem.readInt(u16, bytes[0..2], .little);
}

fn le32(bytes: []const u8) u32 {
    return std.mem.readInt(u32, bytes[0..4], .little);
}

fn le64(bytes: []const u8) u64 {
    return std.mem.readInt(u64, bytes[0..8], .little);
}

fn powerOfTwo(value: u64) bool {
    return value != 0 and value & (value - 1) == 0;
}

const Probe = struct {
    fd: posix.fd_t,
    found: std.ArrayList(Signature) = .empty,
    allocator: std.mem.Allocator,

    fn add(probe: *Probe, offset: u64, filesystem: []const u8, kind: []const u8, magic: []const u8) error{ Os, OutOfMemory }!void {
        var buffer: [16]u8 = undefined;
        const bytes = buffer[0..magic.len];
        if (try readAt(probe.fd, bytes, offset) and std.mem.eql(u8, bytes, magic))
            try probe.found.append(probe.allocator, .{ .offset = offset, .filesystem = filesystem, .kind = kind, .magic = magic });
    }
};

pub const Probed = union(enum) { signatures: []Signature, failure: Failure };

/// Every recognized signature in `fd`, ordered by offset.
pub fn signatures(allocator: std.mem.Allocator, fd: posix.fd_t) error{OutOfMemory}!Probed {
    return probeSignatures(allocator, fd) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.Os => .{ .failure = .{ .errno = last_errno } },
        error.InvalidSector => .{ .failure = .{ .message = "invalid block-device sector size" } },
    };
}

fn probeSignatures(allocator: std.mem.Allocator, fd: posix.fd_t) error{ Os, OutOfMemory, InvalidSector }!Probed {
    var probe: Probe = .{ .fd = fd, .allocator = allocator };
    var features: [12]u8 = undefined;
    const ext_type = if (try readAt(fd, &features, 1024 + 0x5c))
        if (le32(features[4..8]) & 0xc0 != 0 or le32(features[8..12]) & 0x28 != 0) "ext4" else if (le32(features[0..4]) & 4 != 0) "ext3" else "ext2"
    else
        "ext2";
    try probe.add(1024 + 0x38, ext_type, "filesystem", "\x53\xef");
    try probe.add(0, "xfs", "filesystem", "XFSB");
    try probe.add(0, "squashfs", "filesystem", "hsqs");
    try probe.add(16 * 2048 + 1, "iso9660", "filesystem", "CD001");
    for ([_]u64{ 64 * 1024, 64 * 1024 * 1024, 256 * 1024 * 1024 * 1024 }) |superblock|
        try probe.add(superblock + 0x40, "btrfs", "filesystem", "_BHRfS_M");
    for ([_]u64{ 4096, 8192, 16384, 32768, 65536 }) |page| {
        try probe.add(page - 10, "swap", "filesystem", "SWAPSPACE2");
        try probe.add(page - 10, "swap", "filesystem", "SWAP-SPACE");
    }
    var boot: [512]u8 = undefined;
    if (try readAt(fd, &boot, 0)) {
        const sector = le16(boot[11..13]);
        const signed = boot[510] == 0x55 and boot[511] == 0xaa;
        const fat = signed and powerOfTwo(sector) and sector >= 512 and sector <= 4096 and
            powerOfTwo(boot[13]) and !(boot[14] == 0 and boot[15] == 0) and boot[16] != 0;
        if (fat) {
            try probe.add(54, "vfat", "filesystem", "FAT12   ");
            try probe.add(54, "vfat", "filesystem", "FAT16   ");
            try probe.add(82, "vfat", "filesystem", "FAT32   ");
        }
        var partition = false;
        var at: usize = 446;
        while (at < 510) : (at += 16) {
            const entry = boot[at..][0..16];
            if ((entry[0] == 0 or entry[0] == 0x80) and entry[4] != 0 and le32(entry[8..12]) != 0 and le32(entry[12..16]) != 0) partition = true;
        }
        if (partition and signed) try probe.add(510, "dos", "partition-table", "\x55\xaa");
    }
    const stat = switch (host_stat.descriptor(fd)) {
        .stat => |stat| stat,
        .errno => |code| {
            last_errno = code;
            return error.Os;
        },
    };
    var size: u64 = stat.size;
    var sector: u64 = 512;
    if (stat.mode & posix.S.IFMT == posix.S.IFBLK) {
        var logical: i32 = 0;
        var code = ioctl(fd, BLKGETSIZE64, @intFromPtr(&size));
        if (code == .SUCCESS) code = ioctl(fd, BLKSSZGET, @intFromPtr(&logical));
        if (code != .SUCCESS) {
            last_errno = code;
            return error.Os;
        }
        if (logical < 512 or logical > 4096 or !powerOfTwo(@intCast(logical))) return error.InvalidSector;
        sector = @intCast(logical);
    }
    if (size >= sector * 2) {
        const last = size / sector - 1;
        for ([_]u64{ 1, last }) |lba| {
            if (try validGptHeader(allocator, fd, lba, sector, size))
                try probe.found.append(allocator, .{ .offset = lba * sector, .filesystem = "gpt", .kind = "partition-table", .magic = "EFI PART" });
        }
    }
    const found = probe.found.items;
    std.sort.block(Signature, found, {}, struct {
        fn lessThan(_: void, left: Signature, right: Signature) bool {
            return left.offset < right.offset;
        }
    }.lessThan);
    var kept: usize = 0;
    for (found) |signature| {
        if (kept != 0 and found[kept - 1].offset == signature.offset) continue;
        found[kept] = signature;
        kept += 1;
    }
    return .{ .signatures = found[0..kept] };
}

// GPT stores independently checksummed primary and backup headers. Each
// recognized magic must belong to a valid header at its claimed LBA.
fn validGptHeader(allocator: std.mem.Allocator, fd: posix.fd_t, lba: u64, sector: u64, size: u64) error{ Os, OutOfMemory }!bool {
    const header = try allocator.alloc(u8, @intCast(sector));
    defer allocator.free(header);
    if (!try readAt(fd, header, lba * sector)) return false;
    if (!std.mem.eql(u8, header[0..8], "EFI PART") or le32(header[8..12]) != 0x0001_0000) return false;
    const header_size = le32(header[12..16]);
    const alternate = le64(header[32..40]);
    const entries_lba = le64(header[72..80]);
    const entries_count: u64 = le32(header[80..84]);
    const entry_size: u64 = le32(header[84..88]);
    const entries_bytes = std.math.mul(u64, entries_count, entry_size) catch null;
    const entries_offset = std.math.mul(u64, entries_lba, sector) catch null;
    const entries_end: ?u64 = if (entries_offset != null and entries_bytes != null) std.math.add(u64, entries_offset.?, entries_bytes.?) catch null else null;
    const sectors = size / sector;
    if (header_size < 92 or header_size > sector or
        le32(header[20..24]) != 0 or le64(header[24..32]) != lba or
        alternate == 0 or alternate == lba or alternate >= sectors or
        le64(header[40..48]) <= 1 or
        le64(header[40..48]) > le64(header[48..56]) or
        le64(header[48..56]) >= sectors or
        entries_count == 0 or entry_size < 128 or entry_size % 128 != 0 or
        !powerOfTwo(entry_size / 128) or
        entries_end == null or entries_end.? > size)
        return false;
    const checksum = le32(header[16..20]);
    @memset(header[16..20], 0);
    if (std.hash.Crc32.hash(header[0..header_size]) != checksum) return false;
    var remaining = entries_bytes.?;
    var offset = entries_offset.?;
    var crc: std.hash.Crc32 = .init();
    var chunk: [4096]u8 = undefined;
    while (remaining != 0) {
        const length: usize = @intCast(@min(remaining, chunk.len));
        if (!try readAt(fd, chunk[0..length], offset)) return false;
        crc.update(chunk[0..length]);
        remaining -= length;
        offset += length;
    }
    return crc.final() == le32(header[88..92]);
}

pub const Blkid = struct {
    fstype: []const u8 = "",
    uuid: []const u8 = "",
    label: []const u8 = "",
    part_table_type: []const u8 = "",
    part_entry_uuid: []const u8 = "",
};

/// The filesystem tags `linux.blkid` reports, probing in pinned XSH's order.
pub fn blkid(a: std.mem.Allocator, path: [*:0]const u8) error{OutOfMemory}!union(enum) { info: Blkid, errno: posix.E } {
    const fd = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    const opened = std.c.errno(fd);
    if (opened != .SUCCESS) return .{ .errno = opened };
    defer _ = std.c.close(fd);
    var info = (swapTags(a, fd) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Os => return .{ .errno = last_errno },
    }) orelse try fsTags(a, fd) orelse Blkid{};
    var sector0: [512]u8 = undefined;
    if (readAt(fd, &sector0, 0) catch false) {
        var sector1: [512]u8 = undefined;
        if ((readAt(fd, &sector1, 512) catch false) and std.mem.startsWith(u8, &sector1, "EFI PART")) {
            const raw = sector1[56..72];
            var guid: [16]u8 = .{ raw[3], raw[2], raw[1], raw[0], raw[5], raw[4], raw[7], raw[6] } ++ raw[8..16].*;
            info.part_table_type = "gpt";
            info.part_entry_uuid = try formatUuid(a, &guid);
        } else {
            info.part_table_type = if (sector0[510] == 0x55 and sector0[511] == 0xaa) "dos" else "";
            info.part_entry_uuid = "";
        }
    }
    return .{ .info = info };
}

fn swapTags(a: std.mem.Allocator, fd: posix.fd_t) error{ Os, OutOfMemory }!?Blkid {
    const page = std.heap.pageSize();
    const size = switch (host_stat.descriptor(fd)) {
        .stat => |stat| stat.size,
        .errno => |code| {
            last_errno = code;
            return error.Os;
        },
    };
    if (size < page) return null;
    var magic: [10]u8 = undefined;
    _ = try readAt(fd, &magic, page - 10);
    if (!std.mem.eql(u8, &magic, "SWAPSPACE2")) return null;
    var uuid: [16]u8 = undefined;
    var label: [16]u8 = undefined;
    _ = try readAt(fd, &uuid, 1024 + 12);
    _ = try readAt(fd, &label, 1024 + 28);
    return .{ .fstype = "swap", .uuid = try formatUuid(a, &uuid), .label = try cString(a, &label) };
}

fn fsTags(a: std.mem.Allocator, fd: posix.fd_t) error{OutOfMemory}!?Blkid {
    var block: [2048]u8 = undefined;
    const superblock = block[0..0x200];
    if (readAt(fd, superblock, 1024) catch false) if (le16(superblock[0x38..]) == 0xef53) {
        const compat = le32(superblock[0x5c..]);
        const incompat = le32(superblock[0x60..]);
        const ro_compat = le32(superblock[0x64..]);
        return .{
            .fstype = if (ro_compat & (0x0008 | 0x0020) != 0 or incompat & (0x0040 | 0x0080) != 0) "ext4" else if (compat & 0x0004 != 0) "ext3" else "ext2",
            .uuid = try formatUuid(a, superblock[0x68..0x78]),
            .label = try cString(a, superblock[0x78..0x88]),
        };
    };
    if (readAt(fd, superblock, 0) catch false) if (std.mem.eql(u8, superblock[0..4], "XFSB")) return .{
        .fstype = "xfs",
        .uuid = try formatUuid(a, superblock[0x20..0x30]),
        .label = try cString(a, superblock[0x6c..0x78]),
    };
    const boot = block[0..512];
    if (readAt(fd, boot, 0) catch false) vfat: {
        if (std.mem.eql(u8, boot[3..7], "NTFS") or boot[510] != 0x55 or boot[511] != 0xaa) break :vfat;
        const serial_offset: usize, const label_offset: usize = if (std.mem.eql(u8, boot[82..90], "FAT32   ") or std.mem.eql(u8, boot[54..59], "MSDOS"))
            .{ 67, 71 }
        else if (std.mem.eql(u8, boot[54..62], "FAT16   ") or std.mem.eql(u8, boot[54..62], "FAT12   "))
            .{ 39, 43 }
        else
            break :vfat;
        const serial = le32(boot[serial_offset..]);
        return .{
            .fstype = "vfat",
            .uuid = try std.fmt.allocPrint(a, "{X:0>4}-{X:0>4}", .{ serial >> 16, serial & 0xffff }),
            .label = try paddedLabel(a, boot[label_offset .. label_offset + 11]),
        };
    }
    if (readAt(fd, superblock, 64 * 1024) catch false) if (std.mem.eql(u8, superblock[0x40..0x48], "_BHRfS_M")) return .{
        .fstype = "btrfs",
        .uuid = try formatUuid(a, superblock[0x20..0x30]),
    };
    if (readAt(fd, &block, 16 * 2048) catch false) if (block[0] == 1 and std.mem.eql(u8, block[1..6], "CD001") and block[6] == 1) return .{
        .fstype = "iso9660",
        .label = try paddedLabel(a, block[40..72]),
    };
    if (readAt(fd, block[0..4], 0) catch false) if (std.mem.eql(u8, block[0..4], "hsqs")) return .{ .fstype = "squashfs" };
    return null;
}

fn formatUuid(a: std.mem.Allocator, bytes: []const u8) error{OutOfMemory}![]const u8 {
    if (std.mem.allEqual(u8, bytes, 0)) return "";
    const b = bytes;
    return std.fmt.allocPrint(a, "{x:0>2}{x:0>2}{x:0>2}{x:0>2}-{x:0>2}{x:0>2}-{x:0>2}{x:0>2}-{x:0>2}{x:0>2}-{x:0>2}{x:0>2}{x:0>2}{x:0>2}{x:0>2}{x:0>2}", .{
        b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15],
    });
}

fn cString(a: std.mem.Allocator, bytes: []const u8) error{OutOfMemory}![]const u8 {
    const end = std.mem.indexOfScalar(u8, bytes, 0) orelse bytes.len;
    const text = try source.lossyUtf8(a, bytes[0..end]);
    return std.mem.trimEnd(u8, text, &std.ascii.whitespace);
}

fn paddedLabel(a: std.mem.Allocator, bytes: []const u8) error{OutOfMemory}![]const u8 {
    const text = try source.lossyUtf8(a, bytes);
    const trimmed = std.mem.trim(u8, text, std.ascii.whitespace ++ "\x00");
    return if (std.mem.eql(u8, trimmed, "NO NAME")) "" else trimmed;
}

/// Writes a version-1 swap header the way pinned XSH's `linux.mkswap` does.
pub fn mkswap(path: [*:0]const u8) ?Failure {
    const fd = std.c.open(path, .{ .ACCMODE = .RDWR, .CLOEXEC = true });
    const opened = std.c.errno(fd);
    if (opened != .SUCCESS) return .{ .errno = opened };
    defer _ = std.c.close(fd);
    const page: u64 = std.heap.pageSize();
    var size: u64 = 0;
    if (ioctl(fd, BLKGETSIZE64, @intFromPtr(&size)) != .SUCCESS or size == 0) size = switch (host_stat.descriptor(fd)) {
        .stat => |stat| stat.size,
        .errno => |code| return .{ .errno = code },
    };
    if (size < page * 10) return .{ .message = "swap area needs to be at least 10 pages" };
    var header: [129 * 4]u8 = @splat(0);
    std.mem.writeInt(u32, header[0..4], 1, .native);
    std.mem.writeInt(u32, header[4..8], @truncate(size / page - 1), .native);
    const random = std.c.open("/dev/urandom", .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    const random_opened = std.c.errno(random);
    if (random_opened != .SUCCESS) return .{ .errno = random_opened };
    defer _ = std.c.close(random);
    const filled = readAt(random, header[12..28], 0) catch return .{ .errno = last_errno };
    if (!filled) return .{ .message = "failed to fill whole buffer" };
    const zeros: [1024]u8 = @splat(0);
    for ([_]struct { []const u8, u64 }{ .{ &zeros, 0 }, .{ &header, 1024 }, .{ "SWAPSPACE2", page - 10 } }) |part| {
        const code = writeAt(fd, part[0], part[1]);
        if (code != .SUCCESS) return .{ .errno = code };
    }
    const synced = linux.errno(linux.fsync(fd));
    return if (synced != .SUCCESS) .{ .errno = synced } else null;
}
