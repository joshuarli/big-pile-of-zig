//! The cpio writer against the reader, on Zig's coverage-guided fuzzer.
//! `zig build fuzz` runs each target once over its seeds.

const std = @import("std");
const cpio = @import("cpio");
const Smith = std.testing.Smith;
const gpa = std.testing.allocator;

const max_entries = 4;

fn writtenArchive(_: void, smith: *Smith) !void {
    var names: [max_entries][9]u8 = undefined;
    var payloads: [max_entries][9]u8 = undefined;
    var entries: [max_entries]cpio.Entry = undefined;
    var archive: std.Io.Writer.Allocating = .init(gpa);
    defer archive.deinit();
    var writer: cpio.Writer = .{ .out = &archive.writer };
    const count = smith.valueRangeAtMost(u8, 0, max_entries);
    for (entries[0..count], names[0..count], payloads[0..count]) |*entry, *name, *payload| {
        const name_bytes = name[0..smith.slice(name)];
        // A path has no NUL.
        for (name_bytes) |*byte| byte.* |= @intFromBool(byte.* == 0);
        const data = payload[0..smith.slice(payload)];
        const kind = smith.value(cpio.Kind);
        entry.* = .{
            .name = name_bytes,
            .kind = kind,
            .mode = smith.valueRangeAtMost(u16, 0, 0o7777),
            .uid = smith.value(u32),
            .gid = smith.value(u32),
            .nlink = smith.valueRangeAtMost(u32, 1, std.math.maxInt(u32)),
            .mtime = smith.value(u32),
            .device = .{ .major = smith.value(u32), .minor = smith.value(u32) },
            .rdev = .{ .major = smith.value(u32), .minor = smith.value(u32) },
            .link = if (kind == .symlink) data else "",
            .data = if (kind == .symlink) "" else data,
        };
        try writer.add(entry.*);
    }
    try writer.finish();

    // GNU cpio pads an archive to a block.
    const padding = smith.valueRangeAtMost(u8, 0, 8);
    try archive.writer.splatByteAll(0, padding);
    var input: std.Io.Reader = .fixed(archive.written());
    var buffer: [5]u8 = undefined;
    var reader = cpio.Reader.init(gpa, &input, &buffer, .{});
    defer reader.deinit();
    for (entries[0..count]) |wanted| {
        const got = (try reader.next()) orelse return error.EntryMissing;
        try std.testing.expectEqualStrings(wanted.name, got.name);
        try std.testing.expectEqual(wanted.kind, got.kind);
        inline for (.{ "mode", "uid", "gid", "nlink", "mtime", "device", "rdev" }) |field| {
            try std.testing.expectEqual(@field(wanted, field), @field(got, field));
        }
        try std.testing.expectEqualStrings(wanted.link, got.link);
        // An entry can be skipped, or read to its end.
        if (wanted.kind == .symlink or smith.value(bool)) continue;
        try std.testing.expectEqual(wanted.data.len, got.size);
        const data = try reader.contents().allocRemaining(gpa, .unlimited);
        defer gpa.free(data);
        try std.testing.expectEqualStrings(wanted.data, data);
    }
    try std.testing.expectEqual(null, try reader.next());
}

const Listing = struct {
    text: std.Io.Writer.Allocating = .init(gpa),
    failure: ?anyerror = null,

    fn read(input: *std.Io.Reader, buffer: []u8, limits: cpio.Options) !Listing {
        var listing: Listing = .{};
        errdefer listing.text.deinit();
        var reader = cpio.Reader.init(gpa, input, buffer, limits);
        defer reader.deinit();
        while (reader.next() catch |err| {
            listing.failure = err;
            return listing;
        }) |entry| {
            if (entry.name.len >= limits.max_name_len or entry.size > limits.max_entry_size) return error.PastLimit;
            try listing.text.writer.print("{s} {s} {d}\n", .{ entry.name, entry.link, entry.size });
            if (entry.kind == .symlink) continue;
            const read_bytes = reader.contents().streamRemaining(&listing.text.writer) catch {
                listing.failure = reader.err() orelse return error.NoReason;
                return listing;
            };
            if (read_bytes != entry.size) return error.WrongSize;
        }
        return listing;
    }
};

/// Any bytes, most of them like an archive, give the same entries however
/// large the pieces are that the reader gets, and keep to the limits.
fn anyArchive(_: void, smith: *Smith) !void {
    var archive: std.Io.Writer.Allocating = .init(gpa);
    defer archive.deinit();
    while (!smith.eos() and archive.written().len < 600) {
        var bytes: [16]u8 = undefined;
        const tail = bytes[0..smith.slice(&bytes)];
        try archive.writer.writeAll(if (smith.value(bool)) cpio.format.magic_newc else cpio.format.magic_crc);
        for (0..cpio.format.field_count) |_| {
            const value: u32 = if (smith.value(bool)) smith.valueRangeAtMost(u32, 0, 20) else smith.value(u32);
            try archive.writer.print("{x:0>8}", .{value});
        }
        try archive.writer.writeAll(if (smith.value(bool)) tail else cpio.format.trailer ++ "\x00\x00\x00\x00");
    }
    const limits: cpio.Options = .{ .max_name_len = 32, .max_entry_size = 64, .max_entries = 3 };
    var whole: std.Io.Reader = .fixed(archive.written());
    var large: [128]u8 = undefined;
    var wanted = try Listing.read(&whole, &large, limits);
    defer wanted.text.deinit();
    var small: [1]u8 = undefined;
    var fixed: std.Io.Reader = .fixed(archive.written());
    var step: [1]u8 = undefined;
    var limited: std.Io.Reader.Limited = .init(&fixed, .unlimited, &step);
    var got = try Listing.read(&limited.interface, &small, limits);
    defer got.text.deinit();
    try std.testing.expectEqual(wanted.failure, got.failure);
    if (wanted.failure == null) try std.testing.expectEqualStrings(wanted.text.written(), got.text.written());
}

test "fuzz a written archive reads back" {
    try std.testing.fuzz({}, writtenArchive, .{});
}

test "fuzz any archive reads the same in pieces" {
    try std.testing.fuzz({}, anyArchive, .{});
}
