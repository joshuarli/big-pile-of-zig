const std = @import("std");
const zxsh = @import("zxsh.zig");
const ast = zxsh.ast;

pub const Pattern = union(enum) { expression: *const ast.Expr, invalid: []const u8, unsupported };

pub fn parse(arena: std.mem.Allocator, text: []const u8) !Pattern {
    const wrapped = try std.fmt.allocPrint(arena, "let _x = {s}", .{text});
    const source = try zxsh.Source.init(arena, "<pattern>", wrapped);
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    const program = try zxsh.parser.parseFile(arena, source, source.files[0], 0, &diagnostics);
    if (diagnostics.has()) return .{ .invalid = diagnostics.ordered()[0].message };
    if (program.stmts.len == 0) return .{ .invalid = "no statements" };
    const first = program.stmts[0];
    if (first.kind != .let) return .{ .invalid = "unexpected form" };
    if (!supported(first.kind.let.value)) return .unsupported;
    return .{ .expression = first.kind.let.value };
}

fn supported(node: *const ast.Expr) bool {
    return switch (node.kind) {
        .name, .int, .uint, .float, .boolean, .duration, .null, .string, .path, .bytes => true,
        .method => |method| method.named.len == 0 and supported(method.receiver) and supportedItems(method.args),
        .call => |call| call.named.len == 0 and supportedItems(call.args),
        .field => |field| supported(field.target),
        .binary => |binary| supported(binary.lhs) and supported(binary.rhs),
        .list => |items| supportedItems(items),
        .paren => |inner| supported(inner),
        else => false,
    };
}

fn supportedItems(items: []const *ast.Expr) bool {
    for (items) |item| if (!supported(item)) return false;
    return true;
}

pub fn matches(arena: std.mem.Allocator, pattern: *const ast.Expr, source: zxsh.Source) ![]const u32 {
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    const program = try zxsh.parser.parseFile(arena, source, source.files[0], 0, &diagnostics);
    if (diagnostics.has()) return &.{};
    const nodes = try arena.alloc(?*const ast.Expr, program.expr_count);
    @memset(nodes, null);
    visit(program.stmts, nodes);
    var found: std.ArrayList(u32) = .empty;
    var bindings: std.StringHashMapUnmanaged(*const ast.Expr) = .empty;
    for (nodes) |maybe_expr| {
        const expr = maybe_expr orelse continue;
        bindings.clearRetainingCapacity();
        if (try matchNode(arena, &bindings, pattern, expr)) try found.append(arena, expr.span.start);
    }
    std.mem.sort(u32, found.items, {}, std.sort.asc(u32));
    return found.items;
}

fn visit(value: anytype, nodes: []?*const ast.Expr) void {
    const T = @TypeOf(value);
    if (T == *ast.Expr or T == *const ast.Expr) {
        if (nodes[value.id] != null) return;
        nodes[value.id] = value;
    }
    switch (@typeInfo(T)) {
        .pointer => |pointer| switch (pointer.size) {
            .one => visit(value.*, nodes),
            .slice => if (pointer.child != u8) {
                for (value) |child| visit(child, nodes);
            },
            else => {},
        },
        .optional => if (value) |child| visit(child, nodes),
        .@"struct" => |record| inline for (record.field_names) |field| {
            visit(@field(value, field), nodes);
        },
        .@"union" => |info| if (info.tag_type != null) {
            switch (value) {
                inline else => |child| visit(child, nodes),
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
        else => false,
    };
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
