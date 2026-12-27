//! Assertions for the host-specific behavior recorded in README.md.
const std = @import("std");
const datetime = @import("datetime");
const builtin = @import("builtin");
const testing = std.testing;

fn expectedPrecision() ?i64 {
    if (builtin.os.tag == .macos and builtin.cpu.arch == .aarch64) return 53;
    if (builtin.os.tag == .macos and builtin.cpu.arch == .x86_64) return 64;
    if (builtin.os.tag == .linux and builtin.cpu.arch == .aarch64) return 113;
    if (builtin.os.tag == .linux and builtin.cpu.arch == .x86_64) return 64;
    return null;
}

test "long double precision depends on the target long double ABI" {
    const precision = datetime.numeric.precision();
    try testing.expect(precision > 0);
    if (expectedPrecision()) |want| try testing.expectEqual(want, precision);

    var one_key = try datetime.numeric.parse(testing.allocator, "1");
    defer one_key.deinit(testing.allocator);
    var fine_key = try datetime.numeric.parse(testing.allocator, "1.000000000000000001");
    defer fine_key.deinit(testing.allocator);
    const resolved = std.mem.order(u8, one_key.order_key, fine_key.order_key);
    try testing.expect(if (precision > 53) resolved == .lt else resolved == .eq);

    if (precision == 64) {
        var text = try datetime.numeric.format(testing.allocator, "0.1", 'f', 30, false);
        defer text.deinit(testing.allocator);
        try testing.expectEqualStrings("0.100000000000000000001355252716", text.text);
        var rounded = try datetime.numeric.format(testing.allocator, "0.9999995", 'f', null, false);
        defer rounded.deinit(testing.allocator);
        try testing.expectEqualStrings("0.999999", rounded.text);
    }
}

test "C and POSIX locale metadata is byte-identical on every host" {
    for ([_][]const u8{ "C", "POSIX" }) |name| {
        var numeric = try datetime.locale.numericInfo(testing.allocator, name);
        defer numeric.deinit(testing.allocator);
        try testing.expectEqualStrings(".", numeric.decimal_point);
        try testing.expectEqualStrings("", numeric.thousands_separator);
        var info = try datetime.locale.timeInfo(testing.allocator, name);
        defer info.deinit(testing.allocator);
        const want = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };
        for (want, info.abbreviated_months) |expected, actual| try testing.expectEqualStrings(expected, actual);
    }
    try testing.expectError(error.InvalidName, datetime.locale.numericInfo(testing.allocator, ""));
    try testing.expectError(error.InvalidName, datetime.locale.timeInfo(testing.allocator, "C\x00suffix"));
    try testing.expectError(error.Unavailable, datetime.locale.numericInfo(testing.allocator, "xsh_nonexistent_locale.UTF-8"));
}

test "French locale metadata differs between glibc Linux, musl Linux and macOS" {
    var numeric = datetime.locale.numericInfo(testing.allocator, "fr_FR.UTF-8") catch |err| switch (err) {
        error.Unavailable => {
            try testing.expect(builtin.os.tag == .linux and !builtin.abi.isMusl());
            return;
        },
        else => return err,
    };
    defer numeric.deinit(testing.allocator);
    try testing.expectEqualStrings(",", numeric.decimal_point);
    try testing.expectEqualStrings("\xe2\x80\xaf", numeric.thousands_separator);
    var info = try datetime.locale.timeInfo(testing.allocator, "fr_FR.UTF-8");
    defer info.deinit(testing.allocator);
    try testing.expectEqualStrings("f\xc3\xa9vr.", info.abbreviated_months[1]);

    if (builtin.os.tag == .macos) {
        try testing.expectError(error.Unavailable, datetime.locale.numericInfo(testing.allocator, "fr_FR.ISO-8859-1"));
    } else if (builtin.os.tag == .linux) {
        var iso = try datetime.locale.numericInfo(testing.allocator, "fr_FR.ISO-8859-1");
        defer iso.deinit(testing.allocator);
        try testing.expectEqualStrings("\xa0", iso.thousands_separator);
        var iso_info = try datetime.locale.timeInfo(testing.allocator, "fr_FR.iso8859-1");
        defer iso_info.deinit(testing.allocator);
        try testing.expectEqualStrings("f\xe9vr.", iso_info.abbreviated_months[1]);
    }
}

test "musl projects the pinned locale months without falling back to C" {
    if (!builtin.abi.isMusl()) return error.SkipZigTest;
    const alloc = testing.allocator;
    var french = try datetime.locale.timeInfo(alloc, "fr_FR.UTF8");
    defer french.deinit(alloc);
    var hungarian = try datetime.locale.timeInfo(alloc, "hu_HU.UTF-8");
    defer hungarian.deinit(alloc);
    var japanese = try datetime.locale.timeInfo(alloc, "ja_JP.UTF-8");
    defer japanese.deinit(alloc);
    try testing.expectEqualStrings("avril", french.abbreviated_months[3]);
    try testing.expectEqualStrings("márc", hungarian.abbreviated_months[2]);
    try testing.expectEqualStrings("11月", japanese.abbreviated_months[10]);
    try testing.expectError(error.Unavailable, datetime.locale.timeInfo(alloc, "no_SUCH.locale"));
}

test "numbers and locales free what they took when memory runs out" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(gpa: std.mem.Allocator) !void {
            var parsed = try datetime.numeric.parse(gpa, "1.5");
            parsed.deinit(gpa);
            var formatted = try datetime.numeric.format(gpa, "1.5", 'f', 2, false);
            formatted.deinit(gpa);
            var numbers = try datetime.locale.numericInfo(gpa, "C");
            numbers.deinit(gpa);
            var months = try datetime.locale.timeInfo(gpa, "C");
            months.deinit(gpa);
        }
    }.run, .{});
}
