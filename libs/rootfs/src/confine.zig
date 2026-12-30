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
    if (path.len == 0 or std.mem.findScalar(u8, path, 0) != null) return error.BadPathName;
    if (std.Io.Dir.path.isAbsolute(path)) return error.BadPathName;
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| {
        if (std.mem.eql(u8, part, "..")) return error.BadPathName;
    }
}

pub fn leaf(path: []const u8) ConfineError![]const u8 {
    try validate(path);
    const found = std.mem.findScalarLast(u8, path, '/') orelse return path;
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
    if (path.len == 0 or std.Io.Dir.path.isAbsolute(path) or std.mem.findScalar(u8, path, 0) != null) return .invalid_path;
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
    return openLinuxFlags(dirfd, path, flags, mode, resolveFlags(no_symlinks), code_out);
}

fn openLinuxFlags(dirfd: posix.fd_t, path: []const u8, flags: posix.O, mode: posix.mode_t, resolve: u64, code_out: ?*posix.E) ConfineError!posix.fd_t {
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

/// Strictly regular read-only acquisition. The Linux O_PATH open resolves
/// through the same kernel-bounded lookup without opening a device or FIFO
/// for I/O. No ambient pathname is reopened after checking its type.
/// Other systems (and kernels without the needed proc descriptor support)
/// fail closed; the older observation APIs are unchanged.
pub const RegularOpenError = ConfineError || error{ NotRegular, RegularOpenUnavailable, IdentityChanged, MetadataUnavailable };

const sysstat = @import("sysstat.zig");

fn sameRegular(a: sysstat.Raw, b: sysstat.Raw) bool {
    return a.mode & posix.S.IFMT == posix.S.IFREG and b.mode & posix.S.IFMT == posix.S.IFREG and
        a.device == b.device and a.inode == b.inode;
}

fn closeFd(fd: posix.fd_t) void {
    _ = posix.system.close(fd);
}

const PinnedRegular = struct {
    fd: posix.fd_t,
    stat: sysstat.Raw,

    fn close(self: PinnedRegular) void {
        closeFd(self.fd);
    }
};

fn pinRegular(dirfd: posix.fd_t, path: []const u8) RegularOpenError!PinnedRegular {
    if (comptime builtin.os.tag != .linux or @sizeOf(c_long) != 8) return error.RegularOpenUnavailable;
    try validate(path);
    const pin = try openLinuxFlags(dirfd, path, .{ .PATH = true, .CLOEXEC = true }, 0, resolveFlags(false), null);
    errdefer closeFd(pin);
    const stat = sysstat.fromFd(pin) catch return error.MetadataUnavailable;
    if (stat.mode & posix.S.IFMT == posix.S.IFDIR) return error.IsDir;
    if (stat.mode & posix.S.IFMT != posix.S.IFREG) return error.NotRegular;
    return .{ .fd = pin, .stat = stat };
}

// Authenticate the proc mount and pin its own process fd directory before
// following the generated numeric descriptor link. This is the same Linux
// descriptor pattern used by ordinary-file image initialization; it never
// follows a user-supplied proc link or reopens the source path.
const StatFs = extern struct { f_type: c_long, rest: [15]c_long };
extern "c" fn fstatfs(fd: c_int, stats: *StatFs) c_int;
const proc_magic: c_long = 0x9fa0;

fn openOwnProcFdDir() RegularOpenError!posix.fd_t {
    if (comptime builtin.os.tag != .linux or @sizeOf(c_long) != 8) return error.RegularOpenUnavailable;
    const flags: posix.O = .{ .PATH = true, .DIRECTORY = true, .NOFOLLOW = true, .CLOEXEC = true };
    const root = rawOpenAt(posix.AT.FDCWD, "/proc", @bitCast(flags), 0, null) catch return error.RegularOpenUnavailable;
    defer closeFd(root);
    var fs: StatFs = undefined;
    if (posix.errno(fstatfs(root, &fs)) != .SUCCESS or fs.f_type != proc_magic) return error.RegularOpenUnavailable;
    return openLinuxFlags(root, "self/fd", .{ .PATH = true, .DIRECTORY = true, .CLOEXEC = true }, 0, RESOLVE_BENEATH | RESOLVE_NO_MAGICLINKS | RESOLVE_NO_XDEV, null) catch return error.RegularOpenUnavailable;
}

fn reopenRegular(pin: PinnedRegular) RegularOpenError!posix.fd_t {
    if (comptime builtin.os.tag != .linux or @sizeOf(c_long) != 8) return error.RegularOpenUnavailable;
    const current = sysstat.fromFd(pin.fd) catch return error.MetadataUnavailable;
    if (!sameRegular(pin.stat, current)) return error.IdentityChanged;
    const proc = try openOwnProcFdDir();
    defer closeFd(proc);
    var buffer: [32]u8 = undefined;
    const name = std.fmt.bufPrint(&buffer, "{d}", .{pin.fd}) catch unreachable;
    const entry = sysstat.fromName(proc, name) catch return error.RegularOpenUnavailable;
    if (entry.mode & posix.S.IFMT != posix.S.IFLNK) return error.RegularOpenUnavailable;
    const path_flags: posix.O = .{ .PATH = true, .CLOEXEC = true };
    const witness = rawOpenAt(proc, name, @bitCast(path_flags), 0, null) catch return error.RegularOpenUnavailable;
    defer closeFd(witness);
    const witness_stat = sysstat.fromFd(witness) catch return error.MetadataUnavailable;
    if (!sameRegular(pin.stat, witness_stat)) return error.IdentityChanged;
    const read_flags: posix.O = .{ .CLOEXEC = true, .NONBLOCK = true, .NOCTTY = true };
    const fd = try rawOpenAt(proc, name, @bitCast(read_flags), 0, null);
    errdefer closeFd(fd);
    const opened = sysstat.fromFd(fd) catch return error.MetadataUnavailable;
    if (!sameRegular(pin.stat, opened)) return error.IdentityChanged;
    return fd;
}

pub fn openRegular(dirfd: posix.fd_t, path: []const u8) RegularOpenError!posix.fd_t {
    const pin = try pinRegular(dirfd, path);
    defer pin.close();
    return reopenRegular(pin);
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

test "regular confined reopen uses a pinned inode after pathname replacement" {
    if (comptime builtin.os.tag != .linux or @sizeOf(c_long) != 8) return error.SkipZigTest;
    const testing = std.testing;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    const root = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(root);
    const dirfd = try openSearchableRoot(root);
    defer closeFd(dirfd);
    try tmp.dir.writeFile(io, .{ .sub_path = "original", .data = "old" });
    try tmp.dir.writeFile(io, .{ .sub_path = "replacement", .data = "new" });
    try tmp.dir.createDir(io, "directory", .default_dir);
    try tmp.dir.symLink(io, "original", "alias", .{});
    try tmp.dir.symLink(io, "directory", "nonregular", .{});
    try testing.expectError(error.IsDir, openRegular(dirfd, "nonregular"));
    try testing.expectError(error.FileNotFound, openRegular(dirfd, "absent"));
    try testing.expectError(error.BadPathName, openRegular(dirfd, "../outside"));
    try tmp.dir.symLink(io, "../original", "directory/escape", .{});
    const subdir = try openSearchable(dirfd, "directory");
    defer closeFd(subdir);
    try testing.expectError(error.AccessDenied, openRegular(subdir, "escape"));

    const pin = try pinRegular(dirfd, "alias");
    defer pin.close();
    try tmp.dir.deleteFile(io, "alias");
    try tmp.dir.symLink(io, "replacement", "alias", .{});
    const old_fd = try reopenRegular(pin);
    defer closeFd(old_fd);
    const new_fd = try openRegular(dirfd, "alias");
    defer closeFd(new_fd);
    var old_buffer: [3]u8 = undefined;
    var new_buffer: [3]u8 = undefined;
    const old_file: std.Io.File = .{ .handle = old_fd, .flags = .{ .nonblocking = true } };
    const new_file: std.Io.File = .{ .handle = new_fd, .flags = .{ .nonblocking = true } };
    try testing.expectEqual(@as(usize, 3), try old_file.readPositionalAll(io, &old_buffer, 0));
    try testing.expectEqual(@as(usize, 3), try new_file.readPositionalAll(io, &new_buffer, 0));
    try testing.expectEqualStrings("old", &old_buffer);
    try testing.expectEqualStrings("new", &new_buffer);
    try testing.expect(!sameRegular(try sysstat.fromFd(old_fd), try sysstat.fromFd(new_fd)));
    // Model nonregular descriptor metadata without opening any special file.
    for ([_]u32{ posix.S.IFIFO, posix.S.IFCHR, posix.S.IFBLK, posix.S.IFSOCK, posix.S.IFDIR }) |kind| {
        var fake = pin.stat;
        fake.mode = kind;
        try testing.expect(!sameRegular(pin.stat, fake));
    }
}
