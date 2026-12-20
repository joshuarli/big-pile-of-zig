const std = @import("std");
const ast = @import("ast.zig");
const Source = @import("source.zig").Source;

pub fn render(out: *std.Io.Writer, script: []const u8, source: Source, program: ast.Program) !void {
    for (program.stmts) |stmt| {
        const kind: []const u8, const name: []const u8 = switch (stmt.kind) {
            .use => |use| .{ "use", if (use.explicit_alias) use.alias else "" },
            .type_decl => |decl| .{ if (decl.value.error_variants.len != 0) "error" else "type", decl.name },
            .func => |func| .{ if (func.cli) "cli" else switch (func.kind) {
                .proc, .@"test" => "proc",
                .pure => "pure",
                .stream => "stream",
            }, func.name },
            else => continue,
        };
        const start = stmt.span.start;
        const text = std.mem.trimEnd(u8, source.text[start..stmt.span.end], " \t\r\n");
        const line = std.mem.trim(u8, std.mem.sliceTo(text, '\n'), " \t\r");
        var chars = (try std.unicode.Utf8View.init(line)).iterator();
        const excerpt = chars.peek(120);
        try out.print("{s}:{d}\t{d}..{d}\t{s}\t{s}\t{s}\n", .{
            script, source.lineIndex(start) + 1, start, start + text.len, kind, name, excerpt,
        });
    }
}
