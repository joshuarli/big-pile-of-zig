const std = @import("std");
const ast = @import("ast.zig");
const zxsh = @import("zxsh.zig");
const fmt = @import("xsht_format.zig");
const Span = @import("source.zig").Span;
const Edit = zxsh.diag.SourceEdit;

pub const Findings = struct {
    arena: std.mem.Allocator,
    source: zxsh.Source,
    analysis: *const zxsh.Analysis,
    infer_returns: bool,
    visited: []bool,
    diagnostics: std.ArrayList(zxsh.diag.Diagnostic) = .empty,

    pub fn collect(arena: std.mem.Allocator, source: zxsh.Source, analysis: *const zxsh.Analysis, infer_returns: bool) ![]zxsh.diag.Diagnostic {
        const visited = try arena.alloc(bool, analysis.facts.types.len);
        @memset(visited, false);
        var self: Findings = .{ .arena = arena, .source = source, .analysis = analysis, .infer_returns = infer_returns, .visited = visited };
        try self.visit(analysis.entry.stmts);
        return self.diagnostics.items;
    }

    fn add(self: *Findings, code: []const u8, message: []const u8, label: []const u8, at: Span, edit: ?Edit) !void {
        try self.diagnostics.append(self.arena, .{ .severity = .warn, .code = code, .message = message, .label = label, .span = at, .fix_edit = edit, .primary_marker = '-' });
    }

    fn visit(self: *Findings, value: anytype) error{ OutOfMemory, WriteFailed }!void {
        const T = @TypeOf(value);
        if (T == *ast.Expr or T == *const ast.Expr) {
            if (self.visited[value.id]) return;
            self.visited[value.id] = true;
            switch (value.kind) {
                .result_match_values => |m| if (m.arms.len == 2 and m.arms[0].pattern != m.arms[1].pattern and m.arms[1].binding == null) {
                    const a = m.arms[0];
                    const b = m.arms[1];
                    try self.match(value.span, m.value, a.span, a.binding != null, a.value, b.value);
                },
                .scalar_match => |m| if (!m.pattern_condition and m.arms.len == 2) {
                    const a = m.arms[0];
                    const b = m.arms[1];
                    if (a.constructor != null and b.wildcard and a.guard == null and b.guard == null and
                        a.error_fields == null and a.error_literals.len == 0 and a.structural_pattern == null and
                        a.alias == null and a.alternatives.len == 0)
                        try self.match(value.span, m.subject, a.constructor.?.span, a.binding != null, a.value, b.value);
                },
                else => {},
            }
        } else if (T == *ast.Stmt or T == *const ast.Stmt) {
            try self.statement(value);
            if (value.kind == .result_match) {
                const m = value.kind.result_match;
                try self.visit(m.value);
                try self.visit(m.success);
                try self.visit(m.failure);
                return;
            }
        } else if (T == ast.NamedArg) {
            if (value.value.shorthand_span == null and value.value.kind == .name and std.mem.eql(u8, value.name, value.value.kind.name)) {
                const edit: ?Edit = if (fmt.containsComment(self.source.slice(value.span))) null else .{
                    .span = value.span,
                    .replacement = try std.fmt.allocPrint(self.arena, "{s}:", .{value.name}),
                };
                try self.add("lint.prefer-named-argument-pun", "named argument repeats its value's name", "use the lexical named-argument shorthand", value.span, edit);
            }
        }
        switch (@typeInfo(T)) {
            .pointer => |pointer| switch (pointer.size) {
                .one => try self.visit(value.*),
                .slice => if (pointer.child != u8) {
                    for (value) |child| try self.visit(child);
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
    }

    fn match(self: *Findings, at: Span, subject: *const ast.Expr, pattern: Span, binds: bool, yes: *const ast.Expr, no: *const ast.Expr) !void {
        switch (self.analysis.facts.table.desc(self.analysis.facts.types[subject.id])) {
            .result, .typed_result => {},
            else => return,
        }
        const commented = fmt.containsComment(self.source.slice(at));
        if (yes.kind == .boolean and no.kind == .boolean) {
            if (yes.kind.boolean == no.kind.boolean) return;
            const edit: ?Edit = if (commented or binds) null else .{ .span = at, .replacement = try std.fmt.allocPrint(
                self.arena,
                "{s}({s} is {s})",
                .{ if (yes.kind.boolean) "" else "!", try self.patternSubject(subject), self.source.slice(pattern) },
            ) };
            try self.add("lint.boolean-pattern-test", "boolean match can use a pattern test", "test the selected pattern with `is`", at, edit);
        } else if (binds) {
            try self.conditional(at, subject, pattern, yes.span, no.span, commented);
        }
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

    fn conditional(self: *Findings, at: Span, subject: *const ast.Expr, pattern: Span, yes: Span, no: Span, commented: bool) !void {
        const edit: ?Edit = if (commented) null else .{ .span = at, .replacement = try std.fmt.allocPrint(self.arena, "if let {s} = {s} {s} else {s}", .{
            self.source.slice(pattern), self.source.slice(subject.span), try self.braced(yes), try self.braced(no),
        }) };
        try self.add("lint.pattern-conditional", "two-arm match can use a pattern conditional", "bind the selected pattern with `if let`", at, edit);
    }

    fn statement(self: *Findings, stmt: *const ast.Stmt) !void {
        switch (stmt.kind) {
            .@"if" => |branch| {
                if (branch.otherwise != null or branch.comprehension_filter != null or branch.cond.kind != .boolean or !branch.cond.kind.boolean) return;
                if (!std.mem.startsWith(u8, self.source.slice(stmt.span), "if ") or stmt.span.start >= branch.then.span.start) return;
                const head: Span = .{ .start = stmt.span.start, .end = branch.then.span.start };
                if (fmt.containsComment(self.source.slice(head))) return;
                try self.add("lint.lexical-block", "use a lexical block for an unconditional scope", "retain the block's binding and cleanup scope", stmt.span, .{ .span = head, .replacement = "" });
            },
            .result_match => |m| {
                if (m.error_binding != null or m.error_pattern != null or std.mem.eql(u8, m.success_name, "_")) return;
                const pattern = m.success_pattern_span orelse return;
                if (pattern.start > m.failure_pattern_span.start) return;
                try self.conditional(stmt.span, m.value, pattern, m.success.span, m.failure.span, fmt.containsComment(self.source.slice(stmt.span)));
            },
            .let => |b| {
                const ty = b.ty orelse return;
                if (b.value.kind == .record) {
                    try self.record(ty, b.value);
                } else if (b.constant and b.name != null and ty.module == null and !ty.optional and ty.args.len == 0) {
                    const name: []const u8 = switch (b.value.kind) {
                        .int => "Int",
                        .boolean => "Bool",
                        .string => "Str",
                        else => return,
                    };
                    if (!std.mem.eql(u8, ty.name, name)) return;
                    const span: Span = .{ .start = b.name_span.end, .end = ty.span.end };
                    if (!fmt.containsComment(self.source.slice(span)))
                        try self.add("lint.needless-annotation", "needless type annotation", "this type annotation is redundant with the initializer", ty.span, .{ .span = span, .replacement = "" });
                }
            },
            .func => |f| {
                if (!self.infer_returns or f.exported or f.kind != .pure) return;
                const ret = f.ret orelse return;
                if (ret.module != null or ret.args.len != 0 or ret.optional or self.analysis.facts.func_index.get(f) == null) return;
                if (!std.mem.eql(u8, ret.name, "Str") and !std.mem.eql(u8, ret.name, "Int") and !std.mem.eql(u8, ret.name, "Bool")) return;
                const before = self.source.text[stmt.span.start..ret.span.start];
                const arrow = std.mem.lastIndexOf(u8, before, "->") orelse return;
                const start = stmt.span.start + std.mem.trimEnd(u8, before[0..arrow], " \t").len;
                const span: Span = .{ .start = @intCast(start), .end = ret.span.end };
                if (!fmt.containsComment(self.source.slice(span)))
                    try self.add("lint.prefer-inferred-pure-return", "private pure return type can be inferred exactly", "infer the private pure return", ret.span, .{ .span = span, .replacement = "" });
            },
            else => {},
        }
    }

    fn record(self: *Findings, ty: *const ast.TypeExpr, value: *const ast.Expr) !void {
        if (ty.module != null or ty.optional or ty.args.len != 0) return;
        const schema = for (self.analysis.entry.stmts) |stmt| {
            if (stmt.kind != .type_decl) continue;
            const decl = stmt.kind.type_decl;
            if (decl.parameters.len == 0 and std.mem.eql(u8, decl.name, ty.name)) break decl.value.record orelse return;
        } else return;
        var edit: ?Edit = null;
        if (!fmt.containsComment(self.source.slice(value.span)) and value.kind.record.len == schema.len) candidate: {
            var replacement: std.Io.Writer.Allocating = .init(self.arena);
            const out = &replacement.writer;
            try out.print("{s}(", .{ty.name});
            var count: usize = 0;
            for (value.kind.record, schema) |field, member| {
                if (field.path_tail.len != 0 or !std.mem.eql(u8, field.name, member.name)) break :candidate;
                if (member.default) |default| {
                    if (field.value.kind == .boolean and default.kind == .boolean and field.value.kind.boolean == default.kind.boolean) continue;
                }
                if (count != 0) try out.writeAll(", ");
                count += 1;
                try out.print("{s}:", .{field.name});
                if (field.value.kind != .name or !std.mem.eql(u8, field.name, field.value.kind.name))
                    try out.print(" {s}", .{self.source.slice(field.value.span)});
            }
            try out.writeByte(')');
            edit = .{ .span = value.span, .replacement = replacement.written() };
        }
        try self.add("lint.prefer-record-constructor", "schema record can use its named constructor", "construct the declared schema", value.span, edit);
    }
};
