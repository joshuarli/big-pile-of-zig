//! Replay the Linux-only recorded observation for a filename that contains
//! genuinely invalid UTF-8 bytes. APFS rejects such names, so this case is
//! skipped loudly on macOS; the portable multibyte case in
//! `tests/xsh-contract/walk/non-utf8-name` runs everywhere.
const std = @import("std");
const builtin = @import("builtin");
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

const case_rel = "tests/xsh-contract/walk/linux-fixture/non-utf8-byte-name";

fn repoRoot(alloc: std.mem.Allocator) ![]const u8 {
    for ([_][]const u8{ ".", "..", "../.." }) |candidate| {
        const probe = try std.fs.path.join(alloc, &.{ candidate, case_rel });
        var dir = std.Io.Dir.cwd().openDir(testing.io, probe, .{}) catch continue;
        dir.close(testing.io);
        return candidate;
    }
    return error.ContractRootNotFound;
}

fn readExpected(alloc: std.mem.Allocator, path: []const u8) !Expected {
    const source = try std.Io.Dir.cwd().readFileAllocOptions(testing.io, path, alloc, .limited(1024 * 1024), .@"1", 0);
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

fn lossy(out: *Io.Writer, bytes: []const u8) !void {
    var i: usize = 0;
    while (i < bytes.len) {
        const first = bytes[i];
        if (first < 0x80) {
            try out.writeByte(first);
            i += 1;
            continue;
        }
        const width: usize = if (first >= 0xc2 and first <= 0xdf)
            2
        else if (first >= 0xe0 and first <= 0xef)
            3
        else if (first >= 0xf0 and first <= 0xf4)
            4
        else
            0;
        var valid = width != 0 and i + width <= bytes.len;
        if (valid) {
            for (bytes[i + 1 ..][0 .. width - 1]) |byte| {
                if (byte < 0x80 or byte > 0xbf) {
                    valid = false;
                    break;
                }
            }
        }
        if (valid) {
            try out.writeAll(bytes[i .. i + width]);
            i += width;
        } else {
            try out.writeAll("\xef\xbf\xbd");
            i += 1;
        }
    }
}

fn lessName(_: void, left: []const u8, right: []const u8) bool {
    return std.mem.order(u8, left, right) == .lt;
}

fn replay(alloc: std.mem.Allocator, root: rootfs.Root, case_abs: []const u8) ![]u8 {
    const names_path = try std.fs.path.join(alloc, &.{ case_abs, "inputs/names.hex" });
    const encoded = try std.Io.Dir.cwd().readFileAllocOptions(testing.io, names_path, alloc, .limited(4096), .@"1", 0);
    var names: std.ArrayList([]u8) = .empty;
    var lines = std.mem.splitScalar(u8, encoded, '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        const bytes = try alloc.alloc(u8, line.len / 2);
        _ = try std.fmt.hexToBytes(bytes, line);
        try names.append(alloc, bytes);
    }

    var invalid_count: usize = 0;
    for (names.items) |name| {
        if (!std.unicode.utf8ValidateSlice(name)) invalid_count += 1;
        try root.write(testing.io, name, "x\n", 0o644);
    }
    try testing.expectEqual(@as(usize, 1), invalid_count);

    var iterator = try walk.xsh.Walker.init(alloc, testing.io, root, "raw", .{
        .hidden = false,
        .sources = .{ .gitignore = false, .dot_ignore = false, .fdignore = false },
    });
    defer iterator.deinit(alloc, testing.io);
    var walked: std.ArrayList([]const u8) = .empty;
    try walked.append(alloc, iterator.rootEntry().name);
    while (try iterator.next(alloc, testing.io)) |entry| {
        try walked.append(alloc, try alloc.dupe(u8, entry.name));
    }
    std.mem.sort([]const u8, walked.items, {}, lessName);

    var out: Io.Writer.Allocating = .init(alloc);
    errdefer out.deinit();
    for (walked.items) |name| {
        try lossy(&out.writer, name);
        try out.writer.writeByte('\n');
    }
    try out.writer.writeAll("children\n");
    std.mem.sort([]u8, names.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.order(u8, a, b) == .lt;
        }
    }.less);
    for (names.items) |name| {
        try lossy(&out.writer, name);
        try out.writer.writeByte('\n');
    }
    return out.toOwnedSlice();
}

test "Linux-only: true non-UTF-8 filename observation replays (SKIP on macOS: APFS cannot create ill-formed UTF-8 names)" {
    if (builtin.os.tag != .linux) {
        return;
    }
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const root_dir = try repoRoot(alloc);
    const case_path = try std.fs.path.join(alloc, &.{ root_dir, case_rel, "expected.zon" });
    const expected = try readExpected(alloc, case_path);
    const case_rel_path = try std.fs.path.join(alloc, &.{ root_dir, case_rel });
    const case_abs_z = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, case_rel_path, alloc);
    defer alloc.free(case_abs_z);
    const case_abs = try alloc.dupe(u8, case_abs_z);
    try testing.expectEqual(@as(i32, 0), expected.status);
    try testing.expectEqual(@as(usize, 0), expected.stderr_hex.len);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const rel = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    const abs_z = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, rel, alloc);
    defer alloc.free(abs_z);
    const abs = try alloc.dupe(u8, abs_z);
    var parent = try rootfs.Root.open(abs);
    defer parent.close();
    try parent.mkdir(testing.io, "inputs/raw", true, 0o755);
    const raw_path = try std.fs.path.join(alloc, &.{ abs, "inputs/raw" });
    var handle = try rootfs.Root.open(raw_path);
    defer handle.close();
    const want = try decodeHex(alloc, expected.stdout_hex);
    const got = try replay(alloc, handle, case_abs);
    try testing.expectEqualStrings(want, got);
    std.debug.print("xsh-contract: case walk/linux-fixture/non-utf8-byte-name pass\n", .{});
}
