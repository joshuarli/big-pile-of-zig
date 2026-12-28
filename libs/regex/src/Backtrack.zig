//! Look-around and backreferences by backtracking, as XSH's vendored
//! regex-lite does it: the same syntax, the same preference order and the
//! same limit on the work one search may do.
//!
//! The linear engine cannot run a reference to an unbounded group. Here the
//! pattern's automaton is walked depth first, so a search can take
//! exponential time and gives up with `error.BacktrackLimit`.

const std = @import("std");
const spectra = @import("spectra");
const Allocator = std.mem.Allocator;

const Backtrack = @This();

pub const Span = spectra.Regex.Span;
pub const SearchError = error{ OutOfMemory, BacktrackLimit };

arena: std.heap.ArenaAllocator,
states: []const State,
start: u32,
anchored: bool,
/// The name of each group, the whole match first.
groups: []const ?[]const u8,

const base_steps: u64 = 1_000_000;
const steps_per_byte: u64 = 200;
const nest_limit = 50;
const size_limit = 10 << 20;
/// What regex-lite counts for one state against its size limit.
const state_size = 32;
/// The same for a group's name and for a class with `\w`, `\d` or `\s`.
const group_size = 16;
const set_size = 56;

/// Whether `pattern` may hold look-around or a backreference. Only such
/// patterns need this engine.
pub fn suspects(pattern: []const u8) bool {
    var i: usize = 0;
    while (i < pattern.len) : (i += 1) {
        const rest = pattern[i..];
        if (rest[0] == '\\') {
            if (rest.len > 1 and std.ascii.isDigit(rest[1])) return true;
            i += 1;
        } else for ([_][]const u8{ "(?=", "(?!", "(?<=", "(?<!", "(?P=" }) |head| {
            if (std.mem.startsWith(u8, rest, head)) return true;
        }
        // Under `x`, spaces may stand between the parenthesis and the `?`.
        if (rest[0] == '?' and rest.len > 1 and (rest[1] == '=' or rest[1] == '!' or rest[1] == '<')) return true;
    }
    return false;
}

/// Compiles a pattern with look-around or a backreference. Null: it has
/// neither. `message` receives regex-lite's words with `error.Invalid`.
pub fn compile(gpa: Allocator, pattern: []const u8, message: *[]const u8) error{ OutOfMemory, Invalid }!?Backtrack {
    return build(gpa, pattern, message, .backtracking);
}

/// Why regex-lite refuses `pattern`, with or without look-around, in its own
/// words. Null: it accepts the pattern.
pub fn refusal(gpa: Allocator, pattern: []const u8) Allocator.Error!?[]const u8 {
    var message: []const u8 = "";
    var program = build(gpa, pattern, &message, .any) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Invalid => return message,
    };
    program.?.deinit();
    return null;
}

/// `pattern` without the spaces that regex-lite allows inside a counted
/// repetition, as in `a{1, 2}`. Null: it has none, or regex-lite refuses it.
/// The caller owns the result.
pub fn unspaced(gpa: Allocator, pattern: []const u8) Allocator.Error!?[]u8 {
    if (!std.unicode.utf8ValidateSlice(pattern)) return null;
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    var message: []const u8 = "";
    var parser: Parser = .{ .arena = scratch.allocator(), .pattern = pattern, .message = &message };
    _ = parser.parse() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Refused => return null,
    };
    var output: std.ArrayList(u8) = .empty;
    errdefer output.deinit(gpa);
    var last: usize = 0;
    for (parser.counts.items) |count| {
        try output.appendSlice(gpa, pattern[last..count.start]);
        for (pattern[count.start..count.end]) |byte| {
            if (std.ascii.isDigit(byte) or byte == ',') try output.append(gpa, byte);
        }
        last = count.end;
    }
    try output.appendSlice(gpa, pattern[last..]);
    if (output.items.len == pattern.len) {
        output.deinit(gpa);
        return null;
    }
    const result = try output.toOwnedSlice(gpa);
    return result;
}

fn build(gpa: Allocator, pattern: []const u8, refused: *[]const u8, wanted: enum { backtracking, any }) error{ OutOfMemory, Invalid }!?Backtrack {
    if (!std.unicode.utf8ValidateSlice(pattern)) {
        refused.* = "invalid UTF-8";
        return error.Invalid;
    }
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    var parser: Parser = .{ .arena = scratch.allocator(), .pattern = pattern, .message = refused };
    const hir = parser.parse() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Refused => return error.Invalid,
    };
    if (wanted == .backtracking and !parser.backtracks) return null;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    var compiler: Compiler = .{ .arena = arena.allocator(), .message = refused };
    const start = compiler.program(hir) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Refused => return error.Invalid,
    };
    return .{
        .states = compiler.states.items,
        .start = start,
        .anchored = hir.anchored,
        .groups = compiler.groups.items,
        .arena = arena,
    };
}

pub fn deinit(self: *Backtrack) void {
    self.arena.deinit();
    self.* = undefined;
}

pub fn captureCount(self: *const Backtrack) usize {
    return self.groups.len;
}

/// What a search needs. One cache serves one search at a time.
pub const Cache = struct {
    gpa: Allocator,
    slots: []?usize,
    entered: []usize,
    stack: std.ArrayList(Frame) = .empty,
    steps: u64 = 0,

    pub fn init(gpa: Allocator, program: *const Backtrack) Allocator.Error!Cache {
        const slots = try gpa.alloc(?usize, program.groups.len * 2);
        errdefer gpa.free(slots);
        return .{ .gpa = gpa, .slots = slots, .entered = try gpa.alloc(usize, program.states.len) };
    }

    pub fn deinit(self: *Cache) void {
        self.gpa.free(self.slots);
        self.gpa.free(self.entered);
        self.stack.deinit(self.gpa);
        self.* = undefined;
    }

    /// Null for a group that took no part, or that `{0}` left out.
    pub fn group(self: *const Cache, index: usize) ?Span {
        if (index * 2 >= self.slots.len) return null;
        const start = self.slots[index * 2] orelse return null;
        const end = self.slots[index * 2 + 1] orelse return null;
        return .{ .start = start, .end = end };
    }
};

/// The leftmost match at or after `at`, its groups in the cache.
pub fn search(self: *const Backtrack, cache: *Cache, haystack: []const u8, at: usize) SearchError!bool {
    @memset(cache.slots, null);
    @memset(cache.entered, not_entered);
    cache.stack.clearRetainingCapacity();
    // A long search's stack is not worth keeping for the next one.
    defer if (cache.stack.capacity > kept_frames) cache.stack.clearAndFree(cache.gpa);
    cache.steps = base_steps +| steps_per_byte *| @as(u64, haystack.len);
    var walk: Walk = .{ .states = self.states, .haystack = haystack, .cache = cache };
    var start = at;
    while (start <= haystack.len) {
        if (self.anchored and start > 0) break;
        if (try walk.run(self.start, start)) return true;
        start += @max(1, scalarAt(haystack, start).len);
    }
    return false;
}

/// Every match in turn. An empty match never touches the one before it.
pub const Matches = struct {
    program: *const Backtrack,
    cache: *Cache,
    haystack: []const u8,
    at: usize = 0,
    last_end: ?usize = null,

    pub fn next(self: *Matches) SearchError!?Span {
        if (self.at > self.haystack.len or !try self.program.search(self.cache, self.haystack, self.at)) return null;
        var found = self.cache.group(0).?;
        if (found.start >= found.end and self.last_end == found.end) {
            self.at += @max(1, scalarAt(self.haystack, self.at).len);
            if (self.at > self.haystack.len or !try self.program.search(self.cache, self.haystack, self.at)) return null;
            found = self.cache.group(0).?;
        }
        self.at = found.end;
        self.last_end = found.end;
        return found;
    }
};

/// Writes `haystack` with every match replaced by the expanded template.
pub fn replace(self: *const Backtrack, cache: *Cache, writer: *std.Io.Writer, haystack: []const u8, template: []const u8) (SearchError || std.Io.Writer.Error)!void {
    var matches: Matches = .{ .program = self, .cache = cache, .haystack = haystack };
    var last: usize = 0;
    while (try matches.next()) |found| {
        try writer.writeAll(haystack[last..found.start]);
        try self.expand(cache, writer, haystack, template);
        last = found.end;
    }
    try writer.writeAll(haystack[last..]);
}

fn expand(self: *const Backtrack, cache: *const Cache, writer: *std.Io.Writer, haystack: []const u8, template: []const u8) std.Io.Writer.Error!void {
    var i: usize = 0;
    while (std.mem.findScalarPos(u8, template, i, '$')) |dollar| {
        try writer.writeAll(template[i..dollar]);
        const rest = template[dollar + 1 ..];
        if (std.mem.startsWith(u8, rest, "$")) {
            try writer.writeByte('$');
            i = dollar + 2;
            continue;
        }
        const name, const length = reference: {
            if (std.mem.startsWith(u8, rest, "{")) {
                const close = std.mem.findScalar(u8, rest, '}') orelse break :reference .{ "", @as(usize, 0) };
                break :reference .{ rest[1..close], close + 1 };
            }
            var end: usize = 0;
            while (end < rest.len and (std.ascii.isAlphanumeric(rest[end]) or rest[end] == '_')) end += 1;
            break :reference .{ rest[0..end], end };
        };
        if (length == 0) {
            try writer.writeByte('$');
            i = dollar + 1;
            continue;
        }
        const index: ?usize = decimal(name) orelse for (self.groups, 0..) |known, index| {
            if (known) |text| if (std.mem.eql(u8, text, name)) break index;
        } else null;
        if (index) |group| if (group < self.groups.len) if (cache.group(group)) |span| try writer.writeAll(haystack[span.start..span.end]);
        i = dollar + 1 + length;
    }
    try writer.writeAll(template[i..]);
}

fn decimal(text: []const u8) ?usize {
    const digits = if (std.mem.startsWith(u8, text, "+")) text[1..] else text;
    if (digits.len == 0) return null;
    for (digits) |c| if (!std.ascii.isDigit(c)) return null;
    return std.fmt.parseInt(usize, digits, 10) catch null;
}

const Scalar = struct { value: u21, len: usize };

/// The scalar at `at`, or a length of zero at the end.
fn scalarAt(haystack: []const u8, at: usize) Scalar {
    if (at >= haystack.len) return .{ .value = 0xfffd, .len = 0 };
    const first = haystack[at];
    if (first < 0x80) return .{ .value = first, .len = 1 };
    const lossy: Scalar = .{ .value = 0xfffd, .len = 1 };
    const len = std.unicode.utf8ByteSequenceLength(first) catch return lossy;
    if (at + len > haystack.len) return lossy;
    // The first byte has already selected (and the bounds check admitted)
    // exactly one of the length-specific decoders.
    const bytes = haystack[at..];
    const value = switch (len) {
        2 => std.unicode.utf8Decode2(bytes[0..2].*) catch return lossy,
        3 => std.unicode.utf8Decode3(bytes[0..3].*) catch return lossy,
        4 => std.unicode.utf8Decode4(bytes[0..4].*) catch return lossy,
        else => unreachable,
    };
    return .{ .value = value, .len = len };
}

test "scalar decoding preserves valid widths and one-byte lossy progress" {
    try std.testing.expectEqual(Scalar{ .value = 'x', .len = 1 }, scalarAt("x", 0));
    try std.testing.expectEqual(Scalar{ .value = 0xa2, .len = 2 }, scalarAt("\xc2\xa2", 0));
    try std.testing.expectEqual(Scalar{ .value = 0x20ac, .len = 3 }, scalarAt("\xe2\x82\xac", 0));
    try std.testing.expectEqual(Scalar{ .value = 0x1f600, .len = 4 }, scalarAt("\xf0\x9f\x98\x80", 0));
    try std.testing.expectEqual(Scalar{ .value = 0xa2, .len = 2 }, scalarAt("x\xc2\xa2", 1));
    try std.testing.expectEqual(Scalar{ .value = 0xfffd, .len = 0 }, scalarAt("x", 1));

    const lossy: Scalar = .{ .value = 0xfffd, .len = 1 };
    for ([_][]const u8{
        "\x80", // invalid start
        "\xc2A", // non-continuation
        "\xc0\x80", // overlong
        "\xed\xa0\x80", // surrogate
        "\xf4\x90\x80\x80", // too large
        "\xe2\x82", // truncated
    }) |bytes| try std.testing.expectEqual(lossy, scalarAt(bytes, 0));
    try std.testing.expectEqual(lossy, scalarAt("\xc2\xa2", 1));
}

const kept_frames = 1 << 12;
const not_entered = std.math.maxInt(usize);

const Frame = union(enum) {
    explore: struct { state: u32, at: usize },
    restore_slot: struct { slot: u32, offset: ?usize },
    restore_entered: struct { state: u32, at: usize },
};

const Walk = struct {
    states: []const State,
    haystack: []const u8,
    cache: *Cache,

    /// Whether the program from `state` matches at `at`. The frames that a
    /// match leaves on the stack are the choices it did not try.
    fn run(self: *Walk, state: u32, at: usize) SearchError!bool {
        const cache = self.cache;
        const base = cache.stack.items.len;
        try self.push(.{ .explore = .{ .state = state, .at = at } });
        while (cache.stack.items.len > base) switch (cache.stack.pop().?) {
            .restore_slot => |frame| cache.slots[frame.slot] = frame.offset,
            .restore_entered => |frame| cache.entered[frame.state] = frame.at,
            .explore => |frame| if (try self.follow(frame.state, frame.at)) return true,
        };
        return false;
    }

    fn push(self: *Walk, frame: Frame) Allocator.Error!void {
        try self.cache.stack.append(self.cache.gpa, frame);
    }

    fn spend(self: *Walk, steps: usize) error{BacktrackLimit}!void {
        self.cache.steps = std.math.sub(u64, self.cache.steps, steps) catch return error.BacktrackLimit;
    }

    fn follow(self: *Walk, first: u32, from: usize) SearchError!bool {
        const cache = self.cache;
        const haystack = self.haystack;
        var id = first;
        var at = from;
        while (true) {
            try self.spend(1);
            switch (self.states[id]) {
                .fail => return false,
                .match => return true,
                .char => |state| {
                    const found = scalarAt(haystack, at);
                    if (found.len == 0 or found.value != state.scalar) return false;
                    at += found.len;
                    id = state.target;
                },
                .class => |state| {
                    const found = scalarAt(haystack, at);
                    if (found.len == 0 or !state.class.matches(found.value)) return false;
                    at += found.len;
                    id = state.target;
                },
                .goto => |state| {
                    if (state.look) |look| if (!look.holds(haystack, at)) return false;
                    id = state.target;
                },
                .splits => |state| {
                    const targets = state.targets.items;
                    if (targets.len == 0) return false;
                    if (state.empty_loop) {
                        const entered = cache.entered[id];
                        // As CPython does, leave a loop after an iteration
                        // that consumed nothing. The exit is patched last.
                        if (entered == at) {
                            id = targets[targets.len - 1];
                            continue;
                        }
                        try self.push(.{ .restore_entered = .{ .state = id, .at = entered } });
                        cache.entered[id] = at;
                    }
                    if (state.lazy) {
                        for (targets[0 .. targets.len - 1]) |target| try self.push(.{ .explore = .{ .state = target, .at = at } });
                        id = targets[targets.len - 1];
                    } else {
                        var rest = std.mem.reverseIterator(targets[1..]);
                        while (rest.next()) |target| try self.push(.{ .explore = .{ .state = target, .at = at } });
                        id = targets[0];
                    }
                },
                .capture => |state| {
                    try self.push(.{ .restore_slot = .{ .slot = state.slot, .offset = cache.slots[state.slot] } });
                    cache.slots[state.slot] = at;
                    id = state.target;
                },
                .backreference => |state| {
                    const span = cache.group(state.group) orelse return false;
                    if (span.start > span.end) return false;
                    const captured = haystack[span.start..span.end];
                    try self.spend(captured.len);
                    if (captured.len > haystack.len - at) return false;
                    const next = haystack[at..][0..captured.len];
                    if (!(if (state.fold) std.ascii.eqlIgnoreCase(next, captured) else std.mem.eql(u8, next, captured))) return false;
                    at += captured.len;
                    id = state.target;
                },
                .lookaround => |state| {
                    if (!try self.lookaround(state.start, at, state.behind, state.negated)) return false;
                    id = state.target;
                },
            }
        }
    }

    fn lookaround(self: *Walk, start: u32, at: usize, behind: ?usize, negated: bool) SearchError!bool {
        var from = at;
        for (0..behind orelse 0) |_| {
            if (from == 0) return negated;
            from -= 1;
            while (from > 0 and self.haystack[from] & 0xc0 == 0x80) from -= 1;
        }
        const cache = self.cache;
        const base = cache.stack.items.len;
        if (!try self.run(start, from)) return negated;
        // The assertion holds, so its untried choices go. Only what a later
        // failure has to put back stays: the groups of a positive one.
        const untried = cache.stack.items[base..];
        var frames = std.mem.reverseIterator(untried);
        while (frames.next()) |frame| switch (frame) {
            .restore_entered => |entry| cache.entered[entry.state] = entry.at,
            .restore_slot => |entry| if (negated) {
                cache.slots[entry.slot] = entry.offset;
            },
            .explore => {},
        };
        var kept = base;
        if (!negated) for (untried) |frame| if (frame == .restore_slot) {
            cache.stack.items[kept] = frame;
            kept += 1;
        };
        cache.stack.shrinkRetainingCapacity(kept);
        return !negated;
    }
};

const State = union(enum) {
    fail,
    match,
    char: struct { target: u32 = 0, scalar: u21 },
    class: struct { target: u32 = 0, class: Class },
    goto: struct { target: u32 = 0, look: ?Look = null },
    splits: struct { targets: std.ArrayList(u32) = .empty, lazy: bool = false, empty_loop: bool = false },
    capture: struct { target: u32 = 0, slot: u32 },
    backreference: struct { target: u32 = 0, group: u32, fold: bool },
    lookaround: struct { target: u32 = 0, start: u32, behind: ?usize, negated: bool },
};

const Range = struct {
    first: u21,
    last: u21,

    fn overlap(self: Range, first: u21, last: u21) ?Range {
        const start = @max(self.first, first);
        const end = @min(self.last, last);
        return if (start > end) null else .{ .first = start, .last = end };
    }

    fn folded(self: Range) ?Range {
        if (self.overlap('a', 'z')) |part| return .{ .first = part.first - 32, .last = part.last - 32 };
        if (self.overlap('A', 'Z')) |part| return .{ .first = part.first + 32, .last = part.last + 32 };
        return null;
    }

    fn less(_: void, a: Range, b: Range) bool {
        return if (a.first != b.first) a.first < b.first else a.last < b.last;
    }
};

const Predicate = struct {
    kind: enum { digit, space, word },
    negated: bool,

    fn matches(self: Predicate, scalar: u21) bool {
        const found = switch (self.kind) {
            .digit => inTable(&spectra.python_classes.digit, scalar),
            .word => spectra.python_classes.isWord(scalar),
            .space => isSpace(scalar) or (scalar >= 0x1c and scalar <= 0x1f),
        };
        return found != self.negated;
    }
};

fn inTable(table: []const [2]u21, scalar: u21) bool {
    var low: usize = 0;
    var high = table.len;
    while (low < high) {
        const middle = low + (high - low) / 2;
        if (scalar > table[middle][1]) low = middle + 1 else if (scalar < table[middle][0]) high = middle else return true;
    }
    return false;
}

/// Unicode White_Space.
fn isSpace(scalar: u21) bool {
    return switch (scalar) {
        9...13, ' ', 0x85, 0xa0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000 => true,
        else => false,
    };
}

const Class = struct {
    ranges: []const Range,
    predicates: []const Predicate = &.{},
    negated: bool = false,

    fn matches(self: Class, scalar: u21) bool {
        for (self.ranges) |range| if (range.first <= scalar and scalar <= range.last) return !self.negated;
        for (self.predicates) |predicate| if (predicate.matches(scalar)) return !self.negated;
        return self.negated;
    }

    /// Sorted, with ranges that touch joined.
    fn of(arena: Allocator, ranges: []const Range) Allocator.Error![]const Range {
        const sorted = try arena.dupe(Range, ranges);
        std.mem.sort(Range, sorted, {}, Range.less);
        var joined: std.ArrayList(Range) = .empty;
        for (sorted) |range| {
            if (joined.items.len != 0) {
                const last = &joined.items[joined.items.len - 1];
                if (range.first <= last.last + 1) {
                    last.last = @max(last.last, range.last);
                    continue;
                }
            }
            try joined.append(arena, range);
        }
        return joined.items;
    }

    fn fold(self: *Class, arena: Allocator) Allocator.Error!void {
        var all: std.ArrayList(Range) = .empty;
        try all.appendSlice(arena, self.ranges);
        for (self.ranges) |range| if (range.folded()) |folded| try all.append(arena, folded);
        self.ranges = try of(arena, all.items);
    }

    fn negate(self: *Class, arena: Allocator) Allocator.Error!void {
        if (self.predicates.len != 0) {
            self.negated = !self.negated;
            return;
        }
        var rest: std.ArrayList(Range) = .empty;
        var next: u32 = 0;
        for (self.ranges) |range| {
            if (range.first > next) try rest.append(arena, .{ .first = @intCast(next), .last = range.first - 1 });
            next = @as(u32, range.last) + 1;
        }
        if (next <= max_scalar) try rest.append(arena, .{ .first = @intCast(next), .last = max_scalar });
        self.ranges = rest.items;
    }
};

const max_scalar = 0x10ffff;

const Look = enum {
    start,
    end,
    start_lf,
    end_lf,
    start_crlf,
    end_crlf,
    word,
    not_word,
    word_start,
    word_end,
    word_start_half,
    word_end_half,
    word_unicode,
    not_word_unicode,
    word_start_unicode,
    word_end_unicode,
    word_start_half_unicode,
    word_end_half_unicode,

    fn unicode(self: Look) Look {
        return switch (self) {
            .word => .word_unicode,
            .not_word => .not_word_unicode,
            .word_start => .word_start_unicode,
            .word_end => .word_end_unicode,
            .word_start_half => .word_start_half_unicode,
            .word_end_half => .word_end_half_unicode,
            else => self,
        };
    }

    fn holds(self: Look, text: []const u8, at: usize) bool {
        return switch (self) {
            .start => at == 0,
            .end => at == text.len,
            .start_lf => at == 0 or text[at - 1] == '\n',
            .end_lf => at == text.len or text[at] == '\n',
            .start_crlf => at == 0 or text[at - 1] == '\n' or
                (text[at - 1] == '\r' and (at >= text.len or text[at] != '\n')),
            .end_crlf => at == text.len or text[at] == '\r' or
                (text[at] == '\n' and (at == 0 or text[at - 1] != '\r')),
            .word => before(text, at) != after(text, at),
            .not_word => before(text, at) == after(text, at),
            .word_start => !before(text, at) and after(text, at),
            .word_end => before(text, at) and !after(text, at),
            .word_start_half => !before(text, at),
            .word_end_half => !after(text, at),
            .word_unicode => beforeUnicode(text, at) != afterUnicode(text, at),
            .not_word_unicode => beforeUnicode(text, at) == afterUnicode(text, at),
            .word_start_unicode => !beforeUnicode(text, at) and afterUnicode(text, at),
            .word_end_unicode => beforeUnicode(text, at) and !afterUnicode(text, at),
            .word_start_half_unicode => !beforeUnicode(text, at),
            .word_end_half_unicode => !afterUnicode(text, at),
        };
    }

    fn wordByte(byte: u8) bool {
        return std.ascii.isAlphanumeric(byte) or byte == '_';
    }

    fn before(text: []const u8, at: usize) bool {
        return at > 0 and wordByte(text[at - 1]);
    }

    fn after(text: []const u8, at: usize) bool {
        return at < text.len and wordByte(text[at]);
    }

    fn beforeUnicode(text: []const u8, at: usize) bool {
        var start = at;
        while (start > 0) {
            start -= 1;
            if (text[start] & 0xc0 != 0x80) break;
        }
        return start < at and afterUnicode(text[0..at], start);
    }

    fn afterUnicode(text: []const u8, at: usize) bool {
        const found = scalarAt(text, at);
        return found.len > 0 and spectra.python_classes.isWord(found.value);
    }
};

const Hir = struct {
    kind: Kind,
    /// Every match starts at the start of the text.
    anchored: bool = false,
    /// It can match nothing.
    empty: bool = false,

    const Kind = union(enum) {
        empty,
        char: u21,
        class: Class,
        look: Look,
        repetition: struct { min: u32, max: ?u32, lazy: bool, sub: *const Hir, width: ?usize },
        capture: struct { index: u32, name: ?[]const u8, sub: *const Hir },
        concat: []const Hir,
        alternation: []const Hir,
        lookaround: struct { behind: ?usize, negated: bool, sub: *const Hir },
        backreference: struct { group: u32, fold: bool },
    };

    /// How many scalars it always matches, or null.
    fn width(self: Hir) ?usize {
        return switch (self.kind) {
            .empty, .look, .lookaround => 0,
            .char, .class => 1,
            .backreference => null,
            .repetition => |rep| rep.width,
            .capture => |capture| capture.sub.width(),
            .concat => |subs| {
                var sum: usize = 0;
                for (subs) |sub| sum = std.math.add(usize, sum, sub.width() orelse return null) catch return null;
                return sum;
            },
            .alternation => |subs| {
                const first = subs[0].width() orelse return null;
                for (subs[1..]) |sub| if (sub.width() != first) return null;
                return first;
            },
        };
    }

    /// The width of a repetition, kept in it because repetitions stack
    /// without any limit, as in `a{2}{2}{2}`.
    fn repeatedWidth(self: Hir, min: u32, max: ?u32) ?usize {
        const each = self.width() orelse return null;
        if (each == 0) return 0;
        if (max != min) return null;
        return std.math.mul(usize, each, min) catch null;
    }

    fn tooDeep(self: Hir, depth: u32) bool {
        if (depth > nest_limit) return true;
        return switch (self.kind) {
            .empty, .char, .class, .look, .backreference => false,
            inline .repetition, .capture, .lookaround => |node| node.sub.tooDeep(depth + 1),
            .concat, .alternation => |subs| for (subs) |sub| {
                if (sub.tooDeep(depth + 1)) break true;
            } else false,
        };
    }
};

const Refused = error{ OutOfMemory, Refused };

const Parser = struct {
    arena: Allocator,
    pattern: []const u8,
    message: *[]const u8,
    at: usize = 0,
    depth: u32 = 0,
    captures: u32 = 0,
    flags: Flags = .{},
    names: std.StringHashMapUnmanaged(void) = .empty,
    /// The groups already closed, which are those a backreference may name.
    closed: std.ArrayList(struct { index: u32, name: ?[]const u8 }) = .empty,
    backtracks: bool = false,
    /// What stands between the braces of each counted repetition.
    counts: std.ArrayList(Span) = .empty,

    const Flags = struct {
        fold: bool = false,
        multi_line: bool = false,
        dot_all: bool = false,
        swap_greed: bool = false,
        crlf: bool = false,
        spaced: bool = false,
        unicode: bool = false,
    };

    fn refuse(self: *Parser, message: []const u8) Refused {
        self.message.* = message;
        return error.Refused;
    }

    fn done(self: *const Parser) bool {
        return self.at == self.pattern.len;
    }

    fn char(self: *const Parser) u21 {
        return scalarAt(self.pattern, self.at).value;
    }

    fn is(self: *const Parser, scalar: u8) bool {
        return !self.done() and self.pattern[self.at] == scalar;
    }

    fn bump(self: *Parser) bool {
        if (self.done()) return false;
        self.at += scalarAt(self.pattern, self.at).len;
        return !self.done();
    }

    fn take(self: *Parser, prefix: []const u8) bool {
        if (!std.mem.startsWith(u8, self.pattern[self.at..], prefix)) return false;
        self.at += prefix.len;
        return true;
    }

    fn bumpSpaced(self: *Parser) bool {
        if (!self.bump()) return false;
        self.space();
        return !self.done();
    }

    /// Passes white space and comments under the `x` flag.
    fn space(self: *Parser) void {
        if (!self.flags.spaced) return;
        while (!self.done()) {
            if (isSpace(self.char())) {
                _ = self.bump();
            } else if (self.is('#')) {
                while (!self.done()) {
                    const newline = self.is('\n');
                    _ = self.bump();
                    if (newline) break;
                }
            } else break;
        }
    }

    fn peek(self: *const Parser) ?u21 {
        if (self.done()) return null;
        const next = scalarAt(self.pattern, self.at + scalarAt(self.pattern, self.at).len);
        return if (next.len == 0) null else next.value;
    }

    fn peekSpaced(self: *const Parser) ?u21 {
        if (!self.flags.spaced) return self.peek();
        if (self.done()) return null;
        const start = self.at + scalarAt(self.pattern, self.at).len;
        var at = start;
        var comment = false;
        while (true) {
            const next = scalarAt(self.pattern, at);
            // Nothing but space: regex-lite looks at the first scalar again.
            if (next.len == 0) {
                const first = scalarAt(self.pattern, start);
                return if (first.len == 0) null else first.value;
            }
            if (isSpace(next.value)) {
                // A newline in a comment is white space too.
            } else if (!comment and next.value == '#') {
                comment = true;
            } else if (comment and next.value == '\n') {
                comment = false;
            } else return next.value;
            at += next.len;
        }
    }

    fn parse(self: *Parser) Refused!Hir {
        const hir = try self.inner();
        if (hir.tooDeep(0)) return self.refuse("pattern has too much nesting");
        return hir;
    }

    fn box(self: *Parser, hir: Hir) Refused!*const Hir {
        const node = try self.arena.create(Hir);
        node.* = hir;
        return node;
    }

    fn inner(self: *Parser) Refused!Hir {
        const depth = self.depth;
        if (depth > nest_limit) return self.refuse("pattern has too much nesting");
        self.depth += 1;
        var alternates: std.ArrayList(Hir) = .empty;
        var items: std.ArrayList(Hir) = .empty;
        while (true) {
            self.space();
            if (self.done()) break;
            switch (self.char()) {
                '(' => {
                    const outer = self.flags;
                    if (try self.group()) |sub| {
                        try items.append(self.arena, sub);
                        self.flags = outer;
                    }
                    if (!self.is(')')) return self.refuse("found open group without closing ')'");
                    _ = self.bump();
                },
                ')' => {
                    if (depth == 0) return self.refuse("found closing ')' without matching '('");
                    break;
                },
                '|' => {
                    try alternates.append(self.arena, concat(items.items));
                    items = .empty;
                    _ = self.bump();
                },
                '[' => try items.append(self.arena, try self.class()),
                '?', '*', '+' => try self.uncounted(&items),
                '{' => try self.counted(&items),
                else => try items.append(self.arena, try self.primitive()),
            }
        }
        self.depth -= 1;
        try alternates.append(self.arena, concat(items.items));
        const subs = alternates.items;
        if (subs.len == 1) return subs[0];
        var hir: Hir = .{ .kind = .{ .alternation = subs }, .anchored = true };
        for (subs) |sub| {
            hir.anchored = hir.anchored and sub.anchored;
            hir.empty = hir.empty or sub.empty;
        }
        return hir;
    }

    fn concat(subs: []const Hir) Hir {
        if (subs.len == 0) return .{ .kind = .empty, .empty = true };
        if (subs.len == 1) return subs[0];
        return .{
            .kind = .{ .concat = subs },
            .anchored = subs[0].anchored,
            .empty = for (subs) |sub| {
                if (!sub.empty) break false;
            } else true,
        };
    }

    fn primitive(self: *Parser) Refused!Hir {
        const scalar = self.char();
        _ = self.bump();
        return switch (scalar) {
            '\\' => self.escape(),
            '.' => self.dot(),
            '^' => assertion(if (!self.flags.multi_line) .start else if (self.flags.crlf) .start_crlf else .start_lf),
            '$' => assertion(if (!self.flags.multi_line) .end else if (self.flags.crlf) .end_crlf else .end_lf),
            else => self.literal(scalar),
        };
    }

    fn assertion(look: Look) Hir {
        return .{ .kind = .{ .look = look }, .anchored = look == .start, .empty = true };
    }

    fn word(self: *const Parser, look: Look) Hir {
        return assertion(if (self.flags.unicode) look.unicode() else look);
    }

    fn dot(self: *Parser) Refused!Hir {
        const ranges: []const Range = if (self.flags.dot_all)
            &.{.{ .first = 0, .last = max_scalar }}
        else if (self.flags.crlf)
            &.{ .{ .first = 0, .last = 9 }, .{ .first = 11, .last = 12 }, .{ .first = 14, .last = max_scalar } }
        else
            &.{ .{ .first = 0, .last = 9 }, .{ .first = 11, .last = max_scalar } };
        return .{ .kind = .{ .class = .{ .ranges = ranges } } };
    }

    fn literal(self: *Parser, scalar: u21) Refused!Hir {
        const range: Range = .{ .first = scalar, .last = scalar };
        if (self.flags.fold) if (range.folded()) |folded| {
            return .{ .kind = .{ .class = .{ .ranges = try Class.of(self.arena, &.{ range, folded }) } } };
        };
        return .{ .kind = .{ .char = scalar } };
    }

    fn escape(self: *Parser) Refused!Hir {
        if (self.done()) return self.refuse("saw start of escape sequence, but saw end of pattern before it finished");
        const scalar = self.char();
        switch (scalar) {
            '0'...'9' => return self.backreference(),
            'p', 'P' => return self.refuse("Unicode character classes are not supported"),
            'x', 'u', 'U' => return self.hex(),
            'd', 's', 'w', 'D', 'S', 'W' => return self.perlClass(),
            else => {},
        }
        _ = self.bump();
        if (scalar < 0x80 and !std.ascii.isAlphanumeric(@intCast(scalar)) and scalar != '<' and scalar != '>') return self.literal(scalar);
        return switch (scalar) {
            'a' => self.literal(0x07),
            'f' => self.literal(0x0c),
            't' => self.literal('\t'),
            'n' => self.literal('\n'),
            'r' => self.literal('\r'),
            'v' => self.literal(0x0b),
            'A' => assertion(.start),
            'z' => assertion(.end),
            'b' => {
                if (self.is('{')) if (try self.wordBoundary()) |special| return special;
                return self.word(.word);
            },
            'B' => self.word(.not_word),
            '<' => self.word(.word_start),
            '>' => self.word(.word_end),
            else => self.refuse("unrecognized escape sequence"),
        };
    }

    fn wordBoundary(self: *Parser) Refused!?Hir {
        const start = self.at;
        if (!self.bumpSpaced()) return self.refuse("found start of special word boundary or repetition without an end");
        if (!boundaryLetter(self.char())) {
            self.at = start;
            return null;
        }
        var name: std.ArrayList(u8) = .empty;
        while (!self.done() and boundaryLetter(self.char())) {
            try name.append(self.arena, @intCast(self.char()));
            _ = self.bumpSpaced();
        }
        if (!self.is('}')) return self.refuse("special word boundary assertion is unclosed or has an invalid character");
        _ = self.bump();
        const kinds = std.StaticStringMap(Look).initComptime(.{
            .{ "start", .word_start },
            .{ "end", .word_end },
            .{ "start-half", .word_start_half },
            .{ "end-half", .word_end_half },
        });
        return self.word(kinds.get(name.items) orelse return self.refuse("special word boundary assertion is unrecognized"));
    }

    fn boundaryLetter(scalar: u21) bool {
        return scalar == '-' or (scalar < 0x80 and std.ascii.isAlphabetic(@intCast(scalar)));
    }

    fn hex(self: *Parser) Refused!Hir {
        const digits: usize = switch (self.char()) {
            'x' => 2,
            'u' => 4,
            else => 8,
        };
        if (!self.bumpSpaced()) return self.refuse("expected hexadecimal number, but saw end of pattern first");
        var text: std.ArrayList(u8) = .empty;
        if (self.is('{')) {
            while (self.bumpSpaced() and !self.is('}')) {
                if (!hexDigit(self.char())) return self.refuse("expected hexadecimal number in braces, but got non-hex digit");
                try text.append(self.arena, @intCast(self.char()));
            }
            if (self.done()) return self.refuse("expected hexadecimal number, but saw end of pattern before closing brace");
            _ = self.bumpSpaced();
            if (text.items.len == 0) return self.refuse("expected hexadecimal number in braces, but got no digits");
            return self.literal(codePoint(text.items) orelse return self.refuse("got invalid hexadecimal number in braces"));
        }
        for (0..digits) |i| {
            if (i > 0 and !self.bumpSpaced()) return self.refuse("expected fixed length hexadecimal number, but saw end of pattern first");
            if (!hexDigit(self.char())) return self.refuse("expected fixed length hexadecimal number, but got non-hex digit");
            try text.append(self.arena, @intCast(self.char()));
        }
        _ = self.bumpSpaced();
        return self.literal(codePoint(text.items) orelse return self.refuse("got invalid fixed length hexadecimal number"));
    }

    fn hexDigit(scalar: u21) bool {
        return scalar < 0x80 and std.ascii.isHex(@intCast(scalar));
    }

    fn codePoint(digits: []const u8) ?u21 {
        const value = std.fmt.parseInt(u32, digits, 16) catch return null;
        if (value > max_scalar or (value >= 0xd800 and value <= 0xdfff)) return null;
        return @intCast(value);
    }

    fn number(self: *Parser) Refused!u32 {
        while (!self.done() and isSpace(self.char())) _ = self.bump();
        var digits: std.ArrayList(u8) = .empty;
        while (!self.done() and self.char() < 0x80 and std.ascii.isDigit(@intCast(self.char()))) {
            try digits.append(self.arena, @intCast(self.char()));
            _ = self.bumpSpaced();
        }
        while (!self.done() and isSpace(self.char())) _ = self.bumpSpaced();
        if (digits.items.len == 0) return self.refuse("expected decimal number, but found no digits");
        return std.fmt.parseInt(u32, digits.items, 10) catch self.refuse("got invalid decimal number");
    }

    fn uncounted(self: *Parser, items: *std.ArrayList(Hir)) Refused!void {
        const sub = items.pop() orelse return self.refuse("uncounted repetition operator must be applied to a sub-expression");
        const operator = self.char();
        var lazy = false;
        if (self.bump() and self.is('?')) {
            lazy = true;
            _ = self.bump();
        }
        const max: ?u32 = if (operator == '?') 1 else null;
        try self.repeat(items, sub, if (operator == '+') 1 else 0, max, lazy != self.flags.swap_greed);
    }

    fn counted(self: *Parser, items: *std.ArrayList(Hir)) Refused!void {
        const sub = items.pop() orelse return self.refuse("counted repetition operator must be applied to a sub-expression");
        const open = self.at + 1;
        if (!self.bumpSpaced()) return self.refuse("found unclosed counted repetition operator");
        const min = try self.number();
        var max: ?u32 = min;
        if (self.done()) return self.refuse("found incomplete and unclosed counted repetition operator");
        if (self.is(',')) {
            if (!self.bumpSpaced()) return self.refuse("found counted repetition operator with a comma that is unclosed");
            max = if (self.is('}')) null else try self.number();
            if (self.done()) return self.refuse("found counted repetition with min and max that is unclosed");
        }
        if (!self.is('}')) return self.refuse("expected closing brace for counted repetition, but got something else");
        try self.counts.append(self.arena, .{ .start = open, .end = self.at });
        var lazy = false;
        if (self.bumpSpaced() and self.is('?')) {
            lazy = true;
            _ = self.bump();
        }
        if (max) |most| if (min > most) return self.refuse("found counted repetition with a min bigger than its max");
        try self.repeat(items, sub, min, max, lazy != self.flags.swap_greed);
    }

    fn repeat(self: *Parser, items: *std.ArrayList(Hir), sub: Hir, min: u32, max: ?u32, lazy: bool) Refused!void {
        if (max == 0) return items.append(self.arena, .{ .kind = .empty, .empty = true });
        if (min == 1 and max == 1) return items.append(self.arena, sub);
        try items.append(self.arena, .{
            .kind = .{ .repetition = .{ .min = min, .max = max, .lazy = lazy, .sub = try self.box(sub), .width = sub.repeatedWidth(min, max) } },
            .anchored = min > 0 and sub.anchored,
            .empty = min == 0 or sub.empty,
        });
    }

    fn group(self: *Parser) Refused!?Hir {
        _ = self.bumpSpaced();
        const node: Hir = if (self.take("?="))
            try self.lookaround(false, false)
        else if (self.take("?!"))
            try self.lookaround(false, true)
        else if (self.take("?<="))
            try self.lookaround(true, false)
        else if (self.take("?<!"))
            try self.lookaround(true, true)
        else if (self.take("?P="))
            try self.namedBackreference()
        else if (self.take("?P<") or self.take("?<")) named: {
            self.captures += 1;
            const index = self.captures;
            const name = try self.groupName();
            break :named try self.capture(index, name);
        } else if (self.take("?")) flagged: {
            if (self.done()) return self.refuse("expected closing ')', but got end of pattern");
            const start = self.at;
            self.flags = try self.parseFlags();
            if (self.is(')')) {
                if (self.at == start) return self.refuse("empty flag directive '(?)' is not allowed");
                return null;
            }
            _ = self.bump();
            break :flagged try self.inner();
        } else unnamed: {
            self.captures += 1;
            break :unnamed try self.capture(self.captures, null);
        };
        return node;
    }

    fn capture(self: *Parser, index: u32, name: ?[]const u8) Refused!Hir {
        const sub = try self.inner();
        try self.closed.append(self.arena, .{ .index = index, .name = name });
        return .{ .kind = .{ .capture = .{ .index = index, .name = name, .sub = try self.box(sub) } }, .anchored = sub.anchored, .empty = sub.empty };
    }

    fn lookaround(self: *Parser, behind: bool, negated: bool) Refused!Hir {
        self.backtracks = true;
        const sub = try self.inner();
        const width: ?usize = if (behind) sub.width() orelse return self.refuse("look-behind requires fixed-width pattern") else null;
        return .{ .kind = .{ .lookaround = .{ .behind = width, .negated = negated, .sub = try self.box(sub) } }, .empty = true };
    }

    /// `\N`, taking a second digit when there is one, as CPython does.
    fn backreference(self: *Parser) Refused!Hir {
        self.backtracks = true;
        const message = "invalid group reference";
        if (self.is('0')) return self.refuse(message);
        var index: u32 = 0;
        for (0..2) |_| {
            if (self.done() or !std.ascii.isDigit(self.pattern[self.at])) break;
            index = index * 10 + self.pattern[self.at] - '0';
            _ = self.bump();
        }
        for (self.closed.items) |known| if (known.index == index) return self.reference(index);
        return self.refuse(message);
    }

    fn namedBackreference(self: *Parser) Refused!Hir {
        self.backtracks = true;
        const start = self.at;
        while (!self.done() and !self.is(')')) _ = self.bump();
        const name = self.pattern[start..self.at];
        for (self.closed.items) |known| if (known.name) |text| if (std.mem.eql(u8, text, name)) return self.reference(known.index);
        return self.refuse("invalid group reference");
    }

    fn reference(self: *const Parser, index: u32) Hir {
        return .{ .kind = .{ .backreference = .{ .group = index, .fold = self.flags.fold } }, .empty = true };
    }

    fn groupName(self: *Parser) Refused![]const u8 {
        if (self.done()) return self.refuse("expected capture group name, but got end of pattern");
        const start = self.at;
        while (!self.is('>')) {
            if (!nameScalar(self.char(), self.at == start)) return self.refuse("invalid group name");
            if (!self.bump()) return self.refuse("expected end of capture group name, but got end of pattern");
        }
        const name = self.pattern[start..self.at];
        _ = self.bump();
        if (name.len == 0) return self.refuse("empty capture group names are not allowed");
        if ((try self.names.getOrPut(self.arena, name)).found_existing) return self.refuse("duplicate capture group name");
        return name;
    }

    fn nameScalar(scalar: u21, first: bool) bool {
        if (scalar == '_') return true;
        if (scalar >= 0x80) return spectra.python_classes.isWord(scalar) and !(first and inTable(&spectra.python_classes.digit, scalar));
        const byte: u8 = @intCast(scalar);
        if (first) return std.ascii.isAlphabetic(byte);
        return byte == '.' or byte == '[' or byte == ']' or std.ascii.isAlphanumeric(byte);
    }

    fn parseFlags(self: *Parser) Refused!Flags {
        var flags = self.flags;
        var negated = false;
        var dangling = false;
        var seen: [128]bool = @splat(false);
        while (!self.is(':') and !self.is(')')) {
            const scalar = self.char();
            dangling = scalar == '-';
            if (dangling) {
                if (negated) return self.refuse("inline flag negation cannot be repeated");
                negated = true;
            } else {
                const flag: *bool = switch (scalar) {
                    'i' => &flags.fold,
                    'm' => &flags.multi_line,
                    's' => &flags.dot_all,
                    'U' => &flags.swap_greed,
                    'R' => &flags.crlf,
                    'x' => &flags.spaced,
                    'u' => &flags.unicode,
                    else => return self.refuse("unrecognized inline flag"),
                };
                flag.* = !negated;
                if (seen[scalar]) return self.refuse("duplicate inline flag is not allowed");
                seen[scalar] = true;
            }
            if (!self.bump()) return self.refuse("expected ':' or ')' to end inline flags, but got end of pattern");
        }
        if (dangling) return self.refuse("inline flags cannot end with negation directive");
        return flags;
    }

    fn class(self: *Parser) Refused!Hir {
        var ranges: std.ArrayList(Range) = .empty;
        var predicates: std.ArrayList(Predicate) = .empty;
        if (!self.bumpSpaced()) return self.refuse("found unclosed character class");
        const negated = self.is('^');
        if (negated and !self.bumpSpaced()) return self.refuse("negated character class has no closing bracket");
        while (self.is('-')) {
            try ranges.append(self.arena, .{ .first = '-', .last = '-' });
            if (!self.bumpSpaced()) return self.refuse("non-empty character class has no closing bracket after dash");
        }
        if (ranges.items.len == 0 and self.is(']')) {
            try ranges.append(self.arena, .{ .first = ']', .last = ']' });
            if (!self.bumpSpaced()) return self.refuse("character class begins with literal ']' but has no closing bracket");
        }
        while (true) {
            self.space();
            if (self.done()) return self.refuse("found unclosed character class");
            switch (self.char()) {
                '[' => {
                    const named = try self.posixClass() orelse return self.refuse("nested character classes are not supported");
                    try ranges.appendSlice(self.arena, named);
                },
                ']' => {
                    _ = self.bump();
                    var result: Class = .{ .ranges = try Class.of(self.arena, ranges.items), .predicates = predicates.items };
                    if (self.flags.fold) try result.fold(self.arena);
                    if (negated) try result.negate(self.arena);
                    return .{ .kind = .{ .class = result } };
                },
                else => |scalar| {
                    if (self.peek() == scalar) switch (scalar) {
                        '&' => return self.refuse("character class intersection is not supported"),
                        '-' => return self.refuse("character class difference is not supported"),
                        '~' => return self.refuse("character class symmetric difference is not supported"),
                        else => {},
                    };
                    try self.classItem(&ranges, &predicates);
                },
            }
        }
    }

    fn classItem(self: *Parser, ranges: *std.ArrayList(Range), predicates: *std.ArrayList(Predicate)) Refused!void {
        const first = try self.classScalar();
        self.space();
        if (self.done()) return self.refuse("non-empty character class has no closing bracket");
        if (!self.is('-') or self.peekSpaced() == ']' or self.peekSpaced() == '-') {
            switch (first.kind) {
                .char => |scalar| try ranges.append(self.arena, .{ .first = scalar, .last = scalar }),
                .class => |nested| {
                    try ranges.appendSlice(self.arena, nested.ranges);
                    try predicates.appendSlice(self.arena, nested.predicates);
                },
                else => return self.refuse("invalid escape sequence in character class"),
            }
            return;
        }
        if (!self.bumpSpaced()) return self.refuse("non-empty character class has no closing bracket after dash");
        const last = try self.classScalar();
        const bad_end = "character class ranges must start and end with a single character";
        if (first.kind != .char or last.kind != .char) return self.refuse(bad_end);
        if (first.kind.char > last.kind.char) return self.refuse("invalid range in character class");
        try ranges.append(self.arena, .{ .first = first.kind.char, .last = last.kind.char });
    }

    fn classScalar(self: *Parser) Refused!Hir {
        const scalar = self.char();
        _ = self.bump();
        return if (scalar == '\\') self.escape() else .{ .kind = .{ .char = scalar } };
    }

    /// `[:name:]`, or null with the parser where it was.
    fn posixClass(self: *Parser) Refused!?[]const Range {
        const rest = self.pattern[self.at..];
        if (!std.mem.startsWith(u8, rest, "[:")) return null;
        const negated = std.mem.startsWith(u8, rest, "[:^");
        const start: usize = if (negated) 3 else 2;
        const end = std.mem.findScalarPos(u8, rest, start, ':') orelse return null;
        if (!std.mem.startsWith(u8, rest[end..], ":]")) return null;
        var result: Class = .{ .ranges = posix_classes.get(rest[start..end]) orelse return null };
        if (negated) try result.negate(self.arena);
        self.at += end + 2;
        return result.ranges;
    }

    fn perlClass(self: *Parser) Refused!Hir {
        const scalar: u8 = @intCast(self.char());
        const negated = std.ascii.isUpper(scalar);
        _ = self.bump();
        if (self.flags.unicode) {
            const predicate: Predicate = .{ .negated = negated, .kind = switch (std.ascii.toLower(scalar)) {
                'd' => .digit,
                's' => .space,
                else => .word,
            } };
            return .{ .kind = .{ .class = .{ .ranges = &.{}, .predicates = try self.arena.dupe(Predicate, &.{predicate}) } } };
        }
        var result: Class = .{ .ranges = posix_classes.get(switch (std.ascii.toLower(scalar)) {
            'd' => "digit",
            's' => "space",
            else => "word",
        }).? };
        if (negated) try result.negate(self.arena);
        return .{ .kind = .{ .class = result } };
    }
};

const posix_classes = std.StaticStringMap([]const Range).initComptime(.{
    .{ "alnum", ranged("09AZaz") },
    .{ "alpha", ranged("AZaz") },
    .{ "ascii", ranged("\x00\x7f") },
    .{ "blank", ranged("\t\t  ") },
    .{ "cntrl", ranged("\x00\x1f\x7f\x7f") },
    .{ "digit", ranged("09") },
    .{ "graph", ranged("!~") },
    .{ "lower", ranged("az") },
    .{ "print", ranged(" ~") },
    .{ "punct", ranged("!/:@[`{~") },
    .{ "space", ranged("\t\r  ") },
    .{ "upper", ranged("AZ") },
    .{ "word", ranged("09AZ__az") },
    .{ "xdigit", ranged("09AFaf") },
});

fn ranged(comptime ends: []const u8) []const Range {
    comptime {
        var ranges: [ends.len / 2]Range = undefined;
        for (&ranges, 0..) |*range, i| range.* = .{ .first = ends[i * 2], .last = ends[i * 2 + 1] };
        const final = ranges;
        return &final;
    }
}

const Compiler = struct {
    arena: Allocator,
    message: *[]const u8,
    states: std.ArrayList(State) = .empty,
    groups: std.ArrayList(?[]const u8) = .empty,
    extra: usize = 0,

    const Piece = struct { start: u32, end: u32 };

    fn program(self: *Compiler, hir: Hir) Refused!u32 {
        const whole = try self.capture(0, null, hir);
        try self.join(whole.end, try self.add(.match));
        return whole.start;
    }

    fn add(self: *Compiler, state: State) Refused!u32 {
        switch (state) {
            .class => |entry| {
                const predicates = entry.class.predicates.len;
                self.extra += entry.class.ranges.len * 8 + (if (predicates == 0) 0 else set_size + predicates * 2);
            },
            else => {},
        }
        try self.states.append(self.arena, state);
        try self.checkSize();
        return @intCast(self.states.items.len - 1);
    }

    fn checkSize(self: *Compiler) Refused!void {
        if (self.states.items.len * state_size + self.groups.items.len * group_size + self.extra <= size_limit) return;
        self.message.* = "compiled regex exceeded size limit";
        return error.Refused;
    }

    fn empty(self: *Compiler) Refused!u32 {
        return self.add(.{ .goto = .{} });
    }

    fn split(self: *Compiler, lazy: bool) Refused!u32 {
        return self.add(.{ .splits = .{ .lazy = lazy } });
    }

    /// Adds the transition `from` was made without. A split takes one after
    /// another, in the order they are tried.
    fn join(self: *Compiler, from: u32, to: u32) Refused!void {
        switch (self.states.items[from]) {
            .fail, .match => {},
            .splits => |*state| {
                try state.targets.append(self.arena, to);
                self.extra += @sizeOf(u32);
                try self.checkSize();
            },
            inline else => |*state| state.target = to,
        }
    }

    fn single(self: *Compiler, state: State) Refused!Piece {
        const id = try self.add(state);
        return .{ .start = id, .end = id };
    }

    fn node(self: *Compiler, hir: Hir) Refused!Piece {
        return switch (hir.kind) {
            .empty => self.single(.{ .goto = .{} }),
            .char => |scalar| self.single(.{ .char = .{ .scalar = scalar } }),
            .class => |class| {
                if (class.predicates.len == 0 and class.ranges.len == 0) return self.single(.fail);
                return self.single(.{ .class = .{ .class = .{
                    .ranges = try self.arena.dupe(Range, class.ranges),
                    .predicates = try self.arena.dupe(Predicate, class.predicates),
                    .negated = class.negated,
                } } });
            },
            .look => |look| self.single(.{ .goto = .{ .look = look } }),
            .backreference => |reference| self.single(.{ .backreference = .{ .group = reference.group, .fold = reference.fold } }),
            .capture => |group| self.capture(group.index, group.name, group.sub.*),
            .concat => |subs| {
                const first = try self.node(subs[0]);
                var end = first.end;
                for (subs[1..]) |sub| {
                    const next = try self.node(sub);
                    try self.join(end, next.start);
                    end = next.end;
                }
                return .{ .start = first.start, .end = end };
            },
            .alternation => |subs| {
                const first = try self.node(subs[0]);
                const second = try self.node(subs[1]);
                const splits = try self.split(false);
                const end = try self.empty();
                for ([_]Piece{ first, second }) |piece| {
                    try self.join(splits, piece.start);
                    try self.join(piece.end, end);
                }
                for (subs[2..]) |sub| {
                    const piece = try self.node(sub);
                    try self.join(splits, piece.start);
                    try self.join(piece.end, end);
                }
                return .{ .start = splits, .end = end };
            },
            // A program of its own, ending in its own match.
            .lookaround => |look| {
                const sub = try self.node(look.sub.*);
                try self.join(sub.end, try self.add(.match));
                return self.single(.{ .lookaround = .{ .start = sub.start, .behind = look.behind, .negated = look.negated } });
            },
            .repetition => |rep| {
                const most = rep.max orelse return self.atLeast(rep.sub.*, rep.lazy, rep.min);
                if (rep.min == 0 and most == 1) return self.optional(rep.sub.*, rep.lazy);
                if (rep.min == most) return self.exactly(rep.sub.*, most);
                return self.bounded(rep.sub.*, rep.lazy, rep.min, most);
            },
        };
    }

    fn capture(self: *Compiler, index: u32, name: ?[]const u8, hir: Hir) Refused!Piece {
        // An earlier group can be gone, as in `(a){0}(a)`.
        while (self.groups.items.len < index) try self.groups.append(self.arena, null);
        if (self.groups.items.len == index) {
            try self.groups.append(self.arena, if (name) |text| try self.arena.dupe(u8, text) else null);
            if (name) |text| self.extra += text.len + @sizeOf(u32);
        }
        const start = try self.add(.{ .capture = .{ .slot = index * 2 } });
        const sub = try self.node(hir);
        const end = try self.add(.{ .capture = .{ .slot = index * 2 + 1 } });
        try self.join(start, sub.start);
        try self.join(sub.end, end);
        return .{ .start = start, .end = end };
    }

    fn exactly(self: *Compiler, hir: Hir, count: u32) Refused!Piece {
        if (count == 0) return self.single(.{ .goto = .{} });
        const first = try self.node(hir);
        var end = first.end;
        for (1..count) |_| {
            const next = try self.node(hir);
            try self.join(end, next.start);
            end = next.end;
        }
        return .{ .start = first.start, .end = end };
    }

    fn optional(self: *Compiler, hir: Hir, lazy: bool) Refused!Piece {
        const splits = try self.split(lazy);
        const sub = try self.node(hir);
        const end = try self.empty();
        try self.join(splits, sub.start);
        try self.join(splits, end);
        try self.join(sub.end, end);
        return .{ .start = splits, .end = end };
    }

    fn bounded(self: *Compiler, hir: Hir, lazy: bool, min: u32, max: u32) Refused!Piece {
        const prefix = try self.exactly(hir, min);
        const end = try self.empty();
        var previous = prefix.end;
        for (min..max) |_| {
            const splits = try self.split(lazy);
            const sub = try self.node(hir);
            try self.join(previous, splits);
            try self.join(splits, sub.start);
            try self.join(splits, end);
            previous = sub.end;
        }
        try self.join(previous, end);
        return .{ .start = prefix.start, .end = end };
    }

    fn atLeast(self: *Compiler, hir: Hir, lazy: bool, count: u32) Refused!Piece {
        if (count == 0 and !hir.empty) {
            const splits = try self.split(lazy);
            const sub = try self.node(hir);
            try self.join(splits, sub.start);
            try self.join(sub.end, splits);
            return .{ .start = splits, .end = splits };
        }
        if (count == 0) {
            const sub = try self.node(hir);
            const plus = try self.split(lazy);
            try self.join(sub.end, plus);
            self.states.items[plus].splits.empty_loop = true;
            try self.join(plus, sub.start);
            const question = try self.split(lazy);
            const end = try self.empty();
            try self.join(question, sub.start);
            try self.join(question, end);
            try self.join(plus, end);
            return .{ .start = question, .end = end };
        }
        const prefix: ?Piece = if (count > 1) try self.exactly(hir, count - 1) else null;
        const last = try self.node(hir);
        const splits = try self.split(lazy);
        if (prefix) |piece| try self.join(piece.end, last.start);
        try self.join(last.end, splits);
        self.states.items[splits].splits.empty_loop = hir.empty;
        try self.join(splits, last.start);
        return .{ .start = if (prefix) |piece| piece.start else last.start, .end = splits };
    }
};
