//! The checker decides names, types, purity and grouping for the whole
//! program before anything runs, and publishes those decisions as facts that
//! lowering consumes without repeating them.

const std = @import("std");
const ast = @import("ast.zig");
const diag = @import("diag.zig");
const Source = @import("source.zig").Source;
const Span = @import("source.zig").Span;

pub const Type = enum(u8) {
    unit,
    int,
    bool,
    str,
    list_str,
    /// Assigned after a reported error so one mistake is reported once.
    poison,

    pub fn name(t: Type) []const u8 {
        return switch (t) {
            .unit => "Unit",
            .int => "Int",
            .bool => "Bool",
            .str => "Str",
            .list_str => "List[Str]",
            .poison => "<error>",
        };
    }

    pub fn displayable(t: Type) bool {
        return t == .int or t == .bool or t == .str;
    }
};

pub const Ref = union(enum) {
    local: u32,
    global: u32,
};

pub const FuncInfo = struct {
    decl: *const ast.Func,
    params: []const Type,
    ret: Type,
    /// Every local binding the body declares, parameters first.
    locals: std.ArrayList(Type) = .empty,
};

pub const Facts = struct {
    types: []Type,
    refs: []Ref,
    /// Index into `funcs` for each call expression.
    calls: []u32,
    bindings: std.AutoHashMapUnmanaged(*const ast.Stmt, Ref) = .empty,
    func_index: std.AutoHashMapUnmanaged(*const ast.Func, u32) = .empty,
    funcs: []FuncInfo,
    globals: std.ArrayList(Type) = .empty,
    entry_locals: std.ArrayList(Type) = .empty,
    /// The final top-level statement is an `Int` that becomes the exit status.
    exit_value: bool = false,
    /// `if` statements in value position: a body's tail, which XSH reads as
    /// an `if` expression.
    value_ifs: std.AutoHashMapUnmanaged(*const ast.Stmt, Type) = .empty,
};

/// The predeclared script argument list is always global 0.
pub const args_global: u32 = 0;

pub fn check(arena: std.mem.Allocator, source: Source, program: ast.Program, diags: *diag.List) error{OutOfMemory}!Facts {
    var c: Checker = .{
        .arena = arena,
        .source = source,
        .diags = diags,
        .facts = .{
            .types = try arena.alloc(Type, program.expr_count),
            .refs = try arena.alloc(Ref, program.expr_count),
            .calls = try arena.alloc(u32, program.expr_count),
            .funcs = &.{},
        },
    };
    @memset(c.facts.types, .poison);
    try c.run(program);
    return c.facts;
}

const Binding = struct {
    name: []const u8,
    ref: Ref,
    ty: Type,
    mutable: bool,
};

const Context = struct {
    kind: enum { entry, pure, proc },
    func: ?u32,
    ret: Type,
    loops: u32 = 0,
};

const Checker = struct {
    arena: std.mem.Allocator,
    source: Source,
    diags: *diag.List,
    facts: Facts,
    scopes: std.ArrayList(std.ArrayList(Binding)) = .empty,
    funcs_by_name: std.StringHashMapUnmanaged(u32) = .empty,
    ctx: Context = .{ .kind = .entry, .func = null, .ret = .unit },

    fn run(self: *Checker, program: ast.Program) error{OutOfMemory}!void {
        var funcs: std.ArrayList(FuncInfo) = .empty;
        for (program.stmts) |stmt| {
            const func = switch (stmt.kind) {
                .func => |f| f,
                else => continue,
            };
            const index: u32 = @intCast(funcs.items.len);
            if (self.funcs_by_name.contains(func.name)) {
                try self.err("check.duplicate-name", "duplicate name in scope", func.name_span, "duplicate name in scope");
                continue;
            }
            try self.funcs_by_name.put(self.arena, func.name, index);
            try self.facts.func_index.put(self.arena, func, index);
            const params = try self.arena.alloc(Type, func.params.len);
            for (func.params, params) |param, *slot| slot.* = try self.resolveType(param.ty);
            const ret = if (func.ret) |r| try self.resolveType(r) else .unit;
            try funcs.append(self.arena, .{ .decl = func, .params = params, .ret = ret });
        }
        self.facts.funcs = funcs.items;

        try self.pushScope();
        try self.facts.globals.append(self.arena, .list_str);
        try self.scopes.items[0].append(self.arena, .{ .name = "args", .ref = .{ .global = args_global }, .ty = .list_str, .mutable = false });

        for (program.stmts, 0..) |stmt, i| {
            const last = i + 1 == program.stmts.len;
            if (stmt.kind == .func) {
                try self.checkFunc(stmt.kind.func);
                continue;
            }
            if (last and stmt.kind == .expr) {
                const ty = try self.checkExpr(stmt.kind.expr);
                if (ty == .int) {
                    self.facts.exit_value = true;
                    continue;
                }
                try self.statementValue(stmt.kind.expr, ty);
                continue;
            }
            try self.checkStmt(stmt);
        }
    }

    // Diagnostics ------------------------------------------------------------

    fn err(self: *Checker, code: []const u8, message: []const u8, span: Span, label: []const u8) error{OutOfMemory}!void {
        try self.diags.add(.{ .code = code, .message = message, .span = span, .label = label });
    }

    fn unsupported(self: *Checker, span: Span, what: []const u8) error{OutOfMemory}!void {
        const message = try self.diags.fmt("{s} is not supported by zxsh yet", .{what});
        try self.err("zxsh.unsupported", message, span, "unsupported");
    }

    fn mismatch(self: *Checker, span: Span, expected: Type, found: Type) error{OutOfMemory}!void {
        if (expected == .poison or found == .poison or expected == found) return;
        const label = try self.diags.fmt("expected {s}, found {s}", .{ expected.name(), found.name() });
        try self.err("check.type-mismatch", "type mismatch", span, label);
    }

    // Scopes -----------------------------------------------------------------

    fn pushScope(self: *Checker) error{OutOfMemory}!void {
        try self.scopes.append(self.arena, .empty);
    }

    fn popScope(self: *Checker) void {
        _ = self.scopes.pop();
    }

    fn lookup(self: *Checker, name: []const u8) ?Binding {
        var i = self.scopes.items.len;
        while (i > 0) {
            i -= 1;
            const scope = self.scopes.items[i].items;
            var j = scope.len;
            while (j > 0) {
                j -= 1;
                if (std.mem.eql(u8, scope[j].name, name)) return scope[j];
            }
        }
        return null;
    }

    fn declare(self: *Checker, name: []const u8, ty: Type, mutable: bool, span: Span) error{OutOfMemory}!Ref {
        const scope = &self.scopes.items[self.scopes.items.len - 1];
        for (scope.items) |b| {
            if (std.mem.eql(u8, b.name, name)) {
                try self.err("check.duplicate-name", "duplicate name in scope", span, "duplicate name in scope");
                break;
            }
        }
        const ref: Ref = if (self.ctx.kind == .entry and self.scopes.items.len == 1) blk: {
            const index: u32 = @intCast(self.facts.globals.items.len);
            try self.facts.globals.append(self.arena, ty);
            break :blk .{ .global = index };
        } else .{ .local = try self.newLocal(ty) };
        try scope.append(self.arena, .{ .name = name, .ref = ref, .ty = ty, .mutable = mutable });
        return ref;
    }

    fn newLocal(self: *Checker, ty: Type) error{OutOfMemory}!u32 {
        const list = if (self.ctx.func) |f| &self.facts.funcs[f].locals else &self.facts.entry_locals;
        const index: u32 = @intCast(list.items.len);
        try list.append(self.arena, ty);
        return index;
    }

    fn resolveType(self: *Checker, t: *const ast.TypeExpr) error{OutOfMemory}!Type {
        const simple = [_]struct { []const u8, Type }{ .{ "Int", .int }, .{ "Bool", .bool }, .{ "Str", .str }, .{ "Unit", .unit } };
        if (t.args.len == 0) {
            for (simple) |entry| if (std.mem.eql(u8, t.name, entry[0])) return entry[1];
        }
        if (std.mem.eql(u8, t.name, "List") and t.args.len == 1 and t.args[0].args.len == 0 and
            std.mem.eql(u8, t.args[0].name, "Str"))
        {
            return .list_str;
        }
        if (isXshTypeName(t.name)) {
            try self.unsupported(t.span, "this type");
        } else {
            try self.err("check.unknown-type", "unknown type", t.span, "unknown type");
        }
        return .poison;
    }

    // Functions --------------------------------------------------------------

    fn checkFunc(self: *Checker, func: *const ast.Func) error{OutOfMemory}!void {
        const index = self.facts.func_index.get(func) orelse return;
        const info = &self.facts.funcs[index];
        const saved_ctx = self.ctx;
        const saved_scopes = self.scopes;
        defer {
            self.ctx = saved_ctx;
            self.scopes = saved_scopes;
        }
        self.ctx = .{ .kind = if (func.kind == .pure) .pure else .proc, .func = index, .ret = info.ret };
        // A body sees the globals declared before it, then its parameters.
        self.scopes = .empty;
        try self.pushScope();
        try self.scopes.items[0].appendSlice(self.arena, saved_scopes.items[0].items);
        try self.pushScope();
        for (func.params, info.params) |param, ty| {
            _ = try self.declare(param.name, ty, false, param.span);
        }
        try self.checkBody(func.body, info.ret);
    }

    fn checkBody(self: *Checker, body: *const ast.Block, ret: Type) error{OutOfMemory}!void {
        try self.pushScope();
        defer self.popScope();
        for (body.stmts, 0..) |stmt, i| {
            const last = i + 1 == body.stmts.len;
            if (last and ret != .unit and stmt.kind == .expr) {
                const ty = try self.checkExpr(stmt.kind.expr);
                try self.mismatch(stmt.kind.expr.span, ret, ty);
                continue;
            }
            if (last and ret != .unit and isValueIf(stmt)) {
                const ty = try self.ifValue(stmt);
                try self.mismatch(stmt.span, ret, ty);
                continue;
            }
            try self.checkStmt(stmt);
            if (last and ret != .unit and !alwaysReturns(stmt)) {
                try self.mismatch(stmt.span, ret, .unit);
            }
        }
        if (body.stmts.len == 0 and ret != .unit) try self.mismatch(body.span, ret, .unit);
    }

    // Statements -------------------------------------------------------------

    fn checkBlock(self: *Checker, block: *const ast.Block) error{OutOfMemory}!void {
        try self.pushScope();
        defer self.popScope();
        for (block.stmts) |stmt| try self.checkStmt(stmt);
    }

    fn statementValue(self: *Checker, e: *const ast.Expr, ty: Type) error{OutOfMemory}!void {
        switch (ty) {
            .unit, .poison => {},
            .bool => try self.diags.add(.{
                .code = "check.bool-statement",
                .message = "Bool expression statement is not an assertion",
                .span = e.span,
                .label = "use `assert <expr>` to assert it, or `let _ = <expr>` to discard it",
                .help = "insert `assert` -> assert ",
            }),
            else => try self.diags.add(.{
                .code = "check.ignored-result",
                .message = try self.diags.fmt("ignored `{s}` value", .{ty.name()}),
                .span = e.span,
                .label = "bind it, return it, or discard it with `let _ = ...`",
                .help = "discard with `let _ =` -> let _ = ",
            }),
        }
    }

    fn checkStmt(self: *Checker, stmt: *const ast.Stmt) error{OutOfMemory}!void {
        switch (stmt.kind) {
            .expr => |e| try self.statementValue(e, try self.checkExpr(e)),
            .let => |l| {
                var ty = try self.checkExpr(l.value);
                if (l.ty) |annotation| {
                    const declared = try self.resolveType(annotation);
                    try self.mismatch(l.value.span, declared, ty);
                    ty = declared;
                }
                if (ty == .unit) try self.unsupported(l.value.span, "binding a `Unit` value");
                if (l.name) |name| {
                    const ref = try self.declare(name, ty, l.mutable, stmt.span);
                    try self.facts.bindings.put(self.arena, stmt, ref);
                }
            },
            .assign => |a| {
                const value_ty = try self.checkExpr(a.value);
                const binding = self.lookup(a.name) orelse {
                    const message = try self.diags.fmt("unresolved name `{s}`", .{a.name});
                    return self.err("check.unresolved-name", message, a.name_span, "unresolved name");
                };
                if (!binding.mutable) {
                    const message = try self.diags.fmt("cannot assign to `{s}`: it is not a `var`; declare with `var` to allow reassignment", .{a.name});
                    return self.err("check.assign-let", message, stmt.span, message);
                }
                if (self.ctx.kind == .pure and binding.ref == .global) {
                    return self.unsupported(stmt.span, "assignment to a module binding from a pure function");
                }
                if (a.op != .set and !(binding.ty == .int or (a.op == .add and binding.ty == .str))) {
                    return self.unsupported(stmt.span, "this compound assignment");
                }
                try self.mismatch(a.value.span, binding.ty, value_ty);
                try self.facts.bindings.put(self.arena, stmt, binding.ref);
            },
            .command => |cmd| try self.checkCommand(stmt, cmd),
            .@"if" => |i| {
                try self.condition(i.cond, "check.if-condition");
                try self.checkBlock(i.then);
                if (i.otherwise) |otherwise| switch (otherwise) {
                    .block => |b| try self.checkBlock(b),
                    .@"if" => |nested| try self.checkStmt(nested),
                };
            },
            .@"while" => |w| {
                try self.condition(w.cond, "check.while-condition");
                self.ctx.loops += 1;
                defer self.ctx.loops -= 1;
                try self.checkBlock(w.body);
            },
            .@"for" => |f| {
                const ty = try self.checkExpr(f.iterable);
                if (ty != .list_str and ty != .poison) try self.unsupported(f.iterable.span, "iterating this value");
                try self.pushScope();
                defer self.popScope();
                const ref = try self.declare(f.name, .str, false, f.name_span);
                try self.facts.bindings.put(self.arena, stmt, ref);
                self.ctx.loops += 1;
                defer self.ctx.loops -= 1;
                try self.checkBlock(f.body);
            },
            .@"return" => |value| {
                if (self.ctx.kind == .entry) {
                    return self.err(
                        "check.return-outside-callable",
                        "`return` is valid only inside a callable body",
                        stmt.span,
                        "`return` is valid only inside a callable body",
                    );
                }
                if (value) |v| {
                    const ty = try self.checkExpr(v);
                    try self.mismatch(v.span, self.ctx.ret, ty);
                } else try self.mismatch(stmt.span, self.ctx.ret, .unit);
            },
            .assert => |a| {
                if (self.ctx.kind == .pure) {
                    return self.err("check.try-context", "`?` requires a Result-returning context", stmt.span, "`?` requires a Result-returning context");
                }
                if (a.cond.kind == .binary and a.cond.kind.binary.op.isLogical()) {
                    return self.unsupported(a.cond.span, "an `and` or `or` assertion");
                }
                try self.mismatch(a.cond.span, .bool, try self.checkExpr(a.cond));
                if (a.message) |m| try self.mismatch(m.span, .str, try self.checkExpr(m));
            },
            .exit => |e| {
                if (self.ctx.kind == .pure) return self.unsupported(stmt.span, "`exit` in a pure function");
                try self.mismatch(e.span, .int, try self.checkExpr(e));
            },
            .guard => |g| {
                try self.condition(g.cond, "check.if-condition");
                try self.checkBlock(g.otherwise);
                if (!diverges(g.otherwise)) try self.unsupported(g.otherwise.span, "a `guard` whose `else` can fall through");
            },
            .func => |f| try self.err(
                "check.nested-declaration",
                "declarations are allowed only at the top level of a script or module",
                f.span.join(f.body.span),
                "declarations are allowed only at the top level of a script or module",
            ),
            .@"break", .@"continue" => if (self.ctx.loops == 0) try self.unsupported(stmt.span, "`break` or `continue` outside a loop"),
        }
    }

    fn condition(self: *Checker, cond: *const ast.Expr, code: []const u8) error{OutOfMemory}!void {
        const ty = try self.checkExpr(cond);
        if (ty == .bool or ty == .poison) return;
        const label = try self.diags.fmt("found {s}", .{ty.name()});
        try self.err(code, "condition must be Bool or Status", cond.span, label);
    }

    fn checkCommand(self: *Checker, stmt: *const ast.Stmt, cmd: ast.Command) error{OutOfMemory}!void {
        if (self.ctx.kind == .pure) {
            try self.diags.add(.{
                .phase = 1,
                .code = "check.pure-command",
                .message = "commands are not allowed in pure functions",
                .span = stmt.span,
                .label = "commands are not allowed in pure functions",
            });
            if (cmd.kind == .run) {
                const message = "a statement-position `Result[Unit]` propagates its failure, which requires a Result-returning context";
                try self.err("check.try-context", message, stmt.span, message);
            }
        }
        for (cmd.words) |word| {
            if (word.bare_ident and cmd.kind != .run) {
                const name = self.source.slice(word.span);
                if (self.lookup(name) != null) {
                    const message = "bare identifiers in print are ambiguous; use `$ident` to dereference or `\"text\"` for a literal";
                    try self.diags.add(.{
                        .code = "check.bare-print-ident",
                        .message = message,
                        .span = word.span,
                        .label = message,
                        .help = try self.diags.fmt("use `$` shorthand -> ${s}", .{name}),
                    });
                    continue;
                }
            }
            for (word.parts) |part| switch (part) {
                .text => {},
                .value => |e| {
                    const ty = try self.checkExpr(e);
                    if (ty != .poison and !ty.displayable()) try self.unsupported(e.span, "this command argument type");
                },
            };
        }
    }

    // Expressions ------------------------------------------------------------

    /// Checks an expression in a position that needs no grouping, where
    /// parentheses around it are always redundant.
    fn checkExpr(self: *Checker, e: *const ast.Expr) error{OutOfMemory}!Type {
        try self.redundantParens(e, .none);
        return self.checkOperand(e);
    }

    /// Checks an operand whose parentheses its operator already judged.
    fn checkOperand(self: *Checker, e: *const ast.Expr) error{OutOfMemory}!Type {
        const ty = try self.exprType(e);
        self.facts.types[e.id] = ty;
        return ty;
    }

    fn exprType(self: *Checker, e: *const ast.Expr) error{OutOfMemory}!Type {
        switch (e.kind) {
            .int => return .int,
            .string => return .str,
            .boolean => return .bool,
            .fstring => |parts| {
                for (parts) |part| switch (part) {
                    .text => {},
                    .expr => |inner| {
                        const ty = try self.checkExpr(inner);
                        if (ty != .poison and !ty.displayable()) try self.unsupported(inner.span, "displaying this type");
                    },
                };
                return .str;
            },
            .name => |name| {
                const binding = self.lookup(name) orelse {
                    const message = try self.diags.fmt("unresolved name `{s}`", .{name});
                    try self.err("check.unresolved-name", message, e.span, "unresolved name");
                    return .poison;
                };
                self.facts.refs[e.id] = binding.ref;
                return binding.ty;
            },
            .paren => |inner| return self.checkExpr(inner),
            .unary => |u| {
                try self.redundantParens(u.operand, .unary);
                const ty = try self.checkOperand(u.operand);
                const want: Type = if (u.op == .neg) .int else .bool;
                try self.mismatch(u.operand.span, want, ty);
                return want;
            },
            .binary => |b| return self.binaryType(e, b),
            .call => |call| return self.callType(e, call),
            .if_expr => |i| {
                try self.condition(i.cond, "check.if-condition");
                const then = try self.blockValue(i.then);
                const otherwise = try self.blockValue(i.otherwise);
                if (i.otherwise.stmts.len != 0) {
                    const tail = i.otherwise.stmts[i.otherwise.stmts.len - 1];
                    try self.mismatch(tail.span, then, otherwise);
                }
                return then;
            },
        }
    }

    /// The value of a block in value position: its tail expression.
    fn blockValue(self: *Checker, block: *const ast.Block) error{OutOfMemory}!Type {
        try self.pushScope();
        defer self.popScope();
        if (block.stmts.len == 0) return .unit;
        for (block.stmts[0 .. block.stmts.len - 1]) |stmt| try self.checkStmt(stmt);
        const tail = block.stmts[block.stmts.len - 1];
        if (isValueIf(tail)) return self.ifValue(tail);
        if (tail.kind != .expr) {
            try self.unsupported(tail.span, "a value block that does not end in an expression");
            return .poison;
        }
        return self.checkExpr(tail.kind.expr);
    }

    /// An `if` statement whose value is used: every branch must exist and
    /// end in a value of one type.
    fn ifValue(self: *Checker, stmt: *const ast.Stmt) error{OutOfMemory}!Type {
        const i = stmt.kind.@"if";
        try self.condition(i.cond, "check.if-condition");
        const then = try self.blockValue(i.then);
        const otherwise = switch (i.otherwise.?) {
            .block => |b| try self.blockValue(b),
            .@"if" => |nested| try self.ifValue(nested),
        };
        const else_span = switch (i.otherwise.?) {
            .block => |b| if (b.stmts.len != 0) b.stmts[b.stmts.len - 1].span else b.span,
            .@"if" => |nested| nested.span,
        };
        try self.mismatch(else_span, then, otherwise);
        try self.facts.value_ifs.put(self.arena, stmt, then);
        return then;
    }

    fn binaryType(self: *Checker, e: *const ast.Expr, b: anytype) error{OutOfMemory}!Type {
        if (b.op.isLogical()) {
            for ([_]*ast.Expr{ b.lhs, b.rhs }) |operand| {
                if (operand.kind == .binary and operand.kind.binary.op.isLogical() and operand.kind.binary.op != b.op) {
                    try self.diags.add(.{
                        .phase = 0,
                        .code = "check.mixed-logical",
                        .message = "group `and`, `or`, and `??` explicitly when mixing them",
                        .span = operand.span,
                        .label = "add parentheses around the intended operand",
                        .help = try self.diags.fmt("add parentheses -> ({s})", .{self.source.slice(operand.span)}),
                    });
                    return .poison;
                }
            }
        }
        try self.redundantParens(b.lhs, .{ .lhs = b.op });
        try self.redundantParens(b.rhs, .{ .rhs = b.op });
        const lhs = try self.checkOperand(b.lhs);
        const rhs = try self.checkOperand(b.rhs);
        _ = e;
        switch (b.op) {
            .@"and", .@"or" => {
                try self.mismatch(b.lhs.span, .bool, lhs);
                try self.mismatch(b.rhs.span, .bool, rhs);
                return .bool;
            },
            .eq, .ne => {
                if (lhs == .list_str) {
                    try self.unsupported(b.lhs.span, "comparing lists");
                    return .poison;
                }
                try self.mismatch(b.rhs.span, lhs, rhs);
                return .bool;
            },
            .lt, .le, .gt, .ge => {
                if (lhs != .int and lhs != .str and lhs != .poison) {
                    try self.mismatch(b.lhs.span, .int, lhs);
                    return .bool;
                }
                try self.mismatch(b.rhs.span, lhs, rhs);
                return .bool;
            },
            .add => {
                if (lhs != .int and lhs != .str and lhs != .poison) {
                    try self.mismatch(b.lhs.span, .int, lhs);
                    return .poison;
                }
                try self.mismatch(b.rhs.span, lhs, rhs);
                return lhs;
            },
            .sub, .mul, .div, .rem => {
                try self.mismatch(b.lhs.span, .int, lhs);
                if (lhs == .int or lhs == .poison) try self.mismatch(b.rhs.span, .int, rhs);
                return .int;
            },
        }
    }

    fn callType(self: *Checker, e: *const ast.Expr, call: anytype) error{OutOfMemory}!Type {
        const index = self.funcs_by_name.get(call.callee) orelse {
            for (call.args) |arg| _ = try self.checkExpr(arg);
            if (std.mem.eql(u8, call.callee, "abort")) {
                const args_text = if (call.args.len == 0) "" else self.source.slice(call.args[0].span.join(call.args[call.args.len - 1].span));
                try self.diags.add(.{
                    .code = "check.removed-abort",
                    .message = "`abort` was removed",
                    .span = e.span,
                    .label = "`abort` is no longer a function",
                    .note = "`abort` was removed; a deliberate exit is the statement `exit STATUS`",
                    .help = try self.diags.fmt("use the `exit` statement -> exit {s}", .{args_text}),
                });
                return .poison;
            }
            if (self.lookup(call.callee) != null) {
                try self.unsupported(e.span, "calling a local value");
                return .poison;
            }
            if (std.ascii.isUpper(call.callee[0]) or isXshName(call.callee)) {
                const what = try self.diags.fmt("`{s}`", .{call.callee});
                try self.unsupported(e.span, what);
                return .poison;
            }
            const message = try self.diags.fmt("unresolved pure function call `{s}`", .{call.callee});
            try self.err("check.unresolved-call", message, e.span, "unresolved pure function call");
            return .poison;
        };
        const info = self.facts.funcs[index];
        self.facts.calls[e.id] = index;
        if (self.ctx.kind == .pure and info.decl.kind == .proc) {
            try self.diags.add(.{
                .phase = 1,
                .code = "check.pure-effect",
                .message = "effectful proc is not allowed in pure functions",
                .span = e.span,
                .label = "effectful proc is not allowed in pure functions",
            });
        }
        if (call.args.len != info.params.len) {
            for (call.args) |arg| _ = try self.checkExpr(arg);
            const noun = if (info.params.len == 1) "argument" else "arguments";
            const message = try self.diags.fmt("incorrect function arity: expected {d} {s}, found {d}", .{ info.params.len, noun, call.args.len });
            try self.err("check.arity", message, e.span, message);
            return info.ret;
        }
        for (call.args, info.params) |arg, want| {
            try self.mismatch(arg.span, want, try self.checkExpr(arg));
        }
        return info.ret;
    }

    const Position = union(enum) {
        none,
        unary,
        lhs: ast.BinaryOp,
        rhs: ast.BinaryOp,
    };

    /// Parentheses are an error unless removing them would change the parse
    /// or break a grouping rule.
    fn redundantParens(self: *Checker, e: *const ast.Expr, position: Position) error{OutOfMemory}!void {
        const inner = switch (e.kind) {
            .paren => |inner| inner,
            else => return,
        };
        if (parensRequired(inner, position)) return;
        try self.diags.add(.{
            .phase = 0,
            .code = "check.redundant-parens",
            .message = "parentheses do not change how this expression parses",
            .span = e.span,
            .label = "remove these parentheses",
            .help = try self.diags.fmt("remove the parentheses -> {s}", .{self.source.slice(inner.span)}),
        });
    }
};

fn parensRequired(inner: *const ast.Expr, position: Checker.Position) bool {
    if (inner.kind == .if_expr) return position != .none;
    if (inner.kind == .paren) return false;
    const b = switch (inner.kind) {
        .binary => |b| b,
        else => return false,
    };
    switch (position) {
        .none => return false,
        .unary => return true,
        .lhs, .rhs => |op| {
            if (op.isOrdering() and b.op.isOrdering()) return true;
            if ((op.isEquality() and b.op.isOrdering()) or (op.isOrdering() and b.op.isEquality())) return true;
            if (op.isLogical() and b.op.isLogical() and op != b.op) return true;
            return switch (position) {
                .lhs => b.op.level() < op.level(),
                .rhs => b.op.level() <= op.level(),
                else => unreachable,
            };
        },
    }
}

/// An `if` with an `else` on every branch and a value at the end of each,
/// which therefore produces a value.
fn isValueIf(stmt: *const ast.Stmt) bool {
    const i = switch (stmt.kind) {
        .@"if" => |i| i,
        else => return false,
    };
    if (!endsInValue(i.then)) return false;
    const otherwise = i.otherwise orelse return false;
    return switch (otherwise) {
        .block => |b| endsInValue(b),
        .@"if" => |nested| isValueIf(nested),
    };
}

fn endsInValue(block: *const ast.Block) bool {
    if (block.stmts.len == 0) return false;
    const tail = block.stmts[block.stmts.len - 1];
    return tail.kind == .expr or isValueIf(tail);
}

/// A statement after which control never reaches the next one.
fn alwaysReturns(stmt: *const ast.Stmt) bool {
    return switch (stmt.kind) {
        .@"return", .exit => true,
        .@"if" => |i| {
            const otherwise = i.otherwise orelse return false;
            if (!diverges(i.then)) return false;
            return switch (otherwise) {
                .block => |b| diverges(b),
                .@"if" => |nested| alwaysReturns(nested),
            };
        },
        else => false,
    };
}

fn diverges(block: *const ast.Block) bool {
    if (block.stmts.len == 0) return false;
    return switch (block.stmts[block.stmts.len - 1].kind) {
        .exit, .@"return", .@"break", .@"continue" => true,
        else => false,
    };
}

/// Names XSH's registry defines at the compatibility target, one per line.
/// A call to one is unsupported rather than unresolved.
const xsh_names = @embedFile("xsh_names.txt");

fn isXshName(name: []const u8) bool {
    var lines = std.mem.tokenizeScalar(u8, xsh_names, '\n');
    while (lines.next()) |line| {
        if (line[0] != '#' and std.mem.eql(u8, line, name)) return true;
    }
    return false;
}

/// Names XSH defines that zxsh cannot represent yet; these are unsupported,
/// not unknown.
fn isXshTypeName(name: []const u8) bool {
    const names = [_][]const u8{
        "Any",    "Bytes",   "Command",       "Digest", "Duration", "Err",    "Error",  "Float",
        "List",   "Map",     "Module",        "Null",   "Ok",       "Path",   "ProcessError",
        "ProcessHandle",     "Proc",          "Pure",   "Record",   "Regex",  "Result", "Status",
        "Stream", "UInt",    "Union",         "Set",
    };
    for (names) |n| if (std.mem.eql(u8, name, n)) return true;
    return false;
}
