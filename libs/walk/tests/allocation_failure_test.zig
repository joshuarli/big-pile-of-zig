//! Every allocation of the pattern compilers, matchers and globs is made to
//! fail once; nothing may leak or be freed twice.
const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;

const walk = @import("walk");
const zlob = @import("zlob");
const walker = @import("walker");
const rootfs = @import("rootfs");

/// For functions that carry on without an optional allocation: only leaks
/// and double frees count, not whether the call still succeeds.
fn failEach(comptime run: anytype, args: anytype) !void {
    var index: usize = 0;
    while (true) : (index += 1) {
        var failing: testing.FailingAllocator = .init(testing.allocator, .{ .fail_index = index });
        @call(.auto, run, .{failing.allocator()} ++ args) catch |err| {
            if (!failing.has_induced_failure) return err;
        };
        try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
        if (!failing.has_induced_failure) return;
    }
}

test "compiled patterns survive allocation failure" {
    const run = struct {
        fn run(gpa: Allocator, pattern: []const u8, flags: zlob.ZlobFlags) !void {
            var loose = try zlob.CompiledPattern.compile(gpa, pattern, flags);
            loose.deinit();
            var strict = try zlob.CompiledPattern.compilePathname(gpa, pattern, flags);
            strict.deinit();
        }
    }.run;
    for ([_][]const u8{
        "src/ma?n.c",
        "src/**/a*.c",
        "src//main.c",
        "test.{txt}",
        "{src,lib/{a,b}}/**/x?.{c,h}",
        "{a,b,{c,d}e}*",
        "x{y",
    }) |pattern| {
        try testing.checkAllAllocationFailures(testing.allocator, run, .{ pattern, zlob.ZlobFlags{
            .brace = true,
            .doublestar_recursive = true,
        } });
    }
}

test "path matching survives allocation failure" {
    const run = struct {
        fn run(gpa: Allocator, pattern: []const u8, paths: []const []const u8) !void {
            var results = try zlob.matchPaths(gpa, pattern, paths, .{ .nocheck = true, .brace = true });
            results.deinit();
        }
    }.run;
    const paths: []const []const u8 = &.{ "a.c", "b.c", "src/x.h" };
    try failEach(run, .{ "[ab]?c", paths });
    try failEach(run, .{ "none?", paths });
    try failEach(run, .{ "none?", paths[0..0] });
}

test "ignore documents survive allocation failure" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const text = "*.o\n!keep.o\nbuild/\n/root/file\n/root/dir/\ndocs/**/*.pdf\nname\n";
    try tmp.dir.writeFile(io, .{ .sub_path = ".gitignore", .data = text });
    const path = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(path);
    const run = struct {
        fn run(gpa: Allocator, dir: []const u8) !void {
            var rules = (try @import("zlob_core").GitIgnore.loadFromDir(gpa, testing.io, dir)).?;
            rules.deinit();
        }
    }.run;
    try testing.checkAllAllocationFailures(testing.allocator, run, .{path});
}

test "globs survive allocation failure" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    for ([_][]const u8{ "src/deep/er", "lib" }) |dir| try tmp.dir.createDirPath(io, dir);
    for ([_][]const u8{ "src/a.c", "src/a.h", "src/deep/b.c", "src/deep/er/c.c", "lib/d.c" }) |file|
        try tmp.dir.writeFile(io, .{ .sub_path = file, .data = "" });
    const path = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(path);

    const inPath = struct {
        fn run(gpa: Allocator, dir: []const u8, pattern: []const u8) !void {
            var results = try zlob.matchAt(gpa, testing.io, dir, pattern, zlob.ZlobFlags{
                .brace = true,
                .nocheck = true,
                .doublestar_recursive = true,
                .follow_symlinks = true,
            }) orelse return;
            results.deinit();
        }
    }.run;
    for ([_][]const u8{ "src/*.c", "**/*.c", "{src,lib}/*.{c,h}", "{src,lib}/**/*.c", "s{rc,x{y,z}}/a.c", "{src/a.c,lib/d.c}", "none*" }) |pattern|
        try failEach(inPath, .{ path, pattern });

    const root = try rootfs.Root.open(path);
    defer root.close();
    const inRoot = struct {
        fn run(gpa: Allocator, dir: rootfs.Root, pattern: []const u8, recursive: bool) !void {
            const found = try walk.xsh.glob(gpa, testing.io, dir, pattern, recursive);
            for (found) |item| gpa.free(item);
            gpa.free(found);
        }
    }.run;
    try testing.checkAllAllocationFailures(testing.allocator, inRoot, .{ root, "*/*.c", false });
    try testing.checkAllAllocationFailures(testing.allocator, inRoot, .{ root, "a.c", true });
    try testing.checkAllAllocationFailures(testing.allocator, inRoot, .{ root, "**", false });
}

test "a tilde pattern survives allocation failure" {
    const run = struct {
        fn run(gpa: Allocator) !void {
            var results = try zlob.match(gpa, testing.io, "~/none-such-name", .{ .tilde = true }) orelse return;
            results.deinit();
        }
    }.run;
    try failEach(run, .{});
}

test "a walker that cannot open its start keeps nothing" {
    const Walker = walker.DefaultWalker;
    try testing.expectError(error.FileNotFound, Walker.init(testing.allocator, testing.io, "none-such-dir", .{}));

    const run = struct {
        fn run(gpa: Allocator) !void {
            var it = try Walker.init(gpa, testing.io, ".", .{ .follow_symlinks = true });
            it.deinit();
        }
    }.run;
    const before = try nextFd();
    try failEach(run, .{});
    try testing.expectEqual(before, try nextFd());
}

/// The descriptor the next open would get: the same number again when
/// nothing in between kept one.
fn nextFd() !std.posix.fd_t {
    const file = try std.Io.Dir.cwd().openFile(testing.io, ".", .{ .allow_directory = true });
    defer file.close(testing.io);
    return file.handle;
}
