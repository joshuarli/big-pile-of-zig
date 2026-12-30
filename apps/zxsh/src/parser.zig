//! Recursive-descent parser for the supported subset. A malformed statement
//! is reported and skipped so later statements still report their own
//! syntax errors, as XSH does. Syntax outside the subset is reported as
//! `zxsh.unsupported`, never guessed at.

const std = @import("std");
const Patterns = @import("regex_literal.zig").Patterns;
const ast = @import("ast.zig");
const diag = @import("diag.zig");
const host = @import("host.zig");
const lexer = @import("lexer.zig");
const Source = @import("source.zig").Source;
const Span = @import("source.zig").Span;

const Tag = lexer.Tag;
const Token = lexer.Token;

pub const Error = error{ OutOfMemory, Reported, RecoverFromToken };

pub const max_depth = 128;
/// How many copies of one body nested match alternatives may ask for.
const max_arm_copies = 256;

pub fn parse(arena: std.mem.Allocator, source: Source, diags: *diag.List) error{OutOfMemory}!ast.Program {
    return parseFile(arena, source, source.files[0], 0, diags);
}

/// Parses one file of a program's source. Expression ids continue from
/// `first_id`, so the files of one program share one id space; the result's
/// `expr_count` is the next free id.
pub fn parseFile(arena: std.mem.Allocator, source: Source, file: @import("source.zig").File, first_id: u32, diags: *diag.List) error{OutOfMemory}!ast.Program {
    var patterns: Patterns = .init(std.heap.page_allocator);
    defer patterns.deinit();
    return parseFileImpl(arena, source, file, first_id, diags, &patterns);
}

/// `parseFile` for one of several files whose text outlives `patterns`, which checks a regex
/// literal that they repeat once. Checking one can take megabytes, so its scratch is not `arena`.
pub fn parseFileSharing(arena: std.mem.Allocator, source: Source, file: @import("source.zig").File, first_id: u32, diags: *diag.List, patterns: *Patterns) error{OutOfMemory}!ast.Program {
    return parseFileImpl(arena, source, file, first_id, diags, patterns);
}

fn parseFileImpl(arena: std.mem.Allocator, source: Source, file: @import("source.zig").File, first_id: u32, diags: *diag.List, patterns: *Patterns) error{OutOfMemory}!ast.Program {
    var continuation_spans: std.ArrayList(Span) = .empty;
    var scan = lexer.Lexer.init(source.text, file.start, file.end);
    if (mayContinue(source.text[0..file.end], file.start)) {
        while (true) {
            const token = scan.next();
            if (token.tag == .eof) break;
            if (token.tag == .backslash and validContinuationEnd(source.text[0..file.end], token.span.start) != null) try continuation_spans.append(arena, token.span);
        }
    }
    var p: Parser = .{
        .arena = arena,
        .patterns = patterns,
        .source = source,
        .diags = diags,
        .lex = .init(source.text, file.start, file.end),
        .tok = undefined,
        .next_id = first_id,
        .continuations = continuation_spans.items,
    };
    p.advance();
    var stmts: std.ArrayList(*ast.Stmt) = .empty;
    while (true) {
        p.skipTerminators();
        if (p.tok.tag == .eof) break;
        const statement_tok = p.tok;
        const statement_lex = p.lex;
        const stmt = p.parseStmt() catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.RecoverFromToken => {
                p.recoverFromToken();
                continue;
            },
            error.Reported => {
                if (!p.reportedKeywordLabelBinding()) {
                    p.tok = statement_tok;
                    p.lex = statement_lex;
                }
                p.recover();
                continue;
            },
        };
        try stmts.append(arena, stmt);
        if (endsWithBlock(stmt)) continue;
        p.expectTerminator(stmt.span, false) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Reported => if (!p.resumeAfterTerminator()) p.recover(),
        };
    }
    for (p.continuations) |span| if (span.start != span.end) {
        try diags.add(.{ .code = "parse.line-continuation", .message = "line continuation outside a command", .span = span, .label = "a `\\` joins lines only between the parts of a command, with more of the command on the next line", .note = "an expression continues when the next line begins with an operator, `.name`, or `|>`, or inside an open bracket" });
    };
    return .{ .stmts = try stmts.toOwnedSlice(arena), .expr_count = p.next_id, .place_assignments = try p.place_assignments.toOwnedSlice(arena) };
}

fn continuationEnd(text: []const u8, slash: u32) ?u32 {
    const rest = text[slash..];
    if (std.mem.startsWith(u8, rest, "\\\r\n")) return slash + 3;
    if (std.mem.startsWith(u8, rest, "\\\n")) return slash + 2;
    return null;
}

fn validContinuationEnd(text: []const u8, slash: u32) ?u32 {
    if (slash == 0 or (text[slash - 1] != ' ' and text[slash - 1] != '\t')) return null;
    return continuationEnd(text, slash);
}

/// Whether any byte from `start` on could be a line continuation, which most files don't have.
fn mayContinue(text: []const u8, start: u32) bool {
    var pos: usize = start;
    while (std.mem.indexOfScalarPos(u8, text, pos, '\\')) |slash| : (pos = slash + 1) {
        if (validContinuationEnd(text, @intCast(slash)) != null) return true;
    }
    return false;
}

/// Whether the bare word `when` or `unless` starts at `pos` in command
/// text: the postfix guard of a `print` or `eprint` statement.
fn guardWordAt(text: []const u8, pos: usize) bool {
    for ([_][]const u8{ "when", "unless" }) |word| {
        if (!std.mem.startsWith(u8, text[pos..], word)) continue;
        const after = pos + word.len;
        if (after == text.len) return true;
        switch (text[after]) {
            ' ', '\t', '\n', '\r', ';', '}', '#' => return true,
            else => {},
        }
    }
    return false;
}

/// Whether a statement ends with its own block, as XSH's compound
/// statements and declarations do; another statement may follow its `}`
/// on the same line.
fn endsWithBlock(stmt: *const ast.Stmt) bool {
    return switch (stmt.kind) {
        .@"if", .if_let, .@"while", .@"for", .@"with", .guard, .func, .result_match => true,
        else => false,
    };
}

const Parser = struct {
    loop_break: ?*bool = null,
    export_start: ?Span = null,
    arena: std.mem.Allocator,
    patterns: *Patterns,
    source: Source,
    diags: *diag.List,
    lex: lexer.Lexer,
    tok: Token,
    continuations: []Span = &.{},
    next_id: u32 = 0,
    parsing_cli_default: bool = false,
    run_capture_head: ?Span = null,
    /// Where the expression begins that is now read as a word of a command.
    command_word: ?u32 = null,
    run_stream_form: bool = false,
    atomic_binding_at: ?u32 = null,
    spawn_command: bool = false,
    place_assignments: std.ArrayList(Span) = .empty,
    /// Open parentheses inside the current expression; newlines inside them
    /// are insignificant.
    bracket_depth: u32 = 0,
    /// How many times the program will hold the match arm being parsed: an
    /// arm with alternatives on both sides is checked and compiled for each.
    arm_copies: u32 = 1,
    parenthesized_expr_depth: u32 = 0,
    typed_argument_group: bool = false,
    field_before_block: bool = false,
    /// Where the expression statement being parsed starts: a spaced `(`
    /// after a dotted name there is a command argument, not a call.
    statement_head: ?u32 = null,
    /// Inside a run option's value, where a spaced `(` does not call.
    run_option_value: bool = false,
    depth: u32 = 0,
    block_depth: u32 = 0,
    match_arm_body: ?struct { block_depth: u32, bracket_depth: u32 } = null,
    collect_depth: u32 = 0,
    /// Where the next block stores a leading `|name|` parameter, when it
    /// may have one.
    block_param: ?*?Span = null,
    stream_header: bool = false,
    index_recovery: bool = false,
    key_item: ?[]const u8 = null,
    explicit_item: ?[]const u8 = null,
    failure_variant_start: ?u32 = null,
    item_used: ?*bool = null,
    fold_item: bool = false,
    failure_head: ?u32 = null,
    shorthand_pipeline_depth: ?u32 = null,

    fn advance(self: *Parser) void {
        self.tok = self.lex.next();
        while (self.tok.tag == .backslash and validContinuationEnd(self.source.text[0..self.lex.limit], self.tok.span.start) != null) {
            _ = self.lex.next();
            self.tok = self.lex.next();
        }
        if (self.bracket_depth > 0) {
            while (self.tok.tag == .newline) self.tok = self.lex.next();
        }
    }

    fn text(self: *Parser, span: Span) []const u8 {
        return self.source.slice(span);
    }

    fn isIdent(self: *Parser, word: []const u8) bool {
        return self.tok.tag == .ident and std.mem.eql(u8, self.text(self.tok.span), word);
    }

    fn fail(self: *Parser, code: []const u8, message: []const u8, span: Span, label: []const u8) error{ OutOfMemory, Reported } {
        if (self.tok.tag == .invalid and span.start == self.tok.span.start and self.source.text[span.start] >= 0x80 and std.mem.startsWith(u8, code, "parse.")) {
            for (self.diags.items.items) |reported| {
                if (reported.span.start == span.start and std.mem.eql(u8, reported.code, "lex.unexpected-character")) return error.Reported;
            }
            _ = self.reportUnexpectedCharacter(span.start, "not valid in source") catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return error.Reported,
            };
            return error.Reported;
        }
        try self.diags.add(.{ .code = code, .message = message, .span = span, .label = label });
        return error.Reported;
    }

    fn unsupported(self: *Parser, span: Span, what: []const u8) Error {
        const at, const form = if (self.run_capture_head) |head| .{ head, "`run`" } else .{ span, what };
        const message = try self.diags.fmt("{s} is not supported by zxsh yet", .{form});
        return self.fail("zxsh.unsupported", message, at, "unsupported");
    }

    /// Names a refused literal by its form, so refusals of different
    /// literal kinds are counted apart.
    fn unsupportedLiteral(self: *Parser, span: Span) Error {
        const literal = self.text(span);
        const what = if (std.mem.indexOfScalar(u8, literal, '"')) |quote| blk: {
            const triple = std.mem.startsWith(u8, literal[quote..], "\"\"\"");
            break :blk try self.diags.fmt("this `{s}{s}` string literal", .{ literal[0..quote], if (triple) "\"\"\"" else "\"" });
        } else blk: {
            var end = literal.len;
            while (end > 0 and std.ascii.isAlphabetic(literal[end - 1])) end -= 1;
            if (end == literal.len) break :blk try self.diags.fmt("this float literal", .{});
            break :blk try self.diags.fmt("this `{s}` number literal", .{literal[end..]});
        };
        return self.unsupported(span, what);
    }

    fn expectedExpression(self: *Parser) Error {
        return self.fail("parse.expected-expression", "expected expression", self.tok.span, "expected expression");
    }

    fn keywordLabelBinding(self: *Parser, span: Span) error{OutOfMemory}!void {
        try self.diags.add(.{
            .code = "parse.keyword-label-binding",
            .message = "field labels cannot declare a keyword binding",
            .span = span,
            .label = "supply an explicit value or rename this field to a legal binding name",
        });
    }

    fn reportedKeywordLabelBinding(self: *Parser) bool {
        const items = self.diags.items.items;
        return items.len != 0 and std.mem.eql(u8, items[items.len - 1].code, "parse.keyword-label-binding");
    }

    fn reportReservedName(self: *Parser, span: Span, expected: []const u8) error{OutOfMemory}!void {
        const name = self.text(span);
        try self.diags.add(.{
            .code = "parse.expected-ident",
            .message = try self.diags.fmt("{s}, found reserved word `{s}`", .{ expected, name }),
            .span = span,
            .label = try self.diags.fmt("`{s}` is reserved and cannot be used as a name; rename it, for example `{s}_value`", .{ name, name }),
        });
    }

    fn resumeAfterTerminator(self: *Parser) bool {
        const items = self.diags.items.items;
        return items.len != 0 and std.mem.eql(u8, items[items.len - 1].code, "parse.expected-terminator");
    }

    fn skipTerminators(self: *Parser) void {
        while (self.tok.tag == .newline or self.tok.tag == .semicolon) self.advance();
    }

    /// Skips to the start of the next statement after a reported error. No
    /// block encloses a top-level statement, so an unmatched `}` is consumed;
    /// leaving it would report the same token forever.
    fn recover(self: *Parser) void {
        self.bracket_depth = 0;
        self.depth = 0;
        var braces: u32 = 0;
        var brackets: u32 = 0;
        var parens: u32 = 0;
        var previous: Tag = .eof;
        while (self.tok.tag != .eof) {
            switch (self.tok.tag) {
                .lbrace => braces += 1,
                .lbracket => brackets += 1,
                .rbracket => if (brackets > 0) { brackets -= 1; },
                .lparen => parens += 1,
                .rparen => if (parens > 0) { parens -= 1; },
                .rbrace => {
                    if (braces == 0) {
                        self.advance();
                        return;
                    }
                    braces -= 1;
                },
                .newline, .semicolon => if (braces == 0 and brackets == 0 and parens == 0) {
                    if (self.tok.tag == .semicolon or (previous != .eq and previous != .pipe)) {
                        self.advance();
                        return;
                    }
                },
                else => {},
            }
            if (self.tok.tag != .newline) previous = self.tok.tag;
            self.advance();
        }
    }

    /// Skips to the next statement of the enclosing block, leaving a `}`
    /// that closes it for the block to consume.
    fn recoverInBlock(self: *Parser) void {
        self.bracket_depth = 0;
        var braces: u32 = 0;
        var brackets: u32 = 0;
        var parens: u32 = 0;
        while (self.tok.tag != .eof) {
            switch (self.tok.tag) {
                .lbrace => braces += 1,
                .lbracket => brackets += 1,
                .rbracket => if (brackets > 0) { brackets -= 1; },
                .lparen => parens += 1,
                .rparen => if (parens > 0) { parens -= 1; },
                .rbrace => {
                    if (braces == 0) return;
                    braces -= 1;
                },
                .newline, .semicolon => if (braces == 0 and brackets == 0 and parens == 0) return,
                else => {},
            }
            self.advance();
        }
    }

    fn recoverFromToken(self: *Parser) void {
        var braces: u32 = 0;
        while (self.tok.tag != .eof) {
            const tag = self.tok.tag;
            self.advance();
            if (braces == 0 and (tag == .newline or tag == .semicolon or tag == .rbrace)) return;
            switch (tag) {
                .lbrace => braces += 1,
                .rbrace => braces -= 1,
                else => {},
            }
        }
    }

    fn expectTerminator(self: *Parser, statement: Span, in_block: bool) error{ OutOfMemory, Reported }!void {
        switch (self.tok.tag) {
            .newline, .semicolon, .eof => return,
            .rbrace => if (in_block) return,
            else => {},
        }
        if (self.foreignStatementContinuation(statement)) |diagnostic| {
            try self.diags.add(diagnostic);
            self.recoverFromToken();
            return;
        }
        return self.fail("parse.expected-terminator", "expected statement terminator", self.tok.span, "expected statement terminator");
    }

    fn foreignStatementContinuation(self: *Parser, statement: Span) ?diag.Diagnostic {
        const last = self.source.text[statement.end - 1];
        if (last == '}' and (self.isIdent("catch") or self.isIdent("except"))) {
            return .{
                .code = "parse.foreign-syntax",
                .message = "XSH has no `catch`: `try { ... }` produces a Result",
                .span = self.tok.span,
                .label = "handle the Result with `??`, `match`, or `if let Err(error) = ...`",
            };
        }
        if (last != '?' and self.tok.tag != .question) return null;
        var probe = self.lex;
        var token = self.tok;
        while (true) : (token = probe.next()) switch (token.tag) {
            .colon => return .{
                .code = "parse.foreign-syntax",
                .message = "XSH has no `? :` conditional operator",
                .span = if (self.tok.tag == .question) self.tok.span else .{ .start = statement.end - 1, .end = statement.end },
                .label = "write `if condition { a } else { b }`",
            },
            .newline, .semicolon, .lbrace, .rbrace, .eof => return null,
            else => {},
        };
    }

    fn expect(self: *Parser, tag: Tag, what: []const u8) Error!Token {
        if (self.tok.tag != tag) {
            const message = try self.diags.fmt("expected {s}", .{what});
            return self.fail("parse.expected-token", message, self.tok.span, message);
        }
        const t = self.tok;
        self.advance();
        return t;
    }

    fn expectClosing(self: *Parser, tag: Tag, what: []const u8, previous: Span) error{OutOfMemory}!Span {
        const token = self.tok;
        if (token.tag == tag) {
            self.advance();
            return token.span;
        }
        const message = try self.diags.fmt("expected {s}", .{what});
        try self.diags.add(.{ .code = "parse.expected-token", .message = message, .span = token.span, .label = message });
        return previous;
    }

    const pattern_alias_name_expected = "expected a name after pattern alias `as`";

    fn parsePatternAlias(self: *Parser) Error!ast.ErrorBinding {
        const span = self.tok.span;
        const name = self.text(span);
        const want = pattern_alias_name_expected;
        if (self.tok.tag != .ident) return self.fail("parse.expected-ident", want, span, want);
        if (std.mem.eql(u8, name, "_")) return self.fail("parse.pattern-alias-name", "pattern alias requires a non-discard name", span, "choose a binding name");
        if (isKeyword(name)) {
            try self.reportReservedName(span, want);
            return error.Reported;
        }
        self.advance();
        return .{ .name = name, .span = span };
    }

    fn newExpr(self: *Parser, span: Span, kind: ast.Expr.Kind) Error!*ast.Expr {
        const e = try self.arena.create(ast.Expr);
        e.* = .{ .id = self.next_id, .span = span, .kind = kind };
        self.next_id += 1;
        return e;
    }

    fn newStmt(self: *Parser, span: Span, kind: ast.Stmt.Kind) Error!*ast.Stmt {
        const s = try self.arena.create(ast.Stmt);
        s.* = .{ .span = span, .kind = kind };
        return s;
    }

    fn singleStatementBlock(self: *Parser, stmt: *ast.Stmt) Error!*ast.Block {
        const block = try self.arena.create(ast.Block);
        const stmts = try self.arena.alloc(*ast.Stmt, 1);
        stmts[0] = stmt;
        block.* = .{ .span = stmt.span, .stmts = stmts };
        return block;
    }

    fn enter(self: *Parser, span: Span) Error!void {
        self.depth += 1;
        // XSH measures nesting differently and reports it with its own
        // excerpt; zxsh only bounds its recursion here.
        if (self.depth > max_depth) return self.unsupported(span, "nesting this deep");
    }

    fn leave(self: *Parser) void {
        self.depth -= 1;
    }

    // Statements -----------------------------------------------------------

    fn parseStmt(self: *Parser) Error!*ast.Stmt {
        try self.enter(self.tok.span);
        defer self.leave();
        const start = self.tok.span;
        if (self.tok.tag == .pipe_gt) return self.unsupported(start, "the `|>` operator");
        if (self.tok.tag == .ident) {
            const word = self.text(start);
            if (eqlAny(word, &.{ "fn", "def", "func", "function" }) and self.nextIsFunctionHead()) {
                const message = try self.diags.fmt("XSH declares functions with `proc` (or `pure`), not `{s}`", .{word});
                try self.diags.add(.{ .code = "parse.foreign-syntax", .message = message, .span = start, .label = "write `proc name(param: Type) { ... }`", .help = "replace with `proc` -> proc" });
                return error.Reported;
            }
            if (eqlAny(word, &.{ "local", "declare", "readonly", "typeset" })) {
                var probe = self.lex;
                if (probe.next().tag == .ident and probe.next().tag == .eq) {
                    try self.diags.add(.{
                        .code = "parse.foreign-syntax",
                        .message = try self.diags.fmt("XSH declares variables with `let` or `var`, not `{s}`", .{word}),
                        .span = start,
                        .label = "write `let name = value`, or `var` to allow reassignment",
                        .help = "replace with `let` -> let",
                    });
                    return self.parseLet("var");
                }
            }
            const hyphenated_head: ?Span = self.hyphenatedName();
            if (hyphenated_head) |head| return self.parseHyphenatedStatement(head);
            if (!isKeyword(word)) {
                if (self.postfixIncrement()) |operator| return self.reportIncrement(word, operator);
            }
            if (eqlAny(word, &value_heads) and self.headNamesValue(word)) return self.parseExpressionStatement();
            if (eqlAny(word, &.{ "let", "var", "const" })) return self.parseLet(word);
            if (eqlAny(word, &.{ "pure", "proc", "stream" }) or (std.mem.eql(u8, word, "cli") and !self.nextIsDot())) return self.parseFunc(word);
            if (std.mem.eql(u8, word, "on")) return self.parseSignalHook();
            if (std.mem.eql(u8, word, "test") and self.nextIsName()) return self.parseTest();
            if (std.mem.eql(u8, word, "use") and self.nextIsIdent()) return self.parseUse();
            if (std.mem.eql(u8, word, "type") and self.nextIsIdent()) return self.parseTypeDecl();
            if (std.mem.eql(u8, word, "nominal")) {
                self.advance();
                if (!self.isIdent("type") or !self.nextIsIdent()) return self.unsupported(start, "this nominal declaration");
                const declaration = try self.parseTypeDecl();
                declaration.span = start.join(declaration.span);
                declaration.kind.type_decl.nominal = true;
                return declaration;
            }
            if (std.mem.eql(u8, word, "enum") and self.nextIsIdent()) return self.parseEnum();
            if (std.mem.eql(u8, word, "export") and self.nextIsIdent()) return self.parseExport();
            if (std.mem.eql(u8, word, "if")) return self.parseIf();
            if (std.mem.eql(u8, word, "match")) return self.parseBoundedMatch();
            if (std.mem.eql(u8, word, "while")) return self.parseWhile();
            if (std.mem.eql(u8, word, "loop")) return self.parseLoop();
            if (std.mem.eql(u8, word, "for")) return self.parseFor();
            if (std.mem.eql(u8, word, "without") and self.isWithoutHead()) return self.parseWithout();
            if (std.mem.eql(u8, word, "defer") or std.mem.eql(u8, word, "errdefer")) {
                const on_error = word[0] == 'e';
                self.advance();
                if (self.tok.tag != .lbrace) {
                    const value = try self.parseExpr();
                    const implicit_failure = value.kind == .call or value.kind == .method;
                    const run_failure = value.kind == .run_capture or (value.kind == .@"try" and blk: {
                        var inner = value.kind.@"try";
                        while (inner.kind == .paren) inner = inner.kind.paren;
                        break :blk inner.kind == .run_capture;
                    });
                    if (!implicit_failure and !run_failure and (value.kind != .@"try" or (value.kind.@"try".kind != .call and value.kind.@"try".kind != .method))) return self.unsupported(start, "this defer expression");
                    const action = try self.newStmt(value.span, .{ .expr = value });
                    const block = try self.arena.create(ast.Block);
                    block.* = .{ .span = value.span, .stmts = try self.arena.dupe(*ast.Stmt, &.{action}), .deferred_call = if (implicit_failure or run_failure) .implicit else .propagated };
                    const end = if (self.tok.tag == .semicolon) self.tok.span else value.span;
                    return self.newStmt(start.join(end), .{ .deferred = .{ .body = block, .on_error = on_error } });
                }
                const block = try self.parseBlock();
                return self.newStmt(start.join(block.span), .{ .deferred = .{ .body = block, .on_error = on_error } });
            }
            if (std.mem.eql(u8, word, "return")) return self.parseReturn();
            if (std.mem.eql(u8, word, "yield")) {
                self.advance();
                const splice = self.tok.tag == .at;
                if (splice) self.advance();
                const value = try self.parseExpr();
                const end = if (self.tok.tag == .semicolon) self.tok.span else value.span;
                const yielded = try self.newStmt(start.join(end), .{ .yield = .{ .value = value, .splice = splice } });
                return self.parseStatementModifier(yielded);
            }
            if (std.mem.eql(u8, word, "fail") and self.startsFailureStatement()) {
                self.advance();
                const saved_head = self.failure_head;
                defer self.failure_head = saved_head;
                self.failure_head = self.tok.span.start;
                const value = blk: {
                    const saved_variant = self.failure_variant_start;
                    defer self.failure_variant_start = saved_variant;
                    const dot = self.tok.span;
                    if (self.explicit_item != null and self.tok.tag == .dot and dot.end < self.lex.limit and std.ascii.isUpper(self.source.text[dot.end])) {
                        var probe = self.lex;
                        const variant = probe.next();
                        const open = probe.next();
                        if (variant.tag == .ident and open.tag == .lparen and open.span.start == variant.span.end) self.failure_variant_start = dot.start;
                    }
                    break :blk try self.parseExpr();
                };
                if (self.isIdent("because")) {
                    const because = self.tok.span;
                    self.advance();
                    const cause = try self.parseExpr();
                    const failure = if (value.kind == .variant or value.kind == .variant_payload)
                        self.text(value.span)
                    else
                        try self.diags.fmt("error.failure({s})", .{self.text(value.span)});
                    try self.diags.add(.{
                        .code = "parse.fail-because",
                        .message = "`fail FAILURE because CAUSE` was removed",
                        .span = because.join(cause.span),
                        .label = "pass the cause to `Err`",
                        .note = try self.diags.fmt("write `return Err({s}, cause: {s})`", .{ failure, self.text(cause.span) }),
                    });
                }
                const end = switch (self.tok.tag) {
                    .semicolon, .newline => self.tok.span,
                    .comma => if (self.endsMatchArmBody()) self.tok.span else value.span,
                    else => value.span,
                };
                const failed = try self.newStmt(start.join(end), .{ .@"fail" = value });
                return self.parseStatementModifier(failed);
            }
            if (std.mem.eql(u8, word, "assert")) return self.parseAssert();
            if (std.mem.eql(u8, word, "guard")) return self.parseGuard();
            if (std.mem.eql(u8, word, "break")) return self.parseLoopTransfer(.@"break");
            if (std.mem.eql(u8, word, "continue")) return self.parseLoopTransfer(.@"continue");
            if (eqlAny(word, &.{ "print", "eprint" }) and !self.outputHeadIsExpression()) {
                return self.parseCommand(if (word[0] == 'e') .eprint else .print);
            }
            if (std.mem.eql(u8, word, "run")) {
                const source = self.source.text[0..self.lex.limit];
                const form = if (start.end < source.len and source[start.end] == '.') runValueForm(source, start.end) else null;
                if (form == null or form.?.kind == .stream) return self.parseCommand(.run);
            }
            if (std.mem.eql(u8, word, "wait") and self.nextIsIdent() and blk: {
                var probe = self.lex;
                const next = probe.next();
                break :blk next.tag == .ident and std.mem.eql(u8, self.text(next.span), "until");
            }) return self.parseWaitUntil();
            if (std.mem.eql(u8, word, "exit") and self.operandFollowsOnLine()) {
                self.advance();
                const value = try self.parseExpr();
                return self.parseStatementModifier(try self.newStmt(start.join(value.span), .{ .exit = value }));
            }
            if (std.mem.eql(u8, word, "repeat") and self.startsRepeatStatement()) return self.parseRepeat();
            if (std.mem.eql(u8, word, "error") and self.nextIsName()) return self.parseBoundedErrorDecl();
            if (std.mem.eql(u8, word, "env") and !self.nextIsDot()) {
                if (self.nextIsParen()) return self.parseEnvScope(.env);
                if (self.startsLegacyEnvScope()) return self.parseLegacyEnvScope();
                if (self.scopeCommandHasBlock()) return self.removedScopeCommand(.env);
            }
            if (std.mem.eql(u8, word, "cd")) {
                if (self.nextIsParen()) return self.parseEnvScope(.cwd);
                return self.removedScopeCommand(.cwd);
            }
            if (std.mem.eql(u8, word, "tempdir") and self.startsTempdirScope()) return self.parseEnvScope(.tempdir);
            if (std.mem.eql(u8, word, "atomically") and !self.nextIsReplaceWord()) {
                try self.diags.add(.{ .code = "parse.expected-expression", .message = "expected expression", .span = start, .label = "expected expression" });
                return error.RecoverFromToken;
            }
            if (std.mem.eql(u8, word, "atomically")) return self.parseAtomically(start);
            if (eqlAny(word, &unsupported_heads) and !eqlAny(word, &.{ "try", "within", "spawn" }) and !(eqlAny(word, &.{ "env", "cli" }) and self.nextIsDot())) {
                const what = try self.diags.fmt("`{s}`", .{word});
                return self.unsupported(start, what);
            }
            var probe = self.lex;
            const next = probe.next();
            const separated = next.span.start > start.end;
            const command_word = switch (next.tag) {
                .ident => !eqlAny(self.text(next.span), &.{ "and", "or", "is", "in", "not", "as", "when", "unless" }),
                .string, .string_other, .fstring, .int, .number_other, .dollar, .at => true,
                .lparen => separated,
                .minus => blk: {
                    const operand = probe.next();
                    break :blk separated and operand.span.start == next.span.end;
                },
                else => false,
            };
            if (command_word and separated and !isKeyword(word) and !(std.mem.eql(u8, word, "ctx") and self.startsErrorContext())) {
                return self.parseProcCommand(.{ .span = start, .name = word });
            }
        }
        return self.parseExpressionStatement();
    }

    /// Whether a statement that begins with `word`, one of `value_heads`, uses
    /// it as the name of a binding or a function.
    fn headNamesValue(self: *Parser, word: []const u8) bool {
        if (self.hyphenatedAssignment(self.tok.span)) return true;
        var probe = self.lex;
        const next = probe.next();
        const cd = std.mem.eql(u8, word, "cd");
        if (cd and (next.tag == .dot or next.tag == .slash)) return false;
        const glued = next.span.start == self.tok.span.end;
        if (glued) switch (next.tag) {
            .lparen => return !(cd or std.mem.eql(u8, word, "env")) or !self.startsContextScope(),
            .dot, .lbracket, .question => return true,
            else => {},
        };
        const bare = !eqlAny(word, &.{ "cd", "exit", "print", "eprint" });
        return switch (next.tag) {
            .newline => bare or while (true) switch (probe.next().tag) {
                .newline => {},
                .pipe_gt => break true,
                else => break false,
            },
            .semicolon, .rbrace, .eof => bare,
            .pipe_gt => !cd,
            else => self.binaryAfterName(&probe, next, glued),
        };
    }

    /// Whether the `(` after `cd` or `env` closes before a block, which makes
    /// the word a scope rather than a call.
    fn startsContextScope(self: *Parser) bool {
        var probe = self.lex;
        var depth: usize = 0;
        while (true) {
            switch (probe.next().tag) {
                .lparen => depth += 1,
                .rparen => {
                    depth -|= 1;
                    if (depth == 0) break;
                },
                .eof => return false,
                else => {},
            }
        }
        while (true) switch (probe.next().tag) {
            .newline => {},
            .lbrace => return true,
            else => return false,
        };
    }

    fn parseExpressionStatement(self: *Parser) Error!*ast.Stmt {
        const outer_head = self.statement_head;
        self.statement_head = self.tok.span.start;
        const parsed_value = self.parseExpr();
        self.statement_head = outer_head;
        const value = try parsed_value;
        if (value.kind == .scope and value.kind.scope.kind == .@"with") return value.kind.scope;
        if (value.kind == .pipeline and value.kind.pipeline.stage == .each and !value.eachUsesCallback()) {
            const pipeline = value.kind.pipeline;
            return self.newStmt(value.span, .{ .@"for" = .{
                .binding = .{ .name = pipeline.binding },
                .iterable = pipeline.iterable,
                .body = pipeline.body,
                .pipeline = true,
            } });
        }
        if (assignmentOp(self.tok.tag)) |assign_op| {
            if (value.kind == .env_string) {
                self.advance();
                const rhs = try self.parseExpr();
                return self.parseStatementModifier(try self.newStmt(value.span.join(rhs.span), .{ .env_assign = .{
                    .name = value.kind.env_string,
                    .op = assign_op,
                    .value = rhs,
                } }));
            }
            var root = value;
            while (true) {
                root = switch (root.kind) {
                    .field => |f| if (f.access == .direct) f.target else return self.unsupported(value.span, "assignment to this target"),
                    .index => |i| if (i.access == .direct) i.target else return self.unsupported(value.span, "assignment to this target"),
                    .name => break,
                    else => return self.unsupported(value.span, "assignment to this target"),
                };
            }
            if (value.kind != .name) try self.place_assignments.append(self.arena, value.span);
            self.advance();
            const rhs = try self.parseExpr();
            return self.parseStatementModifier(try self.newStmt(value.span.join(rhs.span), .{ .assign = .{
                .name = root.kind.name,
                .name_span = root.span,
                .target = if (value.kind == .name) null else value,
                .op = assign_op,
                .value = rhs,
            } }));
        }
        if (value.kind == .field and value.kind.field.target.kind == .name) switch (self.tok.tag) {
            .newline, .semicolon, .eof, .rbrace => {},
            .comma => if (!self.endsMatchArmBody()) return self.moduleCommand(value),
            else => return self.moduleCommand(value),
        };
        return self.parseStatementModifier(try self.newStmt(value.span, .{ .expr = value }));
    }

    fn moduleCommand(self: *Parser, value: *const ast.Expr) Error!*ast.Stmt {
        const field = value.kind.field;
        if (field.access != .direct or !std.mem.eql(u8, field.target.kind.name, "fs") or !host.removedFsFunction(field.name))
            return self.unsupported(value.span, "a module function called in command style");
        var span = value.span;
        while (!scopeCommandEnd(self.tok)) span = span.join(scopeCommandWord(&self.lex, &self.tok));
        const call = try self.newExpr(span, .{ .method = .{
            .receiver = field.target,
            .name = field.name,
            .name_span = field.name_span,
            .args = &.{},
            .removed_fs_command = true,
        } });
        return self.newStmt(span, .{ .expr = call });
    }

    const ProcCommandHead = struct { span: Span, name: []const u8 };

    fn binaryOperatorTag(tag: Tag) bool {
        return switch (tag) {
            .minus, .plus, .star, .slash, .percent, .eqeq, .neq, .lt, .le, .gt, .ge, .qq, .pipe, .pipe_pipe, .amp, .amp_amp => true,
            else => false,
        };
    }

    fn binaryAfterName(self: *Parser, probe: *lexer.Lexer, token: Token, glued: bool) bool {
        return switch (token.tag) {
            // A comment or the end of a line right after the sign leaves it a word.
            .minus => glued or (probe.next().span.start != token.span.end and !std.mem.startsWith(u8, self.source.text[token.span.end..self.lex.limit], "#") and
                !std.mem.startsWith(u8, self.source.text[token.span.end..self.lex.limit], "\r\n")),
            .ident => eqlAny(self.text(token.span), &.{ "and", "or", "not", "in", "is", "as" }),
            else => binaryOperatorTag(token.tag),
        };
    }

    fn binaryAfterDotted(self: *Parser, probe: *lexer.Lexer, token: Token) bool {
        if (binaryOperatorTag(token.tag)) return true;
        if (token.tag != .ident) return false;
        const word = self.text(token.span);
        if (eqlAny(word, &.{ "and", "or", "in", "is", "as" })) return true;
        if (!std.mem.eql(u8, word, "not")) return false;
        const second = probe.next();
        return second.tag == .ident and std.mem.eql(u8, self.text(second.span), "in");
    }

    fn hyphenatedAssignment(self: *const Parser, head: Span) bool {
        const source = self.source.text[0..self.lex.limit];
        var probe = lexer.Lexer.init(self.source.text, head.end, self.lex.limit);
        var token = probe.next();
        while (true) {
            switch (token.tag) {
                .dot => {
                    const member = probe.next();
                    if (member.tag != .ident) return false;
                    const member_end = hyphenatedTailEnd(source, member.span.end);
                    probe = lexer.Lexer.init(self.source.text, member_end, self.lex.limit);
                    token = probe.next();
                },
                .lbracket => {
                    var depth: u32 = 1;
                    while (depth != 0) {
                        token = probe.next();
                        switch (token.tag) {
                            .lbracket => depth += 1,
                            .rbracket => depth -= 1,
                            .eof => return false,
                            else => {},
                        }
                    }
                    token = probe.next();
                },
                else => {
                    if (assignmentOp(token.tag) != null) return true;
                    return switch (token.tag) {
                        .plus, .minus, .star, .slash, .percent => probe.next().tag == .eq,
                        else => false,
                    };
                },
            }
        }
    }

    fn scanDottedProcHead(self: *Parser, head: Span) Error!ProcCommandHead {
        const source = self.source.text[0..self.lex.limit];
        var end = head.end;
        var dotted = false;
        var name: std.ArrayList(u8) = .empty;
        while (true) {
            var lookahead = lexer.Lexer.init(self.source.text, end, self.lex.limit);
            const dot = lookahead.next();
            if (dot.tag != .dot) break;
            const member = lookahead.next();
            if (member.tag != .ident) break;
            const member_end = hyphenatedTailEnd(source, member.span.end);
            const member_text = self.source.text[member.span.start..member_end];
            if (isKeyword(member_text)) break;
            if (!dotted) {
                dotted = true;
                try name.appendSlice(self.arena, self.text(head));
            }
            try name.append(self.arena, '.');
            try name.appendSlice(self.arena, member_text);
            end = member_end;
        }
        return .{
            .span = .{ .start = head.start, .end = end },
            .name = if (dotted) try name.toOwnedSlice(self.arena) else self.text(head),
        };
    }

    fn parseHyphenatedStatement(self: *Parser, head: Span) Error!*ast.Stmt {
        if (self.incrementAfter(head.end)) |operator| return self.reportIncrement(self.text(head), operator);
        if (self.hyphenatedAssignment(head)) return self.fail("parse.expected-ident", "expected assignment target", head, "expected assignment target");
        const command_head = try self.scanDottedProcHead(head);

        var after_dotted_probe = lexer.Lexer.init(self.source.text, command_head.span.end, self.lex.limit);
        const after_dotted = after_dotted_probe.next();
        const after_dotted_glued = after_dotted.span.start == command_head.span.end;
        const postfix_guard = after_dotted.tag == .ident and eqlAny(self.text(after_dotted.span), &.{ "when", "unless" });
        const dotted_command = command_head.span.end != head.end and !after_dotted_glued and switch (after_dotted.tag) {
            .newline, .semicolon, .rbrace, .eof, .pipe_gt => false,
            else => !postfix_guard and !self.binaryAfterDotted(&after_dotted_probe, after_dotted),
        };
        if (dotted_command) return self.parseProcCommand(command_head);

        var probe = lexer.Lexer.init(self.source.text, head.end, self.lex.limit);
        const next = probe.next();
        const glued = next.span.start == head.end;
        var pipeline = next.tag == .pipe_gt;
        if (!pipeline and next.tag == .newline) {
            var continued = probe;
            var token = continued.next();
            while (token.tag == .newline) token = continued.next();
            pipeline = token.tag == .pipe_gt;
        }
        const postfix = switch (next.tag) {
            .lparen, .lbracket, .dot, .dotdot, .question => glued,
            else => false,
        };
        const expression = postfix or self.binaryAfterName(&probe, next, glued) or pipeline;
        if (expression) return self.fail("parse.expected-expression", "expected expression", head, "expected expression");
        return self.parseProcCommand(command_head);
    }

    fn parseProcCommand(self: *Parser, head: ProcCommandHead) Error!*ast.Stmt {
        const scanned = try self.scanCommand(.print, head.span, head.span.end, .statement);
        const name = try self.newExpr(head.span, .{ .name = head.name });
        const end = if (self.tok.tag == .question) end: {
            const span = self.tok.span;
            self.advance();
            break :end span;
        } else scanned.end;
        const statement = try self.newStmt(head.span.join(end), .{ .expr = name });
        statement.command_head = head.span;
        return self.parseStatementModifier(statement);
    }
    fn assignmentOp(tag: Tag) ?ast.AssignOp {
        return switch (tag) {
            .eq => .set,
            .plus_eq => .add,
            .minus_eq => .sub,
            .star_eq => .mul,
            .slash_eq => .div,
            .percent_eq => .rem,
            else => null,
        };
    }

    fn outputHeadIsExpression(self: *const Parser) bool {
        var probe = self.lex;
        const next = probe.next();
        if (assignmentOp(next.tag) != null) return true;
        return next.span.start == self.tok.span.end and switch (next.tag) {
            .lparen, .dot, .lbracket, .question => true,
            else => false,
        };
    }

    const Snapshot = struct {
        lex: lexer.Lexer,
        tok: Token,
        next_id: @FieldType(Parser, "next_id"),
        depth: @FieldType(Parser, "depth"),
        bracket_depth: @FieldType(Parser, "bracket_depth"),
        collect_depth: @FieldType(Parser, "collect_depth"),
        field_before_block: bool,
        parsing_cli_default: bool,
        block_param: @FieldType(Parser, "block_param"),
        index_recovery: bool,
        places: usize,
        loop_break: ?bool,
        diagnostics: usize,
    };

    fn snapshot(self: *Parser) Snapshot {
        return .{
            .lex = self.lex,
            .tok = self.tok,
            .next_id = self.next_id,
            .depth = self.depth,
            .bracket_depth = self.bracket_depth,
            .collect_depth = self.collect_depth,
            .field_before_block = self.field_before_block,
            .parsing_cli_default = self.parsing_cli_default,
            .block_param = self.block_param,
            .index_recovery = self.index_recovery,
            .places = self.place_assignments.items.len,
            .loop_break = if (self.loop_break) |flag| flag.* else null,
            .diagnostics = self.diags.items.items.len,
        };
    }

    fn restore(self: *Parser, saved: Snapshot) void {
        self.lex = saved.lex;
        self.tok = saved.tok;
        self.next_id = saved.next_id;
        self.depth = saved.depth;
        self.bracket_depth = saved.bracket_depth;
        self.collect_depth = saved.collect_depth;
        self.field_before_block = saved.field_before_block;
        self.parsing_cli_default = saved.parsing_cli_default;
        self.block_param = saved.block_param;
        self.index_recovery = saved.index_recovery;
        self.place_assignments.shrinkRetainingCapacity(saved.places);
        if (saved.loop_break) |flag| self.loop_break.?.* = flag;
        self.diags.items.shrinkRetainingCapacity(saved.diagnostics);
    }

    fn parseBoundedErrorDecl(self: *Parser) Error!*ast.Stmt {
        const saved = self.snapshot();
        return self.parseErrorDecl() catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Reported, error.RecoverFromToken => {
                self.restore(saved);
                return self.unsupported(saved.tok.span, "`error` declarations");
            },
        };
    }

    fn parseBoundedMatch(self: *Parser) Error!*ast.Stmt {
        const saved = self.snapshot();
        if (self.parseResultMatch()) |statement| return statement else |err| {
            try self.keepMatchPatternError(saved.diagnostics, err);
            if (self.diags.items.items.len > saved.diagnostics and std.mem.eql(u8, self.diags.items.items[self.diags.items.items.len - 1].code, "parse.expected-pattern")) return error.Reported;
        }
        self.restore(saved);
        if (self.parseConstructorMatch(.statement)) |expression| return self.newStmt(expression.span, .{ .expr = expression }) else |err| try self.keepMatchPatternError(saved.diagnostics, err);
        self.restore(saved);
        return self.unsupported(saved.tok.span, "`match`");
    }

    const record_pattern_close = "`}` after record pattern";
    const grouped_pattern_close = "expected `)` after grouped pattern";

    fn keepMatchPatternError(self: *Parser, first: usize, err: Error) Error!void {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        for (self.diags.items.items[first..]) |item| {
            if (std.mem.eql(u8, item.code, "parse.pattern-alias-name") or
                std.mem.eql(u8, item.code, "parse.list-pattern-rest") or
                std.mem.eql(u8, item.code, "parse.text-pattern-hole") or
                std.mem.eql(u8, item.code, "check.pattern-test-binding") or
                std.mem.eql(u8, item.code, "check.pattern-test-alternation") or
                // A record element has committed to its pattern grammar. In
                // particular, a named record rest is not a list rest binding.
                (std.mem.eql(u8, item.code, "parse.expected-token") and
                    (std.mem.eql(u8, item.message, "expected " ++ record_pattern_close) or
                        std.mem.eql(u8, item.message, grouped_pattern_close))) or
                (std.mem.eql(u8, item.code, "parse.expected-ident") and
                    std.mem.startsWith(u8, item.message, pattern_alias_name_expected))) return error.Reported;
        }
    }

    fn parseConstructorMatch(self: *Parser, context: MatchArmContext) Error!*ast.Expr {
        const start = self.tok.span;
        const subject = try self.parseMatchSubject();
        if (!self.isIdent("Ok") and !self.isIdent("Err")) return self.unsupported(self.tok.span, "this match pattern");
        return self.parseScalarMatchArms(start, subject, context);
    }

    fn parseMatchSubject(self: *Parser) Error!*ast.Expr {
        self.advance();
        const value = blk: {
            const previous = self.field_before_block;
            self.field_before_block = true;
            defer self.field_before_block = previous;
            break :blk try self.parseExpr();
        };
        try self.openMatchArms();
        return value;
    }

    fn nextIsDot(self: *Parser) bool {
        var probe = self.lex;
        return probe.next().tag == .dot;
    }

    fn nextIsParen(self: *Parser) bool {
        var probe = self.lex;
        return probe.next().tag == .lparen;
    }

    fn nextIsIdent(self: *Parser) bool {
        var probe = self.lex;
        return probe.next().tag == .ident;
    }

    fn nextIsName(self: *Parser) bool {
        var probe = self.lex;
        const next = probe.next();
        return next.tag == .ident and !isKeyword(self.text(next.span));
    }

    fn nextIsReplaceWord(self: *Parser) bool {
        var probe = self.lex;
        const next = probe.next();
        return next.tag == .ident and std.mem.eql(u8, self.text(next.span), "replace");
    }

    fn parseAtomically(self: *Parser, start: Span) Error!*ast.Stmt {
        if (!self.nextIsReplaceWord()) return self.fail("parse.expected-expression", "expected expression", start, "expected expression");
        self.advance();
        const replace = self.tok.span;
        self.advance();
        const destination = destination: {
            const saved_field = self.field_before_block;
            const saved_binding = self.atomic_binding_at;
            self.field_before_block = true;
            self.atomic_binding_at = self.findAtomicBinding();
            defer {
                self.field_before_block = saved_field;
                self.atomic_binding_at = saved_binding;
            }
            break :destination try self.parseExpr();
        };
        if (!self.isIdent("as")) {
            const message = "expected `as NAME` after the destination of `atomically replace`";
            return self.fail("parse.expected-keyword", message, self.tok.span, message);
        }
        const as_word = self.tok.span;
        self.advance();
        const expected = "expected a name for the temporary path after `as`";
        if (self.tok.tag != .ident) return self.fail("parse.expected-ident", expected, self.tok.span, expected);
        const name_span = self.tok.span;
        const name = self.text(name_span);
        if (isKeyword(name)) {
            try self.reportReservedName(name_span, expected);
            return error.Reported;
        }
        self.advance();
        const body = try self.parseBlock();
        const hidden = "%dest";

        const destination_type = try self.arena.create(ast.TypeExpr);
        destination_type.* = .{ .name = "Path", .span = destination.span, .args = &.{} };
        const bind_destination = try self.newStmt(start.join(destination.span), .{ .let = .{
            .mutable = false, .constant = false, .name = hidden, .name_span = start, .ty = destination_type, .value = destination,
        } });

        const fs = try self.newExpr(start, .{ .name = "fs" });
        const beside = try self.newExpr(start, .{ .name = hidden });
        const sibling = try self.newExpr(start.join(replace), .{ .method = .{
            .receiver = fs, .name = "temp_sibling", .name_span = replace, .args = try self.arena.dupe(*ast.Expr, &.{beside}),
        } });
        const temporary_span = as_word.join(name_span);
        const temporary = try self.newExpr(temporary_span, .{ .@"try" = sibling });
        const bind_temporary = try self.newStmt(temporary_span, .{ .let = .{
            .mutable = false, .constant = false, .name = name, .name_span = name_span, .ty = null, .value = temporary,
        } });

        const temporary_path = try self.newExpr(name_span, .{ .name = name });
        const yes_missing = try self.newExpr(start, .{ .boolean = true });
        const discard = try self.newExpr(name_span, .{ .method = .{
            .receiver = temporary_path, .name = "remove", .name_span = name_span, .args = &.{},
            .named = try self.arena.dupe(ast.NamedArg, &.{.{ .name = "missing_ok", .name_span = start, .value = yes_missing, .span = start }}),
        } });
        const discard_block = try self.singleStatementBlock(try self.newStmt(name_span, .{ .expr = discard }));
        discard_block.deferred_call = .implicit;
        const cleanup = try self.newStmt(name_span, .{ .deferred = .{ .body = discard_block, .on_error = false } });

        const execute = try self.newStmt(body.span, .{ .expr = try self.newExpr(body.span, .{ .block = body }) });
        const source = try self.newExpr(name_span, .{ .name = name });
        const to = try self.newExpr(destination.span, .{ .name = hidden });
        const overwrite = try self.newExpr(as_word, .{ .boolean = true });
        const move = try self.newExpr(replace.join(destination.span), .{ .method = .{
            .receiver = source, .name = "rename", .name_span = replace, .args = &.{},
            .named = try self.arena.dupe(ast.NamedArg, &.{
                .{ .name = "to", .name_span = start, .value = to, .span = start },
                .{ .name = "overwrite", .name_span = start, .value = overwrite, .span = start },
            }),
        } });
        const publish_span = replace.join(as_word);
        const publish = try self.newStmt(publish_span, .{ .expr = try self.newExpr(publish_span, .{ .@"try" = move }) });

        const scope = try self.arena.create(ast.Block);
        const whole = start.join(body.span);
        scope.* = .{ .span = replace.join(body.span), .stmts = try self.arena.dupe(*ast.Stmt, &.{ bind_destination, bind_temporary, cleanup, execute, publish }), .atomic_replacement = true };
        return self.newStmt(whole, .{ .expr = try self.newExpr(scope.span, .{ .block = scope }) });
    }

    fn findAtomicBinding(self: *const Parser) ?u32 {
        var probe = self.lex;
        var token = self.tok;
        var depth: usize = 0;
        while (true) : (token = probe.next()) {
            switch (token.tag) {
                .ident => if (depth == 0 and std.mem.eql(u8, self.source.slice(token.span), "as")) {
                    var binding = probe;
                    if (binding.next().tag == .ident and binding.next().tag == .lbrace) return token.span.start;
                },
                .lparen, .lbracket, .lbrace => depth += 1,
                .rparen, .rbracket, .rbrace => {
                    if (depth == 0) return null;
                    depth -= 1;
                },
                .semicolon => if (depth == 0) return null,
                .eof => return null,
                else => {},
            }
        }
    }

    fn startsTempdirScope(self: *Parser) bool {
        var probe = self.lex;
        if (probe.next().tag != .ident) return false;
        const head = probe.next();
        return head.tag == .lbrace or (head.tag == .ident and std.mem.eql(u8, self.text(head.span), "at"));
    }

    fn nextIsFunctionHead(self: *Parser) bool {
        var probe = self.lex;
        if (probe.next().tag != .ident) return false;
        const tag = probe.next().tag;
        return tag == .lparen or tag == .lbrace;
    }

    fn startsFailureStatement(self: *Parser) bool {
        var probe = self.lex;
        const next = probe.next();
        if (next.span.start == self.tok.span.end or assignmentOp(next.tag) != null) return false;
        return switch (next.tag) {
            .newline, .eof, .semicolon, .rbrace => false,
            else => !self.binaryAfterName(&probe, next, false),
        };
    }

    fn operandFollowsOnLine(self: *Parser) bool {
        var probe = self.lex;
        const t = probe.next();
        return switch (t.tag) {
            .newline, .eof, .semicolon, .rbrace => false,
            else => true,
        };
    }

    fn parseLet(self: *Parser, word: []const u8) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        if (self.tok.tag == .lbracket or (self.tok.tag == .lbrace and std.mem.eql(u8, word, "const"))) return self.unsupported(self.tok.span, "destructuring");
        if (self.tok.tag == .lbrace) {
            const fields = (try self.parseBindingFields(null)).fields;
            const ty = if (self.tok.tag == .colon) blk: {
                self.advance();
                break :blk try self.parseDeclaredType();
            } else null;
            _ = try self.expect(.eq, "`=` in binding");
            const value = try self.parseExpr();
            return self.newStmt(start.join(value.span), .{ .let = .{
                .mutable = std.mem.eql(u8, word, "var"),
                .constant = false,
                .name = null,
                .name_span = start,
                .fields = fields,
                .ty = ty,
                .value = value,
            } });
        }
        if (self.hyphenatedName()) |span| {
            return self.fail("parse.expected-ident", "expected binding name", span, "expected binding name");
        }
        if (self.tok.tag == .ident and isKeyword(self.text(self.tok.span))) return self.reservedName("expected binding name");
        if (self.tok.tag != .ident) {
            return self.fail("parse.expected-ident", "expected binding name", self.tok.span, "expected binding name");
        }
        const name_span = self.tok.span;
        const name_text = self.text(name_span);
        const name: ?[]const u8 = if (std.mem.eql(u8, name_text, "_")) null else name_text;
        self.advance();
        var ty: ?*ast.TypeExpr = null;
        if (self.tok.tag == .colon) {
            self.advance();
            ty = try self.parseDeclaredType();
        }
        _ = try self.expect(.eq, "`=` in binding");
        const value = try self.parseExpr();
        return self.newStmt(start.join(value.span), .{ .let = .{
            .mutable = std.mem.eql(u8, word, "var"),
            .constant = std.mem.eql(u8, word, "const"),
            .name = name,
            .name_span = name_span,
            .ty = ty,
            .value = value,
        } });
    }

    fn hyphenatedName(self: *const Parser) ?Span {
        if (self.tok.tag != .ident) return null;
        const source = self.source.text[0..self.lex.limit];
        var end = self.tok.span.end;
        if (end == source.len or source[end] != '-') return null;
        end = hyphenatedTailEnd(source, end);
        return .{ .start = self.tok.span.start, .end = end };
    }

    fn reservedName(self: *Parser, expectation: []const u8) Error {
        const word = self.text(self.tok.span);
        const message = try self.diags.fmt("{s}, found reserved word `{s}`", .{ expectation, word });
        const label = try self.diags.fmt("`{s}` is reserved and cannot be used as a name; rename it, for example `{s}_value`", .{ word, word });
        return self.fail("parse.expected-ident", message, self.tok.span, label);
    }

    const BindingFields = struct { fields: []const ast.BindingField, close: Span };

    /// The fields of a pattern whose arm has no place for a literal yet.
    fn parsePatternFields(self: *Parser) Error![]const ast.BindingField {
        var literals: std.ArrayList(ast.ErrorFieldLiteral) = .empty;
        const fields = (try self.parseBindingFields(&literals)).fields;
        if (literals.items.len != 0) return self.unsupported(literals.items[0].span, "a literal field in this pattern");
        return fields;
    }

    fn parseBindingFields(self: *Parser, literals: ?*std.ArrayList(ast.ErrorFieldLiteral)) Error!BindingFields {
        try self.enter(self.tok.span);
        defer self.leave();
        const saved_depth = self.bracket_depth;
        defer self.bracket_depth = saved_depth;
        self.bracket_depth += 1;
        _ = try self.expect(.lbrace, "`{`");
        var fields: std.ArrayList(ast.BindingField) = .empty;
        while (self.tok.tag != .rbrace) {
            if (self.tok.tag == .dotdot) {
                self.advance();
                if (self.tok.tag == .comma) self.advance();
                break;
            }
            if (self.tok.tag != .ident) return self.fail("parse.expected-ident", "expected field name", self.tok.span, "expected field name");
            const span = self.tok.span;
            const name = self.text(span);
            self.advance();
            var target: @FieldType(ast.BindingField, "target") = .{ .name = name };
            var end = span;
            var literal_field = false;
            if (self.tok.tag == .colon) {
                self.advance();
                if (literals != null and (self.tok.tag == .int or self.tok.tag == .string or self.isIdent("true") or self.isIdent("false"))) {
                    const literal = try self.parsePrimary();
                    try literals.?.append(self.arena, .{ .name = name, .span = span.join(literal.span), .value = literal });
                    literal_field = true;
                } else if (self.tok.tag == .lbrace) {
                    const nested = try self.parseBindingFields(null);
                    target = .{ .record = nested.fields };
                    end = nested.close;
                } else {
                    if (self.tok.tag != .ident or isKeyword(self.text(self.tok.span))) return self.fail("parse.expected-ident", "expected binding name", self.tok.span, "expected binding name");
                    const binding = self.text(self.tok.span);
                    target = .{ .name = if (std.mem.eql(u8, binding, "_")) null else binding };
                    end = self.tok.span;
                    self.advance();
                }
            } else if (isKeyword(name)) {
                try self.keywordLabelBinding(span);
                return error.Reported;
            }
            if (!literal_field) try fields.append(self.arena, .{ .name = name, .span = span.join(end), .target = target });
            if (self.tok.tag != .comma) break;
            self.advance();
        }
        self.bracket_depth = saved_depth;
        const close = (try self.expect(.rbrace, "`}`")).span;
        return .{ .fields = try fields.toOwnedSlice(self.arena), .close = close };
    }

    fn parseType(self: *Parser) Error!*ast.TypeExpr {
        return self.parseTypeArguments(.expression);
    }

    fn parseDeclaredType(self: *Parser) Error!*ast.TypeExpr {
        return self.parseTypeArguments(.declaration);
    }

    /// Whether the `{` starts a record shape. A block can follow a missing type too,
    /// and no statement starts with a label.
    fn labelFollows(self: *const Parser) bool {
        var probe = self.lex;
        var label = probe.next();
        while (label.tag == .newline) label = probe.next();
        return label.tag == .ident and probe.next().tag == .colon;
    }

    /// A record shape where a type name belongs is read, so that the rest of the line
    /// still parses.
    fn rejectInlineRecordType(self: *Parser) Error!*ast.TypeExpr {
        const shape = try self.parseSchema();
        const written = self.text(shape.span);
        const shown = if (std.mem.indexOfScalar(u8, written, '\n') != null or std.mem.indexOfScalar(u8, written[1..], '{') != null) "{...}" else written;
        try self.diags.add(.{
            .code = "parse.expected-ident",
            .message = "a record type needs a name before it can be used here",
            .span = shape.span,
            .label = "expected type name",
            .help = try self.diags.fmt("declare the record on its own line, `type Row = {s}`, then write `Row` here", .{shown}),
        });
        if (self.tok.tag == .question) self.advance();
        return shape;
    }

    const TypeContext = enum { expression, declaration, declared_argument };

    fn parseTypeArguments(self: *Parser, context: TypeContext) Error!*ast.TypeExpr {
        if (self.tok.tag != .ident) {
            if (self.tok.tag == .lbrace and self.labelFollows()) return self.rejectInlineRecordType();
            return self.fail("parse.expected-ident", "expected type name", self.tok.span, "expected type name");
        }
        const span = self.tok.span;
        if (eqlAny(self.text(span), &.{ "proc", "pure" })) return self.parseCallableType();
        if (self.isIdent("stream")) return self.unsupported(span, "stream callable types");
        self.advance();
        var module: ?[]const u8 = null;
        var name_span = span;
        if (self.tok.tag == .dot and self.tok.span.start == span.end) {
            self.advance();
            if (self.tok.tag != .ident) return self.fail("parse.expected-ident", "expected type name", self.tok.span, "expected type name");
            module = self.text(span);
            name_span = self.tok.span;
            self.advance();
        }
        var args: std.ArrayList(*ast.TypeExpr) = .empty;
        var end = name_span;
        if (self.tok.tag == .lbracket) {
            try self.enter(self.tok.span);
            defer self.leave();
            self.advance();
            while (true) {
                try args.append(self.arena, try self.parseTypeArguments(if (context == .expression) .expression else .declared_argument));
                if (self.tok.tag == .comma) {
                    self.advance();
                    continue;
                }
                break;
            }
            const close = self.tok.span;
            const paired = self.tok.tag == .gt and close.end < self.lex.limit and self.source.text[close.end] == '>';
            var angle = close;
            if (paired) angle.end += 1;
            if (self.tok.tag == .ge or (context == .expression and self.tok.tag == .gt)) {
                try self.diags.add(try self.diags.withEdit(self.source, .{
                    .code = "parse.expected-token",
                    .message = "type arguments close with `]`, not `>`",
                    .span = angle,
                    .label = "write `]` here",
                    .note = "the rule: type arguments are written in square brackets, as in `List[Int]` and `Map[Str, Int]`",
                }, "close the type arguments with `]`", .{ .span = angle, .replacement = if (paired) "]]" else if (self.tok.tag == .ge) "] =" else "]" }));
                return error.Reported;
            }
            end = if (self.tok.tag == .gt) blk: {
                if (paired) {
                    if (context != .declared_argument)
                        return self.fail("parse.expected-token", "`>>` closes two type argument lists, but only one is open", angle, "write `>` here");
                    // The second close belongs to the enclosing type, even in `>>=`.
                    self.tok = .{ .tag = .rbracket, .span = .{ .start = close.end, .end = angle.end } };
                    self.lex.pos = angle.end;
                } else self.advance();
                break :blk close;
            } else (try self.expect(.rbracket, "`]`")).span;
        }
        var optional = false;
        if (self.tok.tag == .qq and self.tok.span.start == end.end) return self.unsupported(self.tok.span, "a repeated `?` in a type");
        if (self.tok.tag == .question and self.tok.span.start == end.end) {
            optional = true;
            end = self.tok.span;
            self.advance();
        }
        const t = try self.arena.create(ast.TypeExpr);
        t.* = .{ .name = self.text(name_span), .span = span.join(end), .args = try args.toOwnedSlice(self.arena), .optional = optional, .module = module };
        return t;
    }

    fn parseCallableType(self: *Parser) Error!*ast.TypeExpr {
        const start = self.tok.span;
        const kind: ast.FuncKind = if (self.isIdent("pure")) .pure else .proc;
        self.advance();
        _ = try self.expect(.lparen, "`(`");
        var params: std.ArrayList(ast.Param) = .empty;
        var reported_untyped = false;
        self.skipNewlines();
        while (self.tok.tag != .rparen) {
            const rest = self.tok.tag == .dotdot;
            if (rest) {
                self.advance();
                try self.lastSpreadDot();
            }
            const name = (try self.expect(.ident, "parameter name")).span;
            const ty = if (self.tok.tag == .colon) blk: {
                self.advance();
                break :blk try self.parseType();
            } else null;
            const default = if (self.tok.tag == .eq) blk: {
                self.advance();
                break :blk try self.parseExpr();
            } else null;
            if (ty == null and default == null) {
                const message = "expected `:` or default value after parameter name";
                if (self.tok.tag != .comma and self.tok.tag != .rparen) {
                    return self.fail("parse.expected-param-type", message, self.tok.span, message);
                }
                if (!reported_untyped) {
                    const label = try self.diags.fmt("parameters declare their types: write `{s}: Type`", .{self.text(name)});
                    try self.diags.add(.{ .code = "parse.expected-param-type", .message = message, .span = name, .label = label });
                    reported_untyped = true;
                }
            }
            try params.append(self.arena, .{ .name = self.text(name), .span = name, .ty = ty, .default = default, .rest = rest });
            self.skipNewlines();
            if (self.tok.tag != .comma) break;
            self.advance();
            self.skipNewlines();
        }
        _ = try self.expect(.rparen, "`)`");
        const effects = if (kind == .proc and self.tok.tag == .lbracket) try self.parseEffects() else null;
        _ = try self.expect(.arrow, "`->`");
        const ret = try self.parseType();
        const result = try self.arena.create(ast.TypeExpr);
        result.* = .{ .name = self.text(start), .span = start.join(ret.span), .args = &.{}, .callable_type = .{ .kind = kind, .params = try params.toOwnedSlice(self.arena), .ret = ret, .effects = effects } };
        return result;
    }

    fn normalizeSignalHook(self: *Parser, name: Span, raw: []const u8) Error!@import("ir.zig").HookSignal {
        const message = if (self.tok.tag == .int or self.tok.tag == .number_other)
            "signal hooks require a named signal"
        else blk: {
            var upper = raw;
            if (upper.len >= 3 and std.ascii.eqlIgnoreCase(upper[0..3], "SIG")) upper = upper[3..];
            if (std.ascii.eqlIgnoreCase(upper, "KILL") or std.ascii.eqlIgnoreCase(upper, "STOP"))
                break :blk try self.diags.fmt("signal `{s}` cannot be caught by a signal hook", .{raw});
            if (std.ascii.eqlIgnoreCase(upper, "PIPE"))
                break :blk "`PIPE` hooks are not supported in v1";
            if (std.ascii.eqlIgnoreCase(upper, "CHLD") or std.ascii.eqlIgnoreCase(upper, "CONT") or
                std.ascii.eqlIgnoreCase(upper, "TSTP") or std.ascii.eqlIgnoreCase(upper, "TTIN") or
                std.ascii.eqlIgnoreCase(upper, "TTOU"))
                break :blk try self.diags.fmt("signal `{s}` is outside the v1 shutdown hook surface", .{raw});
            if (std.ascii.eqlIgnoreCase(upper, "HUP")) return .hangup;
            if (std.ascii.eqlIgnoreCase(upper, "INT")) return .interrupt;
            if (std.ascii.eqlIgnoreCase(upper, "QUIT")) return .quit;
            if (std.ascii.eqlIgnoreCase(upper, "TERM")) return .terminate;
            if (std.ascii.eqlIgnoreCase(upper, "USR1")) return .user1;
            if (std.ascii.eqlIgnoreCase(upper, "USR2")) return .user2;
            if (std.ascii.eqlIgnoreCase(upper, "ALRM")) return .alarm;
            if (std.ascii.eqlIgnoreCase(upper, "XCPU")) return .cpu_limit;
            if (std.ascii.eqlIgnoreCase(upper, "XFSZ")) return .file_size_limit;
            break :blk try self.diags.fmt("unknown signal hook `{s}`", .{raw});
        };
        return self.fail("check.signal-hook", message, name, message);
    }

    fn newDurationType(self: *Parser, span: Span) Error!*ast.TypeExpr {
        const ty = try self.arena.create(ast.TypeExpr);
        ty.* = .{ .name = "Duration", .span = span, .args = &.{} };
        return ty;
    }

    fn parseHeadDuration(self: *Parser, after: []const u8) Error!*ast.Expr {
        const message = try self.diags.fmt("expected a duration literal or a name after `{s}`; bind any other expression to a name first", .{after});
        if (self.tok.tag == .number_other) {
            const operand = self.tok.span;
            const value = try self.parsePrimary();
            if (value.kind != .duration) return self.fail("parse.expected-expression", message, operand, message);
            return value;
        }
        if (self.tok.tag != .ident) return self.fail("parse.expected-expression", message, self.tok.span, message);
        const start = self.tok.span;
        const name = self.text(start);
        if (isKeyword(name)) return self.fail("parse.expected-expression", message, start, message);
        self.advance();
        var value = try self.newExpr(start, .{ .name = name });
        var end = start;
        while (self.tok.tag == .dot and self.tok.span.start == end.end) {
            var probe = self.lex;
            if (probe.next().tag != .ident) break;
            self.advance();
            const field = self.tok.span;
            self.advance();
            value = try self.newExpr(start.join(field), .{ .field = .{ .target = value, .name = self.text(field), .name_span = field } });
            end = field;
        }
        return value;
    }

    fn parseWaitUntil(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        const until_span = self.tok.span;
        self.advance();
        const condition = try self.parseCondition();
        if (!self.isIdent("within")) {
            const message = "expected `within LIMIT` after the condition of `wait until`";
            return self.fail("parse.expected-keyword", message, self.tok.span, message);
        }
        const within_span = self.tok.span;
        self.advance();
        const limit = try self.parseHeadDuration("within");
        var pace: ast.WaitUntilPace = .none;
        var statement_end = limit.span;
        var delay_span = start;
        var delay_mutable = false;
        var first_interval: *ast.Expr = undefined;
        var cap_interval: ?*ast.Expr = null;
        var cap_span: Span = start;
        if (self.isIdent("every")) {
            const every_span = self.tok.span;
            self.advance();
            const interval = try self.parseHeadDuration("every");
            pace = .{ .every = interval };
            first_interval = interval;
            delay_span = every_span.join(interval.span);
            statement_end = interval.span;
        } else if (self.isIdent("backoff")) {
            const backoff_span = self.tok.span;
            self.advance();
            const first = try self.parseHeadDuration("backoff");
            if (self.tok.tag != .dotdot) {
                const message = "expected `..` between the first and the largest interval of `backoff`";
                return self.fail("parse.expected-token", message, self.tok.span, message);
            }
            self.advance();
            const cap = try self.parseHeadDuration("..");
            pace = .{ .backoff = .{ .first = first, .cap = cap } };
            first_interval = first;
            cap_interval = cap;
            cap_span = backoff_span.join(cap.span);
            delay_span = backoff_span.join(first.span);
            delay_mutable = true;
            statement_end = cap.span;
        } else {
            const default_interval = try self.newExpr(start, .{ .duration = 100 });
            first_interval = default_interval;
        }
        const delay_type = try self.newDurationType(delay_span);
        const delay_stmt = try self.newStmt(delay_span, .{ .let = .{
            .mutable = delay_mutable,
            .constant = false,
            .name = "%delay",
            .name_span = delay_span,
            .ty = delay_type,
            .value = first_interval,
        } });
        const cond_stmt = try self.newStmt(until_span, .@"break");
        const cond_block = try self.singleStatementBlock(cond_stmt);
        cond_block.generated = true;
        const check_stmt = try self.newStmt(until_span.join(condition.span), .{ .@"if" = .{
            .cond = condition,
            .then = cond_block,
            .otherwise = null,
        } });
        const time_receiver = try self.newExpr(start, .{ .name = "time" });
        const delay_arg = try self.newExpr(start, .{ .name = "%delay" });
        const sleep_args = try self.arena.alloc(*ast.Expr, 1);
        sleep_args[0] = delay_arg;
        const sleep_call = try self.newExpr(start, .{ .method = .{
            .receiver = time_receiver,
            .name = "sleep",
            .name_span = start,
            .args = sleep_args,
        } });
        const sleep_stmt = try self.newStmt(start, .{ .expr = sleep_call });
        var loop_stmts: std.ArrayList(*ast.Stmt) = .empty;
        try loop_stmts.append(self.arena, check_stmt);
        try loop_stmts.append(self.arena, sleep_stmt);
        if (cap_interval != null) {
            const current = try self.newExpr(within_span, .{ .name = "%delay" });
            const largest = try self.newExpr(within_span, .{ .name = "%cap" });
            const two = try self.newExpr(within_span, .{ .int = 2 });
            const half = try self.newExpr(within_span, .{ .binary = .{ .op = .div, .op_span = within_span, .lhs = largest, .rhs = two } });
            const capped = try self.newExpr(within_span, .{ .binary = .{ .op = .gt, .op_span = within_span, .lhs = current, .rhs = half } });
            const cap_expr = try self.newExpr(within_span, .{ .name = "%cap" });
            const cap_stmt = try self.newStmt(within_span, .{ .expr = cap_expr });
            const at_cap = try self.singleStatementBlock(cap_stmt);
            at_cap.generated = true;
            const current2 = try self.newExpr(within_span, .{ .name = "%delay" });
            const two2 = try self.newExpr(within_span, .{ .int = 2 });
            const doubled = try self.newExpr(within_span, .{ .binary = .{ .op = .mul, .op_span = within_span, .lhs = current2, .rhs = two2 } });
            const double_stmt = try self.newStmt(within_span, .{ .expr = doubled });
            const twice = try self.singleStatementBlock(double_stmt);
            twice.generated = true;
            const next = try self.newExpr(cap_span, .{ .if_expr = .{ .cond = capped, .then = at_cap, .otherwise = twice } });
            const assign = try self.newStmt(cap_span, .{ .assign = .{
                .name = "%delay",
                .name_span = within_span,
                .op = .set,
                .value = next,
            } });
            try loop_stmts.append(self.arena, assign);
        }
        const loop_body = try self.arena.create(ast.Block);
        loop_body.* = .{ .span = until_span.join(statement_end), .stmts = try loop_stmts.toOwnedSlice(self.arena), .generated = true };
        const true_expr = try self.newExpr(start, .{ .boolean = true });
        const loop_stmt = try self.newStmt(until_span.join(statement_end), .{ .@"while" = .{
            .cond = true_expr,
            .body = loop_body,
            .has_break = true,
        } });
        const scope_stmts = try self.arena.alloc(*ast.Stmt, 1);
        scope_stmts[0] = loop_stmt;
        const scope_body = try self.arena.create(ast.Block);
        scope_body.* = .{ .span = start.join(statement_end), .stmts = scope_stmts, .generated = true };
        const scope_span = start.join(statement_end);
        const within_expr = try self.newExpr(scope_span, .{ .within_scope = .{ .limit = limit, .body = scope_body } });
        const propagate_span = within_span.join(statement_end);
        const propagate_expr = try self.newExpr(propagate_span, .{ .@"try" = within_expr });
        const propagate_stmt = try self.newStmt(propagate_span, .{ .expr = propagate_expr });
        var outer_stmts: std.ArrayList(*ast.Stmt) = .empty;
        try outer_stmts.append(self.arena, delay_stmt);
        if (cap_interval) |cap| {
            const cap_type = try self.newDurationType(cap_span);
            const cap_stmt = try self.newStmt(cap_span, .{ .let = .{
                .mutable = false,
                .constant = false,
                .name = "%cap",
                .name_span = cap.span,
                .ty = cap_type,
                .value = cap,
            } });
            try outer_stmts.append(self.arena, cap_stmt);
        }
        try outer_stmts.append(self.arena, propagate_stmt);
        const outer_span = until_span.join(statement_end);
        const outer_block = try self.arena.create(ast.Block);
        outer_block.* = .{ .span = outer_span, .stmts = try outer_stmts.toOwnedSlice(self.arena), .generated = true };
        const outer = try self.newExpr(outer_span, .{ .block = outer_block });
        outer.wait_until = .{ .span = start.join(statement_end), .condition = condition, .limit = limit, .pace = pace };
        return self.newStmt(start.join(statement_end), .{ .expr = outer });
    }

    fn parseSignalHook(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        const name = self.tok.span;
        const raw = self.text(name);
        const signal = try self.normalizeSignalHook(name, raw);
        self.advance();
        var pre_cancel_ms: ?u64 = null;
        while (self.tok.tag == .minus) {
            const option = self.tok.span;
            self.advance();
            _ = try self.expect(.minus, "`-` in the signal hook option");
            if (!self.isIdent("pre")) return self.unsupported(option, "this signal hook option");
            const pre = self.tok.span;
            self.advance();
            if (self.tok.tag != .minus or self.tok.span.start != pre.end) return self.unsupported(option, "this signal hook option");
            const dash = self.tok.span;
            self.advance();
            if (!self.isIdent("cancel") or self.tok.span.start != dash.end) return self.unsupported(option, "this signal hook option");
            self.advance();
            _ = try self.expect(.eq, "`=` after `--pre-cancel`");
            const message = "`--pre-cancel` expects a duration literal";
            if (self.tok.tag != .number_other) return self.fail("parse.signal-hook", message, self.tok.span, message);
            const duration = try self.parsePrimary();
            if (duration.kind != .duration) return self.fail("parse.signal-hook", message, duration.span, message);
            pre_cancel_ms = duration.kind.duration;
        }
        if (self.tok.tag != .lbracket) {
            const message = "signal hooks require an effect list";
            return self.fail("parse.signal-hook", message, self.tok.span, message);
        }
        const effects = try self.parseEffects();
        const saved_break = self.loop_break;
        self.loop_break = null;
        defer self.loop_break = saved_break;
        const body = try self.parseBlock();
        const func = try self.arena.create(ast.Func);
        func.* = .{
            .kind = .proc, .signal = signal, .pre_cancel_ms = pre_cancel_ms, .name = try std.fmt.allocPrint(self.arena, "on {s} at {d}", .{ self.text(name), start.start }),
            .name_span = name, .params = &.{}, .ret = null, .effects = effects, .body = body, .span = start.join(body.span),
        };
        return self.newStmt(func.span, .{ .func = func });
    }

    fn parseFunc(self: *Parser, word: []const u8) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        if (self.tok.tag != .ident or isClauseKeyword(self.text(self.tok.span))) {
            const message = if (std.mem.eql(u8, word, "proc")) "expected proc name"
                else if (std.mem.eql(u8, word, "pure")) "expected pure function name"
                else if (std.mem.eql(u8, word, "stream")) "expected stream producer name"
                else try self.diags.fmt("expected {s} name", .{word});
            if (self.tok.tag != .ident) return self.fail("parse.expected-ident", message, self.tok.span, message);
            return self.reservedName(message);
        }
        const name_span = self.tok.span;
        if (std.mem.eql(u8, word, "cli") and !std.mem.eql(u8, self.text(name_span), "main")) return self.unsupported(name_span, "this cli entry");
        self.advance();
        var cli_path: std.ArrayList([]const u8) = .empty;
        if (std.mem.eql(u8, word, "cli")) while (self.tok.tag == .ident) {
            try cli_path.append(self.arena, self.text(self.tok.span));
            self.advance();
        };
        if (self.tok.tag != .lparen and !std.mem.eql(u8, word, "cli")) {
            const message = if (std.mem.eql(u8, word, "stream"))
                "stream producer signatures are required"
            else
                "function signatures are required";
            return self.fail("parse.required-signature", message, self.tok.span, message);
        }
        _ = try self.expect(.lparen, "`(`");
        var params: std.ArrayList(ast.Param) = .empty;
        self.skipNewlines();
        var closed = true;
        while (self.tok.tag != .rparen) {
            const rest = self.tok.tag == .dotdot;
            if (rest) {
                self.advance();
                try self.lastSpreadDot();
            }
            if (self.tok.tag != .ident) {
                // XSH reports the missing name, then reads on after the list.
                const at = self.tok.span;
                const name = "expected parameter name";
                if (self.tok.tag != .eof) try self.diags.add(.{ .code = "parse.expected-ident", .message = name, .span = at, .label = name });
                if (rest and self.tok.tag == .rparen) break;
                const close = "expected `)` after parameters";
                try self.diags.add(.{ .code = "parse.expected-token", .message = close, .span = at, .label = close });
                closed = false;
                break;
            }
            const pspan = self.tok.span;
            if (isKeyword(self.text(pspan))) {
                try self.reportReservedName(pspan, "expected parameter name");
                const close = "expected `)` after parameters";
                try self.diags.add(.{ .code = "parse.expected-token", .message = close, .span = pspan, .label = close });
                return self.fail("parse.expected-token", "expected `{` to start block", pspan, "expected `{` to start block");
            }
            self.advance();
            var ty: ?*ast.TypeExpr = null;
            if (self.tok.tag == .colon) {
                self.advance();
                if (self.tok.tag == .lbrace and !self.labelFollows()) {
                    const open = self.tok.span;
                    try self.diags.add(.{ .code = "parse.expected-ident", .message = "expected type name", .span = open, .label = "expected type name" });
                    const message = "expected `)` after parameters";
                    try self.diags.add(.{ .code = "parse.expected-token", .message = message, .span = open, .label = message });
                    _ = try self.parseSchema();
                    if (self.tok.tag == .rparen) return self.expectedExpression();
                    return error.Reported;
                }
                ty = try self.parseDeclaredType();
            } else if (!std.mem.eql(u8, word, "cli") and !std.mem.eql(u8, word, "pure") and !std.mem.eql(u8, word, "proc") and !std.mem.eql(u8, word, "stream")) {
                return self.unsupported(pspan, "an untyped parameter");
            }
            var default: ?*ast.Expr = null;
            if (self.tok.tag == .eq) {
                if (rest) {
                    const message = "rest parameters cannot have default values";
                    return self.fail("parse.rest-default", message, self.tok.span, message);
                }
                self.advance();
                self.parsing_cli_default = std.mem.eql(u8, word, "cli");
                defer self.parsing_cli_default = false;
                default = try self.parseExpr();
            }
            if (ty == null and std.mem.eql(u8, self.text(name_span), "main") and !std.mem.eql(u8, word, "proc") and (!std.mem.eql(u8, word, "cli") or default == null)) return self.unsupported(pspan, "an untyped entry parameter");
            if (ty == null and std.mem.eql(u8, word, "stream") and rest) return self.unsupported(pspan, "this inferred stream parameter");
            if (ty == null and std.mem.eql(u8, word, "cli")) {
                const value = default orelse return self.unsupported(pspan, "a parameter without a type");
                const name: ?[]const u8 = switch (value.kind) {
                    .boolean => "Bool",
                    .int => "Int",
                    .string => "Str",
                    .path => "Path",
                    else => null,
                };
                if (name) |inferred| {
                    ty = try self.arena.create(ast.TypeExpr);
                    ty.?.* = .{ .name = inferred, .span = pspan, .args = &.{} };
                }
            }
            try params.append(self.arena, .{ .name = self.text(pspan), .span = pspan, .ty = ty, .default = default, .rest = rest });
            self.skipNewlines();
            if (self.tok.tag == .comma) {
                self.advance();
                self.skipNewlines();
                if (rest and self.tok.tag != .rparen) return self.unsupported(self.tok.span, "a non-final rest parameter");
                continue;
            }
            if (self.tok.tag != .rparen) return self.expectedExpression();
        }
        if (closed) self.advance();
        var effects: ?[]const ast.Effect = null;
        // Only a proc declares effects; after a pure function's parameters
        // a `[` is where its body should start.
        if (self.tok.tag == .lbracket and !std.mem.eql(u8, word, "pure")) effects = try self.parseEffects();
        var ret: ?*ast.TypeExpr = null;
        if (self.tok.tag == .arrow) {
            self.advance();
            ret = try self.parseDeclaredType();
        }
        const cli_metadata = if (std.mem.eql(u8, word, "cli") and self.isIdent("with")) blk: {
            self.advance();
            break :blk try self.parseExpr();
        } else null;
        const saved_break = self.loop_break;
        self.loop_break = null;
        defer self.loop_break = saved_break;
        const stream_body = std.mem.eql(u8, word, "stream");
        if (stream_body) self.collect_depth += 1;
        defer {
            if (stream_body) self.collect_depth -= 1;
        }
        const body = try self.parseBlock();
        const func = try self.arena.create(ast.Func);
        func.* = .{
            .kind = if (std.mem.eql(u8, word, "pure")) .pure else if (std.mem.eql(u8, word, "stream")) .stream else .proc,
            .cli = std.mem.eql(u8, word, "cli"),
            .cli_path = try cli_path.toOwnedSlice(self.arena),
            .cli_metadata = cli_metadata,
            .name = self.text(name_span),
            .name_span = name_span,
            .params = try params.toOwnedSlice(self.arena),
            .ret = ret,
            .effects = effects,
            .body = body,
            .span = start.join(body.span),
        };
        return self.newStmt(func.span, .{ .func = func });
    }

    /// `use a.b [as alias]`. Module path segments may contain `-`, which the
    /// lexer would read as an operator, so the path is scanned as text.
    fn parseUse(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        const t = self.source.text;
        var end = self.tok.span.start;
        var segments: std.ArrayList([]const u8) = .empty;
        var segment_start = end;
        while (end < self.lex.limit) : (end += 1) {
            const c = t[end];
            if (c == '.') {
                try segments.append(self.arena, t[segment_start..end]);
                segment_start = end + 1;
            } else if (!(std.ascii.isAlphanumeric(c) or c == '_' or c == '-')) break;
        }
        try segments.append(self.arena, t[segment_start..end]);
        for (segments.items) |segment| {
            if (segment.len == 0) return self.fail("parse.expected-ident", "expected module name", self.tok.span, "expected module name");
        }
        self.lex.pos = end;
        self.advance();
        var alias = segments.items[segments.items.len - 1];
        var span = start.join(.{ .start = end - 1, .end = end });
        const explicit_alias = self.isIdent("as");
        if (explicit_alias) {
            self.advance();
            if (self.tok.tag != .ident) return self.fail("parse.expected-ident", "expected alias name", self.tok.span, "expected alias name");
            if (isKeyword(self.text(self.tok.span))) {
                try self.reportReservedName(self.tok.span, "expected module alias after `as`");
                return error.Reported;
            }
            alias = self.text(self.tok.span);
            span = span.join(self.tok.span);
            self.advance();
        }
        return self.newStmt(span, .{ .use = .{ .segments = try segments.toOwnedSlice(self.arena), .alias = alias, .explicit_alias = explicit_alias } });
    }

    /// `export` before a callable or binding declaration.
    fn parseExport(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        const word = self.text(self.tok.span);
        if (!eqlAny(word, &.{ "proc", "pure", "stream", "const", "let", "type", "error", "enum", "nominal", "on" })) {
            const message = "`export` applies only to const, let, proc, pure, stream, type, enum, or error definitions";
            var probe = self.lex;
            try self.diags.add(.{
                .code = "parse.export-target",
                .message = message,
                .span = self.tok.span,
                .label = message,
                .note = if (self.tok.tag == .ident and probe.next().tag == .eq)
                    "XSH `export` publishes module definitions; set an environment variable for commands with `env ({NAME: value}) { ... }`"
                else
                    null,
            });
            return error.Reported;
        }
        const saved_export = self.export_start;
        self.export_start = if (std.mem.eql(u8, word, "type")) start else null;
        defer self.export_start = saved_export;
        const stmt = try self.parseStmt();
        switch (stmt.kind) {
            .func => |f| f.exported = true,
            .let => |*l| l.exported = true,
            .type_decl => |*t| t.exported = true,
            else => unreachable,
        }
        stmt.span = start.join(stmt.span);
        if (stmt.kind == .func) stmt.kind.func.span = stmt.span;
        return stmt;
    }

    fn appendWireString(self: *Parser, value: *const ast.Expr, buffer: *std.ArrayList(u8), depth: usize) Error!bool {
        if (depth == max_depth) return false;
        switch (value.kind) {
            .string => |string| try buffer.appendSlice(self.arena, string),
            .paren => |inner| return self.appendWireString(inner, buffer, depth + 1),
            .binary => |binary| {
                if (binary.op != .add or !try self.appendWireString(binary.lhs, buffer, depth + 1)) return false;
                return self.appendWireString(binary.rhs, buffer, depth + 1);
            },
            else => return false,
        }
        return true;
    }

    fn parseEnum(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        const name = self.tok.span;
        self.advance();
        const backed = self.tok.tag == .colon;
        if (backed) {
            self.advance();
            if (!self.isIdent("Str")) return self.fail("parse.enum-backing", "wire enums support only Str backing", self.tok.span, "wire enums support only Str backing");
            self.advance();
        }
        _ = try self.expect(.lbrace, "`{`");
        self.bracket_depth += 1;
        self.skipNewlines();
        var variants: std.ArrayList([]const u8) = .empty;
        var variant_spans: std.ArrayList(Span) = .empty;
        var variant_payloads: std.ArrayList([]const *ast.TypeExpr) = .empty;
        var has_payload = false;
        var wire_values: std.ArrayList([]const u8) = .empty;
        var wire_expressions: std.ArrayList(*ast.Expr) = .empty;
        while (self.tok.tag != .rbrace) {
            if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this enum variant");
            for (variants.items) |earlier| if (std.mem.eql(u8, earlier, self.text(self.tok.span))) return self.fail("check.duplicate-name", "duplicate enum constructor name", self.tok.span, "duplicate enum constructor name");
            try variants.append(self.arena, self.text(self.tok.span));
            try variant_spans.append(self.arena, self.tok.span);
            const variant_start = self.tok.span;
            self.advance();
            var payload: std.ArrayList(*ast.TypeExpr) = .empty;
            if (self.tok.tag == .lparen) {
                if (backed) return self.unsupported(self.tok.span, "a wire enum variant with a payload");
                self.advance();
                self.skipNewlines();
                while (self.tok.tag != .rparen) {
                    try payload.append(self.arena, try self.parseType());
                    self.skipNewlines();
                    if (self.tok.tag != .comma) break;
                    self.advance();
                    self.skipNewlines();
                }
                _ = try self.expect(.rparen, "`)`");
                has_payload = true;
            }
            try variant_payloads.append(self.arena, try payload.toOwnedSlice(self.arena));
            if (backed) {
                if (self.tok.tag != .eq) return self.fail("parse.expected-token", "every Str-backed enum variant requires `= constant_string`", self.tok.span, "every Str-backed enum variant requires `= constant_string`");
                self.advance();
                const value = try self.parseExpr();
                var wire: std.ArrayList(u8) = .empty;
                if (!try self.appendWireString(value, &wire, 0)) {
                    switch (value.kind) {
                        .int, .uint, .float, .boolean, .null, .bytes, .path, .duration => return self.fail("check.enum-wire-mapping", "every Str-backed enum variant requires a bounded constant Str mapping", variant_start.join(value.span), "every Str-backed enum variant requires a bounded constant Str mapping"),
                        else => return self.unsupported(value.span, "a non-literal enum wire string"),
                    }
                }
                for (wire_values.items) |prior| if (std.mem.eql(u8, prior, wire.items)) return self.fail("check.enum-wire-mapping", "Str-backed enum wire strings must be unique", variant_start.join(value.span), "Str-backed enum wire strings must be unique");
                try wire_values.append(self.arena, try wire.toOwnedSlice(self.arena));
                try wire_expressions.append(self.arena, value);
            }
            self.skipNewlines();
            if (self.tok.tag == .comma) {
                self.advance();
                self.skipNewlines();
            } else if (self.tok.tag != .rbrace) return self.fail("parse.expected-token", "expected `}`", self.tok.span, "expected `}`");
        }
        const end = self.tok.span;
        if (variants.items.len == 0) try self.diags.add(.{ .code = "parse.empty-enum", .message = "an enum requires at least one variant", .span = end, .label = "an enum requires at least one variant" });
        self.bracket_depth -= 1;
        self.advance();
        const value = try self.arena.create(ast.TypeExpr);
        value.* = .{ .name = self.text(name), .span = start.join(end), .args = &.{}, .variants = try variants.toOwnedSlice(self.arena), .variant_spans = try variant_spans.toOwnedSlice(self.arena), .variant_payloads = if (has_payload) try variant_payloads.toOwnedSlice(self.arena) else null, .wire_values = if (backed) try wire_values.toOwnedSlice(self.arena) else null, .wire_expressions = try wire_expressions.toOwnedSlice(self.arena) };
        return self.newStmt(start.join(end), .{ .type_decl = .{ .name = self.text(name), .name_span = name, .value = value } });
    }

    const enum_migration = "tagged unions use `enum Name { A, B }`; replace this `type` declaration";

    fn legacyEnum(self: *Parser, declaration: Span, keyword: Span, eq: Span) Error!void {
        const saved = self.snapshot();
        const multiline = self.tok.tag == .newline;
        self.skipNewlines();
        var separators: std.ArrayList(Span) = .empty;
        var end = eq;
        while (self.tok.tag == .ident) {
            end = self.tok.span;
            self.advance();
            if (self.tok.tag == .lparen and self.tok.span.start == end.end) {
                var depth: usize = 0;
                while (self.tok.tag != .eof and self.tok.tag != .newline) {
                    if (self.tok.tag == .lparen) depth += 1;
                    if (self.tok.tag == .rparen) depth -= 1;
                    end = self.tok.span;
                    self.advance();
                    if (depth == 0) break;
                }
            }
            const line_tok = self.tok;
            const line_lex = self.lex;
            if (multiline) self.skipNewlines();
            if (self.tok.tag != .pipe) {
                self.tok = line_tok;
                self.lex = line_lex;
                break;
            }
            try separators.append(self.arena, self.tok.span);
            self.advance();
            if (multiline) self.skipNewlines();
        }
        if (separators.items.len == 0) return self.restore(saved);
        const edits = try self.arena.alloc(diag.SourceEdit, separators.items.len + 3);
        edits[0] = .{ .span = keyword, .replacement = "enum" };
        edits[1] = .{ .span = eq, .replacement = "{" };
        for (separators.items, 2..) |span, i| edits[i] = .{ .span = span, .replacement = "," };
        edits[edits.len - 1] = .{ .span = .{ .start = end.end, .end = end.end }, .replacement = " }" };
        try self.diags.add(.{ .code = "parse.enum-migration", .message = enum_migration, .span = declaration.join(if (multiline) eq else end), .label = "use an explicit enum declaration", .help = try self.enumMigrationHelp(separators.items.len), .fix_edits = edits });
        return error.RecoverFromToken;
    }

    fn enumMigrationHelp(self: *Parser, alternatives: usize) error{OutOfMemory}![]const u8 {
        var help: std.ArrayList(u8) = .empty;
        try help.appendSlice(self.arena, "use enum -> enum\nhelp: use enum delimiters -> {");
        for (0..alternatives) |_| try help.appendSlice(self.arena, "\nhelp: use enum delimiters -> ,");
        try help.appendSlice(self.arena, "\nhelp: close enum body ->  }");
        return help.toOwnedSlice(self.arena);
    }

    fn rangeBound(self: *Parser, name: Span) Error!struct { i64, Span } {
        const start = self.tok.span;
        const negative = self.tok.tag == .minus;
        if (negative) self.advance();
        const end = self.tok.span;
        const span = start.join(end);
        if (self.tok.tag == .number_other) {
            const literal = try self.parsePrimary();
            if (literal.kind == .uint) {
                const size: i64 = @intCast(literal.kind.uint);
                return .{ if (negative) -size else size, span };
            }
        } else if (self.tok.tag == .int) {
            self.advance();
            const digits = self.text(end);
            if (negative and std.mem.eql(u8, digits, "9223372036854775808")) return .{ std.math.minInt(i64), span };
            const n = parseInt(digits) orelse {
                const message = try self.diags.fmt("a bound of `type {s}` is outside the 64-bit signed range", .{self.text(name)});
                return self.fail("check.schema", message, span, message);
            };
            return .{ if (negative) -n else n, span };
        }
        return self.fail("parse.expected-token", "expected integer bound", span, "write an integer");
    }

    fn parseTypeDecl(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        if (self.tok.tag == .ident and isKeyword(self.text(self.tok.span))) return self.reservedName("expected type name");
        const name_span = self.tok.span;
        self.advance();
        var parameters: std.ArrayList([]const u8) = .empty;
        if (self.tok.tag == .lbracket) {
            self.advance();
            while (self.tok.tag != .rbracket) {
                const parameter = try self.expect(.ident, "type parameter");
                try parameters.append(self.arena, self.text(parameter.span));
                if (self.tok.tag != .comma) break;
                self.advance();
            }
            _ = try self.expect(.rbracket, "`]`");
            if (parameters.items.len == 0) return self.unsupported(name_span, "empty generic type parameters");
        }
        const eq = (try self.expect(.eq, "`=`")).span;
        const declaration = self.export_start orelse start;
        self.export_start = null;
        try self.legacyEnum(declaration, start, eq);
        const value = if (self.isIdent("module") or self.isIdent("exact")) try self.parseModuleContract() else if (self.tok.tag == .lbrace) try self.parseSchema() else try self.parseDeclaredType();
        if (self.tok.tag == .pipe and value.module == null and value.args.len == 0 and !value.optional) {
            var end = value.span;
            var alternatives: usize = 0;
            while (self.tok.tag == .pipe) {
                alternatives += 1;
                self.advance();
                if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this legacy enum declaration");
                end = self.tok.span;
                self.advance();
            }
            try self.diags.add(.{ .code = "parse.enum-migration", .message = enum_migration, .span = declaration.join(end), .label = "use an explicit enum declaration", .help = try self.enumMigrationHelp(alternatives) });
            return error.Reported;
        }
        if (self.isIdent("range")) {
            if (value.record != null) return self.fail("parse.expected-token", "unexpected range", self.tok.span, "a record has no range");
            self.advance();
            const low = try self.rangeBound(name_span);
            const dots = try self.expect(.dotdot, "`..`");
            const inclusive = self.tok.tag == .eq and self.tok.span.start == dots.span.end;
            if (inclusive) self.advance();
            const high = try self.rangeBound(name_span);
            return self.newStmt(start.join(high[1]), .{ .type_decl = .{
                .name = self.text(name_span), .name_span = name_span, .value = value,
                .parameters = try parameters.toOwnedSlice(self.arena),
                .bounds = .{ .low = low[0], .high = high[0], .first = low[1], .last = high[1], .inclusive = inclusive },
            } });
        }
        if (self.tok.tag == .ident) return self.unsupported(self.tok.span, "validated types");
        return self.newStmt(start.join(value.span), .{ .type_decl = .{ .name = self.text(name_span), .name_span = name_span, .value = value, .parameters = try parameters.toOwnedSlice(self.arena) } });
    }

    fn parseErrorDecl(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        const name = self.tok.span;
        self.advance();
        _ = try self.expect(.eq, "`=`");
        self.skipNewlines();
        var variants: std.ArrayList(ast.ErrorVariant) = .empty;
        var end = name;
        while (true) {
            if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this error variant");
            const variant = self.tok.span;
            self.advance();
            end = variant;
            var fields: std.ArrayList(ast.SchemaField) = .empty;
            if (self.tok.tag == .lparen) {
                self.advance();
                self.skipNewlines();
                while (self.tok.tag != .rparen) {
                    if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this error field");
                    const field = self.tok.span;
                    self.advance();
                    _ = try self.expect(.colon, "`:`");
                    const ty = try self.parseType();
                    try fields.append(self.arena, .{ .name = self.text(field), .span = field, .ty = ty, .default = null });
                    self.skipNewlines();
                    if (self.tok.tag != .comma) break;
                    self.advance();
                    self.skipNewlines();
                }
                end = (try self.expect(.rparen, "`)`")).span;
            }
            var facets: std.ArrayList([]const u8) = .empty;
            if (self.tok.tag == .colon) {
                self.advance();
                while (true) {
                    const facet = try self.expect(.ident, "error facet");
                    try facets.append(self.arena, self.text(facet.span));
                    end = facet.span;
                    if (self.tok.tag != .comma) break;
                    self.advance();
                }
            }
            try variants.append(self.arena, .{ .name = self.text(variant), .span = variant.join(end), .fields = try fields.toOwnedSlice(self.arena), .facets = try facets.toOwnedSlice(self.arena) });
            if (self.tok.tag != .pipe) break;
            self.advance();
            self.skipNewlines();
        }
        const value = try self.arena.create(ast.TypeExpr);
        value.* = .{ .name = "", .span = start.join(end), .args = &.{}, .error_variants = try variants.toOwnedSlice(self.arena) };
        return self.newStmt(start.join(end), .{ .type_decl = .{ .name = self.text(name), .name_span = name, .value = value } });
    }

    fn parseResultMatch(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        const value = try self.parseMatchSubject();
        if (try self.parseBlockListMatch(start, value, .statement)) |expression| {
            return self.newStmt(expression.span, .{ .expr = expression });
        }
        if (try self.parseBindingRecordMatch(start, value, .statement)) |expression| {
            return self.newStmt(expression.span, .{ .expr = expression });
        }
        if (self.startsScalarMatchArm()) {
            const expression = try self.parseScalarMatchArms(start, value, .statement);
            return self.newStmt(expression.span, .{ .expr = expression });
        }
        const error_first = self.isIdent("Err");
        if (error_first) {
            var probe = self.lex;
            const open = probe.next();
            const binding = probe.next();
            if (open.tag == .lparen and binding.tag == .ident and std.mem.eql(u8, self.text(binding.span), "is")) {
                const condition = try self.parseFacetResultPattern(value);
                _ = try self.expect(.fat_arrow, "`=>`");
                const matched = try self.singleStatementBlock(try self.parseResultArmStatement());
                self.skipTerminators();
                if (!self.isIdent("else")) return self.unsupported(self.tok.span, "this match pattern");
                self.advance();
                _ = try self.expect(.fat_arrow, "`=>`");
                const otherwise = try self.singleStatementBlock(try self.parseResultArmStatement());
                self.skipTerminators();
                const close = try self.expect(.rbrace, "`}`");
                return self.newStmt(start.join(close.span), .{ .@"if" = .{ .cond = condition, .then = matched, .otherwise = .{ .block = otherwise } } });
            }
            if (open.tag != .lparen or binding.tag != .ident or probe.next().tag != .rparen) {
                const expression = try self.parseResultValueArms(start, value, .statement);
                return self.newStmt(expression.span, .{ .expr = expression });
            }
        }
        const first_failure = if (error_first) try self.parseFailureArm() else null;
        if (error_first) self.skipArmSeparator();
        const pattern_start = self.tok.span;
        const explicit_ok = self.isIdent("Ok");
        if (!explicit_ok and !(error_first and self.isIdent("else"))) return self.unsupported(pattern_start, "this match pattern");
        self.advance();
        var success_name = pattern_start;
        var success_pattern: ?Span = null;
        if (explicit_ok) {
            _ = try self.expect(.lparen, "`(`");
            if (self.tok.tag != .ident or self.capitalized(self.tok.span) or eqlAny(self.text(self.tok.span), &.{ "true", "false", "null" })) return self.unsupported(self.tok.span, "this match binding");
            if (isKeyword(self.text(self.tok.span))) {
                const name = self.text(self.tok.span);
                const message = try self.diags.fmt("expected pattern, found reserved word `{s}`", .{name});
                const label = try self.diags.fmt("`{s}` is reserved and cannot be used as a name; rename it, for example `{s}_value`", .{ name, name });
                return self.fail("parse.expected-pattern", message, self.tok.span, label);
            }
            success_name = self.tok.span;
            self.advance();
            const close = try self.expect(.rparen, "`)`");
            success_pattern = pattern_start.join(close.span);
        }
        const binding_name = if (explicit_ok) self.text(success_name) else "_";
        _ = try self.expect(.fat_arrow, "`=>`");
        const success = try self.parseResultArmStatement();
        self.skipArmSeparator();
        const failure = first_failure orelse try self.parseFailureArm();
        self.skipArmSeparator();
        if (self.tok.tag != .rbrace) return self.unsupported(self.tok.span, "this match arm");
        const close = self.tok.span;
        self.advance();
        const value_form = if (failure.pattern == null) blk: {
            const ok_value = (try self.matchArmValue(success)) orelse break :blk null;
            const err_value = (try self.matchArmValue(failure.body)) orelse break :blk null;
            const arms = try self.arena.alloc(ast.ResultValueArm, 2);
            arms[0] = .{ .pattern = .ok, .span = success.span, .binding = if (std.mem.eql(u8, binding_name, "_")) null else .{ .name = self.text(success_name), .span = success_name }, .value = ok_value };
            arms[1] = .{ .pattern = .err, .span = failure.body.span, .binding = failure.binding, .value = err_value };
            break :blk try self.newExpr(start.join(close), .{ .result_match_values = .{ .value = value, .arms = arms } });
        } else null;
        return self.newStmt(start.join(close), .{ .result_match = .{ .value = value, .success_name = binding_name, .success_span = success_name, .success_pattern_span = success_pattern, .failure_pattern_span = failure.span, .success = success, .error_pattern = failure.pattern, .error_binding = failure.binding, .failure = failure.body, .value_form = value_form } });
    }

    fn openMatchArms(self: *Parser) Error!void {
        self.bracket_depth = 0;
        _ = try self.expect(.lbrace, "`{`");
        self.skipTerminators();
    }

    fn skipArmSeparator(self: *Parser) void {
        if (self.tok.tag == .comma) self.advance();
        self.skipTerminators();
    }

    fn matchArmValue(self: *Parser, stmt: *ast.Stmt) Error!?*ast.Expr {
        if (stmt.kind == .expr) return stmt.kind.expr;
        if (stmt.kind == .@"return" or stmt.kind == .@"fail" or stmt.kind == .command or (stmt.kind == .if_let and stmt.kind.if_let.otherwise != null))
            return self.newExpr(stmt.span, .{ .block = try self.singleStatementBlock(stmt) });
        if (stmt.kind == .result_match) return stmt.kind.result_match.value_form;
        if (stmt.kind != .@"if") return null;
        const branch = stmt.kind.@"if";
        const fallback = branch.otherwise orelse return null;
        const otherwise = switch (fallback) {
            .block => |b| b,
            .@"if" => |nested| try self.singleStatementBlock(nested),
        };
        const expression = try self.newExpr(stmt.span, .{ .if_expr = .{ .cond = branch.cond, .then = branch.then, .otherwise = otherwise } });
        const arm = try self.leavingArm(expression);
        return arm;
    }

    /// An `if` whose branches all leave the arm has no value to join, so it
    /// becomes the statement block that `{ return ... }` already is.
    fn leavingArm(self: *Parser, value: *ast.Expr) Error!*ast.Expr {
        const statement = (try self.leavingIf(value)) orelse return value;
        return self.newExpr(value.span, .{ .block = try self.singleStatementBlock(statement) });
    }

    fn leavingIf(self: *Parser, value: *ast.Expr) Error!?*ast.Stmt {
        if (value.kind != .if_expr) return null;
        const branch = value.kind.if_expr;
        const then = (try self.leavingBlock(branch.then)) orelse return null;
        const otherwise = (try self.leavingBlock(branch.otherwise)) orelse return null;
        const statement = try self.newStmt(value.span, .{ .@"if" = .{ .cond = branch.cond, .then = then, .otherwise = .{ .block = otherwise } } });
        return statement;
    }

    fn leavingBlock(self: *Parser, body: *ast.Block) Error!?*ast.Block {
        if (body.stmts.len == 0) return null;
        const last = body.stmts[body.stmts.len - 1];
        return switch (last.kind) {
            .@"return", .@"fail", .@"break", .@"continue" => body,
            .expr => |tail| if (body.stmts.len == 1) try self.singleStatementBlock((try self.leavingIf(tail)) orelse return null) else null,
            .@"if" => |nested| switch (nested.otherwise orelse return null) {
                .block => |otherwise| if ((try self.leavingBlock(nested.then)) != null and (try self.leavingBlock(otherwise)) != null) body else null,
                .@"if" => null,
            },
            else => null,
        };
    }

    fn capitalized(self: *Parser, name: Span) bool {
        return std.ascii.isUpper(self.text(name)[0]);
    }

    fn parseFailureArm(self: *Parser) Error!struct { span: Span, pattern: ?ast.ErrorFieldPattern, binding: ?ast.ErrorBinding, body: *ast.Stmt } {
        if (!self.isIdent("Err")) return self.unsupported(self.tok.span, "this match pattern");
        const pattern_start = self.tok.span;
        self.advance();
        _ = try self.expect(.lparen, "`(`");
        if (self.tok.tag == .dot) {
            self.advance();
            if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this error match pattern");
            const variant = self.text(self.tok.span);
            self.advance();
            const fields = if (self.tok.tag == .lbrace) try self.parsePatternFields() else &.{};
            const close = try self.expect(.rparen, "`)`");
            _ = try self.expect(.fat_arrow, "`=>`");
            return .{ .span = pattern_start.join(close.span), .pattern = .{ .family = "", .variant = variant, .fields = fields }, .binding = null, .body = try self.parseResultArmStatement() };
        }
        if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this error match pattern");
        const family = self.tok.span;
        self.advance();
        var pattern: ?ast.ErrorFieldPattern = null;
        var binding: ?ast.ErrorBinding = null;
        if (self.tok.tag == .rparen) {
            if (self.capitalized(family)) return self.unsupported(family, "this match binding");
            if (!std.mem.eql(u8, self.text(family), "_")) binding = .{ .name = self.text(family), .span = family };
        } else {
            _ = try self.expect(.dot, "`.`");
            if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this error match pattern");
            const variant = self.tok.span;
            self.advance();
            if (self.tok.tag != .lbrace) return self.unsupported(self.tok.span, "this error match pattern");
            pattern = .{ .family = self.text(family), .variant = self.text(variant), .fields = try self.parsePatternFields() };
        }
        const pattern_close = try self.expect(.rparen, "`)`");
        _ = try self.expect(.fat_arrow, "`=>`");
        return .{ .span = pattern_start.join(pattern_close.span), .pattern = pattern, .binding = binding, .body = try self.parseResultArmStatement() };
    }

    fn parseResultArmStatement(self: *Parser) Error!*ast.Stmt {
        const saved = self.match_arm_body;
        defer self.match_arm_body = saved;
        self.match_arm_body = .{ .block_depth = self.block_depth, .bracket_depth = self.bracket_depth };
        if (self.tok.tag == .lbrace) {
            var probe = self.lex;
            var next = probe.next();
            while (next.tag == .newline or next.tag == .semicolon) next = probe.next();
            if (next.tag == .rbrace or self.braceForm() == .set or (next.tag == .ident and self.braceForm() == .record and self.braceStartsShorthand())) {
                const body = try self.parseBlock();
                const value = try self.newExpr(body.span, .{ .block = body });
                return self.newStmt(body.span, .{ .expr = value });
            }
        }
        return self.parseStmt();
    }

    fn parseResultValue(self: *Parser) Error!*ast.Expr {
        const start = self.tok.span;
        const value = try self.parseMatchSubject();
        if (try self.parseBlockListMatch(start, value, .expression)) |expression| return expression;
        if (try self.parseBindingRecordMatch(start, value, .expression)) |expression| return expression;
        if (self.startsScalarMatchArm()) return self.parseScalarMatchArms(start, value, .expression);
        return self.parseResultValueArms(start, value, .expression);
    }

    fn parseBlockListMatch(self: *Parser, start: Span, value: *ast.Expr, context: MatchArmContext) Error!?*ast.Expr {
        if (self.tok.tag != .lbracket) return null;
        var subject = value;
        while (subject.kind == .paren) subject = subject.kind.paren;
        if (subject.kind != .block and subject.kind != .error_context) return null;
        const saved = self.snapshot();
        return self.parseListMatch(start, value, context) catch |err| {
            if (err == error.OutOfMemory) return err;
            self.restore(saved);
            return null;
        };
    }

    fn parseListMatch(self: *Parser, start: Span, value: *ast.Expr, context: MatchArmContext) Error!*ast.Expr {
        const pattern = try self.parseListPattern(.match_arm);
        return self.parseDestructuringMatch(start, value, context, .{ .list = pattern }, pattern.span, null);
    }

    fn parseBindingRecordMatch(self: *Parser, start: Span, value: *ast.Expr, context: MatchArmContext) Error!?*ast.Expr {
        if (self.tok.tag != .lbrace) return null;
        const saved = self.snapshot();
        const open = self.tok.span;
        const fields = self.parseBindingFields(null) catch |err| {
            if (err == error.OutOfMemory) return err;
            self.restore(saved);
            return null;
        };
        const pattern = open.join(fields.close);
        return self.parseDestructuringMatch(start, value, context, .{ .present = pattern }, pattern, fields.fields) catch |err| {
            if (err == error.OutOfMemory) return err;
            self.restore(saved);
            return null;
        };
    }

    fn parseDestructuringMatch(
        self: *Parser,
        start: Span,
        value: *ast.Expr,
        context: MatchArmContext,
        pattern: ast.IfPattern,
        pattern_span: Span,
        fields: ?[]const ast.BindingField,
    ) Error!*ast.Expr {
        _ = try self.expect(.fat_arrow, "`=>`");
        const arm = try self.parseMatchArm(context);
        self.skipArmSeparator();
        const fallback = if (self.isIdent("else")) blk: {
            self.advance();
            _ = try self.expect(.fat_arrow, "`=>`");
            const expression = try self.parseMatchArm(context);
            self.skipArmSeparator();
            break :blk try self.singleStatementBlock(try self.newStmt(expression.span, .{ .expr = expression }));
        } else null;
        const close = try self.expect(.rbrace, "`}`");
        const span = start.join(close.span);
        const matched = try self.newStmt(span, .{ .if_let = .{
            .pattern = pattern,
            .name = null,
            .name_span = pattern_span,
            .fields = fields,
            .value = value,
            .then = try self.singleStatementBlock(try self.newStmt(arm.span, .{ .expr = arm })),
            .otherwise = fallback,
            .list_match = pattern == .list,
            .record_match = fields != null,
        } });
        return self.newExpr(span, .{ .if_let_expr = matched });
    }

    const RetrySelector = struct {
        /// Where it ends in the source.
        end: u32 = 0, expr: ?*ast.Expr = null, facet: ?[]const u8 = null, facet_span: ?Span = null, reject: ?ast.RetrySelectorReject = null };

    /// The third dot of a spread; `....` spreads the item `.`.
    fn lastSpreadDot(self: *Parser) Error!void {
        if (self.tok.tag != .dotdot) {
            _ = try self.expect(.dot, "`.`");
            return;
        }
        self.tok.tag = .dot;
        self.tok.span.start += 1;
    }

    fn parseRetrySelectorAtom(self: *Parser) Error!*ast.Expr {
        if (self.tok.tag == .string) return self.parsePrimary();
        const start = self.tok.span;
        if (self.tok.tag == .dot) {
            // `.Variant` of the error family that the attempt fails with.
            var probe = self.lex;
            const variant = probe.next();
            if (variant.tag == .ident and variant.span.start == start.end) {
                self.advance();
                self.advance();
                const span = start.join(variant.span);
                return self.newExpr(span, .{ .variant = self.text(variant.span) });
            }
        }
        if (self.tok.tag != .ident) return self.parseExpr();
        const name = self.text(start);
        self.advance();
        var value = try self.newExpr(start, .{ .name = name });
        var end = start;
        while (self.tok.tag == .dot and self.tok.span.start == end.end) {
            var probe = self.lex;
            if (probe.next().tag != .ident) break;
            self.advance();
            const field = self.tok.span;
            self.advance();
            value = try self.newExpr(start.join(field), .{ .field = .{ .target = value, .name = self.text(field), .name_span = field } });
            end = field;
        }
        return value;
    }

    /// The optional `on (PATTERN)` of a `retry` whose header so far ends at `after`.
    fn parseRetrySelection(self: *Parser, after: u32) Error!RetrySelector {
        try self.joinRetryPart(after, "on", "`on (...)` must be on the same line as `retry [...]`", "a newline before `on` ends the `retry` header", "join `on` to the `retry` header");
        var end = after;
        const selection = if (self.isIdent("on")) blk: {
            const selected = try self.parseRetrySelector();
            end = selected.end;
            break :blk selected;
        } else RetrySelector{};
        try self.joinRetryPart(end, "{", "the block of `retry` must start on the same line as the end of `retry [...]` or `on (...)`", "a newline before `{` ends the `retry` header", "join `{` to the `retry` header");
        return selection;
    }

    /// Reports the next part of a `retry` header that stands on a later line, and
    /// goes on as if it were written on the line that ends at `after`.
    fn joinRetryPart(self: *Parser, after: u32, part: []const u8, message: []const u8, label: []const u8, fix: []const u8) error{OutOfMemory}!void {
        if (self.tok.tag != .newline) return;
        var probe = self.lex;
        var next = probe.next();
        while (next.tag == .newline) next = probe.next();
        if (next.tag == .eof or !std.mem.eql(u8, self.text(next.span), part)) return;
        const gap: Span = .{ .start = after, .end = next.span.start };
        const plain = std.mem.trim(u8, self.text(gap), " \t\r\n").len == 0;
        try self.diags.add(.{
            .code = "parse.expected-token",
            .message = message,
            .span = next.span,
            .label = label,
            .help = if (plain) try self.diags.fmt("{s} ->  ", .{fix}) else fix,
            .fix_edit = if (plain) .{ .span = gap, .replacement = " " } else null,
        });
        self.skipNewlines();
    }

    fn parseRetrySelector(self: *Parser) Error!RetrySelector {
        const on = self.tok.span;
        self.advance();
        try self.joinRetryPart(on.end, "(", "the `(` of `on (...)` must be on the same line as `on`", "a newline after `on` ends the `retry` header", "join `(` to `on`");
        const grouped = self.tok.tag == .lparen;
        if (!grouped) try self.diags.add(.{
            .code = "parse.expected-token",
            .message = "`retry ... on` takes its pattern in parentheses",
            .span = self.tok.span,
            .label = "expected `(` after retry `on`",
            .help = "write `retry [...] on (A {..} | B {..}) { ... }`",
        }) else self.advance();
        const depth = self.bracket_depth;
        self.bracket_depth += 1;
        defer self.bracket_depth = depth;
        self.skipNewlines();
        if (self.isIdent("is")) {
            const is_span = self.tok.span;
            self.advance();
            if (self.tok.tag != .ident) return self.unsupported(on, "retry selection patterns");
            const facet = self.text(self.tok.span);
            const facet_end = self.tok.span;
            self.advance();
            if (!grouped) return .{ .facet = facet, .facet_span = is_span.join(facet_end), .end = facet_end.end };
            self.skipNewlines();
            if (self.tok.tag != .rparen) return self.unsupported(on, "retry selection patterns");
            const close = self.tok.span.end;
            self.bracket_depth = depth;
            self.advance();
            return .{ .facet = facet, .facet_span = is_span.join(facet_end), .end = close };
        }
        var reject: ?ast.RetrySelectorReject = null;
        var selected: ?*ast.Expr = null;
        while (true) {
            self.skipNewlines();
            const atom = try self.parseRetrySelectorAtom();
            const fields = self.tok.tag == .lbrace and (grouped or fields: {
                var probe = self.lex;
                break :fields probe.next().tag == .dotdot;
            });
            if (fields) {
                var literals: std.ArrayList(ast.ErrorFieldLiteral) = .empty;
                const pattern = try self.parseBindingFields(&literals);
                if ((atom.kind != .field and atom.kind != .variant) or literals.items.len != 0) return self.unsupported(on, "retry selection patterns");
                for (pattern.fields) |field| {
                    if (field.target != .name or field.target.name == null) return self.unsupported(field.span, "retry field patterns");
                    if (reject == null) reject = .{ .kind = .capture, .span = field.span };
                }
            }
            if (self.isIdent("as")) {
                self.advance();
                if (self.tok.tag == .ident) {
                    const alias_end = self.tok.span;
                    self.advance();
                    if (reject == null) reject = .{ .kind = .alias, .span = atom.span.join(alias_end) };
                }
            }
            selected = if (selected) |prior| try self.newExpr(prior.span.join(atom.span), .{ .binary = .{ .op = .set_union, .op_span = atom.span, .lhs = prior, .rhs = atom } }) else atom;
            if (grouped) self.skipNewlines();
            if (self.tok.tag != .pipe) break;
            self.advance();
        }
        if (!grouped) return .{ .expr = selected, .reject = reject, .end = selected.?.span.end };
        self.skipNewlines();
        if (self.tok.tag != .rparen) return self.unsupported(on, "retry selection patterns");
        const close = self.tok.span.end;
        self.bracket_depth = depth;
        self.advance();
        return .{ .expr = selected, .reject = reject, .end = close };
    }

    fn parseBoundedResultValue(self: *Parser) Error!*ast.Expr {
        const saved = self.snapshot();
        const expression = expression: {
            if (self.parseResultValue()) |bounded| break :expression bounded else |err| try self.keepMatchPatternError(saved.diagnostics, err);
            self.restore(saved);
            if (self.parseConstructorMatch(.expression)) |general| break :expression general else |err| try self.keepMatchPatternError(saved.diagnostics, err);
            self.restore(saved);
            return self.unsupported(saved.tok.span, "`match`");
        };
        self.bracket_depth = saved.bracket_depth;
        if (saved.bracket_depth > 0) self.skipNewlines();
        return expression;
    }

    const MatchArmContext = enum { statement, expression };

    fn startsScalarMatchArm(self: *Parser) bool {
        return switch (self.tok.tag) {
            .int, .number_other, .string, .fstring, .minus, .dot, .lparen, .lbrace, .lbracket => true,
            .ident => !eqlAny(self.text(self.tok.span), &.{ "Ok", "Err" }),
            .string_other => std.mem.startsWith(u8, self.text(self.tok.span), "b\""),
            else => false,
        };
    }

    fn appendScalarMatchPattern(self: *Parser, patterns: *std.ArrayList(*ast.Expr), pattern: *ast.Expr) Error!void {
        switch (pattern.kind) {
            .paren => |inner| try self.appendScalarMatchPattern(patterns, inner),
            .binary => |binary| {
                if (binary.op != .set_union) return patterns.append(self.arena, pattern);
                try self.appendScalarMatchPattern(patterns, binary.lhs);
                try self.appendScalarMatchPattern(patterns, binary.rhs);
            },
            else => try patterns.append(self.arena, pattern),
        }
    }

    /// Whether a pattern binds a payload value to a name.
    fn bindsPatternName(pattern: *const ast.Expr) bool {
        if (pattern.kind == .name) return isPatternBinding(pattern);
        const payload = pattern.patternArguments() orelse return false;
        for (payload.args) |arg| {
            if (isPatternBinding(arg)) return true;
            if (arg.kind == .list) for (arg.kind.list) |entry| if (isPatternBinding(entry)) return true;
        }
        return false;
    }

    fn isPatternBinding(expression: *const ast.Expr) bool {
        if (expression.kind != .name) return false;
        const name = expression.kind.name;
        return name.len == 0 or !(std.ascii.isUpper(name[0]) or std.mem.eql(u8, name, "_"));
    }

    fn parseScalarPattern(self: *Parser, constructed: bool) Error!*ast.Expr {
        if (self.tok.tag == .minus) {
            const sign = self.tok.span;
            self.advance();
            if (self.tok.tag != .int and self.tok.tag != .number_other) return self.unsupported(sign, "this match pattern");
            const literal = try self.parsePrimary();
            const negated = try self.newExpr(sign.join(literal.span), .{ .unary = .{ .op = .neg, .operand = literal } });
            return negated;
        }
        if (!self.startsScalarMatchArm() or self.tok.tag == .lbracket or self.isIdent("else")) return self.unsupported(self.tok.span, "this match pattern");
        const saved = self.field_before_block;
        const saved_item = self.key_item;
        const saved_explicit = self.explicit_item;
        self.field_before_block = true;
        if (constructed) {
            self.key_item = null;
            self.explicit_item = null;
        }
        defer {
            self.field_before_block = saved;
            self.key_item = saved_item;
            self.explicit_item = saved_explicit;
        }
        const grouped = self.tok.tag == .lparen;
        const original_bracket_depth = self.bracket_depth;
        const first_diagnostic = self.diags.items.items.len;
        return self.parsePostfix() catch |err| {
            // A comma at the closing delimiter of a written group cannot
            // be another alternative. Keep the committed pattern diagnostic,
            // rather than letting bounded match fallback erase it. No change
            // to ordinary expression groups or constructor argument lists.
            if (err == error.Reported and grouped and self.tok.tag == .comma and
                self.diags.items.items.len == first_diagnostic + 1)
            {
                const finding = &self.diags.items.items[first_diagnostic];
                if (std.mem.eql(u8, finding.code, "parse.expected-token") and
                    std.mem.eql(u8, finding.message, "expected `)`") and
                    finding.span.start == self.tok.span.start and finding.span.end == self.tok.span.end)
                {
                    finding.message = grouped_pattern_close;
                    finding.label = grouped_pattern_close;
                    // A failed inner expression may not have left its outer
                    // grouping depth. This diagnostic now survives fallback.
                    self.bracket_depth = original_bracket_depth;
                }
            }
            return err;
        };
    }

    /// Whether `| Err(Family.Variant` or `| Err(.Variant` follows, with the
    /// constructor `name`.
    fn nextAlternativeNamesVariant(self: *Parser, name: []const u8) bool {
        if (self.tok.tag != .pipe) return false;
        var probe = self.lex;
        var next = probe.next();
        while (next.tag == .newline) next = probe.next();
        if (next.tag != .ident or !std.mem.eql(u8, self.text(next.span), name)) return false;
        if (probe.next().tag != .lparen) return false;
        next = probe.next();
        return next.tag == .dot or (next.tag == .ident and probe.next().tag == .dot);
    }

    fn nextStartsStructuralPattern(self: *const Parser) bool {
        if (self.tok.tag != .lparen) return false;
        var probe = self.lex;
        var next = probe.next();
        while (next.tag == .newline) next = probe.next();
        return next.tag == .lbracket or next.tag == .fstring;
    }

    fn parseStructuralPatternGroup(self: *Parser) Error!ast.StructuralPattern {
        const open = (try self.expect(.lparen, "`(`")).span;
        const saved_depth = self.bracket_depth;
        self.bracket_depth += 1;
        defer self.bracket_depth = saved_depth;
        var patterns: std.ArrayList(ast.StructuralPattern) = .empty;
        while (true) {
            self.skipNewlines();
            const pattern: ast.StructuralPattern = switch (self.tok.tag) {
                .lbracket => .{ .list = try self.parseListPattern(.match_arm) },
                .fstring => .{ .text = try self.parseTextPattern() },
                else => return self.unsupported(self.tok.span, "this match pattern"),
            };
            try patterns.append(self.arena, pattern);
            self.skipNewlines();
            if (self.tok.tag != .pipe) break;
            self.advance();
        }
        if (self.tok.tag == .comma) return self.fail("parse.expected-token", grouped_pattern_close, self.tok.span, grouped_pattern_close);
        const close = (try self.expect(.rparen, "`)`")).span;
        if (patterns.items.len == 1) return patterns.items[0];
        return .{ .alternation = .{ .span = open.join(close), .patterns = try patterns.toOwnedSlice(self.arena) } };
    }

    fn simpleLiteralAliasAlternatives(patterns: []const *ast.Expr) bool {
        if (patterns.len < 2) return false;
        for (patterns) |pattern| switch (pattern.kind) {
            .int, .float, .string, .bytes => {},
            .unary => |unary| if (unary.op != .neg or (unary.operand.kind != .int and unary.operand.kind != .float)) return false,
            else => return false,
        };
        return true;
    }

    /// A directly written alternative alias belongs to its final alternative.
    /// Refuse only simple, proven unequal capture sets; never guess how a new
    /// pattern shape's inner binding or grouped alias is meant to resolve.
    fn simpleListAliasAlternatives(self: *const Parser, shape: ast.StructuralPattern, name: []const u8) bool {
        if (shape != .alternation) return false;
        for (shape.alternation.patterns) |alternative| {
            if (alternative != .list or alternative.list.alias != null or alternative.list.tail != null) return false;
            for (alternative.list.elements) |element| switch (element) {
                .binding => |span| if (std.mem.eql(u8, self.source.slice(span), name)) return false,
                .literals, .discard => {},
                else => return false,
            };
        }
        return true;
    }

    fn parseScalarMatchArms(self: *Parser, start: Span, subject: *ast.Expr, context: MatchArmContext) Error!*ast.Expr {
        var arms: std.ArrayList(ast.ScalarMatchArm) = .empty;
        var saw_else = false;
        while (self.tok.tag != .rbrace) {
            const constructor_start = self.tok.span;
            const inferred_head = self.tok.tag == .dot and self.nextIsIdent();
            if (inferred_head) {
                var probe = self.lex;
                try self.diags.add(.{
                    .code = "parse.inferred-variant-arm",
                    .message = "a match arm head must qualify its variant",
                    .span = constructor_start.join(probe.next().span),
                    .label = "spell the variant in full, as `Variant`, `module.Variant`, or `Family.Variant`",
                    .note = "a line that begins with `.name` continues the line before it, so an arm cannot start with a target-typed variant; inside a pattern, as in `Err(.Name)`, it can",
                });
            }
            var structural_pattern: ?ast.StructuralPattern = null;
            if (self.tok.tag == .lbrace) {
                const saved = self.snapshot();
                var literals: std.ArrayList(ast.ErrorFieldLiteral) = .empty;
                if (self.parseBindingFields(&literals)) |fields| {
                    if (fields.fields.len != 0 or literals.items.len == 0) return self.unsupported(constructor_start, "this match pattern");
                    structural_pattern = .{ .record = .{ .span = constructor_start.join(fields.close), .fields = try literals.toOwnedSlice(self.arena) } };
                } else |err| {
                    if (err == error.OutOfMemory) return error.OutOfMemory;
                    if (self.reportedKeywordLabelBinding() and self.diags.items.items.len > saved.diagnostics) {
                        while (true) : (self.advance()) switch (self.tok.tag) {
                            .rbrace, .eof => break,
                            .newline, .comma => {
                                self.advance();
                                break;
                            },
                            else => {},
                        };
                        if (self.tok.tag == .eof) break;
                        continue;
                    }
                    self.restore(saved);
                    return self.unsupported(constructor_start, "this match pattern");
                }
            }
            if (structural_pattern == null and self.tok.tag == .lbracket) structural_pattern = .{ .list = try self.parseListPattern(.match_arm) };
            if (structural_pattern == null and self.tok.tag == .fstring) structural_pattern = .{ .text = try self.parseTextPattern() };
            if (structural_pattern == null and self.nextStartsStructuralPattern()) structural_pattern = try self.parseStructuralPatternGroup();
            const side: ?@FieldType(ast.ResultConstructor, "side") = if (self.isIdent("Ok")) .ok else if (self.isIdent("Err")) .err else null;
            if (side == null and structural_pattern == null and !self.startsScalarMatchArm()) return self.unsupported(self.tok.span, "this match pattern");
            if (side != null) {
                self.advance();
                _ = try self.expect(.lparen, "`(`");
            }
            if (saw_else) {
                const message = "`else` must be the last match arm; this arm is unreachable";
                try self.diags.add(.{ .code = "parse.match-else-arm", .message = message, .span = self.tok.span, .label = message });
            }
            var patterns: std.ArrayList(*ast.Expr) = .empty;
            var wildcard = false;
            var binding: ?ast.ErrorBinding = null;
            var alias: ?ast.ErrorBinding = null;
            var facet: ?Span = null;
            var type_pattern: ?*ast.TypeExpr = null;
            var grouped_typed_patterns: []const ast.GroupedTypedMatchPattern = &.{};
            var error_fields: ?[]const ast.BindingField = null;
            var grouped_error_fields = false;
            var error_literals: std.ArrayList(ast.ErrorFieldLiteral) = .empty;
            var alternative_fields: std.ArrayList([]const ast.BindingField) = .empty;
            var last_outer_alternative: ?Span = null;
            const structural = structural_pattern != null;
            const current_else = !structural and self.isIdent("else");
            if (structural) {
                while (self.tok.tag == .pipe) {
                    const pipe = self.tok.span;
                    self.advance();
                    self.skipNewlines();
                    last_outer_alternative = self.tok.span;
                    const next_pattern: ast.StructuralPattern = if (self.tok.tag == .lbracket)
                        .{ .list = try self.parseListPattern(.match_arm) }
                    else if (self.tok.tag == .fstring)
                        .{ .text = try self.parseTextPattern() }
                    else if (self.nextStartsStructuralPattern())
                        try self.parseStructuralPatternGroup()
                    else
                        return self.unsupported(pipe, "alternative structural match patterns");
                    var patterns_list: std.ArrayList(ast.StructuralPattern) = .empty;
                    if (structural_pattern.? == .alternation) {
                        try patterns_list.appendSlice(self.arena, structural_pattern.?.alternation.patterns);
                    } else try patterns_list.append(self.arena, structural_pattern.?);
                    try patterns_list.append(self.arena, next_pattern);
                    structural_pattern = .{ .alternation = .{ .span = patterns_list.items[0].spanValue().join(patterns_list.items[patterns_list.items.len - 1].spanValue()), .patterns = try patterns_list.toOwnedSlice(self.arena) } };
                }
            } else if (current_else) {
                self.advance();
                saw_else = true;
                wildcard = true;
            } else if (self.isIdent("is")) {
                self.advance();
                if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this match facet");
                facet = self.tok.span;
                self.advance();
            } else if (side == null and self.nextStartsGroupedTypedPatterns()) {
                grouped_typed_patterns = try self.parseGroupedTypedPatterns();
                binding = grouped_typed_patterns[0].binding;
                type_pattern = grouped_typed_patterns[0].ty;
            } else if (side == null and self.nextStartsGroupedQualifiedFields()) {
                grouped_error_fields = true;
                error_fields = try self.parseGroupedQualifiedFields(&patterns, &alternative_fields);
            } else if (self.tok.tag == .ident and !eqlAny(self.text(self.tok.span), &.{ "true", "false", "null", "_" }) and blk: {
                var probe = self.lex;
                const next = probe.next().tag;
                break :blk next != .lparen and next != .pipe and next != .dot;
            }) {
                if (isKeyword(self.text(self.tok.span))) {
                    const name = self.text(self.tok.span);
                    const message = try self.diags.fmt("expected pattern, found reserved word `{s}`", .{name});
                    const label = try self.diags.fmt("`{s}` is reserved and cannot be used as a name; rename it, for example `{s}_value`", .{ name, name });
                    return self.fail("parse.expected-pattern", message, self.tok.span, label);
                }
                binding = .{ .name = self.text(self.tok.span), .span = self.tok.span };
                self.advance();
                if (self.isIdent("is")) {
                    self.advance();
                    type_pattern = try self.parseType();
                }
            } else {
                while (true) {
                    if (self.isIdent("_")) {
                        self.advance();
                        if (self.isIdent("is") and patterns.items.len == 0) {
                            self.advance();
                            type_pattern = try self.parseType();
                            break;
                        }
                        wildcard = true;
                    } else {
                        const pattern = try self.parseScalarPattern(side != null);
                        try self.appendScalarMatchPattern(&patterns, pattern);
                    }
                    if (self.tok.tag != .pipe) break;
                    self.advance();
                    self.skipNewlines();
                    last_outer_alternative = self.tok.span;
                }
            }
            if (self.tok.tag == .lbrace and patterns.items.len == 1 and (patterns.items[0].kind == .field or inferred_head or (side != null and patterns.items[0].kind == .variant))) {
                error_fields = (try self.parseBindingFields(&error_literals)).fields;
                while (self.tok.tag == .pipe and error_literals.items.len == 0 and !inferred_head) {
                    self.advance();
                    self.skipNewlines();
                    try self.parseFieldAlternative(&patterns, &alternative_fields, true);
                }
            }
            if (self.isIdent("as")) {
                if ((patterns.items.len == 0 and structural_pattern == null and grouped_typed_patterns.len == 0) or (alternative_fields.items.len != 0 and !grouped_error_fields)) return self.unsupported(self.tok.span, "this match binding");
                self.advance();
                alias = try self.parsePatternAlias();
                if (side == null and !wildcard and error_fields == null) if (last_outer_alternative) |last| {
                    const unequal = if (structural_pattern) |shape|
                        self.simpleListAliasAlternatives(shape, alias.?.name)
                    else
                        simpleLiteralAliasAlternatives(patterns.items);
                    if (unequal) {
                        const message = "pattern alternatives must bind the same names with identical resolved types";
                        try self.diags.add(.{ .code = "check.pattern-alternative-binding", .message = message, .span = last.join(alias.?.span), .label = message });
                    }
                };
            }
            var constructor: ?ast.ResultConstructor = null;
            if (side) |selected| {
                if (current_else) return self.unsupported(constructor_start, "this match pattern");
                const close = try self.expect(.rparen, "`)`");
                constructor = .{ .side = selected, .span = constructor_start.join(close.span) };
            }
            var alternative_arms: std.ArrayList(ast.ScalarMatchArm) = .empty;
            if (constructor == null and type_pattern != null and binding == null and alias == null) {
                while (self.tok.tag == .pipe) {
                    self.advance();
                    if (!self.isIdent("_")) return self.unsupported(self.tok.span, "this match pattern");
                    self.advance();
                    if (!self.isIdent("is")) return self.unsupported(self.tok.span, "this match pattern");
                    self.advance();
                    try alternative_arms.append(self.arena, .{ .pattern = null, .type_pattern = try self.parseType(), .value = undefined });
                }
            }
            // `Err(A {x}) | Err(B {x})` reads as `Err(A {x} | B {x})`.
            if (constructor != null and patterns.items.len != 0 and !wildcard and alias == null and error_literals.items.len == 0) {
                while (self.nextAlternativeNamesVariant(if (side.? == .ok) "Ok" else "Err")) {
                    self.advance();
                    self.skipNewlines();
                    self.advance();
                    _ = try self.expect(.lparen, "`(`");
                    if (error_fields != null)
                        try self.parseFieldAlternative(&patterns, &alternative_fields, true)
                    else
                        try patterns.append(self.arena, try self.parseScalarPattern(true));
                    const close = try self.expect(.rparen, "`)`");
                    constructor.?.span = constructor_start.join(close.span);
                }
            }
            if (constructor != null and self.tok.tag == .pipe) {
                if (binding != null or alias != null or error_fields != null or type_pattern != null) return self.unsupported(self.tok.span, "this match pattern");
                while (self.tok.tag == .pipe) {
                    self.advance();
                    self.skipNewlines();
                    const head = self.tok.span;
                    const other: @FieldType(ast.ResultConstructor, "side") = if (self.isIdent("Ok")) .ok else if (self.isIdent("Err")) .err else return self.unsupported(head, "this match pattern");
                    self.advance();
                    _ = try self.expect(.lparen, "`(`");
                    var alternative: ast.ScalarMatchArm = .{ .pattern = null, .value = undefined };
                    if (self.isIdent("_")) {
                        alternative.wildcard = true;
                        self.advance();
                    } else if (self.isIdent("is")) {
                        self.advance();
                        if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this match facet");
                        alternative.facet = self.tok.span;
                        self.advance();
                    } else {
                        var others: std.ArrayList(*ast.Expr) = .empty;
                        while (true) {
                            const pattern = try self.parseScalarPattern(true);
                            if (bindsPatternName(pattern)) return self.unsupported(pattern.span, "this match pattern");
                            try self.appendScalarMatchPattern(&others, pattern);
                            if (self.tok.tag != .pipe) break;
                            self.advance();
                            self.skipNewlines();
                        }
                        // One arm holds the patterns of its own side.
                        if (other == side.? and patterns.items.len != 0 and !wildcard) {
                            try patterns.appendSlice(self.arena, others.items);
                            const close = try self.expect(.rparen, "`)`");
                            constructor.?.span = constructor_start.join(close.span);
                            continue;
                        }
                        alternative.pattern = others.items[0];
                        alternative.alternatives = others.items[1..];
                    }
                    const close = try self.expect(.rparen, "`)`");
                    alternative.constructor = .{ .side = other, .span = head.join(close.span) };
                    try alternative_arms.append(self.arena, alternative);
                }
            }
            if (alternative_arms.items.len != 0) for (patterns.items) |pattern| {
                if (bindsPatternName(pattern)) return self.unsupported(pattern.span, "this match pattern");
            };
            if (side == null and wildcard and patterns.items.len == 0 and !current_else and !self.isIdent("if") and !self.isIdent("when")) {
                const file = self.source.fileAt(constructor_start.start);
                const input = self.source.text;
                const prefix = input[file.start..constructor_start.start];
                const suffix = input[constructor_start.end..file.end];
                const begin = if (std.mem.lastIndexOfScalar(u8, prefix, '\n')) |line| file.start + line + 1 else file.start;
                const end = if (std.mem.indexOfScalar(u8, suffix, '\n')) |line| constructor_start.end + line else file.end;
                const rewritten = try self.diags.fmt("{s}else{s}", .{ input[begin..constructor_start.start], input[constructor_start.end..end] });
                try self.diags.add(.{
                    .code = "parse.match-wildcard-arm",
                    .message = "an unguarded `_` match arm is written `else =>`",
                    .span = constructor_start,
                    .label = "write `else` for the catch-all arm",
                    .note = try self.diags.fmt("write `{s}`", .{std.mem.trim(u8, rewritten, " \t\r\n")}),
                });
                saw_else = true;
            }
            const foreign_guard = self.isIdent("when");
            if (foreign_guard and !current_else) try self.diags.add(try self.diags.withEdit(self.source, .{
                .code = "parse.match-guard",
                .message = "a match guard is written `if`, not `when`",
                .span = self.tok.span,
                .label = "use `if` here",
            }, "write `if`", .{ .span = self.tok.span, .replacement = "if", .exact = true }));
            const guard = if (foreign_guard or self.isIdent("if")) blk: {
                if (current_else) {
                    const message = "an `else` match arm takes no guard; write `_ if COND =>` for a guarded arm";
                    try self.diags.add(.{ .code = "parse.match-else-arm", .message = message, .span = self.tok.span, .label = message });
                }
                self.advance();
                break :blk try self.parseExpr();
            } else null;
            // The arm stands once for each side, so a guard would run again
            // where two of them match the same value.
            if (guard != null and constructor != null) for (alternative_arms.items, 0..) |alternative, i| {
                const repeated = alternative.constructor.?.side == constructor.?.side or for (alternative_arms.items[0..i]) |earlier| {
                    if (earlier.constructor.?.side == alternative.constructor.?.side) break true;
                } else false;
                if (repeated) return self.unsupported(alternative.constructor.?.span, "a guard on these alternatives");
            };
            _ = try self.expect(.fat_arrow, "`=>`");
            const values = try patterns.toOwnedSlice(self.arena);
            const body_start = self.tok;
            const copies = self.arm_copies;
            defer self.arm_copies = copies;
            self.arm_copies *|= @intCast(alternative_arms.items.len + 1);
            if (alternative_arms.items.len != 0 and self.arm_copies > max_arm_copies) return self.unsupported(constructor_start, "this many nested match alternatives");
            const body = try self.parseMatchArm(context);
            try arms.append(self.arena, .{ .arm_span = constructor_start.join(body.span), .constructor = constructor, .pattern = if (values.len == 0) null else values[0], .alternatives = if (values.len == 0) &.{} else values[1..], .structural_pattern = structural_pattern, .wildcard = wildcard, .binding = binding, .alias = alias, .facet = facet, .type_pattern = type_pattern, .grouped_typed_patterns = grouped_typed_patterns, .error_fields = error_fields, .grouped_error_fields = grouped_error_fields, .alternative_fields = try alternative_fields.toOwnedSlice(self.arena), .error_literals = try error_literals.toOwnedSlice(self.arena), .guard = guard, .value = body });
            for (alternative_arms.items) |*alternative| {
                alternative.guard = guard;
                alternative.value = arms.items[arms.items.len - 1].value;
                try arms.append(self.arena, alternative.*);
            }
            if (self.tok.tag == .comma) {
                self.advance();
            } else if (self.tok.tag != .newline and self.tok.tag != .semicolon and self.tok.tag != .rbrace and
                !(context == .statement and self.selfDelimitedMatchArm(body_start, body)))
            {
                return self.unsupported(self.tok.span, "this match arm separator");
            }
            self.skipTerminators();
        }
        const close = (try self.expect(.rbrace, "`}`")).span;
        return self.newExpr(start.join(close), .{ .scalar_match = .{ .subject = subject, .arms = try arms.toOwnedSlice(self.arena) } });
    }

    fn nextStartsGroupedTypedPatterns(self: *const Parser) bool {
        if (self.tok.tag != .lparen) return false;
        var probe = self.lex;
        var head = probe.next();
        while (head.tag == .newline) head = probe.next();
        if (head.tag != .ident) return false;
        const next = probe.next();
        return next.tag == .ident and std.mem.eql(u8, self.text(next.span), "is");
    }

    fn parseGroupedTypedPatterns(self: *Parser) Error![]const ast.GroupedTypedMatchPattern {
        _ = try self.expect(.lparen, "`(`");
        const depth = self.bracket_depth;
        self.bracket_depth += 1;
        defer self.bracket_depth = depth;
        var patterns: std.ArrayList(ast.GroupedTypedMatchPattern) = .empty;
        while (true) {
            self.skipNewlines();
            const span = self.tok.span;
            if (self.tok.tag != .ident) return self.unsupported(span, "this grouped type pattern");
            const name = self.text(span);
            if (isKeyword(name)) {
                const message = try self.diags.fmt("expected pattern, found reserved word `{s}`", .{name});
                const label = try self.diags.fmt("`{s}` is reserved and cannot be used as a name; rename it, for example `{s}_value`", .{ name, name });
                return self.fail("parse.expected-pattern", message, span, label);
            }
            self.advance();
            if (!self.isIdent("is")) return self.unsupported(self.tok.span, "this grouped type pattern");
            self.advance();
            const ty = try self.parseType();
            if (ty.args.len != 0 or ty.optional or ty.module != null or ty.callable_type != null)
                return self.unsupported(ty.span, "this grouped type pattern shape");
            try patterns.append(self.arena, .{
                .span = span.join(ty.span),
                .binding = if (std.mem.eql(u8, name, "_")) null else .{ .name = name, .span = span },
                .ty = ty,
            });
            self.skipNewlines();
            if (self.tok.tag != .pipe) break;
            self.advance();
        }
        if (self.tok.tag == .comma) return self.fail("parse.expected-token", grouped_pattern_close, self.tok.span, grouped_pattern_close);
        _ = try self.expect(.rparen, "`)`");
        return patterns.toOwnedSlice(self.arena);
    }

    /// Only a group beginning with a qualified field-pattern head is admitted
    /// here. Ordinary expression grouping and all structural groups keep the
    /// existing parser routes.
    fn nextStartsGroupedQualifiedFields(self: *const Parser) bool {
        if (self.tok.tag != .lparen) return false;
        var probe = self.lex;
        var token = probe.next();
        while (token.tag == .newline) token = probe.next();
        if (token.tag != .ident) return false;
        var qualified = false;
        while (true) {
            token = probe.next();
            if (token.tag == .lbrace) return qualified;
            if (token.tag != .dot or probe.next().tag != .ident) return false;
            qualified = true;
        }
    }

    fn parseGroupedQualifiedFields(self: *Parser, patterns: *std.ArrayList(*ast.Expr), alternatives: *std.ArrayList([]const ast.BindingField)) Error![]const ast.BindingField {
        _ = try self.expect(.lparen, "`(`");
        const depth = self.bracket_depth;
        self.bracket_depth += 1;
        defer self.bracket_depth = depth;
        var first: ?[]const ast.BindingField = null;
        while (true) {
            self.skipNewlines();
            const saved = self.field_before_block;
            self.field_before_block = true;
            const pattern = self.parsePostfix() catch |err| {
                self.field_before_block = saved;
                return err;
            };
            self.field_before_block = saved;
            if (pattern.kind != .field or self.tok.tag != .lbrace) return self.unsupported(pattern.span, "this grouped error field pattern");
            var literals: std.ArrayList(ast.ErrorFieldLiteral) = .empty;
            const parsed = try self.parseBindingFields(&literals);
            if (literals.items.len != 0) return self.unsupported(literals.items[0].span, "a literal grouped error field pattern");
            for (parsed.fields) |field| if (field.target != .name) return self.unsupported(field.span, "a nested grouped error field pattern");
            // Keep the complete written variant-pattern span for the existing
            // alternative-binding and nominal-family diagnostic contracts.
            pattern.span = pattern.span.join(parsed.close);
            try patterns.append(self.arena, pattern);
            if (first == null) first = parsed.fields else try alternatives.append(self.arena, parsed.fields);
            self.skipNewlines();
            if (self.tok.tag != .pipe) break;
            self.advance();
        }
        if (self.tok.tag == .comma) return self.fail("parse.expected-token", grouped_pattern_close, self.tok.span, grouped_pattern_close);
        _ = try self.expect(.rparen, "`)`");
        return first.?;
    }

    /// One more `Family.Variant {field}` pattern of an arm that has one.
    fn parseFieldAlternative(self: *Parser, patterns: *std.ArrayList(*ast.Expr), fields: *std.ArrayList([]const ast.BindingField), inferred: bool) Error!void {
        if (self.tok.tag != .ident and !(inferred and self.tok.tag == .dot)) return self.unsupported(self.tok.span, "this match pattern");
        const saved = self.field_before_block;
        self.field_before_block = true;
        defer self.field_before_block = saved;
        const pattern = try self.parsePostfix();
        if (pattern.kind != .field and !(inferred and pattern.kind == .variant)) return self.unsupported(pattern.span, "this match pattern");
        if (self.tok.tag != .lbrace) return self.unsupported(self.tok.span, "alternative error field patterns");
        try patterns.append(self.arena, pattern);
        try fields.append(self.arena, (try self.parseBindingFields(null)).fields);
    }

    // Statement arms may end at their own closing brace. Expression arms,
    // ordinary values (including record literals), bindings, and returns
    // still need a comma, newline, semicolon or the match's closing brace.
    // The token at the beginning identifies the block/compound statement,
    // since a single non-expression statement also lowers into a Block node.
    fn selfDelimitedMatchArm(self: *Parser, start: Token, body: *const ast.Expr) bool {
        if (body.span.end <= start.span.start or self.source.text[body.span.end - 1] != '}') return false;
        return switch (start.tag) {
            .lbrace => body.kind == .block,
            .ident => eqlAny(self.text(start.span), &.{ "if", "while", "for", "loop", "match", "guard" }),
            else => false,
        };
    }

    fn parseMatchArm(self: *Parser, context: MatchArmContext) Error!*ast.Expr {
        const saved = self.match_arm_body;
        defer self.match_arm_body = saved;
        self.match_arm_body = .{ .block_depth = self.block_depth, .bracket_depth = self.bracket_depth };
        if (context == .expression) return self.leavingArm(try self.parseExpr());
        const statement = try self.parseResultArmStatement();
        if (statement.kind == .expr) return statement.kind.expr;
        return self.newExpr(statement.span, .{ .block = try self.singleStatementBlock(statement) });
    }

    fn parseResultValueArms(self: *Parser, start: Span, value: *ast.Expr, context: MatchArmContext) Error!*ast.Expr {
        if (self.isIdent("Ok")) return self.parseResultConstructorArms(start, value);
        if (!self.isIdent("Err")) return self.unsupported(self.tok.span, "this match pattern");
        var probe = self.lex;
        const open = probe.next();
        const binding = probe.next();
        if (open.tag == .lparen and binding.tag == .ident and probe.next().tag == .rparen) return self.parseResultConstructorArms(start, value);
        self.advance();
        _ = try self.expect(.lparen, "`(`");
        if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this error match pattern");
        const first = self.tok.span;
        self.advance();
        try self.lastSpreadDot();
        if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this error match pattern");
        var family = first;
        var module: ?[]const u8 = null;
        var variant = self.tok.span;
        self.advance();
        if (self.tok.tag == .dot) {
            module = self.text(first);
            family = variant;
            self.advance();
            if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this error match pattern");
            variant = self.tok.span;
            self.advance();
        }
        var literals: std.ArrayList(ast.ErrorFieldLiteral) = .empty;
        const fields = (try self.parseBindingFields(&literals)).fields;
        _ = try self.expect(.rparen, "`)`");
        _ = try self.expect(.fat_arrow, "`=>`");
        const failure = try self.parseMatchArm(context);
        self.skipTerminators();
        if (!self.isIdent("else")) return self.unsupported(self.tok.span, "this match arm");
        self.advance();
        _ = try self.expect(.fat_arrow, "`=>`");
        const otherwise = try self.parseMatchArm(context);
        self.skipTerminators();
        const close = (try self.expect(.rbrace, "`}`")).span;
        return self.newExpr(start.join(close), .{ .result_match = .{ .value = value, .module = module, .family = self.text(family), .variant = self.text(variant), .fields = fields, .literals = try literals.toOwnedSlice(self.arena), .failure = failure, .otherwise = otherwise } });
    }

    fn parseResultConstructorArms(self: *Parser, start: Span, subject: *ast.Expr) Error!*ast.Expr {
        var arms: [2]ast.ResultValueArm = undefined;
        var count: usize = 0;
        while (count < arms.len and self.tok.tag != .rbrace) : (count += 1) {
            const pattern_start = self.tok.span;
            const pattern: @FieldType(ast.ResultValueArm, "pattern") = if (self.isIdent("Ok")) .ok else if (self.isIdent("Err")) .err else return self.unsupported(pattern_start, "this match pattern");
            self.advance();
            _ = try self.expect(.lparen, "`(`");
            const name = (try self.expect(.ident, "a pattern binder")).span;
            if (self.capitalized(name)) return self.unsupported(name, "this match binding");
            const close = (try self.expect(.rparen, "`)`")).span;
            _ = try self.expect(.fat_arrow, "`=>`");
            arms[count] = .{
                .pattern = pattern,
                .span = pattern_start.join(close),
                .binding = if (std.mem.eql(u8, self.text(name), "_")) null else .{ .name = self.text(name), .span = name },
                .value = try self.leavingArm(try self.parseExpr()),
            };
            if (self.tok.tag == .comma) self.advance() else if (self.tok.tag != .newline and self.tok.tag != .semicolon and self.tok.tag != .rbrace) return self.unsupported(self.tok.span, "this match arm separator");
            self.skipTerminators();
        }
        if (self.tok.tag != .rbrace) return self.unsupported(self.tok.span, "this match arm");
        const close = self.tok.span;
        self.advance();
        return self.newExpr(start.join(close), .{ .result_match_values = .{ .value = subject, .arms = try self.arena.dupe(ast.ResultValueArm, arms[0..count]) } });
    }

    fn parseModuleContract(self: *Parser) Error!*ast.TypeExpr {
        const start = self.tok.span;
        const exact = self.isIdent("exact");
        if (exact) self.advance();
        if (!self.isIdent("module")) return self.unsupported(self.tok.span, "validated types");
        self.advance();
        _ = try self.expect(.lbrace, "`{`");
        const saved_depth = self.bracket_depth;
        defer self.bracket_depth = saved_depth;
        self.bracket_depth += 1;
        self.skipTerminators();
        var methods: std.ArrayList(ast.ModuleExport) = .empty;
        var values: std.ArrayList(ast.ModuleValue) = .empty;
        var names: std.StringHashMapUnmanaged(void) = .empty;
        while (self.tok.tag != .rbrace) {
            if (!self.isIdent("export")) return self.unsupported(self.tok.span, "this module contract entry");
            const entry_start = self.tok.span;
            self.advance();
            const optional = self.isIdent("optional");
            if (optional) self.advance();
            const kind: ?ast.FuncKind = if (self.isIdent("let"))
                null
            else if (self.isIdent("pure"))
                .pure
            else if (self.isIdent("proc"))
                .proc
            else
                return self.unsupported(self.tok.span, "this module contract entry");
            self.advance();
            if (self.tok.tag != .ident) return self.fail("parse.expected-ident", "expected function name", self.tok.span, "expected function name");
            const name = self.tok.span;
            self.advance();
            if (kind) |callable| {
                _ = try self.expect(.lparen, "`(`");
                var params: std.ArrayList(ast.Param) = .empty;
                self.skipNewlines();
                while (self.tok.tag != .rparen) {
                    if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this module contract parameter");
                    const param = self.tok.span;
                    self.advance();
                    _ = try self.expect(.colon, "`:`");
                    const ty = try self.parseType();
                    var default: ?*ast.Expr = null;
                    if (self.tok.tag == .eq) {
                        self.advance();
                        default = try self.parseExpr();
                    }
                    try params.append(self.arena, .{ .name = self.text(param), .span = param, .ty = ty, .default = default });
                    self.skipNewlines();
                    if (self.tok.tag != .comma) break;
                    self.advance();
                    self.skipNewlines();
                }
                _ = try self.expect(.rparen, "`)`");
                var effects: ?[]const ast.Effect = null;
                if (self.tok.tag == .lbracket and callable == .proc) effects = try self.parseEffects();
                var ret: ?*ast.TypeExpr = null;
                if (self.tok.tag == .arrow) {
                    self.advance();
                    ret = try self.parseType();
                }
                try self.checkModuleEntryName(&names, name, entry_start);
                try methods.append(self.arena, .{ .name = self.text(name), .span = name, .kind = callable, .params = try params.toOwnedSlice(self.arena), .ret = ret, .effects = effects, .optional = optional });
            } else {
                _ = try self.expect(.colon, "`:`");
                const ty = try self.parseType();
                try self.checkModuleEntryName(&names, name, entry_start);
                try values.append(self.arena, .{ .name = self.text(name), .ty = ty, .optional = optional });
            }
            self.skipTerminators();
            if (self.tok.tag == .comma) {
                self.advance();
                self.skipNewlines();
            } else if (self.tok.tag != .rbrace and !self.isIdent("export")) return self.fail("parse.expected-token", "expected `}`", self.tok.span, "expected `}`");
        }
        const end = self.tok.span;
        self.bracket_depth = saved_depth;
        self.advance();
        const t = try self.arena.create(ast.TypeExpr);
        t.* = .{ .name = "", .span = start.join(end), .args = &.{}, .module_contract = .{ .exact = exact, .methods = try methods.toOwnedSlice(self.arena), .values = try values.toOwnedSlice(self.arena) } };
        return t;
    }

    fn checkModuleEntryName(self: *Parser, names: *std.StringHashMapUnmanaged(void), name: Span, entry: Span) Error!void {
        const existing = try names.getOrPut(self.arena, self.text(name));
        if (existing.found_existing) {
            var end = self.tok.span.start;
            while (end > entry.start and std.ascii.isWhitespace(self.source.text[end - 1])) end -= 1;
            return self.fail("check.duplicate-name", "duplicate module contract export", .{ .start = entry.start, .end = end }, "duplicate module contract export");
        }
    }

    fn parseSchema(self: *Parser) Error!*ast.TypeExpr {
        const open = self.tok.span;
        self.advance();
        const saved_depth = self.bracket_depth;
        defer self.bracket_depth = saved_depth;
        self.bracket_depth += 1;
        self.skipNewlines();
        var fields: std.ArrayList(ast.SchemaField) = .empty;
        while (self.tok.tag != .rbrace) {
            if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this schema field");
            const name_span = self.tok.span;
            self.advance();
            if (self.tok.tag != .colon) return self.unsupported(name_span, "this schema field");
            self.advance();
            const ty = try self.parseType();
            var default: ?*ast.Expr = null;
            if (self.tok.tag == .eq) {
                self.advance();
                default = try self.parseExpr();
            }
            try fields.append(self.arena, .{ .name = self.text(name_span), .span = name_span, .ty = ty, .default = default });
            self.skipNewlines();
            if (self.tok.tag == .comma) {
                self.advance();
                self.skipNewlines();
                continue;
            }
            if (self.tok.tag != .rbrace) return self.fail("parse.expected-token", "expected `}`", self.tok.span, "expected `}`");
        }
        const close = self.tok.span;
        self.bracket_depth = saved_depth;
        self.advance();
        const t = try self.arena.create(ast.TypeExpr);
        t.* = .{ .name = "", .span = open.join(close), .args = &.{}, .record = try fields.toOwnedSlice(self.arena) };
        return t;
    }

    /// `test NAME [effects] { |ctx| ... }`
    fn parseTest(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        const name_span = self.tok.span;
        self.advance();
        if (self.block_depth != 0) try self.diags.add(.{ .code = "parse.test-nested", .message = "test declarations must be top-level", .span = self.tok.span, .label = "test declarations must be top-level" });
        var effects: ?[]const ast.Effect = null;
        if (self.tok.tag == .lbracket) effects = try self.parseEffects();
        var param: ?Span = null;
        self.block_param = &param;
        defer self.block_param = null;
        const body = try self.parseBlock();
        var params: std.ArrayList(ast.Param) = .empty;
        if (param) |span| {
            if (!std.mem.eql(u8, self.text(span), "_")) {
                const ty = try self.arena.create(ast.TypeExpr);
                ty.* = .{ .name = "TestContext", .span = span, .args = &.{} };
                try params.append(self.arena, .{ .name = self.text(span), .span = span, .ty = ty });
            }
        }
        const func = try self.arena.create(ast.Func);
        func.* = .{
            .kind = .@"test",
            .name = self.text(name_span),
            .name_span = name_span,
            .params = try params.toOwnedSlice(self.arena),
            .ret = null,
            .effects = effects,
            .body = body,
            .span = start.join(body.span),
        };
        return self.newStmt(func.span, .{ .func = func });
    }

    fn isWithoutHead(self: *Parser) bool {
        var probe = self.lex;
        var token = probe.next();
        if (token.span.start == self.tok.span.end) return false;
        while (true) {
            if (token.tag != .ident or std.meta.stringToEnum(ast.Effect, self.text(token.span)) == null) return false;
            token = probe.next();
            if (token.tag == .lbrace) return true;
            if (token.tag != .comma) return false;
            token = probe.next();
        }
    }

    fn parseWithout(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        var effects: std.ArrayList(ast.Effect) = .empty;
        var end = start;
        while (true) {
            end = self.tok.span;
            try effects.append(self.arena, std.meta.stringToEnum(ast.Effect, self.text(end)).?);
            self.advance();
            if (self.tok.tag != .comma) break;
            self.advance();
        }
        const body = try self.parseBlock();
        body.excluded_effects = try effects.toOwnedSlice(self.arena);
        body.exclusion_head = start.join(end);
        const value = try self.newExpr(body.span, .{ .block = body });
        return self.newStmt(start.join(body.span), .{ .expr = value });
    }

    fn parseEffects(self: *Parser) Error![]const ast.Effect {
        const open = self.tok.span;
        self.advance();
        var effects: std.ArrayList(ast.Effect) = .empty;
        if (self.skipLines(open.end)) |comment| return self.fail("parse.expected-ident", "expected effect name", comment, "expected effect name");
        while (self.tok.tag != .rbracket) {
            if (self.tok.tag != .ident) return self.fail("parse.expected-ident", "expected effect name", self.tok.span, "expected effect name");
            const name = self.text(self.tok.span);
            const effect = std.meta.stringToEnum(ast.Effect, name) orelse {
                const message = try self.diags.fmt("unknown effect `{s}`", .{name});
                return self.fail("parse.unknown-effect", message, self.tok.span, message);
            };
            try effects.append(self.arena, effect);
            var end = self.tok.span.end;
            self.advance();
            if (self.skipLines(end)) |comment| return self.fail("parse.expected-token", "expected `]` after effects", comment, "expected `]` after effects");
            if (self.tok.tag == .comma) {
                end = self.tok.span.end;
                self.advance();
                if (self.skipLines(end)) |comment| return self.fail("parse.expected-ident", "expected effect name", comment, "expected effect name");
                continue;
            }
            if (self.tok.tag != .rbracket) return self.fail("parse.expected-token", "expected `]`", self.tok.span, "expected `]`");
        }
        self.advance();
        return effects.toOwnedSlice(self.arena);
    }

    fn parseTransferFallback(self: *Parser) Error!?*ast.Expr {
        if (self.tok.tag != .lbrace) return null;
        var probe = self.lex;
        const first = probe.next();
        const explicit = first.tag == .pipe;
        if (!explicit and self.braceForm() != .block) return null;
        const binder = if (explicit) probe.next() else null;
        // Let the value-block parser report both diagnostics for an empty header.
        if (first.tag == .pipe_pipe or (explicit and binder.?.tag == .pipe)) return null;
        const saved_item = self.key_item;
        const saved_explicit = self.explicit_item;
        const saved_used = self.item_used;
        const saved_fold = self.fold_item;
        var used = false;
        self.key_item = if (explicit) null else "\x00fallback-item";
        self.explicit_item = if (binder) |name| self.text(name.span) else null;
        self.item_used = &used;
        self.fold_item = false;
        defer {
            self.key_item = saved_item;
            self.explicit_item = saved_explicit;
            self.item_used = saved_used;
            self.fold_item = saved_fold;
        }
        const block = try self.parseBlock();
        const parameter = if (block.parameters.len != 0) block.parameters[0] else null;
        if (block.parameters.len > 1) block.excess_parameter = block.parameters[1];
        block.parameters = &.{};
        if (block.stmts.len != 0 and parameter != null and std.mem.eql(u8, self.text(parameter.?), "_")) switch (block.stmts[block.stmts.len - 1].kind) {
            .@"break", .@"continue" => block.fallback_handler = true,
            else => {},
        };
        if (!block.fallback_handler) block.fallback_binding = .{
            .name = if (parameter) |name| self.text(name) else "\x00fallback-item",
            .span = parameter orelse block.span,
            .used = parameter != null or used,
        };
        const handler = try self.newExpr(block.span, .{ .block = block });
        return handler;
    }

    fn parseBlock(self: *Parser) Error!*ast.Block {
        return self.parseBlockWithPair(null);
    }

    const BlockHeader = struct { span: Span, parameters: []const Span, comment: ?Span };

    /// Skips line breaks since `after`, and gives the first comment among them.
    fn skipLines(self: *Parser, after: u32) ?Span {
        self.skipNewlines();
        const skipped = self.source.text[after..self.tok.span.start];
        const offset = std.mem.indexOfScalar(u8, skipped, '#') orelse return null;
        const end = std.mem.indexOfScalarPos(u8, skipped, offset, '\n') orelse skipped.len;
        return .{ .start = after + @as(u32, @intCast(offset)), .end = after + @as(u32, @intCast(end)) };
    }

    fn parseBlockHeader(self: *Parser) Error!BlockHeader {
        const open = self.tok.span;
        self.advance();
        var end = open.end;
        var parameters: std.ArrayList(Span) = .empty;
        var comment = self.skipLines(end);
        while (comment != null or (self.tok.tag != .pipe and self.tok.tag != .eof)) {
            const name = comment orelse self.tok.span;
            if (comment != null or self.tok.tag != .ident or isKeyword(self.text(name))) {
                const message = "expected block parameter name";
                if (comment == null and self.tok.tag == .ident) {
                    const word = self.text(name);
                    try self.diags.add(.{
                        .code = "parse.expected-ident",
                        .message = try self.diags.fmt(message ++ ", found reserved word `{s}`", .{word}),
                        .span = name,
                        .label = try self.diags.fmt("`{s}` is reserved and cannot be used as a name; rename it, for example `{s}_value`", .{ word, word }),
                    });
                } else try self.diags.add(.{ .code = "parse.expected-ident", .message = message, .span = name, .label = message });
                break;
            }
            try parameters.append(self.arena, name);
            end = name.end;
            self.advance();
            comment = self.skipLines(end);
            if (comment != null or self.tok.tag != .comma) break;
            end = self.tok.span.end;
            self.advance();
            comment = self.skipLines(end);
        }
        if (comment == null and self.tok.tag == .pipe) {
            end = self.tok.span.end;
            self.advance();
        } else {
            const message = "expected `|` after block parameters";
            try self.diags.add(.{ .code = "parse.expected-token", .message = message, .span = comment orelse self.tok.span, .label = message });
        }
        const span: Span = .{ .start = open.start, .end = end };
        if (parameters.items.len == 0) {
            const message = "a block parameter list needs one name or `_` between the pipes";
            try self.diags.add(.{ .code = "parse.block-params", .message = message, .span = span, .label = message });
        }
        return .{ .span = span, .parameters = try parameters.toOwnedSlice(self.arena), .comment = comment };
    }

    fn parseErrorHandlerBlock(self: *Parser, after_else: u32) Error!*ast.Block {
        const brace_message = "expected `{` to start block";
        if (self.skipLines(after_else)) |comment| {
            try self.diags.add(.{ .code = "parse.expected-token", .message = brace_message, .span = comment, .label = brace_message });
            if (self.tok.tag == .pipe) {
                const message = "expected expression";
                try self.diags.add(.{ .code = "parse.expected-expression", .message = message, .span = self.tok.span, .label = message });
                _ = try self.parseBlockHeader();
            }
            return self.parseBlock();
        }
        if (self.tok.tag != .pipe) return self.parseBlock();

        const header = try self.parseBlockHeader();
        const comment = header.comment orelse self.skipLines(header.span.end);
        if (header.comment != null) {
            while (self.tok.tag == .ident or self.tok.tag == .comma or self.tok.tag == .pipe) self.advance();
            self.skipNewlines();
        }
        const next = self.tok;
        const span = header.span.join(next.span);
        const between = self.source.text[header.span.end..next.span.start];
        const replacement = if (next.tag == .lbrace and comment == null)
            try self.diags.fmt("{{ {s}{s}", .{ self.text(header.span), std.mem.trimEnd(u8, between, " \t") })
        else
            null;
        try self.diags.add(.{
            .code = "parse.block-header-migration",
            .message = "put error-handler parameters inside the block: `else { |failure| ... }`",
            .span = header.span,
            .label = "move this header after `{`",
            .help = if (replacement) |rewritten| try self.diags.fmt("move the header inside the block -> {s}", .{rewritten}) else null,
            .migration_edit = if (replacement) |rewritten| .{ .span = span, .replacement = rewritten } else null,
        });
        if (comment) |at| {
            try self.diags.add(.{ .code = "parse.expected-token", .message = brace_message, .span = at, .label = brace_message });
        }
        const block = try self.parseBlock();
        if (comment == null) {
            if (block.parameters.len == 0) {
                block.parameters = header.parameters;
            } else {
                try self.diags.add(.{
                    .code = "parse.block-params",
                    .message = "an error handler cannot have two parameter headers",
                    .span = span,
                    .label = "remove the outside header",
                });
            }
        }
        return block;
    }

    fn parseBlockWithPair(self: *Parser, parameters: ?*[2]Span) Error!*ast.Block {
        const saved_depth = self.bracket_depth;
        self.bracket_depth = 0;
        defer self.bracket_depth = saved_depth;
        const open = self.tok;
        if (open.tag != .lbrace) {
            const diagnostics = self.diags.items.items;
            if (diagnostics.len != 0) {
                const last = diagnostics[diagnostics.len - 1];
                if (last.span.start == open.span.start and
                    eqlAny(last.code, &.{ "parse.unsupported-boolean-operator", "parse.unsupported-then" }))
                {
                    const message = "expected `{` to start block";
                    try self.diags.add(.{ .code = "parse.expected-token", .message = message, .span = open.span, .label = message });
                    return error.RecoverFromToken;
                }
            }
            const at: Span = .{ .start = open.span.start, .end = open.span.start + 1 };
            return self.fail("parse.expected-token", "expected `{` to start block", at, "expected `{` to start block");
        }
        self.advance();
        // A block's parameters may stand on a line below its brace.
        if (parameters != null or self.block_param != null) self.skipNewlines();
        var block_parameters: []const Span = &.{};
        var empty_params: ?Span = null;
        if (self.tok.tag == .pipe_pipe) {
            empty_params = self.tok.span;
            self.advance();
        } else if (self.tok.tag == .pipe) {
            var probe = self.lex;
            const close = probe.next();
            if (close.tag == .pipe) {
                empty_params = self.tok.span.join(close.span);
                self.advance();
                self.advance();
            }
        }
        var excess_parameter: ?Span = null;
        if (empty_params) |span| {
            const message = "a block parameter list needs one name or `_` between the pipes";
            try self.diags.add(.{ .code = "parse.block-params", .message = message, .span = span, .label = message });
            self.block_param = null;
        } else if (parameters) |pair| {
            _ = try self.expect(.pipe, "`|`");
            pair[0] = (try self.expect(.ident, "accumulator parameter")).span;
            _ = try self.expect(.comma, "`,`");
            pair[1] = (try self.expect(.ident, "item parameter")).span;
            while (self.tok.tag == .comma) {
                self.advance();
                const extra = try self.expect(.ident, "block parameter name");
                if (excess_parameter == null) excess_parameter = extra.span;
            }
            _ = try self.expect(.pipe, "`|`");
        } else if (self.block_param) |slot| {
            self.block_param = null;
            if (self.tok.tag == .pipe) {
                self.advance();
                if (self.tok.tag != .ident) return self.fail("parse.expected-ident", "expected block parameter name", self.tok.span, "expected block parameter name");
                slot.* = self.tok.span;
                self.advance();
                if (self.stream_header) while (self.tok.tag == .comma) {
                    self.advance();
                    const extra = try self.expect(.ident, "block parameter name");
                    if (excess_parameter == null) excess_parameter = extra.span;
                };
                _ = try self.expect(.pipe, "`|`");
            }
        } else {
            self.skipTerminators();
            if (self.tok.tag == .pipe) block_parameters = (try self.parseBlockHeader()).parameters;
        }
        const saved_stream_header = self.stream_header;
        self.stream_header = false;
        defer self.stream_header = saved_stream_header;
        var stmts: std.ArrayList(*ast.Stmt) = .empty;
        self.block_depth += 1;
        defer self.block_depth -= 1;
        while (true) {
            self.skipTerminators();
            if (self.tok.tag == .rbrace) break;
            if (self.tok.tag == .eof) {
                return self.fail("parse.expected-token", "expected `}` to close block", self.tok.span, "expected `}` to close block");
            }
            const statement_tok = self.tok;
            const statement_lex = self.lex;
            const stmt = self.parseStmt() catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.RecoverFromToken => {
                    self.recoverFromToken();
                    continue;
                },
                error.Reported => {
                    self.tok = statement_tok;
                    self.lex = statement_lex;
                    self.recoverInBlock();
                    continue;
                },
            };
            try stmts.append(self.arena, stmt);
            if (endsWithBlock(stmt)) {
                if (self.tok.tag == .question) return self.unsupported(self.tok.span, "`?` after this block");
                continue;
            }
            self.expectTerminator(stmt.span, true) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Reported => if (!self.resumeAfterTerminator()) self.recoverInBlock(),
            };
        }
        const close = self.tok.span;
        self.advance();
        const block = try self.arena.create(ast.Block);
        block.* = .{ .span = open.span.join(close), .stmts = try stmts.toOwnedSlice(self.arena), .excess_parameter = excess_parameter, .parameters = block_parameters };
        return block;
    }

    fn parseThenBlock(self: *Parser, condition: ?bool) Error!*ast.Block {
        const enclosing = self.loop_break;
        defer self.loop_break = enclosing;
        if (condition == false) self.loop_break = null;
        return self.parseBlock();
    }

    fn startsElseArm(self: *Parser) bool {
        if (!self.isIdent("else")) return false;
        var probe = self.lex;
        return probe.next().tag == .fat_arrow;
    }

    /// Reads the `else` that continues the `if` whose block ends at `closing`, and
    /// tells whether it stands for `else if`, as a misspelled `elif` does, whose
    /// token stays for the nested `if`. No statement starts with `else`, so one on a
    /// later line belongs to this `if` too, unless it is the `else =>` of a match.
    fn consumeElse(self: *Parser, closing: Span) Error!?bool {
        if (self.tok.tag == .newline) {
            var probe = self.lex;
            var keyword = probe.next();
            while (keyword.tag == .newline) keyword = probe.next();
            if (keyword.tag != .ident) return null;
            const after = probe.next().tag;
            const elif = std.mem.eql(u8, self.text(keyword.span), "elif") and after != .eq and after != .fat_arrow and after != .newline and after != .eof;
            if (!elif and (!std.mem.eql(u8, self.text(keyword.span), "else") or after == .fat_arrow)) return null;
            const finding: diag.Diagnostic = .{
                .code = "parse.detached-else",
                .message = "`else` must be on the same line as the `}` that closes the `if` block",
                .span = keyword.span,
                .label = "a newline before `else` ends the `if` statement",
                .note = "the rule: a newline ends the `if` statement at its `}`, and no statement begins with `else`",
            };
            const brace: Span = .{ .start = closing.end - 1, .end = closing.end };
            const gap = std.mem.trim(u8, self.source.text[closing.end..keyword.span.start], " \t\r\n");
            try self.diags.add(if (gap.len != 0) finding else try self.diags.withEdit(self.source, finding, "join `else` to the closing `}`", .{
                .span = brace.join(keyword.span),
                .replacement = try self.diags.fmt("{s} {s}", .{ self.text(brace), if (elif) "else if" else "else" }),
                .exact = true,
            }));
            self.skipNewlines();
        }
        if (self.isIdent("elif")) {
            try self.diags.add(.{
                .code = "parse.foreign-syntax",
                .message = "XSH spells `elif` as `else if`",
                .span = self.tok.span,
                .label = "write `else if`",
                .help = "replace with `else if` -> else if",
                .fix_edit = .{ .span = self.tok.span, .replacement = "else if" },
            });
            return true;
        }
        if (!self.conditionalElse()) return null;
        self.advance();
        return self.isIdent("if");
    }

    // In a statement match, `if ... { ... } else =>` starts the fallback arm.
    fn conditionalElse(self: *Parser) bool {
        return self.isIdent("else") and !(self.endsMatchArmBody() and self.startsElseArm());
    }

    fn parseIf(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        if (self.isIdent("let")) return self.parsePatternBranch(start, .conditional);
        const cond = try self.parseCondition();
        const selected = ast.literalBool(cond);
        const then = try self.parseThenBlock(selected);
        const enclosing = self.loop_break;
        defer self.loop_break = enclosing;
        if (selected == true) self.loop_break = null;
        var end = then.span;
        var otherwise: ?ast.Else = null;
        if (try self.consumeElse(then.span)) |another| {
            if (another) {
                try self.enter(self.tok.span);
                defer self.leave();
                const nested = try self.parseIf();
                end = nested.span;
                otherwise = .{ .@"if" = nested };
            } else {
                const block = try self.parseBlock();
                end = block.span;
                otherwise = .{ .block = block };
            }
        }
        return self.newStmt(start.join(end), .{ .@"if" = .{ .cond = cond, .then = then, .otherwise = otherwise } });
    }

    const PatternBranch = enum { conditional, value, loop, guard };

    fn parsePatternBranch(self: *Parser, start: Span, kind: PatternBranch) Error!*ast.Stmt {
        const let_span = self.tok.span;
        self.advance();
        if (kind != .guard and (self.isIdent("is") or self.tok.tag == .lparen or (self.tok.tag == .ident and !self.isIdent("Ok") and !self.isIdent("Err") and blk: {
            var probe = self.lex;
            const after = probe.next();
            break :blk after.tag == .lparen or (after.tag == .dot and probe.next().tag == .ident) or (after.tag == .ident and std.mem.eql(u8, self.text(after.span), "is"));
        }) or (self.tok.tag == .dot and blk: {
            var probe = self.lex;
            const variant = probe.next();
            break :blk variant.tag == .ident and std.ascii.isUpper(self.text(variant.span)[0]);
        }) or self.tok.tag == .int or self.tok.tag == .number_other or self.tok.tag == .string)) return self.parseScalarPatternBranch(start, kind, null);
        var name_span: Span = undefined;
        var binding_fields: ?[]const ast.BindingField = null;
        var annotation: ?*ast.TypeExpr = null;
        // The Result pattern inside this one, as in `Ok(Err(failure))`.
        var nested: ?ast.IfPattern = null;
        const pattern: ast.IfPattern = if (self.tok.tag == .lbracket) blk: {
            if (kind == .guard) return self.unsupported(self.tok.span, "this guard list pattern");
            name_span = self.tok.span;
            break :blk .{ .list = try self.parseListPattern(.{ .conditional = let_span }) };
        } else if (self.isIdent("Ok") or (kind != .guard and self.isIdent("Err"))) blk: {
            const matches_failure = self.isIdent("Err");
            if (matches_failure) {
                var probe = self.lex;
                const open = probe.next();
                const first = probe.next();
                if ((kind == .conditional or kind == .value) and open.tag == .lparen and first.tag == .dot and probe.next().tag == .ident and (probe.next().tag == .lbrace or probe.next().tag == .rparen)) {
                    self.advance();
                    self.advance();
                    self.advance();
                    name_span = self.tok.span;
                    self.advance();
                    var literals: std.ArrayList(ast.ErrorFieldLiteral) = .empty;
                    var fields: []const ast.BindingField = &.{};
                    var close = self.tok.span;
                    if (self.tok.tag == .lbrace) {
                        const parsed = try self.parseBindingFields(&literals);
                        fields = parsed.fields;
                        close = parsed.close;
                    }
                    if (literals.items.len != 0) return self.unsupported(name_span, "a literal error field in an `if let` pattern");
                    _ = try self.expect(.rparen, "`)`");
                    break :blk .{ .error_variant = .{ .name = self.text(name_span), .fields = fields, .span = name_span.join(close) } };
                }
                if ((kind == .conditional or kind == .value) and open.tag == .lparen and first.tag == .ident and qualifiedVariantFollows(probe)) {
                    self.advance();
                    self.advance();
                    const family_start = self.tok.span;
                    var family = try self.newExpr(family_start, .{ .name = self.text(family_start) });
                    self.advance();
                    self.advance();
                    name_span = self.tok.span;
                    self.advance();
                    while (self.tok.tag == .dot) {
                        family = try self.newExpr(family.span.join(name_span), .{ .field = .{ .target = family, .name = self.text(name_span), .name_span = name_span } });
                        self.advance();
                        name_span = self.tok.span;
                        self.advance();
                    }
                    var literals: std.ArrayList(ast.ErrorFieldLiteral) = .empty;
                    var fields: []const ast.BindingField = &.{};
                    var close = self.tok.span;
                    if (self.tok.tag == .lbrace) {
                        const parsed = try self.parseBindingFields(&literals);
                        fields = parsed.fields;
                        close = parsed.close;
                    }
                    if (literals.items.len != 0) return self.unsupported(name_span, "a literal error field in an `if let` pattern");
                    _ = try self.expect(.rparen, "`)`");
                    break :blk .{ .error_variant = .{ .name = self.text(name_span), .fields = fields, .family = family, .span = family_start.join(close) } };
                }
                if (open.tag != .lparen or first.tag != .ident or probe.next().tag != .rparen) {
                    return self.unsupported(self.tok.span, "this `if let` pattern");
                }
            }
            self.advance();
            _ = try self.expect(.lparen, "`(`");
            if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this `if let` binding");
            name_span = self.tok.span;
            self.advance();
            if (kind != .guard and self.tok.tag == .lparen and eqlAny(self.text(name_span), &.{ "Ok", "Err" })) {
                nested = if (self.text(name_span).len == 2) .ok else .err;
                self.advance();
                if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this `if let` binding");
                name_span = self.tok.span;
                self.advance();
                _ = try self.expect(.rparen, "`)`");
            }
            _ = try self.expect(.rparen, "`)`");
            break :blk if (matches_failure) .err else .ok;
        } else if (self.tok.tag == .fstring) blk: {
            if (kind == .guard) return self.fail("parse.expected-ident", "expected binding name", self.tok.span, "expected binding name");
            var pattern_text = try self.parseTextPattern();
            name_span = pattern_text.span;
            if (self.isIdent("as")) {
                self.advance();
                pattern_text.alias = (try self.parsePatternAlias()).span;
            }
            break :blk .{ .text = pattern_text };
        } else if (self.tok.tag == .lbrace) blk: {
            name_span = self.tok.span;
            const saved = self.snapshot();
            self.advance();
            if (self.tok.tag == .ident) {
                const field = self.tok.span;
                self.advance();
                if (self.tok.tag == .colon) {
                    self.advance();
                    var probe = self.lex;
                    const after = probe.next();
                    if (self.tok.tag == .ident and after.tag == .ident and std.mem.eql(u8, self.text(after.span), "is")) {
                        if (kind == .guard or kind == .loop or isKeyword(self.text(self.tok.span))) return self.unsupported(field, "this record type pattern");
                        return self.parseScalarPatternBranch(start, kind, field);
                    }
                }
            }
            self.restore(saved);
            binding_fields = try self.parsePatternFields();
            break :blk .{ .present = let_span };
        } else if (self.tok.tag == .ident and !isKeyword(self.text(self.tok.span))) blk: {
            name_span = self.tok.span;
            self.advance();
            if (kind == .guard and self.tok.tag == .colon) {
                self.advance();
                annotation = try self.parseType();
            }
            if (self.tok.tag != .eq) return self.unsupported(name_span, "this `if let` pattern");
            break :blk .{ .present = let_span };
        } else return self.unsupported(self.tok.span, "this `if let` pattern");
        const name = if (binding_fields != null or pattern == .list or pattern == .text or pattern == .error_variant or std.mem.eql(u8, self.text(name_span), "_")) null else self.text(name_span);
        _ = try self.expect(.eq, "`=`");
        const value = value: {
            const previous = self.field_before_block;
            self.field_before_block = true;
            defer self.field_before_block = previous;
            break :value try self.parseExpr();
        };
        const then = if (kind == .guard) blk: {
            const empty = try self.arena.create(ast.Block);
            empty.* = .{ .span = value.span, .stmts = &.{} };
            break :blk empty;
        } else try self.parseBlock();
        var end = then.span;
        var otherwise: ?*ast.Block = null;
        if (kind == .loop) {
            otherwise = try self.singleStatementBlock(try self.newStmt(start, .@"break"));
        } else if (kind == .guard) {
            if (self.conditionalElse()) {
                const after_else = self.tok.span.end;
                self.advance();
                if (self.isIdent("if")) return self.unsupported(self.tok.span, "an else-if branch of a pattern guard");
                otherwise = try self.parseErrorHandlerBlock(after_else);
                end = otherwise.?.span;
            }
        } else if (try self.consumeElse(then.span)) |another| {
            otherwise = if (another) try self.patternElseIfBlock(kind == .value) else try self.parseBlock();
            end = otherwise.?.span;
        }
        if (kind == .guard and otherwise == null) return self.unsupported(self.tok.span, "this `guard` form");
        if (nested) |inner| {
            const held = "\x00nested-result";
            const matched = try self.newStmt(start.join(end), .{ .if_let = .{
                .pattern = inner, .name = name, .name_span = name_span, .value = try self.newExpr(name_span, .{ .name = held }), .then = then, .otherwise = otherwise,
            } });
            return self.newStmt(start.join(end), .{ .if_let = .{
                .pattern = pattern, .name = held, .name_span = name_span, .value = value, .then = try self.singleStatementBlock(matched), .otherwise = otherwise,
            } });
        }
        return self.newStmt(start.join(end), .{ .if_let = .{
            .pattern = pattern, .name = name, .name_span = name_span, .value = value, .then = then,
            .otherwise = otherwise, .continuation = kind == .guard, .fields = binding_fields, .record_match = binding_fields != null and kind != .guard, .ty = annotation,
        } });
    }

    fn patternElseIfBlock(self: *Parser, value: bool) Error!*ast.Block {
        try self.enter(self.tok.span);
        defer self.leave();
        if (!value) return self.singleStatementBlock(try self.parseIf());
        const nested = try self.parseIfExpr();
        return self.singleStatementBlock(try self.newStmt(nested.span, .{ .expr = nested }));
    }

    fn parseScalarPatternBranch(self: *Parser, start: Span, kind: PatternBranch, open_field: ?Span) Error!*ast.Stmt {
        var patterns: std.ArrayList(*ast.Expr) = .empty;
        var field_patterns: std.ArrayList(?[]const ast.BindingField) = .empty;
        var facet: ?Span = null;
        var type_pattern: ?*ast.TypeExpr = null;
        var type_binding: ?ast.ErrorBinding = null;
        if (self.isIdent("is")) {
            self.advance();
            if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this pattern condition");
            facet = self.tok.span;
            self.advance();
        } else if (self.tok.tag == .ident and !isKeyword(self.text(self.tok.span)) and blk: {
            var probe = self.lex;
            const after = probe.next();
            break :blk after.tag == .ident and std.mem.eql(u8, self.text(after.span), "is");
        }) {
            const binding_span = self.tok.span;
            self.advance();
            self.advance();
            if (!std.mem.eql(u8, self.text(binding_span), "_")) type_binding = .{ .name = self.text(binding_span), .span = binding_span };
            type_pattern = try self.parseType();
        } else {
            const grouped = self.tok.tag == .lparen;
            if (grouped) self.advance();
            while (true) {
                const saved = self.field_before_block;
                const saved_item = self.key_item;
                const saved_explicit = self.explicit_item;
                self.field_before_block = true;
                if (self.tok.tag == .dot) {
                    self.key_item = null;
                    self.explicit_item = null;
                }
                const pattern = try self.parsePostfix();
                self.field_before_block = saved;
                self.key_item = saved_item;
                self.explicit_item = saved_explicit;
                try patterns.append(self.arena, pattern);
                if (self.tok.tag == .lbrace and (pattern.kind == .field or pattern.kind == .variant)) {
                    try field_patterns.append(self.arena, try self.parsePatternFields());
                } else try field_patterns.append(self.arena, null);
                if (self.tok.tag != .pipe) break;
                self.advance();
            }
            if (grouped) _ = try self.expect(.rparen, "`)`");
        }
        var alias: ?ast.ErrorBinding = null;
        if (open_field) |field| {
            if (self.tok.tag != .comma) return self.unsupported(field, "this closed record type pattern");
            self.advance();
            if (self.tok.tag != .dotdot) return self.unsupported(field, "this multi-field record type pattern");
            self.advance();
            if (self.tok.tag == .comma) self.advance();
            if (self.tok.tag != .rbrace) return self.unsupported(field, "this record type pattern");
            self.advance();
            if (self.isIdent("as")) return self.unsupported(field, "an alias on a record type pattern");
        }
        if (self.isIdent("as")) {
            self.advance();
            if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this pattern alias");
            alias = .{ .name = self.text(self.tok.span), .span = self.tok.span };
            self.advance();
        }
        _ = try self.expect(.eq, "`=`");
        const saved = self.field_before_block;
        self.field_before_block = true;
        const subject = try self.parseExpr();
        self.field_before_block = saved;
        const matched = try self.parseBlock();
        const fallback = if (kind == .loop) try self.singleStatementBlock(try self.newStmt(start, .@"break")) else if (try self.consumeElse(matched.span)) |another| blk: {
            break :blk if (another) try self.patternElseIfBlock(kind == .value) else try self.parseBlock();
        } else blk: {
            if (kind == .value) return self.fail("parse.if-expression-else", "if expressions require an `else` branch", self.tok.span, "if expressions require an `else` branch");
            const empty = try self.arena.create(ast.Block);
            empty.* = .{ .span = matched.span, .stmts = &.{} };
            break :blk empty;
        };
        const values = try patterns.toOwnedSlice(self.arena);
        if (values.len > 1) if (field_patterns.items[0]) |first| {
            for (field_patterns.items[1..]) |maybe_fields| {
                const fields = maybe_fields orelse return self.unsupported(start, "alternative error field patterns");
                if (fields.len != first.len) return self.unsupported(start, "alternative error field patterns");
                for (first, fields) |a, b| {
                    if (!std.mem.eql(u8, a.name, b.name) or a.target != .name or b.target != .name) return self.unsupported(start, "alternative error field patterns");
                    if ((a.target.name == null) != (b.target.name == null)) return self.unsupported(start, "alternative error field patterns");
                    if (a.target.name) |name| if (!std.mem.eql(u8, name, b.target.name.?)) return self.unsupported(start, "alternative error field patterns");
                }
            }
        } else for (field_patterns.items[1..]) |fields| {
            if (fields != null) return self.unsupported(start, "alternative error field patterns");
        };
        const arms = try self.arena.alloc(ast.ScalarMatchArm, 2);
        arms[0] = .{ .pattern = if (values.len == 0) null else values[0], .alternatives = if (values.len == 0) &.{} else values[1..], .error_fields = if (values.len == 0) null else field_patterns.items[0], .facet = facet, .alias = alias, .type_pattern = type_pattern, .binding = type_binding, .value = try self.newExpr(matched.span, .{ .block = matched }) };
        arms[0].open_field = open_field;
        arms[1] = .{ .pattern = null, .wildcard = true, .value = try self.newExpr(fallback.span, .{ .block = fallback }) };
        const expression = try self.newExpr(start.join(fallback.span), .{ .scalar_match = .{ .subject = subject, .arms = arms, .pattern_condition = true } });
        return self.newStmt(expression.span, .{ .expr = expression });
    }

    fn parseCondition(self: *Parser) Error!*ast.Expr {
        if (self.isIdent("let")) return self.unsupported(self.tok.span, "this `if let` pattern");
        if (self.tok.tag == .lbracket) {
            var probe = self.lex;
            var first = probe.next();
            if (first.tag == .lbracket) first = probe.next();
            const next = probe.next();
            const shell_word = first.tag == .dollar or (first.tag == .minus and next.tag == .ident and first.span.end == next.span.start);
            if (shell_word) {
                var scan = self.lex;
                var close: ?Span = null;
                var previous_dollar = false;
                var interpolation_depth: usize = 0;
                while (true) {
                    const token = scan.next();
                    if (token.tag == .lbrace) {
                        if (previous_dollar or interpolation_depth > 0) {
                            interpolation_depth += 1;
                        } else break;
                    } else if (token.tag == .rbrace and interpolation_depth > 0) {
                        interpolation_depth -= 1;
                    }
                    if (token.tag == .rbracket) close = token.span;
                    if (token.tag == .newline or token.tag == .semicolon or token.tag == .eof) break;
                    previous_dollar = token.tag == .dollar;
                }
                if (close) |end| {
                    const span = self.tok.span.join(end);
                    try self.diags.add(.{ .code = "parse.foreign-syntax", .message = "`[ ... ]` is shell test syntax; an XSH condition is a Bool expression", .span = span, .label = "write an expression such as `p\"x\".exists()?` or `count < 3`" });
                    while (self.tok.span.start <= end.start) self.advance();
                    if (self.tok.tag != .lbrace) return error.Reported;
                    return self.newExpr(span, .{ .boolean = true });
                }
            }
        }
        const previous = self.field_before_block;
        self.field_before_block = true;
        defer self.field_before_block = previous;
        return self.parseExpr();
    }

    fn parseLoopTransfer(self: *Parser, kind: enum { @"break", @"continue" }) Error!*ast.Stmt {
        const start = self.tok.span;
        const follows = self.operandFollowsOnLine();
        self.advance();
        const value = if (kind == .@"break" and !self.isIdent("when") and !self.isIdent("unless") and follows) try self.parseExpr() else null;
        const transfer = try self.newStmt(if (value) |v| start.join(v.span) else start, if (value) |v| .{ .break_value = v } else if (kind == .@"break") .@"break" else .@"continue");
        const inverted = self.isIdent("unless");
        const guarded = try self.parseStatementModifier(transfer);
        if (kind == .@"break" and (guarded == transfer or ast.literalBool(guarded.kind.@"if".cond) != inverted)) if (self.loop_break) |flag| {
            flag.* = true;
        };
        return guarded;
    }

    fn parseLoopBody(self: *Parser) Error!struct { body: *ast.Block, has_break: bool } {
        var has_break = false;
        const saved = self.loop_break;
        self.loop_break = &has_break;
        defer self.loop_break = saved;
        const body = try self.parseBlock();
        return .{ .body = body, .has_break = has_break };
    }

    fn parseWhile(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        if (self.isIdent("let")) {
            const saved = self.loop_break;
            self.loop_break = null;
            defer self.loop_break = saved;
            const branch = try self.parsePatternBranch(start, .loop);
            return self.newStmt(branch.span, .{ .@"while" = .{
                .cond = try self.newExpr(start, .{ .boolean = true }),
                .body = try self.singleStatementBlock(branch),
                .has_break = true,
            } });
        }
        const cond = try self.parseCondition();
        const body = try self.parseLoopBody();
        return self.newStmt(start.join(body.body.span), .{ .@"while" = .{ .cond = cond, .body = body.body, .has_break = body.has_break } });
    }

    fn parseLoop(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        const cond = try self.newExpr(start, .{ .boolean = true });
        const body = try self.parseLoopBody();
        return self.newStmt(start.join(body.body.span), .{ .@"while" = .{ .cond = cond, .body = body.body, .has_break = body.has_break, .unconditional = true } });
    }

    fn parseFor(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        const first_binding = try self.parseSpannedForBinding();
        const first = first_binding.binding;
        const index: ?struct { name: []const u8, span: Span } = if (self.tok.tag == .comma) switch (first) {
            .name => |name| .{ .name = name, .span = first_binding.span },
            .record => {
                const message = "the index of a `for` loop is a name";
                return self.fail("parse.for-index", message, first_binding.span, "write `for index, item in source`; only the item may be destructured");
            },
        } else null;
        if (index != null) self.advance();
        const item = if (index == null) first_binding else try self.parseSpannedForBinding();
        const binding = item.binding;
        if (!self.isIdent("in")) return self.unsupported(self.tok.span, "this `for` form");
        self.advance();
        var iterable = blk: {
            const previous = self.field_before_block;
            self.field_before_block = true;
            defer self.field_before_block = previous;
            break :blk try self.parseExpr();
        };
        const indexed: ast.ForBinding = if (index) |position| blk: {
            iterable = try self.newExpr(iterable.span, .{ .shape_pipeline = .{ .source = iterable, .stage = iterable.span, .operator = .enumerate } });
            const value_target: @FieldType(ast.BindingField, "target") = switch (binding) {
                .name => |name| .{ .name = if (std.mem.eql(u8, name, "_")) null else name },
                .record => |fields| .{ .record = fields },
            };
            break :blk .{ .record = try self.arena.dupe(ast.BindingField, &.{
                .{ .name = "index", .span = position.span, .target = .{ .name = if (std.mem.eql(u8, position.name, "_")) null else position.name } },
                .{ .name = "value", .span = item.span, .target = value_target },
            }) };
        } else binding;
        const body = (try self.parseLoopBody()).body;
        return self.newStmt(start.join(body.span), .{ .@"for" = .{
            .binding = indexed,
            .indexed = index != null,
            .iterable = iterable,
            .body = body,
        } });
    }

    fn parseForBinding(self: *Parser) Error!ast.ForBinding {
        return (try self.parseSpannedForBinding()).binding;
    }

    fn parseSpannedForBinding(self: *Parser) Error!struct { binding: ast.ForBinding, span: Span } {
        const start = self.tok.span;
        return switch (self.tok.tag) {
            .ident => name: {
                self.advance();
                break :name .{ .binding = .{ .name = self.text(start) }, .span = start };
            },
            .lbrace => record: {
                const fields = try self.parseBindingFields(null);
                break :record .{ .binding = .{ .record = fields.fields }, .span = start.join(fields.close) };
            },
            .lbracket => self.fail("parse.expected-ident", "expected loop binding name", start, "expected loop binding name"),
            else => self.unsupported(self.tok.span, "this `for` binding"),
        };
    }

    fn scopeCommandEnd(token: Token) bool {
        return switch (token.tag) {
            .lbrace, .rbrace, .newline, .semicolon, .eof => true,
            else => false,
        };
    }

    fn scopeCommandWord(lex: *lexer.Lexer, token: *Token) Span {
        const start = token.span.start;
        var end = token.span.end;
        var depth: usize = 0;
        var dollar = false;
        while (true) {
            switch (token.tag) {
                .lparen, .lbracket => depth += 1,
                .lbrace => if (dollar or depth != 0) { depth += 1; },
                .rparen, .rbracket, .rbrace => if (depth != 0) { depth -= 1; },
                else => {},
            }
            dollar = token.tag == .dollar;
            end = token.span.end;
            token.* = lex.next();
            if (token.tag == .eof or token.tag == .newline or token.tag == .semicolon) break;
            if (depth == 0 and (token.span.start != end or (scopeCommandEnd(token.*) and !dollar))) break;
        }
        return .{ .start = start, .end = end };
    }

    fn scopeCommandHasBlock(self: *Parser) bool {
        var lex = self.lex;
        var token = lex.next();
        while (!scopeCommandEnd(token)) _ = scopeCommandWord(&lex, &token);
        return token.tag == .lbrace;
    }

    fn scopeCommandOperand(self: *Parser, raw: []const u8, cwd: bool) error{OutOfMemory}!?[]const u8 {
        if (raw.len == 0) return "\"\"";
        if (std.mem.startsWith(u8, raw, "p\"") or std.mem.startsWith(u8, raw, "fp\"") or std.mem.startsWith(u8, raw, "f\"")) return raw;
        if (raw[0] == '(' and raw[raw.len - 1] == ')') return if (cwd) raw else raw[1 .. raw.len - 1];
        var text_bytes: std.ArrayList(u8) = .empty;
        var display: std.ArrayList(u8) = .empty;
        var single_value: ?[]const u8 = null;
        var interpolation_count: usize = 0;
        var quoted = false;
        var index: usize = 0;
        while (index < raw.len) {
            const byte = raw[index];
            index += 1;
            switch (byte) {
                '"' => quoted = !quoted,
                '\\' => {
                    if (!quoted or index == raw.len) return null;
                    try text_bytes.appendSlice(self.arena, raw[index - 1 .. index + 1]);
                    try display.appendSlice(self.arena, raw[index - 1 .. index + 1]);
                    index += 1;
                },
                '$' => {
                    if (index == raw.len) return null;
                    const start = index;
                    const value = if (raw[index] == '{') value: {
                        const end = std.mem.indexOfScalarPos(u8, raw, index + 1, '}') orelse return null;
                        index = end + 1;
                        break :value raw[start + 1 .. end];
                    } else value: {
                        if (!std.ascii.isAlphabetic(raw[index]) and raw[index] != '_') return null;
                        index += 1;
                        while (index < raw.len) : (index += 1) {
                            const next = raw[index];
                            if (std.ascii.isAlphanumeric(next) or next == '_') continue;
                            if (next == '.' and index + 1 < raw.len and (std.ascii.isAlphabetic(raw[index + 1]) or raw[index + 1] == '_')) continue;
                            break;
                        }
                        break :value raw[start..index];
                    };
                    interpolation_count += 1;
                    single_value = value;
                    try display.append(self.arena, '{');
                    try display.appendSlice(self.arena, value);
                    try display.append(self.arena, '}');
                },
                else => {
                    if (!quoted and std.mem.indexOfScalar(u8, "*?[]~'()<>|&;`", byte) != null) return null;
                    try text_bytes.append(self.arena, byte);
                    try display.append(self.arena, byte);
                    if (byte == '{' or byte == '}') try display.append(self.arena, byte);
                },
            }
        }
        if (quoted) return null;
        if (interpolation_count != 0) {
            if (interpolation_count == 1 and text_bytes.items.len == 0) return single_value;
            const replacement = try self.diags.fmt("{s}\"{s}\"", .{ if (cwd) "fp" else "f", display.items });
            return replacement;
        }
        if (cwd) {
            var segments = std.mem.splitScalar(u8, raw, '.');
            while (segments.next()) |segment| {
                if (!isIdentText(segment)) break;
            } else return raw;
        }
        const replacement = try self.diags.fmt("{s}\"{s}\"", .{ if (cwd) "p" else "", text_bytes.items });
        return replacement;
    }

    fn removedScopeCommand(self: *Parser, kind: ast.ContextScope) Error {
        const cwd = kind == .cwd;
        const start = self.tok.span;
        var lex = self.lex;
        var token = lex.next();
        var head = start;
        var note: ?[]const u8 = null;
        var replacement: ?[]const u8 = null;
        if (cwd) {
            if (!scopeCommandEnd(token)) {
                const first = scopeCommandWord(&lex, &token);
                head = start.join(first);
                if (scopeCommandEnd(token)) {
                    replacement = try self.scopeCommandOperand(self.text(first), true);
                } else {
                    note = "`cd` takes one path";
                    while (!scopeCommandEnd(token)) head = start.join(scopeCommandWord(&lex, &token));
                }
            }
        } else {
            var fields: std.ArrayList(u8) = .empty;
            var rewritable = true;
            while (!scopeCommandEnd(token)) {
                const span = scopeCommandWord(&lex, &token);
                const word = self.text(span);
                const equal = std.mem.indexOfScalar(u8, word, '=') orelse {
                    note = "only NAME=value assignments may stand before the block";
                    break;
                };
                const name = word[0..equal];
                if (!isIdentText(name)) {
                    note = "only NAME=value assignments may stand before the block";
                    break;
                }
                head = start.join(span);
                if (try self.scopeCommandOperand(word[equal + 1 ..], false)) |value| {
                    if (fields.items.len != 0) try fields.appendSlice(self.arena, ", ");
                    try fields.appendSlice(self.arena, try self.diags.fmt("{s}: {s}", .{ name, value }));
                } else rewritable = false;
            }
            if (rewritable and fields.items.len != 0 and note == null) replacement = try self.diags.fmt("{{{s}}}", .{fields.items});
        }
        const name = if (cwd) "cd" else "env";
        const operand = if (cwd) "path" else "overlay";
        const syntax = if (cwd) "cd (PATH) { ... }" else "env (OVERLAY) { ... }";
        const written = if (replacement) |value| try self.diags.fmt("{s} ({s}) {{ ... }}", .{ name, value }) else syntax;
        if (token.tag != .lbrace and note == null) note = try self.diags.fmt(
            "a script never changes its own working directory or environment; `{s}` scopes only its block",
            .{name},
        );
        const labels = try self.arena.alloc(diag.Secondary, 1);
        labels[0] = .{ .span = start, .label = try self.diags.fmt("this `{s}`", .{name}) };
        try self.diags.add(.{
            .code = "parse.scope-command",
            .message = try self.diags.fmt("`{s}` takes its {s} in parentheses: write `{s}`", .{ name, operand, written }),
            .span = head,
            .label = try self.diags.fmt("write `{s}`", .{syntax}),
            .secondary = labels,
            .note = note,
            .help = if (replacement) |value| try self.diags.fmt("{s} -> ({s})", .{
                if (cwd) "write the path as an expression" else "write the overlay as a record", value,
            }) else null,
        });
        return error.Reported;
    }

    fn startsLegacyEnvScope(self: *const Parser) bool {
        var probe = self.lex;
        if (probe.next().tag != .lbrace) return false;
        return nextBraceToken(&probe).tag == .ident and probe.next().tag == .eq;
    }

    fn parseLegacyEnvScope(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        const open = self.tok.span;
        try self.enter(open);
        defer self.leave();
        self.advance();
        self.skipNewlines();
        var fields: std.ArrayList(ast.RecordField) = .empty;
        var help: std.ArrayList([]const u8) = .empty;
        var header_edits: std.ArrayList(diag.SourceEdit) = .empty;
        try header_edits.append(self.arena, .{ .span = start, .replacement = "env (" });
        while (self.tok.tag != .rbrace and self.tok.tag != .eof) {
            const name = try self.expect(.ident, "environment name");
            const eq = try self.expect(.eq, "`=` in env assignment");
            try header_edits.append(self.arena, .{ .span = eq.span, .replacement = ":" });
            const value = try self.parseExpr();
            try fields.append(self.arena, .{ .name = self.text(name.span), .name_span = name.span, .value = value, .span = name.span.join(value.span) });
            try help.appendSlice(self.arena, &.{ "use a record field -> :", "separate overlay fields -> ," });
            if (self.tok.tag == .semicolon) {
                try header_edits.append(self.arena, .{ .span = self.tok.span, .replacement = "," });
            } else {
                try header_edits.append(self.arena, .{ .span = .{ .start = value.span.end, .end = value.span.end }, .replacement = "," });
            }
            try self.expectTerminator(value.span, true);
            while (self.tok.tag == .newline or self.tok.tag == .semicolon) self.advance();
        }
        const close = try self.expect(.rbrace, "`}` after env assignments");
        try header_edits.append(self.arena, .{ .span = close.span, .replacement = "})" });
        try help.append(self.arena, "close explicit overlay -> })");
        var replacement: std.ArrayList(u8) = .empty;
        var cursor: usize = start.start;
        for (header_edits.items) |edit| {
            if (edit.span.start < cursor or edit.span.end > close.span.end) continue;
            try replacement.appendSlice(self.arena, self.source.text[cursor..edit.span.start]);
            try replacement.appendSlice(self.arena, edit.replacement);
            cursor = edit.span.end;
        }
        try replacement.appendSlice(self.arena, self.source.text[cursor..close.span.end]);
        try self.diags.add(.{
            .code = "parse.env-scope-migration",
            .message = "expression environment assignments require an explicit overlay",
            .span = start,
            .label = "use `env ({NAME: value}) { body }`",
            .help = "open explicit overlay -> env (",
            .additional_help = try help.toOwnedSlice(self.arena),
            .migration_edit = .{ .span = start.join(close.span), .replacement = try self.arena.dupe(u8, replacement.items) },
        });
        self.skipNewlines();
        const overlay = try self.newExpr(open.join(close.span), .{ .record = try fields.toOwnedSlice(self.arena) });
        const body = try self.parseBlock();
        const propagated = self.tok.tag == .question;
        const end = if (propagated) self.tok.span else body.span;
        if (propagated) self.advance();
        return self.newStmt(start.join(end), .{ .env_scope = .{ .overlay = overlay, .body = body, .propagated = propagated, .kind = .env } });
    }

    fn parseEnvScope(self: *Parser, kind: ast.ContextScope) Error!*ast.Stmt {
        const scope = try self.parseEnvScopeBody(kind);
        switch (self.tok.tag) {
            .newline, .semicolon, .rbrace, .eof => {},
            else => return self.unsupported(self.tok.span, switch (kind) {
                .env => "an `env` scope used as a value",
                .cwd => "a `cd` scope used as a value",
                .tempdir => "a `tempdir` scope used as a value",
            }),
        }
        return scope;
    }

    fn parseEnvScopeBody(self: *Parser, kind: ast.ContextScope) Error!*ast.Stmt {
        if (kind == .tempdir) return self.parseTempdirScopeBody();
        const start = self.tok.span;
        self.advance();
        const overlay = try self.parseExpr();
        if (overlay.kind != .paren or self.tok.tag != .lbrace) return self.unsupported(start, if (kind == .env) "this `env` form" else "this `cd` form");
        const body = try self.parseBlock();
        var end = body.span;
        const propagated = self.tok.tag == .question;
        if (propagated) {
            end = self.tok.span;
            self.advance();
        }
        return self.newStmt(start.join(end), .{ .env_scope = .{ .overlay = overlay, .body = body, .propagated = propagated, .kind = kind } });
    }

    fn parseTempdirScopeBody(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        const name = self.text(self.tok.span);
        self.advance();
        const at: ?*ast.Expr = if (self.isIdent("at")) blk: {
            self.advance();
            const previous = self.field_before_block;
            self.field_before_block = true;
            defer self.field_before_block = previous;
            break :blk try self.parseExpr();
        } else null;
        if (self.tok.tag != .lbrace) return self.unsupported(start, "this `tempdir` form");
        var header: ?Span = null;
        var probe = self.lex;
        var next = probe.next();
        while (next.tag == .newline or next.tag == .semicolon) next = probe.next();
        if (next.tag == .pipe) {
            var close = probe.next();
            while (close.tag != .pipe and close.tag != .eof and close.tag != .rbrace) close = probe.next();
            if (close.tag == .pipe) header = next.span.join(close.span);
        }
        const body = try self.parseBlock();
        if (header) |span| if (body.parameters.len != 0) {
            const message = "this block's parameter is the name before it";
            try self.diags.add(.{ .code = "parse.block-params", .message = message, .span = span, .label = message });
            body.parameters = &.{};
        };
        var end = body.span;
        const propagated = self.tok.tag == .question;
        if (propagated) {
            end = self.tok.span;
            self.advance();
        }
        return self.newStmt(start.join(end), .{ .env_scope = .{ .overlay = at, .body = body, .propagated = propagated, .kind = .tempdir, .name = name } });
    }

    fn parseWith(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        var bindings: std.ArrayList(ast.ResourceBinding) = .empty;
        while (true) {
            while (self.tok.tag == .newline) self.advance();
            if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this `with` binding");
            const name_span = self.tok.span;
            self.advance();
            if (self.tok.tag != .eq) return self.unsupported(self.tok.span, "this `with` form");
            self.advance();
            const value = try self.parseExpr();
            try bindings.append(self.arena, .{ .name = self.text(name_span), .name_span = name_span, .value = value });
            if (self.tok.tag != .comma) break;
            self.advance();
        }
        while (self.tok.tag == .newline) self.advance();
        const body = try self.parseBlock();
        if (self.isIdent("else")) return self.unsupported(self.tok.span, "`with` with `else`");
        return self.newStmt(start.join(body.span), .{ .@"with" = .{
            .bindings = try bindings.toOwnedSlice(self.arena),
            .body = body,
        } });
    }

    fn parseReturn(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        switch (self.tok.tag) {
            .newline, .semicolon, .rbrace, .eof => return self.newStmt(start, .{ .@"return" = null }),
            .comma => if (self.endsMatchArmBody()) return self.newStmt(start, .{ .@"return" = null }),
            else => {},
        }
        const value = if (self.isIdent("when") or self.isIdent("unless")) null else try self.parseExpr();
        const returned = try self.newStmt(if (value) |v| start.join(v.span) else start, .{ .@"return" = value });
        return self.parseStatementModifier(returned);
    }

    fn parseStatementModifier(self: *Parser, statement: *ast.Stmt) Error!*ast.Stmt {
        const inverted = self.isIdent("unless");
        // Bare return and break read a leading if as their value expression.
        const if_guard = self.isIdent("if") and switch (statement.kind) {
            .@"return" => |value| value != null,
            .break_value, .@"continue", .exit, .@"fail" => true,
            else => false,
        };
        if (!self.isIdent("when") and !inverted and !if_guard) return statement;
        self.advance();
        const cond = try self.parseCondition();
        switch (self.tok.tag) {
            .newline, .semicolon, .eof, .rbrace, .comma => {},
            else => return self.fail("parse.expected-terminator", "expected statement terminator", self.tok.span, "expected statement terminator"),
        }
        const span = statement.span.join(cond.span);
        statement.spelling = .postfix_guard;
        if (statement.kind == .expr and statement.kind.expr.kind == .name) {
            statement.command_head = statement.kind.expr.span;
            statement.span = span;
        }
        const body = try self.singleStatementBlock(statement);
        if (inverted) {
            const empty = try self.arena.create(ast.Block);
            empty.* = .{ .span = statement.span, .stmts = &.{} };
            return self.newStmt(span, .{ .@"if" = .{ .cond = cond, .then = empty, .otherwise = .{ .block = body } } });
        }
        return self.newStmt(span, .{ .@"if" = .{ .cond = cond, .then = body, .otherwise = null } });
    }

    fn parseAssert(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        const cond = try self.parseExpr();
        var end = cond.span;
        var message: ?*ast.Expr = null;
        if (self.tok.tag == .comma) {
            self.advance();
            const m = try self.parseExpr();
            end = m.span;
            message = m;
        }
        if (self.tok.tag == .semicolon) end = self.tok.span;
        return self.newStmt(start.join(end), .{ .assert = .{ .cond = cond, .message = message } });
    }

    fn parseGuard(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        if (self.isIdent("let")) return self.parsePatternBranch(start, .guard);
        const cond = try self.parseCondition();
        if (!self.isIdent("else")) return self.unsupported(self.tok.span, "this `guard` form");
        self.advance();
        if (self.isIdent("fail") and self.operandFollowsOnLine()) {
            const fail_start = self.tok.span;
            self.advance();
            const failure = try self.parseExpr();
            const fail_span = fail_start.join(failure.span);
            const span = switch (self.tok.tag) {
                .newline, .semicolon => start.join(self.tok.span),
                else => start.join(fail_span),
            };
            try self.diags.add(.{
                .code = "parse.guard-else-fail",
                .message = "`guard CONDITION else fail FAILURE` was removed",
                .span = span,
                .label = "put the `fail` in braces",
                .note = try self.diags.fmt("write `guard {s} else {{ {s} }}`", .{ self.text(cond.span), self.text(fail_span) }),
            });
            const fail_stmt = try self.newStmt(fail_span, .{ .@"fail" = failure });
            return self.newStmt(span, .{ .guard = .{ .cond = cond, .otherwise = try self.singleStatementBlock(fail_stmt) } });
        }
        const otherwise = try self.parseBlock();
        return self.newStmt(start.join(otherwise.span), .{ .guard = .{ .cond = cond, .otherwise = otherwise } });
    }

    fn startsRepeatStatement(self: *Parser) bool {
        var probe = self.lex;
        var token = probe.next();
        if (token.span.start == self.tok.span.end) return false;
        var depth: usize = 0;
        var previous: ?Tag = null;
        while (true) {
            switch (token.tag) {
                .newline, .eof => return false,
                .semicolon => if (depth == 0) return false,
                .lparen, .lbracket, .lbrace => depth += 1,
                .rparen, .rbracket, .rbrace => if (depth == 0) return false else {
                    depth -= 1;
                },
                .ident => if (depth == 0 and previous != null and previous != .dot and
                    std.mem.eql(u8, self.text(token.span), "times"))
                {
                    var after = probe;
                    if (after.next().tag == .lbrace) return true;
                },
                else => {},
            }
            previous = token.tag;
            token = probe.next();
        }
    }

    fn stripRepeatCountParens(written: []const u8) []const u8 {
        const whitespace = " \t\r\n\x0b\x0c";
        if (written.len < 2 or written[0] != '(' or written[written.len - 1] != ')') return written;
        const inner = written[1 .. written.len - 1];
        // Match the reference migration note's byte-level balancing even
        // inside string tokens; never use this for syntax recognition.
        var depth: usize = 0;
        for (inner) |byte| switch (byte) {
            '(' => depth += 1,
            ')' => {
                if (depth == 0) return written;
                depth -= 1;
            },
            else => {},
        };
        return if (depth == 0) std.mem.trim(u8, inner, whitespace) else written;
    }

    fn parseRepeat(self: *Parser) Error!*ast.Stmt {
        const start = self.tok.span;
        self.advance();
        const count = blk: {
            const previous = self.field_before_block;
            self.field_before_block = true;
            defer self.field_before_block = previous;
            break :blk try self.parseExpr();
        };
        if (!self.isIdent("times")) {
            return self.fail("parse.expected-keyword", "expected `times` after the repeat count", self.tok.span, "expected `times`");
        }
        const times = self.tok.span;
        self.advance();
        const span = start.join(times);
        const line_index = self.source.lineIndex(start.start);
        const line_start = self.source.line_starts[line_index];
        const before = self.source.text[line_start..start.start];
        // A raw multiline string can be one lexer token in the count.
        // Use the line containing `times`, not the opening physical line.
        const tail = self.source.text[times.end..self.lex.limit];
        const after = tail[0 .. std.mem.indexOfScalar(u8, tail, '\n') orelse tail.len];
        const written = std.mem.trim(u8, self.source.text[start.end..times.start], " \t\r\n\x0b\x0c");
        const rewritten = try self.diags.fmt("{s}for _ in range({s}){s}", .{ before, stripRepeatCountParens(written), after });
        const note = try self.diags.fmt("write `{s}`", .{std.mem.trim(u8, rewritten, " \t\r\n\x0b\x0c")});
        try self.diags.add(.{
            .code = "parse.repeat-statement",
            .message = "`repeat N times` is written `for _ in range(N)`",
            .span = span,
            .label = "write `for _ in range(N)`",
            .note = note,
        });

        // Parse through the rejected construct to keep subsequent diagnostics
        // independent. The recorded parse error still prevents execution.
        // The recovery tree is the ordinary range loop, not a repeat feature.
        const body = (try self.parseLoopBody()).body;
        const args = try self.arena.dupe(*ast.Expr, &.{count});
        const iterable = try self.newExpr(span, .{ .call = .{
            .callee = "range",
            .callee_span = start,
            .args = args,
        } });
        return self.newStmt(start.join(body.span), .{ .@"for" = .{
            .binding = .{ .name = "_" },
            .iterable = iterable,
            .body = body,
        } });
    }

    // Commands -------------------------------------------------------------

    fn removedRunQualifier(self: *Parser, at: u32) Error!?u32 {
        const source_bytes = self.source.text[0..self.lex.limit];
        const qualifier = ".builtin";
        if (!std.mem.startsWith(u8, source_bytes[at..], qualifier)) return null;
        const end = at + @as(u32, qualifier.len);
        if (end < source_bytes.len and source_bytes[end] != '.' and !isWordEnd(source_bytes[end])) return null;
        const span: Span = .{ .start = at, .end = end };
        try self.diags.add(.{
            .code = "parse.compatibility-vocabulary",
            .message = "`run.builtin` was removed; use the corresponding `run` form",
            .span = span,
            .label = "redundant run qualifier",
            .help = "remove the qualifier",
            .migration_edit = .{ .span = span, .replacement = "" },
        });
        return end;
    }

    fn rejectUnknownRunForm(self: *Parser, at: u32) Error!void {
        const text_all = self.source.text[0..self.lex.limit];
        const start = (try self.removedRunQualifier(at)) orelse at;
        if (start >= text_all.len or text_all[start] != '.') return;
        const name = self.commandTokenAt(start + 1);
        if (name.tag != .ident or eqlAny(self.text(name.span), &.{ "status", "text", "bytes", "capture", "stream" })) return;
        const message = "unknown run form";
        return self.fail("parse.unknown-run-form", message, name.span, message);
    }

    fn parseRunForm(self: *Parser, at: u32) Error!?RunValueForm {
        return runValueForm(self.source.text[0..self.lex.limit], (try self.removedRunQualifier(at)) orelse at);
    }

    fn parseCommand(self: *Parser, kind: ast.CommandKind) Error!*ast.Stmt {
        const head = self.tok.span;
        // Commands are scanned as text, within the file being parsed.
        const text_all = self.source.text[0..self.lex.limit];
        var start = head.end;
        if (kind == .run) {
            start = (try self.removedRunQualifier(start)) orelse start;
            if (start < text_all.len and text_all[start] == '.') {
                const form = runValueForm(text_all, start) orelse {
                    try self.rejectUnknownRunForm(start);
                    return self.unsupported(head, "`run` forms");
                };
                const expression = try self.parseRunValue(head, form);
                return self.newStmt(expression.span, .{ .expr = expression });
            }
        }
        const scanned = try self.scanCommand(kind, head, start, .statement);
        if (kind == .run and self.tok.tag == .pipe) {
            const pipe = self.tok.span;
            const pipeline = try self.parseRunTail(scanned, .pipeline_statement);
            const last = pipeline.tail.len - 1;
            if (scanned.command.redirects.len != 0) return self.unsupported(pipe, "redirections before the final pipeline segment");
            for (pipeline.tail[0..last]) |stage| {
                if (stage.redirects.len != 0) return self.unsupported(pipe, "redirections before the final pipeline segment");
            }
            const redirects = pipeline.tail[last].redirects;
            for (redirects) |redirect| if (redirect.stream == .stdin) {
                const span = head.join(redirect.span);
                const message = "stdin redirection is only valid on the first byte pipeline segment";
                try self.diags.add(.{ .code = "check.pipeline-stdin", .message = message, .span = span, .label = message });
                return error.Reported;
            };
            if (redirects.len > 1 or (redirects.len == 1 and redirects[0].stream != .stdout)) return self.unsupported(pipe, "these statement pipeline redirections");
            var span = head.join(pipeline.end);
            var command = scanned.command;
            if (self.tok.tag == .question) {
                command.try_operand = span;
                span = span.join(self.tok.span);
                self.advance();
            }
            const expression = try self.newExpr(span, .{ .run_capture = .{
                .form = .bytes,
                .command = command,
                .tail = pipeline.tail,
                .pipeline_statement = true,
            } });
            return self.newStmt(span, .{ .expr = expression });
        }
        const command = try self.newStmt(head.join(scanned.end), .{ .command = scanned.command });
        if (self.tok.tag == .question) {
            command.kind.command.try_operand = command.span;
            command.span = command.span.join(self.tok.span);
            self.advance();
        }
        if (kind == .print or kind == .eprint) return self.parseStatementModifier(command);
        return command;
    }

    fn parseSpawn(self: *Parser, head: Span) Error!*ast.Expr {
        self.advance();
        if (self.isIdent("run")) return self.parseSpawnRun(head);
        const plan = if (self.tok.tag == .minus or self.tok.tag == .bang) try self.parseUnary(.all) else try self.parsePostfixOn(try self.parsePrimary(), .before_try);
        return self.newExpr(head.join(plan.span), .{ .spawn = .{ .plan = plan } });
    }

    fn parseSpawnRun(self: *Parser, head: Span) Error!*ast.Expr {
        var segments: std.ArrayList(ast.Spawn.RunSegment) = .empty;
        while (true) {
            const run_head = self.tok.span;
            const form = (try self.parseRunForm(run_head.end)) orelse {
                try self.rejectUnknownRunForm(run_head.end);
                return self.unsupported(run_head, "`run` forms");
            };
            const scanned = try self.scanCommand(.run, run_head, form.end, .spawn);
            try segments.append(self.arena, .{
                .command = scanned.command,
                .span = run_head.join(scanned.end),
                .kind = if (form.kind == .capture and form.kind.capture == .status) .plain_or_status else .other,
            });
            if (self.tok.tag != .pipe) break;
            self.advance();
            if (!self.isIdent("run")) {
                const message = "byte pipeline segments must start with `run`";
                return self.fail("parse.pipeline-run", message, self.tok.span, message);
            }
        }
        const span = head.join(segments.items[segments.items.len - 1].span);
        return self.newExpr(span, .{ .spawn = .{ .run = try segments.toOwnedSlice(self.arena) } });
    }

    fn parseRunValue(self: *Parser, head: Span, form: RunValueForm) Error!*ast.Expr {
        const outer = self.run_capture_head;
        const outer_stream = self.run_stream_form;
        self.run_capture_head = head;
        self.run_stream_form = form.kind == .stream;
        defer {
            self.run_capture_head = outer;
            self.run_stream_form = outer_stream;
        }
        const mode: CommandScan = if (form.kind == .capture) .byte_pipeline else .ordinary;
        const scanned = try self.scanCommand(.run, head, form.end, mode);
        const pipeline = try self.parseRunTail(scanned, mode);
        const last = pipeline.end;
        const end = if (self.bracket_depth > 0 and self.tok.tag == .question and self.tok.span.start == last.end) self.tok.span else last;
        return self.newExpr(head.join(end), switch (form.kind) {
            .capture => |capture| .{ .run_capture = .{ .form = capture, .command = scanned.command, .tail = pipeline.tail } },
            .stream => |stream| blk: {
                var command = scanned.command;
                command.stream_bytes = stream == .bytes;
                break :blk .{ .run_stream = command };
            },
        });
    }

    const RunTail = struct { tail: []const ast.Command, end: Span };

    fn parseRunTail(self: *Parser, scanned: ScannedCommand, mode: CommandScan) Error!RunTail {
        var tail: std.ArrayList(ast.Command) = .empty;
        var last = scanned.end;
        if (mode == .byte_pipeline or mode == .pipeline_statement) while (self.tok.tag == .pipe) {
            if (scanned.command.duplication) |dup| return self.unsupported(dup.span, "descriptor duplication in a pipeline");
            self.advance();
            if (!self.isIdent("run")) {
                const message = "byte pipeline segments must start with `run`";
                return self.fail("parse.pipeline-run", message, self.tok.span, message);
            }
            const next = self.tok.span;
            if (try self.parseRunForm(next.end)) |next_form| {
                if (next_form.end != next.end) {
                    if (mode == .pipeline_statement) return self.unsupported(next, "a qualified run after a plain pipeline head");
                    const right = try self.scanCommand(.run, next, next_form.end, mode);
                    const message = "only the first byte pipeline segment may choose a capture form";
                    return self.fail("check.pipeline-capture", message, self.run_capture_head.?.join(right.end), message);
                }
            }
            const segment = try self.scanCommand(.run, next, next.end, mode);
            if (segment.command.duplication) |dup| return self.unsupported(dup.span, "descriptor duplication in a pipeline");
            try tail.append(self.arena, segment.command);
            last = segment.end;
        };
        return .{ .tail = try tail.toOwnedSlice(self.arena), .end = last };
    }

    fn parseCapturedRun(self: *Parser, keyword: Span, head: Span, form: RunValueForm) Error!*ast.Expr {
        self.advance();
        const text_all = self.source.text[0..self.lex.limit];
        var run = try self.parseRunValue(head, form);
        var after = run.span.end;
        while (after < text_all.len and (text_all[after] == ' ' or text_all[after] == '\t')) after += 1;
        const stream_question = run.kind == .run_stream and after < text_all.len and text_all[after] == '?';
        if (stream_question or self.tok.tag == .question) {
            const at: Span = if (stream_question) .{ .start = after, .end = after + 1 } else self.tok.span;
            const message = "`try` keeps the run form's failure as a value, and `?` would propagate it; write one of them";
            return self.fail("parse.expected-token", message, at, message);
        }
        if (run.kind == .run_capture) run.kind.run_capture.captured = true;
        const stmt = try self.newStmt(run.span, .{ .expr = run });
        return self.newExpr(keyword.join(run.span), .{ .recovery = try self.singleStatementBlock(stmt) });
    }

    const ScannedCommand = struct { command: ast.Command, end: Span };
    const CommandScan = enum { ordinary, statement, spawn, byte_pipeline, pipeline_statement };

    fn scanCommand(self: *Parser, kind: ast.CommandKind, head: Span, start: u32, mode: CommandScan) Error!ScannedCommand {
        const outer_spawn = self.spawn_command;
        self.spawn_command = mode == .spawn;
        defer self.spawn_command = outer_spawn;
        const text_all = self.source.text[0..self.lex.limit];
        var words: std.ArrayList(ast.Word) = .empty;
        var pos = start;
        var end = head;
        var flush = false;
        var timeout: ?*ast.Expr = null;
        var accept: ?*ast.Expr = null;
        var cpumax: ?*ast.Expr = null;
        var overlays: std.ArrayList(ast.Overlay) = .empty;
        var redirects: std.ArrayList(ast.Redirect) = .empty;
        var duplication: ?ast.Duplication = null;
        var grouped = false;
        var closed = false;
        while (true) {
            while (pos < text_all.len and (text_all[pos] == ' ' or text_all[pos] == '\t')) pos += 1;
            if (pos >= text_all.len) break;
            const c = text_all[pos];
            if (c == ';' or c == '}' or (c == ',' and pos == end.end and self.endsMatchArmBody())) break;
            if (c == '{' and !grouped) break;
            if (c == '\n' or (c == '\r' and pos + 1 < text_all.len and text_all[pos + 1] == '\n')) {
                if (!grouped) break;
                pos += if (c == '\r') @as(u32, 2) else 1;
                continue;
            }
            if (grouped and c == ')') {
                end = .{ .start = pos, .end = pos + 1 };
                pos += 1;
                closed = true;
                break;
            }
            // The same `?` ends a word in `parseWord`, which would else give an empty one here again and again.
            if (self.run_stream_form and c == '?' and endsRunExpression(text_all, pos + 1)) {
                pos += 1;
                break;
            }
            if (self.run_stream_form and c == '|') {
                const pipe = self.commandTokenAt(pos);
                if (pipe.tag == .pipe_gt) break;
                const next = self.commandTokenAt(pipe.span.end);
                if (pipe.tag == .pipe and next.tag == .ident and std.mem.eql(u8, self.text(next.span), "run")) {
                    self.run_stream_form = false;
                    defer self.run_stream_form = true;
                    const right = try self.scanCommand(.run, next.span, next.span.end, .ordinary);
                    const message = "byte pipelines cannot use `run.stream`";
                    return self.fail("check.pipeline-capture", message, head.join(right.end), message);
                }
                return self.unsupported(pipe.span, "redirections and pipelines");
            }
            if (mode == .spawn and (c == '|' or propagates(text_all, pos))) break;
            if (mode == .byte_pipeline and !grouped and c == '|' and self.commandTokenAt(pos).tag == .pipe_gt) break;
            if (mode != .ordinary and c == '|') {
                if (grouped or kind != .run or self.commandTokenAt(pos).tag != .pipe) return self.unsupported(.{ .start = pos, .end = pos + 1 }, "redirections and pipelines");
                break;
            }
            if ((mode == .statement or mode == .pipeline_statement) and !grouped and statementQuestion(text_all, pos)) break;
            if (kind == .run and c == ')' and self.parenthesized_expr_depth > 0) break;
            if (self.run_capture_head != null and !self.run_stream_form and propagates(text_all, pos)) break;
            if (c == '#') {
                while (pos < text_all.len and text_all[pos] != '\n') pos += 1;
                if (grouped) {
                    const message = "expected command argument";
                    const line_end: Span = .{ .start = pos, .end = pos };
                    try self.diags.add(.{ .code = "parse.expected-command-arg", .message = message, .span = line_end, .label = message });
                }
                break;
            }
            if (c == '\\') {
                if (validContinuationEnd(text_all, pos)) |after| {
                    var next = after;
                    while (true) {
                        while (next < text_all.len and (text_all[next] == ' ' or text_all[next] == '\t' or text_all[next] == '\r')) next += 1;
                        if (next >= text_all.len) break;
                        next = validContinuationEnd(text_all, next) orelse break;
                    }
                    if (next < text_all.len and text_all[next] != '\n' and text_all[next] != '#' and text_all[next] != '}' and text_all[next] != ';') {
                        for (self.continuations) |*span| if (span.start == pos) {
                            span.end = span.start;
                            break;
                        };
                    }
                    pos = after;
                    continue;
                }
                try self.reportCommandBackslash(pos);
                pos += 1;
                continue;
            }
            if (c == '\r') {
                pos = try self.reportUnexpectedCharacter(pos, "not valid in source");
                continue;
            }
            if (kind == .run and !grouped and words.items.len == 0 and overlays.items.len == 0 and std.mem.startsWith(u8, text_all[pos..], "--")) option: {
                const name = self.commandTokenAt(pos + 2);
                const expected = "expected run option name after `--`";
                if (name.tag != .ident or (name.span.end < text_all.len and text_all[name.span.end] == '-')) {
                    var span = name.span;
                    if (name.tag == .ident) {
                        while (span.end < text_all.len and (std.ascii.isAlphanumeric(text_all[span.end]) or text_all[span.end] == '_' or text_all[span.end] == '-')) span.end += 1;
                    }
                    try self.diags.add(.{ .code = "parse.expected-ident", .message = expected, .span = span, .label = expected });
                    break :option;
                }
                const word = self.text(name.span);
                if (isKeyword(word)) {
                    try self.reportReservedName(name.span, expected);
                    break :option;
                }
                const option_kind = std.meta.stringToEnum(RunOption, word) orelse break :option;
                const slot = switch (option_kind) {
                    .timeout => &timeout,
                    .accept => &accept,
                    .cpumax => &cpumax,
                };
                var after_name = name.span.end;
                while (after_name < text_all.len and (text_all[after_name] == ' ' or text_all[after_name] == '\t')) after_name += 1;
                const equals = self.commandTokenAt(validContinuationEnd(text_all, after_name) orelse name.span.end);
                var previous = name.span;
                var value_at = equals.span.start;
                if (equals.tag == .eq) {
                    previous = equals.span;
                    value_at = equals.span.end;
                } else {
                    const message = try self.diags.fmt("expected `=` after `--{s}`", .{word});
                    try self.diags.add(.{ .code = "parse.expected-token", .message = message, .span = equals.span, .label = message });
                    if (value_at + 1 < text_all.len and text_all[value_at] == '-' and text_all[value_at + 1] == '-') return error.Reported;
                }
                const duplicate = slot.* != null;
                if (duplicate) {
                    const message = try self.diags.fmt("duplicate `--{s}` option", .{word});
                    try self.diags.add(.{ .code = "parse.run-option", .message = message, .span = previous, .label = message });
                }
                while (value_at < text_all.len and (text_all[value_at] == ' ' or text_all[value_at] == '\t')) value_at += 1;
                const option: Span = .{ .start = pos, .end = value_at };
                const what = switch (option_kind) {
                    .timeout => "this `--timeout` value",
                    .accept => "this `--accept` value",
                    .cpumax => "this `--cpumax` value",
                };
                const plain_accept = option_kind == .accept and (mode == .ordinary or mode == .statement) and self.run_capture_head == null;
                if (value_at < text_all.len and text_all[value_at] == '\\' and continuationEnd(text_all, value_at) != null) {
                    try self.reportCommandBackslash(value_at);
                    return error.Reported;
                }
                const missing_value = value_at >= text_all.len or isWordEnd(text_all[value_at]);
                if (plain_accept and missing_value) {
                    const at_value = self.commandTokenAt(value_at);
                    try self.diags.add(.{ .code = "parse.expected-expression", .message = "expected expression", .span = at_value.span, .label = "expected expression" });
                    if (words.items.len == 0) return self.fail("parse.expected-command-arg", "expected command argument", at_value.span, "expected command argument");
                    return error.Reported;
                }
                const named = !missing_value and value_at + 1 < text_all.len and (std.ascii.isAlphabetic(text_all[value_at + 1]) or text_all[value_at + 1] == '_');
                if (missing_value or (text_all[value_at] == '$' and !plain_accept and !named) or
                    (mode != .spawn and option_kind != .accept and text_all[value_at] == '('))
                {
                    return self.unsupported(option, what);
                }
                var limit: u32 = @intCast(text_all.len);
                if (mode == .spawn or (self.run_capture_head != null and !self.run_stream_form)) {
                    var q = value_at + 1;
                    while (q < text_all.len and text_all[q] != '\n') : (q += 1) {
                        if (text_all[q] == '?' and (text_all[q - 1] == ' ' or text_all[q - 1] == '\t') and (q + 1 >= text_all.len or isWordEnd(text_all[q + 1]))) {
                            limit = q;
                            break;
                        }
                    }
                }
                const outer_option = self.run_option_value;
                self.run_option_value = true;
                const parsed = self.parseEmbedded(value_at, limit, if (mode == .spawn) .unary_prefix else .prefix);
                self.run_option_value = outer_option;
                const value = try parsed;
                if (value.span.end < text_all.len and !isWordEnd(text_all[value.span.end]) and
                    !(option_kind == .timeout and text_all[value.span.end] == '-'))
                {
                    return self.unsupported(option.join(value.span), what);
                }
                if (!duplicate) slot.* = value;
                pos = value.span.end;
                end = value.span;
                continue;
            }
            if (kind == .run and words.items.len != 0 and (c == '<' or c == '>') and pos + 1 < text_all.len and text_all[pos + 1] == '&') {
                const at: Span = .{ .start = pos, .end = pos + 2 };
                if (mode == .spawn or self.run_stream_form or duplication != null or redirects.items.len != 0)
                    return self.unsupported(at, "combined descriptor redirections");
                pos = at.end;
                while (pos < text_all.len and (text_all[pos] == ' ' or text_all[pos] == '\t')) pos += 1;
                if (pos == text_all.len or !std.ascii.isDigit(text_all[pos])) return self.unsupported(at, "this descriptor source");
                const fd = text_all[pos];
                pos += 1;
                if (pos < text_all.len and !isWordEnd(text_all[pos]) and text_all[pos] != ')' and text_all[pos] != '|')
                    return self.unsupported(at, "this descriptor source");
                end = .{ .start = at.start, .end = pos };
                duplication = .{ .span = end, .kind = if (c == '<' and fd == '0') .stdin_from_stdin else if (c == '>' and fd == '2') .stdout_from_stderr else .unsupported };
                continue;
            }
            if (kind == .run and words.items.len != 0) if (redirectOperator(text_all[pos..])) |operator| {
                const at: Span = .{ .start = pos, .end = pos + operator.len };
                // The duplicate names the descriptor from before this redirect.
                if (duplication) |dup| if ((dup.stream() orelse operator.stream) == operator.stream) return self.unsupported(at, "combined descriptor redirections");
                for (redirects.items) |prior| if (prior.stream == operator.stream and operator.stream != .stdin) return self.unsupported(at, "redirections and pipelines");
                pos = at.end;
                while (pos < text_all.len and (text_all[pos] == ' ' or text_all[pos] == '\t')) pos += 1;
                if (pos >= text_all.len or isWordEnd(text_all[pos]) or text_all[pos] == '&' or text_all[pos] == '>' or text_all[pos] == '<' or text_all[pos] == '|') {
                    return self.unsupported(at, "redirections and pipelines");
                }
                if (grouped and text_all[pos] == ')') return self.unsupported(at, "redirections and pipelines");
                var target = try self.parseWord(&pos, grouped, mode);
                if (target.splice) return self.unsupported(target.span, "splices");
                if (target.bare == .ident) {
                    const name = try self.newExpr(target.span, .{ .name = self.text(target.span) });
                    target.parts = try self.arena.dupe(ast.WordPart, &.{.{ .value = name }});
                }
                end = target.span;
                try redirects.append(self.arena, .{ .span = at.join(target.span), .stream = operator.stream, .append = operator.append, .target = target });
                continue;
            };
            if (kind == .run and !grouped and words.items.len == 0) if (runOverlay(text_all, pos)) |overlay| {
                const name = overlay.name;
                pos = overlay.value_start;
                if (pos >= text_all.len or isWordEnd(text_all[pos])) {
                    const span = self.commandTokenAt(pos).span;
                    try self.diags.add(.{ .code = "parse.expected-command-arg", .message = "expected command argument", .span = span, .label = "expected command argument" });
                    break;
                }
                const value = try self.parseWord(&pos, false, mode);
                if (value.splice) return self.unsupported(value.span, "splices");
                end = value.span;
                try overlays.append(self.arena, .{ .name = self.text(name), .value = value });
                continue;
            };
            if (kind == .run and !grouped and !self.run_stream_form and words.items.len == 0 and groupedRunStart(text_all, pos)) {
                grouped = true;
                pos += 1;
                continue;
            }
            if ((kind == .print or kind == .eprint) and guardWordAt(text_all, pos)) break;
            const word = try self.parseWord(&pos, grouped, mode);
            end = word.span;
            if (kind != .run and words.items.len == 0 and !flush and std.mem.eql(u8, self.text(word.span), "--flush")) {
                flush = true;
                continue;
            }
            try words.append(self.arena, word);
        }
        if (grouped and !closed) {
            self.lex = .init(text_all, pos, @intCast(text_all.len));
            self.advance();
            const message = "expected `)` after grouped run invocation";
            return self.fail("parse.expected-token", message, self.tok.span, message);
        }
        if (kind == .run and words.items.len == 0) {
            const message = "expected command argument";
            return self.fail("parse.expected-command-arg", message, self.commandTokenAt(pos).span, message);
        }
        self.lex = .init(text_all, pos, @intCast(text_all.len));
        self.advance();
        return .{ .command = .{
            .kind = kind,
            .words = try words.toOwnedSlice(self.arena),
            .grouped = grouped,
            .flush = flush,
            .timeout = timeout,
            .accept = accept,
            .cpumax = cpumax,
            .overlays = try overlays.toOwnedSlice(self.arena),
            .redirects = try redirects.toOwnedSlice(self.arena),
            .duplication = duplication,
        }, .end = end };
    }

    fn reportCommandCallExpr(self: *Parser, start: u32, open: u32) Error!u32 {
        const t = self.source.text[0..self.lex.limit];
        const bare = t[start..open];
        var close = open + 1;
        var depth: u32 = 1;
        while (close < t.len and depth > 0) : (close += 1) {
            switch (t[close]) {
                '(' => depth += 1,
                ')' => depth -= 1,
                else => {},
            }
        }
        const message = if (std.mem.indexOfScalar(u8, bare, '.') != null)
            try self.diags.fmt("command args cannot contain call expressions; try `${s}()` or bind to a let first", .{bare})
        else
            try self.diags.fmt("command args cannot contain call expressions; try `${s}()` or wrap in `({s} ...)`", .{ bare, bare });
        const help = try self.diags.fmt("use `$` shorthand -> ${s}{s}", .{ bare, t[open..close] });
        try self.diags.add(.{ .code = "parse.command-call-expr", .message = message, .span = .{ .start = start, .end = open }, .label = message, .help = help });
        return close;
    }

    fn rejectCommandCall(self: *Parser, typed: *const ast.Expr) Error!void {
        var e = typed;
        while (e.kind == .method and !e.kind.method.conversion) {
            const m = e.kind.method;
            if (m.receiver.kind == .paren and m.receiver.span.start == typed.span.start) {
                const message = try self.diags.fmt("command args cannot contain call expressions; try `$.{s}()` or bind to a let first", .{m.name});
                const help = try self.diags.fmt("use `$` shorthand -> $.{s}{s}", .{ m.name, self.source.text[m.name_span.end..e.span.end] });
                try self.diags.add(.{ .code = "parse.command-call-expr", .message = message, .span = .{ .start = m.receiver.span.end, .end = m.name_span.end }, .label = message, .help = help });
                return error.Reported;
            }
            e = m.receiver;
        }
    }

    fn commandTokenAt(self: *Parser, pos: u32) Token {
        var probe = lexer.Lexer.init(self.source.text, pos, self.lex.limit);
        return probe.next();
    }

    fn reportUnexpectedCharacter(self: *Parser, start: u32, label: []const u8) Error!u32 {
        const len = std.unicode.utf8ByteSequenceLength(self.source.text[start]) catch 1;
        const end = start + @min(@as(u32, len), self.lex.limit - start);
        try self.diags.add(.{
            .phase = 0,
            .code = "lex.unexpected-character",
            .message = "unexpected character",
            .span = .{ .start = start, .end = end },
            .label = label,
        });
        return end;
    }

    fn reportCommandBackslash(self: *Parser, start: u32) Error!void {
        const label = if (continuationEnd(self.source.text[0..self.lex.limit], start) != null)
            "write a space before a `\\` that continues a command"
        else
            "a `\\` continues a command only as the last character of its line";
        _ = try self.reportUnexpectedCharacter(start, label);
    }

    fn parseWord(self: *Parser, pos: *u32, grouped: bool, mode: CommandScan) Error!ast.Word {
        const t = self.source.text[0..self.lex.limit];
        const start = pos.*;
        var parts: std.ArrayList(ast.WordPart) = .empty;
        var buffer: std.ArrayList(u8) = .empty;
        var only_bare = true;

        if (std.mem.startsWith(u8, t[start..], "rx\"")) {
            var probe = lexer.Lexer.init(t, start, @intCast(t.len));
            const literal = probe.next();
            if (literal.tag == .invalid) return self.unterminatedLiteral(literal.span);
        }
        // In a head or comprehension the guarded hop applies to the whole
        // command. In an initializer it belongs to the final argument.
        const guarded_word = self.runWordOwnsGuard() and (t[start] == '"' or std.ascii.isAlphabetic(t[start])) and
            hasGuardedSuffix(t, self.commandTokenAt(start).span.end);
        if (startsTypedArgument(t, start) or guarded_word) {
            self.typed_argument_group = t[start] == '(';
            defer self.typed_argument_group = false;
            const parsed = try self.parseEmbedded(start, @intCast(t.len), if (t[start] == '(') .command_argument else .command_word);
            try self.rejectCommandCall(parsed);
            var typed = parsed;
            if (typed.kind == .@"try") {
                const inner = typed.kind.@"try";
                if (inner.span.end < typed.span.end - 1) typed = inner;
            }
            pos.* = typed.span.end;
            const e = switch (typed.kind) {
                .paren => |inner| inner,
                else => typed,
            };
            if (pos.* < t.len and !self.commandWordEnds(t[pos.*], mode) and t[pos.*] != ')' and t[pos.*] != ']' and
                !(t[pos.*] == '?' and (self.run_capture_head != null or !propagates(t, pos.*)))) return self.unsupported(.{ .start = pos.*, .end = pos.* + 1 }, "text after a typed argument");
            try parts.append(self.arena, .{ .value = e });
            return .{ .span = typed.span, .parts = try parts.toOwnedSlice(self.arena), .bare = .other };
        }

        while (pos.* < t.len and !commandWordEnd(t[pos.*], mode)) {
            if (std.mem.startsWith(u8, t[pos.*..], "r\"")) {
                var lex = lexer.Lexer.init(t, pos.*, @intCast(t.len));
                const literal = lex.next();
                if (literal.tag == .invalid) return self.unterminatedLiteral(literal.span);
                try buffer.appendSlice(self.arena, try self.stringLiteralContent(literal.span, true));
                pos.* = literal.span.end;
                only_bare = false;
                continue;
            }
            const c = t[pos.*];
            switch (c) {
                '"' => {
                    only_bare = false;
                    const literal = self.commandTokenAt(pos.*);
                    if (literal.tag == .invalid) return self.unterminatedLiteral(literal.span);
                    const content = self.quotedBody(literal.span, 0);
                    const layout = self.blockLayout(literal.span, content);
                    const body = if (layout) |block| block.body else content;
                    // A quoted part interpolates `$name` and `${expr}` like
                    // the rest of the word; `\$` is a literal dollar.
                    var at = body.start;
                    const end = body.end;
                    while (at < end) {
                        if (layout) |block| {
                            at = try self.skipBlockMargin(at, block);
                            if (at == end) break;
                        }
                        if (t[at] == '\\') {
                            const stop = escapeEnd(t, at, end);
                            try self.decodeString(&buffer, .{ .start = at, .end = stop });
                            at = stop;
                        } else if (startsDollarInterpolation(t[at..end])) {
                            if (buffer.items.len != 0) try parts.append(self.arena, .{ .text = try buffer.toOwnedSlice(self.arena) });
                            var cursor = at;
                            const e = try self.parseDollar(&cursor, true);
                            if (cursor > end) return self.unsupported(.{ .start = at, .end = at + 1 }, "this interpolation");
                            try parts.append(self.arena, .{ .value = e });
                            at = cursor;
                        } else {
                            try buffer.append(self.arena, t[at]);
                            at += 1;
                        }
                    }
                    pos.* = literal.span.end;
                },
                '$' => {
                    const next = if (pos.* + 1 < t.len) t[pos.* + 1] else 0;
                    if (next == '?') {
                        try buffer.appendSlice(self.arena, "$?");
                        pos.* += 2;
                        continue;
                    }
                    if (next == '(') {
                        pos.* = try self.reportCommandSubstitution(.{ .start = pos.*, .end = pos.* + 1 });
                        continue;
                    }
                    if (next != '{' and next != '_' and !std.ascii.isAlphabetic(next)) {
                        pos.* = try self.reportUnexpectedCharacter(pos.*, "not valid in source");
                        continue;
                    }
                    only_bare = false;
                    if (buffer.items.len != 0) {
                        try parts.append(self.arena, .{ .text = try buffer.toOwnedSlice(self.arena) });
                    }
                    const e = try self.parseDollar(pos, false);
                    try parts.append(self.arena, .{ .value = e });
                },
                '@' => {
                    if (pos.* != start) return self.unsupported(.{ .start = pos.*, .end = pos.* + 1 }, "splices");
                    return self.parseSplice(pos, mode, grouped);
                },
                '?' => {
                    if (!propagates(t, pos.*)) {
                        try buffer.appendSlice(self.arena, "??");
                        pos.* += 2;
                        continue;
                    }
                    if ((mode == .statement or mode == .pipeline_statement) and !grouped and pos.* != start and statementQuestion(t, pos.*)) break;
                    if (self.spawn_command) break;
                    if (self.run_capture_head != null and !self.run_stream_form and !self.runWordOwnsGuard() and hasGuardedSuffix(t, pos.*)) break;
                    if (self.run_capture_head != null and endsRunExpression(t, pos.* + 1)) break;
                    if (pos.* + 1 < t.len and t[pos.* + 1] == '.' and parts.items.len != 0 and parts.items[parts.items.len - 1] == .value)
                        return self.fail("parse.expected-terminator", "expected statement terminator", .{ .start = pos.* + 1, .end = pos.* + 2 }, "expected statement terminator");
                    return self.unsupported(.{ .start = pos.*, .end = pos.* + 1 }, "`?` after a command");
                },
                '|' => {
                    if (self.run_stream_form) break;
                    return self.unsupported(.{ .start = pos.*, .end = pos.* + 1 }, "redirections and pipelines");
                },
                '>', '<', '&' => return self.unsupported(.{ .start = pos.*, .end = pos.* + 1 }, "redirections and pipelines"),
                '(' => {
                    if (pos.* == start) return self.unsupported(.{ .start = pos.*, .end = pos.* + 1 }, "this command argument");
                    pos.* = try self.reportCommandCallExpr(start, pos.*);
                    break;
                },
                '\\' => {
                    try self.reportCommandBackslash(pos.*);
                    pos.* += 1;
                },
                '\'' => {
                    pos.* = try self.reportSingleQuoted(pos.*);
                },
                ')' => {
                    if (self.parenthesized_expr_depth > 0) {
                        if (pos.* != start) break;
                        const message = "expected command argument";
                        return self.fail("parse.expected-command-arg", message, self.commandTokenAt(pos.*).span, message);
                    }
                    try buffer.append(self.arena, c);
                    pos.* += 1;
                },
                '{' => {
                    try buffer.append(self.arena, c);
                    pos.* += 1;
                },
                'A'...'Z', 'a'...'z', '_', '0'...'9', '[', ']', ',', ':', '.', '=', '!', '+', '-', '*', '/', '%' => {
                    const first = pos.*;
                    pos.* += 1;
                    if (std.ascii.isAlphabetic(c) or c == '_') {
                        while (pos.* < t.len and (std.ascii.isAlphanumeric(t[pos.*]) or t[pos.*] == '_' or t[pos.*] == '-')) pos.* += 1;
                    } else if (std.ascii.isDigit(c) or c == '=') {
                        pos.* = self.commandTokenAt(first).span.end;
                    }
                    try buffer.appendSlice(self.arena, t[first..pos.*]);
                },
                else => {
                    pos.* = try self.reportUnexpectedCharacter(pos.*, "not valid in source");
                },
            }
        }
        if (buffer.items.len != 0 or parts.items.len == 0) {
            try parts.append(self.arena, .{ .text = try buffer.toOwnedSlice(self.arena) });
        }
        const span: Span = .{ .start = start, .end = pos.* };
        const word_text = t[start..pos.*];
        return .{
            .span = span,
            .parts = try parts.toOwnedSlice(self.arena),
            .bare = if (only_bare) bareWord(word_text) else .other,
        };
    }

    fn runWordOwnsGuard(self: *const Parser) bool {
        return self.run_capture_head != null and !self.run_stream_form and !self.field_before_block and self.bracket_depth == 0;
    }

    fn hasGuardedSuffix(t: []const u8, at: u32) bool {
        return at + 1 < t.len and t[at] == '?' and (t[at + 1] == '.' or t[at + 1] == '[');
    }

    fn parseSplice(self: *Parser, pos: *u32, mode: CommandScan, grouped: bool) Error!ast.Word {
        const t = self.source.text[0..self.lex.limit];
        const start = pos.*;
        const after = start + 1;
        const value = if (after < t.len and t[after] == '(') blk: {
            // The closing parenthesis ends the splice. A following '?' belongs to the command.
            const group = try self.parseEmbedded(after, @intCast(t.len), .splice_group);
            pos.* = group.span.end;
            break :blk switch (group.kind) {
                .paren => |inner| inner,
                else => group,
            };
        } else blk: {
            var end = after;
            while (end < t.len and (std.ascii.isAlphanumeric(t[end]) or t[end] == '_')) end += 1;
            if (end == after or !isIdentText(t[after..end]) or (end < t.len and t[end] == '"')) return self.unsupported(.{ .start = start, .end = after }, "splices");
            pos.* = end;
            break :blk try self.newExpr(.{ .start = start, .end = end }, .{ .name = t[after..end] });
        };
        if (self.runWordOwnsGuard() and hasGuardedSuffix(t, pos.*))
            return self.fail("parse.expected-terminator", "expected statement terminator", self.commandTokenAt(pos.* + 1).span, "expected statement terminator");
        if (pos.* < t.len and !commandWordEnd(t[pos.*], mode) and !(self.parenthesized_expr_depth > 0 and t[pos.*] == ')')) {
            const command_try = t[pos.*] == '?' and (!propagates(t, pos.*) or mode == .spawn or self.run_capture_head != null or
                ((mode == .statement or mode == .pipeline_statement) and !grouped and statementQuestion(t, pos.*)));
            if (!command_try) return self.unsupported(.{ .start = pos.*, .end = pos.* + 1 }, "text after a splice");
        }
        const parts = try self.arena.alloc(ast.WordPart, 1);
        parts[0] = .{ .value = value };
        return .{ .span = .{ .start = start, .end = pos.* }, .parts = parts, .bare = .other, .splice = true };
    }

    fn parseDollar(self: *Parser, pos: *u32, quoted: bool) Error!*ast.Expr {
        const t = self.source.text[0..self.lex.limit];
        const start = pos.*;
        if (start + 1 < t.len and t[start + 1] == '{') {
            const close = matchBrace(t, start + 1, true) orelse
                return self.fail("parse.expected-token", "expected `}`", .{ .start = start, .end = start + 2 }, "expected `}`");
            const e = try self.parseEmbedded(start + 2, close, .full);
            pos.* = close + 1;
            return e;
        }
        var end = start + 1;
        while (end < t.len and (std.ascii.isAlphanumeric(t[end]) or t[end] == '_')) end += 1;
        if (end == start + 1 or !isIdentText(t[start + 1 .. end])) {
            return self.unsupported(.{ .start = start, .end = start + 1 }, "this `$` form");
        }
        if (!quoted and end < t.len and t[end] == '(') {
            const call = try self.parseEmbedded(start + 1, self.lex.limit, .prefix_before_try);
            pos.* = call.span.end;
            includeDollar(call, start);
            return call;
        }
        const first = if (quoted) start + 1 else start;
        var e = try self.newExpr(.{ .start = first, .end = end }, .{ .name = t[start + 1 .. end] });
        while (end < t.len and t[end] == '.') {
            var field_end = end + 1;
            while (field_end < t.len and (std.ascii.isAlphanumeric(t[field_end]) or t[field_end] == '_')) field_end += 1;
            const field = t[end + 1 .. field_end];
            if (field.len == 0 or !isIdentText(field)) {
                return self.unsupported(.{ .start = start, .end = field_end }, "this `$name.` form");
            }
            if (!quoted and field_end < t.len and t[field_end] == '(') {
                const call = try self.parseEmbedded(start + 1, self.lex.limit, .prefix_before_try);
                pos.* = call.span.end;
                includeDollar(call, start);
                return call;
            }
            const name_span: Span = .{ .start = end + 1, .end = field_end };
            e = try self.newExpr(.{ .start = first, .end = field_end }, .{ .field = .{ .target = e, .name = field, .name_span = name_span } });
            end = field_end;
        }
        pos.* = end;
        return e;
    }

    /// Widens the expressions that begin just after `$` to begin at it.
    fn includeDollar(expression: *ast.Expr, dollar: u32) void {
        var e = expression;
        while (e.span.start == dollar + 1) {
            e.span.start = dollar;
            e = switch (e.kind) {
                .method => |m| m.receiver,
                .field => |f| f.target,
                else => return,
            };
        }
    }

    /// Parses one expression from `start`, stopping at `limit`. With
    /// `.prefix`, the expression is a typed command argument and ends
    /// at the first space outside brackets.
    fn parseEmbedded(self: *Parser, start: u32, limit: u32, mode: enum { prefix, prefix_before_try, command_argument, command_word, splice_group, unary_prefix, full, format }) Error!*ast.Expr {
        const saved_lex = self.lex;
        const saved_tok = self.tok;
        const saved_depth = self.bracket_depth;
        const saved_word = self.command_word;
        defer {
            self.lex = saved_lex;
            self.tok = saved_tok;
            self.bracket_depth = saved_depth;
            self.command_word = saved_word;
        }
        self.lex = .init(self.source.text, start, limit);
        self.bracket_depth = 0;
        self.advance();
        self.command_word = switch (mode) {
            .prefix, .prefix_before_try, .command_argument, .command_word => self.tok.span.start,
            .splice_group, .unary_prefix, .full, .format => null,
        };
        if (mode == .format) self.skipNewlines();
        const e = switch (mode) {
            .prefix => try self.parsePostfix(),
            .prefix_before_try => try self.parsePostfixOn(try self.parsePrimary(), .before_try),
            .command_argument => try self.parsePostfixOn(try self.parsePrimary(), .command_argument),
            .command_word => try self.parsePostfixOn(try self.parsePrimary(), .command_word),
            .splice_group => try self.parsePrimary(),
            .unary_prefix => try self.parseUnary(.all),
            .full, .format => try self.parseExpr(),
        };
        if (mode == .format) self.skipNewlines();
        if ((mode == .full or mode == .format) and self.tok.tag != .eof) {
            if (mode == .format) return self.fail("parse.fmt-interpolation-trailing", "unexpected token in f-string interpolation", self.tok.span, "expected `}` or a `:` width spec");
            return self.expectedExpression();
        }
        return e;
    }

    fn unterminated(self: *Parser, open: u32) Error {
        const t = self.source.text;
        var end = open;
        while (end < t.len and t[end] != '\n') end += 1;
        return self.unterminatedLiteral(.{ .start = open, .end = end });
    }

    fn unterminatedLiteral(self: *Parser, span: Span) Error {
        const path_fmt = std.mem.startsWith(u8, self.text(span), "fp\"");
        const bytes = std.mem.startsWith(u8, self.text(span), "b\"");
        try self.diags.add(.{
            .phase = 0,
            .code = if (path_fmt) "lex.unterminated-path-fmt-string" else if (bytes) "lex.unterminated-bytes" else "lex.unterminated-string",
            .message = if (path_fmt) "unterminated path fmt string literal" else "unterminated string literal",
            .span = span,
            .label = if (path_fmt) "path fmt string literal starts here" else "string literal starts here",
        });
        return error.Reported;
    }

    fn singleQuoted(self: *Parser, open: u32) Error {
        _ = try self.reportSingleQuoted(open);
        return error.Reported;
    }

    fn reportSingleQuoted(self: *Parser, open: u32) Error!u32 {
        const t = self.source.text[0..self.lex.limit];
        var end = open + 1;
        while (end < t.len and t[end] != '\'' and t[end] != '\n') end += 1;
        if (end >= t.len or t[end] != '\'') return self.reportUnexpectedCharacter(open, "not valid in source");
        const content = t[open + 1 .. end];
        try self.diags.add(.{
            .phase = 0,
            .code = "lex.unexpected-character",
            .message = "single quotes do not delimit strings in XSH",
            .span = .{ .start = open, .end = end + 1 },
            .label = "XSH strings use double quotes",
            .help = if (std.mem.indexOfAny(u8, content, "\"\\${}") == null)
                try self.diags.fmt("use double quotes -> \"{s}\"", .{content})
            else
                null,
        });
        return end + 1;
    }

    /// `/usr/bin/cc` in expression position: XSH spells a path `p"..."`.
    fn barePath(self: *Parser, start: u32) Error {
        const t = self.source.text;
        var end = start;
        while (end < t.len and !std.ascii.isWhitespace(t[end]) and t[end] != ')' and t[end] != ',') end += 1;
        const line_index = self.source.lineIndex(start);
        const line = self.source.lineText(line_index);
        const line_start = self.source.line_starts[line_index];
        const note = try self.diags.fmt("write `{s}p\"{s}\"{s}`", .{
            line[0 .. start - line_start], t[start..end], line[end - line_start ..],
        });
        try self.diags.add(.{
            .code = "parse.bare-path-literal",
            .message = "a path literal is written `p\"...\"`",
            .span = .{ .start = start, .end = end },
            .label = "write this path as `p\"...\"`",
            .note = note,
        });
        return error.Reported;
    }

    /// Where the escape at `t[at]` ends, at most `end`: `\xHH` and `\u{...}`
    /// are longer than two bytes.
    fn escapeEnd(t: []const u8, at: u32, end: u32) u32 {
        if (at + 1 < end and t[at + 1] == 'x') return @min(at + 4, end);
        if (at + 2 < end and t[at + 1] == 'u' and t[at + 2] == '{') {
            if (std.mem.indexOfScalarPos(u8, t[0..end], at + 3, '}')) |close| return @intCast(close + 1);
        }
        return @min(at + 2, end);
    }

    fn decodeString(self: *Parser, out: *std.ArrayList(u8), span: Span) Error!void {
        return self.decodeEscapes(out, self.source.text[0..span.end], span.start, .text);
    }

    const EscapeLiteral = enum { text, bytes, glob };

    fn invalidStringEscape(self: *Parser, literal: EscapeLiteral, span: Span) Error {
        if (literal == .glob or literal == .bytes) return self.fail("lex.invalid-escape", "invalid escape sequence", span, "unsupported escape sequence");
        return self.unsupported(span, "this escape");
    }

    /// Decodes the escapes in `t[start..]`; spans in errors index `t`, which
    /// is the source text or a copy of it with the same offsets.
    fn decodeEscapes(self: *Parser, out: *std.ArrayList(u8), t: []const u8, start: u32, literal: EscapeLiteral) Error!void {
        const span: Span = .{ .start = start, .end = @intCast(t.len) };
        var i = span.start;
        while (i < span.end) {
            const c = t[i];
            if (c != '\\') {
                try out.append(self.arena, c);
                i += 1;
                continue;
            }
            const esc_span: Span = .{ .start = i, .end = @min(i + 2, span.end) };
            if (i + 1 >= span.end) return self.fail("lex.invalid-escape", "invalid escape", esc_span, "invalid escape");
            const e = t[i + 1];
            i += 2;
            switch (e) {
                '\\' => try out.append(self.arena, '\\'),
                '"' => try out.append(self.arena, '"'),
                '$' => if (literal == .bytes) return self.invalidStringEscape(literal, esc_span) else try out.append(self.arena, '$'),
                'n' => try out.append(self.arena, '\n'),
                'r' => try out.append(self.arena, '\r'),
                't' => try out.append(self.arena, '\t'),
                '0' => try out.append(self.arena, 0),
                'x' => {
                    const hex = t[i..@min(i + 2, span.end)];
                    const valid = hex.len == 2 and (literal == .text or (std.ascii.isHex(hex[0]) and std.ascii.isHex(hex[1])));
                    const value = if (valid) std.fmt.parseInt(u8, hex, 16) catch null else null;
                    if (value == null) return self.invalidStringEscape(literal, if (literal != .text) esc_span else .{ .start = i - 2, .end = @min(i + 2, span.end) });
                    try out.append(self.arena, value.?);
                    i += 2;
                },
                'u' => {
                    if (literal == .bytes) {
                        try self.diags.add(.{
                            .code = "lex.invalid-bytes-escape",
                            .message = "unicode escapes are not valid in bytes literals",
                            .span = esc_span,
                            .label = "bytes literals use byte escapes only",
                        });
                        continue;
                    }
                    if (i >= span.end or t[i] != '{') return self.invalidStringEscape(literal, esc_span);
                    const close = if (literal == .glob) end: {
                        var next = i + 1;
                        while (next < span.end and std.ascii.isHex(t[next])) next += 1;
                        if (next == span.end or t[next] != '}') return self.invalidStringEscape(literal, .{ .start = esc_span.start, .end = next });
                        break :end next;
                    } else std.mem.indexOfScalarPos(u8, t[0..span.end], i, '}') orelse return self.invalidStringEscape(literal, esc_span);
                    const unicode_span: Span = if (literal == .glob) .{ .start = esc_span.start, .end = @intCast(close + 1) } else esc_span;
                    const code = std.fmt.parseInt(u21, t[i + 1 .. close], 16) catch return self.invalidStringEscape(literal, unicode_span);
                    var encoded: [4]u8 = undefined;
                    const n = std.unicode.utf8Encode(code, &encoded) catch return self.invalidStringEscape(literal, unicode_span);
                    try out.appendSlice(self.arena, encoded[0..n]);
                    i = @intCast(close + 1);
                },
                else => return self.invalidStringEscape(literal, esc_span),
            }
        }
    }

    // Expressions ----------------------------------------------------------

    fn parseExpr(self: *Parser) Error!*ast.Expr {
        try self.enter(self.tok.span);
        defer self.leave();
        return self.parseBinary(0);
    }

    fn binaryOp(self: *Parser) ?ast.BinaryOp {
        return switch (self.tok.tag) {
            .plus => .add,
            .minus => .sub,
            .pipe => .set_union,
            .amp => .set_intersect,
            .star => .mul,
            .slash => .div,
            .percent => .rem,
            .eqeq => .eq,
            .neq => .ne,
            .lt => .lt,
            .le => .le,
            .gt => .gt,
            .ge => .ge,
            .qq => .fallback,
            .ident => if (self.isIdent("and")) .@"and" else if (self.isIdent("or")) .@"or" else null,
            else => null,
        };
    }

    fn symbolicBooleanOperator(self: *const Parser) ?struct { op: ast.BinaryOp, span: Span, joined: bool } {
        const first = self.tok;
        return switch (first.tag) {
            .pipe_pipe => .{ .op = .@"or", .span = first.span, .joined = true },
            .amp_amp => .{ .op = .@"and", .span = first.span, .joined = true },
            .pipe, .amp => blk: {
                var probe = self.lex;
                const second = probe.next();
                if (second.tag != first.tag) break :blk null;
                break :blk .{ .op = if (first.tag == .pipe) .@"or" else .@"and", .span = first.span.join(second.span), .joined = false };
            },
            else => null,
        };
    }

    fn unsupportedIntegerDivision(self: *Parser) Error!?Span {
        const span = if (self.isIdent("div")) self.tok.span else blk: {
            if (self.tok.tag != .slash) return null;
            var probe = self.lex;
            const second = probe.next();
            if (second.tag != .slash or second.span.start != self.tok.span.end) return null;
            break :blk self.tok.span.join(second.span);
        };
        try self.diags.add(.{
            .code = "parse.unsupported-integer-division",
            .message = try self.diags.fmt("unsupported integer-division operator '{s}': use `/` on Int operands", .{self.text(span)}),
            .span = span,
            .label = "use `/` on Int operands; it truncates the result",
            .help = "replace with integer `/` -> /",
        });
        return span;
    }

    /// A line that begins with a binary operator other than `-` or `/`
    /// continues the expression on the line before it.
    fn continueLine(self: *Parser) void {
        if (self.tok.tag != .newline) return;
        var probe = self.lex;
        var t = probe.next();
        while (t.tag == .newline) t = probe.next();
        const continues = switch (t.tag) {
            .plus, .star, .percent, .eqeq, .neq, .lt, .le, .gt, .ge, .pipe_gt, .qq => true,
            .ident => blk: {
                const w = self.source.slice(t.span);
                break :blk std.mem.eql(u8, w, "and") or std.mem.eql(u8, w, "or");
            },
            else => false,
        };
        if (!continues) return;
        self.lex = probe;
        self.tok = t;
    }

    fn skipNewlines(self: *Parser) void {
        while (self.tok.tag == .newline) self.advance();
    }

    /// The first token of `probe` that is not a line break.
    fn pastLines(probe: *lexer.Lexer) Token {
        while (true) {
            const token = probe.next();
            if (token.tag != .newline) return token;
        }
    }

    const ValueBlockStage = struct { stage: ast.PipelineStage, tokens: u2 };

    fn valueStage(self: *Parser, opening: Tag) ?ValueBlockStage {
        var probe = self.lex;
        const stage: ast.PipelineStage = if (self.isIdent("map"))
            .map
        else if (self.isIdent("tee"))
            .tee
        else if (self.isIdent("where"))
            .where
        else if (self.isIdent("any"))
            .any
        else if (self.isIdent("all"))
            .all
        else if (self.isIdent("flat")) blk: {
            const minus = probe.next();
            const map = probe.next();
            if (minus.tag != .minus or map.tag != .ident or self.tok.span.end != minus.span.start or
                minus.span.end != map.span.start or !std.mem.eql(u8, self.text(map.span), "map")) return null;
            break :blk .flat_map;
        } else return null;
        if (probe.next().tag != opening) return null;
        return .{ .stage = stage, .tokens = if (stage == .flat_map) 3 else 1 };
    }

    /// Whether `token`, right after the name of a stage, starts the value that
    /// the stage takes for each item, as `-.size` in `sort-by -.size`.
    fn startsStageValue(self: *Parser, token: Token) bool {
        return switch (token.tag) {
            .dot, .bang, .minus, .string, .fstring, .string_other, .int, .number_other, .lbracket => true,
            .ident => for ([_][]const u8{ "when", "else", "and", "or", "in" }) |word| {
                if (std.mem.eql(u8, self.text(token.span), word)) break false;
            } else true,
            else => false,
        };
    }

    fn parseItemStage(self: *Parser, source: *ast.Expr, pipe: Span) Error!?*ast.Expr {
        var probe = self.lex;
        const operation: ast.PipelineStage = if (self.isIdent("map")) .map else if (self.isIdent("each")) .each else if (self.isIdent("tee")) .tee else if (self.isIdent("where")) .where else if (self.isIdent("any")) .any else if (self.isIdent("all")) .all else if (self.isIdent("flat")) blk: {
            const minus = probe.next();
            const suffix = probe.next();
            if (minus.tag != .minus or suffix.tag != .ident or minus.span.start != self.tok.span.end or suffix.span.start != minus.span.end or !std.mem.eql(u8, self.text(suffix.span), "map")) return null;
            break :blk .flat_map;
        } else return null;
        const next = probe.next();
        if (!self.startsStageValue(next)) return null;
        const start = self.tok.span;
        for (0..@as(usize, if (operation == .flat_map) 3 else 1)) |_| self.advance();
        var end = start;
        const callback = if (next.tag == .dot) try self.parseKeyCallback(null, start, pipe, &end) else blk: {
            const binding = "\x00stage-item";
            const saved_item = self.key_item;
            const saved_explicit = self.explicit_item;
            const saved_used = self.item_used;
            const saved_fold = self.fold_item;
            const saved_depth = self.shorthand_pipeline_depth;
            self.key_item = binding;
            self.explicit_item = null;
            self.item_used = null;
            self.fold_item = false;
            self.shorthand_pipeline_depth = self.depth;
            defer {
                self.key_item = saved_item;
                self.explicit_item = saved_explicit;
                self.item_used = saved_used;
                self.fold_item = saved_fold;
                self.shorthand_pipeline_depth = saved_depth;
            }
            const value = try self.parseBinary(0);
            end = value.span;
            break :blk ast.KeyCallback{
                .binding = binding, .binding_span = start,
                .body = try self.singleStatementBlock(try self.newStmt(value.span, .{ .expr = value })),
            };
        };
        return self.newExpr(source.span.join(end), .{ .pipeline = .{
            .stage = operation, .stage_span = start.join(end), .iterable = source,
            .binding = callback.binding, .binding_span = callback.binding_span, .body = callback.body,
        } });
    }

    fn namedStageCall(self: *Parser, callback: *ast.Expr, binding: []const u8, pipe: Span) Error!*ast.Expr {
        const item = try self.newExpr(callback.span, .{ .name = binding });
        const args = try self.arena.dupe(*ast.Expr, &.{item});
        switch (callback.kind) {
            .name => |name| return self.newExpr(callback.span, .{ .call = .{
                .callee = name, .callee_span = callback.span, .args = args,
            } }),
            .field => |field| if (field.access == .direct) return self.newExpr(callback.span, .{ .method = .{
                .receiver = field.target, .name = field.name, .name_span = field.name_span, .args = args,
            } }),
            else => {},
        }
        return self.unsupported(pipe, "the `|>` operator");
    }

    fn parseCallbackShorthand(self: *Parser, source: *ast.Expr, operator: Span) Error!?*ast.Expr {
        var probe = self.lex;
        const selected = if (self.isIdent("each") and probe.next().tag == .lparen)
            ValueBlockStage{ .stage = .each, .tokens = 1 }
        else if (self.isIdent("map") and probe.next().tag == .dot)
            ValueBlockStage{ .stage = .map, .tokens = 1 }
        else self.valueStage(.lparen) orelse return null;
        const operation = selected.stage;
        const stage = self.tok.span;
        for (0..selected.tokens) |_| self.advance();
        const next = self.tok.tag;
        if (next != .lparen and next != .dot) return self.unsupported(operator, "the `|>` operator");
        const binding = "\x00map-item";
        var named_callback: ?*ast.Expr = null;
        var end: Span = undefined;
        const value = if (next == .lparen) blk: {
            const args = try self.parseArgs(stage);
            const chosen = if (args.positional.len == 1 and args.named.len == 0)
                args.positional[0]
            else if (args.positional.len == 0 and args.named.len == 1 and std.mem.eql(u8, args.named[0].name, "block"))
                args.named[0].value
            else
                return self.unsupported(operator, "the `|>` operator");
            if (self.tok.tag == .lbrace) return self.unsupported(operator, "the `|>` operator");
            named_callback = chosen;
            end = args.close;
            break :blk try self.namedStageCall(chosen, binding, operator);
        } else blk: {
            self.advance();
            if (self.tok.tag != .ident) return self.unsupported(operator, "the `|>` operator");
            const field = self.tok.span;
            self.advance();
            switch (self.tok.tag) {
                .lparen, .lbracket, .question => return self.unsupported(operator, "the `|>` operator"),
                else => {},
            }
            end = field;
            const item = try self.newExpr(stage, .{ .name = binding });
            break :blk try self.newExpr(stage.join(field), .{ .field = .{
                .target = item,
                .name = self.text(field),
                .name_span = field,
            } });
        };
        if (self.tok.tag == .dot) return self.unsupported(operator, "the `|>` operator");
        if (self.binaryOp() != null or self.isIdent("in") or self.isIdent("not")) {
            if (named_callback != null) return self.expectedExpression();
            return self.unsupported(operator, "the `|>` operator");
        }
        return self.newExpr(source.span.join(end), .{ .pipeline = .{
            .stage = operation,
            .stage_span = value.span,
            .iterable = source,
            .binding = binding,
            .binding_span = stage,
            .body = try self.singleStatementBlock(try self.newStmt(value.span, .{ .expr = value })),
            .named_callback = named_callback,
        } });
    }

    fn extendValuePipeline(self: *Parser, expression: *ast.Expr, operator: Span) Error!bool {
        if (expression.kind != .pipeline) return false;
        const stage = expression.kind.pipeline.stage;
        if (stage != .map and stage != .tee and stage != .where and stage != .flat_map) return false;
        if (stage != .map and stage != .tee and self.isIdent("sort")) return false;
        const suffix = &expression.kind.pipeline.suffix;
        if (stage == .map and self.isIdent("sort") and suffix.* == .none) {
            const name = self.tok.span;
            if (self.stageSuffix("by") != null) return false;
            self.advance();
            var descending: ?*ast.Expr = null;
            if (self.tok.tag == .lparen) {
                const args = try self.parseArgs(name);
                if (args.positional.len != 0 or args.named.len > 1 or
                    (args.named.len == 1 and !std.mem.eql(u8, args.named[0].name, "desc")))
                {
                    return self.unsupported(operator, "the `|>` operator");
                }
                if (args.named.len == 1) descending = args.named[0].value;
                expression.span = expression.span.join(args.close);
            } else {
                expression.span = expression.span.join(name);
            }
            suffix.* = .{ .sort = .{ .span = name, .descending = descending } };
            return true;
        }
        if (self.isIdent("take") and (suffix.* == .none or (suffix.* == .sort and suffix.sort.take == null))) {
            const name = self.tok.span;
            self.advance();
            if (self.tok.tag != .lparen) return self.unsupported(operator, "the `|>` operator");
            const args = try self.parseArgs(name);
            if (args.positional.len != 1 or args.named.len != 0) return self.unsupported(operator, "the `|>` operator");
            expression.span = expression.span.join(args.close);
            if (suffix.* == .sort) {
                suffix.sort.take = args.positional[0];
            } else {
                suffix.* = .{ .take = args.positional[0] };
            }
            return true;
        }
        if (self.isIdent("count") and suffix.* == .none) {
            const name = self.tok.span;
            var probe = self.lex;
            if (probe.next().tag == .lbrace) return false;
            self.advance();
            const end = if (self.tok.tag == .lparen) blk: {
                const args = try self.parseArgs(name);
                if (args.positional.len != 0 or args.named.len != 0) return self.unsupported(operator, "the `|>` operator");
                break :blk args.close;
            } else name;
            suffix.* = .count;
            expression.span = expression.span.join(end);
            return true;
        }
        return false;
    }

    /// A `?` written on a pipeline's last stage applies to the pipeline.
    fn stagePropagation(self: *Parser, pipeline: *ast.Expr) Error!*ast.Expr {
        if (self.tok.tag != .question or self.tok.span.start != pipeline.span.end) return pipeline;
        const applied = try self.parsePostfixOn(pipeline, .all);
        return applied;
    }

    fn parseReduceStage(self: *Parser, source: *ast.Expr, pipe: Span) Error!?*ast.Expr {
        if (!self.isIdent("reduce")) return null;
        const by = self.stageSuffix("by") orelse return null;
        const stage = self.tok.span.join(by);
        self.advance();
        self.advance();
        self.advance();
        if (self.tok.tag != .lparen) return self.unsupported(pipe, "the `|>` operator");
        const args = try self.parseArgs(stage);
        const options = if (args.positional.len == 1 and args.named.len == 0 and args.positional[0].kind == .named_spread)
            ast.ReduceOptions{ .spread = args.positional[0] }
        else
            try self.parseReduceOptions(args, pipe);
        var end = stage;
        const callback = try self.parseKeyCallback(null, stage, pipe, &end);
        const reduced = try self.newExpr(source.span.join(end), .{ .reduce_by = .{
            .source = source, .stage = stage.join(end), .options = options, .binding = callback.binding, .binding_span = callback.binding_span, .body = callback.body,
        } });
        return if (self.memberFollows()) self.parsePostfixOn(reduced, .all) else reduced;
    }

    fn parseReduceOptions(self: *Parser, args: Args, pipe: Span) Error!ast.ReduceOptions {
        if (args.positional.len != 0 or args.named.len > 4) return self.unsupported(pipe, "the `|>` operator");
        var seen: std.EnumSet(ast.ReduceOption) = .empty;
        var configured: [4]ast.ReduceArgument = undefined;
        var modes: [3]ast.ReduceCandidate = undefined;
        var mode_count: usize = 0;
        var dynamic_mode = false;
        var jobs: ?*ast.Expr = null;
        for (args.named, configured[0..args.named.len]) |argument, *destination| {
            const option = std.meta.stringToEnum(ast.ReduceOption, argument.name) orelse return self.unsupported(pipe, "the `|>` operator");
            if (seen.contains(option)) return self.unsupported(pipe, "the `|>` operator");
            seen.insert(option);
            destination.* = .{ .option = option, .value = argument.value };
            const mode = option.mode() orelse {
                jobs = argument.value;
                continue;
            };
            const flag = if (argument.value.kind == .paren) argument.value.kind.paren else argument.value;
            if (flag.kind == .boolean) {
                if (!flag.kind.boolean) continue;
            } else dynamic_mode = true;
            modes[mode_count] = .{ .mode = mode, .selection = if (flag.kind == .boolean) .literal else .dynamic };
            mode_count += 1;
        }
        return if (dynamic_mode)
            .{ .configured = .{
                .arguments = try self.arena.dupe(ast.ReduceArgument, configured[0..args.named.len]),
                .possible_modes = try self.arena.dupe(ast.ReduceCandidate, modes[0..mode_count]),
            } }
        else if (mode_count == 1)
            .{ .fixed = .{ .mode = modes[0].mode, .jobs = jobs } }
        else
            .{ .invalid_literal = jobs };
    }

    fn parseShapeStage(self: *Parser, source: *ast.Expr, pipe: Span) Error!?*ast.Expr {
        const kind: enum { batch, drop, repeat, range, shuffle, zip, enumerate } = if (self.isIdent("batch"))
            .batch
        else if (self.isIdent("drop"))
            .drop
        else if (self.isIdent("repeat"))
            .repeat
        else if (self.isIdent("range"))
            .range
        else if (self.isIdent("shuffle"))
            .shuffle
        else if (self.isIdent("zip"))
            .zip
        else if (self.isIdent("enumerate"))
            .enumerate
        else
            return null;
        const name = self.tok.span;
        self.advance();
        if (self.tok.tag != .lparen) {
            if (kind != .shuffle and kind != .enumerate) return self.unsupported(pipe, "the `|>` operator");
            return self.newExpr(source.span.join(name), .{ .shape_pipeline = .{
                .source = source, .stage = name, .operator = if (kind == .enumerate) .enumerate else .{ .shuffle = null },
            } });
        }
        const args = try self.parseArgs(name);
        if (kind == .enumerate) {
            if (args.positional.len != 0 or args.named.len != 0) return self.unsupported(pipe, "the `|>` operator");
            const enumerated = try self.newExpr(source.span.join(args.close), .{ .shape_pipeline = .{ .source = source, .stage = name.join(args.close), .operator = .enumerate } });
            return if (self.tok.tag == .dot) self.parsePostfixOn(enumerated, .all) else enumerated;
        }
        if (args.positional.len != 0 and args.named.len != 0) return self.unsupported(pipe, "the `|>` operator");
        const stage = name.join(args.close);
        const operator: ast.ShapeStage = switch (kind) {
            .batch => .{ .batch = try self.parseBatchOptions(args, pipe) },
            .enumerate => unreachable,
            .drop, .repeat, .shuffle, .zip => blk: {
                const parameter: ast.StageParameter = switch (kind) { .drop, .repeat => .count, .shuffle => .seed, .zip => .other, else => unreachable };
                const value: ?*ast.Expr = if (args.positional.len == 1)
                    markStageSpread(args.positional[0], parameter)
                else if (args.named.len == 1 and std.mem.eql(u8, args.named[0].name, @tagName(parameter)))
                    args.named[0].value
                else if (kind == .shuffle and args.positional.len == 0 and args.named.len == 0)
                    null
                else
                    return self.unsupported(pipe, "the `|>` operator");
                break :blk switch (kind) {
                    .drop => .{ .drop = value.? },
                    .repeat => .{ .repeat = value.? },
                    .shuffle => .{ .shuffle = value },
                    .zip => .{ .zip = value.? },
                    else => unreachable,
                };
            },
            .range => blk: {
                if (args.positional.len == 1 and args.positional[0].kind == .named_spread)
                    break :blk .{ .range = .{ .spread = args.positional[0] } };
                var bounds: [2]ast.RangeBound = undefined;
                if (args.positional.len == 2) {
                    bounds = .{ .{ .kind = .start, .value = args.positional[0] }, .{ .kind = .end, .value = args.positional[1] } };
                } else if (args.named.len == 2) {
                    for (args.named, &bounds) |argument, *bound| {
                        const bound_kind: @FieldType(ast.RangeBound, "kind") = if (std.mem.eql(u8, argument.name, "start"))
                            .start
                        else if (std.mem.eql(u8, argument.name, "end"))
                            .end
                        else
                            return self.unsupported(pipe, "the `|>` operator");
                        bound.* = .{ .kind = bound_kind, .value = argument.value };
                    }
                    if (bounds[0].kind == bounds[1].kind) return self.unsupported(pipe, "the `|>` operator");
                } else return self.unsupported(pipe, "the `|>` operator");
                break :blk .{ .range = .{ .bounds = bounds } };
            },
        };
        const shaped = try self.newExpr(source.span.join(stage), .{ .shape_pipeline = .{ .source = source, .stage = stage, .operator = operator } });
        return if (self.tok.tag == .dot or self.tok.tag == .lbracket) self.parsePostfixOn(shaped, .all) else shaped;
    }

    fn parseBatchOptions(self: *Parser, args: Args, pipe: Span) Error!ast.BatchStage {
        const refusal = "the `|>` operator";
        if (args.positional.len == 1 and args.named.len == 0 and args.positional[0].kind != .named_spread) {
            const message = "stage configuration parameters must be named";
            return self.fail("check.named-arg", message, args.positional[0].span, message);
        }
        var values: [3]ast.BatchArgument = undefined;
        var count: usize = 0;
        if (args.positional.len == 0 and args.named.len <= values.len) {
            for (args.named) |arg| {
                const option = std.meta.stringToEnum(ast.BatchOption, arg.name) orelse return self.unsupported(pipe, refusal);
                values[count] = .{ .option = option, .value = arg.value };
                count += 1;
            }
        } else if (args.positional.len == 1 and args.named.len == 0 and args.positional[0].kind == .named_spread) {
            const record = args.positional[0].kind.named_spread;
            if (record.kind != .record) return .{ .spread = args.positional[0] };
            if (record.kind.record.len > values.len) return self.unsupported(pipe, refusal);
            for (record.kind.record) |field| {
                const option = std.meta.stringToEnum(ast.BatchOption, field.name) orelse return self.unsupported(pipe, refusal);
                if (field.path_tail.len != 0) return self.unsupported(pipe, refusal);
                values[count] = .{ .option = option, .value = field.value };
                count += 1;
            }
        } else return self.unsupported(pipe, refusal);
        var seen: std.EnumSet(ast.BatchOption) = .empty;
        for (values[0..count]) |arg| {
            if (seen.contains(arg.option)) return self.unsupported(pipe, refusal);
            seen.insert(arg.option);
        }
        return .{ .arguments = try self.arena.dupe(ast.BatchArgument, values[0..count]) };
    }

    const BufferAdapter = enum { bytes, json, text };

    fn markStageSpread(argument: *ast.Expr, parameter: ast.StageParameter) *ast.Expr {
        if (argument.kind == .named_spread) argument.stage_spread_parameter = parameter;
        return argument;
    }

    fn bufferAdapterKind(self: *Parser, namespace: Token, tail: lexer.Lexer) ?BufferAdapter {
        if (namespace.tag != .ident) return null;
        const kind = std.meta.stringToEnum(BufferAdapter, self.text(namespace.span)) orelse return null;
        var probe = tail;
        if (probe.next().tag != .dot) return null;
        const member = probe.next();
        if (member.tag != .ident) return null;
        const name = self.text(member.span);
        return if (std.mem.eql(u8, name, if (kind == .bytes) "chunks" else "lines") or
            (kind == .json and std.mem.eql(u8, name, "stream"))) kind else null;
    }

    fn parseBufferAdapter(self: *Parser, source: *ast.Expr, pipe: Span) Error!?*ast.Expr {
        const kind = self.bufferAdapterKind(self.tok, self.lex) orelse return null;
        const start = self.tok.span;
        self.advance();
        self.advance();
        const member = self.tok.span;
        self.advance();
        if (self.tok.tag != .lparen) {
            if (kind == .bytes) return self.unsupported(pipe, "the `|>` operator");
            return self.newExpr(source.span.join(member), .{ .buffer_adapter = .{
                .source = source, .stage = start.join(member), .kind = if (kind == .json) .json_lines else .text_lines,
            } });
        }
        const args = try self.parseArgs(start);
        const stage = start.join(args.close);
        if (kind == .bytes) {
            const size = if (args.positional.len == 1 and args.named.len == 0)
                markStageSpread(args.positional[0], .size)
            else if (args.positional.len == 0 and args.named.len == 1 and std.mem.eql(u8, args.named[0].name, "size"))
                args.named[0].value
            else
                return self.unsupported(pipe, "the `|>` operator");
            const chunks = try self.newExpr(source.span.join(stage), .{ .buffer_adapter = .{
                .source = source, .stage = stage, .kind = .{ .bytes_chunks = size },
            } });
            return if (self.tok.tag == .lbracket or self.memberFollows()) self.parsePostfixOn(chunks, .all) else chunks;
        }
        return self.newExpr(source.span.join(stage), .{ .buffer_adapter = .{
            .source = source,
            .stage = stage,
            .kind = if (kind == .json) .json_lines else .text_lines,
            .invalid_arity = args.positional.len != 0 or args.named.len != 0,
        } });
    }

    fn parseTableStage(self: *Parser, source: *ast.Expr, operator: Span) Error!?*ast.Expr {
        if (!self.isIdent("table")) return null;
        var probe = self.lex;
        if (probe.next().tag != .dot) return null;
        const member = probe.next();
        if (member.tag != .ident or !std.mem.eql(u8, self.text(member.span), "print")) return null;
        const start = self.tok.span;
        self.advance();
        self.advance();
        self.advance();
        if (self.tok.tag != .lparen) {
            const bare = try self.newExpr(source.span.join(member.span), .{ .table_print = .{
                .source = source,
                .columns = null,
                .stage = start.join(member.span),
            } });
            return bare;
        }
        const args = try self.parseArgs(start);
        const columns = if (args.positional.len == 1 and args.named.len == 0 and args.positional[0].kind == .named_spread)
            markStageSpread(args.positional[0], .columns)
        else if (args.positional.len == 0 and args.named.len == 1 and std.mem.eql(u8, args.named[0].name, "columns"))
            args.named[0].value
        else if (args.positional.len == 0 and args.named.len == 0)
            null
        else
            return self.unsupported(operator, "the `|>` operator");
        const stage = start.join(args.close);
        const expression = try self.newExpr(source.span.join(stage), .{ .table_print = .{
            .source = source,
            .columns = columns,
            .stage = stage,
        } });
        return expression;
    }

    fn parseFoldStage(self: *Parser, source: *ast.Expr, pipe: Span) Error!?*ast.Expr {
        if (!self.isIdent("fold") and !self.isIdent("reduce")) return null;
        const stage = self.tok.span;
        self.advance();
        if (self.tok.tag != .lparen) return self.unsupported(pipe, "the `|>` operator");
        const args = try self.parseArgs(stage);
        const initial = if (args.positional.len == 1 and args.named.len == 0)
            markStageSpread(args.positional[0], .init)
        else if (args.positional.len == 0 and args.named.len == 1 and std.mem.eql(u8, args.named[0].name, "init"))
            args.named[0].value
        else
            return self.unsupported(pipe, "the `|>` operator");
        var probe = self.lex;
        const pair = self.tok.tag == .lbrace and pastLines(&probe).tag == .pipe and probe.next().tag == .ident and
            probe.next().tag == .comma and probe.next().tag == .ident and
            blk: { const end = probe.next().tag; break :blk end == .pipe or end == .comma; };
        if (self.tok.tag != .lbrace) return self.unsupported(pipe, "the `|>` operator");
        const saved_fold = self.fold_item;
        const saved_item = self.key_item;
        const saved_explicit = self.explicit_item;
        self.fold_item = true;
        self.key_item = null;
        self.explicit_item = null;
        defer {
            self.fold_item = saved_fold;
            self.key_item = saved_item;
            self.explicit_item = saved_explicit;
        }
        var parameters: [2]Span = undefined;
        var accumulator: []const u8 = undefined;
        var item: []const u8 = undefined;
        const body = if (!pair) blk: {
            var parameter: ?Span = null;
            self.block_param = &parameter;
            defer self.block_param = null;
            const prior_diagnostics = self.diags.items.items.len;
            const block = try self.parseBlock();
            if (self.diags.items.items.len != prior_diagnostics) return error.Reported;
            parameters = .{ parameter orelse stage, stage };
            accumulator = if (parameter) |name| self.text(name) else "\x00fold-accumulator";
            item = "\x00fold-item";
            break :blk block;
        } else blk: {
            const block = try self.parseBlockWithPair(&parameters);
            accumulator = self.text(parameters[0]);
            item = self.text(parameters[1]);
            break :blk block;
        };
        if (self.tok.tag == .dot) return self.unsupported(pipe, "the `|>` operator");
        return self.newExpr(source.span.join(body.span), .{ .fold_pipeline = .{
            .source = source, .initial = initial, .stage = stage.join(body.span),
            .accumulator = accumulator, .accumulator_span = parameters[0],
            .item = item, .item_span = parameters[1], .body = body,
        } });
    }

    fn stageSuffix(self: *Parser, name: []const u8) ?Span {
        var probe = self.lex;
        const minus = probe.next();
        if (minus.tag != .minus or minus.span.start != self.tok.span.end) return null;
        const suffix = probe.next();
        if (suffix.tag != .ident or suffix.span.start != minus.span.end or !std.mem.eql(u8, self.text(suffix.span), name)) return null;
        return suffix.span;
    }

    fn parseSortStage(self: *Parser, source: *ast.Expr, pipe: Span) Error!?*ast.Expr {
        if (!self.isIdent("sort")) return null;
        const by = self.stageSuffix("by");
        const name = if (by) |suffix| self.tok.span.join(suffix) else self.tok.span;
        self.advance();
        if (by != null) {
            self.advance();
            self.advance();
        }
        var end = name;
        var descending: ?*ast.Expr = null;
        var named_key: ?*ast.Expr = null;
        if (self.tok.tag == .lparen) {
            const args = try self.parseArgs(name);
            if (args.positional.len == 1 and args.named.len == 0 and args.positional[0].kind == .named_spread) {
                descending = markStageSpread(args.positional[0], .desc);
            } else {
                if (args.positional.len > @as(usize, @intFromBool(by != null))) return self.unsupported(pipe, "the `|>` operator");
                if (args.positional.len == 1) named_key = args.positional[0];
                for (args.named) |arg| {
                    const target = if (std.mem.eql(u8, arg.name, "desc"))
                        &descending
                    else if (by != null and std.mem.eql(u8, arg.name, "block"))
                        &named_key
                    else
                        return self.unsupported(pipe, "the `|>` operator");
                    if (target.* != null) {
                        const message = try self.diags.fmt("parameter `{s}` supplied more than once", .{arg.name});
                        return self.fail("check.stream-callable", message, arg.span, message);
                    }
                    target.* = arg.value;
                    if (target == &named_key and self.tok.tag == .lbrace) {
                        const message = "stage accepts either a block or a named callable";
                        return self.fail("check.stream-callable", message, arg.span, message);
                    }
                }
            }
            end = args.close;
        }
        const key = if (by != null) try self.parseKeyCallback(named_key, name, pipe, &end) else null;
        if (self.tok.tag == .dot or self.tok.tag == .minus) return self.unsupported(pipe, "the `|>` operator");
        const sorted = try self.newExpr(source.span.join(end), .{ .sort_pipeline = .{
            .source = source, .stage = name.join(end), .descending = descending, .key = key,
        } });
        return if (self.tok.tag == .lbracket) self.parsePostfixOn(sorted, .all) else sorted;
    }

    fn parseKeyCallback(self: *Parser, named: ?*ast.Expr, stage: Span, pipe: Span, end: *Span) Error!ast.KeyCallback {
        const binding = "\x00key-item";
        if (named) |callback| {
            if (self.tok.tag == .lbrace) return self.unsupported(pipe, "the `|>` operator");
            const call = try self.namedStageCall(callback, binding, pipe);
            return .{
                .binding = binding, .binding_span = stage, .named = callback,
                .body = try self.singleStatementBlock(try self.newStmt(call.span, .{ .expr = call })),
            };
        }
        if (self.startsStageValue(self.tok)) {
            const saved_item = self.key_item;
            const saved_explicit = self.explicit_item;
            const saved_used = self.item_used;
            const saved_fold = self.fold_item;
            const saved_depth = self.shorthand_pipeline_depth;
            self.key_item = binding;
            self.explicit_item = null;
            self.item_used = null;
            self.fold_item = false;
            self.shorthand_pipeline_depth = self.depth;
            defer {
                self.key_item = saved_item;
                self.explicit_item = saved_explicit;
                self.item_used = saved_used;
                self.fold_item = saved_fold;
                self.shorthand_pipeline_depth = saved_depth;
            }
            const value = try self.parseBinary(0);
            end.* = value.span;
            return .{
                .binding = binding, .binding_span = stage,
                .body = try self.singleStatementBlock(try self.newStmt(value.span, .{ .expr = value })),
            };
        }
        if (self.tok.tag != .lbrace) return self.unsupported(pipe, "the `|>` operator");
        var probe = self.lex;
        const first = pastLines(&probe);
        if (first.tag == .pipe) {
            const name = probe.next();
            const delimiter = probe.next();
            if (name.tag != .ident or (delimiter.tag != .pipe and delimiter.tag != .comma)) return self.unsupported(pipe, "the `|>` operator");
        }
        var parameter: ?Span = null;
        self.block_param = &parameter;
        const outer_item = self.key_item;
        const outer_explicit = self.explicit_item;
        const outer_used = self.item_used;
        const outer_fold = self.fold_item;
        const outer_header = self.stream_header;
        self.stream_header = true;
        self.key_item = if (first.tag == .pipe) null else binding;
        self.item_used = null;
        self.fold_item = false;
        var parameter_probe = self.lex;
        self.explicit_item = if (pastLines(&parameter_probe).tag == .pipe) self.text(parameter_probe.next().span) else null;
        defer {
            self.block_param = null;
            self.key_item = outer_item;
            self.explicit_item = outer_explicit;
            self.item_used = outer_used;
            self.fold_item = outer_fold;
            self.stream_header = outer_header;
        }
        const body = try self.parseBlock();
        end.* = body.span;
        return .{ .binding = if (parameter) |span| self.text(span) else binding, .binding_span = parameter orelse stage, .body = body };
    }

    fn parseCountStage(self: *Parser, source: *ast.Expr, pipe: Span) Error!?*ast.Expr {
        if (!self.isIdent("count")) return null;
        var probe = self.lex;
        if (probe.next().tag != .lbrace) return null;
        const start = self.tok.span;
        self.advance();
        var end = start;
        const key = try self.parseKeyCallback(null, start, pipe, &end);
        if (self.tok.tag == .dot) return self.unsupported(pipe, "the `|>` operator");
        return self.newExpr(source.span.join(end), .{ .count_pipeline = .{
            .source = source, .stage = start.join(end), .key = key,
        } });
    }

    fn parseKeyStage(self: *Parser, source: *ast.Expr, pipe: Span) Error!?*ast.Expr {
        const operator: ast.KeyStage = if (self.isIdent("group")) .group else if (self.isIdent("unique")) .unique else return null;
        const by = self.stageSuffix("by") orelse return null;
        const start = self.tok.span.join(by);
        self.advance();
        self.advance();
        self.advance();
        var end = start;
        const named = if (self.tok.tag == .lparen) blk: {
            const args = try self.parseArgs(start);
            end = args.close;
            if (args.positional.len == 1 and args.named.len == 0 and args.positional[0].kind != .named_spread) break :blk args.positional[0];
            if (args.positional.len == 0 and args.named.len == 1 and std.mem.eql(u8, args.named[0].name, "block")) break :blk args.named[0].value;
            return self.unsupported(pipe, "the `|>` operator");
        } else null;
        const key = try self.parseKeyCallback(named, start, pipe, &end);
        if (self.tok.tag == .dot) return self.unsupported(pipe, "the `|>` operator");
        return self.newExpr(source.span.join(end), .{ .key_pipeline = .{
            .source = source, .stage = start.join(end), .key = key, .operator = operator,
        } });
    }

    fn parseParallelStage(self: *Parser, source: *ast.Expr, pipe: Span) Error!?*ast.Expr {
        if (!self.isIdent("par")) return null;
        const map = self.stageSuffix("map") orelse return null;
        const start = self.tok.span.join(map);
        self.advance();
        self.advance();
        self.advance();
        var jobs: ?*ast.Expr = null;
        var settle: ?ast.NamedArg = null;
        if (self.tok.tag == .lparen) {
            const args = try self.parseArgs(start);
            if (args.positional.len == 1 and args.named.len == 0 and args.positional[0].kind == .named_spread) {
                jobs = markStageSpread(args.positional[0], .jobs);
            } else {
                if (args.positional.len != 0) return self.unsupported(pipe, "the `|>` operator");
                for (args.named) |argument| {
                    if (std.mem.eql(u8, argument.name, "jobs") and jobs == null) {
                        jobs = argument.value;
                    } else if (std.mem.eql(u8, argument.name, "settle") and settle == null) {
                        settle = argument;
                    } else return self.unsupported(pipe, "the `|>` operator");
                }
            }
        }
        var end = start;
        var callback = try self.parseKeyCallback(null, start, pipe, &end);
        if (self.tok.tag == .dot) return self.unsupported(pipe, "the `|>` operator");
        const stage = start.join(end);
        if (settle) |argument| if (argument.value.kind == .boolean and argument.value.kind.boolean) {
            const attempt = try self.newExpr(stage, .{ .recovery = callback.body });
            callback.body = try self.singleStatementBlock(try self.newStmt(stage, .{ .expr = attempt }));
        };
        const mapped = try self.newExpr(source.span.join(end), .{ .parallel_pipeline = .{
            .source = source, .stage = stage, .jobs = jobs, .callback = callback, .settle = settle,
        } });
        return if (self.tok.tag == .lbracket) self.parsePostfixOn(mapped, .all) else mapped;
    }

    fn isStreamStageName(namespace: []const u8, member: []const u8) bool {
        const stages = [_][2][]const u8{ .{ "table", "print" }, .{ "text", "lines" }, .{ "bytes", "chunks" }, .{ "json", "lines" }, .{ "json", "stream" } };
        for (stages) |stage| {
            if (std.mem.eql(u8, stage[0], namespace) and std.mem.eql(u8, stage[1], member)) return true;
        }
        return false;
    }

    fn parseValueCallPipeline(self: *Parser, input: *ast.Expr, operator: Span) Error!*ast.Expr {
        const stage = try self.parsePostfix();
        const target = if (stage.kind == .@"try") stage.kind.@"try" else stage;
        const positional, const named = switch (target.kind) {
            .call => |call| .{ call.args, call.named },
            .method => |method| .{ method.args, method.named },
            else => return self.unsupported(operator, "this value pipeline stage"),
        };
        const synthetic = "\x00pipeline-input";
        var count: usize = 0;
        var first_hole: ?Span = null;
        for (positional) |arg| {
            if (arg.kind == .name and std.mem.eql(u8, arg.kind.name, "_")) {
                arg.kind.name = synthetic;
                if (first_hole == null or arg.span.start < first_hole.?.start) first_hole = arg.span;
                count += 1;
            }
        }
        for (named) |arg| {
            if (arg.value.kind == .name and std.mem.eql(u8, arg.value.kind.name, "_")) {
                arg.value.kind.name = synthetic;
                if (first_hole == null or arg.value.span.start < first_hole.?.start) first_hole = arg.value.span;
                count += 1;
            }
        }
        if (count == 0 and target.kind == .call) {
            const call = target.kind.call;
            const receiver = try self.newExpr(operator, .{ .name = synthetic });
            target.kind = .{ .method = .{ .receiver = receiver, .name = call.callee, .name_span = call.callee_span, .args = call.args, .named = call.named } };
        } else if (count == 0 and target.kind == .method and target.kind.method.receiver.kind == .name) {
            const input_arg = try self.newExpr(operator, .{ .name = synthetic });
            target.kind.method.args = try std.mem.concat(self.arena, *ast.Expr, &.{ &.{input_arg}, target.kind.method.args });
        } else if (count > 1) return self.fail("parse.pipeline-hole", "a value pipeline call requires exactly one whole argument placeholder", first_hole.?, "place `_` as one positional argument or named argument value of the immediate call") else if (count != 1) return self.unsupported(operator, "this value pipeline placeholder");
        const binding = try self.newStmt(input.span, .{ .let = .{ .mutable = false, .constant = false, .pipeline_input = true, .name = synthetic, .name_span = operator, .ty = null, .value = input } });
        const tail = try self.newStmt(stage.span, .{ .expr = stage });
        const block = try self.arena.create(ast.Block);
        block.* = .{ .span = input.span.join(stage.span), .stmts = try self.arena.dupe(*ast.Stmt, &.{ binding, tail }) };
        return self.newExpr(block.span, .{ .block = block });
    }

    fn parseBinary(self: *Parser, min_level: u8) Error!*ast.Expr {
        var lhs = try self.parseUnary(.all);
        while (true) {
            self.continueLine();
            const symbolic = self.symbolicBooleanOperator();
            if (symbolic) |operator| {
                if (min_level > (if (operator.joined) operator.op.level() else 1)) return lhs;
                const word = if (operator.op == .@"or") "or" else "and";
                const spelling = if (operator.op == .@"or") "||" else "&&";
                const input = self.source.text;
                const before = operator.span.start == 0 or std.ascii.isWhitespace(input[operator.span.start - 1]);
                const after = operator.span.end == input.len or std.ascii.isWhitespace(input[operator.span.end]);
                const spaced = try self.diags.fmt("{s}{s}{s}", .{ if (before) "" else " ", word, if (after) "" else " " });
                try self.diags.add(.{
                    .code = "parse.unsupported-boolean-operator",
                    .message = try self.diags.fmt("unsupported operator '{s}': XSH boolean operators are the word forms '{s}'", .{ spelling, word }),
                    .span = operator.span,
                    .label = try self.diags.fmt("use '{s}' instead of '{s}'", .{ word, spelling }),
                    .help = try self.diags.fmt("replace with `{s}` -> {s}", .{ word, spaced }),
                    .fix_edit = .{ .span = operator.span, .replacement = spaced, .exact = true },
                });
                if (!operator.joined) return lhs;
            } else if (self.isIdent("then") and min_level <= 1) {
                try self.diags.add(.{
                    .code = "parse.unsupported-then",
                    .message = "the `then` keyword is not used in XSH",
                    .span = self.tok.span,
                    .label = "XSH `if`/`while`/`for` heads are followed directly by `{`, not `then`",
                });
                return lhs;
            }
            if (self.tok.tag == .pipe_gt) {
                if (self.shorthand_pipeline_depth != null and self.shorthand_pipeline_depth.? == self.depth) return lhs;
                if (min_level != 0) return lhs;
                const input = lhs;
                var structured_stage = true;
                defer if (structured_stage and input.kind == .paren) {
                    input.grouped_stage_input = true;
                };
                const operator = self.tok.span;
                self.advance();
                if (self.isIdent("count") and !(lhs.kind == .pipeline and (try self.leavingBlock(lhs.kind.pipeline.body)) != null)) {
                    var probe = self.lex;
                    if (probe.next().tag == .lparen) {
                        const name = self.tok.span;
                        self.advance();
                        const args = try self.parseArgs(name);
                        if (args.positional.len != 0 or args.named.len != 0) return self.unsupported(operator, "arguments to pipeline count");
                        lhs = try self.newExpr(lhs.span.join(args.close), .{ .method = .{
                            .receiver = lhs, .name = "len", .name_span = name, .args = &.{}, .pipeline_count = true,
                        } });
                        lhs = try self.stagePropagation(lhs);
                        continue;
                    }
                }
                const aggregate: ?ast.AggregateStage = if (self.isIdent("sum"))
                    .sum
                else if (self.isIdent("min"))
                    .min
                else if (self.isIdent("max"))
                    .max
                else if (self.isIdent("first"))
                    .first
                else if (self.isIdent("last"))
                    .last
                else
                    null;
                if (self.isIdent("collect") or aggregate != null) {
                    const name = self.tok.span;
                    self.advance();
                    const end = if (self.tok.tag == .lparen) blk: {
                        const args = try self.parseArgs(name);
                        if (args.positional.len != 0 or args.named.len != 0) {
                            if (aggregate == null) return self.fail("check.arity", "collect() accepts no arguments or block", name.join(args.close), "collect() accepts no arguments or block");
                            const description = if (aggregate) |stage| switch (stage) {
                                .sum => "arguments to pipeline sum",
                                .min => "arguments to pipeline min",
                                .max => "arguments to pipeline max",
                                .first => "arguments to pipeline first",
                                .last => "arguments to pipeline last",
                            } else "arguments to pipeline collect";
                            return self.unsupported(name.join(args.close), description);
                        }
                        break :blk args.close;
                    } else name;
                    const kind: ast.Expr.Kind = if (aggregate) |stage|
                        .{ .aggregate_pipeline = .{ .source = lhs, .stage = name.join(end), .operator = stage } }
                    else
                        .{ .collect_stream = lhs };
                    lhs = try self.newExpr(lhs.span.join(end), kind);
                    if (aggregate == null) {
                        lhs = try self.stagePropagation(lhs);
                    } else if ((self.tok.tag == .question and self.tok.span.start == end.end) or self.tok.tag == .lbracket or self.memberFollows()) {
                        lhs = try self.parsePostfixOn(lhs, .all);
                    }
                    continue;
                }
                if (try self.parseReduceStage(lhs, operator)) |reduced| {
                    lhs = reduced;
                    continue;
                }
                if (try self.parseBufferAdapter(lhs, operator)) |adapted| {
                    lhs = adapted;
                    continue;
                }
                if (try self.parseShapeStage(lhs, operator)) |shaped| {
                    lhs = shaped;
                    continue;
                }
                if (try self.parseFoldStage(lhs, operator)) |folded| {
                    lhs = try self.stagePropagation(folded);
                    continue;
                }
                if (try self.parseTableStage(lhs, operator)) |table| {
                    lhs = table;
                    continue;
                }
                if (try self.extendValuePipeline(lhs, operator)) {
                    if (lhs.kind.pipeline.suffix == .count) lhs = try self.stagePropagation(lhs);
                    continue;
                }
                if (self.isIdent("count")) {
                    var following = self.lex;
                    if (following.next().tag != .lbrace) {
                        const name = self.tok.span;
                        self.advance();
                        lhs = try self.newExpr(lhs.span.join(name), .{ .method = .{
                            .receiver = lhs, .name = "len", .name_span = name, .args = &.{}, .pipeline_count = true,
                        } });
                        lhs = try self.stagePropagation(lhs);
                        continue;
                    }
                }
                if (try self.parseSortStage(lhs, operator)) |sorted| {
                    lhs = try self.stagePropagation(sorted);
                    continue;
                }
                if (try self.parseCountStage(lhs, operator)) |counted| {
                    lhs = counted;
                    continue;
                }
                if (try self.parseKeyStage(lhs, operator)) |keyed| {
                    lhs = keyed;
                    continue;
                }
                if (try self.parseParallelStage(lhs, operator)) |parallel| {
                    lhs = parallel;
                    continue;
                }
                if (try self.parseItemStage(lhs, operator)) |item_stage| {
                    lhs = item_stage;
                    continue;
                }
                if (try self.parseCallbackShorthand(lhs, operator)) |mapped| {
                    lhs = mapped;
                    continue;
                }
                if (self.isIdent("take")) {
                    const name = self.tok.span;
                    self.advance();
                    if (self.tok.tag != .lparen) return self.unsupported(operator, "the `|>` operator");
                    const args = try self.parseArgs(name);
                    const limit = if (args.positional.len == 1 and args.named.len == 0)
                        markStageSpread(args.positional[0], .count)
                    else if (args.positional.len == 0 and args.named.len == 1 and std.mem.eql(u8, args.named[0].name, "count"))
                        args.named[0].value
                    else
                        return self.unsupported(operator, "the `|>` operator");
                    lhs = try self.newExpr(lhs.span.join(args.close), .{ .take_stream = .{ .source = lhs, .limit = limit, .stage = name.join(args.close) } });
                    if ((self.tok.tag == .question and self.tok.span.start == args.close.end) or self.tok.tag == .lbracket or self.tok.tag == .newline or self.memberFollows()) {
                        lhs = try self.parsePostfixOn(lhs, .all);
                    }
                    continue;
                }
                if (self.tok.tag == .ident) {
                    var probe = self.lex;
                    const after = probe.next();
                    if (after.tag == .lparen) {
                        structured_stage = false;
                        lhs = try self.parseValueCallPipeline(lhs, operator);
                        continue;
                    }
                    const member = probe.next();
                    if (after.tag == .dot and after.span.start == self.tok.span.end and member.tag == .ident and member.span.start == after.span.end and
                        probe.next().tag == .lparen and !isStreamStageName(self.text(self.tok.span), self.text(member.span)))
                    {
                        structured_stage = false;
                        lhs = try self.parseValueCallPipeline(lhs, operator);
                        continue;
                    }
                }
                const stage_start = self.tok.span;
                const selected: ValueBlockStage = if (self.isIdent("each")) .{ .stage = .each, .tokens = 1 } else
                    (self.valueStage(.lbrace) orelse return self.unsupported(operator, "the `|>` operator"));
                const stage = selected.stage;
                for (0..selected.tokens) |_| self.advance();
                var binding_span: ?Span = null;
                self.block_param = &binding_span;
                defer self.block_param = null;
                const body = blk: {
                    var probe = self.lex;
                    const saved_item = self.key_item;
                    const saved_explicit = self.explicit_item;
                    const saved_used = self.item_used;
                    const saved_fold = self.fold_item;
                    const saved_header = self.stream_header;
                    self.stream_header = true;
                    const explicit = pastLines(&probe).tag == .pipe;
                    self.key_item = if (explicit) null else "\x00stage-item";
                    self.explicit_item = if (explicit) self.text(probe.next().span) else null;
                    self.item_used = null;
                    self.fold_item = false;
                    defer {
                        self.key_item = saved_item;
                        self.explicit_item = saved_explicit;
                        self.item_used = saved_used;
                        self.fold_item = saved_fold;
                        self.stream_header = saved_header;
                    }
                    break :blk try self.parseBlock();
                };
                const binding = if (binding_span) |span| self.text(span) else "\x00stage-item";
                const span = lhs.span.join(body.span);
                lhs = try self.newExpr(span, .{ .pipeline = .{
                    .stage = stage,
                    .stage_span = stage_start.join(body.span),
                    .iterable = lhs,
                    .binding = binding,
                    .binding_span = binding_span orelse operator,
                    .body = body,
                } });
                if ((self.tok.tag == .question and self.tok.span.start == body.span.end) or self.tok.tag == .lbracket or self.memberFollows()) {
                    lhs = try self.parsePostfixOn(lhs, .all);
                }
                continue;
            }
            if (self.isIdent("is") and min_level <= ast.BinaryOp.eq.level()) {
                self.advance();
                while (self.tok.tag == .newline) self.advance();
                if (self.tok.tag == .lparen) {
                    lhs = try self.parseGroupedPatternTest(lhs);
                    continue;
                }
                if (self.tok.tag == .lbracket) {
                    const pattern = try self.parseListPattern(.test_only);
                    const yes = try self.newExpr(pattern.span, .{ .boolean = true });
                    const no = try self.newExpr(pattern.span, .{ .boolean = false });
                    const span = lhs.span.join(pattern.span);
                    const branch = try self.newStmt(span, .{ .if_let = .{
                        .pattern = .{ .list = pattern }, .name = null, .name_span = pattern.span, .value = lhs,
                        .then = try self.singleStatementBlock(try self.newStmt(pattern.span, .{ .expr = yes })),
                        .otherwise = try self.singleStatementBlock(try self.newStmt(pattern.span, .{ .expr = no })),
                        .pattern_test = true,
                    } });
                    lhs = try self.newExpr(span, .{ .if_let_expr = branch });
                    continue;
                }
                const pattern_start = self.tok.span;
                if (self.tok.tag == .fstring) {
                    const pattern = try self.parseTextPattern();
                    try self.rejectTextTestAlias(pattern.span);
                    try self.rejectPatternAlternation(pattern_start);
                    const arms = try self.arena.alloc(ast.ScalarMatchArm, 2);
                    arms[0] = .{ .pattern = null, .structural_pattern = .{ .text = pattern }, .value = try self.newExpr(pattern.span, .{ .boolean = true }) };
                    arms[1] = .{ .pattern = null, .wildcard = true, .value = try self.newExpr(pattern.span, .{ .boolean = false }) };
                    lhs = try self.newExpr(lhs.span.join(pattern.span), .{ .scalar_match = .{ .subject = lhs, .arms = arms, .pattern_condition = true, .pattern_test = true } });
                    continue;
                }
                if (self.tok.tag == .lbrace) {
                    const saved = self.snapshot();
                    var literals: std.ArrayList(ast.ErrorFieldLiteral) = .empty;
                    const fields = self.parseBindingFields(&literals) catch |err| {
                        if (err == error.OutOfMemory) return err;
                        self.restore(saved);
                        return self.unsupported(pattern_start, "this `is` pattern");
                    };
                    const span = pattern_start.join(fields.close);
                    try self.rejectPatternAlternation(pattern_start);
                    const before = self.diags.items.items.len;
                    try self.rejectPatternTestBindings(fields.fields);
                    if (self.diags.items.items.len != before) {
                        lhs = try self.newExpr(lhs.span.join(span), .{ .boolean = false });
                        continue;
                    }
                    if (fields.fields.len != 0 or literals.items.len == 0) return self.unsupported(span, "this `is` pattern");
                    const arms = try self.arena.alloc(ast.ScalarMatchArm, 2);
                    arms[0] = .{ .pattern = null, .structural_pattern = .{ .record = .{ .span = span, .fields = try literals.toOwnedSlice(self.arena) } }, .value = try self.newExpr(span, .{ .boolean = true }) };
                    arms[1] = .{ .pattern = null, .wildcard = true, .value = try self.newExpr(span, .{ .boolean = false }) };
                    lhs = try self.newExpr(lhs.span.join(span), .{ .scalar_match = .{ .subject = lhs, .arms = arms, .pattern_condition = true, .pattern_test = true } });
                    continue;
                }
                if (try self.parseResultPatternTest(lhs)) |test_expr| {
                    try self.rejectPatternAlternation(pattern_start);
                    lhs = test_expr;
                    continue;
                }
                if (self.tok.tag == .int or self.tok.tag == .number_other or self.tok.tag == .string or self.tok.tag == .minus or
                    (self.tok.tag == .string_other and std.mem.startsWith(u8, self.text(self.tok.span), "b\"")) or
                    self.isIdent("null") or self.isIdent("true") or self.isIdent("false"))
                {
                    const pattern = if (self.tok.tag == .minus) negative: {
                        const sign = self.tok.span;
                        self.advance();
                        if (self.tok.tag != .int and self.tok.tag != .number_other) return self.unsupported(sign, "this `is` pattern");
                        const literal = try self.parsePrimary();
                        break :negative try self.newExpr(sign.join(literal.span), .{ .unary = .{ .op = .neg, .operand = literal } });
                    } else try self.parsePrimary();
                    try self.rejectPatternAlternation(pattern_start);
                    const arms = try self.arena.alloc(ast.ScalarMatchArm, 2);
                    arms[0] = .{ .pattern = pattern, .value = try self.newExpr(pattern.span, .{ .boolean = true }) };
                    arms[1] = .{ .pattern = null, .wildcard = true, .value = try self.newExpr(pattern.span, .{ .boolean = false }) };
                    lhs = try self.newExpr(lhs.span.join(pattern.span), .{ .scalar_match = .{ .subject = lhs, .arms = arms, .pattern_condition = true, .pattern_test = true } });
                    continue;
                }
                if (self.tok.tag == .ident and !self.isIdent("Ok") and !self.isIdent("Err") and blk: {
                    var probe = self.lex;
                    const next = probe.next();
                    if (next.tag == .lparen) break :blk true;
                    if (next.tag != .dot or probe.next().tag != .ident) break :blk false;
                    const suffix = probe.next();
                    break :blk suffix.tag == .lparen or suffix.tag == .dot;
                }) {
                    const pattern = pattern: {
                        const saved = self.field_before_block;
                        defer self.field_before_block = saved;
                        self.field_before_block = true;
                        break :pattern try self.parsePostfix();
                    };
                    try self.rejectPatternAlternation(pattern_start);
                    const arms = try self.arena.alloc(ast.ScalarMatchArm, 2);
                    arms[0] = .{ .pattern = pattern, .value = try self.newExpr(pattern.span, .{ .boolean = true }) };
                    arms[1] = .{ .pattern = null, .wildcard = true, .value = try self.newExpr(pattern.span, .{ .boolean = false }) };
                    lhs = try self.newExpr(lhs.span.join(pattern.span), .{ .scalar_match = .{ .subject = lhs, .arms = arms, .pattern_condition = true, .pattern_test = true } });
                    continue;
                }
                if (try self.parseErrorVariantTest(lhs)) |test_expr| {
                    try self.rejectPatternAlternation(pattern_start);
                    lhs = test_expr;
                    continue;
                }
                if (self.tok.tag != .ident) return self.unsupported(self.tok.span, "this `is` pattern");
                if (isKeyword(self.text(self.tok.span))) {
                    const word = self.text(self.tok.span);
                    const message = try self.diags.fmt("expected pattern, found reserved word `{s}`", .{word});
                    const label = try self.diags.fmt("`{s}` is reserved and cannot be used as a name; rename it, for example `{s}_value`", .{ word, word });
                    return self.fail("parse.expected-pattern", message, self.tok.span, label);
                }
                if (!std.ascii.isUpper(self.text(self.tok.span)[0])) {
                    var probe = self.lex;
                    if (probe.next().tag == .dot) {
                        const member = probe.next();
                        if (member.tag != .ident or !std.ascii.isUpper(self.text(member.span)[0])) return self.unsupported(self.tok.span, "this `is` pattern");
                    }
                }
                const ty = try self.parseType();
                if (self.tok.tag == .lparen or self.tok.tag == .pipe) return self.unsupported(self.tok.span, "this `is` pattern");
                if (self.isIdent("as")) {
                    self.advance();
                    const alias = try self.expect(.ident, "a pattern alias");
                    const span = ty.span.join(alias.span);
                    const message = "pattern tests cannot contain aliases";
                    try self.diags.add(.{ .code = "check.pattern-test-binding", .message = message, .span = span, .label = message });
                    if (std.mem.eql(u8, self.text(ty.span), ty.name) and std.ascii.isUpper(ty.name[0])) {
                        const binding = try self.diags.fmt("`{s}` would bind a new name that matches anything; write `is {s}` for an error facet, `Family.{s}` for a variant, or a lowercase name to bind", .{ ty.name, ty.name, ty.name });
                        try self.diags.add(.{ .code = "check.pattern-capitalized-binding", .message = binding, .span = ty.span, .label = binding });
                    }
                    lhs = try self.newExpr(lhs.span.join(span), .{ .boolean = false });
                    continue;
                }
                lhs = try self.newExpr(lhs.span.join(ty.span), .{ .is_type = .{ .value = lhs, .ty = ty } });
                continue;
            }
            if (self.atomic_binding_at == self.tok.span.start) return lhs;
            if (self.isIdent("as") and min_level <= ast.BinaryOp.mul.level() + 1) {
                const operator = self.tok.span;
                self.advance();
                const target = try self.parseType();
                const span = lhs.span.join(target.span);
                if (target.module == null and target.args.len == 0 and !target.optional and target.callable_type == null) {
                    if (std.mem.eql(u8, target.name, "Path")) {
                        lhs = try self.newExpr(span, .{ .path_conversion = lhs });
                        continue;
                    }
                    if (std.mem.eql(u8, target.name, "Str")) {
                        lhs = try self.newExpr(span, .{ .text_conversion = lhs });
                        continue;
                    }
                }
                const parsed = try self.newExpr(span, .{ .method = .{
                    .receiver = lhs,
                    .name = if (std.mem.eql(u8, target.name, "Int")) "parse_int" else if (std.mem.eql(u8, target.name, "UInt")) "parse_uint" else if (std.mem.eql(u8, target.name, "Float")) "parse_float" else "",
                    .name_span = operator.join(target.span),
                    .args = &.{},
                    .conversion = true,
                    .conversion_target = target,
                } });
                lhs = try self.newExpr(span, .{ .@"try" = parsed });
                continue;
            }
            var membership: ?ast.BinaryOp = null;
            if (self.isIdent("in")) membership = .in;
            if (self.isIdent("not")) {
                var probe = self.lex;
                const next = probe.next();
                if (next.tag == .ident and std.mem.eql(u8, self.source.slice(next.span), "in")) membership = .not_in;
            }
            if (membership == null and (self.isIdent("as") or self.isIdent("is") or self.isIdent("not"))) {
                const what = try self.diags.fmt("the `{s}` operator", .{self.text(self.tok.span)});
                return self.unsupported(self.tok.span, what);
            }
            const integer_division = try self.unsupportedIntegerDivision();
            const op = if (symbolic) |operator| operator.op else if (integer_division != null) .div else membership orelse self.binaryOp() orelse return lhs;
            const level = op.level();
            if (level < min_level) return lhs;
            var op_span = integer_division orelse self.tok.span;
            const second_slash = integer_division != null and self.tok.tag == .slash;
            self.advance();
            if (second_slash) self.advance();
            if (op == .not_in) {
                op_span = op_span.join(self.tok.span);
                self.advance();
            }
            self.skipNewlines();
            // `??` is right-associative.
            const rhs = if (op == .fallback)
                (try self.parseTransferFallback()) orelse try self.parseBinary(level)
            else
                try self.parseBinary(level + 1);
            const span = lhs.span.join(rhs.span);
            if (op.isOrdering()) {
                if (orderingOperand(lhs)) |inner| return self.chain(inner, op, rhs, span);
            }
            lhs = try self.newExpr(span, .{ .binary = .{ .op = op, .op_span = op_span, .lhs = lhs, .rhs = rhs } });
            if (op.isEquality() or op.isOrdering()) {
                if (mixedComparison(lhs)) {
                    return self.fail(
                        "parse.mixed-comparison",
                        "group ordering comparisons explicitly when mixing equality, membership, or pattern tests",
                        lhs.span,
                        "add parentheses around the intended comparison",
                    );
                }
            }
        }
    }

    fn chain(self: *Parser, first: *ast.Expr, op: ast.BinaryOp, last: *ast.Expr, span: Span) Error!*ast.Expr {
        const b = first.kind.binary;
        var parts: std.ArrayList([]const u8) = .empty;
        var plain_middle = true;
        var left = b.rhs;
        var right = last;
        var operator = op;
        try parts.append(self.arena, try self.diags.fmt("{s} {s} {s}", .{
            comparisonOperandText(self.source, b.lhs), b.op.text(), comparisonOperandText(self.source, left),
        }));
        while (true) {
            const middle = comparisonOperandText(self.source, left);
            for (middle) |byte| {
                if (!std.ascii.isAlphanumeric(byte) and byte != '_' and byte != '.') plain_middle = false;
            }
            try parts.append(self.arena, try self.diags.fmt("{s} {s} {s}", .{
                middle, operator.text(), comparisonOperandText(self.source, right),
            }));
            self.continueLine();
            const next_operator = self.binaryOp() orelse break;
            if (!next_operator.isOrdering()) break;
            self.advance();
            self.skipNewlines();
            left = right;
            right = try self.parseBinary(next_operator.level() + 1);
            operator = next_operator;
        }
        const note = if (plain_middle)
            try self.diags.fmt("write `{s}`", .{try std.mem.join(self.arena, " and ", parts.items)})
        else
            "bind each middle operand with `let` so it is evaluated once, then write `a < b and b < c` with the bound names";
        try self.diags.add(.{
            .code = "parse.comparison-chain",
            .message = "an ordering chain is written as comparisons joined by `and`",
            .span = span.join(right.span),
            .label = "this chain compares more than two operands",
            .note = note,
        });
        return error.Reported;
    }

    const Postfix = enum { all, before_try, command_argument, command_word };

    fn parseUnary(self: *Parser, postfix: Postfix) Error!*ast.Expr {
        const start = self.tok.span;
        const not_prefix = self.isIdent("not");
        const op: ?ast.UnaryOp = switch (self.tok.tag) {
            .bang => .not,
            .minus => .neg,
            else => if (not_prefix) .not else null,
        };
        if (op) |unary| {
            try self.enter(start);
            defer self.leave();
            self.advance();
            // `not` takes the whole comparison, as it does where it is an operator.
            const operand = if (not_prefix) try self.parseBinary(ast.BinaryOp.@"and".level() + 1) else try self.parseUnary(postfix);
            if (not_prefix) {
                const written = std.mem.trim(u8, self.text(operand.span), " \t\r\n");
                const loose = switch (operand.kind) {
                    .binary, .path_conversion, .text_conversion, .is_type => true,
                    .@"try" => |converted| converted.kind == .method and converted.kind.method.conversion,
                    .scalar_match => |match| match.pattern_test,
                    .method => |method| method.conversion,
                    else => false,
                };
                const negated = try if (loose) self.diags.fmt("!({s})", .{written}) else self.diags.fmt("!{s}", .{written});
                const help = try self.diags.fmt("write `{s}`", .{negated});
                const finding: diag.Diagnostic = .{
                    .code = "parse.not-prefix",
                    .message = try self.diags.fmt("`not` is not a prefix operator; negate with `{s}`", .{negated}),
                    .span = start,
                    .label = "XSH negates with `!`; `not` only appears in `not in`",
                    .help = help,
                };
                const gap = std.mem.trim(u8, self.source.text[start.end..operand.span.start], " \t\r\n");
                try self.diags.add(if (gap.len != 0) finding else try self.diags.withEdit(self.source, finding, help, .{ .span = start.join(operand.span), .replacement = negated, .exact = true }));
            }
            return self.newExpr(start.join(operand.span), .{ .unary = .{ .op = unary, .operand = operand } });
        }
        return self.parsePostfixOn(try self.parsePrimary(), postfix);
    }

    /// A `(` after a space still calls, except in a run option's value.
    fn spacedCallOpens(self: *const Parser) bool {
        return !self.run_option_value;
    }

    fn dottedStatementHead(self: *const Parser, receiver: *const ast.Expr) bool {
        if (self.statement_head != receiver.span.start) return false;
        var e = receiver;
        while (e.kind == .field) e = e.kind.field.target;
        return e.kind == .name;
    }

    fn memberFollows(self: *const Parser) bool {
        if (self.tok.tag != .dot) return false;
        var probe = self.lex;
        const name = probe.next();
        return name.tag == .ident and name.span.start == self.tok.span.end;
    }

    fn parsePostfix(self: *Parser) Error!*ast.Expr {
        return self.parsePostfixOn(try self.parsePrimary(), .all);
    }

    fn commandWordEnds(self: *const Parser, c: u8, mode: CommandScan) bool {
        return commandWordEnd(c, mode) or (c == ',' and self.endsMatchArmBody());
    }

    fn endsMatchArmBody(self: *const Parser) bool {
        const body = self.match_arm_body orelse return false;
        return body.block_depth == self.block_depth and body.bracket_depth == self.bracket_depth;
    }

    fn startsMatchArmOnNextLine(self: *Parser, probe_start: lexer.Lexer) bool {
        const body = self.match_arm_body orelse return false;
        if (body.block_depth != self.block_depth or body.bracket_depth != self.bracket_depth) return false;
        var probe = probe_start;
        var depth: u32 = 0;
        while (true) switch (probe.next().tag) {
            .lparen, .lbracket, .lbrace => depth += 1,
            .rparen, .rbracket, .rbrace => if (depth == 0) return false else {
                depth -= 1;
            },
            .fat_arrow => if (depth == 0) return true,
            .newline => if (depth == 0) return false,
            .eof => return false,
            else => {},
        };
    }

    /// Whether no `.name` on a later line belongs to `e`: a command ends with its
    /// line, and a name that begins a statement is one.
    fn endsWithLine(self: *const Parser, e: *const ast.Expr) bool {
        if (self.command_word == e.span.start) return true;
        const inner = if (e.kind == .@"try") e.kind.@"try" else e;
        return inner.kind == .run_capture or (e.kind == .name and self.statement_head == e.span.start);
    }

    fn parsePostfixOn(self: *Parser, primary: *ast.Expr, postfix: Postfix) Error!*ast.Expr {
        var e = primary;
        while (true) {
            if (self.tok.tag == .newline and !self.endsWithLine(e)) {
                // Blank lines and comment lines may stand before the member.
                var probe = self.lex;
                const dot = pastLines(&probe);
                if (dot.tag == .dot) {
                    const name = probe.next();
                    if (name.tag == .ident and name.span.start == dot.span.end) {
                        if (self.startsMatchArmOnNextLine(probe)) return e;
                        self.skipNewlines();
                    }
                }
            }
            switch (self.tok.tag) {
                .lparen => {
                    if (e.kind == .variant) {
                        const args = try self.parseArgs(e.span);
                        e = try self.newExpr(e.span.join(args.close), .{ .variant_payload = .{
                            .name = e.kind.variant,
                            .args = args.positional,
                            .named = args.named,
                        } });
                        continue;
                    }
                    if (e.kind == .index or ((e.kind == .call or e.kind == .method) and self.tok.span.start == e.span.end)) {
                        const start = self.tok.span;
                        const args = try self.parseArgs(e.span);
                        e = try self.newExpr(e.span.join(args.close), .{ .method = .{
                            .receiver = e,
                            .name = "",
                            .name_span = start,
                            .args = args.positional,
                            .named = args.named,
                            .indexed_call = true,
                        } });
                        continue;
                    }
                    return e;
                },
                .dot => {
                    if ((postfix == .command_argument or postfix == .command_word) and self.tok.span.start != e.span.end) return e;
                    var dot_probe = self.lex;
                    if ((self.bracket_depth > 0 or self.index_recovery) and dot_probe.next().tag == .dot) return e;
                    const dot = self.tok.span;
                    self.advance();
                    if (self.tok.tag != .ident) return self.fail("parse.expected-ident", "expected field name after `.`", self.tok.span, "expected field name after `.`");
                    if (self.tok.span.start != dot.end) return self.unsupported(dot, "this suffix");
                    const name_span = self.tok.span;
                    self.advance();
                    if (self.tok.tag != .lparen or (self.tok.span.start != name_span.end and (!self.spacedCallOpens() or self.dottedStatementHead(e)))) {
                        e = try self.newExpr(e.span.join(name_span), .{ .field = .{ .target = e, .name = self.text(name_span), .name_span = name_span } });
                        if (self.tok.tag == .lbrace and !self.field_before_block) {
                            if (e.kind.field.target.kind != .name or !std.mem.eql(u8, e.kind.field.target.kind.name, "process") or !std.mem.eql(u8, e.kind.field.name, "command"))
                                return self.unsupported(self.tok.span, "a block after a field");
                            const block = try self.parseBlock();
                            try self.diags.add(.{
                                .code = "parse.builder-block",
                                .message = "a command plan is built with `process.command_argv`",
                                .span = block.span,
                                .label = "a builder block is not a call argument",
                                .secondary = try self.arena.dupe(diag.Secondary, &.{.{ .span = e.span, .label = "this call takes no block" }}),
                                .note = "write `process.command_argv(target, [target, args...], cwd: p\"dir\", timeout: 5s)`: the words of `run` are the target and the argv list, and each `name = value` field is a named argument",
                            });
                        }
                        continue;
                    }
                    if (ast.SchemaPolicy.fromMethod(self.text(name_span)) != null) {
                        var probe = self.lex;
                        var first = probe.next();
                        while (first.tag == .newline) first = probe.next();
                        if (first.tag == .ident and probe.next().tag == .lbracket) {
                            if (std.mem.eql(u8, self.text(first.span), "Result") and !std.mem.eql(u8, self.text(name_span), "require")) return self.unsupported(first.span, "a generic schema argument");
                            // A schema application is a type even when every
                            // nested constructor takes just one argument.
                            self.advance();
                            self.skipNewlines();
                            const ty = try self.parseType();
                            const argument = try self.newExpr(ty.span, .{ .schema_type = ty });
                            self.skipNewlines();
                            const close = try self.expect(.rparen, "`)` after require schema");
                            const positional = try self.arena.alloc(*ast.Expr, 1);
                            positional[0] = argument;
                            e = try self.newExpr(e.span.join(close.span), .{ .method = .{
                                .receiver = e,
                                .name = self.text(name_span),
                                .name_span = name_span,
                                .args = positional,
                            } });
                            continue;
                        }
                    }
                    const name = self.text(name_span);
                    const codec_schema = e.kind == .name and std.mem.eql(u8, e.kind.name, "codec") and eqlAny(name, &.{ "decode_as", "read_as" });
                    const args = if (codec_schema)
                        try self.parseCodecSchemaArgs(name_span, if (std.mem.eql(u8, name, "read_as")) "path" else "text")
                    else if (e.kind == .name and std.mem.eql(u8, e.kind.name, "json") and std.mem.eql(u8, name, "schema"))
                        try self.parseSchemaArg(name_span)
                    else
                        try self.parseArgs(name_span);
                    if (e.kind == .@"try" and e.propagation_span != null) e.guarded_method_span = e.span.join(args.close);
                    e = try self.newExpr(e.span.join(args.close), .{ .method = .{
                        .receiver = e,
                        .name = self.text(name_span),
                        .name_span = name_span,
                        .args = args.positional,
                        .named = args.named,
                    } });
                },
                .question => {
                    if (postfix == .before_try) return e;
                    if (postfix == .command_argument) {
                        var probe = self.lex;
                        const next = probe.next();
                        if (self.tok.span.start != e.span.end or next.span.start != self.tok.span.end or
                            (next.tag != .dot and next.tag != .lbracket)) return e;
                    }
                    const mark = self.tok.span;
                    self.advance();
                    if (mark.start == e.span.end and self.tok.span.start == mark.end) {
                        if (self.tok.tag == .lbracket) {
                            // A capturing run propagates command failure itself.
                            // Index the success value after the explicit hop.
                            var receiver = e;
                            while (receiver.kind == .paren) receiver = receiver.kind.paren;
                            if (receiver.kind == .run_capture and !receiver.kind.run_capture.captured and receiver.kind.run_capture.form != .status) {
                                e = try self.newExpr(e.span.join(mark), .{ .@"try" = e });
                                e = try self.parseIndexSuffix(e, .direct);
                                continue;
                            }
                            e = try self.parseIndexSuffix(e, .guarded);
                            continue;
                        }
                        if (self.tok.tag == .dot) {
                            var probe = self.lex;
                            const member = probe.next();
                            const after = probe.next();
                            if (member.tag == .ident and after.tag == .lparen and after.span.start == member.span.end) {
                                const receiver_span = e.span;
                                e = try self.newExpr(e.span.join(mark), .{ .@"try" = e });
                                const name = self.text(member.span);
                                if (ast.SchemaPolicy.fromMethod(name) == null) {
                                    e.propagation_span = receiver_span;
                                }
                                continue;
                            }
                            const dot = self.tok.span;
                            self.advance();
                            if (self.tok.tag != .ident) return self.fail("parse.expected-ident", "expected field name after `.`", self.tok.span, "expected field name after `.`");
                            if (self.tok.span.start != dot.end) return self.unsupported(dot, "this suffix");
                            const name = self.tok.span;
                            self.advance();
                            e = try self.newExpr(e.span.join(name), .{ .field = .{ .target = e, .name = self.text(name), .name_span = name, .access = .guarded } });
                            continue;
                        }
                    }
                    e = try self.newExpr(e.span.join(mark), .{ .@"try" = e });
                },
                .lbracket => {
                    if (self.tok.span.start != e.span.end) return self.unsupported(self.tok.span, "this suffix");
                    e = try self.parseIndexSuffix(e, .direct);
                },
                else => return e,
            }
        }
    }

    fn parseIndexSuffix(self: *Parser, target: *ast.Expr, access: ast.SelectorAccess) Error!*ast.Expr {
        try self.enter(self.tok.span);
        defer self.leave();
        self.advance();
        const bounds: struct { index: ?*ast.Expr, end: ?*ast.Expr, slice: bool } = bounds: {
            self.bracket_depth += 1;
            defer self.bracket_depth -= 1;
            const index: ?*ast.Expr = if (self.tok.tag == .dotdot) null else try self.parseExpr();
            if (self.tok.tag == .dotdot) {
                self.advance();
                const end: ?*ast.Expr = if (self.tok.tag == .rbracket) null else try self.parseExpr();
                break :bounds .{ .index = index, .end = end, .slice = true };
            }
            break :bounds .{ .index = index, .end = @as(?*ast.Expr, null), .slice = false };
        };
        const close = if (self.tok.tag == .rbracket) blk: {
            const span = self.tok.span;
            self.advance();
            break :blk span;
        } else blk: {
            const message = "expected `]` after index expression";
            try self.diags.add(.{ .code = "parse.expected-token", .message = message, .span = self.tok.span, .label = message });
            self.index_recovery = true;
            break :blk if (bounds.end orelse bounds.index) |end| end.span else target.span;
        };
        if (bounds.slice) return self.newExpr(target.span.join(close), .{ .slice = .{ .target = target, .start = bounds.index, .end = bounds.end, .access = access } });
        return self.newExpr(target.span.join(close), .{ .index = .{ .target = target, .index = bounds.index.?, .access = access } });
    }

    const BraceForm = enum { record, set, block };

    fn nextBraceToken(probe: *lexer.Lexer) Token {
        var token = probe.next();
        while (token.tag == .newline) token = probe.next();
        return token;
    }

    fn braceForm(self: *Parser) BraceForm {
        var probe = self.lex;
        const first = nextBraceToken(&probe);
        if (first.tag == .rbrace or first.tag == .dotdot) return .record;
        if (first.tag == .lbracket) {
            var depth: usize = 1;
            while (depth != 0) {
                const token = probe.next();
                switch (token.tag) {
                    .lbracket => depth += 1,
                    .rbracket => depth -= 1,
                    .eof => return .block,
                    else => {},
                }
            }
            if (nextBraceToken(&probe).tag == .colon) return .record;
        } else if (first.tag == .ident or self.quotedRecordField(first)) {
            var next = nextBraceToken(&probe);
            var dotted = false;
            while (next.tag == .dot) {
                const label = probe.next();
                if (label.tag != .ident) break;
                dotted = true;
                next = nextBraceToken(&probe);
            }
            if (next.tag == .colon) return .record;
            const block_only = first.tag == .ident and eqlAny(self.text(first.span), &.{ "true", "false", "null", "return", "break", "continue" });
            if (first.tag == .ident and !dotted and !block_only and (next.tag == .comma or next.tag == .rbrace)) {
                while (next.tag == .comma) {
                    const field = nextBraceToken(&probe);
                    next = nextBraceToken(&probe);
                    if (next.tag == .colon) break;
                    switch (field.tag) {
                        .string, .string_other, .fstring, .int, .number_other, .invalid_octal, .lparen, .minus, .bang => return .set,
                        .ident => if (eqlAny(self.text(field.span), &.{ "true", "false", "null" })) return .set,
                        else => break,
                    }
                }
                return .record;
            }
        }
        return if (self.braceStartsSet(first)) .set else .block;
    }

    fn braceStartsShorthand(self: *const Parser) bool {
        var probe = self.lex;
        if (nextBraceToken(&probe).tag != .ident) return false;
        const next = nextBraceToken(&probe);
        return next.tag == .comma or next.tag == .rbrace;
    }

    fn braceStartsSet(self: *Parser, first: Token) bool {
        var probe = self.lex;
        var token = nextBraceToken(&probe);
        if (first.tag == .ident) {
            const word = self.text(first.span);
            if (!eqlAny(word, &.{ "true", "false", "null", "not", "if", "match" })) {
                if (isKeyword(word)) return false;
                var following = probe;
                const next = nextBraceToken(&following);
                const expression = switch (next.tag) {
                    .lparen, .lbracket, .dot, .question => next.span.start == first.span.end,
                    .minus => blk: {
                        const after = following.next();
                        break :blk next.span.start == first.span.end or after.span.start != next.span.end;
                    },
                    .plus, .star, .slash, .percent, .eqeq, .neq, .lt, .le, .gt, .ge, .qq, .pipe, .amp => true,
                    .ident => eqlAny(self.text(next.span), &.{ "and", "or", "not", "in", "is", "as", "for" }),
                    else => false,
                };
                if (!expression) return false;
                if (next.tag == .dot) {
                    var last = first;
                    var part = next;
                    var members = following;
                    while (part.tag == .dot and part.span.start == last.span.end) {
                        const name = members.next();
                        if (name.tag != .ident) break;
                        last = name;
                        part = members.next();
                    }
                    if (last.span.start != first.span.start and part.span.start != last.span.end) {
                        const command_argument = switch (part.tag) {
                            .newline, .semicolon, .rbrace, .eof, .pipe_gt, .plus, .minus, .star, .slash, .percent, .eqeq, .neq, .lt, .le, .gt, .ge, .qq => false,
                            .ident => !eqlAny(self.text(part.span), &.{ "and", "or", "not", "in", "is", "as", "when", "unless", "for" }),
                            else => true,
                        };
                        if (command_argument) return false;
                    }
                }
            }
        } else switch (first.tag) {
            .string, .string_other, .fstring, .int, .number_other, .invalid_octal, .lparen, .minus, .bang => {},
            else => return false,
        }
        var depth: usize = 0;
        var previous: Token = .{ .tag = .eof, .span = first.span };
        while (true) {
            switch (token.tag) {
                .lparen, .lbracket, .lbrace => depth += 1,
                .rparen, .rbracket, .rbrace => {
                    if (depth == 0) return false;
                    depth -= 1;
                },
                .comma => if (depth == 0) return true,
                .ident => if (depth == 0 and token.span.start != first.span.start and std.mem.eql(u8, self.text(token.span), "for")) return true,
                .semicolon, .eq => if (depth == 0) return false,
                .eof => return false,
                .newline => if (depth == 0) {
                    const next = nextBraceToken(&probe);
                    if (next.tag == .comma or (next.tag == .ident and std.mem.eql(u8, self.text(next.span), "for"))) return true;
                    const continues = switch (previous.tag) {
                        .plus, .minus, .star, .slash, .percent, .eqeq, .neq, .lt, .le, .gt, .ge, .qq, .pipe, .amp, .backslash => true,
                        .ident => eqlAny(self.text(previous.span), &.{ "and", "or", "not", "in", "is", "as" }),
                        else => false,
                    };
                    const next_continues = switch (next.tag) {
                        .plus, .star, .percent, .eqeq, .neq, .lt, .le, .gt, .ge, .qq => true,
                        .ident => eqlAny(self.text(next.span), &.{ "and", "or", "in", "is", "as" }),
                        else => false,
                    };
                    if (!continues and !next_continues) return false;
                    token = next;
                    continue;
                },
                else => {},
            }
            if (token.tag != .newline) previous = token;
            token = probe.next();
        }
    }

    /// XSH reports a set literal or comprehension with the `set.from` call
    /// that replaces it.
    fn setLiteral(self: *Parser) Error {
        const open = self.tok.span;
        self.advance();
        const saved_depth = self.bracket_depth;
        defer self.bracket_depth = saved_depth;
        self.bracket_depth += 1;
        self.skipNewlines();
        const first = try self.parseExpr();
        return self.rejectSetLiteral(open, first.span);
    }

    fn rejectSetLiteral(self: *Parser, open: Span, entry: Span) Error {
        var depth: usize = 0;
        while (self.tok.tag != .eof) : (self.advance()) {
            switch (self.tok.tag) {
                .lparen, .lbracket, .lbrace => depth += 1,
                .rparen, .rbracket => depth -|= 1,
                .rbrace => {
                    if (depth == 0) break;
                    depth -= 1;
                },
                else => {},
            }
        }
        const braces = open.join(self.tok.span);
        const written = self.text(braces);
        const inner = std.mem.trim(u8, written[1 .. written.len - @intFromBool(self.tok.tag == .rbrace)], " \t\r\n");
        const secondary = try self.arena.dupe(diag.Secondary, &.{.{ .span = entry, .label = "this entry is a value, not a field" }});
        try self.diags.add(.{
            .code = "parse.set-literal",
            .message = "a set is built with `set.from` over a list",
            .span = braces,
            .label = "braces hold fields, never set elements",
            .secondary = secondary,
            .note = try self.diags.fmt("write `set.from([{s}])`", .{inner}),
        });
        return error.Reported;
    }

    fn parseRecord(self: *Parser) Error!*ast.Expr {
        const open = self.tok.span;
        try self.enter(open);
        defer self.leave();
        self.advance();
        const saved_depth = self.bracket_depth;
        defer self.bracket_depth = saved_depth;
        self.bracket_depth += 1;
        self.skipNewlines();

        var fields: std.ArrayList(ast.RecordField) = .empty;
        var spread_entries: ?std.ArrayList(ast.RecordEntry) = null;
        var map_entries: ?std.ArrayList(ast.MapEntry) = null;
        var dotted = false;
        while (self.tok.tag != .rbrace) {
            if (self.tok.tag == .lbracket) {
                if (dotted) return self.unsupported(self.tok.span, "computed keys in a record update");
                if (map_entries == null) {
                    map_entries = .empty;
                    if (spread_entries) |entries| {
                        for (entries.items) |entry| switch (entry) {
                            .field => |field| try map_entries.?.append(self.arena, .{ .field = field }),
                            .spread => |spread| try map_entries.?.append(self.arena, .{ .spread = .{ .value = spread.value, .span = spread.span } }),
                        };
                    } else for (fields.items) |field| try map_entries.?.append(self.arena, .{ .field = field });
                }
                const start = self.tok.span;
                self.advance();
                const key = try self.parseExpr();
                _ = try self.expect(.rbracket, "`]`");
                _ = try self.expect(.colon, "`:`");
                const value = try self.parseExpr();
                try map_entries.?.append(self.arena, .{ .pair = .{ .key = key, .value = value, .span = start.join(value.span) } });
                self.skipNewlines();
                if (self.isIdent("for")) {
                    if (map_entries.?.items.len != 1) return self.unsupported(self.tok.span, "map comprehensions with earlier entries");
                    return self.parseMapComprehension(open, key, value);
                }
            } else if (self.tok.tag == .dotdot) {
                const start = self.tok.span;
                self.advance();
                try self.lastSpreadDot();
                const value = try self.parseExpr();
                if (map_entries) |*entries| {
                    try entries.append(self.arena, .{ .spread = .{ .value = value, .span = start.join(value.span) } });
                } else {
                    if (spread_entries == null) {
                        spread_entries = .empty;
                        for (fields.items) |field| try spread_entries.?.append(self.arena, .{ .field = field });
                    }
                    try spread_entries.?.append(self.arena, .{ .spread = .{ .value = value, .span = start.join(value.span) } });
                }
            } else {
                const field = try self.parseRecordField(open);
                dotted = dotted or field.path_tail.len != 0;
                if (map_entries) |*entries| {
                    if (field.path_tail.len != 0) return self.unsupported(field.span, "a dotted map key");
                    try entries.append(self.arena, .{ .field = field });
                } else if (spread_entries) |*entries| {
                    try entries.append(self.arena, .{ .field = field });
                } else {
                    try fields.append(self.arena, field);
                }
            }
            self.skipNewlines();
            if (self.isIdent("for")) {
                if (map_entries != null or spread_entries != null or fields.items.len != 1) return self.unsupported(self.tok.span, "map comprehensions with earlier entries");
                const field = fields.items[0];
                if (self.text(field.name_span)[0] == '"') return self.unsupported(field.name_span, "quoted map comprehension keys");
                var key = try self.newExpr(field.name_span, .{ .name = field.name });
                for (field.path_tail, field.path_spans) |name, name_span| {
                    key = try self.newExpr(key.span.join(name_span), .{ .field = .{ .target = key, .name = name, .name_span = name_span } });
                }
                return self.parseMapComprehension(open, key, field.value);
            }
            if (self.tok.tag == .comma) {
                self.advance();
                self.skipNewlines();
                continue;
            }
            if (self.tok.tag != .rbrace) return self.fail("parse.expected-token", "expected `}`", self.tok.span, "expected `}`");
        }
        const close = self.tok.span;
        self.bracket_depth = saved_depth;
        self.advance();
        if (map_entries) |*entries| return self.newExpr(open.join(close), .{ .map = try entries.toOwnedSlice(self.arena) });
        if (dotted) {
            var entries = spread_entries orelse blk: {
                var named: std.ArrayList(ast.RecordEntry) = .empty;
                for (fields.items) |field| try named.append(self.arena, .{ .field = field });
                break :blk named;
            };
            return self.newExpr(open.join(close), .{ .record_update = try entries.toOwnedSlice(self.arena) });
        }
        if (spread_entries) |*entries| return self.newExpr(open.join(close), .{ .record_spread = try entries.toOwnedSlice(self.arena) });
        return self.newExpr(open.join(close), .{ .record = try fields.toOwnedSlice(self.arena) });
    }

    fn quotedRecordField(self: *const Parser, token: Token) bool {
        return token.tag == .string or (token.tag == .string_other and std.mem.startsWith(u8, self.source.slice(token.span), "r\""));
    }

    fn parseRecordField(self: *Parser, open: Span) Error!ast.RecordField {
        const quoted = self.quotedRecordField(self.tok);
        if (!quoted and self.tok.tag != .ident) return self.unsupported(self.tok.span, "this record or map literal");
        const name_span = self.tok.span;
        const name = if (self.tok.tag == .string_other)
            try self.stringLiteralContent(name_span, true)
        else if (quoted) blk: {
            var buffer: std.ArrayList(u8) = .empty;
            try self.decodeString(&buffer, .{ .start = name_span.start + 1, .end = name_span.end - 1 });
            break :blk try buffer.toOwnedSlice(self.arena);
        } else self.text(name_span);
        self.advance();
        var path_tail: std.ArrayList([]const u8) = .empty;
        var path_spans: std.ArrayList(Span) = .empty;
        while (self.tok.tag == .dot) {
            self.advance();
            const field = try self.expect(.ident, "a field name");
            try path_tail.append(self.arena, self.text(field.span));
            try path_spans.append(self.arena, field.span);
        }
        const value = if (self.tok.tag == .colon) blk: {
            self.advance();
            self.skipNewlines();
            break :blk try self.parseExpr();
        } else if (!quoted and path_tail.items.len == 0 and (self.tok.tag == .comma or self.tok.tag == .rbrace)) blk: {
            if (eqlAny(name, &.{ "true", "false", "null" })) return self.rejectSetLiteral(open, name_span);
            if (isKeyword(name)) try self.keywordLabelBinding(name_span);
            const shorthand = try self.newExpr(name_span, .{ .name = self.text(name_span) });
            shorthand.shorthand_span = name_span;
            break :blk shorthand;
        } else return self.unsupported(name_span, "this record or map literal");
        if (quoted and path_tail.items.len == 0 and isIdentText(name)) {
            const note = if (std.mem.indexOfScalar(u8, self.text(name_span.join(value.span)), '\n') != null)
                try self.diags.fmt("write `{s}:`", .{name})
            else
                try self.diags.fmt("write `{s}: {s}`", .{ name, self.text(value.span) });
            const rule = try self.diags.fmt("the rule: a label that is an identifier is written bare and still names the key \"{s}\"; quotes are only for labels that are not identifiers, such as `\"a-b\": 1`", .{name});
            try self.diags.add(try self.diags.withEdit(self.source, .{
                .code = "parse.quoted-field-label",
                .message = "a field label that is an identifier is written without quotes",
                .span = name_span,
                .label = "write the label bare",
                .note = note,
                .additional_notes = try self.arena.dupe([]const u8, &.{rule}),
            }, "write the label bare", .{ .span = name_span, .replacement = name, .exact = true }));
        }
        return .{ .name = name, .path_tail = try path_tail.toOwnedSlice(self.arena), .path_spans = try path_spans.toOwnedSlice(self.arena), .name_span = name_span, .value = value, .span = name_span.join(value.span) };
    }

    fn parseList(self: *Parser) Error!*ast.Expr {
        const open = self.tok.span;
        try self.enter(open);
        defer self.leave();
        self.advance();
        self.bracket_depth += 1;
        self.skipNewlines();
        var items: std.ArrayList(*ast.Expr) = .empty;
        while (self.tok.tag != .rbracket and self.tok.tag != .eof) {
            if (self.tok.tag == .dotdot) return self.unsupported(self.tok.span, "list splicing");
            if (self.tok.tag == .at) {
                const start = self.tok.span;
                self.advance();
                const operand = try self.parseExpr();
                try items.append(self.arena, try self.newExpr(start.join(operand.span), .{ .spread = operand }));
            } else {
                try items.append(self.arena, try self.parseExpr());
            }
            self.skipNewlines();
            if (self.isIdent("for")) {
                if (items.items.len != 1 or items.items[0].kind == .spread) return self.unsupported(self.tok.span, "this comprehension");
                return self.parseListComprehension(open, items.items[0]);
            }
            if (self.tok.tag == .comma) {
                self.advance();
                self.skipNewlines();
                continue;
            }
            break;
        }
        self.bracket_depth -= 1;
        const previous = if (items.items.len > 0) items.items[items.items.len - 1].span else open;
        const close = try self.expectClosing(.rbracket, "`]` after list", previous);
        return self.newExpr(open.join(close), .{ .list = try items.toOwnedSlice(self.arena) });
    }

    fn parseListComprehension(self: *Parser, open: Span, item: *ast.Expr) Error!*ast.Expr {
        if (item.kind == .paren) item.grouped_stage_input = true;
        return self.parseComprehension(open, item, .rbracket);
    }

    fn parseMapComprehension(self: *Parser, open: Span, key: *ast.Expr, value: *ast.Expr) Error!*ast.Expr {
        if (value.kind == .paren) value.grouped_stage_input = true;
        const fields = try self.arena.dupe(ast.RecordField, &.{
            .{ .name = "key", .name_span = key.span, .value = key, .span = key.span },
            .{ .name = "value", .name_span = value.span, .value = value, .span = value.span },
        });
        const item = try self.newExpr(key.span.join(value.span), .{ .record = fields });
        const rows = try self.parseComprehension(open, item, .rbrace);
        return self.newExpr(rows.span, .{ .map_collect = rows });
    }

    fn parseComprehension(self: *Parser, open: Span, item: *ast.Expr, close_tag: Tag) Error!*ast.Expr {
        const Clause = union(enum) {
            iteration: struct { binding: ast.ForBinding, iterable: *ast.Expr, span: Span },
            filter: *ast.Expr,
        };
        var clauses: std.ArrayList(Clause) = .empty;
        while (self.isIdent("for") or self.isIdent("if")) {
            const iteration = self.isIdent("for");
            const clause = self.tok.span;
            self.advance();
            if (iteration) {
                const binding = try self.parseForBinding();
                if (!self.isIdent("in")) return self.unsupported(self.tok.span, "this comprehension");
                self.advance();
                const iterable = try self.parseExpr();
                try clauses.append(self.arena, .{ .iteration = .{ .binding = binding, .iterable = iterable, .span = clause.join(iterable.span) } });
            } else {
                try clauses.append(self.arena, .{ .filter = try self.parseExpr() });
            }
            self.skipNewlines();
        }
        if (close_tag == .rbrace and self.tok.tag != .rbrace) return self.unsupported(self.tok.span, "this comprehension");
        self.bracket_depth -= 1;
        const close = if (close_tag == .rbracket) blk: {
            const previous = switch (clauses.items[clauses.items.len - 1]) {
                .iteration => |clause| clause.iterable.span,
                .filter => |filter| filter.span,
            };
            break :blk try self.expectClosing(.rbracket, "`]` after list comprehension", previous);
        } else blk: {
            const span = self.tok.span;
            self.advance();
            break :blk span;
        };
        const yield_stmt = try self.newStmt(item.span, .{ .yield = .{ .value = item, .splice = false } });
        const comprehension: ast.Comprehension = if (close_tag == .rbrace) .map else .list;
        var inner = try self.arena.create(ast.Block);
        inner.* = .{ .span = item.span, .stmts = try self.arena.dupe(*ast.Stmt, &.{yield_stmt}) };
        var index = clauses.items.len;
        while (index > 0) {
            index -= 1;
            const stmt = switch (clauses.items[index]) {
                .iteration => |loop| try self.newStmt(open.join(close), .{ .@"for" = .{ .binding = loop.binding, .iterable = loop.iterable, .body = inner, .comprehension = comprehension, .clause = loop.span } }),
                .filter => |cond| try self.newStmt(open.join(close), .{ .@"if" = .{ .cond = cond, .then = inner, .otherwise = null, .comprehension_filter = comprehension } }),
            };
            const body = try self.arena.create(ast.Block);
            body.* = .{ .span = open.join(close), .stmts = try self.arena.dupe(*ast.Stmt, &.{stmt}) };
            inner = body;
        }
        inner.comprehension = true;
        return self.newExpr(open.join(close), .{ .collect = inner });
    }

    /// A `|` after a pattern test is not a set operator; alternatives are
    /// grouped as `(P | Q)`. Reports from the first alternative to the last.
    fn parseGroupedPatternTest(self: *Parser, subject: *ast.Expr) Error!*ast.Expr {
        const open = self.tok.span;
        self.advance();
        const depth = self.bracket_depth;
        self.bracket_depth += 1;
        defer self.bracket_depth = depth;
        var arms: std.ArrayList(ast.ScalarMatchArm) = .empty;
        var rejected_alias = false;
        while (true) {
            self.skipNewlines();
            if (self.tok.tag == .lbracket) {
                const list = try self.parseListPattern(.test_only);
                const yes = try self.newExpr(list.span, .{ .boolean = true });
                try arms.append(self.arena, .{ .pattern = null, .structural_pattern = .{ .list = list }, .value = yes });
            } else if (self.tok.tag == .fstring) {
                const pattern_text = try self.parseTextPattern();
                try self.rejectTextTestAlias(pattern_text.span);
                const yes = try self.newExpr(pattern_text.span, .{ .boolean = true });
                try arms.append(self.arena, .{ .pattern = null, .structural_pattern = .{ .text = pattern_text }, .value = yes });
            } else if ((self.tok.tag == .ident and eqlAny(self.text(self.tok.span), &.{ "Int", "Float", "UInt", "Bool", "Str", "Bytes", "Duration", "Path", "RelPath", "List" })) or (self.isIdent("_") and blk: {
                var probe = self.lex;
                const after = probe.next();
                break :blk after.tag == .ident and std.mem.eql(u8, self.text(after.span), "is");
            })) {
                if (self.isIdent("_")) {
                    self.advance();
                    self.advance();
                }
                const ty = try self.parseType();
                try arms.append(self.arena, .{ .pattern = null, .type_pattern = ty, .value = try self.newExpr(ty.span, .{ .boolean = true }) });
            } else {
                const pattern = try self.parseUnary(.all);
                // A simple written literal inside the grouped pattern test
                // may have an invalid alias. Report each authored alias before
                // discarding this rejected pattern; never publish its arms.
                const simple = switch (pattern.kind) {
                    .int, .string => true,
                    .unary => |unary| unary.op == .neg and unary.operand.kind == .int,
                    else => false,
                };
                if (simple and try self.reportPatternTestAlias(pattern.span)) rejected_alias = true;
                const yes = try self.newExpr(pattern.span, .{ .boolean = true });
                try arms.append(self.arena, .{ .pattern = pattern, .value = yes });
            }
            self.skipNewlines();
            if (self.tok.tag != .pipe) break;
            self.advance();
        }
        if (arms.items.len < 2 and !rejected_alias) return self.unsupported(open, "this grouped `is` pattern");
        self.bracket_depth = depth;
        const end = (try self.expect(.rparen, "`)`")).span;
        if (rejected_alias) return error.Reported;
        try arms.append(self.arena, .{ .pattern = null, .wildcard = true, .value = try self.newExpr(end, .{ .boolean = false }) });
        return self.newExpr(subject.span.join(end), .{ .scalar_match = .{
            .subject = subject, .arms = try arms.toOwnedSlice(self.arena), .pattern_condition = true, .pattern_test = true,
        } });
    }

    fn parseErrorVariantTest(self: *Parser, value: *ast.Expr) Error!?*ast.Expr {
        var probe = self.lex;
        if (self.tok.tag == .dot) {
            const variant = probe.next();
            if (variant.tag != .ident or !std.ascii.isUpper(self.text(variant.span)[0])) return null;
        } else {
            if (self.tok.tag != .ident or !std.ascii.isUpper(self.text(self.tok.span)[0])) return null;
            if (probe.next().tag != .dot or probe.next().tag != .ident) return null;
            var brace = probe;
            if (brace.next().tag != .lbrace or !self.patternTestBraceIsPayload(brace)) return null;
        }
        const saved = self.field_before_block;
        const saved_item = self.key_item;
        const saved_explicit = self.explicit_item;
        self.field_before_block = true;
        if (self.tok.tag == .dot) {
            self.key_item = null;
            self.explicit_item = null;
        }
        const head = try self.parsePostfix();
        self.field_before_block = saved;
        self.key_item = saved_item;
        self.explicit_item = saved_explicit;
        if (head.kind != .variant and head.kind != .variant_payload and head.kind != .field) return self.unsupported(head.span, "this `is` pattern");
        var literals: std.ArrayList(ast.ErrorFieldLiteral) = .empty;
        var fields: ?[]const ast.BindingField = null;
        var end = head.span;
        if (self.tok.tag == .lbrace and (!self.field_before_block or self.patternTestBraceIsPayload(self.lex))) {
            const parsed = try self.parseBindingFields(&literals);
            try self.rejectPatternTestBindings(parsed.fields);
            fields = parsed.fields;
            end = parsed.close;
        }
        const pattern = try self.newExpr(head.span.join(end), head.kind);
        const arms = try self.arena.alloc(ast.ScalarMatchArm, 2);
        arms[0] = .{ .pattern = pattern, .error_fields = fields, .error_literals = try literals.toOwnedSlice(self.arena), .value = try self.newExpr(pattern.span, .{ .boolean = true }) };
        arms[1] = .{ .pattern = null, .wildcard = true, .value = try self.newExpr(pattern.span, .{ .boolean = false }) };
        const tested = try self.newExpr(value.span.join(pattern.span), .{ .scalar_match = .{ .subject = value, .arms = arms, .pattern_condition = true, .pattern_test = true } });
        return tested;
    }

    fn patternTestBraceIsPayload(self: *const Parser, after_brace: lexer.Lexer) bool {
        if (!self.field_before_block) return true;
        var probe = after_brace;
        var field = probe.next();
        while (field.tag == .newline) field = probe.next();
        return switch (field.tag) {
            .ident => probe.next().tag == .colon,
            .dotdot => true,
            .rbrace => switch (probe.next().tag) {
                .lbrace, .comma => true,
                else => false,
            },
            else => false,
        };
    }

    fn rejectPatternAlternation(self: *Parser, start: Span) Error!void {
        if (self.tok.tag != .pipe) return;
        var end = start;
        while (self.tok.tag == .pipe) {
            self.advance();
            end = (try self.parsePostfix()).span;
        }
        return self.fail("parse.pattern-test-alternation", "group alternatives in a pattern test", start.join(end), "write `(P | Q)`");
    }

    const ListPatternContext = union(enum) { test_only, conditional: Span, match_arm };

    fn parseListPattern(self: *Parser, context: ListPatternContext) Error!ast.ListPattern {
        try self.enter(self.tok.span);
        defer self.leave();
        const open = (try self.expect(.lbracket, "`[`")).span;
        var elements: std.ArrayList(ast.ListPattern.Element) = .empty;
        var rest = false;
        var tail: @FieldType(ast.ListPattern, "tail") = null;
        self.skipNewlines();
        while (self.tok.tag != .rbracket) {
            if (self.tok.tag == .dotdot) {
                rest = true;
                const dots = self.tok.span;
                self.advance();
                self.skipNewlines();
                if (self.hyphenatedName()) |span| {
                    return self.fail("parse.expected-ident", "expected rest binding", span, "expected rest binding");
                }
                if (self.tok.tag == .ident) {
                    if (!self.isIdent("_")) {
                        if (isKeyword(self.text(self.tok.span))) return self.unsupported(self.tok.span, "this list pattern binding");
                        tail = .{ .name = self.tok.span, .pattern = dots.join(self.tok.span) };
                    }
                    self.advance();
                }
                self.skipNewlines();
                if (self.tok.tag == .comma) {
                    self.advance();
                    self.skipNewlines();
                    if (self.tok.tag != .rbracket) {
                        const message = "list rest must occur once, at the end";
                        const bad: Span = if (self.tok.tag == .dotdot)
                            .{ .start = self.tok.span.start, .end = self.tok.span.start + 1 }
                        else self.tok.span;
                        return self.fail("parse.list-pattern-rest", message, bad, message);
                    }
                }
                break;
            }
            const element = try self.parseListPatternElement(context);
            try elements.append(self.arena, element);
            self.skipNewlines();
            if (self.tok.tag != .comma) break;
            self.advance();
            self.skipNewlines();
        }
        self.skipNewlines();
        const close = (try self.expect(.rbracket, "`]`")).span;
        var pattern: ast.ListPattern = .{ .conditional = if (context == .conditional) context.conditional else null, .elements = try elements.toOwnedSlice(self.arena), .rest = rest, .tail = tail, .span = open.join(close) };
        if (context != .match_arm) pattern.alias = try self.parseListNodeAlias(&pattern.span, context);
        return pattern;
    }

    fn parseListNodeAlias(self: *Parser, at: *Span, context: ListPatternContext) Error!?Span {
        if (!self.isIdent("as")) return null;
        self.advance();
        const alias = try self.parsePatternAlias();
        at.* = at.join(alias.span);
        if (context == .test_only) {
            const message = "pattern tests cannot contain aliases";
            return self.fail("check.pattern-test-binding", message, at.*, message);
        }
        return alias.span;
    }

    fn parseListPatternElement(self: *Parser, context: ListPatternContext) Error!ast.ListPattern.Element {
        if (self.tok.tag == .lbracket) {
            var pattern = try self.parseListPattern(context);
            if (context == .match_arm) pattern.alias = try self.parseListNodeAlias(&pattern.span, context);
            return .{ .list = pattern };
        }
        if (self.tok.tag == .lbrace) return .{ .record = try self.parseListRecordPattern(context) };
        if (self.tok.tag == .lparen) {
            self.advance();
            self.skipNewlines();
            if (!self.startsListPatternLiteral()) return self.unsupported(self.tok.span, "this grouped list pattern element");
            const literals = try self.parseListPatternLiterals(false);
            self.skipNewlines();
            _ = try self.expect(.rparen, "`)`");
            return .{ .literals = literals };
        }
        if (self.isIdent("Ok") or self.isIdent("Err")) {
            const side: @FieldType(ast.ResultConstructor, "side") = if (self.isIdent("Ok")) .ok else .err;
            const start = self.tok.span;
            self.advance();
            if (self.tok.tag != .lparen) return self.unsupported(start, "this list pattern element");
            self.advance();
            const name = self.tok.span;
            const discard = self.isIdent("_");
            if (self.tok.tag != .ident or (!discard and (isKeyword(self.text(name)) or self.capitalized(name)))) {
                return self.unsupported(name, "this list pattern binding");
            }
            self.advance();
            const close_result = (try self.expect(.rparen, "`)`")).span;
            return .{ .result = .{ .constructor = .{ .side = side, .span = start.join(close_result) }, .binding = if (discard) null else name } };
        }
        if (self.startsListPatternLiteral()) return .{ .literals = try self.parseListPatternLiterals(context == .test_only) };
        if (self.tok.tag == .ident) {
            const name = self.tok.span;
            const discard = self.isIdent("_");
            if (!discard and (isKeyword(self.text(name)) or self.capitalized(name))) return self.unsupported(name, "this list pattern binding");
            self.advance();
            if (self.isIdent("is")) {
                self.advance();
                const ty = try self.parseType();
                return .{ .typed = .{ .span = name.join(ty.span), .ty = ty, .binding = if (discard) null else name } };
            }
            return if (discard) .discard else .{ .binding = name };
        }
        return self.unsupported(self.tok.span, "this list pattern element");
    }

    fn parseListRecordPattern(self: *Parser, context: ListPatternContext) Error!ast.ListPattern.RecordPattern {
        try self.enter(self.tok.span);
        defer self.leave();
        const open = (try self.expect(.lbrace, "`{`")).span;
        var fields: std.ArrayList(ast.ListPattern.RecordPattern.Field) = .empty;
        self.skipNewlines();
        while (self.tok.tag != .rbrace) {
            if (self.tok.tag == .dotdot) {
                self.advance();
                self.skipNewlines();
                if (self.tok.tag != .comma) break;
                self.advance();
                self.skipNewlines();
                continue;
            }
            const name_span = (try self.expect(.ident, "field name")).span;
            const name = self.text(name_span);
            var element: ast.ListPattern.Element = .{ .binding = name_span };
            var end = name_span;
            if (self.tok.tag == .colon) {
                self.advance();
                self.skipNewlines();
                const value_span = self.tok.span;
                element = try self.parseListPatternElement(context);
                end = switch (element) {
                    .binding => |span| span,
                    .result => |result| result.constructor.span,
                    .typed => |typed| typed.span,
                    .list => |list| list.span,
                    .record => |record| record.span,
                    .literals => |literals| literals[literals.len - 1].span,
                    .discard => value_span,
                };
            } else if (isKeyword(name)) {
                try self.keywordLabelBinding(name_span);
                return error.Reported;
            }
            try fields.append(self.arena, .{ .name = name, .span = name_span.join(end), .element = element });
            self.skipNewlines();
            if (self.tok.tag != .comma) break;
            self.advance();
            self.skipNewlines();
        }
        const close = (try self.expect(.rbrace, record_pattern_close)).span;
        var pattern: ast.ListPattern.RecordPattern = .{ .span = open.join(close), .fields = try fields.toOwnedSlice(self.arena) };
        pattern.alias = try self.parseListNodeAlias(&pattern.span, context);
        return pattern;
    }

    fn startsListPatternLiteral(self: *Parser) bool {
        return switch (self.tok.tag) {
            .int, .number_other, .minus, .string => true,
            .string_other => std.mem.startsWith(u8, self.text(self.tok.span), "b\""),
            .ident => self.isIdent("true") or self.isIdent("false") or self.isIdent("null"),
            else => false,
        };
    }

    fn parseListPatternLiteral(self: *Parser) Error!*ast.Expr {
        if (self.tok.tag != .minus) return self.parsePrimary();
        const sign = self.tok.span;
        self.advance();
        if (self.tok.tag != .int and self.tok.tag != .number_other) return self.unsupported(sign, "this list pattern element");
        const literal = try self.parsePrimary();
        return self.newExpr(sign.join(literal.span), .{ .unary = .{ .op = .neg, .operand = literal } });
    }

    /// `"a" | "b"` as one element; pattern tests require grouping.
    fn parseListPatternLiterals(self: *Parser, one: bool) Error![]const *ast.Expr {
        var literals: std.ArrayList(*ast.Expr) = .empty;
        try literals.append(self.arena, try self.parseListPatternLiteral());
        while (self.tok.tag == .pipe) {
            self.advance();
            self.skipNewlines();
            if (!self.startsListPatternLiteral()) return self.unsupported(self.tok.span, "this list pattern element");
            try literals.append(self.arena, try self.parseListPatternLiteral());
        }
        if (one and literals.items.len > 1) {
            const message = "group alternatives in a pattern test";
            return self.fail("check.pattern-test-alternation", message, literals.items[0].span.join(literals.items[literals.items.len - 1].span), message);
        }
        return literals.toOwnedSlice(self.arena);
    }

    fn literalRecordPattern(expr: *const ast.Expr) bool {
        return switch (expr.kind) {
            .record => |fields| for (fields) |field| {
                if (field.path_tail.len != 0 or !literalRecordPattern(field.value)) break false;
            } else true,
            .int, .string, .boolean, .null => true,
            else => false,
        };
    }

    fn parseResultPatternTest(self: *Parser, value: *ast.Expr) Error!?*ast.Expr {
        const ok = self.isIdent("Ok");
        if (!ok and !self.isIdent("Err")) return null;
        const start = self.tok.span;
        var probe = self.lex;
        if (probe.next().tag != .lparen) {
            self.advance();
            return self.newExpr(value.span.join(start), .{ .is_result = .{
                .value = value, .payload = if (ok) .{ .ok = null } else .{ .err = null }, .pattern = start, .bare = true,
            } });
        }
        const payload = probe.next();
        const bool_literal = payload.tag == .ident and eqlAny(self.text(payload.span), &.{ "true", "false" });
        const null_literal = payload.tag == .ident and std.mem.eql(u8, self.text(payload.span), "null");
        const ok_literal = ok and (payload.tag == .int or payload.tag == .number_other or payload.tag == .string or bool_literal or null_literal or
            (payload.tag == .string_other and std.mem.startsWith(u8, self.text(payload.span), "b\"")));
        const negative_literal = ok and payload.tag == .minus and blk: {
            const magnitude = probe.next();
            break :blk (magnitude.tag == .int or magnitude.tag == .number_other) and probe.next().tag == .rparen;
        };
        if (((!ok and payload.tag == .string) or ok_literal) and probe.next().tag == .rparen) {
            self.advance();
            self.advance();
            const literal = try self.parsePrimary();
            const close = try self.expect(.rparen, "`)`");
            return self.newExpr(value.span.join(close.span), .{ .is_result = .{
                .value = value, .payload = if (ok) .{ .ok = null } else .{ .err = null }, .pattern = start.join(close.span), .literal = literal,
            } });
        }
        if (negative_literal) {
            const sign = payload.span;
            self.advance();
            self.advance();
            self.advance();
            const operand = try self.parsePrimary();
            const literal = try self.newExpr(sign.join(operand.span), .{ .unary = .{ .op = .neg, .operand = operand } });
            const close = try self.expect(.rparen, "`)`");
            return self.newExpr(value.span.join(close.span), .{ .is_result = .{
                .value = value, .payload = .{ .ok = null }, .pattern = start.join(close.span), .literal = literal,
            } });
        }
        if (!ok and payload.tag == .dot) return self.parseInferredErrorPatternTest(value, start, payload.span, probe);
        if (ok and payload.tag == .lbrace) {
            self.advance();
            self.advance();
            const literal = try self.parsePrimary();
            if (!literalRecordPattern(literal)) return self.unsupported(literal.span, "this `is` pattern");
            const close = try self.expect(.rparen, "`)`");
            return self.newExpr(value.span.join(close.span), .{ .is_result = .{
                .value = value, .payload = .{ .ok = null }, .pattern = start.join(close.span), .literal = literal,
            } });
        }
        if (payload.tag != .ident) return null;
        if (!ok and std.mem.eql(u8, self.text(payload.span), "is")) {
            const pattern = try self.parseFacetResultPattern(value);
            return pattern;
        }
        const after_payload = probe.next();
        if (ok and after_payload.tag == .dot) {
            const member = probe.next();
            if (member.tag != .ident or !std.ascii.isUpper(self.text(member.span)[0]) or probe.next().tag != .rparen) return null;
            self.advance();
            self.advance();
            const literal = try self.parsePostfix();
            const close = try self.expect(.rparen, "`)`");
            return self.newExpr(value.span.join(close.span), .{ .is_result = .{
                .value = value, .payload = .{ .ok = null }, .pattern = start.join(close.span), .literal = literal,
            } });
        }
        if (!ok and after_payload.tag == .dot) {
            var qualified = probe;
            const first_member = qualified.next();
            var valid = first_member.tag == .ident and std.ascii.isUpper(self.text(first_member.span)[0]);
            if (valid) {
                const next = qualified.next();
                if (next.tag == .dot) {
                    const second_member = qualified.next();
                    const close = qualified.next();
                    valid = second_member.tag == .ident and std.ascii.isUpper(self.text(second_member.span)[0]) and (close.tag == .rparen or close.tag == .lbrace);
                } else {
                    valid = next.tag == .rparen or next.tag == .lbrace;
                }
            }
            if (valid) {
                self.advance();
                self.advance();
                const saved_field_before_block = self.field_before_block;
                self.field_before_block = true;
                const head = try self.parsePostfix();
                self.field_before_block = saved_field_before_block;
                var literals: std.ArrayList(ast.ErrorFieldLiteral) = .empty;
                if (self.tok.tag == .lbrace and self.patternTestBraceIsPayload(self.lex)) {
                    const fields = try self.parseBindingFields(&literals);
                    try self.rejectPatternTestBindings(fields.fields);
                }
                const close = try self.expect(.rparen, "`)`");
                var parts: [3][]const u8 = undefined;
                var part_count: usize = 0;
                var cursor = head;
                while (cursor.kind == .field) {
                    if (part_count == parts.len) return self.unsupported(head.span, "this `is` pattern");
                    parts[part_count] = cursor.kind.field.name;
                    part_count += 1;
                    cursor = cursor.kind.field.target;
                }
                if (cursor.kind != .name or part_count == parts.len) return self.unsupported(head.span, "this `is` pattern");
                parts[part_count] = cursor.kind.name;
                part_count += 1;
                const module = if (part_count == 3) parts[2] else null;
                const family = parts[1];
                const variant = parts[0];
                return self.newExpr(value.span.join(close.span), .{ .result_match = .{
                    .value = value,
                    .qualifier = if (head.kind == .field) head.kind.field.target.span else null,
                    .module = module,
                    .family = family,
                    .variant = variant,
                    .fields = &.{},
                    .literals = try literals.toOwnedSlice(self.arena),
                    .failure = try self.newExpr(start, .{ .boolean = true }),
                    .otherwise = try self.newExpr(start, .{ .boolean = false }),
                } });
            }
        }
        if (after_payload.tag == .ident and std.mem.eql(u8, self.text(after_payload.span), "is")) {
            self.lex = probe;
            self.advance();
            const tested = try self.parseResultPayloadTypeTest(value, start, ok, payload.span);
            return tested;
        }
        if (ok and after_payload.tag == .lparen and eqlAny(self.text(payload.span), &.{ "Ok", "Err" })) {
            const discard = probe.next();
            if (discard.tag != .ident or !std.mem.eql(u8, self.text(discard.span), "_") or probe.next().tag != .rparen) return null;
            const close = probe.next();
            if (close.tag != .rparen) return null;
            self.lex = probe;
            self.advance();
            return self.newExpr(value.span.join(close.span), .{ .is_result = .{
                .value = value, .payload = .{ .ok = null }, .pattern = start.join(close.span),
                .nested_ok = std.mem.eql(u8, self.text(payload.span), "Ok"),
            } });
        }
        if (after_payload.tag == .rparen) {
            const name = self.text(payload.span);
            if (std.ascii.isUpper(name[0]) or eqlAny(name, &.{ "true", "false", "null" })) return null;
            self.lex = probe;
            self.advance();
            const binding = if (std.mem.eql(u8, name, "_")) null else payload.span;
            return self.newExpr(value.span.join(after_payload.span), .{ .is_result = .{
                .value = value,
                .payload = if (ok) .{ .ok = binding } else .{ .err = binding },
                .pattern = start.join(after_payload.span),
            } });
        }
        if (ok or after_payload.tag != .dot) return null;
        const variant = probe.next();
        if (variant.tag != .ident) return null;
        const close = probe.next();
        if (close.tag == .lbrace) {
            self.lex = probe;
            self.tok = close;
            var literals: std.ArrayList(ast.ErrorFieldLiteral) = .empty;
            const fields = try self.parseBindingFields(&literals);
            try self.rejectPatternTestBindings(fields.fields);
            const end = (try self.expect(.rparen, "`)`")).span;
            return self.newExpr(value.span.join(end), .{ .result_match = .{
                .value = value,
                .module = null,
                .family = self.text(payload.span),
                .variant = self.text(variant.span),
                .fields = &.{},
                .literals = try literals.toOwnedSlice(self.arena),
                .failure = try self.newExpr(start, .{ .boolean = true }),
                .otherwise = try self.newExpr(start, .{ .boolean = false }),
            } });
        }
        if (close.tag != .rparen) return null;
        self.lex = probe;
        self.advance();
        const ty = try self.arena.create(ast.TypeExpr);
        ty.* = .{ .name = self.text(payload.span), .span = payload.span, .args = &.{} };
        return self.newExpr(value.span.join(close.span), .{ .is_type = .{
            .value = value, .ty = ty, .error_variant = self.text(variant.span),
        } });
    }

    fn parseResultPayloadTypeTest(self: *Parser, value: *ast.Expr, start: Span, ok: bool, payload: Span) Error!*ast.Expr {
        const ty = try self.parseType();
        const pattern_span = payload.join(ty.span);
        const close = try self.expect(.rparen, "`)`");
        const span = value.span.join(close.span);
        if (!std.mem.eql(u8, self.text(payload), "_")) {
            return self.newExpr(span, .{ .is_result = .{
                .value = value, .payload = if (ok) .{ .ok = pattern_span } else .{ .err = pattern_span }, .pattern = start.join(close.span),
            } });
        }
        const hidden = "\x00payload-test";
        const bound = try self.newExpr(pattern_span, .{ .name = hidden });
        const tested = try self.newExpr(pattern_span, .{ .is_type = .{ .value = bound, .ty = ty, .pattern_span = pattern_span } });
        const no = try self.newExpr(pattern_span, .{ .boolean = false });
        const branch = try self.newStmt(span, .{ .if_let = .{
            .pattern = if (ok) .ok else .err, .name = hidden, .name_span = pattern_span, .value = value,
            .then = try self.singleStatementBlock(try self.newStmt(pattern_span, .{ .expr = tested })),
            .otherwise = try self.singleStatementBlock(try self.newStmt(pattern_span, .{ .expr = no })),
        } });
        return self.newExpr(span, .{ .if_let_expr = branch });
    }

    fn rejectPatternTestBindings(self: *Parser, fields: []const ast.BindingField) Error!void {
        for (fields) |field| switch (field.target) {
            .name => |binding| if (binding) |name| {
                const message = "pattern tests cannot bind names; use `_` or a non-binding pattern";
                try self.diags.add(.{ .code = "check.pattern-test-binding", .message = message, .span = .{ .start = field.span.end - @as(u32, @intCast(name.len)), .end = field.span.end }, .label = message });
            },
            .record => |nested| try self.rejectPatternTestBindings(nested),
        };
    }

    fn parseInferredErrorPatternTest(self: *Parser, value: *ast.Expr, start: Span, dot: Span, after_dot: lexer.Lexer) Error!?*ast.Expr {
        var probe = after_dot;
        const variant = probe.next();
        if (variant.tag != .ident or !std.ascii.isUpper(self.text(variant.span)[0])) return null;
        const close = probe.next();
        var literals: std.ArrayList(ast.ErrorFieldLiteral) = .empty;
        var pattern_end = variant.span;
        if (close.tag == .lbrace) {
            self.lex = probe;
            self.tok = close;
            const fields = try self.parseBindingFields(&literals);
            try self.rejectPatternTestBindings(fields.fields);
            pattern_end = fields.close;
        } else if (close.tag == .rparen) {
            self.lex = probe;
            self.tok = close;
        } else return null;
        const end = (try self.expect(.rparen, "`)`")).span;
        const matched = try self.newExpr(value.span.join(end), .{ .result_match = .{
            .value = value,
            .module = null,
            .family = "",
            .variant = self.text(variant.span),
            .fields = &.{},
            .literals = try literals.toOwnedSlice(self.arena),
            .failure = try self.newExpr(start, .{ .boolean = true }),
            .otherwise = try self.newExpr(start, .{ .boolean = false }),
            .inferred = dot.join(pattern_end),
        } });
        return matched;
    }

    fn parseFacetResultPattern(self: *Parser, value: *ast.Expr) Error!*ast.Expr {
        const start = self.tok.span;
        self.advance();
        _ = try self.expect(.lparen, "`(`");
        self.advance();
        const facet = try self.expect(.ident, "an error facet");
        const close = try self.expect(.rparen, "`)`");
        return self.newExpr(value.span.join(close.span), .{ .is_result = .{
            .value = value,
            .payload = .{ .err_facet = facet.span },
            .pattern = start.join(close.span),
        } });
    }

    fn startsErrorContext(self: *const Parser) bool {
        var probe = self.lex;
        var token = probe.next();
        if (token.span.start == self.tok.span.end or token.tag == .dot or token.tag == .lbrace) return false;
        var depth: usize = 0;
        for (self.tok.span.end..self.source.text.len + 1) |_| {
            switch (token.tag) {
                .lparen, .lbracket => depth += 1,
                .rparen, .rbracket => if (depth != 0) {
                    depth -= 1;
                } else return false,
                .lbrace => if (depth == 0) return true,
                .newline, .semicolon, .eq, .rbrace => if (depth == 0) return false,
                .eof => return false,
                else => {},
            }
            token = probe.next();
        }
        return false;
    }

    fn parsePrimary(self: *Parser) Error!*ast.Expr {
        const t = self.tok;
        if (self.index_recovery) {
            self.index_recovery = false;
            if (t.tag == .dot) {
                var probe = self.lex;
                if (probe.next().tag == .dot) {
                    self.advance();
                    return self.fail("parse.expected-ident", "expected field name after `.`", self.tok.span, "expected field name after `.`");
                }
            }
        }
        switch (t.tag) {
            .invalid_octal => {
                const label = if (self.text(t.span).len == 2) "expected octal digits after 0o" else "octal literals use digits 0 through 7";
                try self.diags.add(.{ .code = "lex.invalid-octal", .message = "invalid octal integer literal", .span = t.span, .label = label });
                self.advance();
                return self.newExpr(t.span, .{ .int = 0 });
            },
            .int => {
                self.advance();
                const value = parseInt(self.text(t.span)) orelse return self.unsupported(t.span, "this integer literal");
                return self.newExpr(t.span, .{ .int = value });
            },
            .string => {
                self.advance();
                if (t.has_interpolation) return self.rejectedInterpolatedString(t.span);
                var buffer: std.ArrayList(u8) = .empty;
                try self.decodeString(&buffer, .{ .start = t.span.start + 1, .end = t.span.end - 1 });
                if (!std.unicode.utf8ValidateSlice(buffer.items)) return self.unsupported(t.span, "a string escape that is not UTF-8");
                return self.newExpr(t.span, .{ .string = try buffer.toOwnedSlice(self.arena) });
            },
            .fstring => {
                self.advance();
                return self.parseFString(t.span, false);
            },
            .string_other => {
                const literal = self.text(t.span);
                if (t.has_interpolation) {
                    self.advance();
                    return self.rejectedInterpolatedString(t.span);
                }
                if (std.mem.startsWith(u8, literal, "g\"")) {
                    self.advance();
                    return self.parseGlobLiteral(t.span);
                }
                if (std.mem.startsWith(u8, literal, "e\"")) {
                    self.advance();
                    const name = literal[2 .. literal.len - 1];
                    if (!isIdentText(name)) {
                        const interpolation = std.mem.indexOfScalar(u8, name, '{') != null;
                        try self.diags.add(.{
                            .code = "parse.env-string-name",
                            .message = if (interpolation) "e-strings do not interpolate" else "an e-string names one environment variable",
                            .span = t.span,
                            .label = "invalid environment variable name",
                            .note = if (interpolation) "read a computed name with `env.get(f\"...\")`" else "write the name as an identifier on one line, such as `e\"HOME\"`",
                        });
                    }
                    return self.newExpr(t.span, .{ .env_string = name });
                }
                if (std.mem.startsWith(u8, literal, "rx\"")) {
                    const triple = std.mem.startsWith(u8, literal, "rx\"\"\"");
                    const pattern = if (triple) literal[5 .. literal.len - 3] else literal[3 .. literal.len - 1];
                    switch (try self.patterns.validate(pattern)) {
                        .valid => {},
                        .unsupported, .unclosed_class => {
                            const reason = (try @import("regex_literal.zig").refusal(self.arena, pattern)) orelse
                                return self.unsupported(t.span, "this regex pattern");
                            const message = try std.fmt.allocPrint(self.arena, "invalid regex literal: {s}", .{reason});
                            try self.diags.add(.{
                                .code = "check.regex-literal",
                                .message = message,
                                .span = t.span,
                                .label = "invalid regular expression",
                                .note = if (!triple and std.mem.endsWith(u8, pattern, "\\")) "a raw literal has no escapes, so it ends at its first `\"`; to put a quote inside it, use three quotes on each side, as in `rx\"\"\"a\"b\"\"\"`" else null,
                            });
                            return error.Reported;
                        },
                        .invalid_hex_scalar => return self.fail("check.regex-literal", "invalid regex literal: got invalid hexadecimal number in braces", t.span, "invalid regular expression"),
                    }
                    self.advance();
                    return self.newExpr(t.span, .{ .regex = pattern });
                }
                if (std.mem.startsWith(u8, literal, "fp\"")) {
                    self.advance();
                    return self.parseFString(t.span, true);
                }
                if (std.mem.startsWith(u8, literal, "p\"")) {
                    self.advance();
                    const body = self.quotedBody(t.span, 1);
                    var i = body.start;
                    while (i < body.end) {
                        if (self.source.text[i] == '\\') {
                            i = escapeEnd(self.source.text, i, body.end);
                        } else if (startsDollarInterpolation(self.source.text[i..body.end])) {
                            try self.diags.add(.{
                                .code = "parse.path-string-interpolation",
                                .message = "p-strings do not interpolate",
                                .span = t.span,
                                .label = "use `fp\"...\"` for an interpolated path",
                                .note = "`fp\"...{expr}...\"` interpolates; write `\\${` for a literal `${` in a p-string",
                            });
                            return error.Reported;
                        } else {
                            i += 1;
                        }
                    }
                    var buffer: std.ArrayList(u8) = .empty;
                    try self.decodeString(&buffer, body);
                    if (!std.unicode.utf8ValidateSlice(buffer.items)) return self.fail("lex.invalid-string", "string literal is not valid UTF-8", t.span, "invalid string literal");
                    if (!self.parsing_cli_default and std.mem.indexOfScalar(u8, buffer.items, 0) != null)
                        return self.unsupported(t.span, "this path literal");
                    return self.newExpr(t.span, .{ .path = try buffer.toOwnedSlice(self.arena) });
                }
                if (std.mem.startsWith(u8, literal, "\"\"\"") or std.mem.startsWith(u8, literal, "r\"")) {
                    self.advance();
                    return self.parseStringLiteral(t.span);
                }
                if (std.mem.startsWith(u8, literal, "b\"")) {
                    self.advance();
                    const body = self.quotedBody(t.span, 1);
                    var decoded: std.ArrayList(u8) = .empty;
                    try self.decodeEscapes(&decoded, self.source.text[0..body.end], body.start, .bytes);
                    return self.newExpr(t.span, .{ .bytes = try decoded.toOwnedSlice(self.arena) });
                }
                return self.unsupportedLiteral(t.span);
            },
            .invalid => {
                const first = self.source.text[t.span.start];
                if (first == '"') return self.unterminated(t.span.start);
                if (first == '\'') return self.singleQuoted(t.span.start);
                if (std.mem.startsWith(u8, self.text(t.span), "rx\"")) return self.unterminatedLiteral(t.span);
                if (std.mem.startsWith(u8, self.text(t.span), "b\"")) return self.unterminatedLiteral(t.span);
                if (std.mem.startsWith(u8, self.text(t.span), "g\"")) return self.unterminatedLiteral(t.span);
                if (std.mem.startsWith(u8, self.text(t.span), "fp\"") or std.mem.startsWith(u8, self.text(t.span), "p\"")) return self.unterminatedLiteral(t.span);
                return self.expectedExpression();
            },
            .slash => return self.barePath(t.span.start),
            .dot, .dotdot => {
                if (t.span.end < self.source.text.len and self.source.text[t.span.end] == '/') return self.barePath(t.span.start);
                if (t.tag == .dotdot or self.nextIsDot()) {
                    self.advance();
                    const second: Span = if (t.tag == .dotdot) .{ .start = t.span.start + 1, .end = t.span.end } else self.tok.span;
                    const message = "expected field name after `.`";
                    try self.diags.add(.{ .code = "parse.expected-ident", .message = message, .span = second, .label = message });
                    return error.RecoverFromToken;
                }
                const failure_variant = self.failure_variant_start == t.span.start;
                if (!failure_variant and self.failure_head == t.span.start and self.nextIsIdent()) {
                    self.advance();
                    const name = self.tok.span;
                    self.advance();
                    return self.newExpr(t.span.join(name), .{ .variant = self.text(name) });
                }
                if (t.tag == .dot and self.fold_item) return self.fail("check.stream-item", "`fold` and `reduce` blocks take `|acc, item|`; name the item instead of `.`", t.span, "`fold` and `reduce` blocks take `|acc, item|`; name the item instead of `.`");
                const fallback_variant = self.item_used != null and t.span.end < self.lex.limit and std.ascii.isAlphabetic(self.source.text[t.span.end]);
                if (t.tag == .dot and !failure_variant and !fallback_variant) if (self.explicit_item) |binding| {
                    const message = if (std.mem.eql(u8, binding, "_"))
                        "this block discards its parameter with `_`; name it instead of using `.`"
                    else
                        try self.diags.fmt("this block names its parameter; write `{s}` instead of `.`", .{binding});
                    return self.fail("check.stream-item", message, t.span, message);
                };
                if (t.tag == .dot and t.span.end < self.source.text.len and std.ascii.isAlphabetic(self.source.text[t.span.end])) {
                    self.advance();
                    const name = self.tok.span;
                    if (self.tok.tag != .ident) return self.expectedExpression();
                    self.advance();
                    if (self.key_item) |binding| {
                        if (self.item_used) |used| used.* = true;
                        const item = try self.newExpr(t.span, .{ .name = binding });
                        if (self.tok.tag == .lparen and self.tok.span.start == name.end) {
                            const args = try self.parseArgs(name);
                            return self.newExpr(t.span.join(args.close), .{ .method = .{
                                .receiver = item, .name = self.text(name), .name_span = name,
                                .args = args.positional, .named = args.named,
                            } });
                        }
                        return self.newExpr(t.span.join(name), .{ .field = .{ .target = item, .name = self.text(name), .name_span = name } });
                    }
                    return self.newExpr(t.span.join(name), .{ .variant = self.text(name) });
                }
                if (t.tag == .dot and self.key_item != null) {
                    if (self.item_used) |used| used.* = true;
                    self.advance();
                    return self.newExpr(t.span, .{ .name = self.key_item.? });
                }
                if (t.tag == .dot) return self.fail("check.stream-item", "`.` is valid only in a one-parameter callback block", t.span, "`.` is valid only in a one-parameter callback block");
                return self.expectedExpression();
            },
            .lparen => {
                const typed_argument = self.typed_argument_group;
                self.typed_argument_group = false;
                try self.enter(t.span);
                defer self.leave();
                self.advance();
                if (!typed_argument and self.tok.tag == .rparen and std.mem.indexOfScalar(u8, self.source.text[t.span.end..self.tok.span.start], '\n') == null) {
                    const span = t.span.join(self.tok.span);
                    self.advance();
                    const block = try self.arena.create(ast.Block);
                    block.* = .{ .span = span, .stmts = &.{} };
                    return self.newExpr(span, .{ .block = block });
                }
                self.bracket_depth += 1;
                self.skipNewlines();
                const inner = expr: {
                    const depth: u32 = if (typed_argument) 0 else 1;
                    self.parenthesized_expr_depth += depth;
                    defer self.parenthesized_expr_depth -= depth;
                    break :expr try self.parseExpr();
                };
                self.bracket_depth -= 1;
                // A value that ends in a block leaves the line break after it.
                if (!typed_argument) self.skipNewlines();
                if (self.tok.tag != .rparen and typed_argument) {
                    const message = "expected `)` after typed command argument";
                    const line_ends = std.mem.indexOfScalar(u8, self.source.text[inner.span.end..self.tok.span.start], '\n') != null;
                    const at: Span = if (line_ends) .{ .start = inner.span.end, .end = inner.span.end } else self.tok.span;
                    return self.fail("parse.expected-token", message, at, message);
                }
                if (self.tok.tag != .rparen) {
                    return self.fail("parse.expected-token", "expected `)`", self.tok.span, "expected `)`");
                }
                const close = self.tok.span;
                self.advance();
                return self.newExpr(t.span.join(close), .{ .paren = inner });
            },
            .ident => {
                const word = self.text(t.span);
                if (std.mem.eql(u8, word, "true") or std.mem.eql(u8, word, "false")) {
                    self.advance();
                    return self.newExpr(t.span, .{ .boolean = std.mem.eql(u8, word, "true") });
                }
                if (std.mem.eql(u8, word, "if")) return self.parseIfExpr();
                if (std.mem.eql(u8, word, "loop")) {
                    self.advance();
                    const loop = try self.parseLoopBody();
                    return self.newExpr(t.span.join(loop.body.span), .{ .value_loop = loop.body });
                }
                if (std.mem.eql(u8, word, "match")) return self.parseBoundedResultValue();
                if (std.mem.eql(u8, word, "try")) {
                    var probe = self.lex;
                    const next = probe.next();
                    if (next.tag == .lbrace) {
                        self.advance();
                        const block = try self.parseBlock();
                        return self.newExpr(t.span.join(block.span), .{ .recovery = block });
                    }
                    if (next.tag == .ident and std.mem.eql(u8, self.text(next.span), "run")) if (try self.parseRunForm(next.span.end)) |form| {
                        return self.parseCapturedRun(t.span, next.span, form);
                    };
                    if (next.tag != .newline and next.tag != .semicolon and next.tag != .eof) {
                        self.advance();
                        return self.rejectTryExpression(t.span);
                    }
                }
                if (std.mem.eql(u8, word, "within")) {
                    self.advance();
                    const operand = self.tok;
                    const message = "expected a duration literal or a name after `within`; bind any other expression to a name first";
                    var limit = switch (operand.tag) {
                        .number_other => try self.parsePrimary(),
                        .ident => label: {
                            self.advance();
                            break :label try self.newExpr(operand.span, .{ .name = self.text(operand.span) });
                        },
                        else => return self.fail("parse.expected-expression", message, operand.span, message),
                    };
                    if (operand.tag == .number_other and limit.kind != .duration) return self.fail("parse.expected-expression", message, operand.span, message);
                    while (operand.tag == .ident and self.nextIsIdent() and self.tok.tag == .dot) {
                        self.advance();
                        const field = self.tok.span;
                        self.advance();
                        limit = try self.newExpr(limit.span.join(field), .{ .field = .{ .target = limit, .name = self.text(field), .name_span = field } });
                    }
                    const body = try self.parseBlock();
                    return self.newExpr(t.span.join(body.span), .{ .within_scope = .{ .limit = limit, .body = body } });
                }
                if (std.mem.eql(u8, word, "retry")) {
                    self.advance();
                    if (self.isIdent("backoff")) {
                        self.advance();
                        const first = try self.parseHeadDuration("backoff");
                        if (self.tok.tag != .dotdot) {
                            const message = "expected `..` between the first and the largest interval of `backoff`";
                            return self.fail("parse.expected-token", message, self.tok.span, message);
                        }
                        self.advance();
                        const cap = try self.parseHeadDuration("..");
                        if (!self.isIdent("within")) {
                            const message = "expected `within LIMIT` after the intervals of `retry backoff`";
                            return self.fail("parse.expected-keyword", message, self.tok.span, message);
                        }
                        self.advance();
                        const limit = try self.parseHeadDuration("within");
                        const selection = try self.parseRetrySelection(limit.span.end);
                        const body = try self.parseBlock();
                        return self.newExpr(t.span.join(body.span), .{ .retry_backoff = .{ .first = first, .cap = cap, .limit = limit, .selector = selection.expr, .selector_facet = selection.facet, .selector_facet_span = selection.facet_span, .selector_reject = selection.reject, .body = body } });
                    }
                    if (self.tok.tag != .lbracket) {
                        const message = "expected `[` or `backoff` after `retry`";
                        return self.fail("parse.expected-token", message, self.tok.span, message);
                    }
                    const delays = try self.parseList();
                    if (delays.kind != .list) return self.unsupported(delays.span, "this retry delay list");
                    const selection = try self.parseRetrySelection(delays.span.end);
                    const body = try self.parseBlock();
                    return self.newExpr(t.span.join(body.span), .{ .retry_delays = .{ .delays = delays, .selector = selection.expr, .selector_facet = selection.facet, .selector_facet_span = selection.facet_span, .selector_reject = selection.reject, .body = body } });
                }
                if (std.mem.eql(u8, word, "collect")) {
                    var probe = self.lex;
                    if (probe.next().tag == .lbrace) {
                        self.advance();
                        self.collect_depth += 1;
                        defer self.collect_depth -= 1;
                        const block = try self.parseBlock();
                        return self.newExpr(t.span.join(block.span), .{ .collect = block });
                    }
                }
                if (std.mem.eql(u8, word, "null")) {
                    self.advance();
                    return self.newExpr(t.span, .null);
                }
                if (eqlAny(word, &.{ "not", "when", "unless" })) return self.expectedExpression();
                if (std.mem.eql(u8, word, "run")) {
                    if (try self.parseRunForm(t.span.end)) |form| return self.parseRunValue(t.span, form);
                    try self.rejectUnknownRunForm(t.span.end);
                }
                if (std.mem.eql(u8, word, "spawn")) return self.parseSpawn(t.span);
                if (std.mem.eql(u8, word, "wait")) {
                    self.advance();
                    if (self.isIdent("until")) {
                        const message = "`wait until` is a statement";
                        return self.fail("parse.expected-expression", message, t.span, message);
                    }
                    const target = try self.parseUnary(.before_try);
                    return self.newExpr(t.span.join(target.span), .{ .wait = target });
                }
                if (std.mem.eql(u8, word, "with")) {
                    const scope = try self.parseWith();
                    return self.newExpr(scope.span, .{ .scope = scope });
                }
                if (std.mem.eql(u8, word, "atomically")) return self.fail("parse.expected-expression", "expected expression", t.span, "expected expression");
                if (isKeyword(word) or eqlAny(word, &.{ "null", "match", "try" })) {
                    const what = try self.diags.fmt("`{s}`", .{word});
                    return self.unsupported(t.span, what);
                }
                if (std.mem.eql(u8, word, "ctx") and self.startsErrorContext()) {
                    self.advance();
                    const label = label: {
                        const previous = self.field_before_block;
                        self.field_before_block = true;
                        defer self.field_before_block = previous;
                        break :label try self.parseExpr();
                    };
                    const body = try self.parseBlock();
                    return self.newExpr(t.span.join(body.span), .{ .error_context = .{ .label = label, .body = body } });
                }
                if (eqlAny(word, &.{ "env", "cd", "tempdir" })) {
                    var probe = self.lex;
                    const next = probe.next().tag;
                    if (next == .lparen and (std.mem.eql(u8, word, "env") or std.mem.eql(u8, word, "cd")) and self.startsContextScope()) {
                        const scope = try self.parseEnvScopeBody(if (word[0] == 'c') .cwd else .env);
                        return self.newExpr(scope.span, .{ .scope = scope });
                    }
                    if (std.mem.eql(u8, word, "tempdir") and self.startsTempdirScope()) {
                        const scope = try self.parseEnvScopeBody(.tempdir);
                        return self.newExpr(scope.span, .{ .scope = scope });
                    }
                }
                self.advance();
                if (self.tok.tag == .lparen and (self.tok.span.start == t.span.end or self.spacedCallOpens())) return self.parseCall(t.span);
                return self.newExpr(t.span, .{ .name = word });
            },
            .lbracket => return self.parseList(),
            .lbrace => {
                var probe = self.lex;
                const first = probe.next();
                const empty_params = first.tag == .pipe_pipe or (first.tag == .pipe and probe.next().tag == .pipe);
                if (empty_params) {
                    const block = try self.parseBlock();
                    try self.diags.add(.{ .code = "parse.fallback-block-params", .message = "error fallback block requires an error parameter", .span = block.span, .label = "use one name or `_` between the pipes" });
                    return self.newExpr(block.span, .{ .block = block });
                }
                switch (self.braceForm()) {
                    .record => return self.parseRecord(),
                    .set => return self.setLiteral(),
                    .block => {
                        const block = try self.parseBlock();
                        return self.newExpr(block.span, .{ .block = block });
                    },
                }
            },
            .number_other => {
                const literal = self.text(t.span);
                var digits: usize = 0;
                while (digits < literal.len and std.ascii.isDigit(literal[digits])) : (digits += 1) {}
                const suffix = literal[digits..];
                const units = [_]struct { []const u8, u64, bool }{
                    .{ "ms", 1, true }, .{ "s", 1000, true }, .{ "m", 60000, true }, .{ "h", 3600000, true },
                    .{ "KiB", 1024, false }, .{ "MiB", 1048576, false }, .{ "GiB", 1073741824, false },
                    .{ "KB", 1000, false }, .{ "MB", 1000000, false }, .{ "GB", 1000000000, false },
                };
                for (units) |unit| {
                    if (!std.mem.eql(u8, suffix, unit[0])) continue;
                    const message = if (unit[2]) "duration literal exceeds 18446744073709551615ms" else "size literal exceeds 9223372036854775807 bytes";
                    const code = if (unit[2]) "check.duration-literal" else "check.size-literal";
                    const amount = std.fmt.parseInt(u64, literal[0..digits], 10) catch return self.fail(code, message, t.span, message);
                    const value = std.math.mul(u64, amount, unit[1]) catch return self.fail(code, message, t.span, message);
                    if (!unit[2] and value > std.math.maxInt(i64)) return self.fail(code, message, t.span, message);
                    self.advance();
                    return self.newExpr(t.span, if (unit[2]) .{ .duration = value } else .{ .uint = value });
                }
                if (std.mem.indexOfAny(u8, literal, ".eE") != null) {
                    if (std.mem.indexOfScalar(u8, literal, '_') != null) return self.unsupportedLiteral(t.span);
                    if (std.mem.indexOfAny(u8, literal, "eE")) |exponent| {
                        var digits_start = exponent + 1;
                        if (digits_start < literal.len and (literal[digits_start] == '+' or literal[digits_start] == '-')) digits_start += 1;
                        if (digits_start == literal.len) {
                            try self.diags.add(.{ .code = "lex.invalid-float", .message = "invalid float literal", .span = t.span, .label = "expected exponent digits" });
                            self.advance();
                            return self.newExpr(t.span, .{ .float = 0 });
                        }
                    }
                    const value = std.fmt.parseFloat(f64, literal) catch return self.unsupportedLiteral(t.span);
                    self.advance();
                    return self.newExpr(t.span, .{ .float = value });
                }
                return self.unsupportedLiteral(t.span);
            },
            .dollar => {
                var next = self.lex;
                const name = next.next();
                if (name.tag == .lparen and name.span.start == t.span.end) return self.rejectCommandSubstitution(t.span);
                if (name.tag != .ident or name.span.start != t.span.end) return self.unsupported(t.span, "this `$` expression");
                const written = self.text(name.span);
                const span = t.span.join(name.span);
                const finding: diag.Diagnostic = .{
                    .code = "parse.dollar-name",
                    .message = "`$name` is command-word syntax; in expression context, use `name` directly",
                    .span = span,
                    .label = try self.diags.fmt("use `{s}` here, not `${s}`", .{ written, written }),
                };
                try self.diags.add(if (isKeyword(written)) finding else try self.diags.withEdit(self.source, finding, try self.diags.fmt("write `{s}`", .{written}), .{ .span = span, .replacement = written, .exact = true }));
                self.advance();
                self.advance();
                if (self.tok.tag == .eq) return error.Reported;
                return self.newExpr(span, .{ .name = written });
            },
            .at => return self.unsupported(t.span, "this `@` expression"),
            else => return self.expectedExpression(),
        }
    }

    /// `try` before an expression, whose failure is already a value. The operand
    /// stands for the whole, so that later mistakes show in the same run.
    fn rejectTryExpression(self: *Parser, keyword: Span) Error!*ast.Expr {
        const head = self.tok;
        var probe = self.lex;
        const scope_head = head.tag == .ident and eqlAny(self.text(head.span), &.{ "cd", "env", "umask", "tempdir", "within", "with" }) and probe.next().tag != .dot;
        const operand = try self.parseBinary(0);
        const written = std.mem.trim(u8, self.text(operand.span), " \t\r\n");
        const scope = scope_head and std.mem.endsWith(u8, written, "}");
        const line = if (std.mem.indexOfScalar(u8, written, '\n')) |end| std.mem.trimEnd(u8, written[0..end], "\r") else written;
        const single = line.len == written.len;
        const shown = if (single) line else try self.diags.fmt("{s} ...", .{line});
        var finding: diag.Diagnostic = .{
            .code = "parse.try-expression",
            .message = try self.diags.fmt("`try` takes a block or a run form, not the expression `{s}`", .{shown}),
            .span = operand.span,
            .label = if (scope) "this scope block already yields a `Result`" else "expected `{` to start block",
        };
        if (scope) {
            finding.help = "the scope block already yields a `Result` when used as a value: drop `try`";
            finding.fix_edit = .{ .span = .{ .start = keyword.start, .end = operand.span.start }, .replacement = "", .exact = true };
            try self.diags.add(finding);
            return operand;
        }
        const calls = operand.kind == .call or (operand.kind == .method and !operand.kind.method.conversion);
        const block = try self.diags.fmt("try {{ {s}{s} }}", .{ shown, if (calls) "?" else "" });
        const help = if (self.propagatesInside(operand.span))
            try self.diags.fmt("`?` passes a failure on, so capture it inside a block: write `{s}`", .{block})
        else
            try self.diags.fmt("a call that can fail already returns its `Result`: drop `try` (`let r = {s}`) to keep the `Result`, or write `{s}` to capture failures inside a larger block", .{ shown, block });
        const fix = if (!self.propagatesInside(operand.span)) shown else if (operand.kind == .@"try") block else null;
        finding.help = help;
        if (single) if (fix) |replacement| {
            finding.help = try self.diags.fmt("{s} -> {s}", .{ help, replacement });
            finding.fix_edit = .{ .span = keyword.join(operand.span), .replacement = replacement, .exact = true };
        };
        try self.diags.add(finding);
        return operand;
    }

    /// Whether a `?` in `span` passes a failure on, unlike the one of `?.` and `?[`.
    fn propagatesInside(self: *const Parser, span: Span) bool {
        var probe = lexer.Lexer.init(self.source.text, span.start, span.end);
        while (true) {
            const token = probe.next();
            if (token.tag == .eof) return false;
            if (token.tag != .question) continue;
            const after = probe.next().tag;
            if (after != .dot and after != .lbracket) return true;
        }
    }

    fn rejectCommandSubstitution(self: *Parser, dollar: Span) Error {
        _ = try self.reportCommandSubstitution(dollar);
        return error.Reported;
    }

    fn reportCommandSubstitution(self: *Parser, dollar: Span) Error!u32 {
        var nesting: u32 = 0;
        var end = dollar.end;
        for (self.source.text[dollar.end..self.lex.limit], dollar.end..) |byte, offset| {
            switch (byte) {
                '(' => nesting += 1,
                ')' => {
                    nesting -= 1;
                    if (nesting == 0) {
                        end = @intCast(offset + 1);
                        break;
                    }
                },
                '\n' => break,
                else => {},
            }
        }
        try self.diags.add(.{
            .phase = 0,
            .code = "lex.unexpected-character",
            .message = "`$(...)` command substitution is shell syntax",
            .span = .{ .start = dollar.start, .end = end },
            .label = "capture a command's output with `run.text COMMAND ?`",
        });
        return end;
    }

    fn postfixIncrement(self: *Parser) ?Span {
        return self.incrementAfter(self.tok.span.end);
    }

    fn incrementAfter(self: *const Parser, start: u32) ?Span {
        var probe = lexer.Lexer.init(self.source.text, start, self.lex.limit);
        const first = probe.next();
        if (first.span.start != start or (first.tag != .plus and first.tag != .minus)) return null;
        const second = probe.next();
        if (second.span.start != first.span.end or second.tag != first.tag) return null;
        return switch (probe.next().tag) {
            .newline, .semicolon, .rbrace, .eof => first.span.join(second.span),
            else => null,
        };
    }

    fn reportIncrement(self: *Parser, word: []const u8, operator: Span) Error {
        const increment = self.text(operator)[0] == '+';
        const replacement = if (increment) "+= 1" else "-= 1";
        try self.diags.add(.{
            .code = "parse.foreign-syntax",
            .message = try self.diags.fmt("XSH has no `{s}` operator", .{self.text(operator)}),
            .span = operator,
            .label = try self.diags.fmt("write `{s} {s}`", .{ word, replacement }),
            .help = try self.diags.fmt("use `{s}` ->  {s}", .{ replacement, replacement }),
        });
        return error.Reported;
    }

    fn parseCall(self: *Parser, callee_span: Span) Error!*ast.Expr {
        const args = try self.parseArgs(callee_span);
        return self.newExpr(callee_span.join(args.close), .{ .call = .{
            .callee = self.text(callee_span),
            .callee_span = callee_span,
            .args = args.positional,
            .named = args.named,
        } });
    }

    /// A parenthesized argument list starting at the current `(`, and the
    /// span of its `)`.
    const Args = struct {
        positional: []const *ast.Expr,
        named: []const ast.NamedArg,
        close: Span,
    };

    fn parseCodecSchemaArgs(self: *Parser, at: Span, input: []const u8) Error!Args {
        try self.enter(at);
        defer self.leave();
        self.advance();
        const depth = self.bracket_depth;
        self.bracket_depth = depth + 1;
        errdefer self.bracket_depth = depth;
        const args = try self.arena.alloc(*ast.Expr, 3);
        for ([_][]const u8{ "format", input }, args[0..2]) |label, *arg| {
            self.skipNewlines();
            if (self.tok.tag == .at or self.tok.tag == .dot or self.tok.tag == .dotdot)
                return self.fail("", "typed codec schema calls do not accept argument spreads", self.tok.span, "supply format, input, and an explicit schema");
            var probe = self.lex;
            if (self.tok.tag == .ident and probe.next().tag == .colon) {
                const span = self.tok.span;
                const name = self.text(span);
                if (!eqlAny(name, &.{ "format", input }))
                    return self.fail("", "unknown typed codec value argument", span, "expected format or input argument");
                if (!std.mem.eql(u8, name, label))
                    return self.fail("", "typed codec schema calls require value operands in declared order", span, "supply format before input, then the schema");
                self.advance();
                self.advance();
                self.skipNewlines();
            }
            arg.* = try self.parseExpr();
            self.skipNewlines();
            _ = try self.expect(.comma, "`,` before the next codec operand");
        }
        self.skipNewlines();
        const schema = try self.parseType();
        args[2] = try self.newExpr(schema.span, .{ .schema_type = schema });
        self.skipNewlines();
        self.bracket_depth = depth;
        const close = try self.expect(.rparen, "`)` after codec schema");
        return .{ .positional = args, .named = &.{}, .close = close.span };
    }

    /// `(TYPE)`.
    fn parseSchemaArg(self: *Parser, at: Span) Error!Args {
        try self.enter(at);
        defer self.leave();
        self.advance();
        const depth = self.bracket_depth;
        self.bracket_depth = depth + 1;
        errdefer self.bracket_depth = depth;
        self.skipNewlines();
        const schema = try self.parseType();
        const args = try self.arena.alloc(*ast.Expr, 1);
        args[0] = try self.newExpr(schema.span, .{ .schema_type = schema });
        self.skipNewlines();
        self.bracket_depth = depth;
        const close = try self.expect(.rparen, "`)` after the schema type");
        return .{ .positional = args, .named = &.{}, .close = close.span };
    }

    /// Positional arguments, then named ones (`name: value`, or the pun
    /// `name:`).
    fn parseArgs(self: *Parser, at: Span) Error!Args {
        try self.enter(at);
        defer self.leave();
        self.advance();
        self.bracket_depth += 1;
        self.skipNewlines();
        var args: std.ArrayList(*ast.Expr) = .empty;
        var named: std.ArrayList(ast.NamedArg) = .empty;
        var previous = at;
        while (self.tok.tag != .rparen and self.tok.tag != .eof) {
            if (self.tok.tag == .dotdot) {
                const start = self.tok.span;
                self.advance();
                try self.lastSpreadDot();
                const operand = try self.parseExpr();
                previous = operand.span;
                try args.append(self.arena, try self.newExpr(start.join(operand.span), .{ .named_spread = operand }));
                self.skipNewlines();
                if (self.tok.tag == .comma) {
                    self.advance();
                    self.skipNewlines();
                    continue;
                }
                break;
            }
            var probe = self.lex;
            if (self.tok.tag == .ident and probe.next().tag == .colon) {
                const name_span = self.tok.span;
                self.advance();
                const colon_span = self.tok.span;
                self.advance();
                self.skipNewlines();
                const value = if (self.tok.tag == .comma or self.tok.tag == .rparen) blk: {
                    const name = self.text(name_span);
                    if (isKeyword(name)) try self.keywordLabelBinding(name_span);
                    const shorthand = try self.newExpr(name_span, .{ .name = name });
                    shorthand.shorthand_span = name_span.join(colon_span);
                    break :blk shorthand;
                }
                else
                    try self.parseExpr();
                previous = value.span;
                try named.append(self.arena, .{ .name = self.text(name_span), .name_span = name_span, .value = value, .span = name_span.join(value.span) });
            } else if (self.tok.tag == .at) {
                const start = self.tok.span;
                self.advance();
                const operand = try self.parseExpr();
                previous = operand.span;
                try args.append(self.arena, try self.newExpr(start.join(operand.span), .{ .spread = operand }));
            } else {
                const argument = try self.parseExpr();
                previous = argument.span;
                try args.append(self.arena, argument);
            }
            self.skipNewlines();
            if (self.tok.tag == .comma) {
                self.advance();
                self.skipNewlines();
                continue;
            }
            break;
        }
        self.bracket_depth -= 1;
        const close = try self.expectClosing(.rparen, "`)` after call arguments", previous);
        return .{ .positional = try args.toOwnedSlice(self.arena), .named = try named.toOwnedSlice(self.arena), .close = close };
    }

    fn parseIfExpr(self: *Parser) Error!*ast.Expr {
        const start = self.tok.span;
        self.advance();
        const saved = self.bracket_depth;
        self.bracket_depth = 0;
        defer self.bracket_depth = saved;
        if (self.isIdent("let")) {
            const branch = try self.parsePatternBranch(start, .value);
            if (branch.kind == .expr) return branch.kind.expr;
            if (branch.kind.if_let.otherwise == null) return self.fail("parse.if-expression-else", "if expressions require an `else` branch", self.tok.span, "if expressions require an `else` branch");
            return self.newExpr(branch.span, .{ .if_let_expr = branch });
        }
        const cond = try self.parseCondition();
        const selected = ast.literalBool(cond);
        const then = try self.parseThenBlock(selected);
        const enclosing = self.loop_break;
        defer self.loop_break = enclosing;
        if (selected == true) self.loop_break = null;
        const another = (try self.consumeElse(then.span)) orelse
            return self.fail("parse.if-expression-else", "if expressions require an `else` branch", self.tok.span, "if expressions require an `else` branch");
        const otherwise = if (another) blk: {
            const nested = try self.parseIfExpr();
            break :blk try self.singleStatementBlock(try self.newStmt(nested.span, .{ .expr = nested }));
        } else try self.parseBlock();
        return self.newExpr(start.join(otherwise.span), .{ .if_expr = .{ .cond = cond, .then = then, .otherwise = otherwise } });
    }

    /// `"""..."""`, `r"..."` and `r"""..."""`. A triple-quoted literal whose
    /// opening quotes end their line and whose closing quotes stand alone on
    /// theirs is laid out as a block (SPEC 2.6) before escapes are decoded.
    fn parseStringLiteral(self: *Parser, span: Span) Error!*ast.Expr {
        const raw = self.source.text[span.start] == 'r';
        const content = try self.stringLiteralContent(span, raw);
        if (raw) return self.newExpr(span, .{ .string = content });
        // Escapes decode over the laid-out text; an error points at the
        // literal's start.
        var decoded: std.ArrayList(u8) = .empty;
        var padded: std.ArrayList(u8) = .empty;
        try padded.appendNTimes(self.arena, ' ', span.start);
        try padded.appendSlice(self.arena, content);
        try self.decodeEscapes(&decoded, padded.items, span.start, .text);
        return self.newExpr(span, .{ .string = try decoded.toOwnedSlice(self.arena) });
    }

    fn rejectedInterpolatedString(self: *Parser, span: Span) Error!*ast.Expr {
        try self.diags.add(.{
            .code = "parse.expr-string-interpolation",
            .message = "expression string literals do not interpolate; use raw strings for literal `$` or formatted strings for interpolation",
            .span = span,
            .label = "interpolation is only valid in command words",
            .note = "use `r\"\"\"...\"\"\"` for literal `$` characters, or `f\"\"\"...\"\"\"` for intentional interpolation",
        });
        return self.newExpr(span, .{ .string = self.text(span) });
    }

    fn parseGlobLiteral(self: *Parser, span: Span) Error!*ast.Expr {
        const body = self.quotedBody(span, 1);
        var pattern: std.ArrayList(u8) = .empty;
        try self.decodeEscapes(&pattern, self.source.text[0..body.end], body.start, .glob);
        if (!std.unicode.utf8ValidateSlice(pattern.items))
            return self.fail("lex.invalid-string", "string literal is not valid UTF-8", span, "invalid string literal");
        return self.newExpr(span, .{ .glob_literal = try pattern.toOwnedSlice(self.arena) });
    }

    fn stringLiteralContent(self: *Parser, span: Span, raw: bool) Error![]const u8 {
        const content = self.quotedBody(span, @intFromBool(raw));
        const layout = self.blockLayout(span, content) orelse return self.text(content);
        var out: std.ArrayList(u8) = .empty;
        var at = layout.body.start;
        while (at < layout.body.end) {
            const start = try self.skipBlockMargin(at, layout);
            at = start;
            while (at < layout.body.end) {
                const c = self.source.text[at];
                at += 1;
                if (c == '\n' or c == '\r') break;
            }
            try out.appendSlice(self.arena, self.source.text[start..at]);
        }
        return out.items;
    }

    const BlockLayout = struct { body: Span, margin: []const u8 };

    fn blockLayout(self: *Parser, span: Span, content: Span) ?BlockLayout {
        if (span.end - content.end != 3 or !self.blockDelimiterIsAlone(span.end)) return null;
        const body = self.text(content);
        if (body.len == 0 or (body[0] != '\n' and body[0] != '\r')) return null;
        const lines = std.mem.trimEnd(u8, body, " \t");
        const last = lines[lines.len - 1];
        if (last != '\n' and last != '\r') return null;
        const start = content.start + @as(u32, if (std.mem.startsWith(u8, lines, "\r\n")) 2 else 1);
        const end = content.start + @as(u32, @intCast(lines.len)) - @as(u32, if (std.mem.endsWith(u8, lines, "\r\n")) 2 else 1);
        return .{ .body = .{ .start = start, .end = @max(start, end) }, .margin = body[lines.len..] };
    }

    fn skipBlockMargin(self: *Parser, at: u32, layout: BlockLayout) Error!u32 {
        if (at != layout.body.start and self.source.text[at - 1] != '\r' and self.source.text[at - 1] != '\n') return at;
        const rest = self.source.text[at..layout.body.end];
        const matched = std.mem.findDiff(u8, rest, layout.margin) orelse layout.margin.len;
        if (matched < layout.margin.len) {
            const end = std.mem.indexOfAny(u8, rest, "\r\n") orelse rest.len;
            if (@import("text").xsh.trim(rest[0..end], .{}).len != 0) return self.fail(
                "parse.block-string-margin",
                "block string line does not start with the closing delimiter's exact indentation",
                .{ .start = at, .end = at + @as(u32, @intCast(@min(end, layout.margin.len))) },
                "required space/tab prefix is missing",
            );
        }
        return at + @as(u32, @intCast(matched));
    }

    /// A block string's closing delimiter must be followed only by horizontal
    /// whitespace before the line break. In particular, punctuation in an
    /// expression such as `""",` keeps the literal's exact layout.
    fn blockDelimiterIsAlone(self: *Parser, end: u32) bool {
        var i = end;
        while (i < self.source.text.len and self.source.text[i] != '\n' and self.source.text[i] != '\r') : (i += 1) {
            if (self.source.text[i] != ' ' and self.source.text[i] != '\t') return false;
        }
        return true;
    }

    fn quotedBody(self: *Parser, span: Span, prefix_len: u32) Span {
        const open = span.start + prefix_len;
        const quotes: u32 = if (std.mem.startsWith(u8, self.source.text[open..span.end], "\"\"\"")) 3 else 1;
        return .{ .start = open + quotes, .end = span.end - quotes };
    }

    fn reportPatternTestAlias(self: *Parser, span: Span) Error!bool {
        if (!self.isIdent("as")) return false;
        self.advance();
        const alias = try self.parsePatternAlias();
        const message = "pattern tests cannot contain aliases";
        try self.diags.add(.{ .code = "check.pattern-test-binding", .message = message, .span = span.join(alias.span), .label = message });
        return true;
    }

    fn rejectTextTestAlias(self: *Parser, span: Span) Error!void {
        if (try self.reportPatternTestAlias(span)) return error.Reported;
    }

    fn textPatternHoleError(self: *Parser, span: Span) Error {
        try self.diags.add(.{
            .code = "parse.text-pattern-hole",
            .message = "a text pattern hole is a name, optionally with a spec",
            .span = span,
            .label = "write `{name}`, `{_}`, or `{name:SPEC}`",
            .note = "a hole binds the text it matches; it does not evaluate an expression",
        });
        return error.Reported;
    }

    fn parseTextPattern(self: *Parser) Error!ast.TextPattern {
        const span = self.tok.span;
        self.advance();
        const t = self.source.text;
        const content = self.quotedBody(span, 1);
        const layout = self.blockLayout(span, content);
        const body = if (layout) |block| block.body else content;
        var segments: std.ArrayList([]const u8) = .empty;
        var holes: std.ArrayList(ast.TextPattern.Hole) = .empty;
        var buffer: std.ArrayList(u8) = .empty;
        var i = body.start;
        while (i < body.end) {
            if (layout) |block| {
                i = try self.skipBlockMargin(i, block);
                if (i >= body.end) break;
            }
            const c = t[i];
            if ((c == '{' or c == '}') and i + 1 < body.end and t[i + 1] == c) {
                try buffer.append(self.arena, c);
                i += 2;
            } else if (c == '{') {
                // Unlike an expression interpolation, a pattern hole cannot
                // contain a subexpression or nested delimiters.
                var close = i + 1;
                while (close < body.end and t[close] != '}') : (close += 1) {}
                if (close == body.end) return self.textPatternHoleError(.{ .start = i + 1, .end = close });
                const hole_span: Span = .{ .start = i + 1, .end = close };
                if (std.mem.trim(u8, t[hole_span.start..hole_span.end], " \t\r\n").len == 0) {
                    try self.diags.add(.{ .code = "parse.fmt-empty-interpolation", .message = "empty interpolation in f-string", .span = .{ .start = i, .end = close + 1 }, .label = "expected an expression inside `{}`", .note = "literal braces are written `{{}}`" });
                    return error.Reported;
                }
                var colon = i + 1;
                while (colon < close and t[colon] != ':') : (colon += 1) {}
                var names = lexer.Lexer.init(t, hole_span.start, colon);
                const name = names.next();
                if (name.tag != .ident or names.next().tag != .eof or isKeyword(self.text(name.span)) or
                    !std.mem.eql(u8, std.mem.trim(u8, t[hole_span.start..colon], " \t\r\n"), self.text(name.span)))
                    return self.textPatternHoleError(hole_span);
                const spec: ?Span = if (colon == close) null else blk: {
                    var start = colon + 1;
                    while (start < close and std.ascii.isWhitespace(t[start])) : (start += 1) {}
                    var end = close;
                    while (end > start and std.ascii.isWhitespace(t[end - 1])) : (end -= 1) {}
                    if (end == start) return self.textPatternHoleError(hole_span);
                    break :blk .{ .start = start, .end = end };
                };
                try segments.append(self.arena, try buffer.toOwnedSlice(self.arena));
                try holes.append(self.arena, .{ .name = name.span, .spec = spec, .spec_site = if (spec != null) hole_span else null });
                i = close + 1;
            } else if (c == '}') {
                return self.fail("parse.fmt-lone-brace", "unmatched `}` in f-string", .{ .start = i, .end = i + 1 }, "a literal brace is written `}}`");
            } else if (c == '\\') {
                const stop = escapeEnd(t, i, body.end);
                try self.decodeString(&buffer, .{ .start = i, .end = stop });
                i = stop;
            } else {
                try buffer.append(self.arena, c);
                i += 1;
            }
        }
        try segments.append(self.arena, try buffer.toOwnedSlice(self.arena));
        return .{ .span = span, .segments = try segments.toOwnedSlice(self.arena), .holes = try holes.toOwnedSlice(self.arena) };
    }

    fn parseFString(self: *Parser, span: Span, path: bool) Error!*ast.Expr {
        const t = self.source.text;
        var parts: std.ArrayList(ast.FPart) = .empty;
        var buffer: std.ArrayList(u8) = .empty;
        const content = self.quotedBody(span, if (path) 2 else 1);
        const triple = span.end - content.end == 3;
        // Paths preserve leading and trailing breaks and every byte of indentation.
        const layout = if (path) null else self.blockLayout(span, content);
        const body = if (layout) |block| block.body else content;
        var i = body.start;
        const end = body.end;
        const content_start = i;
        const first_brace_escape = std.mem.indexOf(u8, t[content_start..end], "{{");
        var has_lone_brace = false;
        while (i < end) {
            if (layout) |block| {
                i = try self.skipBlockMargin(i, block);
                if (i >= end) break;
            }
            const c = t[i];
            if (c == '{' and i + 1 < end and t[i + 1] == '{') {
                try buffer.append(self.arena, '{');
                i += 2;
            } else if (c == '}' and i + 1 < end and t[i + 1] == '}') {
                try buffer.append(self.arena, '}');
                i += 2;
            } else if (c == '{') {
                var inner = lexer.Lexer.init(t, i + 1, end);
                var depth: usize = 0;
                var braces: usize = 0;
                var spec_colon: ?u32 = null;
                const close = close: while (inner.pos < end) {
                    const before = inner.pos;
                    const token = inner.next();
                    var at = before;
                    while (at < token.span.start and std.ascii.isWhitespace(t[at])) : (at += 1) {}
                    if (at < token.span.start and t[at] == '#') {
                        var comment_end = at;
                        while (comment_end < end and t[comment_end] != '\n' and t[comment_end] != '\r') : (comment_end += 1) {}
                        return self.fail("parse.fmt-interpolation-comment", "comments are not allowed inside an f-string interpolation", .{ .start = at, .end = comment_end }, "comment inside `{...}`");
                    }
                    switch (token.tag) {
                        .lbrace => {
                            depth += 1;
                            braces += 1;
                        },
                        .rbrace => {
                            if (braces == 0) break :close token.span.start;
                            braces -= 1;
                            depth -|= 1;
                        },
                        .lparen, .lbracket => depth += 1,
                        .rparen, .rbracket => depth -|= 1,
                        .colon => if (depth == 0 and spec_colon == null) {
                            spec_colon = token.span.start;
                        },
                        else => {},
                    }
                } else {
                    try self.diags.add(.{ .code = "parse.unterminated-interpolation", .message = "unclosed `{` in f-string", .span = .{ .start = i, .end = i + 1 }, .label = "this `{` has no matching `}`", .note = "a literal brace is written `{{`" });
                    return error.Reported;
                };
                const expression = t[i + 1 .. close];
                if (std.mem.trim(u8, expression, " \t\r\n").len == 0) {
                    try self.diags.add(.{ .code = "parse.fmt-empty-interpolation", .message = "empty interpolation in f-string", .span = .{ .start = i, .end = close + 1 }, .label = "expected an expression inside `{}`", .note = "literal braces are written `{{}}`" });
                    return error.Reported;
                }
                if (!triple) if (std.mem.indexOfAny(u8, expression, "\r\n")) |relative| {
                    const at = i + 1 + @as(u32, @intCast(relative));
                    try self.diags.add(.{ .code = "parse.fmt-interpolation-line-break", .message = "line break inside an interpolation of a single-line f-string", .span = .{ .start = at, .end = at + 1 }, .label = "the interpolation continues on the next line", .note = "bind the value first, or use a block `f\"\"\"...\"\"\"` string" });
                    return error.Reported;
                };
                const expression_end = spec_colon orelse close;
                const pad: ?ast.Pad = if (spec_colon) |colon| pad: {
                    const spec = std.mem.trimEnd(u8, t[colon + 1 .. close], " \t\r\n");
                    break :pad formatSpec(spec) orelse {
                        try self.diags.add(.{ .code = "parse.fmt-spec", .message = "invalid f-string format spec", .span = .{ .start = colon, .end = colon + 1 + @as(u32, @intCast(spec.len)) }, .label = "expected `:>N`, `:<N`, or `:0N` with a width from 1 to 1073741823" });
                        return error.Reported;
                    };
                } else null;
                if (buffer.items.len != 0) try parts.append(self.arena, .{ .text = try buffer.toOwnedSlice(self.arena) });
                const e = try self.parseEmbedded(i + 1, expression_end, .format);
                try parts.append(self.arena, .{ .expr = e });
                if (pad) |spec| try parts.append(self.arena, .{ .pad = spec });
                i = close + 1;
            } else if (c == '}') {
                const note: ?[]const u8 = if (first_brace_escape != null and content_start + first_brace_escape.? < i)
                    "an interpolation that starts with `{` needs a space: `{ {a: 1}.a }`"
                else
                    null;
                try self.diags.add(.{ .code = "parse.fmt-lone-brace", .message = "unmatched `}` in f-string", .span = .{ .start = i, .end = i + 1 }, .label = "a literal brace is written `}}`", .note = note, .help = "write `}}` -> }}" });
                has_lone_brace = true;
                i += 1;
            } else if (c == '$') {
                if (i + 1 < end and t[i + 1] == '{' and !(i + 2 < end and t[i + 2] == '{')) {
                    try self.diags.add(.{ .code = "parse.fmt-dollar-interpolation", .message = "f-strings interpolate with `{expr}`, not `${expr}`", .span = .{ .start = i, .end = i + 2 }, .label = "`${` is command-word interpolation", .note = "a literal `$` before a brace is written `${{`", .help = "write `{` -> {" });
                    return error.Reported;
                }
                if (i + 1 < end and (std.ascii.isAlphabetic(t[i + 1]) or t[i + 1] == '_')) {
                    const start = i;
                    i += 2;
                    while (i < end and (std.ascii.isAlphanumeric(t[i]) or t[i] == '_')) i += 1;
                    if (buffer.items.len != 0) try parts.append(self.arena, .{ .text = try buffer.toOwnedSlice(self.arena) });
                    try parts.append(self.arena, .{ .dollar_name = .{ .name = t[start + 1 .. i], .span = .{ .start = start, .end = i } } });
                } else {
                    try buffer.append(self.arena, '$');
                    i += 1;
                }
            } else if (c == '\\') {
                const stop = escapeEnd(t, i, end);
                try self.decodeString(&buffer, .{ .start = i, .end = stop });
                i = stop;
            } else {
                try buffer.append(self.arena, c);
                i += 1;
            }
        }
        if (has_lone_brace) return error.Reported;
        if (buffer.items.len != 0) try parts.append(self.arena, .{ .text = try buffer.toOwnedSlice(self.arena) });
        const result = try parts.toOwnedSlice(self.arena);
        if (path) for (result) |part| {
            if (part == .text and !std.unicode.utf8ValidateSlice(part.text))
                return self.fail("lex.invalid-string", "string literal is not valid UTF-8", span, "invalid string literal");
        };
        return self.newExpr(span, if (path) .{ .fpath = result } else .{ .fstring = result });
    }
};

fn formatSpec(text: []const u8) ?ast.Pad {
    const kind: @FieldType(ast.Pad, "kind"), const digits = if (std.mem.startsWith(u8, text, ">"))
        .{ .right, text[1..] }
    else if (std.mem.startsWith(u8, text, "<"))
        .{ .left, text[1..] }
    else if (std.mem.startsWith(u8, text, "0"))
        .{ .zero, text[1..] }
    else
        return null;
    if (digits.len == 0) return null;
    for (digits) |digit| if (!std.ascii.isDigit(digit)) return null;
    // XSH reserves the low two bits of a 32-bit spec for the alignment.
    const width = std.fmt.parseInt(u30, digits, 10) catch return null;
    if (width == 0) return null;
    return .{ .kind = kind, .width = width };
}

/// Words that begin a statement of their own only before what it takes, and
/// name an ordinary value anywhere else.
const value_heads = [_][]const u8{ "on", "cli", "exit", "cd", "env", "without", "nominal", "print", "eprint" };

const unsupported_heads = [_][]const u8{
    "enum",  "match",   "loop",  "defer",  "errdefer", "try",
    "within", "cli",   "spawn",   "yield",
    "until",  "every", "backoff", "atomically", "cd", "env",
    "without", "on", "nominal",
};

const keywords = [_][]const u8{
    "and",   "assert",              "break",  "const", "continue", "defer", "else",
    "enum",  "errdefer",            "export",  "false",  "for",   "guard",    "if",    "in",
    "let",   "loop",   "match",      "not",     "null",   "or",    "proc",     "pure",  "retry",
    "return", "run",   "spawn",      "stream",  "true",   "try",   "type",     "unless",
    "use",   "var",    "wait",       "when",    "while",  "with",  "yield",
};

const clause_keywords = [_][]const u8{ "until", "every", "backoff", "atomically", "within" };

const keyword_set: std.StaticStringMap(void) = names: {
    var names: [keywords.len + clause_keywords.len]struct { []const u8 } = undefined;
    for (&names, keywords ++ clause_keywords) |*name, word| name.* = .{word};
    break :names .initComptime(names);
};

fn isKeyword(word: []const u8) bool {
    return keyword_set.has(word);
}

fn isClauseKeyword(word: []const u8) bool {
    return eqlAny(word, &clause_keywords);
}

fn eqlAny(word: []const u8, set: []const []const u8) bool {
    for (set) |s| if (std.mem.eql(u8, word, s)) return true;
    return false;
}

fn isIdentText(word: []const u8) bool {
    if (word.len == 0) return false;
    if (!std.ascii.isAlphabetic(word[0]) and word[0] != '_') return false;
    for (word[1..]) |c| if (!std.ascii.isAlphanumeric(c) and c != '_') return false;
    return true;
}

fn hyphenatedTailEnd(source: []const u8, start: u32) u32 {
    var end = start;
    while (end < source.len and (std.ascii.isAlphanumeric(source[end]) or source[end] == '_' or source[end] == '-')) : (end += 1) {}
    return end;
}

fn bareWord(word: []const u8) ast.BareWord {
    if (isIdentText(word)) return .ident;
    if (std.mem.indexOfAny(u8, word, ".[") != null) return .dotted;
    if (std.mem.indexOfScalar(u8, word, '-') == null) return .other;
    if (!std.ascii.isAlphabetic(word[0]) and word[0] != '_') return .other;
    for (word) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-') return .other;
    return .hyphenated;
}

const RunOption = enum { timeout, accept, cpumax };

const RedirectOperator = struct { stream: ast.Redirect.Stream, append: bool, len: u32 };

fn redirectOperator(t: []const u8) ?RedirectOperator {
    const operators = [_]struct { []const u8, RedirectOperator }{
        .{ "2>>", .{ .stream = .stderr, .append = true, .len = 3 } },
        .{ "2>", .{ .stream = .stderr, .append = false, .len = 2 } },
        .{ ">>", .{ .stream = .stdout, .append = true, .len = 2 } },
        .{ ">", .{ .stream = .stdout, .append = false, .len = 1 } },
        .{ "<", .{ .stream = .stdin, .append = false, .len = 1 } },
    };
    for (operators) |entry| if (std.mem.startsWith(u8, t, entry[0])) {
        if (t.len > entry[0].len and (t[entry[0].len] == '&' or t[entry[0].len] == '<' or t[entry[0].len] == '>')) return null;
        return entry[1];
    };
    return null;
}

const RunOverlay = struct { name: Span, value_start: u32 };

fn runOverlay(text: []const u8, start: u32) ?RunOverlay {
    var scan = lexer.Lexer.init(text, start, @intCast(text.len));
    const name = scan.next();
    if (name.tag != .ident or name.span.start != start or isKeyword(text[start..name.span.end])) return null;
    const equals = scan.next();
    if (equals.tag != .eq) return null;
    var value_start = equals.span.end;
    while (value_start < text.len and (text[value_start] == ' ' or text[value_start] == '\t')) value_start += 1;
    return .{ .name = name.span, .value_start = value_start };
}

const RunValueForm = struct {
    kind: Kind,
    end: u32,

    const Kind = union(enum) { capture: ast.RunForm, stream: enum { text, bytes } };
};

fn runValueForm(t: []const u8, at: u32) ?RunValueForm {
    const forms = [_]struct { []const u8, RunValueForm.Kind }{
        .{ "", .{ .capture = .status } },
        .{ ".status", .{ .capture = .status } },
        .{ ".text", .{ .capture = .text } },
        .{ ".bytes", .{ .capture = .bytes } },
        .{ ".capture --text", .{ .capture = .capture_text } },
        .{ ".capture --bytes", .{ .capture = .capture_bytes } },
        .{ ".stream --text", .{ .stream = .text } },
        .{ ".stream --bytes", .{ .stream = .bytes } },
    };
    for (forms) |entry| {
        if (!std.mem.startsWith(u8, t[at..], entry[0])) continue;
        const end = at + @as(u32, @intCast(entry[0].len));
        if (end < t.len and !isWordEnd(t[end])) continue;
        return .{ .kind = entry[1], .end = end };
    }
    return null;
}

/// `Family.Variant {`, `Family.Variant)`, `module.Family.Variant {`, or `module.Family.Variant)` after `Err(` and its first name.
fn qualifiedVariantFollows(start: lexer.Lexer) bool {
    var probe = start;
    var segments: usize = 0;
    while (true) {
        const next = probe.next();
        if (next.tag == .lbrace or next.tag == .rparen) return segments != 0;
        if (next.tag != .dot or probe.next().tag != .ident) return false;
        segments += 1;
    }
}

/// Whether the text at `pos` is a `?` that can follow a command. XSH reads `??` as
/// one token, and in a command that is a word's text.
fn propagates(text: []const u8, pos: u32) bool {
    return text[pos] == '?' and (pos + 1 == text.len or text[pos + 1] != '?');
}

fn statementQuestion(text: []const u8, pos: u32) bool {
    return text[pos] == '?' and (pos + 1 == text.len or isWordEnd(text[pos + 1]));
}

/// Whether the `?` before `at` belongs to a `run` that is a value, and not to a word.
fn endsRunExpression(text: []const u8, at: u32) bool {
    return at >= text.len or isWordEnd(text[at]) or text[at] == ')' or text[at] == ']';
}

fn isWordEnd(c: u8) bool {
    return switch (c) {
        ' ', '\t', '\n', '\r', ';', '}', '#' => true,
        else => false,
    };
}

fn commandWordEnd(c: u8, mode: Parser.CommandScan) bool {
    return isWordEnd(c) or (mode != .ordinary and c == '|');
}

fn groupedRunStart(text: []const u8, at: u32) bool {
    if (text[at] != '(') return false;
    const next = std.mem.trimStart(u8, text[at + 1 ..], " \t");
    return std.mem.startsWith(u8, next, "\n") or std.mem.startsWith(u8, next, "\r\n");
}

/// A command argument that is an expression: a display string, a
/// parenthesized expression, or a call written without a space before `(`.
fn startsDollarInterpolation(text: []const u8) bool {
    return text.len >= 2 and text[0] == '$' and (text[1] == '{' or std.ascii.isAlphabetic(text[1]) or text[1] == '_');
}

fn startsTypedArgument(t: []const u8, at: u32) bool {
    if (t[at] == '(') return true;
    if (at + 1 < t.len and t[at + 1] == '"') switch (t[at]) {
        'f', 'e', 'p', 'g', 'b' => return true,
        else => {},
    };
    if (at + 2 < t.len and t[at] == 'f' and t[at + 1] == 'p' and t[at + 2] == '"') return true;
    var probe = lexer.Lexer.init(t, at, @intCast(t.len));
    var label = probe.next();
    if (label.tag != .ident and label.tag != .string) return false;
    while (true) {
        const next = probe.next();
        switch (next.tag) {
            .lparen, .lbracket => return next.span.start == label.span.end,
            .dot => {
                label = probe.next();
                if (label.tag != .ident or label.span.start != next.span.end) return false;
            },
            // `a?` goes on with what is taken of its value.
            .question => {
                if (next.span.start != label.span.end or next.span.end == t.len or (t[next.span.end] != '[' and t[next.span.end] != '.')) return false;
                label = next;
            },
            else => return false,
        }
    }
}

/// The `}` closing the `{` at `open`, skipping strings. A command word's
/// `${...}` may span lines and hold comments; a display string's `{...}`
/// may not.
fn matchBrace(t: []const u8, open: u32, multiline: bool) ?u32 {
    var depth: u32 = 0;
    var i = open;
    while (i < t.len) : (i += 1) {
        if (multiline and t[i] == '#') {
            while (i < t.len and t[i] != '\n') i += 1;
            continue;
        }
        if (multiline and t[i] == '\n') continue;
        switch (t[i]) {
            '{' => depth += 1,
            '}' => {
                depth -= 1;
                if (depth == 0) return i;
            },
            '"' => {
                const prefixed = i > 0 and t[i - 1] == 'f' and (i == 1 or !(std.ascii.isAlphanumeric(t[i - 2]) or t[i - 2] == '_'));
                var scan = lexer.Lexer.init(t, if (prefixed) i - 1 else i, @intCast(t.len));
                const token = scan.next();
                if (token.tag == .invalid or token.tag == .eof) return null;
                i = token.span.end - 1;
            },
            '\n' => return null,
            else => {},
        }
    }
    return null;
}

fn parseInt(digits: []const u8) ?i64 {
    if (std.mem.indexOfScalar(u8, digits, '_') != null) return null;
    if (std.mem.startsWith(u8, digits, "0o")) return std.fmt.parseInt(i64, digits[2..], 8) catch null;
    if (digits.len > 1 and digits[0] == '0') return null;
    return std.fmt.parseInt(i64, digits, 10) catch null;
}

fn orderingOperand(e: *ast.Expr) ?*ast.Expr {
    return switch (e.kind) {
        .binary => |b| if (b.op.isOrdering()) e else null,
        else => null,
    };
}

fn comparisonOperandText(source: Source, expression: *const ast.Expr) []const u8 {
    var operand = expression;
    while (operand.kind == .paren) operand = operand.kind.paren;
    return source.slice(operand.span);
}

fn mixedComparison(e: *ast.Expr) bool {
    const b = switch (e.kind) {
        .binary => |b| b,
        else => return false,
    };
    if (b.op.isEquality()) {
        return isOrderingExpr(b.lhs) or isOrderingExpr(b.rhs);
    }
    if (b.op.isOrdering()) {
        return isEqualityExpr(b.lhs) or isEqualityExpr(b.rhs);
    }
    return false;
}

fn isOrderingExpr(e: *ast.Expr) bool {
    return switch (e.kind) {
        .binary => |b| b.op.isOrdering(),
        else => false,
    };
}

fn isEqualityExpr(e: *ast.Expr) bool {
    return switch (e.kind) {
        .binary => |b| b.op.isEquality(),
        else => false,
    };
}

test "removed repeat reports both exact migration notes and recovers a range tree" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const text = "var total = 0\nrepeat 2 times {\n  total += 1\n}\n  repeat (total + 1) times { total += 1 }\nprint $total\n";
    const source = try Source.init(arena, "repeat.xsh", text);
    var diagnostics: diag.List = .{ .arena = arena };
    const program = try parse(arena, source, &diagnostics);
    try std.testing.expectEqual(@as(usize, 2), diagnostics.items.items.len);
    const expected_notes = [_][]const u8{
        "write `for _ in range(2) {`",
        "write `for _ in range(total + 1) { total += 1 }`",
    };
    const expected_heads = [_][]const u8{ "repeat 2 times", "repeat (total + 1) times" };
    for (diagnostics.items.items, expected_notes, expected_heads) |finding, note, head| {
        try std.testing.expectEqualStrings("parse.repeat-statement", finding.code);
        try std.testing.expectEqualStrings("`repeat N times` is written `for _ in range(N)`", finding.message);
        try std.testing.expectEqualStrings("write `for _ in range(N)`", finding.label);
        try std.testing.expectEqualStrings(note, finding.note.?);
        try std.testing.expectEqualStrings(head, text[finding.span.start..finding.span.end]);
    }
    try std.testing.expectEqual(@as(usize, 4), program.stmts.len);
    for (program.stmts[1..3]) |stmt| {
        try std.testing.expect(stmt.kind == .@"for");
        const loop = stmt.kind.@"for";
        try std.testing.expectEqualStrings("_", loop.binding.name);
        try std.testing.expect(loop.iterable.kind == .call);
        try std.testing.expectEqualStrings("range", loop.iterable.kind.call.callee);
        try std.testing.expectEqual(@as(usize, 1), loop.iterable.kind.call.args.len);
        try std.testing.expectEqual(@as(usize, 1), loop.body.stmts.len);
    }
}

test "repeat migration trims only one enclosing count pair" {
    const cases = [_]struct { written: []const u8, want: []const u8 }{
        .{ .written = "1 + 2", .want = "1 + 2" },
        .{ .written = "( 1 + 2 )", .want = "1 + 2" },
        .{ .written = "((1 + 2))", .want = "(1 + 2)" },
        .{ .written = "(1) + (2)", .want = "(1) + (2)" },
        .{ .written = "(\"(\")", .want = "(\"(\")" },
        .{ .written = "(\")\")", .want = "(\")\")" },
        .{ .written = "(\"()\")", .want = "\"()\"" },
    };
    for (cases) |case| try std.testing.expectEqualStrings(case.want, Parser.stripRepeatCountParens(case.written));
}

test "removed repeat migration spans a raw multiline count token" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const text = "repeat r\"\"\"left(\nright)\"\"\" times {}\nrepeat 2 times {}\n";
    const source = try Source.init(arena, "repeat_multiline.xsh", text);
    var diagnostics: diag.List = .{ .arena = arena };
    const program = try parse(arena, source, &diagnostics);
    try std.testing.expectEqual(@as(usize, 2), diagnostics.items.items.len);
    for (diagnostics.items.items) |finding| try std.testing.expectEqualStrings("parse.repeat-statement", finding.code);
    try std.testing.expectEqualStrings("write `for _ in range(r\"\"\"left(\nright)\"\"\") {}`", diagnostics.items.items[0].note.?);
    try std.testing.expectEqualStrings("write `for _ in range(2) {}`", diagnostics.items.items[1].note.?);
    try std.testing.expectEqual(@as(usize, 2), program.stmts.len);
    for (program.stmts) |stmt| try std.testing.expect(stmt.kind == .@"for");
}

test "unsupported generic schema arguments remain unsupported syntax" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const cases = [_][]const u8{
        "let x = raw.require_exact(Result[Int])\n",
        "let x = raw.require_stripped(Result[Str])\n",
        "let x = raw.require_exact(Result[List[Int]])\n",
    };
    for (cases) |text| {
        const source = try Source.init(arena, "schema.xsh", text);
        var diagnostics: diag.List = .{ .arena = arena };
        _ = try parse(arena, source, &diagnostics);
        try std.testing.expectEqual(@as(usize, 1), diagnostics.items.items.len);
        try std.testing.expectEqualStrings("zxsh.unsupported", diagnostics.items.items[0].code);
    }
}

test "statement match arms may end at their block but value arms still need separators" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const good = [_][]const u8{
        "match 1 { 1 => { print \"one\" } 2 => { print \"two\" } else => print \"other\" }\n",
        "match 1 { 1 => {} else => print \"other\" }\n",
        "match 1 { 1 => if true { print \"one\" } else { print \"bad\" } 2 => print \"two\"; else => print \"other\" }\n",
        "match 1 { 1 => for x in [1] { print $x } 2 => while false {} else => print \"other\" }\n",
        "match 1 { 1 => match 2 { 2 => {} else => {} } else => {} }\n",
        "match 1 { 1 => loop { break } else => {} }\n",
        "pure f(x: Int) -> Int { match x { 1 => guard false else { return 7 } 2 => { return 2 } else => 3 } }\n",
        "pure select(x: Str) -> Str { match x { \"a\" | \"b\" => { \"word\" } else => \"other\" } }\n",
    };
    const bad = [_][]const u8{
        "let x = match 1 { 1 => { 2 } else => 3 }\n",
        "match 1 { 1 => 2 else => 3 }\n",
        "match 1 { 1 => {name: \"one\"} else => {name: \"other\"} }\n",
        "match 1 { 1 => let x = { let y = 2; y } else => 3 }\n",
        "pure f(x: Int) -> Int { match x { 1 => return { let y = 2; y } else => 3 } }\n",
        "match 1 { 1 => defer { print \"one\" } else => print \"other\" }\n",
        "match 1 { 1 => tempdir path { print $path } else => print \"other\" }\n",
        "match 2 { else => {} 2 => print \"two\" }\n",
    };
    for (good) |text| {
        const source = try Source.init(arena, "match.xsh", text);
        var diagnostics: diag.List = .{ .arena = arena };
        _ = try parse(arena, source, &diagnostics);
        try std.testing.expect(!diagnostics.has());
    }
    for (bad) |text| {
        const source = try Source.init(arena, "match.xsh", text);
        var diagnostics: diag.List = .{ .arena = arena };
        _ = try parse(arena, source, &diagnostics);
        try std.testing.expect(diagnostics.has());
    }
}

test "grouped accept expressions retain authored options and command boundaries" {
    const cases = [_]struct { text: []const u8, accept: []const u8, target: []const u8, tail: ?[]const u8 }{
        .{ .text = "let codes = [0,1]\nrun.status --accept=(codes) sh --accept=[9]\n", .accept = "(codes)", .target = "sh", .tail = "--accept=[9]" },
        .{ .text = "run.status --accept=([0,1]) sh\n", .accept = "([0,1])", .target = "sh", .tail = null },
        .{ .text = "pure policy() -> List[Int] { [0,1] }\nrun.status --accept=(policy()) sh\n", .accept = "(policy())", .target = "sh", .tail = null },
        .{ .text = "let codes = [0,1]\nrun --accept=(codes) true ?\n", .accept = "(codes)", .target = "true", .tail = null },
        .{ .text = "let codes = [0,1]\nlet status = run.status --accept=(codes) sh\n", .accept = "(codes)", .target = "sh", .tail = null },
        .{ .text = "run.status --accept=(if true { [0] } else { [1] }) sh\n", .accept = "(if true { [0] } else { [1] })", .target = "sh", .tail = null },
    };
    for (cases) |case| {
        var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer state.deinit();
        const arena = state.allocator();
        const source = try Source.init(arena, "accept.xsh", case.text);
        var diagnostics: diag.List = .{ .arena = arena };
        const program = try parse(arena, source, &diagnostics);
        try std.testing.expect(!diagnostics.has());
        try std.testing.expect(program.stmts.len != 0);
        const command: ast.Command = switch (program.stmts[program.stmts.len - 1].kind) {
            .command => |command| command,
            .expr => |expression| blk: {
                try std.testing.expect(expression.kind == .run_capture);
                break :blk expression.kind.run_capture.command;
            },
            .let => |binding| blk: {
                try std.testing.expect(binding.value.kind == .run_capture);
                break :blk binding.value.kind.run_capture.command;
            },
            else => return error.TestUnexpectedResult,
        };
        try std.testing.expectEqual(ast.CommandKind.run, command.kind);
        const accept = command.accept orelse return error.TestUnexpectedResult;
        try std.testing.expect(accept.kind == .paren);
        try std.testing.expectEqualStrings(case.accept, case.text[accept.span.start..accept.span.end]);
        try std.testing.expect(command.timeout == null and command.cpumax == null);
        try std.testing.expectEqual(@as(usize, if (case.tail != null) 2 else 1), command.words.len);
        const target = command.words[0].span;
        try std.testing.expectEqualStrings(case.target, case.text[target.start..target.end]);
        if (case.tail) |tail| {
            const word = command.words[1].span;
            try std.testing.expectEqualStrings(tail, case.text[word.start..word.end]);
        }
    }
    const bad = [_][]const u8{
        "let codes = [0,1]\nrun.status --accept=(codes)sh\n",
        "let codes = [0,1]\nrun.status --accept=(codes sh\n",
        "run.status --timeout=(1s) sh\n",
        "run.status --cpumax=(80) sh\n",
    };
    for (bad) |text| {
        var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer state.deinit();
        const arena = state.allocator();
        const source = try Source.init(arena, "accept.xsh", text);
        var diagnostics: diag.List = .{ .arena = arena };
        _ = try parse(arena, source, &diagnostics);
        try std.testing.expect(diagnostics.has());
    }
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const duplicate = "let codes = [0,1]\nrun.status --accept=(codes) --accept=[0] sh\n";
    const source = try Source.init(arena, "accept.xsh", duplicate);
    var diagnostics: diag.List = .{ .arena = arena };
    _ = try parse(arena, source, &diagnostics);
    for (diagnostics.items.items) |finding| {
        if (std.mem.eql(u8, finding.code, "parse.run-option")) {
            try std.testing.expectEqualStrings("duplicate `--accept` option", finding.label);
            return;
        }
    }
    return error.TestUnexpectedResult;
}

test "an ungrouped simple alternative alias does not bind earlier alternatives" {
    const cases = [_]struct { source: []const u8, rejected: ?[]const u8 }{
        .{ .source = "let result = match 1 { 1 | 2 as original => 1, else => 0 }\n", .rejected = "2 as original" },
        .{ .source = "let result = match 1 { 1 | 2 | 3 as original => 1, else => 0 }\n", .rejected = "3 as original" },
        .{ .source = "let result = match 1 { 1 | (2 | 3) as original => 1, else => 0 }\n", .rejected = "(2 | 3) as original" },
        .{ .source = "let result = match 1 { (1 | 2) | 3 as original => 1, else => 0 }\n", .rejected = "3 as original" },
        .{ .source = "let result = match -1 { -1 | 2 as original => 1, else => 0 }\n", .rejected = "2 as original" },
        .{ .source = "let result = match 1.0 { 1.0 | 2.0 as original => 1, else => 0 }\n", .rejected = "2.0 as original" },
        .{ .source = "let result = match \"a\" { \"a\" | \"b\" as original => 1, else => 0 }\n", .rejected = "\"b\" as original" },
        .{ .source = "let result = match b\"a\" { b\"a\" | b\"b\" as original => 1, else => 0 }\n", .rejected = "b\"b\" as original" },
        .{ .source = "let result = match [1] { [value] | [value] as original => value, else => 0 }\n", .rejected = "[value] as original" },
        .{ .source = "let result = match 1 { (1 | 2) as original => original, else => 0 }\n", .rejected = null },
        .{ .source = "let result = match [1] { ([value] | [value]) as original => value, else => 0 }\n", .rejected = null },
        .{ .source = "let result = match 1 { 1 as original => original, else => 0 }\n", .rejected = null },
        .{ .source = "let result = match 1 { ((1 | 2)) as original => original, else => 0 }\n", .rejected = null },
    };
    for (cases) |case| {
        var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer state.deinit();
        const source = try Source.init(state.allocator(), "alias.xsh", case.source);
        var diagnostics: diag.List = .{ .arena = state.allocator() };
        _ = try parse(state.allocator(), source, &diagnostics);
        if (case.rejected) |span| {
            try std.testing.expectEqual(@as(usize, 1), diagnostics.items.items.len);
            const finding = diagnostics.items.items[0];
            try std.testing.expectEqualStrings("check.pattern-alternative-binding", finding.code);
            try std.testing.expectEqualStrings("pattern alternatives must bind the same names with identical resolved types", finding.label);
            try std.testing.expectEqualStrings(span, case.source[finding.span.start..finding.span.end]);
        } else try std.testing.expectEqual(@as(usize, 0), diagnostics.items.items.len);
    }
}

test "structural alternatives continue only after a consumed pipe" {
    const cases = [_]struct { source: []const u8, accepted: bool, count: usize }{
        .{ .source = "let result = match [7, 9] { [value, 1] | [1, value] | [value, 9] => value, else => 0 }\n", .accepted = true, .count = 3 },
        .{ .source = "let result = match [7, 9] { [value, 1] |\n  [1, value] | # comment\n  [value, 9] => value, else => 0 }\n", .accepted = true, .count = 3 },
        .{ .source = "let result = match [3, 4] { (\n[value, 1] |\n[1, value] |\n[3, value]\n) as original => value + original.len(), else => 0 }\n", .accepted = true, .count = 3 },
        .{ .source = "let result = match [7,9] { [value,1] |\n else => 0 }\n", .accepted = false, .count = 0 },
        .{ .source = "let result = match [7,9] { [value,1]\n | [1,value] => value, else => 0 }\n", .accepted = false, .count = 0 },
        .{ .source = "let result = match [7,9] { [value,1] |\n | [1,value] => value, else => 0 }\n", .accepted = false, .count = 0 },
        .{ .source = "let result = match [7,9] { [value,1] |\n [1,other] => value, else => 0 }\n", .accepted = true, .count = 2 },
    };
    for (cases) |case| {
        var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer state.deinit();
        const source = try Source.init(state.allocator(), "alternative.xsh", case.source);
        var diagnostics: diag.List = .{ .arena = state.allocator() };
        const program = try parse(state.allocator(), source, &diagnostics);
        if (!case.accepted) {
            try std.testing.expect(diagnostics.items.items.len != 0);
            continue;
        }
        try std.testing.expectEqual(@as(usize, 0), diagnostics.items.items.len);
        const value = program.stmts[0].kind.let.value;
        try std.testing.expect(value.kind == .scalar_match);
        const pattern = value.kind.scalar_match.arms[0].structural_pattern.?;
        try std.testing.expect(pattern == .alternation);
        try std.testing.expectEqual(case.count, pattern.alternation.patterns.len);
        for (pattern.alternation.patterns) |alternative| try std.testing.expect(alternative == .list);
    }
}

test "committed match groups report their written comma without unsupported fallback" {
    const invalid = [_]struct { source: []const u8, column: u32 }{
        .{ .source = "let result = match 1 { (1, 2) => 1 else => 0 }\n", .column = 26 },
        .{ .source = "let result = match 1 { (1,) => 1 else => 0 }\n", .column = 26 },
        .{ .source = "let result = match 1 { (value, other) => 1 else => 0 }\n", .column = 30 },
        .{ .source = "let result = match [1] { ([1], [2]) => 1 else => 0 }\n", .column = 30 },
        .{ .source = "let result = match 1 { ((1, 2)) => 1 else => 0 }\n", .column = 27 },
    };
    for (invalid) |case| {
        var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer state.deinit();
        const arena = state.allocator();
        const source = try Source.init(arena, "grouped.xsh", case.source);
        var diagnostics: diag.List = .{ .arena = arena };
        _ = try parse(arena, source, &diagnostics);
        try std.testing.expect(diagnostics.items.items.len != 0);
        const finding = diagnostics.items.items[0];
        try std.testing.expectEqualStrings("parse.expected-token", finding.code);
        try std.testing.expectEqualStrings("expected `)` after grouped pattern", finding.message);
        try std.testing.expectEqualStrings(finding.message, finding.label);
        try std.testing.expectEqual(case.column - 1, finding.span.start);
        try std.testing.expectEqual(case.column, finding.span.end);
        for (diagnostics.items.items) |other| try std.testing.expect(!std.mem.eql(u8, other.code, "zxsh.unsupported"));
    }
    {
        var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer state.deinit();
        const text = "let rejected = match 1 { ((1, 2)) => 1 else => 0 }\nlet following = 3\n";
        const source = try Source.init(state.allocator(), "grouped.xsh", text);
        var diagnostics: diag.List = .{ .arena = state.allocator() };
        const program = try parse(state.allocator(), source, &diagnostics);
        try std.testing.expect(diagnostics.has());
        try std.testing.expectEqual(@as(usize, 1), program.stmts.len);
        try std.testing.expect(program.stmts[0].kind == .let);
        try std.testing.expectEqualStrings("following", program.stmts[0].kind.let.name);
    }
    const valid = [_][]const u8{
        "let result = match 1 { (1) => 1, else => 0 }\n",
        "let result = match 1 { (1 | 2) => 1, else => 0 }\n",
        "let result = match [1] { ([1] | [2]) => 1, else => 0 }\n",
        "let result = match 1 { ((1 | 2)) => 1, else => 0 }\n",
    };
    for (valid) |text| {
        var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer state.deinit();
        const source = try Source.init(state.allocator(), "grouped.xsh", text);
        var diagnostics: diag.List = .{ .arena = state.allocator() };
        _ = try parse(state.allocator(), source, &diagnostics);
        try std.testing.expect(!diagnostics.has());
    }
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const source = try Source.init(state.allocator(), "ordinary.xsh", "let result = (1, 2)\n");
    var diagnostics: diag.List = .{ .arena = state.allocator() };
    _ = try parse(state.allocator(), source, &diagnostics);
    try std.testing.expect(diagnostics.has());
    for (diagnostics.items.items) |finding| try std.testing.expect(!std.mem.eql(u8, finding.message, "expected `)` after grouped pattern"));
}

test "grouped scalar pattern tests reject every simple written alias" {
    const cases = [_]struct { source: []const u8, starts: []const u32, ends: []const u32 }{
        .{ .source = "let result = 1 is (1 as value | 2 as value)\n", .starts = &.{ 20, 33 }, .ends = &.{ 30, 43 } },
        .{ .source = "let result = 1 is (1 as value)\n", .starts = &.{20}, .ends = &.{30} },
        .{ .source = "let result = \"a\" is (\"a\" as word | \"b\" as word)\n", .starts = &.{ 22, 36 }, .ends = &.{ 33, 47 } },
        .{ .source = "let result = -1 is (-1 as value | 1 as value)\n", .starts = &.{ 21, 35 }, .ends = &.{ 32, 45 } },
    };
    for (cases) |case| {
        var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer state.deinit();
        const source = try Source.init(state.allocator(), "grouped-test.xsh", case.source);
        var diagnostics: diag.List = .{ .arena = state.allocator() };
        _ = try parse(state.allocator(), source, &diagnostics);
        try std.testing.expectEqual(case.starts.len, diagnostics.items.items.len);
        for (diagnostics.items.items, case.starts, case.ends) |finding, start, end| {
            try std.testing.expectEqualStrings("check.pattern-test-binding", finding.code);
            try std.testing.expectEqualStrings("pattern tests cannot contain aliases", finding.message);
            try std.testing.expectEqualStrings(finding.message, finding.label);
            try std.testing.expectEqual(start - 1, finding.span.start);
            try std.testing.expectEqual(end - 1, finding.span.end);
        }
    }
    const valid = [_][]const u8{
        "let result = 1 is (1 | 2)\n",
        "let result = match 1 { (1 | 2) as value => value, else => 0 }\n",
    };
    for (valid) |text| {
        var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer state.deinit();
        const source = try Source.init(state.allocator(), "grouped-test.xsh", text);
        var diagnostics: diag.List = .{ .arena = state.allocator() };
        _ = try parse(state.allocator(), source, &diagnostics);
        try std.testing.expect(!diagnostics.has());
    }
}
