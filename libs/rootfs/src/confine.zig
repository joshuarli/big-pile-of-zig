//! Kernel-confined descriptor opens.
//!
//! Linux: `openat2` with `RESOLVE_BENEATH | RESOLVE_NO_MAGICLINKS`, retried on
//! transient `EAGAIN`. macOS: `openat` with `O_RESOLVE_BENEATH`. A prefix
//! check on a string is never used as the confinement mechanism.
const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;
const posix = std.posix;

pub const ConfineError = error{
    BadPathName,
    AccessDenied,
    FileNotFound,
    NotDir,
    SymLinkLoop,
    NameTooLong,
    SystemResources,
    ProcessFdQuotaExceeded,
    SystemFdQuotaExceeded,
    WouldBlock,
    PathAlreadyExists,
    IsDir,
    ReadOnlyFileSystem,
    FileSystem,
    Unexpected,
};

pub const Intent = enum {
    read,
    write,
    create_new,
    stat,
    dir,
    dir_anchor,
};

pub fn validate(path: []const u8) ConfineError!void {
    if (path.len == 0 or std.mem.indexOfScalar(u8, path, 0) != null) return error.BadPathName;
    if (std.fs.path.isAbsolute(path)) return error.BadPathName;
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| {
        if (std.mem.eql(u8, part, "..")) return error.BadPathName;
    }
}

pub fn leaf(path: []const u8) ConfineError![]const u8 {
    try validate(path);
    const found = std.mem.lastIndexOfScalar(u8, path, '/') orelse return path;
    const name = path[found + 1 ..];
    if (name.len == 0) return error.BadPathName;
    return name;
}

/// Opens the trusted root anchor. This is the one ambient pathname lookup.
pub fn openRoot(path: []const u8) ConfineError!posix.fd_t {
    const flags: posix.O = .{ .DIRECTORY = true, .CLOEXEC = true };
    return rawOpenAt(posix.AT.FDCWD, path, @bitCast(flags), 0, null);
}

/// Opens the trusted root anchor as `openRoot` does, or only for lookups below
/// it when the directory may be entered but not listed.
pub fn openSearchableRoot(path: []const u8) ConfineError!posix.fd_t {
    return openRoot(path) catch |err| {
        if (err != error.AccessDenied or builtin.os.tag != .linux) return err;
        const flags: posix.O = .{ .PATH = true, .DIRECTORY = true, .CLOEXEC = true };
        return rawOpenAt(posix.AT.FDCWD, path, @bitCast(flags), 0, null);
    };
}

/// Opens a directory beneath `dirfd` as an anchor of its own, or only for
/// lookups below it when it may be entered but not listed.
pub fn openSearchable(dirfd: posix.fd_t, path: []const u8) ConfineError!posix.fd_t {
    return open(dirfd, path, .dir, 0, false) catch |err| {
        if (err != error.AccessDenied or builtin.os.tag != .linux) return err;
        return open(dirfd, path, .dir_anchor, 0, false);
    };
}

extern "c" fn openat(dirfd: c_int, path: [*:0]const u8, flags: c_int, mode: c_uint) c_int;

fn rawOpenAt(dirfd: posix.fd_t, path: []const u8, flags: u32, mode: posix.mode_t, code_out: ?*posix.E) ConfineError!posix.fd_t {
    const path_z = posix.toPosixPath(path) catch {
        if (code_out) |out| out.* = .NAMETOOLONG;
        return error.NameTooLong;
    };
    const rc = openat(dirfd, &path_z, @bitCast(flags), mode);
    const code = posix.errno(rc);
    if (code == .SUCCESS) {
        return @intCast(rc);
    }
    if (code_out) |out| out.* = code;
    return errno(code);
}

fn map(err: anyerror) ConfineError {
    return switch (err) {
        error.BadPathName => error.BadPathName,
        error.AccessDenied, error.PermissionDenied => error.AccessDenied,
        error.FileNotFound => error.FileNotFound,
        error.NotDir => error.NotDir,
        error.SymLinkLoop => error.SymLinkLoop,
        error.NameTooLong => error.NameTooLong,
        error.SystemResources => error.SystemResources,
        error.ProcessFdQuotaExceeded => error.ProcessFdQuotaExceeded,
        error.SystemFdQuotaExceeded => error.SystemFdQuotaExceeded,
        error.WouldBlock => error.WouldBlock,
        error.PathAlreadyExists => error.PathAlreadyExists,
        error.IsDir => error.IsDir,
        error.ReadOnlyFileSystem => error.ReadOnlyFileSystem,
        error.FileSystem => error.FileSystem,
        else => error.Unexpected,
    };
}

fn errno(code: posix.E) ConfineError {
    return switch (code) {
        .INVAL, .BADF, .FAULT => error.BadPathName,
        .ACCES, .PERM => error.AccessDenied,
        .NOENT => error.FileNotFound,
        .NOTDIR => error.NotDir,
        .LOOP => error.SymLinkLoop,
        .NAMETOOLONG => error.NameTooLong,
        .AGAIN => error.WouldBlock,
        .EXIST => error.PathAlreadyExists,
        .ISDIR => error.IsDir,
        .XDEV => error.AccessDenied,
        .ROFS => error.ReadOnlyFileSystem,
        .MFILE => error.ProcessFdQuotaExceeded,
        .NFILE => error.SystemFdQuotaExceeded,
        .NOMEM => error.SystemResources,
        .IO => error.FileSystem,
        else => |e| {
            if (std.mem.eql(u8, @tagName(e), "NOTCAPABLE")) return error.AccessDenied;
            return error.Unexpected;
        },
    };
}

/// Opens `path` beneath `dirfd`. Every lookup, including intermediate
/// components and the final symlink, is decided by the kernel.
pub fn open(dirfd: posix.fd_t, path: []const u8, intent: Intent, mode: posix.mode_t, no_symlinks: bool) ConfineError!posix.fd_t {
    try validate(path);
    return openBeneath(dirfd, path, intent, mode, no_symlinks, null);
}

pub const ObservationOpen = union(enum) {
    fd: posix.fd_t,
    invalid_path,
    errno: posix.E,
};

/// The `no_symlinks` modes refuse a symlink in any component (`ELOOP`).
pub const ObservationAccess = enum { read, read_no_symlinks, directory, directory_no_symlinks, list_directory };

/// Observations allow internal `..` components; the kernel checks confinement.
/// The caller owns the returned descriptor. Read opens are nonblocking.
/// Kernel errors retain their errno so callers can report exact observations.
pub fn openObservation(dirfd: posix.fd_t, path: []const u8, access: ObservationAccess) ObservationOpen {
    if (path.len == 0 or std.fs.path.isAbsolute(path) or std.mem.indexOfScalar(u8, path, 0) != null) return .invalid_path;
    var code: posix.E = .IO;
    const intent: Intent = switch (access) {
        .read, .read_no_symlinks => .read,
        .directory, .directory_no_symlinks => .dir_anchor,
        .list_directory => .dir,
    };
    const no_symlinks = access == .read_no_symlinks or access == .directory_no_symlinks;
    const fd = openBeneath(dirfd, path, intent, 0, no_symlinks, &code) catch return .{ .errno = code };
    return .{ .fd = fd };
}

fn openBeneath(dirfd: posix.fd_t, path: []const u8, intent: Intent, mode: posix.mode_t, no_symlinks: bool, code_out: ?*posix.E) ConfineError!posix.fd_t {
    if (builtin.os.tag == .linux) return openLinux(dirfd, path, intent, mode, no_symlinks, code_out);
    return openDarwin(dirfd, path, intent, mode, no_symlinks, code_out);
}

const OpenHow = extern struct {
    flags: u64,
    mode: u64,
    resolve: u64,
};

// include/uapi/linux/openat2.h, `how->resolve` bits.
const RESOLVE_NO_XDEV: u64 = 0x01;
const RESOLVE_NO_MAGICLINKS: u64 = 0x02;
const RESOLVE_NO_SYMLINKS: u64 = 0x04;
const RESOLVE_BENEATH: u64 = 0x08;
const RESOLVE_IN_ROOT: u64 = 0x10;
const RESOLVE_CACHED: u64 = 0x20;

fn resolveFlags(no_symlinks: bool) u64 {
    var resolve = RESOLVE_BENEATH | RESOLVE_NO_MAGICLINKS;
    if (no_symlinks) resolve |= RESOLVE_NO_SYMLINKS;
    return resolve;
}

fn openLinux(dirfd: posix.fd_t, path: []const u8, intent: Intent, mode: posix.mode_t, no_symlinks: bool, code_out: ?*posix.E) ConfineError!posix.fd_t {
    var flags: posix.O = .{ .CLOEXEC = true, .NOCTTY = true };
    switch (intent) {
        .read => {
            flags.NONBLOCK = true;
        },
        .write => {
            flags.ACCMODE = .WRONLY;
            flags.CREAT = true;
            flags.TRUNC = true;
            flags.NONBLOCK = true;
        },
        .create_new => {
            flags.ACCMODE = .WRONLY;
            flags.CREAT = true;
            flags.EXCL = true;
            flags.TRUNC = true;
        },
        .stat => flags.NONBLOCK = true,
        .dir => flags.DIRECTORY = true,
        .dir_anchor => flags = .{ .PATH = true, .DIRECTORY = true, .CLOEXEC = true },
    }
    const resolve = resolveFlags(no_symlinks);
    const bits: u32 = @bitCast(flags);
    var how = OpenHow{ .flags = bits, .mode = mode, .resolve = resolve };
    const path_z = posix.toPosixPath(path) catch {
        if (code_out) |out| out.* = .NAMETOOLONG;
        return error.NameTooLong;
    };
    var attempts: usize = 0;
    while (true) {
        const rc = linux.syscall4(
            .openat2,
            @as(usize, @intCast(dirfd)),
            @intFromPtr(&path_z),
            @intFromPtr(&how),
            @sizeOf(OpenHow),
        );
        const code = linux.errno(rc);
        switch (code) {
            .SUCCESS => return @bitCast(@as(u32, @truncate(rc))),
            .AGAIN => {
                attempts += 1;
                if (attempts < 8) continue;
            },
            else => {},
        }
        if (code_out) |out| out.* = code;
        return errno(code);
    }
}

fn openDarwin(dirfd: posix.fd_t, path: []const u8, intent: Intent, mode: posix.mode_t, no_symlinks: bool, code_out: ?*posix.E) ConfineError!posix.fd_t {
    const accmode: posix.ACCMODE = switch (intent) {
        .read, .stat, .dir, .dir_anchor => .RDONLY,
        .write, .create_new => .WRONLY,
    };
    var flags: posix.O = .{
        .ACCMODE = accmode,
        .CLOEXEC = true,
        .RESOLVE_BENEATH = true,
    };
    switch (intent) {
        .read, .stat => flags.NONBLOCK = true,
        .write => {
            flags.CREAT = true;
            flags.TRUNC = true;
        },
        .create_new => {
            flags.CREAT = true;
            flags.EXCL = true;
            flags.TRUNC = true;
        },
        .dir, .dir_anchor => flags.DIRECTORY = true,
    }
    if (no_symlinks) {
        const O_NOFOLLOW_ANY: u32 = 0x2000_0000;
        const bits: u32 = @bitCast(flags);
        flags = @bitCast(bits | O_NOFOLLOW_ANY);
    }
    if (intent == .write or intent == .create_new) {
        const fd = posix.openat(dirfd, path, flags, mode) catch |err| return map(err);
        return fd;
    }
    return rawOpenAt(dirfd, path, @bitCast(flags), 0, code_out);
}

test "validate rejects escapes and accepts relative names" {
    try std.testing.expectError(error.BadPathName, validate(""));
    try std.testing.expectError(error.BadPathName, validate("/etc/passwd"));
    try std.testing.expectError(error.BadPathName, validate("a/../b"));
    try std.testing.expectError(error.BadPathName, validate("a/.."));
    try std.testing.expectError(error.BadPathName, validate("a\x00b"));
    try validate("a/b/c");
    try validate(".");
    try std.testing.expectEqualStrings("c", try leaf("a/b/c"));
    try std.testing.expectEqualStrings("c", try leaf("c"));
}

test "Linux openat2 resolve flags match the kernel UAPI" {
    try std.testing.expectEqual(@as(u64, 0x01), RESOLVE_NO_XDEV);
    try std.testing.expectEqual(@as(u64, 0x02), RESOLVE_NO_MAGICLINKS);
    try std.testing.expectEqual(@as(u64, 0x04), RESOLVE_NO_SYMLINKS);
    try std.testing.expectEqual(@as(u64, 0x08), RESOLVE_BENEATH);
    try std.testing.expectEqual(@as(u64, 0x10), RESOLVE_IN_ROOT);
    try std.testing.expectEqual(@as(u64, 0x20), RESOLVE_CACHED);

    const following = resolveFlags(false);
    try std.testing.expectEqual(RESOLVE_BENEATH | RESOLVE_NO_MAGICLINKS, following);
    try std.testing.expect(following & RESOLVE_NO_XDEV == 0);
    try std.testing.expect(following & RESOLVE_NO_SYMLINKS == 0);
    try std.testing.expect(following & RESOLVE_IN_ROOT == 0);
    try std.testing.expect(following & RESOLVE_CACHED == 0);

    const nofollow = resolveFlags(true);
    try std.testing.expectEqual(RESOLVE_BENEATH | RESOLVE_NO_MAGICLINKS | RESOLVE_NO_SYMLINKS, nofollow);
    try std.testing.expect(nofollow & RESOLVE_NO_XDEV == 0);
}
