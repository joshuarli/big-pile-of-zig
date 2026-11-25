const std = @import("std");
const fastmem = @import("fastmem");

pub fn main() !void {
    const source = [_]u8{ 1, 2, 3, 4 };
    var copied: [source.len]u8 = undefined;
    fastmem.copy(u8, &copied, &source);
    fastmem.set(u8, copied[2..], 9);
    if (!std.mem.eql(u8, &copied, &[_]u8{ 1, 2, 9, 9 })) return error.FastmemCopySetMismatch;
}
