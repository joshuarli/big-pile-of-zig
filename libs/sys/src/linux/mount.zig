//! Mount table parsing and the mount(2)/umount(2)/swap calls XSH uses. Option
//! classification mirrors XSH: remount, bind and move are operations with a
//! fixed priority, propagation changes come next, and other options are free
//! form filesystem data.

const std = @import("std");
const builtin = @import("builtin");

pub const ms = struct {
    pub const rdonly: usize = 1;
    pub const nosuid: usize = 2;
    pub const nodev: usize = 4;
    pub const noexec: usize = 8;
    pub const synchronous: usize = 16;
    pub const remount: usize = 32;
    pub const dirsync: usize = 64;
    pub const silent: usize = 128;
    pub const relatime: usize = 512;
    pub const noatime: usize = 1024;
    pub const nodiratime: usize = 2048;
    pub const posixacl: usize = 1 << 16;
    pub const strictatime: usize = 1 << 17;
    pub const mandatory_locking: usize = 1 << 20;
    pub const bind: usize = 32768;
    pub const rec: usize = 16384;
    pub const move: usize = 65536;
    pub const unbindable: usize = 1 << 20 | 1 << 27;
    pub const private: usize = 1 << 21 | 1 << 27;
    pub const shared: usize = 1 << 22 | 1 << 27;
    pub const slave: usize = 1 << 23 | 1 << 27;
};

pub const MountSpec = struct {
    flags: usize = 0,
    propagation: usize = 0,
    remount: bool = false,
    bind: bool = false,
    relocate: bool = false,
    recursive: bool = false,
    data: std.ArrayList([]const u8) = .empty,

    pub fn deinit(self: *MountSpec, alloc: std.mem.Allocator) void {
        self.data.deinit(alloc);
        self.* = undefined;
    }
};

pub fn parseOptions(alloc: std.mem.Allocator, options: []const []const u8) !MountSpec {
    var spec = MountSpec{};
    errdefer spec.deinit(alloc);
    for (options) |option| {
        if (option.len == 0 or std.mem.eql(u8, option, "defaults") or std.mem.eql(u8, option, "rw")) continue;
        if (std.mem.eql(u8, option, "ro")) spec.flags |= ms.rdonly;
        if (std.mem.eql(u8, option, "nosuid")) spec.flags |= ms.nosuid;
        if (std.mem.eql(u8, option, "nodev")) spec.flags |= ms.nodev;
        if (std.mem.eql(u8, option, "noexec")) spec.flags |= ms.noexec;
        if (std.mem.eql(u8, option, "sync")) spec.flags |= ms.synchronous;
        if (std.mem.eql(u8, option, "dirsync")) spec.flags |= ms.dirsync;
        if (std.mem.eql(u8, option, "silent")) spec.flags |= ms.silent;
        if (std.mem.eql(u8, option, "mand")) spec.flags |= ms.mandatory_locking;
        if (std.mem.eql(u8, option, "noatime")) spec.flags |= ms.noatime;
        if (std.mem.eql(u8, option, "nodiratime")) spec.flags |= ms.nodiratime;
        if (std.mem.eql(u8, option, "posixacl")) spec.flags |= ms.posixacl;
        if (std.mem.eql(u8, option, "relatime")) spec.flags |= ms.relatime;
        if (std.mem.eql(u8, option, "strictatime")) spec.flags |= ms.strictatime;
        if (std.mem.eql(u8, option, "remount")) spec.remount = true;
        if (std.mem.eql(u8, option, "bind")) spec.bind = true;
        if (std.mem.eql(u8, option, "move")) spec.relocate = true;
        if (std.mem.eql(u8, option, "rbind")) {
            spec.bind = true;
            spec.recursive = true;
        }
        if (std.mem.eql(u8, option, "rec")) spec.recursive = true;
        if (std.mem.eql(u8, option, "private")) spec.propagation |= ms.private;
        if (std.mem.eql(u8, option, "shared")) spec.propagation |= ms.shared;
        if (std.mem.eql(u8, option, "slave")) spec.propagation |= ms.slave;
        if (std.mem.eql(u8, option, "unbindable")) spec.propagation |= ms.unbindable;
        if (std.mem.eql(u8, option, "ro") or std.mem.eql(u8, option, "rw") or
            std.mem.eql(u8, option, "defaults") or option.len == 0) continue;
        if (isKnown(option)) continue;
        try spec.data.append(alloc, option);
    }
    return spec;
}

fn isKnown(option: []const u8) bool {
    const known = [_][]const u8{
        "ro", "nosuid", "nodev", "noexec", "sync", "dirsync", "remount", "mand",
        "noatime", "nodiratime", "bind", "rbind", "move", "rec", "silent", "posixacl",
        "unbindable", "private", "slave", "shared", "relatime", "strictatime",
    };
    for (known) |entry| if (std.mem.eql(u8, entry, option)) return true;
    return false;
}

pub const MountEntry = struct {
    source: []const u8,
    target: []const u8,
    fstype: []const u8,
    options: []const u8,
};

/// `/proc/mounts` and `/etc/fstab` share a whitespace-separated shape; the
/// first field of fstab is the source and the second the target.
pub fn parseMounts(alloc: std.mem.Allocator, text: []const u8, fstab: bool) ![]MountEntry {
    var entries: std.ArrayList(MountEntry) = .empty;
    errdefer entries.deinit(alloc);
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (trimmed.len == 0 or trimmed[0] == '#') continue;
        var words = std.mem.tokenizeAny(u8, trimmed, " \t");
        const first = words.next() orelse continue;
        const second = words.next() orelse continue;
        const third = words.next() orelse continue;
        const fourth = words.next() orelse continue;
        try entries.append(alloc, .{
            .source = if (fstab) try alloc.dupe(u8, first) else try unescape(alloc, first),
            .target = if (fstab) try alloc.dupe(u8, second) else try unescape(alloc, second),
            .fstype = try alloc.dupe(u8, third),
            .options = try alloc.dupe(u8, fourth),
        });
    }
    return entries.toOwnedSlice(alloc);
}

fn unescape(alloc: std.mem.Allocator, text: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, text, '\\') == null) return alloc.dupe(u8, text);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    var index: usize = 0;
    while (index < text.len) {
        if (text[index] == '\\' and index + 3 < text.len) {
            const value = std.fmt.parseInt(u8, text[index + 1 .. index + 4], 8) catch {
                try out.append(alloc, text[index]);
                index += 1;
                continue;
            };
            try out.append(alloc, value);
            index += 4;
        } else {
            try out.append(alloc, text[index]);
            index += 1;
        }
    }
    return out.toOwnedSlice(alloc);
}

pub const Error = error{ UnsupportedPlatform, InvalidArgument, PermissionDenied, OutOfMemory, SystemCallFailed };

fn z(alloc: std.mem.Allocator, text: []const u8) Error![:0]u8 {
    if (std.mem.indexOfScalar(u8, text, 0) != null) return error.InvalidArgument;
    return alloc.dupeSentinel(u8, text, 0) catch error.OutOfMemory;
}

fn check(rc: usize) Error!void {
    return switch (std.posix.errno(rc)) {
        .SUCCESS => {},
        .ACCES, .PERM => error.PermissionDenied,
        else => error.SystemCallFailed,
    };
}

fn syscall1(number: std.os.linux.SYS, a: usize) Error!void {
    return check(std.os.linux.syscall1(number, a));
}

fn syscall2(number: std.os.linux.SYS, a: usize, b: usize) Error!void {
    return check(std.os.linux.syscall2(number, a, b));
}

fn syscall5(number: std.os.linux.SYS, a: usize, b: usize, c: usize, d: usize, e: usize) Error!void {
    return check(std.os.linux.syscall5(number, a, b, c, d, e));
}

pub fn mount(alloc: std.mem.Allocator, source: []const u8, target: []const u8, fstype: []const u8, options: []const []const u8) Error!void {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    var spec = try parseOptions(alloc, options);
    defer spec.deinit(alloc);
    const source_z = try z(alloc, source);
    defer alloc.free(source_z);
    const target_z = try z(alloc, target);
    defer alloc.free(target_z);
    const type_z = try z(alloc, fstype);
    defer alloc.free(type_z);
    var data: []const u8 = "";
    if (spec.data.items.len != 0) {
        data = std.mem.join(alloc, ",", spec.data.items) catch return error.OutOfMemory;
    }
    defer if (spec.data.items.len != 0) alloc.free(data);
    const data_z = try z(alloc, data);
    defer alloc.free(data_z);
    var flags = spec.flags | spec.propagation;
    if (spec.remount) flags |= ms.remount;
    if (spec.bind) flags |= if (spec.recursive) ms.bind | ms.rec else ms.bind;
    if (spec.relocate) flags |= ms.move;
    try syscall5(std.os.linux.SYS.mount, @intFromPtr(source_z.ptr), @intFromPtr(target_z.ptr), @intFromPtr(type_z.ptr), flags, @intFromPtr(data_z.ptr));
}

pub fn umount(alloc: std.mem.Allocator, target: []const u8, detach: bool) Error!void {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    const target_z = try z(alloc, target);
    defer alloc.free(target_z);
    try syscall2(std.os.linux.SYS.umount2, @intFromPtr(target_z.ptr), if (detach) 2 else 0);
}

pub fn swapon(alloc: std.mem.Allocator, device: []const u8, priority: i64) Error!void {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    if (priority < 0 or priority > std.math.maxInt(i32)) return error.InvalidArgument;
    const device_z = try z(alloc, device);
    defer alloc.free(device_z);
    try syscall2(std.os.linux.SYS.swapon, @intFromPtr(device_z.ptr), @intCast(priority));
}

pub fn swapoff(alloc: std.mem.Allocator, device: []const u8) Error!void {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    const device_z = try z(alloc, device);
    defer alloc.free(device_z);
    try syscall1(std.os.linux.SYS.swapoff, @intFromPtr(device_z.ptr));
}

pub fn chroot(alloc: std.mem.Allocator, path: []const u8) Error!void {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    const path_z = try z(alloc, path);
    defer alloc.free(path_z);
    try syscall1(std.os.linux.SYS.chroot, @intFromPtr(path_z.ptr));
}
