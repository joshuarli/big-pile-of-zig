const std = @import("std");
const tls = @import("tls");

comptime {
    std.debug.assert(tls.capabilities.approved_only);
}

pub fn main() void {
    std.debug.print("tls approved-only: {}\n", .{tls.capabilities.approved_only});
}
