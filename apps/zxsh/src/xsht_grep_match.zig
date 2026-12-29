//! Structural matching over written syntax, never over a lowered argument list.
const std = @import("std");
const ast = @import("ast.zig");
pub const Bindings = std.StringHashMapUnmanaged(*const ast.Expr);
pub fn supported(node: *const ast.Expr) bool {
    return switch (node.kind) {
        .name, .int, .uint, .float, .boolean, .duration, .null, .string, .path, .bytes, .regex => true,
        .method => |method| !method.conversion and !method.indexed_call and supported(method.receiver) and supportedArgs(method.args, method.named),
        .call => |call| supportedArgs(call.args, call.named),
        .field => |field| supported(field.target),
        .binary => |binary| supported(binary.lhs) and supported(binary.rhs),
        .list => |items| supportedArgs(items, &.{}),
        .index => |idx| supported(idx.target) and supported(idx.index),
        .slice => |slice| supported(slice.target) and optionalSupported(slice.start) and optionalSupported(slice.end),
        .record => |fields| supportedFields(fields),
        .record_spread, .record_update => |entries| supportedEntries(entries),
        .map => |entries| supportedMap(entries),
        .recovery => |body| if (singleExpression(body)) |e| supported(e) else false,
        .error_context => |context| supported(context.label) and (if (singleExpression(context.body)) |e| supported(e) else false),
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
    if (list.tail != null or list.alias != null) return false;
    for (list.elements) |element| switch (element) {
        .literals => |literals| if (!supportedItems(literals)) return false,
        .discard => {},
        .list => |nested| if (!supportedListPattern(nested)) return false,
        else => return false,
    };
    return true;
}

fn matchListPattern(arena: std.mem.Allocator, source: []const u8, bindings: ?*Bindings, left: ast.ListPattern, right: ast.ListPattern) std.mem.Allocator.Error!bool {
    if (left.alias != null or right.alias != null or left.rest != right.rest or left.elements.len != right.elements.len) return false;
    for (left.elements, right.elements) |a, b| {
        if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
        switch (a) {
            .literals => |literals| {
                if (literals.len != b.literals.len) return false;
                for (literals, b.literals) |literal, other| if (!try matchNode(arena, source, bindings, literal, other)) return false;
            },
            .list => |nested| if (!try matchListPattern(arena, source, bindings, nested, b.list)) return false,
            .discard => {},
            else => return false,
        }
    }
    return true;
}

fn supportedItems(items: []const *ast.Expr) bool {
    for (items) |item| if (!supported(item)) return false;
    return true;
}

pub fn matchNode(arena: std.mem.Allocator, source: []const u8, bindings: ?*Bindings, pattern: *const ast.Expr, target: *const ast.Expr) std.mem.Allocator.Error!bool {
    if (pattern.kind == .paren) return matchNode(arena, source, bindings, pattern.kind.paren, target);
    if (target.kind == .paren) return matchNode(arena, source, bindings, pattern, target.kind.paren);
    if (pattern.kind == .name) {
        const name = pattern.kind.name;
        if (bindings) |map| {
            if (metaName(name)) {
                const current = textAt(source, target.span) orelse return false;
                const bound = try map.getOrPut(arena, name);
                if (bound.found_existing) {
                    const previous = textAt(source, bound.value_ptr.*.span) orelse return false;
                    return std.mem.eql(u8, previous, current);
                }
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
        .@"try" => |inner| try matchNode(arena, source, bindings, inner, target.kind.@"try"),
        .unary => |unary| unary.op == target.kind.unary.op and
            try matchNode(arena, source, bindings, unary.operand, target.kind.unary.operand),
        .method => |call| std.mem.eql(u8, call.name, target.kind.method.name) and
            call.conversion == target.kind.method.conversion and
            call.indexed_call == target.kind.method.indexed_call and
            guardedReceiver(call.receiver) == guardedReceiver(target.kind.method.receiver) and
            try matchNode(arena, source, bindings, call.receiver, target.kind.method.receiver) and
            try matchArgs(arena, source, bindings, call.args, call.named, target.kind.method.args, target.kind.method.named),
        .call => |call| std.mem.eql(u8, call.callee, target.kind.call.callee) and
            try matchArgs(arena, source, bindings, call.args, call.named, target.kind.call.args, target.kind.call.named),
        .field => |field| std.mem.eql(u8, field.name, target.kind.field.name) and
            field.access == target.kind.field.access and
            try matchNode(arena, source, bindings, field.target, target.kind.field.target),
        .binary => |binary| binary.op == target.kind.binary.op and
            try matchNode(arena, source, bindings, binary.lhs, target.kind.binary.lhs) and
            try matchNode(arena, source, bindings, binary.rhs, target.kind.binary.rhs),
        .list => |items| try matchArgs(arena, source, bindings, items, &.{}, target.kind.list, &.{}),
        .index => |idx| idx.access == target.kind.index.access and
            try matchNode(arena, source, bindings, idx.target, target.kind.index.target) and
            try matchNode(arena, source, bindings, idx.index, target.kind.index.index),
        .slice => |slice| slice.access == target.kind.slice.access and
            try matchNode(arena, source, bindings, slice.target, target.kind.slice.target) and
            try matchOptional(arena, source, bindings, slice.start, target.kind.slice.start) and
            try matchOptional(arena, source, bindings, slice.end, target.kind.slice.end),
        .record => |fields| try matchFields(arena, source, bindings, fields, target.kind.record),
        .record_spread => |entries| try matchEntries(arena, source, bindings, entries, target.kind.record_spread),
        .record_update => |entries| try matchEntries(arena, source, bindings, entries, target.kind.record_update),
        .map => |entries| try matchMap(arena, source, bindings, entries, target.kind.map),
        .recovery => |body| try matchNode(arena, source, bindings, singleExpression(body) orelse return false, singleExpression(target.kind.recovery) orelse return false),
        .error_context => |context| try matchNode(arena, source, bindings, context.label, target.kind.error_context.label) and
            try matchNode(arena, source, bindings, singleExpression(context.body) orelse return false, singleExpression(target.kind.error_context.body) orelse return false),
        .scalar_match => |m| target.kind.scalar_match.pattern_test and
            try matchNode(arena, source, bindings, m.subject, target.kind.scalar_match.subject) and
            try matchPatternArms(arena, source, bindings, m.arms, target.kind.scalar_match.arms),
        .retry_delays => |r| blk: {
            const other = target.kind.retry_delays;
            if (!std.mem.eql(u8, r.selector_facet orelse "", other.selector_facet orelse "")) break :blk false;
            if ((r.selector == null) != (other.selector == null)) break :blk false;
            if (r.selector) |s| if (!try matchNode(arena, source, bindings, s, other.selector.?)) break :blk false;
            break :blk try matchNode(arena, source, bindings, r.delays, other.delays) and
                try matchNode(arena, source, bindings, singleExpression(r.body) orelse return false, singleExpression(other.body) orelse return false);
        },
        .retry_backoff => |r| blk: {
            const other = target.kind.retry_backoff;
            if (!std.mem.eql(u8, r.selector_facet orelse "", other.selector_facet orelse "")) break :blk false;
            if ((r.selector == null) != (other.selector == null)) break :blk false;
            if (r.selector) |s| if (!try matchNode(arena, source, bindings, s, other.selector.?)) break :blk false;
            break :blk try matchNode(arena, source, bindings, r.first, other.first) and
                try matchNode(arena, source, bindings, r.cap, other.cap) and
                try matchNode(arena, source, bindings, r.limit, other.limit) and
                try matchNode(arena, source, bindings, singleExpression(r.body) orelse return false, singleExpression(other.body) orelse return false);
        },
        else => false,
    };
}

fn matchPatternArms(arena: std.mem.Allocator, source: []const u8, bindings: ?*Bindings, left: []const ast.ScalarMatchArm, right: []const ast.ScalarMatchArm) std.mem.Allocator.Error!bool {
    if (left.len != right.len or !supportedPatternArms(right)) return false;
    for (left, right) |a, b| {
        if (a.wildcard != b.wildcard) return false;
        if (a.wildcard) continue;
        if (a.pattern) |pattern| {
            if (!try matchNode(arena, source, bindings, pattern, b.pattern orelse return false)) return false;
        } else {
            const a_shape = a.structural_pattern orelse return false;
            const other = b.structural_pattern orelse return false;
            if (a_shape != .list or other != .list) return false;
            if (!try matchListPattern(arena, source, bindings, a_shape.list, other.list)) return false;
        }
    }
    return true;
}

fn matchItems(arena: std.mem.Allocator, source: []const u8, bindings: ?*Bindings, left: []const *ast.Expr, right: []const *ast.Expr) std.mem.Allocator.Error!bool {
    if (left.len != right.len) return false;
    for (left, right) |a, b| {
        if (!try matchNode(arena, source, bindings, a, b)) return false;
    }
    return true;
}

pub fn metaName(name: []const u8) bool {
    if (name.len == 0 or !std.ascii.isUpper(name[0])) return false;
    for (name) |byte| {
        if (!(std.ascii.isUpper(byte) or std.ascii.isDigit(byte) or byte == '_')) return false;
    }
    return true;
}

fn guardedReceiver(node: *const ast.Expr) bool {
    return node.kind == .@"try" and node.guarded_method_span != null;
}

fn optionalSupported(node: ?*const ast.Expr) bool {
    return if (node) |e| supported(e) else true;
}

fn matchOptional(arena: std.mem.Allocator, source: []const u8, bindings: ?*Bindings, left: ?*const ast.Expr, right: ?*const ast.Expr) std.mem.Allocator.Error!bool {
    if (left) |a| return matchNode(arena, source, bindings, a, right orelse return false);
    return right == null;
}

/// Parser arrays separate positional and labeled arguments. Merge source order.
pub const Argument = union(enum) {
    positional: *const ast.Expr,
    splice: *const ast.Expr,
    named_spread: *const ast.Expr,
    named: ast.NamedArg,

    pub fn value(self: Argument) *const ast.Expr {
        return switch (self) {
            .positional, .splice, .named_spread => |expr| expr,
            .named => |arg| arg.value,
        };
    }
};

pub const Arguments = struct {
    positional: []const *ast.Expr,
    named: []const ast.NamedArg,
    p: usize = 0,
    n: usize = 0,

    pub fn next(self: *Arguments) ?Argument {
        if (self.p == self.positional.len and self.n == self.named.len) return null;
        if (self.p < self.positional.len and (self.n == self.named.len or self.positional[self.p].span.start < self.named[self.n].span.start)) {
            const arg = self.positional[self.p];
            self.p += 1;
            return switch (arg.kind) {
                .spread => |inner| .{ .splice = inner },
                .named_spread => |inner| .{ .named_spread = inner },
                else => .{ .positional = arg },
            };
        }
        const arg = self.named[self.n];
        self.n += 1;
        return .{ .named = arg };
    }
};

fn supportedArgs(positional: []const *ast.Expr, named: []const ast.NamedArg) bool {
    var args: Arguments = .{ .positional = positional, .named = named };
    while (args.next()) |arg| if (!supported(arg.value())) return false;
    return true;
}

fn matchArgs(arena: std.mem.Allocator, source: []const u8, bindings: ?*Bindings, left: []const *ast.Expr, left_named: []const ast.NamedArg, right: []const *ast.Expr, right_named: []const ast.NamedArg) std.mem.Allocator.Error!bool {
    if (left.len != right.len or left_named.len != right_named.len) return false;
    var pa: Arguments = .{ .positional = left, .named = left_named };
    var ta: Arguments = .{ .positional = right, .named = right_named };
    while (pa.next()) |a| {
        const b = ta.next() orelse return false;
        if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
        if (a == .named and !std.mem.eql(u8, a.named.name, b.named.name)) return false;
        if (!try matchNode(arena, source, bindings, a.value(), b.value())) return false;
    }
    return ta.next() == null;
}

fn supportedFields(fields: []const ast.RecordField) bool {
    for (fields) |field| if (!supported(field.value)) return false;
    return true;
}

fn supportedEntries(entries: []const ast.RecordEntry) bool {
    for (entries) |entry| if (!supported(entry.expression())) return false;
    return true;
}

fn supportedMap(entries: []const ast.MapEntry) bool {
    for (entries) |entry| switch (entry) {
        .pair => |pair| if (!supported(pair.key) or !supported(pair.value)) return false,
        .field => |field| if (!supported(field.value)) return false,
        .spread => |spread| if (!supported(spread.value)) return false,
    };
    return true;
}

fn matchField(arena: std.mem.Allocator, source: []const u8, bindings: ?*Bindings, left: ast.RecordField, right: ast.RecordField) std.mem.Allocator.Error!bool {
    if (!std.mem.eql(u8, left.name, right.name) or left.path_tail.len != right.path_tail.len) return false;
    for (left.path_tail, right.path_tail) |a, b| if (!std.mem.eql(u8, a, b)) return false;
    const lp = left.value.shorthand_span != null;
    const rp = right.value.shorthand_span != null;
    if (lp != rp) return false;
    // Record shorthand is a label, while call shorthand is an argument.
    return lp or try matchNode(arena, source, bindings, left.value, right.value);
}

fn matchFields(arena: std.mem.Allocator, source: []const u8, bindings: ?*Bindings, left: []const ast.RecordField, right: []const ast.RecordField) std.mem.Allocator.Error!bool {
    if (left.len != right.len) return false;
    for (left, right) |a, b| if (!try matchField(arena, source, bindings, a, b)) return false;
    return true;
}

fn matchEntries(arena: std.mem.Allocator, source: []const u8, bindings: ?*Bindings, left: []const ast.RecordEntry, right: []const ast.RecordEntry) std.mem.Allocator.Error!bool {
    if (left.len != right.len) return false;
    for (left, right) |a, b| {
        if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
        switch (a) {
            .field => |field| if (!try matchField(arena, source, bindings, field, b.field)) return false,
            .spread => |spread| if (!try matchNode(arena, source, bindings, spread.value, b.spread.value)) return false,
        }
    }
    return true;
}

fn matchMap(arena: std.mem.Allocator, source: []const u8, bindings: ?*Bindings, left: []const ast.MapEntry, right: []const ast.MapEntry) std.mem.Allocator.Error!bool {
    if (left.len != right.len) return false;
    for (left, right) |a, b| {
        if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
        switch (a) {
            .pair => |pair| {
                if (!try matchNode(arena, source, bindings, pair.key, b.pair.key)) return false;
                if (!try matchNode(arena, source, bindings, pair.value, b.pair.value)) return false;
            },
            .field => |field| if (!try matchField(arena, source, bindings, field, b.field)) return false,
            .spread => |spread| if (!try matchNode(arena, source, bindings, spread.value, b.spread.value)) return false,
        }
    }
    return true;
}

test "written argument order and splice identity are distinct" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const a = memory.allocator();
    var meta: ast.Expr = .{ .id = 0, .span = .{ .start = 2, .end = 3 }, .kind = .{ .name = "X" } };
    var value: ast.Expr = .{ .id = 1, .span = .{ .start = 2, .end = 3 }, .kind = .{ .name = "x" } };
    var splice: ast.Expr = .{ .id = 2, .span = .{ .start = 1, .end = 3 }, .kind = .{ .spread = &value } };
    var spread: ast.Expr = .{ .id = 3, .span = .{ .start = 1, .end = 3 }, .kind = .{ .named_spread = &value } };
    var psplice: ast.Expr = .{ .id = 4, .span = .{ .start = 1, .end = 3 }, .kind = .{ .spread = &meta } };
    var map: Bindings = .empty;
    try std.testing.expect(!try matchArgs(a, "  x", &map, &.{&meta}, &.{}, &.{&splice}, &.{}));
    try std.testing.expect(!try matchArgs(a, "  x", &map, &.{&psplice}, &.{}, &.{&spread}, &.{}));
    try std.testing.expect(try matchArgs(a, "  x", &map, &.{&psplice}, &.{}, &.{&splice}, &.{}));
    try std.testing.expect(map.get("X").? == &value);
    map.clearRetainingCapacity();
    var other: ast.Expr = .{ .id = 5, .span = .{ .start = 8, .end = 9 }, .kind = .{ .name = "y" } };
    const prior: ast.NamedArg = .{ .name = "flag", .name_span = .{ .start = 0, .end = 1 }, .value = &value, .span = .{ .start = 0, .end = 3 } };
    const later: ast.NamedArg = .{ .name = "flag", .name_span = .{ .start = 5, .end = 7 }, .value = &other, .span = .{ .start = 5, .end = 9 } };
    try std.testing.expect(!try matchArgs(a, "  x     y", &map, &.{&other}, &.{prior}, &.{&value}, &.{later}));
}

test "metavariable repetition uses byte identity, not numeric equivalence" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const a = memory.allocator();
    var meta: ast.Expr = .{ .id = 0, .span = .{ .start = 0, .end = 1 }, .kind = .{ .name = "X" } };
    var first: ast.Expr = .{ .id = 1, .span = .{ .start = 0, .end = 5 }, .kind = .{ .int = 1000 } };
    var second: ast.Expr = .{ .id = 2, .span = .{ .start = 6, .end = 10 }, .kind = .{ .int = 1000 } };
    var same: ast.Expr = .{ .id = 3, .span = .{ .start = 11, .end = 16 }, .kind = .{ .int = 1000 } };
    var map: Bindings = .empty;
    const source = "1_000 1000 1_000";
    try std.testing.expect(try matchNode(a, source, &map, &meta, &first));
    try std.testing.expect(!try matchNode(a, source, &map, &meta, &second));
    try std.testing.expect(try matchNode(a, source, &map, &meta, &same));
    same.span.end = 17;
    try std.testing.expect(!try matchNode(a, source, &map, &meta, &same));
}

test "guarded selector, spliced list and record label identity" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const a = memory.allocator();
    var symbol: ast.Expr = .{ .id = 0, .span = .{ .start = 0, .end = 1 }, .kind = .{ .name = "x" } };
    var literal: ast.Expr = .{ .id = 1, .span = .{ .start = 2, .end = 3 }, .kind = .{ .int = 1 } };
    var left: ast.Expr = .{ .id = 2, .span = .{ .start = 0, .end = 4 }, .kind = .{ .index = .{ .target = &symbol, .index = &literal, .access = .guarded } } };
    var right: ast.Expr = .{ .id = 3, .span = left.span, .kind = .{ .index = .{ .target = &symbol, .index = &literal } } };
    try std.testing.expect(supported(&left));
    try std.testing.expect(!try matchNode(a, "x[1]", null, &left, &right));
    right.kind.index.access = .guarded;
    try std.testing.expect(try matchNode(a, "x[1]", null, &left, &right));
    var wrapper: ast.Expr = .{ .id = 4, .span = .{ .start = 0, .end = 3 }, .kind = .{ .spread = &symbol } };
    var list1: ast.Expr = .{ .id = 5, .span = left.span, .kind = .{ .list = &.{&symbol} } };
    var list2: ast.Expr = .{ .id = 6, .span = left.span, .kind = .{ .list = &.{&wrapper} } };
    try std.testing.expect(supported(&list2));
    try std.testing.expect(!try matchNode(a, "x[1]", null, &list1, &list2));
    const field1: ast.RecordField = .{ .name = "a", .name_span = symbol.span, .value = &literal, .span = left.span, .path_tail = &.{"b"} };
    const field2: ast.RecordField = .{ .name = "a.b", .name_span = symbol.span, .value = &literal, .span = left.span };
    try std.testing.expect(!try matchField(a, "x[1]", null, field1, field2));
    try std.testing.expect(try matchField(a, "x[1]", null, field1, field1));
}

// Replacement templates have a deliberately asymmetric contract: a record
// recursively substitutes its child expressions, whereas selectors, lists,
// arithmetic and captured blocks are copied as written. These are the pinned
// Rust tool's semantics, not a new language evaluator.
const Edit = struct { start: u32, end: u32, text: []const u8 };
fn textAt(text: []const u8, span: @import("source.zig").Span) ?[]const u8 {
    if (span.start > span.end or span.end > text.len) return null;
    return text[span.start..span.end];
}

pub fn renderTemplate(arena: std.mem.Allocator, node: *const ast.Expr, template: []const u8, bindings: *const Bindings, target: []const u8) std.mem.Allocator.Error!?[]const u8 {
    const original = textAt(template, node.span) orelse return null;
    switch (node.kind) {
        .name => |name| {
            if (!metaName(name)) return original;
            const value = bindings.get(name) orelse return null;
            return textAt(target, value.span);
        },
        .record, .record_spread, .record_update, .map, .error_context => {
            var edits: std.ArrayList(Edit) = .empty;
            switch (node.kind) {
                .record => |fields| for (fields) |field| {
                    if (field.value.shorthand_span != null) continue;
                    if (!try addChild(arena, &edits, field.value, template, bindings, target)) return null;
                },
                .record_spread, .record_update => |entries| for (entries) |entry| {
                    if (entry == .field and entry.field.value.shorthand_span != null) continue;
                    if (!try addChild(arena, &edits, entry.expression(), template, bindings, target)) return null;
                },
                .map => |entries| for (entries) |entry| switch (entry) {
                    .pair => |pair| {
                        if (!try addChild(arena, &edits, pair.key, template, bindings, target)) return null;
                        if (!try addChild(arena, &edits, pair.value, template, bindings, target)) return null;
                    },
                    .field => |field| {
                        if (field.value.shorthand_span != null) continue;
                        if (!try addChild(arena, &edits, field.value, template, bindings, target)) return null;
                    },
                    .spread => |spread| if (!try addChild(arena, &edits, spread.value, template, bindings, target)) return null,
                },
                .error_context => |context| {
                    if (!try addChild(arena, &edits, context.label, template, bindings, target)) return null;
                    if (!try addChild(arena, &edits, singleExpression(context.body) orelse return null, template, bindings, target)) return null;
                },
                else => unreachable,
            }
            return applyChildren(arena, node, template, edits.items);
        },
        .call, .method => {
            // Preserve the written receiver and exact argument kinds. Named
            // labels (including argument shorthands) are not replacements.
            var edits: std.ArrayList(Edit) = .empty;
            const positional, const named = switch (node.kind) {
                .call => |call| .{ call.args, call.named },
                .method => |method| blk: {
                    if (!try addChild(arena, &edits, method.receiver, template, bindings, target)) return null;
                    break :blk .{ method.args, method.named };
                },
                else => unreachable,
            };
            var args: Arguments = .{ .positional = positional, .named = named };
            while (args.next()) |arg| {
                if (arg == .named and arg.named.value.shorthand_span != null) continue;
                if (!try addChild(arena, &edits, arg.value(), template, bindings, target)) return null;
            }
            return applyChildren(arena, node, template, edits.items);
        },
        .field => |field| {
            var edits: std.ArrayList(Edit) = .empty;
            if (!try addChild(arena, &edits, field.target, template, bindings, target)) return null;
            return applyChildren(arena, node, template, edits.items);
        },
        .@"try" => |inner| {
            var edits: std.ArrayList(Edit) = .empty;
            if (!try addChild(arena, &edits, inner, template, bindings, target)) return null;
            return applyChildren(arena, node, template, edits.items);
        },
        .paren => |inner| return renderTemplate(arena, inner, template, bindings, target),
        .scalar_match, .retry_delays, .retry_backoff => return null,
        else => return original,
    }
}

fn addChild(arena: std.mem.Allocator, edits: *std.ArrayList(Edit), node: *const ast.Expr, template: []const u8, bindings: *const Bindings, target: []const u8) std.mem.Allocator.Error!bool {
    const text = (try renderTemplate(arena, node, template, bindings, target)) orelse return false;
    try edits.append(arena, .{ .start = node.span.start, .end = node.span.end, .text = text });
    return true;
}

fn applyChildren(arena: std.mem.Allocator, node: *const ast.Expr, template: []const u8, edits: []Edit) std.mem.Allocator.Error!?[]const u8 {
    std.mem.sort(Edit, edits, {}, struct {
        fn lessThan(_: void, a: Edit, b: Edit) bool {
            return a.start < b.start;
        }
    }.lessThan);
    var result: std.ArrayList(u8) = .empty;
    var end = node.span.start;
    for (edits) |edit| {
        if (edit.start < end or edit.start > edit.end or edit.end > node.span.end) return null;
        try result.appendSlice(arena, template[end..edit.start]);
        try result.appendSlice(arena, edit.text);
        end = edit.end;
    }
    try result.appendSlice(arena, template[end..node.span.end]);
    return try result.toOwnedSlice(arena);
}

test "replacement recursively expands record values but preserves selector surface" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var key: ast.Expr = .{ .id = 0, .span = .{ .start = 2, .end = 3 }, .kind = .{ .name = "K" } };
    var value: ast.Expr = .{ .id = 1, .span = .{ .start = 6, .end = 7 }, .kind = .{ .name = "V" } };
    var other: ast.Expr = .{ .id = 2, .span = .{ .start = 0, .end = 2 }, .kind = .{ .int = 20 } };
    var fixed: ast.Expr = .{ .id = 3, .span = .{ .start = 3, .end = 6 }, .kind = .{ .string = "x" } };
    var map: Bindings = .empty;
    try map.put(arena, "K", &other);
    try map.put(arena, "V", &fixed);
    var record: ast.Expr = .{ .id = 4, .span = .{ .start = 0, .end = 8 }, .kind = .{ .map = &.{.{ .pair = .{ .key = &key, .value = &value, .span = .{ .start = 1, .end = 7 } } }} } };
    try std.testing.expectEqualStrings("{[20]: \"x\"}", (try renderTemplate(arena, &record, "{[K]: V}", &map, "20 \"x\"")).?);
    var index: ast.Expr = .{ .id = 5, .span = .{ .start = 0, .end = 4 }, .kind = .{ .index = .{ .target = &key, .index = &value } } };
    try std.testing.expectEqualStrings("K[V]", (try renderTemplate(arena, &index, "K[V]", &map, "20 \"x\"")).?);
}

// Aliases are bindings, not merely written punctuation; this deliberately
// limited written-syntax matcher must not treat them as alias-free patterns.
test "list pattern aliases are not silently matched as plain syntax" {
    const plain: ast.ListPattern = .{ .conditional = null, .elements = &.{.discard}, .rest = false, .tail = null, .span = .{ .start = 0, .end = 3 } };
    var aliased = plain;
    aliased.alias = .{ .start = 7, .end = 8 };
    try std.testing.expect(supportedListPattern(plain));
    try std.testing.expect(!supportedListPattern(aliased));
    try std.testing.expect(!try matchListPattern(std.testing.allocator, "[_] as x", null, plain, aliased));
    try std.testing.expect(!try matchListPattern(std.testing.allocator, "[_] as x", null, aliased, plain));
}

test "unsupported structured list elements cannot be equal by tag alone" {
    const record: ast.ListPattern = .{ .conditional = null, .elements = &.{.{ .record = .{ .span = .{ .start = 1, .end = 3 }, .fields = &.{} } }}, .rest = false, .tail = null, .span = .{ .start = 0, .end = 4 } };
    try std.testing.expect(!supportedListPattern(record));
    try std.testing.expect(!try matchListPattern(std.testing.allocator, "[{}]", null, record, record));
}
