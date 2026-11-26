//! Login-session records: the 384-byte glibc `struct utmp` layout XSH's
//! `unix.read_utmp` decodes. Trailing partial records are ignored; decoding is
//! byte oriented and runs on every host, while looking up the live default
//! file is Linux-only.

const std = @import("std");
const builtin = @import("builtin");

pub const record_size = 384;
pub const default_path = "/var/run/utmp";

pub const Record = struct {
    kind_number: i16,
    kind: []const u8,
    pid: i32,
    line: []const u8,
    id: []const u8,
    user: []const u8,
    host: []const u8,
    termination: i16,
    exit_status: i16,
    session: i32,
    time_sec: i32,
    time_usec: i32,
    addr: []const u8,
};

pub fn kindName(kind: i16) []const u8 {
    return switch (kind) {
        0 => "empty",
        1 => "run_level",
        2 => "boot_time",
        3 => "new_time",
        4 => "old_time",
        5 => "init_process",
        6 => "login_process",
        7 => "user_process",
        8 => "dead_process",
        9 => "accounting",
        else => "unknown",
    };
}

fn i16At(raw: []const u8, at: usize) i16 {
    return @bitCast(std.mem.readInt(u16, raw[at..][0..2], .little));
}

fn i32At(raw: []const u8, at: usize) i32 {
    return @bitCast(std.mem.readInt(u32, raw[at..][0..4], .little));
}

fn fixedText(alloc: std.mem.Allocator, raw: []const u8) ![]const u8 {
    const end = std.mem.indexOfScalar(u8, raw, 0) orelse raw.len;
    return alloc.dupe(u8, raw[0..end]);
}

fn ipv4(alloc: std.mem.Allocator, raw: []const u8) ![]const u8 {
    return std.fmt.allocPrint(alloc, "{d}.{d}.{d}.{d}", .{ raw[0], raw[1], raw[2], raw[3] });
}

fn ipv6(alloc: std.mem.Allocator, raw: []const u8) ![]const u8 {
    var words: [8]u16 = undefined;
    for (&words, 0..) |*word, index| word.* = std.mem.readInt(u16, raw[index * 2 ..][0..2], .big);
    var best_start: usize = 8;
    var best_len: usize = 0;
    var start: usize = 0;
    while (start < 8) {
        if (words[start] != 0) {
            start += 1;
            continue;
        }
        var end = start;
        while (end < 8 and words[end] == 0) : (end += 1) {}
        if (end - start > best_len and end - start > 1) {
            best_start = start;
            best_len = end - start;
        }
        start = end;
    }
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    var index: usize = 0;
    while (index < 8) {
        if (index == best_start) {
            try out.appendSlice(alloc, "::");
            index += best_len;
            if (index == 8) break;
        } else {
            if (out.items.len != 0 and out.items[out.items.len - 1] != ':') try out.append(alloc, ':');
            const text = try std.fmt.allocPrint(alloc, "{x}", .{words[index]});
            defer alloc.free(text);
            try out.appendSlice(alloc, text);
            index += 1;
        }
    }
    return out.toOwnedSlice(alloc);
}

fn address(alloc: std.mem.Allocator, raw: []const u8) ![]const u8 {
    var zero = true;
    for (raw) |byte| if (byte != 0) {
        zero = false;
        break;
    };
    if (zero) return alloc.dupe(u8, "");
    var v4 = true;
    for (raw[4..]) |byte| if (byte != 0) {
        v4 = false;
        break;
    };
    return if (v4) ipv4(alloc, raw[0..4]) else ipv6(alloc, raw);
}

pub fn decodeRecord(alloc: std.mem.Allocator, raw: []const u8) !Record {
    if (raw.len != record_size) return error.ShortUtmpRecord;
    const kind = i16At(raw, 0);
    return .{
        .kind_number = kind,
        .kind = kindName(kind),
        .pid = i32At(raw, 4),
        .line = try fixedText(alloc, raw[8..40]),
        .id = try fixedText(alloc, raw[40..44]),
        .user = try fixedText(alloc, raw[44..76]),
        .host = try fixedText(alloc, raw[76..332]),
        .termination = i16At(raw, 332),
        .exit_status = i16At(raw, 334),
        .session = i32At(raw, 336),
        .time_sec = i32At(raw, 340),
        .time_usec = i32At(raw, 344),
        .addr = try address(alloc, raw[348..364]),
    };
}

pub fn decode(alloc: std.mem.Allocator, bytes: []const u8) ![]Record {
    const count = bytes.len / record_size;
    const records = try alloc.alloc(Record, count);
    for (records, 0..) |*record, index| {
        record.* = try decodeRecord(alloc, bytes[index * record_size ..][0..record_size]);
    }
    return records;
}

pub fn readFile(alloc: std.mem.Allocator, io: std.Io, path: []const u8) ![]Record {
    const bytes = try std.Io.Dir.cwd().readFileAllocOptions(io, path, alloc, .limited(16 * 1024 * 1024), .@"1", 0);
    return decode(alloc, bytes);
}

pub fn readDefault(alloc: std.mem.Allocator, io: std.Io) ![]Record {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    return readFile(alloc, io, default_path);
}

pub fn formatProbe(records: []const Record, writer: anytype) !void {
    for (records) |record| {
        try writer.print("utmp={d},{s},{d},{s},{s},{s},{s},{d},{d},{d},{d},{d},{s}\n", .{
            record.kind_number, record.kind, record.pid, record.line, record.id,
            record.user, record.host, record.termination, record.exit_status,
            record.session, record.time_sec, record.time_usec, record.addr,
        });
    }
}
