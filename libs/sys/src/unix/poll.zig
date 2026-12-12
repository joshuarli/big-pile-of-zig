//! `unix.poll_fds` request validation and the portable poll(2) step. XSH
//! reports only ready entries, in request order, using readable, writable,
//! hangup and invalid output names.

const std = @import("std");

pub const limit = 64;
pub const readable: i16 = 0x001;
pub const writable: i16 = 0x004;
pub const hangup: i16 = 0x010;
pub const invalid_fd: i16 = 0x020;
pub const error_flag: i16 = 0x008;

pub const Request = struct {
    fd: i64,
    events: []const []const u8,
};

pub const Entry = struct { fd: i32, events: i16 = 0 };

pub const Error = error{
    TooManyEntries,
    InvalidFd,
    DuplicateFd,
    UnknownEvent,
    SystemCallFailed,
};

pub fn requestFlag(name: []const u8) ?i16 {
    if (std.mem.eql(u8, name, "readable")) return readable;
    if (std.mem.eql(u8, name, "writable")) return writable;
    return null;
}

pub fn validate(alloc: std.mem.Allocator, requests: []const Request) Error![]Entry {
    if (requests.len > limit) return error.TooManyEntries;
    const entries = alloc.alloc(Entry, requests.len) catch return error.SystemCallFailed;
    errdefer alloc.free(entries);
    for (requests, 0..) |request, index| {
        if (request.fd < 0 or request.fd > std.math.maxInt(i32)) return error.InvalidFd;
        for (requests[0..index]) |previous| {
            if (previous.fd == request.fd) return error.DuplicateFd;
        }
        var flags: i16 = 0;
        for (request.events) |name| {
            flags |= requestFlag(name) orelse return error.UnknownEvent;
        }
        entries[index] = .{ .fd = @intCast(request.fd), .events = flags };
    }
    return entries;
}

pub fn free(alloc: std.mem.Allocator, entries: []Entry) void {
    alloc.free(entries);
}

pub fn poll(entries: []Entry, timeout_ms: i32) Error!void {
    if (entries.len > limit) return error.TooManyEntries;
    var fds: [limit]std.posix.pollfd = undefined;
    for (entries, 0..) |entry, index| {
        fds[index] = .{ .fd = entry.fd, .events = entry.events, .revents = 0 };
    }
    const count = std.posix.poll(fds[0..entries.len], timeout_ms) catch return error.SystemCallFailed;
    _ = count;
    for (entries, 0..) |*entry, index| {
        entry.events = fds[index].revents & (readable | writable | hangup | invalid_fd | error_flag);
    }
}

pub fn eventName(flag: i16) ?[]const u8 {
    return switch (flag) {
        readable => "readable",
        writable => "writable",
        hangup => "hangup",
        invalid_fd => "invalid",
        error_flag => "error",
        else => null,
    };
}

pub fn formatProbe(entries: []const Entry, writer: anytype) !void {
    for (entries) |entry| {
        if (entry.events == 0) continue;
        try writer.print("poll={d}:", .{entry.fd});
        var first = true;
        var bit: i16 = 1;
        while (bit != 0) : (bit <<= 1) {
            if (entry.events & bit == 0) continue;
            const name = eventName(bit) orelse continue;
            if (!first) try writer.writeByte(',');
            try writer.writeAll(name);
            first = false;
        }
        try writer.writeByte('\n');
    }
}
