//! Acceptance tests for descriptor-based metadata. Every operation starts from
//! a descriptor obtained through the confined Root, so the inode is the one
//! the rooted layer admitted. Origins of the ported cases are recorded in the
//! test names.
const std = @import("std");
const builtin = @import("builtin");
const rootfs = @import("rootfs");
const testing = std.testing;
const Io = std.Io;

const Root = rootfs.Root;
const xattr = rootfs.xattr;
const acl = rootfs.acl;
const sparse = rootfs.sparse;
const preservation = rootfs.preservation;

const Fixture = struct {
    tmp: std.testing.TmpDir,
    root: Root,
    path: []u8,

    fn deinit(f: *Fixture, alloc: std.mem.Allocator) void {
        f.root.close();
        alloc.free(f.path);
        f.tmp.cleanup();
    }
};

fn fixture(alloc: std.mem.Allocator) !Fixture {
    var tmp = std.testing.tmpDir(.{});
    const rel = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer alloc.free(rel);
    const resolved = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, rel, alloc);
    defer alloc.free(resolved);
    const abs = try alloc.dupe(u8, resolved);
    return .{ .tmp = tmp, .root = try Root.open(abs), .path = abs };
}

fn unsupported(err: anyerror) bool {
    return switch (err) {
        error.Unsupported, error.Permission, error.ReadOnly, error.InvalidName, error.Io => true,
        else => false,
    };
}

test "descriptor xattr addresses the checked inode and not its path" {
    const alloc = testing.allocator;
    const io = testing.io;
    var dir = try fixture(alloc);
    defer dir.deinit(alloc);
    try dir.root.write(io, "inode", "original", 0o600);

    var file = try dir.root.openFile("inode");
    defer file.close(io);
    const target = xattr.Target.fromFd(file.handle);
    xattr.set(target, "user.inode-proof", "bound", .upsert, .{}) catch |err| {
        if (unsupported(err)) return;
        return err;
    };
    const before = try xattr.get(alloc, target, "user.inode-proof", .{});
    defer alloc.free(before);
    try std.testing.expectEqualStrings("bound", before);

    try dir.root.rename(io, "inode", "moved", true);
    const after = try xattr.get(alloc, target, "user.inode-proof", .{});
    defer alloc.free(after);
    try std.testing.expectEqualStrings("bound", after);
    try std.testing.expectError(error.FileNotFound, dir.root.stat(io, "inode"));

    xattr.set(target, "user.inode-proof", "still-bound", .upsert, .{}) catch |err| {
        if (unsupported(err)) return;
        return err;
    };
    var moved = try dir.root.openFile("moved");
    defer moved.close(io);
    const through_path = try xattr.get(alloc, xattr.Target.fromFd(moved.handle), "user.inode-proof", .{});
    defer alloc.free(through_path);
    try std.testing.expectEqualStrings("still-bound", through_path);
}

test "fs_xattr round trip: binary, empty, strict modes and listings" {
    const alloc = testing.allocator;
    const io = testing.io;
    var dir = try fixture(alloc);
    defer dir.deinit(alloc);
    try dir.root.write(io, "file", "content", 0o600);
    var file = try dir.root.openFile("file");
    defer file.close(io);
    const target = xattr.Target.fromFd(file.handle);
    const payload = [_]u8{ 'h', 'e', 'a', 'd', 0, 0, 0, 0xff, 't', 'a', 'i', 'l' };

    xattr.set(target, "user.xsh-test", &payload, .create, .{}) catch |err| {
        if (unsupported(err)) return;
        return err;
    };
    try std.testing.expectError(error.PathAlreadyExists, xattr.set(target, "user.xsh-test", "other", .create, .{}));
    const first = try xattr.get(alloc, target, "user.xsh-test", .{});
    defer alloc.free(first);
    try std.testing.expectEqualSlices(u8, &payload, first);

    try xattr.set(target, "user.xsh-second", "second", .upsert, .{});
    try xattr.set(target, "user.xsh-third", "third", .upsert, .{});
    var listed = try xattr.list(alloc, target, .{});
    defer listed.deinit(alloc);
    try std.testing.expect(listed.count >= 3);
    var seen_second = false;
    var seen_test = false;
    var seen_third = false;
    var it = listed.iterator();
    while (it.next()) |name| {
        if (std.mem.eql(u8, name, "user.xsh-second")) seen_second = true;
        if (std.mem.eql(u8, name, "user.xsh-test")) seen_test = true;
        if (std.mem.eql(u8, name, "user.xsh-third")) seen_third = true;
    }
    try std.testing.expect(seen_second and seen_test and seen_third);

    try xattr.set(target, "user.xsh-test", "", .replace, .{});
    const empty = try xattr.get(alloc, target, "user.xsh-test", .{});
    defer alloc.free(empty);
    try std.testing.expectEqual(@as(usize, 0), empty.len);
    try xattr.remove(target, "user.xsh-test", .{});
    try std.testing.expectError(error.Missing, xattr.get(alloc, target, "user.xsh-test", .{}));
    try std.testing.expectError(error.Missing, xattr.remove(target, "user.xsh-test", .{}));
    try std.testing.expectError(error.Missing, xattr.set(target, "user.xsh-test", "x", .replace, .{}));
    const unchanged = try dir.root.readAlloc(io, alloc, "file", 1024);
    defer alloc.free(unchanged);
    try std.testing.expectEqualStrings("content", unchanged);
}

test "fs_xattr errors: invalid names, invalid modes and missing paths" {
    const alloc = testing.allocator;
    const io = testing.io;
    var dir = try fixture(alloc);
    defer dir.deinit(alloc);
    try dir.root.write(io, "file", "content", 0o600);
    var file = try dir.root.openFile("file");
    defer file.close(io);
    const target = xattr.Target.fromFd(file.handle);
    try std.testing.expectError(error.InvalidName, xattr.set(target, "user.xsh\x00test", "data", .upsert, .{}));
    try std.testing.expectError(error.InvalidName, xattr.get(alloc, target, "user.xsh\x00test", .{}));
    try std.testing.expectError(error.InvalidName, xattr.remove(target, "user.xsh\x00test", .{}));
    const missing = dir.root.openFile("missing") catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    missing.close(io);
}

test "fs_xattr follow control keeps symlink and target attributes separate" {
    const alloc = testing.allocator;
    const io = testing.io;
    var dir = try fixture(alloc);
    defer dir.deinit(alloc);
    try dir.root.write(io, "target", "content", 0o600);
    try dir.root.symLink(io, "target", "link");

    var target_file = try dir.root.openFile("target");
    defer target_file.close(io);
    const followed = xattr.Target.fromFd(target_file.handle);
    xattr.set(followed, "user.xsh-follow", "target", .upsert, .{}) catch |err| {
        if (unsupported(err)) return;
        return err;
    };
    const from_target = try xattr.get(alloc, followed, "user.xsh-follow", .{});
    defer alloc.free(from_target);
    try std.testing.expectEqualStrings("target", from_target);

    const scoped = try dir.root.parent(io, "link", true);
    defer scoped.close(io);
    var link_target = try xattr.Target.fromLink(alloc, scoped.dir.handle, "link");
    defer link_target.deinit(alloc);
    const on_link = xattr.get(alloc, link_target, "user.xsh-follow", .{}) catch |err| switch (err) {
        error.Missing => null,
        else => if (unsupported(err)) return else return err,
    };
    if (on_link) |value| {
        defer alloc.free(value);
        try std.testing.expectEqualStrings("target", value);
    }
    xattr.set(link_target, "user.xsh-follow", "link", .upsert, .{}) catch |err| {
        if (unsupported(err)) return;
        return err;
    };
    const on_link_after = try xattr.get(alloc, link_target, "user.xsh-follow", .{});
    defer alloc.free(on_link_after);
    try std.testing.expectEqualStrings("link", on_link_after);
    const still_target = try xattr.get(alloc, followed, "user.xsh-follow", .{});
    defer alloc.free(still_target);
    try std.testing.expectEqualStrings("target", still_target);
}

const acl_fixture = [_]u8{
    2, 0, 0, 0,
    1, 0, 7, 0, 255, 255, 255, 255,
    2, 0, 4, 0, 123, 0, 0, 0,
    4, 0, 5, 0, 255, 255, 255, 255,
    16, 0, 5, 0, 255, 255, 255, 255,
    32, 0, 0, 0, 255, 255, 255, 255,
};

test "metadata ACL readback matches the Linux POSIX ACL fixture" {
    if (builtin.os.tag != .linux) return;
    const alloc = testing.allocator;
    const io = testing.io;
    var dir = try fixture(alloc);
    defer dir.deinit(alloc);
    try dir.root.write(io, "source", "payload", 0o600);
    var source = try dir.root.openFile("source");
    defer source.close(io);
    const source_target = xattr.Target.fromFd(source.handle);
    xattr.set(source_target, "system.posix_acl_access", &acl_fixture, .upsert, .{}) catch |err| {
        if (unsupported(err)) return;
        return err;
    };

    const captured = try acl.capture(alloc, source.handle);
    defer preservation.deinit(alloc, captured);
    const native = captured.native_acl orelse return error.MissingNativeAcl;
    const decoded = try acl.decodeLinux(native.bytes);
    try std.testing.expectEqualSlices(u8, &acl_fixture, decoded.access);

    try dir.root.write(io, "destination", "other", 0o600);
    var destination = try dir.root.openFile("destination");
    defer destination.close(io);
    try acl.restore(alloc, destination.handle, captured);
    const after = try acl.capture(alloc, destination.handle);
    defer preservation.deinit(alloc, after);
    const restored = after.native_acl orelse return error.MissingNativeAcl;
    try std.testing.expectEqualSlices(u8, native.bytes, restored.bytes);
}

test "metadata ACL readback matches a macOS native ACE" {
    if (builtin.os.tag != .macos) return;
    const alloc = testing.allocator;
    const io = testing.io;
    const darwin = struct {
        extern "c" fn acl_from_text(text: [*:0]const u8) ?*anyopaque;
        extern "c" fn acl_set_fd_np(fd: std.posix.fd_t, acl: *anyopaque, kind: c_int) c_int;
        extern "c" fn acl_free(acl: *anyopaque) c_int;
    };
    const text = "!#acl 1\nuser:FFFFEEEE-DDDD-CCCC-BBBB-AAAA00000000:root:0:allow:read\n";
    const native = darwin.acl_from_text(text) orelse return error.InvalidAclFixture;
    defer _ = darwin.acl_free(native);

    var dir = try fixture(alloc);
    defer dir.deinit(alloc);
    var source = try dir.root.createFile("source", true, 0o600);
    defer source.close(io);
    if (darwin.acl_set_fd_np(source.handle, native, 0x100) != 0) return;
    const captured = try acl.capture(alloc, source.handle);
    defer preservation.deinit(alloc, captured);
    const recorded = captured.native_acl orelse return error.MissingNativeAcl;
    try std.testing.expect(recorded.origin == .macos);
    try std.testing.expect(std.mem.indexOf(u8, recorded.bytes, "allow:read") != null);

    var destination = try dir.root.createFile("destination", true, 0o600);
    defer destination.close(io);
    try acl.restore(alloc, destination.handle, captured);
    const after = try acl.capture(alloc, destination.handle);
    defer preservation.deinit(alloc, after);
    const restored = after.native_acl orelse return error.MissingNativeAcl;
    try std.testing.expectEqualSlices(u8, recorded.bytes, restored.bytes);
}

test "metadata ACL readback on a POSIX ACL filesystem named by BPOZ_ACL_DIR" {
    if (builtin.os.tag != .linux) return;
    const alloc = testing.allocator;
    const io = testing.io;
    const getenv = struct {
        extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
    }.getenv;
    const base_z = getenv("BPOZ_ACL_DIR") orelse return;
    const base = std.mem.span(base_z);
    var root = try Root.open(base);
    defer root.close();

    var entropy: [8]u8 = undefined;
    io.random(&entropy);
    const hex = std.fmt.bytesToHex(entropy, .lower);
    const source_name = try std.fmt.allocPrint(alloc, "bpoz-acl-{s}", .{&hex});
    defer alloc.free(source_name);
    const dest_name = try std.fmt.allocPrint(alloc, "{s}-dest", .{source_name});
    defer alloc.free(dest_name);
    defer root.unlink(io, source_name) catch {};
    defer root.unlink(io, dest_name) catch {};

    try root.write(io, source_name, "payload", 0o600);
    var source = try root.openFile(source_name);
    defer source.close(io);
    try xattr.set(xattr.Target.fromFd(source.handle), "system.posix_acl_access", &acl_fixture, .upsert, .{});
    const captured = try acl.capture(alloc, source.handle);
    defer preservation.deinit(alloc, captured);
    const native = captured.native_acl orelse return error.MissingNativeAcl;
    try std.testing.expectEqualSlices(u8, &acl_fixture, (try acl.decodeLinux(native.bytes)).access);

    try root.write(io, dest_name, "stale", 0o600);
    var destination = try root.openFile(dest_name);
    defer destination.close(io);
    try acl.restore(alloc, destination.handle, captured);
    const after = try acl.capture(alloc, destination.handle);
    defer preservation.deinit(alloc, after);
    try std.testing.expectEqualSlices(u8, native.bytes, after.native_acl.?.bytes);
}

test "metadata preservation copies xattrs, ACL, mode and timestamps" {
    const alloc = testing.allocator;
    const io = testing.io;
    var dir = try fixture(alloc);
    defer dir.deinit(alloc);
    try dir.root.write(io, "source", "metadata payload", 0o600);
    var source = try dir.root.openFile("source");
    defer source.close(io);
    const target = xattr.Target.fromFd(source.handle);
    xattr.set(target, "user.ish-fs-preservation", "source value", .upsert, .{}) catch |err| {
        if (unsupported(err)) return;
        return err;
    };
    if (builtin.os.tag == .linux) {
        xattr.set(target, "system.posix_acl_access", &acl_fixture, .upsert, .{}) catch |err| {
            if (!unsupported(err)) return err;
        };
    }
    try source.setPermissions(io, .fromMode(0o4750));
    const stamp: Io.Timestamp = .{ .nanoseconds = 1_700_000_100_000_000_000 };
    try source.setTimestamps(io, .{ .access_timestamp = .{ .new = stamp }, .modify_timestamp = .{ .new = stamp } });

    const captured = try preservation.capture(alloc, io, source.handle);
    defer preservation.deinit(alloc, captured);
    try dir.root.write(io, "destination", "stale", 0o600);
    var destination = try dir.root.openFile("destination");
    defer destination.close(io);
    xattr.set(xattr.Target.fromFd(destination.handle), "user.ish-fs-stale", "remove-this", .upsert, .{}) catch |err| {
        if (!unsupported(err)) return err;
    };
    try preservation.apply(alloc, io, destination.handle, captured, .copy, .{});

    const after = try preservation.capture(alloc, io, destination.handle);
    defer preservation.deinit(alloc, after);
    try std.testing.expectEqual(captured.mode & 0o7777, after.mode & 0o7777);
    try std.testing.expectEqual(captured.times.mtime.?, after.times.mtime.?);
    try std.testing.expectEqual(captured.times.atime.?, after.times.atime.?);
    var found = false;
    for (after.xattrs) |item| {
        if (std.mem.eql(u8, item.name, "user.ish-fs-preservation"))
            try std.testing.expectEqualStrings("source value", item.value);
        if (std.mem.eql(u8, item.name, "user.ish-fs-stale")) return error.StaleAttributeSurvived;
        if (std.mem.eql(u8, item.name, "user.ish-fs-preservation")) found = true;
    }
    try std.testing.expect(found);
}

test "sparse extent holes survive a descriptor copy on this filesystem" {
    const alloc = testing.allocator;
    const io = testing.io;
    const size: u64 = 1024 * 1024;
    var dir = try fixture(alloc);
    defer dir.deinit(alloc);
    try dir.root.write(io, "source", "", 0o600);
    var writer = try dir.root.createFile("source", true, 0o600);
    const dense = try alloc.alloc(u8, @intCast(size));
    defer alloc.free(dense);
    @memset(dense, 0xa5);
    try writer.writePositionalAll(io, dense, 0);
    try writer.writePositionalAll(io, "head", 0);
    try writer.writePositionalAll(io, "tail", size - 4);
    try sparse.punch(writer.handle, &.{.{ .offset = 4096, .length = 16384 }});
    writer.close(io);
    var source = try dir.root.openFile("source");
    defer source.close(io);

    const holes = try sparse.capture(alloc, source.handle, size);
    defer alloc.free(@constCast(holes));
    try std.testing.expect(holes.len >= 1);

    var destination = try dir.root.createFile("destination", true, 0o600);
    defer destination.close(io);
    _ = try preservation.copy(alloc, io, source.handle, destination.handle, .{});
    const dest_holes = try sparse.capture(alloc, destination.handle, size);
    defer alloc.free(@constCast(dest_holes));
    try std.testing.expect(dest_holes.len >= 1);

    var verify_dest = try dir.root.openFile("destination");
    defer verify_dest.close(io);
    var source_bytes: [1024 * 1024]u8 = undefined;
    var dest_bytes: [1024 * 1024]u8 = undefined;
    const source_read = try source.readPositionalAll(io, &source_bytes, 0);
    const dest_read = try verify_dest.readPositionalAll(io, &dest_bytes, 0);
    try std.testing.expectEqual(source_read, dest_read);
    try std.testing.expectEqualSlices(u8, source_bytes[0..source_read], dest_bytes[0..dest_read]);
}

test "timestamp preservation keeps nanoseconds and dates past 2038" {
    const alloc = testing.allocator;
    const io = testing.io;
    var dir = try fixture(alloc);
    defer dir.deinit(alloc);
    try dir.root.write(io, "source", "x", 0o600);
    try dir.root.write(io, "destination", "y", 0o600);
    var source = try dir.root.openFile("source");
    defer source.close(io);
    var destination = try dir.root.openFile("destination");
    defer destination.close(io);
    const stamps = [_]i96{
        4_102_444_800_123_456_789, // 2100-01-01T00:00:00.123456789Z
        2_147_483_648_000_000_001, // one second past the signed 32-bit limit, plus 1 ns
        1_713_037_251_360_000_000, // whole milliseconds
    };
    for (stamps) |nanoseconds| {
        const stamp: Io.Timestamp = .{ .nanoseconds = nanoseconds };
        try source.setTimestamps(io, .{ .access_timestamp = .{ .new = stamp }, .modify_timestamp = .{ .new = stamp } });
        const captured = try preservation.capture(alloc, io, source.handle);
        defer preservation.deinit(alloc, captured);
        try preservation.apply(alloc, io, destination.handle, captured, .copy, .{});
        const after = try preservation.capture(alloc, io, destination.handle);
        defer preservation.deinit(alloc, after);
        try std.testing.expectEqual(captured.times.mtime.?, after.times.mtime.?);
        try std.testing.expectEqual(captured.times.atime.?, after.times.atime.?);
        const mtime = after.times.mtime.?;
        try std.testing.expectEqual(nanoseconds, @as(i96, mtime.sec) * std.time.ns_per_s + mtime.nsec);
    }
}

/// A POSIX ACL with an owner, a named user, a group, a mask and everyone.
const named_acl = "\x02\x00\x00\x00" ++
    "\x01\x00\x06\x00\xff\xff\xff\xff" ++ "\x02\x00\x04\x00\x7b\x00\x00\x00" ++
    "\x04\x00\x04\x00\xff\xff\xff\xff" ++ "\x10\x00\x04\x00\xff\xff\xff\xff" ++
    "\x20\x00\x00\x00\xff\xff\xff\xff";

test "portable ACLs and captures free only what they made when memory runs out" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(gpa: std.mem.Allocator) !void {
            const aces = try acl.portableLinux(gpa, named_acl);
            defer rootfs.metadata.freeAces(gpa, @constCast(aces));
            try testing.expectEqualStrings("123", aces[1].name);
        }
    }.run, .{});

    var dir = try fixture(testing.allocator);
    defer dir.deinit(testing.allocator);
    try dir.root.write(testing.io, "file", "bytes", 0o600);
    var file = try dir.root.openFile("file");
    defer file.close(testing.io);
    if (builtin.os.tag == .linux) {
        // A portable ACL is encoded before it is set, whatever the filesystem says to it.
        const aces = try acl.portableLinux(testing.allocator, named_acl);
        defer rootfs.metadata.freeAces(testing.allocator, @constCast(aces));
        acl.restore(testing.allocator, file.handle, .{ .aces = aces }) catch |err| if (!unsupported(err)) return err;
    }
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(gpa: std.mem.Allocator, fd: std.posix.fd_t) !void {
            preservation.deinit(gpa, try preservation.capture(gpa, testing.io, fd));
        }
    }.run, .{file.handle});
}

test "canonical metadata is one allocation a list, freed when a later field is refused" {
    const metadata = rootfs.metadata;
    const xattrs = [_]metadata.Xattr{.{ .name = "a", .value = "1" }};
    const aces = [_]metadata.Ace{.{ .tag = .owner, .read = true }};
    const touching = [_]metadata.Hole{ .{ .offset = 0, .length = 4 }, .{ .offset = 4, .length = 4 } };

    const merged = try metadata.canonicalize(testing.allocator, .{ .holes = &touching }, .{});
    defer testing.allocator.free(merged.holes);
    try testing.expectEqual(@as(usize, 1), merged.holes.len);

    const good: metadata.Metadata = .{ .xattrs = &xattrs, .aces = &aces, .holes = &touching };
    var bad = good;
    bad.times.mtime = .{ .nsec = 1_000_000_000 };
    try testing.expectError(error.InvalidNsec, metadata.canonicalize(testing.allocator, bad, .{}));
    bad = good;
    bad.xattrs = &.{ xattrs[0], xattrs[0] };
    try testing.expectError(error.DuplicateXattr, metadata.canonicalize(testing.allocator, bad, .{}));
    bad = good;
    bad.aces = &.{ aces[0], aces[0] };
    try testing.expectError(error.DuplicateAce, metadata.canonicalize(testing.allocator, bad, .{}));
    bad = good;
    bad.holes = &.{.{ .offset = 0, .length = 0 }};
    try testing.expectError(error.ZeroLengthHole, metadata.canonicalize(testing.allocator, bad, .{}));
}
