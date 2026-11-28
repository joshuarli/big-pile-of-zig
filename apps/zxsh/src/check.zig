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
    list_int,
    /// Assigned after a reported error so one mistake is reported once.
    poison,

    pub fn name(t: Type) []const u8 {
        return switch (t) {
            .unit => "Unit",
            .int => "Int",
            .bool => "Bool",
            .str => "Str",
            .list_str => "List[Str]",
            .list_int => "List[Int]",
            .poison => "<error>",
        };
    }

    pub fn isList(t: Type) bool {
        return t == .list_str or t == .list_int;
    }

    /// The type of a list's items.
    pub fn item(t: Type) Type {
        return switch (t) {
            .list_str => .str,
            .list_int => .int,
            else => unreachable,
        };
    }

    /// The list of `t`, when zxsh can represent it.
    fn listOf(t: Type) ?Type {
        return switch (t) {
            .str => .list_str,
            .int => .list_int,
            else => null,
        };
    }

    pub fn displayable(t: Type) bool {
        return t == .int or t == .bool or t == .str;
    }
};

pub const Ref = union(enum) {
    local: u32,
    global: u32,
    /// A prepared constant, by index into `Facts.constants`. Reading one
    /// produces its value; it occupies no slot and never runs.
    constant: u32,
};

/// The value of a prepared constant.
pub const ConstValue = union(enum) {
    int: i64,
    boolean: bool,
    str: []const u8,

    fn typeOf(v: ConstValue) Type {
        return switch (v) {
            .int => .int,
            .boolean => .bool,
            .str => .str,
        };
    }
};

/// A `proc main` the script calls after its top-level statements because
/// the last of them does not call it.
pub const Main = struct {
    func: u32,
    /// Where an out-of-range `Int` returned by `main`, or arguments it
    /// cannot bind, are reported.
    status_span: Span,
};

/// XSH reports a check's diagnostics grouped by pass, in this order.
const phase_constants = 0;
const phase_grouping = 1;
const phase_purity = 2;

/// A builtin operation an expression resolved to.
pub const Builtin = enum { none, list_len, list_get, env_int };

pub const EffectSet = std.EnumSet(ast.Effect);

/// Where a proc's body requires effects: an operation that needs one, or a
/// call to a proc whose effects it inherits.
pub const EffectSite = union(enum) {
    direct: struct { effect: ast.Effect, span: Span, message: []const u8 },
    call: struct { callee: u32, span: Span },
};

pub const FuncInfo = struct {
    decl: *const ast.Func,
    params: []const Type,
    ret: Type,
    /// The declared effect clause, an upper bound on `effects`.
    declared: ?EffectSet = null,
    /// What the body requires, callees included once `checkEffects` ran.
    effects: EffectSet = .empty,
    /// In source order, as violations are reported.
    sites: std.ArrayList(EffectSite) = .empty,
    /// Every local binding the body declares, parameters first.
    locals: std.ArrayList(Type) = .empty,
    /// The globals the body names, in first-use order. XSH requires each
    /// to be initialized when the function is called, whether or not the
    /// read runs.
    captures: std.ArrayList(u32) = .empty,
};

pub const Facts = struct {
    types: []Type,
    refs: []Ref,
    /// Index into `funcs` for each call expression.
    calls: []u32,
    /// The builtin each method expression resolved to.
    builtins: []Builtin,
    bindings: std.AutoHashMapUnmanaged(*const ast.Stmt, Ref) = .empty,
    func_index: std.AutoHashMapUnmanaged(*const ast.Func, u32) = .empty,
    funcs: []FuncInfo,
    globals: std.ArrayList(Type) = .empty,
    /// The name of each global, for the failure a read before its
    /// initializer has run reports.
    global_names: std.ArrayList([]const u8) = .empty,
    constants: std.ArrayList(ConstValue) = .empty,
    main: ?Main = null,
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
            .builtins = try arena.alloc(Builtin, program.expr_count),
            .funcs = &.{},
        },
    };
    @memset(c.facts.types, .poison);
    @memset(c.facts.builtins, .none);
    try c.run(program);
    return c.facts;
}

const Binding = struct {
    name: []const u8,
    ref: Ref,
    ty: Type,
    mutable: bool,
};

const Constant = struct {
    stmt: *const ast.Stmt,
    state: enum { pending, active, ready, failed } = .pending,
    ty: Type = .poison,
};

const ConstFailure = struct {
    span: Span,
    message: []const u8,
    code: []const u8 = "check.const",
};

const ConstResult = union(enum) {
    value: ConstValue,
    failed: ConstFailure,
};

/// XSH's bound on constant preparation: nesting depth and total steps.
const max_const_depth = 128;
const max_const_steps = 100_000;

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
    /// Every constant hoisted so far, by `Ref.constant` index.
    constants: std.ArrayList(Constant) = .empty,
    const_index: std.AutoHashMapUnmanaged(*const ast.Stmt, u32) = .empty,
    const_steps: u32 = 0,
    /// The declared type an empty list literal about to be checked takes.
    list_expected: ?Type = null,
    /// The block whose constants are being prepared, at its entry.
    hoisting: []const *const ast.Stmt = &.{},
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
            var declared: ?EffectSet = null;
            if (func.effects) |effects| {
                var set: EffectSet = .empty;
                for (effects) |effect| set.insert(effect);
                declared = set;
            }
            try funcs.append(self.arena, .{ .decl = func, .params = params, .ret = ret, .declared = declared });
        }
        self.facts.funcs = funcs.items;

        try self.pushScope();
        try self.facts.globals.append(self.arena, .list_str);
        try self.facts.global_names.append(self.arena, "args");
        try self.scopes.items[0].append(self.arena, .{ .name = "args", .ref = .{ .global = args_global }, .ty = .list_str, .mutable = false });
        try self.hoistConstants(program.stmts);

        const implicit_main = self.implicitMain(program.stmts);
        for (program.stmts, 0..) |stmt, i| {
            const last = i + 1 == program.stmts.len;
            if (stmt.kind == .func) {
                try self.checkFunc(stmt.kind.func);
                continue;
            }
            if (last and stmt.kind == .expr and implicit_main == null) {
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
        if (implicit_main) |index| try self.checkMain(index, program.stmts);
        try self.checkEffects();
    }

    /// Solves every proc's effects over the call graph, then holds each
    /// declared clause to what its callees require. A proc with a clause
    /// promises that clause to its callers; one without has the inferred set.
    fn checkEffects(self: *Checker) error{OutOfMemory}!void {
        var changed = true;
        while (changed) {
            changed = false;
            for (self.facts.funcs) |*info| {
                for (info.sites.items) |site| {
                    const call = switch (site) {
                        .call => |call| call,
                        .direct => continue,
                    };
                    const callee = self.facts.funcs[call.callee];
                    const required = callee.declared orelse callee.effects;
                    if (!required.subsetOf(info.effects)) {
                        info.effects.setUnion(required);
                        changed = true;
                    }
                }
            }
        }
        for (self.facts.funcs) |info| {
            const declared = info.declared orelse continue;
            for (info.sites.items) |site| switch (site) {
                .direct => |d| if (!allows(declared, d.effect)) try self.err("check.effect-violation", d.message, d.span, d.message),
                .call => |call| {
                    const callee = self.facts.funcs[call.callee];
                    var required = (callee.declared orelse callee.effects).iterator();
                    while (required.next()) |effect| {
                        if (allows(declared, effect)) continue;
                        const message = try self.diags.fmt("effect `{s}` required by `{s}` is not in caller's declared effects", .{ @tagName(effect), callee.decl.name });
                        try self.err("check.effect-violation", message, call.span, message);
                    }
                },
            };
        }
    }

    /// Records that the current proc needs `effect`; `checkEffects` reports
    /// `message` if its declared clause does not allow it. Top-level code
    /// is unrestricted; pure functions are checked by their own rules.
    fn requireEffect(self: *Checker, effect: ast.Effect, span: Span, message: []const u8) error{OutOfMemory}!void {
        if (self.ctx.kind != .proc) return;
        const info = &self.facts.funcs[self.ctx.func.?];
        info.effects.insert(effect);
        try info.sites.append(self.arena, .{ .direct = .{ .effect = effect, .span = span, .message = message } });
    }

    /// The `proc main` the script calls after its top-level statements:
    /// one exists and the last statement is not a call to it.
    fn implicitMain(self: *Checker, stmts: []const *const ast.Stmt) ?u32 {
        const index = self.funcs_by_name.get("main") orelse return null;
        if (self.facts.funcs[index].decl.kind != .proc) return null;
        const last = stmts[stmts.len - 1];
        if (last.kind == .expr and last.kind.expr.kind == .call and std.mem.eql(u8, last.kind.expr.kind.call.callee, "main")) return null;
        return index;
    }

    fn checkMain(self: *Checker, index: u32, stmts: []const *const ast.Stmt) error{OutOfMemory}!void {
        const info = self.facts.funcs[index];
        for (info.params) |t| {
            if (t == .str or t == .poison) continue;
            const message = "proc main must use the spread form `(...argv: List[Str])` to receive script arguments; a fixed parameter of this type cannot bind script arguments in the compact runtime";
            const brace: Span = .{ .start = info.decl.body.span.start, .end = info.decl.body.span.start + 1 };
            return self.err("compact.main-missing-spread", message, brace, message);
        }
        // XSH locates an out-of-range status at the script's first
        // statement: a declaration's own extent, or a statement through the
        // end of its line.
        const first = stmts[0];
        var status_span = first.span;
        if (first.kind != .func) {
            const t = self.source.text;
            while (status_span.end < t.len and t[status_span.end] != '\n') status_span.end += 1;
            if (status_span.end < t.len) status_span.end += 1;
        }
        self.facts.main = .{ .func = index, .status_span = status_span };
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
            try self.facts.global_names.append(self.arena, name);
            break :blk .{ .global = index };
        } else .{ .local = try self.newLocal(ty) };
        try scope.append(self.arena, .{ .name = name, .ref = ref, .ty = ty, .mutable = mutable });
        return ref;
    }

    fn capture(self: *Checker, ref: Ref) error{OutOfMemory}!void {
        const f = self.ctx.func orelse return;
        const global = switch (ref) {
            .global => |g| g,
            else => return,
        };
        const captures = &self.facts.funcs[f].captures;
        if (std.mem.indexOfScalar(u32, captures.items, global) == null) try captures.append(self.arena, global);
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
        if (std.mem.eql(u8, t.name, "List") and t.args.len == 1 and t.args[0].args.len == 0) {
            if (std.mem.eql(u8, t.args[0].name, "Str")) return .list_str;
            if (std.mem.eql(u8, t.args[0].name, "Int")) return .list_int;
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
        try self.hoistConstants(body.stmts);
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
        try self.hoistConstants(block.stmts);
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
                if (l.constant) return self.checkConstant(stmt);
                // A list literal takes its type from the annotation, so an
                // empty one has a type.
                const early: ?Type = if (l.ty != null and l.value.kind == .list) try self.resolveType(l.ty.?) else null;
                self.list_expected = early;
                var ty = try self.checkExpr(l.value);
                if (l.ty) |annotation| {
                    const declared = early orelse try self.resolveType(annotation);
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
                if (a.value.kind == .list) {
                    if (self.lookup(a.name)) |target| self.list_expected = target.ty;
                }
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
                if (a.op != .set and !(binding.ty == .int or (a.op == .add and (binding.ty == .str or binding.ty.isList())))) {
                    return self.unsupported(stmt.span, "this compound assignment");
                }
                try self.mismatch(a.value.span, binding.ty, value_ty);
                try self.capture(binding.ref);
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
                .phase = phase_purity,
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
        if (cmd.kind == .run) {
            try self.requireEffect(.process, stmt.span, "`run` requires the `process` effect");
            try self.requireEffect(.@"error", stmt.span, "statement failure propagation requires the `error` effect");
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

    // Constants --------------------------------------------------------------

    /// Declares a block's constants before its statements, since a constant
    /// is visible throughout its scope, and prepares each one. Preparation
    /// happens here, during checking, so an invalid constant rejects the
    /// whole program before anything runs.
    fn hoistConstants(self: *Checker, stmts: []const *const ast.Stmt) error{OutOfMemory}!void {
        const first = self.constants.items.len;
        for (stmts) |stmt| {
            const l = switch (stmt.kind) {
                .let => |l| l,
                else => continue,
            };
            if (!l.constant) continue;
            const index: u32 = @intCast(self.constants.items.len);
            try self.constants.append(self.arena, .{ .stmt = stmt });
            try self.facts.constants.append(self.arena, .{ .int = 0 });
            try self.const_index.put(self.arena, stmt, index);
            const name = l.name orelse continue;
            const scope = &self.scopes.items[self.scopes.items.len - 1];
            for (scope.items) |b| {
                if (std.mem.eql(u8, b.name, name)) {
                    try self.err("check.duplicate-name", "duplicate name in scope", stmt.span, "duplicate name in scope");
                    break;
                }
            }
            try scope.append(self.arena, .{ .name = name, .ref = .{ .constant = index }, .ty = .poison, .mutable = false });
        }
        const saved = self.hoisting;
        defer self.hoisting = saved;
        self.hoisting = stmts;
        for (first..self.constants.items.len) |i| try self.prepareConstant(@intCast(i));
    }

    /// Whether `name` is a runtime binding the block declares before `at`.
    /// Constants are prepared at block entry, but XSH resolves their names
    /// where they are written.
    fn declaredEarlier(self: *Checker, name: []const u8, at: u32) bool {
        for (self.hoisting) |stmt| {
            if (stmt.span.start >= at) return false;
            const l = switch (stmt.kind) {
                .let => |l| l,
                else => continue,
            };
            if (!l.constant and l.name != null and std.mem.eql(u8, l.name.?, name)) return true;
        }
        return false;
    }

    /// Prepares one declared constant and reports why it failed. As in XSH,
    /// only a success is remembered: each constant that depends on a failed
    /// one reports that failure again.
    fn prepareConstant(self: *Checker, index: u32) error{OutOfMemory}!void {
        if (self.constants.items[index].state == .ready) return;
        switch (try self.constDeclaration(index)) {
            .value => {},
            .failed => |f| {
                self.constants.items[index].state = .failed;
                const label = if (std.mem.eql(u8, f.code, "check.const")) "constant preparation failed" else "unsupported";
                try self.diags.add(.{ .phase = phase_constants, .code = f.code, .message = f.message, .span = f.span, .label = label });
            },
        }
    }

    fn constDeclaration(self: *Checker, index: u32) error{OutOfMemory}!ConstResult {
        const c = &self.constants.items[index];
        switch (c.state) {
            .ready => return .{ .value = self.facts.constants.items[index] },
            .active => return .{ .failed = .{ .span = c.stmt.span, .message = "constant dependency cycle" } },
            .pending, .failed => {},
        }
        const before = c.state;
        c.state = .active;
        const result = try self.constExpr(c.stmt.kind.let.value, 0);
        const done = &self.constants.items[index];
        switch (result) {
            .value => |v| {
                done.state = .ready;
                done.ty = v.typeOf();
                self.facts.constants.items[index] = v;
            },
            .failed => done.state = before,
        }
        return result;
    }

    fn constExpr(self: *Checker, e: *const ast.Expr, depth: u32) error{OutOfMemory}!ConstResult {
        self.const_steps += 1;
        if (depth > max_const_depth or self.const_steps > max_const_steps) {
            return .{ .failed = .{ .span = e.span, .message = "constant preparation limit exceeded" } };
        }
        const outside: ConstResult = .{ .failed = .{ .span = e.span, .message = "expression is outside the bounded constant data subset" } };
        const invalid: ConstResult = .{ .failed = .{ .span = e.span, .message = "invalid constant operation or arithmetic overflow" } };
        switch (e.kind) {
            .int => |v| return .{ .value = .{ .int = v } },
            .string => |v| return .{ .value = .{ .str = v } },
            .boolean => |v| return .{ .value = .{ .boolean = v } },
            .paren => |inner| return self.constExpr(inner, depth + 1),
            .name => |name| {
                const binding = self.lookup(name) orelse return .{ .failed = .{
                    .span = e.span,
                    .message = if (self.declaredEarlier(name, e.span.start))
                        "const cannot reference a runtime binding"
                    else
                        "const reference must resolve to a const declaration",
                } };
                return switch (binding.ref) {
                    .constant => |index| self.constDeclaration(index),
                    .local, .global => .{ .failed = .{ .span = e.span, .message = "const cannot reference a runtime binding" } },
                };
            },
            .unary => |u| {
                const operand = switch (try self.constExpr(u.operand, depth + 1)) {
                    .value => |v| v,
                    .failed => |f| return .{ .failed = f },
                };
                return switch (u.op) {
                    .neg => if (operand == .int) .{ .value = .{ .int = std.math.negate(operand.int) catch return outside } } else outside,
                    .not => if (operand == .boolean) .{ .value = .{ .boolean = !operand.boolean } } else outside,
                };
            },
            .binary => |b| {
                const lhs = switch (try self.constExpr(b.lhs, depth + 1)) {
                    .value => |v| v,
                    .failed => |f| return .{ .failed = f },
                };
                const rhs = switch (try self.constExpr(b.rhs, depth + 1)) {
                    .value => |v| v,
                    .failed => |f| return .{ .failed = f },
                };
                if (b.op.isEquality()) {
                    if (std.meta.activeTag(lhs) != std.meta.activeTag(rhs)) {
                        return .{ .failed = .{ .span = e.span, .message = "constant equality operands have incompatible types" } };
                    }
                    const same = switch (lhs) {
                        .int => |v| v == rhs.int,
                        .boolean => |v| v == rhs.boolean,
                        .str => |v| std.mem.eql(u8, v, rhs.str),
                    };
                    return .{ .value = .{ .boolean = if (b.op == .eq) same else !same } };
                }
                return if (try self.foldConstant(b.op, lhs, rhs)) |v| .{ .value = v } else invalid;
            },
            .fstring, .if_expr, .method, .@"try" => return outside,
            .list => return .{ .failed = .{
                .span = e.span,
                .message = "this constant form is not supported by zxsh yet",
                .code = "zxsh.unsupported",
            } },
            .call => |call| {
                // A call to a declared function is outside the constant
                // subset. Other callees, such as constructors, may be inside
                // it and are not implemented.
                if (self.funcs_by_name.contains(call.callee)) return outside;
                return .{ .failed = .{
                    .span = e.span,
                    .message = "this constant form is not supported by zxsh yet",
                    .code = "zxsh.unsupported",
                } };
            },
        }
    }

    fn foldConstant(self: *Checker, op: ast.BinaryOp, lhs: ConstValue, rhs: ConstValue) error{OutOfMemory}!?ConstValue {
        if (lhs == .int and rhs == .int) {
            const a = lhs.int;
            const b = rhs.int;
            return switch (op) {
                .add => .{ .int = std.math.add(i64, a, b) catch return null },
                .sub => .{ .int = std.math.sub(i64, a, b) catch return null },
                .mul => .{ .int = std.math.mul(i64, a, b) catch return null },
                .div => if (b == 0) null else .{ .int = std.math.divTrunc(i64, a, b) catch return null },
                .rem => if (b == 0 or (a == std.math.minInt(i64) and b == -1)) null else .{ .int = @rem(a, b) },
                .lt => .{ .boolean = a < b },
                .le => .{ .boolean = a <= b },
                .gt => .{ .boolean = a > b },
                .ge => .{ .boolean = a >= b },
                else => null,
            };
        }
        if (lhs == .str and rhs == .str) {
            const order = std.mem.order(u8, lhs.str, rhs.str);
            return switch (op) {
                .add => .{ .str = try std.mem.concat(self.arena, u8, &.{ lhs.str, rhs.str }) },
                .lt => .{ .boolean = order == .lt },
                .le => .{ .boolean = order != .gt },
                .gt => .{ .boolean = order == .gt },
                .ge => .{ .boolean = order != .lt },
                else => null,
            };
        }
        if (lhs == .boolean and rhs == .boolean) {
            return switch (op) {
                .@"and" => .{ .boolean = lhs.boolean and rhs.boolean },
                .@"or" => .{ .boolean = lhs.boolean or rhs.boolean },
                else => null,
            };
        }
        return null;
    }

    /// Type-checks a constant's initializer where it is written, as XSH
    /// does in addition to preparing it. The constant emits no code.
    fn checkConstant(self: *Checker, stmt: *const ast.Stmt) error{OutOfMemory}!void {
        const l = stmt.kind.let;
        const ty = try self.checkExpr(l.value);
        const annotation = l.ty orelse return;
        const declared = try self.resolveType(annotation);
        try self.mismatch(l.value.span, declared, ty);
        const c = &self.constants.items[self.const_index.get(stmt).?];
        if (c.state == .ready) c.ty = declared;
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
                try self.capture(binding.ref);
                switch (binding.ref) {
                    .constant => |index| {
                        const c = self.constants.items[index];
                        if (c.state == .ready) return c.ty;
                        // A constant whose preparation failed is unresolved
                        // where it is read before its declaration ends.
                        if (e.span.start < c.stmt.span.end) {
                            const message = try self.diags.fmt("unresolved name `{s}`", .{name});
                            try self.err("check.unresolved-name", message, e.span, "unresolved name");
                        }
                        return .poison;
                    },
                    else => return binding.ty,
                }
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
            .list => |items| return self.listType(e, items),
            .method => |m| return self.methodType(e, m, false),
            .@"try" => |inner| return self.tryType(e, inner),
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

    fn listType(self: *Checker, e: *const ast.Expr, items: []const *ast.Expr) error{OutOfMemory}!Type {
        const expected = self.list_expected;
        self.list_expected = null;
        if (items.len == 0) {
            if (expected) |t| if (t.isList()) return t;
            try self.unsupported(e.span, "an empty list without a declared type");
            return .poison;
        }
        const first = try self.checkExpr(items[0]);
        for (items[1..]) |item| try self.mismatch(item.span, first, try self.checkExpr(item));
        if (first == .poison) return .poison;
        return Type.listOf(first) orelse {
            try self.unsupported(items[0].span, "a list of this type");
            return .poison;
        };
    }

    /// A method call, or a standard module function. `propagated` is true
    /// under `?`, the only place zxsh accepts a `Result` yet.
    fn methodType(self: *Checker, e: *const ast.Expr, m: anytype, propagated: bool) error{OutOfMemory}!Type {
        if (m.receiver.kind == .name and self.lookup(m.receiver.kind.name) == null) {
            return self.moduleCall(e, m, propagated);
        }
        try self.redundantParens(m.receiver, .unary);
        const receiver = try self.checkOperand(m.receiver);
        if (receiver.isList()) {
            if (std.mem.eql(u8, m.name, "len") and m.args.len == 0 and !propagated) {
                self.facts.builtins[e.id] = .list_len;
                return .int;
            }
            if (std.mem.eql(u8, m.name, "get") and m.args.len == 1) {
                try self.mismatch(m.args[0].span, .int, try self.checkExpr(m.args[0]));
                if (!propagated) return self.resultValue(e);
                self.facts.builtins[e.id] = .list_get;
                return receiver.item();
            }
        }
        for (m.args) |arg| _ = try self.checkExpr(arg);
        if (receiver != .poison) try self.unsupported(e.span, "this method");
        return .poison;
    }

    fn moduleCall(self: *Checker, e: *const ast.Expr, m: anytype, propagated: bool) error{OutOfMemory}!Type {
        const module = m.receiver.kind.name;
        if (std.mem.eql(u8, module, "env") and std.mem.eql(u8, m.name, "int") and (m.args.len == 1 or m.args.len == 2)) {
            try self.mismatch(m.args[0].span, .str, try self.checkExpr(m.args[0]));
            if (m.args.len == 2) try self.mismatch(m.args[1].span, .int, try self.checkExpr(m.args[1]));
            if (self.ctx.kind == .pure) {
                try self.diags.add(.{
                    .phase = phase_purity,
                    .code = "check.pure-effect",
                    .message = "effectful module API is not allowed in pure functions",
                    .span = e.span,
                    .label = "effectful module API is not allowed in pure functions",
                });
            }
            try self.requireEffect(.env, e.span, "`env.int` requires the `env` effect");
            if (!propagated) return self.resultValue(e);
            self.facts.builtins[e.id] = .env_int;
            return .int;
        }
        for (m.args) |arg| _ = try self.checkExpr(arg);
        const what = try self.diags.fmt("`{s}.{s}`", .{ module, m.name });
        try self.unsupported(e.span, what);
        return .poison;
    }

    fn resultValue(self: *Checker, e: *const ast.Expr) error{OutOfMemory}!Type {
        try self.unsupported(e.span, "a `Result` value that is not propagated with `?`");
        return .poison;
    }

    fn tryType(self: *Checker, e: *const ast.Expr, inner: *const ast.Expr) error{OutOfMemory}!Type {
        if (inner.kind != .method) {
            _ = try self.checkExpr(inner);
            try self.unsupported(e.span, "`?` on this expression");
            return .poison;
        }
        const ty = try self.methodType(inner, inner.kind.method, true);
        self.facts.types[inner.id] = ty;
        if (self.ctx.kind == .pure) {
            try self.err("check.try-context", "`?` requires a Result-returning context", e.span, "`?` requires a Result-returning context");
        }
        try self.requireEffect(.@"error", e.span, "`?` requires the `error` effect");
        return ty;
    }

    /// The value of a block in value position: its tail expression.
    fn blockValue(self: *Checker, block: *const ast.Block) error{OutOfMemory}!Type {
        try self.pushScope();
        defer self.popScope();
        if (block.stmts.len == 0) return .unit;
        try self.hoistConstants(block.stmts);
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
                        .phase = phase_grouping,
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
                if (lhs.isList()) {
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
                if (lhs.isList()) {
                    try self.mismatch(b.rhs.span, lhs, rhs);
                    return lhs;
                }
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
        if (self.ctx.kind == .proc and info.decl.kind == .proc) {
            try self.facts.funcs[self.ctx.func.?].sites.append(self.arena, .{ .call = .{ .callee = index, .span = e.span } });
        }
        if (self.ctx.kind == .pure and info.decl.kind == .proc) {
            try self.diags.add(.{
                .phase = phase_purity,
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
            .phase = phase_grouping,
            .code = "check.redundant-parens",
            .message = "parentheses do not change how this expression parses",
            .span = e.span,
            .label = "remove these parentheses",
            .help = try self.diags.fmt("remove the parentheses -> {s}", .{self.source.slice(inner.span)}),
        });
    }
};

/// Whether a declared clause allows `effect`; `io` implies the host
/// effects below it.
fn allows(declared: EffectSet, effect: ast.Effect) bool {
    if (declared.contains(effect)) return true;
    return switch (effect) {
        .fs, .net, .process, .env => declared.contains(.io),
        .time, .io, .@"error" => false,
    };
}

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
