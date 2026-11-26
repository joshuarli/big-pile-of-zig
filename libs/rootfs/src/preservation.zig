//! Descriptor-based metadata capture and preservation. It composes the ported
//! xattr, ACL and sparse modules over an already checked descriptor; no
//! pathname is resolved here. `copy` moves logical bytes and punches the
//! source's holes on the destination before applying metadata.
const std = @import("std");
const builtin = @import("builtin");
const metadata = @import("metadata.zig");
const xattr = @import("xattr.zig");
const acl = @import("acl.zig");
const sparse = @import("sparse.zig");
const Io = std.Io;

pub const Preservation = enum { copy, move };

pub const Options = struct {
    xattrs: bool = true,
    acl: bool = true,
    timestamps: bool = true,
    mode: bool = true,
    sparse: bool = true,
    /// XSH omits `security.capability` when copying across owners.
    skip_xattrs: []const []const u8 = &.{},
};

fn file(fd: std.posix.fd_t) Io.File {
    return .{ .handle = fd, .flags = .{ .nonblocking = false } };
}

fn toTime(value: Io.Timestamp) metadata.Time {
    const ns = value.nanoseconds;
    return .{
        .sec = @intCast(@divFloor(ns, 1_000_000_000)),
        .nsec = @intCast(@mod(ns, 1_000_000_000)),
    };
}

fn toTimestamp(value: metadata.Time) Io.Timestamp {
    return .{ .nanoseconds = @as(i96, value.sec) * 1_000_000_000 + value.nsec };
}

pub fn deinit(allocator: std.mem.Allocator, captured: metadata.Metadata) void {
    if (captured.xattrs.len != 0) xattr.freeXattrs(allocator, @constCast(captured.xattrs));
    if (captured.aces.len != 0) metadata.freeAces(allocator, @constCast(captured.aces));
    if (captured.native_acl) |native| allocator.free(native.bytes);
    if (captured.holes.len != 0) allocator.free(@constCast(captured.holes));
}

const Owner = struct { mode: u32, uid: u32, gid: u32 };

/// Owner and mode of an already open descriptor. Linux uses statx with
/// AT_EMPTY_PATH; macOS uses fstat. Neither resolves a pathname.
fn ownerOf(fd: std.posix.fd_t) ?Owner {
    if (builtin.os.tag == .linux) {
        var info: std.os.linux.Statx = undefined;
        const mask: std.os.linux.STATX = .{ .MODE = true, .UID = true, .GID = true };
        const rc = std.c.statx(fd, "", 0x1000, mask, &info);
        if (rc != 0) return null;
        return .{ .mode = info.mode, .uid = info.uid, .gid = info.gid };
    }
    var info: std.c.Stat = undefined;
    if (std.c.fstat(fd, &info) != 0) return null;
    return .{ .mode = info.mode, .uid = info.uid, .gid = info.gid };
}

/// Captures xattrs, ACL, timestamps, mode, owner and sparse holes from `fd`.
/// Every returned slice is allocated with `allocator`.
pub fn capture(allocator: std.mem.Allocator, io: Io, fd: std.posix.fd_t) !metadata.Metadata {
    const info = try file(fd).stat(io);
    const xattrs = try xattr.capture(allocator, xattr.Target.fromFd(fd), .{});
    errdefer xattr.freeXattrs(allocator, xattrs);
    const acl_meta = try acl.capture(allocator, fd);
    errdefer deinit(allocator, acl_meta);
    const holes = try sparse.capture(allocator, fd, info.size);
    errdefer allocator.free(@constCast(holes));
    const owner = ownerOf(fd) orelse return error.MetadataUnavailable;
    return .{
        .xattrs = xattrs,
        .aces = acl_meta.aces,
        .native_acl = acl_meta.native_acl,
        .times = .{
            .atime = if (info.atime) |t| toTime(t) else null,
            .mtime = toTime(info.mtime),
        },
        .holes = holes,
        .mode = @intCast(owner.mode),
        .uid = owner.uid,
        .gid = owner.gid,
    };
}

fn sameOwner(captured: metadata.Metadata, fd: std.posix.fd_t) bool {
    const owner = ownerOf(fd) orelse return false;
    return owner.uid == captured.uid and owner.gid == captured.gid;
}

/// Applies captured metadata to `fd`. A copy drops setuid/setgid when the
/// destination owner differs, matching XSH's normalization of a metadata copy.
pub fn apply(allocator: std.mem.Allocator, io: Io, fd: std.posix.fd_t, captured: metadata.Metadata, policy: Preservation, options: Options) !void {
    if (options.xattrs) {
        try xattr.restore(allocator, xattr.Target.fromFd(fd), captured.xattrs, .{}, .{ .skip = options.skip_xattrs });
    }
    if (options.acl) try acl.restore(allocator, fd, .{ .aces = captured.aces, .native_acl = captured.native_acl });
    if (options.mode) {
        var bits = captured.mode & 0o7777;
        if (policy == .copy and !sameOwner(captured, fd)) bits &= ~@as(std.posix.mode_t, 0o6000);
        try file(fd).setPermissions(io, .fromMode(bits));
    }
    if (options.timestamps) {
        const mtime = captured.times.mtime orelse return error.MetadataUnavailable;
        try file(fd).setTimestamps(io, .{
            .access_timestamp = if (captured.times.atime) |t| .{ .new = toTimestamp(t) } else .unchanged,
            .modify_timestamp = .{ .new = toTimestamp(mtime) },
        });
    }
    if (options.sparse) try sparse.punch(fd, captured.holes);
}

/// Copies one file between descriptors, preserving its extents and metadata.
/// Returns the number of logical bytes copied.
pub fn copy(allocator: std.mem.Allocator, io: Io, source: std.posix.fd_t, dest: std.posix.fd_t, options: Options) !u64 {
    const captured = try capture(allocator, io, source);
    defer deinit(allocator, captured);
    const info = try file(source).stat(io);
    const holes = try sparse.copy(allocator, io, source, dest, info.size);
    defer allocator.free(@constCast(holes));
    try apply(allocator, io, dest, captured, .copy, options);
    return info.size;
}

test {
    _ = metadata;
}
