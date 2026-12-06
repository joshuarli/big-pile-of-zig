const std = @import("std");
const sqlite = @import("sqlite");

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
