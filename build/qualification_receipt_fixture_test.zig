const std = @import("std");

test "successful native execution" {
    try std.testing.expectEqual(@as(u32, 42), 6 * 7);
}
