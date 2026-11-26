//! Platform long-double parsing and formatting adapter. The C helper keeps the
//! host's `long double` ABI inside C, so Zig never receives a rounded `f64`.
const std = @import("std");

extern "c" fn datetime_long_double(
    input: [*:0]const u8,
    conversion: u8,
    precision: c_int,
    alternate: c_int,
    output: ?[*]u8,
    capacity: usize,
    consumed: *usize,
    range_error: *c_int,
    key: ?[*]u8,
) c_int;
extern "c" fn datetime_long_double_precision() c_int;

pub const NumericError = error{
    InvalidConversion,
    InvalidPrecision,
    OutputUnstable,
    KeyTooLong,
    HostFailure,
} || std.mem.Allocator.Error;

const key_capacity: usize = 162;

pub const Parsed = struct {
    consumed: usize,
    range_error: bool,
    order_key: []u8,

    pub fn deinit(self: *Parsed, alloc: std.mem.Allocator) void {
        alloc.free(self.order_key);
        self.* = undefined;
    }
};

pub const Formatted = struct {
    consumed: usize,
    range_error: bool,
    text: []u8,

    pub fn deinit(self: *Formatted, alloc: std.mem.Allocator) void {
        alloc.free(self.text);
        self.* = undefined;
    }
};

pub fn precision() i64 {
    return datetime_long_double_precision();
}

fn input(alloc: std.mem.Allocator, text: []const u8) NumericError![:0]u8 {
    return alloc.dupeSentinel(u8, text, 0);
}

/// Returns an order key copied into `alloc`. Call `Parsed.deinit` with the same
/// allocator. Input bytes are NUL-terminated in a temporary copy.
pub fn parse(alloc: std.mem.Allocator, text: []const u8) NumericError!Parsed {
    const converted = try input(alloc, text);
    defer alloc.free(converted);
    var key_buffer: [key_capacity]u8 = undefined;
    var consumed: usize = 0;
    var range_error: c_int = 0;
    const status = datetime_long_double(converted.ptr, 0, -1, 0, null, 0, &consumed, &range_error, key_buffer[0..].ptr);
    if (status < 0) return error.HostFailure;
    const end = std.mem.indexOfScalar(u8, key_buffer[0..], 0) orelse return error.KeyTooLong;
    return .{
        .consumed = consumed,
        .range_error = range_error != 0,
        .order_key = try alloc.dupe(u8, key_buffer[0..end]),
    };
}

/// Returns formatted text allocated with `alloc`. Call `Formatted.deinit`
/// with the same allocator. The conversion is one of `f`, `F`, `e`, `E`, `g`,
/// `G`, `a` or `A`.
pub fn format(
    alloc: std.mem.Allocator,
    text: []const u8,
    conversion: u8,
    requested_precision: ?i64,
    alternate: bool,
) NumericError!Formatted {
    if (std.mem.indexOfScalar(u8, "fFeEgGaA", conversion) == null or conversion == 0)
        return error.InvalidConversion;
    const precision_value: c_int = if (requested_precision) |value| blk: {
        if (value < 0) return error.InvalidPrecision;
        break :blk std.math.cast(c_int, value) orelse return error.InvalidPrecision;
    } else -1;
    const converted = try input(alloc, text);
    defer alloc.free(converted);

    var consumed_probe: usize = 0;
    var range_probe: c_int = 0;
    const length = datetime_long_double(
        converted.ptr,
        conversion,
        precision_value,
        @intFromBool(alternate),
        null,
        0,
        &consumed_probe,
        &range_probe,
        null,
    );
    if (length < 0) return error.HostFailure;
    const capacity = std.math.add(usize, @as(usize, @intCast(length)), 1) catch
        return error.HostFailure;
    const buffer = try alloc.alloc(u8, capacity);
    errdefer alloc.free(buffer);

    var consumed: usize = 0;
    var range_error: c_int = 0;
    const actual = datetime_long_double(
        converted.ptr,
        conversion,
        precision_value,
        @intFromBool(alternate),
        buffer.ptr,
        capacity,
        &consumed,
        &range_error,
        null,
    );
    if (actual != length) return error.OutputUnstable;
    const formatted = try alloc.dupe(u8, buffer[0..@as(usize, @intCast(length))]);
    alloc.free(buffer);
    return .{
        .consumed = consumed,
        .range_error = range_error != 0,
        .text = formatted,
    };
}
