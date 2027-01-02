//! Randomized agreement with a naive scan, for the comptime and runtime
//! automata.
//!
//! The naive scan tries every pattern at every offset. It is slow and
//! obviously right, which is what the automata are checked against. The
//! haystacks are generated from a small alphabet so overlaps, shared
//! prefixes, and suffix matches come up constantly.

const std = @import("std");
const testing = std.testing;
const print = std.debug.print;
const ascii = std.ascii;
const mem = std.mem;
const Io = std.Io;

const ac = @import("aho-corasick");
const Match = ac.Match;

const Set = struct {
    patterns: []const []const u8,
    alphabet: []const u8,
    fold: bool = false,
    edges: bool = false,
};

fn folded(comptime fold: bool, byte: u8) u8 {
    return if (fold and ascii.isAlphabetic(byte)) ascii.toLower(byte) else byte;
}

fn collect(
    comptime set: Set,
    haystack: []const u8,
    list: *std.ArrayList(Match),
) !void {
    for (set.patterns, 0..) |pattern, id| {
        if (pattern.len > haystack.len) continue;
        var start: usize = 0;
        while (start + pattern.len <= haystack.len) : (start += 1) {
            var equal = true;
            for (pattern, 0..) |byte, k| {
                if (folded(set.fold, byte) != folded(set.fold, haystack[start + k])) {
                    equal = false;
                    break;
                }
            }
            if (equal) {
                try list.append(testing.allocator, .{
                    .pattern = @intCast(id),
                    .start = start,
                    .end = start + pattern.len,
                });
            }
        }
    }
}

fn byEnd(_: void, a: Match, b: Match) bool {
    if (a.end != b.end) return a.end < b.end;
    if (a.len() != b.len()) return a.len() > b.len();
    return a.pattern < b.pattern;
}

fn byStartPattern(_: void, a: Match, b: Match) bool {
    if (a.start != b.start) return a.start < b.start;
    return a.pattern < b.pattern;
}

fn byStartLength(_: void, a: Match, b: Match) bool {
    if (a.start != b.start) return a.start < b.start;
    if (a.len() != b.len()) return a.len() > b.len();
    return a.pattern < b.pattern;
}

fn same(want: Match, got: Match) !void {
    try testing.expectEqual(want.pattern, got.pattern);
    try testing.expectEqual(want.start, got.start);
    try testing.expectEqual(want.end, got.end);
}

fn expectOverlapping(it: anytype, expected: []const Match, haystack: []const u8) !void {
    var iter = it;
    for (expected) |want| {
        const got = iter.next() orelse {
            print("missing overlapping {any} in {s}\n", .{ want, haystack });
            return error.Missing;
        };
        try same(want, got);
    }
    try testing.expect(iter.next() == null);
}

fn expectStandard(it: anytype, expected: []const Match, haystack: []const u8) !void {
    var iter = it;
    var at: usize = 0;
    for (expected) |candidate| {
        if (candidate.start < at) continue;
        const got = iter.next() orelse {
            print("missing standard {any} in {s}\n", .{ candidate, haystack });
            return error.Missing;
        };
        try same(candidate, got);
        at = candidate.end;
    }
    try testing.expect(iter.next() == null);
}

fn expectLeftmost(it: anytype, expected: []const Match, haystack: []const u8) !void {
    var iter = it;
    var at: usize = 0;
    for (expected) |candidate| {
        if (candidate.start < at) continue;
        const got = iter.next() orelse {
            print("missing leftmost {any} in {s}\n", .{ candidate, haystack });
            return error.Missing;
        };
        try same(candidate, got);
        at = candidate.end;
    }
    try testing.expect(iter.next() == null);
}

fn expectReplace(
    comptime set: Set,
    automaton: anytype,
    haystack: []const u8,
    expected: []const Match,
) !void {
    const replacements = comptime blk: {
        var out: [set.patterns.len][]const u8 = undefined;
        for (&out) |*replacement| replacement.* = "<>";
        break :blk out;
    };
    const storage = try testing.allocator.alloc(u8, haystack.len * 4 + 128);
    defer testing.allocator.free(storage);
    var want_writer: Io.Writer = .fixed(storage);
    var at: usize = 0;
    for (expected) |m| {
        if (m.start < at) continue;
        try want_writer.writeAll(haystack[at..m.start]);
        try want_writer.writeAll(replacements[m.pattern]);
        at = m.end;
    }
    try want_writer.writeAll(haystack[at..]);

    var got_writer: Io.Writer = .fixed(storage[want_writer.end..]);
    try automaton.replaceAll(&got_writer, haystack, &replacements);
    try testing.expectEqualStrings(want_writer.buffered(), got_writer.buffered());
}

fn check(
    comptime set: Set,
    haystack: []const u8,
    matches: *std.ArrayList(Match),
) !void {
    matches.clearRetainingCapacity();
    try collect(set, haystack, matches);

    const Standard = ac.Matcher(set.patterns, .{ .ascii_case_insensitive = set.fold });
    const First = ac.Matcher(set.patterns, .{
        .match_kind = .leftmost_first,
        .ascii_case_insensitive = set.fold,
    });
    const Longest = ac.Matcher(set.patterns, .{
        .match_kind = .leftmost_longest,
        .ascii_case_insensitive = set.fold,
    });

    mem.sort(Match, matches.items, {}, byEnd);
    try expectOverlapping(Standard.findOverlappingIter(haystack), matches.items, haystack);
    try expectStandard(Standard.findIter(haystack), matches.items, haystack);
    try testing.expectEqual(matches.items.len != 0, Standard.isMatch(haystack));
    if (matches.items.len == 0) {
        try testing.expect(Standard.find(haystack) == null);
        try testing.expect(Standard.findOverlapping(haystack) == null);
    } else {
        try same(matches.items[0], Standard.find(haystack).?);
        try same(matches.items[0], Standard.findOverlapping(haystack).?);
    }
    const which = Standard.whichMatches(haystack);
    for (set.patterns, 0..) |_, id| {
        var found = false;
        for (matches.items) |m| {
            if (m.pattern == id) found = true;
        }
        try testing.expectEqual(found, which.isSet(id));
    }
    try expectReplace(set, Standard, haystack, matches.items);

    mem.sort(Match, matches.items, {}, byStartPattern);
    try expectLeftmost(First.findIter(haystack), matches.items, haystack);
    try testing.expectEqual(matches.items.len != 0, First.isMatch(haystack));
    if (matches.items.len != 0) try same(matches.items[0], First.find(haystack).?);

    mem.sort(Match, matches.items, {}, byStartLength);
    try expectLeftmost(Longest.findIter(haystack), matches.items, haystack);
    try testing.expectEqual(matches.items.len != 0, Longest.isMatch(haystack));
    if (matches.items.len != 0) try same(matches.items[0], Longest.find(haystack).?);
}

fn checkRuntime(
    comptime set: Set,
    standard: anytype,
    first: anytype,
    longest: anytype,
    haystack: []const u8,
    matches: *std.ArrayList(Match),
) !void {
    matches.clearRetainingCapacity();
    try collect(set, haystack, matches);

    mem.sort(Match, matches.items, {}, byEnd);
    try expectOverlapping(standard.findOverlappingIter(haystack), matches.items, haystack);
    try expectStandard(standard.findIter(haystack), matches.items, haystack);
    try testing.expectEqual(matches.items.len != 0, standard.isMatch(haystack));
    if (matches.items.len == 0) {
        try testing.expect(standard.find(haystack) == null);
        try testing.expect(standard.findOverlapping(haystack) == null);
    } else {
        try same(matches.items[0], standard.find(haystack).?);
        try same(matches.items[0], standard.findOverlapping(haystack).?);
    }
    var which = try standard.whichMatches(testing.allocator, haystack);
    defer which.deinit(testing.allocator);
    for (set.patterns, 0..) |_, id| {
        var found = false;
        for (matches.items) |m| {
            if (m.pattern == id) found = true;
        }
        try testing.expectEqual(found, which.isSet(id));
    }
    try expectReplace(set, standard, haystack, matches.items);

    mem.sort(Match, matches.items, {}, byStartPattern);
    try expectLeftmost(first.findIter(haystack), matches.items, haystack);
    try testing.expectEqual(matches.items.len != 0, first.isMatch(haystack));
    if (matches.items.len != 0) try same(matches.items[0], first.find(haystack).?);

    mem.sort(Match, matches.items, {}, byStartLength);
    try expectLeftmost(longest.findIter(haystack), matches.items, haystack);
    try testing.expectEqual(matches.items.len != 0, longest.isMatch(haystack));
    if (matches.items.len != 0) try same(matches.items[0], longest.find(haystack).?);
}

fn run(comptime set: Set) !void {
    var matches: std.ArrayList(Match) = .empty;
    defer matches.deinit(testing.allocator);

    var standard = try ac.Automaton.init(testing.allocator, set.patterns, .{
        .match_kind = .standard,
        .ascii_case_insensitive = set.fold,
    });
    defer standard.deinit();
    var first = try ac.Automaton.init(testing.allocator, set.patterns, .{
        .match_kind = .leftmost_first,
        .ascii_case_insensitive = set.fold,
    });
    defer first.deinit();
    var longest = try ac.Automaton.init(testing.allocator, set.patterns, .{
        .match_kind = .leftmost_longest,
        .ascii_case_insensitive = set.fold,
    });
    defer longest.deinit();

    var dfa_standard = try ac.Dfa.init(testing.allocator, set.patterns, .{
        .match_kind = .standard,
        .ascii_case_insensitive = set.fold,
    });
    defer dfa_standard.deinit();
    var dfa_first = try ac.Dfa.init(testing.allocator, set.patterns, .{
        .match_kind = .leftmost_first,
        .ascii_case_insensitive = set.fold,
    });
    defer dfa_first.deinit();
    var dfa_longest = try ac.Dfa.init(testing.allocator, set.patterns, .{
        .match_kind = .leftmost_longest,
        .ascii_case_insensitive = set.fold,
    });
    defer dfa_longest.deinit();

    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();

    var haystack: [24]u8 = undefined;
    for (0..400) |_| {
        const len = random.uintLessThan(usize, haystack.len + 1);
        for (haystack[0..len]) |*byte| {
            byte.* = set.alphabet[random.uintLessThan(usize, set.alphabet.len)];
        }
        try check(set, haystack[0..len], &matches);
        try checkRuntime(set, &standard, &first, &longest, haystack[0..len], &matches);
        try checkRuntime(set, &dfa_standard, &dfa_first, &dfa_longest, haystack[0..len], &matches);
    }

    if (set.edges) {
        const lengths = [_]usize{ 0, 1, 2, 3, 15, 16, 17, 31, 32, 33, 50, 1024, 102400 };
        const offsets = [_]usize{ 0, 1, 2, 3, 14, 15, 16, 17, 30, 31, 32, 33, 49, 50 };
        var edge_haystack: [102400]u8 = @splat('_');
        for (lengths) |len| {
            @memset(edge_haystack[0..len], '_');
            const empty = edge_haystack[0..len];
            try check(set, empty, &matches);
            try checkRuntime(set, &standard, &first, &longest, empty, &matches);
            try checkRuntime(set, &dfa_standard, &dfa_first, &dfa_longest, empty, &matches);
            for (set.patterns, 0..) |pattern, id| {
                for (offsets) |offset| {
                    if (offset + pattern.len > len) continue;
                    for (pattern, 0..) |byte, j| {
                        edge_haystack[offset + j] = if (set.fold and id % 2 == 1)
                            ascii.toUpper(byte)
                        else
                            byte;
                    }
                }
                if (pattern.len <= len) {
                    const offset = len - pattern.len;
                    for (pattern, 0..) |byte, j| edge_haystack[offset + j] = byte;
                }
            }
            const text = edge_haystack[0..len];
            try check(set, text, &matches);
            try checkRuntime(set, &standard, &first, &longest, text, &matches);
            try checkRuntime(set, &dfa_standard, &dfa_first, &dfa_longest, text, &matches);
        }
    }
}

test "agrees with a naive scan: overlapping suffixes" {
    try run(.{
        .patterns = &.{ "he", "she", "hers", "his" },
        .alphabet = "hesri",
    });
}

test "agrees with a naive scan: prefixes" {
    try run(.{
        .patterns = &.{ "a", "ab", "abc", "b", "bc" },
        .alphabet = "abc",
    });
}

test "agrees with a naive scan: a longer match through a detour" {
    try run(.{
        .patterns = &.{ "ab", "abcx", "b", "cx" },
        .alphabet = "abcx",
    });
}

test "agrees with a naive scan: append and its suffixes" {
    try run(.{
        .patterns = &.{ "append", "appendage", "app" },
        .alphabet = "appendg ",
    });
}

test "agrees with a naive scan: single bytes" {
    try run(.{
        .patterns = &.{ "a", "aa", "aaa" },
        .alphabet = "a",
    });
}

test "agrees with a naive scan: case folded" {
    try run(.{
        .patterns = &.{ "Ab", "bC", "CAB" },
        .alphabet = "aAbBcC",
        .fold = true,
    });
}

test "agrees with a naive scan: non-ASCII bytes" {
    try run(.{
        .patterns = &.{ "\x00\x01", "\x01", "\xff\xfe", "a" },
        .alphabet = "\x00\x01\xff\xfea",
    });
}

test "prefilter memchr1 agrees with a naive scan at SIMD boundaries" {
    inline for (.{ false, true }) |fold| {
        try run(.{
            .patterns = &.{"alpha"},
            .alphabet = "aAlPh_",
            .fold = fold,
            .edges = true,
        });
    }
}

test "prefilter memchr2 agrees with a naive scan at SIMD boundaries" {
    inline for (.{ false, true }) |fold| {
        try run(.{
            .patterns = &.{ "alpha", "beta" },
            .alphabet = "aAbBeEtTpPl_",
            .fold = fold,
            .edges = true,
        });
    }
}

test "prefilter memchr3 agrees with a naive scan at SIMD boundaries" {
    inline for (.{ false, true }) |fold| {
        try run(.{
            .patterns = &.{ "alpha", "beta", "gamma" },
            .alphabet = "aAbBeEtTpPlLgGmM_",
            .fold = fold,
            .edges = true,
        });
    }
}

test "prefilter Teddy1 agrees with a naive scan at SIMD boundaries" {
    inline for (.{ false, true }) |fold| {
        try run(.{
            .patterns = &.{ "a", "b", "c", "d", "e" },
            .alphabet = "aAbBcCdDeEx",
            .fold = fold,
            .edges = true,
        });
    }
}

test "prefilter Teddy2 agrees with a naive scan at SIMD boundaries" {
    inline for (.{ false, true }) |fold| {
        try run(.{
            .patterns = &.{ "aa", "bb", "cc", "dd", "ee" },
            .alphabet = "aAbBcCdDeEx",
            .fold = fold,
            .edges = true,
        });
    }
}

test "prefilter Teddy3 agrees with a naive scan at SIMD boundaries" {
    inline for (.{ false, true }) |fold| {
        try run(.{
            .patterns = &.{ "aaa", "bbb", "ccc", "ddd", "eee" },
            .alphabet = "aAbBcCdDeEx",
            .fold = fold,
            .edges = true,
        });
    }
}

test "agrees with a naive scan: more than eight patterns" {
    try run(.{
        .patterns = &.{
            "alpha", "beta", "gamma", "delta", "epsilon",
            "zeta",  "eta",  "theta", "iota",  "kappa",
        },
        .alphabet = "aAbBeEtTpPlLgGdDzZiIkK_",
        .fold = true,
        .edges = true,
    });
}

test "agrees with a naive scan: punctuation adjacent to letters" {
    try run(.{
        .patterns = &.{ "@a", "[b", "`c", "{d", "a@", "b[", "c`", "d{", "@", "{" },
        .alphabet = "aAbBcCdD@[`{_",
        .fold = true,
        .edges = true,
    });
}
