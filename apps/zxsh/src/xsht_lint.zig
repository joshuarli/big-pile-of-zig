const std = @import("std");
const ast = @import("ast.zig");
const host = @import("host.zig");
const types = @import("types.zig");
const Type = types.Type;
const zxsh = @import("zxsh.zig");
const fmt = @import("xsht_format.zig");
const proof = @import("xsht_proof.zig");
const collect = @import("xsht_collect.zig");
const conditional = @import("xsht_conditional.zig");
const scopes = @import("xsht_scopes.zig");
const syntax = @import("xsht_syntax.zig");
const arms = @import("xsht_arms.zig");
const wait_until = @import("xsht_wait_until.zig");
const lexer = @import("lexer.zig");
const KeyedRules = @import("xsht_discovery.zig").KeyedRules;
const command_signature = @import("command_signature.zig");
const Span = @import("source.zig").Span;
const scalarCount = @import("source.zig").scalarCount;
const Edit = zxsh.diag.SourceEdit;

pub fn blocksLint(finding: zxsh.diag.Diagnostic) bool {
    return finding.severity != .note and !(finding.severity == .warn and std.mem.eql(u8, finding.code, "lint.path-constructor"));
}

fn isEmbeddedCommandLiteral(expr: *const ast.Expr) bool {
    return switch (expr.kind) {
        .int, .float, .uint, .duration, .regex, .string, .env_string, .path, .glob_literal, .bytes, .null, .boolean, .fstring, .fpath => true,
        else => false,
    };
}

const TypeShapeComparer = struct {
    const Pair = struct { left: Type, right: Type };

    forward: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    reverse: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    seen: std.AutoHashMapUnmanaged(Pair, void) = .empty,

    fn equal(self: *TypeShapeComparer, arena: std.mem.Allocator, left: Type, left_facts: *const zxsh.check.Facts, right: Type, right_facts: *const zxsh.check.Facts) error{OutOfMemory}!bool {
        return self.equalAt(arena, left, left_facts, right, right_facts, 0);
    }

    fn variableEqual(self: *TypeShapeComparer, arena: std.mem.Allocator, left: u32, right: u32) error{OutOfMemory}!bool {
        if (self.forward.get(left)) |existing| return existing == right;
        if (self.reverse.contains(right)) return false;
        try self.forward.put(arena, left, right);
        try self.reverse.put(arena, right, left);
        return true;
    }

    fn equalAt(self: *TypeShapeComparer, arena: std.mem.Allocator, left: Type, left_facts: *const zxsh.check.Facts, right: Type, right_facts: *const zxsh.check.Facts, depth: usize) error{OutOfMemory}!bool {
        std.debug.assert(depth <= types.max_type_depth);
        if (depth > types.max_type_depth) return false;
        if (left == .poison or right == .poison) return left == right;
        const pair: Pair = .{ .left = left, .right = right };
        if (self.seen.contains(pair)) return true;
        const left_desc = left_facts.table.desc(left);
        const right_desc = right_facts.table.desc(right);
        if (std.meta.activeTag(left_desc) != std.meta.activeTag(right_desc)) return false;
        const same = switch (left_desc) {
            .bounded => |r| std.meta.eql(r, right_desc.bounded),
            .scalar => left == right,
            .variable => |left_variable| try self.variableEqual(arena, left_variable, right_desc.variable),
            .module_handle => |left_handle| left_handle == right_desc.module_handle,
            .loaded_module => true,
            .module_callable => |left_method| left_method.contract == right_desc.module_callable.contract and left_method.index == right_desc.module_callable.index,
            .function_ref => |left_function| left_function == right_desc.function_ref,
            .callable => |left_callable| blk: {
                const right_callable = right_desc.callable;
                if (left_callable.pure != right_callable.pure or left_callable.effects != right_callable.effects or left_callable.params.len != right_callable.params.len) break :blk false;
                if (!try self.equalAt(arena, left_callable.ret, left_facts, right_callable.ret, right_facts, depth + 1)) break :blk false;
                for (left_callable.params, right_callable.params) |left_param, right_param| {
                    if (!std.mem.eql(u8, left_param.name, right_param.name)) break :blk false;
                    if (!try self.equalAt(arena, left_param.ty, left_facts, right_param.ty, right_facts, depth + 1)) break :blk false;
                }
                break :blk true;
            },
            .list => |left_item| try self.equalAt(arena, left_item, left_facts, right_desc.list, right_facts, depth + 1),
            .nonempty => |left_item| try self.equalAt(arena, left_item, left_facts, right_desc.nonempty, right_facts, depth + 1),
            .stream => |left_item| try self.equalAt(arena, left_item, left_facts, right_desc.stream, right_facts, depth + 1),
            .set => |left_item| try self.equalAt(arena, left_item, left_facts, right_desc.set, right_facts, depth + 1),
            .result => |left_item| try self.equalAt(arena, left_item, left_facts, right_desc.result, right_facts, depth + 1),
            .optional => |left_item| try self.equalAt(arena, left_item, left_facts, right_desc.optional, right_facts, depth + 1),
            .map => |left_map| try self.equalAt(arena, left_map.key, left_facts, right_desc.map.key, right_facts, depth + 1) and try self.equalAt(arena, left_map.value, left_facts, right_desc.map.value, right_facts, depth + 1),
            .typed_result => |left_result| try self.equalAt(arena, left_result.item, left_facts, right_desc.typed_result.item, right_facts, depth + 1) and try self.equalAt(arena, left_result.failure, left_facts, right_desc.typed_result.failure, right_facts, depth + 1),
            .error_family => |left_family| blk: {
                const right_family = right_desc.error_family;
                if ((left_family.module == null) != (right_family.module == null)) break :blk false;
                if (left_family.module) |left_module| if (left_module != right_family.module.?) break :blk false;
                break :blk std.mem.eql(u8, left_family.name, right_family.name);
            },
            .enumeration => |left_enum| left_enum.module == right_desc.enumeration.module and std.mem.eql(u8, left_enum.name, right_desc.enumeration.name),
            .cli_reset_list => |left_list| try self.equalAt(arena, left_list.members[0], left_facts, right_desc.cli_reset_list.members[0], right_facts, depth + 1) and try self.equalAt(arena, left_list.members[1], left_facts, right_desc.cli_reset_list.members[1], right_facts, depth + 1),
            .nominal_record => |left_record| left_record.module == right_desc.nominal_record.module and std.mem.eql(u8, left_record.name, right_desc.nominal_record.name),
            .record => |left_fields| blk: {
                const right_fields = right_desc.record;
                if (left_fields.len != right_fields.len) break :blk false;
                for (left_fields, right_fields) |left_field, right_field| {
                    if (!std.mem.eql(u8, left_field.name, right_field.name)) break :blk false;
                    if (!try self.equalAt(arena, left_field.ty, left_facts, right_field.ty, right_facts, depth + 1)) break :blk false;
                }
                break :blk true;
            },
            .@"union" => |left_members| blk: {
                const right_members = right_desc.@"union";
                if (left_members.len != right_members.len) break :blk false;
                for (left_members, right_members) |left_member, right_member| {
                    if (!try self.equalAt(arena, left_member, left_facts, right_member, right_facts, depth + 1)) break :blk false;
                }
                break :blk true;
            },
            .failure => true,
        };
        if (same) try self.seen.put(arena, pair, {});
        return same;
    }
};

pub const Findings = struct {
    arena: std.mem.Allocator,
    source: zxsh.Source,
    analysis: *const zxsh.Analysis,
    file_index: u32 = 0,
    infer_returns: bool,
    prefer_conversion: bool = false,
    check_failed: bool = false,
    visited: []bool,
    parent_expr: ?*const ast.Expr = null,
    parent_stmt: ?*const ast.Stmt = null,
    statement_path: bool = false,
    in_item_scope: bool = false,
    /// The condition of the assertion being walked, which has a rule of its own.
    asserted_condition: ?*const ast.Expr = null,
    diagnostics: std.ArrayList(zxsh.diag.Diagnostic) = .empty,
    any_lists: std.ArrayList(AnyList) = .empty,
    named_messages: std.ArrayList(struct { family: []const u8, variant: []const u8 }) = .empty,
    function: ?u32 = null,
    locals_read: []const u2 = &.{},
    pipeline_global_reads: ?[]const u2 = null,
    /// The bindings of an owner that ends something when it goes out of
    /// scope, by where their statement starts.
    owners: std.AutoHashMapUnmanaged(u32, void) = .empty,
    sentinels: std.ArrayList(Sentinel) = .empty,
    keyed: KeyedRules = .{},
    used_type_names: std.StringHashMapUnmanaged(void) = .empty,
    set_annotations: std.ArrayList(struct { span: Span, element: []const u8 }) = .empty,
    set_fixes: std.AutoHashMapUnmanaged(u32, void) = .empty,
    type_decls: std.ArrayList(struct { name: []const u8, span: Span }) = .empty,
    names: std.ArrayList([]const u8) = .empty,
    name_mutability: std.ArrayList(bool) = .empty,
    name_materialized: std.ArrayList(bool) = .empty,
    name_module: std.ArrayList(bool) = .empty,
    absence_bindings: std.ArrayList(struct { name: []const u8, lookup: bool }) = .empty,
    bytes_bindings: std.ArrayList(struct { name: []const u8, len: ?usize }) = .empty,
    initializing: std.ArrayList([]const u8) = .empty,
    scope_starts: std.ArrayList(usize) = .empty,
    in_match_arm: bool = false,
    in_capture: bool = false,
    suppress_expression_rules: bool = false,
    /// The last expression that is a word of a command as it stands, where an
    /// operator would end it.
    bare_word: ?*const ast.Expr = null,
    regex_recovery_context: bool = false,
    line_width: usize = 120,
    arm_block: ?ast.Block = null,
    comparable: ?[]?bool = null,
    comparable_closure: ?bool = null,
    baseline_state: ?std.heap.ArenaAllocator = null,
    baseline: ?Baseline = null,
    /// Whether the visited expression is in a word of `print`, and there in
    /// an f-string that is the whole word.
    printed_text: enum { no, word, text } = .no,
    sees_constants: ?bool = null,
    assigned_names: std.StringHashMapUnmanaged(void) = .empty,
    /// The statement is the last one of a `try` block.
    /// The statements that give the value of a `try`, a `retry` or a scope that
    /// is used as a value.
    value_tails: std.ArrayList(*const ast.Stmt) = .empty,
    /// The value of the `const` last entered.
    constant: ?*const ast.Expr = null,
    /// The items of the comprehensions around, whose filters test their types.
    filtered_items: std.ArrayList([]const u8) = .empty,
    selected_variants: std.AutoHashMapUnmanaged(u32, void) = .empty,
    required_targets: std.AutoHashMapUnmanaged(u32, void) = .empty,
    /// The `require` that is the whole value of an annotated binding.
    required: ?struct { call: *const ast.Expr, ty: *const ast.TypeExpr } = null,
    /// Whether the place that is looked at gives a `require` no target: an
    /// assignment, or the right side of `+` and `??`.
    assigning: bool = false,
    /// The locals, by function and slot, that stand where a type is expected.
    demanded_locals: std.AutoHashMapUnmanaged(struct { u32, u32 }, void) = .empty,
    /// The locals that hold a list of nothing but spread empty lists. Rust
    /// gives these no item type.
    untyped_lists: std.AutoHashMapUnmanaged(struct { u32, u32 }, void) = .empty,
    /// Annotations of dynamic lists, which such a place has to establish.
    /// The values that locals without an annotation start with.
    initializers: std.ArrayList(struct { local: struct { u32, u32 }, value: *const ast.Expr }) = .empty,
    dynamic_annotations: std.ArrayList(struct { local: struct { u32, u32 }, ty: Span, deletion: Span }) = .empty,
    tail_stmts: std.AutoHashMapUnmanaged(*const ast.Stmt, void) = .empty,
    record_type_names: std.StringHashMapUnmanaged(void) = .empty,
    user_type_names: std.StringHashMapUnmanaged(void) = .empty,
    has_signal_hook: bool = false,
    statement_calls: std.AutoHashMapUnmanaged(u32, Span) = .empty,
    whole_statement_calls: std.AutoHashMapUnmanaged(u32, Span) = .empty,
    negated_calls: std.AutoHashMapUnmanaged(u32, Span) = .empty,
    stream_fixes: std.AutoHashMapUnmanaged(u32, StreamFix) = .empty,

    const StreamFix = struct { span: Span, replacement: []const u8 };

    pub const Bundle = struct {
        arena: std.mem.Allocator,
        source: zxsh.Source,
        analysis: *const zxsh.Analysis,
        visited: []bool,
        reads: std.AutoHashMapUnmanaged(u32, void) = .empty,
        /// By file, whether its bodies can be compared before and after an edit,
        /// once a rule has asked.
        comparable: []?bool,

        pub fn init(arena: std.mem.Allocator, source: zxsh.Source, analysis: *const zxsh.Analysis) !Bundle {
            const visited = try arena.alloc(bool, analysis.facts.types.len);
            @memset(visited, false);
            const comparable = try arena.alloc(?bool, source.files.len);
            @memset(comparable, null);
            const solved = try arena.create(zxsh.Analysis);
            solved.* = analysis.*;
            solved.facts.types = try solvedTypes(arena, &analysis.facts);
            var bundle: Bundle = .{ .arena = arena, .source = source, .analysis = solved, .visited = visited, .comparable = comparable };
            for (analysis.facts.refs) |ref| if (ref == .constant) try bundle.reads.put(arena, ref.constant, {});
            return bundle;
        }

        /// The checked types, with those that a function infers in place of the
        /// variables they were checked as.
        fn solvedTypes(arena: std.mem.Allocator, facts: *const zxsh.check.Facts) ![]Type {
            const types_of = try arena.dupe(Type, facts.types);
            for (facts.function_instances) |index| {
                if (index >= facts.instances.items.len) continue;
                var inferred = facts.instances.items[index].types.iterator();
                while (inferred.next()) |entry| {
                    if (facts.table.isOpen(types_of[entry.key_ptr.*])) types_of[entry.key_ptr.*] = entry.value_ptr.*;
                }
            }
            return types_of;
        }

        pub fn collectFile(bundle: *const Bundle, index: usize, infer_returns: bool, keyed: KeyedRules, check_failed: bool) ![]zxsh.diag.Diagnostic {
            return bundle.collectWithOptions(index, infer_returns, false, keyed, check_failed);
        }

        fn collectWithOptions(bundle: *const Bundle, index: usize, infer_returns: bool, prefer_conversion: bool, keyed: KeyedRules, check_failed: bool) ![]zxsh.diag.Diagnostic {
            var analysis = bundle.analysis.*;
            if (index != 0) analysis.entry = analysis.loaded.?.parsed[index].program orelse return &.{};
            var findings: Findings = .{
                .arena = bundle.arena,
                .source = bundle.source,
                .analysis = &analysis,
                .file_index = @intCast(index),
                .infer_returns = infer_returns,
                .prefer_conversion = prefer_conversion,
                .check_failed = check_failed,
                .keyed = keyed,
                .visited = bundle.visited,
                .line_width = keyed.line_width,
                .comparable = bundle.comparable,
                .baseline_state = .init(std.heap.page_allocator),
            };
            defer findings.baseline_state.?.deinit();
            return findings.collectStatements(&bundle.reads);
        }
    };

    pub fn collectGated(arena: std.mem.Allocator, source: zxsh.Source, analysis: *const zxsh.Analysis, infer_returns: bool, keyed: KeyedRules) ![]zxsh.diag.Diagnostic {
        return collectGatedState(arena, source, analysis, infer_returns, keyed, false);
    }

    pub fn collectGatedState(arena: std.mem.Allocator, source: zxsh.Source, analysis: *const zxsh.Analysis, infer_returns: bool, keyed: KeyedRules, check_failed: bool) ![]zxsh.diag.Diagnostic {
        const bundle = try Bundle.init(arena, source, analysis);
        return bundle.collectFile(0, infer_returns, keyed, check_failed);
    }

    pub fn collectReachability(arena: std.mem.Allocator, source: zxsh.Source, analysis: *const zxsh.Analysis) ![]zxsh.diag.Diagnostic {
        var self: Findings = .{ .arena = arena, .source = source, .analysis = analysis, .infer_returns = false, .visited = &.{} };
        const facts = &analysis.facts;
        const reachable = try arena.alloc(bool, facts.funcs.len);
        @memset(reachable, false);
        var pending: std.ArrayList(u32) = .empty;
        for (facts.funcs, 0..) |info, index| {
            const decl = info.decl;
            if (decl.exported or (decl.kind == .proc and std.mem.eql(u8, decl.name, "main")) or
                (info.module == 0 and (decl.kind == .@"test" or decl.signal != null)))
            {
                try markCallable(arena, &pending, reachable, @intCast(index));
            }
        }
        var alias_edges = try arena.alloc(std.ArrayList(u32), facts.funcs.len);
        @memset(alias_edges, .empty);
        for (facts.callable_aliases.items) |alias| {
            if (alias.shadowed) continue;
            if (alias.owner) |owner| {
                try alias_edges[owner].append(arena, alias.target);
            } else try markCallable(arena, &pending, reachable, alias.target);
        }
        for (facts.named_streams.items) |stream| {
            if (stream.owner) |owner| {
                try alias_edges[owner].append(arena, stream.target);
            } else try markCallable(arena, &pending, reachable, stream.target);
        }
        try self.visitCalls(&pending, reachable, facts.top_level_expressions);
        while (pending.pop()) |index| {
            try self.visitCalls(&pending, reachable, facts.funcs[index].expressions.items);
            for (alias_edges[index].items) |target| try markCallable(arena, &pending, reachable, target);
        }
        for (facts.funcs, reachable) |info, used| {
            const decl = info.decl;
            if (used or decl.signal != null or decl.kind == .@"test") continue;
            try self.add("lint.unused-callable", try std.fmt.allocPrint(arena, "unused callable `{s}`", .{decl.name}), "this unexported callable is not reachable from a bundle entry point", decl.span, null);
        }
        return self.diagnostics.items;
    }

    fn markCallable(arena: std.mem.Allocator, pending: *std.ArrayList(u32), reachable: []bool, index: u32) !void {
        if (index >= reachable.len or reachable[index]) return;
        reachable[index] = true;
        try pending.append(arena, index);
    }

    fn visitCalls(self: Findings, pending: *std.ArrayList(u32), reachable: []bool, expressions: []const u32) !void {
        const facts = &self.analysis.facts;
        for (expressions) |id| {
            try markCallable(self.arena, pending, reachable, facts.calls[id]);
            if (facts.refs[id] == .callable) try markCallable(self.arena, pending, reachable, facts.refs[id].callable);
            if (facts.closed_calls.get(id)) |reference| {
                if (reference == .callable) try markCallable(self.arena, pending, reachable, reference.callable);
            }
            if (facts.function_handles.get(id)) |target| try markCallable(self.arena, pending, reachable, target);
            if (facts.pure_values.get(id)) |value| try markCallable(self.arena, pending, reachable, value.target);
            if (facts.proc_values.get(id)) |target| try markCallable(self.arena, pending, reachable, target);
            if (facts.closed_values.get(id)) |target| try markCallable(self.arena, pending, reachable, target);
            if (facts.poly_calls.get(id)) |call| {
                for (call.alternatives) |alternative| try markCallable(self.arena, pending, reachable, alternative.callee);
            }
        }
    }

    pub fn collectConversions(arena: std.mem.Allocator, source: zxsh.Source, analysis: *const zxsh.Analysis) ![]zxsh.diag.Diagnostic {
        const bundle = try Bundle.init(arena, source, analysis);
        return bundle.collectWithOptions(0, false, true, .{}, false);
    }

    fn collectStatements(self: *Findings, reads: *const std.AutoHashMapUnmanaged(u32, void)) ![]zxsh.diag.Diagnostic {
        const analysis = self.analysis;
        const arena = self.arena;
        const prefer_conversion = self.prefer_conversion;
        try self.collectAssigned(analysis.entry.stmts);
        if (!prefer_conversion) try self.collectRecordTypeNames(analysis.entry.stmts);
        if (!prefer_conversion) for (analysis.entry.stmts) |stmt| if (stmt.kind == .func and stmt.kind.func.signal != null) {
            self.has_signal_hook = true;
            break;
        };
        if (!prefer_conversion) try self.lintContextScopeScaffolds(analysis.entry.stmts);
        if (!prefer_conversion) for (analysis.entry.stmts) |stmt| try self.preferConst(stmt);
        if (!prefer_conversion) try self.booleanGuards(analysis.entry.stmts);
        if (!prefer_conversion) try self.freshMapInitializations(analysis.entry.stmts);
        if (!prefer_conversion) try wait_until.report(self.arena, self.source, analysis.entry.stmts, &self.diagnostics);
        if (!prefer_conversion) try self.preferListElementAssignment(analysis.entry.stmts);
        if (!prefer_conversion) try self.preferRecordDestructuring(analysis.entry.stmts);
        if (!prefer_conversion) try self.preferSignatureCli(analysis.entry.stmts);
        if (!prefer_conversion) try self.streamProducerSuggestions(analysis.entry.stmts);
        if (!prefer_conversion) try self.comprehensionSuggestions(analysis.entry.stmts);
        if (!prefer_conversion) try self.builtLists();
        if (!prefer_conversion) try self.repeatedTimeouts(analysis.entry.stmts);
        if (!prefer_conversion) try self.emptyFallbacks(analysis.entry.stmts);
        const visited = self.diagnostics.items.len;
        try self.visit(analysis.entry.stmts);
        if (!prefer_conversion) try self.boundNames(visited);
        if (!prefer_conversion) try self.identicalArms();
        if (!prefer_conversion) try self.conditionals();
        for (self.any_lists.items) |candidate| try candidate.report(self);
        if (self.dynamic_annotations.items.len != 0) try self.demandInitializers();
        for (self.dynamic_annotations.items) |annotation| {
            if (self.demanded_locals.contains(.{ annotation.local[0], annotation.local[1] })) try self.solvedAnnotation(annotation.ty, annotation.deletion);
        }
        if (!prefer_conversion) try self.deferBlockHelpers(analysis.entry.stmts);
        if (!prefer_conversion) try self.redundantClosesInSequence(analysis.entry.stmts);
        if (!prefer_conversion) {
            try self.importBlocks(analysis.entry.stmts);
            try self.topLevelConstOrder(analysis.entry.stmts);
            if (!self.keyed.module) try self.preferCallableAliases(analysis.entry.stmts);
            try self.adjacentStatements(analysis.entry.stmts);
            if (!self.check_failed) try self.pathScopes(analysis.entry.stmts, false);
            try self.testExpectRun(analysis.entry.stmts);
        }
        if (!prefer_conversion and self.keyed.check_failures == 0) for (analysis.entry.stmts) |stmt| try self.implicitMessageDeclaration(stmt);
        if (!prefer_conversion) try self.preferFail();
        try self.tempdirScope(analysis.entry.stmts, true);
        if (!prefer_conversion) {
            const held = self.source.files[self.file_index];
            for (analysis.facts.redundant_parens.items) |finding| {
                if (finding.span.start >= held.start and finding.span.start < held.end) try self.diagnostics.append(arena, finding);
            }
        }
        if (!prefer_conversion) try self.redundantMainCall(analysis.entry.stmts);
        if (!prefer_conversion) {
            for (analysis.entry.stmts) |stmt| {
                if (stmt.kind != .let) continue;
                const binding = stmt.kind.let;
                if (!binding.constant or binding.exported) continue;
                const name = binding.name orelse continue;
                if (std.mem.startsWith(u8, name, "_")) continue;
                const index = analysis.facts.const_index.get(stmt) orelse continue;
                if (reads.contains(index)) continue;
                try self.add("lint.unused-const", try std.fmt.allocPrint(arena, "unused constant `{s}`", .{name}), "constant is declared but never read", stmt.span, null);
            }
            for (self.type_decls.items) |decl| {
                if (self.used_type_names.contains(decl.name)) continue;
                try self.add("lint.unused-type", try std.fmt.allocPrint(arena, "unused type declaration `{s}`", .{decl.name}), "type is declared but never referenced", decl.span, null);
                self.diagnostics.items[self.diagnostics.items.len - 1].help = "remove unused type declaration (apply manually)";
            }
            if (self.keyed.set_) {
                for (self.set_annotations.items) |annotation| {
                    try self.diagnostics.append(arena, .{
                        .severity = .warn,
                        .code = "lint.prefer-set",
                        .message = "a map with `Bool` values may be a set",
                        .label = try std.fmt.allocPrint(arena, "if only `true` is ever stored, this is a `Set[{s}]`", .{annotation.element}),
                        .span = annotation.span,
                        .note = "a set has `in`, `|`, `&`, `-`, `.add`, and `.remove`; keep the map when a stored `false` means something different from a missing key",
                        .primary_marker = '-',
                    });
                }
            }
        }
        return self.diagnostics.items;
    }

    fn add(self: *Findings, code: []const u8, message: []const u8, label: []const u8, at: Span, edit: ?Edit) !void {
        try self.diagnostics.append(self.arena, .{ .severity = .warn, .code = code, .message = message, .label = label, .span = at, .fix_edit = edit, .primary_marker = '-' });
    }

    const ImportItem = struct {
        path: []const u8,
        alias: ?[]const u8,
    };

    fn importItem(self: *Findings, stmt: *const ast.Stmt) !ImportItem {
        const import = stmt.kind.use;
        return .{
            .path = try std.mem.join(self.arena, ".", import.segments),
            .alias = if (import.explicit_alias) import.alias else null,
        };
    }

    fn importLessThan(_: void, left: ImportItem, right: ImportItem) bool {
        const order = std.mem.order(u8, left.path, right.path);
        if (order != .eq) return order == .lt;
        const left_alias = left.alias orelse "";
        const right_alias = right.alias orelse "";
        if (left.alias == null or right.alias == null) return left.alias == null and right.alias != null;
        return std.mem.order(u8, left_alias, right_alias) == .lt;
    }

    fn importText(self: *Findings, item: ImportItem) ![]const u8 {
        if (item.alias) |alias| return std.fmt.allocPrint(self.arena, "use {s} as {s}", .{ item.path, alias });
        return std.fmt.allocPrint(self.arena, "use {s}", .{item.path});
    }

    fn redundantUseAlias(self: *Findings, stmt: *const ast.Stmt) !void {
        const import = stmt.kind.use;
        if (!import.explicit_alias or !std.mem.eql(u8, import.alias, import.segments[import.segments.len - 1])) return;
        const message = try std.fmt.allocPrint(self.arena, "`as {s}` repeats the name this `use` already binds", .{import.alias});
        try self.add("lint.redundant-use-alias", message, "the last path segment is the binding", stmt.span, null);
        const finding = &self.diagnostics.items[self.diagnostics.items.len - 1];
        finding.primary_marker = '^';
        const text = self.source.slice(stmt.span);
        if (std.mem.indexOfAny(u8, text, "#\r\n") != null) return;
        var words = std.mem.tokenizeAny(u8, text, " \t");
        _ = words.next() orelse return;
        _ = words.next() orelse return;
        const start = stmt.span.start + @as(u32, @intCast(words.index));
        if (!std.mem.eql(u8, words.next() orelse return, "as")) return;
        if (!std.mem.eql(u8, words.next() orelse return, import.alias) or words.next() != null) return;
        finding.fix_edit = .{ .span = .{ .start = start, .end = stmt.span.end }, .replacement = "" };
        finding.help = "drop the redundant alias";
    }

    fn importBlocks(self: *Findings, statements: []const *const ast.Stmt) !void {
        var index: usize = 0;
        while (index < statements.len) {
            if (statements[index].kind != .use) {
                index += 1;
                continue;
            }
            const start = index;
            while (index < statements.len and statements[index].kind == .use) index += 1;
            const block = statements[start..index];
            for (block) |stmt| try self.redundantUseAlias(stmt);
            if (block.len < 2) continue;
            const original = try self.arena.alloc(ImportItem, block.len);
            const sorted = try self.arena.alloc(ImportItem, block.len);
            for (block, 0..) |item_stmt, position| {
                original[position] = try self.importItem(item_stmt);
                sorted[position] = original[position];
            }
            var insert_at: usize = 1;
            while (insert_at < sorted.len) : (insert_at += 1) {
                const current = sorted[insert_at];
                var position = insert_at;
                while (position > 0 and importLessThan({}, current, sorted[position - 1])) : (position -= 1) {
                    sorted[position] = sorted[position - 1];
                }
                sorted[position] = current;
            }
            var changed = false;
            for (original, sorted) |before, after| {
                if (!std.mem.eql(u8, before.path, after.path) or (before.alias != null) != (after.alias != null) or
                    (before.alias != null and !std.mem.eql(u8, before.alias.?, after.alias.?))) changed = true;
            }
            if (!changed) continue;
            const span = Span{ .start = block[0].span.start, .end = block[block.len - 1].span.end };
            const raw = self.source.slice(span);
            const commented = std.mem.indexOfScalar(u8, raw, '#') != null;
            var replacement: std.Io.Writer.Allocating = .init(self.arena);
            if (!commented) for (sorted, 0..) |item, position| {
                if (position != 0) try replacement.writer.writeByte('\n');
                try replacement.writer.writeAll(try self.importText(item));
            };
            const fixed = if (commented) null else if (span.end < self.source.text.len and self.source.text[span.end] == '\n')
                replacement.written()
            else
                try std.fmt.allocPrint(self.arena, "{s}\n", .{replacement.written()});
            const displayed = try std.fmt.allocPrint(self.arena, "{s}\n", .{replacement.written()});
            const diagnostic = zxsh.diag.Diagnostic{
                .severity = .warn,
                .code = "lint.unsorted-imports",
                .message = "import block is not sorted",
                .label = "sort this contiguous import block by module path and alias",
                .span = span,
                .fix_edit = if (fixed) |text| .{ .span = span, .replacement = text } else null,
                .note = if (commented) "comments in the import block make this a manual fix for now" else null,
                .help = if (commented) null else try std.fmt.allocPrint(self.arena, "sort import block -> {s}", .{displayed}),
                .primary_marker = '-',
            };
            try self.diagnostics.append(self.arena, diagnostic);
        }
    }

    const TopLevelPhase = enum { use, safe_const, type_decl, function, body };

    fn isSafeConstExpr(expr: *const ast.Expr) bool {
        return switch (expr.kind) {
            .null, .boolean, .int, .uint, .float, .duration, .string, .path, .glob_literal, .bytes, .regex => true,
            .list => |items| for (items) |item| {
                if (!isSafeConstExpr(item)) break false;
            } else true,
            .record => |fields| for (fields) |field| {
                if (!isSafeConstExpr(field.value)) break false;
            } else true,
            .spread => |inner| isSafeConstExpr(inner),
            .unary => |unary| isSafeConstExpr(unary.operand),
            .binary => |binary| isSafeConstExpr(binary.lhs) and isSafeConstExpr(binary.rhs),
            .fstring => |parts| for (parts) |part| {
                if (part != .text) break false;
            } else true,
            .fpath => |parts| for (parts) |part| {
                if (part != .text) break false;
            } else true,
            else => false,
        };
    }

    fn isSafeTopLevelConst(self: *Findings, stmt: *const ast.Stmt) bool {
        if (stmt.kind != .let) return false;
        const binding = stmt.kind.let;
        if (binding.mutable or binding.name == null or binding.fields != null) return false;
        if (std.mem.indexOfScalar(u8, self.source.slice(stmt.span), '#') != null) return false;
        return isSafeConstExpr(binding.value);
    }

    fn topLevelPhase(self: *Findings, stmt: *const ast.Stmt) TopLevelPhase {
        return switch (stmt.kind) {
            .use => .use,
            .type_decl => .type_decl,
            .func => |func| if (func.kind == .stream) .body else .function,
            .let => if (self.isSafeTopLevelConst(stmt)) .safe_const else .body,
            else => .body,
        };
    }

    fn topLevelConstOrder(self: *Findings, statements: []const *const ast.Stmt) !void {
        var saw_function = false;
        for (statements) |item_stmt| {
            const phase = self.topLevelPhase(item_stmt);
            if (phase == .safe_const and saw_function) {
                try self.add("lint.organize-top-level-consts", "top-level constant should be grouped after imports", "move this safe immutable binding before top-level functions", item_stmt.span, null);
            }
            if (phase == .function) saw_function = true;
        }
    }

    fn nameInScope(self: *const Findings, name: []const u8) bool {
        var matches: usize = 0;
        for (self.names.items) |candidate| {
            if (std.mem.eql(u8, candidate, name)) matches += 1;
        }
        if (matches == 0) return false;
        var initializing: usize = 0;
        for (self.initializing.items) |candidate| {
            if (std.mem.eql(u8, candidate, name)) initializing += 1;
        }
        return matches > initializing;
    }

    const FirstArgument = struct {
        expr: ?*const ast.Expr,
        span: Span,
        positional: bool,
        named: bool,
        name: []const u8,
    };

    fn fsRootReceiver(self: *Findings, value: *const ast.Expr, method: anytype) !void {
        if (method.receiver.kind != .name or !std.mem.eql(u8, method.receiver.kind.name, "fs")) return;
        const mapped = host.legacyFsRootMethod(method.name) orelse return;
        if (self.nameInScope("fs")) return;
        var count: usize = 0;
        var first: ?FirstArgument = null;
        var safe_args = true;
        for (method.args) |argument| {
            count += 1;
            const spread = argument.kind == .spread or argument.kind == .named_spread;
            if (spread) safe_args = false;
            if (first == null or argument.span.start < first.?.span.start) {
                if (spread)
                    first = .{ .expr = null, .span = argument.span, .positional = false, .named = false, .name = "" }
                else
                    first = .{ .expr = argument, .span = argument.span, .positional = true, .named = false, .name = "" };
            }
        }
        for (method.named) |argument| {
            count += 1;
            if (first == null or argument.span.start < first.?.span.start) {
                first = .{ .expr = argument.value, .span = argument.span, .positional = false, .named = true, .name = argument.name };
            }
        }
        const entry = first orelse return;
        const receiver = entry.expr orelse return;
        if (self.analysis.facts.types[receiver.id] != .fs_root) return;
        var edit: ?Edit = null;
        var replacement: ?[]const u8 = null;
        const safe_receiver = entry.positional or (entry.named and std.mem.eql(u8, entry.name, "root"));
        if (safe_receiver and safe_args and !fmt.containsComment(self.source.slice(value.span))) {
            const receiver_text = self.source.slice(receiver.span);
            const shown = switch (receiver.kind) {
                .name, .field, .call => receiver_text,
                else => try std.fmt.allocPrint(self.arena, "({s})", .{receiver_text}),
            };
            const suffix_all = self.source.text[entry.span.end..value.span.end];
            var suffix: ?[]const u8 = ")";
            if (count > 1) {
                if (std.mem.indexOfScalar(u8, suffix_all, ',')) |comma| {
                    const tail = suffix_all[comma + 1 ..];
                    suffix = if (std.mem.startsWith(u8, tail, "\n")) tail else std.mem.trimStart(u8, tail, " \t\r\n");
                } else suffix = null;
            }
            if (suffix) |rest_suffix| {
                const text = try std.fmt.allocPrint(self.arena, "{s}.{s}({s}", .{ shown, mapped, rest_suffix });
                replacement = text;
                edit = .{ .span = value.span, .replacement = text };
            }
        }
        try self.add("lint.fs-root-receiver", try std.fmt.allocPrint(self.arena, "use FsRoot.{s} for this removed filesystem operation", .{mapped}), "preserve receiver and argument evaluation order", value.span, edit);
        if (replacement) |text| {
            self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "promote the first evaluated capability to its receiver -> {s}", .{text});
        }
    }

    fn stageCallable(self: *Findings, stage: []const u8, stage_span: Span, binding: []const u8, block: *const ast.Block) !void {
        if (self.check_failed or binding.len == 0 or binding[0] == 0) return;
        if (block.excess_parameter != null or block.stmts.len != 1) return;
        const stmt = block.stmts[0];
        if (stmt.kind != .expr) return;
        const call_expr = stmt.kind.expr;
        if (call_expr.kind != .call) return;
        if (self.analysis.facts.calls[call_expr.id] == std.math.maxInt(u32)) return;
        const call = call_expr.kind.call;
        if (call.args.len != 1 or call.named.len != 0) return;
        if (!exprIsDirectName(call.args[0], binding)) return;
        if (std.mem.indexOfScalar(u8, self.source.slice(stage_span), '#') != null) return;
        const prefix = std.mem.trimEnd(u8, self.source.text[stage_span.start..block.span.start], " \t\r\n");
        const callee = self.source.slice(call.callee_span);
        const replacement = configured: {
            if (std.mem.indexOfScalar(u8, prefix, '(')) |open| {
                if (prefix[prefix.len - 1] != ')') return;
                const args = std.mem.trim(u8, prefix[open + 1 .. prefix.len - 1], " \t\r\n");
                if (args.len != 0) {
                    const comma = if (args[args.len - 1] == ',') "" else ",";
                    break :configured try std.fmt.allocPrint(self.arena, "{s}({s}{s} block: {s})", .{ stage, args, comma, callee });
                }
            }
            break :configured try std.fmt.allocPrint(self.arena, "{s}({s})", .{ stage, callee });
        };
        const edit: Edit = .{ .span = stage_span, .replacement = replacement };
        if (!try self.probeEditClean(edit)) return;
        try self.add("lint.stage-callable", "transparent stream block can name its callable directly", "use the same checked one-item call", stage_span, edit);
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "use named stage callable -> {s}", .{replacement});
    }

    fn findForwardTarget(statements: []const *const ast.Stmt, name: []const u8, kind: ast.FuncKind) ?*const ast.Func {
        for (statements) |candidate_stmt| {
            if (candidate_stmt.kind != .func) continue;
            const function = candidate_stmt.kind.func;
            if (function.kind != kind or !std.mem.eql(u8, function.name, name)) continue;
            return function;
        }
        return null;
    }

    fn forwardsExactly(wrapper: *const ast.Func, call: anytype) bool {
        if (wrapper.params.len != call.args.len + call.named.len) return false;
        var ai: usize = 0;
        var ni: usize = 0;
        for (wrapper.params) |param| {
            const use_named = ni < call.named.len and (ai == call.args.len or call.named[ni].span.start < call.args[ai].span.start);
            if (use_named) {
                const argument = call.named[ni];
                ni += 1;
                if (param.rest or !std.mem.eql(u8, argument.name, param.name)) return false;
                if (argument.value.kind != .name or !std.mem.eql(u8, argument.value.kind.name, param.name)) return false;
            } else {
                const argument = call.args[ai];
                ai += 1;
                if (param.rest) {
                    if (argument.kind != .spread) return false;
                    const value = argument.kind.spread;
                    if (value.kind != .name or !std.mem.eql(u8, value.kind.name, param.name)) return false;
                } else {
                    if (argument.kind != .name or !std.mem.eql(u8, argument.kind.name, param.name)) return false;
                }
            }
        }
        return ai == call.args.len and ni == call.named.len;
    }

    fn defaultsEquivalent(self: *Findings, left: ?*const ast.Expr, right: ?*const ast.Expr) bool {
        if (left == null or right == null) return left == null and right == null;
        const a = self.source.slice(left.?.span);
        const b = self.source.slice(right.?.span);
        return std.mem.eql(u8, a, b);
    }

    fn preferCallableAliases(self: *Findings, statements: []const *const ast.Stmt) !void {
        if (self.check_failed or self.keyed.check_noted) return;
        const facts = &self.analysis.facts;
        for (statements) |candidate_stmt| {
            if (candidate_stmt.kind != .func) continue;
            const wrapper = candidate_stmt.kind.func;
            if (wrapper.kind != .pure and wrapper.kind != .proc) continue;
            if (std.mem.eql(u8, wrapper.name, "main") or wrapper.ret == null) continue;
            if (wrapper.body.stmts.len != 1) continue;
            const inner = wrapper.body.stmts[0];
            const call_expr: *const ast.Expr = switch (inner.kind) {
                .expr => |expr| expr,
                .@"return" => |maybe| maybe orelse continue,
                else => continue,
            };
            if (call_expr.kind != .call) continue;
            const call = call_expr.kind.call;
            if (std.mem.eql(u8, call.callee, wrapper.name)) continue;
            const target = findForwardTarget(statements, call.callee, wrapper.kind) orelse continue;
            if (!forwardsExactly(wrapper, call)) continue;
            const wrapper_index = facts.func_index.get(wrapper) orelse continue;
            const target_index = facts.func_index.get(target) orelse continue;
            const wrapper_info = facts.funcs[wrapper_index];
            const target_info = facts.funcs[target_index];
            // A proc that states no type for its value returns a `Result[Unit]`.
            const same_result = if (target.kind == .proc and target.ret == null and target_info.ret == .unit)
                facts.table.desc(wrapper_info.ret) == .result and facts.table.desc(wrapper_info.ret).result == .unit
            else
                wrapper_info.ret == target_info.ret;
            if (wrapper_info.params.len != target_info.params.len or !same_result) continue;
            var same = true;
            for (wrapper_info.params, target_info.params) |left, right| if (left != right) {
                same = false;
                break;
            };
            if (!same) continue;
            for (wrapper.params, target.params) |left, right| if (!self.defaultsEquivalent(left.default, right.default)) {
                same = false;
                break;
            };
            if (!same) continue;
            const replacement = if (wrapper.exported)
                try std.fmt.allocPrint(self.arena, "export let {s} = {s}", .{ wrapper.name, target.name })
            else
                try std.fmt.allocPrint(self.arena, "let {s} = {s}", .{ wrapper.name, target.name });
            // An exported alias needs a target that states its effects.
            const editable = std.mem.indexOfScalar(u8, self.source.slice(candidate_stmt.span), '#') == null and self.checksAlone() and
                !(wrapper.exported and target.kind == .proc and target.effects == null);
            const message = "an exact forwarding callable can preserve its signature through an immutable alias";
            try self.add("lint.prefer-callable-alias", message, "the alias executes the original callable without a wrapper traceback frame", candidate_stmt.span, if (editable) .{ .span = candidate_stmt.span, .replacement = replacement } else null);
            if (editable) self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "preserve the original callable signature -> {s}", .{replacement});
        }
    }

    fn stringLiteral(self: *Findings, expr: *const ast.Expr, literal: []const u8) !void {
        const raw = self.source.slice(expr.span);
        if (!self.suppress_expression_rules and std.mem.eql(u8, literal, "\n") and std.mem.eql(u8, raw, "\"\"\"\n\n\n\"\"\"")) {
            try self.diagnostics.append(self.arena, .{
                .severity = .warn,
                .code = "lint.redundant-newline-triple-string",
                .message = "single-newline triple string can be written as `\"\\n\"`",
                .label = "use the escaped newline literal",
                .span = expr.span,
                .fix_edit = .{ .span = expr.span, .replacement = "\"\\n\"" },
                .help = "replace with `\"\\n\"` -> \"\\n\"",
                .primary_marker = '-',
            });
        }
        try self.dollarInExpressionString(expr, raw);
    }

    // Const selection precedes scope collection. Reserve literals with
    // possible holes there, then require all roots to resolve before fixing.
    fn interpolationCandidate(self: *Findings, expr: *const ast.Expr, require_scope: bool) ?Span {
        const raw = self.source.slice(expr.span);
        const prefix: usize = if (expr.kind == .path) 1 else 0;
        if (raw.len < prefix + 2 or raw[prefix] != '"' or (prefix == 1 and raw[0] != 'p')) return null;
        if (std.mem.indexOfScalar(u8, raw, '{') == null) return null;
        var first: ?Span = null;
        var i = prefix + 1;
        while (i < raw.len - 1) {
            const byte = raw[i];
            if (byte == '\\') {
                if (std.mem.startsWith(u8, raw[i..], "\\u{")) {
                    i = (std.mem.indexOfScalarPos(u8, raw, i + 3, '}') orelse return null) + 1;
                } else i += 2;
                continue;
            }
            if (byte != '{' and byte != '}') {
                i += 1;
                continue;
            }
            if (raw[i + 1] == byte) {
                i += 2;
                continue;
            }
            if (byte == '}') return null;
            const end = std.mem.indexOfScalarPos(u8, raw, i + 1, '}') orelse return null;
            var names = std.mem.splitScalar(u8, raw[i + 1 .. end], '.');
            const root = names.next().?;
            if (!bareFieldLabel(root) or (require_scope and !self.nameInScope(root))) return null;
            while (names.next()) |field| if (!bareFieldLabel(field)) return null;
            if (first == null) first = .{ .start = expr.span.start + @as(u32, @intCast(i)), .end = expr.span.start + @as(u32, @intCast(end + 1)) };
            i = end + 1;
        }
        return first;
    }

    fn missingFPrefix(self: *Findings, expr: *const ast.Expr) !void {
        const span = self.interpolationCandidate(expr, true) orelse return;
        const raw = self.source.slice(expr.span);
        if (std.mem.indexOf(u8, raw, "f\\\"") != null or
            (std.mem.startsWith(u8, raw, "\"\"\"") and std.mem.indexOf(u8, raw, "f\"") != null)) return;
        const hole = self.source.slice(span);
        const name = std.mem.sliceTo(hole[1 .. hole.len - 1], '.');
        const replacement = try std.mem.concat(self.arena, u8, &.{ "f", raw });
        const edit: Edit = .{ .span = expr.span, .replacement = replacement };
        if (!try self.probeEditClean(edit)) return;
        try self.diagnostics.append(self.arena, .{
            .severity = .warn,
            .code = "lint.missing-f-prefix",
            .message = try std.fmt.allocPrint(self.arena, "`{{{s}}}` is literal text without the `f` prefix", .{name}),
            .label = try std.fmt.allocPrint(self.arena, "`{s}` is a binding in scope", .{name}),
            .span = span,
            .primary_marker = '^',
            .help = try std.fmt.allocPrint(self.arena, "use `{s}\"...\"` to interpolate (apply manually) -> {s}", .{ if (expr.kind == .path) "fp" else "f", replacement }),
        });
    }

    fn dollarInExpressionString(self: *Findings, expr: *const ast.Expr, raw: []const u8) !void {
        if (raw.len == 0 or raw[0] == 'r') return;
        const bytes = raw;
        var index: usize = 0;
        while (index < bytes.len and bytes[index] == '"') index += 1;
        var end = bytes.len;
        while (end > index and bytes[end - 1] == '"') end -= 1;
        while (index < end) {
            switch (bytes[index]) {
                '\\' => index += 2,
                '$' => {
                    const name_start = index + 1;
                    if (name_start < end and (std.ascii.isAlphabetic(bytes[name_start]) or bytes[name_start] == '_')) {
                        var name_end = name_start;
                        while (name_end < end and (std.ascii.isAlphanumeric(bytes[name_end]) or bytes[name_end] == '_')) name_end += 1;
                        const name = bytes[name_start..name_end];
                        if (self.nameInScope(name) or self.assignsName(name)) {
                            try self.diagnostics.append(self.arena, .{
                                .severity = .warn,
                                .code = "lint.dollar-in-expression-string",
                                .message = try std.fmt.allocPrint(self.arena, "expression string literals never interpolate; `${s}` is literal text here", .{name}),
                                .label = try std.fmt.allocPrint(self.arena, "use `f\"...{{{s}}}...\"` or `+` concatenation to interpolate `{s}`", .{ name, name }),
                                .span = .{ .start = expr.span.start + @as(u32, @intCast(index)), .end = expr.span.start + @as(u32, @intCast(name_end)) },
                                .note = "write `r\"...\"` or `\\$` when a literal dollar sign is intended",
                                .primary_marker = '^',
                            });
                        }
                        index = name_end;
                        continue;
                    }
                    index += 1;
                },
                else => index += 1,
            }
        }
    }

    fn redundantSingleInterpolation(self: *Findings, expr: *const ast.Expr, parts: []const ast.FPart, path: bool) !void {
        if (parts.len != 1 or parts[0] != .expr) return;
        const inner = parts[0].expr;
        const facts = &self.analysis.facts;
        if (path) {
            if (facts.types[expr.id] != .path or facts.types[inner.id] != .path) return;
        } else {
            if (facts.types[expr.id] != .str or facts.types[inner.id] != .str) return;
        }
        const replacement = self.source.slice(inner.span);
        try self.diagnostics.append(self.arena, .{
            .severity = .warn,
            .code = if (path) "lint.redundant-path-interpolation" else "lint.redundant-string-interpolation",
            .message = if (path) "redundant single-value path interpolation" else "redundant single-value string interpolation",
            .label = "the interpolation already has the target type",
            .span = inner.span,
            .fix_edit = .{ .span = expr.span, .replacement = replacement },
            .help = try std.fmt.allocPrint(self.arena, "use the interpolated expression directly -> {s}", .{replacement}),
            .primary_marker = '-',
        });
    }

    fn scalarDisplayParse(self: *Findings, expr: *const ast.Expr, inner: *const ast.Expr) !void {
        const call = unparenLocal(inner);
        if (call.kind != .method) return;
        const method = call.kind.method;
        if (method.args.len != 0 or method.named.len != 0) return;
        const is_int = std.mem.eql(u8, method.name, "parse_int");
        const is_float = std.mem.eql(u8, method.name, "parse_float");
        if (!is_int and !is_float) return;
        const expected: Type = if (is_int) .int else .float;
        const call_ty = self.analysis.facts.types[call.id];
        const desc = self.analysis.facts.table.desc(call_ty);
        const expected_builtin: @TypeOf(self.analysis.facts.builtins[call.id]) = if (is_int) .str_parse_int else .str_parse_float;
        const parsed_result = switch (desc) {
            .result => |item| item == expected,
            .typed_result => |pair| pair.item == expected,
            else => call_ty == expected and self.analysis.facts.builtins[call.id] == expected_builtin,
        };
        if (!parsed_result) return;
        const base = unparenLocal(method.receiver);
        var label_span: Span = undefined;
        var replacement: []const u8 = undefined;
        if (base.kind == .method and base.kind.method.args.len == 0 and base.kind.method.named.len == 0 and
            std.mem.eql(u8, base.kind.method.name, "display"))
        {
            const original = base.kind.method.receiver;
            if (self.analysis.facts.types[original.id] != expected) return;
            label_span = base.span;
            replacement = self.source.slice(original.span);
        } else if (base.kind == .fstring) {
            const parts = base.kind.fstring;
            if (parts.len != 1 or parts[0] != .expr) return;
            const original = parts[0].expr;
            if (self.analysis.facts.types[original.id] != expected) return;
            label_span = base.span;
            replacement = self.source.slice(original.span);
        } else return;
        try self.add("lint.redundant-display-parse", "redundant display/parse round trip", "this value already has the parsed type", label_span, .{ .span = expr.span, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "use the original value -> {s}", .{replacement});
    }

    fn jsonEncodeDecodeRoundtrip(self: *Findings, inner: *const ast.Expr) !void {
        const decode = unparenLocal(inner);
        if (decode.kind != .method) return;
        const decode_method = decode.kind.method;
        if (decode_method.args.len != 1 or decode_method.named.len != 0 or
            !std.mem.eql(u8, decode_method.name, "decode") or decode_method.receiver.kind != .name or
            !std.mem.eql(u8, decode_method.receiver.kind.name, "json")) return;
        const decode_arg = unparenLocal(decode_method.args[0]);
        if (decode_arg.kind != .@"try") return;
        const encode = unparenLocal(decode_arg.kind.@"try");
        if (encode.kind != .method) return;
        const encode_method = encode.kind.method;
        if (encode_method.args.len + encode_method.named.len == 0 or
            !std.mem.eql(u8, encode_method.name, "encode") or encode_method.receiver.kind != .name or
            !std.mem.eql(u8, encode_method.receiver.kind.name, "json")) return;
        try self.diagnostics.append(self.arena, .{
            .severity = .warn,
            .code = "lint.json-roundtrip",
            .message = "JSON encode/decode round trip is usually redundant",
            .label = "review whether JSON normalization is intentional",
            .span = encode.span,
            .primary_marker = '-',
        });
    }

    fn redundantPipelineStage(self: *Findings, expr: *const ast.Expr) !void {
        const pipeline = expr.kind.pipeline;
        if (pipeline.named_callback != null) return;
        if (pipeline.body.parameters.len != 0 or pipeline.body.stmts.len != 1) return;
        const stmt = pipeline.body.stmts[0];
        if (stmt.kind != .expr) return;
        const body = unparenLocal(stmt.kind.expr);
        // A stage that names its item is left alone.
        if (pipeline.binding.len == 0 or pipeline.binding[0] != 0) return;
        const message = switch (pipeline.stage) {
            .where => if (body.kind == .boolean and body.kind.boolean) "redundant `where true` pipeline stage" else return,
            .map => if (body.kind == .name and std.mem.eql(u8, body.kind.name, pipeline.binding)) "redundant `map .` pipeline stage" else return,
            else => return,
        };
        const bytes = self.source.text;
        var start = pipeline.stage_span.start;
        while (start > 0 and (bytes[start - 1] == ' ' or bytes[start - 1] == '\t')) start -= 1;
        if (start >= 2 and bytes[start - 2] == '|' and bytes[start - 1] == '>') {
            start -= 2;
            while (start > 0 and (bytes[start - 1] == ' ' or bytes[start - 1] == '\t')) start -= 1;
        }
        const deletion: Span = .{ .start = start, .end = pipeline.stage_span.end };
        try self.diagnostics.append(self.arena, .{
            .severity = .warn,
            .code = "lint.redundant-pipeline-stage",
            .message = message,
            .label = "this stage does not change items",
            .span = pipeline.stage_span,
            .fix_edit = .{ .span = deletion, .replacement = "" },
            .help = "remove redundant pipeline stage",
            .primary_marker = '-',
        });
    }

    fn wholeRunValue(self: *Findings, value: *const ast.Expr) bool {
        const stmt = self.parent_stmt orelse return false;
        const span = value.span;
        const line = self.source.lineIndex(span.start);
        const text = self.source.lineText(line);
        const start = self.source.line_starts[line];
        if (span.end - start > text.len or std.mem.indexOfScalar(u8, self.source.slice(span), '#') != null) return false;
        if (std.mem.trim(u8, text[span.end - start ..], " \t").len != 0) return false;
        const prefix = std.mem.trim(u8, text[0 .. span.start - start], " \t");
        return switch (stmt.kind) {
            .let => |binding| binding.value == value and std.mem.endsWith(u8, prefix, "="),
            .assign => |assignment| assignment.op == .set and assignment.value == value and std.mem.endsWith(u8, prefix, "="),
            .@"return" => |returned| returned == value and std.mem.eql(u8, prefix, "return"),
            else => false,
        };
    }

    fn preferRunArgv(self: *Findings, value: *const ast.Expr, run: *const ast.Expr) !void {
        const builtins = self.analysis.facts.builtins;
        if (self.check_failed or run.kind != .method or builtins[run.id] != .process_run) return;
        const call = run.kind.method;
        if (call.args.len != 1 or call.named.len != 0) return;
        const command = call.args[0];
        if (command.kind != .method or builtins[command.id] != .process_command) return;
        const plan = command.kind.method;
        if (plan.args.len != 2 or plan.named.len != 0 or plan.args[1].kind != .name) return;
        const vector = plan.args[1].kind.name;
        if (listPatternIndex(plan.args[0], vector) != 0) return;

        const replacement = try std.fmt.allocPrint(self.arena, "run.status @{s} ?", .{vector});
        const edit: Edit = .{ .span = value.span, .replacement = replacement };
        const fix = self.wholeRunValue(value) and try self.probeEditClean(edit);
        try self.diagnostics.append(self.arena, .{
            .severity = .warn,
            .code = "lint.prefer-run-argv",
            .message = try std.fmt.allocPrint(self.arena, "a command vector is rebuilt to be run; `{s}` runs it", .{replacement}),
            .span = value.span,
            .primary_marker = '^',
            .label = "the first element is already the program and `argv[0]`",
            .fix_edit = if (fix) edit else null,
            .help = if (fix) try std.fmt.allocPrint(self.arena, "run the vector -> {s}", .{replacement}) else null,
            .note = if (fix) null else "a run form is written as the whole value of a binding, assignment, or `return`; bind the status first",
        });
    }

    fn splicedVector(self: *Findings, command: ast.Command) !void {
        if (command.kind != .run) return;
        // Only the word that names the program: an argument may be absent.
        if (command.words.len == 0) return;
        const word = command.words[0];
        if (!word.splice or word.parts.len != 1 or word.parts[0] != .value) return;
        const ty = self.analysis.facts.types[word.parts[0].value.id];
        const view = self.analysis.facts.table.view();
        if (ty == .poison or view.desc(ty) != .list) return;
        var item: std.Io.Writer.Allocating = .init(self.arena);
        view.format(&item.writer, view.desc(ty).list) catch return error.OutOfMemory;
        try self.diagnostics.append(self.arena, .{
            .severity = .note,
            .code = "lint.prefer-non-empty-argv",
            .message = "this command vector may be empty, which fails only when it runs",
            .label = try std.fmt.allocPrint(self.arena, "this is a `List[{0s}]`; a `NonEmpty[{0s}]` always names a program", .{item.written()}),
            .span = word.span,
            .note = try std.fmt.allocPrint(self.arena, "declare the vector `NonEmpty[{0s}]` where it is built, or validate it with `.require(NonEmpty[{0s}])?`", .{item.written()}),
            .primary_marker = '-',
        });
    }

    /// Rust's signature policy accepts exactly a single bare or quoted
    /// command-word part. The native parser coalesces adjacent literal
    /// parts into one text buffer, so also check the written token boundary.
    /// A mixed word, splice, typed value or interpolation stops the scan.
    fn signatureWord(self: *Findings, word: ast.Word) ?[]const u8 {
        if (word.splice or word.parts.len != 1 or word.parts[0] != .text) return null;
        const raw = self.source.slice(word.span);
        if (raw.len == 0) return null;
        if (raw[0] == '"' or std.mem.startsWith(u8, raw, "r\"")) {
            var tokens = lexer.Lexer.init(self.source.text, word.span.start, word.span.end);
            const literal = tokens.next();
            if (literal.span.start != word.span.start or literal.span.end != word.span.end or
                (literal.tag != .string and literal.tag != .string_other))
                return null;
        } else if (std.mem.indexOfScalar(u8, raw, '"') != null) {
            return null;
        }
        return word.parts[0].text;
    }

    fn lintCommandSignature(self: *Findings, command: ast.Command) !void {
        if (command.kind != .run or command.words.len == 0 or self.keyed.command_signatures.len == 0) return;
        const head = self.signatureWord(command.words[0]) orelse return;
        const resolved = for (self.keyed.command_signatures) |configured| {
            if (std.mem.eql(u8, configured.config.name, head)) break configured;
        } else return;
        const signature = resolved.config;
        const arguments = try self.arena.alloc(?[]const u8, command.words.len - 1);
        var written: usize = 0;
        for (command.words[1..], arguments) |word, *argument| {
            argument.* = self.signatureWord(word);
            written += 1;
            if (argument.* == null) break;
        }
        switch (resolved.shape) {
            .flags => |flags| {
                const violations = try command_signature.unknownFlags(self.arena, flags, arguments[0..written]);
                if (violations.len == 0) return;
                const label = try signature.advice(self.arena);
                for (violations) |violation| try self.diagnostics.append(self.arena, .{
                    .severity = if (signature.hard()) .err else .warn,
                    .code = signature.code(),
                    .message = try std.fmt.allocPrint(self.arena, "`{s}` has no listed flag `{s}`", .{ signature.name, violation.flag }),
                    .span = command.words[violation.argument + 1].span,
                    .label = label,
                    .primary_marker = '^',
                });
            },
            .applet => |contract| {
                const span = if (command.words.len > 1) command.words[1].span else command.words[0].span;
                switch (try contract.argumentError(self.arena, arguments[0..written])) {
                    .skipped, .accepted => {},
                    .rejected => |reason| try self.diagnostics.append(self.arena, .{
                        .severity = if (signature.hard()) .err else .warn,
                        .code = signature.code(),
                        .message = try std.fmt.allocPrint(self.arena, "`{s}` rejects these arguments: {s}", .{ signature.name, reason }),
                        .span = span,
                        .label = if (signature.hard())
                            try std.fmt.allocPrint(self.arena, "the `cli main` contract of `{s}` rejects them", .{signature.name})
                        else
                            try signature.advice(self.arena),
                        .primary_marker = '^',
                    }),
                    .unsupported => try self.diagnostics.append(self.arena, .{
                        .severity = .err,
                        .code = signature.code(),
                        .message = try std.fmt.allocPrint(self.arena, "zxsh.unsupported: cannot check arguments to applet `{s}`", .{signature.name}),
                        .span = span,
                        .label = "the native parser could not judge these literal arguments",
                        .primary_marker = '^',
                    }),
                }
            },
        }
    }

    fn visit(self: *Findings, value: anytype) error{ OutOfMemory, WriteFailed, VerificationFailed }!void {
        const T = @TypeOf(value);
        const previous_expr = self.parent_expr;
        const filtered = self.filtered_items.items.len;
        defer self.filtered_items.shrinkRetainingCapacity(filtered);
        const previous_stmt = self.parent_stmt;
        const previous_path = self.statement_path;
        const previous_item_scope = self.in_item_scope;
        defer {
            self.in_item_scope = previous_item_scope;
            self.statement_path = previous_path;
            self.parent_expr = previous_expr;
            self.parent_stmt = previous_stmt;
        }
        const previous_function = self.function;
        const previous_reads = self.locals_read;
        const initializing_mark = self.initializing.items.len;
        defer {
            self.function = previous_function;
            self.locals_read = previous_reads;
            self.initializing.items.len = initializing_mark;
        }
        const previous_printed = self.printed_text;
        defer self.printed_text = previous_printed;
        if (T == ast.Command) {
            self.printed_text = if (value.kind == .run) .no else .word;
            if (!self.prefer_conversion) try self.lintCommandSignature(value);
        }
        const previous_suppressed = self.suppress_expression_rules;
        defer self.suppress_expression_rules = previous_suppressed;
        if (T == *ast.Block or T == *const ast.Block) {
            self.printed_text = .no;
            self.suppress_expression_rules = false;
        }
        if (T == ast.Word and self.printed_text == .word) {
            const text = std.mem.trimStart(u8, self.source.slice(value.span), "( ");
            if (std.mem.startsWith(u8, text, "f\"")) self.printed_text = .text;
        }
        var saved_names: ?usize = null;
        var saved_absence: ?usize = null;
        var saved_bytes: ?usize = null;
        var block_mark: ?usize = null;
        var absence_block_mark: ?usize = null;
        var byte_block_mark: ?usize = null;
        var arm_saved: ?bool = null;
        var capture_saved: ?bool = null;
        var regex_saved: ?bool = null;
        if (T == *ast.Expr or T == *const ast.Expr) {
            if (self.visited[value.id]) return;
            self.visited[value.id] = true;
            self.statement_path = false;
            if (!self.prefer_conversion and self.sentinels.items.len != 0) try self.emptySentinel(value);
            if (!self.prefer_conversion and value.kind == .is_result and self.asserted_condition != value)
                try self.outerTryResult(value.kind.is_result.value, testConstructor(value.kind.is_result));
            if (!self.prefer_conversion and !self.suppress_expression_rules) {
                if (previous_expr == null or previous_expr.?.kind != .paren) {
                    const core = unparenLocal(value);
                    if (core.kind == .binary) {
                        if (core.kind.binary.op == .mul) try self.preferSizeLiteral(value, core) else try self.preferIsEmpty(value, core);
                    }
                }
                if (value.kind == .index) try self.preferNegativeIndex(value);
                if (value.kind == .if_expr) try self.conditionPropagation(value.kind.if_expr.cond);
                if (!self.check_failed) try self.constructorRules(value);
                try self.redundantPathParse(value);
                try self.preferListSplicing(value);
                try self.mapLiteralChain(value);
                try self.nestedRecordUpdate(value);
                try self.knownFieldAccess(value);
                try self.preferOptionalPostfix(value);
                try self.preferRegexLiteral(value);
                try self.errorFallbackBlock(value);
            }
            self.parent_expr = value;
            switch (value.kind) {
                .call => |call| {
                    for (call.args) |arg| try self.choiceTail(arg);
                    if (!self.prefer_conversion and !self.suppress_expression_rules and call.named.len != 0) try self.namedArgumentSpread(value.id, call.named);
                    if (!self.prefer_conversion and self.analysis.facts.builtins[value.id] == .path_construct) try self.pathConstructor(value.span, call.args[0]);
                },
                .run_capture => |run| if (!self.prefer_conversion) {
                    try self.splicedVector(run.command);
                    for (run.tail) |command| try self.splicedVector(command);
                },
                .variant_payload => |payload| if (!self.prefer_conversion and self.analysis.facts.builtins[value.id] == .typed_error) {
                    try self.implicitMessageCall(value, payload.named);
                },
                .spawn => |spawn| if (!self.prefer_conversion and spawn == .run) {
                    for (spawn.run) |segment| try self.splicedVector(segment.command);
                },
                .@"try" => |inner| {
                    if (!self.prefer_conversion) {
                        if (!self.suppress_expression_rules) {
                            try self.redundantRequireTry(value, inner);
                            try self.preferRunArgv(value, inner);
                            try self.scalarDisplayParse(value, inner);
                            try self.jsonEncodeDecodeRoundtrip(inner);
                        }
                        capture_saved = self.in_capture;
                        self.in_capture = true;
                    }
                    if (!self.suppress_expression_rules) try self.propagatedConversion(value, inner);
                },
                .unary => |unary| if (!self.prefer_conversion) {
                    if (unary.op == .not) {
                        const inner = unary.operand;
                        if (inner.kind == .method or inner.kind == .call) try self.negated_calls.put(self.arena, inner.id, value.span);
                    }
                },
                .retry_delays, .retry_backoff, .recovery => {
                    const body = switch (value.kind) {
                        .recovery => |block| block,
                        inline .retry_delays, .retry_backoff => |retry| retry.body,
                        else => unreachable,
                    };
                    try self.attemptTail(value, body);
                    capture_saved = self.in_capture;
                    self.in_capture = true;
                    regex_saved = self.regex_recovery_context;
                    self.regex_recovery_context = true;
                },
                .method => |method| if (!self.prefer_conversion) {
                    for (method.args) |arg| try self.choiceTail(arg);
                    if (ast.SchemaPolicy.fromMethod(method.name) != null and method.args.len == 1 and method.args[0].kind == .name)
                        try self.used_type_names.put(self.arena, method.args[0].kind.name, {});
                    if (!self.suppress_expression_rules) {
                        if (method.named.len != 0) try self.namedArgumentSpread(value.id, method.named);
                        try self.pathSinks(value, method);
                        if (std.mem.eql(u8, method.name, "starts_with")) try self.pathTextQuery(value, method);
                        try self.redundantDefaults(method);
                        try self.argumentLabel(value);
                        try self.fsRootReceiver(value, method);
                        try self.preferSlice(value);
                        try self.durationArithmetic(value, method);
                        try self.lookupFallback(value, method, previous_expr != null);
                        if (std.mem.eql(u8, method.name, "lines")) try self.preferReadLines(value);
                        if (std.mem.eql(u8, method.name, "write")) try self.preferWriteLines(value, method);
                        try self.preferStringConcat(value, method);
                        try self.assertionHelperForMethod(value, method);
                    }
                    try self.preferIn(value, method);
                    if (self.keyed.env_string) try self.envGetString(value);
                    switch (self.analysis.facts.builtins[value.id]) {
                        .typed_error => try self.implicitMessageCall(value, method.named),
                        else => {},
                    }
                },
                .record => |fields| if (!self.prefer_conversion and !self.suppress_expression_rules) {
                    for (fields) |field| try self.envPathList(field);
                },
                .record_spread => |entries| if (!self.prefer_conversion and !self.suppress_expression_rules) {
                    for (entries) |entry| if (entry == .field) try self.envPathList(entry.field);
                },
                .string => |literal| if (!self.prefer_conversion) {
                    try self.stringLiteral(value, literal);
                    if (!self.check_failed) try self.missingFPrefix(value);
                },
                .path => if (!self.prefer_conversion and !self.check_failed) try self.missingFPrefix(value),
                .fstring, .fpath => |parts| if (!self.prefer_conversion) {
                    if (!self.suppress_expression_rules) try self.redundantSingleInterpolation(value, parts, value.kind == .fpath);
                    try self.interpolatedPathDisplays(parts);
                },
                .field => |field| if (!self.prefer_conversion and self.keyed.env_string) {
                    const target = unparenLocal(field.target);
                    if (target.kind == .field and std.mem.eql(u8, target.kind.field.name, "Str")) {
                        const root = unparenLocal(target.kind.field.target);
                        if (root.kind == .name and std.mem.eql(u8, root.kind.name, "env") and envIdent(field.name)) try self.envString(value, field.name);
                    }
                },
                .pipeline => |p| if (!self.prefer_conversion) {
                    if (p.named_callback == null) try self.stageCallable(if (p.stage == .flat_map) "flat-map" else @tagName(p.stage), p.stage_span, p.binding, p.body);
                    try self.prepareStreamPredicate(value, p);
                    if (self.keyed.item_shorthand) try self.itemShorthand(p.body, p.binding, p.binding_span, p.stage_span.start);
                },
                .count_pipeline => |p| if (self.keyed.item_shorthand and !self.prefer_conversion) try self.itemShorthand(p.key.body, p.key.binding, p.key.binding_span, p.stage.start),
                .sort_pipeline => |p| if (!self.prefer_conversion) {
                    if (p.key) |key| {
                        if (key.named == null) try self.stageCallable("sort-by", p.stage, key.binding, key.body);
                        if (self.keyed.item_shorthand) try self.itemShorthand(key.body, key.binding, key.binding_span, p.stage.start);
                    }
                },
                .key_pipeline => |p| if (self.keyed.item_shorthand and !self.prefer_conversion) try self.itemShorthand(p.key.body, p.key.binding, p.key.binding_span, p.stage.start),
                .parallel_pipeline => |p| {
                    if (p.jobs) |jobs| if (!self.prefer_conversion) {
                        const lead = std.mem.trimEnd(u8, self.source.text[0..jobs.span.start], " ");
                        if (std.mem.endsWith(u8, lead, "jobs:")) try self.namedArgumentPun("jobs", jobs, .{ .start = @intCast(lead.len - "jobs:".len), .end = jobs.span.end });
                    };
                    if (self.keyed.item_shorthand and !self.prefer_conversion) try self.itemShorthand(p.callback.body, p.callback.binding, p.callback.binding_span, p.stage.start);
                },
                .binary => |binary| if (!self.prefer_conversion) {
                    if (binary.op == .fallback) {
                        regex_saved = self.regex_recovery_context;
                        self.regex_recovery_context = true;
                    }
                    if (!self.suppress_expression_rules and (binary.op == .eq or binary.op == .ne)) {
                        try self.lookupAbsence(value, binary);
                        try self.pathComparison(value, binary);
                    }
                    if (binary.op == .add) try self.blockString(value);
                    if (binary.op == .fallback) {
                    try self.redundantFallback(value, binary.lhs, binary.rhs, previous_expr);
                    if (self.keyed.item_shorthand) {
                        const rhs = unparenLocal(binary.rhs);
                        if (rhs.kind == .block) {
                            if (rhs.kind.block.fallback_binding) |binding| {
                                try self.itemShorthand(rhs.kind.block, binding.name, binding.span, null);
                            } else if (rhs.kind.block.parameters.len == 1) {
                                const param_span = rhs.kind.block.parameters[0];
                                const raw_name = std.mem.trim(u8, self.source.slice(param_span), " \t|");
                                try self.itemShorthand(rhs.kind.block, raw_name, param_span, null);
                            }
                        }
                    }
                    }
                },
                .result_match_values => |m| {
                    if (!self.prefer_conversion) {
                        for (m.arms) |arm| {
                            try self.markStatementCall(arm.value, true);
                            try self.coreAssertStatement(arm.value);
                        }
                    }
                    regex_saved = self.regex_recovery_context;
                    self.regex_recovery_context = true;
                    if (m.arms.len == 2 and m.arms[0].pattern != m.arms[1].pattern and m.arms[1].binding == null) {
                        arm_saved = self.in_match_arm;
                        self.in_match_arm = true;
                    }
                },
                .scope => |scope| try self.value_tails.append(self.arena, scope),
                .within_scope => |scope| try self.attemptTail(value, scope.body),
                .scalar_match => |m| if (!m.pattern_condition and !m.pattern_test) {
                    if (!self.prefer_conversion) {
                        for (m.arms) |arm| {
                            try self.markStatementCall(arm.value, true);
                            try self.coreAssertStatement(arm.value);
                        }
                    }
                    regex_saved = self.regex_recovery_context;
                    self.regex_recovery_context = true;
                    arm_saved = self.in_match_arm;
                    self.in_match_arm = true;
                },
                else => {},
            }
        } else if (T == *ast.Stmt or T == *const ast.Stmt) {
            if (value.kind == .let) {
                if (value.kind.let.name) |name| try self.initializing.append(self.arena, name);
                self.constant = if (value.kind.let.constant) value.kind.let.value else null;
            }
            if (!self.prefer_conversion and value.kind == .expr) try self.markStatementCall(value.kind.expr, value.spelling != .postfix_guard);
            self.parent_stmt = value;
            self.parent_expr = null;
            if (value.kind == .@"if" and value.kind.@"if".comprehension_filter != null) try self.testedNames(value.kind.@"if".cond);
            // A return and a propagation have different destinations inside
            // a capture or a deferred action. Only descend statement blocks.
            self.statement_path = switch (value.kind) {
                .func => |f| f.kind == .proc or f.kind == .pure,
                .@"if", .@"for", .@"while", .guard, .if_let, .result_match => previous_path,
                else => false,
            };
            try self.statement(value, previous_stmt);
            if (!self.prefer_conversion and !self.suppress_expression_rules and !self.check_failed) {
                if (pipelineStatementValue(value)) |whole| try self.nestedPipeline(whole);
            }
            if (value.kind == .func and !self.prefer_conversion) {
                self.function = self.analysis.facts.func_index.get(value.kind.func);
                self.locals_read = if (self.function) |index| try self.readLocals(index) else &.{};
                saved_names = self.names.items.len;
                saved_absence = self.absence_bindings.items.len;
                saved_bytes = self.bytes_bindings.items.len;
                for (value.kind.func.params) |param| {
                    try self.names.append(self.arena, param.name);
                    try self.name_mutability.append(self.arena, false);
                    try self.name_materialized.append(self.arena, false);
                    try self.name_module.append(self.arena, false);
                    try self.absence_bindings.append(self.arena, .{ .name = param.name, .lookup = false });
                    try self.bytes_bindings.append(self.arena, .{ .name = param.name, .len = null });
                }
                self.tail_stmts.clearRetainingCapacity();
                try self.collectTail(value.kind.func.body);
                try self.tailResultHooks(value.kind.func.body);
                if (self.function) |index| {
                    try self.lintFunctionTailRules(value, value.kind.func, index);
                    const info = &self.analysis.facts.funcs[index];
                    if (info.decl.kind != .stream and unitResult(&self.analysis.facts, info.ret)) try self.tempdirScope(value.kind.func.body.stmts, false);
                    if (!self.prefer_conversion and !self.check_failed) {
                        if (info.decl.ret != null) try self.expectedTail(value.kind.func.body, info.ret);
                        for (value.kind.func.params, 0..) |param, i| if (param.default) |default| {
                            if (param.ty != null and i < info.params.len) try self.expectedVariants(default, info.params[i]);
                        };
                    }
                }
            }
            if (value.kind == .result_match) {
                const m = value.kind.result_match;
                const saved_regex = self.regex_recovery_context;
                self.regex_recovery_context = true;
                defer self.regex_recovery_context = saved_regex;
                try self.visit(m.value);
                const saved_arm = self.in_match_arm;
                self.in_match_arm = true;
                try self.visit(m.success);
                try self.visit(m.failure);
                self.in_match_arm = saved_arm;
                return;
            }
        } else if (T == *ast.TypeExpr or T == *const ast.TypeExpr) {
            const declared = if (self.parent_stmt) |stmt| stmt.kind == .type_decl and stmt.kind.type_decl.value == value else false;
            // Rust doesn't count the fields of an error family.
            const in_error = if (self.parent_stmt) |stmt| stmt.kind == .type_decl and stmt.kind.type_decl.value.error_variants.len != 0 else false;
            if (!self.prefer_conversion and value.module == null and value.name.len != 0) {
                if (!in_error and (!declared or value.variants == null)) try self.used_type_names.put(self.arena, value.name, {});
                if (self.keyed.set_ and !self.set_fixes.contains(value.span.start)) {
                    if (self.boolMapElement(value)) |element| try self.set_annotations.append(self.arena, .{ .span = value.span, .element = element });
                }
            }
        } else if (T == ast.Block) {
            if (value.atomic_replacement) {
                // Walk only the written destination and body. The parser also
                // emits a hidden temporary, cleanup and rename at borrowed spans.
                const body = value.stmts[3].kind.expr.kind.block;
                if (!self.prefer_conversion and self.blockExits(body)) {
                    try self.diagnostics.append(self.arena, .{
                        .severity = .warn,
                        .code = "lint.atomically-never-replaces",
                        .primary_marker = '^',
                        .message = "this `atomically replace` never replaces its destination",
                        .label = "the body leaves on every path, so the rename after it never runs",
                        .span = .{ .start = previous_stmt.?.span.start, .end = body.span.start },
                        .note = "leaving the body early discards the temporary file and publishes nothing; let the body run to its end on the path that should replace the destination",
                    });
                }
                try self.visit(value.stmts[0].kind.let.value);
                const temporary = value.stmts[1].kind.let.name.?;
                try self.names.append(self.arena, temporary);
                defer _ = self.names.pop();
                try self.name_mutability.append(self.arena, false);
                defer _ = self.name_mutability.pop();
                try self.name_materialized.append(self.arena, false);
                defer _ = self.name_materialized.pop();
                try self.name_module.append(self.arena, false);
                defer _ = self.name_module.pop();
                try self.visit(body);
                return;
            }
            if (previous_expr) |parent| switch (parent.kind) {
                .pipeline, .parallel_pipeline, .sort_pipeline, .count_pipeline, .key_pipeline, .fold_pipeline, .reduce_by => self.in_item_scope = true,
                else => {},
            };
            if (value.fallback_binding) |binding| if (binding.name[0] == 0) {
                self.in_item_scope = true;
            };
            block_mark = self.names.items.len;
            absence_block_mark = self.absence_bindings.items.len;
            byte_block_mark = self.bytes_bindings.items.len;
            try self.scope_starts.append(self.arena, block_mark.?);
            if (self.in_match_arm) {
                if (value.stmts.len == 1) self.arm_block = value;
                // A block inside this one isn't an arm's.
                arm_saved = true;
                self.in_match_arm = false;
            }
            if (!self.prefer_conversion) try self.lintContextScopeScaffolds(value.stmts);
            if (!self.prefer_conversion) try self.freshMapInitializations(value.stmts);
            if (!self.prefer_conversion) try self.preferListElementAssignment(value.stmts);
            if (!self.prefer_conversion and !self.check_failed) try self.counterLoops(&value);
            if (!self.prefer_conversion and !self.check_failed) try self.mapSets(value.stmts);
            if (!self.prefer_conversion) try self.preferRecordDestructuring(value.stmts);
            if (!self.prefer_conversion and self.keyed.text_pattern) try self.textPattern(value);
            if (!self.prefer_conversion and !self.check_failed) try self.pathScopes(value.stmts, true);
            if (!self.prefer_conversion) try self.redundantClosesInSequence(value.stmts);
            if (!self.prefer_conversion) try wait_until.report(self.arena, self.source, value.stmts, &self.diagnostics);
            if (!self.prefer_conversion) try self.booleanGuards(value.stmts);
            if (!self.prefer_conversion) try self.adjacentStatements(value.stmts);
            if (!self.prefer_conversion) try self.testExpectRun(value.stmts);
            if (!self.prefer_conversion) try self.repeatedTimeouts(value.stmts);
            if (!self.prefer_conversion) try self.emptyFallbacks(value.stmts);
        } else if (T == ast.Word) {
            if (!self.prefer_conversion) {
                try self.commandValue(value);
                try self.commandFmt(value);
                try self.commandInterpolation(value);
                try self.commandPathDisplay(value);
            }
            for (value.parts) |part| switch (part) {
                .text => {},
                .value => |expr| {
                    if (self.source.text[value.span.start] != '$' and value.span.start == expr.span.start) self.bare_word = expr;
                    const saved = self.suppress_expression_rules;
                    const literal = isEmbeddedCommandLiteral(expr);
                    if (literal) self.suppress_expression_rules = true;
                    const reported = self.diagnostics.items.len;
                    try self.visit(expr);
                    self.suppress_expression_rules = saved;
                    // Only within `(...)` or `${...}` can any expression stand in
                    // for the one that is written.
                    const at = expr.span.start;
                    const delimited = expr.kind == .paren or (at != 0 and std.mem.indexOfScalar(u8, "({", self.source.text[at - 1]) != null);
                    if (!literal and !delimited) for (self.diagnostics.items[reported..]) |*finding| {
                        if (finding.fix_edit == null) continue;
                        finding.fix_edit = null;
                        finding.help = null;
                    };
                },
            };
            return;
        } else if (T == ast.NamedArg) {
            try self.namedArgumentPun(value.name, value.value, value.span);
        }
        switch (@typeInfo(T)) {
            .pointer => |pointer| switch (pointer.size) {
                .one => try self.visit(value.*),
                .slice => if (pointer.child != u8) {
                    for (value, 0..) |child, i| {
                        if (pointer.child == *ast.Stmt and i != 0 and !self.prefer_conversion and !self.suppress_expression_rules and !self.check_failed)
                            try self.linearPipeline(value[i - 1], child);
                        try self.visit(child);
                    }
                },
                else => {},
            },
            .optional => if (value) |child| try self.visit(child),
            .@"struct" => |structure| inline for (structure.field_names) |field| {
                try self.visit(@field(value, field));
            },
            .@"union" => |info| if (info.tag_type != null) {
                switch (value) {
                    inline else => |child| try self.visit(child),
                }
            },
            else => {},
        }
        if (T == *ast.Expr or T == *const ast.Expr) {
            if (!self.prefer_conversion and value.kind == .pipeline) try self.redundantPipelineStage(value);
        }
        if (capture_saved) |saved| self.in_capture = saved;
        if (arm_saved) |saved| self.in_match_arm = saved;
        if (regex_saved) |saved| self.regex_recovery_context = saved;
        if (saved_names) |len| {
            self.names.items.len = len;
            self.name_mutability.items.len = len;
            self.name_materialized.items.len = len;
            self.name_module.items.len = len;
        }
        if (saved_absence) |len| self.absence_bindings.items.len = len;
        if (saved_bytes) |len| self.bytes_bindings.items.len = len;
        if (block_mark) |mark| {
            self.names.items.len = mark;
            self.name_mutability.items.len = mark;
            self.name_materialized.items.len = mark;
            self.name_module.items.len = mark;
            _ = self.scope_starts.pop();
        }
        if (absence_block_mark) |mark| self.absence_bindings.items.len = mark;
        if (byte_block_mark) |mark| self.bytes_bindings.items.len = mark;
    }

    fn scanPathReads(self: *Findings, value: anytype, root: []const u8, spans: *std.ArrayList(Span)) error{OutOfMemory}!void {
        const T = @TypeOf(value);
        if (T == *ast.Expr or T == *const ast.Expr) {
            if (value.kind == .@"try") {
                const inner = unparenLocal(value.kind.@"try");
                if (inner.kind == .method) {
                    const method = inner.kind.method;
                    const receiver = unparenLocal(method.receiver);
                    if (std.mem.eql(u8, method.name, "host_path") and method.args.len == 0 and method.named.len == 0 and
                        receiver.kind == .name and std.mem.eql(u8, receiver.kind.name, root))
                    {
                        try spans.append(self.arena, value.span);
                    }
                }
            }
        }
        switch (@typeInfo(T)) {
            .pointer => |pointer| switch (pointer.size) {
                .one => try self.scanPathReads(value.*, root, spans),
                .slice => if (pointer.child != u8) {
                    for (value) |child| try self.scanPathReads(child, root, spans);
                },
                else => {},
            },
            .optional => if (value) |child| try self.scanPathReads(child, root, spans),
            .@"struct" => |structure| inline for (structure.field_names) |field| {
                try self.scanPathReads(@field(value, field), root, spans);
            },
            .@"union" => |info| if (info.tag_type != null) {
                switch (value) {
                    inline else => |child| try self.scanPathReads(child, root, spans),
                }
            },
            else => {},
        }
    }

    const PathMethod = @FieldType(ast.Expr.Kind, "method");

    fn pathMethod(self: *Findings, stmt: *const ast.Stmt, operation: []const u8) ?PathMethod {
        if (stmt.kind != .expr) return null;
        const expr = stmt.kind.expr;
        const core = if (expr.kind == .@"try") expr.kind.@"try" else expr;
        if (core.kind != .method) return null;
        const method = core.kind.method;
        if (method.receiver.kind != .name or self.analysis.facts.types[method.receiver.id] != .path) return null;
        return if (std.mem.eql(u8, method.name, operation)) method else null;
    }

    fn trueFlag(arg: ast.NamedArg, name: []const u8) bool {
        return std.mem.eql(u8, arg.name, name) and arg.value.kind == .boolean and arg.value.kind.boolean;
    }

    fn removesPath(self: *Findings, stmt: *const ast.Stmt, name: []const u8, deferred: bool) bool {
        var action = stmt;
        if (deferred) {
            if (stmt.kind != .deferred or stmt.kind.deferred.on_error) return false;
            const body = stmt.kind.deferred.body;
            if (body.deferred_call == .none) return false;
            action = body.stmts[0];
        }
        const remove = self.pathMethod(action, "remove") orelse return false;
        return exprIsDirectName(remove.receiver, name) and remove.args.len == 0 and
            (remove.named.len == 0 or (remove.named.len == 1 and trueFlag(remove.named[0], "missing_ok")));
    }

    fn pathBinding(stmt: *const ast.Stmt, name: []const u8) ?*const ast.Expr {
        if (stmt.kind != .let) return null;
        const binding = stmt.kind.let;
        if (binding.mutable or binding.constant or !std.mem.eql(u8, binding.name orelse return null, name)) return null;
        return binding.value;
    }

    fn pathScopes(self: *Findings, stmts: []const *const ast.Stmt, local: bool) !void {
        for (stmts, 0..) |stmt, i| {
            if (self.pathMethod(stmt, "mkdir")) |mkdir| {
                if (i == 0 or i + 1 >= stmts.len or mkdir.args.len != 0 or mkdir.named.len != 0) continue;
                const name = mkdir.receiver.kind.name;
                if (!self.removesPath(stmts[i - 1], name, false) or !self.removesPath(stmts[i + 1], name, true)) continue;
                const edit = if (local and i >= 2) try self.directoryEdit(stmts, i, name) else null;
                try self.add("lint.prefer-tempdir", "prefer `tempdir NAME at PATH` for a scratch directory", "these three statements are `tempdir NAME at PATH { ... }` around the rest of the block", stmts[i - 1].span.join(stmts[i + 1].span), edit);
                if (edit) |fix| self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "rewrite as `tempdir ... at ...` -> {s}", .{fix.replacement});
            }
            const rename = self.pathMethod(stmt, "rename") orelse continue;
            if (rename.args.len != 0 or rename.named.len != 2 or !std.mem.eql(u8, rename.named[0].name, "to") or !trueFlag(rename.named[1], "overwrite")) continue;
            const name = rename.receiver.kind.name;
            var binding = i;
            var clear: ?usize = null;
            while (binding != 0) {
                binding -= 1;
                if (self.removesPath(stmts[binding], name, false)) clear = binding;
                if (stmts[binding].kind != .let or !std.mem.eql(u8, stmts[binding].kind.let.name orelse continue, name)) continue;
                const path = pathBinding(stmts[binding], name) orelse break;
                const start = clear orelse break;
                var reason: []const u8 = "the statements of a file are not moved into a block";
                const edit = if (local) try self.publicationEdit(stmts, binding, start, i, name, path, rename.named[0].value, &reason) else null;
                try self.add("lint.prefer-atomically-replace", "prefer `atomically replace DEST as NAME` for a file renamed into place", "these statements produce a file at a temporary path and rename it over its destination", stmts[binding].span.join(stmt.span), edit);
                if (edit) |fix| self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "rewrite as `atomically replace ... as ...` -> {s}", .{fix.replacement});
                if (edit == null) self.diagnostics.items[self.diagnostics.items.len - 1].note = try std.fmt.allocPrint(self.arena, "no automatic rewrite: {s}; `atomically replace` names a fresh hidden path beside the destination, removes it however the block ends, and renames it with `overwrite: true` after the block", .{reason});
                break;
            }
        }
    }

    // A new block releases its own resources at an earlier point. Only
    // move cleanup past statements whose bindings cannot carry handles.
    fn ownsNothing(self: *Findings, stmt: *const ast.Stmt) bool {
        const expr = switch (stmt.kind) {
            .let => |binding| binding.value,
            .expr => |expr| expr,
            .@"if", .@"for", .@"while", .assert, .assign, .@"return" => return true,
            else => return false,
        };
        const ty = self.analysis.facts.types[expr.id];
        return switch (ty) {
            .unit, .bool, .int, .uint, .str, .path, .bytes => true,
            else => self.isResultUnitType(ty),
        };
    }

    fn directoryEdit(self: *Findings, stmts: []const *const ast.Stmt, mkdir: usize, name: []const u8) !?Edit {
        const path = pathBinding(stmts[mkdir - 2], name) orelse return null;
        for (stmts[0 .. mkdir - 2]) |stmt| if (!self.ownsNothing(stmt)) return null;
        const last = stmts[stmts.len - 1];
        if (last.kind == .expr) {
            const ty = self.analysis.facts.types[last.kind.expr.id];
            if (ty != .unit and !self.isResultUnitType(ty)) {
                const index = self.function orelse return null;
                const body = self.analysis.facts.funcs[index].decl.body;
                if (body.stmts.ptr != stmts.ptr or self.resultReturnOk() != ty) return null;
            }
        } else if (last.kind == .@"if" or last.kind == .result_match) return null;
        const header = try std.fmt.allocPrint(self.arena, "tempdir {s} at {s} {{", .{ name, self.source.slice(path.span) });
        return self.pathScopeEdit(stmts[mkdir - 2 ..], header, false);
    }

    fn pathComponent(expr: *const ast.Expr, dest: []const u8, component: []const u8) bool {
        return switch (expr.kind) {
            .field => |field| exprIsDirectName(field.target, dest) and std.mem.eql(u8, field.name, component),
            .method => |method| method.args.len == 0 and method.named.len == 0 and
                exprIsDirectName(method.receiver, dest) and std.mem.eql(u8, method.name, component),
            else => false,
        };
    }

    fn temporarySibling(parts: []const ast.FPart, dest: []const u8) bool {
        if (parts.len < 2 or parts[0] != .expr or parts[1] != .text or parts[1].text.len == 0) return false;
        const suffix = parts[1].text;
        if (exprIsDirectName(parts[0].expr, dest)) return parts.len == 2 and std.mem.indexOfScalar(u8, suffix, '/') == null;
        if (!pathComponent(parts[0].expr, dest, "parent") or suffix[0] != '/' or
            (suffix.len == 1 and parts.len == 2) or std.mem.indexOfScalar(u8, suffix[1..], '/') != null) return false;
        for (parts[2..]) |part| switch (part) {
            .expr => |expr| if (!pathComponent(expr, dest, "name")) return false,
            .text => |text| if (std.mem.indexOfScalar(u8, text, '/') != null) return false,
            else => return false,
        };
        return true;
    }

    fn publicationEdit(self: *Findings, stmts: []const *const ast.Stmt, binding: usize, clear: usize, rename: usize, name: []const u8, path: *const ast.Expr, dest: *const ast.Expr, reason: *[]const u8) !?Edit {
        reason.* = "the temporary path is not cleared and then given a deferred removal by two adjacent statements";
        if (clear + 1 >= rename or !self.removesPath(stmts[clear + 1], name, true)) return null;
        reason.* = "statements follow the rename in its block";
        if (rename + 1 != stmts.len) return null;
        reason.* = "the result of the rename is the value of its block, not a failure that propagates";
        if (stmts[rename].kind.expr.kind != .@"try") {
            const index = self.function orelse return null;
            const func = self.analysis.facts.funcs[index].decl;
            if (func.kind != .proc or func.body.stmts.ptr != stmts.ptr) return null;
        }
        reason.* = "the temporary path is not written `fp\"{DEST}SUFFIX\"` or `fp\"{DEST.parent}/NAME\"` for a destination that is a local name";
        if (dest.kind != .name or path.kind != .fpath or !temporarySibling(path.kind.fpath, dest.kind.name)) return null;
        reason.* = "nothing is produced between the removal and the rename";
        if (clear + 2 == rename) return null;
        reason.* = "the destination is not an immutable local, or a statement in between rebinds it";
        var immutable = self.receiverStable(dest.kind.name);
        for (stmts[0..binding]) |stmt| {
            if (stmt.kind != .let) continue;
            if (std.mem.eql(u8, stmt.kind.let.name orelse continue, dest.kind.name)) immutable = !stmt.kind.let.mutable;
        }
        if (!immutable) return null;
        for (stmts[clear + 2 .. rename]) |stmt| {
            if (stmt.kind == .let and std.mem.eql(u8, stmt.kind.let.name orelse "", dest.kind.name)) return null;
            if (!self.ownsNothing(stmt)) {
                reason.* = "a statement in between registers a defer or may own a handle, which a block would release before the rename";
                return null;
            }
        }
        reason.* = "a statement between the binding and the removal names the temporary path";
        if (clear != binding + 1) return null;
        reason.* = "the statements do not each start a line of their own, or a comment sits among them";
        const header = try std.fmt.allocPrint(self.arena, "atomically replace {s} as {s} {{", .{ dest.kind.name, name });
        return self.pathScopeEdit(stmts[binding..], header, true);
    }

    fn pathScopeEdit(self: *Findings, stmts: []const *const ast.Stmt, header: []const u8, publish: bool) !?Edit {
        const source = self.source.text;
        const indent = self.lineIndent(stmts[0].span);
        for (stmts) |stmt| {
            const start = stmt.span.start;
            if (start < indent.len or !std.mem.allEqual(u8, source[start - indent.len .. start], ' ')) return null;
            if (start != indent.len and source[start - indent.len - 1] != '\n') return null;
        }
        const head_end = self.statementLabelSpan(stmts[if (publish) 2 else 3].span).end;
        const tail = self.statementLabelSpan(stmts[stmts.len - 1].span);
        const span = stmts[0].span.join(tail);
        if (head_end < span.start or tail.end < head_end) return null;
        if (tail.end < source.len and source[tail.end] != '\n') return null;
        if (head_end >= source.len or source[head_end] != '\n' or fmt.containsComment(self.source.slice(span))) return null;
        const body_end = if (publish) self.statementLabelSpan(stmts[stmts.len - 2].span).end else tail.end;
        if (body_end < head_end or body_end > tail.end) return null;
        var scan = lexer.Lexer.init(source, head_end, body_end);
        while (true) {
            const token = scan.next();
            if (token.tag == .eof) break;
            if (token.tag != .newline and std.mem.indexOfScalar(u8, self.source.slice(token.span), '\n') != null) return null;
        }
        var out: std.ArrayList(u8) = .empty;
        try out.appendSlice(self.arena, header);
        var lines = std.mem.splitScalar(u8, source[head_end..body_end], '\n');
        _ = lines.next();
        var leading = publish;
        while (lines.next()) |line| {
            const blank = std.mem.trim(u8, line, " \t\r").len == 0;
            if (leading and blank) continue;
            leading = false;
            try out.append(self.arena, '\n');
            if (!blank) try out.appendSlice(self.arena, "  ");
            try out.appendSlice(self.arena, line);
        }
        try out.append(self.arena, '\n');
        try out.appendSlice(self.arena, indent);
        try out.append(self.arena, '}');
        const edit: Edit = .{ .span = span, .replacement = out.items };
        return if (try self.probeEditClean(edit)) edit else null;
    }

    /// `stmts` are those of the script, of a function that gives no value or of
    /// a loop.
    fn tempdirScope(self: *Findings, stmts: []const *const ast.Stmt, script: bool) !void {
        if (self.prefer_conversion or !self.keyed.tempdir_scope) return;
        const isHostPathRead = struct {
            fn f(expr: *const ast.Expr, root: []const u8) bool {
                const unwrapped = unparenLocal(expr);
                if (unwrapped.kind != .@"try") return false;
                const inner = unparenLocal(unwrapped.kind.@"try");
                if (inner.kind != .method) return false;
                const method = inner.kind.method;
                const receiver = unparenLocal(method.receiver);
                return std.mem.eql(u8, method.name, "host_path") and method.args.len == 0 and method.named.len == 0 and
                    receiver.kind == .name and std.mem.eql(u8, receiver.kind.name, root);
            }
        }.f;
        for (stmts, 0..) |stmt, index| {
            if (stmt.kind != .let or stmt.kind.let.ty != null) continue;
            const binding = stmt.kind.let;
            const root = binding.name orelse continue;
            const open_value = unparenLocal(binding.value);
            if (open_value.kind != .@"try") continue;
            const created = unparenLocal(open_value.kind.@"try");
            if (created.kind != .method) continue;
            const created_method = created.kind.method;
            const created_receiver = unparenLocal(created_method.receiver);
            if (!std.mem.eql(u8, created_method.name, "tempdir") or created_method.args.len != 0 or created_method.named.len != 0 or
                created_receiver.kind != .name or !std.mem.eql(u8, created_receiver.kind.name, "fs")) continue;
            if (index + 1 >= stmts.len) continue;
            const defer_stmt = stmts[index + 1];
            if (defer_stmt.kind != .deferred or defer_stmt.kind.deferred.on_error) continue;
            const defer_body = defer_stmt.kind.deferred.body;
            if (defer_body.stmts.len != 1 or defer_body.stmts[0].kind != .expr or self.source.text[defer_body.span.start] == '{') continue;
            const close_value = unparenLocal(defer_body.stmts[0].kind.expr);
            if (close_value.kind != .@"try") continue;
            const close_call = unparenLocal(close_value.kind.@"try");
            if (close_call.kind != .method) continue;
            const close_method = close_call.kind.method;
            const close_receiver = unparenLocal(close_method.receiver);
            if (!std.mem.eql(u8, close_method.name, "close") or close_method.args.len != 0 or close_method.named.len != 0 or
                close_receiver.kind != .name or !std.mem.eql(u8, close_receiver.kind.name, root)) continue;
            var binder = root;
            var start = index + 2;
            if (start < stmts.len and stmts[start].kind == .let and stmts[start].kind.let.ty == null) {
                const path_binding = stmts[start].kind.let;
                if (path_binding.name) |path_name| {
                    if (!std.mem.eql(u8, path_name, "_") and isHostPathRead(path_binding.value, root)) {
                        binder = path_name;
                        start += 1;
                    }
                }
            }
            if (start >= stmts.len) continue;
            const rest = stmts[start..];
            var blocked = false;
            for (rest) |rest_stmt| {
                switch (rest_stmt.kind) {
                    .func, .type_decl, .use => blocked = true,
                    // The rest of a script moves into the block, and with it
                    // what a function above reads.
                    .let => |moved| blocked = moved.exported or script and
                        (moved.constant or (moved.name != null and exprReferencesName(stmts[0..start], moved.name.?))),
                    else => {},
                }
                if (blocked) break;
            }
            if (blocked) continue;
            const tail = rest[rest.len - 1];
            if (tail.kind == .@"return" or tail.kind == .@"break" or tail.kind == .break_value or tail.kind == .@"continue") continue;
            if (tail.kind == .expr and tail.kind.expr.kind != .scalar_match and tail.kind.expr.kind != .result_match_values and self.analysis.facts.types[tail.kind.expr.id] != .unit) continue;
            const first = rest[0];
            const last_end = tail.span.end;
            const rest_text = self.source.text[first.span.start..last_end];
            const spellings = wordCount(rest_text, root);
            if (!std.mem.eql(u8, binder, root) and spellings != 0) continue;
            var path_reads: std.ArrayList(Span) = .empty;
            try self.scanPathReads(rest, root, &path_reads);
            if (spellings != path_reads.items.len) continue;
            const fix = self.tempdirRewrite(stmt.span, first.span, last_end, binder, path_reads.items);
            try self.diagnostics.append(self.arena, .{
                .severity = .warn,
                .code = "lint.prefer-tempdir-scope",
                .message = "this temporary directory is used only through its path; a `tempdir` scope binds the path and removes the directory",
                .label = try std.fmt.allocPrint(self.arena, "`tempdir {s} {{ ... }}` scopes the rest of this block", .{binder}),
                .span = stmt.span,
                .fix_edit = fix,
                .primary_marker = '^',
            });
            if (fix != null) {
                self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "move the rest of the block into a `tempdir` scope -> {s}", .{fix.?.replacement});
            }
        }
    }

    fn tempdirRewrite(self: *Findings, open: Span, first: Span, last_end: u32, binder: []const u8, path_reads: []const Span) ?Edit {
        const text = self.source.text;
        var line_start: u32 = open.start;
        while (line_start > 0 and text[line_start - 1] != '\n') line_start -= 1;
        const indent = text[line_start..open.start];
        for (indent) |c| if (c != ' ') return null;
        var body_start: u32 = first.start;
        while (body_start > 0 and text[body_start - 1] != '\n') body_start -= 1;
        if (body_start <= open.start) return null;
        if (std.mem.indexOfScalar(u8, text[open.start..body_start], '#') != null) return null;
        var end = last_end;
        while (end > body_start and (text[end - 1] == '\n' or text[end - 1] == ';')) end -= 1;
        const body = text[body_start..end];
        if (std.mem.indexOf(u8, body, "\"\"\"") != null) return null;
        const TextEdit = struct { span: Span, replacement: []const u8 };
        var edits: std.ArrayList(TextEdit) = .empty;
        const header = std.fmt.allocPrint(self.arena, "tempdir {s} {{\n", .{binder}) catch return null;
        edits.append(self.arena, .{ .span = .{ .start = open.start, .end = body_start }, .replacement = header }) catch return null;
        var line_at: u32 = body_start;
        var lines = std.mem.splitScalar(u8, body, '\n');
        while (lines.next()) |line_text| {
            if (std.mem.trim(u8, line_text, " \t").len != 0) {
                if (!std.mem.startsWith(u8, line_text, indent)) return null;
                for (path_reads) |read_span| if (read_span.start == line_at) return null;
                edits.append(self.arena, .{ .span = .{ .start = line_at, .end = line_at }, .replacement = "  " }) catch return null;
            }
            line_at += @as(u32, @intCast(line_text.len)) + 1;
        }
        for (path_reads) |read_span| {
            edits.append(self.arena, .{ .span = read_span, .replacement = binder }) catch return null;
        }
        const closer = std.fmt.allocPrint(self.arena, "\n{s}}}", .{indent}) catch return null;
        edits.append(self.arena, .{ .span = .{ .start = end, .end = end }, .replacement = closer }) catch return null;
        std.mem.sort(TextEdit, edits.items, {}, struct {
            fn less(_: void, a: TextEdit, b: TextEdit) bool {
                return a.span.start > b.span.start;
            }
        }.less);
        var replacement_bytes: std.ArrayList(u8) = .empty;
        replacement_bytes.appendSlice(self.arena, text[open.start..last_end]) catch return null;
        for (edits.items) |edit| {
            replacement_bytes.replaceRange(self.arena, edit.span.start - open.start, edit.span.end - edit.span.start, edit.replacement) catch return null;
        }
        return .{ .span = .{ .start = open.start, .end = last_end }, .replacement = replacement_bytes.items };
    }

    const TextPatternRefs = std.AutoHashMapUnmanaged(Span, zxsh.check.Ref);

    fn textPatternRefs(self: *Findings, value: anytype, refs: *TextPatternRefs) error{OutOfMemory}!void {
        const T = @TypeOf(value);
        if (T == *ast.Expr or T == *const ast.Expr) {
            if (value.kind == .name) {
                if (value.id < self.analysis.facts.refs.len) try refs.put(self.arena, value.span, self.analysis.facts.refs[value.id]);
                return;
            }
        }
        if (T == *ast.Stmt or T == *const ast.Stmt) {
            if (value.kind == .func) return;
        }
        switch (@typeInfo(T)) {
            .pointer => |pointer| switch (pointer.size) {
                .one => try self.textPatternRefs(value.*, refs),
                .slice => if (pointer.child != u8) for (value) |child| try self.textPatternRefs(child, refs),
                else => {},
            },
            .optional => if (value) |child| try self.textPatternRefs(child, refs),
            .@"struct" => |structure| inline for (structure.field_names) |field| try self.textPatternRefs(@field(value, field), refs),
            .@"union" => |info| if (info.tag_type != null) switch (value) {
                inline else => |child| try self.textPatternRefs(child, refs),
            },
            else => {},
        }
    }

    fn textPatternTokens(self: *Findings, span: Span) error{OutOfMemory}![]const lexer.Token {
        var scan = lexer.Lexer.init(self.source.text, span.start, span.end);
        var tokens: std.ArrayList(lexer.Token) = .empty;
        while (true) {
            const token = scan.next();
            if (token.tag == .eof) return tokens.toOwnedSlice(self.arena);
            try tokens.append(self.arena, token);
        }
    }

    fn textPatternLiteral(self: *Findings, token: lexer.Token) ?[]const u8 {
        if (token.tag != .string) return null;
        const text = self.source.slice(token.span);
        if (text.len < 3 or text[0] != '"' or text[text.len - 1] != '"' or std.mem.findScalar(u8, text, '\\') != null) return null;
        const inner = text[1 .. text.len - 1];
        return if (std.mem.findAny(u8, inner, "\"{}") == null) inner else null;
    }

    fn textPatternPosition(self: *Findings, token: lexer.Token) ?usize {
        if (token.tag != .int) return null;
        const text = self.source.slice(token.span);
        for (text) |byte| if (!std.ascii.isDigit(byte)) return null;
        return std.fmt.parseInt(usize, text, 10) catch null;
    }

    fn textPatternSplit(self: *Findings, stmts: []const *ast.Stmt, index: usize) !void {
        const stmt = stmts[index];
        if (stmt.kind != .let) return;
        const binding = stmt.kind.let;
        const name = binding.name orelse return;
        const ref = self.analysis.facts.bindings.get(stmt) orelse return;
        const value = unparenLocal(binding.value);
        if (value.kind != .method) return;
        const method = value.kind.method;
        if (!std.mem.eql(u8, method.name, "split") or method.args.len != 1 or method.named.len != 0) return;
        if (self.analysis.facts.types[unparenLocal(method.receiver).id] != .str) return;
        const tokens = try self.textPatternTokens(method.args[0].span);
        if (tokens.len != 1) return;
        const separator = self.textPatternLiteral(tokens[0]) orelse return;
        var positions: std.AutoHashMapUnmanaged(usize, void) = .empty;
        var largest: usize = 0;
        for (stmts[index + 1 ..]) |later| {
            var refs: TextPatternRefs = .empty;
            try self.textPatternRefs(later, &refs);
            const words = try self.textPatternTokens(later.span);
            if (words.len < 4) continue;
            for (0..words.len - 3) |at| {
                const window = words[at..][0..4];
                if (window[0].tag != .ident or window[1].tag != .lbracket or window[3].tag != .rbracket or !std.mem.eql(u8, self.source.slice(window[0].span), name)) continue;
                if (!std.meta.eql(ref, refs.get(window[0].span) orelse continue)) continue;
                const position = self.textPatternPosition(window[2]) orelse continue;
                try positions.put(self.arena, position, {});
                largest = @max(largest, position);
            }
        }
        if (positions.count() < 2) return;
        const pieces = std.math.add(usize, largest, 1) catch return;
        // Keep diagnostic generation bounded, not an allocation proportional
        // to an arbitrary integer token in user source.
        if (pieces > 4096) return;
        var suggestion: std.ArrayList(u8) = .empty;
        for (0..pieces) |piece| {
            if (piece != 0) try suggestion.appendSlice(self.arena, separator);
            try suggestion.appendSlice(self.arena, &.{ '{', 'a' + @as(u8, @intCast(piece % 26)), '}' });
        }
        try self.diagnostics.append(self.arena, .{
            .severity = .note,
            .code = "lint.prefer-text-pattern",
            .message = "pieces of a split are read by position; a text pattern names them",
            .label = try std.fmt.allocPrint(self.arena, "`{s}[N]` is read below; consider `if let f\"{s}\" = ...`", .{ name, suggestion.items }),
            .span = stmt.span,
            .note = "the pattern must match the whole text, and its last hole takes the rest, including any further separator",
            .primary_marker = '-',
        });
    }

    fn textPatternPrefix(self: *Findings, stmt: *const ast.Stmt) !void {
        var refs: TextPatternRefs = .empty;
        try self.textPatternRefs(stmt, &refs);
        const words = try self.textPatternTokens(stmt.span);
        if (words.len < 6) return;
        var depth: usize = 0;
        for (0..words.len - 5) |at| {
            const window = words[at..][0..6];
            if (window[0].tag == .lbrace) depth += 1;
            if (window[0].tag == .rbrace) depth -|= 1;
            if (depth != 0 or window[0].tag != .ident or window[1].tag != .dot or window[2].tag != .ident or window[3].tag != .lparen or window[5].tag != .rparen) continue;
            if (!std.mem.eql(u8, self.source.slice(window[2].span), "starts_with") or (at != 0 and words[at - 1].tag == .dot)) continue;
            const prefix = self.textPatternLiteral(window[4]) orelse continue;
            const subject = self.source.slice(window[0].span);
            const ref = refs.get(window[0].span) orelse continue;
            const rest = words[at + 6 ..];
            if (rest.len < 5) continue;
            const sliced = for (0..rest.len - 4) |offset| {
                const later = rest[offset..][0..5];
                if (later[0].tag != .ident or later[1].tag != .dot or later[2].tag != .ident or later[3].tag != .lparen) continue;
                if (!std.mem.eql(u8, self.source.slice(later[0].span), subject) or !std.mem.eql(u8, self.source.slice(later[2].span), "byte_slice")) continue;
                if ((self.textPatternPosition(later[4]) orelse continue) != prefix.len) continue;
                if (std.meta.eql(ref, refs.get(later[0].span) orelse continue)) break true;
            } else false;
            if (!sliced) continue;
            try self.diagnostics.append(self.arena, .{
                .severity = .note,
                .code = "lint.prefer-text-pattern",
                .message = "a prefix test and a slice at its length say one thing twice; a text pattern says it once",
                .label = try std.fmt.allocPrint(self.arena, "`{s}.byte_slice({d}, ...)` follows; consider `if let f\"{s}{{rest}}\" = {s}`", .{ subject, prefix.len, prefix, subject }),
                .span = window[0].span.join(window[5].span),
                .primary_marker = '-',
            });
        }
    }

    fn textPattern(self: *Findings, block: ast.Block) !void {
        if (self.check_failed) return;
        for (block.stmts, 0..) |stmt, index| {
            try self.textPatternSplit(block.stmts, index);
            try self.textPatternPrefix(stmt);
        }
    }

    fn envIdent(name: []const u8) bool {
        if (name.len == 0) return false;
        const first = name[0];
        if (!((first >= 'a' and first <= 'z') or (first >= 'A' and first <= 'Z') or first == '_')) return false;
        for (name[1..]) |c| {
            if (!((c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_')) return false;
        }
        return true;
    }

    fn envString(self: *Findings, value: *const ast.Expr, literal: []const u8) !void {
        // Rust has no type here for what an f-string of a command holds.
        if (self.suppress_expression_rules or self.printed_text == .text) return;
        const replacement = try std.fmt.allocPrint(self.arena, "e\"{s}\"", .{literal});
        const edit: ?Edit = if (fmt.containsComment(self.source.slice(value.span)) or self.bare_word == value or (self.bare_word != null and self.bare_word.?.kind == .@"try" and self.bare_word.?.kind.@"try" == value)) null else .{ .span = value.span, .replacement = replacement };
        try self.add("lint.prefer-env-string", "read an environment variable with a literal name as an e-string", "this reads one named variable", value.span, edit);
        if (edit != null) self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "write `e\"{s}\"` -> e\"{s}\"", .{ literal, literal });
    }

    fn envGetString(self: *Findings, value: *const ast.Expr) !void {
        if (value.kind != .method) return;
        const method = value.kind.method;
        if (!std.mem.eql(u8, method.name, "get")) return;
        const receiver = unparenLocal(method.receiver);
        if (receiver.kind != .name or !std.mem.eql(u8, receiver.kind.name, "env")) return;
        var arg_expr: ?*const ast.Expr = null;
        if (method.args.len == 1 and method.named.len == 0) arg_expr = method.args[0] else if (method.args.len == 0 and method.named.len == 1 and std.mem.eql(u8, method.named[0].name, "name")) arg_expr = method.named[0].value;
        const arg = unparenLocal(arg_expr orelse return);
        if (arg.kind != .string or !envIdent(arg.kind.string)) return;
        if (std.mem.indexOfScalar(u8, self.source.slice(arg.span), '\\') != null) return;
        try self.envString(value, arg.kind.string);
    }

    fn scanUses(self: *Findings, value: anytype, name: []const u8, uses: *std.ArrayList(*const ast.Expr), receivers: *std.ArrayList(*const ast.Expr), nested: *std.ArrayList(Span), commands: *std.ArrayList(u32)) error{OutOfMemory}!void {
        const T = @TypeOf(value);
        // A command and a statement with a block end where their line does.
        if (T == *ast.Stmt or T == *const ast.Stmt) switch (value.kind) {
            .command, .@"if", .if_let, .@"while", .@"for", .guard, .deferred, .@"with", .env_scope => {
                const text = std.mem.trimEnd(u8, self.source.slice(value.span), " \t\r\n;");
                try commands.append(self.arena, value.span.start + @as(u32, @intCast(text.len)));
            },
            else => {},
        };
        // Rust reads a block's bare last name as a command word, not a use.
        if ((T == *ast.Stmt or T == *const ast.Stmt) and value.kind == .expr and value.kind.expr.kind == .name) return;
        if (T == *ast.Expr or T == *const ast.Expr) {
            switch (value.kind) {
                .name => |n| if (std.mem.eql(u8, n, name)) try uses.append(self.arena, value),
                .field => |field| try receivers.append(self.arena, field.target),
                .method => |method| if (!method.conversion and !(ast.SchemaPolicy.fromMethod(method.name) != null and method.args.len == 1)) try receivers.append(self.arena, method.receiver),
                .pipeline => |p| try nested.append(self.arena, p.body.span),
                .count_pipeline => |p| try nested.append(self.arena, p.key.body.span),
                .sort_pipeline => |p| if (p.key) |key| try nested.append(self.arena, key.body.span),
                .key_pipeline => |p| try nested.append(self.arena, p.key.body.span),
                .parallel_pipeline => |p| try nested.append(self.arena, p.callback.body.span),
                .binary => |binary| if (binary.op == .fallback) {
                    const rhs = unparenLocal(binary.rhs);
                    if (rhs.kind == .block) try nested.append(self.arena, rhs.kind.block.span);
                },
                else => {},
            }
        }
        switch (@typeInfo(T)) {
            .pointer => |pointer| switch (pointer.size) {
                .one => try self.scanUses(value.*, name, uses, receivers, nested, commands),
                .slice => if (pointer.child != u8) {
                    for (value) |child| try self.scanUses(child, name, uses, receivers, nested, commands);
                },
                else => {},
            },
            .optional => if (value) |child| try self.scanUses(child, name, uses, receivers, nested, commands),
            .@"struct" => |structure| inline for (structure.field_names) |field| {
                try self.scanUses(@field(value, field), name, uses, receivers, nested, commands);
            },
            .@"union" => |info| if (info.tag_type != null) {
                switch (value) {
                    inline else => |child| try self.scanUses(child, name, uses, receivers, nested, commands),
                }
            },
            else => {},
        }
    }

    fn wordCount(text: []const u8, word: []const u8) usize {
        const isWord = struct {
            fn f(c: u8) bool {
                return std.ascii.isAlphanumeric(c) or c == '_';
            }
        }.f;
        var count: usize = 0;
        var at: usize = 0;
        while (std.mem.indexOf(u8, text[at..], word)) |rel| {
            const start = at + rel;
            const before_ok = start == 0 or !isWord(text[start - 1]);
            const after_ok = start + word.len >= text.len or !isWord(text[start + word.len]);
            if (before_ok and after_ok) count += 1;
            at = start + 1;
        }
        return count;
    }

    fn parameterHeaderSpan(self: *Findings, block: Span, param: Span) ?Span {
        const before = self.source.text[block.start..param.start];
        const open_rel = std.mem.lastIndexOfScalar(u8, before, '|') orelse return null;
        const open = block.start + @as(u32, @intCast(open_rel));
        const after = self.source.text[param.end..block.end];
        const close_rel = std.mem.indexOfScalar(u8, after, '|') orelse return null;
        const close = param.end + @as(u32, @intCast(close_rel)) + 1;
        if (close < self.source.text.len and self.source.text[close] == ' ') {
            return .{ .start = open, .end = close + 1 };
        }
        var start = open;
        while (start > block.start and (self.source.text[start - 1] == ' ' or self.source.text[start - 1] == '\t')) start -= 1;
        return .{ .start = start, .end = close };
    }

    /// An expression of one line as `xsht fmt` writes it.
    fn printedExpression(self: *Findings, text: []const u8) []const u8 {
        const prefix = "let value = ";
        if (std.mem.indexOfScalar(u8, text, '\n') != null) return text;
        const whole = std.fmt.allocPrint(self.arena, prefix ++ "{s}\n", .{text}) catch return text;
        const synthetic = zxsh.Source.init(self.arena, "expression.xsh", whole) catch return text;
        const formatted = (fmt.format(self.arena, synthetic, std.math.maxInt(u16)) catch return text) orelse return text;
        if (!std.mem.startsWith(u8, formatted, prefix)) return text;
        return std.mem.trimEnd(u8, formatted[prefix.len..], "\n");
    }

    fn printedStageCallback(self: *Findings, stage_start: u32, block: Span, block_text: []const u8) ?[]const u8 {
        const head = self.source.text[stage_start..block.start];
        if (block_text.len == 0 or std.mem.indexOfScalar(u8, block_text, '\n') != null or
            std.mem.indexOfAny(u8, head, "\n#") != null) return null;
        const synthetic_text = std.fmt.allocPrint(self.arena, "[] |> {s}{s}\n", .{ head, block_text }) catch return null;
        const synthetic = zxsh.Source.init(self.arena, "item-shorthand.xsh", synthetic_text) catch return null;
        const formatted = (fmt.format(self.arena, synthetic, self.line_width) catch return null) orelse return null;
        const prefix = std.fmt.allocPrint(self.arena, "[] |> {s}", .{head}) catch return null;
        if (!std.mem.startsWith(u8, formatted, prefix)) return null;
        var printed = formatted[prefix.len..];
        if (printed.len == 0) return null;
        if (printed[printed.len - 1] == '\n') printed = printed[0 .. printed.len - 1];
        return printed;
    }

    /// Whether a line of `block` that begins at `start` with a `.` would
    /// continue the expression before it.
    fn continuesLine(self: *const Findings, block: *const ast.Block, start: u32, commands: []const u32) bool {
        const text = self.source.text;
        var before = std.mem.trimEnd(u8, text[block.span.start..start], " \t");
        if (!std.mem.endsWith(u8, before, "\n")) return false;
        while (true) {
            before = std.mem.trimEnd(u8, before, " \t\r\n");
            const line = if (std.mem.lastIndexOfScalar(u8, before, '\n')) |newline| newline + 1 else 0;
            const comment = if (std.mem.startsWith(u8, std.mem.trimStart(u8, before[line..], " \t"), "#")) line else if (std.mem.lastIndexOf(u8, before[line..], " # ")) |at| line + at else break;
            before = before[0..comment];
        }
        if (before.len == 0) return false;
        const end: u32 = @intCast(block.span.start + before.len);
        if (std.mem.indexOfScalar(u32, commands, end) != null) return false;
        const last = before[before.len - 1];
        return std.ascii.isAlphanumeric(last) or std.mem.indexOfScalar(u8, "_)]}\"?.", last) != null;
    }

    /// `items |> each { |item| ... }` as a statement is a loop.
    fn eachShorthand(self: *Findings, loop: ast.ForLoop) !void {
        if (!loop.pipeline or loop.indexed or loop.binding != .name or loop.comprehension != null) return;
        const name = loop.binding.name;
        const text = self.source.text;
        const head = std.mem.trimEnd(u8, text[0..loop.body.span.start], " \t");
        if (name.len == 0 or !std.mem.endsWith(u8, head, "each")) return;
        const bar = std.mem.indexOfNonePos(u8, text, loop.body.span.start + 1, " \t\r\n") orelse return;
        if (text[bar] != '|') return;
        const start = std.mem.indexOfNonePos(u8, text, bar + 1, " \t") orelse return;
        if (!std.mem.startsWith(u8, text[start..], name)) return;
        try self.itemShorthand(loop.body, name, .{ .start = @intCast(start), .end = @intCast(start + name.len) }, @intCast(head.len - "each".len));
    }

    fn itemShorthand(self: *Findings, block: *const ast.Block, name: []const u8, param_span: Span, stage_start: ?u32) !void {
        if (name.len == 0 or std.mem.eql(u8, name, "_")) return;
        if (stage_start == null and astHasVariant(block)) return;
        const text = self.source.slice(block.span);
        if (wordCount(text, name) < 2) return;
        var uses: std.ArrayList(*const ast.Expr) = .empty;
        var receiver_ptrs: std.ArrayList(*const ast.Expr) = .empty;
        var nested: std.ArrayList(Span) = .empty;
        var commands: std.ArrayList(u32) = .empty;
        try self.scanUses(block.stmts, name, &uses, &receiver_ptrs, &nested, &commands);
        if (uses.items.len + 1 != wordCount(text, name)) return;
        for (uses.items) |used| {
            for (nested.items) |outer| {
                if (used.span.start >= outer.start and used.span.end <= outer.end) return;
            }
        }
        var receivers: std.AutoHashMapUnmanaged(*const ast.Expr, void) = .empty;
        for (receiver_ptrs.items) |ptr| try receivers.put(self.arena, ptr, {});
        var any_receiver = false;
        for (uses.items, 0..) |used, i| {
            // `$item.name` in a command has no spelling without the name.
            if (self.source.text[used.span.start] == '$' or self.source.text[used.span.start - 1] == '$') return;
            if (receivers.contains(used)) {
                any_receiver = true;
                if (self.continuesLine(block, used.span.start, commands.items)) return;
                continue;
            }
            // `. and`, `. is` and a field on the next line would read a field
            // of the item.
            const after = std.mem.trimStart(u8, self.source.text[used.span.end..], " \t");
            if (after.len != 0 and (std.ascii.isAlphabetic(after[0]) or after[0] == '_')) return;
            if (i + 1 < uses.items.len and receivers.contains(uses.items[i + 1]) and
                std.mem.trim(u8, self.source.text[used.span.end..uses.items[i + 1].span.start], " \t\r\n").len == 0) return;
        }
        if (!any_receiver) return;
        const header = self.parameterHeaderSpan(block.span, param_span) orelse return;
        const TextEdit = struct { span: Span, replacement: []const u8 };
        var edits: std.ArrayList(TextEdit) = .empty;
        try edits.append(self.arena, .{ .span = header, .replacement = "" });
        for (uses.items) |used| {
            try edits.append(self.arena, .{ .span = used.span, .replacement = if (receivers.contains(used)) "" else "." });
        }
        std.mem.sort(TextEdit, edits.items, {}, struct {
            fn less(_: void, a: TextEdit, b: TextEdit) bool {
                return a.span.start > b.span.start;
            }
        }.less);
        var replacement_bytes: std.ArrayList(u8) = .empty;
        try replacement_bytes.appendSlice(self.arena, text);
        for (edits.items) |edit| {
            const start = edit.span.start - block.span.start;
            const end = edit.span.end - block.span.start;
            try replacement_bytes.replaceRange(self.arena, start, end - start, edit.replacement);
        }
        var replacement: []const u8 = replacement_bytes.items;
        if (stage_start) |stage_at| {
            if (self.printedStageCallback(stage_at, block.span, replacement)) |printed| {
                if (!std.mem.eql(u8, printed, replacement)) replacement = printed;
            }
        }
        try self.diagnostics.append(self.arena, .{
            .severity = .warn,
            .code = "lint.prefer-item-shorthand",
            .message = try std.fmt.allocPrint(self.arena, "`{s}` is only read through its fields; leave the parameter implicit and write `.`", .{name}),
            .label = "this parameter can be the item `.`",
            .span = param_span,
            .fix_edit = .{ .span = block.span, .replacement = replacement },
            .primary_marker = '^',
        });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "rewrite this callback with an implicit item -> {s}", .{replacement});
    }

    /// Whether the file uses no module of its own, so that Rust can check a
    /// changed text of it alone.
    fn checksAlone(self: *Findings) bool {
        const loaded = self.analysis.loaded orelse return true;
        for (loaded.files[self.file_index].imports) |target| if (target == .module) return false;
        return true;
    }

    fn identicalArms(self: *Findings) !void {
        if (!self.checksAlone()) return;
        const file = self.source.files[self.file_index];
        for (try arms.mergeable(self.arena, self.source.text[file.start..file.end])) |merge| {
            const span: Span = .{ .start = @intCast(file.start + merge.span.start), .end = @intCast(file.start + merge.span.end) };
            const edit: Edit = .{ .span = span, .replacement = merge.replacement };
            if (!try self.probeEditClean(edit)) continue;
            try self.add("lint.identical-match-arms", "adjacent match arms can share an alternative pattern", "unguarded arms share a checked body and capture contract", span, edit);
            self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "combine the compatible alternatives -> {s}", .{merge.replacement});
        }
    }

    const FailFamily = struct { name: []const u8, variant: []const u8, declaration: Span, exported: bool };
    const FailConstructor = struct { family: usize, call: Span };

    fn preferFailReturn(self: *Findings, stmt: *const ast.Stmt, expr: *const ast.Expr) !void {
        if (expr.kind != .call) return;
        const call = expr.kind.call;
        if (!std.mem.eql(u8, call.callee, "Err") or call.args.len != 1 or call.named.len != 0) return;
        const failure = call.args[0];
        if (failure.kind != .variant and failure.kind != .variant_payload) return;
        const span: Span = .{ .start = stmt.span.start, .end = expr.span.end };
        const edit: ?Edit = if (fmt.containsComment(self.source.slice(span))) null else .{
            .span = span,
            .replacement = try std.fmt.allocPrint(self.arena, "fail {s}", .{self.source.slice(failure.span)}),
        };
        try self.add("lint.prefer-fail", "return an error written `.Variant(...)` with `fail`", "`fail .Variant(...)` means this `return Err(...)`", span, edit);
    }

    fn preferFail(self: *Findings) !void {
        const file_text = self.source.slice(.{ .start = self.source.files[self.file_index].start, .end = self.source.files[self.file_index].end });
        if (std.mem.indexOf(u8, file_text, "error ") == null) return;
        var families: std.ArrayList(FailFamily) = .empty;
        for (self.analysis.entry.stmts) |stmt| {
            if (stmt.kind != .type_decl) continue;
            const decl = stmt.kind.type_decl;
            if (decl.value.error_variants.len != 1) continue;
            const variant = decl.value.error_variants[0];
            if (variant.facets.len != 0) continue;
            const message_only = switch (variant.fields.len) {
                0 => true,
                1 => std.mem.eql(u8, variant.fields[0].name, "message") and
                    std.mem.eql(u8, self.source.slice(variant.fields[0].ty.span), "Str"),
                else => false,
            };
            if (!message_only) continue;
            try families.append(self.arena, .{ .name = decl.name, .variant = variant.name, .declaration = stmt.span, .exported = decl.exported });
        }
        if (families.items.len == 0) return;
        var constructors: std.ArrayList(FailConstructor) = .empty;
        for (self.analysis.entry.stmts) |stmt| try self.collectFailConstructors(stmt, families.items, &constructors);
        for (families.items, 0..) |family, family_index| {
            if (family.exported) continue;
            var family_constructors: std.ArrayList(Span) = .empty;
            for (constructors.items) |constructor| if (constructor.family == family_index) try family_constructors.append(self.arena, constructor.call);
            const qualified = try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ family.name, family.variant });
            if (countFailWords(file_text, family.name) != family_constructors.items.len + 1 or
                countFailWords(file_text, qualified) != family_constructors.items.len or
                countDottedFailWords(file_text, family.variant) != family_constructors.items.len) continue;
            if (family_constructors.items.len == 0) {
                const declaration = preferFailDeclarationLines(file_text, family.declaration) catch |kept| {
                    try self.diagnostics.append(self.arena, .{
                        .severity = .warn,
                        .code = "lint.prefer-fail",
                        .message = try std.fmt.allocPrint(self.arena, "error family `{s}` is never constructed", .{family.name}),
                        .label = "nothing in this file names it; delete the declaration",
                        .span = family.declaration,
                        .note = switch (kept) {
                            error.CommentInside => "`--fix` leaves this declaration: it has a comment inside it, and a fix never removes a comment. Delete the declaration by hand, with the comment if it describes the family",
                            error.CommentBeside => "`--fix` leaves this declaration: it has a comment beside it, and a fix never removes a comment. Delete the declaration by hand, with the comment if it describes the family",
                            error.SharedLine => "`--fix` leaves this declaration: it shares its line with other code. Delete the declaration by hand",
                        },
                        .primary_marker = '-',
                    });
                    continue;
                };
                try self.add("lint.prefer-fail", try std.fmt.allocPrint(self.arena, "error family `{s}` is never constructed", .{family.name}), "nothing in this file names it; delete the declaration", family.declaration, .{ .span = declaration, .replacement = "" });
                self.diagnostics.items[self.diagnostics.items.len - 1].help = "delete the unused error family";
                continue;
            }
            for (family_constructors.items) |call| {
                try self.diagnostics.append(self.arena, .{
                    .severity = .note,
                    .code = "lint.prefer-fail",
                    .message = try std.fmt.allocPrint(self.arena, "`{s}` only carries a message; report it with `fail`", .{qualified}),
                    .label = try std.fmt.allocPrint(self.arena, "nothing in this file matches on `{s}`", .{family.name}),
                    .span = call,
                    .note = try std.fmt.allocPrint(self.arena, "rewrite this failure by hand only if changing its nominal error family is intended; `fail MESSAGE` reports `validation` instead of `{s}`", .{qualified}),
                    .primary_marker = '-',
                });
            }
        }
    }

    fn collectFailConstructors(self: *Findings, value: anytype, families: []const FailFamily, out: *std.ArrayList(FailConstructor)) error{OutOfMemory}!void {
        const T = @TypeOf(value);
        if (T == *ast.Expr or T == *const ast.Expr) {
            if (value.kind == .method) {
                const method = value.kind.method;
                if (method.receiver.kind == .name) {
                    for (families, 0..) |family, index| {
                        if (!std.mem.eql(u8, method.receiver.kind.name, family.name) or !std.mem.eql(u8, method.name, family.variant)) continue;
                        const valid = (method.args.len == 1 and method.named.len == 0) or
                            (method.args.len == 0 and method.named.len == 1 and std.mem.eql(u8, method.named[0].name, "message"));
                        // A `match` statement holds its arms as values too.
                        const known = for (out.items) |constructor| {
                            if (constructor.call.start == value.span.start) break true;
                        } else false;
                        if (valid and !known) try out.append(self.arena, .{ .family = index, .call = value.span });
                    }
                }
            }
        }
        switch (@typeInfo(T)) {
            .pointer => |pointer| switch (pointer.size) {
                .one => try self.collectFailConstructors(value.*, families, out),
                .slice => if (pointer.child != u8) {
                    for (value) |child| try self.collectFailConstructors(child, families, out);
                },
                else => {},
            },
            .optional => if (value) |child| try self.collectFailConstructors(child, families, out),
            .@"struct" => |structure| inline for (structure.field_names) |field| {
                try self.collectFailConstructors(@field(value, field), families, out);
            },
            .@"union" => |info| if (info.tag_type != null) {
                switch (value) {
                    inline else => |child| try self.collectFailConstructors(child, families, out),
                }
            },
            else => {},
        }
    }

    fn implicitMessageCall(self: *Findings, value: *const ast.Expr, named: []const ast.NamedArg) !void {
        if (named.len != 1 or self.keyed.check_failures != 0) return;
        const desc = self.analysis.facts.table.desc(self.analysis.facts.types[value.id]);
        if (desc != .error_family) return;
        const family = desc.error_family;
        const index = self.analysis.facts.error_variants[value.id];
        if (index >= family.variants.len) return;
        const variant = family.variants[index];
        if (variant.implicit_message or variant.fields.len != 1 or variant.fields[0].ty != .str or
            !std.mem.eql(u8, variant.fields[0].name, "message")) return;
        if (family.module == self.file_index) try self.named_messages.append(self.arena, .{ .family = family.name, .variant = variant.name });
        const arg = named[0];
        const span = arg.value.shorthand_span orelse arg.span;
        const lead = self.source.slice(.{ .start = arg.span.start, .end = arg.value.span.start });
        const tail = self.source.slice(.{ .start = arg.value.span.end, .end = span.end });
        const rest = std.mem.trim(u8, tail, " \t\r\n");
        const replacement = self.source.slice(arg.value.span);
        const edit: ?Edit = if (std.mem.indexOfScalar(u8, lead, '#') == null and
            (rest.len == 0 or std.mem.eql(u8, rest, ":"))) .{ .span = span, .replacement = replacement } else null;
        const message = try std.fmt.allocPrint(self.arena, "`{s}` takes its message positionally", .{variant.name});
        try self.add("lint.prefer-implicit-message", message, "`message` is this variant's only field", arg.span, edit);
        if (edit != null) self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "pass the message positionally -> {s}", .{replacement});
    }

    fn implicitMessageDeclaration(self: *Findings, stmt: *const ast.Stmt) !void {
        if (stmt.kind != .type_decl) return;
        const decl = stmt.kind.type_decl;
        if (decl.exported) return;
        for (decl.value.error_variants) |variant| {
            if (variant.fields.len != 1) continue;
            const field = variant.fields[0];
            if (!std.mem.eql(u8, field.name, "message") or !std.mem.eql(u8, self.source.slice(field.ty.span), "Str")) continue;
            const tail = self.source.slice(.{ .start = field.ty.span.end, .end = variant.span.end });
            const close = std.mem.indexOfScalar(u8, tail, ')') orelse continue;
            const span: Span = .{ .start = variant.span.start + @as(u32, @intCast(variant.name.len)), .end = field.ty.span.end + @as(u32, @intCast(close + 1)) };
            const named_calls = for (self.named_messages.items) |call| {
                if (std.mem.eql(u8, decl.name, call.family) and std.mem.eql(u8, variant.name, call.variant)) break true;
            } else false;
            const edit: ?Edit = if (named_calls or std.mem.indexOfScalar(u8, self.source.slice(span), '#') != null)
                null
            else
                .{ .span = span, .replacement = "" };
            const message = try std.fmt.allocPrint(self.arena, "variant `{s}` restates the message every error carries", .{variant.name});
            const label = try std.fmt.allocPrint(self.arena, "declare `{s}` without a payload; its constructor takes the message positionally", .{variant.name});
            try self.add("lint.prefer-implicit-message", message, label, span, edit);
            const finding = &self.diagnostics.items[self.diagnostics.items.len - 1];
            if (named_calls) finding.note = try std.fmt.allocPrint(self.arena, "first pass the message positionally at each `{s}(message: ...)` call in this file", .{variant.name});
            if (edit != null) finding.help = "declare the variant without a payload";
        }
    }

    fn commandValue(self: *Findings, word: ast.Word) !void {
        const raw = self.source.slice(word.span);
        if (raw.len == 0 or raw[0] != '(' or word.parts.len != 1 or word.parts[0] != .value) return;
        const value = word.parts[0].value;
        if (!isCommandValue(value)) return;
        var output: std.Io.Writer.Allocating = .init(self.arena);
        try writeCommandValue(&output.writer, value);
        const replacement = output.written();
        const edit: ?Edit = if (fmt.containsComment(raw)) null else .{ .span = word.span, .replacement = replacement };
        try self.add("lint.command-value", "redundant parentheses around a command value", "a name or field path takes `$`", word.span, edit);
        if (edit != null) self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "write it with `$` -> {s}", .{replacement});
    }

    fn pathDisplayBase(self: *Findings, expr: *const ast.Expr) ?*const ast.Expr {
        if (expr.kind != .method) return null;
        const method = expr.kind.method;
        if (!std.mem.eql(u8, method.name, "display") or method.args.len != 0 or method.named.len != 0) return null;
        if (self.analysis.facts.types[method.receiver.id] != .path or method.receiver.guarded_method_span != null) return null;
        return method.receiver;
    }

    fn displayConversion(self: *Findings, display: *const ast.Expr, path: *const ast.Expr) ?Edit {
        const suffix: Span = .{ .start = unparenLocal(path).span.end, .end = display.span.end };
        if (!std.mem.eql(u8, self.source.slice(suffix), ".display()")) return null;
        return .{ .span = suffix, .replacement = "" };
    }

    fn pathComparison(self: *Findings, expr: *const ast.Expr, binary: @FieldType(ast.Expr.Kind, "binary")) !void {
        const lhs = unparenLocal(binary.lhs);
        const rhs = unparenLocal(binary.rhs);
        const subject = if (rhs.kind == .string) lhs else rhs;
        const literal = if (rhs.kind == .string) rhs else lhs;
        if (literal.kind != .string) return;
        const text = literal.kind.string;
        if (self.pathDisplayBase(subject)) |path| {
            // Display replaces invalid bytes with U+FFFD. A literal containing it can match different path bytes.
            if (std.mem.indexOfScalar(u8, text, 0) != null or std.mem.indexOf(u8, text, "\u{fffd}") != null) return;
            const edit = self.displayConversion(subject, path);
            try self.add("lint.path-display-equality", "a Path is converted to text to compare it with a string literal", "beside a Path the literal is a Path, so the comparison needs no conversion", expr.span, edit);
            if (edit != null) self.diagnostics.items[self.diagnostics.items.len - 1].help = "compare the Path itself";
            return;
        }
        if (subject.kind != .field or !std.mem.eql(u8, subject.kind.field.name, "kind")) return;
        if (!std.mem.eql(u8, text, "dir") and !std.mem.eql(u8, text, "file") and !std.mem.eql(u8, text, "symlink")) return;
        const field = subject.kind.field;
        const target = unparenLocal(field.target);
        const lookup = if (target.kind == .@"try") target.kind.@"try" else if (field.access == .guarded) target else return;
        if (lookup.kind != .method) return;
        const method = lookup.kind.method;
        if (!std.mem.eql(u8, method.name, "metadata") or method.args.len != 0 or method.named.len != 0 or self.analysis.facts.types[method.receiver.id] != .path) return;
        const label = try std.fmt.allocPrint(self.arena, "`is_{s}()` asks the same question with the same lookup", .{text});
        try self.add("lint.prefer-path-kind", "a path's kind is read from its metadata to test it", label, expr.span, null);
        if (std.mem.indexOfScalar(u8, self.source.slice(expr.span), '#') != null) return;
        const prefix = self.source.text[lookup.span.start..method.name_span.start];
        const replacement = try std.fmt.allocPrint(self.arena, "{s}{s}is_{s}()?", .{ if (binary.op == .ne) "! " else "", prefix, text });
        const diagnostic = &self.diagnostics.items[self.diagnostics.items.len - 1];
        diagnostic.fix_edit = .{ .span = expr.span, .replacement = replacement };
        diagnostic.help = try std.fmt.allocPrint(self.arena, "ask with `is_{s}()` -> {s}", .{ text, replacement });
    }

    fn pathTextQuery(self: *Findings, expr: *const ast.Expr, method: @FieldType(ast.Expr.Kind, "method")) !void {
        if (method.args.len != 1 or method.named.len != 0) return;
        const prefix = unparenLocal(method.args[0]);
        if (prefix.kind != .string or !std.mem.eql(u8, prefix.kind.string, "/")) return;
        const display = unparenLocal(method.receiver);
        const path = self.pathDisplayBase(display) orelse return;
        try self.add("lint.path-text-query", "absolute-path test goes through the Path's display text", "`starts_with` on the Path compares components and needs no text conversion", expr.span, null);
        if (expr.span.start != path.span.start or self.displayConversion(display, path) == null or
            std.mem.indexOfScalar(u8, self.source.text[display.span.end..expr.span.end], '#') != null) return;
        const diagnostic = &self.diagnostics.items[self.diagnostics.items.len - 1];
        diagnostic.fix_edit = .{ .span = .{ .start = path.span.end, .end = expr.span.end }, .replacement = ".starts_with(p\"/\")" };
        diagnostic.help = "ask the Path for its root component -> .starts_with(p\"/\")";
    }

    fn stablePathOperand(expr: *const ast.Expr) bool {
        switch (expr.kind) {
            .name, .string, .path => return true,
            .field => |field| return field.access == .direct and stablePathOperand(field.target),
            .fstring, .fpath => |parts| for (parts) |part| {
                switch (part) {
                    .text => {},
                    .expr => |value| if (!stablePathOperand(value)) return false,
                    else => return false,
                }
            } else return true,
            else => return false,
        }
    }

    fn preferWriteMode(self: *Findings, first: *const ast.Stmt, second: *const ast.Stmt) !void {
        if (first.spelling != .plain or second.spelling != .plain) return;
        const a = first.kind.expr;
        const b = second.kind.expr;
        if ((a.kind == .@"try") != (b.kind == .@"try")) return;
        const write = if (a.kind == .@"try") a.kind.@"try" else a;
        const chmod = if (b.kind == .@"try") b.kind.@"try" else b;
        if (write.kind != .method or chmod.kind != .method) return;
        const w = write.kind.method;
        const c = chmod.kind.method;
        if (!std.mem.eql(u8, w.name, "write") or !std.mem.eql(u8, c.name, "chmod")) return;
        if (w.args.len != 1 or c.args.len != 1 or w.named.len != 0 or c.named.len != 0 or w.args[0].kind == .spread) return;
        if (self.analysis.facts.types[w.receiver.id] != .path or self.analysis.facts.types[c.receiver.id] != .path or
            !stablePathOperand(w.receiver) or !std.mem.eql(u8, self.source.slice(w.receiver.span), self.source.slice(c.receiver.span))) return;
        const mode = c.args[0];
        switch (mode.kind) {
            .int => |bits| if (bits < 0 or bits > 0o7777) return,
            .name, .field => if (!stablePathOperand(mode)) return,
            else => return,
        }
        const span = first.span.join(second.span);
        try self.add("lint.prefer-write-mode", "a file is written and then given its mode", "`write(..., mode: M)` sets the mode before any data is in the file", span, null);
        const end = w.args[0].span.end;
        if (std.mem.indexOfScalar(u8, self.source.text[end..span.end], '#') != null) return;
        const replacement = try std.fmt.allocPrint(self.arena, "{s}, mode: {s}{s}", .{ self.source.text[span.start..end], self.source.slice(mode.span), self.source.text[end..first.span.end] });
        const diagnostic = &self.diagnostics.items[self.diagnostics.items.len - 1];
        diagnostic.fix_edit = .{ .span = span, .replacement = replacement };
        diagnostic.help = try std.fmt.allocPrint(self.arena, "write the file with its mode -> {s}", .{replacement});
    }

    fn pathSinkOperand(self: *Findings, operand: *const ast.Expr, bytes_call: ?Span) !void {
        const display = unparenLocal(operand);
        const path = self.pathDisplayBase(display) orelse return;
        const label = if (bytes_call != null) "`bytes()` gives the Path's native bytes without a text conversion" else "this sink takes the Path itself and passes its native bytes";
        try self.add("lint.path-display-sink", "a Path is converted to display text on its way to a byte sink", label, bytes_call orelse display.span, null);
        const diagnostic = &self.diagnostics.items[self.diagnostics.items.len - 1];
        diagnostic.note = "display text replaces bytes that are not UTF-8, which the sink would otherwise receive unchanged";
        if (bytes_call) |span| {
            if (display.span.start != path.span.start or std.mem.indexOfScalar(u8, self.source.slice(span), '#') != null) return;
            const replacement = try std.fmt.allocPrint(self.arena, "{s}.bytes()", .{self.source.slice(path.span)});
            diagnostic.fix_edit = .{ .span = span, .replacement = replacement };
            diagnostic.help = try std.fmt.allocPrint(self.arena, "take the Path's bytes -> {s}", .{replacement});
        } else {
            diagnostic.fix_edit = self.displayConversion(display, path) orelse return;
            diagnostic.help = "pass the Path itself";
        }
    }

    fn pathSinks(self: *Findings, expr: *const ast.Expr, method: @FieldType(ast.Expr.Kind, "method")) !void {
        if (method.receiver.kind != .name) return;
        const module = method.receiver.kind.name;
        if (std.mem.eql(u8, module, "bytes") and std.mem.eql(u8, method.name, "from_text")) {
            if (method.args.len == 1 and method.named.len == 0) try self.pathSinkOperand(method.args[0], expr.span);
            return;
        }
        const Sink = struct { module: []const u8, name: []const u8, target: bool = false, words: ?usize = null, env: ?usize = null };
        const sinks = [_]Sink{
            .{ .module = "process", .name = "command_argv", .target = true, .words = 1, .env = 3 },
            .{ .module = "process", .name = "which", .target = true },
            .{ .module = "test", .name = "run_script", .words = 2, .env = 3 },
            .{ .module = "test", .name = "expect", .words = 5, .env = 6 },
            .{ .module = "test", .name = "run_xsh", .env = 4 },
            .{ .module = "test", .name = "run_xsht_trace", .env = 4 },
        };
        const sink = for (sinks) |s| {
            if (std.mem.eql(u8, module, s.module) and std.mem.eql(u8, method.name, s.name)) break s;
        } else return;
        if (sink.target and method.args.len > 0) try self.pathSinkOperand(method.args[0], null);
        if (sink.words) |position| {
            const label = if (sink.target) "argv" else "args";
            if (sinkArgument(method, position, label)) |list| {
                if (list.kind == .list) for (list.kind.list) |item| try self.pathSinkOperand(item, null);
            }
        }
        if (sink.env) |position| {
            if (sinkArgument(method, position, "env")) |overlay| {
                if (overlay.kind == .record) for (overlay.kind.record) |field| try self.pathSinkOperand(field.value, null);
                if (overlay.kind == .record_spread) for (overlay.kind.record_spread) |entry| {
                    if (entry == .field) try self.pathSinkOperand(entry.field.value, null);
                };
            }
        }
    }

    fn sinkArgument(method: @FieldType(ast.Expr.Kind, "method"), position: usize, name: []const u8) ?*const ast.Expr {
        if (position < method.args.len) return unparenLocal(method.args[position]);
        for (method.named) |arg| if (std.mem.eql(u8, arg.name, name)) return unparenLocal(arg.value);
        return null;
    }

    fn envFallback(expr: *const ast.Expr, name: []const u8) bool {
        if (expr.kind != .binary or expr.kind.binary.op != .fallback) return false;
        const fallback = expr.kind.binary;
        if (fallback.rhs.kind != .string or fallback.rhs.kind.string.len != 0) return false;
        if (fallback.lhs.kind == .env_string) return std.mem.eql(u8, fallback.lhs.kind.env_string, name);
        if (fallback.lhs.kind != .method) return false;
        const method = fallback.lhs.kind.method;
        return method.receiver.kind == .name and std.mem.eql(u8, method.receiver.kind.name, "env") and
            std.mem.eql(u8, method.name, "get") and method.args.len == 1 and method.named.len == 0 and
            method.args[0].kind == .string and std.mem.eql(u8, method.args[0].kind.string, name);
    }

    fn envPathList(self: *Findings, field: ast.RecordField) !void {
        const value = field.value;
        if (value.kind != .fstring or field.path_tail.len != 0) return;
        const raw = self.source.slice(value.span);
        if (!std.mem.startsWith(u8, raw, "f\"") or !std.mem.endsWith(u8, raw, "\"")) return;
        const end = value.span.end - 1;
        var entry = value.span.start + 2;
        var cursor = entry;
        var interpolated: ?*const ast.Expr = null;
        var renderable = true;
        var entries: std.ArrayList([]const u8) = .empty;
        for (value.kind.fstring) |part| {
            const expr = switch (part) {
                .text => continue,
                .expr => |expr| expr,
                else => return,
            };
            const text = self.source.text;
            if (expr.span.start <= cursor or expr.span.end >= end or text[expr.span.start - 1] != '{' or text[expr.span.end] != '}') return;
            const literal = text[cursor .. expr.span.start - 1];
            if (std.mem.indexOfAny(u8, literal, "\\{}\"\n") != null) return;
            for (literal, cursor..) |ch, offset| {
                if (ch != ':') continue;
                if (offset == entry) return;
                const formatted = text[entry..offset];
                const item = if (interpolated) |hole| blk: {
                    if (entry + 1 == hole.span.start and offset == hole.span.end + 1 and self.analysis.facts.types[hole.id] == .path)
                        break :blk self.source.slice(hole.span);
                    break :blk try std.fmt.allocPrint(self.arena, "fp\"{s}\"", .{formatted});
                } else try std.fmt.allocPrint(self.arena, "p\"{s}\"", .{formatted});
                try entries.append(self.arena, item);
                entry = @intCast(offset + 1);
                interpolated = null;
            }
            cursor = expr.span.end + 1;
            if (cursor == end) {
                if (entry + 1 != expr.span.start or entries.items.len == 0 or !envFallback(expr, field.name)) return;
                break;
            }
            const ty = self.analysis.facts.types[expr.id];
            if (ty != .path and ty != .str) renderable = false;
            interpolated = expr;
        } else return;
        // An unset variable would lose its trailing empty entry. This is advice only.
        try self.diagnostics.append(self.arena, .{
            .severity = .note,
            .code = "lint.prefer-env-path-list",
            .span = value.span,
            .primary_marker = '-',
            .message = try std.fmt.allocPrint(self.arena, "`{s}` is extended by formatting a `:`-separated string", .{field.name}),
            .label = "a `List[Path]` environment value joins its entries and keeps their bytes",
            .note = try std.fmt.allocPrint(self.arena, "as a list this value differs in three cases: when `{s}` is unset there is no trailing empty entry, which a search reads as the current directory; bytes that are not UTF-8, in `{s}` or in an interpolated Path, are kept; and an entry that contains `:` fails instead of becoming two entries", .{ field.name, field.name }),
            .help = if (renderable) try std.fmt.allocPrint(self.arena, "write the search path as a list (apply manually: see the note for what changes) -> [{s}, @env.PathList.{s} ?? []]", .{ try std.mem.join(self.arena, ", ", entries.items), field.name }) else null,
        });
    }

    fn pathDisplayFinding(self: *Findings, expr: *const ast.Expr, edit: ?Edit, help_replacement: []const u8) !void {
        try self.diagnostics.append(self.arena, .{
            .severity = .warn,
            .code = "lint.redundant-path-display",
            .message = "needless `.display()` on an interpolated Path",
            .label = "interpolation already renders the Path",
            .span = expr.span,
            .note = "fp-strings and command words take the Path's native bytes; keep `.display()` where a Str is required",
            .fix_edit = edit,
            .primary_marker = '-',
        });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "interpolate the Path directly -> {s}", .{help_replacement});
    }

    fn interpolatedPathDisplays(self: *Findings, parts: []const ast.FPart) !void {
        for (parts, 0..) |part, index| {
            if (part != .expr or (index + 1 < parts.len and parts[index + 1] == .pad)) continue;
            const inner = part.expr;
            const base = self.pathDisplayBase(inner) orelse continue;
            const base_text = self.source.slice(base.span);
            const edit: ?Edit = if (std.mem.indexOfScalar(u8, self.source.slice(inner.span), '#') != null) null else .{ .span = inner.span, .replacement = base_text };
            try self.pathDisplayFinding(inner, edit, base_text);
        }
    }

    fn commandPathDisplay(self: *Findings, word: ast.Word) !void {
        const raw = self.source.slice(word.span);
        for (word.parts) |part| {
            if (part != .value) continue;
            const expr = part.value;
            const base = self.pathDisplayBase(expr) orelse continue;
            const base_text = self.source.slice(base.span);
            if (word.splice) {
                try self.pathDisplayFinding(expr, null, base_text);
            } else if (word.parts.len == 1 and !std.mem.startsWith(u8, raw, "${") and !std.mem.startsWith(u8, raw, "\"")) {
                var replacement_out: std.Io.Writer.Allocating = .init(self.arena);
                var replacement: []const u8 = undefined;
                if (isCommandValue(base)) {
                    try writeCommandValue(&replacement_out.writer, base);
                    replacement = replacement_out.written();
                } else {
                    replacement = try std.fmt.allocPrint(self.arena, "${{{s}}}", .{base_text});
                }
                const edit: ?Edit = if (std.mem.indexOfScalar(u8, raw, '#') != null) null else .{ .span = word.span, .replacement = replacement };
                try self.pathDisplayFinding(expr, edit, replacement);
            } else {
                const edit: ?Edit = if (std.mem.indexOfScalar(u8, self.source.slice(expr.span), '#') != null) null else .{ .span = expr.span, .replacement = base_text };
                try self.pathDisplayFinding(expr, edit, base_text);
            }
        }
    }

    fn commandFmt(self: *Findings, word: ast.Word) !void {
        if (word.parts.len != 1 or word.parts[0] != .value) return;
        const written = self.source.slice(word.span);
        const expr = unparenLocal(word.parts[0].value);
        const wrapper: ?[]const u8 = if (std.mem.startsWith(u8, written, "(") and (expr.kind == .fstring or expr.kind == .fpath))
            "()"
        else if (std.mem.startsWith(u8, written, "$") and expr.kind == .fstring)
            "${}"
        else
            null;
        if (wrapper) |around| {
            const replacement = self.source.slice(expr.span);
            try self.diagnostics.append(self.arena, .{
                .severity = .warn,
                .code = "lint.redundant-fmt-wrapper",
                .message = try std.fmt.allocPrint(self.arena, "redundant `{s}` around f-string", .{around}),
                .label = "",
                .unlabeled = true,
                .span = word.span,
                .fix_edit = .{ .span = word.span, .replacement = replacement },
                .help = try std.fmt.allocPrint(self.arena, "remove the `{s}` wrapper -> {s}", .{ around, replacement }),
            });
            return;
        }
        if (expr.kind != .fstring) return;
        const fparts = expr.kind.fstring;
        if (fparts.len != 1 or fparts[0] != .expr) return;
        const inner = fparts[0].expr;
        if (!isCommandValue(inner)) return;
        switch (self.analysis.facts.types[inner.id]) {
            .str, .bool, .int, .float, .duration, .bytes => {},
            else => return,
        }
        var output: std.Io.Writer.Allocating = .init(self.arena);
        try writeCommandValue(&output.writer, inner);
        const replacement = output.written();
        const raw = self.source.slice(word.span);
        const edit: ?Edit = if (std.mem.indexOfScalar(u8, raw, '#') != null) null else .{ .span = word.span, .replacement = replacement };
        try self.diagnostics.append(self.arena, .{
            .severity = .warn,
            .code = "lint.redundant-command-fmt",
            .message = "redundant single-value command f-string",
            .label = "use command value syntax directly",
            .span = expr.span,
            .fix_edit = edit,
            .primary_marker = '-',
        });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "use command value syntax -> {s}", .{replacement});
    }

    fn commandInterpolation(self: *Findings, word: ast.Word) !void {
        const raw = self.source.slice(word.span);
        if (raw.len == 0 or word.splice or word.parts.len != 1 or word.parts[0] != .value) return;
        const expr = word.parts[0].value;
        if (raw[0] != '$' and !(std.mem.startsWith(u8, raw, "\"${") and std.mem.endsWith(u8, raw, "}\""))) return;
        if (!bareCommandChain(expr) or !chainHasCallOrIndex(expr)) return;
        const replacement = self.source.text[@max(word.span.start + 1, expr.span.start)..expr.span.end];
        try self.add("lint.redundant-command-interpolation", "command args can use expression syntax directly", "this interpolation is unnecessary", word.span, .{ .span = word.span, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "use the expression directly -> {s}", .{replacement});
    }

    fn bareCommandChain(expr: *const ast.Expr) bool {
        return switch (expr.kind) {
            .name, .int, .float, .duration, .string, .path, .fstring, .fpath, .glob_literal, .call => true,
            .method => |method| !method.conversion and bareCommandChain(method.receiver),
            .field => |field| bareCommandChain(field.target),
            .index => |index| index.index.kind == .int and bareCommandChain(index.target),
            .@"try" => |operand| expr.guarded_method_span != null and bareCommandChain(operand),
            else => false,
        };
    }

    fn chainHasCallOrIndex(expr: *const ast.Expr) bool {
        return switch (expr.kind) {
            .call, .method, .index => true,
            .field => |field| chainHasCallOrIndex(field.target),
            else => false,
        };
    }

    const AnyList = struct {
        annotation: Span,
        binding: zxsh.check.Ref,
        function: ?u32,
        members: [4]Type = undefined,
        count: usize = 0,
        valid: bool = true,

        const scalars = [_]Type{ .str, .path, .int, .uint, .float, .bool, .duration, .bytes };

        fn rank(ty: Type) usize {
            return std.mem.indexOfScalar(Type, &scalars, ty) orelse scalars.len;
        }

        fn spellable(facts: *const zxsh.check.Facts, ty: Type) bool {
            return switch (facts.table.desc(ty)) {
                .list => |item| spellable(facts, item),
                .map => |map| map.key == .str and spellable(facts, map.value),
                else => rank(ty) < scalars.len,
            };
        }

        fn include(self: *AnyList, facts: *const zxsh.check.Facts, value: *const ast.Expr) bool {
            const literal = unparenLocal(value);
            if (literal.kind != .list) return false;
            for (literal.kind.list) |item| {
                var ty = facts.types[item.id];
                if (item.kind == .spread) {
                    const source = unparenLocal(item.kind.spread);
                    if (source.kind == .name and std.meta.eql(facts.refs[source.id], self.binding)) continue;
                    const desc = facts.table.desc(facts.types[source.id]);
                    if (desc != .list) return false;
                    ty = desc.list;
                }
                if (std.mem.indexOfScalar(Type, self.members[0..self.count], ty) != null) continue;
                if (self.count == self.members.len or !spellable(facts, ty)) return false;
                var i = self.count;
                while (i > 0 and rank(self.members[i - 1]) > rank(ty)) : (i -= 1) self.members[i] = self.members[i - 1];
                self.members[i] = ty;
                self.count += 1;
            }
            return true;
        }

        fn report(self: AnyList, findings: *Findings) !void {
            if (!self.valid or self.count < 2) return;
            const members = self.members[0..self.count];
            if (std.mem.indexOfScalar(Type, members, .int) != null and std.mem.indexOfScalar(Type, members, .uint) != null) return;
            var names: [4][]const u8 = undefined;
            for (members, 0..) |member, i| names[i] = try findings.analysis.facts.table.name(findings.arena, member);
            const joined = try std.mem.join(findings.arena, ", ", names[0..self.count]);
            try findings.add("lint.list-any-union", try std.fmt.allocPrint(findings.arena, "every element of this `List[Any]` is one of {d} types", .{self.count}), try std.fmt.allocPrint(findings.arena, "the closed type is `List[Union[{s}]]`", .{joined}), self.annotation, null);
            findings.diagnostics.items[findings.diagnostics.items.len - 1].note = "a union keeps the element types checked: reads narrow with `is` or a type pattern, and a value of any other type is rejected. Uses that pass this list where `List[Any]` is expected need the same union type";
        }
    };

    fn trackAnyList(self: *Findings, stmt: *const ast.Stmt) !void {
        if (self.prefer_conversion or self.check_failed) return;
        const facts = &self.analysis.facts;
        const binding = facts.bindings.get(stmt) orelse return;
        if (stmt.kind == .let) {
            const ty = stmt.kind.let.ty orelse return;
            if (ty.module != null or ty.optional or ty.args.len != 1 or !std.mem.eql(u8, ty.name, "List")) return;
            const item = ty.args[0];
            if (item.module != null or item.optional or item.args.len != 0 or !std.mem.eql(u8, item.name, "Any")) return;
            var candidate: AnyList = .{ .annotation = ty.span, .binding = binding, .function = self.function };
            if (candidate.include(facts, stmt.kind.let.value)) try self.any_lists.append(self.arena, candidate);
        } else {
            const write = stmt.kind.assign;
            for (self.any_lists.items) |*candidate| {
                if (!candidate.valid or (binding == .local and candidate.function != self.function) or !std.meta.eql(binding, candidate.binding)) continue;
                candidate.valid = write.target == null and (write.op == .set or write.op == .add) and candidate.include(facts, write.value);
            }
        }
    }

    fn preferConst(self: *Findings, stmt: *const ast.Stmt) !void {
        if (stmt.kind != .let) return;
        const binding = stmt.kind.let;
        if (binding.constant or binding.mutable or binding.name == null or binding.pipeline_input or !self.inertLiteral(binding.value)) return;
        var start = stmt.span.start;
        if (binding.exported) {
            const prefix = self.source.text[start..binding.name_span.start];
            start += @intCast(std.mem.lastIndexOf(u8, prefix, "let") orelse return);
        }
        const span: Span = .{ .start = start, .end = start + 3 };
        if (!std.mem.eql(u8, self.source.slice(span), "let")) return;
        if (binding.ty != null) {
            const bound = self.boundType(stmt) orelse return;
            const written = self.analysis.facts.types[binding.value.id];
            // A value of the wrong type is an error of its own.
            if (!self.literalFits(binding.value, if (bound == .any) written else bound, true) and
                !(self.keyed.check_noted and bound != .rel_path and self.literalFits(binding.value, written, false))) return;
        }
        try self.add("lint.prefer-const", "module data can be declared as const", "this initializer is inert and can be prepared", span, .{ .span = span, .replacement = "const" });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = "declare prepared immutable data -> const";
    }

    /// Whether the literal is a constant of the type, as Rust compares the two.
    /// With `path_text` a string literal is a path where one is wanted.
    fn literalFits(self: *const Findings, expr: *const ast.Expr, ty: Type, path_text: bool) bool {
        const desc = self.analysis.facts.table.desc(ty);
        switch (desc) {
            .optional => |inner| return expr.kind == .null or self.literalFits(expr, inner, path_text),
            .nonempty => |item| return expr.kind == .list and expr.kind.list.len != 0 and self.literalsFit(expr.kind.list, item, path_text),
            else => {},
        }
        return switch (expr.kind) {
            .paren => |inner| self.literalFits(inner, ty, path_text),
            .null => ty == .null,
            .boolean => ty == .bool,
            .int => |n| ty == .int or (ty == .uint and n >= 0) or (desc == .bounded and desc.bounded.contains(n)),
            .uint => ty == .uint or ty == .int,
            .float => ty == .float,
            .duration => ty == .duration,
            .bytes => ty == .bytes,
            .regex => ty == .regex,
            .string => |text| ty == .str or (path_text and (ty == .path or (ty == .rel_path and zxsh.check.relativePathProblem(text) == null))),
            .path => |text| ty == .path or (ty == .rel_path and zxsh.check.relativePathProblem(text) == null),
            .list => |items| desc == .list and self.literalsFit(items, desc.list, path_text),
            .record => |fields| if (desc == .map and path_text)
                desc.map.key == .str and for (fields) |field| {
                    if (!self.literalFits(field.value, desc.map.value, true)) break false;
                } else true
            else
                desc == .record and fields.len == desc.record.len and for (fields) |field| {
                    const wanted = for (desc.record) |wanted| {
                        if (std.mem.eql(u8, wanted.name, field.name)) break wanted.ty;
                    } else break false;
                    if (!self.literalFits(field.value, wanted, path_text)) break false;
                } else true,
            else => false,
        };
    }

    fn literalsFit(self: *const Findings, items: []const *ast.Expr, ty: Type, path_text: bool) bool {
        return for (items) |item| {
            if (item.kind == .spread or !self.literalFits(item, ty, path_text)) break false;
        } else true;
    }

    fn inertLiteral(self: *Findings, expr: *const ast.Expr) bool {
        return switch (expr.kind) {
            .null, .boolean, .int, .uint, .float, .duration, .bytes, .regex => true,
            .string, .path => self.interpolationCandidate(expr, false) == null,
            .paren => |inner| self.inertLiteral(inner),
            .list => |items| for (items) |item| {
                if (item.kind == .spread or !self.inertLiteral(item)) break false;
            } else true,
            .record => |fields| for (fields) |field| {
                if (!self.inertLiteral(field.value)) break false;
            } else true,
            else => false,
        };
    }

    fn isStringList(self: *Findings, expr: *const ast.Expr) bool {
        const desc = self.analysis.facts.table.desc(self.analysis.facts.types[expr.id]);
        return desc == .list and desc.list == .str;
    }

    fn readTextLinesPath(self: *Findings, expr: *const ast.Expr) ?*const ast.Expr {
        if (expr.kind != .method) return null;
        const lines = expr.kind.method;
        if (!std.mem.eql(u8, lines.name, "lines") or lines.args.len != 0 or lines.named.len != 0) return null;
        const propagated = unparenLocal(lines.receiver);
        if (propagated.kind != .@"try") return null;
        const read = unparenLocal(propagated.kind.@"try");
        if (read.kind != .method) return null;
        const method = read.kind.method;
        if (!std.mem.eql(u8, method.name, "read_text") or method.args.len != 0 or method.named.len != 0) return null;
        if (self.analysis.facts.types[method.receiver.id] != .path or !self.isStringList(expr)) return null;
        return method.receiver;
    }

    fn preferReadLines(self: *Findings, expr: *const ast.Expr) !void {
        const path = self.readTextLinesPath(expr) orelse return;
        // A direct loop gets advice about lazy lines instead. Rewriting it would hide that advice.
        for (self.diagnostics.items) |d| {
            if (d.span.start <= expr.span.start and expr.span.end <= d.span.end and std.mem.eql(u8, d.code, "lint.prefer-file-lines")) return;
        }
        try self.add("lint.prefer-read-lines", "a file is read as text only to be split into lines", "`read_lines()?` reads and splits in one call with the same failures", expr.span, null);
        if (std.mem.indexOfScalar(u8, self.source.slice(expr.span), '#') != null) return;
        const suffix: Span = .{ .start = path.span.end, .end = expr.span.end };
        var expected: []const u8 = ".read_text()?.lines()";
        var tokens = std.mem.tokenizeAny(u8, self.source.slice(suffix), " \t\r\n");
        while (tokens.next()) |token| {
            if (!std.mem.startsWith(u8, expected, token)) return;
            expected = expected[token.len..];
        }
        if (expected.len != 0) return;
        const diagnostic = &self.diagnostics.items[self.diagnostics.items.len - 1];
        diagnostic.fix_edit = .{ .span = suffix, .replacement = ".read_lines()?" };
        diagnostic.help = "read the lines with `read_lines` -> .read_lines()?";
    }

    fn newlineLiteral(expr: *const ast.Expr) bool {
        const value = unparenLocal(expr);
        return value.kind == .string and std.mem.eql(u8, value.kind.string, "\n");
    }

    fn preferWriteLines(self: *Findings, expr: *const ast.Expr, method: @FieldType(ast.Expr.Kind, "method")) !void {
        if (method.args.len != 1 or method.named.len != 0 or self.analysis.facts.types[method.receiver.id] != .path) return;
        const data = unparenLocal(method.args[0]);
        if (data.kind != .binary or data.kind.binary.op != .add or !newlineLiteral(data.kind.binary.rhs)) return;
        const left = unparenLocal(data.kind.binary.lhs);
        if (left.kind != .method) return;
        const join = left.kind.method;
        if (!std.mem.eql(u8, join.name, "join") or join.named.len != 0 or join.args.len != 1 or !newlineLiteral(join.args[0])) return;
        const list = unparenLocal(join.receiver);
        if (!self.isStringList(list)) return;
        const nonempty = list.kind == .list and for (list.kind.list) |item| {
            if (item.kind != .spread) break true;
        } else false;
        try self.add("lint.prefer-write-lines", "lines are joined and newline-terminated by hand before a write", "`write_lines` terminates each line of a `List[Str]`", expr.span, null);
        const diagnostic = &self.diagnostics.items[self.diagnostics.items.len - 1];
        if (!nonempty) diagnostic.note = "for an empty list this writes one newline and `write_lines` writes an empty file";
        if (std.mem.indexOfScalar(u8, self.source.slice(expr.span), '#') != null) return;
        const path = self.source.slice(method.receiver.span);
        switch (method.receiver.kind) {
            .name, .field, .call, .method, .index => {},
            .path => if (!std.mem.startsWith(u8, path, "p\"")) return,
            .fpath => if (!std.mem.startsWith(u8, path, "fp\"")) return,
            else => return,
        }
        const replacement = try std.fmt.allocPrint(self.arena, "{s}.write_lines({s})", .{ path, self.source.slice(list.span) });
        if (nonempty) diagnostic.fix_edit = .{ .span = expr.span, .replacement = replacement };
        const caution = if (nonempty) "" else " (apply manually: an empty list then writes an empty file)";
        diagnostic.help = try std.fmt.allocPrint(self.arena, "write the lines with `write_lines`{s} -> {s}", .{ caution, replacement });
    }

    fn durationArithmetic(self: *Findings, value: *const ast.Expr, method: @FieldType(ast.Expr.Kind, "method")) !void {
        const millis = std.mem.eql(u8, method.name, "millis");
        if (!millis and !std.mem.eql(u8, method.name, "seconds")) return;
        const receiver = unparenLocal(method.receiver);
        if (receiver.kind != .name or !std.mem.eql(u8, receiver.kind.name, "time")) return;
        if (self.nameInScope("time") or self.assignsName("time")) return;
        for (self.analysis.entry.stmts) |stmt| {
            if (stmt.kind != .use) continue;
            const import = stmt.kind.use;
            const bound = if (import.explicit_alias) import.alias else import.segments[import.segments.len - 1];
            if (std.mem.eql(u8, bound, "time")) return;
        }
        if (method.args.len != 1 or method.named.len != 0) return;
        const argument = unparenLocal(method.args[0]);
        if (argument.kind != .int or argument.kind.int < 0) return;
        const amount: u64 = @intCast(argument.kind.int);
        const unit: u64 = if (millis) 1 else 1000;
        _ = std.math.mul(u64, amount, unit) catch return;
        if (self.analysis.facts.types[value.id] != .duration or self.analysis.facts.types[argument.id] != .int) return;
        if (fmt.containsComment(self.source.slice(value.span))) return;
        const suffix = if (millis) "1ms" else "1s";
        const replacement = try std.fmt.allocPrint(self.arena, "{d} * {s}", .{ argument.kind.int, suffix });
        try self.add("lint.duration-arithmetic", "bounded numeric conversion can use Duration arithmetic", "multiply by a duration unit", value.span, .{ .span = value.span, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "use checked Duration arithmetic -> {s}", .{replacement});
    }

    fn lookupFallback(self: *Findings, value: *const ast.Expr, method: @FieldType(ast.Expr.Kind, "method"), nested: bool) !void {
        if (method.args.len + method.named.len != 2) return;
        const facts = &self.analysis.facts;
        const receiver = facts.types[method.receiver.id];
        const expected: Type = if (std.mem.eql(u8, method.name, "get")) switch (facts.table.desc(receiver)) {
            .list => |item| item,
            .map => |map| map.value,
            else => return,
        } else if ((receiver == .str or receiver == .bytes) and std.mem.eql(u8, method.name, "byte_at")) .int else return;
        try self.add("lint.lookup-fallback", "lookup fallback arguments have been removed", "use the ordinary fallback expression", value.span, null);
        const finding = &self.diagnostics.items[self.diagnostics.items.len - 1];
        if (method.named.len != 0) {
            finding.note = "no automatic fix: named argument evaluation order is not proven equivalent";
            return;
        }
        const fallback = method.args[1];
        const actual: Type = switch (fallback.kind) {
            .int => .int,
            .boolean => .bool,
            .null => .null,
            .string => .str,
            .path => .path,
            .bytes => .bytes,
            .float => .float,
            .duration => .duration,
            .unary => |u| if (u.op == .neg and u.operand.kind == .int and u.operand.kind.int != std.math.minInt(i64)) .int else .poison,
            .list => |items| if (items.len == 0 and facts.table.desc(expected) == .list) expected else .poison,
            .name => |name| if (self.immutableName(name)) facts.types[fallback.id] else .poison,
            else => .poison,
        };
        if (actual == .poison or expected == .poison or !facts.table.assignable(actual, expected) or std.mem.indexOfScalar(u8, self.expressionText(value), '#') != null) {
            finding.note = "no automatic fix: eager fallback effects, failure, comments, or argument order are not proven equivalent";
            return;
        }
        const call = self.source.text[value.span.start..method.args[0].span.end];
        const replacement = try std.fmt.allocPrint(self.arena, "{s}{s}) ?? {s}{s}", .{ if (nested) "(" else "", call, self.expressionText(fallback), if (nested) ")" else "" });
        finding.fix_edit = .{ .span = value.span, .replacement = replacement };
        finding.help = try std.fmt.allocPrint(self.arena, "use a lazy inert fallback -> {s}", .{replacement});
    }

    fn lookupAbsence(self: *Findings, value: *const ast.Expr, binary: @FieldType(ast.Expr.Kind, "binary")) !void {
        const sentinel = if (self.provenAbsenceLookup(binary.lhs) and isNegativeOneLiteral(binary.rhs))
            binary.rhs
        else if (self.provenAbsenceLookup(binary.rhs) and isNegativeOneLiteral(binary.lhs))
            binary.lhs
        else
            return;
        if (fmt.containsComment(self.source.slice(value.span))) return;
        try self.add("lint.lookup-absence", "lookup absence is null rather than a numeric sentinel", "compare the proved lookup result with null", value.span, .{ .span = sentinel.span, .replacement = "null" });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = "use absence -> null";
    }

    fn provenAbsenceLookup(self: *const Findings, expr: *const ast.Expr) bool {
        const core = unparenLocal(expr);
        const ty = self.analysis.facts.types[core.id];
        const desc = self.analysis.facts.table.desc(ty);
        if (!(desc == .optional and desc.optional == .int)) return false;
        switch (core.kind) {
            .name => |name| {
                if (self.assignsName(name)) return false;
                var index = self.absence_bindings.items.len;
                while (index > 0) {
                    index -= 1;
                    const binding = self.absence_bindings.items[index];
                    if (std.mem.eql(u8, binding.name, name)) return binding.lookup;
                }
                return false;
            },
            .method => |method| {
                if (!std.mem.eql(u8, method.name, "find") and !std.mem.eql(u8, method.name, "byte_at")) return false;
                const receiver = self.analysis.facts.types[method.receiver.id];
                return receiver == .str or receiver == .bytes;
            },
            else => return false,
        }
    }

    fn isNegativeOneLiteral(expr: *const ast.Expr) bool {
        const core = unparenLocal(expr);
        if (core.kind != .unary or core.kind.unary.op != .neg) return false;
        const operand = unparenLocal(core.kind.unary.operand);
        return operand.kind == .int and operand.kind.int == 1;
    }

    fn isCommandValue(expr: *const ast.Expr) bool {
        return switch (expr.kind) {
            // `$` takes no `.` item, which has a name that no text can have.
            .name => |name| name.len != 0 and name[0] != 0,
            .field => |field| field.access == .direct and isCommandValue(field.target),
            else => false,
        };
    }

    fn writeCommandValue(out: *std.Io.Writer, expr: *const ast.Expr) std.Io.Writer.Error!void {
        switch (expr.kind) {
            .name => |name| try out.print("${s}", .{name}),
            .field => |field| {
                try writeCommandValue(out, field.target);
                try out.print(".{s}", .{field.name});
            },
            else => unreachable,
        }
    }

    /// A last argument that names the default of a flag.
    fn redundantDefaults(self: *Findings, method: @FieldType(ast.Expr.Kind, "method")) !void {
        if (method.named.len == 0) return;
        const receiver = self.analysis.facts.types[method.receiver.id];
        // Rust sees no call of a method in `value?.mkdir()`.
        if (std.mem.endsWith(u8, self.source.text[0..method.name_span.start], "?.")) return;
        const module = method.receiver.kind == .name and std.mem.eql(u8, method.receiver.kind.name, "fs");
        const rooted = receiver == .fs_root;
        const Default = struct { []const u8, []const u8, []const u8 };
        const name, const flag, const label = for ([_]Default{
            .{ "mkdir", "parents", "mkdir creates parent directories by default" },
            .{ "remove", "missing_ok", "`remove` accepts a missing path by default" },
            .{ "touch", "create", "`touch` creates the file by default" },
            .{ "walk", "gitignore", "`walk` respects .gitignore by default" },
            .{ "remove_manifest", "prune_dirs", "`remove_manifest` prunes empty directories by default" },
            .{ "install", "parents", "`install` creates parent directories by default" },
            .{ "install_as", "parents", "`install_as` creates parent directories by default" },
            .{ "copy_tree", "parents", "`copy_tree` creates parent directories by default" },
        }) |entry| {
            if (std.mem.eql(u8, method.name, entry[0])) break entry;
        } else return;
        if (std.mem.eql(u8, name, "remove") and receiver != .path) return;
        if (std.mem.eql(u8, name, "remove_manifest") and !module) return;
        const arg = method.named[method.named.len - 1];
        const default = !(rooted and std.mem.eql(u8, name, "mkdir"));
        if (!std.mem.eql(u8, arg.name, flag) or arg.value.kind != .boolean or arg.value.kind.boolean != default) return;
        var previous: ?u32 = if (method.named.len > 1) method.named[method.named.len - 2].span.end else null;
        for (method.args) |item| {
            if (item.span.start > arg.span.start) return;
            previous = @max(previous orelse 0, item.span.end);
        }
        const deletion: Span = if (previous) |end| .{ .start = end, .end = arg.span.end } else whole: {
            // The line breaks and the comma around an only argument go too.
            const before = std.mem.trimEnd(u8, self.source.text[0..arg.span.start], " \r\n\t");
            const rest = std.mem.trimStart(u8, self.source.text[arg.span.end..], " \r\n\t");
            const after = std.mem.trimStart(u8, if (std.mem.startsWith(u8, rest, ",")) rest[1..] else rest, " \r\n\t");
            if (!std.mem.endsWith(u8, before, "(") or !std.mem.startsWith(u8, after, ")")) break :whole arg.span;
            break :whole .{ .start = @intCast(before.len), .end = @intCast(self.source.text.len - after.len) };
        };
        try self.add("lint.redundant-default", try std.fmt.allocPrint(self.arena, "`{s}: {}` is redundant", .{ flag, default }), if (default) label else "rooted mkdir does not create parent directories by default", arg.span, .{ .span = deletion, .replacement = "" });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = "remove redundant argument";
    }

    fn readLocals(self: *Findings, index: u32) ![]const u2 {
        const facts = &self.analysis.facts;
        const info = facts.funcs[index];
        const read = try self.arena.alloc(u2, info.locals.items.len);
        @memset(read, 0);
        for (info.expressions.items) |id| {
            const ref = facts.refs[id];
            if (ref == .local and ref.local < read.len) read[ref.local] +|= 1;
        }
        return read;
    }

    fn propagates(self: *Findings) bool {
        const index = self.function orelse return true;
        const kind = self.analysis.facts.funcs[index].decl.kind;
        return kind != .pure;
    }

    const TailPlace = enum { none, direct, branch };

    /// Where `stmt` may be the value of the function: its last statement, or
    /// the last one of a branch there that has an `else`.
    fn tailPlace(self: *Findings, stmt: *const ast.Stmt) TailPlace {
        const index = self.function orelse return .none;
        const body = self.analysis.facts.funcs[index].decl.body.stmts;
        if (body.len == 0) return .none;
        if (body[body.len - 1] == stmt) return .direct;
        return if (endsIn(body[body.len - 1], stmt)) .branch else .none;
    }

    /// The last statement of an attempt is its value, unless the context has
    /// no use for one.
    fn attemptTail(self: *Findings, attempt: *const ast.Expr, body: *const ast.Block) !void {
        if (body.stmts.len == 0 or self.analysis.facts.unit_attempts.contains(attempt.id)) return;
        try self.value_tails.append(self.arena, body.stmts[body.stmts.len - 1]);
    }

    /// The first branch of a choice that is bound gives the value.
    fn choiceTail(self: *Findings, value: *const ast.Expr) !void {
        const choice = unparenLocal(value);
        const body = switch (choice.kind) {
            .block => |block| block,
            .if_expr => |branch| branch.then,
            .if_let_expr => |branch| return self.value_tails.append(self.arena, branch),
            inline .scalar_match, .result_match_values => |m| if (m.arms.len != 0 and m.arms[0].value.kind == .block) m.arms[0].value.kind.block else return,
            else => return,
        };
        if (body.stmts.len != 0) try self.value_tails.append(self.arena, body.stmts[body.stmts.len - 1]);
    }

    fn inValueTail(self: *const Findings, stmt: *const ast.Stmt) bool {
        return for (self.value_tails.items) |tail| {
            if (givesFirst(tail, stmt)) break true;
        } else false;
    }

    /// Whether `stmt` ends `last` or its first branch. Rust takes the type of a
    /// choice from there, and the ends of the other branches as statements.
    fn givesFirst(last: *const ast.Stmt, stmt: *const ast.Stmt) bool {
        if (last == stmt) return true;
        return switch (last.kind) {
            .@"if" => |branch| blockGivesFirst(branch.then, stmt),
            .if_let => |branch| blockGivesFirst(branch.then, stmt),
            .result_match => |m| givesFirst(if (m.success.span.start < m.failure.span.start) m.success else m.failure, stmt),
            .env_scope => |scope| blockGivesFirst(scope.body, stmt),
            .expr => |value| switch (value.kind) {
                .block => |block| blockGivesFirst(block, stmt),
                .if_expr => |choice| blockGivesFirst(choice.then, stmt),
                .if_let_expr => |choice| givesFirst(choice, stmt),
                inline .scalar_match, .result_match_values => |m| m.arms.len != 0 and m.arms[0].value.kind == .block and blockGivesFirst(m.arms[0].value.kind.block, stmt),
                else => false,
            },
            else => false,
        };
    }

    fn blockGivesFirst(block: *const ast.Block, stmt: *const ast.Stmt) bool {
        return block.stmts.len != 0 and givesFirst(block.stmts[block.stmts.len - 1], stmt);
    }

    fn endsIn(last: *const ast.Stmt, stmt: *const ast.Stmt) bool {
        if (last == stmt) return true;
        return switch (last.kind) {
            .@"if" => |branch| if (branch.otherwise) |otherwise| blockEndsIn(branch.then, stmt) or switch (otherwise) {
                .block => |block| blockEndsIn(block, stmt),
                .@"if" => |nested| endsIn(nested, stmt),
            } else false,
            .if_let => |branch| if (branch.otherwise) |otherwise| blockEndsIn(branch.then, stmt) or blockEndsIn(otherwise, stmt) else false,
            .result_match => |m| endsIn(m.success, stmt) or endsIn(m.failure, stmt),
            .env_scope => |scope| blockEndsIn(scope.body, stmt),
            .expr => |value| switch (value.kind) {
                .block => |block| blockEndsIn(block, stmt),
                .if_expr => |choice| blockEndsIn(choice.then, stmt) or blockEndsIn(choice.otherwise, stmt),
                .if_let_expr => |choice| endsIn(choice, stmt),
                .scalar_match => |m| for (m.arms) |arm| {
                    if (arm.value.kind == .block and blockEndsIn(arm.value.kind.block, stmt)) break true;
                } else false,
                .result_match_values => |m| for (m.arms) |arm| {
                    if (arm.value.kind == .block and blockEndsIn(arm.value.kind.block, stmt)) break true;
                } else false,
                else => false,
            },
            else => false,
        };
    }

    fn blockEndsIn(block: *const ast.Block, stmt: *const ast.Stmt) bool {
        return block.stmts.len != 0 and endsIn(block.stmts[block.stmts.len - 1], stmt);
    }

    /// `cd (dir) { ... }?` as a statement propagates without its `?`, as do
    /// `env`, `within`, `try` and `retry`.
    fn redundantScopePropagation(self: *Findings, stmt: *const ast.Stmt) !void {
        if (self.inValueTail(stmt) or !self.propagates()) return;
        const inner_end = switch (stmt.kind) {
            .env_scope => |scope| end: {
                if (!scope.propagated or scope.kind == .tempdir) return;
                break :end scope.body.span.end;
            },
            .expr => |value| end: {
                if (value.kind != .@"try") return;
                const inner = value.kind.@"try";
                switch (inner.kind) {
                    .recovery, .retry_delays, .retry_backoff, .within_scope => {},
                    else => return,
                }
                if (!self.isResultUnitType(self.analysis.facts.types[inner.id])) return;
                break :end inner.span.end;
            },
            else => return,
        };
        const declared = if (self.function) |index| self.analysis.facts.funcs[index].decl.ret != null else true;
        const is_test = if (self.function) |index| self.analysis.facts.funcs[index].decl.kind == .@"test" else false;
        switch (self.tailPlace(stmt)) {
            .none => {},
            .direct => if (stmt.kind == .expr and (stmt.kind.expr.kind.@"try".kind == .retry_delays or stmt.kind.expr.kind.@"try".kind == .retry_backoff)) {} else if (is_test or (if (self.functionReturnsResultUnit()) declared else self.analysis.facts.funcs[self.function.?].ret != .unit)) return,
            .branch => if (!is_test and (!declared or (!self.functionReturnsResultUnit() and self.analysis.facts.funcs[self.function.?].ret != .unit))) return,
        }
        const rest = self.source.text[inner_end..stmt.span.end];
        const question = std.mem.indexOfScalar(u8, rest, '?') orelse return;
        if (std.mem.trim(u8, rest[0..question], " \t").len != 0) return;
        const removal: Span = .{ .start = inner_end, .end = inner_end + @as(u32, @intCast(question)) + 1 };
        try self.add("lint.redundant-scope-propagation", "`?` on a statement scope that already propagates its failure", "a statement-position `Result[Unit]` propagates without `?`", removal, .{ .span = removal, .replacement = "" });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = "remove `?`";
    }

    fn sameNamePath(a: *const ast.Expr, b: *const ast.Expr) bool {
        const left = unparenLocal(a);
        const right = unparenLocal(b);
        switch (left.kind) {
            .name => |name| return right.kind == .name and std.mem.eql(u8, name, right.kind.name),
            .field => |field| {
                if (field.access != .direct or right.kind != .field) return false;
                const other = right.kind.field;
                return other.access == .direct and std.mem.eql(u8, field.name, other.name) and sameNamePath(field.target, other.target);
            },
            else => return false,
        }
    }

    fn decimal(self: *Findings, expr: *const ast.Expr) ?i64 {
        const core = unparenLocal(expr);
        if (core.kind != .int) return null;
        const text = self.expressionText(core);
        if (text.len == 0) return null;
        for (text) |byte| if (!std.ascii.isDigit(byte)) return null;
        return core.kind.int;
    }

    fn preferNegativeIndex(self: *Findings, expr: *const ast.Expr) !void {
        const access = expr.kind.index;
        if (access.access != .direct) return;
        if (self.parent_stmt) |stmt| if (stmt.kind == .assign) {
            if (stmt.kind.assign.target) |target| if (expr.span.start >= target.span.start and expr.span.end <= target.span.end) return;
        };
        const index = unparenLocal(access.index);
        if (index.kind != .binary or index.kind.binary.op != .sub) return;
        const binary = index.kind.binary;
        const distance = self.decimal(binary.rhs) orelse return;
        if (distance < 1 or distance > std.math.maxInt(u32)) return;
        const len = unparenLocal(binary.lhs);
        if (len.kind != .method) return;
        const method = len.kind.method;
        if (!std.mem.eql(u8, method.name, "len") or method.args.len != 0 or method.named.len != 0 or
            !sameNamePath(access.target, method.receiver)) return;
        const facts = &self.analysis.facts;
        if (facts.table.desc(facts.types[access.target.id]) != .list) return;
        const edit: ?Edit = if (fmt.containsComment(self.expressionText(index))) null else .{
            .span = index.span,
            .replacement = try std.fmt.allocPrint(self.arena, "-{s}", .{self.expressionText(unparenLocal(binary.rhs))}),
        };
        try self.add("lint.prefer-negative-index", "prefer a negative index for an item counted from the end",
            try std.fmt.allocPrint(self.arena, "this is the item {d} from the end; write `-{d}`", .{ distance, distance }), index.span, edit);
        if (edit) |fix| self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "count from the end -> {s}", .{fix.replacement});
    }

    fn preferIsEmpty(self: *Findings, expr: *const ast.Expr, core: *const ast.Expr) !void {
        const binary = core.kind.binary;
        const reversed = self.decimal(binary.lhs) == 0;
        const zero = unparenLocal(if (reversed) binary.lhs else binary.rhs);
        if (zero.kind != .int or !std.mem.eql(u8, self.expressionText(zero), "0")) return;
        const empty = switch (binary.op) {
            .eq => true,
            .ne => false,
            .gt => if (!reversed) false else return,
            .lt => if (reversed) false else return,
            else => return,
        };
        const length = unparenLocal(if (reversed) binary.rhs else binary.lhs);
        if (length.kind != .method) return;
        const method = length.kind.method;
        if (method.args.len != 0 or method.named.len != 0) return;
        // `items |> count()` is a pipeline, and `value?.len()` is no call of
        // `len` on a value that is there.
        if (!std.mem.eql(u8, self.source.slice(method.name_span), method.name)) return;
        if (std.mem.endsWith(u8, self.source.text[0..method.name_span.start], "?.")) return;
        const facts = &self.analysis.facts;
        const ty = facts.types[method.receiver.id];
        if (ty == .str) {
            if (!std.mem.eql(u8, method.name, "byte_len") and !std.mem.eql(u8, method.name, "count_chars")) return;
        } else {
            if (!std.mem.eql(u8, method.name, "len")) return;
            if (ty != .bytes) switch (facts.table.desc(ty)) {
                .list, .set, .map => {},
                else => return,
            };
        }
        const spelling = if (empty) "`.is_empty()`" else "`! ... .is_empty()`";
        try self.add("lint.prefer-is-empty", "prefer `is_empty()` over comparing a length with zero",
            try std.fmt.allocPrint(self.arena, "this only asks whether the value is empty; write {s}", .{spelling}), core.span, null);
        var span = expr.span;
        var negate = !empty;
        if (self.parent_expr) |parent| {
            if (parent.kind == .unary and parent.kind.unary.op == .not) {
                span = parent.span;
                negate = !negate;
            }
        }
        if (fmt.containsComment(self.source.slice(span)) or method.name_span.end + 2 != length.span.end or
            !std.mem.endsWith(u8, self.expressionText(length), "()")) return;
        const prefix = self.source.text[length.span.start..method.name_span.start];
        const replacement = try std.fmt.allocPrint(self.arena, "{s}{s}is_empty()", .{ if (negate) "! " else "", prefix });
        const diagnostic = &self.diagnostics.items[self.diagnostics.items.len - 1];
        diagnostic.fix_edit = .{ .span = span, .replacement = replacement };
        diagnostic.help = try std.fmt.allocPrint(self.arena, "test emptiness directly -> {s}", .{replacement});
    }

    const SizeProduct = struct {
        total: i64 = 1,
        powers: usize = 0,
        has_count: bool = false,

        fn collect(product: *SizeProduct, self: *Findings, expr: *const ast.Expr) bool {
            const core = unparenLocal(expr);
            if (core.kind == .binary and core.kind.binary.op == .mul) {
                return product.collect(self, core.kind.binary.lhs) and product.collect(self, core.kind.binary.rhs);
            }
            const factor = self.decimal(core) orelse return false;
            if (factor < 1) return false;
            if (factor == 1024) {
                product.powers += 1;
            } else {
                if (product.has_count) return false;
                product.has_count = true;
            }
            product.total = std.math.mul(i64, product.total, factor) catch return false;
            return true;
        }
    };

    fn preferSizeLiteral(self: *Findings, expr: *const ast.Expr, core: *const ast.Expr) !void {
        var fixed_type = false;
        if (self.parent_expr) |parent| switch (parent.kind) {
            .binary => |binary| switch (binary.op) {
                .mul => return,
                .add, .sub, .div, .rem, .eq, .ne, .lt, .le, .gt, .ge => fixed_type = true,
                else => {},
            },
            .call => |call| {
                const facts = &self.analysis.facts;
                if (std.mem.eql(u8, call.callee, "range") and facts.calls[parent.id] == std.math.maxInt(u32) and
                    !facts.closed_calls.contains(parent.id)) return;
            },
            else => {},
        };
        if (self.parent_stmt) |stmt| if (stmt.kind == .let and stmt.kind.let.value == expr and stmt.kind.let.ty != null) {
            fixed_type = true;
        };
        var product = SizeProduct{};
        if (!product.collect(self, core) or product.powers == 0) return;
        const units = [_][]const u8{ "KiB", "MiB", "GiB" };
        const power: u6 = @min(product.powers, units.len);
        const literal = try std.fmt.allocPrint(self.arena, "{d}{s}", .{ product.total >> (power * 10), units[power - 1] });
        const safe = fixed_type and std.mem.indexOfAny(u8, self.expressionText(expr), "#\n") == null;
        try self.diagnostics.append(self.arena, .{
            .severity = .warn,
            .code = "lint.prefer-size-literal",
            .span = core.span,
            .message = try std.fmt.allocPrint(self.arena, "a byte count written as a product is the size literal `{s}`", .{literal}),
            .label = try std.fmt.allocPrint(self.arena, "write `{s}`", .{literal}),
            .fix_edit = if (safe) .{ .span = expr.span, .replacement = literal } else null,
            .help = if (safe) try std.fmt.allocPrint(self.arena, "use the size literal -> {s}", .{literal}) else null,
            .note = if (safe) null else "a size literal is `UInt` and the product is `Int`; this value's type is inferred where it is used, so check that nothing negative is stored there before rewriting it",
        });
    }

    fn preferOptionalBinding(self: *Findings, test_stmt: *const ast.Stmt, next: *const ast.Stmt) !void {
        if (next.kind != .let) return;
        const binding = next.kind.let;
        const name = binding.name orelse return;
        if (binding.mutable or binding.constant or binding.fields != null or (binding.ty != null and binding.ty.?.optional)) return;
        const Failure = union(enum) { block: Span, action: Span };
        var failure: Failure = undefined;
        var op: ast.BinaryOp = .ne;
        const condition = switch (test_stmt.kind) {
            .guard => |guard| blk: {
                failure = .{ .block = guard.otherwise.span };
                break :blk guard.cond;
            },
            .@"if" => |branch| blk: {
                const body = if (branch.otherwise) |other| switch (other) {
                    .block => |body| if (branch.then.stmts.len == 0) body else return,
                    else => return,
                } else branch.then;
                if (body.stmts.len != 1 or body.stmts[0].spelling != .postfix_guard) return;
                const exit = body.stmts[0];
                switch (exit.kind) {
                    .@"return", .@"break", .@"continue" => failure = .{ .action = exit.span },
                    else => return,
                }
                if (branch.otherwise == null) op = .eq;
                break :blk branch.cond;
            },
            else => return,
        };
        const cond = unparenLocal(condition);
        if (cond.kind != .binary or cond.kind.binary.op != op) return;
        const binary = cond.kind.binary;
        const subject = if (unparenLocal(binary.lhs).kind == .null) binary.rhs else if (unparenLocal(binary.rhs).kind == .null) binary.lhs else return;
        if (!sameNamePath(subject, binding.value)) return;
        const facts = &self.analysis.facts;
        const bound = facts.types[unparenLocal(binding.value).id];
        if (bound == .any or bound == .poison or facts.table.isOpen(bound)) return;
        const desc = facts.table.desc(bound);
        if (desc == .optional) return;
        var annotation: []const u8 = "";
        if (binding.ty) |ty| {
            const text = self.source.slice(ty.span);
            const restated = typeExprMatches(facts, ty, bound) or (desc == .enumeration and std.mem.eql(u8, text, desc.enumeration.name));
            if (!restated) annotation = try std.fmt.allocPrint(self.arena, ": {s}", .{text});
        }
        const span = test_stmt.span.join(binding.value.span);
        const subject_text = self.expressionText(subject);
        const head = try std.fmt.allocPrint(self.arena, "guard let {s}{s} = {s} else ", .{ name, annotation, subject_text });
        try self.add("lint.prefer-optional-binding",
            try std.fmt.allocPrint(self.arena, "bind `{s}` with `guard let` instead of testing `{s}` for null and naming it again", .{ name, subject_text }),
            "`guard let` tests the optional and binds its value in one step", span, null);
        const diagnostic = &self.diagnostics.items[self.diagnostics.items.len - 1];
        const edits = try self.arena.alloc(Edit, if (failure == .block) 2 else 1);
        switch (failure) {
            .block => |body| {
                edits[0] = .{ .span = .{ .start = span.start, .end = body.start }, .replacement = head };
                edits[1] = .{ .span = .{ .start = body.end, .end = span.end }, .replacement = "" };
            },
            .action => |action| {
                const indent = self.lineIndent(span);
                edits[0] = .{ .span = span, .replacement = try std.fmt.allocPrint(self.arena, "{s}{{\n{s}  {s}\n{s}}}", .{ head, indent, self.source.slice(action), indent }) };
            },
        }
        for (edits) |edit| if (fmt.containsComment(self.source.slice(edit.span))) {
            diagnostic.note = "a comment between the null test and the binding needs a manual rewrite";
            return;
        };
        diagnostic.fix_edits = edits;
        diagnostic.help = try std.fmt.allocPrint(self.arena, "bind the optional with `guard let` -> {s}", .{edits[0].replacement});
    }

    const RunStatement = struct { first: ast.Command, tail: []const ast.Command = &.{}, span: Span };

    /// The `run` that a statement is: alone, under `?`, or bound.
    fn runStatement(stmt: *const ast.Stmt) ?RunStatement {
        const value = switch (stmt.kind) {
            .command => |command| return if (command.kind == .run) .{ .first = command, .span = stmt.span } else null,
            .let => |b| b.value,
            .expr => |value| value,
            else => return null,
        };
        const inner = unparenLocal(value);
        const run = if (inner.kind == .@"try") unparenLocal(inner.kind.@"try") else inner;
        return switch (run.kind) {
            .run_capture => |capture| .{ .first = capture.command, .tail = capture.tail, .span = run.span },
            .run_stream => |command| .{ .first = command, .span = run.span },
            else => null,
        };
    }

    fn timeoutText(self: *Findings, command: ast.Command) ?[]const u8 {
        const timeout = command.timeout orelse return null;
        return std.mem.trim(u8, self.source.slice(timeout.span), " \t\n");
    }

    /// Two or more `run` statements of a block that all carry one `--timeout`.
    fn repeatedTimeouts(self: *Findings, stmts: []const *const ast.Stmt) !void {
        var first: ?RunStatement = null;
        var limit: []const u8 = "";
        var count: usize = 0;
        for (stmts) |stmt| {
            const run = runStatement(stmt) orelse continue;
            if (first == null) {
                first = run;
                limit = self.timeoutText(run.first) orelse return;
            } else if (!std.mem.eql(u8, limit, self.timeoutText(run.first) orelse return)) return;
            for (run.tail) |segment| if (!std.mem.eql(u8, limit, self.timeoutText(segment) orelse return)) return;
            count += 1;
        }
        if (count < 2) return;
        try self.diagnostics.append(self.arena, .{
            .severity = .note,
            .code = "lint.prefer-within",
            .message = try std.fmt.allocPrint(self.arena, "every `run` in this block carries `--timeout={s}`", .{limit}),
            .span = first.?.span,
            .label = try std.fmt.allocPrint(self.arena, "the first of {d} commands with the same limit", .{count}),
            .note = try std.fmt.allocPrint(self.arena, "`within {s} {{ ... }}` states the limit once, but means something else: it allows the commands {s} together instead of {s} each, and reports the deadline as its `Result`", .{ limit, limit, limit }),
            .primary_marker = '^',
        });
    }

    const Sentinel = struct {
        name: []const u8,
        /// The statements of the block after the binding.
        later: Span,
        /// The `""` after `??`.
        literal: Span,
        binding: []const u8,
    };

    fn isEmptyText(self: *Findings, value: *const ast.Expr) bool {
        const literal = unparenLocal(value);
        return literal.kind == .string and std.mem.eql(u8, self.source.slice(literal.span), "\"\"");
    }

    /// Bindings that turn a missing text into `""` wait here for a test
    /// among the later statements of their block.
    fn emptyFallbacks(self: *Findings, stmts: []const *const ast.Stmt) !void {
        for (stmts, 0..) |stmt, i| {
            if (stmt.kind != .let or i + 1 == stmts.len) continue;
            const b = stmt.kind.let;
            const name = b.name orelse continue;
            if (b.fields != null or b.pipeline_input) continue;
            const value = unparenLocal(b.value);
            if (value.kind != .binary or value.kind.binary.op != .fallback or !self.isEmptyText(value.kind.binary.rhs)) continue;
            const lhs = unparenLocal(value.kind.binary.lhs);
            const table = self.analysis.facts.table;
            const ty = self.analysis.facts.types[lhs.id];
            if (ty == .poison) continue;
            const pattern = switch (table.desc(ty)) {
                .optional => |inner| if (inner == .str) name else continue,
                .result => |ok| if (ok == .str) try std.fmt.allocPrint(self.arena, "Ok({s})", .{name}) else continue,
                else => continue,
            };
            const source = self.source.slice(lhs.span);
            try self.sentinels.append(self.arena, .{
                .name = name,
                .later = .{ .start = stmts[i + 1].span.start, .end = stmts[stmts.len - 1].span.end },
                .literal = unparenLocal(value.kind.binary.rhs).span,
                .binding = try std.fmt.allocPrint(self.arena, "if let {s} = {s}", .{ pattern, if (std.mem.indexOfScalar(u8, source, '\n') == null) source else "..." }),
            });
        }
    }

    fn emptySentinel(self: *Findings, value: *const ast.Expr) !void {
        const tested = unparenLocal(switch (value.kind) {
            .binary => |binary| if (binary.op != .eq and binary.op != .ne)
                return
            else if (self.isEmptyText(binary.rhs))
                binary.lhs
            else if (self.isEmptyText(binary.lhs))
                binary.rhs
            else
                return,
            .method => |method| if (std.mem.eql(u8, method.name, "is_empty") and method.args.len == 0 and method.named.len == 0) method.receiver else return,
            else => return,
        });
        if (tested.kind != .name) return;
        var kept: usize = 0;
        for (self.sentinels.items) |candidate| {
            if (!std.mem.eql(u8, candidate.name, tested.kind.name) or value.span.start < candidate.later.start or value.span.end > candidate.later.end) {
                self.sentinels.items[kept] = candidate;
                kept += 1;
                continue;
            }
            try self.diagnostics.append(self.arena, .{
                .severity = .note,
                .code = "lint.empty-sentinel",
                .message = try std.fmt.allocPrint(self.arena, "`{s}` is `\"\"` both when there is no value and when the value is empty", .{candidate.name}),
                .span = candidate.literal,
                .label = "a missing value becomes the empty string here",
                .secondary = try self.arena.dupe(zxsh.diag.Secondary, &.{.{
                    .span = value.span,
                    .label = try std.fmt.allocPrint(self.arena, "and is tested here; `{s} {{ ... }}` keeps the missing case apart", .{candidate.binding}),
                }}),
                .note = "not rewritten: the value may itself be `\"\"`, and an optional binding would then take the present branch",
                .primary_marker = '-',
            });
        }
        self.sentinels.shrinkRetainingCapacity(kept);
    }

    fn redundantFallback(self: *Findings, value: *const ast.Expr, lhs: *const ast.Expr, rhs: *const ast.Expr, parent: ?*const ast.Expr) !void {
        if (!self.analysis.facts.proven_optional_receivers.contains(lhs.id)) return;
        // Rust doesn't record the proof in the text of a `print`.
        if (self.printed_text == .text) return;
        const fallback = unparenLocal(rhs);
        if (fallback.kind == .regex or !self.inertLiteral(fallback) or !self.literalFits(fallback, self.analysis.facts.types[lhs.id], false)) return;
        const span = if (parent != null and parent.?.kind == .paren) parent.?.span else value.span;
        if (fmt.containsComment(self.source.slice(span))) return;
        const edit = Edit{ .span = span, .replacement = self.source.slice(lhs.span) };
        try self.add("lint.redundant-optional-fallback", "this Optional receiver is proved present", "the fallback cannot be reached", value.span, edit);
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "use the proved present value -> {s}", .{edit.replacement});
    }

    fn blockString(self: *Findings, value: *const ast.Expr) !void {
        var combined: std.ArrayList(u8) = .empty;
        var leaves: usize = 0;
        var stack: std.ArrayList(*const ast.Expr) = .empty;
        try stack.append(self.arena, value);
        while (stack.pop()) |expr| {
            const core = unparenLocal(expr);
            if (core.kind == .binary and core.kind.binary.op == .add) {
                try stack.append(self.arena, core.kind.binary.rhs);
                try stack.append(self.arena, core.kind.binary.lhs);
                continue;
            }
            if (core.kind != .string) return;
            leaves += 1;
            try combined.appendSlice(self.arena, core.kind.string);
        }
        const text = combined.items;
        if (leaves < 2 or std.mem.indexOfScalar(u8, text, '\n') == null or std.mem.indexOfScalar(u8, text, '\r') != null) return;
        // Blanks at the end of a line would be invisible in a block string.
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |line| if (std.mem.endsWith(u8, line, " ") or std.mem.endsWith(u8, line, "\t")) return;
        for (self.diagnostics.items) |other| {
            if (std.mem.eql(u8, other.code, "lint.prefer-block-string") and other.span.start <= value.span.start and value.span.end <= other.span.end) return;
        }
        const span = self.groupedSpan(value.span);
        const rest = self.source.text[span.end..];
        const suffix = rest[0 .. std.mem.indexOfAny(u8, rest, "\r\n") orelse rest.len];
        const alone = !fmt.containsComment(self.source.slice(span)) and std.mem.trim(u8, suffix, " \t").len == 0;
        try self.add("lint.prefer-block-string", "constant multiline concatenation can use a block string", "all pieces are literal text in source order", value.span, null);
        const finding = &self.diagnostics.items[self.diagnostics.items.len - 1];
        if (!alone) {
            finding.note = "comments, trailing code, and expression consumers need a manual rewrite";
            return;
        }
        const line_start = if (std.mem.lastIndexOfAny(u8, self.source.text[0..span.start], "\r\n")) |at| at + 1 else 0;
        const prefix = self.source.text[line_start..span.start];
        const base = prefix[0 .. prefix.len - std.mem.trimStart(u8, prefix, " \t").len];
        var replacement: std.Io.Writer.Allocating = .init(self.arena);
        const writer = &replacement.writer;
        try writer.writeAll("\"\"\"\n");
        lines.reset();
        while (lines.next()) |line| {
            // A line of spaces would be a trailing blank.
            if (line.len != 0) try writer.print("{s}  ", .{base});
            for (line) |byte| switch (byte) {
                '\\', '"', '$' => try writer.print("\\{c}", .{byte}),
                0 => try writer.writeAll("\\0"),
                else => try writer.writeByte(byte),
            };
            try writer.writeByte('\n');
        }
        try writer.print("{s}  \"\"\"", .{base});
        finding.fix_edit = .{ .span = span, .replacement = replacement.written() };
        finding.help = try std.fmt.allocPrint(self.arena, "preserve the exact decoded text -> {s}", .{replacement.written()});
    }

    /// The span with the parentheses that only group it.
    fn groupedSpan(self: *const Findings, inner: Span) Span {
        const text = self.source.text;
        var span = inner;
        while (true) {
            const before = std.mem.trimEnd(u8, text[0..span.start], " \t\r\n");
            const after = std.mem.indexOfNonePos(u8, text, span.end, " \t\r\n") orelse return span;
            if (before.len == 0 or before[before.len - 1] != '(' or text[after] != ')') return span;
            const callee = std.mem.trimEnd(u8, before[0 .. before.len - 1], " \t\r\n");
            if (callee.len != 0) switch (callee[callee.len - 1]) {
                'a'...'z', 'A'...'Z', '0'...'9', '_', ')', ']', '}', '?', '"' => return span,
                else => {},
            };
            span = .{ .start = @intCast(before.len - 1), .end = @intCast(after + 1) };
        }
    }

    fn containsCall(self: *Findings, expr: *const ast.Expr) bool {
        return self.anyExpr(expr, isCall);
    }

    fn isCall(_: *Findings, expr: *const ast.Expr) bool {
        return switch (expr.kind) {
            .call, .method, .run_capture, .spawn => true,
            else => false,
        };
    }

    /// `key in map`, which Rust's comparison of a checked body has no place for
    /// once the effect clause is gone.
    fn asksMap(self: *Findings, expr: *const ast.Expr) bool {
        if (expr.kind != .binary or !expr.kind.binary.op.isMembership()) return false;
        return self.analysis.facts.table.desc(self.analysis.facts.types[expr.kind.binary.rhs.id]) == .map;
    }

    /// Whether `test_expr` holds for an expression anywhere in `value`.
    fn anyExpr(self: *Findings, value: anytype, comptime test_expr: fn (*Findings, *const ast.Expr) bool) bool {
        const T = @TypeOf(value);
        switch (@typeInfo(T)) {
            .pointer => |pointer| switch (pointer.size) {
                .one => {
                    if (T == *ast.Expr or T == *const ast.Expr) return test_expr(self, value) or self.anyExpr(value.kind, test_expr);
                    return self.anyExpr(value.*, test_expr);
                },
                .slice => if (pointer.child != u8) {
                    for (value) |child| if (self.anyExpr(child, test_expr)) return true;
                },
                else => return false,
            },
            .optional => if (value) |child| return self.anyExpr(child, test_expr),
            .@"struct" => |structure| {
                inline for (structure.field_names) |field| if (self.anyExpr(@field(value, field), test_expr)) return true;
            },
            .@"union" => |info| if (info.tag_type != null) switch (value) {
                inline else => |child| return self.anyExpr(child, test_expr),
            },
            else => {},
        }
        return false;
    }

    const StreamMigration = struct { call_expr: *const ast.Expr, container: *const ast.Expr, item: *const ast.Expr };

    fn markStatementCall(self: *Findings, expression: *const ast.Expr, whole: bool) !void {
        const inner = switch (expression.kind) {
            .@"try" => |value| value,
            .unary => |unary| if (unary.op == .not) unary.operand else expression,
            else => expression,
        };
        if (inner.kind != .method and inner.kind != .call) return;
        try self.statement_calls.put(self.arena, inner.id, expression.span);
        if (whole) try self.whole_statement_calls.put(self.arena, inner.id, expression.span);
    }

    fn migrationArgumentsOptional(self: *Findings, args: []const *const ast.Expr, named: []const ast.NamedArg, params: []const []const u8, out: []?*const ast.Expr) bool {
        _ = self;
        for (out) |*slot| slot.* = null;
        var pi: usize = 0;
        var ni: usize = 0;
        var position: usize = 0;
        while (pi < args.len or ni < named.len) : (position += 1) {
            const use_named = ni < named.len and (pi == args.len or named[ni].span.start < args[pi].span.start);
            if (!use_named) {
                if (position >= out.len or out[position] != null) return false;
                out[position] = args[pi];
                pi += 1;
            } else {
                const argument = named[ni];
                ni += 1;
                const target = for (params, 0..) |param, index| {
                    if (std.mem.eql(u8, argument.name, param)) break index;
                } else return false;
                if (target >= out.len or out[target] != null) return false;
                out[target] = argument.value;
            }
        }
        return true;
    }

    fn migrationArguments(self: *Findings, args: []const *const ast.Expr, named: []const ast.NamedArg, params: []const []const u8, out: []?*const ast.Expr) bool {
        if (!self.migrationArgumentsOptional(args, named, params, out)) return false;
        for (out) |slot| if (slot == null) return false;
        return true;
    }

    fn migrationLiteral(_: *Findings, expr: *const ast.Expr) bool {
        return switch (expr.kind) {
            .null, .boolean, .int, .uint, .float, .duration, .string, .bytes, .path => true,
            else => false,
        };
    }

    fn migrationInert(self: *Findings, expr: *const ast.Expr) bool {
        return self.migrationLiteral(expr) or expr.kind == .name;
    }

    fn migrationReorderSafe(self: *Findings, left: *const ast.Expr, right: *const ast.Expr) bool {
        return self.migrationLiteral(left) or self.migrationLiteral(right) or (self.migrationInert(left) and self.migrationInert(right));
    }

    fn membershipTypesSupported(self: *Findings, container: *const ast.Expr, item: *const ast.Expr) bool {
        const facts = &self.analysis.facts;
        const container_ty = facts.types[container.id];
        const item_ty = facts.types[item.id];
        if (item_ty == .any or item_ty == .poison or facts.table.isOpen(item_ty)) return false;
        if (container_ty == .poison or facts.table.isOpen(container_ty)) return false;
        if (container_ty == .str) return item_ty == .str;
        if (container_ty == .bytes) return item_ty == .bytes;
        return switch (facts.table.desc(container_ty)) {
            .list, .nonempty => |element| facts.table.assignable(item_ty, element),
            .map => |map| facts.table.assignable(item_ty, map.key),
            .set => |element| facts.table.assignable(item_ty, element),
            .record => item_ty == .str,
            else => false,
        };
    }

    fn isImplicitItem(self: *Findings, expr: *const ast.Expr) bool {
        return expr.kind == .name and expr.span.end - expr.span.start == 1 and
            expr.span.start < self.source.text.len and self.source.text[expr.span.start] == '.';
    }

    fn expressionText(self: *Findings, expr: *const ast.Expr) []const u8 {
        return self.source.slice(expr.span);
    }

    fn operandText(self: *Findings, expr: *const ast.Expr, op: ast.BinaryOp, is_rhs: bool) ![]const u8 {
        if (self.isImplicitItem(expr)) return "(.)";
        const raw = self.source.slice(expr.span);
        if (expr.kind != .binary) return raw;
        const inner = expr.kind.binary;
        const needs = switch (op) {
            .eq, .ne => inner.op.level() < op.level() or inner.op == .eq or inner.op == .ne,
            .in, .not_in => inner.op.level() < op.level(),
            else => false,
        };
        _ = is_rhs;
        if (!needs) return raw;
        return std.fmt.allocPrint(self.arena, "({s})", .{raw});
    }

    fn membershipReplacementText(self: *Findings, container: *const ast.Expr, item: *const ast.Expr, negated: bool) ![]const u8 {
        const container_text = try self.operandText(container, .in, true);
        const item_text = try self.operandText(item, .in, false);
        return std.fmt.allocPrint(self.arena, "{s} {s} {s}", .{ item_text, if (negated) "not in" else "in", container_text });
    }

    fn membershipParameter(self: *Findings, method: anytype) []const u8 {
        if (std.mem.eql(u8, method.name, "has")) {
            const receiver_ty = self.analysis.facts.types[method.receiver.id];
            return if (self.analysis.facts.table.desc(receiver_ty) == .map) "key" else "field";
        }
        const receiver_ty = self.analysis.facts.types[method.receiver.id];
        const descriptor = self.analysis.facts.table.desc(receiver_ty);
        return if (descriptor == .list or descriptor == .nonempty) "item" else "needle";
    }

    fn preferIn(self: *Findings, expr: *const ast.Expr, method: anytype) !void {
        const migration = self.analysis.facts.membership_migrations.get(expr.id) orelse return;
        var container: *const ast.Expr = undefined;
        var item: *const ast.Expr = undefined;
        switch (migration) {
            .test_contains, .test_not_contains => return,
            .set_has => {
                var arguments: [2]?*const ast.Expr = .{ null, null };
                if (!self.migrationArguments(method.args, method.named, &.{ "set", "item" }, arguments[0..2])) return;
                container = arguments[0].?;
                item = arguments[1].?;
            },
            .method => {
                if (method.receiver.kind == .@"try" and method.receiver.propagation_span != null) {
                    try self.add("lint.prefer-in", "use canonical membership after explicitly handling the Optional or Result", "retain null-safe consumption and operand evaluation order", expr.span, null);
                    return;
                }
                var arguments: [1]?*const ast.Expr = .{null};
                if (!self.migrationArguments(method.args, method.named, &.{self.membershipParameter(method)}, arguments[0..1])) return;
                container = method.receiver;
                item = arguments[0].?;
            },
        }
        const negated_span = self.negated_calls.get(expr.id);
        var edit: ?Edit = null;
        var help: ?[]const u8 = null;
        if (self.stream_fixes.get(expr.id)) |fix| {
            edit = .{ .span = fix.span, .replacement = fix.replacement };
            help = try std.fmt.allocPrint(self.arena, "preserve the stream predicate callback -> {s}", .{fix.replacement});
        } else if (self.bare_word != expr and self.membershipTypesSupported(container, item)) {
            if (self.migrationReorderSafe(container, item)) {
                const replacement = try self.membershipReplacementText(container, item, negated_span != null);
                edit = .{ .span = negated_span orelse expr.span, .replacement = replacement };
                help = try std.fmt.allocPrint(self.arena, "rewrite membership -> {s}", .{replacement});
            } else if (self.whole_statement_calls.get(expr.id)) |statement_span| {
                const container_name = try self.migrationTemporaryName("container", expr.span.start);
                const item_name = try self.migrationTemporaryName("item", expr.span.start);
                const container_text = try self.operandText(container, .in, true);
                const item_text = try self.operandText(item, .in, false);
                const replacement = try std.fmt.allocPrint(self.arena, "{{ let {s} = ({s}); let {s} = ({s}); {s} {s} {s} }}", .{
                    container_name,
                    container_text,
                    item_name,
                    item_text,
                    item_name,
                    if (negated_span != null) "not in" else "in",
                    container_name,
                });
                edit = .{ .span = statement_span, .replacement = replacement };
                help = try std.fmt.allocPrint(self.arena, "preserve operand order with local bindings -> {s}", .{replacement});
            }
        }
        try self.add("lint.prefer-in", "use canonical membership syntax", "use `in` or `not in`; bind operands in their original order if necessary", expr.span, edit);
        if (help) |text| self.diagnostics.items[self.diagnostics.items.len - 1].help = text;
    }

    fn migrationTemporaryName(self: *Findings, role: []const u8, start: u32) ![]const u8 {
        var suffix: u32 = start;
        while (true) : (suffix += 1) {
            const name = try std.fmt.allocPrint(self.arena, "membership_{s}_{d}", .{ role, suffix });
            if (std.mem.indexOf(u8, self.source.text, name) == null) return name;
        }
    }

    fn streamMigrationCall(self: *Findings, expr: *const ast.Expr) ?StreamMigration {
        if (expr.kind != .method) return null;
        const method = expr.kind.method;
        const migration = self.analysis.facts.membership_migrations.get(expr.id) orelse return null;
        var arguments: [2]?*const ast.Expr = .{ null, null };
        var container: *const ast.Expr = undefined;
        var item: *const ast.Expr = undefined;
        switch (migration) {
            .method => {
                if (!self.migrationArguments(method.args, method.named, &.{self.membershipParameter(method)}, arguments[0..1])) return null;
                container = method.receiver;
                item = arguments[0].?;
            },
            .set_has => {
                if (!self.migrationArguments(method.args, method.named, &.{ "set", "item" }, arguments[0..2])) return null;
                container = arguments[0].?;
                item = arguments[1].?;
            },
            .test_contains, .test_not_contains => return null,
        }
        if (!self.membershipTypesSupported(container, item)) return null;
        return .{ .call_expr = expr, .container = container, .item = item };
    }

    fn collectStreamMigrationEdits(self: *Findings, expr: *const ast.Expr, edits: *std.ArrayList(Edit), keys: *std.ArrayList(u32)) error{OutOfMemory}!void {
        if (expr.kind == .unary and expr.kind.unary.op == .not) {
            if (self.streamMigrationCall(expr.kind.unary.operand)) |migration| {
                const replacement = try self.membershipReplacementText(migration.container, migration.item, true);
                try edits.append(self.arena, .{ .span = expr.span, .replacement = replacement });
                try keys.append(self.arena, migration.call_expr.id);
                return;
            }
        }
        if (self.streamMigrationCall(expr)) |migration| {
            const replacement = try self.membershipReplacementText(migration.container, migration.item, false);
            try edits.append(self.arena, .{ .span = expr.span, .replacement = replacement });
            try keys.append(self.arena, migration.call_expr.id);
            return;
        }
        const Walker = struct {
            fn walk(findings: *Findings, value: anytype, out: *std.ArrayList(Edit), out_keys: *std.ArrayList(u32)) error{OutOfMemory}!void {
                const T = @TypeOf(value);
                switch (@typeInfo(T)) {
                    .pointer => |pointer| switch (pointer.size) {
                        .one => {
                            if (T == *ast.Expr or T == *const ast.Expr) {
                                try findings.collectStreamMigrationEdits(value, out, out_keys);
                            } else try walk(findings, value.*, out, out_keys);
                        },
                        .slice => if (pointer.child != u8) {
                            for (value) |child| try walk(findings, child, out, out_keys);
                        },
                        else => {},
                    },
                    .optional => if (value) |child| try walk(findings, child, out, out_keys),
                    .@"struct" => |structure| inline for (structure.field_names) |field| try walk(findings, @field(value, field), out, out_keys),
                    .@"union" => |info| if (info.tag_type != null) switch (value) {
                        inline else => |child| try walk(findings, child, out, out_keys),
                    },
                    else => {},
                }
            }
        };
        try Walker.walk(self, expr.kind, edits, keys);
    }

    fn prepareStreamPredicate(self: *Findings, expr: *const ast.Expr, pipeline: anytype) !void {
        _ = expr;
        if (pipeline.stage != .where or pipeline.named_callback != null) return;
        if (pipeline.body.parameters.len != 0 or pipeline.body.stmts.len != 1) return;
        const predicate_stmt = pipeline.body.stmts[0];
        if (predicate_stmt.kind != .expr) return;
        const explicit = pipeline.binding_span.start >= pipeline.body.span.start and pipeline.binding_span.end <= pipeline.body.span.end;
        if (explicit) return;
        const predicate = predicate_stmt.kind.expr;
        var edits: std.ArrayList(Edit) = .empty;
        var keys: std.ArrayList(u32) = .empty;
        try self.collectStreamMigrationEdits(predicate, &edits, &keys);
        if (edits.items.len == 0) return;
        std.mem.sort(Edit, edits.items, {}, struct {
            fn lessThan(_: void, left: Edit, right: Edit) bool {
                return left.span.start < right.span.start;
            }
        }.lessThan);
        var text: std.ArrayList(u8) = .empty;
        var cursor = predicate.span.start;
        for (edits.items) |edit| {
            if (edit.span.start < cursor or edit.span.end > predicate.span.end) return;
            try text.appendSlice(self.arena, self.source.text[cursor..edit.span.start]);
            try text.appendSlice(self.arena, edit.replacement);
            cursor = edit.span.end;
        }
        try text.appendSlice(self.arena, self.source.text[cursor..predicate.span.end]);
        const replacement = try std.fmt.allocPrint(self.arena, "{{ {s} }}", .{text.items});
        const body_braced = pipeline.body.span.start < self.source.text.len and self.source.text[pipeline.body.span.start] == '{';
        const fix_span = if (body_braced) pipeline.body.span else predicate.span;
        for (keys.items) |key| try self.stream_fixes.put(self.arena, key, .{ .span = fix_span, .replacement = replacement });
    }

    fn assertionHelperForMethod(self: *Findings, expr: *const ast.Expr, method: anytype) !void {
        const builtin = self.analysis.facts.builtins[expr.id];
        if (builtin == .test_ok) return self.lintAssertionHelper(expr, method, false, "ok");
        if (builtin == .test_eq) return self.lintAssertionHelper(expr, method, false, "eq");
        if (builtin == .test_ne) return self.lintAssertionHelper(expr, method, false, "ne");
        const migration = self.analysis.facts.membership_migrations.get(expr.id) orelse return;
        switch (migration) {
            .test_contains => return self.lintAssertionHelper(expr, method, true, "contains"),
            .test_not_contains => return self.lintAssertionHelper(expr, method, true, "not_contains"),
            else => {},
        }
    }

    fn assertionPredicate(self: *Findings, name: []const u8, first: *const ast.Expr, second: ?*const ast.Expr) ![]const u8 {
        if (std.mem.eql(u8, name, "ok")) return self.expressionText(first);
        if (std.mem.eql(u8, name, "eq") or std.mem.eql(u8, name, "ne")) {
            const op: ast.BinaryOp = if (std.mem.eql(u8, name, "eq")) .eq else .ne;
            const left = try self.operandText(first, op, false);
            const right = try self.operandText(second.?, op, true);
            return std.fmt.allocPrint(self.arena, "{s} {s} {s}", .{ left, ast.BinaryOp.text(op), right });
        }
        const op: ast.BinaryOp = if (std.mem.eql(u8, name, "not_contains")) .not_in else .in;
        const item = try self.operandText(second.?, op, false);
        const container = try self.operandText(first, op, true);
        return std.fmt.allocPrint(self.arena, "{s} {s} {s}", .{ item, ast.BinaryOp.text(op), container });
    }

    fn assertStatementText(self: *Findings, predicate: []const u8, fix_span: Span) ![]const u8 {
        var end: usize = fix_span.end;
        while (end < self.source.text.len and (self.source.text[end] == ' ' or self.source.text[end] == '\t')) end += 1;
        const comma_terminated = end < self.source.text.len and self.source.text[end] == ',';
        return if (comma_terminated)
            std.fmt.allocPrint(self.arena, "{{ assert {s} }}", .{predicate})
        else
            std.fmt.allocPrint(self.arena, "assert {s}", .{predicate});
    }

    fn lintAssertionHelper(self: *Findings, expr: *const ast.Expr, method: anytype, membership: bool, name: []const u8) !void {
        const params: []const []const u8 = if (std.mem.eql(u8, name, "ok"))
            &.{ "condition", "message" }
        else if (std.mem.eql(u8, name, "eq") or std.mem.eql(u8, name, "ne"))
            &.{ "left", "right", "message" }
        else
            &.{ "haystack", "needle", "message" };
        var arguments: [3]?*const ast.Expr = .{ null, null, null };
        if (!self.migrationArgumentsOptional(method.args, method.named, params, arguments[0..params.len])) return;
        const required: usize = if (std.mem.eql(u8, name, "ok")) 1 else 2;
        for (arguments[0..required]) |slot| if (slot == null) return;
        const custom_message: ?*const ast.Expr = if (params.len > required) arguments[required] else null;
        const bare_span = self.statement_calls.get(expr.id);
        if (!membership and (bare_span == null or custom_message != null)) return;
        const first = arguments[0].?;
        const second: ?*const ast.Expr = if (required == 2) arguments[1] else null;
        const facts = &self.analysis.facts;
        const supported = if (membership)
            self.membershipTypesSupported(first, second.?)
        else if (std.mem.eql(u8, name, "ok"))
            facts.types[first.id] == .bool
        else blk: {
            const left = facts.types[first.id];
            const right = facts.types[second.?.id];
            if (left == .any or left == .poison or right == .any or right == .poison) break :blk false;
            if (facts.table.isOpen(left) or facts.table.isOpen(right)) break :blk false;
            break :blk facts.table.assignable(right, left);
        };
        var source_order: std.ArrayList(*const ast.Expr) = .empty;
        var pi: usize = 0;
        var ni: usize = 0;
        while (pi < method.args.len or ni < method.named.len) {
            const use_named = ni < method.named.len and (pi == method.args.len or method.named[ni].span.start < method.args[pi].span.start);
            if (use_named) {
                try source_order.append(self.arena, method.named[ni].value);
                ni += 1;
            } else {
                try source_order.append(self.arena, method.args[pi]);
                pi += 1;
            }
        }
        var expected_order: std.ArrayList(*const ast.Expr) = .empty;
        for (arguments[0..params.len]) |slot| if (slot) |value| try expected_order.append(self.arena, value);
        var named_order_safe = source_order.items.len == expected_order.items.len;
        if (named_order_safe) {
            for (source_order.items, expected_order.items) |actual, expected| {
                if (actual != expected) {
                    named_order_safe = false;
                    break;
                }
            }
        }
        if (!named_order_safe) {
            named_order_safe = true;
            for (source_order.items) |argument| {
                if (!self.migrationInert(argument)) {
                    named_order_safe = false;
                    break;
                }
            }
        }
        var edit: ?Edit = null;
        var help: ?[]const u8 = null;
        if (supported and named_order_safe and (!membership or self.migrationReorderSafe(first, second.?))) {
            const predicate = try self.assertionPredicate(name, first, second);
            if (custom_message) |message| {
                const message_text = self.expressionText(message);
                const replacement = try std.fmt.allocPrint(self.arena, "test.ok({s}, message: {s})", .{ predicate, message_text });
                edit = .{ .span = expr.span, .replacement = replacement };
                help = try std.fmt.allocPrint(self.arena, "rewrite assertion -> {s}", .{replacement});
            } else if (bare_span) |bare| {
                const replacement = try self.assertStatementText(predicate, bare);
                edit = .{ .span = bare, .replacement = replacement };
                help = try std.fmt.allocPrint(self.arena, "rewrite assertion -> {s}", .{replacement});
            } else {
                const replacement = try std.fmt.allocPrint(self.arena, "test.ok({s})", .{predicate});
                edit = .{ .span = expr.span, .replacement = replacement };
                help = try std.fmt.allocPrint(self.arena, "rewrite assertion -> {s}", .{replacement});
            }
        }
        if (edit == null and supported) {
            if (self.whole_statement_calls.get(expr.id)) |statement_span| {
                var names: std.AutoHashMapUnmanaged(u32, []const u8) = .empty;
                var bindings: std.ArrayList(u8) = .empty;
                for (source_order.items, 0..) |argument, index| {
                    const text = self.expressionText(argument);
                    const role = try std.fmt.allocPrint(self.arena, "argument_{d}", .{index});
                    const binding = try self.migrationTemporaryName(role, expr.span.start);
                    try bindings.appendSlice(self.arena, try std.fmt.allocPrint(self.arena, "let {s} = ({s}); ", .{ binding, text }));
                    try names.put(self.arena, argument.id, binding);
                }
                const first_name = names.get(first.id).?;
                const second_name: ?[]const u8 = if (second) |value| names.get(value.id).? else null;
                var predicate: []const u8 = undefined;
                if (std.mem.eql(u8, name, "ok")) {
                    predicate = first_name;
                } else if (std.mem.eql(u8, name, "eq") or std.mem.eql(u8, name, "ne")) {
                    predicate = try std.fmt.allocPrint(self.arena, "{s} {s} {s}", .{ first_name, if (std.mem.eql(u8, name, "eq")) "==" else "!=", second_name.? });
                } else {
                    predicate = try std.fmt.allocPrint(self.arena, "{s} {s} {s}", .{ second_name.?, if (std.mem.eql(u8, name, "not_contains")) "not in" else "in", first_name });
                }
                var assertion: []const u8 = undefined;
                if (custom_message) |message| {
                    const same = statement_span.start == expr.span.start and statement_span.end == expr.span.end;
                    assertion = try std.fmt.allocPrint(self.arena, "test.ok({s}, message: {s}){s}", .{ predicate, names.get(message.id).?, if (same) "" else "?" });
                } else {
                    assertion = try std.fmt.allocPrint(self.arena, "assert {s}", .{predicate});
                }
                try bindings.appendSlice(self.arena, assertion);
                const replacement = try std.fmt.allocPrint(self.arena, "{{ {s} }}", .{bindings.items});
                edit = .{ .span = statement_span, .replacement = replacement };
                help = try std.fmt.allocPrint(self.arena, "preserve argument order with local bindings -> {s}", .{replacement});
            }
        }
        const label = "preserve custom messages, consumed Results, and argument evaluation order";
        if (membership) {
            try self.add("lint.prefer-in", "use canonical membership syntax", label, expr.span, edit);
        } else {
            try self.add("lint.core-assert", "use an `assert` statement", label, expr.span, edit);
        }
        if (help) |text| self.diagnostics.items[self.diagnostics.items.len - 1].help = text;
    }

    fn scalarAssertionComparable(ty: Type) bool {
        return switch (ty) {
            .bool, .int, .float, .duration, .str, .bytes, .path => true,
            else => false,
        };
    }

    fn coreAssertStatement(self: *Findings, expression: *const ast.Expr) !void {
        const call: *const ast.Expr = switch (expression.kind) {
            .@"try" => |inner| inner,
            .method, .call => expression,
            else => return,
        };
        if (call.kind != .method) return;
        const method = call.kind.method;
        if (method.receiver.kind != .name or !std.mem.eql(u8, method.receiver.kind.name, "test")) return;
        const builtin = self.analysis.facts.builtins[call.id];
        const name: []const u8 = switch (builtin) {
            .test_ok => "ok",
            .test_eq => "eq",
            .test_ne => "ne",
            else => return,
        };
        const arity: usize = if (std.mem.eql(u8, name, "ok")) 2 else 3;
        var values: [3]?*const ast.Expr = .{ null, null, null };
        var pi: usize = 0;
        var ni: usize = 0;
        var position: usize = 0;
        while (pi < method.args.len or ni < method.named.len) : (position += 1) {
            const use_named = ni < method.named.len and (pi == method.args.len or method.named[ni].span.start < method.args[pi].span.start);
            if (!use_named) {
                if (position >= arity or values[position] != null) return;
                values[position] = method.args[pi];
                pi += 1;
            } else {
                const argument = method.named[ni];
                ni += 1;
                if (position + 1 != arity or !std.mem.eql(u8, argument.name, "message")) return;
                if (values[position] != null) return;
                values[position] = argument.value;
            }
        }
        if (position != arity) return;
        const call_ty = self.analysis.facts.types[call.id];
        const result_unit = switch (self.analysis.facts.table.desc(call_ty)) {
            .result => |item| item == .unit,
            .typed_result => |pair| pair.item == .unit,
            else => false,
        };
        if (!result_unit) return;
        const facts = &self.analysis.facts;
        var condition: []const u8 = undefined;
        if (std.mem.eql(u8, name, "ok")) {
            const value = values[0].?;
            if (facts.types[value.id] != .bool) return;
            condition = self.expressionText(value);
        } else {
            const left = values[0].?;
            const right = values[1].?;
            const left_ty = facts.types[left.id];
            const right_ty = facts.types[right.id];
            if (left_ty != right_ty or !scalarAssertionComparable(left_ty)) return;
            const op: ast.BinaryOp = if (std.mem.eql(u8, name, "eq")) .eq else .ne;
            const left_text = try self.operandText(left, op, false);
            const right_text = try self.operandText(right, op, true);
            condition = try std.fmt.allocPrint(self.arena, "{s} {s} {s}", .{ left_text, ast.BinaryOp.text(op), right_text });
        }
        const message = values[arity - 1].?;
        if (facts.types[message.id] != .str) return;
        var diagnostic: zxsh.diag.Diagnostic = .{
            .severity = .warn,
            .code = "lint.core-assert",
            .message = "use a core assertion for statement assertion context",
            .label = "assert condition, message",
            .span = expression.span,
            .primary_marker = '^',
        };
        if (message.kind == .string and std.mem.indexOfScalar(u8, self.source.slice(expression.span), '#') == null) {
            const replacement = try std.fmt.allocPrint(self.arena, "assert {s}, {s}", .{ condition, self.source.slice(message.span) });
            diagnostic.fix_edit = .{ .span = expression.span, .replacement = replacement };
            diagnostic.help = try std.fmt.allocPrint(self.arena, "use failure-only assertion context -> {s}", .{replacement});
            try self.diagnostics.append(self.arena, diagnostic);
        } else {
            diagnostic.fix_edit = null;
            diagnostic.note = "the existing message runs eagerly; retain this call or bind operands and then the message in their original order before asserting";
            try self.diagnostics.append(self.arena, diagnostic);
        }
    }

    const Replacement = struct { label_span: Span, replacement: []const u8, ok: Type = .poison };

    fn redundantRequireTry(self: *Findings, outer: *const ast.Expr, inner: *const ast.Expr) !void {
        const core = unparenLocal(inner);
        if (core.kind != .method or !std.mem.eql(u8, core.kind.method.name, "require")) return;
        const replacement = try self.requireReplacement(core, true) orelse return;
        try self.pushRedundantRequire(outer.span, replacement.label_span, replacement.replacement);
    }

    fn resultReturnOk(self: *Findings) ?Type {
        const index = self.function orelse return null;
        const facts = &self.analysis.facts;
        const ret = facts.funcs[index].decl.ret orelse return null;
        if (ret.module != null or ret.optional or ret.args.len == 0 or !std.mem.eql(u8, ret.name, "Result")) return null;
        if (!builtinTypeExpr(ret.args[0])) return null;
        const desc = facts.table.desc(facts.funcs[index].ret);
        const ok = switch (desc) {
            .result => |item| item,
            .typed_result => |pair| pair.item,
            else => return null,
        };
        if (ok == .any or ok == .poison or facts.table.isOpen(ok)) return null;
        return ok;
    }

    fn resultReturnIsPath(self: *Findings) bool {
        const index = self.function orelse return false;
        const ret = self.analysis.facts.funcs[index].decl.ret orelse return false;
        if (ret.module != null or ret.optional or ret.args.len == 0 or !std.mem.eql(u8, ret.name, "Result")) return false;
        const ok = ret.args[0];
        return ok.module == null and !ok.optional and ok.args.len == 0 and std.mem.eql(u8, ok.name, "Path");
    }

    fn matchesReturnOk(self: *Findings, actual: Type, expected: Type) bool {
        if (actual == expected) return true;
        if ((actual == .int and expected == .uint) or (actual == .uint and expected == .int)) return true;
        return self.analysis.facts.table.assignable(actual, expected);
    }

    fn resultRedundantRequire(self: *Findings, expr: *const ast.Expr) !void {
        const expected = self.resultReturnOk() orelse return;
        const replacement = try self.requireReplacement(expr, false) orelse return;
        if (!self.matchesReturnOk(replacement.ok, expected)) return;
        try self.pushRedundantRequire(expr.span, replacement.label_span, replacement.replacement);
    }

    fn requireReplacement(self: *Findings, expr: *const ast.Expr, from_try: bool) !?Replacement {
        const core = unparenLocal(expr);
        if (core.kind != .method) return null;
        const method = core.kind.method;
        if (!std.mem.eql(u8, method.name, "require") or method.named.len != 0) return null;
        const facts = &self.analysis.facts;
        const expr_ty = facts.types[core.id];
        if (expr_ty == .poison or facts.table.isOpen(expr_ty)) return null;
        const ok: Type = if (from_try) blk: {
            if (facts.builtins[core.id] != .any_require) return null;
            break :blk expr_ty;
        } else switch (facts.table.desc(expr_ty)) {
            .result => |item| item,
            .typed_result => |pair| pair.item,
            else => return null,
        };
        if (ok == .poison or facts.table.isOpen(ok)) return null;
        const value = method.receiver;
        const value_ty = facts.types[value.id];
        if (value_ty == .poison or facts.table.isOpen(value_ty)) return null;
        if (typeContainsAny(facts.table, value_ty, 0)) return null;
        // The filter of a comprehension doesn't narrow its item.
        if (value.kind == .name) for (self.filtered_items.items) |name| if (std.mem.eql(u8, name, value.kind.name)) return null;
        switch (facts.table.desc(value_ty)) {
            .record => |fields| if (fields.len == 0) return null,
            else => {},
        }
        if (dynamicRequireBoundary(value)) return null;
        if (value_ty != ok or typeHasUnsignedConstraint(facts.table, ok, 0)) return null;
        if (value.span.end > core.span.end or std.mem.indexOfScalar(u8, self.source.text[value.span.end..core.span.end], '#') != null) return null;
        return .{ .label_span = value.span, .replacement = self.source.slice(value.span), .ok = ok };
    }

    fn pushRedundantRequire(self: *Findings, span: Span, label_span: Span, replacement: []const u8) !void {
        try self.add("lint.redundant-require", "redundant schema require", "this expression already has the required type", label_span, .{ .span = span, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "use the already-typed value -> {s}", .{replacement});
    }

    fn pathExpressionHasUtf8Bytes(self: *Findings, expr: *const ast.Expr) bool {
        return switch (expr.kind) {
            .path => true,
            .fpath => |parts| self.textPathInterpolationPreservesBytes(parts),
            else => false,
        };
    }

    fn textPathInterpolationPreservesBytes(self: *Findings, parts: []const ast.FPart) bool {
        for (parts) |part| switch (part) {
            .text, .pad => {},
            .expr => |inner| {
                const ty = self.analysis.facts.types[inner.id];
                const safe = ty == .str or ty == .bool or ty == .int or ty == .float or ty == .duration or ty == .bytes or
                    (ty == .path and self.pathExpressionHasUtf8Bytes(inner));
                if (!safe) return false;
            },
            .dollar_name => return false,
        };
        return true;
    }

    fn pathDisplayArgReplacement(self: *Findings, arg: *const ast.Expr) !?Replacement {
        if (arg.kind != .method) return null;
        const method = arg.kind.method;
        if (!std.mem.eql(u8, method.name, "display") or method.args.len != 0 or method.named.len != 0) return null;
        const base = method.receiver;
        if (self.analysis.facts.types[base.id] != .path or !self.pathExpressionHasUtf8Bytes(base)) return null;
        return .{ .label_span = arg.span, .replacement = self.source.slice(base.span) };
    }

    fn pathLiteralArgReplacement(self: *Findings, arg: *const ast.Expr) !?Replacement {
        switch (arg.kind) {
            .string => return .{ .label_span = arg.span, .replacement = try std.fmt.allocPrint(self.arena, "p{s}", .{self.source.slice(arg.span)}) },
            .fstring => |parts| {
                if (!self.textPathInterpolationPreservesBytes(parts)) return null;
                const text = self.source.slice(arg.span);
                if (!std.mem.startsWith(u8, text, "f\"")) return null;
                return .{ .label_span = arg.span, .replacement = try std.fmt.allocPrint(self.arena, "fp\"{s}", .{text[2..]}) };
            },
            else => return null,
        }
    }

    fn pathParseResultReplacement(self: *Findings, expr: *const ast.Expr) !?Replacement {
        const core = unparenLocal(expr);
        if (core.kind != .method) return null;
        const method = core.kind.method;
        if (!std.mem.eql(u8, method.name, "parse") or method.args.len != 1 or method.named.len != 0) return null;
        if (method.receiver.kind != .name or !std.mem.eql(u8, method.receiver.kind.name, "Path")) return null;
        if (try self.pathDisplayArgReplacement(method.args[0])) |replacement| return replacement;
        return self.pathLiteralArgReplacement(method.args[0]);
    }

    fn pushRedundantPathParse(self: *Findings, span: Span, label_span: Span, replacement: []const u8) !void {
        try self.add("lint.redundant-path-parse", "redundant path display/parse round trip", "this value is already a Path before `.display()`", label_span, .{ .span = span, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "use the original Path value -> {s}", .{replacement});
    }

    fn redundantPathParse(self: *Findings, expr: *const ast.Expr) !void {
        if (self.analysis.facts.types[expr.id] != .path) return;
        const replacement = switch (expr.kind) {
            .@"try" => |inner| try self.pathParseResultReplacement(inner),
            .binary => |binary| if (binary.op == .fallback) try self.pathParseResultReplacement(binary.lhs) else null,
            else => null,
        } orelse return;
        try self.pushRedundantPathParse(expr.span, replacement.label_span, replacement.replacement);
    }

    fn resultPathParseRoundtrip(self: *Findings, expr: *const ast.Expr) !void {
        const desc = self.analysis.facts.table.desc(self.analysis.facts.types[expr.id]);
        const ok = switch (desc) {
            .result => |item| item,
            .typed_result => |pair| pair.item,
            else => return,
        };
        if (ok != .path) return;
        const replacement = try self.pathParseResultReplacement(expr) orelse return;
        try self.pushRedundantPathParse(expr.span, replacement.label_span, replacement.replacement);
    }

    fn tailResultHooks(self: *Findings, body: *const ast.Block) !void {
        if (body.stmts.len == 0) return;
        const last = body.stmts[body.stmts.len - 1];
        if (last.kind != .expr) return;
        const expr = last.kind.expr;
        if (self.resultReturnIsPath()) try self.resultPathParseRoundtrip(expr);
        if (self.resultReturnOk() != null) try self.resultRedundantRequire(expr);
    }

    fn scalarIteration(self: *Findings, stmt: *const ast.Stmt, binding: ast.ForBinding, iterable: *const ast.Expr, body: *const ast.Block) !void {
        const core = unparenLocal(iterable);
        if (core.kind == .method and std.mem.eql(u8, core.kind.method.name, "split")) {
            const method = core.kind.method;
            var empty = false;
            if (method.args.len == 1 and method.named.len == 0) {
                const arg = unparenLocal(method.args[0]);
                empty = arg.kind == .string and arg.kind.string.len == 0;
            } else if (method.args.len == 0 and method.named.len == 1 and std.mem.eql(u8, method.named[0].name, "separator")) {
                const arg = unparenLocal(method.named[0].value);
                empty = arg.kind == .string and arg.kind.string.len == 0;
            }
            if (empty) {
                const recv_ty = self.analysis.facts.types[method.receiver.id];
                if (recv_ty == .str or recv_ty == .bytes) {
                    try self.add("lint.prefer-scalar-iteration", "iterate over Unicode scalars without a split List", "the checked Str source is retained once", core.span, .{ .span = core.span, .replacement = self.source.slice(method.receiver.span) });
                    self.diagnostics.items[self.diagnostics.items.len - 1].help = "iterate over the Str directly";
                    return;
                }
            }
        }
        if (binding != .name) return;
        const elem_name = binding.name;
        if (core.kind != .call or !std.mem.eql(u8, core.kind.call.callee, "range") or core.kind.call.args.len != 1) return;
        const bound = unparenLocal(core.kind.call.args[0]);
        if (bound.kind != .method or !std.mem.eql(u8, bound.kind.method.name, "len") or bound.kind.method.args.len != 0) return;
        const payload = unparenLocal(bound.kind.method.receiver);
        if (payload.kind != .name) return;
        const payload_ty = self.analysis.facts.types[payload.id];
        if (payload_ty != .bytes) return;
        if (body.stmts.len == 0) return;
        const octet_stmt = body.stmts[0];
        if (octet_stmt.kind != .let) return;
        const octet = octet_stmt.kind.let;
        const octet_name = octet.name orelse return;
        const octet_value = unparenLocal(octet.value);
        if (octet_value.kind != .method or !std.mem.eql(u8, octet_value.kind.method.name, "byte_at") or octet_value.kind.method.args.len != 1) return;
        const octet_recv = unparenLocal(octet_value.kind.method.receiver);
        if (octet_recv.kind != .name or !std.mem.eql(u8, octet_recv.kind.name, payload.kind.name)) return;
        const index_arg = unparenLocal(octet_value.kind.method.args[0]);
        if (index_arg.kind != .name or !std.mem.eql(u8, index_arg.kind.name, elem_name)) return;
        var let_end = octet_stmt.span.end;
        while (let_end < self.source.text.len and self.source.text[let_end] != '\n') : (let_end += 1) {
            if (self.source.text[let_end] == '#') return;
        }
        if (let_end < self.source.text.len) let_end += 1;
        const rest = self.source.text[octet_stmt.span.end..stmt.span.end];
        const is_word = struct {
            fn f(c: u8) bool {
                return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_';
            }
        }.f;
        var scan: usize = 0;
        while (scan < rest.len) {
            if (std.mem.startsWith(u8, rest[scan..], elem_name) and (scan == 0 or !is_word(rest[scan - 1])) and (scan + elem_name.len >= rest.len or !is_word(rest[scan + elem_name.len]))) return;
            scan += 1;
        }
        scan = 0;
        const payload_name = self.source.slice(payload.span);
        while (scan < rest.len) {
            if (std.mem.startsWith(u8, rest[scan..], payload_name) and (scan == 0 or !is_word(rest[scan - 1]))) {
                var after = scan + payload_name.len;
                while (after < rest.len and (rest[after] == ' ' or rest[after] == '\t')) after += 1;
                if (after < rest.len and rest[after] == '=' and (after + 1 >= rest.len or rest[after + 1] != '=')) return;
                if (after < rest.len and (rest[after] == '+' or rest[after] == '|' or rest[after] == '&') and after + 1 < rest.len and rest[after + 1] == '=') return;
            }
            scan += 1;
        }
        if (!self.checksAlone()) return;
        const payload_text = self.source.slice(payload.span);
        const header = try std.fmt.allocPrint(self.arena, "for {s} in {s} {{", .{ octet_name, payload_text });
        var replacement: std.ArrayList(u8) = .empty;
        try replacement.appendSlice(self.arena, header);
        try replacement.append(self.arena, '\n');
        try replacement.appendSlice(self.arena, self.source.text[let_end..stmt.span.end]);
        try self.add("lint.prefer-scalar-iteration", "iterate over bytes instead of constructing unused offsets", "the immutable Bytes source covers the exact full range", .{ .start = stmt.span.start, .end = core.span.end }, .{ .span = stmt.span, .replacement = replacement.items });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "bind each byte directly -> {s}\n", .{header});
    }

    fn lineIndent(self: *Findings, at: Span) []const u8 {
        var start: usize = at.start;
        while (start != 0 and self.source.text[start - 1] != '\n') start -= 1;
        const prefix = self.source.text[start..at.start];
        var end = prefix.len;
        while (end != 0 and (prefix[end - 1] == ' ' or prefix[end - 1] == '\t')) end -= 1;
        return prefix[end..];
    }

    fn splitTopLevel(self: *Findings, text: []const u8) ![][]const u8 {
        var parts: std.ArrayList([]const u8) = .empty;
        var depth: usize = 0;
        var in_string = false;
        var escaped = false;
        var block_string = false;
        var start: usize = 0;
        var i: usize = 0;
        while (i < text.len) {
            const c = text[i];
            if (in_string) {
                if (block_string) {
                    if (std.mem.startsWith(u8, text[i..], "\"\"\"")) {
                        in_string = false;
                        i += 3;
                        continue;
                    }
                } else if (escaped) {
                    escaped = false;
                } else if (c == '\\') {
                    escaped = true;
                } else if (c == '"') {
                    in_string = false;
                }
                i += 1;
                continue;
            }
            if (c == '"') {
                block_string = i + 2 < text.len and text[i + 1] == '"' and text[i + 2] == '"';
                in_string = true;
                i += if (block_string) 3 else 1;
                continue;
            }
            switch (c) {
                '(', '[', '{' => depth += 1,
                ')', ']', '}' => depth -= 1,
                ',' => if (depth == 0) {
                    try parts.append(self.arena, std.mem.trim(u8, text[start..i], " \t"));
                    start = i + 1;
                },
                else => {},
            }
            i += 1;
        }
        const tail = std.mem.trim(u8, text[start..], " \t");
        if (tail.len != 0 or parts.items.len != 0) try parts.append(self.arena, tail);
        return parts.items;
    }

    fn matchParen(text: []const u8, open: usize) ?usize {
        var depth: usize = 0;
        var in_string = false;
        var escaped = false;
        var block_string = false;
        var i: usize = open;
        while (i < text.len) {
            const c = text[i];
            if (in_string) {
                if (block_string) {
                    if (std.mem.startsWith(u8, text[i..], "\"\"\"")) {
                        in_string = false;
                        i += 3;
                        continue;
                    }
                } else if (escaped) {
                    escaped = false;
                } else if (c == '\\') {
                    escaped = true;
                } else if (c == '"') {
                    in_string = false;
                }
                i += 1;
                continue;
            }
            if (c == '"') {
                block_string = i + 2 < text.len and text[i + 1] == '"' and text[i + 2] == '"';
                in_string = true;
                i += if (block_string) 3 else 1;
                continue;
            }
            if (c == '(') depth += 1;
            if (c == ')') {
                depth -= 1;
                if (depth == 0) return i;
            }
            i += 1;
        }
        return null;
    }

    fn breakListArg(self: *Findings, arg_indent: []const u8, arg: []const u8) ![]const u8 {
        const open = std.mem.indexOfScalar(u8, arg, '[') orelse return arg;
        if (!std.mem.endsWith(u8, arg, "]")) return arg;
        const elems = try self.splitTopLevel(arg[open + 1 .. arg.len - 1]);
        if (elems.len == 0) return arg;
        var out: std.ArrayList(u8) = .empty;
        try out.appendSlice(self.arena, arg[0 .. open + 1]);
        try out.append(self.arena, '\n');
        for (elems) |elem| {
            try out.appendSlice(self.arena, arg_indent);
            try out.appendSlice(self.arena, "  ");
            try out.appendSlice(self.arena, elem);
            try out.appendSlice(self.arena, ",\n");
        }
        try out.appendSlice(self.arena, arg_indent);
        try out.append(self.arena, ']');
        return out.items;
    }

    fn renderCall(self: *Findings, at: Span, prefix: []const u8, args: []const []const u8, suffix: []const u8) ![]const u8 {
        return self.renderCallIndented(self.lineIndent(at), prefix, args, suffix);
    }

    fn renderCallIndented(self: *Findings, indent: []const u8, prefix: []const u8, args: []const []const u8, suffix: []const u8) ![]const u8 {
        var one: std.ArrayList(u8) = .empty;
        try one.appendSlice(self.arena, prefix);
        try one.append(self.arena, '(');
        for (args, 0..) |arg, index| {
            if (index != 0) try one.appendSlice(self.arena, ", ");
            try one.appendSlice(self.arena, arg);
        }
        try one.append(self.arena, ')');
        try one.appendSlice(self.arena, suffix);
        if (indent.len + one.items.len <= self.line_width) return one.items;
        var out: std.ArrayList(u8) = .empty;
        try out.appendSlice(self.arena, prefix);
        try out.appendSlice(self.arena, "(\n");
        const arg_indent_tuple = try std.fmt.allocPrint(self.arena, "{s}  ", .{indent});
        for (args) |arg| {
            try out.appendSlice(self.arena, arg_indent_tuple);
            const rendered = try self.breakListArg(arg_indent_tuple, arg);
            try out.appendSlice(self.arena, rendered);
            try out.appendSlice(self.arena, ",\n");
        }
        try out.appendSlice(self.arena, indent);
        try out.append(self.arena, ')');
        try out.appendSlice(self.arena, suffix);
        return out.items;
    }

    fn parseCallText(self: *Findings, text: []const u8) ?struct { prefix: []const u8, args: [][]const u8, suffix: []const u8 } {
        const open = std.mem.indexOfScalar(u8, text, '(') orelse return null;
        const close = matchParen(text, open) orelse return null;
        return .{
            .prefix = text[0..open],
            .args = self.splitTopLevel(text[open + 1 .. close]) catch return null,
            .suffix = text[close + 1 ..],
        };
    }

    fn collectRecordTypeNames(self: *Findings, stmts: []const *const ast.Stmt) !void {
        for (stmts) |stmt| if (stmt.kind == .type_decl) {
            const decl = stmt.kind.type_decl;
            try self.user_type_names.put(self.arena, decl.name, {});
            if (decl.value.record != null) try self.record_type_names.put(self.arena, decl.name, {});
        };
    }

    fn isResultUnitType(self: *Findings, ty: Type) bool {
        const desc = self.analysis.facts.table.desc(ty);
        return switch (desc) {
            .result => |item| item == .unit,
            .typed_result => |pair| pair.item == .unit,
            else => false,
        };
    }

    /// `f()?`, where `f()` is a `Result[Unit]`.
    fn unitCallTry(self: *Findings, expr: *const ast.Expr) bool {
        if (expr.kind != .@"try") return false;
        const inner = expr.kind.@"try";
        if (inner.kind != .call and inner.kind != .method) return false;
        // `Err(...)` has no value whose type is known.
        if (inner.kind == .call and std.mem.eql(u8, inner.kind.call.callee, "Err")) return false;
        const ty = self.analysis.facts.types[inner.id];
        return ty == .unit or self.isResultUnitType(ty);
    }

    fn functionReturnsResultUnit(self: *Findings) bool {
        const index = self.function orelse return false;
        const facts = &self.analysis.facts;
        return self.isResultUnitType(facts.funcs[index].ret);
    }

    fn namesType(ty: *const ast.TypeExpr, name: []const u8) bool {
        return ty.module == null and !ty.optional and ty.args.len == 0 and ty.record == null and ty.callable_type == null and std.mem.eql(u8, ty.name, name);
    }

    fn functionTailBranching(self: *Findings, f: *const ast.Func) bool {
        _ = self;
        if (f.body.stmts.len == 0) return false;
        const last = f.body.stmts[f.body.stmts.len - 1];
        return switch (last.kind) {
            .@"if" => |branch| branch.otherwise != null,
            .if_let => |branch| branch.otherwise != null,
            .result_match => true,
            .expr => |expr| switch (expr.kind) {
                .scalar_match, .result_match, .result_match_values => true,
                else => false,
            },
            else => false,
        };
    }

    fn lintFunctionTailRules(self: *Findings, stmt: *const ast.Stmt, f: *const ast.Func, index: u32) !void {
        const facts = &self.analysis.facts;
        const expected = facts.funcs[index].ret;
        if (f.kind == .proc and !f.exported) if (f.ret) |ret| {
            if (ret.module == null and !ret.optional and std.mem.eql(u8, ret.name, "Result") and ret.args.len != 0 and
                namesType(ret.args[0], "Unit") and (ret.args.len == 1 or (ret.args.len == 2 and namesType(ret.args[1], "Error"))) and
                !self.functionTailBranching(f))
            {
                const before = self.source.text[stmt.span.start..ret.span.start];
                if (std.mem.lastIndexOf(u8, before, "->")) |arrow| {
                    const start = stmt.span.start + std.mem.trimEnd(u8, before[0..arrow], " \t").len;
                    const deletion: Span = .{ .start = @intCast(start), .end = ret.span.end };
                    if (!fmt.containsComment(self.source.slice(deletion))) {
                        try self.add("lint.redundant-result-unit", "redundant `Result[Unit]` return annotation", "a proc without a value tail infers `Result[Unit]`", ret.span, .{ .span = deletion, .replacement = "" });
                        self.diagnostics.items[self.diagnostics.items.len - 1].help = "remove return type annotation";
                    }
                }
            }
        };
        try self.redundantBareReturn(f);
        try self.redundantOkTail(f);
        try self.redundantTailReturnBinding(f, expected);
        try self.redundantTailReturn(f, expected);
    }

    /// A bare `return` that ends a function whose declared result is `Unit`.
    fn redundantBareReturn(self: *Findings, f: *const ast.Func) !void {
        if (f.body.stmts.len == 0) return;
        const last = f.body.stmts[f.body.stmts.len - 1];
        if (last.kind != .@"return" or last.kind.@"return" != null) return;
        if (f.ret) |ret| {
            if (ret.module != null or ret.optional or !std.mem.eql(u8, ret.name, "Result") or ret.args.len == 0 or !namesType(ret.args[0], "Unit")) return;
        } else if (f.kind != .proc) return;
        const span: Span = .{ .start = last.span.start, .end = last.span.start + @as(u32, "return".len) };
        try self.add("lint.redundant-bare-return", "redundant `return` at end of `Result[Unit]` function", "falling off the end also returns `Ok()`", span, .{ .span = self.wholeLine(span), .replacement = "" });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = "remove trailing `return`";
    }

    /// `main(@args)` at the end of a script that declares `main`, which runs
    /// there by itself.
    fn redundantMainCall(self: *Findings, statements: []const *const ast.Stmt) !void {
        const declared = for (statements) |stmt| {
            if (stmt.kind == .func and stmt.kind.func.kind == .proc and std.mem.eql(u8, stmt.kind.func.name, "main")) break true;
        } else false;
        if (!declared) return;
        const last = statements[statements.len - 1];
        if (last.kind != .expr or last.kind.expr.kind != .call) return;
        const call = last.kind.expr.kind.call;
        if (!std.mem.eql(u8, call.callee, "main") or call.named.len != 0 or call.args.len != 1) return;
        if (call.args[0].kind != .spread or call.args[0].kind.spread.kind != .name or !std.mem.eql(u8, call.args[0].kind.spread.kind.name, "args")) return;
        const span = last.kind.expr.span;
        try self.add("lint.redundant-main-call", "redundant `main(@args)` \u{2014} main is invoked implicitly", "main is called automatically after all top-level statements run", span, .{ .span = self.wholeLine(span), .replacement = "" });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = "remove explicit invocation \u{2014} main is called implicitly";
    }

    /// `span` with the blanks around it and the end of its line.
    fn wholeLine(self: *const Findings, span: Span) Span {
        const text = self.source.text;
        var start = span.start;
        while (start > 0 and (text[start - 1] == ' ' or text[start - 1] == '\t')) start -= 1;
        var end = span.end;
        while (end < text.len and text[end] == ' ') end += 1;
        if (end < text.len and text[end] == '\r') end += 1;
        if (end < text.len and text[end] == '\n') end += 1;
        return .{ .start = start, .end = end };
    }

    fn redundantOkTail(self: *Findings, f: *const ast.Func) !void {
        if (f.body.stmts.len == 0) return;
        const last = f.body.stmts[f.body.stmts.len - 1];
        if (last.kind != .@"return") return;
        const value = last.kind.@"return" orelse return;
        const core = unparenLocal(value);
        if (core.kind != .call) return;
        const call = core.kind.call;
        if (!std.mem.eql(u8, call.callee, "Ok") or call.args.len != 1 or call.named.len != 0) return;
        const ok_expr = call.args[0];
        const ok_core = unparenLocal(ok_expr);
        switch (ok_core.kind) {
            .if_expr, .if_let_expr, .scalar_match, .result_match, .result_match_values => return,
            .binary => |binary| if (binary.op == .fallback) return,
            else => {},
        }
        const stmt_source = self.source.slice(last.span);
        const prefix = "return Ok(";
        if (!std.mem.startsWith(u8, stmt_source, prefix) or !std.mem.endsWith(u8, stmt_source, ")")) return;
        const inner = stmt_source[prefix.len .. stmt_source.len - 1];
        const replacement = try std.fmt.allocPrint(self.arena, "{s}\n", .{inner});
        const expr_span = core.span;
        const auto_safe = if (f.ret) |written| blk: {
            if (written.module != null or written.optional or !std.mem.eql(u8, written.name, "Result") or written.args.len == 0) return;
            // Rust reads the annotation without the types that the file declares.
            const ok = written.args[0];
            if (!ok.optional and (ok.module != null or std.mem.eql(u8, ok.name, "Any") or self.user_type_names.contains(ok.name))) return;
            const table = self.analysis.facts.table;
            const expected = switch (table.desc(self.analysis.facts.funcs[self.function orelse return].ret)) {
                .result => |item| item,
                .typed_result => |pair| pair.item,
                else => break :blk false,
            };
            const actual = self.analysis.facts.types[ok_expr.id];
            if (expected == .poison or table.isOpen(expected) or actual == .poison) break :blk false;
            break :blk self.matchesReturnOk(actual, expected) and self.matchesReturnOk(expected, actual);
        } else if (f.kind == .proc) false else return;
        const edit: ?Edit = if (auto_safe) .{ .span = .{ .start = last.span.start, .end = spanEndAfterFollowingNewlines(self.source.text, last.span.end) }, .replacement = replacement } else null;
        try self.add("lint.redundant-ok-tail", "redundant `return Ok(...)` at function tail", "plain tail values are wrapped in `Ok(...)` automatically", expr_span, edit);
        if (edit != null) self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "use the plain tail value -> {s}", .{replacement});
    }

    fn annotationIsRecordType(self: *Findings, ty: ?*const ast.TypeExpr) bool {
        const annotation = ty orelse return false;
        if (annotation.module != null or annotation.optional or annotation.args.len != 0) return false;
        return self.record_type_names.contains(annotation.name);
    }

    fn typeExprMatches(facts: anytype, ty: *const ast.TypeExpr, actual: Type) bool {
        if (ty.module != null) return false;
        var current = actual;
        if (ty.optional) {
            switch (facts.table.desc(current)) {
                .optional => |inner| current = inner,
                else => return false,
            }
        } else if (facts.table.desc(current) == .optional) return false;
        if (ty.args.len == 0) {
            if (std.mem.eql(u8, ty.name, "Unit")) return current == .unit;
            if (std.mem.eql(u8, ty.name, "Int")) return current == .int;
            if (std.mem.eql(u8, ty.name, "Bool")) return current == .bool;
            if (std.mem.eql(u8, ty.name, "Str")) return current == .str;
            if (std.mem.eql(u8, ty.name, "Bytes")) return current == .bytes;
            if (std.mem.eql(u8, ty.name, "Path")) return current == .path;
            if (std.mem.eql(u8, ty.name, "Float")) return current == .float;
            if (std.mem.eql(u8, ty.name, "UInt")) return current == .uint;
            if (std.mem.eql(u8, ty.name, "Duration")) return current == .duration;
            if (std.mem.eql(u8, ty.name, "Regex")) return current == .regex;
            if (std.mem.eql(u8, ty.name, "Digest")) return current == .digest;
            return false;
        }
        const desc = facts.table.desc(current);
        if (std.mem.eql(u8, ty.name, "List") and ty.args.len == 1) {
            return switch (desc) {
                .list => |item| typeExprMatches(facts, ty.args[0], item),
                else => false,
            };
        }
        if (std.mem.eql(u8, ty.name, "Map") and ty.args.len == 2) {
            return switch (desc) {
                .map => |entry| typeExprMatches(facts, ty.args[0], entry.key) and typeExprMatches(facts, ty.args[1], entry.value),
                else => false,
            };
        }
        if (std.mem.eql(u8, ty.name, "Result") and (ty.args.len == 1 or ty.args.len == 2)) {
            return switch (desc) {
                .result => |item| typeExprMatches(facts, ty.args[0], item) and (ty.args.len == 1),
                .typed_result => |pair| typeExprMatches(facts, ty.args[0], pair.item) and (ty.args.len == 1 or typeExprMatches(facts, ty.args[1], pair.failure)),
                else => false,
            };
        }
        return false;
    }

    fn tailBindingAutofixSafe(self: *Findings, ty: ?*const ast.TypeExpr, initializer: *const ast.Expr, function_ret: Type) bool {
        const annotation = ty orelse return true;
        if (annotation.module != null or annotation.optional) return false;
        const facts = &self.analysis.facts;
        const init = unparenLocal(initializer);
        if (init.kind == .list and init.kind.list.len == 0 and annotation.args.len == 1 and std.mem.eql(u8, annotation.name, "List")) {
            return switch (facts.table.desc(function_ret)) {
                .list => |item| typeExprMatches(facts, annotation.args[0], item),
                else => false,
            };
        }
        const actual = facts.types[initializer.id];
        if (actual == .poison or facts.table.isOpen(actual)) return false;
        if (!typeExprMatches(facts, annotation, actual)) return false;
        return true;
    }

    fn redundantTailReturnBinding(self: *Findings, f: *const ast.Func, expected_ret: Type) !void {
        const stmts = f.body.stmts;
        if (stmts.len < 2) return;
        const binding_stmt = stmts[stmts.len - 2];
        const return_stmt = stmts[stmts.len - 1];
        if (binding_stmt.kind != .let or return_stmt.kind != .@"return") return;
        const binding = binding_stmt.kind.let;
        if (binding.pipeline_input or binding.fields != null) return;
        const binding_name = binding.name orelse return;
        if (std.mem.eql(u8, binding_name, "_")) return;
        const returned = return_stmt.kind.@"return" orelse return;
        const returned_core = unparenLocal(returned);
        if (returned_core.kind != .name or !std.mem.eql(u8, returned_core.kind.name, binding_name)) return;
        if (self.annotationIsRecordType(binding.ty)) return;
        const initializer_core = unparenLocal(binding.value);
        switch (initializer_core.kind) {
            .if_expr, .if_let_expr, .scalar_match, .result_match, .result_match_values => return,
            .binary => |binary| if (binary.op == .fallback) return,
            else => {},
        }
        const initializer_text = self.source.slice(binding.value.span);
        const replacement = try std.fmt.allocPrint(self.arena, "{s}\n", .{initializer_text});
        const edit_span: Span = .{ .start = binding_stmt.span.start, .end = spanEndAfterFollowingNewlines(self.source.text, return_stmt.span.end) };
        const between = self.source.text[binding_stmt.span.end..return_stmt.span.start];
        const safe = std.mem.indexOfScalar(u8, between, '#') == null and self.tailBindingAutofixSafe(binding.ty, binding.value, expected_ret);
        const edit: ?Edit = if (safe) .{ .span = edit_span, .replacement = replacement } else null;
        try self.add("lint.redundant-tail-return-binding", try std.fmt.allocPrint(self.arena, "tail binding `{s}` can be returned implicitly", .{binding_name}), "make the initializer the final expression", return_stmt.span, edit);
        if (edit != null) self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "replace binding and return with tail expression -> {s}", .{replacement});
    }

    fn finalFixOverlaps(self: *Findings, span: Span) bool {
        for (self.diagnostics.items) |diagnostic| {
            if (diagnostic.fix_edit) |edit| if (edit.span.start < span.end and span.start < edit.span.end) return true;
            for (diagnostic.fix_edits) |edit| {
                if (edit.span.start < span.end and span.start < edit.span.end) return true;
            }
        }
        return false;
    }

    fn tailTypeMatches(self: *Findings, expected: Type, actual: Type) bool {
        const facts = &self.analysis.facts;
        if (self.matchesReturnOk(actual, expected)) return true;
        return switch (facts.table.desc(expected)) {
            .result => |ok| self.matchesReturnOk(actual, ok),
            .typed_result => |pair| self.matchesReturnOk(actual, pair.item),
            else => false,
        };
    }

    fn redundantTailReturn(self: *Findings, f: *const ast.Func, expected: Type) !void {
        if (expected == .unit or self.isResultUnitType(expected)) return;
        try self.lintTailBlock(f.body, expected, 0);
    }

    /// Whether a branch of the `if` ends in a value. An `if` that only returns
    /// is no value of the function.
    fn mayGiveValue(stmt: *const ast.Stmt) bool {
        return switch (stmt.kind) {
            .@"if" => |branch| endsInValue(branch.then) or if (branch.otherwise) |other| switch (other) {
                .block => |block| endsInValue(block),
                .@"if" => |nested| mayGiveValue(nested),
            } else false,
            .if_let => |branch| endsInValue(branch.then) or (branch.otherwise != null and endsInValue(branch.otherwise.?)),
            else => false,
        };
    }

    fn endsInValue(block: *const ast.Block) bool {
        if (block.stmts.len == 0) return false;
        const last = block.stmts[block.stmts.len - 1];
        return switch (last.kind) {
            .command, .result_match => true,
            .expr => |value| switch (value.kind) {
                .if_expr => |branch| endsInValue(branch.then) or endsInValue(branch.otherwise),
                .if_let_expr => |choice| mayGiveValue(choice),
                else => true,
            },
            .@"if", .if_let => mayGiveValue(last),
            else => false,
        };
    }

    fn lintTailBlock(self: *Findings, block: *const ast.Block, expected: Type, depth: usize) error{OutOfMemory}!void {
        if (depth > zxsh.parser.max_depth or block.stmts.len == 0) return;
        try self.lintTailStatement(block.stmts[block.stmts.len - 1], expected, depth + 1);
    }

    fn lintTailStatement(self: *Findings, stmt: *const ast.Stmt, expected: Type, depth: usize) error{OutOfMemory}!void {
        if (depth > zxsh.parser.max_depth) return;
        switch (stmt.kind) {
            .@"return" => if (stmt.kind.@"return") |value| try self.lintTailReturn(stmt, value, expected),
            .@"if" => |branch| if (branch.otherwise) |other| {
                if (!mayGiveValue(stmt)) return;
                try self.lintTailBlock(branch.then, expected, depth + 1);
                switch (other) {
                    .block => |body| try self.lintTailBlock(body, expected, depth + 1),
                    .@"if" => |nested| try self.lintTailStatement(nested, expected, depth + 1),
                }
            },
            .if_let => |branch| if (branch.otherwise) |other| {
                if (!mayGiveValue(stmt)) return;
                try self.lintTailBlock(branch.then, expected, depth + 1);
                try self.lintTailBlock(other, expected, depth + 1);
            },
            .result_match => |m| if (self.analysis.facts.result_match_value_forms.get(stmt)) |form| {
                try self.lintTailExpr(form, expected, depth + 1);
            } else {
                try self.lintTailStatement(m.success, expected, depth + 1);
                try self.lintTailStatement(m.failure, expected, depth + 1);
            },
            .expr => |expr| try self.lintTailExpr(expr, expected, depth + 1),
            else => {},
        }
    }

    fn lintTailExpr(self: *Findings, expr: *const ast.Expr, expected: Type, depth: usize) error{OutOfMemory}!void {
        if (depth > zxsh.parser.max_depth) return;
        const core = unparenLocal(expr);
        switch (core.kind) {
            .scalar_match => |m| for (m.arms) |arm| try self.lintTailExpr(arm.value, expected, depth + 1),
            .result_match_values => |m| for (m.arms) |arm| try self.lintTailExpr(arm.value, expected, depth + 1),
            .if_let_expr => |choice| try self.lintTailStatement(choice, expected, depth + 1),
            .block => |body| try self.lintTailBlock(body, expected, depth + 1),
            .if_expr => |branch| {
                if (!endsInValue(branch.then) and !endsInValue(branch.otherwise)) return;
                try self.lintTailBlock(branch.then, expected, depth + 1);
                try self.lintTailBlock(branch.otherwise, expected, depth + 1);
            },
            else => {},
        }
    }

    fn lintTailReturn(self: *Findings, stmt: *const ast.Stmt, value: *const ast.Expr, expected: Type) error{OutOfMemory}!void {
        const facts = &self.analysis.facts;
        const value_ty = facts.types[value.id];
        if (value_ty == .poison or facts.table.isOpen(value_ty)) return;
        if (!self.tailTypeMatches(expected, value_ty)) return;
        const value_span = value.span;
        if (stmt.span.start >= value_span.start) return;
        const text = self.source.text[stmt.span.start..value_span.start];
        if (!std.mem.startsWith(u8, text, "return")) return;
        const after_return = text["return".len..];
        const trimmed = std.mem.trimStart(u8, after_return, " \t");
        const whitespace = after_return.len - trimmed.len;
        const prefix: Span = .{ .start = stmt.span.start, .end = stmt.span.start + @as(u32, @intCast("return".len)) + @as(u32, @intCast(whitespace)) };
        if (self.finalFixOverlaps(prefix)) return;
        if (std.mem.indexOfScalar(u8, self.source.slice(prefix), '#') != null) return;
        const value_core = unparenLocal(value);
        const edit: Edit = .{ .span = prefix, .replacement = "" };
        try self.add("lint.redundant-tail-return", "tail return can supply its value implicitly", "remove the tail return", prefix, edit);
        self.diagnostics.items[self.diagnostics.items.len - 1].primary_marker = '^';
        if (value_core.kind == .record) {
            self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "use the tail value -> {s}", .{self.source.slice(value_span)});
        } else {
            self.diagnostics.items[self.diagnostics.items.len - 1].help = "use the tail value";
        }
    }

    fn redundantOkReturn(self: *Findings, expr: *const ast.Expr) !void {
        if (!self.functionReturnsResultUnit()) return;
        const core = unparenLocal(expr);
        if (core.kind != .call) return;
        const call = core.kind.call;
        if (!std.mem.eql(u8, call.callee, "Ok") or call.args.len != 0 or call.named.len != 0) return;
        const value_span = core.span;
        var deletion_start = value_span.start;
        while (deletion_start > 0 and self.source.text[deletion_start - 1] == ' ') deletion_start -= 1;
        const deletion: Span = .{ .start = deletion_start, .end = value_span.end };
        try self.add("lint.redundant-ok-return", "redundant `return Ok()` in `Result[Unit]` function", "use bare `return`, or omit the final return", value_span, .{ .span = deletion, .replacement = "" });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = "remove `Ok()`";
    }

    fn collectTail(self: *Findings, block: *const ast.Block) !void {
        if (block.stmts.len == 0) return;
        const last = block.stmts[block.stmts.len - 1];
        try self.tail_stmts.put(self.arena, last, {});
        switch (last.kind) {
            .@"if" => |branch| {
                try self.collectTail(branch.then);
                if (branch.otherwise) |other| switch (other) {
                    .block => |body| try self.collectTail(body),
                    else => {},
                };
            },
            else => {},
        }
    }

    fn fieldOf(self: *Findings, expr: *const ast.Expr, root: []const u8) ?[]const u8 {
        _ = self;
        const core = unparenLocal(expr);
        if (core.kind != .field) return null;
        const target = unparenLocal(core.kind.field.target);
        if (target.kind != .name or !std.mem.eql(u8, target.kind.name, root)) return null;
        return core.kind.field.name;
    }

    fn testExpectRun(self: *Findings, stmts: []const *const ast.Stmt) !void {
        var i: usize = 0;
        while (i < stmts.len) {
            const stmt = stmts[i];
            i += 1;
            if (stmt.kind != .let) continue;
            const binding = stmt.kind.let;
            const name = binding.name orelse continue;
            if (std.mem.eql(u8, name, "_")) continue;
            const value = unparenLocal(binding.value);
            if (value.kind != .@"try") continue;
            const inner = unparenLocal(value.kind.@"try");
            if (inner.kind != .method) continue;
            const method = inner.kind.method;
            const receiver = unparenLocal(method.receiver);
            if (receiver.kind != .name or !std.mem.eql(u8, receiver.kind.name, "test")) continue;
            if (!std.mem.eql(u8, method.name, "run_script") or method.args.len != 2 or method.named.len != 0) continue;
            if (i >= stmts.len) continue;
            const status_stmt = stmts[i];
            if (status_stmt.kind != .assert) continue;
            const status_assert = status_stmt.kind.assert;
            const status_cond = unparenLocal(status_assert.cond);
            if (status_cond.kind != .binary or status_cond.kind.binary.op != .eq) continue;
            const status_text = self.fieldOf(status_cond.kind.binary.lhs, name) orelse continue;
            if (!std.mem.eql(u8, status_text, "status")) continue;
            const status_rhs = unparenLocal(status_cond.kind.binary.rhs);
            if (status_rhs.kind != .int and status_rhs.kind != .uint) continue;
            const status_msg = status_assert.message orelse continue;
            const status_msg_field = self.fieldOf(status_msg, name) orelse continue;
            if (!std.mem.eql(u8, status_msg_field, "stderr")) continue;
            var stdout_frags: std.ArrayList([]const u8) = .empty;
            var stderr_frags: std.ArrayList([]const u8) = .empty;
            var end = i + 1;
            while (end < stmts.len) {
                const candidate = stmts[end];
                if (candidate.kind != .assert) break;
                const assertion = candidate.kind.assert;
                const cond = unparenLocal(assertion.cond);
                if (cond.kind != .binary or cond.kind.binary.op != .in) break;
                const lhs = unparenLocal(cond.kind.binary.lhs);
                if (lhs.kind != .string) break;
                const stream = self.fieldOf(cond.kind.binary.rhs, name) orelse break;
                if (!std.mem.eql(u8, stream, "stdout") and !std.mem.eql(u8, stream, "stderr")) break;
                const message = assertion.message orelse break;
                const message_field = self.fieldOf(message, name) orelse break;
                if (!std.mem.eql(u8, message_field, stream)) break;
                if (std.mem.eql(u8, stream, "stdout")) {
                    try stdout_frags.append(self.arena, self.source.slice(lhs.span));
                } else {
                    try stderr_frags.append(self.arena, self.source.slice(lhs.span));
                }
                end += 1;
            }
            var uses: std.ArrayList(*const ast.Expr) = .empty;
            var receivers: std.ArrayList(*const ast.Expr) = .empty;
            var nested: std.ArrayList(Span) = .empty;
            var commands: std.ArrayList(u32) = .empty;
            for (stmts[end..]) |rest| try self.scanUses(rest, name, &uses, &receivers, &nested, &commands);
            if (uses.items.len != 0) continue;
            var args: std.ArrayList([]const u8) = .empty;
            try args.append(self.arena, self.source.slice(method.args[0].span));
            try args.append(self.arena, self.source.slice(method.args[1].span));
            try args.append(self.arena, try std.fmt.allocPrint(self.arena, "status: {s}", .{self.source.slice(status_rhs.span)}));
            if (stdout_frags.items.len != 0) {
                var joined: std.ArrayList(u8) = .empty;
                for (stdout_frags.items, 0..) |frag, index| {
                    if (index != 0) try joined.appendSlice(self.arena, ", ");
                    try joined.appendSlice(self.arena, frag);
                }
                try args.append(self.arena, try std.fmt.allocPrint(self.arena, "stdout: [{s}]", .{joined.items}));
            }
            if (stderr_frags.items.len != 0) {
                var joined: std.ArrayList(u8) = .empty;
                for (stderr_frags.items, 0..) |frag, index| {
                    if (index != 0) try joined.appendSlice(self.arena, ", ");
                    try joined.appendSlice(self.arena, frag);
                }
                try args.append(self.arena, try std.fmt.allocPrint(self.arena, "stderr: [{s}]", .{joined.items}));
            }
            const replacement = try self.renderCall(stmt.span, "let _ = test.expect", args.items, "?");
            const edit_span: Span = .{ .start = stmt.span.start, .end = stmts[end - 1].span.end };
            const edit: ?Edit = if (fmt.containsComment(self.source.slice(edit_span))) null else .{ .span = edit_span, .replacement = replacement };
            try self.add("lint.prefer-test-expect", "a script run is followed by assertions that `test.expect` states", "`test.expect` takes the status and the output fragments, and reports the whole output when one is wrong", stmt.span, edit);
            if (edit != null) self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "run the script with `test.expect` -> {s}", .{replacement});
            i = end;
        }
    }

    const PipelineCall = @FieldType(ast.Expr.Kind, "call");

    fn pipelineArgument(call: PipelineCall, index: usize) *const ast.Expr {
        return if (index < call.args.len) call.args[index] else call.named[index - call.args.len].value;
    }

    fn ordinaryPipelineCall(value: *const ast.Expr) ?PipelineCall {
        const core = if (value.kind == .@"try") value.kind.@"try" else value;
        if (core.kind != .call) return null;
        const call = core.kind.call;
        for (0..call.args.len + call.named.len) |index| {
            const arg = pipelineArgument(call, index);
            switch (arg.kind) {
                .spread, .named_spread => return null,
                .name => |name| if (name.len == 0 or name[0] == 0) return null,
                else => {},
            }
        }
        return call;
    }

    fn pipelineStatementValue(stmt: *const ast.Stmt) ?*const ast.Expr {
        if (stmt.spelling != .plain) return null;
        return switch (stmt.kind) {
            .let => |binding| if (binding.constant or binding.pipeline_input) null else binding.value,
            .@"return" => |value| value,
            .expr => |value| value,
            else => null,
        };
    }

    fn adjacentStatements(self: *Findings, stmts: []const *const ast.Stmt) !void {
        var i: usize = 0;
        while (i + 1 < stmts.len) : (i += 1) {
            const first = stmts[i];
            const second = stmts[i + 1];
            try self.preferOptionalBinding(first, second);
            try self.boundTryResult(first, second, stmts[i + 1 ..]);
            if (first.kind == .expr and second.kind == .expr) try self.preferWriteMode(first, second);
        }
    }

    fn onlyPipelineRead(self: *Findings, first: *const ast.Stmt, hole: *const ast.Expr) !bool {
        const facts = &self.analysis.facts;
        const binding = facts.bindings.get(first) orelse return false;
        if (!std.meta.eql(binding, facts.refs[hole.id])) return false;
        switch (binding) {
            .local => |slot| return slot < self.locals_read.len and self.locals_read[slot] == 1,
            .global => |slot| {
                if (self.pipeline_global_reads == null) {
                    const counts = try self.arena.alloc(u2, facts.globals.items.len);
                    @memset(counts, 0);
                    for (facts.refs) |ref| {
                        if (ref == .global) counts[ref.global] +|= 1;
                    }
                    self.pipeline_global_reads = counts;
                }
                return self.pipeline_global_reads.?[slot] == 1;
            },
            else => return false,
        }
    }

    fn linearPipeline(self: *Findings, first: *const ast.Stmt, second: *const ast.Stmt) !void {
        if (first.kind != .let) return;
        const binding = first.kind.let;
        if (binding.mutable or binding.exported or binding.ty != null or binding.fields != null) return;
        const name = binding.name orelse return;
        if (self.assignsName(name)) return;
        const input = pipelineStatementValue(first) orelse return;
        if (ordinaryPipelineCall(input) == null and pipelineInput(input) == null) return;
        if (second.kind == .let and second.kind.let.mutable) return;
        const value = pipelineStatementValue(second) orelse return;
        const call = ordinaryPipelineCall(value) orelse return;
        const hole = for (0..call.args.len + call.named.len) |index| {
            const arg = pipelineArgument(call, index);
            if (exprIsDirectName(arg, name)) break arg;
        } else return;
        if (hole.shorthand_span != null or !try self.onlyPipelineRead(first, hole)) return;
        try self.valuePipeline(.{ .first = first, .second = second }, value, input, hole);
    }

    fn nestedPipeline(self: *Findings, value: *const ast.Expr) !void {
        const call = ordinaryPipelineCall(value) orelse return;
        var input: ?*const ast.Expr = null;
        for (0..call.args.len + call.named.len) |index| {
            const arg = pipelineArgument(call, index);
            if (ordinaryPipelineCall(arg) == null) continue;
            if (input != null) return;
            input = arg;
        }
        const inner = input orelse return;
        for (0..call.args.len + call.named.len) |index| {
            const arg = pipelineArgument(call, index);
            if (arg.span.start >= inner.span.start) continue;
            switch (arg.kind) {
                .name => |name| if (!self.immutableName(name) or self.assignsName(name)) return,
                .null, .boolean, .int, .float, .duration, .string, .path, .bytes, .regex => {},
                else => return,
            }
        }
        try self.valuePipeline(null, value, inner, inner);
    }

    fn pipelineInput(value: *const ast.Expr) ?*const ast.Expr {
        if (value.kind != .block) return null;
        const stmts = value.kind.block.stmts;
        if (stmts.len != 2 or stmts[0].kind != .let or !stmts[0].kind.let.pipeline_input or stmts[1].kind != .expr) return null;
        return stmts[0].kind.let.value;
    }

    fn pipelineAt(value: anytype, span: Span) ?*const ast.Expr {
        const T = @TypeOf(value);
        if (T == *ast.Stmt or T == *const ast.Stmt or T == *ast.Expr or T == *const ast.Expr) {
            if (value.span.start > span.start or value.span.end < span.end) return null;
        }
        if (T == *ast.Expr or T == *const ast.Expr) {
            if (value.span.start == span.start and value.span.end == span.end and pipelineInput(value) != null) return value;
        }
        switch (@typeInfo(T)) {
            .pointer => |p| switch (p.size) {
                .one => return pipelineAt(value.*, span),
                .slice => if (p.child != u8) {
                    for (value) |child| if (pipelineAt(child, span)) |found| return found;
                },
                else => {},
            },
            .optional => if (value) |child| return pipelineAt(child, span),
            .@"struct" => |s| inline for (s.field_names) |field| {
                if (pipelineAt(@field(value, field), span)) |found| return found;
            },
            .@"union" => |u| if (u.tag_type != null) switch (value) {
                inline else => |child| return pipelineAt(child, span),
            },
            else => {},
        }
        return null;
    }

    const PipelinePair = struct { first: *const ast.Stmt, second: *const ast.Stmt };

    fn valuePipeline(self: *Findings, pair: ?PipelinePair, value: *const ast.Expr, input: *const ast.Expr, hole: *const ast.Expr) !void {
        const facts = &self.analysis.facts;
        const value_type = facts.types[value.id];
        const input_type = facts.types[input.id];
        if (!preciseElementType(facts.table, value_type) or !preciseElementType(facts.table, input_type)) return;
        const span = if (pair) |p| p.first.span.join(p.second.span) else value.span;
        const retained = if (pair) |p| p.second.span else value.span;
        if (retained.start > value.span.start or value.span.end > retained.end or
            hole.span.start < value.span.start or hole.span.end > value.span.end) return;
        const text = self.source.text;
        const prefix = text[retained.start..value.span.start];
        const suffix = text[value.span.end..retained.end];
        const replacement = try std.mem.concat(self.arena, u8, &.{
            prefix, self.source.slice(input.span), " |> ",
            text[value.span.start..hole.span.start], "_", text[hole.span.end..value.span.end], suffix,
        });
        const edit: Edit = .{ .span = span, .replacement = replacement };
        var state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer state.deinit();
        const candidate = (try self.probeEditAnalysis(state.allocator(), edit)) orelse return;
        const changed = span.start - (try self.baselineProgram()).text;
        const pipeline = pipelineAt(candidate.entry.stmts, .{
            .start = changed + @as(u32, @intCast(prefix.len)),
            .end = changed + @as(u32, @intCast(replacement.len - suffix.len)),
        }) orelse return;
        const new_input = pipelineInput(pipeline).?;
        if (new_input.span.start != pipeline.span.start or new_input.span.end - new_input.span.start != input.span.end - input.span.start) return;
        const after = &candidate.facts;
        if (!try self.typeShapeEqual(value_type, facts, after.types[pipeline.id], after) or
            !try self.typeShapeEqual(input_type, facts, after.types[new_input.id], after)) return;
        const linear = pair != null;
        const commented = std.mem.indexOfScalar(u8, self.source.slice(span), '#') != null;
        try self.add("lint.prefer-value-pipeline",
            if (linear) "single-use temporary forms a value pipeline" else "nested calls form a value pipeline",
            if (linear) "retain the input directly in the following ordinary call" else "place the retained input at an explicit argument hole",
            span, if (commented) null else edit);
        if (!commented) self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "{s} -> {s}", .{
            if (linear) "collapse the single-use temporary" else "use an explicit value pipeline", replacement,
        });
    }

    fn redundantDiscard(self: *Findings, stmt: *const ast.Stmt, b: anytype) !void {
        if (b.ty != null or b.fields != null) return;
        if (b.name) |name| if (!std.mem.eql(u8, name, "_")) return;
        if (self.function) |index| {
            if (self.analysis.facts.funcs[index].decl.ret == null and self.tail_stmts.contains(stmt)) return;
        }
        const value = unparenLocal(b.value);
        if (value.kind != .@"try") return;
        const inner = unparenLocal(value.kind.@"try");
        const script = self.analysis.facts.test_scripts.get(inner.id) orelse return;
        if (script.kind != .expect) return;
        const span: Span = .{ .start = stmt.span.start, .end = b.value.span.start };
        if (fmt.containsComment(self.source.slice(span))) return;
        var replacement: []const u8 = self.source.slice(b.value.span);
        if (self.parseCallText(replacement)) |call| replacement = try self.renderCall(stmt.span, call.prefix, call.args, call.suffix);
        const edit: ?Edit = if (fmt.containsComment(self.source.slice(stmt.span))) null else .{ .span = stmt.span, .replacement = replacement };
        try self.add("lint.redundant-discard", "`let _ =` discards a value that the statement may drop by itself", "the call's value is discardable once its failure is propagated", span, edit);
        if (edit != null) self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "remove `let _ =` -> {s}", .{replacement});
    }

    fn legacyTestProc(self: *Findings, stmt: *const ast.Stmt, f: *const ast.Func) !void {
        if (f.kind != .proc or f.exported or !self.keyed.test_file or !std.mem.startsWith(u8, f.name, "test_")) return;
        const facts = &self.analysis.facts;
        const index = facts.func_index.get(f) orelse return;
        // A proc without an annotation and a value returns `Result[Unit]`.
        const ret = facts.funcs[index].ret;
        const failing = facts.table.desc(ret);
        if (!(f.ret == null and ret == .unit) and (failing != .result or failing.result != .unit)) return;
        if (f.params.len > 1) return;
        for (f.params) |param| {
            if (param.rest or param.default != null or !namesType(param.ty orelse return, "TestContext")) return;
        }
        const signature: Span = .{ .start = stmt.span.start, .end = f.body.span.start };
        try self.diagnostics.append(self.arena, .{
            .severity = .warn,
            .code = "lint.legacy-test-proc",
            .message = "legacy native test proc requires an explicit test declaration",
            .label = "preserve the exact name to retain the test ID",
            .span = signature,
            .primary_marker = '^',
        });
        const diagnostic = &self.diagnostics.items[self.diagnostics.items.len - 1];
        const file = self.source.files[self.file_index];
        if (identifierReferenceCount(self.source.text[file.start..file.end], f.name, .{ .start = 0, .end = 0 }) != 1 or std.mem.indexOfScalar(u8, self.source.slice(signature), '#') != null) {
            diagnostic.secondary = try self.arena.dupe(zxsh.diag.Secondary, &.{.{ .span = stmt.span, .label = "extract callable shared work into an ordinary helper; signature comments require manual migration" }});
            return;
        }
        var head: std.Io.Writer.Allocating = .init(self.arena);
        try head.writer.print("test {s}", .{f.name});
        if (f.effects) |effects| {
            try head.writer.writeAll(" [");
            for (effects, 0..) |effect, i| try head.writer.print("{s}{t}", .{ if (i == 0) "" else ", ", effect });
            try head.writer.writeByte(']');
        }
        try head.writer.writeByte(' ');
        const edits = try self.arena.alloc(Edit, 1 + f.params.len);
        edits[0] = .{ .span = signature, .replacement = head.written() };
        diagnostic.help = try std.fmt.allocPrint(self.arena, "register the checked harness entrypoint -> {s}", .{head.written()});
        if (f.params.len == 1) {
            const inside = signature.end + 1;
            edits[1] = .{ .span = .{ .start = inside, .end = inside }, .replacement = try std.fmt.allocPrint(self.arena, " |{s}|", .{f.params[0].name}) };
            diagnostic.additional_help = try self.arena.dupe([]const u8, &.{try std.fmt.allocPrint(self.arena, "bind the immutable TestContext header ->  |{s}|", .{f.params[0].name})});
        }
        diagnostic.fix_edits = edits;
    }

    /// `fs.symlink(target, link)` takes two paths, so a swapped pair checks.
    fn argumentLabel(self: *Findings, value: *const ast.Expr) !void {
        if (value.kind != .method) return;
        const method = value.kind.method;
        if (!std.mem.eql(u8, method.name, "symlink") or method.receiver.kind != .name or !std.mem.eql(u8, method.receiver.kind.name, "fs")) return;
        if (self.analysis.facts.builtins[value.id] != .fs_symlink) return;
        if (method.args.len + method.named.len != 2) return;
        var operands: [2]?*const ast.Expr = @splat(null);
        for (method.args, 0..) |arg, i| operands[i] = arg;
        for (method.named) |arg| {
            const slot: usize = if (std.mem.eql(u8, arg.name, "target")) 0 else if (std.mem.eql(u8, arg.name, "path")) 1 else return;
            if (operands[slot] != null) return;
            operands[slot] = arg.value;
        }
        const target = unparenLocal(operands[0].?);
        const link = unparenLocal(operands[1].?);
        try self.add("lint.prefer-argument-label", "`fs.symlink` takes the target first and the link second", "`LINK.symlink(to: TARGET)` says which is which", value.span, null);
        const finding = &self.diagnostics.items[self.diagnostics.items.len - 1];
        if (!isPlainLiteral(target) and !isPlainLiteral(link) and !(onlyReads(target) and onlyReads(link))) {
            finding.note = "the method evaluates the link before the target; bind an operand that has an effect to a name first";
            return;
        }
        if (std.mem.indexOfAny(u8, self.source.slice(value.span), "#\n") != null) {
            finding.note = "the call spans lines or holds a comment; rewrite it as `LINK.symlink(to: TARGET)` by hand";
            return;
        }
        const receiver = try self.receiverText(link) orelse {
            finding.note = "the link has no spelling a method can follow; bind it to a name first";
            return;
        };
        const written = self.source.slice(target.span);
        const replacement = if (target.kind == .name and std.mem.eql(u8, target.kind.name, "to"))
            try std.fmt.allocPrint(self.arena, "{s}.symlink(to:)", .{receiver})
        else
            try std.fmt.allocPrint(self.arena, "{s}.symlink(to: {s})", .{ receiver, written });
        const edit = try self.formattedReplacement(value.span, replacement);
        finding.fix_edit = edit;
        finding.help = try std.fmt.allocPrint(self.arena, "call the method on the link -> {s}", .{edit.replacement});
    }

    fn isPlainLiteral(expr: *const ast.Expr) bool {
        return switch (expr.kind) {
            .null, .boolean, .int, .uint, .float, .duration, .string, .bytes, .path => true,
            else => false,
        };
    }

    /// A name, a literal, a field of one, or text with only those in it.
    fn onlyReads(value: *const ast.Expr) bool {
        const expr = unparenLocal(value);
        return switch (expr.kind) {
            .name => true,
            .field => |field| field.access == .direct and onlyReads(field.target),
            .fstring, .fpath => |parts| for (parts) |part| {
                if (part == .expr and !onlyReads(part.expr)) break false;
            } else true,
            else => isPlainLiteral(expr),
        };
    }

    /// `operand` as a method can follow it, with a string as a path literal.
    fn receiverText(self: *Findings, operand: *const ast.Expr) !?[]const u8 {
        const text = self.source.slice(operand.span);
        switch (operand.kind) {
            .name, .field, .call, .method, .index, .@"try" => return text,
            .path => {
                if (std.mem.startsWith(u8, text, "p\"")) return text;
                // A bare path word.
                return if (std.mem.eql(u8, text, operand.kind.path) and std.mem.indexOfAny(u8, text, "\"\\\n") == null) try std.fmt.allocPrint(self.arena, "p\"{s}\"", .{text}) else null;
            },
            .fpath => return if (std.mem.startsWith(u8, text, "fp\"")) text else null,
            .string => {
                if (text.len < 2 or text[0] != '"' or text[text.len - 1] != '"') return null;
                const inner = text[1 .. text.len - 1];
                if (std.mem.startsWith(u8, inner, "\"") or std.mem.indexOfAny(u8, inner, "$\n") != null) return null;
                return try std.fmt.allocPrint(self.arena, "p{s}", .{text});
            },
            .fstring => return null,
            else => return try std.fmt.allocPrint(self.arena, "({s})", .{text}),
        }
    }

    /// The edit that writes `replacement` for `call`. In a formatted file whose
    /// line gets too long by it, the edit holds the formatter's line breaks.
    fn formattedReplacement(self: *Findings, call: Span, replacement: []const u8) !Edit {
        const in_place: Edit = .{ .span = call, .replacement = replacement };
        const file = self.source.files[self.file_index];
        const text = self.source.text[file.start..file.end];
        const start = call.start - file.start;
        const end = call.end - file.start;
        const line_start = if (std.mem.lastIndexOfScalar(u8, text[0..start], '\n')) |at| at + 1 else 0;
        const line_end = std.mem.indexOfScalarPos(u8, text, end, '\n') orelse text.len;
        const before = scalarCount(text[line_start..line_end]);
        const after = before - scalarCount(text[start..end]) + scalarCount(replacement);
        if (after <= self.line_width or before > self.line_width) return in_place;
        const rewritten = try std.mem.concat(self.arena, u8, &.{ text[0..start], replacement, text[end..] });
        const formatted = try fmt.layOut(self.arena, rewritten, .{ .width = self.line_width }) orelse return in_place;
        if (std.mem.eql(u8, formatted, rewritten)) return in_place;
        const current = try fmt.layOut(self.arena, text, .{ .width = self.line_width }) orelse return in_place;
        if (!std.mem.eql(u8, current, text)) return in_place;
        const prefix = @min(std.mem.indexOfDiff(u8, text, formatted) orelse text.len, start);
        var suffix: usize = 0;
        while (suffix < text.len - end and suffix < formatted.len - prefix and text[text.len - 1 - suffix] == formatted[formatted.len - 1 - suffix]) suffix += 1;
        return .{ .span = .{ .start = @intCast(file.start + prefix), .end = @intCast(file.end - suffix) }, .replacement = formatted[prefix .. formatted.len - suffix] };
    }

    fn booleanGuards(self: *Findings, stmts: []const *const ast.Stmt) !void {
        if (stmts.len == 0) return;
        const first = stmts[0];
        if (first.kind != .@"if") return;
        const branch = first.kind.@"if";
        if (branch.otherwise != null or branch.comprehension_filter != null or isPostfixGuard(branch) or self.afterElse(first)) return;
        if (!self.blockExits(branch.then)) return;
        const block_span = branch.then.span;
        if (block_span.start < first.span.start) return;
        if (std.mem.indexOfScalar(u8, self.source.text[first.span.start..block_span.start], '#') != null) return;
        const condition = branch.cond;
        const sourceExpr = struct {
            fn text(findings: *Findings, expr: *const ast.Expr) []const u8 {
                return std.mem.trim(u8, findings.source.slice(expr.span), " \t\r\n");
            }
        }.text;
        const inverse: []const u8 = switch (condition.kind) {
            .unary => |unary| if (unary.op == .not) sourceExpr(self, unparenLocal(unary.operand)) else return,
            .binary => |binary| blk: {
                const comparison = switch (binary.op) {
                    .lt, .le, .ne => true,
                    .eq => binary.rhs.kind == .null,
                    else => false,
                };
                if (!comparison) return;
                const both_int = self.analysis.facts.types[binary.lhs.id] == .int and self.analysis.facts.types[binary.rhs.id] == .int;
                const operator: ?[]const u8 = switch (binary.op) {
                    .lt => if (both_int) ">=" else null,
                    .le => if (both_int) ">" else null,
                    .ne => "==",
                    .eq => "!=",
                    else => null,
                };
                if (operator) |replacement_operator| {
                    const between = self.source.text[binary.lhs.span.end..binary.rhs.span.start];
                    const original = binary.op.text();
                    const offset = std.mem.indexOf(u8, between, original) orelse return;
                    const token_start = binary.lhs.span.end + offset;
                    break :blk try std.fmt.allocPrint(self.arena, "{s}{s}{s}", .{
                        self.source.text[condition.span.start..token_start],
                        replacement_operator,
                        self.source.text[token_start + original.len .. condition.span.end],
                    });
                }
                break :blk try std.fmt.allocPrint(self.arena, "! ({s})", .{sourceExpr(self, condition)});
            },
            else => return,
        };
        const replacement = try std.fmt.allocPrint(self.arena, "guard {s} else {s}", .{ inverse, self.source.slice(block_span) });
        try self.add("lint.boolean-guard", "leading failure branch can use a Boolean guard", "continue only when the condition succeeds", first.span, .{ .span = first.span, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "use explicit guard failure branch -> {s}", .{replacement});
    }

    fn blockExits(self: *Findings, block: *const ast.Block) bool {
        for (block.stmts) |stmt| {
            if (self.stmtExits(stmt)) return true;
        }
        return false;
    }

    fn stmtExits(self: *Findings, stmt: *const ast.Stmt) bool {
        return switch (stmt.kind) {
            .@"return" => self.function != null,
            .exit, .@"fail", .@"break", .@"continue" => true,
            .expr => |expr| self.exprExits(expr),
            .let => |binding| self.exprExits(binding.value),
            .assign => |assignment| self.exprExits(assignment.value),
            .@"if" => |branch| self.ifStmtExits(branch),
            else => false,
        };
    }

    fn ifStmtExits(self: *Findings, branch: anytype) bool {
        if (branch.otherwise) |fallback| {
            const fallback_exits = switch (fallback) {
                .block => |body| self.blockExits(body),
                .@"if" => |nested| self.stmtExits(nested),
            };
            return self.blockExits(branch.then) and fallback_exits;
        }
        return false;
    }

    fn exprExits(self: *Findings, expr: *const ast.Expr) bool {
        return switch (expr.kind) {
            .block => |body| self.blockExits(body),
            .value_loop => |body| self.blockExits(body),
            else => false,
        };
    }

    fn redundantCaptureTry(self: *Findings, expr: *const ast.Expr) !void {
        const CaptureTry = struct { diagnostic: Span, edit: Edit, help: []const u8 };
        const found: ?CaptureTry = blk: {
            if (expr.kind == .paren) {
                const inner = expr.kind.paren;
                if (inner.kind == .@"try") {
                    const operand = inner.kind.@"try";
                    if (operand.kind == .run_capture and !operand.kind.run_capture.captured and operand.kind.run_capture.form != .status) {
                        const written = self.source.slice(.{ .start = operand.span.end, .end = inner.span.end });
                        if (std.mem.endsWith(u8, written, "?") and std.mem.trim(u8, written[0 .. written.len - 1], " \t") .len == 0) {
                            break :blk .{
                                .diagnostic = .{ .start = operand.span.end, .end = inner.span.end },
                                .edit = .{ .span = expr.span, .replacement = self.source.slice(operand.span) },
                                .help = try std.fmt.allocPrint(self.arena, "remove `?` and the parentheses -> {s}", .{self.source.slice(operand.span)}),
                            };
                        }
                    }
                }
            }
            if (expr.kind == .@"try") {
                const operand = expr.kind.@"try";
                if (operand.kind == .run_capture and !operand.kind.run_capture.captured and operand.kind.run_capture.form != .status) {
                    const written = self.source.slice(.{ .start = operand.span.end, .end = expr.span.end });
                    if (written.len != 0 and written[written.len - 1] == '?' and
                        std.mem.trim(u8, written[0 .. written.len - 1], " \t").len == 0)
                    {
                        break :blk .{
                            .diagnostic = .{ .start = operand.span.end, .end = expr.span.end },
                            .edit = .{ .span = .{ .start = operand.span.end, .end = expr.span.end }, .replacement = "" },
                            .help = "remove `?`",
                        };
                    }
                }
                if (operand.kind == .paren) {
                    const inner = operand.kind.paren;
                    if (inner.kind == .run_capture and !inner.kind.run_capture.captured and
                        operand.span.end <= expr.span.end)
                    {
                        const written = self.source.slice(.{ .start = operand.span.end, .end = expr.span.end });
                        if (std.mem.eql(u8, std.mem.trim(u8, written, " \t"), "?")) {
                            const replacement = self.source.slice(inner.span);
                            break :blk .{
                                .diagnostic = .{ .start = operand.span.end, .end = expr.span.end },
                                .edit = .{ .span = expr.span, .replacement = replacement },
                                .help = try std.fmt.allocPrint(self.arena, "remove `?` and the parentheses -> {s}", .{replacement}),
                            };
                        }
                    }
                }
            }
            break :blk null;
        };
        const capture = found orelse return;
        try self.add("lint.redundant-propagation", "`?` on a run form that already fails with its command", "a capturing run form propagates a failed command without `?`; `try run...` keeps the failure as a value", capture.diagnostic, capture.edit);
        self.diagnostics.items[self.diagnostics.items.len - 1].help = capture.help;
    }

    /// The effects that a declared clause has to name. A failure that a call
    /// gives as its value is not among them.
    fn clauseEffects(info: *const zxsh.check.FuncInfo) zxsh.check.EffectSet {
        var effects = info.effects;
        effects.setPresent(.@"error", info.needs_error);
        return effects;
    }

    fn missingEffects(self: *Findings, stmt: *const ast.Stmt, function: *const ast.Func, index: u32) !void {
        const declared_list = function.effects orelse return;
        if (function.cli or function.kind == .@"test" or function.signal != null) return;
        if (!function.exported and self.function == null and std.mem.eql(u8, function.name, "main")) return;
        const info = self.analysis.facts.funcs[index];
        if (info.unknown_effect_chain.len != 0) return;
        const required = clauseEffects(&info);
        var declared: zxsh.check.EffectSet = .empty;
        for (declared_list) |effect| declared.insert(effect);
        var missing: zxsh.check.EffectSet = .empty;
        var has_missing = false;
        for (std.meta.tags(ast.Effect)) |effect| {
            if (!required.contains(effect)) continue;
            if (declared.contains(effect)) continue;
            if (declared.contains(.io) and (effect == .fs or effect == .net or effect == .process or effect == .env)) continue;
            missing.insert(effect);
            has_missing = true;
        }
        if (!has_missing) return;
        var combined = declared;
        combined.setUnion(missing);
        const annotation = try effectsAnnotation(self.arena, combined);
        const clause = effectClauseSpan(self.source.text, stmt.span, function.body.span) orelse return;
        if (fmt.containsComment(self.source.slice(clause))) return;
        const replacement = try std.fmt.allocPrint(self.arena, "[{s}]", .{annotation});
        try self.diagnostics.append(self.arena, .{
            .severity = .warn,
            .code = "lint.missing-effects",
            .message = try std.fmt.allocPrint(self.arena, "proc `{s}` is missing declared effects", .{function.name}),
            .label = try std.fmt.allocPrint(self.arena, "suggest [{s}]", .{annotation}),
            .span = clause,
            .fix_edit = .{ .span = clause, .replacement = replacement },
            .help = try std.fmt.allocPrint(self.arena, "replace effect annotation with `[{s}]`", .{annotation}),
        });
    }

    fn provenByteLength(self: *const Findings, expr: *const ast.Expr) ?usize {
        return switch (expr.kind) {
            .bytes => |bytes| bytes.len,
            .name => |name| blk: {
                if (self.assignsName(name)) break :blk null;
                var index = self.bytes_bindings.items.len;
                while (index > 0) {
                    index -= 1;
                    const binding = self.bytes_bindings.items[index];
                    if (std.mem.eql(u8, binding.name, name)) break :blk binding.len;
                }
                break :blk null;
            },
            else => null,
        };
    }

    fn preferSlice(self: *Findings, value: *const ast.Expr) !void {
        const method = switch (value.kind) {
            .method => |method| method,
            else => return,
        };
        if (!std.mem.eql(u8, method.name, "slice")) return;
        if (self.analysis.facts.types[method.receiver.id] != .bytes) return;
        const replacement = (try self.byteSliceReplacement(value)) orelse return;
        try self.diagnostics.append(self.arena, .{
            .severity = .warn,
            .code = "lint.prefer-slice",
            .message = "prefer half-open slicing where bounds are equivalent",
            .label = "offset/count methods have distinct bounds and error behavior",
            .span = value.span,
            .fix_edit = .{ .span = value.span, .replacement = replacement },
            .help = try std.fmt.allocPrint(self.arena, "rewrite equivalent byte slice -> {s}", .{replacement}),
            .primary_marker = '-',
        });
    }

    fn byteSliceReplacement(self: *Findings, expr: *const ast.Expr) !?[]const u8 {
        const method = switch (expr.kind) {
            .method => |method| method,
            else => return null,
        };
        if (!std.mem.eql(u8, method.name, "slice")) return null;
        const receiver = method.receiver;
        if (self.analysis.facts.types[receiver.id] != .bytes) return null;
        if (method.args.len > 2) return null;
        var offset: ?*const ast.Expr = null;
        var length: ?*const ast.Expr = null;
        for (method.args, 0..) |arg, index| {
            if (arg.kind == .spread or arg.kind == .named_spread) return null;
            if (index == 0 and offset == null) {
                offset = arg;
            } else if (index == 1 and length == null) {
                length = arg;
            } else return null;
        }
        for (method.named) |arg| {
            if (arg.value.kind == .spread or arg.value.kind == .named_spread) return null;
            if (std.mem.eql(u8, arg.name, "offset") and offset == null) {
                offset = arg.value;
            } else if (std.mem.eql(u8, arg.name, "length") and length == null) {
                length = arg.value;
            } else return null;
        }
        const offset_expr = offset orelse return null;
        const constant_offset: ?i64 = switch (offset_expr.kind) {
            .int => |value| if (value >= 0) value else null,
            else => null,
        };
        const postfix_receiver = switch (receiver.kind) {
            .name, .bytes, .call, .method, .field, .index, .slice => true,
            else => false,
        };
        const bounds: ?[]const u8 = if (constant_offset) |offset_value| switch (offset_value) {
            0 => if (length) |length_expr| blk: {
                switch (length_expr.kind) {
                    .int => |count| {
                        if (count < 0) break :blk null;
                        break :blk try std.fmt.allocPrint(self.arena, "..{d}", .{count});
                    },
                    .method => |len_method| {
                        if (len_method.args.len == 0 and len_method.named.len == 0 and
                            std.mem.eql(u8, len_method.name, "len") and receiver.kind == .name and
                            len_method.receiver.kind == .name and
                            std.mem.eql(u8, receiver.kind.name, len_method.receiver.kind.name))
                        {
                            break :blk "..";
                        }
                        break :blk try self.literalByteSliceBounds(receiver, 0, length);
                    },
                    else => break :blk try self.literalByteSliceBounds(receiver, 0, length),
                }
            } else "..",
            else => try self.literalByteSliceBounds(receiver, offset_value, length),
        } else null;
        const valid = if (bounds) |bound| blk: {
            if (!postfix_receiver) break :blk null;
            if (fmt.containsComment(self.source.slice(expr.span))) break :blk null;
            break :blk bound;
        } else null;
        const selected = valid orelse return null;
        const receiver_text = if (receiver.kind == .method)
            (try self.byteSliceReplacement(receiver)) orelse self.source.slice(receiver.span)
        else
            self.source.slice(receiver.span);
        const value = try std.fmt.allocPrint(self.arena, "{s}[{s}]", .{ receiver_text, selected });
        return value;
    }

    fn literalByteSliceBounds(self: *Findings, base: *const ast.Expr, offset: i64, length: ?*const ast.Expr) !?[]const u8 {
        const size_usize = self.provenByteLength(base) orelse return null;
        const size = std.math.cast(i64, size_usize) orelse return null;
        if (offset < 0 or offset > size) return null;
        const length_expr = length orelse {
            const value = try std.fmt.allocPrint(self.arena, "{d}..", .{offset});
            return value;
        };
        switch (length_expr.kind) {
            .int => |count| {
                if (count < 0) return null;
                const sum = if (count > std.math.maxInt(i64) - offset) std.math.maxInt(i64) else offset + count;
                const value = try std.fmt.allocPrint(self.arena, "{d}..{d}", .{ offset, @min(sum, size) });
                return value;
            },
            .binary => |binary| {
                if (binary.op != .sub or binary.rhs.kind != .int or binary.rhs.kind.int != offset) return null;
                const len_receiver = switch (binary.lhs.kind) {
                    .method => |len_method| if (len_method.args.len == 0 and len_method.named.len == 0 and
                        std.mem.eql(u8, len_method.name, "len")) len_method.receiver else return null,
                    else => return null,
                };
                if (base.kind != .name or len_receiver.kind != .name or
                    !std.mem.eql(u8, base.kind.name, len_receiver.kind.name)) return null;
                const value = try std.fmt.allocPrint(self.arena, "{d}..", .{offset});
                return value;
            },
            else => return null,
        }
    }

    fn recordExtraction(self: *Findings, stmt: *const ast.Stmt) !?RecordExtraction {
        if (stmt.kind != .let) return null;
        const binding = stmt.kind.let;
        if (binding.ty != null or binding.fields != null or binding.mutable or binding.constant) return null;
        const binding_name = binding.name orelse return null;
        if (std.mem.eql(u8, binding_name, "_")) return null;
        var value = binding.value;
        var reversed: std.ArrayList([]const u8) = .empty;
        const view = self.analysis.facts.table.view();
        while (value.kind == .field) {
            const field = value.kind.field;
            if (field.access != .direct) return null;
            const base_ty = self.analysis.facts.types[field.target.id];
            if (!view.isRecord(base_ty)) return null;
            if (view.field(base_ty, field.name) == null) return null;
            try reversed.append(self.arena, field.name);
            value = field.target;
        }
        if (reversed.items.len == 0) return null;
        const root = switch (value.kind) {
            .name => |name| name,
            else => return null,
        };
        if (std.mem.eql(u8, root, binding_name)) return null;
        const path = try self.arena.alloc([]const u8, reversed.items.len);
        for (reversed.items, 0..) |name, idx| path[reversed.items.len - 1 - idx] = name;
        return .{ .root = root, .path = path, .binding = binding_name };
    }

    fn preferRecordDestructuring(self: *Findings, statements: []const *const ast.Stmt) !void {
        var index: usize = 0;
        while (index < statements.len) {
            const first = (try self.recordExtraction(statements[index])) orelse {
                index += 1;
                continue;
            };
            const start = index;
            var entries: std.ArrayList(RecordExtraction) = .empty;
            try entries.append(self.arena, first);
            index += 1;
            while (index < statements.len) {
                const next = (try self.recordExtraction(statements[index])) orelse break;
                if (!std.mem.eql(u8, next.root, first.root)) break;
                var conflict = false;
                for (entries.items) |entry| {
                    if (std.mem.eql(u8, entry.binding, next.root) or std.mem.eql(u8, entry.binding, next.binding)) {
                        conflict = true;
                        break;
                    }
                }
                if (conflict) break;
                try entries.append(self.arena, next);
                index += 1;
            }
            if (entries.items.len < 2) continue;
            var span = Span{ .start = statements[start].span.start, .end = statements[index - 1].span.end };
            var suffix: []const u8 = "";
            if (span.end < self.source.text.len and self.source.text[span.end] == '\n') {
                span.end += 1;
                suffix = "\n";
            }
            const raw = self.source.slice(span);
            if (fmt.containsComment(raw)) continue;
            const pattern = (try recordDestructuringTarget(self.arena, entries.items, 0)) orelse continue;
            const replacement = try std.fmt.allocPrint(self.arena, "let {s} = {s}{s}", .{ pattern, first.root, suffix });
            try self.diagnostics.append(self.arena, .{
                .severity = .warn,
                .code = "lint.prefer-record-destructuring",
                .message = "adjacent record field bindings can destructure their source",
                .label = "these fields come from the same checked record binding",
                .span = span,
                .fix_edit = .{ .span = span, .replacement = replacement },
                .help = try std.fmt.allocPrint(self.arena, "bind the selected record fields together -> {s}", .{replacement}),
                .primary_marker = '-',
            });
        }
    }

    fn preferSignatureCli(self: *Findings, statements: []const *const ast.Stmt) !void {
        if (self.check_failed or statements.len == 0) return;
        const first = statements[0];
        const leading = std.mem.trimStart(u8, self.source.text[self.source.files[self.file_index].start..first.span.start], " \t\r\n");
        if (std.mem.startsWith(u8, leading, "##!")) return;
        for (statements) |stmt| {
            switch (stmt.kind) {
                .func => |function| if (function.exported) return,
                .type_decl => |declaration| if (declaration.exported) return,
                else => return,
            }
        }
        for (statements) |stmt| {
            if (stmt.kind != .func) continue;
            const function = stmt.kind.func;
            if (function.cli or function.exported or function.kind != .proc or !std.mem.eql(u8, function.name, "main")) continue;
            if (function.params.len != 1) continue;
            const argv = function.params[0];
            if (!argv.rest) continue;
            const argv_type = argv.ty orelse continue;
            if (!isListStrType(argv_type)) continue;
            if (function.body.stmts.len == 0) continue;
            const binding_stmt = function.body.stmts[0];
            if (binding_stmt.kind != .let) continue;
            const binding = binding_stmt.kind.let;
            const annotation = binding.ty orelse continue;
            const bindings = binding.fields orelse continue;
            if (binding.name != null or annotation.module != null or annotation.optional or annotation.args.len != 0) continue;
            if (bindingFieldsHaveRest(self.source.text, binding_stmt.span, binding.value.span.start)) continue;
            const record_ty = self.analysis.facts.binding_record_types.get(binding_stmt) orelse continue;
            const expected_fields = switch (self.analysis.facts.table.desc(record_ty)) {
                .record => |fields| fields,
                else => continue,
            };
            const try_expr = binding.value;
            if (try_expr.kind != .@"try") continue;
            const method_expr = try_expr.kind.@"try";
            if (method_expr.kind != .method) continue;
            const method = method_expr.kind.method;
            if (method.named.len != 0 or method.args.len != 2) continue;
            if (!std.mem.eql(u8, method.name, "parse") or method.receiver.kind != .name or
                !std.mem.eql(u8, method.receiver.kind.name, "cli")) continue;
            if (method.args[0].kind != .name or !std.mem.eql(u8, method.args[0].kind.name, argv.name)) continue;
            const schema_fields = switch (method.args[1].kind) {
                .record => |fields| fields,
                else => continue,
            };
            const CliParameter = struct { name: []const u8, text: []const u8 };
            var parameters: std.ArrayList(CliParameter) = .empty;
            for (schema_fields) |schema_field| {
                for (parameters.items) |existing| {
                    if (std.mem.eql(u8, existing.name, schema_field.name)) return;
                }
                const descriptor = switch (schema_field.value.kind) {
                    .record => |fields| fields,
                    else => return,
                };
                if (descriptor.len != 3) return;
                var kind_expr: ?*const ast.Expr = null;
                var default_expr: ?*const ast.Expr = null;
                var help_expr: ?*const ast.Expr = null;
                for (descriptor) |entry| {
                    if (std.mem.eql(u8, entry.name, "kind") and kind_expr == null) {
                        kind_expr = entry.value;
                    } else if (std.mem.eql(u8, entry.name, "default") and default_expr == null) {
                        default_expr = entry.value;
                    } else if (std.mem.eql(u8, entry.name, "help") and help_expr == null) {
                        help_expr = entry.value;
                    } else return;
                }
                const kind_value = switch ((kind_expr orelse return).kind) {
                    .string => |value| value,
                    else => return,
                };
                const kind_ty: Type = if (std.mem.eql(u8, kind_value, "Int"))
                    .int
                else if (std.mem.eql(u8, kind_value, "UInt"))
                    .uint
                else if (std.mem.eql(u8, kind_value, "Bool"))
                    .bool
                else if (std.mem.eql(u8, kind_value, "Str"))
                    .str
                else if (std.mem.eql(u8, kind_value, "Path"))
                    .path
                else if (std.mem.eql(u8, kind_value, "Duration"))
                    .duration
                else
                    return;
                const expected_ty = for (expected_fields) |expected| {
                    if (std.mem.eql(u8, expected.name, schema_field.name)) break expected.ty;
                } else return;
                if (expected_ty != kind_ty) return;
                const default_value = default_expr orelse return;
                const default_info = (try self.scalarDefault(default_value)) orelse return;
                if (default_info.ty != expected_ty) return;
                const expected_help = try std.fmt.allocPrint(self.arena, "{s}, default: {s}", .{ kind_value, default_info.help });
                const help_value = switch ((help_expr orelse return).kind) {
                    .string => |value| value,
                    else => return,
                };
                if (!std.mem.eql(u8, help_value, expected_help)) return;
                const text = try std.fmt.allocPrint(self.arena, "{s}: {s} = {s}", .{
                    schema_field.name,
                    kind_value,
                    self.source.slice(default_value.span),
                });
                try parameters.append(self.arena, .{ .name = schema_field.name, .text = text });
            }
            if (parameters.items.len == 0 or parameters.items.len != expected_fields.len or parameters.items.len != bindings.len) continue;
            for (bindings) |field| {
                const target_name = switch (field.target) {
                    .name => |name| name orelse return,
                    .record => return,
                };
                if (!std.mem.eql(u8, target_name, field.name)) return;
                var present = false;
                for (parameters.items) |parameter| {
                    if (std.mem.eql(u8, parameter.name, field.name)) {
                        present = true;
                        break;
                    }
                }
                if (!present) return;
            }
            var i: usize = 1;
            while (i < parameters.items.len) : (i += 1) {
                const current = parameters.items[i];
                var j = i;
                while (j > 0 and std.mem.order(u8, current.name, parameters.items[j - 1].name) == .lt) : (j -= 1) {
                    parameters.items[j] = parameters.items[j - 1];
                }
                parameters.items[j] = current;
            }
            var joined: std.ArrayList(u8) = .empty;
            for (parameters.items, 0..) |parameter, index| {
                if (index != 0) try joined.appendSlice(self.arena, ", ");
                try joined.appendSlice(self.arena, parameter.text);
            }
            const tail_start = skipStatementNewline(self.source.text, binding_stmt.span.end, stmt.span.end);
            const tail = self.source.text[tail_start..stmt.span.end];
            if (std.mem.indexOf(u8, tail, argv.name) != null) continue;
            const header = self.source.text[stmt.span.start..binding_stmt.span.start];
            const open = std.mem.indexOfScalar(u8, header, '(') orelse continue;
            const close = std.mem.indexOfScalarPos(u8, header, open + 1, ')') orelse continue;
            const suffix = std.mem.trimEnd(u8, header[close + 1 ..], " \t\r\n");
            const replacement = try std.fmt.allocPrint(self.arena, "cli main({s}){s}{s}", .{ joined.items, suffix, tail });
            const commented = fmt.containsComment(self.source.slice(stmt.span)) or hasAttachedDoc(self.source.text, self.source.files[self.file_index].start, stmt.span.start);
            try self.diagnostics.append(self.arena, .{
                .severity = .warn,
                .code = "lint.prefer-signature-cli",
                .message = "this literal CLI schema can be represented by its entry signature",
                .span = stmt.span,
                .label = "parameter defaults and generated help match the strict option schema",
                .note = if (commented) "no automatic fix: the entry contains documentation or comments" else null,
                .fix_edit = if (commented) null else .{ .span = stmt.span, .replacement = replacement },
                .help = if (commented) null else try std.fmt.allocPrint(self.arena, "derive the CLI from the signature -> {s}", .{replacement}),
                .primary_marker = '-',
            });
        }
    }

    fn scalarDefault(self: *Findings, expr: *const ast.Expr) !?ScalarDefault {
        return switch (expr.kind) {
            .boolean => |value| .{ .ty = .bool, .help = if (value) "true" else "false" },
            .int => |value| .{ .ty = .int, .help = try std.fmt.allocPrint(self.arena, "{d}", .{value}) },
            .uint => |value| .{ .ty = .uint, .help = try std.fmt.allocPrint(self.arena, "{d}", .{value}) },
            .string => |value| .{ .ty = .str, .help = try std.fmt.allocPrint(self.arena, "\"{s}\"", .{value}) },
            .path => |value| .{ .ty = .path, .help = value },
            .duration => |millis| .{ .ty = .duration, .help = try std.fmt.allocPrint(self.arena, "{d}ms", .{millis}) },
            else => null,
        };
    }

    fn redundantClosesInSequence(self: *Findings, statements: []const *const ast.Stmt) !void {
        if (self.check_failed) return;
        const facts = &self.analysis.facts;
        for (statements, 0..) |defer_stmt, defer_index| {
            if (defer_stmt.kind != .deferred or defer_stmt.kind.deferred.on_error) continue;
            const action = defer_stmt.kind.deferred.body;
            if (action.stmts.len != 1 or action.stmts[0].kind != .expr) continue;
            // `defer { root.close() }` holds a block, which is no close.
            const written = self.source.slice(defer_stmt.span);
            if (std.mem.startsWith(u8, std.mem.trimStart(u8, written["defer".len..], " \t\r\n"), "{")) continue;
            var close_expr = action.stmts[0].kind.expr;
            if (close_expr.kind == .@"try") close_expr = close_expr.kind.@"try";
            if (close_expr.kind != .method) continue;
            const close_method = close_expr.kind.method;
            if (!std.mem.eql(u8, close_method.name, "close") or close_method.args.len != 0 or close_method.named.len != 0) continue;
            if (close_method.receiver.kind != .name) continue;
            const root_name = close_method.receiver.kind.name;
            const deferred_receiver = close_method.receiver;
            var earlier_defer = false;
            for (statements[0..defer_index]) |prior| {
                if (prior.kind == .deferred) {
                    earlier_defer = true;
                    break;
                }
            }
            if (earlier_defer) continue;
            var binding_stmt: ?*const ast.Stmt = null;
            var binding_ref: ?zxsh.check.Ref = null;
            var search = defer_index;
            while (search > 0) {
                search -= 1;
                const candidate = statements[search];
                if (candidate.kind != .let) continue;
                const binding = candidate.kind.let;
                if (binding.fields != null or binding.name == null) continue;
                if (!std.mem.eql(u8, binding.name.?, root_name)) continue;
                const ref = facts.bindings.get(candidate) orelse break;
                if (ref != .local or binding.constant or binding.exported) break;
                if (facts.types[binding.value.id] != .fs_root) break;
                if (!initializesLocalRoot(facts, binding.value)) break;
                binding_stmt = candidate;
                binding_ref = ref;
                break;
            }
            const declaration = binding_stmt orelse continue;
            const ref = binding_ref orelse continue;
            var bad = false;
            scanRootUses(self, statements, ref, deferred_receiver.id, &bad);
            if (bad) continue;
            const span = redundantCloseLineSpan(self.source.text, defer_stmt.span);
            const secondary = try self.arena.alloc(zxsh.diag.Secondary, 1);
            secondary[0] = .{ .span = declaration.span, .label = "this root is registered for scope cleanup" };
            try self.diagnostics.append(self.arena, .{
                .severity = .warn,
                .code = "lint.redundant-close",
                .message = try std.fmt.allocPrint(self.arena, "`{s}.close()` is redundant at scope exit", .{root_name}),
                .span = span,
                .label = "scope cleanup closes this local root after its deferred actions",
                .secondary = secondary,
                .note = "Scope cleanup skips a root that was already explicitly closed.",
                .help = "remove the explicit close and let scope cleanup release the root",
                .fix_edit = .{ .span = span, .replacement = "" },
            });
        }
    }

    fn scanRootUses(self: *Findings, value: anytype, binding: zxsh.check.Ref, deferred_id: u32, bad: *bool) void {
        if (bad.*) return;
        const T = @TypeOf(value);
        if (T == *ast.Expr or T == *const ast.Expr) {
            if (value.kind == .method) {
                const method = value.kind.method;
                if (method.receiver.kind == .name and std.meta.eql(self.analysis.facts.refs[method.receiver.id], binding)) {
                    if (method.receiver.id != deferred_id and !isBorrowedRootMethod(method.name)) {
                        bad.* = true;
                        return;
                    }
                    for (method.args) |arg| self.scanRootUses(arg, binding, deferred_id, bad);
                    for (method.named) |arg| self.scanRootUses(arg.value, binding, deferred_id, bad);
                    return;
                }
            }
            if (value.kind == .name and value.id != deferred_id and std.meta.eql(self.analysis.facts.refs[value.id], binding)) {
                bad.* = true;
                return;
            }
        }
        switch (@typeInfo(T)) {
            .pointer => |pointer| switch (pointer.size) {
                .one => self.scanRootUses(value.*, binding, deferred_id, bad),
                .slice => if (pointer.child != u8) {
                    for (value) |child| self.scanRootUses(child, binding, deferred_id, bad);
                },
                else => {},
            },
            .optional => if (value) |child| self.scanRootUses(child, binding, deferred_id, bad),
            .@"struct" => |structure| inline for (structure.field_names) |field| {
                self.scanRootUses(@field(value, field), binding, deferred_id, bad);
            },
            .@"union" => |info| if (info.tag_type != null) {
                switch (value) {
                    inline else => |child| self.scanRootUses(child, binding, deferred_id, bad),
                }
            },
            else => {},
        }
    }

    /// Whether `return value when condition` was written so, not as an `if` block.
    fn isPostfixGuard(branch: anytype) bool {
        for (branch.then.stmts) |stmt| if (stmt.spelling == .postfix_guard) return true;
        const other = branch.otherwise orelse return false;
        if (other != .block) return false;
        for (other.block.stmts) |stmt| if (stmt.spelling == .postfix_guard) return true;
        return false;
    }

    /// Whether an `if` goes on a chain, `else if`.
    fn isNameByte(byte: u8) bool {
        return std.ascii.isAlphanumeric(byte) or byte == '_';
    }

    fn afterElse(self: *Findings, stmt: *const ast.Stmt) bool {
        const before = std.mem.trimEnd(u8, self.source.text[0..stmt.span.start], " \t\r\n");
        return std.mem.endsWith(u8, before, "else") and (before.len == 4 or !isNameByte(before[before.len - 5]));
    }

    fn preferGuard(self: *Findings, stmt: *const ast.Stmt, branch: anytype) !void {
        if (self.afterElse(stmt)) return;
        if (branch.otherwise != null or branch.comprehension_filter != null or branch.then.stmts.len != 1 or isPostfixGuard(branch)) return;
        if (branch.then.span.start < stmt.span.start + 2) return;
        if (!self.keyed.guard_without_boolean) for (self.diagnostics.items) |finding| {
            if (std.meta.eql(finding.span, stmt.span) and std.mem.eql(u8, finding.code, "lint.boolean-guard")) return;
        };
        const only = branch.then.stmts[0];
        const keyword: []const u8 = switch (only.kind) {
            .@"break", .break_value => "break",
            .@"continue" => "continue",
            .@"return" => "return",
            .yield => "yield",
            else => return,
        };
        const blank = " \t\r\n";
        var condition = std.mem.trim(u8, self.source.text[stmt.span.start + 2 .. branch.then.span.start], blank);
        const negated = branch.cond.kind == .unary and branch.cond.kind.unary.op == .not and condition[0] == '!';
        if (negated) condition = std.mem.trim(u8, condition[1..], blank);
        const word: []const u8 = if (negated) "unless" else "when";
        const action = std.mem.trimEnd(u8, self.source.slice(only.span), blank ++ ";");
        if (!std.mem.startsWith(u8, action, keyword)) return;
        const payload = std.mem.trimStart(u8, action[keyword.len..], blank);
        const run = std.mem.startsWith(u8, payload, "run ") or std.mem.startsWith(u8, payload, "run.");
        const text = if (run) try std.fmt.allocPrint(self.arena, "{s} ({s}) {s} {s}", .{ keyword, payload, word, condition }) else
            try std.fmt.allocPrint(self.arena, "{s} {s} {s}", .{ action, word, condition });
        // The formatter's text tells whether the guard fits on one line.
        const formatted = std.mem.trimEnd(u8, try fmt.layOut(self.arena, text, .{ .width = self.line_width }) orelse return, blank);
        if (std.mem.indexOfScalar(u8, formatted, '\n') != null or scalarCount(formatted) > @min(self.line_width, 88)) return;
        const message = try std.fmt.allocPrint(self.arena, "use `{s} {s}` instead of a single-action `if`", .{ keyword, word });
        const commented = fmt.containsComment(self.source.slice(stmt.span));
        try self.add("lint.prefer-guard", message, "replace with postfix guard", stmt.span, if (commented) null else .{ .span = self.armBlock(stmt) orelse stmt.span, .replacement = formatted });
        const finding = &self.diagnostics.items[self.diagnostics.items.len - 1];
        if (commented) finding.note = "comments inside the branch need a manual rewrite" else
            finding.help = try std.fmt.allocPrint(self.arena, "use `{s} {s}` -> {s}", .{ keyword, word, formatted });
    }

    /// The braces of a match arm that hold only `stmt`: a guard needs none.
    fn armBlock(self: *Findings, stmt: *const ast.Stmt) ?Span {
        const block = self.arm_block orelse return null;
        if (block.stmts[0] != stmt) return null;
        const open = std.mem.trim(u8, self.source.text[block.span.start..stmt.span.start], " \t\r\n");
        const close = std.mem.trim(u8, self.source.text[stmt.span.end..block.span.end], " \t\r\n");
        return if (std.mem.eql(u8, open, "{") and std.mem.eql(u8, close, "}")) block.span else null;
    }

    /// Whether removing an unread binding of this type could end something
    /// earlier. Records, errors and callables count, as in Rust.
    fn mayHoldResource(table: anytype, ty: Type) bool {
        if (ty.isScalar()) return false;
        switch (ty) {
            .null, .unit, .process_status, .env_path_list, .command => return false,
            else => {},
        }
        return switch (table.desc(ty)) {
            .bounded => false,
            .list, .nonempty, .set, .optional => |item| mayHoldResource(table, item),
            .map => |map| mayHoldResource(table, map.key) or mayHoldResource(table, map.value),
            .@"union" => |members| for (members) |member| {
                if (mayHoldResource(table, member)) break true;
            } else false,
            else => true,
        };
    }


    fn pathConstructor(self: *Findings, span: Span, operand: *const ast.Expr) !void {
        const literal = operand.kind == .string or operand.kind == .fstring;
        const replacement = if (fmt.containsComment(self.source.slice(span))) null else try self.pathConstructorReplacement(operand);
        try self.add("lint.path-constructor", if (literal) "prefer path literal syntax for path construction" else "prefer p-string interpolation over `Path(...)`", "use path string syntax instead", span, if (replacement) |value| .{ .span = span, .replacement = value } else null);
        const diagnostic = &self.diagnostics.items[self.diagnostics.items.len - 1];
        diagnostic.note = "`Path(...)` remains a cast, but p-strings are the preferred path syntax";
        if (replacement) |value| diagnostic.help = try std.fmt.allocPrint(self.arena, "replace with path string -> {s}", .{value});
    }

    fn pathConstructorReplacement(self: *Findings, operand: *const ast.Expr) !?[]const u8 {
        const source = self.source.slice(operand.span);
        const facts = &self.analysis.facts;
        if (operand.kind == .method and facts.builtins[operand.id] == .path_display) return self.source.slice(operand.kind.method.receiver.span);
        switch (operand.kind) {
            .string => return try std.fmt.allocPrint(self.arena, "p{s}", .{source}),
            .fstring => |parts| {
                if (parts.len == 1 and parts[0] == .expr) {
                    const inner = parts[0].expr;
                    if (inner.kind == .method and facts.builtins[inner.id] == .path_display) return self.source.slice(inner.kind.method.receiver.span);
                    return if (facts.types[inner.id] == .path) self.source.slice(inner.span) else null;
                }
                if (!std.mem.startsWith(u8, source, "f\"")) return null;
                for (parts) |part| if (part == .expr) switch (facts.types[part.expr.id]) {
                    .str, .bool, .int, .float, .duration, .path => {},
                    else => return null,
                };
                return try std.fmt.allocPrint(self.arena, "fp{s}", .{source[1..]});
            },
            else => {},
        }
        if (std.mem.indexOfAny(u8, source, "\r\n") != null) return null;
        return if (std.mem.startsWith(u8, source, "{"))
            try std.fmt.allocPrint(self.arena, "fp\"{{ {s} }}\"", .{source})
        else
            try std.fmt.allocPrint(self.arena, "fp\"{{{s}}}\"", .{source});
    }

    /// Whether the `?` that ends `expr` is written as part of a `?.` hop.
    fn guardsNextHop(self: *Findings, expr: *const ast.Expr) bool {
        return expr.kind == .@"try" and std.mem.endsWith(u8, self.source.slice(expr.span), "?") and
            std.mem.startsWith(u8, self.source.text[expr.span.end..], ".");
    }

    fn propagatedConversion(self: *Findings, expr: *const ast.Expr, inner: *const ast.Expr) !void {
        if (inner.kind != .method or inner.kind.method.conversion or self.guardsNextHop(expr)) return;
        const m = inner.kind.method;
        if (m.named.len != 0) return;
        const facts = &self.analysis.facts;
        var operand: *const ast.Expr = m.receiver;
        const builtin = facts.builtins[inner.id];
        const path = facts.host_calls.get(inner.id) == @as(?host.Call, .path_parse_bytes);
        const target: Type = if (path) .path else switch (builtin) {
            .str_parse_int => .int,
            .str_parse_uint, .any_require => .uint,
            .str_parse_float => .float,
            .bytes_utf8 => .str,
            else => return,
        };
        const expected: Type = if (path) source_type: {
            if (m.args.len != 1) return;
            operand = m.args[0];
            if (operand.kind == .method and facts.builtins[operand.id] == .bytes_from_text and operand.kind.method.args.len == 1 and operand.kind.method.named.len == 0) {
                operand = operand.kind.method.args[0];
                break :source_type .str;
            }
            break :source_type .bytes;
        } else if (builtin == .any_require) source_type: {
            if (!std.mem.eql(u8, m.name, "require") or m.args.len != 1 or
                !std.mem.eql(u8, self.source.slice(m.args[0].span), "UInt") or facts.types[expr.id] != .uint) return;
            break :source_type .int;
        } else source_type: {
            if (m.args.len != 0) return;
            // `x?.utf8()?` is a guarded call on the `Result`, not a call on its value.
            if (self.guardsNextHop(operand)) return;
            // `parse_int_decimal` and `parse_uint_positive` accept less than `as` does.
            if (!std.mem.eql(u8, m.name, switch (builtin) {
                .str_parse_int => "parse_int",
                .str_parse_uint => "parse_uint",
                .str_parse_float => "parse_float",
                else => "utf8",
            })) return;
            break :source_type if (target == .str) .bytes else .str;
        };
        if (facts.types[operand.id] != expected) return;
        const name = try facts.table.name(self.arena, target);
        const from = try facts.table.name(self.arena, expected);
        const raw = self.source.slice(expr.span);
        const inside = operand.span.start >= expr.span.start and operand.span.end <= expr.span.end;
        const spelled = inside and (path or std.mem.startsWith(u8, self.source.text[operand.span.end..expr.span.end], "."));
        const edit: ?Edit = if (spelled and std.mem.indexOfScalar(u8, raw, '\n') == null and !fmt.containsComment(raw)) edit: {
            break :edit .{
                .span = expr.span,
                .replacement = if (path)
                    try std.fmt.allocPrint(self.arena, "(({s}) as {s})", .{ self.source.slice(operand.span), name })
                else
                    try std.fmt.allocPrint(self.arena, "({s} as {s})", .{ self.source.slice(operand.span), name }),
            };
        } else null;
        try self.add("lint.prefer-as-conversion",
            try std.fmt.allocPrint(self.arena, "prefer `as {s}` over the propagated operation it names", .{name}),
            try std.fmt.allocPrint(self.arena, "this converts {s} to {s} and propagates a failure; write `... as {s}`", .{ from, name, name }),
            expr.span, edit);
        const shown = (edit orelse return).replacement;
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "convert with `as {s}` -> {s}", .{ name, if (self.keepsConversionGroup(expr.span)) shown else shown[1 .. shown.len - 1] });
    }

    /// Whether a conversion at `span` stays in parentheses: under a prefix
    /// operator, or where it is in parentheses already.
    fn keepsConversionGroup(self: *const Findings, span: Span) bool {
        const text = self.source.text;
        if (span.start == 0) return false;
        if (text[span.start - 1] == '-' or text[span.start - 1] == '!') return true;
        const before = std.mem.trimEnd(u8, text[0..span.start], " \t");
        const after = std.mem.trimStart(u8, text[span.end..], " \t");
        if (!std.mem.endsWith(u8, before, "(") or !std.mem.startsWith(u8, after, ")")) return false;
        if (before.len == 1) return true;
        const callee = before[before.len - 2];
        return !(std.ascii.isAlphanumeric(callee) or callee == '_' or callee == ')' or callee == ']');
    }

    fn patternSubject(self: *Findings, subject: *const ast.Expr) ![]const u8 {
        const text = self.source.slice(subject.span);
        return switch (subject.kind) {
            .name, .call, .method, .field, .paren => text,
            else => std.fmt.allocPrint(self.arena, "({s})", .{text}),
        };
    }

    fn braced(self: *Findings, span: Span) ![]const u8 {
        const text = self.source.slice(span);
        if (std.mem.startsWith(u8, text, "{")) return text;
        return std.fmt.allocPrint(self.arena, "{{ {s} }}", .{text});
    }

    fn preferOptionalPostfix(self: *Findings, expr: *const ast.Expr) !void {
        if (expr.kind != .if_expr) return;
        const branch = expr.kind.if_expr;
        const cond = unparenLocal(branch.cond);
        if (cond.kind != .binary) return;
        const comparison = cond.kind.binary;
        if (comparison.op != .eq and comparison.op != .ne) return;
        // An `else if` makes both conditions branches of one choice.
        if (std.mem.endsWith(u8, std.mem.trimEnd(u8, self.source.text[0..expr.span.start], " \t\r\n"), "else")) return;
        if (singleBranchExpr(branch.otherwise)) |next| if (next.kind == .if_expr and
            std.mem.endsWith(u8, std.mem.trimEnd(u8, self.source.text[0..next.span.start], " \t\r\n"), "else")) return;
        const left = unparenLocal(comparison.lhs);
        const right = unparenLocal(comparison.rhs);
        const receiver = if (right.kind == .null) left else if (left.kind == .null) right else return;
        if (receiver.kind != .name) return;
        const name = receiver.kind.name;
        if (self.assignsName(name)) return;
        const facts = &self.analysis.facts;
        if (!facts.table.view().isOptional(facts.types[receiver.id])) return;
        const present_block = if (comparison.op == .eq) branch.otherwise else branch.then;
        const absent_block = if (comparison.op == .eq) branch.then else branch.otherwise;
        const present = singleBranchExpr(present_block) orelse return;
        const absent = singleBranchExpr(absent_block) orelse return;
        const present_core = unparenLocal(present);
        const present_ty = facts.types[present_core.id];
        if (present_ty == .poison or present_ty == .null or present_ty == .any or facts.table.isOpen(present_ty)) return;
        const absent_core = unparenLocal(absent);
        const absent_is_null = absent_core.kind == .null;
        if (!absent_is_null) {
            if (facts.table.view().isOptional(present_ty)) return;
            if (facts.types[absent_core.id] != present_ty) return;
        }
        const insertion: u32 = switch (present_core.kind) {
            .field => |field| blk: {
                if (field.access != .direct) return;
                break :blk field.target.span.end;
            },
            .method => |method| method.receiver.span.end,
            .index => |index| blk: {
                if (index.access != .direct) return;
                break :blk index.target.span.end;
            },
            .slice => |slice| blk: {
                if (slice.access != .direct) return;
                break :blk slice.target.span.end;
            },
            else => return,
        };
        if (present_core.span.start > insertion or insertion > present_core.span.end) return;
        const base = self.source.text[present_core.span.start..insertion];
        if (!std.mem.eql(u8, base, name)) return;
        if (fmt.containsComment(self.source.slice(expr.span))) return;
        const after = self.source.text[insertion..present_core.span.end];
        const fallback = self.source.slice(absent_core.span);
        const atomic_fallback = switch (absent_core.kind) {
            .int, .float, .string, .boolean, .null, .name, .regex, .path, .call, .method, .field, .index, .slice, .@"try", .paren => true,
            else => false,
        };
        const replacement = if (absent_is_null)
            try std.fmt.allocPrint(self.arena, "{s}?{s}", .{ base, after })
        else if (atomic_fallback)
            try std.fmt.allocPrint(self.arena, "{s}?{s} ?? {s}", .{ base, after, fallback })
        else
            try std.fmt.allocPrint(self.arena, "{s}?{s} ?? ({s})", .{ base, after, fallback });
        try self.add("lint.prefer-optional-postfix", "explicit null branch can use a guarded postfix", "guard the receiver and retain the lazy fallback", expr.span, .{ .span = expr.span, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "use guarded postfix and fallback -> {s}", .{replacement});
    }

    fn probeRegexLiteral(self: *Findings, pattern: []const u8, replacement: []const u8) !bool {
        const candidate_text = try std.fmt.allocPrint(self.arena, "let prepared = {s}\n", .{replacement});
        var state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer state.deinit();
        var candidate: zxsh.Analysis = undefined;
        const prepared = zxsh.prepareStandaloneAnalyzed(state.allocator(), "regex-probe.xsh", candidate_text, .lint, &candidate) catch return false;
        if (prepared != .program) return false;
        if (candidate.entry.stmts.len != 1 or candidate.entry.stmts[0].kind != .let) return false;
        const value = unparenLocal(candidate.entry.stmts[0].kind.let.value);
        if (value.kind != .regex) return false;
        return std.mem.eql(u8, value.kind.regex, pattern);
    }

    fn preferRegexLiteral(self: *Findings, expr: *const ast.Expr) !void {
        if (self.regex_recovery_context) return;
        if (expr.kind != .@"try" or expr.guarded_method_span != null) return;
        const inner = expr.kind.@"try";
        if (inner.kind != .method) return;
        const method = inner.kind.method;
        if (method.receiver.kind != .name or !std.mem.eql(u8, method.receiver.kind.name, "regex") or !std.mem.eql(u8, method.name, "compile")) return;
        if (self.analysis.facts.host_calls.get(inner.id) != @as(?host.Call, .regex_compile)) return;
        if (self.analysis.facts.types[expr.id] != .regex) return;
        const argument = if (method.args.len == 1 and method.named.len == 0)
            method.args[0]
        else if (method.args.len == 0 and method.named.len == 1 and std.mem.eql(u8, method.named[0].name, "pattern"))
            method.named[0].value
        else
            return;
        const value = unparenLocal(argument);
        if (value.kind != .string) return;
        const pattern = value.kind.string;
        const replacement = if (std.mem.indexOfScalar(u8, pattern, '"') == null and std.mem.indexOfAny(u8, pattern, "\r\n") == null)
            try std.fmt.allocPrint(self.arena, "rx\"{s}\"", .{pattern})
        else
            try std.fmt.allocPrint(self.arena, "rx\"\"\"{s}\"\"\"", .{pattern});
        if (!try self.probeRegexLiteral(pattern, replacement)) return;
        const comments = fmt.containsComment(self.source.text[expr.span.start..value.span.start]) or
            fmt.containsComment(self.source.text[value.span.end..expr.span.end]);
        if (comments) {
            try self.add("lint.prefer-regex-literal", "prepare static regex patterns with a literal", "this validated pattern is directly propagated", expr.span, null);
            self.diagnostics.items[self.diagnostics.items.len - 1].note = "no automatic fix: the call contains comments";
        } else {
            try self.add("lint.prefer-regex-literal", "prepare static regex patterns with a literal", "this validated pattern is directly propagated", expr.span, .{ .span = expr.span, .replacement = replacement });
            self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "use a prepared regex literal -> {s}", .{replacement});
        }
    }

    fn preferYieldDelegation(self: *Findings, stmt: *const ast.Stmt, loop: @FieldType(ast.Stmt.Kind, "for")) !void {
        const function = self.function orelse return;
        const info = self.analysis.facts.funcs[function];
        if (info.decl.kind != .stream) return;
        const expected = info.stream_item orelse return;
        if (loop.pipeline or loop.comprehension != null) return;
        const binding = switch (loop.binding) {
            .name => |name| name,
            .record => return,
        };
        if (loop.body.stmts.len != 1) return;
        const only = loop.body.stmts[0];
        if (only.kind != .yield) return;
        const yielded = only.kind.yield;
        if (yielded.splice) return;
        const value = unparenLocal(yielded.value);
        if (value.kind != .name or !std.mem.eql(u8, value.kind.name, binding)) return;
        const iterable = unparenLocal(loop.iterable);
        switch (iterable.kind) {
            .pipeline, .aggregate_pipeline, .sort_pipeline, .count_pipeline, .key_pipeline, .shape_pipeline, .parallel_pipeline, .fold_pipeline, .reduce_by, .table_print, .buffer_adapter, .collect_stream, .take_stream => return,
            else => {},
        }
        const facts = &self.analysis.facts;
        const iterable_ty = facts.types[loop.iterable.id];
        const item = switch (facts.table.desc(iterable_ty)) {
            .list => |element| element,
            .stream => |element| element,
            else => return,
        };
        if (item == .any or facts.table.desc(item) == .variable) return;
        if (facts.table.desc(expected) == .variable or item != expected) return;
        if (fmt.containsComment(self.source.slice(stmt.span))) return;
        const source_text = self.source.slice(iterable.span);
        const wrapped = if (std.mem.indexOfScalar(u8, source_text, '\n') != null)
            try std.fmt.allocPrint(self.arena, "({s})", .{source_text})
        else
            source_text;
        const replacement = try std.fmt.allocPrint(self.arena, "yield @{s}", .{wrapped});
        try self.add("lint.prefer-yield-delegation", "delegate a transparent forwarding loop with `yield @`", "this loop only yields its current item", stmt.span, .{ .span = stmt.span, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "delegate the iterable -> {s}", .{replacement});
    }

    fn errorFallbackBlock(self: *Findings, expr: *const ast.Expr) !void {
        if (expr.kind != .result_match_values) return;
        const result_match = expr.kind.result_match_values;
        if (result_match.arms.len != 2) return;
        const first = result_match.arms[0];
        const second = result_match.arms[1];
        const ok_arm, const err_arm = if (first.pattern == .ok and second.pattern == .err)
            .{ first, second }
        else if (first.pattern == .err and second.pattern == .ok)
            .{ second, first }
        else
            return;
        const success_binding = ok_arm.binding orelse return;
        var identity = false;
        const success_core = unparenLocal(ok_arm.value);
        if (success_core.kind == .name and std.mem.eql(u8, success_core.kind.name, success_binding.name)) {
            identity = true;
        } else if (success_core.kind == .block and success_core.kind.block.stmts.len == 1) {
            const only = success_core.kind.block.stmts[0];
            if (only.kind == .expr) {
                const tail = unparenLocal(only.kind.expr);
                if (tail.kind == .name and std.mem.eql(u8, tail.kind.name, success_binding.name)) identity = true;
            }
        }
        if (!identity) return;
        const error_name = if (err_arm.binding) |binding| binding.name else "_";
        if (error_name.len != 0 and std.ascii.isUpper(error_name[0])) return;
        const facts = &self.analysis.facts;
        const subject_ty = facts.types[result_match.value.id];
        const success_ty: Type = switch (facts.table.desc(subject_ty)) {
            .result => |item| item,
            .typed_result => |typed| typed.item,
            else => return,
        };
        if (success_ty == .any or facts.table.isOpen(success_ty) or typeContainsAny(facts.table, success_ty, 0)) return;
        if (facts.types[expr.id] != success_ty) return;
        if (fmt.containsComment(self.source.slice(expr.span))) return;
        const subject_text = self.source.slice(result_match.value.span);
        const subject = switch (result_match.value.kind) {
            .name, .call, .method, .field, .index, .@"try" => subject_text,
            else => try std.fmt.allocPrint(self.arena, "({s})", .{subject_text}),
        };
        const handler = err_arm.value;
        const indent = lineIndentSpaces(self.source.text, expr.span.start);
        var handler_text: []const u8 = undefined;
        // An `if` whose branches all leave is a block without braces.
        if (handler.kind == .block and std.mem.startsWith(u8, self.source.slice(handler.kind.block.span), "{")) {
            const raw = self.source.slice(handler.kind.block.span);
            const removed = lineIndentSpaces(self.source.text, handler.span.start) -| indent;
            var body: std.ArrayList(u8) = .empty;
            var lines = std.mem.splitScalar(u8, raw[1..], '\n');
            var first_line = true;
            while (lines.next()) |line| {
                var trim: usize = 0;
                if (!first_line) try body.append(self.arena, '\n');
                while (!first_line and trim < line.len and trim < removed and line[trim] == ' ') trim += 1;
                first_line = false;
                try body.appendSlice(self.arena, line[trim..]);
            }
            handler_text = try std.fmt.allocPrint(self.arena, "{{ |{s}|{s}", .{ error_name, body.items });
        } else {
            const handler_source = self.source.slice(handler.span);
            const inner_indent = try self.arena.alloc(u8, indent + 2);
            @memset(inner_indent, ' ');
            const base_indent = try self.arena.alloc(u8, indent);
            @memset(base_indent, ' ');
            handler_text = try std.fmt.allocPrint(self.arena, "{{ |{s}|\n{s}{s}\n{s}}}", .{ error_name, inner_indent, handler_source, base_indent });
        }
        const replacement = try std.fmt.allocPrint(self.arena, "{s} ?? {s}", .{ subject, handler_text });
        try self.add("lint.error-fallback-block", "identity success match can use an error fallback block", "retain the lazy error handler with `??`", expr.span, .{ .span = expr.span, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "use an error fallback block -> {s}", .{replacement});
    }

    fn deferBlockHelpers(self: *Findings, statements: []const *const ast.Stmt) !void {
        for (statements) |helper_stmt| {
            if (helper_stmt.kind != .func) continue;
            const definition = helper_stmt.kind.func;
            if (definition.kind != .proc or definition.params.len != 0) continue;
            if (definition.effects == null or definition.effects.?.len != 0) continue;
            const ret = definition.ret orelse continue;
            if (ret.module != null or ret.optional or ret.args.len != 0 or !std.mem.eql(u8, ret.name, "Unit")) continue;
            const body = definition.body;
            if (body.stmts.len == 0) continue;
            var body_is_literal_output = true;
            for (body.stmts) |item| {
                if (item.kind != .command) {
                    body_is_literal_output = false;
                    break;
                }
                const command = item.kind.command;
                if (command.kind != .print and command.kind != .eprint) {
                    body_is_literal_output = false;
                    break;
                }
                if (command.try_operand != null or command.overlays.len != 0 or command.redirects.len != 0 or
                    command.timeout != null or command.accept != null or command.cpumax != null or
                    command.grouped or command.flush or command.stream_bytes)
                {
                    body_is_literal_output = false;
                    break;
                }
                for (command.words) |word| {
                    if (word.splice) {
                        body_is_literal_output = false;
                        break;
                    }
                    for (word.parts) |part| if (part != .text) {
                        body_is_literal_output = false;
                        break;
                    };
                    if (!body_is_literal_output) break;
                }
                if (!body_is_literal_output) break;
            }
            if (!body_is_literal_output) continue;
            if (identifierReferenceCount(self.source.text, definition.name, definition.name_span) != 1) continue;
            var deferred: ?*const ast.Stmt = null;
            for (statements) |candidate| {
                if (candidate.kind != .deferred or candidate.kind.deferred.on_error) continue;
                const action = candidate.kind.deferred.body;
                if (action.stmts.len != 1 or action.stmts[0].kind != .expr) continue;
                const call = action.stmts[0].kind.expr;
                if (call.kind != .call) continue;
                if (!std.mem.eql(u8, call.kind.call.callee, definition.name) or call.kind.call.args.len != 0 or call.kind.call.named.len != 0) continue;
                if (self.analysis.facts.types[call.id] != .unit) continue;
                deferred = candidate;
                break;
            }
            const deferred_stmt = deferred orelse continue;
            if (fmt.containsComment(self.source.slice(helper_stmt.span))) continue;
            const prefix = std.mem.trimEnd(u8, self.source.text[0..helper_stmt.span.start], " \t\r\n");
            const last_line = if (std.mem.lastIndexOfScalar(u8, prefix, '\n')) |at| prefix[at + 1 ..] else prefix;
            if (std.mem.startsWith(u8, std.mem.trimStart(u8, last_line, " \t\r"), "#")) continue;
            const body_text = self.source.slice(body.span);
            const defer_text = try std.fmt.allocPrint(self.arena, "defer {s}\n", .{body_text});
            const edits = try self.arena.alloc(zxsh.diag.SourceEdit, 2);
            edits[0] = .{ .span = deferred_stmt.span, .replacement = defer_text };
            edits[1] = .{ .span = helper_stmt.span, .replacement = "" };
            try self.diagnostics.append(self.arena, .{
                .severity = .warn,
                .code = "lint.prefer-defer-block",
                .message = "use a deferred block for this single-use literal cleanup helper",
                .label = "register the cleanup body directly",
                .span = deferred_stmt.span,
                .fix_edits = edits,
                .primary_marker = '-',
            });
        }
    }

    fn redundantPropagation(self: *Findings, expr: *const ast.Expr, site: enum { statement, deferred, condition }, grouped: bool) !void {
        const inner = expr.kind.@"try";
        if (inner.span.end >= expr.span.end) return;
        const question: Span = .{ .start = inner.span.end, .end = expr.span.end };
        const text = self.source.slice(question);
        if (!std.mem.eql(u8, std.mem.trimStart(u8, text, " \t"), "?")) return;
        const message = switch (site) {
            .statement => "`?` on a statement that already propagates its failure",
            .deferred => "`?` on a deferred action that already fails with its `Result`",
            .condition => "`?` on a condition that already propagates its failure",
        };
        const label = switch (site) {
            .statement => "a statement-position `Result[Unit]` propagates without `?`",
            .deferred => "a deferred `Result[Unit]` fails its action without `?`",
            .condition => "a `Result[Bool]` condition propagates without `?`",
        };
        try self.add("lint.redundant-propagation", message, label, question, if (grouped) null else .{ .span = question, .replacement = "" });
        if (!grouped) self.diagnostics.items[self.diagnostics.items.len - 1].help = "remove `?`";
    }

    fn conditionPropagation(self: *Findings, condition: *const ast.Expr) error{OutOfMemory}!void {
        const expr = unparenLocal(condition);
        switch (expr.kind) {
            .unary => |unary| if (unary.op == .not) try self.conditionPropagation(unary.operand),
            .binary => |binary| if (binary.op == .@"and" or binary.op == .@"or") {
                try self.conditionPropagation(binary.lhs);
                try self.conditionPropagation(binary.rhs);
            },
            .@"try" => |inner| {
                const facts = &self.analysis.facts;
                const ty = facts.types[inner.id];
                const desc = facts.table.desc(ty);
                // A builtin that fails by itself already has the type of its value.
                const condition_type = ty == .bool or (desc == .result and desc.result == .bool) or (desc == .typed_result and desc.typed_result.item == .bool);
                if (condition_type and self.propagates())
                    try self.redundantPropagation(expr, .condition, condition != expr);
            },
            else => {},
        }
    }

    fn preferPropagation(self: *Findings, stmt: *const ast.Stmt) !void {
        if (!self.statement_path or self.check_failed) return;
        const facts = &self.analysis.facts;
        const info = &facts.funcs[self.function orelse return];
        const m = stmt.kind.result_match;
        const failure = m.error_binding orelse return;
        const failed = onlyStatement(m.failure);
        const succeeded = onlyStatement(m.success);
        if (m.success_pattern_span == null or failed.kind != .@"return" or failed.spelling != .plain) return;
        const returned = unparenLocal(failed.kind.@"return" orelse return);
        if (returned.kind != .call) return;
        const call = returned.kind.call;
        if (!std.mem.eql(u8, call.callee, "Err") or call.args.len != 1 or call.named.len != 0 or
            !exprIsDirectName(unparenLocal(call.args[0]), failure.name)) return;
        const desc = facts.table.desc(facts.types[m.value.id]);
        if (desc != .result and desc != .typed_result) return;
        const prefix: []const u8 = switch (succeeded.kind) {
            .assign => |assignment| blk: {
                if (succeeded.spelling != .plain or assignment.op != .set or assignment.target != null or
                    std.mem.eql(u8, assignment.name, m.success_name) or
                    !exprIsDirectName(unparenLocal(assignment.value), m.success_name)) return;
                break :blk try std.fmt.allocPrint(self.arena, "{s} = ", .{assignment.name});
            },
            .expr => |expr| blk: {
                if (!std.mem.eql(u8, m.success_name, "_") or expr.kind != .block or expr.kind.block.stmts.len != 0) return;
                break :blk if (self.isResultUnitType(facts.types[m.value.id])) "" else "let _ = ";
            },
            else => return,
        };
        try self.add("lint.prefer-propagation", "this `match` only returns the `Err` it was given",
            "`?` continues on `Ok` and propagates the same `Err`", m.value.span, null);
        const effects = info.declared orelse info.effects;
        if (info.decl.kind != .pure and (!effects.contains(.@"error") or info.unknown_effect_chain.len != 0)) return;
        if ((m.value.kind != .call and m.value.kind != .method) or fmt.containsComment(self.source.slice(stmt.span))) return;
        const replacement = try std.fmt.allocPrint(self.arena, "{s}{s}?", .{ prefix, self.expressionText(m.value) });
        const diagnostic = &self.diagnostics.items[self.diagnostics.items.len - 1];
        diagnostic.fix_edit = .{ .span = stmt.span, .replacement = replacement };
        diagnostic.help = try std.fmt.allocPrint(self.arena, "propagate with `?` -> {s}", .{replacement});
    }

    /// The one statement of an arm in braces, or the arm.
    fn onlyStatement(arm: *const ast.Stmt) *const ast.Stmt {
        if (arm.kind != .expr or arm.kind.expr.kind != .block) return arm;
        const stmts = arm.kind.expr.kind.block.stmts;
        return if (stmts.len == 1) stmts[0] else arm;
    }

    fn simpleAssertionArg(expr: *const ast.Expr) bool {
        return switch (expr.kind) {
            .name, .string, .bytes, .boolean, .null, .int, .float, .duration, .path => true,
            else => false,
        };
    }

    /// The call that ends a `try` block and returns a Result, which the block
    /// keeps inside its own `Ok`.
    fn returnedResultCall(self: *Findings, value: *const ast.Expr) ?Span {
        const captured = unparenLocal(value);
        if (captured.kind != .recovery) return null;
        const body = captured.kind.recovery.stmts;
        if (body.len == 0 or body[body.len - 1].kind != .expr) return null;
        const facts = &self.analysis.facts;
        const inner = switch (facts.table.desc(facts.types[captured.id])) {
            .result => |item| item,
            .typed_result => |pair| pair.item,
            else => return null,
        };
        const call = unparenLocal(body[body.len - 1].kind.expr);
        for ([_]Type{ inner, facts.types[call.id] }) |ty| switch (facts.table.desc(ty)) {
            .result, .typed_result => {},
            else => return null,
        };
        return switch (call.kind) {
            .call => |c| if (std.mem.eql(u8, c.callee, "Ok") or std.mem.eql(u8, c.callee, "Err")) null else call.span,
            .method => call.span,
            else => null,
        };
    }

    /// A `match` with `Ok(_)` and an `Err` arm, on a `try` that keeps the
    /// Result of its last call.
    fn discardedTryResult(self: *Findings, value: *const ast.Expr, m: anytype) !void {
        if (!std.mem.eql(u8, m.success_name, "_") or m.success_pattern_span == null) return;
        const call = self.returnedResultCall(value) orelse return;
        try self.diagnostics.append(self.arena, .{
            .severity = .note,
            .code = "lint.try-result-match",
            .message = "this `Ok(_)` arm discards the final call's Result",
            .label = "a returned Err reaches this match inside Ok",
            .span = call,
            .note = "to send the call's error to the `Err` arm, add `?` to the call inside `try`",
        });
    }

    /// `Ok` or `Err` where a pattern reads no more than which of them a Result is.
    fn testConstructor(tested: anytype) ?[]const u8 {
        return switch (tested.payload) {
            .ok => if (tested.literal == null and tested.nested_ok == null) "Ok" else null,
            .err, .err_facet => "Err",
        };
    }

    fn ifLetConstructor(tested: anytype) ?[]const u8 {
        return switch (tested.pattern) {
            .err, .error_variant => "Err",
            .ok => if (tested.name == null or std.mem.eql(u8, tested.name.?, "_")) "Ok" else null,
            else => null,
        };
    }

    fn outerTryResult(self: *Findings, value: *const ast.Expr, constructor: ?[]const u8) !void {
        const name = constructor orelse return;
        const call = self.returnedResultCall(value) orelse return;
        try self.diagnostics.append(self.arena, .{
            .severity = .note,
            .code = "lint.try-result-match",
            .message = try std.fmt.allocPrint(self.arena, "this `{s}` test reads the outer Result, not the final call's Result", .{name}),
            .label = "a returned Err reaches this test inside Ok",
            .span = call,
            .note = "to test the call's error, add `?` to the call inside `try`, or test the call without `try`",
        });
    }

    /// The same two findings where `first` names the `try` and only `second` reads the name.
    fn boundTryResult(self: *Findings, first: *const ast.Stmt, second: *const ast.Stmt, rest: []const *const ast.Stmt) !void {
        if (first.kind != .let) return;
        const binding = first.kind.let;
        const name = binding.name orelse return;
        if (binding.mutable or binding.ty != null) return;
        const tested: PatternTest = switch (second.kind) {
            .result_match => |m| .{ .value = m.value, .constructor = null },
            .if_let => |i| .{ .value = i.value, .constructor = ifLetConstructor(i) },
            .@"if" => |i| patternTest(i.cond) orelse return,
            .assert => |a| patternTest(a.cond) orelse return,
            else => return,
        };
        const hole = unparenLocal(tested.value);
        if (hole.kind != .name or !std.mem.eql(u8, hole.kind.name, name)) return;
        const text = self.source.slice(.{ .start = second.span.start, .end = rest[rest.len - 1].span.end });
        if (wordCount(text, name) != 1) return;
        if (second.kind == .result_match) return self.discardedTryResult(binding.value, second.kind.result_match);
        try self.outerTryResult(binding.value, tested.constructor);
    }

    const PatternTest = struct { value: *const ast.Expr, constructor: ?[]const u8 };

    fn patternTest(condition: *const ast.Expr) ?PatternTest {
        var cond = unparenLocal(condition);
        while (cond.kind == .unary and cond.kind.unary.op == .not) cond = unparenLocal(cond.kind.unary.operand);
        if (cond.kind != .is_result) return null;
        return .{ .value = cond.kind.is_result.value, .constructor = testConstructor(cond.kind.is_result) };
    }

    fn tryResultAssertion(self: *Findings, cond: *const ast.Expr) !void {
        if (cond.kind != .is_result) return;
        const test_result = cond.kind.is_result;
        if (test_result.payload != .err or test_result.payload.err != null or test_result.bare or
            test_result.literal != null or test_result.value.kind != .recovery) return;
        const body = test_result.value.kind.recovery.stmts;
        if (body.len != 1 or body[0].kind != .expr) return;
        const call = body[0].kind.expr;
        switch (call.kind) {
            inline .call, .method => |c, tag| {
                if (tag == .method and c.receiver.kind != .name) return;
                for (c.args) |arg| if (!simpleAssertionArg(arg)) return;
                for (c.named) |arg| if (!simpleAssertionArg(arg.value)) return;
            },
            else => return,
        }
        const facts = &self.analysis.facts;
        const outer = facts.table.desc(facts.types[test_result.value.id]);
        const inner = switch (outer) {
            .result => |item| item,
            .typed_result => |pair| pair.item,
            else => return,
        };
        for ([_]Type{ inner, facts.types[call.id] }) |ty| switch (facts.table.desc(ty)) {
            .result, .typed_result => {},
            else => return,
        };
        try self.diagnostics.append(self.arena, .{
            .severity = .note,
            .code = "lint.try-result-assertion",
            .message = "this assertion checks the outer Result, not the call's returned Result",
            .label = "a returned Err is kept inside Ok",
            .span = call.span,
            .primary_marker = '-',
            .note = "to assert on the call's returned Result, test it directly; to capture its propagation, add `?` inside `try`",
        });
    }

    fn redundantRunTry(self: *Findings, command: ast.Command, tail: []const ast.Command, span: Span) !void {
        const operand = command.try_operand orelse return;
        const question: Span = .{ .start = operand.end, .end = span.end };
        try self.add("lint.redundant-propagation", "`?` on a `run` statement that already fails with its command", "a plain `run` statement propagates a failed command without `?`", question, .{ .span = question, .replacement = "" });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = "remove `?`";
        try self.expectedStatus(command, .{ .start = span.start, .end = question.start });
        var from = span.start;
        for (tail) |segment| {
            if (segment.words.len == 0) continue;
            const target = segment.words[0].span.start;
            from += @intCast(std.mem.lastIndexOf(u8, self.source.text[from..target], "run") orelse continue);
            const last = segment.words[segment.words.len - 1].span.end;
            try self.expectedStatus(segment, .{ .start = from, .end = last });
            from = last;
        }
    }

    /// `run diff a b ?` fails where the answer is a nonzero status.
    fn expectedStatus(self: *Findings, command: ast.Command, span: Span) !void {
        if (command.accept != null or command.words.len == 0 or command.words[0].parts.len != 1 or command.words[0].parts[0] != .text) return;
        for ([_][]const u8{ "false", "grep", "test", "[", "cmp", "diff" }) |name| {
            if (std.mem.eql(u8, command.words[0].parts[0].text, name)) break;
        } else return;
        const written = std.mem.trimEnd(u8, self.source.slice(span), " \t");
        try self.add("lint.run-status", "remove `?` when inspecting an expected nonzero status", "nonzero status is expected for this command", .{ .start = span.start, .end = span.start + @as(u32, @intCast(written.len)) }, null);
        self.diagnostics.items[self.diagnostics.items.len - 1].help = "remove status propagation";
    }

    /// Adds the names whose type `condition` tests.
    fn testedNames(self: *Findings, condition: *const ast.Expr) !void {
        const cond = unparenLocal(condition);
        switch (cond.kind) {
            .is_type => |tested| if (tested.value.kind == .name) try self.filtered_items.append(self.arena, tested.value.kind.name),
            .binary => |binary| if (binary.op == .@"and") {
                try self.testedNames(binary.lhs);
                try self.testedNames(binary.rhs);
            },
            else => {},
        }
    }

    fn statement(self: *Findings, stmt: *const ast.Stmt, parent: ?*const ast.Stmt) !void {
        if (!self.prefer_conversion) try self.redundantScopePropagation(stmt);
        switch (stmt.kind) {
            .assert => |a| if (!self.prefer_conversion) {
                self.asserted_condition = a.cond;
                try self.tryResultAssertion(a.cond);
            },
            .if_let => |test_result| if (!self.prefer_conversion) try self.outerTryResult(test_result.value, ifLetConstructor(test_result)),
            .command => |command| if (!self.prefer_conversion) {
                try self.splicedVector(command);
                if (command.kind == .run) try self.redundantRunTry(command, &.{}, stmt.span);
            },
            .expr => |expr| {
                if (!self.prefer_conversion and expr.kind == .run_capture and expr.kind.run_capture.pipeline_statement) {
                    try self.redundantRunTry(expr.kind.run_capture.command, expr.kind.run_capture.tail, expr.span);
                } else if (!self.prefer_conversion and stmt.spelling != .postfix_guard) try self.redundantCaptureTry(expr);
                if (!self.prefer_conversion and !self.in_capture and !self.suppress_expression_rules) {
                    try self.coreAssertStatement(expr);
                }
                // The last statement of a `try` block is its value.
                const undeclared = if (self.function) |index| self.analysis.facts.funcs[index].decl.ret == null and self.analysis.facts.funcs[index].decl.kind == .proc else false;
                if (!self.prefer_conversion and self.propagates() and !(undeclared and self.tailPlace(stmt) == .branch)) {
                    const deferred = parent != null and parent.?.kind == .deferred and parent.?.kind.deferred.body.deferred_call == .propagated;
                    const value_tail = self.inValueTail(stmt);
                    if (self.unitCallTry(expr)) {
                        if (!value_tail) try self.redundantPropagation(expr, if (deferred) .deferred else .statement, false);
                    } else if (expr.kind == .scalar_match) for (expr.kind.scalar_match.arms, 0..) |arm, position| {
                        if (!(value_tail and position == 0) and self.unitCallTry(arm.value)) try self.redundantPropagation(arm.value, .statement, false);
                    };
                }
            },
            .@"for" => |loop| if (!self.prefer_conversion) {
                if (self.keyed.item_shorthand) try self.eachShorthand(loop);
                try self.scalarIteration(stmt, loop.binding, loop.iterable, loop.body);
                if (loop.comprehension == null and self.readTextLinesPath(unparenLocal(loop.iterable)) != null) {
                    try self.add("lint.prefer-file-lines", "prefer file-backed lines in line-by-line loops", "`read_text()?.lines()` reads the full file first; use `path.lines()?` when consuming once", loop.iterable.span, null);
                }
                try self.preferMapEntryIteration(stmt, loop.binding, loop.iterable, loop.body);
                try self.preferYieldDelegation(stmt, loop);
                try self.tempdirScope(loop.body.stmts, false);
            },
            .@"fail" => |value| if (!self.prefer_conversion and !self.check_failed and self.analysis.facts.types[value.id] == .str) try self.expectedVariants(value, .str),
            .@"return" => |value| if (!self.prefer_conversion) if (value) |expr| {
                try self.choiceTail(expr);
                if (self.function != null) {
                    try self.preferFailReturn(stmt, expr);
                    const info = &self.analysis.facts.funcs[self.function.?];
                    if (!self.check_failed and info.decl.ret != null) try self.expectedVariants(expr, info.ret);
                    try self.redundantOkReturn(expr);
                    if (self.resultReturnIsPath()) try self.resultPathParseRoundtrip(expr);
                    try self.resultRedundantRequire(expr);
                }
            },
            .@"while" => |loop| {
                if (!self.prefer_conversion) try self.conditionPropagation(loop.cond);
                try self.tempdirScope(loop.body.stmts, false);
            },
            .guard => |guard| if (!self.prefer_conversion) try self.conditionPropagation(guard.cond),
            .@"if" => |branch| {
                if (!self.prefer_conversion) {
                    // Rust doesn't look at the filter of a comprehension.
                    if (branch.comprehension_filter == null) try self.conditionPropagation(branch.cond);
                    try self.preferListPattern(stmt, branch);
                    try self.preferGuard(stmt, branch);
                }
                if (branch.otherwise != null or branch.comprehension_filter != null or branch.cond.kind != .boolean or !branch.cond.kind.boolean) return;
                if (!std.mem.startsWith(u8, self.source.slice(stmt.span), "if ") or stmt.span.start >= branch.then.span.start) return;
                const head: Span = .{ .start = stmt.span.start, .end = branch.then.span.start };
                if (fmt.containsComment(self.source.slice(head))) return;
                try self.add("lint.lexical-block", "use a lexical block for an unconditional scope", "retain the block's binding and cleanup scope", stmt.span, .{ .span = head, .replacement = "" });
                self.diagnostics.items[self.diagnostics.items.len - 1].help = "use a lexical block";
            },
            .type_decl => |decl| if (!self.prefer_conversion and !decl.exported and !std.mem.startsWith(u8, decl.name, "_") and decl.value.error_variants.len == 0)
                try self.type_decls.append(self.arena, .{ .name = decl.name, .span = stmt.span }),
            .result_match => |m| if (!self.prefer_conversion) {
                try self.discardedTryResult(m.value, m);
                try self.preferPropagation(stmt);
                // An arm without braces is a block of its one statement.
                try self.booleanGuards(&.{m.success});
                try self.booleanGuards(&.{m.failure});
            },
            .assign => |assignment| {
                try self.trackAnyList(stmt);
                if (!self.prefer_conversion and !self.check_failed) {
                    self.assigning = true;
                    defer self.assigning = false;
                    if (assignment.target) |target| {
                        try self.expectedVariants(assignment.value, self.analysis.facts.types[target.id]);
                    } else if (self.boundType(stmt)) |ty| try self.expectedVariants(assignment.value, ty);
                }
                if (!self.prefer_conversion) try self.preferListCompoundAssignment(stmt, assignment);
                if (!self.prefer_conversion and stmt.spelling != .postfix_guard) try self.redundantCaptureTry(assignment.value);
                try self.choiceTail(assignment.value);
            },
            .let => |b| {
                if (self.function) |function| if (spreadsOnlyEmptyLists(b.value)) if (self.analysis.facts.bindings.get(stmt)) |place| if (place == .local)
                    try self.untyped_lists.put(self.arena, .{ function, place.local }, {});
                if (b.pipeline_input) return;
                try self.trackAnyList(stmt);
                if (!self.prefer_conversion) try self.preferEmptyMapLiteral(b);
                if (!self.prefer_conversion) try self.redundantDiscard(stmt, b);
                try self.choiceTail(b.value);
                if (!self.prefer_conversion and stmt.spelling != .postfix_guard) try self.redundantCaptureTry(b.value);
                if (b.name) |name| {
                    const byte_len: ?usize = if (b.mutable) null else self.provenByteLength(b.value);
                    const absence_lookup = !self.prefer_conversion and !b.mutable and self.provenAbsenceLookup(b.value);
                    const materialized = !self.prefer_conversion and self.provenMaterializedRecord(b.value);
                    const module_binding = self.function == null and self.scope_starts.items.len == 0;
                    try self.names.append(self.arena, name);
                    try self.name_mutability.append(self.arena, b.mutable);
                    try self.name_materialized.append(self.arena, materialized);
                    try self.name_module.append(self.arena, module_binding);
                    try self.absence_bindings.append(self.arena, .{ .name = name, .lookup = absence_lookup });
                    try self.bytes_bindings.append(self.arena, .{ .name = name, .len = byte_len });
                }
                if (self.boundType(stmt)) |bound| {
                    if (mayHoldResource(self.analysis.facts.table, bound)) try self.owners.put(self.arena, stmt.span.start, {});
                }
                const ty = b.ty orelse {
                    if (self.function) |function| if (self.analysis.facts.bindings.get(stmt)) |reference| if (reference == .local)
                        try self.initializers.append(self.arena, .{ .local = .{ function, reference.local }, .value = b.value });
                    if (!self.prefer_conversion) try self.genericAliasConstructor(b.value);
                    return;
                };
                if (!self.prefer_conversion and !self.check_failed) {
                    const whole = unparenLocal(b.value);
                    self.required = .{ .call = if (whole.kind == .@"try") unparenLocal(whole.kind.@"try") else whole, .ty = ty };
                    defer self.required = null;
                    // `_` holds nothing, and its value has the type it names.
                    try self.expectedVariants(b.value, self.boundType(stmt) orelse self.analysis.facts.types[b.value.id]);
                }
                if (b.value.kind == .record or b.value.kind == .record_spread or b.value.kind == .record_update) {
                    try self.record(stmt, ty, b.value);
                } else if (b.name != null and !std.mem.eql(u8, b.name.?, "_")) {
                    const solved = if (!self.prefer_conversion) try self.solvedLocalAnnotation(stmt, b.exported, b.mutable, b.name.?, ty, b.value) else false;
                    if (!solved and !(b.mutable and self.assignsName(b.name.?)) and try self.annotationIsNeedless(stmt, ty, b.value)) {
                        const start = scanBeforeColon(self.source.text, ty.span.start);
                        const span: Span = .{ .start = start, .end = ty.span.end };
                        if (!fmt.containsComment(self.source.slice(span))) {
                            try self.add("lint.needless-annotation", "needless type annotation", "this type annotation is redundant with the initializer", ty.span, .{ .span = span, .replacement = "" });
                            self.diagnostics.items[self.diagnostics.items.len - 1].help = "remove needless annotation";
                        }
                    }
                }
            },
            .func => |f| {
                if (self.prefer_conversion) return;
                try self.legacyTestProc(stmt, f);
                try self.defaultParameterAnnotations(f);
                const index = self.analysis.facts.func_index.get(f) orelse return;
                try self.missingEffects(stmt, f, index);
                if (f.exported and self.keyed.declare_export_signature and !self.check_failed) try self.exportSignature(stmt, f, index);
                if (self.keyed.private_effects and !self.check_failed and !self.keyed.check_noted and !f.exported and f.kind != .@"test" and
                    !(f.kind == .proc and std.mem.eql(u8, f.name, "main")))
                {
                    if (f.effects) |effects| {
                        const info = self.analysis.facts.funcs[index];
                        var declared: zxsh.check.EffectSet = .empty;
                        for (effects) |effect| declared.insert(effect);
                        if (declared.eql(clauseEffects(&info))) {
                            if (effectClauseSpan(self.source.text, stmt.span, f.body.span)) |clause| {
                                var edit_span = clause;
                                if (edit_span.start > stmt.span.start and self.source.text[edit_span.start - 1] == ' ') edit_span.start -= 1;
                                if (!fmt.containsComment(self.source.slice(clause)) and !self.anyExpr(f.body, asksMap) and try self.bodiesComparable()) {
                                    try self.add("lint.prefer-inferred-private-effects", "private effect clause names exactly the inferred effects", "checked body, caller contracts, and statement purposes remain equivalent", clause, .{ .span = edit_span, .replacement = "" });
                                    self.diagnostics.items[self.diagnostics.items.len - 1].help = "infer the private effects";
                                }
                            }
                        }
                    }
                }
                if (f.kind == .pure and self.infer_returns and !f.exported) {
                    if (f.ret) |ret| {
                        if (ret.module == null and ret.args.len == 0 and !ret.optional and
                            (std.mem.eql(u8, ret.name, "Str") or std.mem.eql(u8, ret.name, "Int") or std.mem.eql(u8, ret.name, "Bool")))
                        {
                            const before = self.source.text[stmt.span.start..ret.span.start];
                            if (std.mem.lastIndexOf(u8, before, "->")) |arrow| {
                                const start = stmt.span.start + std.mem.trimEnd(u8, before[0..arrow], " \t").len;
                                const span: Span = .{ .start = @intCast(start), .end = ret.span.end };
                                if (!fmt.containsComment(self.source.slice(span))) {
                                    const edit: Edit = .{ .span = span, .replacement = "" };
                                    if (try self.probeEditPreserves(edit)) {
                                        try self.add("lint.prefer-inferred-pure-return", "private pure return type can be inferred exactly", "definition and caller types remain identical without this annotation", ret.span, edit);
                                        self.diagnostics.items[self.diagnostics.items.len - 1].help = "infer the private pure return";
                                    }
                                }
                            }
                        }
                    }
                }
                if (self.keyed.proc_return and !self.check_failed) try self.inferredProcReturn(stmt, f, index);
            },
            else => {},
        }
    }

    fn inferredProcReturn(self: *Findings, stmt: *const ast.Stmt, f: *const ast.Func, index: u32) !void {
        if (f.kind != .proc or f.exported or f.cli or std.mem.eql(u8, f.name, "main")) return;
        const ret = f.ret orelse return;
        const facts = &self.analysis.facts;
        const info = facts.funcs[index];
        if (!info.body_checked or info.unknown_effect_chain.len != 0) return;
        const desc = facts.table.desc(info.ret);
        if (desc == .result and desc.result == .unit) return;
        const before = self.source.text[stmt.span.start..ret.span.start];
        const arrow = std.mem.lastIndexOf(u8, before, "->") orelse return;
        const start = stmt.span.start + std.mem.trimEnd(u8, before[0..arrow], " \t").len;
        const span: Span = .{ .start = @intCast(start), .end = ret.span.end };
        if (fmt.containsComment(self.source.slice(span))) return;
        const edit: Edit = .{ .span = span, .replacement = "" };
        var state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer state.deinit();
        const candidate = (try self.probeEditAnalysis(state.allocator(), edit)) orelse return;
        if (!try self.analysisPreserved(&candidate)) return;
        const baseline = try self.baselineProgram();
        const before_edit = &baseline.analysis.facts;
        const after = &candidate.facts;
        const function = after.funcs[index - baseline.function];
        if (!function.body_checked or function.unknown_effect_chain.len != 0 or
            after.dead_code.len != before_edit.dead_code.len or
            !std.mem.eql(u32, before_edit.calls, after.calls) or
            !std.mem.eql(zxsh.check.Builtin, before_edit.builtins, after.builtins)) return;
        try self.add("lint.prefer-inferred-proc-return", "private proc return type is inferred exactly", "every checked type in this file stays the same without this annotation", ret.span, edit);
        self.diagnostics.items[self.diagnostics.items.len - 1].help = "infer the private proc return";
    }

    fn exportSignature(self: *Findings, stmt: *const ast.Stmt, f: *const ast.Func, index: u32) !void {
        if (f.kind != .pure and f.kind != .proc) return;
        const effects = f.kind == .proc and f.effects == null;
        if (!effects and f.ret != null) return;
        const facts = &self.analysis.facts;
        const info = facts.funcs[index];
        if (!info.body_checked or info.unknown_effect_chain.len != 0 or info.params.len != f.params.len) return;
        for (f.params, info.params) |param, ty| {
            if (param.ty == null and param.default == null) return;
            if (facts.table.isOpen(ty) or typeContainsAny(facts.table, ty, 0)) return;
        }
        if (info.ret == .poison or facts.table.isOpen(info.ret) or typeContainsAny(facts.table, info.ret, 0)) return;
        const end = if (f.effects != null)
            (effectClauseSpan(self.source.text, stmt.span, f.body.span) orelse return).end
        else
            parameterListEnd(self.source.text, stmt.span, f.body.span) orelse return;
        var suffix: std.ArrayList(u8) = .empty;
        if (effects) try suffix.print(self.arena, " [{s}]", .{try effectsAnnotation(self.arena, info.effects)});
        if (f.ret == null) {
            const desc = facts.table.desc(info.ret);
            if (f.kind == .proc and desc == .result) {
                try suffix.print(self.arena, " -> Result[{s}, Error]", .{try facts.table.name(self.arena, desc.result)});
            } else {
                try suffix.print(self.arena, " -> {s}", .{try facts.table.name(self.arena, info.ret)});
            }
        }
        const edit: Edit = .{ .span = .{ .start = end, .end = end }, .replacement = suffix.items };
        var state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer state.deinit();
        const candidate = (try self.probeEditAnalysis(state.allocator(), edit)) orelse return;
        const baseline = try self.baselineProgram();
        if (!try self.analysisPreservedWithEffects(&candidate, if (effects) index - baseline.function else null)) return;
        const before = &baseline.analysis.facts;
        if (candidate.facts.dead_code.len != before.dead_code.len or
            !std.mem.eql(u32, before.calls, candidate.facts.calls) or
            !std.mem.eql(zxsh.check.Builtin, before.builtins, candidate.facts.builtins)) return;
        const message = try std.fmt.allocPrint(self.arena, "exported function `{s}` has an inferred signature", .{f.name});
        try self.add("lint.declare-export-signature", message, "declare the inferred signature", stmt.span, edit);
    }

    fn typeExprRefsUserType(self: *Findings, ty: *const ast.TypeExpr) bool {
        if (ty.module != null) return true;
        if (self.user_type_names.contains(ty.name)) return true;
        for (ty.args) |arg| if (self.typeExprRefsUserType(arg)) return true;
        if (ty.record) |fields| for (fields) |field| if (self.typeExprRefsUserType(field.ty)) return true;
        if (ty.callable_type) |callable| {
            for (callable.params) |param| if (param.ty) |param_ty| if (self.typeExprRefsUserType(param_ty)) return true;
            if (self.typeExprRefsUserType(callable.ret)) return true;
        }
        return false;
    }

    fn typeShapeEqual(self: *Findings, left: Type, left_facts: *const zxsh.check.Facts, right: Type, right_facts: *const zxsh.check.Facts) !bool {
        if (left_facts == right_facts) return left == right;
        var shapes: TypeShapeComparer = .{};
        return shapes.equal(self.arena, left, left_facts, right, right_facts);
    }

    fn effectSetsEqual(left: zxsh.check.EffectSet, right: zxsh.check.EffectSet) bool {
        for (std.meta.tags(ast.Effect)) |effect| if (left.contains(effect) != right.contains(effect)) return false;
        return true;
    }

    fn instanceType(facts: *const zxsh.check.Facts, function: usize, id: u32) ?Type {
        if (function >= facts.function_instances.len) return null;
        const index = facts.function_instances[function];
        if (index == std.math.maxInt(u32) or index >= facts.instances.items.len) return null;
        return facts.instances.items[index].types.get(id);
    }

    /// The unchanged program that a changed text of this file is compared
    /// with. For an imported file that is the file and what it imports. Its
    /// spans and functions come `text` and `function` earlier than in the
    /// linted program.
    const Baseline = struct {
        analysis: zxsh.Analysis,
        file: u32,
        text: u32 = 0,
        function: u32 = 0,
    };

    fn baselineProgram(self: *Findings) !*const Baseline {
        if (self.baseline == null) self.baseline = try self.closureBaseline() orelse .{ .analysis = self.analysis.*, .file = self.file_index };
        return &self.baseline.?;
    }

    fn closureBaseline(self: *Findings) !?Baseline {
        if (self.file_index == 0 or self.baseline_state == null) return null;
        const arena = self.baseline_state.?.allocator();
        const loaded = self.analysis.loaded orelse return null;
        const closure = zxsh.loader.fileClosure(arena, loaded, self.file_index) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            error.SourceTooLarge => return null,
        };
        var analysis: zxsh.Analysis = undefined;
        const prepared = zxsh.prepareLoadedAnalyzed(arena, closure.loaded, .lint, &analysis) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            error.VerificationFailed => return error.VerificationFailed,
            error.SourceTooLarge => return null,
        };
        if (!probeAccepted(prepared, &analysis, null, 0)) return null;
        analysis.entry = closure.loaded.parsed[closure.file].program orelse return null;
        return .{
            .analysis = analysis,
            .file = closure.file,
            .text = self.source.files[self.file_index].start - closure.loaded.source.files[closure.file].start,
            .function = firstFunction(self.analysis, self.file_index) - firstFunction(&analysis, closure.file),
        };
    }

    fn firstFunction(analysis: *const zxsh.Analysis, file: u32) u32 {
        return for (analysis.facts.funcs, 0..) |info, index| {
            if (info.module >= file) break @intCast(index);
        } else @intCast(analysis.facts.funcs.len);
    }

    fn analysisPreserved(self: *Findings, candidate: *const zxsh.Analysis) !bool {
        return self.analysisPreservedWithEffects(candidate, null);
    }

    fn unitResult(facts: *const zxsh.check.Facts, ty: Type) bool {
        return ty == .unit or switch (facts.table.desc(ty)) {
            .result => |item| item == .unit,
            .typed_result => |result| result.item == .unit,
            else => false,
        };
    }

    /// Whether the expression calls a function that names no return type and
    /// gives no value. Such a call is a `Unit` or a `Result[Unit]`, going by
    /// whether each parameter names its type.
    fn impliedUnit(facts: *const zxsh.check.Facts, id: u32, ty: Type) bool {
        const index = facts.calls[id];
        return index < facts.funcs.len and facts.funcs[index].decl.ret == null and unitResult(facts, ty);
    }

    fn analysisPreservedWithEffects(self: *Findings, candidate: *const zxsh.Analysis, newly_declared: ?u32) !bool {
        const facts = &(try self.baselineProgram()).analysis.facts;
        const cfacts = &candidate.facts;
        if (facts.types.len != cfacts.types.len) return false;
        var shapes: TypeShapeComparer = .{};
        if (facts.top_level_expressions.len != cfacts.top_level_expressions.len) return false;
        for (facts.top_level_expressions, cfacts.top_level_expressions) |left_id, right_id| {
            if (impliedUnit(facts, left_id, facts.types[left_id]) and impliedUnit(cfacts, right_id, cfacts.types[right_id])) continue;
            if (!try shapes.equal(self.arena, facts.types[left_id], facts, cfacts.types[right_id], cfacts)) return false;
        }
        if (facts.funcs.len != cfacts.funcs.len) return false;
        for (facts.funcs, cfacts.funcs, 0..) |left, right, function| {
            if (left.params.len != right.params.len or left.locals.items.len != right.locals.items.len or left.expressions.items.len != right.expressions.items.len) return false;
            for (left.expressions.items, right.expressions.items) |left_id, right_id| {
                const left_ty = instanceType(facts, function, left_id) orelse facts.types[left_id];
                const right_ty = instanceType(cfacts, function, right_id) orelse cfacts.types[right_id];
                if (impliedUnit(facts, left_id, left_ty) and impliedUnit(cfacts, right_id, right_ty)) continue;
                if (!try shapes.equal(self.arena, left_ty, facts, right_ty, cfacts)) return false;
            }
            for (left.params, right.params) |left_ty, right_ty| if (!try shapes.equal(self.arena, left_ty, facts, right_ty, cfacts)) return false;
            for (left.locals.items, right.locals.items) |left_ty, right_ty| if (!try shapes.equal(self.arena, left_ty, facts, right_ty, cfacts)) return false;
            const implied = left.decl.ret == null and right.decl.ret == null and unitResult(facts, left.ret) and unitResult(cfacts, right.ret);
            if (!implied and !try shapes.equal(self.arena, left.ret, facts, right.ret, cfacts)) return false;
            if ((left.stream_item == null) != (right.stream_item == null)) return false;
            if (left.stream_item) |left_ty| if (!try shapes.equal(self.arena, left_ty, facts, right.stream_item.?, cfacts)) return false;
            if (!effectSetsEqual(left.effects, right.effects)) return false;
            if (newly_declared != null and newly_declared.? == function) {
                if (left.declared != null or !effectSetsEqual(left.effects, right.declared orelse return false)) return false;
                continue;
            }
            if ((left.declared == null) != (right.declared == null)) return false;
            if (left.declared) |left_effects| if (!effectSetsEqual(left_effects, right.declared.?)) return false;
        }
        if (facts.globals.items.len != cfacts.globals.items.len) return false;
        for (facts.globals.items, cfacts.globals.items) |left, right| if (!try shapes.equal(self.arena, left, facts, right, cfacts)) return false;
        return true;
    }

    /// Whether a changed text can be judged. `analysis` is the one of a text
    /// that is refused for something allowed here.
    ///
    /// `unsettled` is for a text without the annotation of a local. Rust lets
    /// a use of the local wait until a later one gives its type; ZXSH calls the
    /// early use unsupported, and the later one still gives the type. A script
    /// may keep the `failures` that it has without the edit.
    fn probeAccepted(prepared: zxsh.Prepared, analysis: *zxsh.Analysis, unsettled: ?*bool, failures: usize) bool {
        switch (prepared) {
            .program => return true,
            .rejected => |rejected| {
                analysis.* = rejected.analysis orelse return false;
                var left = failures;
                for (rejected.diagnostics) |finding| {
                    if (finding.severity != .err) continue;
                    if (left != 0) {
                        left -= 1;
                        continue;
                    }
                    if (unsettled == null or !std.mem.eql(u8, finding.code, "zxsh.unsupported") or
                        std.mem.indexOf(u8, finding.message, " an inferred type ") == null) return false;
                    unsettled.?.* = true;
                }
                return true;
            },
        }
    }

    /// The analysis of this file with `edit`, in the program that
    /// `baselineProgram` gives.
    fn probeEditAnalysis(self: *Findings, arena: std.mem.Allocator, edit: Edit) !?zxsh.Analysis {
        return self.probeEditWith(arena, edit, null, 0);
    }

    fn probeEditWith(self: *Findings, arena: std.mem.Allocator, edit: Edit, unsettled: ?*bool, failures: usize) !?zxsh.Analysis {
        const file = self.source.files[self.file_index];
        if (edit.span.start < file.start or edit.span.start > edit.span.end or edit.span.end > file.end) return null;
        const entry = self.source.text[file.start..file.end];
        const start = edit.span.start - file.start;
        const end = edit.span.end - file.start;
        const candidate_text = try std.mem.concat(arena, u8, &.{ entry[0..start], edit.replacement, entry[end..] });
        // The file by itself is refused.
        if (self.analysis.facts.ambiguous_modules.contains(self.file_index)) return null;
        const baseline = try self.baselineProgram();
        var candidate: zxsh.Analysis = undefined;
        var prepared: zxsh.Prepared = undefined;
        if (self.source.files.len == 1) {
            prepared = zxsh.prepareStandaloneAnalyzed(arena, self.source.path, candidate_text, .lint, &candidate) catch |failure| switch (failure) {
                error.OutOfMemory => return error.OutOfMemory,
                error.VerificationFailed => return error.VerificationFailed,
                error.SourceTooLarge => return null,
            };
        } else {
            const loaded = baseline.analysis.loaded orelse return null;
            const texts = try arena.alloc([]const u8, baseline.file + 1);
            for (texts, 0..) |*text, i| text.* = if (i == baseline.file) candidate_text else loaded.files[i].text;
            const rewritten = zxsh.loader.reparse(arena, loaded, texts) catch |failure| switch (failure) {
                error.OutOfMemory => return error.OutOfMemory,
                error.SourceTooLarge => return null,
            } orelse return null;
            prepared = zxsh.prepareLoadedAnalyzed(arena, rewritten, .lint, &candidate) catch |failure| switch (failure) {
                error.OutOfMemory => return error.OutOfMemory,
                error.VerificationFailed => return error.VerificationFailed,
                error.SourceTooLarge => return null,
            };
        }
        if (!probeAccepted(prepared, &candidate, unsettled, failures)) return null;
        if (baseline.file != 0) candidate.entry = candidate.loaded.?.parsed[baseline.file].program orelse return null;
        return candidate;
    }

    fn probeEditPreserves(self: *Findings, edit: Edit) !bool {
        var state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer state.deinit();
        const candidate = (try self.probeEditAnalysis(state.allocator(), edit)) orelse return false;
        return self.analysisPreserved(&candidate);
    }

    fn probeEditClean(self: *Findings, edit: Edit) !bool {
        var state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer state.deinit();
        return (try self.probeEditAnalysis(state.allocator(), edit)) != null;
    }

    /// Whether Rust can compare the program's bodies before and after an edit.
    /// Whether the bodies of the file and of what it imports can be compared
    /// before and after an edit. Who imports the file doesn't matter.
    fn bodiesComparable(self: *Findings) !bool {
        const known = self.comparable orelse return true;
        if (self.comparable_closure) |answer| return answer;
        var state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer state.deinit();
        const inside: ?[]const bool = if (self.analysis.loaded) |loaded| try loaded.closure(self.arena, self.file_index) else null;
        self.comparable_closure = for (self.source.files, known, 0..) |file, *answer, index| {
            if (inside) |files| if (!files[index]) continue;
            if (std.mem.startsWith(u8, file.path, "<stdlib/")) continue;
            if (answer.* == null) {
                _ = state.reset(.retain_capacity);
                answer.* = try proof.comparable(state.allocator(), self.source.text[file.start..file.end]);
            }
            if (!answer.*.?) break false;
        } else true;
        return self.comparable_closure.?;
    }

    /// Adds what the names of the file give among the findings from `first` on,
    /// which stand in the order in which the file was gone through.
    fn boundNames(self: *Findings, first: usize) !void {
        const file = self.source.files[self.file_index];
        const visited = try self.arena.dupe(zxsh.diag.Diagnostic, self.diagnostics.items[first..]);
        self.diagnostics.shrinkRetainingCapacity(first);
        var next: usize = 0;
        for (try scopes.collect(self.arena, self.source.text[file.start..file.end])) |finding| {
            const span = switch (finding.what) {
                .shadowing => |span| span,
                .unused => |local| local.span,
            };
            const at: Span = .{ .start = @intCast(file.start + span.start), .end = @intCast(file.start + span.end) };
            while (next < visited.len and visited[next].span.start < file.start + finding.at) : (next += 1) try self.diagnostics.append(self.arena, visited[next]);
            switch (finding.what) {
                .unused => |local| {
                    if (local.statement and self.owners.contains(at.start)) continue;
                    try self.add("lint.unused-local", try std.fmt.allocPrint(self.arena, "unused local variable `{s}`", .{local.name}), "binding is never read", at, null);
                },
                .shadowing => try self.diagnostics.append(self.arena, .{
                    .severity = .err,
                    .code = "lint.shadowing",
                    .message = "binding shadows an outer name",
                    .label = "shadowed binding starts here",
                    .span = at,
                    .primary_marker = '-',
                }),
            }
        }
        try self.diagnostics.appendSlice(self.arena, visited[next..]);
    }

    fn defaultParameterAnnotations(self: *Findings, f: *const ast.Func) !void {
        for (f.params) |param| {
            const ty = param.ty orelse continue;
            if (param.default == null or param.rest or ty.span.start <= param.span.end) continue;
            if (self.typeExprRefsUserType(ty)) continue;
            const between = self.source.text[param.span.end..ty.span.start];
            const colon = std.mem.lastIndexOfScalar(u8, between, ':') orelse continue;
            const deletion: Span = .{ .start = @intCast(param.span.end + colon), .end = ty.span.end };
            if (fmt.containsComment(self.source.slice(deletion))) continue;
            if (!try self.bodiesComparable() or !try self.probeEditPreserves(.{ .span = deletion, .replacement = "" })) continue;
            try self.add("lint.default-param-type", "default establishes exactly the declared parameter type", "checked signatures, expression types, effects and conversions remain identical", ty.span, .{ .span = deletion, .replacement = "" });
            self.diagnostics.items[self.diagnostics.items.len - 1].help = "infer the parameter type from its default";
        }
    }

    fn probeLocalAnnotationPreserves(self: *Findings, stmt: *const ast.Stmt, deletion: Span) !bool {
        var state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer state.deinit();
        var unsettled = false;
        const candidate = (try self.probeEditWith(state.allocator(), .{ .span = deletion, .replacement = "" }, &unsettled, 0)) orelse return false;
        const baseline = try self.baselineProgram();
        const facts = &baseline.analysis.facts;
        const cfacts = &candidate.facts;
        const function = (self.function orelse return false) - baseline.function;
        const reference = self.analysis.facts.bindings.get(stmt) orelse return false;
        if (reference != .local or function >= facts.funcs.len or function >= cfacts.funcs.len) return false;
        if (reference.local >= facts.funcs[function].locals.items.len or reference.local >= cfacts.funcs[function].locals.items.len) return false;
        const left_local = facts.funcs[function].locals.items[reference.local];
        const right_local = cfacts.funcs[function].locals.items[reference.local];
        if (!cfacts.table.isOpen(right_local) and !facts.table.isOpen(left_local) and !try self.typeShapeEqual(left_local, facts, right_local, cfacts)) return false;
        if (cfacts.table.isOpen(right_local) and !facts.table.isOpen(left_local) and unsettled) return false;
        if (facts.types.len != cfacts.types.len) return false;
        for (facts.types, cfacts.types) |left, right| {
            if (facts.table.isOpen(left) or cfacts.table.isOpen(right)) continue;
            if (unsettled and right == .poison) continue;
            if (!try self.typeShapeEqual(left, facts, right, cfacts)) return false;
        }
        return true;
    }

    /// A place that establishes the type of a local does so for the locals
    /// that its value ends in.
    fn demandInitializers(self: *Findings) !void {
        var i = self.initializers.items.len;
        while (i != 0) {
            i -= 1;
            const initial = self.initializers.items[i];
            if (self.demanded_locals.contains(.{ initial.local[0], initial.local[1] })) try self.demandValue(initial.local[0], initial.value);
        }
    }

    fn demandValue(self: *Findings, function: u32, value: *const ast.Expr) error{OutOfMemory}!void {
        const expr = unparenLocal(value);
        switch (expr.kind) {
            .name => if (self.analysis.facts.refs[expr.id] == .local)
                try self.demanded_locals.put(self.arena, .{ function, self.analysis.facts.refs[expr.id].local }, {}),
            .@"try" => |inner| try self.demandValue(function, inner),
            .recovery, .block => |block| try self.demandTail(function, block),
            .scope => |scope| switch (scope.kind) {
                .@"with" => |inner| try self.demandTail(function, inner.body),
                .env_scope => |inner| try self.demandTail(function, inner.body),
                else => {},
            },
            .if_expr => |choice| {
                try self.demandTail(function, choice.then);
                try self.demandTail(function, choice.otherwise);
            },
            else => {},
        }
    }

    fn demandTail(self: *Findings, function: u32, block: *const ast.Block) error{OutOfMemory}!void {
        if (block.stmts.len == 0) return;
        const last = block.stmts[block.stmts.len - 1];
        if (last.kind == .expr) try self.demandValue(function, last.kind.expr);
    }

    /// Whether the file declares an error family and uses it. The types of a module that
    /// is linted for the script that imports it name such a family by module,
    /// and Rust's check of a changed text of it alone doesn't.
    fn usesOwnErrors(self: *Findings) bool {
        const file = self.source.files[self.file_index];
        return for (self.analysis.entry.stmts) |stmt| {
            if (stmt.kind != .type_decl or stmt.kind.type_decl.value.error_variants.len == 0) continue;
            const name = stmt.kind.type_decl.name;
            if (mentionsIdentifier(self.source.text[file.start..stmt.span.start], name) or mentionsIdentifier(self.source.text[stmt.span.end..file.end], name)) break true;
        } else false;
    }

    fn typeExprNames(ty: *const ast.TypeExpr, name: []const u8) bool {
        if (std.mem.eql(u8, ty.name, name)) return true;
        return for (ty.args) |arg| {
            if (typeExprNames(arg, name)) break true;
        } else false;
    }

    /// Whether `name` gets the value of an `if` without an absent branch,
    /// whose checked type is the optional one only because of the annotation.
    fn assignsChoice(self: *const Findings, value: anytype, name: []const u8) bool {
        const T = @TypeOf(value);
        if (T == *ast.Stmt or T == *const ast.Stmt) if (value.kind == .assign and value.kind.assign.target == null and std.mem.eql(u8, value.kind.assign.name, name)) {
            const assigned = unparenLocal(value.kind.assign.value);
            return switch (assigned.kind) {
                .if_expr => |choice| !self.yieldsNull(choice.then) and !self.yieldsNull(choice.otherwise),
                else => false,
            };
        };
        return switch (@typeInfo(T)) {
            .pointer => |pointer| switch (pointer.size) {
                .one => if (@typeInfo(pointer.child) == .@"fn" or @typeInfo(pointer.child) == .@"opaque") false else self.assignsChoice(value.*, name),
                .slice => if (pointer.child == u8) false else for (value) |item| {
                    if (self.assignsChoice(item, name)) break true;
                } else false,
                else => false,
            },
            .optional => if (value) |inner| self.assignsChoice(inner, name) else false,
            .@"struct" => |info| inline for (info.field_names) |field| {
                if (self.assignsChoice(@field(value, field), name)) break true;
            } else false,
            .@"union" => |info| if (info.tag_type == null) false else switch (value) {
                inline else => |payload| self.assignsChoice(payload, name),
            },
            else => false,
        };
    }

    fn yieldsNull(self: *const Findings, block: *const ast.Block) bool {
        if (block.stmts.len == 0) return false;
        const last = block.stmts[block.stmts.len - 1];
        if (last.kind != .expr) return false;
        const value = unparenLocal(last.kind.expr);
        return switch (value.kind) {
            .null => true,
            .if_expr => |choice| self.yieldsNull(choice.then) or self.yieldsNull(choice.otherwise),
            else => self.analysis.facts.table.desc(self.analysis.facts.types[value.id]) == .optional,
        };
    }

    fn solvedLocalAnnotation(self: *Findings, stmt: *const ast.Stmt, exported: bool, mutable: bool, name: []const u8, ty: *const ast.TypeExpr, value: *const ast.Expr) !bool {
        if (self.function == null) return false;
        if (exported or std.mem.eql(u8, name, "_")) return false;
        if (self.typeExprRefsUserType(ty)) return false;
        const init = unparenLocal(value);
        const candidate = switch (init.kind) {
            .list => |items| items.len == 0,
            .null => mutable,
            else => false,
        };
        if (!candidate) return false;
        const start = scanBeforeColon(self.source.text, ty.span.start);
        if (start >= ty.span.end) return true;
        const deletion: Span = .{ .start = start, .end = ty.span.end };
        if (fmt.containsComment(self.source.slice(deletion))) return true;
        if (self.keyed.imported and self.usesOwnErrors()) return true;
        if (init.kind == .null and self.assignsChoice(self.analysis.facts.funcs[self.function.?].decl.body, name)) return true;
        if (typeExprNames(ty, "Union")) return true;
        if (!try self.probeLocalAnnotationPreserves(stmt, deletion)) return true;
        if (typeExprNames(ty, "Any")) {
            const reference = self.analysis.facts.bindings.get(stmt) orelse return true;
            if (reference == .local) try self.dynamic_annotations.append(self.arena, .{ .local = .{ self.function.?, reference.local }, .ty = ty.span, .deletion = deletion });
            return true;
        }
        try self.solvedAnnotation(ty.span, deletion);
        return true;
    }

    fn solvedAnnotation(self: *Findings, ty: Span, deletion: Span) !void {
        try self.add("lint.needless-annotation", "local type is determined by consistent checked constraints", "the whole local binding retains this fixed type without the annotation", ty, .{ .span = deletion, .replacement = "" });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = "remove the redundant local annotation";
    }

    fn findTypeDecl(self: *Findings, name: []const u8) ?@FieldType(ast.Stmt.Kind, "type_decl") {
        for (self.analysis.entry.stmts) |stmt| {
            if (stmt.kind != .type_decl) continue;
            const decl = stmt.kind.type_decl;
            if (std.mem.eql(u8, decl.name, name)) return decl;
        }
        return null;
    }

    fn literalExpressionType(expr: *const ast.Expr) ?Type {
        return switch (unparenLocal(expr).kind) {
            .int => .int,
            .uint => .uint,
            .float => .float,
            .string => .str,
            .path => .path,
            .boolean => .bool,
            .null => .null,
            else => null,
        };
    }

    fn genericAliasConstructor(self: *Findings, value: *const ast.Expr) !void {
        const call = switch (value.kind) {
            .call => |call| call,
            else => return,
        };
        const alias = self.findTypeDecl(call.callee) orelse return;
        if (alias.parameters.len != 0) return;
        const applied = alias.value;
        if (applied.module != null or applied.optional or applied.args.len == 0) return;
        const definition = self.findTypeDecl(applied.name) orelse return;
        if (definition.parameters.len == 0 or definition.value.record == null) return;
        if (applied.args.len != definition.parameters.len) return;
        if (definition.name.len == 0 or std.mem.eql(u8, definition.name, alias.name)) return;
        const facts = &self.analysis.facts;
        const original_type = facts.types[value.id];
        if (original_type == .poison or facts.table.isOpen(original_type)) return;
        const fields = switch (facts.table.desc(original_type)) {
            .record => |fields| fields,
            else => return,
        };
        var safe = !fmt.containsComment(self.source.slice(value.span)) and call.args.len == 0;
        for (call.named) |arg| {
            const expected = blk: {
                for (fields) |field| if (std.mem.eql(u8, field.name, arg.name)) break :blk field.ty;
                safe = false;
                continue;
            };
            const actual = literalExpressionType(arg.value) orelse blk: {
                const checked = facts.types[arg.value.id];
                if (checked == .poison or facts.table.isOpen(checked)) {
                    safe = false;
                    continue;
                }
                break :blk checked;
            };
            if (actual == .null) {
                safe = false;
                continue;
            }
            const matches = actual == expected or switch (facts.table.desc(expected)) {
                .optional => |inner| actual == inner,
                else => false,
            };
            if (!matches) safe = false;
        }
        var edit: ?Edit = null;
        if (safe and self.checksAlone()) {
            const rewrite: Edit = .{ .span = call.callee_span, .replacement = definition.name };
            if (try self.probeEditPreserves(rewrite)) edit = rewrite;
        }
        try self.add("lint.prefer-generic-record-constructor", "constructor fields can infer the same concrete schema", "use the parameterized schema constructor", value.span, edit);
        if (edit) |fix| self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "infer the same concrete constructor instance -> {s}", .{fix.replacement});
    }

    fn typeExprIdentity(self: *Findings, ty: *const ast.TypeExpr) !?[]const u8 {
        var current = ty;
        for (0..16) |_| {
            if (current.module != null) {
                if (current.args.len != 0) break;
                const identity = try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ current.module.?, current.name });
                return identity;
            }
            if (current.args.len != 0) {
                var out: std.Io.Writer.Allocating = .init(self.arena);
                try out.writer.writeAll(current.name);
                if (current.optional) try out.writer.writeByte('?');
                try out.writer.writeByte('[');
                for (current.args, 0..) |arg, index| {
                    if (index != 0) try out.writer.writeAll(", ");
                    try out.writer.writeAll((try self.typeExprIdentity(arg)) orelse "?");
                }
                try out.writer.writeByte(']');
                return out.written();
            }
            if (self.findTypeDecl(current.name)) |decl| {
                if (decl.parameters.len != 0) {
                    const identity = try std.fmt.allocPrint(self.arena, "{s}{s}", .{ current.name, if (current.optional) "?" else "" });
                    return identity;
                }
                if (!fmt.containsComment(self.source.slice(decl.value.span))) {
                    current = decl.value;
                    continue;
                }
            }
            const identity = try std.fmt.allocPrint(self.arena, "{s}{s}", .{ current.name, if (current.optional) "?" else "" });
            return identity;
        }
        return null;
    }

    fn schemaExprIdentity(self: *Findings, expr: *const ast.Expr) !?[]const u8 {
        switch (expr.kind) {
            .schema_type => |ty| return self.typeExprIdentity(ty),
            .name => |name| {
                const ty: ast.TypeExpr = .{ .name = name, .span = expr.span, .args = &.{} };
                return self.typeExprIdentity(&ty);
            },
            .field => |field| {
                if (field.access != .direct or field.target.kind != .name) return null;
                return try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ field.target.kind.name, field.name });
            },
            .index => |index| {
                const inner = (try self.schemaExprIdentity(index.index)) orelse return null;
                return try std.fmt.allocPrint(self.arena, "{s}[{s}]", .{ index.target.kind.name, inner });
            },
            else => return null,
        }
    }

    /// `value.require(T)` where the place of the value already asks for `T`:
    /// `expected` is what the place wants of the call, or of its value when
    /// the call has a `?`.
    fn inferredRequireTarget(self: *Findings, inner: *const ast.Expr, expected: Type) !void {
        const method = inner.kind.method;
        if (method.named.len != 0 or method.args.len != 1 or ast.SchemaPolicy.fromMethod(method.name) == null) return;
        if (fmt.containsComment(self.source.slice(inner.span))) return;
        const schema_arg = method.args[0];
        switch (schema_arg.kind) {
            .name, .schema_type, .index, .field => {},
            else => return,
        }
        const facts = &self.analysis.facts;
        const actual = checkedItem(facts.table, facts.types[inner.id]);
        if (actual == .poison or expected == .poison or actual == .any or actual == .erased_record) return;
        if (actual != expected and !(std.meta.activeTag(facts.table.desc(actual)) == std.meta.activeTag(facts.table.desc(expected)) and
            try self.typeShapeEqual(actual, facts, expected, facts))) return;
        if (self.required) |required| if (required.call == inner) {
            const boundary_identity = try self.typeExprIdentity(required.ty);
            const schema_identity = try self.schemaExprIdentity(schema_arg);
            if (boundary_identity != null and schema_identity != null and !std.mem.eql(u8, boundary_identity.?, schema_identity.?)) return;
        };
        if ((try self.required_targets.getOrPut(self.arena, inner.id)).found_existing) return;
        try self.add("lint.inferred-require-target", "schema target is supplied by the checked boundary", "the same concrete schema is independently known here", schema_arg.span, .{ .span = schema_arg.span, .replacement = "" });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = "infer the validation target";
    }

    fn scalarScopeAtom(expr: *const ast.Expr) bool {
        return switch (unparenLocal(expr).kind) {
            .name, .int, .uint, .float, .string, .boolean, .path => true,
            else => false,
        };
    }

    fn stableScopeInput(expr: *const ast.Expr) bool {
        const core = unparenLocal(expr);
        if (scalarScopeAtom(core)) return true;
        if (core.kind != .record) return false;
        for (core.kind.record) |field| {
            if (field.path_tail.len != 0 or !scalarScopeAtom(field.value)) return false;
        }
        return true;
    }

    fn stableScopeValue(self: *Findings, expr: *const ast.Expr) bool {
        var selected = unparenLocal(expr);
        if (selected.kind == .@"try") selected = unparenLocal(selected.kind.@"try");
        if (scalarScopeAtom(selected)) return true;
        if (selected.kind != .method) return false;
        const method = selected.kind.method;
        const receiver = unparenLocal(method.receiver);
        if (receiver.kind != .name) return false;
        const module_name = receiver.kind.name;
        if (!std.mem.eql(u8, module_name, "env") and !std.mem.eql(u8, module_name, "fs")) return false;
        for (self.names.items) |name| if (std.mem.eql(u8, name, module_name)) return false;
        for (method.args) |arg| if (!scalarScopeAtom(arg)) return false;
        for (method.named) |arg| if (!scalarScopeAtom(arg.value)) return false;
        return true;
    }

    fn lintContextScopeScaffolds(self: *Findings, stmts: []const *const ast.Stmt) !void {
        if (self.has_signal_hook or stmts.len < 2) return;
        for (stmts[0 .. stmts.len - 1], 0..) |declaration, index| {
            const binding = switch (declaration.kind) {
                .let => |b| b,
                else => continue,
            };
            if (!binding.mutable) continue;
            const name = binding.name orelse continue;
            if (std.mem.eql(u8, name, "_")) continue;
            const initial = unparenLocal(binding.value);
            switch (initial.kind) {
                .int, .string, .boolean, .path => {},
                else => continue,
            }
            const scope_stmt = stmts[index + 1];
            if (scope_stmt.kind != .env_scope) continue;
            const scope = scope_stmt.kind.env_scope;
            if (!scope.propagated or scope.kind == .tempdir) continue;
            const overlay = scope.overlay orelse continue;
            if (scope.body.stmts.len != 1) continue;
            const assign_stmt = scope.body.stmts[0];
            if (assign_stmt.kind != .assign) continue;
            const assignment = assign_stmt.kind.assign;
            if (assignment.op != .set or assignment.target != null or !std.mem.eql(u8, assignment.name, name)) continue;
            if (mentionsIdentifier(self.source.slice(overlay.span), name) or mentionsIdentifier(self.source.slice(assignment.value.span), name)) continue;
            const facts = &self.analysis.facts;
            const initial_ty = facts.types[initial.id];
            const value_ty = facts.types[assignment.value.id];
            if (initial_ty == .poison or value_ty == .poison or facts.table.isOpen(initial_ty) or initial_ty != value_ty) continue;
            var scope_end = scope_stmt.span.end;
            if (scope_end < self.source.files[self.file_index].end and self.source.text[scope_end] == '\n') scope_end += 1;
            const edit_span: Span = .{ .start = declaration.span.start, .end = scope_end };
            if (edit_span.start >= edit_span.end) continue;
            const original = self.source.slice(edit_span);
            const suffix: []const u8 = if (std.mem.endsWith(u8, original, "\n")) "\n" else if (std.mem.endsWith(u8, original, ";")) ";" else "";
            const prefix = self.source.text[declaration.span.start..binding.value.span.start];
            const input_text = self.source.slice(unparenLocal(overlay).span);
            const value_text = self.source.slice(assignment.value.span);
            const keyword = if (scope.kind == .cwd) "cd" else "env";
            const replacement = try std.fmt.allocPrint(self.arena, "{s}{s} ({s}) {{ {s} }}?{s}", .{ prefix, keyword, input_text, value_text, suffix });
            var edit: ?Edit = null;
            const stable = stableScopeInput(overlay) and self.stableScopeValue(assignment.value);
            if (stable and self.checksAlone() and std.mem.indexOf(u8, self.source.text, "defer") == null and !fmt.containsComment(original)) {
                const candidate: Edit = .{ .span = edit_span, .replacement = replacement };
                if (try self.probeEditClean(candidate)) edit = candidate;
            }
            try self.add("lint.prefer-context-scope-value", "a fresh placeholder can consume the scope value", "initialize directly from the restored context", edit_span, edit);
            if (edit != null) self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "consume the scope tail directly -> {s}", .{replacement});
        }
    }

    /// Whether `value` has the type `ty` by itself. The annotation goes
    /// where nothing in the value gets its type from it.
    fn annotationIsNeedless(self: *Findings, stmt: *const ast.Stmt, ty: *const ast.TypeExpr, value: *const ast.Expr) !bool {
        if (ty.module != null or ty.optional or self.typeExprRefsUserType(ty)) return false;
        // An option of `wait until` has no annotation of its own.
        const start = scanBeforeColon(self.source.text, ty.span.start);
        if (std.mem.indexOfScalar(u8, self.source.text[start..ty.span.start], ':') == null) return false;
        const facts = &self.analysis.facts;
        const initial = unparenLocal(value);
        const annotation = self.boundType(stmt) orelse return false;
        switch (facts.table.desc(annotation)) {
            .list => |item| switch (facts.table.desc(item)) {
                .record, .nominal_record => return false,
                else => {},
            },
            .callable, .optional, .set => return false,
            else => {},
        }
        switch (annotation) {
            .any, .erased_record, .poison => return false,
            .pure_handle, .proc_handle => if (initial.kind == .name or initial.kind == .field) return false,
            else => {},
        }
        const ran = if (initial.kind == .@"try") unparenLocal(initial.kind.@"try") else initial;
        if (ran.kind == .run_capture or ran.kind == .run_stream) return false;
        if (isEmptyCollection(initial) or self.isUntypedList(initial) or self.takesExpectedType(initial) or hasUnion(facts.table, annotation)) return false;
        // `Ok("a")` has an optional value only because of the annotation.
        if (initial.kind == .call and std.mem.eql(u8, initial.kind.call.callee, "Ok") and initial.kind.call.args.len == 1 and
            facts.table.view().isOptional(checkedItem(facts.table, annotation)) and !facts.table.view().isOptional(facts.types[initial.kind.call.args[0].id])) return false;
        // `map.empty()` and `set.empty()` get their items from the annotation.
        if (initial.kind == .method and std.mem.eql(u8, initial.kind.method.name, "empty") and initial.kind.method.args.len == 0) return false;
        // The value of a `UInt` constant is an `Int` that was converted.
        if (facts.const_index.contains(stmt) and annotation == .uint) return false;
        const actual = if (facts.const_index.get(stmt)) |index| facts.constant_types.items[index].value else facts.types[initial.id];
        if (actual == .any or actual == .poison) return false;
        if (actual != annotation and !(std.meta.activeTag(facts.table.desc(actual)) == std.meta.activeTag(facts.table.desc(annotation)) and
            try self.typeShapeEqual(actual, facts, annotation, facts))) return false;
        if (ty.args.len != 1 or !std.mem.eql(u8, ty.name, "List") or !namesType(ty.args[0], "Any")) return true;
        // Later uses can need the erased element type.
        return self.probeLocalAnnotationPreserves(stmt, .{ .start = start, .end = ty.span.end });
    }

    fn spreadsOnlyEmptyLists(value: *const ast.Expr) bool {
        if (value.kind != .list or value.kind.list.len == 0) return false;
        return for (value.kind.list) |item| {
            if (item.kind != .spread) break false;
            const spread = unparenLocal(item.kind.spread);
            if (spread.kind != .list or spread.kind.list.len != 0) break false;
        } else true;
    }

    fn isUntypedList(self: *const Findings, expr: *const ast.Expr) bool {
        const place = self.analysis.facts.refs[expr.id];
        return expr.kind == .name and place == .local and self.function != null and self.untyped_lists.contains(.{ self.function.?, place.local });
    }

    fn isEmptyCollection(value: *const ast.Expr) bool {
        return switch (value.kind) {
            .list => |items| items.len == 0,
            .record => |fields| fields.len == 0,
            .map => |entries| entries.len == 0,
            else => false,
        };
    }

    /// Whether the checked type of `value` can come from the place it is in.
    fn takesExpectedType(self: *Findings, value: *const ast.Expr) bool {
        const facts = &self.analysis.facts;
        const ty = facts.types[value.id];
        switch (value.kind) {
            .int => return ty == .uint,
            .string => return ty == .path or ty == .rel_path,
            .path, .fpath => return ty == .rel_path,
            .list, .collect => {
                if (value.kind == .collect) {
                    if (!value.kind.collect.comprehension or contextualDomain(facts.table, ty)) return true;
                    return self.childTakesExpectedType(value.kind.collect.stmts);
                }
                if (value.kind == .list and value.kind.list.len == 0) return true;
                if (contextualDomain(facts.table, ty) or facts.table.desc(ty) == .nonempty) return true;
                if (value.kind == .list) for (value.kind.list) |item| {
                    const literal = unparenLocal(item);
                    if (literal.kind == .string and mentionsPath(facts.table, ty)) return true;
                    switch (facts.table.desc(facts.types[literal.id])) {
                        .nonempty, .bounded => return true,
                        else => if (facts.types[literal.id] == .rel_path) return true,
                    }
                };
                return self.childTakesExpectedType(value.kind);
            },
            .record, .record_spread, .record_update, .map, .if_expr, .if_let_expr, .scope, .result_match, .result_match_values, .scalar_match, .block, .value_loop, .error_context, .recovery, .within_scope, .retry_delays, .retry_backoff, .is_type, .is_result => return true,
            .map_collect => |rows| return contextualDomain(facts.table, ty) or self.childTakesExpectedType(rows.kind.collect.stmts),
            .run_capture, .run_stream => return false,
            .spawn => |spawn| if (spawn == .run) return false,
            .call => |call| if (std.mem.eql(u8, call.callee, "Err") or (std.mem.eql(u8, call.callee, "Ok") and facts.table.desc(ty) == .typed_result)) return true,
            .method => |method| if (ast.SchemaPolicy.fromMethod(method.name) != null) {
                if (method.args.len == 0 or self.required_targets.contains(value.id)) return true;
            },
            else => {},
        }
        return self.childTakesExpectedType(value.kind);
    }

    /// `takesExpectedType` of the expressions right below, but none in a block.
    fn childTakesExpectedType(self: *Findings, value: anytype) bool {
        const T = @TypeOf(value);
        switch (T) {
            *ast.Expr, *const ast.Expr => {
                const child = unparenLocal(value);
                return child.kind != .schema_type and self.takesExpectedType(child);
            },
            *ast.Block, *const ast.Block => return false,
            // Only a comprehension's statements get here, and all their blocks
            // are parts of it.
            *ast.Stmt, *const ast.Stmt => return switch (value.kind) {
                .@"for" => |loop| self.childTakesExpectedType(loop.iterable) or self.childTakesExpectedType(loop.body.stmts),
                .@"if" => |branch| self.childTakesExpectedType(branch.cond) or self.childTakesExpectedType(branch.then.stmts),
                .expr => |item| self.childTakesExpectedType(item),
                .yield => |item| if (mapEntry(item.value)) |entry| self.childTakesExpectedType(entry[0].value) or self.childTakesExpectedType(entry[1].value) else self.childTakesExpectedType(item.value),
                else => false,
            },
            *ast.TypeExpr, *const ast.TypeExpr => return false,
            else => {},
        }
        return switch (@typeInfo(T)) {
            .pointer => |pointer| pointer.size == .slice and pointer.child != u8 and for (value) |item| {
                if (self.childTakesExpectedType(item)) break true;
            } else false,
            .optional => if (value) |inner| self.childTakesExpectedType(inner) else false,
            .@"struct" => |info| inline for (info.field_names) |field| {
                if (self.childTakesExpectedType(@field(value, field))) break true;
            } else false,
            .@"union" => |info| if (info.tag_type == null) false else switch (value) {
                inline else => |payload| self.childTakesExpectedType(payload),
            },
            else => false,
        };
    }

    /// The key and the value of a map comprehension's entry, which the parser
    /// yields as a record.
    fn mapEntry(value: *const ast.Expr) ?[]const ast.RecordField {
        if (value.kind != .record) return null;
        const fields = value.kind.record;
        return if (fields.len == 2 and std.meta.eql(fields[0].name_span, fields[0].value.span)) fields else null;
    }

    fn contextualDomain(table: anytype, ty: Type) bool {
        if (ty == .uint) return true;
        return switch (table.desc(ty)) {
            .optional, .record, .nominal_record => true,
            .list, .stream, .result => |item| contextualDomain(table, item),
            .map => |map| contextualDomain(table, map.key) or contextualDomain(table, map.value),
            .typed_result => |result| contextualDomain(table, result.item) or contextualDomain(table, result.failure),
            else => false,
        };
    }

    fn hasUnion(table: anytype, ty: Type) bool {
        return switch (table.desc(ty)) {
            .@"union" => true,
            .list, .stream, .optional, .result, .set => |item| hasUnion(table, item),
            .map => |map| hasUnion(table, map.key) or hasUnion(table, map.value),
            else => false,
        };
    }

    fn mentionsPath(table: anytype, ty: Type) bool {
        if (ty == .path) return true;
        return switch (table.desc(ty)) {
            .list, .stream, .optional, .result => |item| mentionsPath(table, item),
            .map => |map| mentionsPath(table, map.key) or mentionsPath(table, map.value),
            .typed_result => |result| mentionsPath(table, result.item) or mentionsPath(table, result.failure),
            else => false,
        };
    }

    fn namedArgumentPun(self: *Findings, name: []const u8, value: *const ast.Expr, span: Span) !void {
        if (value.shorthand_span != null or value.kind != .name or !std.mem.eql(u8, name, value.kind.name)) return;
        if (self.analysis.facts.types[value.id] == .poison) return;
        const edit: ?Edit = if (fmt.containsComment(self.source.slice(span))) null else .{
            .span = span,
            .replacement = try std.fmt.allocPrint(self.arena, "{s}:", .{name}),
        };
        try self.add("lint.prefer-named-argument-pun", "named argument repeats its value's name", "use the lexical named-argument shorthand", span, edit);
        if (edit) |fix| self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "omit the repeated value name -> {s}", .{fix.replacement});
    }

    fn namedArgumentSpread(self: *Findings, value_id: u32, named: []const ast.NamedArg) !void {
        if (self.analysis.facts.types[value_id] == .poison) return;
        var start: usize = 0;
        while (start < named.len) {
            const first = named[start];
            if (first.value.kind != .field or first.value.kind.field.access != .direct) {
                start += 1;
                continue;
            }
            const first_field = first.value.kind.field;
            if (!std.mem.eql(u8, first_field.name, first.name)) {
                start += 1;
                continue;
            }
            const base = first_field.target;
            if (base.kind != .name) {
                start += 1;
                continue;
            }
            const receiver = base.kind.name;
            // The item `.` of a stage has no name to spread.
            if (receiver[0] == 0) {
                start += 1;
                continue;
            }
            const base_desc = self.analysis.facts.table.desc(self.analysis.facts.types[base.id]);
            const fields = switch (base_desc) {
                .record => |record_fields| record_fields,
                else => {
                    start += 1;
                    continue;
                },
            };
            if (fields.len < 2) {
                start += 1;
                continue;
            }
            const supplied = try self.arena.alloc(bool, fields.len);
            @memset(supplied, false);
            var end = start;
            var edit_end = first.span.end;
            var exact_types = true;
            while (end < named.len) {
                const arg = named[end];
                if (arg.value.kind != .field or arg.value.kind.field.access != .direct) break;
                const field = arg.value.kind.field;
                if (!std.mem.eql(u8, field.name, arg.name) or field.target.kind != .name or
                    !std.mem.eql(u8, field.target.kind.name, receiver)) break;
                var found: ?usize = null;
                for (fields, 0..) |schema_field, index| {
                    if (std.mem.eql(u8, schema_field.name, field.name)) {
                        found = index;
                        break;
                    }
                }
                if (found) |index| {
                    if (supplied[index]) exact_types = false;
                    supplied[index] = true;
                    if (self.analysis.facts.types[arg.value.id] != fields[index].ty) exact_types = false;
                } else exact_types = false;
                edit_end = arg.span.end;
                end += 1;
            }
            const edit_span: Span = .{ .start = first.span.start, .end = edit_end };
            var all_supplied = true;
            for (supplied) |seen| {
                if (!seen) {
                    all_supplied = false;
                    break;
                }
            }
            if (exact_types and all_supplied) {
                // What a pattern or a loop binds is never a `var`.
                const stable = self.keyed.check_failures == 0 and !self.assignsName(receiver) and (self.immutableName(receiver) or
                    (!self.nameInScope(receiver) and self.analysis.facts.refs[base.id] == .local));
                const has_comment = fmt.containsComment(self.source.slice(edit_span));
                var edit: ?Edit = null;
                if (stable and !has_comment and self.checksAlone()) {
                    edit = .{ .span = edit_span, .replacement = try std.fmt.allocPrint(self.arena, "...{s}", .{receiver}) };
                }
                try self.add("lint.prefer-named-argument-spread", "record fields can forward through a named argument spread", "forward exactly the checked visible fields", edit_span, edit);
                if (edit) |fix| self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "spread the checked record fields -> {s}", .{fix.replacement});
            }
            start = @max(end, start + 1);
        }
    }

    fn preferMapEntryIteration(self: *Findings, stmt: *const ast.Stmt, binding: ast.ForBinding, iterable: *const ast.Expr, body: *const ast.Block) !void {
        if (binding != .name) return;
        const key = binding.name;
        if (iterable.kind != .method) return;
        const iterable_method = iterable.kind.method;
        if (iterable_method.conversion or iterable_method.args.len != 0 or iterable_method.named.len != 0 or
            !std.mem.eql(u8, iterable_method.name, "keys")) return;
        const base = unparenLocal(iterable_method.receiver);
        if (base.kind != .name) return;
        const map_name = base.kind.name;
        if (std.mem.eql(u8, key, map_name)) return;
        if (self.analysis.facts.table.desc(self.analysis.facts.types[base.id]) != .map) return;
        if (!self.receiverStable(map_name)) return;
        if (body.stmts.len < 2) return;
        const first = body.stmts[0];
        if (first.kind != .let) return;
        const first_let = first.kind.let;
        if (first_let.ty != null or first_let.fields != null) return;
        const value_name = first_let.name orelse return;
        if (std.mem.eql(u8, value_name, map_name) or std.mem.eql(u8, value_name, key) or std.mem.eql(u8, value_name, "_")) return;
        if (first_let.value.kind != .@"try") return;
        const lookup = unparenLocal(first_let.value.kind.@"try");
        if (lookup.kind != .method) return;
        const get = lookup.kind.method;
        if (get.conversion or get.named.len != 0 or get.args.len != 1 or !std.mem.eql(u8, get.name, "get")) return;
        const receiver = unparenLocal(get.receiver);
        if (receiver.kind != .name or !std.mem.eql(u8, receiver.kind.name, map_name)) return;
        const lookup_key = unparenLocal(get.args[0]);
        if (lookup_key.kind != .name or !std.mem.eql(u8, lookup_key.kind.name, key)) return;
        const header: Span = .{ .start = stmt.span.start, .end = iterable.span.end };
        const line_start = if (std.mem.lastIndexOfScalar(u8, self.source.text[0..first.span.start], '\n')) |last| last + 1 else 0;
        if (!indentOnly(self.source.text[line_start..first.span.start])) return;
        const deletion: Span = .{ .start = @intCast(line_start), .end = spanEndAfterFollowingNewlines(self.source.text, first.span.end) };
        if (std.mem.indexOfScalar(u8, self.source.slice(header), '#') != null or
            std.mem.indexOfScalar(u8, self.source.slice(deletion), '#') != null) return;
        const line_end = std.mem.indexOfScalarPos(u8, self.source.text, first.span.start, '\n') orelse self.source.text.len;
        if (std.mem.indexOfScalar(u8, self.source.text[first.span.start..line_end], '#') != null) return;
        const key_field = if (std.mem.eql(u8, key, "key")) "key" else try std.fmt.allocPrint(self.arena, "key: {s}", .{key});
        const value_field = if (std.mem.eql(u8, value_name, "value")) "value" else try std.fmt.allocPrint(self.arena, "value: {s}", .{value_name});
        const trailing = self.source.text[header.end..@intCast(line_start)];
        const replacement = try std.fmt.allocPrint(self.arena, "for {{{s}, {s}}} in {s}{s}", .{ key_field, value_field, map_name, trailing });
        const edit: Edit = .{ .span = .{ .start = header.start, .end = deletion.end }, .replacement = replacement };
        try self.add("lint.prefer-map-entry-iteration", "iterate over map entries instead of keys followed by a lookup", "this checked map stays stable across the loop", header, edit);
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "bind the map entry and remove its redundant lookup -> {s}", .{replacement});
    }

    const ListSplicePart = struct { splice: bool, value: *const ast.Expr };

    fn preferListSplicing(self: *Findings, expr: *const ast.Expr) !void {
        if (expr.kind != .binary and expr.kind != .method) return;
        if (expr.kind == .binary and expr.kind.binary.op != .add) return;
        const expected = self.analysis.facts.types[expr.id];
        const element = switch (self.analysis.facts.table.desc(expected)) {
            .list => |item| item,
            else => return,
        };
        if (!preciseElementType(self.analysis.facts.table, element)) return;
        var parts: std.ArrayList(ListSplicePart) = .empty;
        var links: usize = 0;
        var literal = false;
        if (!try self.collectListSpliceParts(expr, expected, &parts, &links, &literal)) return;
        if (links == 0 or (links == 1 and !literal)) return;
        if (links == 1 and expr.kind == .method) return;
        if (std.mem.indexOfScalar(u8, self.source.slice(expr.span), '#') != null) {
            try self.diagnostics.append(self.arena, .{
                .severity = .warn,
                .code = "lint.prefer-list-splicing",
                .message = "prefer one list literal with explicit splices for list construction",
                .label = "build the elements in one literal",
                .span = expr.span,
                .note = "comments in the construction require a manual rewrite",
                .primary_marker = '-',
            });
            return;
        }
        var out: std.Io.Writer.Allocating = .init(self.arena);
        try out.writer.writeByte('[');
        for (parts.items, 0..) |part, index| {
            if (index != 0) try out.writer.writeAll(", ");
            if (part.splice) try out.writer.writeByte('@');
            try out.writer.writeAll(self.source.slice(part.value.span));
        }
        try out.writer.writeByte(']');
        const replacement = try self.arena.dupe(u8, out.written());
        try self.add("lint.prefer-list-splicing", "prefer one list literal with explicit splices for list construction", "build the elements in one literal", expr.span, .{ .span = expr.span, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "build one spliced list literal -> {s}", .{self.printedExpression(replacement)});
    }

    fn collectListSpliceParts(self: *Findings, expr: *const ast.Expr, expected: Type, parts: *std.ArrayList(ListSplicePart), links: *usize, literal: *bool) !bool {
        if (self.analysis.facts.types[expr.id] != expected or self.isUntypedList(expr)) return false;
        switch (expr.kind) {
            .binary => |binary| {
                if (binary.op != .add) {
                    try parts.append(self.arena, .{ .splice = true, .value = expr });
                    return true;
                }
                links.* += 1;
                if (!try self.collectListSpliceParts(binary.lhs, expected, parts, links, literal)) return false;
                if (!try self.collectListSpliceParts(binary.rhs, expected, parts, links, literal)) return false;
            },
            .method => |method| {
                if (!method.conversion and method.args.len == 1 and method.named.len == 0 and std.mem.eql(u8, method.name, "extend")) {
                    links.* += 1;
                    if (!try self.collectListSpliceParts(method.receiver, expected, parts, links, literal)) return false;
                    if (!try self.collectListSpliceParts(method.args[0], expected, parts, links, literal)) return false;
                } else try parts.append(self.arena, .{ .splice = true, .value = expr });
            },
            .list => |items| {
                literal.* = true;
                const element = switch (self.analysis.facts.table.desc(expected)) {
                    .list => |item| item,
                    else => return false,
                };
                for (items) |item| {
                    const spread = item.kind == .spread;
                    const value = if (spread) item.kind.spread else item;
                    const item_expected = if (spread) expected else element;
                    if (self.analysis.facts.types[value.id] != item_expected) return false;
                    try parts.append(self.arena, .{ .splice = spread, .value = value });
                }
            },
            else => try parts.append(self.arena, .{ .splice = true, .value = expr }),
        }
        return true;
    }

    fn collectAndConjuncts(self: *Findings, expr: *const ast.Expr, out: *std.ArrayList(*const ast.Expr)) !void {
        if (expr.kind == .binary and expr.kind.binary.op == .@"and") {
            try self.collectAndConjuncts(expr.kind.binary.lhs, out);
            try self.collectAndConjuncts(expr.kind.binary.rhs, out);
        } else try out.append(self.arena, expr);
    }

    fn listPatternIndex(expr: *const ast.Expr, subject: []const u8) ?usize {
        if (expr.kind != .index) return null;
        const index = expr.kind.index;
        if (index.access != .direct) return null;
        if (index.target.kind != .name or !std.mem.eql(u8, index.target.kind.name, subject)) return null;
        if (index.index.kind != .int or index.index.kind.int < 0) return null;
        return std.math.cast(usize, index.index.kind.int);
    }

    fn listPatternLiteral(expr: *const ast.Expr) bool {
        return switch (expr.kind) {
            .int, .float, .boolean, .string, .bytes, .duration, .null => true,
            else => false,
        };
    }

    fn preferListPattern(self: *Findings, stmt: *const ast.Stmt, branch: @FieldType(ast.Stmt.Kind, "if")) !void {
        if (branch.otherwise) |fallback| if (fallback == .@"if") return;
        if (branch.comprehension_filter != null) return;
        var conditions: std.ArrayList(*const ast.Expr) = .empty;
        try self.collectAndConjuncts(branch.cond, &conditions);
        if (conditions.items.len == 0) return;
        const bound = conditions.items[0];
        if (bound.kind != .binary) return;
        const bound_binary = bound.kind.binary;
        if (bound_binary.op != .eq and bound_binary.op != .ge) return;
        if (bound_binary.rhs.kind != .int or bound_binary.rhs.kind.int < 0 or bound_binary.rhs.kind.int > 16) return;
        const count: usize = @intCast(bound_binary.rhs.kind.int);
        if (bound_binary.lhs.kind != .method) return;
        const len_method = bound_binary.lhs.kind.method;
        if (len_method.conversion or len_method.args.len != 0 or len_method.named.len != 0 or !std.mem.eql(u8, len_method.name, "len")) return;
        const base = unparenLocal(len_method.receiver);
        if (base.kind != .name) return;
        const subject = base.kind.name;
        if (self.analysis.facts.table.desc(self.analysis.facts.types[base.id]) != .list) return;
        if (!self.receiverStable(subject)) return;
        if (std.mem.indexOfScalar(u8, self.source.slice(stmt.span), '#') != null) return;
        var elements: std.ArrayList([]const u8) = .empty;
        for (0..count) |_| try elements.append(self.arena, "_");
        for (conditions.items[1..]) |condition| {
            if (condition.kind != .binary) return;
            const binary = condition.kind.binary;
            if (binary.op != .eq) return;
            const index = listPatternIndex(binary.lhs, subject) orelse return;
            if (index >= count) return;
            if (!listPatternLiteral(binary.rhs)) return;
            if (!std.mem.eql(u8, elements.items[index], "_")) return;
            elements.items[index] = self.source.slice(binary.rhs.span);
        }
        var names: std.StringHashMapUnmanaged(void) = .empty;
        var extracted: usize = 0;
        var body_start: usize = branch.then.span.start + 1;
        for (branch.then.stmts) |let_stmt| {
            if (let_stmt.kind != .let) break;
            const binding = let_stmt.kind.let;
            if (binding.ty != null) break;
            if (binding.fields != null) return;
            const name = binding.name orelse return;
            const index = listPatternIndex(binding.value, subject) orelse break;
            if (index >= count) break;
            if (!std.mem.eql(u8, elements.items[index], "_")) return;
            if (std.mem.eql(u8, name, subject)) return;
            const entry = try names.getOrPut(self.arena, name);
            if (entry.found_existing) return;
            elements.items[index] = name;
            body_start = let_stmt.span.end;
            if (body_start < self.source.text.len and self.source.text[body_start] == '\r') body_start += 1;
            if (body_start < self.source.text.len and self.source.text[body_start] == '\n') body_start += 1;
            extracted += 1;
        }
        if (extracted == 0) return;
        if (bound_binary.op == .ge) try elements.append(self.arena, "..");
        if (body_start > branch.then.span.end or branch.then.span.end > stmt.span.end) return;
        var element_list: std.Io.Writer.Allocating = .init(self.arena);
        for (elements.items, 0..) |element, index| {
            if (index != 0) try element_list.writer.writeAll(", ");
            try element_list.writer.writeAll(element);
        }
        const body = self.source.text[body_start..branch.then.span.end];
        const suffix = self.source.text[branch.then.span.end..stmt.span.end];
        const replacement = try std.fmt.allocPrint(self.arena, "if let [{s}] = {s} {{\n{s}{s}", .{ element_list.written(), subject, body, suffix });
        try self.add("lint.prefer-list-pattern", "prefer a list pattern for bounded element extraction", "length establishes every element bound before extraction", stmt.span, .{ .span = stmt.span, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "bind the list elements after structural matching -> {s}", .{replacement});
    }

    fn preferEmptyMapLiteral(self: *Findings, binding: anytype) !void {
        const ty = binding.ty orelse return;
        if (!typeExprIsMap(ty) or !isMapEmptyCall(binding.value)) return;
        const span = binding.value.span;
        try self.add("lint.prefer-empty-map-literal", "use `{}` for an empty map", "`{}` is the empty-map literal in map-typed contexts", span, .{ .span = span, .replacement = "{}" });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = "replace `map.empty()` with `{}` -> {}";
    }

    fn preferStringConcat(self: *Findings, value: *const ast.Expr, method: @FieldType(ast.Expr.Kind, "method")) !void {
        if (method.conversion or method.named.len != 0 or !std.mem.eql(u8, method.name, "join")) return;
        if (method.receiver.kind != .list) return;
        const items = method.receiver.kind.list;
        if (items.len == 0) return;
        for (items) |item| if (item.kind == .spread) return;
        const separator_empty = if (method.args.len == 0)
            true
        else if (method.args.len == 1)
            method.args[0].kind == .string and method.args[0].kind.string.len == 0
        else
            false;
        if (!separator_empty) return;
        var out: std.Io.Writer.Allocating = .init(self.arena);
        for (items, 0..) |item, index| {
            if (index != 0) try out.writer.writeAll(" + ");
            try out.writer.writeAll(self.source.slice(item.span));
        }
        const replacement = try self.arena.dupe(u8, out.written());
        try self.add("lint.prefer-string-concat", "prefer `+` over `[a, b].join(\"\")` for string concatenation", "use `+` instead", value.span, .{ .span = value.span, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "rewrite with `+` -> {s}", .{replacement});
    }

    fn streamProducerSuggestions(self: *Findings, statements: []const *const ast.Stmt) !void {
        var candidates: std.ArrayList(StreamProducerCandidate) = .empty;
        for (statements) |stmt| {
            if (stmt.kind != .func) continue;
            const function = stmt.kind.func;
            if (function.kind != .proc or function.cli) continue;
            const ret = function.ret orelse continue;
            if (!returnListTypeExpr(ret)) continue;
            const body = function.body;
            if (body.stmts.len == 0) continue;
            const final_statement = body.stmts[body.stmts.len - 1];
            for (body.stmts) |inner| {
                const empty = emptyListVar(inner) orelse continue;
                if (!stmtReturnsValueFrom(final_statement, empty.name)) continue;
                try candidates.append(self.arena, .{
                    .function = function,
                    .function_name = function.name,
                    .accumulator_name = empty.name,
                    .span = inner.span,
                });
            }
        }
        if (candidates.items.len == 0) return;
        for (candidates.items) |*candidate| try self.streamProducerScanAssignments(candidate.function.body, candidate);
        var consumed: std.StringHashMapUnmanaged(void) = .empty;
        for (statements) |stmt| try self.streamProducerCollectConsumers(stmt, &consumed);
        var selected: std.AutoHashMapUnmanaged(*const ast.Func, void) = .empty;
        for (candidates.items) |candidate| {
            if (!candidate.saw_push or candidate.assigned_another_way) continue;
            if (selected.contains(candidate.function) or !consumed.contains(candidate.function_name)) continue;
            try selected.put(self.arena, candidate.function, {});
            try self.diagnostics.append(self.arena, .{
                .severity = .warn,
                .code = "lint.prefer-stream-producer",
                .message = try std.fmt.allocPrint(self.arena, "proc `{s}` builds list `{s}` item-by-item and is consumed lazily; consider a `stream` producer", .{ candidate.function_name, candidate.accumulator_name }),
                .span = candidate.span,
                .label = "`yield` can avoid materializing this list for direct stream consumers",
                .primary_marker = '-',
            });
        }
    }

    fn streamProducerScanAssignments(self: *Findings, value: anytype, candidate: *StreamProducerCandidate) error{OutOfMemory}!void {
        const T = @TypeOf(value);
        if (T == *ast.Stmt or T == *const ast.Stmt) {
            if (value.kind == .func) return;
            if (value.kind == .assign) {
                const assign = value.kind.assign;
                if (std.mem.eql(u8, assign.name, candidate.accumulator_name) and value.span.start > candidate.span.end) {
                    if (stmtIsPushAssignment(value, candidate.accumulator_name)) {
                        candidate.saw_push = true;
                    } else {
                        candidate.assigned_another_way = true;
                    }
                }
            }
        }
        switch (@typeInfo(T)) {
            .pointer => |pointer| switch (pointer.size) {
                .one => try self.streamProducerScanAssignments(value.*, candidate),
                .slice => if (pointer.child != u8) {
                    for (value) |child| try self.streamProducerScanAssignments(child, candidate);
                },
                else => {},
            },
            .optional => if (value) |child| try self.streamProducerScanAssignments(child, candidate),
            .@"struct" => |structure| inline for (structure.field_names) |field| {
                try self.streamProducerScanAssignments(@field(value, field), candidate);
            },
            .@"union" => |info| if (info.tag_type != null) {
                switch (value) {
                    inline else => |child| try self.streamProducerScanAssignments(child, candidate),
                }
            },
            else => {},
        }
    }

    fn streamProducerCollectConsumers(self: *Findings, value: anytype, consumed: *std.StringHashMapUnmanaged(void)) error{OutOfMemory}!void {
        const T = @TypeOf(value);
        if (T == *ast.Stmt or T == *const ast.Stmt) {
            if (value.kind == .@"for") if (directCallName(value.kind.@"for".iterable)) |name| try consumed.put(self.arena, name, {});
        }
        if (T == *ast.Expr or T == *const ast.Expr) {
            if (structuredPipelineInput(value)) |input| if (directCallName(input)) |name| try consumed.put(self.arena, name, {});
        }
        switch (@typeInfo(T)) {
            .pointer => |pointer| switch (pointer.size) {
                .one => try self.streamProducerCollectConsumers(value.*, consumed),
                .slice => if (pointer.child != u8) {
                    for (value) |child| try self.streamProducerCollectConsumers(child, consumed);
                },
                else => {},
            },
            .optional => if (value) |child| try self.streamProducerCollectConsumers(child, consumed),
            .@"struct" => |structure| inline for (structure.field_names) |field| {
                try self.streamProducerCollectConsumers(@field(value, field), consumed);
            },
            .@"union" => |info| if (info.tag_type != null) {
                switch (value) {
                    inline else => |child| try self.streamProducerCollectConsumers(child, consumed),
                }
            },
            else => {},
        }
    }

    fn comprehensionSuggestions(self: *Findings, statements: []const *const ast.Stmt) !void {
        try self.comprehensionSequence(statements);
        for (statements) |stmt| try self.comprehensionNested(stmt);
    }

    fn comprehensionNested(self: *Findings, value: anytype) error{ OutOfMemory, WriteFailed, VerificationFailed }!void {
        const T = @TypeOf(value);
        if (T == ast.Block and value.comprehension) return;
        if (T == ast.Block) try self.comprehensionSequence(value.stmts);
        switch (@typeInfo(T)) {
            .pointer => |pointer| switch (pointer.size) {
                .one => try self.comprehensionNested(value.*),
                .slice => if (pointer.child != u8) {
                    for (value) |child| try self.comprehensionNested(child);
                },
                else => {},
            },
            .optional => if (value) |child| try self.comprehensionNested(child),
            .@"struct" => |structure| inline for (structure.field_names) |field| {
                try self.comprehensionNested(@field(value, field));
            },
            .@"union" => |info| if (info.tag_type != null) {
                switch (value) {
                    inline else => |child| try self.comprehensionNested(child),
                }
            },
            else => {},
        }
    }

    fn comprehensionSequence(self: *Findings, statements: []const *const ast.Stmt) !void {
        if (statements.len < 2) return;
        for (statements[0 .. statements.len - 1], 0..) |var_stmt, index| {
            const loop_stmt = statements[index + 1];
            if (loop_stmt.kind != .@"for") continue;
            const loop = loop_stmt.kind.@"for";
            if (loop.pipeline or loop.comprehension != null) continue;
            try self.lintSuggestListComp(var_stmt, loop_stmt);
            try self.lintSuggestMapComp(var_stmt, loop_stmt);
        }
    }

    /// Matches of two arms that a pattern condition replaces.
    fn conditionals(self: *Findings) !void {
        const file = self.source.files[self.file_index];
        var results: conditional.Results = .empty;
        try self.resultSubjects(self.analysis.entry.stmts, file.start, &results);
        const found = try conditional.rewrites(self.arena, self.source.text[file.start..file.end], &results, self.line_width);
        for (found) |rewrite| {
            const span: Span = .{ .start = @intCast(file.start + rewrite.span.start), .end = @intCast(file.start + rewrite.span.end) };
            const edit: ?Edit = if (rewrite.replacement) |text| .{ .span = span, .replacement = text } else null;
            if (rewrite.boolean) {
                try self.add("lint.boolean-pattern-test", "boolean match can use a pattern test", "test the selected pattern with `is`", span, edit);
            } else try self.add("lint.pattern-conditional", "two-arm match can use a pattern conditional", "bind the selected pattern with `if let`", span, edit);
            if (edit) |written| self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "use a {s} -> {s}", .{ if (rewrite.boolean) "non-binding pattern test" else "pattern conditional", if (rewrite.boolean) self.printedExpression(written.replacement) else written.replacement });
        }
    }

    /// The spans of the values that a `match` takes and that are a `Result`.
    fn resultSubjects(self: *Findings, value: anytype, offset: u32, results: *conditional.Results) error{OutOfMemory}!void {
        const T = @TypeOf(value);
        if (T == *ast.Stmt or T == *const ast.Stmt) {
            if (value.kind == .result_match) try self.resultSubject(value.kind.result_match.value, offset, results);
        } else if (T == *ast.Expr or T == *const ast.Expr) switch (value.kind) {
            .scalar_match => |m| try self.resultSubject(m.subject, offset, results),
            .result_match_values => |m| try self.resultSubject(m.value, offset, results),
            .result_match => |m| try self.resultSubject(m.value, offset, results),
            else => {},
        };
        switch (@typeInfo(T)) {
            .pointer => |pointer| switch (pointer.size) {
                .one => try self.resultSubjects(value.*, offset, results),
                .slice => if (pointer.child != u8) for (value) |child| try self.resultSubjects(child, offset, results),
                else => {},
            },
            .optional => if (value) |child| try self.resultSubjects(child, offset, results),
            .@"struct" => |structure| inline for (structure.field_names) |field| try self.resultSubjects(@field(value, field), offset, results),
            .@"union" => |info| if (info.tag_type != null) switch (value) {
                inline else => |child| try self.resultSubjects(child, offset, results),
            },
            else => {},
        }
    }

    fn resultSubject(self: *Findings, value: *const ast.Expr, offset: u32, results: *conditional.Results) !void {
        const facts = &self.analysis.facts;
        const subject = unparenLocal(value);
        if (subject.span.start < offset) return;
        switch (facts.table.desc(facts.types[subject.id])) {
            .result, .typed_result => try results.put(self.arena, .{ .start = subject.span.start - offset, .end = subject.span.end - offset }, {}),
            else => {},
        }
    }

    fn builtLists(self: *Findings) !void {
        const file = self.source.files[self.file_index];
        const found = try collect.built(self.arena, self.source.text[file.start..file.end], self.line_width);
        for (found) |list| {
            const span: Span = .{ .start = @intCast(file.start + list.span.start), .end = @intCast(file.start + list.span.end) };
            const declaration: Span = .{ .start = @intCast(file.start + list.declaration.start), .end = @intCast(file.start + list.declaration.end) };
            // The comprehension rules rewrite the same statements. One in a
            // block below comes later.
            if (!self.keyed.collect_without_comprehensions) {
                if (for (self.diagnostics.items) |other| {
                    if (!std.mem.eql(u8, other.code, "lint.prefer-list-comp") and !std.mem.eql(u8, other.code, "lint.prefer-map-comp")) continue;
                    const edit = other.fix_edit orelse continue;
                    if (edit.span.start >= span.end or span.start >= edit.span.end) continue;
                    if (for (list.block) |stmt| {
                        if (file.start + stmt.span.start == edit.span.start) break true;
                    } else false) break true;
                } else false) continue;
            }
            try self.add("lint.prefer-collect",
                try std.fmt.allocPrint(self.arena, "`{s}` is declared empty and then only appended to; build it with `collect {{ ... }}`", .{list.name}),
                "each append to this list becomes a `yield`", declaration, .{ .span = span, .replacement = list.replacement });
            self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "build the list with `collect` -> {s}", .{list.replacement});
        }
    }

    fn accumulatorQualifiers(self: *Findings, initial: *const ast.Stmt, accumulator: []const u8) !?AccumulatorQualifiers {
        var qualifiers: std.ArrayList([]const u8) = .empty;
        var stmt = initial;
        while (true) {
            var block: *const ast.Block = undefined;
            var loop_body = false;
            switch (stmt.kind) {
                .@"for" => |loop| {
                    if (loop.pipeline or loop.comprehension != null) return null;
                    if (bindingTargetContainsName(loop.binding, accumulator) or exprReferencesName(loop.iterable, accumulator)) return null;
                    const iter_src = self.source.slice(loop.iterable.span);
                    const target = try formatBindingTarget(self.arena, loop.binding);
                    try qualifiers.append(self.arena, try std.fmt.allocPrint(self.arena, "for {s} in {s}", .{ target, iter_src }));
                    block = loop.body;
                    loop_body = true;
                },
                .@"if" => |branch| {
                    if (branch.otherwise != null or branch.comprehension_filter != null) return null;
                    if (branch.cond.kind == .scalar_match and branch.cond.kind.scalar_match.pattern_condition) return null;
                    if (exprReferencesName(branch.cond, accumulator)) return null;
                    // Rust doesn't rewrite `list = list.push(item) when ...`.
                    if (branch.then.stmts.len == 1 and branch.then.stmts[0].spelling == .postfix_guard) return null;
                    const condition = self.source.slice(branch.cond.span);
                    try qualifiers.append(self.arena, try std.fmt.allocPrint(self.arena, "if {s}", .{condition}));
                    block = branch.then;
                },
                else => break,
            }
            if (block.parameters.len != 0) return null;
            var position: usize = 0;
            while (loop_body and position < block.stmts.len) {
                const kept = (try self.keptItemCondition(block.stmts[position], accumulator)) orelse break;
                try qualifiers.append(self.arena, try std.fmt.allocPrint(self.arena, "if {s}", .{kept}));
                position += 1;
            }
            if (position >= block.stmts.len) return null;
            stmt = block.stmts[position];
            position += 1;
            if (position != block.stmts.len) return null;
        }
        if (qualifiers.items.len == 0 or !std.mem.startsWith(u8, qualifiers.items[0], "for ")) return null;
        return .{ .qualifiers = qualifiers, .stmt = stmt };
    }

    fn keptItemCondition(self: *Findings, guard: *const ast.Stmt, accumulator: []const u8) !?[]const u8 {
        if (guard.kind != .@"if") return null;
        const branch = guard.kind.@"if";
        if (branch.comprehension_filter != null) return null;
        var unless = false;
        var action: *const ast.Stmt = undefined;
        if (branch.otherwise) |fallback| {
            if (branch.then.stmts.len != 0) return null;
            switch (fallback) {
                .block => |block| {
                    if (block.stmts.len != 1 or block.stmts[0].spelling != .postfix_guard) return null;
                    action = block.stmts[0];
                    unless = true;
                },
                .@"if" => return null,
            }
        } else {
            if (branch.then.stmts.len != 1 or branch.then.stmts[0].spelling != .postfix_guard) return null;
            action = branch.then.stmts[0];
        }
        if (action.kind != .@"continue" or exprReferencesName(branch.cond, accumulator)) return null;
        const text = std.mem.trimEnd(u8, self.source.slice(guard.span), " \t\r\n");
        if (!std.mem.startsWith(u8, text, "continue")) return null;
        var rest = std.mem.trimStart(u8, text["continue".len..], " \t\r\n");
        const keyword = if (unless) "unless" else "when";
        if (!std.mem.startsWith(u8, rest, keyword)) return null;
        rest = rest[keyword.len..];
        if (rest.len == 0 or (rest[0] != ' ' and rest[0] != '\t' and rest[0] != '\r' and rest[0] != '\n')) return null;
        const written = std.mem.trimStart(u8, rest, " \t\r\n");
        if (unless) {
            const value = try self.arena.dupe(u8, written);
            return value;
        }
        const end = guard.span.start + @as(u32, @intCast(text.len));
        const written_span = Span{ .start = end - @as(u32, @intCast(written.len)), .end = end };
        const value = try self.negatedCondition(branch.cond, written_span);
        return value;
    }

    fn negatedCondition(self: *Findings, condition: *const ast.Expr, written_span: Span) !?[]const u8 {
        const text = self.source.slice(written_span);
        switch (condition.kind) {
            .unary => |unary| {
                if (unary.op != .not) return null;
                if (!std.mem.startsWith(u8, text, "!")) return null;
                const operand = std.mem.trimStart(u8, text[1..], " \t\r\n");
                if (std.mem.startsWith(u8, operand, "(")) return null;
                const value = try self.arena.dupe(u8, operand);
                return value;
            },
            .name, .field, .call, .method, .index => {
                if (std.mem.startsWith(u8, text, "(")) return null;
                const value = try std.fmt.allocPrint(self.arena, "! {s}", .{text});
                return value;
            },
            .binary => |binary| {
                const original, const negated = switch (binary.op) {
                    .eq => .{ "==", "!=" },
                    .ne => .{ "!=", "==" },
                    else => return null,
                };
                const between_start: usize = binary.lhs.span.end;
                const between_end: usize = binary.rhs.span.start;
                if (between_start > between_end or between_end > self.source.text.len) return null;
                const between = self.source.text[between_start..between_end];
                const offset = std.mem.indexOf(u8, between, original) orelse return null;
                const operator = between_start + offset;
                const prefix = self.source.text[written_span.start..@intCast(operator)];
                const suffix = self.source.text[@intCast(operator + original.len)..written_span.end];
                const value = try std.fmt.allocPrint(self.arena, "{s}{s}{s}", .{ prefix, negated, suffix });
                return value;
            },
            else => return null,
        }
    }

    fn appendedListElement(self: *Findings, stmt: *const ast.Stmt, name: []const u8) ?*const ast.Expr {
        _ = self;
        if (stmt.kind != .assign) return null;
        const assign = stmt.kind.assign;
        if (assign.target != null or !std.mem.eql(u8, assign.name, name)) return null;
        if (assign.op == .set) {
            const value = assign.value;
            if (value.kind != .method) return null;
            const method = value.kind.method;
            if (method.conversion or method.named.len != 0 or method.args.len != 1 or !std.mem.eql(u8, method.name, "push")) return null;
            if (method.receiver.kind != .name or !std.mem.eql(u8, method.receiver.kind.name, name)) return null;
            const argument = method.args[0];
            if (argument.kind == .spread or argument.kind == .named_spread) return null;
            return argument;
        }
        if (assign.op == .add) {
            if (assign.value.kind != .list or assign.value.kind.list.len != 1) return null;
            const item = assign.value.kind.list[0];
            if (item.kind == .spread) return null;
            return item;
        }
        return null;
    }

    fn accumulatorAnnotation(self: *Findings, ty: ?*const ast.TypeExpr) ![]const u8 {
        const annotation_type = ty orelse return "";
        const value = try std.fmt.allocPrint(self.arena, ": {s}", .{self.source.slice(annotation_type.span)});
        return value;
    }

    fn accumulatorReplacement(self: *Findings, span: Span, name: []const u8, annotation: []const u8, open: []const u8, projection: []const u8, close: []const u8, qualifiers: []const []const u8) ![]const u8 {
        var for_count: usize = 0;
        for (qualifiers) |qualifier| if (std.mem.startsWith(u8, qualifier, "for ")) {
            for_count += 1;
        };
        if (for_count == 1 and qualifiers.len <= 2) {
            var one: std.Io.Writer.Allocating = .init(self.arena);
            try one.writer.print("var {s}{s} = {s}{s}", .{ name, annotation, open, projection });
            for (qualifiers) |qualifier| try one.writer.print(" {s}", .{qualifier});
            try one.writer.print("{s}\n", .{close});
            const one_line = try self.arena.dupe(u8, one.written());
            const trimmed = std.mem.trimEnd(u8, one_line, " \t\r\n");
            const line_start = if (std.mem.lastIndexOfScalar(u8, self.source.text[0..span.start], '\n')) |last| last + 1 else 0;
            const width = scalarCount(self.source.text[line_start..span.start]) + scalarCount(trimmed);
            if (width <= self.line_width and std.mem.indexOfScalar(u8, trimmed, '\n') == null) return one_line;
        }
        const line_start = if (std.mem.lastIndexOfScalar(u8, self.source.text[0..span.start], '\n')) |last| last + 1 else 0;
        const indent = self.source.text[line_start..span.start];
        var text: std.Io.Writer.Allocating = .init(self.arena);
        try text.writer.print("var {s}{s} = {s}\n{s}  {s}\n", .{ name, annotation, open, indent, projection });
        for (qualifiers) |qualifier| try text.writer.print("{s}  {s}\n", .{ indent, qualifier });
        try text.writer.print("{s}{s}\n", .{ indent, close });
        const value = try self.arena.dupe(u8, text.written());
        return value;
    }

    fn lintSuggestListComp(self: *Findings, var_stmt: *const ast.Stmt, for_stmt: *const ast.Stmt) !void {
        if (var_stmt.kind != .let) return;
        const binding = var_stmt.kind.let;
        if (!binding.mutable or binding.fields != null) return;
        const var_name = binding.name orelse return;
        if (binding.value.kind != .list or binding.value.kind.list.len != 0) return;
        const found = (try self.accumulatorQualifiers(for_stmt, var_name)) orelse return;
        const push_expr = self.appendedListElement(found.stmt, var_name) orelse return;
        if (exprReferencesName(push_expr, var_name)) return;
        if (binding.ty) |ty| if (!typeExprIsList(ty)) return;
        const push_src = self.source.slice(push_expr.span);
        const annotation = try self.accumulatorAnnotation(binding.ty);
        const replacement = try self.accumulatorReplacement(var_stmt.span, var_name, annotation, "[", push_src, "]", found.qualifiers.items);
        const combined_end = spanEndAfterFollowingNewlines(self.source.text, for_stmt.span.end);
        const combined = Span{ .start = var_stmt.span.start, .end = combined_end };
        if (std.mem.indexOfScalar(u8, self.source.text[combined.start..combined.end], '#') != null) return;
        try self.add("lint.prefer-list-comp", try std.fmt.allocPrint(self.arena, "use a list comprehension instead of building `{s}` with a for loop", .{var_name}), "this for loop only builds a list", for_stmt.span, .{ .span = combined, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "convert to list comprehension -> {s}", .{replacement});
    }

    fn lintSuggestMapComp(self: *Findings, var_stmt: *const ast.Stmt, for_stmt: *const ast.Stmt) !void {
        if (var_stmt.kind != .let) return;
        const binding = var_stmt.kind.let;
        if (!binding.mutable or binding.fields != null) return;
        const var_name = binding.name orelse return;
        const initializer = binding.value;
        const empty_literal = initializer.kind == .record and initializer.kind.record.len == 0;
        const map_context = (if (binding.ty) |ty| typeExprIsMap(ty) else false) or self.analysis.facts.table.desc(self.analysis.facts.types[initializer.id]) == .map;
        if (!isMapEmptyCall(initializer) and !(empty_literal and map_context)) return;
        const found = (try self.accumulatorQualifiers(for_stmt, var_name)) orelse return;
        if (found.stmt.kind != .assign) return;
        const assign = found.stmt.kind.assign;
        if (assign.op != .set or assign.target == null or !std.mem.eql(u8, assign.name, var_name)) return;
        const target = assign.target.?;
        if (target.kind != .index or target.kind.index.access != .direct) return;
        const index = target.kind.index;
        if (index.target.kind != .name or !std.mem.eql(u8, index.target.kind.name, var_name)) return;
        if (exprReferencesName(index.index, var_name) or exprReferencesName(assign.value, var_name)) return;
        const key_src = self.source.slice(index.index.span);
        const value_src = self.source.slice(assign.value.span);
        const projection = if (mapCompKeyCanBeBare(index.index))
            try std.fmt.allocPrint(self.arena, "{s}: {s}", .{ key_src, value_src })
        else
            try std.fmt.allocPrint(self.arena, "[{s}]: {s}", .{ key_src, value_src });
        const annotation = try self.accumulatorAnnotation(binding.ty);
        const replacement = try self.accumulatorReplacement(var_stmt.span, var_name, annotation, "{", projection, "}", found.qualifiers.items);
        const combined_end = spanEndAfterFollowingNewlines(self.source.text, for_stmt.span.end);
        const combined = Span{ .start = var_stmt.span.start, .end = combined_end };
        if (std.mem.indexOfScalar(u8, self.source.text[combined.start..combined.end], '#') != null) return;
        try self.add("lint.prefer-map-comp", try std.fmt.allocPrint(self.arena, "use a map comprehension instead of building `{s}` with a for loop", .{var_name}), "this for loop only builds a map", for_stmt.span, .{ .span = combined, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "convert to map comprehension -> {s}", .{replacement});
    }

    fn boolMapElement(self: *Findings, ty: *const ast.TypeExpr) ?[]const u8 {
        if (ty.optional or ty.module != null or !std.mem.eql(u8, ty.name, "Map") or (ty.args.len != 1 and ty.args.len != 2)) return null;
        const value = ty.args[ty.args.len - 1];
        if (value.optional or value.module != null or value.args.len != 0 or !std.mem.eql(u8, value.name, "Bool")) return null;
        return if (ty.args.len == 1) "Str" else self.source.slice(ty.args[0].span);
    }

    fn mapSets(self: *Findings, stmts: []const *const ast.Stmt) !void {
        for (stmts, 0..) |stmt, pos| {
            if (stmt.kind != .let or !stmt.kind.let.mutable) continue;
            const binding = stmt.kind.let;
            const ty = binding.ty orelse continue;
            const element = self.boolMapElement(ty) orelse continue;
            const name = binding.name orelse continue;
            const ref = self.analysis.facts.bindings.get(stmt) orelse continue;
            if (ref != .local or self.nameInScope(name) or !self.isEmptyMapLiteralSource(binding.value) or fmt.containsComment(self.source.slice(stmt.span))) continue;
            var plan: SetRewrite = .{ .lint = self, .name = name, .ref = ref };
            if (!try plan.scan(stmts[pos + 1 ..]) or !plan.stored) continue;
            var replacement: std.ArrayList(u8) = .empty;
            try replacement.appendSlice(self.arena, try std.fmt.allocPrint(self.arena, "var {s}: Set[{s}] = set.empty()", .{ name, element }));
            var end = stmt.span.end;
            for (plan.edits.items) |edit| {
                if (edit.span.start < end) break;
                try replacement.appendSlice(self.arena, self.source.text[end..edit.span.start]);
                try replacement.appendSlice(self.arena, edit.replacement);
                end = edit.span.end;
            } else {
                const message = try std.fmt.allocPrint(self.arena, "`{s}` is a map used as a set; its values are only ever `true`", .{name});
                const label = try std.fmt.allocPrint(self.arena, "this is a `Set[{s}]`", .{element});
                try self.add("lint.prefer-set", message, label, ty.span, .{
                    .span = .{ .start = stmt.span.start, .end = end },
                    .replacement = replacement.items,
                });
                const head = "var : ".len + name.len;
                self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "make `{s}` a `Set[{s}]` -> {s}", .{ name, element, replacement.items[head..] });
                try self.set_fixes.put(self.arena, ty.span.start, {});
            }
        }
    }

    const SetRewrite = struct {
        lint: *Findings,
        name: []const u8,
        ref: zxsh.check.Ref,
        edits: std.ArrayList(Edit) = .empty,
        stored: bool = false,

        fn assignment(self: *SetRewrite, stmt: *const ast.Stmt) !bool {
            const lint = self.lint;
            const assign = stmt.kind.assign;
            const target_ref = lint.analysis.facts.bindings.get(stmt) orelse return false;
            if (!std.meta.eql(self.ref, target_ref) or assign.op != .set or fmt.containsComment(lint.source.slice(stmt.span))) return false;
            if (assign.target == null and assign.value.kind == .method) {
                const method = assign.value.kind.method;
                if (std.mem.eql(u8, method.name, "remove") and exprIsDirectName(method.receiver, self.name) and method.args.len == 1 and method.named.len == 0)
                    return self.scan(method.args[0]);
            }
            const parts: MapSetParts = if (assign.target) |target| blk: {
                if (target.kind != .index) return false;
                break :blk .{ .base = target.kind.index.target, .key = target.kind.index.index, .value = assign.value };
            } else lint.mapSetParts(assign.value) orelse return false;
            if (!exprIsDirectName(parts.base, self.name) or parts.value.kind != .boolean or !parts.value.kind.boolean or
                exprReferencesName(parts.key, self.name) or astHasAssign(parts.key, self.name)) return false;
            const text = try std.fmt.allocPrint(lint.arena, "{s} = {s}.add({s})", .{ self.name, self.name, lint.source.slice(parts.key.span) });
            try self.edits.append(lint.arena, .{ .span = stmt.span, .replacement = text });
            self.stored = true;
            return true;
        }

        fn scan(self: *SetRewrite, value: anytype) error{OutOfMemory}!bool {
            const T = @TypeOf(value);
            if (T == *ast.Stmt or T == *const ast.Stmt) {
                if (value.kind == .assign and std.mem.eql(u8, value.kind.assign.name, self.name)) return self.assignment(value);
                if (value.kind == .let and std.mem.eql(u8, value.kind.let.name orelse "", self.name)) return false;
            } else if (T == ast.FPart) {
                if (value == .text and wordCount(value.text, self.name) != 0) return false;
            } else if (T == ast.RecordField or T == ast.NamedArg) {
                // A label of this name can't be told from a use by its text.
                if (std.mem.eql(u8, value.name, self.name) and value.name_span.start != value.value.span.start) return false;
            } else if (T == *ast.Expr or T == *const ast.Expr) {
                if (exprIsDirectName(value, self.name)) return false;
                if (value.kind == .binary) {
                    const binary = value.kind.binary;
                    if (binary.op.isMembership() and exprIsDirectName(binary.rhs, self.name)) return self.scan(binary.lhs);
                }
                if (value.kind == .method) {
                    const method = value.kind.method;
                    if (exprIsDirectName(method.receiver, self.name)) {
                        if (method.named.len != 0 or method.args.len != 0 or !std.meta.eql(self.ref, self.lint.analysis.facts.refs[method.receiver.id])) return false;
                        if (std.mem.eql(u8, method.name, "keys")) {
                            // The arms of a `match` can share its subject.
                            for (self.edits.items) |edit| if (std.meta.eql(edit.span, method.name_span)) return true;
                            try self.edits.append(self.lint.arena, .{ .span = method.name_span, .replacement = "to_list" });
                            return true;
                        }
                        return std.mem.eql(u8, method.name, "len") or std.mem.eql(u8, method.name, "is_empty");
                    }
                }
            }
            switch (@typeInfo(T)) {
                .pointer => |pointer| switch (pointer.size) {
                    .one => return self.scan(value.*),
                    .slice => if (pointer.child != u8) {
                        for (value) |child| if (!try self.scan(child)) return false;
                    },
                    else => {},
                },
                .optional => if (value) |child| return self.scan(child),
                .@"struct" => |structure| inline for (structure.field_names) |field| {
                    if (!try self.scan(@field(value, field))) return false;
                },
                .@"union" => |info| if (info.tag_type != null) switch (value) {
                    inline else => |child| return self.scan(child),
                },
                else => {},
            }
            return true;
        }
    };

    /// A `while` whose counter only walks a list is a `for` loop.
    fn counterLoops(self: *Findings, block: *const ast.Block) !void {
        for (block.stmts, 0..) |stmt, at| {
            if (stmt.kind != .@"while" or at == 0) continue;
            const found = self.counterLoop(block, at) orelse continue;
            const start = self.source.slice(found.start);
            const head = if (found.reads)
                try std.fmt.allocPrint(self.arena, "for {s}, {s} in {s} {{", .{ found.counter, found.item, found.list })
            else if (std.mem.eql(u8, start, "0"))
                try std.fmt.allocPrint(self.arena, "for {s} in {s} {{", .{ found.item, found.list })
            else
                try std.fmt.allocPrint(self.arena, "for {s} in {s}[{s}..] {{", .{ found.item, found.list, start });
            const label = try std.fmt.allocPrint(self.arena, "this loop walks the list by index; write `{s} ... }}`", .{head});
            const edit = try self.counterEdit(block, found.bound_at, at, head);
            try self.add("lint.prefer-for-index", "prefer a `for` loop over a counter that only walks a list", label, .{ .start = stmt.span.start, .end = stmt.kind.@"while".cond.span.end }, edit);
            if (edit) |replaced| self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "rewrite as a `for` loop -> {s}", .{replaced.replacement});
        }
    }

    const CounterLoop = struct { bound_at: usize, counter: []const u8, start: Span, list: []const u8, item: []const u8, reads: bool };

    /// The counter loop that the `while` at `stmts[at]` forms with an earlier
    /// `var`, when a `for` loop is the same program.
    fn counterLoop(self: *Findings, block: *const ast.Block, at: usize) ?CounterLoop {
        const stmts = block.stmts;
        const loop = stmts[at].kind.@"while";
        const cond = unparenLocal(loop.cond);
        if (cond.kind != .binary or cond.kind.binary.op != .lt) return null;
        const left = unparenLocal(cond.kind.binary.lhs);
        const right = unparenLocal(cond.kind.binary.rhs);
        if (left.kind != .name or right.kind != .method) return null;
        const counter = left.kind.name;
        const len = right.kind.method;
        if (!std.mem.eql(u8, len.name, "len") or len.args.len != 0 or len.named.len != 0 or len.receiver.kind != .name) return null;
        const list = len.receiver.kind.name;
        const facts = &self.analysis.facts;
        if (std.mem.eql(u8, list, counter) or facts.table.desc(facts.types[len.receiver.id]) != .list) return null;
        const bound_at = earlierBinding(stmts[0..at], counter) orelse return null;
        const declared = stmts[bound_at].kind.let;
        if (!declared.mutable or declared.ty != null or declared.name == null) return null;
        const start = self.source.slice(declared.value.span);
        for (start) |c| if (!std.ascii.isDigit(c)) return null;
        if (start.len == 0 or (start.len > 1 and start[0] == '0')) return null;
        const text = self.source.text;
        if (wordCount(text[stmts[bound_at].span.end..stmts[at].span.start], counter) != 0) return null;
        const immutable = if (earlierBinding(stmts[0..at], list)) |index| !stmts[index].kind.let.mutable else self.immutableName(list);
        if (!immutable) return null;
        const body = loop.body.stmts;
        if (body.len < 3 or body[0].kind != .let or body[body.len - 1].kind != .assign) return null;
        const first = body[0].kind.let;
        const item = first.name orelse return null;
        const value = unparenLocal(first.value);
        if (first.mutable or first.constant or first.ty != null or value.kind != .index) return null;
        if (std.mem.eql(u8, item, counter) or std.mem.eql(u8, item, list) or std.mem.eql(u8, item, "_")) return null;
        const access = value.kind.index;
        if (access.access != .direct or !exprIsDirectName(access.target, list) or !exprIsDirectName(access.index, counter)) return null;
        const increment = body[body.len - 1].kind.assign;
        if (increment.target != null or increment.op != .add or !std.mem.eql(u8, increment.name, counter) or
            !std.mem.eql(u8, self.source.slice(increment.value.span), "1")) return null;
        const middle = text[body[1].span.start..body[body.len - 2].span.end];
        if (mayAssign(middle, counter) or wordCount(middle, "continue") != 0) return null;
        if (wordCount(text[stmts[at].span.end..block.span.end], counter) != 0) return null;
        const reads = wordCount(middle, counter) != 0;
        if (reads and !std.mem.eql(u8, start, "0")) return null;
        return .{ .bound_at = bound_at, .counter = counter, .start = declared.value.span, .list = list, .item = item, .reads = reads };
    }

    /// The last of `stmts` that may bind `name`; which names a pattern binds is
    /// not read.
    fn earlierBinding(stmts: []const *const ast.Stmt, name: []const u8) ?usize {
        var index = stmts.len;
        while (index > 0) {
            index -= 1;
            if (stmts[index].kind != .let) continue;
            const bound = stmts[index].kind.let.name orelse return index;
            if (std.mem.eql(u8, bound, name)) return index;
        }
        return null;
    }

    /// Whether `text` assigns the variable `name`, going by the operator that
    /// follows the name.
    fn mayAssign(text: []const u8, name: []const u8) bool {
        var at: usize = 0;
        while (std.mem.indexOfPos(u8, text, at, name)) |start| {
            at = start + name.len;
            if (wordCount(text[start -| 1..@min(text.len, at + 1)], name) == 0) continue;
            const rest = std.mem.trimStart(u8, text[at..], " \t");
            if (std.mem.startsWith(u8, rest, "++") or std.mem.startsWith(u8, rest, "--")) return true;
            const operator = if (rest.len != 0 and std.mem.indexOfScalar(u8, "+-*/%", rest[0]) != null) rest[1..] else rest;
            if (std.mem.startsWith(u8, operator, "=") and !std.mem.startsWith(u8, operator, "==")) return true;
        }
        return false;
    }

    fn onlyBlank(text: []const u8) bool {
        return std.mem.trim(u8, text, " \t\r\n").len == 0;
    }

    /// Replaces all from the counter's line through the loop, when its lines
    /// can move as they are and no comment is lost.
    fn counterEdit(self: *Findings, block: *const ast.Block, bound_at: usize, at: usize, head: []const u8) !?Edit {
        const text = self.source.text;
        const binding = block.stmts[bound_at].span;
        const loop = block.stmts[at];
        const body = loop.kind.@"while".body.stmts;
        const lineStart = struct {
            fn of(all: []const u8, offset: usize) usize {
                return if (std.mem.lastIndexOfScalar(u8, all[0..offset], '\n')) |found| found + 1 else 0;
            }
        }.of;
        const lineEnd = struct {
            fn of(all: []const u8, offset: usize) usize {
                return std.mem.indexOfScalarPos(u8, all, offset, '\n') orelse all.len;
            }
        }.of;
        const binding_line = lineStart(text, binding.start);
        const indent = text[binding_line..binding.start];
        for (indent) |c| if (c != ' ') return null;
        const loop_line = lineStart(text, loop.span.start);
        if (!std.mem.eql(u8, text[loop_line..loop.span.start], indent)) return null;
        const middle = body[1 .. body.len - 1];
        const increment = body[body.len - 1].span;
        const kept_start = lineStart(text, middle[0].span.start);
        const kept_end = lineEnd(text, textEnd(text, middle[middle.len - 1].span));
        for (body[1..]) |stmt| if (!onlyBlank(text[lineStart(text, stmt.span.start)..stmt.span.start])) return null;
        const loop_end = textEnd(text, loop.span);
        if (kept_end > increment.start or !std.mem.eql(u8, std.mem.trim(u8, text[textEnd(text, increment)..loop_end], " \t\r\n"), "}")) return null;
        const binding_line_end = lineEnd(text, textEnd(text, binding));
        if (!onlyBlank(text[textEnd(text, binding)..binding_line_end]) or binding_line_end >= loop.span.start) return null;
        // A blank line after the counter goes with it where it would open the
        // block or follow another blank line.
        var between = binding_line_end + 1;
        const next_line_end = lineEnd(text, between);
        const after_blank = binding_line >= 2 and onlyBlank(text[lineStart(text, binding_line - 1) .. binding_line - 1]);
        if (next_line_end < loop.span.start and onlyBlank(text[between..next_line_end]) and (bound_at == 0 or after_blank)) between = next_line_end + 1;
        if (fmt.containsComment(text[loop.span.start..kept_start]) or fmt.containsComment(text[kept_end..loop_end])) return null;
        const replacement = try std.fmt.allocPrint(self.arena, "{s}{s}{s}\n{s}\n{s}}}", .{ text[between..loop_line], indent, head, text[kept_start..kept_end], indent });
        const tree = syntax.parse(self.arena, replacement) catch |failure| switch (failure) {
            error.OutOfMemory => |e| return e,
            error.Unsupported => return null,
        };
        if (tree.statements.len != at - bound_at) return null;
        return .{ .span = .{ .start = @intCast(binding_line), .end = @intCast(loop_end) }, .replacement = replacement };
    }

    fn textEnd(text: []const u8, span: Span) usize {
        return span.start + std.mem.trimEnd(u8, text[span.start..span.end], " \t\r\n").len;
    }

    fn receiverStable(self: *const Findings, name: []const u8) bool {
        if (self.assignsName(name)) return false;
        return self.immutableName(name);
    }

    /// Whether anything in the file assigns to a variable called `name`.
    fn assignsName(self: *const Findings, name: []const u8) bool {
        return self.assigned_names.contains(name);
    }

    fn collectAssigned(self: *Findings, value: anytype) error{OutOfMemory}!void {
        const T = @TypeOf(value);
        if (T == *ast.Stmt or T == *const ast.Stmt) if (value.kind == .assign) try self.assigned_names.put(self.arena, value.kind.assign.name, {});
        switch (@typeInfo(T)) {
            .pointer => |pointer| switch (pointer.size) {
                .one => try self.collectAssigned(value.*),
                .slice => if (pointer.child != u8) for (value) |child| try self.collectAssigned(child),
                else => {},
            },
            .optional => if (value) |child| try self.collectAssigned(child),
            .@"struct" => |structure| inline for (structure.field_names) |field| try self.collectAssigned(@field(value, field)),
            .@"union" => |info| if (info.tag_type != null) switch (value) {
                inline else => |child| try self.collectAssigned(child),
            },
            else => {},
        }
    }

    fn immutableName(self: *const Findings, name: []const u8) bool {
        var index = self.names.items.len;
        while (index > 0) {
            index -= 1;
            if (std.mem.eql(u8, self.names.items[index], name)) return !self.name_mutability.items[index];
        }
        return false;
    }

    fn isEmptyMapLiteralSource(self: *const Findings, expr: *const ast.Expr) bool {
        switch (expr.kind) {
            .record => |fields| return fields.len == 0 and self.analysis.facts.table.desc(self.analysis.facts.types[expr.id]) == .map,
            .method => |method| return method.args.len == 0 and method.named.len == 0 and
                std.mem.eql(u8, method.name, "empty") and method.receiver.kind == .name and
                std.mem.eql(u8, method.receiver.kind.name, "map"),
            else => return false,
        }
    }

    const MapSetParts = struct {
        base: *const ast.Expr,
        key: *const ast.Expr,
        value: *const ast.Expr,
    };

    fn mapSetParts(self: *const Findings, expr: *const ast.Expr) ?MapSetParts {
        if (expr.kind != .method) return null;
        const method = expr.kind.method;
        if (!std.mem.eql(u8, method.name, "set") or method.args.len != 2 or method.named.len != 0) return null;
        const receiver = method.receiver;
        const receiver_desc = self.analysis.facts.table.desc(self.analysis.facts.types[receiver.id]);
        const map = switch (receiver_desc) {
            .map => |pair| pair,
            else => return null,
        };
        if (!isMapKeyType(map.key)) return null;
        if (self.analysis.facts.types[method.args[0].id] != map.key or self.analysis.facts.types[method.args[1].id] != map.value) return null;
        return .{ .base = receiver, .key = method.args[0], .value = method.args[1] };
    }

    fn mapLiteralReplacement(self: *const Findings, keys: []const *const ast.Expr, values: []const *const ast.Expr) ![]const u8 {
        var out: std.Io.Writer.Allocating = .init(self.arena);
        try out.writer.writeByte('{');
        for (keys, values, 0..) |key, value, index| {
            if (index != 0) try out.writer.writeAll(", ");
            try out.writer.print("[{s}]: {s}", .{ self.source.slice(key.span), self.source.slice(value.span) });
        }
        try out.writer.writeByte('}');
        const literal = try self.arena.dupe(u8, out.written());
        return literal;
    }

    fn prependMapEntries(self: *const Findings, originals: []const []const u8, literal: []const u8) ![]const u8 {
        var out: std.Io.Writer.Allocating = .init(self.arena);
        try out.writer.writeByte('{');
        for (originals, 0..) |original, index| {
            if (index != 0) try out.writer.writeAll(", ");
            try out.writer.writeAll(original);
        }
        if (originals.len != 0 and literal.len > 2) try out.writer.writeAll(", ");
        if (literal.len > 2) try out.writer.writeAll(literal[1 .. literal.len - 1]);
        try out.writer.writeByte('}');
        const joined = try self.arena.dupe(u8, out.written());
        return joined;
    }

    fn mapLiteralDiagnostic(self: *Findings, span: Span, replacement: []const u8) !void {
        if (std.mem.indexOfScalar(u8, self.source.slice(span), '#') != null) {
            try self.diagnostics.append(self.arena, .{
                .severity = .warn,
                .code = "lint.prefer-map-literal",
                .message = "prefer a Map literal for fresh Map construction",
                .label = "construct the entries in one Map",
                .span = span,
                .note = "comments in the initialization require a manual rewrite",
                .primary_marker = '-',
            });
            return;
        }
        try self.add("lint.prefer-map-literal", "prefer a Map literal for fresh Map construction", "construct the entries in one Map", span, .{ .span = span, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "construct one Map literal -> {s}", .{replacement});
    }

    fn freshMapInitializations(self: *Findings, statements: []const *const ast.Stmt) !void {
        var index: usize = 0;
        while (index < statements.len) {
            const stmt = statements[index];
            if (stmt.kind != .let) {
                index += 1;
                continue;
            }
            const binding = stmt.kind.let;
            if (!binding.mutable or binding.name == null or binding.fields != null) {
                index += 1;
                continue;
            }
            const name = binding.name.?;
            const initializer = binding.value;
            if (!self.isEmptyMapLiteralSource(initializer)) {
                index += 1;
                continue;
            }
            const map_desc = self.analysis.facts.table.desc(self.analysis.facts.types[initializer.id]);
            const map = switch (map_desc) {
                .map => |pair| pair,
                else => {
                    index += 1;
                    continue;
                },
            };
            if (!preciseElementType(self.analysis.facts.table, map.value)) {
                index += 1;
                continue;
            }
            var keys: std.ArrayList(*const ast.Expr) = .empty;
            var values: std.ArrayList(*const ast.Expr) = .empty;
            var end = stmt.span.end;
            var next = index + 1;
            while (next < statements.len) : (next += 1) {
                const candidate = statements[next];
                if (candidate.kind != .assign) break;
                const assign = candidate.kind.assign;
                if (assign.op != .set or assign.target != null or !std.mem.eql(u8, assign.name, name)) break;
                const parts = self.mapSetParts(assign.value) orelse break;
                if (parts.base.kind != .name or !std.mem.eql(u8, parts.base.kind.name, name)) break;
                if (exprReferencesName(parts.key, name) or exprReferencesName(parts.value, name)) break;
                if (exprMayHaveEffects(parts.key) or exprMayHaveEffects(parts.value)) break;
                try keys.append(self.arena, parts.key);
                try values.append(self.arena, parts.value);
                end = candidate.span.end;
            }
            if (keys.items.len != 0) {
                const literal = try self.mapLiteralReplacement(keys.items, values.items);
                var span: Span = .{ .start = stmt.span.start, .end = end };
                if (span.end < self.source.text.len and self.source.text[span.end] == '\n') span.end += 1;
                const prefix = self.source.text[stmt.span.start..initializer.span.start];
                const original = self.source.slice(span);
                const trimmed = std.mem.trimEnd(u8, original, " \t\r\n");
                const trailing = original[trimmed.len..];
                const replacement = try std.fmt.allocPrint(self.arena, "{s}{s}{s}", .{ prefix, literal, trailing });
                try self.mapLiteralDiagnostic(span, replacement);
            }
            index = next;
        }
    }

    fn mapLiteralChain(self: *Findings, expr: *const ast.Expr) !void {
        const expr_desc = self.analysis.facts.table.desc(self.analysis.facts.types[expr.id]);
        const expr_map = switch (expr_desc) {
            .map => |pair| pair,
            else => return,
        };
        if (!preciseElementType(self.analysis.facts.table, expr_map.value)) return;
        var base = expr;
        var keys: std.ArrayList(*const ast.Expr) = .empty;
        var values: std.ArrayList(*const ast.Expr) = .empty;
        while (self.mapSetParts(base)) |parts| {
            try keys.append(self.arena, parts.key);
            try values.append(self.arena, parts.value);
            base = parts.base;
        }
        if (keys.items.len == 0) return;
        std.mem.reverse(*const ast.Expr, keys.items);
        std.mem.reverse(*const ast.Expr, values.items);
        var replacement = try self.mapLiteralReplacement(keys.items, values.items);
        if (!self.isEmptyMapLiteralSource(base)) {
            const base_desc = self.analysis.facts.table.desc(self.analysis.facts.types[base.id]);
            const base_map = switch (base_desc) {
                .map => |pair| pair,
                else => return,
            };
            if (base_map.key != expr_map.key or base_map.value != expr_map.value) return;
            var originals: std.ArrayList([]const u8) = .empty;
            switch (base.kind) {
                .map => |entries| for (entries) |entry| switch (entry) {
                    .pair => |pair| {
                        if (self.analysis.facts.types[pair.key.id] != base_map.key or self.analysis.facts.types[pair.value.id] != expr_map.value) return;
                        try originals.append(self.arena, self.source.slice(pair.span));
                    },
                    .field => |field| {
                        if (self.analysis.facts.types[field.value.id] != expr_map.value) return;
                        try originals.append(self.arena, self.source.slice(field.span));
                    },
                    .spread => return,
                },
                .record => |fields| for (fields) |field| {
                    if (field.path_tail.len != 0 or self.analysis.facts.types[field.value.id] != expr_map.value) return;
                    try originals.append(self.arena, self.source.slice(field.span));
                },
                else => return,
            }
            if (originals.items.len != 0) replacement = try self.prependMapEntries(originals.items, replacement);
        }
        try self.mapLiteralDiagnostic(expr.span, replacement);
    }

    fn provenMaterializedRecord(self: *const Findings, expr: *const ast.Expr) bool {
        const desc = self.analysis.facts.table.desc(self.analysis.facts.types[expr.id]);
        if (desc != .record) return false;
        switch (expr.kind) {
            .record, .record_spread, .record_update => return true,
            .name => |name| {
                if (self.assignsName(name)) return false;
                var index = self.names.items.len;
                while (index > 0) {
                    index -= 1;
                    if (std.mem.eql(u8, self.names.items[index], name))
                        return self.name_materialized.items[index] and !self.name_mutability.items[index];
                }
                return false;
            },
            .call => |call| {
                for (self.analysis.entry.stmts) |stmt| {
                    if (stmt.kind != .type_decl) continue;
                    const declaration = stmt.kind.type_decl;
                    if (declaration.value.record != null and std.mem.eql(u8, declaration.name, call.callee)) return true;
                }
                return false;
            },
            else => return false,
        }
    }

    fn knownFieldAccess(self: *Findings, value: *const ast.Expr) !void {
        if (value.kind != .@"try") return;
        const inner = unparenLocal(value.kind.@"try");
        if (inner.kind != .method) return;
        const method = inner.kind.method;
        if (method.conversion or !std.mem.eql(u8, method.name, "get") or !self.provenMaterializedRecord(method.receiver)) return;
        const key = if (method.args.len == 1 and method.named.len == 0)
            method.args[0]
        else if (method.args.len == 0 and method.named.len == 1 and std.mem.eql(u8, method.named[0].name, "field"))
            method.named[0].value
        else
            return;
        const key_core = unparenLocal(key);
        if (key_core.kind != .string) return;
        const field_name = key_core.kind.string;
        if (!bareFieldLabel(field_name)) return;
        const base = method.receiver;
        const base_desc = self.analysis.facts.table.desc(self.analysis.facts.types[base.id]);
        const fields = switch (base_desc) {
            .record => |record_fields| record_fields,
            else => return,
        };
        if (findFieldIndex(fields, "get") != null) return;
        const expected_index = findFieldIndex(fields, field_name) orelse return;
        const expected = fields[expected_index].ty;
        const inner_desc = self.analysis.facts.table.desc(self.analysis.facts.types[inner.id]);
        const success = switch (inner_desc) {
            .result => |ok| ok,
            .typed_result => |pair| pair.item,
            else => return,
        };
        if (success != expected or self.analysis.facts.types[value.id] != expected) return;
        const span = value.span;
        if (fmt.containsComment(self.source.slice(span))) return;
        const receiver = self.source.slice(base.span);
        const replacement = if (base.kind == .record or base.kind == .record_spread or base.kind == .record_update)
            try std.fmt.allocPrint(self.arena, "({s}).{s}", .{ receiver, field_name })
        else
            try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ receiver, field_name });
        try self.add("lint.prefer-known-field-access", "a guaranteed field on an ordinary record can be selected directly", "the selected value retains its exact checked type", span, .{ .span = span, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "select the known record field -> {s}", .{replacement});
    }

    fn preferListElementAssignment(self: *Findings, statements: []const *const ast.Stmt) !void {
        for (statements, 0..) |stmt, position| {
            if (stmt.kind != .assign) continue;
            const assign = stmt.kind.assign;
            if (assign.op != .set or assign.target != null) continue;
            const name = assign.name;
            const value = assign.value;
            if (value.kind != .list or value.kind.list.len != 3) continue;
            const items = value.kind.list;
            if (items[0].kind != .spread or items[1].kind == .spread or items[2].kind != .spread) continue;
            const prefix = unparenLocal(items[0].kind.spread);
            const suffix = unparenLocal(items[2].kind.spread);
            if (prefix.kind != .slice or suffix.kind != .slice) continue;
            const prefix_slice = prefix.kind.slice;
            const suffix_slice = suffix.kind.slice;
            if (prefix_slice.access != .direct or suffix_slice.access != .direct) continue;
            if (prefix_slice.start != null or prefix_slice.end == null or suffix_slice.start == null or suffix_slice.end != null) continue;
            const first = unparenLocal(prefix_slice.target);
            const last = unparenLocal(suffix_slice.target);
            if (first.kind != .name or last.kind != .name or !std.mem.eql(u8, first.kind.name, name) or !std.mem.eql(u8, last.kind.name, name)) continue;
            const end_core = unparenLocal(prefix_slice.end.?);
            const start_core = unparenLocal(suffix_slice.start.?);
            if (end_core.kind != .int or start_core.kind != .int or end_core.kind.int < 0 or start_core.kind.int < 0) continue;
            const index: usize = @intCast(end_core.kind.int);
            const after: usize = @intCast(start_core.kind.int);
            if (index + 1 != after) continue;
            const first_desc = self.analysis.facts.table.desc(self.analysis.facts.types[first.id]);
            const element = switch (first_desc) {
                .list => |item| item,
                else => continue,
            };
            if (!preciseElementType(self.analysis.facts.table, element)) continue;
            if (self.analysis.facts.types[value.id] != self.analysis.facts.types[first.id]) continue;
            if (self.analysis.facts.types[items[1].id] != element) continue;
            const length: ?usize = if (position > 0) blk: {
                const previous = statements[position - 1];
                if (previous.kind != .let) break :blk null;
                const binding = previous.kind.let;
                if (!binding.mutable or binding.name == null or !std.mem.eql(u8, binding.name.?, name)) break :blk null;
                if (binding.value.kind != .list) break :blk null;
                for (binding.value.kind.list) |item| {
                    if (item.kind == .spread) break :blk null;
                }
                break :blk binding.value.kind.list.len;
            } else null;
            const edit_span: Span = .{ .start = stmt.span.start, .end = value.span.end };
            const element_source: ?[]const u8 = blk: {
                if (prefix.span.end > items[2].span.start) break :blk null;
                const between = std.mem.trim(u8, self.source.text[prefix.span.end..items[2].span.start], " \t\r\n");
                if (!std.mem.startsWith(u8, between, ",") or !std.mem.endsWith(u8, between, ",")) break :blk null;
                break :blk std.mem.trim(u8, between[1 .. between.len - 1], " \t\r\n");
            };
            const module_level = self.scope_starts.items.len == 0;
            const element_leaves_list_alone = if (element_source == null)
                false
            else if (module_level)
                !exprMayHaveEffects(items[1])
            else
                !astMayAssignLocal(self, items[1], name, 0);
            var edit: ?Edit = null;
            if (element_source) |source_element| {
                if (length != null and index < length.? and element_leaves_list_alone and !fmt.containsComment(self.source.slice(edit_span))) {
                    const replacement = try std.fmt.allocPrint(self.arena, "{s}[{d}] = {s}", .{ name, index, source_element });
                    edit = .{ .span = edit_span, .replacement = replacement };
                }
            }
            const label_span = self.statementLabelSpan(stmt.span);
            try self.add("lint.prefer-list-element-assignment", "prefer an element assignment when the list index is known valid", "replace one existing element", label_span, edit);
            if (edit) |fix| {
                self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "update the existing list element -> {s}", .{fix.replacement});
            } else {
                self.diagnostics.items[self.diagnostics.items.len - 1].note = "slice bounds clip but element indices must exist; an unproved length, an element that may assign the list, and comments require manual review";
            }
        }
    }

    fn statementLabelSpan(self: *const Findings, span: Span) Span {
        var end = span.end;
        while (end < self.source.text.len and switch (self.source.text[end]) {
            ' ', '\t', '\r' => true,
            else => false,
        }) end += 1;
        // Blanks before a guard or the end of a block on the same line are not
        // its own.
        if (end < self.source.text.len and (self.source.text[end] == '}' or std.ascii.isAlphabetic(self.source.text[end]))) end = span.end;
        return .{ .start = span.start, .end = end };
    }

    const ListUpdate = struct {
        method: []const u8,
        argument: *const ast.Expr,
        parenthesized: Span,
    };

    fn preferListCompoundAssignment(self: *Findings, stmt: *const ast.Stmt, assign: @FieldType(ast.Stmt.Kind, "assign")) !void {
        if (assign.op != .set or assign.target != null) return;
        const target_name = assign.name;
        var binding_index: ?usize = null;
        var index = self.names.items.len;
        while (index > 0) {
            index -= 1;
            if (std.mem.eql(u8, self.names.items[index], target_name)) {
                binding_index = index;
                break;
            }
        }
        const found = binding_index orelse return;
        if (!self.name_mutability.items[found]) return;
        const module_level = self.name_module.items[found];
        const value = assign.value;
        var updates: std.ArrayList(ListUpdate) = .empty;
        var receiver = value;
        while (receiver.kind == .method) {
            const method = receiver.kind.method;
            if (method.conversion or method.named.len != 0 or method.args.len != 1) break;
            const is_push = std.mem.eql(u8, method.name, "push");
            const is_extend = std.mem.eql(u8, method.name, "extend");
            if (!is_push and !is_extend) break;
            const parenthesized: Span = .{ .start = method.name_span.end, .end = receiver.span.end };
            if (parenthesized.start > parenthesized.end) return;
            try updates.append(self.arena, .{ .method = method.name, .argument = method.args[0], .parenthesized = parenthesized });
            receiver = method.receiver;
        }
        if (updates.items.len == 0) return;
        var has_non_push = false;
        for (updates.items) |update| if (!std.mem.eql(u8, update.method, "push")) {
            has_non_push = true;
            break;
        };
        if (updates.items.len > 1 and has_non_push) return;
        if (receiver.kind != .name or !std.mem.eql(u8, receiver.kind.name, target_name)) return;
        if (self.analysis.facts.table.desc(self.analysis.facts.types[receiver.id]) != .list) return;
        std.mem.reverse(ListUpdate, updates.items);
        var argument_sources: std.ArrayList([]const u8) = .empty;
        for (updates.items) |update| {
            if (update.parenthesized.end > self.source.text.len) return;
            const call = self.source.text[update.parenthesized.start..update.parenthesized.end];
            const trimmed_call = std.mem.trim(u8, call, " \t\r\n");
            if (!std.mem.startsWith(u8, trimmed_call, "(") or !std.mem.endsWith(u8, trimmed_call, ")")) return;
            var inner = std.mem.trim(u8, trimmed_call[1 .. trimmed_call.len - 1], " \t\r\n");
            if (std.mem.endsWith(u8, inner, ",")) inner = inner[0 .. inner.len - 1];
            inner = std.mem.trimEnd(u8, inner, " \t\r\n");
            try argument_sources.append(self.arena, inner);
        }
        var arguments_preserve_target = true;
        for (updates.items) |update| {
            if (module_level) {
                if (!listUpdateArgumentStable(update.argument, 0)) {
                    arguments_preserve_target = false;
                    break;
                }
            } else if (astMayAssignLocal(self, update.argument, target_name, 0)) {
                arguments_preserve_target = false;
                break;
            }
        }
        if (!arguments_preserve_target) return;
        var multiline_argument = false;
        for (argument_sources.items) |argument_source| {
            if (std.mem.indexOfScalar(u8, argument_source, '\n') != null) {
                multiline_argument = true;
                break;
            }
        }
        var replacement: []const u8 = undefined;
        if (std.mem.eql(u8, updates.items[0].method, "push")) {
            var one_line_writer: std.Io.Writer.Allocating = .init(self.arena);
            try one_line_writer.writer.print("{s} += [", .{target_name});
            for (argument_sources.items, 0..) |argument_source, at| {
                if (at != 0) try one_line_writer.writer.writeAll(", ");
                try one_line_writer.writer.writeAll(argument_source);
            }
            try one_line_writer.writer.writeByte(']');
            const one_line = try self.arena.dupe(u8, one_line_writer.written());
            const line_start = if (std.mem.lastIndexOfScalar(u8, self.source.text[0..stmt.span.start], '\n')) |last| last + 1 else 0;
            const prefix = self.source.text[line_start..stmt.span.start];
            if (!multiline_argument and scalarCount(prefix) + scalarCount(one_line) > self.line_width) {
                var indent_end: usize = 0;
                while (indent_end < prefix.len and (prefix[indent_end] == ' ' or prefix[indent_end] == '\t')) indent_end += 1;
                const indent = prefix[0..indent_end];
                var wrapped: std.Io.Writer.Allocating = .init(self.arena);
                try wrapped.writer.print("{s} += [\n", .{target_name});
                for (argument_sources.items) |argument_source| {
                    try wrapped.writer.print("{s}  {s},\n", .{ indent, argument_source });
                }
                try wrapped.writer.print("{s}]", .{indent});
                replacement = try self.arena.dupe(u8, wrapped.written());
            } else {
                replacement = one_line;
            }
        } else {
            replacement = try std.fmt.allocPrint(self.arena, "{s} += {s}", .{ target_name, argument_sources.items[0] });
        }
        const edit_span: Span = .{ .start = stmt.span.start, .end = value.span.end };
        const label_span = self.statementLabelSpan(stmt.span);
        if (fmt.containsComment(self.source.slice(edit_span))) {
            try self.add("lint.prefer-list-compound-assignment", "prefer list compound assignment for a local update", "append a list with `+=`", label_span, null);
            self.diagnostics.items[self.diagnostics.items.len - 1].note = "comments inside the update require a manual rewrite";
        } else {
            try self.add("lint.prefer-list-compound-assignment", "prefer list compound assignment for a local update", "append a list with `+=`", label_span, .{ .span = edit_span, .replacement = replacement });
            self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "rewrite as list compound assignment -> {s}", .{replacement});
        }
    }

    const NestedUpdate = struct {
        path: []const []const u8,
        value: ?*const ast.Expr,
    };

    fn pathEqualsSelected(expr: *const ast.Expr, root: []const u8, prefix: []const []const u8) bool {
        var current = expr;
        var remaining = prefix.len;
        while (remaining > 0) {
            if (current.kind != .field or current.kind.field.access != .direct) return false;
            remaining -= 1;
            if (!std.mem.eql(u8, current.kind.field.name, prefix[remaining])) return false;
            current = current.kind.field.target;
        }
        return current.kind == .name and std.mem.eql(u8, current.kind.name, root);
    }

    fn flattenRecordUpdates(self: *Findings, expr: *const ast.Expr, root: []const u8, prefix: []const []const u8, output: *std.ArrayList(NestedUpdate), depth: usize) !bool {
        if (depth > zxsh.parser.max_depth) return false;
        const entries = switch (expr.kind) {
            .record_spread => |entries| entries,
            .record_update => |entries| entries,
            else => return false,
        };
        if (entries.len == 0 or entries[0] != .spread) return false;
        if (!pathEqualsSelected(entries[0].spread.value, root, prefix)) return false;
        for (entries[1..]) |entry| switch (entry) {
            .spread => return false,
            .field => |field| {
                if (field.path_tail.len != 0) return false;
                const path = try self.arena.alloc([]const u8, prefix.len + 1);
                @memcpy(path[0..prefix.len], prefix);
                path[prefix.len] = field.name;
                const shorthand = field.name_span.end == field.span.end;
                if (!shorthand and (field.value.kind == .record_spread or field.value.kind == .record_update)) {
                    const nested_entries = switch (field.value.kind) {
                        .record_spread => |nested| nested,
                        .record_update => |nested| nested,
                        else => unreachable,
                    };
                    if (nested_entries.len != 0 and nested_entries[0] == .spread) {
                        if (!try self.flattenRecordUpdates(field.value, root, path, output, depth + 1)) return false;
                        continue;
                    }
                }
                try output.append(self.arena, .{ .path = path, .value = if (shorthand) null else field.value });
            },
        };
        return true;
    }

    fn nestedRecordUpdate(self: *Findings, expr: *const ast.Expr) !void {
        if (expr.kind != .record_spread and expr.kind != .record_update) return;
        const entries = switch (expr.kind) {
            .record_spread => |value| value,
            .record_update => |value| value,
            else => unreachable,
        };
        if (entries.len == 0 or entries[0] != .spread) return;
        const base = entries[0].spread.value;
        if (base.kind != .name) return;
        const root = base.kind.name;
        if (!self.receiverStable(root)) return;
        const base_desc = self.analysis.facts.table.desc(self.analysis.facts.types[base.id]);
        const base_fields = switch (base_desc) {
            .record => |fields| fields,
            else => return,
        };
        if (base_fields.len == 0) return;
        if (std.mem.indexOfScalar(u8, self.source.slice(expr.span), '#') != null) return;
        var updates: std.ArrayList(NestedUpdate) = .empty;
        if (!try self.flattenRecordUpdates(expr, root, &.{}, &updates, 0) or updates.items.len == 0) return;
        var has_nested = false;
        for (updates.items) |update| if (update.path.len > 1) {
            has_nested = true;
            break;
        };
        if (!has_nested) return;
        var rendered: std.ArrayList([]const u8) = .empty;
        for (updates.items, 0..) |update, index| {
            for (updates.items[0..index]) |prior| {
                if (pathPrefix(update.path, prior.path) or pathPrefix(prior.path, update.path)) return;
            }
            var selected = self.analysis.facts.types[base.id];
            for (update.path) |label| {
                if (!bareFieldLabel(label)) return;
                const selected_desc = self.analysis.facts.table.desc(selected);
                const fields = switch (selected_desc) {
                    .record => |record_fields| record_fields,
                    else => return,
                };
                const field_index = findFieldIndex(fields, label) orelse return;
                selected = fields[field_index].ty;
            }
            if (update.value) |value_expr| {
                const actual = self.analysis.facts.types[value_expr.id];
                if (typeContainsAny(self.analysis.facts.table, actual, 0)) return;
                if (!self.analysis.facts.table.assignable(actual, selected)) return;
            }
            var buffer: std.Io.Writer.Allocating = .init(self.arena);
            for (update.path, 0..) |label, path_index| {
                if (path_index != 0) try buffer.writer.writeByte('.');
                try buffer.writer.writeAll(label);
            }
            const value_text = if (update.value) |value_expr|
                self.source.slice(value_expr.span)
            else
                update.path[update.path.len - 1];
            try buffer.writer.print(": {s}", .{value_text});
            try rendered.append(self.arena, try self.arena.dupe(u8, buffer.written()));
        }
        var replacement_writer: std.Io.Writer.Allocating = .init(self.arena);
        try replacement_writer.writer.print("{{...{s}, ", .{root});
        for (rendered.items, 0..) |entry, index| {
            if (index != 0) try replacement_writer.writer.writeAll(", ");
            try replacement_writer.writer.writeAll(entry);
        }
        try replacement_writer.writer.writeByte('}');
        const replacement = try self.arena.dupe(u8, replacement_writer.written());
        try self.add("lint.prefer-nested-record-update", "nested record spreads can use disjoint update paths", "the repeated record reads are stable and statically known", expr.span, .{ .span = expr.span, .replacement = replacement });
        self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "replace nested spreads with static field paths -> {s}", .{replacement});
    }

    /// Whether `ty` is, or holds, a type of a module that the file imports.
    fn namesImport(self: *const Findings, ty: *const ast.TypeExpr, depth: usize) bool {
        if (depth > 16) return false;
        if (ty.module) |alias| for (self.analysis.entry.stmts) |stmt| {
            if (stmt.kind == .use and std.mem.eql(u8, stmt.kind.use.alias, alias)) return true;
        };
        for (ty.args) |arg| if (self.namesImport(arg, depth + 1)) return true;
        if (ty.record) |fields| for (fields) |field| if (self.namesImport(field.ty, depth + 1)) return true;
        if (ty.module != null) return false;
        for (self.analysis.entry.stmts) |stmt| {
            if (stmt.kind != .type_decl or !std.mem.eql(u8, stmt.kind.type_decl.name, ty.name)) continue;
            return self.namesImport(stmt.kind.type_decl.value, depth + 1);
        }
        return false;
    }

    fn importedSchema(self: *const Findings, alias: []const u8, name: []const u8) ?[]const ast.SchemaField {
        const loaded = self.analysis.loaded orelse return null;
        var index: usize = 0;
        for (self.analysis.entry.stmts) |stmt| {
            if (stmt.kind != .use) continue;
            const target = loaded.files[self.file_index].imports[index];
            index += 1;
            if (!std.mem.eql(u8, stmt.kind.use.alias, alias) or target != .module) continue;
            const module = loaded.parsed[target.module].program orelse return null;
            for (module.stmts) |member| {
                if (member.kind != .type_decl) continue;
                const decl = member.kind.type_decl;
                if (decl.exported and std.mem.eql(u8, decl.name, name) and decl.parameters.len == 0) return decl.value.record;
            }
        }
        return null;
    }

    fn fieldsOverlap(view: types.View, a: Type, b: Type) bool {
        if (a == b or a == .any or b == .any or a == .poison or b == .poison) return true;
        if (view.isOptional(a)) return b == .null or view.isOptional(b) or fieldsOverlap(view, view.present(a), b);
        if (view.isOptional(b)) return fieldsOverlap(view, b, a);
        if (view.isUnion(a)) {
            for (view.desc(a).@"union") |member| if (fieldsOverlap(view, member, b)) return true;
            return false;
        }
        if (view.isUnion(b)) return fieldsOverlap(view, b, a);
        const left = view.desc(a);
        const right = view.desc(b);
        if (left == .variable or right == .variable) return true;
        return switch (left) {
            .scalar => switch (a) {
                .str, .path, .rel_path => b == .str or b == .path or b == .rel_path,
                .int, .uint => b == .int or b == .uint,
                .erased_record => right == .record or right == .map,
                .proc_handle, .pure_handle => right == .callable or right == .function_ref or b == .proc_handle or b == .pure_handle,
                else => false,
            },
            .enumeration => false,
            .record, .map => right == .record or right == .map or b == .erased_record,
            .list, .nonempty => right == .list or right == .nonempty,
            .result, .typed_result => right == .result or right == .typed_result,
            .error_family, .failure => right == .error_family or right == .failure,
            .callable, .function_ref => right == .callable or right == .function_ref or b == .proc_handle or b == .pure_handle,
            else => std.meta.activeTag(left) == std.meta.activeTag(right),
        };
    }

    /// Whether the type, or one that it is made of, comes from another module.
    /// `seen` holds the declarations that were looked at.
    fn namesOtherModule(self: *Findings, ty: *const ast.TypeExpr, seen: *std.StringHashMapUnmanaged(void)) error{OutOfMemory}!bool {
        if (ty.module) |module| return for (self.analysis.entry.stmts) |stmt| {
            if (stmt.kind == .use and std.mem.eql(u8, stmt.kind.use.alias, module)) break true;
        } else false;
        for (ty.args) |arg| if (try self.namesOtherModule(arg, seen)) return true;
        if (ty.record) |fields| for (fields) |field| if (try self.namesOtherModule(field.ty, seen)) return true;
        const decl = self.findTypeDecl(ty.name) orelse return false;
        if ((try seen.getOrPut(self.arena, ty.name)).found_existing) return false;
        return self.namesOtherModule(decl.value, seen);
    }

    fn positionalConstructor(self: *Findings, expr: *const ast.Expr, named: []const ast.NamedArg, fields: []const types.Field) !void {
        if (named.len == 0) return;
        // Rust doesn't type what is nested in the value of a constant.
        if (self.constant) |value| if (value != expr and value.span.start <= expr.span.start and expr.span.end <= value.span.end) return;
        const schema = switch (expr.kind) {
            .call => |call| blk: {
                if (call.args.len != 0) return;
                const decl = self.findTypeDecl(call.callee) orelse return;
                if (decl.parameters.len != 0) return;
                const declared = decl.value.record orelse return;
                // Of a module that is linted for the script that imports it,
                // Rust doesn't know what the names of other modules mean.
                if (self.keyed.module and named.len > 1) {
                    var seen: std.StringHashMapUnmanaged(void) = .empty;
                    for (declared) |field| if (try self.namesOtherModule(field.ty, &seen)) return;
                }
                break :blk declared;
            },
            .method => |method| blk: {
                if (method.args.len != 0 or self.keyed.module) return;
                break :blk (if (method.receiver.kind == .name) self.importedSchema(method.receiver.kind.name, method.name) else null) orelse return;
            },
            else => return,
        };
        if (named.len > schema.len) return;
        const view = self.analysis.facts.table.view();
        const filled = try self.arena.alloc(Type, named.len);
        for (named, 0..) |arg, i| {
            if (!std.mem.eql(u8, schema[i].name, arg.name) or arg.value.shorthand_span != null or arg.value.span.start == arg.span.start) return;
            const ty = fields[findFieldIndex(fields, arg.name) orelse return].ty;
            for (filled[0..i]) |prev| if (fieldsOverlap(view, prev, ty)) return;
            filled[i] = ty;
        }
        try self.add("lint.prefer-positional-constructor", "constructor fields can be passed positionally",
            "no two of these fields can hold the same value", expr.span, null);
        const span = named[0].span.join(named[named.len - 1].span);
        if (std.mem.indexOfScalar(u8, self.source.slice(span), '#') != null) return;
        var cursor = span.start;
        var replacement: std.ArrayList(u8) = .empty;
        for (named) |arg| {
            try replacement.appendSlice(self.arena, self.source.text[cursor..arg.span.start]);
            try replacement.appendSlice(self.arena, self.source.text[arg.value.span.start..arg.span.end]);
            cursor = arg.span.end;
        }
        const diagnostic = &self.diagnostics.items[self.diagnostics.items.len - 1];
        diagnostic.fix_edit = .{ .span = span, .replacement = replacement.items };
        diagnostic.help = try std.fmt.allocPrint(self.arena, "pass the fields in declaration order -> {s}", .{replacement.items});
    }

    /// The qualifiers of the variants that a `retry` selects.
    fn selectedVariants(self: *Findings, selector: *const ast.Expr) !void {
        switch (selector.kind) {
            .binary => |choice| {
                try self.selectedVariants(choice.lhs);
                try self.selectedVariants(choice.rhs);
            },
            else => try self.patternVariant(selector),
        }
    }

    fn constructorRules(self: *Findings, expr: *const ast.Expr) !void {
        const facts = &self.analysis.facts;
        switch (expr.kind) {
            inline .retry_delays, .retry_backoff => |retry| if (retry.selector) |selector| {
                const result = facts.table.desc(facts.types[expr.id]);
                if (result == .typed_result and self.declaredFamily(result.typed_result.failure)) try self.selectedVariants(selector);
            },
            .result_match => |m| if (m.qualifier) |span| {
                const subject = facts.table.desc(facts.types[m.value.id]);
                if (subject == .typed_result and self.declaredFamily(subject.typed_result.failure)) try self.patternQualifier(span);
            },
            .scalar_match => |m| {
                const subject = facts.types[m.subject.id];
                for (m.arms) |arm| {
                    const expected = if (arm.constructor) |constructor| switch (facts.table.desc(subject)) {
                        .result => |item| if (constructor.side == .ok) item else continue,
                        .typed_result => |pair| if (constructor.side == .ok) pair.item else pair.failure,
                        else => continue,
                    } else subject;
                    if (facts.table.desc(expected) != .enumeration and !self.declaredFamily(expected)) continue;
                    if (m.pattern_test or m.pattern_condition or arm.constructor != null) {
                        if (arm.pattern) |pattern| try self.patternVariant(pattern);
                    }
                    for (arm.alternatives) |other| try self.patternVariant(other);
                }
            },
            .is_type => |test_type| {
                const subject = facts.table.desc(facts.types[test_type.value.id]);
                if (test_type.error_variant != null and subject == .typed_result and facts.tested[expr.id] == subject.typed_result.failure and
                    self.declaredFamily(subject.typed_result.failure))
                {
                    try self.patternQualifier(test_type.ty.span);
                } else if (test_type.ty.module) |module| {
                    if (facts.scalar_pattern_variants.contains(expr) or
                        (self.declaredFamily(facts.types[test_type.value.id]) and facts.tested_error_variants.contains(expr.id)))
                    {
                        const start = test_type.ty.span.start;
                        try self.patternQualifier(.{ .start = start, .end = start + @as(u32, @intCast(module.len)) });
                    }
                }
            },
            else => {},
        }
        if (expr.kind == .binary and expr.kind.binary.op.isEquality()) {
            const lhs = unparenLocal(expr.kind.binary.lhs);
            const rhs = unparenLocal(expr.kind.binary.rhs);
            for ([_][2]*const ast.Expr{ .{ lhs, rhs }, .{ rhs, lhs } }) |sides| {
                const other = facts.types[sides[1].id];
                if (sides[0].kind == .field and facts.table.desc(other) == .enumeration) try self.selectedVariant(sides[0], other);
            }
            return;
        }
        if (expr.kind == .binary) switch (expr.kind.binary.op) {
            .fallback => {
                const present = facts.types[expr.kind.binary.lhs.id];
                const assigning = self.assigning;
                self.assigning = true;
                defer self.assigning = assigning;
                try self.expectedVariants(expr.kind.binary.rhs, switch (facts.table.desc(present)) {
                    .result => |item| item,
                    .typed_result => |pair| pair.item,
                    else => present,
                });
                return;
            },
            .add => {
                const assigning = self.assigning;
                self.assigning = true;
                defer self.assigning = assigning;
                return self.expectedVariants(expr.kind.binary.rhs, facts.types[expr.kind.binary.lhs.id]);
            },
            else => {},
        };
        if (expr.kind == .method) if (facts.enum_constructors.get(expr.id)) |variant| {
            const desc = facts.table.desc(facts.types[expr.id]);
            if (desc == .enumeration) if (desc.enumeration.payloads) |payloads| {
                const fields = payloads[variant];
                for (expr.kind.method.args[0..@min(expr.kind.method.args.len, fields.len)], fields[0..@min(expr.kind.method.args.len, fields.len)]) |arg, field|
                    try self.expectedVariants(arg, field);
            };
            return;
        };
        if (expr.kind == .method) {
            const method = expr.kind.method;
            const receiver = facts.table.desc(facts.types[method.receiver.id]);
            if (receiver == .list and std.mem.eql(u8, method.name, "push") and method.args.len == 1)
                return self.expectedVariants(method.args[0], receiver.list);
            if (receiver == .map and std.mem.eql(u8, method.name, "set") and method.args.len == 2) {
                try self.requiredArgument(expr, method.args[0]);
                return self.expectedVariants(method.args[1], receiver.map.value);
            }
        }
        const plan = facts.constructs.get(expr.id) orelse return self.expectedArguments(expr);
        if (expr.kind == .call) try self.used_type_names.put(self.arena, expr.kind.call.callee, {});
        const args = switch (expr.kind) {
            .call => |call| call.args,
            .method => |method| method.args,
            else => return,
        };
        const named = if (expr.kind == .call) expr.kind.call.named else expr.kind.method.named;
        const desc = facts.table.desc(facts.types[expr.id]);
        if (desc != .record or desc.record.len != plan.len) return;
        try self.positionalConstructor(expr, named, desc.record);
        if (expr.kind == .call and self.declaresParameters(expr.kind.call.callee)) return;
        for (plan, desc.record) |source, field| switch (source) {
            .positional => |i| if (i < args.len) try self.expectedVariants(args[i], field.ty),
            .named => |i| if (i < named.len) try self.expectedVariants(named[i].value, field.ty),
            else => {},
        };
    }

    /// An error family of a program, which `ProcessError` is not.
    fn declaredFamily(self: *const Findings, ty: Type) bool {
        const desc = self.analysis.facts.table.desc(ty);
        return desc == .error_family and !(desc.error_family.module == null and std.mem.eql(u8, desc.error_family.name, "ProcessError"));
    }

    /// Whether the file's type `name` has type parameters.
    fn declaresParameters(self: *const Findings, name: []const u8) bool {
        return for (self.analysis.entry.stmts) |stmt| {
            if (stmt.kind == .type_decl and std.mem.eql(u8, stmt.kind.type_decl.name, name)) break stmt.kind.type_decl.parameters.len != 0;
        } else false;
    }

    fn patternVariant(self: *Findings, expr: *const ast.Expr) !void {
        const qualifier = switch (expr.kind) {
            .field => |field| field.target,
            .method => |method| method.receiver,
            else => return,
        };
        if (qualifier.kind == .name) try self.patternQualifier(qualifier.span);
    }

    fn patternQualifier(self: *Findings, span: Span) !void {
        if (span.end >= self.source.text.len or self.source.text[span.end] != '.') return;
        if (fmt.containsComment(self.source.slice(span))) return;
        const edit = Edit{ .span = span, .replacement = "" };
        var state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer state.deinit();
        if (try self.probeEditWith(state.allocator(), edit, null, self.keyed.check_failures) == null) return;
        try self.add("lint.prefer-inferred-variant", "the matched value's type already selects this variant",
            "qualifier the matched type makes redundant", span, edit);
        self.diagnostics.items[self.diagnostics.items.len - 1].help = "select the variant from the matched type";
    }

    /// The value of a block, which stands where `expected` is.
    fn expectedTail(self: *Findings, block: *const ast.Block, expected: Type) error{ OutOfMemory, WriteFailed }!void {
        if (block.stmts.len != 0) try self.expectedEnd(block.stmts[block.stmts.len - 1], expected);
    }

    fn expectedEnd(self: *Findings, last: *const ast.Stmt, expected: Type) error{ OutOfMemory, WriteFailed }!void {
        switch (last.kind) {
            .if_let => |choice| {
                try self.expectedTail(choice.then, expected);
                if (choice.otherwise) |otherwise| try self.expectedTail(otherwise, expected);
            },
            .expr => |value| {
                try self.expectedVariants(value, expected);
                if (self.function) |function| if (expected != .any) try self.demandValue(function, value);
            },
            .result_match => |m| for ([_]*const ast.Stmt{ m.success, m.failure }) |arm| {
                if (arm.kind == .expr) try self.expectedVariants(arm.kind.expr, expected);
            },
            .@"if" => |choice| {
                try self.expectedTail(choice.then, expected);
                var otherwise = choice.otherwise;
                while (otherwise) |branch| switch (branch) {
                    .block => |body| return self.expectedTail(body, expected),
                    .@"if" => |next| {
                        if (next.kind != .@"if") return;
                        try self.expectedTail(next.kind.@"if".then, expected);
                        otherwise = next.kind.@"if".otherwise;
                    },
                };
            },
            else => {},
        }
    }

    /// The items that a list comprehension or a `collect` block yields. Rust
    /// takes no target of a `require` from them.
    fn expectedItems(self: *Findings, block: *const ast.Block, expected: Type) error{ OutOfMemory, WriteFailed }!void {
        const assigning = self.assigning;
        self.assigning = true;
        defer self.assigning = assigning;
        for (block.stmts) |stmt| switch (stmt.kind) {
            .@"for" => |loop| try self.expectedItems(loop.body, expected),
            .@"while" => |loop| try self.expectedItems(loop.body, expected),
            .@"if" => |choice| {
                try self.expectedItems(choice.then, expected);
                if (choice.otherwise) |otherwise| if (otherwise == .block) try self.expectedItems(otherwise.block, expected);
            },
            .yield => |item| if (!item.splice) try self.expectedVariants(item.value, expected),
            else => {},
        };
    }

    /// The value of the entry that a map comprehension yields.
    fn expectedEntries(self: *Findings, block: *const ast.Block, expected: Type) !void {
        const assigning = self.assigning;
        self.assigning = true;
        defer self.assigning = assigning;
        var body = block;
        while (body.stmts.len == 1) switch (body.stmts[0].kind) {
            .@"for" => |loop| body = loop.body,
            .@"if" => |choice| body = choice.then,
            .yield => |item| return if (mapEntry(item.value)) |entry| self.expectedVariants(entry[1].value, expected),
            else => return,
        };
    }

    /// A `value.require(Type)?` that a method of the language takes as an
    /// argument. Its parameter names the same type when the call is still good
    /// without `Type`.
    fn requiredArgument(self: *Findings, call: *const ast.Expr, value: *const ast.Expr) !void {
        if (self.assigning) return;
        const expr = unparenLocal(value);
        if (expr.kind != .@"try") return;
        const inner = unparenLocal(expr.kind.@"try");
        if (inner.kind != .method) return;
        const method = inner.kind.method;
        if (method.named.len != 0 or method.args.len != 1 or ast.SchemaPolicy.fromMethod(method.name) == null or method.args[0].kind != .name) return;
        const facts = &self.analysis.facts;
        const ty = checkedItem(facts.table, facts.types[inner.id]);
        switch (ty) {
            .str, .int, .bool, .path, .rel_path, .bytes, .duration => {},
            else => return,
        }
        const owner = facts.types[call.kind.method.receiver.id];
        const known = switch (facts.table.desc(owner)) {
            .list => std.mem.eql(u8, call.kind.method.name, "get") or std.mem.eql(u8, call.kind.method.name, "join"),
            .map => std.mem.eql(u8, call.kind.method.name, "get") or std.mem.eql(u8, call.kind.method.name, "set"),
            else => owner == .str and std.mem.eql(u8, call.kind.method.name, "replace"),
        };
        const target = method.args[0].span;
        if (!known) {
            if (!try self.probeEditClean(.{ .span = target, .replacement = "" })) return;
            // A `Path` takes a `RelPath` too.
            if (ty == .rel_path and try self.probeEditClean(.{ .span = target, .replacement = "Path" })) return;
        }
        try self.inferredRequireTarget(inner, ty);
    }

    /// The arguments of a call.
    fn expectedArguments(self: *Findings, expr: *const ast.Expr) !void {
        const facts = &self.analysis.facts;
        const index = facts.calls[expr.id];
        if (index >= facts.funcs.len) {
            if (expr.kind != .method or self.in_item_scope) return;
            for (expr.kind.method.args) |arg| try self.requiredArgument(expr, arg);
            for (expr.kind.method.named) |arg| try self.requiredArgument(expr, arg.value);
            return;
        }
        const args, const named = switch (expr.kind) {
            .call => |call| .{ call.args, call.named },
            .method => |method| .{ method.args, method.named },
            else => return,
        };
        const params = facts.funcs[index].params;
        const plan = facts.call_plans.get(expr.id) orelse {
            for (args[0..@min(args.len, params.len)], params[0..@min(args.len, params.len)]) |arg, ty| {
                if (arg.kind == .spread) return;
                try self.expectedVariants(arg, ty);
            }
            return;
        };
        for (plan[0..@min(plan.len, params.len)], params[0..@min(plan.len, params.len)]) |source, ty| switch (source) {
            .positional => |i| if (i < args.len) try self.expectedVariants(args[i], ty),
            .named => |i| if (i < named.len) try self.expectedVariants(named[i].value, ty),
            else => {},
        };
    }

    fn expectedVariants(self: *Findings, value: *const ast.Expr, expected: Type) error{ OutOfMemory, WriteFailed }!void {
        if (self.in_item_scope) return;
        const facts = &self.analysis.facts;
        const expr = unparenLocal(value);
        if (!self.assigning) {
            if (expr.kind == .@"try") {
                const operand = unparenLocal(expr.kind.@"try");
                // A plain tail of a function that returns a Result is its `Ok`.
                if (operand.kind == .method) try self.inferredRequireTarget(operand, switch (facts.table.desc(expected)) {
                    .result, .typed_result => checkedItem(facts.table, expected),
                    else => expected,
                });
            } else if (expr.kind == .method) switch (facts.table.desc(expected)) {
                .result, .typed_result => try self.inferredRequireTarget(expr, checkedItem(facts.table, expected)),
                else => {},
            };
        }
        const ty = facts.table.view().present(expected);
        const desc = facts.table.desc(ty);
        switch (expr.kind) {
            .name => if (ty != .any and facts.refs[expr.id] == .local) if (self.function) |function| {
                try self.demanded_locals.put(self.arena, .{ function, facts.refs[expr.id].local }, {});
            },
            .if_expr => |choice| {
                try self.expectedTail(choice.then, expected);
                try self.expectedTail(choice.otherwise, expected);
            },
            .if_let_expr => |choice| try self.expectedEnd(choice, expected),
            .block => |block| try self.expectedTail(block, expected),
            .scalar_match => |m| for (m.arms) |arm| try self.expectedVariants(arm.value, expected),
            .result_match_values => |m| for (m.arms) |arm| try self.expectedVariants(arm.value, expected),
            .result_match => |m| {
                try self.expectedVariants(m.failure, expected);
                try self.expectedVariants(m.otherwise, expected);
            },
            .binary => |binary| if (binary.op == .fallback) {
                const assigning = self.assigning;
                self.assigning = true;
                defer self.assigning = assigning;
                try self.expectedVariants(binary.rhs, expected);
            },
            .list => |items| if (desc == .list) {
                for (items) |item| try self.expectedVariants(item, desc.list);
            },
            .recovery => |block| switch (desc) {
                .typed_result => |result| try self.expectedTail(block, result.item),
                .result => |item| try self.expectedTail(block, item),
                else => {},
            },
            .collect => |block| if (desc == .list) try self.expectedItems(block, desc.list),
            .map_collect => |rows| if (desc == .map and rows.kind == .collect) try self.expectedEntries(rows.kind.collect, desc.map.value),
            .record => |fields| switch (desc) {
                .record => |types_of| for (fields) |field| {
                    const index = findFieldIndex(types_of, field.name) orelse continue;
                    try self.expectedVariants(field.value, types_of[index].ty);
                },
                .map => |map| for (fields) |field| try self.expectedVariants(field.value, map.value),
                else => {},
            },
            .record_spread, .record_update => |entries| if (desc == .record) for (entries) |entry| {
                if (entry != .field or entry.field.path_tail.len != 0) continue;
                const index = findFieldIndex(desc.record, entry.field.name) orelse continue;
                try self.expectedVariants(entry.field.value, desc.record[index].ty);
            },
            .map => |entries| if (desc == .map) for (entries) |entry| switch (entry) {
                .pair => |pair| try self.expectedVariants(pair.value, desc.map.value),
                .field => |field| try self.expectedVariants(field.value, desc.map.value),
                .spread => {},
            },
            .call => |call| if (call.args.len == 1 and (call.named.len == 0 or std.mem.eql(u8, call.callee, "Err"))) {
                if (std.mem.eql(u8, call.callee, "Err") and desc == .typed_result)
                    try self.expectedVariants(call.args[0], desc.typed_result.failure);
                if (std.mem.eql(u8, call.callee, "Ok")) switch (desc) {
                    .typed_result => |result| try self.expectedVariants(call.args[0], result.item),
                    .result => |item| try self.expectedVariants(call.args[0], item),
                    else => {},
                };
            },
            // A module's variant without fields already has its type where the
            // program has constants.
            .field => if (desc != .enumeration or !self.seesConstants()) try self.selectedVariant(expr, expected),
            .method => try self.selectedVariant(expr, expected),
            else => {},
        }
    }

    /// `T` of a `Result[T]`, and any other type itself.
    fn checkedItem(table: anytype, ty: Type) Type {
        return switch (table.desc(ty)) {
            .result => |item| item,
            .typed_result => |result| result.item,
            else => ty,
        };
    }

    /// The type of the variable that `stmt` binds or assigns.
    fn boundType(self: *const Findings, stmt: *const ast.Stmt) ?Type {
        const facts = &self.analysis.facts;
        if (facts.const_index.get(stmt)) |index| return facts.constant_types.items[index].bound;
        switch (facts.bindings.get(stmt) orelse return null) {
            .global => |index| return facts.globals.items[index],
            .local => |index| {
                const locals = if (self.function) |function| facts.funcs[function].locals.items else facts.entry_locals.items;
                return if (index < locals.len) locals[index] else null;
            },
            else => return null,
        }
    }

    /// Whether the file or one that it imports declares a constant.
    fn seesConstants(self: *Findings) bool {
        if (self.sees_constants) |answer| return answer;
        const answer = if (self.analysis.loaded) |*loaded| blk: {
            const seen = self.arena.alloc(bool, loaded.files.len) catch break :blk false;
            @memset(seen, false);
            break :blk reachesConstant(loaded, self.file_index, seen);
        } else declaresConstant(&self.analysis.entry);
        self.sees_constants = answer;
        return answer;
    }

    fn reachesConstant(loaded: *const zxsh.loader.Loaded, index: u32, seen: []bool) bool {
        if (seen[index]) return false;
        seen[index] = true;
        if (loaded.parsed[index].program) |*program| if (declaresConstant(program)) return true;
        return for (loaded.files[index].imports) |target| {
            if (target == .module and reachesConstant(loaded, target.module, seen)) break true;
        } else false;
    }

    fn declaresConstant(program: *const ast.Program) bool {
        return for (program.stmts) |stmt| {
            if (stmt.kind == .let and stmt.kind.let.constant) break true;
        } else false;
    }

    /// Reports a variant's qualifier where `expected` selects the variant by itself.
    fn selectedVariant(self: *Findings, expr: *const ast.Expr, expected: Type) error{ OutOfMemory, WriteFailed }!void {
        if (self.in_item_scope) return;
        const facts = &self.analysis.facts;
        const ty = facts.table.view().present(expected);
        const desc = facts.table.desc(ty);
        switch (expr.kind) {
            .field, .method => {
                if (facts.types[expr.id] != ty) return;
                if (desc == .enumeration) {
                    if (!facts.enum_constructors.contains(expr.id)) return;
                } else {
                    if (desc != .error_family or facts.builtins[expr.id] != .typed_error) return;
                    if (self.keyed.imported and desc.error_family.module == self.file_index) return;
                }
                const receiver = if (expr.kind == .field) expr.kind.field.target else expr.kind.method.receiver;
                if (receiver.kind != .name) return;
                const span = receiver.span;
                if ((try self.selected_variants.getOrPut(self.arena, expr.id)).found_existing) return;
                try self.add("lint.prefer-inferred-variant", "the expected type already selects this variant",
                    "qualifier the expected type makes redundant", span, null);
                if (self.source.text[span.end] != '.') return;
                for (self.source.slice(span)) |byte| if (!std.ascii.isAlphanumeric(byte) and byte != '_') return;
                const before = self.source.text[0..span.start];
                const trimmed = std.mem.trimEnd(u8, before, " \t\r\n");
                if (trimmed.len != 0 and std.mem.indexOfScalar(u8, before[trimmed.len..], '\n') != null and
                    std.mem.indexOfScalar(u8, "([{,", trimmed[trimmed.len - 1]) == null) return;
                const diagnostic = &self.diagnostics.items[self.diagnostics.items.len - 1];
                diagnostic.fix_edit = .{ .span = span, .replacement = "" };
                const name = if (expr.kind == .field) expr.kind.field.name else expr.kind.method.name;
                diagnostic.help = try std.fmt.allocPrint(self.arena, "select `.{s}` from the expected type", .{name});
            },
            else => {},
        }
    }

    fn resolveRecordSchema(self: *const Findings, ty: *const ast.TypeExpr, depth: usize) ?[]const ast.SchemaField {
        if (depth > 16 or ty.module != null or ty.optional) return null;
        for (self.analysis.entry.stmts) |stmt| {
            if (stmt.kind != .type_decl) continue;
            const decl = stmt.kind.type_decl;
            if (!std.mem.eql(u8, decl.name, ty.name)) continue;
            if (decl.value.record) |fields| {
                if (decl.parameters.len == ty.args.len) return fields;
                return null;
            }
            if (decl.parameters.len == 0) return self.resolveRecordSchema(decl.value, depth + 1);
            return null;
        }
        return null;
    }

    fn record(self: *Findings, stmt: *const ast.Stmt, ty: *const ast.TypeExpr, value: *const ast.Expr) !void {
        if (ty.optional) return;
        const schema = (if (ty.module) |module| self.importedSchema(module, ty.name) else self.resolveRecordSchema(ty, 0)) orelse return;
        // As a module of another script, a file is judged without its imports.
        if (self.keyed.module and self.namesImport(ty, 0)) return;
        const facts = &self.analysis.facts;
        const checked = if (facts.const_index.get(stmt)) |index| facts.constant_types.items[index].value else facts.types[value.id];
        const checked_desc = facts.table.desc(checked);
        const checked_fields = switch (checked_desc) {
            .record => |fields| fields,
            else => return,
        };
        const is_plain_record = value.kind == .record;
        if (!is_plain_record) {
            const entries = switch (value.kind) {
                .record_spread => |entries| entries,
                .record_update => |entries| entries,
                else => return,
            };
            if (entries.len > 1) {
                var keys: std.StringHashMapUnmanaged(void) = .empty;
                defer keys.deinit(self.arena);
                for (entries) |entry| switch (entry) {
                    .field => |field| {
                        if (field.path_tail.len != 0 or (try keys.getOrPut(self.arena, field.name)).found_existing) return;
                    },
                    .spread => |spread| {
                        const desc = self.analysis.facts.table.desc(self.analysis.facts.types[spread.value.id]);
                        if (desc != .record) return;
                        for (desc.record) |field| {
                            if ((try keys.getOrPut(self.arena, field.name)).found_existing) return;
                        }
                    },
                };
            }
        }
        var safe = is_plain_record and !fmt.containsComment(self.source.slice(value.span));
        if (schema.len != checked_fields.len) {
            safe = false;
        } else for (checked_fields) |field| {
            if (findSchemaIndex(schema, field.name) == null) {
                safe = false;
                break;
            }
        }
        var line_start: usize = 0;
        if (std.mem.lastIndexOfScalar(u8, self.source.text[0..value.span.start], '\n')) |newline| line_start = newline + 1;
        var indentation_end = line_start;
        while (indentation_end < value.span.start and (self.source.text[indentation_end] == ' ' or self.source.text[indentation_end] == '\t')) indentation_end += 1;
        const base_indent = self.source.text[line_start..indentation_end];
        const continuation_indent = try std.fmt.allocPrint(self.arena, "{s}  ", .{base_indent});
        var args: std.ArrayList([]const u8) = .empty;
        var indents: std.ArrayList([]const u8) = .empty;
        var multiline = false;
        var edit: ?Edit = null;
        if (is_plain_record) {
            const fields = value.kind.record;
            const seen = try self.arena.alloc(bool, schema.len);
            @memset(seen, false);
            var previous_end = value.span.start;
            for (fields) |field| {
                if (field.span.start > previous_end and std.mem.indexOfScalar(u8, self.source.text[previous_end..field.span.start], '\n') != null) multiline = true;
                if (field.span.end > previous_end) previous_end = field.span.end;
                const schema_index = findSchemaIndex(schema, field.name) orelse {
                    safe = false;
                    continue;
                };
                const schema_field = schema[schema_index];
                if (seen[schema_index]) safe = false;
                seen[schema_index] = true;
                if (field.path_tail.len != 0) {
                    safe = false;
                    continue;
                }
                if (schema_field.default) |default| {
                    if (literalConstantEqual(default, field.value)) continue;
                }
                if (field.value.kind == .run_capture or field.value.kind == .run_stream or field.value.kind == .spawn) safe = false;
                if (field.value.kind == .record and field.value.kind.record.len == 0 and self.resolveRecordSchema(schema_field.ty, 0) == null) safe = false;
                const value_text = self.source.slice(field.value.span);
                if (std.mem.indexOfScalar(u8, value_text, '#') != null) safe = false;
                const argument = if (field.value.kind == .name and std.mem.eql(u8, field.value.kind.name, field.name))
                    try std.fmt.allocPrint(self.arena, "{s}:", .{field.name})
                else
                    try std.fmt.allocPrint(self.arena, "{s}: {s}", .{ field.name, value_text });
                const field_line_start: usize = if (std.mem.lastIndexOfScalar(u8, self.source.text[0..field.span.start], '\n')) |newline| newline + 1 else 0;
                const line_prefix = self.source.text[field_line_start..field.span.start];
                const argument_indent = if (line_prefix.len != 0 and indentOnly(line_prefix)) line_prefix else continuation_indent;
                try args.append(self.arena, argument);
                try indents.append(self.arena, argument_indent);
            }
            if (fields.len != 0 and std.mem.indexOfScalar(u8, self.source.text[previous_end..value.span.end], '\n') != null) multiline = true;
        }
        if (safe) {
            var replacement: std.Io.Writer.Allocating = .init(self.arena);
            if (ty.module) |module| try replacement.writer.print("{s}.", .{module});
            if (multiline and args.items.len != 0) {
                try replacement.writer.print("{s}(\n", .{ty.name});
                for (args.items, indents.items) |argument, indent| {
                    try replacement.writer.print("{s}{s},\n", .{ indent, argument });
                }
                try replacement.writer.print("{s})", .{base_indent});
            } else {
                try replacement.writer.print("{s}(", .{ty.name});
                for (args.items, 0..) |argument, index| {
                    if (index != 0) try replacement.writer.writeAll(", ");
                    try replacement.writer.writeAll(argument);
                }
                try replacement.writer.writeByte(')');
            }
            edit = .{ .span = value.span, .replacement = try self.arena.dupe(u8, replacement.written()) };
        }
        try self.add("lint.prefer-record-constructor", "schema record can use its named constructor", "construct the declared schema", value.span, edit);
        if (edit) |fix| self.diagnostics.items[self.diagnostics.items.len - 1].help = try std.fmt.allocPrint(self.arena, "use the schema constructor -> {s}", .{fix.replacement});
    }
};

fn singleBranchExpr(block: *const ast.Block) ?*const ast.Expr {
    if (block.stmts.len != 1) return null;
    const statement = block.stmts[0];
    if (statement.kind != .expr) return null;
    return statement.kind.expr;
}

fn lineIndentSpaces(source: []const u8, at: u32) usize {
    var line_start: usize = at;
    while (line_start > 0 and source[line_start - 1] != '\n') line_start -= 1;
    var count: usize = 0;
    while (line_start + count < source.len and source[line_start + count] == ' ') count += 1;
    return count;
}

fn identifierReferenceCount(source: []const u8, name: []const u8, declaration: Span) usize {
    var scan = lexer.Lexer.init(source, 0, @intCast(source.len));
    var count: usize = 0;
    while (true) {
        const token = scan.next();
        if (token.tag == .eof) break;
        if (token.tag != .ident) continue;
        if (token.span.start == declaration.start and token.span.end == declaration.end) continue;
        if (std.mem.eql(u8, source[token.span.start..token.span.end], name)) count += 1;
    }
    return count;
}

fn bareFieldLabel(text: []const u8) bool {
    if (text.len == 0) return false;
    for (text, 0..) |byte, index| {
        if (index == 0) {
            if (!(byte == '_' or std.ascii.isAlphabetic(byte))) return false;
        } else if (!(byte == '_' or std.ascii.isAlphanumeric(byte))) return false;
    }
    return true;
}

const StreamProducerCandidate = struct {
    function: *const ast.Func,
    function_name: []const u8,
    accumulator_name: []const u8,
    span: Span,
    saw_push: bool = false,
    assigned_another_way: bool = false,
};

const AccumulatorQualifiers = struct {
    qualifiers: std.ArrayList([]const u8),
    stmt: *const ast.Stmt,
};

fn typeExprIsMap(ty: *const ast.TypeExpr) bool {
    return ty.module == null and !ty.optional and (ty.args.len == 1 or ty.args.len == 2) and std.mem.eql(u8, ty.name, "Map");
}

fn typeExprIsList(ty: *const ast.TypeExpr) bool {
    return ty.module == null and !ty.optional and ty.args.len == 1 and std.mem.eql(u8, ty.name, "List");
}

fn isMapEmptyCall(expr: *const ast.Expr) bool {
    if (expr.kind != .method) return false;
    const method = expr.kind.method;
    return method.args.len == 0 and method.named.len == 0 and
        std.mem.eql(u8, method.name, "empty") and method.receiver.kind == .name and
        std.mem.eql(u8, method.receiver.kind.name, "map");
}

fn returnListTypeExpr(ty: *const ast.TypeExpr) bool {
    if (ty.module != null or ty.optional) return false;
    if (std.mem.eql(u8, ty.name, "List")) return true;
    return std.mem.eql(u8, ty.name, "Result") and ty.args.len >= 1 and returnListTypeExpr(ty.args[0]);
}

const EmptyListVar = struct { name: []const u8, span: Span };

fn emptyListVar(stmt: *const ast.Stmt) ?EmptyListVar {
    if (stmt.kind != .let) return null;
    const binding = stmt.kind.let;
    if (!binding.mutable or binding.fields != null) return null;
    const name = binding.name orelse return null;
    if (binding.value.kind != .list or binding.value.kind.list.len != 0) return null;
    return .{ .name = name, .span = stmt.span };
}

fn exprIsDirectName(expr: *const ast.Expr, name: []const u8) bool {
    return expr.kind == .name and std.mem.eql(u8, expr.kind.name, name);
}

fn exprIsIdentOrPipelineFrom(expr: *const ast.Expr, name: []const u8) bool {
    return switch (expr.kind) {
        .name => |found| std.mem.eql(u8, found, name),
        .pipeline => |pipeline| exprIsDirectName(pipeline.iterable, name),
        .aggregate_pipeline => |pipeline| exprIsDirectName(pipeline.source, name),
        .sort_pipeline => |pipeline| exprIsDirectName(pipeline.source, name),
        .count_pipeline => |pipeline| exprIsDirectName(pipeline.source, name),
        .key_pipeline => |pipeline| exprIsDirectName(pipeline.source, name),
        .shape_pipeline => |pipeline| exprIsDirectName(pipeline.source, name),
        .parallel_pipeline => |pipeline| exprIsDirectName(pipeline.source, name),
        .fold_pipeline => |pipeline| exprIsDirectName(pipeline.source, name),
        .reduce_by => |pipeline| exprIsDirectName(pipeline.source, name),
        .table_print => |pipeline| exprIsDirectName(pipeline.source, name),
        .buffer_adapter => |pipeline| exprIsDirectName(pipeline.source, name),
        .collect_stream => |source| exprIsDirectName(source, name),
        .take_stream => |pipeline| exprIsDirectName(pipeline.source, name),
        .method => |method| method.pipeline_count and exprIsDirectName(method.receiver, name),
        else => false,
    };
}

fn stmtReturnsValueFrom(stmt: *const ast.Stmt, name: []const u8) bool {
    return switch (stmt.kind) {
        .@"return" => |maybe| if (maybe) |expr| exprIsIdentOrPipelineFrom(expr, name) else false,
        // Rust doesn't see a tail that is only a name.
        .expr => |expr| expr.kind != .name and exprIsIdentOrPipelineFrom(expr, name),
        else => false,
    };
}

fn stmtIsPushAssignment(stmt: *const ast.Stmt, name: []const u8) bool {
    if (stmt.kind != .assign) return false;
    const assign = stmt.kind.assign;
    if (assign.target != null or assign.op != .set or !std.mem.eql(u8, assign.name, name)) return false;
    const value = assign.value;
    if (value.kind != .method) return false;
    const method = value.kind.method;
    if (method.conversion or method.named.len != 0 or method.args.len != 1 or !std.mem.eql(u8, method.name, "push")) return false;
    return method.receiver.kind == .name and std.mem.eql(u8, method.receiver.kind.name, name);
}

fn directCallName(expr: *const ast.Expr) ?[]const u8 {
    const core = if (expr.kind == .@"try") expr.kind.@"try" else expr;
    if (core.kind != .call) return null;
    return core.kind.call.callee;
}

fn structuredPipelineInput(expr: *const ast.Expr) ?*const ast.Expr {
    return switch (expr.kind) {
        .aggregate_pipeline => |pipeline| pipeline.source,
        .sort_pipeline => |pipeline| pipeline.source,
        .count_pipeline => |pipeline| pipeline.source,
        .key_pipeline => |pipeline| pipeline.source,
        .shape_pipeline => |pipeline| pipeline.source,
        .parallel_pipeline => |pipeline| pipeline.source,
        .fold_pipeline => |pipeline| pipeline.source,
        .reduce_by => |pipeline| pipeline.source,
        .table_print => |pipeline| pipeline.source,
        .buffer_adapter => |pipeline| pipeline.source,
        .collect_stream => |source| source,
        .take_stream => |pipeline| pipeline.source,
        .method => |method| if (method.pipeline_count) method.receiver else null,
        else => null,
    };
}

fn bindingFieldsContainName(fields: []const ast.BindingField, name: []const u8) bool {
    for (fields) |field| switch (field.target) {
        .name => |binding| if (binding) |found| if (std.mem.eql(u8, found, name)) return true,
        .record => |nested| if (bindingFieldsContainName(nested, name)) return true,
    };
    return false;
}

fn bindingTargetContainsName(binding: ast.ForBinding, name: []const u8) bool {
    return switch (binding) {
        .name => |found| std.mem.eql(u8, found, name),
        .record => |fields| bindingFieldsContainName(fields, name),
    };
}

fn writeBindingFieldsText(writer: anytype, fields: []const ast.BindingField) !void {
    try writer.writeByte('{');
    for (fields, 0..) |field, index| {
        if (index != 0) try writer.writeAll(", ");
        try writer.writeAll(field.name);
        switch (field.target) {
            .name => |binding| if (binding) |found| {
                if (!std.mem.eql(u8, field.name, found)) try writer.print(": {s}", .{found});
            } else try writer.writeAll(": _"),
            .record => |nested| {
                try writer.writeAll(": ");
                try writeBindingFieldsText(writer, nested);
            },
        }
    }
    try writer.writeByte('}');
}

fn formatBindingTarget(arena: std.mem.Allocator, binding: ast.ForBinding) ![]const u8 {
    switch (binding) {
        .name => |name| return name,
        .record => |fields| {
            var output: std.Io.Writer.Allocating = .init(arena);
            try writeBindingFieldsText(&output.writer, fields);
            return try arena.dupe(u8, output.written());
        },
    }
}

fn mapCompKeyCanBeBare(expr: *const ast.Expr) bool {
    return switch (expr.kind) {
        .name => true,
        .field => |field| mapCompKeyCanBeBare(field.target),
        else => false,
    };
}

fn spanEndAfterFollowingNewlines(text: []const u8, initial: u32) u32 {
    var end = initial;
    while (end < text.len and (text[end] == '\r' or text[end] == '\n')) end += 1;
    return end;
}

fn findFieldIndex(fields: []const @import("types.zig").Field, name: []const u8) ?usize {
    for (fields, 0..) |field, index| {
        if (std.mem.eql(u8, field.name, name)) return index;
    }
    return null;
}

fn mentionsIdentifier(text: []const u8, name: []const u8) bool {
    if (name.len == 0) return false;
    var position: usize = 0;
    while (std.mem.indexOfPos(u8, text, position, name)) |found| {
        const before_ok = found == 0 or !(text[found - 1] == '_' or std.ascii.isAlphanumeric(text[found - 1]));
        const after = found + name.len;
        const after_ok = after == text.len or !(text[after] == '_' or std.ascii.isAlphanumeric(text[after]));
        if (before_ok and after_ok) return true;
        position = found + 1;
    }
    return false;
}

fn listUpdateArgumentStable(expr: *const ast.Expr, depth: usize) bool {
    if (depth > zxsh.parser.max_depth) return false;
    return switch (expr.kind) {
        .name, .int, .uint, .string, .boolean, .null, .path, .duration, .float, .bytes, .regex => true,
        .list => |items| blk: {
            for (items) |item| if (!listUpdateArgumentStable(item, depth + 1)) break :blk false;
            break :blk true;
        },
        else => false,
    };
}

fn astMayAssignLocal(self: *const Findings, value: anytype, name: []const u8, depth: usize) bool {
    if (depth > zxsh.parser.max_depth * 4) return true;
    const T = @TypeOf(value);
    if (T == *ast.Expr or T == *const ast.Expr) {
        switch (value.kind) {
            .run_capture, .run_stream, .spawn, .wait => if (mentionsIdentifier(self.source.slice(value.span), name)) return true,
            else => {},
        }
    }
    if (T == *ast.Block or T == *const ast.Block) {
        if (mentionsIdentifier(self.source.slice(value.span), name)) return true;
    }
    return switch (@typeInfo(T)) {
        .pointer => |pointer| switch (pointer.size) {
            .one => astMayAssignLocal(self, value.*, name, depth + 1),
            .slice => if (pointer.child == u8) false else blk: {
                for (value) |child| if (astMayAssignLocal(self, child, name, depth + 1)) break :blk true;
                break :blk false;
            },
            else => false,
        },
        .optional => if (value) |child| astMayAssignLocal(self, child, name, depth + 1) else false,
        .@"struct" => |structure| blk: {
            inline for (structure.field_names) |field| {
                if (astMayAssignLocal(self, @field(value, field), name, depth + 1)) break :blk true;
            }
            break :blk false;
        },
        .@"union" => |info| if (info.tag_type != null) switch (value) {
            inline else => |child| astMayAssignLocal(self, child, name, depth + 1),
        } else false,
        else => false,
    };
}

fn pathPrefix(path: []const []const u8, prefix: []const []const u8) bool {
    if (prefix.len > path.len) return false;
    for (prefix, 0..) |part, index| {
        if (!std.mem.eql(u8, part, path[index])) return false;
    }
    return true;
}


fn findSchemaIndex(schema: []const ast.SchemaField, name: []const u8) ?usize {
    for (schema, 0..) |field, index| {
        if (std.mem.eql(u8, field.name, name)) return index;
    }
    return null;
}

fn indentOnly(text: []const u8) bool {
    for (text) |byte| {
        if (byte != ' ' and byte != '\t') return false;
    }
    return true;
}

fn isMapKeyType(ty: Type) bool {
    return ty.isSetItem();
}

fn preciseElementType(table: anytype, ty: Type) bool {
    switch (ty) {
        .bool, .int, .float, .duration, .str, .bytes, .path => return true,
        else => return switch (table.desc(ty)) {
            .list => |item| preciseElementType(table, item),
            else => false,
        },
    }
}

fn literalConstantEqual(left: *const ast.Expr, right: *const ast.Expr) bool {
    const a = unparenLocal(left);
    const b = unparenLocal(right);
    if (a.kind == .unary and a.kind.unary.op == .neg) {
        if (b.kind != .unary or b.kind.unary.op != .neg) return false;
        return literalConstantEqual(a.kind.unary.operand, b.kind.unary.operand);
    }
    return switch (a.kind) {
        .null => b.kind == .null,
        .boolean => |value| b.kind == .boolean and b.kind.boolean == value,
        .int => |value| b.kind == .int and b.kind.int == value,
        .uint => |value| b.kind == .uint and b.kind.uint == value,
        .float => |value| b.kind == .float and @as(u64, @bitCast(value)) == @as(u64, @bitCast(b.kind.float)),
        .duration => |value| b.kind == .duration and b.kind.duration == value,
        .string => |value| b.kind == .string and std.mem.eql(u8, value, b.kind.string),
        .path => |value| b.kind == .path and std.mem.eql(u8, value, b.kind.path),
        .bytes => |value| b.kind == .bytes and std.mem.eql(u8, value, b.kind.bytes),
        .regex => |value| b.kind == .regex and std.mem.eql(u8, value, b.kind.regex),
        .list => |items| blk: {
            if (b.kind != .list or b.kind.list.len != items.len) break :blk false;
            for (items, b.kind.list) |item, other| {
                if (item.kind == .spread or other.kind == .spread) break :blk false;
                if (!literalConstantEqual(item, other)) break :blk false;
            }
            break :blk true;
        },
        else => false,
    };
}

fn exprReferencesName(value: anytype, name: []const u8) bool {
    const T = @TypeOf(value);
    if (T == *ast.Expr or T == *const ast.Expr) {
        if (value.kind == .name and std.mem.eql(u8, value.kind.name, name)) return true;
    }
    return switch (@typeInfo(T)) {
        .pointer => |pointer| switch (pointer.size) {
            .one => exprReferencesName(value.*, name),
            .slice => if (pointer.child == u8) false else blk: {
                for (value) |child| if (exprReferencesName(child, name)) break :blk true;
                break :blk false;
            },
            else => false,
        },
        .optional => if (value) |child| exprReferencesName(child, name) else false,
        .@"struct" => |structure| blk: {
            inline for (structure.field_names) |field| {
                if (exprReferencesName(@field(value, field), name)) break :blk true;
            }
            break :blk false;
        },
        .@"union" => |info| if (info.tag_type != null) switch (value) {
            inline else => |child| exprReferencesName(child, name),
        } else false,
        else => false,
    };
}

fn exprMayHaveEffects(expr: *const ast.Expr) bool {
    return switch (expr.kind) {
        .null, .boolean, .int, .uint, .float, .duration, .string, .path, .glob_literal, .bytes, .regex, .name => false,
        .paren, .@"try" => |inner| exprMayHaveEffects(inner),
        .fstring, .fpath => |parts| for (parts) |part| {
            if (part == .expr and exprMayHaveEffects(part.expr)) break true;
        } else false,
        .unary => |unary| exprMayHaveEffects(unary.operand),
        .binary => |binary| exprMayHaveEffects(binary.lhs) or exprMayHaveEffects(binary.rhs),
        .field => |field| exprMayHaveEffects(field.target),
        .index => |index| exprMayHaveEffects(index.target) or exprMayHaveEffects(index.index),
        .slice => |slice| exprMayHaveEffects(slice.target) or
            (if (slice.start) |start| exprMayHaveEffects(start) else false) or
            (if (slice.end) |end| exprMayHaveEffects(end) else false),
        .list => |items| anyMayHaveEffects(items),
        .spread => |inner| exprMayHaveEffects(inner),
        .record => |fields| for (fields) |field| {
            if (exprMayHaveEffects(field.value)) break true;
        } else false,
        .map => |entries| for (entries) |entry| {
            if (switch (entry) {
                .pair => |pair| exprMayHaveEffects(pair.key) or exprMayHaveEffects(pair.value),
                .field => |field| exprMayHaveEffects(field.value),
                .spread => |spread| exprMayHaveEffects(spread.value),
            }) break true;
        } else false,
        .method => |method| for ([_][]const u8{
            "display", "name", "stem", "ext", "parent", "join", "len", "lower", "upper", "trim",
            "starts_with", "ends_with", "split", "fields", "words", "replace",
        }) |pure| {
            if (!std.mem.eql(u8, method.name, pure)) continue;
            break exprMayHaveEffects(method.receiver) or anyMayHaveEffects(method.args) or for (method.named) |arg| {
                if (exprMayHaveEffects(arg.value)) break true;
            } else false;
        } else true,
        .if_expr => |choice| exprMayHaveEffects(choice.cond) or blockMayHaveEffects(choice.then) or blockMayHaveEffects(choice.otherwise),
        else => true,
    };
}

fn anyMayHaveEffects(exprs: []const *ast.Expr) bool {
    return for (exprs) |expr| {
        if (exprMayHaveEffects(expr)) break true;
    } else false;
}

fn blockMayHaveEffects(block: *const ast.Block) bool {
    return block.stmts.len != 1 or block.stmts[0].kind != .expr or exprMayHaveEffects(block.stmts[0].kind.expr);
}

fn astHasVariant(value: anytype) bool {
    const T = @TypeOf(value);
    if (T == *ast.Expr or T == *const ast.Expr) {
        if (value.kind == .variant or value.kind == .variant_payload) return true;
    }
    return switch (@typeInfo(T)) {
        .pointer => |pointer| switch (pointer.size) {
            .one => astHasVariant(value.*),
            .slice => if (pointer.child == u8) false else blk: {
                for (value) |child| if (astHasVariant(child)) break :blk true;
                break :blk false;
            },
            else => false,
        },
        .optional => if (value) |child| astHasVariant(child) else false,
        .@"struct" => |structure| blk: {
            inline for (structure.field_names) |field| {
                if (astHasVariant(@field(value, field))) break :blk true;
            }
            break :blk false;
        },
        .@"union" => |info| if (info.tag_type != null) switch (value) {
            inline else => |child| astHasVariant(child),
        } else false,
        else => false,
    };
}

fn astHasAssign(value: anytype, name: []const u8) bool {
    const T = @TypeOf(value);
    if (T == *ast.Stmt or T == *const ast.Stmt) {
        if (value.kind == .assign and std.mem.eql(u8, value.kind.assign.name, name)) return true;
    }
    return switch (@typeInfo(T)) {
        .pointer => |pointer| switch (pointer.size) {
            .one => astHasAssign(value.*, name),
            .slice => if (pointer.child == u8) false else blk: {
                for (value) |child| if (astHasAssign(child, name)) break :blk true;
                break :blk false;
            },
            else => false,
        },
        .optional => if (value) |child| astHasAssign(child, name) else false,
        .@"struct" => |structure| blk: {
            inline for (structure.field_names) |field| {
                if (astHasAssign(@field(value, field), name)) break :blk true;
            }
            break :blk false;
        },
        .@"union" => |info| if (info.tag_type != null) switch (value) {
            inline else => |child| astHasAssign(child, name),
        } else false,
        else => false,
    };
}

fn failWordByte(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_';
}

fn countFailWords(text: []const u8, word: []const u8) usize {
    if (word.len == 0) return 0;
    var count: usize = 0;
    var pos: usize = 0;
    while (std.mem.indexOfPos(u8, text, pos, word)) |at| {
        const before_ok = at == 0 or !failWordByte(text[at - 1]);
        const after = at + word.len;
        const after_ok = after >= text.len or !failWordByte(text[after]);
        if (before_ok and after_ok) count += 1;
        pos = at + 1;
    }
    return count;
}

fn countDottedFailWords(text: []const u8, word: []const u8) usize {
    if (word.len == 0) return 0;
    var count: usize = 0;
    var pos: usize = 0;
    while (std.mem.indexOfPos(u8, text, pos, word)) |at| {
        const before_ok = at == 0 or !failWordByte(text[at - 1]);
        const after = at + word.len;
        const after_ok = after >= text.len or !failWordByte(text[after]);
        if (before_ok and after_ok and at > 0 and text[at - 1] == '.') count += 1;
        pos = at + 1;
    }
    return count;
}

const FailDeclarationError = error{ CommentInside, CommentBeside, SharedLine };

fn preferFailDeclarationLines(source: []const u8, declaration: Span) FailDeclarationError!Span {
    if (declaration.end > source.len or declaration.start > declaration.end) return error.SharedLine;
    const raw = std.mem.trimEnd(u8, source[declaration.start..declaration.end], " \t\r\n");
    if (std.mem.indexOfScalar(u8, raw, '#') != null) return error.CommentInside;
    const line_start = if (std.mem.lastIndexOfScalar(u8, source[0..declaration.start], '\n')) |at| at + 1 else 0;
    const text_end = declaration.start + raw.len;
    const next_newline = std.mem.indexOfScalarPos(u8, source, text_end, '\n');
    const line_end = if (next_newline) |at| at + 1 else source.len;
    const after = std.mem.trim(u8, source[text_end..line_end], " \t\r\n");
    if (after.len != 0 and after[0] == '#') return error.CommentBeside;
    if (after.len != 0) return error.SharedLine;
    if (std.mem.trim(u8, source[line_start..declaration.start], " \t\r\n").len != 0) return error.SharedLine;
    const before = if (line_start > 0 and source[line_start - 1] == '\n') source[0 .. line_start - 1] else source[0..line_start];
    const prior_line_start = if (std.mem.lastIndexOfScalar(u8, before, '\n')) |at| at + 1 else 0;
    const blank_before = std.mem.trim(u8, before[prior_line_start..], " \t\r\n").len == 0;
    const end = if (line_end < source.len and source[line_end] == '\n' and blank_before) line_end + 1 else line_end;
    return .{ .start = @intCast(line_start), .end = @intCast(end) };
}

const RecordExtraction = struct {
    root: []const u8,
    path: []const []const u8,
    binding: []const u8,
};

const ScalarDefault = struct {
    ty: Type,
    help: []const u8,
};

fn isListStrType(ty: *const ast.TypeExpr) bool {
    if (ty.module != null or ty.optional or ty.args.len != 1 or !std.mem.eql(u8, ty.name, "List")) return false;
    const item = ty.args[0];
    return item.module == null and !item.optional and item.args.len == 0 and std.mem.eql(u8, item.name, "Str");
}

fn bindingFieldsHaveRest(source: []const u8, statement: Span, value_start: u32) bool {
    var scan = lexer.Lexer.init(source, statement.start, value_start);
    var depth: usize = 0;
    while (true) {
        const token = scan.next();
        if (token.tag == .eof) return false;
        switch (token.tag) {
            .lbrace => depth += 1,
            .rbrace => if (depth != 0) {
                depth -= 1;
            },
            .dotdot => if (depth == 1) return true,
            else => {},
        }
    }
}

fn skipStatementNewline(source: []const u8, start: u32, limit: u32) u32 {
    var index = start;
    if (index < limit and source[index] == '\r') index += 1;
    if (index < limit and source[index] == '\n') index += 1;
    return index;
}

fn hasAttachedDoc(source: []const u8, file_start: u32, declaration_start: u32) bool {
    const before = std.mem.trimEnd(u8, source[file_start..declaration_start], " \t\r\n");
    const line = if (std.mem.lastIndexOfScalar(u8, before, '\n')) |index| before[index + 1 ..] else before;
    return std.mem.startsWith(u8, std.mem.trimStart(u8, line, " \t\r"), "##");
}

fn recordDestructuringTarget(arena: std.mem.Allocator, entries: []const RecordExtraction, depth: usize) !?[]const u8 {
    const Group = struct { field: []const u8, entries: std.ArrayList(RecordExtraction) };
    var groups: std.ArrayList(Group) = .empty;
    for (entries) |entry| {
        if (depth >= entry.path.len) return null;
        const field = entry.path[depth];
        var found: ?usize = null;
        for (groups.items, 0..) |group, index| {
            if (std.mem.eql(u8, group.field, field)) {
                found = index;
                break;
            }
        }
        if (found) |index| {
            const group = &groups.items[index];
            var existing_direct = false;
            for (group.entries.items) |child| {
                if (child.path.len == depth + 1) {
                    existing_direct = true;
                    break;
                }
            }
            if (entry.path.len == depth + 1 or existing_direct) return null;
            try group.entries.append(arena, entry);
        } else {
            var list: std.ArrayList(RecordExtraction) = .empty;
            try list.append(arena, entry);
            try groups.append(arena, .{ .field = field, .entries = list });
        }
    }
    var output: std.ArrayList(u8) = .empty;
    for (groups.items, 0..) |group, index| {
        if (index == 0) try output.append(arena, '{') else try output.appendSlice(arena, ", ");
        if (group.entries.items[0].path.len == depth + 1) {
            const binding = group.entries.items[0].binding;
            try output.appendSlice(arena, group.field);
            if (!std.mem.eql(u8, group.field, binding)) {
                try output.appendSlice(arena, ": ");
                try output.appendSlice(arena, binding);
            }
        } else {
            const nested = (try recordDestructuringTarget(arena, group.entries.items, depth + 1)) orelse return null;
            try output.appendSlice(arena, group.field);
            try output.appendSlice(arena, ": ");
            try output.appendSlice(arena, nested);
        }
    }
    if (groups.items.len != 0) try output.appendSlice(arena, ", ");
    try output.appendSlice(arena, "..}");
    return output.items;
}

fn effectsAnnotation(arena: std.mem.Allocator, effects: zxsh.check.EffectSet) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for ([_]ast.Effect{ .fs, .net, .process, .env, .time, .@"error", .io }) |effect| {
        if (!effects.contains(effect)) continue;
        if (out.items.len != 0) try out.appendSlice(arena, ", ");
        try out.appendSlice(arena, @tagName(effect));
    }
    return out.items;
}

fn parameterListEnd(source: []const u8, statement: Span, body: Span) ?u32 {
    var scan = lexer.Lexer.init(source, statement.start, body.start);
    var depth: usize = 0;
    while (true) {
        const token = scan.next();
        if (token.tag == .eof) return null;
        switch (token.tag) {
            .lparen => depth += 1,
            .rparen => {
                if (depth == 0) return null;
                depth -= 1;
                if (depth == 0) return token.span.end;
            },
            else => {},
        }
    }
}

fn effectClauseSpan(source: []const u8, statement: Span, body: Span) ?Span {
    const end = parameterListEnd(source, statement, body) orelse return null;
    var scan = lexer.Lexer.init(source, end, body.start);
    var open = scan.next();
    while (open.tag == .newline) open = scan.next();
    if (open.tag != .lbracket) return null;
    while (true) {
        const token = scan.next();
        if (token.tag == .eof) return null;
        if (token.tag == .rbracket) return open.span.join(token.span);
    }
}

fn initializesLocalRoot(facts: *const zxsh.check.Facts, initializer: *const ast.Expr) bool {
    if (initializer.kind != .@"try") return false;
    const call = initializer.kind.@"try";
    if (call.kind != .method) return false;
    const method = call.kind.method;
    if (method.receiver.kind == .name and std.mem.eql(u8, method.receiver.kind.name, "fs") and facts.builtins[call.id] == .fs_open_root) return true;
    if (facts.host_calls.get(call.id)) |host_call| switch (host_call) {
        .fs_tempdir, .fs_tempdir_in, .root_open_root => return true,
        else => {},
    };
    return std.mem.eql(u8, method.name, "open_root") and facts.types[method.receiver.id] == .fs_root;
}

fn isBorrowedRootMethod(name: []const u8) bool {
    return for ([_][]const u8{
        "host_path", "read_bytes", "read_result", "filesystem_stats", "children",
        "read_text", "write", "write_atomic", "metadata", "stat", "exists", "mkdir",
        "remove", "readlink", "readlink_result", "symlink", "chmod",
    }) |candidate| {
        if (std.mem.eql(u8, name, candidate)) break true;
    } else false;
}

fn redundantCloseLineSpan(source: []const u8, statement: Span) Span {
    const line_start = if (std.mem.lastIndexOfScalar(u8, source[0..statement.start], '\n')) |at| at + 1 else 0;
    for (source[line_start..statement.start]) |byte| if (byte != ' ' and byte != '\t') return statement;
    var end = statement.end;
    while (end < source.len and (source[end] == ' ' or source[end] == '\t')) end += 1;
    if (end < source.len) switch (source[end]) {
        '#' => {},
        '\r' => end += 1,
        '\n' => if (!std.mem.endsWith(u8, source[statement.start..statement.end], ";")) {
            end += 1;
        },
        else => {},
    };
    return .{ .start = @intCast(line_start), .end = @intCast(end) };
}

fn scanBeforeColon(text: []const u8, ty_start: u32) u32 {
    var index: usize = ty_start;
    while (index > 0 and text[index - 1] == ' ') index -= 1;
    if (index > 0 and text[index - 1] == ':') {
        index -= 1;
        while (index > 0 and text[index - 1] == ' ') index -= 1;
    }
    return @intCast(index);
}

fn unparenLocal(expr: *const ast.Expr) *const ast.Expr {
    var current = expr;
    while (current.kind == .paren) current = current.kind.paren;
    return current;
}

fn builtinTypeExpr(ty: *const ast.TypeExpr) bool {
    if (ty.module != null or ty.optional) return false;
    if (ty.args.len == 0) {
        return for ([_][]const u8{ "Unit", "Int", "UInt", "Bool", "Float", "Str", "Bytes", "Digest", "Regex", "Path", "Null", "Any", "Record" }) |name| {
            if (std.mem.eql(u8, ty.name, name)) break true;
        } else false;
    }
    if (ty.args.len == 1 and (std.mem.eql(u8, ty.name, "List") or std.mem.eql(u8, ty.name, "Set") or std.mem.eql(u8, ty.name, "Stream") or std.mem.eql(u8, ty.name, "NonEmpty"))) {
        return builtinTypeExpr(ty.args[0]);
    }
    if (ty.args.len == 1 or ty.args.len == 2) {
        if (std.mem.eql(u8, ty.name, "Map")) {
            return builtinTypeExpr(ty.args[0]) and (ty.args.len == 1 or builtinTypeExpr(ty.args[1]));
        }
        if (std.mem.eql(u8, ty.name, "Result")) {
            if (!builtinTypeExpr(ty.args[0])) return false;
            return ty.args.len == 1 or builtinTypeExpr(ty.args[1]);
        }
    }
    return false;
}

fn dynamicRequireBoundary(expr: *const ast.Expr) bool {
    var core = unparenLocal(expr);
    if (core.kind == .@"try") core = unparenLocal(core.kind.@"try");
    if (core.kind != .method) return false;
    const method = core.kind.method;
    if (method.receiver.kind != .name) return false;
    const module = method.receiver.kind.name;
    return (std.mem.eql(u8, module, "module") and std.mem.eql(u8, method.name, "load")) or
        (std.mem.eql(u8, module, "json") and (std.mem.eql(u8, method.name, "decode") or std.mem.eql(u8, method.name, "read")));
}

fn typeContainsAny(table: @import("types.zig").Table, ty: Type, depth: usize) bool {
    if (ty == .any) return true;
    if (depth >= @import("types.zig").max_type_depth) return true;
    return switch (table.desc(ty)) {
        .list, .nonempty, .set, .stream, .optional, .result => |inner| typeContainsAny(table, inner, depth + 1),
        .typed_result => |pair| typeContainsAny(table, pair.item, depth + 1) or typeContainsAny(table, pair.failure, depth + 1),
        .map => |map| typeContainsAny(table, map.key, depth + 1) or typeContainsAny(table, map.value, depth + 1),
        .record => |fields| for (fields) |field| {
            if (typeContainsAny(table, field.ty, depth + 1)) break true;
        } else false,
        .nominal_record => |nominal| typeContainsAny(table, nominal.base, depth + 1),
        .@"union" => |members| for (members) |member| {
            if (typeContainsAny(table, member, depth + 1)) break true;
        } else false,
        .enumeration => |enum_type| payloads: {
            if (enum_type.payloads) |variants| for (variants) |fields| for (fields) |payload| {
                if (@intFromEnum(payload) > @intFromEnum(ty)) continue;
                if (typeContainsAny(table, payload, depth + 1)) break :payloads true;
            };
            break :payloads false;
        },
        .cli_reset_list => |option| typeContainsAny(table, option.list(), depth + 1),
        else => false,
    };
}

fn typeHasUnsignedConstraint(table: @import("types.zig").Table, ty: Type, depth: usize) bool {
    if (ty == .uint) return true;
    if (depth >= @import("types.zig").max_type_depth) return false;
    return switch (table.desc(ty)) {
        .list, .nonempty, .set, .stream, .optional => |inner| typeHasUnsignedConstraint(table, inner, depth + 1),
        .map => |map| typeHasUnsignedConstraint(table, map.key, depth + 1) or typeHasUnsignedConstraint(table, map.value, depth + 1),
        .result => |inner| typeHasUnsignedConstraint(table, inner, depth + 1),
        .typed_result => |pair| typeHasUnsignedConstraint(table, pair.item, depth + 1) or typeHasUnsignedConstraint(table, pair.failure, depth + 1),
        .record => |fields| for (fields) |field| {
            if (typeHasUnsignedConstraint(table, field.ty, depth + 1)) break true;
        } else false,
        .nominal_record => |nominal| typeHasUnsignedConstraint(table, nominal.base, depth + 1),
        .@"union" => |members| for (members) |member| {
            if (typeHasUnsignedConstraint(table, member, depth + 1)) break true;
        } else false,
        .enumeration => |enum_type| payloads: {
            if (enum_type.payloads) |variants| for (variants) |fields| for (fields) |payload| {
                if (@intFromEnum(payload) > @intFromEnum(ty)) continue;
                if (typeHasUnsignedConstraint(table, payload, depth + 1)) break :payloads true;
            };
            break :payloads false;
        },
        .cli_reset_list => |option| typeHasUnsignedConstraint(table, option.list(), depth + 1),
        else => false,
    };
}
