//! Pure compiled text-pattern matching beneath ZXSH.
//! A checked pattern is a sequence of literal UTF-8 segments separated by
//! typed holes. No parser, IR, allocation, I/O, or evaluator dependency.
//! A successful text capture borrows the subject; callers materialize owned
//! XSH values only after match success and before the subject can expire.

const std = @import("std");

pub const HoleKind = enum(u8) {
    text,
    decimal,
    hex,
    octal,
    binary,
    float,

    /// The absent spec and `s` capture text. A present spec must be a single
    /// supported letter; formatting width, fill and precision never match.
    pub fn fromSpec(spec: ?[]const u8) ?HoleKind {
        const raw = spec orelse return .text;
        if (raw.len != 1) return null;
        return switch (raw[0]) {
            's' => .text,
            'd' => .decimal,
            'x' => .hex,
            'o' => .octal,
            'b' => .binary,
            'f', 'e', 'g' => .float,
            else => null,
        };
    }

    fn convert(self: HoleKind, text: []const u8) ?Capture {
        return switch (self) {
            .text => .{ .text = text },
            .decimal => .{ .integer = integer(text, 10, 0) orelse return null },
            .hex => .{ .integer = integer(text, 16, 'x') orelse return null },
            .octal => .{ .integer = integer(text, 8, 'o') orelse return null },
            .binary => .{ .integer = integer(text, 2, 'b') orelse return null },
            .float => .{ .float = decimalFloat(text) orelse return null },
        };
    }
};

pub const Capture = union(enum) {
    text: []const u8,
    integer: i64,
    float: f64,
};

fn integer(text: []const u8, radix: u8, prefix: u8) ?i64 {
    if (text.len == 0) return null;
    const negative = text[0] == '-';
    var digits = if (negative or text[0] == '+') text[1..] else text;
    if (prefix != 0 and digits.len >= 2 and digits[0] == '0' and std.ascii.toLower(digits[1]) == prefix) {
        digits = digits[2..];
    }
    if (digits.len == 0) return null;

    // Explicit radix, no whitespace, separators, or second sign. Use the
    // magnitude limit so the negative i64 boundary is not a special parser
    // failure or an overflowing positive conversion.
    const positive_limit: u64 = std.math.maxInt(i64);
    const limit = positive_limit + @as(u64, @intFromBool(negative));
    var magnitude: u64 = 0;
    for (digits) |byte| {
        const digit = std.fmt.charToDigit(byte, radix) catch return null;
        if (magnitude > (limit - digit) / radix) return null;
        magnitude = magnitude * radix + digit;
    }
    if (negative and magnitude == positive_limit + 1) return std.math.minInt(i64);
    const signed: i64 = @intCast(magnitude);
    return if (negative) -signed else signed;
}

fn decimalFloat(text: []const u8) ?f64 {
    var has_digit = false;
    for (text) |byte| {
        if (std.ascii.isDigit(byte)) {
            has_digit = true;
        } else if (byte != '+' and byte != '-' and byte != '.' and byte != 'e' and byte != 'E') {
            return null;
        }
    }
    if (!has_digit) return null;
    const number = std.fmt.parseFloat(f64, text) catch return null;
    return if (std.math.isFinite(number)) number else null;
}

pub const Error = error{
    InvalidShape,
    AdjacentHoles,
    InvalidSegmentUtf8,
    InvalidSubjectUtf8,
    CaptureCountMismatch,
};

pub const Pattern = struct {
    segments: []const []const u8,
    holes: []const HoleKind,

    /// Every compiled hole has a segment before and after it. Only the
    /// outer segments may be empty. These checks also admit a hole-free
    /// pattern, which is an exact literal match.
    pub fn validate(self: Pattern) Error!void {
        if (self.segments.len == 0 or self.segments.len - 1 != self.holes.len) return error.InvalidShape;
        for (self.segments, 0..) |segment, index| {
            if (!std.unicode.utf8ValidateSlice(segment)) return error.InvalidSegmentUtf8;
            if (index != 0 and index != self.segments.len - 1 and segment.len == 0) return error.AdjacentHoles;
        }
    }

    pub fn matches(self: Pattern, subject: []const u8) Error!bool {
        try self.validate();
        if (!std.unicode.utf8ValidateSlice(subject)) return error.InvalidSubjectUtf8;
        return self.scan(subject, null);
    }

    /// Write borrowed captures only after the whole match, including every
    /// numeric conversion, succeeds. A failed match or malformed input
    /// leaves all output slots unchanged. The API performs no allocation;
    /// the caller supplies exactly one output slot per hole. Output storage
    /// must not alias the subject or either compiled-pattern slice.
    pub fn captureInto(self: Pattern, subject: []const u8, output: []Capture) Error!bool {
        try self.validate();
        if (output.len != self.holes.len) return error.CaptureCountMismatch;
        if (!std.unicode.utf8ValidateSlice(subject)) return error.InvalidSubjectUtf8;
        if (!self.scan(subject, null)) return false;
        if (!self.scan(subject, output)) unreachable;
        return true;
    }

    fn scan(self: Pattern, subject: []const u8, output: ?[]Capture) bool {
        const first = self.segments[0];
        if (self.holes.len == 0) return std.mem.eql(u8, subject, first);
        if (!std.mem.startsWith(u8, subject, first)) return false;
        const last = self.segments[self.segments.len - 1];
        var body = subject[first.len..];
        // Anchor the suffix after consuming the prefix; the two must not
        // overlap. Each intervening literal uses its first occurrence, and
        // conversion never backtracks to a later occurrence.
        if (!std.mem.endsWith(u8, body, last)) return false;
        body = body[0 .. body.len - last.len];
        for (self.holes, 0..) |kind, index| {
            const text = if (index == self.holes.len - 1) body else blk: {
                const literal = self.segments[index + 1];
                const at = std.mem.find(u8, body, literal) orelse return false;
                const captured = body[0..at];
                body = body[at + literal.len ..];
                break :blk captured;
            };
            const capture = kind.convert(text) orelse return false;
            if (output) |slots| slots[index] = capture;
        }
        return true;
    }
};

fn expectCapture(want: Capture, got: Capture) !void {
    try std.testing.expectEqual(std.meta.activeTag(want), std.meta.activeTag(got));
    switch (want) {
        .text => |value| try std.testing.expectEqualStrings(value, got.text),
        .integer => |value| try std.testing.expectEqual(value, got.integer),
        .float => |value| try std.testing.expectEqual(@as(u64, @bitCast(value)), @as(u64, @bitCast(got.float))),
    }
}

test "only matching spec letters are admitted" {
    try std.testing.expectEqual(HoleKind.text, HoleKind.fromSpec(null).?);
    try std.testing.expectEqual(HoleKind.text, HoleKind.fromSpec("s").?);
    for ([_][]const u8{ "f", "e", "g" }) |spec| try std.testing.expectEqual(HoleKind.float, HoleKind.fromSpec(spec).?);
    for ([_][]const u8{ "", ">5", "05d", "q", "F", "D", "+d", ".2f" }) |spec| try std.testing.expect(HoleKind.fromSpec(spec) == null);
}

test "malformed pattern or subject and wrong output shape leave slots unchanged" {
    const sentinel: Capture = .{ .integer = -129 };
    var slot = [_]Capture{sentinel};
    const good: Pattern = .{ .segments = &.{ "", "" }, .holes = &.{.text} };
    const empty: Pattern = .{ .segments = &.{}, .holes = &.{} };
    try std.testing.expectError(error.InvalidShape, empty.matches(""));
    const bad_count: Pattern = .{ .segments = &.{"x"}, .holes = &.{.text} };
    const bad_segment: Pattern = .{ .segments = &.{ "\xff", "" }, .holes = &.{.text} };
    const adjacent: Pattern = .{ .segments = &.{ "", "", "" }, .holes = &.{ .text, .text } };
    try std.testing.expectError(error.InvalidShape, bad_count.captureInto("a", &slot));
    try std.testing.expectError(error.InvalidSegmentUtf8, bad_segment.captureInto("a", &slot));
    try std.testing.expectError(error.AdjacentHoles, adjacent.matches("a"));
    try std.testing.expectError(error.InvalidSubjectUtf8, good.captureInto("\xff", &slot));
    try std.testing.expectError(error.CaptureCountMismatch, good.captureInto("a", slot[0..0]));
    try expectCapture(sentinel, slot[0]);
}

test "captures borrow the subject and do not need an allocator" {
    var subject: [4096]u8 = @splat('a');
    subject[0] = 'p';
    subject[subject.len - 1] = 'z';
    const pattern: Pattern = .{ .segments = &.{ "p", "z" }, .holes = &.{.text} };
    var output: [1]Capture = undefined;
    try std.testing.expect(try pattern.captureInto(&subject, &output));
    try std.testing.expectEqual(@as(usize, subject.len - 2), output[0].text.len);
    try std.testing.expect(output[0].text.ptr == subject[1..].ptr);
}

const oracle = @import("text_pattern_oracle.zig");

fn expectOracle(want: oracle.Expected, got: Capture) !void {
    switch (want) {
        .text => |value| try expectCapture(.{ .text = value }, got),
        .integer => |value| try expectCapture(.{ .integer = value }, got),
        .float_bits => |bits| try expectCapture(.{ .float = @bitCast(bits) }, got),
    }
}

test "every pinned numeric text-hole oracle matches or refuses atomically" {
    const sentinel: Capture = .{ .integer = -5151 };
    for (oracle.numeric) |row| {
        errdefer std.debug.print("text-pattern spec {s}, input {s}\n", .{ row.spec, row.input });
        const kinds = [_]HoleKind{HoleKind.fromSpec(row.spec).?};
        const pattern: Pattern = .{ .segments = &.{ "", "" }, .holes = &kinds };
        var output = [_]Capture{sentinel};
        try std.testing.expectEqual(row.want != null, try pattern.matches(row.input));
        try std.testing.expectEqual(row.want != null, try pattern.captureInto(row.input, &output));
        if (row.want) |expected| {
            try expectOracle(expected, output[0]);
        } else {
            try expectCapture(sentinel, output[0]);
        }
    }
}

test "every pinned structural text-pattern oracle matches or refuses atomically" {
    const sentinel: Capture = .{ .integer = -5151 };
    for (oracle.structural) |row| {
        errdefer std.debug.print("text-pattern structural case {s}\n", .{row.name});
        var kinds: [3]HoleKind = undefined;
        const used = kinds[0..row.specs.len];
        for (row.specs, used) |spec, *kind| kind.* = HoleKind.fromSpec(spec).?;
        const pattern: Pattern = .{ .segments = row.segments, .holes = used };
        var storage: [3]Capture = @splat(sentinel);
        const output = storage[0..used.len];
        try std.testing.expectEqual(row.want != null, try pattern.matches(row.subject));
        try std.testing.expectEqual(row.want != null, try pattern.captureInto(row.subject, output));
        if (row.want) |expected| {
            try std.testing.expectEqual(expected.len, output.len);
            for (expected, output) |want, got| try expectOracle(want, got);
        } else {
            for (output) |got| try expectCapture(sentinel, got);
        }
        for (storage[used.len..]) |got| try expectCapture(sentinel, got);
    }
}
