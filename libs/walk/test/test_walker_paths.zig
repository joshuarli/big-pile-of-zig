// vibe coded based on the path report from fff which was caused by non-libc target
const std = @import("std");
const builtin = @import("builtin");
const testing = std.testing;
const walker = @import("walker");

const seg_len = 60;
const seg: [seg_len]u8 = @splat('d');

const Tree = struct {
    io: std.Io,
    root_buf: [256]u8 = undefined,
    root: []const u8 = &.{},

    fn init(self: *Tree, comptime tag: []const u8) !void {
        self.io = std.Io.Threaded.global_single_threaded.io();
        self.root = try std.fmt.bufPrint(&self.root_buf, ".zig-cache/walker-path-tests/{s}_{d}", .{
            tag,
            std.Io.Timestamp.now(self.io, .real).toMilliseconds(),
        });
        try std.Io.Dir.cwd().createDirPath(self.io, self.root);
    }

    fn deinit(self: *Tree) void {
        std.Io.Dir.cwd().deleteTree(self.io, self.root) catch {};
    }

    fn mkdirs(self: *Tree, rel: []const u8) !void {
        var buf: [4096]u8 = undefined;
        const p = try std.fmt.bufPrint(&buf, "{s}/{s}", .{ self.root, rel });
        try std.Io.Dir.cwd().createDirPath(self.io, p);
    }

    fn touch(self: *Tree, rel: []const u8) !void {
        var buf: [4096]u8 = undefined;
        const p = try std.fmt.bufPrint(&buf, "{s}/{s}", .{ self.root, rel });
        var f = try std.Io.Dir.cwd().createFile(self.io, p, .{});
        f.close(self.io);
    }
};

/// Walk `root` and return the path reported for the single entry whose
/// basename is `leaf`, duplicated into `allocator` (Entry.path points into
/// the walker's own reusable buffer).
fn findLeaf(
    comptime be: walker.Backend,
    allocator: std.mem.Allocator,
    io: std.Io,
    root: []const u8,
    leaf: []const u8,
) !?[]u8 {
    var w = try walker.WalkerType(be).init(allocator, io, root, .{ .max_depth = 64 });
    defer w.deinit();
    while (try w.next()) |entry| {
        if (std.mem.eql(u8, entry.basename, leaf)) return try allocator.dupe(u8, entry.path);
    }
    return null;
}

/// Two sibling directories nested deep enough that their paths exceed 256
/// bytes. Because the stack is LIFO, the second one pushed is popped first and
/// overwrites the shared path buffer, so the first one's path has to survive
/// intact rather than keeping a stale tail from its sibling.
fn deepSiblingsCase(comptime be: walker.Backend) !void {
    const allocator = testing.allocator;

    var tree: Tree = .{ .io = undefined };
    try tree.init("deep_siblings");
    defer tree.deinit();

    const prefix = seg ++ "/" ++ seg ++ "/" ++ seg ++ "/" ++ seg;
    const a_dir = prefix ++ "/" ++ @as([seg_len]u8, @splat('a'));
    const b_dir = prefix ++ "/" ++ @as([seg_len]u8, @splat('b'));

    try tree.mkdirs(a_dir);
    try tree.mkdirs(b_dir);
    try tree.touch(a_dir ++ "/a_leaf.txt");
    try tree.touch(b_dir ++ "/b_leaf.txt");

    const a_path = try findLeaf(be, allocator, tree.io, tree.root, "a_leaf.txt") orelse
        return error.LeafNotFound;
    defer allocator.free(a_path);
    const b_path = try findLeaf(be, allocator, tree.io, tree.root, "b_leaf.txt") orelse
        return error.LeafNotFound;
    defer allocator.free(b_path);

    // Well past the 256-byte stash the getdents64 backend used to truncate at.
    try testing.expect(a_path.len > 256);

    try testing.expectEqualStrings(a_dir ++ "/a_leaf.txt", a_path);
    try testing.expectEqualStrings(b_dir ++ "/b_leaf.txt", b_path);
}

/// A chain deeper than any per-entry stash, walked with no siblings to
/// clobber the buffer — guards the plain nesting case.
fn deepChainCase(comptime be: walker.Backend) !void {
    const allocator = testing.allocator;

    var tree: Tree = .{ .io = undefined };
    try tree.init("deep_chain");
    defer tree.deinit();

    const chain = seg ++ "/" ++ seg ++ "/" ++ seg ++ "/" ++ seg ++ "/" ++ seg ++ "/" ++ seg;
    try tree.mkdirs(chain);
    try tree.touch(chain ++ "/leaf.txt");

    const path = try findLeaf(be, allocator, tree.io, tree.root, "leaf.txt") orelse
        return error.LeafNotFound;
    defer allocator.free(path);

    try testing.expect(path.len > 256);
    try testing.expectEqualStrings(chain ++ "/leaf.txt", path);
}

test "std_fs backend: long sibling paths stay intact" {
    try deepSiblingsCase(.std_fs);
}

test "std_fs backend: deep chain path stays intact" {
    try deepChainCase(.std_fs);
}

test "getdents64 backend: long sibling paths stay intact" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    try deepSiblingsCase(.getdents64);
}

test "getdents64 backend: deep chain path stays intact" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    try deepChainCase(.getdents64);
}

test "walkers skip overlong paths and keep entries that fit" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    var tree: Tree = .{ .io = undefined };
    try tree.init("overlong_paths");
    defer tree.deinit();

    var dir = try std.Io.Dir.cwd().openDir(tree.io, tree.root, .{});
    defer dir.close(tree.io);
    const segment: [255]u8 = @splat('d');
    for (0..16) |i| {
        const name = if (i == 15) segment[0..254] else segment[0..];
        try dir.createDir(tree.io, name, .default_dir);
        const next = try dir.openDir(tree.io, name, .{});
        dir.close(tree.io);
        dir = next;
    }
    try dir.createDir(tree.io, "too-long", .default_dir);
    try dir.createDir(tree.io, "also-long", .default_dir);
    const file = try dir.createFile(tree.io, "f", .{});
    file.close(tree.io);

    inline for (.{ walker.Backend.getdents64, walker.Backend.std_fs }) |backend| {
        for ([_]bool{ false, true }) |sorted| {
            var w = try walker.WalkerType(backend).init(testing.allocator, tree.io, tree.root, .{ .sorted = sorted });
            defer w.deinit();
            var saw_file = false;
            while (try w.next()) |entry| {
                try testing.expect(entry.path.len <= 4096);
                if (std.mem.eql(u8, entry.basename, "f")) {
                    try testing.expectEqual(@as(usize, 4096), entry.path.len);
                    saw_file = true;
                }
            }
            try testing.expect(saw_file);
        }
    }
}

const DirectorySwap = struct {
    io: std.Io,
    dir: std.Io.Dir,
    swapped: bool = false,
    failure: ?anyerror = null,

    fn swap(self: *DirectorySwap, name: []const u8) !void {
        try self.dir.deleteDir(self.io, name);
        try self.dir.symLink(self.io, "../target", name, .{});
        self.swapped = true;
    }

    fn filter(ctx: *anyopaque, _: []const u8, name: []const u8) bool {
        const self: *DirectorySwap = @ptrCast(@alignCast(ctx));
        self.swap(name) catch |err| {
            self.failure = err;
            return false;
        };
        return true;
    }
};

test "walkers reject a directory replaced by a symlink before open" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    var tree: Tree = .{ .io = undefined };
    try tree.init("directory_swap");
    defer tree.deinit();
    try tree.mkdirs("scan");
    try tree.mkdirs("target");
    try tree.touch("target/outside.txt");

    var scan_path: [512]u8 = undefined;
    const path = try std.fmt.bufPrint(&scan_path, "{s}/scan", .{tree.root});
    var dir = try std.Io.Dir.cwd().openDir(tree.io, path, .{});
    defer dir.close(tree.io);

    inline for (.{ walker.Backend.getdents64, walker.Backend.std_fs }) |backend| {
        for ([_]bool{ false, true }) |sorted| {
            try dir.createDir(tree.io, "child", .default_dir);
            var swap = DirectorySwap{ .io = tree.io, .dir = dir };
            var w = try walker.WalkerType(backend).init(testing.allocator, tree.io, path, .{
                .sorted = sorted,
                .dir_filter = .{ .filterDirFn = DirectorySwap.filter, .context = &swap },
            });
            defer w.deinit();
            while (try w.next()) |entry| {
                try testing.expect(!std.mem.eql(u8, entry.basename, "outside.txt"));
            }
            if (swap.failure) |err| return err;
            try testing.expect(swap.swapped);
            try dir.deleteFile(tree.io, "child");
        }
    }
}

// The two backends are meant to be interchangeable, so a tree with mixed
// name lengths and nesting must produce the exact same set of paths.
test "backends agree on the entry set" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const allocator = testing.allocator;

    var tree: Tree = .{ .io = undefined };
    try tree.init("backend_parity");
    defer tree.deinit();

    const deep = seg ++ "/" ++ seg ++ "/" ++ seg ++ "/" ++ seg ++ "/" ++ seg;
    try tree.mkdirs(deep);
    try tree.mkdirs("short/nested");
    try tree.touch(deep ++ "/deep.txt");
    try tree.touch("short/nested/file.txt");
    try tree.touch("short/top.txt");

    var sets: [2]std.ArrayList([]u8) = .{ .empty, .empty };
    defer for (&sets) |*s| {
        for (s.items) |p| allocator.free(p);
        s.deinit(allocator);
    };

    inline for (.{ walker.Backend.getdents64, walker.Backend.std_fs }, 0..) |be, i| {
        var w = try walker.WalkerType(be).init(allocator, tree.io, tree.root, .{ .max_depth = 64 });
        defer w.deinit();
        while (try w.next()) |entry| {
            try sets[i].append(allocator, try allocator.dupe(u8, entry.path));
        }
    }

    // Traversal order differs between backends; compare as sorted sets.
    for (&sets) |*s| std.mem.sort([]u8, s.items, {}, struct {
        fn lt(_: void, a: []u8, b: []u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.lt);

    try testing.expectEqual(sets[0].items.len, sets[1].items.len);
    for (sets[0].items, sets[1].items) |a, b| try testing.expectEqualStrings(a, b);
}

test "getdents64 backend: follow_symlinks breaks ancestor cycles, walks siblings once" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const allocator = testing.allocator;

    var tree: Tree = .{ .io = undefined };
    try tree.init("follow_cycles");
    defer tree.deinit();

    // a/b/f.txt, c/c.txt, c/d/d.txt; a/b/{up -> .., root -> ../.., side -> ../../c}
    try tree.mkdirs("a/b");
    try tree.mkdirs("c/d");
    try tree.touch("a/b/f.txt");
    try tree.touch("c/c.txt");
    try tree.touch("c/d/d.txt");
    var lbuf: [4096]u8 = undefined;
    const cwd = std.Io.Dir.cwd();
    try cwd.symLink(tree.io, "..", try std.fmt.bufPrint(&lbuf, "{s}/a/b/up", .{tree.root}), .{});
    try cwd.symLink(tree.io, "../..", try std.fmt.bufPrint(&lbuf, "{s}/a/b/root", .{tree.root}), .{});
    try cwd.symLink(tree.io, "../../c", try std.fmt.bufPrint(&lbuf, "{s}/a/b/side", .{tree.root}), .{});
    // a/b/absout -> <absolute path of>/c: an absolute target is followed too
    // (and counts as the one visit of c/ when reached first).
    {
        var abs_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
        var rel_c: [4096]u8 = undefined;
        const c_rel = try std.fmt.bufPrint(&rel_c, "{s}/c", .{tree.root});
        const c_abs = abs_buf[0..try cwd.realPathFile(tree.io, c_rel, &abs_buf)];
        try cwd.symLink(tree.io, c_abs, try std.fmt.bufPrint(&lbuf, "{s}/a/b/absout", .{tree.root}), .{});
    }

    var w = try walker.WalkerType(.getdents64).init(allocator, tree.io, tree.root, .{
        .max_depth = 64,
        .follow_symlinks = true,
    });
    defer w.deinit();

    var total: usize = 0;
    var f_count: usize = 0;
    var c_leaves: usize = 0;
    var d_leaves: usize = 0;
    var saw_up = false;
    var saw_root = false;
    var saw_side = false;
    while (try w.next()) |entry| {
        total += 1;
        // A runaway cycle would never end; cap it so a regression fails
        // instead of hanging.
        try testing.expect(total < 200);
        const p = entry.path;
        try testing.expect(!std.mem.startsWith(u8, p, "a/b/up/"));
        try testing.expect(!std.mem.startsWith(u8, p, "a/b/root/"));
        if (std.mem.eql(u8, p, "a/b/up")) saw_up = true;
        if (std.mem.eql(u8, p, "a/b/root")) saw_root = true;
        if (std.mem.eql(u8, p, "a/b/side")) saw_side = true;
        if (std.mem.eql(u8, p, "a/b/f.txt")) f_count += 1;
        if (std.mem.endsWith(u8, p, "/c.txt")) c_leaves += 1;
        if (std.mem.endsWith(u8, p, "/d.txt")) d_leaves += 1;
    }
    try testing.expect(saw_up and saw_root and saw_side);
    try testing.expectEqual(@as(usize, 1), f_count);
    // c/ is entered exactly once, via the real dir or the sibling link.
    try testing.expectEqual(@as(usize, 1), c_leaves);
    try testing.expectEqual(@as(usize, 1), d_leaves);
}

const OomEntries = struct {
    output: *std.Io.Writer,

    pub fn wantFile(_: *OomEntries, _: []const u8, _: walker.EntryKind) bool {
        return true;
    }

    pub fn emitFile(self: *OomEntries, dir: []const u8, name: []const u8) !void {
        if (dir.len != 0) {
            try self.output.writeAll(dir);
            try self.output.writeByte('/');
        }
        try self.output.writeAll(name);
        try self.output.writeByte('\n');
    }
};

const OomOnce = struct {
    fn init(fail_index: usize) testing.FailingAllocator {
        // Disable both resize and remap in the control and injected runs.
        // A growth must allocate at the same index regardless of which
        // allocation can be resized in place on this process or host.
        return testing.FailingAllocator.init(testing.allocator, .{
            .fail_index = fail_index,
            .resize_fail_index = 0,
        });
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ra: usize) ?[*]u8 {
        const failing: *testing.FailingAllocator = @ptrCast(@alignCast(ctx));
        const result = failing.allocator().rawAlloc(len, alignment, ra);
        if (result == null and failing.has_induced_failure) {
            failing.fail_index = std.math.maxInt(usize);
        }
        return result;
    }
};

fn collectOomEntries(
    comptime backend: walker.Backend,
    io: std.Io,
    path: []const u8,
    sorted: bool,
    use_sink: bool,
    allocator: std.mem.Allocator,
    output: *std.Io.Writer,
) !void {
    var w = try walker.WalkerType(backend).init(allocator, io, path, .{
        .max_depth = 64,
        .follow_symlinks = true,
        .sorted = sorted,
    });
    defer w.deinit();
    if (use_sink) {
        var sink = OomEntries{ .output = output };
        try w.walkInto(&sink);
    } else {
        while (try w.next()) |entry| {
            try output.writeByte(@backingInt(entry.kind));
            try output.writeAll(entry.path);
            try output.writeByte('\n');
        }
    }
}

fn nextFd(io: std.Io) !std.posix.fd_t {
    const fd = try std.Io.Dir.cwd().openFile(io, ".", .{ .allow_directory = true });
    defer fd.close(io);
    return fd.handle;
}

fn expectOomOrSame(
    comptime backend: walker.Backend,
    io: std.Io,
    path: []const u8,
    sorted: bool,
    use_sink: bool,
) !void {
    var expected_bytes: [32 * 1024]u8 = undefined;
    var expected = std.Io.Writer.fixed(&expected_bytes);
    var counting = OomOnce.init(std.math.maxInt(usize));
    try collectOomEntries(backend, io, path, sorted, use_sink, counting.allocator(), &expected);
    try testing.expectEqual(counting.allocated_bytes, counting.freed_bytes);
    try testing.expect(std.mem.find(u8, expected.buffered(), "b7/dir55/leaf\n") != null);
    try testing.expect(std.mem.find(u8, expected.buffered(), "alias/linked\n") != null);
    try testing.expect(std.mem.find(u8, expected.buffered(), "d/d/d/d/d/d/d/d/d/d/d/d/deep\n") != null);
    try testing.expect(counting.alloc_index > 3);

    // A persistent fault would hide a swallowed error if a later allocation
    // also failed. Fail only the selected allocation and compare complete
    // output if the walk still reports success (e.g. an optional reserve).
    const available_fd = try nextFd(io);
    var propagated: usize = 0;
    for (0..counting.alloc_index) |i| {
        var actual_bytes: [32 * 1024]u8 = undefined;
        var actual = std.Io.Writer.fixed(&actual_bytes);
        var failing = OomOnce.init(i);
        var vtable = failing.allocator().vtable.*;
        vtable.alloc = OomOnce.alloc;
        const allocator: std.mem.Allocator = .{ .ptr = &failing, .vtable = &vtable };

        errdefer std.debug.print("walker {s} sorted={} sink={} allocation {d}\n", .{
            @tagName(backend), sorted, use_sink, i,
        });
        if (collectOomEntries(backend, io, path, sorted, use_sink, allocator, &actual)) {
            try testing.expectEqualSlices(u8, expected.buffered(), actual.buffered());
        } else |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            propagated += 1;
        }
        try testing.expect(failing.has_induced_failure);
        try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
    }
    try testing.expect(propagated > 3);
    try testing.expectEqual(available_fd, try nextFd(io));
}

fn walkerOomFixture(comptime backend: walker.Backend) !void {
    var tree: Tree = .{ .io = undefined };
    try tree.init(@tagName(backend) ++ "_oom");
    defer tree.deinit();
    try tree.mkdirs("scan");
    try tree.mkdirs("target");
    try tree.touch("target/linked");
    try tree.mkdirs("scan/d/d/d/d/d/d/d/d/d/d/d/d");
    try tree.touch("scan/d/d/d/d/d/d/d/d/d/d/d/d/deep");

    // Grow both the saved-directory stacks and the visited set, without
    // requiring the process to hold all of the directory handles at once.
    for (0..8) |batch| {
        for (0..56) |i| {
            var buf: [64]u8 = undefined;
            try tree.mkdirs(try std.fmt.bufPrint(&buf, "scan/b{d}/dir{d}", .{ batch, i }));
            try tree.touch(try std.fmt.bufPrint(&buf, "scan/b{d}/dir{d}/leaf", .{ batch, i }));
        }
    }
    var root_buf: [512]u8 = undefined;
    const path = try std.fmt.bufPrint(&root_buf, "{s}/scan", .{tree.root});
    const scan = try std.Io.Dir.cwd().openDir(tree.io, path, .{});
    defer scan.close(tree.io);
    try scan.symLink(tree.io, "../target", "alias", .{});

    for ([_]bool{ false, true }) |use_sink| {
        try expectOomOrSame(backend, tree.io, path, false, use_sink);
        if (comptime walker.WalkerType(backend).supports_sorted) {
            try expectOomOrSame(backend, tree.io, path, true, use_sink);
        }
    }
}

test "std_fs walker reports allocation failures while descending" {
    try walkerOomFixture(.std_fs);
}

test "getdents64 walkers report allocation failures while descending" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    try walkerOomFixture(.getdents64);
}

test "recursive glob does not turn walker allocation failure into an incomplete result" {
    const zlob = @import("zlob");
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    for ([_][]const u8{ "a/keep", "z/keep" }) |dir| try tmp.dir.createDirPath(io, dir);
    try tmp.dir.writeFile(io, .{ .sub_path = "a/keep/a.txt", .data = "" });
    try tmp.dir.writeFile(io, .{ .sub_path = "z/keep/z.txt", .data = "" });
    const path = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(path);
    const flags: zlob.ZlobFlags = .{ .doublestar_recursive = true };

    // Exercise the ordinary recursive sink and the component-matching next()
    // path. Both must report a complete result or an allocation error.
    for ([_][]const u8{ "**/*.txt", "**/keep/*.txt" }) |pattern| {
        var counting = OomOnce.init(std.math.maxInt(usize));
        {
            var results = (try zlob.matchAt(counting.allocator(), io, path, pattern, flags)) orelse
                return error.ExpectedMatches;
            defer results.deinit();
            try testing.expectEqual(@as(usize, 2), results.len());
            try testing.expectEqualStrings("a/keep/a.txt", results.get(0));
            try testing.expectEqualStrings("z/keep/z.txt", results.get(1));
        }
        try testing.expectEqual(counting.allocated_bytes, counting.freed_bytes);

        for (0..counting.alloc_index) |i| {
            var failing = OomOnce.init(i);
            var vtable = failing.allocator().vtable.*;
            vtable.alloc = OomOnce.alloc;
            const allocator: std.mem.Allocator = .{ .ptr = &failing, .vtable = &vtable };
            errdefer std.debug.print("recursive glob {s} allocation {d}\n", .{ pattern, i });
            if (zlob.matchAt(allocator, io, path, pattern, flags)) |maybe_results| {
                var results = maybe_results orelse return error.ExpectedMatches;
                defer results.deinit();
                try testing.expectEqual(@as(usize, 2), results.len());
                try testing.expectEqualStrings("a/keep/a.txt", results.get(0));
                try testing.expectEqualStrings("z/keep/z.txt", results.get(1));
            } else |err| {
                try testing.expectEqual(error.OutOfMemory, err);
            }
            try testing.expect(failing.has_induced_failure);
            try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
        }
    }
}

test "getdents64 walker reports allocation failure when re-keying a directory" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "entry", .data = "" });

    var failing = testing.FailingAllocator.init(testing.allocator, .{});
    var w = try walker.WalkerType(.getdents64).init(failing.allocator(), io, ".", .{ .base_dir = tmp.dir });
    defer w.deinit();

    // Simulate a listed directory whose actual key is different, as at a
    // mount boundary, without needing mount privileges on the test host.
    // Init with follow off leaves the visited set empty; the first real key
    // now needs storage after getdents refills.
    w.config.follow_symlinks = true;
    w.fresh = true;
    w.current_verify = true;
    failing.fail_index = failing.alloc_index;
    try testing.expectError(error.OutOfMemory, w.next());
    try testing.expect(failing.has_induced_failure);
}
