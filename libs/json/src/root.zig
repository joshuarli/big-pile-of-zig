//! Strict JSON over `std.json`'s scanner, with no intermediate value tree.
//!
//! A parse pushes tokens into a caller-supplied `Sink`. The caller decides what
//! an event means: build a typed struct, compare values, project fields, or
//! discard the document. Duplicate object names, numeric ranges and resource
//! limits are enforced by the reader itself. `Lines` applies the same reader
//! to one record at a time and lets earlier records reach the caller before a
//! later malformed record fails.
//!
//! The numeric policy is XSH's: a literal without a fraction or exponent must
//! fit `i64`; a fractional or exponent literal is parsed as `f64`, and becomes
//! an integer only when it is finite, integral and exactly representable in
//! `i64`. Non-finite values are `error.Overflow`.

const std = @import("std");
const types = @import("types.zig");
const parse_mod = @import("parse.zig");
const lines_mod = @import("lines.zig");

pub const Error = types.Error;
pub const Kind = types.Kind;
pub const Diagnostics = types.Diagnostics;
pub const Options = types.Options;
pub const Event = types.Event;
pub const Sink = types.Sink;
pub const EventList = types.EventList;
pub const EventWriter = types.EventWriter;
pub const Parser = parse_mod.Parser;
pub const Lines = lines_mod.Lines;
pub const Record = lines_mod.Record;

pub const parse = parse_mod.parse;
pub const readSource = lines_mod.readSource;

/// Parse into an owned flat event sequence. The caller owns the returned list
/// and releases it with `deinit`.
pub fn parseToEvents(
    gpa: std.mem.Allocator,
    source: []const u8,
    options: Options,
    diagnostics: *Diagnostics,
) Error!EventList {
    var events = EventList.init(gpa);
    errdefer events.deinit();
    try parse(gpa, source, events.sink(), options, diagnostics);
    return events;
}

/// Render an event sequence through the writer sink. The caller owns the
/// `std.Io.Writer.Allocating` buffer.
pub fn renderEvents(
    gpa: std.mem.Allocator,
    events: []const Event,
    pretty: bool,
    output: *std.Io.Writer.Allocating,
) Error!void {
    var writer = EventWriter.init(gpa, &output.writer, pretty);
    defer writer.deinit();
    for (events) |event| try writer.sink().emit(writer.sink().context, event);
}

fn eventsFor(source: []const u8, options: Options) !EventList {
    var diagnostics: Diagnostics = .{};
    return parseToEvents(std.testing.allocator, source, options, &diagnostics);
}

test "parse pushes events in document order" {
    var events = try eventsFor("{\"a\":[1,true,null],\"b\":\"x\"}", .{});
    defer events.deinit();
    const wanted = [_]Event{
        .object_begin,
        .{ .key = "a" },
        .array_begin,
        .{ .integer = 1 },
        .{ .boolean = true },
        .null,
        .array_end,
        .{ .key = "b" },
        .{ .string = "x" },
        .object_end,
    };
    try std.testing.expectEqual(wanted.len, events.items.items.len);
    for (wanted, events.items.items) |want, got| {
        try std.testing.expectEqualDeep(want, got);
    }
}

test "duplicate names are rejected at every level with the offending name" {
    for ([_][]const u8{ "{\"x\":1,\"x\":2}", "{\"outer\":{\"x\":1,\"x\":2}}" }) |source| {
        var diagnostics: Diagnostics = .{};
        try std.testing.expectError(error.DuplicateKey, parseToEvents(
            std.testing.allocator,
            source,
            .{},
            &diagnostics,
        ));
        try std.testing.expectEqual(Kind.duplicate_key, diagnostics.kind);
        try std.testing.expectEqualStrings("duplicate key `x`", diagnostics.message);
    }
}

test "XSH JSON syntax errors take precedence over duplicate keys in unfinished values" {
    const cases = [_]struct { source: []const u8, failure: Error, message: []const u8 }{
        .{ .source = "{\"x\":1,\"x\":2 x", .failure = error.Syntax, .message = "expected a comma" },
        .{ .source = "{\"x\":1,\"x\":2}", .failure = error.DuplicateKey, .message = "duplicate key `x`" },
        .{ .source = "{\"x\":1,\"x\":[2", .failure = error.Syntax, .message = "unexpected end of file" },
        .{ .source = "01", .failure = error.Syntax, .message = "only a single leading 0 is allowed" },
        .{ .source = "[[]]", .failure = error.Limit, .message = "recursion limit exceeded" },
    };
    for (cases) |case| {
        var diagnostics: Diagnostics = .{};
        try std.testing.expectError(case.failure, parseToEvents(
            std.testing.allocator,
            case.source,
            .{ .xsh_stream_diagnostics = true, .max_depth = if (case.failure == error.Limit) 1 else 128 },
            &diagnostics,
        ));
        try std.testing.expectEqualStrings(case.message, diagnostics.message);
    }
}

test "distinct sibling objects may reuse a name" {
    var events = try eventsFor("[{\"x\":1},{\"x\":2}]", .{});
    defer events.deinit();
    try std.testing.expectEqual(@as(usize, 10), events.items.items.len);
}

test "preserving floats distinguishes integral decimals and signed zero" {
    var events = try eventsFor("[-0,-0.0,1e2]", .{ .preserve_floats = true });
    defer events.deinit();
    try std.testing.expectEqual(Event{ .integer = 0 }, events.items.items[1]);
    try std.testing.expect(std.math.signbit(events.items.items[2].float));
    try std.testing.expectEqual(Event{ .float = 100 }, events.items.items[3]);
}

test "the default numeric policy folds integral floats" {
    const cases = [_]struct { source: []const u8, want: Event }{
        .{ .source = "-9223372036854775808", .want = .{ .integer = std.math.minInt(i64) } },
        .{ .source = "9223372036854775807", .want = .{ .integer = std.math.maxInt(i64) } },
        .{ .source = "-0.0", .want = .{ .integer = 0 } },
        .{ .source = "1e2", .want = .{ .integer = 100 } },
        .{ .source = "1.0000000000000000000001", .want = .{ .integer = 1 } },
        .{ .source = "0.10000000000000000001", .want = .{ .float = 0.1 } },
    };
    for (cases) |case| {
        var events = try eventsFor(case.source, .{});
        defer events.deinit();
        try std.testing.expectEqual(@as(usize, 1), events.items.items.len);
        try std.testing.expectEqualDeep(case.want, events.items.items[0]);
    }
    for ([_][]const u8{ "-9223372036854775809", "1e999", "18446744073709551616" }) |source| {
        var diagnostics: Diagnostics = .{};
        try std.testing.expectError(error.Overflow, parseToEvents(
            std.testing.allocator,
            source,
            .{},
            &diagnostics,
        ));
        try std.testing.expectEqual(Kind.overflow, diagnostics.kind);
    }
}

test "syntax errors carry a position and reject trailing data" {
    for ([_][]const u8{ "[1,", "{} false", "{", "1e", "not json" }) |source| {
        var diagnostics: Diagnostics = .{};
        try std.testing.expectError(error.Syntax, parseToEvents(
            std.testing.allocator,
            source,
            .{},
            &diagnostics,
        ));
        try std.testing.expectEqual(Kind.syntax, diagnostics.kind);
        try std.testing.expect(diagnostics.line >= 1);
        try std.testing.expect(diagnostics.column >= 1);
    }
}

test "diagnostics track the line of a malformed document" {
    var diagnostics: Diagnostics = .{};
    try std.testing.expectError(error.Syntax, parseToEvents(
        std.testing.allocator,
        "[\n  ?",
        .{},
        &diagnostics,
    ));
    try std.testing.expectEqual(@as(usize, 2), diagnostics.line);
}

test "depth and length budgets reject oversized input" {
    const ok = try std.testing.allocator.alloc(u8, 257);
    defer std.testing.allocator.free(ok);
    @memset(ok[0..128], '[');
    @memset(ok[128..129], '0');
    @memset(ok[129..], ']');
    var events = try eventsFor(ok, .{});
    events.deinit();

    const too_deep = try std.testing.allocator.alloc(u8, 259);
    defer std.testing.allocator.free(too_deep);
    @memset(too_deep[0..129], '[');
    @memset(too_deep[129..130], '0');
    @memset(too_deep[130..], ']');
    var diagnostics: Diagnostics = .{};
    try std.testing.expectError(error.Limit, parseToEvents(
        std.testing.allocator,
        too_deep,
        .{},
        &diagnostics,
    ));
    try std.testing.expectEqual(Kind.limit, diagnostics.kind);

    try std.testing.expectError(error.Limit, parseToEvents(
        std.testing.allocator,
        "\"abcdef\"",
        .{ .max_len = 3 },
        &diagnostics,
    ));
}

test "escapes and surrogate pairs reach the sink decoded" {
    var events = try eventsFor(
        "[\"\\\"\",\"a\\nb\",\"\\u2603\",\"\\uD834\\uDD1E\"]",
        .{},
    );
    defer events.deinit();
    const strings = [_]struct { index: usize, want: []const u8 }{
        .{ .index = 1, .want = "\"" },
        .{ .index = 2, .want = "a\nb" },
        .{ .index = 3, .want = "☃" },
        .{ .index = 4, .want = "𝄞" },
    };
    for (strings) |case| {
        try std.testing.expectEqualStrings(case.want, events.items.items[case.index].string);
    }
}

test "events render as compact and indented JSON" {
    var events = try eventsFor("{\"z\":[1,null],\"a\":true}", .{});
    defer events.deinit();
    var compact: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer compact.deinit();
    try renderEvents(std.testing.allocator, events.items.items, false, &compact);
    try std.testing.expectEqualStrings("{\"z\":[1,null],\"a\":true}", compact.written());

    var pretty: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer pretty.deinit();
    try renderEvents(std.testing.allocator, events.items.items, true, &pretty);
    try std.testing.expectEqualStrings(
        \\{
        \\  "z": [
        \\    1,
        \\    null
        \\  ],
        \\  "a": true
        \\}
    , pretty.written());
}

test "a rendered float reads back as the same float" {
    const cases = [_]struct { value: f64, text: []const u8 }{
        .{ .value = 7.7e77, .text = "7.7e+77" },
        .{ .value = -9.3e18, .text = "-9.3e+18" },
        .{ .value = 1e16, .text = "1e+16" },
        .{ .value = 8e5, .text = "800000.0" },
        .{ .value = 1e15, .text = "1000000000000000.0" },
        .{ .value = -0.0, .text = "-0.0" },
        .{ .value = 0.1, .text = "0.1" },
        .{ .value = 0.00001, .text = "0.00001" },
        .{ .value = 0.000001, .text = "1e-6" },
        .{ .value = 5e-324, .text = "5e-324" },
        .{ .value = std.math.floatMax(f64), .text = "1.7976931348623157e+308" },
    };
    for (cases) |case| {
        var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
        defer output.deinit();
        try renderEvents(std.testing.allocator, &.{.{ .float = case.value }}, false, &output);
        try std.testing.expectEqualStrings(case.text, output.written());
        var events = try eventsFor(output.written(), .{ .preserve_floats = true });
        defer events.deinit();
        try std.testing.expectEqual(@as(u64, @bitCast(case.value)), @as(u64, @bitCast(events.items.items[0].float)));
    }
    for ([_]f64{ std.math.inf(f64), -std.math.inf(f64), std.math.nan(f64) }) |value| {
        var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
        defer output.deinit();
        try std.testing.expectError(error.Overflow, renderEvents(std.testing.allocator, &.{.{ .float = value }}, false, &output));
    }
}

test "a malformed later JSON Lines record fails after earlier records arrive" {
    const source = "\n1\nbad\n2\n";
    var lines = Lines.init(std.testing.allocator, source, .{});
    var first = (try lines.next()).?;
    defer first.deinit();
    try std.testing.expectEqual(@as(usize, 2), first.line);
    try std.testing.expectEqual(@as(usize, 1), first.item);
    try std.testing.expectEqual(@as(i64, 1), first.events.items.items[0].integer);

    try std.testing.expectError(error.Syntax, lines.next());
    try std.testing.expectEqual(@as(usize, 3), lines.diagnostics().line);
    try std.testing.expectEqual(@as(usize, 2), lines.diagnostics().item.?);

    var last = (try lines.next()).?;
    defer last.deinit();
    try std.testing.expectEqual(@as(usize, 4), last.line);
    try std.testing.expectEqual(@as(i64, 2), last.events.items.items[0].integer);
    try std.testing.expectEqual(@as(?Record, null), try lines.next());
}

test "allocation failure during a parse leaves no allocation behind" {
    var index: usize = 0;
    while (index < 12) : (index += 1) {
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = index });
        var diagnostics: Diagnostics = .{};
        const result = parseToEvents(
            failing.allocator(),
            "{\"a\":[1,\"x\"],\"b\":2}",
            .{},
            &diagnostics,
        );
        if (result) |value| {
            var events = value;
            events.deinit();
        } else |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
        }
        try std.testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
    }
}

test "a final JSON Lines record without a trailing newline is delivered" {
    var lines = Lines.init(std.testing.allocator, "1\n2", .{});
    var first = (try lines.next()).?;
    defer first.deinit();
    try std.testing.expectEqual(@as(i64, 1), first.events.items.items[0].integer);
    var second = (try lines.next()).?;
    defer second.deinit();
    try std.testing.expectEqual(@as(i64, 2), second.events.items.items[0].integer);
    try std.testing.expectEqual(@as(?Record, null), try lines.next());
}

test "the cumulative JSON Lines input limit counts blank lines" {
    const source = "                 \n1\n";
    var lines = Lines.init(std.testing.allocator, source, .{ .input_limit = 8 });
    try std.testing.expectError(error.Limit, lines.next());
    try std.testing.expectEqual(Kind.limit, lines.diagnostics().kind);
}

const BrokenReader = struct {
    interface: std.Io.Reader = undefined,
    buffer: [1]u8 = undefined,

    fn init(self: *BrokenReader) void {
        self.interface = .{ .vtable = &vtable, .buffer = &self.buffer, .seek = 0, .end = 0 };
    }

    const vtable: std.Io.Reader.VTable = .{ .stream = stream };

    fn stream(_: *std.Io.Reader, _: *std.Io.Writer, _: std.Io.Limit) std.Io.Reader.StreamError!usize {
        return error.ReadFailed;
    }
};

fn readAll(source: []const u8, limit: usize) ![]u8 {
    var reader = std.Io.Reader.fixed(source);
    return readSource(std.testing.allocator, &reader, .{ .input_limit = limit });
}

test "readSource accepts sources up to and including the input limit" {
    const cases = [_]struct { source: []const u8, limit: usize }{
        .{ .source = "nul", .limit = 4 },
        .{ .source = "null", .limit = 4 },
        .{ .source = "null  ", .limit = 6 },
        .{ .source = "nullfalse", .limit = 9 },
        .{ .source = "", .limit = 0 },
    };
    for (cases) |case| {
        const got = try readAll(case.source, case.limit);
        defer std.testing.allocator.free(got);
        try std.testing.expectEqualStrings(case.source, got);
    }
    const exact = try readAll("null", 4);
    defer std.testing.allocator.free(exact);
    var diagnostics: Diagnostics = .{};
    var events = try parseToEvents(std.testing.allocator, exact, .{}, &diagnostics);
    events.deinit();
}

test "readSource rejects an oversized source instead of returning a valid prefix" {
    for ([_]struct { source: []const u8, limit: usize }{
        .{ .source = "nullf", .limit = 4 },
        .{ .source = "nullfalse", .limit = 4 },
        .{ .source = "null ", .limit = 4 },
        .{ .source = "null  ", .limit = 4 },
        .{ .source = "null0", .limit = 4 },
        .{ .source = "nullfalse\n", .limit = 4 },
        .{ .source = "n", .limit = 0 },
    }) |case| {
        const source = case.source;
        var reader = std.Io.Reader.fixed(source);
        try std.testing.expectError(error.Limit, readSource(std.testing.allocator, &reader, .{ .input_limit = case.limit }));
    }
}

test "readSource keeps budget, reader and allocator failures distinct" {
    var reader = std.Io.Reader.fixed("nullfalse");
    try std.testing.expectError(error.Limit, readSource(std.testing.allocator, &reader, .{ .input_limit = 4 }));

    var broken = BrokenReader{};
    broken.init();
    try std.testing.expectError(error.Io, readSource(std.testing.allocator, &broken.interface, .{}));

    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
    var source = std.Io.Reader.fixed("null");
    try std.testing.expectError(error.OutOfMemory, readSource(failing.allocator(), &source, .{}));
}
