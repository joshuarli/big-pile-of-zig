//! The `net` module's portable surface: the `NetError` family and root-bundle
//! validation. HTTP transfers bind to the same family.
const std = @import("std");
const trust = @import("trust");
const types = @import("types.zig");

const Variant = struct { name: []const u8, facets: []const []const u8 = &.{} };

/// `NetError`'s variants in XSH's declaration order, with their facets.
const variants = [_]Variant{
    .{ .name = "Hardware" },
    .{ .name = "Dns" },
    .{ .name = "Connect" },
    .{ .name = "ConnectTimeout", .facets = &.{"Timeout"} },
    .{ .name = "Timeout", .facets = &.{"Timeout"} },
    .{ .name = "Tls" },
    .{ .name = "Certificate" },
    .{ .name = "TrustStore" },
    .{ .name = "EmptyReply" },
    .{ .name = "Status" },
    .{ .name = "Redirect" },
    .{ .name = "Unsupported" },
    .{ .name = "Write", .facets = &.{"HostIo"} },
    .{ .name = "Io" },
    .{ .name = "Other" },
};

pub const family_name = "NetError";

/// Intern `NetError`. Every variant carries `message: Str` and `status: Int?`.
pub fn family(table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    const status = try table.optional(arena, .int);
    const payload = try arena.dupe(types.Field, &.{ .{ .name = "message", .ty = .str }, .{ .name = "status", .ty = status } });
    const owned = try arena.alloc(types.ErrorVariant, variants.len);
    for (owned, variants) |*variant, entry| variant.* = .{ .name = entry.name, .fields = payload, .facets = entry.facets };
    return table.errorFamily(arena, .{ .module = null, .name = family_name, .variants = owned });
}

pub fn isFamily(candidate: types.ErrorFamily) bool {
    return candidate.module == null and std.mem.eql(u8, candidate.name, family_name);
}

pub fn variantIndex(comptime name: []const u8) u32 {
    inline for (variants, 0..) |variant, index| {
        if (comptime std.mem.eql(u8, variant.name, name)) return index;
    }
    @compileError("not a NetError variant: " ++ name);
}

pub fn variantNamed(name: []const u8) u32 {
    for (variants, 0..) |variant, index| {
        if (std.mem.eql(u8, variant.name, name)) return @intCast(index);
    }
    return variantIndex("Other");
}

/// The error kind XSH reports for an unusable trust store.
pub const trust_store_kind = "net-ca-certificate";

/// Validate a PEM root bundle as `net.validate_root_bundle` does. Returns
/// null when it is accepted, or XSH's message, which the caller frees with `gpa`.
pub fn rootBundleRejection(gpa: std.mem.Allocator, pem: []const u8) error{OutOfMemory}!?[]u8 {
    const rejection = try trust.bundle.check(gpa, pem) orelse return null;
    var message: std.Io.Writer.Allocating = .init(gpa);
    defer message.deinit();
    rejection.format(&message.writer) catch return error.OutOfMemory;
    const owned = try message.toOwnedSlice();
    return owned;
}
