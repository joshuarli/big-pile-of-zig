const std = @import("std");
const zxsh = @import("zxsh.zig");
const ast = zxsh.ast;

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

fn supported(node: *const ast.Expr) bool {
    return switch (node.kind) {
        .name, .int, .uint, .float, .boolean, .duration, .null, .string, .path, .bytes, .regex => true,
        .method => |method| method.named.len == 0 and supported(method.receiver) and supportedItems(method.args),
        .call => |call| call.named.len == 0 and supportedItems(call.args),
        .field => |field| supported(field.target),
        .binary => |binary| supported(binary.lhs) and supported(binary.rhs),
        .list => |items| supportedItems(items),
        .paren, .@"try" => |inner| supported(inner),
        .unary => |unary| supported(unary.operand),
        .scalar_match => |m| m.pattern_test and supported(m.subject) and supportedPatternArms(m.arms),
        .retry_delays => |r| supported(r.delays) and r.selector_facet == null and
            (if (r.selector) |s| supported(s) else true) and
            (if (singleExpression(r.body)) |e| supported(e) else false),
        .retry_backoff => |r| supported(r.first) and supported(r.cap) and supported(r.limit) and r.selector_facet == null and
            (if (r.selector) |s| supported(s) else true) and
            (if (singleExpression(r.body)) |e| supported(e) else false),
        else => false,
    };
}

fn singleExpression(block: *const ast.Block) ?*const ast.Expr {
    if (block.stmts.len != 1 or block.stmts[0].kind != .expr) return null;
    return block.stmts[0].kind.expr;
}

fn supportedPatternArms(arms: []const ast.ScalarMatchArm) bool {
    for (arms) |arm| {
        if (arm.wildcard) continue;
        if (arm.pattern) |pattern| {
            if (!supported(pattern) or arm.error_fields != null or arm.error_literals.len != 0 or arm.alternatives.len != 0) return false;
        } else if (arm.structural_pattern) |pattern| switch (pattern) {
            .list => |list| if (!supportedListPattern(list)) return false,
            else => return false,
        } else return false;
    }
    return true;
}

fn supportedListPattern(list: ast.ListPattern) bool {
    if (list.tail != null) return false;
    for (list.elements) |element| switch (element) {
        .literals => |literals| if (!supportedItems(literals)) return false,
        .discard => {},
        .list => |nested| if (!supportedListPattern(nested)) return false,
        else => return false,
    };
    return true;
}

fn matchListPattern(arena: std.mem.Allocator, bindings: ?*Bindings, left: ast.ListPattern, right: ast.ListPattern) std.mem.Allocator.Error!bool {
    if (left.rest != right.rest or left.elements.len != right.elements.len) return false;
    for (left.elements, right.elements) |a, b| {
        if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
        switch (a) {
            .literals => |literals| {
                if (literals.len != b.literals.len) return false;
                for (literals, b.literals) |literal, other| if (!try matchNode(arena, bindings, literal, other)) return false;
            },
            .list => |nested| if (!try matchListPattern(arena, bindings, nested, b.list)) return false,
            else => {},
        }
    }
    return true;
}

fn supportedItems(items: []const *ast.Expr) bool {
    for (items) |item| if (!supported(item)) return false;
    return true;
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
            bindings.clearRetainingCapacity();
            if (try matchNode(arena, &bindings, query, expr)) try found.append(arena, .{ .span = expr.span, .bindings = try bindings.clone(arena) });
        },
        .loop => |query| for (loops.items) |statement| {
            const head = statement.kind.@"for".head(false);
            if ((head.index == null) != (query.index == null)) continue;
            if (query.index) |name| if (!metaName(name) and !std.mem.eql(u8, name, head.index.?)) continue;
            if (!metaName(query.name) and (head.item != .name or !std.mem.eql(u8, query.name, head.item.name))) continue;
            bindings.clearRetainingCapacity();
            if (try matchNode(arena, &bindings, query.iterable, head.source)) try found.append(arena, .{ .span = statement.span, .bindings = .empty });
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
    const nodes = try arena.alloc(?*const ast.Expr, program.expr_count);
    @memset(nodes, null);
    try visit(arena, program.stmts, nodes, null);
    var edits: std.ArrayList(zxsh.diag.SourceEdit) = .empty;
    var end: u32 = 0;
    for (try find(arena, pattern, source)) |m| {
        if (m.span.start < end) continue;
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

const Bindings = std.StringHashMapUnmanaged(*const ast.Expr);

fn matchNode(arena: std.mem.Allocator, bindings: ?*Bindings, pattern: *const ast.Expr, target: *const ast.Expr) std.mem.Allocator.Error!bool {
    if (pattern.kind == .paren) return matchNode(arena, bindings, pattern.kind.paren, target);
    if (target.kind == .paren) return matchNode(arena, bindings, pattern, target.kind.paren);
    if (pattern.kind == .name) {
        const name = pattern.kind.name;
        if (bindings) |map| {
            if (metaName(name)) {
                const bound = try map.getOrPut(arena, name);
                if (bound.found_existing) return matchNode(arena, null, bound.value_ptr.*, target);
                bound.value_ptr.* = target;
                return true;
            }
        }
    }
    if (std.meta.activeTag(pattern.kind) != std.meta.activeTag(target.kind)) return false;
    return switch (pattern.kind) {
        .name => |name| std.mem.eql(u8, name, target.kind.name),
        .int => |number| number == target.kind.int,
        .uint => |number| number == target.kind.uint,
        .float => |number| number == target.kind.float,
        .duration => |time| time == target.kind.duration,
        .boolean => |value| value == target.kind.boolean,
        .null => true,
        .string => |text| std.mem.eql(u8, text, target.kind.string),
        .path => |text| std.mem.eql(u8, text, target.kind.path),
        .bytes => |bytes| std.mem.eql(u8, bytes, target.kind.bytes),
        .regex => |text| std.mem.eql(u8, text, target.kind.regex),
        .@"try" => |inner| try matchNode(arena, bindings, inner, target.kind.@"try"),
        .unary => |unary| unary.op == target.kind.unary.op and
            try matchNode(arena, bindings, unary.operand, target.kind.unary.operand),
        .method => |call| std.mem.eql(u8, call.name, target.kind.method.name) and
            target.kind.method.named.len == 0 and
            try matchNode(arena, bindings, call.receiver, target.kind.method.receiver) and
            try matchItems(arena, bindings, call.args, target.kind.method.args),
        .call => |call| std.mem.eql(u8, call.callee, target.kind.call.callee) and
            target.kind.call.named.len == 0 and
            try matchItems(arena, bindings, call.args, target.kind.call.args),
        .field => |field| std.mem.eql(u8, field.name, target.kind.field.name) and
            field.access == target.kind.field.access and
            try matchNode(arena, bindings, field.target, target.kind.field.target),
        .binary => |binary| binary.op == target.kind.binary.op and
            try matchNode(arena, bindings, binary.lhs, target.kind.binary.lhs) and
            try matchNode(arena, bindings, binary.rhs, target.kind.binary.rhs),
        .list => |items| try matchItems(arena, bindings, items, target.kind.list),
        .scalar_match => |m| target.kind.scalar_match.pattern_test and
            try matchNode(arena, bindings, m.subject, target.kind.scalar_match.subject) and
            try matchPatternArms(arena, bindings, m.arms, target.kind.scalar_match.arms),
        .retry_delays => |r| blk: {
            const other = target.kind.retry_delays;
            if (!std.mem.eql(u8, r.selector_facet orelse "", other.selector_facet orelse "")) break :blk false;
            if ((r.selector == null) != (other.selector == null)) break :blk false;
            if (r.selector) |s| if (!try matchNode(arena, bindings, s, other.selector.?)) break :blk false;
            break :blk try matchNode(arena, bindings, r.delays, other.delays) and
                try matchNode(arena, bindings, singleExpression(r.body) orelse return false, singleExpression(other.body) orelse return false);
        },
        .retry_backoff => |r| blk: {
            const other = target.kind.retry_backoff;
            if (!std.mem.eql(u8, r.selector_facet orelse "", other.selector_facet orelse "")) break :blk false;
            if ((r.selector == null) != (other.selector == null)) break :blk false;
            if (r.selector) |s| if (!try matchNode(arena, bindings, s, other.selector.?)) break :blk false;
            break :blk try matchNode(arena, bindings, r.first, other.first) and
                try matchNode(arena, bindings, r.cap, other.cap) and
                try matchNode(arena, bindings, r.limit, other.limit) and
                try matchNode(arena, bindings, singleExpression(r.body) orelse return false, singleExpression(other.body) orelse return false);
        },
        else => false,
    };
}

fn matchPatternArms(arena: std.mem.Allocator, bindings: ?*Bindings, left: []const ast.ScalarMatchArm, right: []const ast.ScalarMatchArm) std.mem.Allocator.Error!bool {
    if (left.len != right.len or !supportedPatternArms(right)) return false;
    for (left, right) |a, b| {
        if (a.wildcard != b.wildcard) return false;
        if (a.wildcard) continue;
        if (a.pattern) |pattern| {
            if (!try matchNode(arena, bindings, pattern, b.pattern orelse return false)) return false;
        } else {
            const a_shape = a.structural_pattern orelse return false;
            const other = b.structural_pattern orelse return false;
            if (a_shape != .list or other != .list) return false;
            if (!try matchListPattern(arena, bindings, a_shape.list, other.list)) return false;
        }
    }
    return true;
}

fn matchItems(arena: std.mem.Allocator, bindings: ?*Bindings, left: []const *ast.Expr, right: []const *ast.Expr) std.mem.Allocator.Error!bool {
    if (left.len != right.len) return false;
    for (left, right) |a, b| {
        if (!try matchNode(arena, bindings, a, b)) return false;
    }
    return true;
}

fn metaName(name: []const u8) bool {
    if (name.len == 0 or !std.ascii.isUpper(name[0])) return false;
    for (name) |byte| {
        if (!(std.ascii.isUpper(byte) or std.ascii.isDigit(byte) or byte == '_')) return false;
    }
    return true;
}
