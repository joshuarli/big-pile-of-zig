const std = @import("std");
const ast = @import("ast.zig");
const diag = @import("diag.zig");
const parser = @import("parser.zig");
const Source = @import("source.zig").Source;
const default_line_width = 120;

pub fn isCanonical(arena: std.mem.Allocator, source: Source) error{OutOfMemory}!bool {
    for (source.text) |byte| {
        if (byte != '\n' and (byte < ' ' or byte > '~')) return false;
    }
    var lines = std.mem.splitScalar(u8, source.text, '\n');
    while (lines.next()) |line| if (line.len > default_line_width or std.mem.endsWith(u8, line, " ")) return false;

    var findings: diag.List = .{ .arena = arena };
    const program = try parser.parse(arena, source, &findings);
    if (findings.has() or program.stmts.len == 0 or program.stmts.len > 2) return false;
    const decl = program.stmts[0];
    if (decl.kind != .func or decl.span.start != 0) return false;
    const proc = decl.kind.func;
    const ret = proc.ret orelse return false;
    if (proc.kind != .proc or proc.params.len != 0 or proc.effects != null or proc.exported or !identifier(ret.name)) return false;
    const layout: Layout = .{ .source = source, .arena = arena };
    if (!try layout.lineIs(0, "proc {s}() -> {s} {{", .{ proc.name, ret.name })) return false;
    if (!try layout.blockIsCanonical(proc.body, 0, "")) return false;
    const closing = source.lineIndex(proc.body.span.end - 1);
    if (program.stmts.len == 1) return std.mem.eql(u8, source.text[proc.body.span.end..], "\n");
    const statement = program.stmts[1];
    if (statement.kind != .command or source.lineIndex(statement.span.start) != closing + 2 or
        source.lineText(closing + 1).len != 0) return false;
    return try layout.statementIsCanonical(statement, 0, "") and std.mem.eql(u8, source.text[statement.span.end..], "\n");
}

const Layout = struct {
    source: Source,
    arena: std.mem.Allocator,

    fn lineIs(self: Layout, line: usize, comptime pattern: []const u8, args: anytype) error{OutOfMemory}!bool {
        const expected = try std.fmt.allocPrint(self.arena, pattern, args);
        return std.mem.eql(u8, expected, self.source.lineText(line));
    }

    fn blockIsCanonical(self: Layout, block: *const ast.Block, depth: u8, indent: []const u8) error{OutOfMemory}!bool {
        const closing = self.source.lineIndex(block.span.end - 1);
        var next_line = self.source.lineIndex(block.span.start) + 1;
        if (next_line > closing or !try self.lineIs(closing, "{s}}}", .{indent})) return false;
        const inner = if (depth == 0) "  " else "    ";
        for (block.stmts) |statement| {
            const line = self.source.lineIndex(statement.span.start);
            if (!self.commentsAreCanonical(next_line, line, inner)) return false;
            if (!try self.statementIsCanonical(statement, depth + 1, inner)) return false;
            next_line = self.source.lineIndex(statement.span.end - 1) + 1;
        }
        return self.commentsAreCanonical(next_line, closing, inner);
    }

    fn commentsAreCanonical(self: Layout, start: usize, end: usize, indent: []const u8) bool {
        if (start > end) return false;
        for (start..end) |line| {
            const text = self.source.lineText(line);
            if (!std.mem.startsWith(u8, text, indent) or !std.mem.startsWith(u8, text[indent.len..], "#")) return false;
            if (std.mem.eql(u8, std.mem.trimStart(u8, text[indent.len + 1 ..], " "), "fmt: skip")) return false;
        }
        return true;
    }

    fn statementIsCanonical(self: Layout, statement: *const ast.Stmt, depth: u8, indent: []const u8) error{OutOfMemory}!bool {
        const line = self.source.lineIndex(statement.span.start);
        switch (statement.kind) {
            .if_let => |guard| {
                if (depth != 1 or !guard.continuation or guard.pattern != .present) return false;
                const name = guard.name orelse return false;
                const other = guard.otherwise orelse return false;
                if (other.parameters.len != 1) return false;
                const value = (try self.flatExpression(guard.value)) orelse return false;
                if (!try self.lineIs(line, "{s}guard let {s} = {s} else {{ |{s}|", .{
                    indent, name, value, self.source.slice(other.parameters[0]),
                })) return false;
                return self.blockIsCanonical(other, depth, indent);
            },
            .@"return" => |operand| {
                const value = (try self.flatExpression(operand orelse return false)) orelse return false;
                return self.lineIs(line, "{s}return {s}", .{ indent, value });
            },
            .expr => |expr| return expr.kind == .name and try self.lineIs(line, "{s}{s}", .{ indent, expr.kind.name }),
            .command => |command| {
                if (command.kind != .print or command.flush or command.words.len != 1) return false;
                const word = command.words[0];
                if (word.parts.len != 1) return false;
                const text = self.source.slice(word.span);
                if (std.mem.startsWith(u8, text, "${") and word.parts[0] == .value and word.parts[0].value.kind == .field) {
                    const value = (try self.flatExpression(word.parts[0].value)) orelse return false;
                    return self.lineIs(line, "{s}print ${{{s}}}", .{ indent, value });
                }
                if (std.mem.endsWith(u8, text, "()") and identifier(text[0 .. text.len - 2])) {
                    return self.lineIs(line, "{s}print {s}", .{ indent, text });
                }
                return false;
            },
            else => return false,
        }
    }

    fn flatExpression(self: Layout, expr: *const ast.Expr) error{OutOfMemory}!?[]const u8 {
        return switch (expr.kind) {
            .name => |name| name,
            .int => |value| try std.fmt.allocPrint(self.arena, "{d}", .{value}),
            .string => |value| blk: {
                if (std.mem.indexOfAny(u8, value, "\"\\$\n\r\t") != null) return null;
                for (value) |byte| if (byte < ' ' or byte > '~') return null;
                break :blk try std.fmt.allocPrint(self.arena, "\"{s}\"", .{value});
            },
            .field => |field| if (field.access == .direct and field.target.kind == .name)
                try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ field.target.kind.name, field.name })
            else
                null,
            .method => |method| blk: {
                if (method.args.len != 0 or method.named.len != 0 or
                    (method.receiver.kind != .string and method.receiver.kind != .name)) return null;
                const receiver = (try self.flatExpression(method.receiver)) orelse return null;
                break :blk try std.fmt.allocPrint(self.arena, "{s}.{s}()", .{ receiver, method.name });
            },
            else => null,
        };
    }
};

fn identifier(text: []const u8) bool {
    if (text.len == 0 or !(std.ascii.isAlphabetic(text[0]) or text[0] == '_')) return false;
    for (text[1..]) |byte| if (!std.ascii.isAlphanumeric(byte) and byte != '_') return false;
    return true;
}

test "guard header formatting requires a complete supported layout" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const guard_source =
        "proc recover() -> Int {\n" ++
        "  guard let value = \"invalid\".parse_int() else { |failure|\n" ++
        "    # keep the handler comment\n" ++
        "    print ${failure.message}\n" ++
        "    return 7\n" ++
        "  }\n" ++
        "  value\n" ++
        "}\n";
    const guard = try Source.init(arena, "guard.xsh", guard_source);
    try std.testing.expect(try isCanonical(arena, guard));
    const mixed = try Source.init(arena, "mixed.xsh", guard_source ++ "\nlet extra=1\n");
    try std.testing.expect(!try isCanonical(arena, mixed));
}
