//! `lint.prefer-collect`: a local list that is declared empty and then only
//! appended to, up to its first read, is the list a `collect` block builds.
//! Each append becomes a `yield`:
//!
//!     var names = []                    let names = collect {
//!     for unit in units {                 for unit in units {
//!       names += [unit.name]                yield unit.name
//!     }                                   }
//!                                       }
//!
//! The block is no boundary, so `?`, `return`, `break` and `continue` in it go
//! where they went. A list is found only where the rewrite changes nothing
//! else: the statements that become the block name it in appends alone, declare
//! and defer nothing themselves, build no other list and hold no `yield`,
//! comment or string of several lines.
const std = @import("std");
const syntax = @import("xsht_syntax.zig");
const format = @import("xsht_format.zig");
const zxsh = @import("zxsh.zig");
const Span = syntax.Span;

pub const List = struct {
    name: []const u8,
    declaration: Span,
    span: Span,
    replacement: []const u8,
    /// The statements of the block that declares it.
    block: []const *syntax.Stmt,
};

/// The lists of `source` that a `collect` block can build. A text that the
/// reader refuses has none.
pub fn built(arena: std.mem.Allocator, source: []const u8, line_width: usize) error{OutOfMemory}![]const List {
    const tree = syntax.parse(arena, source) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Unsupported => return &.{},
    };
    const tokens = syntax.lex(arena, source, 0, source.len) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Unsupported => return &.{},
    };
    var search: Search = .{ .arena = arena, .source = source, .tokens = tokens, .line_width = line_width };
    try search.children(tree.statements);
    return search.found.items;
}

/// One append to the list, as the `yield` that replaces it. `top`: it is a
/// statement of the block itself.
const Append = struct { start: usize, end: usize, replacement: []const u8, top: bool };

const Search = struct {
    arena: std.mem.Allocator,
    source: []const u8,
    tokens: []const syntax.Token,
    line_width: usize,
    found: std.ArrayList(List) = .empty,

    fn children(self: *Search, value: anytype) error{OutOfMemory}!void {
        const T = @TypeOf(value);
        if (T == []const *syntax.Stmt) for (0..value.len) |index| {
            if (try self.list(value, index)) |found| try self.found.append(self.arena, found);
        };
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

    fn list(self: *Search, stmts: []const *syntax.Stmt, index: usize) error{OutOfMemory}!?List {
        const declaration = stmts[index];
        if (declaration.kind != .binding) return null;
        const binding = declaration.kind.binding;
        if (binding.word != .@"var" or binding.target.kind != .name or binding.value != .expr) return null;
        const initial = binding.value.expr;
        if (initial.kind != .list or initial.kind.list.len != 0) return null;
        const name = binding.target.kind.name;
        const source = self.source;
        // The statements before the first that names the list stay where they
        // are; the declaration moves down to that statement.
        var first = index + 1;
        while (first < stmts.len and !mentions(stmts[first].span.slice(source), name)) first += 1;
        if (first == stmts.len) return null;
        var scan: Scan = .{ .arena = self.arena, .source = source, .name = name };
        var last: ?usize = null;
        var appended: usize = 0;
        for (stmts[first..], first..) |stmt, at| {
            const before = scan.appends.items.len;
            if (!try scan.statement(stmt, true)) break;
            if (scan.appends.items.len > before) {
                last = at;
                appended = scan.appends.items.len;
            }
        }
        const end_at = last orelse return null;
        const appends = scan.appends.items[0..appended];

        const start = declaration.span.start;
        const body_start = stmts[first].span.start;
        const end = body_start + std.mem.trimEnd(u8, source[body_start..stmts[end_at].span.end], blank).len;
        const body = source[body_start..end];
        const indent = lineIndent(source, start) orelse return null;
        const body_indent = lineIndent(source, body_start) orelse return null;
        if (std.mem.indexOf(u8, body, "\"\"\"") != null or mentions(body, "yield")) return null;
        // Nothing assigns the list afterwards, so it is a `let`. A list whose
        // appends are all statements of the block is a list literal.
        if (self.assigns(name, end, stmts[stmts.len - 1].span.end)) return null;
        for (appends) |append| {
            if (!append.top) break;
        } else return null;

        var block: std.ArrayList(u8) = .empty;
        var cursor = body_start;
        for (appends) |append| {
            try block.appendSlice(self.arena, source[cursor..append.start]);
            try block.appendSlice(self.arena, append.replacement);
            cursor = append.end;
        }
        try block.appendSlice(self.arena, source[cursor..end]);
        var written: std.ArrayList(u8) = .empty;
        if (first > index + 1) try written.appendSlice(self.arena, source[stmts[index + 1].span.start..body_start]);
        try written.print(self.arena, "let {s}", .{name});
        if (binding.ty) |ty| try written.print(self.arena, ": {s}", .{ty.span.slice(source)});
        try written.appendSlice(self.arena, " = collect {\n");
        var lines = std.mem.splitScalar(u8, block.items, '\n');
        var number: usize = 0;
        while (lines.next()) |line| : (number += 1) {
            if (line.len != 0) {
                const text = if (number == 0) line else if (std.mem.startsWith(u8, line, body_indent)) line[body_indent.len..] else std.mem.trimStart(u8, line, blank);
                try written.print(self.arena, "{s}  {s}", .{ indent, text });
            }
            try written.append(self.arena, '\n');
        }
        try written.print(self.arena, "{s}}}", .{indent});

        // The block's statements move two columns right. A line that no longer
        // fits is broken as the formatter breaks it.
        const replacement = if (widest(indent, written.items) > self.line_width)
            (try self.laidOut(written.items, indent)) orelse return null
        else
            written.items;
        // A fix is never applied across a comment.
        if (std.mem.indexOfScalar(u8, source[start..end], '#') != null) return null;
        // An appended value is moved under `yield`, which not every
        // expression may follow.
        const alone = zxsh.Source.init(self.arena, "", replacement) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
        var diagnostics: zxsh.diag.List = .{ .arena = self.arena };
        _ = try zxsh.parser.parse(self.arena, alone, &diagnostics);
        if (diagnostics.has()) return null;
        return .{ .name = name, .declaration = declaration.span, .span = .{ .start = start, .end = end }, .replacement = replacement, .block = stmts };
    }

    /// `statements`, which stand at `indent` in their file, laid out as the
    /// formatter lays them out there: as the statements of a block, one level
    /// deep, in a line that is as much narrower as their own block is deeper.
    fn laidOut(self: *Search, statements: []const u8, indent: []const u8) error{OutOfMemory}!?[]const u8 {
        const open = "loop {\n";
        const close = "}\n";
        const level = "  ";
        var block: std.ArrayList(u8) = .empty;
        try block.appendSlice(self.arena, open);
        var lines = std.mem.splitScalar(u8, statements, '\n');
        var number: usize = 0;
        while (lines.next()) |whole| : (number += 1) {
            const line = if (number == 0) whole else if (std.mem.startsWith(u8, whole, indent)) whole[indent.len..] else std.mem.trimStart(u8, whole, blank);
            if (line.len != 0) try block.print(self.arena, "{s}{s}", .{ level, line });
            try block.append(self.arena, '\n');
        }
        try block.appendSlice(self.arena, close);
        if (self.line_width + level.len < indent.len) return null;
        const output = try format.layOut(self.arena, block.items, .{ .width = self.line_width + level.len - indent.len }) orelse return null;
        if (!std.mem.startsWith(u8, output, open) or !std.mem.endsWith(u8, output, close)) return null;
        var written: std.ArrayList(u8) = .empty;
        var parts = std.mem.splitScalar(u8, std.mem.trimEnd(u8, output[open.len .. output.len - close.len], "\n"), '\n');
        number = 0;
        while (parts.next()) |line| : (number += 1) {
            if (number > 0) try written.append(self.arena, '\n');
            if (line.len == 0) continue;
            if (!std.mem.startsWith(u8, line, level)) return null;
            if (number > 0) try written.appendSlice(self.arena, indent);
            try written.appendSlice(self.arena, line[level.len..]);
        }
        return written.items;
    }

    /// Whether something between `start` and `end` assigns `name`, or a part
    /// of it such as `name.field[0]`.
    fn assigns(self: *const Search, name: []const u8, start: usize, end: usize) bool {
        var at = std.sort.partitionPoint(syntax.Token, self.tokens, start, struct {
            fn before(offset: usize, token: syntax.Token) bool {
                return token.start < offset;
            }
        }.before);
        while (self.tokens[at].tag != .eof and self.tokens[at].start < end) : (at += 1) {
            if (self.tokens[at].tag == .ident and std.mem.eql(u8, self.tokens[at].span().slice(self.source), name) and self.assignedAt(at + 1)) return true;
        }
        return false;
    }

    fn assignedAt(self: *const Search, first: usize) bool {
        var at = first;
        while (true) switch (self.tokens[at].tag) {
            .lbracket => {
                var depth: usize = 0;
                while (true) : (at += 1) switch (self.tokens[at].tag) {
                    .lbracket => depth += 1,
                    .rbracket => {
                        depth -= 1;
                        if (depth == 0) break;
                    },
                    .eof => return false,
                    else => {},
                };
                at += 1;
            },
            .dot => {
                if (self.tokens[at + 1].tag != .ident and self.tokens[at + 1].tag != .keyword) return false;
                at += 2;
            },
            .newline, .comment => {
                var next = at;
                while (self.tokens[next].tag == .newline or self.tokens[next].tag == .comment) next += 1;
                if (self.tokens[next].tag != .dot) return false;
                at = next;
            },
            else => {
                const rest = self.source[self.tokens[at].start..];
                for ([_][]const u8{ "+=", "-=", "*=", "/=", "%=" }) |operator| if (std.mem.startsWith(u8, rest, operator)) return true;
                return self.tokens[at].tag == .equals;
            },
        };
    }
};

const Scan = struct {
    arena: std.mem.Allocator,
    source: []const u8,
    name: []const u8,
    appends: std.ArrayList(Append) = .empty,

    fn names(self: *const Scan, span: Span) bool {
        return mentions(span.slice(self.source), self.name);
    }

    /// Whether the statement may stand in the block: it names the list only
    /// in appends that a `yield` can replace. `top`: it is one of the block's
    /// own, where a declaration or a `defer` would get a shorter life.
    fn statement(self: *Scan, stmt: *const syntax.Stmt, top: bool) error{OutOfMemory}!bool {
        const span = stmt.span;
        switch (stmt.kind) {
            .assign => |assignment| {
                if (try self.append(stmt, top)) |found| {
                    try self.appends.append(self.arena, found);
                    return true;
                }
                if (self.names(span)) return false;
                // One list per block.
                if (assignment.value != .expr) return true;
                const value = assignment.value.expr;
                if (std.mem.eql(u8, assignment.op, "+=")) return value.kind != .list;
                return !(std.mem.eql(u8, assignment.op, "=") and value.kind == .call and value.kind.call.callee.kind == .field and
                    std.mem.eql(u8, value.kind.call.callee.kind.field.name, "push"));
            },
            .@"for" => |loop| return self.compound(span, &.{loop.block}),
            .@"while" => |loop| return self.compound(span, &.{loop.block}),
            .loop => |block| return self.compound(span, &.{block}),
            .for_index => |loop| return self.compound(span, &.{loop.body}),
            .@"if" => |choice| {
                var blocks: std.ArrayList(*const syntax.Block) = .empty;
                for (choice.branches) |branch| try blocks.append(self.arena, branch.block);
                if (choice.else_block) |block| try blocks.append(self.arena, block);
                return self.compound(span, blocks.items);
            },
            .match => |match| {
                var blocks: std.ArrayList(*const syntax.Block) = .empty;
                for (match.arms) |arm| try blocks.append(self.arena, arm.block);
                return self.compound(span, blocks.items);
            },
            .guarded => |guarded| return !self.names(guarded.condition.span) and try self.statement(guarded.stmt, top),
            .expr => |value| return if (value.kind == .value_block) self.compound(span, &.{value.kind.value_block}) else !self.names(span),
            .guard, .fail, .atomically, .wait_until, .@"break", .@"continue", .@"return", .assert, .command => return !self.names(span),
            // Only in a block of its own.
            .use, .@"export", .type_def, .error_def, .binding, .function, .signal_hook, .yield, .yield_delegate, .@"defer", .guard_let, .exit, .tail_name => return !top and !self.names(span),
        }
    }

    /// A statement with blocks: its own text names the list nowhere, and
    /// every statement of its blocks may stand.
    fn compound(self: *Scan, span: Span, blocks: []const *const syntax.Block) error{OutOfMemory}!bool {
        var cursor = span.start;
        for (blocks) |block| {
            if (block.span.start < cursor or self.names(.{ .start = cursor, .end = block.span.start })) return false;
            cursor = block.span.end;
        }
        if (cursor > span.end or self.names(.{ .start = cursor, .end = span.end })) return false;
        for (blocks) |block| {
            if (block.params.len != 0) return false;
            for (block.statements) |stmt| if (!try self.statement(stmt, false)) return false;
        }
        return true;
    }

    fn isList(self: *const Scan, value: *const syntax.Expr) bool {
        return value.kind == .ident and std.mem.eql(u8, value.kind.ident, self.name);
    }

    /// The `yield` that replaces `NAME = NAME.push(V)`, `NAME += [V]` or
    /// `NAME += MORE`, when the appended value does not name the list.
    fn append(self: *Scan, stmt: *const syntax.Stmt, top: bool) error{OutOfMemory}!?Append {
        const assignment = stmt.kind.assign;
        if (assignment.value != .expr or assignment.target.* != .name or !std.mem.eql(u8, assignment.target.name, self.name)) return null;
        const value = assignment.value.expr;
        var prefix: []const u8 = "yield @";
        var item = value;
        if (std.mem.eql(u8, assignment.op, "=")) {
            if (value.kind != .call) return null;
            const call = value.kind.call;
            if (call.callee.kind != .field or !std.mem.eql(u8, call.callee.kind.field.name, "push") or !self.isList(call.callee.kind.field.base)) return null;
            if (call.args.len != 1 or call.args[0].kind != .positional) return null;
            prefix = "yield ";
            item = call.args[0].kind.positional;
        } else if (!std.mem.eql(u8, assignment.op, "+=")) {
            return null;
        } else if (value.kind == .list and value.kind.list.len == 1 and value.kind.list[0].splice == null) {
            prefix = "yield ";
            item = value.kind.list[0].value;
        }
        const text = item.span.slice(self.source);
        if (text.len == 0 or mentions(text, self.name)) return null;
        return .{
            .start = stmt.span.start,
            .end = stmt.span.start + trimSuffix(std.mem.trimEnd(u8, stmt.span.slice(self.source), blank)).len,
            .replacement = try std.mem.concat(self.arena, u8, &.{ prefix, try self.moved(stmt, item, text) orelse return null }),
            .top = top,
        };
    }

    fn trimSuffix(text: []const u8) []const u8 {
        return if (std.mem.endsWith(u8, text, ";")) text[0 .. text.len - 1] else text;
    }

    /// A value that begins a line of its own inside the brackets is indented
    /// under them. Under `yield` it begins on the statement's line, so its
    /// other lines move left by that much.
    fn moved(self: *Scan, stmt: *const syntax.Stmt, item: *const syntax.Expr, text: []const u8) error{OutOfMemory}!?[]const u8 {
        const indent = lineIndent(self.source, item.span.start) orelse return text;
        if (std.mem.indexOfScalar(u8, text, '\n') == null) return text;
        const own = lineIndent(self.source, stmt.span.start) orelse return null;
        if (indent.len < own.len) return null;
        const outdent = indent.len - own.len;
        var out: std.ArrayList(u8) = .empty;
        var lines = std.mem.splitScalar(u8, text, '\n');
        var number: usize = 0;
        while (lines.next()) |line| : (number += 1) {
            if (number > 0) try out.append(self.arena, '\n');
            if (number == 0 or line.len == 0) {
                try out.appendSlice(self.arena, line);
                continue;
            }
            const spaces = line.len - std.mem.trimStart(u8, line, " ").len;
            if (spaces < outdent) return null;
            try out.appendSlice(self.arena, line[outdent..]);
        }
        return out.items;
    }
};

const blank = " \t\r\n";

/// The most columns of a line of `text`, which starts at `indent`.
fn widest(indent: []const u8, text: []const u8) usize {
    var most: usize = 0;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var before = indent.len;
    while (lines.next()) |line| {
        most = @max(most, before + (std.unicode.utf8CountCodepoints(line) catch line.len));
        before = 0;
    }
    return most;
}

/// The whitespace that begins the line of `offset`, when nothing else stands
/// before `offset` on that line.
fn lineIndent(source: []const u8, offset: usize) ?[]const u8 {
    const line = if (std.mem.lastIndexOfScalar(u8, source[0..offset], '\n')) |newline| newline + 1 else 0;
    const text = source[line..offset];
    return if (std.mem.trim(u8, text, blank).len == 0) text else null;
}

/// Whether `text` holds `name` as a whole word.
fn mentions(text: []const u8, name: []const u8) bool {
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, text, at, name)) |found| : (at = found + 1) {
        if (found != 0 and isWord(text[found - 1])) continue;
        const after = found + name.len;
        if (after == text.len or !isWord(text[after])) return true;
    }
    return false;
}

fn isWord(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_';
}
