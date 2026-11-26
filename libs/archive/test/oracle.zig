const std = @import("std");
const listing = @import("listing.zig");

const Case = struct { name: []const u8, format: listing.Format, archive: []const u8, expected: []const u8 };

const cases = [_]Case{
    .{ .name = "7zz-deflate.zip", .format = .zip, .archive = "testdata/zip/7zz-deflate.zip", .expected = "test/oracle/7zz-deflate.zip.txt" },
    .{ .name = "7zz.tar", .format = .tar, .archive = "testdata/tar/7zz.tar", .expected = "test/oracle/7zz.tar.txt" },
    .{ .name = "bsdtar-deflate.zip", .format = .zip, .archive = "testdata/zip/bsdtar-deflate.zip", .expected = "test/oracle/bsdtar-deflate.zip.txt" },
    .{ .name = "bsdtar-gnutar.tar", .format = .tar, .archive = "testdata/tar/bsdtar-gnutar.tar", .expected = "test/oracle/bsdtar-gnutar.tar.txt" },
    .{ .name = "bsdtar-pax.tar", .format = .tar, .archive = "testdata/tar/bsdtar-pax.tar", .expected = "test/oracle/bsdtar-pax.tar.txt" },
    .{ .name = "bsdtar-store.zip", .format = .zip, .archive = "testdata/zip/bsdtar-store.zip", .expected = "test/oracle/bsdtar-store.zip.txt" },
    .{ .name = "bsdtar-ustar.tar", .format = .tar, .archive = "testdata/tar/bsdtar-ustar.tar", .expected = "test/oracle/bsdtar-ustar.tar.txt" },
    .{ .name = "bsdtar-v7tar.tar", .format = .tar, .archive = "testdata/tar/bsdtar-v7tar.tar", .expected = "test/oracle/bsdtar-v7tar.tar.txt" },
    .{ .name = "go-deflate.zip", .format = .zip, .archive = "testdata/zip/go-deflate.zip", .expected = "test/oracle/go-deflate.zip.txt" },
    .{ .name = "go-pax.tar", .format = .tar, .archive = "testdata/tar/go-pax.tar", .expected = "test/oracle/go-pax.tar.txt" },
    .{ .name = "gtar-gnu.tar", .format = .tar, .archive = "testdata/tar/gtar-gnu.tar", .expected = "test/oracle/gtar-gnu.tar.txt" },
    .{ .name = "gtar-oldgnu.tar", .format = .tar, .archive = "testdata/tar/gtar-oldgnu.tar", .expected = "test/oracle/gtar-oldgnu.tar.txt" },
    .{ .name = "gtar-pax.tar", .format = .tar, .archive = "testdata/tar/gtar-pax.tar", .expected = "test/oracle/gtar-pax.tar.txt" },
    .{ .name = "gtar-posix.tar", .format = .tar, .archive = "testdata/tar/gtar-posix.tar", .expected = "test/oracle/gtar-posix.tar.txt" },
    .{ .name = "gtar-ustar.tar", .format = .tar, .archive = "testdata/tar/gtar-ustar.tar", .expected = "test/oracle/gtar-ustar.tar.txt" },
    .{ .name = "gtar-v7.tar", .format = .tar, .archive = "testdata/tar/gtar-v7.tar", .expected = "test/oracle/gtar-v7.tar.txt" },
    .{ .name = "infozip-deflate.zip", .format = .zip, .archive = "testdata/zip/infozip-deflate.zip", .expected = "test/oracle/infozip-deflate.zip.txt" },
    .{ .name = "infozip-store.zip", .format = .zip, .archive = "testdata/zip/infozip-store.zip", .expected = "test/oracle/infozip-store.zip.txt" },
    .{ .name = "infozip-zip64.zip", .format = .zip, .archive = "testdata/zip/infozip-zip64.zip", .expected = "test/oracle/infozip-zip64.zip.txt" },
    .{ .name = "python-deflate.zip", .format = .zip, .archive = "testdata/zip/python-deflate.zip", .expected = "test/oracle/python-deflate.zip.txt" },
    .{ .name = "python-gnu.tar", .format = .tar, .archive = "testdata/tar/python-gnu.tar", .expected = "test/oracle/python-gnu.tar.txt" },
    .{ .name = "python-pax.tar", .format = .tar, .archive = "testdata/tar/python-pax.tar", .expected = "test/oracle/python-pax.tar.txt" },
    .{ .name = "python-store.zip", .format = .zip, .archive = "testdata/zip/python-store.zip", .expected = "test/oracle/python-store.zip.txt" },
};

fn read(path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, std.testing.allocator, .limited(4 * 1024 * 1024));
}

test "listings match the pinned XSH baseline" {
    const gpa = std.testing.allocator;
    for (cases) |case| {
        const bytes = try read(case.archive);
        defer gpa.free(bytes);
        const expected = try read(case.expected);
        defer gpa.free(expected);
        var got: std.Io.Writer.Allocating = .init(gpa);
        defer got.deinit();
        try listing.write(gpa, bytes, case.format, &got.writer);
        if (!std.mem.eql(u8, expected, got.written())) {
            std.debug.print("{s}: expected\n{s}got\n{s}", .{ case.name, expected, got.written() });
            return error.TestExpectedEqual;
        }
    }
}
