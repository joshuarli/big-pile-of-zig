//! BPOZ-305: exercise the conservative recognizer on the original source
//! workloads, not only on hand-built instruction sequences.

const std = @import("std");
const zxsh = @import("zxsh.zig");
const scalar_plan = @import("scalar_plan.zig");
const ir = zxsh.ir;
const testing = std.testing;

// Vendored POSIX regex objects need the existing shims even with eval unlinked.
comptime {
    _ = @import("posix-regex");
}

const Fixture = struct {
    name: []const u8,
    source: []const u8,
};

const indexed: []const Fixture = &.{
    .{ .name = "byte-at-64.xsh", .source = @embedFile("scalar_plan_fixtures/byte-at-64.xsh") },
    .{ .name = "byte-at-4096.xsh", .source = @embedFile("scalar_plan_fixtures/byte-at-4096.xsh") },
};

const direct: []const Fixture = &.{
    .{ .name = "byte-iter-64.xsh", .source = @embedFile("scalar_plan_fixtures/byte-iter-64.xsh") },
    .{ .name = "byte-iter-4096.xsh", .source = @embedFile("scalar_plan_fixtures/byte-iter-4096.xsh") },
};

const range_sum: []const Fixture = &.{
    .{ .name = "range-sum-64.xsh", .source = @embedFile("scalar_plan_fixtures/range-sum-64.xsh") },
    .{ .name = "range-sum-4096.xsh", .source = @embedFile("scalar_plan_fixtures/range-sum-4096.xsh") },
};

fn actualCode(arena: std.mem.Allocator, fixture: Fixture) !ir.Program {
    switch (try zxsh.prepare(arena, fixture.name, fixture.source, .run)) {
        .program => |prepared| {
            try testing.expectEqual(zxsh.verify.Result.ok, try zxsh.verify.verify(testing.allocator, prepared.ir));
            return prepared.ir;
        },
        .rejected => |rejected| {
            for (rejected.diagnostics) |d| std.debug.print("{s}: {s} {s}\n", .{ fixture.name, d.code, d.message });
            return error.UnexpectedSourceRejection;
        },
    }
}

const Backedge = struct { target: u32, pc: u32 };

fn backedge(code: []const ir.Inst) !Backedge {
    var result: ?Backedge = null;
    for (code, 0..) |inst, pc| {
        if (inst.op != .jump or inst.a >= pc) continue;
        if (result != null) return error.MultipleBackedges;
        result = .{ .target = inst.a, .pc = @intCast(pc) };
    }
    return result orelse error.NoBackedge;
}

fn expectOperations(code: []const ir.Inst, expected: []const ir.Op) !void {
    try testing.expectEqual(expected.len, code.len);
    for (code, expected) |row, op| try testing.expectEqual(op, row.op);
}

const Kind = enum { indexed, direct, range_sum };

fn expectCanonical(program: ir.Program, code: []const ir.Inst, pc: u32) !void {
    try testing.expect(pc < code.len);
    try testing.expectEqual(null, scalar_plan.recognize(program, 0, pc));
}

fn expectPlan(fixture: Fixture, kind: Kind) !void {
    errdefer std.debug.print("fixture: {s}\n", .{fixture.name});
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try actualCode(state.allocator(), fixture);
    try testing.expectEqual(@as(usize, 1), program.functions.len);
    const entry = program.functions[0];
    const code = program.code[entry.code.start..entry.code.end()];
    const loop = try backedge(code);

    const boundary = code[loop.pc + 1];
    try testing.expectEqual(ir.Op.jump, boundary.op);
    try testing.expectEqual(ir.block_end, boundary.c);
    try testing.expectEqual(loop.pc + 2, boundary.a);
    try expectCanonical(program, code, loop.pc + 1);

    const assertion_boundary: u32 = @intCast(code.len - 2);
    try testing.expectEqual(ir.block_end, code[assertion_boundary].c);
    try expectCanonical(program, code, assertion_boundary);
    const rows = code[loop.target .. loop.pc + 1];
    switch (kind) {
        .indexed => {
            try testing.expectEqual(@as(usize, 28), rows.len);
            const byte_at = for (rows, 0..) |row, pc| {
                if (row.op == .str_byte_at) break pc;
            } else return error.NoByteAt;
            try expectOperations(rows[byte_at..][0..7], &.{ .str_byte_at, .is_null, .branch, .const_int, .copy, .jump, .unwrap });
            for (byte_at..byte_at + 7) |offset| try expectCanonical(program, code, loop.target + @as(u32, @intCast(offset)));
        },
        .direct => try expectOperations(rows, &.{ .lt, .branch, .bytes_get, .scope_enter, .check_global_write, .load_global, .add, .store_global, .scope_leave, .inc, .jump }),
        .range_sum => {
            try expectOperations(rows, &.{ .ne, .branch, .copy, .scope_enter, .check_global_write, .load_global, .add, .store_global, .scope_leave, .add, .jump });
            try testing.expectEqual(ir.Op.neg, code[loop.target - 1].op);
            try expectCanonical(program, code, loop.target - 1);
        },
    }

    var motifs: [3]u32 = @splat(0);
    var front: u32 = 0;
    var logical: u32 = 0;
    var pc = loop.target;
    while (pc <= loop.pc) {
        defer front += 1;
        if (scalar_plan.recognize(program, 0, pc)) |plan| {
            try testing.expectEqual(pc, plan.first_pc);
            try testing.expectEqual(@as(u32, 0), plan.function);
            try testing.expect(plan.logical.len <= loop.pc - pc + 1);
            try testing.expect(plan.logical.ptr == code[pc..].ptr);
            try testing.expectEqualSlices(ir.Inst, code[pc..][0..plan.logical.len], plan.logical);
            for (plan.logical, 0..) |row, offset| {
                switch (row.op) {
                    .scope_enter, .scope_leave => return error.GroupedCleanup,
                    .jump => try testing.expectEqual(@as(u32, 0), row.c),
                    else => {},
                }
                if (offset > 0) try expectCanonical(program, code, pc + @as(u32, @intCast(offset)));
            }
            motifs[@backingInt(plan.kind)] += 1;
            pc += @intCast(plan.logical.len);
            logical += @intCast(plan.logical.len);
        } else {
            pc += 1;
            logical += 1;
        }
    }
    try testing.expectEqual(@as(u32, @intCast(rows.len)), logical);
    const want: [3]u32 = if (kind == .indexed) .{ 1, 2, 0 } else .{ 1, 1, 1 };
    try testing.expectEqual(want, motifs);
    try testing.expectEqual(@as(u32, if (kind == .indexed) 21 else 6), front);
}

test "scalar tracelet plans verified indexed byte-at without optional fusion" {
    for (indexed) |fixture| try expectPlan(fixture, .indexed);
}

test "scalar tracelet plans verified direct Bytes without skipping rows" {
    for (direct) |fixture| try expectPlan(fixture, .direct);
}

test "scalar tracelet plans verified integer range without grouping setup" {
    for (range_sum) |fixture| try expectPlan(fixture, .range_sum);
}

test "scalar tracelet refuses alternative block jump modes and targets" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const original = try actualCode(arena, direct[0]);
    const mutated = try arena.dupe(ir.Inst, original.code);
    var program = original;
    program.code = mutated;
    const entry = original.functions[0];
    const code = mutated[entry.code.start..entry.code.end()];
    const loop = try backedge(code);
    const normal = code[loop.pc + 1];
    try testing.expect(scalar_plan.recognize(original, 0, loop.target) != null);

    code[loop.pc + 1].c = ir.comprehension_round;
    try testing.expectEqual(zxsh.verify.Result.ok, try zxsh.verify.verify(testing.allocator, program));
    try expectCanonical(program, code, loop.target);

    code[loop.pc + 1] = normal;
    code[loop.pc + 1].a = @intCast(code.len - 1); // a non-fallthrough block-end
    try testing.expectEqual(zxsh.verify.Result.ok, try zxsh.verify.verify(testing.allocator, program));
    try expectCanonical(program, code, loop.target);
}

test "scalar tracelet refuses alternative range guards, strides and entry" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const original = try actualCode(arena, range_sum[0]);
    const mutated = try arena.dupe(ir.Inst, original.code);
    var program = original;
    program.code = mutated;
    const entry = original.functions[0];
    const code = mutated[entry.code.start..entry.code.end()];
    const loop = try backedge(code);
    const guard_pc = loop.target - 2;
    const unit_pc = loop.target - 4;
    try testing.expect(scalar_plan.recognize(original, 0, loop.target) != null);

    const guard = code[guard_pc];
    code[guard_pc].b = guard.c;
    code[guard_pc].c = guard.b;
    try testing.expectEqual(zxsh.verify.Result.ok, try zxsh.verify.verify(testing.allocator, program));
    try expectCanonical(program, code, loop.target);

    code[guard_pc] = guard;
    const unit = code[unit_pc];
    const nonunit = for (program.ints, 0..) |constant, n| {
        if (constant == 64) break n;
    } else return error.NoRangeLimit;
    code[unit_pc].b = @intCast(nonunit);
    try testing.expectEqual(zxsh.verify.Result.ok, try zxsh.verify.verify(testing.allocator, program));
    try expectCanonical(program, code, loop.target);

    code[unit_pc] = unit;
    code[loop.pc].a = loop.target - 3;
    try testing.expectEqual(zxsh.verify.Result.ok, try zxsh.verify.verify(testing.allocator, program));
    try expectCanonical(program, code, loop.target);
}
