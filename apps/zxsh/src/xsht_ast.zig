const std = @import("std");
const ast = @import("ast.zig");
const lexer = @import("lexer.zig");
const source_mod = @import("source.zig");

const Word = struct {
    span: source_mod.Span,
    span_id: usize,
    cooked: ?struct { index: usize, text: []const u8 },
};

const Command = struct {
    span: source_mod.Span,
    span_id: usize,
    eprint: bool,
    first_word: usize,
    words: usize,
};

pub fn render(arena: std.mem.Allocator, out: *std.Io.Writer, source: source_mod.Source, program: ast.Program) !bool {
    const text = source.text[0..source.files[0].end];
    if (text.len > std.math.maxInt(u16)) return false;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, std.mem.trimStart(u8, line, " \t"), "##")) return false;
    }

    var words: std.ArrayList(Word) = .empty;
    const commands = try arena.alloc(Command, program.stmts.len);
    var cooked_count: usize = 0;
    var span_id: usize = 1;
    for (program.stmts, commands) |statement, *command| {
        if (statement.kind != .command) return false;
        const content = statement.kind.command;
        if (content.kind == .run or content.flush or content.grouped or content.propagation != null) return false;
        const command_start = statement.span.start;
        const source_name: []const u8 = if (content.kind == .eprint) "eprint" else "print";
        const name_end = command_start + source_name.len;
        if (name_end > text.len or !std.mem.eql(u8, text[command_start..name_end], source_name)) return false;
        if (name_end < text.len and !std.ascii.isWhitespace(text[name_end]) and text[name_end] != ';') return false;
        const first_word = words.items.len;
        for (content.words) |word| {
            if (word.splice or word.parts.len != 1 or word.parts[0] != .text) return false;
            const raw = source.slice(word.span);
            if (raw.len == 0) return false;
            var item: Word = .{ .span = word.span, .span_id = span_id, .cooked = null };
            const value = word.parts[0].text;
            if (raw[0] == '"') {
                var scanner = lexer.Lexer.init(raw, 0, @intCast(raw.len));
                const token = scanner.next();
                if (token.tag != .string or token.span.end != raw.len) return false;
                for (value) |byte| if (byte >= 128) return false;
                item.cooked = .{ .index = cooked_count, .text = value };
                cooked_count += 1;
            } else if (!std.mem.eql(u8, raw, value) or std.mem.indexOfAny(u8, raw, "\"\\") != null) return false;
            try words.append(arena, item);
            span_id += 1;
        }
        command.* = .{
            .span = source.statementExtent(statement.span),
            .span_id = span_id,
            .eprint = content.kind == .eprint,
            .first_word = first_word,
            .words = content.words.len,
        };
        span_id += 1;
    }

    try out.writeAll("ArenaProgram {\n    arena: AstArena {\n");
    if (commands.len == 0) {
        try out.writeAll("        span_source_id: None,\n");
    } else {
        try out.writeAll("        span_source_id: Some(\n            SourceId(\n                0,\n            ),\n        ),\n");
    }
    try startSpans(out, "spans", commands.len);
    for (commands) |command| {
        for (words.items[command.first_word..][0..command.words]) |word| try spanRow(out, word.span);
        try spanRow(out, command.span);
    }
    try endSpans(out, commands.len);
    try emptyFields(out, &.{"span_source_overrides"});
    if (try beginRows(out, "stmt_tags", commands.len)) {
        for (commands) |_| try out.writeAll("            Command,\n");
        try endRows(out);
    }
    if (try beginRows(out, "stmt_data", commands.len)) {
        for (commands, 0..) |_, i| try dataRow(out, "ArenaStmtData", i);
        try endRows(out);
    }
    try startSpans(out, "stmt_spans", commands.len);
    for (commands) |command| try spanRow(out, command.span);
    try endSpans(out, commands.len);
    try emptyFields(out, &.{
        "stmt_span_source_overrides", "blocks", "expr_tags", "expr_data",
    });
    try startSpans(out, "expr_spans", 0);
    try endSpans(out, 0);
    try emptyFields(out, &.{
        "expr_span_source_overrides", "patterns", "binding_targets", "assign_targets", "type_expr_tags", "type_expr_data",
    });
    try startSpans(out, "type_expr_spans", 0);
    try endSpans(out, 0);
    try emptyFields(out, &.{
        "type_expr_span_source_overrides", "use_stmts", "type_defs", "error_defs", "function_defs", "signal_hooks",
    });
    if (try beginRows(out, "command_stmts", commands.len)) {
        for (commands) |command| {
            try out.print(
                "            ArenaCommandStmt {{\n                command: Core {{\n                    name: {s},\n                    args: ArenaRange {{\n                        start: {d},\n                        len: {d},\n                    }},\n                }},\n                propagate: false,\n                span: SpanId(\n                    {d},\n                ),\n            }},\n",
                .{ if (command.eprint) "Eprint" else "Print", command.first_word, command.words, command.span_id },
            );
        }
        try endRows(out);
    }
    try emptyFields(out, &.{
        "int_literals", "float_literals", "duration_literals", "string_literals", "bytes_literals", "regex_literals",
    });
    if (try beginRows(out, "text_tags", words.items.len)) {
        for (words.items) |word| try out.print("            {s},\n", .{if (word.cooked == null) "Source" else "Cooked"});
        try endRows(out);
    }
    if (try beginRows(out, "text_data", words.items.len)) {
        for (words.items) |word| {
            const offset = if (word.cooked) |cooked| cooked.index else word.span.start;
            const len = if (word.cooked == null) word.span.len() else 0;
            try out.print("            ArenaTextData {{\n                lhs: {d},\n                rhs: {d},\n                source_id: SourceId(\n                    0,\n                ),\n            }},\n", .{ offset, len });
        }
        try endRows(out);
    }
    if (try beginRows(out, "cooked_texts", cooked_count)) {
        for (words.items) |word| {
            if (word.cooked) |cooked| try quotedText(out, cooked.text);
        }
        try endRows(out);
    }
    try emptyFields(out, &.{"run_forms"});
    if (try beginRows(out, "extra", commands.len)) {
        for (commands, 0..) |_, i| try out.print("            {d},\n", .{i});
        try endRows(out);
    }
    try emptyFields(out, &.{
        "block_params", "params", "schema_fields", "module_contract_entries", "block_effect_bounds", "tag_variants", "error_variants", "error_fields", "if_branches",
    });
    for ([_][]const u8{ "with_bindings", "sugar_operands", "sugar_expansions", "exit_required_blocks" }) |field| try emptyColdField(out, field);
    try emptyFields(out, &.{"match_arms"});
    try emptyColdField(out, "destructure_fields");
    try emptyFields(out, &.{
        "pattern_fields", "fmt_part_tags", "fmt_part_data", "if_expr_branches", "match_expr_arms",
        "record_fields", "comp_qualifiers", "call_args", "pipe_stages", "stream_stages",
    });
    if (try beginRows(out, "command_args", words.items.len)) {
        for (words.items, 0..) |word, i| {
            try out.print("            ArenaCommandArg {{\n                kind: Word(\n                    ArenaRange {{\n                        start: {d},\n                        len: 1,\n                    }},\n                ),\n                span: SpanId(\n                    {d},\n                ),\n            }},\n", .{ i, word.span_id });
        }
        try endRows(out);
    }
    try emptyFields(out, &.{ "env_assignments", "run_segments", "run_options", "run_tail_operands", "redirections" });
    if (try beginRows(out, "word_part_tags", words.items.len)) {
        for (words.items) |word| try out.print("            {s},\n", .{if (word.cooked == null) "Bare" else "Quoted"});
        try endRows(out);
    }
    if (try beginRows(out, "word_part_data", words.items.len)) {
        for (words.items, 0..) |_, i| try dataRow(out, "ArenaWordPartData", i);
        try endRows(out);
    }
    try out.print("        source_rows: SourceRowsCache,\n    }},\n    statements: ArenaRange {{\n        start: 0,\n        len: {d},\n    }},\n", .{commands.len});
    try out.writeAll(
        \\    modules: [],
        \\    root_nominal_namespace: None,
        \\    docs: ArenaDocComments {
        \\        module: None,
        \\        module_ranges: [],
        \\        exports: [],
        \\        cli_entries: [],
        \\        orphaned: [],
        \\        duplicate_modules: [],
        \\    },
        \\    paren_groups: [],
        \\    symbols: SymbolOwner(
        \\        SymbolOwnerData { .. },
        \\    ),
        \\}
        \\
    );
    return true;
}

fn quotedText(out: *std.Io.Writer, text: []const u8) std.Io.Writer.Error!void {
    try out.writeAll("            \"");
    for (text) |byte| switch (byte) {
        '"', '\\' => try out.print("\\{c}", .{byte}),
        '\n' => try out.writeAll("\\n"),
        '\r' => try out.writeAll("\\r"),
        '\t' => try out.writeAll("\\t"),
        0 => try out.writeAll("\\0"),
        32...33, 35...91, 93...126 => try out.writeByte(byte),
        else => try out.print("\\u{{{x}}}", .{byte}),
    };
    try out.writeAll("\",\n");
}

fn emptyFields(out: *std.Io.Writer, fields: []const []const u8) std.Io.Writer.Error!void {
    for (fields) |field| try out.print("        {s}: [],\n", .{field});
}

fn emptyColdField(out: *std.Io.Writer, field: []const u8) std.Io.Writer.Error!void {
    try out.print("        {s}: ArenaColdVec(\n            None,\n        ),\n", .{field});
}

fn beginRows(out: *std.Io.Writer, field: []const u8, count: usize) std.Io.Writer.Error!bool {
    try out.print("        {s}: [", .{field});
    if (count == 0) {
        try out.writeAll("],\n");
        return false;
    }
    try out.writeByte('\n');
    return true;
}

fn endRows(out: *std.Io.Writer) std.Io.Writer.Error!void {
    try out.writeAll("        ],\n");
}

fn dataRow(out: *std.Io.Writer, name: []const u8, index: usize) std.Io.Writer.Error!void {
    try out.print("            {s} {{\n                lhs: {d},\n                rhs: 0,\n            }},\n", .{ name, index });
}

fn startSpans(out: *std.Io.Writer, field: []const u8, count: usize) std.Io.Writer.Error!void {
    try out.print("        {s}: U16Checked(\n            [", .{field});
    if (count != 0) try out.writeByte('\n');
}

fn spanRow(out: *std.Io.Writer, span: source_mod.Span) std.Io.Writer.Error!void {
    try out.print("                ArenaByteSpan16 {{\n                    start: {d},\n                    len: {d},\n                }},\n", .{ span.start, span.len() });
}

fn endSpans(out: *std.Io.Writer, count: usize) std.Io.Writer.Error!void {
    if (count != 0) try out.writeAll("            ");
    try out.writeAll("],\n        ),\n");
}
