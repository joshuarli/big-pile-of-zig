//! The JSON Schema of a checked type: it accepts what `json.decode(text)?.require(T)` accepts.
const std = @import("std");
const types = @import("types.zig");
const Type = types.Type;
const Allocator = std.mem.Allocator;
const Value = std.json.Value;

/// A type inside the described one that no decoded JSON value satisfies.
pub const Refusal = struct {
    ty: Type,
    /// Where it stands, such as `.files[].at[*]`; empty for the described type itself.
    path: []const u8,
};

const Renderer = struct {
    arena: Allocator,
    view: types.View,
    path: std.ArrayList(u8) = .empty,
    refused: Type = .poison,

    const Error = error{ OutOfMemory, NoJsonForm };

    fn typed(self: *Renderer, name: []const u8) Error!std.json.ObjectMap {
        var keywords: std.json.ObjectMap = .empty;
        try keywords.put(self.arena, "type", .{ .string = name });
        return keywords;
    }

    fn step(self: *Renderer, ty: Type, comptime format: []const u8, args: anytype) Error!Value {
        const mark = self.path.items.len;
        try self.path.print(self.arena, format, args);
        const keywords = try self.describe(ty);
        self.path.shrinkRetainingCapacity(mark);
        return .{ .object = keywords };
    }

    fn describe(self: *Renderer, ty: Type) Error!std.json.ObjectMap {
        switch (ty) {
            .any => return .empty,
            .null => return self.typed("null"),
            .bool => return self.typed("boolean"),
            .int => return self.typed("integer"),
            .float => return self.typed("number"),
            .str => return self.typed("string"),
            .erased_record => return self.typed("object"),
            .uint => {
                var keywords = try self.typed("integer");
                try keywords.put(self.arena, "minimum", .{ .integer = 0 });
                return keywords;
            },
            else => {},
        }
        switch (self.view.desc(ty)) {
            .bounded => |range| {
                var keywords = try self.describe(range.base);
                try keywords.put(self.arena, "minimum", .{ .integer = range.low });
                try keywords.put(self.arena, "maximum", .{ .integer = range.high });
                return keywords;
            },
            .nominal_record => |nominal| return self.describe(nominal.base),
            .list, .nonempty, .set => |item| {
                var keywords = try self.typed("array");
                try keywords.put(self.arena, "items", try self.step(item, "[]", .{}));
                switch (self.view.desc(ty)) {
                    .nonempty => try keywords.put(self.arena, "minItems", .{ .integer = 1 }),
                    .set => try keywords.put(self.arena, "uniqueItems", .{ .bool = true }),
                    else => {},
                }
                return keywords;
            },
            .map => |map| if (map.key == .str) {
                var keywords = try self.typed("object");
                try keywords.put(self.arena, "additionalProperties", try self.step(map.value, "[*]", .{}));
                return keywords;
            },
            .record => |fields| {
                var keywords = try self.typed("object");
                var properties: std.json.ObjectMap = .empty;
                var required: std.json.Array = .init(self.arena);
                for (fields) |field| {
                    try properties.put(self.arena, field.name, try self.step(field.ty, ".{s}", .{field.name}));
                    if (field.ty != .null and self.view.desc(field.ty) != .optional) try required.append(.{ .string = field.name });
                }
                try keywords.put(self.arena, "properties", .{ .object = properties });
                if (required.items.len != 0) try keywords.put(self.arena, "required", .{ .array = required });
                return keywords;
            },
            .enumeration => |enumeration| if (enumeration.wire_values) |texts| {
                const names = try self.arena.alloc(usize, texts.len);
                for (names, 0..) |*name, index| name.* = index;
                std.mem.sort(usize, names, enumeration.variants, struct {
                    fn before(variants: []const []const u8, a: usize, b: usize) bool {
                        return std.mem.lessThan(u8, variants[a], variants[b]);
                    }
                }.before);
                var allowed: std.json.Array = .init(self.arena);
                for (names) |index| try allowed.append(.{ .string = texts[index] });
                var keywords = try self.typed("string");
                try keywords.put(self.arena, "enum", .{ .array = allowed });
                return keywords;
            },
            .@"union" => |members| {
                var choices: std.json.Array = .init(self.arena);
                for (members) |member| try choices.append(.{ .object = try self.describe(member) });
                var keywords: std.json.ObjectMap = .empty;
                try keywords.put(self.arena, "anyOf", .{ .array = choices });
                return keywords;
            },
            .optional => |item| {
                var keywords = try self.describe(item);
                try self.allowNull(&keywords);
                return keywords;
            },
            else => {},
        }
        self.refused = ty;
        return error.NoJsonForm;
    }

    fn allowNull(self: *Renderer, keywords: *std.json.ObjectMap) Error!void {
        if (keywords.getPtr("type")) |ty| {
            if (ty.* == .array or std.mem.eql(u8, ty.string, "null")) return;
            var either: std.json.Array = .init(self.arena);
            try either.appendSlice(&.{ ty.*, .{ .string = "null" } });
            ty.* = .{ .array = either };
            if (keywords.getPtr("enum")) |allowed| try allowed.array.append(.null);
        } else if (keywords.getPtr("anyOf")) |choices| {
            try choices.array.append(.{ .object = try self.typed("null") });
        }
    }
};

/// The schema as JSON text whose objects list their keys in order.
pub fn render(arena: Allocator, view: types.View, ty: Type) error{OutOfMemory}!union(enum) { text: []const u8, refusal: Refusal } {
    var renderer: Renderer = .{ .arena = arena, .view = view };
    const document = renderer.describe(ty) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NoJsonForm => return .{ .refusal = .{ .ty = renderer.refused, .path = renderer.path.items } },
    };
    var value: Value = .{ .object = document };
    sortKeys(&value);
    return .{ .text = try std.json.Stringify.valueAlloc(arena, value, .{}) };
}

fn sortKeys(value: *Value) void {
    switch (value.*) {
        .array => |array| for (array.items) |*item| sortKeys(item),
        .object => |*object| {
            object.sort(struct {
                keys: []const []const u8,
                pub fn lessThan(self: @This(), a: usize, b: usize) bool {
                    return std.mem.lessThan(u8, self.keys[a], self.keys[b]);
                }
            }{ .keys = object.keys() });
            for (object.values()) |*item| sortKeys(item);
        },
        else => {},
    }
}
