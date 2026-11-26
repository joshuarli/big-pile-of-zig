//! The newc header's fixed layout and strictly parsed eight-digit fields.
const std = @import("std");
const Entry = @import("entry.zig");

pub const magic_newc = "070701";
pub const magic_crc = "070702";
pub const header_len = 110;
pub const field_count = 13;
pub const trailer = "TRAILER!!!";

/// Field indexes within the header, after the six magic bytes.
pub const Field = enum(usize) {
    inode = 0,
    mode = 1,
    uid = 2,
    gid = 3,
    nlink = 4,
    mtime = 5,
    size = 6,
    devmajor = 7,
    devminor = 8,
    rdevmajor = 9,
    rdevminor = 10,
    namesize = 11,
    check = 12,
};

pub const Header = *const [header_len]u8;

/// An eight-digit hexadecimal field, upper or lower case. Nothing else is
/// accepted, in particular no sign, spaces or truncated digits.
pub fn field(header: Header, index: Field) !u32 {
    const text = header[6 + @intFromEnum(index) * 8 ..][0..8];
    var value: u32 = 0;
    for (text) |byte| {
        const digit: u32 = switch (byte) {
            '0'...'9' => byte - '0',
            'a'...'f' => byte - 'a' + 10,
            'A'...'F' => byte - 'A' + 10,
            else => return error.InvalidField,
        };
        value = value * 16 + digit;
    }
    return value;
}

pub fn magic(header: Header) ?Entry.Format {
    if (std.mem.eql(u8, header[0..6], magic_newc)) return .newc;
    if (std.mem.eql(u8, header[0..6], magic_crc)) return .crc_newc;
    return null;
}

pub fn isCrc(format: Entry.Format) bool {
    return format == .crc_newc;
}

pub fn kindOf(mode: u32) Entry.Kind {
    return switch (mode & 0o170000) {
        0o040000 => .directory,
        0o100000 => .file,
        0o120000 => .symlink,
        0o010000 => .fifo,
        0o020000 => .character_device,
        0o060000 => .block_device,
        else => .other,
    };
}

pub fn byteSum(bytes: []const u8) u32 {
    var sum: u32 = 0;
    for (bytes) |byte| sum +%= byte;
    return sum;
}

pub fn pad4(len: u64) u64 {
    return (4 - len % 4) % 4;
}

test "header fields are eight strict hex digits" {
    var block: [header_len]u8 = @splat('0');
    @memcpy(block[0..6], magic_newc);
    @memcpy(block[6 + 6 * 8 ..][0..8], "0000000B");
    @memcpy(block[6 + 12 * 8 ..][0..8], "0000fFfF");
    try std.testing.expectEqual(@as(u32, 11), try field(&block, .size));
    try std.testing.expectEqual(@as(u32, 0xffff), try field(&block, .check));
    block[6] = ' ';
    try std.testing.expectError(error.InvalidField, field(&block, .inode));
}

test "kinds follow the mode's type bits" {
    try std.testing.expectEqual(Entry.Kind.directory, kindOf(0o040755));
    try std.testing.expectEqual(Entry.Kind.file, kindOf(0o100644));
    try std.testing.expectEqual(Entry.Kind.symlink, kindOf(0o120777));
    try std.testing.expectEqual(Entry.Kind.fifo, kindOf(0o010644));
    try std.testing.expectEqual(Entry.Kind.character_device, kindOf(0o020644));
    try std.testing.expectEqual(Entry.Kind.block_device, kindOf(0o060644));
    try std.testing.expectEqual(Entry.Kind.other, kindOf(0o140755));
    try std.testing.expectEqual(@as(u32, 3), byteSum("\x01\x02\x00"));
    try std.testing.expectEqual(@as(u64, 3), pad4(9));
}
