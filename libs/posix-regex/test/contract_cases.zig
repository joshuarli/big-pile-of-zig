const std = @import("std");
const posix = @import("posix-regex");

test "placeholder" {
    _ = posix.Match{ .start = 0, .end = 0 };
    _ = std.testing.allocator;
}
