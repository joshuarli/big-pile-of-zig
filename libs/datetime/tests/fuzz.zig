//! The calendar in Zig against the C library's, and the writers against the
//! readers, on Zig's coverage-guided fuzzer. `zig build fuzz` runs each target
//! once over its seeds.

const std = @import("std");
const datetime = @import("datetime");
const zeit = datetime.zeit;
const Smith = std.testing.Smith;
const gpa = std.testing.allocator;

/// Any time that fits, often near the ends of a day or a year.
fn anyTime(smith: *Smith) i64 {
    const day = 86_400 * std.time.ns_per_s;
    return switch (smith.valueRangeAtMost(u8, 0, 2)) {
        0 => smith.value(i64),
        1 => @as(i64, smith.valueRangeAtMost(i32, -100_000, 100_000)) * day +
            smith.valueRangeAtMost(i8, -2, 2),
        else => smith.valueRangeAtMost(i64, -3 * day, 3 * day),
    };
}

fn calendars(_: void, smith: *Smith) !void {
    const epoch_ns = anyTime(smith);
    const host = try datetime.host.toCalendar(epoch_ns, true);
    const time = zeit.instant(.{ .unix_nano = epoch_ns }, &zeit.utc).time();
    try std.testing.expectEqual(host.year, time.year);
    try std.testing.expectEqual(host.month, @backingInt(time.month));
    try std.testing.expectEqual(host.day, time.day);
    try std.testing.expectEqual(host.hour, time.hour);
    try std.testing.expectEqual(host.minute, time.minute);
    try std.testing.expectEqual(host.second, time.second);
    try std.testing.expectEqual(host.nanosecond, @as(i64, time.millisecond) * 1_000_000 + @as(i64, time.microsecond) * 1000 + time.nanosecond);
    const days = zeit.daysFromCivil(.{ .year = time.year, .month = time.month, .day = time.day });
    try std.testing.expectEqual(host.weekday, @backingInt(zeit.weekdayFromDays(days)));
    try std.testing.expectEqual(epoch_ns, time.instant().timestamp);

    // The second that holds the time can lie before the first that fits.
    if (epoch_ns < std.math.minInt(i64) + std.time.ns_per_s) return;
    const back = try datetime.host.fromCalendar(host.year, host.month, host.day, host.hour, host.minute, host.second, true, false);
    try std.testing.expectEqual(epoch_ns, back + host.nanosecond);
}

/// A date is valid for the C library when it is on the calendar in Zig.
fn dates(_: void, smith: *Smith) !void {
    const year = smith.valueRangeAtMost(i32, 1678, 2261);
    const month = smith.valueRangeAtMost(u4, 1, 12);
    const day = smith.valueRangeAtMost(u5, 1, 31);
    const host = datetime.host.fromCalendar(year, month, day, 12, 0, 0, true, false);
    if (day > @as(zeit.Month, @enumFromInt(month)).lastDay(year)) {
        try std.testing.expectError(error.InvalidCalendarDate, host);
        return;
    }
    const time: zeit.Time = .{ .year = year, .month = @enumFromInt(month), .day = day, .hour = 12 };
    try std.testing.expectEqual(time.instant().timestamp, try host);
}

fn formats(_: void, smith: *Smith) !void {
    const epoch_ns = anyTime(smith);
    // Both know more. These have one meaning in both.
    const specifiers = "aAbBcCdDeFhHIjmMnpPrRsStTuUwWyYz%";
    var format: [12]u8 = undefined;
    const pairs = smith.valueRangeAtMost(u8, 1, format.len / 2);
    for (0..pairs) |i| format[2 * i ..][0..2].* = .{ '%', specifiers[smith.index(specifiers.len)] };
    const text = format[0 .. 2 * @as(usize, pairs)];
    const host = try datetime.host.format(gpa, epoch_ns, text, true);
    defer gpa.free(host);
    var output: std.Io.Writer.Allocating = .init(gpa);
    defer output.deinit();
    try zeit.instant(.{ .unix_nano = epoch_ns }, &zeit.utc).time().strftime(&output.writer, text);
    errdefer std.debug.print("{d} as {s}\n", .{ epoch_ns, text });
    try std.testing.expectEqualStrings(host, output.written());
}

fn writtenTime(_: void, smith: *Smith) !void {
    const zone: zeit.TimeZone = .{ .fixed = .{
        .name = "zone",
        .offset = @as(i32, smith.valueRangeAtMost(i16, -23 * 60 - 59, 23 * 60 + 59)) * 60,
        .is_dst = false,
    } };
    const wanted = zeit.instant(.{ .unix_nano = anyTime(smith) }, &zone);
    var buffer: [64]u8 = undefined;
    const text = try wanted.time().bufPrint(&buffer, .rfc3339Nano);
    errdefer std.debug.print("{s}\n", .{text});
    const again = try zeit.instantFromText(.rfc3339, text, &zone);
    try std.testing.expectEqual(wanted.timestamp, again.timestamp);
}

/// Any text gives an error or a time that is on the calendar.
fn anyText(_: void, smith: *Smith) !void {
    var buffer: [40]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    if (smith.value(bool)) for (text) |*byte| {
        byte.* = "0123456789:-+TZ ., JanFebMarSunMonGMTESTUT"[byte.* % 42];
    };
    if (smith.value(bool)) {
        const seeds = [_][]const u8{ "2024-02-29T23:59:60.5+01:30", "20240229T2359Z", "Thu, 13 Feb 1969 23:32 -0330", "Sun, 06 Nov 1994 08:49:37 GMT", "2024-060" };
        const seed = seeds[smith.index(seeds.len)];
        const length = @min(seed.len, text.len);
        for (text[0..length], seed[0..length]) |*byte, wanted| if (!smith.value(bool)) {
            byte.* = wanted;
        };
    }
    errdefer std.debug.print("text: {f}\n", .{std.zig.fmtString(text)});
    for ([_]anyerror!zeit.Time{
        zeit.Time.fromISO8601(text),
        zeit.Time.fromRFC5322(text),
        zeit.Time.fromRFC1123(text),
    }) |result| {
        const time = result catch continue;
        try std.testing.expect(time.day >= 1 and time.day <= time.month.lastDay(time.year));
        try std.testing.expect(time.hour <= 23 and time.minute <= 59 and time.second <= 60);
        try std.testing.expect(time.millisecond <= 999 and time.microsecond <= 999 and time.nanosecond <= 999);
        _ = time.instant();
    }
}

test "fuzz the calendar against the C library" {
    try std.testing.fuzz({}, calendars, .{});
}

test "fuzz a date is valid in both calendars or in neither" {
    try std.testing.fuzz({}, dates, .{});
}

test "fuzz strftime against the C library" {
    try std.testing.fuzz({}, formats, .{});
}

test "fuzz a written time reads back" {
    try std.testing.fuzz({}, writtenTime, .{});
}

test "fuzz any text gives an error or a real time" {
    try std.testing.fuzz({}, anyText, .{});
}
