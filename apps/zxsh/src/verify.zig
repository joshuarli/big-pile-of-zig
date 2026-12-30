//! Authenticates an indexed program independently of the checker that
//! produced its facts. The evaluator decodes instructions without bounds or
//! type checks, so every structural invariant it relies on is established
//! here: table and range bounds, the entry and global layout, operand
//! ranges, slot types, call signatures, control-flow targets, terminators,
//! purity, and that no slot is read before it is written on every path.
//!
//! Verification proves nothing about values. What depends on them is checked
//! when the instruction runs: arithmetic and `inc` overflow, division by
//! zero, `list_get`, `list_get_try` and `list_index` indexes, `env_int`
//! names and values, `main_arity` counts, exit statuses, whether a global's
//! initializer has run before a function reads it, and that an `unwrap`
//! the checker's narrowing justified finds a value (a null there is a zxsh
//! defect, exit 70). Every such instruction must carry a
//! span to report its failure at; one that propagates an `Err` carries two.
//!
//! Malformed input of any shape is a `failed` result, never a panic: every
//! table is bounds-checked before anything indexes it.

const std = @import("std");
const cli_schema = @import("cli_schema.zig");
const cli_form = @import("cli_form.zig");
const ir = @import("ir.zig");
const Patterns = @import("regex_literal.zig").Patterns;
const BinaryOp = @import("ast.zig").BinaryOp;
const host = @import("host.zig");
const sqlite_adapter = @import("sqlite_adapter.zig");

pub const Failure = struct {
    function: u32,
    /// Instruction offset within the function, or `ir.none` for a
    /// function-level failure.
    inst: u32,
    reason: []const u8,
};

pub const Result = union(enum) {
    ok,
    failed: Failure,
};

/// `gpa` holds only scratch, all of it freed before returning.
pub fn verify(gpa: std.mem.Allocator, p: ir.Program) error{OutOfMemory}!Result {
    if (try structure(gpa, p)) |failure| return .{ .failed = failure };
    var patterns: Patterns = .init(gpa);
    defer patterns.deinit();
    var flow: Flow = .{ .gpa = gpa };
    defer flow.deinit();
    const typed_errors = try gpa.alloc(bool, p.types.len);
    defer gpa.free(typed_errors);
    @memset(typed_errors, false);
    const type_view: ir.types.View = .{ .descs = p.types, .typed_errors = typed_errors };
    const opaque_references = try gpa.alloc(bool, p.types.len);
    defer gpa.free(opaque_references);
    const nominal_references = try gpa.alloc(bool, p.types.len);
    defer gpa.free(nominal_references);
    for (p.types, 0..) |descriptor, i| {
        typed_errors[i] = type_view.descriptorContainsTypedError(descriptor);
        opaque_references[i] = descriptorContainsOpaqueReference(descriptor, opaque_references[0..i]);
        nominal_references[i] = descriptorContainsNominal(descriptor, nominal_references[0..i]);
    }
    for (p.functions, 0..) |f, fi| {
        const index: u32 = @intCast(fi);
        if (deferRanges(p.code[f.code.start..f.code.end()])) |at| return fail(index, at, "bad defer control flow");
        if (recoveryRanges(p, f)) |at| return fail(index, at, "bad recovery control flow");
        if (!ir.isTerminator(p.code[f.code.end() - 1].op)) {
            return fail(index, f.code.len - 1, "control falls off the end of the function");
        }
        for (0..f.code.len) |ii| {
            if (try checkInst(&patterns, &p, &f, ii, typed_errors, opaque_references, nominal_references)) |reason| return fail(index, @intCast(ii), reason);
        }
        if (try cleanupScopes(&flow, p.code[f.code.start..f.code.end()])) |at| return fail(index, at, "unbalanced cleanup scopes");
        if (deferTemporaryUse(p, f)) |at| return fail(index, at, "defer temporary used outside its action");
        if (try initialization(&flow, p, f)) |at| return fail(index, at, "a slot is read before it is written on some path");
    }
    // Workers share the visited set: what an accepted worker reaches needs no second scan.
    var reached = try std.DynamicBitSetUnmanaged.initEmpty(gpa, p.functions.len);
    defer reached.deinit(gpa);
    for (p.functions, 0..) |f, i| {
        if (f.worker_slots != null and try refusalFrom(gpa, p, @intCast(i), &reached) != null) return fail(@intCast(i), ir.none, "worker has effects outside its evaluator");
    }
    for (p.functions, 0..) |f, i| {
        if (verifyCallEntrypoints(p, type_view, f, @intCast(i))) |reason| return fail(@intCast(i), ir.none, reason);
    }
    if (try invalidTraceStage(gpa, p, type_view)) |pc| return fail(ir.none, pc, "invalid trace stage metadata");
    const active = try gpa.alloc(bool, p.functions.len);
    defer gpa.free(active);
    @memset(active, false);
    const heights = try gpa.alloc(u8, p.functions.len);
    defer gpa.free(heights);
    @memset(heights, 0);
    for (p.functions, 0..) |f, i| if (f.kind == .stream) {
        if (streamHeight(p, @intCast(i), active, heights, 0) == null) return fail(@intCast(i), ir.none, "recursive or deep stream delegation");
    };
    return .ok;
}

fn invalidTraceStage(gpa: std.mem.Allocator, p: ir.Program, view: ir.types.View) error{OutOfMemory}!?u32 {
    var ends: std.ArrayList(u32) = .empty;
    defer ends.deinit(gpa);
    var previous: u32 = 0;
    var function: usize = 0;
    for (p.trace_stages) |stage| {
        if (stage.start < previous or stage.start >= stage.end or stage.end > p.code.len or stage.span >= p.spans.len) return stage.start;
        previous = stage.start;
        while (ends.getLastOrNull()) |end| {
            if (stage.start < end) break;
            _ = ends.pop();
        }
        if (ends.getLastOrNull()) |end| if (stage.end > end) return stage.start;
        try ends.append(gpa, stage.end);
        while (stage.start >= p.functions[function].code.end()) function += 1;
        const owner = p.functions[function];
        if (stage.end > owner.code.end()) return stage.start;
        if (stage.list != ir.none and (stage.list >= owner.slots.len or !view.isList(p.slot_types[owner.slots.start + stage.list]))) return stage.start;
        if ((stage.item == ir.none) != (stage.item_end == ir.none)) return stage.start;
        if (stage.item != ir.none and (stage.item < stage.start or stage.item >= stage.item_end or stage.item_end > stage.end)) return stage.start;
        if (stage.index != ir.none and (stage.item == ir.none or stage.index >= owner.slots.len or p.slot_types[owner.slots.start + stage.index] != .int)) return stage.start;
        if (stage.producer != ir.none) {
            if (stage.producer < owner.code.start or stage.producer >= stage.start or p.code[stage.producer].op != .stream_open) return stage.start;
            const slot = p.code[stage.producer].a;
            for (p.code[stage.start..stage.end]) |inst| {
                if (inst.op == .stream_next and inst.b == slot) break;
            } else return stage.start;
        }
    }
    return null;
}

fn descriptorContainsOpaqueReference(descriptor: ir.types.Desc, earlier: []const bool) bool {
    return switch (descriptor) {
        .module_handle, .loaded_module, .module_callable, .callable => true,
        .@"union" => |members| for (members) |member| {
            if (earlier[@intFromEnum(member)]) break true;
        } else false,
        .nominal_record => |nominal_type| earlier[@intFromEnum(nominal_type.base)],
        .cli_reset_list => |option| earlier[@intFromEnum(option.list())],
        .list, .nonempty, .stream, .result, .optional => |child| earlier[@intFromEnum(child)],
        .typed_result => |result| earlier[@intFromEnum(result.item)],
        .map => |map| earlier[@intFromEnum(map.key)] or earlier[@intFromEnum(map.value)],
        .record => |fields| for (fields) |field| {
            if (earlier[@intFromEnum(field.ty)]) break true;
        } else false,
        .enumeration => |enumeration| payloads: {
            if (enumeration.payloads) |variants| for (variants) |fields| for (fields) |field| {
                if (@intFromEnum(field) >= earlier.len) continue;
                if (earlier[@intFromEnum(field)]) break :payloads true;
            };
            break :payloads false;
        },
        else => false,
    };
}

fn descriptorContainsNominal(descriptor: ir.types.Desc, earlier: []const bool) bool {
    return switch (descriptor) {
        .nominal_record => true,
        .cli_reset_list => |option| earlier[@intFromEnum(option.list())],
        .list, .nonempty, .set, .stream, .result, .optional => |child| earlier[@intFromEnum(child)],
        .typed_result => |result| earlier[@intFromEnum(result.item)] or earlier[@intFromEnum(result.failure)],
        .map => |map| earlier[@intFromEnum(map.key)] or earlier[@intFromEnum(map.value)],
        .record => |fields| for (fields) |field| {
            if (earlier[@intFromEnum(field.ty)]) break true;
        } else false,
        .@"union" => |members| for (members) |member| {
            if (earlier[@intFromEnum(member)]) break true;
        } else false,
        .callable => |signature| blk: {
            if (earlier[@intFromEnum(signature.ret)]) break :blk true;
            for (signature.params) |parameter| if (earlier[@intFromEnum(parameter.ty)]) break :blk true;
            break :blk false;
        },
        .enumeration => |enumeration| payloads: {
            if (enumeration.payloads) |variants| for (variants) |fields| for (fields) |field| {
                if (@intFromEnum(field) >= earlier.len) continue;
                if (earlier[@intFromEnum(field)]) break :payloads true;
            };
            break :payloads false;
        },
        else => false,
    };
}

fn verifyCallEntrypoints(p: ir.Program, view: ir.types.View, function: ir.Function, index: u32) ?[]const u8 {
    const targets = function.call_entrypoints orelse return null;
    if ((function.kind != .pure and function.kind != .proc) or function.worker_slots != null or targets.len == 0 or targets.len - 1 > function.params or !fits(targets, p.extra.len)) return "bad Pure target";
    if (p.extra[targets.end() - 1] != index) return "Pure target is missing its fully supplied call";
    const parameters = p.slot_types[function.slots.start..][0..function.params];
    if (function.kind == .pure) {
        if (!view.assignable(function.ret, .any)) return "bad Pure result domain";
        for (parameters) |parameter| if (!view.supportsPureHandleArgument(parameter)) return "bad Pure parameter domain";
    }
    const required = function.params - (targets.len - 1);
    for (p.extra[targets.start..targets.end()], required..) |target, arity| {
        if (target == 0 or target >= p.functions.len) return "bad Pure entry point";
        const entrypoint = p.functions[target];
        if (entrypoint.kind != function.kind or entrypoint.worker_slots != null or entrypoint.params != arity or entrypoint.ret != function.ret) return "bad Pure entry signature";
        const arguments = p.slot_types[entrypoint.slots.start..][0..arity];
        if (!std.mem.eql(ir.Type, arguments, parameters[0..arity])) return "Pure default has incompatible argument types";
    }
    return null;
}

/// Checks the direct call graph. Workers must also check each resolved
/// closed_call and proc_call target with workerCode before entering it.
pub fn workerCode(gpa: std.mem.Allocator, p: ir.Program, root: u32) error{OutOfMemory}!bool {
    return try workerRefusal(gpa, p, root) == null;
}

const WorkerRefusal = struct { function: []const u8, operation: []const u8 };

/// The function name borrows the program's storage. The operation is a static tag name.
pub fn workerRefusal(gpa: std.mem.Allocator, p: ir.Program, root: u32) error{OutOfMemory}!?WorkerRefusal {
    var seen = try std.DynamicBitSetUnmanaged.initEmpty(gpa, p.functions.len);
    defer seen.deinit(gpa);
    return refusalFrom(gpa, p, root, &seen);
}

/// The first refusal among the functions `root` reaches that are not in `seen`,
/// to which it adds every function it scans.
fn refusalFrom(gpa: std.mem.Allocator, p: ir.Program, root: u32, seen: *std.DynamicBitSetUnmanaged) error{OutOfMemory}!?WorkerRefusal {
    if (seen.isSet(root)) return null;
    var pending: std.ArrayList(u32) = .empty;
    defer pending.deinit(gpa);
    try pending.append(gpa, root);
    seen.set(root);
    while (pending.pop()) |index| {
        const code = p.functions[index].code;
        for (p.code[code.start..code.end()]) |inst| switch (inst.op) {
            .call => {
                if (!seen.isSet(inst.b)) {
                    try pending.append(gpa, inst.b);
                    seen.set(inst.b);
                }
            },
            .host_call => {
                const call = std.enums.fromInt(host.Call, inst.c) orelse return .{ .function = p.functions[index].name, .operation = @tagName(inst.op) };
                if (!call.signature().worker_supported) return .{ .function = p.functions[index].name, .operation = @tagName(call) };
            },
            .process_call => if (std.enums.fromInt(ir.ProcessCall, inst.c) == null) return .{ .function = p.functions[index].name, .operation = @tagName(inst.op) },
            .io_stdin_bytes, .process_script_path, .path_stream, .path_lines_open,
            // Test temporary paths borrow the test root counter, and each
            // worker creates its own path with its own Io.
            .test_stop, .test_timeout,
            .module_load, .module_check, .module_call, .module_callable, .module_get, .module_value, .halt,
            .cli_value, .cli_present, .cli_selected, .cli_validate, .main_arity,
            .pure_call, .run_stream => return .{ .function = p.functions[index].name, .operation = @tagName(inst.op) },
            else => {},
        };
    }
    return null;
}

fn streamHeight(p: ir.Program, index: u32, active: []bool, heights: []u8, depth: usize) ?u8 {
    if (depth == 64) return null;
    if (active[index]) {
        const table: ir.types.View = .{ .descs = p.types };
        for (active, 0..) |in_path, function| {
            if (!in_path) continue;
            const frame = p.functions[function];
            for (p.slot_types[frame.slots.start..][0..frame.params]) |ty| {
                if (table.desc(ty) == .stream) return null;
            }
        }
        return 0;
    }
    std.debug.assert(depth < 64);
    if (heights[index] != 0) return heights[index];
    active[index] = true;
    defer active[index] = false;
    var height: u8 = 1;
    const code = p.functions[index].code;
    const instructions = p.code[code.start..code.end()];
    for (instructions[streamBodyStart(instructions)..]) |inst| if (inst.op == .stream_open) {
        const child = streamHeight(p, inst.b, active, heights, depth + 1) orelse return null;
        if (child == 64) return null;
        height = @max(height, child + 1);
    };
    heights[index] = height;
    return height;
}

fn streamBodyStart(code: []const ir.Inst) usize {
    // Default-only stream pulls use the evaluator's producer depth limit.
    var start: usize = @intFromBool(code[0].op == .scope_enter);
    if (start == code.len or code[start].op != .stream_default) return 0;
    while (code[start].op == .stream_default) {
        const branch = code[start];
        if (branch.c != start + 1 or branch.b <= branch.c) return 0;
        start = branch.b;
    }
    for (code[0..start]) |inst| {
        if (inst.op == .stream_next and inst.d == ir.stream_delegate_pull) return 0;
    }
    for (code[start..]) |inst| switch (inst.op) {
        .jump, .defer_register => if (inst.a < start) return 0,
        .within_begin, .recovery_begin => if (inst.b < start) return 0,
        .branch, .stream_default => if (inst.b < start or inst.c < start) return 0,
        else => {},
    };
    return start;
}

// An ordinary callee gets one ordered, closed initializer per declared
// runtime default. Its body is never allowed to enter any initializer.
fn callDefaultsShape(f: ir.Function, code: []const ir.Inst) bool {
    var start: usize = @intFromBool(code[0].op == .scope_enter and code[0].c == ir.frame_scope);
    const first = start;
    for (f.runtime_defaults, 0..) |runtime_default, parameter| {
        if (!runtime_default) continue;
        if (start >= code.len) return false;
        const branch = code[start];
        if (branch.op != .stream_default or branch.a != parameter or
            branch.c != start + 1 or branch.b <= branch.c or branch.b >= code.len) return false;
        for (code[start + 1 .. branch.b]) |instruction| {
            if (instruction.op == .stream_default or instruction.op == .call_defaults_ready) return false;
            const after = successors(instruction);
            for (after.targets[0..after.count]) |target| {
                if (target <= start or target > branch.b) return false;
            }
        }
        start = branch.b;
    }
    if (start == first or start + 1 >= code.len or code[start].op != .call_defaults_ready) return false;
    for (code[start + 1 ..]) |instruction| {
        if (instruction.op == .stream_default or instruction.op == .call_defaults_ready) return false;
        const after = successors(instruction);
        for (after.targets[0..after.count]) |target| if (target <= start) return false;
    }
    return true;
}

fn deferRanges(code: []const ir.Inst) ?u32 {
    for (code, 0..) |registration, i| {
        if (registration.op != .defer_register) continue;
        if (i + 2 >= code.len or registration.a != i + 2 or registration.b < registration.a or registration.b >= code.len - 1) return @intCast(i);
        if (code[registration.b].op != .defer_end or code[i + 1].op != .jump or code[i + 1].a != registration.b + 1) return @intCast(i);
        for (code, 0..) |inst, j| {
            const inside = j >= registration.a and j <= registration.b;
            if (inside and (inst.op == .ret or inst.op == .halt or inst.op == .stream_yield)) return @intCast(j);
            switch (inst.op) {
                .jump => if (inside != (inst.a >= registration.a and inst.a <= registration.b)) return @intCast(j),
                .branch, .stream_default => {
                    if (inside != (inst.b >= registration.a and inst.b <= registration.b)) return @intCast(j);
                    if (inside != (inst.c >= registration.a and inst.c <= registration.b)) return @intCast(j);
                },
                .within_begin => if (inside != (inst.b >= registration.a and inst.b <= registration.b)) return @intCast(j),
                .result_unwrap, .result_propagate, .assert_capture => {},
                else => {},
            }
        }
    }
    for (code, 0..) |inst, i| {
        if (inst.op != .defer_end) continue;
        const found = for (code) |reg| {
            if (reg.op == .defer_register and reg.b == i) break true;
        } else false;
        if (!found) return @intCast(i);
    }
    return null;
}

fn deferTemporaryUse(p: ir.Program, f: ir.Function) ?u32 {
    const code = p.code[f.code.start..f.code.end()];
    for (code) |reg| {
        if (reg.op != .defer_register or reg.d == ir.none) continue;
        const end = code[reg.b].a;
        if (reg.d == end) continue;
        for (code, 0..) |inst, pc| {
            if (pc >= reg.a and pc <= reg.b) continue;
            if (writes(inst)) |slot| if (slot >= reg.d and slot < end) return @intCast(pc);
            var buffer: [ir.process_command_operands]u32 = undefined;
            for (reads(p, inst, &buffer)) |slot| if (slot >= reg.d and slot < end) return @intCast(pc);
        }
    }
    return null;
}

fn resultHoldsStream(p: ir.Program, ty: ir.Type) bool {
    const item = switch (p.types[@intFromEnum(ty)]) {
        .result => |payload| payload,
        .typed_result => |result| result.item,
        else => return false,
    };
    return p.types[@intFromEnum(item)] == .stream;
}

const max_recovery_depth = 64;

fn insideRecovery(begin: usize, end: u32, at: usize) bool {
    return at > begin and at <= end;
}

/// The recovery ranges a jump at `at` to `target` leaves.
fn recoveryRangesLeft(code: []const ir.Inst, at: usize, target: u32) u32 {
    var left: u32 = 0;
    for (code, 0..) |inst, i| {
        if (inst.op == .recovery_begin and insideRecovery(i, inst.b, at) and !insideRecovery(i, inst.b, target)) left += 1;
    }
    return left;
}

/// The early recovery exits in the run of scope exits that ends at `at`.
fn recoveryExitsBefore(code: []const ir.Inst, at: usize) u32 {
    var exits: u32 = 0;
    var i = at;
    while (i > 0) {
        i -= 1;
        switch (code[i].op) {
            .scope_leave => {},
            .recovery_end => if (code[i].d == ir.recovery_exit) {
                exits += 1;
            } else break,
            else => break,
        }
    }
    return exits;
}

fn endsInJump(code: []const ir.Inst, start: usize) bool {
    for (code[start..]) |inst| switch (inst.op) {
        .jump => return true,
        .scope_leave => {},
        .recovery_end => if (inst.d != ir.recovery_exit) return false,
        else => return false,
    };
    return false;
}

fn recoveryRanges(p: ir.Program, f: ir.Function) ?u32 {
    const code = p.code[f.code.start..f.code.end()];
    var open: [max_recovery_depth]ir.Inst = undefined;
    var depth: usize = 0;
    for (code, 0..) |inst, i| {
        const boundary: ?ir.Inst = if (depth == 0) null else open[depth - 1];
        switch (inst.op) {
        .recovery_begin => {
            if (inst.b <= i or inst.b >= code.len or code[inst.b].op != .recovery_end or code[inst.b].d == ir.recovery_exit) return @intCast(i);
            if (depth == max_recovery_depth or (depth != 0 and inst.b >= open[depth - 1].b)) return @intCast(i);
            open[depth] = inst;
            depth += 1;
            for (code, 0..) |member, j| {
                const inside = j > i and j <= inst.b;
                switch (member.op) {
                    .jump => if (inside != (member.a > i and member.a <= inst.b)) {
                        if (!inside or recoveryExitsBefore(code, j) != recoveryRangesLeft(code, j, member.a)) return @intCast(j);
                    },
                    .branch, .stream_default => if (inside != (member.b > i and member.b <= inst.b) or inside != (member.c > i and member.c <= inst.b)) return @intCast(j),
                    .defer_register => {
                        const action_starts_inside = member.a > i and member.a < inst.b;
                        const action_ends_inside = member.b > i and member.b < inst.b;
                        if (inside != action_starts_inside or inside != action_ends_inside) return @intCast(j);
                    },
                    .ret, .halt => if (inside) return @intCast(j),
                    else => {},
                }
            }
        },
        .within_begin => {
            if (i == 0 or code[i - 1].op != .scope_enter or inst.b <= i or inst.b >= code.len or code[inst.b].op != .scope_leave) return @intCast(i);
        },
        .recovery_end => if (inst.d == ir.recovery_exit) {
            if (depth == 0 or !endsInJump(code, i + 1)) return @intCast(i);
        } else {
            if (depth == 0 or open[depth - 1].b != i) return @intCast(i);
            depth -= 1;
        },
        .result_ok => if (depth != 0 and inst.a < f.slots.len and resultHoldsStream(p, p.slot_types[f.slots.start + inst.a])) return @intCast(i),
        .run_stream => if (inst.a < f.slots.len and resultHoldsStream(p, p.slot_types[f.slots.start + inst.a])) {
            if (boundary == null or boundary.?.a != inst.a or boundary.?.b != i + 1 or boundary.?.c == ir.retry_recovery) return @intCast(i);
        },
        .result_unwrap, .result_propagate => {
            const retry = boundary != null and boundary.?.c == ir.retry_recovery;
            if (retry) {
                if (inst.d != ir.retry_propagation or boundary.?.a != inst.c) return @intCast(i);
            } else if (inst.d == ir.fatal_propagation) {
                if (boundary != null or f.kind != .pure) return @intCast(i);
            } else if (inst.d != ir.none and (inst.d != 1 or boundary == null)) return @intCast(i);
        },
        .assert_capture => {
            if (boundary == null or inst.a != boundary.?.a) return @intCast(i);
            if (inst.d != (if (boundary.?.c == ir.retry_recovery) ir.retry_propagation else ir.none)) return @intCast(i);
        },
        .require_uint_schema => if (inst.c == @intFromEnum(ir.MapKeyCheck.recovery) and boundary == null) return @intCast(i),
        .path_convert, .text_convert => {
            if (boundary != null and boundary.?.c == ir.retry_recovery) return @intCast(i);
            if (inst.d == ir.fatal_propagation) {
                if (boundary != null or f.kind != .pure) return @intCast(i);
            } else if (inst.d != (if (boundary == null) ir.none else 1)) return @intCast(i);
        },
        .par_map => {
            if (inst.d >= p.functions.len) return @intCast(i);
            const worker = p.functions[inst.d];
            if (worker.worker_recovery == null and boundary != null) {
                for (p.code[worker.code.start..worker.code.end()]) |unwrap| if (unwrap.op == .result_unwrap and unwrap.d == ir.none) return @intCast(i);
            }
            if (worker.worker_recovery) |recovery| {
                const scope = boundary orelse return @intCast(i);
                if (scope.c == ir.retry_recovery or scope.a >= f.slots.len or p.slot_types[f.slots.start + scope.a] != recovery) return @intCast(i);
                for (code) |registration| {
                    if (registration.op == .defer_register and i >= registration.a and i <= registration.b) return @intCast(i);
                }
            }
        },
        else => {},
        }
    }
    return null;
}

/// Buffers the control-flow passes reuse from one function to the next, so
/// scratch is bounded by the largest function rather than the program.
const Flow = struct {
    gpa: std.mem.Allocator,
    /// Per instruction: its scope depth, or the index of its stored state.
    marks: std.ArrayList(u32) = .empty,
    work: std.ArrayList(u32) = .empty,
    /// The stored states' bits, `width` words each.
    states: std.ArrayList(usize) = .empty,
    current: std.ArrayList(usize) = .empty,
    status: std.ArrayList(PointStatus) = .empty,

    fn deinit(self: *Flow) void {
        self.marks.deinit(self.gpa);
        self.work.deinit(self.gpa);
        self.states.deinit(self.gpa);
        self.current.deinit(self.gpa);
        self.status.deinit(self.gpa);
        self.* = undefined;
    }

    fn freshStatus(self: *Flow, len: usize) error{OutOfMemory}![]PointStatus {
        try self.status.resize(self.gpa, len);
        @memset(self.status.items, .unreached);
        return self.status.items;
    }

    fn freshMarks(self: *Flow, len: usize) error{OutOfMemory}![]u32 {
        try self.marks.resize(self.gpa, len);
        @memset(self.marks.items, ir.none);
        self.work.clearRetainingCapacity();
        return self.marks.items;
    }
};

/// Where control may go after an instruction.
const Successors = struct {
    /// Whether the next instruction follows.
    next: bool = false,
    targets: [2]u32 = undefined,
    count: u8 = 0,
};

fn successors(inst: ir.Inst) Successors {
    return switch (inst.op) {
        .jump => .{ .targets = .{ inst.a, undefined }, .count = 1 },
        .branch, .stream_default => .{ .targets = .{ inst.b, inst.c }, .count = 2 },
        .defer_register => .{ .next = true, .targets = .{ inst.a, undefined }, .count = 1 },
        .within_begin, .recovery_begin => .{ .next = true, .targets = .{ inst.b, undefined }, .count = 1 },
        .ret, .exit, .halt, .assert, .assert_capture, .match_no_arm, .test_stop, .defer_end => .{},
        else => .{ .next = true },
    };
}

fn cleanupScopes(flow: *Flow, code: []const ir.Inst) error{OutOfMemory}!?u32 {
    if (code.len == 0) return null;
    const depths = try flow.freshMarks(code.len);
    depths[0] = 0;
    try flow.work.append(flow.gpa, 0);
    const frame_marker = @intFromBool(code[0].op == .scope_enter and code[0].c == ir.frame_scope);
    while (flow.work.pop()) |start| {
        var at = start;
        while (true) {
            const inst = code[at];
            var depth = depths[at];
            switch (inst.op) {
                .scope_enter => depth += 1,
                .copy, .stream_copy, .list_extend => if (inst.c > depth -| frame_marker) return at,
                .stream_open, .stream_own, .path_lines_open, .env_enter, .cwd_enter, .tempdir_enter, .resource_enter, .within_begin => if (depth == 0) return at,
                .scope_leave => {
                    if (depth <= frame_marker) return at;
                    depth -= 1;
                },
                else => {},
            }
            const after = successors(inst);
            var follow: ?u32 = null;
            if (after.next) {
                if (at + 1 >= code.len) return at;
                if (depths[at + 1] == ir.none) {
                    depths[at + 1] = depth;
                    follow = at + 1;
                } else if (depths[at + 1] != depth) return at;
            }
            for (after.targets[0..after.count]) |target| {
                if (target >= code.len) return at;
                if (depths[target] == ir.none) {
                    depths[target] = depth;
                    if (follow) |waiting| try flow.work.append(flow.gpa, waiting);
                    follow = target;
                } else if (depths[target] != depth) return at;
            }
            at = follow orelse break;
        }
    }
    for (code, 0..) |inst, i| if (inst.op == .defer_register and depths[i] != ir.none) {
        if (depths[inst.a] == ir.none) return @intCast(i);
        if (depths[inst.b] != ir.none and depths[inst.a] != depths[inst.b]) return @intCast(i);
    };
    return null;
}

/// Whether `r` lies within a table of `len` entries, without overflow.
fn fits(r: ir.Range, len: usize) bool {
    return r.start <= len and r.len <= len - r.start;
}

/// Shape only: actual index-to-file evidence is independently checked at
/// fresh graph and cached module admission, not inferred from these rows.
fn invalidModuleOrigins(gpa: std.mem.Allocator, p: ir.Program, table: ir.types.View) error{OutOfMemory}!?[]const u8 {
    if (!p.requiresModuleOrigins()) return if (p.module_origins.len == 0) null else "unexpected module origin map";
    // Fresh graphs use u32 file indices. Persistent decoding already has
    // its own tighter manifest, slice and byte budgets.
    if (p.module_origins.len == 0 or p.module_origins.len > std.math.maxInt(u32)) return "missing or oversized module origin map";
    var names: std.StringHashMapUnmanaged(void) = .empty;
    defer names.deinit(gpa);
    for (p.module_origins) |origin| {
        if (!origin.valid()) return "invalid module origin row";
        if ((try names.getOrPut(gpa, origin.path)).found_existing) return "duplicate module origin row";
    }
    for (p.types) |desc| {
        const defining: ?u32 = switch (desc) {
            .error_family => |family| family.module,
            .nominal_record => |record| record.module,
            .enumeration => |enumeration| if (enumeration.module == ir.none) null else enumeration.module,
            else => null,
        };
        if (defining) |index| if (index >= p.module_origins.len) return "nominal module origin out of bounds";
    }
    for (p.module_contracts) |contract| if (contract.comparisonFamily(table)) |family| {
        if (p.module_origins[family.module.?].qualifier() == null) return "unobserved comparison-only contract origin";
    };
    return null;
}

/// Every table, range and function header, checked before any instruction
/// is inspected: instruction checks read other functions' metadata.
fn structure(gpa: std.mem.Allocator, p: ir.Program) error{OutOfMemory}!?Failure {
    const table: ir.types.View = .{ .descs = p.types };
    if (table.malformed()) |reason| return .{ .function = 0, .inst = ir.none, .reason = reason };
    if (try invalidModuleOrigins(gpa, p, table)) |reason| return .{ .function = 0, .inst = ir.none, .reason = reason };
    for (p.code) |inst| {
        if (inst.op != .host_call) continue;
        const call = std.enums.fromInt(host.Call, inst.c) orelse continue;
        const signature = call.signature();
        if (signature.failure != .codec and !signature.readsCodec()) continue;
        const codec = @import("host_codec_sequence.zig");
        var found = false;
        for (p.types, 0..) |desc, index| {
            if (!codec.isErrorFamily(table, @enumFromInt(index))) continue;
            if (found) return .{ .function = 0, .inst = ir.none, .reason = "duplicate CodecError family" };
            if (!codec.validErrorLayout(table, desc.error_family)) return .{ .function = 0, .inst = ir.none, .reason = "invalid CodecError layout" };
            found = true;
        }
        if (!found) return .{ .function = 0, .inst = ir.none, .reason = "missing CodecError for codec operation" };
        break;
    }
    if (p.cli == null and p.cli_entries.len != 0) return .{ .function = 0, .inst = ir.none, .reason = "cli entries without parameters" };
    if (p.cli != null and p.cli_entries.len == 0) return .{ .function = 0, .inst = ir.none, .reason = "cli parameters without entries" };
    var next_cli_param: usize = 0;
    if (p.cli) |all_params| for (p.cli_entries, 0..) |entry, entry_index| {
        if (!fits(entry.params, all_params.len)) return .{ .function = 0, .inst = ir.none, .reason = "bad cli parameter range" };
        if (entry.params.start != next_cli_param) return .{ .function = 0, .inst = ir.none, .reason = "bad cli parameter range" };
        next_cli_param = entry.params.end();
        for (entry.path) |word| if (word.len == 0 or std.mem.eql(u8, word, "help")) return .{ .function = 0, .inst = ir.none, .reason = "bad cli path" };
        for (p.cli_entries[0..entry_index]) |previous| {
            if (previous.path.len != entry.path.len) continue;
            const equal = for (previous.path, entry.path) |a, b| {
                if (!std.mem.eql(u8, a, b)) break false;
            } else true;
            if (equal) return .{ .function = 0, .inst = ir.none, .reason = "duplicate cli path" };
        }
        const params = all_params[entry.params.start..entry.params.end()];
        for (p.cli_entries) |other| {
            if (other.path.len <= entry.path.len) continue;
            const prefix = for (entry.path, other.path[0..entry.path.len]) |a, b| {
                if (!std.mem.eql(u8, a, b)) break false;
            } else true;
            if (prefix and params.len != 0 and !(params.len == 1 and params[0].rest and params[0].item == .str)) return .{ .function = 0, .inst = ir.none, .reason = "bad cli group parameters" };
        }
        for (params, 0..) |param, i| {
        if (param.form == .option and !std.mem.startsWith(u8, param.form.option, "-")) return .{ .function = 0, .inst = ir.none, .reason = "bad cli form" };
        if (param.form == .positional and std.mem.startsWith(u8, param.form.positional, "-")) return .{ .function = 0, .inst = ir.none, .reason = "bad cli form" };
        if (param.form.text()) |form| if ((!cli_form.valid(form) or cli_form.duplicateAliases(form) or (param.rest and std.mem.startsWith(u8, form, "-")) or (std.mem.startsWith(u8, form, "...") and param.item == null) or (std.mem.startsWith(u8, form, "-") and param.ty != .bool and !cli_form.hasMetavar(form)))) return .{ .function = 0, .inst = ir.none, .reason = "bad cli form" };
        if (cli_form.aliases(param.form.text(), param.name, param.default_text != null, "-h") or cli_form.aliases(param.form.text(), param.name, param.default_text != null, "--help")) return .{ .function = 0, .inst = ir.none, .reason = "reserved cli option" };
        for (params[0..i]) |prior| if (cli_form.overlap(param.form.text(), param.name, param.default_text != null, prior.form.text(), prior.name, prior.default_text != null)) return .{ .function = 0, .inst = ir.none, .reason = "duplicate cli option" };
        if (!table.valid(param.ty)) return .{ .function = 0, .inst = ir.none, .reason = "bad cli parameter type" };
        if (param.rest and (param.item == null or i + 1 != params.len or param.default_text != null)) return .{ .function = 0, .inst = ir.none, .reason = "bad cli rest parameter" };
        if (param.item) |item| {
            if (!param.rest and param.default_text == null and (param.form.text() == null or !std.mem.startsWith(u8, param.form.text().?, "-"))) return .{ .function = 0, .inst = ir.none, .reason = "bad cli parameter type" };
            if ((item != .str and item != .path and item != .int and item != .uint and item != .bool) or !table.isList(param.ty) or table.item(param.ty) != item) return .{ .function = 0, .inst = ir.none, .reason = "bad cli parameter type" };
            if (param.rest and item != .str and item != .path) return .{ .function = 0, .inst = ir.none, .reason = "bad cli rest parameter" };
        } else if (param.ty != .str and param.ty != .path and param.ty != .int and param.ty != .uint and param.ty != .bool and param.ty != .duration) return .{ .function = 0, .inst = ir.none, .reason = "bad cli parameter type" };
        if (param.minimum != null and (param.item orelse param.ty) != .int and (param.item orelse param.ty) != .uint) return .{ .function = 0, .inst = ir.none, .reason = "bad cli minimum" };
        }
    };
    if (p.cli) |params| if (next_cli_param != params.len) return .{ .function = 0, .inst = ir.none, .reason = "bad cli parameter range" };
    for (p.slot_types) |t| if (!table.valid(t)) return .{ .function = 0, .inst = ir.none, .reason = "a slot type outside the type table" };
    for (p.global_types) |t| {
        if (!table.valid(t)) return .{ .function = 0, .inst = ir.none, .reason = "a global type outside the type table" };
        if (table.desc(t) == .stream) return .{ .function = 0, .inst = ir.none, .reason = "a stream global" };
    }
    for (p.functions) |f| {
        if (!table.valid(f.ret)) return .{ .function = 0, .inst = ir.none, .reason = "a return type outside the type table" };
        if (table.desc(f.ret) == .stream and f.kind != .pure and f.kind != .proc) return .{ .function = 0, .inst = ir.none, .reason = "a stream return" };
    }
    if (p.functions.len == 0) return .{ .function = 0, .inst = ir.none, .reason = "program has no entry function" };
    const entry = p.functions[0];
    if (entry.kind != .entry or entry.params != 0 or entry.ret != .unit) {
        return .{ .function = 0, .inst = ir.none, .reason = "function 0 is not a parameterless entry" };
    }
    if (p.global_types.len == 0 or !table.isList(p.global_types[0]) or (table.item(p.global_types[0]) != .str and table.item(p.global_types[0]) != .bytes)) {
        return .{ .function = 0, .inst = ir.none, .reason = "global 0 is not the List[Str] of script arguments" };
    }
    if (p.global_names.len != p.global_types.len) {
        return .{ .function = 0, .inst = ir.none, .reason = "globals and their names differ in number" };
    }
    for (p.global_types) |t| {
        if (!table.valid(t)) return .{ .function = 0, .inst = ir.none, .reason = "a global type outside the type table" };
    }
    var code_cursor: usize = 0;
    for (p.functions, 0..) |f, fi| {
        const index: u32 = @intCast(fi);
        const at = struct {
            fn failure(i: u32, reason: []const u8) Failure {
                return .{ .function = i, .inst = ir.none, .reason = reason };
            }
        }.failure;
        if (fi != 0 and f.kind == .entry) return at(index, "a second entry function");
        if (!fits(f.slots, p.slot_types.len)) return at(index, "slot range out of bounds");
        if (f.code.start != code_cursor) return at(index, "code ranges do not partition the code array");
        if (!fits(f.code, p.code.len)) return at(index, "code range out of bounds");
        code_cursor = f.code.end();
        if (f.code.len == 0) return at(index, "function has no code");
        if (f.params > f.slots.len) return at(index, "more parameters than slots");
        if (f.runtime_defaults.len != 0) {
            if (f.runtime_defaults.len != f.params or f.worker_slots != null) return at(index, "bad runtime defaults");
            switch (f.kind) {
                .stream => {},
                .pure, .proc => if (!callDefaultsShape(f, p.code[f.code.start..f.code.end()])) return at(index, "bad call default prologue"),
                else => return at(index, "bad runtime defaults"),
            }
        }
        for (f.plain_defaults) |range| if (!fits(range, f.code.len)) return at(index, "default argument range out of bounds");
        if (f.worker_slots) |worker_slots| {
            if (f.kind != .proc or f.params != 0 or worker_slots.len == 0 or !fits(worker_slots, p.extra.len)) return at(index, "bad worker slots");
            if (f.worker_return == null or !table.valid(f.worker_return.?)) return at(index, "bad worker return type");
            if (f.worker_recovery) |recovery| {
                if (!table.valid(recovery)) return at(index, "bad worker recovery type");
                const desc = table.desc(recovery);
                if (desc != .result and (desc != .typed_result or table.desc(desc.typed_result.failure) != .error_family)) return at(index, "bad worker recovery type");
            }
            const item = p.extra[worker_slots.start];
            for (p.extra[worker_slots.start..worker_slots.end()], 0..) |slot, j| {
                if (slot >= f.slots.len or (j != 0 and slot >= item)) return at(index, "bad worker capture");
            }
        } else if (f.worker_return != null or f.worker_recovery != null or f.worker_fatal != .none) return at(index, "worker return on non-worker");
        for (p.slot_types[f.slots.start..][0..f.params]) |t| {
            const descriptor = table.desc(t);
            if (descriptor == .stream and ((f.kind != .proc and f.kind != .pure and f.kind != .stream) or !table.isStreamItem(descriptor.stream))) return at(index, "a stream parameter");
        }
        if (!fits(f.captures, p.captures.len) or f.late_captures > f.captures.len) return at(index, "capture range out of bounds");
        if (f.kind == .entry and f.captures.len != 0) return at(index, "the entry function captures globals");
        for (p.captures[f.captures.start..][0..f.captures.len]) |g| {
            if (g >= p.global_types.len) return at(index, "capture of a global that does not exist");
        }
        if (f.hasCallDefaults()) {
            const required = f.requiredCaptures(p.captures);
            if (required.len > 1) for (required[0 .. required.len - 1], required[1..]) |left, right| {
                if (!ir.captureLessThan(p.global_names, left, right)) return at(index, "call default captures are not in lexical order");
            };
        }
    }
    if (code_cursor != p.code.len) return .{ .function = 0, .inst = ir.none, .reason = "code outside every function" };
    const at = struct {
        fn failure(reason: []const u8) Failure {
            return .{ .function = 0, .inst = ir.none, .reason = reason };
        }
    }.failure;
    for (p.types) |descriptor| switch (descriptor) {
        .module_handle => |contract| {
            if (contract >= p.module_contracts.len) return at("module handle contract out of bounds");
        },
        .module_callable => |method| {
            if (method.contract >= p.module_contracts.len or method.index >= p.module_contracts[method.contract].methods.len) return at("module callable out of bounds");
            if (table.moduleCallType(p.module_contracts[method.contract].methods[method.index].ret, .result) == null) return at("comparison-only module callable");
        },
        else => {},
    };
    for (p.module_contracts) |contract| {
        for (contract.values, 0..) |value, i| {
            if (value.name.len == 0 or !table.valid(value.ty) or !table.supportsModuleValue(value.ty)) return at("invalid module contract value");
            for (contract.values[0..i]) |previous| if (std.mem.eql(u8, previous.name, value.name)) return at("duplicate module contract value");
            for (contract.methods) |method| if (std.mem.eql(u8, method.name, value.name)) return at("duplicate module contract export");
        }
        for (contract.methods, 0..) |method, i| {
            if (method.kind != .pure and method.kind != .proc) return at("module contract method is not supported");
            if (method.kind == .pure and (method.effects orelse 0) != 0) return at("pure module method has effects");
            if (table.moduleCallType(method.ret, .result) == null and contract.comparisonFamily(table) == null) return at("module contract return type is invalid");
            if (!ir.ModuleFieldDefault.valid(method.field_defaults, table, method.params, method.ret)) return at("invalid module contract field default");
            if (!ir.ModuleSchema.valid(method.schemas, method.params.len)) return at("invalid module contract schema");
            if (method.params.len != method.parameter_names.len or method.params.len != method.parameter_defaults.len or method.params.len != method.parameter_rest.len) return at("module contract parameter count mismatch");
            if (method.effects) |effects| if (effects & 0x80 != 0) return at("module contract has unknown effects");
            for (contract.methods[0..i]) |previous| if (std.mem.eql(u8, previous.name, method.name)) return at("duplicate module contract method");
            for (method.params, 0..) |ty, param| {
                if (!table.comparableModuleParameter(ty)) return at("module contract parameter type is invalid");
                if (method.parameter_rest[param]) return at("module contract rest parameters are not supported");
                for (method.parameter_names[0..param]) |previous| if (std.mem.eql(u8, previous, method.parameter_names[param])) return at("duplicate module contract parameter");
            }
        }
    }
    for (p.exports, 0..) |exported, i| {
        for (p.exports[0..i]) |previous| if (std.mem.eql(u8, previous.name, exported.name)) return at("duplicate module export");
        if (exported.kind == .callable) {
            if (exported.value_type != null) return at("callable export has a value type");
            const index = exported.function orelse return at("callable export has no function");
            if (index == 0 or index >= p.functions.len) return at("module export function out of bounds");
            const function = p.functions[index];
            if (function.worker_slots != null or (function.kind != .pure and function.kind != .proc)) return at("module export is not callable");
            if (exported.parameter_names.len != function.params or exported.parameter_defaults.len != function.params or exported.parameter_thunks.len != function.params or exported.parameter_rest.len != function.params) return at("module export parameter count mismatch");
            if (exported.effects) |effects| if (effects & 0x80 != 0) return at("module export has unknown effects");
            if (function.kind == .proc and exported.effects != function.callable_effects) return at("module export effects do not match function");
            if (function.kind == .pure and (exported.effects orelse 0) != 0) return at("pure module export has effects");
            if (function.callable_names.len != function.params) return at("module export function lacks parameter names");
            if (!ir.ModuleFieldDefault.valid(exported.field_defaults, table, p.slot_types[function.slots.start..][0..function.params], function.ret)) return at("invalid module export field default");
            if (!ir.ModuleSchema.valid(exported.schemas, function.params)) return at("invalid module export schema");
            for (exported.parameter_names, 0..) |name, param| {
                if (!std.mem.eql(u8, name, function.callable_names[param])) return at("module export parameter name does not match function");
                if (table.desc(p.slot_types[function.slots.start + param]) == .stream) return at("a stream parameter on a module export");
                if (name.len == 0) return at("empty module export parameter name");
                for (exported.parameter_names[0..param]) |previous| if (std.mem.eql(u8, previous, name)) return at("duplicate module export parameter");
                if (exported.parameter_rest[param] and param + 1 != function.params) return at("module export rest parameter is not last");
                const thunk = exported.parameter_thunks[param];
                if ((thunk != ir.none) != exported.parameter_defaults[param]) return at("module export default metadata mismatch");
                if (thunk != ir.none) {
                    if (thunk == 0 or thunk >= p.functions.len) return at("module export default out of bounds");
                    const default = p.functions[thunk];
                    if (default.worker_slots != null or default.params != 0 or default.ret != p.slot_types[function.slots.start + param] or default.kind != function.kind) return at("module export default signature mismatch");
                }
            }
        } else {
            if (exported.parameter_names.len != 0 or exported.parameter_defaults.len != 0 or exported.parameter_thunks.len != 0 or exported.parameter_rest.len != 0 or exported.effects != null) return at("non-callable export has callable metadata");
            if (exported.kind == .value) {
                const ty = exported.value_type orelse return at("module value export lacks a type");
                if (!table.valid(ty)) return at("module value export has an invalid type");
                if (exported.function) |index| {
                    if (!table.supportsModuleValue(ty) or index == 0 or index >= p.functions.len) return at("invalid module value getter");
                    const getter = p.functions[index];
                    if (getter.kind != .pure or getter.params != 0 or getter.ret != ty) return at("invalid module value getter signature");
                } else if (table.supportsModuleValue(ty)) return at("module value export has no getter");
            } else if (exported.value_type != null or exported.function != null) return at("unsupported module export has a value or function");
        }
    }
    for (p.assertions) |a| {
        if (a.text >= p.strings.len) return .{ .function = 0, .inst = ir.none, .reason = "assertion text out of bounds" };
    }
    return null;
}

fn fail(function: u32, inst: u32, reason: []const u8) Result {
    return .{ .failed = .{ .function = function, .inst = inst, .reason = reason } };
}

const Slots = struct {
    p: *const ir.Program,
    f: *const ir.Function,
    typed_errors: []const bool,

    fn valid(self: *const Slots, slot: u32) bool {
        return slot < self.f.slots.len;
    }

    fn is(self: *const Slots, slot: u32, t: ir.Type) bool {
        return self.valid(slot) and self.p.slot_types[self.f.slots.start + slot] == t;
    }

    fn signedOperand(self: *const Slots, slot: u32) bool {
        return self.table().integerBase(self.typeOf(slot) orelse return false) == .int;
    }

    fn integer(self: *const Slots, slot: u32) bool {
        const base = self.table().integerBase(self.typeOf(slot) orelse return false);
        return base == .int or base == .uint;
    }

    fn typeOf(self: *const Slots, slot: u32) ?ir.Type {
        if (!self.valid(slot)) return null;
        return self.p.slot_types[self.f.slots.start + slot];
    }

    fn unitResult(self: *const Slots, slot: u32) bool {
        const t = self.typeOf(slot) orelse return false;
        const descriptor = self.table().desc(t);
        return descriptor == .result and descriptor.result == .unit;
    }

    fn list(self: *const Slots, slot: u32) bool {
        const t = self.typeOf(slot) orelse return false;
        return self.table().isList(t);
    }

    fn table(self: *const Slots) ir.types.View {
        return .{ .descs = self.p.types, .typed_errors = self.typed_errors };
    }

    /// The item type of the list in `slot`, which `list` accepted.
    fn item(self: *const Slots, slot: u32) ir.Type {
        return self.table().item(self.typeOf(slot).?);
    }

    fn scalar(self: *const Slots, slot: u32) bool {
        const t = self.typeOf(slot) orelse return false;
        return self.table().isDisplayable(t);
    }

    /// Whether a value of the slot's type may be stored where `want` is
    /// expected: the same type, or `T` or `Null` into a `T?`.
    fn flows(self: *const Slots, slot: u32, want: ir.Type) bool {
        const t = self.typeOf(slot) orelse return false;
        return self.table().desc(t) != .stream and self.table().desc(want) != .stream and self.table().assignable(t, want);
    }

    fn argument(self: *const Slots, slot: u32, want: ir.Type) bool {
        if (want == .unit) return self.is(slot, .unit);
        if (self.table().desc(want) == .stream) return self.is(slot, want);
        return self.flows(slot, want);
    }

    /// Whether `==` and assertion reports apply to the two slots: the
    /// shared equality relation over their types, excluding Null beside
    /// Null and function references.
    fn comparable(self: *const Slots, a: u32, b: u32) bool {
        const ta = self.typeOf(a) orelse return false;
        const tb = self.typeOf(b) orelse return false;
        if (ta == .null and tb == .null) return false;
        if (self.table().desc(ta) == .function_ref or self.table().desc(tb) == .function_ref) return false;
        return self.table().equalityCompatible(ta, tb);
    }
};

/// Returns the extra-pool operand list at `index`, or null when it does not fit.
fn recordShape(table: ir.types.View, ty: ir.Type, expected: []const ir.types.Field) bool {
    if (!table.isRecord(ty)) return false;
    const fields = table.desc(ty).record;
    if (fields.len != expected.len) return false;
    for (fields, expected) |field, want| {
        if (!std.mem.eql(u8, field.name, want.name) or field.ty != want.ty) return false;
    }
    return true;
}

fn operands(p: *const ir.Program, index: u32) ?[]const u32 {
    if (index >= p.extra.len) return null;
    const count = p.extra[index];
    if (count > p.extra.len - index - 1) return null;
    return p.extra[index + 1 ..][0..count];
}

fn insideDeferRange(p: *const ir.Program, f: *const ir.Function, offset: usize) bool {
    const code = p.code[f.code.start..f.code.end()];
    for (code) |inst| if (inst.op == .defer_register and offset >= inst.a and offset <= inst.b) return true;
    return false;
}

fn checkRetryFailure(slots: Slots, source: ir.Type, destination: u32) ?[]const u8 {
    const target_type = slots.typeOf(destination) orelse return "bad retry result";
    const source_desc = slots.table().desc(source);
    const target_desc = slots.table().desc(target_type);
    return switch (source_desc) {
        .result => if (target_desc == .result) null else "bad retry failure type",
        .typed_result => |typed| if (target_desc == .typed_result and target_desc.typed_result.failure == typed.failure) null else if (target_desc == .result and (typed.failure == .str or slots.table().desc(typed.failure) == .error_family)) null else "bad retry failure type",
        else => "bad retry failure type",
    };
}

fn isAssertionFamily(view: ir.types.View, id: u32) bool {
    if (id >= view.descs.len) return false;
    const family = view.desc(@enumFromInt(id));
    return family == .error_family and @import("types.zig").isAssertionErrorFamily(family.error_family);
}

/// One function per opcode: a shared body needs a 423 KiB stack frame, and every call probes each of its pages.
/// They take pointers: a `Program` is hundreds of bytes, and this runs once per instruction.
fn checkInst(patterns: *Patterns, p: *const ir.Program, f: *const ir.Function, offset: usize, typed_errors: []const bool, opaque_references: []const bool, nominal_references: []const bool) error{OutOfMemory}!?[]const u8 {
    return switch (p.code[f.code.start + offset].op) {
        inline else => |op| @call(.never_inline, checkOp, .{ op, patterns, p, f, offset, typed_errors, opaque_references, nominal_references }),
    };
}

fn checkOp(comptime opcode: ir.Op, patterns: *Patterns, p: *const ir.Program, f: *const ir.Function, offset: usize, typed_errors: []const bool, opaque_references: []const bool, nominal_references: []const bool) error{OutOfMemory}!?[]const u8 {
    const inst = p.code[f.code.start + offset];
    const s: Slots = .{ .p = p, .f = f, .typed_errors = typed_errors };
    const pure = f.kind == .pure;
    if (inst.d == ir.fatal_propagation) switch (inst.op) {
        .result_propagate, .result_unwrap, .path_convert, .text_convert => {
            const returned = s.table().desc(f.ret);
            if (!pure or returned == .result or returned == .typed_result) return "fatal propagation requires a plain pure return";
        },
        else => {},
    };
    if (f.worker_slots != null and ir.escapesWorker(inst)) return "a worker propagates control out of its callback";
    if (writes(inst)) |destination| {
        if (s.typeOf(destination)) |ty| if (s.table().desc(ty) == .nonempty) switch (inst.op) {
            .list_new, .list_set, .list_nonempty, .copy, .load_global, .call, .field_get, .error_field, .list_get, .list_index, .list_place_get, .result_value, .result_unwrap, .unwrap, .list_concat, .list_shuffle, .list_sort, .any_require, .map_get, .map_index => {},
            else => return "an operation cannot establish a NonEmpty value",
        };
    }
    if (f.kind == .stream) switch (inst.op) {
        .resource_enter, .cwd_enter, .tempdir_enter => return "unsupported stream control flow",
        else => {},
    };
    if (inst.span != ir.none and inst.span >= p.spans.len) return "span index out of bounds";
    const needs_span = switch (inst.op) {
        .test_temp, .test_script_io, .path_write_atomic => true,
        .require_uint_record, .require_fs_entry_list, .require_status, .range_bounds, .record_read, .field_get, .field_set, .assert_capture, .match_no_arm => true,
        .add, .sub, .mul, .div, .rem, .neg, .inc, .call, .run, .assert, .require_uint, .require_uint_schema, .require_uint_list, .exit, .list_get, .load_global, .main_arity, .main_cast_arg, .main_list_str, .list_get_try, .env_int, .list_index, .list_place_get, .list_set, .unwrap, .test_script, .path_convert, .text_convert, .path_interpolate, .path_read_text, .path_read_bytes, .path_read_prefix, .path_read_lines, .path_exists, .path_is_dir, .path_write, .path_mkdir => true,
        else => false,
    };
    if (needs_span and inst.span == ir.none) return "a fallible instruction has no span";
    if (inst.op == .test_temp and (inst.span == ir.none or p.spans.len < 2 or inst.span > p.spans.len - 2)) return "a test temporary instruction lacks its pair of spans";
    if (inst.op == .test_script_io and (inst.span == ir.none or p.spans.len < 2 or inst.span > p.spans.len - 2)) return "a test script instruction lacks its pair of spans";
    if (inst.op == .list_get_try or inst.op == .env_int or inst.op == .test_script or (inst.op == .path_read_text or inst.op == .path_read_bytes or inst.op == .path_read_prefix or inst.op == .path_read_lines) or inst.op == .path_exists or inst.op == .path_is_dir or inst.op == .path_write or inst.op == .path_write_atomic or inst.op == .path_mkdir) {
        if (inst.span == ir.none or p.spans.len < 2 or inst.span > p.spans.len - 2) return "a propagating instruction lacks its pair of spans";
    }
    switch (opcode) {
        .match_no_arm => {},
        .register_hook => {
            if (f.kind != .entry or inst.span == ir.none or inst.a >= ir.hook_signal_count or inst.b == 0 or inst.b >= p.functions.len) return "bad signal hook";
            if (inst.d != ir.none and inst.d >= p.ints.len) return "bad signal hook duration";
            const hook = p.functions[inst.b];
            if (hook.kind != .proc or hook.params != 0 or hook.worker_slots != null) return "bad signal hook body";
        },
        .scope_enter, .scope_leave, .defer_end => {
            if (inst.span == ir.none or inst.span >= p.spans.len) return "bad cleanup span";
            if (inst.op == .scope_enter and inst.c != 0 and
                (inst.c != ir.frame_scope or offset != 0 or inst.b != 0 or inst.d != ir.none)) return "bad frame scope";
            if (inst.op == .scope_enter and inst.d != ir.none and !s.is(inst.d, .str)) return "bad context label";
            if (inst.op == .scope_enter and (inst.b > 1 or (inst.b != 0 and (inst.d != ir.none or !s.is(inst.a, .int))))) return "bad par-map item scope";
            if (inst.op == .scope_leave) {
                if (inst.c > ir.scope_return) return "bad scope exit";
                if (inst.b != 0 and inst.b != ir.scope_value) return "bad scope result";
                if (inst.d != ir.none) {
                    const ty = s.typeOf(inst.d) orelse return "bad scope result";
                    const desc = s.table().desc(ty);
                    if (inst.b == 0 and desc != .result and (inst.c == 0 or desc != .typed_result)) return "bad scope result";
                    if (inst.c != 0 and inst.b != 0) return "bad scope result";
                }
            }
        },
        .defer_register => if (pure or inst.a >= f.code.len or inst.b >= f.code.len or inst.a > inst.b or p.code[f.code.start + inst.b].op != .defer_end or inst.c > ir.defer_on_error) return "bad defer range" else {
            const end = p.code[f.code.start + inst.b].a;
            if (inst.d != ir.none and (inst.d < f.params or inst.d > end or end > f.slots.len)) return "bad defer temporary range";
        },
        .recovery_begin => {
            if (inst.span != ir.none and (p.spans.len < 2 or inst.span > p.spans.len - 2)) return "bad recovery span";
            const result = s.typeOf(inst.a) orelse return "bad recovery result";
            const desc = s.table().desc(result);
            const typed_recovery = desc == .typed_result and
                (desc.typed_result.failure == .str or s.table().desc(desc.typed_result.failure) == .error_family);
            if ((desc != .result and !(inst.c == ir.retry_recovery and desc == .typed_result) and !(inst.c != ir.retry_recovery and typed_recovery))) return "bad recovery result";
            if (inst.c != ir.retry_recovery and inst.c != 0) return "bad recovery policy";
            if (inst.d != ir.none and (inst.c != ir.retry_recovery or inst.d != 1)) return "bad recovery policy";
        },
        .within_begin => {
            const ty = s.typeOf(inst.a) orelse return "bad within result";
            if (pure or !s.is(inst.c, .duration) or s.table().desc(ty) != .result or inst.span >= p.spans.len or inst.b >= f.code.len or p.code[f.code.start + inst.b].op != .scope_leave) return "bad within scope";
        },
        .recovery_end => {},
        .resource_enter => {
            const ty = s.typeOf(inst.a) orelse return "bad resource entry";
            if (pure or inst.span == ir.none or (ty != .sqlite_db and ty != .ssh_session and ty != .fs_root and ty != .fs_lock and ty != .fs_file and ty != .tcp_listener and ty != .tcp_connection and ty != .udp_socket and ty != .http_stream)) return "bad resource entry";
        },
        .env_enter, .env_set => {
            const value = s.typeOf(inst.a) orelse return "bad environment scope";
            if (!s.is(inst.b, .str) or (inst.d != ir.none and (inst.op == .env_set or inst.d != 1))) return "bad environment operation";
            const listed = s.list(inst.a) and (s.item(inst.a) == .path or s.item(inst.a) == .rel_path);
            if (pure or (!listed and value != .str and value != .path and value != .rel_path)) return "bad environment value";
            if (inst.span == ir.none or (inst.op == .env_enter and (p.spans.len < 2 or inst.span > p.spans.len - 2))) return "bad environment span";
        },
        .cwd_enter => {
            const target = s.typeOf(inst.a) orelse return "bad directory scope";
            if (pure or (target != .str and target != .path and target != .rel_path) or (inst.d != ir.none and inst.d != 1)) return "bad directory scope";
            if (inst.b >= p.spans.len or inst.span == ir.none or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad directory scope span";
        },
        .tempdir_enter => {
            if (pure or !s.is(inst.a, .path) or (inst.d != ir.none and inst.d != 1)) return "bad temporary directory scope";
            if (inst.b != ir.none) {
                const target = s.typeOf(inst.b) orelse return "bad temporary directory scope";
                if (target != .str and target != .path and target != .rel_path) return "bad temporary directory scope";
            }
            if (inst.span == ir.none or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad temporary directory scope span";
        },
        .context_register => if (pure or inst.a > 1 or inst.span == ir.none) return "bad context boundary",
        .scope_entered => {
            const t = s.typeOf(inst.a) orelse return "bad scope entry result";
            if (pure or s.table().desc(t) != .result) return "bad scope entry result";
        },
        .random_bytes => {
            const result = s.table().desc(s.typeOf(inst.a) orelse return "bad random result");
            if (pure or result != .result or result.result != .bytes or !s.is(inst.b, .int) or inst.span == ir.none or inst.span >= p.spans.len) return "bad random bytes";
        },
        .io_stdin_bytes => {
            const result = s.table().desc(s.typeOf(inst.a) orelse return "bad stdin result");
            if (pure or result != .result or result.result != .bytes or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad stdin read";
        },
        .fs_root_read, .fs_root_metadata, .fs_root_readlink => {
            const view = s.table();
            const result = view.desc(s.typeOf(inst.a) orelse return "bad FsRoot observation result");
            if (pure or result != .result or !s.is(inst.b, .fs_root) or !s.is(inst.c, .rel_path) or
                p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad FsRoot observation";
            const contract = @import("fs_root_contract.zig");
            switch (inst.op) {
                .fs_root_read => if (!contract.matchesRecord(contract.ReadField, view, result.result) or (inst.d != ir.none and !s.is(inst.d, .int))) return "bad FsRoot.read_result",
                .fs_root_metadata => if (!contract.matchesRecord(contract.MetadataField, view, result.result) or inst.d != ir.none) return "bad FsRoot.metadata",
                .fs_root_readlink => if (!contract.matchesRecord(contract.ReadlinkField, view, result.result) or inst.d != ir.none) return "bad FsRoot.readlink_result",
                else => unreachable,
            }
        },
        .host_call, .feed_begin => {
            const call = std.enums.fromInt(host.Call, inst.c) orelse return "bad host call";
            if (call == .hash_digest_stream) return "bad host call";
            if (inst.op == .feed_begin) {
                const fed = operands(p, inst.b) orelse return "bad host call operands";
                const source = host.archiveSource(call) orelse return "bad fed call";
                if (fed.len <= source or fed[source] == ir.none) return "bad fed call";
                if (s.table().desc(s.typeOf(fed[source]) orelse return "bad fed call") != .stream) return "bad fed call";
            }
            const signature = call.signature();
            const view = s.table();
            const result = s.typeOf(inst.a) orelse return "bad host call result";
            const payload = if (signature.fallible) switch (view.desc(result)) {
                .result => |item| if (signature.failure == .untyped) item else return "bad host call result",
                .typed_result => |typed| if (signature.failure.matches(view, typed.failure)) typed.item else return "bad host call result",
                .stream => if (host.streamCall(call)) result else return "bad host call result",
                else => return "bad host call result",
            } else result;
            if ((pure and signature.forbidsPure()) or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad host call";
            if (host.codecSchemaCall(call)) {
                if (inst.d != @intFromEnum(payload)) return "bad host call schema";
            } else if (inst.d != ir.none or !host.matchesOutput(signature.output, view, payload)) return "bad host call";
            const args = operands(p, inst.b) orelse return "bad host call operands";
            if (args.len != host.operandCount(call)) return "bad host call arity";
            for (args, 0..) |arg, index| {
                if (arg == ir.none) {
                    if (!host.operandOptional(call, index)) return "bad host call argument";
                    continue;
                }
                const actual = s.typeOf(arg) orelse return "bad host call argument";
                const want = host.operandArg(call, index);
                if (!want.matches(view, actual) and !(want == .path and actual == .rel_path)) return "bad host call argument";
            }
        },
        .fs_lock_field => if (!s.is(inst.b, .fs_lock) or !(s.is(inst.a, .path) or s.is(inst.a, .bool))) return "bad FsLock field",
        .fs_open_root => {
            const result = s.table().desc(s.typeOf(inst.a) orelse return "bad fs.open_root result");
            if (pure or result != .result or result.result != .fs_root or !s.is(inst.b, .path) or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad fs.open_root";
        },
        .glob_literal => {
            const result = s.table().desc(s.typeOf(inst.a) orelse return "bad glob result");
            if (pure or result != .list or result.list != .path or inst.b >= p.strings.len or inst.span >= p.spans.len) return "bad glob literal";
        },
        .fs_cwd => {
            const result = s.typeOf(inst.a) orelse return "bad fs.cwd result";
            if (pure or s.table().desc(result) != .result or s.table().desc(result).result != .path) return "bad fs.cwd result";
        },
        .process_script_path => {
            const result = s.typeOf(inst.a) orelse return "bad process.script_path result";
            if (pure or s.table().desc(result) != .result or s.table().desc(result).result != .path or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad process.script_path result";
        },
        .env_path_value => if (pure or !s.is(inst.a, .env_path_list)) return "bad environment path snapshot",
        .env_path_change => {
            const result = s.typeOf(inst.a) orelse return "bad environment path change";
            const desc = s.table().desc(result);
            if (pure or desc != .result or !s.is(inst.b, .env_path_list) or inst.d > 2 or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad environment path change";
            if (inst.d == 2) {
                if (inst.c != ir.none or desc.result != .path) return "bad environment path pop";
            } else if (desc.result != .unit or !s.flows(inst.c, .path)) return "bad environment path argument";
        },
        .env_get => {
            const result = s.typeOf(inst.a) orelse return "bad env.get result";
            if (pure or s.table().desc(result) != .result or !s.is(inst.b, .str) or (inst.c != ir.none and !s.is(inst.c, .str)) or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad env.get result";
            const item = s.table().desc(result).result;
            const read_ok = if (inst.d == ir.none) item == .str else inst.c == ir.none and switch (std.enums.fromInt(ir.EnvRead, inst.d) orelse return "bad env.get result") {
                .path => item == .path,
                .path_list => s.table().desc(item) == .list and s.table().desc(item).list == .path,
            };
            if (!read_ok) return "bad env.get result";
        },
        .sqlite_open => {
            const t = s.typeOf(inst.a) orelse return "bad sqlite result";
            if (pure or sqlite_adapter.resultItem(s.table(), t) != .sqlite_db or (inst.b != ir.none and !s.is(inst.b, .path))) return "bad sqlite open";
            if ((inst.b == ir.none and inst.c != ir.none) or (inst.d != ir.none and !s.is(inst.d, .duration))) return "bad sqlite open";
            if (inst.c != ir.none) {
                const mode = s.typeOf(inst.c) orelse return "bad sqlite mode";
                if (s.table().desc(mode) != .enumeration) return "bad sqlite mode";
                const enumeration = s.table().desc(mode).enumeration;
                if (!std.mem.eql(u8, enumeration.name, "sqlite.OpenMode") or enumeration.variants.len != 3) return "bad sqlite mode";
                if (!std.mem.eql(u8, enumeration.variants[0], "ReadOnly") or !std.mem.eql(u8, enumeration.variants[1], "ReadWrite") or !std.mem.eql(u8, enumeration.variants[2], "Create")) return "bad sqlite mode";
            }
        },
        .sqlite_close => {
            const t = s.typeOf(inst.a) orelse return "bad sqlite result";
            if (pure or sqlite_adapter.resultItem(s.table(), t) != .unit or !s.is(inst.b, .sqlite_db)) return "bad sqlite close";
        },
        .str_replace => {
            const args = operands(p, inst.c) orelse return "bad string replacement operands";
            if (!s.is(inst.a, .str) or !s.is(inst.b, .str) or args.len != 2 or !s.is(args[0], .str) or !s.is(args[1], .str)) return "bad string replacement";
        },
        .int_float => if (!s.is(inst.a, .float) or !s.signedOperand(inst.b)) return "bad int to float",
        .float_ceil, .str_parse_float => {
            const target = s.table().desc(s.typeOf(inst.a) orelse return "bad numeric conversion output");
            const from: ir.Type = if (inst.op == .float_ceil) .float else .str;
            const to: ir.Type = if (inst.op == .float_ceil) .int else .float;
            if (target != .result or target.result != to or !s.is(inst.b, from) or inst.span == ir.none) return "bad numeric conversion";
        },
        .float_atan2, .float_pow => if (!s.is(inst.a, .float) or !s.is(inst.b, .float) or !s.is(inst.c, .float)) return if (inst.op == .float_atan2) "bad atan2 operands" else "bad pow operands",
        .int_bitset => {
            if (!s.is(inst.a, .int) or !s.is(inst.b, .int) or !s.is(inst.c, .int) or std.enums.fromInt(ir.IntBitset, inst.d) == null or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad bitset operands";
        },
        .float_format_number => {
            const result = s.typeOf(inst.a) orelse return "bad numeric format result";
            const args = operands(p, inst.c) orelse return "bad numeric format operands";
            if (s.table().desc(result) != .result or s.table().desc(result).result != .str or !s.is(inst.b, .float) or
                args.len != 2 or !s.is(args[0], .str) or (args[1] != ir.none and !s.is(args[1], .int)) or inst.span == ir.none) return "bad numeric format";
        },
        .str_transform => {
            if (inst.d > @intFromEnum(ir.TextTransform.squeeze) or !s.is(inst.b, .str)) return "bad text transform";
            const op: ir.TextTransform = @enumFromInt(inst.d);
            const args = operands(p, inst.c) orelse return "bad text transform operands";
            const count: usize = switch (op) { .reverse, .count_words => 0, .delete, .squeeze => 1, .translate => 2 };
            if (args.len != count or !s.is(inst.a, if (op == .count_words) .int else .str)) return "bad text transform result";
            for (args, 0..) |arg, index| {
                if (op == .squeeze and index == 0 and arg == ir.none) continue;
                if (!s.is(arg, .str)) return "bad text transform argument";
            }
        },
        .str_fields, .str_wrap => {
            if (!s.list(inst.a) or s.item(inst.a) != .str or !s.is(inst.b, .str) or inst.span == ir.none) return "bad text operation";
            if (inst.op == .str_wrap and !s.is(inst.c, .int)) return "bad wrap width";
            if (inst.op == .str_fields and inst.c != ir.none and !s.is(inst.c, .str)) return "bad fields delimiter";
        },
        .str_split => {
            const args = operands(p, inst.c) orelse return "bad string split operands";
            if (!s.list(inst.a) or s.item(inst.a) != .str or !s.is(inst.b, .str) or args.len != 2 or !s.is(args[0], .str) or (args[1] != ir.none and !s.is(args[1], .int))) return "bad string split";
        },
        .str_find => {
            const args = operands(p, inst.c) orelse return "bad string find operands";
            const result = s.typeOf(inst.a) orelse return "bad string find result";
            const receiver = s.typeOf(inst.b) orelse return "bad string find operands";
            if (s.table().desc(result) != .optional or s.table().desc(result).optional != .int or
                (receiver != .str and receiver != .bytes) or args.len != 2 or !s.is(args[0], receiver) or (args[1] != ir.none and !s.is(args[1], .int)))
                return "bad string find operands";
        },
        .sqlite_execute, .sqlite_query => {
            const t = s.typeOf(inst.a) orelse return "bad sqlite result";
            if (pure or !s.is(inst.b, .sqlite_db)) return "bad sqlite statement";
            const item = sqlite_adapter.resultItem(s.table(), t) orelse return "bad sqlite statement";
            if (inst.op == .sqlite_execute and item != .int) return "bad sqlite execute result";
            if (inst.op == .sqlite_query) {
                if (!s.table().isRecord(item)) return "bad sqlite query result";
                const fields = s.table().desc(item).record;
                if (fields.len != 2 or !std.mem.eql(u8, fields[0].name, "columns") or !std.mem.eql(u8, fields[1].name, "rows")) return "bad sqlite query result";
                if (!s.table().isList(fields[0].ty) or s.table().item(fields[0].ty) != .str or !s.table().isList(fields[1].ty)) return "bad sqlite query result";
                const row = s.table().item(fields[1].ty);
                if (!s.table().isList(row)) return "bad sqlite query row";
                const cell = s.table().item(row);
                if (!s.table().isOptional(cell)) return "bad sqlite query cell";
                const present = s.table().present(cell);
                if (!s.table().isUnion(present)) return "bad sqlite query cell";
                const members = s.table().desc(present).@"union";
                if (!std.mem.eql(ir.Type, members, &.{ .int, .float, .str, .bytes })) return "bad sqlite query cell";
            }
            const args = operands(p, inst.c) orelse return "bad sqlite operands";
            if (args.len != 2 or !s.is(args[0], .str) or (args[1] != ir.none and !s.list(args[1]))) return "bad sqlite operands";
        },
        .sqlite_begin, .sqlite_commit, .sqlite_rollback, .sqlite_in_transaction => {
            const t = s.typeOf(inst.a) orelse return "bad sqlite result";
            if (pure or !s.is(inst.b, .sqlite_db) or sqlite_adapter.resultItem(s.table(), t) != (if (inst.op == .sqlite_in_transaction) ir.Type.bool else ir.Type.unit)) return "bad sqlite transaction";
            if (inst.c != ir.none) {
                const mode = s.typeOf(inst.c) orelse return "bad sqlite mode";
                if (inst.op != .sqlite_begin or s.table().desc(mode) != .enumeration) return "bad sqlite mode";
                const enumeration = s.table().desc(mode).enumeration;
                if (!std.mem.eql(u8, enumeration.name, "sqlite.TransactionMode") or enumeration.variants.len != 3) return "bad sqlite mode";
                if (!std.mem.eql(u8, enumeration.variants[0], "Deferred") or !std.mem.eql(u8, enumeration.variants[1], "Immediate") or !std.mem.eql(u8, enumeration.variants[2], "Exclusive")) return "bad sqlite mode";
            }
        },
        .result_ok => {
            const t = s.typeOf(inst.a) orelse return "bad result destination";
            const item = switch (s.table().desc(t)) { .result => |v| v, .typed_result => |v| v.item, else => return "bad result destination" };
            if (item == .unit) {
                if (inst.b != ir.none and !s.is(inst.b, .unit)) return "bad result success";
            } else if (s.table().desc(item) == .stream) {
                if (!s.is(inst.b, item) or (f.kind != .proc and f.kind != .entry) or inst.span == ir.none or inst.span >= p.spans.len) return "bad result stream success";
            } else if (!s.flows(inst.b, item)) return "bad result success";
        },
        .result_fail => {
            const t = s.typeOf(inst.a) orelse return "bad result destination";
            const operand = s.typeOf(inst.b) orelse return "bad result failure";
            const valid = switch (s.table().desc(t)) {
                .failure => operand == .str,
                .result => operand == .str or s.table().desc(operand) == .error_family or s.table().desc(operand) == .failure,
                else => false,
            };
            if (!valid) return "bad result failure";
        },
        .result_cause, .result_context => {
            const result = s.typeOf(inst.a) orelse return "bad result annotation";
            const descriptor = s.table().desc(result);
            if ((descriptor != .result and descriptor != .typed_result) or !s.is(inst.b, result)) return "bad result annotation";
            if (inst.op == .result_cause) {
                const cause = s.typeOf(inst.c) orelse return "bad error cause";
                const desc = s.table().desc(cause);
                if (desc != .failure and desc != .error_family) return "bad error cause";
            } else if (!s.is(inst.c, .str) or (inst.d != ir.none and !s.is(inst.d, .str))) return "bad result context";
        },
        .typed_error_new => {
            const t = s.typeOf(inst.a) orelse return "bad error destination";
            const desc = s.table().desc(t);
            if (desc != .error_family or inst.c >= desc.error_family.variants.len) return "bad error destination";
            const values = operands(p, inst.b) orelse return "bad error operands";
            const fields = desc.error_family.variants[inst.c].fields;
            if (values.len != fields.len) return "bad error field count";
            for (values, fields) |value, field| if (!s.flows(value, field.ty)) return "bad error field type";
        },
        .result_error => {
            const dst = s.typeOf(inst.a) orelse return "bad typed result destination";
            const desc = s.table().desc(dst);
            if (desc != .typed_result or !s.is(inst.b, desc.typed_result.failure)) return "bad typed result failure";
        },
        .result_error_value => {
            const src = s.typeOf(inst.b) orelse return "bad typed result operand";
            const desc = s.table().desc(src);
            const output = s.typeOf(inst.a) orelse return "bad typed error projection";
            if (inst.span == ir.none) return "bad typed error projection";
            switch (desc) {
                .result => if (s.table().desc(output) != .failure and s.table().desc(output) != .error_family) return "bad Error projection",
                .typed_result => |result| if (output != result.failure and (s.table().desc(output) != .failure or s.table().desc(result.failure) != .error_family)) return "bad typed error projection",
                .failure => if (s.table().desc(output) != .error_family) return "bad typed error projection",
                else => return "bad typed error projection",
            }
        },
        .failure_errno => {
            const src = s.typeOf(inst.b) orelse return "bad Error operand";
            const dst = s.typeOf(inst.a) orelse return "bad Error errno projection";
            const view = s.table();
            const readable = view.desc(src) == .failure or view.desc(src) == .error_family;
            if (!readable or !view.isOptional(dst) or view.present(dst) != .int) return "bad Error errno projection";
        },
        .failure_kind => {
            const src = s.typeOf(inst.b) orelse return "bad Error operand";
            if (!s.table().isProcessError(src) or !s.is(inst.a, .str)) return "bad Error kind projection";
        },
        .failure_message => {
            const src = s.typeOf(inst.b) orelse return "bad Error operand";
            const descriptor = s.table().desc(src);
            if ((descriptor != .failure and descriptor != .error_family) or !s.is(inst.a, .str)) return "bad Error message projection";
        },
        .error_field => {
            const src = s.typeOf(inst.b) orelse return "bad error operand";
            const desc = s.table().desc(src);
            if (desc != .error_family or inst.d >= desc.error_family.variants.len) return "bad error field projection";
            const fields = desc.error_family.variants[inst.d].fields;
            if (inst.c >= fields.len or !s.is(inst.a, fields[inst.c].ty)) return "bad error field projection";
        },
        .is_error_variant => {
            const src = s.typeOf(inst.b) orelse return "bad error operand";
            const desc = s.table().desc(src);
            if (desc != .error_family or inst.c >= desc.error_family.variants.len or !s.is(inst.a, .bool)) return "bad error variant test";
        },
        .is_result_fail => {
            const t = s.typeOf(inst.b) orelse return "bad result operand";
            if (!s.is(inst.a, .bool) or (s.table().desc(t) != .result and s.table().desc(t) != .typed_result)) return "bad result test";
        },
        .result_unwrap, .result_value => {
            const t = s.typeOf(inst.b) orelse return "bad result operand";
            const item = switch (s.table().desc(t)) { .result => |v| v, .typed_result => |v| v.item, else => return "bad result operand" };
            const enclosing_return = f.worker_return orelse f.ret;
            if (item == .unit or !s.is(inst.a, item) or inst.span == ir.none or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad result unwrapping";
            if (inst.op == .result_value and inst.d != ir.none and inst.d != ir.fatal_propagation) return "bad result unwrapping";
            if (inst.op == .result_unwrap and inst.d == ir.retry_propagation) {
                if (checkRetryFailure(s, t, inst.c)) |reason| {
                    if (!insideDeferRange(p, f, offset)) return reason;
                }
                return null;
            }
            if (inst.op == .result_unwrap and s.table().desc(t) == .typed_result) {
                const ret = s.table().desc(enclosing_return);
                const failure = s.table().desc(t).typed_result.failure;
                const outward_failure = s.table().desc(failure) == .error_family or s.table().present(failure) == .str;
                const entry_failure = (f.kind == .entry or f.kind == .@"test") and inst.d == ir.none and outward_failure;
                const plain_proc_failure = f.kind == .proc and f.explicit_plain_return and f.worker_slots == null and ret != .result and ret != .typed_result and inst.d == ir.none and outward_failure;
                const recovered_failure = inst.d == 1 and s.table().desc(failure) == .error_family;
                const worker_recovery = if (f.worker_recovery) |recovery| blk: {
                    const recovery_desc = s.table().desc(recovery);
                    break :blk if (recovery_desc == .result) s.table().desc(failure) == .error_family else recovery_desc.typed_result.failure == failure;
                } else false;
                const worker_failure = f.worker_slots != null and f.worker_recovery == null and inst.d == ir.none and outward_failure and (enclosing_return == .unit or ret == .result or f.worker_fatal != .none);
                const process_to_error = f.kind == .proc and f.worker_slots == null and inst.d == ir.none and ret == .result and s.table().isProcessResult(t);
                const pure_failure = inst.d == ir.fatal_propagation and outward_failure;
                if (!entry_failure and !plain_proc_failure and !pure_failure and !recovered_failure and !worker_recovery and !worker_failure and !process_to_error and (ret != .typed_result or ret.typed_result.failure != failure)) return "typed error cannot propagate to the return type";
            }
            if (inst.op == .result_unwrap and inst.d == ir.none and s.table().desc(t) == .result and s.table().desc(enclosing_return) == .typed_result) return "untyped error cannot propagate to a typed return";
            if (inst.op == .result_unwrap and f.worker_slots != null and f.worker_fatal == .none and f.worker_recovery == null and inst.d == ir.none and enclosing_return != .unit and s.table().desc(enclosing_return) != .result and s.table().desc(enclosing_return) != .typed_result) return "worker propagation requires an enclosing Result, entry or plain function";
            if (inst.op == .result_unwrap and inst.d == ir.none and pure and s.table().desc(f.ret) != .result and s.table().desc(f.ret) != .typed_result) return "a pure function propagates without a Result";
        },
        .is_result_error_variant => {
            const view = s.table();
            const result = view.desc(s.typeOf(inst.b) orelse return "bad error variant subject");
            const family: ir.Type = @enumFromInt(inst.c);
            if (!s.is(inst.a, .bool) or (result != .result and result != .typed_result and result != .failure) or !view.valid(family)) return "bad error variant test";
            const def = view.desc(family);
            if (def != .error_family or inst.d >= def.error_family.variants.len) return "bad error variant test";
        },
        .is_result_error_facet => {
            const view = s.table();
            const subject = s.typeOf(inst.b) orelse return "bad error facet subject";
            const result = view.desc(subject);
            if (!s.is(inst.a, .bool) or (result != .result and result != .typed_result and result != .failure and subject != .any) or inst.c >= @typeInfo(ir.ErrorFacet).@"enum".field_names.len) return "bad error facet test";
        },
        .is_result_error_named_facet => {
            const view = s.table();
            const subject = s.typeOf(inst.b) orelse return "bad error facet subject";
            const result = view.desc(subject);
            if (!s.is(inst.a, .bool) or (result != .result and result != .typed_result and result != .failure and subject != .any) or inst.c >= p.strings.len) return "bad error facet test";
        },
        .observer_propagate => {
            const t = s.typeOf(inst.a) orelse return "bad observer result";
            const view = s.table();
            const valid = switch (view.desc(t)) {
                .result => |item| item == .unit,
                .typed_result => |typed| typed.item == .unit and view.isStreamError(typed.failure),
                else => false,
            };
            const error_bit = @as(u8, 1) << @intFromEnum(@import("ast.zig").Effect.@"error");
            const proc_failure = f.kind == .proc and f.worker_slots == null and view.desc(f.ret) != .typed_result and
                (f.callable_effects == null or f.callable_effects.? & error_bit != 0);
            if (!valid or (f.kind != .entry and !proc_failure and view.desc(f.ret) != .result)) return "bad observer result";
            if (inst.span == ir.none or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad observer origin";
        },
        .result_propagate => {
            const t = s.typeOf(inst.a) orelse return "bad result operand";
            const source = s.table().desc(t);
            const enclosing_return = f.worker_return orelse f.ret;
            if (inst.span == ir.none or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad result propagation";
            if (inst.d == ir.retry_propagation) {
                const item = switch (source) { .result => |value| value, .typed_result => |value| value.item, else => return "bad retry operand" };
                if (item != .unit) return "bad retry operand";
                if (checkRetryFailure(s, t, inst.c)) |reason| {
                    if (!insideDeferRange(p, f, offset)) return reason;
                }
                return null;
            }
            if (source == .typed_result) {
                const target = s.table().desc(enclosing_return);
                const failure = source.typed_result.failure;
                const nominal = s.table().desc(failure) == .error_family;
                const text = s.table().present(failure) == .str;
                const outward_failure = ((f.kind == .entry or f.kind == .@"test") and (nominal or text)) or
                    (f.kind == .proc and f.worker_slots == null and target != .typed_result and (nominal or (text and f.explicit_plain_return and target != .result)));
                const recovered_failure = inst.d == 1 and s.table().desc(source.typed_result.failure) == .error_family;
                const worker_recovery = if (f.worker_recovery) |recovery| blk: {
                    const recovery_desc = s.table().desc(recovery);
                    break :blk if (recovery_desc == .result) s.table().desc(source.typed_result.failure) == .error_family else recovery_desc.typed_result.failure == source.typed_result.failure;
                } else false;
                const broad_return = target == .result and (s.table().desc(source.typed_result.failure) == .error_family or source.typed_result.failure == .str);
                const worker_failure = f.worker_slots != null and f.worker_recovery == null and inst.d == ir.none and enclosing_return == .unit and (nominal or text);
                const pure_failure = (inst.d == ir.fatal_propagation or (f.worker_fatal != .none and inst.d == ir.none)) and (nominal or text);
                if ((inst.d != ir.none and !recovered_failure and !pure_failure) or (source.typed_result.item != .unit and !(f.kind == .entry and enclosing_return == .unit)) or (!broad_return and !outward_failure and !worker_failure and !pure_failure and !recovered_failure and !worker_recovery and (target != .typed_result or target.typed_result.failure != source.typed_result.failure))) return "bad typed result propagation";
                return null;
            }
            if (source != .result or (source.result != .unit and f.kind != .entry)) return "bad result propagation";
            if (inst.d == ir.none and s.table().desc(enclosing_return) == .typed_result) {
                const in_action = for (p.code[f.code.start..f.code.start + offset]) |registration| {
                    if (registration.op == .defer_register and offset >= registration.a and offset < registration.b) break true;
                } else false;
                if (!in_action) return "untyped error cannot propagate to a typed return";
            }
            if (f.worker_slots != null and f.worker_fatal == .none and inst.d == ir.none and enclosing_return != .unit and s.table().desc(enclosing_return) != .result) return "worker propagation requires an enclosing Result, entry or plain function";
            if (inst.d == ir.none and pure and s.table().desc(f.ret) != .result) return "a pure function propagates without a Result";
        },
        .enum_new => {
            const ty = s.typeOf(inst.a) orelse return "bad enum destination";
            const desc = s.table().desc(ty);
            if (desc != .enumeration or inst.b >= desc.enumeration.variants.len) return "bad enum variant";
            const payloads = desc.enumeration.payloads orelse return "bad enum payload";
            const args = operands(p, inst.c) orelse return "bad enum operands";
            if (args.len == 0 or args.len != payloads[inst.b].len) return "bad enum payload";
            for (args, payloads[inst.b]) |arg, field| if (!s.argument(arg, field)) return "bad enum payload type";
        },
        .enum_is => {
            const ty = s.typeOf(inst.b) orelse return "bad enum test";
            const desc = s.table().desc(ty);
            if (!s.is(inst.a, .bool) or desc != .enumeration or inst.c >= desc.enumeration.variants.len) return "bad enum test";
        },
        .enum_field => {
            const ty = s.typeOf(inst.b) orelse return "bad enum field";
            const desc = s.table().desc(ty);
            if (desc != .enumeration or inst.c >= desc.enumeration.variants.len) return "bad enum field";
            const payloads = desc.enumeration.payloads orelse return "bad enum field";
            const fields = payloads[inst.c];
            if (inst.d >= fields.len or !s.is(inst.a, fields[inst.d])) return "bad enum field";
        },
        .const_int => {
            const t = s.typeOf(inst.a) orelse return "bad const_int";
            if (inst.b >= p.ints.len) return "bad const_int";
            if (s.table().desc(t) == .bounded) {
                if (!s.table().desc(t).bounded.contains(p.ints[inst.b])) return "bad bounded constant";
            } else if (t != .int) {
                const desc = s.table().desc(t);
                if (desc != .enumeration or p.ints[inst.b] < 0 or p.ints[inst.b] >= desc.enumeration.variants.len) return "bad const_int";
                if (desc.enumeration.payloads) |payloads| if (payloads[@intCast(p.ints[inst.b])].len != 0) return "bad enum constant";
            }
        },
        .const_float => if (!s.is(inst.a, .float) or inst.b >= p.ints.len) return "bad const_float",
        .const_unsigned => {
            if (!(s.is(inst.a, .uint) or s.is(inst.a, .duration)) or inst.b >= p.ints.len) return "bad const_unsigned";
            if (s.is(inst.a, .uint) and p.ints[inst.b] < 0) return "bad const_unsigned";
        },
        .require_uint => {
            if (!s.is(inst.a, .uint) or !s.is(inst.b, .int) or (inst.c == ir.none and (f.ret != .uint or f.kind == .entry or f.kind == .@"test")) or (inst.c != ir.none and inst.c >= 2 and inst.c - 2 >= p.strings.len)) return "bad require_uint";
            if (inst.d != ir.none and (inst.d != ir.constraint_caller_span or !(pure or f.kind == .stream) or inst.c == ir.none or inst.c < 2)) return "bad unsigned argument span";
        },
        .require_uint_schema => {
            const mode = std.enums.fromInt(ir.MapKeyCheck, inst.c) orelse return "bad require_uint_schema";
            if (!s.is(inst.a, .uint) or !s.is(inst.b, .int)) return "bad require_uint_schema";
            if (mode.propagates() and (p.spans.len < 2 or inst.span > p.spans.len - 2)) return "bad require_uint_schema";
            if (mode == .result and s.table().desc(f.ret) != .result) return "bad require_uint_schema";
            if (mode == .proc_error) {
                const error_bit = @as(u8, 1) << @intFromEnum(@import("ast.zig").Effect.@"error");
                const ret = s.table().desc(f.ret);
                if (f.kind != .proc or !f.explicit_plain_return or f.worker_slots != null or ret == .result or ret == .typed_result or
                    (f.callable_effects orelse 0) & error_bit == 0) return "bad require_uint_schema";
            }
        },
        .require_uint_list => {
            if (!s.list(inst.a) or !s.list(inst.b) or inst.c > 1) return "bad require_uint_list";
            const want = s.item(inst.a);
            const input = s.item(inst.b);
            const optional = inst.c == 1;
            if (optional and (s.table().desc(want) != .optional or s.table().desc(want).optional != .uint or s.table().desc(input) != .optional or s.table().desc(input).optional != .int)) return "bad require_uint_list";
            if (!optional and (want != .uint or input != .int)) return "bad require_uint_list";
        },
        .require_fs_entry_list => {
            if (!s.list(inst.a) or !s.table().isRecord(s.item(inst.a)) or inst.b >= p.strings.len or (inst.d != ir.none and inst.d != ir.constraint_caller_span)) return "bad require_fs_entry_list";
        },
        .require_uint_record => {
            const dst = s.typeOf(inst.a) orelse return "bad require_uint_record";
            const src = s.typeOf(inst.b) orelse return "bad require_uint_record";
            if (!s.table().recordUintConvertible(src, dst)) return "bad require_uint_record";
            if (inst.d != ir.none and (inst.d != ir.constraint_caller_span or !(pure or f.kind == .stream) or inst.c == ir.none)) return "bad unsigned argument span";
            if (inst.c == ir.none) {
                const returned = s.table().desc(f.ret);
                const returned_item: ?ir.Type = switch (returned) {
                    .result => |item| item,
                    .typed_result => |result| result.item,
                    else => null,
                };
                if ((f.ret != dst and returned_item != dst) or f.kind == .entry or f.kind == .@"test") return "bad require_uint_record";
            } else if (inst.c >= p.strings.len) return "bad require_uint_record";
        },
        .const_str => {
            if (!(s.is(inst.a, .str) or s.is(inst.a, .bytes) or s.is(inst.a, .path) or s.is(inst.a, .rel_path) or s.is(inst.a, .regex)) or inst.b >= p.strings.len) return "bad const_str";
            if (s.is(inst.a, .str) and !std.unicode.utf8ValidateSlice(p.strings[inst.b])) return "bad UTF-8 string";
            if (s.is(inst.a, .rel_path) and (std.mem.indexOfScalar(u8, p.strings[inst.b], 0) != null or
                @import("types.zig").relativePathProblem(p.strings[inst.b]) != null)) return "invalid RelPath literal";
            if (s.is(inst.a, .regex) and try patterns.validate(p.strings[inst.b]) != .valid) return "bad regex pattern";
        },
        .regex_matches => if (!s.is(inst.a, .bool) or !s.is(inst.b, .regex) or !s.is(inst.c, .str) or inst.span == ir.none) return "bad regex match",
        .regex_captures => if (!s.list(inst.a) or s.item(inst.a) != .str or !s.is(inst.b, .regex) or !s.is(inst.c, .str) or inst.span == ir.none) return "bad regex captures",
        .str_count_chars => if (!s.is(inst.a, .int) or !s.is(inst.b, .str)) return "bad string count",
        .str_byte_len, .str_count_lines => if (!s.is(inst.a, .int) or !(s.is(inst.b, .str) or s.is(inst.b, .bytes))) return "bad string count",
        .str_lines => if (!s.list(inst.a) or s.item(inst.a) != s.typeOf(inst.b) or !(s.is(inst.b, .str) or s.is(inst.b, .bytes))) return "bad string lines",
        .text_lines => if (!s.list(inst.a) or s.item(inst.a) != .str or !s.is(inst.b, .str)) return "bad text lines",
        .json_lines => if (!s.list(inst.a) or s.item(inst.a) != .any or !s.is(inst.b, .str) or inst.span == ir.none) return "bad JSON lines",
        .json_decode => {
            const result = s.table().desc(s.typeOf(inst.a) orelse return "bad JSON decode result");
            if (result != .result or result.result != .any or !s.is(inst.b, .str) or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad JSON decode";
        },
        .json_edit => {
            const result = s.table().desc(s.typeOf(inst.a) orelse return "bad JSON edit result");
            const input = s.typeOf(inst.b) orelse return "bad JSON edit input";
            if (result != .result or result.result != .any or !s.list(inst.c) or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad JSON edit";
            if (inst.d != ir.none) {
                const replacement = s.typeOf(inst.d) orelse return "bad JSON replacement";
                if (!s.table().isJsonCompatible(input) or !s.table().isJsonCompatible(replacement)) return "bad JSON edit value";
            }
        },
        .json_get => {
            if (s.typeOf(inst.b) == null or !s.list(inst.c)) return "bad JSON lookup";
            const output = s.typeOf(inst.a) orelse return "bad JSON lookup result";
            const result = s.table().desc(output);
            if (inst.d == ir.none) {
                if (result != .result or result.result != .any) return "bad JSON lookup result";
            } else if (output != .any or !s.flows(inst.d, .any)) return "bad JSON lookup fallback";
        },
        .bytes_chunks => if (!s.list(inst.a) or s.item(inst.a) != .bytes or !s.is(inst.b, .bytes) or !s.is(inst.c, .int) or inst.span == ir.none)
            return "bad bytes chunks",
        .str_trim => if (s.typeOf(inst.a) != s.typeOf(inst.b) or !(s.is(inst.b, .str) or s.is(inst.b, .bytes))) return "bad string trim",
        .str_pad => {
            const text = s.is(inst.a, .str) and s.is(inst.b, .str);
            const path = s.is(inst.a, .path) and (s.is(inst.b, .path) or s.is(inst.b, .rel_path));
            if ((!text and !path) or inst.c >= p.ints.len or p.ints[inst.c] <= 0 or p.ints[inst.c] > std.math.maxInt(u30) or inst.d > 2)
                return "bad string padding";
        },
        .str_upper => if (!s.is(inst.a, .str) or !s.is(inst.b, .str)) return "bad string uppercase",
        .str_lower => if (!s.is(inst.a, .str) or !s.is(inst.b, .str)) return "bad string lowercase",
        .str_starts_with, .str_ends_with => if (!s.is(inst.a, .bool) or s.typeOf(inst.b) != s.typeOf(inst.c) or !(s.is(inst.b, .str) or s.is(inst.b, .bytes))) return if (inst.op == .str_starts_with) "bad string prefix" else "bad string suffix",
        .bytes_get => if (!s.is(inst.a, .int) or !s.is(inst.b, .bytes) or !s.is(inst.c, .int) or inst.span >= p.spans.len) return "bad byte iteration",
        .str_scalar_at => if (!s.is(inst.a, .str) or !s.is(inst.b, .str) or !s.is(inst.c, .int) or inst.span >= p.spans.len) return "bad string iteration",
        .str_byte_at => {
            const result = s.typeOf(inst.a) orelse return "bad string byte";
            if (!s.table().isOptional(result) or s.table().present(result) != .int or !(s.is(inst.b, .str) or s.is(inst.b, .bytes)) or !(s.is(inst.c, .int) or s.is(inst.c, .uint))) return "bad string byte";
        },
        .str_byte_slice, .bytes_slice => if (!s.is(inst.a, if (inst.op == .str_byte_slice) .str else .bytes) or !s.is(inst.b, if (inst.op == .str_byte_slice) .str else .bytes) or !s.flows(inst.c, .int) or
            (inst.d != ir.none and !s.flows(inst.d, .int)) or inst.span == ir.none) return "bad byte slice",
        .bytes_base64 => if (!s.is(inst.a, .str) or !s.is(inst.b, .bytes)) return "bad bytes base64",
        .const_unit => if (!s.is(inst.a, .any) and !s.is(inst.a, .unit)) return "bad unit value",
        .const_closed_callable => {
            const result = s.typeOf(inst.a) orelse return "bad callable destination";
            const desc = s.table().desc(result);
            if (desc != .callable or inst.b == 0 or inst.b >= p.functions.len) return "bad callable target";
            const callee = p.functions[inst.b];
            const signature = desc.callable;
            if (callee.worker_slots != null or (signature.pure and callee.kind != .pure) or (!signature.pure and callee.kind != .proc)) return "bad callable kind";
            if (s.table().supportsPureErasure(signature) and callee.call_entrypoints == null) return "missing Pure entry points";
            const unit_completion = callee.kind == .proc and callee.ret == .unit and switch (s.table().desc(signature.ret)) { .result => |payload| payload == .unit, else => false };
            if (callee.params != signature.params.len or callee.callable_names.len != signature.params.len or (!unit_completion and !s.table().callableReturnFits(callee.ret, signature.ret))) return "bad callable signature";
            if (signature.effects) |effects| if (callee.callable_effects == null or @import("types.zig").uncoveredEffects(callee.callable_effects.?, effects) != 0) return "bad callable effects";
            for (signature.params, callee.callable_names, 0..) |param, name, index| {
                if (!std.mem.eql(u8, param.name, name) or p.slot_types[callee.slots.start + index] != param.ty) return "bad callable parameter";
            }
        },
        .closed_call => {
            const args = operands(p, inst.b) orelse return "bad callable operands";
            if (args.len == 0 or inst.span >= p.spans.len) return "bad callable call";
            const receiver = s.typeOf(args[0]) orelse return "bad callable receiver";
            const desc = s.table().desc(receiver);
            if (desc != .callable or (pure and !desc.callable.pure)) return "bad callable receiver";
            const signature = desc.callable;
            if (inst.d != ir.none and (inst.d != ir.call_observe_result or !s.table().observesFailure(signature.ret))) return "bad callable result observation";
            if (args.len - 1 != signature.params.len) return "bad callable arity";
            for (args[1..], signature.params) |arg, param| if (!s.argument(arg, param.ty)) return "bad callable argument";
            if (signature.ret == .unit) {
                if (inst.a != ir.none) return "bad callable result";
            } else if (!s.is(inst.a, signature.ret)) return "bad callable result";
        },
        .const_pure_handle => {
            if (!s.is(inst.a, .pure_handle) or inst.b == 0 or inst.b >= p.functions.len or (p.functions[inst.b].kind != .pure or p.functions[inst.b].call_entrypoints == null)) return "bad Pure handle";
        },
        .const_proc_handle => {
            if (!s.is(inst.a, .proc_handle) or inst.b == 0 or inst.b >= p.functions.len) return "bad Proc handle";
            const target = p.functions[inst.b];
            if (target.kind != .proc or target.worker_slots != null) return "bad Proc target";
            const payload = switch (s.table().desc(target.ret)) {
                .result => |item| item,
                .typed_result => |result| result.item,
                else => target.ret,
            };
            if (!s.table().assignable(payload, .any)) return "bad Proc result type";
            for (p.slot_types[target.slots.start..][0..target.params]) |ty| if (!s.table().supportsProcHandleArgument(ty)) return "bad Proc parameter type";
        },
        .pure_call, .proc_call => {
            const erased_proc = inst.op == .proc_call;
            const destination = s.typeOf(inst.a) orelse return "bad erased call destination";
            if (inst.span == ir.none or (erased_proc and pure)) return "bad erased call";
            if (erased_proc) {
                const result = s.table().desc(destination);
                if (result != .result or result.result != .any) return "bad Proc call result";
            } else if (destination != .any) return "bad Pure call result";
            const args = operands(p, inst.b) orelse return "bad erased call operands";
            if (args.len == 0 or !s.is(args[0], if (erased_proc) .proc_handle else .pure_handle)) return "bad erased call receiver";
            for (args[1..]) |arg| {
                const ty = s.typeOf(arg) orelse return "bad erased call argument";
                if (ty == .unit or !s.table().assignable(ty, .any)) return "bad erased call argument type";
            }
        },
        .const_function_ref => {
            const result = s.typeOf(inst.a) orelse return "bad function reference";
            // Only a function without an instance is erased as it is named.
            if (s.table().desc(result) != .function_ref and (result != .any or inst.b != 0)) return "bad function reference";
            if (inst.b != 0 and (inst.b >= p.functions.len or p.functions[inst.b].call_entrypoints == null)) return "bad function reference";
        },
        .set_empty => {
            const output = s.typeOf(inst.a) orelse return "bad set_empty output";
            if (s.table().desc(output) != .set) return "bad set_empty";
        },
        .forget => switch (s.table().desc(s.typeOf(inst.a) orelse return "bad forgotten slot")) {
            .list, .map, .set => {},
            else => return "bad forgotten slot",
        },
        .set_union, .set_intersect, .set_difference => {
            const output = s.typeOf(inst.a) orelse return "bad set operator output";
            if (s.table().desc(output) != .set or !s.is(inst.b, output) or !s.is(inst.c, output)) return "bad set operator domains";
        },
        .set_add, .set_remove => {
            const output = s.typeOf(inst.a) orelse return "bad set update output";
            const desc = s.table().desc(output);
            if (desc != .set or !s.is(inst.b, output) or !s.is(inst.c, desc.set)) return "bad set update";
            if (inst.op == .set_remove and inst.d != ir.none) return "bad set update";
            if (rebindsGlobal(p, f, s, inst, inst.b)) |reason| return reason;
        },
        .set_to_list => {
            const input = s.typeOf(inst.b) orelse return "bad set conversion input";
            const desc = s.table().desc(input);
            const output = s.typeOf(inst.a) orelse return "bad set conversion output";
            const output_desc = s.table().desc(output);
            if (desc != .set or output_desc != .list or output_desc.list != desc.set) return "bad set conversion";
        },
        .set_from_list => {
            const output = s.typeOf(inst.a) orelse return "bad set_from_list output";
            const descriptor = s.table().desc(output);
            if (descriptor != .set or !s.list(inst.b) or s.item(inst.b) != descriptor.set) return "bad set_from_list";
        },
        .bytes_from_ints => {
            const result = s.table().desc(s.typeOf(inst.a) orelse return "bad bytes.from_ints result");
            if (result != .result or result.result != .bytes or !s.list(inst.b) or s.item(inst.b) != .int or
                p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad bytes.from_ints";
        },
        .bytes_unpack_be => {
            const result = s.table().desc(s.typeOf(inst.a) orelse return "bad bytes.unpack_be result");
            if (result != .result or result.result != .int or !s.is(inst.b, .bytes) or (!s.is(inst.c, .int) and !s.is(inst.c, .uint)) or
                (inst.d != ir.none and !s.is(inst.d, .int) and !s.is(inst.d, .uint)) or
                p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad bytes.unpack_be";
        },
        .bytes_utf8 => {
            const desc = s.table().desc(s.typeOf(inst.a) orelse return "bad UTF-8 output");
            if (!s.is(inst.b, .bytes) or inst.span == ir.none) return "bad UTF-8 conversion";
            if (inst.d == 1 or inst.d == 2) {
                if (!s.is(inst.a, .str) or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad UTF-8 propagation";
            } else if (inst.d != ir.none or desc != .result or desc.result != .str) return "bad UTF-8 result";
        },
        .bytes_from_text => if (!s.is(inst.a, .bytes) or !s.is(inst.b, .str)) return "bad bytes conversion",
        .str_parse_int, .str_parse_uint => {
            const result = s.table().desc(s.typeOf(inst.a) orelse return "bad integer parse output");
            if (!s.is(inst.b, .str)) return "bad integer parse input";
            if (inst.d != ir.none and (inst.span != ir.none or inst.d >= p.spans.len)) return "bad integer parse source";
            if (inst.c != ir.none and !((inst.op == .str_parse_int and inst.c == ir.parse_decimal) or (inst.op == .str_parse_uint and inst.c == ir.parse_positive))) return "bad integer parse mode";
            if (inst.span == ir.none) {
                if (result != .result or result.result != .int) return "bad integer parse result";
            } else {
                const valid_output = s.is(inst.a, .int) or (inst.op == .str_parse_uint and s.is(inst.a, .uint));
                if (!valid_output or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad integer parse propagation";
            }
        },
        .any_require => blk: {
            const dst = s.typeOf(inst.a) orelse return "bad Any requirement";
            const desc = s.table().desc(dst);
            const source = s.typeOf(inst.b) orelse return "bad Any requirement";
            const mode = std.enums.fromInt(ir.SchemaCheck, inst.c) orelse return "bad Any requirement";
            if (mode == .lexical) return "bad Any requirement";
            if (mode == .type_pattern and (desc != .result or inst.d != ir.none)) return "bad Any requirement";
            if (inst.d == ir.schema_call_argument) {
                if (mode != .require or source != .any or s.table().moduleCallType(dst, .parameter) != .data) return "bad Any requirement";
            } else if (inst.d != ir.none and inst.d != ir.schema_unwrapped) return "bad Any requirement";
            const failure = s.table().desc(source) == .failure or s.table().desc(source) == .error_family;
            if ((!s.is(inst.b, .any) and !s.is(inst.b, .erased_record) and !failure) or dst == .unit or s.table().isOpaqueReference(dst) or opaque_references[@intFromEnum(dst)] or (desc == .result and desc.result == .unit) or inst.span == ir.none or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad Any requirement";
            break :blk;
        },
        .text_convert => {
            if (!s.is(inst.a, .str) or !s.is(inst.b, .bytes) or inst.span == ir.none or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad text conversion";
            if (inst.d == ir.none and s.table().desc(f.ret) == .typed_result) return "text conversion cannot propagate into a typed result";
            if (inst.d == ir.none and pure and s.table().desc(f.ret) != .result) return "a pure function propagates without a Result";
        },
        .path_convert => {
            if (!s.is(inst.a, .path) or (!s.is(inst.b, .str) and !s.is(inst.b, .bytes)) or inst.span == ir.none or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad path conversion";
            if (inst.d == ir.none and s.table().desc(f.ret) == .typed_result) return "path conversion cannot propagate into a typed result";
            if (inst.d == ir.none and pure and s.table().desc(f.ret) != .result) return "a pure function propagates without a Result";
        },
        .path_interpolate => {
            const relative = s.is(inst.a, .rel_path);
            if (!relative and !s.is(inst.a, .path)) return "bad path interpolation destination";
            if (relative and inst.span >= p.spans.len) return "bad relative path interpolation span";
            const args = operands(p, inst.b) orelse return "path interpolation operands out of bounds";
            for (args) |arg| if (!s.is(arg, .str) and !s.is(arg, .rel_path) and (relative or !s.is(arg, .path))) return "bad path interpolation operand";
        },
        .path_bytes => if (!s.is(inst.a, .bytes) or !(s.is(inst.b, .path) or s.is(inst.b, .rel_path))) return "bad path bytes",
        .path_starts_with => if (!s.is(inst.a, .bool) or !(s.is(inst.b, .path) or s.is(inst.b, .rel_path)) or !(s.is(inst.c, .path) or s.is(inst.c, .rel_path))) return "bad path starts_with",
        .path_ends_with => if (!s.is(inst.a, .bool) or !(s.is(inst.b, .path) or s.is(inst.b, .rel_path)) or !(s.is(inst.c, .path) or s.is(inst.c, .rel_path))) return "bad path ends_with",
        .path_strip_prefix => {
            const output = s.typeOf(inst.a) orelse return "bad path prefix result";
            const descriptor = s.table().desc(output);
            if (descriptor != .result or descriptor.result != .rel_path or !(s.is(inst.b, .path) or s.is(inst.b, .rel_path)) or
                !(s.is(inst.c, .path) or s.is(inst.c, .rel_path)) or inst.span == ir.none or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad path prefix";
        },
        .path_dirname => if (!s.is(inst.a, .path) or !(s.is(inst.b, .path) or s.is(inst.b, .rel_path))) return "bad path dirname",
        .path_parent, .path_normalize => {
            const source = s.typeOf(inst.b) orelse return "bad path operation";
            if ((source != .path and source != .rel_path) or !s.is(inst.a, source)) return "bad path operation";
        },
        .path_name, .path_basename => if (!s.is(inst.a, .str) or !(s.is(inst.b, .path) or s.is(inst.b, .rel_path))) return "bad path name",
        .path_resolve => {
            const output = s.typeOf(inst.a) orelse return "bad path resolve";
            const descriptor = s.table().desc(output);
            if (pure or descriptor != .result or descriptor.result != .path or !s.is(inst.b, .path) or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad path resolve";
        },
        .path_read_text, .path_read_bytes, .path_read_prefix, .path_read_lines, .path_exists, .path_is_dir => {
            const output = s.typeOf(inst.a) orelse return "bad path read";
            const descriptor = s.table().desc(output);
            const item = if (descriptor == .result) descriptor.result else output;
            const valid = switch (inst.op) {
                .path_read_text => item == .str,
                .path_read_bytes, .path_read_prefix => item == .bytes,
                .path_read_lines => s.table().desc(item) == .list and s.table().desc(item).list == .str,
                else => item == .bool,
            };
            if (pure or !s.is(inst.b, .path) or !valid) return "bad path read";
            if (inst.op == .path_exists and inst.c != ir.none and inst.c != 0 and !s.is(inst.c, .bool)) return "bad path read";
            if (inst.op == .path_read_prefix and !s.is(inst.c, .int)) return "bad path read";
        },
        .path_stream => {
            const result = s.typeOf(inst.a) orelse return "bad file stream";
            const descriptor = s.table().desc(result);
            if (pure or descriptor != .result or !s.is(inst.b, .path) or inst.c > 1 or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad file stream";
            const stream = s.table().desc(descriptor.result);
            if (stream != .stream or stream.stream != (if (inst.c == 0) ir.Type.str else ir.Type.bytes)) return "bad file stream";
        },
        .path_touch_from => {
            const result = s.typeOf(inst.a) orelse return "bad path touch";
            const descriptor = s.table().desc(result);
            if (pure or descriptor != .result or descriptor.result != .unit or !s.is(inst.b, .path) or !(s.is(inst.c, .path) or s.is(inst.c, .str) or s.is(inst.c, .bytes)) or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad path touch";
        },
        .path_write, .path_write_atomic => if (pure or !s.unitResult(inst.a) or (inst.op == .path_write_atomic and inst.d != ir.none) or !s.is(inst.b, .path) or !(s.is(inst.c, .str) or s.is(inst.c, .bytes)) or (inst.d != ir.none and !s.is(inst.d, .int))) return "bad path write",
        .path_mkdir => if (pure or !s.unitResult(inst.a) or !s.is(inst.b, .path) or (inst.c != ir.none and !s.is(inst.c, .bool))) return "bad path mkdir",
        .const_bool => if (!s.is(inst.a, .bool) or inst.b > 1) return "bad const_bool",
        .stream_copy => {
            const ty = s.typeOf(inst.a) orelse return "bad stream copy destination";
            const source = s.typeOf(inst.b) orelse return "bad stream copy source";
            if (ty == .any and s.table().desc(source) == .stream) return null;
            if (s.table().desc(ty) == .optional and s.table().desc(s.table().present(ty)) == .stream and s.is(inst.b, s.table().present(ty))) return null;
            if (s.table().desc(ty) != .stream or !s.is(inst.b, ty)) return "bad stream copy source";
        },
        .copy => {
            const t = s.typeOf(inst.a) orelse return "bad copy destination";
            if (s.flows(inst.b, t)) return null;
            const source = s.typeOf(inst.b) orelse return "copy between different types";
            if (!s.table().widenFits(source, t)) return "copy between different types";
        },
        .record_view => {
            const source = s.typeOf(inst.b) orelse return "bad record view source";
            const target = s.typeOf(inst.a) orelse return "bad record view target";
            if (!s.table().recordWidthFits(source, s.table().present(target))) return "incompatible record view";
        },
        .load_global => {
            if (inst.b >= p.global_types.len or s.typeOf(inst.a) == null or !s.table().assignable(p.global_types[inst.b], s.typeOf(inst.a).?)) return "bad load_global";
            if (!captured(p, f, inst.b)) return "a function accesses a global it does not capture";
        },
        .store_global => {
            if (pure) return "a pure function writes a global";
            if (inst.a >= p.global_types.len or !s.flows(inst.b, p.global_types[inst.a])) return "bad store_global";
            if (!captured(p, f, inst.a)) return "a function accesses a global it does not capture";
        },
        .check_global_write => {
            if (pure or inst.span == ir.none or inst.a >= p.global_types.len or !captured(p, f, inst.a)) return "bad global assignment guard";
        },
        .add, .sub, .mul, .div, .rem => {
            const t = s.typeOf(inst.a) orelse return "bad arithmetic destination";
            const duration_arithmetic = (t == .duration and ((inst.op == .add or inst.op == .sub) and s.is(inst.b, .duration) and s.is(inst.c, .duration) or inst.op == .mul and ((s.is(inst.b, .duration) and s.is(inst.c, .int)) or (s.is(inst.b, .int) and s.is(inst.c, .duration))) or inst.op == .div and s.is(inst.b, .duration) and s.is(inst.c, .int))) or (t == .int and inst.op == .div and s.is(inst.b, .duration) and s.is(inst.c, .duration));
            const integer_arithmetic = t == .int and s.integer(inst.b) and s.integer(inst.c);
            if (!duration_arithmetic and !integer_arithmetic and (t != .float or inst.op == .rem or !s.is(inst.b, .float) or !s.is(inst.c, .float))) return "arithmetic on incompatible slots";
        },
        .neg => if (!(s.is(inst.a, .int) and s.integer(inst.b)) and !(s.is(inst.a, .float) and s.is(inst.b, .float))) return "bad numeric unary operand",
        .inc => if (!s.is(inst.a, .int) or !s.is(inst.b, .int)) return "bad Int unary operand",
        .range_bounds => if (!s.is(inst.b, .int) or !s.is(inst.c, .int)) return "range bounds must be Int",
        .concat => if (!s.is(inst.a, .str) or !s.is(inst.b, .str) or !s.is(inst.c, .str)) return "concat on non-Str slots",
        .not => if (!s.is(inst.a, .bool) or !s.is(inst.b, .bool)) return "not on a non-Bool slot",
        .eq, .ne => {
            if (!s.is(inst.a, .bool) or !s.comparable(inst.b, inst.c)) return "bad equality operands";
        },
        .lt, .le, .gt, .ge => {
            const t = s.typeOf(inst.b) orelse return "bad ordering operand";
            const compatible = if (s.integer(inst.b)) s.integer(inst.c) else (t == .duration or t == .float or t == .str) and s.is(inst.c, t);
            if (!s.is(inst.a, .bool) or !compatible) return "bad ordering operands";
        },
        .display => if (!s.is(inst.a, .str) or !s.scalar(inst.b)) return "bad display",
        .jump => if (inst.a >= f.code.len) return "jump target out of bounds",
        .branch => {
            if (!s.is(inst.a, .bool)) return "branch on a non-Bool slot";
            if (inst.b >= f.code.len or inst.c >= f.code.len) return "branch target out of bounds";
        },
        .call => {
            if (inst.b == 0 or inst.b >= p.functions.len) return "call target is not a callable function";
            const callee = p.functions[inst.b];
            if (callee.kind == .stream) return "a direct call to a stream";
            if (callee.worker_slots != null) return "a direct call to a worker";
            if (callee.kind == .@"test") return "a call to a test";
            const destination = s.typeOf(inst.a);
            const completion = if (destination) |ty| s.table().desc(ty) else null;
            const unit_result = callee.kind == .proc and callee.ret == .unit and completion != null and completion.? == .result and completion.?.result == .unit;
            if (inst.d != ir.none and (inst.d != ir.call_observe_result or !(unit_result or s.table().observesFailure(callee.ret)))) return "invalid call result observation";
            if (pure and callee.kind == .proc) return "a pure function calls a proc";
            const args = operands(p, inst.c) orelse return "call operands out of bounds";
            if (args.len != callee.params) return "call arity does not match the callee";
            for (args, 0..) |arg, i| {
                if (arg == ir.none) {
                    if (!callee.hasRuntimeDefault(i)) return "missing required call argument";
                    continue;
                }
                const want = p.slot_types[callee.slots.start + i];
                if (!s.argument(arg, want)) return "call argument type does not match the parameter";
            }
            if (callee.ret == .unit) {
                if (inst.a != ir.none and !unit_result) return "a Unit call writes a slot";
            } else if (destination == null or !s.table().assignable(callee.ret, destination.?)) return "call result slot does not match the return type";
        },
        .module_load => {
            const result = s.table().desc(s.typeOf(inst.a) orelse return "bad module load result");
            if (pure or !s.is(inst.b, .path) or result != .result or s.table().desc(result.result) != .loaded_module or inst.span >= p.spans.len) return "bad module load";
        },
        .module_check => {
            const receiver = s.table().desc(s.typeOf(inst.b) orelse return "bad module check receiver");
            const result = s.table().desc(s.typeOf(inst.a) orelse return "bad module check result");
            if ((receiver != .loaded_module and receiver != .module_handle) or result != .result or inst.span >= p.spans.len) return "bad module check";
            const handle = s.table().desc(result.result);
            if (handle != .module_handle or handle.module_handle != inst.c) return "bad module check contract";
        },
        .module_value => {
            if (inst.span == ir.none) return "module value lacks a span";
            const receiver = s.typeOf(inst.b) orelse return "module value lacks a receiver";
            const desc = s.table().desc(receiver);
            if (desc != .module_handle) return "bad module value receiver";
            const values = p.module_contracts[desc.module_handle].values;
            if (inst.c >= values.len) return "bad module value index";
            const value = values[inst.c];
            const dest = s.typeOf(inst.a) orelse return "module value lacks a destination";
            if (dest != value.ty) {
                const result = s.table().desc(dest);
                if (result != .result or result.result != value.ty) return "module value destination does not match the contract";
            }
        },
        .module_get => {
            const receiver = s.table().desc(s.typeOf(inst.b) orelse return "bad module get receiver");
            const dest = s.table().desc(s.typeOf(inst.a) orelse return "bad module get destination");
            const raw = receiver == .loaded_module and s.is(inst.a, .any);
            const checked = receiver == .module_handle and dest == .result and dest.result == .any;
            if (checked and p.module_contracts[receiver.module_handle].comparisonFamily(s.table()) != null) return "comparison-only module get";
            if ((!raw and !checked) or inst.c >= p.strings.len or inst.span >= p.spans.len) return "bad module get";
        },
        .module_callable => {
            const receiver = s.table().desc(s.typeOf(inst.b) orelse return "bad module projection receiver");
            const dest = s.table().desc(s.typeOf(inst.a) orelse return "bad module projection destination");
            if (receiver != .module_handle or dest != .module_callable or dest.module_callable.contract != receiver.module_handle) return "bad module projection target";
            const method = p.module_contracts[dest.module_callable.contract].methods[dest.module_callable.index];
            if (s.table().moduleCallType(method.ret, .result) == null) return "comparison-only module projection";
            if (inst.span == ir.none or inst.span >= p.spans.len) return "bad module projection span";
        },
        .module_call => {
            if (inst.span == ir.none or inst.span >= p.spans.len) return "bad module call span";
            const ty = s.typeOf(inst.b) orelse return "bad module receiver";
            const desc = s.table().desc(ty);
            const args = operands(p, inst.c) orelse return "bad module call operands";
            if (args.len < 3 or args[0] >= p.module_contracts.len) return "bad module call contract";
            switch (desc) {
                .module_handle => |contract| if (args[0] != contract) return "bad module call contract",
                .module_callable => |method| if (args[0] != method.contract or args[1] != method.index) return "bad module callable target",
                else => return "bad module call receiver",
            }
            const contract = p.module_contracts[args[0]];
            if (args[1] >= contract.methods.len) return "bad module call method";
            const method = contract.methods[args[1]];
            if (s.table().moduleCallType(method.ret, .result) == null) return "comparison-only module call";
            if (method.optional and desc == .module_handle) return "a call reads an optional module export directly";
            if (pure and method.kind == .proc) return "a pure function calls a module proc";
            if (method.kind == .proc and f.worker_slots != null) return "worker calls a module proc";
            if (method.kind == .proc) if (f.callable_effects) |allowed| {
                const required = method.effects orelse return "module proc has unknown effects";
                const Effect = @import("ast.zig").Effect;
                for (std.meta.tags(Effect)) |effect| {
                    const bit = @as(u8, 1) << @intFromEnum(effect);
                    if (required & bit == 0 or allowed & bit != 0) continue;
                    switch (effect) {
                        .fs, .net, .process, .env => if (allowed & (@as(u8, 1) << @intFromEnum(Effect.io)) != 0) continue,
                        else => {},
                    }
                    return "module proc exceeds caller effects";
                }
            };
            if (args[2] != method.params.len or args.len != 3 + method.params.len or method.params.len > 8) return "bad module call arity";
            for (args[3..], method.params, method.parameter_defaults) |arg, want, has_default| {
                if (s.table().moduleCallType(want, .parameter) == null) return "bad module call parameter";
                if (arg == ir.none) {
                    if (!has_default) return "missing module call argument";
                } else if (!s.flows(arg, want)) return "bad module call argument";
            }
            if (s.typeOf(inst.a) == null or !s.table().assignable(method.ret, s.typeOf(inst.a).?)) return "bad module call result";
            if (inst.d != ir.none and (inst.d != ir.call_observe_result or !s.table().observesFailure(s.typeOf(inst.a).?))) return "bad module call observation";
        },
        .ret => {
            if (f.kind == .entry) return "return from the entry function";
            if (inst.b != 0 and inst.b != ir.body_end) return "bad return";
            if (inst.d != ir.none and (inst.d != 1 or f.worker_return == null or f.worker_recovery != null)) return "bad worker return";
            if (f.kind == .stream) {
                if (inst.a != ir.none) return "a stream returns a value";
                return null;
            }
            const result_type = if (inst.d == 1) f.worker_return.? else f.ret;
            if (result_type == .unit) {
                if (inst.a != ir.none) return "a Unit function returns a value";
            } else if (s.table().desc(result_type) == .stream) {
                if (!s.is(inst.a, result_type)) return "return value does not match the return type";
            } else if (!s.flows(inst.a, result_type)) return "return value does not match the return type";
        },
        .stream_open => {
            if (pure or inst.b == 0 or inst.b >= p.functions.len or inst.span == ir.none) return "bad stream producer";
            const producer = p.functions[inst.b];
            const cursor_type = s.typeOf(inst.a) orelse return "bad stream cursor";
            if (producer.kind != .stream or !s.table().isStreamItem(producer.ret) or s.table().desc(cursor_type) != .stream or s.table().desc(cursor_type).stream != producer.ret) return "bad stream producer";
            const args = if (inst.d == ir.none) &.{} else operands(p, inst.d) orelse return "stream operands out of bounds";
            if (args.len != producer.params) return "stream arity does not match the producer";
            for (args, 0..) |arg, i| {
                if (arg == ir.none) {
                    if (!producer.hasRuntimeDefault(i)) return "missing required stream argument";
                    continue;
                }
                if (!s.argument(arg, p.slot_types[producer.slots.start + i])) return "stream argument type does not match the parameter";
            }
        },
        .stream_default => {
            if (!f.hasRuntimeDefault(inst.a)) return "bad runtime default parameter";
            if (inst.b >= f.code.len or inst.c >= f.code.len) return "branch target out of bounds";
        },
        .call_defaults_ready => if (!f.hasCallDefaults())
            return "call default boundary outside a runtime-defaulted callee",
        .path_lines_open => {
            const target = s.typeOf(inst.a) orelse return "bad file line stream cursor";
            const descriptor = s.table().desc(target);
            if (f.kind != .stream or descriptor != .stream or descriptor.stream != .str or !s.is(inst.b, .path) or
                inst.span == ir.none or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad file line stream";
        },
        .stream_limit => {
            const cursor_type = s.typeOf(inst.a) orelse return "bad limited stream cursor";
            if (pure or s.table().desc(cursor_type) != .stream or !(s.is(inst.b, .int) or s.is(inst.b, .uint))) return "bad stream limit";
        },
        .stream_end => {
            const ended = s.typeOf(inst.a) orelse return "bad ended stream";
            const item = switch (s.table().desc(ended)) {
                .result => |item| item,
                .typed_result => |result| result.item,
                else => ended,
            };
            if (pure or s.table().desc(item) != .stream) return "bad ended stream";
        },
        .list_to_queue => {
            const dst = s.typeOf(inst.a) orelse return "bad queue destination";
            const source = s.typeOf(inst.b) orelse return "bad queue source";
            if (!s.table().isList(source) or s.table().desc(dst) != .stream or inst.span == ir.none) return "bad queue conversion";
            const item = s.table().item(source);
            if (item != s.table().desc(dst).stream or !s.table().isQueueItem(item)) return "bad queue item";
        },
        .stream_push => {
            const cursor = s.typeOf(inst.a) orelse return "bad queue cursor";
            if (s.table().desc(cursor) != .stream or !s.flows(inst.b, s.table().desc(cursor).stream) or inst.span == ir.none) return "bad queue push";
        },
        .stream_next => {
            if (inst.d != ir.none and (inst.d != ir.stream_delegate_pull or f.kind != .stream)) return "bad delegated stream pull";
            if (inst.c != 0 and inst.c - 1 >= p.spans.len) return "bad stream pull span";
            const cursor_type = s.typeOf(inst.b) orelse return "bad stream cursor";
            const result_type = s.typeOf(inst.a) orelse return "bad stream result";
            if (inst.span == ir.none or s.table().desc(cursor_type) != .stream or s.table().desc(result_type) != .optional or s.table().desc(result_type).optional != s.table().desc(cursor_type).stream) return "bad stream result";
        },
        .stream_own => {
            const cursor_type = s.typeOf(inst.a) orelse return "bad stream cursor";
            if (s.table().desc(cursor_type) != .stream or !s.is(inst.b, cursor_type) or std.enums.fromInt(ir.StreamReader, inst.c) == null) return "bad stream cursor";
        },
        .stream_scripted, .feed_wants => {
            const cursor = s.typeOf(inst.b) orelse return "bad fed stream";
            if (s.table().desc(cursor) != .stream or !s.is(inst.a, .bool)) return "bad fed stream";
        },
        .feed_push => {
            const cursor = s.typeOf(inst.a) orelse return "bad fed stream";
            if (s.table().desc(cursor) != .stream or (inst.b != ir.none and !s.is(inst.b, .bytes))) return "bad fed chunk";
        },
        .feed_end => {
            const cursor = s.typeOf(inst.b) orelse return "bad fed stream";
            if (s.table().desc(cursor) != .stream or s.typeOf(inst.a) == null or inst.span == ir.none) return "bad fed result";
        },
        .digest_begin => {
            const cursor = s.typeOf(inst.a) orelse return "bad digest stream";
            if (pure or s.table().desc(cursor) != .stream or s.table().desc(cursor).stream != .bytes or !s.is(inst.b, .str) or
                (inst.c != ir.none and !s.is(inst.c, .int)) or inst.span == ir.none) return "bad digest stream";
        },
        .digest_update => {
            const cursor = s.typeOf(inst.a) orelse return "bad digest stream";
            if (s.table().desc(cursor) != .stream or !s.is(inst.b, .bytes)) return "bad digest chunk";
        },
        .digest_end => {
            const cursor = s.typeOf(inst.b) orelse return "bad digest stream";
            if (s.table().desc(cursor) != .stream or !s.is(inst.a, .digest) or inst.span == ir.none) return "bad digest result";
        },
        .stream_yield => if (f.kind != .stream or !s.flows(inst.a, f.ret)) return "bad stream yield",
        .stream_propagate => {
            const desc = s.table().desc(s.typeOf(inst.a) orelse return "bad stream error operand");
            if (f.kind != .stream or desc != .typed_result or s.table().desc(desc.typed_result.failure) != .error_family or
                inst.span == ir.none or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad stream error propagation";
            const item = desc.typed_result.item;
            if (item == .unit) {
                if (inst.b != ir.none) return "Unit stream propagation writes a slot";
            } else if (!s.is(inst.b, item)) return "bad stream result payload";
        },
        .io_write_stdout, .io_write_stdout_bytes, .io_flush_stdout => {
            const result = s.typeOf(inst.a) orelse return "bad stdout result";
            const desc = s.table().desc(result);
            if (pure or desc != .result or desc.result != .unit) return "bad stdout operation";
            if (inst.op == .io_flush_stdout) {
                if (inst.b != ir.none) return "bad stdout flush argument";
            } else if (!s.is(inst.b, if (inst.op == .io_write_stdout) .str else .bytes)) return "bad stdout write argument";
        },
        .io_write_stderr => {
            if (pure) return "a pure function writes to stderr";
            if (!s.is(inst.a, .str)) return "io_write_stderr input is not Str";
        },
        .print => {
            if (pure) return "a pure function prints";
            if (inst.a > 1) return "print stream is neither stdout nor stderr";
            if (inst.c > 1) return "bad print flush flag";
            const args = operands(p, inst.b) orelse return "print operands out of bounds";
            for (args) |arg| if (!s.is(arg, .str)) return "print argument is not Str";
        },
        .run, .run_capture => {
            if (pure) return "a pure function runs a command";
            if (inst.op == .run_capture and s.table().desc(f.ret) == .typed_result and !s.table().isProcessResult(f.ret)) return "a command cannot propagate into a typed return";
            const flags: ir.RunFlags = @bitCast(if (inst.op == .run) inst.b else inst.c);
            if (flags.unused != 0 or flags.redirect_order != 0 or flags.stdin == .append or flags.stdout == .bytes or flags.stderr == .bytes or
                (flags.propagates and (inst.op == .run or inst.d != @intFromEnum(ir.RunForm.status))) or
                (flags.tried and inst.op == .run_capture and inst.d != @intFromEnum(ir.RunForm.status))) return "bad run flags";
            if (flags.duplication == .invalid or (flags.duplication == .stdin_from_stdin and flags.stdin != .none) or
                (flags.duplication == .stdout_from_stderr and flags.stdout != .none)) return "bad run descriptor duplication";
            if (inst.op == .run_capture) {
                const form = std.enums.fromInt(ir.RunForm, inst.d) orelse return "bad run_capture form";
                const result = s.table().desc(s.typeOf(inst.a) orelse return "bad run_capture result");
                const want: bool = switch (form) {
                    .status => s.is(inst.a, .process_status),
                    .text => s.is(inst.a, .str),
                    .bytes => s.is(inst.a, .bytes),
                    .capture_text, .capture_bytes => result == .record and result.record.len == 3,
                };
                if (!want or inst.span == ir.none) return "bad run_capture result";
            }
            const args = operands(p, if (inst.op == .run) inst.a else inst.b) orelse return "run operands out of bounds";
            return verifyRunOperands(s, args, flags);
        },
        .run_pipeline_capture => {
            if (pure or inst.span == ir.none) return "bad captured pipeline";
            if (s.table().desc(f.ret) == .typed_result and !s.table().isProcessResult(f.ret)) return "a command cannot propagate into a typed return";
            if (inst.d == ir.none and inst.a != ir.none) return "bad statement pipeline result";
            const result = if (inst.d == ir.none) ir.Type.unit else s.typeOf(inst.a) orelse return "bad captured pipeline result";
            const pipeline_form: ?ir.RunForm = if (inst.d == ir.none) null else std.enums.fromInt(ir.RunForm, inst.d) orelse return "bad captured pipeline form";
            if (pipeline_form) |form| switch (form) {
                .status => if (result != .process_status) return "bad pipeline status result",
                .text => if (result != .str) return "bad captured pipeline result",
                .bytes => if (result != .bytes) return "bad captured pipeline result",
                .capture_text, .capture_bytes => {
                    const record = s.table().desc(result);
                    if (record != .record or record.record.len != 3) return "bad captured pipeline result";
                    const item: ir.Type = if (form == .capture_text) .str else .bytes;
                    for (record.record) |field| {
                        const expected: ir.Type = if (std.mem.eql(u8, field.name, "status")) .process_status else if (std.mem.eql(u8, field.name, "stdout") or std.mem.eql(u8, field.name, "stderr")) item else return "bad captured pipeline field";
                        if (field.ty != expected) return "bad captured pipeline field";
                    }
                },
            };
            const stages = operands(p, inst.c) orelse return "pipeline stages out of bounds";
            if (stages.len < 4 or stages.len % 2 != 0) return "bad pipeline stages";
            var args = operands(p, inst.b) orelse return "pipeline operands out of bounds";
            var i: usize = 0;
            while (i < stages.len) : (i += 2) {
                const flags: ir.RunFlags = @bitCast(stages[i]);
                if (inst.d == ir.none and (flags.stdin != .none or flags.stderr != .none or
                    (flags.stdout != .none and i + 2 != stages.len))) return "bad statement pipeline";
                if ((flags.propagates or flags.tried) and (i != 0 or pipeline_form != .status)) return "bad pipeline flags";
                if (flags.unused != 0 or flags.duplication != .none or flags.redirect_order != 0 or flags.stdin == .append or flags.stdout == .bytes or flags.stderr == .bytes or
                    (i != 0 and (flags.stdin != .none or flags.cpumax))) return "bad pipeline flags";
                const len = stages[i + 1];
                if (len > args.len) return "bad pipeline operands";
                if (verifyRunOperands(s, args[0..len], flags)) |why| return why;
                args = args[len..];
            }
            if (args.len != 0) return "bad pipeline operands";
        },
        .status_test => {
            const query = std.enums.fromInt(ir.StatusTest, inst.c) orelse return "bad status test";
            if (!s.is(inst.a, .bool) or !s.is(inst.b, .process_status)) return "bad status test";
            if ((query == .exited_with) != (inst.d != ir.none)) return "bad status test code";
            if (inst.d != ir.none and !s.is(inst.d, .int)) return "bad status test code";
        },
        .status_kind => if (!s.is(inst.a, .str) or !s.is(inst.b, .process_status)) return "bad status kind",
        .status_segments => if (!s.list(inst.a) or s.item(inst.a) != .erased_record or !s.is(inst.b, .process_status) or inst.span == ir.none) return "bad status segments",
        .run_stream => {
            if (pure) return "a pure function runs a command";
            if (s.table().desc(f.ret) == .typed_result and !s.table().isProcessResult(f.ret)) return "a command cannot propagate into a typed return";
            const target = s.typeOf(inst.a) orelse return "bad run_stream result";
            const desc = s.table().desc(target);
            const descriptor = if (desc == .result) s.table().desc(desc.result) else if (s.table().isProcessResult(target)) s.table().desc(desc.typed_result.item) else desc;
            if (inst.c > 1) return "bad run_stream form";
            const item: ir.Type = if (inst.c == 1) .bytes else .str;
            if (descriptor != .stream or descriptor.stream != item or inst.span == ir.none) return "bad run_stream result";
            const flags: ir.RunFlags = @bitCast(inst.d);
            if (flags.unused != 0 or flags.propagates or flags.tried or flags.duplication != .none or flags.redirect_order != 0) return "bad run_stream flags";
            if (flags.stdin == .append or flags.stdout == .bytes or flags.stderr == .bytes) return "bad run_stream redirection";
            const args = operands(p, inst.b) orelse return "run operands out of bounds";
            if (args.len <= flags.trailing()) return "run has no argv";
            return verifyRunOperands(s, args, flags);
        },
        .assert, .assert_capture => {
            if (inst.op == .assert and s.table().desc(f.ret) == .typed_result and !s.table().observesAssertionFailure(f.ret)) return "an assertion cannot propagate into a typed return";
            if (inst.op == .assert_capture) {
                const result = s.typeOf(inst.a) orelse return "bad assertion result";
                const result_desc = s.table().desc(result);
                if (inst.c >= p.types.len) return "bad assertion family";
                const family: ir.Type = @enumFromInt(inst.c);
                const desc = s.table().desc(family);
                if (desc != .error_family or !@import("types.zig").isAssertionErrorFamily(desc.error_family)) return "bad assertion family";
                if (result_desc != .result and (result_desc != .typed_result or result_desc.typed_result.failure != family)) return "bad assertion result";
            }
            if (inst.b >= p.assertions.len) return "bad assert";
            const a = p.assertions[inst.b];
            switch (a.detail) {
                .condition => {},
                .operands => |pair| if (!s.valid(pair.left) or !s.valid(pair.right)) return "bad assertion operands",
                .reached => |slot| if (!s.is(slot, .str)) return "bad assertion detail",
            }
            if (a.message != ir.none and !s.is(a.message, .str)) return "assertion message is not Str";
        },
        .assert_compare_detail => {
            const op = std.enums.fromInt(BinaryOp, inst.d) orelse return "bad assertion comparison operator";
            if (!(op.isEquality() or op.isOrdering() or op.isMembership())) return "bad assertion comparison operator";
            if (!s.is(inst.a, .str) or !s.valid(inst.b) or !s.valid(inst.c)) return "bad assertion comparison slots";
        },
        .assert_skip_detail => if (!s.is(inst.a, .str) or !s.is(inst.b, .str)) return "bad skipped assertion detail",
        .assert_join_detail => if (!s.is(inst.a, .str) or !s.is(inst.b, .str) or !s.is(inst.c, .str)) return "bad joined assertion detail",
        .exit => {
            if (pure) return "a pure function exits";
            if (!s.is(inst.a, .int)) return "exit status is not Int";
        },
        .halt => {
            if (f.kind != .entry) return "halt outside the entry function";
            if (inst.a != ir.none and (!(s.is(inst.a, .int) or s.is(inst.a, .uint)) or inst.span == ir.none)) return "bad halt status";
        },
        .list_join => {
            const item: ir.Type = if (inst.c == ir.none) .bytes else .str;
            if (!s.is(inst.a, item) or !s.list(inst.b) or s.item(inst.b) != item or
                (inst.c != ir.none and !s.is(inst.c, .str))) return "bad list_join";
        },
        .list_len => if (!s.is(inst.a, .int) or (!s.list(inst.b) and s.table().desc(s.typeOf(inst.b) orelse return "bad list_len") != .set)) return "bad list_len",
        .map_len => {
            const ty = s.typeOf(inst.b) orelse return "bad map_len";
            if (!s.is(inst.a, .int) or s.table().desc(ty) != .map) return "bad map_len";
        },
        .record_keys => {
            const ty = s.typeOf(inst.b) orelse return "bad record_keys";
            if ((!s.table().isRecord(ty) and ty != .erased_record and s.table().desc(ty) != .module_handle) or !s.list(inst.a) or s.item(inst.a) != .str) return "bad record_keys";
        },
        .map_entries => {
            const descriptor = s.table().desc(s.typeOf(inst.b) orelse return "bad map_entries");
            if (descriptor != .map or s.table().desc(s.typeOf(inst.a) orelse return "bad map_entries") != .list) return "bad map_entries";
            const row = s.table().desc(s.item(inst.a));
            if (row != .record or row.record.len != 2) return "bad map entry record";
            if (!std.mem.eql(u8, row.record[0].name, "key") or row.record[0].ty != descriptor.map.key or
                !std.mem.eql(u8, row.record[1].name, "value") or row.record[1].ty != descriptor.map.value) return "bad map entry fields";
        },
        .map_keys => {
            const ty = s.typeOf(inst.b) orelse return "bad map_keys";
            const descriptor = s.table().desc(ty);
            if (descriptor != .map or !s.list(inst.a) or s.item(inst.a) != descriptor.map.key) return "bad map_keys";
        },
        .map_values => {
            const ty = s.typeOf(inst.b) orelse return "bad map_values";
            const descriptor = s.table().desc(ty);
            if (descriptor != .map or !s.list(inst.a) or s.item(inst.a) != descriptor.map.value) return "bad map_values";
        },
        .list_nonempty => {
            const input = s.typeOf(inst.b) orelse return "bad list_nonempty";
            const output = s.typeOf(inst.a) orelse return "bad list_nonempty";
            if (s.table().desc(input) != .list or s.table().desc(output) != .nonempty or s.table().item(input) != s.table().item(output) or inst.span == ir.none) return "bad list_nonempty";
        },
        .const_null => {
            const t = s.typeOf(inst.a) orelse return "bad const_null";
            if (t != .null and !s.table().isOptional(t)) return "const_null into a slot that cannot hold null";
        },
        .contains => {
            const haystack = s.typeOf(inst.c) orelse return "bad contains";
            if (!s.is(inst.a, .bool)) return "bad contains";
            if (haystack == .env_path_list) {
                if (!s.flows(inst.b, .path)) return "contains of a non-Path in env.PATH";
            } else if (haystack == .bytes) {
                if (!s.is(inst.b, .bytes)) return "contains of a non-Bytes in Bytes";
            } else if (haystack == .path or haystack == .rel_path) {
                const needle = s.typeOf(inst.b) orelse return "contains without a needle";
                if (needle != .str and needle != .path and needle != .rel_path) return "contains of a non-Str or non-Path in Path";
            } else if (haystack == .str) {
                if (!s.is(inst.b, .str)) return "contains of a non-Str in a Str";
            } else if (haystack == .erased_record or s.table().isRecord(haystack)) {
                if (!s.is(inst.b, .str)) return "contains of a non-Str key in a Record";
            } else if (s.table().desc(haystack) == .set) {
                const needle = s.typeOf(inst.b) orelse return "contains without a set item";
                if (!s.table().setMembershipFits(needle, s.table().desc(haystack).set)) return "contains of a wrong set item type";
            } else if (s.table().desc(haystack) == .map) {
                if (!s.flows(inst.b, s.table().desc(haystack).map.key)) return "contains of a wrong map key type";
            } else if (!s.list(inst.c) or !(s.is(inst.b, .any) or s.flows(inst.b, s.item(inst.c)) or (s.item(inst.c) == .uint and s.is(inst.b, .int)) or (s.item(inst.c) == .rel_path and s.is(inst.b, .path)))) return "bad contains";
        },
        .is_null => {
            _ = s.typeOf(inst.b) orelse return "bad is_null";
            if (!s.is(inst.a, .bool)) return "bad is_null";
        },
        .unwrap => {
            const from = s.typeOf(inst.b) orelse return "bad unwrap";
            const to = s.typeOf(inst.a) orelse return "bad unwrap";
            const view = s.table();
            const narrows = if (view.isOptional(from)) view.within(to, view.present(from)) else view.isUnion(from) and to != from and view.within(to, from);
            if (!narrows) return "bad unwrap";
            if (inst.c != 0) {
                if (inst.c != ir.unwrap_method_receiver or from == to or view.methodReceiver(from) != to) return "bad method receiver unwrap";
            }
        },
        .test_script, .test_script_io => {
            const extended = inst.op == .test_script_io;
            const result = s.typeOf(inst.a) orelse return "bad test script result";
            const desc = s.table().desc(result);
            const record = if (desc == .result) desc.result else result;
            const kind = std.enums.fromInt(ir.TestScriptKind, inst.c) orelse return "bad test script kind";
            if (pure or (!s.table().isRecord(record) and !(kind == .expect and record == .unit)) or (!extended and kind != .run_script and kind != .expect)) return "bad test script";
            if ((desc == .result and inst.c == 1) != (inst.d != ir.none)) return "bad test script failure type";
            if (inst.d != ir.none and !isAssertionFamily(s.table(), inst.d)) return "bad test expectation failure type";
            if (s.table().isRecord(record)) {
                const fields = s.table().desc(record).record;
                const expected = [_]ir.types.Field{
                    .{ .name = "status", .ty = .int }, .{ .name = "stderr", .ty = .str }, .{ .name = "stderr_bytes", .ty = .bytes },
                    .{ .name = "stdout", .ty = .str }, .{ .name = "stdout_bytes", .ty = .bytes }, .{ .name = "success", .ty = .bool },
                };
                if (fields.len != expected.len) return "bad test script result fields";
                for (fields, expected) |field, want| {
                    if (!std.mem.eql(u8, field.name, want.name) or field.ty != want.ty) return "bad test script result fields";
                }
            }
            const args = operands(p, inst.b) orelse return "test script operands out of bounds";
            if (args.len != (if (extended) @as(usize, 10) else 7)) return "bad number of test script operands";
            if (kind == .expect and args[2] == ir.none) return "test expectation lacks status";
            const tool_options = kind == .run_xsh or kind == .run_xsht_trace;
            if (extended and !tool_options and args[9] != ir.none) return "only test.run_xsh and test.run_xsht_trace take tool options";
            const wants = [_]?ir.Type{ null, .str, .int, null, null, null, .str, null, .bytes, null };
            for (args, wants[0..args.len], 0..) |arg, want, i| {
                if (arg == ir.none) {
                    if (i < 2) return "test script lacks its context or source";
                    continue;
                }
                const t = s.typeOf(arg) orelse return "test script operand out of bounds";
                if (want) |w| {
                    if (t != w) return "test script operand of the wrong type";
                } else if (i == 0 or i == 7) {
                    if (!(i == 7 and t == .erased_record) and !s.table().isRecord(t)) return "test script record operand has wrong type";
                } else if (i == 5 and !tool_options) {
                    if (!s.table().isArgvWordList(t)) return "test script argv has invalid item type";
                } else if (!s.list(arg) or s.item(arg) != .str) return "test script list operand is not List[Str]";
            }
        },
        .test_temp => {
            const result = s.typeOf(inst.a) orelse return "bad test temporary operation";
            const desc = s.table().desc(result);
            if (pure or inst.c > 2 or (result != .path and (inst.c == 0 or desc != .result or desc.result != .path))) return "bad test temporary operation";
            const args = operands(p, inst.b) orelse return "test temporary operands out of bounds";
            if (args.len != 3) return "test temporary operation takes three operands";
            const context = s.typeOf(args[0]) orelse return "test temporary context out of bounds";
            const view = s.table();
            if (!view.isRecord(context)) return "test temporary context is not a record";
            // TestContext is structural (not a capability): require the full
            // checked shape, even when only temp_root is used at runtime.
            for ([_][]const u8{ "file", "core_dir", "temp_root", "xsh_bin" }) |name| {
                const field = view.field(context, name) orelse return "test temporary context lacks a path field";
                if (view.desc(context).record[field].ty != .path) return "test temporary context field is not a path";
            }
            const name = view.field(context, "name") orelse return "test temporary context lacks name";
            if (view.desc(context).record[name].ty != .str) return "test temporary context name is not a string";
            if (args[1] != ir.none and !s.is(args[1], .str)) return "test temporary name is not a string";
            if (args[2] != ir.none and (inst.c != 2 or !s.is(args[2], .bytes))) return "test temporary contents are not bytes";
        },
        .test_eq, .test_ne => {
            const dst = s.typeOf(inst.a) orelse return "bad test comparison";
            const result = s.table().desc(dst);
            if (result != .typed_result or result.typed_result.item != .unit or !s.valid(inst.b) or !s.valid(inst.c) or (inst.d != ir.none and !s.is(inst.d, .str)) or inst.span >= p.spans.len) return "bad test comparison";
            const desc = s.table().desc(result.typed_result.failure);
            if (desc != .error_family or desc.error_family.module != null or !std.mem.eql(u8, desc.error_family.name, "AssertionError") or desc.error_family.variants.len != 1) return "bad test comparison";
            const variant = desc.error_family.variants[0];
            if (!std.mem.eql(u8, variant.name, "Failed") or variant.fields.len != 1 or variant.fields[0].ty != .str or !std.mem.eql(u8, variant.fields[0].name, "message")) return "bad test comparison";
        },
        .test_ok => {
            const dst = s.typeOf(inst.a) orelse return "bad test condition";
            const result = s.table().desc(dst);
            if (result != .typed_result or result.typed_result.item != .unit or !s.is(inst.b, .bool) or (inst.c != ir.none and !s.is(inst.c, .str)) or inst.d != ir.none or inst.span >= p.spans.len) return "bad test condition";
            const desc = s.table().desc(result.typed_result.failure);
            if (desc != .error_family or desc.error_family.module != null or !std.mem.eql(u8, desc.error_family.name, "AssertionError") or desc.error_family.variants.len != 1) return "bad test condition";
        },
        .test_error_kind => {
            const dst = s.typeOf(inst.a) orelse return "bad test_error_kind";
            const desc = s.table().desc(dst);
            if (desc != .result or desc.result != .unit or !s.valid(inst.b) or !s.is(inst.c, .str) or (inst.d != ir.none and !s.is(inst.d, .str)) or inst.span >= p.spans.len) return "bad test_error_kind";
        },
        .test_stop => {
            if (f.kind == .entry or pure) return "test_stop outside a test or proc";
            if (inst.b > 1 or (inst.a != ir.none and !s.is(inst.a, .str))) return "bad test_stop";
        },
        .test_timeout => {
            if (pure or !s.table().isRecord(s.typeOf(inst.a) orelse return "bad test timeout context") or !s.is(inst.b, .duration)) return "bad test timeout";
        },
        .text_pattern_test, .text_pattern_capture => {
            const input = s.typeOf(inst.b) orelse return "bad text pattern subject";
            const view = s.table();
            if (input != .str and input != .any and !(view.isOptional(input) and view.present(input) == .str)) return "bad text pattern subject";
            if (inst.d != ir.none) return "bad text pattern mode";
            const plan = @import("text_pattern_plan.zig").decode(p.strings, p.extra, inst.c) orelse return "bad text pattern plan";
            if (opcode == .text_pattern_test) {
                if (!s.is(inst.a, .bool)) return "bad text pattern test result";
                for (0..plan.pattern.holes.len) |hole| if (plan.field(hole) != ir.none) return "text pattern test binds a field";
            } else {
                const output = s.typeOf(inst.a) orelse return "bad text pattern capture result";
                if (!view.isOptional(output) or !view.isRecord(view.present(output))) return "bad text pattern capture result";
                const fields = view.desc(view.present(output)).record;
                if (fields.len == 0) return "empty text pattern capture record";
                const seen = try patterns.gpa.alloc(bool, fields.len);
                defer patterns.gpa.free(seen);
                @memset(seen, false);
                var count: usize = 0;
                for (plan.pattern.holes, 0..) |kind, hole| {
                    const index = plan.field(hole);
                    if (index == ir.none) continue;
                    if (index >= fields.len or seen[index]) return "duplicate or unknown text pattern field";
                    const field = fields[index];
                    const ty: ir.Type = switch (kind) {
                        .text => .str,
                        .float => .float,
                        else => .int,
                    };
                    if (field.ty != ty or !std.mem.eql(u8, field.name, plan.name(hole).?)) return "wrong text pattern field name or type";
                    seen[index] = true;
                    count += 1;
                }
                if (count != fields.len) return "incomplete text pattern capture record";
            }
        },
        .is_type => {
            const from = s.typeOf(inst.b) orelse return "bad is_type";
            if (!s.is(inst.a, .bool)) return "bad is_type";
            const member: ir.Type = @enumFromInt(inst.c);
            if (!s.table().valid(member) or (s.table().desc(member) == .nonempty and !s.table().isUnion(from))) return "bad is_type member";
            const module_test = from == .any and s.table().desc(member) == .module_handle;
            const nominal_member = s.table().isUnion(from) and s.table().nominal(member) != null;
            if ((!module_test and (s.table().isOpaqueReference(member) or opaque_references[@intFromEnum(member)])) or
                (nominal_references[@intFromEnum(member)] and !nominal_member)) return "bad is_type member";
            switch (s.table().desc(from)) {
                .@"union" => |members| if (std.mem.indexOfScalar(ir.Type, members, member) == null) return "is_type tests for a type that is not a member",
                .failure => if (s.table().desc(member) != .error_family) return "bad is_type member",
                else => if (from != .any) return "bad is_type",
            }
        },
        .list_get, .list_get_try, .list_index => {
            if (!s.list(inst.b) or !s.is(inst.a, s.item(inst.b)) or !s.signedOperand(inst.c)) return "bad list_get";
            if (inst.op == .list_index and inst.d != ir.none and inst.d != ir.list_index_from_end) return "bad list_index mode";
            if (inst.op == .list_get_try and inst.d != ir.none) {
                if (inst.d != ir.list_get_try_result_body) return "bad list_get_try mode";
                if ((f.kind != .proc and f.kind != .pure) or f.worker_slots != null or s.table().desc(f.ret) != .result)
                    return "ordinary list_get_try mode requires a Result body";
            }
        },
        .list_get_result => {
            const output = s.typeOf(inst.a) orelse return "bad list_get_result";
            if (!s.list(inst.b) or !s.signedOperand(inst.c) or s.table().desc(output) != .result or s.table().desc(output).result != s.item(inst.b) or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad list_get_result";
        },
        .list_place_get => {
            if (!s.list(inst.b) or !s.is(inst.a, s.item(inst.b)) or !s.is(inst.c, .int)) return "bad list_place_get";
        },
        .list_set => {
            const args = operands(p, inst.b) orelse return "bad list_set operands";
            if (args.len != 3 or !s.list(args[0]) or !s.is(inst.a, s.typeOf(args[0]).?) or !s.is(args[1], .int) or !s.flows(args[2], s.item(args[0]))) return "bad list_set";
            if (inst.d != ir.none and (inst.d != ir.list_set_extend or inst.a != args[0] or
                !s.table().isList(s.item(args[0])) or !s.list(args[2]))) return "bad list_set extend";
        },
        .map_set, .map_remove, .map_push => {
            const args = operands(p, inst.b) orelse return "bad map_set operands";
            if (args.len != @as(usize, if (inst.op == .map_remove) 2 else 3) and
                (inst.op != .map_set or args.len < 3 or args.len % 2 == 0)) return "bad map_set operands";
            const ty = s.typeOf(args[0]) orelse return "bad map_set";
            const descriptor = s.table().desc(ty);
            if (descriptor != .map or !s.is(inst.a, ty) or !s.flows(args[1], descriptor.map.key)) return "bad map_set";
            if (inst.op == .map_set) for (args[1..], 0..) |arg, i| {
                if (!s.flows(arg, if (i % 2 == 0) descriptor.map.key else descriptor.map.value)) return "bad map_set";
            };
            if (inst.op == .map_push and (!s.table().isList(descriptor.map.value) or
                !s.flows(args[2], s.table().item(descriptor.map.value)))) return "bad map_push";
            if (inst.op == .map_remove and inst.d != ir.none) return "bad map_set";
            if (rebindsGlobal(p, f, s, inst, args[0])) |reason| return reason;
        },
        .map_merge => {
            const ty = s.typeOf(inst.b) orelse return "bad map_merge";
            const spread = s.table().desc(s.typeOf(inst.c) orelse return "bad map_merge");
            if (s.table().desc(ty) != .map or !s.is(inst.a, ty) or spread != .map) return "bad map_merge";
            // Its entries are copied into a map that may hold more.
            const map = s.table().desc(ty).map;
            if (!s.table().assignable(spread.map.key, map.key) or !s.table().assignable(spread.map.value, map.value)) return "bad map_merge";
        },
        .process_command => {
            const args = operands(p, inst.b) orelse return "bad process plan operands";
            if (!s.is(inst.a, .command) or args.len != ir.process_command_operands or inst.span == ir.none) return "bad process plan";
            const target = s.typeOf(args[0]) orelse return "bad process plan arguments";
            if (target != .rel_path and !s.table().isArgvWord(target)) return "bad process plan arguments";
            if (args[4] != ir.none and !s.is(args[4], .bytes) and !s.is(args[4], .path)) return "bad process plan arguments";
            const optional = [_]struct { usize, ir.Type }{ .{ 2, .path }, .{ 5, .path }, .{ 6, .path }, .{ 7, .bool }, .{ 8, .bool }, .{ 9, .duration }, .{ 10, .bool }, .{ 11, .bool }, .{ 12, .bool }, .{ 13, .int }, .{ 15, .bool }, .{ 16, .bool } };
            for (optional) |entry| if (args[entry[0]] != ir.none and !s.is(args[entry[0]], entry[1])) return "bad process plan arguments";
            if (args[14] != ir.none) {
                const accept = s.table().desc(s.typeOf(args[14]) orelse return "bad process plan accept");
                if (accept != .list or accept.list != .int) return "bad process plan accept";
            }
            const argv = s.typeOf(args[1]) orelse return "bad process argv";
            if (!s.table().isArgvWordList(argv)) return "bad process arguments";
            if (args[3] != ir.none) {
                const env = s.typeOf(args[3]) orelse return "bad process environment";
                const desc = s.table().desc(env);
                if (desc == .map) {
                    if (desc.map.key != .str or desc.map.value != .bytes) return "bad process environment";
                } else {
                    if (desc != .record and env != .erased_record) return "bad process arguments";
                    if (desc == .record) for (desc.record) |field| {
                        if (s.table().isCommandEnvValue(field.ty)) continue;
                        return "bad process environment value";
                    };
                }
            }
        },
        .spawn_operand_check => {
            if (pure or inst.span == ir.none) return "bad spawn operand check";
            const check = std.enums.fromInt(ir.SpawnOperandCheck, inst.b) orelse return "bad spawn operand check";
            switch (check) {
                .accept => {
                    const value = s.table().desc(s.typeOf(inst.a) orelse return "run accept is not List[Int]");
                    if (value != .list or value.list != .int) return "run accept is not List[Int]";
                },
                .cpumax => if (!s.is(inst.a, .int)) return "run cpumax is not Int",
                .word => if (!s.is(inst.a, .str)) return "run word is not Str",
                .argv_item => if (!isRunWord(s, inst.a)) return "run argument is not Str or Path",
                .argv_target, .argv_splice, .command_splice => if (!isArgvSplice(s, inst.a)) return "run splice is not a List of argv items",
            }
        },
        .spawn_env_list => {
            const ty = s.typeOf(inst.b) orelse return "run environment is not a list";
            if (pure or inst.span == ir.none or !s.is(inst.a, .str) or !s.table().isList(ty) or !s.table().isArgvItem(s.table().item(ty))) return "bad spawn environment";
        },
        .spawn => {
            if (pure) return "a pure function spawns a child";
            const result = s.typeOf(inst.a) orelse return "bad spawn result";
            if (!s.table().isProcessResult(result) or s.table().desc(result).typed_result.item != .process_handle or inst.span == ir.none) return "bad spawn";
            const args = operands(p, inst.b) orelse return "spawn operands out of bounds";
            if (inst.c == ir.none) {
                if (args.len != 1 or !s.is(args[0], .command)) return "bad spawn plan";
            } else {
                const flags: ir.RunFlags = @bitCast(inst.c);
                if (flags.unused != 0 or flags.propagates or flags.tried or flags.duplication != .none or flags.stdin == .append or flags.stdout == .bytes or flags.stderr == .bytes) return "bad spawn run flags";
                var seen: std.EnumSet(ir.RunFlags.Stream) = .empty;
                for (0..3) |index| {
                    const stream = flags.redirectStream(@intCast(index));
                    if (stream == .none) continue;
                    if (index != 0 and flags.redirectStream(@intCast(index - 1)) == .none) return "bad spawn redirect order";
                    if (seen.contains(stream) or flags.redirectMode(stream) == .none) return "bad spawn redirect order";
                    seen.insert(stream);
                }
                if (seen.contains(.stdin) != (flags.stdin != .none) or
                    seen.contains(.stdout) != (flags.stdout != .none) or
                    seen.contains(.stderr) != (flags.stderr != .none)) return "bad spawn redirect order";
                return verifyRunOperands(s, args, flags);
            }
        },
        .process_call => {
            if (pure) return "a pure function calls a process operation";
            const args = operands(p, inst.b) orelse return "process operands out of bounds";
            const call = std.enums.fromInt(ir.ProcessCall, inst.c) orelse return "bad process call";
            if (call == .pid or call == .command or call == .argv or call == .detached or call == .group_id) {
                if (args.len != 1 or !s.is(args[0], .process_handle)) return "bad process handle field";
                const valid = switch (call) {
                    .pid => s.is(inst.a, .int),
                    .command => s.is(inst.a, .str),
                    .argv => s.list(inst.a) and s.item(inst.a) == .str,
                    .detached => s.is(inst.a, .bool),
                    .group_id => if (s.typeOf(inst.a)) |ty| s.table().isOptional(ty) and s.table().present(ty) == .int else false,
                    else => unreachable,
                };
                if (!valid) return "bad process handle field result";
                return null;
            }
            const result = s.typeOf(inst.a) orelse return "bad process call result";
            const desc = s.table().desc(result);
            if (inst.span == ir.none) return "bad process call result";
            const item = if (call == .wait and s.table().isProcessResult(result))
                desc.typed_result.item
            else if (call != .wait and desc == .result)
                desc.result
            else
                return "bad process call result";
            const signal_given = inst.d != ir.none and inst.d & ir.process_signal_given != 0;
            const grace_given = inst.d != ir.none and inst.d & ir.process_grace_given != 0;
            const valid = switch (call) {
                .pid, .command, .argv, .detached, .group_id => unreachable,
                .cancel => args.len == 1 + @as(usize, @intFromBool(signal_given)) + @intFromBool(grace_given) and s.is(args[0], .process_handle) and
                    (!signal_given or s.is(args[1], .str)) and (!grace_given or s.is(args[args.len - 1], .duration)) and item == .unit,
                .kill, .kill_group => args.len == 1 + @as(usize, @intFromBool(signal_given)) and s.is(args[0], .int) and (!signal_given or s.is(args[1], .str)) and item == .unit,
                .current_pid => args.len == 0 and item == .int,
                .signal => args.len == 1 and s.is(args[0], .str) and
                    recordShape(s.table(), item, &.{ .{ .name = "name", .ty = .str }, .{ .name = "number", .ty = .int } }),
                .wait_timeout => args.len == 2 and s.list(args[0]) and s.item(args[0]) == .process_handle and s.is(args[1], .duration) and
                    s.table().desc(item) == .optional and
                    recordShape(s.table(), s.table().desc(item).optional, &.{ .{ .name = "index", .ty = .int }, .{ .name = "pid", .ty = .int }, .{ .name = "status", .ty = .process_status } }),
                .wait_any => args.len == 1 and s.list(args[0]) and s.item(args[0]) == .process_handle and
                    recordShape(s.table(), item, &.{ .{ .name = "index", .ty = .int }, .{ .name = "pid", .ty = .int }, .{ .name = "status", .ty = .process_status } }),
                .wait_ready => args.len == 1 and s.list(args[0]) and s.item(args[0]) == .process_handle and s.table().isList(item) and
                    recordShape(s.table(), s.table().item(item), &.{ .{ .name = "index", .ty = .int }, .{ .name = "pid", .ty = .int }, .{ .name = "status", .ty = .process_status } }),
                .wait => args.len == 1 and (if (s.is(args[0], .process_handle))
                    item == .process_status
                else
                    s.list(args[0]) and s.item(args[0]) == .process_handle and s.table().isList(item) and s.table().item(item) == .process_status),
            };
            if (!valid) return "bad process call operands";
        },
        .process_run => {
            const result = s.typeOf(inst.a) orelse return "bad process result";
            if (pure or !s.is(inst.b, .command) or !s.table().isProcessResult(result) or
                s.table().desc(result).typed_result.item != .process_status or inst.span == ir.none or
                (inst.c != ir.none and !s.is(inst.c, .int)) or inst.d != ir.none) return "bad process operation";
        },
        .process_exit_code => {
            const result = s.table().desc(s.typeOf(inst.a) orelse return "bad process result");
            if (!s.is(inst.b, .process_status) or result != .result or result.result != .int or inst.span == ir.none or inst.c > 1) return "bad process operation";
        },
        .list_new => {
            if (!s.list(inst.a)) return "list_new into a non-list slot";
            const items = operands(p, inst.b) orelse return "list_new operands out of bounds";
            if (s.table().desc(s.typeOf(inst.a).?) == .nonempty and items.len == 0) return "an empty NonEmpty list";
            const expected = s.item(inst.a);
            for (items) |item| {
                const actual = s.typeOf(item) orelse return "bad list_new item";
                if (!s.argument(item, expected) and !s.table().recordListItemFits(actual, expected)) return "list_new item of the wrong type";
            }
        },
        .map_new => {
            const ty = s.typeOf(inst.a) orelse return "bad map destination";
            if (s.table().desc(ty) != .map) return "bad map destination";
            const entries = operands(p, inst.b) orelse return "map operands out of bounds";
            if (entries.len % 2 != 0) return "bad map entries";
            const map = s.table().desc(ty).map;
            var i: usize = 0;
            while (i < entries.len) : (i += 2) {
                if (!s.flows(entries[i], map.key) or !s.flows(entries[i + 1], map.value)) return "bad map entry type";
            }
        },
        .map_collect => {
            const result = s.table().desc(s.typeOf(inst.a) orelse return "bad map comprehension");
            if (result != .map or !s.list(inst.b)) return "bad map comprehension";
            const row_type = s.item(inst.b);
            const fields = s.table().desc(row_type);
            if (fields != .record) return "bad map comprehension";
            const key = s.table().field(row_type, "key") orelse return "bad map comprehension";
            const value = s.table().field(row_type, "value") orelse return "bad map comprehension";
            if (fields.record.len != 2 or key != 0 or value != 1 or fields.record[key].ty != result.map.key or fields.record[value].ty != result.map.value) return "bad map comprehension";
        },
        .map_reduce => {
            const ty = s.typeOf(inst.a) orelse return "bad reduce-by map";
            const desc = s.table().desc(ty);
            if (desc != .map or desc.map.key != .str or !s.is(inst.b, .str) or !s.is(inst.c, desc.map.value) or
                inst.d > @intFromEnum(ir.ReduceOp.dynamic_max) or inst.span == ir.none) return "bad reduce-by operands";
            const op: ir.ReduceOp = @enumFromInt(inst.d);
            const value = desc.map.value;
            const supported = switch (op) {
                .sum => s.table().isReduceSumItem(value),
                .min, .max => s.table().isExtremaItem(value),
                .dynamic_sum, .dynamic_min, .dynamic_max => true,
            };
            if (!supported) return "bad reduce-by value";
        },
        .map_get, .map_index => {
            const ty = s.typeOf(inst.b) orelse return "bad map get";
            if (s.table().desc(ty) != .map) return "bad map get";
            const map = s.table().desc(ty).map;
            const output = s.typeOf(inst.a) orelse return "bad map lookup";
            if (!s.flows(inst.c, map.key) or inst.span == ir.none) return "bad map lookup";
            if (inst.op == .map_index) {
                if (output != map.value) return "bad map index destination";
            } else {
                const result = s.table().desc(output);
                if (result != .result or result.result != map.value or p.spans.len < 2 or inst.span > p.spans.len - 2) return "bad map get";
            }
        },
        .main_cast_arg => {
            const dest = s.typeOf(inst.a) orelse return "bad main_cast_arg";
            const item = s.table().present(dest);
            if (f.kind != .entry or (item != .str and item != .path and item != .rel_path) or inst.c != @intFromEnum(dest) or s.typeOf(inst.b) == null) return "bad main_cast_arg";
            if (inst.d != ir.none and (item != .rel_path or inst.d >= p.spans.len)) return "bad main_cast_arg declaration span";
        },
        .main_list_str => if (f.kind != .entry or !s.list(inst.a) or s.item(inst.a) != .str or !s.list(inst.b)) return "bad main_list_str",
        .slice => {
            const result = s.typeOf(inst.a) orelse return "bad slice";
            if ((inst.c != ir.none and !s.flows(inst.c, .int)) or (inst.d != ir.none and !s.flows(inst.d, .int))) return "bad slice";
            if (s.table().desc(result) == .list) {
                if (!s.list(inst.b) or s.item(inst.b) != s.item(inst.a)) return "bad slice";
            } else if ((result != .str and result != .bytes) or !s.is(inst.b, result)) return "bad slice";
        },
        .list_tail => if (!s.list(inst.a) or !s.is(inst.b, s.typeOf(inst.a).?)) return "bad list_tail",
        .cli_value, .cli_present => {
            const params = p.cli orelse return "cli instruction without an entry";
            if (f.kind != .entry or inst.b >= params.len) return "bad cli parameter index";
            const want = if (inst.op == .cli_present) ir.Type.bool else params[inst.b].ty;
            if (!s.is(inst.a, want)) return "bad cli destination";
        },
        .cli_call => {
            const operation = std.enums.fromInt(cli_schema.Operation, inst.c) orelse return "bad cli operation";
            const args = operands(p, inst.b) orelse return "bad cli operands";
            if (args.len != cli_schema.Operation.max_parameters) return "bad cli operands";
            if (!s.list(args[0]) or s.item(args[0]) != .str) return "bad cli argv";
            if (!cliSchemaSlot(s, args[1])) return "bad cli descriptor";
            switch (operation) {
                .parse, .applet => if ((args[2] != ir.none and !s.is(args[2], .str)) or args[3] != ir.none) return "bad cli command",
                .parse_full => if ((args[2] != ir.none and !cliSchemaSlot(s, args[2])) or (args[3] != ir.none and !s.is(args[3], .str))) return "bad cli full operands",
                .commands => if ((args[2] != ir.none and !s.is(args[2], .str)) or (args[3] != ir.none and (args[2] == ir.none or !cliSchemaSlot(s, args[3])))) return "bad cli command operands",
            }
            const result = s.typeOf(inst.a) orelse return "bad cli result";
            const descriptor = s.table().desc(result);
            if (descriptor != .result) return "bad cli result";
            var values = descriptor.result;
            if (operation == .parse_full) {
                if (!s.table().isRecord(values)) return "bad cli full result";
                const fields = s.table().desc(values).record;
                if (fields.len != 3 or !std.mem.eql(u8, fields[0].name, "sources") or fields[0].ty != .erased_record or !std.mem.eql(u8, fields[1].name, "values") or
                    !std.mem.eql(u8, fields[2].name, "warnings") or s.table().desc(fields[2].ty) != .list or s.table().desc(fields[2].ty).list != .str) return "bad cli full result";
                values = fields[1].ty;
            }
            if (values != .erased_record) {
                if (!s.table().isRecord(values)) return "bad cli values";
                for (s.table().desc(values).record) |field| if (!cliFieldType(s.table(), field.ty)) return "bad cli value field";
            }
        },
        .cli_selected => if (f.kind != .entry or inst.b >= p.cli_entries.len or !s.is(inst.a, .bool)) return "bad cli selection",
        .cli_validate => {
            const params = p.cli orelse return "cli instruction without an entry";
            if (f.kind != .entry or inst.b >= params.len or params[inst.b].minimum == null or !s.is(inst.a, params[inst.b].ty)) return "bad cli validation";
        },
        .record_new => {
            const t = s.typeOf(inst.a) orelse return "bad record_new";
            if (!s.table().isRecord(t)) return "record_new into a non-record slot";
            const fields = s.table().desc(t).record;
            const values = operands(p, inst.b) orelse return "record_new operands out of bounds";
            if (values.len < fields.len or values.len - fields.len != inst.c) return "record_new does not give every field";
            for (values[0..fields.len], fields) |v, field| if (!(if (s.table().desc(field.ty) == .stream) s.is(v, field.ty) else s.flows(v, field.ty))) return "record_new field of the wrong type";
            for (values[fields.len..]) |slot| {
                const source = s.typeOf(slot) orelse return "bad record_new spread";
                if (!s.table().isRecord(source)) return "bad record_new spread";
                for (s.table().desc(source).record) |field| if (s.table().field(t, field.name) == null) return "bad record_new spread field";
            }
        },
        .record_get => {
            const input = s.typeOf(inst.b) orelse return "bad record_get";
            const result = s.typeOf(inst.a) orelse return "bad record_get";
            if (s.table().containsTypedError(input)) return "record_get would erase a typed error or Result";
            if ((input != .erased_record and !s.table().isRecord(input)) or !s.is(inst.c, .str) or s.table().desc(result) != .result or s.table().desc(result).result != .any) return "bad record_get";
        },
        .record_read => if (!s.is(inst.a, .any) or !s.is(inst.b, .erased_record) or !s.is(inst.c, .str)) return "bad record_read",
        .field_get, .field_get_result => {
            const t = s.typeOf(inst.b) orelse return "bad field_get";
            if (!s.table().isRecord(t)) return "field_get on a non-record slot";
            const fields = s.table().desc(t).record;
            if (inst.c >= fields.len) return "bad field_get";
            if (inst.op == .field_get_result) {
                const ty = s.typeOf(inst.a) orelse return "bad field_get_result";
                const result = s.table().desc(ty);
                if (result != .result or result.result != fields[inst.c].ty) return "bad field_get_result";
            } else if (!s.is(inst.a, fields[inst.c].ty)) return "bad field_get";
        },
        .field_set => {
            const args = operands(p, inst.b) orelse return "bad field_set operands";
            if (args.len != 2) return "bad field_set";
            const t = s.typeOf(args[0]) orelse return "bad field_set";
            if (!s.table().isRecord(t) or !s.is(inst.a, t)) return "bad field_set";
            const fields = s.table().desc(t).record;
            if (inst.c >= fields.len or !s.flows(args[1], fields[inst.c].ty)) return "bad field_set";
        },
        .list_concat => {
            if (!s.list(inst.a) or !s.list(inst.b) or !s.list(inst.c) or
                !s.table().assignable(s.item(inst.b), s.item(inst.a)) or !s.table().assignable(s.item(inst.c), s.item(inst.a))) return "bad list_concat";
            if (s.table().desc(s.typeOf(inst.a).?) == .nonempty and s.table().desc(s.typeOf(inst.b).?) != .nonempty and s.table().desc(s.typeOf(inst.c).?) != .nonempty) return "bad list_concat";
            if (rebindsGlobal(p, f, s, inst, inst.b)) |reason| return reason;
        },
        .list_extend => {
            if (!s.list(inst.a) or !s.list(inst.b)) return "bad list_extend";
            const actual = s.item(inst.b);
            const expected = s.item(inst.a);
            if (!s.table().assignable(actual, expected) and !s.table().recordListItemFits(actual, expected)) return "bad list_extend";
        },
        .extrema_choose => {
            const item = s.typeOf(inst.a) orelse return "bad extrema destination";
            if (!s.table().isExtremaItem(item) or !s.is(inst.b, item) or !s.is(inst.c, item) or inst.d > 1) return "bad extrema choice";
        },
        .empty_stream => {
            const result = s.table().desc(s.typeOf(inst.a) orelse return "bad empty stream destination");
            if (result != .result) return "bad empty stream result";
        },
        .list_min, .list_max => {
            const output = s.table().desc(s.typeOf(inst.a) orelse return "bad extrema result");
            if (!s.list(inst.b) or !s.table().isExtremaItem(s.item(inst.b)) or output != .result or output.result != s.item(inst.b) or inst.span == ir.none) return "bad list extrema";
        },
        .list_sum => {
            const input = s.typeOf(inst.b) orelse return "bad list_sum input";
            if (!s.is(inst.a, .int) or s.table().sumItem(input) != .int or inst.span == ir.none) return "bad list_sum";
        },
        .list_sort => if (!s.list(inst.a) or !s.table().isSortKey(s.item(inst.a)) or !s.is(inst.b, .bool)) return "bad list_sort",
        .list_sort_by => if (!s.list(inst.a) or !s.list(inst.b) or !s.table().isSortKey(s.item(inst.b)) or !s.is(inst.c, .bool)) return "bad list_sort_by",
        .worker_count => if (!s.is(inst.a, .int) or inst.span == ir.none) return "bad worker count",
        .par_map => {
            if ((inst.c != ir.none and !s.is(inst.c, .int)) or inst.span == ir.none or inst.d >= p.functions.len) return "bad par-map";
            const source = s.table().desc(s.typeOf(inst.b) orelse return "bad par-map");
            const result = s.table().desc(s.typeOf(inst.a) orelse return "bad par-map");
            const worker = p.functions[inst.d];
            const inputs = worker.worker_slots orelse return "bad par-map worker";
            if (worker.worker_return != (if (f.kind == .stream) ir.Type.unit else f.worker_return orelse f.ret)) return "bad par-map enclosing return";
            if (worker.worker_fatal != (if (worker.worker_recovery == null) f.propagatesFatally(s.table()) else ir.WorkerFatal.none)) return "bad par-map failure policy";
            const slots = p.extra[inputs.start..inputs.end()];
            const item = p.slot_types[worker.slots.start + slots[0]];
            if (source == .stream) {
                if (result != .optional or source.stream != item or result.optional != worker.ret) return "bad work list item";
                if (worker.ret == .null or worker.ret == .any or s.table().desc(worker.ret) == .optional) return "bad work list item";
            } else {
                if (!s.list(inst.a) or !s.list(inst.b)) return "bad par-map";
                if (item != s.item(inst.b) or worker.ret != s.item(inst.a)) return "bad par-map item";
            }
            if (worker.worker_settles and s.table().desc(worker.ret) != .result) return "settled par-map item is not a Result";
            for (slots[1..]) |slot| {
                if (!s.is(slot, p.slot_types[worker.slots.start + slot])) return "bad par-map capture";
            }
        },
        .reduce_key => if (!s.is(inst.a, .str) or s.typeOf(inst.b) == null or s.is(inst.b, .unit) or inst.span == ir.none) return "bad reduce-by key",
        .reduce_options => {
            const options = operands(p, inst.b) orelse return "bad reduce-by options";
            if (!s.is(inst.a, .int) or options.len != 4 or inst.span == ir.none) return "bad reduce-by options";
            for (options, [_]ir.Type{ .bool, .bool, .bool, .int }) |slot, expected| {
                if (slot != ir.none and !s.is(slot, expected)) return "bad reduce-by option";
            }
        },
        .list_take => if (!s.list(inst.a) or !s.is(inst.b, s.typeOf(inst.a).?) or !(s.is(inst.c, .int) or s.is(inst.c, .uint))) return "bad list take",
        .pipeline_list => {
            const source = s.typeOf(inst.b) orelse return "bad pipeline list input";
            const item = s.table().sumItem(source) orelse return "bad pipeline list input";
            if (!s.list(inst.a) or s.item(inst.a) != item or inst.span == ir.none) return "bad pipeline list output";
        },
        .batch_limits => {
            const limits = operands(p, inst.b) orelse return "bad batch limits";
            if (!s.is(inst.a, .int) or limits.len != 3 or inst.c > 1 or inst.span == ir.none) return "bad batch limits";
            for (limits, [_]ir.Type{ .int, .int, .bool }) |slot, expected| {
                if (slot != ir.none and !s.is(slot, expected)) return "bad batch limit";
            }
            if (inst.c == 0 and ((limits[0] == ir.none) == (limits[1] == ir.none) or limits[2] != ir.none)) return "bad single-limit batch";
        },
        .batch_push => {
            const values = operands(p, inst.b) orelse return "bad batch item operands";
            if (values.len != 5 or inst.span == ir.none or !s.list(inst.a)) return "bad batch item operands";
            const row = s.table().desc(s.item(inst.a));
            if (row != .list or !s.is(values[0], row.list) or !s.is(values[1], .int) or !s.is(values[4], .int)) return "bad batch item";
            for (values[2..4]) |limit| if (limit != ir.none and !s.is(limit, .int)) return "bad batch limit";
        },
        .list_repeat, .list_shuffle => {
            if (!s.list(inst.a) or !s.is(inst.b, s.typeOf(inst.a).?) or !s.is(inst.c, .int))
                return "bad list shape operands";
            if (inst.op == .list_repeat and inst.span == ir.none) return "missing repeat span";
        },
        .stream_range => {
            const dest = s.table().desc(s.typeOf(inst.a) orelse return "bad stream range destination");
            if (dest != .stream or dest.stream != .int or !s.is(inst.b, .int) or !s.is(inst.c, .int) or inst.span >= p.spans.len)
                return "bad stream range operands";
        },
        .list_range => {
            if (!s.list(inst.a) or s.item(inst.a) != .int or !s.is(inst.b, .int) or !s.is(inst.c, .int) or inst.span == ir.none)
                return "bad list range operands";
        },
        .group_append => {
            if (!s.list(inst.a)) return "bad group list";
            const view = s.table();
            const row = view.desc(s.item(inst.a));
            if (row != .record or row.record.len != 2 or !std.mem.eql(u8, row.record[0].name, "items") or
                !std.mem.eql(u8, row.record[1].name, "key")) return "bad group row";
            const items = view.desc(row.record[0].ty);
            if (items != .list or !s.is(inst.b, row.record[1].ty) or !s.is(inst.c, items.list)) return "bad group operands";
        },
        .table_print => {
            if (!s.list(inst.a) or !s.table().isRecord(s.item(inst.a))) return "bad table_print rows";
            if (inst.b != ir.none and (!s.list(inst.b) or s.item(inst.b) != .str)) return "bad table_print columns";
        },
        .list_extend_global => {
            if (pure) return "a pure function writes a global";
            if (inst.a >= p.global_types.len or !s.list(inst.b)) return "bad list_extend_global";
            const target = p.global_types[inst.a];
            if (!s.table().isList(target) or s.item(inst.b) != s.table().item(target)) return "bad list_extend_global";
            if (!captured(p, f, inst.a)) return "a function accesses a global it does not capture";
        },
        .env_int => {
            if (pure) return "a pure function reads the environment";
            const result = s.typeOf(inst.a) orelse return "bad env_int";
            const desc = s.table().desc(result);
            if ((result != .int and (desc != .result or desc.result != .int)) or !s.is(inst.b, .str) or !s.is(inst.c, .int)) return "bad env_int";
        },
        .retry_sleep => {
            if (pure or !s.is(inst.a, .duration) or inst.span >= p.spans.len) return "bad retry sleep";
        },
        .round_goes_on => if (!s.is(inst.a, .bool)) return "bad comprehension round",
        .require_status => {
            if (!s.is(inst.a, .process_status) or inst.span >= p.spans.len or (inst.b == ir.none and inst.span + 1 >= p.spans.len)) return "bad status";
            if (inst.b != ir.none and inst.b >= p.strings.len) return "bad status message";
        },
        .retry_pause => {
            if (pure or !s.is(inst.a, .bool) or !s.is(inst.b, .duration) or inst.span >= p.spans.len) return "bad retry pause";
        },
        .retry_attempt => {
            const result = s.typeOf(inst.a) orelse return "bad retry attempt";
            const result_desc = s.table().desc(result);
            if (result_desc != .result and result_desc != .typed_result) return "bad retry attempt result";
            if (inst.span >= p.spans.len or inst.c > 3 or inst.d > 1) return "bad retry attempt";
            const ops = operands(p, inst.b) orelse return "bad retry attempt operands";
            if (ops.len != 6) return "bad retry attempt operands";
            if (!s.is(ops[0], .int)) return "bad retry attempt number";
            if (inst.d == 1) {
                if (!s.is(ops[1], .duration) or !s.is(ops[2], .duration) or !s.is(ops[3], .duration)) return "bad retry backoff operands";
            } else {
                if (!s.is(ops[1], .int) or ops[2] != ir.none or ops[3] != ir.none) return "bad retry listed operands";
            }
            if (ops[4] != ir.none and !s.is(ops[4], .duration)) return "bad retry next delay";
            if (ops[5] != ir.none and !s.is(ops[5], .bool)) return "bad retry selection";
        },
        .time_now => {
            if (pure) return "a pure function reads the clock";
            if (!s.is(inst.a, .int)) return "bad time_now";
        },
        .time_millis => {
            if (!s.is(inst.a, .duration) or !s.is(inst.b, .int)) return "bad time_millis";
        },
        .main_arity => {
            if (f.kind != .entry) return "main_arity outside the entry function";
            if (inst.c & ir.main_call_arity != 0) {
                if ((inst.c & ~(ir.main_call_arity | ir.main_rest_arity)) < inst.b) return "bad main_arity mode";
            } else if (inst.c >= 2 and inst.c - 2 < inst.b) return "bad main_arity mode";
            if (!s.list(inst.a) or (inst.c & ir.main_call_arity == 0 and s.item(inst.a) != .str and s.item(inst.a) != .bytes)) return "bad main_arity";
        },
    }
    return null;
}

fn isArgvSplice(s: Slots, slot: u32) bool {
    const ty = s.typeOf(slot) orelse return false;
    return s.table().isList(ty) and s.table().isArgvItem(s.table().item(ty));
}

fn isRunWord(s: Slots, slot: u32) bool {
    return s.table().isArgvWord(s.typeOf(slot) orelse return false);
}

fn verifyRunOperands(s: Slots, args: []const u32, flags: ir.RunFlags) ?[]const u8 {
    const trailing = flags.trailing();
    if (args.len <= trailing) return "run has no argv";
    const argv = args[0 .. args.len - trailing];
    for (argv) |arg| if (!isRunWord(s, arg) and !isArgvSplice(s, arg)) return "run argument is not Str or Path";
    var next = argv.len;
    if (flags.timeout) {
        if (!s.is(args[next], .duration)) return "run timeout is not Duration";
        next += 1;
    }
    if (flags.accept) {
        const accept = s.table().desc(s.typeOf(args[next]) orelse return "run accept is not List[Int]");
        if (accept != .list or accept.list != .int) return "run accept is not List[Int]";
        next += 1;
    }
    if (flags.cpumax) {
        if (!s.is(args[next], .int)) return "run cpumax is not Int";
        next += 1;
    }
    if (flags.stdin == .bytes) {
        if (!s.is(args[next], .bytes)) return "run input is not Bytes";
        next += 1;
    }
    const overlay_count = 2 * @as(usize, flags.overlays);
    if (args.len < overlay_count) return "run operands out of bounds";
    const overlay_start = args.len - overlay_count;
    for (args[next..overlay_start]) |word| if (!s.is(word, .str)) return "run redirection is not Str";
    var overlay = overlay_start;
    while (overlay < args.len) : (overlay += 2) {
        if (!s.is(args[overlay], .str)) return "run overlay name is not Str";
        if (!isRunWord(s, args[overlay + 1])) return "run overlay value is not Str or Path";
    }
    return null;
}

fn cliSchemaSlot(s: anytype, slot: u32) bool {
    const ty = s.typeOf(slot) orelse return false;
    return ty == .erased_record or s.table().isRecord(ty);
}

fn cliFieldType(table: ir.types.View, ty: ir.Type) bool {
    const present = table.present(table.methodReceiver(ty));
    const scalar = if (table.desc(present) == .list) table.desc(present).list else present;
    return switch (scalar) {
        .str, .int, .uint, .bool, .path, .duration, .any => true,
        else => false,
    };
}

/// Checks the global that a collection update also stores its result in. The update's destination is
/// left empty, so it has to be the updated collection's own slot.
fn rebindsGlobal(p: *const ir.Program, f: *const ir.Function, s: anytype, inst: ir.Inst, collection: u32) ?[]const u8 {
    if (inst.d == ir.none) return null;
    if (f.kind == .pure) return "a pure function writes a global";
    if (inst.a != collection or inst.d >= p.global_types.len or !s.is(inst.a, p.global_types[inst.d]) or
        s.table().desc(p.global_types[inst.d]) == .nonempty) return "bad global collection update";
    if (!captured(p, f, inst.d)) return "a function accesses a global it does not capture";
    return null;
}

/// Whether `f` may access global `g`. The entry function accesses globals
/// in program order and captures none.
fn captured(p: *const ir.Program, f: *const ir.Function, g: u32) bool {
    if (f.kind == .entry) return true;
    return std.mem.indexOfScalar(u32, p.captures[f.captures.start..][0..f.captures.len], g) != null;
}

/// Slots an instruction reads. `buffer` holds fixed operands; variable
/// operand lists come from the extra pool.
fn reads(p: ir.Program, inst: ir.Inst, buffer: *[ir.process_command_operands]u32) []const u32 {
    return switch (inst.op) {
        .text_pattern_test, .text_pattern_capture => blk: {
            buffer[0] = inst.b;
            break :blk buffer[0..1];
        },
        .glob_literal => &.{},
        .path_resolve => blk: { buffer[0] = inst.b; break :blk buffer[0..1]; },
        .stream_open => if (inst.d == ir.none) &.{} else operands(&p, inst.d).?,
        .register_hook => &.{},
        .scope_enter => blk: {
            if (inst.b == 0 and inst.d == ir.none) break :blk &.{};
            buffer[0] = if (inst.b != 0) inst.a else inst.d;
            break :blk buffer[0..1];
        },
        .check_global_write => &.{},
        .cli_call => blk: {
            var len: usize = 0;
            for (operands(&p, inst.b).?) |slot| if (slot != ir.none) {
                buffer[len] = slot;
                len += 1;
            };
            break :blk buffer[0..len];
        },
        .slice => blk: {
            buffer[0] = inst.b;
            var len: usize = 1;
            if (inst.c != ir.none) { buffer[len] = inst.c; len += 1; }
            if (inst.d != ir.none) { buffer[len] = inst.d; len += 1; }
            break :blk buffer[0..len];
        },
        .map_reduce => blk: { buffer[0] = inst.a; buffer[1] = inst.b; buffer[2] = inst.c; break :blk buffer[0..3]; },
        .stream_end => blk: { buffer[0] = inst.a; break :blk buffer[0..1]; },
        .stream_limit, .stream_push => blk: { buffer[0] = inst.a; buffer[1] = inst.b; break :blk buffer[0..2]; },
        .require_fs_entry_list, .require_status => blk: { buffer[0] = inst.a; break :blk buffer[0..1]; },
        .stream_own => blk: { buffer[0] = inst.b; break :blk buffer[0..1]; },
        .digest_begin => blk: { buffer[0] = inst.a; buffer[1] = inst.b; buffer[2] = inst.c; break :blk buffer[0..if (inst.c == ir.none) 2 else 3]; },
        .digest_update => blk: { buffer[0] = inst.a; buffer[1] = inst.b; break :blk buffer[0..2]; },
        .stream_scripted, .feed_wants, .feed_end => blk: { buffer[0] = inst.b; break :blk buffer[0..1]; },
        .feed_push => blk: { buffer[0] = inst.a; buffer[1] = inst.b; break :blk buffer[0..if (inst.b == ir.none) 1 else 2]; },
        .digest_end => blk: { buffer[0] = inst.b; break :blk buffer[0..1]; },
        .env_path_change => blk: { buffer[0] = inst.b; if (inst.c == ir.none) break :blk buffer[0..1]; buffer[1] = inst.c; break :blk buffer[0..2]; },
        .path_touch_from => blk: { buffer[0] = inst.b; buffer[1] = inst.c; break :blk buffer[0..2]; },
        .list_to_queue, .stream_next, .path_lines_open => blk: { buffer[0] = inst.b; break :blk buffer[0..1]; },
        .within_begin => blk: { buffer[0] = inst.c; break :blk buffer[0..1]; },
        .stream_yield, .stream_propagate, .retry_sleep => blk: { buffer[0] = inst.a; break :blk buffer[0..1]; },
        .require_uint_record, .list_sum, .list_min, .list_max => blk: {
            buffer[0] = inst.b;
            break :blk buffer[0..1];
        },
        .pure_call, .proc_call, .closed_call => operands(&p, inst.b).?,
        .retry_attempt => blk: {
            buffer[0] = inst.a;
            var len: usize = 1;
            for (operands(&p, inst.b).?) |slot| if (slot != ir.none) {
                buffer[len] = slot;
                len += 1;
            };
            break :blk buffer[0..len];
        },
        .match_no_arm, .const_pure_handle, .const_proc_handle, .const_closed_callable, .recovery_begin, .recovery_end, .empty_stream, .set_empty, .const_int, .const_float, .const_unsigned, .const_unit, .const_function_ref, .const_str, .const_bool, .load_global, .jump, .stream_default, .call_defaults_ready, .const_null, .cli_value, .cli_present, .cli_selected, .defer_register, .defer_end, .io_stdin_bytes, .env_path_value, .fs_cwd, .process_script_path, .time_now, .round_goes_on => &.{},
        .env_enter, .env_set => blk: {
            buffer[0] = inst.a;
            buffer[1] = inst.b;
            break :blk buffer[0..2];
        },
        .scope_leave => blk: {
            if (inst.d == ir.none) break :blk &.{};
            buffer[0] = inst.d;
            break :blk buffer[0..1];
        },
        .resource_enter, .cwd_enter => blk: {
            buffer[0] = inst.a;
            break :blk buffer[0..1];
        },
        .tempdir_enter => blk: {
            if (inst.b == ir.none) break :blk &.{};
            buffer[0] = inst.b;
            break :blk buffer[0..1];
        },
        .context_register, .scope_entered => &.{},
        .sqlite_open => blk: {
            var count: usize = 0;
            for ([_]u32{ inst.b, inst.c, inst.d }) |operand| if (operand != ir.none) {
                buffer[count] = operand;
                count += 1;
            };
            break :blk buffer[0..count];
        },
        .env_get => blk: {
            buffer[0] = inst.b;
            if (inst.c == ir.none) break :blk buffer[0..1];
            buffer[1] = inst.c;
            break :blk buffer[0..2];
        },
        .float_format_number, .str_transform => blk: {
            const args = operands(&p, inst.c).?;
            buffer[0] = inst.b;
            var count: usize = 1;
            for (args) |arg| {
                if (arg == ir.none) continue;
                buffer[count] = arg;
                count += 1;
            }
            break :blk buffer[0..count];
        },
        .float_pow, .float_atan2, .int_bitset, .str_fields, .str_wrap => blk: {
            buffer[0] = inst.b;
            if (inst.c == ir.none) break :blk buffer[0..1];
            buffer[1] = inst.c;
            break :blk buffer[0..2];
        },
        .str_replace => blk: {
            const args = operands(&p, inst.c).?;
            buffer[0] = inst.b;
            buffer[1] = args[0];
            buffer[2] = args[1];
            break :blk buffer[0..3];
        },
        .str_split, .str_find => blk: {
            const args = operands(&p, inst.c).?;
            buffer[0] = inst.b;
            buffer[1] = args[0];
            if (args[1] == ir.none) break :blk buffer[0..2];
            buffer[2] = args[1];
            break :blk buffer[0..3];
        },
        .sqlite_execute, .sqlite_query => blk: {
            const args = operands(&p, inst.c).?;
            buffer[0] = inst.b;
            buffer[1] = args[0];
            if (args[1] == ir.none) break :blk buffer[0..2];
            buffer[2] = args[1];
            break :blk buffer[0..3];
        },
        .sqlite_begin, .sqlite_commit, .sqlite_rollback, .sqlite_in_transaction => blk: {
            buffer[0] = inst.b;
            if (inst.c == ir.none) break :blk buffer[0..1];
            buffer[1] = inst.c;
            break :blk buffer[0..2];
        },
        .result_ok => blk: {
            if (inst.b == ir.none) break :blk &.{};
            buffer[0] = inst.b;
            break :blk buffer[0..1];
        },
        .list_join => blk: {
            buffer[0] = inst.b;
            if (inst.c == ir.none) break :blk buffer[0..1];
            buffer[1] = inst.c;
            break :blk buffer[0..2];
        },
        .process_run, .path_mkdir => blk: {
            buffer[0] = inst.b;
            if (inst.c == ir.none) break :blk buffer[0..1];
            buffer[1] = inst.c;
            break :blk buffer[0..2];
        },
        .path_write, .path_write_atomic => blk: {
            buffer[0] = inst.b;
            buffer[1] = inst.c;
            buffer[2] = inst.d;
            break :blk if (inst.d == ir.none) buffer[0..2] else buffer[0..3];
        },
        .bytes_unpack_be => blk: {
            buffer[0] = inst.b;
            buffer[1] = inst.c;
            if (inst.d == ir.none) break :blk buffer[0..2];
            buffer[2] = inst.d;
            break :blk buffer[0..3];
        },
        .path_strip_prefix, .path_starts_with, .path_ends_with, .path_read_prefix => blk: {
            buffer[0] = inst.b;
            buffer[1] = inst.c;
            break :blk buffer[0..2];
        },
        .enum_field, .enum_is, .map_collect, .map_keys, .map_entries, .map_values, .list_nonempty, .record_keys, .path_bytes, .path_convert, .text_convert, .sqlite_close, .is_result_fail, .result_unwrap, .result_value, .result_error, .result_error_value, .failure_message, .failure_errno, .failure_kind, .error_field, .is_error_variant, .copy, .stream_copy, .record_view, .require_uint, .require_uint_schema, .require_uint_list, .any_require, .random_bytes, .set_to_list, .bytes_from_text, .bytes_from_ints, .bytes_utf8, .process_exit_code, .time_millis, .retry_pause, .set_from_list, .int_float, .float_ceil, .str_parse_float, .str_parse_int, .str_parse_uint, .neg, .not, .display, .str_byte_len, .str_count_chars, .str_count_lines, .str_lines, .bytes_base64, .str_trim, .str_pad, .str_upper, .str_lower, .path_parent, .path_dirname, .path_normalize, .path_name, .path_basename, .path_read_text, .path_read_bytes, .path_read_lines, .path_stream, .path_exists, .path_is_dir, .module_load, .module_check, .module_value, .module_get, .module_callable, .inc, .list_extend_global, .is_null, .unwrap, .field_get, .field_get_result, .is_type, .list_tail, .main_cast_arg, .main_list_str => blk: {
            buffer[0] = inst.b;
            break :blk buffer[0..1];
        },
        .module_call => blk: {
            const args = operands(&p, inst.c).?;
            buffer[0] = inst.b;
            var count: usize = 1;
            for (args[3..]) |arg| if (arg != ir.none) {
                buffer[count] = arg;
                count += 1;
            };
            break :blk buffer[0..count];
        },
         .result_fail => blk: {
            buffer[0] = inst.b;
            break :blk buffer[0..1];
        },
        .result_cause, .result_context => blk: {
            buffer[0] = inst.b;
            buffer[1] = inst.c;
            if (inst.op == .result_context and inst.d != ir.none) {
                buffer[2] = inst.d;
                break :blk buffer[0..3];
            }
            break :blk buffer[0..2];
        },
        .result_propagate, .observer_propagate => blk: {
            buffer[0] = inst.a;
            break :blk buffer[0..1];
        },
        .store_global => blk: {
            buffer[0] = inst.b;
            break :blk buffer[0..1];
        },
        .str_byte_slice, .bytes_slice => blk: {
            buffer[0] = inst.b;
            buffer[1] = inst.c;
            if (inst.d == ir.none) break :blk buffer[0..2];
            buffer[2] = inst.d;
            break :blk buffer[0..3];
        },
        .assert_compare_detail, .assert_join_detail, .set_add, .set_remove, .set_union, .set_intersect, .set_difference, .extrema_choose, .add, .sub, .mul, .div, .rem, .range_bounds, .concat, .eq, .ne, .lt, .le, .gt, .ge, .list_concat, .list_get_try, .list_get_result, .record_get, .record_read, .map_get, .map_index, .env_int, .list_index, .list_place_get, .contains, .regex_matches, .regex_captures, .bytes_get, .str_scalar_at, .str_byte_at, .str_starts_with, .str_ends_with => blk: {
            buffer[0] = inst.b;
            buffer[1] = inst.c;
            break :blk buffer[0..2];
        },
        .io_write_stdout, .io_write_stdout_bytes => blk: { buffer[0] = inst.b; break :blk buffer[0..1]; },
        .io_flush_stdout => &.{},
        .io_write_stderr, .branch, .exit, .forget, .list_len, .map_len, .main_arity, .cli_validate => blk: {
            buffer[0] = if (inst.op == .list_len or inst.op == .map_len) inst.b else inst.a;
            break :blk buffer[0..1];
        },
        .list_get => blk: {
            buffer[0] = inst.b;
            buffer[1] = inst.c;
            break :blk buffer[0..2];
        },
        .table_print => blk: {
            buffer[0] = inst.a;
            if (inst.b == ir.none) break :blk buffer[0..1];
            buffer[1] = inst.b;
            break :blk buffer[0..2];
        },
        .list_extend, .list_sort => blk: {
            buffer[0] = inst.a;
            buffer[1] = inst.b;
            break :blk buffer[0..2];
        },
        .list_sort_by, .group_append => blk: {
            buffer[0] = inst.a;
            buffer[1] = inst.b;
            buffer[2] = inst.c;
            break :blk buffer[0..3];
        },
        .par_map => blk: {
            buffer[0] = inst.b;
            if (inst.c == ir.none) break :blk buffer[0..1];
            buffer[1] = inst.c;
            break :blk buffer[0..2];
        },
        .worker_count => blk: {
            buffer[0] = inst.a;
            break :blk buffer[0..1];
        },
        .reduce_key, .text_lines, .json_lines, .json_decode, .fs_open_root, .fs_lock_field, .status_kind, .status_segments, .pipeline_list, .is_result_error_variant, .is_result_error_facet, .is_result_error_named_facet => blk: {
            buffer[0] = inst.b;
            break :blk buffer[0..1];
        },
        .json_get, .json_edit, .fs_root_read, .fs_root_metadata, .fs_root_readlink => blk: {
            buffer[0] = inst.b;
            buffer[1] = inst.c;
            buffer[2] = inst.d;
            break :blk buffer[0..if (inst.d == ir.none) 2 else 3];
        },
        .list_take, .bytes_chunks, .list_repeat, .list_range, .stream_range, .list_shuffle, .map_merge => blk: {
            buffer[0] = inst.b;
            buffer[1] = inst.c;
            break :blk buffer[0..2];
        },
        .list_new, .list_set, .map_set, .map_push, .map_remove, .field_set, .map_new, .record_new, .path_interpolate => operands(&p, inst.b).?,
        .test_temp, .test_script, .test_script_io, .reduce_options, .batch_limits, .batch_push, .host_call, .feed_begin, .process_command => blk: {
            var n: usize = 0;
            if (inst.op == .batch_push) {
                buffer[0] = inst.a;
                n = 1;
            }
            for (operands(&p, inst.b).?) |arg| {
                if (arg == ir.none) continue;
                buffer[n] = arg;
                n += 1;
                if (n == buffer.len) break;
            }
            break :blk buffer[0..n];
        },
        .test_eq, .test_ne, .test_error_kind => blk: {
            buffer[0] = inst.b; buffer[1] = inst.c;
            if (inst.d != ir.none) { buffer[2] = inst.d; break :blk buffer[0..3]; }
            break :blk buffer[0..2];
        },
        .test_ok => blk: {
            buffer[0] = inst.b;
            if (inst.c != ir.none) { buffer[1] = inst.c; break :blk buffer[0..2]; }
            break :blk buffer[0..1];
        },
        .test_stop => blk: {
            if (inst.a == ir.none) break :blk &.{};
            buffer[0] = inst.a;
            break :blk buffer[0..1];
        },
        .test_timeout => blk: {
            buffer[0] = inst.a; buffer[1] = inst.b; break :blk buffer[0..2];
        },
        .ret, .halt => blk: {
            if (inst.a == ir.none) break :blk &.{};
            buffer[0] = inst.a;
            break :blk buffer[0..1];
        },
        .call, .enum_new => operands(&p, inst.c).?,
        .typed_error_new => operands(&p, inst.b).?,
        .print => operands(&p, inst.b).?,
        .run => operands(&p, inst.a).?,
        .run_capture, .run_pipeline_capture, .run_stream => operands(&p, inst.b).?,
        .spawn, .process_call => operands(&p, inst.b).?,
        .spawn_operand_check => blk: {
            buffer[0] = inst.a;
            break :blk buffer[0..1];
        },
        .spawn_env_list => blk: {
            buffer[0] = inst.b;
            break :blk buffer[0..1];
        },
        .status_test => blk: {
            buffer[0] = inst.b;
            if (inst.d == ir.none) break :blk buffer[0..1];
            buffer[1] = inst.d;
            break :blk buffer[0..2];
        },
        .assert_skip_detail => blk: {
            buffer[0] = inst.b;
            break :blk buffer[0..1];
        },
        .assert, .assert_capture => blk: {
            const a = p.assertions[inst.b];
            var n: usize = 0;
            switch (a.detail) {
                .condition => {},
                .operands => |pair| {
                    buffer[0] = pair.left;
                    buffer[1] = pair.right;
                    n = 2;
                },
                .reached => |slot| {
                    buffer[0] = slot;
                    n = 1;
                },
            }
            if (a.message != ir.none) {
                buffer[n] = a.message;
                n += 1;
            }
            break :blk buffer[0..n];
        },
    };
}

fn writes(inst: ir.Inst) ?u32 {
    return switch (inst.op) {
        .text_pattern_test, .text_pattern_capture => inst.a,
        .const_proc_handle, .proc_call, .glob_literal => inst.a,
        .path_mkdir, .path_write, .path_write_atomic, .run_capture, .run_stream, .status_test, .status_kind, .status_segments, .spawn, .spawn_env_list, .process_call => inst.a,
        .run_pipeline_capture => if (inst.a == ir.none) null else inst.a,
        .assert_compare_detail, .assert_join_detail, .assert_skip_detail, .io_write_stdout, .io_write_stdout_bytes, .io_flush_stdout, .test_eq, .test_ne, .test_ok, .test_error_kind, .cli_call, .par_map, .slice, .list_take, .reduce_key, .reduce_options, .bytes_chunks, .text_lines, .json_lines, .json_get, .json_decode, .json_edit, .list_repeat, .list_range, .stream_range, .list_shuffle, .batch_limits, .pipeline_list, .is_result_error_variant, .is_result_error_facet, .is_result_error_named_facet => inst.a,
        .list_to_queue, .stream_open, .stream_next, .digest_end, .stream_scripted, .feed_wants, .feed_end, .path_lines_open, .path_resolve, .int_bitset, .tempdir_enter, .scope_entered => inst.a,
        .stream_propagate => if (inst.b == ir.none) null else inst.b,
        .enum_field, .enum_is, .const_pure_handle, .const_closed_callable, .enum_new, .pure_call, .env_path_value, .env_path_change, .io_stdin_bytes, .random_bytes, .fs_cwd, .fs_open_root, .fs_lock_field, .fs_root_read, .fs_root_metadata, .fs_root_readlink, .host_call, .process_script_path, .env_get, .record_read, .assert_capture, .time_now, .time_millis, .retry_pause, .round_goes_on, .str_find, .str_byte_slice, .bytes_slice, .const_function_ref => inst.a,
        .map_keys, .map_entries, .map_values, .list_nonempty, .record_keys, .path_bytes, .path_strip_prefix, .path_starts_with, .path_ends_with, .test_temp, .test_script_io, .typed_error_new, .result_error, .result_error_value, .failure_message, .failure_errno, .failure_kind, .error_field, .is_error_variant => inst.a,
        .require_uint_record, .list_set, .map_set, .map_merge, .map_push, .map_remove, .field_set, .list_get_result, .list_place_get, .list_sort, .list_sum, .list_min, .list_max, .extrema_choose, .empty_stream => inst.a,
        .forget, .set_empty, .set_add, .set_remove, .set_to_list, .set_union, .set_intersect, .set_difference, .sqlite_open, .sqlite_close, .sqlite_execute, .sqlite_query, .sqlite_begin, .sqlite_commit, .sqlite_rollback, .sqlite_in_transaction, .result_ok, .result_fail, .result_cause, .result_context, .result_unwrap, .result_value, .const_int, .const_float, .const_unsigned, .const_unit, .any_require, .bytes_from_text, .bytes_from_ints, .bytes_unpack_be, .bytes_utf8, .process_command, .process_run, .process_exit_code, .set_from_list, .int_float, .float_ceil, .str_parse_float, .str_parse_int, .str_parse_uint, .require_uint, .require_uint_schema, .require_uint_list, .const_str, .regex_matches, .regex_captures, .str_replace, .str_split, .str_fields, .str_wrap, .str_transform, .float_pow, .float_atan2, .float_format_number, .str_byte_len, .str_count_chars, .str_count_lines, .str_lines, .bytes_get, .str_scalar_at, .str_byte_at, .bytes_base64, .str_starts_with, .str_ends_with, .str_trim, .str_pad, .str_upper, .str_lower, .const_bool, .copy, .stream_copy, .stream_own, .load_global, .add, .sub, .mul, .div, .rem, .neg, .concat, .not, .record_view, .eq, .ne, .lt, .le, .gt, .ge, .display, .path_convert, .text_convert, .path_interpolate, .path_parent, .path_dirname, .path_normalize, .path_name, .path_basename, .path_read_text, .path_read_bytes, .path_read_prefix, .path_read_lines, .path_touch_from, .path_stream, .path_exists, .path_is_dir, .list_len, .map_len, .list_get, .inc, .list_get_try, .list_new, .map_new, .map_collect, .map_get, .map_index, .list_tail, .main_cast_arg, .main_list_str, .cli_value, .cli_present, .cli_selected, .list_join, .list_concat, .env_int, .list_index, .const_null, .is_null, .is_result_fail, .unwrap, .record_new, .record_get, .field_get, .field_get_result, .is_type, .contains, .test_script => inst.a,
        .call, .closed_call => if (inst.a == ir.none) null else inst.a,
        .module_load, .module_check, .module_call, .module_value, .module_get, .module_callable => inst.a,
        else => null,
    };
}

/// Forward must-initialize analysis. Returns an instruction that may read an
/// unwritten slot, or null. A set of written slots is stored only where
/// control may arrive other than from the instruction before, and those points
/// are taken in code order, so structured code settles in one sweep.
fn initialization(flow: *Flow, p: ir.Program, f: ir.Function) error{OutOfMemory}!?u32 {
    const code = p.code[f.code.start..f.code.end()];
    const width = std.math.divCeil(usize, f.slots.len, @bitSizeOf(usize)) catch unreachable;
    const indexes = try flow.freshMarks(code.len);
    // `work` lists the stored points in code order.
    indexes[0] = 0;
    for (code) |inst| {
        const after = successors(inst);
        for (after.targets[0..after.count]) |target| indexes[target] = 0;
    }
    for (indexes, 0..) |*index, at| if (index.* != ir.none) {
        index.* = @intCast(flow.work.items.len);
        try flow.work.append(flow.gpa, @intCast(at));
    };
    const points = flow.work.items;
    try flow.states.resize(flow.gpa, points.len * width);
    try flow.current.resize(flow.gpa, width);
    var states: PointStates = .{
        .bits = flow.states.items,
        .width = width,
        .indexes = indexes,
        .status = try flow.freshStatus(points.len),
    };
    const current = flow.current.items;
    @memset(current, 0);
    for (0..f.params) |i| {
        if (!f.hasRuntimeDefault(i)) mark(current, @intCast(i));
    }
    if (f.worker_slots) |range| for (p.extra[range.start..range.end()]) |slot| mark(current, slot);
    states.merge(0, current);
    var buffer: [ir.process_command_operands]u32 = undefined;
    while (states.lowest < points.len) {
        const point = states.lowest;
        states.lowest += 1;
        if (states.status[point] != .pending) continue;
        states.status[point] = .settled;
        @memcpy(current, states.of(point));
        var at = points[point];
        while (true) : (at += 1) {
            const inst = code[at];
            for (reads(p, inst, &buffer)) |slot| {
                if ((inst.op == .stream_open or inst.op == .call) and slot == ir.none) continue;
                if (!marked(current, slot)) return at;
            }
            if (inst.op == .par_map) {
                const captures = p.functions[inst.d].worker_slots.?;
                for (p.extra[captures.start + 1 .. captures.end()]) |slot| {
                    if (!marked(current, slot)) return at;
                }
            }
            if (writes(inst)) |slot| mark(current, slot);
            const after = successors(inst);
            switch (inst.op) {
                .call_defaults_ready => {
                    for (0..f.params) |i| if (!marked(current, @intCast(i))) return at;
                },
                // Only the supplied edge already has an initialized argument.
                .stream_default => {
                    states.merge(inst.c, current);
                    mark(current, inst.a);
                    states.merge(inst.b, current);
                },
                .within_begin, .recovery_begin => {
                    const written = marked(current, inst.a);
                    mark(current, inst.a);
                    states.merge(inst.b, current);
                    if (!written) unmark(current, inst.a);
                },
                else => for (after.targets[0..after.count]) |target| states.merge(target, current),
            }
            if (!after.next) break;
            if (indexes[at + 1] != ir.none) {
                states.merge(at + 1, current);
                break;
            }
        }
    }
    return null;
}

const word_bits = @bitSizeOf(usize);

fn marked(set: []const usize, slot: u32) bool {
    return set[slot / word_bits] >> @intCast(slot % word_bits) & 1 != 0;
}

fn mark(set: []usize, slot: u32) void {
    set[slot / word_bits] |= @as(usize, 1) << @intCast(slot % word_bits);
}

fn unmark(set: []usize, slot: u32) void {
    set[slot / word_bits] &= ~(@as(usize, 1) << @intCast(slot % word_bits));
}

const PointStatus = enum { unreached, pending, settled };

/// The slots written on every path found so far to each stored point.
const PointStates = struct {
    bits: []usize,
    width: usize,
    indexes: []const u32,
    status: []PointStatus,
    /// No point below this one is pending.
    lowest: usize = 0,

    fn of(self: PointStates, point: usize) []usize {
        return self.bits[point * self.width ..][0..self.width];
    }

    /// Joins `arriving` into the point at `target`, which is pending again when that shrinks its set.
    fn merge(self: *PointStates, target: u32, arriving: []const usize) void {
        const point = self.indexes[target];
        const state = self.of(point);
        if (self.status[point] == .unreached) {
            @memcpy(state, arriving);
        } else {
            var lost: usize = 0;
            for (state, arriving) |*word, other| {
                lost |= word.* & ~other;
                word.* &= other;
            }
            if (lost == 0) return;
        }
        self.status[point] = .pending;
        self.lowest = @min(self.lowest, point);
    }
};
