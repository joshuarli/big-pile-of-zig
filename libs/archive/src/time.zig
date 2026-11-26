const std = @import("std");
const Io = std.Io;

const windows_epoch_ns: i96 = -11_644_473_600 * std.time.ns_per_s;

pub fn fromSeconds(s: i64) Io.Timestamp {
    return .{ .nanoseconds = @as(i96, s) * std.time.ns_per_s };
}

pub fn wholeSeconds(t: Io.Timestamp) i96 {
    return @divFloor(t.nanoseconds, std.time.ns_per_s);
}

pub fn isWhole(t: Io.Timestamp) bool {
    return @rem(t.nanoseconds, std.time.ns_per_s) == 0;
}

pub fn fromFiletime(ticks: u64) Io.Timestamp {
    return .{ .nanoseconds = windows_epoch_ns + @as(i96, ticks) * 100 };
}

pub const Parts = struct { negative: bool, whole: u96, nanos: u96 };

pub fn fromParts(negative: bool, whole: i64, nanos: u32) Io.Timestamp {
    const magnitude = @as(i96, whole) * std.time.ns_per_s + nanos;
    return .{ .nanoseconds = if (negative) -magnitude else magnitude };
}

pub fn parts(t: Io.Timestamp) Parts {
    const negative = t.nanoseconds < 0;
    const magnitude: u96 = if (t.nanoseconds == std.math.minInt(i96))
        @as(u96, std.math.maxInt(i96)) + 1
    else
        @intCast(@abs(t.nanoseconds));
    return .{
        .negative = negative,
        .whole = magnitude / std.time.ns_per_s,
        .nanos = magnitude % std.time.ns_per_s,
    };
}

test "FILETIME's zero is 1601, its tick 100 ns" {
    try std.testing.expectEqual(@as(i96, -11_644_473_600), wholeSeconds(fromFiletime(0)));
    try std.testing.expectEqual(@as(i96, 0), wholeSeconds(fromFiletime(116_444_736_000_000_000)));
    try std.testing.expect(!isWhole(fromFiletime(116_444_736_000_000_001)));
}

test "pax's parts both ways, before the epoch too" {
    const t = fromParts(true, 1, 250_000_000);
    try std.testing.expectEqual(@as(i96, -2), wholeSeconds(t));
    try std.testing.expectEqual(Parts{ .negative = true, .whole = 1, .nanos = 250_000_000 }, parts(t));
}
