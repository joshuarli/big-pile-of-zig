const std = @import("std");
const regex = @import("regex");
const regex_literal = @This();

/// Look-around never reaches the linear engine; the option stops it from
/// taking an escaped parenthesis for one.
const options: regex.Options = .{ .python_classes = true, .lookaround = true };

/// A compiled pattern with the memory its searches use. A pattern with
/// look-around or a backreference backtracks, and its searches can give up;
/// other patterns are searched in linear time.
pub const Search = union(enum) {
    linear: struct { compiled: regex.Regex, cache: regex.Cache },
    backtracking: struct { compiled: regex.Backtrack, cache: regex.Backtrack.Cache },

    pub const Error = regex.SearchError || regex.Backtrack.SearchError;

    pub fn compile(gpa: std.mem.Allocator, pattern: []const u8) regex.CompileError!Search {
        var message: []const u8 = "";
        if (regex.Backtrack.suspects(pattern)) if (try regex.Backtrack.compile(gpa, pattern, &message)) |program| return backtrack(gpa, program);
        var compiled = regex.Regex.compile(gpa, pattern, options) catch |err| compiled: {
            if (err == error.OutOfMemory) return err;
            const unspaced = try regex.Backtrack.unspaced(gpa, pattern) orelse return err;
            defer gpa.free(unspaced);
            break :compiled try regex.Regex.compile(gpa, unspaced, options);
        };
        errdefer compiled.deinit();
        const cache = try compiled.cache(gpa);
        return .{ .linear = .{ .compiled = compiled, .cache = cache } };
    }

    fn backtrack(gpa: std.mem.Allocator, program: regex.Backtrack) std.mem.Allocator.Error!Search {
        var compiled = program;
        errdefer compiled.deinit();
        const cache = try regex.Backtrack.Cache.init(gpa, &compiled);
        return .{ .backtracking = .{ .compiled = compiled, .cache = cache } };
    }

    pub fn deinit(self: *Search) void {
        switch (self.*) {
            inline else => |*engine| {
                engine.cache.deinit();
                engine.compiled.deinit();
            },
        }
        self.* = undefined;
    }

    pub fn captureCount(self: *const Search) usize {
        return switch (self.*) {
            inline else => |*engine| engine.compiled.captureCount(),
        };
    }

    pub fn isMatch(self: *Search, text: []const u8) Error!bool {
        return switch (self.*) {
            .linear => |*engine| engine.compiled.isMatch(&engine.cache, text),
            .backtracking => |*engine| engine.compiled.search(&engine.cache, text, 0),
        };
    }

    pub fn captures(self: *Search, text: []const u8, groups: []?regex.Span) Error!bool {
        switch (self.*) {
            .linear => |*engine| return engine.compiled.captures(&engine.cache, text, groups),
            .backtracking => |*engine| {
                if (!try engine.compiled.search(&engine.cache, text, 0)) return false;
                for (groups, 0..) |*slot, index| slot.* = engine.cache.group(index);
                return true;
            },
        }
    }

    pub fn replace(self: *Search, writer: *std.Io.Writer, text: []const u8, template: []const u8, groups: []?regex.Span) (Error || std.Io.Writer.Error)!void {
        switch (self.*) {
            .linear => |*engine| _ = try engine.compiled.replace(&engine.cache, writer, text, template, groups, null),
            .backtracking => |*engine| try engine.compiled.replace(&engine.cache, writer, text, template),
        }
    }

    pub const Matches = union(enum) {
        linear: regex.Matches,
        backtracking: regex.Backtrack.Matches,

        pub fn next(self: *Matches) Error!?regex.Span {
            return switch (self.*) {
                inline else => |*all| all.next(),
            };
        }
    };

    pub fn findAll(self: *Search, text: []const u8) Matches {
        return switch (self.*) {
            .linear => |*engine| .{ .linear = engine.compiled.findAll(&engine.cache, text) },
            .backtracking => |*engine| .{ .backtracking = .{ .program = &engine.compiled, .cache = &engine.cache, .haystack = text } },
        };
    }
};

pub fn refusal(gpa: std.mem.Allocator, pattern: []const u8) std.mem.Allocator.Error!?[]const u8 {
    return regex.Backtrack.refusal(gpa, pattern);
}

/// Anchored greedy scalar prefix and remainder, without a search cache.
pub fn prefixCaptures(pattern: []const u8, input: []const u8, out: *[3]?regex.Span) ?bool {
    if (pattern.len < "^([0-9]+)(.*)$".len or pattern[0] != '^' or !std.mem.endsWith(u8, pattern, ")(.*)$")) return null;
    const groups_end = pattern.len - ")(.*)$".len;
    const open = std.mem.indexOfScalar(u8, pattern[0..groups_end], '(') orelse return null;
    const literal = pattern[1..open];
    for (literal) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return null;
    }
    const range = pattern[open + 1 .. groups_end];
    if (range.len != 6 or range[0] != '[' or range[2] != '-' or range[4] != ']' or (range[5] != '+' and range[5] != '*')) return null;
    if (!std.ascii.isAlphanumeric(range[1]) or !std.ascii.isAlphanumeric(range[3]) or range[1] > range[3]) return null;
    if (!std.mem.startsWith(u8, input, literal)) return false;
    if (!std.unicode.utf8ValidateSlice(input)) return null;
    const start = literal.len;
    var end = start;
    while (end < input.len and input[end] >= range[1] and input[end] <= range[3]) : (end += 1) {}
    if ((end == start and range[5] == '+') or std.mem.indexOfScalarPos(u8, input, end, '\n') != null) return false;
    out.* = .{ .{ .start = 0, .end = input.len }, .{ .start = start, .end = end }, .{ .start = end, .end = input.len } };
    return true;
}

pub const Validity = enum { valid, unsupported, unclosed_class, invalid_hex_scalar };

const Atom = struct { end: usize, base_end: usize, quantifier: u8, minimum: u16 = 0, maximum: ?u16 = null };
const Character = struct { end: usize, value: u21 };

fn character(pattern: []const u8, start: usize) ?Character {
    if (start >= pattern.len) return null;
    const length = std.unicode.utf8ByteSequenceLength(pattern[start]) catch return null;
    if (start + length > pattern.len) return null;
    const value = std.unicode.utf8Decode(pattern[start .. start + length]) catch return null;
    return .{ .end = start + length, .value = value };
}

const ClassRange = struct { first: u21, last: u21 };
const ClassError = error{ Unsupported, Unclosed, InvalidHexScalar };
const Class = struct {
    pattern: []const u8,
    pos: usize,
    negated: bool,
    count: usize = 0,

    fn init(pattern: []const u8, start: usize) Class {
        var pos = start + 1;
        const negated = pos < pattern.len and pattern[pos] == '^';
        if (negated) pos += 1;
        return .{ .pattern = pattern, .pos = pos, .negated = negated };
    }

    fn scalar(self: *Class) ClassError!u21 {
        if (self.pos >= self.pattern.len) return error.Unclosed;
        const c = self.pattern[self.pos];
        if (c == '[' or c == ']') return error.Unsupported;
        if (c != '\\') {
            const ch = character(self.pattern, self.pos) orelse return error.Unsupported;
            self.pos = ch.end;
            return ch.value;
        }
        self.pos += 1;
        if (self.pos >= self.pattern.len) return error.Unclosed;
        const escaped = self.pattern[self.pos];
        self.pos += 1;
        return switch (escaped) {
            'n' => '\n',
            'r' => '\r',
            't' => '\t',
            'x' => blk: {
                if (self.pos < self.pattern.len and self.pattern[self.pos] == '{') break :blk try self.bracedHex();
                if (self.pattern.len - self.pos < 2) return error.Unsupported;
                if (!std.ascii.isHex(self.pattern[self.pos]) or !std.ascii.isHex(self.pattern[self.pos + 1])) return error.Unsupported;
                const value = std.fmt.parseInt(u8, self.pattern[self.pos .. self.pos + 2], 16) catch return error.Unsupported;
                self.pos += 2;
                break :blk value;
            },
            else => if (std.mem.indexOfScalar(u8, "\\.[](){}*+?|^$-&~", escaped) != null) escaped else error.Unsupported,
        };
    }

    fn bracedHex(self: *Class) ClassError!u21 {
        const start = self.pos + 1;
        const end = std.mem.indexOfScalarPos(u8, self.pattern, start, '}') orelse return error.Unsupported;
        const digits = self.pattern[start..end];
        if (digits.len == 0) return error.Unsupported;
        for (digits) |digit| if (!std.ascii.isHex(digit)) return error.Unsupported;
        const value = std.fmt.parseInt(u21, digits, 16) catch return error.InvalidHexScalar;
        if (!std.unicode.utf8ValidCodepoint(value)) return error.InvalidHexScalar;
        self.pos = end + 1;
        return value;
    }

    fn next(self: *Class) ClassError!?ClassRange {
        if (self.pos >= self.pattern.len) return error.Unclosed;
        if (self.pattern[self.pos] == ']') {
            if (self.count == 0) return error.Unsupported;
            self.pos += 1;
            return null;
        }
        if (self.pos + 1 < self.pattern.len and
            (self.pattern[self.pos] == '&' or self.pattern[self.pos] == '~' or self.pattern[self.pos] == '-') and
            self.pattern[self.pos + 1] == self.pattern[self.pos]) return error.Unsupported;
        const first = try self.scalar();
        var last = first;
        if (self.pos < self.pattern.len and self.pattern[self.pos] == '-' and
            self.pos + 1 < self.pattern.len and self.pattern[self.pos + 1] != ']') {
            if (self.pattern[self.pos + 1] == '-') return error.Unsupported;
            self.pos += 1;
            if (self.pos + 1 < self.pattern.len and
                (self.pattern[self.pos] == '&' or self.pattern[self.pos] == '~' or self.pattern[self.pos] == '-') and
                self.pattern[self.pos + 1] == self.pattern[self.pos]) return error.Unsupported;
            last = try self.scalar();
            if (last < first) return error.Unsupported;
        }
        self.count += 1;
        return .{ .first = first, .last = last };
    }
};

fn classEnd(pattern: []const u8, start: usize) ClassError!usize {
    var class = Class.init(pattern, start);
    while (try class.next()) |_| {}
    return class.pos;
}

fn atom(pattern: []const u8, start: usize) ?Atom {
    if (start >= pattern.len) return null;
    var end = start + 1;
    const c = pattern[start];
    if (c == '[') {
        end = classEnd(pattern, start) catch return null;
    } else if (c == '\\') {
        if (end >= pattern.len or std.mem.indexOfScalar(u8, "\\.[](){}*+?|^$-nrt", pattern[end]) == null) return null;
        end += 1;
    } else if (c >= 128) {
        const length = std.unicode.utf8ByteSequenceLength(c) catch return null;
        if (start + length > pattern.len or !std.unicode.utf8ValidateSlice(pattern[start .. start + length])) return null;
        end = start + length;
    } else if (std.mem.indexOfScalar(u8, "[]()|{}*+?^$", c) != null) return null;
    const base_end = end;
    if (end < pattern.len and pattern[end] == '{') {
        end += 1;
        const lower_start = end;
        while (end < pattern.len and std.ascii.isDigit(pattern[end])) : (end += 1) {}
        if (end == lower_start) return null;
        const minimum = std.fmt.parseInt(u16, pattern[lower_start..end], 10) catch return null;
        var maximum: ?u16 = minimum;
        if (end < pattern.len and pattern[end] == ',') {
            end += 1;
            const upper_start = end;
            while (end < pattern.len and std.ascii.isDigit(pattern[end])) : (end += 1) {}
            maximum = if (end == upper_start) null else std.fmt.parseInt(u16, pattern[upper_start..end], 10) catch return null;
        }
        if (end == pattern.len or pattern[end] != '}' or minimum > 256 or (maximum != null and (maximum.? < minimum or maximum.? > 256))) return null;
        return .{ .end = end + 1, .base_end = base_end, .quantifier = '{', .minimum = minimum, .maximum = maximum };
    }
    const quantifier: u8 = if (end < pattern.len and std.mem.indexOfScalar(u8, "*+?", pattern[end]) != null) pattern[end] else 0;
    return .{ .end = end + @intFromBool(quantifier != 0), .base_end = base_end, .quantifier = quantifier };
}

fn alternativeEnd(pattern: []const u8, start: usize) usize {
    var in_class = false;
    var depth: usize = 0;
    var i = start;
    while (i < pattern.len) : (i += 1) {
        if (pattern[i] == '\\') {
            if (i + 1 < pattern.len) i += 1;
        } else if (pattern[i] == '[') {
            in_class = true;
        } else if (pattern[i] == ']') {
            in_class = false;
        } else if (!in_class and pattern[i] == '(') {
            depth += 1;
        } else if (!in_class and pattern[i] == ')' and depth != 0) {
            depth -= 1;
        } else if (pattern[i] == '|' and !in_class and depth == 0) return i;
    }
    return pattern.len;
}

const Group = struct { open: usize, close: usize };

fn group(pattern: []const u8) ?Group {
    var open: ?usize = null;
    var close: ?usize = null;
    var in_class = false;
    var i: usize = 0;
    while (i < pattern.len) : (i += 1) {
        if (pattern[i] == '\\') {
            if (i + 1 < pattern.len) i += 1;
        } else if (pattern[i] == '[') {
            in_class = true;
        } else if (pattern[i] == ']') {
            in_class = false;
        } else if (!in_class and pattern[i] == '(') {
            if (open != null) return null;
            open = i;
        } else if (!in_class and pattern[i] == ')') {
            if (open == null or close != null) return null;
            close = i;
        }
    }
    return if (open != null and close != null) .{ .open = open.?, .close = close.? } else null;
}

pub fn validate(gpa: std.mem.Allocator, pattern: []const u8) error{OutOfMemory}!Validity {
    const legacy = validateLegacy(pattern);
    if (legacy != .unsupported) return legacy;
    if (try refusal(gpa, pattern) != null) return .unsupported;
    return if (try runs(gpa, pattern)) .valid else .unsupported;
}

/// Whether one of the two engines can search with a pattern that regex-lite
/// accepts.
fn runs(gpa: std.mem.Allocator, pattern: []const u8) std.mem.Allocator.Error!bool {
    var message: []const u8 = "";
    if (regex.Backtrack.suspects(pattern)) if (regex.Backtrack.compile(gpa, pattern, &message) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Invalid => return false,
    }) |program| {
        var compiled = program;
        compiled.deinit();
        return true;
    };
    if (try linearRuns(gpa, pattern)) return true;
    const unspaced = try regex.Backtrack.unspaced(gpa, pattern) orelse return false;
    defer gpa.free(unspaced);
    const respelled = try linearRuns(gpa, unspaced);
    return respelled;
}

fn linearRuns(gpa: std.mem.Allocator, pattern: []const u8) std.mem.Allocator.Error!bool {
    regex.Regex.check(gpa, pattern, options) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Invalid, error.Unsupported, error.TooLarge => return false,
    };
    return true;
}

/// Validates patterns, each valid one once: validity depends on the pattern's bytes alone, and a
/// program repeats the same pattern at many sites. `gpa` holds scratch and the set, until `deinit`.
pub const Patterns = struct {
    gpa: std.mem.Allocator,
    scratch: std.heap.ArenaAllocator,
    valid: std.StringHashMapUnmanaged(void) = .empty,

    pub fn init(gpa: std.mem.Allocator) Patterns {
        return .{ .gpa = gpa, .scratch = .init(gpa) };
    }

    pub fn deinit(self: *Patterns) void {
        self.valid.deinit(self.gpa);
        self.scratch.deinit();
        self.* = undefined;
    }

    /// The set keeps `pattern` itself, which must outlive it.
    pub fn validate(self: *Patterns, pattern: []const u8) error{OutOfMemory}!Validity {
        if (self.valid.contains(pattern)) return .valid;
        defer _ = self.scratch.reset(.{ .retain_with_limit = 1 << 20 });
        const validity = try regex_literal.validate(self.scratch.allocator(), pattern);
        if (validity == .valid) try self.valid.put(self.gpa, pattern, {});
        return validity;
    }
};

fn validateLegacy(pattern: []const u8) Validity {
    var start: usize = 0;
    while (true) {
        const end = alternativeEnd(pattern, start);
        const validity = validateGroupedAlternative(pattern[start..end]);
        if (validity != .valid) return validity;
        if (end == pattern.len) return .valid;
        start = end + 1;
    }
}

fn validateGroupedAlternative(pattern: []const u8) Validity {
    const g = group(pattern) orelse return validateAlternative(pattern);
    const prefix = pattern[0..g.open];
    const suffix = pattern[g.close + 1 ..];
    if (std.mem.endsWith(u8, prefix, "$") or std.mem.startsWith(u8, suffix, "^")) return .unsupported;
    const before = validateAlternative(prefix);
    if (before != .valid) return before;
    const after = validateAlternative(suffix);
    if (after != .valid) return after;
    const contents = pattern[g.open + 1 .. g.close];
    var start: usize = 0;
    while (true) {
        const end = alternativeEnd(contents, start);
        const branch = contents[start..end];
        if (std.mem.startsWith(u8, branch, "^") or std.mem.endsWith(u8, branch, "$")) return .unsupported;
        const validity = validateAlternative(branch);
        if (validity != .valid) return validity;
        if (end == contents.len) return .valid;
        start = end + 1;
    }
}

fn validateAlternative(pattern: []const u8) Validity {
    const start: usize = @intFromBool(pattern.len != 0 and pattern[0] == '^');
    const end = pattern.len - @intFromBool(pattern.len > start and pattern[pattern.len - 1] == '$');
    const body = pattern[0..end];
    var i = start;
    while (i < body.len) {
        if (body[i] == '[') {
            _ = classEnd(body, i) catch |err| return switch (err) {
                error.Unclosed => .unclosed_class,
                error.Unsupported => .unsupported,
                error.InvalidHexScalar => .invalid_hex_scalar,
            };
        }
        const a = atom(body, i) orelse return .unsupported;
        i = a.end;
    }
    return .valid;
}

fn accepts(pattern: []const u8, start: usize, value: u21) bool {
    if (pattern[start] == '.') return value != '\n';
    if (pattern[start] == '\\') {
        const escaped: u21 = switch (pattern[start + 1]) { 'n' => '\n', 'r' => '\r', 't' => '\t', else => pattern[start + 1] };
        return escaped == value;
    }
    if (pattern[start] >= 128) {
        const length = std.unicode.utf8ByteSequenceLength(pattern[start]) catch unreachable;
        return (std.unicode.utf8Decode(pattern[start .. start + length]) catch unreachable) == value;
    }
    if (pattern[start] != '[') return pattern[start] == value;
    var class = Class.init(pattern, start);
    var found = false;
    while (class.next() catch unreachable) |range| {
        if (range.first <= value and value <= range.last) found = true;
    }
    return if (class.negated) !found else found;
}

/// Preserve scalar matching for patterns the ASCII-class engine cannot compile.
pub fn matchesLegacy(allocator: std.mem.Allocator, pattern: []const u8, input: []const u8) error{OutOfMemory}!?bool {
    if (validateLegacy(pattern) != .valid) return null;
    var start: usize = 0;
    while (true) {
        const end = alternativeEnd(pattern, start);
        if (try matchAlternative(allocator, pattern[start..end], input)) return true;
        if (end == pattern.len) return false;
        start = end + 1;
    }
}

fn matchAlternative(allocator: std.mem.Allocator, pattern: []const u8, input: []const u8) error{OutOfMemory}!bool {
    if (group(pattern)) |g| {
        const contents = pattern[g.open + 1 .. g.close];
        var start: usize = 0;
        while (true) {
            const end = alternativeEnd(contents, start);
            var expanded_group: std.ArrayList(u8) = .empty;
            defer expanded_group.deinit(allocator);
            try expanded_group.appendSlice(allocator, pattern[0..g.open]);
            try expanded_group.appendSlice(allocator, contents[start..end]);
            try expanded_group.appendSlice(allocator, pattern[g.close + 1 ..]);
            if (try matchAlternative(allocator, expanded_group.items, input)) return true;
            if (end == contents.len) return false;
            start = end + 1;
        }
    }
    const anchored = pattern.len != 0 and pattern[0] == '^';
    const start: usize = @intFromBool(anchored);
    const end_anchored = pattern.len > start and pattern[pattern.len - 1] == '$';
    const end = pattern.len - @intFromBool(end_anchored);
    var expanded: std.ArrayList(u8) = .empty;
    defer expanded.deinit(allocator);
    if (anchored) try expanded.append(allocator, '^');
    var at = start;
    while (at < end) {
        const a = atom(pattern[0..end], at).?;
        if (a.quantifier == '{') {
            for (0..a.minimum) |_| try expanded.appendSlice(allocator, pattern[at..a.base_end]);
            if (a.maximum) |maximum| {
                for (a.minimum..maximum) |_| {
                    try expanded.appendSlice(allocator, pattern[at..a.base_end]);
                    try expanded.append(allocator, '?');
                }
            } else {
                try expanded.appendSlice(allocator, pattern[at..a.base_end]);
                try expanded.append(allocator, '*');
            }
        } else try expanded.appendSlice(allocator, pattern[at..a.end]);
        at = a.end;
    }
    const body = expanded.items;
    const match_end = body.len;
    var current = try allocator.alloc(bool, match_end + 1);
    defer allocator.free(current);
    var next = try allocator.alloc(bool, match_end + 1);
    defer allocator.free(next);
    @memset(current, false);
    current[start] = true;
    var chars = (std.unicode.Utf8View.init(input) catch unreachable).iterator();
    while (true) {
        const value = chars.nextCodepoint();
        if (!anchored) current[start] = true;
        var i = start;
        while (i < match_end) {
            const a = atom(body, i).?;
            if (current[i] and (a.quantifier == '*' or a.quantifier == '?')) current[a.end] = true;
            i = a.end;
        }
        if (current[match_end] and (!end_anchored or value == null)) return true;
        if (value == null) break;
        @memset(next, false);
        i = start;
        while (i < match_end) {
            const a = atom(body, i).?;
            if (current[i] and accepts(body, i, value.?)) {
                next[a.end] = true;
                if (a.quantifier == '*' or a.quantifier == '+') next[i] = true;
            }
            i = a.end;
        }
        const old = current;
        current = next;
        next = old;
    }
    return false;
}

test "character class ranges refuse unsupported operations and malformed patterns" {
    for ([_][]const u8{ "[a&&b]", "[a~~b]", "[a--b]", "[!--b]", "[!-&&]", "[!-~~]", "[[ab]]", "[z-a]", "[\\xzz]", "[\\x+a]", "[\\d]" }) |pattern| {
        try std.testing.expectEqual(Validity.unsupported, validateLegacy(pattern));
    }
    try std.testing.expectEqual(Validity.unclosed_class, validateLegacy("[a\\]"));
    try std.testing.expectEqual(Validity.valid, validateLegacy("[\\]~#-]"));
}
