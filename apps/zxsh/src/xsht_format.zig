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
        if (cursor != 0 and (previous_declaration or declaration) and !attached_blank) try output.writer.writeByte('\n');
        if (!try writeTrivia(&output.writer, trivia)) return null;
        if (cursor == 0 and std.mem.startsWith(u8, trivia, "##!") and std.mem.endsWith(u8, trivia, "\n\n")) {
            try output.writer.writeByte('\n');
        }
        previous_declaration = declaration;
        if (!try writeStmt(arena, &output.writer, source, statement, width, 0)) return null;
        const statement_end = if (statement.kind == .command)
            if (statement.kind.command.propagation) |marker| marker.end else statement.span.end
        else
            statement.span.end;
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
            if (!try writeExpr(arena, &flat.writer, source, binding.value, width, indent)) return false;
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
            } else try out.writeAll(flat.written());
        },
        .assert => |assertion| {
            if (assertion.message != null) return false;
            try out.writeAll("assert ");
            if (!try writeExpr(arena, out, source, assertion.cond, width, indent)) return false;
        },
        .expr => |expr| if (!try writeExpr(arena, out, source, expr, width, indent)) return false,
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
                for (body) |nested| {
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
            const end = if (command.propagation) |span| span.end else statement.span.end;
            if (containsComment(source.text[statement.span.start..end])) return false;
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
            if (command.propagation != null) try out.writeAll(" ?");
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
    try out.writeAll(raw);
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

fn writeExpr(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, expr: *const ast.Expr, width: usize, indent: usize) std.Io.Writer.Error!bool {
    switch (expr.kind) {
        .record => |fields| {
            if (containsComment(source.slice(expr.span))) return false;
            try out.writeByte('{');
            for (fields, 0..) |field, i| {
                if (i != 0) try out.writeAll(", ");
                try out.writeAll(source.slice(field.name_span));
                if (field.name_span.end == field.span.end) continue;
                if (field.path_tail.len != 0) return false;
                try out.writeAll(": ");
                if (!try writeExpr(arena, out, source, field.value, width, indent)) return false;
            }
            try out.writeByte('}');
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
        .call => |call| {
            if (call.named.len != 0 or containsComment(source.slice(expr.span))) return false;
            try out.print("{s}(", .{call.callee});
            if (!try writeItems(arena, out, source, call.args, width, indent)) return false;
            try out.writeByte(')');
        },
        .field => |field| {
            if (field.access != .direct) return false;
            if (!try writeExpr(arena, out, source, field.target, width, indent)) return false;
            try out.print(".{s}", .{field.name});
        },
        .method => |call| {
            if (call.named.len != 0 or containsComment(source.slice(expr.span))) return false;
            if (!try writeExpr(arena, out, source, call.receiver, width, indent)) return false;
            try out.print(".{s}(", .{call.name});
            if (!try writeItems(arena, out, source, call.args, width, indent)) return false;
            try out.writeByte(')');
        },
        .@"try" => |inner| {
            if (!try writeExpr(arena, out, source, inner, width, indent)) return false;
            try out.writeByte('?');
        },
        else => return false,
    }
    return true;
}

fn writeItems(arena: std.mem.Allocator, out: *std.Io.Writer, source: zxsh.Source, items: []const *ast.Expr, width: usize, indent: usize) std.Io.Writer.Error!bool {
    for (items, 0..) |item, index| {
        if (index != 0) try out.writeAll(", ");
        if (!try writeExpr(arena, out, source, item, width, indent)) return false;
    }
    return true;
}

fn containsComment(text: []const u8) bool {
    var lex = lexer.Lexer.init(text, 0, @intCast(text.len));
    while (true) {
        const start = lex.pos;
        const token = lex.next();
        if (std.mem.indexOfScalar(u8, text[start..token.span.start], '#') != null) return true;
        if (token.tag == .eof) return false;
    }
}
