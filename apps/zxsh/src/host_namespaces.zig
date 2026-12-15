//! Kernel facts `linux.namespaces` reports about one namespace, as pinned
//! XSH's `modules/linux/namespace.rs` reads them.
const std = @import("std");
const host_stat = @import("host_stat.zig");
const source = @import("source.zig");

const linux = std.os.linux;
const posix = std.posix;

pub const names = [_][]const u8{ "mnt", "uts", "ipc", "net", "pid", "user", "cgroup", "time" };

const NS_GET_USERNS: u32 = 0xb701;
const NS_GET_PARENT: u32 = 0xb702;
const RTM_NEWNSID: u16 = 88;
const RTM_GETNSID: u16 = 90;
const NLMSG_ERROR: u16 = 2;
const NETNSA_NSID: u16 = 1;
const NETNSA_FD: u16 = 3;

/// The inode a `/proc/PID/ns/NAME` link names (`net:[4026531840]`).
pub fn linkInode(target: []const u8) ?u64 {
    const start = std.mem.indexOf(u8, target, ":[") orelse return null;
    const rest = target[start + 2 ..];
    if (!std.mem.endsWith(u8, rest, "]")) return null;
    return std.fmt.parseInt(u64, rest[0 .. rest.len - 1], 10) catch null;
}

/// The parent pid in `/proc/PID/stat`, found after the command's closing
/// parenthesis because the command may contain spaces and parentheses.
pub fn statParent(stat: []const u8) ?i64 {
    const close = std.mem.lastIndexOfScalar(u8, stat, ')') orelse return null;
    var fields = std.mem.tokenizeAny(u8, stat[close + 1 ..], " \t\n\r\x0b\x0c");
    _ = fields.next() orelse return null;
    return std.fmt.parseInt(i64, fields.next() orelse return null, 10) catch null;
}

/// The command line with NULs as spaces, or `[comm]` for a kernel thread.
pub fn command(a: std.mem.Allocator, cmdline: []const u8, comm: ?[]const u8) error{OutOfMemory}!?[]const u8 {
    const words = try a.dupe(u8, cmdline);
    for (words) |*byte| if (byte.* == 0) {
        byte.* = ' ';
    };
    const trimmed = std.mem.trimEnd(u8, words, " ");
    if (trimmed.len != 0) {
        const shown = try source.lossyUtf8(a, trimmed);
        return shown;
    }
    const name = comm orelse return null;
    const kernel = try std.fmt.allocPrint(a, "[{s}]", .{std.mem.trimEnd(u8, name, &std.ascii.whitespace)});
    return kernel;
}

/// The inode of the namespace `request` relates `fd` to, or 0 when there is none.
fn related(fd: posix.fd_t, request: u32) u64 {
    const result = linux.ioctl(fd, request, 0);
    if (linux.errno(result) != .SUCCESS) return 0;
    const other: posix.fd_t = @intCast(result);
    defer _ = std.c.close(other);
    return switch (host_stat.descriptor(other)) {
        .stat => |stat| stat.inode,
        .errno => 0,
    };
}

pub const Relations = struct { parent: u64 = 0, owner: u64 = 0, netnsid: ?i64 = null };

pub fn relations(path: [*:0]const u8, kind: []const u8) Relations {
    const fd = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    if (std.c.errno(fd) != .SUCCESS) return .{};
    defer _ = std.c.close(fd);
    const lineage = std.mem.eql(u8, kind, "pid") or std.mem.eql(u8, kind, "user");
    return .{
        .parent = if (lineage) related(fd, NS_GET_PARENT) else 0,
        .owner = related(fd, NS_GET_USERNS),
        .netnsid = if (std.mem.eql(u8, kind, "net")) networkNamespaceId(fd) else null,
    };
}

/// The identifier the network subsystem assigned to a network namespace as
/// seen from this one, or null when none is assigned or the kernel cannot say.
fn networkNamespaceId(fd: posix.fd_t) ?i64 {
    const opened = linux.socket(linux.AF.NETLINK, linux.SOCK.RAW | linux.SOCK.CLOEXEC, 0);
    if (linux.errno(opened) != .SUCCESS) return null;
    const socket: posix.fd_t = @intCast(opened);
    defer _ = std.c.close(socket);
    var request: [28]u8 = @splat(0);
    std.mem.writeInt(u32, request[0..4], 28, .native);
    std.mem.writeInt(u16, request[4..6], RTM_GETNSID, .native);
    std.mem.writeInt(u16, request[6..8], 1, .native);
    std.mem.writeInt(u32, request[8..12], 1, .native);
    std.mem.writeInt(u16, request[20..22], 8, .native);
    std.mem.writeInt(u16, request[22..24], NETNSA_FD, .native);
    std.mem.writeInt(u32, request[24..28], @bitCast(fd), .native);
    if (linux.errno(linux.sendto(socket, &request, request.len, 0, null, 0)) != .SUCCESS) return null;
    var buffer: [256]u8 = undefined;
    const count = linux.recvfrom(socket, &buffer, buffer.len, 0, null, null);
    if (linux.errno(count) != .SUCCESS or count < 16) return null;
    const reply = buffer[0..count];
    const message_type = std.mem.readInt(u16, reply[4..6], .native);
    if (message_type == NLMSG_ERROR or message_type != RTM_NEWNSID) return null;
    var at: usize = 20;
    while (at + 4 <= reply.len) {
        const length: usize = std.mem.readInt(u16, reply[at..][0..2], .native);
        const attribute = std.mem.readInt(u16, reply[at + 2 ..][0..2], .native);
        if (length < 4) return null;
        if (attribute == NETNSA_NSID and at + 8 <= reply.len) {
            const id = std.mem.readInt(i32, reply[at + 4 ..][0..4], .native);
            return if (id == -1) null else id;
        }
        at += (length + 3) & ~@as(usize, 3);
    }
    return null;
}

pub const Mount = struct { kind: []const u8, inode: u64, target: []const u8 };

/// Mount points of namespace files bound into the filesystem, in mount table order.
pub fn nsfsMounts(a: std.mem.Allocator, table: []const u8) error{OutOfMemory}![]Mount {
    var mounts: std.ArrayList(Mount) = .empty;
    var lines = std.mem.splitScalar(u8, table, '\n');
    while (lines.next()) |line| {
        const split = std.mem.indexOf(u8, line, " - ") orelse continue;
        const after = line[split + 3 ..];
        var after_fields = std.mem.splitScalar(u8, after, ' ');
        if (!std.mem.eql(u8, after_fields.first(), "nsfs")) continue;
        var fields = std.mem.splitScalar(u8, line[0..split], ' ');
        for (0..3) |_| _ = fields.next() orelse break;
        const root = fields.next() orelse continue;
        const target = fields.next() orelse continue;
        const open = std.mem.indexOf(u8, root, ":[") orelse continue;
        const rest = root[open + 2 ..];
        if (!std.mem.endsWith(u8, rest, "]")) continue;
        const inode = std.fmt.parseInt(u64, rest[0 .. rest.len - 1], 10) catch continue;
        try mounts.append(a, .{ .kind = root[0..open], .inode = inode, .target = try unescape(a, target) });
    }
    return mounts.items;
}

/// Reverses the octal escapes mountinfo uses for spaces and newlines.
fn unescape(a: std.mem.Allocator, field: []const u8) error{OutOfMemory}![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var at: usize = 0;
    while (at < field.len) {
        if (field[at] == '\\' and at + 4 <= field.len and for (field[at + 1 .. at + 4]) |digit| {
            if (digit < '0' or digit > '7') break false;
        } else true) {
            const value = @as(u32, field[at + 1] - '0') * 64 + @as(u32, field[at + 2] - '0') * 8 + (field[at + 3] - '0');
            try out.append(a, @truncate(value));
            at += 4;
        } else {
            try out.append(a, field[at]);
            at += 1;
        }
    }
    return source.lossyUtf8(a, out.items);
}

test "namespace links, stat parents and mount escapes" {
    try std.testing.expectEqual(@as(?u64, 4026531840), linkInode("net:[4026531840]"));
    try std.testing.expectEqual(@as(?u64, null), linkInode("net:4026531840"));
    try std.testing.expectEqual(@as(?i64, 1), statParent("42 (a) b) S 1 42 42"));
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const mounts = try nsfsMounts(arena.allocator(), "36 35 0:4 net:[4026532] /run/a\\040b rw - nsfs nsfs rw\n37 35 0:5 / /x rw - ext4 /dev/sda rw\n");
    try std.testing.expectEqual(@as(usize, 1), mounts.len);
    try std.testing.expectEqualStrings("/run/a b", mounts[0].target);
    try std.testing.expectEqualStrings("[kworker/0]", (try command(arena.allocator(), "", "kworker/0\n")).?);
    try std.testing.expectEqualStrings("sh -c x", (try command(arena.allocator(), "sh\x00-c\x00x\x00", null)).?);
}
