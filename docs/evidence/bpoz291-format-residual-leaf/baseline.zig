const std = @import("std");
const layout = @import("xsht_layout.zig");

test "golden_covers_current_surface_syntax" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const allocator = memory.allocator();
    const input = @embedFile("golden_covers_current_surface_syntax.in.xsh");
    const expected = @embedFile("golden_covers_current_surface_syntax.oracle.xsh");
    const actual = try layout.layOut(allocator, input, .{ .width = 120 });
    try std.testing.expectEqualStrings(expected, actual);
    try std.testing.expectEqualStrings(actual, try layout.layOut(allocator, actual, .{ .width = 120 }));
}

test "keeps_accept_policy_expressions" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const allocator = memory.allocator();
    const input = @embedFile("keeps_accept_policy_expressions.in.xsh");
    const expected = @embedFile("keeps_accept_policy_expressions.oracle.xsh");
    const actual = try layout.layOut(allocator, input, .{ .width = 120 });
    try std.testing.expectEqualStrings(expected, actual);
    try std.testing.expectEqualStrings(actual, try layout.layOut(allocator, actual, .{ .width = 120 }));
}

test "keeps_module_contract_types" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const allocator = memory.allocator();
    const input = @embedFile("keeps_module_contract_types.in.xsh");
    const expected = @embedFile("keeps_module_contract_types.oracle.xsh");
    const actual = try layout.layOut(allocator, input, .{ .width = 120 });
    try std.testing.expectEqualStrings(expected, actual);
    try std.testing.expectEqualStrings(actual, try layout.layOut(allocator, actual, .{ .width = 120 }));
}

test "keeps_wire_enum_constant_expressions" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const allocator = memory.allocator();
    const input = @embedFile("keeps_wire_enum_constant_expressions.in.xsh");
    const expected = @embedFile("keeps_wire_enum_constant_expressions.oracle.xsh");
    const actual = try layout.layOut(allocator, input, .{ .width = 120 });
    try std.testing.expectEqualStrings(expected, actual);
    try std.testing.expectEqualStrings(actual, try layout.layOut(allocator, actual, .{ .width = 120 }));
}

test "command_continuation" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const allocator = memory.allocator();
    const input = @embedFile("command_continuation.in.xsh");
    const expected = @embedFile("command_continuation.oracle.xsh");
    const actual = try layout.layOut(allocator, input, .{ .width = 120 });
    try std.testing.expectEqualStrings(expected, actual);
    try std.testing.expectEqualStrings(actual, try layout.layOut(allocator, actual, .{ .width = 120 }));
}

test "accept_with_command_tail" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const allocator = memory.allocator();
    const input = @embedFile("accept_with_command_tail.in.xsh");
    const expected = @embedFile("accept_with_command_tail.oracle.xsh");
    const actual = try layout.layOut(allocator, input, .{ .width = 120 });
    try std.testing.expectEqualStrings(expected, actual);
    try std.testing.expectEqualStrings(actual, try layout.layOut(allocator, actual, .{ .width = 120 }));
}

test "accept_with_literal" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const allocator = memory.allocator();
    const input = @embedFile("accept_with_literal.in.xsh");
    const expected = @embedFile("accept_with_literal.oracle.xsh");
    const actual = try layout.layOut(allocator, input, .{ .width = 120 });
    try std.testing.expectEqualStrings(expected, actual);
    try std.testing.expectEqualStrings(actual, try layout.layOut(allocator, actual, .{ .width = 120 }));
}

test "wire_enum_no_comment" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const allocator = memory.allocator();
    const input = @embedFile("wire_enum_no_comment.in.xsh");
    const expected = @embedFile("wire_enum_no_comment.oracle.xsh");
    const actual = try layout.layOut(allocator, input, .{ .width = 120 });
    try std.testing.expectEqualStrings(expected, actual);
    try std.testing.expectEqualStrings(actual, try layout.layOut(allocator, actual, .{ .width = 120 }));
}

test "module_empty" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const allocator = memory.allocator();
    const input = @embedFile("module_empty.in.xsh");
    const expected = @embedFile("module_empty.oracle.xsh");
    const actual = try layout.layOut(allocator, input, .{ .width = 120 });
    try std.testing.expectEqualStrings(expected, actual);
    try std.testing.expectEqualStrings(actual, try layout.layOut(allocator, actual, .{ .width = 120 }));
}
