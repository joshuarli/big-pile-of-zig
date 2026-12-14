//! AEAD seal and open at record sizes. The context is built once, outside the
//! loop, which is how a record layer holds it for a key epoch.

const testingx = @import("testingx");
const crypto = @import("crypto");

const max_len = 16 * 1024;
const aad = "crypto bench aad";
const nonce: [crypto.aead.nonce_len]u8 = @splat(0x5a);
const key: [32]u8 = blk: {
    var bytes: [32]u8 = undefined;
    for (&bytes, 0..) |*byte, i| byte.* = @truncate(i *% 41 +% 3);
    break :blk bytes;
};

var plaintext: [max_len]u8 = undefined;
var ciphertext: [max_len]u8 = undefined;
var opened: [max_len]u8 = undefined;
var tag: [crypto.aead.tag_len]u8 = undefined;

fn fill() void {
    for (&plaintext, 0..) |*byte, i| byte.* = @truncate(i *% 37 +% 11);
}

fn seal(b: *testingx.B, suite: crypto.AeadAlgorithm, comptime len: usize) !void {
    fill();
    var ctx = try crypto.aead.init(suite, key[0..suite.keyLen()]);
    defer crypto.aead.deinit(&ctx);

    var sink: usize = 0;
    defer b.keepAlive(sink);
    b.setBytes(len);
    while (try b.loop()) {
        const hidden = b.blackBox(plaintext[0..len]);
        try crypto.aead.encrypt(&ctx, ciphertext[0..len], &tag, hidden, aad, &nonce);
        sink +%= ciphertext[len - 1];
    }
}

fn open(b: *testingx.B, suite: crypto.AeadAlgorithm, comptime len: usize) !void {
    fill();
    var ctx = try crypto.aead.init(suite, key[0..suite.keyLen()]);
    defer crypto.aead.deinit(&ctx);
    try crypto.aead.encrypt(&ctx, ciphertext[0..len], &tag, plaintext[0..len], aad, &nonce);

    var sink: usize = 0;
    defer b.keepAlive(sink);
    b.setBytes(len);
    while (try b.loop()) {
        const hidden = b.blackBox(ciphertext[0..len]);
        try crypto.aead.decrypt(&ctx, opened[0..len], hidden, &tag, aad, &nonce);
        sink +%= opened[0];
    }
}

pub fn benchmarkAeadSealAes128Gcm4096(b: *testingx.B) !void {
    try seal(b, .aes_128_gcm, 4096);
}

pub fn benchmarkAeadSealAes128Gcm16384(b: *testingx.B) !void {
    try seal(b, .aes_128_gcm, 16384);
}

pub fn benchmarkAeadOpenAes128Gcm4096(b: *testingx.B) !void {
    try open(b, .aes_128_gcm, 4096);
}

pub fn benchmarkAeadOpenAes128Gcm16384(b: *testingx.B) !void {
    try open(b, .aes_128_gcm, 16384);
}

pub fn benchmarkAeadSealAes256Gcm4096(b: *testingx.B) !void {
    try seal(b, .aes_256_gcm, 4096);
}

pub fn benchmarkAeadSealAes256Gcm16384(b: *testingx.B) !void {
    try seal(b, .aes_256_gcm, 16384);
}

pub fn benchmarkAeadOpenAes256Gcm4096(b: *testingx.B) !void {
    try open(b, .aes_256_gcm, 4096);
}

pub fn benchmarkAeadOpenAes256Gcm16384(b: *testingx.B) !void {
    try open(b, .aes_256_gcm, 16384);
}

pub fn benchmarkAeadSealChaCha20Poly1305At4096(b: *testingx.B) !void {
    try seal(b, .chacha20_poly1305, 4096);
}

pub fn benchmarkAeadSealChaCha20Poly1305At16384(b: *testingx.B) !void {
    try seal(b, .chacha20_poly1305, 16384);
}

pub fn benchmarkAeadOpenChaCha20Poly1305At4096(b: *testingx.B) !void {
    try open(b, .chacha20_poly1305, 4096);
}

pub fn benchmarkAeadOpenChaCha20Poly1305At16384(b: *testingx.B) !void {
    try open(b, .chacha20_poly1305, 16384);
}
