//! The password-hash schemes XSH checks and creates. MD5-crypt, SHA-crypt
//! and DES-crypt come from the ported jcollie/zig-passlib snapshot; the
//! missing DES primitive is `des_core.zig`.

const std = @import("std");
const testing = std.testing;

const handler = @import("passlib/src/handler.zig");

pub const Context = handler.Context;
pub const Error = handler.Error;

const md5 = @import("passlib/src/schemes/md5_crypt.zig");
pub const md5_crypt = md5.md5_crypt;
pub const sha256_crypt = @import("passlib/src/schemes/sha2_crypt.zig").sha256_crypt;
pub const sha512_crypt = @import("passlib/src/schemes/sha2_crypt.zig").sha512_crypt;
pub const des_crypt = @import("passlib/src/schemes/des_crypt.zig").des_crypt;

pub const Scheme = enum {
    md5,
    sha256,
    sha512,
    des,

    pub fn prefix(self: Scheme) []const u8 {
        return switch (self) {
            .md5 => "$1$",
            .sha256 => "$5$",
            .sha512 => "$6$",
            .des => "",
        };
    }
};

pub fn identify(hash: []const u8) ?Scheme {
    if (std.mem.startsWith(u8, hash, "$1$")) return .md5;
    if (std.mem.startsWith(u8, hash, "$5$")) return .sha256;
    if (std.mem.startsWith(u8, hash, "$6$")) return .sha512;
    if (des_crypt.identify(hash)) return .des;
    return null;
}

/// XSH's `applet.verify_password`: an empty or locked hash, an unknown
/// scheme and a malformed hash all answer false rather than failing.
pub fn verify(ctx: Context, password: []const u8, hash: []const u8) bool {
    if (hash.len == 0 or hash[0] == '!' or hash[0] == '*') return false;
    const scheme = identify(hash) orelse return false;
    return switch (scheme) {
        .md5 => md5_crypt.verify(ctx, password, hash) catch false,
        .sha256 => sha256_crypt.verify(ctx, password, hash) catch false,
        .sha512 => sha512_crypt.verify(ctx, password, hash) catch false,
        .des => des_crypt.verify(ctx, password, hash) catch false,
    };
}

/// The boundary XSH exposes as `applet.verify_password`. XSH's `try_crypt`
/// handles only `$1$`, `$5$` and `$6$`, so a DES hash answers false here
/// even though `des_crypt.verify` can check it.
pub fn verifyXsh(ctx: Context, password: []const u8, hash: []const u8) bool {
    return verifyXshHash(ctx.gpa, password, hash) catch false;
}

pub fn verifyXshHash(gpa: std.mem.Allocator, password: []const u8, hash: []const u8) error{OutOfMemory}!bool {
    const scheme = identify(hash) orelse return false;
    if (scheme == .des) return false;
    var fields = std.mem.splitScalar(u8, hash[scheme.prefix().len..], '$');
    var salt = fields.next() orelse return false;
    var rounds: u32 = 5000;
    if (scheme != .md5 and std.mem.startsWith(u8, salt, "rounds=")) {
        const digits = salt["rounds=".len..];
        if (digits.len == 0 or digits[0] == '0') return false;
        for (digits) |digit| if (!std.ascii.isDigit(digit)) return false;
        rounds = std.fmt.parseInt(u32, digits, 10) catch return false;
        if (rounds == 5000 or rounds < 1000 or rounds > 999_999_999) return false;
        salt = fields.next() orelse return false;
    }
    const checksum = fields.next() orelse return false;
    const size: usize = switch (scheme) { .md5 => 22, .sha256 => 43, .sha512 => 86, .des => unreachable };
    const max_salt: usize = if (scheme == .md5) 8 else 16;
    if (salt.len == 0 or salt.len > max_salt or checksum.len != size or fields.next() != null) return false;
    for (salt) |byte| if (!std.ascii.isAlphanumeric(byte) and byte != '.' and byte != '/') return false;
    const actual = try renderXshHash(gpa, password, scheme, salt, rounds);
    defer gpa.free(actual);
    return handler.eql(actual, hash);
}

pub fn hashXsh(ctx: Context, password: []const u8, scheme: Scheme) (std.Io.RandomSecureError || error{OutOfMemory, UnsupportedAlgorithm})![]u8 {
    if (scheme == .des) return error.UnsupportedAlgorithm;
    var buffer: [16]u8 = undefined;
    const salt = buffer[0..if (scheme == .md5) 8 else buffer.len];
    try ctx.io.randomSecure(salt);
    const alphabet = "./0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
    for (salt) |*byte| byte.* = alphabet[byte.* & 63];
    return renderXshHash(ctx.gpa, password, scheme, salt, 5000);
}

fn renderXshHash(gpa: std.mem.Allocator, password: []const u8, scheme: Scheme, salt: []const u8, rounds: u32) error{OutOfMemory}![]u8 {
    var buffer: [86]u8 = undefined;
    const size: usize = switch (scheme) {
        .md5 => putChecksum(&buffer, md5.xshChecksum(password, salt)),
        .sha256 => putChecksum(&buffer, try sha256_crypt.xshChecksum(gpa, password, salt, rounds)),
        .sha512 => putChecksum(&buffer, try sha512_crypt.xshChecksum(gpa, password, salt, rounds)),
        .des => unreachable,
    };
    return if (rounds == 5000)
        std.fmt.allocPrint(gpa, "{s}{s}${s}", .{ scheme.prefix(), salt, buffer[0..size] })
    else
        std.fmt.allocPrint(gpa, "{s}rounds={d}${s}${s}", .{ scheme.prefix(), rounds, salt, buffer[0..size] });
}

fn putChecksum(buffer: []u8, checksum: anytype) usize {
    @memcpy(buffer[0..checksum.len], &checksum);
    return checksum.len;
}

/// Hash `password` with an explicit salt and return the whole hash string.
/// The salt must use the scheme's alphabet: h64 for the `$` schemes and two
/// h64 characters for DES. `rounds` is the SHA-crypt round count and follows
/// XSH's 5000 default; it is ignored by MD5-crypt and DES-crypt.
pub fn hashPassword(
    ctx: Context,
    password: []const u8,
    scheme: Scheme,
    salt: []const u8,
    rounds: u32,
) Error![]u8 {
    var out: std.Io.Writer.Allocating = .init(ctx.gpa);
    errdefer out.deinit();
    switch (scheme) {
        .md5 => try md5_crypt.hash(ctx, password, .{ .salt = salt }, &out.writer),
        .sha256 => try sha256_crypt.hash(ctx, password, .{ .salt = salt, .rounds = rounds }, &out.writer),
        .sha512 => try sha512_crypt.hash(ctx, password, .{ .salt = salt, .rounds = rounds }, &out.writer),
        .des => try des_crypt.hash(ctx, password, .{ .salt = salt }, &out.writer),
    }
    return out.toOwnedSlice();
}

const test_ctx: Context = .{ .io = testing.io, .gpa = testing.allocator };

test "XSH reference crypt hashes" {
    const cases = [_]struct { scheme: Scheme, password: []const u8, salt: []const u8, want: []const u8 }{
        .{ .scheme = .md5, .password = "hello world", .salt = "saltstri", .want = "$1$saltstri$z6rkjitG1.hEnBUv/zW6f0" },
        .{ .scheme = .sha256, .password = "Hello world!", .salt = "saltstring", .want = "$5$saltstring$5B8vYYiY.CVt1RlTTf8KbXBH3hsxY/GNooZaBBGWEc5" },
        .{ .scheme = .sha512, .password = "Hello world!", .salt = "saltstring", .want = "$6$saltstring$svn8UoSVapNtMuq1ukKS4tPQd8iKwSMHWjl/O817G3uBnIFNjnQJuesI68u4OTLiBFdcbYEdFCoEOfaS35inz1" },
        .{ .scheme = .des, .password = "U*U*U*U*", .salt = "CC", .want = "CCNf8Sbh3HDfQ" },
    };
    for (cases) |case| {
        const actual = try hashPassword(test_ctx, case.password, case.scheme, case.salt, 5000);
        defer testing.allocator.free(actual);
        try testing.expectEqualStrings(case.want, actual);
        try testing.expect(verify(test_ctx, case.password, actual));
        try testing.expect(!verify(test_ctx, "wrong", actual));
        try testing.expectEqual(case.scheme, identify(actual).?);
    }
}

test "XSH crypt uses SHA-256 and SHA-512 alternate digests for long passwords" {
    const password = "0123456789012345678901234567890123456789012345678901234567890123456789";
    const sha256_hash = "$5$.2AwEVvmbdI7eFI0$VByfmBSVaksHGQLEm7i96aTuowcFZW8bpXDRiowtDu9";
    const truncated_sha256_hash = "$5$.2AwEVvmbdI7eFI0$nI1j9mfYm63L5wSwMUkClovnN4mD5QpdUj3qzLykYT5";
    const sha512_hash = "$6$tMotLghjgTjikatY$ZXpFwCSQUtPR1wq1lyO..iimmDSBXXUjNDAgi29hjR/64hPiksAPXu8UBtJr8ti7ZODcPSGBS02Ss9WKJP7fP0";
    try testing.expect(verifyXsh(test_ctx, password, sha256_hash));
    try testing.expect(!verifyXsh(test_ctx, password, truncated_sha256_hash));
    try testing.expect(verifyXsh(test_ctx, password, sha512_hash));
}

test "hashing and verifying free what they took when memory runs out" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(gpa: std.mem.Allocator) !void {
            for ([_]Scheme{ .md5, .sha256, .sha512 }) |scheme| {
                const hash = try hashXsh(.{ .io = testing.io, .gpa = gpa }, "password", scheme);
                defer gpa.free(hash);
                try testing.expect(try verifyXshHash(gpa, "password", hash));
            }
        }
    }.run, .{});
}

test "verify refuses locked, empty and unknown hashes" {
    try testing.expect(!verify(test_ctx, "x", ""));
    try testing.expect(!verify(test_ctx, "x", "!$1$salt$x"));
    try testing.expect(!verify(test_ctx, "x", "*$1$salt$x"));
    try testing.expect(!verify(test_ctx, "x", "not a hash"));
    try testing.expect(!verify(test_ctx, "x", "$1$bad!salt$abcdefghijklmnopqrstuv"));
}
