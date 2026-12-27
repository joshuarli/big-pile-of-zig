//! Lint rule definitions with unique identifiers.

const std = @import("std");
const testing = std.testing;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const assert = std.debug.assert;
const print = std.debug.print;
const rule_docs = @import("rule_docs.zig");

pub const Rule = enum(u16) {
    Z003 = 3,
    Z005 = 5,
    Z007 = 7,
    Z009 = 9,
    Z010 = 10,
    Z011 = 11,
    Z012 = 12,
    Z013 = 13,
    Z014 = 14,
    Z015 = 15,
    Z016 = 16,
    Z018 = 18,
    Z025 = 25,
    Z026 = 26,
    Z027 = 27,
    Z030 = 30,
    Z031 = 31,
    Z034 = 34,
    Z036 = 36,
    Z037 = 37,

    /// The `.rules` table of a config file: `.Z031 = .{ .enabled = false }`.
    pub const Config = std.enums.EnumFieldStruct(Rule, struct { enabled: bool = true }, .{});

    pub fn code(self: Rule) []const u8 {
        return @tagName(self);
    }

    /// Long-form documentation embedded from src/docs/rules/<CODE>.md.
    pub fn documentation(self: Rule) []const u8 {
        return switch (self) {
            inline else => |rule| rule_docs.get(@tagName(rule)),
        };
    }

    // ANSI escape codes
    const blue = "\x1b[34m";
    const yellow = "\x1b[33m";
    const magenta = "\x1b[35m";
    const purple = "\x1b[35m";
    const dim = "\x1b[2m";
    const reset = "\x1b[0m";

    pub fn writeMessage(self: Rule, writer: *Io.Writer, context: []const u8, use_color: bool) !void {
        const b = if (use_color) blue else "";
        const y = if (use_color) yellow else "";
        const m = if (use_color) magenta else "";
        const p = if (use_color) purple else "";
        const d = if (use_color) dim else "";
        const r = if (use_color) reset else "";

        switch (self) {
            .Z003 => {
                try writer.writeAll("parse error");
                if (context.len > 0) try writer.print(": {s}", .{context});
            },
            .Z005 => try writer.print("type function {s}'{s}'{s} should be PascalCase", .{ y, context, r }),
            .Z007 => try writer.print("duplicate import {s}'{s}'{s}", .{ y, context, r }),
            .Z009 => try writer.print("file {s}'{s}'{s} has top-level fields and should be PascalCase", .{ y, context, r }),
            // syntax highlight: .{...} over Type{...}
            // context is "preferred\x00original" format
            .Z010 => {
                const sep = std.mem.findScalar(u8, context, 0) orelse context.len;
                const preferred = context[0..sep];
                const original = if (sep < context.len) context[sep + 1 ..] else context;
                try writer.print("prefer {s}`{s}", .{ d, r });
                try writeHighlightedStructInit(writer, preferred, m, d, r);
                try writer.print("{s}`{s} over {s}`{s}", .{ d, r, d, r });
                try writeHighlightedStructInit(writer, original, m, d, r);
                try writer.print("{s}`{s}", .{ d, r });
            },
            .Z011 => try writer.print("{s}", .{context}),
            .Z012 => try writer.print("public function exposes private type {s}'{s}'{s}", .{ y, context, r }),
            .Z013 => try writer.print("unused import {s}'{s}'{s}", .{ y, context, r }),
            .Z014 => try writer.print("error set {s}'{s}'{s} should be PascalCase", .{ y, context, r }),
            .Z015 => try writer.print("public function exposes private error set {s}'{s}'{s}", .{ y, context, r }),
            .Z016 => {
                // assert=blue, and/or=purple, a/b=yellow, punctuation=dim
                // `assert(a and b)` -> `assert(a); assert(b);`
                try writer.print("split compound assert: {s}`{s}{s}assert{s}{s}({s}{s}a{s} {s}{s}{s} {s}b{s}{s})`{s}", .{
                    d, r, b, r, d, r, y, r, p, context, r, y, r, d, r,
                });
                try writer.print(" -> {s}`{s}{s}assert{s}{s}({s}{s}a{s}{s}); {s}{s}assert{s}{s}({s}{s}b{s}{s});`{s}", .{
                    d, r, b, r, d, r, y, r, d, r, b, r, d, r, y, r, d, r,
                });
            },
            // redundant @as when type is already known from context
            // context is type name
            .Z018 => {
                try writer.print("redundant {s}@as{s}{s}({s}{s}{s}{s}, ...){s}: type {s}{s}{s} already known from context", .{
                    b, r, d, r, m, context, d, r, m, context, r,
                });
            },
            // redundant catch: `catch |err| return err` -> use `try`
            // catch=purple, try=purple, expr=yellow, punctuation=dim
            .Z025 => {
                try writer.print("redundant {s}catch{s}: {s}`{s}{s}catch{s} {s}|{s}{s}{s}{s}| {s}{s}return{s} {s}{s}{s}`{s} -> use {s}try{s}", .{
                    p, r, d, r, p, r, d, r, y, context, d, r, p, r, y, context, d, r, p, r,
                });
            },
            // suppressed error: empty catch block swallows errors
            // catch=purple, punctuation=dim
            .Z026 => {
                try writer.print("empty {s}catch{s} block suppresses errors: {s}`{s}{s}catch{s} {s}{{}}{s}{s}`{s}", .{
                    p, r, d, r, p, r, d, r, d, r,
                });
            },
            // instance.decl -> Type.decl
            // context is "field_name\x00type_name"
            .Z027 => {
                const sep = std.mem.findScalar(u8, context, 0) orelse context.len;
                const field = context[0..sep];
                const type_name = if (sep < context.len) context[sep + 1 ..] else "";
                try writer.print("access {s}'{s}'{s} through type {s}'{s}'{s} instead of instance", .{
                    y, field, r, m, type_name, r,
                });
            },
            .Z030 => {
                const sep = std.mem.findScalar(u8, context, 0) orelse context.len;
                const param_name = context[0..sep];
                const reason = if (sep < context.len) context[sep + 1 ..] else "";
                try writer.print("{s}deinit{s} should set {s}{s}.* = undefined{s}", .{ y, r, b, param_name, r });
                if (reason.len > 0) {
                    try writer.print(" ({s})", .{reason});
                }
            },
            .Z031 => {
                try writer.print("identifier {s}'{s}'{s} has underscore prefix; avoid {s}_like_this{s} naming", .{ y, context, r, y, r });
            },
            // A literal with no placeholders needs no fmt/args pair.
            .Z034 => {
                try writer.print("{s}print{s}{s}() has no format placeholders and empty args; use {s}writeAll{s}{s}() instead", .{ b, r, d, b, r, d });
            },
            .Z036 => try writeTestingExpectMessage(writer, context, b, y, m, d, r),
            .Z037 => try writer.print("unused container declaration {s}'{s}'{s}", .{ y, context, r }),
        }
    }
};

// ast-grep-ignore: public-struct-field-default -- a comptime table; no caller constructs one
pub const TestingExpectPattern = struct {
    id: []const u8,
    module: []const u8,
    func: []const u8,
    arity: usize,
    type_arg: TypeArg = .none,
    replacement: []const u8,
    params: []const []const u8,
    replacement_type_param: bool = false,

    pub const TypeArg = enum {
        none,
        u8_only,
        non_u8_runtime,
        non_comptime_float,
    };

    pub fn origTypeLabel(self: TestingExpectPattern) ?[]const u8 {
        return switch (self.type_arg) {
            .u8_only => "u8",
            .non_u8_runtime => "T",
            .none, .non_comptime_float => null,
        };
    }
};

pub const testing_expect_patterns = [_]TestingExpectPattern{
    .{
        .id = "startsWith",
        .module = "mem",
        .func = "startsWith",
        .arity = 3,
        .type_arg = .u8_only,
        .replacement = "expectStringStartsWith",
        .params = &.{ "actual", "expected" },
    },
    .{
        .id = "endsWith",
        .module = "mem",
        .func = "endsWith",
        .arity = 3,
        .type_arg = .u8_only,
        .replacement = "expectStringEndsWith",
        .params = &.{ "actual", "expected" },
    },
    .{
        .id = "eql_u8",
        .module = "mem",
        .func = "eql",
        .arity = 3,
        .type_arg = .u8_only,
        .replacement = "expectEqualStrings",
        .params = &.{ "expected", "actual" },
    },
    .{
        .id = "eql_slice",
        .module = "mem",
        .func = "eql",
        .arity = 3,
        .type_arg = .non_u8_runtime,
        .replacement = "expectEqualSlices",
        .params = &.{ "T", "expected", "actual" },
        .replacement_type_param = true,
    },
    .{
        .id = "meta_eql",
        .module = "meta",
        .func = "eql",
        .arity = 2,
        .replacement = "expectEqual",
        .params = &.{ "expected", "actual" },
    },
    .{
        .id = "approxEqAbs",
        .module = "math",
        .func = "approxEqAbs",
        .arity = 4,
        .type_arg = .non_comptime_float,
        .replacement = "expectApproxEqAbs",
        .params = &.{ "expected", "actual", "tolerance" },
    },
    .{
        .id = "approxEqRel",
        .module = "math",
        .func = "approxEqRel",
        .arity = 4,
        .type_arg = .non_comptime_float,
        .replacement = "expectApproxEqRel",
        .params = &.{ "expected", "actual", "tolerance" },
    },
};

fn findTestingExpectPattern(id: []const u8) TestingExpectPattern {
    for (testing_expect_patterns) |pattern| {
        if (std.mem.eql(u8, pattern.id, id)) return pattern;
    }
    unreachable;
}

fn writeTestingExpectMessage(
    writer: *Io.Writer,
    context: []const u8,
    b: []const u8,
    y: []const u8,
    m: []const u8,
    d: []const u8,
    r: []const u8,
) !void {
    const pattern = findTestingExpectPattern(context);

    try writer.print("use {s}{s}{s}{s}({s}", .{ b, pattern.replacement, r, d, r });
    for (pattern.params, 0..) |param, idx| {
        if (idx > 0) try writer.print("{s}, {s}", .{ d, r });
        const color = if (idx == 0 and pattern.replacement_type_param) m else y;
        try writer.print("{s}{s}{s}", .{ color, param, r });
    }
    try writer.print("{s}){s} instead of {s}expect{s}{s}({s}{s}std{s}{s}.{s}{s}{s}{s}{s}.{s}{s}{s}{s}{s}({s}", .{
        d, r, b, r, d, r, y, r, d, r, y, pattern.module, r, d, r, b, pattern.func, r, d, r,
    });
    if (pattern.origTypeLabel()) |orig_type| {
        try writer.print("{s}{s}{s}{s}, {s}", .{ m, orig_type, r, d, r });
    }
    try writer.print("{s}...)){s}", .{ d, r });
}

fn writeHighlightedStructInit(writer: *Io.Writer, code: []const u8, type_color: []const u8, dim: []const u8, reset: []const u8) !void {
    const yellow = "\x1b[33m";
    // Handle truncated case: "Type{" -> "Type{...}"
    const is_truncated = std.mem.endsWith(u8, code, "{");

    var i: usize = 0;
    var after_dot = false;
    var after_eq = false;
    var in_braces = false;

    while (i < code.len) {
        const c = code[i];
        if (c == '{') {
            try writer.print("{s}{c}{s}", .{ dim, c, reset });
            in_braces = true;
            i += 1;
        } else if (c == '}') {
            try writer.print("{s}{c}{s}", .{ dim, c, reset });
            i += 1;
        } else if (c == '.') {
            try writer.print("{s}{c}{s}", .{ dim, c, reset });
            after_dot = true;
            after_eq = false;
            i += 1;
        } else if (c == '=') {
            try writer.print("{s}{c}{s}", .{ dim, c, reset });
            after_eq = true;
            after_dot = false;
            i += 1;
        } else if (c == ',') {
            try writer.print("{s}{c}{s}", .{ dim, c, reset });
            after_eq = false;
            after_dot = false;
            i += 1;
        } else if (c == ' ') {
            try writer.writeByte(' ');
            i += 1;
        } else {
            // Find end of identifier/value
            const start = i;
            while (i < code.len and code[i] != '{' and code[i] != '}' and code[i] != '.' and code[i] != ',' and code[i] != '=' and code[i] != ' ') : (i += 1) {}
            const token = code[start..i];
            if (!in_braces) {
                // Type name before { - magenta
                try writer.print("{s}{s}{s}", .{ type_color, token, reset });
            } else if (after_dot) {
                // Field name after . - yellow
                try writer.print("{s}{s}{s}", .{ yellow, token, reset });
            } else {
                // Value after = - no color
                try writer.writeAll(token);
            }
            after_dot = false;
        }
    }

    if (is_truncated) {
        try writer.print("{s}...}}{s}", .{ dim, reset });
    }
}

test "rule codes" {
    try testing.expectEqualStrings("Z003", Rule.Z003.code());
}

test "Z003 includes the parser error" {
    var output: Io.Writer.Allocating = .init(testing.allocator);
    defer output.deinit();

    try Rule.Z003.writeMessage(&output.writer, "expected expression", false);

    try testing.expectEqualStrings("parse error: expected expression", output.written());
}

test "Z030 uses the receiver name" {
    var output: Io.Writer.Allocating = .init(testing.allocator);
    defer output.deinit();

    try Rule.Z030.writeMessage(&output.writer, "value\x00has early return before invalidation", false);

    try testing.expectEqualStrings(
        "deinit should set value.* = undefined (has early return before invalidation)",
        output.written(),
    );
}

test "every rule documents itself" {
    const info = @typeInfo(Rule).@"enum";
    inline for (info.field_names, info.field_values) |name, value| {
        const rule: Rule = @fromBackingInt(value);
        const meta = rule_docs.parseFrontmatter(rule.documentation());

        try testing.expectEqualStrings(name, meta.rule orelse "");
        try testing.expect(meta.title.len > 0);
    }
}

test "Z034 recommends writeAll for literal prints" {
    var output: Io.Writer.Allocating = .init(testing.allocator);
    defer output.deinit();

    try Rule.Z034.writeMessage(&output.writer, "", false);

    try testing.expectEqualStrings(
        "print() has no format placeholders and empty args; use writeAll() instead",
        output.written(),
    );
}

test "Z036 formats each specific testing assertion" {
    const cases = [_]struct { context: []const u8, expected: []const u8 }{
        .{
            .context = "startsWith",
            .expected = "use expectStringStartsWith(actual, expected) instead of expect(std.mem.startsWith(u8, ...))",
        },
        .{
            .context = "endsWith",
            .expected = "use expectStringEndsWith(actual, expected) instead of expect(std.mem.endsWith(u8, ...))",
        },
        .{
            .context = "eql_u8",
            .expected = "use expectEqualStrings(expected, actual) instead of expect(std.mem.eql(u8, ...))",
        },
        .{
            .context = "eql_slice",
            .expected = "use expectEqualSlices(T, expected, actual) instead of expect(std.mem.eql(T, ...))",
        },
        .{
            .context = "meta_eql",
            .expected = "use expectEqual(expected, actual) instead of expect(std.meta.eql(...))",
        },
        .{
            .context = "approxEqAbs",
            .expected = "use expectApproxEqAbs(expected, actual, tolerance) instead of expect(std.math.approxEqAbs(...))",
        },
        .{
            .context = "approxEqRel",
            .expected = "use expectApproxEqRel(expected, actual, tolerance) instead of expect(std.math.approxEqRel(...))",
        },
    };

    for (cases) |tc| {
        var output: Io.Writer.Allocating = .init(testing.allocator);
        defer output.deinit();
        try Rule.Z036.writeMessage(&output.writer, tc.context, false);
        try testing.expectEqualStrings(tc.expected, output.written());
    }
}
