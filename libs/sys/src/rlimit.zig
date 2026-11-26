//! Resource limits as XSH names them. `RLIM_INFINITY` is reported as null so
//! an unlimited value is never confused with a large finite one.

const std = @import("std");
const builtin = @import("builtin");

pub const infinity: u64 = std.math.maxInt(u64);
pub const Resource = struct { name: []const u8, number: u32 };

pub const resources = [_]Resource{
    .{ .name = "cpu", .number = 0 },
    .{ .name = "fsize", .number = 1 },
    .{ .name = "data", .number = 2 },
    .{ .name = "stack", .number = 3 },
    .{ .name = "core", .number = 4 },
    .{ .name = "rss", .number = 7 },
    .{ .name = "nproc", .number = 8 },
    .{ .name = "nofile", .number = 5 },
    .{ .name = "memlock", .number = 9 },
    .{ .name = "as", .number = 6 },
    .{ .name = "locks", .number = 10 },
    .{ .name = "sigpending", .number = 11 },
    .{ .name = "msgqueue", .number = 12 },
    .{ .name = "nice", .number = 13 },
    .{ .name = "rtprio", .number = 14 },
    .{ .name = "rttime", .number = 15 },
};

pub fn number(name: []const u8) ?u32 {
    for (resources) |resource| if (std.mem.eql(u8, resource.name, name)) return resource.number;
    return null;
}

pub fn nameOf(value: u32) ?[]const u8 {
    for (resources) |resource| if (resource.number == value) return resource.name;
    return null;
}

pub const Limit = struct {
    soft: ?u64,
    hard: ?u64,
};

pub fn finite(value: u64) ?u64 {
    return if (value == infinity) null else value;
}

fn raw(value: ?u64) u64 {
    return value orelse infinity;
}

pub const Error = error{ UnsupportedPlatform, UnknownResource, SystemCallFailed };

const Raw = extern struct { current: u64, maximum: u64 };

fn prlimit(pid: i32, resource: u32, new: ?Limit) Error!Limit {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    var replacement: ?Raw = if (new) |limit| .{ .current = raw(limit.soft), .maximum = raw(limit.hard) } else null;
    var old = Raw{ .current = 0, .maximum = 0 };
    const rc = std.os.linux.syscall4(
        std.os.linux.SYS.prlimit,
        @as(u32, @bitCast(pid)),
        resource,
        if (replacement) |*value| @intFromPtr(value) else 0,
        @intFromPtr(&old),
    );
    if (std.posix.errno(rc) != .SUCCESS) return error.SystemCallFailed;
    return .{ .soft = finite(old.current), .hard = finite(old.maximum) };
}

pub fn get(name: []const u8, pid: i32) Error!Limit {
    const resource = number(name) orelse return error.UnknownResource;
    if (pid < 0) return error.SystemCallFailed;
    return prlimit(pid, resource, null);
}

pub fn set(name: []const u8, pid: i32, limit: Limit) Error!void {
    const resource = number(name) orelse return error.UnknownResource;
    if (pid < 0) return error.SystemCallFailed;
    _ = try prlimit(pid, resource, limit);
}

pub fn formatLimit(alloc: std.mem.Allocator, limit: Limit) ![]const u8 {
    var soft_buf: [32]u8 = undefined;
    var hard_buf: [32]u8 = undefined;
    const soft = if (limit.soft) |value| try std.fmt.bufPrint(&soft_buf, "{d}", .{value}) else "unlimited";
    const hard = if (limit.hard) |value| try std.fmt.bufPrint(&hard_buf, "{d}", .{value}) else "unlimited";
    return std.fmt.allocPrint(alloc, "{s}/{s}", .{ soft, hard });
}
