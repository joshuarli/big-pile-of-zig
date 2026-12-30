//! Opt-in source observations for a single, branch-free child script.
//! No prepared cache or ordinary run needs this module.
const std = @import("std");
const ast = @import("ast.zig");
const ir = @import("ir.zig");
const loader = @import("loader.zig");
const source_mod = @import("source.zig");
const sites = @import("coverage_sites.zig");
const wire = @import("coverage_child_wire.zig");

const Allocator = std.mem.Allocator;
const Span = source_mod.Span;
pub const Procedure = struct { kind: wire.Kind, name: []const u8, span: Span };
pub const Facts = struct {
    statements: std.AutoHashMapUnmanaged(u32, Span) = .empty,
    procedures: std.AutoHashMapUnmanaged(u32, Procedure) = .empty,
};

fn simple(expr: *const ast.Expr, depth: usize) bool {
    if (depth == 0) return false;
    return switch (expr.kind) {
        .name, .int, .uint, .float, .duration, .string, .boolean, .path, .bytes, .null, .variant => true,
        .paren => |value| simple(value, depth - 1),
        .binary => |value| !value.op.isLogical() and simple(value.lhs, depth - 1) and simple(value.rhs, depth - 1),
        .unary => |value| simple(value.operand, depth - 1),
        inline .call, .method => |value| blk: {
            if (expr.kind == .method and !simple(expr.kind.method.receiver, depth - 1)) break :blk false;
            for (value.args) |arg| if (!simple(arg, depth - 1)) break :blk false;
            for (value.named) |arg| if (!simple(arg.value, depth - 1)) break :blk false;
            break :blk true;
        },
        else => false,
    };
}

pub fn throughTerminator(text: []const u8, span: Span) Span {
    var end = span.end;
    while (end < text.len and (text[end] == ' ' or text[end] == '\t' or text[end] == '\r')) : (end += 1) {}
    if (end < text.len and (text[end] == ';' or text[end] == '\n'))
        return .{ .start = span.start, .end = end + 1 };
    return span;
}

fn registerStatement(arena: Allocator, source: source_mod.Source, facts: *Facts, stmt: *const ast.Stmt) !void {
    const depth = @import("parser.zig").max_depth;
    const observed = switch (stmt.kind) {
        .assert => |a| blk: {
            if (a.message != null or !simple(a.cond, depth)) return error.UnsupportedCoverage;
            break :blk a.cond.span.start;
        },
        .let => |binding| blk: {
            if (binding.name == null or binding.fields != null or !simple(binding.value, depth)) return error.UnsupportedCoverage;
            break :blk stmt.span.start;
        },
        .assign => |a| blk: {
            if (a.target != null or !simple(a.value, depth)) return error.UnsupportedCoverage;
            break :blk stmt.span.start;
        },
        .expr => |value| if (simple(value, depth)) stmt.span.start else return error.UnsupportedCoverage,
        .@"return" => |value| if (value == null or simple(value.?, depth)) stmt.span.start else return error.UnsupportedCoverage,
        else => return error.UnsupportedCoverage,
    };
    if (stmt.span.end > source.text.len or source.position(stmt.span.start).line != source.position(stmt.span.end).line)
        return error.UnsupportedCoverage;
    if (facts.statements.contains(observed)) return error.UnsupportedCoverage;
    try facts.statements.put(arena, observed, throughTerminator(source.text, stmt.span));
}

pub fn sourceFacts(arena: Allocator, loaded: loader.Loaded) !Facts {
    if (loaded.files.len != 1 or loaded.source.files.len != 1 or loaded.files[0].imports.len != 0 or loaded.files[0].invalid_utf8_offset != null or loaded.files[0].embedded != null or loaded.parsed[0].diagnostics.len != 0)
        return error.UnsupportedCoverage;
    const parsed = loaded.parsed[0].program orelse return error.UnsupportedCoverage;
    const source = loaded.source;
    var facts: Facts = .{};
    for (parsed.stmts) |stmt| {
        if (stmt.kind != .func) {
            try registerStatement(arena, source, &facts, stmt);
            continue;
        }
        const func = stmt.kind.func;
        if (func.kind != .pure and func.kind != .proc or func.signal != null or func.cli or func.body.stmts.len == 0)
            return error.UnsupportedCoverage;
        for (func.params) |param| if (param.default != null) return error.UnsupportedCoverage;
        const kind: wire.Kind = if (func.kind == .pure) .@"pure.enter" else .@"proc.enter";
        try facts.procedures.put(arena, func.span.start, .{ .kind = kind, .name = try arena.dupe(u8, func.name), .span = func.span });
        for (func.body.stmts) |statement| {
            // This first slice does not infer coverage of discarded dead tails.
            try registerStatement(arena, source, &facts, statement);
        }
    }
    return facts;
}

pub const Capture = struct {
    source: source_mod.Source,
    text: []const u8,
    plan: sites.Plan,
    facts: Facts,
    mask: []const u8,
    bits: []u8,
    counts: []u64,

    pub fn init(arena: Allocator, loaded: loader.Loaded, program: ir.Program, recorder: *sites.Recorder) !Capture {
        if (program.cli != null or program.code.len > sites.max_sites) return error.UnsupportedCoverage;
        for (program.code) |inst| switch (inst.op) {
            .module_load, .module_check, .module_call, .module_value, .module_get, .module_callable, .test_script, .test_script_io, .run, .run_stream, .run_capture, .run_pipeline_capture => return error.UnsupportedCoverage,
            else => {},
        };
        const facts = try sourceFacts(arena, loaded);
        const plan = try recorder.finish(program.code.len);
        var expected: std.AutoHashMapUnmanaged(u32, void) = .empty;
        for (plan.sites) |site| {
            if (site.span.end > loaded.source.text.len) return error.UnsupportedCoverage;
            switch (site.kind) {
                .statement => {
                    if (!facts.statements.contains(site.span.start)) return error.UnsupportedCoverage;
                    try expected.put(arena, site.span.start, {});
                },
                .procedure => if (!facts.procedures.contains(site.span.start)) return error.UnsupportedCoverage,
                .if_true, .if_false => return error.UnsupportedCoverage,
            }
        }
        // Require a real site for every admitted statement. This deliberately
        // refuses unused/unlowered bodies until their reachability is proven.
        if (expected.count() != facts.statements.count()) return error.UnsupportedCoverage;
        const mask = try plan.pcMask(arena);
        const bits = try arena.alloc(u8, mask.len);
        const counts = try arena.alloc(u64, program.code.len);
        @memset(bits, 0);
        @memset(counts, 0);
        return .{ .source = loaded.source, .text = loaded.files[0].text, .plan = plan, .facts = facts, .mask = mask, .bits = bits, .counts = counts };
    }

    fn wireSpan(self: Capture, span: Span) wire.Span {
        return .{
            .file = self.source.files[0].path,
            .start_line = self.source.position(span.start).line,
            .end_line = self.source.position(span.end).line,
            .start_offset = span.start,
            .end_offset = span.end,
        };
    }

    pub fn emit(self: Capture, arena: Allocator, out: *std.Io.Writer) !void {
        const file = self.source.files[0];
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(self.text, &digest, .{});
        const digest_text = std.fmt.bytesToHex(digest, .lower);
        try wire.writeRow(out, .{ .kind = .@"source.file", .file = file.path, .line_count = self.source.position(file.end).line, .source_digest = &digest_text });
        var counted: std.AutoHashMapUnmanaged(u32, u64) = .empty;
        var entered: std.AutoHashMapUnmanaged(u32, void) = .empty;
        for (self.plan.sites) |site| {
            if (self.counts[site.pc] == 0) continue;
            switch (site.kind) {
                .statement => {
                    const item = try counted.getOrPut(arena, site.span.start);
                    if (!item.found_existing) item.value_ptr.* = 0;
                    item.value_ptr.* = std.math.add(u64, item.value_ptr.*, self.counts[site.pc]) catch return error.CoverageCountOverflow;
                },
                .procedure => try entered.put(arena, site.span.start, {}),
                .if_true, .if_false => return error.UnsupportedCoverage,
            }
        }
        if (counted.count() == 0) return error.UnsupportedCoverage;
        // Only definition observation is recorded here, not fabricated call
        // sites or lifecycle events. The existing collector consumes a hit
        // and the actual definition location when statement events exist.
        for (self.plan.sites) |site| {
            switch (site.kind) {
                .procedure => if (entered.remove(site.span.start)) {
                    const proc = self.facts.procedures.get(site.span.start).?;
                    try wire.writeRow(out, .{ .kind = proc.kind, .name = proc.name, .definition_span = self.wireSpan(proc.span) });
                },
                .statement => {},
                .if_true, .if_false => return error.UnsupportedCoverage,
            }
        }
        // Emit statements in written-source order, with real dispatch counts.
        var starts: std.ArrayList(u32) = .empty;
        var it = counted.keyIterator();
        while (it.next()) |start| try starts.append(arena, start.*);
        std.mem.sort(u32, starts.items, {}, std.sort.asc(u32));
        for (starts.items) |start| try wire.writeRow(out, .{
            .kind = .@"coverage.statement",
            .count = counted.get(start).?,
            .source_span = self.wireSpan(self.facts.statements.get(start).?),
        });
    }

    pub fn publish(self: Capture, arena: Allocator, io: std.Io, dir: []const u8) !void {
        var rendered: std.Io.Writer.Allocating = .init(arena);
        defer rendered.deinit();
        try self.emit(arena, &rendered.writer);
        if (rendered.written().len > wire.max_trace_bytes) return error.CoverageTraceBudget;
        // Validate the full bounded receipt before publishing any bytes.
        _ = try wire.decode(arena, rendered.written());
        try publishRendered(arena, io, dir, rendered.written());
    }
};

pub fn publishRendered(arena: Allocator, io: std.Io, dir: []const u8, payload: []const u8) !void {
    if (payload.len == 0 or payload.len > wire.max_trace_bytes) return error.CoverageTraceBudget;
    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(io, dir);
    const now = std.Io.Timestamp.now(io, .real).toNanoseconds();
    for (0..100) |attempt| {
        const name = try std.fmt.allocPrint(arena, "xsh-{d}-{d}-{d}.jsonl", .{ std.c.getpid(), now, attempt });
        const path = try std.fs.path.join(arena, &.{ dir, name });
        const file = cwd.createFile(io, path, .{ .exclusive = true }) catch |failure| switch (failure) {
            error.PathAlreadyExists => continue,
            else => return failure,
        };
        defer file.close(io);
        errdefer cwd.deleteFile(io, path) catch {};
        var buffer: [4096]u8 = undefined;
        var writer = file.writerStreaming(io, &buffer);
        try writer.interface.writeAll(payload);
        try writer.interface.flush();
        return;
    }
    return error.CoverageTraceName;
}
