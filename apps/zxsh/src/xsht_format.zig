const std = @import("std");
const ast = @import("ast.zig");
const lexer = @import("lexer.zig");
const zxsh = @import("zxsh.zig");

pub fn format(arena: std.mem.Allocator, source: zxsh.Source, width: usize) !?[]const u8 {
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    const program = try zxsh.parser.parseFile(arena, source, source.files[0], 0, &diagnostics);
    if (diagnostics.has()) return null;
    const text = source.text[0..source.files[0].end];
    var output: std.Io.Writer.Allocating = .init(arena);
    var cursor: usize = 0;
    var previous_declaration = false;
    for (program.stmts) |statement| {
        if (statement.span.start < cursor) return null;
        const declaration = statement.kind == .func or (statement.kind == .let and statement.kind.let.exported);
        const raw_trivia = text[cursor..statement.span.start];
        const leading = std.mem.trimStart(u8, raw_trivia, " \t\r\n");
        const trivia = if (cursor == 0 and std.mem.startsWith(u8, leading, "##!")) leading else raw_trivia;
        const attached_blank = std.mem.indexOfScalar(u8, trivia, '#') != null and std.mem.startsWith(u8, trivia, "\n");
        const statement_match = statement.kind == .expr and statement.kind.expr.kind == .scalar_match;
        if (cursor != 0 and (previous_declaration or declaration or statement_match or std.mem.startsWith(u8, trivia, "\n")) and !attached_blank) try output.writer.writeByte('\n');
        if (!try writeTrivia(&output.writer, trivia)) return null;
        if (cursor == 0 and std.mem.startsWith(u8, trivia, "##!") and std.mem.endsWith(u8, trivia, "\n\n")) {
            try output.writer.writeByte('\n');
        }
        previous_declaration = declaration or statement_match;
        if (!try writeStmt(arena, &output.writer, source, statement, width, 0)) return null;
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

fn writeStmt(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, statement: *const ast.Stmt, width: usize, indent: usize) std.Io.Writer.Error!bool {
    switch (statement.kind) {
        .let => |binding| {
            const name = binding.name orelse if (std.mem.eql(u8, source.slice(binding.name_span), "_")) "_" else return false;
            if (binding.fields != null or binding.pipeline_input) return false;
            const verb: []const u8 = if (binding.constant) "const" else if (binding.mutable) "var" else "let";
            if (binding.exported) try out.writeAll("export ");
            try out.print("{s} {s}", .{ verb, name });
            if (binding.ty) |ty| try out.print(": {s}", .{source.slice(ty.span)});
            try out.writeAll(" = ");
            var flat: std.Io.Writer.Allocating = .init(arena);
            const value = if (binding.value.kind == .paren and binding.value.kind.paren.kind == .is_result) binding.value.kind.paren else binding.value;
            if (!try writeExpr(arena, &flat.writer, source, value, width, indent)) return false;
            const prefix_len = indent + verb.len + 1 + name.len + 3 +
                (if (binding.exported) @as(usize, 7) else 0) +
                (if (binding.ty) |ty| source.slice(ty.span).len + 2 else 0);
            if (binding.value.kind == .list and prefix_len + flat.written().len > width) {
                try out.writeAll("[\n");
                for (binding.value.kind.list) |item| {
                    try out.splatByteAll(' ', indent + 2);
                    if (!try writeExpr(arena, out, source, item, width, indent + 2)) return false;
                    try out.writeAll(",\n");
                }
                try out.splatByteAll(' ', indent);
                try out.writeByte(']');
            } else if (binding.value.kind == .method and binding.value.kind.method.receiver.kind == .method and
                prefix_len + flat.written().len > width)
            {
                if (!try writeCallChain(arena, out, source, binding.value, width, indent)) return false;
            } else try out.writeAll(flat.written());
        },
        .assert => |assertion| {
            if (assertion.message != null) return false;
            try out.writeAll("assert ");
            if (!try writeExpr(arena, out, source, assertion.cond, width, indent)) return false;
        },
        .expr => |expr| if (!try writeExpr(arena, out, source, expr, width, indent)) return false,
        .if_let => |branch| {
            if (branch.continuation or branch.pattern != .ok or branch.name == null or branch.otherwise == null or
                branch.fields != null or branch.ty != null) return false;
            if (containsComment(source.text[statement.span.start..branch.then.span.start]) or
                containsComment(source.text[branch.then.span.end..branch.otherwise.?.span.start])) return false;
            try out.print("if let Ok({s}) = ", .{branch.name.?});
            if (!try writeExpr(arena, out, source, branch.value, width, indent)) return false;
            try out.writeByte(' ');
            if (!try writeBranch(arena, out, source, branch.then, width, indent)) return false;
            try out.writeAll(" else ");
            if (!try writeBranch(arena, out, source, branch.otherwise.?, width, indent)) return false;
        },
        .func => |function| {
            if (function.kind == .@"test" or function.cli or function.signal != null or containsComment(source.slice(function.span))) return false;
            if (function.exported) try out.writeAll("export ");
            const kind = @tagName(function.kind);
            try out.print("{s} {s}(", .{ kind, function.name });
            var parameters: std.Io.Writer.Allocating = .init(arena);
            for (function.params, 0..) |param, index| {
                if (index != 0) try parameters.writer.writeAll(", ");
                if (!try writeParameter(arena, &parameters.writer, source, param, width, indent)) return false;
            }
            const prefix_len = indent + (if (function.exported) @as(usize, 7) else 0) + kind.len + 1 + function.name.len + 1;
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
            if (function.effects) |effects| {
                try out.writeAll(" [");
                for (effects, 0..) |effect, index| {
                    if (index != 0) try out.writeAll(", ");
                    try out.writeAll(@tagName(effect));
                }
                try out.writeByte(']');
            }
            if (function.ret) |ret| try out.print(" -> {s}", .{source.slice(ret.span)});
            try out.writeAll(" {");
            const body = function.body.stmts;
            if (body.len == 1 and body[0].kind == .expr and std.mem.indexOfScalar(u8, source.slice(function.body.span), '\n') == null) {
                try out.writeByte(' ');
                if (!try writeExpr(arena, out, source, body[0].kind.expr, width, indent)) return false;
                try out.writeByte(' ');
            } else if (body.len != 0) {
                try out.writeByte('\n');
                for (body, 0..) |nested, index| {
                    if (index > 0 and body[index - 1].kind == .expr and
                        body[index - 1].kind.expr.kind == .scalar_match) try out.writeByte('\n');
                    try out.splatByteAll(' ', indent + 2);
                    if (!try writeStmt(arena, out, source, nested, width, indent + 2)) return false;
                    try out.writeByte('\n');
                }
                try out.splatByteAll(' ', indent);
            }
            try out.writeByte('}');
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
            if (command.flush or command.timeout != null or command.accept != null or command.cpumax != null or command.overlays.len != 0 or command.redirects.len != 0) return false;
            if (containsComment(source.slice(statement.span))) return false;
            if (statement.command_head) |head| {
                try out.writeAll(source.slice(head));
            } else try out.writeAll(@tagName(command.kind));
            if (command.grouped) try out.writeAll(" (\n");
            for (command.words) |word| {
                const raw = source.slice(word.span);
                if (std.mem.indexOfScalar(u8, raw, '\n') != null) return false;
                if (command.grouped) try out.splatByteAll(' ', indent + 2) else try out.writeByte(' ');
                if (!try writeCommandWord(arena, out, source, word, width, indent)) return false;
                if (command.grouped) try out.writeByte('\n');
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

fn writeParameter(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, param: ast.Param, width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (param.rest) try out.writeAll("...");
    try out.writeAll(param.name);
    if (param.ty) |ty| try out.print(": {s}", .{source.slice(ty.span)});
    if (param.default) |value| {
        try out.writeAll(" = ");
        return writeExpr(arena, out, source, value, width, indent);
    }
    return true;
}

fn writeCommandWord(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, word: ast.Word, width: usize, indent: usize) std.Io.Writer.Error!bool {
    const raw = source.slice(word.span);
    if (raw[0] == '(' and word.parts.len == 1 and word.parts[0] == .value) {
        const value = word.parts[0].value;
        switch (value.kind) {
            .method => {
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

fn writeTrivia(out: *std.Io.Writer, text: []const u8) !bool {
    var lines = std.mem.splitScalar(u8, text, '\n');
    var blank = false;
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (trimmed.len == 0) {
            blank = true;
            continue;
        }
        if (trimmed[0] != '#' or std.mem.endsWith(u8, trimmed, "fmt: skip")) return false;
        if (blank and line.ptr != text.ptr) try out.writeByte('\n');
        blank = false;
        try out.print("{s}\n", .{trimmed});
    }
    return true;
}

fn writeBranch(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, block: *const ast.Block, width: usize, indent: usize) std.Io.Writer.Error!bool {
    if (containsComment(source.slice(block.span))) return false;
    const multiline = block.stmts.len > 1 or std.mem.indexOfScalar(u8, source.slice(block.span), '\n') != null;
    try out.writeByte('{');
    for (block.stmts) |stmt| {
        if (multiline) {
            try out.writeByte('\n');
            try out.splatByteAll(' ', indent + 2);
        } else try out.writeByte(' ');
        if (!try writeStmt(arena, out, source, stmt, width, if (multiline) indent + 2 else indent)) return false;
    }
    if (multiline) {
        try out.writeByte('\n');
        try out.splatByteAll(' ', indent);
    } else if (block.stmts.len != 0) try out.writeByte(' ');
    try out.writeByte('}');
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

fn writeExpr(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, expr: *const ast.Expr, width: usize, indent: usize) std.Io.Writer.Error!bool {
    switch (expr.kind) {
        .record => |fields| if (!try writeRecord(arena, out, source, expr, fields, width, indent, false)) return false,
        .if_let_expr => |branch| if (!try writeStmt(arena, out, source, branch, width, indent)) return false,
        .scalar_match => |m| {
            if (m.pattern_condition or m.arms.len == 0) return false;
            const multiline = std.mem.indexOfScalar(u8, source.slice(expr.span), '\n') != null;
            try out.writeAll("match ");
            if (!try writeExpr(arena, out, source, m.subject, width, indent)) return false;
            try out.writeAll(" {");
            var cursor = m.subject.span.end;
            for (m.arms, 0..) |arm, i| {
                const span = arm.arm_span orelse return false;
                if (span.start < cursor or arm.guard != null or arm.structural_pattern != null or arm.type_pattern != null or arm.facet != null or
                    arm.error_fields != null or arm.error_literals.len != 0 or arm.alias != null or arm.alternatives.len != 0) return false;
                const gap = source.text[cursor..span.start];
                if (multiline) {
                    try out.writeByte('\n');
                    if (!try writeArmComments(out, gap, indent + 2)) return false;
                    try out.splatByteAll(' ', indent + 2);
                } else try out.writeAll(if (i == 0) " " else ", ");
                if (containsComment(source.text[span.start..arm.value.span.start])) return false;
                const head = if (arm.constructor) |constructor| source.slice(constructor.span) else if (arm.pattern) |pattern|
                    source.slice(pattern.span)
                else if (arm.wildcard) blk: {
                    const raw = source.slice(span);
                    break :blk if (std.mem.startsWith(u8, raw, "else")) "else" else "_";
                } else return false;
                try out.print("{s} => ", .{head});
                const arm_indent = if (multiline) indent + 2 else indent;
                if (arm.value.kind == .block) {
                    const block = arm.value.kind.block;
                    const explicit = std.mem.startsWith(u8, source.slice(block.span), "{");
                    if (!explicit or (block.stmts.len == 1 and block.stmts[0].kind == .assert and
                        !containsComment(source.slice(block.span))))
                    {
                        if (block.stmts.len != 1 or !try writeStmt(arena, out, source, block.stmts[0], width, arm_indent)) return false;
                    } else if (!try writeBranch(arena, out, source, block, width, arm_indent)) return false;
                } else {
                    if (!try writeExpr(arena, out, source, arm.value, width, arm_indent)) return false;
                    if (multiline) try out.writeByte(',');
                }
                cursor = span.end;
            }
            if (multiline) {
                try out.writeByte('\n');
                if (!try writeArmComments(out, source.text[cursor..expr.span.end], indent + 2)) return false;
                try out.splatByteAll(' ', indent);
            } else try out.writeByte(' ');
            try out.writeByte('}');
        },
        .is_result => |pattern| {
            if (containsComment(source.slice(expr.span))) return false;
            if (!try writeExpr(arena, out, source, pattern.value, width, indent)) return false;
            try out.print(" is {s}", .{source.slice(pattern.pattern)});
        },
        .result_match_values => |match| {
            const raw = source.slice(expr.span);
            if (containsComment(raw)) return false;
            const multiline = std.mem.indexOfScalar(u8, raw, '\n') != null;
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
        .retry_delays => |retry| {
            if (containsComment(source.slice(expr.span))) return false;
            try out.writeAll("retry ");
            if (!try writeExpr(arena, out, source, retry.delays, width, indent)) return false;
            if (retry.selector) |selector| {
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
        .paren => |inner| {
            try out.writeByte('(');
            if (!try writeExpr(arena, out, source, inner, width, indent)) return false;
            try out.writeByte(')');
        },
        .string, .path, .bytes, .regex, .int, .uint, .float, .duration, .boolean, .null, .name => {
            const text = source.slice(expr.span);
            if (std.mem.indexOfScalar(u8, text, '\n') != null) return false;
            try out.writeAll(text);
        },
        .list => |items| {
            if (containsComment(source.slice(expr.span))) return false;
            try out.writeByte('[');
            if (!try writeItems(arena, out, source, items, width, indent)) return false;
            try out.writeByte(']');
        },
        .binary => |binary| {
            if (!try writeExpr(arena, out, source, binary.lhs, width, indent)) return false;
            try out.print(" {s} ", .{binary.op.text()});
            if (!try writeExpr(arena, out, source, binary.rhs, width, indent)) return false;
        },
        .unary => |unary| {
            try out.writeAll(if (unary.op == .neg) "-" else "!");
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
            const expanded = call.args.len > 1 and for (call.args) |argument| {
                if (argument.kind == .record and std.mem.indexOfScalar(u8, source.slice(argument.span), '\n') != null) break true;
            } else false;
            if (!try writeArguments(arena, out, source, call.args, width, indent, expanded, expanded)) return false;
        },
        .field => |field| {
            if (field.access != .direct) return false;
            if (!try writeExpr(arena, out, source, field.target, width, indent)) return false;
            try out.print(".{s}", .{field.name});
        },
        .index => |index| {
            if (index.access != .direct) return false;
            if (!try writeExpr(arena, out, source, index.target, width, indent)) return false;
            try out.writeByte('[');
            if (!try writeExpr(arena, out, source, index.index, width, indent)) return false;
            try out.writeByte(']');
        },
        .method => |call| {
            if (call.named.len != 0 or containsComment(source.slice(expr.span))) return false;
            if (!try writeExpr(arena, out, source, call.receiver, width, indent)) return false;
            try out.print(".{s}(", .{call.name});
            if (!try writeItems(arena, out, source, call.args, width, indent)) return false;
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
            try out.writeByte('?');
        },
        .path_conversion, .text_conversion => |operand| {
            if (containsComment(source.slice(expr.span))) return false;
            if (!try writeExpr(arena, out, source, operand, width, indent)) return false;
            try out.writeAll(if (expr.kind == .path_conversion) " as Path" else " as Str");
        },
        else => return false,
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

fn writeRecord(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, expr: *const ast.Expr, fields: []const ast.RecordField, width: usize, indent: usize, expanded: bool) std.Io.Writer.Error!bool {
    if (containsComment(source.slice(expr.span))) return false;
    try out.writeByte('{');
    if (expanded) try out.writeByte('\n');
    for (fields, 0..) |field, i| {
        if (expanded) try out.splatByteAll(' ', indent + 2) else if (i != 0) try out.writeAll(", ");
        try out.writeAll(source.slice(field.name_span));
        if (field.name_span.end != field.span.end) {
            if (field.path_tail.len != 0) return false;
            try out.writeAll(": ");
            if (!try writeExpr(arena, out, source, field.value, width, indent)) return false;
        }
        if (expanded) try out.writeAll(",\n");
    }
    if (expanded) try out.splatByteAll(' ', indent);
    try out.writeByte('}');
    return true;
}

fn writeArguments(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, args: []const *ast.Expr, width: usize, indent: usize, expanded: bool, expand_records: bool) std.Io.Writer.Error!bool {
    if (!expanded) {
        if (!try writeItems(arena, out, source, args, width, indent)) return false;
    } else {
        try out.writeByte('\n');
        for (args) |arg| {
            try out.splatByteAll(' ', indent + 2);
            if (expand_records and arg.kind == .record and std.mem.indexOfScalar(u8, source.slice(arg.span), '\n') != null) {
                if (!try writeRecord(arena, out, source, arg, arg.kind.record, width, indent + 2, true)) return false;
            } else if (!try writeExpr(arena, out, source, arg, width, indent + 2)) return false;
            try out.writeAll(",\n");
        }
        try out.splatByteAll(' ', indent);
    }
    try out.writeByte(')');
    return true;
}

fn writeCallChain(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, expr: *const ast.Expr, width: usize, indent: usize) std.Io.Writer.Error!bool {
    const call = expr.kind.method;
    if (call.named.len != 0 or containsComment(source.slice(expr.span))) return false;
    const continuation = call.receiver.kind == .method;
    if (continuation) {
        if (!try writeCallChain(arena, out, source, call.receiver, width, indent)) return false;
        try out.writeByte('\n');
        try out.splatByteAll(' ', indent + 2);
    } else {
        if (!try writeExpr(arena, out, source, call.receiver, width, indent)) return false;
    }
    try out.print(".{s}(", .{call.name});
    return writeArguments(arena, out, source, call.args, width, indent, !continuation and call.args.len != 0, false);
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
