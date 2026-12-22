//! Inode metadata of a descriptor or of a path, the same on every host.
const std = @import("std");
const builtin = @import("builtin");
const rootfs = @import("rootfs");

const c = std.c;
const posix = std.posix;

pub const Stat = struct {
    mode: u32,
    uid: u32,
    size: u64,
    device: u64,
    inode: u64,
    atime: c.timespec,
    mtime: c.timespec,
};

pub const Observation = union(enum) { stat: Stat, errno: posix.E };

pub fn descriptor(fd: posix.fd_t) Observation {
    return switch (rootfs.observeDescriptor(fd)) {
        .stat => |raw| .{ .stat = .{
            .mode = raw.mode,
            .uid = raw.uid,
            .size = raw.size,
            .device = raw.device,
            .inode = raw.inode,
            .atime = timespec(raw.atime_ns),
            .mtime = timespec(raw.mtime_ns),
        } },
        .errno => |errno| .{ .errno = errno },
    };
}

/// Stats `path` relative to `dirfd`, following a final symlink only when `follow` is set.
pub fn at(dirfd: posix.fd_t, path: [*:0]const u8, follow: bool) Observation {
    const flags: u32 = if (follow) 0 else c.AT.SYMLINK_NOFOLLOW;
    if (builtin.os.tag == .linux) {
        const linux = std.os.linux;
        var st: linux.Statx = undefined;
        const mask: linux.STATX = .{ .TYPE = true, .MODE = true, .UID = true, .ATIME = true, .MTIME = true, .INO = true, .SIZE = true };
        const code = posix.errno(c.statx(dirfd, path, flags, mask, &st));
        if (code != .SUCCESS) return .{ .errno = code };
        return .{ .stat = .{
            .mode = st.mode,
            .uid = st.uid,
            .size = st.size,
            .device = (@as(u64, st.dev_major) << 32) | st.dev_minor,
            .inode = st.ino,
            .atime = .{ .sec = @intCast(st.atime.sec), .nsec = @intCast(st.atime.nsec) },
            .mtime = .{ .sec = @intCast(st.mtime.sec), .nsec = @intCast(st.mtime.nsec) },
        } };
    }
    var st: c.Stat = undefined;
    const code = posix.errno(c.fstatat(dirfd, path, &st, flags));
    if (code != .SUCCESS) return .{ .errno = code };
    return .{ .stat = .{
        .mode = st.mode,
        .uid = st.uid,
        .size = @intCast(st.size),
        .device = @as(u64, @as(u32, @bitCast(st.dev))),
        .inode = st.ino,
        .atime = st.atimespec,
        .mtime = st.mtimespec,
    } };
}

/// What a path names, or why it is not known.
pub const Found = enum {
    directory,
    other,
    /// Nothing, or a link to nothing.
    absent,
    /// The call failed any other way: ask `std.Io`, whose error says how.
    unknown,
};

/// `at`, for a script's own tests of a path. Through `std.Io` a stat is queued on the ring, where
/// the kernel always hands it to a worker thread: two context switches and several times the cost
/// of the call, which a script that tests every file of a tree pays each time.
pub fn probe(dirfd: posix.fd_t, path: []const u8, follow: bool) Found {
    if (std.mem.indexOfScalar(u8, path, 0) != null) return .unknown;
    const name = posix.toPosixPath(path) catch return .unknown;
    return switch (at(dirfd, &name, follow)) {
        .stat => |stat| if (stat.mode & posix.S.IFMT == posix.S.IFDIR) .directory else .other,
        .errno => |code| if (code == .NOENT) .absent else .unknown,
    };
}

fn timespec(ns: i128) c.timespec {
    return .{ .sec = @intCast(@divFloor(ns, std.time.ns_per_s)), .nsec = @intCast(@mod(ns, std.time.ns_per_s)) };
}

test "a probe tells directories, other files, links and nothing apart" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDir(io, "folder", .default_dir);
    try tmp.dir.writeFile(io, .{ .sub_path = "file", .data = "" });
    try tmp.dir.symLink(io, "folder", "to-folder", .{});
    try tmp.dir.symLink(io, "nothing", "to-nothing", .{});
    try tmp.dir.symLink(io, "to-self", "to-self", .{});
    const long: [posix.PATH_MAX]u8 = @splat('a');
    for ([_]struct { []const u8, Found, Found }{
        .{ "folder", .directory, .directory },
        .{ "file", .other, .other },
        .{ "to-folder", .directory, .other },
        .{ "to-nothing", .absent, .other },
        .{ "to-self", .unknown, .other },
        .{ "missing", .absent, .absent },
        .{ "", .absent, .absent },
        .{ "file/below", .unknown, .unknown },
        .{ "a\x00b", .unknown, .unknown },
        .{ &long, .unknown, .unknown },
    }) |case| {
        const path, const followed, const itself = case;
        try std.testing.expectEqual(followed, probe(tmp.dir.handle, path, true));
        try std.testing.expectEqual(itself, probe(tmp.dir.handle, path, false));
    }
}
