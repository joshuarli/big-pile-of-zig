// Bounded substitute for jcollie/zig-expect's zregex dependency.
//
// The donor builds patterns with zregex@bf487fb, whose JIT, Unicode folding
// and generated tables are a separate project. Conformance cases need a much
// smaller vocabulary, so this module keeps the API Session.zig uses and
// implements leftmost-first matching over bytes for literals, character
// classes, \w/\d/\s, anchors, numbered capture groups and the ?, * and +
// quantifiers. Alternation and Unicode case folding are not supported; the
// conformance cases do not use them, and an unsupported pattern is reported
// rather than silently mis-matched.

const std = @import("std");

const Allocator = std.mem.Allocator;

pub const RunError = error{ OutOfMemory, InvalidPattern };

pub const Span = struct {
    start: usize,
    end: usize,

    pub fn slice(self: Span, text: []const u8) []const u8 {
        return text[self.start..self.end];
    }
};

pub const Match = struct {
    spans: []Span,

    pub fn span(self: Match) Span {
        return self.spans[0];
    }

    pub fn group(self: Match, index: usize) ?Span {
        if (index >= self.spans.len) return null;
        const result = self.spans[index];
        if (result.start > result.end) return null;
        return result;
    }

    pub fn deinit(self: *Match, gpa: Allocator) void {
        gpa.free(self.spans);
        self.* = undefined;
    }
};

const Quantifier = enum { one, optional, star, plus };

const Atom = enum {
    literal,
    any,
    word,
    nonword,
    digit,
    nondigit,
    space,
    nonspace,
    carriage_return,
    newline,
    tab,
    beginning,
    ending,
    group_open,
    group_close,
    class,
};

const Token = struct {
    atom: Atom,
    quantifier: Quantifier = .one,
    literal: u8 = 0,
    group: usize = 0,
    class: [256]bool = std.mem.zeroes([256]bool),
};

pub const Regex = struct {
    tokens: []Token,
    groups: usize,

    pub fn compile(gpa: Allocator, pattern: []const u8) RunError!Regex {
        var tokens: std.ArrayList(Token) = .empty;
        errdefer tokens.deinit(gpa);
        var stack: [32]usize = undefined;
        var depth: usize = 0;
        var groups: usize = 0;
        var i: usize = 0;
        while (i < pattern.len) {
            var token: Token = undefined;
            const byte = pattern[i];
            i += 1;
            switch (byte) {
                '(' => {
                    if (depth >= stack.len) return error.InvalidPattern;
                    if (i < pattern.len and pattern[i] == '?') return error.InvalidPattern;
                    groups += 1;
                    stack[depth] = groups;
                    depth += 1;
                    token = .{ .atom = .group_open, .group = groups };
                },
                ')' => {
                    if (depth == 0) return error.InvalidPattern;
                    depth -= 1;
                    token = .{ .atom = .group_close, .group = stack[depth] };
                },
                '[' => {
                    token = .{ .atom = .class };
                    if (i < pattern.len and pattern[i] == '^') {
                        @memset(&token.class, true);
                        i += 1;
                    }
                    var closed = false;
                    while (i < pattern.len) {
                        if (pattern[i] == ']') {
                            i += 1;
                            closed = true;
                            break;
                        }
                        const lo = pattern[i];
                        i += 1;
                        if (i + 1 < pattern.len and pattern[i] == '-' and pattern[i + 1] != ']') {
                            i += 1;
                            const hi = pattern[i];
                            i += 1;
                            if (hi < lo) return error.InvalidPattern;
                            var c: usize = lo;
                            while (c <= hi) : (c += 1) token.class[c] = !token.class[c];
                        } else {
                            token.class[lo] = !token.class[lo];
                        }
                    }
                    if (!closed) return error.InvalidPattern;
                },
                '\\' => {
                    if (i >= pattern.len) return error.InvalidPattern;
                    const escaped = pattern[i];
                    i += 1;
                    token = switch (escaped) {
                        'w' => .{ .atom = .word },
                        'W' => .{ .atom = .nonword },
                        'd' => .{ .atom = .digit },
                        'D' => .{ .atom = .nondigit },
                        's' => .{ .atom = .space },
                        'S' => .{ .atom = .nonspace },
                        'r' => .{ .atom = .carriage_return },
                        'n' => .{ .atom = .newline },
                        't' => .{ .atom = .tab },
                        else => .{ .atom = .literal, .literal = escaped },
                    };
                },
                '.' => token = .{ .atom = .any },
                '^' => token = .{ .atom = .beginning },
                '$' => token = .{ .atom = .ending },
                '?', '*', '+', '|' => return error.InvalidPattern,
                else => token = .{ .atom = .literal, .literal = byte },
            }
            if (i < pattern.len) {
                switch (pattern[i]) {
                    '?' => {
                        token.quantifier = .optional;
                        i += 1;
                    },
                    '*' => {
                        token.quantifier = .star;
                        i += 1;
                    },
                    '+' => {
                        token.quantifier = .plus;
                        i += 1;
                    },
                    else => {},
                }
            }
            try tokens.append(gpa, token);
        }
        if (depth != 0) return error.InvalidPattern;
        return .{ .tokens = try tokens.toOwnedSlice(gpa), .groups = groups };
    }

    pub fn deinit(self: *Regex, gpa: Allocator) void {
        gpa.free(self.tokens);
        self.* = undefined;
    }

    pub fn find(self: Regex, gpa: Allocator, text: []const u8) RunError!?Match {
        var skipped: [32]Span = undefined;
        @memset(&skipped, .{ .start = 1, .end = 0 });
        var start: usize = 0;
        while (start <= text.len) : (start += 1) {
            var captures = skipped;
            const end = matchTokens(self.tokens, 0, text, start, &captures) orelse continue;
            const spans = try gpa.alloc(Span, self.groups + 1);
            errdefer gpa.free(spans);
            spans[0] = .{ .start = start, .end = end };
            var group: usize = 1;
            while (group <= self.groups) : (group += 1) spans[group] = captures[group - 1];
            return .{ .spans = spans };
        }
        return null;
    }
};

fn isWord(byte: u8) bool {
    return (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z') or
        (byte >= '0' and byte <= '9') or byte == '_';
}

fn accepts(token: Token, byte: u8) bool {
    return switch (token.atom) {
        .literal => token.literal == byte,
        .any => byte != '\n',
        .word => isWord(byte),
        .nonword => !isWord(byte),
        .digit => byte >= '0' and byte <= '9',
        .nondigit => !(byte >= '0' and byte <= '9'),
        .space => byte == ' ' or byte == '\t' or byte == '\n' or byte == '\r' or byte == 0x0b or byte == 0x0c,
        .nonspace => !(byte == ' ' or byte == '\t' or byte == '\n' or byte == '\r' or byte == 0x0b or byte == 0x0c),
        .carriage_return => byte == '\r',
        .newline => byte == '\n',
        .tab => byte == '\t',
        .class => token.class[byte],
        else => false,
    };
}

fn matchTokens(tokens: []const Token, index: usize, text: []const u8, pos: usize, captures: []Span) ?usize {
    if (index == tokens.len) return pos;
    const token = tokens[index];
    switch (token.atom) {
        .beginning => return if (pos == 0) matchTokens(tokens, index + 1, text, pos, captures) else null,
        .ending => return if (pos == text.len) matchTokens(tokens, index + 1, text, pos, captures) else null,
        .group_open => {
            if (token.group == 0 or token.group > captures.len) return null;
            captures[token.group - 1].start = pos;
            return matchTokens(tokens, index + 1, text, pos, captures);
        },
        .group_close => {
            if (token.group == 0 or token.group > captures.len) return null;
            captures[token.group - 1].end = pos;
            return matchTokens(tokens, index + 1, text, pos, captures);
        },
        else => {},
    }
    var maximum: usize = 0;
    while (pos + maximum < text.len and accepts(token, text[pos + maximum])) maximum += 1;
    const minimum: usize = switch (token.quantifier) {
        .one, .plus => 1,
        .optional, .star => 0,
    };
    if (maximum < minimum) return null;
    var count = maximum;
    while (true) {
        if (count >= minimum) {
            if (matchTokens(tokens, index + 1, text, pos + count, captures)) |end| return end;
        }
        if (count == 0) break;
        count -= 1;
    }
    return null;
}

test {
    const allocator = std.testing.allocator;
    var prompt = try Regex.compile(allocator, "user (\\w+) login: ");
    defer prompt.deinit(allocator);
    var result = (try prompt.find(allocator, "user jeff login: ")) orelse return error.TestExpectedMatch;
    defer result.deinit(allocator);
    try std.testing.expectEqualStrings("jeff", result.group(1).?.slice("user jeff login: "));

    var line = try Regex.compile(allocator, "(hello \\w+)\\r?\\n");
    defer line.deinit(allocator);
    var second = (try line.find(allocator, "hello there\r\n")) orelse return error.TestExpectedMatch;
    defer second.deinit(allocator);
    try std.testing.expectEqualStrings("hello there", second.group(1).?.slice("hello there\r\n"));

    var size = try Regex.compile(allocator, "(\\d+) (\\d+)");
    defer size.deinit(allocator);
    var third = (try size.find(allocator, "24 80\r\n")) orelse return error.TestExpectedMatch;
    defer third.deinit(allocator);
    try std.testing.expectEqualStrings("24", third.group(1).?.slice("24 80\r\n"));
    try std.testing.expectEqualStrings("80", third.group(2).?.slice("24 80\r\n"));

    try std.testing.expectError(error.InvalidPattern, Regex.compile(allocator, "a|b"));
}
