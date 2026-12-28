//! Standalone actual native replay of the pinned Rust regular-file tag oracle.
const std = @import("std");
const host = @import("host");
const fixture = @import("fixture");
const testing = std.testing;

test "blkid native host replays actual pinned Rust regular-file oracle" {
    try testing.expectEqual(fixture.page, std.heap.pageSize());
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
        const expected_image = try testing.allocator.alloc(u8, @intCast(case.size));
        defer testing.allocator.free(expected_image);
        @memset(expected_image, 0);
        for (case.patches) |patch| {
            try file.writePositionalAll(io, patch.bytes, patch.offset);
            const offset: usize = @intCast(patch.offset);
            @memcpy(expected_image[offset..][0..patch.bytes.len], patch.bytes);
        }
        const actual = try host.blkid(testing.allocator, path);
        testing.expect(actual == .info) catch |err| {
            std.debug.print("unexpected failure in {s}\n", .{case.name});
            return err;
        };
        const info = actual.info;
        testing.expectEqualStrings(case.expected.format, if (info.format == .none) "" else @tagName(info.format)) catch |err| {
            std.debug.print("format in {s}\n", .{case.name});
            return err;
        };
        testing.expectEqualStrings(case.expected.label, info.label.items()) catch |err| {
            std.debug.print("label in {s}\n", .{case.name});
            return err;
        };
        try testing.expectEqualStrings(case.expected.uuid, info.uuid.items());
        try testing.expectEqualStrings(case.expected.part_table_type, if (info.table == .none) "" else @tagName(info.table));
        try testing.expectEqualStrings(case.expected.part_entry_uuid, info.partition_uuid.items());
        const stat = try file.stat(io);
        try testing.expectEqual(case.size, stat.size);
        try testing.expect(stat.kind == .file);
        const actual_image = try testing.allocator.alloc(u8, expected_image.len);
        defer testing.allocator.free(actual_image);
        try testing.expectEqual(expected_image.len, try file.readPositionalAll(io, actual_image, 0));
        try testing.expectEqualSlices(u8, expected_image, actual_image);
    }
    std.debug.print("{d} actual Rust regular-file metadata hints matched native host\n", .{fixture.cases.len});
}
