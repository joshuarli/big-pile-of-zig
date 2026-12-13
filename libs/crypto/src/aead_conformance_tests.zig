//! Independent AEAD vectors.
//!
//! AES-GCM cases come from the NIST CAVP `gcmtestvectors.zip` files
//! `gcmEncryptExtIV128.rsp` and `gcmEncryptExtIV256.rsp`, filtered to
//! IVlen = 96 and Taglen = 128, with Count 0 and 1 kept from every section.
//! The ChaCha20-Poly1305 case is RFC 8439 §2.8.2. Provenance and the exact
//! selection rule are in the archive comment in `fixtures/aead.txtar`.

const std = @import("std");
const testing = std.testing;
const assert = std.debug.assert;
const crypto = @import("root.zig");
const acvp = @import("acvp.zig");
const fixtures = @import("fixtures");

const max_plaintext = 408;
const max_aad = 720;
const max_key = 32;
const max_iv = 12;
const max_tag = 16;

const Header = struct {
    key_len: usize = 0,
    iv_len: usize = 0,
    pt_len: usize = 0,
    aad_len: usize = 0,
    tag_len: usize = 0,
};

const Block = struct {
    key: [max_key]u8 = undefined,
    key_len: usize = 0,
    iv: [max_iv]u8 = undefined,
    iv_len: usize = 0,
    pt: [max_plaintext]u8 = undefined,
    pt_len: usize = 0,
    aad: [max_aad]u8 = undefined,
    aad_len: usize = 0,
    ct: [max_plaintext]u8 = undefined,
    ct_len: usize = 0,
    tag: [max_tag]u8 = undefined,
    tag_len: usize = 0,
    has_pt: bool = false,
    has_aad: bool = false,
    has_ct: bool = false,
};

fn parseHeader(line: []const u8, header: *Header, seen: *u5) !void {
    const inner = std.mem.trim(u8, line, "[] \r");
    const equals = std.mem.findScalar(u8, inner, '=') orelse return error.InvalidHeader;
    const name = std.mem.trim(u8, inner[0..equals], " ");
    const value = std.mem.trim(u8, inner[equals + 1 ..], " ");
    const number = try std.fmt.parseInt(usize, value, 10);

    // Every length in the CAVP headers is bits. Store bytes so the checks
    // read against the facade types.
    if (std.mem.eql(u8, name, "Keylen")) {
        if (number % 8 != 0) return error.InvalidHeader;
        header.key_len = number / 8;
        seen.* |= 1 << 0;
    } else if (std.mem.eql(u8, name, "IVlen")) {
        if (number % 8 != 0) return error.InvalidHeader;
        header.iv_len = number / 8;
        seen.* |= 1 << 1;
    } else if (std.mem.eql(u8, name, "PTlen")) {
        if (number % 8 != 0) return error.InvalidHeader;
        header.pt_len = number / 8;
        seen.* |= 1 << 2;
    } else if (std.mem.eql(u8, name, "AADlen")) {
        if (number % 8 != 0) return error.InvalidHeader;
        header.aad_len = number / 8;
        seen.* |= 1 << 3;
    } else if (std.mem.eql(u8, name, "Taglen")) {
        if (number % 8 != 0) return error.InvalidHeader;
        header.tag_len = number / 8;
        seen.* |= 1 << 4;
    } else {
        return error.InvalidHeader;
    }
}

fn runBlock(header: Header, block: Block, suite: crypto.AeadAlgorithm) !void {
    try testing.expectEqual(suite.keyLen(), header.key_len);
    try testing.expectEqual(max_iv, header.iv_len);
    try testing.expectEqual(max_tag, header.tag_len);
    try testing.expectEqual(header.key_len, block.key_len);
    try testing.expectEqual(header.iv_len, block.iv_len);
    try testing.expectEqual(header.pt_len, block.pt_len);
    try testing.expectEqual(header.pt_len, block.ct_len);
    try testing.expectEqual(header.aad_len, block.aad_len);
    try testing.expectEqual(header.tag_len, block.tag_len);
    try testing.expect(block.has_pt);
    try testing.expect(block.has_aad);
    try testing.expect(block.has_ct);

    var ctx = try crypto.aead.init(suite, block.key[0..block.key_len]);
    defer crypto.aead.deinit(&ctx);

    var sealed: [max_plaintext]u8 = undefined;
    var tag: [max_tag]u8 = undefined;
    try crypto.aead.encrypt(
        &ctx,
        sealed[0..block.pt_len],
        &tag,
        block.pt[0..block.pt_len],
        block.aad[0..block.aad_len],
        &block.iv,
    );
    try testing.expectEqualSlices(u8, block.ct[0..block.ct_len], sealed[0..block.pt_len]);
    try testing.expectEqualSlices(u8, &block.tag, &tag);

    var opened: [max_plaintext]u8 = undefined;
    try crypto.aead.decrypt(
        &ctx,
        opened[0..block.ct_len],
        block.ct[0..block.ct_len],
        &block.tag,
        block.aad[0..block.aad_len],
        &block.iv,
    );
    try testing.expectEqualSlices(u8, block.pt[0..block.pt_len], opened[0..block.pt_len]);

    var bad_tag = block.tag;
    bad_tag[0] ^= 1;
    @memset(opened[0..block.ct_len], 0xaa);
    try testing.expectError(error.AuthenticationFailed, crypto.aead.decrypt(
        &ctx,
        opened[0..block.ct_len],
        block.ct[0..block.ct_len],
        &bad_tag,
        block.aad[0..block.aad_len],
        &block.iv,
    ));
    for (opened[0..block.ct_len]) |byte| try testing.expectEqual(@as(u8, 0), byte);
}

fn runFile(text: []const u8, suite: crypto.AeadAlgorithm, expected: usize) !void {
    var header: Header = .{};
    var seen: u5 = 0;
    var block: Block = .{};
    var in_block = false;
    var count: usize = 0;

    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \r");
        if (line.len == 0 or line[0] == '#') continue;

        if (line[0] == '[') {
            // A new section's headers arrive after the previous section's last
            // block. Flush that block before the header values move.
            if (in_block) {
                try runBlock(header, block, suite);
                count += 1;
                block = .{};
                in_block = false;
            }
            if (std.mem.startsWith(u8, line, "[Keylen")) {
                header = .{};
                seen = 0;
            }
            try parseHeader(line, &header, &seen);
            continue;
        }
        if (std.mem.startsWith(u8, line, "Count = ")) {
            if (in_block) {
                try testing.expectEqual(@as(u5, 0b11111), seen);
                try runBlock(header, block, suite);
                count += 1;
            }
            block = .{};
            in_block = true;
            continue;
        }
        if (!in_block) continue;

        if (acvp.field(line, "Key")) |value| {
            _ = try acvp.decodeInto(&block.key, value);
            block.key_len = value.len / 2;
        } else if (acvp.field(line, "IV")) |value| {
            _ = try acvp.decodeInto(&block.iv, value);
            block.iv_len = value.len / 2;
        } else if (acvp.field(line, "PT")) |value| {
            _ = try acvp.decodeInto(&block.pt, value);
            block.pt_len = value.len / 2;
            block.has_pt = true;
        } else if (acvp.field(line, "AAD")) |value| {
            _ = try acvp.decodeInto(&block.aad, value);
            block.aad_len = value.len / 2;
            block.has_aad = true;
        } else if (acvp.field(line, "CT")) |value| {
            _ = try acvp.decodeInto(&block.ct, value);
            block.ct_len = value.len / 2;
            block.has_ct = true;
        } else if (acvp.field(line, "Tag")) |value| {
            _ = try acvp.decodeInto(&block.tag, value);
            block.tag_len = value.len / 2;
        } else {
            return error.UnknownField;
        }
    }

    if (in_block) {
        try testing.expectEqual(@as(u5, 0b11111), seen);
        try runBlock(header, block, suite);
        count += 1;
    }
    try testing.expectEqual(expected, count);
}

fn runChaCha(text: []const u8) !void {
    var key: [max_key]u8 = undefined;
    var nonce: [max_iv]u8 = undefined;
    var aad: [max_aad]u8 = undefined;
    var plaintext: [max_plaintext]u8 = undefined;
    var ciphertext: [max_plaintext]u8 = undefined;
    var tag: [max_tag]u8 = undefined;

    try acvp.decodeField(&key, text, "key");
    try acvp.decodeField(&nonce, text, "nonce");
    try acvp.decodeField(&tag, text, "tag");
    const aad_len = try acvp.decodeVariable(&aad, text, "aad");
    const plaintext_len = try acvp.decodeVariable(&plaintext, text, "plaintext");
    const ciphertext_len = try acvp.decodeVariable(&ciphertext, text, "ciphertext");
    if (plaintext_len != ciphertext_len) return error.InvalidLength;
    if (plaintext_len != 114) return error.InvalidLength;

    var ctx = try crypto.aead.init(.chacha20_poly1305, &key);
    defer crypto.aead.deinit(&ctx);

    var sealed: [max_plaintext]u8 = undefined;
    var sealed_tag: [max_tag]u8 = undefined;
    try crypto.aead.encrypt(
        &ctx,
        sealed[0..plaintext_len],
        &sealed_tag,
        plaintext[0..plaintext_len],
        aad[0..aad_len],
        &nonce,
    );
    try testing.expectEqualSlices(u8, ciphertext[0..ciphertext_len], sealed[0..plaintext_len]);
    try testing.expectEqualSlices(u8, &tag, &sealed_tag);

    var opened: [max_plaintext]u8 = undefined;
    try crypto.aead.decrypt(
        &ctx,
        opened[0..plaintext_len],
        ciphertext[0..ciphertext_len],
        &tag,
        aad[0..aad_len],
        &nonce,
    );
    try testing.expectEqualSlices(u8, plaintext[0..plaintext_len], opened[0..plaintext_len]);

    var bad_tag = tag;
    bad_tag[0] ^= 1;
    @memset(opened[0..plaintext_len], 0xaa);
    try testing.expectError(error.AuthenticationFailed, crypto.aead.decrypt(
        &ctx,
        opened[0..plaintext_len],
        ciphertext[0..ciphertext_len],
        &bad_tag,
        aad[0..aad_len],
        &nonce,
    ));
    for (opened[0..plaintext_len]) |byte| try testing.expectEqual(@as(u8, 0), byte);
}

test "aead: NIST CAVP AES-GCM vectors" {
    try runFile(fixtures.aead.get("aes128.rsp"), .aes_128_gcm, 50);
    try runFile(fixtures.aead.get("aes256.rsp"), .aes_256_gcm, 50);
}

test "aead: RFC 8439 ChaCha20-Poly1305 vector" {
    try runChaCha(fixtures.aead.get("rfc8439.txt"));
}
