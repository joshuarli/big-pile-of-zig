//! Ports of XSH's `src/modules/time_calendar_tests.rs` at the pinned baseline.
const std = @import("std");
const datetime = @import("datetime");
const time = datetime.time;
const testing = std.testing;

test "calendar nanosecond precision and negative epoch" {
    const fields = try time.toCalendar(-1, true);
    try testing.expectEqual(@as(i64, 1969), fields.year);
    try testing.expectEqual(@as(i64, 12), fields.month);
    try testing.expectEqual(@as(i64, 31), fields.day);
    try testing.expectEqual(@as(i64, 23), fields.hour);
    try testing.expectEqual(@as(i64, 59), fields.minute);
    try testing.expectEqual(@as(i64, 59), fields.second);
    try testing.expectEqual(@as(i64, 3), fields.weekday);
    try testing.expectEqual(@as(i64, 0), fields.offset_seconds);
    try testing.expectEqual(@as(i64, 999_999_999), fields.nanosecond);

    const text = try time.format(testing.allocator, -1, "%F %T.%N %s", true);
    defer testing.allocator.free(text);
    try testing.expectEqualStrings("1969-12-31 23:59:59.999999999 -1", text);
    const widths = try time.format(testing.allocator, 123_456_789, "%3N %12N", true);
    defer testing.allocator.free(widths);
    try testing.expectEqualStrings("123 123456789000", widths);
}

test "calendar UTC fields and leap day round trip" {
    const epoch = try time.fromCalendar(2000, 2, 29, 12, 34, 56, true, false);
    try testing.expectEqual(@as(i64, 951_827_696_000_000_000), epoch);
    const fields = try time.toCalendar(epoch, true);
    try testing.expectEqual(@as(i64, 2000), fields.year);
    try testing.expectEqual(@as(i64, 2), fields.month);
    try testing.expectEqual(@as(i64, 29), fields.day);
    try testing.expectEqual(@as(i64, 12), fields.hour);
    try testing.expectEqual(@as(i64, 34), fields.minute);
    try testing.expectEqual(@as(i64, 56), fields.second);
    try testing.expectEqual(@as(i64, 2), fields.weekday);
    try testing.expectEqual(@as(i64, 0), fields.offset_seconds);
    try testing.expectEqual(@as(i64, 0), fields.nanosecond);
    const zones = try time.format(testing.allocator, 0, "%q %z %:z %::z %:::z", true);
    defer testing.allocator.free(zones);
    try testing.expectEqualStrings("1 +0000 +00:00 +00:00:00 +00", zones);
    try testing.expect(try time.clockResolution() > 0);
}

test "calendar validation and bounded formats" {
    try testing.expectError(error.InvalidCalendarDate, time.fromCalendar(2023, 2, 29, 0, 0, 0, true, false));
    try testing.expectError(error.TimestampOutOfRange, time.fromCalendar(2500, 1, 1, 0, 0, 0, true, false));
    try testing.expectError(
        error.FormatWidthTooLarge,
        time.format(testing.allocator, 0, "%999999999999999999999Y", true),
    );
    try testing.expectError(
        error.FormatTooLarge,
        time.format(testing.allocator, 0, "%65536Y%65536Y", true),
    );
}

test "format width detail names the first bounded width and specifier" {
    const cases = [_]struct { format: []const u8, want: ?[]const u8 }{
        .{ .format = "%8888888888888s", .want = "format modifier width '8888888888888' is too large for specifier '%s'" },
        .{ .format = "%Y-%70000d", .want = "format modifier width '70000' is too large for specifier '%d'" },
        .{ .format = "%%%70000", .want = "format modifier width '70000' is too large for specifier '%?'" },
        .{ .format = "%99999999999999999999999d", .want = null },
        .{ .format = "%%70000x", .want = null },
    };
    for (cases) |case| {
        const detail = try time.formatWidthMessage(testing.allocator, case.format);
        defer if (detail) |message| testing.allocator.free(message);
        if (case.want) |want| {
            try testing.expectEqualStrings(want, detail orelse return error.TestUnexpectedResult);
        } else try testing.expectEqual(@as(?[]u8, null), detail);
    }
}

test "calendar format flags apply before bounded padding" {
    const epoch = try time.fromCalendar(1999, 6, 1, 0, 0, 0, true, false);
    const flags = try time.format(testing.allocator, epoch, "%10Y-%_5m-%-5d", true);
    defer testing.allocator.free(flags);
    try testing.expectEqualStrings("0000001999-    6-1", flags);
    const sign = try time.format(testing.allocator, epoch, "%+6Y %^#B %02j %0e", true);
    defer testing.allocator.free(sign);
    try testing.expectEqualStrings("+01999 JUNE 152 01", sign);
    const long = try time.format(testing.allocator, epoch, "%300S", true);
    defer testing.allocator.free(long);
    try testing.expectEqual(@as(usize, 300), long.len);
    const zone = try time.format(testing.allocator, epoch, "%#z", true);
    defer testing.allocator.free(zone);
    try testing.expectEqualStrings("+0000", zone);
}

test "epoch milliseconds use the zeit civil calendar" {
    const epoch = try time.formatEpochMsUtc(testing.allocator, 0);
    defer testing.allocator.free(epoch);
    try testing.expectEqualStrings("1970-01-01T00:00:00Z", epoch);
    const leap = try time.formatEpochMsUtc(testing.allocator, 951_782_400_000);
    defer testing.allocator.free(leap);
    try testing.expectEqualStrings("2000-02-29T00:00:00Z", leap);
    const before = try time.formatEpochMsUtc(testing.allocator, -1);
    defer testing.allocator.free(before);
    try testing.expectEqualStrings("1969-12-31T23:59:59Z", before);
}

test "duration compact matches XSH widths" {
    const cases = [_]struct { seconds: i64, want: []const u8 }{
        .{ .seconds = -1, .want = "    0:00" },
        .{ .seconds = 0, .want = "    0:00" },
        .{ .seconds = 69, .want = "    1:09" },
        .{ .seconds = 8_100, .want = "   2h15m" },
        .{ .seconds = 90_240, .want = "  1d01h" },
    };
    for (cases) |case| {
        const text = try time.durationCompact(testing.allocator, case.seconds);
        defer testing.allocator.free(text);
        try testing.expectEqualStrings(case.want, text);
    }
}

test "allocation failure during formatting leaves no allocation behind" {
    var index: usize = 0;
    while (index < 8) : (index += 1) {
        var failing = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = index });
        const result = time.format(failing.allocator(), 0, "%F %T.%N %s", true);
        if (result) |text| testing.allocator.free(text) else |err| {
            try testing.expectEqual(error.OutOfMemory, err);
        }
        try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
    }
}

test "zeit UTC fields agree with the host UTC adapter" {
    for ([_]i64{ -1, 0, 951_782_400_000_000_000, 1_700_000_000_000_000_000 }) |epoch_ns| {
        const reference = time.utcCalendar(epoch_ns);
        const observed = try time.toCalendar(epoch_ns, true);
        try testing.expectEqual(reference.year, observed.year);
        try testing.expectEqual(reference.month, observed.month);
        try testing.expectEqual(reference.day, observed.day);
        try testing.expectEqual(reference.hour, observed.hour);
        try testing.expectEqual(reference.minute, observed.minute);
        try testing.expectEqual(reference.second, observed.second);
        try testing.expectEqual(reference.weekday, observed.weekday);
        try testing.expectEqual(@as(i64, 0), observed.offset_seconds);
        try testing.expectEqual(reference.nanosecond, observed.nanosecond);
    }
}
