//! The INI writer against the reader, on Zig's coverage-guided fuzzer.
//! `zig build fuzz` runs each target once over its seeds.

const std = @import("std");
const ini = @import("ini");
const xsh = ini.xsh;
const Smith = std.testing.Smith;

fn text(smith: *Smith, buffer: []u8) []const u8 {
    const bytes = buffer[0..smith.slice(buffer)];
    for (bytes) |*byte| byte.* = "ab =:;#[]\"'\\\n\t\r"[byte.* % 15];
    return bytes;
}

fn sameFields(wanted: xsh.FieldMap, got: xsh.FieldMap) !void {
    try std.testing.expectEqual(wanted.count(), got.count());
    for (wanted.keys(), wanted.values()) |name, value| {
        const other = got.get(name) orelse return error.KeyMissing;
        try std.testing.expectEqualStrings(value.string, other.string);
    }
}

/// Writes a document and reads it back. The writer may refuse a document, but
/// not write one that reads back as another.
fn roundTrip(arena: std.mem.Allocator, document: *const xsh.Document) !void {
    const written = xsh.encode(arena, document) catch |err| {
        if (err == error.UnsupportedValue) return;
        return err;
    };
    errdefer std.debug.print("written: {f}\n", .{std.zig.fmtString(written)});
    const again = try xsh.decode(arena, written, .{});
    try sameFields(document.globals, again.globals);
    try std.testing.expectEqual(document.sections.count(), again.sections.count());
    for (document.sections.keys(), document.sections.values()) |name, section| {
        const other = again.section(name) orelse return error.SectionMissing;
        try sameFields(section.fields, other.fields);
    }
}

fn writtenDocument(_: void, smith: *Smith) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var buffers: [6][3][12]u8 = undefined;
    var document: xsh.Document = .{};
    for (&buffers) |*buffer| {
        if (smith.eos()) break;
        const name = text(smith, &buffer[0]);
        const value: xsh.Value = .{ .string = text(smith, &buffer[1]) };
        const result = if (smith.value(bool))
            document.putGlobal(arena, name, value)
        else
            document.putSectionField(arena, text(smith, &buffer[2]), name, value);
        result catch |err| if (err != error.DuplicateKey) return err;
    }
    try roundTrip(arena, &document);
}

fn anyText(_: void, smith: *Smith) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var buffer: [160]u8 = undefined;
    const document = xsh.decode(arena_state.allocator(), text(smith, &buffer), .{}) catch return;
    try roundTrip(arena_state.allocator(), &document);
}

/// The plain parser takes any bytes, and no record holds more than its line.
fn records(_: void, smith: *Smith) !void {
    var buffer: [128]u8 = undefined;
    const input = if (smith.value(bool)) text(smith, &buffer) else buffer[0..smith.slice(&buffer)];
    var reader: std.Io.Reader = .fixed(input);
    var parser = ini.parseWithOptions(std.testing.allocator, &reader, ";#", .{ .max_line_bytes = 40 });
    defer parser.deinit();
    var lines = std.mem.count(u8, input, "\n") + 1;
    while (parser.next() catch |err| switch (err) {
        error.LineTooLong => null,
        else => return err,
    }) |record| {
        try std.testing.expect(lines != 0);
        lines -= 1;
        const length = switch (record) {
            .section, .enumeration => |name| name.len,
            .property => |property| property.key.len + property.value.len + 1,
        };
        try std.testing.expect(length <= 40);
    }
}

test "fuzz a written document reads back" {
    try std.testing.fuzz({}, writtenDocument, .{});
}

test "fuzz a document that was read survives a second trip" {
    try std.testing.fuzz({}, anyText, .{});
}

test "fuzz the plain parser stays within its lines" {
    try std.testing.fuzz({}, records, .{});
}
