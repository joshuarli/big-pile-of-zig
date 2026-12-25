//! Descriptor-relative filesystem operations under a confined root.
//!
//! Every pathname that names a directory walks through `confine`, so a link
//! planted or swapped in the tree cannot redirect a lookup outside the root.
//! Leaf names are handed to `std.Io.Dir` on an already confined descriptor.
const std = @import("std");
const confine = @import("confine.zig");
const Io = std.Io;

pub const Root = @This();

fd: std.posix.fd_t,

fn closeFd(fd: std.posix.fd_t) void {
    _ = std.posix.system.close(fd);
}

pub fn open(path: []const u8) !Root {
    return .{ .fd = try confine.openRoot(path) };
}

/// Opens a root that may be a directory to enter but not to list.
pub fn openSearchable(path: []const u8) !Root {
    return .{ .fd = try confine.openSearchableRoot(path) };
}

pub fn close(root: Root) void {
    closeFd(root.fd);
}

/// A confined parent directory with its leaf name. The descriptor is owned
/// by the scoped value and is independent of the root's lifetime.
pub const Scoped = struct {
    dir: Io.Dir,
    name: []const u8,

    pub fn close(scoped: Scoped, io: Io) void {
        scoped.dir.close(io);
    }
};

fn borrowRoot(root: Root, name: []const u8) !Scoped {
    return .{
        .dir = .{ .handle = try confine.open(root.fd, ".", .dir, 0, false) },
        .name = name,
    };
}

/// Opens the parent of `path` with kernel confinement. `strict` also refuses
/// symlinks in every component, as mutations require.
pub fn parent(root: Root, io: Io, path: []const u8, strict: bool) !Scoped {
    _ = io;
    const name = try confine.leaf(path);
    const end = std.mem.lastIndexOfScalar(u8, path, '/') orelse return borrowRoot(root, name);
    if (end == 0) return borrowRoot(root, name);
    const fd = try confine.open(root.fd, path[0..end], .dir, 0, strict);
    return .{ .dir = .{ .handle = fd }, .name = name };
}

pub fn openFile(root: Root, path: []const u8) !Io.File {
    const fd = try confine.open(root.fd, path, .read, 0, false);
    return .{ .handle = fd, .flags = .{ .nonblocking = false } };
}

pub fn createFile(root: Root, path: []const u8, truncate: bool, mode: std.posix.mode_t) !Io.File {
    const fd = try confine.open(
        root.fd,
        path,
        if (truncate) .write else .create_new,
        mode,
        false,
    );
    return .{ .handle = fd, .flags = .{ .nonblocking = false } };
}

pub fn stat(root: Root, io: Io, path: []const u8) !Io.File.Stat {
    const fd = try confine.open(root.fd, path, .stat, 0, false);
    defer closeFd(fd);
    const file: Io.File = .{ .handle = fd, .flags = .{ .nonblocking = false } };
    return file.stat(io);
}

pub fn statNoFollow(root: Root, io: Io, path: []const u8) !Io.File.Stat {
    const scoped = try root.parent(io, path, true);
    defer scoped.close(io);
    return scoped.dir.statFile(io, scoped.name, .{ .follow_symlinks = false });
}

pub fn isDir(root: Root, io: Io, path: []const u8) bool {
    const info = root.stat(io, path) catch return false;
    return info.kind == .directory;
}

pub fn exists(root: Root, io: Io, path: []const u8) bool {
    _ = root.stat(io, path) catch return false;
    return true;
}

pub fn readLink(root: Root, io: Io, path: []const u8, buffer: []u8) ![]const u8 {
    const scoped = try root.parent(io, path, true);
    defer scoped.close(io);
    const len = try scoped.dir.readLink(io, scoped.name, buffer);
    return buffer[0..len];
}

pub fn symLink(root: Root, io: Io, target: []const u8, path: []const u8) !void {
    const scoped = try root.parent(io, path, true);
    defer scoped.close(io);
    try scoped.dir.symLink(io, target, scoped.name, .{});
}

pub fn mkdir(root: Root, io: Io, path: []const u8, parents: bool, mode: std.posix.mode_t) !void {
    if (parents) {
        try root.ensureDir(io, path);
        if (root.isDir(io, path)) return;
    }
    const scoped = try root.parent(io, path, true);
    defer scoped.close(io);
    try scoped.dir.createDir(io, scoped.name, std.Io.File.Permissions.fromMode(mode));
}

pub fn unlink(root: Root, io: Io, path: []const u8) !void {
    const scoped = try root.parent(io, path, true);
    defer scoped.close(io);
    try scoped.dir.deleteFile(io, scoped.name);
}

pub fn removeDir(root: Root, io: Io, path: []const u8) !void {
    const scoped = try root.parent(io, path, true);
    defer scoped.close(io);
    try scoped.dir.deleteDir(io, scoped.name);
}

pub fn rename(root: Root, io: Io, from: []const u8, to: []const u8, replace: bool) !void {
    const source = try root.parent(io, from, true);
    defer source.close(io);
    const dest = try root.parent(io, to, true);
    defer dest.close(io);
    if (replace) {
        try source.dir.rename(source.name, dest.dir, dest.name, io);
    } else {
        try source.dir.renamePreserve(source.name, dest.dir, dest.name, io);
    }
}

pub fn write(root: Root, io: Io, path: []const u8, bytes: []const u8, mode: std.posix.mode_t) !void {
    var file = try root.createFile(path, true, mode);
    defer file.close(io);
    try file.writePositionalAll(io, bytes, 0);
}

pub fn readAlloc(root: Root, io: Io, gpa: std.mem.Allocator, path: []const u8, max: usize) ![]u8 {
    var file = try root.openFile(path);
    defer file.close(io);
    var buffer: [4096]u8 = undefined;
    var reader = file.reader(io, &buffer);
    const bytes = try reader.interface.allocRemaining(gpa, .limited(max));
    return bytes;
}

fn ensureDir(root: Root, io: Io, path: []const u8) !void {
    try confine.validate(path);
    var start: usize = 0;
    while (start < path.len) {
        const rest = path[start..];
        const slash = std.mem.indexOfScalar(u8, rest, '/') orelse rest.len;
        start += slash;
        if (start >= path.len) break;
        const prefix = path[0..start];
        if (prefix.len == 0) {
            start += 1;
            continue;
        }
        const fd = confine.open(root.fd, prefix, .dir, 0, true) catch |err| switch (err) {
            // macOS reports EINVAL, not ENOENT, for a strict open of a
            // missing component; the create below is the same resolution.
            error.FileNotFound, error.BadPathName => {
                const scoped = try root.parent(io, prefix, true);
                defer scoped.close(io);
                try scoped.dir.createDir(io, scoped.name, .default_dir);
                start += 1;
                continue;
            },
            else => return err,
        };
        closeFd(fd);
        start += 1;
    }
}

test {
    _ = confine;
}
