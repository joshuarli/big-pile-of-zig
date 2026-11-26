//! TigerBeetle's frozen PRNG, extracted from `src/stdx/prng.zig` at
//! 7d7d78c46bdca3eeeff0ba4e435ed591ca8a397e.
//!
//! The algorithm and its call sequence are unchanged: a seed must draw the
//! same bytes after a toolchain change. TigerBeetle's own stdx-dependent
//! helpers (flag parsing, histogram snapshots, time-based fuzz iteration)
//! are not part of this extract; the frozen distributions below are the
//! values its pinned tests recorded.
const std = @import("std");
const assert = std.debug.assert;
const math = std.math;

s: [4]u64,

const PRNG = @This();

/// A less than one rational number, used to specify probabilities.
pub const Ratio = struct {
    numerator: u64,
    denominator: u64,

    pub fn zero() Ratio {
        return .{ .numerator = 0, .denominator = 1 };
    }

    pub fn format(r: Ratio, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        if (r.numerator == 0) return writer.print("0", .{});
        return writer.print("{d}/{d}", .{ r.numerator, r.denominator });
    }
};

pub fn ratio(numerator: u64, denominator: u64) Ratio {
    assert(denominator > 0);
    assert(numerator <= denominator);
    return .{ .numerator = numerator, .denominator = denominator };
}

pub fn from_seed(seed: u64) PRNG {
    var s = seed;
    return .{ .s = .{
        split_mix_64(&s),
        split_mix_64(&s),
        split_mix_64(&s),
        split_mix_64(&s),
    } };
}

fn split_mix_64(s: *u64) u64 {
    s.* +%= 0x9e3779b97f4a7c15;

    var z = s.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn next(prng: *PRNG) u64 {
    const r = math.rotl(u64, prng.s[0] +% prng.s[3], 23) +% prng.s[0];

    const t = prng.s[1] << 17;

    prng.s[2] ^= prng.s[0];
    prng.s[3] ^= prng.s[1];
    prng.s[1] ^= prng.s[2];
    prng.s[0] ^= prng.s[3];

    prng.s[2] ^= t;

    prng.s[3] = math.rotl(u64, prng.s[3], 45);

    return r;
}

pub fn fill(prng: *PRNG, target: []u8) void {
    var i: usize = 0;
    const aligned_len = target.len - (target.len & 7);

    // Complete 8 byte segments.
    while (i < aligned_len) : (i += 8) {
        var n = prng.next();
        comptime var j: usize = 0;
        inline while (j < 8) : (j += 1) {
            target[i + j] = @as(u8, @truncate(n));
            n >>= 8;
        }
    }

    // Remaining (cuts the stream).
    if (i != target.len) {
        var n = prng.next();
        while (i < target.len) : (i += 1) {
            target[i] = @as(u8, @truncate(n));
            n >>= 8;
        }
    }
}

/// Generate an unbiased, uniformly distributed integer r such that 0 ≤ r ≤ max.
pub fn int_inclusive(prng: *PRNG, Int: anytype, max: Int) Int {
    comptime assert(@typeInfo(Int).int.signedness == .unsigned);
    if (max == std.math.maxInt(Int)) {
        return prng.int(Int);
    }

    const bits = @typeInfo(Int).int.bits;
    const less_than = max + 1;

    var x = prng.int(Int);
    var m = math.mulWide(Int, x, less_than);
    var l: Int = @truncate(m);
    if (l < less_than) {
        var t = -%less_than;

        if (t >= less_than) {
            t -= less_than;
            if (t >= less_than) {
                t %= less_than;
            }
        }
        while (l < t) {
            x = prng.int(Int);
            m = math.mulWide(Int, x, less_than);
            l = @truncate(m);
        }
    }
    return @intCast(m >> bits);
}

pub const int_exclusive = @compileError("intentionally not implemented");

/// Given a slice, generates a random valid index for the slice.
pub fn index(prng: *PRNG, slice: anytype) usize {
    assert(slice.len > 0);
    return prng.int_inclusive(usize, slice.len - 1);
}

pub fn range_inclusive(prng: *PRNG, Int: type, min: Int, max: Int) Int {
    comptime assert(@typeInfo(Int).int.signedness == .unsigned);
    assert(min <= max);
    return min + prng.int_inclusive(Int, max - min);
}

/// Returns a uniformly distributed integer of type Int: fill @sizeOf(Int) bytes.
pub fn int(prng: *PRNG, Int: type) Int {
    comptime assert(@typeInfo(Int).int.signedness == .unsigned);
    if (Int == u64) return prng.next();
    if (@sizeOf(Int) < @sizeOf(u64)) return @truncate(prng.next());
    var result: @Int(.unsigned, @sizeOf(Int) * 8) = undefined;
    prng.fill(std.mem.asBytes(&result));
    return @truncate(result);
}

pub fn boolean(prng: *PRNG) bool {
    return prng.next() & 1 == 1;
}

/// Returns a Word with a single randomly-chosen bit set.
pub fn bit(prng: *PRNG, comptime Word: type) Word {
    comptime assert(@typeInfo(Word) == .int);
    comptime assert(@typeInfo(Word).int.signedness == .unsigned);
    return @as(Word, 1) << prng.int_inclusive(std.math.Log2Int(Word), @bitSizeOf(Word) - 1);
}

pub fn chance(prng: *PRNG, probability: Ratio) bool {
    assert(probability.denominator > 0);
    assert(probability.numerator <= probability.denominator);
    return prng.int_inclusive(u64, probability.denominator - 1) < probability.numerator;
}

pub fn chances(prng: *PRNG, weights: anytype) std.meta.FieldEnum(@TypeOf(weights)) {
    const Enum = std.meta.FieldEnum(@TypeOf(weights));
    return enum_weighted_impl(prng, Enum, weights);
}

pub fn error_uniform(prng: *PRNG, Error: type) Error {
    const errors = @typeInfo(Error).error_set.?;
    return switch (prng.index(errors)) {
        inline 0...(errors.len - 1) => |i| @field(Error, errors[i].name),
        else => unreachable,
    };
}

pub fn enum_uniform(prng: *PRNG, Enum: type) Enum {
    const values = std.enums.values(Enum);
    return values[prng.index(values)];
}

pub fn EnumWeightsType(E: type) type {
    return std.enums.EnumFieldStruct(E, u64, null);
}

pub fn enum_weighted(prng: *PRNG, Enum: type, weights: EnumWeightsType(Enum)) Enum {
    return enum_weighted_impl(prng, Enum, weights);
}

fn enum_weighted_impl(prng: *PRNG, Enum: type, weights: anytype) Enum {
    const info = @typeInfo(Enum).@"enum";
    var total: u64 = 0;
    inline for (info.field_names) |name| {
        total += @field(weights, name);
    }
    assert(total > 0);
    var pick = prng.int_inclusive(u64, total - 1);
    inline for (info.field_names, info.field_values) |name, value| {
        const weight = @field(weights, name);
        if (pick < weight) return @as(Enum, @enumFromInt(value));
        pick -= weight;
    }
    unreachable;
}

pub fn enum_weights(
    prng: *PRNG,
    comptime Enum: type,
) EnumWeightsType(Enum) {
    const fields = comptime std.meta.fieldNames(Enum);

    var combination = PRNG.Combination.init(.{
        .total = fields.len,
        .sample = prng.range_inclusive(u32, 1, fields.len),
    });
    defer assert(combination.done());

    var weights: PRNG.EnumWeightsType(Enum) = undefined;
    inline for (fields) |field| {
        @field(weights, field) = if (combination.take(prng))
            prng.range_inclusive(u64, 1, 100)
        else
            0;
    }

    return weights;
}

pub const Combination = struct {
    total: u32,
    sample: u32,

    taken: u32,
    seen: u32,

    pub fn init(options: struct { total: u32, sample: u32 }) Combination {
        assert(options.sample <= options.total);
        return .{
            .total = options.total,
            .sample = options.sample,
            .taken = 0,
            .seen = 0,
        };
    }

    pub fn done(combination: *const Combination) bool {
        return combination.taken == combination.sample and
            combination.seen == combination.total;
    }

    pub fn take(combination: *Combination, prng: *PRNG) bool {
        assert(combination.seen < combination.total);
        assert(combination.taken <= combination.sample);

        const n = combination.total - combination.seen;
        const k = combination.sample - combination.taken;
        const result = prng.chance(ratio(k, n));

        combination.seen += 1;
        if (result) combination.taken += 1;
        return result;
    }
};

pub const Reservoir = struct {
    total: u64,

    pub fn init() Reservoir {
        return .{ .total = 0 };
    }

    pub fn replace(reservoir: *Reservoir, prng: *PRNG, weight: u64) bool {
        reservoir.total += weight;
        return prng.chance(ratio(weight, reservoir.total));
    }
};

pub fn shuffle(prng: *PRNG, T: type, slice: []T) void {
    for (0..slice.len) |i| {
        const j = prng.int_inclusive(u64, i);
        std.mem.swap(T, &slice[i], &slice[j]);
    }
}

// The distributions below are the frozen snapshots from the pinned donor.
// They fail if the draw sequence changes with a compiler or library update.

test "frozen next and fill distributions" {
    var prng = from_seed(92);
    var distribution: [8]u64 = @splat(0);
    for (0..1000) |_| distribution[prng.next() % 8] += 1;
    try std.testing.expectEqualSlices(u64, &.{ 134, 134, 117, 121, 117, 128, 131, 118 }, &distribution);

    var bytes: [128]u8 = undefined;
    var fills: [8]u32 = @splat(0);
    var drawn = from_seed(32);
    for (0..129) |size| {
        for (0..3) |_| {
            @memset(bytes[0..size], 0);
            drawn.fill(bytes[0..size]);
            for (bytes[0..size]) |byte| fills[byte % 8] += 1;
        }
    }
    try std.testing.expectEqualSlices(u32, &.{ 3120, 3084, 3089, 3103, 3092, 3120, 3074, 3086 }, &fills);
}

test "frozen bounded draws" {
    var prng = from_seed(92);
    // The donor's u128 snapshot follows its eight u8 bounded-draw rounds on
    // the same generator; keep the draw sequence, not just the last result.
    for (0..8) |max_usize| {
        const max: u8 = @intCast(max_usize);
        var small_range: [8]u32 = @splat(0);
        for (0..100) |_| small_range[prng.int_inclusive(u8, max)] += 1;
        for (small_range[0 .. max + 1]) |seen| assert(seen > 0);
        for (small_range[max + 1 ..]) |seen| assert(seen == 0);
    }
    var wide: [8]u32 = @splat(0);
    for (0..1000) |_| wide[@intCast(prng.int_inclusive(u128, 7))] += 1;
    try std.testing.expectEqualSlices(u32, &.{ 123, 127, 115, 125, 125, 139, 111, 135 }, &wide);

    var large: u32 = 0;
    var small: u32 = 0;
    for (0..1000) |_| {
        if (prng.int_inclusive(u64, std.math.maxInt(u64) / 2) > std.math.maxInt(u64) / 4) large += 1 else small += 1;
    }
    try std.testing.expectEqual(@as(u32, 506), large);
    try std.testing.expectEqual(@as(u32, 494), small);
}

test "frozen index, int, boolean and bit draws" {
    var prng = from_seed(92);
    var indices: [8]u32 = @splat(0);
    for (0..100) |_| indices[prng.index(&indices)] += 1;
    try std.testing.expectEqualSlices(u32, &.{ 9, 13, 13, 11, 10, 16, 16, 12 }, &indices);

    var bytes: [8]u32 = @splat(0);
    var ints = from_seed(92);
    for (0..1000) |_| bytes[ints.int(u8) % 8] += 1;
    try std.testing.expectEqualSlices(u32, &.{ 134, 134, 117, 121, 117, 128, 131, 118 }, &bytes);

    var words: [8]u32 = @splat(0);
    var wide_ints = from_seed(92);
    for (0..1000) |_| words[@intCast(wide_ints.int(u128) % 8)] += 1;
    try std.testing.expectEqualSlices(u32, &.{ 130, 143, 107, 135, 111, 119, 132, 123 }, &words);

    var coin = from_seed(92);
    var heads: u32 = 0;
    var tails: u32 = 0;
    for (0..1000) |_| if (coin.boolean()) {
        heads += 1;
    } else {
        tails += 1;
    };
    try std.testing.expectEqual(@as(u32, 501), heads);
    try std.testing.expectEqual(@as(u32, 499), tails);

    var bits = from_seed(92);
    var hits: [8]u32 = @splat(0);
    for (0..1000) |_| {
        const word = bits.bit(u8);
        assert(@popCount(word) == 1);
        hits[@ctz(word)] += 1;
    }
    try std.testing.expectEqualSlices(u32, &.{ 134, 134, 117, 121, 117, 128, 131, 118 }, &hits);
}

test "frozen chances and enum draws" {
    var prng = from_seed(92);
    var balance: i32 = 0;
    for (0..1000) |_| {
        if (prng.chance(ratio(2, 7))) balance += 1 else balance -= 1;
        if (prng.chance(ratio(5, 7))) balance += 1 else balance -= 1;
    }
    try std.testing.expectEqual(@as(i32, 46), balance);

    var weighted = from_seed(92);
    var counts: struct { a: u32 = 0, b: u32 = 0, c: u32 = 0 } = .{};
    for (0..1000) |_| switch (weighted.chances(.{ .a = 1, .b = 3, .c = 2 })) {
        inline else => |tag| @field(counts, @tagName(tag)) += 1,
    };
    try std.testing.expectEqual(@as(u32, 166), counts.a);
    try std.testing.expectEqual(@as(u32, 475), counts.b);
    try std.testing.expectEqual(@as(u32, 359), counts.c);

    const E = enum(u8) { a, b, c = 8 };
    var uniform = from_seed(92);
    counts = .{};
    for (0..1000) |_| switch (uniform.enum_uniform(E)) {
        inline else => |tag| @field(counts, @tagName(tag)) += 1,
    };
    try std.testing.expectEqual(@as(u32, 318), counts.a);
    try std.testing.expectEqual(@as(u32, 323), counts.b);
    try std.testing.expectEqual(@as(u32, 359), counts.c);

    var by_weight = from_seed(92);
    counts = .{};
    for (0..1000) |_| switch (by_weight.enum_weighted(E, .{ .a = 0, .b = 1, .c = 2 })) {
        inline else => |tag| @field(counts, @tagName(tag)) += 1,
    };
    try std.testing.expectEqual(@as(u32, 0), counts.a);
    try std.testing.expectEqual(@as(u32, 318), counts.b);
    try std.testing.expectEqual(@as(u32, 682), counts.c);
}

test "frozen combination, reservoir and shuffle draws" {
    const pool: [7]u8 = "abcdefg".*;
    var prng = from_seed(92);
    var e_taken_count: u32 = 0;
    for (0..1000) |_| {
        var result: [3]u8 = undefined;
        var count: usize = 0;
        var combination = Combination.init(.{ .total = pool.len, .sample = 3 });
        for (pool) |x| if (combination.take(&prng)) {
            result[count] = x;
            count += 1;
        };
        assert(combination.done());
        assert(count == 3);
        e_taken_count += @intFromBool(std.mem.indexOfScalar(u8, &result, 'e') != null);
    }
    try std.testing.expectEqual(@as(u32, 432), e_taken_count);

    var chooser = from_seed(92);
    const animals: []const []const u8 = &.{ "walrus", "kiwi", "capybara", "platypus" };
    var kiwi_count: u32 = 0;
    for (0..1000) |_| {
        var reservoir = Reservoir.init();
        var pick: ?[]const u8 = null;
        for (animals) |animal| {
            if (reservoir.replace(&chooser, animal.len)) pick = animal;
        }
        assert(pick != null);
        kiwi_count += @intFromBool(std.mem.eql(u8, pick.?, "kiwi"));
    }
    try std.testing.expectEqual(@as(u32, 141), kiwi_count);

    var shuffler = from_seed(92);
    var g_first_count: u32 = 0;
    for (0..1000) |_| {
        var buffer = "abcdefg".*;
        shuffle(&shuffler, u8, &buffer);
        g_first_count += @intFromBool(buffer[0] == 'g');
    }
    try std.testing.expectEqual(@as(u32, 152), g_first_count);
}
