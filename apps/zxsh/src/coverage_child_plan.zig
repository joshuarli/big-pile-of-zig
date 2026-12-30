//! Verified decision and statement observations for direct, single-source
//! child coverage. An independently admitted AST and exact verified program
//! must agree before the runtime is allowed to produce an event stream.
const std = @import("std");
const ast = @import("ast.zig");
const base = @import("coverage_child_run.zig");
const child = @import("coverage_child_events.zig");
const Trace = @import("xsht_trace.zig").Trace;
const ir = @import("ir.zig");
const loader = @import("loader.zig");
const sites = @import("coverage_sites.zig");
const source_mod = @import("source.zig");

const Allocator = std.mem.Allocator;
const Source = source_mod.Source;
const Span = source_mod.Span;
const Decision = sites.ChildRecorder.Decision;
const WrittenDecision = enum { loop, propagation, jobs_binding };

fn sameSpan(a: Span, b: Span) bool {
    return a.start == b.start and a.end == b.end;
}

fn checkedSpan(text: []const u8, span: Span) !void {
    if (span.end <= span.start or span.end > text.len) return error.UnsupportedCoverage;
}

const Written = struct {
    arena: Allocator,
    source: Source,
    entry: Span,
    functions: std.StringHashMapUnmanaged(base.Procedure) = .empty,
    statements: std.AutoHashMapUnmanaged(u32, struct { observed: Span, report: Span }) = .empty,
    decisions: std.AutoHashMapUnmanaged(u64, Span) = .empty,
    pipelines: std.AutoHashMapUnmanaged(u32, Span) = .empty,

    fn decisionKey(kind: WrittenDecision, span: Span) u64 {
        return (@as(u64, span.start) << 8) | @backingInt(kind);
    }

    fn decision(self: *Written, span: Span, kind: WrittenDecision) !void {
        try checkedSpan(self.source.text, span);
        const key = decisionKey(kind, span);
        if (self.decisions.contains(key)) return error.UnsupportedCoverage;
        try self.decisions.put(self.arena, key, span);
    }

    fn expression(self: *Written, value: *const ast.Expr, depth: usize) (Allocator.Error || error{UnsupportedCoverage})!void {
        if (depth == 0) return error.UnsupportedCoverage;
        const next = depth - 1;
        switch (value.kind) {
            .name, .int, .uint, .float, .duration, .string, .boolean, .path, .bytes, .null, .variant => {},
            .paren => |v| try self.expression(v, next),
            .unary => |v| try self.expression(v.operand, next),
            .binary => |v| {
                if (v.op.isLogical()) return error.UnsupportedCoverage;
                try self.expression(v.lhs, next);
                try self.expression(v.rhs, next);
            },
            .list => |values| for (values) |v| try self.expression(v, next),
            .call => |call| {
                if (!self.functions.contains(call.callee) or call.args.len != 0 or call.named.len != 0) return error.UnsupportedCoverage;
            },
            .method => |call| {
                if (call.receiver.kind != .name or !std.mem.eql(u8, call.receiver.kind.name, "bytes") or
                    !std.mem.eql(u8, call.name, "unpack_be") or call.named.len != 0) return error.UnsupportedCoverage;
                for (call.args) |v| try self.expression(v, next);
            },
            .@"try" => |inner| {
                const span = value.propagation_span orelse value.span;
                try checkedSpan(self.source.text, span);
                if (self.source.text[span.end - 1] != '?') return error.UnsupportedCoverage;
                try self.expression(inner, next);
                try self.decision(span, .propagation);
            },
            .collect_stream => |pipeline| {
                if (pipeline.kind != .parallel_pipeline) return error.UnsupportedCoverage;
                const stage = pipeline.kind.parallel_pipeline;
                const jobs = stage.jobs orelse return error.UnsupportedCoverage;
                // The checked static list + positive explicit jobs case has a
                // real worker dispatch and the single binding arm. Source
                // streams, settle and synthesized callback forms are held.
                if (stage.source.kind != .list or jobs.kind != .int or jobs.kind.int < 2 or
                    stage.settle != null or stage.callback.named != null or stage.callback.body.stmts.len != 1)
                    return error.UnsupportedCoverage;
                const body = stage.callback.body.stmts[0];
                if (body.kind != .expr) return error.UnsupportedCoverage;
                try self.expression(stage.source, next);
                try self.expression(body.kind.expr, next);
                try self.decision(stage.stage, .jobs_binding);
                try checkedSpan(self.source.text, value.span);
                try self.pipelines.put(self.arena, stage.stage.start, value.span);
            },
            else => return error.UnsupportedCoverage,
        }
    }

    fn statement(self: *Written, stmt: *const ast.Stmt, depth: usize) (Allocator.Error || error{UnsupportedCoverage})!void {
        if (depth == 0) return error.UnsupportedCoverage;
        const next = depth - 1;
        try checkedSpan(self.source.text, stmt.span);
        var report = stmt.span;
        const observed = switch (stmt.kind) {
            .assert => |v| at: {
                if (v.message != null) return error.UnsupportedCoverage;
                try self.expression(v.cond, next);
                report = base.throughTerminator(self.source.text, report);
                break :at v.cond.span;
            },
            .let => |v| at: {
                if (v.name == null or v.fields != null or v.pipeline_input or v.exported) return error.UnsupportedCoverage;
                try self.expression(v.value, next);
                report = base.throughTerminator(self.source.text, report);
                break :at stmt.span;
            },
            .assign => |v| at: {
                if (v.target != null) return error.UnsupportedCoverage;
                try self.expression(v.value, next);
                report = base.throughTerminator(self.source.text, report);
                break :at stmt.span;
            },
            .expr => |v| at: {
                try self.expression(v, next);
                report = base.throughTerminator(self.source.text, report);
                break :at stmt.span;
            },
            .@"return" => |v| at: {
                if (v) |value| try self.expression(value, next);
                report = base.throughTerminator(self.source.text, report);
                break :at stmt.span;
            },
            .@"while" => |v| at: {
                if (ast.literalBool(v.cond) != null) return error.UnsupportedCoverage;
                try self.expression(v.cond, next);
                for (v.body.stmts) |line| try self.statement(line, next);
                try self.decision(v.cond.span, .loop);
                break :at stmt.span;
            },
            else => return error.UnsupportedCoverage,
        };
        if (self.statements.contains(observed.start)) return error.UnsupportedCoverage;
        try self.statements.put(self.arena, observed.start, .{ .observed = observed, .report = report });
    }

    fn init(arena: Allocator, loaded: loader.Loaded) !Written {
        if (loaded.files.len != 1 or loaded.source.files.len != 1 or
            loaded.files[0].imports.len != 0 or loaded.files[0].invalid_utf8_offset != null or
            loaded.files[0].embedded != null or loaded.files[0].library != null or loaded.parsed[0].diagnostics.len != 0)
            return error.UnsupportedCoverage;
        const parsed = loaded.parsed[0].program orelse return error.UnsupportedCoverage;
        // Rust's script lifecycle uses the first planned source statement,
        // not the entire document or an invented zero-width location.
        const first = if (parsed.stmts.len != 0) parsed.stmts[0] else return error.UnsupportedCoverage;
        const entry = switch (first.kind) {
            .func, .@"while" => first.span,
            else => base.throughTerminator(loaded.source.text, first.span),
        };
        try checkedSpan(loaded.source.text, entry);
        var written: Written = .{ .arena = arena, .source = loaded.source, .entry = entry };
        for (parsed.stmts) |stmt| {
            if (stmt.kind != .func) continue;
            const func = stmt.kind.func;
            if ((func.kind != .pure and func.kind != .proc) or func.signal != null or
                func.cli or func.params.len != 0 or func.body.stmts.len == 0 or written.functions.contains(func.name))
                return error.UnsupportedCoverage;
            try checkedSpan(written.source.text, func.span);
            try written.functions.put(arena, func.name, .{
                .kind = if (func.kind == .pure) .@"pure.enter" else .@"proc.enter",
                .name = func.name,
                .span = func.span,
            });
        }
        for (parsed.stmts) |stmt| {
            const depth = @import("parser.zig").max_depth;
            if (stmt.kind == .func) {
                for (stmt.kind.func.body.stmts) |line| try written.statement(line, depth);
            } else {
                try written.statement(stmt, depth);
            }
        }
        return written;
    }
};

pub const Plan = struct {
    code: []const ir.Inst,
    functions: []const ir.Function,
    trace_stages: []const ir.TraceStage,
    spans: []const Span,
    entry: Span,
    statements: std.AutoHashMapUnmanaged(u32, Span) = .empty,
    decisions: std.AutoHashMapUnmanaged(u32, Decision) = .empty,
    definitions: std.AutoHashMapUnmanaged(u32, Span) = .empty,
    worker_stage_spans: std.AutoHashMapUnmanaged(u32, u32) = .empty,

    pub fn bound(self: *const Plan, program: ir.Program) bool {
        return self.code.ptr == program.code.ptr and self.code.len == program.code.len and
            self.functions.ptr == program.functions.ptr and self.functions.len == program.functions.len and
            self.trace_stages.ptr == program.trace_stages.ptr and self.trace_stages.len == program.trace_stages.len and
            self.spans.ptr == program.spans.ptr and self.spans.len == program.spans.len;
    }

    pub fn init(arena: Allocator, loaded: loader.Loaded, program: ir.Program, recorder: *sites.Recorder) !Plan {
        const rich = recorder.child orelse return error.UnsupportedCoverage;
        if (rich.unsupported or program.cli != null or program.code.len > sites.max_sites) return error.UnsupportedCoverage;
        for (program.code) |inst| switch (inst.op) {
            .module_load, .module_check, .module_call, .module_value, .module_get, .module_callable, .test_script, .test_script_io, .run, .run_stream, .run_capture, .run_pipeline_capture => return error.UnsupportedCoverage,
            else => {},
        };
        var written = try Written.init(arena, loaded);
        if (written.decisions.count() == 0 or written.statements.count() == 0) return error.UnsupportedCoverage;
        var plan: Plan = .{
            .code = program.code,
            .functions = program.functions,
            .trace_stages = program.trace_stages,
            .spans = program.spans,
            .entry = written.entry,
        };
        const source_plan = try recorder.finish(program.code.len);
        var statement_dispatches: std.AutoHashMapUnmanaged(u32, Span) = .empty;
        for (rich.statements.items) |site| {
            if (site.kind != .statement or site.pc >= program.code.len or statement_dispatches.contains(site.pc)) return error.UnsupportedCoverage;
            try statement_dispatches.put(arena, site.pc, site.span);
        }
        var procedure_sites: std.AutoHashMapUnmanaged(u32, Span) = .empty;
        for (source_plan.sites) |site| {
            if (site.span.end > written.source.text.len) return error.UnsupportedCoverage;
            switch (site.kind) {
                .statement => {
                    const written_site = written.statements.fetchRemove(site.span.start) orelse return error.UnsupportedCoverage;
                    const dispatch = statement_dispatches.fetchRemove(site.pc) orelse return error.UnsupportedCoverage;
                    if (!sameSpan(site.span, written_site.value.observed) or !sameSpan(site.span, dispatch.value) or
                        plan.statements.contains(site.pc))
                        return error.UnsupportedCoverage;
                    try plan.statements.put(arena, site.pc, written_site.value.report);
                },
                .procedure => {
                    if (procedure_sites.contains(site.pc)) return error.UnsupportedCoverage;
                    try procedure_sites.put(arena, site.pc, site.span);
                },
                .if_true, .if_false => return error.UnsupportedCoverage,
            }
        }
        if (written.statements.count() != 0 or statement_dispatches.count() != 0) return error.UnsupportedCoverage;
        var job_pipelines: std.AutoHashMapUnmanaged(u32, Span) = .empty;
        var terminal_regions: std.AutoHashMapUnmanaged(u32, Span) = .empty;
        for (rich.decisions.items) |site| {
            if (site.pc >= program.code.len or plan.decisions.contains(site.pc)) return error.UnsupportedCoverage;
            const inst = program.code[site.pc];
            const kind: WrittenDecision = switch (site.kind) {
                .loop => if (inst.op == .branch) .loop else return error.UnsupportedCoverage,
                .propagate_failure => if (inst.op == .branch and site.pc != 0 and program.code[site.pc - 1].op == .is_result_fail and
                    program.code[site.pc - 1].a == inst.a) .propagation else return error.UnsupportedCoverage,
                .propagate_result => if (inst.op == .result_unwrap or inst.op == .result_propagate) .propagation else return error.UnsupportedCoverage,
                .jobs_binding => if (inst.op == .par_map and inst.c != ir.none and inst.d < program.functions.len and
                    program.functions[inst.d].worker_slots != null) .jobs_binding else return error.UnsupportedCoverage,
            };
            const expected = written.decisions.fetchRemove(Written.decisionKey(kind, site.span)) orelse return error.UnsupportedCoverage;
            if (!sameSpan(expected.value, site.span)) return error.UnsupportedCoverage;
            try plan.decisions.put(arena, site.pc, site);
            if (kind == .jobs_binding) {
                const pipeline = written.pipelines.fetchRemove(site.span.start) orelse return error.UnsupportedCoverage;
                try job_pipelines.put(arena, site.pc, pipeline.value);
                if (terminal_regions.contains(pipeline.value.start)) return error.UnsupportedCoverage;
                try terminal_regions.put(arena, pipeline.value.start, pipeline.value);
            }
        }
        if (written.decisions.count() != 0 or written.pipelines.count() != 0) return error.UnsupportedCoverage;
        for (program.trace_stages) |stage| {
            if (stage.span >= program.spans.len or stage.start >= program.code.len) return error.UnsupportedCoverage;
            const actual = program.spans[stage.span];
            try checkedSpan(written.source.text, actual);
            switch (stage.kind) {
                .par_map => {
                    const expected = job_pipelines.fetchRemove(stage.start) orelse return error.UnsupportedCoverage;
                    if (!sameSpan(actual, expected.value) or stage.end != stage.start + 1) return error.UnsupportedCoverage;
                    try plan.worker_stage_spans.put(arena, stage.start, stage.span);
                },
                .collect => {
                    const expected = terminal_regions.fetchRemove(actual.start) orelse return error.UnsupportedCoverage;
                    if (!sameSpan(actual, expected.value) or stage.end != stage.start + 1 or program.code[stage.start].op != .jump)
                        return error.UnsupportedCoverage;
                },
                else => return error.UnsupportedCoverage,
            }
        }
        if (job_pipelines.count() != 0 or terminal_regions.count() != 0) return error.UnsupportedCoverage;
        for (rich.definitions.items) |item| {
            if (item.function >= program.functions.len or plan.definitions.contains(item.function)) return error.UnsupportedCoverage;
            const function = program.functions[item.function];
            const dispatch = procedure_sites.fetchRemove(function.code.start) orelse return error.UnsupportedCoverage;
            if (!sameSpan(dispatch.value, item.span)) return error.UnsupportedCoverage;
            const written_proc = written.functions.fetchRemove(function.name) orelse return error.UnsupportedCoverage;
            const expected = written_proc.value;
            if (!sameSpan(expected.span, item.span) or function.worker_slots != null or
                (function.kind != .pure and function.kind != .proc) or (function.kind == .pure) != (expected.kind == .@"pure.enter"))
                return error.UnsupportedCoverage;
            try plan.definitions.put(arena, item.function, item.span);
        }
        if (written.functions.count() != 0 or procedure_sites.count() != 0) return error.UnsupportedCoverage;
        return plan;
    }
};

/// A failing child can unwind frames and workers along unqualified trace
/// paths. Preserve that real exit and publish no rich receipt until those
/// lifecycle paths have independent oracle evidence. The strict parent
/// branch-free collector has its own original publication route.
pub fn finishAndPublish(arena: Allocator, dir: []const u8, events: *child.Events, trace: *Trace, entry: Span, status: u8) !bool {
    if (status != 0) return false;
    if ((trace.coverage orelse return error.IncompleteCoverage) != events) return error.IncompleteCoverage;
    try trace.finish("script.exit", "script", null, events.source, entry, trace.script, .none, null);
    // The external reader opts in to this wire. Do not pass these rows
    // through or broaden the parent runner's deliberately strict v1 decoder.
    const payload = try events.render(true);
    try base.publishRendered(arena, trace.io, dir, payload);
    return true;
}

test "failed rich child keeps its status and publishes no receipt" {
    const testing = std.testing;
    var memory: std.heap.ArenaAllocator = .init(testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const source = try Source.init(arena, "child.xsh", "assert true\n");
    const entry: Span = .{ .start = 0, .end = 11 };
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const cwd = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const directory = try std.fs.path.join(arena, &.{ cwd, "receipt" });
    for ([_]child.Mode{ .legacy, .counted_v1 }) |mode| {
        var events = try child.Events.init(arena, source, mode);
        var trace: Trace = .{
            .io = testing.io,
            .cwd = cwd,
            .output = .init(arena),
            .limit = 0,
            .format = .jsonl,
            .raw = false,
            .coverage = &events,
        };
        defer trace.output.deinit();
        trace.script = try trace.begin("script.enter", "script", null, source, entry, null, .none);
        const before = trace.count;
        for ([_]u8{ 2, 3, 70, 130, 255 }) |status| {
            try testing.expect(!try finishAndPublish(arena, directory, &events, &trace, entry, status));
            try testing.expectEqual(before, trace.count);
            try testing.expectError(error.FileNotFound, tmp.dir.statFile(testing.io, "receipt", .{}));
        }
        // Even a known incomplete event stream must not replace a real
        // nonzero exit with a receipt failure.
        trace.rejectCoverage();
        try testing.expect(!try finishAndPublish(arena, directory, &events, &trace, entry, 3));
        try testing.expectEqual(before, trace.count);
        try testing.expectError(error.IncompleteCoverage, finishAndPublish(arena, directory, &events, &trace, entry, 0));
        try testing.expectError(error.FileNotFound, tmp.dir.statFile(testing.io, "receipt", .{}));
    }
}
