const std = @import("std");
const Policy = @import("policy.zig");

test "transport policy advertises only the XSH algorithm subset" {
    try std.testing.expect(!std.mem.containsAtLeast(u8, Policy.kex_algorithms, 1, "mlkem1024"));
    try std.testing.expect(!std.mem.containsAtLeast(u8, Policy.kex_algorithms, 1, "nistp"));
    try std.testing.expectEqualStrings("ssh-ed25519", Policy.host_key_algorithms);
    try std.testing.expectEqualStrings("none", Policy.compression_algorithms);
    try std.testing.expect(Policy.strict_kex_required);
}
