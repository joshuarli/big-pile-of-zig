//! Raw filesystem identity and mount identity for transfer observations.
//!
//! `std.Io.File.Stat` omits the device, owner and change time that a transfer
//! must compare before publication. These helpers read those fields from an
//! already open descriptor or from a single confined name, never from an
//! ambient pathname.
const std = @import("std");
const builtin = @import("builtin");
const posix = std.posix;

pub const MountIdentity = struct {
    device: u64,
    mount_id: u64,
};

pub const Raw = struct {
    device: u64,
    inode: u64,
    mode: u32,
    uid: u32,
    gid: u32,
    links: u64,
    size: u64,
    blocks_512: u64,
    atime_ns: i128,
    mtime_ns: i128,
    ctime_ns: i128,
};

fn fromDarwin(st: std.c.Stat) Raw {
    return .{
        .device = @as(u64, @as(u32, @bitCast(st.dev))),
        .inode = st.ino,
        .mode = st.mode,
        .uid = st.uid,
        .gid = st.gid,
        .links = st.nlink,
        .size = @intCast(st.size),
        .blocks_512 = @bitCast(st.blocks),
        .atime_ns = @as(i128, st.atimespec.sec) * 1_000_000_000 + st.atimespec.nsec,
        .mtime_ns = @as(i128, st.mtimespec.sec) * 1_000_000_000 + st.mtimespec.nsec,
        .ctime_ns = @as(i128, st.ctimespec.sec) * 1_000_000_000 + st.ctimespec.nsec,
    };
}

fn fromLinux(st: std.os.linux.Statx) Raw {
    return .{
        .device = (@as(u64, st.dev_major) << 32) | st.dev_minor,
        .inode = st.ino,
        .mode = st.mode,
        .uid = st.uid,
        .gid = st.gid,
        .links = st.nlink,
        .size = st.size,
        .blocks_512 = st.blocks,
        .atime_ns = @as(i128, st.atime.sec) * 1_000_000_000 + st.atime.nsec,
        .mtime_ns = @as(i128, st.mtime.sec) * 1_000_000_000 + st.mtime.nsec,
        .ctime_ns = @as(i128, st.ctime.sec) * 1_000_000_000 + st.ctime.nsec,
    };
}

const linux_mask: std.os.linux.STATX = .{
    .TYPE = true,
    .MODE = true,
    .NLINK = true,
    .UID = true,
    .GID = true,
    .ATIME = true,
    .MTIME = true,
    .CTIME = true,
    .INO = true,
    .SIZE = true,
    .BLOCKS = true,
};

const at_symlink_nofollow: u32 = if (builtin.os.tag == .linux) 0x100 else 0x20;
const empty_path_flag: u32 = 0x1000;

pub const DescriptorObservation = union(enum) { stat: Raw, errno: posix.E };

pub fn observeDescriptor(fd: posix.fd_t) DescriptorObservation {
    if (builtin.os.tag == .linux) {
        var st: std.os.linux.Statx = undefined;
        const code = posix.errno(std.c.statx(fd, "", empty_path_flag, linux_mask, &st));
        return if (code == .SUCCESS) .{ .stat = fromLinux(st) } else .{ .errno = code };
    }
    var st: std.c.Stat = undefined;
    const code = posix.errno(std.c.fstat(fd, &st));
    return if (code == .SUCCESS) .{ .stat = fromDarwin(st) } else .{ .errno = code };
}

pub fn fromFd(fd: posix.fd_t) !Raw {
    return switch (observeDescriptor(fd)) {
        .stat => |stat| stat,
        .errno => error.MetadataUnavailable,
    };
}

/// Observes one name in an open directory without following a final symlink.
pub fn fromName(dirfd: posix.fd_t, name: []const u8) !Raw {
    if (std.mem.indexOfScalar(u8, name, 0) != null) return error.BadPathName;
    const name_z = posix.toPosixPath(name) catch return error.NameTooLong;
    if (builtin.os.tag == .linux) {
        var st: std.os.linux.Statx = undefined;
        if (std.c.statx(dirfd, &name_z, at_symlink_nofollow, linux_mask, &st) != 0)
            return error.MetadataUnavailable;
        return fromLinux(st);
    }
    var st: std.c.Stat = undefined;
    if (std.c.fstatat(dirfd, &name_z, &st, at_symlink_nofollow) != 0)
        return error.MetadataUnavailable;
    return fromDarwin(st);
}

pub fn mountId(fd: posix.fd_t) !MountIdentity {
    if (builtin.os.tag == .linux) {
        var mask = linux_mask;
        mask.MNT_ID = true;
        var st: std.os.linux.Statx = undefined;
        if (std.c.statx(fd, "", empty_path_flag, mask, &st) != 0) return error.MetadataUnavailable;
        return .{
            .device = (@as(u64, st.dev_major) << 32) | st.dev_minor,
            .mount_id = st.mnt_id,
        };
    }
    const raw = try fromFd(fd);
    return .{ .device = raw.device, .mount_id = raw.device };
}

test {
    _ = MountIdentity;
}
