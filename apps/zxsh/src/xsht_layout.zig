//! The layout of `xsht fmt`: one text for each program, whatever its spacing
//! was. This follows the formatter of XSH decision by decision, since both must
//! write the same file; where a rule here looks arbitrary, it is the rule there.

const std = @import("std");
const ast = @import("ast.zig");
const syntax = @import("xsht_syntax.zig");
const grouping = @import("xsht_grouping.zig");

const Context = grouping.Context;
const Block = syntax.Block;
const Expr = syntax.Expr;
const Span = syntax.Span;
const Stmt = syntax.Stmt;
const Pattern = syntax.Pattern;
const Text = std.ArrayList(u8);

pub const Error = syntax.Error;

/// A name of an expansion that no identifier can spell, and its printed one.
pub const HiddenName = struct { hidden: []const u8, fresh: []const u8 };

pub const Options = struct {
    width: usize,
    /// Write each sugar statement as what it stands for.
    desugar: bool = false,
    names: []const HiddenName = &.{},
};

/// The text of `source` laid out, or `error.Unsupported` where it holds
/// something that the parser does not read.
pub fn layOut(arena: std.mem.Allocator, source: []const u8, options: Options) Error![]const u8 {
    const tree = try syntax.parse(arena, source);
    const brackets = try arena.alloc(u32, source.len + 1);
    var count: u32 = 0;
    for (source, 0..) |c, index| {
        brackets[index] = count;
        if (c == '(' or c == '[' or c == '{') count += 1;
    }
    brackets[source.len] = count;
    var renderings: Renderings = .empty;
    var expansions: std.AutoHashMapUnmanaged(*const Stmt, *Stmt) = .empty;
    var writer: Writer = .{
        .arena = arena,
        .source = source,
        .options = options,
        .comments = tree.comments,
        .sugars = tree.sugars,
        .brackets_before = brackets,
        .renderings = &renderings,
        .expansions = &expansions,
    };
    var out: Text = .empty;
    try writer.writeProgram(tree.statements, &out);
    return out.items;
}

/// What a rendering writes, by the function that writes it.
const Node = union(enum) {
    expr: struct { *const Expr, Context },
    breakable: struct { *const Expr, Context },
    stmt: struct { *const Stmt, usize },
};

/// What a rendering reads and may change besides the line written so far.
const State = struct {
    expand_collections: bool,
    after_expression: bool,
    arm_statement: bool,
    pending_comments: usize,
};

const Site = struct {
    node: Node,
    inline_only: bool,
    state: State,
    line: []const u8,

    const HashContext = struct {
        pub fn hash(_: HashContext, site: Site) u64 {
            var hasher: std.hash.Wyhash = .init(@intFromEnum(site.node));
            const address = switch (site.node) {
                inline else => |node| @intFromPtr(node[0]),
            };
            hasher.update(std.mem.asBytes(&address));
            hasher.update(std.mem.asBytes(&site.state.pending_comments));
            hasher.update(&.{@intFromBool(site.inline_only)});
            hasher.update(site.line);
            return hasher.final();
        }

        pub fn eql(_: HashContext, a: Site, b: Site) bool {
            return std.meta.eql(a.node, b.node) and a.inline_only == b.inline_only and
                std.meta.eql(a.state, b.state) and std.mem.eql(u8, a.line, b.line);
        }
    };
};

/// Finished renderings by where they were written. A construct is written on
/// one line to measure it and broken when it does not fit, and so is all in it,
/// so without this the work doubles with every level of nesting.
const Renderings = std.HashMapUnmanaged(Site, struct { text: []const u8, after: State }, Site.HashContext, 80);

/// Nodes with fewer opening brackets nest too little to be worth remembering.
const remembered_brackets = 8;
const remembered_line = 16 * 1024;

const Writer = struct {
    arena: std.mem.Allocator,
    source: []const u8,
    options: Options,
    comments: []const Span,
    next_comment: usize = 0,
    expand_collections: bool = false,
    inline_only: bool = false,
    /// The statement before the one written ends in an expression that a line
    /// starting with `.name` would continue.
    after_expression: bool = false,
    /// The unbraced expression of a `match` arm is written.
    arm_statement: bool = false,
    sugars: []const Span,
    brackets_before: []const u32,
    /// How many renderings that may be thrown away enclose this one.
    speculation: usize = 0,
    renderings: *Renderings,
    expansions: *std.AutoHashMapUnmanaged(*const Stmt, *Stmt),

    // Text

    fn put(self: *Writer, out: *Text, text: []const u8) Error!void {
        try out.appendSlice(self.arena, text);
    }

    fn print(self: *Writer, out: *Text, comptime format: []const u8, args: anytype) Error!void {
        try out.print(self.arena, format, args);
    }

    fn indentBy(self: *Writer, indent: usize, out: *Text) Error!void {
        try out.appendNTimes(self.arena, ' ', indent * 2);
    }

    fn breakLine(self: *Writer, indent: usize, out: *Text) Error!void {
        try out.append(self.arena, '\n');
        try self.indentBy(indent, out);
    }

    fn slice(self: *const Writer, start: usize, end: usize) []const u8 {
        return if (start <= end) self.source[start..end] else "";
    }

    fn hasBreak(self: *const Writer, start: usize, end: usize) bool {
        return contains(self.slice(start, end), '\n');
    }

    fn isMultiline(self: *const Writer, expr: *const Expr) bool {
        return self.hasBreak(expr.span.start, expr.span.end);
    }

    /// Where the text of a span ends, before the spaces and line break that a
    /// statement may own.
    fn textEnd(self: *const Writer, span: Span) usize {
        return span.start + trimEnd(span.slice(self.source)).len;
    }

    fn nameText(self: *const Writer, name: []const u8) []const u8 {
        for (self.options.names) |entry| if (std.mem.eql(u8, entry.hidden, name)) return entry.fresh;
        return name;
    }

    /// Writes `token` after the expression written from `start`, with a space
    /// where the two would read as one token.
    fn putJoined(self: *Writer, out: *Text, start: usize, token: []const u8) Error!void {
        const last = if (lastToken(out.items[start..])) |found| found.span().slice(out.items[start..]) else "";
        const first = if (firstToken(token)) |found| found.span().slice(token) else "";
        if (!try self.staySeparate(last, first)) try self.put(out, " ");
        try self.put(out, token);
    }

    /// Whether two tokens, or none, stay two when no space parts them.
    fn staySeparate(self: *Writer, left: []const u8, right: []const u8) Error!bool {
        if (left.len == 0 or right.len == 0) return true;
        const joined = try std.mem.concat(self.arena, u8, &.{ left, right });
        var lexer: syntax.Lexer = .{ .source = joined };
        const first = (lexer.next() catch return false) orelse return false;
        const second = (lexer.next() catch return false) orelse return false;
        return first.end == left.len and second.start == left.len and second.end == joined.len;
    }

    fn fits(self: *const Writer, out: *const Text, text: []const u8, extra: usize) bool {
        return !contains(text, '\n') and width(currentLine(out)) + width(text) + extra <= self.options.width;
    }

    /// Whether every line of `text` fits.
    fn linesFit(self: *const Writer, out: *const Text, text: []const u8) bool {
        var lines = std.mem.splitScalar(u8, text, '\n');
        if (width(currentLine(out)) + width(lines.first()) > self.options.width) return false;
        while (lines.next()) |line| if (width(line) > self.options.width) return false;
        return true;
    }

    /// What `write` writes when it may break no line, without comments.
    fn renderInline(self: *Writer, context: anytype, comptime write: fn (*Writer, @TypeOf(context), *Text) Error!void) Error![]const u8 {
        var writer = self.*;
        writer.comments = &.{};
        writer.next_comment = 0;
        writer.expand_collections = false;
        writer.inline_only = true;
        writer.after_expression = false;
        writer.arm_statement = false;
        writer.speculation += 1;
        var out: Text = .empty;
        try write(&writer, context, &out);
        return out.items;
    }

    fn exprInline(self: *Writer, expr: *const Expr, context: Context) Error![]const u8 {
        return self.renderInline(.{ expr, context }, struct {
            fn write(writer: *Writer, args: struct { *const Expr, Context }, out: *Text) Error!void {
                try writer.writeExpr(args[0], args[1], out);
            }
        }.write);
    }

    /// Writes onto a copy of the current line and keeps the result only when
    /// it stays on that line and fits. What is written must hold no comment.
    fn tryOnLine(self: *Writer, out: *Text, context: anytype, comptime write: fn (*Writer, @TypeOf(context), *Text) Error!void) Error!bool {
        return self.tryLines(out, false, context, write);
    }

    /// With `allow_break` only the first line must fit.
    fn tryLines(self: *Writer, out: *Text, allow_break: bool, context: anytype, comptime write: fn (*Writer, @TypeOf(context), *Text) Error!void) Error!bool {
        const start = currentLine(out);
        var line: Text = .empty;
        try self.put(&line, start);
        const next_comment = self.next_comment;
        self.next_comment = self.comments.len;
        self.speculation += 1;
        try write(self, context, &line);
        self.speculation -= 1;
        self.next_comment = next_comment;
        var lines = std.mem.splitScalar(u8, line.items, '\n');
        if ((!allow_break and contains(line.items, '\n')) or width(lines.first()) > self.options.width) return false;
        try self.put(out, line.items[start.len..]);
        return true;
    }

    fn state(self: *const Writer) State {
        return .{
            .expand_collections = self.expand_collections,
            .after_expression = self.after_expression,
            .arm_statement = self.arm_statement,
            .pending_comments = self.comments.len - self.next_comment,
        };
    }

    /// Writes `node`, or what a rendering that may be thrown away wrote for it
    /// at the same place.
    fn remembered(self: *Writer, node: Node, span: Span, out: *Text) Error!void {
        const line = currentLine(out);
        if (self.speculation == 0 or line.len > remembered_line or
            self.brackets_before[span.end] - self.brackets_before[span.start] < remembered_brackets) return self.writeNode(node, out);
        const site: Site = .{ .node = node, .inline_only = self.inline_only, .state = self.state(), .line = try self.arena.dupe(u8, line) };
        if (self.renderings.get(site)) |found| {
            self.expand_collections = found.after.expand_collections;
            self.after_expression = found.after.after_expression;
            self.arm_statement = found.after.arm_statement;
            self.next_comment = self.comments.len - found.after.pending_comments;
            return self.put(out, found.text);
        }
        var copy: Text = .empty;
        try self.put(&copy, line);
        try self.writeNode(node, &copy);
        const text = copy.items[line.len..];
        try self.put(out, text);
        try self.renderings.put(self.arena, site, .{ .text = text, .after = self.state() });
    }

    fn writeNode(self: *Writer, node: Node, out: *Text) Error!void {
        switch (node) {
            .expr => |expr| try self.writeExprNow(expr[0], expr[1], out),
            .breakable => |expr| try self.writeBreakableNow(expr[0], expr[1], out),
            .stmt => |stmt| try self.writeStmtNow(stmt[0], stmt[1], out),
        }
    }

    // Comments

    fn hasCommentIn(self: *const Writer, start: usize, end: usize) bool {
        for (self.comments[self.next_comment..]) |comment| if (comment.start >= start and comment.start < end) return true;
        return false;
    }

    fn hasCommentBefore(self: *const Writer, offset: usize) bool {
        return self.next_comment < self.comments.len and self.comments[self.next_comment].start < offset;
    }

    fn skipCommentsBefore(self: *Writer, offset: usize) void {
        while (self.hasCommentBefore(offset)) self.next_comment += 1;
    }

    fn blankLineBetween(self: *const Writer, start: usize, end: usize) bool {
        return std.mem.count(u8, self.slice(start, end), "\n") >= 2;
    }

    /// Whether the author left a blank line between the statement at
    /// `previous` and what follows it.
    fn blankBefore(self: *const Writer, previous: Span, next_start: usize) bool {
        const next = if (self.hasCommentBefore(next_start)) self.comments[self.next_comment].start else next_start;
        return self.blankLineBetween(self.textEnd(previous), next);
    }

    /// Writes the comments before `offset`, each on its line, and returns
    /// whether one of them is `# fmt: skip`.
    fn commentsBefore(self: *Writer, offset: usize, indent: usize, out: *Text) Error!bool {
        var skip = false;
        while (self.hasCommentBefore(offset)) {
            const comment = self.comments[self.next_comment];
            const text = trimEnd(comment.slice(self.source));
            if (std.mem.eql(u8, std.mem.trim(u8, text[1..], " \t"), "fmt: skip")) skip = true;
            try self.indentBy(indent, out);
            try self.put(out, text);
            try self.put(out, "\n");
            self.next_comment += 1;
            const next = if (self.hasCommentBefore(offset)) self.comments[self.next_comment].start else offset;
            if (self.blankLineBetween(comment.end, next)) try self.put(out, "\n");
        }
        return skip;
    }

    /// Writes the comments before a closing delimiter, with no blank line
    /// before the delimiter.
    fn closingComments(self: *Writer, close: usize, indent: usize, out: *Text) Error!void {
        _ = try self.commentsBefore(close, indent, out);
        if (std.mem.endsWith(u8, out.items, "\n\n")) out.items.len -= 1;
    }

    /// The comment on the same line after `offset`, taken.
    fn takeTrailing(self: *Writer, offset: usize) ?Span {
        if (self.next_comment >= self.comments.len) return null;
        if (offset > 0 and (self.source[offset - 1] == '\n' or self.source[offset - 1] == '\r')) return null;
        const comment = self.comments[self.next_comment];
        if (comment.start < offset or std.mem.indexOfAny(u8, self.source[offset..comment.start], "\r\n") != null) return null;
        self.next_comment += 1;
        return comment;
    }

    fn trailingComment(self: *Writer, offset: usize, out: *Text) Error!void {
        const comment = self.takeTrailing(offset) orelse return;
        try self.print(out, " {s}", .{trimEnd(comment.slice(self.source))});
    }

    /// Writes the text of `span` as it is when a comment stands in it, for a
    /// form that has no place for one.
    fn keptForComment(self: *Writer, span: Span, out: *Text) Error!bool {
        if (!self.hasCommentIn(span.start, span.end)) return false;
        try self.put(out, span.slice(self.source));
        self.skipCommentsBefore(span.end);
        return true;
    }

    /// `keptForComment` for a definition, whose span has its `export`.
    fn definitionKeptForComment(self: *Writer, span: Span, body_end: usize, out: *Text) Error!bool {
        if (!self.hasCommentIn(span.start, body_end)) return false;
        // A statement ending at an inline comment includes the authored
        // horizontal margin before it. trailingComment owns that margin and
        // writes exactly one space, including after a kept declaration.
        const text = std.mem.trimEnd(u8, span.slice(self.source), " \t\r\n");
        try self.put(out, if (std.mem.startsWith(u8, text, "export")) std.mem.trimStart(u8, text["export".len..], " \t\r\n") else text);
        self.skipCommentsBefore(span.end);
        return true;
    }

    // Statements

    /// The statement whose kind decides the layout: in a desugared print, the
    /// one written in place of sugar.
    fn laidOut(self: *Writer, stmt: *const Stmt) Error!*const Stmt {
        if (!self.options.desugar or !isSugar(stmt)) return stmt;
        const entry = try self.expansions.getOrPut(self.arena, stmt);
        if (!entry.found_existing) entry.value_ptr.* = try (Expander{ .arena = self.arena }).expand(stmt);
        return self.laidOut(entry.value_ptr.*);
    }

    /// Whether a desugared print must write this text itself, because its
    /// source holds sugar.
    fn holdsSugar(self: *const Writer, span: Span) bool {
        if (self.options.desugar) for (self.sugars) |sugar| if (sugar.start >= span.start and sugar.end <= span.end) return true;
        return false;
    }

    fn writeProgram(self: *Writer, statements: []const *Stmt, out: *Text) Error!void {
        var previous: ?*const Stmt = null;
        for (statements) |statement| {
            const stmt = try self.laidOut(statement);
            if (previous) |before| {
                try self.put(out, "\n");
                if (needsBlank(before) or needsBlank(stmt) or self.blankBefore(before.span, stmt.span.start)) try self.put(out, "\n");
            }
            self.after_expression = previous != null and grouping.mayContinue(previous.?);
            try self.writeStmt(statement, 0, out);
            previous = stmt;
        }
        if (out.items.len != 0) try self.put(out, "\n");
        if (self.next_comment < self.comments.len) {
            if (previous) |before| if (self.blankBefore(before.span, self.source.len)) try self.put(out, "\n");
            try self.closingComments(self.source.len, 0, out);
        }
    }

    fn writeStmt(self: *Writer, stmt: *const Stmt, indent: usize, out: *Text) Error!void {
        if (self.speculation == 0) self.renderings.clearRetainingCapacity();
        try self.remembered(.{ .stmt = .{ stmt, indent } }, stmt.span, out);
    }

    fn writeStmtNow(self: *Writer, stmt: *const Stmt, indent: usize, out: *Text) Error!void {
        const skip = try self.commentsBefore(stmt.span.start, indent, out);
        try self.indentBy(indent, out);
        if (skip and !self.holdsSugar(stmt.span)) {
            try self.put(out, std.mem.trim(u8, stmt.span.slice(self.source), "\r\n"));
            if (self.takeTrailing(stmt.span.end)) |comment| try self.put(out, self.source[stmt.span.end..comment.end]);
            return;
        }
        try self.writeStmtBody(stmt, indent, out);
        try self.trailingComment(stmt.span.end, out);
    }

    /// Writes a statement without the comments around it.
    fn writeStmtBody(self: *Writer, stmt: *const Stmt, indent: usize, out: *Text) Error!void {
        if (self.options.desugar and isSugar(stmt)) return self.writeStmtBody(try self.laidOut(stmt), indent, out);
        switch (stmt.kind) {
            .use => |use| {
                try self.put(out, "use ");
                try self.names(use.path, ".", out);
                if (use.alias) |alias| try self.print(out, " as {s}", .{alias});
            },
            .@"export" => |inner| {
                try self.put(out, "export ");
                try self.writeStmtBody(inner, indent, out);
            },
            .type_def => |def| try self.writeTypeDef(def, stmt.span, indent, out),
            .error_def => |def| try self.writeErrorDef(def, stmt.span, indent, out),
            .binding => |binding| {
                try self.print(out, "{s} ", .{@tagName(binding.word)});
                try self.writeTarget(binding.target, out);
                try self.writeAnnotation(binding.ty, out);
                try self.put(out, " = ");
                try self.writeValue(binding.value, true, out);
            },
            .assign => |assign| {
                try self.writeAssignTarget(assign.target, out);
                try self.print(out, " {s} ", .{assign.op});
                try self.writeValue(assign.value, true, out);
            },
            .function => |function| try self.writeFunction(function, stmt.span, indent, out),
            .signal_hook => |hook| {
                try self.print(out, "on {s}", .{hook.signal});
                if (hook.pre_cancel) |duration| try self.print(out, " --pre-cancel={s}", .{duration});
                try self.put(out, " ");
                try self.writeEffects(hook.effects, out);
                try self.put(out, " ");
                try self.writeBlock(hook.body, indent, out);
            },
            .@"return" => |value| {
                try self.put(out, "return");
                if (value) |written| {
                    try self.put(out, " ");
                    try self.writeValue(written, true, out);
                }
            },
            .yield_delegate => |value| {
                try self.put(out, "yield @");
                try self.writeExpr(value, .open(.end), out);
            },
            .exit => |status| {
                try self.put(out, "exit ");
                try self.writeBreakable(status, .leading(.initializer, .end), out);
            },
            .yield => |value| {
                try self.put(out, "yield ");
                try self.writeValue(value, true, out);
            },
            .@"defer" => |deferred| {
                try self.print(out, "{s} ", .{deferred.word});
                try self.writeValue(deferred.value, false, out);
            },
            .@"if" => |branch| try self.writeIf(branch.branches, branch.else_block, indent, out),
            .@"while" => |loop| {
                try self.put(out, "while ");
                try self.writeExpr(loop.condition, .open(.brace), out);
                try self.put(out, " ");
                try self.writeBlock(loop.block, indent, out);
            },
            .@"for" => |loop| {
                try self.put(out, "for ");
                try self.writeTarget(loop.target, out);
                try self.put(out, " in ");
                try self.writeExpr(loop.iter, .open(.brace), out);
                try self.put(out, " ");
                try self.writeBlock(loop.block, indent, out);
            },
            .loop => |block| {
                try self.put(out, "loop ");
                try self.writeBlock(block, indent, out);
            },
            .guarded => |guarded| {
                try self.writeGuardedAction(guarded.stmt, indent, out);
                try self.put(out, if (guarded.negate) " unless " else " when ");
                try self.writeExpr(guarded.condition, .open(.end), out);
            },
            .guard => |guard| {
                try self.put(out, "guard ");
                try self.writeExpr(guard.condition, .open(.word), out);
                try self.put(out, " else ");
                try self.writeBlock(guard.else_block, indent, out);
            },
            .fail => |fail| try self.writeFail(fail.failure, .end, out),
            .atomically => |atomically| {
                try self.put(out, "atomically replace ");
                try self.writeExpr(atomically.dest, .open(.word), out);
                try self.put(out, " as ");
                try self.writeTarget(atomically.name, out);
                try self.put(out, " ");
                try self.writeBlock(atomically.body, indent, out);
            },
            .for_index => |loop| {
                try self.put(out, "for ");
                try self.writeTarget(loop.index, out);
                try self.put(out, ", ");
                try self.writeTarget(loop.item, out);
                try self.put(out, " in ");
                try self.writeExpr(loop.source, .open(.brace), out);
                try self.put(out, " ");
                try self.writeBlock(loop.body, indent, out);
            },
            .wait_until => |wait| {
                try self.put(out, "wait until ");
                try self.writeExpr(wait.condition, .open(.word), out);
                try self.put(out, " within ");
                try self.writeExpr(wait.limit, .open(.word), out);
                switch (wait.pace) {
                    .default => {},
                    .every => |every| {
                        try self.put(out, " every ");
                        try self.writeExpr(every.interval, .open(.word), out);
                    },
                    .backoff => |backoff| {
                        try self.put(out, " backoff ");
                        try self.writeExpr(backoff.first, .open(.word), out);
                        try self.put(out, "..");
                        try self.writeExpr(backoff.cap, .open(.word), out);
                    },
                }
            },
            .guard_let => |guard| {
                try self.put(out, "guard let ");
                try self.writeTarget(guard.target, out);
                try self.writeAnnotation(guard.ty, out);
                try self.put(out, " = ");
                try self.writeValue(guard.value, true, out);
                try self.put(out, " else ");
                try self.writeBlock(guard.else_block, indent, out);
            },
            .assert => |assert| {
                try self.put(out, "assert ");
                try self.writeExpr(assert.condition, .open(if (assert.message != null) .close else .end), out);
                if (assert.message) |message| {
                    try self.put(out, ", ");
                    try self.writeExpr(message, .open(.end), out);
                }
            },
            .@"break" => |value| {
                try self.put(out, "break");
                if (value) |written| {
                    try self.put(out, " ");
                    try self.writeExpr(written, .open(.end), out);
                }
            },
            .@"continue" => try self.put(out, "continue"),
            .match => |match| try self.writeMatch(match.value, match.arms, stmt.span, indent, out),
            .command => |command| try self.writeCommand(command, out),
            .tail_name => |name| try self.put(out, name),
            .expr => |expr| {
                const context: Context = if (self.arm_statement)
                    .leading(.arm_statement, .end)
                else
                    .leading(.{ .statement = .{ .after_expression = self.after_expression } }, .end);
                self.after_expression = false;
                self.arm_statement = false;
                try self.writeExpr(expr, context, out);
            },
        }
    }

    fn names(self: *Writer, parts: []const []const u8, separator: []const u8, out: *Text) Error!void {
        for (parts, 0..) |part, index| {
            if (index != 0) try self.put(out, separator);
            try self.put(out, part);
        }
    }

    /// The value of a binding, `return` and the like; `breakable` where it may
    /// go over several lines.
    fn writeValue(self: *Writer, value: syntax.Value, breakable: bool, out: *Text) Error!void {
        switch (value) {
            .run => |run| try self.writeRun(run, out),
            .expr => |expr| if (breakable)
                try self.writeBreakable(expr, .leading(.initializer, .end), out)
            else
                try self.writeExpr(expr, .leading(.initializer, .end), out),
        }
    }

    fn writeFail(self: *Writer, failure: *const Expr, follow: grouping.Follow.FollowToken, out: *Text) Error!void {
        try self.put(out, "fail ");
        try self.writeBreakable(failure, .leading(.initializer, follow), out);
    }

    fn writeGuardedAction(self: *Writer, stmt: *const Stmt, indent: usize, out: *Text) Error!void {
        const word: []const u8, const value: syntax.Value = switch (stmt.kind) {
            .fail => |fail| return self.writeFail(fail.failure, .word, out),
            .@"return" => |value| .{ "return ", value orelse return self.writeStmtBody(stmt, indent, out) },
            .yield_delegate => |value| .{ "yield @", .{ .expr = value } },
            .exit => |status| .{ "exit ", .{ .expr = status } },
            .yield => |value| .{ "yield ", value },
            .@"break" => |value| .{ "break ", .{ .expr = value orelse return self.writeStmtBody(stmt, indent, out) } },
            else => return self.writeStmtBody(stmt, indent, out),
        };
        try self.put(out, word);
        switch (value) {
            // Without parentheses the command would take the guard for words.
            .run => |run| {
                try self.put(out, "(");
                try self.writeRun(run, out);
                try self.put(out, ")");
            },
            .expr => |expr| try self.writeBreakable(expr, .leading(.initializer, .word), out),
        }
    }

    // Definitions

    fn writeTypeDef(self: *Writer, def: *const syntax.TypeDef, span: Span, indent: usize, out: *Text) Error!void {
        // A declaration whose written record fields, module entries or
        // callable type contain comments keeps that whole authored header.
        // Reformatting a field/parameter under renderInline would discard
        // its exact attachment. Semantic validation and idempotence remain
        // in xsht_format; never skip a desugared expansion.
        if (!self.holdsSugar(span) and try self.definitionKeptForComment(span, span.end, out)) return;
        if (def.nominal) try self.put(out, "nominal ");
        try self.print(out, "{s} {s}", .{ if (def.body == .variants) "enum" else "type", def.name });
        if (def.params.len != 0) {
            try self.put(out, "[");
            try self.names(def.params, ", ", out);
            try self.put(out, "]");
        }
        switch (def.body) {
            .alias => |ty| {
                try self.put(out, " = ");
                try self.writeType(ty, out);
                if (def.range) |range| try self.print(out, " range {s}", .{range});
            },
            .record => |fields| {
                try self.put(out, " = ");
                try self.writeSchema(fields, out);
            },
            .module => |module| {
                try self.put(out, if (module.exact) " = exact " else " = ");
                try self.writeModuleContract(module.entries, out);
            },
            .variants => |variants| {
                const wired = for (variants) |variant| {
                    if (variant.wire != null) break true;
                } else false;
                if (wired) try self.put(out, ": Str");
                const parts = try self.arena.alloc([]const u8, variants.len);
                var total: usize = 0;
                for (variants, parts) |variant, *part| {
                    var text: Text = .empty;
                    try self.put(&text, variant.name);
                    if (variant.fields.len != 0) {
                        try self.put(&text, "(");
                        for (variant.fields, 0..) |field, index| {
                            if (index != 0) try self.put(&text, ", ");
                            try self.writeType(field, &text);
                        }
                        try self.put(&text, ")");
                    }
                    if (variant.wire) |value| {
                        try self.put(&text, " = ");
                        try self.writeBreakable(value, .open(.close), &text);
                    }
                    part.* = text.items;
                    total += text.items.len + 3;
                }
                const broken = variants.len >= 5 or (variants.len >= 3 and
                    (total > 60 or self.hasBreak(variants[0].span.start, variants[variants.len - 1].span.end)));
                if (broken) {
                    try self.put(out, " {\n");
                    for (parts) |part| {
                        try out.appendNTimes(self.arena, ' ', indent + 4);
                        try self.print(out, "{s},\n", .{part});
                    }
                    try out.appendNTimes(self.arena, ' ', indent);
                    try self.put(out, "}");
                } else {
                    try self.put(out, " { ");
                    try self.names(parts, ", ", out);
                    try self.put(out, " }");
                }
            },
        }
    }

    /// An error family stands on one line where it fits, and otherwise with
    /// one variant on each line.
    fn writeErrorDef(self: *Writer, def: *const syntax.ErrorDef, span: Span, indent: usize, out: *Text) Error!void {
        const variants = def.variants;
        if (!self.holdsSugar(span) and try self.definitionKeptForComment(span, variants[variants.len - 1].span.end, out)) return;
        const parts = try self.arena.alloc([]const u8, variants.len);
        for (variants, parts) |variant, *part| {
            var text: Text = .empty;
            try self.put(&text, variant.name);
            if (variant.fields.len != 0) {
                try self.put(&text, "(");
                for (variant.fields, 0..) |field, index| {
                    try self.print(&text, "{s}{s}: ", .{ if (index != 0) ", " else "", field.name });
                    try self.writeType(field.ty, &text);
                }
                try self.put(&text, ")");
            }
            if (variant.facets.len != 0) {
                try self.put(&text, " : ");
                try self.names(variant.facets, ", ", &text);
            }
            part.* = text.items;
        }
        try self.print(out, "error {s}", .{def.name});
        const joined = try std.mem.concat(self.arena, u8, &.{ " = ", try std.mem.join(self.arena, " | ", parts) });
        if (self.fits(out, joined, 0)) return self.put(out, joined);
        try self.put(out, " =");
        for (parts, 1..) |part, count| {
            try self.breakLine(indent + 1, out);
            try self.put(out, part);
            if (count != parts.len) try self.put(out, " |");
        }
    }

    fn writeFunction(self: *Writer, function: *const syntax.Function, span: Span, indent: usize, out: *Text) Error!void {
        const header: Span = .{ .start = span.start, .end = function.body.span.start };
        if (!self.holdsSugar(header) and try self.definitionKeptForComment(header, header.end, out)) {
            // Keep the authored signature (including comments beside a
            // parameter and nested callable types), but lay out the body
            // normally. Its own comments stay with its statements.
            try self.put(out, " ");
            try self.writeBlock(function.body, indent, out);
            return;
        }
        if (function.word == .@"test") {
            try self.print(out, "test {s}", .{function.name});
            if (function.effects) |effects| {
                try self.put(out, " ");
                try self.writeEffects(effects, out);
            }
        } else {
            const signature = try self.renderInline(function, struct {
                fn write(writer: *Writer, def: *const syntax.Function, text: *Text) Error!void {
                    try writer.writeSignature(def, null, text);
                }
            }.write);
            if (function.params.len == 0 or self.fits(out, signature, 2)) {
                try self.put(out, signature);
            } else try self.writeSignature(function, indent, out);
            if (function.metadata) |metadata| {
                try self.put(out, " with ");
                try self.writeBreakable(metadata, .open(.close), out);
            }
        }
        try self.put(out, " ");
        try self.writeBlock(function.body, indent, out);
    }

    /// The signature on one line, or with `broken` each parameter on its line.
    fn writeSignature(self: *Writer, function: *const syntax.Function, broken: ?usize, out: *Text) Error!void {
        try self.print(out, "{s} {s}", .{ @tagName(function.word), function.name });
        if (broken) |indent| {
            try self.put(out, "(\n");
            for (function.params) |param| {
                try self.indentBy(indent + 1, out);
                try self.writeParam(param, out);
                try self.put(out, ",\n");
            }
            try self.indentBy(indent, out);
            try self.put(out, ")");
        } else try self.writeParams(function.params, out);
        if (function.effects) |effects| {
            try self.put(out, " ");
            try self.writeEffects(effects, out);
        }
        if (function.returns) |ty| {
            try self.put(out, " -> ");
            try self.writeType(ty, out);
        }
    }

    fn writeParam(self: *Writer, param: syntax.Param, out: *Text) Error!void {
        if (param.rest) try self.put(out, "...");
        try self.put(out, param.name);
        try self.writeAnnotation(param.annotation, out);
        if (param.default) |default| {
            try self.put(out, " = ");
            try self.writeExpr(default, .open(.close), out);
        }
    }

    fn writeParams(self: *Writer, params: []const syntax.Param, out: *Text) Error!void {
        try self.put(out, "(");
        for (params, 0..) |param, index| {
            if (index != 0) try self.put(out, ", ");
            try self.writeParam(param, out);
        }
        try self.put(out, ")");
    }

    fn writeEffects(self: *Writer, effects: []const ast.Effect, out: *Text) Error!void {
        try self.put(out, "[");
        var separator: []const u8 = "";
        for ([_]ast.Effect{ .fs, .net, .process, .env, .time, .@"error", .io }) |effect| {
            if (std.mem.indexOfScalar(ast.Effect, effects, effect) == null) continue;
            try self.print(out, "{s}{s}", .{ separator, @tagName(effect) });
            separator = ", ";
        }
        try self.put(out, "]");
    }

    // Branches

    fn writeIf(self: *Writer, branches: []const syntax.Branch, else_block: ?*Block, indent: usize, out: *Text) Error!void {
        const last = else_block orelse branches[branches.len - 1].block;
        // Every branch stays on one line, or every branch breaks.
        const flat = for (branches) |branch| {
            if (self.flatStatement(branch.block, false) == null) break false;
        } else else_block == null or self.flatStatement(else_block.?, false) != null;
        const Args = struct { branches: []const syntax.Branch, else_block: ?*Block, broken: ?usize };
        const write = struct {
            fn write(writer: *Writer, args: Args, line: *Text) Error!void {
                for (args.branches, 0..) |branch, index| {
                    try writer.put(line, if (index == 0) "if " else " else if ");
                    try writer.writeExpr(branch.condition, .open(.brace), line);
                    try writer.put(line, " ");
                    try writer.writeBranchBlock(branch.block, args.broken, line);
                }
                if (args.else_block) |block| {
                    try writer.put(line, " else ");
                    try writer.writeBranchBlock(block, args.broken, line);
                }
            }
        }.write;
        if (flat and !self.hasCommentIn(branches[0].condition.span.start, last.span.end) and
            try self.tryOnLine(out, Args{ .branches = branches, .else_block = else_block, .broken = null }, write)) return;
        try write(self, .{ .branches = branches, .else_block = else_block, .broken = indent }, out);
    }

    fn writeBranchBlock(self: *Writer, block: *const Block, broken: ?usize, out: *Text) Error!void {
        if (broken) |indent| try self.writeBrokenBlock(block, indent, false, out) else try self.writeFlatBlock(block, out);
    }

    fn writeMatch(self: *Writer, value: *const Expr, arms: []const syntax.Arm, span: Span, indent: usize, out: *Text) Error!void {
        try self.put(out, "match ");
        try self.writeExpr(value, .open(.brace), out);
        try self.put(out, " {");
        if (arms.len == 0) return self.put(out, "}");
        for (arms) |arm| {
            try self.put(out, "\n");
            _ = try self.commentsBefore(arm.pattern.span.start, indent + 1, out);
            try self.indentBy(indent + 1, out);
            try self.writeArmHead(arm.pattern, arm.is_else, arm.guard, out);
            if (!try self.tryUnbracedArm(arm.block, indent + 1, out)) try self.writeBlock(arm.block, indent + 1, out);
        }
        try self.put(out, "\n");
        try self.closingComments(self.textEnd(span) - 1, indent + 1, out);
        try self.indentBy(indent, out);
        try self.put(out, "}");
    }

    /// An arm's pattern as its author spelled it, up to `=> `.
    fn writeArmHead(self: *Writer, pattern: *const Pattern, is_else: bool, guard: ?*const Expr, out: *Text) Error!void {
        if (is_else) try self.put(out, "else") else try self.writePattern(pattern, out);
        if (guard) |condition| {
            try self.put(out, " if ");
            try self.writeExpr(condition, .open(.close), out);
        }
        try self.put(out, " => ");
    }

    fn tryUnbracedArm(self: *Writer, block: *const Block, indent: usize, out: *Text) Error!bool {
        if (block.statements.len != 1 or block.params.len != 0) return false;
        const statement = block.statements[0];
        if (self.armBracesHoldCommentLine(block, statement)) return false;
        const stmt = try self.laidOut(statement);
        const write = struct {
            fn write(writer: *Writer, args: struct { *const Stmt, *const Stmt, usize }, line: *Text) Error!void {
                writer.arm_statement = args[1].kind == .expr;
                try writer.writeStmtBody(args[0], args[2], line);
                writer.arm_statement = false;
            }
        }.write;
        const args = .{ @as(*const Stmt, statement), stmt, indent };
        // Control flow goes without braces only when it stays on the line.
        if (isControlFlow(stmt)) {
            if (self.hasCommentIn(stmt.span.start, self.textEnd(stmt.span)) or !try self.tryOnLine(out, args, write)) return false;
        } else {
            if (stmt.kind == .function and stmt.kind.function.word != .cli) return false;
            try write(self, args, out);
        }
        try self.trailingComment(stmt.span.end, out);
        return true;
    }

    /// Whether the braces of an arm hold a comment on a line of its own beside
    /// the one statement, which would leave the arm without them.
    fn armBracesHoldCommentLine(self: *const Writer, block: *const Block, only: *const Stmt) bool {
        if (self.hasCommentIn(block.span.start, only.span.start)) return true;
        const end = self.textEnd(only.span);
        for (self.comments[self.next_comment..]) |comment| {
            if (comment.start >= end and comment.start < block.span.end and self.hasBreak(end, comment.start)) return true;
        }
        return false;
    }

    // Patterns and targets

    fn writePattern(self: *Writer, pattern: *const Pattern, out: *Text) Error!void {
        if (try self.keptForComment(pattern.span, out)) return;
        switch (pattern.kind) {
            .group => |inner| {
                try self.put(out, "(");
                try self.writePattern(inner, out);
                try self.put(out, ")");
            },
            .alias => |alias| {
                const grouped = alias.pattern.kind == .alternation;
                if (grouped) try self.put(out, "(");
                try self.writePattern(alias.pattern, out);
                if (grouped) try self.put(out, ")");
                try self.print(out, " as {s}", .{alias.name});
            },
            .wildcard => try self.put(out, "_"),
            .name => |name| try self.put(out, name),
            .type => |typed| {
                try self.print(out, "{s} is ", .{typed.binding orelse "_"});
                try self.writeType(typed.ty, out);
            },
            .literal => |expr| try self.writeExpr(expr, .open(.close), out),
            .list => |list| {
                try self.put(out, "[");
                try self.writePatterns(list.elements, ", ", out);
                if (list.rest) |rest| {
                    try self.put(out, if (list.elements.len != 0) ", .." else "..");
                    if (rest.kind != .wildcard) try self.writePattern(rest, out);
                }
                try self.put(out, "]");
            },
            .record => |record| {
                try self.put(out, "{");
                try self.writePatternFields(record.fields, record.rest, out);
                try self.put(out, "}");
            },
            .alternation => |patterns| try self.writePatterns(patterns, " | ", out),
            .tuple => |patterns| try self.writePatterns(patterns, ", ", out),
            .constructor => |constructor| {
                try self.print(out, "{s}(", .{constructor.name});
                if (constructor.arg) |arg| try self.writePattern(arg, out);
                try self.put(out, ")");
            },
            .variant => |variant| {
                try self.print(out, "{s}.{s}", .{ variant.family, variant.variant });
                // The braces and the `..` mean nothing here, so they stay as
                // the author wrote them.
                const text = trimEnd(pattern.span.slice(self.source));
                if (variant.fields.len == 0 and !std.mem.endsWith(u8, text, "}")) return;
                const rest = std.mem.endsWith(u8, text, "}") and std.mem.endsWith(u8, trimEnd(text[0 .. text.len - 1]), "..");
                try self.put(out, " {");
                try self.writePatternFields(variant.fields, rest, out);
                try self.put(out, "}");
            },
            .facet => |name| try self.print(out, "is {s}", .{name}),
            .text => try self.put(out, pattern.span.slice(self.source)),
        }
    }

    fn writePatterns(self: *Writer, patterns: []const *Pattern, separator: []const u8, out: *Text) Error!void {
        for (patterns, 0..) |pattern, index| {
            if (index != 0) try self.put(out, separator);
            try self.writePattern(pattern, out);
        }
    }

    fn writePatternFields(self: *Writer, fields: []const syntax.PatternField, rest: bool, out: *Text) Error!void {
        for (fields, 0..) |field, index| {
            if (index != 0) try self.put(out, ", ");
            try self.put(out, field.name);
            const shorthand = field.pattern.kind == .name and std.mem.eql(u8, field.pattern.kind.name, field.name) and
                !contains(field.span.slice(self.source), ':');
            if (shorthand) continue;
            try self.put(out, ": ");
            try self.writePattern(field.pattern, out);
        }
        if (rest) try self.put(out, if (fields.len != 0) ", .." else "..");
    }

    fn writeTarget(self: *Writer, target: *const syntax.Target, out: *Text) Error!void {
        if (try self.keptForComment(target.span, out)) return;
        switch (target.kind) {
            .name => |name| try self.put(out, self.nameText(name)),
            .record => |record| {
                try self.put(out, "{");
                for (record.fields, 0..) |field, index| {
                    if (index != 0) try self.put(out, ", ");
                    try self.put(out, field.name);
                    if (field.target.kind == .name and std.mem.eql(u8, field.target.kind.name, field.name)) continue;
                    try self.put(out, ": ");
                    try self.writeTarget(field.target, out);
                }
                if (record.rest) try self.put(out, if (record.fields.len != 0) ", .." else "..");
                try self.put(out, "}");
            },
        }
    }

    fn writeAssignTarget(self: *Writer, target: *const syntax.AssignTarget, out: *Text) Error!void {
        switch (target.*) {
            .name => |name| try self.put(out, self.nameText(name)),
            .env => |name| try self.print(out, "e\"{s}\"", .{name}),
            .field => |field| {
                try self.writeAssignTarget(field.base, out);
                try self.print(out, ".{s}", .{field.name});
            },
            .index => |index| {
                try self.writeAssignTarget(index.base, out);
                try self.put(out, "[");
                try self.writeExpr(index.index, .open(.close), out);
                try self.put(out, "]");
            },
        }
    }

    // Blocks

    fn writeBlock(self: *Writer, block: *const Block, indent: usize, out: *Text) Error!void {
        try self.writeBlockAs(block, indent, false, out);
    }

    /// `value`: the block is an expression, where a name alone needs
    /// parentheses.
    fn writeBlockAs(self: *Writer, block: *const Block, indent: usize, value: bool, out: *Text) Error!void {
        if (self.flatStatement(block, value) != null and try self.tryOnLine(out, block, writeFlatBlock)) return;
        try self.writeBrokenBlock(block, indent, value, out);
    }

    /// The one statement of a block that the author wrote on one line with no
    /// comment in it, which may stay on one line.
    fn flatStatement(self: *const Writer, block: *const Block, value: bool) ?*const Stmt {
        if (block.statements.len != 1) return null;
        const stmt = block.statements[0];
        if (value and block.params.len == 0 and stmt.kind == .tail_name) return null;
        const one_line = !self.hasBreak(block.span.start, block.span.end) and !self.hasCommentIn(block.span.start, block.span.end);
        return if (one_line) stmt else null;
    }

    fn writeBlockParams(self: *Writer, block: *const Block, out: *Text) Error!void {
        if (block.params.len == 0 or block.binder) return;
        try self.put(out, " |");
        try self.names(block.params, ", ", out);
        try self.put(out, "|");
    }

    fn writeFlatBlock(self: *Writer, block: *const Block, out: *Text) Error!void {
        try self.put(out, "{");
        try self.writeBlockParams(block, out);
        try self.put(out, " ");
        self.after_expression = false;
        try self.writeStmt(block.statements[0], 0, out);
        try self.put(out, " }");
    }

    fn writeBrokenBlock(self: *Writer, block: *const Block, indent: usize, value: bool, out: *Text) Error!void {
        const close = block.span.end -| 1;
        try self.put(out, "{");
        try self.writeBlockParams(block, out);
        if (block.statements.len == 0 and !self.hasCommentBefore(close)) {
            return self.put(out, if (block.params.len != 0 and !block.binder) " }" else "}");
        }
        try self.put(out, "\n");
        var previous: ?*const Stmt = null;
        var after_control_flow = false;
        for (block.statements, 0..) |statement, index| {
            const stmt = try self.laidOut(statement);
            if (previous) |before| {
                try self.put(out, "\n");
                if (after_control_flow or self.blankBefore(before.span, stmt.span.start)) try self.put(out, "\n");
            }
            const start = out.items.len;
            self.after_expression = previous != null and grouping.mayContinue(previous.?);
            if (stmt.kind == .tail_name and value and index == 0 and block.params.len == 0) {
                _ = try self.commentsBefore(stmt.span.start, indent + 1, out);
                try self.indentBy(indent + 1, out);
                try self.print(out, "({s})", .{stmt.kind.tail_name});
                if (self.takeTrailing(stmt.span.end)) |comment| try self.put(out, self.source[stmt.span.end..comment.end]);
            } else try self.writeStmt(statement, indent + 1, out);
            previous = stmt;
            // A `guard` belongs to what follows it.
            after_control_flow = (isControlFlow(stmt) or stmt.kind == .loop) and stmt.kind != .guard and contains(out.items[start..], '\n');
        }
        if (self.hasCommentBefore(close)) {
            if (previous) |before| {
                try self.put(out, "\n");
                if (self.blankBefore(before.span, close)) try self.put(out, "\n");
            }
            try self.closingComments(close, indent + 1, out);
        } else try self.put(out, "\n");
        try self.indentBy(indent, out);
        try self.put(out, "}");
    }

    // Commands

    /// A part of a command after its first word: what a `\` at the end of a
    /// line may stand before.
    const Part = union(enum) {
        option: syntax.Run.Option,
        env: syntax.Run.Assignment,
        word: syntax.Word,
        redirection: syntax.Run.Redirection,
    };

    fn writeCommand(self: *Writer, command: *const syntax.Command, out: *Text) Error!void {
        const indent = lineIndent(out) + 1;
        switch (command.kind) {
            .call => |call| {
                try self.put(out, call.name);
                const parts = try self.arena.alloc(Part, call.args.len);
                for (call.args, parts) |arg, *part| part.* = .{ .word = arg };
                try self.writeParts(parts, true, indent, if (command.propagated) 2 else 0, out);
            },
            .run => |run| try self.writeRun(run, out),
        }
        if (command.propagated) try self.put(out, " ?");
    }

    fn writeRun(self: *Writer, run: *const syntax.Run, out: *Text) Error!void {
        if (run.captured) try self.put(out, "try ");
        const indent = lineIndent(out);
        for (run.segments, 0..) |segment, index| {
            const tail: usize = if (index + 1 < run.segments.len or run.propagated) 2 else 0;
            if (segment.grouped) try self.writeGroupedSegment(segment, index != 0, indent, out) else try self.writeSegment(segment, index != 0, indent, tail, out);
        }
        if (run.propagated) try self.put(out, " ?");
    }

    fn writeGroupedSegment(self: *Writer, segment: syntax.Run.Segment, piped: bool, indent: usize, out: *Text) Error!void {
        try self.print(out, "{s}{s} ", .{ if (piped) " | " else "", segment.head });
        for (segment.options) |option| {
            try self.writePart(.{ .option = option }, out);
            try self.put(out, " ");
        }
        for (segment.env) |assignment| {
            try self.writePart(.{ .env = assignment }, out);
            try self.put(out, " ");
        }
        try self.put(out, "(");
        try self.breakLine(indent + 1, out);
        try self.writeWord(segment.target, out);
        for (segment.tail) |operand| {
            try self.breakLine(indent + 1, out);
            try self.writePart(tailPart(operand), out);
        }
        try self.breakLine(indent, out);
        try self.put(out, ")");
    }

    fn tailPart(operand: syntax.Run.Operand) Part {
        return switch (operand) {
            .word => |word| .{ .word = word },
            .redirection => |redirection| .{ .redirection = redirection },
        };
    }

    /// `tail` is the width of what follows the segment on its line.
    fn writeSegment(self: *Writer, segment: syntax.Run.Segment, piped: bool, indent: usize, tail: usize, out: *Text) Error!void {
        var parts: std.ArrayList(Part) = .empty;
        for (segment.options) |option| try parts.append(self.arena, .{ .option = option });
        for (segment.env) |assignment| try parts.append(self.arena, .{ .env = assignment });
        try parts.append(self.arena, .{ .word = segment.target });
        for (segment.tail) |operand| try parts.append(self.arena, tailPart(operand));
        // No line break parts `run` and what follows it.
        const first = parts.items[0];
        if (piped) {
            const before = std.mem.trimEnd(u8, self.source[0..segment.span.start], " \t");
            const begins_line = std.mem.endsWith(u8, before, "|") and followsContinuation(before[0 .. before.len - 1]);
            const head = try std.mem.concat(self.arena, u8, &.{ "| ", segment.head, " " });
            try self.writeContinued(head, first, begins_line, indent + 1, if (parts.items.len == 1) tail else 2, out);
        } else {
            try self.print(out, "{s} ", .{segment.head});
            try self.writePart(first, out);
        }
        try self.writeParts(parts.items[1..], false, indent + 1, tail, out);
    }

    /// Writes the parts of a command. A part goes on the current line, or on a
    /// line of its own after ` \` where the author began a line with it or it
    /// does not fit.
    fn writeParts(self: *Writer, parts: []const Part, on_first_line: bool, indent: usize, tail: usize, out: *Text) Error!void {
        for (parts, 0..) |part, index| {
            if (index == 0 and on_first_line) {
                try self.put(out, " ");
                try self.writePart(part, out);
                continue;
            }
            try self.writeContinued("", part, self.beginsLine(part), indent, if (index + 1 == parts.len) tail else 2, out);
        }
    }

    fn writeContinued(self: *Writer, head: []const u8, part: Part, begins_line: bool, indent: usize, tail: usize, out: *Text) Error!void {
        if (!begins_line) {
            const start = out.items.len;
            const next_comment = self.next_comment;
            const before = width(currentLine(out));
            try self.print(out, " {s}", .{head});
            try self.writePart(part, out);
            var lines = std.mem.splitScalar(u8, out.items[start + 1 ..], '\n');
            const part_width = width(lines.first());
            // A part too wide for a line of its own stays where it was.
            if (self.inline_only or before + 1 + part_width + tail <= self.options.width or
                indent * 2 + part_width + tail > self.options.width) return;
            out.items.len = start;
            self.next_comment = next_comment;
        }
        try self.put(out, " \\");
        try self.breakLine(indent, out);
        try self.put(out, head);
        try self.writePart(part, out);
    }

    fn writePart(self: *Writer, part: Part, out: *Text) Error!void {
        switch (part) {
            .option => |option| {
                try self.print(out, "--{s}=", .{option.name});
                try self.writeExpr(option.value, .open(.close), out);
            },
            .env => |assignment| {
                try self.print(out, "{s}=", .{assignment.name});
                try self.writeWord(assignment.value, out);
            },
            .word => |word| try self.writeWord(word, out),
            .redirection => |redirection| {
                try self.print(out, "{s} ", .{redirection.operator});
                const target = redirection.target;
                if (target.kind == .typed and target.kind.typed.kind == .bytes) {
                    try self.writeExpr(target.kind.typed, .open(.close), out);
                } else try self.writeWord(target, out);
            },
        }
    }

    /// Whether the author began a line with `part`, after one that ends in `\`.
    fn beginsLine(self: *const Writer, part: Part) bool {
        const start = switch (part) {
            .option => |option| start: {
                // The place of an option is that of its value.
                const value = self.source[0..option.value.span.start];
                if (!std.mem.endsWith(u8, value, "=")) return false;
                const name = std.mem.trimEnd(u8, value[0 .. value.len - 1], std.ascii.letters ++ "0123456789");
                if (!std.mem.endsWith(u8, name, "--")) return false;
                break :start name.len - 2;
            },
            .env => |assignment| assignment.span.start,
            .word => |word| word.span.start,
            .redirection => |redirection| redirection.span.start,
        };
        return followsContinuation(self.source[0..start]);
    }

    fn followsContinuation(before: []const u8) bool {
        const line = std.mem.trimEnd(u8, before, " \t");
        return std.mem.endsWith(u8, line, "\\\n") or std.mem.endsWith(u8, line, "\\\r\n");
    }

    fn writeWord(self: *Writer, word: syntax.Word, out: *Text) Error!void {
        switch (word.kind) {
            .parts => |parts| {
                const bare = for (parts) |part| {
                    if (part == .bare) break true;
                } else false;
                // One string with values in it stays one string.
                const one_string = parts.len > 1 and !bare and isOneString(word.span.slice(self.source));
                if (one_string) try self.put(out, "\"");
                for (parts) |part| switch (part) {
                    .bare => |text| try self.put(out, text),
                    .quoted => |text| {
                        if (!one_string) try self.put(out, "\"");
                        try self.putEscaped(text, .{ .command = true }, out);
                        if (!one_string) try self.put(out, "\"");
                    },
                    .shorthand => |expr| {
                        if (one_string) try self.escapeTrailingDollar(out);
                        try self.put(out, "$");
                        try self.writeExpr(expr, .open(.close), out);
                    },
                    .interpolation => |expr| {
                        if (one_string) try self.escapeTrailingDollar(out);
                        try self.put(out, "${");
                        try self.writeExpr(expr, .open(.end), out);
                        try self.put(out, "}");
                    },
                };
                if (one_string) try self.put(out, "\"");
            },
            .splice_name => |name| try self.print(out, "@{s}", .{name}),
            .splice_expr => |expr| {
                const grouped = expr.kind != .glob_str;
                try self.put(out, if (grouped) "@(" else "@");
                try self.writeExpr(expr, .open(.close), out);
                if (grouped) try self.put(out, ")");
            },
            .typed => |expr| {
                const grouped = !canBeWord(expr);
                if (grouped) try self.put(out, "(");
                try self.writeExpr(expr, .open(.close), out);
                if (grouped) try self.put(out, ")");
            },
        }
    }

    /// Whether the command would read the expression as such without its
    /// parentheses: a string with a prefix, or a chain that calls or indexes.
    fn canBeWord(expr: *const Expr) bool {
        return switch (expr.kind) {
            .fmt_string, .path_fmt_string, .path_str, .glob_str, .env_string => true,
            .call, .index => isChain(expr),
            .field => |field| hasCallOrIndex(expr) and isChain(field.base),
            .null_safe_field => |field| hasCallOrIndex(expr) and isChain(field.base),
            else => false,
        };
    }

    fn isChain(expr: *const Expr) bool {
        return switch (expr.kind) {
            .ident, .str, .int, .float, .duration, .fmt_string, .path_fmt_string, .path_str, .glob_str, .env_string => true,
            .field => |field| isChain(field.base),
            .null_safe_field => |field| isChain(field.base),
            .call => |call| isChain(call.callee),
            .index => |index| isChain(index.base) and index.index.kind == .int,
            else => false,
        };
    }

    fn hasCallOrIndex(expr: *const Expr) bool {
        return switch (expr.kind) {
            .call, .index => true,
            .field => |field| hasCallOrIndex(field.base),
            .null_safe_field => |field| hasCallOrIndex(field.base),
            else => false,
        };
    }

    // Expressions

    fn writeExpr(self: *Writer, expr: *const Expr, context: Context, out: *Text) Error!void {
        try self.remembered(.{ .expr = .{ expr, context } }, expr.span, out);
    }

    fn writeExprNow(self: *Writer, expr: *const Expr, context: Context, out: *Text) Error!void {
        const parens = grouping.needsParens(self.source, expr, context);
        if (parens) try self.put(out, "(");
        try self.writeContents(expr, if (parens) .open(.rparen) else context, out);
        if (parens) try self.put(out, ")");
    }

    fn writeChild(self: *Writer, parent: *const Expr, context: Context, child: *const Expr, out: *Text) Error!void {
        try self.writeExpr(child, grouping.childContext(parent, context, child), out);
    }

    /// Writes an expression without the parentheses that its place asks for.
    fn writeContents(self: *Writer, expr: *const Expr, context: Context, out: *Text) Error!void {
        if (try self.exprKeptForComment(expr, out) or try self.writeCallChain(expr, context, out)) return;
        switch (expr.kind) {
            .null => try self.put(out, "null"),
            .bool => |value| try self.put(out, if (value) "true" else "false"),
            .int, .float, .duration, .regex, .ident => |text| try self.put(out, if (expr.kind == .ident) self.nameText(text) else text),
            .str => try self.writeStr(expr.span, out),
            .path_str, .glob_str => {
                try self.put(out, if (expr.kind == .path_str) "p\"" else "g\"");
                try self.putEscaped(try syntax.literalText(self.arena, self.source, expr.span.start), .{}, out);
                try self.put(out, "\"");
            },
            .fmt_string => |parts| try self.writeFmt("f", parts, expr.span, out),
            .path_fmt_string => |parts| try self.writeFmt("fp", parts, expr.span, out),
            .bytes => try self.writeBytes(try syntax.literalText(self.arena, self.source, expr.span.start), out),
            .item => try self.put(out, "."),
            .list => |items| try self.writeList(expr, items, out),
            .list_comp => |comp| {
                try self.put(out, "[");
                try self.writeChild(expr, context, comp.expr, out);
                try self.writeQualifiers(comp.qualifiers, null, out);
                try self.put(out, "]");
            },
            .map_comp => |comp| {
                try self.put(out, "{");
                try self.writeMapKey(comp.key, out);
                try self.writeChild(expr, context, comp.value, out);
                try self.writeQualifiers(comp.qualifiers, null, out);
                try self.put(out, "}");
            },
            .record => |fields| try self.writeRecord(expr, fields, out),
            .@"if" => try self.writeIfExpr(expr, out),
            .match => |match| {
                try self.put(out, "match ");
                try self.writeExpr(match.value, .open(.brace), out);
                try self.put(out, " {");
                for (match.arms, 1..) |arm, count| {
                    try self.put(out, if (count == 1) " " else ", ");
                    try self.writeArmHead(arm.pattern, arm.is_else, arm.guard, out);
                    try self.writeExpr(arm.value, .leading(.arm_body, if (count == match.arms.len) .end else .close), out);
                }
                try self.put(out, if (match.arms.len != 0) " }" else "}");
            },
            .pattern_condition => |condition| {
                try self.put(out, "let ");
                try self.writePattern(condition.pattern, out);
                try self.put(out, " = ");
                try self.writeChild(expr, context, condition.value, out);
            },
            .pattern_test => |tested| {
                try self.writeChild(expr, context, tested.value, out);
                try self.put(out, " is ");
                const pattern = tested.pattern;
                const named = pattern.kind == .type and (pattern.kind.type.ty.kind == .named or pattern.kind.type.ty.kind == .qualified);
                if (pattern.kind == .type and pattern.kind.type.binding == null and !named)
                    try self.writeType(pattern.kind.type.ty, out)
                else
                    try self.writePattern(pattern, out);
            },
            .unary => |unary| {
                try self.put(out, if (unary.op == .not) "! " else "-");
                const start = out.items.len;
                try self.writeChild(expr, context, unary.expr, out);
                const first = firstToken(out.items[start..]) orelse return;
                if (unary.op == .neg and !try self.staySeparate("-", try self.arena.dupe(u8, first.span().slice(out.items[start..])))) {
                    try out.insert(self.arena, start, ' ');
                }
            },
            .binary => |binary| {
                const indent = lineIndent(out) + 1;
                try self.writeChild(expr, context, binary.left, out);
                // A statement whose first line is a name alone would read as a
                // command.
                const command_like = if (context.lead) |lead| (lead == .statement or lead == .arm_statement) and isNamePath(binary.left) else false;
                const broken = !self.inline_only and binary.op.continuesLine() and
                    self.hasBreak(self.textEnd(binary.left.span), binary.right.span.start);
                if (broken and !command_like) try self.breakLine(indent, out) else try self.put(out, " ");
                try self.print(out, "{s} ", .{binary.op.text()});
                try self.writeChild(expr, context, binary.right, out);
            },
            .call => |call| {
                try self.writeChild(expr, context, call.callee, out);
                try self.writeArgs(call.args, self.argsAreMultiline(call.args, call.callee.span.end, expr.span.end), out);
            },
            .field => |field| {
                if (field.base.kind == .item) {
                    try self.put(out, ".");
                } else try self.writeReceiver(expr, context, field.base, ".", out);
                try self.put(out, field.name);
            },
            .null_safe_field => |field| {
                try self.writeReceiver(expr, context, field.base, "?.", out);
                try self.put(out, field.name);
            },
            .index => |index| {
                try self.writeReceiver(expr, context, index.base, if (index.guarded) "?[" else "[", out);
                try self.writeChild(expr, context, index.index, out);
                try self.put(out, "]");
            },
            .slice => |range| {
                try self.writeReceiver(expr, context, range.base, if (range.guarded) "?[" else "[", out);
                const start = out.items.len;
                if (range.start) |from| try self.writeChild(expr, context, from, out);
                try self.putJoined(out, start, "..");
                if (range.end) |to| try self.writeChild(expr, context, to, out);
                try self.put(out, "]");
            },
            .env_string => |name| try self.print(out, "e\"{s}\"", .{name}),
            .pipeline => |pipeline| try self.writePipeline(expr, context, pipeline.input, pipeline.stages, out),
            .structured => |pipeline| try self.writePipeline(expr, context, pipeline.input, pipeline.stages, out),
            .run => |run| try self.writeRun(run, out),
            .spawn_run => |run| {
                try self.put(out, "spawn ");
                try self.writeRun(run, out);
            },
            .spawn_command, .wait => |target| {
                try self.put(out, if (expr.kind == .wait) "wait " else "spawn ");
                try self.writeChild(expr, context, target, out);
            },
            .@"try" => |inner| {
                const start = out.items.len;
                const inner_context = grouping.childContext(expr, context, inner);
                try self.writeExpr(inner, inner_context, out);
                // The space ends the words of the command.
                const spaced = context.follow.token == .end and inner.kind == .spawn_run and !grouping.needsParens(self.source, inner, inner_context);
                if (spaced) try self.put(out, " ?") else try self.putJoined(out, start, "?");
            },
            .convert => |convert| {
                try self.writeChild(expr, context, convert.value, out);
                try self.put(out, " as ");
                try self.writeType(convert.target, out);
            },
            .json_schema => |schema| {
                try self.put(out, "json.schema(");
                try self.writeType(schema, out);
                try self.put(out, ")");
            },
            .codec_schema => |codec| {
                try self.print(out, "codec.{s}(", .{codec.name});
                try self.writeChild(expr, context, codec.format, out);
                try self.put(out, ", ");
                try self.writeChild(expr, context, codec.input, out);
                try self.put(out, ", ");
                try self.writeType(codec.schema, out);
                try self.put(out, ")");
            },
            .require => |require| {
                try self.writeReceiver(expr, context, require.value, ".", out);
                try self.print(out, "{s}(", .{require.method});
                if (require.schema) |schema| try self.writeType(schema, out);
                try self.put(out, ")");
            },
            .context_scope => |scope| {
                const indent = lineIndent(out);
                try self.put(out, switch (scope.kind) {
                    .cwd => "cd (",
                    .env => "env (",
                    .within => "within ",
                });
                try self.writeChild(expr, context, scope.input, out);
                try self.put(out, if (scope.kind == .within) " " else ") ");
                try self.writeBlock(scope.block, indent, out);
            },
            .tempdir_scope => |scope| {
                const indent = lineIndent(out);
                try self.print(out, "tempdir {s} ", .{scope.block.params[0]});
                if (scope.path) |path| {
                    try self.put(out, "at ");
                    try self.writeChild(expr, context, path, out);
                    try self.put(out, " ");
                }
                try self.writeBlock(scope.block, indent, out);
            },
            .error_context => |scope| {
                try self.put(out, "ctx ");
                try self.writeChild(expr, context, scope.message, out);
                try self.put(out, " ");
                try self.writeBlock(scope.block, lineIndent(out), out);
            },
            .capture, .collect => |block| {
                try self.put(out, if (expr.kind == .capture) "try " else "collect ");
                try self.writeBlock(block, lineIndent(out), out);
            },
            .loop => |block| {
                try self.put(out, "loop ");
                try self.writeBlock(block, 0, out);
            },
            .value_block => |block| {
                if (grouping.isUnitLiteral(self.source, expr)) return self.put(out, "()");
                const indent = lineIndent(out);
                if (block.without) |effects| {
                    try self.put(out, "without ");
                    for (effects, 0..) |effect, index| try self.print(out, "{s}{s}", .{ if (index != 0) ", " else "", @tagName(effect) });
                    try self.put(out, " ");
                }
                try self.writeBlockAs(block, indent, true, out);
            },
            .value_pipeline_call => |pipeline| {
                try self.writeChild(expr, context, pipeline.input, out);
                try self.put(out, " |> ");
                try self.writeChild(expr, context, pipeline.call, out);
            },
            .retry => |retry| {
                try self.put(out, "retry ");
                if (retry.backoff) {
                    for ([_][]const u8{ "backoff ", "..", " within " }, retry.delays) |before, delay| {
                        try self.put(out, before);
                        try self.writeExpr(delay, .open(.word), out);
                    }
                } else {
                    try self.put(out, "[");
                    for (retry.delays, 0..) |delay, index| {
                        if (index != 0) try self.put(out, ", ");
                        try self.writeBreakable(delay, .open(.close), out);
                    }
                    try self.put(out, "]");
                }
                if (retry.pattern) |pattern| {
                    try self.put(out, if (pattern.kind == .group) " on " else " on (");
                    try self.writePattern(pattern, out);
                    if (pattern.kind != .group) try self.put(out, ")");
                }
                try self.put(out, " ");
                try self.writeBlock(retry.block, lineIndent(out), out);
            },
            .resource_scope => |scope| try self.writeResourceScope(expr, context, scope.bindings, scope.block, out),
        }
    }

    /// Writes the base of a suffix that starts with `token`.
    fn writeReceiver(self: *Writer, parent: *const Expr, context: Context, base: *const Expr, token: []const u8, out: *Text) Error!void {
        const start = out.items.len;
        try self.writeChild(parent, context, base, out);
        try self.putJoined(out, start, token);
    }

    fn isNamePath(expr: *const Expr) bool {
        return switch (expr.kind) {
            .ident => true,
            .field => |field| isNamePath(field.base),
            else => false,
        };
    }

    /// Writes an expression with a comment in it as the author did, except a
    /// block, which places the comments among its statements.
    fn exprKeptForComment(self: *Writer, expr: *const Expr, out: *Text) Error!bool {
        if (!self.hasCommentIn(expr.span.start, expr.span.end) or expr.synthetic or self.holdsSugar(expr.span)) return false;
        return switch (expr.kind) {
            .value_block, .capture, .collect => false,
            else => self.keptForComment(expr.span, out),
        };
    }

    fn writeResourceScope(self: *Writer, expr: *const Expr, context: Context, bindings: []const syntax.Binding, block: *const Block, out: *Text) Error!void {
        const indent = lineIndent(out);
        const Args = struct { *const Expr, Context, []const syntax.Binding };
        const one_line = !self.hasBreak(expr.span.start, block.span.start) and !self.hasCommentIn(expr.span.start, block.span.start);
        const flat = one_line and try self.tryOnLine(out, Args{ expr, context, bindings }, struct {
            fn write(writer: *Writer, args: Args, line: *Text) Error!void {
                try writer.put(line, "with ");
                for (args[2], 0..) |binding, index| {
                    try writer.print(line, "{s}{s} = ", .{ if (index != 0) ", " else "", binding.name });
                    try writer.writeChild(args[0], args[1], binding.value, line);
                }
                try writer.put(line, " {");
            }
        }.write);
        if (flat) {
            out.items.len -= 1;
        } else {
            try self.put(out, "with\n");
            for (bindings, 1..) |binding, count| {
                try self.indentBy(indent + 1, out);
                try self.print(out, "{s} = ", .{binding.name});
                try self.writeChild(expr, context, binding.value, out);
                try self.put(out, if (count != bindings.len) ",\n" else "\n");
            }
            try self.indentBy(indent, out);
        }
        try self.writeBlock(block, indent, out);
    }

    /// Writes a conditional, match or comprehension over several lines when it
    /// does not fit, and any other expression as `writeExpr` does.
    fn writeBreakable(self: *Writer, expr: *const Expr, context: Context, out: *Text) Error!void {
        switch (expr.kind) {
            .@"if", .match, .list_comp, .map_comp => try self.remembered(.{ .breakable = .{ expr, context } }, expr.span, out),
            else => try self.writeExpr(expr, context, out),
        }
    }

    fn writeBreakableNow(self: *Writer, expr: *const Expr, context: Context, out: *Text) Error!void {
        const parens = grouping.needsParens(self.source, expr, context);
        const inner: Context = if (parens) .open(.rparen) else context;
        if (parens) try self.put(out, "(");
        const text = try self.renderInline(.{ expr, inner }, struct {
            fn write(writer: *Writer, args: struct { *const Expr, Context }, line: *Text) Error!void {
                try writer.writeContents(args[0], args[1], line);
            }
        }.write);
        const fit = if (self.inline_only) !contains(text, '\n') else self.fits(out, text, 0) and !self.isMultiline(expr);
        const qualifiers: []const syntax.Qualifier = switch (expr.kind) {
            .list_comp => |comp| comp.qualifiers,
            .map_comp => |comp| comp.qualifiers,
            else => &.{},
        };
        var loops: usize = 0;
        for (qualifiers) |qualifier| loops += @intFromBool(qualifier.kind == .@"for");
        const nested = qualifiers.len != 0 and (loops != 1 or qualifiers.len > 2);
        if (fit and !nested) try self.put(out, text) else try self.writeBroken(expr, out);
        if (parens) try self.put(out, ")");
    }

    /// Writes a conditional, match or comprehension over several lines.
    fn writeBroken(self: *Writer, expr: *const Expr, out: *Text) Error!void {
        switch (expr.kind) {
            .@"if" => try self.writeBrokenIf(expr, out),
            .match => |match| try self.writeBrokenMatch(match.value, match.arms, expr.span.end -| 1, out),
            .list_comp => |comp| try self.writeBrokenComp(expr, null, comp.expr, comp.qualifiers, out),
            .map_comp => |comp| try self.writeBrokenComp(expr, comp.key, comp.value, comp.qualifiers, out),
            else => unreachable,
        }
    }

    fn writeIfExpr(self: *Writer, expr: *const Expr, out: *Text) Error!void {
        // A branch that the author wrote on one line and that must break makes
        // every branch break: read again, it would count as written broken.
        const branch = expr.kind.@"if";
        const start = out.items.len;
        const next_comment = self.next_comment;
        const after_expression = self.after_expression;
        const arm_statement = self.arm_statement;
        const indent = lineIndent(out);
        var broke = false;
        self.speculation += 1;
        for (branch.branches, 0..) |one, index| {
            try self.put(out, if (index == 0) "if " else " else if ");
            try self.writeExpr(one.condition, .open(.brace), out);
            try self.put(out, " ");
            if (try self.writeValueBranch(one.value, indent, out)) broke = true;
        }
        try self.put(out, " else ");
        if (try self.writeValueBranch(branch.else_value, indent, out)) broke = true;
        self.speculation -= 1;
        if (!broke or self.inline_only) return;
        out.items.len = start;
        self.next_comment = next_comment;
        self.after_expression = after_expression;
        self.arm_statement = arm_statement;
        try self.writeBrokenIf(expr, out);
    }

    /// Writes a branch of a conditional expression, and returns whether one
    /// kept on a line had to break in its value.
    fn writeValueBranch(self: *Writer, value: *const Expr, indent: usize, out: *Text) Error!bool {
        const start = out.items.len;
        const block = value.kind.value_block;
        const text = block.span.slice(self.source);
        const simple = block.statements.len == 1 and !contains(text, '#') and (self.inline_only or !contains(text, '\n'));
        const kind: Stmt.Kind = if (simple) block.statements[0].kind else .@"continue";
        switch (kind) {
            .expr => {
                try self.put(out, "{ ");
                try self.writeStmtBody(block.statements[0], indent, out);
                try self.put(out, " }");
                return contains(out.items[start..], '\n');
            },
            .tail_name => |name| try self.print(out, "{{ {s} }}", .{name}),
            else => try self.writeBlock(block, indent, out),
        }
        return false;
    }

    fn writeBrokenIf(self: *Writer, expr: *const Expr, out: *Text) Error!void {
        const branch = expr.kind.@"if";
        const indent = lineIndent(out);
        for (branch.branches, 0..) |one, index| {
            try self.put(out, if (index == 0) "if " else " else if ");
            try self.writeExpr(one.condition, .open(.brace), out);
            try self.put(out, " ");
            try self.writeBrokenBlock(one.value.kind.value_block, indent, false, out);
        }
        try self.put(out, " else ");
        try self.writeBrokenBlock(branch.else_value.kind.value_block, indent, false, out);
    }

    fn writeBrokenMatch(self: *Writer, value: *const Expr, arms: []const syntax.ValueArm, close: usize, out: *Text) Error!void {
        const indent = lineIndent(out);
        try self.put(out, "match ");
        try self.writeExpr(value, .open(.brace), out);
        try self.put(out, " {");
        if (arms.len == 0) return self.put(out, "}");
        try self.put(out, "\n");
        for (arms) |arm| {
            _ = try self.commentsBefore(arm.pattern.span.start, indent + 1, out);
            try self.indentBy(indent + 1, out);
            try self.writeArmHead(arm.pattern, arm.is_else, arm.guard, out);
            try self.writeBreakable(arm.value, .leading(.arm_body, .close), out);
            try self.put(out, ",");
            try self.trailingComment(arm.span.end, out);
            try self.put(out, "\n");
        }
        try self.closingComments(close, indent + 1, out);
        try self.indentBy(indent, out);
        try self.put(out, "}");
    }

    fn writeBrokenComp(self: *Writer, expr: *const Expr, key: ?*const Expr, value: *const Expr, qualifiers: []const syntax.Qualifier, out: *Text) Error!void {
        const indent = lineIndent(out);
        try self.put(out, if (key != null) "{\n" else "[\n");
        _ = try self.commentsBefore((key orelse value).span.start, indent + 1, out);
        try self.indentBy(indent + 1, out);
        if (key) |written| try self.writeMapKey(written, out);
        try self.writeBreakable(value, .open(.end), out);
        try self.writeQualifiers(qualifiers, indent + 1, out);
        try self.put(out, "\n");
        _ = try self.commentsBefore(expr.span.end, indent + 1, out);
        try self.indentBy(indent, out);
        try self.put(out, if (key != null) "}" else "]");
    }

    /// The qualifiers of a comprehension, each on its line with `broken`.
    fn writeQualifiers(self: *Writer, qualifiers: []const syntax.Qualifier, broken: ?usize, out: *Text) Error!void {
        for (qualifiers) |qualifier| {
            if (broken) |indent| {
                try self.put(out, "\n");
                _ = try self.commentsBefore(qualifier.span.start, indent, out);
                try self.indentBy(indent, out);
            } else try self.put(out, " ");
            switch (qualifier.kind) {
                .@"for" => |loop| {
                    try self.put(out, "for ");
                    try self.writeTarget(loop.target, out);
                    try self.put(out, " in ");
                    try self.writeExpr(loop.iter, .open(.close), out);
                },
                .@"if" => |condition| {
                    try self.put(out, "if ");
                    try self.writeExpr(condition, .open(.close), out);
                },
            }
        }
    }

    fn writeMapKey(self: *Writer, key: *const Expr, out: *Text) Error!void {
        const computed = !isNamePath(key);
        if (computed) try self.put(out, "[");
        try self.writeBreakable(key, .open(.close), out);
        try self.put(out, if (computed) "]: " else ": ");
    }

    // Pipelines

    fn writePipeline(self: *Writer, expr: *const Expr, context: Context, input: *const Expr, stages: []const syntax.PipeStage, out: *Text) Error!void {
        try self.writeChild(expr, context, input, out);
        const indent = lineIndent(out) + 1;
        if (try self.tryStagesOnLine(input.span.end, stages, out)) return;
        for (stages) |stage| {
            try self.breakLine(indent, out);
            try self.put(out, "|> ");
            try self.writeStage(stage, indent, out);
        }
    }

    const Stages = struct { stages: []const syntax.PipeStage, indent: usize };

    fn writeStagesOnLine(self: *Writer, args: Stages, out: *Text) Error!void {
        for (args.stages) |stage| {
            try self.put(out, " |> ");
            try self.writeStage(stage, args.indent, out);
        }
    }

    /// Writes one stage that fits after the input, or stages that the author
    /// wrote on one line, of which the last may end in a block that breaks.
    fn tryStagesOnLine(self: *Writer, input_end: usize, stages: []const syntax.PipeStage, out: *Text) Error!bool {
        const end = stages[stages.len - 1].span.end;
        var gaps: Gaps = .{ .writer = self, .previous = input_end };
        for (stages) |stage| gaps.element(stage.span);
        const flat = !gaps.close(end);
        if (stages.len == 1 or flat) {
            const text = try self.renderInline(Stages{ .stages = stages, .indent = 0 }, writeStagesOnLine);
            if (self.fits(out, text, 0)) {
                try self.put(out, text);
                return true;
            }
        }
        return flat and !self.hasCommentIn(input_end, end) and
            try self.tryLines(out, true, Stages{ .stages = stages, .indent = lineIndent(out) }, writeStagesOnLine);
    }

    fn writeStage(self: *Writer, pipe_stage: syntax.PipeStage, indent: usize, out: *Text) Error!void {
        const stage = switch (pipe_stage.kind) {
            .expr => |expr| return self.writeExpr(expr, .open(.close), out),
            .stream => |stream| stream,
        };
        try self.put(out, stage.info.name);
        if (stage.args.len != 0 or (stage.block == null and stage.info.parens_when_empty)) try self.writeArgs(stage.args, false, out);
        const block = stage.block orelse return;
        try self.put(out, " ");
        if (grouping.inlineStageExpr(stage)) |expr| {
            const text = try self.exprInline(expr, .open(.end));
            // A `(` after the name would open the arguments of the stage.
            if (stage.args.len != 0 or !std.mem.startsWith(u8, text, "(")) return self.put(out, text);
        }
        try self.writeBlock(block, indent, out);
    }

    // Collections

    /// Tells whether the author broke the line between the elements of a
    /// collection; a break within one is that element's own.
    const Gaps = struct {
        writer: *const Writer,
        previous: usize,
        broken: bool = false,

        fn element(self: *Gaps, span: Span) void {
            if (self.writer.hasBreak(self.previous, span.start)) self.broken = true;
            self.previous = span.end;
        }

        fn close(self: *Gaps, end: usize) bool {
            return self.broken or self.writer.hasBreak(self.previous, end);
        }
    };

    fn writeList(self: *Writer, expr: *const Expr, items: []const syntax.Element, out: *Text) Error!void {
        const text = try self.renderInline(items, struct {
            fn write(writer: *Writer, elements: []const syntax.Element, line: *Text) Error!void {
                try writer.put(line, "[");
                for (elements, 0..) |item, index| {
                    if (index != 0) try writer.put(line, ", ");
                    try writer.writeElement(item, line);
                }
                try writer.put(line, "]");
            }
        }.write);
        var gaps: Gaps = .{ .writer = self, .previous = expr.span.start };
        for (items) |item| gaps.element(.{ .start = if (item.splice) |splice| splice.start else item.value.span.start, .end = item.value.span.end });
        const broken = gaps.close(expr.span.end);
        if (self.inline_only or items.len == 0 or (self.fits(out, text, 0) and !broken and !self.expand_collections)) return self.put(out, text);
        try self.writeElements(syntax.Element, items, writeElement, "[]", out);
    }

    fn writeElement(self: *Writer, item: syntax.Element, out: *Text) Error!void {
        if (item.splice != null) try self.put(out, "@");
        try self.writeBreakable(item.value, .open(.close), out);
    }

    /// Writes each element on its line. Where one of them does not fit, all
    /// expand, and so do the collections in them.
    fn writeElements(self: *Writer, comptime T: type, items: []const T, comptime write: fn (*Writer, T, *Text) Error!void, delimiters: *const [2]u8, out: *Text) Error!void {
        const indent = lineIndent(out);
        const expand = self.expand_collections or for (items) |item| {
            const text = try self.renderInline(item, write);
            if (contains(text, '\n') or (indent + 1) * 2 + width(text) >= self.options.width) break true;
        } else false;
        try self.print(out, "{c}\n", .{delimiters[0]});
        for (items) |item| {
            try self.indentBy(indent + 1, out);
            const outer = self.expand_collections;
            self.expand_collections = expand;
            try write(self, item, out);
            self.expand_collections = outer;
            try self.put(out, ",\n");
        }
        try self.indentBy(indent, out);
        try self.print(out, "{c}", .{delimiters[1]});
    }

    fn recordIsMultiline(self: *const Writer, expr: *const Expr) bool {
        var gaps: Gaps = .{ .writer = self, .previous = expr.span.start };
        for (expr.kind.record) |field| gaps.element(field.span);
        return gaps.close(expr.span.end);
    }

    fn writeRecord(self: *Writer, expr: *const Expr, fields: []const syntax.Field, out: *Text) Error!void {
        const text = try self.renderInline(fields, struct {
            fn write(writer: *Writer, all: []const syntax.Field, line: *Text) Error!void {
                try writer.put(line, "{");
                for (all, 1..) |field, count| {
                    // `}` ends a command, and `,` does not.
                    try writer.writeField(field, if (count == all.len) .end else .close, line);
                    if (count != all.len) try writer.put(line, ", ");
                }
                try writer.put(line, "}");
            }
        }.write);
        if (fields.len == 0 or (!self.recordIsMultiline(expr) and self.fits(out, text, 0) and !self.expand_collections)) return self.put(out, text);
        try self.writeElements(syntax.Field, fields, struct {
            fn write(writer: *Writer, field: syntax.Field, line: *Text) Error!void {
                try writer.writeField(field, .close, line);
            }
        }.write, "{}", out);
    }

    fn writeField(self: *Writer, field: syntax.Field, follow: grouping.Follow.FollowToken, out: *Text) Error!void {
        const value = switch (field.kind) {
            .computed => |computed| value: {
                try self.put(out, "[");
                try self.writeBreakable(computed.key, .open(.close), out);
                try self.put(out, "]: ");
                break :value computed.value;
            },
            .named => |named| value: {
                if (field.quoted) {
                    try self.put(out, "\"");
                    try self.putEscaped(named.path[0], .{}, out);
                    try self.put(out, "\"");
                } else try self.put(out, named.path[0]);
                for (named.path[1..]) |name| try self.print(out, ".{s}", .{name});
                try self.put(out, ": ");
                break :value named.value;
            },
            .shorthand => |name| return self.put(out, name),
            .spread => |expr| value: {
                try self.put(out, "...");
                break :value expr;
            },
        };
        try self.writeBreakable(value, .open(follow), out);
    }

    // Calls

    fn argsAreMultiline(self: *const Writer, args: []const syntax.Arg, callee_end: usize, call_end: usize) bool {
        var gaps: Gaps = .{ .writer = self, .previous = callee_end };
        for (args) |arg| gaps.element(arg.span);
        return gaps.close(call_end);
    }

    fn writeArgsInline(self: *Writer, args: []const syntax.Arg, out: *Text) Error!void {
        try self.put(out, "(");
        for (args, 0..) |arg, index| {
            if (index != 0) try self.put(out, ", ");
            try self.writeArg(arg, false, out);
        }
        try self.put(out, ")");
    }

    /// `multiline`: the author broke the line between the arguments.
    fn writeArgs(self: *Writer, args: []const syntax.Arg, multiline: bool, out: *Text) Error!void {
        const text = try self.renderInline(args, writeArgsInline);
        if (args.len == 0 or (!multiline and self.fits(out, text, 0))) return self.put(out, text);
        // One argument of several lines stays beside the parentheses.
        if (args.len == 1 and !multiline) if (args[0].value()) |value| {
            const record = value.kind == .record;
            const literal = switch (value.kind) {
                .str, .regex, .fmt_string, .path_fmt_string => self.isMultiline(value),
                .record => self.recordIsMultiline(value),
                else => false,
            };
            if ((literal or (record and contains(text, '\n'))) and self.linesFit(out, text)) {
                return self.put(out, if (record) try self.indentLines(text, lineSpaces(out)) else text);
            }
            if (record and !contains(text, '\n')) {
                var hugged: Text = .empty;
                try self.put(&hugged, "(");
                try self.writeArg(args[0], true, &hugged);
                try self.put(&hugged, ")");
                if (self.linesFit(out, hugged.items)) return self.put(out, try self.indentLines(hugged.items, lineSpaces(out)));
            }
        };
        const indent = lineIndent(out);
        const spaces = try self.arena.alloc(u8, (indent + 1) * 2);
        @memset(spaces, ' ');
        try self.put(out, "(");
        for (args) |arg| {
            var written: Text = .empty;
            try self.writeArg(arg, true, &written);
            const block_string = std.mem.indexOf(u8, written.items, "\"\"\"") != null;
            const lines = if (block_string)
                try self.indentLines(written.items, spaces)
            else
                try std.mem.replaceOwned(u8, self.arena, written.items, "\n", try std.mem.concat(self.arena, u8, &.{ "\n", spaces }));
            try self.breakLine(indent + 1, out);
            try self.print(out, "{s},", .{lines});
        }
        try self.breakLine(indent, out);
        try self.put(out, ")");
    }

    /// `text` with `prefix` before each line but the first and those that
    /// begin within a string, whose value the spaces would change.
    fn indentLines(self: *Writer, text: []const u8, prefix: []const u8) Error![]const u8 {
        var strings: std.ArrayList(Span) = .empty;
        var lexer: syntax.Lexer = .{ .source = text };
        while (lexer.next() catch null) |token| switch (token.tag) {
            .string, .path_string, .glob_string, .fmt_string, .path_fmt_string, .bytes => try strings.append(self.arena, token.span()),
            else => {},
        };
        const before = try self.arena.dupe(u8, prefix);
        var out: Text = .empty;
        var lines = std.mem.splitScalar(u8, text, '\n');
        try self.put(&out, lines.first());
        while (lines.next()) |line| {
            const offset = @intFromPtr(line.ptr) - @intFromPtr(text.ptr);
            const in_string = for (strings.items) |span| {
                if (span.start < offset and offset < span.end) break true;
            } else false;
            try self.print(&out, "\n{s}{s}", .{ if (in_string) "" else before, line });
        }
        return out.items;
    }

    /// `broken`: a conditional, match or comprehension goes over several lines.
    fn writeArg(self: *Writer, arg: syntax.Arg, broken: bool, out: *Text) Error!void {
        const value, const parens = switch (arg.kind) {
            .positional => |value| .{ value, false },
            .spread => |value| spread: {
                try self.put(out, "...");
                break :spread .{ value, false };
            },
            .splice => |value| splice: {
                try self.put(out, "@");
                break :splice .{ value, value.kind != .ident };
            },
            .named => |named| named: {
                try self.print(out, "{s}:", .{named.name});
                const value = named.value orelse return;
                try self.put(out, " ");
                break :named .{ value, false };
            },
        };
        if (parens) try self.put(out, "(");
        switch (value.kind) {
            .@"if", .match, .list_comp, .map_comp => if (broken) try self.writeBroken(value, out) else try self.writeBreakable(value, .open(.close), out),
            else => try self.writeExpr(value, .open(.close), out),
        }
        if (parens) try self.put(out, ")");
    }

    const Link = struct { name: []const u8, args: []const syntax.Arg };
    const Chain = struct { base: *const Expr, context: Context, links: []const Link };

    /// Writes `base.a(..).b(..)` with a line for each call after the first
    /// where it does not fit or the author wrote it over several lines.
    fn writeCallChain(self: *Writer, expr: *const Expr, context: Context, out: *Text) Error!bool {
        var links: std.ArrayList(Link) = .empty;
        var base = expr;
        var base_context = context;
        while (base.kind == .call and base.kind.call.callee.kind == .field) {
            const callee = base.kind.call.callee;
            try links.append(self.arena, .{ .name = callee.kind.field.name, .args = base.kind.call.args });
            base_context = grouping.childContext(callee, grouping.childContext(base, base_context, callee), callee.kind.field.base);
            base = callee.kind.field.base;
        }
        if (links.items.len < 2 or contains(expr.span.slice(self.source), '#')) return false;
        std.mem.reverse(Link, links.items);
        const chain: Chain = .{ .base = base, .context = base_context, .links = links.items };
        const text = try self.renderInline(chain, struct {
            fn write(writer: *Writer, one: Chain, line: *Text) Error!void {
                try writer.writeExpr(one.base, one.context, line);
                for (one.links) |link| {
                    try writer.print(line, ".{s}", .{link.name});
                    try writer.writeArgsInline(link.args, line);
                }
            }
        }.write);
        if (self.fits(out, text, 0) and !self.isMultiline(expr)) return false;
        try self.writeExpr(base, base_context, out);
        const indent = lineIndent(out) + 1;
        for (chain.links, 0..) |link, index| {
            if (index != 0) try self.breakLine(indent, out);
            try self.print(out, ".{s}", .{link.name});
            try self.writeArgs(link.args, false, out);
        }
        return true;
    }

    // Types

    fn writeAnnotation(self: *Writer, annotation: ?*const syntax.Type, out: *Text) Error!void {
        const ty = annotation orelse return;
        try self.put(out, ": ");
        try self.writeType(ty, out);
    }

    fn writeType(self: *Writer, ty: *const syntax.Type, out: *Text) Error!void {
        switch (ty.kind) {
            .named => |name| try self.put(out, name),
            .qualified => |qualified| try self.print(out, "{s}.{s}", .{ qualified.namespace, qualified.name }),
            .built_in => |built_in| {
                try self.put(out, built_in.name);
                try self.writeTypeArgs(built_in.args, out);
            },
            .applied => |applied| {
                try self.writeType(applied.base, out);
                try self.writeTypeArgs(applied.args, out);
            },
            .optional => |inner| {
                try self.writeType(inner, out);
                try self.put(out, "?");
            },
            .callable => |callable| {
                try self.put(out, if (callable.pure) "pure" else "proc");
                try self.writeParams(callable.params, out);
                if (callable.effects) |effects| {
                    try self.put(out, " ");
                    try self.writeEffects(effects, out);
                }
                try self.put(out, " -> ");
                try self.writeType(callable.returns, out);
            },
        }
    }

    fn writeTypeArgs(self: *Writer, args: []const *syntax.Type, out: *Text) Error!void {
        try self.put(out, "[");
        for (args, 0..) |arg, index| {
            if (index != 0) try self.put(out, ", ");
            try self.writeType(arg, out);
        }
        try self.put(out, "]");
    }

    fn writeSchemaField(self: *Writer, field: syntax.TypeDef.SchemaField, out: *Text) Error!void {
        try self.print(out, "{s}: ", .{field.name});
        try self.writeType(field.ty, out);
        if (field.default) |default| {
            try self.put(out, " = ");
            try self.writeBreakable(default, .open(.close), out);
        }
    }

    fn writeSchema(self: *Writer, fields: []const syntax.TypeDef.SchemaField, out: *Text) Error!void {
        if (fields.len == 0) return self.put(out, "{}");
        const text = try self.renderInline(fields, struct {
            fn write(writer: *Writer, all: []const syntax.TypeDef.SchemaField, line: *Text) Error!void {
                try writer.put(line, "{");
                for (all, 0..) |field, index| {
                    if (index != 0) try writer.put(line, ", ");
                    try writer.writeSchemaField(field, line);
                }
                try writer.put(line, "}");
            }
        }.write);
        const broken = self.hasBreak(fields[0].span.start, fields[fields.len - 1].span.end);
        if (!broken and fields.len < broken_schema_fields and self.fits(out, text, 0)) return self.put(out, text);
        const indent = lineIndent(out);
        try self.put(out, "{\n");
        for (fields) |field| {
            try self.indentBy(indent + 1, out);
            try self.writeSchemaField(field, out);
            try self.put(out, ",\n");
        }
        try self.indentBy(indent, out);
        try self.put(out, "}");
    }

    fn writeModuleContract(self: *Writer, entries: []const syntax.TypeDef.ModuleEntry, out: *Text) Error!void {
        const indent = lineIndent(out);
        try self.put(out, "module {");
        for (entries) |entry| {
            try self.breakLine(indent + 1, out);
            try self.print(out, "export {s}{s} {s}", .{ if (entry.optional) "optional " else "", switch (entry.kind) {
                .value => "let",
                .proc => "proc",
                .pure => "pure",
            }, entry.name });
            switch (entry.kind) {
                .value => |ty| try self.writeAnnotation(ty, out),
                .proc => |proc| {
                    try self.writeParams(proc.params, out);
                    if (proc.effects) |effects| {
                        try self.put(out, " ");
                        try self.writeEffects(effects, out);
                    }
                    try self.put(out, " -> ");
                    try self.writeType(proc.returns, out);
                },
                .pure => |pure| {
                    try self.writeParams(pure.params, out);
                    try self.put(out, " -> ");
                    try self.writeType(pure.returns, out);
                },
            }
        }
        try self.breakLine(indent, out);
        try self.put(out, "}");
    }

    // Literals

    fn writeStr(self: *Writer, span: Span, out: *Text) Error!void {
        const written = span.slice(self.source);
        // Raw and block strings keep their text.
        if (written[0] == 'r' or std.mem.indexOf(u8, written, "\"\"\"") != null) return self.put(out, written);
        const text = try syntax.literalText(self.arena, self.source, span.start);
        try self.put(out, "\"");
        try self.putEscaped(text, .{ .escaped_dollars = try self.escapedDollars(written) }, out);
        try self.put(out, "\"");
    }

    /// For each `$` in the value of a literal, whether it is written as an
    /// escape.
    fn escapedDollars(self: *Writer, literal: []const u8) Error![]const bool {
        var escaped: std.ArrayList(bool) = .empty;
        var at: usize = 0;
        while (at < literal.len) : (at += 1) {
            if (literal[at] == '$') try escaped.append(self.arena, false);
            if (literal[at] != '\\') continue;
            at += 1;
            const rest = literal[at..];
            const code = if (std.mem.startsWith(u8, rest, "x"))
                rest[1..@min(3, rest.len)]
            else if (std.mem.startsWith(u8, rest, "u{"))
                rest[2 .. std.mem.indexOfScalar(u8, rest, '}') orelse rest.len]
            else
                "";
            if (rest[0] == '$' or (std.fmt.parseInt(u32, code, 16) catch 0) == '$') try escaped.append(self.arena, true);
        }
        return escaped.items;
    }

    const Escapes = struct {
        /// In a word of a command `$name` stands for a value.
        command: bool = false,
        /// Which `$` before a name keep the escape they have.
        escaped_dollars: []const bool = &.{},
    };

    /// Writes what stands between the quotes of a `"..."` literal.
    fn putEscaped(self: *Writer, value: []const u8, escapes: Escapes, out: *Text) Error!void {
        var dollars: usize = 0;
        var at: usize = 0;
        while (at < value.len) {
            const len = std.unicode.utf8ByteSequenceLength(value[at]) catch return error.Unsupported;
            if (at + len > value.len) return error.Unsupported;
            const char = std.unicode.utf8Decode(value[at..][0..len]) catch return error.Unsupported;
            at += len;
            switch (char) {
                '\\' => try self.put(out, "\\\\"),
                '"' => try self.put(out, "\\\""),
                '\n' => try self.put(out, "\\n"),
                '\r' => try self.put(out, "\\r"),
                '\t' => try self.put(out, "\\t"),
                0 => try self.put(out, "\\0"),
                '$' => {
                    const next = if (at < value.len) value[at] else 0;
                    const kept = dollars < escapes.escaped_dollars.len and escapes.escaped_dollars[dollars];
                    dollars += 1;
                    const escape = next == '{' or ((escapes.command or kept) and isNameStart(next));
                    try self.put(out, if (escape) "\\$" else "$");
                },
                else => if (char != ' ' and isInvisible(char)) try self.print(out, "\\u{{{x}}}", .{char}) else try self.put(out, value[at - len .. at]),
            }
        }
    }

    fn writeBytes(self: *Writer, value: []const u8, out: *Text) Error!void {
        try self.put(out, "b\"");
        for (value) |byte| switch (byte) {
            '\\' => try self.put(out, "\\\\"),
            '"' => try self.put(out, "\\\""),
            '\n' => try self.put(out, "\\n"),
            '\r' => try self.put(out, "\\r"),
            '\t' => try self.put(out, "\\t"),
            0 => try self.put(out, "\\0"),
            else => if (std.ascii.isPrint(byte)) try self.put(out, &.{byte}) else try self.print(out, "\\x{x:0>2}", .{byte}),
        };
        try self.put(out, "\"");
    }

    fn writeFmt(self: *Writer, prefix: []const u8, parts: []const syntax.FmtPart, span: Span, out: *Text) Error!void {
        const written = span.slice(self.source);
        if (std.mem.indexOf(u8, written, "\"\"\"") != null) return self.put(out, written);
        try self.print(out, "{s}\"", .{prefix});
        for (parts) |part| switch (part) {
            .text => |text| for (text, 0..) |c, index| try self.put(out, switch (c) {
                '\\' => "\\\\",
                '"' => "\\\"",
                '\n' => "\\n",
                '\r' => "\\r",
                '\t' => "\\t",
                0 => "\\0",
                '{' => "{{",
                '}' => "}}",
                '$' => if (index + 1 < text.len and isNameStart(text[index + 1])) "\\$" else "$",
                else => text[index..][0..1],
            }),
            .expr => |hole| {
                try self.escapeTrailingDollar(out);
                try self.put(out, "{");
                const start = out.items.len;
                // The text between the braces must stay on the line.
                const outer = self.options.width;
                self.options.width = std.math.maxInt(usize) / 4;
                const context: Context = if (hole.spec != null) .{
                    .follow = .{ .token = .colon, .adjacent = true },
                    .chain_follow = .{ .token = .colon, .adjacent = true },
                } else .open(.end);
                try self.writeExpr(hole.expr, context, out);
                self.options.width = outer;
                if (std.mem.indexOfAny(u8, out.items[start..], "\r\n") != null) {
                    out.items.len = start;
                    try self.put(out, hole.expr.span.slice(self.source));
                }
                // `{{` would be an escape.
                if (std.mem.startsWith(u8, out.items[start..], "{")) {
                    try out.insert(self.arena, start, ' ');
                    try self.put(out, " ");
                }
                if (hole.spec) |spec| try self.print(out, ":{c}{d}", .{ spec.kind, spec.width });
                try self.put(out, "}");
            },
        };
        try self.put(out, "\"");
    }

    /// Before a value in a string, a `$` of the text must be written `\$`.
    fn escapeTrailingDollar(self: *Writer, out: *Text) Error!void {
        const text = out.items;
        if (!std.mem.endsWith(u8, text, "$")) return;
        const before = std.mem.trimEnd(u8, text[0 .. text.len - 1], "\\");
        if ((text.len - 1 - before.len) % 2 == 0) try out.insert(self.arena, text.len - 1, '\\');
    }
};

/// Schemas with this many fields have each on its line.
const broken_schema_fields = 8;

fn isSugar(stmt: *const Stmt) bool {
    return switch (stmt.kind) {
        .guarded, .guard, .fail, .atomically, .for_index, .wait_until => true,
        else => false,
    };
}

fn isControlFlow(stmt: *const Stmt) bool {
    return switch (stmt.kind) {
        .@"if", .@"while", .@"for", .match, .guard, .atomically, .for_index => true,
        else => false,
    };
}

/// Whether a blank line parts the statement from the others of a file.
fn needsBlank(stmt: *const Stmt) bool {
    return switch (stmt.kind) {
        .function, .type_def, .error_def, .signal_hook, .@"export" => true,
        else => isControlFlow(stmt),
    };
}

fn contains(text: []const u8, c: u8) bool {
    return std.mem.indexOfScalar(u8, text, c) != null;
}

fn trimEnd(text: []const u8) []const u8 {
    return std.mem.trimEnd(u8, text, &std.ascii.whitespace);
}

fn width(text: []const u8) usize {
    var count: usize = 0;
    for (text) |c| count += @intFromBool(c & 0xc0 != 0x80);
    return count;
}

fn currentLine(out: *const Text) []const u8 {
    const start = if (std.mem.lastIndexOfScalar(u8, out.items, '\n')) |index| index + 1 else 0;
    return out.items[start..];
}

fn lineSpaces(out: *const Text) []const u8 {
    const line = currentLine(out);
    return line[0 .. std.mem.indexOfNone(u8, line, " ") orelse line.len];
}

/// The indentation of the line that is written.
fn lineIndent(out: *const Text) usize {
    return lineSpaces(out).len / 2;
}

fn firstToken(text: []const u8) ?syntax.Token {
    var lexer: syntax.Lexer = .{ .source = text };
    return lexer.next() catch null;
}

fn lastToken(text: []const u8) ?syntax.Token {
    var lexer: syntax.Lexer = .{ .source = text };
    var last: ?syntax.Token = null;
    while (lexer.next() catch null) |token| last = token;
    return last;
}

fn isNameStart(c: u8) bool {
    return std.ascii.isAlphabetic(c) or c == '_';
}

/// Whether `text` is one `"..."` string.
fn isOneString(text: []const u8) bool {
    if (text.len < 2 or text[0] != '"' or text[text.len - 1] != '"') return false;
    var at: usize = 1;
    while (at < text.len - 1) : (at += 1) switch (text[at]) {
        '\\' => at += 1,
        '"' => return false,
        else => {},
    };
    return at == text.len - 1;
}

/// Whether a reader could not see the character, or could take it for a space.
fn isInvisible(char: u21) bool {
    return switch (char) {
        0...0x20, 0x7f...0xa0, 0x1680, 0x2000...0x200f, 0x2028...0x202f, 0x205f...0x2064, 0x2066...0x2069, 0x3000, 0xfeff => true,
        else => false,
    };
}

/// Writes out what a sugar statement stands for, in the forms and with the
/// names of XSH. The spans only place comments and tell where lines broke.
const Expander = struct {
    arena: std.mem.Allocator,

    fn create(self: Expander, value: anytype) Error!*@TypeOf(value) {
        const pointer = try self.arena.create(@TypeOf(value));
        pointer.* = value;
        return pointer;
    }

    fn expr(self: Expander, span: Span, kind: Expr.Kind) Error!*Expr {
        return self.create(Expr{ .span = span, .kind = kind, .synthetic = true });
    }

    fn name(self: Expander, span: Span, text: []const u8) Error!*Expr {
        return self.expr(span, .{ .ident = text });
    }

    fn stmt(self: Expander, span: Span, kind: Stmt.Kind) Error!*Stmt {
        return self.create(Stmt{ .span = span, .kind = kind });
    }

    fn block(self: Expander, span: Span, statements: []const *Stmt) Error!*Block {
        return self.create(Block{ .span = span, .params = &.{}, .statements = try self.arena.dupe(*Stmt, statements) });
    }

    fn valueBlock(self: Expander, span: Span, statements: []const *Stmt) Error!*Expr {
        return self.expr(span, .{ .value_block = try self.block(span, statements) });
    }

    /// `base.method(args)`
    fn call(self: Expander, span: Span, base: *Expr, method: []const u8, args: []const syntax.Arg) Error!*Expr {
        const callee = try self.expr(span, .{ .field = .{ .base = base, .name = method } });
        return self.expr(span, .{ .call = .{ .callee = callee, .args = try self.arena.dupe(syntax.Arg, args) } });
    }

    fn positional(value: *Expr) syntax.Arg {
        return .{ .span = value.span, .kind = .{ .positional = value } };
    }

    fn named(label: []const u8, value: *Expr) syntax.Arg {
        return .{ .span = value.span, .kind = .{ .named = .{ .name = label, .value = value } } };
    }

    fn attempt(self: Expander, span: Span, value: *Expr) Error!*Expr {
        return self.expr(span, .{ .@"try" = value });
    }

    fn bind(self: Expander, span: Span, word: Stmt.BindingWord, target: *syntax.Target, ty: []const u8, value: *Expr) Error!*Stmt {
        const annotation = try self.create(syntax.Type{ .span = span, .kind = .{ .named = ty } });
        return self.stmt(span, .{ .binding = .{ .word = word, .target = target, .ty = annotation, .value = .{ .expr = value } } });
    }

    fn local(self: Expander, span: Span, text: []const u8) Error!*syntax.Target {
        return self.create(syntax.Target{ .span = span, .kind = .{ .name = text } });
    }

    fn branch(self: Expander, span: Span, condition: *Expr, then: *Block, otherwise: ?*Block) Error!*Stmt {
        const branches = try self.arena.dupe(syntax.Branch, &.{.{ .condition = condition, .block = then }});
        return self.stmt(span, .{ .@"if" = .{ .branches = branches, .else_block = otherwise } });
    }

    fn expand(self: Expander, sugar: *const Stmt) Error!*Stmt {
        const span = sugar.span;
        switch (sugar.kind) {
            .guarded => |guarded| {
                const only = try self.block(guarded.stmt.span, &.{guarded.stmt});
                if (!guarded.negate) return self.branch(span, guarded.condition, only, null);
                return self.branch(span, guarded.condition, try self.block(guarded.word, &.{}), only);
            },
            .guard => |guard| return self.branch(span, guard.condition, try self.block(guard.word, &.{}), guard.else_block),
            .fail => |fail| return self.stmt(span, .{ .@"return" = .{ .expr = try self.failure(fail.failure, fail.word) } }),
            .for_index => |loop| {
                const head: Span = .{ .start = loop.index.span.start, .end = loop.item.span.end };
                const fields = try self.arena.dupe(syntax.TargetField, &.{ .{ .name = "index", .target = loop.index }, .{ .name = "value", .target = loop.item } });
                const target = try self.create(syntax.Target{ .span = head, .kind = .{ .record = .{ .fields = fields, .rest = false } } });
                const end = loop.source.span.end;
                const stages = try self.arena.dupe(syntax.PipeStage, &.{.{
                    .span = .{ .start = end, .end = end },
                    .kind = .{ .stream = .{ .info = syntax.streamStage("enumerate").?, .block = null, .args = &.{} } },
                }});
                const iter = try self.expr(.{ .start = loop.word.start, .end = end }, .{ .structured = .{ .input = loop.source, .stages = stages } });
                return self.stmt(span, .{ .@"for" = .{ .target = target, .iter = iter, .block = loop.body } });
            },
            .atomically => return self.atomically(sugar),
            .wait_until => return self.waitUntil(sugar),
            else => unreachable,
        }
    }

    /// `Err(error.failure(MESSAGE))`, or `Err(.Variant(..))`.
    fn failure(self: Expander, value: *Expr, word: Span) Error!*Expr {
        const variant = switch (value.kind) {
            .call => |made| made.callee.kind == .field and made.callee.kind.field.base.kind == .item,
            .field => |field| field.base.kind == .item,
            else => false,
        };
        const inner = if (variant) value else try self.call(word, try self.name(word, "error"), "failure", &.{positional(value)});
        const args = try self.arena.dupe(syntax.Arg, &.{positional(inner)});
        return self.expr(.{ .start = word.start, .end = value.span.end }, .{ .call = .{ .callee = try self.name(word, "Err"), .args = args } });
    }

    fn atomically(self: Expander, sugar: *const Stmt) Error!*Stmt {
        const form = sugar.kind.atomically;
        const word = form.word;
        const temporary = form.name.kind.name;
        const dest_span: Span = .{ .start = word.start, .end = form.dest.span.end };
        const name_span: Span = .{ .start = form.as.start, .end = form.name.span.end };
        const rename_span: Span = .{ .start = form.replace.start, .end = form.as.end };
        const scope: Span = .{ .start = form.replace.start, .end = sugar.span.end };
        const yes = try self.expr(word, .{ .bool = true });
        const sibling = try self.call(word, try self.name(word, "fs"), "temp_sibling", &.{positional(try self.name(word, "%dest"))});
        const remove = try self.call(form.name.span, try self.name(word, temporary), "remove", &.{named("missing_ok", yes)});
        const rename = try self.call(rename_span, try self.name(word, temporary), "rename", &.{ named("to", try self.name(word, "%dest")), named("overwrite", yes) });
        const inner = try self.expr(form.body.span, .{ .value_block = form.body });
        const whole = try self.valueBlock(scope, &.{
            try self.bind(dest_span, .let, try self.local(form.dest.span, "%dest"), "Path", form.dest),
            try self.bind(name_span, .let, form.name, "Path", try self.attempt(name_span, sibling)),
            try self.stmt(form.name.span, .{ .@"defer" = .{ .word = "defer", .value = .{ .expr = remove } } }),
            try self.stmt(form.body.span, .{ .expr = inner }),
            try self.stmt(rename_span, .{ .expr = try self.attempt(rename_span, rename) }),
        });
        return self.stmt(sugar.span, .{ .expr = whole });
    }

    fn waitUntil(self: Expander, sugar: *const Stmt) Error!*Stmt {
        const form = sugar.kind.wait_until;
        const wait = form.wait;
        const until = form.until;
        const limit_end = form.limit.span.end;
        const tested: Span = .{ .start = until.start, .end = form.condition.span.end };
        var statements: std.ArrayList(*Stmt) = .empty;
        const first, const pace: Span = switch (form.pace) {
            .default => .{ try self.expr(wait, .{ .duration = "100ms" }), wait },
            .every => |every| .{ every.interval, .{ .start = every.word.start, .end = every.interval.span.end } },
            .backoff => |backoff| .{ backoff.first, .{ .start = backoff.word.start, .end = backoff.first.span.end } },
        };
        const grows = form.pace == .backoff;
        try statements.append(self.arena, try self.bind(pace, if (grows) .@"var" else .let, try self.local(pace, "%delay"), "Duration", first));
        const leave = try self.block(until, &.{try self.stmt(until, .{ .@"break" = null })});
        const sleep = try self.call(wait, try self.name(wait, "time"), "sleep", &.{positional(try self.name(wait, "%delay"))});
        var steps: std.ArrayList(*Stmt) = .empty;
        try steps.append(self.arena, try self.branch(tested, form.condition, leave, null));
        try steps.append(self.arena, try self.stmt(wait, .{ .expr = sleep }));
        if (grows) {
            const cap = form.pace.backoff.cap;
            const cap_span: Span = .{ .start = form.pace.backoff.word.start, .end = cap.span.end };
            try statements.append(self.arena, try self.bind(cap_span, .let, try self.local(cap.span, "%cap"), "Duration", cap));
            const at = form.within;
            const two = try self.expr(at, .{ .int = "2" });
            const half = try self.binary(at, .div, try self.name(at, "%cap"), two);
            const capped = try self.binary(at, .gt, try self.name(at, "%delay"), half);
            const doubled = try self.binary(at, .mul, try self.name(at, "%delay"), two);
            const branches = try self.arena.dupe(syntax.ValueBranch, &.{.{
                .condition = capped,
                .value = try self.valueBlock(at, &.{try self.stmt(at, .{ .expr = try self.name(at, "%cap") })}),
            }});
            const next = try self.expr(at, .{ .@"if" = .{ .branches = branches, .else_value = try self.valueBlock(at, &.{try self.stmt(at, .{ .expr = doubled })}) } });
            const target = try self.create(syntax.AssignTarget{ .name = "%delay" });
            try steps.append(self.arena, try self.stmt(at, .{ .assign = .{ .target = target, .op = "=", .value = .{ .expr = next } } }));
        }
        const loop = try self.stmt(wait, .{ .loop = try self.block(tested, steps.items) });
        const scope_span: Span = .{ .start = wait.start, .end = limit_end };
        const waited = try self.block(scope_span, &.{loop});
        const scope = try self.expr(scope_span, .{ .context_scope = .{ .kind = .within, .input = form.limit, .block = waited, .value_body = true } });
        const within: Span = .{ .start = form.within.start, .end = limit_end };
        try statements.append(self.arena, try self.stmt(within, .{ .expr = try self.attempt(within, scope) }));
        const whole = try self.valueBlock(.{ .start = until.start, .end = sugar.span.end }, statements.items);
        return self.stmt(sugar.span, .{ .expr = whole });
    }

    fn binary(self: Expander, span: Span, op: syntax.BinaryOp, left: *Expr, right: *Expr) Error!*Expr {
        return self.expr(span, .{ .binary = .{ .op = op, .left = left, .right = right } });
    }
};

test "authored declaration comments retain exact pinned layout and idempotence" {
    // The checked reference outputs are archived in bpoz291-fmt-comments.
    // This leaf exercises layout only: no permission to bypass the normal
    // checker or sameProgram gate for a native fmt invocation.
    const cases = [_]struct { name: []const u8, source: []const u8, expected: []const u8 }{
        .{ .name = "record-field-comments", .source = "export type Host = {\n  # as the resolver sees it\n  name: Str,\n  port: Int, # café\n  # last\n}\ntype Pair = {a: Int, b: Int} # both\n", .expected = "export type Host = {\n  # as the resolver sees it\n  name: Str,\n  port: Int, # café\n  # last\n}\n\ntype Pair = {a: Int, b: Int} # both\n" },
        .{ .name = "record-trailing", .source = "type Host = {\n  # inside\n  name: Str,\n} # after\n", .expected = "type Host = {\n  # inside\n  name: Str,\n} # after\n" },
        .{ .name = "enum-trailing", .source = "enum Choice {\n  # inside\n  Empty,\n} # after\n", .expected = "enum Choice {\n  # inside\n  Empty,\n} # after\n" },
        .{ .name = "error-trailing", .source = "error Lookup =\n  # inside\n  Missing(name: Str) # after\n", .expected = "error Lookup =\n  # inside\n  Missing(name: Str) # after\n" },
        .{ .name = "export-params", .source = "##! Parameter comment test.\n\n## Add operands.\nexport pure add(\n  # left operand\n  a: Int,\n  b: Int, # café\n  # last\n) -> Int { a+b }  # after\nprint (add(1,2))\n", .expected = "##! Parameter comment test.\n\n## Add operands.\nexport pure add(\n  # left operand\n  a: Int,\n  b: Int, # café\n  # last\n) -> Int { a + b } # after\n\nprint add(1, 2)\n" },
        .{ .name = "proc-before-comma", .source = "proc add(a: Int # before comma\n, b: Int) -> Int { a+b } # after\n", .expected = "proc add(a: Int # before comma\n, b: Int) -> Int { a + b } # after\n" },
        .{ .name = "pure-after-comma", .source = "pure first(a, # after comma\n b) { a } # after\n", .expected = "pure first(a, # after comma\n b) { a } # after\n" },
        .{ .name = "pure-empty", .source = "pure empty( # empty\n) -> Int { 0 } # after\n", .expected = "pure empty( # empty\n) -> Int { 0 } # after\n" },
        .{ .name = "pure-default", .source = "pure defaulted(a = 1 # last\n) { a } # after\n", .expected = "pure defaulted(a = 1 # last\n) { a } # after\n" },
        .{ .name = "stream-comment", .source = "stream items(\n  # count\n  value: Int,\n) -> Stream[Int] { yield value } # after\n", .expected = "stream items(\n  # count\n  value: Int,\n) -> Stream[Int] { yield value } # after\n" },
        .{ .name = "cli-comment", .source = "cli main(\n  # label\n  value: Str,\n) { print $value } # after\n", .expected = "cli main(\n  # label\n  value: Str,\n) { print $value } # after\n" },
        .{ .name = "callable-alias", .source = "type Render = pure(\n  # label\n  value: Str,\n) -> Str # after\n", .expected = "type Render = pure(\n  # label\n  value: Str,\n) -> Str # after\n" },
        .{ .name = "module-callable", .source = "type Plugin = module {\n  export pure render(\n    # label\n    value: Str,\n  ) -> Str\n} # after\n", .expected = "type Plugin = module {\n  export pure render(\n    # label\n    value: Str,\n  ) -> Str\n} # after\n" },
        .{ .name = "nested-callable", .source = "pure invoke(f: pure(\n  # label\n  value: Int,\n) -> Int) -> Int { f(1) } # after\n", .expected = "pure invoke(f: pure(\n  # label\n  value: Int,\n) -> Int) -> Int { f(1) } # after\n" },
        .{ .name = "record-trailing-space", .source = "type Host = {\n  # inside\n  name: Str,\n}    # after\n", .expected = "type Host = {\n  # inside\n  name: Str,\n} # after\n" },
        .{ .name = "module-contract", .source = "type Plugin = module {\n  export let name: Str\n  export optional let description: Str\n  export proc execute(root: Path) [fs, error] -> Result[Unit, Error]\n  export pure label(name: Str) -> Str\n}\n\nlet plugin: Module[Plugin] = module.load(p\"plugin.xsh\")?.require(Plugin)?\n", .expected = "type Plugin = module {\n  export let name: Str\n  export optional let description: Str\n  export proc execute(root: Path) [fs, error] -> Result[Unit, Error]\n  export pure label(name: Str) -> Str\n}\n\nlet plugin: Module[Plugin] = module.load(p\"plugin.xsh\")?.require(Plugin)?\n" },
        .{ .name = "wire-enum", .source = "const prefix = \"rea\"\nenum State: Str {\n  # External spelling stays stable.\n  Ready = prefix + \"dy\",\n  Empty = \"\",\n}\n", .expected = "const prefix = \"rea\"\n\nenum State: Str {\n  # External spelling stays stable.\n  Ready = prefix + \"dy\",\n  Empty = \"\",\n}\n" },
        .{ .name = "body-comments", .source = "pure add(a: Int,b: Int) -> Int {\n  # keep body comment\n  a+b\n}\n", .expected = "pure add(a: Int, b: Int) -> Int {\n  # keep body comment\n  a + b\n}\n" },
    };
    for (cases) |case| {
        var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer memory.deinit();
        const arena = memory.allocator();
        const actual = layOut(arena, case.source, .{ .width = 120 }) catch |err| {
            std.debug.print("formatter fixture {s}: {s}\n", .{ case.name, @errorName(err) });
            return err;
        };
        if (!std.mem.eql(u8, case.expected, actual)) std.debug.print("formatter fixture {s}: output drift\n", .{case.name});
        try std.testing.expectEqualStrings(case.expected, actual);
        try std.testing.expectEqualStrings(actual, try layOut(arena, actual, .{ .width = 120 }));
    }
}
