const std = @import("std");
const archive = @import("archive");
const support = @import("support.zig");

test "hold: a pax archive round-trips" {
    const gpa = std.testing.allocator;
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    var tw: archive.tar.Writer = .init(&out.writer, &.{}, .{});
    try tw.add(.{ .entry = .{ .name = "a.txt", .size = 5, .mode = 0o644 } }, "hello");
    try tw.add(.{ .entry = .{ .name = "dir/", .kind = .directory } }, "");
    const long = "d/" ++ support.rep('x', 200);
    try tw.add(.{ .entry = .{ .name = long, .mtime = .{ .nanoseconds = 1_500_000_000 } }, .exact_times = true }, "long");
    try tw.finish();
    try std.testing.expectEqual(@as(usize, 0), out.written().len % 10240);

    var input: std.Io.Reader = .fixed(out.written());
    var tr: archive.tar.Reader = .init(gpa, &input, &.{}, .{});
    defer tr.deinit();
    const a = (try tr.next()).?;
    try std.testing.expectEqualStrings("a.txt", a.name);
    try std.testing.expectEqual(@as(u64, 5), a.size);
    var buf: [16]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    _ = try tr.contents().streamRemaining(&w);
    try std.testing.expectEqualStrings("hello", w.buffered());
    const d = (try tr.next()).?;
    try std.testing.expectEqual(archive.Entry.Kind.directory, d.kind);
    const l = (try tr.next()).?;
    try std.testing.expectEqualStrings(long, l.name);
    try std.testing.expectEqual(@as(i96, 1_500_000_000), l.mtime.?.nanoseconds);
    try std.testing.expectEqual(@as(?archive.Entry, null), try tr.next());
}

test "hold: a zip name without the UTF-8 flag keeps its raw bytes" {
    const gpa = std.testing.allocator;
    const bytes = try support.buildZip(gpa, &.{
        .{ .name = "Gr\x81\xe1e.txt", .body = "dos", .made_by = 0x0014, .utf8 = false },
        .{ .name = "Gr\x81\xe1e.txt", .body = "unix", .made_by = 0x031e, .utf8 = false },
        .{ .name = "Gr\u{fc}\u{df}e.txt", .body = "utf8", .made_by = 0x0014, .utf8 = false },
    });
    defer gpa.free(bytes);
    var zip = try archive.zip.Archive.open(gpa, .{ .memory = bytes }, .{});
    defer zip.deinit();
    var it = zip.iterate();
    const dos = it.next().?;
    try std.testing.expectEqualStrings("Gr\u{fc}\u{df}e.txt", dos.entry.name);
    try std.testing.expectEqual(archive.Entry.Encoding.utf8, dos.entry.encoding);
    try std.testing.expectEqualStrings("Gr\x81\xe1e.txt", dos.raw_name);
    const unix = it.next().?;
    try std.testing.expectEqualStrings("Gr\x81\xe1e.txt", unix.entry.name);
    try std.testing.expectEqual(archive.Entry.Encoding.unspecified, unix.entry.encoding);
    const utf8 = it.next().?;
    try std.testing.expectEqualStrings("Gr\u{fc}\u{df}e.txt", utf8.entry.name);
    try std.testing.expectEqual(archive.Entry.Encoding.utf8, utf8.entry.encoding);
    try std.testing.expect(zip.find("Gr\u{fc}\u{df}e.txt") != null);
}

test "hold: a stored zip entry reads its declared bytes with its CRC" {
    const gpa = std.testing.allocator;
    const bytes = try support.buildZip(gpa, &.{
        .{ .name = "a.txt", .body = "hello hello hello hello" },
        .{ .name = "dir/", .mode = 0o040755 },
        .{ .name = "link", .body = "a.txt", .mode = 0o120777 },
    });
    defer gpa.free(bytes);
    var zip = try archive.zip.Archive.open(gpa, .{ .memory = bytes }, .{});
    defer zip.deinit();
    try std.testing.expectEqual(@as(u64, 3), zip.len());
    var it = zip.iterate();
    const a = it.next().?;
    const body = try support.readAll(gpa, &zip, a);
    defer gpa.free(body);
    try std.testing.expectEqualStrings("hello hello hello hello", body);
    const dir = it.next().?;
    try std.testing.expectEqual(archive.Entry.Kind.directory, dir.entry.kind);
    const link = it.next().?;
    try std.testing.expectEqual(archive.Entry.Kind.symlink, link.entry.kind);
    const target = try support.readAll(gpa, &zip, link);
    defer gpa.free(target);
    try std.testing.expectEqualStrings("a.txt", target);
}

test "hold: overlapping zip entries are refused when the archive is opened" {
    const gpa = std.testing.allocator;
    const bytes = try support.buildZip(gpa, &.{
        .{ .name = "a", .body = "aaaa" },
        .{ .name = "b", .body = "bbbb" },
    });
    defer gpa.free(bytes);
    const dir = std.mem.findLast(u8, bytes, "PK\x01\x02").?;
    std.mem.writeInt(u32, bytes[dir + 42 ..][0..4], 0, .little);
    var diag: archive.Diagnostic = .{};
    try std.testing.expectError(error.Overlap, archive.zip.Archive.open(gpa, .{ .memory = bytes }, .{ .diagnostic = &diag }));
    try std.testing.expectEqual(archive.Diagnostic.Reason.overlap, diag.reason);
}

const Fnv = struct {
    h: u64 = 0xcbf29ce484222325,
    n: u64 = 0,

    fn update(f: *Fnv, bytes: []const u8) void {
        for (bytes) |byte| f.h = (f.h ^ byte) *% 0x100000001b3;
        f.n += bytes.len;
    }
};

fn readFixture(gpa: std.mem.Allocator, path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, gpa, .limited(4 * 1024 * 1024));
}

fn hashBody(reader: *std.Io.Reader, size: u64, fnv: *Fnv) !void {
    var buffer: [4096]u8 = undefined;
    var left = size;
    while (left != 0) {
        const want: usize = @intCast(@min(left, buffer.len));
        const got = try reader.readSliceShort(buffer[0..want]);
        if (got == 0) return error.Truncated;
        fnv.update(buffer[0..got]);
        left -= got;
    }
}

fn manifestLine(out: *std.Io.Writer, kind: archive.Entry.Kind, fnv: Fnv, mode: u32, secs: i96, name: []const u8, link: []const u8) !void {
    try out.print("{s} {d} {o} {d} {x:0>16} {s}\t{s}\n", .{ @tagName(kind), fnv.n, mode, secs, fnv.h, name, link });
}

fn tarManifest(gpa: std.mem.Allocator, bytes: []const u8, out: *std.Io.Writer) !void {
    var input: std.Io.Reader = .fixed(bytes);
    var reader: archive.tar.Reader = archive.tar.Reader.init(gpa, &input, &.{}, .{});
    defer reader.deinit();
    while (try reader.next()) |entry| {
        var fnv: Fnv = .{};
        try hashBody(reader.contents(), entry.size, &fnv);
        const secs = @divFloor(entry.mtime.?.nanoseconds, std.time.ns_per_s);
        try manifestLine(out, entry.kind, fnv, (entry.mode orelse 0) & 0o7777, secs, entry.name, entry.link);
    }
}

fn zipManifest(gpa: std.mem.Allocator, bytes: []const u8, out: *std.Io.Writer) !void {
    var zip = try archive.zip.Archive.open(gpa, .{ .memory = bytes }, .{});
    defer zip.deinit();
    var it = zip.iterate();
    while (it.next()) |record| {
        var fnv: Fnv = .{};
        const body = try support.readAll(gpa, &zip, record);
        defer gpa.free(body);
        var link: []const u8 = "";
        if (record.entry.kind == .symlink) {
            link = body;
        } else fnv.update(body);
        var name_buffer: std.Io.Writer.Allocating = .init(gpa);
        defer name_buffer.deinit();
        try name_buffer.writer.writeAll(record.entry.name);
        if (record.entry.kind == .directory and !std.mem.endsWith(u8, record.entry.name, "/")) try name_buffer.writer.writeByte('/');
        const secs = if (record.entry.mtime) |t| @divFloor(t.nanoseconds, std.time.ns_per_s) else 0;
        const mode = record.entry.mode orelse @as(u32, if (record.entry.kind == .directory) 0o775 else 0o664);
        try manifestLine(out, record.entry.kind, fnv, mode, secs, name_buffer.written(), link);
    }
}

fn sameManifest(gpa: std.mem.Allocator, want: []const u8, got: []const u8) bool {
    const composed = std.mem.replaceOwned(u8, gpa, want, "\x65\xcc\x81", "\xc3\xa9") catch return false;
    defer gpa.free(composed);
    var lines = std.mem.splitScalar(u8, composed, '\n');
    var produced = std.mem.splitScalar(u8, got, '\n');
    while (true) {
        var expected = lines.next();
        while (expected != null and std.mem.startsWith(u8, expected.?, "# ")) expected = lines.next();
        const actual = produced.next();
        if (expected == null or actual == null) return expected == null and actual == null;
        if (!std.mem.eql(u8, expected.?, actual.?)) return false;
    }
}

test "hold: every imported TAR fixture matches its libarchive manifest" {
    const gpa = std.testing.allocator;
    const names = [_][]const u8{
        "7zz", "bsdtar-gnutar", "bsdtar-pax", "bsdtar-ustar", "bsdtar-v7tar",
        "go-pax", "gtar-gnu", "gtar-oldgnu", "gtar-pax", "gtar-posix",
        "gtar-ustar", "gtar-v7", "python-gnu", "python-pax",
    };
    for (names) |name| {
        const path = try std.fmt.allocPrint(gpa, "testdata/tar/{s}.tar", .{name});
        defer gpa.free(path);
        const bytes = try readFixture(gpa, path);
        defer gpa.free(bytes);
        const manifest_path = try std.fmt.allocPrint(gpa, "testdata/tar/{s}.tar.manifest", .{name});
        defer gpa.free(manifest_path);
        const manifest = try readFixture(gpa, manifest_path);
        defer gpa.free(manifest);
        var got: std.Io.Writer.Allocating = .init(gpa);
        defer got.deinit();
        try tarManifest(gpa, bytes, &got.writer);
        if (!sameManifest(gpa, manifest, got.written())) {
            std.debug.print("{s}: expected\n{s}got\n{s}", .{ name, manifest, got.written() });
            return error.TestExpectedEqual;
        }
    }
}

test "hold: STORE and DEFLATE ZIP fixtures match their libarchive manifests" {
    const gpa = std.testing.allocator;
    const names = [_][]const u8{
        "bsdtar-deflate", "bsdtar-store", "go-deflate",
    };
    for (names) |name| {
        const path = try std.fmt.allocPrint(gpa, "testdata/zip/{s}.zip", .{name});
        defer gpa.free(path);
        const bytes = try readFixture(gpa, path);
        defer gpa.free(bytes);
        const manifest_path = try std.fmt.allocPrint(gpa, "testdata/zip/{s}.zip.manifest", .{name});
        defer gpa.free(manifest_path);
        const manifest = try readFixture(gpa, manifest_path);
        defer gpa.free(manifest);
        var got: std.Io.Writer.Allocating = .init(gpa);
        defer got.deinit();
        try zipManifest(gpa, bytes, &got.writer);
        if (!sameManifest(gpa, manifest, got.written())) {
            std.debug.print("{s}: expected\n{s}got\n{s}", .{ name, manifest, got.written() });
            return error.TestExpectedEqual;
        }
    }
}

test "a GNU header refuses an owner past its field" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    var tw: archive.tar.Writer = .init(&out.writer, &.{}, .{ .format = .gnu });
    // Eight bytes in base-256 hold a sign and 62 bits.
    const most = std.math.maxInt(u62);
    try std.testing.expectError(error.Unrepresentable, tw.add(.{ .entry = .{ .name = "a", .gid = most + 1 } }, ""));
    try tw.add(.{ .entry = .{ .name = "a", .uid = most, .gid = most } }, "");
    try tw.finish();
    var in: std.Io.Reader = .fixed(out.written());
    var tr: archive.tar.Reader = .init(std.testing.allocator, &in, &.{}, .{});
    defer tr.deinit();
    const entry = (try tr.next()).?;
    try std.testing.expectEqual(most, entry.uid.?);
    try std.testing.expectEqual(most, entry.gid.?);
}

test "archive readers free what they hold when memory runs out" {
    const gpa = std.testing.allocator;
    const zip = try support.buildZip(gpa, &.{
        .{ .name = "Gr\x81\xe1e.txt", .body = "dos", .made_by = 0x0014, .utf8 = false },
        .{ .name = "a.txt", .body = "unix" },
    });
    defer gpa.free(zip);
    const deflated = try readFixture(gpa, "testdata/zip/go-deflate.zip");
    defer gpa.free(deflated);
    for ([_][]const u8{ zip, deflated }) |bytes| try std.testing.checkAllAllocationFailures(gpa, struct {
        fn run(failing: std.mem.Allocator, data: []const u8) !void {
            var archived = try archive.zip.Archive.open(failing, .{ .memory = data }, .{});
            defer archived.deinit();
            var extra: std.ArrayList(u8) = .empty;
            defer extra.deinit(failing);
            var it = archived.iterate();
            while (it.next()) |record| {
                _ = try archived.local(record, &extra);
                var contents: archive.zip.Archive.Contents = undefined;
                try archived.contents(&contents, record, &.{}, .{});
                contents.deinit();
            }
        }
    }.run, .{bytes});

    for ([_][]const u8{ "go-pax", "gtar-gnu", "gtar-pax" }) |name| {
        const path = try std.fmt.allocPrint(gpa, "testdata/tar/{s}.tar", .{name});
        defer gpa.free(path);
        const tar = try readFixture(gpa, path);
        defer gpa.free(tar);
        try std.testing.checkAllAllocationFailures(gpa, struct {
            fn run(failing: std.mem.Allocator, data: []const u8) !void {
                var in: std.Io.Reader = .fixed(data);
                var tr: archive.tar.Reader = .init(failing, &in, &.{}, .{});
                defer tr.deinit();
                while (try tr.next()) |_| {}
            }
        }.run, .{tar});
    }
}
