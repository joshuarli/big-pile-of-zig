//! Linux live block discovery. Snapshot membership and exact acquisition errno
//! once, then let the system library reopen each saved raw path on pull.
const std = @import("std");
const builtin = @import("builtin");
const discovery = @import("sys").linux.block_discovery;
const source = @import("source.zig");

pub const Snapshot = discovery.Snapshot;
pub const Device = discovery.Device;
pub const OpenResult = union(enum) { snapshot: Snapshot, errno: std.posix.E };

pub fn open(alloc: std.mem.Allocator, root: [:0]const u8) error{OutOfMemory}!OpenResult {
    if (comptime builtin.os.tag != .linux) return .{ .errno = .NOSYS };
    if (std.mem.findScalar(u8, root, 0) != null) return .{ .errno = .INVAL };
    const handle = std.c.opendir(root) orelse return .{ .errno = std.posix.errno(-1) };
    defer _ = std.c.closedir(handle);
    var snapshot: Snapshot = .{};
    var keep = false;
    defer if (!keep) snapshot.deinit(alloc);
    while (true) {
        std.c._errno().* = 0;
        const entry = std.c.readdir(handle) orelse {
            const code: std.posix.E = @fromBackingInt(@intCast(std.c._errno().*));
            if (code != .SUCCESS) return .{ .errno = code };
            break;
        };
        const name = std.mem.sliceTo(&entry.name, 0);
        if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
        try snapshot.appendName(alloc, root, name, source.lossyUtf8);
    }
    snapshot.sort();
    keep = true;
    return .{ .snapshot = snapshot };
}

pub fn next(snapshot: *Snapshot, alloc: std.mem.Allocator, io: std.Io) discovery.PullError!?Device {
    return snapshot.next(alloc, io, source.lossyUtf8);
}

const testing = std.testing;

fn fixtureRoot(tmp: std.testing.TmpDir) error{OutOfMemory}![:0]u8 {
    return std.Io.Dir.path.joinZ(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
}

fn writeFixture(dir: std.Io.Dir, path: []const u8, bytes: []const u8) !void {
    try dir.writeFile(testing.io, .{ .sub_path = path, .data = bytes });
}

test "block device stream snapshots only sorted membership; attributes and partitions are live" {
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try fixtureRoot(tmp);
    defer testing.allocator.free(root);
    try tmp.dir.createDirPath(testing.io, "zeta/queue");
    try tmp.dir.createDirPath(testing.io, "b\xff/queue");
    try tmp.dir.createDirPath(testing.io, "alpha/queue");
    try writeFixture(tmp.dir, "alpha/size", "1\n");
    try writeFixture(tmp.dir, "b\xff/size", "2\n");
    try writeFixture(tmp.dir, "zeta/size", "3\n");
    var opened = try open(testing.allocator, root);
    try testing.expect(opened == .snapshot);
    defer opened.snapshot.deinit(testing.allocator);

    // All changes are in this owned fixture, never in real sysfs.
    try writeFixture(tmp.dir, "alpha/size", "\xc2\xa0+17\xe3\x80\x80");
    try writeFixture(tmp.dir, "alpha/queue/logical_block_size", "4096\n");
    try writeFixture(tmp.dir, "alpha/removable", "-1\n");
    try writeFixture(tmp.dir, "alpha/queue/rotational", "0\n");
    try tmp.dir.createDirPath(testing.io, "alpha/p2");
    try tmp.dir.createDirPath(testing.io, "alpha/p10");
    try tmp.dir.createDirPath(testing.io, "alpha/part\xe2\x82");
    try writeFixture(tmp.dir, "alpha/p2/partition", "1\n");
    try writeFixture(tmp.dir, "alpha/p10/partition", "1\n");
    try writeFixture(tmp.dir, "alpha/part\xe2\x82/partition", "1\n");
    try tmp.dir.createDirPath(testing.io, "late/queue");
    try writeFixture(tmp.dir, "late/size", "99\n");
    const alpha = (try next(&opened.snapshot, testing.allocator, testing.io)).?;
    defer alpha.deinit(testing.allocator);
    try testing.expectEqualStrings("alpha", alpha.name);
    try testing.expectEqualStrings("/dev/alpha", alpha.path);
    try testing.expectEqual(@as(i64, 17), alpha.sectors);
    try testing.expectEqual(@as(i64, 4096), alpha.sector_size);
    try testing.expectEqual(@as(i64, 69632), alpha.size);
    try testing.expect(alpha.removable and !alpha.rotational and alpha.partitioned);
    try testing.expectEqual(@as(usize, 3), alpha.partitions.len);
    try testing.expectEqualStrings("/dev/p10", alpha.partitions[0]);
    try testing.expectEqualStrings("/dev/p2", alpha.partitions[1]);
    try testing.expectEqualStrings("/dev/part\xef\xbf\xbd", alpha.partitions[2]);

    // Replace a captured raw name between pulls. The reference saves paths,
    // not open directory descriptors. Its lossy display must not be used for IO.
    try tmp.dir.deleteTree(testing.io, "b\xff");
    try tmp.dir.createDirPath(testing.io, "b\xff/queue");
    try writeFixture(tmp.dir, "b\xff/size", "33\n");
    try writeFixture(tmp.dir, "b\xff/queue/logical_block_size", "\xff");
    try writeFixture(tmp.dir, "b\xff/queue/rotational", "4\n");
    try tmp.dir.deleteTree(testing.io, "zeta");
    const beta = (try next(&opened.snapshot, testing.allocator, testing.io)).?;
    defer beta.deinit(testing.allocator);
    try testing.expectEqualStrings("b\xef\xbf\xbd", beta.name);
    try testing.expectEqualStrings("/dev/b\xef\xbf\xbd", beta.path);
    try testing.expectEqual(@as(i64, 33), beta.sectors);
    try testing.expectEqual(@as(i64, 512), beta.sector_size);
    try testing.expectEqual(@as(i64, 16896), beta.size);
    try testing.expect(!beta.removable and beta.rotational and !beta.partitioned);
    const zeta = (try next(&opened.snapshot, testing.allocator, testing.io)).?;
    defer zeta.deinit(testing.allocator);
    try testing.expectEqualStrings("zeta", zeta.name);
    try testing.expectEqual(@as(i64, 0), zeta.sectors);
    try testing.expectEqual(@as(i64, 512), zeta.sector_size);
    try testing.expectEqual(@as(i64, 0), zeta.size);
    try testing.expect(!zeta.removable and !zeta.rotational and !zeta.partitioned);
    try testing.expect((try next(&opened.snapshot, testing.allocator, testing.io)) == null);
    try testing.expect((try next(&opened.snapshot, testing.allocator, testing.io)) == null);
    opened.snapshot.close(testing.allocator);
    try testing.expect((try next(&opened.snapshot, testing.allocator, testing.io)) == null);
    // Returned values remain valid after snapshot closes.
    try testing.expectEqualStrings("/dev/alpha", alpha.path);
}

test "block device acquisition preserves missing, not-directory, symlink-loop errno" {
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try fixtureRoot(tmp);
    defer testing.allocator.free(root);
    const missing = try std.Io.Dir.path.joinZ(testing.allocator, &.{ root, "missing" });
    defer testing.allocator.free(missing);
    try testing.expectEqual(std.posix.E.NOENT, (try open(testing.allocator, missing)).errno);
    try writeFixture(tmp.dir, "file", "not a directory");
    const file = try std.Io.Dir.path.joinZ(testing.allocator, &.{ root, "file" });
    defer testing.allocator.free(file);
    try testing.expectEqual(std.posix.E.NOTDIR, (try open(testing.allocator, file)).errno);
    const loop = try std.Io.Dir.path.joinZ(testing.allocator, &.{ root, "loop" });
    defer testing.allocator.free(loop);
    try testing.expectEqual(@as(c_int, 0), std.c.symlink("loop", loop));
    try testing.expectEqual(std.posix.E.LOOP, (try open(testing.allocator, loop)).errno);
}

fn exerciseAllocations(alloc: std.mem.Allocator, root: [:0]const u8) !void {
    var result = try open(alloc, root);
    if (result != .snapshot) return error.TestUnexpectedResult;
    defer result.snapshot.deinit(alloc);
    while (try next(&result.snapshot, alloc, testing.io)) |row| row.deinit(alloc);
}
test "block device acquisition and live pulls release every partial allocation" {
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try fixtureRoot(tmp);
    defer testing.allocator.free(root);
    try tmp.dir.createDirPath(testing.io, "a/queue");
    try tmp.dir.createDirPath(testing.io, "a/p\xff");
    try tmp.dir.createDirPath(testing.io, "b/queue");
    try writeFixture(tmp.dir, "a/size", "7");
    try writeFixture(tmp.dir, "a/queue/logical_block_size", "512");
    try writeFixture(tmp.dir, "a/p\xff/partition", "1");
    try testing.checkAllAllocationFailures(testing.allocator, exerciseAllocations, .{root});
}

test "closing a partially consumed device stream discards unread membership" {
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try fixtureRoot(tmp);
    defer testing.allocator.free(root);
    try tmp.dir.createDirPath(testing.io, "a");
    try tmp.dir.createDirPath(testing.io, "b");
    try writeFixture(tmp.dir, "a/size", "4");
    var result = try open(testing.allocator, root);
    try testing.expect(result == .snapshot);
    defer result.snapshot.deinit(testing.allocator);
    var failing = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = 0 });
    try testing.expectError(error.OutOfMemory, next(&result.snapshot, failing.allocator(), testing.io));
    const first = (try next(&result.snapshot, testing.allocator, testing.io)).?;
    defer first.deinit(testing.allocator);
    result.snapshot.close(testing.allocator);
    try tmp.dir.deleteTree(testing.io, "b");
    try testing.expect((try next(&result.snapshot, testing.allocator, testing.io)) == null);
    try testing.expectEqualStrings("a", first.name);
    try testing.expectEqual(@as(i64, 2048), first.size);
}
