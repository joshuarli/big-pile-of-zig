//! Read-only Linux block observations. Nonblocking open prevents an unread
//! FIFO from stalling before the descriptor type is checked.
const std = @import("std");
const builtin = @import("builtin");
const signatures = @import("sys").linux.device_signatures;
const blkid_tags = @import("sys").linux.blkid_tags;
const source = @import("source.zig");
pub const Failure = union(enum) { message: []const u8, errno: std.posix.E };
pub const Scan = union(enum) { matches: signatures.Matches, failure: Failure };
pub const Info = struct { logical_sector_bytes: i64, physical_sector_bytes: i64, read_only: bool, size_bytes: i64 };
pub const InfoResult = union(enum) { info: Info, failure: Failure };
const Opened = union(enum) { fd: std.c.fd_t, failure: Failure };

fn openReadOnly(path: [:0]const u8) Opened {
    if (std.mem.findScalar(u8, path, 0) != null) return .{ .failure = .{ .errno = .INVAL } };
    while (true) {
        const fd = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true, .NONBLOCK = true });
        const code = std.posix.errno(fd);
        if (code == .INTR) continue;
        return if (code == .SUCCESS) .{ .fd = fd } else .{ .failure = .{ .errno = code } };
    }
}

const Reader = struct {
    fd: std.c.fd_t,
    code: std.posix.E = .SUCCESS,
    pub fn readAt(self: *Reader, offset: u64, out: []u8) error{ReadFailure}!bool {
        var done: usize = 0;
        while (done < out.len) {
            const position = std.math.add(u64, offset, done) catch {
                self.code = .INVAL;
                return error.ReadFailure;
            };
            const signed = std.math.cast(i64, position) orelse {
                self.code = .INVAL;
                return error.ReadFailure;
            };
            const n = std.c.pread(self.fd, out[done..].ptr, out.len - done, signed);
            const code = std.posix.errno(n);
            if (code == .INTR) continue;
            if (code != .SUCCESS) {
                self.code = code;
                return error.ReadFailure;
            }
            if (n == 0) return false;
            done += @intCast(n);
        }
        return true;
    }
};

const BlockQueries = struct {
    fd: std.c.fd_t,
    fn size(self: BlockQueries, value: *u64) std.posix.E {
        return std.posix.errno(std.c.ioctl(self.fd, @bitCast(@as(u32, 0x80081272)), value));
    }
    fn logical(self: BlockQueries, value: *i32) std.posix.E {
        return std.posix.errno(std.c.ioctl(self.fd, 0x1268, value));
    }
    fn physical(self: BlockQueries, value: *u32) std.posix.E {
        return std.posix.errno(std.c.ioctl(self.fd, 0x127b, value));
    }
    fn readOnly(self: BlockQueries, value: *i32) std.posix.E {
        return std.posix.errno(std.c.ioctl(self.fd, 0x125e, value));
    }
};

/// The opened descriptor is the sole authority for type and size.
pub fn scan(path: [:0]const u8) Scan {
    if (comptime builtin.os.tag != .linux) return .{ .failure = .{ .errno = .NOSYS } };
    const fd = switch (openReadOnly(path)) {
        .fd => |fd| fd,
        .failure => |failure| return .{ .failure = failure },
    };
    defer _ = std.c.close(fd);
    var stat: std.os.linux.Statx = undefined;
    const mask: std.os.linux.STATX = .{ .TYPE = true, .SIZE = true };
    const stat_code = std.posix.errno(std.c.statx(fd, "", std.os.linux.AT.EMPTY_PATH, mask, &stat));
    if (stat_code != .SUCCESS) return .{ .failure = .{ .errno = stat_code } };
    const kind = stat.mode & std.c.S.IFMT;
    var size: u64 = 0;
    var sector: i32 = 512;
    if (kind == std.c.S.IFBLK) {
        const queries: BlockQueries = .{ .fd = fd };
        const size_code = queries.size(&size);
        if (size_code != .SUCCESS) return .{ .failure = .{ .errno = size_code } };
        const sector_code = queries.logical(&sector);
        if (sector_code != .SUCCESS) return .{ .failure = .{ .errno = sector_code } };
    } else if (kind == std.c.S.IFREG) {
        size = stat.size;
    } else return .{ .failure = .{ .message = "path must be a regular file or block device" } };
    if (sector < 512 or sector > 4096 or !std.math.isPowerOfTwo(@as(u32, @intCast(sector))))
        return .{ .failure = .{ .message = "invalid block-device sector size" } };
    var reader: Reader = .{ .fd = fd };
    const matches = signatures.scan(&reader, size, @intCast(sector)) catch |err| switch (err) {
        error.InvalidSectorSize => return .{ .failure = .{ .message = "invalid block-device sector size" } },
        error.ReadFailure => return .{ .failure = .{ .errno = reader.code } },
    };
    return .{ .matches = matches };
}

/// Four fixed read-only ABI queries; no script-supplied ioctl or mutation.
fn queryInfo(queries: anytype) InfoResult {
    var size: u64 = 0;
    var logical: i32 = 0;
    var physical: u32 = 0;
    var read_only: i32 = 0;
    const size_code = queries.size(&size);
    if (size_code != .SUCCESS) return .{ .failure = .{ .errno = size_code } };
    const logical_code = queries.logical(&logical);
    if (logical_code != .SUCCESS) return .{ .failure = .{ .errno = logical_code } };
    const physical_code = queries.physical(&physical);
    if (physical_code != .SUCCESS) return .{ .failure = .{ .errno = physical_code } };
    const ro_code = queries.readOnly(&read_only);
    if (ro_code != .SUCCESS) return .{ .failure = .{ .errno = ro_code } };
    if (logical <= 0 or physical == 0) return .{ .failure = .{ .message = "kernel returned an invalid sector size" } };
    return .{ .info = .{
        .logical_sector_bytes = logical,
        .physical_sector_bytes = physical,
        .read_only = read_only != 0,
        .size_bytes = std.math.cast(i64, size) orelse return .{ .failure = .{ .message = "kernel value exceeds the UInt range" } },
    } };
}
pub fn info(path: [:0]const u8) InfoResult {
    if (comptime builtin.os.tag != .linux) return .{ .failure = .{ .errno = .NOSYS } };
    const fd = switch (openReadOnly(path)) {
        .fd => |fd| fd,
        .failure => |failure| return .{ .failure = failure },
    };
    defer _ = std.c.close(fd);
    return queryInfo(BlockQueries{ .fd = fd });
}

pub const BlkidResult = union(enum) { info: blkid_tags.Info, failure: Failure };

pub fn blkid(alloc: std.mem.Allocator, path: [:0]const u8) error{OutOfMemory}!BlkidResult {
    if (comptime builtin.os.tag != .linux) return .{ .failure = .{ .errno = .NOSYS } };
    const fd = switch (openReadOnly(path)) {
        .fd => |fd| fd,
        .failure => |failure| return .{ .failure = failure },
    };
    defer _ = std.c.close(fd);
    var stat: std.os.linux.Statx = undefined;
    const mask: std.os.linux.STATX = .{ .TYPE = true, .SIZE = true };
    const stat_code = std.posix.errno(std.c.statx(fd, "", std.os.linux.AT.EMPTY_PATH, mask, &stat));
    if (stat_code != .SUCCESS) return .{ .failure = .{ .errno = stat_code } };
    const kind = stat.mode & std.c.S.IFMT;
    // Refuse streams/special files instead of reproducing Rust's potentially
    // blocking File::open behavior. Regular files and block devices use the
    // same metadata-length swap gate. Directories preserve Rust's read-error
    // behavior through its exact metadata/secondary-probe policy.
    if (kind != std.c.S.IFREG and kind != std.c.S.IFBLK and kind != std.c.S.IFDIR)
        return .{ .failure = .{ .message = "path must be a regular file or block device" } };
    var reader: Reader = .{ .fd = fd };
    var result = blkid_tags.filesystem(alloc, &reader, stat.size, std.heap.pageSize(), source.lossyUtf8) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.ReadFailure => return .{ .failure = .{ .errno = reader.code } },
        error.ShortSwapRead => return .{ .failure = .{ .message = "failed to fill whole buffer" } },
        error.InvalidPageSize => return .{ .failure = .{ .message = "invalid page size" } },
    };
    // The reference opens an independent descriptor for the table hint;
    // its open/read refusal does not discard already observed filesystem tags.
    switch (openReadOnly(path)) {
        .fd => |table_fd| {
            defer _ = std.c.close(table_fd);
            var table_reader: Reader = .{ .fd = table_fd };
            blkid_tags.partitionHint(&table_reader, &result);
        },
        .failure => {},
    }
    return .{ .info = result };
}

const testing = std.testing;
extern "c" fn mkfifo(path: [*:0]const u8, mode: std.c.mode_t) c_int;

test "block signature adapter owns regular files; short reads are not errors" {
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    const file = try tmp.dir.createFile(io, "owned.img", .{ .read = true, .exclusive = true });
    defer file.close(io);
    try file.setLength(io, 4096);
    try file.writePositionalAll(io, "XFSB", 0);
    try file.writePositionalAll(io, "\x53\xef", 1024 + 0x38);
    try file.writePositionalAll(io, "SWAPSPACE2", 4096 - 10);
    const path = try std.Io.Dir.path.joinZ(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "owned.img" });
    defer testing.allocator.free(path);
    const found = scan(path);
    try testing.expect(found == .matches);
    try testing.expectEqual(@as(usize, 3), found.matches.items().len);
    try testing.expectEqual(signatures.Format.xfs, found.matches.items()[0].format);
    try testing.expectEqual(signatures.Format.ext2, found.matches.items()[1].format);
    try testing.expectEqual(signatures.Format.swap, found.matches.items()[2].format);
    try testing.expectEqual(@as(u64, 4086), found.matches.items()[2].offset);
    var after: [10]u8 = undefined;
    try testing.expectEqual(@as(usize, 10), try file.readPositionalAll(io, &after, 4086));
    try testing.expectEqualStrings("SWAPSPACE2", &after);
    const block = info(path);
    try testing.expect(block == .failure);
    try testing.expectEqual(std.posix.E.NOTTY, block.failure.errno);
    const opened = openReadOnly(path);
    try testing.expect(opened == .fd);
    defer _ = std.c.close(opened.fd);
    var reader: Reader = .{ .fd = opened.fd };
    try testing.expect(!try reader.readAt(4090, &after));
    try testing.expect(try reader.readAt(4086, &after));
    try testing.expectEqualStrings("SWAPSPACE2", &after);
    const alias = try std.Io.Dir.path.joinZ(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "alias" });
    defer testing.allocator.free(alias);
    try testing.expectEqual(@as(c_int, 0), std.c.symlink("owned.img", alias));
    try testing.expectEqual(@as(usize, 3), scan(alias).matches.items().len);
    try testing.expectEqual(std.posix.E.NOTTY, info(alias).failure.errno);
}

test "block observations preserve missing, directory, unread FIFO and link-loop diagnostics" {
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.Io.Dir.path.joinZ(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer testing.allocator.free(dir);
    const missing = try std.Io.Dir.path.joinZ(testing.allocator, &.{ dir, "missing" });
    defer testing.allocator.free(missing);
    try testing.expectEqual(std.posix.E.NOENT, scan(missing).failure.errno);
    try testing.expectEqual(std.posix.E.NOENT, info(missing).failure.errno);
    try testing.expectEqualStrings("path must be a regular file or block device", scan(dir).failure.message);
    try testing.expectEqual(std.posix.E.NOTTY, info(dir).failure.errno);
    const fifo = try std.Io.Dir.path.joinZ(testing.allocator, &.{ dir, "owned.fifo" });
    defer testing.allocator.free(fifo);
    try testing.expectEqual(@as(c_int, 0), mkfifo(fifo, 0o600));
    try testing.expectEqualStrings("path must be a regular file or block device", scan(fifo).failure.message);
    try testing.expectEqual(std.posix.E.NOTTY, info(fifo).failure.errno);
    const loop = try std.Io.Dir.path.joinZ(testing.allocator, &.{ dir, "loop" });
    defer testing.allocator.free(loop);
    try testing.expectEqual(@as(c_int, 0), std.c.symlink("loop", loop));
    try testing.expectEqual(std.posix.E.LOOP, scan(loop).failure.errno);
    try testing.expectEqual(std.posix.E.LOOP, info(loop).failure.errno);
}

const FakeQueries = struct {
    count: usize = 0,
    stop: usize = 4,
    failed: std.posix.E = .IO,
    bytes: u64 = 123456,
    logical_bytes: i32 = 512,
    physical_bytes: u32 = 4096,
    read_only: i32 = 1,
    fn step(self: *FakeQueries, expected: usize) std.posix.E {
        std.debug.assert(self.count == expected);
        self.count += 1;
        return if (expected == self.stop) self.failed else .SUCCESS;
    }
    fn size(self: *FakeQueries, v: *u64) std.posix.E {
        v.* = self.bytes;
        return self.step(0);
    }
    fn logical(self: *FakeQueries, v: *i32) std.posix.E {
        v.* = self.logical_bytes;
        return self.step(1);
    }
    fn physical(self: *FakeQueries, v: *u32) std.posix.E {
        v.* = self.physical_bytes;
        return self.step(2);
    }
    fn readOnly(self: *FakeQueries, v: *i32) std.posix.E {
        v.* = self.read_only;
        return self.step(3);
    }
};
test "block geometry uses fixed read-only query order and first errno" {
    for (0..4) |stop| {
        var fake: FakeQueries = .{ .stop = stop };
        const result = queryInfo(&fake);
        try testing.expectEqual(stop + 1, fake.count);
        try testing.expectEqual(fake.failed, result.failure.errno);
    }
    var fake: FakeQueries = .{};
    const actual = queryInfo(&fake);
    try testing.expectEqual(@as(usize, 4), fake.count);
    try testing.expectEqual(Info{ .logical_sector_bytes = 512, .physical_sector_bytes = 4096, .size_bytes = 123456, .read_only = true }, actual.info);
    fake = .{ .logical_bytes = -1 };
    try testing.expectEqualStrings("kernel returned an invalid sector size", queryInfo(&fake).failure.message);
    fake = .{ .physical_bytes = 0, .bytes = std.math.maxInt(u64) };
    try testing.expectEqualStrings("kernel returned an invalid sector size", queryInfo(&fake).failure.message);
    fake = .{ .bytes = std.math.maxInt(u64) };
    try testing.expectEqualStrings("kernel value exceeds the UInt range", queryInfo(&fake).failure.message);
    fake = .{ .read_only = 0 };
    try testing.expect(!queryInfo(&fake).info.read_only);
}

test "blkid read-only private regular file preserves historical shallow hints" {
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    const file = try tmp.dir.createFile(io, "blkid.img", .{ .read = true, .exclusive = true });
    defer file.close(io);
    try file.setLength(io, 1024);
    try file.writePositionalAll(io, "XFSB", 0);
    const repeated: [16]u8 = @splat(0x11);
    try file.writePositionalAll(io, &repeated, 0x20);
    try file.writePositionalAll(io, "  label  \x00", 0x6c);
    try file.writePositionalAll(io, "\x55\xaa", 510);
    try file.writePositionalAll(io, "EFI PART", 512);
    try file.writePositionalAll(io, "\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0a\x0b\x0c\x0d\x0e\x0f\x10", 512 + 56);
    const path = try std.Io.Dir.path.joinZ(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "blkid.img" });
    defer testing.allocator.free(path);
    const actual = try blkid(testing.allocator, path);
    try testing.expect(actual == .info);
    try testing.expectEqual(blkid_tags.Format.xfs, actual.info.format);
    try testing.expectEqualStrings("11111111-1111-1111-1111-111111111111", actual.info.uuid.items());
    try testing.expectEqualStrings("  label", actual.info.label.items());
    try testing.expectEqual(blkid_tags.Table.gpt, actual.info.table);
    try testing.expectEqualStrings("04030201-0605-0807-090a-0b0c0d0e0f10", actual.info.partition_uuid.items());
    // A shallow tag query must not imply the strict signature scanner
    // authenticated this intentionally malformed GPT header.
    const strict = scan(path);
    try testing.expect(strict == .matches);
    for (strict.matches.items()) |item| try testing.expect(item.format != .gpt);
    const missing = try std.Io.Dir.path.joinZ(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "missing" });
    defer testing.allocator.free(missing);
    const absent = try blkid(testing.allocator, missing);
    try testing.expect(absent == .failure);
    try testing.expectEqual(std.posix.E.NOENT, absent.failure.errno);
}
