//! `--explain` and `--list-rules` output.
//!
//! The body comes from the same markdown the doc tests run, so the explanation
//! a user reads is the one CI validated. The header adds what a doc file cannot
//! know: the rule's state and configuration for the project being linted.

const std = @import("std");
const testing = std.testing;
const Io = std.Io;
const print = std.debug.print;
const rules = @import("rules.zig");
const FileConfig = @import("Config.zig");
const rule_docs = @import("rule_docs.zig");

const yellow = "\x1b[33m";
const dim = "\x1b[2m";
const reset = "\x1b[0m";

/// One line per rule: code and title.
pub fn printIndex(writer: *Io.Writer, use_color: bool) !void {
    const y = if (use_color) yellow else "";
    const r = if (use_color) reset else "";

    const info = @typeInfo(rules.Rule).@"enum";
    inline for (info.field_names) |name| {
        const meta = rule_docs.parseFrontmatter(rule_docs.get(name));
        try writer.print("{s}{s}{s}  {s}\n", .{ y, name, r, meta.title });
    }
}

/// Full documentation for one rule, with the effective configuration first.
pub fn printRule(writer: *Io.Writer, rule: rules.Rule, config: *const FileConfig, use_color: bool) !void {
    const y = if (use_color) yellow else "";
    const d = if (use_color) dim else "";
    const r = if (use_color) reset else "";

    const raw = rule.documentation();
    const meta = rule_docs.parseFrontmatter(raw);

    try writer.print("{s}{s}{s}: {s}\n", .{ y, rule.code(), r, meta.title });
    if (!config.isRuleEnabled(rule)) try writer.print("{s}disabled by this project's config{s}\n", .{ d, r });
    try writer.writeByte('\n');
    try rule_docs.writeBody(writer, raw);
}

test "printRule shows the title, the body and the project's override" {
    var config: FileConfig = .{};
    var buf: [4096]u8 = undefined;
    var writer = Io.Writer.fixed(&buf);
    try printRule(&writer, .Z031, &config, false);
    try testing.expectStringStartsWith(writer.buffered(), "Z031: Avoid underscore prefix in identifiers\n\n");
    try testing.expect(std.mem.find(u8, writer.buffered(), "## Examples") != null);

    config.setRuleEnabled(.Z031, false);
    _ = writer.consumeAll();
    try printRule(&writer, .Z031, &config, false);
    try testing.expectStringStartsWith(writer.buffered(), "Z031: Avoid underscore prefix in identifiers\ndisabled by this project's config\n");
}

test "printIndex lists every rule" {
    var buf: [8192]u8 = undefined;
    var writer = Io.Writer.fixed(&buf);
    try printIndex(&writer, false);
    try testing.expectStringStartsWith(writer.buffered(), "Z003  Parse error\n");
}
