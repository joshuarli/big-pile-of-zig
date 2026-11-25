const std = @import("std");
const tls = @import("tls");
const tls_nonblocking = @import("tls_nonblocking");
const tls_std = @import("tls_std");

comptime {
    std.debug.assert(tls.capabilities.approved_only);
    std.debug.assert(@typeName(tls_nonblocking.Client).len != 0);
    std.debug.assert(@typeName(tls_std.Verify).len != 0);
}

pub fn main() void {
    std.debug.print("tls approved-only: {}\n", .{tls.capabilities.approved_only});
}
