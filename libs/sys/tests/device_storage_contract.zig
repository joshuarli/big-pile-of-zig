//! Exercise the integrated pure storage writer and independent reader on
//! caller-owned images. No host file/device operation occurs in these tests.

const std = @import("std");
const sys = @import("sys");
const partition = sys.linux.partition;
const signatures = sys.linux.device_signatures;
const swap = sys.linux.swap_layout;
const testing = std.testing;

const disk_guid = "01234567-89ab-cdef-8012-3456789abcde";
const part_guid = "11223344-5566-7788-99aa-bbccddeeff00";
const linux_kind = "0fc63daf-8483-4772-8e79-3d69d8477de4";

fn scan(image: []const u8, sector_size: u16) !signatures.Matches {
    return signatures.scan(signatures.BytesReader{ .bytes = image }, image.len, sector_size);
}

fn expectGpt(image: []const u8, sector_size: u16) !void {
    const found = try scan(image, sector_size);
    const matches = found.items();
    try testing.expectEqual(@as(usize, 3), matches.len);
    try testing.expectEqual(signatures.Format.dos, matches[0].format);
    try testing.expectEqual(@as(u64, 510), matches[0].offset);
    try testing.expectEqual(signatures.Format.gpt, matches[1].format);
    try testing.expectEqual(@as(u64, sector_size), matches[1].offset);
    try testing.expectEqual(signatures.Format.gpt, matches[2].format);
    try testing.expectEqual(@as(u64, image.len - sector_size), matches[2].offset);
}

test "partition writer and independent scanner agree on exact GPT and DOS transitions" {
    var image: [131072]u8 = @splat(0xa5);
    const gpt = partition.Table{
        .label = .gpt,
        .id = disk_guid,
        .sector_size = 512,
        .partitions = &.{.{
            .index = 1,
            .start = 64,
            .end = 127,
            .size = 64,
            .kind = linux_kind,
            .uuid = part_guid,
            .name = "owned",
        }},
    };
    try partition.writeFixture(&image, 512, gpt, &.{});
    try expectGpt(&image, 512);

    // A primary array mutation must not invalidate the independent backup.
    image[2 * 512 + 56] ^= 0x80;
    const partial = try scan(&image, 512);
    try testing.expectEqual(@as(usize, 2), partial.items().len);
    try testing.expectEqual(signatures.Format.dos, partial.items()[0].format);
    try testing.expectEqual(signatures.Format.gpt, partial.items()[1].format);
    try testing.expectEqual(@as(u64, image.len - 512), partial.items()[1].offset);

    const dos = partition.Table{
        .label = .dos,
        .id = "0x87654321",
        .sector_size = 512,
        .partitions = &.{.{ .index = 1, .start = 64, .end = 127, .size = 64, .kind = "83" }},
    };
    try partition.writeFixture(&image, 512, dos, &.{});
    const final = try scan(&image, 512);
    try testing.expectEqual(@as(usize, 1), final.items().len);
    try testing.expectEqual(signatures.Format.dos, final.items()[0].format);
    try testing.expectEqual(@as(u64, 510), final.items()[0].offset);
}

test "4 KiB logical-sector writer/scanner model and swap layout remain independent" {
    var image: [262144]u8 = @splat(0x73);
    const table = partition.Table{
        .label = .gpt,
        .id = disk_guid,
        .sector_size = 4096,
        .partitions = &.{.{
            .index = 1,
            .start = 6,
            .end = 58,
            .size = 53,
            .kind = linux_kind,
            .uuid = part_guid,
            .name = "owned",
        }},
    };
    try partition.writeFixture(&image, 4096, table, &.{});
    try expectGpt(&image, 4096);

    // Swap initialization belongs on a separate caller-owned image, not a
    // partition-table image. Logical sectors and memory pages are distinct.
    var swap_image: [10 * 16384]u8 = @splat(0x73);
    try swap.writeFixture(&swap_image, 16384, @splat(0x42));
    const found = signatures.scanBytes(&swap_image);
    try testing.expectEqual(@as(usize, 1), found.items().len);
    try testing.expectEqual(signatures.Format.swap, found.items()[0].format);
    try testing.expectEqual(@as(u64, 16384 - 10), found.items()[0].offset);
}
