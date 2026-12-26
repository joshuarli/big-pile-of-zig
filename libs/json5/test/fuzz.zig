//! JSON5 against strict JSON, and the writer against the reader, on Zig's
//! coverage-guided fuzzer. `zig build fuzz` runs each target once over its
//! seeds.

const std = @import("std");
const json5 = @import("json5");
const Smith = std.testing.Smith;
const gpa = std.testing.allocator;

const max_input = 128;
const words = [_][]const u8{
    "[",    "]",        "{",         "}",          ",",    ":",      "\"",     "'",    "\\u0061", "\\x41", "\\\n", "\\",
    "a",    "$b",       "0x1F",      "0",          "12",   "1.5",    ".5",     "5.",   "1e3",     "1e-3",  "-",    "+",
    "true", "Infinity", "NaN",       "null",       "//",   "/*",     "*/",     "\n",   "\r",      " ",     "\t",   "\u{2028}",
    "é",    "\\ud83d",  "\\ude00",   "9007199254740993", "9223372036854775808", "1e400", "false", "\x00", "\x1f", "0.1", "-0", "e",
};

fn source(smith: *Smith, buffer: *[max_input]u8) []const u8 {
    if (smith.value(bool)) return buffer[0..smith.slice(buffer)];
    var length: usize = 0;
    while (!smith.eos()) {
        const word = words[smith.index(words.len)];
        if (length + word.len > buffer.len) break;
        @memcpy(buffer[length..][0..word.len], word);
        length += word.len;
    }
    return buffer[0..length];
}

fn number(value: json5.Value) ?f64 {
    return switch (value) {
        .integer => |integer| @floatFromInt(integer),
        .float => |float| float,
        .number_string => |digits| std.fmt.parseFloat(f64, digits) catch null,
        else => null,
    };
}

/// Equal as JSON values. A number is one type there, so 1 and 1.0 are equal.
fn same(wanted: json5.Value, got: json5.Value) !void {
    if (wanted == .integer and got == .integer) return std.testing.expectEqual(wanted.integer, got.integer);
    if (number(wanted)) |left| {
        const right = number(got) orelse return error.NotANumber;
        if (std.math.isNan(left)) return std.testing.expect(std.math.isNan(right));
        try std.testing.expectEqual(std.math.signbit(left), std.math.signbit(right));
        return std.testing.expectEqual(left, right);
    }
    try std.testing.expectEqual(std.meta.activeTag(wanted), std.meta.activeTag(got));
    switch (wanted) {
        .null, .integer, .float, .number_string => {},
        .bool => |left| try std.testing.expectEqual(left, got.bool),
        .string => |left| try std.testing.expectEqualStrings(left, got.string),
        .array => |left| {
            try std.testing.expectEqual(left.items.len, got.array.items.len);
            for (left.items, got.array.items) |a, b| try same(a, b);
        },
        .object => |left| {
            try std.testing.expectEqual(left.count(), got.object.count());
            for (left.keys(), left.values(), got.object.keys(), got.object.values()) |name, value, other_name, other| {
                try std.testing.expectEqualStrings(name, other_name);
                try same(value, other);
            }
        },
    }
}

fn strictJson(_: void, smith: *Smith) !void {
    var buffer: [max_input]u8 = undefined;
    const text = source(smith, &buffer);
    const strict = std.json.parseFromSlice(json5.Value, gpa, text, .{ .duplicate_field_behavior = .use_last }) catch return;
    defer strict.deinit();
    errdefer std.debug.print("text: {f}\n", .{std.zig.fmtString(text)});
    const parsed = try json5.parseFromSlice(json5.Value, gpa, text, .{});
    defer parsed.deinit();
    try same(strict.value, parsed.value);
}

fn writtenValue(_: void, smith: *Smith) !void {
    var buffer: [max_input]u8 = undefined;
    const text = source(smith, &buffer);
    const parsed = json5.parseFromSlice(json5.Value, gpa, text, .{}) catch return;
    defer parsed.deinit();
    const options: json5.Stringify.Options = .{
        .whitespace = if (smith.value(bool)) .indent_2 else .minified,
        .escape_unicode = smith.value(bool),
    };
    const written = try json5.Stringify.valueAlloc(gpa, parsed.value, options);
    defer gpa.free(written);
    errdefer std.debug.print("{f} was written as {f}\n", .{ std.zig.fmtString(text), std.zig.fmtString(written) });
    const again = try json5.parseFromSlice(json5.Value, gpa, written, .{});
    defer again.deinit();
    try same(parsed.value, again.value);
}

/// A refused text says where it is wrong, inside the text.
fn diagnostics(_: void, smith: *Smith) !void {
    var buffer: [max_input]u8 = undefined;
    const text = source(smith, &buffer);
    var where: json5.Diagnostics = .init;
    const parsed = json5.parseFromSlice(json5.Value, gpa, text, .{ .diagnostics = &where }) catch |err| {
        try std.testing.expectEqual(error.SyntaxError, err);
        try std.testing.expect(where.message().len != 0);
        try std.testing.expect(where.span.start <= where.span.end);
        try std.testing.expect(where.span.start <= text.len);
        return;
    };
    parsed.deinit();
}

test "fuzz strict JSON means the same in JSON5" {
    try std.testing.fuzz({}, strictJson, .{});
}

test "fuzz a written value reads back" {
    try std.testing.fuzz({}, writtenValue, .{});
}

test "fuzz a refused text says where" {
    try std.testing.fuzz({}, diagnostics, .{});
}
