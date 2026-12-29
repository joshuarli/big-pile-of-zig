//! Input classification and statistics for the native qualification screen.
//! This is a bounded test harness, not a constant-time certification.

const std = @import("std");

pub const Operation = enum {
    x25519,
    chacha20_poly1305,
    aes_256_gcm,
    sha256_repeatability,

    pub fn label(self: Operation) []const u8 {
        return switch (self) {
            .x25519 => "x25519",
            .chacha20_poly1305 => "chacha20-poly1305",
            .aes_256_gcm => "aes-256-gcm",
            .sha256_repeatability => "sha256",
        };
    }

    pub fn kind(self: Operation) []const u8 {
        return if (self == .sha256_repeatability) "repeatability-only" else "fixed-versus-varied-secret";
    }
};

pub const Input = union(Operation) {
    x25519: [32]u8,
    chacha20_poly1305: [32]u8,
    aes_256_gcm: [32]u8,
    sha256_repeatability: void,
};

pub const Pair = struct {
    fixed: Input,
    varied: Input,
    varied_first: bool,
};

fn inputFor(op: Operation, secret: [32]u8) Input {
    return switch (op) {
        .x25519 => .{ .x25519 = secret },
        .chacha20_poly1305 => .{ .chacha20_poly1305 = secret },
        .aes_256_gcm => .{ .aes_256_gcm = secret },
        .sha256_repeatability => .{ .sha256_repeatability = {} },
    };
}

/// Generate both inputs and their execution order outside the timed region.
/// The SHA row intentionally feeds identical input to both populations.
pub fn drawPair(op: Operation, fixed_secret: [32]u8, random: std.Random) Pair {
    var varied_secret: [32]u8 = undefined;
    random.bytes(&varied_secret);
    return .{
        .fixed = inputFor(op, fixed_secret),
        .varied = inputFor(op, varied_secret),
        .varied_first = random.boolean(),
    };
}

pub fn validate(iterations: usize, samples: usize) !void {
    if (iterations == 0 or samples < 2) return error.InvalidTimingParameters;
}

/// The number in the report is the actual number of operations in each
/// measured sample. A generic callback also makes that count testable.
pub inline fn repeat(iterations: usize, context: anytype, comptime run: anytype) !void {
    if (iterations == 0) return error.InvalidTimingParameters;
    for (0..iterations) |_| try run(context);
}

pub const Stats = struct {
    t: f64,
    fixed_mean: f64,
    varied_mean: f64,
};

pub fn welch(fixed: []const u64, varied: []const u64) !Stats {
    if (fixed.len < 2 or fixed.len != varied.len) return error.InvalidTimingParameters;
    var a: f64 = 0;
    var b: f64 = 0;
    for (fixed, varied) |x, y| {
        a += @floatFromInt(x);
        b += @floatFromInt(y);
    }
    const n: f64 = @floatFromInt(fixed.len);
    const am = a / n;
    const bm = b / n;
    var av: f64 = 0;
    var bv: f64 = 0;
    for (fixed, varied) |x, y| {
        const dx = @as(f64, @floatFromInt(x)) - am;
        const dy = @as(f64, @floatFromInt(y)) - bm;
        av += dx * dx;
        bv += dy * dy;
    }
    const se = @sqrt((av + bv) / (n - 1) / n);
    if (se == 0 or !std.math.isFinite(se)) return error.DegenerateTimingDistribution;
    const t = (am - bm) / se;
    if (!std.math.isFinite(t)) return error.DegenerateTimingDistribution;
    return .{ .t = t, .fixed_mean = am, .varied_mean = bm };
}

pub const Verdict = enum {
    below_threshold,
    threshold_exceeded,
    control_stable,
    control_unstable,
};

pub fn verdict(op: Operation, stats: Stats) !Verdict {
    if (!std.math.isFinite(stats.t)) return error.DegenerateTimingDistribution;
    const exceeded = @abs(stats.t) > 10.0;
    if (op == .sha256_repeatability) return if (exceeded) .control_unstable else .control_stable;
    return if (exceeded) .threshold_exceeded else .below_threshold;
}

pub fn render(alloc: std.mem.Allocator, op: Operation, iterations: usize, samples: usize, stats: Stats) ![]u8 {
    try validate(iterations, samples);
    const n: f64 = @floatFromInt(iterations);
    return std.fmt.allocPrint(alloc, "qualification: timing {s} kind={s} iterations={d} samples_per_class={d} t={d:.3} fixed_ns_per_op={d:.1} varied_ns_per_op={d:.1} result={s}\n", .{
        op.label(), op.kind(), iterations, samples, stats.t, stats.fixed_mean / n, stats.varied_mean / n, @tagName(try verdict(op, stats)),
    });
}

test "timing classes carry real operation inputs and mix execution order" {
    const testing = std.testing;
    const fixed: [32]u8 = @splat(0x42);
    const choices = [_]Operation{ .x25519, .chacha20_poly1305, .aes_256_gcm, .sha256_repeatability };
    for (choices) |op| {
        var actual_prng: std.Random.DefaultPrng = .init(0xb0f27);
        var expected_prng: std.Random.DefaultPrng = .init(0xb0f27);
        var fixed_first = false;
        var varied_first = false;
        for (0..64) |_| {
            var expected: [32]u8 = undefined;
            expected_prng.random().bytes(&expected);
            const expected_order = expected_prng.random().boolean();
            const pair = drawPair(op, fixed, actual_prng.random());
            try testing.expectEqual(op, std.meta.activeTag(pair.fixed));
            try testing.expectEqual(op, std.meta.activeTag(pair.varied));
            try testing.expectEqual(expected_order, pair.varied_first);
            fixed_first = fixed_first or !pair.varied_first;
            varied_first = varied_first or pair.varied_first;
            switch (op) {
                .x25519 => {
                    try testing.expectEqual(fixed, pair.fixed.x25519);
                    try testing.expectEqual(expected, pair.varied.x25519);
                    try testing.expect(!std.mem.eql(u8, &fixed, &pair.varied.x25519));
                },
                .chacha20_poly1305 => {
                    try testing.expectEqual(fixed, pair.fixed.chacha20_poly1305);
                    try testing.expectEqual(expected, pair.varied.chacha20_poly1305);
                    try testing.expect(!std.mem.eql(u8, &fixed, &pair.varied.chacha20_poly1305));
                },
                .aes_256_gcm => {
                    try testing.expectEqual(fixed, pair.fixed.aes_256_gcm);
                    try testing.expectEqual(expected, pair.varied.aes_256_gcm);
                    try testing.expect(!std.mem.eql(u8, &fixed, &pair.varied.aes_256_gcm));
                },
                .sha256_repeatability => {},
            }
        }
        try testing.expect(fixed_first and varied_first);
    }
}

fn countOperation(count: *usize) !void {
    count.* += 1;
}

test "timing iterations are actual callback invocations" {
    var count: usize = 0;
    try repeat(4, &count, countOperation);
    try std.testing.expectEqual(@as(usize, 4), count);
    try std.testing.expectError(error.InvalidTimingParameters, repeat(0, &count, countOperation));
    try std.testing.expectError(error.InvalidTimingParameters, validate(1, 1));
}

test "timing statistics cannot pass a degenerate population" {
    const testing = std.testing;
    const fixed = [_]u64{ 10, 12 };
    const varied = [_]u64{ 20, 22 };
    const stats = try welch(&fixed, &varied);
    try testing.expectApproxEqAbs(@as(f64, -7.071067811865475), stats.t, 0.000001);
    try testing.expectEqual(@as(f64, 11), stats.fixed_mean);
    try testing.expectEqual(@as(f64, 21), stats.varied_mean);
    try testing.expectError(error.DegenerateTimingDistribution, welch(&.{ 10, 10 }, &.{ 20, 20 }));
    try testing.expectError(error.DegenerateTimingDistribution, welch(&.{ 10, 10 }, &.{ 10, 10 }));
    try testing.expectError(error.InvalidTimingParameters, welch(&.{10}, &.{20}));
    try testing.expectError(error.DegenerateTimingDistribution, verdict(.x25519, .{ .t = std.math.nan(f64), .fixed_mean = 0, .varied_mean = 0 }));
}

test "timing output distinguishes screens from identical-input controls" {
    const testing = std.testing;
    const stats = Stats{ .t = 2.5, .fixed_mean = 40, .varied_mean = 80 };
    const aead = try render(testing.allocator, .aes_256_gcm, 4, 512, stats);
    defer testing.allocator.free(aead);
    try testing.expectEqualStrings("qualification: timing aes-256-gcm kind=fixed-versus-varied-secret iterations=4 samples_per_class=512 t=2.500 fixed_ns_per_op=10.0 varied_ns_per_op=20.0 result=below_threshold\n", aead);
    const sha = try render(testing.allocator, .sha256_repeatability, 4, 512, stats);
    defer testing.allocator.free(sha);
    try testing.expectEqualStrings("qualification: timing sha256 kind=repeatability-only iterations=4 samples_per_class=512 t=2.500 fixed_ns_per_op=10.0 varied_ns_per_op=20.0 result=control_stable\n", sha);
    const exceeded = Stats{ .t = -10.01, .fixed_mean = 40, .varied_mean = 80 };
    try testing.expectEqual(Verdict.threshold_exceeded, try verdict(.chacha20_poly1305, exceeded));
    try testing.expectEqual(Verdict.control_unstable, try verdict(.sha256_repeatability, exceeded));
}
