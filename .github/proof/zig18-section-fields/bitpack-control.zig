const std = @import("std");
const Layout = std.lang.Type.ContainerLayout;
const bit_layout: Layout = @field(Layout, if (@hasField(Layout, "bitpack")) "bitpack" else "packed");
const TagOp = enum(u8) { recv, send, timer, _ };
const Tag = @Struct(bit_layout, u64, &.{ "op", "slot", "gen", "spare" }, &.{ TagOp, u16, u16, u24 }, &.{ .{}, .{}, .{}, .{ .default_value_ptr = &@as(u24, 0) } });
const P = @Struct(bit_layout, u8, &.{ "x", "y" }, &.{ u3, u5 }, &@splat(.{}));
const Packed7 = @Struct(bit_layout, u7, &.{ "a", "b" }, &.{ u3, u4 }, &@splat(.{}));
const Flags = @Struct(bit_layout, u8, &.{ "read", "write", "exec", "reserved" }, &.{ bool, bool, bool, u5 }, &@splat(.{}));
const Pair = @Struct(bit_layout, u32, &.{ "low", "high" }, &.{ u16, u16 }, &@splat(.{}));
test "original tag bit encoding and field default" {
    const tag: Tag = .{ .op = .send, .slot = 0xbeef, .gen = 0x1234 };
    try std.testing.expectEqual(@as(u64, 0x0000001234beef01), @as(u64, @bitCast(tag)));
    try std.testing.expectEqual(@as(u24, 0), tag.spare);
    try std.testing.expectEqual(@as(u16, 0xbeef), @as(Tag, @bitCast(@as(u64, 0x0000001234beef01))).slot);
}
test "flags pair and narrow struct backing and bit order" {
    try std.testing.expectEqual(@as(usize, 7), @bitSizeOf(Packed7));
    try std.testing.expectEqual(bit_layout, @typeInfo(Packed7).@"struct".layout);
    try std.testing.expectEqual(@as(u7, 0x6d), @as(u7, @bitCast(Packed7{ .a = 5, .b = 13 })));
    try std.testing.expectEqual(@as(u8, 0x8d), @as(u8, @bitCast(P{ .x = 5, .y = 17 })));
    try std.testing.expectEqual(@as(u8, 5), @as(u8, @bitCast(Flags{ .read = true, .write = false, .exec = true, .reserved = 0 })));
    try std.testing.expectEqual(@as(u32, 0x03040102), @as(u32, @bitCast(Pair{ .low = 0x0102, .high = 0x0304 })));
}
test "C char pointer conversions preserve exact bytes and terminator" {
    const bytes: [*:0]const u8 = "libc.so.6";
    const signed: [*c]const i8 = @ptrCast(bytes);
    const u: [*c]const u8 = @ptrCast(signed);
    try std.testing.expectEqualSlices(u8, "libc.so.6", std.mem.span(u));
    try std.testing.expectEqual(@as(u8, 0), u[9]);
    const raw: [3:0]u8 = .{ 1, 0x80, 0xff };
    const c: [*c]const i8 = @ptrCast(&raw);
    try std.testing.expectEqualSlices(u8, &raw, std.mem.span(@as([*c]const u8, @ptrCast(c))));
}
test "runner seed stays full original u32 for both global representations" {
    const run_seed: u32 = 0xfedcba98;
    std.testing.random_seed = run_seed;
    const shuffle_seed: ?u32 = run_seed;
    try std.testing.expectEqual(@as(?u32, 0xfedcba98), shuffle_seed);
    try std.testing.expectEqual(@as(@TypeOf(std.testing.random_seed), run_seed), std.testing.random_seed);
}
