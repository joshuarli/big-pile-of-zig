const std = @import("std");
const shakedown = @import("shakedown");

test "port compiles" {
    try std.testing.expect(@TypeOf(shakedown.FaultIo) == type);
}
