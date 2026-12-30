const std = @import("std");

fn canonicalTempBase(dir: std.Io.Dir, io: std.Io, arena: std.mem.Allocator, requested: []const u8) ![:0]u8 {
    const base = if (requested.len == 0) "." else requested;
    const target = try dir.createDirPathOpen(io, base, .{});
    defer target.close(io);
    return target.realPathFileAlloc(io, ".", arena);
}

fn check(dir: std.Io.Dir, io: std.Io, requested: []const u8, expected: []const u8) !void {
    const allocator = std.testing.allocator;
    const owned = try canonicalTempBase(dir, io, allocator, requested);
    defer allocator.free(owned);
    try std.testing.expectEqualStrings(expected, owned);
    try std.testing.expectEqual(@as(u8, 0), owned[owned.len]);
}

test "native existing alias, missing descendant, and canonical ownership" {
    const testing = std.testing;
    const io = testing.io;
    const memory = testing.allocator;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const cwd = try tmp.dir.realPathFileAlloc(io, ".", memory);
    defer memory.free(cwd);
    try tmp.dir.createDir(io, "actual", .default_dir);
    try tmp.dir.createDir(io, "existing", .default_dir);
    try tmp.dir.symLink(io, "actual", "alias", .{});
    const actual = try std.fs.path.join(memory, &.{ cwd, "actual" });
    defer memory.free(actual);
    try check(tmp.dir, io, "actual", actual);
    try check(tmp.dir, io, "existing/../actual", actual);
    try check(tmp.dir, io, "alias", actual);
    try check(tmp.dir, io, actual, actual);
    try check(tmp.dir, io, "", cwd);
    const missing = try std.fs.path.join(memory, &.{ cwd, "missing/nested" });
    defer memory.free(missing);
    try check(tmp.dir, io, "missing/nested", missing);
    const via_alias = try std.fs.path.join(memory, &.{ actual, "missing-under-alias", "nested" });
    defer memory.free(via_alias);
    try check(tmp.dir, io, "alias/missing-under-alias/nested", via_alias);
    try testing.expectEqual(std.Io.File.Kind.directory, (try tmp.dir.statFile(io, "actual/missing-under-alias/nested", .{})).kind);
    try tmp.dir.symLink(io, "absent-target", "dangling-alias", .{});
    if (canonicalTempBase(tmp.dir, io, memory, "dangling-alias")) |unwanted| {
        memory.free(unwanted);
        return error.TestUnexpectedResult;
    } else |_| {}
    try testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "absent-target", .{}));
    try testing.expectEqual(std.Io.File.Kind.sym_link, (try tmp.dir.statFile(io, "dangling-alias", .{ .follow_symlinks = false })).kind);
    try tmp.dir.writeFile(io, .{ .sub_path = "not-a-directory", .data = "untouched" });
    try testing.expectError(error.NotDir, canonicalTempBase(tmp.dir, io, memory, "not-a-directory"));
    try tmp.dir.symLink(io, "not-a-directory", "file-alias", .{});
    try testing.expectError(error.NotDir, canonicalTempBase(tmp.dir, io, memory, "file-alias"));
    try testing.expectError(error.NotDir, canonicalTempBase(tmp.dir, io, memory, "not-a-directory/child"));
    const untouched = try tmp.dir.readFileAlloc(io, "not-a-directory", memory, .limited(32));
    defer memory.free(untouched);
    try testing.expectEqualStrings("untouched", untouched);
}
