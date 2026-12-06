//! Exact test-ID selection for `zxsht test --exact-id ID`, as XSH's
//! `xsht test --exact-id` selects: an ID is `FILE::NAME`. When zxsh refuses
//! part of a file, only the named tests and the helpers they can reach are
//! prepared, so a body they never run cannot reject them.

const std = @import("std");
const diag = @import("diag.zig");
const lexer = @import("lexer.zig");
const parser = @import("parser.zig");
const Source = @import("source.zig").Source;

pub const Id = struct { file: []const u8, name: []const u8 };

/// Splits `id` at its last `::`; a test name has no `:`.
pub fn split(id: []const u8) ?Id {
    const at = std.mem.lastIndexOf(u8, id, "::") orelse return null;
    return .{ .file = id[0..at], .name = id[at + 2 ..] };
}

pub const Declared = struct {
    kind: Kind,
    name: []const u8,
    start: u32,
    end: u32,

    pub const Kind = enum { @"test", helper };
};

/// Every top-level `test NAME [effects] { ... }` of `text`, and every
/// `proc`, `pure` or `stream` helper that is not exported, a command, a
/// method or a hook, in source order.
/// A declaration the parser keeps has the parser's extent. One it drops, as
/// it does at a construct it refuses, has the extent its tokens give it, the
/// same tokens the parser recovers by.
pub fn declaredTests(arena: std.mem.Allocator, path: []const u8, text: []const u8) error{ OutOfMemory, SourceTooLarge }![]Declared {
    const source = try Source.init(arena, path, text);
    var diags: diag.List = .{ .arena = arena };
    const program = try parser.parseFile(arena, source, source.files[0], 0, &diags);
    const Parsed = struct { declared: Declared, eligible: bool };
    var parsed: std.ArrayList(Parsed) = .empty;
    for (program.stmts) |stmt| switch (stmt.kind) {
        .func => |function| {
            const kind: Declared.Kind = if (function.kind == .@"test") .@"test" else .helper;
            const eligible = kind == .@"test" or (!function.exported and !function.cli and function.signal == null and std.mem.indexOfScalar(u8, function.name, '.') == null);
            try parsed.append(arena, .{ .declared = .{ .kind = kind, .name = function.name, .start = stmt.span.start, .end = stmt.span.end }, .eligible = eligible });
        },
        else => {},
    };
    var found: std.ArrayList(Declared) = .empty;
    var lex = lexer.Lexer.init(source.text, 0, @intCast(text.len));
    var depth: u32 = 0;
    var line_start = true;
    var next_parsed: usize = 0;
    while (true) {
        const token = lex.next();
        switch (token.tag) {
            .eof => break,
            .newline, .semicolon => {
                if (depth == 0) line_start = true;
                continue;
            },
            .lparen, .lbracket, .lbrace => depth += 1,
            .rparen, .rbracket, .rbrace => depth -|= 1,
            else => {},
        }
        const word = text[token.span.start..token.span.end];
        const kind: ?Declared.Kind = if (!line_start or depth != 0 or token.tag != .ident) null else if (std.mem.eql(u8, word, "test")) .@"test" else if (std.mem.eql(u8, word, "proc") or std.mem.eql(u8, word, "pure") or std.mem.eql(u8, word, "stream")) .helper else null;
        line_start = false;
        if (kind == null) continue;
        var probe = lex;
        const name = probe.next();
        if (name.tag != .ident) continue;
        while (next_parsed < parsed.items.len and parsed.items[next_parsed].declared.start < token.span.start) next_parsed += 1;
        if (next_parsed < parsed.items.len and parsed.items[next_parsed].declared.start == token.span.start) {
            const declaration = parsed.items[next_parsed];
            if (declaration.eligible) try found.append(arena, declaration.declared);
            lex.pos = declaration.declared.end;
            next_parsed += 1;
            continue;
        }
        var after_name = probe;
        if (kind.? == .helper and after_name.next().tag == .dot) continue;
        lex = probe;
        var inner: u32 = 0;
        var opened = false;
        const end: u32 = while (true) {
            const part = lex.next();
            switch (part.tag) {
                .eof => break part.span.start,
                .newline, .semicolon => if (inner == 0 and !opened) break part.span.start,
                .lparen, .lbracket, .lbrace => {
                    if (part.tag == .lbrace and inner == 0) opened = true;
                    inner += 1;
                },
                .rparen, .rbracket, .rbrace => {
                    inner -|= 1;
                    if (inner == 0 and opened) break part.span.end;
                },
                else => {},
            }
        };
        try found.append(arena, .{ .kind = kind.?, .name = text[name.span.start..name.span.end], .start = token.span.start, .end = end });
    }
    return found.items;
}

/// `text` with every test of `declared` not named in `names` blanked, and
/// then every helper whose name no longer appears as a word outside its own
/// declaration: each of their bytes but a line break becomes a space, so
/// every other span, line and column is unchanged.
pub fn withOnly(arena: std.mem.Allocator, text: []const u8, declared: []const Declared, names: []const []const u8) error{OutOfMemory}![]const u8 {
    const kept = try arena.dupe(u8, text);
    const blanked = try arena.alloc(bool, declared.len);
    for (declared, blanked) |declaration, *gone| {
        gone.* = declaration.kind == .@"test" and for (names) |name| {
            if (std.mem.eql(u8, name, declaration.name)) break false;
        } else true;
        if (gone.*) blank(kept, declaration);
    }
    var changed = true;
    while (changed) {
        changed = false;
        for (declared, blanked) |declaration, *gone| {
            if (gone.* or declaration.kind != .helper or mentioned(kept, declaration)) continue;
            gone.* = true;
            blank(kept, declaration);
            changed = true;
        }
    }
    return kept;
}

fn blank(text: []u8, declaration: Declared) void {
    for (text[declaration.start..declaration.end]) |*byte| {
        if (byte.* != '\n') byte.* = ' ';
    }
}

fn mentioned(text: []const u8, declaration: Declared) bool {
    var from: usize = 0;
    while (std.mem.indexOfPos(u8, text, from, declaration.name)) |at| : (from = at + 1) {
        const end = at + declaration.name.len;
        if (at >= declaration.start and end <= declaration.end) continue;
        const before = at == 0 or !isWordByte(text[at - 1]);
        const after = end == text.len or !isWordByte(text[end]);
        if (before and after) return true;
    }
    return false;
}

fn isWordByte(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_';
}

const testing = std.testing;

test "declared tests have their extent even where the parser drops one" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const text =
        \\use test
        \\test kept [fs] {
        \\  assert "}" == "}"
        \\}
        \\test dropped {
        \\  let = 1
        \\}
        \\proc helper() { print "test fake {" }
        \\proc used() -> Bool { true }
        \\proc chained() -> Bool { used() }
        \\test last { assert chained() }
        \\
    ;
    const declared = try declaredTests(arena, "t.xsh", text);
    try testing.expectEqual(@as(usize, 6), declared.len);
    for (declared, [_][]const u8{ "kept", "dropped", "helper", "used", "chained", "last" }) |found, name| try testing.expectEqualStrings(name, found.name);
    try testing.expectEqualStrings("test dropped {\n  let = 1\n}", text[declared[1].start..declared[1].end]);
    const only = try withOnly(arena, text, declared, &.{"last"});
    try testing.expectEqual(text.len, only.len);
    try testing.expect(std.mem.indexOf(u8, only, "kept") == null);
    try testing.expect(std.mem.indexOf(u8, only, "dropped") == null);
    try testing.expect(std.mem.indexOf(u8, only, "fake") == null);
    try testing.expect(std.mem.indexOf(u8, only, "proc used() -> Bool { true }") != null);
    try testing.expect(std.mem.indexOf(u8, only, "proc chained() -> Bool { used() }") != null);
    try testing.expect(std.mem.indexOf(u8, only, "test last { assert chained() }") != null);
    try testing.expectEqual(std.mem.count(u8, text, "\n"), std.mem.count(u8, only, "\n"));
}

test "an id splits at its last separator" {
    const id = split("tests/a::b.xsh::name").?;
    try testing.expectEqualStrings("tests/a::b.xsh", id.file);
    try testing.expectEqualStrings("name", id.name);
    try testing.expect(split("tests/a.xsh") == null);
}
