//! TOML text for a value tree.

const std = @import("std");
const testing = std.testing;
const Io = std.Io;
const math = std.math;
const mem = std.mem;
const ArenaAllocator = std.heap.ArenaAllocator;

const Array = @import("value.zig").Array;
const Table = @import("value.zig").Table;
const Value = @import("value.zig").Value;

const Writer = @This();

pub const Error = Io.Writer.Error || error{ NotATable, NestingTooDeep };

/// The deepest table path the writer emits. The parser's key limit keeps a
/// parsed tree under this, so only a hand-built tree can hit it.
const max_path = 128;

writer: *Io.Writer,
style: enum { generic, xsh },
path: [max_path][]const u8,
depth: u32,
/// Whether anything was written, so a header knows to put a blank line first.
wrote: bool,

pub fn init(writer: *Io.Writer) Writer {
    return .{ .writer = writer, .style = .generic, .path = undefined, .depth = 0, .wrote = false };
}

pub fn initXsh(writer: *Io.Writer) Writer {
    var result = init(writer);
    result.style = .xsh;
    return result;
}

/// Write `value` as a TOML document. It must be a table.
pub fn write(self: *Writer, value: Value) Error!void {
    if (value != .table) return error.NotATable;
    try self.writeBody(value.table);
}

pub fn writeBody(self: *Writer, table: *Table) Error!void {
    // Values come before sub-tables: a header would move anything after it out
    // of this table.
    var it = table.entries.iterator();
    while (it.next()) |entry| {
        if (!isValue(entry.value_ptr.*)) continue;
        try self.writeKey(entry.key_ptr.*);
        try self.writer.writeAll(" = ");
        try self.writeValue(entry.value_ptr.*);
        try self.writer.writeAll("\n");
        self.wrote = true;
    }

    it = table.entries.iterator();
    while (it.next()) |entry| {
        switch (entry.value_ptr.*) {
            .table => |child| {
                try self.beginPath(entry.key_ptr.*);
                defer self.depth -= 1;
                try self.writeHeader(false);
                try self.writeBody(child);
            },
            .array => |array| {
                if (array.kind != .tables) continue;
                try self.beginPath(entry.key_ptr.*);
                defer self.depth -= 1;
                for (array.items.items) |element| {
                    try self.writeHeader(true);
                    try self.writeBody(element.table);
                }
            },
            else => {},
        }
    }
}

pub fn writeHeader(self: *Writer, is_array: bool) Error!void {
    if (self.wrote) try self.writer.writeAll("\n");
    try self.writer.writeAll(if (is_array) "[[" else "[");
    try self.writePath();
    try self.writer.writeAll(if (is_array) "]]\n" else "]\n");
    self.wrote = true;
}

pub fn beginPath(self: *Writer, key: []const u8) Error!void {
    if (self.depth == max_path) return error.NestingTooDeep;
    self.path[self.depth] = key;
    self.depth += 1;
}

fn writePath(self: *Writer) Error!void {
    for (self.path[0..self.depth], 0..) |segment, i| {
        if (i != 0) try self.writer.writeByte('.');
        try self.writeKey(segment);
    }
}

pub fn writeValue(self: *Writer, value: Value) Error!void {
    try switch (value) {
        .string => |text| self.writeString(text),
        .integer => |number| self.writer.print("{d}", .{number}),
        .float => |number| self.writeFloat(number),
        .boolean => |flag| self.writer.writeAll(if (flag) "true" else "false"),
        .datetime => |datetime| datetime.write(self.writer),
        .array => |array| self.writeArray(array),
        .table => |table| self.writeInlineTable(table),
    };
}

fn writeArray(self: *Writer, array: *Array) Error!void {
    try self.writer.writeByte('[');
    for (array.items.items, 0..) |element, i| {
        if (i != 0) try self.writer.writeAll(", ");
        try self.writeValue(element);
    }
    try self.writer.writeByte(']');
}

fn writeInlineTable(self: *Writer, table: *Table) Error!void {
    try self.writer.writeByte('{');
    var first = true;
    var it = table.entries.iterator();
    while (it.next()) |entry| {
        if (!first) try self.writer.writeAll(", ");
        first = false;
        try self.writeKey(entry.key_ptr.*);
        try self.writer.writeAll(" = ");
        try self.writeValue(entry.value_ptr.*);
    }
    try self.writer.writeByte('}');
}

pub fn writeKey(self: *Writer, key: []const u8) Error!void {
    if (isBareKey(key)) return self.writer.writeAll(key);
    try self.writeBasicString(key);
}

fn writeString(self: *Writer, text: []const u8) Error!void {
    if (self.style == .generic) return self.writeBasicString(text);
    if (mem.indexOfScalar(u8, text, '\n') != null) return self.writeMultilineString(text);
    if (mem.indexOfAny(u8, text, "\"\\") != null and mem.indexOfScalar(u8, text, '\'') == null) {
        var literal = true;
        for (text, 0..) |c, i| {
            if ((c < 0x20 and c != '\t') or c == 0x7f or (c == 0xc2 and i + 1 < text.len and text[i + 1] >= 0x80 and text[i + 1] <= 0x9f)) {
                literal = false;
                break;
            }
        }
        if (literal) {
            try self.writer.writeByte('\'');
            try self.writer.writeAll(text);
            return self.writer.writeByte('\'');
        }
    }
    return self.writeBasicString(text);
}

fn writeMultilineString(self: *Writer, text: []const u8) Error!void {
    try self.writer.writeAll("\"\"\"\n");
    var quotes: u8 = 0;
    for (text) |c| {
        if (c == '"' and quotes == 2) {
            try self.writer.writeAll("\\\"");
            quotes = 0;
            continue;
        }
        switch (c) {
            '\\' => try self.writer.writeAll("\\\\"),
            '\n', '\t' => try self.writer.writeByte(c),
            0x08 => try self.writer.writeAll("\\b"),
            0x0c => try self.writer.writeAll("\\f"),
            '\r' => try self.writer.writeAll("\\r"),
            0x00...0x07, 0x0b, 0x0e...0x1f, 0x7f => try self.writer.print("\\u{X:0>4}", .{c}),
            else => try self.writer.writeByte(c),
        }
        quotes = if (c == '"') quotes + 1 else 0;
    }
    try self.writer.writeAll("\"\"\"");
}

fn writeBasicString(self: *Writer, text: []const u8) Error!void {
    try self.writer.writeByte('"');
    for (text) |c| {
        switch (c) {
            '"' => try self.writer.writeAll("\\\""),
            '\\' => try self.writer.writeAll("\\\\"),
            0x08 => try self.writer.writeAll("\\b"),
            '\t' => try self.writer.writeAll("\\t"),
            '\n' => try self.writer.writeAll("\\n"),
            0x0C => try self.writer.writeAll("\\f"),
            '\r' => try self.writer.writeAll("\\r"),
            0x00...0x07, 0x0B, 0x0E...0x1F, 0x7F => if (self.style == .xsh) try self.writer.print("\\u{X:0>4}", .{c}) else try self.writer.print("\\u{x:0>4}", .{c}),
            else => try self.writer.writeByte(c),
        }
    }
    try self.writer.writeByte('"');
}

fn writeFloat(self: *Writer, number: f64) Error!void {
    if (math.isNan(number)) {
        return self.writer.writeAll(if (math.signbit(number)) "-nan" else "nan");
    }
    if (math.isInf(number)) {
        return self.writer.writeAll(if (number < 0) "-inf" else "inf");
    }
    if (self.style == .generic) {
        var buffer: [512]u8 = undefined;
        const text = mem.print(&buffer, "{d}", .{number}) catch return self.writer.print("{e}", .{number});
        try self.writer.writeAll(text);
        if (mem.findScalar(u8, text, '.') == null) try self.writer.writeAll(".0");
        return;
    }
    var scientific: [64]u8 = undefined;
    const sci = mem.print(&scientific, "{e}", .{number}) catch unreachable;
    const e = mem.indexOfScalar(u8, sci, 'e').?;
    const exponent = std.fmt.parseInt(i16, sci[e + 1 ..], 10) catch unreachable;
    if (exponent < -5 or exponent > 15) {
        return self.writer.print("{s}e{s}{d}", .{ sci[0..e], if (exponent >= 0) "+" else "", exponent });
    }
    var buffer: [64]u8 = undefined;
    const text = mem.print(&buffer, "{d}", .{number}) catch unreachable;
    try self.writer.writeAll(text);
    if (mem.findScalar(u8, text, '.') == null) try self.writer.writeAll(".0");
}

fn isValue(value: Value) bool {
    return switch (value) {
        .table => false,
        .array => |array| array.kind != .tables,
        else => true,
    };
}

fn isBareKey(key: []const u8) bool {
    if (key.len == 0) return false;
    for (key) |c| {
        switch (c) {
            'A'...'Z', 'a'...'z', '0'...'9', '_', '-' => {},
            else => return false,
        }
    }
    return true;
}

test "stringify writes values before sub-tables" {
    var arena: ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const child = try a.create(Table);
    child.* = .empty;
    try child.put(a, "x", .{ .integer = 1 });

    const root = try a.create(Table);
    root.* = .empty;
    try root.put(a, "top", .{ .boolean = true });
    try root.put(a, "child", .{ .table = child });

    var buffer: [256]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    var writer: Writer = .init(&out);
    try writer.write(.{ .table = root });
    try testing.expectEqualStrings("top = true\n\n[child]\nx = 1\n", out.buffered());
}

test "stringify quotes keys that the bare form cannot carry" {
    var arena: ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const root = try a.create(Table);
    root.* = .empty;
    try root.put(a, "", .{ .integer = 1 });
    try root.put(a, "a.b", .{ .integer = 2 });
    try root.put(a, "with space", .{ .integer = 3 });
    try root.put(a, "é", .{ .integer = 4 });

    var buffer: [256]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    var writer: Writer = .init(&out);
    try writer.write(.{ .table = root });
    try testing.expectEqualStrings(
        "\"\" = 1\n\"a.b\" = 2\n\"with space\" = 3\n\"é\" = 4\n",
        out.buffered(),
    );
}

test "stringify refuses a value that is not a table" {
    var buffer: [16]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    var writer: Writer = .init(&out);
    try testing.expectError(error.NotATable, writer.write(.{ .integer = 1 }));
}
