// Same harness compiles against both original and donor, with the candidate
// prefilter toggle also available as a within-binary negative control.
const std = @import("std");
const ac = @import("aho-corasick");

fn assert_spare(len: usize, index: usize) void {
    std.debug.assert(index < len);
}

fn scan(machine: anytype, hay: []u8, iterations: usize, spare_index: usize, io: std.Io) void {
    assert_spare(hay.len, spare_index);
    var sum: u64 = 0;
    const cpu0 = std.Io.Clock.cpu_process.now(io).toNanoseconds();
    const wall0 = std.Io.Clock.awake.now(io).toNanoseconds();
    for (0..iterations) |i| {
        hay[spare_index] = if (i % 2 == 0) '_' else '=';
        std.mem.doNotOptimizeAway(hay.ptr);
        var iter = machine.findIter(hay);
        var n: u64 = 0;
        while (iter.next()) |m| n +%= @as(u64, m.pattern) +% @as(u64, m.start) +% @as(u64, m.end) +% 1;
        std.mem.doNotOptimizeAway(n);
        sum +%= n;
    }
    const cpu1 = std.Io.Clock.cpu_process.now(io).toNanoseconds();
    const wall1 = std.Io.Clock.awake.now(io).toNanoseconds();
    std.debug.print("{d},{d},{d}\n", .{ cpu1 - cpu0, wall1 - wall0, sum });
}

fn bench(comptime patterns: []const []const u8, comptime enabled: bool, engine: []const u8, hay: []u8, iterations: usize, init: std.process.Init) !void {
    const opts: ac.Options = if (@hasField(ac.Options, "prefilter")) .{ .prefilter = enabled } else .{};
    if (std.mem.eql(u8, engine, "matcher")) {
        const Matcher = ac.Matcher(patterns, opts);
        scan(Matcher, hay, iterations, hay.len - 1, init.io);
    } else if (std.mem.eql(u8, engine, "nfa")) {
        var automaton = try ac.Automaton.init(init.gpa, patterns, opts);
        defer automaton.deinit();
        scan(&automaton, hay, iterations, hay.len - 1, init.io);
    } else if (std.mem.eql(u8, engine, "dfa")) {
        var dfa = try ac.Dfa.init(init.gpa, patterns, opts);
        defer dfa.deinit();
        scan(&dfa, hay, iterations, hay.len - 1, init.io);
    } else return error.BadEngine;
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 5) return error.BadArguments;
    const mode = args[1];
    const engine = args[2];
    const workload = args[3];
    const count = try std.fmt.parseInt(usize, args[4], 10);
    var hay: [102400]u8 = @splat('_');
    const five: []const []const u8 = &.{ "alpha", "beta", "gamma", "delta", "epsilon" };
    const one: []const []const u8 = &.{"alpha"};
    if (std.mem.eql(u8, workload, "dense5") or std.mem.eql(u8, workload, "near5")) {
        const word = if (std.mem.eql(u8, workload, "dense5")) "alpha___" else "alphx___";
        var i: usize = 0;
        while (i + word.len <= hay.len) : (i += word.len) @memcpy(hay[i..][0..word.len], word);
    } else if (std.mem.eql(u8, workload, "sparse5") or std.mem.eql(u8, workload, "sparse1")) {
        var i: usize = 507;
        while (i + 5 <= hay.len) : (i += 4096) @memcpy(hay[i..][0..5], "alpha");
    } else if (!std.mem.eql(u8, workload, "miss5")) return error.BadWorkload;
    if (std.mem.eql(u8, workload, "sparse1")) {
        if (std.mem.eql(u8, mode, "on")) try bench(one, true, engine, &hay, count, init) else try bench(one, false, engine, &hay, count, init);
    } else {
        if (std.mem.eql(u8, mode, "on")) try bench(five, true, engine, &hay, count, init) else try bench(five, false, engine, &hay, count, init);
    }
}
