const std = @import("std");
const archive = @import("archive");

pub fn rep(comptime c: u8, comptime n: usize) [n]u8 {
    return @splat(c);
}

fn put16(w: *std.Io.Writer.Allocating, value: u16) !void {
    var bytes: [2]u8 = undefined;
    std.mem.writeInt(u16, &bytes, value, .little);
    try w.writer.writeAll(&bytes);
}

fn put32(w: *std.Io.Writer.Allocating, value: u32) !void {
    var bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &bytes, value, .little);
    try w.writer.writeAll(&bytes);
}

pub const ZipItem = struct {
    name: []const u8,
    body: []const u8 = "",
    made_by: u16 = 0x031e,
    utf8: bool = true,
    mode: u32 = 0o100644,
};

pub fn buildZip(gpa: std.mem.Allocator, items: []const ZipItem) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    var records: [32]struct { item: ZipItem, crc: u32, offset: u32 } = undefined;
    for (items, 0..) |item, i| {
        var checksum: std.hash.Crc32 = std.hash.Crc32.init();
        checksum.update(item.body);
        const offset: u32 = @intCast(out.writer.end);
        records[i] = .{ .item = item, .crc = checksum.final(), .offset = offset };
        const flags: u16 = if (item.utf8) 0x0800 else 0;
        try put32(&out, 0x04034b50);
        try put16(&out, 20);
        try put16(&out, flags);
        try put16(&out, 0);
        try put16(&out, 0);
        try put16(&out, 0);
        try put32(&out, records[i].crc);
        try put32(&out, @intCast(item.body.len));
        try put32(&out, @intCast(item.body.len));
        try put16(&out, @intCast(item.name.len));
        try put16(&out, 0);
        try out.writer.writeAll(item.name);
        try out.writer.writeAll(item.body);
    }
    const dir_start: u32 = @intCast(out.writer.end);
    for (records[0..items.len]) |record| {
        const item = record.item;
        const flags: u16 = if (item.utf8) 0x0800 else 0;
        try put32(&out, 0x02014b50);
        try put16(&out, item.made_by);
        try put16(&out, 20);
        try put16(&out, flags);
        try put16(&out, 0);
        try put16(&out, 0);
        try put16(&out, 0);
        try put32(&out, record.crc);
        try put32(&out, @intCast(item.body.len));
        try put32(&out, @intCast(item.body.len));
        try put16(&out, @intCast(item.name.len));
        try put16(&out, 0);
        try put16(&out, 0);
        try put16(&out, 0);
        try put16(&out, 0);
        try put32(&out, item.mode << 16);
        try put32(&out, record.offset);
        try out.writer.writeAll(item.name);
    }
    const dir_size: u32 = @intCast(out.writer.end - dir_start);
    try put32(&out, 0x06054b50);
    try put16(&out, 0);
    try put16(&out, 0);
    try put16(&out, @intCast(items.len));
    try put16(&out, @intCast(items.len));
    try put32(&out, dir_size);
    try put32(&out, dir_start);
    try put16(&out, 0);
    return out.toOwnedSlice();
}

pub fn readAll(gpa: std.mem.Allocator, zip: *archive.zip.Archive, record: archive.zip.Record) ![]u8 {
    var contents: archive.zip.Archive.Contents = undefined;
    try zip.contents(&contents, record, &.{}, .{});
    defer contents.deinit();
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    _ = try contents.reader().streamRemaining(&out.writer);
    return out.toOwnedSlice();
}
