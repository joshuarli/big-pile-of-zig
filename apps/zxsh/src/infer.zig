const std = @import("std");
const types = @import("types.zig");
const Type = types.Type;
const Span = @import("source.zig").Span;

pub const Conflict = struct {
    origin: Span,
    established: Span,
    expected: Type,
    found: Type,
};

pub const Outcome = union(enum) {
    ok,
    conflict: Conflict,
};

const Variable = struct {
    origin: Span,
    binding: ?Type = null,
    established: ?Span = null,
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

    pub fn fresh(self: *Solver, origin: Span) error{OutOfMemory}!Type {
        const id: u32 = @intCast(self.variables.items.len);
        try self.variables.append(self.arena, .{ .origin = origin });
        return self.table.variable(self.arena, id);
    }

    pub fn resolve(self: *const Solver, t: Type) Type {
        var current = t;
        while (self.table.desc(current) == .variable) {
            const variable = self.variables.items[self.table.desc(current).variable];
            current = variable.binding orelse break;
        }
        return current;
    }

    pub fn occurs(self: *const Solver, variable: Type, t: Type) bool {
        const resolved = self.resolve(t);
        if (variable == resolved) return true;
        return switch (self.table.desc(resolved)) {
            .list, .result, .optional => |inner| self.occurs(variable, inner),
            .map => |m| self.occurs(variable, m.key) or self.occurs(variable, m.value),
            .record => |fields| for (fields) |field| {
                if (self.occurs(variable, field.ty)) break true;
            } else false,
            .@"union" => |members| for (members) |member| {
                if (self.occurs(variable, member)) break true;
            } else false,
            else => false,
        };
    }

    pub fn unify(self: *Solver, left: Type, right: Type, span: Span) error{OutOfMemory}!Outcome {
        const a = self.resolve(left);
        const b = self.resolve(right);
        if (a == b or a == .poison or b == .poison) return .ok;
        const ad = self.table.desc(a);
        const bd = self.table.desc(b);
        if (ad == .variable) return self.bind(a, b, span);
        if (bd == .variable) return self.bind(b, a, span);
        if (std.meta.activeTag(ad) == std.meta.activeTag(bd)) {
            switch (ad) {
                .list => |inner| return self.unify(inner, bd.list, span),
                .result => |inner| return self.unify(inner, bd.result, span),
                .optional => |inner| return self.unify(inner, bd.optional, span),
                .map => |m| {
                    const first = try self.unify(m.key, bd.map.key, span);
                    if (first != .ok) return first;
                    return self.unify(m.value, bd.map.value, span);
                },
                .record => |fields| {
                    if (fields.len == bd.record.len) {
                        for (fields, bd.record) |x, y| {
                            if (!std.mem.eql(u8, x.name, y.name)) return self.conflict(left, right, span);
                            const result = try self.unify(x.ty, y.ty, span);
                            if (result != .ok) return result;
                        }
                        return .ok;
                    }
                },
                else => {},
            }
        }
        return self.conflict(left, right, span);
    }

    fn bind(self: *Solver, variable: Type, value: Type, span: Span) Outcome {
        if (self.occurs(variable, value)) return self.conflict(variable, value, span);
        const id = self.table.desc(variable).variable;
        self.variables.items[id].binding = value;
        self.variables.items[id].established = span;
        return .ok;
    }

    fn conflict(self: *const Solver, left: Type, right: Type, span: Span) Outcome {
        const variable = if (self.table.desc(left) == .variable) self.table.desc(left).variable else if (self.table.desc(right) == .variable) self.table.desc(right).variable else null;
        const origin = if (variable) |id| self.variables.items[id].origin else span;
        const established = if (variable) |id| self.variables.items[id].established orelse origin else span;
        return .{ .conflict = .{ .origin = origin, .established = established, .expected = self.resolve(left), .found = self.resolve(right) } };
    }

    pub fn collect(self: *Solver, t: Type, variables: *std.ArrayList(Type)) error{OutOfMemory}!void {
        const resolved = self.resolve(t);
        switch (self.table.desc(resolved)) {
            .variable => {
                if (std.mem.indexOfScalar(Type, variables.items, resolved) == null) try variables.append(self.arena, resolved);
            },
            .list, .result, .optional => |inner| try self.collect(inner, variables),
            .map => |m| {
                try self.collect(m.key, variables);
                try self.collect(m.value, variables);
            },
            .record => |fields| for (fields) |field| try self.collect(field.ty, variables),
            .@"union" => |members| for (members) |member| try self.collect(member, variables),
            else => {},
        }
    }

    pub fn generalize(self: *Solver, params: []Type, result: Type) error{OutOfMemory, UnanchoredVariable}!Scheme {
        var variables: std.ArrayList(Type) = .empty;
        for (params) |*param| {
            param.* = try self.substitute(param.*, &.{}, &.{});
            try self.collect(param.*, &variables);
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

    pub fn needsUnitData(self: *const Solver, t: Type, variables: []const Type, replacements: []const Type, value_position: bool) bool {
        const resolved = self.mapped(t, variables, replacements);
        if (resolved == .unit) return value_position;
        return switch (self.table.desc(resolved)) {
            .list, .optional => |inner| self.needsUnitData(inner, variables, replacements, true),
            .result => |inner| self.needsUnitData(inner, variables, replacements, false),
            .map => |m| self.needsUnitData(m.key, variables, replacements, true) or self.needsUnitData(m.value, variables, replacements, true),
            .record => |fields| for (fields) |field| {
                if (self.needsUnitData(field.ty, variables, replacements, true)) break true;
            } else false,
            .@"union" => |members| for (members) |member| {
                if (self.needsUnitData(member, variables, replacements, true)) break true;
            } else false,
            else => false,
        };
    }

    pub fn needsNestedOptional(self: *const Solver, t: Type, variables: []const Type, replacements: []const Type) bool {
        const resolved = self.mapped(t, variables, replacements);
        return switch (self.table.desc(resolved)) {
            .optional => |inner| blk: {
                const item = self.mapped(inner, variables, replacements);
                if (self.table.isOpen(inner) and (item == .null or self.table.desc(item) == .optional)) break :blk true;
                break :blk self.needsNestedOptional(item, variables, replacements);
            },
            .list, .result => |inner| self.needsNestedOptional(inner, variables, replacements),
            .map => |m| self.needsNestedOptional(m.key, variables, replacements) or self.needsNestedOptional(m.value, variables, replacements),
            .record => |fields| for (fields) |field| {
                if (self.needsNestedOptional(field.ty, variables, replacements)) break true;
            } else false,
            .@"union" => |members| for (members) |member| {
                if (self.needsNestedOptional(member, variables, replacements)) break true;
            } else false,
            else => false,
        };
    }

    pub fn concrete(self: *Solver, t: Type, variables: []const Type, replacements: []const Type) error{OutOfMemory}!?Type {
        const result = try self.substitute(t, variables, replacements);
        return if (self.table.isOpen(result)) null else result;
    }

    pub fn substitute(self: *Solver, t: Type, variables: []const Type, replacements: []const Type) error{OutOfMemory}!Type {
        const resolved = self.resolve(t);
        for (variables, replacements) |variable, replacement| if (resolved == variable) return replacement;
        const desc = self.table.desc(resolved);
        return switch (desc) {
            .list => |inner| try self.table.list(self.arena, try self.substitute(inner, variables, replacements)),
            .result => |inner| try self.table.result(self.arena, try self.substitute(inner, variables, replacements)),
            .optional => |inner| try self.table.optional(self.arena, try self.substitute(inner, variables, replacements)),
            .map => |m| try self.table.map(self.arena, try self.substitute(m.key, variables, replacements), try self.substitute(m.value, variables, replacements)),
            .record => |fields| blk: {
                const out = try self.arena.alloc(types.Field, fields.len);
                for (fields, out) |field, *target| target.* = .{ .name = field.name, .ty = try self.substitute(field.ty, variables, replacements) };
                break :blk (try self.table.record(self.arena, out)).?;
            },
            else => resolved,
        };
    }
};
