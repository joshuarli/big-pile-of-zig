const std = @import("std");
const ast = @import("ast.zig");
const lexer = @import("lexer.zig");
const zxsh = @import("zxsh.zig");
const Span = @import("source.zig").Span;

var desugar_expansion = false;
var desugar_names: []const HiddenName = &.{};

const HiddenName = struct { hidden: []const u8, fresh: []const u8 };

pub fn formatDesugared(arena: std.mem.Allocator, source: zxsh.Source, width: usize) !?[]const u8 {
    const names = try hiddenNames(arena, source);
    desugar_expansion = true;
    desugar_names = names;
    defer {
        desugar_expansion = false;
        desugar_names = &.{};
    }
    return format(arena, source, width);
}

fn desugarName(name: []const u8) []const u8 {
    if (!desugar_expansion) return name;
    for (desugar_names) |entry| {
        if (std.mem.eql(u8, entry.hidden, name)) return entry.fresh;
    }
    return name;
}

fn freshHiddenName(arena: std.mem.Allocator, hidden: []const u8, taken: *std.StringHashMapUnmanaged(void)) ![]const u8 {
    var stem: std.ArrayList(u8) = .empty;
    for (hidden) |byte| {
        if (std.ascii.isAlphanumeric(byte) or byte == '_') try stem.append(arena, byte);
    }
    var start: usize = 0;
    while (start < stem.items.len and (std.ascii.isDigit(stem.items[start]) or stem.items[start] == '_')) start += 1;
    const base = if (start < stem.items.len) stem.items[start..] else "local";
    var suffix: usize = 1;
    while (true) : (suffix += 1) {
        const candidate = try std.fmt.allocPrint(arena, "{s}_{d}", .{ base, suffix });
        const entry = try taken.getOrPut(arena, candidate);
        if (!entry.found_existing) return candidate;
    }
}

fn hiddenNames(arena: std.mem.Allocator, source: zxsh.Source) ![]const HiddenName {
    const text = source.text[0..source.files[0].end];
    var taken: std.StringHashMapUnmanaged(void) = .empty;
    var index: usize = 0;
    while (index < text.len) {
        if (std.ascii.isAlphanumeric(text[index]) or text[index] == '_') {
            const start = index;
            while (index < text.len and (std.ascii.isAlphanumeric(text[index]) or text[index] == '_')) index += 1;
            try taken.put(arena, text[start..index], {});
        } else index += 1;
    }
    const hidden = [_][]const u8{ "%dest", "%delay", "%cap" };
    var names: std.ArrayList(HiddenName) = .empty;
    for (hidden) |name| {
        try names.append(arena, .{ .hidden = name, .fresh = try freshHiddenName(arena, name, &taken) });
    }
    return names.toOwnedSlice(arena);
}

/// Null when some syntax has no layout here, and when the text laid out is not
/// the program that was read or would be laid out differently again: a
/// formatter must never change what a file does.
pub fn format(arena: std.mem.Allocator, source: zxsh.Source, width: usize) !?[]const u8 {
    return formatFrom(arena, source, source, width);
}

/// Lays out `source`, an edited copy of the file `original`, as `format` does.
pub fn formatFrom(arena: std.mem.Allocator, original: zxsh.Source, source: zxsh.Source, width: usize) !?[]const u8 {
    const formatted = try layOut(arena, source, width) orelse return null;
    if (desugar_expansion or std.mem.eql(u8, formatted, original.text[0..original.files[0].end])) return formatted;
    const written: zxsh.Source = try .init(arena, source.files[0].path, formatted);
    if (!try sameProgram(arena, original, written)) return null;
    const again = try layOut(arena, written, width) orelse return null;
    return if (std.mem.eql(u8, formatted, again)) formatted else null;
}

fn sameProgram(arena: std.mem.Allocator, source: zxsh.Source, written: zxsh.Source) !bool {
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    const before = try zxsh.parser.parseFile(arena, source, source.files[0], 0, &diagnostics);
    const after = try zxsh.parser.parseFile(arena, written, written.files[0], 0, &diagnostics);
    if (diagnostics.has()) return false;
    // The tree leaves out some of what was written, such as the `..` of a
    // record pattern, so the text must match as well.
    const text = source.text[0..source.files[0].end];
    if (!std.mem.eql(u8, try essentials(arena, text), try essentials(arena, written.text))) return false;
    return (SameSyntax{ .a = source, .b = written }).equal([]const *ast.Stmt, before.stmts, after.stmts);
}

/// The characters of `text` that no layout may add, drop or move: all but line
/// breaks and spaces, commas, semicolons, grouping parentheses, the braces of a
/// block, the name repeated in `{a: a}`, the order of an effect list and the
/// spelling of string literals. The tree tells those apart.
fn essentials(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var kept: std.ArrayList(u8) = .empty;
    var at: usize = 0;
    var spaced = true;
    // Something not kept stands between the last kept character and this one.
    var parted = true;
    while (at < text.len) {
        const c = text[at];
        const continued = c == '\\' and at + 1 < text.len and text[at + 1] == '\n';
        if (std.ascii.isWhitespace(c) or continued) {
            spaced = true;
            parted = true;
            at += if (continued) 2 else 1;
            continue;
        }
        const last = if (kept.items.len == 0) '\n' else kept.items[kept.items.len - 1];
        if (c == '#' and (parted or last == '[')) {
            const end = std.mem.indexOfScalarPos(u8, text, at, '\n') orelse text.len;
            try kept.appendSlice(arena, std.mem.trimEnd(u8, text[at..end], " \t\r"));
            try kept.append(arena, '\n');
            at = end;
            continue;
        }
        if (std.mem.indexOfScalar(u8, ",;(){}", c) != null) {
            spaced = false;
            parted = true;
            at += 1;
            continue;
        }
        // `a b` is not `ab`, `first .a` is not `first.a`, and `run a ? == b` does
        // not parse as `run a? == b`.
        const joins = isWord(last) and (if (c == '.') at + 1 < text.len and isWord(text[at + 1]) and ofOperand(text[0..at]) else parted and isWord(c));
        if (joins or (spaced and c == '?' and !endsOperand(text[at + 1 ..]))) try kept.append(arena, ' ');
        spaced = false;
        parted = false;
        if (c == '"') {
            const literal = text[at..stringEnd(text, at)];
            // A plain string may be written raw, and a command word that is only
            // `"$name"` may be written `$name`.
            if (isRaw(text, at)) {
                kept.items.len -= 1;
                if (std.mem.endsWith(u8, kept.items, " ")) kept.items.len -= 1;
                try kept.append(arena, '"');
            } else if (variableOnly(literal)) |variable| {
                for (variable) |byte| try kept.appendSlice(arena, if (byte == '.') " ." else &.{byte});
            } else try kept.append(arena, '"');
            at += literal.len;
            continue;
        }
        if (c == '[') if (effectList(text[at + 1 ..])) |found| {
            var named = found.named.iterator();
            try kept.append(arena, '[');
            while (named.next()) |effect| try kept.print(arena, "{s} ", .{@tagName(effect)});
            try kept.append(arena, ']');
            at += found.len + 2;
            continue;
        };
        if (c == ':') if (repeatedName(text, at)) |end| {
            at = end;
            parted = true;
            continue;
        };
        // A postfix `if` is written `when`.
        if (std.mem.startsWith(u8, text[at..], "when") and (at == 0 or !isWord(text[at - 1])) and (at + 4 == text.len or !isWord(text[at + 4]))) {
            try kept.appendSlice(arena, "if");
            at += 4;
            continue;
        }
        try kept.append(arena, c);
        at += 1;
    }
    return kept.items;
}

/// Whether a `.` after `before` belongs to the word there, also on a line below.
fn ofOperand(before: []const u8) bool {
    const word = std.mem.trimEnd(u8, before, " \t\r\n\\");
    const gap = before[word.len..];
    return word.len != 0 and isWord(word[word.len - 1]) and (gap.len == 0 or std.mem.indexOfScalar(u8, gap, '\n') != null);
}

/// The end of the second `a` where `text` has `a: a` and its colon at `at`.
fn repeatedName(text: []const u8, at: usize) ?usize {
    var start = at;
    while (start > 0 and isWord(text[start - 1])) start -= 1;
    const name = text[start..at];
    if (name.len == 0 or (start > 0 and std.mem.indexOfScalar(u8, "\".$", text[start - 1]) != null)) return null;
    var next = at + 1;
    while (next < text.len and std.ascii.isWhitespace(text[next])) next += 1;
    if (!std.mem.startsWith(u8, text[next..], name)) return null;
    const end = next + name.len;
    const rest = std.mem.trimStart(u8, text[end..], " \t\r\n");
    return if (rest.len != 0 and (rest[0] == ',' or rest[0] == '}')) end else null;
}

/// The effects that `text` names before its first `]`, when it names nothing else.
fn effectList(text: []const u8) ?struct { named: std.EnumSet(ast.Effect), len: usize } {
    const len = std.mem.indexOfScalar(u8, text, ']') orelse return null;
    var named: std.EnumSet(ast.Effect) = .empty;
    var words = std.mem.tokenizeAny(u8, text[0..len], ", \t\r\n");
    while (words.next()) |word| named.insert(std.meta.stringToEnum(ast.Effect, word) orelse return null);
    return .{ .named = named, .len = len };
}

/// Whether nothing on the line continues the operand that ends before `rest`.
fn endsOperand(rest: []const u8) bool {
    const next = std.mem.trimStart(u8, rest, " \t\r");
    return next.len == 0 or std.mem.indexOfScalar(u8, "\n#,;)]}?", next[0]) != null;
}

fn stringEnd(text: []const u8, start: usize) usize {
    const quote: []const u8 = if (std.mem.startsWith(u8, text[start..], "\"\"\"")) "\"\"\"" else "\"";
    const raw = isRaw(text, start);
    var at = start + quote.len;
    while (at < text.len) {
        if (std.mem.startsWith(u8, text[at..], quote)) return at + quote.len;
        at += if (text[at] == '\\' and !raw) 2 else 1;
    }
    return text.len;
}

fn isRaw(text: []const u8, quote: usize) bool {
    return quote > 0 and text[quote - 1] == 'r' and (quote == 1 or !isWord(text[quote - 2]));
}

/// `$row.name` for the literal `"$row.name"`.
fn variableOnly(literal: []const u8) ?[]const u8 {
    if (literal.len < 4 or literal[1] != '$' or std.ascii.isDigit(literal[2])) return null;
    const text = literal[1 .. literal.len - 1];
    for (text[1..]) |c| if (!isWord(c) and c != '.') return null;
    return text;
}

fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

/// Compares two syntax trees by everything but where things stand.
const SameSyntax = struct {
    a: zxsh.Source,
    b: zxsh.Source,

    fn equal(self: SameSyntax, comptime T: type, a: T, b: T) bool {
        // Some patterns keep a name only as its span; longer spans hold layout.
        if (T == Span) {
            const x = stageName(self.a.slice(a));
            const y = stageName(self.b.slice(b));
            return !(isName(x) or isName(y)) or std.mem.eql(u8, x, y);
        }
        if (T == *ast.Expr or T == *const ast.Expr) {
            const x = withoutParens(a);
            const y = withoutParens(b);
            if (x.kind == .name and y.kind == .name and isItem(x.kind.name) and isItem(y.kind.name)) return true;
            return self.equal(ast.Expr.Kind, x.kind, y.kind) and
                self.equal(?ast.WaitUntilSugar, x.wait_until, y.wait_until) and
                (x.guarded_method_span == null) == (y.guarded_method_span == null) and
                x.stage_spread_parameter == y.stage_spread_parameter;
        }
        if (T == ast.Func and a.signal != null and b.signal != null) {
            // The name of a signal hook tells where it stands.
            var moved = b;
            moved.name = a.name;
            return self.equalFields(T, a, moved);
        }
        if (T == ast.BindingField and a.target == .name and b.target == .name)
            return std.mem.eql(u8, a.name, b.name) and std.mem.eql(u8, a.target.name orelse a.name, b.target.name orelse b.name);
        if (T == []const ast.Effect) return std.EnumSet(ast.Effect).initMany(a).eql(.initMany(b));
        if (T == ast.Word) {
            // `bare` only tells how a word of plain text was quoted.
            const plain = for (a.parts) |part| {
                if (part == .value) break false;
            } else true;
            return (!plain or a.bare == b.bare) and a.splice == b.splice and self.equal([]const ast.WordPart, a.parts, b.parts);
        }
        switch (@typeInfo(T)) {
            .pointer => |pointer| {
                if (pointer.size != .slice) return self.equal(pointer.child, a.*, b.*);
                if (pointer.child == u8) return std.mem.eql(u8, a, b);
                if (a.len != b.len) return false;
                for (a, b) |x, y| if (!self.equal(pointer.child, x, y)) return false;
                return true;
            },
            .optional => |optional| {
                if (a == null or b == null) return a == null and b == null;
                return self.equal(optional.child, a.?, b.?);
            },
            .array => |array| {
                for (a, b) |x, y| if (!self.equal(array.child, x, y)) return false;
                return true;
            },
            .@"struct" => return self.equalFields(T, a, b),
            .@"union" => |info| {
                if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
                inline for (info.field_names) |name| {
                    if (a == @field(std.meta.Tag(T), name)) return self.equal(@FieldType(T, name), @field(a, name), @field(b, name));
                }
                unreachable;
            },
            .void => return true,
            else => return a == b,
        }
    }

    fn equalFields(self: SameSyntax, comptime T: type, a: T, b: T) bool {
        // The item of a stage has a name, and a place, only between braces.
        const item = if (@hasField(T, "binding") and @FieldType(T, "binding") == []const u8) isItem(a.binding) and isItem(b.binding) else false;
        inline for (@typeInfo(T).@"struct".field_names) |name| {
            const named_item = comptime std.mem.eql(u8, name, "binding") or std.mem.eql(u8, name, "binding_span");
            if (!(named_item and item) and !self.equal(@FieldType(T, name), @field(a, name), @field(b, name))) return false;
        }
        return true;
    }

    fn isItem(name: []const u8) bool {
        return std.mem.eql(u8, name, ".") or std.mem.startsWith(u8, name, "\x00");
    }

    /// `sum` for the stage `sum()`.
    fn stageName(text: []const u8) []const u8 {
        return if (std.mem.endsWith(u8, text, "()")) text[0 .. text.len - 2] else text;
    }

    fn isName(text: []const u8) bool {
        if (text.len == 0) return false;
        for (text) |c| if (!isWord(c)) return false;
        return true;
    }

    fn withoutParens(expr: *const ast.Expr) *const ast.Expr {
        var inner = expr;
        while (inner.kind == .paren) inner = inner.kind.paren;
        return inner;
    }
};

fn layOut(arena: std.mem.Allocator, source: zxsh.Source, width: usize) !?[]const u8 {
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    const program = try zxsh.parser.parseFile(arena, source, source.files[0], 0, &diagnostics);
    if (diagnostics.has()) return null;
    const text = source.text[0..source.files[0].end];
    var output: std.Io.Writer.Allocating = .init(arena);
    var cursor: usize = 0;
    var previous_declaration = false;
    var previous_section = false;
    for (program.stmts) |statement| {
        if (statement.span.start < cursor) return null;
        const declaration = statement.kind == .func or statement.kind == .type_decl or (statement.kind == .let and statement.kind.let.exported);
        const section = isTopLevelSection(statement);
        const raw_trivia = text[cursor..statement.span.start];
        const leading = std.mem.trimStart(u8, raw_trivia, " \t\r\n");
        const trivia = if (cursor == 0 and std.mem.startsWith(u8, leading, "##!")) leading else raw_trivia;
        const attached_blank = std.mem.indexOfScalar(u8, trivia, '#') != null and std.mem.startsWith(u8, trivia, "\n");
        if (cursor != 0 and (previous_declaration or previous_section or declaration or section or std.mem.startsWith(u8, trivia, "\n")) and !attached_blank) try output.writer.writeByte('\n');
        if (!try writeTrivia(&output.writer, trivia)) return null;
        if (cursor == 0 and std.mem.startsWith(u8, trivia, "##!") and std.mem.endsWith(u8, trivia, "\n\n")) {
            try output.writer.writeByte('\n');
        }
        previous_declaration = declaration;
        previous_section = section;
        if (!try writeAfterTrivia(arena, &output.writer, source, statement, width, 0, trivia)) return null;
        const statement_end = statement.span.end;
        const line_end = std.mem.indexOfScalarPos(u8, text, statement_end, '\n') orelse text.len;
        const trailing = std.mem.trim(u8, text[statement_end..line_end], " \t\r");
        if (trailing.len != 0) {
            if (trailing[0] != '#') return null;
            try output.writer.print(" {s}", .{trailing});
        }
        try output.writer.writeByte('\n');
        cursor = @min(line_end + 1, text.len);
    }
    if (!try writeTrivia(&output.writer, text[cursor..])) return null;
    return output.written();
}

fn isTopLevelSection(statement: *const ast.Stmt) bool {
    return switch (statement.kind) {
        .@"if" => |branch| desugar_expansion or postfixGuard(branch) == null,
        .@"while", .@"for" => true,
        .expr => |expr| expr.kind == .scalar_match,
        else => false,
    };
}

fn writeEnvScope(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, scope: @FieldType(ast.Stmt.Kind, "env_scope"), width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (scope.kind == .tempdir) {
        try out.print("tempdir {s}", .{scope.name});
        if (scope.overlay) |at| {
            try out.writeAll(" at ");
            if (!try writeExpr(arena, out, source, at, width, indent)) return false;
        }
        try out.writeByte(' ');
        if (!try writeBranch(arena, out, source, scope.body, width, indent)) return false;
        if (scope.propagated) try out.writeByte('?');
        return true;
    }
    const overlay = scope.overlay orelse return false;
    const inner = if (overlay.kind == .paren) overlay.kind.paren else overlay;
    try out.writeAll(if (scope.kind == .cwd) "cd (" else "env (");
    if (!try writeExpr(arena, out, source, inner, width, indent)) return false;
    try out.writeAll(") ");
    if (!try writeBlock(arena, out, source, scope.body, width, indent, null)) return false;
    if (scope.propagated) try out.writeByte('?');
    return true;
}

fn writeStmt(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, statement: *const ast.Stmt, width: usize, indent: usize) std.Io.Writer.Error!bool {
    switch (statement.kind) {
        .let => |binding| {
            if (binding.pipeline_input) return false;
            const verb: []const u8 = if (binding.constant) "const" else if (binding.mutable) "var" else "let";
            if (binding.fields) |fields| {
                if (binding.name != null) return false;
                if (binding.exported) try out.writeAll("export ");
                try out.print("{s} ", .{verb});
                const target = bindingTargetSpan(source, statement, binding.value.span.start) orelse return false;
                if (containsComment(source.slice(target))) {
                    try out.writeAll(source.slice(target));
                } else if (!try writeBindingFields(arena, out, source, fields, target)) return false;
                if (binding.ty) |ty| try out.print(": {s}", .{source.slice(ty.span)});
                try out.writeAll(" = ");
                if (!try writeExpr(arena, out, source, binding.value, width, indent)) return false;
                return true;
            }
            const name = binding.name orelse if (std.mem.eql(u8, source.slice(binding.name_span), "_")) "_" else return false;
            if (binding.exported) try out.writeAll("export ");
            try out.print("{s} {s}", .{ verb, desugarName(name) });
            if (binding.ty) |ty| try out.print(": {s}", .{source.slice(ty.span)});
            try out.writeAll(" = ");
            if (binding.value.kind == .call) return writeExpr(arena, out, source, binding.value, width, indent);
            var flat: std.Io.Writer.Allocating = .init(arena);
            const value = if (binding.value.kind == .paren and binding.value.kind.paren.kind == .is_result) binding.value.kind.paren else binding.value;
            if (!try writeExpr(arena, &flat.writer, source, value, width, indent)) return false;
            const prefix_len = indent + verb.len + 1 + name.len + 3 +
                (if (binding.exported) @as(usize, 7) else 0) +
                (if (binding.ty) |ty| source.slice(ty.span).len + 2 else 0);
            const over_width = prefix_len + flat.written().len > width;
            if (value.wait_until == null and !containsComment(source.slice(value.span))) {
                if (value.kind == .record and over_width and value.kind.record.len != 0)
                    return writeRecord(arena, out, source, value, value.kind.record, width, indent, .expanded);
                if (value.kind == .pipeline and (over_width or hasStageBreak(source, value)))
                    return writePipeline(arena, out, source, value, width, indent, true);
                if (isBranchExpr(value) and (over_width or std.mem.indexOfScalar(u8, flat.written(), '\n') != null))
                    return writeBranchExpr(arena, out, source, value, width, indent, true);
            }
            if (value.kind == .list and value.kind.list.len != 0 and (over_width or hasListBreak(source, value)) and !containsComment(source.slice(value.span))) {
                return writeExpandedList(arena, out, source, value.kind.list, width, indent, false);
            } else if (binding.value.kind == .method and binding.value.kind.method.receiver.kind == .method and
                over_width)
            {
                if (!try writeCallChain(arena, out, source, binding.value, width, indent)) return false;
            } else try out.writeAll(flat.written());
        },
        .env_assign => |assignment| {
            try out.print("e\"{s}\" {s} ", .{ assignment.name, assignOpText(assignment.op) });
            return writeAssignedValue(arena, out, source, assignment.value, width, indent);
        },
        .assign => |assignment| {
            if (assignment.target) |target| {
                if (!try writeExpr(arena, out, source, target, width, indent)) return false;
            } else try out.writeAll(desugarName(assignment.name));
            try out.print(" {s} ", .{assignOpText(assignment.op)});
            return writeAssignedValue(arena, out, source, assignment.value, width, indent);
        },
        .@"if" => |branch| {
            if (branch.comprehension_filter != null) return false;
            if (postfixGuard(branch)) |guard| {
                if (desugar_expansion) return writeDesugaredPostfixGuard(arena, out, source, guard, branch.cond, width, indent);
                if (containsComment(source.slice(statement.span))) return false;
                if (!try writeStmt(arena, out, source, guard.statement, width, indent)) return false;
                try out.writeAll(if (guard.inverted) " unless " else " when ");
                if (!try writeExpr(arena, out, source, branch.cond, width, indent)) return false;
                return true;
            }
            if (!try writeIfStatement(arena, out, source, statement, width, indent)) return false;
        },
        .result_match => |m| {
            if (m.error_pattern != null or containsComment(source.slice(statement.span))) return false;
            try out.writeAll("match ");
            if (!try writeExpr(arena, out, source, m.value, width, indent)) return false;
            try out.writeAll(" {\n");
            const arm_indent = indent + 2;
            try out.splatByteAll(' ', arm_indent);
            try out.print("Ok({s}) => ", .{m.success_name});
            if (!try writeStmt(arena, out, source, m.success, width, arm_indent)) return false;
            try out.writeByte('\n');
            try out.splatByteAll(' ', arm_indent);
            if (m.error_binding) |binding| {
                try out.print("Err({s}) => ", .{binding.name});
            } else try out.writeAll("Err(_) => ");
            if (!try writeStmt(arena, out, source, m.failure, width, arm_indent)) return false;
            try out.writeByte('\n');
            try out.splatByteAll(' ', indent);
            try out.writeByte('}');
        },
        .assert => |assertion| {
            try out.writeAll("assert ");
            if (!try writeExpr(arena, out, source, assertion.cond, width, indent)) return false;
            if (assertion.message) |message| {
                try out.writeAll(", ");
                if (!try writeExpr(arena, out, source, message, width, indent)) return false;
            }
        },
        .expr => |expr| {
            if (expr.kind == .scalar_match) {
                if (!try writeScalarMatch(arena, out, source, expr, expr.kind.scalar_match, width, indent, .statement)) return false;
            } else if (!try writeExpr(arena, out, source, expr, width, indent)) return false;
        },
        .@"return" => |value| {
            try out.writeAll("return");
            if (value) |returned| {
                try out.writeByte(' ');
                if (!try writeExpr(arena, out, source, returned, width, indent)) return false;
            }
        },
        .exit => |value| {
            try out.writeAll("exit ");
            if (!try writeExpr(arena, out, source, value, width, indent)) return false;
        },
        .yield => |item| {
            if (containsComment(source.slice(statement.span))) return false;
            try out.writeAll("yield ");
            if (item.splice) try out.writeByte('@');
            if (!try writeExpr(arena, out, source, item.value, width, indent)) return false;
        },
        .guard => |guard| {
            if (desugar_expansion) {
                try out.writeAll("if ");
                if (!try writeExpr(arena, out, source, guard.cond, width, indent)) return false;
                try out.writeAll(" {} else ");
                return writeBrokenBlock(arena, out, source, guard.otherwise, width, indent);
            }
            try out.writeAll("guard ");
            if (!try writeExpr(arena, out, source, guard.cond, width, indent)) return false;
            try out.writeAll(" else ");
            if (!try writeBranch(arena, out, source, guard.otherwise, width, indent)) return false;
        },
        .@"fail" => |failure| {
            if (desugar_expansion) {
                try out.writeAll("return Err(");
                if (isFailVariant(source, failure)) {
                    if (!try writeExpr(arena, out, source, failure, width, indent)) return false;
                } else {
                    try out.writeAll("error.failure(");
                    if (!try writeExpr(arena, out, source, failure, width, indent)) return false;
                    try out.writeByte(')');
                }
                try out.writeByte(')');
                return true;
            }
            try out.writeAll("fail ");
            if (!try writeExpr(arena, out, source, failure, width, indent)) return false;
        },
        .deferred => |deferred| {
            try out.writeAll(if (deferred.on_error) "errdefer " else "defer ");
            if (deferred.body.deferred_call != .none and deferred.body.stmts.len == 1 and deferred.body.stmts[0].kind == .expr) {
                if (!try writeExpr(arena, out, source, deferred.body.stmts[0].kind.expr, width, indent)) return false;
            } else if (!try writeBranch(arena, out, source, deferred.body, width, indent)) return false;
        },
        .@"break" => try out.writeAll("break"),
        .break_value => |value| {
            try out.writeAll("break ");
            if (!try writeExpr(arena, out, source, value, width, indent)) return false;
        },
        .@"continue" => try out.writeAll("continue"),
        .@"for" => |iteration| {
            if (iteration.pipeline or iteration.comprehension != null) return false;
            try out.writeAll("for ");
            const head = iteration.head(desugar_expansion);
            if (head.index) |index| try out.print("{s}, ", .{index});
            if (!try writeForBinding(out, head.item)) return false;
            try out.writeAll(" in ");
            if (!try writeExpr(arena, out, source, head.source, width, indent)) return false;
            try out.writeByte(' ');
            if (!try writeBranch(arena, out, source, iteration.body, width, indent)) return false;
        },
        .@"while" => |iteration| {
            if (iteration.unconditional) {
                try out.writeAll("loop ");
            } else {
                try out.writeAll("while ");
                if (!try writeExpr(arena, out, source, iteration.cond, width, indent)) return false;
                try out.writeByte(' ');
            }
            if (!try writeBranch(arena, out, source, iteration.body, width, indent)) return false;
        },
        .type_decl => |declaration| {
            if (!try writeTypeDecl(arena, out, source, statement, declaration, width, indent)) return false;
        },
        .env_scope => |scope| if (!try writeEnvScope(arena, out, source, scope, width, indent)) return false,
        .if_let => |branch| {
            if (branch.continuation) {
                const failure = branch.otherwise orelse return false;
                if (desugar_expansion or branch.pattern != .present or branch.fields != null or failure.fallback_binding != null or
                    containsComment(source.text[statement.span.start..failure.span.start])) return false;
                try out.writeAll("guard let ");
                try out.writeAll(branch.name orelse "_");
                if (branch.ty) |ty| {
                    try out.writeAll(": ");
                    if (!try writeTypeExpr(arena, out, source, ty)) return false;
                }
                try out.writeAll(" = ");
                if (!try writeExpr(arena, out, source, branch.value, width, indent)) return false;
                try out.writeAll(" else ");
                return writeBranch(arena, out, source, failure, width, indent);
            }
            if (branch.otherwise == null or branch.fields != null or branch.ty != null) return false;
            // The parser makes such a branch for `while let`.
            if (branch.otherwise.?.span.start < branch.then.span.end) return false;
            if (containsComment(source.text[statement.span.start..branch.then.span.start]) or
                containsComment(source.text[branch.then.span.end..branch.otherwise.?.span.start])) return false;
            try out.writeAll("if let ");
            switch (branch.pattern) {
                .ok => {
                    if (branch.name == null) return false;
                    try out.print("Ok({s})", .{branch.name.?});
                },
                .list => |pattern| if (!try writeListPattern(arena, out, source, pattern, width, indent)) return false,
                else => return false,
            }
            try out.writeAll(" = ");
            if (!try writeExpr(arena, out, source, branch.value, width, indent)) return false;
            try out.writeByte(' ');
            if (!try writeBranch(arena, out, source, branch.then, width, indent)) return false;
            try out.writeAll(" else ");
            if (chainedCondition(source, branch.otherwise.?)) |next| {
                return brokenChain(source, statement) and try writeStmt(arena, out, source, next, width, indent);
            }
            const broken = std.mem.indexOfScalar(u8, source.slice(branch.then.span), '\n') != null;
            if (broken != (std.mem.indexOfScalar(u8, source.slice(branch.otherwise.?.span), '\n') != null)) return false;
            if (!try writeBranch(arena, out, source, branch.otherwise.?, width, indent)) return false;
        },
        .func => |function| {
            if (containsComment(source.text[function.span.start..function.body.span.start])) return false;
            if (function.signal != null) {
                try out.print("on {s}", .{source.slice(function.name_span)});
                if (function.pre_cancel_ms) |duration| try out.print(" --pre-cancel={d}ms", .{duration});
                try writeEffects(out, function.effects orelse return false);
                try out.writeByte(' ');
                return writeBlock(arena, out, source, function.body, width, indent, null);
            }
            if (function.kind == .@"test") {
                try out.writeAll("test ");
                try out.writeAll(function.name);
                if (function.effects) |effects| try writeEffects(out, effects);
                try out.writeByte(' ');
                return writeBlock(arena, out, source, function.body, width, indent, function.params);
            }
            if (function.exported) try out.writeAll("export ");
            const kind = if (function.cli) "cli" else @tagName(function.kind);
            try out.print("{s} {s}", .{ kind, function.name });
            for (function.cli_path) |part| try out.print(" {s}", .{part});
            try out.writeByte('(');
            var parameters: std.Io.Writer.Allocating = .init(arena);
            for (function.params, 0..) |param, index| {
                if (index != 0) try parameters.writer.writeAll(", ");
                if (!try writeParameter(arena, &parameters.writer, source, param, width, indent)) return false;
            }
            const prefix_len = outputColumn(out, indent);
            if (function.params.len > 1 and prefix_len + parameters.written().len + 1 > width) {
                try out.writeByte('\n');
                for (function.params) |param| {
                    try out.splatByteAll(' ', indent + 2);
                    if (!try writeParameter(arena, out, source, param, width, indent + 2)) return false;
                    try out.writeAll(",\n");
                }
                try out.splatByteAll(' ', indent);
            } else try out.writeAll(parameters.written());
            try out.writeByte(')');
            if (function.effects) |effects| try writeEffects(out, effects);
            if (function.ret) |ret| try out.print(" -> {s}", .{source.slice(ret.span)});
            if (function.cli_metadata) |metadata| {
                try out.writeAll(" with ");
                if (!try writeExpr(arena, out, source, metadata, width, indent)) return false;
            }
            try out.writeByte(' ');
            return writeBlock(arena, out, source, function.body, width, indent, null);
        },
        .use => |import| {
            try out.writeAll("use ");
            for (import.segments, 0..) |segment, i| {
                if (i != 0) try out.writeByte('.');
                try out.writeAll(segment);
            }
            if (!std.mem.eql(u8, import.alias, import.segments[import.segments.len - 1])) try out.print(" as {s}", .{import.alias});
        },
        .command => |command| {
            if (command.flush or command.redirects.len != 0) return false;
            var gap_cursor = statement.span.start;
            for (command.words) |word| {
                if (word.span.start < gap_cursor) return false;
                if (containsComment(source.text[gap_cursor..word.span.start])) return false;
                gap_cursor = word.span.end;
            }
            if (gap_cursor > statement.span.end or containsComment(source.text[gap_cursor..statement.span.end])) return false;
            const head_text = if (statement.command_head) |head| source.slice(head) else @tagName(command.kind);
            try out.writeAll(head_text);
            var column = indent + head_text.len;
            const prefix_len = (try writeCommandPrefix(arena, out, source, command, width, indent)) orelse return false;
            column += prefix_len;
            if (command.grouped) try out.writeAll(" (\n");
            for (command.words, 0..) |word, index| {
                const raw = source.slice(word.span);
                if (std.mem.indexOfScalar(u8, raw, '\n') != null) {
                    if (command.grouped) return false;
                    var multiline_part: std.Io.Writer.Allocating = .init(arena);
                    if (!try writeCommandWord(arena, &multiline_part.writer, source, word, width, indent)) return false;
                    if (!std.mem.eql(u8, multiline_part.written(), raw)) return false;
                    try out.writeByte(' ');
                    try out.writeAll(raw);
                    if (std.mem.lastIndexOfScalar(u8, raw, '\n')) |last_newline| {
                        column = indent + raw.len - last_newline - 1;
                    } else column += 1 + raw.len;
                    continue;
                }
                if (command.grouped) {
                    try out.splatByteAll(' ', indent + 2);
                    var grouped_part: std.Io.Writer.Allocating = .init(arena);
                    if (!try writeCommandWord(arena, &grouped_part.writer, source, word, width, indent + 2)) return false;
                    if (containsComment(raw) and !std.mem.eql(u8, grouped_part.written(), raw)) return false;
                    try out.writeAll(grouped_part.written());
                    try out.writeByte('\n');
                    continue;
                }
                var part: std.Io.Writer.Allocating = .init(arena);
                if (!try writeCommandWord(arena, &part.writer, source, word, width, indent)) return false;
                const text = part.written();
                if (containsComment(raw) and !std.mem.eql(u8, text, raw)) return false;
                if (index == 0) {
                    try out.writeByte(' ');
                    try out.writeAll(text);
                    column += 1 + text.len;
                    continue;
                }
                const last = index + 1 == command.words.len;
                const tail: usize = if (last) (if (command.try_operand != null) @as(usize, 2) else 0) else 2;
                const begins_line = followsLineContinuation(source.text[0..word.span.start]);
                const continuation = indent + 2;
                const next_column = column + 1 + text.len;
                if (begins_line or !(next_column + tail <= width or continuation + text.len + tail > width)) {
                    try out.writeAll(" \\\n");
                    try out.splatByteAll(' ', continuation);
                    try out.writeAll(text);
                    column = continuation + text.len;
                } else {
                    try out.writeByte(' ');
                    try out.writeAll(text);
                    column = next_column;
                }
            }
            if (command.grouped) {
                try out.splatByteAll(' ', indent);
                try out.writeByte(')');
            }
            if (command.try_operand != null) try out.writeAll(" ?");
        },
        else => return false,
    }
    return true;
}

const PostfixGuard = struct {
    statement: *const ast.Stmt,
    inverted: bool,
};

fn postfixGuard(branch: @FieldType(ast.Stmt.Kind, "if")) ?PostfixGuard {
    if (branch.comprehension_filter != null) return null;
    if (branch.otherwise) |fallback| {
        if (branch.then.stmts.len != 0) return null;
        switch (fallback) {
            .block => |block| {
                if (block.stmts.len != 1 or block.stmts[0].spelling != .postfix_guard) return null;
                return .{ .statement = block.stmts[0], .inverted = true };
            },
            .@"if" => return null,
        }
    }
    if (branch.then.stmts.len != 1 or branch.then.stmts[0].spelling != .postfix_guard) return null;
    return .{ .statement = branch.then.stmts[0], .inverted = false };
}

fn isFailVariant(source: zxsh.Source, failure: *const ast.Expr) bool {
    return switch (failure.kind) {
        .variant, .variant_payload => failure.span.start < source.text.len and source.text[failure.span.start] == '.',
        else => false,
    };
}

fn writeDesugaredPostfixGuard(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, guard: PostfixGuard, cond: *const ast.Expr, width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (!guard.inverted) {
        var flat: std.Io.Writer.Allocating = .init(arena);
        try flat.writer.writeAll("if ");
        if (!try writeExpr(arena, &flat.writer, source, cond, width, indent)) return false;
        try flat.writer.writeAll(" { ");
        if (!try writeStmt(arena, &flat.writer, source, guard.statement, width, indent)) return false;
        try flat.writer.writeAll(" }");
        const written = flat.written();
        if (std.mem.indexOfScalar(u8, written, '\n') == null and indent + written.len <= width and
            !containsComment(source.slice(guard.statement.span)))
        {
            try out.writeAll(written);
            return true;
        }
        try out.writeAll("if ");
        if (!try writeExpr(arena, out, source, cond, width, indent)) return false;
        try out.writeAll(" {\n");
        try out.splatByteAll(' ', indent + 2);
        if (!try writeStmt(arena, out, source, guard.statement, width, indent + 2)) return false;
        try out.writeByte('\n');
        try out.splatByteAll(' ', indent);
        try out.writeByte('}');
        return true;
    }
    try out.writeAll("if ");
    if (!try writeExpr(arena, out, source, cond, width, indent)) return false;
    try out.writeAll(" {} else {\n");
    try out.splatByteAll(' ', indent + 2);
    if (!try writeStmt(arena, out, source, guard.statement, width, indent + 2)) return false;
    try out.writeByte('\n');
    try out.splatByteAll(' ', indent);
    try out.writeByte('}');
    return true;
}

fn assignOpText(op: ast.AssignOp) []const u8 {
    return switch (op) {
        .set => "=",
        .add => "+=",
        .sub => "-=",
        .mul => "*=",
        .div => "/=",
        .rem => "%=",
    };
}

/// The condition after `else` when its block is written without braces.
fn chainedCondition(source: zxsh.Source, block: *const ast.Block) ?*const ast.Stmt {
    if (block.stmts.len != 1 or std.mem.startsWith(u8, source.slice(block.span), "{")) return null;
    return block.stmts[0];
}

/// Whether every branch of a conditional is written over several lines. One
/// that is not may have to be rewritten together with the others.
fn brokenChain(source: zxsh.Source, statement: *const ast.Stmt) bool {
    var current = statement;
    while (true) {
        const then, const otherwise: ?ast.Else = switch (current.kind) {
            .@"if" => |branch| .{ branch.then, branch.otherwise },
            .if_let => |branch| .{ branch.then, if (branch.otherwise) |block| .{ .block = block } else null },
            else => return false,
        };
        if (std.mem.indexOfScalar(u8, source.slice(then.span), '\n') == null) return false;
        switch (otherwise orelse return true) {
            .@"if" => |nested| current = nested,
            .block => |block| current = chainedCondition(source, block) orelse
                return std.mem.indexOfScalar(u8, source.slice(block.span), '\n') != null,
        }
    }
}

fn writeIfStatement(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, statement: *const ast.Stmt, width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (try ifFlat(arena, out, source, statement, width, indent)) return true;
    var current: ?*const ast.Stmt = statement;
    var first = true;
    while (current) |item| {
        const branch = item.kind.@"if";
        if (branch.comprehension_filter != null) return false;
        if (!first) try out.writeAll(" else ");
        try out.writeAll("if ");
        if (!try writeExpr(arena, out, source, branch.cond, width, indent)) return false;
        try out.writeByte(' ');
        if (!try writeBrokenBlock(arena, out, source, branch.then, width, indent)) return false;
        first = false;
        const fallback = branch.otherwise orelse return true;
        switch (fallback) {
            .block => |block| {
                try out.writeAll(" else ");
                return writeBrokenBlock(arena, out, source, block, width, indent);
            },
            .@"if" => |nested| {
                if (nested.kind != .@"if") {
                    if (!brokenChain(source, statement)) return false;
                    try out.writeAll(" else ");
                    return writeStmt(arena, out, source, nested, width, indent);
                }
                current = nested;
            },
        }
    }
    return true;
}

fn ifFlat(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, statement: *const ast.Stmt, width: usize, indent: usize) std.Io.Writer.Error!bool {
    var candidate: std.Io.Writer.Allocating = .init(arena);
    var current: ?*const ast.Stmt = statement;
    var first = true;
    while (current) |item| {
        if (item.kind != .@"if") return false;
        const branch = item.kind.@"if";
        if (branch.comprehension_filter != null) return false;
        if (!flatBlockCandidate(source, branch.then)) return false;
        if (!first) try candidate.writer.writeAll(" else ");
        try candidate.writer.writeAll("if ");
        if (!try writeExpr(arena, &candidate.writer, source, branch.cond, width, indent)) return false;
        try candidate.writer.writeByte(' ');
        if (!try writeBlock(arena, &candidate.writer, source, branch.then, width, indent, null)) return false;
        first = false;
        const fallback = branch.otherwise orelse break;
        switch (fallback) {
            .block => |block| {
                if (!flatBlockCandidate(source, block)) return false;
                try candidate.writer.writeAll(" else ");
                if (!try writeBlock(arena, &candidate.writer, source, block, width, indent, null)) return false;
                break;
            },
            .@"if" => |nested| current = nested,
        }
    }
    const written = candidate.written();
    if (std.mem.indexOfScalar(u8, written, '\n') != null) return false;
    if (indent + written.len > width) return false;
    try out.writeAll(written);
    return true;
}

fn flatBlockCandidate(source: zxsh.Source, block: *const ast.Block) bool {
    if (block.stmts.len != 1) return false;
    if (block.parameters.len != 0) return false;
    const raw = source.slice(block.span);
    return std.mem.indexOfScalar(u8, raw, '\n') == null and !containsComment(raw);
}

fn followsLineContinuation(before: []const u8) bool {
    var end = before.len;
    while (end > 0 and (before[end - 1] == ' ' or before[end - 1] == '\t')) end -= 1;
    if (end == 0 or before[end - 1] != '\n') return false;
    end -= 1;
    if (end > 0 and before[end - 1] == '\r') end -= 1;
    return end > 0 and before[end - 1] == '\\';
}

fn writeEffects(out: *std.Io.Writer, effects: []const ast.Effect) std.Io.Writer.Error!void {
    try out.writeAll(" [");
    var first = true;
    for ([_]ast.Effect{ .fs, .net, .process, .env, .time, .@"error", .io }) |kind| {
        for (effects) |effect| {
            if (effect != kind) continue;
            if (!first) try out.writeAll(", ");
            try out.writeAll(@tagName(effect));
            first = false;
        }
    }
    try out.writeByte(']');
}

fn writeParameter(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, param: ast.Param, width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (param.rest) try out.writeAll("...");
    try out.writeAll(param.name);
    if (param.ty) |ty| {
        if (ty.span.start != param.span.start) try out.print(": {s}", .{source.slice(ty.span)});
    }
    if (param.default) |value| {
        try out.writeAll(" = ");
        return writeExpr(arena, out, source, value, width, indent);
    }
    return true;
}

fn writeCommandWord(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, word: ast.Word, width: usize, indent: usize) std.Io.Writer.Error!bool {
    const raw = source.slice(word.span);
    if (word.parts.len == 1 and word.parts[0] == .value and std.mem.startsWith(u8, raw, "\"$")) {
        const value = word.parts[0].value;
        if ((value.kind == .name or value.kind == .field) and value.span.start == word.span.start + 2 and
            value.span.end + 1 == word.span.end and raw[raw.len - 1] == '"')
        {
            try out.writeAll(raw[1 .. raw.len - 1]);
            return true;
        }
    }
    if (word.parts.len == 1 and word.parts[0] == .value) {
        const value = word.parts[0].value;
        if (value.kind == .@"try" and (raw[0] == '(' or value.span.start == word.span.start)) {
            const operand = value.kind.@"try";
            if (operand.kind == .call or operand.kind == .method) {
                try out.writeByte('(');
                if (!try writeExpr(arena, out, source, value, width, indent)) return false;
                try out.writeByte(')');
                return true;
            }
        }
    }
    if (raw[0] == '(' and word.parts.len == 1 and word.parts[0] == .value) {
        const value = word.parts[0].value;
        switch (value.kind) {
            // A command word does not start with `b"`.
            .call, .method => if (chainRoot(value).kind != .bytes) {
                var formatted: std.Io.Writer.Allocating = .init(arena);
                if (try writeExpr(arena, &formatted.writer, source, value, width, indent)) {
                    try out.writeAll(formatted.written());
                    return true;
                }
            },
            .fstring => {
                try out.writeAll(source.slice(value.span));
                return true;
            },
            .string => {
                const literal = source.slice(value.span);
                if (literal[0] == '"') {
                    try out.writeByte('(');
                    var index: usize = 0;
                    while (index < literal.len) : (index += 1) {
                        if (literal[index] == '\\' and index + 1 < literal.len) {
                            if (literal[index + 1] != '$') try out.writeByte('\\');
                            index += 1;
                        }
                        try out.writeByte(literal[index]);
                    }
                    try out.writeByte(')');
                    return true;
                }
            },
            else => {},
        }
    }
    if (word.parts.len == 1 and word.parts[0] == .value and word.parts[0].value.kind == .fstring and
        word.parts[0].value.span.start == word.span.start) return writeDisplayWord(out, source, word.parts[0].value);
    try out.writeAll(raw);
    return true;
}

/// What the first method of a chain is called on.
fn chainRoot(expr: *const ast.Expr) *const ast.Expr {
    var root = expr;
    while (true) root = switch (root.kind) {
        .method => |method| method.receiver,
        .field => |field| field.target,
        .index => |index| index.target,
        else => return root,
    };
}

fn writeDisplayWord(out: *std.Io.Writer, source: zxsh.Source, display: *const ast.Expr) std.Io.Writer.Error!bool {
    var cursor = display.span.start;
    for (display.kind.fstring) |part| {
        if (part != .expr or part.expr.kind != .field) continue;
        const field = part.expr.kind.field;
        if (field.target.kind != .paren or field.target.kind.paren.kind != .record) continue;
        const group = field.target.span;
        const field_span = part.expr.span;
        try out.writeAll(source.text[cursor..group.start]);
        if (source.text[group.start - 1] == '{') try out.writeByte(' ');
        try out.writeAll(source.slice(field.target.kind.paren.span));
        try out.writeAll(source.text[group.end..field_span.end]);
        if (source.text[field_span.end] == '}') try out.writeByte(' ');
        cursor = field_span.end;
    }
    try out.writeAll(source.text[cursor..display.span.end]);
    return true;
}

fn writeAfterTrivia(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, statement: *const ast.Stmt, width: usize, indent: usize, trivia: []const u8) std.Io.Writer.Error!bool {
    if (!desugar_expansion) {
        var lines = std.mem.splitScalar(u8, trivia, '\n');
        while (lines.next()) |line| {
            const comment = std.mem.trimStart(u8, line, " \t\r");
            if (comment.len != 0 and comment[0] == '#' and std.mem.eql(u8, std.mem.trim(u8, comment[1..], " \t\r"), "fmt: skip")) {
                try out.writeAll(source.slice(statement.span));
                return true;
            }
        }
    }
    return writeStmt(arena, out, source, statement, width, indent);
}

fn writeTrivia(out: *std.Io.Writer, text: []const u8) !bool {
    var lines = std.mem.splitScalar(u8, text, '\n');
    var blank = false;
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (trimmed.len == 0) {
            blank = true;
            continue;
        }
        if (trimmed[0] != '#') return false;
        if (blank and line.ptr != text.ptr) try out.writeByte('\n');
        blank = false;
        try out.print("{s}\n", .{trimmed});
    }
    return true;
}

fn writeBranch(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, block: *const ast.Block, width: usize, indent: usize) std.Io.Writer.Error!bool {
    return writeBlock(arena, out, source, block, width, indent, null);
}

fn writeBlockParams(out: *std.Io.Writer, params: []const ast.Param) std.Io.Writer.Error!void {
    try out.writeAll(" |");
    for (params, 0..) |param, index| {
        if (index != 0) try out.writeAll(", ");
        try out.writeAll(param.name);
    }
    try out.writeByte('|');
}

fn writeBlockParameterSpans(out: *std.Io.Writer, source: zxsh.Source, params: []const Span) std.Io.Writer.Error!void {
    try out.writeAll(" |");
    for (params, 0..) |param, index| {
        if (index != 0) try out.writeAll(", ");
        try out.writeAll(source.slice(param));
    }
    try out.writeByte('|');
}

fn allSeparators(text: []const u8) bool {
    for (text) |byte| {
        if (byte != ';' and byte != ' ' and byte != '\t' and byte != '\r') return false;
    }
    return true;
}

fn writeGapTrivia(out: *std.Io.Writer, gap: []const u8, indent: usize, first: bool, next_is_stmt: bool) std.Io.Writer.Error!bool {
    var pos: usize = 0;
    var first_segment = true;
    var pending_blank = false;
    var emitted_comment = false;
    while (pos <= gap.len) {
        const maybe_newline = std.mem.indexOfScalarPos(u8, gap, pos, '\n');
        const line_end = maybe_newline orelse gap.len;
        const line = gap[pos..line_end];
        const terminates = maybe_newline != null;
        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (first_segment and first) {
            if (trimmed.len != 0) {
                if (trimmed[0] != '#') return false;
                try out.splatByteAll(' ', indent);
                try out.print("{s}\n", .{trimmed});
                emitted_comment = true;
            }
            first_segment = false;
        } else {
            first_segment = false;
            if (trimmed.len == 0) {
                if (terminates) pending_blank = true;
            } else {
                if (trimmed[0] != '#') return false;
                if (pending_blank and (emitted_comment or !first)) try out.writeByte('\n');
                try out.splatByteAll(' ', indent);
                try out.print("{s}\n", .{trimmed});
                emitted_comment = true;
                pending_blank = false;
            }
        }
        if (!terminates) break;
        pos = line_end + 1;
    }
    if (next_is_stmt and pending_blank and !emitted_comment and !first) try out.writeByte('\n');
    return true;
}

fn writeBlock(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, block: *const ast.Block, width: usize, indent: usize, params: ?[]const ast.Param) std.Io.Writer.Error!bool {
    return writeBlockMode(arena, out, source, block, width, indent, params, false);
}

fn writeBrokenBlock(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, block: *const ast.Block, width: usize, indent: usize) std.Io.Writer.Error!bool {
    return writeBlockMode(arena, out, source, block, width, indent, null, true);
}

fn writeBlockMode(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, block: *const ast.Block, width: usize, indent: usize, params: ?[]const ast.Param, force_broken: bool) std.Io.Writer.Error!bool {
    const raw = source.slice(block.span);
    const comment = containsComment(raw);
    const header_params = if (params) |items| items.len != 0 else false;
    const block_params: []const Span = if (params == null) block.parameters else &.{};
    const has_block_params = block_params.len != 0;
    if (block.stmts.len == 0 and !header_params and !has_block_params and !comment) {
        try out.writeAll(if (std.mem.startsWith(u8, raw, "(")) "()" else "{}");
        return true;
    }
    const multiline = force_broken or block.stmts.len > 1 or std.mem.indexOfScalar(u8, raw, '\n') != null or comment;
    if (!multiline) {
        const start = out.end;
        try out.writeByte('{');
        if (header_params) try writeBlockParams(out, params.?);
        if (has_block_params) try writeBlockParameterSpans(out, source, block_params);
        if (block.stmts.len == 1) {
            try out.writeByte(' ');
            if (!try writeStmt(arena, out, source, block.stmts[0], width, indent)) return false;
            try out.writeByte(' ');
        } else if (block.stmts.len > 1) return false;
        try out.writeByte('}');
        // A statement that takes several lines gets lines of its own.
        if (std.mem.indexOfScalar(u8, out.buffered()[start..], '\n') == null) return true;
        out.end = start;
    }
    try out.writeByte('{');
    if (header_params) try writeBlockParams(out, params.?);
    if (has_block_params) try writeBlockParameterSpans(out, source, block_params);
    if (block.stmts.len == 0) {
        try out.writeByte('\n');
        const close_pos = block.span.end - 1;
        if (close_pos > block.span.start + 1) {
            if (!try writeGapTrivia(out, source.text[block.span.start + 1 .. close_pos], indent + 2, true, false)) return false;
        }
        try out.splatByteAll(' ', indent);
        try out.writeByte('}');
        return true;
    }
    try out.writeByte('\n');
    var cursor: u32 = @intCast(block.span.start + 1);
    if (header_params or has_block_params) {
        var probe = cursor;
        while (probe < block.span.end and (source.text[probe] == ' ' or source.text[probe] == '\t')) probe += 1;
        if (probe < block.span.end and source.text[probe] == '|') {
            const close_pipe = std.mem.indexOfScalarPos(u8, source.text, probe + 1, '|') orelse return false;
            cursor = @intCast(close_pipe + 1);
        }
    }
    const inner_indent = indent + 2;
    var previous_multiline_if = false;
    for (block.stmts, 0..) |stmt, index| {
        if (stmt.span.start < cursor) return false;
        const gap = source.text[cursor..stmt.span.start];
        if (!try writeGapTrivia(out, gap, inner_indent, index == 0, true)) return false;
        const gap_blank = std.mem.indexOfScalar(u8, std.mem.trim(u8, gap, " \t\r"), '\n') != null;
        if (index > 0 and (block.stmts[index - 1].kind == .result_match or (block.stmts[index - 1].kind == .expr and block.stmts[index - 1].kind.expr.kind == .scalar_match)) and !gap_blank) try out.writeByte('\n');
        if (previous_multiline_if and !gap_blank) try out.writeByte('\n');
        try out.splatByteAll(' ', inner_indent);
        var statement_output: std.Io.Writer.Allocating = .init(arena);
        if (!try writeAfterTrivia(arena, &statement_output.writer, source, stmt, width, inner_indent, gap)) return false;
        try out.writeAll(statement_output.written());
        const previous_is_if = stmt.kind == .@"if" or (desugar_expansion and stmt.kind == .guard);
        previous_multiline_if = previous_is_if and std.mem.indexOfScalar(u8, statement_output.written(), '\n') != null;
        const line_end = std.mem.indexOfScalarPos(u8, source.text, stmt.span.end, '\n') orelse source.text.len;
        const close_pos = block.span.end - 1;
        const next_boundary: u32 = if (index + 1 < block.stmts.len) block.stmts[index + 1].span.start else close_pos;
        const same_line_next = next_boundary < line_end;
        const trailing_end = if (same_line_next)
            next_boundary
        else if (force_broken and close_pos < line_end)
            close_pos
        else
            line_end;
        if (trailing_end < stmt.span.end) return false;
        const trailing = std.mem.trim(u8, source.text[stmt.span.end..trailing_end], " \t\r");
        if (trailing.len != 0) {
            if (trailing[0] == '#') {
                try out.print(" {s}", .{trailing});
            } else {
                const hash = std.mem.indexOfScalar(u8, trailing, '#');
                const prefix = if (hash) |at| trailing[0..at] else trailing;
                if (!allSeparators(prefix)) return false;
                if (hash) |at| try out.print(" {s}", .{trailing[at..]});
            }
        }
        try out.writeByte('\n');
        cursor = if (same_line_next) next_boundary else @intCast(@min(line_end + 1, source.text.len));
    }
    const close_pos = block.span.end - 1;
    if (cursor < close_pos) {
        if (!try writeGapTrivia(out, source.text[cursor..close_pos], inner_indent, false, false)) return false;
    }
    try out.splatByteAll(' ', indent);
    try out.writeByte('}');
    return true;
}

fn writeEnumVariant(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, value: *const ast.TypeExpr, variant: []const u8, index: usize) std.Io.Writer.Error!bool {
    _ = arena;
    try out.writeAll(variant);
    if (value.variant_payloads) |payloads| if (index < payloads.len and payloads[index].len != 0) {
        try out.writeByte('(');
        for (payloads[index], 0..) |ty, j| {
            if (j != 0) try out.writeAll(", ");
            try out.writeAll(source.slice(ty.span));
        }
        try out.writeByte(')');
    };
    if (value.wire_values) |wire_values| if (index < wire_values.len) {
        try out.writeAll(" = ");
        if (index < value.wire_expressions.len) {
            try out.writeAll(source.slice(value.wire_expressions[index].span));
        } else try out.print("\"{s}\"", .{wire_values[index]});
    };
    return true;
}

fn writeRecordSchema(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, fields: []const ast.SchemaField, width: usize, indent: usize, prefix_width: usize) std.Io.Writer.Error!bool {
    const original_multiline = fields.len != 0 and blk: {
        const start = fields[0].span.start;
        const end = fields[fields.len - 1].span.end;
        break :blk std.mem.indexOfScalar(u8, source.text[start..end], '\n') != null;
    };
    var inline_writer: std.Io.Writer.Allocating = .init(arena);
    try inline_writer.writer.writeByte('{');
    for (fields, 0..) |field, index| {
        if (index != 0) try inline_writer.writer.writeAll(", ");
        try inline_writer.writer.print("{s}: ", .{field.name});
        if (!try writeTypeExpr(arena, &inline_writer.writer, source, field.ty)) return false;
        if (field.default) |default| {
            try inline_writer.writer.writeAll(" = ");
            if (!try writeExpr(arena, &inline_writer.writer, source, default, width, indent)) return false;
        }
    }
    try inline_writer.writer.writeByte('}');
    if (fields.len == 0 or (!original_multiline and fields.len < 8 and prefix_width + inline_writer.written().len <= width)) {
        try out.writeAll(inline_writer.written());
        return true;
    }
    try out.writeAll("{\n");
    for (fields) |field| {
        try out.splatByteAll(' ', indent + 2);
        try out.print("{s}: ", .{field.name});
        if (!try writeTypeExpr(arena, out, source, field.ty)) return false;
        if (field.default) |default| {
            try out.writeAll(" = ");
            if (!try writeExpr(arena, out, source, default, width, indent + 2)) return false;
        }
        try out.writeAll(",\n");
    }
    try out.splatByteAll(' ', indent);
    try out.writeByte('}');
    return true;
}

fn writeTypeExpr(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, ty: *const ast.TypeExpr) std.Io.Writer.Error!bool {
    if (ty.record != null or ty.error_variants.len != 0 or ty.module_contract != null or ty.callable_type != null) return false;
    if (ty.module) |module| {
        try out.writeAll(module);
        try out.writeByte('.');
    }
    try out.writeAll(ty.name);
    if (ty.args.len != 0) {
        try out.writeByte('[');
        for (ty.args, 0..) |arg, index| {
            if (index != 0) try out.writeAll(", ");
            if (!try writeTypeExpr(arena, out, source, arg)) return false;
        }
        try out.writeByte(']');
    }
    if (ty.optional) try out.writeByte('?');
    return true;
}

fn writeErrorVariants(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, variants: []const ast.ErrorVariant, indent: usize, multiline: bool) std.Io.Writer.Error!bool {
    for (variants, 0..) |variant, index| {
        if (index != 0) try out.writeAll(" |");
        if (multiline) {
            try out.writeByte('\n');
            try out.splatByteAll(' ', indent + 2);
        } else try out.writeByte(' ');
        try out.writeAll(variant.name);
        if (variant.fields.len != 0) {
            try out.writeByte('(');
            for (variant.fields, 0..) |field, field_index| {
                if (field_index != 0) try out.writeAll(", ");
                try out.print("{s}: ", .{field.name});
                if (!try writeTypeExpr(arena, out, source, field.ty)) return false;
            }
            try out.writeByte(')');
        }
        if (variant.facets.len != 0) {
            try out.writeAll(" : ");
            for (variant.facets, 0..) |facet, facet_index| {
                if (facet_index != 0) try out.writeAll(", ");
                try out.writeAll(facet);
            }
        }
    }
    return true;
}

fn writeTypeDecl(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, statement: *const ast.Stmt, declaration: @FieldType(ast.Stmt.Kind, "type_decl"), width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (declaration.value.variants) |variants| {
        if (containsComment(source.slice(statement.span))) {
            const raw = std.mem.trimEnd(u8, source.slice(statement.span), " \t\r\n");
            try out.writeAll(raw);
            return true;
        }
        if (declaration.exported) try out.writeAll("export ");
        if (declaration.nominal) try out.writeAll("nominal ");
        try out.writeAll("enum ");
        try out.writeAll(declaration.name);
        if (declaration.parameters.len != 0) {
            try out.writeByte('[');
            for (declaration.parameters, 0..) |parameter, index| {
                if (index != 0) try out.writeAll(", ");
                try out.writeAll(parameter);
            }
            try out.writeByte(']');
        }
        if (declaration.value.wire_values != null) try out.writeAll(": Str");
        var width_sum: usize = 0;
        for (variants, 0..) |variant, index| {
            var measure: std.Io.Writer.Allocating = .init(arena);
            if (!try writeEnumVariant(arena, &measure.writer, source, declaration.value, variant, index)) return false;
            width_sum += measure.written().len + 3;
        }
        const original_multiline = std.mem.indexOfScalar(u8, source.slice(declaration.value.span), '\n') != null;
        const multiline = variants.len >= 5 or (variants.len >= 3 and width_sum > 60) or (variants.len >= 3 and original_multiline);
        if (multiline) {
            try out.writeAll(" {\n");
            for (variants, 0..) |variant, index| {
                try out.splatByteAll(' ', 4);
                if (!try writeEnumVariant(arena, out, source, declaration.value, variant, index)) return false;
                try out.writeAll(",\n");
            }
            try out.writeByte('}');
        } else {
            try out.writeAll(" { ");
            for (variants, 0..) |variant, index| {
                if (index != 0) try out.writeAll(", ");
                if (!try writeEnumVariant(arena, out, source, declaration.value, variant, index)) return false;
            }
            try out.writeAll(" }");
        }
        return true;
    }
    const errors = declaration.value.error_variants;
    if (errors.len != 0) {
        if (containsComment(source.slice(statement.span))) {
            try out.writeAll(source.slice(statement.span));
            return true;
        }
        if (declaration.exported) try out.writeAll("export ");
        try out.print("error {s} =", .{declaration.name});
        var flat: std.Io.Writer.Allocating = .init(arena);
        if (!try writeErrorVariants(arena, &flat.writer, source, errors, indent, false)) return false;
        if (outputColumn(out, indent) + flat.written().len > width)
            return writeErrorVariants(arena, out, source, errors, indent, true);
        try out.writeAll(flat.written());
        return true;
    }
    if (declaration.value.module_contract != null or declaration.value.callable_type != null) return false;
    if (declaration.exported) try out.writeAll("export ");
    if (declaration.nominal) try out.writeAll("nominal ");
    try out.print("type {s}", .{declaration.name});
    if (declaration.parameters.len != 0) {
        try out.writeByte('[');
        for (declaration.parameters, 0..) |parameter, index| {
            if (index != 0) try out.writeAll(", ");
            try out.writeAll(parameter);
        }
        try out.writeByte(']');
    }
    try out.writeAll(" = ");
    if (declaration.value.record) |fields| {
        if (containsComment(source.slice(statement.span))) return false;
        var prefix_width = indent + 5 + declaration.name.len + 3;
        if (declaration.exported) prefix_width += 7;
        if (declaration.nominal) prefix_width += 8;
        if (declaration.parameters.len != 0) {
            prefix_width += 2 + 2 * (declaration.parameters.len - 1);
            for (declaration.parameters) |parameter| prefix_width += parameter.len;
        }
        return writeRecordSchema(arena, out, source, fields, width, indent, prefix_width);
    }
    if (!try writeTypeExpr(arena, out, source, declaration.value)) return false;
    if (declaration.bounds) |r| try out.print(" range {s}..{s}{s}", .{ source.slice(r.first), if (r.inclusive) "=" else "", source.slice(r.last) });
    return true;
}

pub fn canonicalArmBody(arena: std.mem.Allocator, source: zxsh.Source, expr: *const ast.Expr) std.Io.Writer.Error!?[]const u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    if (expr.kind == .block and expr.kind.block.stmts.len == 1 and
        !std.mem.startsWith(u8, source.slice(expr.span), "{"))
    {
        if (!try writeStmt(arena, &out.writer, source, expr.kind.block.stmts[0], std.math.maxInt(usize), 0)) return null;
    } else if (!try writeExpr(arena, &out.writer, source, expr, std.math.maxInt(usize), 0)) return null;
    return out.written();
}

fn outputColumn(out: *std.Io.Writer, indent: usize) usize {
    const line = out.buffered();
    return if (std.mem.lastIndexOfScalar(u8, line, '\n')) |pos| line.len - pos - 1 else indent + line.len;
}

fn writeAssignedValue(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, value: *const ast.Expr, width: usize, indent: usize) std.Io.Writer.Error!bool {
    var flat: std.Io.Writer.Allocating = .init(arena);
    if (!try writeExpr(arena, &flat.writer, source, value, width, indent)) return false;
    const over_width = outputColumn(out, indent) + flat.written().len > width;
    if ((over_width or (value.kind == .list and hasListBreak(source, value))) and value.wait_until == null and !containsComment(source.slice(value.span))) {
        if (value.kind == .list and value.kind.list.len != 0) return writeExpandedList(arena, out, source, value.kind.list, width, indent, false);
        if (isBranchExpr(value) or value.kind == .binary or value.kind == .paren)
            return writeExprMode(arena, out, source, value, width, indent, true);
    }
    try out.writeAll(flat.written());
    return true;
}

fn isBranchExpr(expr: *const ast.Expr) bool {
    return expr.kind == .if_expr or expr.kind == .scalar_match or expr.kind == .result_match_values;
}

fn writeBranchExpr(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, expr: *const ast.Expr, width: usize, indent: usize, broken: bool) std.Io.Writer.Error!bool {
    if (expr.kind == .scalar_match)
        return writeScalarMatch(arena, out, source, expr, expr.kind.scalar_match, width, indent, if (broken) .broken else .expression);
    if (expr.kind == .result_match_values) {
        const match = expr.kind.result_match_values;
        const raw = source.slice(expr.span);
        if (containsComment(raw)) return false;
        const multiline = broken or std.mem.indexOfScalar(u8, raw, '\n') != null;
        try out.writeAll("match ");
        if (!try writeExpr(arena, out, source, match.value, width, indent)) return false;
        try out.writeAll(" {");
        for (match.arms, 0..) |arm, i| {
            if (multiline) {
                try out.writeByte('\n');
                try out.splatByteAll(' ', indent + 2);
            } else try out.writeAll(if (i == 0) " " else ", ");
            try out.print("{s}({s}) => ", .{ if (arm.pattern == .ok) "Ok" else "Err", if (arm.binding) |binding| binding.name else "_" });
            if (!try writeExpr(arena, out, source, arm.value, width, if (multiline) indent + 2 else indent)) return false;
            if (multiline) try out.writeByte(',');
        }
        if (multiline) {
            try out.writeByte('\n');
            try out.splatByteAll(' ', indent);
        } else try out.writeByte(' ');
        try out.writeByte('}');
        return true;
    }
    const branch = expr.kind.if_expr;
    try out.writeAll("if ");
    if (!try writeExpr(arena, out, source, branch.cond, width, indent)) return false;
    try out.writeByte(' ');
    if (!try writeBlockMode(arena, out, source, branch.then, width, indent, null, broken)) return false;
    try out.writeAll(" else ");
    return writeBlockMode(arena, out, source, branch.otherwise, width, indent, null, broken);
}

fn writeScalarMatch(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, expr: *const ast.Expr, m: @FieldType(ast.Expr.Kind, "scalar_match"), width: usize, indent: usize, layout: enum { statement, expression, broken }) std.Io.Writer.Error!bool {
    if (m.pattern_condition or m.arms.len == 0) return false;
    const multiline = layout != .expression or std.mem.indexOfScalar(u8, source.slice(expr.span), '\n') != null;
    try out.writeAll("match ");
    if (!try writeExpr(arena, out, source, m.subject, width, indent)) return false;
    try out.writeAll(" {");
    var cursor = m.subject.span.end;
    for (m.arms, 0..) |arm, i| {
        const span = arm.arm_span orelse return false;
        if (span.start < cursor or arm.guard != null or
            (arm.constructor == null and (arm.facet != null or arm.error_fields != null or arm.error_literals.len != 0))) return false;
        const gap = source.text[cursor..span.start];
        if (multiline) {
            try out.writeByte('\n');
            if (!try writeArmComments(out, gap, indent + 2)) return false;
            try out.splatByteAll(' ', indent + 2);
        } else try out.writeAll(if (i == 0) " " else ", ");
        const pattern_end: u32 = if (arm.structural_pattern) |pattern| pattern.spanValue().end else if (arm.pattern) |pattern| pattern.span.end else if (arm.constructor) |constructor| constructor.span.end else span.start;
        if (pattern_end > arm.value.span.start or containsComment(source.text[pattern_end..arm.value.span.start])) return false;
        if (!try writeArmHead(arena, out, source, arm, width, indent + 2)) return false;
        try out.writeAll(" => ");
        const arm_indent = if (multiline) indent + 2 else indent;
        if (arm.value.wait_until != null) {
            try out.writeByte('(');
            if (!try writeExpr(arena, out, source, arm.value, width, arm_indent)) return false;
            try out.writeByte(')');
        } else if (arm.value.kind == .block) {
            const block = arm.value.kind.block;
            const explicit = std.mem.startsWith(u8, source.slice(block.span), "{");
            if ((!explicit and block.stmts.len != 0) or (block.stmts.len == 1 and block.stmts[0].kind == .assert and
                !containsComment(source.slice(block.span))))
            {
                if (block.stmts.len != 1 or !try writeStmt(arena, out, source, block.stmts[0], width, arm_indent)) return false;
            } else if (!try writeBranch(arena, out, source, block, width, arm_indent)) return false;
        } else if (!try writeExpr(arena, out, source, arm.value, width, arm_indent)) return false;
        if (multiline and layout != .statement) try out.writeByte(',');
        cursor = span.end;
    }
    if (multiline) {
        try out.writeByte('\n');
        if (!try writeArmComments(out, source.text[cursor..expr.span.end], indent + 2)) return false;
        try out.splatByteAll(' ', indent);
    } else try out.writeByte(' ');
    try out.writeByte('}');
    return true;
}

fn writeDesugaredAtomically(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, block: *const ast.Block, width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (!block.atomic_replacement or block.stmts.len != 5) return false;
    const destination = switch (block.stmts[0].kind) {
        .let => |binding| binding,
        else => return false,
    };
    const temporary = switch (block.stmts[1].kind) {
        .let => |binding| binding,
        else => return false,
    };
    const body_expr = switch (block.stmts[3].kind) {
        .expr => |expr| expr,
        else => return false,
    };
    if (body_expr.kind != .block) return false;
    const hidden = destination.name orelse return false;
    const temporary_name = temporary.name orelse return false;
    const destination_name = desugarName(hidden);
    const inner = indent + 2;
    try out.writeAll("{\n");
    try out.splatByteAll(' ', inner);
    try out.print("let {s}: Path = ", .{destination_name});
    if (!try writeExpr(arena, out, source, destination.value, width, inner)) return false;
    try out.writeByte('\n');
    try out.splatByteAll(' ', inner);
    try out.print("let {s}: Path = fs.temp_sibling({s})?\n", .{ temporary_name, destination_name });
    try out.splatByteAll(' ', inner);
    try out.print("defer {s}.remove(missing_ok: true)\n", .{temporary_name});
    try out.splatByteAll(' ', inner);
    if (!try writeBranch(arena, out, source, body_expr.kind.block, width, inner)) return false;
    try out.writeByte('\n');
    try out.splatByteAll(' ', inner);
    try out.print("{s}.rename(to: {s}, overwrite: true)?\n", .{ temporary_name, destination_name });
    try out.splatByteAll(' ', indent);
    try out.writeByte('}');
    return true;
}

fn writeExpr(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, expr: *const ast.Expr, width: usize, indent: usize) std.Io.Writer.Error!bool {
    return writeExprMode(arena, out, source, expr, width, indent, false);
}

fn writeExprMode(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, expr: *const ast.Expr, width: usize, indent: usize, break_tail: bool) std.Io.Writer.Error!bool {
    if (expr.wait_until) |sugar| {
        if (desugar_expansion) {
            const inner = indent + 2;
            const body_indent = indent + 4;
            const delay = desugarName("%delay");
            const cap = desugarName("%cap");
            try out.writeAll("{\n");
            try out.splatByteAll(' ', inner);
            switch (sugar.pace) {
                .none => try out.print("let {s}: Duration = 100ms", .{delay}),
                .every => |interval| {
                    try out.print("let {s}: Duration = ", .{delay});
                    if (!try writeExpr(arena, out, source, interval, width, indent)) return false;
                },
                .backoff => |range| {
                    try out.print("var {s}: Duration = ", .{delay});
                    if (!try writeExpr(arena, out, source, range.first, width, indent)) return false;
                    try out.writeByte('\n');
                    try out.splatByteAll(' ', inner);
                    try out.print("let {s}: Duration = ", .{cap});
                    if (!try writeExpr(arena, out, source, range.cap, width, indent)) return false;
                },
            }
            try out.writeByte('\n');
            try out.splatByteAll(' ', inner);
            try out.writeAll("(within ");
            if (!try writeExpr(arena, out, source, sugar.limit, width, indent)) return false;
            try out.writeAll(" {\n");
            try out.splatByteAll(' ', body_indent);
            try out.writeAll("while true {\n");
            try out.splatByteAll(' ', body_indent + 2);
            var condition: std.Io.Writer.Allocating = .init(arena);
            if (!try writeExpr(arena, &condition.writer, source, sugar.condition, width, body_indent + 2)) return false;
            if (std.mem.indexOfScalar(u8, condition.written(), '\n') != null) {
                try out.print("if {s} {{\n", .{condition.written()});
                try out.splatByteAll(' ', body_indent + 4);
                try out.writeAll("break\n");
                try out.splatByteAll(' ', body_indent + 2);
                try out.writeAll("}\n");
            } else try out.print("if {s} {{ break }}\n", .{condition.written()});
            try out.splatByteAll(' ', body_indent + 2);
            try out.print("time.sleep({s})\n", .{delay});
            if (sugar.pace == .backoff) {
                try out.splatByteAll(' ', body_indent + 2);
                try out.print("{s} = if {s} > {s} / 2 {{ {s} }} else {{ {s} * 2 }}\n", .{ delay, delay, cap, cap, delay });
            }
            try out.splatByteAll(' ', body_indent);
            try out.writeAll("}\n");
            try out.splatByteAll(' ', inner);
            try out.writeAll("})?\n");
            try out.splatByteAll(' ', indent);
            try out.writeByte('}');
            return true;
        }
        if (containsComment(source.slice(sugar.span))) return false;
        try out.writeAll("wait until ");
        if (!try writeExpr(arena, out, source, sugar.condition, width, indent)) return false;
        try out.writeAll(" within ");
        if (!try writeExpr(arena, out, source, sugar.limit, width, indent)) return false;
        switch (sugar.pace) {
            .none => {},
            .every => |interval| {
                try out.writeAll(" every ");
                if (!try writeExpr(arena, out, source, interval, width, indent)) return false;
            },
            .backoff => |range| {
                try out.writeAll(" backoff ");
                if (!try writeExpr(arena, out, source, range.first, width, indent)) return false;
                try out.writeAll("..");
                if (!try writeExpr(arena, out, source, range.cap, width, indent)) return false;
            },
        }
        return true;
    }
    if (containsComment(source.slice(expr.span))) {
        const expandable = switch (expr.kind) {
            .block, .recovery, .collect, .scalar_match => true,
            .pipeline, .if_expr => desugar_expansion,
            else => false,
        };
        if (!expandable) {
            try out.writeAll(source.slice(expr.span));
            return true;
        }
    }
    switch (expr.kind) {
        .record => |fields| if (!try writeRecord(arena, out, source, expr, fields, width, indent, .flat)) return false,
        .record_spread => |entries| if (!try writeRecordEntries(arena, out, source, expr, entries, width, indent, false)) return false,
        .record_update => |entries| if (!try writeRecordEntries(arena, out, source, expr, entries, width, indent, false)) return false,
        .if_expr, .scalar_match, .result_match_values => return writeBranchExpr(arena, out, source, expr, width, indent, break_tail),
        .aggregate_pipeline => |pipeline| {
            if (!try writeExpr(arena, out, source, pipeline.source, width, indent)) return false;
            try out.writeAll(" |> ");
            try out.writeAll(@tagName(pipeline.operator));
        },
        .value_loop => |body| {
            try out.writeAll("loop ");
            return writeBlock(arena, out, source, body, width, indent, null);
        },
        .parallel_pipeline => |pipeline| {
            if (!try writeExpr(arena, out, source, pipeline.source, width, indent)) return false;
            const callback = pipeline.callback;
            const body = callback.body;
            if (body.span.start < pipeline.stage.start or body.span.end > pipeline.stage.end) return false;
            const gap = source.text[pipeline.source.span.end..pipeline.stage.start];
            const broken = std.mem.indexOfScalar(u8, gap, '\n') != null and std.mem.indexOfScalar(u8, source.slice(body.span), '\n') != null;
            const stage_indent = if (broken) indent + 2 else indent;
            if (broken) {
                try out.writeByte('\n');
                try out.splatByteAll(' ', stage_indent);
            } else try out.writeByte(' ');
            try out.writeAll("|> ");
            try out.writeAll(std.mem.trimEnd(u8, source.text[pipeline.stage.start..body.span.start], " \t\r\n"));
            try out.writeByte(' ');
            if (callback.binding_span.start >= body.span.start and callback.binding_span.end <= body.span.end) {
                const params = [_]ast.Param{.{ .name = callback.binding, .span = callback.binding_span, .ty = null }};
                return writeBlock(arena, out, source, body, width, stage_indent, &params);
            }
            if (source.text[body.span.start] == '{') return writeBlock(arena, out, source, body, width, stage_indent, null);
            if (body.stmts.len != 1 or body.stmts[0].kind != .expr) return false;
            return writeExpr(arena, out, source, body.stmts[0].kind.expr, width, stage_indent);
        },
        .sort_pipeline => |pipeline| {
            if (!try writeExpr(arena, out, source, pipeline.source, width, indent)) return false;
            try out.print(" |> {s}", .{source.slice(pipeline.stage)});
        },
        .shape_pipeline => |pipeline| {
            const grouped = pipeline.source.kind == .pipeline or pipeline.source.kind == .shape_pipeline;
            if (grouped) try out.writeByte('(');
            if (!try writeExpr(arena, out, source, pipeline.source, width, indent)) return false;
            if (grouped) try out.writeByte(')');
            try out.writeAll(" |> ");
            if (pipeline.operator == .enumerate) {
                try out.writeAll("enumerate()");
            } else try out.writeAll(source.slice(pipeline.stage));
        },
        .map => |entries| if (!try writeMapLiteral(arena, out, source, expr, entries, width, indent)) return false,
        .map_collect => |rows| if (!try writeMapComprehension(arena, out, source, expr, rows, width, indent)) return false,
        .error_context => |context| {
            try out.writeAll("ctx ");
            if (!try writeExpr(arena, out, source, context.label, width, indent)) return false;
            try out.writeByte(' ');
            if (!try writeBlock(arena, out, source, context.body, width, indent, null)) return false;
        },
        .collect => |block| if (!try writeListComprehension(arena, out, source, expr, block, width, indent)) return false,
        .collect_stream => |source_expr| {
            if (!try writeExpr(arena, out, source, source_expr, width, indent)) return false;
            try out.writeAll(" |> collect()");
        },
        .if_let_expr => |branch| {
            if (branch.kind == .if_let and branch.kind.if_let.pattern_test and branch.kind.if_let.pattern == .list) {
                if (containsComment(source.slice(expr.span))) return false;
                if (!try writeExpr(arena, out, source, branch.kind.if_let.value, width, indent)) return false;
                try out.writeAll(" is ");
                if (!try writeListPattern(arena, out, source, branch.kind.if_let.pattern.list, width, indent)) return false;
            } else if (!try writeStmt(arena, out, source, branch, width, indent)) return false;
        },
        .is_result => |pattern| {
            if (containsComment(source.slice(expr.span))) return false;
            if (!try writeExpr(arena, out, source, pattern.value, width, indent)) return false;
            try out.print(" is {s}", .{source.slice(pattern.pattern)});
        },
        .recovery => |block| {
            const raw = source.slice(expr.span);
            if (!std.mem.startsWith(u8, source.slice(block.span), "{") or containsComment(raw)) return false;
            const multiline = std.mem.indexOfScalar(u8, raw, '\n') != null or block.stmts.len > 1;
            try out.writeAll("try {");
            for (block.stmts) |statement| {
                if (multiline) {
                    try out.writeByte('\n');
                    try out.splatByteAll(' ', indent + 2);
                } else try out.writeByte(' ');
                if (!try writeStmt(arena, out, source, statement, width, if (multiline) indent + 2 else indent)) return false;
            }
            if (block.stmts.len != 0) {
                if (multiline) {
                    try out.writeByte('\n');
                    try out.splatByteAll(' ', indent);
                } else try out.writeByte(' ');
            }
            try out.writeByte('}');
        },
        .retry_backoff => |retry| {
            if (containsComment(source.slice(expr.span))) return false;
            try out.writeAll("retry backoff ");
            if (!try writeExpr(arena, out, source, retry.first, width, indent)) return false;
            try out.writeAll("..");
            if (!try writeExpr(arena, out, source, retry.cap, width, indent)) return false;
            try out.writeAll(" within ");
            if (!try writeExpr(arena, out, source, retry.limit, width, indent)) return false;
            if (retry.selector_facet) |facet| {
                try out.print(" on (is {s})", .{facet});
            } else if (retry.selector) |selector| {
                try out.writeAll(" on (");
                if (!try writeExpr(arena, out, source, selector, width, indent)) return false;
                try out.writeByte(')');
            }
            try out.writeAll(" {");
            const multiline = retry.body.stmts.len > 1 or std.mem.indexOfScalar(u8, source.slice(retry.body.span), '\n') != null;
            for (retry.body.stmts) |statement| {
                if (multiline) {
                    try out.writeByte('\n');
                    try out.splatByteAll(' ', indent + 2);
                } else try out.writeByte(' ');
                if (!try writeStmt(arena, out, source, statement, width, if (multiline) indent + 2 else indent)) return false;
            }
            if (retry.body.stmts.len != 0) {
                if (multiline) {
                    try out.writeByte('\n');
                    try out.splatByteAll(' ', indent);
                } else try out.writeByte(' ');
            }
            try out.writeByte('}');
        },
        .retry_delays => |retry| {
            if (containsComment(source.slice(expr.span))) return false;
            try out.writeAll("retry ");
            if (!try writeExpr(arena, out, source, retry.delays, width, indent)) return false;
            if (retry.selector_facet) |facet| {
                try out.print(" on (is {s})", .{facet});
            } else if (retry.selector) |selector| {
                try out.writeAll(" on (");
                if (!try writeExpr(arena, out, source, selector, width, indent)) return false;
                try out.writeByte(')');
            }
            try out.writeAll(" {");
            const multiline = retry.body.stmts.len > 1 or std.mem.indexOfScalar(u8, source.slice(retry.body.span), '\n') != null;
            for (retry.body.stmts) |statement| {
                if (multiline) {
                    try out.writeByte('\n');
                    try out.splatByteAll(' ', indent + 2);
                } else try out.writeByte(' ');
                if (!try writeStmt(arena, out, source, statement, width, if (multiline) indent + 2 else indent)) return false;
            }
            if (retry.body.stmts.len != 0) {
                if (multiline) {
                    try out.writeByte('\n');
                    try out.splatByteAll(' ', indent);
                } else try out.writeByte(' ');
            }
            try out.writeByte('}');
        },
        .pipeline => return writePipeline(arena, out, source, expr, width, indent, false),
        .paren => |inner| {
            try out.writeByte('(');
            if (!try writeExprMode(arena, out, source, inner, width, indent, break_tail)) return false;
            try out.writeByte(')');
        },
        .string => |literal| {
            const text = source.slice(expr.span);
            const trimmed = std.mem.trimStart(u8, text, " \t\r\n");
            if (trimmed.len != 0 and trimmed[0] == 'r' or std.mem.indexOf(u8, text, "\"\"\"") != null) {
                try out.writeAll(text);
                return true;
            }
            if (isOneQuotedString(text) and countEscapedDollarMarkers(text) == std.mem.count(u8, literal, "$")) {
                try writeQuotedString(out, literal, text);
                return true;
            }
            try writeQuotedString(out, literal, null);
        },
        .env_string => |name| {
            if (std.mem.indexOfScalar(u8, name, '\n') != null) return false;
            try out.print("e\"{s}\"", .{name});
        },
        .bytes => |value| {
            try out.writeAll("b\"");
            for (value) |byte| {
                switch (byte) {
                    '\\' => try out.writeAll("\\\\"),
                    '"' => try out.writeAll("\\\""),
                    '\n' => try out.writeAll("\\n"),
                    '\r' => try out.writeAll("\\r"),
                    '\t' => try out.writeAll("\\t"),
                    0 => try out.writeAll("\\0"),
                    else => if (byte >= 0x21 and byte <= 0x7e or byte == ' ')
                        try out.writeByte(byte)
                    else
                        try out.print("\\x{x:0>2}", .{byte}),
                }
            }
            try out.writeByte('"');
        },
        .name => |name| {
            if (desugar_expansion and !std.mem.eql(u8, desugarName(name), name)) {
                try out.writeAll(desugarName(name));
            } else {
                const text = source.slice(expr.span);
                if (std.mem.indexOfScalar(u8, text, '\n') != null) return false;
                try out.writeAll(text);
            }
        },
        .path, .regex, .int, .uint, .float, .duration, .boolean, .null, .fstring, .fpath, .variant => {
            const text = source.slice(expr.span);
            if (std.mem.indexOfScalar(u8, text, '\n') != null and std.mem.indexOf(u8, text, "\"\"\"") == null) return false;
            try out.writeAll(text);
        },
        .spawn => |spawn| {
            try out.writeAll("spawn ");
            switch (spawn) {
                .plan => |plan| {
                    const target = if (plan.kind == .paren and plan.kind.paren.kind == .name and
                        !std.mem.eql(u8, plan.kind.paren.kind.name, "run")) plan.kind.paren else plan;
                    return writeExpr(arena, out, source, target, width, indent);
                },
                .run => |segments| {
                    for (segments, 0..) |segment, i| {
                        if (segment.kind != .plain_or_status) return false;
                        if (i != 0) try out.writeAll(" | ");
                        const status = std.mem.startsWith(u8, source.slice(segment.span), "run.status");
                        try out.writeAll(if (status) "run.status" else "run");
                        if (!try writeRunArguments(arena, out, source, segment.command, width, indent)) return false;
                    }
                },
            }
        },
        .wait => |target| {
            try out.writeAll("wait ");
            return writeExpr(arena, out, source, target, width, indent);
        },
        .run_capture => |run| {
            if (run.tail.len != 0 or run.captured or containsComment(source.slice(expr.span))) return false;
            const head = switch (run.form) {
                .status => "run.status",
                .text => "run.text",
                .bytes => "run.bytes",
                .capture_text => "run.capture --text",
                .capture_bytes => "run.capture --bytes",
            };
            try out.writeAll(head);
            return writeRunArguments(arena, out, source, run.command, width, indent);
        },
        .variant_payload => |payload| {
            if (containsComment(source.slice(expr.span))) return false;
            if (expr.span.start < source.text.len and source.text[expr.span.start] == '.') try out.writeByte('.');
            try out.print("{s}(", .{payload.name});
            var first = true;
            for (payload.args) |arg| {
                if (!first) try out.writeAll(", ");
                first = false;
                if (!try writeExpr(arena, out, source, arg, width, indent)) return false;
            }
            for (payload.named) |arg| {
                if (!first) try out.writeAll(", ");
                first = false;
                try out.print("{s}:", .{arg.name});
                if (arg.value.shorthand_span == null) {
                    try out.writeByte(' ');
                    if (!try writeExpr(arena, out, source, arg.value, width, indent)) return false;
                }
            }
            try out.writeByte(')');
        },
        .block => |block| {
            if (desugar_expansion and block.atomic_replacement) return writeDesugaredAtomically(arena, out, source, block, width, indent);
            if (expr.isValueCallPipeline()) {
                if (containsComment(source.slice(expr.span))) return false;
                if (!try writeExpr(arena, out, source, block.stmts[0].kind.let.value, width, indent)) return false;
                try out.writeAll(" |> ");
                if (!try writeExpr(arena, out, source, block.stmts[1].kind.expr, width, indent)) return false;
                return true;
            }
            if (block.comprehension or block.excluded_effects.len != 0 or block.excess_parameter != null) return false;
            return writeBlock(arena, out, source, block, width, indent, null);
        },
        .list => |items| {
            if (containsComment(source.slice(expr.span))) return false;
            try out.writeByte('[');
            if (!try writeItems(arena, out, source, items, width, indent)) return false;
            try out.writeByte(']');
        },
        .spread => |spread| {
            try out.writeByte('@');
            if (!try writeExpr(arena, out, source, spread, width, indent)) return false;
        },
        .binary => |binary| {
            if (!try writeExpr(arena, out, source, binary.lhs, width, indent)) return false;
            try out.print(" {s} ", .{binary.op.text()});
            if (binary.op == .fallback and binary.rhs.kind == .block) {
                const block = binary.rhs.kind.block;
                if (block.fallback_binding) |binding| if (binding.span.start > block.span.start and binding.span.end <= block.span.end) {
                    const params = [_]ast.Param{.{ .name = binding.name, .span = binding.span, .ty = null }};
                    if (!try writeBlock(arena, out, source, block, width, indent, &params)) return false;
                    return true;
                };
            }
            if (!try writeExprMode(arena, out, source, binary.rhs, width, indent, break_tail)) return false;
        },
        .unary => |unary| {
            try out.writeAll(if (unary.op == .neg) "-" else "! ");
            if (!try writeExpr(arena, out, source, unary.operand, width, indent)) return false;
        },
        .call => |call| {
            if (call.named.len != 0) {
                if (containsComment(source.slice(expr.span))) {
                    try out.writeAll(source.slice(expr.span));
                    return true;
                }
                try out.print("{s}(", .{call.callee});
                const first = if (call.args.len != 0) call.args[0].span else call.named[0].span;
                const expanded = std.mem.indexOfScalar(u8, source.text[call.callee_span.end..first.start], '\n') != null;
                const arg_indent = if (expanded) indent + 2 else indent;
                if (expanded) {
                    try out.writeByte('\n');
                    for (call.args) |arg| {
                        try out.splatByteAll(' ', arg_indent);
                        if (!try writeExpr(arena, out, source, arg, width, arg_indent)) return false;
                        try out.writeAll(",\n");
                    }
                } else if (!try writeItems(arena, out, source, call.args, width, indent)) return false;
                for (call.named, 0..) |arg, i| {
                    if (expanded) {
                        try out.splatByteAll(' ', arg_indent);
                    } else if (i != 0 or call.args.len != 0) try out.writeAll(", ");
                    try out.print("{s}:", .{arg.name});
                    if (arg.value.shorthand_span == null) {
                        try out.writeByte(' ');
                        if (!try writeExpr(arena, out, source, arg.value, width, arg_indent)) return false;
                    }
                    if (expanded) try out.writeAll(",\n");
                }
                if (expanded) try out.splatByteAll(' ', indent);
                try out.writeByte(')');
                return true;
            }
            if (containsComment(source.slice(expr.span))) return false;
            try out.print("{s}(", .{call.callee});
            return writeArguments(arena, out, source, call.args, call.callee_span.end, expr.span.end, width, indent);
        },
        .field => |field| {
            if (!isImplicitItem(source, field.target)) {
                if (!try writeExpr(arena, out, source, field.target, width, indent)) return false;
            }
            if (field.access == .guarded) try out.writeByte('?');
            try out.print(".{s}", .{field.name});
        },
        .index => |index| {
            if (!try writeExpr(arena, out, source, index.target, width, indent)) return false;
            if (index.access == .guarded) try out.writeByte('?');
            try out.writeByte('[');
            if (!try writeExpr(arena, out, source, index.index, width, indent)) return false;
            try out.writeByte(']');
        },
        .slice => |slice| {
            if (!try writeExpr(arena, out, source, slice.target, width, indent)) return false;
            if (slice.access == .guarded) try out.writeByte('?');
            try out.writeByte('[');
            if (slice.start) |start| if (!try writeExpr(arena, out, source, start, width, indent)) return false;
            try out.writeAll("..");
            if (slice.end) |end| if (!try writeExpr(arena, out, source, end, width, indent)) return false;
            try out.writeByte(']');
        },
        .method => |call| {
            if (containsComment(source.slice(expr.span))) return false;
            if (call.pipeline_count and !desugar_expansion) {
                if (!try writeExpr(arena, out, source, call.receiver, width, indent)) return false;
                try out.writeAll(" |> count()");
                return true;
            }
            var flat: std.Io.Writer.Allocating = .init(arena);
            if (!isImplicitItem(source, call.receiver)) {
                if (!try writeReceiver(arena, &flat.writer, source, call, width, indent)) return false;
            }
            try flat.writer.print(".{s}(", .{call.name});
            if (takesSchema(call)) {
                if (!try writeExpr(arena, &flat.writer, source, call.args[0], width, indent)) return false;
                try out.print("{s})", .{flat.written()});
                return true;
            }
            if (call.named.len == 0 and call.args.len == 1 and layoutArgument(call.args[0])) {
                try out.writeAll(flat.written());
                return writeArguments(arena, out, source, call.args, call.name_span.end, expr.span.end, width, indent);
            }
            if (!try writeInlineArgs(arena, &flat.writer, source, call.args, call.named, width, indent)) return false;
            try flat.writer.writeByte(')');
            const original_multiline = std.mem.indexOfScalar(u8, source.text[call.name_span.end..expr.span.end], '\n') != null;
            if (!original_multiline and std.mem.indexOfScalar(u8, flat.written(), '\n') == null and indent + flat.written().len <= width) {
                try out.writeAll(flat.written());
                return true;
            }
            if (call.receiver.kind == .method) {
                var chain: std.Io.Writer.Allocating = .init(arena);
                if (try writeCallChain(arena, &chain.writer, source, expr, width, indent)) {
                    try out.writeAll(chain.written());
                    return true;
                }
            }
            if (!isImplicitItem(source, call.receiver)) {
                if (!try writeReceiver(arena, out, source, call, width, indent)) return false;
            }
            try out.print(".{s}(\n", .{call.name});
            const arg_indent = indent + 2;
            for (call.args) |arg| {
                try out.splatByteAll(' ', arg_indent);
                if (!try writeExpr(arena, out, source, arg, width, arg_indent)) return false;
                try out.writeAll(",\n");
            }
            for (call.named) |arg| {
                try out.splatByteAll(' ', arg_indent);
                try out.print("{s}:", .{arg.name});
                if (arg.value.shorthand_span == null) {
                    try out.writeByte(' ');
                    if (!try writeExpr(arena, out, source, arg.value, width, arg_indent)) return false;
                }
                try out.writeAll(",\n");
            }
            try out.splatByteAll(' ', indent);
            try out.writeByte(')');
        },
        .@"try" => |inner| {
            if (inner.kind == .method and inner.kind.method.conversion) {
                const conversion = inner.kind.method;
                const target = source.slice(conversion.conversion_target.?.span);
                if (containsComment(source.slice(expr.span))) return false;
                if (!try writeExpr(arena, out, source, conversion.receiver, width, indent)) return false;
                try out.print(" as {s}", .{target});
                return true;
            }
            if (!try writeExpr(arena, out, source, inner, width, indent)) return false;
            if (inner.kind == .run_capture) try out.writeByte(' ');
            if (inner.kind == .spawn and inner.kind.spawn == .run) {
                const tail = std.mem.trimStart(u8, source.text[expr.span.end..], " \t\r");
                if (tail.len == 0 or std.mem.indexOfScalar(u8, "\n;#}", tail[0]) != null) try out.writeByte(' ');
            }
            try out.writeByte('?');
        },
        .scope => |scope| {
            if (scope.kind != .env_scope) return false;
            if (!try writeEnvScope(arena, out, source, scope.kind.env_scope, width, indent)) return false;
        },
        .within_scope => |scope| {
            try out.writeAll("within ");
            if (!try writeExpr(arena, out, source, scope.limit, width, indent)) return false;
            try out.writeByte(' ');
            if (!try writeBranch(arena, out, source, scope.body, width, indent)) return false;
        },
        .schema_type => {
            const text = source.slice(expr.span);
            if (containsComment(text) or std.mem.indexOfScalar(u8, text, '\n') != null) return false;
            try out.writeAll(text);
        },
        .path_conversion, .text_conversion => |operand| {
            if (containsComment(source.slice(expr.span))) return false;
            if (!try writeExpr(arena, out, source, operand, width, indent)) return false;
            try out.writeAll(if (expr.kind == .path_conversion) " as Path" else " as Str");
        },
        .is_type => |is_type| {
            if (is_type.error_variant != null or is_type.pattern_span != null) return false;
            if (!try writeExpr(arena, out, source, is_type.value, width, indent)) return false;
            try out.writeAll(" is ");
            if (!try writeTypeExpr(arena, out, source, is_type.ty)) return false;
        },
        else => return false,
    }
    return true;
}

fn hasStageBreak(source: zxsh.Source, expr: *const ast.Expr) bool {
    if (expr.kind.pipeline.iterable.kind != .pipeline) return false;
    var current = expr;
    while (current.kind == .pipeline) {
        const stage = current.kind.pipeline;
        const start = stage.iterable.span.end;
        const end = if (stage.named_callback) |callback| callback.span.start else stage.body.span.start;
        if (start <= end and std.mem.indexOfScalar(u8, source.text[start..end], '\n') != null) return true;
        current = stage.iterable;
    }
    return false;
}

fn writePipeline(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, expr: *const ast.Expr, width: usize, indent: usize, broken: bool) std.Io.Writer.Error!bool {
    const pipeline = expr.kind.pipeline;
    if (pipeline.suffix != .none or (!desugar_expansion and containsComment(source.slice(expr.span)))) return false;
    if (broken and pipeline.iterable.kind == .pipeline and pipeline.iterable.wait_until == null) {
        if (!try writePipeline(arena, out, source, pipeline.iterable, width, indent, true)) return false;
    } else if (!try writeExpr(arena, out, source, pipeline.iterable, width, indent)) return false;
    if (broken) {
        try out.writeByte('\n');
        try out.splatByteAll(' ', indent + 2);
    } else try out.writeByte(' ');
    try out.writeAll("|> ");
    return writeStage(arena, out, source, pipeline, width, if (broken) indent + 2 else indent);
}

fn writeStage(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, pipeline: @FieldType(ast.Expr.Kind, "pipeline"), width: usize, indent: usize) std.Io.Writer.Error!bool {
    const stage_name = switch (pipeline.stage) {
        .each => "each",
        .tee => "tee",
        .map => "map",
        .where => "where",
        .flat_map => "flat-map",
        .any => "any",
        .all => "all",
    };
    try out.writeAll(stage_name);
    if (pipeline.named_callback) |callback| {
        try out.writeByte('(');
        if (!try writeExpr(arena, out, source, callback, width, indent)) return false;
        try out.writeByte(')');
        return true;
    }
    try out.writeByte(' ');
    const body = pipeline.body;
    const explicit = pipeline.binding_span.start >= body.span.start and pipeline.binding_span.end <= body.span.end;
    if (!explicit and body.parameters.len == 0 and body.stmts.len == 1 and body.stmts[0].kind == .expr and
        !(std.mem.startsWith(u8, source.slice(body.span), "{") and containsImplicitMembership(body.stmts[0].kind.expr)))
    {
        if (!try writeExpr(arena, out, source, body.stmts[0].kind.expr, width, indent)) return false;
    } else if (explicit) {
        const params = [_]ast.Param{.{ .name = pipeline.binding, .span = pipeline.binding_span, .ty = null }};
        if (!try writeBlock(arena, out, source, body, width, indent, &params)) return false;
    } else if (!try writeBlock(arena, out, source, body, width, indent, null)) return false;
    return true;
}

fn isOneQuotedString(text: []const u8) bool {
    const inner = if (text.len >= 2 and text[0] == '"' and text[text.len - 1] == '"') text[1 .. text.len - 1] else return false;
    var escaped = false;
    for (inner) |byte| {
        if (byte == '\\') {
            escaped = !escaped;
        } else if (byte == '"' and !escaped) {
            return false;
        } else escaped = false;
    }
    return !escaped;
}

fn utf8LengthAt(text: []const u8, index: usize) usize {
    if (index >= text.len) return 0;
    return std.unicode.utf8ByteSequenceLength(text[index]) catch 1;
}

const DollarEscapes = struct {
    raw: []const u8,
    index: usize = 0,

    fn next(self: *DollarEscapes) ?bool {
        while (self.index < self.raw.len) {
            const byte = self.raw[self.index];
            if (byte == '$') {
                self.index += 1;
                return false;
            }
            if (byte == '\\' and self.index + 1 < self.raw.len) {
                const escape = self.raw[self.index + 1 ..];
                var dollar_code = false;
                if (escape[0] == '$') {
                    dollar_code = true;
                } else if (escape[0] == 'x' and escape.len >= 3) {
                    dollar_code = (std.fmt.parseInt(u32, escape[1..3], 16) catch 0) == '$';
                } else if (std.mem.startsWith(u8, escape, "u{")) {
                    if (std.mem.indexOfScalar(u8, escape, '}')) |close| {
                        dollar_code = (std.fmt.parseInt(u32, escape[2..close], 16) catch 0) == '$';
                    }
                }
                self.index += 1 + utf8LengthAt(self.raw, self.index + 1);
                if (dollar_code) return true;
                continue;
            }
            self.index += utf8LengthAt(self.raw, self.index);
        }
        return null;
    }
};

fn countEscapedDollarMarkers(raw: []const u8) usize {
    var escapes: DollarEscapes = .{ .raw = raw };
    var count: usize = 0;
    while (escapes.next() != null) count += 1;
    return count;
}

fn isIdentifierStart(codepoint: u21) bool {
    return codepoint == '_' or (codepoint >= 'a' and codepoint <= 'z') or (codepoint >= 'A' and codepoint <= 'Z');
}

fn isInvisibleFormat(codepoint: u21) bool {
    return (codepoint >= 0x200b and codepoint <= 0x200f) or
        (codepoint >= 0x202a and codepoint <= 0x202e) or
        (codepoint >= 0x2060 and codepoint <= 0x2064) or
        (codepoint >= 0x2066 and codepoint <= 0x2069) or
        codepoint == 0xfeff;
}

fn isUnicodeWhitespace(codepoint: u21) bool {
    return (codepoint >= 0x09 and codepoint <= 0x0d) or codepoint == 0x20 or codepoint == 0x85 or
        codepoint == 0xa0 or codepoint == 0x1680 or (codepoint >= 0x2000 and codepoint <= 0x200a) or
        codepoint == 0x2028 or codepoint == 0x2029 or codepoint == 0x202f or codepoint == 0x205f or codepoint == 0x3000;
}

fn shouldEscapeDollar(next: ?u21) bool {
    const scalar = next orelse return false;
    return scalar == '{';
}

fn writeQuotedString(out: *std.Io.Writer, value: []const u8, original: ?[]const u8) std.Io.Writer.Error!void {
    try out.writeByte('"');
    var escapes: DollarEscapes = .{ .raw = original orelse "" };
    var index: usize = 0;
    while (index < value.len) {
        const length = utf8LengthAt(value, index);
        const slice = value[index .. index + length];
        const codepoint = std.unicode.utf8Decode(slice) catch 0xfffd;
        const next: ?u21 = if (index + length < value.len) blk: {
            const next_length = utf8LengthAt(value, index + length);
            break :blk std.unicode.utf8Decode(value[index + length .. index + length + next_length]) catch 0xfffd;
        } else null;
        var written_escape = false;
        if (codepoint == '$') {
            const marked = if (original != null) escapes.next() orelse false else false;
            written_escape = marked and next != null and isIdentifierStart(next.?);
        }
        switch (codepoint) {
            '\\' => try out.writeAll("\\\\"),
            '"' => try out.writeAll("\\\""),
            '$' => if (written_escape or shouldEscapeDollar(next)) try out.writeAll("\\$") else try out.writeByte('$'),
            '\n' => try out.writeAll("\\n"),
            '\r' => try out.writeAll("\\r"),
            '\t' => try out.writeAll("\\t"),
            0 => try out.writeAll("\\0"),
            else => if (codepoint == ' ' or !(codepoint < 0x20 or (codepoint >= 0x7f and codepoint <= 0x9f) or isUnicodeWhitespace(codepoint) or isInvisibleFormat(codepoint)))
                try out.writeAll(slice)
            else
                try out.print("\\u{{{x}}}", .{codepoint}),
        }
        index += length;
    }
    try out.writeByte('"');
}

fn writeInlineArgs(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, args: []const *ast.Expr, named: []const ast.NamedArg, width: usize, indent: usize) std.Io.Writer.Error!bool {
    var first = true;
    for (args) |arg| {
        if (!first) try out.writeAll(", ");
        first = false;
        if (!try writeExpr(arena, out, source, arg, width, indent)) return false;
    }
    for (named) |arg| {
        if (!first) try out.writeAll(", ");
        first = false;
        try out.print("{s}:", .{arg.name});
        if (arg.value.shorthand_span == null) {
            try out.writeByte(' ');
            if (!try writeExpr(arena, out, source, arg.value, width, indent)) return false;
        }
    }
    return true;
}

fn writeArmHead(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, arm: ast.ScalarMatchArm, width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (arm.constructor) |constructor| {
        try out.writeAll(source.slice(constructor.span));
        return true;
    }
    if (arm.type_pattern) |ty| {
        try out.print("{s} is ", .{if (arm.binding) |binding| binding.name else "_"});
        return writeTypeExpr(arena, out, source, ty);
    }
    const structural_multi = if (arm.structural_pattern) |pattern| switch (pattern) {
        .alternation => |alternation| alternation.patterns.len > 1,
        else => false,
    } else false;
    const grouped = structural_multi or (arm.alternatives.len != 0 and arm.alias != null);
    if (grouped) try out.writeByte('(');
    if (arm.structural_pattern) |pattern| {
        if (!try writeStructuralPattern(arena, out, source, pattern, width, indent)) return false;
    } else if (arm.pattern) |pattern| {
        // XSH reads a pattern on one line only.
        const one_line = std.math.maxInt(u32);
        if (!try writeExpr(arena, out, source, pattern, one_line, indent)) return false;
        for (arm.alternatives) |alternative| {
            try out.writeAll(" | ");
            if (!try writeExpr(arena, out, source, alternative, one_line, indent)) return false;
        }
    } else if (arm.binding) |binding| {
        try out.writeAll(binding.name);
    } else if (arm.wildcard) {
        const raw = source.slice(arm.arm_span orelse return false);
        try out.writeAll(if (std.mem.startsWith(u8, raw, "else")) "else" else "_");
    } else return false;
    if (grouped) try out.writeByte(')');
    if (arm.alias) |alias| try out.print(" as {s}", .{alias.name});
    return true;
}

fn writeListPattern(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, list: ast.ListPattern, width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (containsComment(source.slice(list.span))) {
        try out.writeAll(source.slice(list.span));
        return true;
    }
    try out.writeByte('[');
    for (list.elements, 0..) |element, index| {
        if (index != 0) try out.writeAll(", ");
        switch (element) {
            .literal => |literal| if (!try writeExpr(arena, out, source, literal, width, indent)) return false,
            .binding => |span| try out.writeAll(source.slice(span)),
            .discard => try out.writeByte('_'),
            .result => |nested| {
                try out.writeAll(if (nested.constructor.side == .ok) "Ok(" else "Err(");
                if (nested.binding) |span| try out.writeAll(source.slice(span)) else try out.writeByte('_');
                try out.writeByte(')');
            },
            .list => |nested| if (!try writeListPattern(arena, out, source, nested, width, indent)) return false,
        }
    }
    if (list.rest) {
        if (list.elements.len != 0) try out.writeAll(", ");
        try out.writeAll("..");
        if (list.tail) |tail| try out.writeAll(source.slice(tail.name));
    }
    try out.writeByte(']');
    return true;
}

fn writeStructuralPattern(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, pattern: ast.StructuralPattern, width: usize, indent: usize) std.Io.Writer.Error!bool {
    const pattern_span = pattern.spanValue();
    if (containsComment(source.slice(pattern_span))) {
        try out.writeAll(source.slice(pattern_span));
        return true;
    }
    switch (pattern) {
        .list => |list| if (!try writeListPattern(arena, out, source, list, width, indent)) return false,
        .record => |record| {
            try out.writeByte('{');
            for (record.fields, 0..) |field, index| {
                if (index != 0) try out.writeAll(", ");
                try out.print("{s}: ", .{field.name});
                if (!try writeExpr(arena, out, source, field.value, width, indent)) return false;
            }
            try out.writeByte('}');
        },
        .alternation => |alternation| {
            for (alternation.patterns, 0..) |alternative, index| {
                if (index != 0) try out.writeAll(" | ");
                if (!try writeStructuralPattern(arena, out, source, alternative, width, indent)) return false;
            }
        },
    }
    return true;
}

test "format preserves a multiline call with positional and named arguments" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const text =
        \\let command = make_command(
        \\  target,
        \\  args,
        \\  cwd: root,
        \\)
        \\
    ;
    const source = try zxsh.Source.init(arena.allocator(), "format.xsh", text);
    try std.testing.expectEqualStrings(text, (try format(arena.allocator(), source, 80)).?);
}

test "format keeps Unit literals distinct from empty braces and argument lists" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const source = try zxsh.Source.init(arena.allocator(), "format.xsh", "let a=Ok(())\nlet b=Ok()\nlet c=()\n");
    try std.testing.expectEqualStrings("let a = Ok(())\nlet b = Ok()\nlet c = ()\n", (try format(arena.allocator(), source, 80)).?);
}

test "format keeps pipeline stages, branches and command words stable" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const cases = [_]struct { input: []const u8, expected: []const u8 }{
        .{
            .input = "print (join(a,b)) (maybe?) (join(a,b)?)\nrun.text (tool()) (p.display()) . ?\n",
            .expected = "print join(a, b) (maybe?) (join(a, b)?)\nrun.text tool() p.display() . ?\n",
        },
        .{
            .input = "run.text true (f())?\nrun.text true f()?\nrun.text true (f().trim()) .hidden ?\n",
            .expected = "run.text true f() ?\nrun.text true (f()?)\nrun.text true f().trim() .hidden ?\n",
        },
        .{
            .input = "let ys=[\n# sélection\nx+1\nfor x in [1]\n# filtre\nif x>0\n]\n",
            .expected = "let ys = [\n  # sélection\n  x + 1\n  for x in [1]\n  # filtre\n  if x > 0\n]\n",
        },
        .{
            .input = "let n = tempdir dir { fs.files(dir)? |> count() }?\nlet m = values.len()\n",
            .expected = "let n = tempdir dir { fs.files(dir)? |> count() }?\nlet m = values.len()\n",
        },
        .{
            .input = "let doubled = [1, 2]\n|> par-map { |x|\nx*2\n}\n",
            .expected = "let doubled = [1, 2]\n  |> par-map { |x|\n    x * 2\n  }\n",
        },
        .{
            .input = "let batches = values |> batch(count: 2, max_argv: false)\nlet sorted = values |> sort(...{desc: true})\n",
            .expected = "let batches = values |> batch(count: 2, max_argv: false)\nlet sorted = values |> sort(...{desc: true})\n",
        },
        .{
            .input = "on TERM --pre-cancel=50ms [error, fs] {\n# hook\nprint \"stop\"\n}\nlet on=1\n",
            .expected = "on TERM --pre-cancel=50ms [fs, error] {\n  # hook\n  print \"stop\"\n}\n\nlet on = 1\n",
        },
        .{
            .input = "cli main(jobs: Int=4) [error, fs] { print $jobs }\n",
            .expected = "cli main(jobs: Int = 4) [fs, error] { print $jobs }\n",
        },
        .{
            .input = "let child=spawn run --cpumax=80 true ?\nlet code=wait child?\nlet jobs=[spawn run true ?,spawn run false ?]\nlet handle=spawn (plan)?\n",
            .expected = "let child = spawn run --cpumax=80 true ?\nlet code = wait child?\nlet jobs = [spawn run true?, spawn run false?]\nlet handle = spawn plan?\n",
        },
        .{
            .input = "let copied=run.bytes cat < b\"a\\0\\xff\" ?\n",
            .expected = "let copied = run.bytes cat < b\"a\\0\\xff\" ?\n",
        },
        .{
            .input = "let value = loop {\nbreak 4 when false\nbreak 5\n}\n",
            .expected = "let value = loop {\n  break 4 when false\n  break 5\n}\n",
        },
        .{
            .input = "print a\nexit 3 if true\nprint b\nprint c unless true\nprint d\n",
            .expected = "print a\nexit 3 when true\nprint b\nprint c unless true\nprint d\n",
        },
        .{
            .input = "let values = [\n1,\n2,\n]\n",
            .expected = "let values = [\n  1,\n  2,\n]\n",
        },
        .{
            .input = "let rows = [{meta: {name: \"short\"}}, {meta: {name: \"a long name that cannot fit on one line with its record\"}}]\n",
            .expected = "let rows = [\n  {\n    meta: {\n      name: \"short\",\n    },\n  },\n  {\n    meta: {\n      name: \"a long name that cannot fit on one line with its record\",\n    },\n  },\n]\n",
        },
        .{
            .input = "# fmt: skip\nlet raw=1+2 # top\nlet next=4\n",
            .expected = "# fmt: skip\nlet raw=1+2 # top\nlet next = 4\n",
        },
        .{
            .input = "proc run_it() {\n  # fmt: skip\n  let raw=1+2 # keep\n\n  let next=4\n}\n",
            .expected = "proc run_it() {\n  # fmt: skip\n  let raw=1+2 # keep\n\n  let next = 4\n}\n",
        },
        .{
            .input = "match value {\n  i is Int => print $i\n  _ is Null => print \"null\"\n  else => print \"other\"\n}\n",
            .expected = "match value {\n  i is Int => print $i\n  _ is Null => print \"null\"\n  else => print \"other\"\n}\n",
        },
        .{
            .input = "let text=run.text printf x ? # captured\ne\"OUT\"=text\n",
            .expected = "let text = run.text printf x ? # captured\ne\"OUT\" = text\n",
        },
        .{
            .input = "total += 1 + (if enabled { calculate(first, second) } else { fallback })\n",
            .expected = "total += 1 + (if enabled {\n  calculate(first, second)\n} else {\n  fallback\n})\n",
        },
        .{
            .input = "items = {[names[i]]: if enabled { calculate(first, second) } else { fallback } for i in range(3)}\n",
            .expected = "items = {\n  [names[i]]: if enabled {\n    calculate(first, second)\n  } else {\n    fallback\n  }\n  for i in range(3)\n}\n",
        },
        .{
            .input = "let kind = match value { File => .Binary\nelse => .File }\n",
            .expected = "let kind = match value {\n  File => .Binary,\n  else => .File,\n}\n",
        },
        .{
            .input = "error Trouble = Invalid(file: Path, message: Str) | Offline : Timeout\n",
            .expected = "error Trouble =\n  Invalid(file: Path, message: Str) |\n  Offline : Timeout\n",
        },
        .{
            .input = "let names = rows\n|> where .ok\n|> map .name\nlet valid = rows\n|> where .ok\n",
            .expected = "let names = rows\n  |> where .ok\n  |> map .name\nlet valid = rows |> where .ok\n",
        },
        .{
            .input = "let row = {type: 3, r\"a.b\": 4}\nprint \"$row.type\" \"keep $row.type\" \"\\$row.type\"\n",
            .expected = "let row = {type: 3, \"a.b\": 4}\nprint $row.type \"keep $row.type\" \"\\$row.type\"\n",
        },
        .{
            .input = "let row = {description: \"a long description\", enabled: true, count: 42}\n",
            .expected = "let row = {\n  description: \"a long description\",\n  enabled: true,\n  count: 42,\n}\n",
        },
        .{
            .input = "let choice = match true { else => { let code = 1; code } }\n",
            .expected = "let choice = match true {\n  else => {\n    let code = 1\n    code\n  },\n}\n",
        },
        .{
            .input = "let status = if ready and enabled { \"proceed\" } else { \"wait\" }\n",
            .expected = "let status = if ready and enabled {\n  \"proceed\"\n} else {\n  \"wait\"\n}\n",
        },
        .{
            .input = "let message = render(match result { Ok(text) => text, Err(_) => \"fallback\" })\n",
            .expected = "let message = render(\n  match result {\n    Ok(text) => text,\n    Err(_) => \"fallback\",\n  },\n)\n",
        },
    };
    for (cases) |case| {
        var text = case.input;
        for (0..2) |_| {
            const source = try zxsh.Source.init(arena.allocator(), "format.xsh", text);
            errdefer std.debug.print("{s}", .{case.input});
            text = (try format(arena.allocator(), source, 60)) orelse return error.TestUnexpectedResult;
            try std.testing.expectEqualStrings(case.expected, text);
        }
    }
}

test "format keeps `loop` and a schema argument as they parse" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    for ([_][2][]const u8{
        .{ "loop {\n  break  when n > 3\n}\n", "loop {\n  break when n > 3\n}\n" },
        .{ "let rows = json.decode(text)?.require(\n  List[Int]\n)?\n", "let rows = json.decode(text)?.require(List[Int])?\n" },
        .{
            "let page = rows.replace(first, with: second).trim().require(\n  release_gate.RunPage\n)?\n",
            "let page = rows.replace(first, with: second).trim().require(release_gate.RunPage)?\n",
        },
    }) |case| {
        const source = try zxsh.Source.init(arena.allocator(), "format.xsh", case[0]);
        try std.testing.expectEqualStrings(case[1], (try format(arena.allocator(), source, 60)) orelse return error.TestUnexpectedResult);
    }
}

test "format writes no text that is another program" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    for ([_][2][]const u8{
        .{ "print (1+2)\nprint \"$row.name\"", "print (1 + 2)\nprint $row.name\n" },
        .{ "f([1, 2]); g()\n", "f([\n  1,\n  2,\n])\ng()\n" },
        .{ "proc f() [error, fs] { exit 3 if ready }\n", "proc f() [fs, error] {\n  exit 3 when ready\n}\n" },
        .{ "let text = run.text printf x ?\n", "let text = (run.text printf x)?\n" },
        .{ "let a = \"\\u{0}\\x41\"\n", "let a = \"\\0A\"\n" },
        .{ "print \"a\"\non TERM [io] { print \"b\" }\n", "print   \"a\"\non TERM [io] { print \"b\" }\n" },
        .{ "let a = rows |> where { .n > 1 } |> sum()\n", "let a = rows |> where .n > 1 |> sum\n" },
        .{ "let {a: c, b: b} = row\n", "let {a: c, b} = row\n" },
        .{ "let a = name.trim()\n", "let a = name\n  .trim()\n" },
    }) |same| {
        errdefer std.debug.print("{s}{s}", .{ same[0], same[1] });
        const source = try zxsh.Source.init(allocator, "a.xsh", same[0]);
        try std.testing.expect(try sameProgram(allocator, source, try .init(allocator, "a.xsh", same[1])));
    }
    for ([_][2][]const u8{
        .{ "loop {}\n", "while loop {}\n" },
        .{ "f(1)\n", "f(2)\n" },
        .{ "f(a - (b - c))\n", "f(a - b - c)\n" },
        .{ "print \"a\"\n", "print \"b\"\n" },
        .{ "print a # why\n", "print a\n" },
        .{ "print a\nprint b\n", "print b\nprint a\n" },
        .{ "f(\"a b\")\n", "f(\"ab\")\n" },
        .{ "print a b\n", "print ab\n" },
        .{ "match v { {id: \"a\", ..} => f(); _ => g() }\n", "match v { {id: \"a\"} => f(); _ => g() }\n" },
        .{ "assert run.text cat < ${x}? == \"a\"\n", "assert run.text cat < ${x} ? == \"a\"\n" },
        .{ "let s = run true\n", "let s = run.status true\n" },
        .{ "f([a, b])\n", "f([b, a])\n" },
        .{ "return (\n  g()\n)\n", "return\n  g()\n" },
        .{ "let a = rows |> first .name\n", "let a = rows |> first.name\n" },
        .{ "let {a: c, b: b} = row\n", "let {a: c, b: d} = row\n" },
        .{ "print $a.b\n", "print $a .b\n" },
    }) |other| {
        errdefer std.debug.print("{s}{s}", .{ other[0], other[1] });
        const source = try zxsh.Source.init(allocator, "a.xsh", other[0]);
        try std.testing.expect(!try sameProgram(allocator, source, try .init(allocator, "a.xsh", other[1])));
    }
}

test "format keeps sole records and multiline strings stable inside calls" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const cases = [_]struct { input: []const u8, expected: []const u8 }{
        .{
            .input = "pure make() -> Record {\n  return wrap({name: \"demo\", enabled: true, description: \"long record\"})\n}\n",
            .expected = "pure make() -> Record {\n  return wrap({\n    name: \"demo\",\n    enabled: true,\n    description: \"long record\",\n  })\n}\n",
        },
        .{
            .input = "let rows = values.push({\nname: \"demo\",\nenabled: true,\n})\n",
            .expected = "let rows = values.push({\n  name: \"demo\",\n  enabled: true,\n})\n",
        },
        .{
            .input = "target.write(f\"\"\"hello {name}\n\"\"\")?\n",
            .expected = "target.write(f\"\"\"hello {name}\n\"\"\")?\n",
        },
        .{
            .input = "let result = outer(\n\"label\",\nreceive(\n\"\"\"hello\nworld\n\"\"\"\n),\n)\n",
            .expected = "let result = outer(\n  \"label\",\n  receive(\n    \"\"\"hello\nworld\n\"\"\",\n  ),\n)\n",
        },
        .{
            .input = "let count = consume([r\"\"\"(\n  raw payload\n\"\"\", \"other\"])\n",
            .expected = "let count = consume(\n  [\n    r\"\"\"(\n  raw payload\n\"\"\",\n    \"other\",\n  ],\n)\n",
        },
    };
    for (cases) |case| {
        var text = case.input;
        for (0..2) |_| {
            const source = try zxsh.Source.init(arena.allocator(), "format.xsh", text);
            errdefer std.debug.print("{s}", .{case.input});
            text = (try format(arena.allocator(), source, 60)) orelse return error.TestUnexpectedResult;
            try std.testing.expectEqualStrings(case.expected, text);
        }
    }
}

test "format expands a multiline record yielded by a list comprehension" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const text =
        \\let values = [{
        \\  name: "demo",
        \\  version: "1",
        \\} for item in items]
        \\
    ;
    const expected =
        \\let values = [
        \\  {
        \\    name: "demo",
        \\    version: "1",
        \\  }
        \\  for item in items
        \\]
        \\
    ;
    const source = try zxsh.Source.init(arena.allocator(), "format.xsh", text);
    try std.testing.expectEqualStrings(expected, (try format(arena.allocator(), source, 80)).?);
}

test "format keeps conversion operands and postfix grouping" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const text =
        \\let a = -(fields[0]   as   Int)
        \\let b = (fields[0] as Int).float()
        \\let c = try { raw   as   Path }
        \\let d = raw  as Str
        \\
    ;
    const expected =
        \\let a = -(fields[0] as Int)
        \\let b = (fields[0] as Int).float()
        \\let c = try { raw as Path }
        \\let d = raw as Str
        \\
    ;
    const source = try zxsh.Source.init(arena.allocator(), "format.xsh", text);
    try std.testing.expectEqualStrings(expected, (try format(arena.allocator(), source, 80)).?);
}

fn bindingTargetSpan(source: zxsh.Source, statement: *const ast.Stmt, value_start: u32) ?Span {
    var scan = lexer.Lexer.init(source.text, statement.span.start, value_start);
    var open: ?u32 = null;
    var depth: usize = 0;
    while (true) {
        const token = scan.next();
        if (token.tag == .eof) return null;
        if (open == null) {
            if (token.tag == .lbrace) {
                open = token.span.start;
                depth = 1;
            }
            continue;
        }
        switch (token.tag) {
            .lbrace => depth += 1,
            .rbrace => {
                depth -= 1;
                if (depth == 0) return .{ .start = open.?, .end = token.span.end };
            },
            else => {},
        }
    }
}

fn hasBindingRest(source: zxsh.Source, span: Span) bool {
    var scan = lexer.Lexer.init(source.text, span.start, span.end);
    var depth: usize = 0;
    while (true) {
        const token = scan.next();
        if (token.tag == .eof) return false;
        switch (token.tag) {
            .lbrace => depth += 1,
            .rbrace => if (depth != 0) {
                depth -= 1;
            },
            .dotdot => if (depth == 1) return true,
            else => {},
        }
    }
}

fn writeBindingFields(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, fields: []const ast.BindingField, span: Span) std.Io.Writer.Error!bool {
    try out.writeByte('{');
    for (fields, 0..) |field, index| {
        if (index != 0) try out.writeAll(", ");
        try out.writeAll(field.name);
        switch (field.target) {
            .name => |binding| {
                if (binding) |name| {
                    if (!std.mem.eql(u8, field.name, name)) try out.print(": {s}", .{name});
                } else try out.writeAll(": _");
            },
            .record => |nested| {
                try out.writeAll(": ");
                if (!try writeBindingFields(arena, out, source, nested, field.span)) return false;
            },
        }
    }
    if (hasBindingRest(source, span)) {
        if (fields.len != 0) try out.writeAll(", ");
        try out.writeAll("..");
    }
    try out.writeByte('}');
    return true;
}

const RunOptionPart = struct {
    name: []const u8,
    value: *const ast.Expr,
};

fn writeRunArguments(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, command: ast.Command, width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (command.flush or command.grouped or command.try_operand != null) return false;
    _ = (try writeCommandPrefix(arena, out, source, command, width, indent)) orelse return false;
    for (command.words) |word| {
        try out.writeByte(' ');
        if (!try writeCommandWord(arena, out, source, word, width, indent)) return false;
    }
    for (command.redirects) |redirect| {
        if (redirect.stream != .stdin or redirect.append or command.words.len == 0 or
            redirect.span.start < command.words[command.words.len - 1].span.end) return false;
        try out.writeAll(" < ");
        if (!try writeCommandWord(arena, out, source, redirect.target, width, indent)) return false;
    }
    return true;
}

fn writeCommandPrefix(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, command: ast.Command, width: usize, indent: usize) std.Io.Writer.Error!?usize {
    var options: [3]RunOptionPart = undefined;
    var count: usize = 0;
    if (command.timeout) |value| {
        options[count] = .{ .name = "timeout", .value = value };
        count += 1;
    }
    if (command.cpumax) |value| {
        options[count] = .{ .name = "cpumax", .value = value };
        count += 1;
    }
    if (command.accept) |value| {
        options[count] = .{ .name = "accept", .value = value };
        count += 1;
    }
    var index: usize = 1;
    while (index < count) : (index += 1) {
        const current = options[index];
        var slot = index;
        while (slot > 0 and current.value.span.start < options[slot - 1].value.span.start) : (slot -= 1) {
            options[slot] = options[slot - 1];
        }
        options[slot] = current;
    }
    var prefix: std.Io.Writer.Allocating = .init(arena);
    for (options[0..count]) |option| {
        try prefix.writer.print(" --{s}=", .{option.name});
        if (!try writeExpr(arena, &prefix.writer, source, option.value, width, indent)) return null;
    }
    for (command.overlays) |overlay| {
        try prefix.writer.print(" {s}=", .{overlay.name});
        if (!try writeCommandWord(arena, &prefix.writer, source, overlay.value, width, indent)) return null;
    }
    try out.writeAll(prefix.written());
    return prefix.written().len;
}

fn comprehensionYield(block: *const ast.Block) ?*const ast.Stmt {
    var current = block;
    while (true) {
        if (current.stmts.len != 1) return null;
        const statement = current.stmts[0];
        switch (statement.kind) {
            .yield => return statement,
            .@"for" => |loop| {
                if (loop.comprehension != .list) return null;
                current = loop.body;
            },
            .@"if" => |branch| {
                if (branch.comprehension_filter != .list or branch.otherwise != null) return null;
                current = branch.then;
            },
            else => return null,
        }
    }
}

const ComprehensionCounts = struct { total: usize, fors: usize };

fn comprehensionQualifierCounts(block: *const ast.Block, comprehension: ast.Comprehension) ?ComprehensionCounts {
    var current = block;
    var total: usize = 0;
    var fors: usize = 0;
    while (true) {
        if (current.stmts.len != 1) return null;
        const statement = current.stmts[0];
        switch (statement.kind) {
            .yield => return .{ .total = total, .fors = fors },
            .@"for" => |loop| {
                if (loop.comprehension != comprehension) return null;
                total += 1;
                fors += 1;
                current = loop.body;
            },
            .@"if" => |branch| {
                if (branch.comprehension_filter != comprehension or branch.otherwise != null) return null;
                total += 1;
                current = branch.then;
            },
            else => return null,
        }
    }
}

fn writeComprehensionQualifiers(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, block: *const ast.Block, width: usize, indent: usize, comprehension: ast.Comprehension, previous: ?*u32) std.Io.Writer.Error!bool {
    if (block.stmts.len != 1) return false;
    const statement = block.stmts[0];
    const operand = switch (statement.kind) {
        .yield => return true,
        .@"for" => |loop| loop.iterable,
        .@"if" => |branch| branch.cond,
        else => return false,
    };
    if (previous) |cursor| {
        if (cursor.* > operand.span.start) return false;
        try out.writeByte('\n');
        const gap = source.text[cursor.*..operand.span.start];
        if (containsComment(gap)) {
            var lex = lexer.Lexer.init(gap, 0, @intCast(gap.len));
            var token = lex.next();
            while (token.tag == .newline) token = lex.next();
            if (token.tag != .ident or containsComment(gap[token.span.start..])) return false;
            if (!try writeArmComments(out, gap[0..token.span.start], indent)) return false;
        }
        try out.splatByteAll(' ', indent);
        cursor.* = operand.span.end;
    } else try out.writeByte(' ');
    switch (statement.kind) {
        .@"for" => |loop| {
            if (loop.comprehension != comprehension) return false;
            try out.writeAll("for ");
            if (!try writeForBinding(out, loop.binding)) return false;
            try out.writeAll(" in ");
            if (!try writeExpr(arena, out, source, loop.iterable, width, indent)) return false;
            return writeComprehensionQualifiers(arena, out, source, loop.body, width, indent, comprehension, previous);
        },
        .@"if" => |branch| {
            if (branch.comprehension_filter != comprehension or branch.otherwise != null) return false;
            try out.writeAll("if ");
            if (!try writeExpr(arena, out, source, branch.cond, width, indent)) return false;
            return writeComprehensionQualifiers(arena, out, source, branch.then, width, indent, comprehension, previous);
        },
        else => return false,
    }
}

fn writeListComprehension(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, expr: *const ast.Expr, block: *const ast.Block, width: usize, indent: usize) std.Io.Writer.Error!bool {
    const statement = comprehensionYield(block) orelse return false;
    const item = statement.kind.yield;
    if (item.splice or statement == block.stmts[0]) return false;
    const counts = comprehensionQualifierCounts(block, .list) orelse return false;
    var flat: std.Io.Writer.Allocating = .init(arena);
    try flat.writer.writeByte('[');
    if (!try writeExpr(arena, &flat.writer, source, item.value, width, indent)) return false;
    if (!try writeComprehensionQualifiers(arena, &flat.writer, source, block, width, indent, .list, null)) return false;
    try flat.writer.writeByte(']');
    const multiline = std.mem.indexOfScalar(u8, source.slice(expr.span), '\n') != null or
        counts.fors != 1 or counts.total > 2 or indent + flat.written().len > width;
    if (!multiline) {
        try out.writeAll(flat.written());
        return true;
    }
    try out.writeAll("[\n");
    if (expr.span.start >= item.value.span.start) return false;
    if (!try writeArmComments(out, source.text[expr.span.start + 1 .. item.value.span.start], indent + 2)) return false;
    try out.splatByteAll(' ', indent + 2);
    if (item.value.kind == .record and std.mem.indexOfScalar(u8, source.slice(item.value.span), '\n') != null) {
        if (!try writeRecord(arena, out, source, item.value, item.value.kind.record, width, indent + 2, .expanded)) return false;
    } else if (!try writeExpr(arena, out, source, item.value, width, indent + 2)) return false;
    var previous = item.value.span.end;
    if (!try writeComprehensionQualifiers(arena, out, source, block, width, indent + 2, .list, &previous)) return false;
    try out.writeByte('\n');
    if (previous >= expr.span.end) return false;
    if (!try writeArmComments(out, source.text[previous .. expr.span.end - 1], indent + 2)) return false;
    try out.splatByteAll(' ', indent);
    try out.writeByte(']');
    return true;
}

fn writeMapLiteral(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, expr: *const ast.Expr, entries: []const ast.MapEntry, width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (containsComment(source.slice(expr.span))) return false;
    try out.writeByte('{');
    for (entries, 0..) |entry, index| {
        if (index != 0) try out.writeAll(", ");
        switch (entry) {
            .pair => |pair| {
                try out.writeByte('[');
                if (!try writeExpr(arena, out, source, pair.key, width, indent)) return false;
                try out.writeAll("]: ");
                if (!try writeExpr(arena, out, source, pair.value, width, indent)) return false;
            },
            .field => |field| {
                try out.writeAll(source.slice(field.name_span));
                if (field.name_span.end != field.span.end) {
                    if (field.path_tail.len != 0) return false;
                    try out.writeAll(": ");
                    if (!try writeExpr(arena, out, source, field.value, width, indent)) return false;
                }
            },
            .spread => |spread| {
                try out.writeAll("...");
                if (!try writeExpr(arena, out, source, spread.value, width, indent)) return false;
            },
        }
    }
    try out.writeByte('}');
    return true;
}

fn mapComprehensionYield(block: *const ast.Block) ?*const ast.Stmt {
    var current = block;
    while (true) {
        if (current.stmts.len != 1) return null;
        const statement = current.stmts[0];
        switch (statement.kind) {
            .yield => return statement,
            .@"for" => |loop| {
                if (loop.comprehension != .map) return null;
                current = loop.body;
            },
            .@"if" => |branch| {
                if (branch.comprehension_filter != .map or branch.otherwise != null) return null;
                current = branch.then;
            },
            else => return null,
        }
    }
}

fn writeForBindingFields(out: *std.Io.Writer, fields: []const ast.BindingField) std.Io.Writer.Error!void {
    try out.writeByte('{');
    for (fields, 0..) |field, index| {
        if (index != 0) try out.writeAll(", ");
        try out.writeAll(field.name);
        switch (field.target) {
            .name => |binding| {
                if (binding) |name| {
                    if (!std.mem.eql(u8, field.name, name)) try out.print(": {s}", .{name});
                } else try out.writeAll(": _");
            },
            .record => |nested| {
                try out.writeAll(": ");
                try writeForBindingFields(out, nested);
            },
        }
    }
    try out.writeByte('}');
}

fn writeForBinding(out: *std.Io.Writer, binding: ast.ForBinding) std.Io.Writer.Error!bool {
    switch (binding) {
        .name => |name| try out.writeAll(name),
        .record => |fields| try writeForBindingFields(out, fields),
    }
    return true;
}

fn mapCompKeyBareSource(expr: *const ast.Expr) bool {
    return switch (expr.kind) {
        .name => true,
        .field => |field| mapCompKeyBareSource(field.target),
        else => false,
    };
}

fn writeMapCompKey(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, key: *const ast.Expr, width: usize, indent: usize) std.Io.Writer.Error!bool {
    const bare = mapCompKeyBareSource(key);
    if (!bare) try out.writeByte('[');
    if (!try writeExpr(arena, out, source, key, width, indent)) return false;
    if (!bare) try out.writeByte(']');
    return true;
}

fn writeMapComprehension(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, expr: *const ast.Expr, rows_expr: *const ast.Expr, width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (containsComment(source.slice(expr.span))) return false;
    if (rows_expr.kind != .collect) return false;
    const rows = rows_expr.kind.collect;
    const yield_statement = mapComprehensionYield(rows) orelse return false;
    const item = yield_statement.kind.yield.value;
    if (item.kind != .record or item.kind.record.len != 2) return false;
    const key = item.kind.record[0].value;
    const value = item.kind.record[1].value;
    const counts = comprehensionQualifierCounts(rows, .map) orelse return false;
    var flat: std.Io.Writer.Allocating = .init(arena);
    try flat.writer.writeByte('{');
    if (!try writeMapCompKey(arena, &flat.writer, source, key, width, indent)) return false;
    try flat.writer.writeAll(": ");
    if (!try writeExpr(arena, &flat.writer, source, value, width, indent)) return false;
    if (!try writeComprehensionQualifiers(arena, &flat.writer, source, rows, width, indent, .map, null)) return false;
    try flat.writer.writeByte('}');
    const multiline = std.mem.indexOfScalar(u8, source.slice(expr.span), '\n') != null or
        counts.fors != 1 or counts.total > 2 or indent + flat.written().len > width;
    if (!multiline) {
        try out.writeAll(flat.written());
        return true;
    }
    try out.writeAll("{\n");
    try out.splatByteAll(' ', indent + 2);
    if (!try writeMapCompKey(arena, out, source, key, width, indent + 2)) return false;
    try out.writeAll(": ");
    if (!try writeAssignedValue(arena, out, source, value, width, indent + 2)) return false;
    var previous = value.span.end;
    if (!try writeComprehensionQualifiers(arena, out, source, rows, width, indent + 2, .map, &previous)) return false;
    try out.writeByte('\n');
    try out.splatByteAll(' ', indent);
    try out.writeByte('}');
    return true;
}

fn writeRecordField(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, field: ast.RecordField, width: usize, indent: usize, expand_children: bool) std.Io.Writer.Error!bool {
    const label = source.slice(field.name_span);
    if (std.mem.startsWith(u8, label, "r\"")) {
        try writeQuotedString(out, field.name, null);
    } else try out.writeAll(label);
    for (field.path_spans) |path_span| {
        try out.writeByte('.');
        try out.writeAll(source.slice(path_span));
    }
    if (field.name_span.end != field.span.end) {
        try out.writeAll(": ");
        if (expand_children) return writeExpandedItem(arena, out, source, field.value, width, indent);
        if (!try writeExpr(arena, out, source, field.value, width, indent)) return false;
    }
    return true;
}

fn writeRecord(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, expr: *const ast.Expr, fields: []const ast.RecordField, width: usize, indent: usize, layout: enum { flat, expanded, recursive }) std.Io.Writer.Error!bool {
    if (containsComment(source.slice(expr.span))) return false;
    const expanded = layout != .flat;
    try out.writeByte('{');
    if (expanded) try out.writeByte('\n');
    for (fields, 0..) |field, i| {
        if (expanded) try out.splatByteAll(' ', indent + 2) else if (i != 0) try out.writeAll(", ");
        if (!try writeRecordField(arena, out, source, field, width, if (expanded) indent + 2 else indent, layout == .recursive)) return false;
        if (expanded) try out.writeAll(",\n");
    }
    if (expanded) try out.splatByteAll(' ', indent);
    try out.writeByte('}');
    return true;
}

fn writeRecordEntries(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, expr: *const ast.Expr, entries: []const ast.RecordEntry, width: usize, indent: usize, expanded: bool) std.Io.Writer.Error!bool {
    if (containsComment(source.slice(expr.span))) return false;
    try out.writeByte('{');
    if (expanded) try out.writeByte('\n');
    for (entries, 0..) |entry, i| {
        if (expanded) try out.splatByteAll(' ', indent + 2) else if (i != 0) try out.writeAll(", ");
        switch (entry) {
            .spread => |spread| {
                try out.writeAll("...");
                if (!try writeExpr(arena, out, source, spread.value, width, indent)) return false;
            },
            .field => |field| if (!try writeRecordField(arena, out, source, field, width, indent, false)) return false,
        }
        if (expanded) try out.writeAll(",\n");
    }
    if (expanded) try out.splatByteAll(' ', indent);
    try out.writeByte('}');
    return true;
}

fn hasListBreak(source: zxsh.Source, expr: *const ast.Expr) bool {
    var previous = expr.span.start;
    for (expr.kind.list) |item| {
        if (previous <= item.span.start and std.mem.indexOfScalar(u8, source.text[previous..item.span.start], '\n') != null) return true;
        previous = item.span.end;
    }
    return previous <= expr.span.end and std.mem.indexOfScalar(u8, source.text[previous..expr.span.end], '\n') != null;
}

fn writeExpandedItem(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, item: *const ast.Expr, width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (item.kind == .record and item.kind.record.len != 0)
        return writeRecord(arena, out, source, item, item.kind.record, width, indent, .recursive);
    if (item.kind == .list and item.kind.list.len != 0)
        return writeExpandedList(arena, out, source, item.kind.list, width, indent, true);
    return writeExpr(arena, out, source, item, width, indent);
}

fn writeExpandedList(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, items: []const *ast.Expr, width: usize, indent: usize, recursive: bool) std.Io.Writer.Error!bool {
    const expand_children = recursive or for (items) |item| {
        var flat: std.Io.Writer.Allocating = .init(arena);
        if (!try writeExpr(arena, &flat.writer, source, item, width, indent + 2)) return false;
        const columns = std.unicode.utf8CountCodepoints(flat.written()) catch return false;
        if (std.mem.indexOfScalar(u8, flat.written(), '\n') != null or indent + 2 + columns >= width) break true;
    } else false;
    try out.writeAll("[\n");
    for (items) |item| {
        try out.splatByteAll(' ', indent + 2);
        if (expand_children) {
            if (!try writeExpandedItem(arena, out, source, item, width, indent + 2)) return false;
        } else if (!try writeExpr(arena, out, source, item, width, indent + 2)) return false;
        try out.writeAll(",\n");
    }
    try out.splatByteAll(' ', indent);
    try out.writeByte(']');
    return true;
}

fn layoutArgument(arg: *const ast.Expr) bool {
    return switch (arg.kind) {
        .record, .list, .string, .regex, .fstring, .fpath => true,
        else => isBranchExpr(arg) and arg.wait_until == null,
    };
}

fn fitsArgument(text: []const u8, column: usize, width: usize) bool {
    var lines = std.mem.splitScalar(u8, text, '\n');
    var used = column;
    while (lines.next()) |line| {
        used += line.len;
        if (used > width) return false;
        if (lines.index != null) used = 0;
    }
    return used < width;
}

fn writeArguments(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, args: []const *ast.Expr, start: u32, end: u32, width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (args.len == 1 and layoutArgument(args[0])) {
        const arg = args[0];
        const separate = (start <= arg.span.start and std.mem.indexOfScalar(u8, source.text[start..arg.span.start], '\n') != null) or
            (arg.span.end <= end and std.mem.indexOfScalar(u8, source.text[arg.span.end..end], '\n') != null);
        var flat: std.Io.Writer.Allocating = .init(arena);
        if (!try writeExpr(arena, &flat.writer, source, arg, width, indent)) return false;
        const text = flat.written();
        const multiline = std.mem.indexOfScalar(u8, text, '\n') != null;
        const fits = fitsArgument(text, outputColumn(out, indent), width);
        const record = arg.kind == .record and arg.kind.record.len != 0;
        const broken = separate or (!record and (!fits or ((arg.kind == .list or isBranchExpr(arg)) and multiline)));
        const arg_indent = if (broken) indent + 2 else indent;
        if (broken) {
            try out.writeByte('\n');
            try out.splatByteAll(' ', arg_indent);
        }
        if (broken and isBranchExpr(arg)) {
            if (!try writeBranchExpr(arena, out, source, arg, width, arg_indent, true)) return false;
        } else if (record and (!fits or std.mem.indexOfScalar(u8, source.slice(arg.span), '\n') != null)) {
            if (!try writeRecord(arena, out, source, arg, arg.kind.record, width, arg_indent, .expanded)) return false;
        } else if (arg.kind == .list and (multiline or arg_indent + text.len > width or
            (separate and std.mem.indexOfScalar(u8, source.slice(arg.span), '\n') != null)))
        {
            if (!try writeExpandedList(arena, out, source, arg.kind.list, width, arg_indent, false)) return false;
        } else try out.writeAll(text);
        if (broken) {
            try out.writeAll(",\n");
            try out.splatByteAll(' ', indent);
        }
    } else if (args.len > 1 and start <= end and std.mem.indexOfScalar(u8, source.text[start..end], '\n') != null) {
        try out.writeByte('\n');
        for (args) |arg| {
            try out.splatByteAll(' ', indent + 2);
            if (arg.kind == .record and std.mem.indexOfScalar(u8, source.slice(arg.span), '\n') != null) {
                if (!try writeRecord(arena, out, source, arg, arg.kind.record, width, indent + 2, .expanded)) return false;
            } else if (!try writeExpr(arena, out, source, arg, width, indent + 2)) return false;
            try out.writeAll(",\n");
        }
        try out.splatByteAll(' ', indent);
    } else if (!try writeItems(arena, out, source, args, width, indent)) return false;
    try out.writeByte(')');
    return true;
}

fn writeCallChain(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, expr: *const ast.Expr, width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (expr.kind != .method) return false;
    const call = expr.kind.method;
    if (call.conversion or containsComment(source.slice(expr.span))) return false;
    const continuation = call.receiver.kind == .method;
    if (continuation) {
        if (!try writeCallChain(arena, out, source, call.receiver, width, indent)) return false;
        try out.writeByte('\n');
        try out.splatByteAll(' ', indent + 2);
        return writeChainSegment(arena, out, source, call, width, indent + 2);
    }
    if (!isImplicitItem(source, call.receiver)) {
        if (!try writeReceiver(arena, out, source, call, width, indent)) return false;
    }
    return writeChainSegment(arena, out, source, call, width, indent);
}

/// What `call` is called on. With a line break between them, `a?` and `.b()` are
/// not the guarded call `a?.b()`.
fn writeReceiver(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, call: anytype, width: usize, indent: usize) std.Io.Writer.Error!bool {
    const receiver = call.receiver;
    // The parser reads `a?.require()` and the like the same way on two lines.
    const apart = receiver.kind == .@"try" and receiver.guarded_method_span == null and
        ast.SchemaPolicy.fromMethod(call.name) == null and !desugar_expansion;
    // XSH writes `(run ..?).b()` for `(run ..)?` and `.b()` on two lines.
    if (apart and receiver.kind.@"try".kind == .paren) return false;
    if (apart) try out.writeByte('(');
    if (!try writeExpr(arena, out, source, receiver, width, indent)) return false;
    if (apart) try out.writeByte(')');
    return true;
}

/// `require(TYPE)` takes no comma after its type, so it stays on one line.
fn takesSchema(call: anytype) bool {
    return ast.SchemaPolicy.fromMethod(call.name) != null and call.args.len == 1 and call.named.len == 0;
}

fn writeChainSegment(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, call: anytype, width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (call.pipeline_count and !desugar_expansion) {
        if (call.receiver.kind != .method) try out.writeByte(' ');
        try out.writeAll("|> count()");
        return true;
    }
    var rendered: std.Io.Writer.Allocating = .init(arena);
    try rendered.writer.writeByte('(');
    if (!try writeInlineArgs(arena, &rendered.writer, source, call.args, call.named, width, indent)) return false;
    try rendered.writer.writeByte(')');
    if (takesSchema(call) or (indent + 1 + call.name.len + rendered.written().len <= width and std.mem.indexOfScalar(u8, rendered.written(), '\n') == null)) {
        try out.print(".{s}", .{call.name});
        try out.writeAll(rendered.written());
        return true;
    }
    try out.print(".{s}(\n", .{call.name});
    const arg_indent = indent + 2;
    for (call.args) |arg| {
        try out.splatByteAll(' ', arg_indent);
        if (!try writeExpr(arena, out, source, arg, width, arg_indent)) return false;
        try out.writeAll(",\n");
    }
    for (call.named) |arg| {
        try out.splatByteAll(' ', arg_indent);
        try out.print("{s}:", .{arg.name});
        if (arg.value.shorthand_span == null) {
            try out.writeByte(' ');
            if (!try writeExpr(arena, out, source, arg.value, width, arg_indent)) return false;
        }
        try out.writeAll(",\n");
    }
    try out.splatByteAll(' ', indent);
    try out.writeByte(')');
    return true;
}

fn containsImplicitMembership(expr: *const ast.Expr) bool {
    return switch (expr.kind) {
        .binary => |b| (b.op == .in or b.op == .not_in) and (containsImplicitItem(b.lhs) or containsImplicitItem(b.rhs)) or containsImplicitMembership(b.lhs) or containsImplicitMembership(b.rhs),
        .unary => |u| containsImplicitMembership(u.operand),
        .paren => |inner| containsImplicitMembership(inner),
        else => false,
    };
}

fn containsImplicitItem(expr: *const ast.Expr) bool {
    return switch (expr.kind) {
        .name => |name| std.mem.eql(u8, name, "\x00stage-item") or (name.len == 1 and name[0] == '.'),
        .paren => |inner| containsImplicitItem(inner),
        .unary => |u| containsImplicitItem(u.operand),
        else => false,
    };
}

fn isImplicitItem(source: zxsh.Source, expr: *const ast.Expr) bool {
    return expr.kind == .name and expr.span.end - expr.span.start == 1 and source.text[expr.span.start] == '.';
}

fn writeItems(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, items: []const *ast.Expr, width: usize, indent: usize) std.Io.Writer.Error!bool {
    for (items, 0..) |item, index| {
        if (index != 0) try out.writeAll(", ");
        if (!try writeExpr(arena, out, source, item, width, indent)) return false;
    }
    return true;
}

fn writeArmComments(out: *std.Io.Writer, gap: []const u8, indent: usize) std.Io.Writer.Error!bool {
    var lines = std.mem.splitScalar(u8, gap, '\n');
    if (std.mem.indexOfScalar(u8, lines.next() orelse "", '#') != null) return false;
    while (lines.next()) |line| {
        const comment = std.mem.trim(u8, line, " \t\r");
        if (comment.len == 0 or std.mem.eql(u8, comment, "}")) continue;
        if (comment[0] != '#') return false;
        try out.splatByteAll(' ', indent);
        try out.print("{s}\n", .{comment});
    }
    return true;
}

pub fn containsComment(text: []const u8) bool {
    var lex = lexer.Lexer.init(text, 0, @intCast(text.len));
    while (true) {
        const start = lex.pos;
        const token = lex.next();
        if (std.mem.indexOfScalar(u8, text[start..token.span.start], '#') != null) return true;
        if (token.tag == .eof) return false;
    }
}
