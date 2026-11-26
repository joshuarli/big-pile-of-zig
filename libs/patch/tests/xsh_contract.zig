//! Replay the recorded patch cases against libs/patch's XSH-facing API.
//! The observations were recorded by scripts/xsh-oracle.sh at XSH 88c37ad;
//! each case names its origin in case.zon.
const std = @import("std");
const patch = @import("patch");
const contract = @import("contract");
const testing = std.testing;
const Io = std.Io;

const Fixture = struct {
    tmp: std.testing.TmpDir,
    root: patch.rootfs.Root,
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
    return .{ .tmp = tmp, .root = try patch.rootfs.Root.open(abs), .path = abs };
}

fn hex(alloc: std.mem.Allocator, bytes: []const u8) ![]u8 {
    const out = try alloc.alloc(u8, bytes.len * 2);
    const digits = "0123456789abcdef";
    for (bytes, 0..) |byte, i| {
        out[i * 2] = digits[byte >> 4];
        out[i * 2 + 1] = digits[byte & 0xf];
    }
    return out;
}

const Observation = struct {
    stdout: []const u8,
    effect: []const u8,
};

fn replay(alloc: std.mem.Allocator, name: []const u8) !Observation {
    if (std.mem.eql(u8, name, "diff-unified-context")) {
        const old = try contract.readInput(alloc, testing.io, ".", "patch", name, "original.txt");
        defer alloc.free(old);
        const new = try contract.readInput(alloc, testing.io, ".", "patch", name, "modified.txt");
        defer alloc.free(new);
        const d = try patch.diffUnified(alloc, old, new, 1, .{ .old_name = "original.txt", .new_name = "modified.txt" });
        defer alloc.free(d.text);
        const effect = try std.fmt.allocPrint(alloc, "files={d}\nhunks={d}\n{s}", .{ d.files, d.hunks, d.text });
        const stdout = try std.fmt.allocPrint(alloc, "{d}\n{d}\n{s}\n", .{ d.files, d.hunks, d.text });
        return .{ .stdout = stdout, .effect = effect };
    }

    if (std.mem.eql(u8, name, "apply-unified-and-escape")) {
        var h = try fixture(alloc);
        defer h.deinit(alloc);
        const base = try contract.readInput(alloc, testing.io, ".", "patch", name, "original.txt");
        defer alloc.free(base);
        try h.root.write(testing.io, "original.txt", base, 0o644);
        const text = try contract.readInput(alloc, testing.io, ".", "patch", name, "patch.txt");
        defer alloc.free(text);
        const result = try patch.apply(alloc, testing.io, h.root, text, .{});
        const content = try h.root.readAlloc(testing.io, alloc, "original.txt", 4096);
        defer alloc.free(content);
        const escape = "--- /dev/null\n+++ ../escape.txt\n@@ -0,0 +1 @@\n+bad\n";
        const kind = patch.errorKind(if (patch.apply(alloc, testing.io, h.root, escape, .{})) |_| error.UnexpectedSuccess else |err| err);
        const effect = try std.fmt.allocPrint(alloc, "files={d}\nhunks={d}\n{s}escape={s}\n", .{ result.files, result.hunks, content, kind });
        const stdout = try std.fmt.allocPrint(alloc, "{d}\n{d}\n{s}\n{s}\n", .{ result.files, result.hunks, content, kind });
        return .{ .stdout = stdout, .effect = effect };
    }

    if (std.mem.eql(u8, name, "git-rename-and-mode")) {
        var h = try fixture(alloc);
        defer h.deinit(alloc);
        try h.root.write(testing.io, "old.txt", "alpha\nbeta\ngamma\n", 0o644);
        try h.root.write(testing.io, "script.sh", "#!/bin/sh\n", 0o644);
        const rename = try contract.readInput(alloc, testing.io, ".", "patch", name, "rename.patch");
        defer alloc.free(rename);
        const mode = try contract.readInput(alloc, testing.io, ".", "patch", name, "mode.patch");
        defer alloc.free(mode);
        const renamed = try patch.apply(alloc, testing.io, h.root, rename, .{});
        const changed = try patch.apply(alloc, testing.io, h.root, mode, .{});
        const old_exists = blk: {
            _ = h.root.statNoFollow(testing.io, "old.txt") catch break :blk false;
            break :blk true;
        };
        const content = try h.root.readAlloc(testing.io, alloc, "new.txt", 4096);
        defer alloc.free(content);
        const info = try h.root.statNoFollow(testing.io, "script.sh");
        const executable = info.permissions.toMode() & 0o111 != 0;
        const effect = try std.fmt.allocPrint(alloc, "files={d}\nhunks={d}\nold_exists={}\n{s}mode_files={d}\nmode_hunks={d}\nexecutable={}\n", .{ renamed.files, renamed.hunks, old_exists, content, changed.files, changed.hunks, executable });
        const stdout = try std.fmt.allocPrint(alloc, "{d}\n{d}\n{}\n{s}{d}\n{d}\n{}\n", .{ renamed.files, renamed.hunks, old_exists, content, changed.files, changed.hunks, executable });
        return .{ .stdout = stdout, .effect = effect };
    }

    if (std.mem.eql(u8, name, "reject-hunk-unchanged")) {
        var h = try fixture(alloc);
        defer h.deinit(alloc);
        try h.root.write(testing.io, "a.txt", "alpha\n", 0o644);
        try h.root.write(testing.io, "b.txt", "beta\n", 0o644);
        const text = try contract.readInput(alloc, testing.io, ".", "patch", name, "reject.patch");
        defer alloc.free(text);
        const kind = patch.errorKind(if (patch.apply(alloc, testing.io, h.root, text, .{})) |_| error.UnexpectedSuccess else |err| err);
        const a = try h.root.readAlloc(testing.io, alloc, "a.txt", 4096);
        defer alloc.free(a);
        const b = try h.root.readAlloc(testing.io, alloc, "b.txt", 4096);
        defer alloc.free(b);
        const effect = try std.fmt.allocPrint(alloc, "kind={s}\n{s}{s}", .{ kind, a, b });
        const stdout = try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n", .{ kind, a, b });
        return .{ .stdout = stdout, .effect = effect };
    }

    if (std.mem.eql(u8, name, "symlink-ancestor-escape")) {
        var h = try fixture(alloc);
        defer h.deinit(alloc);
        var outside = std.testing.tmpDir(.{});
        defer outside.cleanup();
        const outside_abs = try realPath(alloc, &outside);
        defer alloc.free(outside_abs);
        try outside.dir.writeFile(testing.io, .{ .sub_path = "sentinel", .data = "outside\n" });
        try h.root.symLink(testing.io, outside_abs, "link");
        const text = "--- /dev/null\n+++ link/new.txt\n@@ -0,0 +1 @@\n+bad\n";
        const kind = patch.errorKind(if (patch.apply(alloc, testing.io, h.root, text, .{})) |_| error.UnexpectedSuccess else |err| err);
        const written = blk: {
            var file = outside.dir.openFile(testing.io, "new.txt", .{}) catch break :blk false;
            file.close(testing.io);
            break :blk true;
        };
        const sentinel = try outside.dir.readFileAlloc(testing.io, "sentinel", alloc, .limited(1024));
        defer alloc.free(sentinel);
        const effect = try std.fmt.allocPrint(alloc, "{s}\n{}\n{s}", .{ kind, written, sentinel });
        const stdout = try std.fmt.allocPrint(alloc, "{s}\n{}\n{s}\n", .{ kind, written, sentinel });
        return .{ .stdout = stdout, .effect = effect };
    }

    return error.UnknownPatchCase;
}

fn checkCase(alloc: std.mem.Allocator, name: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const a = arena.allocator();
    const case = try contract.load(a, testing.io, ".", "patch", name);
    const observed = try replay(a, name);
    const stdout_hex = try hex(alloc, observed.stdout);
    defer alloc.free(stdout_hex);
    try testing.expectEqualStrings(case.expected.stdout_hex, stdout_hex);
    const effect_hex = try hex(alloc, observed.effect);
    defer alloc.free(effect_hex);
    try testing.expectEqual(@as(usize, 1), case.expected.effects.len);
    try testing.expectEqualStrings("effects/observed.txt", case.expected.effects[0].path);
    try testing.expectEqualStrings(case.expected.effects[0].content_hex, effect_hex);
    try testing.expectEqual(@as(i32, 0), case.expected.status);
    try testing.expectEqual(@as(usize, 0), case.expected.stderr_hex.len);
    std.debug.print("xsh-contract: case patch/{s} pass\n", .{name});
}

test "recorded XSH diff and patch cases replay through libs/patch" {
    for ([_][]const u8{
        "diff-unified-context",
        "apply-unified-and-escape",
        "git-rename-and-mode",
        "reject-hunk-unchanged",
        "symlink-ancestor-escape",
    }) |name| {
        try checkCase(testing.allocator, name);
    }
}
