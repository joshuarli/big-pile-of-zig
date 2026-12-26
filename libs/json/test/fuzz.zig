//! The JSON writer against the reader, and the reader against `std.json`, on
//! Zig's coverage-guided fuzzer. `zig build fuzz` runs each target once over
//! its seeds.

const std = @import("std");
const json = @import("json");
const Smith = std.testing.Smith;
const gpa = std.testing.allocator;

const max_input = 128;

/// Bytes as they come, or mapped to the ones JSON is made of.
fn source(smith: *Smith, buffer: *[max_input]u8) []const u8 {
    const input = buffer[0..smith.slice(buffer)];
    if (smith.value(bool)) for (input) |*byte| {
        byte.* = "[]{},:\"\\u0123456789eE+-.truefalsn \n\t\xc3\xa9"[byte.* % 38];
    };
    return input;
}

fn sameEvents(wanted: []const json.Event, got: []const json.Event) !void {
    try std.testing.expectEqual(wanted.len, got.len);
    for (wanted, got) |left, right| {
        try std.testing.expectEqualDeep(left, right);
        if (left == .float) try std.testing.expectEqual(@as(u64, @bitCast(left.float)), @as(u64, @bitCast(right.float)));
    }
}

fn writtenText(_: void, smith: *Smith) !void {
    var buffer: [max_input]u8 = undefined;
    const text = source(smith, &buffer);
    const options: json.Options = .{ .preserve_floats = smith.value(bool) };
    var diagnostics: json.Diagnostics = .{};
    var events = json.parseToEvents(gpa, text, options, &diagnostics) catch return;
    defer events.deinit();
    var output: std.Io.Writer.Allocating = .init(gpa);
    defer output.deinit();
    try json.renderEvents(gpa, events.items.items, smith.value(bool), &output);
    var again = try json.parseToEvents(gpa, output.written(), options, &diagnostics);
    defer again.deinit();
    try sameEvents(events.items.items, again.items.items);
}

fn writtenNumbers(_: void, smith: *Smith) !void {
    var events: [18]json.Event = undefined;
    events[0] = .array_begin;
    const count: usize = smith.valueRangeAtMost(u8, 1, events.len - 2);
    for (events[1..][0..count]) |*event| {
        const bits = smith.value(u64);
        const float: f64 = switch (smith.valueRangeAtMost(u8, 0, 3)) {
            0 => @bitCast(bits),
            // Whole numbers on both sides of the range of `i64`.
            1 => @floatFromInt(bits),
            2 => @as(f64, @floatFromInt(bits % 100_000)) / 100,
            else => {
                event.* = .{ .integer = @bitCast(bits) };
                continue;
            },
        };
        event.* = if (std.math.isFinite(float)) .{ .float = float } else .null;
    }
    events[count + 1] = .array_end;
    var output: std.Io.Writer.Allocating = .init(gpa);
    defer output.deinit();
    try json.renderEvents(gpa, events[0 .. count + 2], false, &output);
    var diagnostics: json.Diagnostics = .{};
    var again = try json.parseToEvents(gpa, output.written(), .{ .preserve_floats = true }, &diagnostics);
    defer again.deinit();
    try sameEvents(events[0 .. count + 2], again.items.items);
}

/// Text that `std.json` refuses is refused, and text that it accepts is
/// refused only for a duplicate name or a number out of range.
fn againstStd(_: void, smith: *Smith) !void {
    var buffer: [max_input]u8 = undefined;
    const text = source(smith, &buffer);
    var diagnostics: json.Diagnostics = .{};
    const accepted = std.json.validate(gpa, text) catch |err| return err;
    if (json.parseToEvents(gpa, text, .{}, &diagnostics)) |parsed| {
        var events = parsed;
        events.deinit();
        try std.testing.expect(accepted);
    } else |err| switch (err) {
        error.DuplicateKey, error.Overflow => {},
        else => try std.testing.expect(!accepted),
    }
}

/// A stream of lines gives the same values as its lines one by one.
fn lines(_: void, smith: *Smith) !void {
    var buffer: [max_input]u8 = undefined;
    const text = source(smith, &buffer);
    var stream = json.Lines.init(gpa, text, .{});
    var split = std.mem.splitScalar(u8, text, '\n');
    while (split.next()) |line| {
        // One carriage return ends a line. A second one is part of its text.
        const ended = if (std.mem.endsWith(u8, line, "\r")) line[0 .. line.len - 1] else line;
        if (std.mem.trim(u8, ended, " \t").len == 0) continue;
        var diagnostics: json.Diagnostics = .{};
        var alone = json.parseToEvents(gpa, line, .{}, &diagnostics) catch |err| {
            try std.testing.expectError(err, stream.next());
            return;
        };
        defer alone.deinit();
        var record = (try stream.next()) orelse return error.RecordMissing;
        defer record.deinit();
        try sameEvents(alone.items.items, record.events.items.items);
    }
    try std.testing.expectEqual(null, try stream.next());
}

test "fuzz written text reads back as the same events" {
    try std.testing.fuzz({}, writtenText, .{});
}

test "fuzz written numbers read back as the same numbers" {
    try std.testing.fuzz({}, writtenNumbers, .{});
}

test "fuzz the reader accepts what std.json accepts" {
    try std.testing.fuzz({}, againstStd, .{});
}

test "fuzz lines against each line alone" {
    try std.testing.fuzz({}, lines, .{});
}
