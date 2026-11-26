const std = @import("std");
const archive = @import("archive");

pub const Format = enum { tar, zip };

fn kindName(kind: archive.Entry.Kind) []const u8 {
    return switch (kind) {
        .file => "File",
        .directory => "Directory",
        .symlink => "Symlink",
        .hardlink => "Hardlink",
        .fifo => "Fifo",
        .character_device => "CharDevice",
        .block_device => "BlockDevice",
        .other => "Other",
    };
}

fn optional(comptime T: type, value: ?T, out: *std.Io.Writer) !void {
    if (value) |v| try out.print("{d}", .{v}) else try out.writeByte('-');
}

fn hex(out: *std.Io.Writer, bytes: []const u8) !void {
    const digits = "0123456789abcdef";
    for (bytes) |byte| {
        try out.writeByte(digits[byte >> 4]);
        try out.writeByte(digits[byte & 0xf]);
    }
}

fn line(out: *std.Io.Writer, entry: archive.Entry) !void {
    try out.print("{s}|", .{kindName(entry.kind)});
    try hex(out, entry.name);
    try out.print("|{d}|", .{entry.size});
    try optional(u32, entry.mode, out);
    try out.writeByte('|');
    if (entry.mtime) |t| {
        try out.print("{d}", .{@divFloor(t.nanoseconds, std.time.ns_per_s)});
    } else try out.writeByte('-');
    try out.writeByte('|');
    try optional(u64, entry.uid, out);
    try out.writeByte('|');
    try optional(u64, entry.gid, out);
    try out.writeByte('|');
    try hex(out, entry.link);
    try out.writeAll("|-\n");
}

pub fn write(gpa: std.mem.Allocator, bytes: []const u8, format: Format, out: *std.Io.Writer) !void {
    switch (format) {
        .tar => {
            var input: std.Io.Reader = .fixed(bytes);
            var reader: archive.tar.Reader = .init(gpa, &input, &.{}, .{});
            defer reader.deinit();
            while (try reader.next()) |entry| try line(out, entry);
            try out.writeAll("finish|true|true\n");
        },
        .zip => {
            var zip = try archive.zip.Archive.open(gpa, .{ .memory = bytes }, .{});
            defer zip.deinit();
            var it = zip.iterate();
            while (it.next()) |record| {
                var entry = record.entry;
                var link: []const u8 = "";
                if (entry.kind == .symlink) {
                    var contents: archive.zip.Archive.Contents = undefined;
                    try zip.contents(&contents, record, &.{}, .{});
                    defer contents.deinit();
                    var target: std.Io.Writer.Allocating = .init(gpa);
                    _ = try contents.reader().streamRemaining(&target.writer);
                    link = try gpa.dupe(u8, target.written());
                    target.deinit();
                    entry.link = link;
                }
                try line(out, entry);
                if (link.len != 0) gpa.free(link);
            }
            try out.writeAll("finish|true|true\n");
        },
    }
}
