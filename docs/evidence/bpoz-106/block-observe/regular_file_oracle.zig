//! Isolated native host adapter qualification against the pinned Rust oracle.
//! fixture = libs/sys/src/linux/device_signatures_fixture.zig.
const std = @import("std");
const host = @import("host");
const fixture = @import("fixture");
const testing = std.testing;

test "replay every exact persisted Rust ordinary-file signature row through native host" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    const path = try std.Io.Dir.path.joinZ(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "owned.img" });
    defer testing.allocator.free(path);
    for (fixture.cases) |case| {
        const file = try tmp.dir.createFile(io, "owned.img", .{ .read = true, .exclusive = true });
        defer file.close(io);
        defer tmp.dir.deleteFile(io, "owned.img") catch unreachable;
        try file.setLength(io, case.size);
        for (case.patches) |patch| try file.writePositionalAll(io, patch.bytes, patch.offset);
        const before = try file.stat(io);
        try testing.expect(before.kind == .file);
        try testing.expectEqual(case.size, before.size);
        const found = switch (host.scan(path)) {
            .matches => |matches| matches,
            .failure => return error.TestUnexpectedResult,
        };
        testing.expectEqual(case.expected.len, found.items().len) catch |err| {
            std.debug.print("oracle row {s}\n", .{case.name});
            return err;
        };
        for (found.items(), case.expected) |item, expected| {
            try testing.expectEqual(expected.offset, item.offset);
            try testing.expectEqualStrings(expected.filesystem, @tagName(item.format));
            try testing.expectEqualStrings(expected.kind, item.kind.name());
            try testing.expectEqualStrings(expected.magic, item.magic);
        }
        const after = try file.stat(io);
        try testing.expectEqual(before.size, after.size);
        for (case.patches) |patch| {
            const current = try testing.allocator.alloc(u8, patch.bytes.len);
            defer testing.allocator.free(current);
            try testing.expectEqual(current.len, try file.readPositionalAll(io, current, patch.offset));
            try testing.expectEqualSlices(u8, patch.bytes, current);
        }
    }
    std.debug.print("{d} exact Rust oracle rows through real native regular-file reads\n", .{fixture.cases.len});
}
