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

fn expectRefusal(fixture: Fixture, kind: Kind) !void {
    errdefer std.debug.print("fixture: {s}\n", .{fixture.name});
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try actualCode(state.allocator(), fixture);
    try testing.expectEqual(@as(usize, 1), program.functions.len);
    const entry = program.functions[0];
    const code = program.code[entry.code.start..entry.code.end()];
    const loop = try backedge(code);

    // All three sources retain the ordinary boundary after the loop; the
    // unchanged whole-function recognizer refuses its nonzero jump mode.
    const boundary = code[loop.pc + 1];
    try testing.expectEqual(ir.Op.jump, boundary.op);
    try testing.expectEqual(ir.block_end, boundary.c);
    try testing.expectEqual(loop.pc + 2, boundary.a);

    const rows = code[loop.target .. loop.pc + 1];
    switch (kind) {
        .indexed => {
            // Lexical IR includes both paths. The optional fallback and
            // success arm are intentionally not joined into a tracelet.
            try testing.expectEqual(@as(usize, 28), rows.len);
            const byte_at = for (rows, 0..) |row, pc| {
                if (row.op == .str_byte_at) break pc;
            } else return error.NoByteAt;
            try expectOperations(rows[byte_at..][0..7], &.{ .str_byte_at, .is_null, .branch, .const_int, .copy, .jump, .unwrap });
        },
        .direct => try expectOperations(rows, &.{ .lt, .branch, .bytes_get, .scope_enter, .check_global_write, .load_global, .add, .store_global, .scope_leave, .inc, .jump }),
        .range_sum => {
            try expectOperations(rows, &.{ .ne, .branch, .copy, .scope_enter, .check_global_write, .load_global, .add, .store_global, .scope_leave, .add, .jump });
            // Even before the loop boundary, range setup includes a real
            // stride negation outside the current admission whitelist.
            try testing.expectEqual(ir.Op.neg, code[loop.target - 1].op);
        },
    }
    for (loop.target..loop.pc + 1) |pc| {
        try testing.expectEqual(null, scalar_plan.recognize(program, 0, @intCast(pc)));
    }
}

test "scalar tracelet refuses verified indexed byte-at workloads" {
    for (indexed) |fixture| try expectRefusal(fixture, .indexed);
}

test "scalar tracelet refuses verified direct Bytes workloads" {
    for (direct) |fixture| try expectRefusal(fixture, .direct);
}

test "scalar tracelet refuses verified integer range workloads" {
    for (range_sum) |fixture| try expectRefusal(fixture, .range_sum);
}
