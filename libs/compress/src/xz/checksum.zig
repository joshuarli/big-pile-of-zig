//! xz's CRC-64 and CRC-32 checks, as liblzma computes them.

const std = @import("std");

pub const Crc64Xz = @import("crc64xz.zig").Crc64Xz;

/// A running CRC-32 (IEEE 802.3, reflected) over the ISO-HDLC catalogue
/// entry in std. `value` is the value zlib's crc32 returns, so a continued
/// update starts the catalogue state at its complement.
pub const Crc32 = struct {
    value: u32 = 0,

    pub const init: Crc32 = .{};

    pub fn update(c: *Crc32, bytes: []const u8) void {
        var state: std.hash.crc.@"CRC-32/ISO-HDLC" = .{ .crc = ~c.value };
        state.update(bytes);
        c.value = state.final();
    }

    pub fn final(c: Crc32) u32 {
        return c.value;
    }

    pub fn hash(bytes: []const u8) u32 {
        return std.hash.Crc32.hash(bytes);
    }
};
