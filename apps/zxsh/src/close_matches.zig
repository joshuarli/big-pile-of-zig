//! CPython's `difflib.get_close_matches`, as XSH's `Str.close_matches`
//! gives it: the same scores, order and treatment of long words.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// `difflib` ignores the frequent characters of a word at least this long.
const autojunk_min_scalars = 200;

pub const Scored = struct {
    score: f64,
    text: []const u8,

    /// Best first; equal scores by descending text.
    fn before(_: void, a: Scored, b: Scored) bool {
        if (a.score != b.score) return a.score > b.score;
        return std.mem.order(u8, a.text, b.text) == .gt;
    }
};

/// Collects the candidates whose similarity to `word` reaches `cutoff`.
pub const Matcher = struct {
    arena: Allocator,
    cutoff: f64,
    word: []const u21,
    counts: std.AutoHashMapUnmanaged(u21, u32) = .empty,
    /// Ascending positions of each scalar that can start a matching run.
    positions: std.AutoHashMapUnmanaged(u21, std.ArrayList(u32)) = .empty,
    found: std.ArrayList(Scored) = .empty,

    /// `arena` holds everything until the caller frees it.
    pub fn init(arena: Allocator, word: []const u8, cutoff: f64) Allocator.Error!Matcher {
        var self: Matcher = .{ .arena = arena, .cutoff = cutoff, .word = try scalars(arena, word) };
        for (self.word, 0..) |scalar, index| {
            const entry = try self.positions.getOrPutValue(arena, scalar, .empty);
            try entry.value_ptr.append(arena, @intCast(index));
        }
        const popular_above = self.word.len / 100 + 1;
        var it = self.positions.iterator();
        while (it.next()) |entry| {
            const count = entry.value_ptr.items.len;
            try self.counts.put(arena, entry.key_ptr.*, @intCast(count));
            if (self.word.len >= autojunk_min_scalars and count > popular_above) entry.value_ptr.clearRetainingCapacity();
        }
        return self;
    }

    pub fn consider(self: *Matcher, scratch: Allocator, text: []const u8) Allocator.Error!void {
        const candidate = try scalars(scratch, text);
        // Neither bound is ever below the ratio.
        if (self.ratio(candidate, @min(candidate.len, self.word.len)) < self.cutoff) return;
        if (self.ratio(candidate, try self.shared(scratch, candidate)) < self.cutoff) return;
        const score = self.ratio(candidate, try self.matched(scratch, candidate));
        if (score >= self.cutoff) try self.found.append(self.arena, .{ .score = score, .text = text });
    }

    /// At most `limit` of the texts found, best first.
    pub fn best(self: *Matcher, limit: usize) []const Scored {
        std.mem.sort(Scored, self.found.items, {}, Scored.before);
        return self.found.items[0..@min(limit, self.found.items.len)];
    }

    fn ratio(self: *const Matcher, candidate: []const u21, count: usize) f64 {
        const total = candidate.len + self.word.len;
        if (total == 0) return 1;
        return 2.0 * @as(f64, @floatFromInt(count)) / @as(f64, @floatFromInt(total));
    }

    fn shared(self: *const Matcher, scratch: Allocator, candidate: []const u21) Allocator.Error!usize {
        var available = try self.counts.clone(scratch);
        var count: usize = 0;
        for (candidate) |scalar| {
            const left = available.getPtr(scalar) orelse continue;
            if (left.* == 0) continue;
            left.* -= 1;
            count += 1;
        }
        return count;
    }

    const Region = struct { low: usize, high: usize, word_low: usize, word_high: usize };
    const Run = struct { start: usize, word_start: usize, size: usize };

    /// The length of all matching blocks: the longest common run, then the
    /// same on each side of it.
    fn matched(self: *const Matcher, scratch: Allocator, candidate: []const u21) Allocator.Error!usize {
        // Run lengths that end at each word position, for two neighbouring
        // candidate positions. A stale entry belongs to an older `row`.
        const lengths = try scratch.alloc([2]u32, self.word.len);
        const rows = try scratch.alloc([2]usize, self.word.len);
        @memset(rows, .{ 0, 0 });
        var row: usize = 1;
        var count: usize = 0;
        var pending: std.ArrayList(Region) = .empty;
        try pending.append(scratch, .{ .low = 0, .high = candidate.len, .word_low = 0, .word_high = self.word.len });
        while (pending.pop()) |region| {
            const run = self.longest(candidate, region, lengths, rows, &row);
            if (run.size == 0) continue;
            count += run.size;
            if (region.low < run.start and region.word_low < run.word_start) {
                try pending.append(scratch, .{ .low = region.low, .high = run.start, .word_low = region.word_low, .word_high = run.word_start });
            }
            const end = run.start + run.size;
            const word_end = run.word_start + run.size;
            if (end < region.high and word_end < region.word_high) {
                try pending.append(scratch, .{ .low = end, .high = region.high, .word_low = word_end, .word_high = region.word_high });
            }
        }
        return count;
    }

    /// The earliest longest run that both sides of `region` share.
    fn longest(self: *const Matcher, candidate: []const u21, region: Region, lengths: [][2]u32, rows: [][2]usize, row: *usize) Run {
        var run: Run = .{ .start = region.low, .word_start = region.word_low, .size = 0 };
        // The first row of a region continues none of the last one's.
        row.* += 2;
        for (candidate[region.low..region.high], region.low..) |scalar, index| {
            defer row.* += 1;
            const side = row.* % 2;
            const positions = self.positions.getPtr(scalar) orelse continue;
            for (positions.items) |at| {
                if (at < region.word_low) continue;
                if (at >= region.word_high) break;
                const before = if (at != 0 and rows[at - 1][1 - side] == row.* - 1) lengths[at - 1][1 - side] else 0;
                lengths[at][side] = before + 1;
                rows[at][side] = row.*;
                if (before + 1 > run.size) run = .{ .start = index - before, .word_start = at - before, .size = before + 1 };
            }
        }
        // A run may continue through scalars that cannot start one.
        while (run.start > region.low and run.word_start > region.word_low and candidate[run.start - 1] == self.word[run.word_start - 1]) {
            run = .{ .start = run.start - 1, .word_start = run.word_start - 1, .size = run.size + 1 };
        }
        while (run.start + run.size < region.high and run.word_start + run.size < region.word_high and
            candidate[run.start + run.size] == self.word[run.word_start + run.size]) run.size += 1;
        return run;
    }
};

fn scalars(gpa: Allocator, text: []const u8) Allocator.Error![]const u21 {
    var list: std.ArrayList(u21) = try .initCapacity(gpa, text.len);
    var it = std.unicode.Utf8View.initUnchecked(text).iterator();
    while (it.nextCodepoint()) |scalar| list.appendAssumeCapacity(scalar);
    return list.items;
}
