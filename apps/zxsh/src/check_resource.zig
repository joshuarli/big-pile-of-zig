const std = @import("std");
const ast = @import("ast.zig");
const check = @import("check.zig");
const diag = @import("diag.zig");
const Span = @import("source.zig").Span;
const Type = @import("types.zig").Type;

const Error = error{OutOfMemory};

pub fn run(facts: *const check.Facts, diags: *diag.List, modules: []const check.Module) error{OutOfMemory}!void {
    if (!hasResources(facts)) return;
    var analyzer: Analyzer = .{ .facts = facts, .diags = diags };
    for (modules) |module| {
        analyzer.entry_module = module.entry;
        try analyzer.scope(module.program.stmts, null);
    }
    std.mem.sort(Report, analyzer.reports.items, {}, Report.lessThan);
    for (analyzer.reports.items) |report| try diags.add(report.diagnostic);
}

const Local = struct {
    slot: u32,
    owner: union(enum) { global, entry, function: u32 },
};

const Resource = struct {
    ty: Type,
    scope: ?Span,
    release: ?Span = null,
};

const Report = struct {
    diagnostic: diag.Diagnostic,
    scope: ?Span,

    fn lessThan(_: void, a: Report, b: Report) bool {
        const left = a.scope orelse return b.scope != null;
        const right = b.scope orelse return false;
        if (std.meta.eql(left, right)) return false;
        if (contains(left, right)) return true;
        if (contains(right, left)) return false;
        return left.start > right.start;
    }

    fn contains(outer: Span, inner: Span) bool {
        return outer.start <= inner.start and outer.end >= inner.end;
    }
};

const Analyzer = struct {
    facts: *const check.Facts,
    diags: *diag.List,
    entry_module: bool = false,
    function: ?u32 = null,
    locals: std.AutoHashMapUnmanaged(Local, Resource) = .empty,
    declarations: std.ArrayList(Local) = .empty,
    diagnosed: std.AutoHashMapUnmanaged(Span, void) = .empty,
    reports: std.ArrayList(Report) = .empty,

    fn local(self: *const Analyzer, ref: check.Ref) ?Local {
        return switch (ref) {
            .global => |slot| .{ .slot = slot, .owner = .global },
            .local => |slot| .{
                .slot = slot,
                .owner = if (self.function) |function| .{ .function = function } else .entry,
            },
            else => null,
        };
    }

    fn bindingType(self: *const Analyzer, binding: Local) ?Type {
        const slots = switch (binding.owner) {
            .global => self.facts.globals.items,
            .entry => self.facts.entry_locals.items,
            .function => |function| self.facts.funcs[function].locals.items,
        };
        return if (binding.slot < slots.len) slots[binding.slot] else null;
    }

    fn scope(self: *Analyzer, statements: []const *const ast.Stmt, scope_span: ?Span) Error!void {
        const mark = self.declarations.items.len;
        defer {
            for (self.declarations.items[mark..]) |binding| _ = self.locals.remove(binding);
            self.declarations.shrinkRetainingCapacity(mark);
        }
        for (statements) |stmt| {
            if (stmt.kind == .let) try self.trackDeclaration(stmt, scope_span);
            if (self.locals.count() != 0) {
                switch (stmt.kind) {
                    .@"with", .env_scope => try self.scopeHeadReleases(stmt, scope_span),
                    else => if (statementValue(stmt)) |value| try self.releases(value, scope_span, null),
                }
            }
            try self.statement(stmt, scope_span);
            if (self.replacement(stmt, scope_span)) |resource| resource.release = null;
        }
    }

    fn trackDeclaration(self: *Analyzer, stmt: *const ast.Stmt, scope_span: ?Span) Error!void {
        const declaration = stmt.kind.let;
        if (declaration.pipeline_input or !self.isResourceInitializer(declaration.value)) return;
        const ref = self.facts.bindings.get(stmt) orelse return;
        const binding = self.local(ref) orelse return;
        const ty = self.bindingType(binding) orelse return;
        if (!tracks(ty)) return;
        try self.declarations.append(self.diags.arena, binding);
        try self.locals.put(self.diags.arena, binding, .{ .ty = ty, .scope = scope_span });
    }

    fn replacement(self: *Analyzer, stmt: *const ast.Stmt, scope_span: ?Span) ?*Resource {
        if (stmt.kind != .assign or stmt.kind.assign.target != null or stmt.kind.assign.op != .set) return null;
        const ref = self.facts.bindings.get(stmt) orelse return null;
        const binding = self.local(ref) orelse return null;
        const resource = self.locals.getPtr(binding) orelse return null;
        return if (std.meta.eql(resource.scope, scope_span)) resource else null;
    }

    fn statement(self: *Analyzer, stmt: *const ast.Stmt, scope_span: ?Span) Error!void {
        switch (stmt.kind) {
            .func => |func| {
                const previous = self.function;
                self.function = self.facts.func_index.get(func) orelse return;
                defer self.function = previous;
                try self.children(func.params, scope_span, .mentions);
                try self.scope(func.body.stmts, func.body.span);
            },
            .result_match => |m| if (self.facts.result_match_value_forms.get(stmt)) |value| {
                try self.expression(value, scope_span, .mentions);
            } else {
                try self.expression(m.value, scope_span, .mentions);
                try self.statement(m.success, scope_span);
                try self.statement(m.failure, scope_span);
            },
            .assign => |assignment| {
                if (self.replacement(stmt, scope_span) == null) {
                    if (self.facts.bindings.get(stmt)) |ref| try self.mention(ref, assignment.name, stmt.span);
                }
                try self.children(assignment, scope_span, .mentions);
            },
            else => try self.children(stmt.kind, scope_span, .mentions),
        }
    }

    fn expression(self: *Analyzer, expr: *const ast.Expr, scope_span: ?Span, comptime mode: Mode) Error!void {
        if (mode == .releases) return self.releases(expr, scope_span, null);
        if (expr.kind == .name) {
            try self.mention(self.facts.refs[expr.id], expr.kind.name, expr.span);
            return;
        }
        if (expr.kind == .method and self.facts.builtins[expr.id] == .process_handle_cancel) {
            const method = expr.kind.method;
            if (bareName(method.receiver) == null) try self.expression(method.receiver, scope_span, .mentions);
            try self.children(method.args, scope_span, .mentions);
            try self.children(method.named, scope_span, .mentions);
            return;
        }
        try self.children(expr.kind, scope_span, .mentions);
    }

    fn mention(self: *Analyzer, ref: check.Ref, name: []const u8, span: Span) Error!void {
        const binding = self.local(ref) orelse return;
        const resource = self.locals.get(binding) orelse return;
        const release = resource.release orelse return;
        if (span.start < release.end) return;
        const entry = try self.diagnosed.getOrPut(self.diags.arena, span);
        if (entry.found_existing) return;
        const diagnostic: diag.Diagnostic = .{
            .code = "check.use-after-release",
            .phase = if (self.entry_module and self.function == null) check.phase_entry else 4,
            .message = try self.diags.fmt("`{s}` is used after it was released", .{name}),
            .span = span,
            .label = "released local used here",
            .secondary = try self.diags.arena.dupe(diag.Secondary, &.{.{ .span = release, .label = "resource released here" }}),
        };
        try self.reports.append(self.diags.arena, .{ .diagnostic = diagnostic, .scope = resource.scope });
    }

    fn releases(self: *Analyzer, expr: *const ast.Expr, scope_span: ?Span, propagation: ?Span) Error!void {
        switch (expr.kind) {
            .paren => |inner| return self.releases(inner, scope_span, propagation),
            .@"try" => |inner| return self.releases(inner, scope_span, propagation orelse expr.span),
            .binary => |binary| if (binary.op.isLogical()) return,
            .scalar_match => |m| {
                if (m.pattern_test or m.pattern_condition) try self.releases(m.subject, scope_span, null);
                return;
            },
            .scope => |stmt| return self.scopeHeadReleases(stmt, scope_span),
            .if_expr, .if_let_expr, .result_match, .result_match_values, .value_loop, .within_scope,
            .pipeline, .parallel_pipeline, .fold_pipeline, .collect_stream, .take_stream,
            .aggregate_pipeline, .sort_pipeline, .count_pipeline, .key_pipeline, .shape_pipeline,
            .reduce_by, .table_print, .buffer_adapter, .map_collect => return,
            else => {},
        }
        if (self.consumedBinding(expr)) |consumed| self.recordRelease(consumed.expression, consumed.ty, propagation orelse expr.span, scope_span);
        try self.children(expr.kind, scope_span, .releases);
    }

    fn scopeHeadReleases(self: *Analyzer, stmt: *const ast.Stmt, scope_span: ?Span) Error!void {
        switch (stmt.kind) {
            .@"with" => |scope_info| try self.children(scope_info.bindings, scope_span, .releases),
            .env_scope => |scope_info| if (scope_info.kind == .tempdir) {
                if (scope_info.overlay) |path| try self.releases(path, scope_span, null);
            },
            else => {},
        }
    }

    fn recordRelease(self: *Analyzer, target: *const ast.Expr, ty: Type, span: Span, scope_span: ?Span) void {
        const name = bareName(target) orelse return;
        const binding = self.local(self.facts.refs[name.id]) orelse return;
        const resource = self.locals.getPtr(binding) orelse return;
        if (!std.meta.eql(resource.scope, scope_span) or resource.ty != ty) return;
        if (resource.release == null or span.end < resource.release.?.end) resource.release = span;
    }

    fn consumedBinding(self: *const Analyzer, expr: *const ast.Expr) ?struct { expression: *const ast.Expr, ty: Type } {
        if (expr.kind == .wait) return .{ .expression = expr.kind.wait, .ty = .process_handle };
        if (expr.kind != .method) return null;
        const method = expr.kind.method;
        return switch (self.facts.builtins[expr.id]) {
            .process_handle_cancel => .{ .expression = method.receiver, .ty = .process_handle },
            .process_wait_any, .process_wait_ready => selected: {
                const handles = unparen(method.args[0]);
                if (handles.kind != .list or handles.kind.list.len != 1) break :selected null;
                break :selected .{ .expression = handles.kind.list[0], .ty = .process_handle };
            },
            .sqlite_close => .{ .expression = method.receiver, .ty = .sqlite_db },
            .host_call => switch (self.facts.host_calls.get(expr.id) orelse return null) {
                .root_close => .{ .expression = method.receiver, .ty = .fs_root },
                .file_close => .{ .expression = method.receiver, .ty = .fs_file },
                .fs_unlock => .{ .expression = if (method.args.len != 0) method.args[0] else method.named[0].value, .ty = .fs_lock },
                .ssh_close => .{ .expression = if (method.args.len != 0) method.args[0] else method.named[0].value, .ty = .ssh_session },
                .net_job_wait, .net_job_cancel => .{ .expression = method.receiver, .ty = .net_job },
                .tcp_listener_close => .{ .expression = method.receiver, .ty = .tcp_listener },
                .tcp_connection_close => .{ .expression = method.receiver, .ty = .tcp_connection },
                .udp_close => .{ .expression = method.receiver, .ty = .udp_socket },
                .http_close => .{ .expression = method.receiver, .ty = .http_stream },
                else => null,
            },
            else => null,
        };
    }

    fn isResourceInitializer(self: *const Analyzer, initializer: *const ast.Expr) bool {
        var expr = unparen(initializer);
        while (expr.kind == .@"try") expr = unparen(expr.kind.@"try");
        return switch (expr.kind) {
            .name, .field, .index, .slice, .binary, .if_expr, .if_let_expr, .result_match,
            .result_match_values, .scalar_match, .pipeline, .parallel_pipeline, .fold_pipeline,
            .collect_stream, .take_stream, .aggregate_pipeline, .sort_pipeline, .count_pipeline,
            .key_pipeline, .shape_pipeline, .reduce_by, .table_print, .buffer_adapter,
            .path_conversion, .text_conversion => false,
            .block => |block| block.stmts.len == 0 or block.stmts[0].kind != .let or !block.stmts[0].kind.let.pipeline_input,
            .method => |method| !method.conversion and self.facts.builtins[expr.id] != .any_require,
            else => true,
        };
    }

    const Mode = enum { mentions, releases };

    fn children(self: *Analyzer, node: anytype, scope_span: ?Span, comptime mode: Mode) Error!void {
        switch (@typeInfo(@TypeOf(node))) {
            .pointer => |pointer| switch (pointer.size) {
                .slice => if (pointer.child != u8) for (node) |item| try self.children(item, scope_span, mode),
                .one => if (pointer.child == ast.Expr) {
                    try self.expression(node, scope_span, mode);
                } else if (mode == .mentions and pointer.child == ast.Block) {
                    try self.scope(node.stmts, node.span);
                } else if (mode == .mentions and pointer.child == ast.Stmt) {
                    try self.statement(node, scope_span);
                },
                else => {},
            },
            .optional => if (node) |value| try self.children(value, scope_span, mode),
            .@"struct" => |info| inline for (info.field_names) |name| {
                try self.children(@field(node, name), scope_span, mode);
            },
            .@"union" => if (@typeInfo(@TypeOf(node)).@"union".tag_type != null) switch (node) {
                inline else => |value| try self.children(value, scope_span, mode),
            },
            else => {},
        }
    }
};

fn hasResources(facts: *const check.Facts) bool {
    for (facts.globals.items) |ty| if (tracks(ty)) return true;
    for (facts.entry_locals.items) |ty| if (tracks(ty)) return true;
    for (facts.funcs) |func| {
        for (func.locals.items) |ty| if (tracks(ty)) return true;
    }
    return false;
}

fn tracks(ty: Type) bool {
    return switch (ty) {
        .process_handle, .fs_root, .fs_lock, .fs_file, .sqlite_db, .ssh_session, .net_job, .tcp_listener, .tcp_connection, .udp_socket, .http_stream => true,
        else => false,
    };
}

fn statementValue(stmt: *const ast.Stmt) ?*const ast.Expr {
    return switch (stmt.kind) {
        .expr, .break_value, .exit => |value| value,
        .let => |binding| if (binding.constant) null else binding.value,
        .assign => |assignment| assignment.value,
        .env_assign => |assignment| assignment.value,
        .@"return" => |value| value,
        .yield => |yield| yield.value,
        .assert => |assertion| assertion.cond,
        else => null,
    };
}

fn unparen(expr: *const ast.Expr) *const ast.Expr {
    var inner = expr;
    while (inner.kind == .paren) inner = inner.kind.paren;
    return inner;
}

fn bareName(expr: *const ast.Expr) ?*const ast.Expr {
    const inner = unparen(expr);
    return if (inner.kind == .name) inner else null;
}
