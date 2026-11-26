//! Entry-name and link policy for extraction.
const std = @import("std");

pub const Collision = enum { refuse, replace };
pub const Links = enum { refuse, contained, verbatim };
pub const Special = enum { refuse, create };
pub const Modes = enum { plain, exact };
pub const Ownership = enum { ignore, apply };

pub const Policy = struct {
    collision: Collision = .refuse,
    links: Links = .contained,
    special: Special = .refuse,
    modes: Modes = .plain,
    ownership: Ownership = .ignore,
    strip_components: usize = 0,
    members: []const []const u8 = &.{},
};

pub const Error = error{
    UnsafeEntry,
    Unsupported,
    OutOfMemory,
};

/// Rejects absolute names, `..`, NUL bytes and empty components; returns
/// the owned components of a relative name.
pub fn normalize(alloc: std.mem.Allocator, name: []const u8) Error![][]const u8 {
    if (name.len == 0 or name[0] == '/') return error.UnsafeEntry;
    var components: std.ArrayList([]const u8) = .empty;
    errdefer components.deinit(alloc);
    var parts = std.mem.splitScalar(u8, name, '/');
    while (parts.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
        if (std.mem.eql(u8, part, "..") or std.mem.indexOfScalar(u8, part, 0) != null) {
            return error.UnsafeEntry;
        }
        try components.append(alloc, part);
    }
    const owned = try components.toOwnedSlice(alloc);
    return owned;
}

pub fn selected(policy: Policy, components: []const []const u8) bool {
    if (policy.members.len == 0) return true;
    for (policy.members) |member| {
        if (std.mem.startsWith(u8, member, "/")) continue;
        var parts = std.mem.splitScalar(u8, member, '/');
        var index: usize = 0;
        var matches = true;
        while (parts.next()) |part| {
            if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
            if (index >= components.len or !std.mem.eql(u8, part, components[index])) {
                matches = false;
                break;
            }
            index += 1;
        }
        if (matches) return true;
    }
    return false;
}

/// A link under `contained` must not leave the extraction root.
pub fn contained(link_components: []const []const u8, target: []const u8) Error!void {
    if (target.len != 0 and target[0] == '/') return error.UnsafeEntry;
    if (std.mem.indexOfScalar(u8, target, 0) != null) return error.UnsafeEntry;
    var depth: usize = link_components.len -| 1;
    var parts = std.mem.splitScalar(u8, target, '/');
    while (parts.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
        if (std.mem.eql(u8, part, "..")) {
            if (depth == 0) return error.UnsafeEntry;
            depth -= 1;
        } else {
            depth += 1;
        }
    }
}

pub fn permissionBits(policy: Policy, mode: u32) u32 {
    return switch (policy.modes) {
        .plain => mode & 0o777,
        .exact => mode & 0o7777,
    };
}
