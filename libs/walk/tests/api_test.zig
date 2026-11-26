//! Behavioral checks for the XSH facade that do not need Git or the oracle.
const std = @import("std");
const builtin = @import("builtin");
const walk = @import("walk");
const rootfs = @import("rootfs");
const testing = std.testing;
const Io = std.Io;

const Fixture = struct {
    tmp: std.testing.TmpDir,
    root: rootfs.Root,
    path: []u8,

    fn deinit(f: *Fixture, alloc: std.mem.Allocator) void {
        f.root.close();
        alloc.free(f.path);
        f.tmp.cleanup();
    }
};

fn fixture(alloc: std.mem.Allocator) !Fixture {
    var tmp = std.testing.tmpDir(.{});
    errdefer tmp.cleanup();
    const rel = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    const abs_z = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, rel, alloc);
    defer alloc.free(abs_z);
    const abs = try alloc.dupe(u8, abs_z);
    errdefer alloc.free(abs);
    return .{ .tmp = tmp, .root = try rootfs.Root.open(abs), .path = abs };
}

fn names(alloc: std.mem.Allocator, h: rootfs.Root, path: []const u8, options: walk.xsh.Options) ![][]const u8 {
    var iterator = try walk.xsh.Walker.init(alloc, testing.io, h, path, options);
    defer iterator.deinit(alloc, testing.io);
    var found: std.ArrayList([]const u8) = .empty;
    errdefer found.deinit(alloc);
    while (try iterator.next(alloc, testing.io)) |entry| {
        try found.append(alloc, try alloc.dupe(u8, entry.path));
    }
    return found.toOwnedSlice(alloc);
}

fn contains(items: []const []const u8, value: []const u8) bool {
    for (items) |item| if (std.mem.eql(u8, item, value)) return true;
    return false;
}

test "walk is lazy: a file created after construction is still visited" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    var walker = try walk.xsh.Walker.init(alloc, testing.io, h.root, h.path, .{});
    defer walker.deinit(alloc, testing.io);
    try h.root.write(testing.io, "late.txt", "x", 0o644);
    var saw_late = false;
    while (try walker.next(alloc, testing.io)) |entry| {
        if (std.mem.eql(u8, entry.name, "late.txt")) saw_late = true;
    }
    try testing.expect(saw_late);
}

test "walk reports the failing path and kind when a directory cannot be read (requires non-root on Linux)" {
    if (builtin.os.tag == .linux and std.os.linux.getuid() == 0) return;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    try h.root.mkdir(testing.io, "locked", false, 0o755);
    const locked = try std.fs.path.join(alloc, &.{ h.path, "locked" });
    const locked_root = try rootfs.Root.open(locked);
    defer locked_root.close();
    var walker = try walk.xsh.Walker.init(alloc, testing.io, locked_root, locked, .{});
    defer walker.deinit(alloc, testing.io);
    try std.Io.Dir.cwd().setFilePermissions(testing.io, locked, std.Io.File.Permissions.fromMode(0), .{});
    defer std.Io.Dir.cwd().setFilePermissions(testing.io, locked, std.Io.File.Permissions.fromMode(0o755), .{}) catch {};
    try testing.expectError(error.DescendFailed, walker.next(alloc, testing.io));
    try testing.expectEqual(walk.xsh.DiagnosticKind.open, walker.diagnostic.kind);
}

test "walk never descends a symlinked directory in XSH mode" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    try h.root.mkdir(testing.io, "real", false, 0o755);
    try h.root.write(testing.io, "real/inside.txt", "x", 0o644);
    try h.root.symLink(testing.io, "real", "alias");
    const found = try names(alloc, h.root, h.path, .{ .emit = .files });
    try testing.expect(contains(found, "real/inside.txt"));
    try testing.expect(!contains(found, "alias/inside.txt"));
}

test "glob rejects empty, absolute and NUL patterns with XSH messages" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    try testing.expectError(error.EmptyPattern, walk.xsh.glob(alloc, testing.io, h.root, "", false));
    try testing.expectError(error.AbsolutePattern, walk.xsh.glob(alloc, testing.io, h.root, "/etc/*", false));
    try testing.expectError(error.NulInPattern, walk.xsh.glob(alloc, testing.io, h.root, "a\x00b", false));
}

test "raw-byte component matching never decodes UTF-8 or folds case" {
    const invalid = "\xff\xfe.txt";
    try testing.expect(walk.xsh.componentMatches("*.txt", invalid));
    try testing.expect(walk.xsh.componentMatches("?.txt", "a.txt"));
    try testing.expect(!walk.xsh.componentMatches("?.txt", invalid));
    try testing.expect(walk.xsh.componentMatches("[!a].txt", "B.txt"));
    try testing.expect(!walk.xsh.componentMatches("*.txt", "*.TXT"));
    try testing.expect(walk.xsh.componentMatches("[a-c]*", "b\xff"));
}
