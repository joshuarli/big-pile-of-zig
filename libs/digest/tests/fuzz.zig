//! The hashes and password hashes against second ways to the same answer, on
//! Zig's coverage-guided fuzzer. `zig build fuzz` runs each target once over
//! its seeds.

const std = @import("std");
const digest = @import("digest");
const crypt = digest.crypt;
const Smith = std.testing.Smith;

const context: crypt.Context = .{ .io = std.testing.io, .gpa = std.testing.allocator };

fn sm3InPieces(_: void, smith: *Smith) !void {
    var buffer: [300]u8 = undefined;
    const input = buffer[0..smith.slice(&buffer)];
    var wanted: [digest.SM3.digest_length]u8 = undefined;
    digest.hash.hash(.sm3, input, &wanted);
    var state: digest.SM3 = .init(.{});
    var rest: []const u8 = input;
    while (rest.len != 0) {
        const length = smith.valueRangeAtMost(u16, 1, @intCast(rest.len));
        state.update(rest[0..length]);
        rest = rest[length..];
    }
    try std.testing.expectEqualSlices(u8, &wanted, &state.finalResult());
}

fn checksums(_: void, smith: *Smith) !void {
    var buffer: [300]u8 = undefined;
    const input = buffer[0..smith.slice(&buffer)];
    // POSIX's CRC goes on over the length, in as few bytes as hold it.
    var posix: std.hash.crc.@"CRC-32/CKSUM" = .init();
    posix.update(input);
    var length = input.len;
    while (length != 0) : (length >>= 8) posix.update(&.{@truncate(length)});
    try std.testing.expectEqual(posix.final(), digest.checksum.crc(input));

    var sum: u32 = 0;
    for (input) |byte| sum += byte;
    const folded = digest.checksum.sysv(input);
    try std.testing.expectEqual(sum % 0xffff, folded % 0xffff);
    try std.testing.expectEqual(sum == 0, folded == 0);
}

/// A new hash is recognised, takes its own password and no other, and both
/// ways to check it agree.
fn newHash(_: void, smith: *Smith) !void {
    const alphabet = "./0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
    var password_buffer: [40]u8 = undefined;
    const password = password_buffer[0..smith.slice(&password_buffer)];
    for (password) |*byte| byte.* |= @intFromBool(byte.* == 0);
    const scheme = smith.value(crypt.Scheme);
    var salt_buffer: [16]u8 = undefined;
    const longest: u8 = switch (scheme) {
        .des => 2,
        .md5 => 8,
        else => 16,
    };
    const salt = salt_buffer[0..if (scheme == .des) 2 else smith.valueRangeAtMost(u8, 1, longest)];
    for (salt) |*byte| byte.* = alphabet[smith.index(alphabet.len)];

    const hash = try crypt.hashPassword(context, password, scheme, salt, 1000);
    defer context.gpa.free(hash);
    try std.testing.expectEqual(scheme, crypt.identify(hash));
    try std.testing.expect(crypt.verify(context, password, hash));
    if (scheme == .des) return;
    try std.testing.expect(try crypt.verifyXshHash(context.gpa, password, hash));
    password_buffer[password.len -| 1] ^= 1;
    if (password.len == 0) return;
    try std.testing.expect(!crypt.verify(context, password, hash));
    try std.testing.expect(!try crypt.verifyXshHash(context.gpa, password, hash));
}

/// A damaged hash is refused, never more than that.
fn damagedHash(_: void, smith: *Smith) !void {
    const hashes = [_][]const u8{
        "$1$saltstri$z6rkjitG1.hEnBUv/zW6f0",
        "$5$rounds=1000$saltstring$5B8vYYiY.CVt1RlTTf8KbXBH3hsxY/GNooZaBBGWEc5",
        "$6$rounds=1000$saltstring$svn8UoSVapNtMuq1ukKS4tPQd8iKwSMHWjl/O817G3uBnIFNjnQJuesI68u4OTLiBFdcbYEdFCoEOfaS35inz1",
        "CCNf8Sbh3HDfQ",
    };
    var buffer: [140]u8 = undefined;
    const original = hashes[smith.index(hashes.len)];
    @memcpy(buffer[0..original.len], original);
    var hash: []u8 = buffer[0..original.len];
    for (0..smith.valueRangeAtMost(u8, 1, 3)) |_| {
        const at = smith.index(hash.len);
        // Another round count can take minutes, which is what it asks for.
        if (std.mem.indexOf(u8, hash, "rounds=")) |rounds| if (at >= rounds and at < rounds + 11) continue;
        hash[at] = smith.value(u8);
    }
    if (std.mem.eql(u8, hash, original)) return;
    if (smith.value(bool)) hash = hash[0..smith.index(hash.len + 1)];
    if (std.mem.indexOf(u8, hash, "rounds=") != null and std.mem.indexOf(u8, hash, "rounds=1000$") == null) return;
    try std.testing.expect(!crypt.verify(context, "wrong", hash));
    try std.testing.expect(!try crypt.verifyXshHash(context.gpa, "wrong", hash));
}

test "fuzz SM3 in pieces" {
    try std.testing.fuzz({}, sm3InPieces, .{});
}

test "fuzz the checksums against other definitions" {
    try std.testing.fuzz({}, checksums, .{});
}

test "fuzz a new password hash takes only its password" {
    try std.testing.fuzz({}, newHash, .{});
}

test "fuzz a damaged password hash is refused" {
    try std.testing.fuzz({}, damagedHash, .{});
}
