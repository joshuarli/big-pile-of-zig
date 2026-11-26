//! Account queries XSH makes through `user.*`: passwd records, supplementary
//! group names and the caller's current identity. Live ID calls are Linux-only;
//! record parsing works on any host and is what the contract cases replay.

const std = @import("std");
const builtin = @import("builtin");

pub const Passwd = struct {
    name: []const u8,
    password: []const u8,
    uid: u64,
    gid: u64,
    gecos: []const u8,
    home: []const u8,
    shell: []const u8,
};

pub const Error = error{ UnsupportedPlatform, InvalidName, InvalidId, NotFound, MalformedRecord, OutOfMemory };

pub fn validateName(name: []const u8) Error!void {
    if (name.len == 0 or name.len > 255) return error.InvalidName;
    for (name) |byte| {
        if (byte == ':' or byte == 0 or byte == '\n' or byte == '\\') return error.InvalidName;
    }
}

pub fn validateId(id: i64) Error!u32 {
    if (id < 0 or id >= 4294967294) return error.InvalidId;
    return @intCast(id);
}

pub fn parseLine(alloc: std.mem.Allocator, line: []const u8) Error!Passwd {
    var fields = std.mem.splitScalar(u8, line, ':');
    const name = fields.next() orelse return error.MalformedRecord;
    const password = fields.next() orelse return error.MalformedRecord;
    const uid_text = fields.next() orelse return error.MalformedRecord;
    const gid_text = fields.next() orelse return error.MalformedRecord;
    const gecos = fields.next() orelse return error.MalformedRecord;
    const home = fields.next() orelse return error.MalformedRecord;
    const shell = fields.next() orelse return error.MalformedRecord;
    if (fields.next() != null) return error.MalformedRecord;
    try validateName(name);
    return .{
        .name = try alloc.dupe(u8, name),
        .password = try alloc.dupe(u8, password),
        .uid = std.fmt.parseInt(u64, uid_text, 10) catch return error.MalformedRecord,
        .gid = std.fmt.parseInt(u64, gid_text, 10) catch return error.MalformedRecord,
        .gecos = try alloc.dupe(u8, gecos),
        .home = try alloc.dupe(u8, home),
        .shell = try alloc.dupe(u8, shell),
    };
}

pub fn parsePasswd(alloc: std.mem.Allocator, text: []const u8) Error![]Passwd {
    var users: std.ArrayList(Passwd) = .empty;
    errdefer users.deinit(alloc);
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        try users.append(alloc, try parseLine(alloc, line));
    }
    return users.toOwnedSlice(alloc);
}

pub fn byName(users: []const Passwd, name: []const u8) ?Passwd {
    for (users) |user| if (std.mem.eql(u8, user.name, name)) return user;
    return null;
}

pub fn byUid(users: []const Passwd, uid: u64) ?Passwd {
    for (users) |user| if (user.uid == uid) return user;
    return null;
}

pub fn nameForUid(users: []const Passwd, uid: u64) ?[]const u8 {
    if (byUid(users, uid)) |user| return user.name;
    return null;
}

pub fn readPasswd(alloc: std.mem.Allocator, io: std.Io, path: []const u8) Error![]Passwd {
    const text = std.Io.Dir.cwd().readFileAllocOptions(io, path, alloc, .limited(4 * 1024 * 1024), .@"1", 0) catch return error.UnsupportedPlatform;
    return parsePasswd(alloc, text);
}

pub fn currentUid() Error!u64 {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    return std.os.linux.getuid();
}

pub fn current(alloc: std.mem.Allocator, io: std.Io) Error!Passwd {
    const uid = try currentUid();
    const users = try readPasswd(alloc, io, "/etc/passwd");
    return byUid(users, uid) orelse error.NotFound;
}

pub fn formatProbe(user: Passwd, writer: anytype) !void {
    try writer.print("user={s},{d},{d},{s},{s},{s}\n", .{
        user.name, user.uid, user.gid, user.gecos, user.home, user.shell,
    });
}
