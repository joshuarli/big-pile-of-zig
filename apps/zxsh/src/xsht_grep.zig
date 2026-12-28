const std = @import("std");
const zxsh = @import("zxsh.zig");
const ast = zxsh.ast;
const surface = @import("xsht_grep_match.zig");
const Bindings = surface.Bindings;
const supported = surface.supported;
const metaName = surface.metaName;

const LoopHead = struct { index: ?[]const u8, name: []const u8, iterable: *const ast.Expr };

pub const Pattern = union(enum) { expression: *const ast.Expr, loop: LoopHead, invalid: []const u8, unsupported };

pub fn parse(arena: std.mem.Allocator, text: []const u8) !Pattern {
    const trimmed = std.mem.trimStart(u8, text, " \t\r\n");
    const loop = trimmed.len > 3 and std.mem.startsWith(u8, trimmed, "for") and std.ascii.isWhitespace(trimmed[3]);
    const wrapped = if (loop)
        try std.fmt.allocPrint(arena, "{s} {{}}", .{text})
    else
        try std.fmt.allocPrint(arena, "let _x = {s}", .{text});
    const source = try zxsh.Source.init(arena, "<pattern>", wrapped);
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    const program = try zxsh.parser.parseFile(arena, source, source.files[0], 0, &diagnostics);
    if (diagnostics.has()) return .{ .invalid = diagnostics.ordered()[0].message };
    if (program.stmts.len == 0) return .{ .invalid = "no statements" };
    const first = program.stmts[0];
    if (loop) {
        if (program.stmts.len != 1 or first.kind != .@"for") return .{ .invalid = "expected one `for` loop head" };
        const iteration = first.kind.@"for";
        const head = iteration.head(false);
        if (head.item != .name) return .{ .invalid = "a `for` pattern binds names or metavariables" };
        if (!supported(head.source) or iteration.pipeline or iteration.body.stmts.len != 0) return .unsupported;
        return .{ .loop = .{ .index = head.index, .name = head.item.name, .iterable = head.source } };
    }
    if (program.stmts.len != 1 or first.kind != .let) return .{ .invalid = "unexpected form" };
    if (!supported(first.kind.let.value)) return .unsupported;
    return .{ .expression = first.kind.let.value };
}

const Match = struct { span: @import("source.zig").Span, bindings: Bindings };

fn find(arena: std.mem.Allocator, pattern: Pattern, source: zxsh.Source) ![]Match {
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    const program = try zxsh.parser.parseFile(arena, source, source.files[0], 0, &diagnostics);
    if (diagnostics.has()) return &.{};
    const nodes = try arena.alloc(?*const ast.Expr, program.expr_count);
    @memset(nodes, null);
    var loops: std.ArrayList(*const ast.Stmt) = .empty;
    try visit(arena, program.stmts, nodes, if (pattern == .loop) &loops else null);
    var found: std.ArrayList(Match) = .empty;
    var bindings: Bindings = .empty;
    switch (pattern) {
        .expression => |query| for (nodes) |maybe_expr| {
            const expr = maybe_expr orelse continue;
            if (expr.kind == .spread or expr.kind == .named_spread) continue;
            bindings.clearRetainingCapacity();
            if (try surface.matchNode(arena, source.text, &bindings, query, expr)) try found.append(arena, .{ .span = expr.span, .bindings = try bindings.clone(arena) });
        },
        .loop => |query| for (loops.items) |statement| {
            const head = statement.kind.@"for".head(false);
            if ((head.index == null) != (query.index == null)) continue;
            if (query.index) |name| if (!metaName(name) and !std.mem.eql(u8, name, head.index.?)) continue;
            if (!metaName(query.name) and (head.item != .name or !std.mem.eql(u8, query.name, head.item.name))) continue;
            bindings.clearRetainingCapacity();
            if (try surface.matchNode(arena, source.text, &bindings, query.iterable, head.source)) try found.append(arena, .{ .span = statement.span, .bindings = .empty });
        },
        else => unreachable,
    }
    std.mem.sort(Match, found.items, {}, struct {
        fn lessThan(_: void, a: Match, b: Match) bool {
            return a.span.start < b.span.start or (a.span.start == b.span.start and a.span.end > b.span.end);
        }
    }.lessThan);
    return found.items;
}

pub fn matches(arena: std.mem.Allocator, pattern: Pattern, source: zxsh.Source) ![]const u32 {
    const found = try find(arena, pattern, source);
    const offsets = try arena.alloc(u32, found.len);
    for (found, offsets) |m, *offset| offset.* = m.span.start;
    return offsets;
}

pub fn replacements(arena: std.mem.Allocator, pattern: Pattern, template: []const u8, source: zxsh.Source) ![]zxsh.diag.SourceEdit {
    const prefix = "let _x = ";
    const text = try std.fmt.allocPrint(arena, "{s}{s}", .{ prefix, template });
    const replacement = try zxsh.Source.init(arena, "<replacement>", text);
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    const program = try zxsh.parser.parse(arena, replacement, &diagnostics);
    if (diagnostics.has()) return &.{};
    if (program.stmts.len != 1 or program.stmts[0].kind != .let) return &.{};
    const root = program.stmts[0].kind.let.value;
    const nodes = try arena.alloc(?*const ast.Expr, program.expr_count);
    @memset(nodes, null);
    try visit(arena, program.stmts, nodes, null);
    var edits: std.ArrayList(zxsh.diag.SourceEdit) = .empty;
    var end: u32 = 0;
    for (try find(arena, pattern, source)) |m| {
        if (m.span.start < end) continue;
        if (root.kind != .retry_delays and root.kind != .retry_backoff and root.kind != .scalar_match) {
            const replacement_text = (try surface.renderTemplate(arena, root, text, &m.bindings, source.text)) orelse continue;
            try edits.append(arena, .{ .span = m.span, .replacement = replacement_text });
            end = m.span.end;
            continue;
        }
        var splice: std.ArrayList(zxsh.diag.SourceEdit) = .empty;
        for (nodes) |maybe_expr| {
            const expr = maybe_expr orelse continue;
            if (expr.kind != .name) continue;
            const bound = m.bindings.get(expr.kind.name) orelse continue;
            try splice.append(arena, .{ .span = expr.span, .replacement = source.slice(bound.span) });
        }
        const substituted = (try @import("handler_tools.zig").applyEdits(arena, text, splice.items)) orelse continue;
        try edits.append(arena, .{ .span = m.span, .replacement = substituted[prefix.len..] });
        end = m.span.end;
    }
    return edits.items;
}

fn visit(arena: std.mem.Allocator, value: anytype, nodes: []?*const ast.Expr, loops: ?*std.ArrayList(*const ast.Stmt)) std.mem.Allocator.Error!void {
    const T = @TypeOf(value);
    if (T == *ast.Expr or T == *const ast.Expr) {
        if (nodes[value.id] != null) return;
        nodes[value.id] = value;
    } else if (T == *ast.Stmt or T == *const ast.Stmt) {
        if (loops) |list| {
            if (value.kind == .@"for" and !value.kind.@"for".pipeline) try list.append(arena, value);
        }
    }
    switch (@typeInfo(T)) {
        .pointer => |pointer| switch (pointer.size) {
            .one => try visit(arena, value.*, nodes, loops),
            .slice => if (pointer.child != u8) {
                for (value) |child| try visit(arena, child, nodes, loops);
            },
            else => {},
        },
        .optional => if (value) |child| try visit(arena, child, nodes, loops),
        .@"struct" => |record| inline for (record.field_names) |field| {
            try visit(arena, @field(value, field), nodes, loops);
        },
        .@"union" => |info| if (info.tag_type != null) {
            switch (value) {
                inline else => |child| try visit(arena, child, nodes, loops),
            }
        },
        else => {},
    }
}

