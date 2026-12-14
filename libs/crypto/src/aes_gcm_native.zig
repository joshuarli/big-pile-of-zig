//! AES-GCM over Zig's std primitives, with the software-AES batch padded.
//!
//! std.crypto's protected software AES reads a full bitsliced batch even when
//! its AEAD caller requests one block (aes/soft.zig bitslicedOperation). The
//! unused input blocks are undefined. Encrypting a zero-filled full batch here
//! preserves the requested block's output without reading undefined memory.
//! The GCM composition follows std.crypto's aes_gcm.zig.
const std = @import("std");
const crypto = std.crypto;
const mem = std.mem;
const assert = std.debug.assert;
const armv8 = @import("aes_gcm_armv8.zig");

const Aes128GcmReference = AesGcm(PaddedAes(crypto.core.aes.Aes128));
const Aes256GcmReference = AesGcm(PaddedAes(crypto.core.aes.Aes256));

/// AES-GCM uses the stitched aarch64 kernel only when Linux advertises both
/// AES and PMULL. Every other target retains the original std composition.
pub const Aes128Gcm = struct {
    pub const tag_length = 16;
    pub const nonce_length = 12;
    pub const key_length = 16;

    pub fn encrypt(
        ciphertext: []u8,
        tag: *[tag_length]u8,
        plaintext: []const u8,
        ad: []const u8,
        npub: [nonce_length]u8,
        key: [key_length]u8,
    ) void {
        if (comptime armv8.compiled) {
            if (armv8.available()) return armv8.encrypt(ciphertext, tag, plaintext, ad, npub, key);
        }
        Aes128GcmReference.encrypt(ciphertext, tag, plaintext, ad, npub, key);
    }

    pub fn decrypt(
        plaintext: []u8,
        ciphertext: []const u8,
        tag: [tag_length]u8,
        ad: []const u8,
        npub: [nonce_length]u8,
        key: [key_length]u8,
    ) crypto.errors.AuthenticationError!void {
        if (comptime armv8.compiled) {
            if (armv8.available()) return armv8.decrypt(plaintext, ciphertext, tag, ad, npub, key);
        }
        return Aes128GcmReference.decrypt(plaintext, ciphertext, tag, ad, npub, key);
    }
};

pub const Aes256Gcm = struct {
    pub const tag_length = 16;
    pub const nonce_length = 12;
    pub const key_length = 32;

    pub fn encrypt(
        ciphertext: []u8,
        tag: *[tag_length]u8,
        plaintext: []const u8,
        ad: []const u8,
        npub: [nonce_length]u8,
        key: [key_length]u8,
    ) void {
        if (comptime armv8.compiled) {
            if (armv8.available()) return armv8.encrypt(ciphertext, tag, plaintext, ad, npub, key);
        }
        Aes256GcmReference.encrypt(ciphertext, tag, plaintext, ad, npub, key);
    }

    pub fn decrypt(
        plaintext: []u8,
        ciphertext: []const u8,
        tag: [tag_length]u8,
        ad: []const u8,
        npub: [nonce_length]u8,
        key: [key_length]u8,
    ) crypto.errors.AuthenticationError!void {
        if (comptime armv8.compiled) {
            if (armv8.available()) return armv8.decrypt(plaintext, ciphertext, tag, ad, npub, key);
        }
        return Aes256GcmReference.decrypt(plaintext, ciphertext, tag, ad, npub, key);
    }
};

fn PaddedAes(comptime Aes: type) type {
    const Base = crypto.core.aes;

    return struct {
        const Self = @This();

        pub const key_bits = Aes.key_bits;
        pub const block = Aes.block;
        pub const block_length = Aes.block.block_length;

        inner: Base.AesEncryptCtx(Aes),

        fn initEnc(key: [key_bits / 8]u8) Self {
            return .{ .inner = Aes.initEnc(key) };
        }

        pub fn encrypt(
            self: Self,
            out: *[block_length]u8,
            input: *const [block_length]u8,
        ) void {
            if (Base.has_hardware_support) return self.inner.encrypt(out, input);

            const count = block.parallel.optimal_parallel_blocks;
            var source: [count * block_length]u8 = @splat(0);
            source[0..block_length].* = input.*;
            var encrypted: [count * block_length]u8 = undefined;
            self.inner.encryptWide(count, &encrypted, &source);
            out.* = encrypted[0..block_length].*;
        }

        pub fn encryptWide(
            self: Self,
            comptime count: usize,
            out: *[count * block_length]u8,
            input: *const [count * block_length]u8,
        ) void {
            self.inner.encryptWide(count, out, input);
        }

        pub fn xorWide(
            self: Self,
            comptime count: usize,
            out: *[count * block_length]u8,
            input: *const [count * block_length]u8,
            counters: [count * block_length]u8,
        ) void {
            self.inner.xorWide(count, out, input, counters);
        }
    };
}

fn AesGcm(comptime Aes: anytype) type {
    assert(Aes.block.block_length == 16);

    return struct {
        pub const tag_length = 16;
        pub const nonce_length = 12;
        pub const key_length = Aes.key_bits / 8;

        const AuthenticationError = crypto.errors.AuthenticationError;

        pub fn encrypt(
            ciphertext: []u8,
            tag: *[tag_length]u8,
            plaintext: []const u8,
            ad: []const u8,
            npub: [nonce_length]u8,
            key: [key_length]u8,
        ) void {
            assert(ciphertext.len == plaintext.len);
            assert(plaintext.len <= 16 * ((1 << 32) - 2));

            const aes = Aes.initEnc(key);
            var h: [16]u8 = undefined;
            aes.encrypt(&h, &@splat(0));

            var t: [16]u8 = undefined;
            var j: [16]u8 = undefined;
            j[0..nonce_length].* = npub;
            mem.writeInt(u32, j[nonce_length..][0..4], 1, .big);
            aes.encrypt(&t, &j);

            const block_count = @divCeil(ad.len, Ghash.block_length) +
                @divCeil(ciphertext.len, Ghash.block_length) + 1;
            var mac = Ghash.initForBlockCount(&h, block_count);
            mac.update(ad);
            mac.pad();

            mem.writeInt(u32, j[nonce_length..][0..4], 2, .big);
            modes.ctr(@TypeOf(aes), aes, ciphertext, plaintext, j, .big);
            mac.update(ciphertext);
            mac.pad();

            var final_block = h;
            mem.writeInt(u64, final_block[0..8], @as(u64, ad.len) * 8, .big);
            mem.writeInt(u64, final_block[8..16], @as(u64, plaintext.len) * 8, .big);
            mac.update(&final_block);
            mac.final(tag);
            for (t, 0..) |x, i| tag[i] ^= x;
        }

        pub fn decrypt(
            plaintext: []u8,
            ciphertext: []const u8,
            tag: [tag_length]u8,
            ad: []const u8,
            npub: [nonce_length]u8,
            key: [key_length]u8,
        ) AuthenticationError!void {
            assert(plaintext.len == ciphertext.len);

            const aes = Aes.initEnc(key);
            var h: [16]u8 = undefined;
            aes.encrypt(&h, &@splat(0));

            var t: [16]u8 = undefined;
            var j: [16]u8 = undefined;
            j[0..nonce_length].* = npub;
            mem.writeInt(u32, j[nonce_length..][0..4], 1, .big);
            aes.encrypt(&t, &j);

            const block_count = @divCeil(ad.len, Ghash.block_length) +
                @divCeil(ciphertext.len, Ghash.block_length) + 1;
            var mac = Ghash.initForBlockCount(&h, block_count);
            mac.update(ad);
            mac.pad();
            mac.update(ciphertext);
            mac.pad();

            var final_block = h;
            mem.writeInt(u64, final_block[0..8], @as(u64, ad.len) * 8, .big);
            mem.writeInt(u64, final_block[8..16], @as(u64, ciphertext.len) * 8, .big);
            mac.update(&final_block);
            var computed_tag: [Ghash.mac_length]u8 = undefined;
            mac.final(&computed_tag);
            for (t, 0..) |x, i| computed_tag[i] ^= x;

            const valid = crypto.timing_safe.eql([tag_length]u8, computed_tag, tag);
            if (!valid) {
                crypto.secureZero(u8, &computed_tag);
                crypto.secureZero(u8, plaintext);
                return error.AuthenticationFailed;
            }

            mem.writeInt(u32, j[nonce_length..][0..4], 2, .big);
            modes.ctr(@TypeOf(aes), aes, plaintext, ciphertext, j, .big);
        }
    };
}

const Ghash = crypto.onetimeauth.Ghash;
const modes = crypto.core.modes;

fn expectStitchedDifferential(comptime Gcm: type, comptime Reference: type, key: [Gcm.key_length]u8) !void {
    const lengths = [_]usize{ 16, 32, 48, 64, 80, 128, 144, 256, 1, 15, 17, 63, 65, 143, 145 };
    const nonce: [12]u8 = .{
        0xa0, 0xa1, 0xa2, 0xa3, 0xa4, 0xa5,
        0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xab,
    };
    var plaintext: [256]u8 = undefined;
    var aad: [37]u8 = undefined;
    for (&plaintext, 0..) |*byte, i| byte.* = @truncate(i *% 37 +% 11);
    for (&aad, 0..) |*byte, i| byte.* = @truncate(i *% 19 +% 7);

    inline for (lengths) |len| {
        const ad = aad[0 .. len % aad.len];
        var expected_ciphertext: [256]u8 = undefined;
        var expected_tag: [16]u8 = undefined;
        Reference.encrypt(
            expected_ciphertext[0..len],
            &expected_tag,
            plaintext[0..len],
            ad,
            nonce,
            key,
        );

        var ciphertext: [256]u8 = undefined;
        var tag: [16]u8 = undefined;
        Gcm.encrypt(ciphertext[0..len], &tag, plaintext[0..len], ad, nonce, key);
        try std.testing.expectEqualSlices(u8, expected_ciphertext[0..len], ciphertext[0..len]);
        try std.testing.expectEqualSlices(u8, &expected_tag, &tag);

        var expected_open: [256]u8 = undefined;
        try Reference.decrypt(
            expected_open[0..len],
            ciphertext[0..len],
            tag,
            ad,
            nonce,
            key,
        );
        var opened: [256]u8 = undefined;
        try Gcm.decrypt(opened[0..len], ciphertext[0..len], tag, ad, nonce, key);
        try std.testing.expectEqualSlices(u8, expected_open[0..len], opened[0..len]);
        try std.testing.expectEqualSlices(u8, plaintext[0..len], opened[0..len]);

        var in_place = plaintext;
        var in_place_tag: [16]u8 = undefined;
        Gcm.encrypt(
            in_place[0..len],
            &in_place_tag,
            in_place[0..len],
            ad,
            nonce,
            key,
        );
        try std.testing.expectEqualSlices(u8, ciphertext[0..len], in_place[0..len]);
        try std.testing.expectEqualSlices(u8, &tag, &in_place_tag);
        try Gcm.decrypt(in_place[0..len], in_place[0..len], in_place_tag, ad, nonce, key);
        try std.testing.expectEqualSlices(u8, plaintext[0..len], in_place[0..len]);

        var bad_tag = tag;
        bad_tag[len % 16] ^= 0x80;
        @memset(opened[0..len], 0xaa);
        try std.testing.expectError(
            error.AuthenticationFailed,
            Gcm.decrypt(opened[0..len], ciphertext[0..len], bad_tag, ad, nonce, key),
        );
        for (opened[0..len]) |byte| try std.testing.expectEqual(@as(u8, 0), byte);
    }
}

test "AES-128-GCM stitched kernel differential and in-place contract" {
    if (comptime !armv8.compiled) return error.SkipZigTest;
    if (!armv8.available()) return error.SkipZigTest;
    const key = [16]u8{
        0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
        0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f,
    };
    try expectStitchedDifferential(Aes128Gcm, Aes128GcmReference, key);
}

test "AES-256-GCM stitched kernel differential and in-place contract" {
    if (comptime !armv8.compiled) return error.SkipZigTest;
    if (!armv8.available()) return error.SkipZigTest;
    const key = [32]u8{
        0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
        0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f,
        0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17,
        0x18, 0x19, 0x1a, 0x1b, 0x1c, 0x1d, 0x1e, 0x1f,
    };
    try expectStitchedDifferential(Aes256Gcm, Aes256GcmReference, key);
}
