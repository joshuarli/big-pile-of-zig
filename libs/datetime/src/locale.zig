//! Locale metadata adapter. Queries copy host or projected metadata into
//! caller-owned memory without changing the process or thread locale.
const std = @import("std");
const builtin = @import("builtin");
const c = @import("host_c");
const musl = @import("locale_musl.zig");

pub const LocaleError = error{
    InvalidName,
    Unavailable,
} || std.mem.Allocator.Error;

pub const NumericInfo = struct {
    decimal_point: []u8,
    thousands_separator: []u8,

    pub fn deinit(self: *NumericInfo, alloc: std.mem.Allocator) void {
        alloc.free(self.decimal_point);
        alloc.free(self.thousands_separator);
        self.* = undefined;
    }
};

pub const TimeInfo = struct {
    abbreviated_months: [12][]u8,

    pub fn deinit(self: *TimeInfo, alloc: std.mem.Allocator) void {
        for (&self.abbreviated_months) |month| alloc.free(month);
        self.* = undefined;
    }
};

fn validate(name: []const u8) LocaleError!void {
    if (name.len == 0 or std.mem.indexOfScalar(u8, name, 0) != null) return error.InvalidName;
}

fn open(alloc: std.mem.Allocator, name: []const u8, mask: c_int) LocaleError!c.locale_t {
    const converted = try alloc.dupeSentinel(u8, name, 0);
    defer alloc.free(converted);
    const handle = c.newlocale(mask, converted.ptr, null);
    if (handle == null) return error.Unavailable;
    return handle.?;
}

fn metadata(alloc: std.mem.Allocator, handle: c.locale_t, item: c.nl_item) LocaleError![]u8 {
    const pointer = c.nl_langinfo_l(item, handle);
    if (pointer == null) return error.Unavailable;
    return alloc.dupe(u8, std.mem.span(pointer));
}

/// Returns byte strings copied from the host locale into `alloc`. Call
/// `NumericInfo.deinit` with the same allocator.
pub fn numericInfo(alloc: std.mem.Allocator, name: []const u8) LocaleError!NumericInfo {
    try validate(name);
    if (builtin.abi.isMusl()) {
        const data = musl.get(name) orelse return error.Unavailable;
        const decimal = try alloc.dupe(u8, data.decimal_point);
        errdefer alloc.free(decimal);
        return .{ .decimal_point = decimal, .thousands_separator = try alloc.dupe(u8, data.thousands_separator) };
    }
    const handle = try open(alloc, name, c.LC_NUMERIC_MASK);
    defer _ = c.freelocale(handle);
    const decimal = try metadata(alloc, handle, c.RADIXCHAR);
    errdefer alloc.free(decimal);
    return .{
        .decimal_point = decimal,
        .thousands_separator = try metadata(alloc, handle, c.THOUSEP),
    };
}

/// Returns twelve month names copied from the host locale into `alloc`. Call
/// `TimeInfo.deinit` with the same allocator.
pub fn timeInfo(alloc: std.mem.Allocator, name: []const u8) LocaleError!TimeInfo {
    try validate(name);
    if (builtin.abi.isMusl()) {
        const data = musl.get(name) orelse return error.Unavailable;
        var months: [12][]u8 = undefined;
        var count: usize = 0;
        errdefer for (months[0..count]) |month| alloc.free(month);
        for (data.abbreviated_months, &months) |month, *target| {
            target.* = try alloc.dupe(u8, month);
            count += 1;
        }
        return .{ .abbreviated_months = months };
    }
    const handle = try open(alloc, name, c.LC_TIME_MASK);
    defer _ = c.freelocale(handle);
    const items = [_]c.nl_item{
        c.ABMON_1, c.ABMON_2, c.ABMON_3, c.ABMON_4, c.ABMON_5, c.ABMON_6,
        c.ABMON_7, c.ABMON_8, c.ABMON_9, c.ABMON_10, c.ABMON_11, c.ABMON_12,
    };
    var months: [12][]u8 = undefined;
    var count: usize = 0;
    errdefer for (months[0..count]) |month| alloc.free(month);
    for (items, 0..) |item, index| {
        months[index] = try metadata(alloc, handle, item);
        count += 1;
    }
    return .{ .abbreviated_months = months };
}
