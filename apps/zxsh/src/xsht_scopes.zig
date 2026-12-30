//! The names that a file binds, scope by scope, as Rust's `xsht lint` walks
//! them. `lint.shadowing` reports a binding with a name of an outer scope,
//! functions and types of the file included, and `lint.unused-local` one that
//! nothing in its scope names.
const std = @import("std");
const syntax = @import("xsht_syntax.zig");
const Span = syntax.Span;

pub const Local = struct {
    name: []const u8,
    span: Span,
    report: bool,
    /// Bound by `let` or `var` with a plain name, and `span` is the statement.
    statement: bool = false,
    used: bool = false,
};

/// One finding, in the order of the walk. `at` is where the walk stood: the end
/// of the last statement or expression that it went through.
pub const Finding = struct { at: usize, what: union(enum) { shadowing: Span, unused: Local } };

/// What the bindings of `source` give. A text that the reader refuses gives
/// nothing.
pub fn collect(arena: std.mem.Allocator, source: []const u8) error{OutOfMemory}![]const Finding {
    const tree = syntax.parse(arena, source) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Unsupported => return &.{},
    };
    var walk: Walk = .{ .arena = arena, .source = source };
    try walk.scopes.append(arena, 0);
    for (tree.statements) |stmt| {
        const inner = if (stmt.kind == .@"export") stmt.kind.@"export" else stmt;
        switch (inner.kind) {
            .type_def => |def| {
                try walk.declare(def.name, stmt.span);
                if (def.body == .variants) for (def.body.variants) |variant| {
                    if (variant.fields.len == 0) try walk.variants.put(arena, variant.name, {});
                };
            },
            .function => |function| if (function.word != .@"test") {
                try walk.callables.put(arena, function.name, {});
                try walk.declare(function.name, stmt.span);
            },
            else => {},
        }
    }
    for (tree.statements) |stmt| {
        if (stmt.kind == .@"export") try walk.statement(stmt.kind.@"export", stmt.span, true) else try walk.statement(stmt, stmt.span, false);
    }
    return walk.found.items;
}

const Walk = struct {
    arena: std.mem.Allocator,
    source: []const u8,
    names: std.ArrayList(Local) = .empty,
    /// Where the names of each open scope start.
    scopes: std.ArrayList(usize) = .empty,
    /// The variants without a payload, which a pattern names and doesn't bind.
    variants: std.StringHashMapUnmanaged(void) = .empty,
    callables: std.StringHashMapUnmanaged(void) = .empty,
    found: std.ArrayList(Finding) = .empty,
    at: usize = 0,

    const Error = error{OutOfMemory};

    fn enter(self: *Walk) Error!void {
        try self.scopes.append(self.arena, self.names.items.len);
    }

    fn leave(self: *Walk) void {
        const open = self.scopes.pop().?;
        for (self.names.items[open..]) |local| {
            if (local.report and !local.used) self.found.appendAssumeCapacity(.{ .at = self.at, .what = .{ .unused = local } });
        }
        self.names.shrinkRetainingCapacity(open);
    }

    fn declare(self: *Walk, name: []const u8, span: Span) Error!void {
        try self.add(.{ .name = name, .span = span, .report = false });
    }

    fn define(self: *Walk, name: []const u8, span: Span) Error!void {
        try self.add(.{ .name = name, .span = span, .report = true });
    }

    fn add(self: *Walk, added: Local) Error!void {
        const open = self.scopes.items[self.scopes.items.len - 1];
        if (!std.mem.eql(u8, added.name, "_") and !std.mem.eql(u8, added.name, "args")) for (self.names.items[0..open]) |known| {
            if (std.mem.eql(u8, known.name, added.name)) {
                try self.found.append(self.arena, .{ .at = self.at, .what = .{ .shadowing = added.span } });
                break;
            }
        };
        var local = added;
        if (std.mem.eql(u8, added.name, "_")) local.report = false;
        for (self.names.items[open..]) |*known| if (std.mem.eql(u8, known.name, added.name)) {
            known.* = local;
            return;
        };
        try self.names.append(self.arena, local);
        // Every open name can become a finding when its scope ends.
        try self.found.ensureTotalCapacity(self.arena, self.found.items.len + self.names.items.len);
    }

    /// Something names the innermost binding of `name`.
    fn use(self: *Walk, name: []const u8) void {
        var index = self.names.items.len;
        while (index != 0) {
            index -= 1;
            const local = &self.names.items[index];
            if (!std.mem.eql(u8, local.name, name)) continue;
            local.used = true;
            return;
        }
    }

    fn useTarget(self: *Walk, target: *const syntax.AssignTarget) Error!void {
        switch (target.*) {
            .name => |name| self.use(name),
            .env => {},
            .field => |field| try self.useTarget(field.base),
            .index => |index| {
                try self.useTarget(index.base);
                try self.children(index.index);
            },
        }
    }

    /// A word of a command that isn't `run` names a binding by its first
    /// part, as in `print name.field`.
    fn useWord(self: *Walk, word: syntax.Word) void {
        if (word.kind != .parts or word.kind.parts.len != 1 or word.kind.parts[0] != .bare) return;
        const text = word.kind.parts[0].bare;
        var parts = std.mem.splitScalar(u8, text, '.');
        while (parts.next()) |part| {
            if (part.len == 0 or !(std.ascii.isAlphabetic(part[0]) or part[0] == '_')) return;
            for (part) |byte| if (!std.ascii.isAlphanumeric(byte) and byte != '_') return;
        }
        self.use(text[0 .. std.mem.indexOfScalar(u8, text, '.') orelse text.len]);
    }

    /// The place of a name that the reader took out of the text.
    fn place(self: *const Walk, name: []const u8, end: ?usize) Span {
        const start = @intFromPtr(name.ptr) - @intFromPtr(self.source.ptr);
        return .{ .start = @intCast(start), .end = @intCast(end orelse start + name.len) };
    }

    fn bind(self: *Walk, target: *const syntax.Target, span: Span) Error!void {
        switch (target.kind) {
            .name => |name| try self.define(name, span),
            .record => |record| for (record.fields) |field| try self.bind(field.target, self.place(field.name, field.target.span.end)),
        }
    }

    fn statement(self: *Walk, stmt: *const syntax.Stmt, span: Span, exported: bool) Error!void {
        defer self.at = span.end;
        switch (stmt.kind) {
            .type_def => {},
            .binding => |binding| {
                try self.children(binding.value);
                if (binding.target.kind == .name)
                    try self.add(.{ .name = binding.target.kind.name, .span = span, .report = true, .statement = true })
                else
                    try self.bind(binding.target, span);
            },
            .assign => |assignment| {
                try self.children(assignment.value);
                try self.useTarget(assignment.target);
            },
            .tail_name => |name| self.use(name),
            .command => |command| {
                if (command.kind == .call) for (command.kind.call.args) |word| self.useWord(word);
                try self.children(command.kind);
            },
            .guard_let => |guard| {
                try self.children(guard.value);
                try self.bind(guard.target, span);
                try self.children(guard.else_block);
            },
            .function => |function| {
                try self.enter();
                defer self.leave();
                for (function.params) |param| {
                    if (param.default) |default| try self.children(default);
                    // Exported parameter names are part of named calls.
                    if (exported and self.callables.contains(param.name)) {
                        const hidden = self.found.items.len;
                        try self.define(param.name, self.place(param.name, null));
                        self.found.shrinkRetainingCapacity(hidden);
                        continue;
                    }
                    const end = if (param.default) |default| default.span.end else if (param.annotation) |ty| ty.span.end else null;
                    var span_of = self.place(param.name, end);
                    if (param.rest) span_of.start = std.mem.lastIndexOf(u8, self.source[0..span_of.start], "...") orelse span_of.start;
                    try self.define(param.name, span_of);
                }
                for (function.body.params) |name| try self.define(name, self.place(name, null));
                try self.statements(function.body.statements);
            },
            .@"if" => |choice| {
                for (choice.branches) |branch| try self.conditional(branch.condition, branch.block);
                if (choice.else_block) |block| try self.children(block);
            },
            .@"while" => |loop| try self.conditional(loop.condition, loop.block),
            .@"for" => |loop| {
                try self.children(loop.iter);
                try self.enter();
                defer self.leave();
                try self.bind(loop.target, span);
                try self.statements(loop.block.statements);
            },
            .for_index => |loop| {
                try self.children(loop.source);
                try self.enter();
                defer self.leave();
                try self.bind(loop.index, span);
                try self.bind(loop.item, span);
                try self.statements(loop.body.statements);
            },
            .atomically => |form| {
                try self.children(form.dest);
                try self.enter();
                defer self.leave();
                if (form.name.kind == .name) try self.declare(form.name.kind.name, span) else try self.bind(form.name, span);
                try self.children(form.body);
            },
            .match => |match| {
                try self.children(match.value);
                for (match.arms) |arm| {
                    try self.enter();
                    defer self.leave();
                    try self.pattern(arm.pattern);
                    if (arm.guard) |guard| try self.children(guard);
                    try self.statements(arm.block.statements);
                }
            },
            else => try self.children(stmt.kind),
        }
    }

    fn statements(self: *Walk, items: []const *syntax.Stmt) Error!void {
        for (items) |stmt| try self.statement(stmt, stmt.span, false);
    }

    fn conditional(self: *Walk, condition: *const syntax.Expr, block: *const syntax.Block) Error!void {
        if (condition.kind != .pattern_condition) {
            try self.children(condition);
            return self.children(block);
        }
        try self.children(condition.kind.pattern_condition.value);
        try self.enter();
        defer self.leave();
        try self.pattern(condition.kind.pattern_condition.pattern);
        try self.statements(block.statements);
    }

    fn expression(self: *Walk, expr: *const syntax.Expr) Error!void {
        defer self.at = expr.span.end;
        switch (expr.kind) {
            .ident => |name| self.use(name),
            .tempdir_scope => |scope| if (scope.path) |path| {
                try self.children(path);
                // A body may reach a directory at a path the program chose
                // through that path.
                try self.enter();
                defer self.leave();
                for (scope.block.params) |name| try self.declare(name, self.place(name, null));
                try self.statements(scope.block.statements);
            } else try self.children(scope.block),
            .pattern_condition => |condition| return self.children(condition.value),
            .@"if" => |choice| {
                for (choice.branches) |branch| {
                    if (branch.condition.kind != .pattern_condition) {
                        try self.children(branch.condition);
                        try self.children(branch.value);
                        continue;
                    }
                    try self.children(branch.condition.kind.pattern_condition.value);
                    try self.enter();
                    defer self.leave();
                    try self.pattern(branch.condition.kind.pattern_condition.pattern);
                    try self.children(branch.value);
                }
                return self.children(choice.else_value);
            },
            .match => |match| {
                try self.children(match.value);
                for (match.arms) |arm| {
                    try self.enter();
                    defer self.leave();
                    try self.pattern(arm.pattern);
                    if (arm.guard) |guard| try self.children(guard);
                    try self.children(arm.value);
                }
            },
            .pattern_test => |condition| {
                try self.children(condition.value);
                try self.enter();
                defer self.leave();
                try self.testPattern(condition.pattern);
            },
            .list_comp => |comprehension| {
                const depth = try self.qualifiers(comprehension.qualifiers);
                defer for (0..depth) |_| self.leave();
                try self.children(comprehension.expr);
            },
            .map_comp => |comprehension| {
                const depth = try self.qualifiers(comprehension.qualifiers);
                defer for (0..depth) |_| self.leave();
                try self.children(comprehension.key);
                try self.children(comprehension.value);
            },
            .retry => |retry| {
                if (retry.pattern) |selector| try self.pattern(selector);
                try self.children(retry.delays);
                try self.children(retry.block);
            },
            else => try self.children(expr.kind),
        }
    }

    fn qualifiers(self: *Walk, items: []const syntax.Qualifier) Error!usize {
        var depth: usize = 0;
        for (items) |item| switch (item.kind) {
            .@"if" => |condition| try self.children(condition),
            .@"for" => |loop| {
                try self.children(loop.iter);
                try self.enter();
                depth += 1;
                const first = self.names.items.len;
                try self.bind(loop.target, item.span);
                for (self.names.items[first..]) |*local| local.report = false;
            },
        };
        return depth;
    }

    /// What stands after `is`, where a name alone is a type or a variant.
    fn testPattern(self: *Walk, item: *const syntax.Pattern) Error!void {
        switch (item.kind) {
            .name, .text => {},
            .group => |inner| try self.testPattern(inner),
            .alternation => |choices| for (choices) |choice| try self.testPattern(choice),
            else => try self.pattern(item),
        }
    }

    fn pattern(self: *Walk, item: *const syntax.Pattern) Error!void {
        switch (item.kind) {
            .group => |inner| try self.pattern(inner),
            .alias => |alias| {
                try self.pattern(alias.pattern);
                try self.define(alias.name, self.place(alias.name, null));
            },
            // A dotted name is a variant of an error family.
            .name => |name| if (!self.variants.contains(name) and std.mem.indexOfScalar(u8, name, '.') == null) try self.define(name, item.span),
            .type => |binding| if (binding.binding) |name| try self.define(name, item.span),
            .record => |record| for (record.fields) |field| try self.pattern(field.pattern),
            .variant => |variant| for (variant.fields) |field| try self.pattern(field.pattern),
            .list => |list| {
                for (list.elements) |element| try self.pattern(element);
                if (list.rest) |rest| try self.pattern(rest);
            },
            .alternation => |choices| {
                const open = self.names.items.len;
                for (choices[1..]) |choice| {
                    try self.pattern(choice);
                    self.names.shrinkRetainingCapacity(open);
                }
                try self.pattern(choices[0]);
            },
            .constructor => |constructor| if (constructor.arg) |arg| try self.pattern(arg),
            .tuple => |items| for (items) |inner| try self.pattern(inner),
            .text => try self.textHoles(item.span),
            .wildcard, .literal, .facet => {},
        }
    }

    /// Text patterns define names only within actual, unescaped holes.
    fn textHoles(self: *Walk, span: Span) Error!void {
        const text = self.source[span.start..span.end];
        var index: usize = 0;
        while (index < text.len) {
            const c = text[index];
            if (c == '\\') {
                if (index + 1 < text.len and text[index + 1] == 'x') {
                    index = @min(index + 4, text.len);
                } else if (index + 2 < text.len and text[index + 1] == 'u' and text[index + 2] == '{') {
                    const close = std.mem.findScalarPos(u8, text, index + 3, '}') orelse return;
                    index = close + 1;
                } else index = @min(index + 2, text.len);
                continue;
            }
            if ((c == '{' or c == '}') and index + 1 < text.len and text[index + 1] == c) {
                index += 2;
                continue;
            }
            if (c != '{') {
                index += 1;
                continue;
            }
            const close = std.mem.findScalarPos(u8, text, index + 1, '}') orelse return;
            const hole = text[index + 1 .. close];
            const name_end = std.mem.findScalar(u8, hole, ':') orelse hole.len;
            const head = hole[0..name_end];
            const name = std.mem.trim(u8, head, " \t\r\n");
            if (name.len != 0 and !std.mem.eql(u8, name, "_")) {
                const start = span.start + index + 1 + (@intFromPtr(name.ptr) - @intFromPtr(head.ptr));
                var lex = @import("lexer.zig").Lexer.init(self.source, @intCast(start), @intCast(start + name.len));
                const token = lex.next();
                if (token.tag == .ident and lex.next().tag == .eof) try self.define(name, .{ .start = @intCast(start), .end = @intCast(start + name.len) });
            }
            index = close + 1;
        }
    }

    /// Goes through everything that `value` holds.
    fn children(self: *Walk, value: anytype) Error!void {
        const T = @TypeOf(value);
        switch (T) {
            *syntax.Stmt, *const syntax.Stmt => return self.statement(value, value.span, false),
            *syntax.Expr, *const syntax.Expr => return self.expression(value),
            *syntax.Block, *const syntax.Block => {
                try self.enter();
                defer self.leave();
                for (value.params) |name| try self.define(name, self.place(name, null));
                return self.statements(value.statements);
            },
            *syntax.Type => return,
            syntax.Field => if (value.kind == .shorthand) return self.use(value.kind.shorthand),
            syntax.Word => if (value.kind == .splice_name) return self.use(value.kind.splice_name),
            syntax.Arg => if (value.kind == .named and value.kind.named.value == null) return self.use(value.kind.named.name),
            syntax.Run.Assignment => self.useWord(value.value),
            else => {},
        }
        switch (@typeInfo(T)) {
            .pointer => |pointer| if (pointer.size == .slice) {
                if (pointer.child != u8) for (value) |item| try self.children(item);
            } else if (pointer.child != syntax.StageInfo) try self.children(value.*),
            .optional => if (value) |inner| try self.children(inner),
            .@"struct" => |info| inline for (info.field_names) |name| try self.children(@field(value, name)),
            .@"union" => switch (value) {
                inline else => |payload| try self.children(payload),
            },
            else => {},
        }
    }
};
