//! Integration checks for the ported donor read bounds. The donor's own ten
//! cases live beside the implementation in `src/bounded.zig`; these cover the
//! public surface the runtime and the tcp phase use.

const std = @import("std");
const net = @import("net");
const bounded = net.bounded;
const Io = std.Io;
const testing = std.testing;

fn seconds(timeout: Io.Timeout) ?i64 {
    return switch (timeout) {
        .duration => |duration| duration.raw.toSeconds(),
        else => null,
    };
}

test "a caller window narrows the package ceiling and cannot widen it" {
    try testing.expectEqual(@as(?i64, 3), seconds(bounded.stallTimeout(1, 3, 30)));
    try testing.expectEqual(@as(?i64, 5), seconds(bounded.stallTimeout(1, 50, 5)));
    try testing.expectEqual(@as(?i64, 30), seconds(bounded.stallTimeout(0, 50, 30)));
    try testing.expectEqual(@as(?i64, 30), seconds(bounded.stallTimeout(1, 0, 30)));
}

test "readToEnd returns the whole short stream and enforces its byte bound" {
    var source: Io.Reader = .fixed("bounded");
    const answer = try bounded.readToEnd(&source, testing.io, testing.allocator, 8, .none);
    defer testing.allocator.free(answer);
    try testing.expectEqualStrings("bounded", answer);

    var too_long: Io.Reader = .fixed("123456789");
    try testing.expectError(error.StreamTooLong, bounded.readToEnd(
        &too_long,
        testing.io,
        testing.allocator,
        8,
        .none,
    ));
}

test "waitForBytes consumes what a peer wrote in pieces" {
    var source: Io.Reader = .fixed("x");
    try bounded.waitForBytes(&source, testing.io, .none);
    try testing.expectEqualStrings("x", source.buffered());
    source.toss(1);
    try testing.expectError(error.EndOfStream, bounded.waitForBytes(&source, testing.io, .none));
}
