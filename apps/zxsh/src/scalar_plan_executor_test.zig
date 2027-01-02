//! Small ON/OFF execution differential for the proof-only compare group.
const std = @import("std");
const zxsh = @import("zxsh.zig");
const ir = zxsh.ir;
const eval = zxsh.eval;
const testing = std.testing;
const Experiment = eval.ScalarCompareExperiment;

comptime {
    _ = @import("posix-regex");
}

fn prepared(arena: std.mem.Allocator, text: []const u8) !zxsh.Prepared {
    const p = try zxsh.prepare(arena, "scalar.xsh", text, .run);
    if (p != .program) return error.PreparationRejected;
    try testing.expectEqual(zxsh.verify.Result.ok, try zxsh.verify.verify(testing.allocator, p.program.ir));
    return p;
}

const Result = struct { status: u8, stdout: []const u8, stderr: []const u8, probe: Experiment, coverage: []u8, stats: eval.Stats };

fn run(arena: std.mem.Allocator, p: zxsh.Prepared, enabled: bool, interrupt: ?u32, coverage: bool) !Result {
    return runWithHeap(arena, p, enabled, interrupt, coverage, testing.allocator);
}

fn runWithHeap(arena: std.mem.Allocator, p: zxsh.Prepared, enabled: bool, interrupt: ?u32, coverage: bool, heap: std.mem.Allocator) !Result {
    eval.shutdown.clear();
    defer eval.shutdown.clear();
    var env: std.process.Environ.Map = .init(arena);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var stats: eval.Stats = .{};
    var proof: Experiment = .{
        .enabled = enabled,
        .interrupt_before_pc = interrupt,
        .boundaries = try arena.alloc(Experiment.Boundary, 100000),
    };
    const bits = try arena.alloc(u8, eval.TestCoverage.size(p.program.ir.code));
    @memset(bits, 0);
    const status = try eval.run(arena, .{
        .gpa = heap,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &env,
        .source = p.program.source,
        .stats = &stats,
        .scalar_compare_experiment = &proof,
        .test_coverage = if (coverage) .{ .code = p.program.ir.code, .bits = bits } else null,
    }, p.program.ir);
    try testing.expect(proof.attempts + proof.rows <= proof.boundaries.len);
    return .{ .status = status, .stdout = out.written(), .stderr = err.written(), .probe = proof, .coverage = bits, .stats = stats };
}

fn same(a: Result, b: Result) !void {
    try testing.expectEqual(a.status, b.status);
    try testing.expectEqualStrings(a.stdout, b.stdout);
    try testing.expectEqualStrings(a.stderr, b.stderr);
    try testing.expectEqual(a.stats, b.stats);
    try testing.expectEqualSlices(u8, a.coverage, b.coverage);
    try testing.expectEqual(a.probe.attempts, b.probe.attempts);
    try testing.expectEqual(a.probe.rows, b.probe.rows);
    try testing.expectEqual(a.probe.interrupted, b.probe.interrupted);
    const count = a.probe.attempts + a.probe.rows;
    for (a.probe.boundaries[0..count], b.probe.boundaries[0..count]) |left, right| try testing.expectEqual(left, right);
    try testing.expectEqual(@as(usize, 0), a.probe.groups_started);
    try testing.expectEqual(@as(u64, 0), a.stats.live_bytes);
    try testing.expectEqual(@as(u64, 0), b.stats.live_bytes);
}

test "scalar compare executor matches verified ranges and exact PC observations" {
    for ([_][]const u8{ @embedFile("scalar_plan_fixtures/range-sum-64.xsh"), @embedFile("scalar_plan_fixtures/range-sum-4096.xsh") }, [_]usize{ 65, 4097 }) |text, groups| {
        var state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer state.deinit();
        const arena = state.allocator();
        const p = try prepared(arena, text);
        const off = try run(arena, p, false, null, false);
        const on = try run(arena, p, true, null, false);
        try same(off, on);
        try testing.expectEqual(@as(u8, 0), on.status);
        try testing.expectEqual(groups, on.probe.groups_started);
        try testing.expectEqual(groups, on.probe.groups_completed);
    }
}

test "scalar compare executor reenters canonical boundary on an interrupt" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var p = try prepared(arena, @embedFile("scalar_plan_fixtures/range-sum-64.xsh"));
    const f = p.program.ir.functions[0];
    const mutable = try arena.dupe(ir.Inst, p.program.ir.code);
    const code = mutable[f.code.start..f.code.end()];
    const branch = for (code, 0..) |row, n| {
        if (row.op == .ne and code[n + 1].op == .branch) break n + 1;
    } else return error.MissingCompare;
    code[branch].checkpoint = true;
    p.program.ir.code = mutable;
    try testing.expectEqual(zxsh.verify.Result.ok, try zxsh.verify.verify(testing.allocator, p.program.ir));
    const off = try run(arena, p, false, @intCast(branch), false);
    const on = try run(arena, p, true, @intCast(branch), false);
    try same(off, on);
    try testing.expect(on.probe.interrupted);
    try testing.expect(on.status != 0);
    try testing.expectEqual(@as(usize, 1), on.probe.groups_started);
    try testing.expectEqual(@as(usize, 0), on.probe.groups_completed);
}

test "scalar compare executor preserves coverage using canonical fallback" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const p = try prepared(arena, @embedFile("scalar_plan_fixtures/range-sum-64.xsh"));
    const off = try run(arena, p, false, null, true);
    const on = try run(arena, p, true, null, true);
    try same(off, on);
    try testing.expectEqual(@as(u8, 0), on.status);
    try testing.expectEqual(@as(usize, 0), on.probe.groups_started);
    try testing.expect(std.mem.count(u8, on.coverage, &.{0}) != on.coverage.len);
}

fn runBytes(arena: std.mem.Allocator, p: zxsh.Prepared, enabled: bool, input: []const u8) !Result {
    const saved = std.c.dup(0);
    if (saved < 0) return error.DupStdin;
    defer {
        _ = std.c.dup2(saved, 0);
        _ = std.c.close(saved);
    }
    var fds: [2]std.posix.fd_t = undefined;
    if (std.c.pipe(&fds) != 0) return error.CreatePipe;
    defer _ = std.c.close(fds[0]);
    errdefer {
        if (fds[1] >= 0) _ = std.c.close(fds[1]);
    }
    const count = std.c.write(fds[1], input.ptr, input.len);
    try testing.expectEqual(@as(isize, @intCast(input.len)), count);
    _ = std.c.close(fds[1]);
    fds[1] = -1;
    try testing.expectEqual(@as(c_int, 0), std.c.dup2(fds[0], 0));
    return run(arena, p, enabled, null, false);
}

test "scalar compare executor direct Bytes reaches both branch arms while indexed stays canonical" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var input: [64]u8 = @splat(100);
    input[63] = 21; // synthetic input, exact archived assertion sum 6321
    for ([_][]const u8{ @embedFile("scalar_plan_fixtures/byte-iter-64.xsh"), @embedFile("scalar_plan_fixtures/byte-at-64.xsh") }, [_]usize{ 65, 0 }) |text, want| {
        const p = try prepared(arena, text);
        const off = try runBytes(arena, p, false, &input);
        const on = try runBytes(arena, p, true, &input);
        try same(off, on);
        try testing.expectEqual(@as(u8, 0), on.status);
        try testing.expectEqual(want, on.probe.groups_started);
        try testing.expectEqual(want, on.probe.groups_completed);
    }
    const p = try prepared(arena, @embedFile("scalar_plan_fixtures/byte-iter-64.xsh"));
    const off = try runBytes(arena, p, false, "");
    const on = try runBytes(arena, p, true, "");
    try same(off, on);
    try testing.expect(on.status != 0);
    try testing.expectEqual(@as(usize, 1), on.probe.groups_completed);
}

fn allFailures(heap: std.mem.Allocator, p: zxsh.Prepared, enabled: bool) !void {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const result = try runWithHeap(state.allocator(), p, enabled, null, false, heap);
    try testing.expectEqual(@as(u8, 0), result.status);
    try testing.expectEqual(@as(usize, if (enabled) 65 else 0), result.probe.groups_completed);
}

test "scalar compare executor retains allocator failure census with zero plan allocation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const p = try prepared(state.allocator(), @embedFile("scalar_plan_fixtures/range-sum-64.xsh"));
    try testing.checkAllAllocationFailures(testing.allocator, allFailures, .{ p, false });
    try testing.checkAllAllocationFailures(testing.allocator, allFailures, .{ p, true });
}
