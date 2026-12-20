const std = @import("std");
const Lexer = @import("lexer.zig").Lexer;
const Token = @import("lexer.zig").Token;

const Kind = enum {
    plain,
    comment,
    @"doc-comment",
    keyword,
    constant,
    type,
    function,
    property,
    variable,
    string,
    path,
    regex,
    number,
    operator,
    punctuation,
    interpolation,
};

pub fn render(arena: std.mem.Allocator, out: *std.Io.Writer, source: []const u8) !void {
    const kinds = try arena.alloc(Kind, source.len);
    @memset(kinds, .plain);
    try paint(arena, source, kinds, 0);
    var start: usize = 0;
    while (start < kinds.len) {
        var end = start + 1;
        while (end < kinds.len and kinds[end] == kinds[start]) : (end += 1) {}
        try std.json.Stringify.value(.{ .kind = @tagName(kinds[start]), .text = source[start..end] }, .{}, out);
        try out.writeByte('\n');
        start = end;
    }
}

const keywords = std.StaticStringMap(void).initComptime(.{
    .{"use"}, .{"let"}, .{"mut"}, .{"const"}, .{"export"}, .{"type"}, .{"proc"}, .{"pure"}, .{"stream"},
    .{"return"}, .{"if"}, .{"else"}, .{"match"}, .{"while"}, .{"for"}, .{"in"}, .{"break"}, .{"continue"},
    .{"assert"}, .{"run"}, .{"defer"}, .{"try"}, .{"catch"}, .{"finally"}, .{"guard"}, .{"with"}, .{"retry"},
    .{"only"}, .{"lock"}, .{"atomically"}, .{"not"}, .{"and"}, .{"or"}, .{"is"}, .{"yield"},
});
const declarations = std.StaticStringMap(void).initComptime(.{ .{"proc"}, .{"pure"}, .{"stream"}, .{"test"}, .{"cli"} });
const constants = std.StaticStringMap(void).initComptime(.{ .{"true"}, .{"false"}, .{"null"} });

fn paint(arena: std.mem.Allocator, source: []const u8, kinds: []Kind, recursion: u8) std.mem.Allocator.Error!void {
    var lexer = Lexer.init(source, 0, @intCast(source.len));
    var token = lexer.next();
    var previous: ?Token = null;
    var previous_word: []const u8 = "";
    var covered: usize = 0;
    var in_use = false;
    var braces: std.ArrayList(bool) = .empty;
    while (true) {
        var cursor = covered;
        while (cursor < token.span.start) : (cursor += 1) {
            if (source[cursor] != '#') continue;
            const end = std.mem.indexOfScalarPos(u8, source, cursor, '\n') orelse source.len;
            const kind: Kind = if (std.mem.startsWith(u8, source[cursor..], "##")) .@"doc-comment" else .comment;
            @memset(kinds[cursor..end], kind);
            cursor = end;
        }
        if (token.tag == .eof) break;
        const next = lexer.next();
        const word = source[token.span.start..token.span.end];
        const after_dot = previous != null and previous.?.tag == .dot;
        const at_start = previous == null or switch (previous.?.tag) {
            .newline, .semicolon, .lbrace, .rbrace => true,
            else => false,
        };
        const adjacent = token.span.end == next.span.start;
        const preceded_by_sigil = previous != null and previous.?.span.end == token.span.start and
            (previous.?.tag == .dollar or previous.?.tag == .at);
        const kind: Kind = switch (token.tag) {
            .ident => case: {
                if (preceded_by_sigil) break :case .variable;
                if (declarations.has(previous_word) or std.mem.eql(u8, previous_word, "run")) break :case .function;
                if (constants.has(word)) break :case .constant;
                if (after_dot) break :case if (next.tag == .lparen) .function else .property;
                if (keywords.has(word) or
                    (at_start and next.tag == .ident and declarations.has(word)) or
                    ((at_start or previous.?.tag == .fat_arrow) and nameHasOperand(word) and next.tag != .newline and !adjacent) or
                    (in_use and std.mem.eql(u8, word, "as")) or
                    (next.tag != .lparen and std.mem.eql(u8, word, "print"))) break :case .keyword;
                if (std.ascii.isUpper(word[0])) break :case .type;
                if (next.tag == .lparen or (previous != null and previous.?.tag == .pipe_gt)) break :case .function;
                if (adjacent and next.tag == .colon and !std.mem.eql(u8, previous_word, "let")) break :case .property;
                break :case .plain;
            },
            .string, .fstring, .string_other => literalKind(word),
            .int, .number_other => .number,
            .dot, .lparen, .rparen, .lbracket, .rbracket, .comma, .colon, .semicolon, .backslash => .punctuation,
            .lbrace => case: {
                const variable = previous != null and previous.?.tag == .dollar and previous.?.span.end == token.span.start;
                try braces.append(arena, variable);
                break :case if (variable) .variable else .punctuation;
            },
            .rbrace => if (braces.pop() orelse false) .variable else .punctuation,
            .dollar => if (adjacent) .variable else .plain,
            .at => if (adjacent and next.tag == .ident) .variable else .operator,
            .question => if (preceded_by_sigil) .variable else .operator,
            .eof, .newline, .invalid, .invalid_octal => .plain,
            else => .operator,
        };
        @memset(kinds[token.span.start..token.span.end], kind);
        if (recursion < 32 and (token.tag == .fstring or std.mem.startsWith(u8, word, "fp\""))) {
            try paintInterpolations(arena, word, kinds[token.span.start..token.span.end], recursion + 1);
        }
        if (token.tag == .newline or token.tag == .semicolon) in_use = false;
        if (kind == .keyword and std.mem.eql(u8, word, "use")) in_use = true;
        previous = token;
        previous_word = word;
        covered = token.span.end;
        token = next;
    }
}

fn nameHasOperand(word: []const u8) bool {
    return std.mem.eql(u8, word, "exit") or std.mem.eql(u8, word, "fail") or std.mem.eql(u8, word, "error");
}

fn literalKind(word: []const u8) Kind {
    const quote = std.mem.indexOfScalar(u8, word, '"') orelse return .string;
    const prefix = word[0..quote];
    if (std.mem.eql(u8, prefix, "rx")) return .regex;
    if (std.mem.eql(u8, prefix, "e")) return .variable;
    if (std.mem.eql(u8, prefix, "p") or std.mem.eql(u8, prefix, "fp") or std.mem.eql(u8, prefix, "g")) return .path;
    return .string;
}

fn paintInterpolations(arena: std.mem.Allocator, word: []const u8, kinds: []Kind, recursion: u8) std.mem.Allocator.Error!void {
    var index = (std.mem.indexOfScalar(u8, word, '"') orelse return) + 1;
    while (index < word.len) : (index += 1) {
        if (word[index] == '\\' or (word[index] == '{' and index + 1 < word.len and word[index + 1] == '{')) {
            index += 1;
            continue;
        }
        if (word[index] != '{') continue;
        const start = index + 1;
        var lexer = Lexer.init(word, @intCast(start), @intCast(word.len));
        var depth: usize = 0;
        var spec: ?usize = null;
        const end = while (true) {
            const token = lexer.next();
            switch (token.tag) {
                .eof => return,
                .lbrace, .lparen, .lbracket => depth += 1,
                .rbrace => if (depth == 0) break token.span.start else {
                    depth -= 1;
                },
                .rparen, .rbracket => depth -|= 1,
                .colon => if (depth == 0 and spec == null) {
                    spec = token.span.start;
                },
                else => {},
            }
        };
        const code_end = spec orelse end;
        kinds[index] = .interpolation;
        @memset(kinds[code_end .. end + 1], .interpolation);
        @memset(kinds[start..code_end], .plain);
        try paint(arena, word[start..code_end], kinds[start..code_end], recursion);
        index = end;
    }
}
