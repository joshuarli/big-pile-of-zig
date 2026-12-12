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
    for (program.stmts) |statement| {
        if (statement.span.start < cursor) return null;
        if (!try writeTrivia(&output.writer, text[cursor..statement.span.start])) return null;
        switch (statement.kind) {
            .let => |binding| {
                const name = binding.name orelse return null;
                if (binding.fields != null or binding.pipeline_input) return null;
                const verb: []const u8 = if (binding.constant) "const" else if (binding.mutable) "var" else "let";
                if (binding.exported) try output.writer.writeAll("export ");
                try output.writer.print("{s} {s}", .{ verb, name });
                if (binding.ty) |ty| try output.writer.print(": {s}", .{source.slice(ty.span)});
                try output.writer.writeAll(" = ");
                var flat: std.Io.Writer.Allocating = .init(arena);
                if (!try writeExpr(&flat.writer, source, binding.value)) return null;
                const line_start = if (std.mem.lastIndexOfScalar(u8, output.written(), '\n')) |last| last + 1 else 0;
                const current_line = output.written()[line_start..];
                if (binding.value.kind == .list and current_line.len + flat.written().len > width) {
                    try output.writer.writeAll("[\n");
                    for (binding.value.kind.list) |item| {
                        try output.writer.writeAll("  ");
                        if (!try writeExpr(&output.writer, source, item)) return null;
                        try output.writer.writeAll(",\n");
                    }
                    try output.writer.writeByte(']');
                } else try output.writer.writeAll(flat.written());
            },
            .assert => |assertion| {
                if (assertion.message != null) return null;
                try output.writer.writeAll("assert ");
                if (!try writeExpr(&output.writer, source, assertion.cond)) return null;
            },
            else => return null,
        }
        const line_end = std.mem.indexOfScalarPos(u8, text, statement.span.end, '\n') orelse text.len;
        const trailing = std.mem.trim(u8, text[statement.span.end..line_end], " \t\r");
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

fn writeExpr(out: *std.Io.Writer, source: zxsh.Source, expr: *const ast.Expr) std.Io.Writer.Error!bool {
    switch (expr.kind) {
        .string, .path, .bytes, .regex, .int, .uint, .float, .duration, .boolean, .null, .name => {
            const text = source.slice(expr.span);
            if (std.mem.indexOfScalar(u8, text, '\n') != null) return false;
            try out.writeAll(text);
        },
        .list => |items| {
            if (containsComment(source.slice(expr.span))) return false;
            try out.writeByte('[');
            if (!try writeItems(out, source, items)) return false;
            try out.writeByte(']');
        },
        .binary => |binary| {
            if (!try writeExpr(out, source, binary.lhs)) return false;
            try out.print(" {s} ", .{binary.op.text()});
            if (!try writeExpr(out, source, binary.rhs)) return false;
        },
        .call => |call| {
            if (call.named.len != 0 or containsComment(source.slice(expr.span))) return false;
            try out.print("{s}(", .{call.callee});
            if (!try writeItems(out, source, call.args)) return false;
            try out.writeByte(')');
        },
        .method => |call| {
            if (call.named.len != 0 or containsComment(source.slice(expr.span))) return false;
            if (!try writeExpr(out, source, call.receiver)) return false;
            try out.print(".{s}(", .{call.name});
            if (!try writeItems(out, source, call.args)) return false;
            try out.writeByte(')');
        },
        .@"try" => |inner| {
            if (!try writeExpr(out, source, inner)) return false;
            try out.writeByte('?');
        },
        else => return false,
    }
    return true;
}

fn writeItems(out: *std.Io.Writer, source: zxsh.Source, items: []const *ast.Expr) std.Io.Writer.Error!bool {
    for (items, 0..) |item, index| {
        if (index != 0) try out.writeAll(", ");
        if (!try writeExpr(out, source, item)) return false;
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
