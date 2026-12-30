//! The arena program the parser builds. Every expression carries a dense
//! `id` so the checker can publish facts in tables keyed by it.

const std = @import("std");
const Span = @import("source.zig").Span;

pub const IntegerRange = struct {
    low: i64,
    high: i64,
    first: Span,
    last: Span,
    inclusive: bool,
};

pub const SchemaPolicy = enum(u32) {
    preserve,
    exact,
    stripped,

    pub fn fromMethod(name: []const u8) ?SchemaPolicy {
        if (std.mem.eql(u8, name, "require")) return .preserve;
        if (std.mem.eql(u8, name, "require_exact")) return .exact;
        if (std.mem.eql(u8, name, "require_stripped")) return .stripped;
        return null;
    }
};

pub const TypeExpr = struct {
    name: []const u8,
    span: Span,
    args: []const *TypeExpr,
    /// Written `T?`.
    optional: bool = false,
    /// `alias.Name`: a type an imported module exports.
    module: ?[]const u8 = null,
    /// `{name: T = default, ...}`, written only as a `type` declaration's
    /// value.
    record: ?[]const SchemaField = null,
    variants: ?[]const []const u8 = null,
    variant_spans: []const Span = &.{},
    variant_payloads: ?[]const []const *TypeExpr = null,
    wire_values: ?[]const []const u8 = null,
    wire_expressions: []const *Expr = &.{},
    error_variants: []const ErrorVariant = &.{},
    module_contract: ?ModuleContract = null,
    callable_type: ?CallableType = null,
};

pub const CallableType = struct {
    kind: FuncKind,
    params: []const Param,
    ret: *TypeExpr,
    effects: ?[]const Effect,
};

pub const ErrorVariant = struct {
    name: []const u8,
    span: Span,
    fields: []const SchemaField,
    facets: []const []const u8 = &.{},
};

pub const ModuleContract = struct {
    exact: bool,
    methods: []const ModuleExport,
    values: []const ModuleValue,
};

pub const ModuleValue = struct {
    name: []const u8,
    ty: *TypeExpr,
    optional: bool,
};

pub const ModuleExport = struct {
    name: []const u8,
    span: Span,
    kind: FuncKind,
    params: []const Param,
    ret: ?*TypeExpr,
    effects: ?[]const Effect,
    optional: bool = false,
};

pub const SchemaField = struct {
    name: []const u8,
    span: Span,
    ty: *TypeExpr,
    default: ?*Expr,
};

/// `name: value`, or the pun `name:` for `name: name`.
pub const NamedArg = struct {
    name: []const u8,
    name_span: Span,
    value: *Expr,
    span: Span,
};

pub const UnaryOp = enum { neg, not };

pub const Comprehension = enum { list, map };

pub fn literalBool(expr: *const Expr) ?bool {
    return switch (expr.kind) {
        .boolean => |value| value,
        .paren => |inner| literalBool(inner),
        .unary => |unary| if (unary.op == .not) if (literalBool(unary.operand)) |value| !value else null else null,
        else => null,
    };
}

pub fn integerLiteral(expr: *const Expr) ?i64 {
    return switch (expr.kind) {
        .int => |n| n,
        .uint => |n| std.math.cast(i64, n),
        .paren => |inner| integerLiteral(inner),
        .unary => |u| blk: {
            if (u.op != .neg) return null;
            var operand = u.operand;
            while (operand.kind == .paren) operand = operand.kind.paren;
            if (operand.kind != .int) return null;
            break :blk std.math.negate(operand.kind.int) catch null;
        },
        else => null,
    };
}

pub fn negativeLiteralIndex(expr: *const Expr) ?u32 {
    var value = expr;
    while (value.kind == .paren) value = value.kind.paren;
    if (value.kind != .unary or value.kind.unary.op != .neg) return null;
    const operand = value.kind.unary.operand;
    if (operand.kind != .int or operand.kind.int <= 0) return null;
    return std.math.cast(u32, operand.kind.int);
}

pub const BinaryOp = enum {
    add,
    sub,
    set_union,
    set_intersect,
    mul,
    div,
    rem,
    eq,
    ne,
    lt,
    le,
    gt,
    ge,
    @"and",
    @"or",
    /// `??`
    fallback,
    /// `in` and `not in`
    in,
    not_in,

    pub fn text(op: BinaryOp) []const u8 {
        return switch (op) {
            .add => "+",
            .sub => "-",
            .set_union => "|",
            .set_intersect => "&",
            .mul => "*",
            .div => "/",
            .rem => "%",
            .eq => "==",
            .ne => "!=",
            .lt => "<",
            .le => "<=",
            .gt => ">",
            .ge => ">=",
            .@"and" => "and",
            .@"or" => "or",
            .fallback => "??",
            .in => "in",
            .not_in => "not in",
        };
    }

    /// Binding strength, loosest first.
    pub fn level(op: BinaryOp) u8 {
        return switch (op) {
            .@"or", .fallback => 1,
            .@"and" => 2,
            .eq, .ne => 3,
            .lt, .le, .gt, .ge, .in, .not_in => 4,
            .add, .sub, .set_union => 5,
            .mul, .div, .rem, .set_intersect => 6,
        };
    }

    /// `<`, `<=`, `>`, `>=`. Membership binds at the same level but, at the
    /// target, needs no grouping beside equality.
    pub fn isOrdering(op: BinaryOp) bool {
        return switch (op) {
            .lt, .le, .gt, .ge => true,
            else => false,
        };
    }

    pub fn isSetSymbol(op: BinaryOp) bool {
        return op == .set_union or op == .set_intersect;
    }

    pub fn isMembership(op: BinaryOp) bool {
        return op == .in or op == .not_in;
    }

    pub fn isEquality(op: BinaryOp) bool {
        return op == .eq or op == .ne;
    }

    pub fn isComparison(op: BinaryOp) bool {
        return op.isEquality() or op.isOrdering() or op.isMembership();
    }

    /// The operators that must be grouped explicitly when mixed.
    pub fn isLogical(op: BinaryOp) bool {
        return op == .@"and" or op == .@"or" or op == .fallback;
    }

    /// `and` and `or`, which take and give `Bool`.
    pub fn isBoolean(op: BinaryOp) bool {
        return op == .@"and" or op == .@"or";
    }
};

pub const FPart = union(enum) {
    text: []const u8,
    expr: *Expr,
    dollar_name: struct { name: []const u8, span: Span },
    /// The `:>N`, `:<N` or `:0N` width spec of the `expr` part before it.
    pad: Pad,
};

pub const Pad = struct {
    kind: enum(u32) { right, left, zero },
    width: u32,
};

pub const PipelineStage = enum {
    each,
    tee,
    map,
    where,
    flat_map,
    any,
    all,

    pub fn transformsItems(self: PipelineStage) bool {
        return self == .map or self == .where or self == .flat_map;
    }

    pub fn stopOn(self: PipelineStage) ?bool {
        return switch (self) {
            .any => true,
            .all => false,
            else => null,
        };
    }
};
pub const AggregateStage = enum { sum, min, max, first, last };
pub const ReduceMode = enum { sum, min, max };

/// A mode a `configured` reduce-by may run. A `literal` mode was written
/// `true` and is checked against the value type; a `dynamic` one is selected
/// by a Bool expression and checked when it runs.
pub const ReduceCandidate = struct { mode: ReduceMode, selection: enum { literal, dynamic } };

pub const ReduceOption = enum {
    sum,
    min,
    max,
    jobs,

    pub fn mode(self: ReduceOption) ?ReduceMode {
        return switch (self) {
            .sum => .sum,
            .min => .min,
            .max => .max,
            .jobs => null,
        };
    }
};

pub const ReduceOptions = union(enum) {
    fixed: struct { mode: ReduceMode, jobs: ?*Expr },
    configured: struct {
        arguments: []const ReduceArgument,
        possible_modes: []const ReduceCandidate,
    },
    invalid_literal: ?*Expr,
    spread: *Expr,
};

pub const ReduceArgument = struct { option: ReduceOption, value: *Expr };

pub const KeyCallback = struct {
    binding: []const u8,
    binding_span: Span,
    body: *Block,
    named: ?*Expr = null,
};

pub const KeyStage = enum { group, unique };

pub const ShapeStage = union(enum) {
    batch: BatchStage,
    drop: *Expr,
    repeat: *Expr,
    range: union(enum) { bounds: [2]RangeBound, spread: *Expr },
    shuffle: ?*Expr,
    zip: *Expr,
    enumerate,
};

pub const BatchOption = enum { count, max_bytes, max_argv };
pub const BatchArgument = struct { option: BatchOption, value: *Expr };
pub const BatchStage = union(enum) { arguments: []const BatchArgument, spread: *Expr };

pub const RangeEndpoint = enum { start, end };
pub const RangeBound = struct { kind: RangeEndpoint, value: *Expr };
pub const StageParameter = enum { columns, count, desc, init, jobs, other, seed, size };

pub const PipelineSuffix = union(enum) {
    none,
    sort: struct { span: Span, descending: ?*Expr, take: ?*Expr = null },
    take: *Expr,
    count,
};

pub const WaitUntilPace = union(enum) {
    none,
    every: *Expr,
    backoff: struct { first: *Expr, cap: *Expr },
};

pub const RetrySelectorReject = struct {
    kind: enum { capture, alias },
    span: Span,
};

pub const WaitUntilSugar = struct {
    span: Span,
    condition: *Expr,
    limit: *Expr,
    pace: WaitUntilPace,
};

pub const Expr = struct {
    id: u32,
    span: Span,
    kind: Kind,
    propagation_span: ?Span = null,
    guarded_method_span: ?Span = null,
    stage_spread_parameter: ?StageParameter = null,
    /// Parentheses that a structured pipeline may keep: around the input of a
    /// stage and around what a comprehension yields.
    grouped_stage_input: bool = false,
    shorthand_span: ?Span = null,
    wait_until: ?WaitUntilSugar = null,

    pub fn materializedSource(self: *const Expr) *const Expr {
        return if (self.kind == .collect_stream) self.kind.collect_stream else self;
    }

    pub fn isValueCallPipeline(self: *const Expr) bool {
        if (self.kind != .block or self.kind.block.stmts.len != 2) return false;
        const binding = self.kind.block.stmts[0];
        return binding.kind == .let and binding.kind.let.pipeline_input and self.kind.block.stmts[1].kind == .expr;
    }

    pub fn isEmptyListMembership(self: *const Expr) bool {
        if (self.kind != .binary) return false;
        const binary = self.kind.binary;
        return binary.op.isMembership() and binary.rhs.kind == .list and binary.rhs.kind.list.len == 0;
    }

    /// Constructor patterns share payload syntax but resolve their names
    /// differently for Tree(...), k.Tree(...) and .Tree(...).
    pub fn patternArguments(self: *const Expr) ?struct { args: []const *Expr, named: []const NamedArg } {
        return switch (self.kind) {
            inline .call, .method, .variant_payload => |pattern| .{ .args = pattern.args, .named = pattern.named },
            else => null,
        };
    }

    pub fn eachUsesCallback(self: *const Expr) bool {
        if (self.kind != .pipeline or self.kind.pipeline.stage != .each) return false;
        const pipeline = self.kind.pipeline;
        return pipeline.named_callback != null or
            (pipeline.body.stmts.len == 1 and pipeline.body.stmts[0].kind == .expr);
    }

    pub const Kind = union(enum) {
        int: i64,
        float: f64,
        uint: u64,
        duration: u64,
        regex: []const u8,
        string: []const u8,
        env_string: []const u8,
        path: []const u8,
        glob_literal: []const u8,
        bytes: []const u8,
        null,
        boolean: bool,
        fstring: []const FPart,
        fpath: []const FPart,
        name: []const u8,
        variant: []const u8,
        variant_payload: struct { name: []const u8, args: []const *Expr, named: []const NamedArg },
        unary: struct { op: UnaryOp, operand: *Expr },
        binary: struct { op: BinaryOp, op_span: Span, lhs: *Expr, rhs: *Expr },
        call: struct { callee: []const u8, callee_span: Span, args: []const *Expr, named: []const NamedArg = &.{} },
        if_expr: struct { cond: *Expr, then: *Block, otherwise: *Block },
        if_let_expr: *Stmt,
        scope: *Stmt,
        result_match: struct { value: *Expr, module: ?[]const u8, family: []const u8, variant: []const u8, fields: []const BindingField, literals: []const ErrorFieldLiteral, failure: *Expr, otherwise: *Expr, inferred: ?Span = null, qualifier: ?Span = null },
        result_match_values: struct { value: *Expr, arms: []const ResultValueArm },
        scalar_match: struct { subject: *Expr, arms: []const ScalarMatchArm, pattern_condition: bool = false, pattern_test: bool = false },
        block: *Block,
        value_loop: *Block,
        error_context: struct { label: *Expr, body: *Block },
        collect: *Block,
        map_collect: *Expr,
        collect_stream: *Expr,
        take_stream: struct { source: *Expr, limit: *Expr, stage: Span },
        aggregate_pipeline: struct { source: *Expr, stage: Span, operator: AggregateStage },
        sort_pipeline: struct { source: *Expr, stage: Span, descending: ?*Expr, key: ?KeyCallback },
        count_pipeline: struct { source: *Expr, stage: Span, key: KeyCallback },
        key_pipeline: struct { source: *Expr, stage: Span, key: KeyCallback, operator: KeyStage },
        shape_pipeline: struct { source: *Expr, stage: Span, operator: ShapeStage },
        /// `settle` holds the argument that asked for it. Its callback's body is then
        /// one `try` around what was written, and an item that fails gives its `Err`.
        parallel_pipeline: struct {
            source: *Expr,
            stage: Span,
            jobs: ?*Expr,
            callback: KeyCallback,
            settle: ?NamedArg = null,

            pub fn settles(self: @This()) bool {
                const argument = self.settle orelse return false;
                return argument.value.kind == .boolean and argument.value.kind.boolean;
            }

            /// The callback's block as it was written.
            pub fn written(self: @This()) *Block {
                return if (self.settles()) self.callback.body.stmts[0].kind.expr.kind.recovery else self.callback.body;
            }
        },
        fold_pipeline: struct {
            source: *Expr,
            initial: *Expr,
            stage: Span,
            accumulator: []const u8,
            accumulator_span: Span,
            item: []const u8,
            item_span: Span,
            body: *Block,
        },
        reduce_by: struct {
            source: *Expr,
            stage: Span,
            options: ReduceOptions,
            binding: []const u8,
            binding_span: Span,
            body: *Block,
        },
        table_print: struct { source: *Expr, columns: ?*Expr, stage: Span },
        buffer_adapter: struct {
            source: *Expr,
            stage: Span,
            kind: union(enum) { text_lines, bytes_chunks: *Expr, json_lines },
            invalid_arity: bool = false,
        },
        recovery: *Block,
        within_scope: struct { limit: *Expr, body: *Block },
        retry_delays: struct { delays: *Expr, selector: ?*Expr = null, selector_facet: ?[]const u8 = null, selector_facet_span: ?Span = null, selector_reject: ?RetrySelectorReject = null, body: *Block },
        retry_backoff: struct { first: *Expr, cap: *Expr, limit: *Expr, selector: ?*Expr = null, selector_facet: ?[]const u8 = null, selector_facet_span: ?Span = null, selector_reject: ?RetrySelectorReject = null, body: *Block },
        pipeline: struct {
            stage: PipelineStage,
            stage_span: Span,
            iterable: *Expr,
            binding: []const u8,
            binding_span: Span,
            body: *Block,
            suffix: PipelineSuffix = .none,
            named_callback: ?*Expr = null,
        },
        paren: *Expr,
        list: []const *Expr,
        spread: *Expr,
        named_spread: *Expr,
        /// `receiver.name(args)`: a method, or a module function when the
        /// receiver names a standard module.
        method: struct { receiver: *Expr, name: []const u8, name_span: Span, args: []const *Expr, named: []const NamedArg = &.{}, pipeline_count: bool = false, indexed_call: bool = false, conversion: bool = false, conversion_target: ?*TypeExpr = null, removed_fs_command: bool = false },
        /// Postfix `?`.
        @"try": *Expr,
        /// `run.FORM WORDS`, or `run WORDS` in value position.
        run_capture: RunCapture,
        /// `run.stream --text WORDS`: the child's stdout lines.
        run_stream: Command,
        /// `spawn run WORDS` or `spawn PLAN`: a started child's handle.
        spawn: Spawn,
        wait: *Expr,
        index: struct { target: *Expr, index: *Expr, access: SelectorAccess = .direct },
        slice: struct { target: *Expr, start: ?*Expr, end: ?*Expr, access: SelectorAccess },
        record: []const RecordField,
        record_spread: []const RecordEntry,
        record_update: []const RecordEntry,
        map: []const MapEntry,
        field: struct { target: *Expr, name: []const u8, name_span: Span, access: SelectorAccess = .direct },
        /// `value is Type`
        path_conversion: *Expr,
        text_conversion: *Expr,
        is_type: struct { value: *Expr, ty: *TypeExpr, error_variant: ?[]const u8 = null, pattern_span: ?Span = null },
        schema_type: *TypeExpr,
        is_result: struct {
            value: *Expr,
            payload: union(enum) { ok: ?Span, err: ?Span, err_facet: Span },
            pattern: Span,
            literal: ?*Expr = null,
            nested_ok: ?bool = null,
            bare: bool = false,
        },
    };
};

pub const SelectorAccess = enum { direct, guarded };

pub const MapEntry = union(enum) {
    pair: struct { key: *Expr, value: *Expr, span: Span },
    field: RecordField,
    spread: struct { value: *Expr, span: Span },
};

pub const RecordField = struct {
    name: []const u8,
    path_tail: []const []const u8 = &.{},
    path_spans: []const Span = &.{},
    name_span: Span,
    value: *Expr,
    /// From the name through the value.
    span: Span,
};

pub const RecordEntry = union(enum) {
    field: RecordField,
    spread: struct { value: *Expr, span: Span },

    pub fn expression(self: RecordEntry) *Expr {
        return switch (self) {
            .field => |field| field.value,
            .spread => |spread| spread.value,
        };
    }
};

pub const ErrorBinding = struct { name: []const u8, span: Span };

pub const ResultValueArm = struct {
    pattern: enum { ok, err },
    span: Span,
    binding: ?ErrorBinding,
    value: *Expr,
};

pub const ResultConstructor = struct { side: enum { ok, err }, span: Span };

pub const GroupedTypedMatchPattern = struct {
    span: Span,
    binding: ?ErrorBinding,
    ty: *TypeExpr,
};

pub const ScalarMatchArm = struct {
    open_field: ?Span = null,
    arm_span: ?Span = null,
    constructor: ?ResultConstructor = null,
    pattern: ?*Expr,
    structural_pattern: ?StructuralPattern = null,
    alternatives: []const *Expr = &.{},
    wildcard: bool = false,
    binding: ?ErrorBinding = null,
    alias: ?ErrorBinding = null,
    facet: ?Span = null,
    type_pattern: ?*TypeExpr = null,
    /// A written group of typed captures or discards. The checker requires
    /// equal resolved scalar types; this is not general typed alternation.
    grouped_typed_patterns: []const GroupedTypedMatchPattern = &.{},
    error_fields: ?[]const BindingField = null,
    /// A written group of qualified simple error-field patterns. No subject
    /// inference or dynamic error admission follows from this syntax.
    grouped_error_fields: bool = false,
    /// The field pattern of each alternative; empty when all share `error_fields`.
    alternative_fields: []const []const BindingField = &.{},
    error_literals: []const ErrorFieldLiteral = &.{},
    guard: ?*Expr = null,
    value: *Expr,
};

pub const TextPattern = struct {
    span: Span,
    segments: []const []const u8,
    holes: []const Hole,
    alias: ?Span = null,

    pub const Hole = struct { name: Span, spec: ?Span, spec_site: ?Span };
};

pub const StructuralPattern = union(enum) {
    text: TextPattern,
    list: ListPattern,
    record: struct { span: Span, fields: []const ErrorFieldLiteral },
    alternation: struct { span: Span, patterns: []const StructuralPattern },

    pub fn spanValue(self: StructuralPattern) Span {
        return switch (self) {
            .text => |value| value.span,
            .list => |value| value.span,
            .record => |value| value.span,
            .alternation => |value| value.span,
        };
    }
};

pub const BindingField = struct {
    name: []const u8,
    span: Span,
    target: union(enum) {
        name: ?[]const u8,
        record: []const BindingField,
    },
};

pub const ForBinding = union(enum) {
    name: []const u8,
    record: []const BindingField,
};

pub const ForLoop = struct {
    binding: ForBinding,
    iterable: *Expr,
    body: *Block,
    pipeline: bool = false,
    comprehension: ?Comprehension = null,
    /// From its `for` to its source, for one in a comprehension.
    clause: ?Span = null,
    indexed: bool = false,

    pub const Head = struct { index: ?[]const u8 = null, item: ForBinding, source: *Expr };

    pub fn head(self: ForLoop, expand: bool) Head {
        if (!self.indexed or expand) return .{ .item = self.binding, .source = self.iterable };
        const fields = self.binding.record;
        return .{
            .index = fields[0].target.name orelse "_",
            .item = switch (fields[1].target) {
                .name => |name| .{ .name = name orelse "_" },
                .record => |nested| .{ .record = nested },
            },
            .source = self.iterable.kind.shape_pipeline.source,
        };
    }
};

pub const ErrorFieldLiteral = struct {
    name: []const u8,
    span: Span,
    value: *Expr,
};

pub const ErrorFieldPattern = struct {
    family: []const u8,
    variant: []const u8,
    fields: []const BindingField,
};

pub const Block = struct {
    span: Span,
    stmts: []const *Stmt,
    excess_parameter: ?Span = null,
    parameters: []const Span = &.{},
    comprehension: bool = false,
    excluded_effects: []const Effect = &.{},
    exclusion_head: ?Span = null,
    deferred_call: enum { none, implicit, propagated } = .none,
    fallback_handler: bool = false,
    atomic_replacement: bool = false,
    generated: bool = false,
    fallback_binding: ?struct { name: []const u8, span: Span, used: bool } = null,
};

pub const WordPart = union(enum) {
    text: []const u8,
    value: *Expr,
};

pub const Word = struct {
    span: Span,
    parts: []const WordPart,
    bare: BareWord,
    splice: bool = false,
};

/// How `print` must treat an unquoted word with no interpolation: an
/// identifier naming a binding, a hyphenated identifier, and a word with a
/// `.` are ambiguous, and every other word is text.
pub const BareWord = enum { other, ident, hyphenated, dotted };

pub const CommandKind = enum { print, eprint, run };

pub const Spawn = union(enum) {
    run: []const RunSegment,
    plan: *Expr,

    pub const RunSegment = struct {
        command: Command,
        span: Span,
        kind: enum { plain_or_status, other },
    };
};

pub const Command = struct {
    kind: CommandKind,
    try_operand: ?Span = null,
    words: []const Word,
    grouped: bool = false,
    flush: bool = false,
    /// `run --timeout=EXPR`: evaluated before the words.
    timeout: ?*Expr = null,
    /// `run --accept=EXPR`: the exit codes that complete the run.
    accept: ?*Expr = null,
    /// `run --cpumax=EXPR`: a positive CPU percentage.
    cpumax: ?*Expr = null,
    /// `run NAME=WORD ...`: environment entries for the child only.
    overlays: []const Overlay = &.{},
    redirects: []const Redirect = &.{},
    duplication: ?Duplication = null,
    /// `run.stream --bytes`: the stream yields stdout chunks as Bytes.
    stream_bytes: bool = false,
};

pub const Overlay = struct { name: []const u8, value: Word };

pub const Duplication = struct {
    span: Span,
    kind: enum { stdin_from_stdin, stdout_from_stderr, unsupported },

    /// The stream of the command that it replaces.
    pub fn stream(self: Duplication) ?Redirect.Stream {
        return switch (self.kind) {
            .stdin_from_stdin => .stdin,
            .stdout_from_stderr => .stdout,
            .unsupported => null,
        };
    }
};

pub const Redirect = struct {
    span: Span,
    stream: Stream,
    append: bool = false,
    target: Word,

    pub const Stream = enum { stdin, stdout, stderr };
};

/// What a value-position run produces.
pub const RunForm = enum { status, text, bytes, capture_text, capture_bytes };

pub const RunCapture = struct {
    form: RunForm,
    command: Command,
    tail: []const Command = &.{},
    captured: bool = false,
    pipeline_statement: bool = false,
};

pub const Param = struct {
    name: []const u8,
    span: Span,
    ty: ?*TypeExpr,
    default: ?*Expr = null,
    rest: bool = false,
};

/// A `test` is a declaration the test runner calls with its context; a
/// script never runs it.
pub const FuncKind = enum { pure, proc, stream, @"test" };

/// XSH's effects, in the order its diagnostics list them.
pub const Effect = enum {
    fs,
    net,
    process,
    env,
    time,
    @"error",
    io,
};

pub const Func = struct {
    kind: FuncKind,
    signal: ?@import("ir.zig").HookSignal = null,
    pre_cancel_ms: ?u64 = null,
    cli: bool = false,
    cli_path: []const []const u8 = &.{},
    cli_metadata: ?*Expr = null,
    name: []const u8,
    name_span: Span,
    params: []const Param,
    ret: ?*TypeExpr,
    exported: bool = false,
    /// The declared effect clause, `null` when there is none.
    effects: ?[]const Effect,
    body: *Block,
    span: Span,
};

pub const AssignOp = enum { set, add, sub, mul, div, rem };

pub const Else = union(enum) {
    block: *Block,
    @"if": *Stmt,
};

pub const ListPattern = struct {
    conditional: ?Span,
    elements: []const Element,
    rest: bool,
    tail: ?struct { name: Span, pattern: Span },
    alias: ?Span = null,
    span: Span,

    pub const Element = union(enum) {
        /// The values the element may have, one or more.
        literals: []const *Expr,
        binding: Span,
        result: struct { constructor: ResultConstructor, binding: ?Span },
        typed: struct { span: Span, ty: *TypeExpr, binding: ?Span },
        discard,
        list: ListPattern,
        record: RecordPattern,
    };

    pub const RecordPattern = struct {
        span: Span,
        alias: ?Span = null,
        fields: []const Field,

        pub const Field = struct {
            name: []const u8,
            span: Span,
            element: Element,
        };
    };
};

pub const IfPattern = union(enum) {
    list: ListPattern,
    error_variant: struct { name: []const u8, fields: []const BindingField, family: ?*Expr = null, span: ?Span = null },
    ok,
    err,
    present: Span,
    text: TextPattern,
};

pub const While = struct {
    cond: *Expr,
    body: *Block,
    has_break: bool,
    unconditional: bool = false,

    pub fn neverFallsThrough(self: While) bool {
        return literalBool(self.cond) == true and !self.has_break;
    }
};

pub const ContextScope = enum { env, cwd, tempdir };

pub const ResourceBinding = struct {
    name: []const u8,
    name_span: Span,
    value: *Expr,
};

pub const Stmt = struct {
    span: Span,
    kind: Kind,
    spelling: Spelling = .plain,
    command_head: ?Span = null,

    pub const Spelling = enum { plain, postfix_guard };

    pub const Kind = union(enum) {
        let: struct {
            mutable: bool,
            constant: bool,
            exported: bool = false,
            pipeline_input: bool = false,
            /// `null` for the discard pattern `_`.
            name: ?[]const u8,
            name_span: Span,
            fields: ?[]const BindingField = null,
            ty: ?*TypeExpr,
            value: *Expr,
        },
        assign: struct { name: []const u8, name_span: Span, target: ?*Expr = null, op: AssignOp, value: *Expr },
        env_assign: struct { name: []const u8, op: AssignOp, value: *Expr },
        expr: *Expr,
        command: Command,
        deferred: struct { body: *Block, on_error: bool },
        @"if": struct { cond: *Expr, then: *Block, otherwise: ?Else, comprehension_filter: ?Comprehension = null },
        if_let: struct {
            pattern: IfPattern,
            name: ?[]const u8,
            name_span: Span,
            fields: ?[]const BindingField = null,
            value: *Expr,
            then: *Block,
            otherwise: ?*Block,
            continuation: bool = false,
            list_match: bool = false,
            record_match: bool = false,
            pattern_test: bool = false,
            ty: ?*TypeExpr = null,
        },
        @"while": While,
        @"for": ForLoop,
        @"with": struct { bindings: []const ResourceBinding, body: *Block },
        env_scope: struct { overlay: ?*Expr, body: *Block, propagated: bool, kind: ContextScope = .env, name: []const u8 = "" },
        @"return": ?*Expr,
        @"fail": *Expr,
        yield: struct { value: *Expr, splice: bool },
        assert: struct { cond: *Expr, message: ?*Expr },
        exit: *Expr,
        guard: struct { cond: *Expr, otherwise: *Block },
        result_match: struct {
            value: *Expr,
            success_name: []const u8,
            success_pattern_span: ?Span,
            failure_pattern_span: Span,
            success_span: Span,
            success: *Stmt,
            error_pattern: ?ErrorFieldPattern,
            error_binding: ?ErrorBinding,
            failure: *Stmt,
            value_form: ?*Expr = null,
        },
        func: *Func,
        /// `use a.b` or `use a.b as alias`.
        use: struct { segments: []const []const u8, alias: []const u8, explicit_alias: bool },
        type_decl: struct { name: []const u8, name_span: Span, value: *TypeExpr, bounds: ?IntegerRange = null, parameters: []const []const u8 = &.{}, exported: bool = false, nominal: bool = false },
        @"break",
        break_value: *Expr,
        @"continue",
    };
};

pub const Program = struct {
    stmts: []const *Stmt,
    expr_count: u32,
    place_assignments: []const Span = &.{},
};
