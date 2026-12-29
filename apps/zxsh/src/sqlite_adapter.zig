const std = @import("std");
const sqlite = @import("sqlite");
const types = @import("types.zig");

pub const family_name = "SqliteError";

/// `SqliteError`'s variants in XSH's declaration order, with their facets.
pub const Variant = enum {
    InvalidArgument,
    Closed,
    Busy,
    Constraint,
    Open,
    InvalidData,
    Canceled,
    Limit,
    Engine,
    Newer,

    fn facets(variant: Variant) []const []const u8 {
        return switch (variant) {
            .InvalidArgument, .InvalidData => &.{"InvalidData"},
            .Open, .Engine => &.{"HostIo"},
            .Canceled => &.{"Canceled"},
            .Limit => &.{"CaptureLimit"},
            .Closed, .Busy, .Constraint, .Newer => &.{},
        };
    }
};

/// Intern `SqliteError`. Every variant carries `message: Str`, `operation: Str`,
/// `code: Int?` and `extended_code: Int?`.
pub fn family(table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    const code = try table.optional(arena, .int);
    const payload = try arena.dupe(types.Field, &.{ .{ .name = "message", .ty = .str }, .{ .name = "operation", .ty = .str }, .{ .name = "code", .ty = code }, .{ .name = "extended_code", .ty = code } });
    const variants = std.enums.values(Variant);
    const owned = try arena.alloc(types.ErrorVariant, variants.len);
    for (owned, variants) |*variant, entry| variant.* = .{ .name = @tagName(entry), .fields = payload, .facets = entry.facets() };
    return table.errorFamily(arena, .{ .module = null, .name = family_name, .variants = owned });
}

pub fn result(table: *types.Table, arena: std.mem.Allocator, item: types.Type) error{OutOfMemory}!types.Type {
    return table.typedResult(arena, item, try family(table, arena));
}

pub fn isFamily(candidate: types.ErrorFamily) bool {
    return candidate.module == null and std.mem.eql(u8, candidate.name, family_name);
}

/// The success type of a `Result[T, SqliteError]`, or null for any other type.
pub fn resultItem(view: anytype, ty: types.Type) ?types.Type {
    const desc = view.desc(ty);
    if (desc != .typed_result) return null;
    const failure = view.desc(desc.typed_result.failure);
    return if (failure == .error_family and isFamily(failure.error_family)) desc.typed_result.item else null;
}

pub const default_busy_timeout_ms = 5000;
pub const busy_timeout_limit = "busy_timeout exceeds SQLite's maximum";

/// `mode` is the `sqlite.OpenMode` ordinal: `ReadOnly`, `ReadWrite`, `Create`.
/// Null when the busy timeout exceeds what `sqlite3_busy_timeout` accepts.
pub fn openOptions(mode: ?i64, busy_timeout_ms: ?u64, diagnostic: *sqlite.Diagnostic) ?sqlite.OpenOptions {
    const millis = busy_timeout_ms orelse default_busy_timeout_ms;
    if (millis > std.math.maxInt(i32)) return null;
    return .{
        .mode = switch (mode orelse 2) {
            0 => .read_only,
            1 => .read_write,
            2 => .read_write_create,
            else => unreachable,
        },
        .busy_timeout_ms = @intCast(millis),
        .double_quoted_strings = true,
        .load_extension_error = .not_authorized,
        .diagnostic = diagnostic,
    };
}

pub fn earlier(a: ?std.Io.Clock.Timestamp, b: ?std.Io.Clock.Timestamp) ?std.Io.Clock.Timestamp {
    const left = a orelse return b;
    const right = b orelse return a;
    return if (right.compare(.lt, left)) right else left;
}

test "open options follow the XSH defaults and busy timeout bound" {
    var diagnostic: sqlite.Diagnostic = .{};
    const defaults = openOptions(null, null, &diagnostic).?;
    try std.testing.expectEqual(sqlite.Mode.read_write_create, defaults.mode);
    try std.testing.expectEqual(@as(u31, 5000), defaults.busy_timeout_ms);
    try std.testing.expect(defaults.double_quoted_strings);
    try std.testing.expectEqual(sqlite.Mode.read_only, openOptions(0, 0, &diagnostic).?.mode);
    try std.testing.expectEqual(@as(u31, std.math.maxInt(i32)), openOptions(1, std.math.maxInt(i32), &diagnostic).?.busy_timeout_ms);
    try std.testing.expect(openOptions(2, @as(u64, std.math.maxInt(i32)) + 1, &diagnostic) == null);
}
