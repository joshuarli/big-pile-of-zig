//! Replay the recorded fs_root contract cases against libs/rootfs.
//!
//! Cases live at tests/xsh-contract/rootfs and were recorded by
//! scripts/xsh-oracle.sh against XSH 88c37ad. Each case names its origin in
//! case.zon; this test reproduces the recorded stdout and effect bytes with
//! the Zig implementation and requires both to match.
const std = @import("std");
const rootfs = @import("rootfs");
const Root = rootfs.Root;
const publication = rootfs.publication;
const testing = std.testing;
const Io = std.Io;

const CaseSpec = struct {
    origin: []const u8,
    effects: []const []const u8,
};

const RecordedEffect = struct {
    path: []const u8,
    content_hex: []const u8,
};

const Expected = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const RecordedEffect,
};

const Observed = struct {
    stdout: []const u8,
    effect: []const u8,
};

const cases_dir = "tests/xsh-contract/rootfs";
const case_names = [_][]const u8{
    "mkdir-parents-and-symlink-escape",
    "rename-refuses-clobber",
    "symlink-stays-beneath-root",
    "write-atomic-regular-or-absent",
    "write-atomic-replaces-symlink",
};

fn readZon(comptime T: type, alloc: std.mem.Allocator, io: Io, path: []const u8) !T {
    const source = try std.Io.Dir.cwd().readFileAllocOptions(
        io,
        path,
        alloc,
        .limited(4 * 1024 * 1024),
        .@"1",
        0,
    );
    defer alloc.free(source);
    const terminated = try alloc.dupeSentinel(u8, source, 0);
    defer alloc.free(terminated);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    return std.zon.parse.fromSlice(T, .{
        .gpa = alloc,
        .arena = alloc,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
}

fn decodeHex(alloc: std.mem.Allocator, hex: []const u8) ![]u8 {
    if (hex.len % 2 != 0) return error.OddHexLength;
    const bytes = try alloc.alloc(u8, hex.len / 2);
    errdefer alloc.free(bytes);
    _ = try std.fmt.hexToBytes(bytes, hex);
    return bytes;
}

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
    const abs_z = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, rel, alloc);
    defer alloc.free(abs_z);
    const abs = try alloc.dupe(u8, abs_z);
    return .{ .tmp = tmp, .root = try Root.open(abs), .path = abs };
}

fn replay(alloc: std.mem.Allocator, io: Io, name: []const u8) !Observed {
    var h = try fixture(alloc);
    defer h.deinit(alloc);

    if (std.mem.eql(u8, name, "symlink-stays-beneath-root")) {
        try h.root.symLink(io, "/etc/hosts", "escape");
        const state: []const u8 = blk: {
            var file = h.root.openFile("escape") catch break :blk "refused";
            file.close(io);
            break :blk "escaped";
        };
        var buf: [1024]u8 = undefined;
        const target = try h.root.readLink(io, "escape", &buf);
        const out = try std.fmt.allocPrint(alloc, "{s}\n{s}\n", .{ state, target });
        const effect = try std.fmt.allocPrint(alloc, "{s}\n{s}\n", .{ state, target });
        return .{ .stdout = out, .effect = effect };
    }

    if (std.mem.eql(u8, name, "write-atomic-replaces-symlink")) {
        try h.root.write(io, "target", "target", 0o666);
        try h.root.symLink(io, "target", "link");
        _ = try publication.writeFile(io, h.root, "link", "replaced", .{ .policy = .replace });
        const target_text = try h.root.readAlloc(io, alloc, "target", 1024);
        defer alloc.free(target_text);
        const link_text = try h.root.readAlloc(io, alloc, "link", 1024);
        defer alloc.free(link_text);
        const out = try std.fmt.allocPrint(alloc, "{s}\n{s}\n", .{ target_text, link_text });
        const effect = try std.fmt.allocPrint(alloc, "{s}\n{s}\n", .{ target_text, link_text });
        return .{ .stdout = out, .effect = effect };
    }

    if (std.mem.eql(u8, name, "write-atomic-regular-or-absent")) {
        try h.root.write(io, "outside", "outside", 0o666);
        try h.root.symLink(io, "outside", "link");
        try h.root.mkdir(io, "dir", false, 0o700);
        _ = try publication.writeFile(io, h.root, "file", "one", .{ .policy = .replace });
        _ = try publication.writeFile(io, h.root, "file", "two", .{ .policy = .replace, .permissions = .fromMode(0o640) });
        const file_text = try h.root.readAlloc(io, alloc, "file", 1024);
        defer alloc.free(file_text);
        const outside_text = try h.root.readAlloc(io, alloc, "outside", 1024);
        defer alloc.free(outside_text);
        const link_state: []const u8 = if (publication.writeFile(io, h.root, "link", "new", .{
            .policy = .replace,
            .require_regular_or_absent = true,
        })) |_| "accepted" else |_| "refused";
        const dir_state: []const u8 = if (publication.writeFile(io, h.root, "dir", "new", .{
            .policy = .replace,
            .require_regular_or_absent = true,
        })) |_| "accepted" else |_| "refused";

        var dir: Io.Dir = .{ .handle = h.root.fd };
        var iterator = dir.iterate();
        var entries: usize = 0;
        while (try iterator.next(io)) |entry| {
            if (!std.mem.startsWith(u8, entry.name, ".tmp-")) entries += 1;
        }
        const out = try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{d}\n", .{ file_text, link_state, dir_state, entries });
        const effect = try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{s}\n{d}\n", .{ file_text, outside_text, link_state, dir_state, entries });
        return .{ .stdout = out, .effect = effect };
    }

    if (std.mem.eql(u8, name, "mkdir-parents-and-symlink-escape")) {
        try h.root.mkdir(io, "x", false, 0o700);
        const duplicate: []const u8 = if (h.root.mkdir(io, "x", false, 0o700)) |_| "accepted" else |_| "refused";
        try h.root.mkdir(io, "x/y/z", true, 0o700);
        try h.root.mkdir(io, "x/y/z", true, 0o700);
        try h.root.write(io, "file", "data", 0o666);
        const onto_file: []const u8 = if (h.root.mkdir(io, "file", true, 0o700)) |_| "accepted" else |_| "refused";
        try h.root.symLink(io, "/etc/hosts", "escape");
        const onto_link: []const u8 = if (h.root.mkdir(io, "escape", true, 0o700)) |_| "accepted" else |_| "refused";
        const nested = h.root.isDir(io, "x/y/z");
        const out = try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{}\n", .{ duplicate, onto_file, onto_link, nested });
        const effect = try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{}\n", .{ duplicate, onto_file, onto_link, nested });
        return .{ .stdout = out, .effect = effect };
    }

    if (std.mem.eql(u8, name, "rename-refuses-clobber")) {
        try h.root.mkdir(io, "sub", false, 0o700);
        try h.root.write(io, "sub/new", "new", 0o666);
        try h.root.write(io, "kept", "kept", 0o666);
        const clobber: []const u8 = if (h.root.rename(io, "sub/new", "kept", false)) |_| "clobbered" else |_| "refused";
        const kept = try h.root.readAlloc(io, alloc, "kept", 1024);
        defer alloc.free(kept);
        try h.root.rename(io, "sub/new", "kept", true);
        const replaced = try h.root.readAlloc(io, alloc, "kept", 1024);
        defer alloc.free(replaced);
        const moved = h.root.exists(io, "sub/new");
        const out = try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{}\n", .{ clobber, kept, replaced, moved });
        const effect = try std.fmt.allocPrint(alloc, "{s}\n{s}\n{s}\n{}\n", .{ clobber, kept, replaced, moved });
        return .{ .stdout = out, .effect = effect };
    }

    return error.UnknownCase;
}

test "recorded rootfs cases replay against the confined implementation" {
    const alloc = testing.allocator;
    const io = testing.io;
    var replayed: usize = 0;
    for (case_names) |name| {
        const base = try std.fs.path.join(alloc, &.{ cases_dir, name });
        defer alloc.free(base);
        const spec_path = try std.fs.path.join(alloc, &.{ base, "case.zon" });
        defer alloc.free(spec_path);
        const expected_path = try std.fs.path.join(alloc, &.{ base, "expected.zon" });
        defer alloc.free(expected_path);
        var arena = std.heap.ArenaAllocator.init(alloc);
        defer arena.deinit();
        const zon_alloc = arena.allocator();
        const spec = try readZon(CaseSpec, zon_alloc, io, spec_path);
        const expected = try readZon(Expected, zon_alloc, io, expected_path);
        try std.testing.expect(spec.origin.len != 0);
        try std.testing.expectEqualStrings(spec.origin, expected.origin);
        try std.testing.expectEqual(@as(i32, 0), expected.status);
        try std.testing.expectEqual(@as(usize, 0), expected.stderr_hex.len);
        try std.testing.expectEqual(spec.effects.len, expected.effects.len);
        for (spec.effects, expected.effects) |listed, recorded| {
            try std.testing.expectEqualStrings(listed, recorded.path);
        }

        const want_stdout = try decodeHex(alloc, expected.stdout_hex);
        defer alloc.free(want_stdout);
        const want_effect = try decodeHex(alloc, expected.effects[0].content_hex);
        defer alloc.free(want_effect);
        const got = try replay(alloc, io, name);
        defer alloc.free(got.stdout);
        defer alloc.free(got.effect);
        try std.testing.expectEqualStrings(want_stdout, got.stdout);
        try std.testing.expectEqualStrings(want_effect, got.effect);
        replayed += 1;
    }
    try std.testing.expectEqual(case_names.len, replayed);
}
