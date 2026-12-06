//! Newc writer. Every member's name, payload and padding is written straight
//! to a `std.Io.Writer`; nothing is buffered as a whole archive.
pub const Writer = @This();

const std = @import("std");
const Io = std.Io;
const fmt = @import("format.zig");
const entry_mod = @import("entry.zig");
const Entry = entry_mod.Entry;

pub const WriteError = Io.Writer.Error || error{NameTooLong};

out: *Io.Writer,
/// Linux links members that share an inode; the next number to hand out.
inode: u32 = 1,

pub fn add(w: *Writer, e: Entry) WriteError!void {
    const payload = if (e.kind == .symlink and e.link.len != 0) e.link else e.data;
    const size: u32 = std.math.cast(u32, payload.len) orelse return error.NameTooLong;
    try w.begin(e, size);
    try w.out.writeAll(payload);
    try w.end(size);
}

/// Writes a member's header for a payload of `size` bytes, which the caller
/// then writes to `out` before calling `end`; `e.data` and `e.link` are
/// not written.
pub fn begin(w: *Writer, e: Entry, size: u32) WriteError!void {
    if (e.name.len >= std.math.maxInt(u32)) return error.NameTooLong;
    const type_bits: u32 = switch (e.kind) {
        .directory => 0o040000,
        .file => 0o100000,
        .symlink => 0o120000,
        .fifo => 0o010000,
        .character_device => 0o020000,
        .block_device => 0o060000,
        .other => 0,
    };
    const nlink: u32 = if (e.nlink != 0) e.nlink else if (e.kind == .directory) 2 else 1;
    const fields = [fmt.field_count]u32{
        w.inode,
        type_bits | (e.mode & 0o7777),
        e.uid,
        e.gid,
        nlink,
        e.mtime,
        size,
        e.device.major,
        e.device.minor,
        e.rdev.major,
        e.rdev.minor,
        @intCast(e.name.len + 1),
        0,
    };
    w.inode +%= 1;

    try w.out.writeAll(fmt.magic_newc);
    for (fields) |value| try w.out.print("{x:0>8}", .{value});
    try w.out.writeAll(e.name);
    try w.out.writeByte(0);
    try w.out.splatByteAll(0, @intCast(fmt.pad4(fmt.header_len + e.name.len + 1)));
}

/// Pads the payload `begin` announced.
pub fn end(w: *Writer, size: u32) WriteError!void {
    try w.out.splatByteAll(0, @intCast(fmt.pad4(size)));
}

/// The trailer member, whose mode is 0 as GNU cpio and Rust XSH write it.
pub fn finish(w: *Writer) WriteError!void {
    try w.add(.{ .name = fmt.trailer, .kind = .other, .mode = 0, .nlink = 1 });
}

test "an archive written is read back member by member" {
    const reader_mod = @import("reader.zig");
    var buffer: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer buffer.deinit();
    var w: Writer = .{ .out = &buffer.writer };
    try w.add(.{ .name = "bin", .kind = .directory, .mode = 0o755 });
    try w.add(.{ .name = "bin/sh", .kind = .file, .mode = 0o755, .data = "\x7fELF..." });
    try w.add(.{ .name = "bin/link", .kind = .symlink, .mode = 0o777, .link = "sh" });
    try w.finish();

    const bytes = buffer.written();
    try std.testing.expectEqual(@as(usize, 0), bytes.len % 4);
    try std.testing.expectEqualStrings(fmt.magic_newc, bytes[0..6]);

    var input = std.Io.Reader.fixed(bytes);
    var scratch: [8]u8 = undefined;
    var r = reader_mod.Reader.init(std.testing.allocator, &input, &scratch, .{});
    defer r.deinit();
    const dir = (try r.next()).?;
    try std.testing.expectEqualStrings("bin", dir.name);
    try std.testing.expectEqual(entry_mod.Kind.directory, dir.kind);
    try std.testing.expectEqual(@as(u32, 2), dir.nlink);
    const file = (try r.next()).?;
    try std.testing.expectEqualStrings("bin/sh", file.name);
    try std.testing.expectEqual(@as(u32, 7), file.size);
    var contents: [7]u8 = undefined;
    try r.contents().readSliceAll(&contents);
    try std.testing.expectEqualStrings("\x7fELF...", &contents);
    const link = (try r.next()).?;
    try std.testing.expectEqualStrings("sh", link.link);
    try std.testing.expectEqual(@as(?entry_mod.Entry, null), try r.next());
}

test "a streamed member and the trailer match XSH's bytes" {
    var buffer: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer buffer.deinit();
    var w: Writer = .{ .out = &buffer.writer };
    try w.begin(.{ .name = "f", .kind = .file, .mode = 0o644, .nlink = 1, .rdev = .{ .major = 1, .minor = 2 } }, 3);
    try w.out.writeAll("abc");
    try w.end(3);
    try w.finish();
    const expected = "070701" ++ "00000001" ++ "000081a4" ++ "00000000" ++ "00000000" ++ "00000001" ++ "00000000" ++ "00000003" ++
        "00000000" ++ "00000000" ++ "00000001" ++ "00000002" ++ "00000002" ++ "00000000" ++ "f\x00" ++ "abc\x00" ++
        "070701" ++ "00000002" ++ "00000000" ++ "00000000" ++ "00000000" ++ "00000001" ++ "00000000" ++ "00000000" ++
        "00000000" ++ "00000000" ++ "00000000" ++ "00000000" ++ "0000000b" ++ "00000000" ++ "TRAILER!!!\x00" ++ "\x00\x00\x00";
    try std.testing.expectEqualStrings(expected, buffer.written());
}
