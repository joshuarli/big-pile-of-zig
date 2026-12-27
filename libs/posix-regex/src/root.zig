//! Byte-oriented POSIX BRE and ERE matching with leftmost-longest semantics.
//!
//! The engine is the musl-derived C source XSH compiles at 88c37ad. Zig
//! compiles that source without a libc; the C entry points and the C locale
//! adapters are the only surface this module exposes. Patterns and subjects
//! are raw bytes, NUL excluded, and offsets are byte offsets into the subject.

const std = @import("std");
const c = @import("c_api.zig");

comptime {
    _ = @import("libc_shims.zig");
}

pub const Flags = struct {
    extended: bool = false,
    ignore_case: bool = false,
    /// Accept the host libc's word-boundary escapes (`\b`, `\B`, `\<`,
    /// `\>`) and hand them to the engine instead of refusing them.
    host_dialect: bool = false,
};

pub const Match = struct {
    start: usize,
    end: usize,
};

pub const Captures = struct {
    slots: [c.CAPTURE_SLOTS]?Match,

    pub fn len(_: *const Captures) usize {
        return c.CAPTURE_SLOTS;
    }

    pub fn get(self: *const Captures, index: usize) ?Match {
        if (index >= self.slots.len) return null;
        return self.slots[index];
    }
};

pub const CompileError = error{
    NulInPattern,
    UnsupportedWordBoundary,
    BadPattern,
    OutOfMemory,
};

pub const MatchError = error{
    NulInInput,
    OffsetOutOfRange,
    BadPattern,
    OutOfMemory,
};

pub const Regex = struct {
    raw: c.Regex,

    /// Compiles `pattern` using `alloc` for the temporary C string. On success
    /// the returned regex owns C-allocated state; call `deinit` exactly once.
    pub fn compile(alloc: std.mem.Allocator, pattern: []const u8, flags: Flags) CompileError!Regex {
        if (std.mem.indexOfScalar(u8, pattern, 0) != null) return error.NulInPattern;
        var index: usize = 0;
        while (!flags.host_dialect and index < pattern.len) : (index += 1) {
            if (pattern[index] != '\\') continue;
            index += 1;
            if (index >= pattern.len) break;
            switch (pattern[index]) {
                'b', 'B', '<', '>' => return error.UnsupportedWordBoundary,
                else => {},
            }
        }
        const terminated = alloc.dupeSentinel(u8, pattern, 0) catch return error.OutOfMemory;
        defer alloc.free(terminated);

        var raw: c.Regex = std.mem.zeroes(c.Regex);
        var c_flags: c_int = 0;
        if (flags.extended) c_flags |= c.REG_EXTENDED;
        if (flags.ignore_case) c_flags |= c.REG_ICASE;
        const code = c.compile(&raw, terminated.ptr, c_flags);
        if (code != 0) return compileFailure(code);
        return .{ .raw = raw };
    }

    /// Releases the C-owned state and invalidates the receiver.
    pub fn deinit(self: *Regex) void {
        c.free(&self.raw);
        self.* = undefined;
    }

    /// Matches at a signed offset, rejecting a negative value with
    /// `error.OffsetOutOfRange`. The returned value borrows no memory.
    pub fn capturesAt(
        self: *const Regex,
        alloc: std.mem.Allocator,
        text: []const u8,
        offset: i64,
    ) MatchError!?Captures {
        if (offset < 0) return error.OffsetOutOfRange;
        return self.captures(alloc, text, @intCast(offset));
    }

    /// Returns ten capture slots with absolute byte offsets into `text`, or
    /// null when the subject does not match. The returned value is owned by
    /// the caller and borrows no memory.
    pub fn captures(
        self: *const Regex,
        alloc: std.mem.Allocator,
        text: []const u8,
        offset: usize,
    ) MatchError!?Captures {
        if (offset > text.len) return error.OffsetOutOfRange;
        const tail = text[offset..];
        if (std.mem.indexOfScalar(u8, tail, 0) != null) return error.NulInInput;
        const terminated = alloc.dupeSentinel(u8, tail, 0) catch return error.OutOfMemory;
        defer alloc.free(terminated);

        var matches: [c.CAPTURE_SLOTS]c.Match = undefined;
        for (&matches) |*slot| {
            slot.rm_so = -1;
            slot.rm_eo = -1;
        }
        const eflags: c_int = if (offset == 0) 0 else c.REG_NOTBOL;
        const code = c.execute(&self.raw, terminated.ptr, &matches, eflags);
        if (code == c.REG_NOMATCH) return null;
        if (code != 0) return error.BadPattern;

        var result: Captures = .{ .slots = undefined };
        for (matches, 0..) |raw, index| {
            if (raw.rm_so < 0 or raw.rm_eo < 0) {
                result.slots[index] = null;
                continue;
            }
            result.slots[index] = .{
                .start = offset + @as(usize, @intCast(raw.rm_so)),
                .end = offset + @as(usize, @intCast(raw.rm_eo)),
            };
        }
        return result;
    }

    /// Renders `code` into a caller-owned slice from `alloc`, with its
    /// terminating NUL removed. The caller frees the slice.
    pub fn errorMessage(self: *const Regex, alloc: std.mem.Allocator, code: c_int) ![]u8 {
        const needed = c.errorText(code, &self.raw, null, 0);
        const buffer = try alloc.alloc(u8, needed);
        errdefer alloc.free(buffer);
        const written = c.errorText(code, &self.raw, buffer.ptr, buffer.len);
        return alloc.realloc(buffer, @min(written, buffer.len));
    }
};

/// The engine's own text for why `compile` refuses `pattern`, or null when it
/// compiles. The returned slice is allocated from `alloc` and owned by the
/// caller.
pub fn refusal(alloc: std.mem.Allocator, pattern: []const u8, flags: Flags) std.mem.Allocator.Error!?[]u8 {
    var regex = Regex.compile(alloc, pattern, flags) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.NulInPattern => try alloc.dupe(u8, "NUL in regular expression"),
        error.UnsupportedWordBoundary => try alloc.dupe(u8, "GNU word-boundary regex escapes are unsupported by the POSIX byte matcher"),
        error.BadPattern => try compileMessage(alloc, pattern, flags),
    };
    regex.deinit();
    return null;
}

fn compileMessage(alloc: std.mem.Allocator, pattern: []const u8, flags: Flags) std.mem.Allocator.Error![]u8 {
    const terminated = try alloc.dupeSentinel(u8, pattern, 0);
    defer alloc.free(terminated);

    var raw: c.Regex = std.mem.zeroes(c.Regex);
    var c_flags: c_int = 0;
    if (flags.extended) c_flags |= c.REG_EXTENDED;
    if (flags.ignore_case) c_flags |= c.REG_ICASE;
    const code = c.compile(&raw, terminated.ptr, c_flags);
    if (code == 0) {
        c.free(&raw);
        return alloc.dupe(u8, "Invalid regexp");
    }
    const needed = c.errorText(code, &raw, null, 0);
    const buffer = try alloc.alloc(u8, needed);
    errdefer alloc.free(buffer);
    const written = c.errorText(code, &raw, buffer.ptr, buffer.len);
    return alloc.realloc(buffer, @min(written, buffer.len) -| 1);
}

fn compileFailure(code: c_int) CompileError {
    return switch (code) {
        c.REG_ESPACE => error.OutOfMemory,
        else => error.BadPattern,
    };
}

/// Returns every nonoverlapping span in `text`, allocated from `alloc` and
/// owned by the caller; an error leaves no partial result. The advancement
/// rule is XSH's `find_bytes`: a zero-length match advances one byte.
pub fn find(
    alloc: std.mem.Allocator,
    pattern: []const u8,
    text: []const u8,
    flags: Flags,
) (CompileError || MatchError || std.mem.Allocator.Error)![]Match {
    var regex = try Regex.compile(alloc, pattern, flags);
    defer regex.deinit();

    var matches: std.ArrayList(Match) = .empty;
    errdefer matches.deinit(alloc);
    var offset: usize = 0;
    while (try regex.captures(alloc, text, offset)) |captures| {
        const span = captures.slots[0] orelse break;
        try matches.append(alloc, span);
        if (span.end == text.len) break;
        offset = if (span.end > span.start) span.end else span.end + 1;
    }
    return matches.toOwnedSlice(alloc);
}

test "BRE extensions and byte classes match XSH's engine" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const cases = [_]struct { pattern: []const u8, text: []const u8, span: Match }{
        .{ .pattern = "a\\|b", .text = "b", .span = .{ .start = 0, .end = 1 } },
        .{ .pattern = "a\\+", .text = "aaa", .span = .{ .start = 0, .end = 3 } },
        .{ .pattern = "a\\?b", .text = "b", .span = .{ .start = 0, .end = 1 } },
        .{ .pattern = "a**", .text = "aaa", .span = .{ .start = 0, .end = 3 } },
    };
    for (cases) |case| {
        var regex = try Regex.compile(alloc, case.pattern, .{});
        defer regex.deinit();
        const found = (try regex.captures(alloc, case.text, 0)).?;
        try std.testing.expectEqual(case.span, found.slots[0].?);
    }

    var class = try Regex.compile(alloc, "[[:alpha:]]", .{});
    defer class.deinit();
    try std.testing.expectEqual(@as(?Captures, null), try class.captures(alloc, "\xe9", 0));
    try std.testing.expect((try class.captures(alloc, "A", 0)) != null);
}

test "ERE alternation keeps the longest match at the leftmost start" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var regex = try Regex.compile(alloc, "(a|ab)", .{ .extended = true });
    defer regex.deinit();
    const found = (try regex.captures(alloc, "ab", 0)).?;
    try std.testing.expectEqual(Match{ .start = 0, .end = 2 }, found.slots[0].?);
    try std.testing.expectEqual(Match{ .start = 0, .end = 2 }, found.slots[1].?);
}

test "a match that starts later never takes the place of the leftmost one" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const Case = struct { pattern: []const u8, text: []const u8, slots: []const ?Match, flags: Flags = .{ .extended = true } };
    for ([_]Case{
        .{ .pattern = "(b|a+)(ab|.)", .text = "baab", .slots = &.{ .{ .start = 0, .end = 2 }, .{ .start = 0, .end = 1 }, .{ .start = 1, .end = 2 } } },
        .{ .pattern = "(b|a+)(ab|.)", .text = "BAAB", .slots = &.{.{ .start = 0, .end = 2 }}, .flags = .{ .extended = true, .ignore_case = true } },
        .{ .pattern = "\\(b\\|a\\+\\)\\(ab\\|.\\)", .text = "baab", .slots = &.{.{ .start = 0, .end = 2 }}, .flags = .{} },
        .{ .pattern = "(a+|.)(.|ab)", .text = "baab", .slots = &.{.{ .start = 0, .end = 2 }} },
        .{ .pattern = ".(b|a)[^a]+(.|a?)", .text = "abcacb", .slots = &.{.{ .start = 0, .end = 4 }} },
        .{ .pattern = "b((aa?)+|.)", .text = "bbaaa", .slots = &.{.{ .start = 0, .end = 2 }} },
        .{ .pattern = "(b.*)+|ab+", .text = "ababa", .slots = &.{.{ .start = 0, .end = 2 }} },
    }) |case| {
        errdefer std.debug.print("{s} on {s}\n", .{ case.pattern, case.text });
        var regex = try Regex.compile(alloc, case.pattern, case.flags);
        defer regex.deinit();
        const found = (try regex.captures(alloc, case.text, 0)).?;
        try std.testing.expectEqualSlices(?Match, case.slots, found.slots[0..case.slots.len]);
    }
}

test "offsets, capture count and failure paths match XSH" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var regex = try Regex.compile(alloc, "(a)?(b)", .{ .extended = true });
    defer regex.deinit();
    const found = (try regex.captures(alloc, "x\xffb", 1)).?;
    try std.testing.expectEqual(@as(usize, 10), found.len());
    try std.testing.expectEqual(Match{ .start = 2, .end = 3 }, found.slots[0].?);
    try std.testing.expectEqual(@as(?Match, null), found.slots[1]);
    try std.testing.expectEqual(Match{ .start = 2, .end = 3 }, found.slots[2].?);
    try std.testing.expectEqual(@as(?Match, null), found.slots[9]);

    var anchor = try Regex.compile(alloc, "^b", .{});
    defer anchor.deinit();
    try std.testing.expectEqual(@as(?Captures, null), try anchor.captures(alloc, "ab", 1));
    var end = try Regex.compile(alloc, "$", .{});
    defer end.deinit();
    try std.testing.expectEqual(Match{ .start = 2, .end = 2 }, (try end.captures(alloc, "ab", 2)).?.slots[0].?);

    try std.testing.expectError(error.BadPattern, Regex.compile(alloc, "[", .{}));
    try std.testing.expectError(error.NulInPattern, Regex.compile(alloc, "a\x00b", .{}));
    try std.testing.expectError(error.UnsupportedWordBoundary, Regex.compile(alloc, "\\bword", .{}));
    try std.testing.expectError(error.OffsetOutOfRange, regex.captures(alloc, "ab", 3));
    const with_nul = "a\x00b";
    try std.testing.expectError(error.NulInInput, regex.captures(alloc, with_nul, 0));
}

test "refusal reports the engine's text and the host dialect keeps word boundaries" {
    const alloc = std.testing.allocator;
    const bracket = (try refusal(alloc, "[", .{})).?;
    defer alloc.free(bracket);
    try std.testing.expectEqualStrings("Missing ']'", bracket);
    const braces = (try refusal(alloc, "a\\{", .{})).?;
    defer alloc.free(braces);
    try std.testing.expectEqualStrings("Invalid contents of {}", braces);
    const boundary = (try refusal(alloc, "\\bdev0", .{ .extended = true })).?;
    defer alloc.free(boundary);
    try std.testing.expectEqualStrings("GNU word-boundary regex escapes are unsupported by the POSIX byte matcher", boundary);
    try std.testing.expectEqual(@as(?[]u8, null), try refusal(alloc, "\\bdev0", .{ .extended = true, .host_dialect = true }));
    try std.testing.expectEqual(@as(?[]u8, null), try refusal(alloc, "a+", .{}));
}

test "find returns nonoverlapping byte spans" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const matches = try find(alloc, "b", "abcb", .{});
    defer alloc.free(matches);
    try std.testing.expectEqual(@as(usize, 2), matches.len);
    try std.testing.expectEqual(Match{ .start = 1, .end = 2 }, matches[0]);
    try std.testing.expectEqual(Match{ .start = 3, .end = 4 }, matches[1]);
}
