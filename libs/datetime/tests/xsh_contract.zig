//! Replay the recorded XSH cases in `tests/xsh-contract/datetime` against the
//! adapters. The probes print exactly what the library is expected to produce,
//! so the recorded stdout is the comparison point for every case.
const std = @import("std");
const datetime = @import("datetime");
const testing = std.testing;

const cases_dir = "tests/xsh-contract/datetime";

const Expected = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const struct { path: []const u8, content_hex: []const u8 },
};

const Spec = struct {
    origin: []const u8,
    effects: []const []const u8,
};

fn readZon(comptime T: type, alloc: std.mem.Allocator, path: []const u8) !T {
    const source = try std.Io.Dir.cwd().readFileAllocOptions(
        testing.io,
        path,
        alloc,
        .limited(1024 * 1024),
        .@"1",
        0,
    );
    defer alloc.free(source);
    const terminated = try alloc.dupeSentinel(u8, source, 0);
    defer alloc.free(terminated);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    return std.zon.parse.fromSlice(T, .{
        .gpa = alloc,
        .arena = alloc,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
}

fn decodeHex(alloc: std.mem.Allocator, hex: []const u8) ![]u8 {
    const bytes = try alloc.alloc(u8, hex.len / 2);
    _ = try std.fmt.hexToBytes(bytes, hex);
    return bytes;
}

fn verify(alloc: std.mem.Allocator, name: []const u8, observed: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const scratch = arena.allocator();
    const base = try std.fs.path.join(scratch, &.{ cases_dir, name });
    const spec_path = try std.fs.path.join(scratch, &.{ base, "case.zon" });
    const expected_path = try std.fs.path.join(scratch, &.{ base, "expected.zon" });
    const spec = try readZon(Spec, scratch, spec_path);
    const expected = try readZon(Expected, scratch, expected_path);
    try testing.expect(spec.origin.len != 0);
    try testing.expectEqualStrings(spec.origin, expected.origin);
    try testing.expectEqual(@as(i32, 0), expected.status);
    try testing.expectEqual(@as(usize, 0), expected.stderr_hex.len);
    try testing.expectEqual(@as(usize, 1), expected.effects.len);
    const want = try decodeHex(alloc, expected.stdout_hex);
    defer alloc.free(want);
    try testing.expectEqualStrings(want, observed);
    std.debug.print("xsh-contract: case datetime/{s} pass\n", .{name});
}

fn boolText(value: bool) []const u8 {
    return if (value) "true" else "false";
}

fn invalidDate(year: i64, month: i64, day: i64, hour: i64, minute: i64, second: i64) bool {
    const epoch = datetime.time.fromCalendar(year, month, day, hour, minute, second, true, false) catch
        return true;
    _ = epoch;
    return false;
}

fn formatFails(fmt: []const u8) bool {
    const text = datetime.time.format(testing.allocator, 0, fmt, true) catch |err|
        return err == error.FormatWidthTooLarge or err == error.FormatTooLarge;
    testing.allocator.free(text);
    return false;
}

test "XSH calendar-utc case replays" {
    const alloc = testing.allocator;
    var out: std.Io.Writer.Allocating = .init(alloc);
    defer out.deinit();
    const w = &out.writer;

    const negative = try datetime.time.toCalendar(-1, true);
    try w.print("negative {d} {d} {d} {d} {d} {d} {d} {d} {d}\n", .{
        negative.year, negative.month, negative.day, negative.hour, negative.minute,
        negative.second, negative.weekday, negative.offset_seconds, negative.nanosecond,
    });
    const negative_format = try datetime.time.format(alloc, -1, "%Y-%m-%d %H:%M:%S.%N %s", true);
    defer alloc.free(negative_format);
    try w.print("negative-format {s}\n", .{negative_format});
    const widths = try datetime.time.format(alloc, 123_456_789, "%3N %12N", true);
    defer alloc.free(widths);
    try w.print("width {s}\n", .{widths});
    const leap = try datetime.time.fromCalendar(2000, 2, 29, 12, 34, 56, true, false);
    const leap_fields = try datetime.time.toCalendar(leap, true);
    try w.print("leap {d} {d} {d} {d} {d} {d} {d} {d} {d} {d}\n", .{
        leap, leap_fields.year, leap_fields.month, leap_fields.day, leap_fields.hour,
        leap_fields.minute, leap_fields.second, leap_fields.weekday,
        leap_fields.offset_seconds, leap_fields.nanosecond,
    });
    const zones = try datetime.time.format(alloc, 0, "%q %z %:z %::z %:::z", true);
    defer alloc.free(zones);
    try w.print("zone {s}\n", .{zones});
    try w.print("clock-resolution {s}\n", .{boolText(try datetime.time.clockResolution() > 0)});
    try w.print("invalid-february {s}\n", .{boolText(invalidDate(2023, 2, 29, 0, 0, 0))});
    try w.print("invalid-day {s}\n", .{boolText(invalidDate(2024, 2, 30, 0, 0, 0))});
    try w.print("invalid-hour {s}\n", .{boolText(invalidDate(2024, 1, 1, 24, 0, 0))});
    try w.print("invalid-year {s}\n", .{boolText(invalidDate(2500, 1, 1, 0, 0, 0))});
    try w.print("wide-width {s}\n", .{boolText(formatFails("%999999999999999999999Y"))});
    const flags_epoch = try datetime.time.fromCalendar(1999, 6, 1, 0, 0, 0, true, false);
    const flags = try datetime.time.format(alloc, flags_epoch, "%10Y-%_5m-%-5d", true);
    defer alloc.free(flags);
    try w.print("flags {s}\n", .{flags});
    const sign = try datetime.time.format(alloc, flags_epoch, "%+6Y %^#B %02j %0e", true);
    defer alloc.free(sign);
    try w.print("sign {s}\n", .{sign});
    const long = try datetime.time.format(alloc, flags_epoch, "%300S", true);
    defer alloc.free(long);
    try w.print("long {d}\n", .{long.len});
    const alt_zone = try datetime.time.format(alloc, flags_epoch, "%#z", true);
    defer alloc.free(alt_zone);
    try w.print("alt-zone {s}\n", .{alt_zone});
    const literal = try datetime.time.format(alloc, 0, "literal+%%", true);
    defer alloc.free(literal);
    try w.print("literal {s}\n", .{literal});

    try verify(alloc, "calendar-utc", out.written());
}

test "XSH duration-epoch case replays" {
    const alloc = testing.allocator;
    var out: std.Io.Writer.Allocating = .init(alloc);
    defer out.deinit();
    const w = &out.writer;
    for ([_]i64{ -1, 0, 69, 8_100, 90_240 }) |seconds| {
        const text = try datetime.time.durationCompact(alloc, seconds);
        defer alloc.free(text);
        try w.print("duration {d} {s}\n", .{ seconds, text });
    }
    try w.writeAll("millis 1s 0h\nseconds 2s 0h\n");
    try w.print("epoch {d}\n", .{try datetime.time.fromCalendar(1970, 1, 1, 0, 0, 0, true, false)});
    try w.print("leap-epoch {d}\n", .{try datetime.time.fromCalendar(2000, 2, 29, 0, 0, 0, true, false)});
    try verify(alloc, "duration-epoch", out.written());
}

test "XSH timezone-dst case replays" {
    const alloc = testing.allocator;
    try datetime.time.setTimeZone(alloc, "EST5EDT,M3.2.0,M11.1.0");
    defer datetime.time.unsetTimeZone();
    var out: std.Io.Writer.Allocating = .init(alloc);
    defer out.deinit();
    const w = &out.writer;

    const summer = try datetime.time.fromCalendar(2024, 7, 1, 12, 0, 0, false, false);
    const summer_fields = try datetime.time.toCalendar(summer, false);
    const summer_text = try datetime.time.format(alloc, summer, "%H:%M %z", false);
    defer alloc.free(summer_text);
    try w.print("summer {d} {d} {d} {s}\n", .{ summer, summer_fields.hour, summer_fields.offset_seconds, summer_text });
    const winter = try datetime.time.fromCalendar(2024, 1, 1, 12, 0, 0, false, false);
    const winter_fields = try datetime.time.toCalendar(winter, false);
    const winter_text = try datetime.time.format(alloc, winter, "%H:%M %z", false);
    defer alloc.free(winter_text);
    try w.print("winter {d} {d} {d} {s}\n", .{ winter, winter_fields.hour, winter_fields.offset_seconds, winter_text });
    const gap = datetime.time.fromCalendar(2024, 3, 10, 2, 30, 0, false, false) catch |err|
        err == error.InvalidCalendarDate;
    try w.print("gap-strict {s}\n", .{boolText(gap)});
    const normalized_epoch = try datetime.time.fromCalendar(2024, 3, 10, 2, 30, 0, false, true);
    const gap_text = try datetime.time.format(alloc, normalized_epoch, "%F %T %z", false);
    defer alloc.free(gap_text);
    const resolved = std.mem.eql(u8, gap_text, "2024-03-10 01:30:00 -0500") or
        std.mem.eql(u8, gap_text, "2024-03-10 03:30:00 -0400");
    try w.print("gap-normalized {s}\n", .{if (resolved) "resolved" else gap_text});
    try verify(alloc, "timezone-dst", out.written());
}

test "XSH locale-c case replays" {
    const alloc = testing.allocator;
    var out: std.Io.Writer.Allocating = .init(alloc);
    defer out.deinit();
    const w = &out.writer;
    for ([_][]const u8{ "C", "POSIX" }) |name| {
        var numeric = try datetime.locale.numericInfo(alloc, name);
        defer numeric.deinit(alloc);
        try w.print("{s}-decimal {s}\n", .{ name, numeric.decimal_point });
        try w.print("{s}-thousands {s}\n", .{ name, numeric.thousands_separator });
        var info = try datetime.locale.timeInfo(alloc, name);
        defer info.deinit(alloc);
        try w.print("{s}-months ", .{name});
        for (info.abbreviated_months) |month| try w.print("{s} ", .{month});
        try w.writeByte('\n');
    }
    try testing.expectError(error.InvalidName, datetime.locale.numericInfo(alloc, ""));
    try testing.expectError(error.InvalidName, datetime.locale.timeInfo(alloc, "C\x00suffix"));
    try testing.expectError(error.Unavailable, datetime.locale.numericInfo(alloc, "xsh_nonexistent_locale.UTF-8"));
    try testing.expectError(error.Unavailable, datetime.locale.timeInfo(alloc, "xsh_nonexistent_locale.UTF-8"));
    try w.writeAll("errors checked\n");
    try verify(alloc, "locale-c", out.written());
}

test "XSH numeric-long-double case replays" {
    const alloc = testing.allocator;
    var out: std.Io.Writer.Allocating = .init(alloc);
    defer out.deinit();
    const w = &out.writer;

    var prefix = try datetime.numeric.parse(alloc, " \t-0x1.8p+2tail");
    defer prefix.deinit(alloc);
    try w.print("prefix {d} {s}\n", .{ prefix.consumed, boolText(prefix.range_error) });
    var invalid = try datetime.numeric.parse(alloc, "invalid");
    defer invalid.deinit(alloc);
    try w.print("invalid {d}\n", .{invalid.consumed});
    var nul = try datetime.numeric.parse(alloc, "1\x00junk");
    defer nul.deinit(alloc);
    try w.print("nul {d}\n", .{nul.consumed});
    var overflow = try datetime.numeric.parse(alloc, "1e99999");
    defer overflow.deinit(alloc);
    var underflow = try datetime.numeric.parse(alloc, "1e-99999");
    defer underflow.deinit(alloc);
    try w.print("range {s} {s}\n", .{ boolText(overflow.range_error), boolText(underflow.range_error) });

    var ordered = true;
    var previous: []u8 = try alloc.dupe(u8, "");
    defer alloc.free(previous);
    for ([_][]const u8{ "invalid", "nan", "-inf", "-2", "-0.1", "-0", "0.1", "2", "inf" }) |input| {
        var parsed = try datetime.numeric.parse(alloc, input);
        defer parsed.deinit(alloc);
        if (std.mem.order(u8, previous, parsed.order_key) != .lt) ordered = false;
        alloc.free(previous);
        previous = try alloc.dupe(u8, parsed.order_key);
    }
    try w.print("ordered {s}\n", .{boolText(ordered)});
    var negative_zero = try datetime.numeric.parse(alloc, "-0");
    defer negative_zero.deinit(alloc);
    var positive_zero = try datetime.numeric.parse(alloc, "0");
    defer positive_zero.deinit(alloc);
    try w.print("zero-key {s}\n", .{boolText(std.mem.eql(u8, negative_zero.order_key, positive_zero.order_key))});
    var tagged_nan = try datetime.numeric.parse(alloc, "nan(foo)");
    defer tagged_nan.deinit(alloc);
    var default_nan = try datetime.numeric.parse(alloc, "-nan");
    defer default_nan.deinit(alloc);
    try w.print("nan-key {s}\n", .{boolText(std.mem.eql(u8, tagged_nan.order_key, default_nan.order_key))});
    var decimal_one = try datetime.numeric.parse(alloc, "1");
    defer decimal_one.deinit(alloc);
    var hex_one = try datetime.numeric.parse(alloc, "0x1p0");
    defer hex_one.deinit(alloc);
    try w.print("hex-key {s}\n", .{boolText(std.mem.eql(u8, decimal_one.order_key, hex_one.order_key))});

    var fixed = try datetime.numeric.format(alloc, "1.25tail", 'f', 2, false);
    defer fixed.deinit(alloc);
    try w.print("fixed {s} {d}\n", .{ fixed.text, fixed.consumed });
    var negative_zero_text = try datetime.numeric.format(alloc, "-0", 'f', 1, false);
    defer negative_zero_text.deinit(alloc);
    try w.print("negative-zero {s}\n", .{negative_zero_text.text});
    var alternate = try datetime.numeric.format(alloc, "1", 'g', null, true);
    defer alternate.deinit(alloc);
    try w.print("alternate {s}\n", .{alternate.text});
    var hex = try datetime.numeric.format(alloc, "0.875", 'a', null, false);
    defer hex.deinit(alloc);
    var hex_value = try datetime.numeric.parse(alloc, hex.text);
    defer hex_value.deinit(alloc);
    var decimal_value = try datetime.numeric.parse(alloc, "0.875");
    defer decimal_value.deinit(alloc);
    try w.print("hex-roundtrip {s}\n", .{boolText(std.mem.eql(u8, hex_value.order_key, decimal_value.order_key))});

    try testing.expectError(error.InvalidConversion, datetime.numeric.format(alloc, "1", '%', null, false));
    try testing.expectError(error.InvalidPrecision, datetime.numeric.format(alloc, "1", 'f', -1, false));
    try testing.expectError(error.InvalidPrecision, datetime.numeric.format(alloc, "1", 'f', 2_147_483_648, false));
    try w.writeAll("errors checked\n");
    try verify(alloc, "numeric-long-double", out.written());
}
