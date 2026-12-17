//! Host calendar and locale adapters. These call the platform C library
//! directly so XSH's `TZ`, `mktime` and `strftime` behavior is preserved; the
//! pure-Zig calendar reference lives in `time.zig` on top of `zeit`.
const std = @import("std");
const c = @import("host_c");

pub const nanos_per_second: i64 = 1_000_000_000;
pub const format_limit: usize = 65_536;

pub const Calendar = struct {
    year: i64,
    month: i64,
    day: i64,
    hour: i64,
    minute: i64,
    second: i64,
    weekday: i64,
    offset_seconds: i64,
    nanosecond: i64,
};

pub const CalendarError = error{
    InvalidCalendarDate,
    TimestampOutOfRange,
    YearOutOfRange,
    FormatTooLarge,
    FormatContainsNul,
    FormatWidthTooLarge,
    FormatNotRepresentable,
    TimeZoneUnavailable,
} || std.mem.Allocator.Error;

fn secondsOf(epoch_ns: i64) i64 {
    return @divFloor(epoch_ns, nanos_per_second);
}

fn calendarTmSeconds(seconds_value: i64, utc: bool) CalendarError!c.tm {
    const seconds = std.math.cast(c.time_t, seconds_value) orelse
        return error.TimestampOutOfRange;
    var result: c.tm = std.mem.zeroes(c.tm);
    const pointer = if (utc) c.gmtime_r(&seconds, &result) else c.localtime_r(&seconds, &result);
    if (pointer == null) return error.TimestampOutOfRange;
    return result;
}

fn calendarParts(seconds_value: i64, nanoseconds: i64, utc: bool) CalendarError!Calendar {
    const tm = try calendarTmSeconds(seconds_value, utc);
    return .{
        .year = @as(i64, tm.tm_year) + 1900,
        .month = @as(i64, tm.tm_mon) + 1,
        .day = tm.tm_mday,
        .hour = tm.tm_hour,
        .minute = tm.tm_min,
        .second = tm.tm_sec,
        .weekday = tm.tm_wday,
        .offset_seconds = @intCast(tm.tm_gmtoff),
        .nanosecond = nanoseconds,
    };
}

pub fn toCalendar(epoch_ns: i64, utc: bool) CalendarError!Calendar {
    return calendarParts(secondsOf(epoch_ns), @mod(epoch_ns, nanos_per_second), utc);
}

pub fn toCalendarMillis(epoch_ms: i64, utc: bool) CalendarError!Calendar {
    return calendarParts(@divFloor(epoch_ms, 1000), @mod(epoch_ms, 1000) * 1_000_000, utc);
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
) CalendarError!i64 {
    if (month < 1 or month > 12 or day < 1 or day > 31) return error.InvalidCalendarDate;
    if (hour < 0 or hour > 23 or minute < 0 or minute > 59 or second < 0 or second > 59)
        return error.InvalidCalendarDate;

    const tm_year = std.math.sub(i64, year, 1900) catch return error.YearOutOfRange;
    var input: c.tm = std.mem.zeroes(c.tm);
    input.tm_year = std.math.cast(c_int, tm_year) orelse return error.YearOutOfRange;
    input.tm_mon = @intCast(month - 1);
    input.tm_mday = @intCast(day);
    input.tm_hour = @intCast(hour);
    input.tm_min = @intCast(minute);
    input.tm_sec = @intCast(second);
    input.tm_isdst = -1;

    const seconds: i64 = if (utc) c.timegm(&input) else c.mktime(&input);
    const back = try calendarTmSeconds(seconds, utc);

    const valid = if (normalize)
        back.tm_year == input.tm_year and back.tm_mon == input.tm_mon and
            back.tm_mday == input.tm_mday and back.tm_hour == input.tm_hour and
            back.tm_min == input.tm_min and back.tm_sec == input.tm_sec
    else
        @as(i64, back.tm_year) + 1900 == year and @as(i64, back.tm_mon) + 1 == month and
            back.tm_mday == day and back.tm_hour == hour and
            back.tm_min == minute and back.tm_sec == second;
    if (!valid) return error.InvalidCalendarDate;
    return std.math.mul(i64, seconds, nanos_per_second) catch return error.TimestampOutOfRange;
}

fn strftimePiece(alloc: std.mem.Allocator, tm: *const c.tm, directive: []const u8) CalendarError![]u8 {
    const converted = try alloc.dupeSentinel(u8, directive, 0);
    defer alloc.free(converted);
    const buffer = try alloc.alloc(u8, format_limit + 1);
    defer alloc.free(buffer);
    const count = c.strftime(buffer.ptr, buffer.len, converted.ptr, tm);
    if (count == 0) {
        if (std.mem.endsWith(u8, directive, "Z")) return alloc.dupe(u8, "");
        return error.FormatNotRepresentable;
    }
    return alloc.dupe(u8, buffer[0..count]);
}

fn codepointLength(rest: []const u8) usize {
    if (rest.len == 0) return 0;
    return std.unicode.utf8ByteSequenceLength(rest[0]) catch 1;
}

pub fn format(alloc: std.mem.Allocator, epoch_ns: i64, fmt: []const u8, utc: bool) CalendarError![]u8 {
    return formatParts(alloc, secondsOf(epoch_ns), @mod(epoch_ns, nanos_per_second), fmt, utc);
}

pub fn formatMillis(alloc: std.mem.Allocator, epoch_ms: i64, fmt: []const u8, utc: bool) CalendarError![]u8 {
    return formatParts(alloc, @divFloor(epoch_ms, 1000), @mod(epoch_ms, 1000) * 1_000_000, fmt, utc);
}

/// Returns the pinned diagnostic for the first width above `format_limit`.
pub fn formatWidthMessage(alloc: std.mem.Allocator, fmt: []const u8) std.mem.Allocator.Error!?[]u8 {
    var index: usize = 0;
    while (index < fmt.len) {
        if (fmt[index] != '%') {
            index += @max(codepointLength(fmt[index..]), 1);
            continue;
        }
        index += 1;
        while (index < fmt.len and std.mem.indexOfScalar(u8, "_-0^#+", fmt[index]) != null) index += 1;
        const width_start = index;
        while (index < fmt.len and std.ascii.isDigit(fmt[index])) index += 1;
        const width = fmt[width_start..index];
        if (width.len != 0) {
            const value = std.fmt.parseInt(usize, width, 10) catch return null;
            if (value > format_limit) {
                const specifier = if (index < fmt.len) fmt[index..@min(index + codepointLength(fmt[index..]), fmt.len)] else "?";
                const message = try std.fmt.allocPrint(alloc, "format modifier width '{s}' is too large for specifier '%{s}'", .{ width, specifier });
                return message;
            }
        }
        while (index < fmt.len and fmt[index] == ':') index += 1;
        if (index >= fmt.len) break;
        const spec_start = index;
        const spec_end = @min(index + codepointLength(fmt[index..]), fmt.len);
        index = spec_end;
        if ((std.mem.eql(u8, fmt[spec_start..spec_end], "E") or std.mem.eql(u8, fmt[spec_start..spec_end], "O")) and index < fmt.len) {
            index = @min(index + codepointLength(fmt[index..]), fmt.len);
        }
    }
    return null;
}

fn formatParts(alloc: std.mem.Allocator, seconds: i64, nanoseconds: i64, fmt: []const u8, utc: bool) CalendarError![]u8 {
    if (fmt.len > format_limit) return error.FormatTooLarge;
    if (std.mem.indexOfScalar(u8, fmt, 0) != null) return error.FormatContainsNul;

    var tm = try calendarTmSeconds(seconds, utc);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);

    var index: usize = 0;
    while (index < fmt.len) {
        const start = index;
        if (fmt[index] != '%') {
            const length = codepointLength(fmt[index..]);
            const end = @min(index + length, fmt.len);
            try out.appendSlice(alloc, fmt[index..end]);
            index = end;
            continue;
        }
        index += 1;

        var flags: std.ArrayList(u8) = .empty;
        defer flags.deinit(alloc);
        while (index < fmt.len and std.mem.indexOfScalar(u8, "_-0^#+", fmt[index]) != null) : (index += 1) {
            try flags.append(alloc, fmt[index]);
        }

        var width_digits: std.ArrayList(u8) = .empty;
        defer width_digits.deinit(alloc);
        while (index < fmt.len and std.ascii.isDigit(fmt[index])) : (index += 1) {
            try width_digits.append(alloc, fmt[index]);
        }
        const requested: ?usize = if (width_digits.items.len == 0) null else blk: {
            const value = std.fmt.parseInt(usize, width_digits.items, 10) catch
                return error.FormatWidthTooLarge;
            if (value > format_limit) return error.FormatWidthTooLarge;
            break :blk value;
        };

        var colons: usize = 0;
        while (index < fmt.len and fmt[index] == ':') : (index += 1) colons += 1;
        if (index >= fmt.len) {
            try out.appendSlice(alloc, fmt[start..]);
            break;
        }
        const spec_start = index;
        const spec_length = codepointLength(fmt[index..]);
        const spec_end = @min(index + spec_length, fmt.len);
        var spec = fmt[spec_start..spec_end];
        index = spec_end;
        var consumed_end = spec_end;
        if ((std.mem.eql(u8, spec, "E") or std.mem.eql(u8, spec, "O")) and index < fmt.len) {
            const next_length = codepointLength(fmt[index..]);
            consumed_end = @min(index + next_length, fmt.len);
            spec = fmt[index..consumed_end];
            index = consumed_end;
        }

        var piece: []u8 = undefined;
        if (std.mem.eql(u8, spec, "N") and colons == 0) {
            const digits = try paddedDecimal(alloc, nanoseconds, 9, '0');
            defer alloc.free(digits);
            const count = requested orelse 9;
            piece = try alloc.alloc(u8, count);
            errdefer alloc.free(piece);
            const kept = @min(count, digits.len);
            @memcpy(piece[0..kept], digits[0..kept]);
            @memset(piece[kept..], '0');
        } else if (std.mem.eql(u8, spec, "s") and colons == 0) {
            piece = try std.fmt.allocPrint(alloc, "{d}", .{seconds});
        } else if (std.mem.eql(u8, spec, "q") and colons == 0) {
            piece = try std.fmt.allocPrint(alloc, "{d}", .{@divTrunc(tm.tm_mon, 3) + 1});
        } else if (std.mem.eql(u8, spec, "z") and colons == 0) {
            const offset = tm.tm_gmtoff;
            const sign: u8 = if (offset < 0) '-' else '+';
            const magnitude: i64 = if (offset < 0) -offset else offset;
            const hours = try paddedDecimal(alloc, @divTrunc(magnitude, 3600), 2, '0');
            defer alloc.free(hours);
            const minutes = try paddedDecimal(alloc, @mod(@divTrunc(magnitude, 60), 60), 2, '0');
            defer alloc.free(minutes);
            piece = try std.fmt.allocPrint(alloc, "{c}{s}{s}", .{ sign, hours, minutes });
        } else if (std.mem.eql(u8, spec, "z") and colons >= 1 and colons <= 3) {
            const offset = tm.tm_gmtoff;
            const sign: u8 = if (offset < 0) '-' else '+';
            const magnitude: i64 = if (offset < 0) -offset else offset;
            const hours = try paddedDecimal(alloc, @divTrunc(magnitude, 3600), 2, '0');
            defer alloc.free(hours);
            const minutes = try paddedDecimal(alloc, @mod(@divTrunc(magnitude, 60), 60), 2, '0');
            defer alloc.free(minutes);
            const seconds_part = try paddedDecimal(alloc, @mod(magnitude, 60), 2, '0');
            defer alloc.free(seconds_part);
            if (colons == 1) {
                piece = try std.fmt.allocPrint(alloc, "{c}{s}:{s}", .{ sign, hours, minutes });
            } else if (colons == 2 or @mod(magnitude, 60) != 0) {
                piece = try std.fmt.allocPrint(alloc, "{c}{s}:{s}:{s}", .{ sign, hours, minutes, seconds_part });
            } else if (@mod(magnitude, 3600) != 0) {
                piece = try std.fmt.allocPrint(alloc, "{c}{s}:{s}", .{ sign, hours, minutes });
            } else {
                piece = try std.fmt.allocPrint(alloc, "{c}{s}", .{ sign, hours });
            }
        } else if (colons >= 1) {
            piece = try alloc.dupe(u8, fmt[start..consumed_end]);
        } else if (spec.len != 1 or std.mem.indexOfScalar(u8, "aAbBcCdDeFgGhHIjklmMnpPrRStTuUVwWxXyYzZ%+", spec[0]) == null) {
            piece = try alloc.dupe(u8, fmt[start..consumed_end]);
        } else if (std.mem.eql(u8, spec, "P")) {
            const upper = try strftimePiece(alloc, &tm, "%p");
            defer alloc.free(upper);
            piece = try alloc.alloc(u8, upper.len);
            for (upper, 0..) |byte, i| piece[i] = std.ascii.toLower(byte);
        } else if (std.mem.eql(u8, spec, "k")) {
            piece = try paddedDecimal(alloc, tm.tm_hour, 2, ' ');
        } else if (std.mem.eql(u8, spec, "l")) {
            piece = try paddedDecimal(alloc, @mod(tm.tm_hour + 11, 12) + 1, 2, ' ');
        } else {
            const directive = try std.fmt.allocPrint(alloc, "%{s}", .{spec});
            defer alloc.free(directive);
            piece = try strftimePiece(alloc, &tm, directive);
        }
        defer alloc.free(piece);

        if (std.mem.indexOfScalar(u8, flags.items, '^') != null) {
            for (piece) |*byte| byte.* = std.ascii.toUpper(byte.*);
        } else if (std.mem.indexOfScalar(u8, flags.items, '#') != null) {
            const lower = spec.len == 1 and (spec[0] == 'p' or spec[0] == 'P' or spec[0] == 'Z');
            for (piece) |*byte| byte.* = if (lower) std.ascii.toLower(byte.*) else std.ascii.toUpper(byte.*);
        }

        if (!std.mem.eql(u8, spec, "N") and colons == 0) {
            const numeric = spec.len == 1 and std.mem.indexOfScalar(u8, "CdeGgHIkjlmMSuUVwWyYs q", spec[0]) != null;
            var padding: ?u8 = null;
            var i = flags.items.len;
            while (i > 0) {
                i -= 1;
                if (std.mem.indexOfScalar(u8, "_-0+", flags.items[i]) != null) {
                    padding = flags.items[i];
                    break;
                }
            }
            const default_width = piece.len;
            if (numeric and (padding != null or requested != null)) {
                const negative = piece.len > 0 and piece[0] == '-';
                var first: usize = 0;
                while (first < piece.len and (piece[first] == ' ' or piece[first] == '0' or piece[first] == '-')) : (first += 1) {}
                const digits = if (first == piece.len) "0" else piece[first..];
                const trimmed = try alloc.alloc(u8, digits.len + @intFromBool(negative));
                var at: usize = 0;
                if (negative) {
                    trimmed[0] = '-';
                    at = 1;
                }
                @memcpy(trimmed[at..], digits);
                alloc.free(piece);
                piece = trimmed;
            }
            if (padding == null or padding.? != '-') {
                const width = requested orelse default_width;
                const force_sign = padding != null and padding.? == '+' and spec.len == 1 and
                    (spec[0] == 'Y' or spec[0] == 'G') and requested != null and requested.? > 4 and
                    (piece.len == 0 or (piece[0] != '-' and piece[0] != '+'));
                if (force_sign) {
                    const signed = try alloc.alloc(u8, piece.len + 1);
                    signed[0] = '+';
                    @memcpy(signed[1..], piece);
                    alloc.free(piece);
                    piece = signed;
                }
                const pad: u8 = if ((padding != null and padding.? == '_') or
                    (padding == null and ((spec.len == 1 and (spec[0] == 'e' or spec[0] == 'k' or spec[0] == 'l')) or !numeric))) ' ' else '0';
                const padded = try alloc.alloc(u8, @max(width, piece.len));
                errdefer alloc.free(padded);
                try appendPadTo(padded, piece, width, pad);
                alloc.free(piece);
                piece = padded;
            }
        }
        if (out.items.len + piece.len > format_limit) return error.FormatTooLarge;
        try out.appendSlice(alloc, piece);
    }
    return out.toOwnedSlice(alloc);
}

fn appendPadTo(target: []u8, piece: []const u8, width: usize, pad: u8) !void {
    if (piece.len >= width) {
        @memcpy(target[0..piece.len], piece);
        return;
    }
    const fill = width - piece.len;
    if (pad == '0' and piece.len > 0 and (piece[0] == '+' or piece[0] == '-')) {
        target[0] = piece[0];
        @memset(target[1 .. 1 + fill], pad);
        @memcpy(target[1 + fill ..], piece[1..]);
        return;
    }
    @memset(target[0..fill], pad);
    @memcpy(target[fill..], piece);
}

pub fn paddedDecimal(alloc: std.mem.Allocator, value: i64, width: usize, pad: u8) CalendarError![]u8 {
    const digits = try std.fmt.allocPrint(alloc, "{d}", .{value});
    defer alloc.free(digits);
    const result = try alloc.alloc(u8, @max(width, digits.len));
    errdefer alloc.free(result);
    try appendPadTo(result, digits, width, pad);
    return result;
}

const HostTimespec = extern struct {
    tv_sec: c_long,
    tv_nsec: c_long,
};
extern "c" fn clock_getres(clock_id: c_int, resolution: *HostTimespec) c_int;

pub fn clockResolution() CalendarError!i64 {
    var resolution: HostTimespec = std.mem.zeroes(HostTimespec);
    if (clock_getres(c.CLOCK_REALTIME, &resolution) != 0) return error.TimestampOutOfRange;
    const seconds = std.math.mul(i64, resolution.tv_sec, nanos_per_second) catch
        return error.TimestampOutOfRange;
    return std.math.add(i64, seconds, resolution.tv_nsec) catch return error.TimestampOutOfRange;
}

/// Sets the process `TZ` and refreshes the host's calendar tables. `name` is
/// copied into a NUL-terminated buffer owned by `alloc`, which may be freed on
/// return. The caller restores the previous zone explicitly.
pub fn setTimeZone(alloc: std.mem.Allocator, name: []const u8) CalendarError!void {
    const converted = try alloc.dupeSentinel(u8, name, 0);
    defer alloc.free(converted);
    if (c.setenv("TZ", converted.ptr, 1) != 0) return error.TimeZoneUnavailable;
    c.tzset();
}

/// Best-effort cleanup: a failure to clear `TZ` leaves the last explicit zone
/// active, and the caller is not told because there is no recovery action.
pub fn unsetTimeZone() void {
    _ = c.unsetenv("TZ");
    c.tzset();
}
