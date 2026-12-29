//! Linux ordinary-file swap image initialization. No block-device access,
//! activation, mounting, truncation, or file creation. The ambient pathname
//! is used only for an O_PATH acquisition; all data writes target the pinned
//! regular inode through the kernel's own proc descriptor entry.
const std = @import("std");
const builtin = @import("builtin");
const host_stat = @import("host_stat.zig");
const swap = @import("sys").linux.swap_layout;
const c = std.c;
const posix = std.posix;
const linux = std.os.linux;

pub const Failure = union(enum) {
    message: []const u8,
    errno: posix.E,
    io: anyerror,
};

const Image = struct {
    fd: posix.fd_t,
    stat: host_stat.Stat,
};
const OpenResult = union(enum) { image: Image, failure: Failure };
const FdResult = union(enum) { fd: posix.fd_t, failure: Failure };

const not_regular = "swap image must be a regular file";
const image_changed = "swap image identity or size changed";
const proc_unavailable = "cannot authenticate the Linux proc descriptor directory";

fn regular(stat: host_stat.Stat) bool {
    return stat.mode & posix.S.IFMT == posix.S.IFREG;
}

fn sameImage(expected: host_stat.Stat, actual: host_stat.Stat) bool {
    return regular(expected) and regular(actual) and
        expected.device == actual.device and expected.inode == actual.inode and expected.size == actual.size;
}

fn pin(path: [:0]const u8) OpenResult {
    if (std.mem.findScalar(u8, path, 0) != null) return .{ .failure = .{ .errno = .INVAL } };
    const fd = c.open(path, .{ .PATH = true, .CLOEXEC = true });
    if (fd < 0) return .{ .failure = .{ .errno = c.errno(fd) } };
    var keep = false;
    defer if (!keep) {
        _ = c.close(fd);
    };
    const stat = switch (host_stat.descriptor(fd)) {
        .stat => |value| value,
        .errno => |code| return .{ .failure = .{ .errno = code } },
    };
    if (!regular(stat)) return .{ .failure = .{ .message = not_regular } };
    keep = true;
    return .{ .image = .{ .fd = fd, .stat = stat } };
}

// Linux 64-bit statfs UAPI, the same first field and guarded storage used
// by the evaluator's existing copy-transfer observation.
const StatFs = extern struct { f_type: c_long, rest: [15]c_long };
extern "c" fn fstatfs(fd: c_int, stats: *StatFs) c_int;
const proc_magic: c_long = 0x9fa0;
const OpenHow = extern struct { flags: u64, mode: u64, resolve: u64 };
const resolve_no_xdev: u64 = 0x01;
const resolve_no_magiclinks: u64 = 0x02;
const resolve_beneath: u64 = 0x08;

fn procFdDir() FdResult {
    const root = c.open("/proc", .{ .PATH = true, .DIRECTORY = true, .NOFOLLOW = true, .CLOEXEC = true });
    if (root < 0) return .{ .failure = .{ .errno = c.errno(root) } };
    defer _ = c.close(root);
    var fs: StatFs = undefined;
    const code = c.errno(fstatfs(root, &fs));
    if (code != .SUCCESS) return .{ .failure = .{ .errno = code } };
    if (fs.f_type != proc_magic) return .{ .failure = .{ .message = proc_unavailable } };
    // "self" is the proc filesystem's own process-relative symlink. No
    // mount crossing or magic-link traversal is allowed to reach its fd
    // directory; only the final numeric descriptor link is dereferenced.
    const flags: u32 = @bitCast(linux.O{ .PATH = true, .DIRECTORY = true, .CLOEXEC = true });
    const how: OpenHow = .{
        .flags = flags,
        .mode = 0,
        .resolve = resolve_no_xdev | resolve_no_magiclinks | resolve_beneath,
    };
    const rc = linux.syscall4(.openat2, @intCast(root), @intFromPtr("self/fd"), @intFromPtr(&how), @sizeOf(OpenHow));
    const result = linux.errno(rc);
    if (result != .SUCCESS) return .{ .failure = .{ .errno = result } };
    const fd: posix.fd_t = @intCast(rc);
    return .{ .fd = fd };
}

fn verifyImage(expected: host_stat.Stat, fd: posix.fd_t) ?Failure {
    return switch (host_stat.descriptor(fd)) {
        .errno => |code| .{ .errno = code },
        .stat => |actual| if (sameImage(expected, actual)) null else .{ .message = image_changed },
    };
}

fn reopen(image: Image) FdResult {
    if (verifyImage(image.stat, image.fd)) |failure| return .{ .failure = failure };
    const proc = switch (procFdDir()) {
        .failure => |failure| return .{ .failure = failure },
        .fd => |fd| fd,
    };
    defer _ = c.close(proc);
    var buffer: [32]u8 = undefined;
    const name = std.mem.printSentinel(&buffer, "{d}", .{image.fd}, 0) catch unreachable;
    const entry = switch (host_stat.at(proc, name, false)) {
        .errno => |code| return .{ .failure = .{ .errno = code } },
        .stat => |value| value,
    };
    if (entry.mode & posix.S.IFMT != posix.S.IFLNK) return .{ .failure = .{ .message = proc_unavailable } };
    // First resolve the generated proc entry with an independent O_PATH
    // handle. Do not open any caller-controlled path for data access.
    const witness = c.openat(proc, name, .{ .PATH = true, .CLOEXEC = true });
    if (witness < 0) return .{ .failure = .{ .errno = c.errno(witness) } };
    defer _ = c.close(witness);
    if (verifyImage(image.stat, witness)) |failure| return .{ .failure = failure };
    const fd = c.openat(proc, name, .{ .ACCMODE = .RDWR, .NONBLOCK = true, .NOCTTY = true, .CLOEXEC = true });
    if (fd < 0) return .{ .failure = .{ .errno = c.errno(fd) } };
    if (verifyImage(image.stat, fd)) |failure| {
        _ = c.close(fd);
        return .{ .failure = failure };
    }
    return .{ .fd = fd };
}

const Driver = struct {
    writer: std.Io.File.Writer,
    expected: host_stat.Stat,
    failure: ?Failure = null,

    fn check(self: *Driver) !void {
        if (verifyImage(self.expected, self.writer.file.handle)) |failure| {
            self.failure = failure;
            return error.ImageChanged;
        }
    }

    pub fn entropy(self: *Driver) !swap.UuidEntropy {
        try self.check();
        var bytes: swap.UuidEntropy = undefined;
        try self.writer.io.randomSecure(&bytes);
        return bytes;
    }

    pub fn seek(self: *Driver, offset: u64) !void {
        if (offset > self.expected.size) return error.OutOfBounds;
        try self.writer.seekTo(offset);
    }

    pub fn writeAll(self: *Driver, bytes: []const u8) !void {
        try self.check();
        const pos = self.writer.logicalPos();
        if (pos > self.expected.size or bytes.len > self.expected.size - pos) return error.OutOfBounds;
        try self.writer.interface.writeAll(bytes);
    }

    pub fn flush(self: *Driver) !void {
        try self.writer.flush();
    }

    pub fn sync(self: *Driver) !void {
        try self.check();
        try self.writer.file.sync(self.writer.io);
        try self.check();
    }
};

fn writePinned(io: std.Io, image: Image) ?Failure {
    const fd = switch (reopen(image)) {
        .failure => |failure| return failure,
        .fd => |fd| fd,
    };
    const file: std.Io.File = .{ .handle = fd, .flags = .{ .nonblocking = true } };
    defer file.close(io);
    const page = std.math.cast(u32, std.heap.pageSize()) orelse return .{ .message = "unsupported native swap page size" };
    var buffer: [0]u8 = undefined;
    var driver: Driver = .{ .writer = file.writer(io, &buffer), .expected = image.stat };
    swap.writeWith(image.stat.size, page, &driver) catch |err| return driver.failure orelse switch (err) {
        error.SwapAreaTooSmall => .{ .message = "swap area needs to be at least 10 pages" },
        error.InvalidPageSize => .{ .message = "unsupported native swap page size" },
        error.LastPageOutOfRange => .{ .message = "swap final page exceeds the header range" },
        error.OutOfBounds => .{ .message = "swap write exceeds image geometry" },
        error.WriteFailed => .{ .io = driver.writer.err orelse err },
        else => .{ .io = err },
    };
    return null;
}

/// This ordinary-file-only API never accepts a live block device. A caller
/// must keep the path scope explicit; unsupported host/proc geometry is a
/// refusal, not a fallback to reopening the original path. Concurrent external
/// writes/truncation are not an atomic transaction; observed size drift stops
/// the next operation without undoing already written header bytes.
pub fn initialize(io: std.Io, path: [:0]const u8) ?Failure {
    if (comptime builtin.os.tag != .linux or @sizeOf(usize) != 8 or builtin.cpu.arch.endian() != .little) return .{ .errno = .NOSYS };
    const image = switch (pin(path)) {
        .failure => |failure| return failure,
        .image => |value| value,
    };
    defer _ = c.close(image.fd);
    return writePinned(io, image);
}

const testing = std.testing;

fn fixturePath(tmp: testing.TmpDir, name: []const u8) ![:0]u8 {
    return std.Io.Dir.path.joinZ(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, name });
}

fn initialByte(index: usize) u8 {
    return @intCast((index * 31 + 17) % 251);
}

fn expectLayout(bytes: []const u8, page: usize) !void {
    const last: u32 = @intCast(bytes.len / page - 1);
    for (bytes, 0..) |byte, i| {
        if (i >= 1036 and i < 1052) continue; // UUID entropy is intentionally not deterministic.
        const expected: u8 = if (i < 1024)
            0
        else if (i == 1024)
            1
        else if (i >= 1028 and i < 1032)
            @truncate(last >> @as(u5, @intCast((i - 1028) * 8)))
        else if (i < 1540)
            0
        else if (i >= page - 10 and i < page)
            "SWAPSPACE2"[i - (page - 10)]
        else
            initialByte(i);
        try testing.expectEqual(expected, byte);
    }
}

test "actual private regular images keep size and every byte outside the reference header" {
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    const page = std.heap.pageSize();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try fixturePath(tmp, "image");
    defer testing.allocator.free(path);
    // Exact independently recorded pinned Rust b293 ordinary-image rows,
    // for the native 4096-byte-page host. Normalize only the random UUID.
    const rust_digests = [_][]const u8{
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        "bb50289f8b754449c732d87f74370bea84c1a4e496f39389f428065b20057c9d",
        "37609e4eb796df2eefb40de83be28a23aa047172e445736462fb58f46a9a63ab",
        "fd2000cef3bbae1c63ea3a0870dcc36c76052606502da07fa088102c6e1ff282",
        "93e24aae5869020e1d69588154ca166ef681356c8e94f357186bcf57263aa197",
        "7e829be12f11e8ea5031f8273d45c627d856a78bc1c648e83c2146d4322137dd",
        "49ac4d6174d65a5ed2b190d477a55856bfd0a19edd3951117e9bfcf79ce548fd",
        "9ee88af4daaa296f02f53ac027357cb0fa01e7f38b747ff4eadebd694d377977",
        "7488c02ded64a719b80467bcab282042cd4378a1b0c7f647b8f0abf1a592d3bf",
    };
    for ([_]usize{ 0, page, 10 * page - 1, 10 * page, 10 * page + 1, 11 * page - 1, 11 * page, 11 * page + 19, 256 * page }, 0..) |len, row| {
        const bytes = try testing.allocator.alloc(u8, len);
        defer testing.allocator.free(bytes);
        for (bytes, 0..) |*byte, i| byte.* = initialByte(i);
        const file = try tmp.dir.createFile(testing.io, "image", .{ .read = true });
        defer file.close(testing.io);
        try file.writePositionalAll(testing.io, bytes, 0);
        const failure = initialize(testing.io, path);
        if (len < 10 * page) {
            try testing.expect(failure != null and failure.? == .message);
            try testing.expectEqualStrings("swap area needs to be at least 10 pages", failure.?.message);
        } else {
            try testing.expect(failure == null);
        }
        try testing.expectEqual(@as(u64, len), (try file.stat(testing.io)).size);
        try testing.expectEqual(len, try file.readPositionalAll(testing.io, bytes, 0));
        if (len < 10 * page) {
            for (bytes, 0..) |byte, i| try testing.expectEqual(initialByte(i), byte);
        } else try expectLayout(bytes, page);
        if (page == 4096) {
            if (failure == null) @memcpy(bytes[1036..1052], &[_]u8{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 255 });
            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
            try testing.expectEqualStrings(rust_digests[row], &std.fmt.bytesToHex(digest, .lower));
        }
    }
}

test "prewrite identity rejects different device inode size or nonregular type" {
    const original: host_stat.Stat = .{
        .mode = posix.S.IFREG | 0o600,
        .uid = 1000,
        .size = 45075,
        .device = 42,
        .inode = 99,
        .atime = undefined,
        .mtime = undefined,
    };
    try testing.expect(sameImage(original, original));
    for ([_]u32{ posix.S.IFBLK, posix.S.IFCHR, posix.S.IFDIR, posix.S.IFIFO, posix.S.IFSOCK, posix.S.IFLNK }) |kind| {
        var actual = original;
        actual.mode = kind | 0o600;
        try testing.expect(!regular(actual));
        try testing.expect(!sameImage(original, actual));
    }
    var actual = original;
    actual.device += 1;
    try testing.expect(!sameImage(original, actual));
    actual = original;
    actual.inode += 1;
    try testing.expect(!sameImage(original, actual));
    actual = original;
    actual.size -= 1;
    try testing.expect(!sameImage(original, actual));
}

test "reopen uses the pinned ordinary inode after a private pathname replacement" {
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try fixturePath(tmp, "image");
    defer testing.allocator.free(path);
    const page = std.heap.pageSize();
    const bytes = try testing.allocator.alloc(u8, 11 * page + 19);
    defer testing.allocator.free(bytes);
    for (bytes, 0..) |*byte, i| byte.* = initialByte(i);
    const original = try tmp.dir.createFile(testing.io, "image", .{ .read = true });
    defer original.close(testing.io);
    try original.writePositionalAll(testing.io, bytes, 0);
    const image = switch (pin(path)) {
        .failure => return error.TestUnexpectedResult,
        .image => |value| value,
    };
    defer _ = c.close(image.fd);
    const pinned_flags = c.fcntl(image.fd, c.F.GETFD);
    try testing.expect(pinned_flags >= 0 and pinned_flags & 1 != 0);
    try tmp.dir.rename("image", tmp.dir, "original", testing.io);
    const replacement = try tmp.dir.createFile(testing.io, "image", .{ .read = true });
    defer replacement.close(testing.io);
    try replacement.writePositionalAll(testing.io, bytes, 0);
    const fd = switch (reopen(image)) {
        .failure => return error.TestUnexpectedResult,
        .fd => |value| value,
    };
    const reopened_flags = c.fcntl(fd, c.F.GETFD);
    try testing.expect(reopened_flags >= 0 and reopened_flags & 1 != 0);
    _ = c.close(fd);
    try testing.expect(writePinned(testing.io, image) == null);
    try testing.expectEqual(@as(u64, bytes.len), (try original.stat(testing.io)).size);
    try testing.expectEqual(bytes.len, try original.readPositionalAll(testing.io, bytes, 0));
    try expectLayout(bytes, page);
    try testing.expectEqual(@as(u64, bytes.len), (try replacement.stat(testing.io)).size);
    try testing.expectEqual(bytes.len, try replacement.readPositionalAll(testing.io, bytes, 0));
    for (bytes, 0..) |byte, i| try testing.expectEqual(initialByte(i), byte);
}

test "ordinary path rejection does not create missing files or open directories for writing" {
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDir(testing.io, "directory", .default_dir);
    const directory = try fixturePath(tmp, "directory");
    defer testing.allocator.free(directory);
    const failure = initialize(testing.io, directory).?;
    try testing.expect(failure == .message);
    try testing.expectEqualStrings(not_regular, failure.message);
    const missing = try fixturePath(tmp, "missing");
    defer testing.allocator.free(missing);
    const missing_failure = initialize(testing.io, missing).?;
    try testing.expect(missing_failure == .errno and missing_failure.errno == .NOENT);
    try testing.expectError(error.FileNotFound, tmp.dir.openFile(testing.io, "missing", .{}));
    const embedded_nul: [:0]const u8 = "missing\x00ordinary";
    const nul_failure = initialize(testing.io, embedded_nul).?;
    try testing.expect(nul_failure == .errno and nul_failure.errno == .INVAL);
}

test "ordinary symlink pins its regular target but never promotes a directory" {
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const bytes = try testing.allocator.alloc(u8, 10 * std.heap.pageSize());
    defer testing.allocator.free(bytes);
    for (bytes, 0..) |*byte, i| byte.* = initialByte(i);
    const file = try tmp.dir.createFile(testing.io, "image", .{ .read = true });
    defer file.close(testing.io);
    try file.writePositionalAll(testing.io, bytes, 0);
    try tmp.dir.symLink(testing.io, "image", "alias", .{});
    const alias = try fixturePath(tmp, "alias");
    defer testing.allocator.free(alias);
    try testing.expect(initialize(testing.io, alias) == null);
    try testing.expectEqual(bytes.len, try file.readPositionalAll(testing.io, bytes, 0));
    try expectLayout(bytes, std.heap.pageSize());
    try tmp.dir.createDir(testing.io, "directory", .default_dir);
    try tmp.dir.symLink(testing.io, "directory", "dir-link", .{ .is_directory = true });
    const dir_link = try fixturePath(tmp, "dir-link");
    defer testing.allocator.free(dir_link);
    const failure = initialize(testing.io, dir_link).?;
    try testing.expect(failure == .message);
    try testing.expectEqualStrings(not_regular, failure.message);
}

test "actual private image growth after pin is refused before any header write" {
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    const page = std.heap.pageSize();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try fixturePath(tmp, "image");
    defer testing.allocator.free(path);
    const bytes = try testing.allocator.alloc(u8, 10 * page + 1);
    defer testing.allocator.free(bytes);
    for (bytes, 0..) |*byte, i| byte.* = initialByte(i);
    const file = try tmp.dir.createFile(testing.io, "image", .{ .read = true });
    defer file.close(testing.io);
    try file.writePositionalAll(testing.io, bytes[0 .. bytes.len - 1], 0);
    const image = switch (pin(path)) {
        .failure => return error.TestUnexpectedResult,
        .image => |value| value,
    };
    defer _ = c.close(image.fd);
    // The private test owner appends one byte. The adapter must observe
    // changed geometry and not write even the first prefix patch.
    try file.writePositionalAll(testing.io, bytes[bytes.len - 1 ..], bytes.len - 1);
    const failure = writePinned(testing.io, image).?;
    try testing.expect(failure == .message);
    try testing.expectEqualStrings(image_changed, failure.message);
    try testing.expectEqual(@as(u64, bytes.len), (try file.stat(testing.io)).size);
    try testing.expectEqual(bytes.len, try file.readPositionalAll(testing.io, bytes, 0));
    for (bytes, 0..) |byte, i| try testing.expectEqual(initialByte(i), byte);
}
