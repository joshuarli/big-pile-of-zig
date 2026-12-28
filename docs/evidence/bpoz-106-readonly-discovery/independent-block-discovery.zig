// Independent fixture matrix generated from the pinned Rust counter/record
// behavior with hosted BigInt arithmetic, not from the Zig implementation.
const std = @import("std");
const sys = @import("sys");
const testing = std.testing;
const Row = struct {
    name: []const u8,
    contents: [4]?[]const u8,
    expected_sectors: i64,
    expected_logical: i64,
    expected_size: i64,
    expected_removable: bool,
    expected_rotational: bool,
    has_partitions: bool,
};
const rows = [_]Row{
    .{ .name = "d00", .contents = .{ null, null, null, "0\n" }, .expected_sectors = 0, .expected_logical = 512, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = true },
    .{ .name = "d01", .contents = .{ "0\n", null, "0\n", "1_0\n" }, .expected_sectors = 0, .expected_logical = 512, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d02", .contents = .{ "12\r\n", null, "1\n", "1\n" }, .expected_sectors = 12, .expected_logical = 512, .expected_size = 6144, .expected_removable = true, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d03", .contents = .{ "\t+17\n", null, "-2\n", null }, .expected_sectors = 17, .expected_logical = 512, .expected_size = 8704, .expected_removable = true, .expected_rotational = false, .has_partitions = true },
    .{ .name = "d04", .contents = .{ "-7\n", null, "1_0\n", "-2\n" }, .expected_sectors = -7, .expected_logical = 512, .expected_size = -3584, .expected_removable = false, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d05", .contents = .{ "9223372036854775807\n", null, null, "0\n" }, .expected_sectors = 9223372036854775807, .expected_logical = 512, .expected_size = 9223372036854775807, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d06", .contents = .{ "-9223372036854775808\n", null, "0\n", "1_0\n" }, .expected_sectors = -9223372036854775808, .expected_logical = 512, .expected_size = -9223372036854775808, .expected_removable = false, .expected_rotational = false, .has_partitions = true },
    .{ .name = "d07", .contents = .{ "9223372036854775808\n", null, "1\n", "1\n" }, .expected_sectors = 0, .expected_logical = 512, .expected_size = 0, .expected_removable = true, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d08", .contents = .{ "4_096\n", null, "-2\n", null }, .expected_sectors = 0, .expected_logical = 512, .expected_size = 0, .expected_removable = true, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d09", .contents = .{ "   \n", null, "1_0\n", "-2\n" }, .expected_sectors = 0, .expected_logical = 512, .expected_size = 0, .expected_removable = false, .expected_rotational = true, .has_partitions = true },
    .{ .name = "d10", .contents = .{ null, "512\n", null, "0\n" }, .expected_sectors = 0, .expected_logical = 512, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d11", .contents = .{ "0\n", "512\n", "0\n", "1_0\n" }, .expected_sectors = 0, .expected_logical = 512, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d12", .contents = .{ "12\r\n", "512\n", "1\n", "1\n" }, .expected_sectors = 12, .expected_logical = 512, .expected_size = 6144, .expected_removable = true, .expected_rotational = true, .has_partitions = true },
    .{ .name = "d13", .contents = .{ "\t+17\n", "512\n", "-2\n", null }, .expected_sectors = 17, .expected_logical = 512, .expected_size = 8704, .expected_removable = true, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d14", .contents = .{ "-7\n", "512\n", "1_0\n", "-2\n" }, .expected_sectors = -7, .expected_logical = 512, .expected_size = -3584, .expected_removable = false, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d15", .contents = .{ "9223372036854775807\n", "512\n", null, "0\n" }, .expected_sectors = 9223372036854775807, .expected_logical = 512, .expected_size = 9223372036854775807, .expected_removable = false, .expected_rotational = false, .has_partitions = true },
    .{ .name = "d16", .contents = .{ "-9223372036854775808\n", "512\n", "0\n", "1_0\n" }, .expected_sectors = -9223372036854775808, .expected_logical = 512, .expected_size = -9223372036854775808, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d17", .contents = .{ "9223372036854775808\n", "512\n", "1\n", "1\n" }, .expected_sectors = 0, .expected_logical = 512, .expected_size = 0, .expected_removable = true, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d18", .contents = .{ "4_096\n", "512\n", "-2\n", null }, .expected_sectors = 0, .expected_logical = 512, .expected_size = 0, .expected_removable = true, .expected_rotational = false, .has_partitions = true },
    .{ .name = "d19", .contents = .{ "   \n", "512\n", "1_0\n", "-2\n" }, .expected_sectors = 0, .expected_logical = 512, .expected_size = 0, .expected_removable = false, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d20", .contents = .{ null, "4096\n", null, "0\n" }, .expected_sectors = 0, .expected_logical = 4096, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d21", .contents = .{ "0\n", "4096\n", "0\n", "1_0\n" }, .expected_sectors = 0, .expected_logical = 4096, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = true },
    .{ .name = "d22", .contents = .{ "12\r\n", "4096\n", "1\n", "1\n" }, .expected_sectors = 12, .expected_logical = 4096, .expected_size = 49152, .expected_removable = true, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d23", .contents = .{ "\t+17\n", "4096\n", "-2\n", null }, .expected_sectors = 17, .expected_logical = 4096, .expected_size = 69632, .expected_removable = true, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d24", .contents = .{ "-7\n", "4096\n", "1_0\n", "-2\n" }, .expected_sectors = -7, .expected_logical = 4096, .expected_size = -28672, .expected_removable = false, .expected_rotational = true, .has_partitions = true },
    .{ .name = "d25", .contents = .{ "9223372036854775807\n", "4096\n", null, "0\n" }, .expected_sectors = 9223372036854775807, .expected_logical = 4096, .expected_size = 9223372036854775807, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d26", .contents = .{ "-9223372036854775808\n", "4096\n", "0\n", "1_0\n" }, .expected_sectors = -9223372036854775808, .expected_logical = 4096, .expected_size = -9223372036854775808, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d27", .contents = .{ "9223372036854775808\n", "4096\n", "1\n", "1\n" }, .expected_sectors = 0, .expected_logical = 4096, .expected_size = 0, .expected_removable = true, .expected_rotational = true, .has_partitions = true },
    .{ .name = "d28", .contents = .{ "4_096\n", "4096\n", "-2\n", null }, .expected_sectors = 0, .expected_logical = 4096, .expected_size = 0, .expected_removable = true, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d29", .contents = .{ "   \n", "4096\n", "1_0\n", "-2\n" }, .expected_sectors = 0, .expected_logical = 4096, .expected_size = 0, .expected_removable = false, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d30", .contents = .{ null, "-1\n", null, "0\n" }, .expected_sectors = 0, .expected_logical = -1, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = true },
    .{ .name = "d31", .contents = .{ "0\n", "-1\n", "0\n", "1_0\n" }, .expected_sectors = 0, .expected_logical = -1, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d32", .contents = .{ "12\r\n", "-1\n", "1\n", "1\n" }, .expected_sectors = 12, .expected_logical = -1, .expected_size = -12, .expected_removable = true, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d33", .contents = .{ "\t+17\n", "-1\n", "-2\n", null }, .expected_sectors = 17, .expected_logical = -1, .expected_size = -17, .expected_removable = true, .expected_rotational = false, .has_partitions = true },
    .{ .name = "d34", .contents = .{ "-7\n", "-1\n", "1_0\n", "-2\n" }, .expected_sectors = -7, .expected_logical = -1, .expected_size = 7, .expected_removable = false, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d35", .contents = .{ "9223372036854775807\n", "-1\n", null, "0\n" }, .expected_sectors = 9223372036854775807, .expected_logical = -1, .expected_size = -9223372036854775807, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d36", .contents = .{ "-9223372036854775808\n", "-1\n", "0\n", "1_0\n" }, .expected_sectors = -9223372036854775808, .expected_logical = -1, .expected_size = 9223372036854775807, .expected_removable = false, .expected_rotational = false, .has_partitions = true },
    .{ .name = "d37", .contents = .{ "9223372036854775808\n", "-1\n", "1\n", "1\n" }, .expected_sectors = 0, .expected_logical = -1, .expected_size = 0, .expected_removable = true, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d38", .contents = .{ "4_096\n", "-1\n", "-2\n", null }, .expected_sectors = 0, .expected_logical = -1, .expected_size = 0, .expected_removable = true, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d39", .contents = .{ "   \n", "-1\n", "1_0\n", "-2\n" }, .expected_sectors = 0, .expected_logical = -1, .expected_size = 0, .expected_removable = false, .expected_rotational = true, .has_partitions = true },
    .{ .name = "d40", .contents = .{ null, "0\n", null, "0\n" }, .expected_sectors = 0, .expected_logical = 0, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d41", .contents = .{ "0\n", "0\n", "0\n", "1_0\n" }, .expected_sectors = 0, .expected_logical = 0, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d42", .contents = .{ "12\r\n", "0\n", "1\n", "1\n" }, .expected_sectors = 12, .expected_logical = 0, .expected_size = 0, .expected_removable = true, .expected_rotational = true, .has_partitions = true },
    .{ .name = "d43", .contents = .{ "\t+17\n", "0\n", "-2\n", null }, .expected_sectors = 17, .expected_logical = 0, .expected_size = 0, .expected_removable = true, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d44", .contents = .{ "-7\n", "0\n", "1_0\n", "-2\n" }, .expected_sectors = -7, .expected_logical = 0, .expected_size = 0, .expected_removable = false, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d45", .contents = .{ "9223372036854775807\n", "0\n", null, "0\n" }, .expected_sectors = 9223372036854775807, .expected_logical = 0, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = true },
    .{ .name = "d46", .contents = .{ "-9223372036854775808\n", "0\n", "0\n", "1_0\n" }, .expected_sectors = -9223372036854775808, .expected_logical = 0, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d47", .contents = .{ "9223372036854775808\n", "0\n", "1\n", "1\n" }, .expected_sectors = 0, .expected_logical = 0, .expected_size = 0, .expected_removable = true, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d48", .contents = .{ "4_096\n", "0\n", "-2\n", null }, .expected_sectors = 0, .expected_logical = 0, .expected_size = 0, .expected_removable = true, .expected_rotational = false, .has_partitions = true },
    .{ .name = "d49", .contents = .{ "   \n", "0\n", "1_0\n", "-2\n" }, .expected_sectors = 0, .expected_logical = 0, .expected_size = 0, .expected_removable = false, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d50", .contents = .{ null, "garbage\n", null, "0\n" }, .expected_sectors = 0, .expected_logical = 0, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d51", .contents = .{ "0\n", "garbage\n", "0\n", "1_0\n" }, .expected_sectors = 0, .expected_logical = 0, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = true },
    .{ .name = "d52", .contents = .{ "12\r\n", "garbage\n", "1\n", "1\n" }, .expected_sectors = 12, .expected_logical = 0, .expected_size = 0, .expected_removable = true, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d53", .contents = .{ "\t+17\n", "garbage\n", "-2\n", null }, .expected_sectors = 17, .expected_logical = 0, .expected_size = 0, .expected_removable = true, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d54", .contents = .{ "-7\n", "garbage\n", "1_0\n", "-2\n" }, .expected_sectors = -7, .expected_logical = 0, .expected_size = 0, .expected_removable = false, .expected_rotational = true, .has_partitions = true },
    .{ .name = "d55", .contents = .{ "9223372036854775807\n", "garbage\n", null, "0\n" }, .expected_sectors = 9223372036854775807, .expected_logical = 0, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d56", .contents = .{ "-9223372036854775808\n", "garbage\n", "0\n", "1_0\n" }, .expected_sectors = -9223372036854775808, .expected_logical = 0, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d57", .contents = .{ "9223372036854775808\n", "garbage\n", "1\n", "1\n" }, .expected_sectors = 0, .expected_logical = 0, .expected_size = 0, .expected_removable = true, .expected_rotational = true, .has_partitions = true },
    .{ .name = "d58", .contents = .{ "4_096\n", "garbage\n", "-2\n", null }, .expected_sectors = 0, .expected_logical = 0, .expected_size = 0, .expected_removable = true, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d59", .contents = .{ "   \n", "garbage\n", "1_0\n", "-2\n" }, .expected_sectors = 0, .expected_logical = 0, .expected_size = 0, .expected_removable = false, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d60", .contents = .{ null, "\xff", null, "0\n" }, .expected_sectors = 0, .expected_logical = 512, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = true },
    .{ .name = "d61", .contents = .{ "0\n", "\xff", "0\n", "1_0\n" }, .expected_sectors = 0, .expected_logical = 512, .expected_size = 0, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d62", .contents = .{ "12\r\n", "\xff", "1\n", "1\n" }, .expected_sectors = 12, .expected_logical = 512, .expected_size = 6144, .expected_removable = true, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d63", .contents = .{ "\t+17\n", "\xff", "-2\n", null }, .expected_sectors = 17, .expected_logical = 512, .expected_size = 8704, .expected_removable = true, .expected_rotational = false, .has_partitions = true },
    .{ .name = "d64", .contents = .{ "-7\n", "\xff", "1_0\n", "-2\n" }, .expected_sectors = -7, .expected_logical = 512, .expected_size = -3584, .expected_removable = false, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d65", .contents = .{ "9223372036854775807\n", "\xff", null, "0\n" }, .expected_sectors = 9223372036854775807, .expected_logical = 512, .expected_size = 9223372036854775807, .expected_removable = false, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d66", .contents = .{ "-9223372036854775808\n", "\xff", "0\n", "1_0\n" }, .expected_sectors = -9223372036854775808, .expected_logical = 512, .expected_size = -9223372036854775808, .expected_removable = false, .expected_rotational = false, .has_partitions = true },
    .{ .name = "d67", .contents = .{ "9223372036854775808\n", "\xff", "1\n", "1\n" }, .expected_sectors = 0, .expected_logical = 512, .expected_size = 0, .expected_removable = true, .expected_rotational = true, .has_partitions = false },
    .{ .name = "d68", .contents = .{ "4_096\n", "\xff", "-2\n", null }, .expected_sectors = 0, .expected_logical = 512, .expected_size = 0, .expected_removable = true, .expected_rotational = false, .has_partitions = false },
    .{ .name = "d69", .contents = .{ "   \n", "\xff", "1_0\n", "-2\n" }, .expected_sectors = 0, .expected_logical = 512, .expected_size = 0, .expected_removable = false, .expected_rotational = true, .has_partitions = true },
};
const fields = [_][]const u8{ "size", "queue/logical_block_size", "removable", "queue/rotational" };

test "block discovery independent counter and partition matrix" {
    const alloc = testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var i: usize = rows.len;
    while (i > 0) {
        i -= 1;
        const row = rows[i];
        const queue = try std.fs.path.join(alloc, &.{ row.name, "queue" });
        defer alloc.free(queue);
        try tmp.dir.createDirPath(testing.io, queue);
        for (row.contents, fields) |data, field| {
            if (data) |bytes| {
                const file = try std.fs.path.join(alloc, &.{ row.name, field });
                defer alloc.free(file);
                try tmp.dir.writeFile(testing.io, .{ .sub_path = file, .data = bytes });
            }
        }
        if (row.has_partitions) {
            for ([_][]const u8{ "p2", "p10" }) |name| {
                const partdir = try std.fs.path.join(alloc, &.{ row.name, name });
                defer alloc.free(partdir);
                try tmp.dir.createDirPath(testing.io, partdir);
                const marker = try std.fs.path.join(alloc, &.{ partdir, "partition" });
                defer alloc.free(marker);
                try tmp.dir.writeFile(testing.io, .{ .sub_path = marker, .data = "marker\n" });
            }
        }
    }
    const rel = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer alloc.free(rel);
    const root = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, rel, alloc);
    defer alloc.free(root);
    const result = try sys.linux.block_discovery.discover(alloc, testing.io, root);
    defer sys.linux.block_discovery.freeDevices(alloc, result);
    try testing.expectEqual(rows.len, result.len);
    for (rows, result) |expected, got| {
        try testing.expectEqualStrings(expected.name, got.name);
        const path = try std.fmt.allocPrint(alloc, "/dev/{s}", .{expected.name});
        defer alloc.free(path);
        try testing.expectEqualStrings(path, got.path);
        try testing.expectEqual(expected.expected_sectors, got.sectors);
        try testing.expectEqual(expected.expected_logical, got.sector_size);
        try testing.expectEqual(expected.expected_size, got.size);
        try testing.expectEqual(expected.expected_removable, got.removable);
        try testing.expectEqual(expected.expected_rotational, got.rotational);
        try testing.expectEqual(expected.has_partitions, got.partitioned);
        try testing.expectEqual(@as(usize, if (expected.has_partitions) 2 else 0), got.partitions.len);
        if (expected.has_partitions) {
            try testing.expectEqualStrings("/dev/p10", got.partitions[0]);
            try testing.expectEqualStrings("/dev/p2", got.partitions[1]);
        }
    }
}
