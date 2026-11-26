//! The numeric checksums XSH's `hash.checksum` and `hash.crc32` expose.

const std = @import("std");
const testing = std.testing;

pub const Kind = enum {
    /// POSIX `cksum`, including the length bytes in the CRC.
    crc,
    /// CRC-32/ISO-HDLC, which XSH also calls crc32b.
    crc32,
    crc32b,
    /// CRC-32/ISCSI.
    crc32c,
    /// BSD `sum`, a 16-bit rotate-and-add checksum.
    bsd,
    /// System V `sum`, a 16-bit byte sum folded to sixteen bits.
    sysv,
};

fn posixCrcByte(state: u32, byte: u8) u32 {
    var next = state ^ (@as(u32, byte) << 24);
    for (0..8) |_| {
        const high = next >> 31;
        next = (next << 1) ^ (0x04c1_1db7 & (0 -% high));
    }
    return next;
}

pub fn crc(bytes: []const u8) u32 {
    var state: u32 = 0;
    for (bytes) |byte| state = posixCrcByte(state, byte);
    var count = bytes.len;
    while (count != 0) : (count >>= 8) state = posixCrcByte(state, @truncate(count));
    return ~state;
}

pub fn crc32(bytes: []const u8) u32 {
    return std.hash.Crc32.hash(bytes);
}

pub fn crc32c(bytes: []const u8) u32 {
    return std.hash.crc.@"CRC-32/ISCSI".hash(bytes);
}

pub fn bsd(bytes: []const u8) u16 {
    var state: u16 = 0;
    for (bytes) |byte| {
        state = ((state >> 1) | ((state & 1) << 15)) +% @as(u16, byte);
    }
    return state;
}

pub fn sysv(bytes: []const u8) u16 {
    var state: u32 = 0;
    for (bytes) |byte| state += byte;
    state = (state & 0xffff) + (state >> 16);
    state = (state & 0xffff) + (state >> 16);
    return @truncate(state);
}

pub fn compute(kind: Kind, bytes: []const u8) u64 {
    return switch (kind) {
        .crc => crc(bytes),
        .crc32, .crc32b => crc32(bytes),
        .crc32c => crc32c(bytes),
        .bsd => bsd(bytes),
        .sysv => sysv(bytes),
    };
}

test "published checksum vectors for abc" {
    const input = "abc";
    try testing.expectEqual(@as(u32, 1219131554), crc(input));
    try testing.expectEqual(@as(u32, 891568578), crc32(input));
    try testing.expectEqual(@as(u32, 891568578), crc32(input));
    try testing.expectEqual(@as(u32, 910901175), crc32c(input));
    try testing.expectEqual(@as(u16, 16556), bsd(input));
    try testing.expectEqual(@as(u16, 294), sysv(input));
}
