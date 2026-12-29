//! Native test IDs are display strings, not filesystem paths. Retain raw
//! paths for I/O and match the Rust UTF-8 lossy display policy for IDs.
const std = @import("std");

pub fn display(arena: std.mem.Allocator, path: []const u8) error{OutOfMemory}![]const u8 {
    if (std.unicode.utf8ValidateSlice(path)) return path;
    return @import("source.zig").lossyUtf8(arena, path);
}

pub fn identifier(arena: std.mem.Allocator, path: []const u8, name: []const u8) error{OutOfMemory}![]const u8 {
    return std.fmt.allocPrint(arena, "{s}::{s}", .{ try display(arena, path), name });
}

/// Compare the complete FILE or FILE:: prefix, never a split or an arbitrary
/// prefix. A path may itself contain ::, and ID names contain no colon.
pub fn inFile(id: []const u8, file: []const u8) bool {
    if (!std.mem.startsWith(u8, id, file)) return false;
    const rest = id[file.len..];
    return rest.len == 0 or std.mem.startsWith(u8, rest, "::");
}

/// Normal exact ID paths remain the existing direct-read fast path. A
/// replacement character can describe several raw filenames, and a path
/// containing :: admits shorter complete prefixes. Both need discovery.
pub fn requiresInventory(ids: []const []const u8) bool {
    for (ids) |id| {
        if (std.mem.indexOf(u8, id, "\xef\xbf\xbd") != null) return true;
        const separator = std.mem.lastIndexOf(u8, id, "::") orelse continue;
        if (std.mem.indexOf(u8, id[0..separator], "::") != null) return true;
    }
    return false;
}

/// Keep duplicate detection independent of listing/event serialization.
/// Report the first duplicate in ID order, not raw filesystem walk order.
pub fn recordDiscovered(arena: std.mem.Allocator, seen: *std.StringHashMapUnmanaged(void), duplicate: *?[]const u8, id: []const u8) error{OutOfMemory}!void {
    if (!(try seen.getOrPut(arena, id)).found_existing) return;
    if (duplicate.* == null or std.mem.lessThan(u8, id, duplicate.*.?)) duplicate.* = id;
}

test "distinct raw paths may have the same discovered ID and duplicate order is deterministic" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var duplicate: ?[]const u8 = null;
    for ([_][]const u8{ "tests/z.xsh", "tests/a\x80.xsh", "tests/z.xsh", "tests/a\x81.xsh" }) |path|
        try recordDiscovered(arena, &seen, &duplicate, try identifier(arena, path, "chosen"));
    try std.testing.expectEqual(@as(usize, 2), seen.count());
    try std.testing.expectEqualStrings("tests/a\xef\xbf\xbd.xsh::chosen", duplicate.?);
    try std.testing.expect(!seen.contains("tests/good.xsh::missing"));
}

test "lossy UTF-8 test paths retain valid scalars and invalid prefix boundaries" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const Case = struct { raw: []const u8, expected: []const u8 };
    for ([_]Case{
        .{ .raw = "tests/a\x80.xsh", .expected = "tests/a\xef\xbf\xbd.xsh" },
        .{ .raw = "tests/a\x81.xsh", .expected = "tests/a\xef\xbf\xbd.xsh" },
        .{ .raw = "valid-é-😀.xsh", .expected = "valid-é-😀.xsh" },
        .{ .raw = "a\xe2\x82z", .expected = "a\xef\xbf\xbdz" },
        .{ .raw = "a\xf0\x9f\x92", .expected = "a\xef\xbf\xbd" },
        .{ .raw = "\xed\xa0\x80", .expected = "\xef\xbf\xbd\xef\xbf\xbd\xef\xbf\xbd" },
        .{ .raw = "\xf4\x90\x80\x80", .expected = "\xef\xbf\xbd\xef\xbf\xbd\xef\xbf\xbd\xef\xbf\xbd" },
        .{ .raw = "\xc0\xaf", .expected = "\xef\xbf\xbd\xef\xbf\xbd" },
        .{ .raw = "a\xe0\xa0!", .expected = "a\xef\xbf\xbd!" },
    }) |case| try std.testing.expectEqualStrings(case.expected, try display(arena, case.raw));
    try std.testing.expectEqualStrings("tests/a\xef\xbf\xbd.xsh::chosen", try identifier(arena, "tests/a\x80.xsh", "chosen"));
}

test "opaque IDs need complete prefix discovery and ordinary IDs do not" {
    const id = "tests/gate.xsh::with\nnewline.xsh::chosen";
    try std.testing.expect(inFile(id, "tests/gate.xsh"));
    try std.testing.expect(inFile(id, "tests/gate.xsh::with\nnewline.xsh"));
    try std.testing.expect(!inFile(id, "tests/gate.xsh0"));
    try std.testing.expect(inFile("tests/a.xsh", "tests/a.xsh"));
    try std.testing.expect(!inFile("tests/a.xsh0::one", "tests/a.xsh"));
    try std.testing.expect(requiresInventory(&.{id}));
    try std.testing.expect(requiresInventory(&.{"tests/a\xef\xbf\xbd.xsh::chosen"}));
    try std.testing.expect(!requiresInventory(&.{ "tests/a.xsh::one", "tests/b\n.xsh::two" }));
}
