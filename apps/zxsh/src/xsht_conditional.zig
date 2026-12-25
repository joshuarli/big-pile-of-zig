//! `lint.pattern-conditional` and `lint.boolean-pattern-test`: a `match` of
//! two arms that a pattern condition says in fewer words.
const std = @import("std");
const layout = @import("xsht_layout.zig");
const syntax = @import("xsht_syntax.zig");
const Span = syntax.Span;

pub const Rewrite = struct {
    span: Span,
    /// A `match` that only answers yes or no, for `is`.
    boolean: bool,
    replacement: ?[]const u8,
};

/// Whether the expression at a span of the source has a `Result` type.
pub const Results = std.AutoHashMapUnmanaged(Span, void);

/// The matches of `source` that a pattern condition can replace. A text that
/// the reader refuses has none.
pub fn rewrites(arena: std.mem.Allocator, source: []const u8, results: *const Results, width: usize) error{OutOfMemory}![]const Rewrite {
    const tree = syntax.parse(arena, source) catch |failure| switch (failure) {
        error.OutOfMemory => |e| return e,
        error.Unsupported => return &.{},
    };
    var search: Search = .{ .arena = arena, .source = source, .results = results, .width = width };
    try search.definitions(tree.statements);
    try search.children(tree.statements);
    return search.found.items;
}

const Search = struct {
    arena: std.mem.Allocator,
    source: []const u8,
    results: *const Results,
    width: usize,
    /// Every variant of the file's enums, and those of an enum that has only one.
    variants: std.StringHashMapUnmanaged(void) = .empty,
    lone_variants: std.StringHashMapUnmanaged(void) = .empty,
    found: std.ArrayList(Rewrite) = .empty,

    fn definitions(self: *Search, statements: []const *syntax.Stmt) !void {
        for (statements) |outer| {
            const stmt = if (outer.kind == .@"export") outer.kind.@"export" else outer;
            if (stmt.kind != .type_def) continue;
            const body = stmt.kind.type_def.body;
            if (body != .variants) continue;
            for (body.variants) |variant| if (variant.fields.len == 0) try self.variants.put(self.arena, variant.name, {});
            if (body.variants.len == 1) try self.lone_variants.put(self.arena, body.variants[0].name, {});
        }
    }

    fn children(self: *Search, value: anytype) error{OutOfMemory}!void {
        const T = @TypeOf(value);
        if (T == *syntax.Expr or T == *const syntax.Expr) {
            if (value.kind == .match) try self.expression(value);
        } else if (T == *syntax.Stmt or T == *const syntax.Stmt) {
            if (value.kind == .match) try self.statement(value);
        }
        switch (@typeInfo(T)) {
            .pointer => |pointer| if (pointer.size == .slice) {
                if (pointer.child != u8) for (value) |item| try self.children(item);
            } else if (pointer.child != syntax.StageInfo) try self.children(value.*),
            .optional => if (value) |inner| try self.children(inner),
            .@"struct" => |info| inline for (info.field_names) |name| try self.children(@field(value, name)),
            .@"union" => switch (value) {
                inline else => |payload| try self.children(payload),
            },
            else => {},
        }
    }

    fn text(self: *const Search, span: Span) []const u8 {
        return span.slice(self.source);
    }

    fn statement(self: *Search, stmt: *const syntax.Stmt) !void {
        const match = stmt.kind.match;
        if (match.arms.len != 2) return;
        const selected, const other = .{ match.arms[0], match.arms[1] };
        if (selected.guard != null or other.guard != null or !self.selects(selected.pattern) or !self.completes(match.value, selected.pattern, other.pattern)) return;
        const end = std.mem.trimEnd(u8, self.source[0..stmt.span.end], " \t\r\n;").len;
        const span: Span = .{ .start = stmt.span.start, .end = @intCast(end) };
        const replacement = if (std.mem.indexOfScalar(u8, self.text(span), '#') != null) null else text: {
            const body = try self.braced(selected.block.span);
            const rest = if (other.block.statements.len == 0) "" else try std.fmt.allocPrint(self.arena, " else {s}", .{try self.braced(other.block.span)});
            break :text try self.laidOut(span, try std.fmt.allocPrint(self.arena, "if let {s} = {s} {s}{s}", .{ self.text(selected.pattern.span), self.text(match.value.span), body, rest }), false);
        };
        try self.found.append(self.arena, .{ .span = span, .boolean = false, .replacement = replacement });
    }

    fn expression(self: *Search, expr: *const syntax.Expr) !void {
        const match = expr.kind.match;
        if (match.arms.len != 2) return;
        const selected, const other = .{ match.arms[0], match.arms[1] };
        if (selected.guard != null or other.guard != null) return;
        const commented = std.mem.indexOfScalar(u8, self.text(expr.span), '#') != null;
        if (selected.value.kind == .bool and other.value.kind == .bool) {
            const yes = selected.value.kind.bool;
            if (yes == other.value.kind.bool or !(other.pattern.kind == .wildcard or self.resultComplement(match.value, selected.pattern, other.pattern, false))) return;
            const replacement = if (commented or !self.bindsNothing(selected.pattern)) null else text: {
                const pattern = self.text(selected.pattern.span);
                break :text try std.fmt.allocPrint(self.arena, "{s}(({s}) is {s}{s}{s})", .{
                    if (yes) "" else "!",
                    self.text(match.value.span),
                    if (selected.pattern.kind == .alternation) "(" else "",
                    pattern,
                    if (selected.pattern.kind == .alternation) ")" else "",
                });
            };
            try self.found.append(self.arena, .{ .span = expr.span, .boolean = true, .replacement = replacement });
            return;
        }
        if (!self.selects(selected.pattern) or !self.completes(match.value, selected.pattern, other.pattern)) return;
        const replacement = if (commented) null else text: {
            const written = try std.fmt.allocPrint(self.arena, "if let {s} = {s} {s} else {s}", .{
                self.text(selected.pattern.span), self.text(match.value.span), try self.branch(selected.value), try self.branch(other.value),
            });
            break :text try self.laidOut(expr.span, written, true);
        };
        try self.found.append(self.arena, .{ .span = expr.span, .boolean = false, .replacement = replacement });
    }

    fn branch(self: *Search, value: *const syntax.Expr) ![]const u8 {
        const written = self.text(value.span);
        return if (value.kind == .value_block) written else std.fmt.allocPrint(self.arena, "{{ {s} }}", .{written});
    }

    fn braced(self: *Search, span: Span) ![]const u8 {
        const written = self.text(span);
        return if (std.mem.startsWith(u8, std.mem.trimStart(u8, written, " \t\r\n"), "{")) written else std.fmt.allocPrint(self.arena, "{{ {s} }}", .{written});
    }

    /// `written` as the formatter lays it out at `span`.
    fn laidOut(self: *Search, span: Span, written: []const u8, value: bool) !?[]const u8 {
        const prefix = if (value) "let __pattern_conditional_value = " else "";
        const fragment = try std.mem.concat(self.arena, u8, &.{ prefix, written, "\n" });
        const formatted = layout.layOut(self.arena, fragment, .{ .width = self.width }) catch |failure| switch (failure) {
            error.OutOfMemory => |e| return e,
            error.Unsupported => return null,
        };
        const trimmed = std.mem.trimEnd(u8, formatted, " \t\r\n");
        if (!std.mem.startsWith(u8, trimmed, prefix)) return null;
        const line = if (std.mem.lastIndexOfScalar(u8, self.source[0..span.start], '\n')) |at| at + 1 else 0;
        const before = self.source[line..span.start];
        const indent = before[0 .. before.len - std.mem.trimStart(u8, before, " \t").len];
        var out: std.ArrayList(u8) = .empty;
        for (trimmed[prefix.len..]) |c| {
            try out.append(self.arena, c);
            if (c == '\n') try out.appendSlice(self.arena, indent);
        }
        if (!value) {
            // A blank line sets an `if` over several lines off from the next statement.
            const following = self.source[span.end..];
            const rest = std.mem.trimStart(u8, following, " \t\r\n");
            const gap = following[0 .. following.len - rest.len];
            if (rest.len != 0 and rest[0] != '}' and std.mem.count(u8, gap, "\n") == 1) try out.append(self.arena, '\n');
        }
        return out.items;
    }

    /// Whether the second arm takes all that the first leaves.
    fn completes(self: *const Search, value: *const syntax.Expr, selected: *const syntax.Pattern, other: *const syntax.Pattern) bool {
        return other.kind == .wildcard or self.resultComplement(value, selected, other, true);
    }

    fn resultComplement(self: *const Search, value: *const syntax.Expr, selected: *const syntax.Pattern, other: *const syntax.Pattern, may_bind: bool) bool {
        if (selected.kind != .constructor or other.kind != .constructor or !self.results.contains(value.span)) return false;
        const left, const right = .{ selected.kind.constructor, other.kind.constructor };
        const opposite = (std.mem.eql(u8, left.name, "Ok") and std.mem.eql(u8, right.name, "Err")) or
            (std.mem.eql(u8, left.name, "Err") and std.mem.eql(u8, right.name, "Ok"));
        const chosen = left.arg orelse return false;
        const rest = right.arg orelse return false;
        return opposite and rest.kind == .wildcard and (chosen.kind == .wildcard or (may_bind and chosen.kind == .name));
    }

    /// Whether the pattern both tests its value and binds a part of it.
    fn selects(self: *const Search, pattern: *const syntax.Pattern) bool {
        switch (pattern.kind) {
            .name, .wildcard, .alternation, .tuple => return false,
            .list => |list| if (list.elements.len == 0 and list.rest != null) return false,
            .constructor => |constructor| {
                const name = constructor.name;
                if (!std.mem.eql(u8, name, "Ok") and !std.mem.eql(u8, name, "Err") and self.lone_variants.contains(name)) return false;
            },
            else => {},
        }
        return !self.bindsNothing(pattern);
    }

    fn bindsNothing(self: *const Search, pattern: *const syntax.Pattern) bool {
        return switch (pattern.kind) {
            .wildcard, .literal, .facet => true,
            .name => |name| self.variants.contains(name),
            .type => |tested| tested.binding == null,
            .constructor => |constructor| if (constructor.arg) |arg| self.bindsNothing(arg) else true,
            .record => |record| self.fieldsBindNothing(record.fields),
            .variant => |variant| self.fieldsBindNothing(variant.fields),
            .list => |list| self.allBindNothing(list.elements) and (list.rest == null or self.bindsNothing(list.rest.?)),
            .tuple, .alternation => |items| self.allBindNothing(items),
            .group => |child| self.bindsNothing(child),
            .alias => false,
            // Which holes of a text pattern bind is not read here.
            .text => false,
        };
    }

    fn allBindNothing(self: *const Search, patterns: []const *syntax.Pattern) bool {
        return for (patterns) |pattern| {
            if (!self.bindsNothing(pattern)) break false;
        } else true;
    }

    fn fieldsBindNothing(self: *const Search, fields: []const syntax.PatternField) bool {
        return for (fields) |field| {
            if (!self.bindsNothing(field.pattern)) break false;
        } else true;
    }
};
