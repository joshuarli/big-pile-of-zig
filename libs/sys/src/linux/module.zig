//! Kernel module operations: the `init_module`, `finit_module` and
//! `delete_module` syscalls plus the `modinfo` key/value section XSH reads.

const std = @import("std");
const builtin = @import("builtin");

pub const module_extensions = [_][]const u8{ ".ko", ".ko.gz", ".ko.xz", ".ko.bz2" };

pub const Field = struct { key: []const u8, value: []const u8 };

/// Module metadata lines are `key=value`; a line without `=` is skipped as
/// padding rather than treated as a field.
pub fn parseInfo(alloc: std.mem.Allocator, text: []const u8) ![]Field {
    var fields: std.ArrayList(Field) = .empty;
    errdefer fields.deinit(alloc);
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const trimmed = std.mem.trimEnd(u8, line, "\r");
        if (trimmed.len == 0) continue;
        const equals = std.mem.indexOfScalar(u8, trimmed, '=') orelse continue;
        try fields.append(alloc, .{
            .key = try alloc.dupe(u8, trimmed[0..equals]),
            .value = try alloc.dupe(u8, trimmed[equals + 1 ..]),
        });
    }
    return fields.toOwnedSlice(alloc);
}

pub fn lookup(fields: []const Field, key: []const u8) ?[]const u8 {
    for (fields) |field| if (std.mem.eql(u8, field.key, key)) return field.value;
    return null;
}

pub fn isModuleName(name: []const u8) bool {
    if (name.len == 0) return false;
    for (name) |byte| {
        if (byte == '/' or byte == 0 or byte == '\n') return false;
    }
    return true;
}

pub const Error = error{ UnsupportedPlatform, InvalidArgument, OutOfMemory, SystemCallFailed };

fn result(rc: usize) Error!void {
    if (std.posix.errno(rc) != .SUCCESS) return error.SystemCallFailed;
}

pub fn insert(alloc: std.mem.Allocator, image: []const u8, params: []const u8) Error!void {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    if (std.mem.indexOfScalar(u8, params, 0) != null) return error.InvalidArgument;
    const params_z = try alloc.dupeSentinel(u8, params, 0);
    defer alloc.free(params_z);
    const rc = std.os.linux.syscall3(
        std.os.linux.SYS.init_module,
        @intFromPtr(image.ptr),
        image.len,
        @intFromPtr(params_z.ptr),
    );
    return result(rc);
}

pub fn insertFile(alloc: std.mem.Allocator, fd: std.posix.fd_t, params: []const u8, flags: u32) Error!void {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    if (std.mem.indexOfScalar(u8, params, 0) != null) return error.InvalidArgument;
    const params_z = try alloc.dupeSentinel(u8, params, 0);
    defer alloc.free(params_z);
    const rc = std.os.linux.syscall4(
        std.os.linux.SYS.finit_module,
        @as(u32, @bitCast(fd)),
        @intFromPtr(params_z.ptr),
        flags,
        0,
    );
    return result(rc);
}

pub fn remove(alloc: std.mem.Allocator, name: []const u8, flags: u32) Error!void {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    if (!isModuleName(name)) return error.InvalidArgument;
    const name_z = try alloc.dupeSentinel(u8, name, 0);
    defer alloc.free(name_z);
    const rc = std.os.linux.syscall2(std.os.linux.SYS.delete_module, @intFromPtr(name_z.ptr), flags);
    return result(rc);
}
