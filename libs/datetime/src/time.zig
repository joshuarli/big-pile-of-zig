//! XSH-compatible calendar, time-zone and date-format surface.
//!
//! Local time is deliberately delegated to the host C library: XSH's DST and
//! `TZ` behavior comes from `mktime` and `localtime_r`, not from the `zeit`
//! snapshot. `zeit` supplies the pure UTC calendar used by the epoch formatter
//! and the reference check in the tests.
const std = @import("std");
const zeit = @import("zeit.zig");
const host = @import("host.zig");

pub const Calendar = host.Calendar;
pub const Error = host.CalendarError;

const seconds_per_day: i64 = 86_400;

pub fn toCalendar(epoch_ns: i64, utc: bool) Error!Calendar {
    return host.toCalendar(epoch_ns, utc);
}

pub fn toCalendarMillis(epoch_ms: i64, utc: bool) Error!Calendar {
    return host.toCalendarMillis(epoch_ms, utc);
}

pub fn fromCalendar(
    year: i64,
    month: i64,
    day: i64,
    hour: i64,
    minute: i64,
    second: i64,
    utc: bool,
    normalize: bool,
) Error!i64 {
    return host.fromCalendar(year, month, day, hour, minute, second, utc, normalize);
}

/// Returns formatted text allocated with `alloc`; the caller owns and frees it.
pub fn format(alloc: std.mem.Allocator, epoch_ns: i64, fmt: []const u8, utc: bool) Error![]u8 {
    return host.format(alloc, epoch_ns, fmt, utc);
}

pub fn formatMillis(alloc: std.mem.Allocator, epoch_ms: i64, fmt: []const u8, utc: bool) Error![]u8 {
    return host.formatMillis(alloc, epoch_ms, fmt, utc);
}

/// Returns the pinned diagnostic for a width above the format bound.
pub fn formatWidthMessage(alloc: std.mem.Allocator, fmt: []const u8) std.mem.Allocator.Error!?[]u8 {
    return host.formatWidthMessage(alloc, fmt);
}

pub fn clockResolution() Error!i64 {
    return host.clockResolution();
}

/// Sets the process `TZ` for host calendar calls. The caller owns `alloc` and
/// passes the same allocator used for other results in the thread.
pub fn setTimeZone(alloc: std.mem.Allocator, name: []const u8) Error!void {
    return host.setTimeZone(alloc, name);
}

/// Best-effort restoration of the host's default zone; see `host.unsetTimeZone`.
pub fn unsetTimeZone() void {
    host.unsetTimeZone();
}

/// Civil date from the `zeit` reference, for the UTC fields of an instant.
pub fn utcCalendar(epoch_ns: i64) Calendar {
    const seconds = @divFloor(epoch_ns, host.nanos_per_second);
    const days = @divFloor(seconds, seconds_per_day);
    const date = zeit.civilFromDays(@intCast(days));
    const second_of_day = @mod(seconds, seconds_per_day);
    return .{
        .year = date.year,
        .month = @intFromEnum(date.month),
        .day = date.day,
        .hour = @intCast(@divTrunc(second_of_day, 3600)),
        .minute = @intCast(@mod(@divTrunc(second_of_day, 60), 60)),
        .second = @intCast(@mod(second_of_day, 60)),
        .weekday = @intFromEnum(zeit.weekdayFromDays(@intCast(days))),
        .offset_seconds = 0,
        .nanosecond = @mod(epoch_ns, host.nanos_per_second),
    };
}

/// Returns an ISO-8601 UTC string allocated with `alloc`; the caller frees it.
pub fn formatEpochMsUtc(alloc: std.mem.Allocator, epoch_ms: i64) Error![]u8 {
    const epoch_ns = std.math.mul(i64, epoch_ms, std.time.ns_per_ms) catch
        return error.TimestampOutOfRange;
    const days = @divFloor(@divFloor(epoch_ns, host.nanos_per_second), seconds_per_day);
    _ = std.math.cast(i32, days) orelse return error.TimestampOutOfRange;
    const fields = utcCalendar(epoch_ns);
    const year = try host.paddedDecimal(alloc, fields.year, 4, '0');
    defer alloc.free(year);
    const month = try host.paddedDecimal(alloc, fields.month, 2, '0');
    defer alloc.free(month);
    const day = try host.paddedDecimal(alloc, fields.day, 2, '0');
    defer alloc.free(day);
    const hour = try host.paddedDecimal(alloc, fields.hour, 2, '0');
    defer alloc.free(hour);
    const minute = try host.paddedDecimal(alloc, fields.minute, 2, '0');
    defer alloc.free(minute);
    const second = try host.paddedDecimal(alloc, fields.second, 2, '0');
    defer alloc.free(second);
    return std.fmt.allocPrint(alloc, "{s}-{s}-{s}T{s}:{s}:{s}Z", .{ year, month, day, hour, minute, second });
}

/// Returns fixed-width duration text allocated with `alloc`; the caller frees it.
pub fn durationCompact(alloc: std.mem.Allocator, seconds: i64) Error![]u8 {
    var rest = @max(seconds, 0);
    const second = @mod(rest, 60);
    rest = @divTrunc(rest, 60);
    const minute = @mod(rest, 60);
    rest = @divTrunc(rest, 60);
    const hour = @mod(rest, 24);
    const day = @divTrunc(rest, 24);
    if (day > 0) {
        const days = try host.paddedDecimal(alloc, day, 3, ' ');
        defer alloc.free(days);
        const hours = try host.paddedDecimal(alloc, hour, 2, '0');
        defer alloc.free(hours);
        return std.fmt.allocPrint(alloc, "{s}d{s}h", .{ days, hours });
    }
    if (hour > 0) {
        const hours = try host.paddedDecimal(alloc, hour, 2, ' ');
        defer alloc.free(hours);
        const minutes = try host.paddedDecimal(alloc, minute, 2, '0');
        defer alloc.free(minutes);
        return std.fmt.allocPrint(alloc, "  {s}h{s}m", .{ hours, minutes });
    }
    const minutes = try host.paddedDecimal(alloc, minute, 2, ' ');
    defer alloc.free(minutes);
    const seconds_text = try host.paddedDecimal(alloc, second, 2, '0');
    defer alloc.free(seconds_text);
    return std.fmt.allocPrint(alloc, "   {s}:{s}", .{ minutes, seconds_text });
}
