const std = @import("std");
const ast = @import("ast.zig");
const lexer = @import("lexer.zig");
const layout = @import("xsht_layout.zig");
const syntax = @import("xsht_syntax.zig");
const zxsh = @import("zxsh.zig");
const Span = @import("source.zig").Span;

/// Prints `source` with every sugar statement written as what it stands for.
pub fn formatDesugared(arena: std.mem.Allocator, source: zxsh.Source, width: usize) !?[]const u8 {
    const text = source.text[0..source.files[0].end];
    const expanded = try layOut(arena, text, .{ .width = width, .desugar = true, .names = try hiddenNames(arena, text) }) orelse return null;
    return format(arena, try .init(arena, source.files[0].path, expanded), width);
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

fn hiddenNames(arena: std.mem.Allocator, text: []const u8) ![]const layout.HiddenName {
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
    var names: std.ArrayList(layout.HiddenName) = .empty;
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
    const formatted = try layOut(arena, source.text[0..source.files[0].end], .{ .width = width }) orelse return null;
    if (std.mem.eql(u8, formatted, original.text[0..original.files[0].end])) return formatted;
    if (!try sameProgram(arena, original, try .init(arena, source.files[0].path, formatted))) return null;
    const again = try layOut(arena, formatted, .{ .width = width }) orelse return null;
    return if (std.mem.eql(u8, formatted, again)) formatted else null;
}

/// The layout of `text`, or null where it is no program.
fn layOut(arena: std.mem.Allocator, text: []const u8, options: layout.Options) error{OutOfMemory}!?[]const u8 {
    return layout.layOut(arena, text, options) catch |failure| switch (failure) {
        error.Unsupported => null,
        error.OutOfMemory => |e| e,
    };
}

/// The text of an arm's body laid out on its own, to tell whether two arms do
/// the same.
pub fn canonicalArmBody(arena: std.mem.Allocator, source: zxsh.Source, expr: *const ast.Expr) error{OutOfMemory}!?[]const u8 {
    return layOut(arena, source.slice(expr.span), .{ .width = std.math.maxInt(u32) });
}

/// Whether `written` is the program of `source` in another layout. It says no
/// when it can't tell.
pub fn sameProgram(arena: std.mem.Allocator, source: zxsh.Source, written: zxsh.Source) !bool {
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    const before = try zxsh.parser.parseFile(arena, source, source.files[0], 0, &diagnostics);
    const after = try zxsh.parser.parseFile(arena, written, written.files[0], 0, &diagnostics);
    if (diagnostics.has()) return false;
    // The tree leaves out some of what was written, such as the `..` of a
    // record pattern, so the text must match as well.
    const text = source.text[0..source.files[0].end];
    const x = try essentials(arena, text);
    const y = try essentials(arena, written.text);
    if (!sameCode(x.code, y.code) or !std.mem.eql(u8, x.comments, y.comments)) {
        // `a |> math.sum` is written `math.sum(a)`, with its parts in another order.
        if ((!x.piped_call and !y.piped_call) or !std.mem.eql(u8, x.comments, y.comments)) return false;
        if (!std.mem.eql(u8, try sortedCode(arena, x.code), try sortedCode(arena, y.code))) return false;
    }
    return (SameSyntax{ .a = source, .b = written }).equal([]const *ast.Stmt, before.stmts, after.stmts);
}

const Essentials = struct {
    code: []const u8,
    comments: []const u8,
    /// Whether a function of a module is a stage, as in `a |> math.sum`.
    piped_call: bool,
};

/// `List[Int>` is read as if it ended in a bracket, and is written with one.
fn sameCode(first: []const u8, second: []const u8) bool {
    if (first.len != second.len) return false;
    for (first, second) |a, b| if (a != b and (@min(a, b) != '>' or @max(a, b) != ']')) return false;
    return true;
}

fn sortedCode(arena: std.mem.Allocator, code: []const u8) ![]const u8 {
    const sorted = try arena.dupe(u8, code);
    for (sorted) |*c| if (c.* == '>' or c.* == '|') {
        c.* = ' ';
    };
    std.mem.sort(u8, sorted, {}, std.sort.asc(u8));
    return std.mem.trimStart(u8, sorted, " ");
}

/// The characters of `text` that no layout may add, drop or move: all but line
/// breaks and spaces, commas, semicolons, grouping parentheses, the braces of a
/// block, the name repeated in `{a: a}`, the order of an effect list and the
/// spelling of string literals. The tree tells those apart. The comments stay in
/// their order, though a branch written on one line leaves its comment outside.
fn essentials(arena: std.mem.Allocator, text: []const u8) error{OutOfMemory}!Essentials {
    var kept: std.ArrayList(u8) = .empty;
    var comments: std.ArrayList(u8) = .empty;
    var at: usize = 0;
    var spaced = true;
    var piped_call = false;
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
            try comments.appendSlice(arena, std.mem.trimEnd(u8, text[at..end], " \t\r"));
            try comments.append(arena, '\n');
            at = end;
            continue;
        }
        // A pattern that asks for no field may say so or not.
        if (c == '{') if (nothing(text[at + 1 ..], "..", '}')) |len| {
            spaced = true;
            parted = true;
            at += len + 1;
            continue;
        };
        if (std.mem.indexOfScalar(u8, ",;(){}", c) != null) {
            spaced = false;
            parted = true;
            at += 1;
            continue;
        }
        // `a |> name(b)` is `a.name(b)` unless `name` is a stage.
        if (c == '|') if (calledMethod(text[at..])) |len| {
            try kept.appendSlice(arena, if (isWord(last)) " ." else ".");
            spaced = false;
            parted = false;
            at += len;
            continue;
        };
        if (c == '|' and isModuleCall(text[at..])) piped_call = true;
        // `a b` is not `ab`, `first .a` is not `first.a`, and `run a ? == b` does
        // not parse as `run a? == b`.
        const joins = isWord(last) and (if (c == '.') at + 1 < text.len and isWord(text[at + 1]) and ofOperand(text[0..at]) else parted and isWord(c));
        if (joins or (spaced and c == '?' and !endsOperand(text[at + 1 ..]) and !std.mem.startsWith(u8, text[at..], "?."))) try kept.append(arena, ' ');
        spaced = false;
        parted = false;
        if (c == '"') {
            const end = stringEnd(text, at);
            const literal = text[at..end];
            // A plain string may be written raw, and a command word that is only
            // `"$name"` may be written `$name`.
            if (isRaw(text, at)) {
                kept.items.len -= 1;
                if (std.mem.endsWith(u8, kept.items, " ")) kept.items.len -= 1;
                try kept.append(arena, '"');
            } else if (at != 0 and isWord(text[at - 1])) {
                try kept.append(arena, '"');
            } else if (at != 0 and text[at - 1] == '"') {
                // A literal right after another only continues it.
            } else if (valueOnly(literal)) |value| {
                try kept.append(arena, '$');
                try kept.appendSlice(arena, (try essentials(arena, value)).code);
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
        // The key `[name]:` of a map is written `name:`, and `[row.name]:` as
        // `row.name:`.
        if (c == '[' and startsKey(text, at)) {
            parted = true;
            at += 1;
            continue;
        }
        if (c == ']' and endsKey(text, at)) {
            parted = true;
            at += 1;
            continue;
        }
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
    return .{ .code = kept.items, .comments = comments.items, .piped_call = piped_call };
}

/// The end of the white space, `word` and `close` that `text` starts with.
fn nothing(text: []const u8, word: []const u8, close: u8) ?usize {
    const rest = std.mem.trimStart(u8, text, " \t\r\n");
    if (!std.mem.startsWith(u8, rest, word)) return null;
    const after = std.mem.trimStart(u8, rest[word.len..], " \t\r\n");
    return if (after.len != 0 and after[0] == close) text.len - after.len + 1 else null;
}

/// The length of the `|> ` that `text` starts with, before a method's call.
fn calledMethod(text: []const u8) ?usize {
    if (!std.mem.startsWith(u8, text, "|>")) return null;
    const rest = std.mem.trimStart(u8, text[2..], " \t\r\n");
    var len: usize = 0;
    while (len < rest.len and isWord(rest[len])) len += 1;
    if (len == 0 or len == rest.len or rest[len] != '(' or syntax.streamStage(rest[0..len]) != null) return null;
    return text.len - rest.len;
}

/// Whether `text` starts with a stage such as `|> math.sum`.
fn isModuleCall(text: []const u8) bool {
    if (!std.mem.startsWith(u8, text, "|>")) return false;
    const rest = std.mem.trimStart(u8, text[2..], " \t\r\n");
    var len: usize = 0;
    while (len < rest.len and isWord(rest[len])) len += 1;
    return len != 0 and len != rest.len and rest[len] == '.' and syntax.streamStage(rest[0..len]) == null;
}

/// Whether the `[` at `at` starts the key of a map, in brackets that hold only
/// a name and its fields.
fn startsKey(text: []const u8, at: usize) bool {
    const entry = std.mem.trimEnd(u8, text[0..at], " \t\r\n");
    if (entry.len == 0 or (entry[entry.len - 1] != '{' and entry[entry.len - 1] != ',')) return false;
    const close = std.mem.indexOfScalarPos(u8, text, at, ']') orelse return false;
    const name = std.mem.trim(u8, text[at + 1 .. close], " \t\r\n");
    for (name) |c| if (!isWord(c) and c != '.') return false;
    const after = std.mem.trimStart(u8, text[close + 1 ..], " \t");
    return name.len != 0 and after.len != 0 and after[0] == ':';
}

fn endsKey(text: []const u8, at: usize) bool {
    const open = std.mem.lastIndexOfScalar(u8, text[0..at], '[') orelse return false;
    return startsKey(text, open) and std.mem.indexOfScalarPos(u8, text, open, ']').? == at;
}

/// Whether a `.` after `before` belongs to the operand there, also on a line
/// below. `first .a` and `first().a` are both that of a stage.
fn ofOperand(before: []const u8) bool {
    const word = std.mem.trimEnd(u8, before, " \t\r\n\\");
    const gap = before[word.len..];
    if (word.len == 0) return false;
    if (word[word.len - 1] == ')') {
        if (std.mem.endsWith(u8, std.mem.trimEnd(u8, word[0 .. word.len - 1], " \t\r\n"), "(")) return false;
    } else if (!isWord(word[word.len - 1])) return false;
    return gap.len == 0 or std.mem.indexOfScalar(u8, gap, '\n') != null;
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
    return if (rest.len != 0 and std.mem.indexOfScalar(u8, ",})?", rest[0]) != null) end else null;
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

/// The end of the literal whose first quote is at `quote`.
fn stringEnd(text: []const u8, quote: usize) usize {
    var start = quote;
    while (start > 0 and std.ascii.isAlphabetic(text[start - 1])) start -= 1;
    return syntax.quotedEnd(text, start) orelse syntax.quotedEnd(text, quote) orelse text.len;
}

fn isRaw(text: []const u8, quote: usize) bool {
    return quote > 0 and text[quote - 1] == 'r' and (quote == 1 or !isWord(text[quote - 2]));
}

/// The value in the literal `"${value}"`, which a command word may hold bare.
fn valueOnly(literal: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, literal, "\"${") or std.mem.startsWith(u8, literal, "\"\"\"")) return null;
    const end = syntax.interpolatedEnd(literal, 3) orelse return null;
    return if (end + 2 == literal.len) literal[3..end] else null;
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
            if (choice(x)) |statement| if (isChoice(y)) return self.sameChoice(true, statement, y);
            if (choice(y)) |statement| if (isChoice(x)) return self.sameChoice(false, statement, x);
            if (x.kind == .name and y.kind == .name and isItem(x.kind.name) and isItem(y.kind.name)) return true;
            if (letChoice(x)) |first| if (letChoice(y)) |second| return self.equal(*const ast.Stmt, first, second);
            if (variantTest(x)) |value| if (y.kind == .is_type) return self.equal(*const ast.Expr, value, y.kind.is_type.value);
            if (variantTest(y)) |value| if (x.kind == .is_type) return self.equal(*const ast.Expr, x.kind.is_type.value, value);
            if (sameCall(x, y)) |pair| return self.samePiped(true, pair.piped, pair.called);
            if (sameCall(y, x)) |pair| return self.samePiped(false, pair.piped, pair.called);
            if (moduleCall(x, y)) |input| return self.sameModuleCall(true, input, x, y);
            if (moduleCall(y, x)) |input| return self.sameModuleCall(false, input, y, x);
            if (countedPipeline(x)) |pipeline| if (y.kind == .method and y.kind.method.pipeline_count) return self.equal(*const ast.Expr, &pipeline, y.kind.method.receiver);
            if (countedPipeline(y)) |pipeline| if (x.kind == .method and x.kind.method.pipeline_count) return self.equal(*const ast.Expr, x.kind.method.receiver, &pipeline);
            return self.equal(ast.Expr.Kind, x.kind, y.kind) and
                self.equal(?ast.WaitUntilSugar, x.wait_until, y.wait_until) and
                (x.guarded_method_span == null) == (y.guarded_method_span == null) and
                x.stage_spread_parameter == y.stage_spread_parameter;
        }
        if (T == []const ast.FPart) return self.sameParts(a, b);
        // `wait job ?.ok` and `wait job?.ok` both ask the wait for its result.
        if (T == @FieldType(ast.Expr.Kind, "field") and (a.access == .guarded) != (b.access == .guarded)) {
            const x = if (a.access == .guarded) a.target else propagated(a.target) orelse return false;
            const y = if (b.access == .guarded) b.target else propagated(b.target) orelse return false;
            return x.kind == .wait and std.mem.eql(u8, a.name, b.name) and self.equal(*const ast.Expr, x, y);
        }
        if (T == *ast.Stmt or T == *const ast.Stmt) {
            const x = withoutBraces(a);
            const y = withoutBraces(b);
            if (x.kind != .expr and y.kind == .expr) return self.sameChoice(true, x, withoutParens(y.kind.expr));
            if (x.kind == .expr and y.kind != .expr) return self.sameChoice(false, y, withoutParens(x.kind.expr));
            return self.equalFields(ast.Stmt, x.*, y.*);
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
            // Where a statement or a block stands is layout, and never a name.
            const place = comptime (T == ast.Stmt or T == ast.Block or T == ast.ResultValueArm) and std.mem.eql(u8, name, "span");
            // The value of a `match` statement holds its arms once more.
            const twice = if (comptime std.mem.eql(u8, name, "value_form")) a.value_form == null or b.value_form == null else false;
            if (!place and !twice and !(named_item and item) and !self.equal(@FieldType(T, name), @field(a, name), @field(b, name))) return false;
        }
        return true;
    }

    fn isItem(name: []const u8) bool {
        return std.mem.eql(u8, name, ".") or std.mem.startsWith(u8, name, "\x00");
    }

    /// `sum` for the stage `sum()`.
    fn stageName(text: []const u8) []const u8 {
        if (!std.mem.endsWith(u8, text, ")")) return text;
        const open = std.mem.trimEnd(u8, text[0 .. text.len - 1], " \t\r\n");
        return if (std.mem.endsWith(u8, open, "(")) open[0 .. open.len - 1] else text;
    }

    fn isName(text: []const u8) bool {
        if (text.len == 0) return false;
        for (text) |c| if (!isWord(c)) return false;
        return true;
    }

    /// `a |> join(b)`, which is held as a block of two statements, beside a
    /// written `a.join(b)`, each also with a `?` after it.
    fn sameCall(piped: *const ast.Expr, called: *const ast.Expr) ?struct { piped: *const ast.Expr, called: *const ast.Expr } {
        if (!piped.isValueCallPipeline()) return null;
        const stage = piped.kind.block.stmts[1].kind.expr;
        const target = if (stage.kind == .@"try") stage.kind.@"try" else stage;
        if (target.kind != .method or target.kind.method.receiver.kind != .name) return null;
        if (!std.mem.eql(u8, target.kind.method.receiver.kind.name, piped.kind.block.stmts[0].kind.let.name orelse return null)) return null;
        const method = if (stage.kind != .@"try") called else if (called.kind == .@"try") withoutParens(called.kind.@"try") else return null;
        return if (method.kind == .method) .{ .piped = piped, .called = method } else null;
    }

    fn samePiped(self: SameSyntax, first: bool, piped: *const ast.Expr, called: *const ast.Expr) bool {
        const statements = piped.kind.block.stmts;
        const stage = statements[1].kind.expr;
        var method = (if (stage.kind == .@"try") stage.kind.@"try" else stage).kind.method;
        method.receiver = statements[0].kind.let.value;
        return self.either(first, @TypeOf(method), method, called.kind.method);
    }

    /// The `a` of `a |> math.sum`, held as a block of two statements, beside a
    /// written `math.sum(a)`.
    fn moduleCall(piped: *const ast.Expr, called: *const ast.Expr) ?*const ast.Expr {
        if (!piped.isValueCallPipeline() or called.isValueCallPipeline()) return null;
        return piped.kind.block.stmts[0].kind.let.value;
    }

    fn sameModuleCall(self: SameSyntax, first: bool, input: *const ast.Expr, piped: *const ast.Expr, called: *const ast.Expr) bool {
        const statements = piped.kind.block.stmts;
        const hidden = statements[0].kind.let.name orelse return false;
        var x = statements[1].kind.expr;
        var y = called;
        if (x.kind == .@"try" and y.kind == .@"try") {
            x = x.kind.@"try";
            y = withoutParens(y.kind.@"try");
        }
        if (x.kind != .method or y.kind != .method) return false;
        const a = x.kind.method;
        const b = y.kind.method;
        if (a.args.len != b.args.len or a.args.len == 0 or a.args[0].kind != .name or !std.mem.eql(u8, a.args[0].kind.name, hidden)) return false;
        for (a.args[1..], b.args[1..]) |p, q| if (!self.either(first, *ast.Expr, p, q)) return false;
        return std.mem.eql(u8, a.name, b.name) and self.either(first, *ast.Expr, a.receiver, b.receiver) and
            self.either(first, []const ast.NamedArg, a.named, b.named) and self.either(first, *const ast.Expr, input, b.args[0]);
    }

    /// The `if let` that `expr` is, or that is all of its block.
    fn letChoice(expr: *const ast.Expr) ?*const ast.Stmt {
        if (expr.kind == .if_let_expr) return expr.kind.if_let_expr;
        if (expr.kind != .block) return null;
        const only = onlyStatement(expr.kind.block) orelse return null;
        return if (only.kind == .if_let) only else null;
    }

    /// The value that `value is Family.Variant {..}` tests, which asks for no
    /// field and so may be written without the braces.
    fn variantTest(expr: *const ast.Expr) ?*const ast.Expr {
        if (expr.kind != .scalar_match or !expr.kind.scalar_match.pattern_test) return null;
        const arm = expr.kind.scalar_match.arms[0];
        const fields = if (arm.error_fields) |fields| fields.len else 0;
        if (fields != 0 or arm.error_literals.len != 0 or arm.alternatives.len != 0 or arm.structural_pattern != null or arm.guard != null) return null;
        return expr.kind.scalar_match.subject;
    }

    fn propagated(expr: *const ast.Expr) ?*const ast.Expr {
        const inner = withoutParens(expr);
        return if (inner.kind == .@"try") withoutParens(inner.kind.@"try") else null;
    }

    /// The pipeline before the `count` that ends it, which `count()` keeps apart.
    fn countedPipeline(expr: *const ast.Expr) ?ast.Expr {
        if (expr.kind != .pipeline or expr.kind.pipeline.suffix != .count) return null;
        var pipeline = expr.*;
        pipeline.kind.pipeline.suffix = .none;
        return pipeline;
    }

    /// The `if` or `match` statement that is all of a block.
    fn choice(expr: *const ast.Expr) ?*const ast.Stmt {
        if (expr.kind != .block) return null;
        const only = onlyStatement(expr.kind.block) orelse return null;
        return if (only.kind == .@"if" or only.kind == .result_match) only else null;
    }

    fn isChoice(expr: *const ast.Expr) bool {
        return expr.kind == .if_expr or expr.kind == .result_match_values;
    }

    /// Whether the `if` or `match` of a statement, in the first program where
    /// `first`, and that of a value are the same.
    fn sameChoice(self: SameSyntax, first: bool, statement: *const ast.Stmt, expr: *const ast.Expr) bool {
        if (statement.kind == .@"if" and expr.kind == .if_expr) {
            const x = statement.kind.@"if";
            const y = expr.kind.if_expr;
            if (x.comprehension_filter != null or !self.either(first, *ast.Expr, x.cond, y.cond) or !self.either(first, *ast.Block, x.then, y.then)) return false;
            return switch (x.otherwise orelse return false) {
                .block => |block| self.either(first, *ast.Block, block, y.otherwise),
                .@"if" => |next| self.either(first, *const ast.Stmt, next, &.{ .span = y.otherwise.span, .kind = .{ .expr = @constCast(&ast.Expr{ .id = expr.id, .span = y.otherwise.span, .kind = .{ .block = y.otherwise } }) } }),
            };
        }
        if (statement.kind != .result_match or expr.kind != .result_match_values) return false;
        const x = statement.kind.result_match;
        const y = expr.kind.result_match_values;
        if (x.error_pattern != null or y.arms.len != 2 or !self.either(first, *ast.Expr, x.value, y.value)) return false;
        for (y.arms, 0..) |arm, index| {
            if (index != 0 and arm.pattern == y.arms[0].pattern) return false;
            const name: ?[]const u8 = if (arm.pattern == .ok) x.success_name else if (x.error_binding) |binding| binding.name else null;
            const bound: ?[]const u8 = if (arm.binding) |binding| binding.name else null;
            if (!std.mem.eql(u8, name orelse "_", bound orelse "_")) return false;
            if (!self.either(first, *const ast.Stmt, if (arm.pattern == .ok) x.success else x.failure, &.{ .span = arm.span, .kind = .{ .expr = arm.value } })) return false;
        }
        return true;
    }

    fn either(self: SameSyntax, first: bool, comptime T: type, a: T, b: T) bool {
        return if (first) self.equal(T, a, b) else self.equal(T, b, a);
    }

    /// Whether two f-strings are the same. `$name` in one is plain text, which
    /// may also be written `\$name`.
    fn sameParts(self: SameSyntax, a: []const ast.FPart, b: []const ast.FPart) bool {
        var x: FText = .{ .parts = a };
        var y: FText = .{ .parts = b };
        while (true) {
            const p = x.next();
            const q = y.next();
            if (p != .text or q != .text) {
                if (p == .end and q == .end) return true;
                if (p != .part or q != .part or !self.equal(ast.FPart, p.part, q.part)) return false;
            } else if (p.text != q.text) return false;
        }
    }

    const FText = struct {
        parts: []const ast.FPart,
        at: usize = 0,

        fn next(self: *FText) union(enum) { text: u8, part: ast.FPart, end } {
            while (self.parts.len != 0) switch (self.parts[0]) {
                .text => |text| if (self.at < text.len) {
                    self.at += 1;
                    return .{ .text = text[self.at - 1] };
                } else self.drop(),
                .dollar_name => |dollar| if (self.at <= dollar.name.len) {
                    self.at += 1;
                    return .{ .text = if (self.at == 1) '$' else dollar.name[self.at - 2] };
                } else self.drop(),
                else => |part| {
                    self.drop();
                    return .{ .part = part };
                },
            };
            return .end;
        }

        fn drop(self: *FText) void {
            self.parts = self.parts[1..];
            self.at = 0;
        }
    };

    /// The value without its parentheses, and without the braces of a block
    /// that holds nothing else.
    fn withoutParens(expr: *const ast.Expr) *const ast.Expr {
        var inner = expr;
        while (true) switch (inner.kind) {
            .paren => |value| inner = value,
            .block => |block| {
                const only = onlyStatement(block) orelse return inner;
                inner = switch (only.kind) {
                    .expr => |value| value,
                    .result_match => |match| match.value_form orelse return inner,
                    else => return inner,
                };
            },
            else => return inner,
        };
    }

    fn withoutBraces(statement: *const ast.Stmt) *const ast.Stmt {
        var inner = statement;
        while (inner.kind == .expr) {
            const value = withoutParens(inner.kind.expr);
            if (value.kind != .block) break;
            inner = onlyStatement(value.kind.block) orelse break;
        }
        return inner;
    }

    /// The statement of a plain block that means the same without the block.
    fn onlyStatement(block: *const ast.Block) ?*const ast.Stmt {
        const plain: ast.Block = .{ .span = block.span, .stmts = block.stmts };
        if (block.stmts.len != 1 or !std.meta.eql(block.*, plain)) return null;
        return switch (block.stmts[0].kind) {
            // These belong to the block that they stand in.
            .let => |let| if (let.name == null and let.fields == null) block.stmts[0] else null,
            .deferred, .func, .type_decl => null,
            else => block.stmts[0],
        };
    }
};

pub fn containsComment(text: []const u8) bool {
    var lex = lexer.Lexer.init(text, 0, @intCast(text.len));
    while (true) {
        const start = lex.pos;
        const token = lex.next();
        if (std.mem.indexOfScalar(u8, text[start..token.span.start], '#') != null) return true;
        if (token.tag == .eof) return false;
    }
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
            .expected = "total += 1 + (if enabled { calculate(first, second) } else { fallback })\n",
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
            .expected = "pure make() -> Record {\n  return wrap(\n    {name: \"demo\", enabled: true, description: \"long record\"},\n  )\n}\n",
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
