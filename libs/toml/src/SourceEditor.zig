const std = @import("std");
const Diagnostics = @import("Diagnostics.zig");
const Parser = @import("Parser.zig");
const Writer = @import("Writer.zig");
const Array = @import("value.zig").Array;
const Table = @import("value.zig").Table;
const Value = @import("value.zig").Value;

const Editor = @This();
const Allocator = std.mem.Allocator;
pub const Error = Allocator.Error || error{ SyntaxError, CannotRepresent, WriteFailed };
const Path = []const []const u8;

source: []const u8,
arena: Allocator,
layout: Parser.Layout,
indices: std.AutoHashMapUnmanaged(*Table, usize) = .empty,
plans: []Plan,
out: std.Io.Writer.Allocating,

const Plan = struct {
    desired: ?*Table = null,
    additions: std.ArrayList(NewTable) = .empty,
};

const NewTable = struct {
    path: Path,
    table: *Table,
    array: bool,
};

/// Edit a TOML document without changing the spelling of unchanged values
/// or the order and decoration of retained entries. Uses a caller-owned arena.
pub fn encode(arena: Allocator, source: []const u8, desired: Value, diagnostics: *Diagnostics) Error![]const u8 {
    var layout: Parser.Layout = .{};
    var parser: Parser = .init(arena, source, diagnostics);
    parser.layout = &layout;
    parser.preserve_numeric_utc = true;
    const original = try parser.parse();
    if (desired != .table) return error.CannotRepresent;
    if (equivalent(original, desired)) return source;
    var editor: Editor = .{
        .source = source,
        .arena = arena,
        .layout = layout,
        .plans = try arena.alloc(Plan, layout.sections.items.len),
        .out = .init(arena),
    };
    @memset(editor.plans, .{});
    for (layout.sections.items, 0..) |section, index| try editor.indices.put(arena, section.table, index);
    _ = try editor.planTable(original.table, desired.table, &.{}, 0);
    return editor.render(desired);
}

fn equivalent(original: Value, desired: Value) bool {
    if (original == .datetime and desired == .string) {
        var buffer: [40]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        original.datetime.writeCalendar(&writer) catch unreachable;
        return std.mem.eql(u8, writer.buffered(), desired.string);
    }
    if (std.meta.activeTag(original) != std.meta.activeTag(desired)) return false;
    return switch (original) {
        .table => |table| blk: {
            if (table.count() != desired.table.count()) break :blk false;
            var entries = table.iterator();
            while (entries.next()) |entry| {
                const wanted = desired.table.get(entry.key_ptr.*) orelse break :blk false;
                if (!equivalent(entry.value_ptr.*, wanted)) break :blk false;
            }
            break :blk true;
        },
        .array => |array| blk: {
            const wanted = desired.array.items.items;
            if (array.items.items.len != wanted.len) break :blk false;
            for (array.items.items, wanted) |a, b| if (!equivalent(a, b)) break :blk false;
            break :blk true;
        },
        .float => |f| @as(u64, @bitCast(f)) == @as(u64, @bitCast(desired.float)),
        else => Value.eql(original, desired),
    };
}

fn lookup(table: *Table, path: Path) ?Value {
    var value: Value = .{ .table = table };
    for (path) |key| {
        if (value != .table) return null;
        value = value.table.get(key) orelse return null;
    }
    return value;
}

fn headerTable(value: Value) bool {
    return value == .table and !value.table.flags.dotted and !value.table.flags.sealed;
}

fn headerArray(value: Value) bool {
    return value == .array and value.array.kind == .tables;
}

fn planTable(self: *Editor, original: *Table, desired: *Table, path: Path, anchor: usize) Error!usize {
    var last = self.indices.get(original) orelse anchor;
    if (self.indices.get(original)) |index| self.plans[index].desired = desired;
    var wanted = desired.iterator();
    while (wanted.next()) |entry| {
        const key = entry.key_ptr.*;
        const value = entry.value_ptr.*;
        const old = original.get(key) orelse continue;
        if (headerTable(old) and value == .table) {
            const child = try std.mem.concat(self.arena, []const u8, &.{ path, &.{key} });
            last = @max(last, try self.planTable(old.table, value.table, child, last));
        } else if (headerArray(old) and headerArray(value)) {
            const child = try std.mem.concat(self.arena, []const u8, &.{ path, &.{key} });
            for (old.array.items.items[0..@min(old.array.count(), value.array.count())], value.array.items.items[0..@min(old.array.count(), value.array.count())]) |before, after| {
                last = @max(last, try self.planTable(before.table, after.table, child, last));
            }
            for (value.array.items.items[@min(old.array.count(), value.array.count())..]) |after| {
                try self.plans[last].additions.append(self.arena, .{ .path = child, .table = after.table, .array = true });
            }
        }
    }
    var new_entries: Table = .empty;
    wanted = desired.iterator();
    while (wanted.next()) |entry| {
        const key = entry.key_ptr.*;
        const value = entry.value_ptr.*;
        const old = original.get(key);
        const new = old == null or (headerTable(old.?) and value != .table) or (headerArray(old.?) and !headerArray(value));
        if (!new) continue;
        if (self.indices.get(original) == null and value != .table and !headerArray(value)) {
            try new_entries.entries.put(self.arena, key, value);
        } else if (value == .table or headerArray(value)) {
            const child = try std.mem.concat(self.arena, []const u8, &.{ path, &.{key} });
            if (value == .table) {
                try self.plans[last].additions.append(self.arena, .{ .path = child, .table = value.table, .array = false });
            } else for (value.array.items.items) |element| {
                try self.plans[last].additions.append(self.arena, .{ .path = child, .table = element.table, .array = true });
            }
        }
    }
    if (new_entries.count() != 0) {
        const table = try self.arena.create(Table);
        table.* = new_entries;
        try self.plans[last].additions.append(self.arena, .{ .path = path, .table = table, .array = false });
    }
    return last;
}

fn render(self: *Editor, desired: Value) Error![]const u8 {
    var writer: Writer = .initXsh(&self.out.writer);
    const sections = self.layout.sections.items;
    try self.copy(0, sections[0].header orelse .{ .start = 0, .end = if (std.mem.startsWith(u8, self.source, "\xEF\xBB\xBF")) 3 else 0 });
    for (sections, self.plans) |section, plan| {
        if (plan.desired) |target| {
            if (section.header) |header| try self.copy(0, header);
            try self.fields(&writer, section.table, target, false);
        }
        for (plan.additions.items) |addition| {
            writer.wrote = self.out.written().len > (if (std.mem.startsWith(u8, self.source, "\xEF\xBB\xBF")) @as(usize, 3) else 0);
            if (writer.wrote) try self.endLine();
            for (addition.path) |key| writer.beginPath(key) catch |err| return writerError(err);
            writer.writeHeader(addition.array) catch |err| return writerError(err);
            writer.writeBody(addition.table) catch |err| return writerError(err);
            writer.depth = 0;
        }
    }
    if (self.out.written().len != 0 and sections[sections.len - 1].end == self.source.len) try self.endLine();
    try self.out.writer.writeAll(self.source[sections[sections.len - 1].end..]);
    const output = self.out.written();
    var parser: Parser = .init(self.arena, output, null);
    parser.preserve_numeric_utc = true;
    const checked = parser.parse() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.SyntaxError => return error.CannotRepresent,
    };
    if (!equivalent(checked, desired)) return error.CannotRepresent;
    return output;
}

fn endLine(self: *Editor) Error!void {
    const written = self.out.written();
    if (written.len != 0 and written[written.len - 1] != '\n') try self.out.writer.writeByte('\n');
}

fn copy(self: *Editor, start: usize, span: Parser.Range) error{WriteFailed}!void {
    return self.out.writer.writeAll(self.source[span.start + start .. span.end]);
}

fn fields(self: *Editor, writer: *Writer, original: *Table, desired: *Table, inline_table: bool) Error!void {
    var count: usize = 0;
    if (self.layout.fields.get(original)) |entries| for (entries.items) |entry| {
        const wanted = lookup(desired, entry.path) orelse continue;
        if (inline_table and count != 0) try self.out.writer.writeByte(',');
        try self.copy(0, .{ .start = entry.decor.start, .end = entry.value.start });
        try self.renderValue(writer, lookup(original, entry.path).?, wanted, entry.value);
        try self.copy(0, .{ .start = entry.value.end, .end = entry.decor.end });
        count += 1;
    };
    try self.addFields(writer, original, desired, &.{}, inline_table, &count);
}

fn addFields(self: *Editor, writer: *Writer, original: *Table, desired: *Table, path: Path, inline_table: bool, count: *usize) Error!void {
    var entries = desired.iterator();
    while (entries.next()) |entry| {
        const key = entry.key_ptr.*;
        const wanted = entry.value_ptr.*;
        if (original.get(key)) |before| {
            if (before == .table and before.table.flags.dotted and wanted == .table) {
                const child = try std.mem.concat(self.arena, []const u8, &.{ path, &.{key} });
                try self.addFields(writer, before.table, wanted.table, child, inline_table, count);
            }
            if (!((before == .table and before.table.flags.dotted and wanted != .table) or
                (!inline_table and ((headerTable(before) and wanted != .table) or
                    (headerArray(before) and !headerArray(wanted)))))) continue;
        }
        if (!inline_table and path.len == 0 and (wanted == .table or headerArray(wanted))) continue;
        if (inline_table) {
            if (count.* != 0) try self.out.writer.writeAll(", ");
        } else if (!std.mem.eql(u8, self.out.written(), "\xEF\xBB\xBF")) try self.endLine();
        for (path) |segment| {
            writer.writeKey(segment) catch |err| return writerError(err);
            try self.out.writer.writeByte('.');
        }
        writer.writeKey(key) catch |err| return writerError(err);
        try self.out.writer.writeAll(" = ");
        writer.writeValue(wanted) catch |err| return writerError(err);
        if (!inline_table) try self.out.writer.writeByte('\n');
        count.* += 1;
    }
}

fn renderValue(self: *Editor, writer: *Writer, original: Value, desired: Value, span: Parser.Range) Error!void {
    if (equivalent(original, desired)) return self.copy(0, span);
    if (original == .array and desired == .array) return self.arrayValue(writer, original.array, desired.array, span);
    if (original == .table and desired == .table) {
        try self.out.writer.writeByte('{');
        try self.fields(writer, original.table, desired.table, true);
        if (self.layout.fields.get(original.table)) |entries| {
            const last = entries.items[entries.items.len - 1];
            try self.copy(0, .{ .start = last.decor.end, .end = span.end });
        } else try self.out.writer.writeByte('}');
        return;
    }
    writer.writeValue(desired) catch |err| return writerError(err);
}

fn arrayValue(self: *Editor, writer: *Writer, original: *Array, desired: *Array, span: Parser.Range) Error!void {
    const ranges = if (self.layout.elements.get(original)) |elements| elements.items else &.{};
    const count = @min(ranges.len, desired.count());
    var cursor = span.start;
    for (ranges[0..count], original.items.items[0..count], desired.items.items[0..count]) |range, a, b| {
        try self.copy(0, .{ .start = cursor, .end = range.start });
        try self.renderValue(writer, a, b, range);
        cursor = range.end;
    }
    if (count == 0) {
        try self.out.writer.writeByte('[');
        cursor += 1;
    }
    for (desired.items.items[count..], count..) |item, index| {
        if (index != 0) try self.out.writer.writeAll(", ");
        writer.writeValue(item) catch |err| return writerError(err);
    }
    if (ranges.len != 0) cursor = ranges[ranges.len - 1].end;
    try self.copy(0, .{ .start = cursor, .end = span.end });
}

fn writerError(err: Writer.Error) Error {
    return switch (err) {
        error.WriteFailed => error.OutOfMemory,
        error.NotATable, error.NestingTooDeep => error.CannotRepresent,
    };
}
