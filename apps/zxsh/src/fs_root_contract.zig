const std = @import("std");
const types = @import("types.zig");

pub const default_read_limit = 1_048_576;
pub const max_read_limit = 16_777_216;

pub const ReadField = enum {
    data,
    errno,
    error_kind,
    state,
    truncated,

    fn presentType(field: ReadField) types.Type {
        return switch (field) {
            .data => .bytes,
            .errno => .int,
            .error_kind, .state => .str,
            .truncated => .bool,
        };
    }

    fn isOptional(field: ReadField) bool {
        return switch (field) {
            .data, .errno, .error_kind => true,
            .state, .truncated => false,
        };
    }
};

pub const ReadlinkField = enum {
    errno,
    error_kind,
    state,
    target,

    fn presentType(field: ReadlinkField) types.Type {
        return switch (field) {
            .errno => .int,
            .error_kind, .state => .str,
            .target => .path,
        };
    }

    fn isOptional(field: ReadlinkField) bool {
        return field != .state;
    }
};

pub const MetadataField = enum {
    accessed,
    blocks_512,
    executable,
    ext,
    gid,
    group_executable,
    kind,
    mode,
    modified,
    name,
    other_executable,
    owner_executable,
    path,
    setgid,
    setuid,
    size,
    sticky,
    uid,
    world_writable,

    fn presentType(field: MetadataField) types.Type {
        return switch (field) {
            .accessed, .blocks_512, .gid, .mode, .modified, .size, .uid => .int,
            .ext, .kind, .name => .str,
            .path => .path,
            else => .bool,
        };
    }

    fn isOptional(_: MetadataField) bool {
        return false;
    }
};

pub const StatField = enum {
    atime_ns,
    birth_ns,
    blksize,
    blocks_512,
    ctime_ns,
    dev,
    gid,
    ino,
    kind,
    mode,
    mtime_ns,
    nlink,
    rdev,
    size,
    uid,

    fn presentType(field: StatField) types.Type {
        return if (field == .kind) .str else .int;
    }

    fn isOptional(field: StatField) bool {
        return field == .birth_ns;
    }
};

pub fn record(comptime Field: type, table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    var fields: [std.meta.tags(Field).len]types.Field = undefined;
    for (std.meta.tags(Field), &fields) |field, *entry| {
        const present = field.presentType();
        entry.* = .{ .name = @tagName(field), .ty = if (field.isOptional()) try table.optional(arena, present) else present };
    }
    return (try table.record(arena, &fields)).?;
}

pub fn matchesRecord(comptime Field: type, view: types.RuntimeView, ty: types.Type) bool {
    const result = view.desc(ty);
    if (result != .record or result.record.len != std.meta.tags(Field).len) return false;
    for (std.meta.tags(Field), result.record) |field, entry| {
        if (!std.mem.eql(u8, entry.name, @tagName(field)) or view.present(entry.ty) != field.presentType() or view.isOptional(entry.ty) != field.isOptional()) return false;
    }
    return true;
}
