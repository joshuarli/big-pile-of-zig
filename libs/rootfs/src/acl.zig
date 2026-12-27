//! Native ACL capture and restoration, ported from
//! `pmarreck/difz@7f621a7` (`src/native_acl.zig`) with descriptor-based native
//! calls. Linux reads and writes `system.posix_acl_*` through the checked
//! descriptor; macOS uses `acl_get_fd_np` and `acl_set_fd_np`.
//!
//! Allocation contract: `capture`, `encodeLinux` and `portableLinux` return
//! memory owned by the caller and allocated with the supplied allocator;
//! `restore` borrows its input. No returned slice aliases a caller buffer.
const std = @import("std");
const builtin = @import("builtin");
const metadata = @import("metadata.zig");
const xattr = @import("xattr.zig");

pub const LinuxAcl = struct { access: []const u8, default: []const u8 };

pub fn encodeLinux(allocator: std.mem.Allocator, acl: LinuxAcl) ![]u8 {
    try validateLinux(acl.access);
    try validateLinux(acl.default);
    const bytes = try allocator.alloc(u8, 16 + acl.access.len + acl.default.len);
    @memcpy(bytes[0..8], "DIFZACL\x01");
    std.mem.writeInt(u32, bytes[8..12], @intCast(acl.access.len), .little);
    std.mem.writeInt(u32, bytes[12..16], @intCast(acl.default.len), .little);
    @memcpy(bytes[16..][0..acl.access.len], acl.access);
    @memcpy(bytes[16 + acl.access.len ..], acl.default);
    return bytes;
}

pub fn decodeLinux(bytes: []const u8) !LinuxAcl {
    if (bytes.len < 16 or !std.mem.eql(u8, bytes[0..8], "DIFZACL\x01")) return error.InvalidAcl;
    const access_len = std.mem.readInt(u32, bytes[8..12], .little);
    const default_len = std.mem.readInt(u32, bytes[12..16], .little);
    if (@as(u64, access_len) + default_len != bytes.len - 16) return error.InvalidAcl;
    const acl: LinuxAcl = .{
        .access = bytes[16..][0..access_len],
        .default = bytes[16 + access_len ..],
    };
    try validateLinux(acl.access);
    try validateLinux(acl.default);
    return acl;
}

pub fn validateLinux(bytes: []const u8) !void {
    if (bytes.len == 0) return;
    if (bytes.len < 4 or (bytes.len - 4) % 8 != 0 or std.mem.readInt(u32, bytes[0..4], .little) != 2)
        return error.InvalidAcl;
    var base: u8 = 0;
    var last_tag: u16 = 0;
    var last_id: ?u32 = null;
    var named = false;
    var offset: usize = 4;
    while (offset < bytes.len) : (offset += 8) {
        const entry = bytes[offset..][0..8];
        const tag = std.mem.readInt(u16, entry[0..2], .little);
        const perm = std.mem.readInt(u16, entry[2..4], .little);
        const id = std.mem.readInt(u32, entry[4..8], .little);
        if (perm > 7 or tag < last_tag) return error.InvalidAcl;
        const is_named = tag == 2 or tag == 8;
        if (is_named) {
            if (id == std.math.maxInt(u32) or (tag == last_tag and id <= last_id.?)) return error.InvalidAcl;
            named = true;
        } else {
            if (id != std.math.maxInt(u32) or tag == last_tag) return error.InvalidAcl;
            base |= switch (tag) {
                1 => @as(u8, 1),
                4 => 2,
                16 => 4,
                32 => 8,
                else => return error.InvalidAcl,
            };
        }
        last_tag = tag;
        last_id = id;
    }
    if (base & 11 != 11 or (named and base & 4 == 0)) return error.InvalidAcl;
}

pub fn portableLinux(allocator: std.mem.Allocator, bytes: []const u8) ![]const metadata.Ace {
    try validateLinux(bytes);
    if (bytes.len == 0) return &.{};
    const aces = try allocator.alloc(metadata.Ace, (bytes.len - 4) / 8);
    var filled: usize = 0;
    errdefer {
        for (aces[0..filled]) |ace| if (ace.name.len != 0) allocator.free(ace.name);
        allocator.free(aces);
    }
    for (aces, 0..) |*ace, i| {
        const entry = bytes[4 + 8 * i ..][0..8];
        const tag: metadata.AceTag = switch (std.mem.readInt(u16, entry[0..2], .little)) {
            1 => .owner,
            2 => .named_user,
            4 => .group,
            8 => .named_group,
            16 => .mask,
            32 => .everyone,
            else => return error.InvalidAcl,
        };
        const perm = std.mem.readInt(u16, entry[2..4], .little);
        ace.* = .{
            .tag = tag,
            .read = perm & 4 != 0,
            .write = perm & 2 != 0,
            .execute = perm & 1 != 0,
            .name = if (tag == .named_user or tag == .named_group)
                try std.fmt.allocPrint(allocator, "{d}", .{std.mem.readInt(u32, entry[4..8], .little)})
            else
                "",
        };
        filled += 1;
    }
    return aces;
}

pub fn encodePortableLinux(allocator: std.mem.Allocator, aces: []const metadata.Ace) ![]const u8 {
    if (aces.len == 0) return &.{};
    const Entry = struct { tag: u16, perm: u16, id: u32 };
    const entries = try allocator.alloc(Entry, aces.len);
    defer allocator.free(entries);
    for (aces, entries) |ace, *entry| {
        entry.* = .{
            .tag = switch (ace.tag) {
                .owner => 1,
                .named_user => 2,
                .group => 4,
                .named_group => 8,
                .mask => 16,
                .everyone => 32,
            },
            .perm = (@as(u16, @intFromBool(ace.read)) << 2) | (@as(u16, @intFromBool(ace.write)) << 1) | @intFromBool(ace.execute),
            .id = if (ace.tag == .named_user or ace.tag == .named_group)
                std.fmt.parseInt(u32, ace.name, 10) catch return error.UnrepresentableAcl
            else
                std.math.maxInt(u32),
        };
    }
    std.mem.sort(Entry, entries, {}, struct {
        fn less(_: void, a: Entry, b: Entry) bool {
            return a.tag < b.tag or (a.tag == b.tag and a.id < b.id);
        }
    }.less);
    const bytes = try allocator.alloc(u8, 4 + aces.len * 8);
    errdefer allocator.free(bytes);
    std.mem.writeInt(u32, bytes[0..4], 2, .little);
    for (entries, 0..) |entry, i| {
        const dest = bytes[4 + i * 8 ..][0..8];
        std.mem.writeInt(u16, dest[0..2], entry.tag, .little);
        std.mem.writeInt(u16, dest[2..4], entry.perm, .little);
        std.mem.writeInt(u32, dest[4..8], entry.id, .little);
    }
    try validateLinux(bytes);
    return bytes;
}

const raw_options: xattr.Options = .{ .raw_names = true };

fn readAttribute(allocator: std.mem.Allocator, target: xattr.Target, name: []const u8) ![]const u8 {
    return xattr.get(allocator, target, name, raw_options) catch |err| switch (err) {
        error.Missing, error.Unsupported => &.{},
        else => return err,
    };
}

fn setAttribute(target: xattr.Target, name: []const u8, bytes: []const u8) !void {
    if (bytes.len != 0) return xattr.set(target, name, bytes, .upsert, raw_options);
    xattr.remove(target, name, raw_options) catch |err| switch (err) {
        error.Missing, error.Unsupported => {},
        else => return err,
    };
}

/// Captures the native ACL plus its portable ACE view from the checked fd.
pub fn capture(allocator: std.mem.Allocator, fd: std.posix.fd_t) !metadata.Metadata {
    if (builtin.os.tag == .linux) {
        const target = xattr.Target.fromFd(fd);
        const access = try readAttribute(allocator, target, "system.posix_acl_access");
        defer if (access.len != 0) allocator.free(@constCast(access));
        const default = try readAttribute(allocator, target, "system.posix_acl_default");
        defer if (default.len != 0) allocator.free(@constCast(default));
        if (access.len == 0 and default.len == 0) return .{};
        const aces = try portableLinux(allocator, access);
        errdefer if (aces.len != 0) metadata.freeAces(allocator, @constCast(aces));
        const bytes = try encodeLinux(allocator, .{ .access = access, .default = default });
        return .{ .aces = aces, .native_acl = .{ .origin = .linux, .bytes = bytes } };
    }
    if (builtin.os.tag == .macos) {
        const acl = darwin.acl_get_fd_np(fd, darwin.ACL_TYPE_EXTENDED);
        if (acl == null) {
            const err = std.c._errno().*;
            if (err == darwin.ENOENT or err == darwin.ENOTSUP) return .{};
            return error.AclReadFailed;
        }
        defer _ = darwin.acl_free(acl.?);
        var length: isize = 0;
        const text = darwin.acl_to_text(acl.?, &length) orelse return error.AclReadFailed;
        defer _ = darwin.acl_free(text);
        if (length < 0 or length > 65536) return error.InvalidAcl;
        return .{ .native_acl = .{
            .origin = .macos,
            .bytes = try allocator.dupe(u8, text[0..@intCast(length)]),
        } };
    }
    return error.Unsupported;
}

/// Restores a captured ACL to `fd`. A foreign-origin native ACL is translated
/// on Linux and otherwise reported as unrepresentable.
pub fn restore(allocator: std.mem.Allocator, fd: std.posix.fd_t, desired: metadata.Metadata) !void {
    if (builtin.os.tag == .linux) {
        const target = xattr.Target.fromFd(fd);
        var portable: []const u8 = &.{};
        defer allocator.free(portable);
        const acl: LinuxAcl = if (desired.native_acl != null and desired.native_acl.?.origin == .linux)
            try decodeLinux(desired.native_acl.?.bytes)
        else blk: {
            portable = try encodePortableLinux(allocator, desired.aces);
            break :blk .{ .access = portable, .default = &.{} };
        };
        try setAttribute(target, "system.posix_acl_access", acl.access);
        try setAttribute(target, "system.posix_acl_default", acl.default);
        return;
    }
    if (builtin.os.tag == .macos) {
        const native = desired.native_acl orelse {
            const empty = darwin.acl_init(0) orelse return error.AclRestoreFailed;
            defer _ = darwin.acl_free(empty);
            if (darwin.acl_set_fd_np(fd, empty, darwin.ACL_TYPE_EXTENDED) != 0)
                return error.AclRestoreFailed;
            return;
        };
        if (native.origin != .macos) return error.UnrepresentableAcl;
        try validateDarwinText(native.bytes);
        const text = try allocator.dupeSentinel(u8, native.bytes, 0);
        defer allocator.free(text);
        const acl = darwin.acl_from_text(text) orelse return error.InvalidAcl;
        defer _ = darwin.acl_free(acl);
        if (darwin.acl_set_fd_np(fd, acl, darwin.ACL_TYPE_EXTENDED) != 0)
            return error.AclRestoreFailed;
        return;
    }
    return error.Unsupported;
}

fn validateDarwinText(bytes: []const u8) !void {
    if (bytes.len == 0 or bytes.len > 65536 or std.mem.indexOfScalar(u8, bytes, 0) != null)
        return error.InvalidAcl;
}

const darwin = struct {
    const ACL_TYPE_EXTENDED: c_int = 0x100;
    const ENOENT: c_int = 2;
    const ENOTSUP: c_int = 45;

    extern "c" fn acl_get_fd_np(fd: std.posix.fd_t, kind: c_int) ?*anyopaque;
    extern "c" fn acl_set_fd_np(fd: std.posix.fd_t, acl: *anyopaque, kind: c_int) c_int;
    extern "c" fn acl_to_text(acl: *anyopaque, length: *isize) ?[*]u8;
    extern "c" fn acl_from_text(text: [*:0]const u8) ?*anyopaque;
    extern "c" fn acl_init(count: c_int) ?*anyopaque;
    extern "c" fn acl_free(acl: *anyopaque) c_int;
};

const fixture = [_]u8{
    2, 0, 0, 0,
    1, 0, 7, 0, 255, 255, 255, 255,
    2, 0, 4, 0, 123, 0, 0, 0,
    4, 0, 5, 0, 255, 255, 255, 255,
    16, 0, 5, 0, 255, 255, 255, 255,
    32, 0, 0, 0, 255, 255, 255, 255,
};

test "Linux native ACL bundle preserves access and default bytes" {
    const bytes = try encodeLinux(std.testing.allocator, .{ .access = &fixture, .default = &fixture });
    defer std.testing.allocator.free(bytes);
    const decoded = try decodeLinux(bytes);
    try std.testing.expectEqualSlices(u8, &fixture, decoded.access);
    try std.testing.expectEqualSlices(u8, &fixture, decoded.default);
    const again = try encodeLinux(std.testing.allocator, decoded);
    defer std.testing.allocator.free(again);
    try std.testing.expectEqualSlices(u8, bytes, again);
    for (0..bytes.len) |length|
        try std.testing.expectError(error.InvalidAcl, decodeLinux(bytes[0..length]));
    var malformed = fixture;
    malformed[6] = 8;
    try std.testing.expectError(error.InvalidAcl, encodeLinux(std.testing.allocator, .{ .access = &malformed, .default = &.{} }));
}

test "Linux portable ACL mapping uses numeric principals" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const aces = try portableLinux(arena.allocator(), &fixture);
    const canonical = try metadata.canonicalize(arena.allocator(), .{ .aces = aces }, .{});
    try std.testing.expectEqualDeep(&[_]metadata.Ace{
        .{ .tag = .owner, .read = true, .write = true, .execute = true },
        .{ .tag = .group, .read = true, .execute = true },
        .{ .tag = .everyone },
        .{ .tag = .named_user, .name = "123", .read = true },
        .{ .tag = .mask, .read = true, .execute = true },
    }, canonical.aces);
}
