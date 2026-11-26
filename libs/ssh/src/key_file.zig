//! File admission for an explicit unencrypted OpenSSH Ed25519 key.
//!
//! This is the boundary at which a path becomes a signing identity. The
//! checks happen on the opened descriptor before the bytes are read: a FIFO
//! cannot block the caller, a key shared with group or others is refused,
//! and a file past the size bound is never read in full. Only after those
//! checks does the OpenSSH parser run, with no passphrase accepted.

const std = @import("std");
const testing = std.testing;
const openssh_key = @import("openssh_key.zig");

pub const max_bytes = 64 * 1024;

pub const Error = error{
    CannotRead,
    NotRegularFile,
    TooOpen,
    TooLarge,
    NotText,
} || openssh_key.ParseError;

/// Reads and parses one key file into `out`.
///
/// The caller owns `out` and must call `deinit` on it. The descriptor is
/// opened non-blocking, so a path that names a FIFO is refused as not a
/// regular file instead of waiting for a writer.
pub fn load(
    io: std.Io,
    allocator: std.mem.Allocator,
    path: []const u8,
    out: *openssh_key.PrivateKey,
) Error!void {
    const fd = std.posix.openat(
        std.posix.AT.FDCWD,
        path,
        .{ .ACCMODE = .RDONLY, .NONBLOCK = true, .CLOEXEC = true },
        0,
    ) catch return error.CannotRead;

    var file: std.Io.File = .{ .handle = fd, .flags = .{ .nonblocking = true } };
    defer file.close(io);
    const metadata = file.stat(io) catch return error.CannotRead;
    if (metadata.kind != .file) return error.NotRegularFile;
    const mode = metadata.permissions.toMode();
    if (mode & 0o077 != 0) return error.TooOpen;
    if (metadata.size > max_bytes) return error.TooLarge;

    var text: [max_bytes + 1]u8 = undefined;
    var used: usize = 0;
    while (used < text.len) {
        const count = std.posix.read(fd, text[used..]) catch return error.CannotRead;
        if (count == 0) break;
        used += count;
    }
    if (used > max_bytes) return error.TooLarge;
    if (!std.unicode.utf8ValidateSlice(text[0..used])) return error.NotText;
    defer std.crypto.secureZero(u8, text[0..used]);
    return openssh_key.parse(out, allocator, text[0..used], null);
}

fn fixturePath(alloc: std.mem.Allocator, tmp: *std.testing.TmpDir, name: []const u8) ![]u8 {
    return std.fs.path.join(alloc, &.{ ".zig-cache/tmp", &tmp.sub_path, name });
}

test "a group readable key file is refused before its contents are parsed" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "key", .data = openssh_key.test_plain_key });
    const rel = try fixturePath(testing.allocator, &tmp, "key");
    defer testing.allocator.free(rel);
    try std.Io.Dir.cwd().setFilePermissions(
        testing.io,
        rel,
        std.Io.File.Permissions.fromMode(0o644),
        .{},
    );
    var key: openssh_key.PrivateKey = undefined;
    try testing.expectError(error.TooOpen, load(testing.io, testing.allocator, rel, &key));
}

test "an unencrypted Ed25519 key file loads and signs with its own blob" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "key", .data = openssh_key.test_plain_key });
    const rel = try fixturePath(testing.allocator, &tmp, "key");
    defer testing.allocator.free(rel);
    try std.Io.Dir.cwd().setFilePermissions(testing.io, rel, std.Io.File.Permissions.fromMode(0o600), .{});
    var key: openssh_key.PrivateKey = undefined;
    errdefer key.deinit();
    try load(testing.io, testing.allocator, rel, &key);
    defer key.deinit();
    try testing.expectEqualStrings("ssh-ed25519", key.algorithmName());
    var out: [openssh_key.max_signature_bytes]u8 = undefined;
    const signature = try key.sign("the bytes RFC 4252 covers", &out);
    try testing.expect(signature.len > 0);
}

test "an encrypted key is not accepted without a passphrase" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "key", .data = openssh_key.test_encrypted_key });
    const rel = try fixturePath(testing.allocator, &tmp, "key");
    defer testing.allocator.free(rel);
    try std.Io.Dir.cwd().setFilePermissions(testing.io, rel, std.Io.File.Permissions.fromMode(0o600), .{});
    var key: openssh_key.PrivateKey = undefined;
    try testing.expectError(
        error.PrivateKeyPassphraseRequired,
        load(testing.io, testing.allocator, rel, &key),
    );
}
