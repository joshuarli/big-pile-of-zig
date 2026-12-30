//! Native source coverage for static test source closures with verified
//! source-site plans. Refuse unsupported graphs before running a test.
const std = @import("std");
const zxsh = @import("zxsh.zig");
const discovery_mod = @import("xsht_discovery.zig");
const Discovery = discovery_mod.Discovery;
const runner_scratch = @import("runner_scratch.zig");
const test_select = @import("test_select.zig");
const coverage_report = @import("coverage_report.zig");
const selected_worker = @import("coverage_selected_worker.zig");
const child_run = @import("coverage_child_run.zig");
const child_wire = @import("coverage_child_wire.zig");
const Coverage = @This();
const Allocator = std.mem.Allocator;
const Id = []const u8;

pub const unsupported = "coverage requires a verified static source-site plan without unmeasured branches, dynamic modules, or child scripts";
pub const unsupported_json_sites = "coverage JSON for imports, type declarations, or binding patterns requires observations not yet measured by zxsht";

arena: Allocator,
path: ?Id = null,
show_text: bool = false,
root: Id = "",
exclude_patterns: Id = "",
files: std.StringArrayHashMapUnmanaged(*File) = .empty,
plans: std.StringHashMapUnmanaged(Plan) = .empty,
remaining_source: usize = zxsh.max_source_bytes,
remaining_sites: usize = zxsh.coverage_sites.max_sites,
collection: std.json.ArrayHashMap(enum { missing, complete }) = .{},
remaining_bytes: usize = 16 * 1024 * 1024,
remaining_id_bytes: usize = 16 * 1024 * 1024,
remaining_hits: usize = 256 * 1024,
remaining_child_bytes: usize = child_wire.max_trace_bytes,
children: std.StringHashMapUnmanaged(*File) = .empty,
incomplete: bool = false,

const Site = struct {
    pc: u32,
    file: *File,
    line: u32,
    kind: zxsh.coverage_sites.Kind,
    empty_test: ?Id = null,
    branch: ?*Branch = null,
    counter: usize = 0,
};

const Definition = struct {
    required: []const u32,
    /// Only the proven single-line, parameterless, empty test form.
    empty_test: ?Id = null,
    branch: ?u32 = null,
};

const Plan = struct {
    files: []const *File,
    sites: []const Site,
    bytes: usize,
    fingerprint: [64]u8,
    mask: []const u8,
    branch_pcs: []const u32,
};

const BranchArms = struct { @"arm:0": u64 = 0, @"else": u64 = 0 };
const Branch = struct {
    span: Span,
    condition: Span,
    arms: BranchArms = .{},
};

const BranchReport = struct {
    arms: BranchArms,
    end_offset: u32,
    kind: Id = "if",
    line: u32,
    start_offset: u32,
};

const File = struct {
    source: zxsh.Source,
    // Excluded selected sources still have authenticated runtime plans, but
    // neither their metadata nor their observations enter the source report.
    reported: bool = true,
    procedures: std.StringHashMapUnmanaged(u32) = .empty,
    definitions: std.AutoHashMapUnmanaged(u32, Definition) = .empty,
    procedure_hits: std.AutoHashMapUnmanaged(u32, void) = .empty,
    executable: std.AutoArrayHashMapUnmanaged(u32, void) = .empty,
    lines: std.AutoArrayHashMapUnmanaged(u32, std.ArrayList(Id)) = .empty,
    observed: bool = false,
    /// Direct lexical run-capture offset → persistent child root path.
    direct_runs: std.AutoHashMapUnmanaged(u32, Id) = .empty,
    direct_tests: std.StringHashMapUnmanaged(Id) = .empty,
    child_facts: ?child_run.Facts = null,
    branches: std.AutoHashMapUnmanaged(u32, *Branch) = .empty,

    fn counts(file: *const File) coverage_report.Counts {
        var result: coverage_report.Counts = .{
            .executable_lines = file.executable.count(),
            .total_procs = file.procedures.count(),
        };
        var procedures = file.procedures.valueIterator();
        while (procedures.next()) |line|
            result.covered_procs += @intFromBool(file.procedure_hits.contains(line.*));
        for (file.lines.keys()) |line| result.covered_lines += @intFromBool(file.executable.contains(line));
        return result;
    }
};

fn relative(path: Id) Id {
    return if (std.mem.startsWith(u8, path, "./")) path[2..] else path;
}

fn display(self: Coverage, absolute: Id) Id {
    if (std.mem.startsWith(u8, absolute, self.root)) {
        if (self.root.len == 1 and self.root[0] == '/') return absolute[1..];
        if (absolute.len > self.root.len and absolute[self.root.len] == '/') return absolute[self.root.len + 1 ..];
    }
    return absolute;
}

fn excluded(self: Coverage, path: Id) bool {
    const local = relative(path);
    if (std.fs.path.isAbsolute(local)) return false;
    // Callers pass the relative spelling of an absolute loaded identity.
    // An external relative spelling is never a root-owned coverage match.
    var parts = std.mem.splitScalar(u8, local, '/');
    while (parts.next()) |part| {
        if (std.mem.eql(u8, part, "..")) return false;
    }
    return discovery_mod.matchesExclusionPatterns(self.exclude_patterns, local);
}

fn simple(expr: *const zxsh.ast.Expr) bool {
    return simpleAt(expr, zxsh.parser.max_depth);
}

fn simpleAt(expr: *const zxsh.ast.Expr, remaining: usize) bool {
    if (remaining == 0) return false;
    const child_depth = remaining - 1;
    switch (expr.kind) {
        .name, .int, .uint, .float, .duration, .string, .boolean, .path, .bytes, .null, .variant => return true,
        .paren => |inner| return simpleAt(inner, child_depth),
        .binary => |b| return !b.op.isLogical() and simpleAt(b.lhs, child_depth) and simpleAt(b.rhs, child_depth),
        .unary => |u| return simpleAt(u.operand, child_depth),
        inline .call, .method => |call| {
            if (expr.kind == .method and !simpleAt(expr.kind.method.receiver, child_depth)) return false;
            for (call.args) |arg| if (!simpleAt(arg, child_depth)) return false;
            for (call.named) |arg| if (!simpleAt(arg.value, child_depth)) return false;
            return true;
        },
        else => return false,
    }
}

const Span = @import("source.zig").Span;

fn localSpan(file: *const File, origin: u32, span: Span) !Span {
    if (span.start < origin or span.end < span.start or span.end - origin > file.source.text.len)
        return error.UnsupportedCoverage;
    return .{ .start = span.start - origin, .end = span.end - origin };
}

/// Build the denominator from source, not from the PCs the lowerer happened
/// to emit. Only independent source forms whose spans are understood are
/// admissible; observed lines are always taken from the real site plan.
fn addSpan(arena: Allocator, file: *File, origin: u32, span: Span, has_terminator: bool) !void {
    const local = try localSpan(file, origin, span);
    const line = file.source.position(local.start).line;
    if (file.source.position(local.end).line != line) return error.UnsupportedCoverage;
    try file.executable.put(arena, line, {});
    const rest = std.mem.trimStart(u8, file.source.text[local.end..], " \t\r");
    if (has_terminator and rest.len != 0 and rest[0] == '\n')
        try file.executable.put(arena, line + 1, {});
}

/// A narrowly admitted persistent child: the first statement of a test
/// captures the runner's exact interpreter and one literal root filename.
/// The following assertion uses only the capture result and empty Text.
/// Arbitrary process arguments, pipelines, directory changes, env overlays,
/// generated sources and mutable test contexts are not this protocol.
fn directChild(func: *const zxsh.ast.Func, stmt: *const zxsh.ast.Stmt) ?Id {
    if (func.kind != .@"test" or func.params.len != 1 or func.body.stmts.len != 2 or func.body.stmts[0] != stmt or stmt.kind != .let)
        return null;
    const binding = stmt.kind.let;
    if (binding.name == null or binding.mutable or binding.fields != null or binding.value.kind != .run_capture)
        return null;
    const following = func.body.stmts[1];
    if (following.kind != .assert or following.kind.assert.message != null) return null;
    const cond = following.kind.assert.cond;
    if (cond.kind != .binary) return null;
    const compare = cond.kind.binary;
    if (compare.op != .eq or compare.lhs.kind != .name or !std.mem.eql(u8, compare.lhs.kind.name, binding.name.?) or
        compare.rhs.kind != .string or compare.rhs.kind.string.len != 0)
        return null;
    const capture = binding.value.kind.run_capture;
    const cmd = capture.command;
    if (capture.form != .text or capture.tail.len != 0 or capture.pipeline_statement or cmd.grouped or cmd.try_operand != null or
        cmd.timeout != null or cmd.accept != null or cmd.cpumax != null or cmd.overlays.len != 0 or cmd.redirects.len != 0 or
        cmd.duplication != null or cmd.words.len != 2)
        return null;
    for (cmd.words) |word| if (word.splice or word.parts.len != 1 or word.parts[0] != .value) return null;
    const executable = cmd.words[0].parts[0].value;
    if (executable.kind != .field) return null;
    const field = executable.kind.field;
    if (field.access != .direct or !std.mem.eql(u8, field.name, "xsh_bin") or field.target.kind != .name or
        !std.mem.eql(u8, field.target.kind.name, func.params[0].name))
        return null;
    const arg = cmd.words[1].parts[0].value;
    if (arg.kind != .path) return null;
    const path = arg.kind.path;
    if (path.len <= 4 or path.len > 255 or !std.mem.endsWith(u8, path, ".xsh") or path[0] == '.') return null;
    for (path) |byte| if (!(std.ascii.isAlphanumeric(byte) or byte == '_' or byte == '-' or byte == '.')) return null;
    return path;
}

fn register(self: *Coverage, path: Id, text: Id, origin: u32, nodes: zxsh.ast.Program, child_facts: ?child_run.Facts) !*File {
    if (self.files.get(path)) |file| {
        if (!std.mem.eql(u8, file.source.text, text)) return error.UnsupportedCoverage;
        if (child_facts) |facts| file.child_facts = facts;
        return file;
    }
    if (std.fs.path.isAbsolute(path) or !std.unicode.utf8ValidateSlice(path) or text.len > self.remaining_source)
        return error.UnsupportedCoverage;
    self.remaining_source -= text.len;
    const stored_path = try self.arena.dupe(u8, path);
    const file = try self.arena.create(File);
    file.* = .{ .source = try zxsh.Source.init(self.arena, stored_path, text), .reported = !self.excluded(stored_path), .child_facts = child_facts };
    for (nodes.stmts) |decl| {
        if (decl.kind == .use or decl.kind == .type_decl) continue;
        if (decl.kind != .func) {
            if (child_facts == null or decl.kind != .assert or decl.kind.assert.message != null or !simple(decl.kind.assert.cond))
                return error.UnsupportedCoverage;
            try addSpan(self.arena, file, origin, decl.kind.assert.cond.span, false);
            continue;
        }
        const func = decl.kind.func;
        if (func.signal != null or func.kind == .stream or func.cli) return error.UnsupportedCoverage;
        for (func.params) |param| if (param.default != null) return error.UnsupportedCoverage;
        const local = try localSpan(file, origin, func.span);
        const line = file.source.position(local.start).line;
        const empty = func.kind == .@"test" and func.body.stmts.len == 0;
        if (empty and (func.params.len != 0 or file.source.position(local.end).line != line))
            return error.UnsupportedCoverage;
        if (file.procedures.contains(func.name)) return error.UnsupportedCoverage;
        const name = try self.arena.dupe(u8, func.name);
        try file.procedures.put(self.arena, name, line);
        var required: std.ArrayList(u32) = .empty;
        var branch_start: ?u32 = null;
        var reachable = true;
        for (func.body.stmts) |stmt| {
            const span = switch (stmt.kind) {
                .assert => stmt.kind.assert.cond.span,
                .@"if" => stmt.kind.@"if".cond.span,
                else => stmt.span,
            };
            if (reachable) try required.append(self.arena, (try localSpan(file, origin, span)).start);
            if (stmt.kind == .@"return" or stmt.kind == .@"fail") reachable = false;
            switch (stmt.kind) {
                .assert => |a| {
                    if (!simple(a.cond)) return error.UnsupportedCoverage;
                    if (a.message) |message| {
                        if (!simple(message)) return error.UnsupportedCoverage;
                        const written = try localSpan(file, origin, stmt.span);
                        if (file.source.position(written.start).line != file.source.position(written.end).line)
                            return error.UnsupportedCoverage;
                        try addSpan(self.arena, file, origin, message.span, false);
                    }
                    try addSpan(self.arena, file, origin, a.cond.span, false);
                    continue;
                },
                .let => |binding| {
                    if (binding.fields != null) return error.UnsupportedCoverage;
                    if (binding.value.kind == .run_capture) {
                        const child = try self.arena.dupe(u8, directChild(func, stmt) orelse return error.UnsupportedCoverage);
                        const run = try localSpan(file, origin, binding.value.span);
                        try file.direct_runs.put(self.arena, run.start, child);
                        try file.direct_tests.put(self.arena, name, child);
                    } else if (!simple(binding.value)) return error.UnsupportedCoverage;
                },
                .assign => |a| if (a.target != null or !simple(a.value)) return error.UnsupportedCoverage,
                .expr => |value| if (!simple(value)) return error.UnsupportedCoverage,
                .@"fail" => |value| {
                    if (!simple(value)) return error.UnsupportedCoverage;
                    const written = try localSpan(file, origin, stmt.span);
                    const payload = try localSpan(file, origin, value.span);
                    if (payload.start < written.start or payload.end > written.end or
                        file.source.position(written.start).line != file.source.position(payload.start).line)
                        return error.UnsupportedCoverage;
                    // The fail parser includes a written terminator in the
                    // statement span. Rust measures the expression, not
                    // that newline or semicolon; don't guess any other tail.
                    const terminator = std.mem.trim(u8, file.source.text[payload.end..written.end], " \t\r");
                    if (terminator.len != 0 and !std.mem.eql(u8, terminator, "\n") and !std.mem.eql(u8, terminator, ";"))
                        return error.UnsupportedCoverage;
                    try addSpan(self.arena, file, origin, value.span, false);
                    continue;
                },
                .@"return" => |value| if (value != null and !simple(value.?)) return error.UnsupportedCoverage,
                .@"if" => |condition| {
                    // The first quantified branch surface is a nonfoldable
                    // pure parameter decision, with two explicit written
                    // returns. No empty/shared targets or uncertain partial
                    // routes can stand in for branch observations.
                    if (func.kind != .pure or func.body.stmts.len != 1 or stmt.spelling != .plain or condition.comprehension_filter != null or
                        condition.cond.kind != .name or condition.otherwise == null or condition.otherwise.? != .block)
                        return error.UnsupportedCoverage;
                    for (func.params) |param| {
                        if (std.mem.eql(u8, param.name, condition.cond.kind.name)) break;
                    } else return error.UnsupportedCoverage;
                    const whole = try localSpan(file, origin, stmt.span);
                    const checked = try localSpan(file, origin, condition.cond.span);
                    if (file.source.position(whole.start).line != file.source.position(checked.start).line)
                        return error.UnsupportedCoverage;
                    const branch = try self.arena.create(Branch);
                    branch.* = .{ .span = whole, .condition = checked };
                    if (file.branches.contains(whole.start)) return error.UnsupportedCoverage;
                    try file.branches.put(self.arena, whole.start, branch);
                    branch_start = whole.start;
                    try addSpan(self.arena, file, origin, condition.cond.span, false);
                    for ([_]*const zxsh.ast.Block{ condition.then, condition.otherwise.?.block }) |block| {
                        if (block.stmts.len != 1) return error.UnsupportedCoverage;
                        const arm = block.stmts[0];
                        if (arm.kind != .@"return" or arm.kind.@"return" == null or !simple(arm.kind.@"return".?))
                            return error.UnsupportedCoverage;
                        try required.append(self.arena, (try localSpan(file, origin, arm.span)).start);
                        try addSpan(self.arena, file, origin, arm.span, true);
                    }
                    continue;
                },
                else => return error.UnsupportedCoverage,
            }
            try addSpan(self.arena, file, origin, stmt.span, true);
        }
        try file.definitions.put(self.arena, local.start, .{
            .required = required.items,
            .empty_test = if (empty) name else null,
            .branch = branch_start,
        });
    }
    try self.files.put(self.arena, stored_path, file);
    return file;
}

// The existing text report accounts entries by source line. Do not admit a
// selected-only trace where that line would falsely cover an unselected name.
fn uniquelyOwnedProcedureLine(file: *const File, name: Id, line: u32) bool {
    if ((file.procedures.get(name) orelse 0) != line or line == 0) return false;
    var count: usize = 0;
    var entries = file.procedures.valueIterator();
    while (entries.next()) |other| {
        if (other.* == line) count += 1;
        if (count > 1) return false;
    }
    return count == 1;
}

test "selected coverage refuses a shared procedure entry line" {
    const t = std.testing;
    var arena_state: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const text = "test selected { assert 1 == 1 } test unselected { assert 2 == 2 }\n" ++
        "test elsewhere { assert 3 == 3 }\n";
    const source = try zxsh.Source.init(a, "tests/x.xsh", text);
    var diagnostics: zxsh.diag.List = .{ .arena = a };
    const ast = try zxsh.parser.parse(a, source, &diagnostics);
    try t.expectEqual(@as(usize, 0), diagnostics.items.items.len);
    const metadata = try @import("coverage_denominator.zig").extract(a, source.path, text, 0, ast);
    try t.expectEqual(@as(usize, 3), metadata.procedures.len);
    var file: File = .{ .source = source };
    for (metadata.procedures) |proc| {
        if (std.mem.eql(u8, proc.name, "unselected")) continue;
        try file.procedures.put(a, proc.name, proc.line);
    }
    try t.expect(uniquelyOwnedProcedureLine(&file, "selected", 1));
    try t.expect(!uniquelyOwnedProcedureLine(&file, "unknown", 1));
    for (metadata.procedures) |proc| if (std.mem.eql(u8, proc.name, "unselected"))
        try file.procedures.put(a, proc.name, proc.line);
    try t.expect(!uniquelyOwnedProcedureLine(&file, "selected", 1));
    try t.expect(uniquelyOwnedProcedureLine(&file, "elsewhere", 2));
}

/// Complete authored metadata for the separately admitted single closed leaf.
/// Text-only mode: no JSON, branch-observation or child-plan claim. Stage
/// the whole denominator before replacing the empty ordinary collector.
pub fn bindSelected(self: *Coverage, root: Id, admission: selected_worker.Admission) !void {
    if (!self.show_text or self.path != null or self.files.count() != 0 or self.plans.count() != 0 or
        self.collection.map.count() != 0 or admission.sources.len == 0) return error.UnsupportedCoverage;
    var staged: Coverage = .{ .arena = self.arena, .show_text = true, .root = root };
    for (admission.sources) |source| {
        const name = source.relative;
        if (!source.snapshot.reported or name.len == 0 or std.fs.path.isAbsolute(name) or
            !std.unicode.utf8ValidateSlice(name) or staged.files.contains(name) or source.snapshot.bytes.len > staged.remaining_source)
            return error.UnsupportedCoverage;
        staged.remaining_source -= source.snapshot.bytes.len;
        const file = try staged.arena.create(File);
        file.* = .{ .source = try zxsh.Source.init(staged.arena, name, source.snapshot.bytes) };
        for (source.metadata.lines) |line| {
            if (line == 0 or file.executable.contains(line)) return error.UnsupportedCoverage;
            try file.executable.put(staged.arena, line, {});
        }
        for (source.metadata.procedures) |proc| {
            if (proc.line == 0 or file.procedures.contains(proc.name)) return error.UnsupportedCoverage;
            try file.procedures.put(staged.arena, proc.name, proc.line);
        }
        try staged.files.put(staged.arena, name, file);
    }
    const id = test_select.split(admission.id) orelse return error.UnsupportedCoverage;
    const file = staged.files.get(relative(id.file)) orelse return error.UnsupportedCoverage;
    if (!std.mem.eql(u8, admission.path, (try std.fs.path.resolve(staged.arena, &.{ root, id.file }))) or
        admission.assertion.start >= admission.assertion.end or admission.assertion.end > file.source.text.len or
        admission.definition.start >= admission.definition.end or admission.definition.end > file.source.text.len or
        !file.executable.contains(file.source.position(admission.assertion.start).line) or
        !uniquelyOwnedProcedureLine(file, id.name, file.source.position(admission.definition.start).line)) return error.UnsupportedCoverage;
    try staged.collection.map.put(staged.arena, admission.id, .missing);
    self.* = staged;
}

/// Commit exactly the observed assertion line and procedure entry only after
/// the external worker has validated the full receipt and been reaped. A
/// missing/failed/replayed observation is incomplete, never uncovered.
pub fn observeSelected(self: *Coverage, admission: selected_worker.Admission, request: selected_worker.Request, receipt: selected_worker.Receipt) !void {
    const status = self.collection.map.getPtr(admission.id) orelse {
        self.incomplete = true;
        return;
    };
    if (self.incomplete or status.* != .missing) {
        self.incomplete = true;
        return;
    }
    request.matches(admission) catch {
        self.incomplete = true;
        return;
    };
    var session: selected_worker.Session = .{ .request = request, .plan = admission.plan };
    session.finish(receipt.header, receipt.bits, receipt.counters, true, "", "") catch {
        self.incomplete = true;
        return;
    };
    const id = test_select.split(admission.id) orelse {
        self.incomplete = true;
        return;
    };
    const file = self.files.get(relative(id.file)) orelse {
        self.incomplete = true;
        return;
    };
    const line = file.source.position(admission.assertion.start).line;
    const entry = file.source.position(admission.definition.start).line;
    if (!file.executable.contains(line) or !uniquelyOwnedProcedureLine(file, id.name, entry)) {
        self.incomplete = true;
        return;
    }
    try self.hit(file, line, admission.id);
    if (self.incomplete) return;
    try file.procedure_hits.put(self.arena, entry, {});
    file.observed = true;
    status.* = .complete;
}

pub fn discover(self: *Coverage, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, outer: ?runner_scratch.Context, own: ?runner_scratch.Context) !void {
    self.root = std.process.currentPathAlloc(io, self.arena) catch return error.UnsupportedCoverage;
    var discovery = try Discovery.init(self.arena, io, err);
    const scope: ?runner_scratch.Context = if (outer) |context| if (context.descendant(self.root) != null) context else own else own;
    const paths = try discovery.coverageScripts(scope);
    // First complete authenticated default discovery and all required includes.
    // Coverage patterns affect reporting only, never those discovery errors.
    self.exclude_patterns = try discovery.coverageExcludes();
    var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch.deinit();
    for (paths) |path| {
        _ = scratch.reset(.retain_capacity);
        const work = scratch.allocator();
        const absolute = try std.fs.path.resolve(work, &.{ self.root, path });
        if (self.excluded(self.display(absolute))) continue;
        const text = std.Io.Dir.cwd().readFileAlloc(io, path, work, .limited(zxsh.max_source_bytes)) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.UnsupportedCoverage,
        };
        const loading = zxsh.loader.load(work, io, self.root, path, text, env.get("XSH_MODULE_PATH")) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.UnsupportedCoverage,
        };
        const loaded = switch (loading) {
            .loaded => |graph| graph,
            .project_error => return error.UnsupportedCoverage,
        };
        for (loaded.files, loaded.source.files, loaded.parsed) |file, source, parsed| {
            if (file.invalid_utf8_offset != null or file.embedded != null or parsed.diagnostics.len != 0)
                return error.UnsupportedCoverage;
            for (file.imports) |target| switch (target) {
                .module, .standard => {},
                else => return error.UnsupportedCoverage,
            };
            if (self.excluded(self.display(file.absolute))) continue;
            _ = try self.registerLoaded(loaded, file.absolute, file.text, source.start, parsed.program orelse return error.UnsupportedCoverage);
        }
    }
}

fn registerLoaded(self: *Coverage, loaded: zxsh.loader.Loaded, absolute: Id, text: Id, origin: u32, nodes: zxsh.ast.Program) !*File {
    const has_entry = for (nodes.stmts) |decl| {
        if (decl.kind != .func and decl.kind != .use and decl.kind != .type_decl) break true;
    } else false;
    const facts = if (has_entry) try child_run.sourceFacts(self.arena, loaded) else null;
    return self.register(self.display(absolute), text, origin, nodes, facts);
}

fn fileOf(files: []const @import("source.zig").File, offset: u32) usize {
    var lo: usize = 0;
    var hi = files.len;
    while (hi - lo > 1) {
        const mid = lo + (hi - lo) / 2;
        if (files[mid].start <= offset) lo = mid else hi = mid;
    }
    return lo;
}

pub fn identity(arena: Allocator, plan: zxsh.coverage_sites.Plan, loaded: zxsh.loader.Loaded) ![64]u8 {
    const inputs = try arena.alloc(zxsh.coverage_sites.File, loaded.files.len);
    defer arena.free(inputs);
    for (loaded.files, inputs) |source, *input|
        input.* = .{ .path = source.absolute, .text = source.text };
    return std.fmt.bytesToHex(plan.fingerprint(inputs), .lower);
}

fn usesOtherImage(op: zxsh.ir.Op) bool {
    return switch (op) {
        .test_script, .test_script_io, .run, .run_stream, .run_pipeline_capture,
        .module_load, .module_check, .module_call, .module_value, .module_get, .module_callable,
        => true,
        else => false,
    };
}

test "unmeasured child and dynamic module dispatch both refuse coverage" {
    for ([_]zxsh.ir.Op{ .test_script, .test_script_io, .run, .run_stream, .module_call })
        |op| try std.testing.expect(usesOtherImage(op));
    try std.testing.expect(!usesOtherImage(.call));
}

pub fn bind(self: *Coverage, path: Id, prep: *zxsh.CoveragePreparation, program: zxsh.ir.Program, selected: anytype) !bool {
    if (selected.len == 0 or self.plans.contains(relative(path))) return false;
    // A dynamic module or child uses another code image; its activity must
    // not be presented as uncovered source or as a complete coverage trace.
    for (program.code) |instruction| if (usesOtherImage(instruction.op)) return false;
    const loaded = prep.loaded orelse return false;
    // Excluded source roots need not be parsed merely to measure zeroes.
    // When preparation has actually loaded one for a selected execution,
    // require the same strict site-plan admission as any other source.
    for (loaded.files, loaded.source.files, loaded.parsed) |source, range, parsed| {
        const display_path = self.display(source.absolute);
        if (!self.excluded(display_path) or self.files.contains(display_path)) continue;
        if (source.invalid_utf8_offset != null or source.embedded != null or parsed.diagnostics.len != 0) return false;
        for (source.imports) |target| switch (target) {
            .module, .standard => {},
            else => return false,
        };
        _ = self.registerLoaded(loaded, source.absolute, source.text, range.start, parsed.program orelse return false) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return false,
        };
    }
    for (program.code) |instruction| if (instruction.op == .run_capture) {
        const span = program.spans[instruction.span];
        const index = fileOf(loaded.source.files, span.start);
        const range = loaded.source.files[index];
        const file = self.files.get(self.display(loaded.files[index].absolute)) orelse return false;
        if (span.start >= range.end or !file.direct_runs.contains(span.start - range.start)) return false;
    };
    if (self.path != null) {
        // Rust includes observed import lines in JSON even when they are
        // deliberately not executable denominator lines. No test-site PC can
        // stand in for those observations, so admit text only for now.
        for (loaded.parsed) |parsed| {
            const ast = parsed.program orelse return false;
            for (ast.stmts) |statement| {
                if (statement.kind != .func) return error.UnsupportedJsonSites;
                for (statement.kind.func.body.stmts) |body_statement| {
                    if (body_statement.kind == .let and body_statement.kind.let.name == null)
                        return error.UnsupportedJsonSites;
                }
            }
        }
    }
    const raw = prep.recorder.finish(program.code.len) catch return false;
    const bytes = raw.traceSize();
    const branch_pcs = try raw.branchPcs(self.arena);
    if (branch_pcs.len != 0 and raw.code_len > zxsh.coverage_sites.max_sites) return false;
    const result_bytes = bytes + branch_pcs.len * @sizeOf(u64);
    if (result_bytes > self.remaining_bytes / selected.len or raw.sites.len > self.remaining_sites) return false;
    self.remaining_bytes -= result_bytes * selected.len;
    self.remaining_sites -= raw.sites.len;
    const files = try self.arena.alloc(*File, loaded.files.len);
    for (loaded.files, files) |source, *target| {
        const file = self.files.get(self.display(source.absolute)) orelse return false;
        if (!std.mem.eql(u8, file.source.text, source.text)) return false;
        target.* = file;
    }
    const sites = try self.arena.alloc(Site, raw.sites.len);
    var statement_offsets: std.AutoHashMapUnmanaged(u32, void) = .empty;
    defer statement_offsets.deinit(std.heap.page_allocator);
    const Target = struct { yes: ?u32 = null, no: ?u32 = null };
    var branch_targets: std.AutoHashMapUnmanaged(u32, Target) = .empty;
    defer branch_targets.deinit(std.heap.page_allocator);
    var decisions: std.AutoHashMapUnmanaged(u32, ?u32) = .empty;
    defer decisions.deinit(std.heap.page_allocator);
    for (raw.sites) |site| {
        if (site.kind == .statement) {
            try statement_offsets.put(std.heap.page_allocator, site.span.start, {});
            if (program.code[site.pc].op == .branch) {
                const item = try decisions.getOrPut(std.heap.page_allocator, site.span.start);
                if (!item.found_existing) item.value_ptr.* = site.pc else if (item.value_ptr.* != site.pc) item.value_ptr.* = null;
            }
        }
        if (site.kind == .if_true or site.kind == .if_false) {
            const item = try branch_targets.getOrPut(std.heap.page_allocator, site.span.start);
            if (!item.found_existing) item.value_ptr.* = .{};
            const target = if (site.kind == .if_true) &item.value_ptr.yes else &item.value_ptr.no;
            // The narrow monomorphic branch must have one target per arm.
            if (target.* != null) return false;
            target.* = site.pc;
        }
    }
    for (raw.sites, sites) |site, *target| {
        const index = fileOf(loaded.source.files, site.span.start);
        const range = loaded.source.files[index];
        const file = files[index];
        if (site.span.start >= range.end) return false;
        const local = localSpan(file, range.start, site.span) catch return false;
        const line = file.source.position(local.start).line;
        var empty_test: ?Id = null;
        var branch: ?*Branch = null;
        var counter: usize = 0;
        switch (site.kind) {
            .statement => if (!file.executable.contains(line)) return false,
            .procedure => {
                const definition = file.definitions.get(local.start) orelse return false;
                for (definition.required) |start| if (!statement_offsets.contains(range.start + start)) return false;
                empty_test = definition.empty_test;
                if (definition.branch) |start| {
                    const arms = branch_targets.get(range.start + start) orelse return false;
                    if (arms.yes == null or arms.no == null or arms.yes.? == arms.no.?) return false;
                }
            },
            .if_true, .if_false => {
                branch = file.branches.get(local.start) orelse return false;
                if (branch.?.span.end != local.end) return false;
                const arms = branch_targets.get(site.span.start) orelse return false;
                const yes = arms.yes orelse return false;
                const no = arms.no orelse return false;
                if (yes == no) return false;
                // Independently verify that an actual .branch instruction
                // at the source condition points to these two exact PCs.
                const condition_start = range.start + branch.?.condition.start;
                const actual = (decisions.get(condition_start) orelse return false) orelse return false;
                const owner = for (program.functions) |func| {
                    if (actual >= func.code.start and actual - func.code.start < func.code.len) break func.code;
                } else return false;
                const decision = program.code[actual];
                if (decision.b >= owner.len or decision.c >= owner.len or owner.start + decision.b != yes or owner.start + decision.c != no)
                    return false;
                var lo: usize = 0;
                var hi = branch_pcs.len;
                while (lo < hi) {
                    const mid = lo + (hi - lo) / 2;
                    if (branch_pcs[mid] < site.pc) lo = mid + 1 else hi = mid;
                }
                if (lo == branch_pcs.len or branch_pcs[lo] != site.pc) return false;
                counter = lo;
            },
        }
        target.* = .{ .pc = site.pc, .file = file, .line = line, .kind = site.kind, .empty_test = empty_test, .branch = branch, .counter = counter };
    }
    for (selected) |selection| {
        try self.collection.map.put(self.arena, selection.id, .missing);
        const entry = self.files.get(relative(path)) orelse return false;
        if (entry.direct_tests.get(selection.name)) |child_path| {
            const child = self.files.get(child_path) orelse return false;
            if (child.child_facts == null) return false;
            try self.children.put(self.arena, selection.id, child);
        }
    }
    try self.plans.put(self.arena, relative(path), .{
        .files = files,
        .sites = sites,
        .bytes = bytes,
        .fingerprint = try identity(self.arena, raw, loaded),
        .mask = try raw.pcMask(self.arena),
        .branch_pcs = branch_pcs,
    });
    return true;
}

pub fn sourceHash(self: *Coverage, path: Id) Id {
    return &self.plans.getPtr(relative(path)).?.fingerprint;
}

pub fn childPath(self: *Coverage, id: Id) ?Id {
    const child = self.children.get(id) orelse return null;
    return child.source.path;
}

pub fn branchCount(self: *Coverage, path: Id) usize {
    return self.plans.getPtr(relative(path)).?.branch_pcs.len;
}

pub fn traceSize(self: *Coverage, path: Id) usize {
    return self.plans.getPtr(relative(path)).?.bytes;
}

fn hit(self: *Coverage, file: *File, line: u32, id: Id) !void {
    if (self.incomplete) return;
    const entry = try file.lines.getOrPut(self.arena, line);
    if (!entry.found_existing) entry.value_ptr.* = .empty;
    const tests = entry.value_ptr;
    if (tests.getLastOrNull()) |last| if (std.mem.eql(u8, last, id)) return;
    if (self.remaining_hits == 0 or id.len > self.remaining_id_bytes) {
        self.incomplete = true;
        return;
    }
    self.remaining_hits -= 1;
    self.remaining_id_bytes -= id.len;
    try tests.append(self.arena, id);
}

fn spanMatches(file: *const File, observed: child_wire.Span, expected: Span) bool {
    return std.mem.eql(u8, observed.file, file.source.path) and observed.start_offset == expected.start and observed.end_offset == expected.end and
        observed.start_line == file.source.position(expected.start).line and observed.end_line == file.source.position(expected.end).line;
}

/// Validate the complete native receipt against the discovered source before
/// changing any report. A child that reports a different source revision,
/// foreign identity, unsupported event, or incomplete trace is not coverage.
fn observeChild(self: *Coverage, file: *File, id: Id, payload: Id) !void {
    var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch.deinit();
    const temporary = scratch.allocator();
    const rows = try child_wire.decode(temporary, payload);
    const facts = file.child_facts orelse return error.UnsupportedCoverage;
    if (rows.len < 2 or rows[0].kind != .@"source.file") return error.UnsupportedCoverage;
    const header = rows[0];
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(file.source.text, &digest, .{});
    const digest_text = std.fmt.bytesToHex(digest, .lower);
    if (!std.mem.eql(u8, header.file.?, file.source.path) or header.line_count.? != file.source.position(@intCast(file.source.text.len)).line or
        !std.mem.eql(u8, header.source_digest orelse return error.UnsupportedCoverage, &digest_text))
        return error.UnsupportedCoverage;
    var statements: std.AutoHashMapUnmanaged(u32, Span) = .empty;
    var visited: std.AutoHashMapUnmanaged(u32, void) = .empty;
    var procedures: std.AutoHashMapUnmanaged(u32, void) = .empty;
    var iter = facts.statements.valueIterator();
    while (iter.next()) |span| {
        if (statements.contains(span.start)) return error.UnsupportedCoverage;
        try statements.put(temporary, span.start, span.*);
    }
    for (rows[1..]) |row| switch (row.kind) {
        .@"coverage.statement" => {
            const span = row.source_span.?;
            const expected = statements.get(span.start_offset) orelse return error.UnsupportedCoverage;
            if (!spanMatches(file, span, expected) or !file.executable.contains(span.start_line) or visited.contains(span.start_offset))
                return error.UnsupportedCoverage;
            try visited.put(temporary, span.start_offset, {});
        },
        .@"pure.enter", .@"proc.enter" => {
            const span = row.definition_span.?;
            const expected = facts.procedures.get(span.start_offset) orelse return error.UnsupportedCoverage;
            if (row.kind != expected.kind or !std.mem.eql(u8, row.name.?, expected.name) or row.source_span != null or
                !spanMatches(file, span, expected.span) or procedures.contains(span.start_offset))
                return error.UnsupportedCoverage;
            try procedures.put(temporary, span.start_offset, {});
        },
        else => return error.UnsupportedCoverage,
    };
    if (visited.count() == 0) return error.UnsupportedCoverage;
    file.observed = true;
    for (rows[1..]) |row| switch (row.kind) {
        .@"coverage.statement" => try self.hit(file, row.source_span.?.start_line, id),
        .@"pure.enter", .@"proc.enter" => try file.procedure_hits.put(self.arena, row.definition_span.?.start_line, {}),
        else => unreachable,
    };
}

pub fn observe(self: *Coverage, id: Id, bits: []const u8, child_payload: Id, branch_counts: []const u64, branch_success: bool) !void {
    const selected = test_select.split(id).?;
    const plan = self.plans.get(relative(selected.file)).?;
    if (bits.len != plan.bytes or branch_counts.len != plan.branch_pcs.len or (branch_counts.len != 0 and !branch_success)) {
        self.incomplete = true;
        return;
    }
    for (bits, plan.mask) |reported, measured| if (reported & ~measured != 0) {
        self.incomplete = true;
        return;
    };
    for (plan.branch_pcs, branch_counts) |pc, count| {
        const marked = bits[pc / 8] & (@as(u8, 1) << @as(u3, @truncate(pc))) != 0;
        if (marked != (count != 0)) {
            self.incomplete = true;
            return;
        }
    }
    if (self.children.get(id)) |child| {
        self.observeChild(child, id, child_payload) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                self.incomplete = true;
                return;
            },
        };
    } else if (child_payload.len != 0) {
        self.incomplete = true;
        return;
    }
    for (plan.files) |file| file.observed = true;
    const has_statements = for (plan.sites) |site| {
        if (site.kind == .statement and bits[site.pc / 8] & (@as(u8, 1) << @as(u3, @truncate(site.pc))) != 0)
            break true;
    } else false;
    for (plan.sites) |site| {
        if (bits[site.pc / 8] & (@as(u8, 1) << @as(u3, @truncate(site.pc))) == 0) continue;
        switch (site.kind) {
            .statement => try self.hit(site.file, site.line, id),
            .if_true, .if_false => {
                const branch = site.branch.?;
                const count = if (site.kind == .if_true) &branch.arms.@"arm:0" else &branch.arms.@"else";
                count.* = std.math.add(u64, count.*, branch_counts[site.counter]) catch {
                    self.incomplete = true;
                    return;
                };
            },
            .procedure => {
                try site.file.procedure_hits.put(self.arena, site.line, {});
                // The Rust collector uses the entered definition's line when
                // a complete trace has no statement events. Apply that only
                // to the selected, verified single-line empty test, and only
                // when its actual entry PC was observed.
                if (!has_statements) {
                    if (site.empty_test) |name| {
                        if (std.mem.eql(u8, name, selected.name) and std.mem.eql(u8, site.file.source.path, relative(selected.file)))
                            try self.hit(site.file, site.line, id);
                    }
                }
            },
        }
    }
    self.collection.map.getPtr(id).?.* = .complete;
}

const Totals = struct {
    covered_lines: usize = 0,
    covered_procs: usize = 0,
    executable_lines: usize = 0,
    fused_branch_points: usize = 0,
    total_procs: usize = 0,
};

const FileReport = struct {
    branches: []const BranchReport = &.{},
    category: []const u8 = "root",
    covered_branch_arms: usize = 0,
    covered_lines: usize = 0,
    covered_procs: usize = 0,
    denominator_basis: []const u8 = "ast",
    executable_line_numbers: []const u32,
    executable_lines: usize,
    file: Id,
    fused_branch_points: usize = 0,
    line_tests: std.json.ArrayHashMap([]const Id) = .{},
    total_branch_arms: usize = 0,
    total_procs: usize,
};

const Order = struct {
    keys: []const Id,

    pub fn lessThan(order: Order, a: usize, b: usize) bool {
        return std.mem.lessThan(u8, order.keys[a], order.keys[b]);
    }
};

fn idLessThan(_: void, a: Id, b: Id) bool {
    return std.mem.lessThan(u8, a, b);
}

fn render(self: *Coverage) ![]const u8 {
    self.files.sort(Order{ .keys = self.files.keys() });
    self.collection.map.sort(Order{ .keys = self.collection.map.keys() });
    var observed: usize = 0;
    var totals: Totals = .{};
    var count: usize = 0;
    for (self.files.values()) |file| count += @intFromBool(file.reported);
    const reports = try self.arena.alloc(FileReport, count);
    var index: usize = 0;
    for (self.files.keys(), self.files.values()) |path, file| {
        if (!file.reported) continue;
        const report = &reports[index];
        index += 1;
        const counts = file.counts();
        const executable_lines = try self.arena.dupe(u32, file.executable.keys());
        std.mem.sort(u32, executable_lines, {}, std.sort.asc(u32));
        report.* = .{
            .file = path,
            .executable_line_numbers = executable_lines,
            .executable_lines = counts.executable_lines,
            .covered_lines = counts.covered_lines,
            .total_procs = counts.total_procs,
            .covered_procs = counts.covered_procs,
        };
        const branches = try self.arena.alloc(BranchReport, file.branches.count());
        var branch_it = file.branches.valueIterator();
        var branch_index: usize = 0;
        while (branch_it.next()) |branch| : (branch_index += 1) {
            const value = branch.*;
            branches[branch_index] = .{
                .arms = value.arms,
                .start_offset = value.span.start,
                .end_offset = value.span.end,
                .line = file.source.position(value.span.start).line,
            };
            report.covered_branch_arms += @as(usize, @intFromBool(value.arms.@"arm:0" != 0)) + @as(usize, @intFromBool(value.arms.@"else" != 0));
            report.total_branch_arms += 2;
        }
        std.mem.sort(BranchReport, branches, {}, struct {
            fn less(_: void, a: BranchReport, b: BranchReport) bool {
                return a.start_offset < b.start_offset;
            }
        }.less);
        report.branches = branches;
        for (file.lines.keys(), file.lines.values()) |line, tests| {
            std.mem.sort(Id, tests.items, {}, idLessThan);
            try report.line_tests.map.put(self.arena, try std.fmt.allocPrint(self.arena, "{d}", .{line}), tests.items);
        }
        report.line_tests.map.sort(Order{ .keys = report.line_tests.map.keys() });
        observed += @intFromBool(file.observed);
        totals.covered_lines += report.covered_lines;
        totals.covered_procs += report.covered_procs;
        totals.total_procs += report.total_procs;
        totals.executable_lines += report.executable_lines;
    }
    return std.json.Stringify.valueAlloc(self.arena, .{
        .source_coverage = reports,
        .source_scope = .{ .files = reports.len, .observed_files = observed },
        .source_totals_by_basis = .{ .ast = totals, .lines = Totals{} },
        .test_collection = self.collection,
        .unavailable_sources = [0]std.json.Value{},
        .unobserved_children_possible = true,
    }, .{ .whitespace = .indent_2 });
}

/// Text and JSON derive their totals from the same verified collection.
pub fn writeText(self: *Coverage, out: *std.Io.Writer) !?Id {
    if (self.incomplete) return "coverage trace missing or too large";
    var report: coverage_report.Report = .{};
    for (self.files.keys(), self.files.values()) |path, file| {
        if (!file.reported) continue;
        report.add(.{
            .file = path,
            .counts = file.counts(),
            .observed = file.observed,
        });
    }
    var complete: usize = 0;
    for (self.collection.map.values()) |status| complete += @intFromBool(status == .complete);
    try report.write(out, complete, self.collection.map.count() - complete);
    return null;
}

extern "c" fn strerror(c_int) [*:0]const u8;

fn writeFailure(self: Coverage, path: Id, code: std.posix.E) !?[]const u8 {
    const number = @intFromEnum(code);
    const message = try std.fmt.allocPrint(self.arena, "failed to write coverage JSON '{s}': {s} (os error {d})", .{ path, std.mem.span(strerror(@intCast(number))), number });
    return message;
}

/// A report failure belongs to the run. Its message lives in the supervisor
/// arena or static storage, with no change to the recorded case outcomes.
pub fn write(self: *Coverage, io: std.Io) !?[]const u8 {
    const path = self.path orelse return null;
    if (self.incomplete) return "coverage trace missing or too large";
    const report = try self.render();
    if (std.fs.path.dirname(path)) |parent| {
        std.Io.Dir.cwd().createDirPath(io, parent) catch |err| {
            const message = try std.fmt.allocPrint(self.arena, "failed to create coverage JSON directory '{s}': {s}", .{ parent, @errorName(err) });
            return message;
        };
    }
    const target = try self.arena.dupeSentinel(u8, path, 0);
    const fd = std.c.open(target, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .CLOEXEC = true, .NONBLOCK = true }, @as(std.c.mode_t, 0o666));
    if (fd < 0) return self.writeFailure(path, std.posix.errno(fd));
    defer _ = std.c.close(fd);
    for ([_][]const u8{ report, "\n" }) |part| {
        var rest = part;
        while (rest.len != 0) {
            const n = std.c.write(fd, rest.ptr, rest.len);
            switch (std.posix.errno(n)) {
                .SUCCESS => if (n == 0) return self.writeFailure(path, .IO) else {
                    rest = rest[@intCast(n)..];
                },
                .INTR => continue,
                else => |code| return self.writeFailure(path, code),
            }
        }
    }
    return null;
}

test "direct child receipt rejects mismatched revision, span and duplicate before mutating report" {
    // This is a synthetic validation control, not an execution receipt.
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const text = "assert true\n";
    const path = "child.xsh";
    var coverage: Coverage = .{ .arena = arena };
    var facts: child_run.Facts = .{};
    try facts.statements.put(arena, 7, .{ .start = 0, .end = 12 });
    var file: File = .{
        .source = try zxsh.Source.init(arena, path, text),
        .child_facts = facts,
    };
    try file.executable.put(arena, 1, {});
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(text, &digest, .{});
    const digest_text = std.fmt.bytesToHex(digest, .lower);
    var valid: std.Io.Writer.Allocating = .init(arena);
    defer valid.deinit();
    try child_wire.writeRow(&valid.writer, .{ .kind = .@"source.file", .file = path, .line_count = 2, .source_digest = &digest_text });
    const fragment = valid.written().len;
    const statement: child_wire.Row = .{
        .kind = .@"coverage.statement",
        .count = 1,
        .source_span = .{ .file = path, .start_offset = 0, .end_offset = 12, .start_line = 1, .end_line = 2 },
    };
    try child_wire.writeRow(&valid.writer, statement);
    const accepted = try arena.dupe(u8, valid.written());
    try child_wire.writeRow(&valid.writer, statement);
    try std.testing.expectError(error.UnsupportedCoverage, coverage.observeChild(&file, "tests/sample.xsh::test_child", valid.written()));
    try std.testing.expect(!file.observed);
    const changed = try arena.dupe(u8, accepted);
    const digest_start = std.mem.indexOf(u8, changed, &digest_text).?;
    changed[digest_start] = if (changed[digest_start] == '0') '1' else '0';
    try std.testing.expectError(error.UnsupportedCoverage, coverage.observeChild(&file, "tests/sample.xsh::test_child", changed));
    try std.testing.expect(!file.observed);
    var malformed: std.Io.Writer.Allocating = .init(arena);
    defer malformed.deinit();
    try malformed.writer.writeAll(accepted[0..fragment]);
    var wrong_span = statement;
    wrong_span.source_span.?.end_offset = 11;
    try child_wire.writeRow(&malformed.writer, wrong_span);
    try std.testing.expectError(error.UnsupportedCoverage, coverage.observeChild(&file, "tests/sample.xsh::test_child", malformed.written()));
    try std.testing.expect(!file.observed);
    try coverage.observeChild(&file, "tests/sample.xsh::test_child", accepted);
    try std.testing.expect(file.observed);
    try std.testing.expectEqual(@as(usize, 1), file.lines.count());
}

test "branch target counts preserve multiplicity and refuse bitmap disagreement" {
    // Synthetic protocol controls: no actual execution is claimed here.
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const path = "tests/branch.xsh";
    var coverage: Coverage = .{ .arena = arena };
    var file: File = .{ .source = try zxsh.Source.init(arena, path, "if flag { return 1 } else { return 2 }\n") };
    var branch: Branch = .{ .span = .{ .start = 0, .end = 38 }, .condition = .{ .start = 3, .end = 7 } };
    try file.branches.put(arena, 0, &branch);
    try coverage.files.put(arena, path, &file);
    const measured = [_]Site{
        .{ .pc = 1, .file = &file, .line = 1, .kind = .if_true, .branch = &branch, .counter = 0 },
        .{ .pc = 4, .file = &file, .line = 1, .kind = .if_false, .branch = &branch, .counter = 1 },
    };
    try coverage.plans.put(arena, path, .{
        .files = &.{&file},
        .sites = &measured,
        .bytes = 1,
        .fingerprint = undefined,
        .mask = &.{0b00010010},
        .branch_pcs = &.{ 1, 4 },
    });
    const first = "tests/branch.xsh::test_repeat";
    const next = "tests/branch.xsh::test_bad";
    try coverage.collection.map.put(arena, first, .missing);
    try coverage.collection.map.put(arena, next, .missing);
    try coverage.observe(first, &.{0b00010010}, "", &.{ 2, 1 }, true);
    try std.testing.expectEqual(@as(u64, 2), branch.arms.@"arm:0");
    try std.testing.expectEqual(@as(u64, 1), branch.arms.@"else");
    try std.testing.expect(coverage.collection.map.get(first).? == .complete);
    try coverage.observe(next, &.{0b00010010}, "", &.{ 3, 0 }, true);
    try std.testing.expect(coverage.incomplete);
    try std.testing.expect(coverage.collection.map.get(next).? == .missing);
    try std.testing.expectEqual(@as(u64, 2), branch.arms.@"arm:0");
    try std.testing.expectEqual(@as(u64, 1), branch.arms.@"else");
}

test "coverage root exclusion retains nonselected rows and real collection" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var coverage: Coverage = .{ .arena = arena, .root = "/project", .exclude_patterns = "excluded/**\ntests/main.xsh" };
    try std.testing.expect(coverage.excluded("excluded/file.xsh"));
    try std.testing.expect(coverage.excluded("./tests/main.xsh"));
    try std.testing.expect(!coverage.excluded("nested/tests/main.xsh"));
    try std.testing.expect(!coverage.excluded("/outside/excluded/file.xsh"));
    var all = coverage;
    all.exclude_patterns = "**";
    try std.testing.expect(all.excluded("tests/main.xsh"));
    try std.testing.expect(!all.excluded("../external/helper.xsh"));
    try std.testing.expect(!all.excluded("/outside/external/helper.xsh"));

    var selected: File = .{ .source = try zxsh.Source.init(arena, "tests/main.xsh", "test test_pass { assert true }\n"), .reported = false };
    try selected.executable.put(arena, 1, {});
    var kept: File = .{ .source = try zxsh.Source.init(arena, "lib/kept.xsh", "pure kept() -> Int { return 1 }\n") };
    try kept.executable.put(arena, 1, {});
    try coverage.files.put(arena, selected.source.path, &selected);
    try coverage.files.put(arena, kept.source.path, &kept);
    const measured = [_]Site{.{ .pc = 0, .file = &selected, .line = 1, .kind = .statement }};
    const id = "tests/main.xsh::test_pass";
    try coverage.plans.put(arena, "tests/main.xsh", .{
        .files = &.{&selected},
        .sites = &measured,
        .bytes = 1,
        .fingerprint = @splat('0'),
        .mask = &.{1},
        .branch_pcs = &.{},
    });
    try coverage.collection.map.put(arena, id, .missing);
    try coverage.observe(id, &.{1}, "", &.{}, true);
    try std.testing.expect(selected.observed);
    try std.testing.expectEqual(@as(usize, 1), selected.lines.count());

    const rendered = try coverage.render();
    const value = try std.json.parseFromSlice(std.json.Value, arena, rendered, .{});
    const scope = value.value.object.get("source_scope").?.object;
    try std.testing.expectEqual(@as(i64, 1), scope.get("files").?.integer);
    try std.testing.expectEqual(@as(i64, 0), scope.get("observed_files").?.integer);
    const rows = value.value.object.get("source_coverage").?.array.items;
    try std.testing.expectEqual(@as(usize, 1), rows.len);
    try std.testing.expectEqualStrings("lib/kept.xsh", rows[0].object.get("file").?.string);
    try std.testing.expectEqualStrings("complete", value.value.object.get("test_collection").?.object.get(id).?.string);
}
