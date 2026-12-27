//! Metadata value types and canonical form, ported from the relevant part of
//! `pmarreck/difz@7f621a7` (`src/metadata.zig`). Transport families unrelated
//! to rooted transfer (Finder info, hardlinks, Windows ACLs) are not imported.
//! All slices in `Metadata` are owned by the caller; `canonicalize` copies them
//! so the result is independent of its input.
const std = @import("std");

pub const XattrClass = enum(u8) { logical = 1, raw = 2 };

pub const Xattr = struct {
    class: XattrClass = .raw,
    name: []const u8,
    value: []const u8,
};

pub const AceTag = enum(u8) {
    owner = 1,
    group = 2,
    everyone = 3,
    named_user = 4,
    named_group = 5,
    mask = 6,
};

pub const Ace = struct {
    tag: AceTag,
    read: bool = false,
    write: bool = false,
    execute: bool = false,
    name: []const u8 = "",
};

pub const AclOrigin = enum(u8) { linux = 1, macos = 2 };

pub const NativeAcl = struct {
    origin: AclOrigin,
    bytes: []const u8,
};

pub const Time = struct {
    sec: i64 = 0,
    nsec: u32 = 0,
};

pub const Times = struct {
    mtime: ?Time = null,
    atime: ?Time = null,
};

pub const Hole = struct { offset: u64, length: u64 };

pub const Metadata = struct {
    xattrs: []const Xattr = &.{},
    aces: []const Ace = &.{},
    native_acl: ?NativeAcl = null,
    times: Times = .{},
    holes: []const Hole = &.{},
    /// Full st_mode, including setuid/setgid and file type bits.
    mode: std.posix.mode_t = 0,
    uid: u32 = 0,
    gid: u32 = 0,

    pub fn isEmpty(self: Metadata) bool {
        return self.xattrs.len == 0 and self.aces.len == 0 and self.native_acl == null and
            self.times.mtime == null and self.times.atime == null and self.holes.len == 0 and
            self.mode == 0;
    }
};

pub const Omit = struct {
    xattr: bool = false,
    acl: bool = false,
    timestamps: bool = false,
    sparse: bool = false,
};

pub const MetaError = error{
    DuplicateXattr,
    DuplicateAce,
    EmptyName,
    InvalidLogicalName,
    ReservedTransportName,
    InvalidRawName,
    ZeroLengthHole,
    HoleOverflow,
    InvalidNsec,
    InvalidAceName,
    EmptyNativeAcl,
};

/// Names reserved for the transport format, never valid user attributes.
pub const transport_names = [_][]const u8{
    "difz.btime",
    "difz.mtime",
    "difz.finder-info",
    "difz.bsd-flags",
    "difz.native-acl",
    "difz.portable-acl",
    "difz.sparse-holes",
    "difz.hardlink-to",
    "difz.raw-xattrs",
    "difz.symlinks",
};

fn isTransportName(name: []const u8) bool {
    for (transport_names) |reserved| {
        if (std.mem.eql(u8, name, reserved)) return true;
    }
    return false;
}

fn validateLogical(name: []const u8) MetaError!void {
    if (name.len == 0) return error.EmptyName;
    if (name.len > 127) return error.InvalidLogicalName;
    for (name) |c| {
        if (c < 0x20 or c == 0x7f or std.mem.indexOfScalar(u8, "/\\:*?\"<>|", c) != null)
            return error.InvalidLogicalName;
    }
    if (!std.unicode.utf8ValidateSlice(name)) return error.InvalidLogicalName;
}

fn validateRaw(name: []const u8) MetaError!void {
    if (name.len == 0 or name.len > 255 or std.mem.indexOfScalar(u8, name, 0) != null)
        return error.InvalidRawName;
}

fn validateAce(ace: Ace) MetaError!void {
    const named = ace.tag == .named_user or ace.tag == .named_group;
    if (named) {
        if (ace.name.len == 0 or !std.unicode.utf8ValidateSlice(ace.name)) return error.InvalidAceName;
        if (std.mem.indexOfScalar(u8, ace.name, '/') != null or std.mem.indexOfScalar(u8, ace.name, 0) != null)
            return error.InvalidAceName;
    } else if (ace.name.len != 0) return error.InvalidAceName;
}

fn validateTime(time: ?Time) MetaError!void {
    if (time) |value| if (value.nsec >= 1_000_000_000) return error.InvalidNsec;
}

pub fn freeAces(allocator: std.mem.Allocator, aces: []Ace) void {
    for (aces) |ace| if (ace.name.len != 0) allocator.free(ace.name);
    allocator.free(aces);
}

pub fn canonicalize(allocator: std.mem.Allocator, meta: Metadata, omit: Omit) !Metadata {
    const xattrs = if (omit.xattr) &[_]Xattr{} else try canonicalXattrs(allocator, meta.xattrs);
    errdefer if (xattrs.len != 0) allocator.free(@constCast(xattrs));
    const aces = if (omit.acl) &[_]Ace{} else try canonicalAces(allocator, meta.aces);
    errdefer if (aces.len != 0) allocator.free(@constCast(aces));
    const holes = if (omit.sparse) &[_]Hole{} else try canonicalHoles(allocator, meta.holes);
    errdefer if (holes.len != 0) allocator.free(@constCast(holes));
    const native_acl = if (omit.acl) null else blk: {
        if (meta.native_acl) |acl| if (acl.bytes.len == 0) return error.EmptyNativeAcl;
        break :blk meta.native_acl;
    };
    const times = if (omit.timestamps) Times{} else meta.times;
    if (!omit.timestamps) {
        try validateTime(times.mtime);
        try validateTime(times.atime);
    }
    return .{ .xattrs = xattrs, .aces = aces, .native_acl = native_acl, .times = times, .holes = holes };
}

fn xattrLess(_: void, left: Xattr, right: Xattr) bool {
    if (left.class != right.class) return @intFromEnum(left.class) < @intFromEnum(right.class);
    return std.mem.order(u8, left.name, right.name) == .lt;
}

fn aceLess(_: void, left: Ace, right: Ace) bool {
    if (left.tag != right.tag) return @intFromEnum(left.tag) < @intFromEnum(right.tag);
    return std.mem.order(u8, left.name, right.name) == .lt;
}

fn canonicalXattrs(allocator: std.mem.Allocator, xattrs: []const Xattr) ![]const Xattr {
    if (xattrs.len == 0) return &.{};
    const copy = try allocator.dupe(Xattr, xattrs);
    errdefer allocator.free(copy);
    for (copy) |item| {
        if (isTransportName(item.name)) return error.ReservedTransportName;
        switch (item.class) {
            .logical => try validateLogical(item.name),
            .raw => try validateRaw(item.name),
        }
    }
    std.mem.sort(Xattr, copy, {}, xattrLess);
    for (copy[1..], 0..) |item, index| {
        const prev = copy[index];
        if (item.class == prev.class and std.mem.eql(u8, item.name, prev.name)) return error.DuplicateXattr;
    }
    return copy;
}

fn canonicalAces(allocator: std.mem.Allocator, aces: []const Ace) ![]const Ace {
    if (aces.len == 0) return &.{};
    const copy = try allocator.dupe(Ace, aces);
    errdefer allocator.free(copy);
    for (copy) |ace| try validateAce(ace);
    std.mem.sort(Ace, copy, {}, aceLess);
    for (copy[1..], 0..) |item, index| {
        const prev = copy[index];
        if (item.tag == prev.tag and std.mem.eql(u8, item.name, prev.name)) return error.DuplicateAce;
    }
    return copy;
}

fn canonicalHoles(allocator: std.mem.Allocator, holes: []const Hole) ![]const Hole {
    if (holes.len == 0) return &.{};
    const copy = try allocator.dupe(Hole, holes);
    errdefer allocator.free(copy);
    for (copy) |hole| {
        if (hole.length == 0) return error.ZeroLengthHole;
        _ = std.math.add(u64, hole.offset, hole.length) catch return error.HoleOverflow;
    }
    std.mem.sort(Hole, copy, {}, struct {
        fn less(_: void, a: Hole, b: Hole) bool {
            return a.offset < b.offset;
        }
    }.less);
    var count: usize = 0;
    for (copy) |hole| {
        const end = hole.offset + hole.length;
        if (count == 0) {
            copy[0] = hole;
            count = 1;
            continue;
        }
        const prev = &copy[count - 1];
        const prev_end = prev.offset + prev.length;
        if (hole.offset <= prev_end) {
            if (end > prev_end) prev.length = end - prev.offset;
        } else {
            copy[count] = hole;
            count += 1;
        }
    }
    return allocator.realloc(copy, count);
}

test "canonicalization sorts and rejects duplicate or invalid metadata" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const aces = [_]Ace{
        .{ .tag = .mask, .read = true },
        .{ .tag = .owner, .read = true, .write = true },
        .{ .tag = .named_user, .name = "123", .read = true },
    };
    const canonical = try canonicalize(alloc, .{ .aces = &aces }, .{});
    try std.testing.expectEqual(AceTag.owner, canonical.aces[0].tag);
    try std.testing.expectEqual(AceTag.named_user, canonical.aces[1].tag);
    try std.testing.expectEqual(AceTag.mask, canonical.aces[2].tag);
    try std.testing.expectError(error.DuplicateAce, canonicalize(alloc, .{ .aces = &.{ aces[0], aces[0] } }, .{}));
    try std.testing.expectError(error.ZeroLengthHole, canonicalize(alloc, .{ .holes = &.{.{ .offset = 0, .length = 0 }} }, .{}));
    try std.testing.expectError(error.InvalidNsec, canonicalize(alloc, .{ .times = .{ .mtime = .{ .nsec = 1_000_000_000 } } }, .{}));
    try std.testing.expect((try canonicalize(alloc, .{ .aces = &aces }, .{ .acl = true })).aces.len == 0);
}
