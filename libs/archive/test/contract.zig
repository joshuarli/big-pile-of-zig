const std = @import("std");
const archive = @import("archive");
const support = @import("support.zig");

const TarCase = struct { header: archive.tar.Writer.Header, body: []const u8 };

fn tarBytes(gpa: std.mem.Allocator, cases: []const TarCase) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    var writer: archive.tar.Writer = .init(&out.writer, &.{}, .{});
    for (cases) |case| try writer.add(case.header, case.body);
    try writer.finish();
    return out.toOwnedSlice();
}

fn tarReader(input: *std.Io.Reader, bytes: []const u8) archive.tar.Reader {
    input.* = .fixed(bytes);
    return archive.tar.Reader.init(std.testing.allocator, input, &.{}, .{});
}

test "xsh@88c37ad: tar_lists_entries_with_metadata_and_complete_structure" {
    const gpa = std.testing.allocator;
    const bytes = try tarBytes(gpa, &.{
        .{ .header = .{ .entry = .{ .name = "a.txt", .size = 5, .mode = 0o644, .mtime = archive.Entry.seconds(1_700_000_000) } }, .body = "alpha" },
        .{ .header = .{ .entry = .{ .name = "dir/b.txt", .size = 6, .mode = 0o644, .mtime = archive.Entry.seconds(1_700_000_000) } }, .body = "bravo!" },
    });
    defer gpa.free(bytes);
    var input_state: std.Io.Reader = undefined;
    var tr = tarReader(&input_state, bytes);
    defer tr.deinit();
    const a = (try tr.next()).?;
    try std.testing.expectEqualStrings("a.txt", a.name);
    try std.testing.expectEqual(@as(i96, 1_700_000_000), @divFloor(a.mtime.?.nanoseconds, std.time.ns_per_s));
    try std.testing.expectEqual(@as(u32, 0o644), a.mode.?);
    const b = (try tr.next()).?;
    try std.testing.expectEqualStrings("dir/b.txt", b.name);
    try std.testing.expectEqual(@as(u64, 6), b.size);
    try std.testing.expectEqual(@as(?archive.Entry, null), try tr.next());
}

test "xsh@88c37ad: tar_keeps_non_utf8_names_and_link_targets_as_bytes" {
    const gpa = std.testing.allocator;
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    var writer: archive.tar.Writer = .init(&out.writer, &.{}, .{ .format = .gnu });
    try writer.add(.{ .entry = .{ .kind = .symlink, .name = "link\xff", .link = "target\xfe", .mode = 0o777 } }, "");
    try writer.finish();
    var input_state: std.Io.Reader = undefined;
    var tr = tarReader(&input_state, out.written());
    defer tr.deinit();
    const entry = (try tr.next()).?;
    try std.testing.expectEqualStrings("link\xff", entry.name);
    try std.testing.expectEqualStrings("target\xfe", entry.link);
    try std.testing.expectEqual(archive.Entry.Kind.symlink, entry.kind);
}

test "xsh@88c37ad: tar_reads_gnu_long_names_and_pax_names" {
    const gpa = std.testing.allocator;
    const long = support.rep('d', 180);
    var gnu: std.Io.Writer.Allocating = .init(gpa);
    defer gnu.deinit();
    var writer: archive.tar.Writer = .init(&gnu.writer, &.{}, .{ .format = .gnu });
    try writer.add(.{ .entry = .{ .name = &long, .size = 1 } }, "x");
    try writer.finish();
    var input_gnu_state: std.Io.Reader = undefined;
    var gnu_tr = tarReader(&input_gnu_state, gnu.written());
    defer gnu_tr.deinit();
    try std.testing.expectEqualStrings(&long, (try gnu_tr.next()).?.name);

    var pax: std.Io.Writer.Allocating = .init(gpa);
    defer pax.deinit();
    var pax_writer: archive.tar.Writer = .init(&pax.writer, &.{}, .{});
    try pax_writer.add(.{ .entry = .{ .name = "pax/path/name", .size = 2, .mode = 0o600, .mtime = .{ .nanoseconds = 1_234_500_000_000 } }, .exact_times = true }, "hi");
    try pax_writer.finish();
    var input_pax_state: std.Io.Reader = undefined;
    var pax_tr = tarReader(&input_pax_state, pax.written());
    defer pax_tr.deinit();
    const pax_entry = (try pax_tr.next()).?;
    try std.testing.expectEqualStrings("pax/path/name", pax_entry.name);
    try std.testing.expectEqual(@as(i96, 1234), @divFloor(pax_entry.mtime.?.nanoseconds, std.time.ns_per_s));
}

test "xsh@88c37ad: a_pax_sparse_member_is_an_unsupported_entry_not_a_regular_file" {
    const gpa = std.testing.allocator;
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    var writer: archive.tar.Writer = .init(&out.writer, &.{}, .{});
    try writer.add(.{
        .entry = .{ .name = "GNUSparseFile.0/sparse", .size = 2, .mode = 0o600 },
        .records = &.{
            .{ .key = "GNU.sparse.size", .value = "1048576" },
            .{ .key = "GNU.sparse.map", .value = "0,2" },
            .{ .key = "GNU.sparse.name", .value = "sparse" },
        },
    }, "hi");
    try writer.finish();
    var input_state: std.Io.Reader = undefined;
    var tr = tarReader(&input_state, out.written());
    defer tr.deinit();
    const entry = (try tr.next()).?;
    try std.testing.expectEqual(archive.Entry.Kind.other, entry.kind);
}

test "xsh@88c37ad: tar_without_end_of_archive_blocks_is_truncated" {
    const gpa = std.testing.allocator;
    const bytes = try tarBytes(gpa, &.{.{ .header = .{ .entry = .{ .name = "a", .size = 5 } }, .body = "a" }});
    defer gpa.free(bytes);
    var input_state: std.Io.Reader = undefined;
    var tr = tarReader(&input_state, bytes[0..1024]);
    defer tr.deinit();
    try std.testing.expect((try tr.next()) != null);
    try std.testing.expectError(error.Truncated, tr.next());
}

test "xsh@88c37ad: tar_header_checksum_and_trailing_data_are_corrupt" {
    const gpa = std.testing.allocator;
    const bytes = try tarBytes(gpa, &.{.{ .header = .{ .entry = .{ .name = "a", .size = 5 } }, .body = "a" }});
    defer gpa.free(bytes);
    var bad = try gpa.dupe(u8, bytes);
    defer gpa.free(bad);
    bad[0] ^= 0x01;
    var input_state: std.Io.Reader = undefined;
    var tr = tarReader(&input_state, bad);
    defer tr.deinit();
    try std.testing.expectError(error.Invalid, tr.next());

    var trailing: std.Io.Writer.Allocating = .init(gpa);
    defer trailing.deinit();
    try trailing.writer.writeAll(bytes);
    try trailing.writer.writeAll("appended payload");
    var input_trailing_state: std.Io.Reader = undefined;
    var trailing_tr = tarReader(&input_trailing_state, trailing.written());
    defer trailing_tr.deinit();
    _ = (try trailing_tr.next()).?;
    try std.testing.expectError(error.Invalid, trailing_tr.next());
}

test "xsh@88c37ad: zip_detects_a_corrupted_body_when_it_is_read" {
    const gpa = std.testing.allocator;
    const bytes = try support.buildZip(gpa, &.{.{ .name = "stored.txt", .body = "alpha beta gamma delta" }});
    defer gpa.free(bytes);
    var broken = try gpa.dupe(u8, bytes);
    defer gpa.free(broken);
    const at = std.mem.indexOf(u8, broken, "alpha").?;
    broken[at] = 'A';
    var zip = try archive.zip.Archive.open(gpa, .{ .memory = broken }, .{});
    defer zip.deinit();
    var it = zip.iterate();
    const record = it.next().?;
    var contents: archive.zip.Archive.Contents = undefined;
    try zip.contents(&contents, record, &.{}, .{});
    defer contents.deinit();
    var sink_buffer: [64]u8 = undefined;
    var sink: std.Io.Writer.Discarding = .init(&sink_buffer);
    try std.testing.expectError(error.ReadFailed, contents.reader().streamRemaining(&sink.writer));
    try std.testing.expectEqual(error.CrcMismatch, contents.err().?);
}

test "xsh@88c37ad: an unsupported zip method is refused when contents open" {
    const gpa = std.testing.allocator;
    const bytes = try support.buildZip(gpa, &.{.{ .name = "a", .body = "aaaa" }});
    defer gpa.free(bytes);
    std.mem.writeInt(u16, bytes[8..10], 12, .little);
    const central = std.mem.findLast(u8, bytes, "PK\x01\x02").?;
    std.mem.writeInt(u16, bytes[central + 10 ..][0..2], 12, .little);
    var zip = try archive.zip.Archive.open(gpa, .{ .memory = bytes }, .{});
    defer zip.deinit();
    var it = zip.iterate();
    const record = it.next().?;
    var contents: archive.zip.Archive.Contents = undefined;
    try std.testing.expectError(error.UnsupportedMethod, zip.contents(&contents, record, &.{}, .{}));
}

test "xsh@88c37ad: zip symlink targets and modes are listed" {
    const gpa = std.testing.allocator;
    const bytes = try support.buildZip(gpa, &.{
        .{ .name = "dir/", .mode = 0o040755 },
        .{ .name = "dir/a.txt", .body = "alpha", .mode = 0o100640 },
        .{ .name = "link", .body = "dir/a.txt", .mode = 0o120777 },
    });
    defer gpa.free(bytes);
    var zip = try archive.zip.Archive.open(gpa, .{ .memory = bytes }, .{});
    defer zip.deinit();
    var it = zip.iterate();
    const dir = it.next().?;
    try std.testing.expectEqual(archive.Entry.Kind.directory, dir.entry.kind);
    try std.testing.expectEqual(@as(u32, 0o755), dir.entry.mode.?);
    _ = it.next().?;
    const link = it.next().?;
    const target = try support.readAll(gpa, &zip, link);
    defer gpa.free(target);
    try std.testing.expectEqualStrings("dir/a.txt", target);
}
