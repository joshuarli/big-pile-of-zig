//! Whether Rust's `xsht lint` can compare a file's checked bodies before and
//! after an edit. Its rules that delete a written type or effect clause do so
//! for the whole program, and report nothing when the program holds a site
//! that its comparison has no place for. The sites, as the pinned version
//! leaves them out:
//!
//! - a redirection of `run` or `run.status`, whose failure has its own site;
//! - a command that is a statement and propagates its failure as `?` does,
//!   where the statement's text goes on after the command's;
//! - an operator or a pipeline stage on a value whose type starts as `[]` and
//!   is still open there. In a function that is only a choice whose first
//!   branch is `[]`.
const std = @import("std");
const syntax = @import("xsht_syntax.zig");

/// Whether `source`, one file of a program, holds none of the sites. A text
/// that the reader refuses counts as comparable.
pub fn comparable(arena: std.mem.Allocator, source: []const u8) error{OutOfMemory}!bool {
    const tree = syntax.parse(arena, source) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Unsupported => return true,
    };
    var walk: Walk = .{ .arena = arena };
    walk.statements(tree.statements) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Site => return false,
    };
    return true;
}

/// What is still open of a value's type.
const Open = union(enum) {
    /// All of it is known.
    known,
    /// The type of an item of an open list.
    item,
    /// `List[?]`
    list,
    /// A record with a field that is not `known`.
    record: []const Field,

    const Field = struct { name: []const u8, open: Open };
};

const Walk = struct {
    arena: std.mem.Allocator,
    names: std.ArrayList(Name) = .empty,
    /// In a function, where the type of a written `[]` is solved before the
    /// body is compared.
    function: bool = false,

    const Name = struct { name: []const u8, open: Open };
    const Error = error{ OutOfMemory, Site };

    fn statements(self: *Walk, items: []const *syntax.Stmt) Error!void {
        const scope = self.names.items.len;
        defer self.names.shrinkRetainingCapacity(scope);
        for (items) |stmt| try self.statement(stmt);
    }

    fn statement(self: *Walk, stmt: *const syntax.Stmt) Error!void {
        switch (stmt.kind) {
            .command => |command| if (command.kind == .run) {
                const run = command.kind.run;
                const status = statusForm(run);
                if (!run.captured and (if (status) command.propagated or run.propagated else true) and
                    (run.span.start != stmt.span.start or run.span.end != stmt.span.end)) return error.Site;
            },
            .binding => |binding| {
                try self.children(stmt.kind);
                const open: Open = if (binding.ty != null) .known else switch (binding.value) {
                    .run => .known,
                    .expr => |value| if (isEmptyList(value) and !self.function) .list else try self.openOf(value),
                };
                return self.bind(binding.target, open);
            },
            .@"for" => |loop| {
                try self.children(loop.iter);
                const scope = self.names.items.len;
                defer self.names.shrinkRetainingCapacity(scope);
                try self.bind(loop.target, if (try self.openOf(loop.iter) == .list) .item else .known);
                return self.children(loop.block);
            },
            .for_index => |loop| if (try self.openOf(loop.source) == .list) return error.Site,
            else => {},
        }
        try self.children(stmt.kind);
    }

    fn bind(self: *Walk, target: *const syntax.Target, open: Open) Error!void {
        switch (target.kind) {
            .name => |name| try self.names.append(self.arena, .{ .name = name, .open = open }),
            .record => |record| for (record.fields) |field| try self.bind(field.target, fieldOf(open, field.name)),
        }
    }

    fn expression(self: *Walk, expr: *const syntax.Expr) Error!void {
        switch (expr.kind) {
            .binary => |binary| if (try self.openOf(binary.left) != .known or try self.openOf(binary.right) != .known) return error.Site,
            inline .pipeline, .structured => |pipeline| if (try self.openOf(pipeline.input) == .list) return error.Site,
            .list_comp => |comprehension| {
                const scope = self.names.items.len;
                defer self.names.shrinkRetainingCapacity(scope);
                try self.qualifiers(comprehension.qualifiers);
                return self.children(comprehension.expr);
            },
            .map_comp => |comprehension| {
                const scope = self.names.items.len;
                defer self.names.shrinkRetainingCapacity(scope);
                try self.qualifiers(comprehension.qualifiers);
                try self.children(comprehension.key);
                return self.children(comprehension.value);
            },
            else => {},
        }
        try self.children(expr.kind);
    }

    fn qualifiers(self: *Walk, items: []const syntax.Qualifier) Error!void {
        for (items) |item| {
            switch (item.kind) {
                .@"if" => |condition| try self.expression(condition),
                .@"for" => |loop| {
                    try self.expression(loop.iter);
                    try self.bind(loop.target, if (try self.openOf(loop.iter) == .list) .item else .known);
                },
            }
        }
    }

    /// `run` and `run.status`, which give a status and no output.
    fn statusForm(run: *const syntax.Run) bool {
        const head = run.segments[0].head;
        return std.mem.eql(u8, head, "run") or std.mem.eql(u8, head, "run.status");
    }

    fn runForm(self: *Walk, run: *const syntax.Run) Error!void {
        if (statusForm(run) and !run.captured) for (run.segments) |segment| {
            for (segment.tail) |operand| if (operand == .redirection) return error.Site;
        };
        try self.children(run.segments);
    }

    /// Goes through everything that `value` holds.
    fn children(self: *Walk, value: anytype) Error!void {
        const T = @TypeOf(value);
        switch (T) {
            *syntax.Stmt => return self.statement(value),
            *syntax.Expr => return self.expression(value),
            *syntax.Run => return self.runForm(value),
            *syntax.Block => {
                const scope = self.names.items.len;
                defer self.names.shrinkRetainingCapacity(scope);
                for (value.params) |name| try self.names.append(self.arena, .{ .name = name, .open = .known });
                return self.statements(value.statements);
            },
            *syntax.Function => {
                const scope = self.names.items.len;
                defer self.names.shrinkRetainingCapacity(scope);
                for (value.params) |param| {
                    if (param.default) |default| try self.expression(default);
                    try self.names.append(self.arena, .{ .name = param.name, .open = .known });
                }
                const outer = self.function;
                self.function = true;
                defer self.function = outer;
                return self.children(value.body);
            },
            else => {},
        }
        switch (@typeInfo(T)) {
            .pointer => |pointer| if (pointer.size == .slice) {
                if (pointer.child != u8) for (value) |item| try self.children(item);
            } else if (@typeInfo(pointer.child) != .@"opaque" and pointer.child != syntax.StageInfo) try self.children(value.*),
            .optional => if (value) |inner| try self.children(inner),
            .@"struct" => |info| inline for (info.field_names) |name| try self.children(@field(value, name)),
            .@"union" => switch (value) {
                inline else => |payload| try self.children(payload),
            },
            else => {},
        }
    }

    fn openOf(self: *Walk, expr: *const syntax.Expr) Error!Open {
        switch (expr.kind) {
            .ident => |name| {
                var index = self.names.items.len;
                while (index > 0) {
                    index -= 1;
                    if (std.mem.eql(u8, self.names.items[index].name, name)) return self.names.items[index].open;
                }
                return .known;
            },
            .list => |elements| {
                if (elements.len == 0) return .known;
                const first = elements[0];
                if (first.splice != null) {
                    for (elements) |element| if (element.splice == null or try self.openOf(element.value) != .list) return .known;
                    return .list;
                }
                if (self.function or !isEmptyList(first.value)) return .known;
                // A later item that isn't empty fixes the type.
                for (elements[1..]) |element| if (element.splice != null or !isEmptyList(element.value)) return .known;
                return .list;
            },
            .record => |fields| {
                var open: std.ArrayList(Open.Field) = .empty;
                for (fields) |field| {
                    if (field.kind != .named or field.kind.named.path.len != 1) continue;
                    const value = field.kind.named.value;
                    const of: Open = if (isEmptyList(value) and !self.function) .list else try self.openOf(value);
                    if (of != .known) try open.append(self.arena, .{ .name = field.kind.named.path[0], .open = of });
                }
                return if (open.items.len == 0) .known else .{ .record = open.items };
            },
            // A choice has the type of its first branch, which a later list
            // literal can still fix.
            .@"if" => |choice| {
                var values: std.ArrayList(*const syntax.Expr) = .empty;
                for (choice.branches) |branch| try values.append(self.arena, branch.value);
                try values.append(self.arena, choice.else_value);
                return self.choiceOf(values.items);
            },
            .match => |choice| {
                var values: std.ArrayList(*const syntax.Expr) = .empty;
                for (choice.arms) |arm| try values.append(self.arena, arm.value);
                return self.choiceOf(values.items);
            },
            inline .field, .null_safe_field => |field| return fieldOf(try self.openOf(field.base), field.name),
            .index => |index| return if (try self.openOf(index.base) == .list) .item else .known,
            .slice => |slice| return if (try self.openOf(slice.base) == .list) .list else .known,
            .call => |call| {
                if (call.callee.kind != .field) return .known;
                const method = call.callee.kind.field;
                if (std.mem.eql(u8, method.name, "from") and call.args.len == 1 and method.base.kind == .ident and std.mem.eql(u8, method.base.kind.ident, "set")) {
                    const value = call.args[0].value() orelse return .known;
                    return if (try self.openOf(value) == .list) .list else .known;
                }
                return if (try self.openOf(method.base) == .item) .item else .known;
            },
            else => return .known,
        }
    }

    fn choiceOf(self: *Walk, values: []const *const syntax.Expr) Error!Open {
        const first = tail(values[0]) orelse return .known;
        if (!isEmptyList(first)) return self.openOf(first);
        for (values[1..]) |value| {
            const other = tail(value) orelse continue;
            if (other.kind == .list and other.kind.list.len != 0) return .known;
        }
        return .list;
    }

    /// The value of a branch, which may be a block.
    fn tail(expr: *const syntax.Expr) ?*const syntax.Expr {
        if (expr.kind != .value_block) return expr;
        const items = expr.kind.value_block.statements;
        if (items.len == 0) return null;
        const last = items[items.len - 1];
        return if (last.kind == .expr) tail(last.kind.expr) else null;
    }

    fn isEmptyList(expr: *const syntax.Expr) bool {
        return expr.kind == .list and expr.kind.list.len == 0;
    }

    fn fieldOf(open: Open, name: []const u8) Open {
        if (open == .item) return .item;
        if (open != .record) return .known;
        for (open.record) |field| if (std.mem.eql(u8, field.name, name)) return field.open;
        return .known;
    }
};
