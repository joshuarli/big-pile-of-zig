//! Structural matching over written syntax, never over a lowered argument list.
const std = @import("std");
const ast = @import("ast.zig");
const Span = @import("source.zig").Span;
// Bind actual written ranges, including names and single opaque scope bodies.
// A resource binding is a name token, not an invented expression node.
pub const Bindings = std.StringHashMapUnmanaged(Span);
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
        .scope => |scope| supportedScope(scope),
        .block => if (writtenPipeline(node)) |pipeline| supported(pipeline.input) and supported(pipeline.stage) else false,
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

// A value pipeline is parsed into a synthetic binding and a stage expression.
// Only an explicit written hole is admitted here: an implicitly inserted
// receiver or argument owns the two-byte operator span, not the "_" span.
const pipeline_name = "\x00pipeline-input";
const WrittenPipeline = struct {
    input: *const ast.Expr,
    stage: *const ast.Expr,
    operator: Span,
    hole: Span,
    ordinal: usize,
    label: ?[]const u8,

    fn written(self: WrittenPipeline, source: []const u8) bool {
        return std.mem.eql(u8, textAt(source, self.operator) orelse return false, "|>") and
            std.mem.eql(u8, textAt(source, self.hole) orelse return false, "_");
    }
};

fn sameRange(a: Span, b: Span) bool {
    return a.start == b.start and a.end == b.end;
}

fn pipelineName(value: *const ast.Expr) bool {
    return value.kind == .name and std.mem.eql(u8, value.kind.name, pipeline_name);
}

fn writtenPipeline(node: *const ast.Expr) ?WrittenPipeline {
    if (!node.isValueCallPipeline()) return null;
    const block = node.kind.block;
    const first = block.stmts[0];
    const binding = first.kind.let;
    const input = binding.value;
    const last = block.stmts[1];
    const stage = last.kind.expr;
    const operator = binding.name_span;
    if (!std.mem.eql(u8, binding.name orelse return null, pipeline_name) or
        binding.mutable or binding.constant or binding.exported or binding.ty != null or binding.fields != null or
        !sameRange(first.span, input.span) or !sameRange(last.span, stage.span) or
        !sameRange(block.span, node.span) or !sameRange(node.span, input.span.join(stage.span)) or
        operator.start < input.span.end or operator.end > stage.span.start or
        operator.end < operator.start or operator.len() != 2) return null;

    const call = if (stage.kind == .@"try") stage.kind.@"try" else stage;
    const positional, const named = switch (call.kind) {
        .call => |direct| .{ direct.args, direct.named },
        .method => |method| blk: {
            if (pipelineName(method.receiver) or method.conversion or method.indexed_call) return null;
            break :blk .{ method.args, method.named };
        },
        else => return null,
    };
    var args: Arguments = .{ .positional = positional, .named = named };
    var found: ?WrittenPipeline = null;
    var ordinal: usize = 0;
    while (args.next()) |arg| : (ordinal += 1) {
        const value = arg.value();
        if (!pipelineName(value)) continue;
        if (found != null or (arg != .positional and arg != .named) or
            value.span.end < value.span.start or value.span.len() != 1 or
            value.span.start < call.span.start or value.span.end > call.span.end or value.shorthand_span != null)
            return null;
        found = .{
            .input = input,
            .stage = stage,
            .operator = operator,
            .hole = value.span,
            .ordinal = ordinal,
            .label = if (arg == .named) arg.named.name else null,
        };
    }
    return found;
}

fn matchPipeline(arena: std.mem.Allocator, source: []const u8, bindings: ?*Bindings, pattern: *const ast.Expr, target: *const ast.Expr) std.mem.Allocator.Error!bool {
    const left = writtenPipeline(pattern) orelse return false;
    const right = writtenPipeline(target) orelse return false;
    // Do not bind a metavariable to a synthetic input or relocate a hole.
    // The pinned reference also has a separately held cross-placement
    // matching rule; claiming it from lowered arguments could rewrite "_"
    // into a second hole or turn a present value into a placeholder.
    if (!right.written(source) or left.ordinal != right.ordinal or
        (left.label == null) != (right.label == null)) return false;
    if (left.label) |label| if (!std.mem.eql(u8, label, right.label.?)) return false;
    return try matchNode(arena, source, bindings, left.input, right.input) and
        try matchNode(arena, source, bindings, left.stage, right.stage);
}

fn singleExpression(block: *const ast.Block) ?*const ast.Expr {
    if (block.stmts.len != 1 or block.stmts[0].kind != .expr) return null;
    return block.stmts[0].kind.expr;
}

fn singleStatement(block: *const ast.Block) ?*const ast.Stmt {
    if (block.stmts.len != 1) return null;
    return block.stmts[0];
}

fn supportedBody(block: *const ast.Block) bool {
    const statement = singleStatement(block) orelse return false;
    return switch (statement.kind) {
        .expr => |expr| supported(expr),
        .env_scope, .with => supportedScope(statement),
        else => false,
    };
}

fn supportedScope(statement: *const ast.Stmt) bool {
    return switch (statement.kind) {
        .env_scope => |scope| (scope.kind == .env or scope.kind == .cwd) and
            scope.name.len == 0 and scope.overlay != null and scope.overlay.?.kind == .paren and
            supported(scope.overlay.?) and supportedBody(scope.body),
        .with => |scope| blk: {
            if (scope.bindings.len == 0) break :blk false;
            for (scope.bindings) |binding| if (!supported(binding.value)) break :blk false;
            break :blk supportedBody(scope.body);
        },
        else => false,
    };
}

fn bindSpan(arena: std.mem.Allocator, source: []const u8, bindings: *Bindings, name: []const u8, span: Span) std.mem.Allocator.Error!bool {
    const current = textAt(source, span) orelse return false;
    const bound = try bindings.getOrPut(arena, name);
    if (bound.found_existing) {
        const previous = textAt(source, bound.value_ptr.*) orelse return false;
        return std.mem.eql(u8, previous, current);
    }
    bound.value_ptr.* = span;
    return true;
}

fn matchBody(arena: std.mem.Allocator, source: []const u8, bindings: ?*Bindings, left: *const ast.Block, right: *const ast.Block) std.mem.Allocator.Error!bool {
    const a = singleStatement(left) orelse return false;
    const b = singleStatement(right) orelse return false;
    if (a.kind == .expr and a.kind.expr.kind == .name and metaName(a.kind.expr.kind.name)) {
        // A sole body metavariable may describe a single written context or
        // resource statement as well as an expression. Keep its source span
        // rather than pretending it is a value expression.
        if (bindings) |map| {
            const span = switch (b.kind) {
                .expr => |expr| expr.span,
                .env_scope, .with => b.span,
                else => return false,
            };
            return bindSpan(arena, source, map, a.kind.expr.kind.name, span);
        }
    }
    if (a.kind == .expr and b.kind == .expr)
        return matchNode(arena, source, bindings, a.kind.expr, b.kind.expr);
    if ((a.kind == .env_scope or a.kind == .with) and (b.kind == .env_scope or b.kind == .with))
        return matchScope(arena, source, bindings, a, b);
    return false;
}

pub fn matchScope(arena: std.mem.Allocator, source: []const u8, bindings: ?*Bindings, pattern: *const ast.Stmt, target: *const ast.Stmt) std.mem.Allocator.Error!bool {
    if (std.meta.activeTag(pattern.kind) != std.meta.activeTag(target.kind)) return false;
    return switch (pattern.kind) {
        .env_scope => |scope| blk: {
            const other = target.kind.env_scope;
            if ((scope.kind != .env and scope.kind != .cwd) or scope.kind != other.kind or
                scope.propagated != other.propagated or scope.name.len != 0 or other.name.len != 0) break :blk false;
            const a = scope.overlay orelse break :blk false;
            const b = other.overlay orelse break :blk false;
            if (a.kind != .paren or b.kind != .paren) break :blk false;
            break :blk try matchNode(arena, source, bindings, a, b) and
                try matchBody(arena, source, bindings, scope.body, other.body);
        },
        .with => |scope| blk: {
            const other = target.kind.with;
            if (scope.bindings.len != other.bindings.len or scope.bindings.len == 0) break :blk false;
            for (scope.bindings, other.bindings) |a, b| {
                if (metaName(a.name) and bindings != null) {
                    if (!try bindSpan(arena, source, bindings.?, a.name, b.name_span)) break :blk false;
                } else if (!std.mem.eql(u8, a.name, b.name)) break :blk false;
                if (!try matchNode(arena, source, bindings, a.value, b.value)) break :blk false;
            }
            break :blk try matchBody(arena, source, bindings, scope.body, other.body);
        },
        else => false,
    };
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
                return bindSpan(arena, source, map, name, target.span);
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
        .scope => |scope| try matchScope(arena, source, bindings, scope, target.kind.scope),
        .block => try matchPipeline(arena, source, bindings, pattern, target),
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
    try std.testing.expectEqual(value.span, map.get("X").?);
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

fn renderPipeline(arena: std.mem.Allocator, node: *const ast.Expr, template: []const u8, bindings: *const Bindings, target: []const u8) std.mem.Allocator.Error!?[]const u8 {
    const pipeline = writtenPipeline(node) orelse return null;
    if (!pipeline.written(template)) return null;
    var edits: std.ArrayList(Edit) = .empty;
    if (!try addChild(arena, &edits, pipeline.input, template, bindings, target)) return null;
    // The native refactor route installs the replacement directly. Keep
    // the authored result/optional boundary rather than emitting the
    // Rust CLI's presentation-only parentheses into the file.
    const stage = (try renderTemplate(arena, pipeline.stage, template, bindings, target)) orelse return null;
    try edits.append(arena, .{ .start = pipeline.stage.span.start, .end = pipeline.stage.span.end, .text = stage });
    return applyChildren(arena, node, template, edits.items);
}

pub fn renderTemplate(arena: std.mem.Allocator, node: *const ast.Expr, template: []const u8, bindings: *const Bindings, target: []const u8) std.mem.Allocator.Error!?[]const u8 {
    const original = textAt(template, node.span) orelse return null;
    switch (node.kind) {
        .block => return renderPipeline(arena, node, template, bindings, target),
        .name => |name| {
            if (!metaName(name)) return original;
            const value = bindings.get(name) orelse return null;
            return textAt(target, value);
        },
        .scope => |statement| {
            // The pinned reference substitutes context-scope captures, but
            // its resource-scope refactor writes raw NAME/EXPR/BODY tokens.
            // Keep resource rewriting held instead of installing malformed
            // text. Grep still matches fully written resource scopes.
            if (statement.kind != .env_scope) return null;
            const context = statement.kind.env_scope;
            if (context.kind != .env and context.kind != .cwd) return null;
            const overlay = context.overlay orelse return null;
            if (overlay.kind != .paren) return null;
            var edits: std.ArrayList(Edit) = .empty;
            // Preserve written parentheses by substituting only their input.
            if (!try addChild(arena, &edits, overlay.kind.paren, template, bindings, target)) return null;
            if (!try addChild(arena, &edits, singleExpression(context.body) orelse return null, template, bindings, target)) return null;
            return applyChildren(arena, node, template, edits.items);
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
    var map: Bindings = .empty;
    try map.put(arena, "K", .{ .start = 0, .end = 2 });
    try map.put(arena, "V", .{ .start = 3, .end = 6 });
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

fn exactSpan(source: []const u8, token: []const u8) Span {
    const start = std.mem.indexOf(u8, source, token) orelse unreachable;
    return .{ .start = @intCast(start), .end = @intCast(start + token.len) };
}

test "written scope leaf retains the actual b293 nested context template bytes" {
    const testing = std.testing;
    const template = "env (EXPR) { BODY }";
    const written = "let selected = env ({X: 7}) { cd (p\".\") { 9 } }\n";
    // Shape and spans mirror the actual written parser: the overlay keeps
    // parentheses and a nested context is a statement within its body.
    var query_name: ast.Expr = .{ .id = 0, .span = exactSpan(template, "EXPR"), .kind = .{ .name = "EXPR" } };
    var query_overlay: ast.Expr = .{ .id = 1, .span = exactSpan(template, "(EXPR)"), .kind = .{ .paren = &query_name } };
    var query_body_name: ast.Expr = .{ .id = 2, .span = exactSpan(template, "BODY"), .kind = .{ .name = "BODY" } };
    var query_body_stmt: ast.Stmt = .{ .span = query_body_name.span, .kind = .{ .expr = &query_body_name } };
    var query_body: ast.Block = .{ .span = exactSpan(template, "{ BODY }"), .stmts = &.{&query_body_stmt} };
    var query_scope: ast.Stmt = .{ .span = exactSpan(template, template), .kind = .{
        .env_scope = .{ .kind = .env, .overlay = &query_overlay, .body = &query_body, .propagated = false },
    } };
    const query: ast.Expr = .{ .id = 3, .span = query_scope.span, .kind = .{ .scope = &query_scope } };
    var actual_int: ast.Expr = .{ .id = 0, .span = exactSpan(written, "7"), .kind = .{ .int = 7 } };
    var actual_record: ast.Expr = .{ .id = 1, .span = exactSpan(written, "{X: 7}"), .kind = .{ .record = &.{.{
        .name = "X",
        .name_span = exactSpan(written, "X"),
        .value = &actual_int,
        .span = exactSpan(written, "X: 7"),
    }} } };
    var actual_overlay: ast.Expr = .{ .id = 2, .span = exactSpan(written, "({X: 7})"), .kind = .{ .paren = &actual_record } };
    var actual_cwd: ast.Expr = .{ .id = 3, .span = exactSpan(written, "p\".\""), .kind = .{ .path = "." } };
    var actual_cwd_overlay: ast.Expr = .{ .id = 4, .span = exactSpan(written, "(p\".\")"), .kind = .{ .paren = &actual_cwd } };
    var actual_inner_value: ast.Expr = .{ .id = 5, .span = exactSpan(written, "9"), .kind = .{ .int = 9 } };
    var actual_inner_stmt: ast.Stmt = .{ .span = actual_inner_value.span, .kind = .{ .expr = &actual_inner_value } };
    var actual_inner_body: ast.Block = .{ .span = exactSpan(written, "{ 9 }"), .stmts = &.{&actual_inner_stmt} };
    var actual_inner: ast.Stmt = .{ .span = exactSpan(written, "cd (p\".\") { 9 }"), .kind = .{
        .env_scope = .{ .kind = .cwd, .overlay = &actual_cwd_overlay, .body = &actual_inner_body, .propagated = false },
    } };
    var actual_body: ast.Block = .{ .span = exactSpan(written, "{ cd (p\".\") { 9 } }"), .stmts = &.{&actual_inner} };
    var actual_scope: ast.Stmt = .{ .span = exactSpan(written, "env ({X: 7}) { cd (p\".\") { 9 } }"), .kind = .{
        .env_scope = .{ .kind = .env, .overlay = &actual_overlay, .body = &actual_body, .propagated = false },
    } };
    var memory: std.heap.ArenaAllocator = .init(testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var bindings: Bindings = .empty;
    try testing.expect(supported(&query));
    try testing.expect(try matchScope(arena, written, &bindings, &query_scope, &actual_scope));
    try testing.expectEqual(actual_record.span, bindings.get("EXPR").?);
    try testing.expectEqual(actual_inner.span, bindings.get("BODY").?);
    try testing.expectEqualStrings("env ({X: 7}) { cd (p\".\") { 9 } }", (try renderTemplate(arena, &query, template, &bindings, written)).?);
    actual_scope.kind.env_scope.kind = .cwd;
    try testing.expect(!try matchScope(arena, written, null, &query_scope, &actual_scope));
    actual_scope.kind.env_scope.kind = .env;
    actual_scope.kind.env_scope.propagated = true;
    try testing.expect(!try matchScope(arena, written, null, &query_scope, &actual_scope));
}

test "resource names bind only their written name span and resource rewrite is held" {
    const testing = std.testing;
    const template = "with NAME = EXPR { BODY }";
    const written = "with held = fs.lock(dir)? { 1 }";
    var q_input: ast.Expr = .{ .id = 0, .span = exactSpan(template, "EXPR"), .kind = .{ .name = "EXPR" } };
    var q_body_value: ast.Expr = .{ .id = 1, .span = exactSpan(template, "BODY"), .kind = .{ .name = "BODY" } };
    var q_body_stmt: ast.Stmt = .{ .span = q_body_value.span, .kind = .{ .expr = &q_body_value } };
    var q_body: ast.Block = .{ .span = exactSpan(template, "{ BODY }"), .stmts = &.{&q_body_stmt} };
    var query_scope: ast.Stmt = .{ .span = exactSpan(template, template), .kind = .{ .with = .{
        .bindings = &.{.{ .name = "NAME", .name_span = exactSpan(template, "NAME"), .value = &q_input }},
        .body = &q_body,
    } } };
    const query: ast.Expr = .{ .id = 2, .span = query_scope.span, .kind = .{ .scope = &query_scope } };
    var receiver: ast.Expr = .{ .id = 0, .span = exactSpan(written, "fs"), .kind = .{ .name = "fs" } };
    var dir: ast.Expr = .{ .id = 1, .span = exactSpan(written, "dir"), .kind = .{ .name = "dir" } };
    var call: ast.Expr = .{ .id = 2, .span = exactSpan(written, "fs.lock(dir)"), .kind = .{ .method = .{
        .receiver = &receiver,
        .name = "lock",
        .name_span = exactSpan(written, "lock"),
        .args = &.{&dir},
    } } };
    var input: ast.Expr = .{ .id = 3, .span = exactSpan(written, "fs.lock(dir)?"), .kind = .{ .@"try" = &call } };
    var body_value: ast.Expr = .{ .id = 4, .span = exactSpan(written, "1"), .kind = .{ .int = 1 } };
    var body_stmt: ast.Stmt = .{ .span = body_value.span, .kind = .{ .expr = &body_value } };
    var body: ast.Block = .{ .span = exactSpan(written, "{ 1 }"), .stmts = &.{&body_stmt} };
    const actual_scope: ast.Stmt = .{ .span = exactSpan(written, written), .kind = .{ .with = .{
        .bindings = &.{.{ .name = "held", .name_span = exactSpan(written, "held"), .value = &input }},
        .body = &body,
    } } };
    var memory: std.heap.ArenaAllocator = .init(testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var bindings: Bindings = .empty;
    try testing.expect(supported(&query));
    try testing.expect(try matchScope(arena, written, &bindings, &query_scope, &actual_scope));
    try testing.expectEqualStrings("held", textAt(written, bindings.get("NAME").?).?);
    try testing.expectEqualStrings("fs.lock(dir)?", textAt(written, bindings.get("EXPR").?).?);
    try testing.expectEqualStrings("1", textAt(written, bindings.get("BODY").?).?);
    try testing.expect((try renderTemplate(arena, &query, template, &bindings, written)) == null);
}

// The leaf controls construct precisely the AST shape and source spans written
// by parser.parseValueCallPipeline. They do not claim a full parser/CLI test.
const HoleFixture = struct {
    fn expr(arena: std.mem.Allocator, span: Span, kind: ast.Expr.Kind) !*ast.Expr {
        const value = try arena.create(ast.Expr);
        value.* = .{ .id = 0, .span = span, .kind = kind };
        return value;
    }

    fn token(arena: std.mem.Allocator, text: []const u8, token_text: []const u8) !*ast.Expr {
        const span = exactSpan(text, token_text);
        if (std.mem.eql(u8, token_text, "_")) return expr(arena, span, .{ .name = pipeline_name });
        if (token_text[0] == '"') return expr(arena, span, .{ .string = token_text[1 .. token_text.len - 1] });
        if (std.ascii.isDigit(token_text[0])) return expr(arena, span, .{ .int = try std.fmt.parseInt(i64, token_text, 10) });
        return expr(arena, span, .{ .name = token_text });
    }

    fn named(arena: std.mem.Allocator, text: []const u8, label: []const u8, value_text: []const u8) !ast.NamedArg {
        const value = try token(arena, text, value_text);
        const label_span = exactSpan(text, label);
        return .{ .name = label, .name_span = label_span, .value = value, .span = label_span.join(value.span) };
    }

    fn stmt(arena: std.mem.Allocator, span: Span, kind: ast.Stmt.Kind) !*ast.Stmt {
        const statement = try arena.create(ast.Stmt);
        statement.* = .{ .span = span, .kind = kind };
        return statement;
    }

    fn pipeline(arena: std.mem.Allocator, text: []const u8, input_text: []const u8, call: *ast.Expr, propagate: bool) !*ast.Expr {
        const input = try token(arena, text, input_text);
        var stage = call;
        if (propagate) {
            stage = try expr(arena, .{ .start = call.span.start, .end = call.span.end + 1 }, .{ .@"try" = call });
            stage.propagation_span = stage.span;
        }
        const operator = exactSpan(text, "|>");
        const first = try stmt(arena, input.span, .{ .let = .{ .mutable = false, .constant = false, .pipeline_input = true, .name = pipeline_name, .name_span = operator, .ty = null, .value = input } });
        const last = try stmt(arena, stage.span, .{ .expr = stage });
        const block = try arena.create(ast.Block);
        block.* = .{ .span = input.span.join(stage.span), .stmts = try arena.dupe(*ast.Stmt, &.{ first, last }) };
        return expr(arena, block.span, .{ .block = block });
    }

    fn direct(arena: std.mem.Allocator, text: []const u8, input: []const u8, callee: []const u8, positional: []const u8, label: []const u8, named_value: []const u8, propagate: bool) !*ast.Expr {
        const name = exactSpan(text, callee);
        const end = std.mem.lastIndexOfScalar(u8, text, ')').? + 1;
        const call = try expr(arena, .{ .start = name.start, .end = @intCast(end) }, .{ .call = .{
            .callee = callee,
            .callee_span = name,
            .args = try arena.dupe(*ast.Expr, &.{try token(arena, text, positional)}),
            .named = try arena.dupe(ast.NamedArg, &.{try named(arena, text, label, named_value)}),
        } });
        return pipeline(arena, text, input, call, propagate);
    }

    fn method(arena: std.mem.Allocator, text: []const u8, input: []const u8, receiver_text: []const u8, other: []const u8, guarded: bool) !*ast.Expr {
        const receiver = try token(arena, text, receiver_text);
        const method_span = exactSpan(text, "replace");
        const call_span: Span = .{ .start = receiver.span.start, .end = @intCast(std.mem.lastIndexOfScalar(u8, text, ')').? + 1) };
        var receiver_expr = receiver;
        if (guarded) {
            receiver_expr = try expr(arena, .{ .start = receiver.span.start, .end = receiver.span.end + 1 }, .{ .@"try" = receiver });
            receiver_expr.propagation_span = receiver_expr.span;
            receiver_expr.guarded_method_span = call_span;
        }
        const call = try expr(arena, call_span, .{ .method = .{
            .receiver = receiver_expr,
            .name = "replace",
            .name_span = method_span,
            .args = try arena.dupe(*ast.Expr, &.{ try token(arena, text, "_"), try token(arena, text, other) }),
        } });
        return pipeline(arena, text, input, call, false);
    }
};

test "written named pipeline hole binds only explicit operands and preserves UTF8" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const query_text = "INPUT |> render(PREFIX, value: _)";
    const target = "let text = \"é\" |> render(\"[\", value: _)\n";
    const query = try HoleFixture.direct(arena, query_text, "INPUT", "render", "PREFIX", "value", "_", false);
    const actual = try HoleFixture.direct(arena, target, "\"é\"", "render", "\"[\"", "value", "_", false);
    var bindings: Bindings = .empty;
    try std.testing.expect(supported(query));
    try std.testing.expect(try matchNode(arena, target, &bindings, query, actual));
    try std.testing.expectEqualStrings("\"é\"", textAt(target, bindings.get("INPUT").?).?);
    try std.testing.expectEqualStrings("\"[\"", textAt(target, bindings.get("PREFIX").?).?);
    try std.testing.expectEqual(@as(usize, 2), bindings.count());
    try std.testing.expectEqualStrings("\"é\" |> render(\"[\", value: _)", (try renderTemplate(arena, query, query_text, &bindings, target)).?);
    const wrong = "INPUT |> render(PREFIX, alternate: _)";
    const wrong_query = try HoleFixture.direct(arena, wrong, "INPUT", "render", "PREFIX", "alternate", "_", false);
    try std.testing.expect(!try matchNode(arena, target, null, wrong_query, actual));
    const swapped = "let text = \"é\" |> render(_, value: \"[\")\n";
    const swapped_target = try HoleFixture.direct(arena, swapped, "\"é\"", "render", "_", "value", "\"[\"", false);
    // Actual b293 cross-placement matching is a separately held rule.
    try std.testing.expect(!try matchNode(arena, swapped, null, query, swapped_target));
    try std.testing.expect(!try matchNode(arena, target, null, query, actual.kind.block.stmts[1].kind.expr));
    const hole = actual.kind.block.stmts[1].kind.expr.kind.call.named[0].value;
    const written_span = hole.span;
    hole.span = exactSpan(target, "|>");
    try std.testing.expect(!supported(actual)); // Implicit/synthetic operator span.
    hole.span = written_span;
    var forged = try arena.dupe(u8, target);
    forged[written_span.start] = 'x';
    try std.testing.expect(!try matchNode(arena, forged, null, query, actual));
    actual.kind.block.stmts[0].kind.let.pipeline_input = false;
    try std.testing.expect(!supported(actual)); // Ordinary two-statement block.
}

test "written pipeline result and optional receiver boundaries retain reference final bytes" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const result_query = "INPUT |> parse(_, radix: RADIX)?";
    const result_target = "let value = \"3\" |> parse(_, radix: 10)?\n";
    const query = try HoleFixture.direct(arena, result_query, "INPUT", "parse", "_", "radix", "RADIX", true);
    const actual = try HoleFixture.direct(arena, result_target, "\"3\"", "parse", "_", "radix", "10", true);
    var bindings: Bindings = .empty;
    try std.testing.expect(supported(query));
    try std.testing.expect(try matchNode(arena, result_target, &bindings, query, actual));
    try std.testing.expectEqualStrings("\"3\" |> parse(_, radix: 10)?", (try renderTemplate(arena, query, result_query, &bindings, result_target)).?);
    const bare = "let value = \"3\" |> parse(_, radix: 10)\n";
    const bare_actual = try HoleFixture.direct(arena, bare, "\"3\"", "parse", "_", "radix", "10", false);
    try std.testing.expect(!try matchNode(arena, bare, null, query, bare_actual));
    const optional_query = "INPUT |> RECEIVER?.replace(_, OTHER)";
    const optional_target = "let value = \"a\" |> maybe?.replace(_, \"b\")\n";
    const q = try HoleFixture.method(arena, optional_query, "INPUT", "RECEIVER", "OTHER", true);
    const t = try HoleFixture.method(arena, optional_target, "\"a\"", "maybe", "\"b\"", true);
    bindings.clearRetainingCapacity();
    try std.testing.expect(supported(q));
    try std.testing.expect(try matchNode(arena, optional_target, &bindings, q, t));
    try std.testing.expectEqualStrings("\"a\" |> maybe?.replace(_, \"b\")", (try renderTemplate(arena, q, optional_query, &bindings, optional_target)).?);
    const bare_optional = "let value = \"a\" |> maybe.replace(_, \"b\")\n";
    const u = try HoleFixture.method(arena, bare_optional, "\"a\"", "maybe", "\"b\"", false);
    try std.testing.expect(!try matchNode(arena, bare_optional, null, q, u));
}
