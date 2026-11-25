const std = @import("std");
const stdx = @import("stdx");

pub fn main() void {
    std.debug.assert(stdx.Uuid.nil.eql(stdx.Uuid.nil));
}
