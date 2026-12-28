//! Checker-only reveal directives are valid in an ordinary standalone root
//! call, not inside a prepared function or other statement. The checker facts
//! are authoritative: a token spelling in comments/strings is never a site.
//! A real unrelated lowering/verification error is reported before this
//! compatibility boundary is applied.
const std = @import("std");
const ast = @import("ast.zig");
const diag = @import("diag.zig");
const Source = @import("source.zig").Source;
const Span = @import("source.zig").Span;

pub const Reveal = struct {
    id: u32,
    call: Span,
    argument: Span,
    type_name: []const u8,
};

pub const Module = struct {
    statements: []const *ast.Stmt,
};

const Kind = enum { standalone, function, top_level, unknown };

const Site = struct {
    reveal: Reveal,
    ordinal: usize,
    module: usize,
    check_rank: usize,
    owner: usize,
    kind: Kind,
    primary: Span,
};

pub const Observation = struct {
    notes: []const diag.Diagnostic = &.{},
    blocker: ?diag.Diagnostic = null,
};

fn contains(outer: Span, inner: Span) bool {
    return outer.start <= inner.start and inner.start <= inner.end and inner.end <= outer.end;
}

fn valid(source: Source, span: Span) bool {
    if (span.start >= span.end or span.end > source.text.len) return false;
    const file = source.fileAt(span.start);
    return span.start >= file.start and span.end <= file.end;
}

fn statementPrimary(source: Source, statement: *const ast.Stmt) Span {
    return switch (statement.kind) {
        .let, .assign, .env_assign, .expr, .command, .assert, .@"return", .fail, .yield, .exit => source.statementExtent(statement.span),
        else => statement.span,
    };
}

fn standalone(statement: *const ast.Stmt, reveals: []const Reveal) bool {
    if (statement.kind != .expr) return false;
    var expression: *const ast.Expr = statement.kind.expr;
    while (expression.kind == .paren) expression = expression.kind.paren;
    if (expression.kind != .call) return false;
    // The reference drops the whole standalone directive, including checked
    // nested reveal arguments. This is not a blanket exemption for any call.
    for (reveals) |reveal| {
        if (reveal.id == expression.id and reveal.call.start == expression.span.start and reveal.call.end == expression.span.end) return true;
    }
    return false;
}

fn classify(source: Source, modules: []const Module, order: []const u32, reveals: []const Reveal, reveal: Reveal, ordinal: usize) Site {
    const unknown: Site = .{
        .reveal = reveal,
        .ordinal = ordinal,
        .module = modules.len,
        .check_rank = order.len,
        .owner = 0,
        .kind = .unknown,
        .primary = reveal.call,
    };
    if (!valid(source, reveal.call) or !valid(source, reveal.argument) or !contains(reveal.call, reveal.argument)) return unknown;
    const name = "reveal_type";
    const bytes = source.slice(reveal.call);
    if (bytes.len <= name.len or !std.mem.startsWith(u8, bytes, name) or (bytes[name.len] != '(' and !std.ascii.isWhitespace(bytes[name.len]))) return unknown;
    // The callee is the first token of a checker-authenticated call. A
    // separate source search for a matching spelling is deliberately absent.
    const callee: Span = .{ .start = reveal.call.start, .end = reveal.call.start + @as(u32, @intCast(name.len)) };
    for (modules, 0..) |module, module_index| {
        for (module.statements, 0..) |statement, index| {
            if (!contains(statement.span, reveal.call)) continue;
            const check_rank = for (order, 0..) |m, rank| {
                if (m == module_index) break rank;
            } else order.len;
            const kind: Kind = if (statement.kind == .func)
                .function
            else if (module_index == 0 and standalone(statement, reveals))
                .standalone
            else
                .top_level;
            return .{
                .reveal = reveal,
                .ordinal = ordinal,
                .module = module_index,
                .check_rank = check_rank,
                .owner = index,
                .kind = kind,
                .primary = if (kind == .function) callee else statementPrimary(source, statement),
            };
        }
    }
    return unknown;
}

fn noteBefore(_: void, left: Site, right: Site) bool {
    if (left.check_rank != right.check_rank) return left.check_rank < right.check_rank;
    const lf = left.kind == .function;
    const rf = right.kind == .function;
    if (lf != rf) return lf;
    if (left.owner != right.owner) return left.owner < right.owner;
    return left.ordinal < right.ordinal;
}

/// The checked reference reports function failure before top-level boundary
/// failure. Within its first failing function the last checked unsupported
/// call wins; within its first top-level statement the first checked site
/// supplies the secondary label (the primary remains the whole statement).
fn blockerBefore(left: Site, right: Site) bool {
    const lf = left.kind == .function;
    const rf = right.kind == .function;
    if (lf != rf) return lf;
    if (left.module != right.module) return left.module < right.module;
    if (left.owner != right.owner) return left.owner < right.owner;
    return if (lf) left.ordinal > right.ordinal else left.ordinal < right.ordinal;
}

pub fn observe(arena: std.mem.Allocator, source: Source, modules: []const Module, order: []const u32, reveals: []const Reveal) std.mem.Allocator.Error!Observation {
    if (reveals.len == 0) return .{};
    const sites = try arena.alloc(Site, reveals.len);
    var blocker: ?Site = null;
    for (reveals, sites, 0..) |reveal, *site, ordinal| {
        site.* = classify(source, modules, order, reveals, reveal, ordinal);
        if (site.kind != .function and site.kind != .top_level) continue;
        if (blocker == null or blockerBefore(site.*, blocker.?)) blocker = site.*;
    }
    std.mem.sort(Site, sites, {}, noteBefore);
    const notes = try arena.alloc(diag.Diagnostic, sites.len);
    var count: usize = 0;
    for (sites) |site| {
        if (!valid(source, site.reveal.argument)) continue;
        notes[count] = .{
            .severity = .note,
            .code = "check.reveal-type",
            .message = try std.fmt.allocPrint(arena, "revealed type: {s}", .{site.reveal.type_name}),
            .span = site.reveal.argument,
            .label = "expression has this type",
        };
        count += 1;
    }
    const shown = notes[0..count];
    if (blocker) |site| {
        const message = "cannot prepare code containing a nested `reveal_type`; use a standalone top-level call in `xsht check`";
        return .{
            .notes = shown,
            .blocker = .{
                .code = "compact.indexed-build",
                .message = message,
                .span = site.primary,
                .label = message,
                .secondary = try arena.dupe(diag.Secondary, &.{.{ .span = site.reveal.call, .label = "checker-only directive" }}),
                .note = if (site.kind == .function)
                    "this function cannot be compiled yet: call `reveal_type`"
                else
                    "indexed IR could not encode `top_level_boundary_blocker`",
            },
        };
    }
    return .{ .notes = shown };
}

fn spanOf(text: []const u8, needle: []const u8) Span {
    const start = std.mem.indexOf(u8, text, needle).?;
    return .{ .start = @intCast(start), .end = @intCast(start + needle.len) };
}

test "top-level expression exemption follows checked root identity, not inner spelling" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const text = "(reveal_type(reveal_type(1)))\n";
    const source = try Source.init(arena, "main.xsh", text);
    var inner: ast.Expr = .{ .id = 1, .span = spanOf(text, "reveal_type(1)"), .kind = .{ .call = .{ .callee = "reveal_type", .callee_span = .{ .start = 13, .end = 24 }, .args = &.{} } } };
    var outer: ast.Expr = .{ .id = 2, .span = spanOf(text, "reveal_type(reveal_type(1))"), .kind = .{ .call = .{ .callee = "reveal_type", .callee_span = .{ .start = 1, .end = 12 }, .args = &.{&inner} } } };
    var paren: ast.Expr = .{ .id = 3, .span = .{ .start = 0, .end = @intCast(text.len - 1) }, .kind = .{ .paren = &outer } };
    var stmt: ast.Stmt = .{ .span = paren.span, .kind = .{ .expr = &paren } };
    const reveals = [_]Reveal{
        .{ .id = 1, .call = inner.span, .argument = spanOf(text, "1"), .type_name = "Int" },
        .{ .id = 2, .call = outer.span, .argument = inner.span, .type_name = "Unit" },
    };
    const result = try observe(arena, source, &.{.{ .statements = &.{&stmt} }}, &.{0}, &reveals);
    try std.testing.expectEqual(@as(usize, 2), result.notes.len);
    try std.testing.expect(result.blocker == null);
    const nested = try observe(arena, source, &.{.{ .statements = &.{&stmt} }}, &.{0}, reveals[0..1]);
    try std.testing.expect(nested.blocker != null);
}

test "functions precede top statements and last failing function site is selected" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const text = "if true { reveal_type(1) }\nproc f() { reveal_type(true); reveal_type(2) }\n";
    const source = try Source.init(arena, "main.xsh", text);
    var cond: ast.Expr = .{ .id = 0, .span = spanOf(text, "true"), .kind = .{ .boolean = true } };
    var body: ast.Block = .{ .span = .{ .start = 8, .end = 26 }, .stmts = &.{} };
    var top: ast.Stmt = .{ .span = .{ .start = 0, .end = 26 }, .kind = .{ .@"if" = .{ .cond = &cond, .then = &body, .otherwise = null } } };
    const fn_span = spanOf(text, "proc f() { reveal_type(true); reveal_type(2) }");
    var fnbody: ast.Block = .{ .span = fn_span, .stmts = &.{} };
    var decl: ast.Func = .{
        .kind = .proc,
        .name = "f",
        .name_span = .{ .start = fn_span.start + 5, .end = fn_span.start + 6 },
        .params = &.{},
        .ret = null,
        .effects = null,
        .body = &fnbody,
        .span = fn_span,
    };
    var function: ast.Stmt = .{ .span = fn_span, .kind = .{ .func = &decl } };
    const first = spanOf(text, "reveal_type(1)");
    const middle = spanOf(text, "reveal_type(true)");
    const final = spanOf(text, "reveal_type(2)");
    const input = [_]Reveal{
        .{ .id = 1, .call = first, .argument = .{ .start = first.end - 2, .end = first.end - 1 }, .type_name = "Int" },
        .{ .id = 2, .call = middle, .argument = .{ .start = middle.end - 5, .end = middle.end - 1 }, .type_name = "Bool" },
        .{ .id = 3, .call = final, .argument = .{ .start = final.end - 2, .end = final.end - 1 }, .type_name = "Int" },
    };
    const result = try observe(arena, source, &.{.{ .statements = &.{ &top, &function } }}, &.{0}, &input);
    try std.testing.expectEqualStrings("revealed type: Bool", result.notes[0].message);
    try std.testing.expectEqual(middle.end - 5, result.notes[0].span.start);
    try std.testing.expectEqual(final.start, result.blocker.?.span.start);
    try std.testing.expectEqual(final.start + 11, result.blocker.?.span.end);
    try std.testing.expectEqual(final, result.blocker.?.secondary[0].span);
    try std.testing.expectEqualStrings("this function cannot be compiled yet: call `reveal_type`", result.blocker.?.note.?);
    const only_top = try observe(arena, source, &.{.{ .statements = &.{&top} }}, &.{0}, input[0..1]);
    try std.testing.expectEqual(top.span, only_top.blocker.?.span);
    try std.testing.expectEqualStrings("indexed IR could not encode `top_level_boundary_blocker`", only_top.blocker.?.note.?);
}

test "binding extent uses written terminator without eating the following statement" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    for ([_][]const u8{ "let value = reveal_type(1)   \n", "let value = reveal_type(1); print 4\n", "let value = reveal_type(1) # comment\n", "let value = reveal_type(1)" }, [_]u32{ 30, 27, 27, 26 }) |text, expected_end| {
        const source = try Source.init(arena, "main.xsh", text);
        const call = spanOf(text, "reveal_type(1)");
        var expr: ast.Expr = .{ .id = 1, .span = call, .kind = .{ .call = .{ .callee = "reveal_type", .callee_span = .{ .start = call.start, .end = call.start + 11 }, .args = &.{} } } };
        var stmt: ast.Stmt = .{ .span = .{ .start = 0, .end = call.end }, .kind = .{ .let = .{ .mutable = false, .constant = false, .name = "value", .name_span = spanOf(text, "value"), .ty = null, .value = &expr } } };
        const input = Reveal{ .id = 1, .call = call, .argument = .{ .start = call.end - 2, .end = call.end - 1 }, .type_name = "Int" };
        const observed = try observe(arena, source, &.{.{ .statements = &.{&stmt} }}, &.{0}, &.{input});
        try std.testing.expectEqual(expected_end, observed.blocker.?.span.end);
        try std.testing.expectEqual(call, observed.blocker.?.secondary[0].span);
    }
}

test "dependency observation order does not displace entry blocker priority" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const root = "let r = reveal_type(true)\n";
    const helper = "let h = reveal_type(1)\n";
    const source = try Source.initFiles(arena, &.{
        .{ .path = "main.xsh", .text = root },
        .{ .path = "helper.xsh", .text = helper },
    });
    const root_call = spanOf(source.text, "reveal_type(true)");
    const helper_call = spanOf(source.text, "reveal_type(1)");
    var rexpr: ast.Expr = .{ .id = 1, .span = root_call, .kind = .{ .call = .{ .callee = "reveal_type", .callee_span = .{ .start = root_call.start, .end = root_call.start + 11 }, .args = &.{} } } };
    var hexpr: ast.Expr = .{ .id = 2, .span = helper_call, .kind = .{ .call = .{ .callee = "reveal_type", .callee_span = .{ .start = helper_call.start, .end = helper_call.start + 11 }, .args = &.{} } } };
    var rstmt: ast.Stmt = .{ .span = .{ .start = 0, .end = root_call.end }, .kind = .{ .let = .{ .mutable = false, .constant = false, .name = "r", .name_span = .{ .start = 4, .end = 5 }, .ty = null, .value = &rexpr } } };
    var hstmt: ast.Stmt = .{ .span = .{ .start = @intCast(root.len), .end = helper_call.end }, .kind = .{ .let = .{ .mutable = false, .constant = false, .name = "h", .name_span = .{ .start = @intCast(root.len + 4), .end = @intCast(root.len + 5) }, .ty = null, .value = &hexpr } } };
    const input = [_]Reveal{
        .{ .id = 1, .call = root_call, .argument = .{ .start = root_call.end - 5, .end = root_call.end - 1 }, .type_name = "Bool" },
        .{ .id = 2, .call = helper_call, .argument = .{ .start = helper_call.end - 2, .end = helper_call.end - 1 }, .type_name = "Int" },
        .{ .id = 3, .call = .{ .start = 0, .end = 10000 }, .argument = .{ .start = 10001, .end = 10002 }, .type_name = "invalid" },
    };
    const result = try observe(arena, source, &.{ .{ .statements = &.{&rstmt} }, .{ .statements = &.{&hstmt} } }, &.{ 1, 0 }, &input);
    try std.testing.expectEqual(@as(usize, 2), result.notes.len);
    try std.testing.expectEqualStrings("revealed type: Int", result.notes[0].message);
    try std.testing.expectEqualStrings("revealed type: Bool", result.notes[1].message);
    try std.testing.expectEqual(root_call, result.blocker.?.secondary[0].span);
}
