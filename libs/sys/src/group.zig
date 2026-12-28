//! Group records and supplementary group ids XSH reads for account queries.

const std = @import("std");
const builtin = @import("builtin");

pub const Group = struct {
    name: []const u8,
    password: []const u8,
    gid: u64,
    members: [][]const u8,

    pub fn deinit(self: Group, alloc: std.mem.Allocator) void {
        alloc.free(self.name);
        alloc.free(self.password);
        for (self.members) |member| alloc.free(member);
        alloc.free(self.members);
    }
};

pub const Error = error{ UnsupportedPlatform, InvalidName, InvalidId, NotFound, MalformedRecord, SystemCallFailed, OutOfMemory };

pub fn validateName(name: []const u8) Error!void {
    if (name.len == 0 or name.len > 255) return error.InvalidName;
    for (name) |byte| {
        if (byte == ':' or byte == 0 or byte == '\n' or byte == '\\') return error.InvalidName;
    }
}

pub fn validateGid(id: i64) Error!u32 {
    if (id < 0 or id >= 4294967294) return error.InvalidId;
    return @intCast(id);
}

pub fn parseLine(alloc: std.mem.Allocator, line: []const u8) Error!Group {
    var fields = std.mem.splitScalar(u8, line, ':');
    const name = fields.next() orelse return error.MalformedRecord;
    const password = fields.next() orelse return error.MalformedRecord;
    const gid_text = fields.next() orelse return error.MalformedRecord;
    const members_text = fields.next() orelse return error.MalformedRecord;
    if (fields.next() != null) return error.MalformedRecord;
    try validateName(name);
    const gid = std.fmt.parseInt(u64, gid_text, 10) catch return error.MalformedRecord;
    var members: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (members.items) |member| alloc.free(member);
        members.deinit(alloc);
    }
    var iterator = std.mem.splitScalar(u8, members_text, ',');
    while (iterator.next()) |member| {
        if (member.len == 0) continue;
        try members.ensureUnusedCapacity(alloc, 1);
        members.appendAssumeCapacity(try alloc.dupe(u8, member));
    }
    const owned_name = try alloc.dupe(u8, name);
    errdefer alloc.free(owned_name);
    const owned_password = try alloc.dupe(u8, password);
    errdefer alloc.free(owned_password);
    return .{
        .name = owned_name,
        .password = owned_password,
        .gid = gid,
        .members = try members.toOwnedSlice(alloc),
    };
}

pub fn parseGroups(alloc: std.mem.Allocator, text: []const u8) Error![]Group {
    var groups: std.ArrayList(Group) = .empty;
    errdefer {
        for (groups.items) |group| group.deinit(alloc);
        groups.deinit(alloc);
    }
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        try groups.ensureUnusedCapacity(alloc, 1);
        groups.appendAssumeCapacity(try parseLine(alloc, line));
    }
    return groups.toOwnedSlice(alloc);
}

pub fn byName(groups: []const Group, name: []const u8) ?Group {
    for (groups) |group| if (std.mem.eql(u8, group.name, name)) return group;
    return null;
}

pub fn byGid(groups: []const Group, gid: u64) ?Group {
    for (groups) |group| if (group.gid == gid) return group;
    return null;
}

pub fn readGroups(alloc: std.mem.Allocator, io: std.Io, path: []const u8) Error![]Group {
    const text = std.Io.Dir.cwd().readFileAllocOptions(io, path, alloc, .limited(4 * 1024 * 1024), .@"1", 0) catch return error.UnsupportedPlatform;
    defer alloc.free(text);
    return parseGroups(alloc, text);
}

pub fn currentGid() Error!u64 {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    return std.os.linux.getgid();
}

pub fn supplementary(alloc: std.mem.Allocator) Error![]u32 {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    const count = std.os.linux.getgroups(0, null);
    if (std.posix.errno(count) != .SUCCESS) return error.SystemCallFailed;
    const ids = try alloc.alloc(u32, count);
    errdefer alloc.free(ids);
    const rc = std.os.linux.getgroups(ids.len, @ptrCast(ids.ptr));
    if (std.posix.errno(rc) != .SUCCESS) return error.SystemCallFailed;
    return ids;
}

pub fn formatProbe(group: Group, writer: anytype) !void {
    try writer.print("group={s},{d},", .{ group.name, group.gid });
    for (group.members, 0..) |member, index| {
        if (index != 0) try writer.writeByte(',');
        try writer.writeAll(member);
    }
    try writer.writeByte('\n');
}
