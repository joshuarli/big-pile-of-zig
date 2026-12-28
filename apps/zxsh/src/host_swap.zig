//! Regular-file-only swap-header initializer. Physical block devices and
//! special files are explicitly refused until their separate hardware gate.
//! Never activates swap or creates/truncates an image.
const std = @import("std");
const builtin = @import("builtin");
const layout = @import("sys").linux.swap_layout;

pub const Failure = union(enum) { errno: std.posix.E, message: []const u8 };

const Entropy = struct {
    io: std.Io,

    pub fn next(self: Entropy) std.Io.RandomSecureError!layout.UuidEntropy {
        var bytes: layout.UuidEntropy = undefined;
        try self.io.randomSecure(&bytes);
        return bytes;
    }
};

const FileWriter = struct {
    fd: std.c.fd_t,
    code: std.posix.E = .SUCCESS,

    pub fn writeAt(self: *FileWriter, offset: u64, bytes: []const u8) error{ WriteError, ShortWrite }!void {
        var done: usize = 0;
        while (done < bytes.len) {
            const n = std.c.pwrite(self.fd, bytes[done..].ptr, bytes.len - done, @intCast(offset + done));
            const code = std.posix.errno(n);
            if (code == .INTR) continue;
            if (code != .SUCCESS) {
                self.code = code;
                return error.WriteError;
            }
            if (n == 0) return error.ShortWrite;
            done += @intCast(n);
        }
    }

    pub fn sync(self: *FileWriter) error{SyncError}!void {
        while (true) {
            const code = std.posix.errno(std.c.fsync(self.fd));
            if (code == .INTR) continue;
            if (code != .SUCCESS) {
                self.code = code;
                return error.SyncError;
            }
            return;
        }
    }
};

// A typed, descriptor-based refusal is deliberate if a caller points at a
// physical block device or another special file. Nonblocking open also
// avoids interpreting a FIFO as a disk image before the descriptor check.
pub fn mkswap(io: std.Io, path: [:0]const u8) error{Canceled}!?Failure {
    if (comptime builtin.os.tag != .linux) return .{ .errno = .NOSYS };
    if (std.mem.findScalar(u8, path, 0) != null) return .{ .errno = .INVAL };
    const fd = opened: while (true) {
        const candidate = std.c.open(path, .{ .ACCMODE = .RDWR, .CLOEXEC = true, .NONBLOCK = true });
        const code = std.posix.errno(candidate);
        if (code == .INTR) continue;
        if (code != .SUCCESS) return .{ .errno = code };
        break :opened candidate;
    };
    defer _ = std.c.close(fd);
    var stat: std.os.linux.Statx = undefined;
    const mask: std.os.linux.STATX = .{ .TYPE = true, .SIZE = true };
    const stat_code = std.posix.errno(std.c.statx(fd, "", std.os.linux.AT.EMPTY_PATH, mask, &stat));
    if (stat_code != .SUCCESS) return .{ .errno = stat_code };
    if (stat.mode & std.c.S.IFMT != std.c.S.IFREG) return .{ .message = "mkswap currently requires a regular-file image" };
    const page = std.math.cast(u32, std.heap.pageSize()) orelse return .{ .message = "invalid swap page size" };
    const prepared = layout.prepareWithEntropy(stat.size, page, Entropy{ .io = io }) catch |err| switch (err) {
        error.InvalidPageSize => return .{ .message = "invalid swap page size" },
        error.SwapAreaTooSmall => return .{ .message = "swap area needs to be at least 10 pages" },
        error.LastPageOutOfRange => return .{ .message = "swap area exceeds the 32-bit header page limit" },
        error.EntropyUnavailable => return .{ .message = "secure entropy unavailable" },
        error.Canceled => return error.Canceled,
    };
    var writer: FileWriter = .{ .fd = fd };
    layout.applyPrepared(&prepared, &writer) catch |err| switch (err) {
        error.WriteError, error.SyncError => return .{ .errno = writer.code },
        error.ShortWrite => return .{ .message = "failed to write whole buffer" },
    };
    return null;
}

const testing = std.testing;
const OracleCase = struct { size: usize, before: []const u8, after: []const u8 };
const oracle = [_]OracleCase{
    .{ .size = 0, .before = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", .after = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" },
    .{ .size = 4096, .before = "bb50289f8b754449c732d87f74370bea84c1a4e496f39389f428065b20057c9d", .after = "bb50289f8b754449c732d87f74370bea84c1a4e496f39389f428065b20057c9d" },
    .{ .size = 40959, .before = "37609e4eb796df2eefb40de83be28a23aa047172e445736462fb58f46a9a63ab", .after = "37609e4eb796df2eefb40de83be28a23aa047172e445736462fb58f46a9a63ab" },
    .{ .size = 40960, .before = "b4f8268432648ef3b4fd714fe7e3c9d368c19a3695ad1eea476a7bc2652513b2", .after = "fd2000cef3bbae1c63ea3a0870dcc36c76052606502da07fa088102c6e1ff282" },
    .{ .size = 40961, .before = "ff2479e654c14d1e631b9aedf98421bc1867c73c3a93e46e73b073a322cfc1a5", .after = "93e24aae5869020e1d69588154ca166ef681356c8e94f357186bcf57263aa197" },
    .{ .size = 45055, .before = "fe60e107372d1caaccaa9715cbfd3439f35a7acb133a206123f653d7685f4e1e", .after = "7e829be12f11e8ea5031f8273d45c627d856a78bc1c648e83c2146d4322137dd" },
    .{ .size = 45056, .before = "364c200e74aaaf171d1e098e1eaf669c1172fde833d1cd53d1097366230b3ee3", .after = "49ac4d6174d65a5ed2b190d477a55856bfd0a19edd3951117e9bfcf79ce548fd" },
    .{ .size = 1048576, .before = "4331f6fd59299bea143d32f6cd62fad04cda8571f354179a88e380835fcf94e2", .after = "7488c02ded64a719b80467bcab282042cd4378a1b0c7f647b8f0abf1a592d3bf" },
};

fn expectDigest(bytes: []const u8, expected: []const u8) !void {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    try testing.expectEqualStrings(expected, &std.fmt.bytesToHex(digest, .lower));
}

test "mkswap private regular-file images match all eight actual pinned reference receipts" {
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    if (std.heap.pageSize() != 4096) return error.SkipZigTest;
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.Io.Dir.path.joinZ(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "owned.img" });
    defer testing.allocator.free(path);
    for (oracle) |case| {
        const file = try tmp.dir.createFile(io, "owned.img", .{ .read = true, .exclusive = true });
        defer file.close(io);
        defer tmp.dir.deleteFile(io, "owned.img") catch unreachable;
        const bytes = try testing.allocator.alloc(u8, case.size);
        defer testing.allocator.free(bytes);
        for (bytes, 0..) |*byte, index| byte.* = @intCast((index * 31 + 17) % 251);
        try expectDigest(bytes, case.before);
        try file.writePositionalAll(io, bytes, 0);
        const before = try file.stat(io);
        try testing.expect(before.kind == .file and before.nlink == 1);
        const failure = try mkswap(io, path);
        const after = try file.stat(io);
        try testing.expect(after.kind == .file and after.nlink == 1);
        try testing.expectEqual(before.inode, after.inode);
        try testing.expectEqual(@as(u64, @intCast(case.size)), after.size);
        try testing.expectEqual(bytes.len, try file.readPositionalAll(io, bytes, 0));
        if (case.size < 40960) {
            try testing.expect(failure != null and failure.? == .message);
            try testing.expectEqualStrings("swap area needs to be at least 10 pages", failure.?.message);
        } else {
            try testing.expect(failure == null);
            // The reference writes unformatted random UUID bytes. Normalize
            // only that exact region; full digest checks all other bytes.
            const fixed: [16]u8 = .{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 255 };
            @memcpy(bytes[1036..1052], &fixed);
        }
        try expectDigest(bytes, case.after);
    }
    const missing = try std.Io.Dir.path.joinZ(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "not-present" });
    defer testing.allocator.free(missing);
    try testing.expectEqual(std.posix.E.NOENT, (try mkswap(io, missing)).?.errno);
}
