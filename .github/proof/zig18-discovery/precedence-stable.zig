const std = @import("std");
fn pagedNew(page_of: []const u32, pointer: u32, shift: u5) u32 {
    const size = @as(u32, 1) << shift;
    return (page_of[pointer >> shift] << shift) | (pointer & (size - 1));
}
fn runNew(run: u64, cp: u21) bool {
    return (((run >> @intCast(cp % 64)) & 1) != 0);
}
test "bounded exact pointer and bit domains" {
    var pages: [257]u32 = undefined;
    for (&pages, 0..) |*p, i| p.* = @intCast((i * 37) % 257);
    for ([_]u5{ 5, 6, 7 }) |shift| {
        const size = @as(u32, 1) << shift;
        for (0..@as(usize, 257 * size)) |i| {
            const pointer: u32 = @intCast(i);
            const expected = pages[pointer / size] * size + pointer % size;
            try std.testing.expectEqual(expected, pagedNew(&pages, pointer, shift));
            try std.testing.expectEqual(pagedOld(&pages, pointer, shift), pagedNew(&pages, pointer, shift));
        }
    }
    for (0..64) |bit| {
        const mask = @as(u64, 1) << @as(u6, @intCast(bit));
        for (0..4096) |i| {
            const cp: u21 = @intCast(i);
            const expected = cp % 64 == bit;
            try std.testing.expectEqual(expected, runNew(mask, cp));
            try std.testing.expectEqual(!expected, runNew(~mask, cp));
            try std.testing.expectEqual(runOld(mask, cp), runNew(mask, cp));
            try std.testing.expectEqual(runOld(~mask, cp), runNew(~mask, cp));
        }
    }
}
fn pagedOld(page_of: []const u32, pointer: u32, shift: u5) u32 {
    const size = @as(u32, 1) << shift;
    return page_of[pointer >> shift] << shift | (pointer & (size - 1));
}
fn runOld(run: u64, cp: u21) bool {
    return run >> @intCast(cp % 64) & 1 != 0;
}
