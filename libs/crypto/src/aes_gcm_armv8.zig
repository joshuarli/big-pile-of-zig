//! AES-GCM composition for the aarch64 4x stitched kernels.
//!
//! AAD, partial blocks, the length block, and authentication stay here, outside
//! the assembly kernel, as in AWS-LC. The only payload loop is the checked-in
//! translation in aes_gcm_armv8.S.
const std = @import("std");
const builtin = @import("builtin");
const crypto = std.crypto;
const mem = std.mem;
const assert = std.debug.assert;

pub const compiled = builtin.cpu.arch == .aarch64 and builtin.os.tag == .linux;

const block_length = 16;
const HTable = [6][block_length]u8;
const Vec = @Vector(2, u64);

// AES_KEY's round keys and rounds field have the layout the AWS-LC kernel
// expects. Unused slots are zeroed because the AES-128 path loads later keys
// before its round-count branch, but never uses them as round keys.
const AesKey = extern struct {
    round_keys: [15][block_length]u8,
    rounds: u32,
};

comptime {
    assert(@sizeOf(AesKey) == 244);
    assert(@offsetOf(AesKey, "rounds") == 240);
    assert(@sizeOf(HTable) == 96);
}

extern fn baskingspot_aes128_set_encrypt_key_v8(secret: *const [16]u8, key: *AesKey) callconv(.c) void;
extern fn baskingspot_aes256_set_encrypt_key_v8(secret: *const [32]u8, key: *AesKey) callconv(.c) void;
extern fn baskingspot_gcm_init_v8(table: *HTable, h: *const [block_length]u8) callconv(.c) void;
extern fn baskingspot_gcm_gmult_v8(xi: *[block_length]u8, table: *const HTable) callconv(.c) void;
extern fn baskingspot_aes_gcm_enc_kernel(
    input: [*]const u8,
    len_bits: usize,
    output: [*]u8,
    xi: *[block_length]u8,
    counter: *[block_length]u8,
    key: *const AesKey,
    table: *const HTable,
) callconv(.c) usize;
extern fn baskingspot_aes_gcm_dec_kernel(
    input: [*]const u8,
    len_bits: usize,
    output: [*]u8,
    xi: *[block_length]u8,
    counter: *[block_length]u8,
    key: *const AesKey,
    table: *const HTable,
) callconv(.c) usize;

/// Linux reports both instructions used by the kernel. Other aarch64 targets
/// and targets without AES+PMULL retain the generic native implementation.
/// The auxv walk runs once; every later call reads an atomic.
var available_state = std.atomic.Value(u8).init(0);

pub fn available() bool {
    if (comptime !compiled) return false;
    switch (available_state.load(.acquire)) {
        1 => return false,
        2 => return true,
        else => {},
    }
    const hwcap = if (builtin.link_libc)
        std.c.getauxval(std.elf.AT.HWCAP)
    else blk: {
        const auxv = std.os.linux.elf_aux_maybe orelse break :blk 0;
        var i: usize = 0;
        while (auxv[i].a_type != std.elf.AT.NULL) : (i += 1) {
            if (auxv[i].a_type == std.elf.AT.HWCAP) break :blk auxv[i].a_un.a_val;
        }
        break :blk 0;
    };
    const required = std.os.linux.HWCAP.AES | std.os.linux.HWCAP.PMULL;
    const enabled = hwcap & required == required;
    available_state.store(if (enabled) 2 else 1, .release);
    return enabled;
}

fn expandKey(secret: anytype) AesKey {
    comptime assert(secret.len == 16 or secret.len == 32);
    var result: AesKey = .{ .round_keys = @splat(@splat(0)), .rounds = 0 };
    if (comptime secret.len == 16) {
        baskingspot_aes128_set_encrypt_key_v8(&secret, &result);
    } else {
        baskingspot_aes256_set_encrypt_key_v8(&secret, &result);
    }
    assert(result.rounds == if (comptime secret.len == 16) 10 else 14);
    return result;
}

fn encryptBlock(key: *const AesKey, input: *const [block_length]u8) [block_length]u8 {
    assert(key.rounds == 10 or key.rounds == 14);
    var state = mem.bytesToValue(Vec, input);
    for (0..14) |round| {
        if (round + 1 == key.rounds) break;
        const round_key = mem.bytesToValue(Vec, &key.round_keys[round]);
        state = asm (
            \\.arch_extension aes
            \\ mov %[out].16b, %[in].16b
            \\ aese %[out].16b, %[round_key].16b
            \\ aesmc %[out].16b, %[out].16b
            : [out] "=&x" (-> Vec),
            : [in] "x" (state),
              [round_key] "x" (round_key),
        );
    }
    const round_key = mem.bytesToValue(Vec, &key.round_keys[key.rounds - 1]);
    state = asm (
        \\.arch_extension aes
        \\ mov %[out].16b, %[in].16b
        \\ aese %[out].16b, %[round_key].16b
        : [out] "=&x" (-> Vec),
        : [in] "x" (state),
          [round_key] "x" (round_key),
    );
    state ^= mem.bytesToValue(Vec, &key.round_keys[key.rounds]);
    return mem.toBytes(state);
}

fn absorbBlock(state: *[block_length]u8, table: *const HTable, block: *const [block_length]u8) void {
    for (state, block) |*left, right| left.* ^= right;
    baskingspot_gcm_gmult_v8(state, table);
}

fn absorb(state: *[block_length]u8, table: *const HTable, bytes: []const u8) void {
    var offset: usize = 0;
    while (offset + block_length <= bytes.len) : (offset += block_length) {
        absorbBlock(state, table, bytes[offset..][0..block_length]);
    }
    if (offset == bytes.len) return;
    var final_block: [block_length]u8 = @splat(0);
    @memcpy(final_block[0 .. bytes.len - offset], bytes[offset..]);
    absorbBlock(state, table, &final_block);
}

const State = struct {
    key: AesKey,
    table: HTable align(16),
    xi: [block_length]u8,
    counter: [block_length]u8,
    tag_mask: [block_length]u8,
};

fn init(ad: []const u8, npub: [12]u8, secret: anytype) State {
    var result: State = undefined;
    result.key = expandKey(secret);
    result.xi = @splat(0);
    result.counter[0..12].* = npub;
    mem.writeInt(u32, result.counter[12..16], 1, .big);
    result.tag_mask = encryptBlock(&result.key, &result.counter);
    mem.writeInt(u32, result.counter[12..16], 2, .big);
    const h = encryptBlock(&result.key, &@splat(0));
    // CRYPTO_ghash_init passes two big-endian loads stored in native u64s.
    var h_swapped: [block_length]u8 = undefined;
    inline for (0..2) |half| {
        inline for (0..8) |i| h_swapped[half * 8 + i] = h[half * 8 + 7 - i];
    }
    baskingspot_gcm_init_v8(&result.table, &h_swapped);
    absorb(&result.xi, &result.table, ad);
    return result;
}

fn finalTag(state: *State, ad_len: usize, message_len: usize) [block_length]u8 {
    var length_block: [block_length]u8 = undefined;
    mem.writeInt(u64, length_block[0..8], @as(u64, ad_len) * 8, .big);
    mem.writeInt(u64, length_block[8..16], @as(u64, message_len) * 8, .big);
    absorbBlock(&state.xi, &state.table, &length_block);
    for (&state.xi, state.tag_mask) |*byte, mask| byte.* ^= mask;
    return state.xi;
}

fn crypt(
    comptime is_decrypt: bool,
    output: []u8,
    input: []const u8,
    ad: []const u8,
    npub: [12]u8,
    secret: anytype,
) [block_length]u8 {
    assert(output.len == input.len);
    assert(input.len <= block_length * ((1 << 32) - 2));
    var state = init(ad, npub, secret);
    defer crypto.secureZero(u8, mem.asBytes(&state));

    const full_len = input.len & ~@as(usize, block_length - 1);
    if (full_len != 0) {
        const processed = if (is_decrypt)
            baskingspot_aes_gcm_dec_kernel(
                input.ptr,
                full_len * 8,
                output.ptr,
                &state.xi,
                &state.counter,
                &state.key,
                &state.table,
            )
        else
            baskingspot_aes_gcm_enc_kernel(
                input.ptr,
                full_len * 8,
                output.ptr,
                &state.xi,
                &state.counter,
                &state.key,
                &state.table,
            );
        assert(processed == full_len);
    }

    if (full_len != input.len) {
        // The kernel leaves the next counter in the same form as AWS-LC's
        // fallback loop; an untouched counter already starts at two.
        const stream = encryptBlock(&state.key, &state.counter);
        var final_block: [block_length]u8 = @splat(0);
        for (input[full_len..], 0..) |byte, i| {
            const transformed = byte ^ stream[i];
            output[full_len + i] = transformed;
            final_block[i] = if (is_decrypt) byte else transformed;
        }
        absorbBlock(&state.xi, &state.table, &final_block);
    }
    return finalTag(&state, ad.len, input.len);
}

pub fn encrypt(
    ciphertext: []u8,
    tag: *[block_length]u8,
    plaintext: []const u8,
    ad: []const u8,
    npub: [12]u8,
    key: anytype,
) void {
    tag.* = crypt(false, ciphertext, plaintext, ad, npub, key);
}

pub fn decrypt(
    plaintext: []u8,
    ciphertext: []const u8,
    tag: [block_length]u8,
    ad: []const u8,
    npub: [12]u8,
    key: anytype,
) crypto.errors.AuthenticationError!void {
    var computed_tag = crypt(true, plaintext, ciphertext, ad, npub, key);
    defer crypto.secureZero(u8, &computed_tag);
    if (!crypto.timing_safe.eql([block_length]u8, computed_tag, tag)) {
        crypto.secureZero(u8, plaintext);
        return error.AuthenticationFailed;
    }
}

test "AES-128 key schedule and block encryption" {
    if (comptime !compiled) return error.SkipZigTest;
    if (!available()) return error.SkipZigTest;
    const secret = [16]u8{
        0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
        0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f,
    };
    const key = expandKey(secret);
    const expected_round_keys = [11][16]u8{
        .{ 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f },
        .{ 0xd6, 0xaa, 0x74, 0xfd, 0xd2, 0xaf, 0x72, 0xfa, 0xda, 0xa6, 0x78, 0xf1, 0xd6, 0xab, 0x76, 0xfe },
        .{ 0xb6, 0x92, 0xcf, 0x0b, 0x64, 0x3d, 0xbd, 0xf1, 0xbe, 0x9b, 0xc5, 0x00, 0x68, 0x30, 0xb3, 0xfe },
        .{ 0xb6, 0xff, 0x74, 0x4e, 0xd2, 0xc2, 0xc9, 0xbf, 0x6c, 0x59, 0x0c, 0xbf, 0x04, 0x69, 0xbf, 0x41 },
        .{ 0x47, 0xf7, 0xf7, 0xbc, 0x95, 0x35, 0x3e, 0x03, 0xf9, 0x6c, 0x32, 0xbc, 0xfd, 0x05, 0x8d, 0xfd },
        .{ 0x3c, 0xaa, 0xa3, 0xe8, 0xa9, 0x9f, 0x9d, 0xeb, 0x50, 0xf3, 0xaf, 0x57, 0xad, 0xf6, 0x22, 0xaa },
        .{ 0x5e, 0x39, 0x0f, 0x7d, 0xf7, 0xa6, 0x92, 0x96, 0xa7, 0x55, 0x3d, 0xc1, 0x0a, 0xa3, 0x1f, 0x6b },
        .{ 0x14, 0xf9, 0x70, 0x1a, 0xe3, 0x5f, 0xe2, 0x8c, 0x44, 0x0a, 0xdf, 0x4d, 0x4e, 0xa9, 0xc0, 0x26 },
        .{ 0x47, 0x43, 0x87, 0x35, 0xa4, 0x1c, 0x65, 0xb9, 0xe0, 0x16, 0xba, 0xf4, 0xae, 0xbf, 0x7a, 0xd2 },
        .{ 0x54, 0x99, 0x32, 0xd1, 0xf0, 0x85, 0x57, 0x68, 0x10, 0x93, 0xed, 0x9c, 0xbe, 0x2c, 0x97, 0x4e },
        .{ 0x13, 0x11, 0x1d, 0x7f, 0xe3, 0x94, 0x4a, 0x17, 0xf3, 0x07, 0xa7, 0x8b, 0x4d, 0x2b, 0x30, 0xc5 },
    };
    for (expected_round_keys, key.round_keys[0..11]) |expected_round, actual_round| {
        try std.testing.expectEqualSlices(u8, &expected_round, &actual_round);
    }
    try std.testing.expectEqual(@as(u32, 10), key.rounds);

    const plaintext = [16]u8{
        0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
        0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff,
    };
    const expected = [16]u8{
        0x69, 0xc4, 0xe0, 0xd8, 0x6a, 0x7b, 0x04, 0x30,
        0xd8, 0xcd, 0xb7, 0x80, 0x70, 0xb4, 0xc5, 0x5a,
    };
    try std.testing.expectEqualSlices(u8, &expected, &encryptBlock(&key, &plaintext));
}

test "AES-256 key schedule and block encryption" {
    if (comptime !compiled) return error.SkipZigTest;
    if (!available()) return error.SkipZigTest;
    const secret = [32]u8{
        0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
        0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f,
        0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17,
        0x18, 0x19, 0x1a, 0x1b, 0x1c, 0x1d, 0x1e, 0x1f,
    };
    const key = expandKey(secret);
    const expected_round_keys = [15][16]u8{
        .{ 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f },
        .{ 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x1b, 0x1c, 0x1d, 0x1e, 0x1f },
        .{ 0xa5, 0x73, 0xc2, 0x9f, 0xa1, 0x76, 0xc4, 0x98, 0xa9, 0x7f, 0xce, 0x93, 0xa5, 0x72, 0xc0, 0x9c },
        .{ 0x16, 0x51, 0xa8, 0xcd, 0x02, 0x44, 0xbe, 0xda, 0x1a, 0x5d, 0xa4, 0xc1, 0x06, 0x40, 0xba, 0xde },
        .{ 0xae, 0x87, 0xdf, 0xf0, 0x0f, 0xf1, 0x1b, 0x68, 0xa6, 0x8e, 0xd5, 0xfb, 0x03, 0xfc, 0x15, 0x67 },
        .{ 0x6d, 0xe1, 0xf1, 0x48, 0x6f, 0xa5, 0x4f, 0x92, 0x75, 0xf8, 0xeb, 0x53, 0x73, 0xb8, 0x51, 0x8d },
        .{ 0xc6, 0x56, 0x82, 0x7f, 0xc9, 0xa7, 0x99, 0x17, 0x6f, 0x29, 0x4c, 0xec, 0x6c, 0xd5, 0x59, 0x8b },
        .{ 0x3d, 0xe2, 0x3a, 0x75, 0x52, 0x47, 0x75, 0xe7, 0x27, 0xbf, 0x9e, 0xb4, 0x54, 0x07, 0xcf, 0x39 },
        .{ 0x0b, 0xdc, 0x90, 0x5f, 0xc2, 0x7b, 0x09, 0x48, 0xad, 0x52, 0x45, 0xa4, 0xc1, 0x87, 0x1c, 0x2f },
        .{ 0x45, 0xf5, 0xa6, 0x60, 0x17, 0xb2, 0xd3, 0x87, 0x30, 0x0d, 0x4d, 0x33, 0x64, 0x0a, 0x82, 0x0a },
        .{ 0x7c, 0xcf, 0xf7, 0x1c, 0xbe, 0xb4, 0xfe, 0x54, 0x13, 0xe6, 0xbb, 0xf0, 0xd2, 0x61, 0xa7, 0xdf },
        .{ 0xf0, 0x1a, 0xfa, 0xfe, 0xe7, 0xa8, 0x29, 0x79, 0xd7, 0xa5, 0x64, 0x4a, 0xb3, 0xaf, 0xe6, 0x40 },
        .{ 0x25, 0x41, 0xfe, 0x71, 0x9b, 0xf5, 0x00, 0x25, 0x88, 0x13, 0xbb, 0xd5, 0x5a, 0x72, 0x1c, 0x0a },
        .{ 0x4e, 0x5a, 0x66, 0x99, 0xa9, 0xf2, 0x4f, 0xe0, 0x7e, 0x57, 0x2b, 0xaa, 0xcd, 0xf8, 0xcd, 0xea },
        .{ 0x24, 0xfc, 0x79, 0xcc, 0xbf, 0x09, 0x79, 0xe9, 0x37, 0x1a, 0xc2, 0x3c, 0x6d, 0x68, 0xde, 0x36 },
    };
    for (expected_round_keys, key.round_keys) |expected_round, actual_round| {
        try std.testing.expectEqualSlices(u8, &expected_round, &actual_round);
    }
    try std.testing.expectEqual(@as(u32, 14), key.rounds);

    const plaintext = [16]u8{
        0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
        0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff,
    };
    const expected = [16]u8{
        0x8e, 0xa2, 0xb7, 0xca, 0x51, 0x67, 0x45, 0xbf,
        0xea, 0xfc, 0x49, 0x90, 0x4b, 0x49, 0x60, 0x89,
    };
    try std.testing.expectEqualSlices(u8, &expected, &encryptBlock(&key, &plaintext));
}
