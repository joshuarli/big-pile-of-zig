//! Lowers the checked arena program to indexed IR using only checker facts.
//! Slots are numbered parameters first, then the checker's locals in their
//! declaration order, then temporaries.

const std = @import("std");
const ast = @import("ast.zig");
const check = @import("check.zig");
const ir = @import("ir.zig");
const types = @import("types.zig");
const diag = @import("diag.zig");
const fs_root_contract = @import("fs_root_contract.zig");
const coverage_sites = @import("coverage_sites.zig");
const Source = @import("source.zig").Source;
const Span = @import("source.zig").Span;

pub const Error = error{ OutOfMemory, Reported };

const SelectedBinding = struct { ref: check.Ref, slot: u32 };

/// The result slot of one `if` in a function's tail, and the span its value
/// converts at when it flows into the enclosing tail `if`.
const Tail = enum { value, statement };
const TailIf = struct { slot: u32, span: Span };

/// The enclosing tail `if`s of a value `if` in a function's tail, outermost
/// first, and the span its value converts at when it flows into the last.
const TailIfs = struct { outer: []const TailIf, span: Span };

/// Lowers the modules in `order`. The entry function runs every imported
/// module's top level, imports first, then the entry script's.
pub fn lower(arena: std.mem.Allocator, source: Source, modules: []const check.Module, order: []const u32, facts: *const check.Facts, diags: *diag.List, dynamic_module: bool) Error!ir.Program {
    return lowerWithCoverage(arena, source, modules, order, facts, diags, dynamic_module, null);
}

pub fn lowerWithCoverage(arena: std.mem.Allocator, source: Source, modules: []const check.Module, order: []const u32, facts: *const check.Facts, diags: *diag.List, dynamic_module: bool, coverage: ?*coverage_sites.Recorder) Error!ir.Program {
    var l: Lowerer = .{ .arena = arena, .source = source, .facts = facts, .diags = diags, .coverage = coverage };
    var top: std.ArrayList(*const ast.Stmt) = .empty;
    for (order) |mi| {
        for (modules[mi].program.stmts) |stmt| {
            if ((stmt.kind != .func or stmt.kind.func.signal != null) and stmt.kind != .use and stmt.kind != .type_decl) try top.append(arena, stmt);
        }
    }
    // About what they come to for an expression, since growing these leaves the smaller copies in
    // the arena.
    const expressions = facts.types.len;
    try l.code.ensureTotalCapacityPrecise(arena, expressions * 2);
    try l.slot_types.ensureTotalCapacityPrecise(arena, expressions + expressions / 4);
    try l.spans.ensureTotalCapacityPrecise(arena, expressions - expressions / 4);
    const entry = modules[0].program.stmts;
    try l.lowerEntry(top.items, if (entry.len != 0) entry[0] else null);
    const captured_defaults = try arena.alloc(struct { late: []const u32, prologue: []const u32 }, facts.instances.items.len);
    for (facts.instances.items, captured_defaults) |*instance, *globals_read| {
        try l.lowerFunc(facts.funcs[instance.func], instance);
        globals_read.* = .{ .late = l.default_captures.items, .prologue = l.prologue_captures.items };
    }
    var captures: std.ArrayList(u32) = .empty;
    for (facts.instances.items, l.functions.items[1..], captured_defaults) |instance, *f, globals_read| {
        const info = facts.funcs[instance.func];
        var required: []const u32 = info.captures.items;
        if (f.hasCallDefaults()) {
            // The pinned runtime resolves the complete captured environment
            // before evaluating any default, in lexical captured-name order.
            var ordered: std.ArrayList(u32) = .empty;
            try ordered.appendSlice(arena, required);
            for (globals_read.prologue) |g| try Lowerer.ParallelCaptures.append(&ordered, arena, g);
            std.mem.sort(u32, ordered.items, @as([]const []const u8, facts.global_names.items), ir.captureLessThan);
            required = ordered.items;
        }
        try Lowerer.captureGlobals(arena, f, &captures, required, globals_read.late);
    }
    const runtime_types = try arena.alloc(ir.types.Desc, facts.table.descs.items.len);
    for (facts.table.descs.items, runtime_types) |desc, *out| out.* = switch (desc) {
        .scalar => .scalar,
        .failure => .failure,
        .variable => unreachable,
        .module_handle => |contract| .{ .module_handle = contract },
        .loaded_module => .loaded_module,
        .module_callable => |method| .{ .module_callable = method },
        .function_ref => |declaration| .{ .function_ref = declaration },
        .callable => |signature| .{ .callable = signature },
        .list => |t| .{ .list = t },
        .bounded => |r| .{ .bounded = r },
        .nonempty => |t| .{ .nonempty = t },
        .set => |t| .{ .set = t },
        .stream => |t| .{ .stream = t },
        .result => |t| .{ .result = t },
        .typed_result => |r| .{ .typed_result = r },
        .error_family => |e| .{ .error_family = e },
        .cli_reset_list => |option| .{ .cli_reset_list = option },
        .optional => |t| .{ .optional = t },
        .nominal_record => |record| .{ .nominal_record = record },
        .map => |m| .{ .map = .{ .key = m.key, .value = m.value } },
        .record => |fields| .{ .record = fields },
        .@"union" => |members| .{ .@"union" = members },
        .enumeration => |e| .{ .enumeration = .{ .module = e.module, .origin = if (e.module < modules.len) modules[e.module].file.absolute else null, .name = e.name, .variants = e.variants, .wire_values = e.wire_values, .payloads = e.payloads } },
    };
    const globals = try arena.alloc(ir.Type, facts.globals.items.len);
    for (facts.globals.items, globals) |t, *g| g.* = irType(t);
    const contracts = try arena.alloc(ir.ModuleContract, facts.dynamic_contracts.items.len);
    for (facts.dynamic_contracts.items, contracts) |contract, *out| {
        const methods = try arena.alloc(ir.ModuleMethod, contract.methods.len);
        for (contract.methods, methods) |method, *result| {
            const names = try arena.alloc([]const u8, method.syntax.params.len);
            const defaults = try arena.alloc(bool, method.syntax.params.len);
            const rests = try arena.alloc(bool, method.syntax.params.len);
            for (method.syntax.params, names, defaults, rests) |param, *name, *default, *rest| {
                name.* = param.name;
                default.* = param.default != null;
                rest.* = param.rest;
            }
            var effects: ?u8 = null;
            if (method.syntax.effects) |declared| {
                var bits: u8 = 0;
                for (declared) |effect| bits |= @as(u8, 1) << @intCast(@intFromEnum(effect));
                effects = bits;
            }
            result.* = .{ .name = method.syntax.name, .kind = if (method.syntax.kind == .pure) .pure else .proc, .params = method.params, .parameter_names = names, .parameter_defaults = defaults, .parameter_rest = rests, .ret = method.ret, .effects = effects, .let_type = if (method.let_type) |ty| irType(ty) else null, .optional = method.syntax.optional };
            result.field_defaults = method.field_defaults;
            result.schemas = method.schemas;
        }
        const values = try arena.alloc(ir.ModuleValue, contract.values.len);
        for (contract.values, values) |value, *result| result.* = .{
            .name = value.name,
            .ty = irType(value.ty),
            .optional = value.optional,
        };
        out.* = .{ .exact = contract.exact, .methods = methods, .values = values };
    }
    var exports: std.ArrayList(ir.ModuleExport) = .empty;
    if (dynamic_module) for (modules[0].program.stmts) |stmt| switch (stmt.kind) {
        .let => |binding| if (binding.exported) {
            if (binding.name) |name| {
                if (facts.bindings.get(stmt)) |bound| if (bound == .callable) {
                    try exports.append(arena, try l.callableExport(name, bound.callable, &captures));
                    continue;
                };
                const ref, const ty = if (binding.constant) blk: {
                    const exported = facts.constant_exports.get(stmt).?;
                    break :blk .{ check.Ref{ .constant = exported.index }, exported.ty };
                } else blk: {
                    const global = facts.bindings.get(stmt).?;
                    break :blk .{ global, facts.globals.items[global.global] };
                };
                const getter = if (facts.table.view().supportsModuleValue(ty)) blk: {
                    const index = try l.lowerExportedValue(name, ref, ty, stmt.span);
                    if (ref == .global) {
                        l.functions.items[index].captures = .{ .start = @intCast(captures.items.len), .len = 1 };
                        try captures.append(arena, ref.global);
                    }
                    break :blk index;
                } else null;
                try exports.append(arena, .{ .name = name, .kind = .value, .function = getter, .value_type = ty });
            }
        },
        else => {},
    };
    if (dynamic_module) for (facts.funcs, 0..) |info, index| {
        if (info.module != 0 or !info.decl.exported) continue;
        try exports.append(arena, try l.callableExport(info.name, @intCast(index), &captures));
    };
    var pure_values = facts.pure_values.valueIterator();
    while (pure_values.next()) |value| try l.lowerCallEntrypoints(facts.function_instances[value.target], &captures);
    var function_handles = facts.function_handles.valueIterator();
    while (function_handles.next()) |target| try l.lowerCallEntrypoints(facts.function_instances[target.*], &captures);
    var worker: usize = 0;
    var frame: usize = 0;
    var handle: usize = 0;
    while (true) {
        if (worker < l.parallel_callbacks.items.len) {
            try l.lowerParallelCallback(l.parallel_callbacks.items[worker], &captures);
            worker += 1;
        } else if (frame < l.default_frames.items.len) {
            const pending = l.default_frames.items[frame];
            const function = try l.lowerDefaultFrame(pending.value, pending.ty, pending.owner, &captures);
            const owner = l.functions.items[pending.parent];
            l.code.items[owner.code.start + pending.instruction].b = function;
            frame += 1;
        } else if (handle < l.closed_pure_instances.count()) {
            try l.lowerCallEntrypoints(l.closed_pure_instances.keys()[handle], &captures);
            handle += 1;
        } else break;
    }
    const program: ir.Program = .{
        .exports = exports.items,
        .module_contracts = contracts,
        .types = runtime_types,
        .functions = l.functions.items,
        .code = l.code.items,
        .slot_types = l.slot_types.items,
        .global_types = globals,
        .global_names = facts.global_names.items,
        .ints = l.ints.items,
        .strings = l.strings.items,
        .extra = l.extra.items,
        .captures = captures.items,
        .spans = l.spans.items,
        .trace_stages = l.trace_stages.items,
        .assertions = l.assertions.items,
        .cli = l.cli_params,
        .cli_entries = l.cli_entries.items,
        .cli_description = l.cli_description,
        .cli_name = facts.cli_name,
        .cli_help = facts.cli_help,
    };
    for (l.parallel_callbacks.items) |callback| {
        const parent = program.functions[callback.parent];
        const instruction = program.code[parent.code.start + callback.instruction];
        if (try @import("verify.zig").workerRefusal(arena, program, instruction.d)) |refusal| {
            const note = try diags.fmt("worker reaches `{s}` in `{s}`", .{ refusal.operation, refusal.function });
            try diags.add(.{ .code = "zxsh.unsupported", .message = "external effects or nested workers in a multi-worker par-map callback are not supported by zxsh yet", .span = callback.span, .label = "unsupported", .note = note });
            return error.Reported;
        }
    }
    return program;
}

fn pathQueryOp(builtin: check.Builtin) ?ir.Op {
    return switch (builtin) {
        .path_read_text => .path_read_text,
        .path_read_bytes => .path_read_bytes,
        .path_read_lines => .path_read_lines,
        .path_exists => .path_exists,
        .path_is_dir => .path_is_dir,
        else => null,
    };
}

fn processHandleFieldCall(builtin: check.Builtin) ?ir.ProcessCall {
    return switch (builtin) {
        .process_handle_pid => .pid,
        .process_handle_command => .command,
        .process_handle_argv => .argv,
        .process_handle_detached => .detached,
        .process_handle_group_id => .group_id,
        else => null,
    };
}

fn processCall(builtin: check.Builtin) ?ir.ProcessCall {
    return switch (builtin) {
        .process_handle_cancel => .cancel,
        .process_kill => .kill,
        .process_kill_group => .kill_group,
        .process_current_pid => .current_pid,
        .process_signal => .signal,
        .process_wait_timeout => .wait_timeout,
        .process_wait_any => .wait_any,
        .process_wait_ready => .wait_ready,
        else => null,
    };
}

fn irType(t: check.Type) ir.Type {
    std.debug.assert(t != .poison);
    return t;
}

fn blockReturns(block: *const ast.Block) bool {
    for (block.stmts) |stmt| if (statementReturns(stmt)) return true;
    return false;
}

fn assignmentFree(e: *const ast.Expr) bool {
    return switch (e.kind) {
        .int, .float, .uint, .duration, .regex, .string, .env_string, .path, .bytes, .null, .boolean, .name, .variant => true,
        .fstring, .fpath => |parts| for (parts) |part| {
            if (part == .expr and !assignmentFree(part.expr)) break false;
        } else true,
        .unary => |u| assignmentFree(u.operand),
        .binary => |b| assignmentFree(b.lhs) and assignmentFree(b.rhs),
        .paren, .spread, .named_spread, .@"try", .path_conversion, .text_conversion => |inner| assignmentFree(inner),
        .call => |c| argumentsAssignmentFree(c.args, c.named),
        .method => |m| assignmentFree(m.receiver) and argumentsAssignmentFree(m.args, m.named),
        .variant_payload => |v| argumentsAssignmentFree(v.args, v.named),
        .list => |items| argumentsAssignmentFree(items, &.{}),
        .index => |i| assignmentFree(i.target) and assignmentFree(i.index),
        .slice => |s| assignmentFree(s.target) and (s.start == null or assignmentFree(s.start.?)) and (s.end == null or assignmentFree(s.end.?)),
        .field => |f| assignmentFree(f.target),
        .record => |fields| for (fields) |field| {
            if (!assignmentFree(field.value)) break false;
        } else true,
        .if_expr => |branch| assignmentFree(branch.cond) and blockAssignmentFree(branch.then) and blockAssignmentFree(branch.otherwise),
        else => false,
    };
}

fn blockAssignmentFree(block: *const ast.Block) bool {
    for (block.stmts) |statement| if (statement.kind != .expr or !assignmentFree(statement.kind.expr)) return false;
    return true;
}

fn argumentsAssignmentFree(positional: []const *ast.Expr, named: []const ast.NamedArg) bool {
    for (positional) |argument| if (!assignmentFree(argument)) return false;
    for (named) |argument| if (!assignmentFree(argument.value)) return false;
    return true;
}

fn blockTransfers(block: *const ast.Block) bool {
    if (blockReturns(block)) return true;
    for (block.stmts) |stmt| {
        if (stmt.kind == .@"break" or stmt.kind == .break_value or stmt.kind == .@"continue") return true;
    }
    return false;
}

fn statementReturns(stmt: *const ast.Stmt) bool {
    return switch (stmt.kind) {
        .@"return", .@"fail", .exit => true,
        .@"while" => |loop| loop.neverFallsThrough(),
        .let => |binding| check.withExpressionDiverges(binding.value),
        .expr => |e| switch (e.kind) {
            .scope, .@"try" => check.withExpressionDiverges(e),
            .block => |b| blockReturns(b),
            .error_context => |scope| blockReturns(scope.body),
            else => false,
        },
        .result_match => |m| statementReturns(m.success) and statementReturns(m.failure),
        .@"with" => |scope| blockReturns(scope.body),
        .env_scope => |scope| blockReturns(scope.body),
        .guard => |guard| if (ast.literalBool(guard.cond)) |value| !value and blockReturns(guard.otherwise) else false,
        .@"if" => |branch| if (ast.literalBool(branch.cond)) |value| blk: {
            if (value) break :blk blockReturns(branch.then);
            break :blk if (branch.otherwise) |otherwise| switch (otherwise) {
                .block => |block| blockReturns(block),
                .@"if" => |nested| statementReturns(nested),
            } else false;
        } else if (branch.otherwise) |otherwise| blockReturns(branch.then) and switch (otherwise) {
            .block => |block| blockReturns(block),
            .@"if" => |nested| statementReturns(nested),
        } else false,
        .if_let => |branch| if (branch.otherwise) |otherwise| blockReturns(branch.then) and blockReturns(otherwise) else false,
        else => false,
    };
}

const Loop = struct {
    breaks: std.ArrayList(u32) = .empty,
    continue_target: u32,
    cleanup_depth: u32,
    recovery: ?*Lowerer.Recovery,
    value_slot: u32 = ir.none,
    /// `continue` in a `for` loop jumps to the counter increment, which is
    /// emitted after the body; its jumps are patched then.
    continues: std.ArrayList(u32) = .empty,
};

const Lowerer = struct {
    arena: std.mem.Allocator,
    source: Source,
    facts: *const check.Facts,
    diags: *diag.List,
    coverage: ?*coverage_sites.Recorder = null,
    default_depth: u32 = 0,
    /// The value a statement is written with. Only there does the `?` of a status pipeline fail it.
    statement_run: ?u32 = null,
    /// The statement whose value is its block's.
    tail_run: ?u32 = null,
    inline_defaults: [64]*const ast.Expr = undefined,
    default_frames: std.ArrayList(DefaultFrame) = .empty,
    default_items: ?struct { start: u32, slots: []const u32 } = null,
    closed_pure_instances: std.AutoArrayHashMapUnmanaged(u32, void) = .empty,
    functions: std.ArrayList(ir.Function) = .empty,
    code: std.ArrayList(ir.Inst) = .empty,
    slot_types: std.ArrayList(ir.Type) = .empty,
    ints: std.ArrayList(i64) = .empty,
    strings: std.ArrayList([]const u8) = .empty,
    extra: std.ArrayList(u32) = .empty,
    spans: std.ArrayList(Span) = .empty,
    trace_stages: std.ArrayList(ir.TraceStage) = .empty,
    trace_terminal: ?struct { input: *const ast.Expr, span: Span, kind: enum { collect, count }, traced: bool = false } = null,
    assertions: std.ArrayList(ir.Assertion) = .empty,
    cli_params: ?[]const ir.CliParam = null,
    cli_entries: std.ArrayList(ir.CliEntry) = .empty,
    cli_description: []const u8 = "",
    entry_status_span: Span = .{ .start = 0, .end = 0 },

    instance: ?*const check.Instance = null,
    current_return: ir.Type = .unit,
    statement_span: ?Span = null,
    entry_statement_span: ?Span = null,
    body: std.ArrayList(ir.Inst) = .empty,
    slots: std.ArrayList(ir.Type) = .empty,
    slot_depths: std.ArrayList(u32) = .empty,
    loops: std.ArrayList(Loop) = .empty,
    cleanup_depth: u32 = 0,
    context_depth: u32 = 0,
    collect_slot: ?u32 = null,
    recovery: ?*Recovery = null,
    /// The `try` around the deferred action being lowered. A failure in the
    /// action ends the action first, so nothing there jumps to it.
    action_recovery: ?*Recovery = null,
    /// The next block lowered is such a body.
    /// The operand of the `?` that is being lowered.
    written_try: ?@FieldType(ast.Expr, "id") = null,
    /// The next statement lowered is one that XSH has as a part of an expression.
    inner_stmt: bool = false,
    /// What becomes of the value of a statement, once that is known.
    tails: std.AutoHashMapUnmanaged(*const ast.Stmt, Tail) = .empty,
    condition_span: ?Span = null,
    /// The pipeline input being lowered as the Result it produces.
    opened_input: ?u32 = null,
    /// The guarded built-in call being lowered, with its present receiver.
    opened_guard: ?struct { call: u32, receiver: u32, present: u32, item: ir.Type } = null,
    deferred_try: ?u32 = null,
    immediate_retry: ?u32 = null,
    pending_default_return: ?*DefaultReturn = null,
    active_default_return: ?*DefaultReturn = null,
    result_completion: ?u32 = null,
    frame_captures: ?*std.ArrayList(u32) = null,
    /// Globals that defaults evaluated in the current function read. The
    /// checker counts them for the function that declares the default.
    default_captures: std.ArrayList(u32) = .empty,
    prologue_captures: std.ArrayList(u32) = .empty,
    collecting_prologue_captures: bool = false,
    plain_defaults: std.ArrayList(ir.Range) = .empty,
    parallel_callbacks: std.ArrayList(ParallelCallback) = .empty,
    parallel_captures: ?*ParallelCaptures = null,
    rebinding: ?Rebinding = null,

    /// `name = name.set(key, value)` and the like, while its call is lowered. The variable gives
    /// the collection up, so the call can change it in place.
    /// `call` is the first update of a chain, and `rest` the ones after it that are made with it.
    const Rebinding = struct { call: u32, ref: check.Ref, span: Span, rest: []const *const ast.Expr = &.{}, done: bool = false };

    const ParallelCallback = struct {
        parent: usize,
        instruction: u32,
        body: *const ast.Block,
        instance: ?*const check.Instance,
        locals: []const check.Type,
        item: u32,
        result: ir.Type,
        enclosing_return: ir.Type,
        recovery: ?ir.Type,
        settles: bool,
        span: Span,
    };

    const ParallelCaptures = struct {
        item: u32,
        locals: std.ArrayList(u32) = .empty,
        globals: std.ArrayList(u32) = .empty,

        fn append(captured: *std.ArrayList(u32), arena: std.mem.Allocator, slot: u32) Error!void {
            if (std.mem.indexOfScalar(u32, captured.items, slot) == null) try captured.append(arena, slot);
        }
    };

    const Recovery = struct {
        exits: std.ArrayList(struct { jump: u32, value: u32, span: u32, propagate: bool }) = .empty,
        result: u32,
        outer: ?*Recovery,
        retry: bool = false,
        returns: std.ArrayList(u32) = .empty,
        return_flag: u32 = ir.none,
        return_value: u32 = ir.none,
        return_record: ?ir.Type = null,
        cleanup_depth: u32 = 0,
    };
    const DefaultReturn = struct { result: u32, ret: ir.Type, owner: u32, call_span: Span, cleanup_depth: u32, recovery: ?*Recovery = null, exits: std.ArrayList(u32) = .empty };
    const DefaultFrame = struct { parent: u32, instruction: u32, value: *const ast.Expr, ty: ir.Type, owner: ?u32 };
    const FrameCheckTask = union(enum) { expression: *const ast.Expr, complete: u32 };

    fn sourceSite(self: *Lowerer, offset: u32, source_span: Span, kind: coverage_sites.Kind) Error!void {
        const recorder = self.coverage orelse return;
        const pc = std.math.cast(u32, self.code.items.len + offset) orelse {
            recorder.unsupported = true;
            return;
        };
        try recorder.add(self.arena, .{ .pc = pc, .span = source_span, .kind = kind });
    }

    fn childRecorder(self: *Lowerer) ?*coverage_sites.ChildRecorder {
        return if (self.coverage) |recorder| recorder.child else null;
    }

    fn childDecision(self: *Lowerer, source_span: Span, kind: coverage_sites.ChildRecorder.Decision.Kind) Error!void {
        const recorder = self.childRecorder() orelse return;
        const pc = std.math.cast(u32, self.code.items.len + self.here()) orelse {
            recorder.unsupported = true;
            return;
        };
        try recorder.decision(self.arena, .{ .pc = pc, .span = source_span, .kind = kind });
    }

    fn childPropagation(self: *Lowerer, at: Span, kind: coverage_sites.ChildRecorder.Decision.Kind) Error!void {
        // This limited direct-child coverage route admits an authored postfix
        // '?' only. Synthetic transfers and implicit failure conversions are
        // not source decisions.
        if (self.childRecorder() == null or at.end <= at.start or at.end > self.source.text.len or self.source.text[at.end - 1] != '?') return;
        try self.childDecision(at, kind);
    }

    fn begin(self: *Lowerer, locals: []const check.Type) Error!void {
        // `finish` copied the previous function out of these.
        self.body.clearRetainingCapacity();
        self.slots.clearRetainingCapacity();
        self.slot_depths.clearRetainingCapacity();
        self.default_captures = .empty;
        self.prologue_captures = .empty;
        self.plain_defaults = .empty;
        try self.slot_depths.appendNTimes(self.arena, ir.none, locals.len);
        self.loops = .empty;
        self.cleanup_depth = 0;
        try self.slots.appendSlice(self.arena, locals);
    }

    fn finish(self: *Lowerer, name: []const u8, kind: ir.FuncKind, params: u32, ret: ir.Type) Error!void {
        // Defaults and workers can have different return types from the enclosing
        // declaration. Mark outward propagation only once the actual body is known.
        const result = self.facts.table.desc(ret);
        if (kind == .pure and result != .result and result != .typed_result) {
            for (self.body.items) |*inst| switch (inst.op) {
                .result_unwrap, .result_propagate, .text_convert, .path_convert => {
                    if (inst.d == ir.none) inst.d = ir.fatal_propagation;
                },
                else => {},
            };
        }
        const slot_start: u32 = @intCast(self.slot_types.items.len);
        const code_start: u32 = @intCast(self.code.items.len);
        try self.slot_types.appendSlice(self.arena, self.slots.items);
        try self.code.appendSlice(self.arena, self.body.items);
        try self.functions.append(self.arena, .{
            .name = name,
            .kind = kind,
            .params = params,
            .ret = ret,
            .slots = .{ .start = slot_start, .len = @intCast(self.slots.items.len) },
            .code = .{ .start = code_start, .len = @intCast(self.body.items.len) },
            .plain_defaults = self.plain_defaults.items,
        });
    }

    /// `first` is the entry script's first statement, where XSH locates an
    /// out-of-range final status.
    fn lowerEntry(self: *Lowerer, stmts: []const *const ast.Stmt, first: ?*const ast.Stmt) Error!void {
        defer self.entry_statement_span = null;
        try self.begin(self.facts.entry_locals.items);
        for (self.facts.entry_locals.items) |ty| if (self.holdsStream(ty)) {
            try self.emit(.{ .op = .scope_enter, .c = ir.frame_scope, .span = try self.span(if (first) |statement| statement.span else .{ .start = 0, .end = 0 }) });
            self.cleanup_depth += 1;
            break;
        };
        if (first) |s| {
            self.entry_status_span = s.span;
            if (s.kind != .func) {
                var end = s.span.end;
                while (end < self.source.text.len and self.source.text[end] != '\n') end += 1;
                if (end < self.source.text.len) end += 1;
                self.entry_status_span.end = end;
            }
        }
        if (self.facts.main) |main| {
            const info = self.facts.funcs[main.func];
            if (info.decl.cli) {
                var params: std.ArrayList(ir.CliParam) = .empty;
                self.cli_description = try self.cliModuleDescription();
                for (self.facts.funcs) |entry| {
                    if (entry.module != info.module or !entry.decl.cli) continue;
                    const start: u32 = @intCast(params.items.len);
                    for (entry.decl.params, entry.params, 0..) |param, ty, index| {
                        try params.append(self.arena, .{ .name = param.name, .ty = irType(ty), .default_text = if (param.default) |d| try self.cliDefault(d, ty) else null, .item = if (self.facts.table.isList(ty)) self.facts.table.item(ty) else null, .rest = param.rest, .form = if (entry.cli_parameters[index].form) |form| if (std.mem.startsWith(u8, form, "-")) .{ .option = form } else .{ .positional = form } else .implicit, .minimum = entry.cli_parameters[index].minimum });
                    }
                    // The only entry of a script speaks for the script; a command's help is its own.
                    const description = try self.cliDescription(entry.decl.span.start) orelse if (entry.decl.cli_path.len == 0) self.cli_description else "";
                    try self.cli_entries.append(self.arena, .{ .path = entry.decl.cli_path, .params = .{ .start = start, .len = @intCast(entry.params.len) }, .description = description, .name = entry.cli_name, .help = entry.cli_help });
                }
                self.cli_params = params.items;
            }
        }
        for (stmts, 0..) |s, i| {
            self.entry_statement_span = s.span;
            // Where a stop signal ends the script, see `stoppedStatement`.
            _ = try self.span(switch (s.kind) {
                .@"if", .@"while", .@"for", .func => s.span,
                else => self.throughTerminator(s.span),
            });
            const last = i + 1 == stmts.len;
            if (last and self.facts.exit_value) {
                try self.sourceSite(self.here(), s.span, .statement);
                const slot = try self.statementValue(s.kind.expr);
                // XSH locates an out-of-range final status at the script's
                // first statement, through the end of its line.
                try self.emit(.{ .op = .halt, .a = slot, .span = try self.span(self.entry_status_span) });
                return self.finish("<script>", .entry, 0, .unit);
            }
            try self.stmt(s);
            if (endsAsBlock(s)) try self.lookForStop();
        }
        if (self.facts.main) |main| return self.callMain(main);
        try self.emit(.{ .op = .halt, .a = ir.none });
        try self.finish("<script>", .entry, 0, .unit);
    }

    /// Whether the statement being lowered is one of the script itself, in no
    /// block of it.
    fn runsInScript(self: *const Lowerer) bool {
        return self.entry_statement_span != null and self.cleanup_depth == 0;
    }

    /// Whether XSH runs this statement of the script as a block of its own. The
    /// end of that block looks for a stop signal, and a stop there is an `exit`.
    /// The other statements give their value to the script, which then ends.
    fn endsAsBlock(s: *const ast.Stmt) bool {
        return switch (s.kind) {
            .let, .@"with", .env_scope, .exit, .deferred, .func, .use, .type_decl => false,
            .assign => |assignment| assignment.target != null,
            .expr => |value| expr: {
                var e: *const ast.Expr = value;
                while (true) switch (e.kind) {
                    .paren => |inner| e = inner,
                    .@"try" => |inner| e = inner,
                    else => break,
                };
                break :expr switch (e.kind) {
                    .call, .method, .recovery, .within_scope, .retry_delays, .retry_backoff, .scope, .error_context => false,
                    else => true,
                };
            },
            else => true,
        };
    }

    fn cliDefault(self: *Lowerer, expression: *const ast.Expr, ty: check.Type) Error![]const u8 {
        if (expression.kind == .list and self.facts.cli_constant_lists.contains(expression.id)) {
            const items = try self.arena.alloc([]const u8, expression.kind.list.len);
            for (expression.kind.list, items) |item, *out| {
                const value = self.facts.cli_constants.get(item.id).?;
                out.* = switch (value) {
                    .int => |n| try std.fmt.allocPrint(self.arena, "{d}", .{n}),
                    .float => |n| try std.fmt.allocPrint(self.arena, "{d}", .{n}),
                    .uint, .duration => |n| try std.fmt.allocPrint(self.arena, "{d}", .{n}),
                    .boolean => |b| if (b) "true" else "false",
                    .str, .path => |s| s,
                    .record, .list, .set, .map, .optional, .bytes, .enum_value, .regex, .uint_list => unreachable,
                    .null => "null",
                };
            }
            return std.fmt.allocPrint(self.arena, "[{s}]", .{try std.mem.join(self.arena, ", ", items)});
        }
        if (expression.kind == .string and ty == .path) return expression.kind.string;
        if (expression.kind == .path) return expression.kind.path;
        if (self.facts.cli_constants.get(expression.id)) |value| return switch (value) {
            .int => |n| try std.fmt.allocPrint(self.arena, "{d}", .{n}),
            .float => |n| try std.fmt.allocPrint(self.arena, "{d}", .{n}),
            .uint => |n| try std.fmt.allocPrint(self.arena, "{d}", .{n}),
            .duration => |n| try std.fmt.allocPrint(self.arena, "{d}ms", .{n}),
            .boolean => |b| if (b) "true" else "false",
            .str => |s| if (ty == .path) s else try self.cliString(s),
            .path => |s| s,
            .uint_list => |numbers| blk: {
                const items = try self.arena.alloc([]const u8, numbers.values.len);
                for (numbers.values, items) |item, *out| out.* = try std.fmt.allocPrint(self.arena, "{d}", .{item});
                break :blk try std.fmt.allocPrint(self.arena, "[{s}]", .{try std.mem.join(self.arena, ", ", items)});
            },
            .list => |values| blk: {
                const items = try self.arena.alloc([]const u8, values.values.len);
                for (values.values, items) |item, *out| out.* = switch (item) {
                    .int => |n| try std.fmt.allocPrint(self.arena, "{d}", .{n}),
                    .float => |n| try std.fmt.allocPrint(self.arena, "{d}", .{n}),
                    .uint, .duration => |n| try std.fmt.allocPrint(self.arena, "{d}", .{n}),
                    .boolean => |b| if (b) "true" else "false",
                    .str, .path => |s| s,
                    else => unreachable,
                };
                break :blk try std.fmt.allocPrint(self.arena, "[{s}]", .{try std.mem.join(self.arena, ", ", items)});
            },
            .record, .set, .map, .optional, .bytes, .enum_value, .regex => unreachable,
            .null => "null",
        };
        return self.source.slice(expression.span);
    }

    fn cliString(self: *Lowerer, text: []const u8) Error![]const u8 {
        var result: std.ArrayList(u8) = .empty;
        try result.append(self.arena, '"');
        for (text) |c| switch (c) {
            '"' => try result.appendSlice(self.arena, "\\\""),
            '\\' => try result.appendSlice(self.arena, "\\\\"),
            '\n' => try result.appendSlice(self.arena, "\\n"),
            '\r' => try result.appendSlice(self.arena, "\\r"),
            '\t' => try result.appendSlice(self.arena, "\\t"),
            else => try result.append(self.arena, c),
        };
        try result.append(self.arena, '"');
        return result.toOwnedSlice(self.arena);
    }

    /// The `##` comment above the entry point at `at`, or null without one.
    /// Ordinary comment lines may stand between the two.
    fn cliDescription(self: *Lowerer, at: u32) Error!?[]const u8 {
        const text = self.source.text;
        var start: usize = at;
        while (start > 0 and text[start - 1] != '\n') : (start -= 1) {}
        var first = start;
        var end = start;
        while (first > 0) {
            var line_start = first - 1;
            while (line_start > 0 and text[line_start - 1] != '\n') : (line_start -= 1) {}
            const line = std.mem.trimStart(u8, text[line_start .. first - 1], " \t");
            const plain = first == end and std.mem.startsWith(u8, line, "#") and !std.mem.startsWith(u8, line, "##");
            if (!plain and (!std.mem.startsWith(u8, line, "##") or std.mem.startsWith(u8, line, "##!"))) break;
            first = line_start;
            if (plain) end = line_start;
        }
        if (first == end) return null;
        const description = try self.docText(text[first .. end - 1]);
        return description;
    }

    /// The `##!` comment that opens the entry file, without its markers.
    fn cliModuleDescription(self: *Lowerer) Error![]const u8 {
        const text = self.source.text;
        var first: usize = 0;
        var end: usize = 0;
        while (end < text.len) {
            const newline = std.mem.indexOfScalarPos(u8, text, end, '\n') orelse text.len;
            const line = std.mem.trim(u8, text[end..newline], " \t\r");
            const blank = line.len == 0 and first == end;
            if (!blank and !std.mem.startsWith(u8, line, "##!")) break;
            end = @min(newline + 1, text.len);
            if (blank) first = end;
        }
        if (first == end) return "";
        return self.docText(std.mem.trimEnd(u8, text[first..end], "\r\n"));
    }

    fn docText(self: *Lowerer, comment: []const u8) Error![]const u8 {
        var lines = std.mem.splitScalar(u8, comment, '\n');
        var result: std.ArrayList(u8) = .empty;
        var first = true;
        while (lines.next()) |line| {
            if (!first) try result.append(self.arena, '\n');
            first = false;
            const marked = std.mem.trimStart(u8, std.mem.trimEnd(u8, line, "\r"), " \t");
            const body = std.mem.trimStart(u8, std.mem.trimStart(u8, marked, "#"), "!");
            try result.appendSlice(self.arena, std.mem.trimStart(u8, body, " \t"));
        }
        return result.toOwnedSlice(self.arena);
    }

    /// Calls `proc main` with the script arguments after the top-level
    /// statements. An `Int` it returns is the exit status.
    fn callMain(self: *Lowerer, main: check.Main) Error!void {
        const info = self.facts.funcs[main.func];
        if (info.decl.cli) {
            var entry_index: u32 = 0;
            for (self.facts.funcs, 0..) |entry, fi| {
                if (entry.module != info.module or !entry.decl.cli) continue;
                const selected = try self.temp(.bool);
                try self.emit(.{ .op = .cli_selected, .a = selected, .b = entry_index });
                const branch = self.here();
                try self.emit(.{ .op = .branch, .a = selected });
                self.body.items[branch].b = self.here();
                try self.callCli(.{ .func = @intCast(fi), .status_span = main.status_span }, self.cli_entries.items[entry_index].params.start);
                self.body.items[branch].c = self.here();
                entry_index += 1;
            }
            try self.emit(.{ .op = .halt, .a = ir.none });
            return self.finish("<script>", .entry, 0, .unit);
        }
        const target = main.instance orelse self.facts.function_instances[main.func];
        const instance = self.facts.instances.items[target];
        const args = try self.read(.{ .global = check.args_global }, .{ .start = 0, .end = 0 });
        const operands = try self.mainArguments(info.decl, instance.params, args, main.status_span, false);
        const ret = irType(instance.ret);
        const dst = if (ret == .unit) ir.none else try self.temp(ret);
        try self.emit(.{ .op = .call, .a = dst, .b = target + 1, .c = try self.list(operands), .span = try self.span(.{ .start = 0, .end = 0 }) });
        if (self.facts.table.desc(ret) == .result or self.facts.table.desc(ret) == .typed_result) try self.emit(.{ .op = .result_propagate, .a = dst, .span = try self.spanPair(.{ .start = 0, .end = 0 }, .{ .start = 0, .end = 0 }) });
        if (ret == .int) {
            try self.emit(.{ .op = .halt, .a = dst, .span = try self.span(main.status_span) });
        } else {
            try self.emit(.{ .op = .halt, .a = ir.none });
        }
        try self.finish("<script>", .entry, 0, .unit);
    }

    fn mainArguments(self: *Lowerer, decl: *const ast.Func, params: []const check.Type, args: u32, status_span: Span, direct_call: bool) Error![]const u32 {
        const has_rest = decl.params.len != 0 and decl.params[decl.params.len - 1].rest;
        const fixed = params.len - @intFromBool(has_rest);
        var required: usize = 0;
        for (decl.params[0..fixed]) |param| if (param.default == null) {
            required += 1;
        };
        // Compact dispatch rejects excess script arguments before evaluating defaults.
        const bindable = for (decl.params[0..fixed], 0..) |param, i| {
            if (!direct_call and check.defaultOnlyMainParam(param, params[i], self.facts.table.view())) break i;
        } else fixed;
        const mode: u32 = if (direct_call)
            ir.main_call_arity | (if (has_rest) ir.main_rest_arity else @as(u32, 0)) | @as(u32, @intCast(fixed))
        else if (bindable < fixed)
            @intCast(bindable + 2)
        else if (has_rest) 1 else if (required != fixed) @intCast(fixed + 2) else 0;
        try self.emit(.{ .op = .main_arity, .a = args, .b = @intCast(required), .c = mode, .span = try self.span(status_span) });
        const source_item = self.facts.table.item(self.slots.items[args]);
        const incompatible = source_item != .str and !(has_rest and fixed == 0 and source_item == self.facts.table.item(params[fixed]));
        var operands: std.ArrayList(u32) = .empty;
        for (0..fixed) |i| {
            if (i >= bindable) {
                const item = try self.temp(irType(params[i]));
                try self.copyInto(item, try self.expr(decl.params[i].default.?));
                try operands.append(self.arena, item);
                continue;
            }
            const index = try self.temp(.int);
            try self.ints.append(self.arena, @intCast(i));
            try self.emit(.{ .op = .const_int, .a = index, .b = @intCast(self.ints.items.len - 1) });
            const item = try self.temp(irType(params[i]));
            if (decl.params[i].default) |default| {
                const count = try self.temp(.int);
                const present = try self.temp(.bool);
                try self.emit(.{ .op = .list_len, .a = count, .b = args });
                try self.emit(.{ .op = .lt, .a = present, .b = index, .c = count });
                const branch = self.here();
                try self.emit(.{ .op = .branch, .a = present });
                self.body.items[branch].b = self.here();
                try self.mainArgument(item, args, index, source_item, decl.span, status_span, direct_call);
                const skip = self.here();
                try self.emit(.{ .op = .jump });
                self.body.items[branch].c = self.here();
                try self.copyInto(item, try self.expr(default));
                self.patchTarget(skip, self.here());
            } else {
                try self.mainArgument(item, args, index, source_item, decl.span, status_span, direct_call);
            }
            try operands.append(self.arena, item);
        }
        if (has_rest) {
            const tail = try self.temp(irType(params[fixed]));
            if (incompatible) try self.emit(.{ .op = .main_list_str, .a = tail, .b = args, .c = @intCast(fixed), .span = try self.span(status_span) }) else try self.emit(.{ .op = .list_tail, .a = tail, .b = args, .c = @intCast(fixed) });
            try operands.append(self.arena, tail);
        }
        return operands.items;
    }

    fn mainArgument(self: *Lowerer, dest: u32, args: u32, index: u32, source_item: ir.Type, decl_span: Span, status_span: Span, direct_call: bool) Error!void {
        const ty = self.slots.items[dest];
        const input = if (source_item == ty) dest else try self.temp(source_item);
        try self.emit(.{ .op = .list_get, .a = input, .b = args, .c = index, .span = try self.span(decl_span) });
        if (input == dest) return;
        const implicit_rel_path = !direct_call and self.facts.table.view().present(ty) == .rel_path;
        try self.emit(.{
            .op = .main_cast_arg,
            .a = dest,
            .b = input,
            .c = @intFromEnum(ty),
            .d = if (implicit_rel_path) try self.span(decl_span) else ir.none,
            .span = try self.span(status_span),
        });
    }

    fn callCli(self: *Lowerer, main: check.Main, offset: u32) Error!void {
        const info = self.facts.funcs[main.func];
        var values: std.ArrayList(u32) = .empty;
        for (info.decl.params, info.params, 0..) |param, ty, index| {
            const value = try self.temp(irType(ty));
            try self.emit(.{ .op = .cli_value, .a = value, .b = offset + @as(u32, @intCast(index)) });
            if (param.default) |default| {
                if (self.facts.cli_constant_lists.contains(default.id)) {
                    const base = try self.expr(default);
                    const combined = try self.temp(irType(ty));
                    try self.emit(.{ .op = .list_concat, .a = combined, .b = base, .c = value });
                    try values.append(self.arena, combined);
                    continue;
                }
                const present = try self.temp(.bool);
                try self.emit(.{ .op = .cli_present, .a = present, .b = offset + @as(u32, @intCast(index)) });
                const branch = self.here();
                try self.emit(.{ .op = .branch, .a = present });
                self.body.items[branch].b = self.here();
                const skip = self.here();
                try self.emit(.{ .op = .jump });
                self.body.items[branch].c = self.here();
                var fallback = try self.expr(default);
                if (ty == .uint and self.slots.items[fallback] == .int) {
                    const converted = try self.temp(.uint);
                    try self.emit(.{ .op = .require_uint, .a = converted, .b = fallback, .c = 1, .span = try self.span(default.span) });
                    fallback = converted;
                }
                try self.copyInto(value, fallback);
                self.patchTarget(skip, self.here());
            }
            try values.append(self.arena, value);
        }
        for (values.items, 0..) |value, index| if (info.cli_parameters[index].minimum != null) {
            try self.emit(.{ .op = .cli_validate, .a = value, .b = offset + @as(u32, @intCast(index)) });
        };
        const ret = irType(info.ret);
        const dst = if (ret == .unit) ir.none else try self.temp(ret);
        try self.emit(.{ .op = .call, .a = dst, .b = self.facts.function_instances[main.func] + 1, .c = try self.list(values.items), .span = try self.span(.{ .start = 0, .end = 0 }) });
        if (self.facts.table.desc(ret) == .result or self.facts.table.desc(ret) == .typed_result) try self.emit(.{ .op = .result_propagate, .a = dst, .span = try self.spanPair(.{ .start = 0, .end = 0 }, .{ .start = 0, .end = 0 }) });
        try self.emit(.{ .op = .halt, .a = if (ret == .int) dst else ir.none, .span = try self.span(main.status_span) });
    }

    fn lowerExportedValue(self: *Lowerer, name: []const u8, ref: check.Ref, ty: check.Type, at: Span) Error!u32 {
        try self.begin(&.{});
        const value = try self.read(ref, at);
        try self.emit(.{ .op = .ret, .a = value });
        const index: u32 = @intCast(self.functions.items.len);
        try self.finish(name, .pure, 0, irType(ty));
        return index;
    }

    /// A dynamic module export that calls function `index` under `name`.
    fn callableExport(self: *Lowerer, name: []const u8, index: u32, captures: *std.ArrayList(u32)) Error!ir.ModuleExport {
        const info = self.facts.funcs[index];
        if (info.scheme != null or info.decl.kind == .stream) return .{ .name = name, .kind = .unsupported, .function = null };
        const names = try self.arena.alloc([]const u8, info.decl.params.len);
        const defaults = try self.arena.alloc(bool, info.decl.params.len);
        const thunks = try self.arena.alloc(u32, info.decl.params.len);
        const rests = try self.arena.alloc(bool, info.decl.params.len);
        for (info.decl.params, info.params, names, defaults, thunks, rests) |param, ty, *parameter_name, *default, *thunk, *rest| {
            parameter_name.* = param.name;
            default.* = param.default != null;
            thunk.* = if (param.default) |value| blk: {
                const function = try self.lowerDefault(info, value, ty);
                try captureGlobals(self.arena, &self.functions.items[function], captures, info.captures.items, self.default_captures.items);
                break :blk function;
            } else ir.none;
            rest.* = param.rest;
        }
        var effects = info.inferred_callable_effects;
        if (info.decl.effects) |declared| {
            var bits: u8 = 0;
            for (declared) |effect| bits |= @as(u8, 1) << @intCast(@intFromEnum(effect));
            effects = bits;
        }
        return .{ .name = name, .kind = .callable, .function = self.facts.function_instances[index] + 1, .parameter_names = names, .parameter_defaults = defaults, .parameter_thunks = thunks, .parameter_rest = rests, .effects = effects, .field_defaults = info.field_defaults, .schemas = info.schemas };
    }

    fn lowerDefault(self: *Lowerer, info: check.FuncInfo, value: *const ast.Expr, ty: check.Type) Error!u32 {
        self.instance = null;
        try self.begin(&.{});
        self.current_return = irType(ty);
        const saved_items = self.default_items;
        defer self.default_items = saved_items;
        try self.beginDefaultItems(value);
        var result = try self.expr(value);
        result = try self.returnUint(result, value.span);
        try self.emit(.{ .op = .ret, .a = result });
        const index: u32 = @intCast(self.functions.items.len);
        try self.finish(info.name, if (info.decl.kind == .pure) .pure else .proc, 0, irType(ty));
        return index;
    }

    /// Gives `function` the globals it needs initialized when it is called,
    /// then those that only the defaults it evaluates read.
    fn captureGlobals(arena: std.mem.Allocator, function: *ir.Function, captures: *std.ArrayList(u32), required: []const u32, defaults: []const u32) error{OutOfMemory}!void {
        const start = captures.items.len;
        try captures.appendSlice(arena, required);
        for (defaults) |g| if (std.mem.indexOfScalar(u32, captures.items[start..], g) == null) {
            try captures.append(arena, g);
            function.late_captures += 1;
        };
        function.captures = .{ .start = @intCast(start), .len = @intCast(captures.items.len - start) };
    }

    fn lowerDefaultFrame(self: *Lowerer, value: *const ast.Expr, ty: ir.Type, owner: ?u32, captures: *std.ArrayList(u32)) Error!u32 {
        self.instance = if (owner) |index| &self.facts.instances.items[index] else null;
        defer self.instance = null;
        try self.begin(if (self.instance) |instance| instance.locals else &.{});
        self.current_return = ty;
        var frame_globals: std.ArrayList(u32) = .empty;
        self.frame_captures = &frame_globals;
        defer self.frame_captures = null;
        const result = try self.expr(value);
        try self.emit(.{ .op = .ret, .a = result });
        const index: u32 = @intCast(self.functions.items.len);
        try self.finish("<default>", .pure, 0, ty);
        self.functions.items[index].captures = .{ .start = @intCast(captures.items.len), .len = @intCast(frame_globals.items.len) };
        try captures.appendSlice(self.arena, frame_globals.items);
        return index;
    }

    fn lowerCallEntrypoints(self: *Lowerer, index: u32, captures: *std.ArrayList(u32)) Error!void {
        const function = index + 1;
        if (self.functions.items[function].call_entrypoints != null) return;
        const instance = &self.facts.instances.items[index];
        const info = self.facts.funcs[instance.func];
        var first_default = info.decl.params.len;
        while (first_default > 0 and info.decl.params[first_default - 1].default != null) first_default -= 1;
        const entrypoints = try self.arena.alloc(u32, info.decl.params.len - first_default + 1);
        for (entrypoints[0 .. entrypoints.len - 1], first_default..) |*entrypoint, arity| {
            self.instance = instance;
            defer self.instance = null;
            self.current_return = irType(instance.ret);
            try self.begin(instance.params[0..arity]);
            const destination = if (instance.ret == .unit) ir.none else try self.temp(irType(instance.ret));
            const call_site = info.decl.name_span;
            var default_return: DefaultReturn = .{ .result = destination, .ret = instance.ret, .owner = index, .call_span = call_site, .cleanup_depth = self.cleanup_depth };
            self.pending_default_return = &default_return;
            defer self.pending_default_return = null;
            const plan = try self.arena.alloc(check.ArgSource, instance.params.len);
            const args = try self.arena.alloc(u32, instance.params.len);
            for (args[0..arity], plan[0..arity], 0..) |*arg, *source, i| {
                arg.* = @intCast(i);
                source.* = .{ .positional = @intCast(i) };
            }
            for (info.decl.params[arity..], plan[arity..]) |parameter, *source| source.* = .{ .default = parameter.default.? };
            const where = try self.span(call_site);
            @memcpy(args[arity..], try self.argumentsWithMode(&.{}, &.{}, plan[arity..], .{ .call = .{
                .callee = instance.*,
                .span = where,
                .use_caller_span = true,
            } }));
            const checked = try self.materializeCallArguments(args, instance.*, where, plan);
            try self.emit(.{ .op = .call, .a = destination, .b = function, .c = try self.list(checked), .span = where });
            for (default_return.exits.items) |exit| self.patchTarget(exit, self.here());
            try self.emit(.{ .op = .ret, .a = destination });
            entrypoint.* = @intCast(self.functions.items.len);
            try self.finish(info.name, if (info.decl.kind == .proc) .proc else .pure, @intCast(arity), irType(instance.ret));
            try captureGlobals(self.arena, &self.functions.items[entrypoint.*], captures, info.captures.items, self.default_captures.items);
        }
        entrypoints[entrypoints.len - 1] = function;
        const start = try self.list(entrypoints);
        self.functions.items[function].call_entrypoints = .{ .start = start + 1, .len = @intCast(entrypoints.len) };
    }

    fn lowerFunc(self: *Lowerer, info: check.FuncInfo, instance: *const check.Instance) Error!void {
        self.instance = instance;
        defer self.instance = null;
        try self.begin(instance.locals);
        if (info.decl.kind != .stream and info.decl.signal == null) {
            try self.sourceSite(0, info.decl.span, .procedure);
            if (self.childRecorder()) |child|
                try child.definition(self.arena, .{ .function = @intCast(self.functions.items.len), .span = info.decl.span });
        }
        const returned = self.facts.table.desc(instance.ret);
        const returned_item: ir.Type = switch (returned) {
            .result => |item| item,
            .typed_result => |typed| typed.item,
            else => .unit,
        };
        const owns_stream = self.facts.table.desc(returned_item) == .stream or for (instance.locals) |ty| {
            if (self.holdsStream(ty)) break true;
        } else false;
        if (owns_stream) {
            try self.emit(.{ .op = .scope_enter, .c = ir.frame_scope, .span = try self.span(info.decl.body.span) });
            self.cleanup_depth += 1;
        }
        const ret = irType(instance.ret);
        self.current_return = if (info.decl.kind == .stream) .unit else ret;
        const stream_defaults = info.decl.kind == .stream;
        const ordinary_defaults = self.ownsCallDefaults(info, instance.*);
        const runtime_defaults = if (stream_defaults or ordinary_defaults)
            try self.lowerParameterDefaults(info, instance, ordinary_defaults)
        else &.{};
        if (ordinary_defaults) try self.emit(.{ .op = .call_defaults_ready });
        const return_item: ?ir.Type = switch (self.facts.table.desc(self.current_return)) {
            .result => |item| item,
            .typed_result => |result| result.item,
            else => null,
        };
        const stmts = info.decl.body.stmts;
        // A body that owes only a unit ends with a statement.
        const end: u32 = if (return_item == .unit) ir.body_end else 0;
        if (stmts.len != 0 and self.owesUnit(self.current_return)) try self.markTail(stmts[stmts.len - 1], .statement);
        for (stmts, 0..) |s, i| {
            const completion: ?*const ast.Expr = switch (s.kind) {
                .expr => |value| value,
                .let => |binding| binding.value,
                else => null,
            };
            if (completion) |initializer| {
                const value = initializer.materializedSource();
                if (self.facts.map_pipelines.get(value.id)) |pipeline| {
                    if (pipeline.mode == .complete) {
                        const source = try self.expr(value.kind.pipeline.iterable);
                        try self.completeMap(value, source, pipeline.item);
                        break;
                    }
                }
            }
            const last = i + 1 == stmts.len;
            // The value that a body ends with is a statement to XSH.
            if (last and i != 0 and self.current_return != .unit) try self.lookForStop();
            if (last and self.current_return != .unit) if (self.facts.result_match_value_forms.get(s)) |expression| {
                var slot = try self.expr(expression);
                slot = try self.returnedSuccess(slot, ret, s.span);
                if (return_item != null and !self.canReturnAs(slot, ret)) {
                    const result = try self.temp(ret);
                    try self.emit(.{ .op = .result_ok, .a = result, .b = slot });
                    slot = result;
                }
                try self.emit(.{ .op = .ret, .a = try self.unitData(slot), .b = end });
                break;
            };
            if (last and self.current_return != .unit and s.kind == .expr) {
                if (return_item == .unit and s.kind.expr.kind == .run_capture) {
                    try self.stmt(s);
                    break;
                }
                if (check.withExpressionDiverges(s.kind.expr)) {
                    _ = try self.expr(s.kind.expr);
                    break;
                }
                try self.sourceSite(self.here(), s.span, .statement);
                var slot, const completion_span = try self.functionTailExpression(s.kind.expr);
                slot = try self.returnedSuccess(slot, ret, s.kind.expr.span);
                if (return_item != null and !self.canReturnAs(slot, ret)) {
                    const result = try self.temp(ret);
                    try self.emit(.{ .op = .result_ok, .a = result, .b = slot });
                    try self.emit(.{ .op = .ret, .a = result, .b = end });
                    break;
                }
                slot = try self.returnUint(try self.unitData(slot), s.kind.expr.span);
                try self.emit(.{ .op = .ret, .a = slot, .b = end, .span = completion_span });
                break;
            }
            if (last and self.facts.with_results.contains(s)) {
                const value = try self.withScope(s);
                try self.emit(.{ .op = .ret, .a = value, .b = end });
                break;
            }
            if (last and self.facts.result_env_scopes.get(s) != null) {
                const slot = try self.envScopeResult(s);
                try self.emit(.{ .op = .ret, .a = try self.unitData(slot), .b = end });
                break;
            }
            if (last and self.current_return != .unit and self.facts.value_env_scopes.contains(s)) {
                var slot = try self.envScopeValue(s);
                slot = try self.returnedSuccess(slot, ret, s.span);
                if (return_item != null and !self.canReturnAs(slot, ret)) {
                    const result = try self.temp(ret);
                    try self.emit(.{ .op = .result_ok, .a = result, .b = slot });
                    slot = result;
                }
                try self.emit(.{ .op = .ret, .a = try self.unitData(slot), .b = end });
                break;
            }
            if (last and self.current_return != .unit and self.facts.value_ifs.contains(s)) {
                if (return_item != null) {
                    _ = try self.ifValueIn(s, .{ .outer = &.{}, .span = s.span });
                    break;
                }
                var slot = try self.ifValue(s);
                slot = try self.returnedSuccess(slot, ret, s.span);
                if (return_item != null and !self.canReturnAs(slot, ret)) {
                    const result = try self.temp(ret);
                    try self.emit(.{ .op = .result_ok, .a = result, .b = slot });
                    slot = result;
                }
                slot = try self.returnUint(try self.unitData(slot), s.span);
                try self.emit(.{ .op = .ret, .a = slot, .b = end });
                break;
            }
            if (check.exitingSelection(self.facts, s)) |selection| {
                const receiver = try self.expr(selection.target);
                _ = try self.beginGuardedSelection(receiver, self.typeOf(s.kind.let.value), selection.target.span);
                if (selection.prior) |prior| _ = try self.expr(prior);
                try self.block(selection.exit);
                break;
            }
            try self.stmt(s);
            if (statementReturns(s) or self.facts.first_item_returns.contains(s)) break;
        } else {
            if (self.current_return == .unit) {
                try self.emit(.{ .op = .ret, .a = ir.none, .b = ir.body_end });
            } else if (return_item == .unit) {
                const result = try self.temp(ret);
                try self.emit(.{ .op = .result_ok, .a = result, .b = ir.none });
                try self.emit(.{ .op = .ret, .a = result, .b = ir.body_end });
            } else if (stmts.len != 0 and stmts[stmts.len - 1].kind == .command and (ret == .any or return_item == .any)) {
                const unit = try self.temp(.any);
                try self.emit(.{ .op = .const_unit, .a = unit });
                if (return_item == .any) {
                    const result = try self.temp(ret);
                    try self.emit(.{ .op = .result_ok, .a = result, .b = unit });
                    try self.emit(.{ .op = .ret, .a = result, .b = ir.body_end });
                } else try self.emit(.{ .op = .ret, .a = unit, .b = ir.body_end });
            }
        }
        if (info.decl.kind == .stream or self.body.items.len == 0 or !ir.isTerminator(self.body.items[self.body.items.len - 1].op)) {
            if (return_item == .unit) {
                const result = try self.temp(ret);
                try self.emit(.{ .op = .result_ok, .a = result, .b = ir.none });
                try self.emit(.{ .op = .ret, .a = result, .b = ir.body_end });
            } else try self.emit(.{ .op = .ret, .a = ir.none, .b = ir.body_end });
        }
        const kind: ir.FuncKind = switch (info.decl.kind) {
            .pure => .pure,
            .proc => .proc,
            .stream => .stream,
            .@"test" => .@"test",
        };
        try self.finish(info.name, kind, @intCast(instance.params.len), ret);
        const function = &self.functions.items[self.functions.items.len - 1];
        const return_type = self.facts.table.desc(ret);
        function.explicit_plain_return = kind == .proc and info.decl.ret != null and return_type != .result and return_type != .typed_result;
        function.runtime_defaults = runtime_defaults;
        const names = try self.arena.alloc([]const u8, info.decl.params.len);
        for (info.decl.params, names) |param, *name| name.* = param.name;
        for (instance.params) |ty| if (self.facts.table.desc(ty) == .bounded) {
            const annotations = try self.arena.alloc(?[]const u8, instance.params.len);
            for (info.decl.params, instance.params, annotations) |param, t, *annotation|
                annotation.* = if (param.ty != null and self.facts.table.desc(t) == .bounded) param.ty.?.name else null;
            function.parameter_type_names = annotations;
            break;
        };
        function.callable_names = names;
        function.callable_effects = info.inferred_callable_effects;
        if (info.decl.kind == .pure or info.decl.effects != null) {
            var effects: u8 = 0;
            if (info.decl.effects) |items| for (items) |item| {
                effects |= @as(u8, 1) << @intFromEnum(item);
            };
            function.callable_effects = effects;
        }
    }

    /// Move all runtime omissions together, never one initializer past another.
    /// Generic, recursive, or unsupported initializers stay on the existing ABI.
    /// Explicitly limited to expressions whose lowering cannot introduce a
    /// recursive call-default dependency. Dynamic callers still supply all slots.
    fn ownsCallDefaults(self: *const Lowerer, info: check.FuncInfo, instance: check.Instance) bool {
        if ((info.decl.kind != .pure and info.decl.kind != .proc) or info.scheme != null or
            info.decl.cli or info.decl.signal != null or info.recursive_default_member) return false;
        var has_propagation = false;
        for (info.decl.params) |param| {
            const value = param.default orelse continue;
            // Prepared UInt defaults retain their pre-entry call-site guards.
            if (self.preparedUnsignedDefault(instance, value) != null) return false;
            if (!self.calleeDefaultExpr(value, 32, &has_propagation)) return false;
        }
        return has_propagation;
    }

    fn calleeDefaultExpr(self: *const Lowerer, value: *const ast.Expr, depth: u32, propagates: *bool) bool {
        if (depth == 0) return false;
        const next = depth - 1;
        switch (value.kind) {
            .int, .uint, .float, .duration, .string, .path, .bytes, .boolean, .null => return true,
            .name => return switch (self.facts.refs[value.id]) {
                .global, .constant, .local => true,
                else => false,
            },
            .paren => |inner| return self.calleeDefaultExpr(inner, next, propagates),
            .@"try" => |inner| {
                propagates.* = true;
                return self.calleeDefaultExpr(inner, next, propagates);
            },
            .unary => |unary| return self.calleeDefaultExpr(unary.operand, next, propagates),
            .binary => |operation| return self.calleeDefaultExpr(operation.lhs, next, propagates) and self.calleeDefaultExpr(operation.rhs, next, propagates),
            .list => |items| {
                for (items) |item| if (!self.calleeDefaultExpr(item, next, propagates)) return false;
                return true;
            },
            .method => |method| {
                switch (self.facts.builtins[value.id]) {
                    .list_get, .str_parse_int, .str_parse_uint => {},
                    else => return false,
                }
                if (!self.calleeDefaultExpr(method.receiver, next, propagates)) return false;
                for (method.args) |arg| if (!self.calleeDefaultExpr(arg, next, propagates)) return false;
                for (method.named) |arg| if (!self.calleeDefaultExpr(arg.value, next, propagates)) return false;
                return true;
            },
            else => return false,
        }
    }

    fn lowerParameterDefaults(self: *Lowerer, info: check.FuncInfo, instance: *const check.Instance, ordinary: bool) Error![]const bool {
        self.collecting_prologue_captures = ordinary;
        defer self.collecting_prologue_captures = false;
        var defaults: []bool = &.{};
        for (info.decl.params, 0..) |param, i| {
            const value = param.default orelse continue;
            if (self.preparedUnsignedDefault(instance.*, value) != null) continue;
            if (defaults.len == 0) {
                defaults = try self.arena.alloc(bool, info.decl.params.len);
                @memset(defaults, false);
            }
            defaults[i] = true;
            const branch = self.here();
            const slot: u32 = @intCast(i);
            try self.emit(.{ .op = .stream_default, .a = slot, .c = branch + 1 });
            const result = try self.expr(value);
            if (instance.params[i] == .unit) {
                try self.emit(.{ .op = .const_unit, .a = slot });
            } else {
                const converted = try self.materializeCallArgument(result, instance.*, i, try self.span(value.span), .parameter_default);
                try self.copyInto(slot, converted);
            }
            self.body.items[branch].b = self.here();
        }
        return defaults;
    }

    fn completeMap(self: *Lowerer, expression: *const ast.Expr, source: u32, item: u32) Error!void {
        const pipeline = expression.kind.pipeline;
        const first = try self.constInt(0);
        try self.emit(.{ .op = .list_get, .a = item, .b = source, .c = first, .span = try self.span(pipeline.iterable.span) });
        try self.block(pipeline.body);
    }

    fn rangeStride(self: *Lowerer, range: check.ForRange, cursor: u32, limit: u32, where: u32) Error!u32 {
        if (range.start) |start| try self.copyInto(cursor, try self.expr(start));
        try self.copyInto(limit, try self.expr(range.end));
        try self.emit(.{ .op = .range_bounds, .b = cursor, .c = limit, .span = where });
        const stride = try self.constInt(1);
        const descending = try self.temp(.bool);
        try self.emit(.{ .op = .lt, .a = descending, .b = limit, .c = cursor });
        const direction = self.here();
        try self.emit(.{ .op = .branch, .a = descending, .b = direction + 1 });
        try self.emit(.{ .op = .neg, .a = stride, .b = stride, .span = where });
        self.body.items[direction].c = self.here();
        return stride;
    }

    fn serialStage(stage: anytype) bool {
        return stage.suffix == .none and (stage.stage.transformsItems() or stage.stage == .tee);
    }

    fn pipelineLimit(self: *Lowerer, produced: u32, limit: u32) Error!u32 {
        const more = try self.temp(.bool);
        try self.emit(.{ .op = .lt, .a = more, .b = produced, .c = limit });
        const branch = self.here();
        try self.emit(.{ .op = .branch, .a = more, .b = branch + 1 });
        return branch;
    }

    fn absolutePc(self: *Lowerer) u32 {
        return @intCast(self.code.items.len + self.body.items.len);
    }

    fn beginStage(self: *Lowerer, kind: ir.TraceStage.Kind, at: u32, list_slot: u32) Error!usize {
        const index = self.trace_stages.items.len;
        try self.trace_stages.append(self.arena, .{ .kind = kind, .span = at, .list = list_slot, .start = self.absolutePc(), .end = ir.none });
        return index;
    }

    /// Traces a count of `input` as its own stage, unless the pipeline that
    /// makes the input already traces it among its own.
    fn beginCount(self: *Lowerer, input: *const ast.Expr, at: Span) Error!?usize {
        if (self.trace_terminal) |terminal| if (terminal.input == input and terminal.traced) return null;
        const stage = try self.beginStage(.count, try self.span(at), ir.none);
        return stage;
    }

    fn endStage(self: *Lowerer, stage: ?usize) void {
        if (stage) |index| self.trace_stages.items[index].end = self.absolutePc();
    }

    /// Whether a loop over `expression` can run its body once per produced item
    /// instead of after every stage has finished.
    fn producesPerItem(self: *Lowerer, expression: *const ast.Expr) bool {
        var node = expression;
        if (node.kind == .take_stream) {
            node = node.kind.take_stream.source;
            if (node.kind != .shape_pipeline) return false;
        }
        const shaped = node.kind == .shape_pipeline;
        if (shaped) {
            const shape = node.kind.shape_pipeline;
            if (shape.operator != .drop and shape.operator != .enumerate) return false;
            node = shape.source;
        }
        if (node.kind != .pipeline) return false;
        const pipeline = node.kind.pipeline;
        const limited = !shaped and pipeline.suffix == .take and (pipeline.stage.transformsItems() or pipeline.stage == .tee);
        return (serialStage(pipeline) or limited) and self.facts.map_pipelines.get(node.id).?.mode == .produce;
    }

    /// Whether every stage of the pipeline `expression` passes items on one at a time.
    fn passesItems(expression: *const ast.Expr) bool {
        var node = expression;
        while (true) node = switch (node.kind) {
            .pipeline => |stage| if (serialStage(stage)) stage.iterable else return false,
            .shape_pipeline => |shape| if (shape.operator == .drop or shape.operator == .enumerate) shape.source else return false,
            .collect_stream, .take_stream, .aggregate_pipeline, .sort_pipeline, .count_pipeline, .key_pipeline => return false,
            .parallel_pipeline, .fold_pipeline, .reduce_by, .table_print, .buffer_adapter => return false,
            else => return true,
        };
    }

    fn listPipeline(self: *Lowerer, expression: *const ast.Expr, consumer: ?*const ast.Stmt) Error!u32 {
        const unlimited = if (expression.kind == .take_stream) expression.kind.take_stream.source else expression;
        const shaped = if (unlimited.kind == .shape_pipeline) unlimited.kind.shape_pipeline else null;
        const last = if (shaped) |shape| shape.source else expression;
        const pipeline = last.kind.pipeline;
        const take_count = if (expression.kind == .take_stream) expression.kind.take_stream.limit else if (pipeline.suffix == .take) pipeline.suffix.take else null;
        var stages: std.ArrayList(*const ast.Expr) = .empty;
        var first = last;
        try stages.append(self.arena, first);
        while (first.kind.pipeline.iterable.kind == .pipeline) {
            const predecessor = first.kind.pipeline.iterable;
            const stage = predecessor.kind.pipeline;
            if (!serialStage(stage)) break;
            first = predecessor;
            try stages.append(self.arena, first);
        }
        const input = first.kind.pipeline.iterable;
        const item = self.facts.map_pipelines.get(first.id).?.item;
        const direct = self.pipelineStream(first.id);
        var input_call = input;
        while (input_call.kind == .paren) input_call = input_call.kind.paren;
        const host_call = self.facts.host_calls.get(input_call.id);
        const files = host_call != null and self.facts.table.desc(self.typeOf(input_call)) == .result and @import("host.zig").streamCall(host_call.?);
        const host_stream = direct == null and !files and input.kind != .take_stream and self.facts.table.desc(self.typeOf(input)) == .stream;
        const streaming = direct != null or files or host_stream;
        const where = try self.span(input.span);
        if (streaming) {
            try self.emit(.{ .op = .scope_enter, .span = where });
            self.cleanup_depth += 1;
        }
        defer if (streaming) {
            self.cleanup_depth -= 1;
        };
        const leading = if (input.kind == .take_stream and !self.facts.bound_stream_collections.contains(input.id)) input.kind.take_stream else null;
        const range = if (leading == null and input_call.kind == .call) self.facts.range_collections.get(input.id) else null;
        const bounded = !streaming;
        const cursor = if (bounded) try self.constInt(0) else ir.none;
        const limit = if (bounded) try self.temp(.int) else ir.none;
        const stride = if (range) |bounds| try self.rangeStride(bounds, cursor, limit, where) else ir.none;
        const source_pc = self.here();
        const source = if (range != null) ir.none else if (direct) |stream| try self.openStream(stream, where) else if (files) blk: {
            const cursor_type = self.facts.table.desc(self.typeOf(input_call)).result;
            const slot = try self.hostMethod(input_call, host_call.?, cursor_type);
            break :blk try self.ownStream(slot, where, .stage);
        } else if (host_stream) blk: {
            const slot = try self.expr(input);
            break :blk try self.ownStream(slot, where, .stage);
        } else blk: {
            const input_list = if (leading) |take| take.source else input;
            break :blk try self.listSource(input_list, where);
        };
        const result_type = self.typeOf(expression);
        const result = if (pipeline.stage == .each or consumer != null) ir.none else try self.temp(result_type);
        const count_suffix = pipeline.suffix == .count;
        const stop_on = pipeline.stage.stopOn();
        if (stop_on) |value| {
            try self.emit(.{ .op = .const_bool, .a = result, .b = @intFromBool(!value) });
        } else if (count_suffix) {
            try self.copyInto(result, try self.constInt(0));
        } else if (result != ir.none) {
            try self.emit(.{ .op = .list_new, .a = result, .b = try self.list(&.{}) });
        }
        if (!streaming and range == null) {
            try self.emit(.{ .op = .list_len, .a = limit, .b = source });
            if (leading) |take| try self.capListLength(limit, take.limit);
        }
        const drop = if (shaped != null and shaped.?.operator == .drop) blk: {
            const amount = try self.temp(.int);
            try self.copyInto(amount, try self.expr(shaped.?.operator.drop));
            break :blk amount;
        } else ir.none;
        const dropped = if (drop != ir.none) try self.constInt(0) else ir.none;
        const numbers = shaped != null and shaped.?.operator == .enumerate;
        const produced = if (take_count != null or numbers) try self.constInt(0) else ir.none;
        const maps = for (stages.items) |node| {
            if (node.kind.pipeline.stage == .map or node.kind.pipeline.stage == .flat_map) break true;
        } else false;
        const counted = maps and (streaming or range != null);
        const reads = if (counted) try self.constInt(0) else if (maps) cursor else ir.none;
        const maximum = if (take_count) |count| blk: {
            const amount = try self.temp(.int);
            try self.copyInto(amount, try self.expr(count));
            break :blk amount;
        } else ir.none;
        const terminal = if (self.trace_terminal) |outer| if (outer.input == expression) outer else null else null;
        if (terminal != null) self.trace_terminal.?.traced = true;
        const collect = terminal != null and terminal.?.kind == .collect;
        const each = consumer != null and consumer.?.kind.@"for".pipeline;
        const trace_span = try self.span(if (terminal) |outer| outer.span else if (each) consumer.?.span else expression.span);
        const trace_base = self.trace_stages.items.len;
        var reverse = std.mem.reverseIterator(stages.items);
        while (reverse.next()) |node| {
            _ = try self.beginStage(switch (node.kind.pipeline.stage) {
                .map => .map, .flat_map => .flat_map, .where => .where, .each => .each,
                .tee => .tee, .any => .any, .all => .all,
            }, trace_span, ir.none);
        }
        if (take_count != null) _ = try self.beginStage(.take, trace_span, ir.none);
        if (count_suffix or (terminal != null and terminal.?.kind == .count)) _ = try self.beginStage(.count, trace_span, ir.none);
        if (each) _ = try self.beginStage(.each, trace_span, ir.none);
        if (collect and take_count == null) _ = try self.beginStage(.collect, trace_span, ir.none);
        if (collect and take_count != null) self.trace_stages.items[trace_base].collect_after = true;
        const trace_end = self.trace_stages.items.len;
        if (direct != null and shaped == null) {
            for (self.body.items[source_pc..], source_pc..) |inst, pc| {
                if (inst.op == .stream_open and inst.a == source)
                    self.trace_stages.items[trace_end - 1].producer = @intCast(self.code.items.len + pc);
            }
        }
        const empty = if (take_count != null) try self.pipelineLimit(produced, maximum) else ir.none;
        const next = if (direct) |stream| try self.temp(stream.next) else if (files or host_stream) try self.temp(self.facts.aggregate_stream_next.get(self.slots.items[source]).?) else ir.none;
        const top = self.here();
        const bound_branch = if (bounded) blk: {
            const more = try self.temp(.bool);
            try self.emit(.{ .op = if (range != null) .ne else .lt, .a = more, .b = cursor, .c = limit });
            const branch = self.here();
            try self.emit(.{ .op = .branch, .a = more, .b = branch + 1 });
            break :blk branch;
        } else ir.none;
        const stream_end = if (streaming) blk: {
            const step = try self.nextStreamValue(source, next, self.slots.items[item], where);
            try self.copyInto(item, step.item);
            break :blk step.end_branch;
        } else blk: {
            if (range != null) try self.copyInto(item, cursor) else try self.loopItem(item, source, cursor, where);
            break :blk ir.none;
        };
        const Skip = struct { branch: u32, depth: usize };
        const FlatLoop = struct { cursor: u32, top: u32, branch: u32 };
        var skipped: std.ArrayList(Skip) = .empty;
        var flat_loops: std.ArrayList(FlatLoop) = .empty;
        var decision: u32 = ir.none;
        var value = item;
        var index = stages.items.len;
        while (index != 0) {
            index -= 1;
            const node = stages.items[index];
            const trace_index = trace_base + stages.items.len - 1 - index;
            const item_pc = self.absolutePc();
            const binding = self.facts.map_pipelines.get(node.id).?.item;
            if (binding != value) try self.copyInto(binding, value);
            const body = node.kind.pipeline.body;
            const mapped = mapped: {
                if (node.kind.pipeline.stage == .flat_map and body.stmts.len == 1 and body.stmts[0].kind == .expr) {
                    const source_expr = body.stmts[0].kind.expr;
                    const nested_type = self.facts.table.desc(self.typeOf(source_expr));
                    if (nested_type == .stream) {
                        break :mapped (try self.collectHostStreamInput(source_expr, self.shapeListType(nested_type.stream), try self.span(source_expr.span))).?;
                    }
                }
                break :mapped try self.blockValue(body);
            };
            if (self.absolutePc() != item_pc) {
                self.trace_stages.items[trace_index].item = item_pc;
                self.trace_stages.items[trace_index].item_end = self.absolutePc();
                self.trace_stages.items[trace_index].index = reads;
            }
            switch (node.kind.pipeline.stage) {
                .map => value = mapped,
                .flat_map => {
                    value = mapped;
                    if (index != 0 or consumer != null or take_count != null) {
                        const inner_cursor = try self.constInt(0);
                        const inner_limit = try self.temp(.int);
                        try self.emit(.{ .op = .list_len, .a = inner_limit, .b = mapped });
                        const inner_top = self.here();
                        const more = try self.temp(.bool);
                        try self.emit(.{ .op = .lt, .a = more, .b = inner_cursor, .c = inner_limit });
                        const inner_branch = self.here();
                        try self.emit(.{ .op = .branch, .a = more, .b = inner_branch + 1 });
                        value = try self.temp(self.facts.table.item(self.slots.items[mapped]));
                        try self.emit(.{ .op = .list_get, .a = value, .b = mapped, .c = inner_cursor, .span = where });
                        try flat_loops.append(self.arena, .{ .cursor = inner_cursor, .top = inner_top, .branch = inner_branch });
                    }
                },
                .each, .tee => if (mapped != ir.none) {
                    const stage = node.kind.pipeline;
                    try self.emit(.{ .op = .observer_propagate, .a = mapped, .span = try self.spanPair(stage.stage_span, stage.stage_span) });
                },
                .where => {
                    const branch = self.here();
                    try self.emit(.{ .op = .branch, .a = mapped, .b = branch + 1 });
                    try skipped.append(self.arena, .{ .branch = branch, .depth = flat_loops.items.len });
                },
                .any, .all => {
                    try self.copyInto(result, mapped);
                    decision = self.here();
                    var branch: ir.Inst = .{ .op = .branch, .a = mapped };
                    if (stop_on.?) branch.c = decision + 1 else branch.b = decision + 1;
                    try self.emit(branch);
                },
            }
        }
        if (drop != ir.none) {
            try self.emit(.{ .op = .inc, .a = dropped, .b = dropped, .span = where });
            const keep = try self.temp(.bool);
            try self.emit(.{ .op = .lt, .a = keep, .b = drop, .c = dropped });
            const branch = self.here();
            try self.emit(.{ .op = .branch, .a = keep, .b = branch + 1 });
            try skipped.append(self.arena, .{ .branch = branch, .depth = flat_loops.items.len });
        }
        if (numbers) {
            const numbered = try self.temp(self.facts.table.item(result_type));
            try self.emit(.{ .op = .record_new, .a = numbered, .b = try self.list(&.{ produced, value }) });
            value = numbered;
        }
        var consumer_loop: ?Loop = null;
        if (consumer) |statement| {
            const loop = statement.kind.@"for";
            switch (loop.binding) {
                .name => try self.copyInto(self.facts.bindings.get(statement).?.local, value),
                .record => |fields| try self.bindRecord(fields, value),
            }
            try self.loops.append(self.arena, .{ .continue_target = ir.none, .cleanup_depth = self.cleanup_depth, .recovery = self.recovery });
            const body_start = self.absolutePc();
            try self.block(loop.body);
            if (each and self.absolutePc() != body_start) {
                self.trace_stages.items[trace_end - 1].item = body_start;
                self.trace_stages.items[trace_end - 1].item_end = self.absolutePc();
            }
            consumer_loop = self.loops.pop();
            for (consumer_loop.?.continues.items) |at| self.patchTarget(at, self.here());
        }
        if (count_suffix) {
            if (pipeline.stage == .flat_map and take_count == null) {
                const produced_items = try self.temp(.int);
                try self.emit(.{ .op = .list_len, .a = produced_items, .b = value });
                try self.emit(.{ .op = .add, .a = result, .b = result, .c = produced_items, .span = where });
            } else try self.emit(.{ .op = .inc, .a = result, .b = result, .span = where });
        } else if (stop_on == null and result != ir.none) {
            if (pipeline.stage == .flat_map and take_count == null) {
                try self.emit(.{ .op = .list_extend, .a = result, .b = value });
            } else try self.appendPipelineItem(result, value);
        }
        const matched = if (self.facts.map_pipelines.get(last.id).?.mode == .first_match) blk: {
            const exit = self.here();
            try self.emit(.{ .op = .jump });
            break :blk exit;
        } else ir.none;
        if (produced != ir.none) try self.emit(.{ .op = .inc, .a = produced, .b = produced, .span = where });
        const full = if (take_count != null) try self.pipelineLimit(produced, maximum) else ir.none;
        var depth = flat_loops.items.len;
        while (depth != 0) {
            for (skipped.items) |skip| if (skip.depth == depth) {
                self.body.items[skip.branch].c = self.here();
            };
            const inner = flat_loops.items[depth - 1];
            try self.emit(.{ .op = .inc, .a = inner.cursor, .b = inner.cursor, .span = try self.span(expression.span) });
            try self.emit(.{ .op = .jump, .a = inner.top });
            self.body.items[inner.branch].c = self.here();
            depth -= 1;
        }
        for (skipped.items) |skip| if (skip.depth == 0) {
            self.body.items[skip.branch].c = self.here();
        };
        if (counted) try self.emit(.{ .op = .inc, .a = reads, .b = reads, .span = where });
        if (range != null) {
            try self.emit(.{ .op = .add, .a = cursor, .b = cursor, .c = stride, .span = where });
        } else if (bounded) try self.emit(.{ .op = .inc, .a = cursor, .b = cursor, .span = try self.span(expression.span) });
        try self.emit(.{ .op = .jump, .a = top });
        if (bounded) self.body.items[bound_branch].c = self.here();
        if (matched != ir.none) self.body.items[matched].a = self.here();
        if (take_count != null) {
            self.body.items[empty].c = self.here();
            self.body.items[full].c = self.here();
        }
        if (stop_on) |truth| {
            if (truth) self.body.items[decision].b = self.here() else self.body.items[decision].c = self.here();
        }
        if (consumer_loop) |loop| for (loop.breaks.items) |at| self.patchTarget(at, self.here());
        if (streaming) {
            self.body.items[stream_end].b = self.here();
            try self.leaveWithValue(result, where);
        }
        for (self.trace_stages.items[trace_base..trace_end]) |*stage| stage.end = self.absolutePc();
        if (pipeline.suffix == .sort) {
            const sort = pipeline.suffix.sort;
            try self.sortList(result, sort.descending, try self.span(sort.span));
        }
        return result;
    }

    fn sortList(self: *Lowerer, result: u32, option: ?*const ast.Expr, where: u32) Error!void {
        const descending = try self.sortDirection(option);
        try self.emit(.{ .op = .list_sort, .a = result, .b = descending, .span = where });
    }

    fn sortDirection(self: *Lowerer, option: ?*const ast.Expr) Error!u32 {
        const slot = try self.temp(.bool);
        if (option) |value| {
            try self.copyInto(slot, try self.expr(value));
        } else try self.emit(.{ .op = .const_bool, .a = slot, .b = 0 });
        return slot;
    }

    fn appendPipelineItem(self: *Lowerer, destination: u32, item: u32) Error!void {
        const single = try self.temp(self.slots.items[destination]);
        try self.emit(.{ .op = .list_new, .a = single, .b = try self.list(&.{item}) });
        try self.emit(.{ .op = .list_extend, .a = destination, .b = single });
    }

    fn listSource(self: *Lowerer, expression: *const ast.Expr, where: u32) Error!u32 {
        const ty = self.typeOf(expression);
        const value = try self.expr(expression);
        if (self.facts.table.desc(ty) == .set) {
            const list_type = self.shapeListType(self.facts.table.desc(ty).set);
            const list_slot = try self.temp(list_type);
            try self.emit(.{ .op = .set_to_list, .a = list_slot, .b = value, .span = where });
            return list_slot;
        }
        const copy = try self.temp(ty);
        try self.copyInto(copy, value);
        return copy;
    }

    fn sortPipeline(self: *Lowerer, expression: *const ast.Expr) Error!u32 {
        const sort = expression.kind.sort_pipeline;
        if (sort.key) |key| return self.sortBy(expression, key);
        const where = try self.span(sort.source.span);
        const result = if (self.pipelineStream(expression.id)) |stream|
            try self.collectPipelineInput(stream, where)
        else blk: {
            if (try self.collectHostStreamInput(sort.source, self.typeOf(expression), where)) |rows| break :blk rows;
            break :blk try self.listSource(sort.source, where);
        };
        try self.sortList(result, sort.descending, try self.span(sort.stage));
        return result;
    }

    fn sortBy(self: *Lowerer, expression: *const ast.Expr, callback: ast.KeyCallback) Error!u32 {
        const sort = expression.kind.sort_pipeline;
        const layout = self.keyStageLayout(expression.id);
        const direct = self.pipelineStream(expression.id);
        const live = if (direct) |stream| stream.collected_list == null else false;
        const where = try self.span(sort.source.span);
        if (live) {
            try self.emit(.{ .op = .scope_enter, .span = where });
            self.cleanup_depth += 1;
        }
        defer if (live) {
            self.cleanup_depth -= 1;
        };
        const source = if (direct) |stream|
            if (live) try self.openStream(stream, where) else try self.collectPipelineInput(stream, where)
        else blk: {
            if (try self.collectHostStreamInput(sort.source, self.typeOf(expression), where)) |rows| break :blk rows;
            break :blk try self.listSource(sort.source, where);
        };
        const descending = try self.sortDirection(sort.descending);
        const trace_index = try self.beginStage(.sort_by, try self.span(expression.span), if (live) ir.none else source);
        const rows = if (live) try self.temp(self.typeOf(expression)) else source;
        if (live) try self.emit(.{ .op = .list_new, .a = rows, .b = try self.list(&.{}) });
        const keys = try self.temp(layout.keys.?);
        try self.emit(.{ .op = .list_new, .a = keys, .b = try self.list(&.{}) });
        const iteration = try self.beginKeyIteration(source, if (live) direct.?.next else null, layout.item, where);
        const key = try self.blockValue(callback.body);
        try self.appendPipelineItem(keys, key);
        if (live) try self.appendPipelineItem(rows, layout.item);
        try self.endKeyIteration(iteration);
        if (live) try self.leaveWithValue(rows, where);
        try self.emit(.{ .op = .list_sort_by, .a = rows, .b = keys, .c = descending, .span = try self.span(sort.stage) });
        self.trace_stages.items[trace_index].end = self.absolutePc();
        return rows;
    }

    fn countBy(self: *Lowerer, expression: *const ast.Expr) Error!u32 {
        const count = expression.kind.count_pipeline;
        const result = try self.temp(self.typeOf(expression));
        const where = try self.span(count.source.span);
        const direct = self.sourceStream(count.source);
        const streamed = direct != null or self.countsStream(self.typeOf(count.source));
        if (streamed) {
            try self.emit(.{ .op = .scope_enter, .span = where });
            self.cleanup_depth += 1;
        }
        defer if (streamed) {
            self.cleanup_depth -= 1;
        };
        const input = try self.shapeInput(count.source, direct, where);
        try self.emit(.{ .op = .map_new, .a = result, .b = try self.list(&.{}) });
        const one = try self.constInt(1);
        const item = self.keyStageLayout(expression.id).item;
        const iteration = try self.beginKeyIteration(input.slot, input.next, item, where);
        const projected = try self.blockValue(count.key.body);
        const key = if (self.slots.items[projected] == .str) projected else blk: {
            const text = try self.temp(.str);
            try self.emit(.{ .op = .display, .a = text, .b = projected });
            break :blk text;
        };
        try self.emit(.{ .op = .map_reduce, .a = result, .b = key, .c = one, .d = @intFromEnum(ir.ReduceOp.sum), .span = try self.span(count.stage) });
        try self.endKeyIteration(iteration);
        if (streamed) try self.leaveWithValue(result, where);
        return result;
    }

    fn keyStageLayout(self: *Lowerer, id: u32) check.KeyStageLayout {
        if (self.instance) |instance| if (instance.key_stages.get(id)) |layout| return layout;
        return self.facts.key_stages.get(id).?;
    }

    const KeyIteration = struct { top: u32, exit: u32, index: ?u32, where: u32 };

    fn beginKeyIteration(self: *Lowerer, source: u32, next_type: ?ir.Type, item: u32, where: u32) Error!KeyIteration {
        if (next_type) |ty| {
            const next = try self.temp(ty);
            const top = self.here();
            const value = try self.nextStreamValue(source, next, self.slots.items[item], where);
            try self.copyInto(item, value.item);
            return .{ .top = top, .exit = value.end_branch, .index = null, .where = where };
        }
        const index = try self.constInt(0);
        const length = try self.temp(.int);
        try self.emit(.{ .op = .list_len, .a = length, .b = source });
        const top = self.here();
        const more = try self.temp(.bool);
        try self.emit(.{ .op = .lt, .a = more, .b = index, .c = length });
        const exit = self.here();
        try self.emit(.{ .op = .branch, .a = more, .b = exit + 1 });
        try self.emit(.{ .op = .list_get, .a = item, .b = source, .c = index, .span = where });
        return .{ .top = top, .exit = exit, .index = index, .where = where };
    }

    fn endKeyIteration(self: *Lowerer, iteration: KeyIteration) Error!void {
        if (iteration.index) |index| try self.emit(.{ .op = .inc, .a = index, .b = index, .span = iteration.where });
        try self.emit(.{ .op = .jump, .a = iteration.top });
        if (iteration.index == null) {
            self.body.items[iteration.exit].b = self.here();
        } else self.body.items[iteration.exit].c = self.here();
    }

    fn selectByKey(self: *Lowerer, expression: *const ast.Expr) Error!u32 {
        const stage = expression.kind.key_pipeline;
        const direct = self.pipelineStream(expression.id);
        const where = try self.span(stage.source.span);
        if (direct != null) {
            try self.emit(.{ .op = .scope_enter, .span = where });
            self.cleanup_depth += 1;
        }
        defer if (direct != null) {
            self.cleanup_depth -= 1;
        };
        const source = if (direct) |stream| try self.openStream(stream, where) else blk: {
            const saved = try self.temp(self.typeOf(stage.source));
            try self.copyInto(saved, try self.expr(stage.source));
            break :blk saved;
        };
        const layout = self.keyStageLayout(expression.id);
        const result = try self.temp(self.typeOf(expression));
        try self.emit(.{ .op = .list_new, .a = result, .b = try self.list(&.{}) });
        const keys = if (layout.keys) |ty| try self.temp(ty) else ir.none;
        if (keys != ir.none) try self.emit(.{ .op = .list_new, .a = keys, .b = try self.list(&.{}) });
        const iteration = try self.beginKeyIteration(source, if (direct) |stream| stream.next else null, layout.item, where);
        const key = try self.blockValue(stage.key.body);
        switch (stage.operator) {
            .group => try self.emit(.{ .op = .group_append, .a = result, .b = key, .c = layout.item, .span = try self.span(stage.stage) }),
            .unique => {
                const seen = try self.temp(.bool);
                try self.emit(.{ .op = .contains, .a = seen, .b = key, .c = keys });
                const skip = self.here();
                try self.emit(.{ .op = .branch, .a = seen, .c = skip + 1 });
                try self.appendPipelineItem(keys, key);
                try self.appendPipelineItem(result, layout.item);
                self.body.items[skip].b = self.here();
            },
        }
        try self.endKeyIteration(iteration);
        if (direct != null) try self.leaveWithValue(result, where);
        return result;
    }

    fn lowerParallelCallback(self: *Lowerer, callback: ParallelCallback, globals: *std.ArrayList(u32)) Error!void {
        self.instance = callback.instance;
        defer self.instance = null;
        self.current_return = callback.enclosing_return;
        try self.begin(callback.locals);
        var captures: ParallelCaptures = .{ .item = callback.item };
        try captures.locals.append(self.arena, callback.item);
        self.parallel_captures = &captures;
        defer self.parallel_captures = null;
        const value = try self.blockValue(callback.body);
        for (self.body.items) |inst| {
            if (inst.op == .stream_own and inst.b < captures.item) try ParallelCaptures.append(&captures.locals, self.arena, inst.b);
        }
        for (self.body.items) |*inst| {
            if (inst.op == .ret) {
                if (callback.recovery != null) {
                    try self.diags.add(.{ .code = "zxsh.unsupported", .message = "return out of a recovered multi-worker par-map callback is not supported by zxsh yet", .span = callback.span, .label = "unsupported" });
                    return error.Reported;
                }
                inst.d = 1;
                continue;
            }
            if (!ir.escapesWorker(inst.*)) continue;
            try self.diags.add(.{ .code = "zxsh.unsupported", .message = "control flow out of a multi-worker par-map callback is not supported by zxsh yet", .span = callback.span, .label = "unsupported" });
            return error.Reported;
        }
        try self.emit(.{ .op = .ret, .a = value });
        const function: u32 = @intCast(self.functions.items.len);
        const parent = self.functions.items[callback.parent];
        self.code.items[parent.code.start + callback.instruction].d = function;
        try self.finish("par-map", .proc, 0, callback.result);
        self.functions.items[function].worker_slots = .{ .start = @intCast(self.extra.items.len), .len = @intCast(captures.locals.items.len) };
        self.functions.items[function].worker_return = callback.enclosing_return;
        self.functions.items[function].worker_recovery = callback.recovery;
        self.functions.items[function].worker_settles = callback.settles;
        self.functions.items[function].worker_fatal = if (callback.recovery == null) parent.propagatesFatally(self.facts.table.view()) else .none;
        try self.extra.appendSlice(self.arena, captures.locals.items);
        self.functions.items[function].captures = .{ .start = @intCast(globals.items.len), .len = @intCast(captures.globals.items.len) };
        try globals.appendSlice(self.arena, captures.globals.items);
        try self.captureAroundWorker(callback.parent, captures.locals.items[1..]);
    }

    /// A callback inside another reads the locals outside both through the one
    /// around it, which may not use them itself.
    fn captureAroundWorker(self: *Lowerer, parent: usize, locals: []const u32) Error!void {
        const held = self.functions.items[parent].worker_slots orelse return;
        var slots: std.ArrayList(u32) = .empty;
        try slots.appendSlice(self.arena, self.extra.items[held.start..held.end()]);
        const item = slots.items[0];
        for (locals) |slot| if (slot < item) try ParallelCaptures.append(&slots, self.arena, slot);
        if (slots.items.len == held.len) return;
        self.functions.items[parent].worker_slots = .{ .start = @intCast(self.extra.items.len), .len = @intCast(slots.items.len) };
        try self.extra.appendSlice(self.arena, slots.items);
        const around = for (self.parallel_callbacks.items) |callback| {
            if (self.code.items[self.functions.items[callback.parent].code.start + callback.instruction].d == parent) break callback.parent;
        } else unreachable;
        try self.captureAroundWorker(around, slots.items[1..]);
    }

    fn registerParallelCallback(self: *Lowerer, expression: *const ast.Expr, result: ir.Type) Error!void {
        const stage = expression.kind.parallel_pipeline;
        const layout = self.facts.parallel_stages.get(expression.id).?;
        try self.parallel_callbacks.append(self.arena, .{
            .parent = self.functions.items.len,
            .instruction = self.here(),
            .body = stage.callback.body,
            .instance = self.instance,
            .locals = if (self.instance) |instance| instance.locals else self.facts.entry_locals.items,
            .item = layout.workers,
            .result = result,
            .enclosing_return = self.current_return,
            .recovery = if (self.recovery) |recovery| blk: {
                if (recovery.retry or !self.facts.worker_recoveries.contains(expression.id)) break :blk null;
                const ty = self.slots.items[recovery.result];
                const desc = self.facts.table.desc(ty);
                break :blk if (desc == .result or (desc == .typed_result and self.facts.table.desc(desc.typed_result.failure) == .error_family)) ty else null;
            } else null,
            .settles = stage.settles(),
            .span = expression.span,
        });
    }

    fn parMap(self: *Lowerer, expression: *const ast.Expr) Error!u32 {
        const stage = expression.kind.parallel_pipeline;
        const where = try self.span(stage.source.span);
        const stage_span = try self.span(expression.span);
        const layout = self.facts.parallel_stages.get(expression.id).?;
        const jobs = if (stage.jobs != null) try self.temp(.int) else ir.none;
        const direct = self.pipelineStream(expression.id);
        const input = if (direct != null or self.facts.table.desc(self.typeOf(stage.source)) == .result) blk: {
            try self.emit(.{ .op = .scope_enter, .span = where });
            self.cleanup_depth += 1;
            defer self.cleanup_depth -= 1;
            const source = try self.shapeInput(stage.source, direct, where);
            if (stage.jobs) |value| {
                try self.copyInto(jobs, try self.expr(value));
                try self.emit(.{ .op = .worker_count, .a = jobs, .span = stage_span });
            }
            const list_type = if (direct) |stream| stream.collected_list.? else self.shapeListType(self.facts.table.desc(self.slots.items[source.slot]).stream);
            const rows = try self.collectStream(source.slot, source.next.?, list_type, where);
            try self.leaveWithValue(rows, where);
            break :blk rows;
        } else blk: {
            const rows = try self.temp(self.typeOf(stage.source));
            try self.copyInto(rows, try self.expr(stage.source));
            if (stage.jobs) |value| {
                try self.copyInto(jobs, try self.expr(value));
                if (layout != .workers) try self.emit(.{ .op = .worker_count, .a = jobs, .span = stage_span });
            }
            break :blk rows;
        };
        if (layout == .workers) {
            const child_span = if (self.childRecorder() != null) scope: {
                const terminal = self.trace_terminal orelse break :scope stage_span;
                if (terminal.kind == .collect and terminal.input == expression)
                    break :scope try self.span(terminal.span);
                break :scope stage_span;
            } else stage_span;
            const trace_index = try self.beginStage(.par_map, child_span, input);
            const result_type = self.typeOf(expression);
            const result = try self.temp(result_type);
            try self.registerParallelCallback(expression, self.facts.table.desc(result_type).list);
            if (direct == null and stage.jobs != null and self.facts.table.desc(self.typeOf(stage.source)) == .list)
                try self.childDecision(stage.stage, .jobs_binding);
            try self.emit(.{ .op = .par_map, .a = result, .b = input, .c = jobs, .span = stage_span });
            self.trace_stages.items[trace_index].end = self.absolutePc();
            return result;
        }
        if (layout == .identity) return input;
        const trace_index = try self.beginStage(.par_map, stage_span, input);
        const result = try self.temp(self.typeOf(expression));
        try self.emit(.{ .op = .list_new, .a = result, .b = try self.list(&.{}) });
        const iteration = try self.beginKeyIteration(input, null, layout.single_worker, where);
        self.trace_stages.items[trace_index].item = self.absolutePc();
        self.trace_stages.items[trace_index].index = iteration.index.?;
        {
            try self.emit(.{ .op = .scope_enter, .a = iteration.index.?, .b = 1, .span = stage_span });
            self.cleanup_depth += 1;
            defer self.cleanup_depth -= 1;
            try self.appendPipelineItem(result, try self.blockValue(stage.callback.body));
            try self.emit(.{ .op = .scope_leave, .span = stage_span });
        }
        self.trace_stages.items[trace_index].item_end = self.absolutePc();
        try self.endKeyIteration(iteration);
        self.trace_stages.items[trace_index].end = self.absolutePc();
        return result;
    }

    fn capListLength(self: *Lowerer, length: u32, bound: *const ast.Expr) Error!void {
        const count = try self.expr(bound);
        const shorter = try self.temp(.bool);
        try self.emit(.{ .op = .lt, .a = shorter, .b = count, .c = length });
        const branch = self.here();
        try self.emit(.{ .op = .branch, .a = shorter, .b = branch + 1 });
        try self.copyInto(length, count);
        self.body.items[branch].c = self.here();
    }

    fn pipelineStream(self: *Lowerer, id: u32) ?check.ForStream {
        if (self.instance) |instance| if (instance.stream_sources.get(id)) |source| return source;
        return self.facts.collected_streams.get(id);
    }

    /// The producer that `source` itself calls. A pipeline's own entry names the
    /// stream that its first stage reads, which is not what the pipeline yields.
    fn sourceStream(self: *Lowerer, source: *const ast.Expr) ?check.ForStream {
        var call = source;
        while (call.kind == .paren) call = call.kind.paren;
        return switch (call.kind) {
            .call, .method, .take_stream => self.pipelineStream(source.id),
            else => null,
        };
    }

    fn collectHostStreamInput(self: *Lowerer, source: *const ast.Expr, list_type: ir.Type, where: u32) Error!?u32 {
        const ty = self.typeOf(source);
        if (!self.countsStream(ty)) return null;
        const cursor_type = if (self.facts.table.desc(ty) == .result) self.facts.table.desc(ty).result else ty;
        if (!self.facts.aggregate_stream_next.contains(cursor_type)) return null;
        try self.emit(.{ .op = .scope_enter, .span = where });
        self.cleanup_depth += 1;
        defer self.cleanup_depth -= 1;
        const host = (try self.openHostStream(source, where)).?;
        const rows = try self.collectStream(host.cursor, host.next, list_type, where);
        try self.leaveWithValue(rows, where);
        return rows;
    }

    fn collectPipelineInput(self: *Lowerer, stream: check.ForStream, where: u32) Error!u32 {
        try self.emit(.{ .op = .scope_enter, .span = where });
        self.cleanup_depth += 1;
        defer self.cleanup_depth -= 1;
        const cursor = try self.openStream(stream, where);
        const items = try self.collectStream(cursor, stream.next, stream.collected_list.?, where);
        try self.leaveWithValue(items, where);
        return items;
    }

    fn foldPipeline(self: *Lowerer, expression: *const ast.Expr) Error!u32 {
        const fold = expression.kind.fold_pipeline;
        const slots = self.facts.fold_slots.get(expression.id).?;
        const direct = self.pipelineStream(expression.id);
        const leading = if (fold.source.kind == .take_stream) fold.source.kind.take_stream else null;
        const where = try self.span(fold.source.span);
        const live = if (direct) |stream| stream.collected_list == null else false;
        if (live) {
            try self.emit(.{ .op = .scope_enter, .span = where });
            self.cleanup_depth += 1;
        }
        defer if (live) {
            self.cleanup_depth -= 1;
        };
        const source = if (direct) |stream|
            if (live) try self.openStream(stream, where) else try self.collectPipelineInput(stream, where)
        else blk: {
            const input = if (leading) |take| take.source else fold.source;
            const saved = try self.temp(self.typeOf(input));
            try self.copyInto(saved, try self.expr(input));
            break :blk saved;
        };
        const index = if (live) ir.none else try self.constInt(0);
        const length = if (live) ir.none else try self.temp(.int);
        const next = if (live) try self.temp(direct.?.next) else ir.none;
        if (!live) {
            try self.emit(.{ .op = .list_len, .a = length, .b = source });
            if (direct == null) if (leading) |take| try self.capListLength(length, take.limit);
        }
        try self.copyInto(slots.accumulator, try self.expr(fold.initial));
        const top = self.here();
        const branch = if (live) blk: {
            const item = try self.nextStreamValue(source, next, self.slots.items[slots.item], where);
            try self.copyInto(slots.item, item.item);
            break :blk item.end_branch;
        } else blk: {
            const more = try self.temp(.bool);
            try self.emit(.{ .op = .lt, .a = more, .b = index, .c = length });
            const end = self.here();
            try self.emit(.{ .op = .branch, .a = more, .b = end + 1 });
            try self.emit(.{ .op = .list_get, .a = slots.item, .b = source, .c = index, .span = where });
            break :blk end;
        };
        try self.copyInto(slots.accumulator, try self.blockValue(fold.body));
        if (!live) try self.emit(.{ .op = .inc, .a = index, .b = index, .span = where });
        try self.emit(.{ .op = .jump, .a = top });
        if (live) {
            self.body.items[branch].b = self.here();
            try self.leaveWithValue(slots.accumulator, where);
        } else self.body.items[branch].c = self.here();
        return slots.accumulator;
    }

    const ShapeInput = struct { slot: u32, next: ?ir.Type };

    fn shapeInput(self: *Lowerer, expression: *const ast.Expr, direct: ?check.ForStream, where: u32) Error!ShapeInput {
        if (direct) |stream| return .{ .slot = try self.openStream(stream, where), .next = stream.next };
        if (try self.openHostStream(expression, where)) |stream| return .{ .slot = stream.cursor, .next = stream.next };
        const ty = self.typeOf(expression);
        const value = try self.expr(expression);
        if (self.facts.aggregate_stream_next.get(ty)) |next| return .{ .slot = value, .next = next };
        if (self.facts.table.desc(ty) == .set) {
            const list_type = self.shapeListType(self.facts.table.desc(ty).set);
            const list_slot = try self.temp(list_type);
            try self.emit(.{ .op = .set_to_list, .a = list_slot, .b = value, .span = where });
            return .{ .slot = list_slot, .next = null };
        }
        const snapshot = try self.temp(ty);
        try self.copyInto(snapshot, value);
        return .{ .slot = snapshot, .next = null };
    }

    fn shapeListType(self: *Lowerer, item: ir.Type) ir.Type {
        for (self.facts.table.descs.items, 0..) |desc, index| {
            if (desc == .list and desc.list == item) return @enumFromInt(index);
        }
        unreachable;
    }

    fn shapeList(self: *Lowerer, slot: u32, where: u32) Error!u32 {
        const ty = self.slots.items[slot];
        if (self.facts.table.isList(ty)) return slot;
        const desc = self.facts.table.view();
        const list_type = self.shapeListType(desc.sumItem(ty).?);
        const value = try self.temp(list_type);
        try self.emit(.{ .op = .pipeline_list, .a = value, .b = slot, .span = where });
        return value;
    }

    fn shapePipeline(self: *Lowerer, expression: *const ast.Expr) Error!u32 {
        const stage = expression.kind.shape_pipeline;
        const source_span = try self.span(stage.source.span);
        const where = try self.span(expression.span);
        const direct = self.sourceStream(stage.source);
        const other_direct = if (stage.operator == .zip) self.sourceStream(stage.operator.zip) else null;
        const host_owned = (direct == null and self.countsStream(self.typeOf(stage.source))) or
            (stage.operator == .zip and other_direct == null and self.countsStream(self.typeOf(stage.operator.zip)));
        const owned = direct != null or other_direct != null or host_owned;
        if (owned) {
            try self.emit(.{ .op = .scope_enter, .span = source_span });
            self.cleanup_depth += 1;
        }
        defer if (owned) {
            self.cleanup_depth -= 1;
        };
        const input = try self.shapeInput(stage.source, direct, source_span);
        const ty = self.typeOf(expression);
        const output = try self.temp(ty);
        switch (stage.operator) {
            .batch => |batch| {
                const stage_index = try self.beginStage(.batch, where, if (input.next == null and self.facts.table.isList(self.slots.items[input.slot])) input.slot else ir.none);
                try self.batchShape(input, batch, output, source_span, if (batch == .spread) try self.span(expression.span) else where);
                self.trace_stages.items[stage_index].end = self.absolutePc();
            },
            .drop => |count| {
                const amount = try self.expr(count);
                if (input.next) |next| {
                    try self.discardStreamPrefix(input.slot, next, amount, null, source_span);
                    try self.copyInto(output, try self.collectStream(input.slot, next, ty, source_span));
                } else {
                    const zero = try self.constInt(0);
                    const negative = try self.temp(.bool);
                    try self.emit(.{ .op = .lt, .a = negative, .b = amount, .c = zero });
                    const start = try self.temp(.int);
                    try self.copyInto(start, zero);
                    const branch = self.here();
                    try self.emit(.{ .op = .branch, .a = negative, .b = branch + 2, .c = branch + 1 });
                    try self.copyInto(start, amount);
                    const items = try self.shapeList(input.slot, where);
                    try self.emit(.{ .op = .slice, .a = output, .b = items, .c = start, .d = ir.none });
                }
            },
            .range => |range| {
                var slots: [2]u32 = undefined;
                switch (range) {
                    .bounds => |bounds| for (bounds) |bound| {
                        const snapshot = try self.temp(.int);
                        try self.copyInto(snapshot, try self.expr(bound.value));
                        slots[@intFromEnum(bound.kind)] = snapshot;
                    },
                    .spread => |spread| {
                        const record = try self.expr(spread.kind.named_spread);
                        for (self.facts.table.desc(self.slots.items[record]).record, 0..) |field, index| {
                            const endpoint = std.meta.stringToEnum(ast.RangeEndpoint, field.name).?;
                            slots[@intFromEnum(endpoint)] = try self.readStageOption(record, @intCast(index), field.ty, .int, where);
                        }
                    },
                }
                try self.emit(.{ .op = .list_range, .a = output, .b = slots[0], .c = slots[1], .span = where });
            },
            .shuffle => |seed| {
                const saved_seed = if (seed) |value| blk: {
                    const saved = try self.temp(.int);
                    try self.copyInto(saved, try self.expr(value));
                    break :blk saved;
                } else try self.constInt(0);
                const items = if (input.next) |next| try self.collectStream(input.slot, next, ty, source_span) else try self.shapeList(input.slot, where);
                try self.emit(.{ .op = .list_shuffle, .a = output, .b = items, .c = saved_seed });
            },
            .repeat => |count| {
                const amount = try self.temp(.int);
                try self.copyInto(amount, try self.expr(count));
                const materialized = if (input.next == null) try self.shapeList(input.slot, where) else ir.none;
                const more = try self.temp(.bool);
                try self.emit(.{ .op = .gt, .a = more, .b = amount, .c = try self.constInt(0) });
                const branch = self.here();
                try self.emit(.{ .op = .branch, .a = more, .b = branch + 1 });
                const collected = if (input.next) |next| try self.collectStream(input.slot, next, ty, source_span) else materialized;
                try self.emit(.{ .op = .list_repeat, .a = output, .b = collected, .c = amount, .span = where });
                const skip = self.here();
                try self.emit(.{ .op = .jump });
                self.body.items[branch].c = self.here();
                try self.emit(.{ .op = .list_new, .a = output, .b = try self.list(&.{}) });
                self.patchTarget(skip, self.here());
            },
            .zip => |other| {
                const right_span = try self.span(other.span);
                const right = try self.shapeInput(other, other_direct, right_span);
                try self.zipShape(input, right, output, source_span, right_span, where);
            },
            .enumerate => try self.enumerateShape(input, output, source_span, where),
        }
        if (owned) try self.leaveWithValue(output, source_span);
        return output;
    }

    fn zipShape(self: *Lowerer, left: ShapeInput, right: ShapeInput, output: u32, left_span: u32, right_span: u32, where: u32) Error!void {
        const rows = self.slots.items[output];
        const row = self.facts.table.item(rows);
        const fields = self.facts.table.desc(row).record;
        const right_list_type = self.shapeListType(fields[1].ty);
        const right_list = if (right.next) |next|
            try self.collectStream(right.slot, next, right_list_type, right_span)
        else
            try self.shapeList(right.slot, where);
        const left_list = if (left.next == null) try self.shapeList(left.slot, where) else ir.none;
        const bound = try self.temp(.int);
        try self.emit(.{ .op = .list_len, .a = bound, .b = right_list });
        if (left.next == null) {
            const left_len = try self.temp(.int);
            try self.emit(.{ .op = .list_len, .a = left_len, .b = left_list });
            const smaller = try self.temp(.bool);
            try self.emit(.{ .op = .lt, .a = smaller, .b = left_len, .c = bound });
            const shrink = self.here();
            try self.emit(.{ .op = .branch, .a = smaller, .b = shrink + 1 });
            try self.copyInto(bound, left_len);
            self.body.items[shrink].c = self.here();
        }
        try self.emit(.{ .op = .list_new, .a = output, .b = try self.list(&.{}) });
        const index = try self.constInt(0);
        const next = if (left.next) |ty| try self.temp(ty) else ir.none;
        const top = self.here();
        const more = try self.temp(.bool);
        try self.emit(.{ .op = .lt, .a = more, .b = index, .c = bound });
        const end = self.here();
        try self.emit(.{ .op = .branch, .a = more, .b = end + 1 });
        var stream_end: ?u32 = null;
        const left_value = if (left.next != null) blk: {
            const step = try self.nextStreamValue(left.slot, next, fields[0].ty, left_span);
            stream_end = step.end_branch;
            break :blk step.item;
        } else blk: {
            const item = try self.temp(fields[0].ty);
            try self.emit(.{ .op = .list_get, .a = item, .b = left_list, .c = index, .span = where });
            break :blk item;
        };
        const right_value = try self.temp(fields[1].ty);
        try self.emit(.{ .op = .list_get, .a = right_value, .b = right_list, .c = index, .span = where });
        const paired = try self.temp(row);
        try self.emit(.{ .op = .record_new, .a = paired, .b = try self.list(&.{ left_value, right_value }) });
        const piece = try self.temp(rows);
        try self.emit(.{ .op = .list_new, .a = piece, .b = try self.list(&.{paired}) });
        try self.emit(.{ .op = .list_extend, .a = output, .b = piece });
        try self.emit(.{ .op = .inc, .a = index, .b = index, .span = where });
        try self.emit(.{ .op = .jump, .a = top });
        self.body.items[end].c = self.here();
        if (stream_end) |branch| self.body.items[branch].b = self.here();
    }

    fn enumerateShape(self: *Lowerer, input: ShapeInput, output: u32, source_span: u32, where: u32) Error!void {
        const rows = self.slots.items[output];
        const row = self.facts.table.item(rows);
        const fields = self.facts.table.desc(row).record;
        const items = if (input.next) |next|
            try self.collectStream(input.slot, next, self.shapeListType(fields[1].ty), source_span)
        else
            try self.shapeList(input.slot, where);
        const bound = try self.temp(.int);
        try self.emit(.{ .op = .list_len, .a = bound, .b = items });
        try self.emit(.{ .op = .list_new, .a = output, .b = try self.list(&.{}) });
        const index = try self.constInt(0);
        const top = self.here();
        const more = try self.temp(.bool);
        try self.emit(.{ .op = .lt, .a = more, .b = index, .c = bound });
        const end = self.here();
        try self.emit(.{ .op = .branch, .a = more, .b = end + 1 });
        const position = try self.temp(.int);
        try self.copyInto(position, index);
        const value = try self.temp(fields[1].ty);
        try self.emit(.{ .op = .list_get, .a = value, .b = items, .c = index, .span = where });
        const numbered = try self.temp(row);
        try self.emit(.{ .op = .record_new, .a = numbered, .b = try self.list(&.{ position, value }) });
        const piece = try self.temp(rows);
        try self.emit(.{ .op = .list_new, .a = piece, .b = try self.list(&.{numbered}) });
        try self.emit(.{ .op = .list_extend, .a = output, .b = piece });
        try self.emit(.{ .op = .inc, .a = index, .b = index, .span = where });
        try self.emit(.{ .op = .jump, .a = top });
        self.body.items[end].c = self.here();
    }

    fn batchShape(self: *Lowerer, input: ShapeInput, batch: ast.BatchStage, output: u32, source_span: u32, where: u32) Error!void {
        var limits = [_]u32{ ir.none, ir.none, ir.none };
        switch (batch) {
            .arguments => |args| for (args) |arg| {
                const ty: ir.Type = if (arg.option == .max_argv) .bool else .int;
                const saved = try self.temp(ty);
                try self.copyInto(saved, try self.expr(arg.value));
                limits[@intFromEnum(arg.option)] = saved;
            },
            .spread => |spread| {
                const record = try self.expr(spread.kind.named_spread);
                for (self.facts.table.desc(self.slots.items[record]).record, 0..) |field, index| {
                    const option = std.meta.stringToEnum(ast.BatchOption, field.name).?;
                    limits[@intFromEnum(option)] = try self.readStageOption(record, @intCast(index), field.ty, if (option == .max_argv) .bool else .int, where);
                }
            },
        }
        const configured = limits[2] != ir.none or (limits[0] != ir.none and limits[1] != ir.none);
        const argv = try self.temp(.int);
        try self.emit(.{ .op = .batch_limits, .a = argv, .b = try self.list(&limits), .c = @intFromBool(configured), .span = where });
        try self.emit(.{ .op = .list_new, .a = output, .b = try self.list(&.{}) });
        const byte_count = try self.constInt(0);
        const source = if (input.next == null) try self.shapeList(input.slot, where) else input.slot;
        const row = self.facts.table.item(self.slots.items[output]);
        const item_type = self.facts.table.item(row);
        const index = if (input.next == null) try self.constInt(0) else ir.none;
        const length = if (input.next == null) try self.temp(.int) else ir.none;
        const next = if (input.next) |next_type| try self.temp(next_type) else ir.none;
        if (input.next == null) try self.emit(.{ .op = .list_len, .a = length, .b = source });
        const top = self.here();
        var end_branch: u32 = undefined;
        const item = if (input.next != null) blk: {
            const step = try self.nextStreamValue(source, next, item_type, source_span);
            end_branch = step.end_branch;
            break :blk step.item;
        } else blk: {
            const more = try self.temp(.bool);
            try self.emit(.{ .op = .lt, .a = more, .b = index, .c = length });
            end_branch = self.here();
            try self.emit(.{ .op = .branch, .a = more, .b = end_branch + 1 });
            const slot = try self.temp(item_type);
            try self.emit(.{ .op = .list_get, .a = slot, .b = source, .c = index, .span = where });
            break :blk slot;
        };
        try self.emit(.{ .op = .batch_push, .a = output, .b = try self.list(&.{ item, byte_count, limits[0], limits[1], argv }), .span = where });
        if (input.next == null) try self.emit(.{ .op = .inc, .a = index, .b = index, .span = where });
        try self.emit(.{ .op = .jump, .a = top });
        if (input.next == null) {
            self.body.items[end_branch].c = self.here();
        } else self.body.items[end_branch].b = self.here();
    }

    fn readStageOption(self: *Lowerer, record: u32, field: u32, actual: ir.Type, wanted: ir.Type, where: u32) Error!u32 {
        const value = try self.temp(actual);
        try self.emit(.{ .op = .field_get, .a = value, .b = record, .c = field, .span = where });
        if (wanted == actual) return value;
        const converted = try self.temp(wanted);
        try self.copyInto(converted, value);
        return converted;
    }

    fn reduceBy(self: *Lowerer, expression: *const ast.Expr) Error!u32 {
        const reduce = expression.kind.reduce_by;
        const source_span = try self.span(reduce.source.span);
        const direct = self.pipelineStream(expression.id);
        const streamed = direct == null and self.countsStream(self.typeOf(reduce.source));
        if (direct != null or streamed) {
            try self.emit(.{ .op = .scope_enter, .span = source_span });
            self.cleanup_depth += 1;
        }
        defer if (direct != null or streamed) {
            self.cleanup_depth -= 1;
        };
        const host_stream = if (streamed) try self.openHostStream(reduce.source, source_span) else null;
        const source = if (direct) |stream| try self.openStream(stream, source_span) else if (host_stream) |stream| stream.cursor else blk: {
            const saved = try self.temp(self.typeOf(reduce.source));
            try self.copyInto(saved, try self.expr(reduce.source));
            break :blk saved;
        };
        const where = try self.span(expression.span);
        if (reduce.options == .fixed) if (reduce.options.fixed.jobs) |jobs| {
            try self.emit(.{ .op = .worker_count, .a = try self.expr(jobs), .span = where });
        };
        const selected_mode = if (reduce.options == .configured or reduce.options == .spread) blk: {
            var option_slots: [4]u32 = @splat(ir.none);
            switch (reduce.options) {
                .configured => |configuration| for (configuration.arguments) |argument| {
                    const snapshot = try self.temp(if (argument.option == .jobs) .int else .bool);
                    try self.copyInto(snapshot, try self.expr(argument.value));
                    option_slots[@intFromEnum(argument.option)] = snapshot;
                },
                .spread => |spread| {
                    const record = try self.expr(spread.kind.named_spread);
                    for (self.facts.table.desc(self.slots.items[record]).record, 0..) |field, index| {
                        const option = std.meta.stringToEnum(ast.ReduceOption, field.name).?;
                        option_slots[@intFromEnum(option)] = try self.readStageOption(record, @intCast(index), field.ty, if (option == .jobs) .int else .bool, where);
                    }
                },
                else => unreachable,
            }
            const selected = try self.temp(.int);
            try self.emit(.{ .op = .reduce_options, .a = selected, .b = try self.list(&option_slots), .span = where });
            break :blk selected;
        } else ir.none;
        const result = try self.temp(self.typeOf(expression));
        try self.emit(.{ .op = .map_new, .a = result, .b = try self.list(&.{}) });
        const item = self.facts.reduce_items.get(expression.id).?;
        const iteration = try self.beginKeyIteration(source, if (direct) |stream| stream.next else if (host_stream) |stream| stream.next else null, item, source_span);
        const projection = try self.blockValue(reduce.body);
        const view = self.facts.table.view();
        const projection_type = self.slots.items[projection];
        const key_index = view.field(projection_type, "key").?;
        const key_type = view.desc(projection_type).record[key_index].ty;
        const raw_key = try self.temp(key_type);
        const value = try self.temp(view.desc(self.typeOf(expression)).map.value);
        try self.emit(.{ .op = .field_get, .a = raw_key, .b = projection, .c = key_index, .span = where });
        const key = if (key_type == .str) raw_key else blk: {
            const text = try self.temp(.str);
            try self.emit(.{ .op = .reduce_key, .a = text, .b = raw_key, .span = where });
            break :blk text;
        };
        try self.emit(.{ .op = .field_get, .a = value, .b = projection, .c = view.field(projection_type, "value").?, .span = where });
        var insertion: ir.Inst = .{ .op = .map_reduce, .a = result, .b = key, .c = value, .span = where };
        switch (reduce.options) {
            .fixed => |fixed| {
                insertion.d = @intFromEnum(reduceOp(fixed.mode, false));
                try self.emit(insertion);
            },
            .configured, .spread => {
                const candidates: []const ast.ReduceCandidate = if (reduce.options == .configured) reduce.options.configured.possible_modes else &.{
                    .{ .mode = .sum, .selection = .dynamic },
                    .{ .mode = .min, .selection = .dynamic },
                    .{ .mode = .max, .selection = .dynamic },
                };
                for (candidates) |candidate| {
                    insertion.d = @intFromEnum(reduceOp(candidate.mode, candidate.selection == .dynamic));
                    const matches = try self.temp(.bool);
                    try self.emit(.{ .op = .eq, .a = matches, .b = selected_mode, .c = try self.constInt(@intFromEnum(candidate.mode)) });
                    const branch = self.here();
                    try self.emit(.{ .op = .branch, .a = matches, .b = branch + 1 });
                    try self.emit(insertion);
                    self.body.items[branch].c = self.here();
                }
            },
            .invalid_literal => unreachable,
        }
        try self.endKeyIteration(iteration);
        if (direct != null or streamed) try self.leaveWithValue(result, source_span);
        return result;
    }

    fn reduceOp(mode: ast.ReduceMode, dynamic: bool) ir.ReduceOp {
        return switch (mode) {
            .sum => if (dynamic) .dynamic_sum else .sum,
            .min => if (dynamic) .dynamic_min else .min,
            .max => if (dynamic) .dynamic_max else .max,
        };
    }

    fn returnUint(self: *Lowerer, slot: u32, at: Span) Error!u32 {
        return self.returnUintAs(slot, self.current_return, at, null);
    }

    fn returnedSuccess(self: *Lowerer, slot: u32, ret: ir.Type, at: Span) Error!u32 {
        const item: ir.Type = switch (self.facts.table.desc(ret)) {
            .result => |result| result,
            .typed_result => |result| result.item,
            else => return slot,
        };
        return self.returnRecordUintAs(slot, item, at);
    }

    fn returnRecordUintAs(self: *Lowerer, slot: u32, wanted: ir.Type, at: Span) Error!u32 {
        if (slot == ir.none or self.slots.items[slot] == wanted or !self.facts.table.view().recordUintConvertible(self.slots.items[slot], wanted)) return slot;
        const converted = try self.temp(wanted);
        try self.emit(.{ .op = .require_uint_record, .a = converted, .b = slot, .c = ir.none, .span = try self.span(at) });
        return converted;
    }

    fn returnUintAs(self: *Lowerer, slot: u32, ret: ir.Type, at: Span, call_span: ?Span) Error!u32 {
        if (slot != ir.none and self.slots.items[slot] != ret and self.facts.table.view().recordUintConvertible(self.slots.items[slot], ret)) {
            const converted = try self.temp(ret);
            const message = if (call_span != null) try self.string("return violates UInt constraint in Record") else ir.none;
            try self.emit(.{ .op = .require_uint_record, .a = converted, .b = slot, .c = message, .span = try self.span(call_span orelse at) });
            return converted;
        }
        if (ret != .uint or slot == ir.none or self.slots.items[slot] != .int) return slot;
        const converted = try self.temp(.uint);
        const message = if (call_span != null) try self.string("return violates UInt constraint in UInt") + 2 else ir.none;
        try self.emit(.{ .op = .require_uint, .a = converted, .b = slot, .c = message, .span = try self.span(call_span orelse at) });
        return converted;
    }

    fn convertRecordUint(self: *Lowerer, slot: u32, wanted: ir.Type, at: Span, text: []const u8) Error!u32 {
        if (self.slots.items[slot] == wanted or !self.facts.table.view().recordUintConvertible(self.slots.items[slot], wanted)) return slot;
        const converted = try self.temp(wanted);
        const message = try self.string(text);
        try self.emit(.{ .op = .require_uint_record, .a = converted, .b = slot, .c = message, .span = try self.span(at) });
        return converted;
    }

    // Emission ---------------------------------------------------------------

    fn emit(self: *Lowerer, inst: ir.Inst) Error!void {
        var instruction = inst;
        switch (inst.op) {
            .copy, .stream_copy, .list_extend => {
                instruction.c = self.cleanup_depth -| self.slot_depths.items[inst.a];
            },
            else => {},
        }
        try self.body.append(self.arena, instruction);
    }

    fn here(self: *Lowerer) u32 {
        return @intCast(self.body.items.len);
    }

    fn temp(self: *Lowerer, t: ir.Type) Error!u32 {
        const slot: u32 = @intCast(self.slots.items.len);
        try self.slots.append(self.arena, t);
        try self.slot_depths.append(self.arena, self.cleanup_depth);
        return slot;
    }

    /// Binds the fields an error pattern names, from a value of its family or
    /// from an `Error`.
    fn bindFailureFields(self: *Lowerer, pattern: *const ast.Expr, fields: check.ScalarErrorFields, subject: u32, at: Span) Error!void {
        const tag = self.facts.scalar_failure_variants.get(pattern) orelse return self.bindErrorFields(fields.bindings, subject, fields.variant);
        if (fields.bindings.len == 0) return;
        const typed = try self.temp(tag.family);
        try self.emit(.{ .op = .result_error_value, .a = typed, .b = subject, .span = try self.span(at) });
        try self.bindErrorFields(fields.bindings, typed, fields.variant);
    }

    fn bindErrorFields(self: *Lowerer, fields: []const check.BindingField, failure: u32, variant: u32) Error!void {
        for (fields) |field| if (field.ref) |ref| {
            const item = try self.temp(field.ty);
            try self.emit(.{ .op = .error_field, .a = item, .b = failure, .c = field.index, .d = variant });
            try self.write(ref, item);
        };
    }

    fn span(self: *Lowerer, s: Span) Error!u32 {
        const index: u32 = @intCast(self.spans.items.len);
        try self.spans.append(self.arena, s);
        return index;
    }

    fn canFrameDefault(self: *Lowerer, value: *const ast.Expr) Error!bool {
        const Visit = enum { active, complete };
        var pending: std.ArrayList(FrameCheckTask) = .empty;
        var seen: std.AutoHashMapUnmanaged(u32, Visit) = .empty;
        try pending.append(self.arena, .{ .expression = value });
        while (pending.pop()) |task| {
            const current = switch (task) {
                .complete => |target| {
                    seen.getPtr(target).?.* = .complete;
                    continue;
                },
                .expression => |expression| expression,
            };
            const declared_type = self.facts.types[current.id];
            if (declared_type == .poison or self.facts.table.isOpen(declared_type)) return false;
            const ty = if (self.instance) |instance| instance.types.get(current.id) orelse declared_type else declared_type;
            if (ty != declared_type or self.facts.table.isOpen(ty) or ty == .unit) return false;
            switch (self.facts.table.desc(ty)) {
                .result, .typed_result, .stream, .module_handle, .loaded_module, .module_callable, .function_ref => return false,
                else => {},
            }
            switch (current.kind) {
                .int, .uint, .float, .duration, .string, .path, .bytes, .boolean, .null => {},
                .name => switch (self.facts.refs[current.id]) { .global, .constant, .local => {}, else => return false },
                .paren => |inner| try pending.append(self.arena, .{ .expression = inner }),
                .unary => |unary| try pending.append(self.arena, .{ .expression = unary.operand }),
                .binary => |operation| {
                    try pending.append(self.arena, .{ .expression = operation.lhs });
                    try pending.append(self.arena, .{ .expression = operation.rhs });
                },
                .if_expr => |conditional| {
                    if (!try self.appendFrameBlock(&pending, conditional.then) or !try self.appendFrameBlock(&pending, conditional.otherwise)) return false;
                    try pending.append(self.arena, .{ .expression = conditional.cond });
                },
                .block => |body| if (!try self.appendFrameBlock(&pending, body)) return false,
                .call => |call| {
                    if (call.args.len != 0 or call.named.len != 0 or self.facts.builtins[current.id] != .none or self.facts.generic_calls.contains(current.id) or
                        self.facts.generic_constructors.contains(current.id) or self.facts.constructs.contains(current.id) or self.facts.callback_calls.contains(current.id) or
                        self.facts.dynamic_calls.contains(current.id)) return false;
                    const target = self.facts.calls[current.id];
                    if (target >= self.facts.funcs.len) return false;
                    const entry = try seen.getOrPut(self.arena, target);
                    if (entry.found_existing) {
                        if (entry.value_ptr.* == .active) return false;
                        continue;
                    }
                    entry.value_ptr.* = .active;
                    const info = self.facts.funcs[target];
                    if (info.decl.kind != .pure or info.scheme != null) return false;
                    try pending.append(self.arena, .{ .complete = target });
                    for (info.decl.params) |param| try pending.append(self.arena, .{ .expression = param.default orelse return false });
                },
                else => return false,
            }
        }
        return true;
    }

    fn appendFrameBlock(self: *Lowerer, pending: *std.ArrayList(FrameCheckTask), body: *const ast.Block) Error!bool {
        if (body.stmts.len == 0) return false;
        for (body.stmts) |statement| switch (statement.kind) {
            .let => |binding| {
                if (binding.mutable or binding.constant or binding.fields != null or binding.name == null) return false;
                const ref = self.facts.bindings.get(statement) orelse return false;
                if (ref != .local) return false;
                try pending.append(self.arena, .{ .expression = binding.value });
            },
            .expr => |expression| try pending.append(self.arena, .{ .expression = expression }),
            else => return false,
        };
        return body.stmts[body.stmts.len - 1].kind == .expr;
    }

    /// Evaluates the written arguments in source order, then lays them out
    /// as `plan` says, evaluating defaults where it names them.
    fn arguments(self: *Lowerer, positional: []const *ast.Expr, named: []const ast.NamedArg, plan: ?[]const check.ArgSource) Error![]const u32 {
        return self.argumentsWithMode(positional, named, plan, .normal);
    }

    const DefaultBinding = struct {
        callee: check.Instance,
        span: u32,
        use_caller_span: bool = false,
        callee_owned: bool = false,
    };
    const ArgumentMode = union(enum) { normal, snapshot, call: DefaultBinding, stream: DefaultBinding };

    fn lowerGivenArgument(self: *Lowerer, expression: *const ast.Expr, mode: ArgumentMode) Error!u32 {
        const existing_slots = self.slots.items.len;
        const value = try self.expr(expression);
        if (value == ir.none and self.typeOf(expression) == .unit) {
            const unit = try self.temp(.unit);
            try self.emit(.{ .op = .const_unit, .a = unit });
            return unit;
        }
        if ((mode == .stream or mode == .snapshot or (mode == .call and mode.call.callee_owned)) and value < existing_slots) {
            const ty = self.slots.items[value];
            // Stream bindings are immutable and retain their cursor identity.
            if (ty == .unit or self.facts.table.desc(ty) == .stream) return value;
            const snapshot = try self.temp(ty);
            try self.copyInto(snapshot, value);
            return snapshot;
        }
        return value;
    }

    fn argumentsWithMode(self: *Lowerer, positional: []const *ast.Expr, named: []const ast.NamedArg, plan: ?[]const check.ArgSource, mode: ArgumentMode) Error![]const u32 {
        const given = try self.arena.alloc(u32, positional.len);
        const by_name = try self.arena.alloc(u32, named.len);
        var pi: usize = 0;
        var ni: usize = 0;
        while (pi < positional.len or ni < named.len) {
            if (ni == named.len or (pi < positional.len and positional[pi].span.start < named[ni].span.start)) {
                const arg = positional[pi];
                if (arg.kind == .spread or arg.kind == .named_spread) {
                    const source = try self.expr(if (arg.kind == .spread) arg.kind.spread else arg.kind.named_spread);
                    const snapshot = try self.temp(self.slots.items[source]);
                    try self.copyInto(snapshot, source);
                    given[pi] = snapshot;
                } else {
                    given[pi] = try self.lowerGivenArgument(arg, mode);
                }
                pi += 1;
            } else {
                by_name[ni] = try self.lowerGivenArgument(named[ni].value, mode);
                ni += 1;
            }
        }
        const sources = plan orelse return given;
        const out = try self.arena.alloc(u32, sources.len);
        @memset(out, ir.none);
        // Prepared defaults are bound before any initializer runs.
        switch (mode) {
            .normal, .snapshot => {},
            .call, .stream => |binding| try self.bindPreparedDefaults(sources, out, binding),
        }
        for (sources, out, 0..) |source, *slot, position| slot.* = if (slot.* != ir.none) slot.* else switch (source) {
            .positional => |i| given[i],
            .named => |k| by_name[k],
            .callee_default => ir.none,
            .default => |default| blk: {
                if (mode == .call and mode.call.callee_owned) break :blk ir.none;
                const value = try self.lowerArgumentDefault(default);
                if (mode != .call or value == ir.none) break :blk value;
                const binding = mode.call;
                const parameter = binding.callee.params.len - sources.len + position;
                break :blk try self.materializeCallArgument(value, binding.callee, parameter, try self.span(default.span), .parameter_default);
            },
            .empty_collection => |ty| blk: {
                const result = try self.temp(irType(ty));
                try self.emit(.{ .op = if (self.facts.table.isList(ty)) .list_new else .map_new, .a = result, .b = try self.list(&.{}) });
                break :blk result;
            },
            .spread_field => |field| blk: {
                const record = self.slots.items[given[field.argument]];
                const result = try self.temp(self.facts.table.desc(record).record[field.field].ty);
                try self.emit(.{ .op = .field_get, .a = result, .b = given[field.argument], .c = field.field, .span = try self.span(positional[field.argument].span) });
                break :blk result;
            },
            .rest => |rest| blk: {
                const list_type = if (mode == .call) mode.call.callee.params[mode.call.callee.params.len - 1] else rest.ty;
                const rest_slot = try self.temp(irType(list_type));
                var has_spread = false;
                for (positional[rest.start..]) |arg| if (arg.kind == .spread) {
                    has_spread = true;
                    break;
                };
                if (has_spread) {
                    try self.emit(.{ .op = .list_new, .a = rest_slot, .b = try self.list(&.{}) });
                    for (positional[rest.start..], given[rest.start..]) |arg, value| {
                        const piece = if (arg.kind == .spread) value else piece: {
                            const single = try self.temp(irType(list_type));
                            try self.emit(.{ .op = .list_new, .a = single, .b = try self.list(&.{value}) });
                            break :piece single;
                        };
                        try self.emit(.{ .op = .list_extend, .a = rest_slot, .b = piece });
                    }
                } else try self.emit(.{ .op = .list_new, .a = rest_slot, .b = try self.list(given[rest.start..]) });
                break :blk rest_slot;
            },
        };
        return out;
    }

    fn lowerArgumentDefault(self: *Lowerer, default: *const ast.Expr) Error!u32 {
        if (self.recovery) |recovery| if (recovery.retry) {
            try self.diags.add(.{ .code = "zxsh.unsupported", .message = "evaluating an omitted parameter default in a retry attempt is not supported by zxsh yet", .span = default.span, .label = "unsupported" });
            return error.Reported;
        };
        const locals = self.facts.default_locals.get(default.id);
        const has_locals = locals != null and !locals.?.items;
        const owner = if (self.pending_default_return) |target| owner: {
            const info = self.facts.funcs[self.facts.instances.items[target.owner].func];
            for (info.decl.params) |parameter| if (parameter.default == default) break :owner target.owner;
            break :owner null;
        } else null;
        const can_frame = if (has_locals or self.default_depth >= 8) try self.canFrameDefault(default) else false;
        if (has_locals and (owner == null or !can_frame)) {
            try self.diags.add(.{ .code = "zxsh.unsupported", .message = "local bindings in this parameter default are not supported by zxsh yet", .span = default.span, .label = "unsupported" });
            return error.Reported;
        }
        if (can_frame) {
            const ty = self.typeOf(default);
            const result = try self.temp(ty);
            const instruction = self.here();
            try self.emit(.{ .op = .call, .a = result, .b = ir.none, .c = try self.list(&.{}), .span = try self.span(default.span) });
            try self.default_frames.append(self.arena, .{ .parent = @intCast(self.functions.items.len), .instruction = instruction, .value = default, .ty = ty, .owner = owner });
            return result;
        }
        // Lowering the block of a comprehension takes far more stack.
        const limit = if (locals == null) self.inline_defaults.len else 12;
        if (self.default_depth >= limit or std.mem.indexOfScalar(*const ast.Expr, self.inline_defaults[0..self.default_depth], default) != null) {
            try self.diags.add(.{ .code = "zxsh.unsupported", .message = "deeply nested parameter defaults are not supported by zxsh yet", .span = default.span, .label = "unsupported" });
            return error.Reported;
        }
        self.inline_defaults[self.default_depth] = default;
        self.default_depth += 1;
        defer self.default_depth -= 1;
        const saved_return = self.active_default_return;
        self.active_default_return = self.pending_default_return;
        defer self.active_default_return = saved_return;
        if (self.active_default_return) |target| target.recovery = self.recovery;
        const saved_items = self.default_items;
        defer self.default_items = saved_items;
        try self.beginDefaultItems(default);
        const start = self.here();
        const value = try self.expr(default);
        if (self.here() != start and self.inPlainDefault()) try self.plain_defaults.append(self.arena, .{ .start = start, .len = self.here() - start });
        if (value != ir.none or self.typeOf(default) != .unit) return value;
        const unit = try self.temp(.unit);
        try self.emit(.{ .op = .const_unit, .a = unit });
        return unit;
    }

    fn preparedUnsignedDefault(self: *const Lowerer, callee: check.Instance, value: *const ast.Expr) ?check.ConstValue {
        if (self.facts.funcs[callee.func].scheme != null) return null;
        return self.facts.prepared_uint_defaults.get(value.id);
    }

    fn bindPreparedDefaults(self: *Lowerer, sources: []const check.ArgSource, out: []u32, binding: DefaultBinding) Error!void {
        const parameters = self.facts.funcs[binding.callee.func].decl.params;
        // A caller with an already bound positional prefix can pass just the omitted suffix.
        const first = parameters.len - sources.len;
        for (sources, out, first..) |source, *slot, index| {
            const default = switch (source) {
                .default => |value| value,
                .callee_default => parameters[index].default orelse continue,
                else => continue,
            };
            const value = self.preparedUnsignedDefault(binding.callee, default) orelse continue;
            const argument = try self.constantValue(value);
            slot.* = try self.materializeCallArgument(argument, binding.callee, index, binding.span, if (binding.use_caller_span) .dynamic_call else .supplied);
        }
    }

    fn guardUint(self: *Lowerer, input: u32, expected: ir.Type, at: Span) Error!u32 {
        return self.guardUintAt(input, expected, at, .value);
    }

    fn guardUintAt(self: *Lowerer, input: u32, expected: ir.Type, at: Span, site: enum { value, yield, delegation }) Error!u32 {
        if (expected != .uint or input == ir.none or self.slots.items[input] != .int) return input;
        const converted = try self.temp(.uint);
        const message = try self.string(if (site == .value) "value violates UInt constraint in UInt" else "yield violates UInt constraint in UInt");
        try self.emit(.{ .op = .require_uint, .a = converted, .b = input, .c = message + 2, .d = if (site == .yield) ir.constraint_caller_span else ir.none, .span = try self.span(at) });
        return converted;
    }

    fn enumConstant(self: *Lowerer, ty: ir.Type, variant: u32) Error!u32 {
        const slot = try self.temp(ty);
        try self.ints.append(self.arena, variant);
        try self.emit(.{ .op = .const_int, .a = slot, .b = @intCast(self.ints.items.len - 1) });
        return slot;
    }

    fn enumPayload(self: *Lowerer, e: *const ast.Expr, variant: u32, args: []const *ast.Expr) Error!u32 {
        const ty = self.typeOf(e);
        if (args.len == 0) return self.enumConstant(ty, variant);
        const fields = self.facts.table.desc(ty).enumeration.payloads.?[variant];
        const values = try self.arena.alloc(u32, args.len);
        // The constructor validates the payload after every operand has run.
        for (args, values) |arg, *slot| slot.* = try self.lowerGivenArgument(arg, .snapshot);
        for (args, values, fields) |arg, *slot, field| slot.* = try self.guardUint(slot.*, field, arg.span);
        const result = try self.temp(ty);
        try self.emit(.{ .op = .enum_new, .a = result, .b = variant, .c = try self.list(values), .span = try self.span(e.span) });
        return result;
    }

    fn errorPayload(self: *Lowerer, variant: types.ErrorVariant, args: []const *ast.Expr, named: []const ast.NamedArg, plan: ?[]const check.ArgSource) Error!u32 {
        const spread = if (plan) |sources| for (sources) |source| {
            if (source == .spread_field) break true;
        } else false else false;
        const values = try self.arena.dupe(u32, try self.argumentsWithMode(args, named, plan, if (spread) .snapshot else .normal));
        for (values, variant.fields, 0..) |*value, field, position| {
            if (field.ty != .uint or self.slots.items[value.*] != .int) continue;
            const argument = if (plan) |sources| switch (sources[position]) {
                .positional => |index| args[index],
                .named => |index| named[index].value,
                .spread_field => |spread_field| args[spread_field.argument],
                else => unreachable,
            } else args[position];
            value.* = try self.guardUint(value.*, field.ty, argument.span);
        }
        return self.list(values);
    }

    fn construct(self: *Lowerer, e: *const ast.Expr, positional: []const *ast.Expr, named: []const ast.NamedArg) Error!u32 {
        const fields = self.facts.table.desc(self.typeOf(e)).record;
        const plan = try self.arena.dupe(check.ArgSource, self.facts.constructs.get(e.id).?);
        for (plan, fields) |*source, field| {
            if (source.* == .empty_collection and self.facts.table.isOpen(source.empty_collection)) source.* = .{ .empty_collection = field.ty };
        }
        const values = try self.arena.dupe(u32, try self.arguments(positional, named, plan));
        const dst = try self.temp(self.typeOf(e));
        for (values, fields) |*value, field| {
            const view = self.facts.table.view();
            const held = self.slots.items[value.*];
            const wanted = view.present(field.ty);
            const nested = held != field.ty and view.recordUintConvertible(held, wanted);
            if (!nested and (wanted != .uint or held != .int)) continue;
            const name = switch (e.kind) {
                .call => |call| call.callee,
                .method => |method| method.name,
                else => unreachable,
            };
            if (nested) {
                value.* = try self.convertRecordUint(value.*, wanted, e.span, try std.fmt.allocPrint(self.arena, "value violates UInt constraint in {s}", .{name}));
                continue;
            }
            const message = try self.string(try std.fmt.allocPrint(self.arena, "value violates UInt constraint in {s}", .{name}));
            const converted = try self.temp(.uint);
            try self.emit(.{ .op = .require_uint, .a = converted, .b = value.*, .c = message + 2, .span = try self.span(e.span) });
            value.* = converted;
        }
        try self.emit(.{ .op = .record_new, .a = dst, .b = try self.list(values) });
        return dst;
    }

    fn materializeCallArguments(self: *Lowerer, given: []const u32, callee: check.Instance, where: u32, plan: ?[]const check.ArgSource) Error![]u32 {
        const args = try self.arena.dupe(u32, given);
        for (args, 0..) |*arg, i| {
            if (arg.* == ir.none) continue;
            if (plan) |sources| if (sources[i] == .default) continue;
            arg.* = try self.materializeCallArgument(arg.*, callee, i, where, .supplied);
        }
        return args;
    }

    fn materializeCallArgument(self: *Lowerer, arg: u32, callee: check.Instance, index: usize, where: u32, origin: enum { supplied, parameter_default, dynamic_call }) Error!u32 {
        const param = callee.params[index];
        const arg_type = self.slots.items[arg];
        const span_mode = if (origin == .dynamic_call) ir.constraint_caller_span else ir.none;
        const view = self.facts.table.view();
        if (self.facts.funcs[callee.func].decl.params[index].ty) |annotation| {
            if (self.isFsEntryList(param)) {
                const message = try self.string(try std.fmt.allocPrint(self.arena, "lowered call expected {s}, found List", .{try fsEntryListName(self.arena, annotation)}));
                try self.emit(.{ .op = .require_fs_entry_list, .a = arg, .b = message, .d = span_mode, .span = where });
            }
        }
        if (view.nominal(arg_type) != null and view.recordWidthFits(arg_type, view.present(param))) {
            const converted = try self.temp(param);
            try self.emit(.{ .op = .record_view, .a = converted, .b = arg });
            return converted;
        }
        if (arg_type != param and self.facts.table.view().recordUintConvertible(arg_type, param)) {
            const name = if (self.facts.funcs[callee.func].decl.params[index].ty) |ty| ty.name else "Record";
            const subject = if (origin == .parameter_default) "parameter default" else "lowered call";
            const message = try self.string(try std.fmt.allocPrint(self.arena, "{s} expected {s}, found Record", .{ subject, name }));
            const converted = try self.temp(param);
            try self.emit(.{ .op = .require_uint_record, .a = converted, .b = arg, .c = message, .d = span_mode, .span = where });
            return converted;
        }
        if (self.facts.table.view().present(param) == .uint and arg_type == .int) {
            const subject = if (origin == .parameter_default) "parameter default" else "lowered call";
            const expected = if (param == .uint) "UInt" else "UInt?";
            const message = try self.string(try std.fmt.allocPrint(self.arena, "{s} expected {s}, found Int", .{ subject, expected }));
            const converted = try self.temp(.uint);
            try self.emit(.{ .op = .require_uint, .a = converted, .b = arg, .c = message + 2, .d = span_mode, .span = where });
            return converted;
        }
        return arg;
    }

    fn callFunc(self: *Lowerer, e: *const ast.Expr, call_args: []const *ast.Expr, named: []const ast.NamedArg) Error!u32 {
        const specialized = if (self.instance) |instance| instance.calls.get(e.id) else null;
        const target = specialized orelse if (self.facts.generic_calls.contains(e.id))
            self.facts.entry_instances.get(e.id).?
        else
            self.facts.function_instances[self.facts.calls[e.id]];
        return self.callFuncTarget(e, call_args, named, target);
    }

    fn callbackPlan(self: *Lowerer, e: *const ast.Expr, callee: check.Instance) Error![]const check.ArgSource {
        const parameters = self.facts.funcs[callee.func].decl.params;
        const call = e.kind.call;
        const plan = try self.arena.alloc(check.ArgSource, parameters.len);
        for (plan, parameters) |*source, parameter| source.* = if (parameter.default) |default| .{ .default = default } else .callee_default;
        if (call.named.len == 1) {
            for (parameters, 0..) |parameter, position| {
                if (std.mem.eql(u8, parameter.name, call.named[0].name)) plan[position] = .{ .named = 0 };
            }
        } else {
            for (plan[0..call.args.len], 0..) |*source, position| source.* = .{ .positional = @intCast(position) };
        }
        return plan;
    }

    fn callFuncTarget(self: *Lowerer, e: *const ast.Expr, call_args: []const *ast.Expr, named: []const ast.NamedArg, target: u32) Error!u32 {
        const callee = self.facts.instances.items[target];
        const index = callee.func;
        const positional = self.facts.expanded_calls.get(e.id) orelse call_args;
        const stream_scope = for (positional) |argument| {
            if (self.facts.pipeline_stream_arguments.contains(argument.id)) break true;
        } else false;
        const stream_span = if (stream_scope) try self.span(e.span) else ir.none;
        if (stream_scope) {
            try self.emit(.{ .op = .scope_enter, .span = stream_span });
            self.cleanup_depth += 1;
        }
        defer if (stream_scope) { self.cleanup_depth -= 1; };
        const plan = if (self.facts.callback_calls.contains(e.id)) try self.callbackPlan(e, callee) else self.facts.call_plans.get(e.id);
        const ret = irType(callee.ret);
        const call_result = if (ret == .unit and self.facts.implicit_unit_results.contains(e.id)) self.typeOf(e) else ret;
        const dst = if (call_result == .unit) ir.none else try self.temp(call_result);
        var default_return: DefaultReturn = .{ .result = dst, .ret = call_result, .owner = target, .call_span = e.span, .cleanup_depth = self.cleanup_depth };
        const saved_default_return = self.pending_default_return;
        self.pending_default_return = &default_return;
        defer self.pending_default_return = saved_default_return;
        for (callee.params, 0..) |ty, i| if (self.owesUnit(irType(ty))) {
            const source: check.ArgSource = if (plan) |sources| source: {
                const first = callee.params.len - sources.len;
                break :source if (i < first) .callee_default else sources[i - first];
            } else .{ .positional = @intCast(i) };
            switch (source) {
                .positional => |k| if (k < positional.len) try self.markValue(positional[k], .statement),
                .named => |k| try self.markValue(named[k].value, .statement),
                else => {},
            }
        };
        const callee_owned = if (plan) |sources| owned: {
            for (sources) |source| if (source == .default)
                break :owned self.ownsCallDefaults(self.facts.funcs[index], callee);
            break :owned false;
        } else false;
        const initial_args = if (self.facts.main_spreads.get(e.id)) |script_args| blk: {
            const source = try self.expr(positional[0].kind.spread);
            const info = self.facts.funcs[index];
            break :blk try self.mainArguments(info.decl, info.params, source, if (script_args) self.entry_status_span else e.span, !script_args);
        } else try self.argumentsWithMode(positional, named, plan, .{ .call = .{
            .callee = callee,
            .span = try self.span(e.span),
            .callee_owned = callee_owned,
        } });
        const args = try self.materializeCallArguments(initial_args, callee, try self.span(e.span), plan);
        if (self.facts.contract_calls.get(e.id)) |params| {
            // Narrow at the call boundary, keeping the target's verified ABI.
            for (args, callee.params, params) |*arg, ty, declared| {
                if (arg.* == ir.none or ty == declared or ty == .any or self.slots.items[arg.*] == ty) continue;
                const input = if (self.slots.items[arg.*] == .any) arg.* else blk: {
                    const erased = try self.temp(.any);
                    try self.copyInto(erased, arg.*);
                    break :blk erased;
                };
                const checked = try self.temp(ty);
                try self.emit(.{ .op = .any_require, .a = checked, .b = input, .c = @intFromEnum(ir.SchemaCheck.require), .d = ir.schema_call_argument, .span = try self.spanPair(e.span, e.span) });
                arg.* = checked;
            }
        }
        const observes_result = self.facts.table.view().observesFailure(call_result) and self.observesResult(e);
        try self.emit(.{ .op = .call, .a = dst, .b = target + 1, .c = try self.list(args), .d = if (observes_result) ir.call_observe_result else ir.none, .span = try self.span(e.span) });
        for (default_return.exits.items) |exit| self.patchTarget(exit, self.here());
        if (stream_scope) try self.leaveWithValue(dst, stream_span);
        if (self.facts.callback_calls.contains(e.id)) {
            const expected = self.typeOf(e);
            const desc = self.facts.table.desc(expected);
            const returned = self.facts.table.desc(ret);
            if (desc == .result and returned != .result and returned != .typed_result) {
                const result = try self.temp(expected);
                try self.emit(.{ .op = .result_ok, .a = result, .b = dst });
                return result;
            }
        }
        return dst;
    }

    fn envInt(self: *Lowerer, expression: *const ast.Expr, dst: u32, spans: u32) Error!void {
        const args = expression.kind.method.args;
        const name = try self.expr(args[0]);
        const fallback = if (args.len == 2) try self.expr(args[1]) else try self.constInt(0);
        try self.emit(.{ .op = .env_int, .a = dst, .b = name, .c = fallback, .span = spans });
    }

    fn testScript(self: *Lowerer, expression: *const ast.Expr, dst: u32, spans: u32) Error!void {
        const plan = self.facts.test_scripts.get(expression.id).?;
        var operands: [10]u32 = @splat(ir.none);
        var remaining = [_]?*const ast.Expr{ plan.ctx, plan.source, plan.status, plan.stdout, plan.stderr, plan.args, plan.name, plan.env, plan.stdin, plan.tool_args };
        for (0..remaining.len) |_| {
            var next: ?usize = null;
            for (remaining, 0..) |arg, i| {
                if (arg) |a| if (next == null or a.span.start < remaining[next.?].?.span.start) {
                    next = i;
                };
            }
            const i = next orelse break;
            operands[i] = try self.expr(remaining[i].?);
            remaining[i] = null;
        }
        const extended = plan.kind == .run_xsht_trace or plan.env != null or plan.stdin != null or plan.tool_args != null;
        const kind: ir.TestScriptKind = if (!extended and plan.kind == .run_xsh) .run_script else plan.kind;
        const result = self.facts.table.desc(self.slots.items[dst]) == .result;
        try self.emit(.{
            .op = if (extended) .test_script_io else .test_script,
            .a = dst,
            .b = try self.list(if (extended) &operands else operands[0..7]),
            .c = @intFromEnum(kind),
            .d = if (result and kind == .expect) @intFromEnum(self.facts.assertion_error.?) else ir.none,
            .span = spans,
        });
    }

    fn testTemp(self: *Lowerer, e: *const ast.Expr, dst: u32, spans: u32) Error!void {
        const plan = self.facts.test_temps.get(e.id).?;
        var operands: [3]u32 = @splat(ir.none);
        var remaining = plan.args;
        for (0..3) |_| {
            var next: ?usize = null;
            for (remaining, 0..) |arg, i| {
                if (arg) |a| {
                    if (next == null or a.span.start < remaining[next.?].?.span.start) next = i;
                }
            }
            const i = next orelse break;
            operands[i] = try self.expr(remaining[i].?);
            remaining[i] = null;
        }
        try self.emit(.{ .op = .test_temp, .a = dst, .b = try self.list(&operands), .c = @intFromEnum(plan.kind), .span = spans });
    }

    fn testStop(self: *Lowerer, e: *const ast.Expr, m: anytype) Error!u32 {
        const message = if (m.args.len == 1) try self.expr(m.args[0]) else try self.constStr("test skipped");
        try self.emit(.{ .op = .test_stop, .a = message, .b = 0, .span = try self.span(e.span) });
        return ir.none;
    }

    /// Two consecutive spans, for an instruction that reports both where a
    /// call failed and the `?` that propagated it.
    fn spanPair(self: *Lowerer, origin: Span, at: Span) Error!u32 {
        const index = try self.span(origin);
        _ = try self.span(at);
        return index;
    }

    /// A final top-level value's location includes its line ending.
    fn spanThroughLine(self: *Lowerer, s: Span) Error!u32 {
        var end = s.end;
        const t = self.source.text;
        while (end < t.len and t[end] != '\n') end += 1;
        if (end < t.len) end += 1;
        return self.span(.{ .start = s.start, .end = end });
    }

    fn spanThroughLinePair(self: *Lowerer, origin: Span, at: Span) Error!u32 {
        var end = at.end;
        const text = self.source.text;
        while (end < text.len and text[end] != '\n') end += 1;
        if (end < text.len) end += 1;
        return self.spanPair(origin, .{ .start = at.start, .end = end });
    }

    fn spanStatementEnd(self: *Lowerer, s: Span) Error!u32 {
        var end = s.end;
        const text = self.source.text;
        while (end < text.len and (text[end] == ' ' or text[end] == '\t' or text[end] == '\r')) end += 1;
        if (end == text.len) return self.span(s);
        switch (text[end]) {
            '\n', ';' => end += 1,
            '#' => {},
            else => return self.span(s),
        }
        return self.span(.{ .start = s.start, .end = end });
    }

    fn spanAssignment(self: *Lowerer, s: Span) Error!u32 {
        var end = s.end;
        const text = self.source.text;
        while (end < text.len and (text[end] == ' ' or text[end] == '\t')) : (end += 1) {}
        if (end < text.len and (text[end] == ';' or text[end] == '\n')) return self.span(.{ .start = s.start, .end = end + 1 });
        return self.span(s);
    }

    fn emitResultFacetTest(self: *Lowerer, value: u32, name: []const u8, dst: u32) Error!void {
        if (ir.ErrorFacet.fromName(name)) |facet| {
            try self.emit(.{ .op = .is_result_error_facet, .a = dst, .b = value, .c = @intFromEnum(facet) });
        } else {
            try self.emit(.{ .op = .is_result_error_named_facet, .a = dst, .b = value, .c = try self.string(name) });
        }
    }

    fn string(self: *Lowerer, bytes: []const u8) Error!u32 {
        const index: u32 = @intCast(self.strings.items.len);
        try self.strings.append(self.arena, bytes);
        return index;
    }

    fn list(self: *Lowerer, slots: []const u32) Error!u32 {
        const index: u32 = @intCast(self.extra.items.len);
        try self.extra.append(self.arena, @intCast(slots.len));
        try self.extra.appendSlice(self.arena, slots);
        return index;
    }

    fn constStr(self: *Lowerer, bytes: []const u8) Error!u32 {
        const slot = try self.temp(.str);
        try self.emit(.{ .op = .const_str, .a = slot, .b = try self.string(bytes) });
        return slot;
    }

    fn writePolyIndex(self: *Lowerer, reference: check.Ref, branch: check.PolyBranch, at: Span) Error!void {
        const offset = try self.constInt(branch.offset);
        const nested = branch.nested orelse return self.write(reference, offset);
        const index = try self.temp(.int);
        try self.emit(.{ .op = .add, .a = index, .b = try self.read(nested, at), .c = offset, .span = try self.span(at) });
        try self.write(reference, index);
    }

    fn constInt(self: *Lowerer, value: i64) Error!u32 {
        return self.integerLiteral(.int, value);
    }

    /// A value on its way into a list or queue, with its integers checked
    /// where the item type asks for UInt.
    fn pushedItem(self: *Lowerer, argument: *const ast.Expr, wanted: ir.Type) Error!u32 {
        const item = try self.dataExpr(argument);
        const view = self.facts.table.view();
        if (view.present(wanted) == .uint and self.slots.items[item] == .int) {
            const converted = try self.temp(.uint);
            const message = try self.string("value violates UInt constraint in UInt");
            try self.emit(.{ .op = .require_uint, .a = converted, .b = item, .c = message + 2, .span = try self.span(argument.span) });
            return converted;
        }
        if (self.slots.items[item] != wanted and view.recordUintConvertible(self.slots.items[item], wanted))
            return self.convertRecordUint(item, wanted, argument.span, "value violates UInt constraint in List[Record]");
        return item;
    }

    fn integerLiteral(self: *Lowerer, ty: ir.Type, value: i64) Error!u32 {
        const slot = try self.temp(ty);
        try self.ints.append(self.arena, value);
        try self.emit(.{ .op = .const_int, .a = slot, .b = @intCast(self.ints.items.len - 1) });
        return slot;
    }

    fn constData(self: *Lowerer, bytes: []const u8, ty: ir.Type) Error!u32 {
        const slot = try self.temp(ty);
        try self.emit(.{ .op = .const_str, .a = slot, .b = try self.string(bytes) });
        return slot;
    }

    fn constRegex(self: *Lowerer, bytes: []const u8) Error!u32 {
        const slot = try self.temp(.regex);
        try self.emit(.{ .op = .const_str, .a = slot, .b = try self.string(bytes) });
        return slot;
    }

    fn staticErrorTypeTest(self: *Lowerer, tested: ir.Type, value: ir.Type) bool {
        const value_desc = self.facts.table.desc(value);
        if (value_desc != .failure and value_desc != .error_family) return false;
        return switch (self.facts.table.desc(tested)) {
            .failure => true,
            .error_family => tested == value,
            else => false,
        };
    }

    fn typeOf(self: *Lowerer, e: *const ast.Expr) ir.Type {
        if (self.opened_guard) |guard| if (guard.call == e.id) return guard.item;
        if (self.opened_input == e.id) return (self.facts.pipeline_results.get(e.id) orelse self.facts.receiver_results.get(e.id).?).result;
        const ty = if (self.instance) |instance| instance.types.get(e.id) orelse self.facts.types[e.id] else self.facts.types[e.id];
        std.debug.assert(!self.facts.table.isOpen(ty));
        return irType(ty);
    }

    fn isFsEntryList(self: *Lowerer, ty: ir.Type) bool {
        const view = self.facts.table.view();
        const descriptor = view.desc(ty);
        return descriptor == .list and fs_root_contract.matchesRecord(fs_root_contract.MetadataField, view, descriptor.list);
    }

    fn beginDefaultItems(self: *Lowerer, default: *const ast.Expr) Error!void {
        const range = self.facts.default_locals.get(default.id) orelse return;
        const slots = try self.arena.alloc(u32, range.count);
        for (slots, range.start..) |*slot, local| {
            const ty = self.facts.funcs[range.func].locals.items[local];
            if (ty == .poison or self.facts.table.isOpen(ty)) {
                try self.diags.add(.{ .code = "zxsh.unsupported", .message = "local bindings in this parameter default are not supported by zxsh yet", .span = default.span, .label = "unsupported" });
                return error.Reported;
            }
            slot.* = try self.temp(irType(ty));
        }
        self.default_items = .{ .start = range.start, .slots = slots };
    }

    /// A default is lowered into its caller, where the slots of its own
    /// comprehension items are taken by the caller's locals.
    fn itemSlot(self: *const Lowerer, local: u32) u32 {
        const items = self.default_items orelse return local;
        return if (local >= items.start and local - items.start < items.slots.len) items.slots[local - items.start] else local;
    }

    /// The slot holding a binding's value; `at` is where it is read.
    fn read(self: *Lowerer, ref: check.Ref, at: Span) Error!u32 {
        switch (ref) {
            .module, .callable => unreachable,
            .local => |local| {
                const slot = self.itemSlot(local);
                if (slot != local) return slot;
                if (self.parallel_captures) |captures| if (slot < captures.item) {
                    try ParallelCaptures.append(&captures.locals, self.arena, slot);
                };
                return slot;
            },
            .global => |g| {
                if (self.parallel_captures) |captures| try ParallelCaptures.append(&captures.globals, self.arena, g);
                if (self.frame_captures) |captures| try ParallelCaptures.append(captures, self.arena, g);
                if (self.default_depth != 0) try ParallelCaptures.append(&self.default_captures, self.arena, g);
                if (self.collecting_prologue_captures) try ParallelCaptures.append(&self.prologue_captures, self.arena, g);
                const slot = try self.temp(irType(self.facts.globals.items[g]));
                try self.emit(.{ .op = .load_global, .a = slot, .b = g, .span = try self.span(at) });
                return slot;
            },
            .constant => |index| return self.constantValue(self.facts.constants.items[index]),
        }
    }

    const ConstantAggregate = struct { ty: ir.Type, address: usize };
    const ConstantSlots = std.AutoHashMapUnmanaged(ConstantAggregate, u32);

    fn constantValue(self: *Lowerer, value: check.ConstValue) Error!u32 {
        var slots: ConstantSlots = .empty;
        defer slots.deinit(self.arena);
        return self.materializeConstant(value, &slots, 0);
    }

    fn materializeConstant(self: *Lowerer, value: check.ConstValue, slots: *ConstantSlots, depth: usize) Error!u32 {
        std.debug.assert(depth <= types.max_type_depth);
        return switch (value) {
            .record, .list, .map => blk: {
                const aggregate: struct { ty: ir.Type, values: []const check.ConstValue } = switch (value) {
                    .record => |record| .{ .ty = record.ty, .values = record.values },
                    .list => |items| .{ .ty = items.ty, .values = items.values },
                    .map => |map| .{ .ty = map.ty, .values = map.entries },
                    else => unreachable,
                };
                const key: ConstantAggregate = .{ .ty = aggregate.ty, .address = @intFromPtr(aggregate.values.ptr) };
                if (slots.get(key)) |slot| break :blk slot;
                const operands = try self.arena.alloc(u32, aggregate.values.len);
                for (aggregate.values, operands) |item, *operand| {
                    operand.* = try self.materializeConstant(item, slots, depth + 1);
                }
                const dst = try self.temp(aggregate.ty);
                try self.emit(.{ .op = switch (value) { .record => .record_new, .list => .list_new, .map => .map_new, else => unreachable }, .a = dst, .b = try self.list(operands) });
                try slots.put(self.arena, key, dst);
                break :blk dst;
            },
            .optional => |optional| blk: {
                const item = if (optional.value) |present| try self.materializeConstant(present.*, slots, depth + 1) else try self.materializeConstant(.null, slots, depth + 1);
                const result = try self.temp(optional.ty);
                try self.emit(.{ .op = .copy, .a = result, .b = item });
                break :blk result;
            },
            .set => |set| blk: {
                const dst = try self.temp(set.ty);
                if (set.values.len == 0) {
                    try self.emit(.{ .op = .set_empty, .a = dst });
                    break :blk dst;
                }
                const source = try self.materializeConstant(.{ .list = .{ .ty = set.list, .values = set.values } }, slots, depth);
                try self.emit(.{ .op = .set_from_list, .a = dst, .b = source });
                break :blk dst;
            },
            .enum_value => |v| blk: {
                const slot = try self.temp(v.ty);
                if (v.payload.len == 0) {
                    try self.ints.append(self.arena, v.index);
                    try self.emit(.{ .op = .const_int, .a = slot, .b = @intCast(self.ints.items.len - 1) });
                } else {
                    const operands = try self.arena.alloc(u32, v.payload.len);
                    for (v.payload, operands) |item, *operand| operand.* = try self.materializeConstant(item, slots, depth + 1);
                    try self.emit(.{ .op = .enum_new, .a = slot, .b = v.index, .c = try self.list(operands) });
                }
                break :blk slot;
            },
            .null => blk: {
                const slot = try self.temp(.null);
                try self.emit(.{ .op = .const_null, .a = slot });
                break :blk slot;
            },
            .int => |v| blk: {
                const slot = try self.temp(.int);
                try self.ints.append(self.arena, v);
                try self.emit(.{ .op = .const_int, .a = slot, .b = @intCast(self.ints.items.len - 1) });
                break :blk slot;
            },
            .float => |v| blk: {
                const slot = try self.temp(.float);
                try self.ints.append(self.arena, @bitCast(v));
                try self.emit(.{ .op = .const_float, .a = slot, .b = @intCast(self.ints.items.len - 1) });
                break :blk slot;
            },
            .uint, .duration => |v| blk: {
                const ty: ir.Type = if (value == .uint) .uint else .duration;
                const slot = try self.temp(ty);
                try self.ints.append(self.arena, @bitCast(v));
                try self.emit(.{ .op = .const_unsigned, .a = slot, .b = @intCast(self.ints.items.len - 1) });
                break :blk slot;
            },
            .boolean => |v| blk: {
                const slot = try self.temp(.bool);
                try self.emit(.{ .op = .const_bool, .a = slot, .b = @intFromBool(v) });
                break :blk slot;
            },
            .str => |v| self.constStr(v),
            .bytes => |v| self.constData(v, .bytes),
            .path => |v| self.constData(v, .path),
            .regex => |v| self.constRegex(v),
            .uint_list => |v| blk: {
                var items: std.ArrayList(u32) = .empty;
                for (v.values) |number| {
                    const slot = try self.temp(.uint);
                    try self.ints.append(self.arena, @bitCast(number));
                    try self.emit(.{ .op = .const_unsigned, .a = slot, .b = @intCast(self.ints.items.len - 1) });
                    try items.append(self.arena, slot);
                }
                const result = try self.temp(v.ty);
                try self.emit(.{ .op = .list_new, .a = result, .b = try self.list(items.items) });
                break :blk result;
            },
        };
    }

    /// The variable that this method call reads its receiver from and is assigned to, when nothing
    /// can fail or observe it between the call and the assignment.
    fn rebound(self: *Lowerer, e: *const ast.Expr, receiver_expr: *const ast.Expr, receiver: u32, existing_slots: usize) ?check.Ref {
        const rebinding = if (self.rebinding) |*value| value else return null;
        if (rebinding.call != e.id or receiver_expr.kind != .name) return null;
        if (!std.meta.eql(self.facts.refs[receiver_expr.id], rebinding.ref)) return null;
        const ty = self.slots.items[receiver];
        if (ty != self.typeOf(e)) return null;
        switch (rebinding.ref) {
            // Arguments that assign variables made the receiver a copy.
            .local => |slot| if (receiver != slot or self.slot_depths.items[slot] < self.context_depth) return null,
            .global => |g| if (receiver < existing_slots or self.context_depth != 0 or
                irType(self.facts.globals.items[g]) != ty or self.facts.table.desc(ty) == .nonempty) return null,
            .constant, .module, .callable => return null,
        }
        return rebinding.ref;
    }

    /// The rebinding of `ref` to `value`. The chained map updates in `x = x.set(…).set(…)` are made as
    /// one, when nothing that follows the first can fail or read the variable: a stop between two
    /// updates would show cleanup a map that the script never made.
    fn rebindingOf(self: *Lowerer, value: *const ast.Expr, ref: check.Ref, at: Span) Error!Rebinding {
        const whole: Rebinding = .{ .call = value.id, .ref = ref, .span = at };
        var rest: std.ArrayList(*const ast.Expr) = .empty;
        var link = value;
        while (link.kind == .method and self.isMapSet(link)) : (link = link.kind.method.receiver) {
            const args = link.kind.method.args;
            if (link.kind.method.receiver.kind == .name) {
                std.mem.reverse(*const ast.Expr, rest.items);
                return .{ .call = link.id, .ref = ref, .span = at, .rest = rest.items };
            }
            const map = switch (self.facts.table.desc(self.typeOf(link))) {
                .map => |map| map,
                else => return whole,
            };
            if (args.len != 2 or !self.plainArgument(args[0], map.key, ref) or !self.plainArgument(args[1], map.value, ref)) return whole;
            try rest.append(self.arena, link);
        }
        return whole;
    }

    fn isMapSet(self: *const Lowerer, e: *const ast.Expr) bool {
        return (self.facts.inferred_methods.get(e.id) orelse self.facts.builtins[e.id]) == .map_set;
    }

    fn plainArgument(self: *Lowerer, e: *const ast.Expr, wanted: ir.Type, ref: check.Ref) bool {
        const ty = self.typeOf(e);
        if (ty != wanted or (ty != .str and ty != .int and ty != .bool)) return false;
        return switch (e.kind) {
            .string, .int, .boolean => true,
            .name => self.facts.refs[e.id] == .local and !std.meta.eql(self.facts.refs[e.id], ref),
            .fstring => |parts| for (parts) |part| {
                if (part == .dollar_name or (part == .expr and !self.plainArgument(part.expr, self.typeOf(part.expr), ref))) break false;
            } else true,
            .binary => |b| b.op == .add and ty == .str and self.plainArgument(b.lhs, .str, ref) and self.plainArgument(b.rhs, .str, ref),
            else => false,
        };
    }

    /// Whether the receiver is what another collection update just made, so that only `receiver`
    /// holds it and the next update of the chain may change it there.
    fn updatesChain(self: *const Lowerer, receiver_expr: *const ast.Expr, receiver: u32, existing_slots: usize, ty: ir.Type) bool {
        if (receiver_expr.kind != .method or receiver < existing_slots or self.slots.items[receiver] != ty) return false;
        return switch (self.facts.inferred_methods.get(receiver_expr.id) orelse self.facts.builtins[receiver_expr.id]) {
            .map_set, .map_push => true,
            else => false,
        };
    }

    /// Emits a collection update on the slot of the variable that takes its result.
    fn emitRebound(self: *Lowerer, ref: check.Ref, slot: u32, inst: ir.Inst) Error!u32 {
        var update = inst;
        update.a = slot;
        if (ref == .global) {
            try self.emit(.{ .op = .check_global_write, .a = ref.global, .span = try self.spanAssignment(self.rebinding.?.span) });
            update.d = ref.global;
        }
        try self.emit(update);
        if (ref == .local and self.cleanup_depth > self.slot_depths.items[slot]) try self.emit(.{ .op = .copy, .a = slot, .b = slot });
        self.rebinding.?.done = true;
        return slot;
    }

    fn write(self: *Lowerer, ref: check.Ref, value: u32) Error!void {
        switch (ref) {
            .local => |slot| if (slot != value) try self.emit(.{ .op = .copy, .a = slot, .b = value }),
            .global => |g| try self.emit(.{ .op = .store_global, .a = g, .b = value }),
            .constant, .module, .callable => unreachable,
        }
    }

    fn assignPlace(self: *Lowerer, statement: *const ast.Stmt, target: *const ast.Expr, op: ast.AssignOp, rhs: *const ast.Expr, ref: check.Ref) Error!void {
        const Step = struct { expr: *const ast.Expr, selector: u32 = ir.none, parent: u32 = ir.none };
        var steps: std.ArrayList(Step) = .empty;
        var cursor = target;
        while (cursor.kind != .name) {
            try steps.append(self.arena, .{ .expr = cursor });
            cursor = switch (cursor.kind) {
                .field => |field| field.target,
                .index => |index| index.target,
                else => unreachable,
            };
        }
        var remaining = steps.items.len;
        while (remaining > 0) {
            remaining -= 1;
            const step = &steps.items[remaining];
            if (step.expr.kind == .index) {
                const index = step.expr.kind.index;
                const parent = self.facts.table.desc(self.typeOf(index.target));
                const selector = if (parent == .map) try self.checkedMapKey(index.index, parent.map.key) else try self.expr(index.index);
                step.selector = try self.temp(if (parent == .list) .int else self.slots.items[selector]);
                try self.emit(.{ .op = .copy, .a = step.selector, .b = selector });
            }
        }
        var value = try self.dataExpr(rhs);
        // A context escape must fail before a deferred action can see a write.
        const outer = ref == .local and self.slot_depths.items[ref.local] < self.context_depth;
        if (!outer and op == .add and ref == .local and steps.items.len == 1 and target.kind == .index and
            self.facts.table.view().isList(self.slots.items[ref.local]) and self.facts.table.view().isList(self.typeOf(target)))
        {
            try self.emit(.{
                .op = .list_set,
                .a = ref.local,
                .b = try self.list(&.{ ref.local, steps.items[0].selector, value }),
                .d = ir.list_set_extend,
                .span = try self.spanAssignment(statement.span),
            });
            if (self.cleanup_depth > self.slot_depths.items[ref.local]) try self.emit(.{ .op = .copy, .a = ref.local, .b = ref.local });
            return;
        }
        if (ref == .global) try self.emit(.{ .op = .check_global_write, .a = ref.global, .span = try self.spanAssignment(statement.span) });
        var current = try self.read(ref, cursor.span);
        remaining = steps.items.len;
        while (remaining > 0) {
            remaining -= 1;
            const step = &steps.items[remaining];
            step.parent = current;
            if (remaining == 0 and op == .set) break;
            const child = try self.temp(self.typeOf(step.expr));
            switch (step.expr.kind) {
                .field => |field| {
                    const position = self.facts.table.view().field(self.slots.items[current], field.name).?;
                    try self.emit(.{ .op = .field_get, .a = child, .b = current, .c = position, .span = try self.spanAssignment(statement.span) });
                },
                .index => try self.emit(.{ .op = if (self.facts.table.desc(self.slots.items[current]) == .map) .map_index else .list_place_get, .a = child, .b = current, .c = step.selector, .span = try self.spanAssignment(statement.span) }),
                else => unreachable,
            }
            current = child;
        }
        const wanted = self.typeOf(target);
        var wrote_in_place = false;
        if (op == .set and self.slots.items[value] != wanted and self.facts.table.view().recordUintConvertible(self.slots.items[value], wanted)) {
            const converted = try self.temp(wanted);
            const message = try self.string("assignment violates UInt constraint in Record");
            try self.emit(.{ .op = .require_uint_record, .a = converted, .b = value, .c = message, .span = try self.spanAssignment(statement.span) });
            value = converted;
        }
        if (op != .set) {
            const operation: ir.Op = if (self.facts.table.view().isList(wanted)) .list_concat else if (wanted == .str) .concat else switch (op) {
                .add => .add,
                .sub => .sub,
                .mul => .mul,
                .div => .div,
                .rem => .rem,
                .set => unreachable,
            };
            const in_place_local = !outer and steps.items.len == 0 and ref == .local and operation == .list_concat and self.slots.items[ref.local] == wanted;
            if (in_place_local) wrote_in_place = true;
            const result = if (in_place_local) ref.local else try self.temp(if (wanted == .uint) .int else wanted);
            try self.emit(.{ .op = operation, .a = result, .b = current, .c = value, .span = if (operation == .list_concat or operation == .concat) ir.none else try self.spanAssignment(statement.span) });
            value = result;
        }
        if (wanted == .uint and self.slots.items[value] == .int) {
            const converted = try self.temp(.uint);
            try self.emit(.{ .op = .require_uint, .a = converted, .b = value, .c = 1, .span = try self.spanAssignment(statement.span) });
            value = converted;
        }
        for (steps.items, 0..) |step, step_index| {
            const parent_type = self.slots.items[step.parent];
            // Nothing between this update and the global's assignment can fail outside a context.
            if (ref == .global and steps.items.len == 1 and step.expr.kind == .index and self.context_depth == 0 and
                self.facts.table.desc(parent_type) == .map and parent_type == irType(self.facts.globals.items[ref.global]))
            {
                return self.emit(.{ .op = .map_set, .a = step.parent, .b = try self.list(&.{ step.parent, step.selector, value }), .d = ref.global, .span = try self.spanAssignment(statement.span) });
            }
            const in_place_local = !outer and step_index + 1 == steps.items.len and ref == .local and step.parent == ref.local and step.expr.kind == .index;
            if (in_place_local) wrote_in_place = true;
            const result = if (in_place_local) ref.local else try self.temp(parent_type);
            switch (step.expr.kind) {
                .field => |field| {
                    const position = self.facts.table.view().field(parent_type, field.name).?;
                    try self.emit(.{ .op = .field_set, .a = result, .b = try self.list(&.{ step.parent, value }), .c = position, .span = try self.spanAssignment(statement.span) });
                },
                .index => try self.emit(.{ .op = if (self.facts.table.desc(parent_type) == .map) .map_set else .list_set, .a = result, .b = try self.list(&.{ step.parent, step.selector, value }), .span = try self.spanAssignment(statement.span) }),
                else => unreachable,
            }
            value = result;
        }
        if (wrote_in_place and self.cleanup_depth -| self.slot_depths.items[ref.local] != 0) {
            try self.emit(.{ .op = .copy, .a = ref.local, .b = ref.local });
        }
        if (outer) return self.emit(.{ .op = .copy, .a = ref.local, .b = value, .span = try self.scopeStatementSpan(statement.span) });
        try self.write(ref, value);
    }

    fn patchTarget(self: *Lowerer, at: u32, target: u32) void {
        const inst = &self.body.items[at];
        switch (inst.op) {
            .jump => inst.a = target,
            else => unreachable,
        }
    }

    // Statements -------------------------------------------------------------

    fn leaveWithValue(self: *Lowerer, value: u32, where: u32) Error!void {
        try self.emit(.{ .op = .scope_leave, .b = ir.scope_value, .d = value, .span = where });
    }

    fn block(self: *Lowerer, b: *const ast.Block) Error!void {
        return self.blockWithLabel(b, ir.none, b.span);
    }

    /// The body of a comprehension, which XSH runs without a look for a stop
    /// signal. It goes on inside the statement that has the comprehension.
    fn comprehensionBody(self: *Lowerer, b: *const ast.Block) Error!void {
        try self.emit(.{ .op = .scope_enter, .span = try self.span(b.span) });
        self.cleanup_depth += 1;
        defer self.cleanup_depth -= 1;
        for (b.stmts) |s| {
            self.inner_stmt = true;
            try self.stmt(s);
        }
        try self.emit(.{ .op = .scope_leave, .b = ir.scope_value, .span = try self.span(b.span) });
    }

    /// The body of an expression that has a value, though the body has none.
    fn valueBody(self: *Lowerer, b: *const ast.Block) Error!void {
        try self.markEnd(b, .value);
        return self.block(b);
    }

    /// Notes what becomes of the value that `s` gives, and of those that blocks
    /// in it end with. A block that owes no value ends with a statement, after
    /// which XSH looks for a stop signal and a time limit.
    fn markTail(self: *Lowerer, s: *const ast.Stmt, use: Tail) Error!void {
        const entry = try self.tails.getOrPut(self.arena, s);
        if (entry.found_existing) return;
        entry.value_ptr.* = use;
        switch (s.kind) {
            .env_scope => |scope| try self.markEnd(scope.body, use),
            .@"with" => |scope| try self.markEnd(scope.body, use),
            .@"if" => |i| {
                try self.markEnd(i.then, use);
                if (i.otherwise) |otherwise| switch (otherwise) {
                    .block => |b| try self.markEnd(b, use),
                    .@"if" => |nested| try self.markTail(nested, use),
                };
            },
            .if_let => |i| {
                try self.markEnd(i.then, use);
                if (i.otherwise) |b| try self.markEnd(b, use);
            },
            .result_match => |m| {
                try self.markTail(m.success, use);
                try self.markTail(m.failure, use);
            },
            .expr => |value| try self.markValue(value, use),
            else => {},
        }
    }

    fn markValue(self: *Lowerer, value: *const ast.Expr, use: Tail) Error!void {
        switch (value.kind) {
            .paren => |inner| try self.markValue(inner, use),
            .@"try" => |inner| try self.markValue(inner, use),
            .within_scope => |scope| try self.markEnd(scope.body, use),
            .recovery => |b| try self.markEnd(b, use),
            .error_context => |scope| try self.markEnd(scope.body, use),
            .retry_delays => |retry| try self.markEnd(retry.body, use),
            .retry_backoff => |retry| try self.markEnd(retry.body, use),
            .scope => |inner| try self.markTail(inner, use),
            .block => |b| try self.markEnd(b, use),
            .if_expr => |i| {
                try self.markEnd(i.then, use);
                try self.markEnd(i.otherwise, use);
            },
            .scalar_match => |m| for (m.arms) |arm| try self.markValue(arm.value, use),
            .result_match_values => |m| for (m.arms) |arm| try self.markValue(arm.value, use),
            else => {},
        }
    }

    fn boundType(self: *const Lowerer, ref: check.Ref) ?ir.Type {
        return switch (ref) {
            .local => |slot| self.slots.items[slot],
            .global => |g| irType(self.facts.globals.items[g]),
            .constant, .module, .callable => null,
        };
    }

    /// Whether a value of this type is only that something ended.
    fn owesUnit(self: *const Lowerer, ty: ir.Type) bool {
        return switch (self.facts.table.desc(ty)) {
            .result => |item| item == .unit,
            .typed_result => |result| result.item == .unit,
            else => ty == .unit,
        };
    }

    fn markEnd(self: *Lowerer, b: *const ast.Block, use: Tail) Error!void {
        if (b.stmts.len != 0) try self.markTail(b.stmts[b.stmts.len - 1], use);
    }

    /// Whether XSH ends this block with a value, and not after a statement.
    /// `run.status` is a statement whose status is the value.
    fn givesValue(self: *const Lowerer, b: *const ast.Block) bool {
        if (b.stmts.len == 0) return false;
        const tail = b.stmts[b.stmts.len - 1];
        if (self.tails.get(tail) != .value) return false;
        return switch (tail.kind) {
            .env_scope, .@"with", .result_match => true,
            .@"if" => |i| i.otherwise != null,
            .if_let => |i| i.otherwise != null,
            .expr => |e| !takesStatus(e),
            else => false,
        };
    }

    fn takesStatus(e: *const ast.Expr) bool {
        return e.kind == .run_capture and e.kind.run_capture.form == .status;
    }

    fn loopBody(self: *Lowerer, loop: anytype) Error!void {
        return if (loop.comprehension != null) self.comprehensionBody(loop.body) else self.block(loop.body);
    }

    fn blockWithLabel(self: *Lowerer, b: *const ast.Block, label: u32, at: Span) Error!void {
        try self.emit(.{ .op = .scope_enter, .d = label, .span = try self.span(at) });
        self.cleanup_depth += 1;
        defer self.cleanup_depth -= 1;
        for (b.stmts) |s| {
            try self.stmt(s);
            if (statementReturns(s)) return;
        }
        try self.emit(.{ .op = .scope_leave, .b = if (self.givesValue(b)) ir.scope_value else 0, .span = try self.span(b.span) });
    }

    /// A statement inside one of the script's that no scope tells from it. A stop
    /// before it is not between two statements of the script.
    fn nestedStmt(self: *Lowerer, s: *const ast.Stmt) Error!void {
        if (self.entry_statement_span != null and self.cleanup_depth <= 1) try self.lookForStop();
        return self.stmt(s);
    }

    fn stmt(self: *Lowerer, s: *const ast.Stmt) Error!void {
        if (self.coverage == null) return self.lowerStatement(s);
        const first = self.here();
        const written = !self.inner_stmt;
        try self.lowerStatement(s);
        if (!written) return;
        switch (s.kind) {
            .let, .assign, .expr, .@"fail", .@"return" => {
                if (first == self.here()) {
                    self.coverage.?.unsupported = true;
                    return;
                }
                try self.sourceSite(first, s.span, .statement);
            },
            else => {},
        }
    }

    fn lowerStatement(self: *Lowerer, s: *const ast.Stmt) Error!void {
        const first = self.here();
        const part = self.inner_stmt;
        self.inner_stmt = false;
        defer if (!part and first < self.here()) { self.body.items[first].checkpoint = true; };
        try self.markTail(s, .statement);
        const previous_span = self.statement_span;
        self.statement_span = s.span;
        defer self.statement_span = previous_span;
        const previous_run = self.statement_run;
        defer self.statement_run = previous_run;
        const written: ?*const ast.Expr = switch (s.kind) {
            .let => |binding| binding.value,
            .assign => |assignment| assignment.value,
            .@"return" => |value| value,
            .expr => |value| value,
            else => null,
        };
        self.statement_run = if (written) |value| value.id else null;
        switch (s.kind) {
            .result_match => |m| {
                if (self.facts.result_match_value_forms.get(s)) |expression| {
                    _ = try self.expr(expression);
                    return;
                }
                const plan = self.facts.result_matches.get(s).?;
                const value = try self.expr(m.value);
                const failed = try self.temp(.bool);
                try self.emit(.{ .op = .is_result_fail, .a = failed, .b = value });
                const branch = self.here();
                try self.emit(.{ .op = .branch, .a = failed });
                self.body.items[branch].b = self.here();
                if (plan.variant) |variant| {
                    const matches = try self.temp(.bool);
                    const family = self.facts.table.desc(self.typeOf(m.value)).typed_result.failure;
                    try self.emit(.{ .op = .is_result_error_variant, .a = matches, .b = value, .c = @intFromEnum(family), .d = variant });
                    const variant_branch = self.here();
                    try self.emit(.{ .op = .branch, .a = matches });
                    self.body.items[variant_branch].c = self.here();
                    try self.emit(.{ .op = .match_no_arm, .span = try self.span(s.span) });
                    self.body.items[variant_branch].b = self.here();
                }
                if (plan.failure) |slot| try self.emit(.{ .op = .result_error_value, .a = slot, .b = value, .span = try self.span(s.span) });
                if (plan.fields.len != 0) {
                    const failure = try self.temp(self.facts.table.desc(self.typeOf(m.value)).typed_result.failure);
                    try self.emit(.{ .op = .result_error_value, .a = failure, .b = value, .span = try self.span(s.span) });
                    try self.bindErrorFields(plan.fields, failure, plan.variant orelse 0);
                }
                try self.nestedStmt(m.failure);
                const skip = if (statementReturns(m.failure)) null else self.here();
                if (skip != null) try self.emit(.{ .op = .jump });
                self.body.items[branch].c = self.here();
                if (plan.success) |slot| {
                    const descriptor = self.facts.table.desc(self.slots.items[value]);
                    const item_type = if (descriptor == .result) descriptor.result else descriptor.typed_result.item;
                    if (item_type == .unit) {
                        try self.emit(.{ .op = .const_unit, .a = slot });
                    } else {
                        try self.emit(.{ .op = .result_value, .a = slot, .b = value, .span = try self.spanPair(m.value.span, m.value.span) });
                    }
                }
                try self.nestedStmt(m.success);
                if (skip) |jump| self.patchTarget(jump, self.here());
            },
            .expr => |e| try self.statementExpr(e),
            .let => |l| {
                if (l.constant) return;
                if (l.ty != null) {
                    // `let _: T` binds nothing, and its value has that type.
                    const ty = if (self.facts.bindings.get(s)) |ref| self.boundType(ref) else if (l.name == null) self.typeOf(l.value) else null;
                    if (ty) |given| if (self.owesUnit(given)) try self.markValue(l.value, .statement);
                }
                if (self.facts.bindings.get(s)) |ref| if (ref == .local) {
                    self.slot_depths.items[ref.local] = self.cleanup_depth;
                };
                if (check.withExpressionDiverges(l.value)) {
                    _ = try self.expr(l.value);
                    return;
                }
                if (self.facts.poly_initializations.get(s)) |initialization| {
                    if (initialization.condition) |condition| {
                        const selected = try self.expr(condition);
                        const branch = self.here();
                        try self.emit(.{ .op = .branch, .a = selected });
                        self.body.items[branch].b = self.here();
                        try self.writePolyIndex(initialization.reference, initialization.branches[0], l.value.span);
                        const done = self.here();
                        try self.emit(.{ .op = .jump });
                        self.body.items[branch].c = self.here();
                        try self.writePolyIndex(initialization.reference, initialization.branches[1], l.value.span);
                        self.patchTarget(done, self.here());
                    }
                    return;
                }
                if (self.facts.stream_bindings.get(s)) |stream| {
                    const where = try self.span(l.value.span);
                    if (self.facts.bindings.get(s)) |ref| {
                        try self.emitStreamOpen(stream, ref.local, where);
                        if (self.facts.any_stream_bindings.get(s)) |held| {
                            const boxed = try self.temp(.any);
                            try self.emit(.{ .op = .stream_copy, .a = boxed, .b = ref.local });
                            try self.write(held, boxed);
                        }
                    } else {
                        try self.emit(.{ .op = .scope_enter, .span = where });
                        self.cleanup_depth += 1;
                        defer self.cleanup_depth -= 1;
                        _ = try self.openStream(stream, where);
                        try self.emit(.{ .op = .scope_leave, .span = where });
                    }
                    return;
                }
                if (self.facts.bindings.get(s)) |ref| if (ref == .module or ref == .callable) return;
                var value = try self.expr(l.value);
                if (l.name == null and l.fields == null) return;
                value = try self.unitData(value);
                if (l.fields) |fields| {
                    const wanted = self.facts.binding_record_types.get(s).?;
                    if (self.slots.items[value] != wanted) {
                        const converted = try self.temp(wanted);
                        if (self.facts.table.view().recordWidthFits(self.slots.items[value], wanted)) {
                            try self.emit(.{ .op = .record_view, .a = converted, .b = value });
                        } else if (self.facts.table.view().recordUintConvertible(self.slots.items[value], wanted)) {
                            const message = try self.string(try std.fmt.allocPrint(self.arena, "expected {s}, found Record", .{l.ty.?.name}));
                            try self.emit(.{ .op = .require_uint_record, .a = converted, .b = value, .c = message, .span = try self.span(l.value.span) });
                        } else {
                            try self.copyInto(converted, value);
                        }
                        value = converted;
                    }
                    return self.bindRecord(fields, value);
                }
                if (self.facts.bindings.get(s)) |ref| {
                    const wanted = self.boundType(ref).?;
                    if (l.ty) |annotation| if (self.isFsEntryList(wanted)) {
                        const message = try self.string(try std.fmt.allocPrint(self.arena, "expected {s}, found List", .{try fsEntryListName(self.arena, annotation)}));
                        try self.emit(.{ .op = .require_fs_entry_list, .a = value, .b = message, .span = try self.span(l.value.span) });
                    };
                    if (l.ty != null and wanted == .process_status and self.runsInScript()) {
                        try self.emit(.{ .op = .require_status, .a = value, .b = try self.string("expected Status"), .span = try self.span(l.value.span) });
                    }
                    if (self.facts.table.view().present(wanted) == .uint and self.slots.items[value] == .int) {
                        const converted = try self.temp(.uint);
                        const optional = wanted != .uint;
                        if (ref == .local) {
                            const message = try self.string(if (optional) "value violates UInt constraint in UInt?" else "value violates UInt constraint in UInt");
                            try self.emit(.{ .op = .require_uint, .a = converted, .b = value, .c = message + 2, .span = try self.spanThroughLine(s.span) });
                        } else if (optional) {
                            try self.emit(.{ .op = .require_uint, .a = converted, .b = value, .c = try self.string("expected UInt?, found Int") + 2, .span = try self.span(l.value.span) });
                        } else try self.emit(.{ .op = .require_uint, .a = converted, .b = value, .span = try self.span(l.value.span) });
                        value = converted;
                    }
                    if (self.facts.table.view().recordWidthFits(self.slots.items[value], self.facts.table.view().present(wanted))) {
                        const converted = try self.temp(wanted);
                        try self.emit(.{ .op = .record_view, .a = converted, .b = value });
                        value = converted;
                    }
                    if (self.slots.items[value] != wanted and self.facts.table.view().recordUintConvertible(self.slots.items[value], wanted)) {
                        const name = l.ty.?.name;
                        const message = try self.string(try std.fmt.allocPrint(self.arena, "expected {s}, found Record", .{name}));
                        const converted = try self.temp(wanted);
                        try self.emit(.{ .op = .require_uint_record, .a = converted, .b = value, .c = message, .span = try self.span(l.value.span) });
                        value = converted;
                    }
                    if (ref == .local and self.facts.table.desc(wanted) == .stream) {
                        try self.emit(.{ .op = .stream_copy, .a = ref.local, .b = value });
                        return;
                    }
                    try self.write(ref, value);
                }
            },
            .env_assign => |a| {
                const value = try self.envValue(try self.expr(a.value));
                try self.emit(.{ .op = .env_set, .a = value, .b = try self.constStr(a.name), .span = try self.spanAssignment(s.span) });
            },
            .assign => |a| {
                const ref = self.facts.bindings.get(s).?;
                if (self.facts.stream_bindings.get(s)) |stream| {
                    try self.emitStreamOpen(stream, ref.local, try self.span(a.value.span));
                    return;
                }
                if (self.facts.table.desc(self.typeOf(a.value)) == .stream) {
                    const value = try self.expr(a.value);
                    try self.emit(.{ .op = .stream_copy, .a = ref.local, .b = value });
                    return;
                }
                if (a.target) |target| return self.assignPlace(s, target, a.op, a.value, ref);
                const outer_rebinding = self.rebinding;
                self.rebinding = if (a.op == .set) try self.rebindingOf(a.value, ref, s.span) else null;
                if (self.boundType(ref)) |ty| if (self.owesUnit(ty)) try self.markValue(a.value, .statement);
                const lowered = self.dataExpr(a.value);
                const rebound_call = if (self.rebinding) |rebinding| rebinding.done else false;
                self.rebinding = outer_rebinding;
                const value = try lowered;
                if (rebound_call) return;
                if (ref == .global) try self.emit(.{ .op = .check_global_write, .a = ref.global, .span = try self.spanAssignment(s.span) });
                const target_type = self.boundType(ref).?;
                if (a.op == .set) {
                    if (target_type == .process_status and self.runsInScript()) {
                        const message = try std.fmt.allocPrint(self.arena, "driver binding `{s}` no longer matches its checked type (found Result)", .{self.source.text[a.name_span.start..a.name_span.end]});
                        try self.emit(.{ .op = .require_status, .a = value, .b = try self.string(message), .span = try self.span(s.span) });
                    }
                    const view = self.facts.table.view();
                    if (view.recordWidthFits(self.slots.items[value], view.present(target_type))) {
                        const converted = try self.temp(target_type);
                        try self.emit(.{ .op = .record_view, .a = converted, .b = value });
                        return self.write(ref, converted);
                    }
                    if (self.slots.items[value] != target_type and view.recordUintConvertible(self.slots.items[value], target_type)) {
                        const message = try self.string("assignment violates UInt constraint in Record");
                        const converted = try self.temp(target_type);
                        try self.emit(.{ .op = .require_uint_record, .a = converted, .b = value, .c = message, .span = try self.spanThroughLine(s.span) });
                        return self.write(ref, converted);
                    }
                    if (view.present(target_type) == .uint and self.slots.items[value] == .int) {
                        const converted = try self.temp(.uint);
                        const mode = if (target_type == .uint) 1 else 2 + try self.string("assignment violates UInt constraint in UInt?");
                        try self.emit(.{ .op = .require_uint, .a = converted, .b = value, .c = mode, .span = try self.spanThroughLine(s.span) });
                        return self.write(ref, converted);
                    }
                    const intermediate = if (target_type != .int and view.present(target_type) == .int and self.slots.items[value] == .uint)
                        ir.Type.int
                    else
                        view.resultStoreIntermediate(self.slots.items[value], target_type);
                    if (intermediate) |inner| {
                        const widened = try self.temp(inner);
                        try self.copyInto(widened, value);
                        return self.write(ref, widened);
                    }
                    if (ref == .local and self.slot_depths.items[ref.local] < self.context_depth) {
                        return self.emit(.{ .op = .copy, .a = ref.local, .b = value, .span = try self.scopeStatementSpan(s.span) });
                    }
                    return self.write(ref, value);
                }
                if (self.facts.table.isList(self.typeOf(a.value))) {
                    return switch (ref) {
                        .local => |slot| self.emit(.{
                            .op = .list_extend,
                            .a = slot,
                            .b = value,
                            .span = if (self.slot_depths.items[slot] < self.context_depth) try self.scopeStatementSpan(s.span) else ir.none,
                        }),
                        .global => |g| self.emit(.{ .op = .list_extend_global, .a = g, .b = value }),
                        .constant, .module, .callable => unreachable,
                    };
                }
                const current = try self.read(ref, a.name_span);
                const t = self.slots.items[current];
                if (t == .str and ref == .local) {
                    return self.emit(.{ .op = .concat, .a = current, .b = current, .c = value });
                }
                const result = try self.temp(if (t == .uint) .int else t);
                const op: ir.Op = if (t == .str) .concat else switch (a.op) {
                    .add => .add,
                    .sub => .sub,
                    .mul => .mul,
                    .div => .div,
                    .rem => .rem,
                    .set => unreachable,
                };
                try self.emit(.{ .op = op, .a = result, .b = current, .c = value, .span = if (op == .concat) ir.none else try self.span(s.span) });
                if (t == .uint) {
                    const converted = try self.temp(.uint);
                    try self.emit(.{ .op = .require_uint, .a = converted, .b = result, .c = 1, .span = try self.spanThroughLine(s.span) });
                    try self.write(ref, converted);
                } else try self.write(ref, result);
            },
            .command => |cmd| try self.command(s, cmd),
            .deferred => |cleanup| {
                const body = cleanup.body;
                const registration = self.here();
                try self.emit(.{ .op = .defer_register, .c = if (cleanup.on_error) ir.defer_on_error else 0, .span = if (self.entry_statement_span) |statement| try self.span(statement) else ir.none });
                const skip = self.here();
                try self.emit(.{ .op = .jump });
                self.body.items[registration].a = self.here();
                const saved_recovery = self.action_recovery;
                self.action_recovery = self.recovery;
                defer self.action_recovery = saved_recovery;
                const saved_try = self.deferred_try;
                if (body.deferred_call != .none) self.deferred_try = body.stmts[0].kind.expr.id;
                defer self.deferred_try = saved_try;
                self.body.items[registration].d = @intCast(self.slots.items.len);
                for (self.facts.ended_streams.get(body).?) |stream| {
                    if (stream.named and !stream.stream.handed) try self.emit(.{ .op = .stream_end, .a = stream.slot });
                }
                try self.block(body);
                self.body.items[registration].b = self.here();
                var defer_span = self.throughTerminator(s.span);
                defer_span.end = @min(defer_span.end, self.source.fileAt(s.span.start).end);
                try self.emit(.{ .op = .defer_end, .a = @intCast(self.slots.items.len), .span = try self.span(defer_span) });
                self.patchTarget(skip, self.here());
            },
            .@"if" => |i| if (i.comprehension_filter != null) {
                if (self.foldedNullGuard(i.cond) orelse ast.literalBool(i.cond)) |holds| return if (holds) self.comprehensionBody(i.then);
                const cond = try self.controlCondition(i.cond, s.span);
                const branch = self.here();
                try self.emit(.{ .op = .branch, .a = cond, .b = branch + 1 });
                try self.comprehensionBody(i.then);
                self.body.items[branch].c = self.here();
            } else try self.ifStmt(i.cond, i.then, i.otherwise, s.span),
            .if_let => try self.ifLet(s, null, null),
            .@"while" => |w| {
                const constant = ast.literalBool(w.cond);
                if (constant == false) return;
                if (self.childRecorder() != null) {
                    // A loop's statement is entered before its backedge. An
                    // opt-in fallthrough dispatch keeps it distinct from the
                    // condition, which really runs on every iteration.
                    try self.sourceSite(self.here(), s.span, .statement);
                    try self.emit(.{ .op = .jump, .a = self.here() + 1 });
                }
                const top = self.here();
                const branch = if (constant == true) null else at: {
                    const cond = try self.controlCondition(w.cond, s.span);
                    const branch = self.here();
                    try self.childDecision(w.cond.span, .loop);
                    try self.emit(.{ .op = .branch, .a = cond });
                    break :at branch;
                };
                try self.loops.append(self.arena, .{ .continue_target = top, .cleanup_depth = self.cleanup_depth, .recovery = self.recovery });
                if (branch) |at| self.body.items[at].b = self.here();
                try self.block(w.body);
                try self.emit(.{ .op = .jump, .a = top });
                const exit = self.here();
                if (branch) |at| self.body.items[at].c = exit;
                var loop = self.loops.pop().?;
                for (loop.breaks.items) |at| self.patchTarget(at, exit);
                for (loop.continues.items) |at| self.patchTarget(at, top);
                loop.breaks.deinit(self.arena);
            },
            .env_scope => |scope| {
                const overlay = try self.envOverlay(s);
                try self.emit(.{ .op = .scope_enter, .span = try self.span(s.span) });
                self.cleanup_depth += 1;
                defer self.cleanup_depth -= 1;
                try self.enterEnvOverlay(overlay, if (scope.propagated) try self.spanPair(s.span, s.span) else try self.scopeStatementSpan(s.span), null);
                const previous_context = self.context_depth;
                self.context_depth = self.cleanup_depth;
                defer self.context_depth = previous_context;
                try self.block(scope.body);
                if (!blockReturns(scope.body)) try self.emit(.{ .op = .scope_leave, .b = if (self.tails.get(s) == .value) ir.scope_value else 0, .span = try self.span(s.span) });
            },
            .@"with" => _ = try self.withScope(s),
            .@"for" => |f| {
                const iterable_span = try self.span(f.iterable.span);
                const has_loop_body = !f.pipeline and f.comprehension == null;
                const pipeline = if (has_loop_body and f.iterable.kind == .paren) f.iterable.kind.paren else f.iterable;
                // XSH finishes the stages first when `each` follows `take`, and when a
                // `for` takes a record apart or has a stage that needs every item.
                const limited = pipeline.kind == .take_stream or (pipeline.kind == .pipeline and pipeline.kind.pipeline.suffix == .take);
                const interleaved = if (f.pipeline) !limited else f.binding == .name and passesItems(switch (pipeline.kind) {
                    .take_stream => |take| take.source,
                    .pipeline => |stage| if (limited) stage.iterable else pipeline,
                    else => pipeline,
                });
                if (f.comprehension == null and interleaved and self.producesPerItem(pipeline)) {
                    _ = try self.listPipeline(pipeline, s);
                    return;
                }
                var first_stage = pipeline;
                while (first_stage.kind == .pipeline) {
                    const stage = first_stage.kind.pipeline;
                    if (!serialStage(stage)) break;
                    if (self.pipelineStream(first_stage.id) != null) {
                        _ = try self.listPipeline(pipeline, s);
                        return;
                    }
                    first_stage = stage.iterable;
                }
                // `source |> take(n)` over a stream pulls an item for each pass.
                const taken = !f.pipeline and f.comprehension == null and f.binding == .name and pipeline.kind == .take_stream;
                const direct_stream = self.facts.for_streams.get(s) orelse if (taken) self.facts.collected_streams.get(pipeline.id) else null;
                const taken_stream = if (taken and direct_stream == null) self.facts.bound_stream_collections.get(pipeline.id) else null;
                const bound_stream = self.facts.bound_stream_loops.get(s) orelse taken_stream;
                const instance_stream = if (self.instance) |instance| instance.stream_loops.get(s) else null;
                const expression_stream = instance_stream orelse self.facts.expression_stream_loops.get(s);
                if (direct_stream != null or bound_stream != null or expression_stream != null) {
                    try self.emit(.{ .op = .scope_enter, .span = iterable_span });
                    self.cleanup_depth += 1;
                    defer self.cleanup_depth -= 1;
                    const work = expression_stream != null and pipeline.kind == .parallel_pipeline;
                    if (work) {
                        // A null item would read as the end of the work.
                        const outcome = self.facts.table.desc(self.typeOf(pipeline)).stream;
                        if (outcome == .null or outcome == .any or self.facts.table.desc(outcome) == .optional) {
                            try self.diags.add(.{ .code = "zxsh.unsupported", .message = "a nullable work list item is not supported by zxsh yet", .span = pipeline.span, .label = "unsupported" });
                            return error.Reported;
                        }
                    }
                    const source_pc = self.here();
                    const cursor = if (direct_stream) |stream| blk: {
                        break :blk try self.openStream(stream, iterable_span);
                    } else if (taken_stream) |stream|
                        try self.openTakenStream(pipeline.kind.take_stream, stream, iterable_span)
                    else blk: {
                        const slot = if (bound_stream) |stream| stream.slot else source: {
                            if (work) break :source try self.expr(pipeline.kind.parallel_pipeline.source);
                            const value = try self.expr(f.iterable);
                            const desc = self.facts.table.desc(self.slots.items[value]);
                            const item = switch (desc) { .result => |payload| payload, .typed_result => |payload| payload.item, else => break :source value };
                            break :source try self.propagateResult(value, item, try self.spanPair(f.iterable.span, f.iterable.span), f.iterable.span);
                        };
                        break :blk try self.ownStream(slot, iterable_span, if (f.pipeline) .stage else if (f.comprehension != null) .comprehension else .loop);
                    };
                    const next = try self.temp(if (direct_stream) |stream| stream.next else if (bound_stream) |stream| stream.next else expression_stream.?);
                    const jobs = if (work and pipeline.kind.parallel_pipeline.jobs != null) try self.expr(pipeline.kind.parallel_pipeline.jobs.?) else ir.none;
                    const each = if (f.pipeline) try self.beginStage(.each, try self.span(s.span), ir.none) else null;
                    if (each) |index| {
                        for (self.body.items[source_pc..], source_pc..) |inst, pc| {
                            if (inst.op == .stream_open and inst.a == cursor)
                                self.trace_stages.items[index].producer = @intCast(self.code.items.len + pc);
                        }
                    }
                    defer if (each) |index| {
                        self.trace_stages.items[index].end = self.absolutePc();
                    };
                    const top = self.here();
                    if (work) {
                        try self.registerParallelCallback(pipeline, self.facts.table.view().present(self.slots.items[next]));
                        try self.emit(.{ .op = .par_map, .a = next, .b = cursor, .c = jobs, .span = iterable_span });
                    } else {
                        // XSH blames the loop itself where one more producer is one too many.
                        const loop = if (f.pipeline or taken) 0 else 1 + try self.span(f.clause orelse s.span);
                        try self.emit(.{ .op = .stream_next, .a = next, .b = cursor, .c = loop, .span = iterable_span });
                    }
                    const empty = try self.temp(.bool);
                    try self.emit(.{ .op = .is_null, .a = empty, .b = next });
                    const branch = self.here();
                    try self.emit(.{ .op = .branch, .a = empty });
                    self.body.items[branch].c = self.here();
                    const item = switch (f.binding) {
                        .name => self.itemSlot(self.facts.bindings.get(s).?.local),
                        .record => try self.temp(self.facts.table.view().present(self.slots.items[next])),
                    };
                    try self.emit(.{ .op = .unwrap, .a = item, .b = next, .span = iterable_span });
                    if (f.binding == .record) try self.bindRecord(f.binding.record, item);
                    try self.loops.append(self.arena, .{ .continue_target = top, .cleanup_depth = self.cleanup_depth, .recovery = self.recovery });
                    const body_start = self.absolutePc();
                    try self.loopBody(f);
                    if (each) |index| {
                        self.trace_stages.items[index].item = body_start;
                        self.trace_stages.items[index].item_end = self.absolutePc();
                    }
                    try self.emit(.{ .op = .jump, .a = top });
                    const exit = self.here();
                    self.body.items[branch].b = exit;
                    const loop = self.loops.pop().?;
                    for (loop.breaks.items) |at| self.patchTarget(at, exit);
                    for (loop.continues.items) |at| self.patchTarget(at, top);
                    try self.emit(.{ .op = .scope_leave, .span = iterable_span });
                    return;
                }
                const cursor = try self.constInt(0);
                const limit = try self.temp(.int);
                const source: union(enum) { list: u32, bytes: u32, text: u32, range: u32 } = if (self.facts.for_ranges.get(s)) |range| bounds: {
                    break :bounds .{ .range = try self.rangeStride(range, cursor, limit, iterable_span) };
                } else iterable: {
                    const source_type = self.typeOf(f.iterable);
                    const source_desc = self.facts.table.desc(source_type);
                    const value_type = switch (source_desc) {
                        .result => |item_type| item_type,
                        .typed_result => |result_type| result_type.item,
                        else => source_type,
                    };
                    const input = try self.expr(f.iterable);
                    const wrapped_list = switch (self.facts.table.desc(value_type)) {
                        .list, .nonempty => true,
                        else => false,
                    };
                    const text_failure = source_desc == .typed_result and self.facts.table.view().present(source_desc.typed_result.failure) == .str;
                    const value = if (source_type != value_type)
                        try self.propagateResult(input, value_type, try self.spanPair(f.iterable.span, if (wrapped_list or text_failure) s.span else f.iterable.span), f.iterable.span)
                    else input;
                    if (self.facts.for_map_entries.get(s)) |entry_list_type| {
                        const entries = try self.temp(entry_list_type);
                        try self.emit(.{ .op = .map_entries, .a = entries, .b = value });
                        try self.emit(.{ .op = .list_len, .a = limit, .b = entries });
                        break :iterable .{ .list = entries };
                    }
                    if (self.facts.table.desc(value_type) == .set) {
                        const items = try self.temp(self.shapeListType(self.facts.table.desc(value_type).set));
                        try self.emit(.{ .op = .set_to_list, .a = items, .b = value });
                        try self.emit(.{ .op = .list_len, .a = limit, .b = items });
                        break :iterable .{ .list = items };
                    }
                    const list_slot = try self.temp(value_type);
                    try self.copyInto(list_slot, value);
                    if (value_type == .bytes or value_type == .str) {
                        try self.emit(.{ .op = .str_byte_len, .a = limit, .b = list_slot });
                        break :iterable if (value_type == .bytes) .{ .bytes = list_slot } else .{ .text = list_slot };
                    }
                    try self.emit(.{ .op = .list_len, .a = limit, .b = list_slot });
                    break :iterable .{ .list = list_slot };
                };
                const each = if (f.pipeline) try self.beginStage(.each, try self.span(s.span), ir.none) else null;
                defer if (each) |index| {
                    self.trace_stages.items[index].end = self.absolutePc();
                };
                // XSH pulls a range as a stream, and looks before each item.
                if (f.comprehension != null and source == .range) try self.lookForStop();
                const top = self.here();
                const ends = if (f.comprehension != null and (source == .text or source == .bytes)) at: {
                    const goes_on = try self.temp(.bool);
                    try self.emit(.{ .op = .round_goes_on, .a = goes_on });
                    const at = self.here();
                    try self.emit(.{ .op = .branch, .a = goes_on, .b = at + 1 });
                    break :at at;
                } else null;
                const branch = if (self.facts.first_item_returns.contains(s)) null else test_more: {
                    const more = try self.temp(.bool);
                    try self.emit(.{ .op = if (source == .range) .ne else .lt, .a = more, .b = cursor, .c = limit });
                    const at = self.here();
                    try self.emit(.{ .op = .branch, .a = more });
                    self.body.items[at].b = self.here();
                    break :test_more at;
                };
                const item = switch (f.binding) {
                    .name => self.itemSlot(self.facts.bindings.get(s).?.local),
                    .record => try self.temp(self.facts.table.item(self.slots.items[source.list])),
                };
                switch (source) {
                    .list => |list_slot| try self.loopItem(item, list_slot, cursor, iterable_span),
                    .bytes => |bytes| try self.emit(.{ .op = .bytes_get, .a = item, .b = bytes, .c = cursor, .span = iterable_span }),
                    .text => |text| try self.emit(.{ .op = .str_scalar_at, .a = item, .b = text, .c = cursor, .span = iterable_span }),
                    .range => try self.copyInto(item, cursor),
                }
                if (f.binding == .record) try self.bindRecord(f.binding.record, item);
                const test_at = branch orelse return self.loopBody(f);
                const scalar_width = if (source == .text) width: {
                    const result = try self.temp(.int);
                    try self.emit(.{ .op = .str_byte_len, .a = result, .b = item });
                    break :width result;
                } else ir.none;
                try self.loops.append(self.arena, .{ .continue_target = ir.none, .cleanup_depth = self.cleanup_depth, .recovery = self.recovery });
                const body_start = self.absolutePc();
                try self.loopBody(f);
                if (each) |index| {
                    self.trace_stages.items[index].item = body_start;
                    self.trace_stages.items[index].item_end = self.absolutePc();
                }
                const step = self.here();
                switch (source) {
                    .list, .bytes => try self.emit(.{ .op = .inc, .a = cursor, .b = cursor, .span = iterable_span }),
                    .text => try self.emit(.{ .op = .add, .a = cursor, .b = cursor, .c = scalar_width, .span = iterable_span }),
                    .range => |stride| try self.emit(.{ .op = .add, .a = cursor, .b = cursor, .c = stride, .span = iterable_span }),
                }
                try self.emit(.{ .op = .jump, .a = top, .c = if (f.comprehension != null and source != .range) ir.comprehension_round else 0 });
                const exit = self.here();
                self.body.items[test_at].c = exit;
                if (ends) |at| self.body.items[at].c = exit;
                const loop = self.loops.pop().?;
                for (loop.breaks.items) |at| self.patchTarget(at, exit);
                for (loop.continues.items) |at| self.patchTarget(at, step);
            },
            .@"return" => |value| {
                if (value) |v| if (self.owesUnit(self.current_return)) try self.markValue(v, .statement);
                var slot, const completion_span = if (value) |v| try self.returnExpression(v) else .{ ir.none, ir.none };
                if (slot != ir.none and self.current_return == .process_status and self.slots.items[slot] == .process_status) {
                    try self.emit(.{ .op = .require_status, .a = slot, .b = ir.none, .span = try self.spanPair(value.?.span, value.?.span) });
                }
                if (self.active_default_return) |target| {
                    const descriptor = self.facts.table.desc(target.ret);
                    if (value) |v| slot = try self.returnedSuccess(slot, target.ret, v.span);
                    if ((descriptor == .result or descriptor == .typed_result) and !self.canReturnAs(slot, target.ret)) {
                        const result = try self.temp(target.ret);
                        try self.emit(.{ .op = .result_ok, .a = result, .b = slot });
                        slot = result;
                    }
                    if (value) |v| slot = try self.returnUintAs(slot, target.ret, v.span, target.call_span);
                    if (target.ret != .unit) try self.copyInto(target.result, slot);
                    for (target.cleanup_depth..self.cleanup_depth) |_| try self.emit(.{ .op = .scope_leave, .c = ir.scope_transfer, .span = try self.span(s.span) });
                    try target.exits.append(self.arena, self.here());
                    try self.emit(.{ .op = .jump });
                    return;
                }
                if (value != null and self.current_return == .unit and switch (self.facts.table.desc(self.typeOf(value.?))) {
                    .result => |item| item == .unit,
                    .typed_result => |result| result.item == .unit,
                    else => false,
                }) {
                    const implicit_main = self.instance != null and self.facts.main != null and self.instance.?.func == self.facts.main.?.func;
                    const origin: Span = if (implicit_main) .{ .start = 0, .end = 0 } else value.?.span;
                    return self.returnFromScope(slot, try self.spanPair(origin, origin), true, s.span);
                }
                if (value) |v| slot = try self.returnedSuccess(slot, self.current_return, v.span);
                if ((self.facts.table.desc(self.current_return) == .result or self.facts.table.desc(self.current_return) == .typed_result) and !self.canReturnAs(slot, self.current_return)) {
                    const result = try self.temp(self.current_return);
                    try self.emit(.{ .op = .result_ok, .a = result, .b = slot });
                    slot = result;
                }
                if (value) |v| slot = try self.returnUint(slot, v.span);
                if (self.current_return != .unit) slot = try self.unitData(slot);
                if (self.recovery) |recovery| if (recovery.retry) {
                    if (recovery.return_record) |record| {
                        const boxed = try self.temp(record);
                        try self.emit(.{ .op = .record_new, .a = boxed, .b = try self.list(&.{slot}) });
                        try self.copyInto(recovery.return_value, boxed);
                    }
                    for (recovery.cleanup_depth..self.cleanup_depth) |_| try self.emit(.{ .op = .scope_leave, .c = ir.scope_return, .d = self.failingResult(slot), .span = try self.span(s.span) });
                    try self.emit(.{ .op = .const_bool, .a = recovery.return_flag, .b = 1 });
                    try recovery.returns.append(self.arena, self.here());
                    try self.emit(.{ .op = .jump });
                    return;
                };
                try self.returnFromScope(slot, completion_span, false, s.span);
            },
            .yield => |item| {
                // Inside a collecting block the item belongs to that block.
                if (self.collect_slot == null) if (self.instance) |instance| if (self.facts.funcs[instance.func].decl.kind == .stream) {
                    if (item.splice) if (self.facts.delegated_streams.get(item.value.id)) |child| {
                        const where = try self.span(item.value.span);
                        try self.emit(.{ .op = .scope_enter, .span = where });
                        self.cleanup_depth += 1;
                        defer self.cleanup_depth -= 1;
                        const stream: check.BoundStream = switch (child) {
                            .direct => |direct| bind: {
                                const source = instance.stream_sources.get(item.value.id) orelse direct.stream;
                                break :bind .{ .slot = try self.openStream(source, where), .cursor = source.cursor, .next = source.next };
                            },
                            .bound => |bound| bind: {
                                break :bind .{ .slot = try self.ownStream(bound.slot, try self.span(s.span), .delegate), .cursor = bound.cursor, .next = bound.next };
                            },
                            .file_lines => |file| open: {
                                const path = try self.expr(file.path);
                                const cursor = try self.temp(file.cursor);
                                const at = try self.spanPair(file.method_span, item.value.span);
                                try self.emit(.{ .op = .path_lines_open, .a = cursor, .b = path, .span = at });
                                break :open .{ .slot = cursor, .cursor = file.cursor, .next = file.next };
                            },
                            .opened => |opened| open: {
                                const cursor = try self.expr(item.value);
                                break :open .{ .slot = try self.ownStream(cursor, where, .delegate), .cursor = opened.cursor, .next = opened.next };
                            },
                        };
                        const next = try self.temp(stream.next);
                        const top = self.here();
                        const item_type = self.facts.table.desc(stream.cursor).stream;
                        const pull_span = if (child == .file_lines) try self.span(s.span) else where;
                        const pulled = try self.nextStreamValue(stream.slot, next, item_type, pull_span);
                        self.body.items[top].d = ir.stream_delegate_pull;
                        self.body.items[top].c = try self.span(s.span) + 1;
                        const checked = try self.guardUintAt(pulled.item, irType(instance.ret), s.span, .delegation);
                        try self.emit(.{ .op = .stream_yield, .a = checked });
                        try self.emit(.{ .op = .jump, .a = top });
                        self.body.items[pulled.end_branch].b = self.here();
                        try self.emit(.{ .op = .scope_leave, .span = where });
                        return;
                    };
                    const value = try self.unitData(try self.expr(item.value));
                    if (item.splice) {
                        const index = try self.constInt(0);
                        const limit = try self.temp(.int);
                        try self.emit(.{ .op = .list_len, .a = limit, .b = value });
                        const top = self.here();
                        const more = try self.temp(.bool);
                        try self.emit(.{ .op = .lt, .a = more, .b = index, .c = limit });
                        const branch = self.here();
                        try self.emit(.{ .op = .branch, .a = more, .b = branch + 1 });
                        const element = try self.temp(self.facts.table.item(self.slots.items[value]));
                        try self.emit(.{ .op = .list_get, .a = element, .b = value, .c = index, .span = try self.span(item.value.span) });
                        const checked = try self.guardUintAt(element, irType(instance.ret), s.span, .yield);
                        try self.emit(.{ .op = .stream_yield, .a = checked });
                        try self.emit(.{ .op = .inc, .a = index, .b = index, .span = try self.span(item.value.span) });
                        try self.emit(.{ .op = .jump, .a = top });
                        self.body.items[branch].c = self.here();
                    } else {
                        const wanted = irType(instance.ret);
                        const yielded = if (self.slots.items[value] != wanted and self.facts.table.view().recordUintConvertible(self.slots.items[value], wanted)) converted: {
                            const converted = try self.temp(wanted);
                            const message = try self.string("yield violates UInt constraint in Record");
                            try self.emit(.{ .op = .require_uint_record, .a = converted, .b = value, .c = message, .d = ir.constraint_caller_span, .span = try self.span(item.value.span) });
                            break :converted converted;
                        } else value;
                        const checked = try self.guardUintAt(yielded, wanted, s.span, .yield);
                        try self.emit(.{ .op = .stream_yield, .a = checked });
                    }
                    return;
                };
                const list_slot = self.collect_slot.?;
                const list_type = self.slots.items[list_slot];
                const value = try self.unitData(try self.expr(item.value));
                if (item.splice) {
                    try self.emit(.{ .op = .list_extend, .a = list_slot, .b = value });
                } else {
                    const element = try self.convertRecordUint(value, self.facts.table.item(list_type), item.value.span, "value violates UInt constraint in List[Record]");
                    const piece = try self.temp(list_type);
                    try self.emit(.{ .op = .list_new, .a = piece, .b = try self.list(&.{element}) });
                    try self.emit(.{ .op = .list_extend, .a = list_slot, .b = piece });
                }
            },
            .@"fail" => |value| {
                const message = try self.expr(value);
                if (self.current_return == .unit and self.instance != null and self.facts.funcs[self.instance.?.func].decl.kind == .@"test") {
                    const result = try self.temp(self.facts.outward_unit_result.?);
                    try self.emit(.{ .op = .result_fail, .a = result, .b = message });
                    return self.returnFromScope(result, try self.spanPair(s.span, s.span), true, s.span);
                }
                const result = try self.temp(self.current_return);
                const typed = self.facts.table.desc(self.current_return) == .typed_result;
                try self.emit(.{ .op = if (typed) .result_error else .result_fail, .a = result, .b = message });
                const test_failure = self.instance != null and self.facts.funcs[self.instance.?.func].decl.kind == .@"test";
                try self.returnFromScope(result, if (test_failure) try self.spanPair(s.span, s.span) else ir.none, false, s.span);
            },
            .assert => |a| try self.assertStmt(a.cond, a.message),
            .exit => |e| {
                const slot = try self.expr(e);
                try self.emit(.{ .op = .exit, .a = slot, .span = try self.spanThroughLine(s.span) });
            },
            .guard => |g| {
                if (ast.literalBool(g.cond)) |value| {
                    if (!value) try self.block(g.otherwise);
                    return;
                }
                const cond = try self.expr(g.cond);
                const branch = self.here();
                try self.emit(.{ .op = .branch, .a = cond });
                self.body.items[branch].c = self.here();
                try self.block(g.otherwise);
                self.body.items[branch].b = self.here();
            },
            .func => |func| if (func.signal) |signal| {
                const target = self.facts.func_index.get(func).?;
                const pre_cancel = if (func.pre_cancel_ms) |ms| index: {
                    try self.ints.append(self.arena, @bitCast(ms));
                    break :index @as(u32, @intCast(self.ints.items.len - 1));
                } else ir.none;
                try self.emit(.{ .op = .register_hook, .a = @intFromEnum(signal), .b = self.facts.function_instances[target] + 1, .d = pre_cancel, .span = try self.span(func.span) });
            },
            .use, .type_decl => {},
            .@"break" => {
                const loop = &self.loops.items[self.loops.items.len - 1];
                try self.leaveForLoopTransfer(loop, s.span);
                try loop.breaks.append(self.arena, self.here());
                try self.emit(.{ .op = .jump });
            },
            .break_value => |value| {
                const slot = try self.expr(value);
                const loop = &self.loops.items[self.loops.items.len - 1];
                if (loop.value_slot != ir.none) try self.copyInto(loop.value_slot, slot);
                try self.leaveForLoopTransfer(loop, s.span);
                try loop.breaks.append(self.arena, self.here());
                try self.emit(.{ .op = .jump });
            },
            .@"continue" => {
                const loop = &self.loops.items[self.loops.items.len - 1];
                try self.leaveForLoopTransfer(loop, s.span);
                try loop.continues.append(self.arena, self.here());
                try self.emit(.{ .op = .jump });
            },
        }
    }

    fn emitReturn(self: *Lowerer, value: u32, span_index: u32, propagate: bool) Error!void {
        if (propagate) {
            try self.emit(.{ .op = .result_propagate, .a = value, .span = span_index });
            try self.emit(.{ .op = .ret, .a = ir.none });
        } else try self.emit(.{ .op = .ret, .a = value, .span = span_index });
    }

    fn returnFromScope(self: *Lowerer, value: u32, span_index: u32, propagate: bool, at: Span) Error!void {
        var outer = self.recovery orelse return self.emitReturn(value, span_index, propagate);
        while (outer.outer) |parent| outer = parent;
        const snapshot = if (value == ir.none) ir.none else try self.temp(self.slots.items[value]);
        if (value != ir.none) try self.copyInto(snapshot, value);
        try self.leaveForTransfer(null, outer.cleanup_depth, ir.scope_return, snapshot, at);
        try outer.exits.append(self.arena, .{ .jump = self.here(), .value = snapshot, .span = span_index, .propagate = propagate });
        try self.emit(.{ .op = .jump });
    }

    fn leaveForLoopTransfer(self: *Lowerer, loop: *const Loop, at: Span) Error!void {
        try self.leaveForTransfer(loop.recovery, loop.cleanup_depth, ir.scope_transfer, ir.none, at);
    }

    /// `returned` is the slot of the value that a `return` leaves with.
    fn leaveForTransfer(self: *Lowerer, target: ?*Recovery, cleanup_depth: u32, kind: u32, returned: u32, at: Span) Error!void {
        // The recoveries end first: a cleanup that fails on the way out must not
        // become the result of a `try` that the transfer leaves.
        var scope = self.recovery;
        while (scope != target) : (scope = scope.?.outer) try self.emit(.{ .op = .recovery_end, .d = ir.recovery_exit });
        var depth = self.cleanup_depth;
        while (depth > cleanup_depth) : (depth -= 1) try self.emit(.{ .op = .scope_leave, .c = kind, .d = self.failingResult(returned), .span = try self.span(at) });
    }

    /// `slot` if its value can be an error, which the scopes that it leaves see.
    fn failingResult(self: *Lowerer, slot: u32) u32 {
        if (slot == ir.none) return ir.none;
        return switch (self.facts.table.desc(self.slots.items[slot])) {
            .result, .typed_result => slot,
            else => ir.none,
        };
    }

    fn foldedNullGuard(self: *Lowerer, condition: *const ast.Expr) ?bool {
        const comparison = self.facts.null_guard_tests.get(condition.id) orelse return null;
        const subject = self.typeOf(comparison.subject);
        if (subject == .null) return !comparison.present_outcome;
        const view = self.facts.table.view();
        if (!view.isOptional(subject) and !view.isUnion(subject) and subject != .any) return comparison.present_outcome;
        return null;
    }

    fn ifStmt(self: *Lowerer, cond_expr: *const ast.Expr, then: *const ast.Block, otherwise: ?ast.Else, statement_span: Span) Error!void {
        const selected = self.foldedNullGuard(cond_expr) orelse ast.literalBool(cond_expr);
        if (selected) |value| {
            if (self.coverage) |recorder| recorder.unsupported = true;
            if (value) return self.block(then);
            if (otherwise) |o| switch (o) {
                .block => |b| return self.block(b),
                .@"if" => |nested| return self.nestedStmt(nested),
            };
            return;
        }
        const cond = try self.controlCondition(cond_expr, statement_span);
        const branch = self.here();
        try self.emit(.{ .op = .branch, .a = cond });
        const then_start = self.here();
        self.body.items[branch].b = then_start;
        try self.block(then);
        const then_end = self.here();
        const skip = if (blockReturns(then)) null else blk: {
            const at = self.here();
            try self.emit(.{ .op = .jump });
            break :blk at;
        };
        const else_start = self.here();
        self.body.items[branch].c = else_start;
        if (otherwise) |o| switch (o) {
            .block => |b| try self.block(b),
            .@"if" => |nested| try self.nestedStmt(nested),
        };
        if (self.coverage) |recorder| {
            // Count actual distinct target dispatches; the parent validates
            // each against the branch instruction and its written source.
            if (otherwise != null and otherwise.? == .block and then_start < then_end and else_start < self.here()) {
                try self.sourceSite(branch, cond_expr.span, .statement);
                try self.sourceSite(then_start, statement_span, .if_true);
                try self.sourceSite(else_start, statement_span, .if_false);
            } else recorder.unsupported = true;
        }
        if (skip) |at| self.patchTarget(at, self.here());
    }

    fn assertStmt(self: *Lowerer, cond_expr: *const ast.Expr, message: ?*const ast.Expr) Error!void {
        try self.sourceSite(self.here(), cond_expr.span, .statement);
        if (self.recovery) |scope| if (scope.retry and ast.literalBool(cond_expr) == false) {
            return self.failAssertion(cond_expr, message, .condition);
        };
        var condition = cond_expr;
        while (condition.kind == .paren) condition = condition.kind.paren;
        const compound = condition.kind == .binary and condition.kind.binary.op.isBoolean();
        const reached = if (compound) try self.constStr("") else ir.none;
        const observed = if (compound)
            AssertionOperand{ .slot = try self.assertionCondition(condition, reached), .operands = null }
        else
            try self.assertionOperand(condition);
        const branch = self.here();
        try self.emit(.{ .op = .branch, .a = observed.slot });
        self.body.items[branch].c = self.here();
        const detail: ir.AssertionDetail = if (compound) .{ .reached = reached } else if (observed.operands) |pair| .{ .operands = pair } else .condition;
        try self.failAssertion(cond_expr, message, detail);
        self.body.items[branch].b = self.here();
    }

    const AssertionOperand = struct { slot: u32, operands: ?ir.AssertionOperands };

    fn assertionOperand(self: *Lowerer, operand: *const ast.Expr) Error!AssertionOperand {
        if (operand.kind == .binary) {
            const comparison = operand.kind.binary;
            if (comparison.op.isEquality() or comparison.op.isOrdering() or comparison.op.isMembership()) {
                var left = try self.lowerGivenArgument(comparison.lhs, .normal);
                if (comparison.op.isMembership()) left = try self.membershipNeedle(left, comparison.rhs, comparison.lhs.span);
                const right = try self.dataExpr(comparison.rhs);
                return .{
                    .slot = if (operand.isEmptyListMembership()) try self.emptyMembership(comparison.op) else try self.compare(comparison.op, left, right),
                    .operands = .{ .left = left, .right = right },
                };
            }
        }
        return .{ .slot = try self.expr(operand), .operands = null };
    }

    fn assertionCondition(self: *Lowerer, condition: *const ast.Expr, reached: u32) Error!u32 {
        if (condition.kind == .paren) return self.assertionCondition(condition.kind.paren, reached);
        if (condition.kind == .binary and condition.kind.binary.op.isBoolean()) {
            const operation = condition.kind.binary;
            const result = try self.temp(.bool);
            try self.copyInto(result, try self.assertionCondition(operation.lhs, reached));
            const branch = self.here();
            try self.emit(.{ .op = .branch, .a = result });
            if (operation.op == .@"and") {
                self.body.items[branch].c = self.here();
                try self.emit(.{ .op = .assert_skip_detail, .a = reached, .b = reached });
            }
            const skipped = self.here();
            try self.emit(.{ .op = .jump });
            if (operation.op == .@"and") {
                self.body.items[branch].b = self.here();
                try self.copyInto(result, try self.assertionCondition(operation.rhs, reached));
            } else {
                self.body.items[branch].b = skipped;
                self.body.items[branch].c = self.here();
                const left_detail = try self.temp(.str);
                try self.copyInto(left_detail, reached);
                try self.copyInto(result, try self.assertionCondition(operation.rhs, reached));
                const joined = self.here();
                try self.emit(.{ .op = .branch, .a = result, .c = joined + 1 });
                try self.emit(.{ .op = .assert_join_detail, .a = reached, .b = left_detail, .c = reached });
                self.body.items[joined].b = self.here();
            }
            self.patchTarget(skipped, self.here());
            return result;
        }
        const observed = try self.assertionOperand(condition);
        const branch = self.here();
        try self.emit(.{ .op = .branch, .a = observed.slot, .c = branch + 1 });
        if (observed.operands) |pair| {
            try self.emit(.{ .op = .assert_compare_detail, .a = reached, .b = pair.left, .c = pair.right, .d = @intFromEnum(condition.kind.binary.op) });
        } else {
            try self.copyInto(reached, try self.constStr(""));
        }
        self.body.items[branch].b = self.here();
        return observed.slot;
    }

    fn failAssertion(self: *Lowerer, cond: *const ast.Expr, message: ?*const ast.Expr, detail: ir.AssertionDetail) Error!void {
        const message_slot = if (message) |m| blk: {
            try self.sourceSite(self.here(), m.span, .statement);
            break :blk try self.expr(m);
        } else ir.none;
        const info: u32 = @intCast(self.assertions.items.len);
        try self.assertions.append(self.arena, .{ .text = try self.string(self.source.slice(cond.span)), .message = message_slot, .detail = detail });
        try self.emitAssertion(info, cond.span);
    }

    fn emitAssertion(self: *Lowerer, info: u32, at: Span) Error!void {
        const inner = if (self.recovery == self.action_recovery) null else self.recovery;
        if (inner) |recovery| {
            try self.emit(.{ .op = .assert_capture, .a = recovery.result, .b = info, .d = if (recovery.retry) ir.retry_propagation else ir.none, .c = @intFromEnum(self.facts.assertion_error.?), .span = try self.span(at) });
        } else try self.emit(.{ .op = .assert, .b = info, .span = try self.span(at) });
    }

    fn command(self: *Lowerer, s: *const ast.Stmt, cmd: ast.Command) Error!void {
        const at = try self.span(cmd.try_operand orelse s.span);
        switch (cmd.kind) {
            .print, .eprint => {
                const operands = try self.commandOperands(cmd);
                try self.emit(.{ .op = .print, .a = @intFromBool(cmd.kind == .eprint), .b = operands, .c = @intFromBool(cmd.flush), .span = at });
            },
            .run => try self.emitRunCommand(cmd, at, cmd.try_operand != null),
        }
    }

    fn emitRunCommand(self: *Lowerer, cmd: ast.Command, at: u32, tried: bool) Error!void {
        var flags = self.runFlags(cmd);
        flags.tried = tried;
        const operands = try self.runOperands(cmd, flags, at, false);
        try self.emit(.{ .op = .run, .a = operands, .b = @bitCast(flags), .span = at });
    }

    fn emitRunStream(self: *Lowerer, e: *const ast.Expr, dst: u32) Error!void {
        const cmd = e.kind.run_stream;
        const at = try self.span(e.span);
        const flags = self.runFlags(cmd);
        const operands = try self.runOperands(cmd, flags, at, false);
        try self.emit(.{ .op = .run_stream, .a = dst, .b = operands, .c = @intFromBool(cmd.stream_bytes), .d = @bitCast(flags), .span = at });
    }

    fn runCapture(self: *Lowerer, e: *const ast.Expr, capture: ast.RunCapture, propagated: bool) Error!u32 {
        const at = try self.span(e.span);
        if (capture.tail.len != 0) {
            var shapes: std.ArrayList(u32) = .empty;
            var slots: std.ArrayList(u32) = .empty;
            var command_node = capture.command;
            for (0..capture.tail.len + 1) |i| {
                var flags = self.runFlags(command_node);
                const operands = try self.runOperands(command_node, flags, at, false);
                const len = self.extra.items[operands];
                flags.propagates = i == 0 and propagated and capture.form == .status;
                flags.tried = i == 0 and capture.form == .status and (propagated or self.written_try == e.id);
                try shapes.appendSlice(self.arena, &.{ @bitCast(flags), len });
                try slots.appendSlice(self.arena, self.extra.items[operands + 1 ..][0..len]);
                if (i < capture.tail.len) command_node = capture.tail[i];
            }
            const dst = if (capture.pipeline_statement) ir.none else try self.temp(self.typeOf(e));
            try self.emit(.{
                .op = .run_pipeline_capture,
                .a = dst,
                .b = try self.list(slots.items),
                .c = try self.list(shapes.items),
                .d = if (capture.pipeline_statement) ir.none else @intFromEnum(runForm(capture.form)),
                .span = try self.span(e.span),
            });
            return dst;
        }
        const operands = try self.runOperands(capture.command, self.runFlags(capture.command), at, false);
        const dst = try self.temp(self.typeOf(e));
        var flags = self.runFlags(capture.command);
        // One program's status keeps its failure when a name takes it, but not as a block's value.
        flags.propagates = propagated and capture.form == .status and self.tail_run != null and self.tail_run == self.statement_run;
        flags.tried = capture.form == .status and self.written_try == e.id;
        try self.emit(.{ .op = .run_capture, .a = dst, .b = operands, .c = @bitCast(flags), .d = @intFromEnum(runForm(capture.form)), .span = at });
        return dst;
    }

    fn runFlags(self: *Lowerer, cmd: ast.Command) ir.RunFlags {
        var flags: ir.RunFlags = .{ .timeout = cmd.timeout != null, .accept = cmd.accept != null, .cpumax = cmd.cpumax != null, .overlays = @intCast(cmd.overlays.len) };
        if (cmd.duplication) |dup| flags.duplication = switch (dup.kind) {
            .stdin_from_stdin => .stdin_from_stdin,
            .stdout_from_stderr => .stdout_from_stderr,
            .unsupported => .invalid,
        };
        for (cmd.redirects) |redirect| {
            const mode: ir.RunFlags.Redirect = if (redirect.append) .append else .file;
            switch (redirect.stream) {
                .stdin => flags.stdin = if (self.isBytesInput(redirect)) .bytes else mode,
                .stdout => flags.stdout = mode,
                .stderr => flags.stderr = mode,
            }
        }
        return flags;
    }

    fn isBytesInput(self: *Lowerer, redirect: ast.Redirect) bool {
        const parts = redirect.target.parts;
        if (parts.len == 1 and parts[0] == .value and self.facts.literal_redirects.contains(parts[0].value.id)) return false;
        return redirect.stream == .stdin and parts.len == 1 and parts[0] == .value and self.typeOf(parts[0].value) == .bytes;
    }

    fn spawnRunFlags(self: *Lowerer, cmd: ast.Command) ir.RunFlags {
        var flags = self.runFlags(cmd);
        for (cmd.redirects, 0..) |redirect, index| {
            const stream: ir.RunFlags.Stream = switch (redirect.stream) {
                .stdin => .stdin,
                .stdout => .stdout,
                .stderr => .stderr,
            };
            flags.redirect_order |= @as(u6, @intFromEnum(stream)) << @as(u3, @intCast(index * 2));
        }
        return flags;
    }

    fn commandOperands(self: *Lowerer, cmd: ast.Command) Error!u32 {
        const timeout = if (cmd.timeout) |limit| try self.expr(limit) else null;
        const accept = if (cmd.accept) |codes| try self.expr(codes) else null;
        const cpumax = if (cmd.cpumax) |limit| try self.expr(limit) else null;
        var args: std.ArrayList(u32) = .empty;
        for (cmd.words, 0..) |word, index| {
            if (word.splice) {
                const items = try self.expr(word.parts[0].value);
                const validation: ir.SpawnOperandCheck = if (index == 0) .command_splice else .argv_splice;
                try self.emit(.{ .op = .spawn_operand_check, .a = items, .b = @intFromEnum(validation), .span = try self.span(word.span) });
                try args.append(self.arena, items);
            } else try args.append(self.arena, if (cmd.kind == .run) try self.commandWordOperand(word, index == 0) else try self.wordText(word));
        }
        if (timeout) |slot| try args.append(self.arena, slot);
        if (accept) |slot| try args.append(self.arena, slot);
        if (cpumax) |slot| try args.append(self.arena, slot);
        for ([_]ast.Redirect.Stream{ .stdin, .stdout, .stderr }) |stream| {
            for (cmd.redirects) |redirect| {
                if (redirect.stream != stream) continue;
                const slot = if (self.isBytesInput(redirect)) try self.expr(redirect.target.parts[0].value) else try self.redirectText(redirect.target);
                try args.append(self.arena, slot);
            }
        }
        for (cmd.overlays) |overlay| {
            try args.append(self.arena, try self.constStr(overlay.name));
            try args.append(self.arena, try self.overlayText(overlay.value, false));
        }
        return self.list(args.items);
    }

    const SpawnOption = struct {
        expr: *const ast.Expr,
        kind: enum { timeout, accept, cpumax },

        fn comesBefore(_: void, left: SpawnOption, right: SpawnOption) bool {
            return left.expr.span.start < right.expr.span.start;
        }
    };

    fn runOperands(self: *Lowerer, cmd: ast.Command, flags: ir.RunFlags, at: u32, spawned: bool) Error!u32 {
        const option_exprs = [_]?*const ast.Expr{ cmd.timeout, cmd.accept, cmd.cpumax };
        var options: [option_exprs.len]SpawnOption = undefined;
        var option_count: usize = 0;
        for (option_exprs, 0..) |maybe, index| {
            const expr_node = maybe orelse continue;
            options[option_count] = .{ .expr = expr_node, .kind = @enumFromInt(index) };
            option_count += 1;
        }
        std.mem.sort(SpawnOption, options[0..option_count], {}, SpawnOption.comesBefore);
        var option_slots: [option_exprs.len]?u32 = @splat(null);
        for (options[0..option_count]) |option| {
            const slot = try self.expr(option.expr);
            option_slots[@intFromEnum(option.kind)] = slot;
            const validation: ir.SpawnOperandCheck = switch (option.kind) {
                .timeout => continue,
                .accept => .accept,
                .cpumax => .cpumax,
            };
            try self.emit(.{ .op = .spawn_operand_check, .a = slot, .b = @intFromEnum(validation), .span = at });
        }

        var overlays: std.ArrayList(u32) = .empty;
        for (cmd.overlays) |overlay| {
            try overlays.append(self.arena, try self.constStr(overlay.name));
            try overlays.append(self.arena, try self.overlayText(overlay.value, spawned));
        }
        var args: std.ArrayList(u32) = .empty;
        var redirects = cmd.redirects;
        var redirect_slots: std.EnumArray(ast.Redirect.Stream, ?u32) = .initFill(null);
        var words = cmd.words;
        while (words.len != 0 or redirects.len != 0) {
            if (redirects.len != 0 and (words.len == 0 or redirects[0].target.span.start < words[0].span.start)) {
                const redirect = redirects[0];
                const slot = if (redirect.stream == .stdin and flags.stdin == .bytes)
                    try self.expr(redirect.target.parts[0].value)
                else
                    try self.checkedSpawnWord(redirect.target, try self.redirectText(redirect.target));
                redirect_slots.set(redirect.stream, slot);
                redirects = redirects[1..];
            } else {
                const word = words[0];
                if (word.splice) {
                    const slot = try self.expr(word.parts[0].value);
                    const validation: ir.SpawnOperandCheck = if (args.items.len == 0) .command_splice else .argv_splice;
                    try self.emit(.{ .op = .spawn_operand_check, .a = slot, .b = @intFromEnum(validation), .span = try self.span(word.span) });
                    try args.append(self.arena, slot);
                } else try args.append(self.arena, try self.commandWordOperand(word, args.items.len == 0));
                words = words[1..];
            }
        }
        for (option_slots) |maybe| if (maybe) |slot| try args.append(self.arena, slot);
        for ([_]ast.Redirect.Stream{ .stdin, .stdout, .stderr }) |stream| {
            if (redirect_slots.get(stream)) |slot| try args.append(self.arena, slot);
        }
        try args.appendSlice(self.arena, overlays.items);
        return self.list(args.items);
    }

    fn redirectText(self: *Lowerer, word: ast.Word) Error!u32 {
        if (word.bare == .ident and word.parts[0] == .value) {
            const name = word.parts[0].value;
            if (self.facts.literal_redirects.contains(name.id)) return self.constStr(name.kind.name);
        }
        return self.wordText(word);
    }

    fn overlayText(self: *Lowerer, word: ast.Word, spawned: bool) Error!u32 {
        if (word.parts.len == 1 and word.parts[0] == .value) {
            const value = word.parts[0].value;
            const ty = self.typeOf(value);
            if (ty == .path) return self.expr(value);
            if (self.facts.table.view().isList(ty)) {
                const dst = try self.temp(.str);
                try self.emit(.{ .op = .spawn_env_list, .a = dst, .b = try self.expr(value), .span = try self.span(word.span) });
                return dst;
            }
        }
        return if (spawned) self.checkedSpawnWord(word, try self.wordText(word)) else self.wordText(word);
    }

    fn checkedSpawnWord(self: *Lowerer, word: ast.Word, value: u32) Error!u32 {
        const validation: ir.SpawnOperandCheck = if (self.slots.items[value] == .path or (word.parts.len == 1 and word.parts[0] == .value)) .argv_item else .word;
        try self.emit(.{ .op = .spawn_operand_check, .a = value, .b = @intFromEnum(validation), .span = try self.span(word.span) });
        return value;
    }

    fn commandWordOperand(self: *Lowerer, word: ast.Word, target: bool) Error!u32 {
        const value = try self.argvWord(word);
        if (word.parts.len == 1 and word.parts[0] == .value) {
            const operand = word.parts[0].value;
            if (self.facts.table.view().isList(self.typeOf(operand))) {
                const validation: ir.SpawnOperandCheck = if (target) .argv_target else .argv_splice;
                try self.emit(.{ .op = .spawn_operand_check, .a = value, .b = @intFromEnum(validation), .span = try self.span(word.span) });
                return value;
            }
        }
        return self.checkedSpawnWord(word, value);
    }

    fn argvWord(self: *Lowerer, word: ast.Word) Error!u32 {
        if (word.parts.len == 1 and word.parts[0] == .value) {
            const value = word.parts[0].value;
            const ty = self.typeOf(value);
            const view = self.facts.table.view();
            if (view.isArgvWord(ty) or view.isList(ty)) return self.expr(value);
        }
        for (word.parts) |part| {
            if (part != .value or !self.nativePath(part.value)) continue;
            var operands: std.ArrayList(u32) = .empty;
            for (word.parts) |fragment| try operands.append(self.arena, switch (fragment) {
                .text => |t| try self.constStr(t),
                .value => |inner| try self.pathFragment(inner),
            });
            return self.interpolatePath(.path, operands.items, word.span);
        }
        return self.wordText(word);
    }

    fn nativePath(self: *Lowerer, e: *const ast.Expr) bool {
        const ty = self.typeOf(e);
        return ty == .path or ty == .rel_path;
    }

    fn pathFragment(self: *Lowerer, e: *const ast.Expr) Error!u32 {
        return if (self.nativePath(e)) self.expr(e) else self.displayed(e);
    }

    fn interpolatePath(self: *Lowerer, ty: ir.Type, operands: []const u32, at: Span) Error!u32 {
        const dst = try self.temp(ty);
        try self.emit(.{ .op = .path_interpolate, .a = dst, .b = try self.list(operands), .span = try self.span(at) });
        return dst;
    }

    fn padFragment(self: *Lowerer, value: u32, following: []const ast.FPart) Error!u32 {
        if (following.len == 0 or following[0] != .pad) return value;
        const pad = following[0].pad;
        const dst = try self.temp(if (self.slots.items[value] == .str) .str else .path);
        try self.ints.append(self.arena, pad.width);
        try self.emit(.{ .op = .str_pad, .a = dst, .b = value, .c = @intCast(self.ints.items.len - 1), .d = @intFromEnum(pad.kind) });
        return dst;
    }

    fn wordText(self: *Lowerer, word: ast.Word) Error!u32 {
        var result: ?u32 = null;
        for (word.parts) |part| {
            const piece = switch (part) {
                .text => |t| try self.constStr(t),
                .value => |e| try self.displayed(e),
            };
            result = if (result) |acc| blk: {
                const joined = try self.temp(.str);
                try self.emit(.{ .op = .concat, .a = joined, .b = acc, .c = piece });
                break :blk joined;
            } else piece;
        }
        return result orelse self.constStr("");
    }

    fn displayed(self: *Lowerer, e: *const ast.Expr) Error!u32 {
        var value = try self.expr(e);
        var ty = self.typeOf(e);
        if (self.facts.guarded_displays.contains(e.id)) {
            if (ty == .null) return self.constStr("");
            const view = self.facts.table.view();
            if (view.isOptional(ty)) {
                ty = view.present(ty);
                const payload = try self.temp(ty);
                try self.emit(.{ .op = .unwrap, .a = payload, .b = value, .span = try self.span(e.span) });
                value = payload;
            }
        }
        if (ty == .str) return value;
        const text = try self.temp(.str);
        try self.emit(.{ .op = .display, .a = text, .b = value });
        return text;
    }

    fn mapLiteral(self: *Lowerer, entries: []const ast.MapEntry, ty: ir.Type) Error!u32 {
        const result = try self.temp(ty);
        try self.emit(.{ .op = .map_new, .a = result, .b = try self.list(&.{}) });
        const map = self.facts.table.desc(ty).map;
        for (entries) |entry| switch (entry) {
            .pair => |pair| {
                const key = try self.checkedMapKey(pair.key, map.key);
                const saved = try self.temp(self.slots.items[key]);
                try self.copyInto(saved, key);
                var value = try self.expr(pair.value);
                if (map.value == .uint and self.slots.items[value] == .int) {
                    const converted = try self.temp(.uint);
                    const message = try self.string("value violates UInt constraint in Map[UInt]");
                    try self.emit(.{ .op = .require_uint, .a = converted, .b = value, .c = message + 2, .span = try self.span(pair.value.span) });
                    value = converted;
                }
                try self.emit(.{ .op = .map_set, .a = result, .b = try self.list(&.{ result, saved, value }) });
            },
            .field => |field| {
                const key = if (map.key == .path) try self.constData(field.name, .path) else try self.constStr(field.name);
                var value = try self.expr(field.value);
                if (map.value == .uint and self.slots.items[value] == .int) {
                    const converted = try self.temp(.uint);
                    const message = try self.string("value violates UInt constraint in Map[UInt]");
                    try self.emit(.{ .op = .require_uint, .a = converted, .b = value, .c = message + 2, .span = try self.span(field.value.span) });
                    value = converted;
                }
                try self.emit(.{ .op = .map_set, .a = result, .b = try self.list(&.{ result, key, value }) });
            },
            .spread => |spread| {
                const value = try self.expr(spread.value);
                try self.emit(.{ .op = .map_merge, .a = result, .b = result, .c = value });
            },
        };
        return result;
    }

    fn bindRecord(self: *Lowerer, fields: []const ast.BindingField, source: u32) Error!void {
        var selected: std.ArrayList(SelectedBinding) = .empty;
        try self.bindingFields(fields, source, &selected);
        for (selected.items) |item| {
            if (item.ref == .local) self.slot_depths.items[item.ref.local] = self.cleanup_depth;
            try self.write(item.ref, item.slot);
        }
    }

    fn readRecordField(self: *Lowerer, target: u32, index: u32, wanted: ir.Type, at: Span) Error!u32 {
        const field_type = self.facts.table.view().desc(self.slots.items[target]).record[index].ty;
        const dst = try self.temp(field_type);
        try self.emit(.{ .op = .field_get, .a = dst, .b = target, .c = index, .span = try self.span(at) });
        // A validated narrowing changes the checked slot contract, not
        // the Path representation stored in the enclosing record.
        // Re-materialize the proof through the existing checked schema
        // operation instead of emitting an invalid optional/union unwrap.
        if (wanted == .rel_path and self.facts.table.view().present(field_type) == .path)
            return self.requireSchema(dst, wanted, .require, at, at, false);
        if (field_type != wanted) {
            const narrowed = try self.temp(wanted);
            const view = self.facts.table.view();
            const present = view.present(field_type);
            if (view.assignable(field_type, wanted)) {
                try self.copyInto(narrowed, dst);
            } else if (view.isOptional(field_type) and present != wanted and view.assignable(present, wanted)) {
                const payload = try self.temp(present);
                try self.emit(.{ .op = .unwrap, .a = payload, .b = dst, .span = try self.span(at) });
                try self.copyInto(narrowed, payload);
            } else if (field_type == .any) {
                try self.emit(.{ .op = .any_require, .a = narrowed, .b = dst, .span = try self.spanPair(at, at) });
            } else try self.emit(.{ .op = .unwrap, .a = narrowed, .b = dst, .span = try self.span(at) });
            return narrowed;
        }
        return dst;
    }

    fn bindingFields(self: *Lowerer, fields: []const ast.BindingField, source: u32, selected: *std.ArrayList(SelectedBinding)) Error!void {
        for (fields) |*field| {
            const fact = self.facts.binding_fields.get(field).?;
            const value = try self.readRecordField(source, fact.index, irType(fact.ty), field.span);
            switch (field.target) {
                .name => if (fact.ref) |ref| try selected.append(self.arena, .{ .ref = ref, .slot = value }),
                .record => |nested| try self.bindingFields(nested, value, selected),
            }
        }
    }

    // Expressions ------------------------------------------------------------

    /// Lowers an expression and returns the slot holding its value, or
    /// `ir.none` for a Unit call.
    fn formatNumberCall(self: *Lowerer, expression: *const ast.Expr, method: anytype, receiver: u32, origin: Span) Error!u32 {
        const input = try self.temp(.float);
        try self.copyInto(input, receiver);
        const args = try self.argumentsWithMode(method.args, method.named, self.facts.call_plans.get(expression.id).?, .snapshot);
        const dst = try self.temp(self.typeOf(expression));
        try self.emit(.{ .op = .float_format_number, .a = dst, .b = input, .c = try self.list(args), .span = try self.span(origin) });
        return dst;
    }

    fn controlCondition(self: *Lowerer, condition: *const ast.Expr, at: Span) Error!u32 {
        const saved = self.condition_span;
        self.condition_span = at;
        defer self.condition_span = saved;
        return self.expr(condition);
    }

    fn expr(self: *Lowerer, e: *const ast.Expr) Error!u32 {
        if (self.facts.pipeline_results.get(e.id)) |input| if (self.opened_input != e.id) {
            const saved = self.opened_input;
            defer self.opened_input = saved;
            const items = try self.temp(self.typeOf(e));
            self.opened_input = e.id;
            const result = try self.expr(e);
            try self.emit(.{ .op = .result_value, .a = items, .b = result, .d = ir.fatal_propagation, .span = try self.spanPair(input.span, input.span) });
            return items;
        };
        if (self.opened_guard) |guard| if (guard.receiver == e.id) return guard.present;
        if (self.facts.guarded_builtins.get(e.id)) |item| if (self.opened_guard == null or self.opened_guard.?.call != e.id) {
            const receiver = e.kind.method.receiver;
            const inner = receiver.kind.@"try";
            const selection = try self.beginGuardedSelection(try self.expr(inner), self.typeOf(e), inner.span);
            const saved = self.opened_guard;
            defer self.opened_guard = saved;
            self.opened_guard = .{ .call = e.id, .receiver = receiver.id, .present = selection.present, .item = item };
            return self.finishGuardedSelection(selection, try self.expr(e));
        };
        if (self.facts.receiver_results.contains(e.id) and self.opened_input != e.id) {
            const item = self.typeOf(e);
            const saved = self.opened_input;
            defer self.opened_input = saved;
            self.opened_input = e.id;
            const result = try self.expr(e);
            return self.propagateResult(result, item, try self.spanPair(e.span, e.span), e.span);
        }
        if (self.facts.plain_result_subjects.get(e.id)) |ty| {
            const value = try self.exprValue(e);
            const wrapped = try self.temp(ty);
            try self.emit(.{ .op = .result_ok, .a = wrapped, .b = if (self.facts.table.desc(ty).result == .unit) ir.none else value });
            return wrapped;
        }
        if (self.facts.reveals.contains(e.id)) return ir.none;
        if (self.facts.stream_values.get(e.id)) |stream| return self.openStream(stream, try self.span(e.span));
        if (self.facts.status_conditions.contains(e.id)) {
            const dst = try self.temp(.bool);
            try self.emit(.{ .op = .status_test, .a = dst, .b = try self.exprValue(e), .c = @intFromEnum(ir.StatusTest.condition), .span = try self.span(e.span) });
            return dst;
        }
        if (!self.facts.result_conditions.contains(e.id)) return self.exprValue(e);
        const value = try self.exprValue(e);
        const source = self.facts.table.desc(self.slots.items[value]);
        const at = if (source == .typed_result and source.typed_result.failure == .str) self.condition_span orelse e.span else e.span;
        return self.propagateResult(value, .bool, try self.spanPair(e.span, at), e.span);
    }

    fn dataExpr(self: *Lowerer, e: *const ast.Expr) Error!u32 {
        return self.unitData(try self.expr(e));
    }

    fn listMethodReceiver(self: *Lowerer, slot: u32, span_value: Span) Error!u32 {
        const storage = self.slots.items[slot];
        const receiver = self.facts.table.view().methodReceiver(storage);
        if (receiver == storage) return slot;
        const dst = try self.temp(receiver);
        try self.emit(.{ .op = .unwrap, .a = dst, .b = slot, .c = ir.unwrap_method_receiver, .span = try self.span(span_value) });
        return dst;
    }

    fn preserveRead(self: *Lowerer, value: u32, existing_slots: usize, overwritten: bool) Error!u32 {
        if (!overwritten or value == ir.none or value >= existing_slots) return value;
        const ty = self.slots.items[value];
        if (ty == .unit or self.facts.table.desc(ty) == .stream) return value;
        const snapshot = try self.temp(ty);
        try self.copyInto(snapshot, value);
        return snapshot;
    }

    fn unitData(self: *Lowerer, value: u32) Error!u32 {
        if (value != ir.none) return value;
        const unit = try self.temp(.unit);
        try self.emit(.{ .op = .const_unit, .a = unit });
        return unit;
    }

    fn functionTailExpression(self: *Lowerer, expression: *const ast.Expr) Error!struct { u32, u32 } {
        const view = self.facts.table.view();
        const owner = self.facts.funcs[self.instance.?.func];
        const propagates = (owner.declared orelse owner.effects).contains(.@"error");
        if (propagates and view.fallbackPayload(self.current_return) == .unit and
            self.facts.calls[expression.id] < self.facts.funcs.len and
            view.fallbackPayload(self.typeOf(expression)) == .unit)
        {
            const saved = self.result_completion;
            self.result_completion = expression.id;
            defer self.result_completion = saved;
            const value = try self.expr(expression);
            const origin = try self.span(expression.span);
            _ = try self.spanStatementEnd(expression.span);
            try self.emit(.{ .op = .result_propagate, .a = value, .span = origin });
            return .{ value, ir.none };
        }
        const previous_run = self.statement_run;
        self.statement_run = expression.id;
        defer self.statement_run = previous_run;
        return self.returnExpression(expression);
    }

    // A call returned directly forwards a failure instead of observing it as data.
    fn returnExpression(self: *Lowerer, expression: *const ast.Expr) Error!struct { u32, u32 } {
        var operand = expression;
        while (operand.kind == .paren) operand = operand.kind.paren;
        const direct = self.active_default_return == null and self.recovery == null and
            self.facts.table.desc(self.current_return) == .result and
            self.facts.table.desc(self.typeOf(operand)) == .result and switch (operand.kind) {
            .call, .method => true,
            else => false,
        };
        const saved = self.result_completion;
        defer self.result_completion = saved;
        if (direct) self.result_completion = operand.id;
        return .{ try self.expr(expression), if (direct) try self.span(expression.span) else ir.none };
    }

    fn observesResult(self: *const Lowerer, e: *const ast.Expr) bool {
        // A default argument ends the call that it is for, not the function around it.
        if (self.active_default_return != null and !self.inPlainDefault()) return true;
        return self.result_completion != e.id and !self.facts.eager_result_uses.contains(e.id);
    }

    fn eagerResultTail(self: *const Lowerer, e: *const ast.Expr) bool {
        var operand = e;
        while (operand.kind == .paren) operand = operand.kind.paren;
        return self.facts.eager_result_uses.contains(operand.id);
    }

    // Closed callable slots carry the exact selected signature. Evaluate and
    // snapshot every explicit operand first, then materialize the signature's
    // guarded scalar/nominal argument types in parameter order, just as a
    // direct call does. The verifier continues to require typed input slots.
    fn closedCallArguments(self: *Lowerer, receiver: u32, positional: []const *ast.Expr, named: []const ast.NamedArg, plan: ?[]const check.ArgSource, at: Span) Error![]u32 {
        const view = self.facts.table.view();
        const signature = view.desc(self.slots.items[receiver]).callable;
        const args = try self.arena.dupe(u32, try self.argumentsWithMode(positional, named, plan, .snapshot));
        std.debug.assert(args.len == signature.params.len);
        for (args, signature.params) |*arg, parameter| {
            const held = self.slots.items[arg.*];
            const want = parameter.ty;
            if (view.nominal(held) != null and view.recordWidthFits(held, view.present(want))) {
                const converted = try self.temp(want);
                try self.emit(.{ .op = .record_view, .a = converted, .b = arg.* });
                arg.* = converted;
            } else if (view.present(want) == .uint and held == .int) {
                const expected = if (want == .uint) "UInt" else "UInt?";
                const message = try self.string(try std.fmt.allocPrint(self.arena, "lowered call expected {s}, found Int", .{expected}));
                const converted = try self.temp(.uint);
                try self.emit(.{ .op = .require_uint, .a = converted, .b = arg.*, .c = message + 2, .span = try self.span(at) });
                arg.* = converted;
            }
        }
        return args;
    }

    fn closedCall(self: *Lowerer, e: *const ast.Expr, receiver_ref: check.Ref, plan: ?[]const check.ArgSource) Error!u32 {
        const receiver = try self.read(receiver_ref, e.span);
        const narrowed_type = self.facts.table.view().present(self.slots.items[receiver]);
        const value = if (narrowed_type != self.slots.items[receiver]) narrowed: {
            const slot = try self.temp(narrowed_type);
            try self.emit(.{ .op = .unwrap, .a = slot, .b = receiver, .span = try self.span(e.span) });
            break :narrowed slot;
        } else snapshot: {
            const slot = try self.temp(narrowed_type);
            try self.copyInto(slot, receiver);
            break :snapshot slot;
        };
        const call = e.patternArguments().?;
        const args = try self.closedCallArguments(value, call.args, call.named, plan, e.span);
        var operands: std.ArrayList(u32) = .empty;
        try operands.append(self.arena, value);
        try operands.appendSlice(self.arena, args);
        const result_type = self.typeOf(e);
        const result = if (result_type == .unit) ir.none else try self.temp(result_type);
        const observes_result = self.facts.table.view().observesFailure(result_type) and self.observesResult(e);
        try self.emit(.{ .op = .closed_call, .a = result, .b = try self.list(operands.items), .d = if (observes_result) ir.call_observe_result else ir.none, .span = try self.span(e.span) });
        return result;
    }

    /// The global that an expression reads a collection from only to take something out of it.
    fn readCollection(self: *Lowerer, e: *const ast.Expr) ?struct { global: u32, last: bool } {
        const source, const last = switch (e.kind) {
            .method => |method| .{ method.receiver, false },
            .index => |index| .{ index.target, false },
            .binary => |operation| if (operation.op.isMembership()) .{ operation.rhs, true } else return null,
            .@"try" => |inner| return self.readCollection(inner),
            else => return null,
        };
        if (source.kind != .name) return null;
        return switch (self.facts.refs[source.id]) {
            .global => |global| .{ .global = global, .last = last },
            else => null,
        };
    }

    /// XSH looks for a stop signal at every step of a list pipeline that is a
    /// value, its start and its end included. A stop there is an `exit`.
    fn exprValue(self: *Lowerer, e: *const ast.Expr) Error!u32 {
        if (!isListPipeline(e)) return self.plainValue(e);
        try self.lookForStop();
        const value = try self.plainValue(e);
        try self.lookForStop();
        return value;
    }

    fn lookForStop(self: *Lowerer) Error!void {
        try self.emit(.{ .op = .jump, .a = self.here() + 1, .c = ir.block_end });
    }

    fn isListPipeline(e: *const ast.Expr) bool {
        return switch (e.kind) {
            .pipeline, .collect_stream, .take_stream, .aggregate_pipeline, .sort_pipeline, .count_pipeline, .key_pipeline, .shape_pipeline, .parallel_pipeline, .fold_pipeline, .reduce_by, .table_print, .buffer_adapter => true,
            .method => |method| method.pipeline_count,
            else => false,
        };
    }

    fn plainValue(self: *Lowerer, e: *const ast.Expr) Error!u32 {
        const read_from = self.readCollection(e) orelse return self.exprKind(e);
        const start = self.body.items.len;
        const result = try self.exprKind(e);
        // A stream may still pull from the slot.
        if (self.facts.table.desc(self.typeOf(e)) == .stream) return result;
        var loaded: ?u32 = null;
        for (self.body.items[start..]) |inst| {
            if (inst.op != .load_global or inst.b != read_from.global) continue;
            loaded = inst.a;
            if (!read_from.last) break;
        }
        const slot = loaded orelse return result;
        // `value?` may already have done it.
        for (self.body.items[start..]) |inst| if (inst.op == .forget and inst.a == slot) return result;
        switch (self.facts.table.desc(self.slots.items[slot])) {
            .list, .map, .set => if (slot != result) try self.emit(.{ .op = .forget, .a = slot }),
            else => {},
        }
        return result;
    }

    fn exprKind(self: *Lowerer, e: *const ast.Expr) Error!u32 {
        if (ast.integerLiteral(e)) |v| {
            const ty = self.typeOf(e);
            if (self.facts.table.desc(ty) == .bounded) return self.integerLiteral(ty, v);
        }
        if (self.facts.range_collections.get(e.id)) |bounds| {
            const start = try self.temp(.int);
            if (bounds.start) |value| try self.copyInto(start, try self.expr(value)) else try self.copyInto(start, try self.constInt(0));
            const end = try self.temp(.int);
            try self.copyInto(end, try self.expr(bounds.end));
            const dst = try self.temp(self.typeOf(e));
            const stream = self.facts.table.desc(self.typeOf(e)) == .stream;
            try self.emit(.{ .op = if (stream) .stream_range else .list_range, .a = dst, .b = start, .c = end, .span = try self.span(if (e.kind == .method) e.kind.method.receiver.span else e.span) });
            return dst;
        }
        if (self.facts.poly_calls.get(e.id)) |choice| {
            const selected = try self.read(choice.selector, e.span);
            const alternates = if (self.instance) |instance| instance.poly_targets.get(e.id).? else self.facts.entry_poly_targets.get(e.id).?;
            const result_type = self.typeOf(e);
            const result = if (result_type == .unit) ir.none else try self.temp(result_type);
            var exits: std.ArrayList(u32) = .empty;
            for (0..alternates.len) |index| {
                const matches = try self.temp(.bool);
                try self.emit(.{ .op = .eq, .a = matches, .b = selected, .c = try self.constInt(@intCast(index)) });
                const branch = self.here();
                try self.emit(.{ .op = .branch, .a = matches });
                self.body.items[branch].b = self.here();
                const chosen = if (index == 0) try self.callFunc(e, e.kind.call.args, e.kind.call.named) else try self.callFuncTarget(e, e.kind.call.args, e.kind.call.named, alternates[index - 1]);
                if (result != ir.none) try self.copyInto(result, chosen);
                try exits.append(self.arena, self.here());
                try self.emit(.{ .op = .jump });
                self.body.items[branch].c = self.here();
            }
            const last = try self.callFuncTarget(e, e.kind.call.args, e.kind.call.named, alternates[alternates.len - 1]);
            if (result != ir.none) try self.copyInto(result, last);
            for (exits.items) |exit| self.patchTarget(exit, self.here());
            return result;
        }
        if (self.facts.closed_values.get(e.id)) |target| {
            const ty = self.typeOf(e);
            const slot = try self.temp(ty);
            const instance = if (self.facts.generic_calls.contains(e.id))
                if (self.instance) |owner| owner.calls.get(e.id).? else self.facts.entry_instances.get(e.id).?
            else self.facts.function_instances[target];
            const view = self.facts.table.view();
            if (view.supportsPureErasure(view.desc(ty).callable)) try self.closed_pure_instances.put(self.arena, instance, {});
            try self.emit(.{ .op = .const_closed_callable, .a = slot, .b = instance + 1 });
            return slot;
        }
        if (self.facts.closed_calls.get(e.id)) |receiver_ref| return self.closedCall(e, receiver_ref, self.facts.call_plans.get(e.id).?);
        if (self.facts.callback_receivers.get(e.id)) |receiver_ref| {
            const specialized = if (self.instance) |instance| instance.calls.contains(e.id) else false;
            if (!specialized) return self.closedCall(e, receiver_ref, self.facts.call_plans.get(e.id));
        }
        if (self.facts.dynamic_projections.get(e.id)) |module| {
            const receiver = try self.read(module, e.span);
            const result = try self.temp(self.typeOf(e));
            try self.emit(.{ .op = .module_callable, .a = result, .b = receiver, .span = try self.span(e.span) });
            return result;
        }
        if (self.facts.dynamic_calls.get(e.id)) |call| {
            const positional, const named, const receiver_span = switch (e.kind) {
                .call => |syntax| .{ syntax.args, syntax.named, syntax.callee_span },
                .method => |syntax| .{ syntax.args, syntax.named, syntax.receiver.span },
                else => unreachable,
            };
            const source = switch (call.receiver) {
                .binding => |ref| try self.read(ref, receiver_span),
                .expression => |expression| try self.expr(expression),
            };
            const handle = if (call.receiver == .binding and call.receiver.binding == .local) snapshot: {
                const saved = try self.temp(self.slots.items[source]);
                try self.copyInto(saved, source);
                break :snapshot saved;
            } else source;
            // XSH looks up an optional export before positional arguments, but
            // after the arguments of a call that names any of them.
            var receiver = handle;
            if (named.len == 0) if (call.projection) |ty| {
                receiver = try self.optionalExport(e, handle, ty);
            };
            const args = try self.arguments(positional, named, self.facts.call_plans.get(e.id).?);
            if (named.len != 0) if (call.projection) |ty| {
                receiver = try self.optionalExport(e, handle, ty);
            };
            var operands_list: std.ArrayList(u32) = .empty;
            try operands_list.appendSlice(self.arena, &.{ call.contract, call.method, @intCast(args.len) });
            try operands_list.appendSlice(self.arena, args);
            const result = try self.temp(self.typeOf(e));
            const observes_result = self.facts.table.view().observesFailure(self.slots.items[result]) and self.observesResult(e);
            try self.emit(.{ .op = .module_call, .a = result, .b = receiver, .c = try self.list(operands_list.items), .d = if (observes_result) ir.call_observe_result else ir.none, .span = try self.span(e.span) });
            return result;
        }
        if (self.facts.dynamic_value_reads.get(e.id)) |value| {
            const receiver = try self.read(value.receiver, e.span);
            const dst = try self.temp(self.typeOf(e));
            const where = try self.span(e.span);
            switch (value.access) {
                .field => |field| try self.emit(.{ .op = .module_value, .a = dst, .b = receiver, .c = field, .span = where }),
                .key => |key| try self.emit(.{ .op = .module_get, .a = dst, .b = receiver, .c = try self.string(key), .span = where }),
            }
            return dst;
        }
        if (self.facts.pipeline_stream_arguments.get(e.id)) |stream| return self.openStream(stream, try self.span(e.span));
        if (self.facts.module_keys.get(e.id)) |names| {
            const items = try self.arena.alloc(u32, names.len);
            for (names, items) |name, *item| item.* = try self.constStr(name);
            const result = try self.temp(self.typeOf(e));
            try self.emit(.{ .op = .list_new, .a = result, .b = try self.list(items) });
            return result;
        }
        if (self.facts.cli_calls.get(e.id)) |call| {
            const lowered = try self.arguments(e.kind.method.args, e.kind.method.named, call.arguments);
            const result = try self.temp(self.typeOf(e));
            try self.emit(.{ .op = .cli_call, .a = result, .b = try self.list(lowered), .c = @intFromEnum(call.operation), .span = try self.span(e.span) });
            return result;
        }
        if (self.facts.pure_values.get(e.id)) |handle| {
            const slot = try self.temp(.pure_handle);
            try self.emit(.{ .op = .const_pure_handle, .a = slot, .b = self.facts.function_instances[handle.target] + 1 });
            return slot;
        }
        if (self.facts.proc_values.get(e.id)) |target| {
            const slot = try self.temp(.proc_handle);
            try self.emit(.{ .op = .const_proc_handle, .a = slot, .b = self.facts.function_instances[target] + 1 });
            return slot;
        }
        if (self.facts.function_values.contains(e.id)) {
            const slot = try self.temp(self.typeOf(e));
            const handle = if (self.facts.function_handles.get(e.id)) |target| self.facts.function_instances[target] + 1 else 0;
            try self.emit(.{ .op = .const_function_ref, .a = slot, .b = handle });
            return slot;
        }
        if (e.kind == .binary) return self.binary(e, e.kind.binary);
        return self.nonBinaryValue(e);
    }

    /// Reads an export the module may lack, which fails when it is missing.
    fn optionalExport(self: *Lowerer, e: *const ast.Expr, module: u32, ty: ir.Type) Error!u32 {
        const callable = try self.temp(ty);
        const method = e.kind.method;
        try self.emit(.{ .op = .module_callable, .a = callable, .b = module, .span = try self.span(method.receiver.span.join(method.name_span)) });
        return callable;
    }

    fn nonBinaryValue(self: *Lowerer, e: *const ast.Expr) Error!u32 {
        switch (e.kind) {
            .schema_type => unreachable,
            .result_match => |m| {
                const plan = self.facts.result_value_matches.get(e).?;
                const value = try self.expr(m.value);
                const dst = if (self.typeOf(e) == .unit) ir.none else try self.temp(self.typeOf(e));
                const matches_variant = try self.temp(.bool);
                try self.emit(.{ .op = .is_result_error_variant, .a = matches_variant, .b = value, .c = @intFromEnum(plan.family), .d = plan.variant });
                const variant_branch = self.here();
                try self.emit(.{ .op = .branch, .a = matches_variant });
                self.body.items[variant_branch].b = self.here();
                const failure = try self.temp(plan.family);
                try self.emit(.{ .op = .result_error_value, .a = failure, .b = value, .span = try self.span(e.span) });
                const literal_branches = try self.arena.alloc(u32, m.literals.len);
                for (m.literals, plan.literal_indexes, literal_branches) |literal, index, *test_branch| {
                    const expected = try self.expr(literal.value);
                    const item = try self.temp(self.typeOf(literal.value));
                    try self.emit(.{ .op = .error_field, .a = item, .b = failure, .c = index, .d = plan.variant });
                    const matches = try self.temp(.bool);
                    try self.emit(.{ .op = .eq, .a = matches, .b = item, .c = expected });
                    test_branch.* = self.here();
                    try self.emit(.{ .op = .branch, .a = matches });
                    self.body.items[test_branch.*].b = self.here();
                }
                try self.bindErrorFields(plan.fields, failure, plan.variant);
                const matched = try self.expr(m.failure);
                if (dst != ir.none) try self.copyInto(dst, matched);
                const skip = self.here();
                try self.emit(.{ .op = .jump });
                self.body.items[variant_branch].c = self.here();
                for (literal_branches) |test_branch| self.body.items[test_branch].c = self.here();
                const otherwise = try self.expr(m.otherwise);
                if (dst != ir.none) try self.copyInto(dst, otherwise);
                self.patchTarget(skip, self.here());
                return dst;
            },
            .scalar_match => return self.scalarMatch(e),
            .result_match_values => |m| {
                const bindings = self.facts.result_value_bindings.get(e).?;
                const value = try self.expr(m.value);
                const dst = if (self.typeOf(e) == .unit) ir.none else try self.temp(self.typeOf(e));
                const failed = try self.temp(.bool);
                try self.emit(.{ .op = .is_result_fail, .a = failed, .b = value });
                const branch = self.here();
                try self.emit(.{ .op = .branch, .a = failed });
                const first = self.here();
                try self.lowerResultValueArm(m.arms[0], bindings[0], value, dst, e.span);
                const skip = self.here();
                try self.emit(.{ .op = .jump });
                const second = self.here();
                try self.lowerResultValueArm(m.arms[1], bindings[1], value, dst, e.span);
                self.body.items[branch].b = if (m.arms[0].pattern == .err) first else second;
                self.body.items[branch].c = if (m.arms[0].pattern == .ok) first else second;
                self.patchTarget(skip, self.here());
                return dst;
            },
            .variant => |name| {
                const ty = self.typeOf(e);
                const variants = self.facts.table.desc(ty).enumeration.variants;
                const index = for (variants, 0..) |variant, i| {
                    if (std.mem.eql(u8, variant, name)) break i;
                } else unreachable;
                return self.enumConstant(ty, @intCast(index));
            },
            .variant_payload => |payload| {
                if (self.facts.enum_constructors.get(e.id)) |variant| {
                    return self.enumPayload(e, variant, payload.args);
                }
                const family_type = self.typeOf(e);
                const family = self.facts.table.desc(family_type).error_family;
                const variant = family.variants[self.facts.error_variants[e.id]];
                const fields = if (variant.implicit_message and payload.args.len == 0) blk: {
                    const message = try self.temp(.str);
                    const name = try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ family.name, variant.name });
                    try self.emit(.{ .op = .const_str, .a = message, .b = try self.string(name) });
                    break :blk try self.list(&.{message});
                } else try self.errorPayload(variant, payload.args, payload.named, self.facts.call_plans.get(e.id));
                const dst = try self.temp(family_type);
                try self.emit(.{ .op = .typed_error_new, .a = dst, .b = fields, .c = self.facts.error_variants[e.id], .span = try self.span(e.span) });
                return dst;
            },
            .int => |v| {
                if (self.typeOf(e) != .uint) return self.constInt(v);
                const slot = try self.temp(.uint);
                try self.ints.append(self.arena, v);
                try self.emit(.{ .op = .const_unsigned, .a = slot, .b = @intCast(self.ints.items.len - 1) });
                return slot;
            },
            .float => |v| {
                const slot = try self.temp(.float);
                try self.ints.append(self.arena, @bitCast(v));
                try self.emit(.{ .op = .const_float, .a = slot, .b = @intCast(self.ints.items.len - 1) });
                return slot;
            },
            .uint, .duration => |v| {
                const slot = try self.temp(if (e.kind == .uint) .uint else .duration);
                try self.ints.append(self.arena, @bitCast(v));
                try self.emit(.{ .op = .const_unsigned, .a = slot, .b = @intCast(self.ints.items.len - 1) });
                return slot;
            },
            .env_string => |key| {
                const name = try self.constStr(key);
                const dst = try self.temp(self.typeOf(e));
                try self.emit(.{ .op = .env_get, .a = dst, .b = name, .c = ir.none, .span = try self.spanPair(e.span, e.span) });
                return dst;
            },
            .string => |bytes| {
                const ty = self.typeOf(e);
                return switch (ty) {
                    .path, .rel_path => self.constData(bytes, ty),
                    else => self.constStr(bytes),
                };
            },
            .regex => |bytes| return self.constRegex(bytes),
            .path => |bytes| return self.constData(bytes, self.typeOf(e)),
            .glob_literal => |pattern| {
                const result = try self.temp(self.typeOf(e));
                try self.emit(.{ .op = .glob_literal, .a = result, .b = try self.string(pattern), .span = try self.span(e.span) });
                return result;
            },
            .bytes => |bytes| return self.constData(bytes, .bytes),
            .boolean => |v| {
                const slot = try self.temp(.bool);
                try self.emit(.{ .op = .const_bool, .a = slot, .b = @intFromBool(v) });
                return slot;
            },
            .fstring => |parts| {
                var result: ?u32 = null;
                for (parts, 0..) |part, index| {
                    const shown = switch (part) {
                        .text => |t| try self.constStr(t),
                        .dollar_name => |d| try self.constStr(self.source.slice(d.span)),
                        .expr => |inner| try self.displayed(inner),
                        .pad => continue,
                    };
                    const piece = try self.padFragment(shown, parts[index + 1 ..]);
                    result = if (result) |acc| blk: {
                        const joined = try self.temp(.str);
                        try self.emit(.{ .op = .concat, .a = joined, .b = acc, .c = piece });
                        break :blk joined;
                    } else piece;
                }
                return result orelse self.constStr("");
            },
            .fpath => |parts| {
                var operands: std.ArrayList(u32) = .empty;
                for (parts, 0..) |part, index| {
                    const value = switch (part) {
                        .text => |t| try self.constStr(t),
                        .dollar_name => |d| try self.constStr(self.source.slice(d.span)),
                        .expr => |inner| try self.pathFragment(inner),
                        .pad => continue,
                    };
                    try operands.append(self.arena, try self.padFragment(value, parts[index + 1 ..]));
                }
                return self.interpolatePath(self.typeOf(e), operands.items, e.span);
            },
            .name => |name| {
                if (self.facts.bound_stream_collections.get(e.id)) |bound| {
                    const where = try self.span(e.span);
                    try self.emit(.{ .op = .scope_enter, .span = where });
                    self.cleanup_depth += 1;
                    defer self.cleanup_depth -= 1;
                    const rows = try self.collectStream(try self.ownStream(bound.slot, where, .stage), bound.next, self.typeOf(e), where);
                    try self.leaveWithValue(rows, where);
                    return rows;
                }
                if (self.facts.builtins[e.id] == .enum_variant) {
                    const ty = self.typeOf(e);
                    const variants = self.facts.table.desc(ty).enumeration.variants;
                    const index = for (variants, 0..) |variant, i| {
                        if (std.mem.eql(u8, variant, name)) break i;
                    } else unreachable;
                    const slot = try self.temp(ty);
                    try self.ints.append(self.arena, @intCast(index));
                    try self.emit(.{ .op = .const_int, .a = slot, .b = @intCast(self.ints.items.len - 1) });
                    return slot;
                }
                const ref = self.facts.refs[e.id];
                if (ref == .constant) {
                    const constant = self.facts.constants.items[ref.constant];
                    const ty = self.typeOf(e);
                    if (ty == .rel_path and (constant == .path or constant == .str))
                        return self.constData(if (constant == .path) constant.path else constant.str, ty);
                    if (self.facts.table.desc(ty) == .bounded and (constant == .int or constant == .uint))
                        return self.integerLiteral(ty, if (constant == .int) constant.int else @intCast(constant.uint));
                }
                // A null constant is read at the optional type it was
                // declared with.
                if (ref == .constant and self.facts.constants.items[ref.constant] == .null) {
                    const slot = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .const_null, .a = slot });
                    return slot;
                }
                const slot = try self.read(ref, e.span);
                const want = self.typeOf(e);
                const view = self.facts.table.view();
                // A narrowed read of an optional or union binding.
                const held = self.slots.items[slot];
                if (view.desc(want) == .bounded and (held == .int or held == .uint))
                    return self.requireSchema(slot, want, .require, e.span, e.span, false);
                // A successful Path type-test narrows the checked value,
                // but its binding still occupies the original Path slot.
                // Produce an authenticated RelPath slot before consumers
                // (especially parent/normalize) rely on that guarantee.
                if (want == .rel_path and view.present(held) == .path)
                    return self.requireSchema(slot, want, .require, e.span, e.span, false);
                if (held == .any and held != want) {
                    const dst = try self.temp(want);
                    try self.emit(.{ .op = .any_require, .a = dst, .b = slot, .span = try self.spanPair(e.span, e.span) });
                    return dst;
                }
                if (held != want and ((view.isOptional(held) and !view.isOptional(want)) or view.isUnion(held))) {
                    const dst = try self.temp(want);
                    try self.emit(.{ .op = .unwrap, .a = dst, .b = slot, .span = try self.span(e.span) });
                    return dst;
                }
                return slot;
            },
            .null => {
                const slot = try self.temp(.null);
                try self.emit(.{ .op = .const_null, .a = slot });
                return slot;
            },
            .paren => |inner| return self.expr(inner),
            .unary => |u| {
                const operand = try self.expr(u.operand);
                switch (u.op) {
                    .neg => {
                        const slot = try self.temp(self.typeOf(e));
                        try self.emit(.{ .op = .neg, .a = slot, .b = operand, .span = try self.span(e.span) });
                        return slot;
                    },
                    .not => {
                        const slot = try self.temp(.bool);
                        try self.emit(.{ .op = .not, .a = slot, .b = operand });
                        return slot;
                    },
                }
            },
            .binary => unreachable,
            .call => |call| {
                if (self.facts.enum_constructors.get(e.id)) |variant| {
                    return self.enumPayload(e, variant, call.args);
                }
                const result_constructor = self.facts.generic_constructors.get(e.id) orelse self.facts.builtins[e.id];
                if (result_constructor == .authored_proc_error) {
                    const message = try self.displayed(call.args[0]);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .result_fail, .a = dst, .b = message });
                    return dst;
                }
                if (result_constructor == .result_error) {
                    const early_cause = if (call.named.len == 1 and call.named[0].span.start < call.args[0].span.start) try self.expr(call.named[0].value) else ir.none;
                    const failure = try self.expr(call.args[0]);
                    const result_type = self.typeOf(e);
                    const dst = try self.temp(result_type);
                    const op: ir.Op = if (self.facts.table.desc(result_type) == .result) .result_fail else .result_error;
                    try self.emit(.{ .op = op, .a = dst, .b = failure });
                    if (call.named.len == 1) {
                        const cause = if (early_cause != ir.none) early_cause else try self.expr(call.named[0].value);
                        const attached = try self.temp(result_type);
                        try self.emit(.{ .op = .result_cause, .a = attached, .b = dst, .c = cause });
                        return attached;
                    }
                    return dst;
                }
                if (result_constructor == .result_ok) {
                    const result_type = self.typeOf(e);
                    const dst = try self.temp(result_type);
                    const descriptor = self.facts.table.view().desc(result_type);
                    const payload = switch (descriptor) { .typed_result => |result| result.item, .result => |result| result, else => .unit };
                    var item = if (call.args.len == 0) ir.none else if (payload == .unit) try self.expr(call.args[0]) else try self.dataExpr(call.args[0]);
                    if (item != ir.none and (descriptor == .result or (descriptor == .typed_result and descriptor.typed_result.failure == .str))) {
                        item = try self.convertRecordUint(item, payload, call.args[0].span, "value violates UInt constraint in List[Record]");
                    }
                    const where = if (self.facts.table.desc(payload) == .stream) try self.span(e.span) else ir.none;
                    try self.emit(.{ .op = .result_ok, .a = dst, .b = item, .span = where });
                    return dst;
                }
                if (result_constructor == .construct) return self.construct(e, call.args, call.named);
                if (self.facts.builtins[e.id] == .env_get) {
                    const name = try self.expr(call.args[0]);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .env_get, .a = dst, .b = name, .c = ir.none, .span = try self.spanPair(e.span, e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .path_construct) {
                    const input = try self.expr(call.args[0]);
                    const dst = try self.temp(.path);
                    try self.emit(.{ .op = .path_interpolate, .a = dst, .b = try self.list(&.{input}), .span = try self.span(e.span) });
                    return dst;
                }
                return self.callFunc(e, call.args, call.named);
            },
            .slice => |slice| {
                const receiver = try self.expr(slice.target);
                const guard = if (slice.access == .guarded) try self.beginGuardedSelection(receiver, self.typeOf(e), slice.target.span) else null;
                var source = if (guard) |g| g.present else receiver;
                // A bound that assigns variables must not change what came before it.
                const end_assigns = slice.end != null and !assignmentFree(slice.end.?);
                if (end_assigns or (slice.start != null and !assignmentFree(slice.start.?))) source = try self.savedCopy(source);
                var start = if (slice.start) |bound| try self.expr(bound) else ir.none;
                if (end_assigns and start != ir.none) start = try self.savedCopy(start);
                const end = if (slice.end) |bound| try self.expr(bound) else ir.none;
                const ty = if (guard) |g| switch (g.completion) {
                    .optional => self.facts.table.view().present(self.typeOf(e)),
                    .propagated => self.typeOf(e),
                } else self.typeOf(e);
                const dst = try self.temp(ty);
                try self.emit(.{ .op = .slice, .a = dst, .b = source, .c = start, .d = end });
                return if (guard) |g| self.finishGuardedSelection(g, dst) else dst;
            },
            .index => |x| {
                const target = try self.expr(x.target);
                if (x.access == .guarded) {
                    const guard = try self.beginGuardedSelection(target, self.typeOf(e), x.target.span);
                    if (self.facts.table.desc(self.slots.items[guard.present]) == .map) {
                        const item = self.facts.table.desc(self.slots.items[guard.present]).map.value;
                        const selected = try self.mapLookup(.map_index, guard.present, x.index, item, try self.span(e.span));
                        return self.finishGuardedSelection(guard, selected);
                    }
                    const item = self.facts.table.item(self.slots.items[guard.present]);
                    const index = try self.expr(x.index);
                    const selected = try self.temp(item);
                    try self.emit(.{ .op = .list_index, .a = selected, .b = guard.present, .c = index, .d = if (ast.negativeLiteralIndex(x.index) != null) ir.list_index_from_end else ir.none, .span = try self.span(e.span) });
                    return self.finishGuardedSelection(guard, selected);
                }
                if (self.facts.table.desc(self.slots.items[target]) == .map) {
                    if (assignmentFree(x.index)) return self.mapLookup(.map_index, target, x.index, self.typeOf(e), try self.span(e.span));
                    const saved = try self.temp(self.slots.items[target]);
                    try self.copyInto(saved, target);
                    return self.mapLookup(.map_index, saved, x.index, self.typeOf(e), try self.span(e.span));
                }
                if (self.facts.record_indexes.get(e.id)) |field| {
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .field_get, .a = dst, .b = target, .c = field, .span = try self.span(e.span) });
                    return dst;
                }
                if (self.slots.items[target] == .erased_record or self.facts.table.view().isRecord(self.slots.items[target])) {
                    const saved = try self.temp(.erased_record);
                    try self.copyInto(saved, target);
                    const key = try self.expr(x.index);
                    const dst = try self.temp(.any);
                    try self.emit(.{ .op = .record_read, .a = dst, .b = saved, .c = key, .span = try self.span(e.span) });
                    return dst;
                }
                const index = try self.expr(x.index);
                const dst = try self.temp(self.typeOf(e));
                try self.emit(.{ .op = .list_index, .a = dst, .b = target, .c = index, .d = if (ast.negativeLiteralIndex(x.index) != null) ir.list_index_from_end else ir.none, .span = try self.span(e.span) });
                return dst;
            },
            .record => |fields| {
                const ty = self.typeOf(e);
                if (self.facts.table.desc(ty) == .map) {
                    const entries = try self.arena.alloc(ast.MapEntry, fields.len);
                    for (fields, entries) |field, *entry| entry.* = .{ .field = field };
                    return self.mapLiteral(entries, ty);
                }
                const values = try self.arena.alloc(u32, fields.len);
                for (fields, values) |f, *v| v.* = if (self.facts.uint_comprehension_keys.contains(f.value.id))
                    try self.checkedMapKey(f.value, .uint)
                else
                    try self.expr(f.value);
                const t = self.facts.uint_record_inputs.get(e.id) orelse ty;
                const view = self.facts.table.view();
                var operands: std.ArrayList(u32) = .empty;
                for (view.desc(t).record) |sorted| {
                    for (fields, values) |f, v| {
                        if (std.mem.eql(u8, f.name, sorted.name)) try operands.append(self.arena, v);
                    }
                }
                const dst = try self.temp(t);
                try self.emit(.{ .op = .record_new, .a = dst, .b = try self.list(operands.items) });
                return dst;
            },
            .record_spread => |entries| {
                const ty = self.typeOf(e);
                if (self.facts.table.desc(ty) == .map) {
                    const map_entries = try self.arena.alloc(ast.MapEntry, entries.len);
                    for (entries, map_entries) |entry, *target| target.* = switch (entry) {
                        .field => |field| .{ .field = field },
                        .spread => |spread| .{ .spread = .{ .value = spread.value, .span = spread.span } },
                    };
                    return self.mapLiteral(map_entries, ty);
                }
                const operands = try self.arena.alloc(u32, self.facts.table.desc(ty).record.len);
                var spreads: std.ArrayList(u32) = .empty;
                for (entries) |entry| {
                    const value = try self.expr(entry.expression());
                    switch (entry) {
                        .field => |field| {
                            const field_index = self.facts.table.view().field(ty, field.name).?;
                            const saved = try self.temp(self.slots.items[value]);
                            try self.copyInto(saved, value);
                            operands[field_index] = saved;
                        },
                        .spread => {
                            const snapshot = try self.temp(self.slots.items[value]);
                            try self.copyInto(snapshot, value);
                            try spreads.append(self.arena, snapshot);
                            const fields = self.facts.table.desc(self.slots.items[value]).record;
                            for (fields, 0..) |field, index| {
                                const field_index = self.facts.table.view().field(ty, field.name).?;
                                const saved = try self.temp(field.ty);
                                try self.emit(.{ .op = .field_get, .a = saved, .b = value, .c = @intCast(index), .span = try self.span(e.span) });
                                operands[field_index] = saved;
                            }
                        },
                    }
                }
                const dst = try self.temp(ty);
                const spread_count: u32 = @intCast(spreads.items.len);
                try spreads.insertSlice(self.arena, 0, operands);
                try self.emit(.{ .op = .record_new, .a = dst, .b = try self.list(spreads.items), .c = spread_count });
                return dst;
            },
            .record_update => |entries| {
                const base = try self.expr(entries[0].spread.value);
                var result = try self.temp(self.slots.items[base]);
                try self.copyInto(result, base);
                for (entries[1..]) |entry| {
                    const field = entry.field;
                    const replacement = try self.expr(field.value);
                    result = try self.recordUpdate(result, field.name, field.path_tail, replacement, try self.span(field.span));
                }
                return result;
            },
            .map => |entries| return self.mapLiteral(entries, self.typeOf(e)),
            .is_result => |x| {
                const value = try self.expr(x.value);
                const failed = try self.temp(.bool);
                if (x.payload == .err_facet) {
                    try self.emitResultFacetTest(value, self.source.slice(x.payload.err_facet), failed);
                    return failed;
                }
                try self.emit(.{ .op = .is_result_fail, .a = failed, .b = value });
                if (x.nested_ok) |ok| {
                    const matched = try self.temp(.bool);
                    try self.emit(.{ .op = .const_bool, .a = matched, .b = 0 });
                    const branch = self.here();
                    try self.emit(.{ .op = .branch, .a = failed, .c = branch + 1 });
                    const ty = self.facts.table.desc(self.slots.items[value]);
                    const payload = try self.temp(if (ty == .result) ty.result else ty.typed_result.item);
                    try self.emit(.{ .op = .result_value, .a = payload, .b = value, .span = try self.spanPair(e.span, e.span) });
                    try self.emit(.{ .op = .is_result_fail, .a = matched, .b = payload });
                    if (ok) try self.emit(.{ .op = .not, .a = matched, .b = matched });
                    self.body.items[branch].b = self.here();
                    return matched;
                }
                if (x.literal) |literal| {
                    const matched = try self.temp(.bool);
                    try self.emit(.{ .op = .const_bool, .a = matched, .b = 0 });
                    const branch = self.here();
                    try self.emit(.{ .op = .branch, .a = failed });
                    const is_ok = x.payload == .ok;
                    if (is_ok) self.body.items[branch].c = self.here() else self.body.items[branch].b = self.here();
                    const value_ty = self.facts.table.desc(self.slots.items[value]);
                    const payload_ty = if (is_ok) (if (value_ty == .result) value_ty.result else value_ty.typed_result.item) else (if (value_ty == .result) self.typeOf(literal) else value_ty.typed_result.failure);
                    const payload = try self.temp(if (self.typeOf(literal) == .null) payload_ty else self.typeOf(literal));
                    try self.emit(.{ .op = if (is_ok) .result_value else .result_error_value, .a = payload, .b = value, .span = if (is_ok) try self.spanPair(e.span, e.span) else try self.span(e.span) });
                    const expected = if (self.typeOf(literal) == .null) blk: {
                        const null_slot = try self.temp(payload_ty);
                        try self.emit(.{ .op = .const_null, .a = null_slot });
                        break :blk null_slot;
                    } else try self.expr(literal);
                    try self.emit(.{ .op = .eq, .a = matched, .b = payload, .c = expected });
                    if (is_ok) self.body.items[branch].b = self.here() else self.body.items[branch].c = self.here();
                    return matched;
                }
                if (x.payload == .err) return failed;
                const ok = try self.temp(.bool);
                try self.emit(.{ .op = .not, .a = ok, .b = failed });
                return ok;
            },
            .text_conversion => |value| {
                const source = try self.expr(value);
                const dst = try self.temp(.str);
                try self.emit(.{ .op = .text_convert, .a = dst, .b = source, .d = if (self.recovery != null) 1 else ir.none, .span = try self.spanPair(e.span, e.span) });
                return dst;
            },
            .path_conversion => |value| {
                const source = try self.expr(value);
                const dst = try self.temp(.path);
                try self.emit(.{ .op = .path_convert, .a = dst, .b = source, .d = if (self.recovery != null) 1 else ir.none, .span = try self.spanPair(e.span, e.span) });
                return dst;
            },
            .is_type => |x| {
                const value = try self.expr(x.value);
                const dst = try self.temp(.bool);
                if (self.facts.schema_type_tests.get(e.id)) |checked_type| {
                    const checked = try self.requireSchema(value, checked_type, .require, x.ty.span, e.span, true);
                    const failed = try self.temp(.bool);
                    try self.emit(.{ .op = .is_result_fail, .a = failed, .b = checked });
                    try self.emit(.{ .op = .not, .a = dst, .b = failed });
                } else if (self.facts.tested_failure_facets.get(e.id)) |facet_name| {
                    try self.emitResultFacetTest(value, facet_name, dst);
                } else if (self.facts.scalar_pattern_variants.get(e)) |variant| {
                    try self.emit(.{ .op = .enum_is, .a = dst, .b = value, .c = variant });
                } else if (self.facts.tested_error_facets.get(e.id)) |variants| {
                    try self.emit(.{ .op = .const_bool, .a = dst, .b = 0 });
                    for (variants) |variant| {
                        const matches = try self.temp(.bool);
                        try self.emit(.{ .op = .is_error_variant, .a = matches, .b = value, .c = variant });
                        const branch = self.here();
                        try self.emit(.{ .op = .branch, .a = matches, .b = branch + 1 });
                        try self.emit(.{ .op = .const_bool, .a = dst, .b = 1 });
                        self.body.items[branch].c = self.here();
                    }
                } else if (self.facts.tested_error_variants.get(e.id)) |variant| {
                    if (self.facts.table.desc(self.typeOf(x.value)) == .error_family) {
                        try self.emit(.{ .op = .is_error_variant, .a = dst, .b = value, .c = variant });
                    } else {
                        try self.emit(.{ .op = .is_result_error_variant, .a = dst, .b = value, .c = @intFromEnum(self.facts.tested[e.id]), .d = variant });
                    }
                } else if (self.staticErrorTypeTest(self.facts.tested[e.id], self.typeOf(x.value))) {
                    try self.emit(.{ .op = .const_bool, .a = dst, .b = 1 });
                } else try self.emit(.{ .op = .is_type, .a = dst, .b = value, .c = @intFromEnum(self.facts.tested[e.id]) });
                return dst;
            },
            .field => |f| {
                switch (self.facts.builtins[e.id]) {
                    .host_call, .path_name, .path_parent => |field| {
                        // `?.` on a plain Path is the same as `.`.
                        if (f.access != .guarded or self.typeOf(f.target) == .path) return self.simpleField(e, field, self.typeOf(e), try self.expr(f.target));
                        const guard = try self.beginGuardedSelection(try self.expr(f.target), self.typeOf(e), f.target.span);
                        return self.finishGuardedSelection(guard, try self.simpleField(e, field, self.facts.table.view().present(self.typeOf(e)), guard.present));
                    },
                    else => {},
                }
                if (self.facts.builtins[e.id] == .status_ok) {
                    if (f.access == .guarded) {
                        const guard = try self.beginGuardedSelection(try self.expr(f.target), self.typeOf(e), f.target.span);
                        const selected = try self.temp(.bool);
                        try self.emit(.{ .op = .status_test, .a = selected, .b = guard.present, .c = @intFromEnum(ir.StatusTest.ok), .span = try self.span(e.span) });
                        return self.finishGuardedSelection(guard, selected);
                    }
                    const dst = try self.temp(.bool);
                    try self.emit(.{ .op = .status_test, .a = dst, .b = try self.expr(f.target), .c = @intFromEnum(ir.StatusTest.ok), .span = try self.span(e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .status_kind or self.facts.builtins[e.id] == .status_segments) {
                    const op: ir.Op = if (self.facts.builtins[e.id] == .status_kind) .status_kind else .status_segments;
                    if (f.access == .guarded) {
                        const guard = try self.beginGuardedSelection(try self.expr(f.target), self.typeOf(e), f.target.span);
                        const selected = try self.temp(self.facts.table.view().present(self.typeOf(e)));
                        try self.emit(.{ .op = op, .a = selected, .b = guard.present, .span = try self.span(e.span) });
                        return self.finishGuardedSelection(guard, selected);
                    }
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = op, .a = dst, .b = try self.expr(f.target), .span = try self.span(e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .env_typed_read) {
                    const namespace = f.target.kind.field.name;
                    const mode: u32 = if (std.mem.eql(u8, namespace, "Path")) @intFromEnum(ir.EnvRead.path) else if (std.mem.eql(u8, namespace, "PathList")) @intFromEnum(ir.EnvRead.path_list) else ir.none;
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .env_get, .a = dst, .b = try self.constStr(f.name), .c = ir.none, .d = mode, .span = try self.spanPair(e.span, e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .env_path_value) {
                    const dst = try self.temp(.env_path_list);
                    try self.emit(.{ .op = .env_path_value, .a = dst });
                    return dst;
                }
                if (self.facts.enum_constructors.get(e.id)) |ordinal| {
                    const result = try self.temp(self.typeOf(e));
                    try self.ints.append(self.arena, ordinal);
                    try self.emit(.{ .op = .const_int, .a = result, .b = @intCast(self.ints.items.len - 1) });
                    return result;
                }
                if (self.facts.builtins[e.id] == .module_member) {
                    const value = try self.read(self.facts.refs[e.id], e.span);
                    const ty = self.typeOf(e);
                    if (self.slots.items[value] == ty) return value;
                    const widened = try self.temp(ty);
                    try self.copyInto(widened, value);
                    return widened;
                }
                const target = try self.expr(f.target);
                const receiver = self.facts.table.desc(self.typeOf(f.target));
                if (receiver == .loaded_module and f.access == .direct) {
                    const dst = try self.temp(.any);
                    try self.emit(.{ .op = .module_get, .a = dst, .b = target, .c = try self.string(f.name), .span = try self.span(e.span) });
                    return dst;
                }
                if (f.access == .guarded or receiver == .result or receiver == .typed_result)
                    return self.guardedField(target, f.name, self.typeOf(e), f.target.span, e.span);
                if (processHandleFieldCall(self.facts.builtins[e.id])) |call| {
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .process_call, .a = dst, .b = try self.list(&.{target}), .c = @intFromEnum(call) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .path_parent) {
                    const result = try self.temp(.path);
                    try self.emit(.{ .op = .path_parent, .a = result, .b = target });
                    return result;
                }
                if (self.slots.items[target] == .fs_lock) {
                    const result = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .fs_lock_field, .a = result, .b = target });
                    return result;
                }
                const target_desc = self.facts.table.desc(self.slots.items[target]);
                // `.context` adds to the message without changing the declared field.
                if (target_desc == .error_family and std.mem.eql(u8, f.name, "message")) {
                    const dst = try self.temp(.str);
                    try self.emit(.{ .op = .failure_message, .a = dst, .b = target });
                    return dst;
                }
                if (target_desc == .error_family and std.mem.eql(u8, f.name, "errno")) {
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .failure_errno, .a = dst, .b = target });
                    return dst;
                }
                if (target_desc == .error_family and std.mem.eql(u8, f.name, "kind")) {
                    const dst = try self.temp(.str);
                    try self.emit(.{ .op = .failure_kind, .a = dst, .b = target });
                    return dst;
                }
                if (target_desc == .failure) {
                    const ty = self.typeOf(e);
                    const dst = try self.temp(ty);
                    try self.emit(.{ .op = if (ty == .str) .failure_message else .failure_errno, .a = dst, .b = target });
                    return dst;
                }
                if (self.slots.items[target] == .erased_record) {
                    const key = try self.temp(.str);
                    try self.emit(.{ .op = .const_str, .a = key, .b = try self.string(f.name) });
                    const dst = try self.temp(.any);
                    try self.emit(.{ .op = .record_read, .a = dst, .b = target, .c = key, .span = try self.span(e.span) });
                    return dst;
                }
                const index = self.facts.table.view().field(self.slots.items[target], f.name) orelse {
                    const record = try self.temp(.erased_record);
                    try self.copyInto(record, target);
                    const key = try self.constStr(f.name);
                    const dst = try self.temp(.any);
                    try self.emit(.{ .op = .record_read, .a = dst, .b = record, .c = key, .span = try self.span(e.span) });
                    return dst;
                };
                return self.readRecordField(target, index, self.typeOf(e), e.span);
            },
            .list => |items| {
                const source_type = self.facts.uint_list_inputs.get(e.id) orelse self.typeOf(e);
                var has_spread = false;
                for (items) |item| if (item.kind == .spread) {
                    has_spread = true;
                    break;
                };
                if (has_spread) {
                    const nonempty = self.facts.table.desc(source_type) == .nonempty;
                    const build_type = if (nonempty) self.shapeListType(self.facts.table.item(source_type)) else source_type;
                    var dst = try self.temp(build_type);
                    try self.emit(.{ .op = .list_new, .a = dst, .b = try self.list(&.{}) });
                    const proof = if (nonempty) self.facts.nonempty_list_proofs.get(e.id).? else null;
                    for (items, 0..) |item, index| {
                        const piece = if (item.kind == .spread) try self.expr(item.kind.spread) else blk: {
                            const value = try self.convertRecordUint(try self.dataExpr(item), self.facts.table.item(source_type), e.span, "value violates UInt constraint in List[Record]");
                            const single = try self.temp(if (proof != null and proof.? == index) source_type else build_type);
                            try self.emit(.{ .op = .list_new, .a = single, .b = try self.list(&.{value}) });
                            break :blk single;
                        };
                        if (proof != null and proof.? == index) {
                            const combined = try self.temp(source_type);
                            try self.emit(.{ .op = .list_concat, .a = combined, .b = dst, .c = piece });
                            dst = combined;
                            continue;
                        }
                        try self.emit(.{ .op = .list_extend, .a = dst, .b = piece });
                    }
                    if (source_type == self.typeOf(e)) return dst;
                    const checked = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .require_uint_list, .a = checked, .b = dst, .c = @intFromBool(self.facts.table.desc(self.facts.table.item(self.typeOf(e))) == .optional), .span = try self.span(e.span) });
                    return checked;
                }
                var operands: std.ArrayList(u32) = .empty;
                for (items) |item| try operands.append(self.arena, try self.dataExpr(item));
                for (operands.items) |*value| value.* = try self.convertRecordUint(value.*, self.facts.table.item(source_type), e.span, "value violates UInt constraint in List[Record]");
                const dst = try self.temp(source_type);
                try self.emit(.{ .op = .list_new, .a = dst, .b = try self.list(operands.items) });
                if (source_type == self.typeOf(e)) return dst;
                const checked = try self.temp(self.typeOf(e));
                try self.emit(.{ .op = .require_uint_list, .a = checked, .b = dst, .c = @intFromBool(self.facts.table.desc(self.facts.table.item(self.typeOf(e))) == .optional), .span = try self.span(e.span) });
                return checked;
            },
            .spread => unreachable,
            .named_spread => |inner| {
                const record = try self.expr(inner);
                const view = self.facts.table.view();
                const record_type = self.slots.items[record];
                const field = view.field(record_type, @tagName(e.stage_spread_parameter.?)).?;
                return self.readStageOption(record, field, view.desc(record_type).record[field].ty, self.typeOf(e), try self.span(e.span));
            },
            .method => |m| {
                const previous_terminal = self.trace_terminal;
                defer self.trace_terminal = previous_terminal;
                if (m.pipeline_count) self.trace_terminal = .{ .input = m.receiver, .span = e.span, .kind = .count };
                if (m.pipeline_count and self.countsStream(self.typeOf(m.receiver))) return self.countStreamValue(m.receiver, e.span);
                if (self.facts.value_collections.contains(e.id) and std.mem.eql(u8, m.name, "collect")) return self.collectValue(e, m.receiver);
                if (self.facts.method_collections.contains(e.id)) {
                    var receiver = m.receiver;
                    while (receiver.kind == .paren) receiver = receiver.kind.paren;
                    return self.collectStreamValue(e, receiver);
                }
                if (self.facts.empty_map_calls.contains(e.id)) {
                    if (self.typeOf(e) == .unit) return ir.none;
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .map_new, .a = dst, .b = try self.list(&.{}) });
                    return dst;
                }
                if (self.facts.enum_constructors.get(e.id)) |ordinal| {
                    return self.enumPayload(e, ordinal, m.args);
                }
                if (self.facts.builtins[e.id] == .indexed_closed_call or self.facts.builtins[e.id] == .field_closed_call) {
                    const receiver = if (self.facts.builtins[e.id] == .field_closed_call) field: {
                        const record = try self.expr(m.receiver);
                        const view = self.facts.table.view();
                        const record_type = self.slots.items[record];
                        const index = view.field(record_type, m.name).?;
                        const callable = try self.temp(view.desc(record_type).record[index].ty);
                        try self.emit(.{ .op = .field_get, .a = callable, .b = record, .c = index, .span = try self.span(e.span) });
                        break :field callable;
                    } else try self.lowerGivenArgument(m.receiver, .snapshot);
                    const args = try self.closedCallArguments(receiver, m.args, m.named, self.facts.call_plans.get(e.id).?, e.span);
                    var operands: std.ArrayList(u32) = .empty;
                    try operands.append(self.arena, receiver);
                    try operands.appendSlice(self.arena, args);
                    const result_type = self.typeOf(e);
                    const result = if (result_type == .unit) ir.none else try self.temp(result_type);
                    const observes = self.facts.table.view().observesFailure(result_type) and self.observesResult(e);
                    try self.emit(.{ .op = .closed_call, .a = result, .b = try self.list(operands.items), .d = if (observes) ir.call_observe_result else ir.none, .span = try self.span(e.span) });
                    return result;
                }
                if (self.facts.builtins[e.id] == .module_load) {
                    const path = if (m.args.len == 1) m.args[0] else m.named[0].value;
                    const source = try self.expr(path);
                    const result = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .module_load, .a = result, .b = source, .span = try self.span(e.span) });
                    return result;
                }
                if (self.facts.builtins[e.id] == .module_check) {
                    const source = try self.expr(m.receiver);
                    const result = try self.temp(self.typeOf(e));
                    const handle = self.facts.table.desc(self.typeOf(e)).result;
                    const contract = self.facts.table.desc(handle).module_handle;
                    try self.emit(.{ .op = .module_check, .a = result, .b = source, .c = contract, .span = try self.span(e.span) });
                    return result;
                }
                if (self.facts.builtins[e.id] == .json_decode) {
                    const input = try self.expr(if (m.args.len == 1) m.args[0] else m.named[0].value);
                    const result = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .json_decode, .a = result, .b = input, .span = try self.spanPair(e.span, e.span) });
                    return result;
                }
                if (self.facts.builtins[e.id] == .json_schema) {
                    const at = try self.spanPair(e.span, e.span);
                    const schema = self.facts.json_schemas.get(e.id).?;
                    const text = try self.temp(.str);
                    try self.emit(.{ .op = .const_str, .a = text, .b = try self.string(schema.text) });
                    const decoded = try self.temp(schema.decoded);
                    try self.emit(.{ .op = .json_decode, .a = decoded, .b = text, .span = at });
                    const document = try self.temp(.any);
                    try self.emit(.{ .op = .result_value, .a = document, .b = decoded, .d = ir.fatal_propagation, .span = at });
                    const result = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .any_require, .a = result, .b = document, .c = @intFromEnum(ir.SchemaCheck.require), .d = ir.schema_unwrapped, .span = at });
                    return result;
                }
                if (self.facts.builtins[e.id] == .json_edit) {
                    const args = try self.argumentsWithMode(m.args, m.named, self.facts.call_plans.get(e.id).?, .snapshot);
                    const result = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .json_edit, .a = result, .b = args[0], .c = args[1], .d = if (args.len == 3) args[2] else ir.none, .span = try self.spanPair(e.span, e.span) });
                    return result;
                }
                if (self.facts.builtins[e.id] == .json_get) {
                    const input = try self.temp(self.typeOf(m.args[0]));
                    try self.copyInto(input, try self.expr(m.args[0]));
                    const path = try self.lowerGivenArgument(m.args[1], .snapshot);
                    const fallback = if (m.args.len == 3) try self.expr(m.args[2]) else ir.none;
                    const result = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .json_get, .a = result, .b = input, .c = path, .d = fallback });
                    return result;
                }
                if (self.facts.builtins[e.id] == .result_context) {
                    const receiver = try self.expr(m.receiver);
                    const args = try self.arguments(m.args, m.named, self.facts.call_plans.get(e.id));
                    const kind = args[0];
                    const message = args[1];
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .result_context, .a = dst, .b = receiver, .c = kind, .d = message });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .typed_error) {
                    const family_type = self.typeOf(e);
                    const family = self.facts.table.desc(family_type).error_family;
                    const variant = family.variants[self.facts.error_variants[e.id]];
                    const fields = if (variant.implicit_message and m.args.len == 0) blk: {
                        const message = try self.temp(.str);
                        const name = try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ family.name, variant.name });
                        try self.emit(.{ .op = .const_str, .a = message, .b = try self.string(name) });
                        break :blk try self.list(&.{message});
                    } else try self.errorPayload(variant, m.args, m.named, self.facts.call_plans.get(e.id));
                    const dst = try self.temp(family_type);
                    try self.emit(.{ .op = .typed_error_new, .a = dst, .b = fields, .c = self.facts.error_variants[e.id], .span = try self.span(e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .path_read_prefix) {
                    const receiver = try self.expr(m.receiver);
                    const count = try self.expr(m.args[0]);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .path_read_prefix, .a = dst, .b = receiver, .c = count, .span = try self.spanPair(e.span, e.span) });
                    return dst;
                }
                if (pathQueryOp(self.facts.builtins[e.id])) |operation| {
                    const guarded_receiver = self.facts.guarded_method_receivers.get(e.id);
                    const checked_receiver = if (guarded_receiver) |value| value else m.receiver;
                    const receiver = try self.expr(checked_receiver);
                    const guard = if (guarded_receiver != null) try self.beginGuardedSelection(receiver, self.typeOf(e), checked_receiver.span) else null;
                    const dst = try self.temp(if (guard != null) self.facts.table.view().present(self.typeOf(e)) else self.typeOf(e));
                    const follow = if (operation == .path_exists and m.named.len == 1) try self.expr(m.named[0].value) else ir.none;
                    try self.emit(.{ .op = operation, .a = dst, .b = if (guard) |selection| selection.present else receiver, .c = follow, .span = try self.spanPair(e.span, e.span) });
                    return if (guard) |selection| self.finishGuardedSelection(selection, dst) else dst;
                }
                if (self.facts.builtins[e.id] == .error_fail) {
                    const message = if (self.facts.call_plans.get(e.id)) |plan|
                        (try self.arguments(m.args, m.named, plan))[0]
                    else
                        try self.expr(if (m.args.len == 1) m.args[0] else m.named[0].value);
                    const dst = try self.temp(self.typeOf(e));
                    const origin = if (self.result_completion == e.id) try self.spanThroughLine(e.span) else ir.none;
                    try self.emit(.{ .op = .result_fail, .a = dst, .b = message, .span = origin });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .test_skip) return self.testStop(e, m);
                if (self.facts.builtins[e.id] == .test_skip_result) {
                    const message = if (m.args.len == 1) try self.expr(m.args[0]) else try self.constStr("test skipped");
                    const dst = try self.temp(self.typeOf(e));
                    const origin = if (self.result_completion == e.id) try self.spanThroughLine(e.span) else ir.none;
                    try self.emit(.{ .op = .result_fail, .a = dst, .b = message, .c = ir.test_skip_failure, .span = origin });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .test_timeout) {
                    const args = self.facts.test_timeouts.get(e.id).?;
                    var slots: [2]u32 = undefined;
                    const first: usize = if (args[0].?.span.start < args[1].?.span.start) 0 else 1;
                    slots[first] = try self.expr(args[first].?);
                    slots[1 - first] = try self.expr(args[1 - first].?);
                    try self.emit(.{ .op = .test_timeout, .a = slots[0], .b = slots[1] });
                    return ir.none;
                }
                if (self.facts.test_assertion_args.get(e.id)) |assertion_args| {
                    var args = assertion_args;
                    var slots: [3]u32 = @splat(ir.none);
                    for (0..args.len) |_| {
                        var next: ?usize = null;
                        for (args, 0..) |arg, i| if (arg) |value| {
                            if (next == null or value.span.start < args[next.?].?.span.start) next = i;
                        };
                        const i = next orelse break;
                        slots[i] = try self.lowerGivenArgument(args[i].?, .normal);
                        args[i] = null;
                    }
                    const result = try self.temp(self.typeOf(e));
                    if (self.facts.builtins[e.id] == .test_fail) {
                        const condition = try self.temp(.bool);
                        try self.emit(.{ .op = .const_bool, .a = condition, .b = 0 });
                        const message = if (slots[0] != ir.none) slots[0] else try self.constStr("test failed");
                        try self.emit(.{ .op = .test_ok, .a = result, .b = condition, .c = message, .span = try self.span(e.span) });
                        return result;
                    }
                    const op: ir.Op = switch (self.facts.builtins[e.id]) {
                        .test_error_kind => .test_error_kind,
                        .test_eq => .test_eq,
                        .test_ne => .test_ne,
                        .test_ok => .test_ok,
                        else => unreachable,
                    };
                    try self.emit(.{ .op = op, .a = result, .b = slots[0], .c = slots[1], .d = slots[2], .span = try self.spanThroughLinePair(e.span, e.span) });
                    return result;
                }
                switch (self.facts.builtins[e.id]) {
                    .test_temp, .test_script, .env_int => |builtin| {
                        const dst = try self.temp(self.typeOf(e));
                        const spans = try self.spanPair(e.span, e.span);
                        switch (builtin) {
                            .test_temp => try self.testTemp(e, dst, spans),
                            .test_script => try self.testScript(e, dst, spans),
                            .env_int => try self.envInt(e, dst, spans),
                            else => unreachable,
                        }
                        return dst;
                    },
                    else => {},
                }
                if (self.facts.builtins[e.id] == .process_script_path) {
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .process_script_path, .a = dst, .span = try self.spanPair(e.span, e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .env_path_prepend or self.facts.builtins[e.id] == .env_path_append or self.facts.builtins[e.id] == .env_path_pop) {
                    const receiver = try self.expr(m.receiver);
                    const arg = if (m.args.len != 0) try self.expr(m.args[0]) else if (m.named.len != 0) try self.expr(m.named[0].value) else ir.none;
                    const dst = try self.temp(self.typeOf(e));
                    const action: u32 = if (self.facts.builtins[e.id] == .env_path_prepend) 0 else if (self.facts.builtins[e.id] == .env_path_append) 1 else 2;
                    try self.emit(.{ .op = .env_path_change, .a = dst, .b = receiver, .c = arg, .d = action, .span = try self.spanThroughLinePair(e.span, self.statement_span orelse e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .path_stream_lines or self.facts.builtins[e.id] == .path_stream_bytes) {
                    const receiver = try self.expr(m.receiver);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .path_stream, .a = dst, .b = receiver, .c = @intFromBool(self.facts.builtins[e.id] == .path_stream_bytes), .span = try self.spanPair(e.span, e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .path_resolve) {
                    const receiver = try self.expr(m.receiver);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .path_resolve, .a = dst, .b = receiver, .span = try self.spanPair(e.span, e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .path_touch_from) {
                    const receiver = try self.expr(m.receiver);
                    const reference = try self.expr(if (m.args.len != 0) m.args[0] else m.named[0].value);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .path_touch_from, .a = dst, .b = receiver, .c = reference, .span = try self.spanPair(e.span, e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .fs_symlink) {
                    var operands = [_]u32{ try self.expr(m.args[1]), try self.expr(m.args[0]) };
                    const call = @import("host.zig").Call.path_symlink;
                    for (&operands, 0..) |*operand, index| {
                        if (operand.* == ir.none) continue;
                        const arg = @import("host.zig").operandArg(call, index);
                        const widen: ?ir.Type = if (self.slots.items[operand.*] == .uint and arg == .int) .int else if (self.slots.items[operand.*] == .rel_path and arg == .path) .path else null;
                        const widened = try self.temp(widen orelse continue);
                        try self.copyInto(widened, operand.*);
                        operand.* = widened;
                    }
                    const result = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .host_call, .a = result, .b = try self.list(&operands), .c = @intFromEnum(call), .d = ir.none, .span = try self.spanPair(e.span, e.span) });
                    return result;
                }
                if (self.facts.builtins[e.id] == .env_get or self.facts.builtins[e.id] == .env_get_or) {
                    const name = try self.expr(if (m.args.len != 0) m.args[0] else m.named[0].value);
                    const fallback = if (self.facts.builtins[e.id] == .env_get) ir.none else if (m.args.len == 2) try self.expr(m.args[1]) else try self.constStr("");
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .env_get, .a = dst, .b = name, .c = fallback, .span = try self.spanPair(e.span, e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .host_call) {
                    if (self.facts.guarded_optional_calls.get(e.id)) |inner| {
                        return self.guardedHostMethod(e, m, inner);
                    }
                    return self.hostMethod(e, self.facts.host_calls.get(e.id).?, self.typeOf(e));
                }
                switch (self.facts.builtins[e.id]) {
                    .fs_root_read, .fs_root_metadata, .fs_root_readlink => |builtin| {
                        const root = try self.lowerGivenArgument(m.receiver, .snapshot);
                        const args = try self.argumentsWithMode(m.args, m.named, self.facts.call_plans.get(e.id).?, .snapshot);
                        const result = try self.temp(self.typeOf(e));
                        const op: ir.Op = switch (builtin) {
                            .fs_root_read => .fs_root_read,
                            .fs_root_metadata => .fs_root_metadata,
                            .fs_root_readlink => .fs_root_readlink,
                            else => unreachable,
                        };
                        try self.emit(.{ .op = op, .a = result, .b = root, .c = args[0], .d = if (args.len == 2) args[1] else ir.none, .span = try self.spanPair(e.span, e.span) });
                        return result;
                    },
                    else => {},
                }
                if (self.facts.builtins[e.id] == .fs_root_command) {
                    const root = try self.expr(m.receiver);
                    const values = try self.arguments(m.args, m.named, self.facts.call_plans.get(e.id).?);
                    const plan = try self.temp(.command);
                    try self.emit(.{ .op = .process_command, .a = plan, .b = try self.list(values), .span = try self.span(e.span) });
                    const held = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .host_call, .a = held, .b = try self.list(&.{ root, plan }), .c = @intFromEnum(@import("host.zig").Call.fs_root_command), .d = ir.none, .span = try self.spanPair(e.span, e.span) });
                    return held;
                }
                if (self.facts.builtins[e.id] == .fs_open_root) {
                    const input = try self.expr(if (m.args.len == 1) m.args[0] else m.named[0].value);
                    const result = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .fs_open_root, .a = result, .b = input, .span = try self.spanPair(e.span, e.span) });
                    return result;
                }
                if (self.facts.builtins[e.id] == .fs_cwd) {
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .fs_cwd, .a = dst });
                    return dst;
                }
                if ((self.facts.inferred_methods.get(e.id) orelse self.facts.builtins[e.id]) == .set_empty) {
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .set_empty, .a = dst });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .set_from) {
                    const source = try self.expr(if (m.args.len != 0) m.args[0] else m.receiver);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .set_from_list, .a = dst, .b = source });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .bytes_from_ints) {
                    const argument = if (m.args.len == 1) m.args[0] else m.named[0].value;
                    const source = try self.expr(argument);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .bytes_from_ints, .a = dst, .b = source, .span = try self.spanPair(e.span, e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .bytes_unpack_be) {
                    const args = try self.arguments(m.args, m.named, self.facts.call_plans.get(e.id).?);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .bytes_unpack_be, .a = dst, .b = args[0], .c = args[1], .d = args[2], .span = try self.spanPair(e.span, e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .bytes_concat) {
                    const argument = if (m.args.len == 1) m.args[0] else m.named[0].value;
                    const chunks = try self.expr(argument);
                    const dst = try self.temp(.bytes);
                    try self.emit(.{ .op = .list_join, .a = dst, .b = chunks, .c = ir.none });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .random_bytes) {
                    const argument = if (m.args.len == 1) m.args[0] else m.named[0].value;
                    const count = try self.expr(argument);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .random_bytes, .a = dst, .b = count, .span = try self.span(e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .io_stdin_bytes) {
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .io_stdin_bytes, .a = dst, .span = try self.spanPair(e.span, e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .io_write_stdout or self.facts.builtins[e.id] == .io_write_stdout_bytes or self.facts.builtins[e.id] == .io_flush_stdout) {
                    const op: ir.Op = switch (self.facts.builtins[e.id]) { .io_write_stdout => .io_write_stdout, .io_write_stdout_bytes => .io_write_stdout_bytes, .io_flush_stdout => .io_flush_stdout, else => unreachable };
                    const argument = if (op == .io_flush_stdout) ir.none else try self.expr(if (m.args.len == 1) m.args[0] else m.named[0].value);
                    const result = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = op, .a = result, .b = argument, .span = try self.span(e.span) });
                    return result;
                }
                if (self.facts.builtins[e.id] == .io_write_stderr) {
                    const argument = if (m.args.len == 1) m.args[0] else m.named[0].value;
                    try self.emit(.{ .op = .io_write_stderr, .a = try self.expr(argument) });
                    const result = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .result_ok, .a = result, .b = ir.none });
                    return result;
                }
                if (self.facts.builtins[e.id] == .process_command) {
                    const values = try self.arguments(m.args, m.named, self.facts.call_plans.get(e.id).?);
                    const dst = try self.temp(.command);
                    try self.emit(.{ .op = .process_command, .a = dst, .b = try self.list(values), .span = try self.span(e.span) });
                    return dst;
                }
                if (processCall(self.facts.builtins[e.id])) |call| {
                    var operands: [3]u32 = undefined;
                    var count: usize = 0;
                    var given: u32 = 0;
                    if (call == .cancel) {
                        operands[0] = try self.expr(m.receiver);
                        count = 1;
                        var signal: ?u32 = null;
                        var grace: ?u32 = null;
                        for (m.args, 0..) |arg, index| {
                            const slot = try self.expr(arg);
                            if (index == 1) grace = slot else signal = slot;
                        }
                        for (m.named) |arg| {
                            const slot = try self.expr(arg.value);
                            if (std.mem.eql(u8, arg.name, "signal")) signal = slot else grace = slot;
                        }
                        if (signal) |slot| {
                            operands[count] = slot;
                            count += 1;
                            given |= ir.process_signal_given;
                        }
                        if (grace) |slot| {
                            operands[count] = slot;
                            count += 1;
                            given |= ir.process_grace_given;
                        }
                    } else {
                        for (m.args) |arg| {
                            operands[count] = try self.expr(arg);
                            count += 1;
                        }
                        for (m.named) |arg| {
                            operands[count] = try self.expr(arg.value);
                            count += 1;
                        }
                        if ((call == .kill or call == .kill_group) and count == 2) given |= ir.process_signal_given;
                    }
                    const dst = try self.temp(self.typeOf(e));
                    const call_span = switch (call) {
                        .kill, .kill_group, .wait_timeout, .wait_any, .wait_ready => try self.spanPair(e.span, self.throughTerminator(self.statement_span orelse e.span)),
                        else => try self.span(e.span),
                    };
                    try self.emit(.{ .op = .process_call, .a = dst, .b = try self.list(operands[0..count]), .c = @intFromEnum(call), .d = given, .span = call_span });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .process_run) {
                    const given = check.processRunArguments(m).?;
                    const mask_first = if (given.umask) |mask| mask.span.start < given.command.span.start else false;
                    const early_mask = if (mask_first) try self.expr(given.umask.?) else ir.none;
                    const plan = try self.expr(given.command);
                    const mask = if (mask_first) early_mask else if (given.umask) |mask| try self.expr(mask) else ir.none;
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .process_run, .a = dst, .b = plan, .c = mask, .span = try self.span(e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .bytes_from_text) {
                    const source = try self.expr(m.args[0]);
                    const dst = try self.temp(.bytes);
                    try self.emit(.{ .op = .bytes_from_text, .a = dst, .b = source });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .time_sleep) {
                    const limit = try self.expr(m.args[0]);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .retry_sleep, .a = limit, .span = try self.span(e.span) });
                    try self.emit(.{ .op = .result_ok, .a = dst, .b = ir.none });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .time_now) {
                    const dst = try self.temp(.int);
                    try self.emit(.{ .op = .time_now, .a = dst });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .time_millis) {
                    const millis = try self.expr(if (m.args.len != 0) m.args[0] else m.named[0].value);
                    const dst = try self.temp(.duration);
                    try self.emit(.{ .op = .time_millis, .a = dst, .b = millis });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .module_call or self.facts.generic_module_calls.contains(e.id)) return self.callFunc(e, m.args, m.named);
                if (self.facts.builtins[e.id] == .construct) return self.construct(e, m.args, m.named);
                if (self.facts.builtins[e.id] == .sqlite_open or self.facts.builtins[e.id] == .sqlite_memory) {
                    const args = try self.arguments(m.args, m.named, self.facts.call_plans.get(e.id).?);
                    const dst = try self.temp(self.typeOf(e));
                    const open = self.facts.builtins[e.id] == .sqlite_open;
                    try self.emit(.{ .op = .sqlite_open, .a = dst, .b = if (open) args[0] else ir.none, .c = if (open) args[1] else ir.none, .d = args[args.len - 1], .span = try self.span(e.span) });
                    return dst;
                }
                const record_get = self.facts.record_gets.get(e.id);
                const guarded_receiver = self.facts.guarded_method_receivers.get(e.id);
                const checked_receiver = if (guarded_receiver) |value| value else if (record_get) |get| get.optional_receiver orelse m.receiver else m.receiver;
                const existing_slots = self.slots.items.len;
                const raw_receiver = try self.preserveRead(try self.expr(checked_receiver), existing_slots, !argumentsAssignmentFree(m.args, m.named));
                const descriptor = self.facts.table.desc(self.slots.items[raw_receiver]);
                const receiver = if (descriptor == .result and (self.facts.builtins[e.id] == .path_normalize or self.facts.builtins[e.id] == .regex_matches))
                    try self.propagateResult(raw_receiver, descriptor.result, try self.spanPair(m.receiver.span, e.span), e.span)
                else
                    raw_receiver;
                if (self.facts.builtins[e.id] == .any_require) {
                    return self.requireSchema(receiver, self.typeOf(e), ir.SchemaCheck.fromPolicy(ast.SchemaPolicy.fromMethod(m.name).?), e.span, e.span, true);
                }
                const erased_proc = self.facts.builtins[e.id] == .proc_call;
                if (self.facts.builtins[e.id] == .pure_call or erased_proc) {
                    const operands = try self.arena.alloc(u32, m.args.len + 1);
                    operands[0] = try self.temp(if (erased_proc) .proc_handle else .pure_handle);
                    try self.copyInto(operands[0], receiver);
                    for (m.args, operands[1..]) |argument, *slot| {
                        const value = try self.expr(argument);
                        slot.* = try self.temp(self.typeOf(argument));
                        try self.copyInto(slot.*, value);
                    }
                    const result = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = if (erased_proc) .proc_call else .pure_call, .a = result, .b = try self.list(operands), .span = try self.span(e.span) });
                    return result;
                }
                if (record_get) |get| {
                    const guard = if (get.optional_receiver != null)
                        try self.beginGuardedSelection(receiver, self.typeOf(e), checked_receiver.span)
                    else
                        null;
                    const source = if (guard) |selection| selection.present else receiver;
                    const ty = if (guard != null) self.facts.table.view().present(self.typeOf(e)) else self.typeOf(e);
                    const dst = try self.temp(ty);
                    switch (get.access) {
                        .field => |field| try self.emit(.{ .op = .field_get_result, .a = dst, .b = source, .c = field }),
                        .key => |key| {
                            const saved = try self.temp(self.slots.items[source]);
                            try self.copyInto(saved, source);
                            const word = try self.expr(key);
                            try self.emit(.{ .op = .record_get, .a = dst, .b = saved, .c = word });
                        },
                    }
                    return if (guard) |selection| self.finishGuardedSelection(selection, dst) else dst;
                }
                const lookup_builtin = self.facts.inferred_methods.get(e.id) orelse self.facts.builtins[e.id];
                if (lookup_builtin == .map_set or lookup_builtin == .map_remove or lookup_builtin == .map_push) {
                    if (self.rebinding) |rebinding| if (rebinding.done) for (rebinding.rest) |made| if (made == e) return receiver;
                    const ty = self.typeOf(e);
                    const target = if (lookup_builtin == .map_remove) null else self.rebound(e, checked_receiver, receiver, existing_slots);
                    const in_place = target != null or (lookup_builtin != .map_remove and self.updatesChain(checked_receiver, receiver, existing_slots, ty));
                    const original = if (in_place) receiver else try self.temp(ty);
                    if (!in_place) try self.copyInto(original, receiver);
                    const map = self.facts.table.desc(ty).map;
                    const key = try self.mapSetKey(m.args[0], map.key);
                    const updated = if (in_place) receiver else try self.temp(ty);
                    if (lookup_builtin == .map_remove) {
                        try self.emit(.{ .op = .map_remove, .a = updated, .b = try self.list(&.{ original, key }) });
                    } else {
                        const push = lookup_builtin == .map_push;
                        const input = try self.lowerGivenArgument(m.args[1], .snapshot);
                        const expected = if (push) self.facts.table.item(map.value) else map.value;
                        const value = try self.guardUint(input, self.facts.table.view().present(expected), m.args[1].span);
                        var args: std.ArrayList(u32) = .empty;
                        try args.appendSlice(self.arena, &.{ original, key, value });
                        if (target != null) for (self.rebinding.?.rest) |link| for (link.kind.method.args) |argument| {
                            try args.append(self.arena, try self.lowerGivenArgument(argument, .snapshot));
                        };
                        const update: ir.Inst = .{ .op = if (push) .map_push else .map_set, .a = updated, .b = try self.list(args.items), .span = try self.span(e.span) };
                        if (target) |ref| return self.emitRebound(ref, receiver, update);
                        try self.emit(update);
                    }
                    return updated;
                }
                if (lookup_builtin == .map_get and self.facts.table.desc(self.slots.items[receiver]) != .list) {
                    if (guarded_receiver != null) {
                        const guard = try self.beginGuardedSelection(receiver, self.typeOf(e), checked_receiver.span);
                        const selected = try self.mapLookup(.map_get, guard.present, m.args[0], self.facts.table.view().present(self.typeOf(e)), try self.spanPair(e.span, e.span));
                        return self.finishGuardedSelection(guard, selected);
                    }
                    return self.mapLookup(.map_get, receiver, m.args[0], self.typeOf(e), try self.spanPair(e.span, e.span));
                }
                if (lookup_builtin == .list_get or lookup_builtin == .map_get) {
                    const snapshot = if (argumentsAssignmentFree(m.args, m.named)) receiver else try self.temp(self.slots.items[receiver]);
                    if (snapshot != receiver) try self.copyInto(snapshot, receiver);
                    const index = try self.expr(if (m.args.len != 0) m.args[0] else m.named[0].value);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .list_get_result, .a = dst, .b = try self.listMethodReceiver(snapshot, e.span), .c = index, .span = try self.spanPair(e.span, e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .list_join) {
                    const guard = if (guarded_receiver != null) try self.beginGuardedSelection(receiver, self.typeOf(e), checked_receiver.span) else null;
                    const source = if (guard) |selection| selection.present else receiver;
                    const snapshot = try self.temp(self.slots.items[source]);
                    try self.copyInto(snapshot, source);
                    const separator = if (m.args.len != 0) try self.expr(m.args[0]) else if (m.named.len != 0) try self.expr(m.named[0].value) else try self.constStr("");
                    const dst = try self.temp(.str);
                    try self.emit(.{ .op = .list_join, .a = dst, .b = try self.listMethodReceiver(snapshot, e.span), .c = separator });
                    return if (guard) |selection| self.finishGuardedSelection(selection, dst) else dst;
                }
                if (self.facts.builtins[e.id] == .str_replace) {
                    const guard = if (guarded_receiver != null) try self.beginGuardedSelection(receiver, self.typeOf(e), checked_receiver.span) else null;
                    const present = if (guard) |selection| selection.present else receiver;
                    var from: ?*const ast.Expr = if (m.args.len == 1) m.args[0] else null;
                    var with: ?*const ast.Expr = null;
                    for (m.named) |arg| {
                        if (std.mem.eql(u8, arg.name, "from")) from = arg.value else if (std.mem.eql(u8, arg.name, "with")) with = arg.value;
                    }
                    const first = if (from.?.span.start < with.?.span.start) from.? else with.?;
                    const second = if (first == from.?) with.? else from.?;
                    const first_slot = try self.expr(first);
                    const second_slot = try self.expr(second);
                    const dst = try self.temp(.str);
                    const args = if (first == from.?) [2]u32{ first_slot, second_slot } else [2]u32{ second_slot, first_slot };
                    try self.emit(.{ .op = .str_replace, .a = dst, .b = present, .c = try self.list(&args) });
                    return if (guard) |selection| self.finishGuardedSelection(selection, dst) else dst;
                }
                if (self.facts.builtins[e.id] == .float_format_number) return self.formatNumberCall(e, m, receiver, e.span);
                if (self.facts.builtins[e.id] == .float_atan2 or self.facts.builtins[e.id] == .float_pow or self.facts.builtins[e.id] == .int_bitset) {
                    const bitset = self.facts.builtins[e.id] == .int_bitset;
                    const input = try self.temp(if (bitset) .int else .float);
                    try self.copyInto(input, receiver);
                    const args = try self.argumentsWithMode(m.args, m.named, self.facts.call_plans.get(e.id).?, .snapshot);
                    const dst = try self.temp(self.typeOf(e));
                    if (bitset) {
                        const operation = std.meta.stringToEnum(ir.IntBitset, m.name).?;
                        const mask = if (self.slots.items[args[0]] == .uint) blk: {
                            const widened = try self.temp(.int);
                            try self.copyInto(widened, args[0]);
                            break :blk widened;
                        } else args[0];
                        try self.emit(.{ .op = .int_bitset, .a = dst, .b = input, .c = mask, .d = @intFromEnum(operation), .span = try self.spanPair(e.span, e.span) });
                    } else try self.emit(.{ .op = if (self.facts.builtins[e.id] == .float_pow) .float_pow else .float_atan2, .a = dst, .b = input, .c = args[0] });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .str_reverse or self.facts.builtins[e.id] == .str_count_words or self.facts.builtins[e.id] == .str_translate or self.facts.builtins[e.id] == .str_delete or self.facts.builtins[e.id] == .str_squeeze) {
                    const input = try self.temp(.str);
                    try self.copyInto(input, receiver);
                    const args = try self.argumentsWithMode(m.args, m.named, self.facts.call_plans.get(e.id).?, .snapshot);
                    const operation: ir.TextTransform = switch (self.facts.builtins[e.id]) { .str_reverse => .reverse, .str_count_words => .count_words, .str_translate => .translate, .str_delete => .delete, .str_squeeze => .squeeze, else => unreachable };
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .str_transform, .a = dst, .b = input, .c = try self.list(args), .d = @intFromEnum(operation) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .str_fields or self.facts.builtins[e.id] == .str_wrap) {
                    const input = try self.temp(.str);
                    try self.copyInto(input, receiver);
                    const args = try self.arguments(m.args, m.named, self.facts.call_plans.get(e.id).?);
                    const dst = try self.temp(self.typeOf(e));
                    const op: ir.Op = if (self.facts.builtins[e.id] == .str_fields) .str_fields else .str_wrap;
                    try self.emit(.{ .op = op, .a = dst, .b = input, .c = args[0], .span = try self.span(e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .str_split) {
                    const input = try self.temp(.str);
                    try self.copyInto(input, receiver);
                    const args = try self.argumentsWithMode(m.args, m.named, self.facts.call_plans.get(e.id).?, .snapshot);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .str_split, .a = dst, .b = input, .c = try self.list(args) });
                    return dst;
                }
                const method_builtin = self.facts.inferred_methods.get(e.id) orelse self.facts.builtins[e.id];
                if (method_builtin == .list_to_queue) {
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .list_to_queue, .a = dst, .b = receiver, .span = try self.span(e.span) });
                    return dst;
                }
                if (method_builtin == .stream_push) {
                    const item = try self.pushedItem(m.args[0], self.facts.table.desc(self.slots.items[receiver]).stream);
                    try self.emit(.{ .op = .stream_push, .a = receiver, .b = item, .span = try self.span(e.span) });
                    return ir.none;
                }
                if (pathQueryOp(method_builtin)) |op| {
                    const guard = if (guarded_receiver != null) try self.beginGuardedSelection(receiver, self.typeOf(e), checked_receiver.span) else null;
                    const dst = try self.temp(if (guard != null) self.facts.table.view().present(self.typeOf(e)) else self.typeOf(e));
                    const follow = if (op == .path_exists and m.named.len == 1) try self.expr(m.named[0].value) else ir.none;
                    try self.emit(.{ .op = op, .a = dst, .b = if (guard) |selection| selection.present else receiver, .c = follow, .span = try self.spanPair(e.span, e.span) });
                    return if (guard) |selection| self.finishGuardedSelection(selection, dst) else dst;
                }
                if (method_builtin == .str_byte_slice or method_builtin == .bytes_slice) {
                    const args = try self.arguments(m.args, m.named, self.facts.call_plans.get(e.id).?);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = if (method_builtin == .str_byte_slice) .str_byte_slice else .bytes_slice, .a = dst, .b = receiver, .c = args[0], .d = args[1], .span = try self.span(e.span) });
                    return dst;
                }
                if (method_builtin == .list_extend) {
                    const other = try self.expr(if (m.args.len == 1) m.args[0] else m.named[0].value);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .list_concat, .a = dst, .b = try self.listMethodReceiver(receiver, e.span), .c = other });
                    return dst;
                }
                if (method_builtin == .set_add or method_builtin == .set_remove) {
                    const argument = if (m.args.len == 1) m.args[0] else m.named[0].value;
                    var item = try self.expr(argument);
                    const item_type = self.facts.table.desc(self.typeOf(m.receiver)).set;
                    if (item_type == .uint and self.slots.items[item] == .int) {
                        const converted = try self.temp(.uint);
                        const message = try self.string("value violates UInt constraint in UInt");
                        try self.emit(.{ .op = .require_uint, .a = converted, .b = item, .c = message + 2, .span = try self.span(argument.span) });
                        item = converted;
                    }
                    if (method_builtin == .set_add) if (self.rebound(e, checked_receiver, receiver, existing_slots)) |ref|
                        return self.emitRebound(ref, receiver, .{ .op = .set_add, .b = receiver, .c = item });
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = if (method_builtin == .set_add) .set_add else .set_remove, .a = dst, .b = receiver, .c = item });
                    return dst;
                }
                if (method_builtin == .set_to_list) {
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .set_to_list, .a = dst, .b = receiver });
                    return dst;
                }
                if (method_builtin == .list_push) {
                    const ty = self.typeOf(e);
                    const argument = if (m.args.len == 1) m.args[0] else m.named[0].value;
                    const item = try self.pushedItem(argument, self.facts.table.view().item(ty));
                    const appended = try self.temp(ty);
                    try self.emit(.{ .op = .list_new, .a = appended, .b = try self.list(&.{item}) });
                    if (self.rebound(e, checked_receiver, receiver, existing_slots)) |ref|
                        return self.emitRebound(ref, receiver, .{ .op = .list_concat, .b = receiver, .c = appended });
                    const dst = try self.temp(ty);
                    try self.emit(.{ .op = .list_concat, .a = dst, .b = try self.listMethodReceiver(receiver, e.span), .c = appended });
                    return dst;
                }
                if (method_builtin == .map_keys) {
                    const guard = if (guarded_receiver != null) try self.beginGuardedSelection(receiver, self.typeOf(e), checked_receiver.span) else null;
                    const source = if (guard) |selection| selection.present else receiver;
                    const dst = try self.temp(self.facts.table.view().present(self.typeOf(e)));
                    const op: ir.Op = if (self.facts.table.desc(self.slots.items[source]) == .map) .map_keys else .record_keys;
                    try self.emit(.{ .op = op, .a = dst, .b = source });
                    if (guard) |selection| return self.finishGuardedSelection(selection, dst);
                    return dst;
                }
                if (method_builtin == .map_values) {
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .map_values, .a = dst, .b = receiver });
                    return dst;
                }
                if (method_builtin == .nonempty_first or method_builtin == .nonempty_last) {
                    const dst = try self.temp(self.typeOf(e));
                    const from_end = method_builtin == .nonempty_last;
                    const index = try self.constInt(if (from_end) -1 else 0);
                    try self.emit(.{ .op = .list_index, .a = dst, .b = receiver, .c = index, .d = if (from_end) ir.list_index_from_end else ir.none, .span = try self.span(e.span) });
                    return dst;
                }
                if (method_builtin == .str_find) {
                    const plan = self.facts.call_plans.get(e.id).?;
                    const spread = for (plan) |source| {
                        if (source == .spread_field) break true;
                    } else false;
                    const input = if (spread) blk: {
                        const snapshot = try self.temp(self.slots.items[receiver]);
                        try self.copyInto(snapshot, receiver);
                        break :blk snapshot;
                    } else receiver;
                    const args = try self.argumentsWithMode(m.args, m.named, plan, if (spread) .snapshot else .normal);
                    const operands = if (spread and args[1] != ir.none and self.slots.items[args[1]] != .int) blk: {
                        const actual = self.slots.items[args[1]];
                        if (!self.facts.table.view().assignable(actual, .int)) {
                            try self.diags.add(.{ .code = "zxsh.unsupported", .message = "a closed find spread start cannot establish Int", .span = e.span, .label = "unsupported" });
                            return error.Reported;
                        }
                        // The native find opcode expects a concrete Int slot.
                        // Preserve the checked value by the verified copy, not
                        // by relabeling its original UInt or bounded slot.
                        const start = try self.temp(.int);
                        try self.copyInto(start, args[1]);
                        break :blk try self.list(&.{ args[0], start });
                    } else try self.list(args);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .str_find, .a = dst, .b = input, .c = operands });
                    return dst;
                }
                const string_op: ?ir.Op = switch (method_builtin) {
                    .str_byte_len => .str_byte_len,
                    .str_count_chars => .str_count_chars,
                    .str_count_lines => .str_count_lines,
                    .str_lines => .str_lines,
                    .str_byte_at => .str_byte_at,
                    .str_starts_with => .str_starts_with,
                    .str_ends_with => .str_ends_with,
                    .bytes_base64 => .bytes_base64,
                    .str_trim => .str_trim,
                    .str_upper => .str_upper,
                    .str_lower => .str_lower,
                    else => null,
                };
                if (string_op) |op| {
                    const guard = if (guarded_receiver != null) try self.beginGuardedSelection(receiver, self.typeOf(e), checked_receiver.span) else null;
                    const source = if (guard) |selection| selection.present else receiver;
                    const returned = self.typeOf(e);
                    const dst = try self.temp(if (guard != null) self.facts.table.view().present(returned) else returned);
                    const receiver_ty = self.slots.items[source];
                    const present = if (self.facts.guarded_inferred_methods.contains(e.id)) self.facts.table.view().present(receiver_ty) else receiver_ty;
                    const snapshot = try self.temp(present);
                    if (present != receiver_ty) {
                        try self.emit(.{ .op = .unwrap, .a = snapshot, .b = source, .span = try self.span(m.receiver.span) });
                    } else try self.copyInto(snapshot, source);
                    const arg = if ((op == .str_starts_with or op == .str_ends_with) and self.facts.call_plans.contains(e.id))
                        (try self.arguments(m.args, m.named, self.facts.call_plans.get(e.id).?))[0]
                    else if (m.args.len != 0)
                        try self.expr(m.args[0])
                    else if (m.named.len != 0)
                        try self.expr(m.named[0].value)
                    else
                        ir.none;
                    try self.emit(.{ .op = op, .a = dst, .b = snapshot, .c = arg });
                    return if (guard) |selection| self.finishGuardedSelection(selection, dst) else dst;
                }
                if (self.facts.builtins[e.id] == .regex_matches or self.facts.builtins[e.id] == .regex_captures) {
                    const snapshot = try self.temp(.regex);
                    try self.copyInto(snapshot, receiver);
                    const argument = try self.expr(m.args[0]);
                    const dst = try self.temp(self.typeOf(e));
                    const op: ir.Op = if (self.facts.builtins[e.id] == .regex_captures) .regex_captures else .regex_matches;
                    try self.emit(.{ .op = op, .a = dst, .b = snapshot, .c = argument, .span = try self.span(e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .sqlite_close) {
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .sqlite_close, .a = dst, .b = receiver, .span = try self.span(e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .sqlite_execute or self.facts.builtins[e.id] == .sqlite_query) {
                    const sql = try self.expr(m.args[0]);
                    const params = if (m.args.len == 2) try self.expr(m.args[1]) else ir.none;
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = if (self.facts.builtins[e.id] == .sqlite_query) .sqlite_query else .sqlite_execute, .a = dst, .b = receiver, .c = try self.list(&.{ sql, params }), .span = try self.span(e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .sqlite_begin or self.facts.builtins[e.id] == .sqlite_commit or self.facts.builtins[e.id] == .sqlite_rollback or self.facts.builtins[e.id] == .sqlite_in_transaction) {
                    const mode = if (m.named.len == 0) ir.none else try self.expr(m.named[0].value);
                    const dst = try self.temp(self.typeOf(e));
                    const op: ir.Op = switch (self.facts.builtins[e.id]) { .sqlite_begin => .sqlite_begin, .sqlite_commit => .sqlite_commit, .sqlite_rollback => .sqlite_rollback, .sqlite_in_transaction => .sqlite_in_transaction, else => unreachable };
                    try self.emit(.{ .op = op, .a = dst, .b = receiver, .c = mode, .span = try self.span(e.span) });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .path_mkdir) {
                    const parents = try self.mkdirParents(m);
                    const failable = try self.temp(self.facts.fs_results.get(e.id).?);
                    const spans = try self.spanPair(e.span, e.span);
                    try self.emit(.{ .op = .path_mkdir, .a = failable, .b = receiver, .c = parents, .span = spans });
                    if (self.facts.fs_result_subjects.contains(e.id)) return failable;
                    return self.propagateResult(failable, .unit, spans, e.span);
                }
                if (self.facts.builtins[e.id] == .path_write or self.facts.builtins[e.id] == .path_write_atomic) {
                    const data_expr = if (m.args.len != 0) m.args[0] else if (std.mem.eql(u8, m.named[0].name, "data")) m.named[0].value else m.named[1].value;
                    const has_mode = self.facts.builtins[e.id] == .path_write and (m.args.len == 2 or (m.named.len != 0 and (m.args.len != 0 or m.named.len == 2)));
                    const mode_expr = if (!has_mode) null else if (m.args.len == 2) m.args[1] else if (m.args.len != 0) m.named[0].value else if (std.mem.eql(u8, m.named[0].name, "mode")) m.named[0].value else m.named[1].value;
                    var data: u32 = undefined;
                    var mode: u32 = ir.none;
                    if (mode_expr) |mode_arg| {
                        if (mode_arg.span.start < data_expr.span.start) {
                            mode = try self.expr(mode_arg);
                            data = try self.expr(data_expr);
                        } else {
                            data = try self.expr(data_expr);
                            mode = try self.expr(mode_arg);
                        }
                    } else data = try self.expr(data_expr);
                    const failable = try self.temp(self.facts.fs_results.get(e.id).?);
                    const spans = try self.spanThroughLinePair(e.span, e.span);
                    try self.emit(.{ .op = if (self.facts.builtins[e.id] == .path_write_atomic) .path_write_atomic else .path_write, .a = failable, .b = receiver, .c = data, .d = mode, .span = spans });
                    if (self.facts.fs_result_subjects.contains(e.id)) return failable;
                    return self.propagateResult(failable, .unit, spans, e.span);
                }
                if (method_builtin == .path_bytes) {
                    const dst = try self.temp(.bytes);
                    try self.emit(.{ .op = .path_bytes, .a = dst, .b = receiver });
                    return dst;
                }
                if (method_builtin == .path_strip_prefix) {
                    const prefix = try self.expr(m.args[0]);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .path_strip_prefix, .a = dst, .b = receiver, .c = prefix, .span = try self.spanPair(e.span, e.span) });
                    return dst;
                }
                if (method_builtin == .path_starts_with) {
                    const prefix = try self.expr(m.args[0]);
                    const dst = try self.temp(.bool);
                    try self.emit(.{ .op = .path_starts_with, .a = dst, .b = receiver, .c = prefix });
                    return dst;
                }
                if (method_builtin == .path_ends_with) {
                    const suffix = try self.expr(m.args[0]);
                    const dst = try self.temp(.bool);
                    try self.emit(.{ .op = .path_ends_with, .a = dst, .b = receiver, .c = suffix });
                    return dst;
                }
                if (self.facts.builtins[e.id] == .path_display) {
                    const guard = if (guarded_receiver != null) try self.beginGuardedSelection(receiver, self.typeOf(e), checked_receiver.span) else null;
                    const dst = try self.temp(.str);
                    try self.emit(.{ .op = .display, .a = dst, .b = if (guard) |selection| selection.present else receiver, .span = try self.span(e.span) });
                    return if (guard) |selection| self.finishGuardedSelection(selection, dst) else dst;
                }
                if (statusTest(method_builtin)) |query| {
                    const dst = try self.temp(.bool);
                    const code = if (query == .exited_with) try self.expr(m.args[0]) else ir.none;
                    try self.emit(.{ .op = .status_test, .a = dst, .b = receiver, .c = @intFromEnum(query), .d = code, .span = try self.span(e.span) });
                    return dst;
                }
                if (method_builtin == .int_float or method_builtin == .float_ceil or method_builtin == .str_parse_float) {
                    const dst = try self.temp(self.typeOf(e));
                    const op: ir.Op = switch (method_builtin) { .int_float => .int_float, .float_ceil => .float_ceil, .str_parse_float => .str_parse_float, else => unreachable };
                    try self.emit(.{ .op = op, .a = dst, .b = receiver, .span = try self.span(e.span) });
                    return dst;
                }
                if (method_builtin == .process_exit_code or method_builtin == .process_shell_code) {
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .process_exit_code, .a = dst, .b = receiver, .c = @intFromBool(method_builtin == .process_shell_code), .span = try self.span(e.span) });
                    return dst;
                }
                if (method_builtin == .bytes_utf8) {
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = .bytes_utf8, .a = dst, .b = receiver, .span = try self.span(e.span) });
                    return dst;
                }
                if (method_builtin == .str_parse_int or method_builtin == .str_parse_uint) {
                    const guard = if (guarded_receiver != null) try self.beginGuardedSelection(receiver, self.typeOf(e), checked_receiver.span) else null;
                    const dst = try self.temp(if (guard != null) self.facts.table.view().present(self.typeOf(e)) else self.typeOf(e));
                    try self.emit(.{ .op = if (method_builtin == .str_parse_int) .str_parse_int else .str_parse_uint, .a = dst, .b = if (guard) |selection| selection.present else receiver, .c = self.integerParseMode(e), .d = try self.span(e.span) });
                    return if (guard) |selection| self.finishGuardedSelection(selection, dst) else dst;
                }
                if (method_builtin == .path_parent or method_builtin == .path_normalize) {
                    const guarded = self.facts.guarded_inferred_methods.contains(e.id);
                    const view = self.facts.table.view();
                    const present = if (guarded) view.present(self.slots.items[receiver]) else self.slots.items[receiver];
                    const input = if (present != self.slots.items[receiver]) blk: {
                        const slot = try self.temp(present);
                        try self.emit(.{ .op = .unwrap, .a = slot, .b = receiver, .span = try self.span(m.receiver.span) });
                        break :blk slot;
                    } else receiver;
                    const dst = try self.temp(if (guarded) present else self.typeOf(e));
                    try self.emit(.{ .op = if (method_builtin == .path_parent) .path_parent else .path_normalize, .a = dst, .b = input });
                    return dst;
                }
                if (method_builtin == .path_name or method_builtin == .path_basename or method_builtin == .path_dirname) {
                    const guard = if (guarded_receiver != null) try self.beginGuardedSelection(receiver, self.typeOf(e), checked_receiver.span) else null;
                    const dst = try self.temp(if (method_builtin == .path_dirname) .path else .str);
                    const op: ir.Op = switch (method_builtin) {
                        .path_name => .path_name,
                        .path_basename => .path_basename,
                        .path_dirname => .path_dirname,
                        else => unreachable,
                    };
                    try self.emit(.{ .op = op, .a = dst, .b = if (guard) |selection| selection.present else receiver });
                    return if (guard) |selection| self.finishGuardedSelection(selection, dst) else dst;
                }
                const dst = try self.temp(.int);
                const receiver_type = self.typeOf(m.receiver);
                const map_length = method_builtin == .map_len or
                    ((method_builtin == .list_len or method_builtin == .list_is_empty) and self.facts.table.desc(receiver_type) == .map);
                const length: ir.Op = if (map_length)
                    .map_len
                else if (method_builtin == .str_is_empty or ((method_builtin == .list_len or method_builtin == .list_is_empty) and (receiver_type == .str or receiver_type == .bytes)))
                    .str_byte_len
                else
                    .list_len;
                const guard = if (guarded_receiver != null) try self.beginGuardedSelection(receiver, self.typeOf(e), checked_receiver.span) else null;
                const counted = if (guard) |selection| selection.present else try self.listMethodReceiver(receiver, e.span);
                const stage = if (m.pipeline_count) try self.beginCount(m.receiver, e.span) else null;
                try self.emit(.{ .op = length, .a = dst, .b = counted });
                self.endStage(stage);
                const result = if (method_builtin == .list_is_empty or method_builtin == .str_is_empty) blk: {
                    const bool_slot = try self.temp(.bool);
                    const zero = try self.constInt(0);
                    try self.emit(.{ .op = .eq, .a = bool_slot, .b = dst, .c = zero });
                    break :blk bool_slot;
                } else dst;
                if (guard) |selection| return self.finishGuardedSelection(selection, result);
                return result;
            },
            .run_capture => |capture| return self.runCapture(e, capture, false),
            .run_stream => {
                const dst = try self.temp(self.typeOf(e));
                try self.emitRunStream(e, dst);
                return dst;
            },
            .spawn => |spawned| {
                const dst = try self.temp(self.typeOf(e));
                const at = try self.span(e.span);
                switch (spawned) {
                    .run => |segments| {
                        const cmd = segments[0].command;
                        const flags = self.spawnRunFlags(cmd);
                        try self.emit(.{ .op = .spawn, .a = dst, .b = try self.runOperands(cmd, flags, at, true), .c = @bitCast(flags), .span = at });
                    },
                    .plan => |plan| try self.emit(.{ .op = .spawn, .a = dst, .b = try self.list(&.{try self.expr(plan)}), .c = ir.none, .span = at }),
                }
                return dst;
            },
            .wait => |target| {
                const operand = try self.expr(target);
                const dst = try self.temp(self.typeOf(e));
                try self.emit(.{ .op = .process_call, .a = dst, .b = try self.list(&.{operand}), .c = @intFromEnum(ir.ProcessCall.wait), .span = try self.span(e.span) });
                return dst;
            },
            .@"try" => |inner| {
                self.written_try = inner.id;
                const propagation_span = e.propagation_span orelse e.span;
                if (self.facts.plain_propagations.contains(e.id)) return self.expr(inner);
                if (inner.kind == .scope and check.withExpressionDiverges(inner)) return self.expr(inner);
                if (self.facts.dynamic_projections.contains(inner.id)) return self.expr(inner);
                if (inner.kind == .run_capture) return self.runCapture(inner, inner.kind.run_capture, self.statement_run == e.id);
                if (runCaptureOperand(inner)) return self.expr(inner);
                if (self.typeOf(inner) == .unit and self.facts.main_spreads.contains(inner.id)) return self.expr(inner);
                if (self.facts.cli_calls.contains(inner.id) or self.facts.dynamic_calls.contains(inner.id)) {
                    const value = try self.expr(inner);
                    return self.propagateResult(value, self.typeOf(e), try self.spanPair(inner.span, propagation_span), propagation_span);
                }
                if (inner.kind == .method and self.facts.builtins[inner.id] == .map_get) {
                    const receiver = try self.expr(inner.kind.method.receiver);
                    const lookup_span = try self.spanPair(inner.span, propagation_span);
                    const result = try self.mapLookup(.map_get, receiver, inner.kind.method.args[0], self.typeOf(inner), lookup_span);
                    const item = self.typeOf(e);
                    const boundary: u32 = if (self.recovery != null) 1 else ir.none;
                    if (item == .unit) {
                        try self.emit(.{ .op = .result_propagate, .a = result, .d = boundary, .span = lookup_span });
                        return ir.none;
                    }
                    const dst = try self.temp(item);
                    try self.emit(.{ .op = .result_unwrap, .a = dst, .b = result, .d = boundary, .span = lookup_span });
                    return dst;
                }
                if (self.facts.builtins[inner.id] == .proc_call) {
                    const value = try self.expr(inner);
                    return self.propagateResult(value, self.typeOf(e), try self.spanPair(inner.span, propagation_span), propagation_span);
                }
                if (self.facts.builtins[inner.id] == .process_run or self.facts.builtins[inner.id] == .result_context or self.facts.closed_calls.contains(inner.id)) {
                    const value = try self.expr(inner);
                    return self.propagateResult(value, self.typeOf(e), try self.spanPair(inner.span, propagation_span), propagation_span);
                }
                if (inner.kind == .method and (self.facts.dynamic_value_reads.contains(inner.id) or switch (self.facts.builtins[inner.id]) { .float_format_number, .bytes_from_ints, .bytes_unpack_be, .indexed_closed_call, .field_closed_call, .module_load, .module_check, .fs_cwd, .process_script_path, .env_path_prepend, .env_path_append, .env_path_pop, .env_get, .env_get_or, .error_fail, .test_skip_result, .test_error_kind, .test_eq, .test_ne, .test_ok, .test_fail, .record_get, .path_strip_prefix, .path_touch_from, .path_stream_lines, .path_stream_bytes, .io_stdin_bytes, .random_bytes, .io_write_stdout, .io_write_stdout_bytes, .io_flush_stdout, .io_write_stderr, .process_run, .process_exit_code, .process_shell_code, .float_ceil, .str_parse_float, .process_handle_cancel, .process_kill, .process_kill_group, .process_current_pid, .process_signal, .process_wait_timeout, .process_wait_any, .process_wait_ready, .host_call, .time_sleep, .sqlite_open, .sqlite_memory, .sqlite_close, .sqlite_execute, .sqlite_query, .sqlite_begin, .sqlite_commit, .sqlite_rollback, .sqlite_in_transaction => true, else => false })) {
                    const value = try self.expr(inner);
                    const origin = try self.spanPair(inner.span, propagation_span);
                    return self.propagateResult(value, self.typeOf(e), origin, propagation_span);
                }
                if (inner.kind == .method and self.facts.builtins[inner.id] == .any_require) {
                    const source = try self.expr(inner.kind.method.receiver);
                    const mode = if (inner.kind.method.conversion) .require else ir.SchemaCheck.fromPolicy(ast.SchemaPolicy.fromMethod(inner.kind.method.name).?);
                    return self.requireSchema(source, self.typeOf(e), mode, inner.span, propagation_span, false);
                }
                if (inner.kind == .method and self.facts.builtins[inner.id] == .bytes_utf8) {
                    const source = try self.expr(inner.kind.method.receiver);
                    const dst = try self.temp(.str);
                    try self.emit(.{ .op = .bytes_utf8, .a = dst, .b = source, .d = if (self.recovery != null) 1 else 2, .span = try self.spanPair(inner.span, propagation_span) });
                    return dst;
                }
                if (inner.kind == .method and (self.facts.builtins[inner.id] == .str_parse_int or self.facts.builtins[inner.id] == .str_parse_uint)) {
                    const source = try self.expr(inner.kind.method.receiver);
                    const dst = try self.temp(self.typeOf(e));
                    try self.emit(.{ .op = if (self.facts.builtins[inner.id] == .str_parse_int) .str_parse_int else .str_parse_uint, .a = dst, .b = source, .c = self.integerParseMode(inner), .span = try self.spanPair(inner.span, propagation_span) });
                    return dst;
                }
                if (inner.kind == .env_string or inner.kind == .paren or inner.kind == .recovery or inner.kind == .call or inner.kind == .name or inner.kind == .index or inner.kind == .field or inner.kind == .aggregate_pipeline or inner.kind == .retry_delays or inner.kind == .retry_backoff or inner.kind == .within_scope or inner.kind == .spawn or inner.kind == .wait or inner.kind == .scope or (self.facts.builtins[inner.id] == .env_typed_read or self.facts.builtins[inner.id] == .json_get or self.facts.builtins[inner.id] == .json_decode or self.facts.builtins[inner.id] == .json_edit or self.facts.builtins[inner.id] == .fs_open_root or self.facts.builtins[inner.id] == .fs_root_read or self.facts.builtins[inner.id] == .fs_root_metadata or self.facts.builtins[inner.id] == .fs_root_readlink or self.facts.builtins[inner.id] == .fs_root_command) or
                    self.facts.builtins[inner.id] == .module_call or self.facts.generic_module_calls.contains(inner.id))
                {
                    const saved_retry = self.immediate_retry;
                    const saved_completion = self.result_completion;
                    defer self.result_completion = saved_completion;
                    if (saved_retry != null and inner.kind == .call and self.facts.table.desc(self.typeOf(inner)) == .result) {
                        if (self.recovery) |recovery| {
                            if (recovery.retry and self.facts.table.desc(self.slots.items[recovery.result]) == .result) self.result_completion = inner.id;
                        }
                    }
                    self.immediate_retry = if (inner.kind == .retry_delays or inner.kind == .retry_backoff) inner.id else null;
                    defer self.immediate_retry = saved_retry;
                    const value = try self.expr(inner);
                    const at = if (self.deferred_try == e.id) inner.span else propagation_span;
                    const origin = try self.spanPair(if (inner.kind == .name or inner.kind == .spawn) at else inner.span, at);
                    return self.propagateResult(value, self.typeOf(e), origin, at);
                }
                const m = inner.kind.method;
                const spans = try self.spanPair(inner.span, propagation_span);
                if (self.facts.builtins[inner.id] == .fs_symlink) {
                    const call = @import("host.zig").Call.path_symlink;
                    var operands = [_]u32{ try self.expr(m.args[1]), try self.expr(m.args[0]) };
                    for (&operands, 0..) |*operand, index| {
                        if (operand.* == ir.none) continue;
                        const arg = @import("host.zig").operandArg(call, index);
                        const widen: ?ir.Type = if (self.slots.items[operand.*] == .uint and arg == .int) .int else if (self.slots.items[operand.*] == .rel_path and arg == .path) .path else null;
                        const widened = try self.temp(widen orelse continue);
                        try self.copyInto(widened, operand.*);
                        operand.* = widened;
                    }
                    const failable = try self.temp(self.facts.fs_results.get(inner.id).?);
                    try self.emit(.{ .op = .host_call, .a = failable, .b = try self.list(&operands), .c = @intFromEnum(call), .d = ir.none, .span = spans });
                    return self.propagateResult(failable, .unit, spans, propagation_span);
                }
                if (self.facts.builtins[inner.id] == .path_mkdir) {
                    const receiver = try self.expr(m.receiver);
                    const parents = try self.mkdirParents(m);
                    const failable = try self.temp(self.facts.fs_results.get(inner.id).?);
                    try self.emit(.{ .op = .path_mkdir, .a = failable, .b = receiver, .c = parents, .span = spans });
                    return self.propagateResult(failable, .unit, spans, propagation_span);
                }
                if (self.facts.builtins[inner.id] == .path_write or self.facts.builtins[inner.id] == .path_write_atomic) {
                    const receiver = try self.expr(m.receiver);
                    const data_expr = if (m.args.len != 0) m.args[0] else if (std.mem.eql(u8, m.named[0].name, "data")) m.named[0].value else m.named[1].value;
                    const has_mode = self.facts.builtins[inner.id] == .path_write and (m.args.len == 2 or (m.named.len != 0 and (m.args.len != 0 or m.named.len == 2)));
                    const mode_expr = if (!has_mode) null else if (m.args.len == 2) m.args[1] else if (m.args.len != 0) m.named[0].value else if (std.mem.eql(u8, m.named[0].name, "mode")) m.named[0].value else m.named[1].value;
                    var data: u32 = undefined;
                    var mode: u32 = ir.none;
                    if (mode_expr) |mode_arg| {
                        if (mode_arg.span.start < data_expr.span.start) {
                            mode = try self.expr(mode_arg);
                            data = try self.expr(data_expr);
                        } else {
                            data = try self.expr(data_expr);
                            mode = try self.expr(mode_arg);
                        }
                    } else data = try self.expr(data_expr);
                    const failable = try self.temp(self.facts.fs_results.get(inner.id).?);
                    const write_spans = if (e.propagation_span != null) spans else try self.spanThroughLinePair(inner.span, propagation_span);
                    try self.emit(.{ .op = if (self.facts.builtins[inner.id] == .path_write_atomic) .path_write_atomic else .path_write, .a = failable, .b = receiver, .c = data, .d = mode, .span = write_spans });
                    return self.propagateResult(failable, .unit, write_spans, propagation_span);
                }
                const dst = try self.temp(self.typeOf(e));
                switch (self.facts.builtins[inner.id]) {
                    .proc_call => unreachable,
                    .path_resolve => return self.propagateResult(try self.expr(inner), self.typeOf(e), try self.spanPair(propagation_span, propagation_span), propagation_span),
                    .int_bitset => unreachable,
                    .list_get => {
                        const receiver = try self.expr(m.receiver);
                        const snapshot = try self.temp(self.slots.items[receiver]);
                        try self.copyInto(snapshot, receiver);
                        const index = try self.expr(if (m.args.len != 0) m.args[0] else m.named[0].value);
                        // A legacy inlined default and a synthetic callback
                        // do not own this call. The runtime prologue, like the
                        // body, runs in the real ordinary Result callee.
                        const real_result_function = if (self.instance) |instance| body: {
                            const kind = self.facts.funcs[instance.func].decl.kind;
                            break :body kind == .proc or kind == .pure;
                        } else false;
                        const result_body = real_result_function and self.default_depth == 0 and
                            self.frame_captures == null and self.parallel_captures == null and
                            self.facts.table.desc(self.current_return) == .result;
                        try self.emit(.{ .op = .list_get_try, .a = dst, .b = try self.listMethodReceiver(snapshot, inner.span), .c = index, .d = if (result_body) ir.list_get_try_result_body else ir.none, .span = spans });
                    },
                    .path_read_text, .path_read_bytes, .path_read_lines, .path_exists, .path_is_dir => |builtin| {
                        const receiver = try self.expr(m.receiver);
                        const failable = try self.temp(self.facts.fs_results.get(inner.id).?);
                        const follow = if (builtin == .path_exists and m.named.len == 1) try self.expr(m.named[0].value) else ir.none;
                        try self.emit(.{ .op = pathQueryOp(builtin).?, .a = failable, .b = receiver, .c = follow, .span = spans });
                        return self.propagateResult(failable, self.typeOf(e), spans, propagation_span);
                    },
                    .path_read_prefix => {
                        const receiver = try self.expr(m.receiver);
                        const count = try self.expr(m.args[0]);
                        const failable = try self.temp(self.facts.fs_results.get(inner.id).?);
                        try self.emit(.{ .op = .path_read_prefix, .a = failable, .b = receiver, .c = count, .span = spans });
                        return self.propagateResult(failable, self.typeOf(e), spans, propagation_span);
                    },
                    .env_int => try self.envInt(inner, dst, spans),
                    .test_skip => return self.testStop(inner, m),
                    .test_timeout => unreachable,
                    .test_script => try self.testScript(inner, dst, spans),
                    .test_temp => try self.testTemp(inner, dst, spans),
                    .none, .cli_call, .pure_call, .indexed_closed_call, .field_closed_call, .module_load, .module_check, .fs_cwd, .fs_open_root, .fs_root_read, .fs_root_metadata, .fs_root_readlink, .fs_root_command, .process_script_path, .env_path_value, .env_typed_read, .fs_symlink, .env_path_prepend, .env_path_append, .env_path_pop, .env_get, .env_get_or, .test_error_kind, .test_eq, .test_ne, .test_ok, .test_fail, .str_replace, .str_split, .str_fields, .str_wrap, .str_reverse, .str_count_words, .str_translate, .str_delete, .str_squeeze, .float_atan2, .float_format_number, .str_find, .regex_matches, .regex_captures, .str_byte_len, .str_is_empty, .str_count_chars, .str_count_lines, .str_lines, .str_byte_at, .str_byte_slice, .bytes_slice, .bytes_base64, .str_starts_with, .str_ends_with, .str_trim, .str_upper, .str_lower, .str_parse_int, .str_parse_uint, .any_require, .bytes_from_ints, .bytes_unpack_be, .bytes_from_text, .bytes_utf8, .process_command, .process_run, .process_exit_code, .status_ok, .status_kind, .status_segments, .status_exited, .status_signaled, .status_exited_with, .bytes_concat, .set_from, .set_empty, .set_add, .set_remove, .set_to_list, .time_now, .time_millis, .time_sleep, .io_stdin_bytes, .random_bytes, .io_write_stdout, .io_write_stdout_bytes, .io_flush_stdout, .io_write_stderr, .map_get, .map_set, .map_remove, .map_push, .map_len, .map_keys, .map_values, .nonempty_first, .nonempty_last, .record_get, .json_get, .json_decode, .json_schema, .json_edit, .error_fail, .test_skip_result, .list_len, .list_join, .list_push, .list_to_queue, .stream_push, .list_extend, .list_is_empty, .path_display, .path_bytes, .path_strip_prefix, .path_starts_with, .path_ends_with, .path_touch_from, .path_stream_lines, .path_stream_bytes, .path_parent, .path_dirname, .path_normalize, .path_name, .path_basename, .path_write, .path_write_atomic, .path_mkdir, .host_call, .path_construct, .module_call, .module_member, .construct, .result_ok, .result_error, .result_context, .authored_proc_error, .typed_error, .enum_variant, .sqlite_memory, .sqlite_open, .sqlite_close, .sqlite_execute, .sqlite_query, .sqlite_begin, .sqlite_commit, .sqlite_rollback, .sqlite_in_transaction, .int_float, .float_pow, .process_shell_code, .float_ceil, .str_parse_float, .process_handle_pid, .process_handle_command, .process_handle_argv, .process_handle_detached, .process_handle_group_id, .process_handle_cancel, .process_kill, .process_kill_group, .process_current_pid, .process_signal, .process_wait_timeout, .process_wait_any, .process_wait_ready => unreachable,
                }
                return dst;
            },
            .block => |b| return self.blockValue(b),
            .value_loop => |body| {
                const ty = self.typeOf(e);
                const result = if (ty == .unit) ir.none else try self.temp(ty);
                const top = self.here();
                try self.loops.append(self.arena, .{ .continue_target = top, .cleanup_depth = self.cleanup_depth, .recovery = self.recovery, .value_slot = result });
                try self.block(body);
                try self.emit(.{ .op = .jump, .a = top });
                const loop = self.loops.pop().?;
                for (loop.breaks.items) |at| self.patchTarget(at, self.here());
                for (loop.continues.items) |at| self.patchTarget(at, top);
                return result;
            },
            .error_context => |scope| return self.blockValueWithLabel(scope.body, try self.expr(scope.label), e.span),
            .within_scope => |scope| {
                const limit = try self.expr(scope.limit);
                const dst = try self.temp(self.typeOf(e));
                const where = try self.span(e.span);
                try self.emit(.{ .op = .scope_enter, .span = where });
                self.cleanup_depth += 1;
                defer self.cleanup_depth -= 1;
                const start = self.here();
                try self.emit(.{ .op = .within_begin, .a = dst, .c = limit, .span = where });
                const value: ?u32 = if (self.facts.table.desc(self.typeOf(e)).result == .unit) blk: {
                    try self.valueBody(scope.body);
                    break :blk ir.none;
                } else if (check.diverges(scope.body)) blk: {
                    try self.valueBody(scope.body);
                    break :blk null;
                } else try self.blockValue(scope.body);
                if (value) |item| try self.emit(.{ .op = .result_ok, .a = dst, .b = item });
                self.body.items[start].b = self.here();
                try self.leaveWithValue(dst, where);
                return dst;
            },
            .retry_delays => |retry| {
                if (check.withExpressionDiverges(e)) {
                    try self.stmt(retry.body.stmts[0]);
                    return self.temp(self.typeOf(e));
                }
                return self.retryDelays(e, retry.delays, null, null, null, retry.body);
            },
            .retry_backoff => |retry| return self.retryDelays(e, null, retry.first, retry.cap, retry.limit, retry.body),
            .recovery => |b| {
                if (self.facts.string_recoveries.get(e.id)) |call| {
                    const source = try self.expr(call);
                    const result = try self.temp(self.typeOf(e));
                    try self.copyInto(result, source);
                    const failed = try self.temp(.bool);
                    try self.emit(.{ .op = .is_result_fail, .a = failed, .b = source });
                    const branch = self.here();
                    try self.emit(.{ .op = .branch, .a = failed, .b = branch + 1 });
                    const message = try self.temp(.str);
                    try self.emit(.{ .op = .result_error_value, .a = message, .b = source, .span = try self.span(e.span) });
                    try self.emit(.{ .op = .result_error, .a = result, .b = message });
                    self.body.items[branch].c = self.here();
                    return result;
                }
                const result = try self.temp(self.typeOf(e));
                if (check.immediateReturn(b)) {
                    try self.stmt(b.stmts[0]);
                    return result;
                }
                var recovery: Recovery = .{ .result = result, .outer = self.recovery, .cleanup_depth = self.cleanup_depth };
                const outer = self.recovery;
                self.recovery = &recovery;
                defer self.recovery = outer;
                const recovery_start = self.here();
                const statement = self.statement_span orelse e.span;
                try self.emit(.{ .op = .recovery_begin, .a = result, .span = try self.spanPair(statement, self.throughTerminator(statement)) });
                const stream = b.stmts.len == 1 and b.stmts[0].kind == .expr and b.stmts[0].kind.expr.kind == .run_stream;
                const result_type = self.facts.table.desc(self.typeOf(e));
                var value = if (stream) blk: {
                    try self.emitRunStream(b.stmts[0].kind.expr, result);
                    break :blk ir.none;
                } else if (self.facts.guarded_recoveries.get(e.id)) |selection| value: {
                    const field = selection.kind.field;
                    const item = if (result_type == .typed_result) result_type.typed_result.item else result_type.result;
                    break :value try self.guardedField(try self.expr(field.target), field.name, item, field.target.span, selection.span);
                } else if (blockReturns(b) or check.diverges(b)) blk: {
                    try self.block(b);
                    break :blk ir.none;
                } else try self.blockValue(b);
                var only_operand = if (b.stmts.len == 1 and b.stmts[0].kind == .expr) b.stmts[0].kind.expr else null;
                while (only_operand) |operand| {
                    if (operand.kind != .paren) break;
                    only_operand = operand.kind.paren;
                }
                const unit_result = switch (result_type) {
                    .result => |item| item == .unit,
                    .typed_result => |typed| typed.item == .unit and only_operand != null and only_operand.?.kind == .call,
                    else => false,
                };
                if (unit_result and value != ir.none and self.slots.items[value] == self.typeOf(e)) {
                    value = try self.propagateResult(value, .unit, try self.spanPair(b.span, b.span), b.span);
                }
                if (result_type == .result and result_type.result == .uint and value != ir.none and self.slots.items[value] == .int) {
                    const converted = try self.temp(.uint);
                    const message = try self.string("expected Result[UInt], found Result");
                    try self.emit(.{ .op = .require_uint, .a = converted, .b = value, .c = message + 2, .span = try self.span(e.span) });
                    value = converted;
                }
                if (!stream and !blockReturns(b) and !check.diverges(b)) try self.emit(.{ .op = .result_ok, .a = result, .b = value });
                const end = self.here();
                self.body.items[recovery_start].b = end;
                try self.emit(.{ .op = .recovery_end });
                if (recovery.exits.items.len != 0) {
                    const resume_jump = self.here();
                    try self.emit(.{ .op = .jump });
                    for (recovery.exits.items) |exit| {
                        self.patchTarget(exit.jump, self.here());
                        try self.emitReturn(exit.value, exit.span, exit.propagate);
                    }
                    self.patchTarget(resume_jump, self.here());
                }
                return result;
            },
            .pipeline => |pipeline| {
                const completion = self.facts.map_pipelines.get(e.id).?;
                if (completion.mode == .produce or completion.mode == .first_match) return self.listPipeline(e, null);
                std.debug.assert(completion.mode == .count_empty);
                const source = try self.expr(pipeline.iterable);
                const length = try self.temp(.int);
                try self.emit(.{ .op = .list_len, .a = length, .b = source });
                const zero = try self.constInt(0);
                const empty = try self.temp(.bool);
                try self.emit(.{ .op = .eq, .a = empty, .b = length, .c = zero });
                const branch = self.here();
                try self.emit(.{ .op = .branch, .a = empty, .c = branch + 1 });
                try self.completeMap(e, source, completion.item);
                self.body.items[branch].b = self.here();
                return zero;
            },
            .fold_pipeline => return self.foldPipeline(e),
            .sort_pipeline => return self.sortPipeline(e),
            .count_pipeline => return self.countBy(e),
            .key_pipeline => return self.selectByKey(e),
            .parallel_pipeline => return self.parMap(e),
            .reduce_by => return self.reduceBy(e),
            .shape_pipeline => return self.shapePipeline(e),
            .buffer_adapter => |adapter| {
                const input = try self.expr(adapter.source);
                const result = try self.temp(self.typeOf(e));
                switch (adapter.kind) {
                    .text_lines => {
                        const stage_index = try self.beginStage(.text_lines, try self.span(e.span), ir.none);
                        try self.emit(.{ .op = .text_lines, .a = result, .b = input });
                        self.trace_stages.items[stage_index].end = self.absolutePc();
                    },
                    .json_lines => try self.emit(.{ .op = .json_lines, .a = result, .b = input, .span = try self.span(e.span) }),
                    .bytes_chunks => |amount| {
                        const snapshot = try self.temp(.bytes);
                        try self.copyInto(snapshot, input);
                        const size = try self.expr(amount);
                        try self.emit(.{ .op = .bytes_chunks, .a = result, .b = snapshot, .c = size, .span = try self.span(e.span) });
                    },
                }
                return result;
            },
            .aggregate_pipeline => |aggregate| {
                const direct = self.pipelineStream(e.id);
                const bound = self.facts.bound_stream_collections.get(e.id);
                const source_type = if (direct) |stream| stream.cursor else if (bound) |stream| stream.cursor else self.typeOf(aggregate.source);
                const stream_cursor = if (self.facts.table.desc(source_type) == .result) self.facts.table.desc(source_type).result else source_type;
                const next_type = if (direct) |stream| stream.next else if (bound) |stream| stream.next else self.facts.aggregate_stream_next.get(stream_cursor);
                if (next_type) |next| {
                    const where = try self.span(aggregate.source.span);
                    try self.emit(.{ .op = .scope_enter, .span = where });
                    self.cleanup_depth += 1;
                    defer self.cleanup_depth -= 1;
                    const cursor = if (direct) |stream| try self.openStream(stream, where) else if (bound) |stream|
                        try self.ownStream(stream.slot, where, .stage)
                    else if (try self.openHostStream(aggregate.source, where)) |host|
                        host.cursor
                    else
                        try self.expr(aggregate.source);
                    const result = try switch (aggregate.operator) {
                        .sum => self.sumCursor(cursor, next, where, e.span),
                        .min, .max => self.extremaCursor(cursor, next, self.typeOf(e), where, aggregate.operator == .max),
                        .first => blk: {
                            const ret = self.typeOf(e);
                            const first = try self.nextStreamValue(cursor, try self.temp(next), self.facts.table.desc(ret).result, try self.span(e.span));
                            break :blk self.resultOrEmptyStream(ret, first.item, first.end_branch);
                        },
                        .last => self.lastCursor(cursor, next, self.typeOf(e), where),
                    };
                    try self.leaveWithValue(result, where);
                    return result;
                }
                const aggregate_where = try self.span(aggregate.source.span);
                const source = if (self.facts.table.desc(self.typeOf(aggregate.source)) == .set)
                    try self.listSource(aggregate.source, aggregate_where)
                else
                    try self.expr(aggregate.source);
                if (aggregate.operator == .first or aggregate.operator == .last) return self.listEndpoint(source, self.typeOf(e), try self.span(e.span), aggregate.operator == .last);
                const result = try self.temp(self.typeOf(e));
                const op: ir.Op = switch (aggregate.operator) { .sum => .list_sum, .min => .list_min, .max => .list_max, .first, .last => unreachable };
                try self.emit(.{ .op = op, .a = result, .b = source, .span = try self.span(e.span) });
                return result;
            },
            .table_print => |table| {
                const direct = self.facts.collected_streams.get(e.id);
                const source_type = if (direct) |producer| producer.cursor else self.typeOf(table.source);
                if (self.facts.table_stream_types.get(source_type)) |layout| {
                    const where = try self.span(table.source.span);
                    try self.emit(.{ .op = .scope_enter, .span = where });
                    self.cleanup_depth += 1;
                    defer self.cleanup_depth -= 1;
                    const cursor = if (direct) |producer| try self.openStream(producer, where) else try self.ownStream(try self.expr(table.source), where, .stage);
                    const columns = if (table.columns) |option| try self.expr(option) else ir.none;
                    const rows = try self.collectStream(cursor, layout.next, layout.list, where);
                    try self.leaveWithValue(rows, where);
                    try self.emit(.{ .op = .table_print, .a = rows, .b = columns });
                    return ir.none;
                }
                const rows = try self.temp(source_type);
                try self.copyInto(rows, try self.expr(table.source));
                const table_span = try self.span(e.span);
                if (table.source.kind == .sort_pipeline and self.trace_stages.items.len != 0) {
                    const last = &self.trace_stages.items[self.trace_stages.items.len - 1];
                    if (last.kind == .sort_by) last.span = table_span;
                }
                const stage_index = try self.beginStage(.table_print, table_span, rows);
                const columns = if (table.columns) |option| try self.expr(option) else ir.none;
                try self.emit(.{ .op = .table_print, .a = rows, .b = columns });
                self.trace_stages.items[stage_index].end = self.absolutePc();
                return ir.none;
            },
            .take_stream => |take| {
                if (self.facts.value_collections.contains(e.id)) {
                    var source = take.source;
                    while (source.kind == .paren) source = source.kind.paren;
                    return self.collectValue(e, source.kind.shape_pipeline.source);
                }
                if (take.source.kind == .shape_pipeline) {
                    const shape = take.source.kind.shape_pipeline;
                    if ((shape.operator == .drop or shape.operator == .enumerate) and shape.source.kind == .pipeline and
                        serialStage(shape.source.kind.pipeline) and self.facts.map_pipelines.get(shape.source.id).?.mode == .produce)
                        return self.listPipeline(e, null);
                }
                if (self.facts.collected_streams.get(e.id)) |direct| {
                    const where = try self.span(take.source.span);
                    try self.emit(.{ .op = .scope_enter, .span = where });
                    self.cleanup_depth += 1;
                    defer self.cleanup_depth -= 1;
                    const rows = try self.collectStream(try self.openStream(direct, where), direct.next, self.typeOf(e), where);
                    try self.leaveWithValue(rows, where);
                    return rows;
                }
                if (self.facts.bound_stream_collections.get(e.id)) |bound| {
                    const where = try self.span(take.source.span);
                    try self.emit(.{ .op = .scope_enter, .span = where });
                    self.cleanup_depth += 1;
                    defer self.cleanup_depth -= 1;
                    const rows = try self.collectStream(try self.openTakenStream(take, bound, where), bound.next, self.typeOf(e), where);
                    try self.leaveWithValue(rows, where);
                    return rows;
                }
                const result = try self.temp(self.typeOf(e));
                const source = try self.temp(self.typeOf(take.source));
                try self.copyInto(source, try self.expr(take.source));
                const limit = try self.expr(take.limit);
                try self.emit(.{ .op = .list_take, .a = result, .b = source, .c = limit, .span = try self.span(take.stage) });
                return result;
            },
            .collect_stream => |iterable| return self.collectStreamValue(e, iterable),
            .if_let_expr => |branch| {
                if (branch.kind.if_let.list_match and branch.kind.if_let.otherwise == null) {
                    _ = try self.expr(branch.kind.if_let.value);
                    return if (self.typeOf(e) == .unit) ir.none else self.temp(irType(self.typeOf(e)));
                }
                return self.ifValue(branch);
            },
            .scope => |scope| return switch (scope.kind) {
                .@"with" => self.withScope(scope),
                .env_scope => if (self.facts.result_env_scopes.contains(scope)) self.envScopeResult(scope) else self.envScopeValue(scope),
                else => unreachable,
            },
            .map_collect => |rows| {
                const values = try self.expr(rows);
                const result = try self.temp(self.typeOf(e));
                try self.emit(.{ .op = .map_collect, .a = result, .b = values });
                return result;
            },
            .collect => |body| {
                const ty = self.typeOf(e);
                const nonempty = self.facts.table.desc(ty) == .nonempty;
                const slot = try self.temp(if (nonempty) self.shapeListType(self.facts.table.item(ty)) else ty);
                try self.emit(.{ .op = .list_new, .a = slot, .b = try self.list(&.{}) });
                const outer = self.collect_slot;
                self.collect_slot = slot;
                defer self.collect_slot = outer;
                try if (body.comprehension) self.comprehensionBody(body) else self.block(body);
                if (!nonempty) return slot;
                const result = try self.temp(ty);
                try self.emit(.{ .op = .list_nonempty, .a = result, .b = slot, .span = try self.span(e.span) });
                return result;
            },
            .if_expr => |i| {
                const then_transfers = blockTransfers(i.then);
                const else_transfers = blockTransfers(i.otherwise);
                const dst = if (then_transfers and else_transfers) ir.none else try self.temp(self.typeOf(e));
                if (self.foldedNullGuard(i.cond) orelse ast.literalBool(i.cond)) |value| {
                    const selected = if (value) i.then else i.otherwise;
                    if (if (value) then_transfers else else_transfers) try self.block(selected) else try self.copyIfValue(dst, try self.blockValue(selected), e.span);
                    return dst;
                }
                const cond = try self.controlCondition(i.cond, e.span);
                const branch = self.here();
                try self.emit(.{ .op = .branch, .a = cond });
                self.body.items[branch].b = self.here();
                const skip = if (then_transfers) blk: {
                    try self.block(i.then);
                    break :blk null;
                } else blk: {
                    try self.copyIfValue(dst, try self.blockValue(i.then), e.span);
                    const at = self.here();
                    try self.emit(.{ .op = .jump });
                    break :blk at;
                };
                self.body.items[branch].c = self.here();
                if (else_transfers) try self.block(i.otherwise) else try self.copyIfValue(dst, try self.blockValue(i.otherwise), e.span);
                if (skip) |at| self.patchTarget(at, self.here());
                return dst;
            },
        }
    }

    fn requireSchema(self: *Lowerer, receiver: u32, ty: ir.Type, mode: ir.SchemaCheck, method_span: Span, use_span: Span, returns_result: bool) Error!u32 {
        const view = self.facts.table.view();
        const failure = view.desc(self.slots.items[receiver]) == .failure or view.desc(self.slots.items[receiver]) == .error_family;
        const input = switch (self.slots.items[receiver]) {
            .any, .erased_record => receiver,
            else => if (failure) receiver else blk: {
                const erased = try self.temp(.any);
                try self.copyInto(erased, receiver);
                break :blk erased;
            },
        };
        const dst = try self.temp(ty);
        try self.emit(.{ .op = .any_require, .a = dst, .b = input, .c = @intFromEnum(mode), .d = if (returns_result) ir.none else ir.schema_unwrapped, .span = try self.spanPair(method_span, use_span) });
        return dst;
    }

    /// An inferred parameter's list can hold the plain type where the loop
    /// variable was inferred to be optional.
    fn loopItem(self: *Lowerer, dst: u32, items: u32, index: u32, where: u32) Error!void {
        const held = self.facts.table.item(self.slots.items[items]);
        const item = if (held == self.slots.items[dst]) dst else try self.temp(held);
        try self.emit(.{ .op = .list_get, .a = item, .b = items, .c = index, .span = where });
        if (item != dst) try self.copyInto(dst, item);
    }

    fn savedCopy(self: *Lowerer, slot: u32) Error!u32 {
        const saved = try self.temp(self.slots.items[slot]);
        try self.copyInto(saved, slot);
        return saved;
    }

    fn copyInto(self: *Lowerer, dst: u32, src: u32) Error!void {
        try self.emit(.{ .op = .copy, .a = dst, .b = try self.unitData(src) });
    }

    const GuardedSelection = struct {
        present: u32,
        completion: union(enum) { optional: struct { dst: u32, skip: u32 }, propagated },
    };

    /// Reads a field that one operation gives, such as `name` of a Path.
    fn simpleField(self: *Lowerer, e: *const ast.Expr, field: check.Builtin, ty: ir.Type, receiver: u32) Error!u32 {
        const dst = try self.temp(ty);
        try self.emit(switch (field) {
            .path_name => .{ .op = .path_name, .a = dst, .b = receiver },
            .path_parent => .{ .op = .path_parent, .a = dst, .b = receiver },
            .host_call => .{ .op = .host_call, .a = dst, .b = try self.list(&.{receiver}), .c = @intFromEnum(self.facts.host_calls.get(e.id).?), .span = try self.spanPair(e.span, e.span) },
            else => unreachable,
        });
        return dst;
    }

    fn guardedField(self: *Lowerer, target: u32, name: []const u8, returned: ir.Type, at: Span, selection: Span) Error!u32 {
        const view = self.facts.table.view();
        const guard = try self.beginGuardedSelection(target, returned, at);
        const record = self.slots.items[guard.present];
        if (view.desc(record) == .module_handle) {
            const contract = self.facts.dynamic_contracts.items[view.desc(record).module_handle];
            for (contract.values, 0..) |field, index| {
                if (!std.mem.eql(u8, field.name, name)) continue;
                const selected = try self.temp(field.ty);
                try self.emit(.{ .op = .module_value, .a = selected, .b = guard.present, .c = @intCast(index), .span = try self.span(selection) });
                return self.finishGuardedSelection(guard, selected);
            }
            unreachable;
        }
        if (view.desc(record) == .failure) {
            if (std.mem.eql(u8, name, "errno")) {
                const errno = try self.temp(returned);
                try self.emit(.{ .op = .failure_errno, .a = errno, .b = guard.present });
                return self.finishGuardedSelection(guard, errno);
            }
            const message = try self.temp(.str);
            try self.emit(.{ .op = .failure_message, .a = message, .b = guard.present });
            return self.finishGuardedSelection(guard, message);
        }
        if (record == .fs_lock) {
            const selected = try self.temp(view.present(returned));
            try self.emit(.{ .op = .fs_lock_field, .a = selected, .b = guard.present });
            return self.finishGuardedSelection(guard, selected);
        }
        if (record == .process_handle) {
            const call: ir.ProcessCall = if (std.mem.eql(u8, name, "pid"))
                .pid
            else if (std.mem.eql(u8, name, "command"))
                .command
            else if (std.mem.eql(u8, name, "argv"))
                .argv
            else if (std.mem.eql(u8, name, "detached"))
                .detached
            else if (std.mem.eql(u8, name, "group_id"))
                .group_id
            else
                unreachable;
            const selected = try self.temp(view.present(returned));
            try self.emit(.{ .op = .process_call, .a = selected, .b = try self.list(&.{guard.present}), .c = @intFromEnum(call) });
            return self.finishGuardedSelection(guard, selected);
        }
        if (record == .erased_record) {
            const key = try self.constStr(name);
            const selected = try self.temp(.any);
            try self.emit(.{ .op = .record_read, .a = selected, .b = guard.present, .c = key, .span = try self.span(selection) });
            return self.finishGuardedSelection(guard, selected);
        }
        const index = view.field(record, name).?;
        const selected = try self.temp(view.desc(record).record[index].ty);
        try self.emit(.{ .op = .field_get, .a = selected, .b = guard.present, .c = index, .span = try self.span(at) });
        return self.finishGuardedSelection(guard, selected);
    }

    fn beginGuardedSelection(self: *Lowerer, target: u32, returned: ir.Type, at: Span) Error!GuardedSelection {
        const target_type = self.slots.items[target];
        const descriptor = self.facts.table.desc(target_type);
        const result_item: ?ir.Type = switch (descriptor) {
            .result => |item| item,
            .typed_result => |result| result.item,
            else => null,
        };
        if (result_item) |item| {
            const present = try self.propagateResult(target, item, try self.spanPair(at, at), at);
            return .{ .present = present, .completion = .propagated };
        }
        if (descriptor == .record) return .{ .present = target, .completion = .propagated };
        const dst = try self.temp(returned);
        const missing = try self.temp(.bool);
        try self.emit(.{ .op = .is_null, .a = missing, .b = target });
        const branch = self.here();
        try self.emit(.{ .op = .branch, .a = missing });
        self.body.items[branch].b = self.here();
        const nil = try self.temp(.null);
        try self.emit(.{ .op = .const_null, .a = nil });
        try self.copyInto(dst, nil);
        const skip = self.here();
        try self.emit(.{ .op = .jump });
        self.body.items[branch].c = self.here();
        const present = try self.temp(self.facts.table.view().present(target_type));
        try self.emit(.{ .op = .unwrap, .a = present, .b = target, .span = try self.span(at) });
        return .{ .present = present, .completion = .{ .optional = .{ .dst = dst, .skip = skip } } };
    }

    fn finishGuardedSelection(self: *Lowerer, guard: GuardedSelection, selected: u32) Error!u32 {
        switch (guard.completion) {
            .optional => |optional| {
                try self.copyInto(optional.dst, selected);
                self.patchTarget(optional.skip, self.here());
                return optional.dst;
            },
            .propagated => return selected,
        }
    }

    fn mkdirParents(self: *Lowerer, m: anytype) Error!u32 {
        const parents = if (m.args.len != 0) m.args[0] else if (m.named.len != 0) m.named[0].value else return ir.none;
        return self.expr(parents);
    }

    fn mapSetKey(self: *Lowerer, expression: *const ast.Expr, expected: ir.Type) Error!u32 {
        const input = try self.lowerGivenArgument(expression, .snapshot);
        if (self.facts.table.view().present(expected) != .uint or self.slots.items[input] != .int) return input;
        return self.validateMapKey(input, expression.span);
    }

    fn checkedMapKey(self: *Lowerer, key_expr: *const ast.Expr, expected: ir.Type) Error!u32 {
        const key = try self.expr(key_expr);
        if (expected != .uint or self.slots.items[key] != .int) return key;
        return self.validateMapKey(key, key_expr.span);
    }

    fn validateMapKey(self: *Lowerer, key: u32, at: Span) Error!u32 {
        const converted = try self.temp(.uint);
        const mode = self.mapValidationMode();
        const where = if (mode.propagates()) try self.spanPair(at, at) else try self.span(at);
        try self.emit(.{ .op = .require_uint_schema, .a = converted, .b = key, .c = @intFromEnum(mode), .span = where });
        return converted;
    }

    fn mapLookup(self: *Lowerer, op: ir.Op, receiver: u32, key_expr: *const ast.Expr, result_type: ir.Type, failure_spans: u32) Error!u32 {
        const map = self.facts.table.desc(self.slots.items[receiver]).map;
        const key = try self.checkedMapKey(key_expr, map.key);
        const result = try self.temp(result_type);
        try self.emit(.{ .op = op, .a = result, .b = receiver, .c = key, .span = failure_spans });
        return result;
    }

    fn recordUpdate(self: *Lowerer, record: u32, name: []const u8, path_tail: []const []const u8, replacement: u32, where: u32) Error!u32 {
        const ty = self.slots.items[record];
        const view = self.facts.table.view();
        const position = view.field(ty, name).?;
        const value = if (path_tail.len == 0) replacement else blk: {
            const inner = try self.temp(view.desc(ty).record[position].ty);
            try self.emit(.{ .op = .field_get, .a = inner, .b = record, .c = position, .span = where });
            break :blk try self.recordUpdate(inner, path_tail[0], path_tail[1..], replacement, where);
        };
        const result = try self.temp(ty);
        try self.emit(.{ .op = .field_set, .a = result, .b = try self.list(&.{ record, value }), .c = position, .span = where });
        return result;
    }

    fn guardedHostMethod(self: *Lowerer, expression: *const ast.Expr, m: anytype, inner: *const ast.Expr) Error!u32 {
        const call = self.facts.host_calls.get(expression.id).?;
        const receiver = try self.expr(inner);
        const guard = try self.beginGuardedSelection(receiver, self.typeOf(expression), inner.span);
        const present_receiver = guard.present;
        const args = try self.argumentsWithMode(m.args, m.named, self.facts.call_plans.get(expression.id).?, .snapshot);
        const operands = try std.mem.concat(self.arena, u32, &.{ &.{present_receiver}, args });
        try self.adaptHostOperands(call, operands);
        const result_ty = self.facts.table.view().present(self.typeOf(expression));
        const result = try self.temp(result_ty);
        try self.emit(.{ .op = .host_call, .a = result, .b = try self.list(operands), .c = @intFromEnum(call), .d = ir.none, .span = try self.spanPair(expression.span, expression.span) });
        return self.finishGuardedSelection(guard, result);
    }

    fn adaptHostOperands(self: *Lowerer, call: @import("host.zig").Call, operands: []u32) Error!void {
        for (operands, 0..) |*operand, index| {
            if (operand.* == ir.none) continue;
            const arg = @import("host.zig").operandArg(call, index);
            const account = switch (arg) {
                .user_record => self.facts.user_record,
                .group_record => self.facts.group_record,
                else => null,
            };
            if (account) |wanted| {
                if (!self.facts.table.view().recordWidthFits(self.slots.items[operand.*], wanted)) continue;
                const projected = try self.temp(wanted);
                try self.emit(.{ .op = .record_view, .a = projected, .b = operand.* });
                operand.* = projected;
                continue;
            }
            const widen: ?ir.Type = if (self.slots.items[operand.*] == .uint and arg == .int) .int else if (self.slots.items[operand.*] == .rel_path and arg == .path) .path else null;
            const widened = try self.temp(widen orelse continue);
            try self.copyInto(widened, operand.*);
            operand.* = widened;
        }
    }

    fn hostMethod(self: *Lowerer, expression: *const ast.Expr, call: @import("host.zig").Call, result_type: ir.Type) Error!u32 {
        const method = expression.kind.method;
        const receiver: ?u32 = if (call.signature().owner.receiver() != null) try self.lowerGivenArgument(method.receiver, .snapshot) else null;
        if (call == .hash_digest_stream) return self.digestStream(expression, result_type);
        if (self.archiveStreamSource(expression, call)) return self.archiveStream(expression, call, receiver, result_type);
        const positional = if (@import("host.zig").codecSchemaCall(call)) method.args[0..2] else method.args;
        const args = try self.argumentsWithMode(positional, method.named, self.facts.call_plans.get(expression.id).?, .snapshot);
        const operands = try std.mem.concat(self.arena, u32, &.{ if (receiver) |*value| value[0..1] else &.{}, args });
        try self.adaptHostOperands(call, operands);
        const result = try self.temp(result_type);
        const schema = if (@import("host.zig").codecSchemaCall(call)) @intFromEnum(self.typeOf(method.args[2])) else ir.none;
        try self.emit(.{ .op = .host_call, .a = result, .b = try self.list(operands), .c = @intFromEnum(call), .d = schema, .span = try self.spanPair(expression.span, expression.span) });
        return result;
    }

    /// Whether an archive is read from a stream, and not from a path or Bytes.
    fn archiveStreamSource(self: *Lowerer, expression: *const ast.Expr, call: @import("host.zig").Call) bool {
        if (@import("host.zig").archiveSource(call) == null) return false;
        const method = expression.kind.method;
        const source = if (method.args.len != 0) method.args[0] else for (method.named) |arg| {
            if (std.mem.eql(u8, arg.name, "source")) break arg.value;
        } else return false;
        return self.facts.table.desc(self.typeOf(source)) == .stream;
    }

    /// An archive read from a stream. A producer of the script runs in this
    /// machine, so a loop pulls each chunk that the archive reader asks for. A
    /// failure of the producer ends the statement, as it does in a `for`.
    fn archiveStream(self: *Lowerer, expression: *const ast.Expr, call: @import("host.zig").Call, receiver: ?u32, result_type: ir.Type) Error!u32 {
        const method = expression.kind.method;
        const where = try self.spanPair(expression.span, expression.span);
        // A producer called in the argument opens in a scope around the call.
        try self.emit(.{ .op = .scope_enter, .span = where });
        self.cleanup_depth += 1;
        defer self.cleanup_depth -= 1;
        const args = try self.argumentsWithMode(method.args, method.named, self.facts.call_plans.get(expression.id).?, .snapshot);
        const operands = try std.mem.concat(self.arena, u32, &.{ if (receiver) |*value| value[0..1] else &.{}, args });
        try self.adaptHostOperands(call, operands);
        const source = args[0];
        const result = try self.temp(result_type);
        const given = try self.list(operands);
        const scripted = try self.temp(.bool);
        try self.emit(.{ .op = .stream_scripted, .a = scripted, .b = source });
        const choice = self.here();
        try self.emit(.{ .op = .branch, .a = scripted, .b = choice + 1 });
        const cursor = try self.ownStream(source, where, .loop);
        try self.emit(.{ .op = .feed_begin, .a = result, .b = given, .c = @intFromEnum(call), .d = ir.none, .span = where });
        const next = try self.temp(self.facts.aggregate_stream_next.get(self.slots.items[cursor]).?);
        const wants = try self.temp(.bool);
        const top = self.here();
        try self.emit(.{ .op = .feed_wants, .a = wants, .b = cursor });
        const more = self.here();
        try self.emit(.{ .op = .branch, .a = wants, .b = more + 1 });
        const step = try self.nextStreamValue(cursor, next, .bytes, where);
        try self.emit(.{ .op = .feed_push, .a = cursor, .b = step.item });
        try self.emit(.{ .op = .jump, .a = top });
        self.body.items[step.end_branch].b = self.here();
        try self.emit(.{ .op = .feed_push, .a = cursor, .b = ir.none });
        self.body.items[more].c = self.here();
        try self.emit(.{ .op = .feed_end, .a = result, .b = cursor, .span = where });
        const done = self.here();
        try self.emit(.{ .op = .jump });
        self.body.items[choice].c = self.here();
        try self.emit(.{ .op = .host_call, .a = result, .b = given, .c = @intFromEnum(call), .d = ir.none, .span = where });
        self.body.items[done].a = self.here();
        try self.leaveWithValue(result, where);
        return result;
    }

    /// `hash.digest_stream`: the cursor carries the hash while a loop pulls each
    /// chunk, and any failure becomes the call's own `Err`.
    fn digestStream(self: *Lowerer, expression: *const ast.Expr, result_type: ir.Type) Error!u32 {
        const method = expression.kind.method;
        const where = try self.spanPair(expression.span, expression.span);
        // A producer called in the argument opens in a scope around the call.
        try self.emit(.{ .op = .scope_enter, .span = where });
        self.cleanup_depth += 1;
        defer self.cleanup_depth -= 1;
        const operands = try self.argumentsWithMode(method.args, method.named, self.facts.call_plans.get(expression.id).?, .snapshot);
        const result = try self.temp(result_type);
        const start = self.here();
        try self.emit(.{ .op = .recovery_begin, .a = result, .span = where });
        try self.emit(.{ .op = .scope_enter, .span = where });
        const cursor = try self.ownStream(operands[0], where, .loop);
        try self.emit(.{ .op = .digest_begin, .a = cursor, .b = operands[1], .c = operands[2], .span = where });
        const next = try self.temp(self.facts.aggregate_stream_next.get(self.slots.items[cursor]).?);
        const top = self.here();
        const step = try self.nextStreamValue(cursor, next, .bytes, where);
        try self.emit(.{ .op = .digest_update, .a = cursor, .b = step.item });
        try self.emit(.{ .op = .jump, .a = top });
        self.body.items[step.end_branch].b = self.here();
        const digest = try self.temp(.digest);
        try self.emit(.{ .op = .digest_end, .a = digest, .b = cursor, .span = where });
        try self.emit(.{ .op = .scope_leave, .span = where });
        try self.emit(.{ .op = .result_ok, .a = result, .b = digest });
        self.body.items[start].b = self.here();
        try self.emit(.{ .op = .recovery_end });
        try self.leaveWithValue(result, where);
        return result;
    }

    fn openStream(self: *Lowerer, stream_value: check.ForStream, where: u32) Error!u32 {
        const cursor = try self.temp(stream_value.cursor);
        try self.emitStreamOpen(stream_value, cursor, where);
        return cursor;
    }

    /// Whether a parameter default is lowered here whose function returns a plain
    /// value.
    fn inPlainDefault(self: *const Lowerer) bool {
        const target = self.active_default_return orelse return false;
        const decl = self.facts.funcs[self.facts.instances.items[target.owner].func].decl;
        return switch (self.facts.table.desc(target.ret)) {
            .result, .typed_result => false,
            else => decl.kind == .pure or (decl.kind == .proc and decl.ret != null),
        };
    }

    fn propagateResult(self: *Lowerer, value: u32, item: ir.Type, origin: u32, at: Span) Error!u32 {
        const dest = if (item == .unit) ir.none else try self.temp(item);
        if (self.active_default_return) |target| {
            const source = self.facts.table.desc(self.slots.items[value]);
            const result = self.facts.table.desc(target.ret);
            if (self.recovery == target.recovery and (source == .result or source == .typed_result) and (result == .result or result == .typed_result)) {
                const failed = try self.temp(.bool);
                try self.emit(.{ .op = .is_result_fail, .a = failed, .b = value });
                const branch = self.here();
                try self.emit(.{ .op = .branch, .a = failed, .b = branch + 1 });
                const failure_type: ir.Type = if (source == .result) find: {
                    for (self.facts.table.view().descs, 0..) |desc, i| {
                        if (desc == .failure) break :find @enumFromInt(i);
                    }
                    try self.diags.add(.{ .code = "zxsh.unsupported", .message = "this failure in a parameter default is not supported by zxsh yet", .span = at, .label = "unsupported" });
                    return error.Reported;
                } else source.typed_result.failure;
                const failure = try self.temp(failure_type);
                try self.emit(.{ .op = .result_error_value, .a = failure, .b = value, .span = origin });
                try self.emit(.{ .op = if (result == .result) .result_fail else .result_error, .a = target.result, .b = failure });
                for (target.cleanup_depth..self.cleanup_depth) |_| try self.emit(.{ .op = .scope_leave, .c = ir.scope_transfer, .span = try self.span(at) });
                try target.exits.append(self.arena, self.here());
                try self.emit(.{ .op = .jump });
                self.body.items[branch].c = self.here();
                if (item != .unit) try self.emit(.{ .op = .result_value, .a = dest, .b = value, .span = origin });
                return dest;
            }
        }
        const in_stream = if (self.instance) |instance| self.facts.funcs[instance.func].decl.kind == .stream else false;
        const typed = self.facts.table.desc(self.slots.items[value]) == .typed_result;
        const returns = self.facts.table.desc(self.current_return);
        const outward: ?ir.Type = if (returns == .result) self.current_return else if (self.current_return == .unit and item != .unit and self.instance != null and self.facts.funcs[self.instance.?.func].decl.kind == .proc) self.facts.outward_unit_result else null;
        const process_to_error = returns == .result and self.facts.table.view().isProcessResult(self.slots.items[value]) and
            self.instance != null and self.facts.funcs[self.instance.?.func].decl.kind == .proc;
        if (typed and !process_to_error and !in_stream and self.recovery == null and outward != null) {
            const failure_type = self.facts.table.desc(self.slots.items[value]).typed_result.failure;
            if (failure_type == .str or self.facts.table.desc(failure_type) == .error_family) {
                const failed = try self.temp(.bool);
                try self.emit(.{ .op = .is_result_fail, .a = failed, .b = value });
                const branch = self.here();
                try self.childPropagation(at, .propagate_failure);
                try self.emit(.{ .op = .branch, .a = failed });
                self.body.items[branch].b = self.here();
                const failure = try self.temp(if (failure_type == .str) failure_type else self.facts.outward_error orelse failure_type);
                try self.emit(.{ .op = .result_error_value, .a = failure, .b = value, .span = origin });
                const converted = try self.temp(outward.?);
                try self.emit(.{ .op = .result_fail, .a = converted, .b = failure });
                const return_item = self.facts.table.desc(outward.?).result;
                if (return_item == .unit) {
                    try self.emit(.{ .op = .result_propagate, .a = converted, .span = origin });
                } else {
                    const unused = try self.temp(return_item);
                    try self.emit(.{ .op = .result_unwrap, .a = unused, .b = converted, .span = origin });
                }
                self.body.items[branch].c = self.here();
                if (item != .unit) try self.emit(.{ .op = .result_value, .a = dest, .b = value, .span = origin });
                return dest;
            }
        }
        const boundary: u32 = if (self.recovery) |recovery| (if (recovery.retry) ir.retry_propagation else 1) else ir.none;
        if (in_stream and typed and self.recovery == null) {
            try self.emit(.{ .op = .stream_propagate, .a = value, .b = dest, .span = try self.spanPair(at, at) });
        } else if (item == .unit) {
            try self.childPropagation(at, .propagate_result);
            try self.emit(.{ .op = .result_propagate, .a = value, .c = if (boundary == ir.retry_propagation) self.recovery.?.result else ir.none, .d = boundary, .span = origin });
        } else {
            try self.childPropagation(at, .propagate_result);
            try self.emit(.{ .op = .result_unwrap, .a = dest, .b = value, .c = if (boundary == ir.retry_propagation) self.recovery.?.result else ir.none, .d = boundary, .span = origin });
        }
        return dest;
    }

    fn emitStreamOpen(self: *Lowerer, stream_value: check.ForStream, cursor: u32, where: u32) Error!void {
        const target = if (stream_value.application) |id|
            if (self.instance) |instance| instance.calls.get(id).? else self.facts.entry_instances.get(id).?
        else
            self.facts.function_instances[stream_value.function];
        const callee = self.facts.instances.items[target];
        const argument_slots = if (callee.params.len == 0) ir.none else blk: {
            const given = try self.argumentsWithMode(stream_value.arguments, stream_value.named, stream_value.plan, .{ .stream = .{ .callee = callee, .span = where } });
            break :blk try self.list(try self.materializeCallArguments(given, callee, where, null));
        };
        try self.emit(.{ .op = .stream_open, .a = cursor, .b = target + 1, .d = argument_slots, .span = where });
        const drop = if (stream_value.drop) |prefix| blk: {
            const saved = try self.temp(.int);
            try self.copyInto(saved, try self.expr(prefix));
            break :blk saved;
        } else null;
        if (stream_value.limit) |limit| {
            const value = try self.expr(limit);
            const count = if (drop) |prefix| blk: {
                const saved = try self.temp(.int);
                try self.copyInto(saved, value);
                try self.discardStreamPrefix(cursor, stream_value.next, prefix, saved, where);
                break :blk saved;
            } else value;
            try self.emit(.{ .op = .stream_limit, .a = cursor, .b = count });
        }
    }

    fn discardStreamPrefix(self: *Lowerer, cursor: u32, next_type: ir.Type, amount: u32, limit: ?u32, where: u32) Error!void {
        const remaining = try self.temp(.int);
        try self.copyInto(remaining, amount);
        const zero = try self.constInt(0);
        const one = try self.constInt(1);
        const next = try self.temp(next_type);
        const positive = try self.temp(.bool);
        const skip = if (limit) |count| blk: {
            try self.emit(.{ .op = .lt, .a = positive, .b = zero, .c = count });
            const branch = self.here();
            try self.emit(.{ .op = .branch, .a = positive, .b = branch + 1 });
            break :blk branch;
        } else null;
        const top = self.here();
        try self.emit(.{ .op = .lt, .a = positive, .b = zero, .c = remaining });
        const exhausted_count = self.here();
        try self.emit(.{ .op = .branch, .a = positive, .b = exhausted_count + 1 });
        try self.emit(.{ .op = .stream_next, .a = next, .b = cursor, .span = where });
        try self.emit(.{ .op = .is_null, .a = positive, .b = next });
        const exhausted_stream = self.here();
        try self.emit(.{ .op = .branch, .a = positive, .c = exhausted_stream + 1 });
        try self.emit(.{ .op = .sub, .a = remaining, .b = remaining, .c = one, .span = where });
        try self.emit(.{ .op = .jump, .a = top });
        if (skip) |branch| self.body.items[branch].c = self.here();
        self.body.items[exhausted_count].c = self.here();
        self.body.items[exhausted_stream].b = self.here();
    }

    fn nextStreamValue(self: *Lowerer, cursor: u32, next: u32, item_type: ir.Type, where: u32) Error!struct { end_branch: u32, item: u32 } {
        try self.emit(.{ .op = .stream_next, .a = next, .b = cursor, .span = where });
        const empty = try self.temp(.bool);
        try self.emit(.{ .op = .is_null, .a = empty, .b = next });
        const branch = self.here();
        try self.emit(.{ .op = .branch, .a = empty, .c = branch + 1 });
        const item = try self.temp(item_type);
        try self.emit(.{ .op = .unwrap, .a = item, .b = next, .span = where });
        return .{ .end_branch = branch, .item = item };
    }

    fn holdsStream(self: *Lowerer, ty: ir.Type) bool {
        return switch (self.facts.table.desc(ty)) {
            .stream => true,
            .result => |item| self.holdsStream(item),
            .typed_result => |result| self.holdsStream(result.item),
            else => false,
        };
    }

    fn collectValue(self: *Lowerer, e: *const ast.Expr, grouped: *const ast.Expr) Error!u32 {
        var iterable = grouped;
        while (iterable.kind == .paren) iterable = iterable.kind.paren;
        const source_type = self.typeOf(iterable);
        var value = try self.expr(iterable);
        var payload = source_type;
        switch (self.facts.table.desc(source_type)) {
            .result => |item| payload = item,
            .typed_result => |result| payload = result.item,
            else => {},
        }
        if (payload != source_type) {
            value = try self.propagateResult(value, payload, try self.spanPair(iterable.span, e.span), iterable.span);
        }
        const result_type = self.typeOf(e);
        switch (self.facts.table.desc(payload)) {
            .set => {
                const items = try self.temp(result_type);
                try self.emit(.{ .op = .set_to_list, .a = items, .b = value });
                return items;
            },
            .stream => {
                const where = try self.span(iterable.span);
                try self.emit(.{ .op = .scope_enter, .span = where });
                self.cleanup_depth += 1;
                defer self.cleanup_depth -= 1;
                value = try self.ownStream(value, where, if (e.kind == .method) .collect else .stage);
                if (e.kind == .take_stream) {
                    const take = e.kind.take_stream;
                    var source = take.source;
                    while (source.kind == .paren) source = source.kind.paren;
                    const prefix = try self.temp(.int);
                    try self.copyInto(prefix, try self.expr(source.kind.shape_pipeline.operator.drop));
                    const limit = try self.temp(.int);
                    try self.copyInto(limit, try self.expr(take.limit));
                    try self.discardStreamPrefix(value, self.facts.aggregate_stream_next.get(payload).?, prefix, limit, where);
                    try self.emit(.{ .op = .stream_limit, .a = value, .b = limit });
                }
                const rows = try self.collectStream(value, self.facts.aggregate_stream_next.get(payload).?, result_type, where);
                try self.leaveWithValue(rows, where);
                return rows;
            },
            else => {
                if (payload == result_type) return value;
                const items = try self.temp(result_type);
                try self.copyInto(items, value);
                return items;
            },
        }
    }

    fn collectStream(self: *Lowerer, cursor: u32, next_type: ir.Type, list_type: ir.Type, where: u32) Error!u32 {
        const rows = try self.temp(list_type);
        try self.emit(.{ .op = .list_new, .a = rows, .b = try self.list(&.{}) });
        const next = try self.temp(next_type);
        const top = self.here();
        const step = try self.nextStreamValue(cursor, next, self.facts.table.item(list_type), where);
        const piece = try self.temp(list_type);
        try self.emit(.{ .op = .list_new, .a = piece, .b = try self.list(&.{step.item}) });
        try self.emit(.{ .op = .list_extend, .a = rows, .b = piece });
        try self.emit(.{ .op = .jump, .a = top });
        self.body.items[step.end_branch].b = self.here();
        return rows;
    }

    const HostStream = struct { cursor: u32, next: ir.Type };

    fn openHostStream(self: *Lowerer, source: *const ast.Expr, where: u32) Error!?HostStream {
        if (!self.countsStream(self.typeOf(source))) return null;
        var call = source;
        while (call.kind == .paren) call = call.kind.paren;
        const fallible = self.facts.table.desc(self.typeOf(source)) == .result;
        const ty = if (fallible) self.facts.table.desc(self.typeOf(source)).result else self.typeOf(source);
        const next = self.facts.aggregate_stream_next.get(ty) orelse return null;
        const stream = if (fallible) try self.hostMethod(call, self.facts.host_calls.get(call.id).?, ty) else try self.expr(source);
        return .{ .cursor = try self.ownStream(stream, where, .stage), .next = next };
    }

    fn openTakenStream(self: *Lowerer, take: anytype, bound: check.BoundStream, where: u32) Error!u32 {
        const host_stream = if (bound.slot == ir.none) try self.openHostStream(take.source, where) else null;
        const source = if (host_stream) |host| host.cursor else if (bound.slot != ir.none) bound.slot else try self.expr(take.source);
        const limit = try self.expr(take.limit);
        const cursor = if (host_stream != null) source else try self.ownStream(source, where, .stage);
        try self.emit(.{ .op = .stream_limit, .a = cursor, .b = limit });
        return cursor;
    }

    /// The cursor the current scope pulls `stream` with.
    fn ownStream(self: *Lowerer, stream: u32, where: u32, reader: ir.StreamReader) Error!u32 {
        const cursor = try self.temp(self.slots.items[stream]);
        try self.emit(.{ .op = .stream_own, .a = cursor, .b = stream, .c = @intFromEnum(reader), .span = where });
        return cursor;
    }

    fn countsStream(self: *Lowerer, ty: ir.Type) bool {
        return switch (self.facts.table.desc(ty)) {
            .stream => true,
            .result => |item| self.facts.table.desc(item) == .stream,
            else => false,
        };
    }

    fn countStreamValue(self: *Lowerer, source: *const ast.Expr, stage_span: Span) Error!u32 {
        const where = try self.span(source.span);
        try self.emit(.{ .op = .scope_enter, .span = where });
        self.cleanup_depth += 1;
        defer self.cleanup_depth -= 1;
        const input = try self.shapeInput(source, self.sourceStream(source), where);
        const total = try self.constInt(0);
        const one = try self.constInt(1);
        const next = try self.temp(input.next.?);
        const stage = try self.beginCount(source, stage_span);
        const top = self.here();
        const step = try self.nextStreamValue(input.slot, next, self.facts.table.desc(self.slots.items[input.slot]).stream, where);
        try self.emit(.{ .op = .add, .a = total, .b = total, .c = one, .span = where });
        try self.emit(.{ .op = .jump, .a = top });
        self.endStage(stage);
        self.body.items[step.end_branch].b = self.here();
        try self.leaveWithValue(total, where);
        return total;
    }

    fn sumCursor(self: *Lowerer, cursor: u32, next_type: ir.Type, where: u32, stage_span: Span) Error!u32 {
        const total = try self.constInt(0);
        const next = try self.temp(next_type);
        const top = self.here();
        const step = try self.nextStreamValue(cursor, next, .int, where);
        try self.emit(.{ .op = .add, .a = total, .b = total, .c = step.item, .span = try self.span(stage_span) });
        try self.emit(.{ .op = .jump, .a = top });
        self.body.items[step.end_branch].b = self.here();
        return total;
    }

    fn listEndpoint(self: *Lowerer, input: u32, result_type: ir.Type, where: u32, last: bool) Error!u32 {
        const count = try self.temp(.int);
        const zero = try self.constInt(0);
        try self.emit(.{ .op = .list_len, .a = count, .b = input });
        const empty = try self.temp(.bool);
        try self.emit(.{ .op = .eq, .a = empty, .b = count, .c = zero });
        const branch = self.here();
        try self.emit(.{ .op = .branch, .a = empty, .c = branch + 1 });
        const item = try self.temp(self.facts.table.desc(result_type).result);
        const index = if (last) blk: {
            const final_index = try self.temp(.int);
            try self.emit(.{ .op = .sub, .a = final_index, .b = count, .c = try self.constInt(1), .span = where });
            break :blk final_index;
        } else zero;
        try self.emit(.{ .op = .list_get, .a = item, .b = input, .c = index, .span = where });
        return self.resultOrEmptyStream(result_type, item, branch);
    }

    fn lastCursor(self: *Lowerer, cursor: u32, next_type: ir.Type, result_type: ir.Type, where: u32) Error!u32 {
        const item_type = self.facts.table.desc(result_type).result;
        const next = try self.temp(next_type);
        const first = try self.nextStreamValue(cursor, next, item_type, where);
        const top = self.here();
        const step = try self.nextStreamValue(cursor, next, item_type, where);
        try self.copyInto(first.item, step.item);
        try self.emit(.{ .op = .jump, .a = top });
        self.body.items[step.end_branch].b = self.here();
        return self.resultOrEmptyStream(result_type, first.item, first.end_branch);
    }

    fn resultOrEmptyStream(self: *Lowerer, result_type: ir.Type, item: u32, empty_branch: u32) Error!u32 {
        const result = try self.temp(result_type);
        try self.emit(.{ .op = .result_ok, .a = result, .b = item });
        const done = self.here();
        try self.emit(.{ .op = .jump });
        self.body.items[empty_branch].b = self.here();
        try self.emit(.{ .op = .empty_stream, .a = result });
        self.body.items[done].a = self.here();
        return result;
    }

    fn extremaCursor(self: *Lowerer, cursor: u32, next_type: ir.Type, result_type: ir.Type, where: u32, maximum: bool) Error!u32 {
        const item_type = self.facts.table.desc(result_type).result;
        const next = try self.temp(next_type);
        const first = try self.nextStreamValue(cursor, next, item_type, where);
        try self.emit(.{ .op = .extrema_choose, .a = first.item, .b = first.item, .c = first.item, .d = @intFromBool(maximum), .span = where });

        const top = self.here();
        const step = try self.nextStreamValue(cursor, next, item_type, where);
        try self.emit(.{ .op = .extrema_choose, .a = first.item, .b = first.item, .c = step.item, .d = @intFromBool(maximum), .span = where });
        try self.emit(.{ .op = .jump, .a = top });

        self.body.items[step.end_branch].b = self.here();
        return self.resultOrEmptyStream(result_type, first.item, first.end_branch);
    }

    fn retryAttemptTrace(self: *Lowerer, result: u32, attempt_no: u32, basis: u32, cap: u32, limit: u32, next_delay: u32, selected: u32, stop: u32, schedule: u32, at: u32) Error!void {
        try self.emit(.{ .op = .retry_attempt, .a = result, .b = try self.list(&.{ attempt_no, basis, cap, limit, next_delay, selected }), .c = stop, .d = schedule, .span = at });
    }

    fn retryDelays(self: *Lowerer, e: *const ast.Expr, delay_list: ?*const ast.Expr, first_expr: ?*const ast.Expr, cap_expr: ?*const ast.Expr, limit_expr: ?*const ast.Expr, body: *const ast.Block) Error!u32 {
        const backoff = first_expr != null;
        const has_delays = backoff or delay_list.?.kind.list.len != 0;
        const delays = if (!backoff and has_delays) try self.expr(delay_list.?) else ir.none;
        const cursor = if (!backoff and has_delays) try self.constInt(0) else ir.none;
        const count = if (!backoff and has_delays) try self.constInt(@intCast(delay_list.?.kind.list.len)) else ir.none;
        var first_slot: u32 = ir.none;
        var cap_slot: u32 = ir.none;
        var limit_slot: u32 = ir.none;
        var next_delay: u32 = ir.none;
        var started: u32 = ir.none;
        var two: u32 = ir.none;
        if (backoff) {
            const first_value = try self.expr(first_expr.?);
            first_slot = try self.temp(.duration);
            try self.copyInto(first_slot, first_value);
            const cap_value = try self.expr(cap_expr.?);
            cap_slot = try self.temp(.duration);
            try self.copyInto(cap_slot, cap_value);
            const limit_value = try self.expr(limit_expr.?);
            limit_slot = try self.temp(.duration);
            try self.copyInto(limit_slot, limit_value);
            next_delay = try self.temp(.duration);
            try self.copyInto(next_delay, first_slot);
            started = try self.temp(.int);
            try self.emit(.{ .op = .time_now, .a = started });
            two = try self.constInt(2);
        }
        const attempt_no = try self.constInt(1);
        const basis = if (backoff) first_slot else try self.constInt(if (has_delays) @as(i64, @intCast(delay_list.?.kind.list.len)) + 1 else 1);
        const result = try self.temp(self.typeOf(e));
        const returning = self.facts.retry_returns.get(e.id);
        if (returning != null) {
            if (self.facts.table.desc(self.typeOf(e)) != .result) {
                try self.diags.add(.{ .code = "zxsh.unsupported", .message = "return from a retry with a typed failure is not supported by zxsh yet", .span = e.span, .label = "unsupported" });
                return error.Reported;
            }
            const empty = try self.temp(.str);
            try self.emit(.{ .op = .const_str, .a = empty, .b = try self.string("") });
            try self.emit(.{ .op = .result_fail, .a = result, .b = empty });
        }
        const return_flag = if (returning != null) try self.temp(.bool) else ir.none;
        if (returning != null) try self.emit(.{ .op = .const_bool, .a = return_flag, .b = 0 });
        const return_value = if (returning) |transfer| if (transfer.optional) |ty| try self.temp(ty) else ir.none else ir.none;
        if (return_value != ir.none) try self.emit(.{ .op = .const_null, .a = return_value });
        var returns: std.ArrayList(u32) = .empty;
        const attempt = self.here();
        try self.emit(.{ .op = .recovery_begin, .a = result, .c = ir.retry_recovery, .d = if (self.immediate_retry == e.id) 1 else ir.none });
        {
            var recovery: Recovery = .{ .result = result, .outer = self.recovery, .retry = true, .return_flag = return_flag, .return_value = return_value, .return_record = if (returning) |transfer| transfer.record else null, .cleanup_depth = self.cleanup_depth };
            const outer = self.recovery;
            self.recovery = &recovery;
            defer self.recovery = outer;
            const value = try self.blockValue(body);
            if (value != ir.none and self.slots.items[value] == self.slots.items[result]) {
                try self.copyInto(result, value);
            } else if (!self.facts.noncompleting_retries.contains(e.id)) try self.emit(.{ .op = .result_ok, .a = result, .b = value });
            returns = recovery.returns;
        }
        self.body.items[attempt].b = self.here();
        for (returns.items) |exit| self.patchTarget(exit, self.here());
        try self.emit(.{ .op = .recovery_end });
        if (returns.items.len != 0) {
            const branch = self.here();
            try self.emit(.{ .op = .branch, .a = return_flag, .b = branch + 1 });
            const value = if (returning.?.record) |record| blk: {
                const boxed = try self.temp(record);
                try self.emit(.{ .op = .unwrap, .a = boxed, .b = return_value, .span = try self.span(e.span) });
                const unboxed = try self.temp(self.current_return);
                try self.emit(.{ .op = .field_get, .a = unboxed, .b = boxed, .c = 0, .span = try self.span(e.span) });
                break :blk unboxed;
            } else ir.none;
            var around = self.recovery;
            while (around) |scope| : (around = scope.outer) if (scope.retry) {
                try self.diags.add(.{ .code = "zxsh.unsupported", .message = "return from a retry in a retry attempt is not supported by zxsh yet", .span = e.span, .label = "unsupported" });
                return error.Reported;
            };
            try self.returnFromScope(value, ir.none, false, e.span);
            self.body.items[branch].c = self.here();
        }
        const where = try self.span(e.span);
        const schedule: u32 = if (backoff) 1 else 0;
        const failed = try self.temp(.bool);
        try self.emit(.{ .op = .is_result_fail, .a = failed, .b = result });
        const failure_branch = self.here();
        try self.emit(.{ .op = .branch, .a = failed, .b = failure_branch + 1 });
        var facet_branch: u32 = ir.none;
        var matched: u32 = ir.none;
        var selection_false_jump: u32 = ir.none;
        if (self.facts.retry_selections.get(e.id)) |selection| {
            matched = try self.temp(.bool);
            try self.emit(.{ .op = .const_bool, .a = matched, .b = 0 });
            var true_jumps: std.ArrayList(u32) = .empty;
            for (selection.variants) |variant| {
                const hit = try self.temp(.bool);
                try self.emit(.{ .op = .is_result_error_variant, .a = hit, .b = result, .c = @intFromEnum(variant.family), .d = variant.variant });
                const br = self.here();
                try self.emit(.{ .op = .branch, .a = hit, .b = br + 1, .c = br + 1 });
                try true_jumps.append(self.arena, br);
            }
            for (selection.facets) |facet| {
                const hit = try self.temp(.bool);
                try self.emitResultFacetTest(result, facet, hit);
                const br = self.here();
                try self.emit(.{ .op = .branch, .a = hit, .b = br + 1, .c = br + 1 });
                try true_jumps.append(self.arena, br);
            }
            selection_false_jump = self.here();
            try self.emit(.{ .op = .jump, .a = selection_false_jump + 1 });
            const true_start = self.here();
            for (true_jumps.items) |br| self.body.items[br].b = true_start;
            try self.emit(.{ .op = .const_bool, .a = matched, .b = 1 });
            facet_branch = self.here();
            try self.emit(.{ .op = .branch, .a = matched, .b = facet_branch + 1 });
        }
        var continues_branch: u32 = ir.none;
        var continues_is_jump = false;
        var empty_delay: u32 = ir.none;
        if (backoff) {
            const now = try self.temp(.int);
            try self.emit(.{ .op = .time_now, .a = now });
            const elapsed_millis = try self.temp(.int);
            try self.emit(.{ .op = .sub, .a = elapsed_millis, .b = now, .c = started, .span = where });
            const elapsed = try self.temp(.duration);
            try self.emit(.{ .op = .time_millis, .a = elapsed, .b = elapsed_millis });
            const ends = try self.temp(.duration);
            try self.emit(.{ .op = .add, .a = ends, .b = elapsed, .c = next_delay, .span = where });
            const fits = try self.temp(.bool);
            try self.emit(.{ .op = .le, .a = fits, .b = ends, .c = limit_slot });
            continues_branch = self.here();
            try self.emit(.{ .op = .branch, .a = fits, .b = continues_branch + 1 });
        } else if (has_delays) {
            const remains = try self.temp(.bool);
            try self.emit(.{ .op = .lt, .a = remains, .b = cursor, .c = count });
            continues_branch = self.here();
            try self.emit(.{ .op = .branch, .a = remains, .b = continues_branch + 1 });
        } else {
            empty_delay = try self.temp(.duration);
            const zero_millis = try self.constInt(0);
            try self.emit(.{ .op = .time_millis, .a = empty_delay, .b = zero_millis });
            continues_branch = self.here();
            try self.emit(.{ .op = .jump, .a = continues_branch + 1 });
            continues_is_jump = true;
        }
        const delay_value = if (backoff) next_delay else if (!has_delays) empty_delay else blk: {
            const delay = try self.temp(.duration);
            try self.emit(.{ .op = .list_get, .a = delay, .b = delays, .c = cursor, .span = where });
            break :blk delay;
        };
        try self.retryAttemptTrace(result, attempt_no, basis, cap_slot, limit_slot, delay_value, matched, 1, schedule, where);
        var stopped_branch: u32 = ir.none;
        if (has_delays) {
            const goes_on = try self.temp(.bool);
            try self.emit(.{ .op = .retry_pause, .a = goes_on, .b = delay_value, .span = where });
            stopped_branch = self.here();
            try self.emit(.{ .op = .branch, .a = goes_on, .b = stopped_branch + 1 });
        }
        if (backoff) {
            const half = try self.temp(.duration);
            try self.emit(.{ .op = .div, .a = half, .b = cap_slot, .c = two, .span = where });
            const above = try self.temp(.bool);
            try self.emit(.{ .op = .gt, .a = above, .b = next_delay, .c = half });
            const cap_branch = self.here();
            try self.emit(.{ .op = .branch, .a = above, .b = cap_branch + 1 });
            try self.copyInto(next_delay, cap_slot);
            const step_done = self.here();
            try self.emit(.{ .op = .jump, .a = step_done + 1 });
            self.body.items[cap_branch].c = self.here();
            const doubled = try self.temp(.duration);
            try self.emit(.{ .op = .mul, .a = doubled, .b = next_delay, .c = two, .span = where });
            try self.copyInto(next_delay, doubled);
            self.body.items[step_done].a = self.here();
        } else if (has_delays) {
            try self.emit(.{ .op = .inc, .a = cursor, .b = cursor, .span = where });
        }
        try self.emit(.{ .op = .inc, .a = attempt_no, .b = attempt_no, .span = where });
        try self.emit(.{ .op = .jump, .a = attempt });
        if (continues_is_jump) self.body.items[continues_branch].a = self.here() else self.body.items[continues_branch].c = self.here();
        try self.retryAttemptTrace(result, attempt_no, basis, cap_slot, limit_slot, ir.none, matched, 2, schedule, where);
        const exhausted_done = self.here();
        try self.emit(.{ .op = .jump, .a = exhausted_done + 1 });
        var nonmatching_done: u32 = ir.none;
        if (facet_branch != ir.none) {
            self.body.items[facet_branch].c = self.here();
            if (selection_false_jump != ir.none) self.body.items[selection_false_jump].a = self.here();
            try self.retryAttemptTrace(result, attempt_no, basis, cap_slot, limit_slot, ir.none, matched, 3, schedule, where);
            nonmatching_done = self.here();
            try self.emit(.{ .op = .jump, .a = nonmatching_done + 1 });
        }
        self.body.items[failure_branch].c = self.here();
        try self.retryAttemptTrace(result, attempt_no, basis, cap_slot, limit_slot, ir.none, ir.none, 0, schedule, where);
        const done = self.here();
        self.body.items[exhausted_done].a = done;
        if (nonmatching_done != ir.none) self.body.items[nonmatching_done].a = done;
        if (stopped_branch != ir.none) self.body.items[stopped_branch].c = done;
        return result;
    }

    fn blockValue(self: *Lowerer, b: *const ast.Block) Error!u32 {
        return self.blockValueWithLabel(b, ir.none, b.span);
    }

    const EnvOverlay = struct { keys: []const u32, values: []const u32, entries: u32 = ir.none, cwd: ?struct { target: u32, span: u32 } = null, tempdir: ?Tempdir = null };

    const Tempdir = struct { at: u32, binding: check.Ref };

    fn envValue(self: *Lowerer, value: u32) Error!u32 {
        switch (self.slots.items[value]) {
            .int, .uint, .bool, .duration => {
                const text = try self.temp(.str);
                try self.emit(.{ .op = .display, .a = text, .b = value });
                return text;
            },
            else => return value,
        }
    }

    fn envOverlay(self: *Lowerer, s: *const ast.Stmt) Error!EnvOverlay {
        const scope = s.kind.env_scope;
        switch (scope.kind) {
            .cwd => return .{ .keys = &.{}, .values = &.{}, .cwd = .{
                .target = try self.expr(scope.overlay.?),
                .span = try self.span(.{ .start = s.span.start, .end = scope.body.span.end }),
            } },
            .tempdir => return .{ .keys = &.{}, .values = &.{}, .tempdir = .{
                .at = if (scope.overlay) |at| try self.expr(at) else ir.none,
                .binding = self.facts.bindings.get(s).?,
            } },
            .env => {},
        }
        var record = scope.overlay.?;
        while (record.kind == .paren) record = record.kind.paren;
        if (self.facts.env_map_entries.get(s)) |list_type| {
            const value = try self.expr(record);
            const entries = try self.temp(list_type);
            try self.emit(.{ .op = .map_entries, .a = entries, .b = value });
            return .{ .keys = &.{}, .values = &.{}, .entries = entries };
        }
        if (record.kind != .record and record.kind != .map) {
            const source = try self.expr(record);
            const shape = self.facts.table.desc(self.slots.items[source]).record;
            const keys = try self.arena.alloc(u32, shape.len);
            const values = try self.arena.alloc(u32, shape.len);
            const at = try self.span(record.span);
            for (shape, keys, values, 0..) |field, *key, *value, i| {
                key.* = try self.constStr(field.name);
                const field_value = try self.temp(field.ty);
                try self.emit(.{ .op = .field_get, .a = field_value, .b = source, .c = @intCast(i), .span = at });
                value.* = try self.envValue(field_value);
            }
            return .{ .keys = keys, .values = values };
        }
        const entries = switch (record.kind) {
            .record => |fields| fields.len,
            .map => |pairs| pairs.len,
            else => unreachable,
        };
        const keys = try self.arena.alloc(u32, entries);
        const values = try self.arena.alloc(u32, entries);
        var count: usize = 0;
        for (0..entries) |index| {
            const key, const field_value = switch (record.kind) {
                .record => |fields| .{ try self.constStr(fields[index].name), fields[index].value },
                .map => |pairs| .{ try self.expr(pairs[index].pair.key), pairs[index].pair.value },
                else => unreachable,
            };
            var value = try self.expr(field_value);
            var ty = self.typeOf(field_value);
            if (self.facts.guarded_env_values.contains(field_value.id)) {
                if (ty == .null) continue;
                const view = self.facts.table.view();
                if (view.isOptional(ty)) {
                    ty = view.present(ty);
                    const payload = try self.temp(ty);
                    try self.emit(.{ .op = .unwrap, .a = payload, .b = value, .span = try self.span(field_value.span) });
                    value = payload;
                }
            }
            keys[count] = key;
            values[count] = try self.envValue(value);
            count += 1;
        }
        return .{ .keys = keys[0..count], .values = values[0..count] };
    }

    const ScopeCapture = struct { result: u32, failed: *std.ArrayList(u32) };

    fn enterEnvOverlay(self: *Lowerer, overlay: EnvOverlay, at: u32, capture: ?ScopeCapture) Error!void {
        const captured: u32 = if (capture != null) 1 else ir.none;
        if (overlay.cwd) |cwd| {
            try self.emit(.{ .op = .cwd_enter, .a = cwd.target, .b = cwd.span, .d = captured, .span = at });
            try self.checkScopeEntry(capture);
        }
        if (overlay.tempdir) |tempdir| {
            const path = try self.temp(.path);
            try self.emit(.{ .op = .tempdir_enter, .a = path, .b = tempdir.at, .d = captured, .span = at });
            try self.checkScopeEntry(capture);
            try self.write(tempdir.binding, path);
        }
        for (overlay.keys, overlay.values) |key, value| {
            try self.emit(.{ .op = .env_enter, .a = value, .b = key, .d = captured, .span = at });
            try self.checkScopeEntry(capture);
        }
        if (overlay.entries != ir.none) {
            const entry_type = self.facts.table.item(self.slots.items[overlay.entries]);
            const shape = self.facts.table.desc(entry_type).record;
            const cursor = try self.temp(.int);
            try self.copyInto(cursor, try self.constInt(0));
            const limit = try self.temp(.int);
            try self.emit(.{ .op = .list_len, .a = limit, .b = overlay.entries });
            const top = self.here();
            const more = try self.compare(.lt, cursor, limit);
            const branch = self.here();
            try self.emit(.{ .op = .branch, .a = more, .b = branch + 1 });
            const entry = try self.temp(entry_type);
            const key = try self.temp(.str);
            const value = try self.temp(shape[1].ty);
            try self.emit(.{ .op = .list_get, .a = entry, .b = overlay.entries, .c = cursor, .span = at });
            try self.emit(.{ .op = .field_get, .a = key, .b = entry, .c = 0, .span = at });
            try self.emit(.{ .op = .field_get, .a = value, .b = entry, .c = 1, .span = at });
            try self.emit(.{ .op = .env_enter, .a = try self.envValue(value), .b = key, .d = captured, .span = at });
            try self.checkScopeEntry(capture);
            try self.emit(.{ .op = .inc, .a = cursor, .b = cursor, .span = at });
            try self.emit(.{ .op = .jump, .a = top });
            self.body.items[branch].c = self.here();
        }
        try self.emit(.{ .op = .context_register, .a = @intFromBool(overlay.cwd != null), .span = at });
    }

    fn checkScopeEntry(self: *Lowerer, capture: ?ScopeCapture) Error!void {
        const target = capture orelse return;
        try self.emit(.{ .op = .scope_entered, .a = target.result });
        const failed = try self.temp(.bool);
        try self.emit(.{ .op = .is_result_fail, .a = failed, .b = target.result });
        const branch = self.here();
        try self.emit(.{ .op = .branch, .a = failed, .c = branch + 1 });
        try target.failed.append(self.arena, branch);
    }

    fn scopeResult(self: *const Lowerer, statement: *const ast.Stmt) ?ir.Type {
        if (self.instance) |instance| if (instance.scope_results.get(statement)) |result| return result;
        return if (statement.kind == .@"with") self.facts.with_results.get(statement) else self.facts.result_env_scopes.get(statement);
    }

    fn withScope(self: *Lowerer, statement: *const ast.Stmt) Error!u32 {
        const scope = statement.kind.@"with";
        const where = try self.span(statement.span);
        try self.emit(.{ .op = .scope_enter, .span = where });
        self.cleanup_depth += 1;
        defer self.cleanup_depth -= 1;
        for (scope.bindings) |*binding| {
            const value = try self.expr(binding.value);
            try self.emit(.{ .op = .resource_enter, .a = value, .span = where });
            if (self.facts.with_bindings.get(binding)) |ref| try self.write(ref, value);
        }
        const result_type = self.scopeResult(statement);
        const result = if (result_type) |ty| try self.temp(ty) else ir.none;
        const completes = self.scopeBodyCompletes(scope.body);
        const tail = if (result_type != null and completes and self.facts.table.desc(result_type.?).result != .unit)
            try self.blockValue(scope.body)
        else body: {
            try self.valueBody(scope.body);
            break :body ir.none;
        };
        if (completes) {
            if (result != ir.none) try self.emit(.{ .op = .result_ok, .a = result, .b = tail });
            try self.emit(.{ .op = .scope_leave, .d = result, .span = where });
        }
        return result;
    }

    fn envScopeResult(self: *Lowerer, s: *const ast.Stmt) Error!u32 {
        const scope = s.kind.env_scope;
        const result_type = self.scopeResult(s).?;
        const result = try self.temp(result_type);
        const overlay = try self.envOverlay(s);
        try self.emit(.{ .op = .scope_enter, .span = try self.span(s.span) });
        var failed: std.ArrayList(u32) = .empty;
        {
            self.cleanup_depth += 1;
            defer self.cleanup_depth -= 1;
            try self.enterEnvOverlay(overlay, try self.spanPair(s.span, s.span), .{ .result = result, .failed = &failed });
            const previous_context = self.context_depth;
            self.context_depth = self.cleanup_depth;
            defer self.context_depth = previous_context;
            const completes = self.scopeBodyCompletes(scope.body);
            const value = if (completes and self.facts.table.desc(result_type).result != .unit)
                try self.blockValue(scope.body)
            else body: {
                try self.valueBody(scope.body);
                break :body ir.none;
            };
            if (completes) {
                try self.emit(.{ .op = .result_ok, .a = result, .b = value });
                try self.emit(.{ .op = .scope_leave, .d = result, .span = try self.span(s.span) });
            }
        }
        const done = self.here();
        try self.emit(.{ .op = .jump });
        for (failed.items) |at| self.body.items[at].b = self.here();
        try self.emit(.{ .op = .scope_leave, .d = result, .span = try self.span(s.span) });
        self.patchTarget(done, self.here());
        return result;
    }

    /// A statement scope's failure location runs through its terminator.
    fn scopeStatementSpan(self: *Lowerer, s: Span) Error!u32 {
        const extended = self.throughTerminator(s);
        return self.spanPair(extended, extended);
    }

    fn throughTerminator(self: *const Lowerer, s: Span) Span {
        var end = s.end;
        const text = self.source.text;
        while (end < text.len and (text[end] == ' ' or text[end] == '\t')) : (end += 1) {}
        if (end < text.len and (text[end] == ';' or text[end] == '\n')) end += 1;
        return .{ .start = s.start, .end = end };
    }

    fn envScopeValue(self: *Lowerer, s: *const ast.Stmt) Error!u32 {
        const scope = s.kind.env_scope;
        const overlay = try self.envOverlay(s);
        try self.emit(.{ .op = .scope_enter, .span = try self.span(s.span) });
        self.cleanup_depth += 1;
        defer self.cleanup_depth -= 1;
        try self.enterEnvOverlay(overlay, try self.spanPair(s.span, s.span), null);
        const previous_context = self.context_depth;
        self.context_depth = self.cleanup_depth;
        defer self.context_depth = previous_context;
        if (!self.scopeBodyCompletes(scope.body)) {
            try self.valueBody(scope.body);
            return self.temp(self.facts.value_env_scopes.get(s).?);
        }
        const value = if (self.facts.value_env_scopes.get(s).? == .unit) unit: {
            try self.valueBody(scope.body);
            const unit = try self.temp(.unit);
            try self.emit(.{ .op = .const_unit, .a = unit });
            break :unit unit;
        } else try self.blockValue(scope.body);
        try self.leaveWithValue(value, try self.span(s.span));
        return value;
    }

    fn scopeBodyCompletes(self: *Lowerer, body: *const ast.Block) bool {
        for (body.stmts) |statement| {
            if (!self.facts.result_env_scopes.contains(statement) and statementReturns(statement)) return false;
        }
        return true;
    }

    fn blockValueWithLabel(self: *Lowerer, b: *const ast.Block, label: u32, at: Span) Error!u32 {
        try self.emit(.{ .op = .scope_enter, .d = label, .span = try self.span(at) });
        self.cleanup_depth += 1;
        defer self.cleanup_depth -= 1;
        var value: u32 = ir.none;
        // Whether the block ends after a statement, as XSH sees it, and not with
        // a value.
        try self.markEnd(b, .value);
        const ends = !self.givesValue(b);
        if (b.stmts.len != 0) {
            // `input |> call()` is a call, and its block none of XSH's.
            const call = b.stmts[0].kind == .let and b.stmts[0].kind.let.pipeline_input;
            for (b.stmts[0 .. b.stmts.len - 1]) |s| {
                self.inner_stmt = call;
                try self.stmt(s);
            }
            const tail = b.stmts[b.stmts.len - 1];
            const first = self.here();
            if (self.facts.value_ifs.contains(tail)) value = try self.ifValue(tail) else if (self.facts.with_results.contains(tail)) {
                value = try self.withScope(tail);
            } else if (self.facts.result_env_scopes.contains(tail)) {
                value = try self.envScopeResult(tail);
            } else if (self.facts.value_env_scopes.contains(tail)) {
                value = try self.envScopeValue(tail);
            } else if (self.facts.result_match_value_forms.get(tail)) |expression| {
                value = try self.expr(expression);
            } else if (tail.kind != .expr or self.eagerResultTail(tail.kind.expr)) {
                try self.stmt(tail);
            } else value = try self.statementValue(tail.kind.expr);
            if (!call) if (first < self.here()) {
                self.body.items[first].checkpoint = true;
            } else try self.lookForStop();
            // The error of `run.status` is its value, and doesn't leave the block.
            if (ends and tail.kind == .expr and takesStatus(tail.kind.expr)) try self.lookForStop();
        }
        if (value != ir.none) {
            const snapshot = try self.temp(self.slots.items[value]);
            try self.copyInto(snapshot, value);
            value = snapshot;
        }
        try self.emit(.{ .op = .scope_leave, .b = ir.scope_value, .d = value, .checkpoint = ends, .span = try self.span(b.span) });
        return value;
    }

    fn lowerResultValueArm(self: *Lowerer, arm: ast.ResultValueArm, binding: ?u32, subject: u32, dst: u32, at: Span) Error!void {
        if (binding) |slot| {
            if (arm.pattern == .ok and self.slots.items[slot] == .unit) {
                try self.emit(.{ .op = .const_unit, .a = slot });
            } else {
                const op: ir.Op = if (arm.pattern == .ok) .result_value else .result_error_value;
                try self.emit(.{ .op = op, .a = slot, .b = subject, .span = try self.spanPair(arm.span, arm.span) });
            }
        }
        if (self.facts.diverging_match_arms.contains(arm.value.id) or check.divergingArm(arm.value)) return self.block(arm.value.kind.block);
        const value = try self.expr(arm.value);
        try self.copyIfValue(dst, value, at);
    }

    fn textPatternOperands(self: *Lowerer, alternative: check.TextPatternAlternative) Error!u32 {
        const first: u32 = @intCast(self.strings.items.len);
        try self.strings.appendSlice(self.arena, alternative.syntax.segments);
        const tags = try self.arena.alloc(u8, alternative.kinds.len);
        for (alternative.kinds, tags) |kind, *tag| tag.* = @backingInt(kind);
        const tag_string = try self.string(tags);
        var encoded: std.ArrayList(u32) = .empty;
        try encoded.appendSlice(self.arena, &.{ first, tag_string });
        for (alternative.fields, alternative.syntax.holes) |field, hole| {
            try encoded.append(self.arena, field);
            try encoded.append(self.arena, if (field == ir.none) ir.none else try self.string(self.source.slice(hole.name)));
        }
        return self.list(encoded.items);
    }

    /// Write one initialized Bool and (if needed) an optional capture
    /// record, retaining the first successful alternative's result.
    fn textPatternCondition(self: *Lowerer, value: u32, plan: check.TextPatternPlan, condition: u32) Error!?u32 {
        const capture = if (plan.optional_record) |ty| try self.temp(ty) else null;
        var success: std.ArrayList(u32) = .empty;
        for (plan.alternatives, 0..) |alternative, index| {
            const operands = try self.textPatternOperands(alternative);
            if (capture) |slot| {
                try self.emit(.{ .op = .text_pattern_capture, .a = slot, .b = value, .c = operands });
                try self.emit(.{ .op = .is_null, .a = condition, .b = slot });
                try self.emit(.{ .op = .not, .a = condition, .b = condition });
            } else {
                try self.emit(.{ .op = .text_pattern_test, .a = condition, .b = value, .c = operands });
            }
            if (index + 1 < plan.alternatives.len) {
                const branch = self.here();
                try success.append(self.arena, branch);
                try self.emit(.{ .op = .branch, .a = condition, .c = branch + 1 });
            }
        }
        for (success.items) |branch| self.body.items[branch].b = self.here();
        return capture;
    }

    fn bindTextPattern(self: *Lowerer, plan: check.TextPatternPlan, optional: u32, at: Span) Error!void {
        const ty = self.facts.table.view().present(plan.optional_record.?);
        const record = try self.temp(ty);
        const location = try self.span(at);
        try self.emit(.{ .op = .unwrap, .a = record, .b = optional, .span = location });
        for (self.facts.table.desc(ty).record, plan.bindings, 0..) |field, ref, index| {
            const value = try self.temp(field.ty);
            try self.emit(.{ .op = .field_get, .a = value, .b = record, .c = @intCast(index), .span = location });
            try self.write(ref, value);
        }
    }

    fn structuralPatternCondition(self: *Lowerer, value: u32, pattern: ast.StructuralPattern, condition: u32, selected: ?u32) Error!void {
        switch (pattern) {
            .list => |items| try self.listPatternCondition(value, items, condition),
            .record => |record| try self.recordPatternCondition(value, record.fields, condition),
            .text => unreachable, // Checked text plans follow the typed capture path.
            .alternation => |alternation| {
                try self.emit(.{ .op = .const_bool, .a = condition, .b = 0 });
                var successes: std.ArrayList(u32) = .empty;
                if (selected) |slot| try self.copyInto(slot, try self.constInt(-1));
                for (alternation.patterns, 0..) |alternative, index| {
                    const alt_condition = try self.temp(.bool);
                    try self.structuralPatternCondition(value, alternative, alt_condition, null);
                    const branch_at = self.here();
                    try self.emit(.{ .op = .branch, .a = alt_condition, .b = branch_at + 1, .c = 0 });
                    if (selected) |slot| try self.copyInto(slot, try self.constInt(@intCast(index)));
                    try self.emit(.{ .op = .const_bool, .a = condition, .b = 1 });
                    const done = self.here();
                    try self.emit(.{ .op = .jump });
                    try successes.append(self.arena, done);
                    self.body.items[branch_at].c = self.here();
                }
                for (successes.items) |done| self.patchTarget(done, self.here());
            },
        }
    }

    fn patternTestSpan(entry: ast.ListPattern.Element) ?Span {
        return switch (entry) {
            .literals => |literals| literals[0].span,
            .result => |nested| nested.constructor.span,
            .typed => |typed| typed.span,
            .list => |nested| nested.span,
            .record => |record| record.span,
            .binding, .discard => null,
        };
    }

    fn readPatternField(self: *Lowerer, value: u32, field: ast.ListPattern.RecordPattern.Field) Error!u32 {
        const ty = self.slots.items[value];
        const view = self.facts.table.view();
        const index = view.field(ty, field.name).?;
        const result = try self.temp(view.desc(ty).record[index].ty);
        try self.emit(.{ .op = .field_get, .a = result, .b = value, .c = index, .span = try self.span(field.span) });
        return result;
    }

    fn elementPatternCondition(self: *Lowerer, value: u32, entry: ast.ListPattern.Element, condition: u32) Error!void {
        switch (entry) {
            .literals => |literals| {
                var hits: std.ArrayList(u32) = .empty;
                for (literals, 1..) |literal, count| {
                    try self.emit(.{ .op = .eq, .a = condition, .b = value, .c = try self.expr(literal) });
                    if (count == literals.len) break;
                    const hit = self.here();
                    try hits.append(self.arena, hit);
                    try self.emit(.{ .op = .branch, .a = condition, .c = hit + 1 });
                }
                for (hits.items) |hit| self.body.items[hit].b = self.here();
            },
            .result => |nested| {
                try self.emit(.{ .op = .is_result_fail, .a = condition, .b = value });
                if (nested.constructor.side == .ok) try self.emit(.{ .op = .not, .a = condition, .b = condition });
            },
            .typed => |typed| try self.emit(.{ .op = .is_type, .a = condition, .b = value, .c = @intFromEnum(self.facts.list_type_patterns.get(typed.ty).?) }),
            .list => |nested| try self.listPatternCondition(value, nested, condition),
            .record => |record| {
                if (self.slots.items[value] == .any) {
                    // The checker admits only fieldless dynamic record
                    // patterns. Use the verified ordinary Any tag test,
                    // not a structural conversion or field extraction.
                    std.debug.assert(record.fields.len == 0);
                    try self.emit(.{ .op = .is_type, .a = condition, .b = value, .c = @intFromEnum(ir.Type.erased_record) });
                    return;
                }
                try self.emit(.{ .op = .const_bool, .a = condition, .b = 1 });
                var misses: std.ArrayList(u32) = .empty;
                for (record.fields) |field| {
                    if (patternTestSpan(field.element) == null) continue;
                    const branch = self.here();
                    try misses.append(self.arena, branch);
                    try self.emit(.{ .op = .branch, .a = condition, .b = branch + 1 });
                    try self.elementPatternCondition(try self.readPatternField(value, field), field.element, condition);
                }
                for (misses.items) |branch| self.body.items[branch].c = self.here();
            },
            .binding, .discard => unreachable,
        }
    }

    fn checkedDynamicList(self: *Lowerer, value: u32, at: Span) Error!u32 {
        const list_slot = try self.temp(self.shapeListType(.any));
        try self.emit(.{ .op = .any_require, .a = list_slot, .b = value, .c = @intFromEnum(ir.SchemaCheck.require), .span = try self.spanPair(at, at) });
        return list_slot;
    }

    fn listPatternCondition(self: *Lowerer, value: u32, pattern: ast.ListPattern, condition: u32) Error!void {
        if (self.slots.items[value] == .any) {
            // A scalar/map/record can never reach list extraction. Any list is
            // a List[Any], so the existing checked conversion is safe here.
            try self.emit(.{ .op = .is_type, .a = condition, .b = value, .c = @intFromEnum(self.shapeListType(.any)) });
            const matched = self.here();
            try self.emit(.{ .op = .branch, .a = condition, .b = matched + 1 });
            try self.listPatternCondition(try self.checkedDynamicList(value, pattern.span), pattern, condition);
            self.body.items[matched].c = self.here();
            return;
        }
        const length = try self.temp(.int);
        try self.emit(.{ .op = .list_len, .a = length, .b = value });
        const size = try self.constInt(@intCast(pattern.elements.len));
        try self.emit(.{ .op = if (pattern.rest) .ge else .eq, .a = condition, .b = length, .c = size });
        var misses: std.ArrayList(u32) = .empty;
        const element_type = self.facts.table.item(self.slots.items[value]);
        for (pattern.elements, 0..) |entry, index| {
            const at = patternTestSpan(entry) orelse continue;
            const branch = self.here();
            try misses.append(self.arena, branch);
            try self.emit(.{ .op = .branch, .a = condition, .b = branch + 1 });
            const element = try self.temp(element_type);
            try self.emit(.{ .op = .list_index, .a = element, .b = value, .c = try self.constInt(@intCast(index)), .span = try self.span(at) });
            try self.elementPatternCondition(element, entry, condition);
        }
        for (misses.items) |branch| self.body.items[branch].c = self.here();
    }

    fn bindListPattern(self: *Lowerer, value: u32, items: ast.ListPattern, bindings: []const check.Ref) Error!void {
        var next: usize = 0;
        try self.bindListPatternFrom(value, items, bindings, &next);
        std.debug.assert(next == bindings.len);
    }

    fn patternBindingSpan(entry: ast.ListPattern.Element) ?Span {
        return switch (entry) {
            .binding => |name| name,
            .result => |nested| nested.binding,
            .typed => |typed| typed.binding,
            .list => |nested| nested.span,
            .record => |record| record.span,
            .literals, .discard => null,
        };
    }

    fn bindPatternElement(self: *Lowerer, value: u32, entry: ast.ListPattern.Element, bindings: []const check.Ref, next: *usize) Error!void {
        switch (entry) {
            .list => |nested| try self.bindListPatternFrom(value, nested, bindings, next),
            .record => |record| {
                for (record.fields) |field| {
                    if (patternBindingSpan(field.element) == null) continue;
                    try self.bindPatternElement(try self.readPatternField(value, field), field.element, bindings, next);
                }
                if (record.alias != null) {
                    try self.write(bindings[next.*], value);
                    next.* += 1;
                }
            },
            .typed => |typed| {
                if (typed.binding != null) {
                    const narrowed = try self.temp(self.facts.list_type_patterns.get(typed.ty).?);
                    // The tag was tested before entering this matched branch.
                    try self.emit(.{ .op = .any_require, .a = narrowed, .b = value, .span = try self.spanPair(typed.span, typed.span) });
                    try self.write(bindings[next.*], narrowed);
                    next.* += 1;
                }
            },
            .binding, .result => {
                const ref = bindings[next.*];
                const captured = if (entry == .result) blk: {
                    const ty = switch (ref) {
                        .local => |slot| self.slots.items[slot],
                        .global => |global| self.facts.globals.items[global],
                        else => unreachable,
                    };
                    const payload = try self.temp(ty);
                    if (ty == .unit) {
                        try self.emit(.{ .op = .const_unit, .a = payload });
                    } else {
                        const success = entry.result.constructor.side == .ok;
                        const location = entry.result.constructor.span;
                        try self.emit(.{ .op = if (success) .result_value else .result_error_value, .a = payload, .b = value, .span = try self.spanPair(location, location) });
                    }
                    break :blk payload;
                } else value;
                try self.write(ref, captured);
                next.* += 1;
            },
            .literals, .discard => unreachable,
        }
    }

    fn bindListPatternFrom(self: *Lowerer, original: u32, items: ast.ListPattern, bindings: []const check.Ref, next: *usize) Error!void {
        // An alias retains the original subject type; dynamic Any must not be
        // published as a List[Any] merely because its pattern was matched.
        const value = if (self.slots.items[original] == .any and next.* < bindings.len) try self.checkedDynamicList(original, items.span) else original;
        if (next.* == bindings.len) return;
        const subject_type = self.slots.items[value];
        for (items.elements, 0..) |entry, index| {
            const name = patternBindingSpan(entry) orelse continue;
            const item = try self.temp(self.facts.table.item(subject_type));
            try self.emit(.{ .op = .list_index, .a = item, .b = value, .c = try self.constInt(@intCast(index)), .span = try self.span(name) });
            try self.bindPatternElement(item, entry, bindings, next);
        }
        if (items.tail != null) {
            const source = if (self.facts.table.desc(subject_type) == .nonempty) blk: {
                const plain = try self.temp(self.shapeListType(self.facts.table.item(subject_type)));
                try self.copyInto(plain, value);
                break :blk plain;
            } else value;
            const tail = try self.temp(self.slots.items[source]);
            try self.emit(.{ .op = .list_tail, .a = tail, .b = source, .c = @intCast(items.elements.len) });
            try self.write(bindings[next.*], tail);
            next.* += 1;
        }
        if (items.alias != null) {
            try self.write(bindings[next.*], original);
            next.* += 1;
        }
    }

    /// Bind only the first completely matched alternative. All paths publish
    /// the same typed slots, in the order that this alternative captured them.
    fn bindListAlternatives(self: *Lowerer, subject: u32, alternatives: []const ast.StructuralPattern, plans: []const []const check.Ref, selected: u32, match_span: Span) Error!void {
        var done: std.ArrayList(u32) = .empty;
        for (alternatives, plans, 0..) |alternative, plan, index| {
            const matches = try self.temp(.bool);
            try self.emit(.{ .op = .eq, .a = matches, .b = selected, .c = try self.constInt(@intCast(index)) });
            const at = self.here();
            try self.emit(.{ .op = .branch, .a = matches, .b = at + 1 });
            try self.bindListPattern(subject, alternative.list, plan);
            try done.append(self.arena, self.here());
            try self.emit(.{ .op = .jump });
            self.body.items[at].c = self.here();
        }
        // Normal lowering always has a successful tested ordinal here. Do
        // not publish the final alternative if that invariant is violated.
        try self.emit(.{ .op = .match_no_arm, .span = try self.span(match_span) });
        for (done.items) |at| self.patchTarget(at, self.here());
    }

    fn recordPatternCondition(self: *Lowerer, value: u32, fields: []const ast.ErrorFieldLiteral, condition: u32) Error!void {
        const ty = self.slots.items[value];
        const view = self.facts.table.view();
        const skips = try self.arena.alloc(u32, fields.len - 1);
        for (fields, 0..) |pattern, index| {
            const field_index = view.field(ty, pattern.name).?;
            const field = try self.temp(view.desc(ty).record[field_index].ty);
            try self.emit(.{ .op = .field_get, .a = field, .b = value, .c = field_index, .span = try self.span(pattern.span) });
            try self.emit(.{ .op = .eq, .a = condition, .b = field, .c = try self.expr(pattern.value) });
            if (index < skips.len) {
                skips[index] = self.here();
                try self.emit(.{ .op = .branch, .a = condition, .b = self.here() + 1 });
            }
        }
        for (skips) |at| self.body.items[at].c = self.here();
    }

    fn ifLet(self: *Lowerer, stmt_node: *const ast.Stmt, dst: ?u32, tail_ifs: ?[]const TailIf) Error!void {
        const pattern = stmt_node.kind.if_let;
        const value = try self.expr(pattern.value);
        const subject_type = self.facts.plain_result_subjects.get(pattern.value.id) orelse self.typeOf(pattern.value);
        const subject = self.facts.table.desc(subject_type);
        const kind: ast.IfPattern = if (pattern.continuation and pattern.pattern == .present and (subject == .result or subject == .typed_result))
            .ok
        else
            pattern.pattern;
        const tag = self.facts.if_enum_variants.get(stmt_node);
        if (kind == .present and subject_type == .null) {
            if (pattern.otherwise) |other| {
                if (dst) |slot| try self.lowerIfValueArm(slot, .{ .block = other }, tail_ifs) else try self.block(other);
            } else if (tail_ifs) |chain| try self.returnTailIf(chain);
            return;
        }
        const condition = try self.temp(.bool);
        var text_capture: ?u32 = null;
        const text_plan = self.facts.if_text_patterns.get(stmt_node);
        switch (kind) {
            .list => |items| try self.listPatternCondition(value, items, condition),
            .error_variant => {
                const plan = self.facts.if_error_variants.get(stmt_node).?;
                try self.emit(.{ .op = .is_result_error_variant, .a = condition, .b = value, .c = @intFromEnum(plan.family), .d = plan.variant });
            },
            .ok, .err => try self.emit(.{ .op = .is_result_fail, .a = condition, .b = value }),
            .present => if (tag) |index|
                try self.emit(.{ .op = .enum_is, .a = condition, .b = value, .c = index })
            else
                try self.emit(.{ .op = .is_null, .a = condition, .b = value }),
            .text => text_capture = try self.textPatternCondition(value, text_plan.?, condition),
        }
        const branch = self.here();
        try self.emit(.{ .op = .branch, .a = condition });
        const matched = self.here();
        if (text_capture) |slot| try self.bindTextPattern(text_plan.?, slot, kind.text.span);
        if (kind == .list) try self.bindListPattern(value, kind.list, self.facts.list_pattern_bindings.get(stmt_node).?);
        if (kind == .error_variant) {
            const plan = self.facts.if_error_variants.get(stmt_node).?;
            const failure = try self.temp(plan.family);
            try self.emit(.{ .op = .result_error_value, .a = failure, .b = value, .span = try self.span(pattern.value.span) });
            try self.bindErrorFields(plan.fields, failure, plan.variant);
        }
        const capture = self.facts.bindings.get(stmt_node);
        const alias = self.facts.pattern_aliases.get(stmt_node);
        if (capture != null or alias != null or pattern.fields != null) {
            const item = switch (kind) {
                .error_variant, .list => unreachable,
                .ok => blk: {
                    const ty = if (subject == .result) subject.result else subject.typed_result.item;
                    const extracted = if (self.facts.table.desc(ty) == .stream) capture.?.local else try self.temp(ty);
                    if (ty == .unit) try self.emit(.{ .op = .const_unit, .a = extracted }) else try self.emit(.{ .op = .result_value, .a = extracted, .b = value, .span = try self.span(pattern.value.span) });
                    break :blk extracted;
                },
                .err => blk: {
                    const binding_type = switch (capture.?) {
                        .local => |slot| self.slots.items[slot],
                        .global => |index| self.facts.globals.items[index],
                        else => unreachable,
                    };
                    const item = try self.temp(binding_type);
                    try self.emit(.{ .op = .result_error_value, .a = item, .b = value, .span = try self.span(pattern.value.span) });
                    break :blk item;
                },
                .present => blk: {
                    const view = self.facts.table.view();
                    if (!view.isOptional(subject_type)) break :blk value;
                    const item_type = view.present(subject_type);
                    const item = try self.temp(item_type);
                    try self.emit(.{ .op = .unwrap, .a = item, .b = value, .span = try self.span(pattern.value.span) });
                    break :blk item;
                },
                .text => value,
            };
            if (capture) |ref| try self.write(ref, item);
            if (alias) |ref| try self.write(ref, item);
            if (pattern.fields) |fields| try self.bindRecord(fields, item);
        }
        if (dst) |slot| try self.lowerIfValueArm(slot, .{ .block = pattern.then }, tail_ifs) else try self.block(pattern.then);
        const skip: ?u32 = if (tail_ifs == null and !blockTransfers(pattern.then)) blk: {
            const at = self.here();
            try self.emit(.{ .op = .jump });
            break :blk at;
        } else null;
        const fallback = self.here();
        if (self.facts.guard_failure_bindings.get(stmt_node)) |ref| {
            const binding_type = switch (ref) {
                .local => |slot| self.slots.items[slot],
                .global => |index| self.facts.globals.items[index],
                else => unreachable,
            };
            const item = try self.temp(binding_type);
            try self.emit(.{ .op = .result_error_value, .a = item, .b = value, .span = try self.span(pattern.otherwise.?.parameters[0]) });
            try self.write(ref, item);
        }
        if (pattern.otherwise) |other| {
            if (dst) |slot| try self.lowerIfValueArm(slot, .{ .block = other }, tail_ifs) else try self.block(other);
        } else if (tail_ifs) |chain| try self.returnTailIf(chain);
        const matches_true = tag != null or kind == .text or kind == .err or kind == .error_variant or kind == .list;
        self.body.items[branch].b = if (matches_true) matched else fallback;
        self.body.items[branch].c = if (matches_true) fallback else matched;
        if (skip) |at| self.patchTarget(at, self.here());
    }

    fn ifValue(self: *Lowerer, s: *const ast.Stmt) Error!u32 {
        return self.ifValueIn(s, null);
    }

    /// Whether the checker typed `s` as a value `if`; an `else if` whose
    /// branches all leave is lowered as a statement.
    fn isValueIf(self: *const Lowerer, s: *const ast.Stmt) bool {
        if (self.instance) |instance| if (instance.value_ifs.contains(s)) return true;
        return self.facts.value_ifs.contains(s);
    }

    /// Lowers a value `if`. With `tail`, the `if` is in a function's tail and
    /// each branch returns its value from inside its own scope, as Rust XSH
    /// does, so an `Err` leaves that scope with an error and runs its
    /// `errdefer` actions.
    fn ifValueIn(self: *Lowerer, s: *const ast.Stmt, tail: ?TailIfs) Error!u32 {
        const ty = if (self.instance) |instance| instance.value_ifs.get(s) orelse self.facts.value_ifs.get(s).? else self.facts.value_ifs.get(s).?;
        std.debug.assert(!self.facts.table.isOpen(ty));
        const dst = if (s.kind != .if_let and irType(ty) == .unit) ir.none else try self.temp(irType(ty));
        const chain: ?[]const TailIf = if (tail) |enclosing| try std.mem.concat(self.arena, TailIf, &.{ enclosing.outer, &.{.{ .slot = dst, .span = enclosing.span }} }) else null;
        if (s.kind == .if_let) {
            try self.ifLet(s, dst, chain);
            return dst;
        }
        const i = s.kind.@"if";
        if (self.foldedNullGuard(i.cond)) |value| {
            try self.lowerIfValueArm(dst, if (value) .{ .block = i.then } else i.otherwise.?, chain);
            return dst;
        }
        const cond = try self.controlCondition(i.cond, s.span);
        const branch = self.here();
        try self.emit(.{ .op = .branch, .a = cond });
        self.body.items[branch].b = self.here();
        const skip = if (chain != null or blockTransfers(i.then)) blk: {
            try self.lowerIfValueArm(dst, .{ .block = i.then }, chain);
            break :blk null;
        } else blk: {
            try self.copyIfValue(dst, try self.blockValue(i.then), i.then.span);
            const at = self.here();
            try self.emit(.{ .op = .jump });
            break :blk at;
        };
        self.body.items[branch].c = self.here();
        try self.lowerIfValueArm(dst, i.otherwise.?, chain);
        if (skip) |at| self.patchTarget(at, self.here());
        return dst;
    }

    /// Lowers a non-transferring branch block of a tail `if` whose result
    /// slots are `chain`, ending in a return from inside the block's scope.
    fn tailIfBlock(self: *Lowerer, b: *const ast.Block, chain: []const TailIf) Error!void {
        try self.emit(.{ .op = .scope_enter, .span = try self.span(b.span) });
        self.cleanup_depth += 1;
        defer self.cleanup_depth -= 1;
        var value: u32 = ir.none;
        if (b.stmts.len != 0) {
            for (b.stmts[0 .. b.stmts.len - 1]) |s| try self.stmt(s);
            const tail = b.stmts[b.stmts.len - 1];
            if (self.facts.value_ifs.contains(tail)) {
                _ = try self.ifValueIn(tail, .{ .outer = chain, .span = b.span });
                return;
            }
            if (self.facts.with_results.contains(tail)) {
                value = try self.withScope(tail);
            } else if (self.facts.result_env_scopes.contains(tail)) {
                value = try self.envScopeResult(tail);
            } else if (self.facts.value_env_scopes.contains(tail)) {
                value = try self.envScopeValue(tail);
            } else if (self.facts.result_match_value_forms.get(tail)) |expression| {
                value = try self.expr(expression);
            } else if (tail.kind != .expr or self.eagerResultTail(tail.kind.expr)) {
                try self.stmt(tail);
            } else {
                value = try self.statementValue(tail.kind.expr);
            }
        }
        try self.copyIfValue(chain[chain.len - 1].slot, value, b.span);
        try self.returnTailIf(chain);
    }

    /// Converts the innermost tail `if` result outward through `chain` and
    /// returns it, as the function's tail would after the `if`s complete.
    fn returnTailIf(self: *Lowerer, chain: []const TailIf) Error!void {
        var index = chain.len - 1;
        while (index != 0) : (index -= 1) try self.copyIfValue(chain[index - 1].slot, chain[index].slot, chain[index].span);
        var slot = chain[0].slot;
        if (!self.canReturnAs(slot, self.current_return)) {
            const result = try self.temp(self.current_return);
            try self.emit(.{ .op = .result_ok, .a = result, .b = slot });
            slot = result;
        }
        try self.emit(.{ .op = .ret, .a = slot, .b = if (self.owesUnit(self.current_return)) ir.body_end else 0 });
    }

    fn collectStreamValue(self: *Lowerer, e: *const ast.Expr, iterable: *const ast.Expr) Error!u32 {
        const saved = self.trace_terminal;
        self.trace_terminal = .{ .input = iterable, .span = e.span, .kind = .collect };
        defer self.trace_terminal = saved;
        if (self.childRecorder() != null and iterable.kind == .parallel_pipeline and
            self.typeOf(e) == self.typeOf(iterable) and self.facts.table.desc(self.typeOf(e)) == .list)
        {
            // List materialization has already produced the result. Preserve
            // its written terminal's real completion boundary only for the
            // child receipt; the ordinary path eliminates that identity.
            const value = try self.expr(iterable);
            const collect = try self.beginStage(.collect, try self.span(e.span), value);
            try self.emit(.{ .op = .jump, .a = self.here() + 1 });
            self.endStage(collect);
            return value;
        }
        if (self.facts.value_collections.contains(e.id)) return self.collectValue(e, iterable);
        if (!self.facts.collected_streams.contains(e.id) and !self.facts.bound_stream_collections.contains(e.id)) return self.expr(iterable);
        const where = try self.span(if (iterable.kind == .take_stream) iterable.kind.take_stream.source.span else iterable.span);
        try self.emit(.{ .op = .scope_enter, .span = where });
        self.cleanup_depth += 1;
        defer self.cleanup_depth -= 1;
        const stream: check.BoundStream = if (self.facts.collected_streams.get(e.id)) |direct| .{
            .slot = try self.openStream(direct, where),
            .cursor = direct.cursor,
            .next = direct.next,
        } else bound: {
            const bound = self.facts.bound_stream_collections.get(e.id).?;
            break :bound .{ .slot = try self.ownStream(bound.slot, try self.span(e.span), if (e.kind == .method) .collect else .stage), .cursor = bound.cursor, .next = bound.next };
        };
        const rows = try self.collectStream(stream.slot, stream.next, self.typeOf(e), where);
        try self.leaveWithValue(rows, where);
        return rows;
    }

    fn integerParseMode(self: *const Lowerer, e: *const ast.Expr) u32 {
        if (self.facts.positive_uint_parses.contains(e.id)) return ir.parse_positive;
        return if (self.facts.decimal_int_parses.contains(e.id)) ir.parse_decimal else ir.none;
    }

    fn canReturnAs(self: *const Lowerer, slot: u32, ret: ir.Type) bool {
        return slot != ir.none and self.facts.table.assignable(self.slots.items[slot], ret);
    }

    fn scalarMatch(self: *Lowerer, expression: *const ast.Expr) Error!u32 {
        const match = expression.kind.scalar_match;
        const result = self.typeOf(expression);
        const dst = if (result == .unit) ir.none else try self.temp(result);
        const matched = try self.expr(match.subject);
        const erased_result = self.facts.erased_result_matches.get(expression.id);
        const checked_result = if (erased_result) |plan| blk: {
            const slot = try self.temp(plan.checked);
            try self.emit(.{ .op = .any_require, .a = slot, .b = matched, .span = try self.spanPair(match.subject.span, match.subject.span) });
            break :blk slot;
        } else null;
        const rejected_result = if (checked_result) |result_slot| blk: {
            const failed = try self.temp(.bool);
            try self.emit(.{ .op = .is_result_fail, .a = failed, .b = result_slot });
            break :blk failed;
        } else null;
        const skips = try self.arena.alloc(u32, match.arms.len);
        var emitted_skips: usize = 0;
        for (match.arms, 0..) |*arm, index| {
            const variant = self.facts.scalar_match_variants.get(arm);
            const facets = self.facts.scalar_error_facets.get(arm);
            const failure_facet = self.facts.scalar_failure_facets.contains(arm);
            const dynamic_enum = self.facts.scalar_dynamic_enums.get(arm);
            const dynamic_type = self.facts.scalar_type_patterns.get(arm);
            var erased_skip: ?u32 = null;
            const constructed = if (arm.constructor != null) blk: {
                const source = if (erased_result) |plan| value: {
                    const test_at = self.here();
                    try self.emit(.{ .op = .branch, .a = rejected_result.?, .b = test_at + 1, .c = test_at + 2 });
                    erased_skip = self.here();
                    try self.emit(.{ .op = .jump });
                    const narrowed = try self.temp(plan.narrowed);
                    try self.emit(.{ .op = .result_value, .a = narrowed, .b = checked_result.?, .span = try self.spanPair(match.subject.span, match.subject.span) });
                    break :value narrowed;
                } else matched;
                break :blk try self.constructorArm(arm, source, erased_result != null or dst == ir.none or index + 1 < match.arms.len);
            } else null;
            var record_branch: ?u32 = null;
            var field_branch: ?u32 = null;
            const subject = if (arm.open_field) |field| blk: {
                const where = try self.spanPair(field, match.subject.span);
                const is_record = try self.temp(.bool);
                try self.emit(.{ .op = .is_type, .a = is_record, .b = matched, .c = @intFromEnum(ir.Type.erased_record) });
                record_branch = self.here();
                try self.emit(.{ .op = .branch, .a = is_record, .b = self.here() + 1 });
                const record = try self.temp(.erased_record);
                try self.emit(.{ .op = .any_require, .a = record, .b = matched, .span = where });
                const lookup = try self.temp(self.facts.open_field_result.?);
                const name = try self.constStr(self.source.slice(field));
                try self.emit(.{ .op = .record_get, .a = lookup, .b = record, .c = name, .span = where });
                const missing = try self.temp(.bool);
                try self.emit(.{ .op = .is_result_fail, .a = missing, .b = lookup });
                field_branch = self.here();
                try self.emit(.{ .op = .branch, .a = missing, .c = self.here() + 1 });
                const item = try self.temp(.any);
                try self.emit(.{ .op = .result_value, .a = item, .b = lookup, .span = where });
                break :blk item;
            } else if (constructed) |value| value.subject else matched;
            const subject_type = self.slots.items[subject];
            const narrowed_subject = if (dynamic_enum) |ty| try self.temp(ty) else subject;
            const needs_test = !arm.wildcard and (arm.pattern != null or variant != null or facets != null or failure_facet) and (arm.constructor != null or dynamic_enum != null or dst == ir.none or index + 1 < match.arms.len);
            const schema_match = if (self.facts.scalar_type_schema_tests.get(arm)) |result_type| try self.temp(result_type) else null;
            const text_plan = self.facts.scalar_text_patterns.get(arm);
            var text_capture: ?u32 = null;
            const list_plans = self.facts.scalar_list_alternatives.get(arm);
            const selected_alternative: ?u32 = if (list_plans) |plans| if (plans[0].len != 0) try self.temp(.int) else null else null;
            const branch: ?u32 = if (schema_match) |checked| test_schema: {
                const subject_failure = switch (self.facts.table.desc(subject_type)) {
                    .failure, .error_family => true,
                    else => false,
                };
                const source = if (subject_type == .any or subject_type == .erased_record or subject_failure) subject else blk: {
                    const erased = try self.temp(.any);
                    try self.copyInto(erased, subject);
                    break :blk erased;
                };
                try self.emit(.{ .op = .any_require, .a = checked, .b = source, .c = @intFromEnum(ir.SchemaCheck.type_pattern), .span = try self.spanPair(arm.type_pattern.?.span, match.subject.span) });
                const failed = try self.temp(.bool);
                try self.emit(.{ .op = .is_result_fail, .a = failed, .b = checked });
                const test_at = self.here();
                try self.emit(.{ .op = .branch, .a = failed, .b = test_at + 1, .c = test_at + 2 });
                const skip = self.here();
                try self.emit(.{ .op = .jump });
                break :test_schema skip;
            } else if (dynamic_type) |ty| test_type: {
                if (dst != ir.none and index + 1 == match.arms.len and self.facts.table.view().isUnion(subject_type)) break :test_type null;
                const matches = try self.temp(.bool);
                try self.emit(.{ .op = .is_type, .a = matches, .b = subject, .c = @intFromEnum(ty) });
                const test_at = self.here();
                try self.emit(.{ .op = .branch, .a = matches, .b = test_at + 2, .c = test_at + 1 });
                const skip = self.here();
                try self.emit(.{ .op = .jump });
                break :test_type skip;
            } else if (text_plan) |plan| text: {
                const matches = try self.temp(.bool);
                text_capture = try self.textPatternCondition(subject, plan, matches);
                const at = self.here();
                try self.emit(.{ .op = .branch, .a = matches, .b = at + 2, .c = at + 1 });
                const skip = self.here();
                try self.emit(.{ .op = .jump });
                break :text skip;
            } else if (arm.structural_pattern != null) structural: {
                // Even an exhaustive length partition must guard extraction
                // by a complete match, particularly the final alternative.
                const matches = try self.temp(.bool);
                try self.structuralPatternCondition(subject, arm.structural_pattern.?, matches, selected_alternative);
                const at = self.here();
                try self.emit(.{ .op = .branch, .a = matches, .b = at + 2, .c = at + 1 });
                const skip = self.here();
                try self.emit(.{ .op = .jump });
                break :structural skip;
            } else if (needs_test) test_patterns: {
                const tests = try self.arena.alloc(u32, if (failure_facet) 1 else if (facets) |items| items.len else arm.alternatives.len + 1);
                for (tests, 0..) |*test_at, pattern_index| {
                    if (failure_facet) {
                        const matches = try self.temp(.bool);
                        try self.emitResultFacetTest(subject, self.source.slice(arm.facet.?), matches);
                        test_at.* = self.here();
                        try self.emit(.{ .op = .branch, .a = matches, .c = test_at.* + 1 });
                        continue;
                    }
                    const pattern = if (variant != null or facets != null) null else if (pattern_index == 0) arm.pattern.? else arm.alternatives[pattern_index - 1];
                    const error_variant = if (facets) |items| items[pattern_index] else if (pattern) |value| self.facts.scalar_error_variants.get(value) else null;
                    const ordinal = variant orelse (if (pattern) |value| self.facts.scalar_pattern_variants.get(value) else null) orelse error_variant;
                    var shape = pattern;
                    while (shape != null and shape.?.kind == .paren) shape = shape.?.kind.paren;
                    if (pattern) |value| if (self.facts.scalar_failure_variants.get(value)) |tag| {
                        const matches = try self.temp(.bool);
                        try self.emit(.{ .op = .is_result_error_variant, .a = matches, .b = subject, .c = @intFromEnum(tag.family), .d = tag.variant });
                        test_at.* = self.here();
                        try self.emit(.{ .op = .branch, .a = matches, .c = test_at.* + 1 });
                        continue;
                    };
                    if (self.facts.scalar_error_fields.get(arm)) |fields| if (fields.literals.len != 0) {
                        const failures = try self.arena.alloc(u32, fields.literals.len + 1);
                        var count: usize = 0;
                        const tag_matches = try self.temp(.bool);
                        try self.emit(.{ .op = .is_error_variant, .a = tag_matches, .b = subject, .c = fields.variant });
                        failures[count] = self.here();
                        count += 1;
                        try self.emit(.{ .op = .branch, .a = tag_matches, .b = self.here() + 1 });
                        const family = self.facts.table.desc(subject_type).error_family;
                        for (arm.error_literals, fields.literals) |literal, field_index| {
                            const field = try self.temp(family.variants[fields.variant].fields[field_index].ty);
                            try self.emit(.{ .op = .error_field, .a = field, .b = subject, .c = field_index, .d = fields.variant });
                            const equal = try self.compare(.eq, field, try self.expr(literal.value));
                            failures[count] = self.here();
                            count += 1;
                            try self.emit(.{ .op = .branch, .a = equal, .b = self.here() + 1 });
                        }
                        test_at.* = self.here();
                        try self.emit(.{ .op = .jump });
                        for (failures[0..count]) |failed| self.body.items[failed].c = self.here();
                        continue;
                    };
                    const payload = if (shape) |value| value.patternArguments() else null;
                    if (ordinal != null and (dynamic_enum != null or payload != null)) {
                        const args: []const *ast.Expr = if (payload) |fields| fields.args else &.{};
                        var checks = args.len + 2;
                        for (args) |arg| if (arg.kind == .list) {
                            checks += arg.kind.list.len;
                        };
                        const failures = try self.arena.alloc(u32, checks);
                        var failure_count: usize = 0;
                        if (dynamic_enum) |ty| {
                            const family_matches = try self.temp(.bool);
                            try self.emit(.{ .op = .is_type, .a = family_matches, .b = subject, .c = @intFromEnum(ty) });
                            failures[failure_count] = self.here();
                            failure_count += 1;
                            try self.emit(.{ .op = .branch, .a = family_matches, .b = self.here() + 1 });
                            try self.emit(.{ .op = .any_require, .a = narrowed_subject, .b = subject, .span = try self.spanPair(match.subject.span, match.subject.span) });
                        }
                        const tag_matches = try self.temp(.bool);
                        try self.emit(.{ .op = .enum_is, .a = tag_matches, .b = narrowed_subject, .c = ordinal.? });
                        failures[failure_count] = self.here();
                        failure_count += 1;
                        try self.emit(.{ .op = .branch, .a = tag_matches, .b = self.here() + 1 });
                        const enumeration = self.facts.table.desc(dynamic_enum orelse subject_type).enumeration;
                        for (args, 0..) |arg, field_index| {
                            if (arg.kind == .name) continue;
                            const field = try self.temp(enumeration.payloads.?[ordinal.?][field_index]);
                            try self.emit(.{ .op = .enum_field, .a = field, .b = narrowed_subject, .c = ordinal.?, .d = @intCast(field_index) });
                            if (arg.kind == .list) {
                                const length = try self.temp(.int);
                                try self.emit(.{ .op = .list_len, .a = length, .b = field });
                                const sized = try self.compare(.eq, length, try self.constInt(@intCast(arg.kind.list.len)));
                                failures[failure_count] = self.here();
                                failure_count += 1;
                                try self.emit(.{ .op = .branch, .a = sized, .b = self.here() + 1 });
                                for (arg.kind.list, 0..) |entry, position| {
                                    if (entry.kind == .name) continue;
                                    const element = try self.temp(self.facts.table.item(self.slots.items[field]));
                                    try self.emit(.{ .op = .list_get, .a = element, .b = field, .c = try self.constInt(@intCast(position)), .span = try self.span(entry.span) });
                                    const matches = try self.compare(.eq, element, try self.expr(entry));
                                    failures[failure_count] = self.here();
                                    failure_count += 1;
                                    try self.emit(.{ .op = .branch, .a = matches, .b = self.here() + 1 });
                                }
                                continue;
                            }
                            const equal = try self.compare(.eq, field, try self.expr(arg));
                            failures[failure_count] = self.here();
                            failure_count += 1;
                            try self.emit(.{ .op = .branch, .a = equal, .b = self.here() + 1 });
                        }
                        test_at.* = self.here();
                        try self.emit(.{ .op = .jump });
                        for (failures[0..failure_count]) |failed| self.body.items[failed].c = self.here();
                        continue;
                    }
                    const matches = if (ordinal) |tag| blk: {
                        const result_slot = try self.temp(.bool);
                        try self.emit(.{ .op = if (error_variant != null) .is_error_variant else .enum_is, .a = result_slot, .b = subject, .c = tag });
                        break :blk result_slot;
                    } else try self.compare(.eq, subject, try self.expr(pattern.?));
                    test_at.* = self.here();
                    try self.emit(.{ .op = .branch, .a = matches, .c = test_at.* + 1 });
                }
                const skip = self.here();
                try self.emit(.{ .op = .jump });
                for (tests) |test_at| {
                    if (self.body.items[test_at].op == .jump) self.patchTarget(test_at, self.here()) else self.body.items[test_at].b = self.here();
                }
                break :test_patterns skip;
            } else null;
            if (text_capture) |slot| try self.bindTextPattern(text_plan.?, slot, arm.structural_pattern.?.spanValue());
            if (list_plans) |plans| {
                if (selected_alternative) |selected|
                    try self.bindListAlternatives(subject, arm.structural_pattern.?.alternation.patterns, plans, selected, expression.span);
            } else if (self.facts.scalar_list_bindings.get(arm)) |bindings| {
                const pattern = switch (arm.structural_pattern.?) {
                    .list => |items| items,
                    .alternation => |alternation| alternation.patterns[0].list,
                    .record, .text => unreachable,
                };
                try self.bindListPattern(subject, pattern, bindings);
            }
            if (self.facts.scalar_match_bindings.get(arm)) |ref| {
                const bound = if (dynamic_type) |ty| narrowed: {
                    const slot = try self.temp(ty);
                    if (self.facts.table.view().isUnion(subject_type)) {
                        try self.emit(.{ .op = .unwrap, .a = slot, .b = subject, .span = try self.span(arm.type_pattern.?.span) });
                    } else if (self.facts.table.desc(subject_type) == .failure and self.facts.table.desc(ty) == .error_family) {
                        try self.emit(.{ .op = .result_error_value, .a = slot, .b = subject, .span = try self.spanPair(arm.type_pattern.?.span, match.subject.span) });
                    } else if (schema_match) |checked| {
                        try self.emit(.{ .op = .result_value, .a = slot, .b = checked, .span = try self.spanPair(arm.type_pattern.?.span, match.subject.span) });
                    } else {
                        try self.emit(.{ .op = .any_require, .a = slot, .b = subject, .span = try self.spanPair(arm.type_pattern.?.span, match.subject.span) });
                    }
                    break :narrowed slot;
                } else subject;
                try self.write(ref, bound);
            }
            if (self.facts.scalar_match_aliases.get(arm)) |ref| try self.write(ref, subject);
            if (self.facts.scalar_error_fields.get(arm)) |fields| {
                if (arm.alternatives.len == 0) {
                    try self.bindFailureFields(arm.pattern.?, fields, subject, match.subject.span);
                } else {
                    const exits = try self.arena.alloc(u32, arm.alternatives.len);
                    for (0..arm.alternatives.len + 1) |i| {
                        const pattern = if (i == 0) arm.pattern.? else arm.alternatives[i - 1];
                        const alternative = self.facts.scalar_error_alternative_fields.get(pattern).?;
                        const next: ?u32 = if (i < arm.alternatives.len) blk: {
                            const matches = try self.temp(.bool);
                            try self.emit(if (self.facts.scalar_failure_variants.get(pattern)) |tag|
                                .{ .op = .is_result_error_variant, .a = matches, .b = subject, .c = @intFromEnum(tag.family), .d = tag.variant }
                            else
                                .{ .op = .is_error_variant, .a = matches, .b = subject, .c = alternative.variant });
                            const branch_at = self.here();
                            try self.emit(.{ .op = .branch, .a = matches, .b = branch_at + 1 });
                            break :blk branch_at;
                        } else null;
                        try self.bindFailureFields(pattern, alternative, subject, match.subject.span);
                        if (next) |branch_at| {
                            exits[i] = self.here();
                            try self.emit(.{ .op = .jump });
                            self.body.items[branch_at].c = self.here();
                        }
                    }
                    for (exits) |exit_at| self.patchTarget(exit_at, self.here());
                }
            }
            if (self.facts.scalar_pattern_bindings.get(arm)) |bindings| {
                const enumeration = self.facts.table.desc(dynamic_enum orelse subject_type).enumeration;
                if (arm.alternatives.len != 0) {
                    const exits = try self.arena.alloc(u32, arm.alternatives.len);
                    for (0..arm.alternatives.len + 1) |i| {
                        const pattern = if (i == 0) arm.pattern.? else arm.alternatives[i - 1];
                        const alt_ordinal = self.facts.scalar_pattern_variants.get(pattern).?;
                        const alt_bindings = self.facts.scalar_pattern_alternative_bindings.get(pattern) orelse &.{};
                        const next: ?u32 = if (i < arm.alternatives.len) blk: {
                            const matches = try self.temp(.bool);
                            try self.emit(.{ .op = .enum_is, .a = matches, .b = narrowed_subject, .c = alt_ordinal });
                            const branch_at = self.here();
                            try self.emit(.{ .op = .branch, .a = matches, .b = branch_at + 1 });
                            break :blk branch_at;
                        } else null;
                        for (alt_bindings) |binding| {
                            const field = try self.temp(enumeration.payloads.?[alt_ordinal][binding.field]);
                            try self.emit(.{ .op = .enum_field, .a = field, .b = narrowed_subject, .c = alt_ordinal, .d = binding.field });
                            if (binding.element) |position| {
                                const element = try self.temp(self.facts.table.item(self.slots.items[field]));
                                try self.emit(.{ .op = .list_get, .a = element, .b = field, .c = try self.constInt(position), .span = try self.span(arm.pattern.?.span) });
                                try self.write(binding.ref, element);
                            } else try self.write(binding.ref, field);
                        }
                        if (next) |branch_at| {
                            exits[i] = self.here();
                            try self.emit(.{ .op = .jump });
                            self.body.items[branch_at].c = self.here();
                        }
                    }
                    for (exits) |exit_at| self.patchTarget(exit_at, self.here());
                } else {
                    const ordinal = self.facts.scalar_pattern_variants.get(arm.pattern.?).?;
                    for (bindings) |binding| {
                        const field = try self.temp(enumeration.payloads.?[ordinal][binding.field]);
                        try self.emit(.{ .op = .enum_field, .a = field, .b = narrowed_subject, .c = ordinal, .d = binding.field });
                        if (binding.element) |position| {
                            const element = try self.temp(self.facts.table.item(self.slots.items[field]));
                            try self.emit(.{ .op = .list_get, .a = element, .b = field, .c = try self.constInt(position), .span = try self.span(arm.pattern.?.span) });
                            try self.write(binding.ref, element);
                        } else try self.write(binding.ref, field);
                    }
                }
            }
            const guard_branch: ?u32 = if (arm.guard) |guard| blk: {
                const cond = try self.expr(guard);
                const at = self.here();
                try self.emit(.{ .op = .branch, .a = cond, .b = at + 1 });
                break :blk at;
            } else null;
            if (arm.value.kind == .block and (self.facts.types[arm.value.id] == .poison or blockReturns(arm.value.kind.block) or check.leaves(arm.value.kind.block))) {
                try self.block(arm.value.kind.block);
            } else {
                if (dst == ir.none) {
                    try self.statementExpr(arm.value);
                } else {
                    var value = try self.expr(arm.value);
                    if (value == ir.none and self.facts.table.assignable(.unit, result)) {
                        value = try self.temp(.any);
                        try self.emit(.{ .op = .const_unit, .a = value });
                    }
                    try self.copyIfValue(dst, value, expression.span);
                }
                if (branch != null or guard_branch != null or constructed != null or (index + 1 < match.arms.len)) {
                    skips[emitted_skips] = self.here();
                    emitted_skips += 1;
                    try self.emit(.{ .op = .jump });
                }
            }
            if (branch) |at| self.patchTarget(at, self.here());
            if (erased_skip) |at| self.patchTarget(at, self.here());
            if (record_branch) |at| self.body.items[at].c = self.here();
            if (field_branch) |at| self.body.items[at].b = self.here();
            if (guard_branch) |at| self.body.items[at].c = self.here();
            if (constructed) |value| {
                if (value.side_branch) |at| {
                    if (arm.constructor.?.side == .ok) self.body.items[at].b = self.here() else self.body.items[at].c = self.here();
                }
                if (value.variant_branch) |at| self.body.items[at].c = self.here();
            }
        }
        if (dst == ir.none) {
            var sides: [2]bool = @splat(false);
            const catches_all = for (match.arms) |*arm| {
                if (arm.guard == null and (arm.wildcard or (arm.pattern == null and arm.structural_pattern == null and arm.facet == null and arm.type_pattern == null and self.facts.scalar_match_variants.get(arm) == null))) {
                    const constructor = arm.constructor orelse break true;
                    sides[@intFromEnum(constructor.side)] = true;
                }
            } else erased_result == null and sides[0] and sides[1];
            if (!catches_all) try self.emit(.{ .op = .match_no_arm, .span = try self.span(expression.span) });
        } else if (match.arms.len != 0 and match.arms[match.arms.len - 1].structural_pattern != null) {
            // Successful branches jump over this terminal. A false final
            // pattern cannot read an uninitialized result or bind its fields.
            try self.emit(.{ .op = .match_no_arm, .span = try self.span(expression.span) });
        }
        for (skips[0..emitted_skips]) |skip| self.patchTarget(skip, self.here());
        return dst;
    }

    const ConstructorArm = struct { subject: u32, side_branch: ?u32, variant_branch: ?u32 };

    fn constructorArm(self: *Lowerer, arm: *const ast.ScalarMatchArm, result: u32, tested: bool) Error!ConstructorArm {
        const side = arm.constructor.?.side;
        const side_branch: ?u32 = if (tested) blk: {
            const failed = try self.temp(.bool);
            try self.emit(.{ .op = .is_result_fail, .a = failed, .b = result });
            const at = self.here();
            try self.emit(.{ .op = .branch, .a = failed });
            if (side == .ok) self.body.items[at].c = self.here() else self.body.items[at].b = self.here();
            break :blk at;
        } else null;
        const plan = self.facts.constructor_arms.get(arm).?;
        const payload_type = irType(plan.ty);
        const variant_branch: ?u32 = if (arm.facet != null or plan.tested_variant) blk: {
            const selected = try self.temp(.bool);
            if (arm.facet) |name| {
                try self.emitResultFacetTest(result, self.source.slice(name), selected);
            } else try self.emit(.{ .op = .is_result_error_variant, .a = selected, .b = result, .c = @intFromEnum(payload_type), .d = self.facts.scalar_error_variants.get(arm.pattern.?).? });
            const at = self.here();
            try self.emit(.{ .op = .branch, .a = selected, .b = at + 1 });
            break :blk at;
        } else null;
        const payload = try self.temp(payload_type);
        if (side == .ok and payload_type == .unit) {
            try self.emit(.{ .op = .const_unit, .a = payload });
        } else {
            const where = try self.spanPair(arm.constructor.?.span, arm.constructor.?.span);
            try self.emit(.{ .op = if (side == .ok) .result_value else .result_error_value, .a = payload, .b = result, .span = where });
        }
        return .{ .subject = payload, .side_branch = side_branch, .variant_branch = variant_branch };
    }

    fn statementValue(self: *Lowerer, e: *const ast.Expr) Error!u32 {
        const previous = self.statement_run;
        self.statement_run = e.id;
        defer self.statement_run = previous;
        const previous_tail = self.tail_run;
        self.tail_run = e.id;
        defer self.tail_run = previous_tail;
        return self.expr(e);
    }

    fn statusRunTry(e: *const ast.Expr) ?*const ast.Expr {
        if (e.kind != .@"try") return null;
        var inner = e.kind.@"try";
        while (inner.kind == .paren) inner = inner.kind.paren;
        if (inner.kind != .run_capture or inner.kind.run_capture.form != .status) return null;
        return inner;
    }

    fn statementExpr(self: *Lowerer, e: *const ast.Expr) Error!void {
        if (e.kind == .block) return self.block(e.kind.block);
        if (statusRunTry(e)) |inner| {
            if (inner.kind.run_capture.tail.len != 0) {
                // The `?` of a pipeline in parentheses has no effect in Rust XSH.
                _ = try self.runCapture(inner, inner.kind.run_capture, inner == e.kind.@"try");
                return;
            }
            if (self.deferred_try == e.id) {
                _ = try self.expr(e.kind.@"try");
                return;
            }
            try self.emitRunCommand(inner.kind.run_capture.command, try self.span(e.span), inner == e.kind.@"try");
            return;
        }
        if (e.kind == .error_context) {
            const scope = e.kind.error_context;
            return self.blockWithLabel(scope.body, try self.expr(scope.label), e.span);
        }
        const value = try self.expr(e);
        if (self.facts.table.desc(self.typeOf(e)) == .result or self.facts.table.desc(self.typeOf(e)) == .typed_result) {
            const origin = try self.span(e.span);
            _ = if (self.deferred_try == e.id) try self.span(e.span) else try self.spanStatementEnd(e.span);
            if (self.recovery != null and !self.recovery.?.retry) {
                try self.emit(.{ .op = .result_propagate, .a = value, .d = 1, .span = origin });
            } else {
                try self.emit(.{ .op = .result_propagate, .a = value, .span = origin });
            }
        }
    }

    fn lowerIfValueArm(self: *Lowerer, dst: u32, arm: ast.Else, tail: ?[]const TailIf) Error!void {
        switch (arm) {
            .block => |b| if (blockTransfers(b)) {
                try self.block(b);
            } else if (tail) |chain| {
                try self.tailIfBlock(b, chain);
            } else {
                try self.copyIfValue(dst, try self.blockValue(b), b.span);
            },
            .@"if" => |nested| if (!self.isValueIf(nested)) {
                try self.nestedStmt(nested);
            } else if (tail) |chain| {
                _ = try self.ifValueIn(nested, .{ .outer = chain, .span = nested.span });
            } else try self.copyIfValue(dst, try self.ifValue(nested), nested.span),
        }
    }

    fn copyIfValue(self: *Lowerer, dst: u32, original: u32, at: Span) Error!void {
        if (dst == ir.none) return;
        const dest_type = self.slots.items[dst];
        const view = self.facts.table.view();
        if (original != ir.none and view.isOptional(dest_type) and view.recordWidthFits(self.slots.items[original], view.present(dest_type))) {
            try self.emit(.{ .op = .record_view, .a = dst, .b = original });
            return;
        }
        const source = if (original != ir.none and self.facts.table.view().recordUintConvertible(self.slots.items[original], dest_type))
            try self.convertRecordUint(original, dest_type, at, "value violates UInt constraint in Record")
        else
            original;
        const item: ?ir.Type = switch (view.desc(dest_type)) {
            .result => |payload| payload,
            .typed_result => |result| result.item,
            else => null,
        };
        if (item) |payload| {
            var value = source;
            const source_type = if (value == ir.none) .unit else self.slots.items[value];
            if (value != ir.none and source_type != payload and view.recordUintConvertible(source_type, payload)) {
                value = try self.convertRecordUint(value, payload, at, "value violates UInt constraint in Record");
            }
            const value_type = if (value == ir.none) .unit else self.slots.items[value];
            if (!view.assignable(value_type, dest_type) and view.assignable(value_type, payload)) {
                if (payload == .unit) {
                    value = ir.none;
                } else if (value_type == .unit) {
                    value = try self.temp(.any);
                    try self.emit(.{ .op = .const_unit, .a = value });
                }
                try self.emit(.{ .op = .result_ok, .a = dst, .b = value });
                return;
            }
        }
        try self.copyInto(dst, try self.guardUint(source, dest_type, at));
    }

    fn mapValidationMode(self: *Lowerer) ir.MapKeyCheck {
        if (self.recovery != null) return .recovery;
        if (self.active_default_return != null) return .fatal;
        const ret = self.facts.table.desc(self.current_return);
        if (ret == .result) return .result;
        const instance = self.instance orelse return .fatal;
        const owner = self.facts.funcs[instance.func];
        if (owner.decl.kind == .proc and owner.decl.ret != null and ret != .typed_result and self.parallel_captures == null) {
            if (owner.declared) |effects| if (effects.contains(.@"error")) return .proc_error;
        }
        return .fatal_call;
    }
    fn membershipNeedle(self: *Lowerer, needle: u32, container: *const ast.Expr, at: Span) Error!u32 {
        if (self.slots.items[needle] != .int) return needle;
        const desc = self.facts.table.desc(self.typeOf(container));
        if (desc != .map or desc.map.key != .uint) return needle;
        return self.validateMapKey(needle, at);
    }

    fn emptyMembership(self: *Lowerer, op: ast.BinaryOp) Error!u32 {
        const result = try self.temp(.bool);
        try self.emit(.{ .op = .const_bool, .a = result, .b = @intFromBool(op == .not_in) });
        return result;
    }

    fn compare(self: *Lowerer, op: ast.BinaryOp, lhs: u32, rhs: u32) Error!u32 {
        const slot = try self.temp(.bool);
        if (op.isMembership()) {
            try self.emit(.{ .op = .contains, .a = slot, .b = lhs, .c = rhs });
            if (op == .in) return slot;
            const negated = try self.temp(.bool);
            try self.emit(.{ .op = .not, .a = negated, .b = slot });
            return negated;
        }
        // A test against `null` asks whether the other side is null.
        const lhs_null = self.slots.items[lhs] == .null;
        if (lhs_null or self.slots.items[rhs] == .null) {
            try self.emit(.{ .op = .is_null, .a = slot, .b = if (lhs_null) rhs else lhs });
            if (op == .eq) return slot;
            const negated = try self.temp(.bool);
            try self.emit(.{ .op = .not, .a = negated, .b = slot });
            return negated;
        }
        const ir_op: ir.Op = switch (op) {
            .eq => .eq,
            .ne => .ne,
            .lt => .lt,
            .le => .le,
            .gt => .gt,
            .ge => .ge,
            else => unreachable,
        };
        try self.emit(.{ .op = ir_op, .a = slot, .b = lhs, .c = rhs });
        return slot;
    }

    fn lowerFallback(self: *Lowerer, e: *const ast.Expr, lhs_expr: *const ast.Expr, rhs_expr: *const ast.Expr) Error!u32 {
        const source_type = self.typeOf(lhs_expr);
        if (source_type == self.typeOf(e) or (source_type == .uint and self.typeOf(e) == .int)) return self.expr(lhs_expr);
        if (source_type == .null) {
            _ = try self.expr(lhs_expr);
            return self.expr(rhs_expr);
        }
        const transfer = rhs_expr.kind == .block and rhs_expr.kind.block.fallback_handler;
        const dst = if (transfer and self.typeOf(e) == .unit) ir.none else try self.temp(self.typeOf(e));
        const lhs = try self.expr(lhs_expr);
        const missing = try self.temp(.bool);
        const source = self.facts.table.desc(source_type);
        const is_result = source == .result or source == .typed_result;
        try self.emit(.{ .op = if (is_result) .is_result_fail else .is_null, .a = missing, .b = lhs });
        const branch = self.here();
        try self.emit(.{ .op = .branch, .a = missing });
        self.body.items[branch].b = self.here();
        const skip = if (transfer) blk: {
            try self.block(rhs_expr.kind.block);
            break :blk null;
        } else blk: {
            if (self.facts.fallback_bindings.get(rhs_expr.id)) |ref| {
                const ty = switch (ref) {
                    .local => |slot| self.slots.items[slot],
                    .global => |index| self.facts.globals.items[index],
                    else => unreachable,
                };
                const failure = try self.temp(ty);
                try self.emit(.{ .op = .result_error_value, .a = failure, .b = lhs, .span = try self.span(lhs_expr.span) });
                try self.write(ref, failure);
            }
            if (self.facts.exiting_fallbacks.contains(rhs_expr.id)) {
                try self.block(rhs_expr.kind.block);
                break :blk null;
            }
            if (self.facts.types[rhs_expr.id] == .poison) {
                try self.block(rhs_expr.kind.block);
                break :blk null;
            }
            const fallback = try self.expr(rhs_expr);
            if (self.slots.items[dst] == .uint and self.slots.items[fallback] == .int) {
                const message = try self.string("value violates UInt constraint in UInt");
                try self.emit(.{ .op = .require_uint, .a = dst, .b = fallback, .c = message + 2, .span = try self.span(e.span) });
            } else try self.copyInto(dst, fallback);
            const jump = self.here();
            try self.emit(.{ .op = .jump });
            break :blk jump;
        };
        self.body.items[branch].c = self.here();
        if (dst == ir.none) return dst;
        const payload = self.facts.table.view().fallbackPayload(source_type).?;
        const held = if (payload == self.slots.items[dst]) dst else try self.temp(payload);
        if (is_result and payload == .unit) {
            try self.emit(.{ .op = .const_unit, .a = held });
        } else {
            const origin = if (is_result) try self.spanPair(lhs_expr.span, lhs_expr.span) else try self.span(lhs_expr.span);
            try self.emit(.{ .op = if (is_result) .result_value else .unwrap, .a = held, .b = lhs, .span = origin });
        }
        if (held != dst) try self.copyInto(dst, held);
        if (skip) |jump| self.patchTarget(jump, self.here());
        return dst;
    }

    fn binary(self: *Lowerer, e: *const ast.Expr, b: anytype) Error!u32 {
        if (b.op.isBoolean()) {
            const dst = try self.temp(.bool);
            const lhs = try self.expr(b.lhs);
            try self.copyInto(dst, lhs);
            const branch = self.here();
            try self.emit(.{ .op = .branch, .a = lhs });
            const rhs_start = self.here();
            const rhs = try self.expr(b.rhs);
            try self.copyInto(dst, rhs);
            const end = self.here();
            if (b.op == .@"and") {
                self.body.items[branch].b = rhs_start;
                self.body.items[branch].c = end;
            } else {
                self.body.items[branch].b = end;
                self.body.items[branch].c = rhs_start;
            }
            return dst;
        }
        if (b.op == .fallback) return self.lowerFallback(e, b.lhs, b.rhs);
        const existing_slots = self.slots.items.len;
        const left = try self.dataExpr(b.lhs);
        if (e.isEmptyListMembership()) return self.emptyMembership(b.op);
        const t = self.typeOf(e);
        const set_result = self.facts.table.view().desc(t) == .set;
        var lhs = if (b.op.isMembership() or set_result) blk: {
            const snapshot = try self.temp(self.slots.items[left]);
            try self.copyInto(snapshot, left);
            break :blk snapshot;
        } else try self.preserveRead(left, existing_slots, !assignmentFree(b.rhs));
        if (b.op.isMembership()) lhs = try self.membershipNeedle(lhs, b.rhs, b.lhs.span);
        const rhs = try self.dataExpr(b.rhs);
        if (b.op.isEquality() or b.op.isOrdering() or b.op.isMembership()) return self.compare(b.op, lhs, rhs);
        const slot = try self.temp(t);
        if (b.op == .div and t == .path) {
            const parts = try self.list(&.{ lhs, try self.constStr("/"), rhs });
            try self.emit(.{ .op = .path_interpolate, .a = slot, .b = parts, .span = try self.span(e.span) });
            return slot;
        }
        if (set_result) {
            const op: ir.Op = switch (b.op) {
                .set_union => .set_union,
                .set_intersect => .set_intersect,
                .sub => .set_difference,
                else => unreachable,
            };
            try self.emit(.{ .op = op, .a = slot, .b = lhs, .c = rhs });
            return slot;
        }
        if (t == .str) {
            try self.emit(.{ .op = .concat, .a = slot, .b = lhs, .c = rhs });
            return slot;
        }
        if (self.facts.table.isList(t)) {
            try self.emit(.{ .op = .list_concat, .a = slot, .b = lhs, .c = rhs });
            return slot;
        }
        const op: ir.Op = switch (b.op) {
            .add => .add,
            .sub => .sub,
            .mul => .mul,
            .div => .div,
            .rem => .rem,
            else => unreachable,
        };
        if (t == .uint) {
            const computed = try self.temp(.int);
            try self.emit(.{ .op = op, .a = computed, .b = lhs, .c = rhs, .span = try self.span(e.span) });
            try self.emit(.{ .op = .require_uint, .a = slot, .b = computed, .c = ir.none, .span = try self.span(e.span) });
            return slot;
        }
        try self.emit(.{ .op = op, .a = slot, .b = lhs, .c = rhs, .span = try self.span(e.span) });
        return slot;
    }
};

fn fsEntryListName(arena: std.mem.Allocator, annotation: *const ast.TypeExpr) error{OutOfMemory}![]const u8 {
    if (std.mem.eql(u8, annotation.name, "List") and annotation.args.len == 1) return std.fmt.allocPrint(arena, "List[{s}]", .{annotation.args[0].name});
    return annotation.name;
}

fn runForm(form: ast.RunForm) ir.RunForm {
    return switch (form) {
        .status => .status,
        .text => .text,
        .bytes => .bytes,
        .capture_text => .capture_text,
        .capture_bytes => .capture_bytes,
    };
}

fn runCaptureOperand(e: *const ast.Expr) bool {
    var operand = e;
    while (operand.kind == .paren) operand = operand.kind.paren;
    return operand.kind == .run_capture;
}

fn statusTest(builtin: check.Builtin) ?ir.StatusTest {
    return switch (builtin) {
        .status_exited => .exited,
        .status_signaled => .signaled,
        .status_exited_with => .exited_with,
        else => null,
    };
}
