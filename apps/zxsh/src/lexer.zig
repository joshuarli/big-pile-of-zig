//! Expression-mode tokens. Command arguments (`print`, `eprint`, `run`) are
//! words, not tokens; the parser scans them from the source directly and
//! starts a lexer at an arbitrary offset for each embedded expression.

const std = @import("std");
const Span = @import("source.zig").Span;

pub const Tag = enum {
    eof,
    newline,
    semicolon,
    ident,
    int,
    number_other,
    invalid_octal,
    string,
    /// `f"..."`; the parser splits its parts.
    fstring,
    /// Any other prefixed string form (`p`, `r`, `b`, `rx`, `g`, `e`, `fp`).
    string_other,
    lparen,
    rparen,
    lbrace,
    rbrace,
    lbracket,
    rbracket,
    comma,
    colon,
    dot,
    arrow,
    fat_arrow,
    eq,
    eqeq,
    neq,
    lt,
    le,
    gt,
    ge,
    plus,
    minus,
    star,
    slash,
    percent,
    bang,
    plus_eq,
    minus_eq,
    star_eq,
    slash_eq,
    percent_eq,
    question,
    qq,
    dollar,
    at,
    pipe,
    pipe_gt,
    pipe_pipe,
    amp,
    amp_amp,
    dotdot,
    backslash,
    invalid,
};

pub const Token = struct {
    tag: Tag,
    span: Span,
    has_interpolation: bool = false,
};

pub const Lexer = struct {
    text: []const u8,
    pos: u32,
    /// The end of the region being lexed; a nested expression stops here.
    limit: u32,
    interpolation_depth: u8 = 0,
    interpolation_limit_reached: bool = false,

    const StringMode = enum { plain, raw, interpolated };

    pub fn init(text: []const u8, start: u32, limit: u32) Lexer {
        return .{ .text = text, .pos = start, .limit = limit };
    }

    fn peekByte(self: *Lexer, ahead: u32) u8 {
        const at = self.pos + ahead;
        return if (at < self.limit) self.text[at] else 0;
    }

    pub fn next(self: *Lexer) Token {
        while (self.pos < self.limit) {
            const c = self.text[self.pos];
            if (c == ' ' or c == '\t' or c == '\r') {
                self.pos += 1;
            } else if (c == '#') {
                while (self.pos < self.limit and self.text[self.pos] != '\n') self.pos += 1;
            } else break;
        }
        const start = self.pos;
        if (start >= self.limit) return .{ .tag = .eof, .span = .{ .start = start, .end = start } };
        const c = self.text[start];
        self.pos += 1;
        var has_interpolation = false;
        const tag: Tag = switch (c) {
            '\n' => .newline,
            ';' => .semicolon,
            '(' => .lparen,
            ')' => .rparen,
            '{' => .lbrace,
            '}' => .rbrace,
            '[' => .lbracket,
            ']' => .rbracket,
            ',' => .comma,
            ':' => .colon,
            '$' => .dollar,
            '@' => .at,
            '\\' => .backslash,
            '.' => if (self.eat('.')) .dotdot else .dot,
            '=' => if (self.eat('=')) .eqeq else if (self.eat('>')) .fat_arrow else .eq,
            '!' => if (self.eat('=')) .neq else .bang,
            '<' => if (self.eat('=')) .le else .lt,
            '>' => if (self.eat('=')) .ge else .gt,
            '+' => if (self.eat('=')) .plus_eq else .plus,
            '-' => if (self.eat('=')) .minus_eq else if (self.eat('>')) .arrow else .minus,
            '*' => if (self.eat('=')) .star_eq else .star,
            '/' => if (self.eat('=')) .slash_eq else .slash,
            '%' => if (self.eat('=')) .percent_eq else .percent,
            '?' => if (self.eat('?')) .qq else .question,
            '|' => if (self.eat('>')) .pipe_gt else if (self.eat('|')) .pipe_pipe else .pipe,
            '&' => if (self.eat('&')) .amp_amp else .amp,
            '"' => self.string(.interpolated, &has_interpolation),
            '0'...'9' => self.number(),
            'A'...'Z', 'a'...'z', '_' => self.identOrPrefixedString(start),
            else => .invalid,
        };
        return .{ .tag = tag, .span = .{ .start = start, .end = self.pos }, .has_interpolation = has_interpolation };
    }

    fn eat(self: *Lexer, byte: u8) bool {
        if (self.peekByte(0) == byte) {
            self.pos += 1;
            return true;
        }
        return false;
    }

    fn number(self: *Lexer) Tag {
        if (self.text[self.pos - 1] == '0' and self.peekByte(0) == 'o') {
            self.pos += 1;
            const start = self.pos;
            while (self.peekByte(0) >= '0' and self.peekByte(0) <= '7') self.pos += 1;
            if (std.ascii.isAlphanumeric(self.peekByte(0)) or self.peekByte(0) == '_') {
                while (std.ascii.isAlphanumeric(self.peekByte(0)) or self.peekByte(0) == '_') self.pos += 1;
                return .invalid_octal;
            }
            return if (self.pos == start) .invalid_octal else .int;
        }
        var float_end = self.pos;
        while (float_end < self.limit and std.ascii.isDigit(self.text[float_end])) : (float_end += 1) {}
        var is_float = false;
        if (float_end + 1 < self.limit and self.text[float_end] == '.' and std.ascii.isDigit(self.text[float_end + 1])) {
            is_float = true;
            float_end += 1;
            while (float_end < self.limit and std.ascii.isDigit(self.text[float_end])) : (float_end += 1) {}
        }
        if (float_end < self.limit and (self.text[float_end] == 'e' or self.text[float_end] == 'E')) {
            is_float = true;
            float_end += 1;
            if (float_end < self.limit and (self.text[float_end] == '+' or self.text[float_end] == '-')) float_end += 1;
            while (float_end < self.limit and std.ascii.isDigit(self.text[float_end])) : (float_end += 1) {}
        }
        if (is_float) {
            self.pos = float_end;
            return .number_other;
        }
        self.pos = float_end;
        const remaining = self.text[self.pos..self.limit];
        for ([_][]const u8{ "ms", "s", "m", "h" }) |suffix| {
            if (std.mem.startsWith(u8, remaining, suffix)) {
                self.pos += @intCast(suffix.len);
                return .number_other;
            }
        }
        for ([_][]const u8{ "KiB", "MiB", "GiB", "KB", "MB", "GB" }) |suffix| {
            if (!std.mem.startsWith(u8, remaining, suffix)) continue;
            const after = if (remaining.len > suffix.len) remaining[suffix.len] else 0;
            if (std.ascii.isAlphanumeric(after) or after == '_') continue;
            self.pos += @intCast(suffix.len);
            return .number_other;
        }
        return .int;
    }

    fn identOrPrefixedString(self: *Lexer, start: u32) Tag {
        while (true) {
            const b = self.peekByte(0);
            if (std.ascii.isAlphanumeric(b) or b == '_') self.pos += 1 else break;
        }
        if (self.peekByte(0) != '"') return .ident;
        const prefix = self.text[start..self.pos];
        const known = [_][]const u8{ "f", "p", "fp", "r", "b", "rx", "g", "e" };
        for (known) |k| {
            if (std.mem.eql(u8, prefix, k)) {
                self.pos += 1;
                const raw = std.mem.eql(u8, prefix, "r") or std.mem.eql(u8, prefix, "rx");
                var ignored_interpolation = false;
                const tag = if (std.mem.eql(u8, prefix, "f") or std.mem.eql(u8, prefix, "fp"))
                    self.fstringBody()
                else
                    self.string(if (raw) .raw else .plain, &ignored_interpolation);
                if (tag == .invalid) return .invalid;
                return if (tag == .fstring and std.mem.eql(u8, prefix, "f")) .fstring else .string_other;
            }
        }
        return .ident;
    }

    /// Scans to the closing quote of an ordinary string; the opening quote is
    /// already consumed. Triple-quoted strings are lexed as `string_other`.
    fn string(self: *Lexer, mode: StringMode, has_interpolation: *bool) Tag {
        const triple = self.peekByte(0) == '"' and self.peekByte(1) == '"';
        if (triple) self.pos += 2;
        while (self.pos < self.limit) {
            const b = self.text[self.pos];
            if (b == '"' and (!triple or (self.peekByte(1) == '"' and self.peekByte(2) == '"'))) {
                self.pos += if (triple) @as(u32, 3) else 1;
                return if (triple) .string_other else .string;
            }
            if (b == '\n' and !triple) return .invalid;
            if (mode != .raw and b == '\\' and self.pos + 1 < self.limit) {
                self.pos += 2;
                continue;
            }
            if (mode == .interpolated and b == '$' and self.peekByte(1) == '{') {
                has_interpolation.* = true;
                self.pos = self.interpolationEnd() orelse self.pos + 2;
                if (self.interpolation_limit_reached) {
                    self.pos = self.limit;
                    return .invalid;
                }
                continue;
            }
            self.pos += 1;
        }
        return .invalid;
    }

    fn interpolationEnd(self: *Lexer) ?u32 {
        if (self.interpolation_depth == 128) {
            self.interpolation_limit_reached = true;
            return null;
        }
        var scan = self.*;
        scan.pos += 2;
        scan.interpolation_depth += 1;
        var depth: u32 = 0;
        while (true) {
            const token = scan.next();
            if (scan.interpolation_limit_reached) {
                self.interpolation_limit_reached = true;
                return null;
            }
            switch (token.tag) {
                .eof => return null,
                .lparen, .lbracket, .lbrace => depth += 1,
                .rparen, .rbracket => depth -|= 1,
                .rbrace => {
                    if (depth == 0) return token.span.end;
                    depth -= 1;
                },
                .invalid => if (scan.text[token.span.start] == '"') return null,
                else => {},
            }
        }
    }

    fn fstringBody(self: *Lexer) Tag {
        const triple = self.peekByte(0) == '"' and self.peekByte(1) == '"';
        if (triple) self.pos += 2;
        var depth: u32 = 0;
        while (self.pos < self.limit) {
            const b = self.text[self.pos];
            if (b == '\n' and !triple and depth == 0) return .invalid;
            if (depth == 0) {
                if (b == '"') {
                    if (!triple or (self.peekByte(1) == '"' and self.peekByte(2) == '"')) {
                        self.pos += if (triple) 3 else 1;
                        return .fstring;
                    }
                }
                if (b == '\\' and self.pos + 1 < self.limit) {
                    self.pos += 2;
                    continue;
                }
                if (b == '{' and self.peekByte(1) == '{') {
                    self.pos += 2;
                    continue;
                }
                if (b == '}' and self.peekByte(1) == '}') {
                    self.pos += 2;
                    continue;
                }
                if (b == '{') depth = 1;
                self.pos += 1;
                continue;
            }
            switch (b) {
                '{' => depth += 1,
                '}' => depth -= 1,
                '"' => {
                    const quote = self.pos;
                    self.pos += 1;
                    var ignored_interpolation = false;
                    if (self.string(.interpolated, &ignored_interpolation) == .invalid) {
                        if (!triple or std.mem.startsWith(u8, self.text[quote..self.limit], "\"\"\"")) {
                            self.pos = quote + if (triple) @as(u32, 3) else 1;
                            return .fstring;
                        }
                        return .invalid;
                    }
                    continue;
                },
                else => {},
            }
            self.pos += 1;
        }
        return .invalid;
    }
};
