//! Device and storage ioctls XSH calls: `ifreq` layout, block geometry,
//! signature scans and the fixed sg_io/NVMe command envelopes. Wire layouts
//! live here so a fixture can be decoded without opening a device.

const std = @import("std");
const builtin = @import("builtin");

pub const ifreq_size = 40;
pub const arpreq_size = 68;

pub const ioctl = struct {
    pub const blksszget: usize = 0x1268;
    pub const blkgetsize64: usize = 0x80081272;
    pub const blkrpart: usize = 0x125f;
    pub const sgio: usize = 0x2285;
    pub const nvme_admin: usize = 0xc0484e41;
    pub const nvme_io: usize = 0xc0484e42;
};

pub const Ifreq = struct {
    raw: [ifreq_size]u8 = @splat(0),

    pub fn init(interface_name: []const u8) !Ifreq {
        if (interface_name.len == 0 or interface_name.len >= 16) return error.InvalidInterfaceName;
        var result = Ifreq{};
        @memcpy(result.raw[0..interface_name.len], interface_name);
        return result;
    }

    pub fn name(self: *const Ifreq) []const u8 {
        const end = std.mem.findScalar(u8, self.raw[0..16], 0) orelse 16;
        return self.raw[0..end];
    }

    pub fn setInt(self: *Ifreq, value: i32) void {
        std.mem.writeInt(i32, self.raw[16..20], value, .little);
    }

    pub fn int(self: *const Ifreq) i32 {
        return std.mem.readInt(i32, self.raw[16..20], .little);
    }

    pub fn setUint(self: *Ifreq, value: u32) void {
        std.mem.writeInt(u32, self.raw[16..20], value, .little);
    }

    pub fn uint(self: *const Ifreq) u32 {
        return std.mem.readInt(u32, self.raw[16..20], .little);
    }
};

pub const Signature = enum {
    mbr,
    gpt,
    ext,
    xfs,
    btrfs,
    iso9660,
    vfat,
    swap,
    none,
};

pub fn signatureName(signature: Signature) []const u8 {
    return switch (signature) {
        .mbr => "dos",
        .gpt => "gpt",
        .ext => "ext",
        .xfs => "xfs",
        .btrfs => "btrfs",
        .iso9660 => "iso9660",
        .vfat => "vfat",
        .swap => "swap",
        .none => "",
    };
}

/// Examine the fixed offsets XSH's `blkid` reads. Callers pass a bounded
/// prefix of the device; there is no hidden read or seek.
pub fn detectSignature(bytes: []const u8) Signature {
    if (bytes.len >= 512 and bytes[510] == 0x55 and bytes[511] == 0xaa) {
        if (bytes.len >= 520 and std.mem.eql(u8, bytes[512..520], "EFI PART")) return .gpt;
        return .mbr;
    }
    if (bytes.len >= 0x404 and std.mem.eql(u8, bytes[0x400..0x404], "XFSB")) return .xfs;
    if (bytes.len >= 0x10044 and std.mem.eql(u8, bytes[0x10040..0x10044], "_BHRfS_M")) return .btrfs;
    if (bytes.len >= 0x8008 and std.mem.eql(u8, bytes[0x8001..0x8006], "CD001")) return .iso9660;
    if (bytes.len >= 0x3a and std.mem.readInt(u16, bytes[0x38..][0..2], .little) == 0xef53) return .ext;
    if (bytes.len >= 0x200 and bytes[0x1fe] == 0x55 and bytes[0x1ff] == 0xaa and
        (std.mem.eql(u8, bytes[0x36..0x3b], "FAT12") or std.mem.eql(u8, bytes[0x36..0x3b], "FAT16") or
            std.mem.eql(u8, bytes[0x52..0x57], "FAT32"))) return .vfat;
    if (bytes.len >= 0x1000 and
        (std.mem.eql(u8, bytes[0xff2..0xffc], "SWAP-SPACE") or
            std.mem.eql(u8, bytes[0xff4..0xffe], "SWAPSPACE2"))) return .swap;
    return .none;
}

pub const Sgio = struct {
    cdb: [16]u8 = @splat(0),
    cdb_len: u8 = 0,
    direction: u8 = 0,
    data: []const u8 = &.{},
    sense: []const u8 = &.{},
    status: u8 = 0,
    host_status: u16 = 0,
    driver_status: u16 = 0,
};

pub const NvmeAdmin = struct {
    opcode: u8,
    nsid: u32 = 0,
    cdw10: u32 = 0,
    cdw11: u32 = 0,
    direction: u8 = 0,
    data: []const u8 = &.{},
    result: u32 = 0,
    status: u16 = 0,
};

pub const Error = error{ UnsupportedPlatform, InvalidArgument, SystemCallFailed };

fn check(rc: usize) Error!void {
    if (std.posix.errno(rc) != .SUCCESS) return error.SystemCallFailed;
}

fn request(alloc: std.mem.Allocator, fd: std.posix.fd_t, number: usize, arg: *anyopaque) Error!void {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    _ = alloc;
    const rc = std.os.linux.syscall3(
        std.os.linux.SYS.ioctl,
        @as(u32, @bitCast(fd)),
        number,
        @intFromPtr(arg),
    );
    return check(rc);
}

pub fn blockSectorSize(alloc: std.mem.Allocator, fd: std.posix.fd_t) Error!u64 {
    var value: u32 = 0;
    try request(alloc, fd, ioctl.blksszget, &value);
    return value;
}

pub fn blockSize64(alloc: std.mem.Allocator, fd: std.posix.fd_t) Error!u64 {
    var value: u64 = 0;
    try request(alloc, fd, ioctl.blkgetsize64, &value);
    return value;
}

pub fn rereadPartitions(alloc: std.mem.Allocator, fd: std.posix.fd_t) Error!void {
    try request(alloc, fd, ioctl.blkrpart, @as(*anyopaque, @ptrFromInt(0)));
}

pub fn interfaceFlags(alloc: std.mem.Allocator, fd: std.posix.fd_t, name: []const u8) Error!i32 {
    var frame = try Ifreq.init(name);
    try request(alloc, fd, 0x8913, &frame);
    return frame.int();
}

pub fn interfaceMtu(alloc: std.mem.Allocator, fd: std.posix.fd_t, name: []const u8) Error!i32 {
    var frame = try Ifreq.init(name);
    try request(alloc, fd, 0x8921, &frame);
    return frame.int();
}

test "legacy signature heuristic bounds every short input" {
    var bytes: [0x10044]u8 = @splat(0);
    for (0..bytes.len + 1) |len| {
        try std.testing.expectEqual(Signature.none, detectSignature(bytes[0..len]));
    }
    bytes[510] = 0x55;
    bytes[511] = 0xaa;
    try std.testing.expectEqual(Signature.mbr, detectSignature(bytes[0..512]));
    @memcpy(bytes[512..520], "EFI PART");
    try std.testing.expectEqual(Signature.gpt, detectSignature(bytes[0..520]));
}
