//! The tar writer against the reader, and any tar or zip read whole and in
//! pieces, on Zig's coverage-guided fuzzer. `zig build fuzz` runs each target
//! once over its seeds.

const std = @import("std");
const archive = @import("archive");
const Entry = archive.Entry;
const Smith = std.testing.Smith;
const gpa = std.testing.allocator;

const max_entries = 3;

/// Room for the text of one written entry.
const Texts = struct {
    buffer: [1200]u8 = undefined,
    used: usize = 0,

    /// A name with no NUL, some of them at the lengths where a header's
    /// fields end.
    fn name(self: *Texts, smith: *Smith) []const u8 {
        const len: usize = switch (smith.valueRangeAtMost(u8, 0, 30)) {
            0 => 99,
            1 => 100,
            2 => 101,
            3 => 155,
            4 => 256,
            5 => 257,
            6 => 31,
            7 => 32,
            8 => 33,
            else => |n| n - 8,
        };
        const text = self.buffer[self.used..][0..len];
        self.used += len;
        @memset(text, 'n');
        var given: [24]u8 = undefined;
        const head = given[0..smith.slice(&given)];
        for (head) |*byte| if (byte.* == 0) {
            byte.* = '/';
        };
        const size = @min(head.len, len);
        @memcpy(text[0..size], head[0..size]);
        // A slash far enough in for the name to be split.
        if (len > 100 and smith.value(bool)) text[smith.index(len)] = '/';
        return text;
    }
};

fn number(smith: *Smith, comptime T: type) T {
    return switch (smith.valueRangeAtMost(u8, 0, 3)) {
        0 => smith.value(T),
        1 => @intCast(@min(std.math.maxInt(T), @as(u64, 0o7777777))),
        2 => @intCast(@min(std.math.maxInt(T), @as(u64, 0o10000000))),
        else => smith.valueRangeAtMost(u8, 0, 255),
    };
}

fn timestamp(smith: *Smith) std.Io.Timestamp {
    const seconds: i64 = switch (smith.valueRangeAtMost(u8, 0, 4)) {
        0 => 0o77777777777,
        1 => 0o100000000000,
        2 => smith.value(i64),
        else => smith.value(i32),
    };
    const nanos: u32 = if (smith.value(bool)) smith.valueRangeAtMost(u32, 0, 999_999_999) else 0;
    return .{ .nanoseconds = Entry.seconds(seconds).nanoseconds + nanos };
}

fn writtenTar(_: void, smith: *Smith) !void {
    var texts: [max_entries]Texts = @splat(.{});
    var payloads: [max_entries][20]u8 = undefined;
    var entries: [max_entries]Entry = undefined;
    var contents: [max_entries][]const u8 = undefined;
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    var staged: [3]u8 = undefined;
    const format = smith.value(archive.tar.Writer.Format);
    var writer: archive.tar.Writer = .init(&out.writer, &staged, .{
        .format = format,
        .blocking_factor = smith.valueRangeAtMost(u16, 1, 3),
        .blank_devices = smith.value(bool),
    });
    const count = smith.valueRangeAtMost(u8, 0, max_entries);
    for (entries[0..count], contents[0..count], payloads[0..count], texts[0..count]) |*entry, *content, *payload, *text| {
        const kinds = [_]Entry.Kind{ .file, .directory, .symlink, .hardlink, .character_device, .block_device, .fifo };
        const kind = kinds[smith.index(kinds.len)];
        const linked = kind == .symlink or kind == .hardlink;
        const device = kind == .character_device or kind == .block_device;
        entry.* = .{
            .kind = kind,
            .name = text.name(smith),
            .link = if (linked) text.name(smith) else "",
            .mode = smith.valueRangeAtMost(u32, 0, 0o7777),
            .uid = number(smith, u64),
            .gid = number(smith, u64),
            .uname = text.name(smith),
            .gname = text.name(smith),
            .mtime = timestamp(smith),
            .atime = if (smith.value(bool)) timestamp(smith) else null,
            .ctime = if (smith.value(bool)) timestamp(smith) else null,
            .device = if (device) .{ .major = number(smith, u32), .minor = number(smith, u32) } else .{},
        };
        content.* = if (kind == .file) payload[0..smith.slice(payload)] else "";
        writer.add(.{ .entry = entry.*, .exact_times = true }, content.*) catch |err| {
            try std.testing.expectEqual(error.Unrepresentable, err);
            // A pax archive holds all but a large device number.
            if (format == .pax) try std.testing.expect(@max(entry.device.major, entry.device.minor) > 0o7777777);
            return;
        };
    }
    try writer.finish();

    var input: std.Io.Reader = .fixed(out.written());
    var buffer: [7]u8 = undefined;
    var reader: archive.tar.Reader = .init(gpa, &input, &buffer, .{});
    defer reader.deinit();
    for (entries[0..count], contents[0..count]) |wanted, content| {
        const got = (try reader.next()) orelse return error.EntryMissing;
        inline for (.{ "name", "link", "uname", "gname" }) |field| {
            try std.testing.expectEqualStrings(@field(wanted, field), @field(got, field));
        }
        inline for (.{ "kind", "mode", "uid", "gid", "device" }) |field| {
            try std.testing.expectEqual(@field(wanted, field), @field(got, field));
        }
        inline for (.{ "mtime", "atime", "ctime" }) |field| {
            const whole = if (@field(wanted, field)) |time| @divFloor(time.nanoseconds, std.time.ns_per_s) else null;
            const read = if (@field(got, field)) |time| time.nanoseconds else null;
            const all = if (@field(wanted, field)) |time| time.nanoseconds else null;
            switch (format) {
                .pax => try std.testing.expectEqual(all, read),
                // GNU's fields hold whole seconds, and have no way to say 1970.
                .gnu => if (whole != 0 or comptime std.mem.eql(u8, field, "mtime")) {
                    try std.testing.expectEqual(if (whole) |seconds| seconds * std.time.ns_per_s else null, read);
                },
                .ustar => if (comptime std.mem.eql(u8, field, "mtime")) {
                    try std.testing.expectEqual(whole.? * std.time.ns_per_s, read);
                } else try std.testing.expectEqual(null, read),
            }
        }
        // An entry can be skipped, or read to its end.
        if (smith.value(bool)) continue;
        const data = try reader.contents().allocRemaining(gpa, .unlimited);
        defer gpa.free(data);
        try std.testing.expectEqualStrings(content, data);
    }
    try std.testing.expectEqual(null, try reader.next());
}

/// What a reader found in an archive, and what stopped it.
const Listing = struct {
    text: std.Io.Writer.Allocating = .init(gpa),
    failure: ?anyerror = null,

    fn tar(input: *std.Io.Reader, buffer: []u8, limits: archive.Limits) !Listing {
        var listing: Listing = .{};
        errdefer listing.text.deinit();
        var reader: archive.tar.Reader = .init(gpa, input, buffer, .{ .limits = limits });
        defer reader.deinit();
        var count: u64 = 0;
        while (reader.next() catch |err| {
            listing.failure = err;
            return listing;
        }) |entry| {
            count += 1;
            if (count > limits.entries) return error.PastLimit;
            const out = &listing.text.writer;
            try out.print("{t} {s} {s} {d} {any} {any}\n", .{ entry.kind, entry.name, entry.link, entry.size, entry.uid, entry.mtime });
            if (entry.size > 4096) continue;
            const start = listing.text.written().len;
            _ = reader.contents().streamRemaining(out) catch {
                listing.failure = reader.err() orelse return error.NoReason;
                listing.text.shrinkRetainingCapacity(start);
                return listing;
            };
            if (listing.text.written().len - start != entry.size) return error.WrongSize;
        }
        return listing;
    }

    fn zip(source: archive.zip.Archive.Source, limits: archive.Limits) !Listing {
        var listing: Listing = .{};
        errdefer listing.text.deinit();
        const out = &listing.text.writer;
        var opened = archive.zip.Archive.open(gpa, source, .{ .limits = limits }) catch |err| {
            listing.failure = err;
            return listing;
        };
        defer opened.deinit();
        if (opened.len() > limits.entries) return error.PastLimit;
        var records = opened.iterate();
        var count: u64 = 0;
        while (records.next()) |record| {
            count += 1;
            try out.print("{t} {s} {d}\n", .{ record.entry.kind, record.entry.name, record.entry.size });
            var extra: std.ArrayList(u8) = .empty;
            defer extra.deinit(gpa);
            if (opened.local(record, &extra)) |local| {
                try out.print("{any} {any}\n", .{ local.entry.uid, local.entry.mtime });
            } else |err| try out.print("{t}\n", .{err});
            var contents: archive.zip.Archive.Contents = undefined;
            var buffer: [5]u8 = undefined;
            opened.contents(&contents, record, &buffer, .{}) catch |err| {
                try out.print("{t}\n", .{err});
                continue;
            };
            defer contents.deinit();
            var data: std.Io.Writer.Allocating = .init(gpa);
            defer data.deinit();
            _ = contents.reader().streamRemaining(&data.writer) catch {
                try out.print("{t}\n", .{contents.err() orelse return error.NoReason});
                continue;
            };
            // What reads to its end is what the directory declared.
            if (data.written().len != record.entry.size) return error.WrongSize;
            if (std.hash.Crc32.hash(data.written()) != record.crc) return error.WrongChecksum;
            try out.print("{x}\n", .{data.written()});
        }
        if (count != opened.len()) return error.WrongCount;
        return listing;
    }
};

fn setChecksum(block: *[512]u8) void {
    @memset(block[148..156], ' ');
    var sum: u32 = 0;
    for (block) |byte| sum += byte;
    _ = std.fmt.bufPrint(block[148..156], "{o:0>6}\x00 ", .{sum}) catch unreachable;
}

fn anyTar(_: void, smith: *Smith) !void {
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    for (0..smith.valueRangeAtMost(u8, 1, 4)) |_| {
        var block: [512]u8 = @splat(0);
        _ = smith.slice(block[0..20]);
        @memcpy(block[100..108], "0000644\x00");
        const size = smith.valueRangeAtMost(u16, 0, 600);
        _ = try std.fmt.bufPrint(block[124..136], "{o:0>11}\x00", .{size});
        block[156] = "005125xgLKSVDM6"[smith.index(15)];
        @memcpy(block[257..265], if (smith.value(bool)) "ustar\x0000" else "ustar  \x00");
        // Any byte of a header can be another, checksum aside.
        for (0..smith.valueRangeAtMost(u8, 0, 4)) |_| block[smith.index(block.len)] = smith.value(u8);
        if (smith.valueRangeAtMost(u8, 0, 15) != 0) setChecksum(&block);
        try out.writer.writeAll(&block);
        var data: [1024]u8 = @splat(0);
        var records: std.Io.Writer = .fixed(data[0..size]);
        for (0..smith.valueRangeAtMost(u8, 0, 3)) |_| {
            const keys = [_][]const u8{ "path", "size", "mtime", "uid", "GNU.sparse.major", "GNU.sparse.minor", "GNU.sparse.realsize", "GNU.sparse.map", "GNU.sparse.name", "linkpath" };
            const key = keys[smith.index(keys.len)];
            var value: [12]u8 = undefined;
            const text = switch (smith.valueRangeAtMost(u8, 0, 3)) {
                0 => value[0..smith.slice(&value)],
                1 => "0,5,7,1",
                else => try std.fmt.bufPrint(&value, "{d}", .{smith.valueRangeAtMost(u16, 0, 700)}),
            };
            var record_buffer: [64]u8 = undefined;
            const body = try std.fmt.bufPrint(&record_buffer, " {s}={s}\n", .{ key, text });
            // The length counts its own digits.
            const digits: usize = if (body.len + 1 < 10) 1 else 2;
            records.print("{d}{s}", .{ body.len + digits, body }) catch break;
        }
        try out.writer.writeAll(data[0 .. std.mem.alignForward(usize, size, 512)]);
    }
    if (smith.valueRangeAtMost(u8, 0, 7) != 0) try out.writer.splatByteAll(0, 1024);
    if (smith.valueRangeAtMost(u8, 0, 7) == 0) out.shrinkRetainingCapacity(smith.index(out.written().len));

    const limits: archive.Limits = .{ .header = 512, .entries = 2 };
    var whole: std.Io.Reader = .fixed(out.written());
    var large: [2048]u8 = undefined;
    var wanted: Listing = try .tar(&whole, &large, limits);
    defer wanted.text.deinit();
    var fixed: std.Io.Reader = .fixed(out.written());
    var step: [1]u8 = undefined;
    var limited: std.Io.Reader.Limited = .init(&fixed, .unlimited, &step);
    var got: Listing = try .tar(&limited.interface, &.{}, limits);
    defer got.text.deinit();
    try std.testing.expectEqual(wanted.failure, got.failure);
    try std.testing.expectEqualStrings(wanted.text.written(), got.text.written());
}

const deflated = [_]u8{ 0x4b, 0x4c, 0x4a, 0x4e, 0x49, 0x05, 0x00 };

fn anyZip(_: void, smith: *Smith) !void {
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    const w = &out.writer;
    var directory: std.Io.Writer.Allocating = .init(gpa);
    defer directory.deinit();
    const count = smith.valueRangeAtMost(u8, 0, 3);
    var changed = false;
    for (0..count) |_| {
        const offset: u32 = @intCast(out.written().len);
        var name_buffer: [6]u8 = undefined;
        const name = name_buffer[0..smith.slice(&name_buffer)];
        var payload: [9]u8 = undefined;
        const compressed = smith.value(bool);
        const plain: []const u8 = if (compressed) "abcde" else payload[0..smith.slice(&payload)];
        const stored: []const u8 = if (compressed) &deflated else plain;
        var extra_buffer: [12]u8 = undefined;
        const extra: []const u8 = if (smith.value(bool)) extra: {
            // One field: its id, its length, and bytes that may not fill it.
            const ids = [_]u16{ 0x0001, 0x5455, 0x7855, 0x7875, 0x000a, 0x7075, 0x9901 };
            std.mem.writeInt(u16, extra_buffer[0..2], ids[smith.index(ids.len)], .little);
            std.mem.writeInt(u16, extra_buffer[2..4], 8, .little);
            _ = smith.slice(extra_buffer[4..]);
            changed = true;
            break :extra &extra_buffer;
        } else "";
        const crc = std.hash.Crc32.hash(plain);
        const method: u16 = if (compressed) 8 else 0;
        try w.writeInt(u32, 0x04034b50, .little);
        try w.writeInt(u16, 20, .little);
        try w.writeInt(u16, 0x800, .little);
        try w.writeInt(u16, method, .little);
        try w.writeInt(u32, 0, .little);
        try w.writeInt(u32, crc, .little);
        try w.writeInt(u32, @intCast(stored.len), .little);
        try w.writeInt(u32, @intCast(plain.len), .little);
        try w.writeInt(u16, @intCast(name.len), .little);
        try w.writeInt(u16, @intCast(extra.len), .little);
        try w.writeAll(name);
        try w.writeAll(extra);
        try w.writeAll(stored);
        const d = &directory.writer;
        try d.writeInt(u32, 0x02014b50, .little);
        try d.writeInt(u16, 0x0314, .little);
        try d.writeInt(u16, 20, .little);
        try d.writeInt(u16, 0x800, .little);
        try d.writeInt(u16, method, .little);
        try d.writeInt(u32, 0, .little);
        try d.writeInt(u32, crc, .little);
        try d.writeInt(u32, @intCast(stored.len), .little);
        try d.writeInt(u32, @intCast(plain.len), .little);
        try d.writeInt(u16, @intCast(name.len), .little);
        try d.writeInt(u16, @intCast(extra.len), .little);
        try d.writeInt(u16, 0, .little);
        try d.writeInt(u32, 0, .little);
        try d.writeInt(u32, 0o100644 << 16, .little);
        try d.writeInt(u32, offset, .little);
        try d.writeAll(name);
        try d.writeAll(extra);
    }
    const start: u32 = @intCast(out.written().len);
    try w.writeAll(directory.written());
    try w.writeInt(u32, 0x06054b50, .little);
    try w.writeInt(u32, 0, .little);
    try w.writeInt(u16, count, .little);
    try w.writeInt(u16, count, .little);
    try w.writeInt(u32, @intCast(directory.written().len), .little);
    try w.writeInt(u32, start, .little);
    try w.writeInt(u16, 0, .little);
    for (0..smith.valueRangeAtMost(u8, 0, 3)) |_| {
        out.written()[smith.index(out.written().len)] = smith.value(u8);
        changed = true;
    }

    var listing: Listing = try .zip(.{ .memory = out.written() }, .{ .header = 64, .directory = 512, .entries = 3 });
    defer listing.text.deinit();
    if (changed) return;
    try std.testing.expectEqual(null, listing.failure);
    try std.testing.expectEqual(null, std.mem.find(u8, listing.text.written(), "Invalid"));
}

test "a tar reads as it was written" {
    try std.testing.fuzz({}, writtenTar, .{});
}

test "any tar reads the same in pieces" {
    try std.testing.fuzz({}, anyTar, .{});
}

test "a zip gives what its directory declares or an error" {
    try std.testing.fuzz({}, anyZip, .{});
}
