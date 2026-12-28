//! The syntax tree that `xsht fmt` lays out: what the author wrote, form by
//! form, where the checker's tree keeps only what it means. The parser follows
//! the one of XSH, and reads only text that zxsh's own parser accepted, so
//! anything it does not expect is `error.Unsupported` and has no diagnostic.

const std = @import("std");
const ast = @import("ast.zig");

pub const Error = error{ Unsupported, OutOfMemory };
pub const Name = []const u8;

pub const Span = struct {
    start: usize,
    end: usize,

    pub fn slice(self: Span, source: []const u8) []const u8 {
        return source[self.start..self.end];
    }
};

pub const Expr = struct {
    span: Span,
    kind: Kind,
    /// Added by the expansion of a sugar statement: its span only places it.
    synthetic: bool = false,

    pub const Kind = union(enum) {
        null,
        bool: bool,
        /// A number, duration or regex as it is printed.
        int: []const u8,
        float: []const u8,
        duration: []const u8,
        regex: []const u8,
        str,
        path_str,
        glob_str,
        bytes,
        env_string: Name,
        fmt_string: []const FmtPart,
        path_fmt_string: []const FmtPart,
        ident: Name,
        item,
        list: []const Element,
        list_comp: struct { expr: *Expr, qualifiers: []const Qualifier },
        map_comp: struct { key: *Expr, value: *Expr, qualifiers: []const Qualifier },
        record: []const Field,
        @"if": struct { branches: []const ValueBranch, else_value: *Expr },
        match: struct { value: *Expr, arms: []const ValueArm },
        pattern_test: struct { value: *Expr, pattern: *Pattern },
        pattern_condition: struct { value: *Expr, pattern: *Pattern },
        unary: struct { op: UnaryOp, expr: *Expr },
        binary: struct { op: BinaryOp, left: *Expr, right: *Expr },
        call: struct { callee: *Expr, args: []const Arg },
        /// `input |> call(_)`
        value_pipeline_call: struct { input: *Expr, call: *Expr },
        field: struct { base: *Expr, name: Name },
        null_safe_field: struct { base: *Expr, name: Name },
        index: struct { base: *Expr, index: *Expr, guarded: bool },
        slice: struct { base: *Expr, start: ?*Expr, end: ?*Expr, guarded: bool },
        pipeline: struct { input: *Expr, stages: []const PipeStage },
        /// A pipeline of stream stages only.
        structured: struct { input: *Expr, stages: []const PipeStage },
        run: *Run,
        spawn_run: *Run,
        spawn_command: *Expr,
        wait: *Expr,
        @"try": *Expr,
        capture: *Block,
        codec_schema: struct { name: Name, format: *Expr, input: *Expr, schema: *Type },
        json_schema: *Type,
        require: struct { value: *Expr, schema: ?*Type, method: Name },
        convert: struct { value: *Expr, target: *Type },
        collect: *Block,
        loop: *Block,
        retry: struct { backoff: bool, delays: []const *Expr, pattern: ?*Pattern, block: *Block },
        value_block: *Block,
        error_context: struct { message: *Expr, block: *Block },
        context_scope: struct { kind: ScopeKind, input: *Expr, block: *Block, value_body: bool },
        tempdir_scope: struct { path: ?*Expr, block: *Block, value_body: bool },
        resource_scope: struct { bindings: []const Binding, block: *Block, value_body: bool },
    };
};

pub const ScopeKind = enum { cwd, env, within };
pub const UnaryOp = enum { not, neg };

pub const BinaryOp = enum {
    fallback,
    @"or",
    @"and",
    eq,
    ne,
    lt,
    le,
    gt,
    ge,
    in,
    not_in,
    add,
    sub,
    mul,
    div,
    rem,
    @"union",
    intersect,

    pub fn text(self: BinaryOp) []const u8 {
        return switch (self) {
            .fallback => "??",
            .@"or" => "or",
            .@"and" => "and",
            .eq => "==",
            .ne => "!=",
            .lt => "<",
            .le => "<=",
            .gt => ">",
            .ge => ">=",
            .in => "in",
            .not_in => "not in",
            .add => "+",
            .sub => "-",
            .mul => "*",
            .div => "/",
            .rem => "%",
            .@"union" => "|",
            .intersect => "&",
        };
    }

    pub fn precedence(self: BinaryOp) u8 {
        return switch (self) {
            .fallback, .@"or" => 1,
            .@"and" => 2,
            .eq, .ne => 3,
            .lt, .le, .gt, .ge, .in, .not_in => 4,
            .add, .sub, .@"union" => 5,
            .mul, .div, .rem, .intersect => 6,
        };
    }

    pub fn rightPrecedence(self: BinaryOp) u8 {
        return if (self == .fallback) self.precedence() else self.precedence() + 1;
    }

    /// Whether a line may begin with the operator.
    pub fn continuesLine(self: BinaryOp) bool {
        return switch (self) {
            .sub, .div, .@"union", .intersect => false,
            else => true,
        };
    }

    pub fn isOrdering(self: BinaryOp) bool {
        return switch (self) {
            .lt, .le, .gt, .ge => true,
            else => false,
        };
    }

    pub fn isComparison(self: BinaryOp) bool {
        return switch (self) {
            .eq, .ne, .in, .not_in => true,
            else => self.isOrdering(),
        };
    }

    pub fn isLogical(self: BinaryOp) bool {
        return self == .fallback or self == .@"or" or self == .@"and";
    }
};

pub const pattern_test_precedence = 3;
pub const conversion_precedence = 7;
pub const prefix_precedence = 8;
pub const prefix_operand_precedence = 9;

pub const FmtPart = union(enum) {
    /// The text after its escapes are read.
    text: []const u8,
    expr: struct { expr: *Expr, spec: ?Spec },

    pub const Spec = struct { kind: u8, width: usize };
};

pub const Element = struct { value: *Expr, splice: ?Span };

pub const Qualifier = struct {
    span: Span,
    kind: union(enum) {
        @"for": struct { target: *Target, iter: *Expr },
        @"if": *Expr,
    },
};

pub const Field = struct {
    span: Span,
    /// The first name is written as a string.
    quoted: bool = false,
    kind: union(enum) {
        computed: struct { key: *Expr, value: *Expr },
        /// `name: value` or `a.b: value`
        named: struct { path: []const Name, value: *Expr },
        shorthand: Name,
        spread: *Expr,
    },
};

pub const Arg = struct {
    span: Span,
    kind: union(enum) {
        positional: *Expr,
        spread: *Expr,
        splice: *Expr,
        /// Without a value, `name:` stands for `name: name`.
        named: struct { name: Name, value: ?*Expr },
    },

    pub fn value(self: Arg) ?*Expr {
        return switch (self.kind) {
            .positional, .spread, .splice => |expr| expr,
            .named => |named| named.value,
        };
    }
};

pub const PipeStage = struct {
    span: Span,
    kind: union(enum) {
        expr: *Expr,
        stream: StreamStage,
    },
};

pub const StreamStage = struct { info: *const StageInfo, block: ?*Block, args: []const Arg };

pub const StageInfo = struct {
    name: Name,
    /// The stage takes a `{ ... }` block after its arguments.
    block: bool = false,
    /// The stage takes an expression in place of the block.
    inlined: bool = false,
    parens_when_empty: bool = false,
};

pub const stream_stages = [_]StageInfo{
    .{ .name = "where", .block = true, .inlined = true },
    .{ .name = "map", .block = true, .inlined = true },
    .{ .name = "par-map", .block = true, .inlined = true },
    .{ .name = "each", .block = true, .inlined = true },
    .{ .name = "batch", .block = true },
    .{ .name = "sort" },
    .{ .name = "sort-by", .block = true, .inlined = true },
    .{ .name = "take", .parens_when_empty = true },
    .{ .name = "drop", .parens_when_empty = true },
    .{ .name = "first", .parens_when_empty = true },
    .{ .name = "last", .parens_when_empty = true },
    .{ .name = "unique-by", .block = true, .inlined = true },
    .{ .name = "enumerate", .parens_when_empty = true },
    .{ .name = "zip", .parens_when_empty = true },
    .{ .name = "range", .parens_when_empty = true },
    .{ .name = "repeat", .parens_when_empty = true },
    .{ .name = "tee", .block = true, .inlined = true },
    .{ .name = "sum" },
    .{ .name = "min" },
    .{ .name = "max" },
    .{ .name = "group-by", .block = true, .inlined = true },
    .{ .name = "fold", .block = true, .parens_when_empty = true },
    .{ .name = "reduce", .block = true, .parens_when_empty = true },
    .{ .name = "flat-map", .block = true, .inlined = true },
    .{ .name = "any", .block = true, .inlined = true },
    .{ .name = "all", .block = true, .inlined = true },
    .{ .name = "shuffle" },
    .{ .name = "table.print" },
    .{ .name = "text.lines" },
    .{ .name = "bytes.chunks" },
    .{ .name = "json.lines" },
    .{ .name = "json.stream" },
    .{ .name = "count", .block = true, .parens_when_empty = true },
    .{ .name = "collect", .block = true, .parens_when_empty = true },
    .{ .name = "reduce-by", .block = true },
};

pub fn streamStage(name: []const u8) ?*const StageInfo {
    for (&stream_stages) |*stage| if (std.mem.eql(u8, stage.name, name)) return stage;
    return null;
}

pub const ValueBranch = struct { condition: *Expr, value: *Expr };
/// `is_else`: the arm is written `else =>`.
pub const ValueArm = struct { pattern: *Pattern, guard: ?*Expr, value: *Expr, is_else: bool, span: Span };
pub const Binding = struct { name: Name, value: *Expr };

pub const Type = struct {
    span: Span,
    kind: union(enum) {
        named: Name,
        qualified: struct { namespace: Name, name: Name },
        /// `List[T]`, `Map[K, V]` and the other built-in constructors.
        built_in: struct { name: Name, args: []const *Type },
        applied: struct { base: *Type, args: []const *Type },
        optional: *Type,
        callable: struct { pure: bool, params: []const Param, effects: ?[]const ast.Effect, returns: *Type },
    },
};

pub const Param = struct { name: Name, annotation: ?*Type, default: ?*Expr, rest: bool };

pub const Pattern = struct {
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        group: *Pattern,
        alias: struct { pattern: *Pattern, name: Name },
        wildcard,
        /// A binding, or in a pattern test the name of a type or variant.
        name: Name,
        type: struct { binding: ?Name, ty: *Type },
        literal: *Expr,
        record: struct { fields: []const PatternField, rest: bool },
        list: struct { elements: []const *Pattern, rest: ?*Pattern },
        alternation: []const *Pattern,
        constructor: struct { name: Name, arg: ?*Pattern },
        variant: struct { family: Name, variant: Name, fields: []const PatternField },
        facet: Name,
        tuple: []const *Pattern,
        /// An f-string that is matched.
        text,
    };
};

pub const PatternField = struct { name: Name, pattern: *Pattern, span: Span };

pub const Target = struct {
    span: Span,
    kind: union(enum) {
        name: Name,
        record: struct { fields: []const TargetField, rest: bool },
    },
};

pub const TargetField = struct { name: Name, target: *Target };

pub const AssignTarget = union(enum) {
    name: Name,
    env: Name,
    field: struct { base: *AssignTarget, name: Name },
    index: struct { base: *AssignTarget, index: *Expr },
};

pub const Block = struct {
    span: Span,
    params: []const Name,
    statements: []const *Stmt,
    /// The parameter is written before the brace: `tempdir NAME {`.
    binder: bool = false,
    /// `without EFFECT, ... {`
    without: ?[]const ast.Effect = null,
};

pub const Value = union(enum) { expr: *Expr, run: *Run };

pub const Run = struct {
    span: Span,
    segments: []const Segment,
    /// `try run`
    captured: bool = false,
    /// The statement has a `?` of its own.
    propagated: bool = false,

    pub const Segment = struct {
        span: Span,
        head: []const u8,
        options: []const Option,
        env: []const Assignment,
        grouped: bool,
        target: Word,
        tail: []const Operand,
    };

    pub const Option = struct { name: Name, value: *Expr };
    pub const Assignment = struct { name: Name, value: Word, span: Span };
    pub const Operand = union(enum) { word: Word, redirection: Redirection };
    pub const Redirection = struct { operator: []const u8, target: Word, span: Span };
};

/// One argument of a command.
pub const Word = struct {
    span: Span,
    kind: union(enum) {
        parts: []const Part,
        splice_name: Name,
        splice_expr: *Expr,
        typed: *Expr,
    },

    pub const Part = union(enum) {
        bare: []const u8,
        /// The text after its escapes are read.
        quoted: []const u8,
        /// `$name`
        shorthand: *Expr,
        /// `${expr}`
        interpolation: *Expr,
    };
};

pub const Command = struct {
    kind: union(enum) {
        call: struct { name: Name, args: []const Word },
        run: *Run,
    },
    propagated: bool,
};

pub const Function = struct {
    word: Kind,
    name: Name,
    params: []const Param = &.{},
    effects: ?[]const ast.Effect = null,
    returns: ?*Type = null,
    metadata: ?*Expr = null,
    body: *Block,

    pub const Kind = enum { proc, cli, pure, stream, @"test" };
};

pub const TypeDef = struct {
    name: Name,
    params: []const Name = &.{},
    nominal: bool = false,
    /// `LOW..=HIGH` as it is printed.
    range: ?[]const u8 = null,
    body: union(enum) {
        alias: *Type,
        record: []const SchemaField,
        module: struct { exact: bool, entries: []const ModuleEntry },
        variants: []const Variant,
    },

    pub const SchemaField = struct { name: Name, ty: *Type, default: ?*Expr, span: Span };
    pub const Variant = struct { name: Name, fields: []const *Type, wire: ?*Expr, span: Span };
    pub const ModuleEntry = struct {
        name: Name,
        optional: bool,
        kind: union(enum) {
            value: *Type,
            proc: struct { params: []const Param, effects: ?[]const ast.Effect, returns: *Type },
            pure: struct { params: []const Param, returns: *Type },
        },
    };
};

pub const ErrorDef = struct {
    name: Name,
    variants: []const ErrorVariant,

    pub const ErrorVariant = struct { name: Name, fields: []const ErrorField, facets: []const Name, span: Span };
    pub const ErrorField = struct { name: Name, ty: *Type };
};

pub const Branch = struct { condition: *Expr, block: *Block };
pub const Arm = struct { pattern: *Pattern, guard: ?*Expr, block: *Block, is_else: bool };

pub const Stmt = struct {
    /// Up to and with the line break or `;` that ends the statement, or up to
    /// the closing brace of a compound one.
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        use: struct { path: []const Name, alias: ?Name },
        @"export": *Stmt,
        type_def: *TypeDef,
        error_def: *ErrorDef,
        binding: struct { word: BindingWord, target: *Target, ty: ?*Type, value: Value },
        assign: struct { target: *AssignTarget, op: []const u8, value: Value },
        function: *Function,
        signal_hook: struct { signal: Name, pre_cancel: ?[]const u8, effects: []const ast.Effect, body: *Block },
        @"return": ?Value,
        yield: Value,
        yield_delegate: *Expr,
        @"defer": struct { word: Name, value: Value },
        @"if": struct { branches: []const Branch, else_block: ?*Block },
        @"while": struct { condition: *Expr, block: *Block },
        @"for": struct { target: *Target, iter: *Expr, block: *Block },
        loop: *Block,
        guard_let: struct { target: *Target, ty: ?*Type, value: Value, else_block: *Block },
        assert: struct { condition: *Expr, message: ?*Expr },
        @"break": ?*Expr,
        @"continue",
        exit: *Expr,
        match: struct { value: *Expr, arms: []const Arm },
        command: *Command,
        /// A name alone at the end of a block, which is a value and no command.
        tail_name: Name,
        expr: *Expr,

        // The forms that stand for others, which `xsht desugar` writes out.

        /// `STMT when CONDITION`, or `unless`.
        guarded: struct { stmt: *Stmt, negate: bool, condition: *Expr, word: Span },
        guard: struct { condition: *Expr, else_block: *Block, word: Span },
        fail: struct { failure: *Expr, word: Span },
        atomically: struct { dest: *Expr, name: *Target, body: *Block, word: Span, replace: Span, as: Span },
        for_index: struct { index: *Target, item: *Target, source: *Expr, body: *Block, word: Span },
        wait_until: struct { condition: *Expr, limit: *Expr, pace: Pace, wait: Span, until: Span, within: Span },
    };

    pub const BindingWord = enum { let, @"const", @"var" };
    pub const Pace = union(enum) {
        default,
        every: struct { word: Span, interval: *Expr },
        backoff: struct { word: Span, first: *Expr, cap: *Expr },
    };
};

pub const Tree = struct {
    statements: []const *Stmt,
    comments: []const Span,
    /// The statements that stand for others.
    sugars: []const Span,
};

pub fn parse(arena: std.mem.Allocator, source: []const u8) Error!Tree {
    const tokens = try lex(arena, source, 0, source.len);
    var sugars: std.ArrayList(Span) = .empty;
    var parser: Parser = .{ .arena = arena, .source = source, .tokens = tokens, .sugars = &sugars };
    var statements: std.ArrayList(*Stmt) = .empty;
    parser.skipSeparators();
    while (!parser.at(.eof)) {
        try statements.append(arena, try parser.parseStatement());
        parser.skipSeparators();
    }
    var comments: std.ArrayList(Span) = .empty;
    for (tokens) |token| if (token.tag == .comment) try comments.append(arena, token.span());
    return .{ .statements = statements.items, .comments = comments.items, .sugars = sugars.items };
}

// ---------------------------------------------------------------------------
// Tokens

pub const Tag = enum {
    ident,
    /// A name with a `-` in it.
    proc_ident,
    keyword,
    int,
    float,
    duration,
    string,
    path_string,
    glob_string,
    env_string,
    fmt_string,
    path_fmt_string,
    bytes,
    regex,
    comment,
    newline,
    lparen,
    rparen,
    lbrace,
    rbrace,
    lbracket,
    rbracket,
    comma,
    colon,
    semicolon,
    dot,
    at,
    question,
    question_question,
    last_status,
    dollar_lbrace,
    dollar_ident,
    arrow,
    fat_arrow,
    equals,
    eq_eq,
    bang,
    bang_eq,
    lt,
    le,
    gt,
    ge,
    plus,
    minus,
    star,
    slash,
    percent,
    pipe,
    pipe_gt,
    amp,
    gt_gt,
    error_gt,
    error_gt_gt,
    eof,
};

pub const Keyword = enum {
    @"and",
    assert,
    atomically,
    backoff,
    @"break",
    @"continue",
    @"defer",
    @"else",
    @"enum",
    @"errdefer",
    every,
    @"export",
    false,
    @"for",
    guard,
    @"if",
    in,
    let,
    @"const",
    loop,
    match,
    not,
    null,
    @"or",
    proc,
    pure,
    retry,
    @"try",
    @"return",
    run,
    spawn,
    stream,
    true,
    type,
    unless,
    until,
    use,
    @"var",
    wait,
    when,
    @"while",
    with,
    within,
    yield,
};

pub fn keywordNamed(text: []const u8) ?Keyword {
    return std.meta.stringToEnum(Keyword, text);
}

pub const Token = struct {
    tag: Tag,
    keyword: ?Keyword = null,
    start: usize,
    end: usize,

    pub fn span(self: Token) Span {
        return .{ .start = self.start, .end = self.end };
    }
};

/// The tokens of `source[start..end]`, with an `eof` at the end.
pub fn lex(arena: std.mem.Allocator, source: []const u8, start: usize, end: usize) Error![]const Token {
    var tokens: std.ArrayList(Token) = .empty;
    var lexer: Lexer = .{ .source = source[0..end], .at = start };
    while (try lexer.next()) |token| try tokens.append(arena, token);
    try tokens.append(arena, .{ .tag = .eof, .start = end, .end = end });
    return tokens.items;
}

const Quoted = struct {
    tag: Tag,
    raw: bool,
    delimiter_len: usize,
    content_start: usize,
    content_end: usize,
    end: usize,
};

const quoted_forms = [_]struct { prefix: []const u8, tag: Tag, raw: bool = false }{
    .{ .prefix = "rx", .tag = .regex, .raw = true },
    .{ .prefix = "fp", .tag = .path_fmt_string },
    .{ .prefix = "b", .tag = .bytes },
    .{ .prefix = "p", .tag = .path_string },
    .{ .prefix = "g", .tag = .glob_string },
    .{ .prefix = "e", .tag = .env_string, .raw = true },
    .{ .prefix = "f", .tag = .fmt_string },
    .{ .prefix = "r", .tag = .string, .raw = true },
    .{ .prefix = "", .tag = .string },
};

fn quotedForm(source: []const u8, start: usize) ?usize {
    for (quoted_forms, 0..) |form, index| {
        const quote = start + form.prefix.len;
        if (std.mem.startsWith(u8, source[start..], form.prefix) and quote < source.len and source[quote] == '"') return index;
    }
    return null;
}

/// The quoted literal at `start`, or null where none is or it has no end.
fn scanQuoted(source: []const u8, start: usize) ?Quoted {
    const form = quoted_forms[quotedForm(source, start) orelse return null];
    const quote = start + form.prefix.len;
    const delimiter: []const u8 = if (std.mem.startsWith(u8, source[quote..], "\"\"\"")) "\"\"\"" else "\"";
    const formatted = form.tag == .fmt_string or form.tag == .path_fmt_string;
    const word = form.tag == .string and !form.raw;
    var at = quote + delimiter.len;
    while (at < source.len) {
        if (std.mem.startsWith(u8, source[at..], delimiter)) return .{
            .tag = form.tag,
            .raw = form.raw,
            .delimiter_len = delimiter.len,
            .content_start = quote + delimiter.len,
            .content_end = at,
            .end = at + delimiter.len,
        };
        const c = source[at];
        if (formatted and (c == '{' or c == '}')) {
            if (at + 1 < source.len and source[at + 1] == c) {
                at += 2;
            } else if (c == '{') {
                at = (interpolationEnd(source, at + 1) orelse return null) + 1;
            } else at += 1;
        } else if (word and c == '$' and at + 1 < source.len and source[at + 1] == '{') {
            at = if (wordInterpolationEnd(source, at + 2)) |close| close + 1 else at + 2;
        } else if (delimiter.len == 1 and (c == '\n' or c == '\r')) {
            return null;
        } else at = if (c == '\\' and !form.raw) escapeEnd(source, at) else at + 1;
    }
    return null;
}

/// The end of the quoted literal whose prefix starts at `start`.
pub fn quotedEnd(source: []const u8, start: usize) ?usize {
    return if (scanQuoted(source, start)) |quoted| quoted.end else null;
}

/// The end of the value in the `${` whose value starts at `start`.
pub fn interpolatedEnd(source: []const u8, start: usize) ?usize {
    return wordInterpolationEnd(source, start);
}

fn escapeEnd(source: []const u8, at: usize) usize {
    if (std.mem.startsWith(u8, source[at..], "\\u{")) {
        var close = at + 3;
        while (close < source.len and std.ascii.isHex(source[close])) close += 1;
        return if (close < source.len and source[close] == '}') close + 1 else close;
    }
    if (std.mem.startsWith(u8, source[at..], "\\\r\n")) return at + 3;
    return @min(at + 2, source.len);
}

/// The `}` that ends the interpolation of an f-string whose expression starts
/// at `start`: the first outside every bracket and literal in it.
fn interpolationEnd(source: []const u8, start: usize) ?usize {
    var lexer: Lexer = .{ .source = source, .at = start };
    var depth: usize = 0;
    while (true) {
        const token = (lexer.next() catch return null) orelse return null;
        switch (token.tag) {
            .lparen, .lbracket, .lbrace, .dollar_lbrace => depth += 1,
            .rparen, .rbracket => depth -|= 1,
            .rbrace => {
                if (depth == 0) return token.start;
                depth -= 1;
            },
            .comment => return null,
            else => {},
        }
    }
}

/// The `}` that ends the `${` whose expression starts at `start`.
fn wordInterpolationEnd(source: []const u8, start: usize) ?usize {
    var at = start;
    var depth: usize = 0;
    while (at < source.len) {
        if (quotedForm(source, at) != null) {
            at = (scanQuoted(source, at) orelse return null).end;
            continue;
        }
        switch (source[at]) {
            '#' => {
                while (at < source.len and source[at] != '\n' and source[at] != '\r') at += 1;
                continue;
            },
            '(', '[', '{' => depth += 1,
            ')', ']' => depth -|= 1,
            '}' => {
                if (depth == 0) return at;
                depth -= 1;
            },
            else => {},
        }
        at += 1;
    }
    return null;
}

fn isNameStart(c: u8) bool {
    return std.ascii.isAlphabetic(c) or c == '_';
}

fn isNameByte(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

pub const Lexer = struct {
    source: []const u8,
    at: usize = 0,

    const symbols = [_]struct { []const u8, Tag }{
        .{ "E>>", .error_gt_gt }, .{ "E>", .error_gt },
        .{ "$?", .last_status },  .{ "${", .dollar_lbrace },
        .{ "->", .arrow },        .{ "=>", .fat_arrow },
        .{ "==", .eq_eq },        .{ "!=", .bang_eq },
        .{ "<=", .le },           .{ ">=", .ge },
        .{ ">>", .gt_gt },        .{ "??", .question_question },
        .{ "|>", .pipe_gt },      .{ "(", .lparen },
        .{ ")", .rparen },        .{ "{", .lbrace },
        .{ "}", .rbrace },        .{ "[", .lbracket },
        .{ "]", .rbracket },      .{ ",", .comma },
        .{ ":", .colon },         .{ ";", .semicolon },
        .{ ".", .dot },           .{ "@", .at },
        .{ "?", .question },      .{ "=", .equals },
        .{ "!", .bang },          .{ "<", .lt },
        .{ ">", .gt },            .{ "+", .plus },
        .{ "-", .minus },         .{ "*", .star },
        .{ "/", .slash },         .{ "%", .percent },
        .{ "|", .pipe },          .{ "&", .amp },
    };

    fn peek(self: *const Lexer, offset: usize) u8 {
        return if (self.at + offset < self.source.len) self.source[self.at + offset] else 0;
    }

    fn token(self: *Lexer, tag: Tag, len: usize) Token {
        const start = self.at;
        self.at += len;
        return .{ .tag = tag, .start = start, .end = self.at };
    }

    pub fn next(self: *Lexer) Error!?Token {
        while (self.at < self.source.len) {
            const c = self.source[self.at];
            if (c == ' ' or c == '\t') {
                self.at += 1;
                continue;
            }
            if (c != '\\') break;
            // A `\` after a space joins its line and the next.
            const after_space = self.at > 0 and (self.source[self.at - 1] == ' ' or self.source[self.at - 1] == '\t');
            const len: usize = if (self.peek(1) == '\n') 2 else if (self.peek(1) == '\r' and self.peek(2) == '\n') 3 else return error.Unsupported;
            if (!after_space) return error.Unsupported;
            self.at += len;
        }
        if (self.at >= self.source.len) return null;
        const c = self.source[self.at];
        const rest = self.source[self.at..];
        if (c == '\n') return self.token(.newline, 1);
        if (std.mem.startsWith(u8, rest, "\r\n")) return self.token(.newline, 2);
        if (c == '#') return self.token(.comment, std.mem.indexOfAny(u8, rest, "\r\n") orelse rest.len);
        if (quotedForm(self.source, self.at) != null) {
            const quoted = scanQuoted(self.source, self.at) orelse return error.Unsupported;
            return self.token(quoted.tag, quoted.end - self.at);
        }
        for (symbols) |symbol| if (std.mem.startsWith(u8, rest, symbol[0])) return self.token(symbol[1], symbol[0].len);
        if (isNameStart(c)) {
            var len: usize = 1;
            while (len < rest.len and (isNameByte(rest[len]) or rest[len] == '-')) len += 1;
            const text = rest[0..len];
            const keyword = keywordNamed(text);
            var name = self.token(if (keyword != null) .keyword else if (std.mem.indexOfScalar(u8, text, '-') != null) .proc_ident else .ident, len);
            name.keyword = keyword;
            return name;
        }
        if (std.ascii.isDigit(c)) return self.number(rest);
        if (c == '$' and rest.len > 1 and isNameStart(rest[1])) {
            var len: usize = 2;
            while (len < rest.len and isNameByte(rest[len])) len += 1;
            return self.token(.dollar_ident, len);
        }
        return error.Unsupported;
    }

    fn digits(text: []const u8, start: usize) usize {
        var at = start;
        while (at < text.len and std.ascii.isDigit(text[at])) at += 1;
        return at;
    }

    fn number(self: *Lexer, text: []const u8) Token {
        if (std.mem.startsWith(u8, text, "0o")) {
            var len: usize = 2;
            while (len < text.len and isNameByte(text[len])) len += 1;
            return self.token(.int, len);
        }
        var len = digits(text, 0);
        var float = false;
        if (len + 1 < text.len and text[len] == '.' and std.ascii.isDigit(text[len + 1])) {
            float = true;
            len = digits(text, len + 1);
        }
        if (len < text.len and (text[len] == 'e' or text[len] == 'E')) {
            float = true;
            len += 1;
            if (len < text.len and (text[len] == '+' or text[len] == '-')) len += 1;
            len = digits(text, len);
        }
        if (float) return self.token(.float, len);
        for ([_][]const u8{ "ms", "s", "m", "h" }) |suffix| {
            if (std.mem.startsWith(u8, text[len..], suffix)) return self.token(.duration, len + suffix.len);
        }
        for ([_][]const u8{ "KiB", "MiB", "GiB", "KB", "MB", "GB" }) |suffix| {
            const end = len + suffix.len;
            if (std.mem.startsWith(u8, text[len..], suffix) and (end == text.len or !isNameByte(text[end]))) return self.token(.int, end);
        }
        return self.token(.int, len);
    }
};

/// An integer as it is printed: without leading zeros unless it is octal, a
/// size, or too large to be read.
fn intText(arena: std.mem.Allocator, text: []const u8) Error![]const u8 {
    if (Lexer.digits(text, 0) != text.len) return text;
    const value = std.fmt.parseInt(i64, text, 10) catch return text;
    return std.fmt.allocPrint(arena, "{d}", .{value});
}

fn durationText(arena: std.mem.Allocator, text: []const u8) Error![]const u8 {
    const len = Lexer.digits(text, 0);
    const amount = std.fmt.parseInt(u64, text[0..len], 10) catch return text;
    return std.fmt.allocPrint(arena, "{d}{s}", .{ amount, text[len..] });
}

// ---------------------------------------------------------------------------
// Literals

const Chunk = struct { expression: bool, span: Span };

/// The text of the `"..."`, `p"..."` or `g"..."` literal at `start`, with its
/// escapes read and the margin of a block string taken off.
pub fn literalText(arena: std.mem.Allocator, source: []const u8, start: usize) Error![]const u8 {
    const quoted = scanQuoted(source, start) orelse return error.Unsupported;
    const whole: Chunk = .{ .expression = false, .span = .{ .start = quoted.content_start, .end = quoted.content_end } };
    var text: std.ArrayList(u8) = .empty;
    for (try withoutMargin(arena, source, quoted, &.{whole})) |chunk| try appendText(arena, &text, source, quoted, chunk.span);
    return text.items;
}

fn appendText(arena: std.mem.Allocator, out: *std.ArrayList(u8), source: []const u8, quoted: Quoted, span: Span) Error!void {
    const raw = span.slice(source);
    if (quoted.raw) return out.appendSlice(arena, raw);
    var at: usize = 0;
    while (at < raw.len) {
        if (raw[at] != '\\') {
            try out.append(arena, raw[at]);
            at += 1;
            continue;
        }
        if (at + 1 >= raw.len) return error.Unsupported;
        const c = raw[at + 1];
        at += 2;
        switch (c) {
            '\\', '"', '$' => try out.append(arena, c),
            'n' => try out.append(arena, '\n'),
            'r' => try out.append(arena, '\r'),
            't' => try out.append(arena, '\t'),
            '0' => try out.append(arena, 0),
            'x' => {
                if (at + 2 > raw.len) return error.Unsupported;
                try out.append(arena, std.fmt.parseInt(u8, raw[at..][0..2], 16) catch return error.Unsupported);
                at += 2;
            },
            'u' => {
                if (at >= raw.len or raw[at] != '{') return error.Unsupported;
                const close = std.mem.indexOfScalarPos(u8, raw, at, '}') orelse return error.Unsupported;
                const codepoint = std.fmt.parseInt(u21, raw[at + 1 .. close], 16) catch return error.Unsupported;
                var bytes: [4]u8 = undefined;
                const len = std.unicode.utf8Encode(codepoint, &bytes) catch return error.Unsupported;
                try out.appendSlice(arena, bytes[0..len]);
                at = close + 1;
            },
            else => return error.Unsupported,
        }
    }
}

fn lineBreakLen(source: []const u8, at: usize) usize {
    if (std.mem.startsWith(u8, source[at..], "\r\n")) return 2;
    return if (at < source.len and (source[at] == '\n' or source[at] == '\r')) 1 else 0;
}

/// `chunks` without the first and last line break of a block string and the
/// indentation that its lines share with the closing delimiter.
fn withoutMargin(arena: std.mem.Allocator, source: []const u8, quoted: Quoted, chunks: []const Chunk) Error![]const Chunk {
    if (quoted.delimiter_len != 3 or (quoted.tag != .string and quoted.tag != .fmt_string)) return chunks;
    const opening = lineBreakLen(source, quoted.content_start);
    if (opening == 0) return chunks;
    const closing_line = (std.mem.lastIndexOfAny(u8, source[0..quoted.content_end], "\r\n") orelse return chunks) + 1;
    const margin = source[closing_line..quoted.content_end];
    const after = source[quoted.end..];
    const suffix = after[0 .. std.mem.indexOfAny(u8, after, "\r\n") orelse after.len];
    if (std.mem.indexOfNone(u8, margin, " \t") != null or std.mem.indexOfNone(u8, suffix, " \t") != null) return chunks;
    const start = quoted.content_start + opening;
    const closing_break = if (std.mem.endsWith(u8, source[0..closing_line], "\r\n")) closing_line - 2 else closing_line - 1;
    const end = @max(closing_break, start);
    var kept: std.ArrayList(Chunk) = .empty;
    var line_start = true;
    var at = start;
    for (chunks) |chunk| {
        if (chunk.expression) {
            try kept.append(arena, chunk);
            line_start = false;
            continue;
        }
        at = @max(at, chunk.span.start);
        const limit = @min(chunk.span.end, end);
        while (at < limit) {
            if (line_start) {
                // Only a blank line may lack the margin.
                if (std.mem.startsWith(u8, source[at..limit], margin)) at += margin.len else while (at < limit and (source[at] == ' ' or source[at] == '\t')) at += 1;
            }
            line_start = false;
            const from = at;
            while (at < limit and lineBreakLen(source, at) == 0) at += 1;
            if (at < limit) {
                at += lineBreakLen(source, at);
                line_start = true;
            }
            if (at > from) try kept.append(arena, .{ .expression = false, .span = .{ .start = from, .end = at } });
        }
    }
    return kept.items;
}

/// Splits the body of an f-string into text and `{expression}` chunks.
fn fmtChunks(arena: std.mem.Allocator, source: []const u8, quoted: Quoted) Error![]const Chunk {
    var chunks: std.ArrayList(Chunk) = .empty;
    const end = quoted.content_end;
    var text_start = quoted.content_start;
    var at = text_start;
    while (at < end) {
        const c = source[at];
        if (c == '\\') {
            at = @min(escapeEnd(source, at), end);
        } else if ((c == '{' or c == '}') and at + 1 < end and source[at + 1] == c) {
            try chunks.append(arena, .{ .expression = false, .span = .{ .start = text_start, .end = at + 1 } });
            at += 2;
            text_start = at;
        } else if (c == '{') {
            const close = interpolationEnd(source, at + 1) orelse return error.Unsupported;
            if (close >= end) return error.Unsupported;
            if (at > text_start) try chunks.append(arena, .{ .expression = false, .span = .{ .start = text_start, .end = at } });
            try chunks.append(arena, .{ .expression = true, .span = .{ .start = at + 1, .end = close } });
            at = close + 1;
            text_start = at;
        } else if (c == '}') {
            return error.Unsupported;
        } else at += 1;
    }
    if (end > text_start) try chunks.append(arena, .{ .expression = false, .span = .{ .start = text_start, .end = end } });
    return chunks.items;
}

/// Splits a quoted command word into text, `$name` and `${expression}`.
fn wordChunks(arena: std.mem.Allocator, source: []const u8, quoted: Quoted) Error![]const Chunk {
    var chunks: std.ArrayList(Chunk) = .empty;
    const end = quoted.content_end;
    var text_start = quoted.content_start;
    var at = if (quoted.raw) end else text_start;
    while (at < end) {
        if (source[at] == '\\') {
            at = @min(at + 2, end);
            continue;
        }
        if (source[at] != '$' or at + 1 >= end) {
            at += 1;
            continue;
        }
        const braced = source[at + 1] == '{';
        const from = if (braced) at + 2 else at + 1;
        if (!braced and !isNameStart(source[from])) {
            at += 1;
            continue;
        }
        const close = if (braced) wordInterpolationEnd(source[0..end], from) orelse return error.Unsupported else shorthandEnd(source[0..end], from);
        if (at > text_start) try chunks.append(arena, .{ .expression = false, .span = .{ .start = text_start, .end = at } });
        try chunks.append(arena, .{ .expression = true, .span = .{ .start = from, .end = close } });
        at = if (braced) close + 1 else close;
        text_start = at;
    }
    if (end > text_start) try chunks.append(arena, .{ .expression = false, .span = .{ .start = text_start, .end = end } });
    return chunks.items;
}

fn shorthandEnd(source: []const u8, start: usize) usize {
    var end = start;
    while (end < source.len and isNameByte(source[end])) end += 1;
    while (end + 1 < source.len and source[end] == '.' and isNameStart(source[end + 1])) {
        end += 1;
        while (end < source.len and isNameByte(source[end])) end += 1;
    }
    return end;
}

fn fmtSpec(text: []const u8) Error!FmtPart.Spec {
    if (text.len < 2 or std.mem.indexOfScalar(u8, "><0", text[0]) == null) return error.Unsupported;
    return .{ .kind = text[0], .width = std.fmt.parseInt(usize, text[1..], 10) catch return error.Unsupported };
}

/// The binary operator that `first`, with the keyword after it, spells.
pub fn binaryOperator(first: Token, second: ?Keyword) ?BinaryOp {
    return switch (first.tag) {
        .question_question => .fallback,
        .eq_eq => .eq,
        .bang_eq => .ne,
        .lt => .lt,
        .le => .le,
        .gt => .gt,
        .ge => .ge,
        .plus => .add,
        .minus => .sub,
        .star => .mul,
        .slash => .div,
        .percent => .rem,
        .pipe => .@"union",
        .amp => .intersect,
        .keyword => switch (first.keyword.?) {
            .@"or" => .@"or",
            .@"and" => .@"and",
            .in => .in,
            .not => if (second == .in) .not_in else null,
            else => null,
        },
        else => null,
    };
}

// ---------------------------------------------------------------------------
// The parser

const Parsed = struct {
    expr: *Expr,
    /// With the parentheses around the expression, which its own span lacks.
    span: Span,
    bare_name: ?Name = null,
};

const Parser = struct {
    arena: std.mem.Allocator,
    source: []const u8,
    tokens: []const Token,
    sugars: *std.ArrayList(Span),
    index: usize = 0,
    comma_is_terminator: bool = false,
    /// The first token of the unbraced arm body that is read.
    arm_body_start: ?usize = null,
    pipe_is_boundary: bool = false,
    trailing_statement_try: bool = true,
    command_arg_expr: bool = false,
    run_option_value: bool = false,
    condition_expr: bool = false,
    /// The `as` that ends the destination of `atomically replace`.
    head_as: ?usize = null,
    parenthesized: usize = 0,
    /// The end of a `>>` whose second half closes the enclosing type arguments.
    split_close: ?usize = null,
    declared_type: bool = false,

    fn create(self: *Parser, value: anytype) Error!*@TypeOf(value) {
        const pointer = try self.arena.create(@TypeOf(value));
        pointer.* = value;
        return pointer;
    }

    fn newExpr(self: *Parser, span: Span, kind: Expr.Kind) Error!*Expr {
        return self.create(Expr{ .span = span, .kind = kind });
    }

    fn parsed(self: *Parser, span: Span, kind: Expr.Kind) Error!Parsed {
        return .{ .expr = try self.newExpr(span, kind), .span = span };
    }

    fn newStmt(self: *Parser, start: usize, end: usize, kind: Stmt.Kind) Error!*Stmt {
        switch (kind) {
            .guarded, .guard, .fail, .atomically, .for_index, .wait_until => try self.sugars.append(self.arena, .{ .start = start, .end = end }),
            else => {},
        }
        return self.create(Stmt{ .span = .{ .start = start, .end = end }, .kind = kind });
    }

    // Tokens

    fn tokenAt(self: *const Parser, index: usize) ?Token {
        return if (index < self.tokens.len) self.tokens[index] else null;
    }

    fn peek(self: *const Parser, distance: usize) ?Token {
        return self.tokenAt(self.index + distance);
    }

    fn peekTag(self: *const Parser, distance: usize) ?Tag {
        return if (self.peek(distance)) |token| token.tag else null;
    }

    fn peekKeyword(self: *const Parser, distance: usize) ?Keyword {
        return if (self.peek(distance)) |token| token.keyword else null;
    }

    fn current(self: *const Parser) Token {
        return self.tokens[@min(self.index, self.tokens.len - 1)];
    }

    fn at(self: *const Parser, tag: Tag) bool {
        return self.current().tag == tag;
    }

    fn atAny(self: *const Parser, comptime tags: []const Tag) bool {
        return isAny(self.current().tag, tags);
    }

    fn isAny(tag: ?Tag, comptime tags: []const Tag) bool {
        const actual = tag orelse return false;
        inline for (tags) |candidate| if (actual == candidate) return true;
        return false;
    }

    fn atKeyword(self: *const Parser, keyword: Keyword) bool {
        return self.current().keyword == keyword;
    }

    fn text(self: *const Parser, token: Token) []const u8 {
        return self.source[token.start..token.end];
    }

    fn peekWord(self: *const Parser, distance: usize, word: []const u8) bool {
        const token = self.peek(distance) orelse return false;
        return token.tag == .ident and std.mem.eql(u8, self.text(token), word);
    }

    fn atWord(self: *const Parser, word: []const u8) bool {
        return self.peekWord(0, word);
    }

    /// Whether no space stands before the token.
    fn glued(self: *const Parser, distance: usize) bool {
        const index = self.index + distance;
        return index > 0 and index < self.tokens.len and self.tokens[index].start == self.tokens[index - 1].end;
    }

    fn previousEnd(self: *const Parser) usize {
        return self.tokens[@min(self.index -| 1, self.tokens.len - 1)].end;
    }

    fn bump(self: *Parser) Token {
        const token = self.current();
        if (token.tag != .eof) self.index += 1;
        return token;
    }

    fn eat(self: *Parser, tag: Tag) bool {
        if (!self.at(tag)) return false;
        _ = self.bump();
        return true;
    }

    fn eatKeyword(self: *Parser, keyword: Keyword) bool {
        if (!self.atKeyword(keyword)) return false;
        _ = self.bump();
        return true;
    }

    fn expect(self: *Parser, tag: Tag) Error!Token {
        return if (self.at(tag)) self.bump() else error.Unsupported;
    }

    fn expectKeyword(self: *Parser, keyword: Keyword) Error!Token {
        return if (self.atKeyword(keyword)) self.bump() else error.Unsupported;
    }

    fn spanFrom(self: *const Parser, start: usize) Span {
        return .{ .start = start, .end = self.previousEnd() };
    }

    fn atDots(self: *const Parser, comptime count: usize) bool {
        inline for (0..count) |distance| if (self.peekTag(distance) != .dot) return false;
        return true;
    }

    /// `..` with nothing between the dots.
    fn atRange(self: *const Parser) bool {
        return self.atDots(2) and self.glued(1);
    }

    fn eatRange(self: *Parser) bool {
        if (!self.atRange()) return false;
        self.index += 2;
        return true;
    }

    // Names

    fn expectName(self: *Parser) Error!Name {
        return self.text(try self.expect(.ident));
    }

    fn expectProcName(self: *Parser) Error!Name {
        if (!self.atAny(&.{ .ident, .proc_ident })) return error.Unsupported;
        return self.text(self.bump());
    }

    fn isLabel(tag: ?Tag) bool {
        return tag == .ident or tag == .keyword;
    }

    fn expectLabel(self: *Parser) Error!Name {
        if (!isLabel(self.current().tag)) return error.Unsupported;
        return self.text(self.bump());
    }

    fn expectMember(self: *Parser) Error!Name {
        if (!isLabel(self.current().tag) and !self.at(.proc_ident)) return error.Unsupported;
        return self.text(self.bump());
    }

    // Lines

    fn skipSeparators(self: *Parser) void {
        while (self.atAny(&.{ .newline, .semicolon, .comment })) self.index += 1;
    }

    fn skipNewlines(self: *Parser) void {
        while (self.at(.newline)) self.index += 1;
    }

    fn skipLineBreaks(self: *Parser) void {
        while (self.atAny(&.{ .newline, .comment })) self.index += 1;
    }

    fn skipComments(self: *Parser) void {
        while (self.at(.comment)) self.index += 1;
    }

    fn afterLineBreaks(self: *const Parser, distance: usize) usize {
        var offset = distance;
        while (isAny(self.peekTag(offset), &.{ .newline, .comment })) offset += 1;
        return offset;
    }

    /// Whether the comment here is the last thing of its line.
    fn atLineComment(self: *const Parser) bool {
        return self.at(.comment) and isAny(self.peekTag(1), &.{ .newline, .semicolon, .rbrace, .eof });
    }

    fn atTerminator(self: *const Parser) bool {
        return self.atAny(&.{ .newline, .semicolon, .rbrace, .eof }) or self.atLineComment() or
            (self.comma_is_terminator and self.at(.comma));
    }

    /// Reads what ends a statement and returns the end of the statement.
    fn endStatement(self: *Parser) Error!usize {
        if (self.atAny(&.{ .newline, .semicolon }) or (self.comma_is_terminator and self.at(.comma))) return self.bump().end;
        if (self.atLineComment()) {
            const end = self.bump().start;
            if (self.atAny(&.{ .newline, .semicolon })) self.index += 1;
            return end;
        }
        if (self.atAny(&.{ .rbrace, .eof })) return self.previousEnd();
        return error.Unsupported;
    }

    const Continuation = enum { operator, member, pipeline };

    /// What the first token after the line breaks at `index` continues.
    fn continuationAt(self: *const Parser, index: usize) ?struct { kind: Continuation, first: usize } {
        var first = index;
        while (first < self.tokens.len and isAny(self.tokens[first].tag, &.{ .newline, .comment })) first += 1;
        if (first == index or first >= self.tokens.len) return null;
        const token = self.tokens[first];
        const second = self.tokenAt(first + 1);
        const kind: Continuation = if (token.tag == .pipe_gt)
            .pipeline
        else if (token.tag == .dot and second != null and isAny(second.?.tag, &.{ .ident, .proc_ident, .keyword }))
            .member
        else if (binaryOperator(token, if (second) |next| next.keyword else null)) |op|
            if (op.continuesLine()) .operator else return null
        else
            return null;
        // `.Name ... =>` on the line after an arm heads the next arm.
        if (kind == .member and self.lineHasFatArrow(first) and self.atArmLevel(first)) return null;
        return .{ .kind = kind, .first = first };
    }

    fn atArmLevel(self: *const Parser, index: usize) bool {
        const start = self.arm_body_start orelse return false;
        var depth: usize = 0;
        for (self.tokens[start..index]) |token| switch (token.tag) {
            .lparen, .lbracket, .lbrace => depth += 1,
            .rparen, .rbracket, .rbrace => {
                if (depth == 0) return false;
                depth -= 1;
            },
            else => {},
        };
        return depth == 0;
    }

    fn lineHasFatArrow(self: *const Parser, first: usize) bool {
        var depth: usize = 0;
        for (self.tokens[first..]) |token| switch (token.tag) {
            .fat_arrow => if (depth == 0) return true,
            .lparen, .lbracket, .lbrace => depth += 1,
            .rparen, .rbracket, .rbrace => {
                if (depth == 0) return false;
                depth -= 1;
            },
            .newline => if (depth == 0) return false,
            else => {},
        };
        return false;
    }

    fn skipContinuation(self: *Parser, kind: Continuation) void {
        const continuation = self.continuationAt(self.index) orelse return;
        if (continuation.kind == kind) self.index = continuation.first;
    }

    fn binaryHere(self: *const Parser) ?BinaryOp {
        return binaryOperator(self.current(), self.peekKeyword(1));
    }

    // Statements

    fn parseStatement(self: *Parser) Error!*Stmt {
        self.skipComments();
        const start = self.current().start;
        if (self.atKeyword(.wait) and self.peekKeyword(1) == .until) return self.parseWaitUntil(start);
        if (self.atKeyword(.within)) {
            if (self.withinScopeHasSuffix() == true) return self.parseExprStatement(start);
            return self.parseScopeStatement(start, try self.parseWithinScope(false));
        }
        if (self.atKeyword(.atomically) and self.peekWord(1, "replace")) return self.parseAtomically(start);
        if (self.current().keyword) |keyword| switch (keyword) {
            .let, .@"const", .@"var" => return self.parseBinding(start),
            .run => return self.parseCommandStatement(start),
            .assert => return self.parseAssert(start),
            .@"if" => return self.parseIf(start),
            .@"while" => {
                self.index += 1;
                const condition = try self.parseCondition();
                const block = try self.parseBlock();
                return self.newStmt(start, self.previousEnd(), .{ .@"while" = .{ .condition = condition, .block = block } });
            },
            .@"for" => return self.parseFor(start),
            .loop => {
                self.index += 1;
                const block = try self.parseBlock();
                return self.newStmt(start, self.previousEnd(), .{ .loop = block });
            },
            .@"return" => return self.parseReturn(start),
            .yield => return self.parseYield(start),
            .@"defer", .@"errdefer" => return self.parseDefer(start),
            .@"break" => return self.parseBreak(start),
            .@"continue" => {
                self.index += 1;
                return self.finishStatement(start, .@"continue", self.atPostfixGuard());
            },
            .match => return self.parseMatch(start),
            .proc => return self.parseFunction(start, .proc),
            .pure => return self.parseFunction(start, .pure),
            .stream => return self.parseFunction(start, .stream),
            .use => return self.parseUse(start),
            .guard => return self.parseGuard(start),
            .with => {
                self.index += 1;
                const bindings = try self.parseWithBindings();
                const block = try self.parseBlock();
                return self.parseScopeStatement(start, try self.parsed(self.spanFrom(start), .{ .resource_scope = .{ .bindings = bindings, .block = block, .value_body = false } }));
            },
            .@"enum" => return self.parseEnum(start),
            .type => return self.parseTypeDef(start),
            .@"export" => return self.parseExport(start),
            else => return self.parseExprStatement(start),
        };
        if (self.atAny(&.{ .ident, .proc_ident })) return self.parseNameStatement(start);
        if (self.at(.env_string) and self.atAssignment()) return self.parseAssignment(start);
        return self.parseExprStatement(start);
    }

    fn parseNameStatement(self: *Parser, start: usize) Error!*Stmt {
        if (self.atWithout()) return self.parseWithout(start);
        if (self.contextScopeHasSuffix()) |suffix| {
            if (suffix) return self.parseExprStatement(start);
            return self.parseScopeStatement(start, try self.parseContextScope(false));
        }
        if (self.atTempdirScope()) return self.parseScopeStatement(start, try self.parseTempdirScope(false));
        if (self.atCliEntry()) {
            self.index += 1;
            var name: std.ArrayList(u8) = .empty;
            try name.appendSlice(self.arena, try self.expectName());
            while (self.at(.ident)) try name.print(self.arena, " {s}", .{try self.expectName()});
            return self.parseFunctionRest(start, .cli, name.items);
        }
        if (self.atWord("test") and isAny(self.peekTag(1), &.{ .ident, .proc_ident })) {
            self.index += 1;
            const name = try self.expectName();
            const effects = try self.parseEffects();
            const body = try self.parseBlock();
            const function = try self.create(Function{ .word = .@"test", .name = name, .effects = effects, .body = body });
            return self.newStmt(start, self.previousEnd(), .{ .function = function });
        }
        if (self.atContext() or self.atCollect()) return self.parseExprStatement(start);
        if (self.atErrorDef()) return self.parseErrorDef(start);
        if (self.atNominalType()) return self.parseTypeDef(start);
        if (self.atSignalHook()) return self.parseSignalHook(start);
        if (self.atAssignment()) return self.parseAssignment(start);
        if (self.atDottedCommand() or self.cdStartsCommand()) return self.parseCommandStatement(start);
        if (self.nameHasPostfix() or self.nameHasBinary()) return self.parseExprStatement(start);
        const more_on_line = !isAny(self.peekTag(1), &.{ .newline, .semicolon, .rbrace, .comment, .eof });
        if (self.atWord("exit") and more_on_line) {
            self.index += 1;
            const status = try self.parseExpr();
            return self.finishStatement(start, .{ .exit = status }, self.atPostfixGuard());
        }
        if (self.atWord("fail") and more_on_line and !self.glued(1)) {
            const word = self.bump().span();
            const failure = try self.parseExpr();
            return self.finishStatement(start, .{ .fail = .{ .failure = failure, .word = word } }, self.atPostfixGuard());
        }
        return self.parseCommandStatement(start);
    }

    /// The statement `kind`, guarded when a `when` or `unless` follows it.
    fn finishStatement(self: *Parser, start: usize, kind: Stmt.Kind, guarded: bool) Error!*Stmt {
        if (!guarded) return self.newStmt(start, try self.endStatement(), kind);
        const inner = try self.newStmt(start, self.previousEnd(), kind);
        const word = self.bump();
        const condition = try self.parseExpr();
        return self.newStmt(start, try self.endStatement(), .{ .guarded = .{
            .stmt = inner,
            .negate = word.keyword == .unless,
            .condition = condition,
            .word = word.span(),
        } });
    }

    fn atWhenGuard(self: *const Parser) bool {
        return self.atKeyword(.when) or self.atKeyword(.unless);
    }

    fn atPostfixGuard(self: *const Parser) bool {
        return self.atWhenGuard() or self.atKeyword(.@"if");
    }

    fn parseExprStatement(self: *Parser, start: usize) Error!*Stmt {
        const value = try self.parseExpr();
        return self.finishStatement(start, .{ .expr = value }, self.atWhenGuard());
    }

    fn parseScopeStatement(self: *Parser, start: usize, scope: Parsed) Error!*Stmt {
        const value = if (self.eat(.question)) try self.newExpr(self.spanFrom(start), .{ .@"try" = scope.expr }) else scope.expr;
        return self.newStmt(start, try self.endStatement(), .{ .expr = value });
    }

    fn parseAssert(self: *Parser, start: usize) Error!*Stmt {
        self.index += 1;
        const condition = try self.parseExpr();
        const message = if (self.eat(.comma)) try self.parseExpr() else null;
        return self.newStmt(start, try self.endStatement(), .{ .assert = .{ .condition = condition, .message = message } });
    }

    fn parseUse(self: *Parser, start: usize) Error!*Stmt {
        self.index += 1;
        var path: std.ArrayList(Name) = .empty;
        try path.append(self.arena, try self.expectProcName());
        while (self.eat(.dot)) try path.append(self.arena, try self.expectProcName());
        var alias: ?Name = null;
        if (self.atWord("as")) {
            self.index += 1;
            alias = try self.expectName();
        }
        return self.newStmt(start, try self.endStatement(), .{ .use = .{ .path = path.items, .alias = alias } });
    }

    fn parseExport(self: *Parser, start: usize) Error!*Stmt {
        self.index += 1;
        const inner = if (self.atSignalHook())
            try self.parseSignalHook(start)
        else if (self.atErrorDef())
            try self.parseErrorDef(start)
        else if (self.atNominalType())
            try self.parseTypeDef(start)
        else switch (self.current().keyword orelse return error.Unsupported) {
            .let, .@"const", .@"var" => try self.parseBinding(start),
            .proc => try self.parseFunction(start, .proc),
            .pure => try self.parseFunction(start, .pure),
            .stream => try self.parseFunction(start, .stream),
            .@"enum" => try self.parseEnum(start),
            .type => try self.parseTypeDef(start),
            else => return error.Unsupported,
        };
        return self.newStmt(start, self.previousEnd(), .{ .@"export" = inner });
    }

    fn atNominalType(self: *const Parser) bool {
        return self.atWord("nominal") and self.peekKeyword(1) == .type;
    }

    fn parseTypeDef(self: *Parser, start: usize) Error!*Stmt {
        const nominal = self.atNominalType();
        self.index += if (nominal) 2 else 1;
        const name = try self.expectName();
        var params: std.ArrayList(Name) = .empty;
        if (self.eat(.lbracket)) {
            try params.append(self.arena, try self.expectName());
            while (self.eat(.comma)) try params.append(self.arena, try self.expectName());
            _ = try self.expect(.rbracket);
        }
        _ = try self.expect(.equals);
        const exact = self.atWord("exact") and self.peekWord(1, "module");
        var def: TypeDef = .{ .name = name, .params = params.items, .nominal = nominal, .body = undefined };
        if (exact or self.atWord("module")) {
            self.index += if (exact) 2 else 1;
            def.body = .{ .module = .{ .exact = exact, .entries = try self.parseModuleEntries() } };
        } else if (self.at(.lbrace)) {
            def.body = .{ .record = try self.parseSchemaFields() };
        } else {
            def.body = .{ .alias = try self.parseDeclaredType() };
            if (self.atWord("range")) {
                self.index += 1;
                const low = try self.parseBound();
                if (!self.eatRange()) return error.Unsupported;
                const inclusive = self.at(.equals) and self.glued(0);
                if (inclusive) self.index += 1;
                def.range = try std.fmt.allocPrint(self.arena, "{s}{s}{s}", .{ low, if (inclusive) "..=" else "..", try self.parseBound() });
            }
        }
        const end = try self.endStatement();
        return self.newStmt(start, end, .{ .type_def = try self.create(def) });
    }

    fn parseBound(self: *Parser) Error![]const u8 {
        const sign = if (self.eat(.minus)) "-" else "";
        const value = try intText(self.arena, self.text(try self.expect(.int)));
        return std.fmt.allocPrint(self.arena, "{s}{s}", .{ sign, value });
    }

    fn parseEnum(self: *Parser, start: usize) Error!*Stmt {
        self.index += 1;
        const name = try self.expectName();
        const wired = self.eat(.colon);
        if (wired) _ = try self.expectName();
        _ = try self.expect(.lbrace);
        self.skipLineBreaks();
        var variants: std.ArrayList(TypeDef.Variant) = .empty;
        while (!self.at(.rbrace)) {
            const variant_start = self.current().start;
            const variant = try self.expectName();
            var fields: std.ArrayList(*Type) = .empty;
            if (self.eat(.lparen)) {
                self.skipLineBreaks();
                while (!self.at(.rparen)) {
                    try fields.append(self.arena, try self.parseType());
                    self.skipLineBreaks();
                    if (!self.eat(.comma)) break;
                    self.skipLineBreaks();
                }
                _ = try self.expect(.rparen);
            }
            var wire: ?*Expr = null;
            if (wired) {
                _ = try self.expect(.equals);
                wire = try self.parseExpr();
            }
            try variants.append(self.arena, .{ .name = variant, .fields = fields.items, .wire = wire, .span = self.spanFrom(variant_start) });
            self.skipLineBreaks();
            if (!self.eat(.comma)) break;
            self.skipLineBreaks();
        }
        _ = try self.expect(.rbrace);
        const end = try self.endStatement();
        return self.newStmt(start, end, .{ .type_def = try self.create(TypeDef{ .name = name, .body = .{ .variants = variants.items } }) });
    }

    fn parseSchemaFields(self: *Parser) Error![]const TypeDef.SchemaField {
        self.index += 1;
        self.skipLineBreaks();
        var fields: std.ArrayList(TypeDef.SchemaField) = .empty;
        while (!self.at(.rbrace)) {
            const start = self.current().start;
            const name = try self.expectLabel();
            _ = try self.expect(.colon);
            const ty = try self.parseType();
            const default = if (self.eat(.equals)) try self.parseExpr() else null;
            try fields.append(self.arena, .{ .name = name, .ty = ty, .default = default, .span = self.spanFrom(start) });
            self.skipLineBreaks();
            if (!self.eat(.comma)) break;
            self.skipLineBreaks();
        }
        _ = try self.expect(.rbrace);
        return fields.items;
    }

    fn parseModuleEntries(self: *Parser) Error![]const TypeDef.ModuleEntry {
        _ = try self.expect(.lbrace);
        self.skipLineBreaks();
        var entries: std.ArrayList(TypeDef.ModuleEntry) = .empty;
        while (!self.at(.rbrace)) {
            _ = try self.expectKeyword(.@"export");
            const optional = self.atWord("optional");
            if (optional) self.index += 1;
            if (self.eatKeyword(.proc)) {
                const name = try self.expectProcName();
                const params = try self.parseParams(false);
                const effects = try self.parseEffects();
                // Without a written result, `Result[Unit]` is printed.
                const returns = if (self.eat(.arrow)) try self.parseType() else blk: {
                    const span = self.current().span();
                    const unit = try self.create(Type{ .span = span, .kind = .{ .named = "Unit" } });
                    break :blk try self.create(Type{ .span = span, .kind = .{ .built_in = .{ .name = "Result", .args = try self.arena.dupe(*Type, &.{unit}) } } });
                };
                try entries.append(self.arena, .{ .name = name, .optional = optional, .kind = .{ .proc = .{ .params = params, .effects = effects, .returns = returns } } });
            } else if (self.eatKeyword(.pure)) {
                const name = try self.expectName();
                const params = try self.parseParams(false);
                _ = try self.expect(.arrow);
                const returns = try self.parseType();
                try entries.append(self.arena, .{ .name = name, .optional = optional, .kind = .{ .pure = .{ .params = params, .returns = returns } } });
            } else {
                _ = self.eatKeyword(.let);
                const name = try self.expectName();
                _ = try self.expect(.colon);
                const ty = try self.parseType();
                try entries.append(self.arena, .{ .name = name, .optional = optional, .kind = .{ .value = ty } });
            }
            self.skipSeparators();
            if (self.eat(.comma)) self.skipSeparators();
        }
        _ = try self.expect(.rbrace);
        return entries.items;
    }

    fn atErrorDef(self: *const Parser) bool {
        return self.atWord("error") and isAny(self.peekTag(1), &.{ .ident, .proc_ident }) and self.peekTag(2) == .equals;
    }

    fn parseErrorDef(self: *Parser, start: usize) Error!*Stmt {
        self.index += 1;
        const name = try self.expectName();
        _ = try self.expect(.equals);
        self.skipLineBreaks();
        var variants: std.ArrayList(ErrorDef.ErrorVariant) = .empty;
        while (true) {
            if (self.eat(.pipe)) self.skipLineBreaks();
            const variant_start = self.current().start;
            const variant = try self.expectProcName();
            var fields: std.ArrayList(ErrorDef.ErrorField) = .empty;
            if (self.eat(.lparen)) {
                self.skipNewlines();
                while (!self.at(.rparen)) {
                    const field = try self.expectLabel();
                    _ = try self.expect(.colon);
                    try fields.append(self.arena, .{ .name = field, .ty = try self.parseType() });
                    self.skipNewlines();
                    if (!self.eat(.comma)) break;
                    self.skipNewlines();
                }
                _ = try self.expect(.rparen);
            }
            var facets: std.ArrayList(Name) = .empty;
            if (self.eat(.colon)) {
                try facets.append(self.arena, try self.expectName());
                while (self.eat(.comma)) try facets.append(self.arena, try self.expectName());
            }
            try variants.append(self.arena, .{ .name = variant, .fields = fields.items, .facets = facets.items, .span = self.spanFrom(variant_start) });
            if (!self.eat(.pipe)) break;
            self.skipLineBreaks();
        }
        const end = try self.endStatement();
        return self.newStmt(start, end, .{ .error_def = try self.create(ErrorDef{ .name = name, .variants = variants.items }) });
    }

    fn parseBinding(self: *Parser, start: usize) Error!*Stmt {
        const word: Stmt.BindingWord = switch (self.bump().keyword.?) {
            .let => .let,
            .@"const" => .@"const",
            else => .@"var",
        };
        const target = try self.parseTarget();
        const ty = if (self.eat(.colon)) try self.parseDeclaredType() else null;
        _ = try self.expect(.equals);
        const value = try self.parseValue();
        return self.newStmt(start, try self.endStatement(), .{ .binding = .{ .word = word, .target = target, .ty = ty, .value = value } });
    }

    fn parseValue(self: *Parser) Error!Value {
        if (!self.atKeyword(.run)) return .{ .expr = try self.parseExpr() };
        const run = try self.parseRun();
        if (self.atRunPipeline()) return .{ .expr = try self.parseRunPipeline(run) };
        run.propagated = self.eat(.question);
        return .{ .run = run };
    }

    fn atAssignment(self: *const Parser) bool {
        var offset: usize = 1;
        while (true) switch (self.peekTag(offset) orelse return false) {
            .dot => {
                if (self.peekTag(offset + 1) == .dot) return false;
                if (!isLabel(self.peekTag(offset + 1)) and self.peekTag(offset + 1) != .proc_ident) return false;
                offset += 2;
            },
            .lbracket => {
                var depth: usize = 0;
                while (true) {
                    switch (self.peekTag(offset) orelse return false) {
                        .lbracket => depth += 1,
                        .rbracket => depth -= 1,
                        .eof => return false,
                        else => {},
                    }
                    offset += 1;
                    if (depth == 0) break;
                }
            },
            .equals => return true,
            .plus, .minus, .star, .slash, .percent => return self.peekTag(offset + 1) == .equals,
            else => return false,
        };
    }

    fn parseAssignment(self: *Parser, start: usize) Error!*Stmt {
        var target = if (self.at(.env_string))
            try self.create(AssignTarget{ .env = try self.envName(self.bump()) })
        else
            try self.create(AssignTarget{ .name = try self.expectProcName() });
        while (target.* != .env) {
            if (self.eat(.dot)) {
                target = try self.create(AssignTarget{ .field = .{ .base = target, .name = try self.expectMember() } });
            } else if (self.eat(.lbracket)) {
                const index = try self.parseExpr();
                _ = try self.expect(.rbracket);
                target = try self.create(AssignTarget{ .index = .{ .base = target, .index = index } });
            } else break;
        }
        const op: []const u8 = switch (self.bump().tag) {
            .equals => "=",
            .plus => "+=",
            .minus => "-=",
            .star => "*=",
            .slash => "/=",
            .percent => "%=",
            else => return error.Unsupported,
        };
        if (op.len == 2) _ = try self.expect(.equals);
        const value = try self.parseValue();
        return self.finishStatement(start, .{ .assign = .{ .target = target, .op = op, .value = value } }, self.atWhenGuard());
    }

    fn atCliEntry(self: *const Parser) bool {
        if (!self.atWord("cli") or self.peekTag(1) != .ident) return false;
        var words: usize = 1;
        while (self.peekTag(words + 1) == .ident) words += 1;
        return self.peekTag(words + 1) == .lparen and (words == 1 or self.peekWord(1, "main"));
    }

    fn parseFunction(self: *Parser, start: usize, word: Function.Kind) Error!*Stmt {
        self.index += 1;
        const name = if (word == .proc) try self.expectProcName() else try self.expectName();
        return self.parseFunctionRest(start, word, name);
    }

    fn parseFunctionRest(self: *Parser, start: usize, word: Function.Kind, name: Name) Error!*Stmt {
        const params = try self.parseParams(true);
        const effects = if (word == .pure) null else try self.parseEffects();
        const returns = if (self.eat(.arrow)) try self.parseDeclaredType() else null;
        const metadata = if (word == .cli and self.eatKeyword(.with)) try self.parseCondition() else null;
        const body = try self.parseBlock();
        const function = try self.create(Function{
            .word = word,
            .name = name,
            .params = params,
            .effects = effects,
            .returns = returns,
            .metadata = metadata,
            .body = body,
        });
        return self.newStmt(start, self.previousEnd(), .{ .function = function });
    }

    const Group = struct { pipe: bool, trailing_try: bool, comma: bool, condition: bool };

    /// Inside brackets, what the construct around them changed about where an
    /// expression ends holds no more; `leaveGroup` brings it back.
    fn enterGroup(self: *Parser) Group {
        const group: Group = .{
            .pipe = self.pipe_is_boundary,
            .trailing_try = self.trailing_statement_try,
            .comma = self.comma_is_terminator,
            .condition = self.condition_expr,
        };
        self.leaveGroup(.{ .pipe = false, .trailing_try = true, .comma = false, .condition = false });
        return group;
    }

    fn leaveGroup(self: *Parser, group: Group) void {
        self.pipe_is_boundary = group.pipe;
        self.trailing_statement_try = group.trailing_try;
        self.comma_is_terminator = group.comma;
        self.condition_expr = group.condition;
    }

    fn parseGroupedExpr(self: *Parser) Error!*Expr {
        const group = self.enterGroup();
        defer self.leaveGroup(group);
        return self.parseExpr();
    }

    /// `(PARAM, ...)` with both parentheses.
    fn parseParams(self: *Parser, declared: bool) Error![]const Param {
        _ = try self.expect(.lparen);
        const group = self.enterGroup();
        defer self.leaveGroup(group);
        var params: std.ArrayList(Param) = .empty;
        self.skipLineBreaks();
        while (!self.at(.rparen)) {
            const rest = self.atDots(3);
            if (rest) self.index += 3;
            const name = try self.expectName();
            var annotation: ?*Type = null;
            if (self.eat(.colon)) annotation = if (declared) try self.parseDeclaredType() else try self.parseType();
            const default = if (self.eat(.equals)) try self.parseExpr() else null;
            try params.append(self.arena, .{ .name = name, .annotation = annotation, .default = default, .rest = rest });
            self.skipLineBreaks();
            if (!self.eat(.comma)) break;
            self.skipLineBreaks();
        }
        _ = try self.expect(.rparen);
        return params.items;
    }

    fn parseEffects(self: *Parser) Error!?[]const ast.Effect {
        if (!self.eat(.lbracket)) return null;
        var effects: std.ArrayList(ast.Effect) = .empty;
        self.skipNewlines();
        while (!self.at(.rbracket)) {
            try effects.append(self.arena, try effectNamed(try self.expectName()));
            self.skipNewlines();
            if (!self.eat(.comma)) break;
            self.skipNewlines();
        }
        _ = try self.expect(.rbracket);
        return effects.items;
    }

    fn effectNamed(name: Name) Error!ast.Effect {
        return std.meta.stringToEnum(ast.Effect, name) orelse error.Unsupported;
    }

    fn atSignalHook(self: *const Parser) bool {
        if (!self.atWord("on") or !isAny(self.peekTag(1), &.{ .ident, .proc_ident, .int })) return false;
        var offset: usize = 2;
        while (self.peekTag(offset) == .minus and self.peekTag(offset + 1) == .minus) {
            offset += 2;
            if (isAny(self.peekTag(offset), &.{ .ident, .proc_ident })) offset += 1;
            if (self.peekTag(offset) == .equals) {
                offset += 1;
                if (isAny(self.peekTag(offset), &.{ .duration, .int, .ident, .proc_ident })) offset += 1;
            }
        }
        return isAny(self.peekTag(offset), &.{ .lbracket, .lbrace, .newline, .semicolon, .eof });
    }

    fn parseSignalHook(self: *Parser, start: usize) Error!*Stmt {
        self.index += 1;
        const token = self.bump();
        const signal = if (token.tag == .int) try intText(self.arena, self.text(token)) else self.text(token);
        var pre_cancel: ?[]const u8 = null;
        while (self.at(.minus) and self.peekTag(1) == .minus) {
            self.index += 2;
            if (!std.mem.eql(u8, try self.expectProcName(), "pre-cancel")) return error.Unsupported;
            _ = try self.expect(.equals);
            pre_cancel = try durationText(self.arena, self.text(try self.expect(.duration)));
        }
        const effects = try self.parseEffects() orelse return error.Unsupported;
        const body = try self.parseBlock();
        return self.newStmt(start, self.previousEnd(), .{ .signal_hook = .{ .signal = signal, .pre_cancel = pre_cancel, .effects = effects, .body = body } });
    }

    fn parseGuard(self: *Parser, start: usize) Error!*Stmt {
        const word = self.bump().span();
        if (self.eatKeyword(.let)) {
            const target = try self.parseTarget();
            const ty = if (self.eat(.colon)) try self.parseType() else null;
            _ = try self.expect(.equals);
            const value = try self.parseValue();
            _ = try self.expectKeyword(.@"else");
            self.skipNewlines();
            const block = try self.parseBlock();
            return self.newStmt(start, self.previousEnd(), .{ .guard_let = .{ .target = target, .ty = ty, .value = value, .else_block = block } });
        }
        const condition = try self.parseConditionBefore(false);
        _ = try self.expectKeyword(.@"else");
        const block = try self.parseBlock();
        return self.newStmt(start, self.previousEnd(), .{ .guard = .{ .condition = condition, .else_block = block, .word = word } });
    }

    fn parseFor(self: *Parser, start: usize) Error!*Stmt {
        const word = self.bump().span();
        const target = try self.parseTarget();
        const item = if (self.eat(.comma)) try self.parseTarget() else null;
        _ = try self.expectKeyword(.in);
        const iter = (try self.parseHead()).expr;
        const block = try self.parseBlock();
        const end = self.previousEnd();
        if (item) |value| return self.newStmt(start, end, .{ .for_index = .{ .index = target, .item = value, .source = iter, .body = block, .word = word } });
        return self.newStmt(start, end, .{ .@"for" = .{ .target = target, .iter = iter, .block = block } });
    }

    fn parseIf(self: *Parser, start: usize) Error!*Stmt {
        self.index += 1;
        var branches: std.ArrayList(Branch) = .empty;
        const condition = try self.parseCondition();
        try branches.append(self.arena, .{ .condition = condition, .block = try self.parseBlock() });
        var else_block: ?*Block = null;
        while (try self.eatElse()) {
            if (!self.eatKeyword(.@"if")) {
                else_block = try self.parseBlock();
                break;
            }
            const other = try self.parseCondition();
            try branches.append(self.arena, .{ .condition = other, .block = try self.parseBlock() });
        }
        return self.newStmt(start, self.previousEnd(), .{ .@"if" = .{ .branches = branches.items, .else_block = else_block } });
    }

    /// The `else` of an `if`, and not the last arm of a match around it.
    fn eatElse(self: *Parser) Error!bool {
        const offset = self.afterLineBreaks(0);
        if (self.peekKeyword(offset) != .@"else" or self.peekTag(offset + 1) == .fat_arrow) return false;
        if (offset != 0) return error.Unsupported;
        self.index += 1;
        return true;
    }

    fn parseTarget(self: *Parser) Error!*Target {
        const start = self.current().start;
        if (!self.at(.lbrace)) {
            const name = try self.expectName();
            return self.create(Target{ .span = self.spanFrom(start), .kind = .{ .name = name } });
        }
        self.index += 1;
        self.skipLineBreaks();
        var fields: std.ArrayList(TargetField) = .empty;
        var rest = false;
        while (!self.at(.rbrace)) {
            if (self.atDots(2)) {
                self.index += 2;
                rest = true;
            } else {
                const name_token = self.current();
                const name = try self.expectLabel();
                var target: *Target = undefined;
                if (self.eat(.colon)) {
                    self.skipLineBreaks();
                    target = try self.parseTarget();
                } else target = try self.create(Target{ .span = name_token.span(), .kind = .{ .name = name } });
                try fields.append(self.arena, .{ .name = name, .target = target });
            }
            self.skipLineBreaks();
            if (!self.eat(.comma)) break;
            self.skipLineBreaks();
        }
        _ = try self.expect(.rbrace);
        return self.create(Target{ .span = self.spanFrom(start), .kind = .{ .record = .{ .fields = fields.items, .rest = rest } } });
    }

    fn parseReturn(self: *Parser, start: usize) Error!*Stmt {
        self.index += 1;
        if (self.atWhenGuard()) return self.finishStatement(start, .{ .@"return" = null }, true);
        if (self.atTerminator()) return self.finishStatement(start, .{ .@"return" = null }, false);
        const value = try self.parseValue();
        return self.finishStatement(start, .{ .@"return" = value }, self.atPostfixGuard());
    }

    fn parseYield(self: *Parser, start: usize) Error!*Stmt {
        self.index += 1;
        const kind: Stmt.Kind = if (self.eat(.at)) .{ .yield_delegate = try self.parseExpr() } else .{ .yield = try self.parseValue() };
        return self.finishStatement(start, kind, self.atWhenGuard());
    }

    fn parseDefer(self: *Parser, start: usize) Error!*Stmt {
        const word = self.text(self.bump());
        const value: Value = if (self.at(.lbrace)) .{ .expr = try self.blockValue() } else try self.parseValue();
        return self.newStmt(start, try self.endStatement(), .{ .@"defer" = .{ .word = word, .value = value } });
    }

    fn parseBreak(self: *Parser, start: usize) Error!*Stmt {
        self.index += 1;
        if (self.atWhenGuard()) return self.finishStatement(start, .{ .@"break" = null }, true);
        if (self.atTerminator()) return self.finishStatement(start, .{ .@"break" = null }, false);
        const value = try self.parseExpr();
        return self.finishStatement(start, .{ .@"break" = value }, self.atPostfixGuard());
    }

    fn parseWithBindings(self: *Parser) Error![]const Binding {
        self.skipNewlines();
        var bindings: std.ArrayList(Binding) = .empty;
        while (!self.at(.lbrace)) {
            const name = try self.expectName();
            _ = try self.expect(.equals);
            const comma = self.comma_is_terminator;
            self.comma_is_terminator = true;
            const value = try self.parseHead();
            self.comma_is_terminator = comma;
            try bindings.append(self.arena, .{ .name = name, .value = value.expr });
            self.skipNewlines();
            if (!self.eat(.comma)) break;
            self.skipNewlines();
        }
        return if (bindings.items.len == 0) error.Unsupported else bindings.items;
    }

    fn parseMatch(self: *Parser, start: usize) Error!*Stmt {
        self.index += 1;
        const value = (try self.parseHead()).expr;
        _ = try self.expect(.lbrace);
        self.skipSeparators();
        var arms: std.ArrayList(Arm) = .empty;
        while (!self.at(.rbrace)) {
            const head = try self.parseArmHead();
            var block: *Block = undefined;
            if (self.at(.lbrace) and !self.braceStartsRecord(false)) {
                block = try self.parseBlock();
            } else {
                const body_start = self.current().start;
                const comma = self.comma_is_terminator;
                const outer = self.arm_body_start;
                self.comma_is_terminator = true;
                self.arm_body_start = self.index;
                const statement = try self.parseStatement();
                self.arm_body_start = outer;
                self.comma_is_terminator = comma;
                block = try self.finishBlock(self.spanFrom(body_start), &.{}, try self.arena.dupe(*Stmt, &.{statement}));
            }
            if (self.eat(.comma)) self.skipNewlines();
            try arms.append(self.arena, .{ .pattern = head.pattern, .guard = head.guard, .block = block, .is_else = head.is_else });
            self.skipSeparators();
        }
        const end = self.bump().end;
        return self.newStmt(start, end, .{ .match = .{ .value = value, .arms = arms.items } });
    }

    fn atWithout(self: *const Parser) bool {
        if (!self.atWord("without") or self.glued(1)) return false;
        var offset: usize = 1;
        while (true) : (offset += 2) {
            const token = self.peek(offset) orelse return false;
            if (token.tag != .ident or std.meta.stringToEnum(ast.Effect, self.text(token)) == null) return false;
            switch (self.peekTag(offset + 1) orelse return false) {
                .comma => {},
                .lbrace => return true,
                else => return false,
            }
        }
    }

    fn parseWithout(self: *Parser, start: usize) Error!*Stmt {
        self.index += 1;
        var effects: std.ArrayList(ast.Effect) = .empty;
        while (true) {
            try effects.append(self.arena, try effectNamed(try self.expectName()));
            if (!self.eat(.comma)) break;
        }
        const value = try self.blockValue();
        value.kind.value_block.without = effects.items;
        return self.newStmt(start, self.previousEnd(), .{ .expr = value });
    }

    fn parseWaitUntil(self: *Parser, start: usize) Error!*Stmt {
        const wait = self.bump().span();
        const until = self.bump().span();
        const condition = (try self.parseHead()).expr;
        const within = (try self.expectKeyword(.within)).span();
        const limit = try self.parseDurationOperand();
        const word = self.current().span();
        var pace: Stmt.Pace = .default;
        if (self.eatKeyword(.every)) {
            pace = .{ .every = .{ .word = word, .interval = try self.parseDurationOperand() } };
        } else if (self.eatKeyword(.backoff)) {
            const first = try self.parseDurationOperand();
            if (!self.eatRange()) return error.Unsupported;
            pace = .{ .backoff = .{ .word = word, .first = first, .cap = try self.parseDurationOperand() } };
        }
        return self.newStmt(start, try self.endStatement(), .{ .wait_until = .{ .condition = condition, .limit = limit, .pace = pace, .wait = wait, .until = until, .within = within } });
    }

    /// A duration, or a name with its fields.
    fn parseDurationOperand(self: *Parser) Error!*Expr {
        const start = self.current().start;
        if (self.at(.duration)) {
            const token = self.bump();
            return self.newExpr(token.span(), .{ .duration = try durationText(self.arena, self.text(token)) });
        }
        const token = try self.expect(.ident);
        var value = try self.newExpr(token.span(), .{ .ident = self.text(token) });
        while (self.at(.dot) and self.peekTag(1) == .ident) {
            self.index += 1;
            const name = try self.expectName();
            value = try self.newExpr(self.spanFrom(start), .{ .field = .{ .base = value, .name = name } });
        }
        return value;
    }

    fn parseAtomically(self: *Parser, start: usize) Error!*Stmt {
        const word = self.bump().span();
        const replace = self.bump().span();
        const outer = self.head_as;
        self.head_as = self.findHeadAs();
        const dest = try self.parseHead();
        self.head_as = outer;
        if (!self.atWord("as")) return error.Unsupported;
        const as = self.bump().span();
        const name = try self.expect(.ident);
        const target = try self.create(Target{ .span = name.span(), .kind = .{ .name = self.text(name) } });
        const body = try self.parseBlock();
        return self.newStmt(start, self.previousEnd(), .{ .atomically = .{ .dest = dest.expr, .name = target, .body = body, .word = word, .replace = replace, .as = as } });
    }

    fn findHeadAs(self: *const Parser) ?usize {
        var depth: usize = 0;
        var offset: usize = 0;
        while (true) : (offset += 1) switch (self.peekTag(offset) orelse return null) {
            .ident => if (depth == 0 and self.peekWord(offset, "as") and self.peekTag(offset + 1) == .ident and self.peekTag(offset + 2) == .lbrace) return self.index + offset,
            .lparen, .lbracket, .lbrace, .dollar_lbrace => depth += 1,
            .rparen, .rbracket, .rbrace => {
                if (depth == 0) return null;
                depth -= 1;
            },
            .semicolon => if (depth == 0) return null,
            .eof => return null,
            else => {},
        };
    }

    fn atHeadAs(self: *const Parser) bool {
        return self.head_as == self.index;
    }

    // Blocks

    fn parseBlock(self: *Parser) Error!*Block {
        const start = (try self.expect(.lbrace)).start;
        self.skipSeparators();
        const params = try self.parseBlockParams();
        self.skipSeparators();
        const group = self.enterGroup();
        var statements: std.ArrayList(*Stmt) = .empty;
        while (!self.at(.rbrace)) {
            if (self.at(.eof)) return error.Unsupported;
            try statements.append(self.arena, try self.parseStatement());
            self.skipSeparators();
        }
        self.leaveGroup(group);
        self.index += 1;
        return self.finishBlock(self.spanFrom(start), params, statements.items);
    }

    fn finishBlock(self: *Parser, span: Span, params: []const Name, statements: []const *Stmt) Error!*Block {
        if (statements.len != 0) {
            const last = statements[statements.len - 1];
            if (last.kind == .command and !last.kind.command.propagated and last.kind.command.kind == .call) {
                const call = last.kind.command.kind.call;
                const name = for (call.name) |c| {
                    if (!isNameByte(c)) break false;
                } else true;
                if (name and call.args.len == 0) last.kind = .{ .tail_name = call.name };
            }
        }
        return self.create(Block{ .span = span, .params = params, .statements = statements });
    }

    fn blockValue(self: *Parser) Error!*Expr {
        const block = try self.parseBlock();
        return self.newExpr(block.span, .{ .value_block = block });
    }

    fn parseBlockParams(self: *Parser) Error![]const Name {
        if (!self.eat(.pipe)) return &.{};
        var params: std.ArrayList(Name) = .empty;
        self.skipNewlines();
        while (!self.at(.pipe)) {
            try params.append(self.arena, try self.expectName());
            self.skipNewlines();
            if (!self.eat(.comma)) break;
            self.skipNewlines();
        }
        _ = try self.expect(.pipe);
        return params.items;
    }

    // What a name at the start of a statement begins

    fn nameHasPostfix(self: *const Parser) bool {
        return self.glued(1) and isAny(self.peekTag(1), &.{ .dot, .question, .lbracket, .lparen });
    }

    fn nameHasBinary(self: *const Parser) bool {
        const next = self.peek(1) orelse return false;
        const found = if (next.tag == .minus)
            self.glued(1) or !self.glued(2)
        else
            next.keyword == .not or binaryOperator(next, self.peekKeyword(2)) != null or self.peekWord(1, "is") or self.peekWord(1, "as");
        if (found) return true;
        var offset: usize = 1;
        while (self.peekTag(offset) == .newline) offset += 1;
        return self.peekTag(offset) == .pipe_gt;
    }

    fn atDottedCommand(self: *const Parser) bool {
        var offset: usize = 0;
        while (self.peekTag(offset + 1) == .dot and self.glued(offset + 1) and isAny(self.peekTag(offset + 2), &.{ .ident, .proc_ident })) offset += 2;
        const next = self.peek(offset + 1) orelse return false;
        return offset > 0 and !self.glued(offset + 1) and
            !isAny(next.tag, &.{ .newline, .semicolon, .rbrace, .eof, .pipe_gt }) and
            binaryOperator(next, self.peekKeyword(offset + 2)) == null and
            !self.peekWord(offset + 1, "is") and !self.peekWord(offset + 1, "as") and
            next.keyword != .when and next.keyword != .unless;
    }

    /// `cd PATH`, which is left to be refused as the command it is.
    fn cdStartsCommand(self: *const Parser) bool {
        if (!self.atWord("cd")) return false;
        return isAny(self.peekTag(1), &.{ .slash, .dot, .path_string, .string, .dollar_ident }) and self.peekTag(2) != .equals;
    }

    fn atContext(self: *const Parser) bool {
        if (!self.atWord("ctx") or self.glued(1) or self.peekTag(1) == .dot) return false;
        var depth: usize = 0;
        var offset: usize = 1;
        while (true) : (offset += 1) switch (self.peekTag(offset) orelse return false) {
            .lparen, .lbracket => depth += 1,
            .rparen, .rbracket => depth -|= 1,
            .lbrace => if (depth == 0) return true,
            .newline, .semicolon, .equals, .rbrace => if (depth == 0) return false,
            else => {},
        };
    }

    fn atCollect(self: *const Parser) bool {
        return self.atWord("collect") and self.peekTag(1) == .lbrace;
    }

    fn atTempdirScope(self: *const Parser) bool {
        return self.atWord("tempdir") and self.peekTag(1) == .ident and (self.peekTag(2) == .lbrace or self.peekWord(2, "at"));
    }

    /// Null when no `cd (...) {` or `env (...) {` stands here, and otherwise
    /// whether its block goes on as an expression.
    fn contextScopeHasSuffix(self: *const Parser) ?bool {
        if ((!self.atWord("cd") and !self.atWord("env")) or self.peekTag(1) != .lparen) return null;
        var offset: usize = 1;
        var depth: usize = 0;
        while (true) {
            switch (self.peekTag(offset) orelse return null) {
                .lparen => depth += 1,
                .rparen => depth -= 1,
                .eof => return null,
                else => {},
            }
            offset += 1;
            if (depth == 0) break;
        }
        offset = self.afterLineBreaks(offset);
        if (self.peekTag(offset) != .lbrace) return null;
        return self.blockHasSuffix(offset);
    }

    fn withinScopeHasSuffix(self: *const Parser) ?bool {
        var offset: usize = 1;
        while (isAny(self.peekTag(offset), &.{ .ident, .dot, .duration })) offset += 1;
        return if (self.peekTag(offset) == .lbrace) self.blockHasSuffix(offset) else null;
    }

    fn blockHasSuffix(self: *const Parser, brace: usize) ?bool {
        var offset = brace;
        var depth: usize = 0;
        while (true) {
            switch (self.peekTag(offset) orelse return null) {
                .lbrace, .dollar_lbrace => depth += 1,
                .rbrace => depth -= 1,
                .eof => return null,
                else => {},
            }
            offset += 1;
            if (depth == 0) break;
        }
        if (self.peekTag(offset) == .question) offset += 1;
        offset = self.afterLineBreaks(offset);
        const suffix = self.peek(offset) orelse return false;
        return isAny(suffix.tag, &.{ .pipe_gt, .dot, .lbracket, .lparen }) or
            self.peekWord(offset, "as") or self.peekWord(offset, "is") or
            binaryOperator(suffix, self.peekKeyword(offset + 1)) != null;
    }

    // Expressions

    fn parseExpr(self: *Parser) Error!*Expr {
        return (try self.parsePrecedence(0)).expr;
    }

    /// An expression before a block.
    fn parseHead(self: *Parser) Error!Parsed {
        const previous = self.condition_expr;
        self.condition_expr = true;
        defer self.condition_expr = previous;
        return self.parsePrecedence(0);
    }

    fn parseCondition(self: *Parser) Error!*Expr {
        return self.parseConditionBefore(true);
    }

    fn parseConditionBefore(self: *Parser, body: bool) Error!*Expr {
        const previous = self.condition_expr;
        self.condition_expr = body;
        defer self.condition_expr = previous;
        const start = self.current().start;
        if (!self.eatKeyword(.let)) return self.parseExpr();
        self.skipNewlines();
        const pattern = try self.parsePattern();
        self.skipNewlines();
        _ = try self.expect(.equals);
        self.skipNewlines();
        const value = try self.parsePrecedence(0);
        return self.newExpr(.{ .start = start, .end = value.span.end }, .{ .pattern_condition = .{ .value = value.expr, .pattern = pattern } });
    }

    fn parsePrecedence(self: *Parser, min: u8) Error!Parsed {
        const command_arg = self.command_arg_expr;
        self.command_arg_expr = false;
        return self.parseOperators(try self.parsePrefix(), min, command_arg);
    }

    /// The stages after `|>` that are read so far. While some are pending, the
    /// expression that the operator loop holds is not built yet.
    const Pending = union(enum) {
        none,
        value: *Expr,
        stages: struct { input: *Expr, structured: bool, stages: std.ArrayList(PipeStage) },
    };

    fn seal(self: *Parser, left: *Parsed, pending: *Pending) Error!void {
        switch (pending.*) {
            .none => return,
            .value => |value| left.expr = value,
            .stages => |chain| left.expr = try self.newExpr(left.span, if (chain.structured)
                .{ .structured = .{ .input = chain.input, .stages = chain.stages.items } }
            else
                .{ .pipeline = .{ .input = chain.input, .stages = chain.stages.items } }),
        }
        pending.* = .none;
    }

    fn addStage(self: *Parser, left: *Parsed, pending: *Pending, stage: PipeStage) Error!void {
        if (pending.* == .stages and !(pending.stages.structured and stage.kind == .expr)) {
            return pending.stages.stages.append(self.arena, stage);
        }
        try self.seal(left, pending);
        if (stage.kind == .expr) if (try self.valueStage(left.expr, stage.kind.expr, stage.span)) |value| {
            pending.* = .{ .value = value };
            return;
        };
        var stages: std.ArrayList(PipeStage) = .empty;
        try stages.append(self.arena, stage);
        pending.* = .{ .stages = .{ .input = left.expr, .structured = stage.kind == .stream, .stages = stages } };
    }

    /// `x |> f(a)` is written `x.f(a)`, `x |> m.f(a)` is `m.f(x, a)`, and only a
    /// call with a `_` stays a stage.
    fn valueStage(self: *Parser, input: *Expr, stage: *Expr, span: Span) Error!?*Expr {
        const propagated = stage.kind == .@"try";
        const inner = if (propagated) stage.kind.@"try" else stage;
        if (inner.kind != .call) return null;
        const call = inner.kind.call;
        for (call.args) |arg| if (arg.value()) |value| {
            if (value.kind == .ident and std.mem.eql(u8, value.kind.ident, "_")) {
                const piped = try self.newExpr(.{ .start = input.span.start, .end = span.end }, .{ .value_pipeline_call = .{ .input = input, .call = stage } });
                return piped;
            }
        };
        var callee = call.callee;
        var args = call.args;
        if (callee.kind == .ident) {
            callee = try self.newExpr(span, .{ .field = .{ .base = input, .name = callee.kind.ident } });
        } else {
            const with_input = try self.arena.alloc(Arg, args.len + 1);
            with_input[0] = .{ .span = input.span, .kind = .{ .positional = input } };
            @memcpy(with_input[1..], args);
            args = with_input;
        }
        const value = try self.newExpr(span, .{ .call = .{ .callee = callee, .args = args } });
        return if (propagated) try self.newExpr(span, .{ .@"try" = value }) else value;
    }

    fn parseOperators(self: *Parser, first: Parsed, min: u8, command_arg: bool) Error!Parsed {
        var left = first;
        var pending: Pending = .none;
        var conversion: ?*Expr = null;
        var pattern_test: ?*Expr = null;
        while (true) {
            self.skipContinuation(.member);
            self.skipContinuation(.pipeline);
            if (self.atRunOptionEnd(left.span.end)) break;
            // An argument of a command ends at a space or line break.
            if (command_arg and (self.current().start > left.span.end or self.atAny(&.{ .newline, .comment }))) break;
            const start = left.span.start;
            const attached = self.current().start == left.span.end;
            const stages = min == 0 and !self.pipe_is_boundary and self.at(.pipe_gt);
            if (!stages) try self.seal(&left, &pending);
            const suffix = conversion != left.expr;
            const tested = pattern_test == left.expr;
            const tag = self.current().tag;
            if (stages) {
                self.index += 1;
                const stage = try self.parseStage();
                try self.addStage(&left, &pending, stage);
                left.span.end = stage.span.end;
                left.bare_name = null;
            } else if (suffix and tag == .question and self.peekTag(1) == .dot and self.glued(1)) {
                const try_end = self.bump().end;
                self.index += 1;
                const name = try self.expectMember();
                if (isRequire(name) and self.at(.lparen)) {
                    const schema = try self.parseRequireSchema();
                    const value = try self.newExpr(.{ .start = start, .end = try_end }, .{ .@"try" = left.expr });
                    left = try self.parsed(self.spanFrom(start), .{ .require = .{ .value = value, .schema = schema, .method = name } });
                } else left = try self.parsed(self.spanFrom(start), .{ .null_safe_field = .{ .base = left.expr, .name = name } });
            } else if (tag == .question and !(tested and attached) and
                !(attached and self.peekTag(1) == .lbracket and self.glued(1)) and
                (attached or (self.trailing_statement_try and self.questionEndsStatement())))
            {
                self.index += 1;
                left = try self.parsed(self.spanFrom(start), .{ .@"try" = left.expr });
            } else if (suffix and tag == .dot and self.peekTag(1) != .dot) {
                self.index += 1;
                const name = try self.expectMember();
                const module = if (left.bare_name) |bare| std.mem.eql(u8, bare, "record") or std.mem.eql(u8, bare, "module") else false;
                if (isRequire(name) and !module and self.at(.lparen)) {
                    const schema = try self.parseRequireSchema();
                    left = try self.parsed(self.spanFrom(start), .{ .require = .{ .value = left.expr, .schema = schema, .method = name } });
                } else left = try self.parsed(self.spanFrom(start), .{ .field = .{ .base = left.expr, .name = name } });
            } else if (suffix and (tag == .lbracket or (tag == .question and attached and self.peekTag(1) == .lbracket and self.glued(1)))) {
                left = try self.parseIndex(left, self.eat(.question));
            } else if (suffix and tag == .lparen) {
                left = try self.parseCall(left);
            } else {
                if (self.binaryHere() == null) if (self.continuationAt(self.index)) |continuation| {
                    if (continuation.kind == .operator) self.skipLineBreaks();
                };
                if (self.atWord("as") and !self.atHeadAs()) {
                    if (min > conversion_precedence) break;
                    self.index += 1;
                    const target = try self.parseType();
                    left = try self.parsed(self.spanFrom(start), .{ .convert = .{ .value = left.expr, .target = target } });
                    conversion = left.expr;
                    continue;
                }
                if (self.atWord("is")) {
                    if (min > pattern_test_precedence) break;
                    self.index += 1;
                    self.skipNewlines();
                    const pattern = try self.parsePatternTest();
                    left = try self.parsed(.{ .start = start, .end = pattern.span.end }, .{ .pattern_test = .{ .value = left.expr, .pattern = pattern } });
                    pattern_test = left.expr;
                    continue;
                }
                const op = self.binaryHere() orelse break;
                if (op.precedence() < min) break;
                self.index += if (op == .not_in) 2 else 1;
                self.skipNewlines();
                const right = try self.parsePrecedence(op.rightPrecedence());
                left = try self.parsed(.{ .start = start, .end = right.span.end }, .{ .binary = .{ .op = op, .left = left.expr, .right = right.expr } });
            }
        }
        try self.seal(&left, &pending);
        return left;
    }

    fn isRequire(name: Name) bool {
        return std.mem.eql(u8, name, "require") or std.mem.eql(u8, name, "require_exact") or std.mem.eql(u8, name, "require_stripped");
    }

    fn parseRequireSchema(self: *Parser) Error!?*Type {
        self.index += 1;
        self.skipLineBreaks();
        const schema = if (self.at(.rparen)) null else try self.parseType();
        self.skipLineBreaks();
        _ = try self.expect(.rparen);
        return schema;
    }

    /// Whether the `?` here is the last thing of its statement or brackets.
    fn questionEndsStatement(self: *const Parser) bool {
        var offset: usize = 1;
        while (self.peekTag(offset) == .comment) offset += 1;
        return isAny(self.peekTag(offset), &.{ .newline, .semicolon, .comma, .rparen, .rbracket, .rbrace, .eof });
    }

    fn atRunOptionEnd(self: *const Parser, end: usize) bool {
        return self.run_option_value and self.current().start > end and self.at(.lparen) and isAny(self.peekTag(1), &.{ .newline, .comment });
    }

    fn parseIndex(self: *Parser, left: Parsed, guarded: bool) Error!Parsed {
        _ = try self.expect(.lbracket);
        const group = self.enterGroup();
        const from = if (self.atRange()) null else try self.parseExpr();
        const range = self.eatRange();
        const to = if (range and !self.at(.rbracket)) try self.parseExpr() else null;
        self.leaveGroup(group);
        _ = try self.expect(.rbracket);
        const span = self.spanFrom(left.span.start);
        if (range) return self.parsed(span, .{ .slice = .{ .base = left.expr, .start = from, .end = to, .guarded = guarded } });
        return self.parsed(span, .{ .index = .{ .base = left.expr, .index = from.?, .guarded = guarded } });
    }

    fn parseCall(self: *Parser, left: Parsed) Error!Parsed {
        const start = left.span.start;
        if (left.expr.kind == .field) {
            const field = left.expr.kind.field;
            if (field.base.kind == .ident and std.mem.eql(u8, field.base.kind.ident, "json") and std.mem.eql(u8, field.name, "schema")) {
                self.index += 1;
                const group = self.enterGroup();
                self.skipLineBreaks();
                const schema = try self.parseType();
                self.skipLineBreaks();
                self.leaveGroup(group);
                _ = try self.expect(.rparen);
                return self.parsed(self.spanFrom(start), .{ .json_schema = schema });
            }
            const codec = field.base.kind == .ident and std.mem.eql(u8, field.base.kind.ident, "codec");
            if (codec and (std.mem.eql(u8, field.name, "decode_as") or std.mem.eql(u8, field.name, "read_as"))) {
                self.index += 1;
                const group = self.enterGroup();
                var values: [2]*Expr = undefined;
                for (&values) |*value| {
                    self.skipLineBreaks();
                    if (isLabel(self.current().tag) and self.peekTag(1) == .colon) self.index += 2;
                    self.skipLineBreaks();
                    value.* = try self.parseExpr();
                    _ = try self.expect(.comma);
                }
                self.skipLineBreaks();
                const schema = try self.parseType();
                self.skipLineBreaks();
                self.leaveGroup(group);
                _ = try self.expect(.rparen);
                return self.parsed(self.spanFrom(start), .{ .codec_schema = .{ .name = field.name, .format = values[0], .input = values[1], .schema = schema } });
            }
        }
        const args = try self.parseArgs();
        return self.parsed(self.spanFrom(start), .{ .call = .{ .callee = left.expr, .args = args } });
    }

    /// `(ARG, ...)` with both parentheses.
    fn parseArgs(self: *Parser) Error![]const Arg {
        _ = try self.expect(.lparen);
        const group = self.enterGroup();
        var args: std.ArrayList(Arg) = .empty;
        self.skipLineBreaks();
        while (!self.at(.rparen)) {
            const start = self.current().start;
            if (self.atDots(3)) {
                self.index += 3;
                self.skipLineBreaks();
                const value = try self.parsePrecedence(0);
                try args.append(self.arena, .{ .span = .{ .start = start, .end = value.span.end }, .kind = .{ .spread = value.expr } });
            } else if (self.eat(.at)) {
                const value = try self.parsePrecedence(0);
                try args.append(self.arena, .{ .span = .{ .start = start, .end = value.span.end }, .kind = .{ .splice = value.expr } });
            } else if (isLabel(self.current().tag) and self.peekTag(1) == .colon) {
                const name = self.text(self.bump());
                self.index += 1;
                const colon_end = self.previousEnd();
                self.skipLineBreaks();
                const short = self.atAny(&.{ .comma, .rparen });
                const value = if (short) null else try self.parseExpr();
                const end = if (short) colon_end else self.previousEnd();
                try args.append(self.arena, .{ .span = .{ .start = start, .end = end }, .kind = .{ .named = .{ .name = name, .value = value } } });
            } else {
                const value = try self.parseExpr();
                try args.append(self.arena, .{ .span = value.span, .kind = .{ .positional = value } });
            }
            self.skipLineBreaks();
            if (!self.eat(.comma)) break;
            self.skipLineBreaks();
        }
        self.leaveGroup(group);
        _ = try self.expect(.rparen);
        return args.items;
    }

    fn parsePrefix(self: *Parser) Error!Parsed {
        const start = self.current().start;
        const op: UnaryOp = if (self.at(.bang)) .not else if (self.at(.minus)) .neg else return self.parsePrimary();
        self.index += 1;
        const value = try self.parsePrecedence(prefix_operand_precedence);
        return self.parsed(.{ .start = start, .end = value.span.end }, .{ .unary = .{ .op = op, .expr = value.expr } });
    }

    fn parsePrimary(self: *Parser) Error!Parsed {
        const token = self.current();
        const start = token.start;
        if (self.contextScopeHasSuffix() != null) return self.parseContextScope(true);
        if (self.atTempdirScope()) return self.parseTempdirScope(true);
        if (self.atCollect()) {
            self.index += 1;
            const block = try self.parseBlock();
            return self.parsed(self.spanFrom(start), .{ .collect = block });
        }
        if (self.atContext()) {
            self.index += 1;
            const message = try self.parseHead();
            const block = try self.parseBlock();
            return self.parsed(self.spanFrom(start), .{ .error_context = .{ .message = message.expr, .block = block } });
        }
        if (token.keyword) |keyword| return self.parseKeywordPrimary(keyword, token);
        switch (token.tag) {
            .lparen => {
                self.index += 1;
                if (self.eat(.rparen)) {
                    const span = self.spanFrom(start);
                    return self.parsed(span, .{ .value_block = try self.finishBlock(span, &.{}, &.{}) });
                }
                self.skipNewlines();
                self.parenthesized += 1;
                const value = try self.parseGroupedExpr();
                self.parenthesized -= 1;
                self.skipNewlines();
                _ = try self.expect(.rparen);
                return .{ .expr = value, .span = self.spanFrom(start) };
            },
            .lbracket => return self.parseList(),
            .lbrace => {
                if (self.braceStartsRecord(true)) return self.parseRecord();
                const value = try self.blockValue();
                return .{ .expr = value, .span = value.span };
            },
            .dot => {
                self.index += 1;
                const item = try self.newExpr(token.span(), .item);
                if (isLabel(self.current().tag) or self.at(.proc_ident)) {
                    const name = try self.expectMember();
                    return self.parsed(self.spanFrom(start), .{ .field = .{ .base = item, .name = name } });
                }
                if (self.at(.dot)) return error.Unsupported;
                return .{ .expr = item, .span = token.span() };
            },
            else => {},
        }
        self.index += 1;
        const written = self.text(token);
        const span = token.span();
        return switch (token.tag) {
            .ident => .{ .expr = try self.newExpr(span, .{ .ident = written }), .span = span, .bare_name = written },
            .int => self.parsed(span, .{ .int = try intText(self.arena, written) }),
            .float => self.parsed(span, .{ .float = written }),
            .duration => self.parsed(span, .{ .duration = try durationText(self.arena, written) }),
            .string => self.parsed(span, .str),
            .path_string => self.parsed(span, .path_str),
            .glob_string => self.parsed(span, .glob_str),
            .bytes => self.parsed(span, .bytes),
            .regex => self.parsed(span, .{ .regex = written }),
            .env_string => self.parsed(span, .{ .env_string = try self.envName(token) }),
            .fmt_string => self.parsed(span, .{ .fmt_string = try self.parseFmtParts(token) }),
            .path_fmt_string => self.parsed(span, .{ .path_fmt_string = try self.parseFmtParts(token) }),
            else => error.Unsupported,
        };
    }

    fn envName(self: *Parser, token: Token) Error!Name {
        const quoted = scanQuoted(self.source, token.start) orelse return error.Unsupported;
        return if (quoted.delimiter_len == 3) error.Unsupported else self.source[quoted.content_start..quoted.content_end];
    }

    fn parseFmtParts(self: *Parser, token: Token) Error![]const FmtPart {
        const quoted = scanQuoted(self.source, token.start) orelse return error.Unsupported;
        var parts: std.ArrayList(FmtPart) = .empty;
        var pending: std.ArrayList(u8) = .empty;
        for (try withoutMargin(self.arena, self.source, quoted, try fmtChunks(self.arena, self.source, quoted))) |chunk| {
            if (!chunk.expression) {
                try appendText(self.arena, &pending, self.source, quoted, chunk.span);
                continue;
            }
            if (pending.items.len != 0) try parts.append(self.arena, .{ .text = pending.items });
            pending = .empty;
            var inner = try self.parserOf(chunk.span);
            inner.skipNewlines();
            const value = try inner.parseExpr();
            inner.skipNewlines();
            const spec = if (inner.at(.colon)) try fmtSpec(std.mem.trimEnd(u8, self.source[inner.current().end..chunk.span.end], " \t\r\n")) else null;
            if (spec == null and !inner.at(.eof)) return error.Unsupported;
            try parts.append(self.arena, .{ .expr = .{ .expr = value, .spec = spec } });
        }
        if (pending.items.len != 0) try parts.append(self.arena, .{ .text = pending.items });
        return parts.items;
    }

    /// A parser of the expression at `span`, which stands in a literal.
    fn parserOf(self: *Parser, span: Span) Error!Parser {
        return .{ .arena = self.arena, .source = self.source, .tokens = try lex(self.arena, self.source, span.start, span.end), .sugars = self.sugars };
    }

    fn parseKeywordPrimary(self: *Parser, keyword: Keyword, token: Token) Error!Parsed {
        const start = token.start;
        if (keyword == .within) return self.parseWithinScope(true);
        if (keyword == .run) return self.runValue(try self.parseRun());
        self.index += 1;
        switch (keyword) {
            .null => return self.parsed(token.span(), .null),
            .true => return self.parsed(token.span(), .{ .bool = true }),
            .false => return self.parsed(token.span(), .{ .bool = false }),
            .@"if" => return self.parseIfExpr(start),
            .match => return self.parseMatchExpr(start),
            .with => {
                const bindings = try self.parseWithBindings();
                const block = try self.parseBlock();
                return self.parsed(self.spanFrom(start), .{ .resource_scope = .{ .bindings = bindings, .block = block, .value_body = true } });
            },
            .loop => {
                const block = try self.parseBlock();
                return self.parsed(self.spanFrom(start), .{ .loop = block });
            },
            .@"try" => {
                if (self.atKeyword(.run)) {
                    const run = try self.parseRun();
                    if (self.at(.question)) return error.Unsupported;
                    run.captured = true;
                    return self.parsed(self.spanFrom(start), .{ .run = run });
                }
                const block = try self.parseBlock();
                return self.parsed(self.spanFrom(start), .{ .capture = block });
            },
            .retry => return self.parseRetry(start),
            .spawn => {
                if (self.atKeyword(.run)) {
                    const run = try self.parseRun();
                    return self.parsed(self.spanFrom(start), .{ .spawn_run = run });
                }
                const target = try self.parseCommandTarget();
                return self.parsed(.{ .start = start, .end = target.span.end }, .{ .spawn_command = target.expr });
            },
            .wait => {
                const target = try self.parseCommandTarget();
                return self.parsed(.{ .start = start, .end = target.span.end }, .{ .wait = target.expr });
            },
            else => return error.Unsupported,
        }
    }

    /// What `spawn` and `wait` take: an operand with its suffixes but `?`.
    fn parseCommandTarget(self: *Parser) Error!Parsed {
        var left = try self.parsePrefix();
        while (true) {
            self.skipContinuation(.member);
            if (self.atRunOptionEnd(left.span.end)) break;
            if (self.at(.dot) and self.peekTag(1) != .dot) {
                self.index += 1;
                const name = try self.expectMember();
                left = try self.parsed(self.spanFrom(left.span.start), .{ .field = .{ .base = left.expr, .name = name } });
            } else if (self.at(.lbracket)) {
                left = try self.parseIndex(left, false);
            } else if (self.at(.lparen)) {
                left = try self.parseCall(left);
            } else break;
        }
        return left;
    }

    fn parseIfExpr(self: *Parser, start: usize) Error!Parsed {
        var branches: std.ArrayList(ValueBranch) = .empty;
        const condition = try self.parseCondition();
        try branches.append(self.arena, .{ .condition = condition, .value = try self.blockValue() });
        while (try self.eatElse()) {
            if (!self.eatKeyword(.@"if")) {
                const else_value = try self.blockValue();
                return self.parsed(self.spanFrom(start), .{ .@"if" = .{ .branches = branches.items, .else_value = else_value } });
            }
            const other = try self.parseCondition();
            try branches.append(self.arena, .{ .condition = other, .value = try self.blockValue() });
        }
        return error.Unsupported;
    }

    fn parseMatchExpr(self: *Parser, start: usize) Error!Parsed {
        const value = (try self.parseHead()).expr;
        _ = try self.expect(.lbrace);
        self.skipSeparators();
        const group = self.enterGroup();
        var arms: std.ArrayList(ValueArm) = .empty;
        while (!self.at(.rbrace)) {
            const arm_start = self.current().start;
            const head = try self.parseArmHead();
            var body: *Expr = undefined;
            if (self.at(.lbrace) and !self.braceStartsRecord(true)) {
                body = try self.blockValue();
            } else {
                const outer = self.arm_body_start;
                self.arm_body_start = self.index;
                body = try self.parseExpr();
                self.arm_body_start = outer;
            }
            const span = self.spanFrom(arm_start);
            if (!self.at(.comma) and !self.atTerminator()) return error.Unsupported;
            if (self.eat(.comma)) self.skipNewlines();
            try arms.append(self.arena, .{ .pattern = head.pattern, .guard = head.guard, .value = body, .is_else = head.is_else, .span = span });
            self.skipSeparators();
        }
        self.leaveGroup(group);
        self.index += 1;
        return self.parsed(self.spanFrom(start), .{ .match = .{ .value = value, .arms = arms.items } });
    }

    /// Whether the `{` here opens a record and not a block. `short` also takes
    /// `{}` and `{name, ...}` for one.
    fn braceStartsRecord(self: *const Parser, short: bool) bool {
        var offset = self.afterLineBreaks(1);
        const first = self.peek(offset) orelse return false;
        if (short and first.tag == .rbrace) return true;
        if (first.tag == .dot and self.peekTag(offset + 1) == .dot) return true;
        if (first.tag == .lbracket) {
            var depth: usize = 1;
            offset += 1;
            while (depth > 0) : (offset += 1) switch (self.peekTag(offset) orelse return false) {
                .lbracket => depth += 1,
                .rbracket => depth -= 1,
                .eof => return false,
                else => {},
            };
            return self.peekTag(self.afterLineBreaks(offset)) == .colon;
        }
        if (!isLabel(first.tag) and first.tag != .string) return false;
        var shorthand = short and first.tag != .string and switch (first.keyword orelse .use) {
            .true, .false, .null, .@"return", .@"break", .@"continue" => false,
            else => true,
        };
        offset += 1;
        while (self.peekTag(offset) == .dot and isLabel(self.peekTag(offset + 1))) {
            shorthand = false;
            offset += 2;
        }
        const next = self.peekTag(self.afterLineBreaks(offset));
        return next == .colon or (shorthand and isAny(next, &.{ .comma, .rbrace }));
    }

    fn parseList(self: *Parser) Error!Parsed {
        const start = self.bump().start;
        const group = self.enterGroup();
        self.skipLineBreaks();
        var items: std.ArrayList(Element) = .empty;
        while (!self.at(.rbracket)) {
            const item_start = self.current().start;
            const splice = self.eat(.at);
            self.skipLineBreaks();
            const value = try self.parsePrecedence(0);
            self.skipLineBreaks();
            if (self.atKeyword(.@"for") and !splice and items.items.len == 0) {
                const qualifiers = try self.parseQualifiers();
                self.leaveGroup(group);
                _ = try self.expect(.rbracket);
                return self.parsed(self.spanFrom(start), .{ .list_comp = .{ .expr = value.expr, .qualifiers = qualifiers } });
            }
            try items.append(self.arena, .{ .value = value.expr, .splice = if (splice) .{ .start = item_start, .end = value.span.end } else null });
            if (!self.eat(.comma)) break;
            self.skipLineBreaks();
        }
        self.leaveGroup(group);
        _ = try self.expect(.rbracket);
        return self.parsed(self.spanFrom(start), .{ .list = items.items });
    }

    fn parseQualifiers(self: *Parser) Error![]const Qualifier {
        var qualifiers: std.ArrayList(Qualifier) = .empty;
        while (true) {
            self.skipLineBreaks();
            const start = self.current().start;
            if (self.eatKeyword(.@"for")) {
                const target = try self.parseTarget();
                _ = try self.expectKeyword(.in);
                const iter = try self.parseExpr();
                try qualifiers.append(self.arena, .{ .span = self.spanFrom(start), .kind = .{ .@"for" = .{ .target = target, .iter = iter } } });
            } else if (self.eatKeyword(.@"if")) {
                const condition = try self.parseExpr();
                try qualifiers.append(self.arena, .{ .span = self.spanFrom(start), .kind = .{ .@"if" = condition } });
            } else return qualifiers.items;
        }
    }

    fn parseRecord(self: *Parser) Error!Parsed {
        const start = self.bump().start;
        const group = self.enterGroup();
        self.skipLineBreaks();
        var fields: std.ArrayList(Field) = .empty;
        while (!self.at(.rbrace)) {
            const field_start = self.current().start;
            if (self.atDots(3)) {
                self.index += 3;
                const value = try self.parsePrecedence(0);
                try fields.append(self.arena, .{ .span = .{ .start = field_start, .end = value.span.end }, .kind = .{ .spread = value.expr } });
            } else {
                var key: *Expr = undefined;
                var path: std.ArrayList(Name) = .empty;
                const computed = self.eat(.lbracket);
                const quoted = self.at(.string);
                if (computed) {
                    self.skipLineBreaks();
                    key = try self.parseExpr();
                    self.skipLineBreaks();
                    _ = try self.expect(.rbracket);
                    if (!self.at(.colon)) return error.Unsupported;
                } else {
                    try path.append(self.arena, if (quoted) try literalText(self.arena, self.source, self.bump().start) else try self.expectLabel());
                    key = try self.newExpr(self.spanFrom(field_start), if (quoted) .str else .{ .ident = path.items[0] });
                    while (self.eat(.dot)) {
                        const name = try self.expectLabel();
                        try path.append(self.arena, name);
                        key = try self.newExpr(self.spanFrom(field_start), .{ .field = .{ .base = key, .name = name } });
                    }
                }
                if (self.eat(.colon)) {
                    const value = try self.parsePrecedence(0);
                    self.skipLineBreaks();
                    if (self.atKeyword(.@"for")) {
                        if (fields.items.len != 0) return error.Unsupported;
                        const qualifiers = try self.parseQualifiers();
                        self.leaveGroup(group);
                        _ = try self.expect(.rbrace);
                        return self.parsed(self.spanFrom(start), .{ .map_comp = .{ .key = key, .value = value.expr, .qualifiers = qualifiers } });
                    }
                    const span: Span = .{ .start = field_start, .end = value.span.end };
                    try fields.append(self.arena, .{ .span = span, .quoted = quoted, .kind = if (computed)
                        .{ .computed = .{ .key = key, .value = value.expr } }
                    else
                        .{ .named = .{ .path = path.items, .value = value.expr } } });
                } else {
                    if (path.items.len != 1 or quoted) return error.Unsupported;
                    try fields.append(self.arena, .{ .span = self.spanFrom(field_start), .kind = .{ .shorthand = path.items[0] } });
                }
            }
            self.skipLineBreaks();
            if (!self.eat(.comma)) break;
            self.skipLineBreaks();
        }
        self.leaveGroup(group);
        _ = try self.expect(.rbrace);
        return self.parsed(self.spanFrom(start), .{ .record = fields.items });
    }

    /// An expression that a `|>` after it ends.
    fn parseStageExpr(self: *Parser) Error!*Expr {
        const previous = self.pipe_is_boundary;
        self.pipe_is_boundary = true;
        defer self.pipe_is_boundary = previous;
        return self.parseExpr();
    }

    fn parseStage(self: *Parser) Error!PipeStage {
        const start = self.current().start;
        const info = self.stageHere() orelse {
            const value = try self.parseStageExpr();
            return .{ .span = self.spanFrom(start), .kind = .{ .expr = value } };
        };
        self.index += if (std.mem.indexOfScalar(u8, info.name, '.') != null) 3 else 1;
        const called = self.at(.lparen);
        const args = if (called) try self.parseArgs() else &.{};
        const body_follows = self.condition_expr and called and args.len == 0 and self.at(.lbrace);
        var block: ?*Block = null;
        if (self.at(.lbrace) and info.block and !body_follows) {
            block = try self.parseBlock();
        } else if (info.inlined and !body_follows and !self.atStageEnd()) {
            const value_start = self.current().start;
            const value = try self.parseStageExpr();
            const span = self.spanFrom(value_start);
            const statement = try self.newStmt(span.start, span.end, .{ .expr = value });
            block = try self.finishBlock(span, &.{}, try self.arena.dupe(*Stmt, &.{statement}));
        }
        return .{ .span = self.spanFrom(start), .kind = .{ .stream = .{ .info = info, .block = block, .args = args } } };
    }

    fn atStageEnd(self: *Parser) bool {
        self.skipComments();
        return self.atTerminator() or self.atAny(&.{ .pipe_gt, .rparen, .rbracket, .comma });
    }

    fn stageHere(self: *const Parser) ?*const StageInfo {
        const first = self.current();
        if (first.tag != .ident and first.tag != .proc_ident) return null;
        if (self.peekTag(1) == .dot and self.glued(1) and self.glued(2)) {
            return streamStage(self.source[first.start..self.peek(2).?.end]);
        }
        return streamStage(self.text(first));
    }

    fn parseRetry(self: *Parser, start: usize) Error!Parsed {
        var delays: std.ArrayList(*Expr) = .empty;
        const backoff = self.eatKeyword(.backoff);
        if (backoff) {
            try delays.append(self.arena, try self.parseDurationOperand());
            if (!self.eatRange()) return error.Unsupported;
            try delays.append(self.arena, try self.parseDurationOperand());
            _ = try self.expectKeyword(.within);
            try delays.append(self.arena, try self.parseDurationOperand());
        } else {
            _ = try self.expect(.lbracket);
            self.skipNewlines();
            while (!self.at(.rbracket)) {
                try delays.append(self.arena, try self.parseGroupedExpr());
                self.skipNewlines();
                if (!self.eat(.comma)) break;
                self.skipNewlines();
            }
            _ = try self.expect(.rbracket);
        }
        var pattern: ?*Pattern = null;
        if (self.atWord("on")) {
            self.index += 1;
            if (!self.at(.lparen)) return error.Unsupported;
            pattern = try self.parsePatternTest();
        }
        const block = try self.parseBlock();
        return self.parsed(self.spanFrom(start), .{ .retry = .{ .backoff = backoff, .delays = delays.items, .pattern = pattern, .block = block } });
    }

    fn parseWithinScope(self: *Parser, value_body: bool) Error!Parsed {
        const start = self.bump().start;
        const limit = try self.parseDurationOperand();
        const block = try self.parseBlock();
        return self.parsed(self.spanFrom(start), .{ .context_scope = .{ .kind = .within, .input = limit, .block = block, .value_body = value_body } });
    }

    fn parseContextScope(self: *Parser, value_body: bool) Error!Parsed {
        const start = self.current().start;
        const kind: ScopeKind = if (self.atWord("cd")) .cwd else .env;
        self.index += 2;
        self.skipNewlines();
        const input = try self.parseGroupedExpr();
        self.skipNewlines();
        _ = try self.expect(.rparen);
        self.skipSeparators();
        const block = try self.parseBlock();
        return self.parsed(self.spanFrom(start), .{ .context_scope = .{ .kind = kind, .input = input, .block = block, .value_body = value_body } });
    }

    fn parseTempdirScope(self: *Parser, value_body: bool) Error!Parsed {
        const start = self.current().start;
        const has_path = self.peekWord(2, "at");
        self.index += 1;
        const name = try self.expectName();
        var path: ?*Expr = null;
        if (has_path) {
            self.index += 1;
            path = (try self.parseHead()).expr;
        }
        const block = try self.parseBlock();
        if (block.params.len != 0) return error.Unsupported;
        block.params = try self.arena.dupe(Name, &.{name});
        block.binder = true;
        return self.parsed(self.spanFrom(start), .{ .tempdir_scope = .{ .path = path, .block = block, .value_body = value_body } });
    }

    // Types

    fn parseDeclaredType(self: *Parser) Error!*Type {
        const outer = self.declared_type;
        self.declared_type = true;
        const ty = try self.parseType();
        self.declared_type = outer;
        return if (!outer and self.atSplitClose()) error.Unsupported else ty;
    }

    fn atSplitClose(self: *const Parser) bool {
        return self.split_close != null and self.split_close.? == self.previousEnd();
    }

    /// The `]` of type arguments, for which a declared type also takes `>`.
    fn closeTypeArgs(self: *Parser) Error!void {
        if (self.atSplitClose()) {
            self.split_close = null;
            return;
        }
        if (self.eat(.rbracket)) return;
        if (!self.declared_type) return error.Unsupported;
        if (self.eat(.gt)) return;
        self.split_close = (try self.expect(.gt_gt)).end;
    }

    const BuiltInType = enum { List, Map, Stream, Module, Result, Union, Set, NonEmpty };

    fn parseTypeArgs(self: *Parser) Error![]const *Type {
        var args: std.ArrayList(*Type) = .empty;
        if (!self.at(.rbracket)) {
            try args.append(self.arena, try self.parseType());
            while (!self.atSplitClose() and self.eat(.comma)) try args.append(self.arena, try self.parseType());
        }
        try self.closeTypeArgs();
        return args.items;
    }

    fn parseType(self: *Parser) Error!*Type {
        const start = self.current().start;
        if (self.atKeyword(.proc) or self.atKeyword(.pure)) {
            const outer = self.declared_type;
            self.declared_type = false;
            defer self.declared_type = outer;
            const pure = self.bump().keyword == .pure;
            const params = try self.parseParams(false);
            const effects = if (pure) null else try self.parseEffects();
            _ = try self.expect(.arrow);
            const returns = try self.parseType();
            return self.create(Type{ .span = self.spanFrom(start), .kind = .{ .callable = .{ .pure = pure, .params = params, .effects = effects, .returns = returns } } });
        }
        const name = try self.expectName();
        var ty = try self.create(Type{ .span = undefined, .kind = .{ .named = name } });
        if (std.meta.stringToEnum(BuiltInType, name) != null) {
            _ = try self.expect(.lbracket);
            ty.kind = .{ .built_in = .{ .name = name, .args = try self.parseTypeArgs() } };
        } else if (self.at(.dot) and self.peekTag(1) == .ident) {
            self.index += 1;
            ty.kind = .{ .qualified = .{ .namespace = name, .name = try self.expectName() } };
        }
        ty.span = self.spanFrom(start);
        if (!self.atSplitClose() and self.eat(.lbracket)) {
            const args = try self.parseTypeArgs();
            ty = try self.create(Type{ .span = self.spanFrom(start), .kind = .{ .applied = .{ .base = ty, .args = args } } });
        }
        if (!self.atSplitClose() and self.eat(.question)) ty = try self.create(Type{ .span = self.spanFrom(start), .kind = .{ .optional = ty } });
        return ty;
    }

    // Patterns

    fn newPattern(self: *Parser, start: usize, kind: Pattern.Kind) Error!*Pattern {
        return self.create(Pattern{ .span = self.spanFrom(start), .kind = kind });
    }

    fn parseArmHead(self: *Parser) Error!struct { pattern: *Pattern, guard: ?*Expr, is_else: bool } {
        const start = self.current().start;
        const is_else = self.eatKeyword(.@"else");
        const pattern = if (is_else) try self.newPattern(start, .wildcard) else try self.parsePattern();
        const guard = if (!is_else and self.eatKeyword(.@"if")) try self.parseExpr() else null;
        _ = try self.expect(.fat_arrow);
        return .{ .pattern = pattern, .guard = guard, .is_else = is_else };
    }

    fn parsePatternTest(self: *Parser) Error!*Pattern {
        const pattern = try self.parsePatternTestSide();
        if (pattern.kind == .alternation) return error.Unsupported;
        try self.nameTypes(pattern);
        return pattern;
    }

    /// In a pattern test, `Family.Variant` is a name.
    fn nameTypes(self: *Parser, pattern: *Pattern) Error!void {
        switch (pattern.kind) {
            .variant => |variant| if (variant.fields.len == 0 and variant.family.len != 0) {
                pattern.kind = .{ .name = try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ variant.family, variant.variant }) };
            },
            .group => |inner| try self.nameTypes(inner),
            .alternation => |members| for (members) |member| try self.nameTypes(member),
            else => {},
        }
    }

    fn parsePatternTestSide(self: *Parser) Error!*Pattern {
        const start = self.current().start;
        const named = self.atAny(&.{ .ident, .proc_ident });
        var offset: usize = 1;
        while (self.peekTag(offset) == .dot and self.peekTag(offset + 1) == .ident) offset += 2;
        // A qualified name may end right before the block of the condition.
        if (self.condition_expr and named and offset > 1 and self.peekTag(offset) == .lbrace and !self.braceIsPayload(offset)) {
            var name: std.ArrayList(u8) = .empty;
            try name.appendSlice(self.arena, self.text(self.bump()));
            while (self.eat(.dot)) try name.print(self.arena, ".{s}", .{try self.expectName()});
            return self.newPattern(start, .{ .name = name.items });
        }
        if (self.condition_expr and self.at(.dot) and self.peekTag(1) == .ident and self.peekTag(2) == .lbrace and !self.braceIsPayload(2)) {
            self.index += 1;
            const variant = try self.expectName();
            return self.newPattern(start, .{ .variant = .{ .family = "", .variant = variant, .fields = &.{} } });
        }
        if (named and isAny(self.peekTag(offset), &.{ .lbracket, .question })) {
            const ty = try self.parseType();
            return self.newPattern(start, .{ .type = .{ .binding = null, .ty = ty } });
        }
        return self.parsePattern();
    }

    fn braceIsPayload(self: *const Parser, brace: usize) bool {
        var field = brace + 1;
        while (self.peekTag(field) == .newline) field += 1;
        return switch (self.peekTag(field) orelse return false) {
            .ident, .proc_ident => self.peekTag(field + 1) == .colon,
            .dot => self.peekTag(field + 1) == .dot,
            .rbrace => isAny(self.peekTag(field + 1), &.{ .lbrace, .comma }),
            else => false,
        };
    }

    fn parsePattern(self: *Parser) Error!*Pattern {
        const start = self.current().start;
        const first = try self.parseAliasPattern();
        if (!self.at(.pipe)) return first;
        var members: std.ArrayList(*Pattern) = .empty;
        try members.append(self.arena, first);
        while (self.eat(.pipe)) {
            self.skipLineBreaks();
            try members.append(self.arena, try self.parseAliasPattern());
        }
        return self.newPattern(start, .{ .alternation = members.items });
    }

    fn parseAliasPattern(self: *Parser) Error!*Pattern {
        const start = self.current().start;
        const named = self.atAny(&.{ .ident, .proc_ident });
        var pattern = try self.parsePatternPrimary();
        if (named and (pattern.kind == .wildcard or pattern.kind == .name) and self.atWord("is")) {
            self.index += 1;
            const binding = if (pattern.kind == .name) pattern.kind.name else null;
            const ty = try self.parseType();
            pattern = try self.newPattern(start, .{ .type = .{ .binding = binding, .ty = ty } });
        }
        while (self.atWord("as") and !self.atHeadAs()) {
            self.index += 1;
            const name = try self.expectName();
            pattern = try self.newPattern(start, .{ .alias = .{ .pattern = pattern, .name = name } });
        }
        return pattern;
    }

    fn parsePatternPrimary(self: *Parser) Error!*Pattern {
        const token = self.current();
        const start = token.start;
        switch (token.tag) {
            .lparen => {
                self.index += 1;
                self.skipLineBreaks();
                const inner = try self.parsePattern();
                self.skipLineBreaks();
                _ = try self.expect(.rparen);
                return self.newPattern(start, .{ .group = inner });
            },
            .ident, .proc_ident => return self.parseNamePattern(),
            .dot => {
                self.index += 1;
                const variant = try self.expectName();
                if (self.at(.lparen)) {
                    const name = try std.fmt.allocPrint(self.arena, ".{s}", .{variant});
                    return self.newPattern(start, .{ .constructor = .{ .name = name, .arg = try self.parsePatternArgs() } });
                }
                const fields = if (self.at(.lbrace)) (try self.parsePatternFields()).fields else &.{};
                return self.newPattern(start, .{ .variant = .{ .family = "", .variant = variant, .fields = fields } });
            },
            .minus => {
                self.index += 1;
                if (!self.atAny(&.{ .int, .float }) or !self.glued(0)) return error.Unsupported;
                const magnitude = try self.parsePrimary();
                const value = try self.newExpr(self.spanFrom(start), .{ .unary = .{ .op = .neg, .expr = magnitude.expr } });
                return self.newPattern(start, .{ .literal = value });
            },
            .fmt_string => {
                self.index += 1;
                return self.newPattern(start, .text);
            },
            .keyword, .int, .float, .duration, .string, .bytes => {
                if (token.keyword) |keyword| if (keyword != .null and keyword != .true and keyword != .false) return error.Unsupported;
                const value = try self.parsePrimary();
                return self.newPattern(start, .{ .literal = value.expr });
            },
            .lbracket => {
                self.index += 1;
                self.skipLineBreaks();
                var elements: std.ArrayList(*Pattern) = .empty;
                var rest: ?*Pattern = null;
                while (!self.at(.rbracket)) {
                    if (rest != null) return error.Unsupported;
                    const element_start = self.current().start;
                    if (self.eatRange()) {
                        const name = if (self.at(.ident)) try self.expectName() else "_";
                        rest = try self.newPattern(element_start, if (std.mem.eql(u8, name, "_")) .wildcard else .{ .name = name });
                    } else try elements.append(self.arena, try self.parsePattern());
                    self.skipLineBreaks();
                    if (!self.eat(.comma)) break;
                    self.skipLineBreaks();
                }
                _ = try self.expect(.rbracket);
                return self.newPattern(start, .{ .list = .{ .elements = elements.items, .rest = rest } });
            },
            .lbrace => {
                const fields = try self.parsePatternFields();
                return self.newPattern(start, .{ .record = .{ .fields = fields.fields, .rest = fields.rest } });
            },
            else => return error.Unsupported,
        }
    }

    fn parseNamePattern(self: *Parser) Error!*Pattern {
        const start = self.current().start;
        const name = self.text(self.bump());
        if (std.mem.eql(u8, name, "_")) return self.newPattern(start, .wildcard);
        if (std.mem.eql(u8, name, "is")) {
            var facet = try self.expectName();
            if (self.at(.dot) and self.peekTag(1) == .ident) {
                self.index += 1;
                facet = try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ facet, try self.expectName() });
            }
            return self.newPattern(start, .{ .facet = facet });
        }
        if (self.at(.dot) and !self.atRange()) {
            self.index += 1;
            const second = try self.expectName();
            const qualified = try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ name, second });
            if (self.eat(.lparen)) {
                const arg = if (self.at(.rparen)) null else try self.parsePattern();
                _ = try self.expect(.rparen);
                return self.newPattern(start, .{ .constructor = .{ .name = qualified, .arg = arg } });
            }
            const nested = self.at(.dot) and !self.atRange();
            if (nested) self.index += 1;
            const variant = if (nested) try self.expectName() else second;
            const fields = if (self.at(.lbrace)) (try self.parsePatternFields()).fields else &.{};
            return self.newPattern(start, .{ .variant = .{ .family = if (nested) qualified else name, .variant = variant, .fields = fields } });
        }
        if (self.at(.lparen)) return self.newPattern(start, .{ .constructor = .{ .name = name, .arg = try self.parsePatternArgs() } });
        return self.newPattern(start, .{ .name = name });
    }

    fn parsePatternArgs(self: *Parser) Error!?*Pattern {
        self.index += 1;
        if (self.eat(.rparen)) return null;
        const start = self.current().start;
        var arg = try self.parsePattern();
        if (self.at(.comma)) {
            var members: std.ArrayList(*Pattern) = .empty;
            try members.append(self.arena, arg);
            while (self.eat(.comma)) {
                if (self.at(.rparen)) break;
                try members.append(self.arena, try self.parsePattern());
            }
            arg = try self.newPattern(start, .{ .tuple = members.items });
        }
        _ = try self.expect(.rparen);
        return arg;
    }

    fn parsePatternFields(self: *Parser) Error!struct { fields: []const PatternField, rest: bool } {
        self.index += 1;
        self.skipNewlines();
        var fields: std.ArrayList(PatternField) = .empty;
        var rest = false;
        while (!self.at(.rbrace)) {
            if (self.atDots(2)) {
                self.index += 2;
                rest = true;
            } else {
                const start = self.current().start;
                const name = try self.expectLabel();
                const pattern = if (self.eat(.colon)) try self.parsePattern() else try self.newPattern(start, .{ .name = name });
                try fields.append(self.arena, .{ .name = name, .pattern = pattern, .span = self.spanFrom(start) });
            }
            self.skipNewlines();
            if (!self.eat(.comma)) break;
            self.skipNewlines();
        }
        _ = try self.expect(.rbrace);
        return .{ .fields = fields.items, .rest = rest };
    }

    // Commands

    fn parseCommandStatement(self: *Parser, start: usize) Error!*Stmt {
        if (self.atKeyword(.run)) {
            const run = try self.parseRun();
            if (self.atRunPipeline()) {
                const pipeline = try self.parseRunPipeline(run);
                return self.newStmt(start, try self.endStatement(), .{ .expr = pipeline });
            }
            run.propagated = self.eat(.question);
            const end = try self.endStatement();
            return self.newStmt(start, end, .{ .command = try self.create(Command{ .kind = .{ .run = run }, .propagated = false }) });
        }
        if (self.atWord("cd")) return error.Unsupported;
        const core = !(self.peekTag(1) == .dot and self.glued(1)) and (self.atWord("print") or self.atWord("eprint"));
        var name: std.ArrayList(u8) = .empty;
        try name.appendSlice(self.arena, try self.expectProcName());
        while (!core and self.at(.dot)) {
            self.index += 1;
            try name.print(self.arena, ".{s}", .{try self.expectProcName()});
        }
        var args: std.ArrayList(Word) = .empty;
        while (!self.atCommandEnd() and !(core and self.atWhenGuard())) try args.append(self.arena, try self.parseWord());
        const propagated = self.eat(.question);
        const command = try self.create(Command{ .kind = .{ .call = .{ .name = name.items, .args = args.items } }, .propagated = propagated });
        return self.finishStatement(start, .{ .command = command }, core and self.atWhenGuard());
    }

    /// A comment between the parts of a command does not end it.
    fn skipPartGap(self: *Parser) void {
        while (self.at(.comment) and !self.atLineComment()) self.index += 1;
    }

    fn atCommandEnd(self: *Parser) bool {
        self.skipPartGap();
        return self.atTerminator() or self.at(.question);
    }

    fn atRunSegmentEnd(self: *Parser) bool {
        self.skipPartGap();
        return self.atTerminator() or self.atAny(&.{ .question, .lbrace, .pipe, .pipe_gt }) or (self.parenthesized > 0 and self.at(.rparen));
    }

    fn atRunPipeline(self: *const Parser) bool {
        const index = self.index + @intFromBool(self.at(.question));
        if (index < self.tokens.len and self.tokens[index].tag == .pipe_gt) return true;
        const continuation = self.continuationAt(index) orelse return false;
        return continuation.kind == .pipeline;
    }

    fn parseRunPipeline(self: *Parser, run: *Run) Error!*Expr {
        return (try self.parseOperators(try self.runValue(run), 0, false)).expr;
    }

    fn runValue(self: *Parser, run: *Run) Error!Parsed {
        const value = try self.parsed(run.span, .{ .run = run });
        if (!self.at(.question) or !self.atRunPipeline()) return value;
        self.index += 1;
        return self.parsed(self.spanFrom(run.span.start), .{ .@"try" = value.expr });
    }

    fn parseRun(self: *Parser) Error!*Run {
        const start = self.current().start;
        var segments: std.ArrayList(Run.Segment) = .empty;
        try segments.append(self.arena, try self.parseRunSegment());
        while (self.eat(.pipe)) {
            if (!self.atKeyword(.run)) return error.Unsupported;
            try segments.append(self.arena, try self.parseRunSegment());
        }
        return self.create(Run{ .span = .{ .start = start, .end = segments.items[segments.items.len - 1].span.end }, .segments = segments.items });
    }

    fn parseRunSegment(self: *Parser) Error!Run.Segment {
        const start = self.bump().start;
        var head: []const u8 = "run";
        if (self.at(.dot) and self.glued(0)) {
            self.index += 1;
            const member = try self.expectMember();
            head = try std.fmt.allocPrint(self.arena, "run.{s}", .{member});
            if (std.mem.eql(u8, member, "capture") or std.mem.eql(u8, member, "stream")) {
                if (!self.at(.minus) or self.peekTag(1) != .minus) return error.Unsupported;
                self.index += 2;
                head = try std.fmt.allocPrint(self.arena, "{s} --{s}", .{ head, try self.expectProcName() });
            }
        }
        var options: std.ArrayList(Run.Option) = .empty;
        while (self.at(.minus) and self.peekTag(1) == .minus and self.glued(1)) {
            if (!self.peekWord(2, "timeout") and !self.peekWord(2, "cpumax") and !self.peekWord(2, "accept")) break;
            self.index += 2;
            const name = try self.expectName();
            _ = try self.expect(.equals);
            try options.append(self.arena, .{ .name = name, .value = try self.parseRunOption() });
        }
        var env: std.ArrayList(Run.Assignment) = .empty;
        while (self.at(.ident) and self.peekTag(1) == .equals) {
            const name = self.bump();
            self.index += 1;
            const value = try self.parseWord();
            try env.append(self.arena, .{ .name = self.text(name), .value = value, .span = self.spanFrom(name.start) });
        }
        const grouped = self.at(.lparen) and isAny(self.peekTag(1), &.{ .newline, .comment });
        if (grouped) {
            self.index += 1;
            self.skipLineBreaks();
        }
        const target = try self.parseWord();
        var tail: std.ArrayList(Run.Operand) = .empty;
        while (true) {
            if (grouped) {
                self.skipLineBreaks();
                if (self.eat(.rparen)) break;
            } else if (self.atRunSegmentEnd()) break;
            if (try self.parseRedirection()) |redirection| {
                try tail.append(self.arena, .{ .redirection = redirection });
            } else try tail.append(self.arena, .{ .word = try self.parseWord() });
        }
        return .{ .span = self.spanFrom(start), .head = head, .options = options.items, .env = env.items, .grouped = grouped, .target = target, .tail = tail.items };
    }

    fn parseRunOption(self: *Parser) Error!*Expr {
        const token = self.current();
        const continues = self.glued(1) and isAny(self.peekTag(1), &.{ .dot, .lparen, .lbracket });
        switch (token.tag) {
            .int => {
                self.index += 1;
                return self.newExpr(token.span(), .{ .int = try intText(self.arena, self.text(token)) });
            },
            .duration => {
                self.index += 1;
                return self.newExpr(token.span(), .{ .duration = try durationText(self.arena, self.text(token)) });
            },
            .ident => if (!continues) {
                self.index += 1;
                return self.newExpr(token.span(), .{ .ident = self.text(token) });
            },
            else => {},
        }
        const previous = self.run_option_value;
        self.run_option_value = true;
        defer self.run_option_value = previous;
        return self.parseTypedWord();
    }

    /// An expression that a space ends.
    fn parseTypedWord(self: *Parser) Error!*Expr {
        const trailing = self.trailing_statement_try;
        self.trailing_statement_try = false;
        self.command_arg_expr = true;
        defer self.trailing_statement_try = trailing;
        return self.parseExpr();
    }

    fn parseRedirection(self: *Parser) Error!?Run.Redirection {
        const first = self.current();
        const start = first.start;
        const second = self.peekTag(1);
        var operator: []const u8 = undefined;
        if (first.tag == .int and std.mem.eql(u8, self.text(first), "2") and self.glued(1) and (second == .gt or second == .gt_gt)) {
            operator = if (second == .gt) "2>" else "2>>";
            self.index += 2;
        } else if (first.tag == .gt_gt) {
            operator = ">>";
            self.index += 1;
        } else if (first.tag == .gt or first.tag == .lt) {
            const dup = second == .amp;
            operator = if (first.tag == .gt) (if (dup) ">&" else ">") else (if (dup) "<&" else "<");
            self.index += if (dup) 2 else 1;
        } else return null;
        const target_start = self.current().start;
        const target: Word = if (self.at(.bytes)) blk: {
            const value = try self.parseTypedWord();
            break :blk .{ .span = self.spanFrom(target_start), .kind = .{ .typed = value } };
        } else try self.parseWord();
        return .{ .operator = operator, .target = target, .span = self.spanFrom(start) };
    }

    /// Whether the word here is a name or string with a call or an index.
    fn wordStartsChain(self: *const Parser) bool {
        if (!self.atAny(&.{ .ident, .string })) return false;
        var offset: usize = 1;
        while (true) switch (self.peekTag(offset) orelse return false) {
            .question => {
                if (!self.glued(offset) or !self.glued(offset + 1) or !isAny(self.peekTag(offset + 1), &.{ .dot, .lbracket })) return false;
                offset += 1;
            },
            .dot => {
                if (!self.glued(offset) or !self.glued(offset + 1) or !isLabel(self.peekTag(offset + 1))) return false;
                offset += 2;
            },
            .lparen, .lbracket => return self.glued(offset),
            else => return false,
        };
    }

    fn parseWord(self: *Parser) Error!Word {
        const start = self.current().start;
        if (self.wordStartsChain() or self.atAny(&.{ .path_string, .glob_string, .env_string, .path_fmt_string, .fmt_string })) {
            const value = try self.parseTypedWord();
            return .{ .span = self.spanFrom(start), .kind = .{ .typed = value } };
        }
        if (self.eat(.at)) {
            const token = self.current();
            if (token.tag == .ident) {
                self.index += 1;
                return .{ .span = self.spanFrom(start), .kind = .{ .splice_name = self.text(token) } };
            }
            if (token.tag == .glob_string) {
                self.index += 1;
                return .{ .span = self.spanFrom(start), .kind = .{ .splice_expr = try self.newExpr(token.span(), .glob_str) } };
            }
            _ = try self.expect(.lparen);
            const value = try self.parseGroupedExpr();
            _ = try self.expect(.rparen);
            return .{ .span = self.spanFrom(start), .kind = .{ .splice_expr = value } };
        }
        if (self.eat(.lparen)) {
            const value = try self.parseGroupedExpr();
            _ = try self.expect(.rparen);
            return .{ .span = self.spanFrom(start), .kind = .{ .typed = value } };
        }
        var parts: std.ArrayList(Word.Part) = .empty;
        var end = start;
        while (self.atWordPart() and self.current().start == end) {
            const token = self.bump();
            switch (token.tag) {
                .string => try self.parseWordString(&parts, token),
                .dollar_ident => try parts.append(self.arena, .{ .shorthand = try self.parseShorthand(token) }),
                .dollar_lbrace => {
                    const value = try self.parseGroupedExpr();
                    _ = try self.expect(.rbrace);
                    try parts.append(self.arena, .{ .interpolation = value });
                },
                else => {
                    const last = if (parts.items.len == 0) null else &parts.items[parts.items.len - 1];
                    if (last != null and last.?.* == .bare) {
                        last.?.bare = self.source[token.start - last.?.bare.len .. token.end];
                    } else try parts.append(self.arena, .{ .bare = self.text(token) });
                },
            }
            end = self.previousEnd();
        }
        if (parts.items.len == 0 or (self.at(.lparen) and self.current().start == end)) return error.Unsupported;
        return .{ .span = .{ .start = start, .end = end }, .kind = .{ .parts = parts.items } };
    }

    fn atWordPart(self: *const Parser) bool {
        return switch (self.current().tag) {
            .eof, .newline, .comment, .semicolon, .rbrace, .at, .question, .pipe, .pipe_gt, .amp, .lparen => false,
            .rparen => self.parenthesized == 0,
            else => true,
        };
    }

    fn parseShorthand(self: *Parser, token: Token) Error!*Expr {
        var value = try self.newExpr(token.span(), .{ .ident = self.source[token.start + 1 .. token.end] });
        while (self.current().start == self.previousEnd()) {
            if (self.at(.dot) and self.glued(1) and isLabel(self.peekTag(1))) {
                self.index += 1;
                const name = try self.expectLabel();
                value = try self.newExpr(self.spanFrom(token.start), .{ .field = .{ .base = value, .name = name } });
            } else if (self.at(.lparen)) {
                const args = try self.parseArgs();
                value = try self.newExpr(self.spanFrom(token.start), .{ .call = .{ .callee = value, .args = args } });
            } else break;
        }
        return value;
    }

    fn parseWordString(self: *Parser, parts: *std.ArrayList(Word.Part), token: Token) Error!void {
        const quoted = scanQuoted(self.source, token.start) orelse return error.Unsupported;
        const before = parts.items.len;
        for (try withoutMargin(self.arena, self.source, quoted, try wordChunks(self.arena, self.source, quoted))) |chunk| {
            if (chunk.expression) {
                var inner = try self.parserOf(chunk.span);
                const value = try inner.parseExpr();
                if (!inner.at(.eof)) return error.Unsupported;
                const braced = self.source[chunk.span.start - 1] == '{';
                try parts.append(self.arena, if (braced) .{ .interpolation = value } else .{ .shorthand = value });
                continue;
            }
            // Each line of a block string is a part of its own.
            var value: std.ArrayList(u8) = .empty;
            try appendText(self.arena, &value, self.source, quoted, chunk.span);
            try parts.append(self.arena, .{ .quoted = value.items });
        }
        if (parts.items.len == before) try parts.append(self.arena, .{ .quoted = "" });
    }
};
