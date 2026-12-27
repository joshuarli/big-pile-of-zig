//! Failure paths and git/patch policy on real rooted files.
const std = @import("std");
const patch = @import("patch");
const testing = std.testing;
const Io = std.Io;
const Root = patch.rootfs.Root;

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

fn realPath(alloc: std.mem.Allocator, tmp: *std.testing.TmpDir) ![]u8 {
    const rel = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer alloc.free(rel);
    const resolved = try Io.Dir.cwd().realPathFileAlloc(testing.io, rel, alloc);
    defer alloc.free(resolved);
    return alloc.dupe(u8, resolved);
}

fn fixture(alloc: std.mem.Allocator) !Fixture {
    var tmp = std.testing.tmpDir(.{});
    const abs = try realPath(alloc, &tmp);
    return .{ .tmp = tmp, .root = try Root.open(abs), .path = abs };
}

fn content(alloc: std.mem.Allocator, root: Root, path: []const u8) ![]u8 {
    return root.readAlloc(testing.io, alloc, path, 4096);
}

fn exists(root: Root, path: []const u8) bool {
    _ = root.statNoFollow(testing.io, path) catch return false;
    return true;
}

fn failure(result: anytype) anyerror {
    return if (result) |_| error.UnexpectedSuccess else |err| err;
}

fn refused(err: anyerror, want: anyerror) bool {
    return err == want;
}

test "unified diff reports hunks and prints the git-identical body" {
    const alloc = testing.allocator;
    const d = try patch.diffUnified(alloc, "alpha\nbeta\n", "alpha\nBETA\ngamma\n", 1, .{
        .old_name = "original.txt",
        .new_name = "modified.txt",
    });
    defer alloc.free(d.text);
    try testing.expectEqual(@as(u64, 1), d.files);
    try testing.expectEqual(@as(u64, 1), d.hunks);
    try testing.expectEqualStrings(
        "--- original.txt\n+++ modified.txt\n@@ -1,2 +1,3 @@\n alpha\n-beta\n+BETA\n+gamma\n",
        d.text,
    );
    const same = try patch.diffUnified(alloc, "a\n", "a\n", 3, .{});
    defer alloc.free(same.text);
    try testing.expectEqual(@as(u64, 0), same.files);
    try testing.expectEqual(@as(u64, 0), same.hunks);
    try testing.expectError(error.Diff, patch.diffUnified(alloc, "a\n", "b\n", -1, .{}));
    const wide = try patch.diffUnified(alloc, "a\nb\n", "a\nc\n", 5_000_000_000, .{});
    defer alloc.free(wide.text);
    try testing.expectEqualStrings("--- original\n+++ modified\n@@ -1,2 +1,2 @@\n a\n-b\n+c\n", wide.text);
}

test "create, modify and delete publish through the root" {
    const alloc = testing.allocator;
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    const create = "--- /dev/null\n+++ created.txt\n@@ -0,0 +1 @@\n+created\n";
    const made = try patch.apply(alloc, testing.io, h.root, create, .{});
    try testing.expectEqual(@as(u64, 1), made.files);
    try testing.expectEqual(@as(u64, 1), made.hunks);
    const written = try content(alloc, h.root, "created.txt");
    defer alloc.free(written);
    try testing.expectEqualStrings("created\n", written);

    const edit = "--- created.txt\n+++ created.txt\n@@ -1 +1 @@\n-created\n+changed\n";
    _ = try patch.apply(alloc, testing.io, h.root, edit, .{});
    const changed = try content(alloc, h.root, "created.txt");
    defer alloc.free(changed);
    try testing.expectEqualStrings("changed\n", changed);

    const del = "--- created.txt\n+++ /dev/null\n@@ -1 +0,0 @@\n-changed\n";
    _ = try patch.apply(alloc, testing.io, h.root, del, .{});
    try testing.expect(!exists(h.root, "created.txt"));
}

test "git headers set create modes, rename and copy" {
    const alloc = testing.allocator;
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    const create = "diff --git script.sh script.sh\n" ++
        "new file mode 100755\n" ++
        "--- /dev/null\n+++ script.sh\n@@ -0,0 +1 @@\n+#!/bin/sh\n";
    _ = try patch.apply(alloc, testing.io, h.root, create, .{});
    const mode = try h.root.statNoFollow(testing.io, "script.sh");
    try testing.expect(mode.permissions.toMode() & 0o111 != 0);

    try h.root.write(testing.io, "from.txt", "alpha\nbeta\n", 0o644);
    const rename = "diff --git a/from.txt b/to.txt\n" ++
        "similarity index 80%\nrename from from.txt\nrename to to.txt\n" ++
        "--- from.txt\n+++ to.txt\n@@ -1,2 +1,2 @@\n alpha\n-beta\n+BETA\n";
    _ = try patch.apply(alloc, testing.io, h.root, rename, .{});
    try testing.expect(!exists(h.root, "from.txt"));
    const renamed = try content(alloc, h.root, "to.txt");
    defer alloc.free(renamed);
    try testing.expectEqualStrings("alpha\nBETA\n", renamed);

    const copy = "diff --git a/to.txt b/copy.txt\n" ++
        "similarity index 100%\ncopy from to.txt\ncopy to copy.txt\n" ++
        "--- to.txt\n+++ copy.txt\n@@ -1,2 +1,2 @@\n alpha\n-BETA\n+beta\n";
    _ = try patch.apply(alloc, testing.io, h.root, copy, .{});
    try testing.expect(exists(h.root, "to.txt"));
    const copied = try content(alloc, h.root, "copy.txt");
    defer alloc.free(copied);
    try testing.expectEqualStrings("alpha\nbeta\n", copied);
}

test "a mode-only git section changes the published mode without touching bytes" {
    const alloc = testing.allocator;
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    try h.root.write(testing.io, "script.sh", "#!/bin/sh\n", 0o644);
    const result = try patch.apply(alloc, testing.io, h.root,
        "diff --git script.sh script.sh\nold mode 100644\nnew mode 100755\n", .{});
    try testing.expectEqual(@as(u64, 1), result.files);
    try testing.expectEqual(@as(u64, 0), result.hunks);
    const bytes = try content(alloc, h.root, "script.sh");
    defer alloc.free(bytes);
    try testing.expectEqualStrings("#!/bin/sh\n", bytes);
    const info = try h.root.statNoFollow(testing.io, "script.sh");
    try testing.expect(info.permissions.toMode() & 0o111 != 0);
}

test "a rejected hunk leaves its target unchanged and stages nothing" {
    const alloc = testing.allocator;
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    try h.root.write(testing.io, "f", "base\n", 0o644);
    const text = "--- f\n+++ f\n@@ -1 +1 @@\n-wrong\n+changed\n";
    try testing.expect(refused(
        failure(patch.apply(alloc, testing.io, h.root, text, .{})),
        error.Apply,
    ));
    const bytes = try content(alloc, h.root, "f");
    defer alloc.free(bytes);
    try testing.expectEqualStrings("base\n", bytes);
    var dir: Io.Dir = .{ .handle = h.root.fd };
    var iterator = dir.iterate();
    var entries: usize = 0;
    while (try iterator.next(testing.io)) |entry| {
        try testing.expect(!std.mem.startsWith(u8, entry.name, ".xsh-patch-"));
        entries += 1;
    }
    try testing.expectEqual(@as(usize, 1), entries);
}

test "no clobber keeps an existing file; overwrite replaces it" {
    const alloc = testing.allocator;
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    try h.root.write(testing.io, "f", "kept\n", 0o644);
    const create = "--- /dev/null\n+++ f\n@@ -0,0 +1 @@\n+new\n";
    try testing.expect(refused(
        failure(patch.apply(alloc, testing.io, h.root, create, .{})),
        error.Path,
    ));
    const kept = try content(alloc, h.root, "f");
    defer alloc.free(kept);
    try testing.expectEqualStrings("kept\n", kept);
    _ = try patch.apply(alloc, testing.io, h.root, create, .{ .overwrite = true });
    const replaced = try content(alloc, h.root, "f");
    defer alloc.free(replaced);
    try testing.expectEqualStrings("new\n", replaced);
}

test "patch paths cannot escape the root and missing parents stay inside it" {
    const alloc = testing.allocator;
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    for ([_][]const u8{ "../escape.txt", "/etc/escape.txt", "a/../../escape.txt", "" }) |bad| {
        const text = try std.fmt.allocPrint(alloc, "--- /dev/null\n+++ {s}\n@@ -0,0 +1 @@\n+bad\n", .{bad});
        defer alloc.free(text);
        try testing.expect(refused(
            failure(patch.apply(alloc, testing.io, h.root, text, .{})),
            error.Path,
        ));
    }
    try testing.expect(!exists(h.root, "escape.txt"));
    const nested = "--- /dev/null\n+++ a/b/c\n@@ -0,0 +1 @@\n+created\n";
    _ = try patch.apply(alloc, testing.io, h.root, nested, .{});
    const bytes = try content(alloc, h.root, "a/b/c");
    defer alloc.free(bytes);
    try testing.expectEqualStrings("created\n", bytes);
}

test "strip_components removes patch prefixes" {
    const alloc = testing.allocator;
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    const text = "--- /dev/null\n+++ b/f\n@@ -0,0 +1 @@\n+created\n";
    _ = try patch.apply(alloc, testing.io, h.root, text, .{ .strip_components = 1 });
    const bytes = try content(alloc, h.root, "f");
    defer alloc.free(bytes);
    try testing.expectEqualStrings("created\n", bytes);
}

test "a symlink leaf or ancestor is refused and the outside tree is unchanged" {
    const alloc = testing.allocator;
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    var outside = std.testing.tmpDir(.{});
    defer outside.cleanup();
    const outside_abs = try realPath(alloc, &outside);
    defer alloc.free(outside_abs);
    try outside.dir.writeFile(testing.io, .{ .sub_path = "sentinel", .data = "outside\n" });

    try h.root.symLink(testing.io, outside_abs, "leaf");
    const edit = "--- leaf\n+++ leaf\n@@ -1 +1 @@\n-outside\n+changed\n";
    try testing.expect(refused(
        failure(patch.apply(alloc, testing.io, h.root, edit, .{})),
        error.Escape,
    ));
    try h.root.symLink(testing.io, outside_abs, "dirlink");
    const nested = "--- /dev/null\n+++ dirlink/new\n@@ -0,0 +1 @@\n+bad\n";
    try testing.expect(refused(
        failure(patch.apply(alloc, testing.io, h.root, nested, .{})),
        error.Escape,
    ));
    const outside_files = try outside.dir.readFileAlloc(testing.io, "sentinel", alloc, .limited(1024));
    defer alloc.free(outside_files);
    try testing.expectEqualStrings("outside\n", outside_files);
    try testing.expect(!blk: {
        var file = outside.dir.openFile(testing.io, "new", .{}) catch break :blk false;
        file.close(testing.io);
        break :blk true;
    });
}

test "a symlink in place of the root is refused before any mutation" {
    const alloc = testing.allocator;
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    var outside = std.testing.tmpDir(.{});
    defer outside.cleanup();
    const outside_abs = try realPath(alloc, &outside);
    defer alloc.free(outside_abs);
    const link_path = try std.fmt.allocPrint(alloc, "{s}-link", .{h.path});
    defer alloc.free(link_path);
    try Io.Dir.cwd().symLink(testing.io, outside_abs, link_path, .{});
    defer Io.Dir.cwd().deleteFile(testing.io, link_path) catch {};
    const create = "--- /dev/null\n+++ created\n@@ -0,0 +1 @@\n+bad\n";
    try testing.expect(refused(
        failure(patch.applyPath(alloc, testing.io, link_path, create, .{})),
        error.Root,
    ));
    try testing.expect(!blk: {
        var file = outside.dir.openFile(testing.io, "created", .{}) catch break :blk false;
        file.close(testing.io);
        break :blk true;
    });
}

test "binary patches and unsupported modes fail by name" {
    const alloc = testing.allocator;
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    const binary = "diff --git a.png a.png\nnew file mode 100644\nindex 0000000..7c4530c\n" ++
        "Binary files /dev/null and b/a.png differ\n";
    try testing.expect(refused(
        failure(patch.apply(alloc, testing.io, h.root, binary, .{})),
        error.Binary,
    ));
    const link_mode = "diff --git link link\nnew file mode 120000\n" ++
        "--- /dev/null\n+++ link\n@@ -0,0 +1 @@\n+target\n";
    try testing.expect(refused(
        failure(patch.apply(alloc, testing.io, h.root, link_mode, .{})),
        error.Mode,
    ));
    const malformed = "--- f\n+++ f\n@@ -1,3 +1,2 @@\n a\n-b\n+c\n";
    try testing.expect(refused(
        failure(patch.apply(alloc, testing.io, h.root, malformed, .{})),
        error.Parse,
    ));
}

test "edits keep the previous mode unless git supplies a new one" {
    const alloc = testing.allocator;
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    try h.root.write(testing.io, "script", "old\n", 0o750);
    const edit = "--- script\n+++ script\n@@ -1 +1 @@\n-old\n+new\n";
    _ = try patch.apply(alloc, testing.io, h.root, edit, .{});
    const info = try h.root.statNoFollow(testing.io, "script");
    try testing.expectEqual(@as(std.posix.mode_t, 0o750), info.permissions.toMode() & 0o7777);
}

test "hunk counts that disagree with the body are refused, an unspaced empty context line applies, and a CRLF patch is refused, as in XSH" {
    // Inputs are Bun cf13671's patch.test.ts fixtures; the outcomes were
    // checked against XSH 88c37ad.
    const alloc = testing.allocator;
    const io = testing.io;
    const original = "this\nis\n\na\nfile\n";
    const body = " this\n is\n\n-a\n+\n file\n";
    const head = "diff --git a/banana.ts b/banana.ts\nindex 2de83dd..842652c 100644\n--- banana.ts\n+++ banana.ts\n";
    inline for (.{ "@@ -1,5 +1,4 @@", "@@ -1,4 +1,5 @@", "@@ -1,0 +1,5 @@", "@@ -1,5 +1,0 @@", "@@ -1,5 +1,5@@" }) |hunk| {
        var f = try fixture(alloc);
        defer f.deinit(alloc);
        try f.root.write(io, "banana.ts", original, 0o644);
        try testing.expectError(error.Parse, patch.apply(alloc, io, f.root, head ++ hunk ++ "\n" ++ body, .{ .overwrite = true }));
        const kept = try content(alloc, f.root, "banana.ts");
        defer alloc.free(kept);
        try testing.expectEqualStrings(original, kept);
    }
    {
        var f = try fixture(alloc);
        defer f.deinit(alloc);
        try f.root.write(io, "banana.ts", original, 0o644);
        const result = try patch.apply(alloc, io, f.root, head ++ "@@ -1,5 +1,5 @@\n" ++ body, .{ .overwrite = true });
        try testing.expectEqual(@as(u64, 1), result.hunks);
        const patched = try content(alloc, f.root, "banana.ts");
        defer alloc.free(patched);
        try testing.expectEqualStrings("this\nis\n\n\nfile\n", patched);
    }
    {
        var f = try fixture(alloc);
        defer f.deinit(alloc);
        const crlf = "diff --git a/banana.ts b/banana.ts\r\nnew file mode 100644\r\nindex 0000000..3e1267f\r\n--- /dev/null\r\n+++ b/banana.ts\r\n@@ -0,0 +1 @@\r\n+this is a new file\r\n";
        try testing.expectError(error.Parse, patch.apply(alloc, io, f.root, crlf, .{}));
        try testing.expect(!exists(f.root, "banana.ts"));
        try testing.expect(!exists(f.root, "b"));
    }
}
