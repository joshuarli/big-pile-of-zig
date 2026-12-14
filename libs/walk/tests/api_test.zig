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
    defer alloc.free(rel);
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

test "subtree walk retains ignore rules from its ancestors" {
    const alloc = testing.allocator;
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    try h.root.mkdir(testing.io, "tests", false, 0o755);
    try h.root.write(testing.io, ".fdignore", "ignored.xsh\n", 0o644);
    try h.root.write(testing.io, "tests/ignored.xsh", "", 0o644);
    try h.root.write(testing.io, "tests/visible.xsh", "", 0o644);
    var walker = try walk.xsh.Walker.initSubtree(alloc, testing.io, h.root, "tests", .{ .emit = .files });
    defer walker.deinit(alloc, testing.io);
    const entry = (try walker.next(alloc, testing.io)) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("tests/visible.xsh", entry.path);
    try testing.expectEqual(null, try walker.next(alloc, testing.io));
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

test "walk frees entry, frame and root paths it allocates, including skipped entries" {
    const alloc = testing.allocator;
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    try h.root.write(testing.io, ".hidden", "x", 0o644);
    try h.root.write(testing.io, ".gitignore", "ignored.txt\n", 0o644);
    try h.root.write(testing.io, "ignored.txt", "x", 0o644);
    try h.root.mkdir(testing.io, "d", false, 0o755);
    try h.root.write(testing.io, "d/b.txt", "x", 0o644);
    var walker = try walk.xsh.Walker.init(alloc, testing.io, h.root, h.path, .{ .hidden = false });
    defer walker.deinit(alloc, testing.io);
    var count: usize = 0;
    while (try walker.next(alloc, testing.io)) |entry| {
        try testing.expect(std.mem.endsWith(u8, entry.path, entry.name));
        count += 1;
    }
    try testing.expectEqual(@as(usize, 2), count);
}

test "walk holds a bounded number of directories open, so depth past the descriptor limit still walks" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    const depth = 200;
    var path: std.ArrayList(u8) = .empty;
    for (0..depth) |i| {
        if (i != 0) try path.append(alloc, '/');
        try path.append(alloc, 'd');
        try h.root.mkdir(testing.io, path.items, false, 0o755);
        if (i == 0) try h.root.write(testing.io, "d/sibling", "x", 0o644);
    }
    try path.appendSlice(alloc, "/leaf.txt");
    try h.root.write(testing.io, path.items, "x", 0o644);

    const old = try std.posix.getrlimit(.NOFILE);
    try std.posix.setrlimit(.NOFILE, .{ .cur = 128, .max = old.max });
    defer std.posix.setrlimit(.NOFILE, old) catch {};

    var walker = try walk.xsh.Walker.init(alloc, testing.io, h.root, h.path, .{});
    defer walker.deinit(alloc, testing.io);
    var visited: std.ArrayList([]const u8) = .empty;
    while (try walker.next(alloc, testing.io)) |entry| try visited.append(alloc, try alloc.dupe(u8, entry.path));
    try testing.expectEqual(@as(usize, depth + 2), visited.items.len);
    try testing.expect(contains(visited.items, path.items));
    try testing.expect(contains(visited.items, "d/sibling"));

    const found = try walk.xsh.glob(alloc, testing.io, h.root, "**/leaf.txt", false);
    try testing.expectEqual(@as(usize, 1), found.len);
    try testing.expectEqualStrings(path.items, found[0]);
}

test "walk reports an entry removed after listing with its own path" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    try h.root.write(testing.io, "a", "x", 0o644);
    try h.root.write(testing.io, "b", "x", 0o644);
    var walker = try walk.xsh.Walker.init(alloc, testing.io, h.root, h.path, .{});
    defer walker.deinit(alloc, testing.io);
    const first = (try walker.next(alloc, testing.io)).?;
    const other: []const u8 = if (std.mem.eql(u8, first.name, "a")) "b" else "a";
    try h.root.unlink(testing.io, other);
    try testing.expectError(error.EntryFailed, walker.next(alloc, testing.io));
    try testing.expectEqual(walk.xsh.DiagnosticKind.stat, walker.diagnostic.kind);
    try testing.expectEqualStrings(other, walker.diagnostic.path);
    try testing.expectEqualStrings("FileNotFound", walker.diagnostic.message);
}

test "walk reports symlinks, including dangling ones, as symlink entries" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    try h.root.mkdir(testing.io, "real", false, 0o755);
    try h.root.symLink(testing.io, "real", "alias");
    try h.root.symLink(testing.io, "missing", "dangling");
    var walker = try walk.xsh.Walker.init(alloc, testing.io, h.root, h.path, .{});
    defer walker.deinit(alloc, testing.io);
    var links: usize = 0;
    while (try walker.next(alloc, testing.io)) |entry| {
        if (std.mem.eql(u8, entry.name, "alias") or std.mem.eql(u8, entry.name, "dangling")) {
            try testing.expectEqual(std.Io.File.Kind.sym_link, entry.kind);
            links += 1;
        }
    }
    try testing.expectEqual(@as(usize, 2), links);
}
