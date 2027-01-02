//! SIMD candidate search for small pattern sets.
//!
//! The prefilter only runs at the automaton's start state. A reported offset
//! is a possible pattern start, never a confirmed match; the ordinary
//! Aho-Corasick transition and output logic remains authoritative. The nibble
//! table design follows BurntSushi's Teddy prefilter, and the one-, two-, and
//! three-byte special cases follow the memchr crate. No code is copied.

const std = @import("std");
const ascii = std.ascii;
const testing = std.testing;
const builtin = @import("builtin");

const lanes = 16;
const Bytes = @Vector(lanes, u8);
const Bits = @Vector(lanes, bool);

fn targetHasSsse3() bool {
    return (builtin.cpu.arch == .x86_64 or builtin.cpu.arch == .x86) and
        comptime std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
}

fn targetHasNeon() bool {
    return builtin.cpu.arch == .aarch64 and
        comptime std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
}

const has_ssse3 = targetHasSsse3();
const has_neon = targetHasNeon();
const has_byte_shuffle = has_ssse3 or has_neon;

const Prefilter = @This();

pub const Kind = enum {
    none,
    memchr1,
    memchr2,
    memchr3,
    teddy1,
    teddy2,
    teddy3,
};

const NibbleMasks = struct {
    lo: [lanes]u8,
    hi: [lanes]u8,
};

kind: Kind,
needles: [3]u8,
case_insensitive: bool,
fold_ascii: bool,
masks: [3]NibbleMasks,

/// Build a prefilter for at most 64 non-empty patterns. Patterns are folded
/// here, so callers can pass their original pattern bytes.
pub fn init(patterns: []const []const u8, case_insensitive: bool) Prefilter {
    @setEvalBranchQuota(10_000_000);
    var out: Prefilter = .{
        .kind = .none,
        .needles = @splat(0),
        .case_insensitive = case_insensitive,
        .fold_ascii = false,
        .masks = @splat(.{ .lo = @splat(0), .hi = @splat(0) }),
    };
    if (patterns.len == 0 or patterns.len > 64) return out;

    var min_len: usize = std.math.maxInt(usize);
    var needle_count: usize = 0;
    for (patterns) |pattern| {
        if (pattern.len == 0) return out;
        min_len = @min(min_len, pattern.len);
        if (needle_count <= 3) {
            const first = fold(pattern[0], case_insensitive);
            var seen = false;
            for (out.needles[0..needle_count]) |needle| {
                if (needle == first) seen = true;
            }
            if (!seen) {
                if (needle_count == 3) {
                    needle_count = 4;
                } else {
                    out.needles[needle_count] = first;
                    needle_count += 1;
                }
            }
        }
    }

    if (needle_count <= 3) {
        out.kind = switch (needle_count) {
            1 => .memchr1,
            2 => .memchr2,
            3 => .memchr3,
            else => unreachable,
        };
        out.fold_ascii = case_insensitive;
        for (out.needles[0..needle_count]) |needle| {
            if (!ascii.isAlphabetic(needle)) out.fold_ascii = false;
        }
        return out;
    }

    // Teddy needs a hardware byte shuffle. Its scalar table lookup is slower
    // than the ordinary automaton, so other targets use no Teddy prefilter.
    if (!has_byte_shuffle) return out;

    const fingerprint_len: usize = @min(min_len, @as(usize, 3));
    out.kind = switch (fingerprint_len) {
        1 => .teddy1,
        2 => .teddy2,
        3 => .teddy3,
        else => unreachable,
    };
    for (patterns, 0..) |pattern, id| {
        const bucket: u3 = @intCast(id % 8);
        const bit = @as(u8, 1) << bucket;
        for (0..fingerprint_len) |j| {
            const byte = fold(pattern[j], case_insensitive);
            add(&out.masks[j], byte, bit);
            if (case_insensitive and ascii.isAlphabetic(byte)) {
                add(&out.masks[j], ascii.toUpper(byte), bit);
            }
        }
    }
    return out;
}

fn fold(byte: u8, case_insensitive: bool) u8 {
    return if (case_insensitive) ascii.toLower(byte) else byte;
}

fn add(masks: *NibbleMasks, byte: u8, bit: u8) void {
    masks.lo[byte & 0x0f] |= bit;
    masks.hi[byte >> 4] |= bit;
}

pub fn enabled(self: *const Prefilter) bool {
    return self.kind != .none;
}

/// Return the first possible pattern start at or after `start`. There are no
/// false negatives, but Teddy can report a candidate whose bucket matches
/// while none of its actual patterns do.
pub fn find(self: *const Prefilter, haystack: []const u8, start: usize) ?usize {
    if (start >= haystack.len) return null;
    return switch (self.kind) {
        .none => start,
        .memchr1 => findByteKind(1, self, haystack, start),
        .memchr2 => findByteKind(2, self, haystack, start),
        .memchr3 => findByteKind(3, self, haystack, start),
        .teddy1 => findTeddy(1, &self.masks, haystack, start),
        .teddy2 => findTeddy(2, &self.masks, haystack, start),
        .teddy3 => findTeddy(3, &self.masks, haystack, start),
    };
}

fn findByteKind(
    comptime count: usize,
    self: *const Prefilter,
    haystack: []const u8,
    start: usize,
) ?usize {
    if (self.fold_ascii) return findBytes(count, true, false, self.needles, haystack, start);
    if (self.case_insensitive) return findBytes(count, false, true, self.needles, haystack, start);
    return findBytes(count, false, false, self.needles, haystack, start);
}

fn findBytes(
    comptime count: usize,
    comptime fold_ascii: bool,
    comptime case_insensitive: bool,
    needles: [3]u8,
    haystack: []const u8,
    start: usize,
) ?usize {
    var at = start;
    while (at + lanes <= haystack.len) : (at += lanes) {
        const chunk: Bytes = haystack[at..][0..lanes].*;
        const folded = if (fold_ascii) chunk | @as(Bytes, @splat(0x20)) else chunk;
        var cmp: Bits = folded == @as(Bytes, @splat(needles[0]));
        inline for (1..count) |j| {
            cmp = cmp | (folded == @as(Bytes, @splat(needles[j])));
        }
        if (case_insensitive) {
            inline for (0..count) |j| {
                if (ascii.isAlphabetic(needles[j])) {
                    cmp = cmp | (chunk == @as(Bytes, @splat(ascii.toUpper(needles[j]))));
                }
            }
        }
        const bits: u16 = @bitCast(cmp);
        if (bits != 0) return at + @ctz(bits);
    }
    while (at < haystack.len) : (at += 1) {
        const byte = if (fold_ascii) haystack[at] | 0x20 else haystack[at];
        inline for (0..count) |j| {
            if (byte == needles[j]) return at;
            if (case_insensitive and ascii.isAlphabetic(needles[j]) and
                haystack[at] == ascii.toUpper(needles[j])) return at;
        }
    }
    return null;
}

fn findTeddy(
    comptime count: usize,
    masks: *const [3]NibbleMasks,
    haystack: []const u8,
    start: usize,
) ?usize {
    var at = start;
    while (at + lanes + count - 1 <= haystack.len) : (at += lanes) {
        const chunk: Bytes = haystack[at..][0..lanes].*;
        var candidates = fingerprint(masks[0], chunk);
        inline for (1..count) |j| {
            const next: Bytes = haystack[at + j ..][0..lanes].*;
            candidates &= fingerprint(masks[j], next);
        }
        if (@reduce(.Or, candidates) != 0) {
            const bits: u16 = @bitCast(candidates != @as(Bytes, @splat(0)));
            return at + @ctz(bits);
        }
    }
    while (at + count <= haystack.len) : (at += 1) {
        var candidates = scalarFingerprint(&masks[0], haystack[at]);
        inline for (1..count) |j| {
            candidates &= scalarFingerprint(&masks[j], haystack[at + j]);
        }
        if (candidates != 0) return at;
    }
    return null;
}

fn fingerprint(masks: NibbleMasks, chunk: Bytes) Bytes {
    const lo = lookup(masks.lo, chunk & @as(Bytes, @splat(0x0f)));
    const hi = lookup(masks.hi, chunk >> @as(Bytes, @splat(4)));
    return lo & hi;
}

fn scalarFingerprint(masks: *const NibbleMasks, byte: u8) u8 {
    return masks.lo[byte & 0x0f] & masks.hi[byte >> 4];
}

/// A 16-entry byte table lookup is one NEON tbl instruction on aarch64 and
/// one pshufb on x86 with SSSE3. Comptime evaluation uses the scalar form.
fn lookup(table: [lanes]u8, indices: Bytes) Bytes {
    if (!@inComptime()) {
        if (has_neon) {
            const table_vec: Bytes = @bitCast(table);
            return asm ("tbl %[out].16b, { %[table].16b }, %[indices].16b"
                : [out] "=w" (-> Bytes),
                : [table] "w" (table_vec),
                  [indices] "w" (indices),
            );
        }
        if (has_ssse3) {
            const table_vec: Bytes = @bitCast(table);
            return asm ("pshufb %[indices], %[out]"
                : [out] "=&x" (-> Bytes),
                : [indices] "x" (indices),
                  [table] "0" (table_vec),
            );
        }
    }
    const index_array: [lanes]u8 = @bitCast(indices);
    var out: [lanes]u8 = undefined;
    for (&out, 0..) |*byte, i| byte.* = table[index_array[i]];
    return out;
}

test "memchr tiers find exact candidates with ASCII folding" {
    const sensitive = init(&.{ "Alpha", "beta", "gamma" }, false);
    try testing.expectEqual(Kind.memchr3, sensitive.kind);
    try testing.expectEqual(@as(?usize, 3), sensitive.find("xxxAlphabet", 0));
    try testing.expect(sensitive.find("xxxalphae", 0) == null);

    const insensitive = init(&.{ "Alpha", "beta", "gamma" }, true);
    try testing.expectEqual(Kind.memchr3, insensitive.kind);
    try testing.expectEqual(@as(?usize, 3), insensitive.find("xxxALPHABET", 0));
    try testing.expectEqual(@as(?usize, 16), insensitive.find("0123456789______B", 0));
}

test "memchr folds letters when another needle is punctuation" {
    const p = init(&.{ "alpha", "_beta" }, true);
    try testing.expectEqual(Kind.memchr2, p.kind);
    try testing.expect(!p.fold_ascii);
    try testing.expectEqual(@as(?usize, 16), p.find("xxxxxxxxxxxxxxxxALPHA", 0));
    try testing.expectEqual(@as(?usize, 17), p.find("xxxxxxxxxxxxxxxxX_BETA", 0));
}

test "Teddy masks include both ASCII cases" {
    const p = init(&.{ "Apple", "boat", "cart", "drill" }, true);
    if (!has_byte_shuffle) {
        try testing.expectEqual(Kind.none, p.kind);
        return;
    }
    try testing.expectEqual(Kind.teddy3, p.kind);
    for ("aA") |byte| {
        try testing.expect(scalarFingerprint(&p.masks[0], byte) != 0);
    }
    for ("pP") |byte| {
        try testing.expect(scalarFingerprint(&p.masks[1], byte) != 0);
    }
    try testing.expect(scalarFingerprint(&p.masks[1], 'z') == 0);
    try testing.expectEqual(@as(?usize, 16), p.find("xxxxxxxxxxxxxxxxAPPlE", 0));
    try testing.expect(p.find("xxxxxxxxxxxxxxxxzzzz", 0) == null);
}

test "Teddy uses the shortest pattern even after choosing its tier" {
    const p = init(&.{ "aaaa", "bbbb", "cccc", "dddd", "e" }, false);
    if (!has_byte_shuffle) {
        try testing.expectEqual(Kind.none, p.kind);
        return;
    }
    try testing.expectEqual(Kind.teddy1, p.kind);
    try testing.expectEqual(@as(?usize, 16), p.find("xxxxxxxxxxxxxxxxe", 0));
}

test "Teddy supports 64 patterns and larger sets use no prefilter" {
    var storage: [65][2]u8 = undefined;
    var patterns: [65][]const u8 = undefined;
    for (&storage, &patterns, 0..) |*bytes, *pattern, i| {
        bytes.* = .{ @intCast(i), 'x' };
        pattern.* = bytes;
    }
    const full = init(patterns[0..64], false);
    if (!has_byte_shuffle) {
        try testing.expectEqual(Kind.none, full.kind);
        return;
    }
    try testing.expectEqual(Kind.teddy2, full.kind);
    try testing.expectEqual(@as(?usize, 16), full.find("xxxxxxxxxxxxxxxx?x", 0));
    const too_many = init(&patterns, false);
    try testing.expectEqual(Kind.none, too_many.kind);
}

test "one- and two-byte Teddy handle chunk boundaries and tails" {
    const one = init(&.{ "a", "b", "c", "d" }, false);
    if (!has_byte_shuffle) {
        try testing.expectEqual(Kind.none, one.kind);
        return;
    }
    try testing.expectEqual(Kind.teddy1, one.kind);
    try testing.expectEqual(@as(?usize, 15), one.find("xxxxxxxxxxxxxxxa", 0));
    try testing.expectEqual(@as(?usize, 16), one.find("xxxxxxxxxxxxxxxxb", 0));

    const two = init(&.{ "aa", "bb", "cc", "dd" }, false);
    try testing.expectEqual(Kind.teddy2, two.kind);
    try testing.expectEqual(@as(?usize, 16), two.find("xxxxxxxxxxxxxxxxbb", 0));
    try testing.expect(two.find("xxxxxxxxxxxxxxxa", 0) == null);
}
