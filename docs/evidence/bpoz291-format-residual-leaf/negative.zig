const std = @import("std");
const layout = @import("xsht_layout.zig");

test "reject incomplete wire enum expression and module contract type" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const allocator = memory.allocator();
    for ([_][]const u8{ @embedFile("bad_wire_expression.in.xsh"), @embedFile("bad_module_export.in.xsh") }) |input| {
        try std.testing.expectError(error.Unsupported, layout.layOut(allocator, input, .{ .width = 120 }));
    }
}
