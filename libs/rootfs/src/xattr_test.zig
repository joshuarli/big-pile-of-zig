//! Size-race behavior of the descriptor xattr reader, exercised with a fake
//! adapter so each outcome is deterministic. Ported from the donor's
//! `xattr_stream_test.zig` race cases.
const std = @import("std");
const xattr = @import("xattr.zig");

const Fake = struct {
    lengths: []const usize,
    queries: usize = 0,

    fn at(self: *Fake) usize {
        return self.lengths[@min(self.queries, self.lengths.len - 1)];
    }

    pub fn size(self: *Fake, name: [:0]const u8) xattr.Error!usize {
        _ = name;
        const len = self.at();
        self.queries += 1;
        return len;
    }

    pub fn read(self: *Fake, name: [:0]const u8, buf: []u8) xattr.Error!usize {
        _ = name;
        const len = self.at();
        if (buf.len < len) return error.BufferTooSmall;
        @memset(buf[0..len], @as(u8, @intCast(self.queries)));
        return len;
    }
};

test "a value that grows on every read ends as Changed" {
    var fake = Fake{ .lengths = &.{ 5000, 6000, 7000, 8000, 9000 } };
    try std.testing.expectError(error.Changed, xattr.getWith(*Fake, &fake, std.testing.allocator, "user.race", xattr.default_max_value_len));
}

test "a value that shrinks between size query and read is returned at its actual length" {
    const lengths = [_]usize{ 5000, 3 };
    var fake = Fake{ .lengths = &lengths };
    const got = try xattr.getWith(*Fake, &fake, std.testing.allocator, "user.shrink", xattr.default_max_value_len);
    defer std.testing.allocator.free(got);
    try std.testing.expectEqual(@as(usize, 3), got.len);
    try std.testing.expectEqual(@as(u8, 1), got[0]);
}

test "a value over the caller bound is TooLarge before it is allocated" {
    const lengths = [_]usize{4097};
    var fake = Fake{ .lengths = &lengths };
    try std.testing.expectError(error.TooLarge, xattr.getWith(*Fake, &fake, std.testing.allocator, "user.big", 16));
}
