const std = @import("std");
const ast = @import("ast.zig");
fn unparen(e: *const ast.Expr) *const ast.Expr {
    return switch (e.kind) {
        .paren => |inner| unparen(inner),
        else => e,
    };
}

/// Reachable transfers for the no-break check. This is separate from the
/// deliberately condition-insensitive dead-code Flow below. Unknown syntax
/// keeps every possibility: this check must not prove a transfer impossible
/// or infer a guaranteed return from an unmodelled operation.
const LoopReach = struct {
    breaks_target: bool = false,
    continues_target: bool = false,
    exits: bool = false,
    propagates: bool = false,
    completes: bool = false,

    const normal: LoopReach = .{ .completes = true };
    const opaque_flow: LoopReach = .{
        .breaks_target = true,
        .continues_target = true,
        .exits = true,
        .propagates = true,
        .completes = true,
    };

    fn then(a: LoopReach, b: LoopReach) LoopReach {
        if (!a.completes) return a;
        return .{
            .breaks_target = a.breaks_target or b.breaks_target,
            .continues_target = a.continues_target or b.continues_target,
            .exits = a.exits or b.exits,
            .propagates = a.propagates or b.propagates,
            .completes = b.completes,
        };
    }

    fn either(a: LoopReach, b: LoopReach) LoopReach {
        return .{
            .breaks_target = a.breaks_target or b.breaks_target,
            .continues_target = a.continues_target or b.continues_target,
            .exits = a.exits or b.exits,
            .propagates = a.propagates or b.propagates,
            .completes = a.completes or b.completes,
        };
    }

    fn ofBlock(block: *const ast.Block) LoopReach {
        var flow = normal;
        var deferred_propagation = false;
        for (block.stmts) |stmt| {
            if (!flow.completes) break;
            if (stmt.kind == .deferred) {
                // Deferred actions cannot transfer loop control or return.
                // The checker independently validates their bodies.
                if (!stmt.kind.deferred.on_error) deferred_propagation = deferred_propagation or ofBlock(stmt.kind.deferred.body).propagates;
            } else flow = flow.then(ofStmt(stmt));
        }
        if (deferred_propagation and (flow.completes or flow.breaks_target or flow.continues_target or flow.exits or flow.propagates)) {
            flow.propagates = true;
        }
        return flow;
    }

    fn branch(cond: *const ast.Expr, yes: LoopReach, no: LoopReach) LoopReach {
        const paths = if (loopLiteralBool(cond)) |known| if (known) yes else no else yes.either(no);
        return ofExpr(cond).then(paths);
    }

    fn ofStmt(stmt: *const ast.Stmt) LoopReach {
        return switch (stmt.kind) {
            .let => |binding| ofExpr(binding.value),
            .expr => |value| ofExpr(value),
            .@"return" => |value| (if (value) |expr| ofExpr(expr) else normal).then(.{ .exits = true }),
            .exit => |value| ofExpr(value).then(.{ .exits = true }),
            .@"fail" => |value| ofExpr(value).then(.{ .propagates = true }),
            .@"break" => .{ .breaks_target = true },
            .break_value => |value| ofExpr(value).then(.{ .breaks_target = true }),
            .@"continue" => .{ .continues_target = true },
            .result_match => |m| ofExpr(m.value).then(ofStmt(m.success).either(ofStmt(m.failure))),
            .@"if" => |choice| branch(choice.cond, ofBlock(choice.then), if (choice.otherwise) |other| switch (other) {
                .block => |block| ofBlock(block),
                .@"if" => |nested| ofStmt(nested),
            } else normal),
            .@"while" => |loop| blk: {
                const condition = ofExpr(loop.cond);
                const known = loopLiteralBool(loop.cond);
                const body: LoopReach = if (known == false) .{} else ofBlock(loop.body);
                break :blk .{
                    .breaks_target = condition.breaks_target,
                    .continues_target = condition.continues_target,
                    .exits = condition.exits or (condition.completes and body.exits),
                    .propagates = condition.propagates or (condition.completes and body.propagates),
                    .completes = condition.completes and (known != true or body.breaks_target),
                };
            },
            .@"for" => |loop| blk: {
                if (loop.pipeline or loop.comprehension != null) break :blk opaque_flow;
                const source = ofExpr(loop.iterable);
                const cardinality = loopCardinality(loop.iterable);
                const body: LoopReach = if (cardinality == .empty) .{} else ofBlock(loop.body);
                break :blk .{
                    .breaks_target = source.breaks_target,
                    .continues_target = source.continues_target,
                    .exits = source.exits or (source.completes and body.exits),
                    // An unknown source can be a fallible Result or Stream.
                    // This AST-only proof has no checked iteration effects.
                    .propagates = source.propagates or (source.completes and (cardinality == .unknown or body.propagates)),
                    .completes = source.completes and (cardinality != .nonempty or body.completes or body.breaks_target or body.continues_target),
                };
            },
            .deferred => |deferred| .{ .completes = true, .propagates = !deferred.on_error and ofBlock(deferred.body).propagates },
            else => opaque_flow,
        };
    }

    fn ofExpr(value: *const ast.Expr) LoopReach {
        const expression = unparen(value);
        return switch (expression.kind) {
            .name, .int, .uint, .boolean, .float, .null, .string, .bytes, .duration => normal,
            .block => |block| ofBlock(block),
            .recovery => |block| blk: {
                var flow = ofBlock(block);
                flow.completes = flow.completes or flow.propagates;
                flow.propagates = false;
                break :blk flow;
            },
            .@"try" => |operand| blk: {
                var flow = ofExpr(operand);
                flow.propagates = flow.propagates or flow.completes;
                break :blk flow;
            },
            .unary => |unary| if (unary.op == .not) ofExpr(unary.operand) else if (ast.integerLiteral(expression) != null) normal else opaque_flow,
            .binary => |binary| blk: {
                if (binary.op != .@"and" and binary.op != .@"or") break :blk opaque_flow;
                const left = ofExpr(binary.lhs);
                const known = loopLiteralBool(binary.lhs);
                if (known) |literal| {
                    const short = if (binary.op == .@"and") !literal else literal;
                    break :blk if (short) left else left.then(ofExpr(binary.rhs));
                }
                break :blk left.then(normal.either(ofExpr(binary.rhs)));
            },
            .if_expr => |choice| branch(choice.cond, ofBlock(choice.then), ofBlock(choice.otherwise)),
            .list => |items| blk: {
                var flow = normal;
                for (items) |item| {
                    if (!flow.completes) break;
                    flow = flow.then(ofExpr(item));
                }
                break :blk flow;
            },
            .spread => |operand| ofExpr(operand),
            .scalar_match => |m| blk: {
                if (m.pattern_condition or m.pattern_test) break :blk opaque_flow;
                const subject = ofExpr(m.subject);
                if (!subject.completes) break :blk subject;
                var remaining = normal;
                var outcomes: LoopReach = .{};
                for (m.arms) |arm| {
                    if (!remaining.completes) break;
                    const matches = loopArmMatches(m.subject, arm);
                    if (matches == false) continue;
                    const guard = if (arm.guard) |condition| ofExpr(condition) else normal;
                    const truth: ?bool = if (arm.guard) |condition| loopLiteralBool(condition) else true;
                    const evaluated = remaining.then(guard);
                    if (truth != false) outcomes = outcomes.either(evaluated.then(ofExpr(arm.value)));
                    // Failure to match bypasses the guard; a matching arm with
                    // a false guard continues after evaluating that guard.
                    const fallthrough: LoopReach = if (truth != true) evaluated else .{
                        .breaks_target = evaluated.breaks_target,
                        .continues_target = evaluated.continues_target,
                        .exits = evaluated.exits,
                        .propagates = evaluated.propagates,
                    };
                    remaining = if (matches == true) fallthrough else remaining.either(fallthrough);
                }
                break :blk subject.then(outcomes.either(remaining));
            },
            else => opaque_flow,
        };
    }
};

/// Only booleans whose value follows from already-known operands. In
/// particular, do not derive a value from a right operand if the left is unknown.
fn loopLiteralBool(value: *const ast.Expr) ?bool {
    const expression = unparen(value);
    if (expression.kind == .unary and expression.kind.unary.op == .not) return !(loopLiteralBool(expression.kind.unary.operand) orelse return null);
    if (expression.kind == .binary) {
        const binary = expression.kind.binary;
        if (binary.op == .@"and" or binary.op == .@"or") {
            const left = loopLiteralBool(binary.lhs) orelse return null;
            if ((binary.op == .@"and" and !left) or (binary.op == .@"or" and left)) return left;
            return loopLiteralBool(binary.rhs);
        }
    }
    return ast.literalBool(expression);
}

const LoopLiteral = union(enum) { boolean: bool, integer: i64 };

fn loopLiteral(value: *const ast.Expr) ?LoopLiteral {
    const expression = unparen(value);
    if (expression.kind == .boolean) return .{ .boolean = expression.kind.boolean };
    if (ast.integerLiteral(expression)) |integer| return .{ .integer = integer };
    return null;
}

/// A definite scalar-literal or wildcard result; unfamiliar patterns remain
/// possible and never make later arms unreachable.
fn loopArmMatches(subject: *const ast.Expr, arm: ast.ScalarMatchArm) ?bool {
    if (arm.constructor != null or arm.structural_pattern != null or arm.binding != null or arm.facet != null or arm.type_pattern != null or arm.error_fields != null or arm.error_literals.len != 0 or arm.alternative_fields.len != 0) return null;
    if (arm.wildcard) return true;
    const literal = loopLiteral(subject) orelse return null;
    const pattern = arm.pattern orelse return null;
    var unknown = false;
    if (loopLiteral(pattern)) |other| {
        if (std.meta.eql(literal, other)) return true;
    } else unknown = true;
    for (arm.alternatives) |alternative| {
        if (loopLiteral(alternative)) |other| {
            if (std.meta.eql(literal, other)) return true;
        } else unknown = true;
    }
    return if (unknown) null else false;
}

const LoopCardinality = enum { empty, nonempty, unknown };

fn loopCardinality(value: *const ast.Expr) LoopCardinality {
    return switch (unparen(value).kind) {
        .string, .bytes => |literal| if (literal.len == 0) .empty else .nonempty,
        .list => |items| blk: {
            var unknown = false;
            for (items) |item| {
                const element = unparen(item);
                if (element.kind != .spread) break :blk .nonempty;
                switch (loopCardinality(element.kind.spread)) {
                    .nonempty => break :blk .nonempty,
                    .unknown => unknown = true,
                    .empty => {},
                }
            }
            break :blk if (unknown) .unknown else .empty;
        },
        else => .unknown,
    };
}

fn loopMayExit(body: *const ast.Block, captured: bool) bool {
    const flow = LoopReach.ofBlock(body);
    return flow.breaks_target or flow.exits or (!captured and flow.propagates);
}

const span = @import("source.zig").Span{ .start = 0, .end = 1 };
fn makeExpr(kind: ast.Expr.Kind) ast.Expr {
    return .{ .id = 0, .span = span, .kind = kind };
}
fn makeStmt(kind: ast.Stmt.Kind) ast.Stmt {
    return .{ .span = span, .kind = kind };
}
fn makeBlock(stmts: []const *ast.Stmt) ast.Block {
    return .{ .span = span, .stmts = stmts };
}

test "reachable sequence and alternative composition" {
    const stop: LoopReach = .{ .continues_target = true };
    const leave: LoopReach = .{ .breaks_target = true };
    try std.testing.expectEqualDeep(stop, stop.then(leave));
    try std.testing.expectEqualDeep(leave, LoopReach.normal.then(leave));
    try std.testing.expectEqualDeep(LoopReach{ .breaks_target = true, .continues_target = true }, stop.either(leave));
    try std.testing.expectEqualDeep(LoopReach{ .exits = true, .completes = true }, (LoopReach{ .exits = true }).either(LoopReach.normal));
}

test "literal short circuit and opaque possible transfer" {
    var yes = makeExpr(.{ .boolean = true });
    var no = makeExpr(.{ .boolean = false });
    var named = makeExpr(.{ .name = "flag" });
    var break_stmt = makeStmt(.@"break");
    var break_block = makeBlock(&.{&break_stmt});
    var empty = makeBlock(&.{});
    var branch_expr = makeExpr(.{ .if_expr = .{ .cond = &yes, .then = &break_block, .otherwise = &empty } });
    var skip = makeExpr(.{ .binary = .{ .op = .@"and", .op_span = span, .lhs = &no, .rhs = &branch_expr } });
    try std.testing.expect(!LoopReach.ofExpr(&skip).breaks_target);
    try std.testing.expect(LoopReach.ofExpr(&skip).completes);
    var run = makeExpr(.{ .binary = .{ .op = .@"or", .op_span = span, .lhs = &no, .rhs = &branch_expr } });
    try std.testing.expect(LoopReach.ofExpr(&run).breaks_target);
    try std.testing.expect(!LoopReach.ofExpr(&run).completes);
    var maybe = makeExpr(.{ .binary = .{ .op = .@"and", .op_span = span, .lhs = &named, .rhs = &branch_expr } });
    try std.testing.expect(LoopReach.ofExpr(&maybe).breaks_target);
    try std.testing.expect(LoopReach.ofExpr(&maybe).completes);
    var call = makeExpr(.{ .call = .{ .callee = "unknown", .callee_span = span, .args = &.{} } });
    try std.testing.expectEqualDeep(LoopReach.opaque_flow, LoopReach.ofExpr(&call));
}

test "literal match and false guard preserve unmatched completion" {
    var zero = makeExpr(.{ .int = 0 });
    var one = makeExpr(.{ .int = 1 });
    var no = makeExpr(.{ .boolean = false });
    var break_stmt = makeStmt(.@"break");
    var break_block = makeBlock(&.{&break_stmt});
    var empty_block = makeBlock(&.{});
    var breaking = makeExpr(.{ .block = &break_block });
    var normal = makeExpr(.{ .block = &empty_block });
    const arms = [_]ast.ScalarMatchArm{
        .{ .pattern = &one, .value = &breaking },
        .{ .pattern = null, .wildcard = true, .guard = &no, .value = &breaking },
        .{ .pattern = null, .wildcard = true, .value = &normal },
    };
    var match = makeExpr(.{ .scalar_match = .{ .subject = &zero, .arms = &arms } });
    try std.testing.expectEqualDeep(LoopReach.normal, LoopReach.ofExpr(&match));
    const unmatched = [_]ast.ScalarMatchArm{.{ .pattern = &one, .value = &breaking }};
    var no_arm = makeExpr(.{ .scalar_match = .{ .subject = &zero, .arms = &unmatched } });
    try std.testing.expectEqualDeep(LoopReach.normal, LoopReach.ofExpr(&no_arm));
    const caught = [_]ast.ScalarMatchArm{
        .{ .pattern = &zero, .value = &normal },
        .{ .pattern = null, .wildcard = true, .value = &breaking },
    };
    var first = makeExpr(.{ .scalar_match = .{ .subject = &zero, .arms = &caught } });
    try std.testing.expectEqualDeep(LoopReach.normal, LoopReach.ofExpr(&first));
}

test "nested loop consumes transfers and empty literal skips body" {
    var yes = makeExpr(.{ .boolean = true });
    var cont = makeStmt(.@"continue");
    var brk = makeStmt(.@"break");
    var continue_body = makeBlock(&.{&cont});
    var break_body = makeBlock(&.{&brk});
    var inner = makeStmt(.{ .@"while" = .{ .cond = &yes, .body = &break_body, .has_break = true, .unconditional = true } });
    try std.testing.expectEqualDeep(LoopReach.normal, LoopReach.ofStmt(&inner));
    var infinite = makeStmt(.{ .@"while" = .{ .cond = &yes, .body = &continue_body, .has_break = false, .unconditional = true } });
    try std.testing.expectEqualDeep(LoopReach{}, LoopReach.ofStmt(&infinite));
    var empty_str = makeExpr(.{ .string = "" });
    var ret = makeStmt(.{ .@"return" = null });
    var ret_body = makeBlock(&.{&ret});
    var empty_for = makeStmt(.{ .@"for" = .{ .binding = .{ .name = "_" }, .iterable = &empty_str, .body = &ret_body } });
    try std.testing.expectEqualDeep(LoopReach.normal, LoopReach.ofStmt(&empty_for));
    var one = makeExpr(.{ .int = 1 });
    var list = makeExpr(.{ .list = &.{&one} });
    var for_continue = makeStmt(.{ .@"for" = .{ .binding = .{ .name = "_" }, .iterable = &list, .body = &continue_body } });
    try std.testing.expectEqualDeep(LoopReach.normal, LoopReach.ofStmt(&for_continue));
}

test "deferred invalid break not a transfer; recovery captures propagation" {
    var brk = makeStmt(.@"break");
    var defer_body = makeBlock(&.{&brk});
    var defer_stmt = makeStmt(.{ .deferred = .{ .body = &defer_body, .on_error = false } });
    var body = makeBlock(&.{&defer_stmt});
    try std.testing.expect(!loopMayExit(&body, false));
    try std.testing.expect(!LoopReach.ofBlock(&body).breaks_target);
    var yes = makeExpr(.{ .boolean = true });
    const loop = ast.While{ .cond = &yes, .body = &body, .has_break = true, .unconditional = true };
    try std.testing.expect(!loop.neverFallsThrough());
    try std.testing.expect(loopLiteralBool(loop.cond) == true and !LoopReach.ofBlock(loop.body).breaks_target);
    var named = makeExpr(.{ .name = "result" });
    var attempt = makeExpr(.{ .@"try" = &named });
    var attempt_stmt = makeStmt(.{ .expr = &attempt });
    var recover_body = makeBlock(&.{&attempt_stmt});
    var recovered = makeExpr(.{ .recovery = &recover_body });
    try std.testing.expect(LoopReach.ofExpr(&attempt).propagates);
    try std.testing.expect(!LoopReach.ofExpr(&recovered).propagates);
    var defer_fail = makeStmt(.{ .deferred = .{ .body = &recover_body, .on_error = false } });
    var fallible_body = makeBlock(&.{&defer_fail});
    try std.testing.expect(loopMayExit(&fallible_body, false));
}
