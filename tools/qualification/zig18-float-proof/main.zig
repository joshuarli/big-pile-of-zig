//! Compares std's float parsing and formatting with the C library's, and prints
//! what it saw so that two compilers can be compared line by line.
//!
//! `check` writes one line per value to stdout and the counts of disagreements
//! with strtod and snprintf to stderr. `bench` times both directions.
//! Run it against glibc: its conversions are exact at any precision.

const std = @import("std");

extern "c" fn strtod(text: [*:0]const u8, end: ?*[*:0]u8) f64;
extern "c" fn strtof(text: [*:0]const u8, end: ?*[*:0]u8) f32;
extern "c" fn snprintf(buffer: [*]u8, len: usize, format: [*:0]const u8, ...) c_int;

const random_values = 200_000;

const edge_texts = [_][:0]const u8{
    "0",                       "-0",                       "0.0",                      "-0.0e5",
    "1",                       "0.1",                      "0.3",                      "1e23",
    "9007199254740991",        "9007199254740992",         "9007199254740993",         "9007199254740995",
    "9223372036854775807",     "9223372036854775808",      "18446744073709551615",     "18446744073709551616",
    "5e-324",                  "4.9e-324",                 "2.5e-324",                 "2.4703282292062327e-324",
    "2.4703282292062328e-324", "2.2250738585072014e-308",  "2.2250738585072011e-308",  "2.225073858507201e-308",
    "1.7976931348623157e308",  "1.7976931348623158e308",   "1.7976931348623159e308",   "1.8e308",
    "1e308",                   "1e309",                    "-1e309",                   "1e-323",
    "1e-324",                  "1e-400",                   "1e400",                    "1e99999",
    "1e-99999",                "0e99999",                  "1e15",                     "1e16",
    "1e17",                    "123456789012345680",       "1e21",                     "1e22",
    "1e-5",                    "1e-6",                     "1e-7",                     "0.00001",
    "3.4028235e38",            "3.4028236e38",             "1.1754944e-38",            "1.4e-45",
    "7e-46",                   "8.5",                      "0.500000000000000166533453693773481063544750213623046875",
    "1.00000000000000011102230246251565404236316680908203125",
    "1.00000000000000011102230246251565404236316680908203124",
    "1.00000000000000011102230246251565404236316680908203126",
    "7.2057594037927933e16",   "9.5367431640625e-7",       "6.02214076e23",            "0.000000000000000000000000000000000001",
};

const Counts = struct {
    parse64: usize = 0,
    parse32: usize = 0,
    round_trip: usize = 0,
    not_shortest: usize = 0,
    decimals2: usize = 0,
    fixed17: usize = 0,
    fixed40: usize = 0,
    values: usize = 0,
};

fn sameF64(a: f64, b: f64) bool {
    return @as(u64, @bitCast(a)) == @as(u64, @bitCast(b));
}

fn checkText(text: [:0]const u8, counts: *Counts) !void {
    if (!sameF64(try std.fmt.parseFloat(f64, text), strtod(text, null))) counts.parse64 += 1;
    const small: u32 = @bitCast(try std.fmt.parseFloat(f32, text));
    if (small != @as(u32, @bitCast(strtof(text, null)))) counts.parse32 += 1;
}

fn checkValue(out: *std.Io.Writer, value: f64, counts: *Counts) !void {
    counts.values += 1;
    var buffer: [1200]u8 = undefined;
    var other: [1200]u8 = undefined;
    const text = try std.mem.printSentinel(&buffer, "{e}", .{value}, 0);
    try out.print("{x:0>16} {s} {d}\n", .{ @as(u64, @bitCast(value)), text, value });
    try checkText(text, counts);
    if (!sameF64(try std.fmt.parseFloat(f64, text), value)) counts.round_trip += 1;

    const mantissa = text[0..std.mem.findScalar(u8, text, 'e').?];
    var digits: c_int = 0;
    for (mantissa) |byte| digits += @intFromBool(std.ascii.isDigit(byte));
    if (digits > 1) {
        const len = snprintf(&other, other.len, "%.*e", digits - 2, value);
        other[@intCast(len)] = 0;
        if (strtod(@ptrCast(&other), null) == value) counts.not_shortest += 1;
    }
    if (@abs(value) < 1e15 and @abs(value) >= 0.01) {
        const ours = try std.mem.print(&buffer, "{d:.2}", .{value});
        const len: usize = @intCast(snprintf(&other, other.len, "%.2f", value));
        if (!std.mem.eql(u8, ours, other[0..len])) counts.decimals2 += 1;
    }
    // C pads the exponent, so only the digits are compared.
    inline for (.{ .{ "{e:.16}", 16, "fixed17" }, .{ "{e:.39}", 39, "fixed40" } }) |case| {
        const ours = try std.mem.print(&buffer, case[0], .{value});
        const len: usize = @intCast(snprintf(&other, other.len, "%.*e", @as(c_int, case[1]), value));
        const theirs = other[0..len];
        const same = std.mem.eql(
            u8,
            ours[0..std.mem.findScalar(u8, ours, 'e').?],
            theirs[0..std.mem.findScalar(u8, theirs, 'e').?],
        );
        if (!same) @field(counts, case[2]) += 1;
    }
}

fn wide(comptime T: type, out: *std.Io.Writer, random: std.Random) !usize {
    var wrong: usize = 0;
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    for (0..2_000) |_| {
        var bits = random.int(Bits);
        // f80 stores the leading bit, and a value without it is not a number.
        if (T == f80) bits |= 1 << 63;
        const value: T = @bitCast(bits);
        if (!std.math.isNormal(value)) continue;
        var buffer: [128]u8 = undefined;
        const text = try std.mem.print(&buffer, "{e}", .{value});
        try out.print("{s} {s}\n", .{ @typeName(T), text });
        if (try std.fmt.parseFloat(T, text) != value) wrong += 1;
    }
    return wrong;
}

fn check(out: *std.Io.Writer) !void {
    var prng: std.Random.DefaultPrng = .init(0x20261224);
    const random = prng.random();
    var counts: Counts = .{};
    for (edge_texts) |text| {
        try checkText(text, &counts);
        const value = try std.fmt.parseFloat(f64, text);
        try out.print("{s} = {x:0>16}\n", .{ text, @as(u64, @bitCast(value)) });
        if (std.math.isFinite(value)) try checkValue(out, value, &counts);
    }
    // Neighbours of every power of ten and of two that f64 holds.
    var exponent: i32 = -323;
    while (exponent <= 308) : (exponent += 1) {
        var text: [16]u8 = undefined;
        const value = strtod(try std.mem.printSentinel(&text, "1e{d}", .{exponent}, 0), null);
        for ([_]f64{ value, std.math.nextAfter(f64, value, 0), std.math.nextAfter(f64, value, 1e308) }) |near|
            try checkValue(out, near, &counts);
    }
    exponent = -1074;
    while (exponent <= 1023) : (exponent += 1) {
        const value = std.math.ldexp(@as(f64, 1), exponent);
        for ([_]f64{ value, -std.math.nextAfter(f64, value, 0) }) |near| try checkValue(out, near, &counts);
    }
    for (0..random_values) |i| {
        const value: f64 = switch (i % 4) {
            0 => @bitCast(random.int(u64)),
            1 => @bitCast(random.int(u64) >> 12), // subnormal
            2 => @as(f64, @floatFromInt(random.int(i32))) / 1000,
            else => @floatFromInt(random.int(i64)),
        };
        if (std.math.isFinite(value)) try checkValue(out, value, &counts);
    }
    // Decimal texts, half of them just beside the midpoint of two floats.
    for (0..random_values) |i| {
        var text: [900]u8 = undefined;
        if (i % 2 == 0) {
            const made = try std.mem.printSentinel(&text, "{d}.{d}e{d}", .{
                random.int(u32), random.int(u64), random.intRangeAtMost(i32, -340, 320),
            }, 0);
            try checkText(made, &counts);
        } else {
            const low: f64 = @bitCast(random.int(u64) & 0x7fff_ffff_ffff_ffff);
            if (!std.math.isFinite(low) or @abs(low) > 1e300 or @abs(low) < 1e-280) continue;
            const high = std.math.nextAfter(f64, low, std.math.inf(f64));
            // f128 holds the midpoint exactly, and 40 digits put the text on one side of it.
            const middle = (@as(f128, low) + @as(f128, high)) / 2;
            const made = try std.mem.printSentinel(&text, "{e}", .{middle}, 0);
            try checkText(made, &counts);
        }
    }
    std.debug.print("f64: {d} values, wrong: {any}\n", .{ counts.values, counts });
    std.debug.print("f80 round trips wrong: {d}\n", .{try wide(f80, out, random)});
    std.debug.print("f128 round trips wrong: {d}\n", .{try wide(f128, out, random)});
}

fn bench(io: std.Io, gpa: std.mem.Allocator) !void {
    var prng: std.Random.DefaultPrng = .init(7);
    const count = 100_000;
    const values = try gpa.alloc(f64, count);
    const texts = try gpa.alloc([]const u8, count);
    for (values, texts) |*value, *text| {
        value.* = @bitCast(prng.random().int(u64));
        if (!std.math.isFinite(value.*)) value.* = 0.1;
        text.* = try gpa.print("{e}", .{value.*});
    }
    // Prove both arms time the same bit patterns and decimal bytes.
    var corpus_hash = std.hash.Wyhash.init(7);
    for (values, texts) |value, text| {
        corpus_hash.update(std.mem.asBytes(&@as(u64, @bitCast(value))));
        corpus_hash.update(text);
        corpus_hash.update("\x00");
    }
    std.debug.print("corpus\t{x}\t{d}\n", .{ corpus_hash.final(), count });
    var sink: u64 = 0;
    for (0..25) |_| {
        var buffer: [64]u8 = undefined;
        const start = std.Io.Clock.awake.now(io);
        for (values) |value| sink +%= (try std.mem.print(&buffer, "{e}", .{value})).len;
        const middle = std.Io.Clock.awake.now(io);
        for (texts) |text| sink +%= @bitCast(try std.fmt.parseFloat(f64, text));
        const end = std.Io.Clock.awake.now(io);
        std.debug.print("timing\t{d}\t{d}\n", .{
            start.durationTo(middle).toNanoseconds(), middle.durationTo(end).toNanoseconds(),
        });
    }
    std.mem.doNotOptimizeAway(sink);
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len == 2 and std.mem.eql(u8, args[1], "bench")) return bench(init.io, init.arena.allocator());
    if (args.len != 2 or !std.mem.eql(u8, args[1], "check")) return error.Usage;
    var buffer: [1 << 16]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try check(&stdout.interface);
    try stdout.interface.flush();
}
