const std = @import("std");
const http = @import("http");

pub fn main() void {
    _ = http.Header;
    std.debug.print("http consumer: no h3 dependency\n", .{});
}
