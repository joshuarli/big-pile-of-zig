const std = @import("std");

const help_text = @embedFile("xsht_reference/help.txt");
const grammar_json = @embedFile("xsht_reference/grammar.json");
const lint_jsonl = @embedFile("xsht_reference/lint.jsonl");
const topic_delimiter = "\n=== ";

pub fn help(topic: ?[]const u8) ?[]const u8 {
    var sections = std.mem.splitSequence(u8, help_text, topic_delimiter);
    const root = sections.next().?;
    const name = topic orelse return root;
    if (std.mem.eql(u8, name, "module-graph")) return @import("xsht_module_graph.zig").help;
    while (sections.next()) |section| {
        const separator = std.mem.indexOf(u8, section, " ===\n") orelse unreachable;
        if (std.mem.eql(u8, section[0..separator], name)) return section[separator + " ===\n".len ..];
    }
    return null;
}

const Grammar = struct {
    sections: []const struct { title: []const u8, ebnf: []const u8 },
};

pub fn grammar(arena: std.mem.Allocator, out: *std.Io.Writer, err: *std.Io.Writer, args: []const [:0]const u8) !u8 {
    var format: []const u8 = "ebnf";
    var positional = false;
    var options = true;
    var index: usize = 0;
    while (index < args.len) : (index += 1) {
        const arg = args[index];
        if (options and std.mem.eql(u8, arg, "--")) {
            options = false;
        } else if (options and (std.mem.eql(u8, arg, "--format") or std.mem.startsWith(u8, arg, "--format="))) {
            format = if (arg.len > "--format".len) arg["--format=".len..] else value: {
                index += 1;
                if (index == args.len) {
                    try err.writeAll("xsht: `xsht grammar --format` requires FORMAT\n");
                    return 2;
                }
                break :value args[index];
            };
        } else if (options and std.mem.startsWith(u8, arg, "-")) {
            try err.print("xsht: unknown `xsht grammar` option '{s}'\n", .{arg});
            return 2;
        } else positional = true;
    }
    if (positional) {
        try err.writeAll("xsht: `xsht grammar` takes no arguments\n");
        return 2;
    }
    if (std.mem.eql(u8, format, "json")) {
        try out.writeAll(grammar_json);
    } else if (std.mem.eql(u8, format, "ebnf")) {
        const reference = try std.json.parseFromSliceLeaky(Grammar, arena, grammar_json, .{ .ignore_unknown_fields = true });
        for (reference.sections) |section| try out.print("(* {s} *)\n\n{s}\n\n", .{ section.title, section.ebnf });
    } else {
        try err.print("xsht: `xsht grammar --format` must be ebnf or json, not '{s}'\n", .{format});
        return 2;
    }
    return 0;
}

pub const LintRule = struct { code: []const u8, summary: []const u8 };

pub fn isLintRule(code: []const u8) bool {
    const prefix = "{\"code\":\"";
    var lines = std.mem.tokenizeScalar(u8, lint_jsonl, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, prefix) and std.mem.startsWith(u8, line[prefix.len..], code) and
            line.len > prefix.len + code.len and line[prefix.len + code.len] == '"') return true;
    }
    return false;
}

pub fn lintRules(arena: std.mem.Allocator) ![]const LintRule {
    var rules: std.ArrayList(LintRule) = .empty;
    var lines = std.mem.tokenizeScalar(u8, lint_jsonl, '\n');
    while (lines.next()) |line| {
        try rules.append(arena, try std.json.parseFromSliceLeaky(LintRule, arena, line, .{}));
    }
    return rules.items;
}

pub fn lintList(out: *std.Io.Writer, err: *std.Io.Writer, rules: []const LintRule, format: []const u8) !u8 {
    if (std.mem.eql(u8, format, "jsonl")) {
        try out.writeAll(lint_jsonl);
    } else if (std.mem.eql(u8, format, "text")) {
        var width: usize = 0;
        for (rules) |rule| width = @max(width, rule.code.len);
        for (rules) |rule| {
            try out.writeAll(rule.code);
            try out.splatByteAll(' ', width + 2 - rule.code.len);
            try out.print("{s}\n", .{rule.summary});
        }
    } else {
        try err.print("xsht: unsupported `xsht lint --format` '{s}'; use text or jsonl\n", .{format});
        return 2;
    }
    return 0;
}
