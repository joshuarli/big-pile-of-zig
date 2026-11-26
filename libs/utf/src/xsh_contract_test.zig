const std = @import("std");
const validate = @import("validate.zig");
const convert = @import("convert.zig");
const Result = @import("result.zig").Result;

const testing = std.testing;

const Expected = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const struct {
        path: []const u8,
        content_hex: []const u8,
    },
};

test "XSH invalid-byte contract input is rejected by strict UTF-8 validation" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const source = try std.Io.Dir.cwd().readFileAllocOptions(testing.io, "tests/xsh-contract/text/invalid-utf8-policy/expected.zon", allocator, .limited(4 * 1024 * 1024), .@"1", 0);
    const terminated = try allocator.dupeSentinel(u8, source, 0);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    const expected = try std.zon.parse.fromSlice(Expected, .{
        .gpa = allocator,
        .arena = allocator,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
    const stdout = try allocator.alloc(u8, expected.stdout_hex.len / 2);
    _ = try std.fmt.hexToBytes(stdout, expected.stdout_hex);
    try testing.expectEqual(@as(i32, 0), expected.status);
    try testing.expect(std.mem.indexOf(u8, stdout, "utf8=err") != null);
    try testing.expect(std.mem.indexOf(u8, stdout, "as-str=err") != null);

    const raw = try std.Io.Dir.cwd().readFileAllocOptions(testing.io, "tests/xsh-contract/text/invalid-utf8-policy/inputs/invalid.bin", allocator, .limited(4 * 1024 * 1024), .@"1", 0);
    try testing.expectEqualSlices(u8, &.{ 0x41, 0xff, 0x42, 0xc3, 0x28, 0x80, 0x43 }, raw);
    try testing.expect(!validate.utf8(raw));
    try testing.expectEqual(Result.fail(.header_bits, 1), validate.utf8WithErrors(raw));
    try testing.expect(validate.utf8(raw[0..1]));
    try testing.expectEqual(Result.ok(1), validate.utf8WithErrors(raw[0..1]));

    const display_start = std.mem.indexOf(u8, stdout, "display=").? + "display=".len;
    const display_end = std.mem.indexOfScalarPos(u8, stdout, display_start, '\n').?;
    const displayed = stdout[display_start..display_end];

    const units = try allocator.alloc(u32, raw.len);
    const count = convert.utf8ToUtf32Replacing(raw, units);
    var lossy: std.ArrayList(u8) = .empty;
    for (units[0..count]) |unit| {
        var buf: [4]u8 = undefined;
        const len = try std.unicode.utf8Encode(@intCast(unit), &buf);
        try lossy.appendSlice(allocator, buf[0..len]);
    }
    try testing.expectEqualStrings(displayed, lossy.items);
}
