//! The password-hash schemes XSH checks and creates. MD5-crypt, SHA-crypt
//! and DES-crypt come from the ported jcollie/zig-passlib snapshot; the
//! missing DES primitive is `des_core.zig`.

const std = @import("std");
const testing = std.testing;

const handler = @import("passlib/src/handler.zig");

pub const Context = handler.Context;
pub const Error = handler.Error;

pub const md5_crypt = @import("passlib/src/schemes/md5_crypt.zig").md5_crypt;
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
    if (hash.len == 0 or hash[0] == '!' or hash[0] == '*') return false;
    if (std.mem.startsWith(u8, hash, "$1$")) return md5_crypt.verify(ctx, password, hash) catch false;
    if (std.mem.startsWith(u8, hash, "$5$")) return sha256_crypt.verify(ctx, password, hash) catch false;
    if (std.mem.startsWith(u8, hash, "$6$")) return sha512_crypt.verify(ctx, password, hash) catch false;
    return false;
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

test "verify refuses locked, empty and unknown hashes" {
    try testing.expect(!verify(test_ctx, "x", ""));
    try testing.expect(!verify(test_ctx, "x", "!$1$salt$x"));
    try testing.expect(!verify(test_ctx, "x", "*$1$salt$x"));
    try testing.expect(!verify(test_ctx, "x", "not a hash"));
    try testing.expect(!verify(test_ctx, "x", "$1$bad!salt$abcdefghijklmnopqrstuv"));
}
