//! Descriptor-based extended attributes, ported from
//! `pmarreck/xattr_stream@e721f36` (`src/xattr_stream.zig`, `src/linux.zig`,
//! `src/darwin.zig`, `src/names.zig`) and changed to operate on the descriptor
//! the rooted layer already checked. Regular files and directories use
//! `fgetxattr`, `fsetxattr`, `flistxattr` and `fremovexattr`; symlinks use the
//! same confined parent descriptor plus its leaf name, through `/proc/self/fd`
//! on Linux or `F_GETPATH` on macOS, because the kernel has no `fgetxattrat`.
//!
//! Allocation contract: `get`, `list` and `capture` return memory owned by the
//! caller; free it with the allocator passed to them. `NameList.deinit` and
//! `freeXattrs` release their slices. Set, size and remove never allocate.
const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;
const posix = std.posix;
const c = std.c;
const names = @import("xattr_names.zig");
const confine = @import("confine.zig");
const metadata = @import("metadata.zig");

pub const Error = error{
    Missing,
    Unsupported,
    ReadOnly,
    Permission,
    TooLarge,
    NotFound,
    PathAlreadyExists,
    InvalidMode,
    InvalidName,
    InvalidPath,
    Changed,
    BufferTooSmall,
    OutOfMemory,
    Io,
};

/// XSH's create/replace policy maps to the OS atomic flags.
pub const Mode = enum { upsert, create, replace };

pub const Options = struct {
    /// XSH passes native names; the donor's logical grammar is available with
    /// `raw_names = false`.
    raw_names: bool = true,
    max_value_len: usize = default_max_value_len,
};

pub const default_max_value_len: usize = 64 << 10;
pub const max_get_attempts: usize = 4;
pub const optimistic_read_len: usize = 4096;

threadlocal var last_os_error_code: i32 = 0;

pub fn lastOsError() i32 {
    return last_os_error_code;
}

fn setOsError(code: i32) void {
    last_os_error_code = code;
}

const Ctx = enum { generic, read };

pub const Target = struct {
    fd: posix.fd_t,
    /// Non-null for symlink operations on a leaf of this confined directory.
    parent_fd: ?posix.fd_t = null,
    leaf: [:0]const u8 = "",

    pub fn fromFd(fd: posix.fd_t) Target {
        return .{ .fd = fd };
    }

    /// The leaf is copied so the target cannot change after admission.
    pub fn fromLink(allocator: std.mem.Allocator, parent_fd: posix.fd_t, path: []const u8) !Target {
        const leaf = confine.leaf(path) catch return error.InvalidPath;
        const saved = try allocator.dupeSentinel(u8, leaf, 0);
        return .{ .fd = parent_fd, .parent_fd = parent_fd, .leaf = saved };
    }

    pub fn deinit(self: *Target, allocator: std.mem.Allocator) void {
        if (self.parent_fd != null) allocator.free(@constCast(self.leaf));
        self.* = undefined;
    }

    fn leafPath(self: Target, buf: []u8) Error![:0]const u8 {
        if (self.parent_fd == null) return error.InvalidPath;
        if (builtin.os.tag == .linux) {
            const written = std.fmt.bufPrint(buf, "/proc/self/fd/{d}/{s}", .{ self.fd, self.leaf }) catch return error.InvalidPath;
            buf[written.len] = 0;
            return buf[0..written.len :0];
        }
        if (std.c.fcntl(self.fd, darwin.F_GETPATH, buf.ptr) != 0) return error.InvalidPath;
        const len = std.mem.indexOfScalar(u8, buf, 0) orelse return error.InvalidPath;
        if (len + self.leaf.len + 2 > buf.len) return error.InvalidPath;
        buf[len] = '/';
        @memcpy(buf[len + 1 ..][0..self.leaf.len], self.leaf);
        buf[len + 1 + self.leaf.len] = 0;
        return buf[0 .. len + 1 + self.leaf.len :0];
    }

    fn nofollow(self: Target) c_int {
        return if (self.parent_fd != null) darwin.XATTR_NOFOLLOW else 0;
    }

    pub fn size(self: Target, name: [:0]const u8) Error!usize {
        if (builtin.os.tag == .linux) {
            if (self.parent_fd != null) {
                var buf: [320]u8 = undefined;
                return linuxCheck(linux.lgetxattr(try self.leafPath(&buf), name, &linux_dummy, 0), .generic);
            }
            return linuxCheck(linux.fgetxattr(self.fd, name, &linux_dummy, 0), .generic);
        }
        if (self.parent_fd != null) {
            var buf: [posix.PATH_MAX]u8 = undefined;
            const path = try self.leafPath(&buf);
            const rc = darwin.getxattr(path.ptr, name, null, 0, 0, self.nofollow());
            if (rc < 0) return darwinError(darwin.errnoNow(), .generic);
            return @intCast(rc);
        }
        const rc = darwin.fgetxattr(self.fd, name, null, 0, 0, 0);
        if (rc < 0) return darwinError(darwin.errnoNow(), .generic);
        return @intCast(rc);
    }

    pub fn read(self: Target, name: [:0]const u8, buf: []u8) Error!usize {
        if (buf.len == 0) {
            const found = try self.size(name);
            return if (found == 0) 0 else error.BufferTooSmall;
        }
        if (builtin.os.tag == .linux) {
            if (self.parent_fd != null) {
                var path_buf: [320]u8 = undefined;
                return linuxCheck(linux.lgetxattr(try self.leafPath(&path_buf), name, buf.ptr, buf.len), .read);
            }
            return linuxCheck(linux.fgetxattr(self.fd, name, buf.ptr, buf.len), .read);
        }
        if (self.parent_fd != null) {
            var path_buf: [posix.PATH_MAX]u8 = undefined;
            const path = try self.leafPath(&path_buf);
            const rc = darwin.getxattr(path.ptr, name, buf.ptr, buf.len, 0, self.nofollow());
            if (rc < 0) return darwinError(darwin.errnoNow(), .read);
            return @intCast(rc);
        }
        const rc = darwin.fgetxattr(self.fd, name, buf.ptr, buf.len, 0, 0);
        if (rc < 0) return darwinError(darwin.errnoNow(), .read);
        return @intCast(rc);
    }

    pub fn write(self: Target, name: [:0]const u8, value: []const u8, mode: Mode) Error!void {
        if (builtin.os.tag == .linux) {
            const flags = linuxFlags(mode);
            if (self.parent_fd != null) {
                var buf: [320]u8 = undefined;
                _ = try linuxCheck(linux.lsetxattr(try self.leafPath(&buf), name, value.ptr, value.len, flags), .generic);
            } else {
                _ = try linuxCheck(linux.fsetxattr(self.fd, name, value.ptr, value.len, flags), .generic);
            }
            return;
        }
        const flags = darwinFlags(mode);
        if (self.parent_fd != null) {
            var buf: [posix.PATH_MAX]u8 = undefined;
            const path = try self.leafPath(&buf);
            if (darwin.setxattr(path.ptr, name, value.ptr, value.len, 0, flags | self.nofollow()) != 0)
                return darwinError(darwin.errnoNow(), .generic);
            return;
        }
        if (darwin.fsetxattr(self.fd, name, value.ptr, value.len, 0, flags) != 0)
            return darwinError(darwin.errnoNow(), .generic);
    }

    pub fn remove(self: Target, name: [:0]const u8) Error!void {
        if (builtin.os.tag == .linux) {
            if (self.parent_fd != null) {
                var buf: [320]u8 = undefined;
                _ = try linuxCheck(linux.lremovexattr(try self.leafPath(&buf), name), .generic);
            } else {
                _ = try linuxCheck(linux.fremovexattr(self.fd, name), .generic);
            }
            return;
        }
        if (self.parent_fd != null) {
            var buf: [posix.PATH_MAX]u8 = undefined;
            const path = try self.leafPath(&buf);
            if (darwin.removexattr(path.ptr, name, self.nofollow()) != 0)
                return darwinError(darwin.errnoNow(), .generic);
            return;
        }
        if (darwin.fremovexattr(self.fd, name, 0) != 0)
            return darwinError(darwin.errnoNow(), .generic);
    }

    fn listCall(self: Target, buf: ?[*]u8, len: usize) isize {
        if (builtin.os.tag == .linux) return 0;
        if (self.parent_fd != null) {
            var path_buf: [posix.PATH_MAX]u8 = undefined;
            const path = self.leafPath(&path_buf) catch return -1;
            return darwin.listxattr(path.ptr, @ptrCast(buf), len, self.nofollow());
        }
        return darwin.flistxattr(self.fd, @ptrCast(buf), len, 0);
    }

    fn listRawCall(self: Target, buf: [*]u8, len: usize) usize {
        if (self.parent_fd != null) {
            var path_buf: [320]u8 = undefined;
            const path = self.leafPath(&path_buf) catch return linuxFailure(linux.E.INVAL);
            return linux.llistxattr(path, buf, len);
        }
        return linux.flistxattr(self.fd, buf, len);
    }

    fn listInto(self: Target, buf: []u8, query: bool) Error!?usize {
        if (builtin.os.tag == .linux) {
            var dummy: [1]u8 = undefined;
            const ptr: [*]u8 = if (query and buf.len == 0) &dummy else buf.ptr;
            const len: usize = if (query and buf.len == 0) 1 else buf.len;
            const rc = self.listRawCall(ptr, len);
            const err = linux.errno(rc);
            if (err == .RANGE) return null;
            _ = try linuxCheck(rc, .read);
            return rc;
        }
        const rc = if (query and buf.len == 0) self.listCall(null, 0) else self.listCall(buf.ptr, buf.len);
        const err = darwin.errnoNow();
        if (rc < 0 and err == .RANGE) return null;
        if (rc < 0) return darwinError(err, .read);
        return @intCast(rc);
    }

    pub fn listRaw(self: Target, allocator: std.mem.Allocator) Error![]u8 {
        var small: [optimistic_read_len]u8 = undefined;
        if (try self.listInto(&small, false)) |got| {
            return allocator.dupe(u8, small[0..got]) catch error.OutOfMemory;
        }
        const expected = (try self.listInto(&.{}, true)) orelse return error.Changed;
        var attempt: usize = 0;
        while (attempt < max_get_attempts) : (attempt += 1) {
            const buf = allocator.alloc(u8, expected) catch return error.OutOfMemory;
            var kept = false;
            defer if (!kept) allocator.free(buf);
            const got = (try self.listInto(buf, false)) orelse continue;
            if (got == expected) {
                kept = true;
                return buf;
            }
            return allocator.dupe(u8, buf[0..got]) catch error.OutOfMemory;
        }
        return error.Changed;
    }
};

var linux_dummy: [1]u8 = undefined;

fn linuxFailure(err: linux.E) usize {
    return @bitCast(-@as(isize, @intFromEnum(err)));
}

fn linuxFlags(mode: Mode) usize {
    return switch (mode) {
        .upsert => 0,
        .create => 1,
        .replace => 2,
    };
}

fn darwinFlags(mode: Mode) c_int {
    return switch (mode) {
        .upsert => 0,
        .create => darwin.XATTR_CREATE,
        .replace => darwin.XATTR_REPLACE,
    };
}

fn linuxMap(err: linux.E, ctx: Ctx) Error {
    setOsError(@intCast(@intFromEnum(err)));
    return switch (err) {
        .NODATA => error.Missing,
        .OPNOTSUPP => error.Unsupported,
        .ROFS => error.ReadOnly,
        .ACCES, .PERM => error.Permission,
        .@"2BIG", .NOSPC, .DQUOT, .FBIG => error.TooLarge,
        .RANGE => if (ctx == .read) error.BufferTooSmall else error.TooLarge,
        .NOENT, .NOTDIR, .LOOP => error.NotFound,
        .EXIST => error.PathAlreadyExists,
        .NAMETOOLONG, .INVAL => error.InvalidName,
        .NOMEM => error.OutOfMemory,
        else => error.Io,
    };
}

fn linuxCheck(rc: usize, ctx: Ctx) Error!usize {
    const err = linux.errno(rc);
    if (err != .SUCCESS) return linuxMap(err, ctx);
    return rc;
}

const darwin = struct {
    const XATTR_NOFOLLOW: c_int = 0x0001;
    const XATTR_CREATE: c_int = 0x0002;
    const XATTR_REPLACE: c_int = 0x0004;
    const F_GETPATH: c_int = 50;

    extern "c" fn getxattr(path: [*:0]const u8, name: [*:0]const u8, value: ?[*]u8, size: usize, position: u32, options: c_int) isize;
    extern "c" fn setxattr(path: [*:0]const u8, name: [*:0]const u8, value: [*]const u8, size: usize, position: u32, options: c_int) c_int;
    extern "c" fn removexattr(path: [*:0]const u8, name: [*:0]const u8, options: c_int) c_int;
    extern "c" fn listxattr(path: [*:0]const u8, buf: [*]u8, size: usize, options: c_int) isize;
    extern "c" fn fgetxattr(fd: posix.fd_t, name: [*:0]const u8, value: ?[*]u8, size: usize, position: u32, options: c_int) isize;
    extern "c" fn fsetxattr(fd: posix.fd_t, name: [*:0]const u8, value: [*]const u8, size: usize, position: u32, options: c_int) c_int;
    extern "c" fn fremovexattr(fd: posix.fd_t, name: [*:0]const u8, options: c_int) c_int;
    extern "c" fn flistxattr(fd: posix.fd_t, buf: [*]u8, size: usize, options: c_int) isize;

    fn errnoNow() c.E {
        return @enumFromInt(std.c._errno().*);
    }
};

fn darwinError(err: c.E, ctx: Ctx) Error {
    setOsError(@intCast(@intFromEnum(err)));
    return switch (err) {
        .NOATTR, .NODATA => error.Missing,
        .OPNOTSUPP => error.Unsupported,
        .ROFS => error.ReadOnly,
        .ACCES, .PERM => error.Permission,
        .@"2BIG", .NOSPC, .DQUOT, .FBIG => error.TooLarge,
        .RANGE => if (ctx == .read) error.BufferTooSmall else error.TooLarge,
        .NOENT, .NOTDIR, .LOOP => error.NotFound,
        .EXIST => error.PathAlreadyExists,
        .NAMETOOLONG, .INVAL => error.InvalidName,
        .NOMEM => error.OutOfMemory,
        else => error.Io,
    };
}

pub fn nativeName(name: []const u8, opts: Options, buf: []u8) Error![:0]u8 {
    const os: names.Os = switch (builtin.os.tag) {
        .linux => .linux,
        .macos => .macos,
        else => @compileError("rootfs xattr supports Linux and macOS only"),
    };
    return names.toNative(os, name, .{ .raw = opts.raw_names }, buf) catch error.InvalidName;
}

pub const NameList = struct {
    bytes: []u8,
    count: usize,

    pub fn deinit(self: *NameList, allocator: std.mem.Allocator) void {
        allocator.free(self.bytes);
        self.* = undefined;
    }

    pub fn iterator(self: *const NameList) Iterator {
        return .{ .bytes = self.bytes, .pos = 0 };
    }

    pub const Iterator = struct {
        bytes: []const u8,
        pos: usize,
        pub fn next(self: *Iterator) ?[]const u8 {
            if (self.pos >= self.bytes.len) return null;
            const end = std.mem.indexOfScalarPos(u8, self.bytes, self.pos, 0) orelse self.bytes.len;
            const found = self.bytes[self.pos..end];
            self.pos = end + 1;
            return found;
        }
    };
};

fn bytesLess(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

/// The kernel returns names in arbitrary order; sorting makes listings stable.
pub fn packLogical(allocator: std.mem.Allocator, raw: []const u8, opts: Options) Error!NameList {
    const os: names.Os = if (builtin.os.tag == .linux) .linux else .macos;
    var items: std.ArrayListUnmanaged([]const u8) = .empty;
    defer items.deinit(allocator);
    var it = std.mem.splitScalar(u8, raw, 0);
    while (it.next()) |native| {
        if (native.len == 0) continue;
        const logical = names.fromNative(os, native, .{ .raw = opts.raw_names }) orelse continue;
        items.append(allocator, @constCast(logical)) catch return error.OutOfMemory;
    }
    std.mem.sort([]const u8, items.items, {}, bytesLess);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(allocator);
    for (items.items) |logical| {
        out.appendSlice(allocator, logical) catch return error.OutOfMemory;
        out.append(allocator, 0) catch return error.OutOfMemory;
    }
    const bytes = out.toOwnedSlice(allocator) catch return error.OutOfMemory;
    return .{ .bytes = bytes, .count = items.items.len };
}

/// Size-query-then-read with a defined outcome under concurrent mutation: a
/// value that keeps growing ends as `error.Changed`; one that shrinks is
/// returned at its actual length. Generic so the race is testable with a fake.
pub fn getWith(comptime A: type, adapter: A, allocator: std.mem.Allocator, name: [:0]const u8, max_value_len: usize) Error![]u8 {
    var small: [optimistic_read_len]u8 = undefined;
    if (adapter.read(name, &small)) |got| {
        if (got > max_value_len) return error.TooLarge;
        const out = allocator.alloc(u8, got) catch return error.OutOfMemory;
        @memcpy(out, small[0..got]);
        return out;
    } else |err| switch (err) {
        error.BufferTooSmall => {},
        else => return err,
    }
    var attempt: usize = 0;
    while (attempt < max_get_attempts) : (attempt += 1) {
        const expected = try adapter.size(name);
        if (expected > max_value_len) return error.TooLarge;
        if (expected == 0) return allocator.alloc(u8, 0) catch return error.OutOfMemory;
        const buf = allocator.alloc(u8, expected) catch return error.OutOfMemory;
        const got = adapter.read(name, buf) catch |err| {
            allocator.free(buf);
            if (err == error.BufferTooSmall) continue;
            return err;
        };
        if (got == expected) return buf;
        if (allocator.resize(buf, got)) return buf[0..got];
        defer allocator.free(buf);
        const out = allocator.alloc(u8, got) catch return error.OutOfMemory;
        @memcpy(out, buf[0..got]);
        return out;
    }
    return error.Changed;
}

pub fn get(allocator: std.mem.Allocator, target: Target, name: []const u8, opts: Options) Error![]u8 {
    var nbuf: [names.native_buf_len]u8 = undefined;
    const native = try nativeName(name, opts, &nbuf);
    return getWith(Target, target, allocator, native, opts.max_value_len);
}

pub fn size(target: Target, name: []const u8, opts: Options) Error!usize {
    var nbuf: [names.native_buf_len]u8 = undefined;
    return target.size(try nativeName(name, opts, &nbuf));
}

pub fn getInto(target: Target, name: []const u8, buf: []u8, opts: Options) Error!usize {
    var nbuf: [names.native_buf_len]u8 = undefined;
    return target.read(try nativeName(name, opts, &nbuf), buf);
}

pub fn set(target: Target, name: []const u8, value: []const u8, mode: Mode, opts: Options) Error!void {
    if (value.len > opts.max_value_len) return error.TooLarge;
    var nbuf: [names.native_buf_len]u8 = undefined;
    return target.write(try nativeName(name, opts, &nbuf), value, mode);
}

/// XSH accepts the mode as a string. Unknown spellings are refused before any
/// syscall, so a caller cannot accidentally fall back to an upsert.
pub fn setWithModeName(target: Target, name: []const u8, value: []const u8, mode_name: []const u8, opts: Options) Error!void {
    const mode: Mode = if (std.mem.eql(u8, mode_name, "upsert"))
        .upsert
    else if (std.mem.eql(u8, mode_name, "create"))
        .create
    else if (std.mem.eql(u8, mode_name, "replace"))
        .replace
    else
        return error.InvalidMode;
    return set(target, name, value, mode, opts);
}

pub fn remove(target: Target, name: []const u8, opts: Options) Error!void {
    var nbuf: [names.native_buf_len]u8 = undefined;
    return target.remove(try nativeName(name, opts, &nbuf));
}

pub fn list(allocator: std.mem.Allocator, target: Target, opts: Options) Error!NameList {
    const raw = try target.listRaw(allocator);
    defer allocator.free(raw);
    return packLogical(allocator, raw, opts);
}

pub fn freeXattrs(allocator: std.mem.Allocator, values: []metadata.Xattr) void {
    for (values) |item| {
        allocator.free(item.name);
        allocator.free(item.value);
    }
    allocator.free(values);
}

/// Capture all addressable attributes. Each name and value is a separate
/// allocation; `freeXattrs` releases the whole result.
pub fn capture(allocator: std.mem.Allocator, target: Target, opts: Options) Error![]metadata.Xattr {
    var listed = try list(allocator, target, opts);
    defer listed.deinit(allocator);
    var result: std.ArrayListUnmanaged(metadata.Xattr) = .empty;
    errdefer {
        for (result.items) |item| {
            allocator.free(item.name);
            allocator.free(item.value);
        }
        result.deinit(allocator);
    }
    var it = listed.iterator();
    while (it.next()) |name| {
        const value = try get(allocator, target, name, opts);
        errdefer allocator.free(value);
        const saved_name = allocator.dupe(u8, name) catch return error.OutOfMemory;
        errdefer allocator.free(saved_name);
        result.append(allocator, .{
            .class = if (opts.raw_names) .raw else .logical,
            .name = saved_name,
            .value = value,
        }) catch return error.OutOfMemory;
    }
    return result.toOwnedSlice(allocator) catch error.OutOfMemory;
}

pub const RestoreOptions = struct {
    /// Drop these names from the destination. XSH omits `security.capability`
    /// on a copy whose destination owner differs from the source.
    skip: []const []const u8 = &.{},
};

/// Make the target's attributes equal `desired`: stale attributes are removed
/// before the desired ones are set. Allocations are owned by the caller.
pub fn restore(allocator: std.mem.Allocator, target: Target, desired: []const metadata.Xattr, opts: Options, restore_opts: RestoreOptions) Error!void {
    const stale = try capture(allocator, target, opts);
    defer freeXattrs(allocator, stale);
    for (stale) |item| {
        var keep = false;
        for (desired) |wanted| {
            if (std.mem.eql(u8, item.name, wanted.name)) {
                keep = true;
                break;
            }
        }
        var name_buf: [names.native_buf_len]u8 = undefined;
        const native = try nativeName(item.name, opts, &name_buf);
        if (!keep) target.remove(native) catch |err| switch (err) {
            error.Missing => {},
            else => return err,
        };
    }
    for (desired) |item| {
        var skipped = false;
        for (restore_opts.skip) |name| {
            if (std.mem.eql(u8, name, item.name)) skipped = true;
        }
        if (!skipped) {
            var name_buf: [names.native_buf_len]u8 = undefined;
            const native = try nativeName(item.name, opts, &name_buf);
            try target.write(native, item.value, .upsert);
        }
    }
}

test {
    _ = metadata;
    _ = @import("xattr_test.zig");
}
