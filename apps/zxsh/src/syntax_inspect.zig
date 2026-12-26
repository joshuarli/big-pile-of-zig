//! `syntax.inspect`: the declarations of a source text, and on request its
//! bracket groups, or what the parser reports for it. No import is followed.
//! Offsets are half-open byte ranges of the text.

const std = @import("std");
const ast = @import("ast.zig");
const diag = @import("diag.zig");
const parser = @import("parser.zig");
const Source = @import("source.zig").Source;
const syntax = @import("xsht_syntax.zig");

pub const Finding = struct {
    kind: []const u8,
    name: ?[]const u8 = null,
    import_binding: ?[]const u8 = null,
    start: usize,
    end: usize,
};

pub const Report = union(enum) {
    findings: []const Finding,
    /// In report order.
    diagnostics: []const diag.Diagnostic,
    /// Why zxsh cannot tell what XSH's parser would say.
    refused: []const u8,
};

pub fn inspect(arena: std.mem.Allocator, text: []const u8, include_groups: bool) error{ OutOfMemory, SourceTooLarge }!Report {
    const source = try Source.init(arena, "", text);
    var diagnostics: diag.List = .{ .arena = arena };
    const program = try parser.parse(arena, source, &diagnostics);
    if (diagnostics.has()) return refusalOrReport(arena, diagnostics.ordered());
    var findings: std.ArrayList(Finding) = .empty;
    for (program.stmts) |stmt| if (try declaration(arena, text, stmt)) |finding| try findings.append(arena, finding);
    if (include_groups) try appendGroups(arena, text, &findings);
    return .{ .findings = try findings.toOwnedSlice(arena) };
}

/// The parser here refuses what zxsh does not support, and some of what XSH
/// leaves to its checker. A statement that it refused is not in the program.
fn refusalOrReport(arena: std.mem.Allocator, all: []const diag.Diagnostic) error{OutOfMemory}!Report {
    var parsed: std.ArrayList(diag.Diagnostic) = .empty;
    for (all) |item| {
        if (std.mem.startsWith(u8, item.code, "zxsh.")) return .{ .refused = item.message };
        if (!std.mem.startsWith(u8, item.code, "check.")) try parsed.append(arena, item);
    }
    if (parsed.items.len == 0) return .{ .refused = "inspecting a source that only the checker refuses is not supported by zxsh yet" };
    return .{ .diagnostics = try parsed.toOwnedSlice(arena) };
}

fn declaration(arena: std.mem.Allocator, text: []const u8, stmt: *const ast.Stmt) error{OutOfMemory}!?Finding {
    const span = stmt.span;
    const end = span.start + std.mem.trimEnd(u8, text[span.start..span.end], " \t\r\n").len;
    const kind: []const u8, const name: ?[]const u8 = switch (stmt.kind) {
        .use => |use| return .{
            .kind = "use",
            .name = if (use.explicit_alias) use.alias else null,
            .import_binding = use.segments[use.segments.len - 1],
            .start = span.start,
            .end = end,
        },
        .type_decl => |decl| .{ if (declaresError(text[span.start..])) "error" else "type", decl.name },
        .func => |func| if (func.signal != null) return null else .{ switch (func.kind) {
            // XSH reads a `test` as a proc.
            .proc, .@"test" => if (func.cli) "cli" else "proc",
            .pure => "pure",
            .stream => "stream",
        }, if (func.cli_path.len == 0) func.name else try std.mem.join(arena, " ", try std.mem.concat(arena, []const u8, &.{ &.{func.name}, func.cli_path })) },
        else => return null,
    };
    return .{ .kind = kind, .name = name, .start = span.start, .end = end };
}

fn declaresError(text: []const u8) bool {
    var words = std.mem.tokenizeAny(u8, text, " \t\r\n");
    const first = words.next() orelse return false;
    return std.mem.eql(u8, if (std.mem.eql(u8, first, "export")) words.next() orelse return false else first, "error");
}

/// The groups in the order in which they open, each from its opening bracket to
/// its closing one, or to the end of the text where nothing closes it.
fn appendGroups(arena: std.mem.Allocator, text: []const u8, findings: *std.ArrayList(Finding)) error{OutOfMemory}!void {
    var open: std.ArrayList(struct { at: usize, close: syntax.Tag }) = .empty;
    var lexer: syntax.Lexer = .{ .source = text };
    // The parser took the text, so every token of it can be read.
    while (lexer.next() catch null) |token| {
        const kind: []const u8, const close: syntax.Tag = switch (token.tag) {
            .lparen => .{ "paren", .rparen },
            .lbrace => .{ "brace", .rbrace },
            .lbracket => .{ "bracket", .rbracket },
            .dollar_lbrace => .{ "interpolation", .rbrace },
            else => {
                if (open.items.len != 0 and open.items[open.items.len - 1].close == token.tag) findings.items[open.pop().?.at].end = token.end;
                continue;
            },
        };
        try open.append(arena, .{ .at = findings.items.len, .close = close });
        try findings.append(arena, .{ .kind = kind, .start = token.start, .end = text.len });
    }
}
