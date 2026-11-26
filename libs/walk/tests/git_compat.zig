//! Git differential corpus ported from zlob@50335fe's
//! `rust/tests/git_compat.rs` and `git_compat_known_gaps.rs`. Git is the
//! oracle for ignore-document semantics; XSH's case-sensitive policy is
//! asserted separately as a deliberate difference from `core.ignorecase`.
const std = @import("std");
const walk = @import("walk");
const rootfs = @import("rootfs");
const testing = std.testing;
const Io = std.Io;

const dirs = [_][]const u8{
    "a", "a/b", "a/b/c", "a/b/c/d", "a/b/c/d/e", "logs", "a/logs", "build",
    "build/keep", "node_modules", "x", "x/node_modules", "dir.d", "plain",
    "foo", "foo/xbar", "src", "src/deep", "deep", ".hidden", "sp ace", "up", "up/logs",
};

const files = [_][]const u8{
    "top.txt", "top.log", "Makefile", ".keep", "a/f.txt", "a/f.log", "a/b/g.txt",
    "a/b/c/h.txt", "a/b/c/d/deep1.txt", "a/b/c/d/e/deep2.txt", "a/b/c/d/e/noext",
    "a/b/c/h.o", "logs/l1.txt", "a/logs/l2.txt", "up/logs/l3.txt", "build/b.o",
    "build/keep/k.txt", "node_modules/n.js", "x/node_modules/h.txt", "dir.d/x.md",
    "dir.d/noext", "plain/y.txt", "foo/xbar/deep.txt", "src/lib.rs", "src/noext",
    "src/deep/a.txt", "deep/d.txt", ".hidden/hf.txt", "sp ace/s.txt", "a[1].txt",
    "#hash.txt", "bang!.txt", "star*.log", "q?y",
};

const links = [_]struct { name: []const u8, target: []const u8 }{
    .{ .name = "link.txt", .target = "top.txt" },
    .{ .name = "linkdir", .target = "a" },
    .{ .name = "a/uplink", .target = "../logs" },
    .{ .name = "broken.link", .target = "nowhere-at-all" },
};

const corpus = [_][]const u8{
    "logs",
    "logs/",
    "*.log",
    "*.o",
    "?.txt",
    "[abc].txt",
    "[!abc].txt",
    "/logs",
    "/logs/",
    "/top.txt",
    "a/b",
    "a/b/",
    "/a/b/c/",
    "**",
    "/**/",
    "**/",
    "**/logs",
    "**/logs/",
    "a/**",
    "a/**/",
    "a/**/c/",
    "a/**/*.txt",
    "**/*.o",
    "/**/node_modules/",
    "**/node_modules/",
    "*/",
    "*/logs/",
    "dir.*/",
    "/build*/",
    "src/*/",
    "foo/*bar/",
    "**/deep/",
    "*.log\n!top.log",
    "*\n!*.txt",
    "*\n!*.*\n!/**/",
    "*\n!*.*\n!**/",
    "logs/\n!logs/l1.txt",
    "/build/\n!/build/keep/",
    "a/\n!a/b/\n!a/b/g.txt",
    "!*.txt\n*.txt",
    "*.txt\n!*.txt",
    "*.txt\n!a/*.txt\n*.txt",
    "\\#hash.txt",
    "bang\\!.txt",
    "a\\[1\\].txt",
    "sp\\ ace/",
    "*.log ",
    "*\\.log",
    "star\\*.log",
    "q\\?y",
    "*\\.txt",
    "**/**",
    "a/**/**",
    "a/**/**/**/b",
    "**/**/a.txt",
    "**/**/logs/",
    "linkdir/",
    "linkdir",
    "link.txt",
    "*.link",
    "a/uplink/",
    "a/uplink",
    "a/b/c/d/",
    "a/b/c/d/e/",
    "**/e/",
    "a/**/e/noext",
    "a/b/c/d/*",
    "a/b/c/d/\n!a/b/c/d/e",
    "# comment\n\n*.log\n   \n",
    "\\!important.txt\n*.log",
    "*\n!a/\n!a/b/\n!a/b/c/\n!*.txt",
    "**/*.txt\n!a/**/*.txt",
    "build\nkeep",
    "node_modules\n!x/node_modules",
    "a/**/logs/",
    "up/**",
    "/up/logs",
    "**/x/**",
};

fn allPaths(alloc: std.mem.Allocator) ![][]const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    errdefer list.deinit(alloc);
    for (dirs) |d| try list.append(alloc, d);
    for (files) |f| try list.append(alloc, f);
    for (links) |l| try list.append(alloc, l.name);
    return list.toOwnedSlice(alloc);
}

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

fn buildTree(alloc: std.mem.Allocator, root: rootfs.Root) !void {
    for (dirs) |d| try root.mkdir(testing.io, d, false, 0o755);
    for (files) |f| try root.write(testing.io, f, "x", 0o644);
    for (links) |l| try root.symLink(testing.io, l.target, l.name);
    _ = alloc;
}

fn gitWithStatus(alloc: std.mem.Allocator, cwd: []const u8, args: []const []const u8) !std.process.RunResult {
    const result = try std.process.run(alloc, testing.io, .{
        .argv = args,
        .cwd = .{ .path = cwd },
    });
    if (!result.term.success()) {
        alloc.free(result.stdout);
        alloc.free(result.stderr);
        return error.GitFailed;
    }
    return result;
}

fn git(alloc: std.mem.Allocator, cwd: []const u8, args: []const []const u8) ![]u8 {
    const result = try gitWithStatus(alloc, cwd, args);
    defer alloc.free(result.stdout);
    defer alloc.free(result.stderr);
    return alloc.dupe(u8, result.stdout);
}

fn gitInit(alloc: std.mem.Allocator, path: []const u8) !void {
    const out = try git(alloc, path, &.{ "git", "init", "-q" });
    alloc.free(out);
}

fn lineSet(alloc: std.mem.Allocator, text: []const u8) !std.StringHashMap(void) {
    var set = std.StringHashMap(void).init(alloc);
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (line.len == 0) continue;
        try set.put(try alloc.dupe(u8, line), {});
    }
    return set;
}

fn gitKept(alloc: std.mem.Allocator, path: []const u8) !std.StringHashMap(void) {
    const out = try git(alloc, path, &.{
        "git", "-c", "core.excludesFile=/dev/null", "ls-files", "--others", "--exclude-standard",
    });
    defer alloc.free(out);
    return lineSet(alloc, out);
}

fn gitIgnored(alloc: std.mem.Allocator, path: []const u8) !std.StringHashMap(void) {
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(alloc);
    try argv.appendSlice(alloc, &.{ "git", "-c", "core.excludesFile=/dev/null", "check-ignore", "--no-index", "--" });
    const paths = try allPaths(alloc);
    defer alloc.free(paths);
    try argv.appendSlice(alloc, paths);
    const result = try std.process.run(alloc, testing.io, .{
        .argv = argv.items,
        .cwd = .{ .path = path },
    });
    defer alloc.free(result.stdout);
    defer alloc.free(result.stderr);
    const code: u8 = switch (result.term) {
        .exited => |value| value,
        else => 255,
    };
    if (code > 1) return error.GitFailed;
    return lineSet(alloc, result.stdout);
}

const Options = walk.xsh.Options;

fn walkKept(
    alloc: std.mem.Allocator,
    handle: rootfs.Root,
    path: []const u8,
    sources: walk.xsh.Sources,
) !std.StringHashMap(void) {
    var iterator = try walk.xsh.Walker.init(alloc, testing.io, handle, path, .{
        .hidden = true,
        .emit = .files,
        .sources = sources,
    });
    defer iterator.deinit(alloc, testing.io);
    var set = std.StringHashMap(void).init(alloc);
    while (try iterator.next(alloc, testing.io)) |entry| {
        try set.put(try alloc.dupe(u8, entry.path), {});
    }
    return set;
}

fn walkIgnored(
    alloc: std.mem.Allocator,
    handle: rootfs.Root,
    path: []const u8,
    sources: walk.xsh.Sources,
) !std.StringHashMap(void) {
    var iterator = try walk.xsh.Walker.init(alloc, testing.io, handle, path, .{
        .hidden = true,
        .emit = .files,
        .sources = sources,
    });
    defer iterator.deinit(alloc, testing.io);
    while (try iterator.next(alloc, testing.io) != null) {}
    const paths = try allPaths(alloc);
    defer alloc.free(paths);
    var set = std.StringHashMap(void).init(alloc);
    for (paths) |relative| {
        const info = handle.statNoFollow(testing.io, relative) catch continue;
        const name = std.fs.path.basename(relative);
        if (iterator.isIgnored(relative, name, info.kind) orelse false) {
            try set.put(try alloc.dupe(u8, relative), {});
        }
    }
    return set;
}

fn expectSameSets(alloc: std.mem.Allocator, label: []const u8, got: *const std.StringHashMap(void), want: *const std.StringHashMap(void)) !void {
    var missing: std.ArrayList([]const u8) = .empty;
    defer missing.deinit(alloc);
    var extra: std.ArrayList([]const u8) = .empty;
    defer extra.deinit(alloc);
    var it = want.iterator();
    while (it.next()) |entry| {
        if (!got.contains(entry.key_ptr.*)) try missing.append(alloc, entry.key_ptr.*);
    }
    it = got.iterator();
    while (it.next()) |entry| {
        if (!want.contains(entry.key_ptr.*)) try extra.append(alloc, entry.key_ptr.*);
    }
    std.mem.sort([]const u8, missing.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.order(u8, a, b) == .lt;
        }
    }.less);
    std.mem.sort([]const u8, extra.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.order(u8, a, b) == .lt;
        }
    }.less);
    if (missing.items.len == 0 and extra.items.len == 0) return;
    std.debug.print("{s}: missing={any} extra={any}\n", .{ label, missing.items, extra.items });
    return error.GitDivergence;
}

fn gitAvailable(alloc: std.mem.Allocator) bool {
    const result = std.process.run(alloc, testing.io, .{ .argv = &.{ "git", "--version" } }) catch return false;
    defer alloc.free(result.stdout);
    defer alloc.free(result.stderr);
    return result.term.success();
}

test "curated gitignore corpus matches git for walk and per-path verdicts" {
    if (!gitAvailable(testing.allocator)) {
        std.debug.print("git not on PATH: skipping git differential corpus\n", .{});
        return;
    }
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    try buildTree(alloc, h.root);
    try gitInit(alloc, h.path);

    const sources = walk.xsh.Sources{ .gitignore = true, .dot_ignore = false, .fdignore = false };
    var verified: usize = 0;
    for (corpus) |body| {
        const document = try std.fmt.allocPrint(alloc, "{s}\n", .{body});
        try h.root.write(testing.io, ".gitignore", document, 0o644);
        var kept = try gitKept(alloc, h.path);
        var walked = try walkKept(alloc, h.root, h.path, sources);
        try expectSameSets(alloc, body, &walked, &kept);

        var ignored = try gitIgnored(alloc, h.path);
        var verdicts = try walkIgnored(alloc, h.root, h.path, sources);
        try expectSameSets(alloc, body, &verdicts, &ignored);

        var it = walked.iterator();
        while (it.next()) |entry| {
            if (verdicts.contains(entry.key_ptr.*)) return error.SurfacesDisagree;
        }
        verified += 1;
    }
    try testing.expectEqual(@as(usize, corpus.len), verified);
}

test "git exclude and global excludes yield to root gitignore negations" {
    if (!gitAvailable(testing.allocator)) return;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    try h.root.mkdir(testing.io, "excluded", false, 0o755);
    try h.root.mkdir(testing.io, "build", false, 0o755);
    for ([_][]const u8{ "a.log", "keep.log", "keep.rs", "excluded/b.txt", "scratch.tmp", "keep.tmp", "build/out.o" }) |file| {
        try h.root.write(testing.io, file, "x", 0o644);
    }
    try h.root.write(testing.io, ".gitignore", "!keep.log\n!keep.tmp\n", 0o644);
    try gitInit(alloc, h.path);
    try h.root.mkdir(testing.io, ".git/info", true, 0o755);
    try h.root.write(testing.io, ".git/info/exclude", "excluded/\n*.log\n", 0o644);
    const exclude_file = try std.fs.path.join(alloc, &.{ h.path, "global-excludes" });
    const excludes = "*.tmp\nbuild/\n";
    try std.Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = exclude_file, .data = excludes });
    const setting = try std.fmt.allocPrint(alloc, "core.excludesFile={s}", .{exclude_file});
    const out = try git(alloc, h.path, &.{ "git", "-c", setting, "ls-files", "--others", "--exclude-standard" });
    defer alloc.free(out);
    var want = try lineSet(alloc, out);
    var got = try walkKept(alloc, h.root, h.path, .{
        .gitignore = true,
        .git_exclude = "excluded/\n*.log\n",
        .global_excludes = excludes,
    });
    try expectSameSets(alloc, "excludes precedence", &got, &want);
}

test "subtree walk applies ancestor rules supplied below local rules" {
    if (!gitAvailable(testing.allocator)) return;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    for ([_][]const u8{ "project/src/blocked", "project/src/nested", "project/src/other" }) |d| {
        try h.root.mkdir(testing.io, d, true, 0o755);
    }
    for ([_][]const u8{
        "project/src/keep.log", "project/src/drop.log", "project/src/main.rs",
        "project/src/blocked/inside.rs", "project/src/intermediate.txt",
        "project/src/local.txt", "project/src/nested/keep.log",
        "project/src/nested/nested.txt", "project/src/other/main.rs",
    }) |f| {
        try h.root.write(testing.io, f, "x", 0o644);
    }
    try h.root.write(testing.io, ".gitignore", "*.log\n/project/src/blocked/\n", 0o644);
    try h.root.write(testing.io, "project/.gitignore", "/src/intermediate.txt\n", 0o644);
    try h.root.write(testing.io, "project/src/.gitignore", "!keep.log\n/local.txt\n", 0o644);
    try h.root.write(testing.io, "project/src/.ignore", "main.rs\n", 0o644);
    try h.root.write(testing.io, "project/src/nested/.gitignore", "!keep.log\n/nested.txt\n", 0o644);
    try gitInit(alloc, h.path);

    const subtree = try std.fs.path.join(alloc, &.{ h.path, "project/src" });
    const out = try git(alloc, subtree, &.{ "git", "ls-files", "--others", "--exclude-standard" });
    defer alloc.free(out);
    var want = try lineSet(alloc, out);
    const subtree_root = try rootfs.Root.open(subtree);
    defer subtree_root.close();
    var got = try walkKept(alloc, subtree_root, subtree, .{
        .gitignore = true,
        .dot_ignore = false,
        .git_exclude = "*.log\nblocked/\nintermediate.txt\n",
    });
    try expectSameSets(alloc, "subtree inheritance", &got, &want);
    try testing.expect(!got.contains("blocked/inside.rs"));
}

test "case sensitivity follows XSH rather than git core.ignorecase" {
    if (!gitAvailable(testing.allocator)) return;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var h = try fixture(alloc);
    defer h.deinit(alloc);
    try h.root.mkdir(testing.io, "Logs", false, 0o755);
    try h.root.write(testing.io, "Logs/a.txt", "x", 0o644);
    try h.root.write(testing.io, "README.MD", "x", 0o644);
    try h.root.write(testing.io, ".gitignore", "logs/\n", 0o644);
    try gitInit(alloc, h.path);
    var out = try git(alloc, h.path, &.{ "git", "config", "core.ignorecase", "true" });
    alloc.free(out);
    out = try git(alloc, h.path, &.{ "git", "ls-files", "--others", "--exclude-standard" });
    defer alloc.free(out);
    var git_result = try lineSet(alloc, out);
    try testing.expect(!git_result.contains("Logs/a.txt"));

    var kept = try walkKept(alloc, h.root, h.path, .{});
    try testing.expect(kept.contains("Logs/a.txt"));
    try testing.expect(kept.contains("README.MD"));
}
