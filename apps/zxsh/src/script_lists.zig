//! The empty lists a script binds outside functions. One without a written type
//! takes it from any use in the script, so the script is checked again with the
//! types its uses fix, and a list that nothing fills is refused where it is used.
const std = @import("std");
const ast = @import("ast.zig");
const check = @import("check.zig");
const diag = @import("diag.zig");
const Span = @import("source.zig").Span;
const Type = @import("types.zig").Type;

/// What the passes over one script share.
pub const Lists = struct {
    pass: enum { find, probe, report } = .find,
    /// The empty list literals outside functions that nothing beside them types.
    literals: std.ArrayList(u32) = .empty,
    /// Those that the initializer of a binding holds.
    bound: std.AutoHashMapUnmanaged(u32, void) = .empty,
    /// The type of each literal whose element type a use fixes.
    types: std.AutoHashMapUnmanaged(u32, Type) = .empty,
};

pub const concrete_receiver = "this list method requires a concrete receiver type";

/// The refusal of the empty list at `literal`, whose element type `uses` need.
pub fn untypedAt(literal: Span, uses: []const diag.Secondary) diag.Diagnostic {
    return .{
        .code = "check.local-inference",
        .message = "local type needs an annotation",
        .span = literal,
        .label = "no unique concrete type is established for this initializer",
        .secondary = uses,
        .note = "give the empty list the intended element type where it is created, for example `let values: List[Int] = []`",
    };
}

const Origin = struct {
    literal: Span,
    bound: enum { none, binding, loop_item, exported } = .none,
};

/// Reports each list without an element type at its first use that needs one.
pub const Uses = struct {
    arena: std.mem.Allocator,
    facts: *const check.Facts,
    diags: *diag.List,
    bindings: std.AutoHashMapUnmanaged(check.Ref, Origin) = .empty,
    reported: std.AutoArrayHashMapUnmanaged(Span, void) = .empty,

    pub const Error = error{OutOfMemory};
    const concrete_element = "this use requires a concrete element type";

    pub fn visit(self: *Uses, stmts: []const *ast.Stmt) Error!void {
        for (stmts) |stmt| if (stmt.kind != .func and stmt.kind != .type_decl) try self.visitStmt(stmt);
    }

    fn untyped(self: *const Uses, ty: Type) bool {
        return switch (self.facts.table.desc(ty)) {
            .list => |item| self.facts.table.desc(item) == .variable or self.untyped(item),
            .record => |fields| for (fields) |field| {
                if (self.untyped(field.ty)) break true;
            } else false,
            else => false,
        };
    }

    /// The list whose element type the value of `expression` lacks.
    fn origin(self: *const Uses, expression: *const ast.Expr) ?Origin {
        if (expression.kind == .paren) return self.origin(expression.kind.paren);
        if (!self.untyped(self.facts.types[expression.id])) return null;
        switch (expression.kind) {
            .list => |items| {
                if (items.len == 0) return .{ .literal = expression.span };
                return self.firstOrigin(items);
            },
            .spread => |inner| return self.origin(inner),
            .record => |fields| return for (fields) |field| {
                if (self.origin(field.value)) |found| break found;
            } else null,
            .record_spread, .record_update => |entries| return for (entries) |entry| {
                if (self.origin(entry.expression())) |found| break found;
            } else null,
            .name => return self.bindings.get(self.facts.refs[expression.id]),
            .if_expr => |conditional| {
                const first = self.tailOrigin(conditional.then) orelse return null;
                return if (self.tailOrigin(conditional.otherwise) != null) first else null;
            },
            .scalar_match => |match| {
                var first: ?Origin = null;
                for (match.arms) |arm| {
                    const found = self.origin(arm.value) orelse return null;
                    if (first == null) first = found;
                }
                return first;
            },
            .block => |block| return self.tailOrigin(block),
            .field => |field| return self.origin(field.target),
            .index => |index| return self.origin(index.target),
            .slice => |slice| return self.origin(slice.target),
            .@"try" => |inner| return self.origin(inner),
            .binary => |binary| return self.origin(binary.lhs) orelse self.origin(binary.rhs),
            .method => |method| return self.origin(method.receiver) orelse self.firstOrigin(method.args),
            .call => |call| return self.firstOrigin(call.args),
            else => return null,
        }
    }

    fn firstOrigin(self: *const Uses, expressions: []const *ast.Expr) ?Origin {
        return for (expressions) |expression| {
            if (self.origin(expression)) |found| break found;
        } else null;
    }

    fn tailOrigin(self: *const Uses, block: *const ast.Block) ?Origin {
        if (block.stmts.len == 0) return null;
        const tail = block.stmts[block.stmts.len - 1];
        return if (tail.kind == .expr) self.origin(tail.kind.expr) else null;
    }

    fn report(self: *Uses, found: Origin, at: Span, reason: []const u8) Error!void {
        const entry = try self.reported.getOrPut(self.arena, found.literal);
        if (entry.found_existing) return;
        try self.diags.add(untypedAt(found.literal, try self.arena.dupe(diag.Secondary, &.{.{ .span = at, .label = reason }})));
    }

    fn bind(self: *Uses, stmt: *const ast.Stmt, found: ?Origin, bound: @FieldType(Origin, "bound")) Error!void {
        var kept = found orelse return;
        const ref = self.facts.bindings.get(stmt) orelse return;
        if (kept.bound == .none) kept.bound = bound;
        try self.bindings.put(self.arena, ref, kept);
    }

    fn visitStmt(self: *Uses, stmt: *const ast.Stmt) Error!void {
        switch (stmt.kind) {
            .let => |binding| {
                try self.visitExpr(binding.value, true);
                if (binding.name != null) try self.bind(stmt, self.origin(binding.value), if (binding.exported) .exported else .binding);
            },
            .assign => |assignment| {
                if (assignment.target) |target| try self.visitExpr(target, true);
                try self.visitExpr(assignment.value, assignment.op == .set);
            },
            .@"for" => |loop| {
                const found = self.origin(loop.iterable);
                try self.visitExpr(loop.iterable, found == null or found.?.bound == .none);
                if (loop.binding == .name) try self.bind(stmt, found, .loop_item);
                try self.visitBlock(loop.body, false);
            },
            else => try self.visitChildren(stmt.kind),
        }
    }

    fn visitBlock(self: *Uses, block: *const ast.Block, tail_kept: bool) Error!void {
        for (block.stmts, 1..) |stmt, count| {
            if (tail_kept and count == block.stmts.len and stmt.kind == .expr) try self.visitExpr(stmt.kind.expr, true) else try self.visitStmt(stmt);
        }
    }

    /// `kept` says that the value only moves into a binding, a container or a
    /// branch, which needs no element type.
    fn visitExpr(self: *Uses, expression: *const ast.Expr, kept: bool) Error!void {
        if (expression.kind == .paren) return self.visitExpr(expression.kind.paren, kept);
        if (!kept) if (self.origin(expression)) |found| {
            if (found.bound == .binding or found.bound == .loop_item) try self.report(found, expression.span, concrete_element);
        };
        switch (expression.kind) {
            .list => |items| for (items) |item| {
                if (item.kind == .spread) try self.visitExpr(item.kind.spread, false) else try self.visitExpr(item, true);
            },
            .record => |fields| for (fields) |field| try self.visitExpr(field.value, true),
            .record_spread, .record_update => |entries| for (entries) |entry| try self.visitExpr(entry.expression(), true),
            .if_expr => |conditional| {
                try self.visitExpr(conditional.cond, false);
                try self.visitBlock(conditional.then, true);
                try self.visitBlock(conditional.otherwise, true);
            },
            .scalar_match => |match| {
                try self.visitExpr(match.subject, false);
                for (match.arms) |arm| {
                    if (arm.guard) |guard| try self.visitExpr(guard, false);
                    try self.visitExpr(arm.value, true);
                }
            },
            .block => |block| try self.visitBlock(block, true),
            .binary => |binary| for ([_]*const ast.Expr{ binary.lhs, binary.rhs }) |operand| {
                try self.visitExpr(operand, false);
                if (binary.op != .add) continue;
                if (self.origin(operand)) |found| if (found.bound == .exported) try self.report(found, operand.span, concrete_element);
            },
            .field => |field| try self.visitExpr(field.target, true),
            .index => |index| {
                try self.visitExpr(index.target, true);
                try self.visitExpr(index.index, false);
            },
            .method => |method| {
                if (self.origin(method.receiver)) |found| {
                    const list_method = for ([_][]const u8{ "len", "is_empty", "join", "push", "extend" }) |name| {
                        if (std.mem.eql(u8, method.name, name)) break true;
                    } else false;
                    if (found.bound != .none or list_method) try self.report(found, expression.span, concrete_receiver);
                }
                try self.visitExpr(method.receiver, true);
                for (method.args) |argument| try self.visitExpr(argument, false);
                for (method.named) |argument| try self.visitExpr(argument.value, false);
            },
            else => try self.visitChildren(expression.kind),
        }
    }

    fn visitChildren(self: *Uses, value: anytype) Error!void {
        const T = @TypeOf(value);
        if (T == *ast.Expr or T == *const ast.Expr) return self.visitExpr(value, false);
        if (T == *ast.Block or T == *const ast.Block) return self.visitBlock(value, false);
        if (T == *ast.Stmt or T == *const ast.Stmt) return self.visitStmt(value);
        if (T == *ast.TypeExpr or T == *const ast.TypeExpr or T == *ast.Func) return;
        switch (@typeInfo(T)) {
            .pointer => |pointer| if (pointer.size == .slice and pointer.child != u8) {
                for (value) |child| try self.visitChildren(child);
            },
            .optional => if (value) |child| try self.visitChildren(child),
            .@"struct" => |structure| inline for (structure.field_names) |field| try self.visitChildren(@field(value, field)),
            .@"union" => |info| if (info.tag_type != null) switch (value) {
                inline else => |child| try self.visitChildren(child),
            },
            else => {},
        }
    }
};
