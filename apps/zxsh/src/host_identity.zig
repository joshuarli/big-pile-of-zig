//! Host account and process identity, read through libc as Rust XSH does:
//! getpwnam_r and friends consult the directory service on macOS and NSS on
//! Linux, so neither /etc/passwd nor /etc/group is parsed here.
const std = @import("std");
const builtin = @import("builtin");
const lossyUtf8 = @import("source.zig").lossyUtf8;

extern "c" fn sysconf(c_int) c_long;
extern "c" fn getgroups(size: c_int, list: [*]std.c.gid_t) c_int;
extern "c" fn getgrouplist(name: [*:0]const u8, base: std.c.gid_t, groups: [*]std.c.gid_t, count: *c_int) c_int;

pub const User = struct { name: []const u8, uid: u32, gid: u32, home: []const u8, shell: []const u8 };
pub const Group = struct { name: []const u8, gid: u32, members: []const []const u8 };
pub const NamedGroup = struct { gid: u32, name: []const u8 };
pub const Process = struct { groups: []const NamedGroup, supplementary: []const u32 };

/// A refused lookup: `code` is the libc error when the message is its text.
pub const Failure = struct { kind: []const u8, message: []const u8 = "", code: ?std.posix.E = null };

pub fn Lookup(comptime T: type) type {
    return union(enum) { found: T, failure: Failure };
}

const pw_size_query: c_int = switch (builtin.os.tag) {
    .macos => 71,
    .linux => 70,
    else => @compileError("zxsh requires macOS or Linux"),
};
const gr_size_query: c_int = pw_size_query - 1;

fn bufferSize(query: c_int) usize {
    const size = sysconf(query);
    return if (size > 0) @intCast(size) else 16_384;
}

fn text(arena: std.mem.Allocator, value: ?[*:0]const u8) error{OutOfMemory}![]const u8 {
    return lossyUtf8(arena, if (value) |ptr| std.mem.span(ptr) else "");
}

fn userRecord(arena: std.mem.Allocator, rc: c_int, found: ?*std.c.passwd) error{OutOfMemory}!Lookup(User) {
    if (rc != 0) return .{ .failure = .{ .kind = "user-lookup", .code = @enumFromInt(rc) } };
    const entry = found orelse return .{ .failure = .{ .kind = "user-not-found", .message = "user was not found" } };
    return .{ .found = .{
        .name = try text(arena, entry.name),
        .uid = entry.uid,
        .gid = entry.gid,
        .home = try arena.dupe(u8, if (entry.dir) |dir| std.mem.span(dir) else ""),
        .shell = try text(arena, entry.shell),
    } };
}

pub fn userByUid(arena: std.mem.Allocator, uid: u32) error{OutOfMemory}!Lookup(User) {
    var entry: std.c.passwd = undefined;
    var found: ?*std.c.passwd = null;
    const buffer = try arena.alloc(u8, bufferSize(pw_size_query));
    const rc = std.c.getpwuid_r(uid, &entry, buffer.ptr, buffer.len, &found);
    return userRecord(arena, rc, found);
}

pub fn userByName(arena: std.mem.Allocator, name: []const u8) error{OutOfMemory}!Lookup(User) {
    if (std.mem.indexOfScalar(u8, name, 0) != null) return .{ .failure = .{ .kind = "user-name", .message = "user name cannot contain NUL" } };
    const name_z = try arena.dupeSentinel(u8, name, 0);
    var entry: std.c.passwd = undefined;
    var found: ?*std.c.passwd = null;
    const buffer = try arena.alloc(u8, bufferSize(pw_size_query));
    const rc = std.c.getpwnam_r(name_z, &entry, buffer.ptr, buffer.len, &found);
    return userRecord(arena, rc, found);
}

fn groupRecord(arena: std.mem.Allocator, rc: c_int, found: ?*std.c.group) error{OutOfMemory}!Lookup(Group) {
    if (rc != 0) return .{ .failure = .{ .kind = "group-lookup", .code = @enumFromInt(rc) } };
    const entry = found orelse return .{ .failure = .{ .kind = "group-not-found", .message = "group was not found" } };
    var members: std.ArrayList([]const u8) = .empty;
    var index: usize = 0;
    while (entry.mem[index]) |member| : (index += 1) try members.append(arena, try text(arena, member));
    return .{ .found = .{ .name = try text(arena, entry.name), .gid = entry.gid, .members = members.items } };
}

pub fn groupByGid(arena: std.mem.Allocator, gid: u32) error{OutOfMemory}!Lookup(Group) {
    var entry: std.c.group = undefined;
    var found: ?*std.c.group = null;
    const buffer = try arena.alloc(u8, bufferSize(gr_size_query));
    const rc = std.c.getgrgid_r(gid, &entry, buffer.ptr, buffer.len, &found);
    return groupRecord(arena, rc, found);
}

pub fn groupByName(arena: std.mem.Allocator, name: []const u8) error{OutOfMemory}!Lookup(Group) {
    if (std.mem.indexOfScalar(u8, name, 0) != null) return .{ .failure = .{ .kind = "group-name", .message = "group name cannot contain NUL" } };
    const name_z = try arena.dupeSentinel(u8, name, 0);
    var entry: std.c.group = undefined;
    var found: ?*std.c.group = null;
    const buffer = try arena.alloc(u8, bufferSize(gr_size_query));
    const rc = std.c.getgrnam_r(name_z, &entry, buffer.ptr, buffer.len, &found);
    return groupRecord(arena, rc, found);
}

/// The process file-creation mask, read from /proc on Linux so that reading
/// it does not change it, as Rust XSH does.
pub fn umask() i64 {
    if (builtin.os.tag == .linux) if (procUmask()) |mask| return mask;
    const previous = std.c.umask(0);
    _ = std.c.umask(previous);
    return previous;
}

fn procUmask() ?i64 {
    const fd = std.c.open("/proc/self/status", .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    if (fd < 0) return null;
    defer _ = std.c.close(fd);
    var buffer: [8192]u8 = undefined;
    var used: usize = 0;
    while (used < buffer.len) {
        const count = std.c.read(fd, buffer[used..].ptr, buffer.len - used);
        if (count <= 0) break;
        used += @intCast(count);
    }
    var lines = std.mem.splitScalar(u8, buffer[0..used], '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "Umask:")) continue;
        return std.fmt.parseInt(i64, std.mem.trim(u8, line["Umask:".len..], " \t"), 8) catch null;
    }
    return null;
}

/// `user.groups`: the account's memberships from getgrouplist plus the
/// requested primary group, sorted and deduplicated.
pub fn memberships(arena: std.mem.Allocator, name: []const u8, primary_gid: ?i64) error{OutOfMemory}!Lookup([]const u32) {
    const requested: ?u32 = if (primary_gid) |gid| (if (gid >= 0 and gid < std.math.maxInt(u32)) @intCast(gid) else return .{ .failure = .{ .kind = "user-groups", .message = "primary_gid must be between 0 and 4294967294" } }) else null;
    const account = switch (try userByName(arena, name)) {
        .found => |found| found,
        .failure => |failure| return .{ .failure = failure },
    };
    const primary = requested orelse account.gid;
    const ids = switch (try supplementaryFor(arena, name, primary)) {
        .found => |found| found,
        .failure => |failure| return .{ .failure = failure },
    };
    const with_primary = try arena.alloc(u32, ids.len + 1);
    @memcpy(with_primary[0..ids.len], ids);
    with_primary[ids.len] = primary;
    return .{ .found = sortedUnique(with_primary) };
}

pub fn supplementaryFor(arena: std.mem.Allocator, name: []const u8, primary: u32) error{OutOfMemory}!Lookup([]const u32) {
    if (std.mem.indexOfScalar(u8, name, 0) != null) return .{ .failure = .{ .kind = "user-name", .message = "user name cannot contain NUL" } };
    const name_z = try arena.dupeSentinel(u8, name, 0);
    var groups = try arena.alloc(std.c.gid_t, 16);
    while (true) {
        var count: c_int = @intCast(groups.len);
        if (getgrouplist(name_z, primary, groups.ptr, &count) >= 0) {
            const used = std.math.cast(usize, count) orelse return .{ .failure = .{ .kind = "user-groups", .message = "invalid group count from host" } };
            if (used > groups.len) return .{ .failure = .{ .kind = "user-groups", .message = "invalid group count from host" } };
            return .{ .found = groups[0..used] };
        }
        const reported = std.math.cast(usize, count) orelse 0;
        const required = if (reported > groups.len) reported else groups.len *| 2;
        if (required > 65_536) return .{ .failure = .{ .kind = "user-groups", .message = "host group list exceeds the supported size" } };
        groups = try arena.realloc(groups, required);
    }
}

fn sortedUnique(ids: []u32) []const u32 {
    std.mem.sort(u32, ids, {}, std.sort.asc(u32));
    var kept: usize = 0;
    for (ids) |id| {
        if (kept != 0 and ids[kept - 1] == id) continue;
        ids[kept] = id;
        kept += 1;
    }
    return ids[0..kept];
}

/// `unix.id`'s group lists: `groups` holds the kernel's groups and the real
/// gid, sorted and named; `supplementary` is the kernel's own list as given.
pub fn process(arena: std.mem.Allocator) error{OutOfMemory}!Lookup(Process) {
    var attempts: usize = 0;
    const kernel = while (attempts < 8) : (attempts += 1) {
        const wanted = getgroups(0, &[_]std.c.gid_t{});
        if (wanted < 0) return .{ .failure = .{ .kind = "unix-id", .code = std.posix.errno(wanted) } };
        const ids = try arena.alloc(std.c.gid_t, @intCast(wanted));
        const got = getgroups(wanted, ids.ptr);
        if (got >= 0) break ids[0..@intCast(got)];
        const code = std.posix.errno(got);
        if (code != .INVAL) return .{ .failure = .{ .kind = "unix-id", .code = code } };
    } else return .{ .failure = .{ .kind = "unix-id", .code = .INVAL } };
    const sorted = try arena.alloc(u32, kernel.len + 1);
    for (kernel, sorted[0..kernel.len]) |gid, *id| id.* = gid;
    sorted[kernel.len] = std.c.getgid();
    const ids = sortedUnique(sorted);
    const named = try arena.alloc(NamedGroup, ids.len);
    for (ids, named) |gid, *entry| entry.* = .{ .gid = gid, .name = switch (try groupName(arena, gid)) {
        .found => |name| name,
        .failure => |failure| return .{ .failure = failure },
    } };
    const supplementary = try arena.alloc(u32, kernel.len);
    for (kernel, supplementary) |gid, *id| id.* = gid;
    return .{ .found = .{ .groups = named, .supplementary = supplementary } };
}

const max_group_buffer = 16 << 20;

/// A group's name for `unix.id`, or its number when no entry names it.
fn groupName(arena: std.mem.Allocator, gid: u32) error{OutOfMemory}!Lookup([]const u8) {
    var buffer = try arena.alloc(u8, 16_384);
    while (true) {
        var entry: std.c.group = undefined;
        var found: ?*std.c.group = null;
        const rc = std.c.getgrgid_r(gid, &entry, buffer.ptr, buffer.len, &found);
        const code: std.posix.E = @enumFromInt(rc);
        switch (code) {
            .RANGE => {
                if (buffer.len >= max_group_buffer) return .{ .failure = .{ .kind = "unix-id", .message = "group lookup buffer is too large" } };
                buffer = try arena.realloc(buffer, buffer.len *| 2);
                continue;
            },
            .NOENT => return .{ .found = try std.fmt.allocPrint(arena, "{d}", .{gid}) },
            .SUCCESS => {},
            else => return .{ .failure = .{ .kind = "unix-id", .code = code } },
        }
        const record = found orelse return .{ .found = try std.fmt.allocPrint(arena, "{d}", .{gid}) };
        return .{ .found = try text(arena, record.name) };
    }
}
