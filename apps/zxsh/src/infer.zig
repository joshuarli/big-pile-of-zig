const std = @import("std");
const types = @import("types.zig");
const Type = types.Type;
const Span = @import("source.zig").Span;

pub const Conflict = struct {
    origin: Span,
    established: Span,
    expected: Type,
    found: Type,
    early_fixed: bool = false,
    /// The value would have to be converted to an optional inside a
    /// collection, which holds its items as they were built.
    converts_item: bool = false,
};

pub const Outcome = union(enum) {
    ok,
    conflict: Conflict,
};

const Variable = struct {
    origin: Span,
    binding: ?Type = null,
    established: ?Span = null,
    early_fixed: bool = false,
    /// Whether the variable stays open whatever it meets.
    fixed: bool = false,
};

pub const Scheme = struct {
    variables: []const Type,
    params: []const Type,
    result: Type,
};

pub const Solver = struct {
    arena: std.mem.Allocator,
    table: *types.Table,
    variables: std.ArrayList(Variable) = .empty,
    /// How many collections enclose the types being unified.
    collections: u32 = 0,
    /// Whether the place a value goes to can hold it with optional items.
    widens_items: bool = false,

    pub fn fresh(self: *Solver, origin: Span) error{OutOfMemory}!Type {
        const id: u32 = @intCast(self.variables.items.len);
        try self.variables.append(self.arena, .{ .origin = origin });
        return self.table.variable(self.arena, id);
    }

    pub fn resolve(self: *const Solver, t: Type) Type {
        var current = t;
        // A variable is an open type, and most types are closed.
        while (self.table.isOpen(current)) {
            const desc = self.table.desc(current);
            if (desc != .variable) break;
            current = self.variables.items[desc.variable].binding orelse break;
        }
        return current;
    }

    /// Mark an unresolved variable about to be fixed by an eager checker rule.
    pub fn markEarlyFix(self: *Solver, ty: Type) void {
        const variable = self.table.desc(self.resolve(ty)).variable;
        self.variables.items[variable].early_fixed = true;
    }

    /// Gives an unresolved variable its type, a kept one too.
    pub fn settle(self: *Solver, ty: Type, to: Type) void {
        self.variables.items[self.table.desc(self.resolve(ty)).variable].binding = to;
    }

    /// Keeps an unresolved variable open from here on.
    pub fn fix(self: *Solver, ty: Type) void {
        self.variables.items[self.table.desc(self.resolve(ty)).variable].fixed = true;
    }

    fn isEarlyFixed(self: *const Solver, ty: Type) bool {
        var current = ty;
        while (self.table.desc(current) == .variable) {
            const variable = self.variables.items[self.table.desc(current).variable];
            if (variable.early_fixed) return true;
            current = variable.binding orelse return false;
        }
        return false;
    }

    /// An annotation compares resolved types. Follow the original binding's
    /// shape to distinguish a fixed component from an unrelated mismatch.
    pub fn earlyAnnotationConflict(self: *const Solver, inferred: Type, expected: Type) bool {
        var actual = inferred;
        var wanted = expected;
        for (0..types.max_type_depth + 1) |_| {
            const resolved = self.resolve(actual);
            if (resolved == wanted) return false;
            if (self.isEarlyFixed(actual)) return !self.table.assignable(resolved, wanted);
            const target = self.table.desc(wanted);
            switch (self.table.desc(resolved)) {
                .list => |item| if (target == .list) {
                    actual = item;
                    wanted = target.list;
                } else return false,
                .optional => |item| if (target == .optional) {
                    actual = item;
                    wanted = target.optional;
                } else return false,
                else => return false,
            }
        }
        return false;
    }

    fn withinDepth(self: *const Solver, depth: usize) bool {
        if (depth <= types.max_type_depth) return true;
        self.table.depth_exceeded = true;
        return false;
    }

    pub fn widen(self: *Solver, variable: Type, to: Type) void {
        var current = variable;
        while (self.table.desc(current) == .variable) {
            const id = self.table.desc(current).variable;
            const next = self.variables.items[id].binding orelse return;
            if (self.table.desc(next) != .variable) {
                self.variables.items[id].binding = to;
                return;
            }
            current = next;
        }
    }

    pub fn occurs(self: *const Solver, variable: Type, t: Type) bool {
        return self.occursAt(variable, t, 0);
    }

    fn occursAt(self: *const Solver, variable: Type, t: Type, depth: usize) bool {
        if (!self.withinDepth(depth)) return false;
        const resolved = self.resolve(t);
        if (variable == resolved) return true;
        return switch (self.table.desc(resolved)) {
            .list, .nonempty, .set, .result, .optional => |inner| self.occursAt(variable, inner, depth + 1),
            .typed_result => |r| self.occursAt(variable, r.item, depth + 1) or self.occursAt(variable, r.failure, depth + 1),
            .map => |m| self.occursAt(variable, m.key, depth + 1) or self.occursAt(variable, m.value, depth + 1),
            .record => |fields| for (fields) |field| {
                if (self.occursAt(variable, field.ty, depth + 1)) break true;
            } else false,
            .@"union" => |members| for (members) |member| {
                if (self.occursAt(variable, member, depth + 1)) break true;
            } else false,
            else => false,
        };
    }

    pub fn unify(self: *Solver, left: Type, right: Type, span: Span) error{OutOfMemory}!Outcome {
        return self.unifyAt(left, right, span, 0);
    }

    pub fn unifyParameter(self: *Solver, left: Type, right: Type, span: Span) error{OutOfMemory}!Outcome {
        const expected = self.resolve(left);
        const actual = self.resolve(right);
        if (self.table.desc(expected) == .variable) if (self.table.view().nominal(actual)) |nominal_type| {
            const bound = self.bind(expected, nominal_type.base, span);
            if (bound != .ok) return bound;
            return self.conflict(expected, actual, span);
        };
        const view = self.table.view();
        if (!self.table.isOpen(expected) and self.table.isOpen(actual) and view.rawDesc(expected) == .record and view.rawDesc(actual) == .record)
            return self.unifyRecord(expected, actual, span, 0, true);
        return self.unify(left, right, span);
    }

    fn unifyRecord(self: *Solver, left: Type, right: Type, span: Span, depth: usize, parameter: bool) error{OutOfMemory}!Outcome {
        const expected = self.table.desc(self.resolve(left)).record;
        const actual = self.table.desc(self.resolve(right)).record;
        if (expected.len != actual.len) return self.conflict(left, right, span);
        for (expected, actual) |x, y| {
            if (!std.mem.eql(u8, x.name, y.name)) return self.conflict(left, right, span);
            if (parameter and y.ty == .null and self.table.view().isOptional(x.ty)) continue;
            const result = try self.unifyAt(x.ty, y.ty, span, depth + 1);
            if (result != .ok) return result;
        }
        return .ok;
    }

    fn unifyItem(self: *Solver, left: Type, right: Type, span: Span, depth: usize) error{OutOfMemory}!Outcome {
        self.collections += 1;
        defer self.collections -= 1;
        return self.unifyAt(left, right, span, depth);
    }

    fn unifyAt(self: *Solver, left: Type, right: Type, span: Span, depth: usize) error{OutOfMemory}!Outcome {
        if (!self.withinDepth(depth)) return .ok;
        const a = self.resolve(left);
        const b = self.resolve(right);
        if (a == b or a == .poison or b == .poison) return .ok;
        const ad = self.table.desc(a);
        const bd = self.table.desc(b);
        if (ad == .variable and !self.variables.items[ad.variable].fixed) return self.bind(a, b, span);
        if (bd == .variable and !self.variables.items[bd.variable].fixed) return self.bind(b, a, span);
        if (ad == .variable or bd == .variable) return .ok;
        const view = self.table.view();
        if (ad == .optional and bd != .optional and b != .null) {
            if (self.collections != 0 and !self.widens_items) {
                var refused = self.conflict(left, right, span);
                refused.conflict.converts_item = true;
                return refused;
            }
            return self.unifyAt(view.present(a), b, span, depth + 1);
        }
        if (view.nominal(a) != null or view.nominal(b) != null) return self.conflict(left, right, span);
        if (ad == .result and bd == .typed_result) {
            const failure = try self.unifyAt(try self.table.errorValue(self.arena), bd.typed_result.failure, span, depth + 1);
            if (failure != .ok) return failure;
            return self.unifyAt(ad.result, bd.typed_result.item, span, depth + 1);
        }
        if (ad == .typed_result and bd == .result) return self.unifyAt(b, a, span, depth + 1);
        if (std.meta.activeTag(ad) == std.meta.activeTag(bd)) {
            switch (ad) {
                .list => |inner| return self.unifyItem(inner, bd.list, span, depth + 1),
                .set => |inner| return self.unifyItem(inner, bd.set, span, depth + 1),
                .nonempty => |inner| return self.unifyItem(inner, bd.nonempty, span, depth + 1),
                .result => |inner| return self.unifyAt(inner, bd.result, span, depth + 1),
                .typed_result => |result| {
                    const failure = try self.unifyAt(result.failure, bd.typed_result.failure, span, depth + 1);
                    if (failure != .ok) return failure;
                    return self.unifyAt(result.item, bd.typed_result.item, span, depth + 1);
                },
                .optional => |inner| return self.unifyAt(inner, bd.optional, span, depth + 1),
                .map => |m| {
                    const first = try self.unifyAt(m.key, bd.map.key, span, depth + 1);
                    if (first != .ok) return first;
                    return self.unifyItem(m.value, bd.map.value, span, depth + 1);
                },
                .record => return self.unifyRecord(left, right, span, depth, false),
                else => {},
            }
        }
        return self.conflict(left, right, span);
    }

    fn bind(self: *Solver, variable: Type, value: Type, span: Span) Outcome {
        if (self.occurs(variable, value)) return self.conflict(variable, value, span);
        if (self.table.depth_exceeded) return .ok;
        const id = self.table.desc(variable).variable;
        self.variables.items[id].binding = value;
        self.variables.items[id].established = span;
        return .ok;
    }

    fn conflict(self: *const Solver, left: Type, right: Type, span: Span) Outcome {
        const variable = if (self.table.desc(left) == .variable) self.table.desc(left).variable else if (self.table.desc(right) == .variable) self.table.desc(right).variable else null;
        const origin = if (variable) |id| self.variables.items[id].origin else span;
        const established = if (variable) |id| self.variables.items[id].established orelse origin else span;
        return .{ .conflict = .{ .origin = origin, .established = established, .expected = self.resolve(left), .found = self.resolve(right), .early_fixed = self.isEarlyFixed(left) or self.isEarlyFixed(right) } };
    }

    pub fn collect(self: *Solver, t: Type, variables: *std.ArrayList(Type)) error{OutOfMemory}!void {
        return self.collectAt(t, variables, 0);
    }

    fn collectAt(self: *Solver, t: Type, variables: *std.ArrayList(Type), depth: usize) error{OutOfMemory}!void {
        if (!self.withinDepth(depth)) return;
        const resolved = self.resolve(t);
        switch (self.table.desc(resolved)) {
            .variable => {
                if (std.mem.indexOfScalar(Type, variables.items, resolved) == null) try variables.append(self.arena, resolved);
            },
            .list, .nonempty, .set, .result, .optional => |inner| try self.collectAt(inner, variables, depth + 1),
            .typed_result => |r| {
                try self.collectAt(r.item, variables, depth + 1);
                try self.collectAt(r.failure, variables, depth + 1);
            },
            .map => |m| {
                try self.collectAt(m.key, variables, depth + 1);
                try self.collectAt(m.value, variables, depth + 1);
            },
            .record => |fields| for (fields) |field| try self.collectAt(field.ty, variables, depth + 1),
            .@"union" => |members| for (members) |member| try self.collectAt(member, variables, depth + 1),
            else => {},
        }
    }

    pub const Projection = struct { receiver: Type, field_type: Type };

    pub fn generalize(self: *Solver, params: []Type, result: Type, projections: []const Projection) error{OutOfMemory, UnanchoredVariable}!Scheme {
        var variables: std.ArrayList(Type) = .empty;
        for (params) |*param| {
            param.* = try self.substitute(param.*, &.{}, &.{});
            try self.collect(param.*, &variables);
        }
        for (projections) |projection| {
            var receiver_variables: std.ArrayList(Type) = .empty;
            defer receiver_variables.deinit(self.arena);
            try self.collect(try self.substitute(projection.receiver, &.{}, &.{}), &receiver_variables);
            for (receiver_variables.items) |variable| {
                if (std.mem.indexOfScalar(Type, variables.items, variable) == null) return error.UnanchoredVariable;
            }
            try self.collect(try self.substitute(projection.field_type, &.{}, &.{}), &variables);
        }
        const resolved = try self.substitute(result, &.{}, &.{});
        var result_variables: std.ArrayList(Type) = .empty;
        try self.collect(resolved, &result_variables);
        for (result_variables.items) |variable| {
            if (std.mem.indexOfScalar(Type, variables.items, variable) == null) return error.UnanchoredVariable;
        }
        return .{ .variables = try variables.toOwnedSlice(self.arena), .params = params, .result = resolved };
    }

    fn mapped(self: *const Solver, t: Type, variables: []const Type, replacements: []const Type) Type {
        const resolved = self.resolve(t);
        for (variables, replacements) |variable, replacement| {
            if (resolved == self.resolve(variable)) return self.resolve(replacement);
        }
        return resolved;
    }

    pub fn needsUnitData(self: *const Solver, t: Type, variables: []const Type, replacements: []const Type) bool {
        return self.needsUnitDataAt(t, variables, replacements, false, 0);
    }

    fn needsUnitDataAt(self: *const Solver, t: Type, variables: []const Type, replacements: []const Type, contained: bool, depth: usize) bool {
        if (!self.withinDepth(depth)) return false;
        const resolved = self.mapped(t, variables, replacements);
        if (resolved == .unit) return contained;
        if (variables.len == 0 and !self.table.isOpen(resolved)) return self.table.containsUnitData(resolved);
        return switch (self.table.desc(resolved)) {
            .list, .nonempty, .optional, .result => |inner| self.needsUnitDataAt(inner, variables, replacements, false, depth + 1),
            .set => |inner| self.needsUnitDataAt(inner, variables, replacements, true, depth + 1),
            .typed_result => |r| self.needsUnitDataAt(r.item, variables, replacements, false, depth + 1),
            .map => |m| self.needsUnitDataAt(m.key, variables, replacements, true, depth + 1) or self.needsUnitDataAt(m.value, variables, replacements, true, depth + 1),
            .record => |fields| for (fields) |field| {
                if (self.needsUnitDataAt(field.ty, variables, replacements, true, depth + 1)) break true;
            } else false,
            .@"union" => |members| for (members) |member| {
                if (self.needsUnitDataAt(member, variables, replacements, true, depth + 1)) break true;
            } else false,
            else => false,
        };
    }

    pub fn needsNestedOptional(self: *const Solver, t: Type, variables: []const Type, replacements: []const Type) bool {
        return self.needsNestedOptionalAt(t, variables, replacements, 0);
    }

    fn needsNestedOptionalAt(self: *const Solver, t: Type, variables: []const Type, replacements: []const Type, depth: usize) bool {
        if (!self.withinDepth(depth)) return false;
        const resolved = self.mapped(t, variables, replacements);
        if (variables.len == 0 and !self.table.isOpen(resolved)) return false;
        return switch (self.table.desc(resolved)) {
            .optional => |inner| blk: {
                const item = self.mapped(inner, variables, replacements);
                if (self.table.isOpen(inner) and (item == .null or self.table.desc(item) == .optional)) break :blk true;
                break :blk self.needsNestedOptionalAt(item, variables, replacements, depth + 1);
            },
            .list, .nonempty, .set, .result => |inner| self.needsNestedOptionalAt(inner, variables, replacements, depth + 1),
            .typed_result => |r| self.needsNestedOptionalAt(r.item, variables, replacements, depth + 1),
            .map => |m| self.needsNestedOptionalAt(m.key, variables, replacements, depth + 1) or self.needsNestedOptionalAt(m.value, variables, replacements, depth + 1),
            .record => |fields| for (fields) |field| {
                if (self.needsNestedOptionalAt(field.ty, variables, replacements, depth + 1)) break true;
            } else false,
            .@"union" => |members| for (members) |member| {
                if (self.needsNestedOptionalAt(member, variables, replacements, depth + 1)) break true;
            } else false,
            else => false,
        };
    }

    pub fn concrete(self: *Solver, t: Type, variables: []const Type, replacements: []const Type) error{OutOfMemory}!?Type {
        const result = try self.substitute(t, variables, replacements);
        return if (self.table.isOpen(result)) null else result;
    }

    pub fn substitute(self: *Solver, t: Type, variables: []const Type, replacements: []const Type) error{OutOfMemory}!Type {
        return self.substituteAt(t, variables, replacements, 0);
    }

    fn substituteAt(self: *Solver, t: Type, variables: []const Type, replacements: []const Type, depth: usize) error{OutOfMemory}!Type {
        if (!self.withinDepth(depth)) return .poison;
        const resolved = self.resolve(t);
        for (variables, replacements) |variable, replacement| if (resolved == variable) return replacement;
        if (self.table.view().nominal(resolved) != null) return resolved;
        if (variables.len == 0 and !self.table.isOpen(resolved)) return resolved;
        const desc = self.table.desc(resolved);
        return switch (desc) {
            .list => |inner| try self.table.list(self.arena, try self.substituteAt(inner, variables, replacements, depth + 1)),
            .set => |inner| try self.table.set(self.arena, try self.substituteAt(inner, variables, replacements, depth + 1)),
            .nonempty => |inner| try self.table.nonempty(self.arena, try self.substituteAt(inner, variables, replacements, depth + 1)),
            .stream => |inner| try self.table.stream(self.arena, try self.substituteAt(inner, variables, replacements, depth + 1)),
            .result => |inner| try self.table.result(self.arena, try self.substituteAt(inner, variables, replacements, depth + 1)),
            .typed_result => |r| try self.table.typedResult(self.arena, try self.substituteAt(r.item, variables, replacements, depth + 1), try self.substituteAt(r.failure, variables, replacements, depth + 1)),
            .optional => |inner| try self.table.nestedOptional(self.arena, try self.substituteAt(inner, variables, replacements, depth + 1)),
            .map => |m| try self.table.map(self.arena, try self.substituteAt(m.key, variables, replacements, depth + 1), try self.substituteAt(m.value, variables, replacements, depth + 1)),
            .record => |fields| blk: {
                const out = try self.arena.alloc(types.Field, fields.len);
                for (fields, out) |field, *target| target.* = .{ .name = field.name, .ty = try self.substituteAt(field.ty, variables, replacements, depth + 1) };
                break :blk (try self.table.record(self.arena, out)).?;
            },
            else => resolved,
        };
    }
};
