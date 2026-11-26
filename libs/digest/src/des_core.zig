//! The salted DES primitive traditional crypt(3) needs, which std.crypto
//! leaves out. Tables are 1-based from the most significant bit, as FIPS 46-3
//! prints them; `permute` converts to Zig's bit numbering.

const std = @import("std");
const testing = std.testing;

const initial_permutation = [64]u8{
    58, 50, 42, 34, 26, 18, 10, 2,
    60, 52, 44, 36, 28, 20, 12, 4,
    62, 54, 46, 38, 30, 22, 14, 6,
    64, 56, 48, 40, 32, 24, 16, 8,
    57, 49, 41, 33, 25, 17, 9,  1,
    59, 51, 43, 35, 27, 19, 11, 3,
    61, 53, 45, 37, 29, 21, 13, 5,
    63, 55, 47, 39, 31, 23, 15, 7,
};

const final_permutation = [64]u8{
    40, 8,  48, 16, 56, 24, 64, 32,
    39, 7,  47, 15, 55, 23, 63, 31,
    38, 6,  46, 14, 54, 22, 62, 30,
    37, 5,  45, 13, 53, 21, 61, 29,
    36, 4,  44, 12, 52, 20, 60, 28,
    35, 3,  43, 11, 51, 19, 59, 27,
    34, 2,  42, 10, 50, 18, 58, 26,
    33, 1,  41, 9,  49, 17, 57, 25,
};

const expansion = [48]u8{
    32, 1,  2,  3,  4,  5,
    4,  5,  6,  7,  8,  9,
    8,  9,  10, 11, 12, 13,
    12, 13, 14, 15, 16, 17,
    16, 17, 18, 19, 20, 21,
    20, 21, 22, 23, 24, 25,
    24, 25, 26, 27, 28, 29,
    28, 29, 30, 31, 32, 1,
};

const round_permutation = [32]u8{
    16, 7,  20, 21, 29, 12, 28, 17,
    1,  15, 23, 26, 5,  18, 31, 10,
    2,  8,  24, 14, 32, 27, 3,  9,
    19, 13, 30, 6,  22, 11, 4,  25,
};

const key_permutation_1 = [56]u8{
    57, 49, 41, 33, 25, 17, 9,
    1,  58, 50, 42, 34, 26, 18,
    10, 2,  59, 51, 43, 35, 27,
    19, 11, 3,  60, 52, 44, 36,
    63, 55, 47, 39, 31, 23, 15,
    7,  62, 54, 46, 38, 30, 22,
    14, 6,  61, 53, 45, 37, 29,
    21, 13, 5,  28, 20, 12, 4,
};

const key_permutation_2 = [48]u8{
    14, 17, 11, 24, 1,  5,
    3,  28, 15, 6,  21, 10,
    23, 19, 12, 4,  26, 8,
    16, 7,  27, 20, 13, 2,
    41, 52, 31, 37, 47, 55,
    30, 40, 51, 45, 33, 48,
    44, 49, 39, 56, 34, 53,
    46, 42, 50, 36, 29, 32,
};

const key_rotations = [16]u3{ 1, 1, 2, 2, 2, 2, 2, 2, 1, 2, 2, 2, 2, 2, 2, 1 };

const published_sboxes = [8][64]u8{
    .{
        14, 4,  13, 1, 2,  15, 11, 8,  3,  10, 6,  12, 5,  9,  0, 7,
        0,  15, 7,  4, 14, 2,  13, 1,  10, 6,  12, 11, 9,  5,  3, 8,
        4,  1,  14, 8, 13, 6,  2,  11, 15, 12, 9,  7,  3,  10, 5, 0,
        15, 12, 8,  2, 4,  9,  1,  7,  5,  11, 3,  14, 10, 0,  6, 13,
    },
    .{
        15, 1,  8,  14, 6,  11, 3,  4,  9,  7, 2,  13, 12, 0, 5,  10,
        3,  13, 4,  7,  15, 2,  8,  14, 12, 0, 1,  10, 6,  9, 11, 5,
        0,  14, 7,  11, 10, 4,  13, 1,  5,  8, 12, 6,  9,  3, 2,  15,
        13, 8,  10, 1,  3,  15, 4,  2,  11, 6, 7,  12, 0,  5, 14, 9,
    },
    .{
        10, 0,  9,  14, 6, 3,  15, 5,  1,  13, 12, 7,  11, 4,  2, 8,
        13, 7,  0,  9,  3, 4,  6,  10, 2,  8,  5,  14, 12, 11, 15, 1,
        13, 6,  4,  9,  8, 15, 3,  0,  11, 1,  2,  12, 5,  10, 14, 7,
        1,  10, 13, 0,  6, 9,  8,  7,  4,  15, 14, 3,  11, 5,  2, 12,
    },
    .{
        7,  13, 14, 3,  0, 6,  9,  10, 1,  2, 8,  5,  11, 12, 4,  15,
        13, 8,  11, 5,  6, 15, 0,  3,  4,  7, 2,  12, 1,  10, 14, 9,
        10, 6,  9,  0,  12, 11, 7,  13, 15, 1, 3,  14, 5,  2, 8,  4,
        3,  15, 0,  6,  10, 1,  13, 8,  9,  4, 5,  11, 12, 7,  2, 14,
    },
    .{
        2,  12, 4,  1,  7,  10, 11, 6,  8,  5,  3,  15, 13, 0, 14, 9,
        14, 11, 2,  12, 4,  7,  13, 1,  5,  0, 15, 10, 3,  9, 8,  6,
        4,  2,  1,  11, 10, 13, 7,  8,  15, 9, 12, 5,  6,  3, 0,  14,
        11, 8,  12, 7,  1,  14, 2,  13, 6,  15, 0,  9, 10, 4,  5, 3,
    },
    .{
        12, 1,  10, 15, 9, 2,  6,  8,  0,  13, 3,  4,  14, 7, 5,  11,
        10, 15, 4,  2,  7, 12, 9,  5,  6,  1, 13, 14, 0,  11, 3,  8,
        9,  14, 15, 5,  2, 8,  12, 3,  7,  0, 4,  10, 1,  13, 11, 6,
        4,  3,  2,  12, 9, 5,  15, 10, 11, 14, 1,  7, 6,  0, 8,  13,
    },
    .{
        4,  11, 2,  14, 15, 0, 8,  13, 3,  12, 9,  7,  5,  10, 6, 1,
        13, 0,  11, 7,  4,  9,  1,  10, 14, 3, 5,  12, 2,  15, 8, 6,
        1,  4,  11, 13, 12, 3, 7,  14, 10, 15, 6, 8,  0,  5, 9,  2,
        6,  11, 13, 8,  1,  4, 10, 7,  9,  5, 0,  15, 14, 2, 3,  12,
    },
    .{
        13, 2,  8,  4,  6,  15, 11, 1,  10, 9,  3,  14, 5,  0, 12, 7,
        1,  15, 13, 8,  10, 3,  7,  4,  12, 5, 6,  11, 0,  14, 9,  2,
        7,  11, 4,  1,  9,  12, 14, 2,  0,  6, 10, 13, 15, 3,  5, 8,
        2,  1,  14, 7,  4,  10, 8,  13, 15, 12, 9,  0, 3,  5, 6,  11,
    },
};

const reindexed_sboxes = blk: {
    var boxes: [8][64]u8 = undefined;
    for (published_sboxes, 0..) |published, box| {
        for (0..64) |six| {
            const row = ((six >> 5) & 1) * 2 + (six & 1);
            boxes[box][six] = published[row * 16 + ((six >> 1) & 0xf)];
        }
    }
    break :blk boxes;
};

const packed_sboxes = blk: {
    var boxes: [8][4]u64 = @splat(@splat(0));
    for (reindexed_sboxes, 0..) |box, b| {
        for (box, 0..) |entry, six| {
            boxes[b][six / 16] |= @as(u64, entry) << @intCast((six % 16) * 4);
        }
    }
    break :blk boxes;
};

fn permute(comptime in_bits: usize, table: []const u8, value: u64) u64 {
    var out: u64 = 0;
    for (table) |from| out = (out << 1) | ((value >> @intCast(in_bits - from)) & 1);
    return out;
}

fn schedule(key: [8]u8) [16]u48 {
    const key64 = std.mem.readInt(u64, &key, .big);
    const permuted = permute(64, &key_permutation_1, key64);
    var c: u28 = @truncate(permuted >> 28);
    var d: u28 = @truncate(permuted);
    var keys: [16]u48 = undefined;
    for (&keys, key_rotations) |*round_key, rotation| {
        c = std.math.rotl(u28, c, rotation);
        d = std.math.rotl(u28, d, rotation);
        round_key.* = @truncate(permute(56, &key_permutation_2, (@as(u64, c) << 28) | @as(u64, d)));
    }
    return keys;
}

inline fn sbox(comptime box: usize, six: u6) u4 {
    const row: u2 = @intCast(six >> 4);
    var word: u64 = 0;
    inline for (packed_sboxes[box], 0..) |candidate, w| {
        word |= candidate & (0 -% @as(u64, @intFromBool(row == w)));
    }
    return @truncate(word >> @as(u6, @truncate(@as(u8, six) * 4)));
}

fn feistel(right: u32, round_key: u48, salt: u24) u32 {
    var expanded = permute(32, &expansion, right);
    const swap = ((expanded >> 24) ^ expanded) & @as(u64, @bitReverse(salt));
    expanded ^= swap | (swap << 24);
    expanded ^= @as(u64, round_key);
    var substituted: u32 = 0;
    inline for (0..8) |box| {
        const six: u6 = @truncate(expanded >> @intCast(42 - box * 6));
        substituted = (substituted << 4) | sbox(box, six);
    }
    return @truncate(permute(32, &round_permutation, substituted));
}

fn cryptSalted(keys: *const [16]u48, block: u64, salt: u24) u64 {
    const permuted = permute(64, &initial_permutation, block);
    var left: u32 = @truncate(permuted >> 32);
    var right: u32 = @truncate(permuted);
    for (keys) |round_key| {
        const next = left ^ feistel(right, round_key, salt);
        left = right;
        right = next;
    }
    return permute(64, &final_permutation, (@as(u64, right) << 32) | @as(u64, left));
}

/// Encrypt `block` `count` times with a DES key schedule whose expansion E
/// is perturbed by `salt`: bit `k` of the salt exchanges outputs `k` and
/// `k + 24` of E, counting from the most significant bit. A zero count and a
/// zero salt give ordinary single DES.
pub fn crypt3(key: [8]u8, salt: u24, count: u32, block: u64) u64 {
    const keys = schedule(key);
    var out = block;
    var i: u32 = 0;
    while (i < count) : (i += 1) out = cryptSalted(&keys, out, salt);
    return out;
}

test "single DES FIPS vector and a zero count" {
    const key = [_]u8{ 0x13, 0x34, 0x57, 0x79, 0x9b, 0xbc, 0xdf, 0xf1 };
    try testing.expectEqual(@as(u64, 0x85e813540f0ab405), crypt3(key, 0, 1, 0x0123456789abcdef));
    try testing.expectEqual(@as(u64, 0x0123456789abcdef), crypt3(key, 0, 0, 0x0123456789abcdef));
}

test "salted crypt vectors" {
    const key = [_]u8{ 0x13, 0x34, 0x57, 0x79, 0x9b, 0xbc, 0xdf, 0xf1 };
    const cases = [_]struct { salt: u24, count: u32, out: u64 }{
        .{ .salt = 0x000001, .count = 1, .out = 0x5df14ffcf84d3dc9 },
        .{ .salt = 0x000001, .count = 25, .out = 0x0336689f391fda45 },
        .{ .salt = 0x000800, .count = 25, .out = 0xd03cfb2b55e3981b },
        .{ .salt = 0x000abc, .count = 25, .out = 0x06d7cd5c01e46ff4 },
        .{ .salt = 0x000fff, .count = 25, .out = 0x295dae342dc20dd2 },
        .{ .salt = 0xffffff, .count = 25, .out = 0xc2188f3ea90d74ec },
    };
    for (cases) |case| {
        try testing.expectEqual(case.out, crypt3(key, case.salt, case.count, 0x0123456789abcdef));
    }
}
