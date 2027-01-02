const std = @import("std");
test "seed width preserved" {
    try std.testing.expectEqual(@as(@TypeOf(std.testing.random_seed), 0xfedcba98), std.testing.random_seed);
}
test "second deterministic test" {
    try std.testing.expect(7 + 8 == 15);
}
