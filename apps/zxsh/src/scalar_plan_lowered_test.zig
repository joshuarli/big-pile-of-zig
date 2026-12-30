//! Proof-only actual prepare/verify input for the scalar-plan experiment.
//! This root is never linked into the product or run through the evaluator.
const std = @import("std");
const zxsh = @import("zxsh.zig");
const verify = @import("verify.zig");
const ir = @import("ir.zig");
const scalar = @import("scalar_plan.zig");
const testing = std.testing;

const Shape = enum { direct, range, indexed };

fn prove(name: []const u8, text: []const u8, shape: Shape) !bool {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(text, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    std.debug.print("\nSP_CASE case={s} bytes={d} sha256={s} shape={s}\n", .{ name, text.len, &hex, @tagName(shape) });
    const prepared = try zxsh.prepare(a, name, text, .run);
    if (prepared == .rejected) {
        for (prepared.rejected.diagnostics) |d| std.debug.print("SP_REJECTION case={s} code={s} start={d} end={d}\n", .{ name, d.code, d.span.start, d.span.end });
        std.debug.print("SP_RESULT case={s} disposition=prepare-refused\n", .{name});
        return false;
    }
    const p = prepared.program.ir;
    std.debug.print("SP_PROGRAM case={s} functions={d} rows={d} slots={d} globals={d} spans={d} stages={d} exports={d} contracts={d}\n", .{
        name, p.functions.len, p.code.len, p.slot_types.len, p.global_types.len, p.spans.len, p.trace_stages.len, p.exports.len, p.module_contracts.len,
    });
    for (p.global_types, 0..) |ty, at| std.debug.print("SP_GLOBAL case={s} at={d} type={d}\n", .{ name, at, @backingInt(ty) });
    for (p.functions, 0..) |f, fi| {
        std.debug.print("SP_FUNCTION case={s} fi={d} kind={s} code_start={d} code_len={d} slots_start={d} slots_len={d} params={d} captures={d}\n", .{
            name, fi, @tagName(f.kind), f.code.start, f.code.len, f.slots.start, f.slots.len, f.params, f.captures.len,
        });
        for (p.slot_types[f.slots.start..f.slots.end()], 0..) |ty, at| std.debug.print("SP_SLOT case={s} fi={d} at={d} type={d}\n", .{ name, fi, at, @backingInt(ty) });
        for (p.code[f.code.start..f.code.end()], 0..) |inst, pc| {
            const start = if (inst.span == ir.none) ir.none else p.spans[inst.span].start;
            const end = if (inst.span == ir.none) ir.none else p.spans[inst.span].end;
            std.debug.print("SP_ROW case={s} fi={d} pc={d} op={s} a={d} b={d} c={d} d={d} checkpoint={d} span={d} start={d} end={d}\n", .{
                name, fi, pc, @tagName(inst.op), inst.a, inst.b, inst.c, inst.d, @intFromBool(inst.checkpoint), inst.span, start, end,
            });
            switch (inst.op) {
                .branch => {
                    std.debug.print("SP_EDGE case={s} fi={d} from={d} to={d} kind=branch-true\n", .{ name, fi, pc, inst.b });
                    std.debug.print("SP_EDGE case={s} fi={d} from={d} to={d} kind=branch-false\n", .{ name, fi, pc, inst.c });
                },
                .jump => std.debug.print("SP_EDGE case={s} fi={d} from={d} to={d} kind=jump\n", .{ name, fi, pc, inst.a }),
                else => {},
            }
        }
    }
    // prepare already calls verify on this exact Program. Check it afresh
    // with an independent scratch allocator before any recognition.
    switch (try verify.verify(testing.allocator, p)) {
        .ok => std.debug.print("SP_VERIFY case={s} result=ok\n", .{name}),
        .failed => |f| {
            std.debug.print("SP_VERIFY case={s} result=failed function={d} inst={d}\n", .{ name, f.function, f.inst });
            std.debug.print("SP_RESULT case={s} disposition=verify-refused\n", .{name});
            return false;
        },
    }
    const original_rows = try a.dupe(ir.Inst, p.code);
    const original_slots = try a.dupe(ir.Type, p.slot_types);
    const original_globals = try a.dupe(ir.Type, p.global_types);
    var entry: ?usize = null;
    for (p.functions, 0..) |f, fi| if (f.kind == .entry) {
        if (entry != null) {
            std.debug.print("SP_RESULT case={s} disposition=multiple-entry\n", .{name});
            return false;
        }
        entry = fi;
    };
    const fi = entry orelse {
        std.debug.print("SP_RESULT case={s} disposition=no-entry\n", .{name});
        return false;
    };
    const f = p.functions[fi];
    const code = p.code[f.code.start..f.code.end()];
    var loops: usize = 0;
    var top: usize = 0;
    var last: usize = 0;
    for (code, 0..) |inst, pc| if (inst.op == .jump and inst.a < pc) {
        loops += 1;
        top = inst.a;
        last = pc;
    };
    const rows = if (loops == 1) last - top + 1 else 0;
    var counts: [3]usize = @splat(0);
    var saved: usize = 0;
    var valid = loops == 1;
    var previous_end: usize = 0;
    for (code, 0..) |_, pc| {
        const plan = scalar.recognize(p, @intCast(fi), @intCast(pc)) orelse {
            std.debug.print("SP_CANONICAL case={s} fi={d} pc={d}\n", .{ name, fi, pc });
            continue;
        };
        const count = plan.logical.len;
        const same = count != 0 and count <= code.len - pc and
            plan.function == fi and plan.first_pc == pc and plan.logical.ptr == code[pc..].ptr;
        std.debug.print("SP_PLAN case={s} fi={d} first={d} count={d} kind={s} original={d}\n", .{
            name, fi, pc, count, @tagName(plan.kind), @intFromBool(same),
        });
        if (!same or pc < previous_end) {
            valid = false;
            continue;
        }
        previous_end = pc + count;
        for (plan.logical, 0..) |inst, offset| {
            // No optional, scope, host or other non-scalar row may become
            // part of a motif, and no interior may be a second plan start.
            switch (inst.op) {
                .lt, .ne, .branch, .check_global_write, .load_global, .add, .store_global, .inc, .jump => {},
                else => valid = false,
            }
            if (offset != 0 and scalar.recognize(p, @intCast(fi), @intCast(pc + offset)) != null) valid = false;
        }
        if (loops == 1 and pc >= top and previous_end <= last + 1) {
            counts[@backingInt(plan.kind)] += 1;
            saved += count - 1;
        } else valid = false;
    }
    try testing.expectEqualSlices(ir.Inst, original_rows, p.code);
    try testing.expectEqualSlices(ir.Type, original_slots, p.slot_types);
    try testing.expectEqualSlices(ir.Type, original_globals, p.global_types);
    const expected = switch (shape) {
        .direct, .range => [3]usize{ 1, 1, 1 },
        .indexed => [3]usize{ 1, 2, 0 },
    };
    valid = valid and std.mem.eql(usize, &counts, &expected);
    // The count is a static loop row/group partition, not execution data.
    // The indexed fallback has alternatives and is not a dynamic count.
    const front = if (saved <= rows) rows - saved else 0;
    if (shape != .indexed) valid = valid and rows == 11 and front == 6;
    std.debug.print("SP_SUMMARY case={s} loops={d} top={d} last={d} static_rows={d} compare={d} global={d} step={d} front_entries={d} disposition={s}\n", .{
        name, loops, top, last, rows, counts[0], counts[1], counts[2], front, if (valid) "admitted" else "hold",
    });
    return valid;
}

test "scalar tracelet actual direct byte programs" {
    const large = try prove("counter-byte-iter", @embedFile("scalar_plan_lowered_fixtures/counter-byte-iter.xsh"), .direct);
    const small = try prove("d1-byte-iter", @embedFile("scalar_plan_lowered_fixtures/d1-byte-iter.xsh"), .direct);
    try testing.expect(large and small);
}

test "scalar tracelet actual range programs" {
    const large = try prove("counter-range-sum", @embedFile("scalar_plan_lowered_fixtures/counter-range-sum.xsh"), .range);
    const small = try prove("d1-range", @embedFile("scalar_plan_lowered_fixtures/d1-range.xsh"), .range);
    try testing.expect(large and small);
}

test "scalar tracelet actual indexed byte programs" {
    const large = try prove("counter-byte-at", @embedFile("scalar_plan_lowered_fixtures/counter-byte-at.xsh"), .indexed);
    const small = try prove("d1-byte-at", @embedFile("scalar_plan_lowered_fixtures/d1-byte-at.xsh"), .indexed);
    try testing.expect(large and small);
}
