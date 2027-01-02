//! Experimental recognition of a very small scalar execution tier.
//!
//! A plan borrows an immutable, already verified Program. It is not an
//! instruction replacement, a cache format, a verifier, or an evaluator.
//! The eventual executor must perform the original instruction-boundary
//! operation and canonical checked semantics for *every* logical row,
//! including PC, checkpoint, span, global writes, and control transfers.
//! Refusals and changing observations use the canonical evaluator.

const std = @import("std");
const ir = @import("ir.zig");

pub const Kind = enum { compare_branch, checked_global_add, step_jump };

pub const Tracelet = struct {
    kind: Kind,
    function: u32,
    first_pc: u32,
    /// Original, unmodified instructions; no copied or reconstructed spans.
    logical: []const ir.Inst,
};

fn inside(kind: ir.Range, len: usize) bool {
    const start: usize = kind.start;
    return start <= len and @as(usize, kind.len) <= len - start;
}

fn span(p: ir.Program, inst: ir.Inst, required: bool) bool {
    return if (inst.span == ir.none) !required else inst.span < p.spans.len;
}

fn typed(p: ir.Program, f: ir.Function, slot: u32, want: ir.Type) bool {
    return slot < f.slots.len and p.slot_types[@as(usize, f.slots.start) + slot] == want;
}

fn distinct(a: u32, b: u32, c: u32) bool {
    return a != b and a != c and b != c;
}

// Nonzero jump modes are not interchangeable with plain branches: block_end
// makes the evaluator look for a stop. Accept only the lowering's concrete
// forward boundary forms, never as members of a tracelet.
fn plainBlockEnd(code: []const ir.Inst, pc: usize, saw_loop_exit: *bool) bool {
    const boundary = code[pc];
    if (boundary.c != ir.block_end or boundary.a != pc + 1 or
        boundary.b != 0 or boundary.d != ir.none or boundary.span != ir.none or boundary.checkpoint or
        pc < 2 or pc + 1 >= code.len) return false;

    const before = code[pc - 1];
    if (before.op == .assert) {
        const branch = code[pc - 2];
        return code[pc + 1].op == .halt and branch.op == .branch and branch.b == pc and branch.c == pc - 1;
    }

    if (saw_loop_exit.* or before.op != .jump or before.c != 0 or before.a >= pc - 1) return false;
    // The immediately previous jump returns to the loop header. Require
    // an actual loop test with a fallthrough true arm and this false exit.
    for (code[before.a .. pc - 1], before.a..) |row, at| {
        if (row.op == .branch and row.b == at + 1 and row.c == pc) {
            saw_loop_exit.* = true;
            return true;
        }
    }
    return false;
}

// A negative range stride is selected by a checked two-way guard. This
// admits the *setup* row on the generic route, not arbitrary negation and
// not a second specializer for ranges. Preserve all incoming boundaries.
fn plainRangeSetup(p: ir.Program, f: ir.Function, code: []const ir.Inst, pc: usize) bool {
    if (pc < 4 or code.len - pc < 3) return false;
    const bounds = code[pc - 4];
    const unit = code[pc - 3];
    const select = code[pc - 2];
    const guard = code[pc - 1];
    const neg = code[pc];
    const more = code[pc + 1];
    const test_more = code[pc + 2];
    const cursor = bounds.b;
    const limit = bounds.c;
    const stride = neg.a;
    if (bounds.op != .range_bounds or unit.op != .const_int or select.op != .lt or guard.op != .branch or
        more.op != .ne or test_more.op != .branch or
        unit.a != stride or unit.b >= p.ints.len or p.ints[unit.b] != 1 or
        select.b != limit or select.c != cursor or guard.a != select.a or guard.b != pc or guard.c != pc + 1 or
        neg.b != stride or neg.c != 0 or neg.d != ir.none or !span(p, neg, true) or
        more.b != cursor or more.c != limit or test_more.a != more.a or test_more.b != pc + 3 or
        !distinct(cursor, limit, stride) or !typed(p, f, cursor, .int) or
        !typed(p, f, limit, .int) or !typed(p, f, stride, .int) or
        !typed(p, f, select.a, .bool) or !typed(p, f, more.a, .bool)) return false;

    const exit: usize = test_more.c;
    if (exit <= pc + 4 or exit >= code.len) return false;
    const step = code[exit - 2];
    const repeat = code[exit - 1];
    if (step.op != .add or step.a != cursor or step.b != cursor or step.c != stride or
        repeat.op != .jump or repeat.a != pc + 1 or repeat.c != 0) return false;

    // No other control transfer into the guarded setup. Only the original
    // guard can enter neg, and earlier setup is entered through bounds.
    const interior = struct {
        fn contains(target: usize, end: usize) bool {
            return target > end - 4 and target <= end;
        }
    }.contains;
    for (code, 0..) |inst, at| {
        if (at == pc - 1) continue;
        switch (inst.op) {
            .branch => if (interior(inst.b, pc) or interior(inst.c, pc)) return false,
            .jump => if (interior(inst.a, pc)) return false,
            else => {},
        }
    }
    return true;
}

/// Exhaustive *admission* whitelist, deliberately not an exhaustive opcode
/// decoder. Any operation with an unknown flow shape rejects this function,
/// including a call, try, nonlocal transfer, action, worker, or stream.
fn plainFunction(p: ir.Program, f: ir.Function, code: []const ir.Inst, first: u32, count: u32) bool {
    const end = first + count;
    var saw_loop_exit = false;
    var saw_range_neg = false;
    for (code, 0..) |inst, pc| {
        switch (inst.op) {
            .branch => {
                if (inst.b >= code.len or inst.c >= code.len) return false;
                if ((inst.b > first and inst.b < end) or (inst.c > first and inst.c < end)) return false;
            },
            .jump => {
                if (inst.a >= code.len or (inst.a > first and inst.a < end)) return false;
                if (inst.c != 0 and !plainBlockEnd(code, pc, &saw_loop_exit)) return false;
            },
            .neg => {
                if (saw_range_neg or !plainRangeSetup(p, f, code, pc)) return false;
                saw_range_neg = true;
            },
            .scope_enter => {
                if (inst.b != 0 or inst.d != ir.none or (inst.c != 0 and inst.c != ir.frame_scope)) return false;
            },
            .scope_leave => {
                if (inst.b != 0 or inst.c != 0 or inst.d != ir.none) return false;
            },
            .const_int, .const_bool, .copy, .str_byte_len, .bytes_get, .str_byte_at, .is_null, .unwrap, .range_bounds, .io_stdin_bytes, .result_unwrap, .load_global, .store_global, .check_global_write, .add, .inc, .lt, .ne, .eq, .assert, .halt => {},
            else => return false,
        }
    }
    return true;
}

/// Recognize only exact, contiguous typed scalar motifs in a plain entry
/// function. Call once on a verified region when preparing its transient
/// execution sidecar; never scan a function at each loop iteration.
pub fn recognize(p: ir.Program, function: u32, first_pc: u32) ?Tracelet {
    if (function >= p.functions.len or p.trace_stages.len != 0 or p.exports.len != 0 or
        p.module_contracts.len != 0 or p.cli != null or p.cli_entries.len != 0) return null;
    const f = p.functions[function];
    if (f.kind != .entry or f.params != 0 or f.captures.len != 0 or
        f.worker_slots != null or f.stream_defaults.len != 0 or f.plain_defaults.len != 0 or
        !inside(f.code, p.code.len) or !inside(f.slots, p.slot_types.len) or first_pc >= f.code.len) return null;
    const code = p.code[f.code.start..][0..f.code.len];
    const tail = code[first_pc..];
    const kind: Kind = switch (tail[0].op) {
        .lt, .ne => compare: {
            if (tail.len < 2) return null;
            const cmp = tail[0];
            const branch = tail[1];
            if (branch.op != .branch or branch.a != cmp.a or branch.b != first_pc + 2 or
                branch.c <= branch.b or !distinct(cmp.a, cmp.b, cmp.c) or
                !typed(p, f, cmp.a, .bool) or !typed(p, f, cmp.b, .int) or !typed(p, f, cmp.c, .int)) return null;
            break :compare .compare_branch;
        },
        .check_global_write => global: {
            if (tail.len < 4) return null;
            const check = tail[0];
            const read = tail[1];
            const add = tail[2];
            const write = tail[3];
            if (read.op != .load_global or add.op != .add or write.op != .store_global or
                read.b != check.a or write.a != check.a or add.b != read.a or write.b != add.a or
                !distinct(add.a, add.b, add.c) or check.a >= p.global_types.len or
                p.global_types[check.a] != .int or !typed(p, f, add.a, .int) or
                !typed(p, f, add.b, .int) or !typed(p, f, add.c, .int) or
                !span(p, check, true) or !span(p, read, true) or !span(p, add, true)) return null;
            break :global .checked_global_add;
        },
        .inc, .add => step: {
            if (tail.len < 2) return null;
            const inc = tail[0];
            const jump = tail[1];
            // Only the existing loop cursor's explicit in-place update is
            // intentional aliasing. An add stride must be a distinct slot.
            if (jump.op != .jump or jump.a >= first_pc or inc.a != inc.b or
                !typed(p, f, inc.a, .int) or !span(p, inc, true)) return null;
            if (inc.op == .add and (inc.c == inc.a or !typed(p, f, inc.c, .int))) return null;
            break :step .step_jump;
        },
        else => return null,
    };
    const count: u32 = if (kind == .checked_global_add) 4 else 2;
    for (tail[0..count]) |inst| if (!span(p, inst, false)) return null;
    if (!plainFunction(p, f, code, first_pc, count)) return null;
    return .{ .kind = kind, .function = function, .first_pc = first_pc, .logical = tail[0..count] };
}

/// Runtime observations are intentionally limited to actual scalar values.
/// The eventual Machine adapter reads by index, does not allocate/copy a
/// slot array, and must refuse every other current Slot tag.
pub const Value = union(enum) { none, int: i64, boolean: bool, other };
pub const Global = struct { owner_is_self: bool, initialized: bool, value: Value };
pub const Context = enum { canonical_only, plain_entry };

fn integer(value: Value) ?i64 {
    return if (value == .int) value.int else null;
}

fn scalarDestination(value: Value, want: std.meta.Tag(Value)) bool {
    return value == .none or std.meta.activeTag(value) == want;
}

/// A *preflight*, not the proof that a later logical operation is safe.
/// The evaluator still checks actual values and repeats the original
/// boundary operation before each logical row; any changed context/event
/// deoptimizes to its exact original PC. No unchecked arithmetic, owner
/// substitution, widened type, or held global value is authorized here.
/// Observer supplies slot(index) and global(index) from the current Machine.
pub fn admitted(plan: Tracelet, context: Context, observer: anytype) bool {
    if (context != .plain_entry) return false;
    return switch (plan.kind) {
        .compare_branch => blk: {
            if (plan.logical.len != 2) break :blk false;
            const cmp = plan.logical[0];
            break :blk scalarDestination(observer.slot(cmp.a), .boolean) and
                integer(observer.slot(cmp.b)) != null and integer(observer.slot(cmp.c)) != null;
        },
        .checked_global_add => blk: {
            if (plan.logical.len != 4) break :blk false;
            const read = plan.logical[1];
            const add = plan.logical[2];
            const global = observer.global(read.b) orelse break :blk false;
            if (!global.owner_is_self or !global.initialized or
                !scalarDestination(observer.slot(add.a), .int) or
                !scalarDestination(observer.slot(read.a), .int)) break :blk false;
            const lhs = integer(global.value) orelse break :blk false;
            const rhs = integer(observer.slot(add.c)) orelse break :blk false;
            _ = std.math.add(i64, lhs, rhs) catch break :blk false;
            break :blk true;
        },
        .step_jump => blk: {
            if (plan.logical.len != 2) break :blk false;
            const step = plan.logical[0];
            const lhs = integer(observer.slot(step.a)) orelse break :blk false;
            const rhs = if (step.op == .inc) 1 else integer(observer.slot(step.c)) orelse break :blk false;
            _ = std.math.add(i64, lhs, rhs) catch break :blk false;
            break :blk true;
        },
    };
}

const testing = std.testing;
const slot_types = [_]ir.Type{ .int, .int, .bool, .int, .int, .int, .bytes };
const global_types = [_]ir.Type{.int};
const spans = [_]@import("source.zig").Span{.{ .start = 0, .end = 1 }};

fn entry(code_len: u32, slots_len: u32) ir.Function {
    return .{ .name = "entry", .kind = .entry, .params = 0, .ret = .unit, .slots = .{ .start = 0, .len = slots_len }, .code = .{ .start = 0, .len = code_len } };
}

fn program(code: []const ir.Inst, functions: []const ir.Function, slots: []const ir.Type, globals: []const ir.Type) ir.Program {
    return .{ .types = &.{}, .functions = functions, .code = code, .slot_types = slots, .global_types = globals, .global_names = &.{"total"}, .ints = &.{}, .strings = &.{}, .extra = &.{}, .captures = &.{}, .spans = &spans, .assertions = &.{} };
}

/// The three candidate shapes below mirror the actual lowerer motifs and
/// count-run opcode inventory, not an executed or fully verified program.
/// Full lowerer/verifier and runtime parity is a later, separate gate.
const loop_code = [_]ir.Inst{
    .{ .op = .lt, .a = 2, .b = 0, .c = 1, .checkpoint = true },
    .{ .op = .branch, .a = 2, .b = 2, .c = 11 },
    .{ .op = .bytes_get, .a = 3, .b = 6, .c = 0, .span = 0 },
    .{ .op = .scope_enter, .span = 0 },
    .{ .op = .check_global_write, .a = 0, .span = 0, .checkpoint = true },
    .{ .op = .load_global, .a = 4, .b = 0, .span = 0 },
    .{ .op = .add, .a = 5, .b = 4, .c = 3, .span = 0, .checkpoint = true },
    .{ .op = .store_global, .a = 0, .b = 5 },
    .{ .op = .scope_leave, .span = 0 },
    .{ .op = .inc, .a = 0, .b = 0, .span = 0 },
    .{ .op = .jump, .a = 0 },
    .{ .op = .halt },
};

const Snapshot = struct {
    slots: []const Value,
    globals: []const Global,
    fn slot(self: Snapshot, at: u32) Value {
        return if (at < self.slots.len) self.slots[at] else .other;
    }
    fn global(self: Snapshot, at: u32) ?Global {
        return if (at < self.globals.len) self.globals[at] else null;
    }
};

test "scalar tracelet direct and range motifs retain every original row" {
    const functions = [_]ir.Function{entry(loop_code.len, slot_types.len)};
    const p = program(&loop_code, &functions, &slot_types, &global_types);
    for ([_]u32{ 0, 4, 9 }, [_]Kind{ .compare_branch, .checked_global_add, .step_jump }, [_]usize{ 2, 4, 2 }) |pc, kind, count| {
        const plan = recognize(p, 0, pc).?;
        try testing.expectEqual(kind, plan.kind);
        try testing.expectEqual(pc, plan.first_pc);
        try testing.expectEqual(@as(u32, 0), plan.function);
        try testing.expectEqual(count, plan.logical.len);
        try testing.expect(plan.logical.ptr == loop_code[pc..].ptr);
        try testing.expectEqualSlices(ir.Inst, loop_code[pc..][0..count], plan.logical);
    }
    for ([_]u32{ 1, 2, 3, 5, 6, 7, 8, 10, 11 }) |pc| try testing.expect(recognize(p, 0, pc) == null);
    var range = loop_code;
    range[0].op = .ne;
    range[2] = .{ .op = .copy, .a = 3, .b = 0 };
    range[9] = .{ .op = .add, .a = 0, .b = 0, .c = 1, .span = 0 };
    const rp = program(&range, &functions, &slot_types, &global_types);
    try testing.expectEqual(Kind.compare_branch, recognize(rp, 0, 0).?.kind);
    try testing.expectEqual(Kind.checked_global_add, recognize(rp, 0, 4).?.kind);
    try testing.expectEqual(Kind.step_jump, recognize(rp, 0, 9).?.kind);
}

test "scalar tracelet indexed optional operations stay canonical" {
    const optional_int: ir.Type = @fromBackingInt(@intCast(ir.Type.builtin_count));
    const indexed_slots = slot_types ++ [_]ir.Type{ optional_int, .bool };
    const indexed = [_]ir.Inst{
        .{ .op = .lt, .a = 2, .b = 0, .c = 1 },
        .{ .op = .branch, .a = 2, .b = 2, .c = 16 },
        .{ .op = .str_byte_at, .a = 7, .b = 6, .c = 0 },
        .{ .op = .is_null, .a = 8, .b = 7 },
        .{ .op = .branch, .a = 8, .b = 5, .c = 7 },
        .{ .op = .const_int, .a = 3 },
        .{ .op = .jump, .a = 8 },
        .{ .op = .unwrap, .a = 3, .b = 7, .span = 0 },
        .{ .op = .scope_enter, .span = 0 },
        .{ .op = .check_global_write, .a = 0, .span = 0 },
        .{ .op = .load_global, .a = 4, .b = 0, .span = 0 },
        .{ .op = .add, .a = 5, .b = 4, .c = 3, .span = 0 },
        .{ .op = .store_global, .a = 0, .b = 5 },
        .{ .op = .scope_leave, .span = 0 },
        .{ .op = .inc, .a = 0, .b = 0, .span = 0 },
        .{ .op = .jump, .a = 0 },
        .{ .op = .halt },
    };
    const functions = [_]ir.Function{entry(indexed.len, indexed_slots.len)};
    const p = program(&indexed, &functions, &indexed_slots, &global_types);
    for ([_]u32{ 2, 3, 4, 5, 6, 7 }) |pc| try testing.expect(recognize(p, 0, pc) == null);
    try testing.expectEqual(Kind.checked_global_add, recognize(p, 0, 9).?.kind);
    try testing.expectEqual(Kind.step_jump, recognize(p, 0, 14).?.kind);
}

test "scalar tracelet refuses middle entry and unsupported control or aliases" {
    var code = loop_code;
    var functions = [_]ir.Function{entry(code.len, slot_types.len)};
    var slots = slot_types;
    var globals = global_types;
    const p = program(&code, &functions, &slots, &globals);
    code[10].a = 1;
    try testing.expect(recognize(p, 0, 0) == null);
    code[10].a = 5;
    try testing.expect(recognize(p, 0, 4) == null);
    code = loop_code;
    code[1].c = 6;
    try testing.expect(recognize(p, 0, 4) == null);
    code = loop_code;
    code[10].a = 10;
    try testing.expect(recognize(p, 0, 9) == null);
    code[10].a = 99;
    try testing.expect(recognize(p, 0, 4) == null);
    code = loop_code;
    code[3].b = 1;
    try testing.expect(recognize(p, 0, 4) == null);
    code = loop_code;
    code[8].c = ir.scope_return;
    try testing.expect(recognize(p, 0, 4) == null);
    code = loop_code;
    code[2].op = .defer_register;
    try testing.expect(recognize(p, 0, 4) == null);
    code = loop_code;
    code[2].op = .pure_call;
    try testing.expect(recognize(p, 0, 4) == null);
    code = loop_code;
    code[6].a = code[6].b;
    code[7].b = code[6].a;
    try testing.expect(recognize(p, 0, 4) == null);
    code = loop_code;
    code[6].span = ir.none;
    try testing.expect(recognize(p, 0, 4) == null);
    code = loop_code;
    globals[0] = .any;
    try testing.expect(recognize(p, 0, 4) == null);
    globals[0] = .int;
    slots[3] = @fromBackingInt(@intCast(1000)); // nonliteral type index (e.g. an optional)
    try testing.expect(recognize(p, 0, 4) == null);
    slots[3] = .int;
    functions[0].kind = .proc;
    try testing.expect(recognize(p, 0, 4) == null);
    functions[0].kind = .entry;
    functions[0].slots.start = std.math.maxInt(u32);
    try testing.expect(recognize(p, 0, 4) == null);
    functions[0] = entry(code.len, slots.len);
    try testing.expect(recognize(p, 0, code.len) == null);
    try testing.expect(recognize(p, 1, 4) == null);
}

test "scalar tracelet dynamic admission refuses foreign or uninitialized global, tags, overflow and context" {
    const functions = [_]ir.Function{entry(loop_code.len, slot_types.len)};
    const p = program(&loop_code, &functions, &slot_types, &global_types);
    const cmp = recognize(p, 0, 0).?;
    const add = recognize(p, 0, 4).?;
    const step = recognize(p, 0, 9).?;
    var slots = [_]Value{ .{ .int = 1 }, .{ .int = 3 }, .none, .{ .int = 42 }, .none, .none, .other };
    var globals = [_]Global{.{ .owner_is_self = true, .initialized = true, .value = .{ .int = 5 } }};
    const observer: Snapshot = .{ .slots = &slots, .globals = &globals };
    try testing.expect(admitted(cmp, .plain_entry, observer));
    try testing.expect(admitted(add, .plain_entry, observer));
    try testing.expect(admitted(step, .plain_entry, observer));
    try testing.expect(!admitted(add, .canonical_only, observer));
    globals[0].owner_is_self = false;
    try testing.expect(!admitted(add, .plain_entry, observer));
    globals[0].owner_is_self = true;
    globals[0].initialized = false;
    try testing.expect(!admitted(add, .plain_entry, observer));
    globals[0].initialized = true;
    globals[0].value = .other;
    try testing.expect(!admitted(add, .plain_entry, observer));
    globals[0].value = .{ .int = std.math.maxInt(i64) };
    try testing.expect(!admitted(add, .plain_entry, observer));
    globals[0].value = .{ .int = 5 };
    slots[5] = .other;
    try testing.expect(!admitted(add, .plain_entry, observer));
    slots[5] = .none;
    slots[3] = .none;
    try testing.expect(!admitted(add, .plain_entry, observer));
    slots[0] = .{ .int = std.math.maxInt(i64) };
    try testing.expect(!admitted(step, .plain_entry, observer));
    slots[0] = .other;
    try testing.expect(!admitted(cmp, .plain_entry, observer));
    slots[0] = .{ .int = 1 };
    slots[2] = .other;
    try testing.expect(!admitted(cmp, .plain_entry, observer));
}

test "scalar tracelet recognizes only unchanged group shape, not open execution state" {
    var range = loop_code;
    range[9] = .{ .op = .add, .a = 0, .b = 0, .c = 1, .span = 0 };
    const functions = [_]ir.Function{entry(range.len, slot_types.len)};
    const p = program(&range, &functions, &slot_types, &global_types);
    const plan = recognize(p, 0, 9).?;
    var slots = [_]Value{ .{ .int = std.math.minInt(i64) }, .{ .int = -1 } };
    const observer: Snapshot = .{ .slots = &slots, .globals = &.{} };
    try testing.expect(!admitted(plan, .plain_entry, observer));
    slots[0] = .{ .int = 0 };
    try testing.expect(admitted(plan, .plain_entry, observer));
    slots[1] = .{ .boolean = true };
    try testing.expect(!admitted(plan, .plain_entry, observer));
}
