//! SHA-2 over a full record and over a 4 KiB record. The backend's type
//! follows `std.crypto.hash`, so the same calls compile on every lane.

const testingx = @import("testingx");
const crypto = @import("crypto");

const max_len = 16 * 1024;

var message: [max_len]u8 = undefined;

fn fill() void {
    for (&message, 0..) |*byte, i| byte.* = @truncate(i *% 29 +% 5);
}

pub fn benchmarkSha256At4096(b: *testingx.B) !void {
    fill();
    var digest: [crypto.sha2.Sha256.digest_length]u8 = undefined;
    var sink: usize = 0;
    defer b.keepAlive(sink);
    b.setBytes(4096);
    while (try b.loop()) {
        const hidden = b.blackBox(message[0..4096]);
        crypto.sha2.Sha256.hash(hidden, &digest, .{});
        sink +%= digest[0];
    }
}

pub fn benchmarkSha256At16384(b: *testingx.B) !void {
    fill();
    var digest: [crypto.sha2.Sha256.digest_length]u8 = undefined;
    var sink: usize = 0;
    defer b.keepAlive(sink);
    b.setBytes(max_len);
    while (try b.loop()) {
        const hidden = b.blackBox(message[0..max_len]);
        crypto.sha2.Sha256.hash(hidden, &digest, .{});
        sink +%= digest[0];
    }
}

pub fn benchmarkSha384At16384(b: *testingx.B) !void {
    fill();
    var digest: [crypto.sha2.Sha384.digest_length]u8 = undefined;
    var sink: usize = 0;
    defer b.keepAlive(sink);
    b.setBytes(max_len);
    while (try b.loop()) {
        const hidden = b.blackBox(message[0..max_len]);
        crypto.sha2.Sha384.hash(hidden, &digest, .{});
        sink +%= digest[0];
    }
}
