const std = @import("std");

pub const EnumField = struct {
    name: [:0]const u8,
    value: comptime_int,
};

pub const StructField = struct {
    name: [:0]const u8,
    type: type,
    is_comptime: bool,
    alignment: ?usize,
    default_value_ptr: ?*const anyopaque,
};

/// Zig 0.17 replaced `@typeInfo(E).@"enum".fields` and `std.meta.fields(E)`
/// with parallel `field_names` and `field_values` arrays. Rebuild the old
/// shape once so rule tables and diagnostics stay readable.
pub fn enumFields(comptime E: type) [@typeInfo(E).@"enum".field_names.len]EnumField {
    return blk: {
        const info = @typeInfo(E).@"enum";
        var result: [info.field_names.len]EnumField = undefined;
        for (info.field_names, info.field_values, 0..) |name, value, i| {
            result[i] = .{ .name = name, .value = value };
        }
        break :blk result;
    };
}

/// The struct counterpart: `field_names`, `field_types`, `field_attrs`
/// replace the old array of field records.
pub fn structFields(comptime T: type) [@typeInfo(T).@"struct".field_names.len]StructField {
    return blk: {
        const info = @typeInfo(T).@"struct";
        var result: [info.field_names.len]StructField = undefined;
        for (info.field_names, info.field_types, info.field_attrs, 0..) |name, ty, attrs, i| {
            result[i] = .{
                .name = name,
                .type = ty,
                .is_comptime = attrs.@"comptime",
                .alignment = attrs.@"align",
                .default_value_ptr = attrs.default_value_ptr,
            };
        }
        break :blk result;
    };
}
