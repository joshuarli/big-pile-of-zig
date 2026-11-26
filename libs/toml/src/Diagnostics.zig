//! Where a parse failed: the bytes, the position, and a message.
//!
//! A caller owns this struct and passes it to `parseFromSlice` through
//! `ParseOptions`. The parser writes into it, so the message stays valid after
//! the parse returns. On `error.SyntaxError` the fields below describe the
//! first error; on success they are untouched.

const std = @import("std");
const testing = std.testing;

const Diagnostics = @This();

/// The stable classification of a failure, independent of the message wording.
/// XSH maps these to `CodecError` variants.
pub const Kind = enum {
    syntax,
    duplicate_key,
    overflow,
    limit,
    unsupported_value,
};

/// Byte offsets into the source. `start` is the first byte the message refers
/// to, and `end` is one past the last byte.
pub const Span = struct {
    start: u32,
    end: u32,
};

/// The failure's class. Untouched on a successful parse.
kind: Kind = .syntax,

/// The bytes the parser gave up on.
span: Span,
/// The line of `span.start`, counted from one.
line: u32,
/// The column of `span.start` on that line, counted from one in bytes.
column: u32,
len: u8,
buf: [127]u8,

/// A diagnostic before any parse: an empty span at the start of the source,
/// line 1, column 1, and no message.
pub const empty: Diagnostics = .{
    .kind = .syntax,
    .span = .{ .start = 0, .end = 0 },
    .line = 1,
    .column = 1,
    .len = 0,
    .buf = undefined,
};

/// The explanation, for example "the key `shape` is already defined".
///
/// The bytes live in this struct, so the message stays valid after the parser
/// that made it is gone.
pub fn message(self: *const Diagnostics) []const u8 {
    return self.buf[0..self.len];
}

/// Render a message into the diagnostic, truncating on a character boundary
/// when it does not fit.
pub fn setMessage(self: *Diagnostics, comptime fmt: []const u8, args: anytype) void {
    const text = std.mem.print(&self.buf, fmt, args) catch {
        // `mem.print` leaves a partial message on overflow. Cut it back to a
        // UTF-8 boundary so the caller can print it without mojibake.
        var n: usize = self.buf.len;
        while (n > 0 and (self.buf[n - 1] & 0xC0) == 0x80) n -= 1;
        if (n > 0) n -= 1;
        self.len = @intCast(n);
        return;
    };
    self.len = @intCast(text.len);
}

test "message truncates on a character boundary" {
    // 200 bytes of `é`, enough to overflow the 127-byte buffer mid-character.
    var long: [200]u8 = undefined;
    for (0..100) |i| long[i * 2 ..][0..2].* = "é".*;
    var d: Diagnostics = .empty;
    d.setMessage("é{s}", .{long});
    const text = d.message();
    try testing.expect(text.len < 127);
    try testing.expect(std.unicode.utf8ValidateSlice(text));
}

test "message keeps short text whole" {
    var d: Diagnostics = .empty;
    d.setMessage("the key `{s}` is already defined", .{"shape"});
    try testing.expectEqualStrings("the key `shape` is already defined", d.message());
}
