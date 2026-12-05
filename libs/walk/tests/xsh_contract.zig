//! Replay the recorded XSH walk and glob cases against `libs/walk`'s
//! descriptor-backed implementation. Cases live under
//! `tests/xsh-contract/walk` and were recorded by `scripts/xsh-oracle.sh`
//! against XSH 88c37ad.
const std = @import("std");
const walk = @import("walk");
const rootfs = @import("rootfs");
const testing = std.testing;
const Io = std.Io;

const Expected = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const struct { path: []const u8, content_hex: []const u8 },
};

const case_names = [_][]const u8{
    "glob-components",
    "hidden-and-order",
    "ignore-precedence",
    "non-utf8-name",
};

fn repoRoot(alloc: std.mem.Allocator) ![]const u8 {
    for ([_][]const u8{ ".", "..", "../.." }) |candidate| {
        const path = try std.fs.path.join(alloc, &.{ candidate, "tests/xsh-contract/walk" });
        var dir = std.Io.Dir.cwd().openDir(testing.io, path, .{}) catch continue;
        dir.close(testing.io);
        return candidate;
    }
    return error.ContractRootNotFound;
}

fn readExpected(alloc: std.mem.Allocator, path: []const u8) !Expected {
    const source = try std.Io.Dir.cwd().readFileAllocOptions(testing.io, path, alloc, .limited(4 * 1024 * 1024), .@"1", 0);
    defer alloc.free(source);
    const terminated = try alloc.dupeSentinel(u8, source, 0);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    return std.zon.parse.fromSlice(Expected, .{
        .gpa = alloc,
        .arena = alloc,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
}

fn decodeHex(alloc: std.mem.Allocator, hex: []const u8) ![]u8 {
    const bytes = try alloc.alloc(u8, hex.len / 2);
    _ = try std.fmt.hexToBytes(bytes, hex);
    return bytes;
}

fn lessBytes(_: void, left: []const u8, right: []const u8) bool {
    return std.mem.order(u8, left, right) == .lt;
}

fn jsonString(out: *Io.Writer, text: []const u8) !void {
    try out.writeByte('"');
    for (text) |byte| switch (byte) {
        '"' => try out.writeAll("\\\""),
        '\\' => try out.writeAll("\\\\"),
        '\t' => try out.writeAll("\\t"),
        '\n' => try out.writeAll("\\n"),
        '\r' => try out.writeAll("\\r"),
        else => try out.writeByte(byte),
    };
    try out.writeByte('"');
}

fn jsonList(alloc: std.mem.Allocator, items: []const []const u8) ![]u8 {
    var out: Io.Writer.Allocating = .init(alloc);
    errdefer out.deinit();
    try out.writer.writeByte('[');
    for (items, 0..) |item, index| {
        if (index != 0) try out.writer.writeByte(',');
        try jsonString(&out.writer, item);
    }
    try out.writer.writeByte(']');
    return out.toOwnedSlice();
}

fn fixtureRoot(alloc: std.mem.Allocator, root: []const u8, case: []const u8, sub: []const u8) !struct { path: []u8, root: rootfs.Root } {
    const rel = try std.fs.path.join(alloc, &.{ root, "tests/xsh-contract/walk", case, "inputs", sub });
    defer alloc.free(rel);
    const abs_z = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, rel, alloc);
    defer alloc.free(abs_z);
    const abs = try alloc.dupe(u8, abs_z);
    errdefer alloc.free(abs);
    return .{ .path = abs, .root = try rootfs.Root.open(abs) };
}

const Staged = struct {
    tmp: std.testing.TmpDir,
    path: []u8,
    root: rootfs.Root,

    fn deinit(self: *Staged, alloc: std.mem.Allocator) void {
        self.root.close();
        alloc.free(self.path);
        self.tmp.cleanup();
    }
};

fn stagedFixture(alloc: std.mem.Allocator, repo: []const u8, case: []const u8, sub: []const u8) !Staged {
    const case_dir = try std.fs.path.join(alloc, &.{ repo, "tests/xsh-contract/walk", case });
    defer alloc.free(case_dir);
    const inputs = try std.fs.path.join(alloc, &.{ case_dir, "inputs", sub });
    defer alloc.free(inputs);
    var source = try std.Io.Dir.cwd().openDir(testing.io, inputs, .{ .iterate = true });
    defer source.close(testing.io);

    var tmp = std.testing.tmpDir(.{});
    errdefer tmp.cleanup();
    var walker = try source.walk(alloc);
    defer walker.deinit();
    while (try walker.next(testing.io)) |entry| switch (entry.kind) {
        .directory => try tmp.dir.createDirPath(testing.io, entry.path),
        .file => try source.copyFile(entry.path, tmp.dir, entry.path, testing.io, .{}),
        else => return error.UnexpectedFixtureEntry,
    };

    const links_path = try std.fs.path.join(alloc, &.{ case_dir, "links.tsv" });
    defer alloc.free(links_path);
    const links = try std.Io.Dir.cwd().readFileAlloc(testing.io, links_path, alloc, .limited(64 * 1024));
    defer alloc.free(links);
    const prefix = try std.fmt.allocPrint(alloc, "{s}/", .{sub});
    defer alloc.free(prefix);
    var lines = std.mem.tokenizeScalar(u8, links, '\n');
    while (lines.next()) |line| {
        const tab = std.mem.indexOfScalar(u8, line, '\t') orelse return error.MalformedLinks;
        const link_path = line[0..tab];
        if (!std.mem.startsWith(u8, link_path, prefix)) continue;
        try tmp.dir.symLink(testing.io, line[tab + 1 ..], link_path[prefix.len..], .{});
    }

    const rel = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer alloc.free(rel);
    const abs_z = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, rel, alloc);
    defer alloc.free(abs_z);
    const abs = try alloc.dupe(u8, abs_z);
    errdefer alloc.free(abs);
    return .{ .tmp = tmp, .path = abs, .root = try rootfs.Root.open(abs) };
}

fn walkNames(alloc: std.mem.Allocator, handle: rootfs.Root, label: []const u8, options: walk.xsh.Options) ![][]const u8 {
    var iterator = try walk.xsh.Walker.init(alloc, testing.io, handle, label, options);
    defer iterator.deinit(alloc, testing.io);
    var names: std.ArrayList([]const u8) = .empty;
    errdefer names.deinit(alloc);
    try names.append(alloc, try alloc.dupe(u8, iterator.rootEntry().name));
    while (try iterator.next(alloc, testing.io)) |entry| {
        try names.append(alloc, try alloc.dupe(u8, entry.name));
    }
    std.mem.sort([]const u8, names.items, {}, lessBytes);
    return names.toOwnedSlice(alloc);
}

fn renderWalk(alloc: std.mem.Allocator, writer: *Io.Writer, names: []const []const u8) !void {
    for (names) |name| {
        try writer.writeAll(name);
        try writer.writeByte('\n');
    }
    _ = alloc;
}

fn renderGlob(alloc: std.mem.Allocator, writer: *Io.Writer, handle: rootfs.Root, pattern: []const u8, recursive: bool) !void {
    const found = try walk.xsh.glob(alloc, testing.io, handle, pattern, recursive);
    defer {
        for (found) |item| alloc.free(item);
        alloc.free(found);
    }
    try writer.writeAll(try jsonList(alloc, found));
    try writer.writeByte('\n');
}

fn renderCase(alloc: std.mem.Allocator, name: []const u8) ![]u8 {
    const root = try repoRoot(alloc);
    var out: Io.Writer.Allocating = .init(alloc);
    errdefer out.deinit();
    const writer = &out.writer;

    if (std.mem.eql(u8, name, "ignore-precedence")) {
        var fixture = try fixtureRoot(alloc, root, name, "tree");
        defer fixture.root.close();
        defer alloc.free(fixture.path);
        const names = try walkNames(alloc, fixture.root, fixture.path, .{
            .hidden = false,
            .sources = .{ .gitignore = true, .dot_ignore = true, .fdignore = true },
        });
        try renderWalk(alloc, writer, names);
    } else if (std.mem.eql(u8, name, "hidden-and-order")) {
        var fixture = try fixtureRoot(alloc, root, name, "tree");
        defer fixture.root.close();
        defer alloc.free(fixture.path);
        try writer.writeAll("hidden-false\n");
        const off = try walkNames(alloc, fixture.root, fixture.path, .{ .hidden = false, .sources = .{ .gitignore = false } });
        try renderWalk(alloc, writer, off);
        try writer.writeAll("hidden-true\n");
        const on = try walkNames(alloc, fixture.root, fixture.path, .{ .hidden = true, .sources = .{ .gitignore = false } });
        try renderWalk(alloc, writer, on);
    } else if (std.mem.eql(u8, name, "non-utf8-name")) {
        var fixture = try fixtureRoot(alloc, root, name, "raw");
        defer fixture.root.close();
        defer alloc.free(fixture.path);
        const names = try walkNames(alloc, fixture.root, fixture.path, .{ .hidden = false, .sources = .{ .gitignore = false } });
        try renderWalk(alloc, writer, names);
        try writer.writeAll("glob ");
        try renderGlob(alloc, writer, fixture.root, "*.txt", false);
    } else if (std.mem.eql(u8, name, "glob-components")) {
        var fixture = try stagedFixture(alloc, root, name, "glob");
        defer fixture.deinit(alloc);
        for ([_][]const u8{ "*.txt", ".*.txt", "[ab].txt", "?.md", "src/*", "*/lib.txt", "**/*.txt", "nope*" }) |pattern| {
            try writer.writeAll(pattern);
            try writer.writeByte(' ');
            try renderGlob(alloc, writer, fixture.root, pattern, false);
        }
        try writer.writeAll("rglob ");
        try renderGlob(alloc, writer, fixture.root, "*.txt", true);
        try writer.writeAll("recursive ");
        try renderGlob(alloc, writer, fixture.root, "deep/*.txt", false);
        try writer.writeAll("literal-symlink ");
        try renderGlob(alloc, writer, fixture.root, "link/*.txt", false);
        try writer.writeAll("recursive-symlink ");
        try renderGlob(alloc, writer, fixture.root, "lib.txt", true);
        try writer.writeAll("empty ");
        try globError(alloc, writer, fixture.root, "", false, error.EmptyPattern, "glob pattern is empty");
        try writer.writeAll("absolute ");
        try globError(alloc, writer, fixture.root, "/etc/*", false, error.AbsolutePattern, "glob pattern must be relative to the receiver");
    } else {
        return error.UnknownWalkCase;
    }
    return out.toOwnedSlice();
}

fn globError(
    alloc: std.mem.Allocator,
    writer: *Io.Writer,
    handle: rootfs.Root,
    pattern: []const u8,
    recursive: bool,
    expected: anyerror,
    message: []const u8,
) !void {
    if (walk.xsh.glob(alloc, testing.io, handle, pattern, recursive)) |found| {
        for (found) |item| alloc.free(item);
        alloc.free(found);
        try writer.writeAll("unexpected\n");
        return;
    } else |err| {
        try testing.expectEqual(expected, err);
        try writer.writeAll(message);
        try writer.writeByte('\n');
    }
}

test "recorded XSH walk and glob cases replay through rootfs descriptors" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const root = try repoRoot(alloc);
    var verified: usize = 0;
    for (case_names) |name| {
        const spec_path = try std.fs.path.join(alloc, &.{ root, "tests/xsh-contract/walk", name, "expected.zon" });
        const expected = try readExpected(alloc, spec_path);
        try testing.expectEqual(@as(i32, 0), expected.status);
        try testing.expectEqual(@as(usize, 0), expected.stderr_hex.len);
        try testing.expect(expected.origin.len != 0);
        const want = try decodeHex(alloc, expected.stdout_hex);
        const got = try renderCase(alloc, name);
        try testing.expectEqualStrings(want, got);
        std.debug.print("xsh-contract: case walk/{s} pass\n", .{name});
        verified += 1;
    }
    try testing.expectEqual(@as(usize, case_names.len), verified);
}

test "recorded walk/linux-fixture case is loaded with its origin" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const root = try repoRoot(alloc);
    const path = try std.fs.path.join(alloc, &.{ root, "tests/xsh-contract/walk/linux-fixture/expected.zon" });
    const expected = try readExpected(alloc, path);
    try testing.expect(expected.origin.len != 0);
    try testing.expectEqual(@as(i32, 0), expected.status);
    try testing.expectEqual(@as(usize, 0), expected.stderr_hex.len);
    std.debug.print("xsh-contract: case walk/linux-fixture pass\n", .{});
}

test "glob cannot follow a symlink component that leaves the confined root" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var root_dir = std.testing.tmpDir(.{});
    defer root_dir.cleanup();
    var outside = std.testing.tmpDir(.{});
    defer outside.cleanup();
    try outside.dir.writeFile(testing.io, .{ .sub_path = "canary.txt", .data = "CANARY" });

    const root_rel = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &root_dir.sub_path });
    const root_abs = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, root_rel, alloc);
    const escape_target = try std.fmt.allocPrint(alloc, "../{s}", .{outside.sub_path});
    try root_dir.dir.symLink(testing.io, escape_target, "escape", .{});

    var handle = try rootfs.Root.open(root_abs);
    defer handle.close();

    const found = walk.xsh.glob(alloc, testing.io, handle, "escape/canary.txt", false) catch |err| {
        try testing.expect(err == error.ReadFailed);
        return;
    };
    defer {
        for (found) |item| alloc.free(item);
        alloc.free(found);
    }
    try testing.expectEqual(@as(usize, 0), found.len);
}
