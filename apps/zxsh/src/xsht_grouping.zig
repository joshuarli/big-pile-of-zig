//! Where `xsht fmt` must write an expression in parentheses: only where the
//! text without them would be read as something else, or breaks a grouping
//! rule of the language. This follows the grouping rules of XSH.

const std = @import("std");
const syntax = @import("xsht_syntax.zig");

const BinaryOp = syntax.BinaryOp;
const Expr = syntax.Expr;

/// The binding power of a postfix form and of a primary: tighter than every
/// operator.
const postfix_power = syntax.prefix_operand_precedence;
const primary_power = syntax.prefix_operand_precedence + 1;

/// The token that follows an expression where it is written.
pub const Follow = struct {
    token: FollowToken,
    /// No space stands before the token.
    adjacent: bool = false,

    pub const FollowToken = enum {
        /// A newline, `;`, `}`, comment, or the end of the file.
        end,
        rparen,
        /// `]`, `,`, `=>`, or another delimiter that does not end a command.
        close,
        colon,
        /// `{` opening a block.
        brace,
        /// `and`, `or`, `in`, `not`, or `is`.
        word_operator,
        word,
        /// A symbolic binary operator.
        operator,
        pipe_gt,
        question,
        /// `?[`
        question_bracket,
        /// A `?.` chain, and one that ends in a call or index.
        question_dot,
        question_dot_call,
        dot,
        /// `.require(`
        require,
        dot_dot,
        bracket,
        paren,
    };

    fn touching(token: FollowToken) Follow {
        return .{ .token = token, .adjacent = true };
    }

    /// Whether the token extends the expression before it.
    fn isSuffix(self: Follow) bool {
        return self.adjacent and self.is(&.{ .dot, .require, .dot_dot, .bracket, .paren, .question, .question_bracket, .question_dot, .question_dot_call });
    }

    fn is(self: Follow, tokens: []const FollowToken) bool {
        return std.mem.indexOfScalar(FollowToken, tokens, self.token) != null;
    }
};

/// Where the text of an expression begins a statement or arm body, whose first
/// tokens decide what is read there.
pub const Lead = union(enum) {
    /// `after_expression`: the statement before ends in an expression that a
    /// line starting with `.name` would continue.
    statement: struct { after_expression: bool },
    /// The unbraced statement of a `match` arm, where `{` opens the arm's block.
    arm_statement,
    arm_body,
    /// A value where a leading `run` is a command and no expression.
    initializer,
};

/// What holds an expression.
pub const Slot = union(enum) {
    /// Delimited, or at statement level.
    open,
    left: BinaryOp,
    right: BinaryOp,
    pattern_test_value,
    conversion_value,
    prefix,
    /// The receiver of a suffix; `dotted` for `.name`.
    postfix: struct { dotted: bool },
    @"try",
    /// The target of `spawn` or `wait`, or the receiver of a suffix in it.
    command_target: struct { spawn: bool, receiver: bool },
    pipeline_input: struct { structured: bool },
};

pub const Context = struct {
    slot: Slot = .open,
    follow: Follow,
    lead: ?Lead = null,
    /// For the base of a `.name` chain, what follows the whole chain.
    chain_follow: Follow,
    /// The precedence at which the first token of the expression is read.
    level: u8 = 0,

    pub fn open(token: Follow.FollowToken) Context {
        return of(.{ .token = token });
    }

    fn of(follow: Follow) Context {
        return .{ .follow = follow, .chain_follow = follow };
    }

    pub fn leading(lead: Lead, token: Follow.FollowToken) Context {
        var context = open(token);
        context.lead = lead;
        return context;
    }

    /// The context where the text goes on after the expression and `slot`
    /// holds it, with the same start.
    fn before(self: Context, slot: Slot, follow: Follow) Context {
        var context = self;
        context.slot = slot;
        context.follow = follow;
        context.chain_follow = follow;
        return context;
    }

    /// The context where the expression ends what `self` holds.
    fn ending(self: Context, slot: Slot, level: u8) Context {
        return .{ .slot = slot, .follow = self.follow, .chain_follow = self.follow, .level = level };
    }

    fn receiver(self: Context, dotted: bool) Slot {
        return if (self.slot == .command_target) .{ .command_target = .{ .spawn = false, .receiver = true } } else .{ .postfix = .{ .dotted = dotted } };
    }
};

/// Whether `expr` is an ordering (true) or an equality, membership or pattern
/// test (false). The two never mix without parentheses.
fn comparisonFamily(expr: *const Expr) ?bool {
    return switch (expr.kind) {
        .pattern_test => false,
        .binary => |binary| if (binary.op.isComparison()) binary.op.isOrdering() else null,
        else => null,
    };
}

fn comparisonMixes(op: BinaryOp, expr: *const Expr) bool {
    const family = comparisonFamily(expr) orelse return false;
    return op.isComparison() and family != op.isOrdering();
}

/// Whether `expr` as an operand of `parent` mixes `and`, `or` and `??`.
pub fn mixesLogical(parent: BinaryOp, expr: *const Expr) bool {
    return expr.kind == .binary and parent.isLogical() and expr.kind.binary.op.isLogical() and expr.kind.binary.op != parent;
}

fn bindingPower(expr: *const Expr) u8 {
    return switch (expr.kind) {
        .pipeline, .structured, .value_pipeline_call, .pattern_condition => 0,
        .binary => |binary| binary.op.precedence(),
        .pattern_test => syntax.pattern_test_precedence,
        .convert => syntax.conversion_precedence,
        .unary, .spawn_command, .wait => syntax.prefix_precedence,
        .call, .field, .null_safe_field, .index, .slice, .@"try", .codec_schema, .json_schema, .require => postfix_power,
        else => primary_power,
    };
}

/// How the last stage of a pipeline ends where it is written.
const LastStage = union(enum) {
    /// A stage that would still take a block or an expression.
    awaiting,
    expression,
    /// `bare_name`: the stage is written as its name alone.
    complete: struct { bare_name: bool },
};

fn lastStage(expr: *const Expr) LastStage {
    const stages = switch (expr.kind) {
        .pipeline => |pipeline| pipeline.stages,
        .structured => |pipeline| pipeline.stages,
        else => return .expression,
    };
    const last = stages[stages.len - 1];
    if (last.kind == .expr) return .expression;
    const stage = last.kind.stream;
    if (inlineStageExpr(stage) != null) return .expression;
    if (stage.block == null and (stage.info.block or stage.info.inlined)) return .awaiting;
    return .{ .complete = .{ .bare_name = stage.args.len == 0 and !(stage.block == null and stage.info.parens_when_empty) } };
}

/// The one expression of a stage block that is written after the stage name
/// without braces.
pub fn inlineStageExpr(stage: syntax.StreamStage) ?*Expr {
    if (!stage.info.inlined) return null;
    const block = stage.block orelse return null;
    if (block.statements.len != 1 or block.params.len != 0) return null;
    const statement = block.statements[0];
    return if (statement.kind == .expr and readsInline(statement.kind.expr)) statement.kind.expr else null;
}

/// Whether the expression reads the same after a stage name as inside braces.
fn readsInline(expr: *const Expr) bool {
    var current = expr;
    while (true) current = switch (current.kind) {
        .record, .map_comp, .value_block, .pipeline, .structured, .value_pipeline_call => return false,
        .binary => |binary| binary.left,
        .field => |field| field.base,
        .null_safe_field => |field| field.base,
        .index => |index| index.base,
        .slice => |slice| slice.base,
        .call => |call| call.callee,
        .@"try" => |inner| inner,
        else => return true,
    };
}

fn isCommandTargetForm(expr: *const Expr) bool {
    return expr.kind == .spawn_command or expr.kind == .wait;
}

fn commandRun(expr: *const Expr) ?*const syntax.Run {
    return switch (expr.kind) {
        .run => |run| run,
        .spawn_run => |run| run,
        else => null,
    };
}

fn lastWord(run: *const syntax.Run) syntax.Word {
    const segment = run.segments[run.segments.len - 1];
    if (segment.tail.len == 0) return segment.target;
    return switch (segment.tail[segment.tail.len - 1]) {
        .word => |word| word,
        .redirection => |redirection| redirection.target,
    };
}

/// Whether the last word of `run` takes in the `?.` chain after it: a typed
/// one always does, and a string or a name when the chain ends in a call or
/// index.
fn runTakesNullSafeChain(run: *const syntax.Run, follow: Follow) bool {
    if (!follow.is(&.{ .question_dot, .question_dot_call })) return false;
    const word = lastWord(run);
    if (word.kind == .typed) return true;
    if (word.kind != .parts or follow.token != .question_dot_call or word.kind.parts.len != 1) return false;
    return switch (word.kind.parts[0]) {
        .quoted => true,
        .bare => |text| isNamePath(text),
        else => false,
    };
}

fn isNamePath(text: []const u8) bool {
    var lexer: syntax.Lexer = .{ .source = text };
    var position: usize = 0;
    while (lexer.next() catch return false) |token| : (position += 1) {
        const expected = if (position % 2 == 1) token.tag == .dot else token.tag == .ident or (token.tag == .keyword and position != 0);
        if (!expected) return false;
    }
    return position % 2 == 1;
}

/// What follows the receiver of a `?.` chain that is written where `context`
/// holds its first link.
fn nullSafeFollow(context: Context) Follow {
    const call = endsChain(context.follow) or
        (context.follow.adjacent and context.follow.token == .dot and endsChain(context.chain_follow));
    return .touching(if (call) .question_dot_call else .question_dot);
}

fn endsChain(follow: Follow) bool {
    return follow.adjacent and follow.is(&.{ .paren, .bracket, .question_bracket, .question_dot_call, .require });
}

/// Whether `expr` is written `()`.
pub fn isUnitLiteral(source: []const u8, expr: *const Expr) bool {
    return expr.kind == .value_block and std.mem.eql(u8, expr.kind.value_block.span.slice(source), "()");
}

/// Whether `expr` must be in parentheses where `context` holds it.
pub fn needsParens(source: []const u8, expr: *const Expr, context: Context) bool {
    if (isUnitLiteral(source, expr)) return false;
    // A pipeline whose last stage is complete goes on like a primary.
    const pipeline = expr.kind == .pipeline or expr.kind == .structured;
    const closed_pipeline = pipeline and lastStage(expr) == .complete;
    const power = if (closed_pipeline) primary_power else bindingPower(expr);
    if (slotNeeds(expr, context, power) or followNeeds(expr, context.follow)) return true;
    if (expr.kind == .pattern_test and context.level > syntax.pattern_test_precedence) return true;
    if (expr.kind == .convert and context.level > syntax.conversion_precedence) return true;
    if (closed_pipeline and context.level > 0) return true;
    if (heldAmbiguously(context.slot, expr)) return true;
    return if (context.lead) |lead| leadNeeds(expr, lead, context) else false;
}

fn slotNeeds(expr: *const Expr, context: Context, power: u8) bool {
    return switch (context.slot) {
        .open => false,
        .left => |op| comparisonMixes(op, expr) or mixesLogical(op, expr) or
            (expr.kind != .pattern_test and
                (power < op.precedence() or
                    (power == op.precedence() and expr.kind == .binary and expr.kind.binary.op == .fallback) or
                    (op.isOrdering() and comparisonFamily(expr) == true))),
        .right => |op| power < op.rightPrecedence() or comparisonMixes(op, expr) or mixesLogical(op, expr),
        .pattern_test_value => power < syntax.pattern_test_precedence or comparisonFamily(expr) == true or expr.kind == .pattern_test,
        .conversion_value => power < syntax.conversion_precedence,
        .prefix => power < syntax.prefix_precedence,
        // A `spawn` or `wait` target stops before `?`, `?.`, and `?[`.
        .postfix, .@"try" => (power < postfix_power and
            !(isCommandTargetForm(expr) and context.follow.is(&.{ .question, .question_bracket, .question_dot, .question_dot_call }))) or
            // A typed last argument takes the `?` as its own.
            (context.slot == .@"try" and commandRun(expr) != null and lastWord(commandRun(expr).?).kind == .typed),
        .command_target => |target| power < @as(u8, if (target.receiver) postfix_power else syntax.prefix_precedence) or
            switch (expr.kind) {
                .@"try", .null_safe_field, .codec_schema, .json_schema, .require => true,
                .index => |index| index.guarded,
                .slice => |slice| slice.guarded,
                .run => target.spawn,
                else => false,
            },
        // A following stage would join the stages of the pipeline.
        .pipeline_input => |input| switch (expr.kind) {
            .pipeline, .pattern_condition => true,
            .structured => input.structured,
            else => false,
        },
    };
}

fn followNeeds(expr: *const Expr, follow: Follow) bool {
    return switch (expr.kind) {
        // `x?.`, `x?[`, `x??`, and `x?..` read as one.
        .@"try" => follow.adjacent and follow.is(&.{ .dot, .bracket, .question, .question_bracket, .question_dot, .question_dot_call, .dot_dot }),
        // Commands take words up to one of these.
        .run, .spawn_run => !follow.is(&.{ .end, .question, .question_dot, .question_dot_call, .brace, .pipe_gt }) or
            runTakesNullSafeChain(commandRun(expr).?, follow),
        // The type takes in what stands after it.
        .pattern_test => follow.isSuffix() and follow.token != .dot_dot,
        .convert => follow.isSuffix(),
        // `. in x` reads as the field `.in`.
        .item => follow.is(&.{ .word, .word_operator }) or (follow.adjacent and follow.is(&.{ .dot, .require, .dot_dot })),
        .pipeline, .structured, .value_pipeline_call => switch (lastStage(expr)) {
            .awaiting => !follow.is(&.{ .end, .pipe_gt, .rparen, .close }),
            .expression => follow.isSuffix() or follow.is(&.{ .operator, .word_operator }),
            .complete => |complete| complete.bare_name and follow.adjacent and follow.is(&.{ .dot, .require, .paren }),
        },
        else => false,
    };
}

/// Whether a reader could not see how far `expr` goes where `slot` holds it.
fn heldAmbiguously(slot: Slot, expr: *const Expr) bool {
    return switch (expr.kind) {
        .@"if", .match => slot != .open,
        .pipeline, .structured, .value_pipeline_call => switch (slot) {
            .left, .right, .prefix, .pattern_test_value, .conversion_value => true,
            else => false,
        },
        else => false,
    };
}

fn leadNeeds(expr: *const Expr, lead: Lead, context: Context) bool {
    const statement = lead == .statement or lead == .arm_statement;
    return switch (expr.kind) {
        .value_block => lead == .arm_statement,
        // An arm statement that starts with `{` is the arm's block unless its
        // first entry is a written field.
        .record => |fields| if (lead == .arm_statement)
            fields.len == 0 or fields[0].kind == .shorthand
        else
            lead != .initializer and fields.len != 0 and fields[0].kind == .shorthand and !readsAsShorthand(fields[0].kind.shorthand),
        // A scope at the start of a statement has no value.
        .@"if", .match, .loop => statement,
        .context_scope => |scope| statement and scope.value_body,
        .tempdir_scope => |scope| statement and scope.value_body,
        .resource_scope => |scope| statement and scope.value_body,
        .run => |run| !run.captured and lead != .arm_body and context.slot != .pipeline_input,
        .field => |field| field.base.kind == .item and lead == .statement and lead.statement.after_expression,
        // A name alone is a command, and so is `name.name` before a word.
        .ident => statement and if (context.slot == .postfix and context.slot.postfix.dotted)
            context.chain_follow.is(&.{ .word, .brace })
        else
            context.follow.token == .end,
        else => false,
    };
}

fn readsAsShorthand(name: []const u8) bool {
    if (std.mem.indexOfScalar(u8, name, '-') != null) return false;
    return switch (syntax.keywordNamed(name) orelse return true) {
        .true, .false, .null, .@"return", .@"break", .@"continue" => false,
        else => true,
    };
}

/// The context of `child` where `parent` is written in `context`.
pub fn childContext(parent: *const Expr, context: Context, child: *const Expr) Context {
    switch (parent.kind) {
        .binary => |binary| {
            if (binary.left != child) return context.ending(.{ .right = binary.op }, binary.op.rightPrecedence());
            const word = switch (binary.op) {
                .@"and", .@"or", .in, .not_in => true,
                else => false,
            };
            return context.before(.{ .left = binary.op }, .{ .token = if (word) .word_operator else .operator });
        },
        .pattern_test => return context.before(.pattern_test_value, .{ .token = .word_operator }),
        .convert => return context.before(.conversion_value, .{ .token = .word_operator }),
        .unary => return context.ending(.prefix, syntax.prefix_operand_precedence),
        .spawn_command => return context.ending(.{ .command_target = .{ .spawn = true, .receiver = false } }, syntax.prefix_operand_precedence),
        .wait => return context.ending(.{ .command_target = .{ .spawn = false, .receiver = false } }, syntax.prefix_operand_precedence),
        .field => {
            var base = context.before(context.receiver(true), .touching(.dot));
            base.chain_follow = if (context.slot == .postfix and context.slot.postfix.dotted) context.chain_follow else context.follow;
            return base;
        },
        .require => return context.before(.{ .postfix = .{ .dotted = false } }, .touching(.require)),
        .null_safe_field => return context.before(.{ .postfix = .{ .dotted = false } }, nullSafeFollow(context)),
        .index => |index| if (index.base == child) return context.before(context.receiver(false), .touching(if (index.guarded) .question_bracket else .bracket)),
        .slice => |slice| {
            if (slice.base == child) return context.before(context.receiver(false), .touching(if (slice.guarded) .question_bracket else .bracket));
            if (slice.start == child) return .of(.touching(.dot_dot));
        },
        .call => |call| if (call.callee == child) return context.before(context.receiver(false), .touching(.paren)),
        // `x?.require(` goes on as a `?.` chain.
        .@"try" => return context.before(.@"try", .touching(if (context.follow.adjacent and context.follow.token == .require) .question_dot_call else .question)),
        .pipeline => |pipeline| if (pipeline.input == child) return context.before(.{ .pipeline_input = .{ .structured = false } }, .{ .token = .pipe_gt }),
        .structured => |pipeline| if (pipeline.input == child) return context.before(.{ .pipeline_input = .{ .structured = true } }, .{ .token = .pipe_gt }),
        .value_pipeline_call => |pipeline| return if (pipeline.input == child)
            context.before(.{ .pipeline_input = .{ .structured = false } }, .{ .token = .pipe_gt })
        else
            context.ending(.open, 0),
        .@"if" => |branch| for (branch.branches) |one| if (one.condition == child) return .open(.brace),
        .match => |match| {
            if (match.value == child) return .open(.brace);
            for (match.arms) |arm| if (arm.value == child) return .leading(.arm_body, .close);
        },
        .error_context, .pattern_condition, .tempdir_scope => return .open(.brace),
        // A value before a comma ends there; the last one ends at the body.
        .resource_scope => |scope| if (scope.bindings[scope.bindings.len - 1].value == child) return .open(.brace),
        .list_comp => |comp| if (comp.expr == child) return .open(.word),
        .map_comp => |comp| if (comp.value == child) return .open(.word),
        .fmt_string, .path_fmt_string => |parts| {
            for (parts) |part| if (part == .expr and part.expr.expr == child and part.expr.spec != null) return .of(.touching(.colon));
            return .open(.end);
        },
        else => {},
    }
    return .open(.close);
}

/// Whether a line starting with `.name` would continue the statement.
pub fn mayContinue(statement: *const syntax.Stmt) bool {
    return switch (statement.kind) {
        .binding, .assign, .expr, .yield, .yield_delegate, .exit, .@"defer", .assert, .guarded, .fail, .@"export" => true,
        .@"return" => |value| value != null,
        .@"break" => |value| value != null,
        else => false,
    };
}
