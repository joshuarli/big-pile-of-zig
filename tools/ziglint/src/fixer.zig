//! Applies the mechanical fixes that rules attach to their diagnostics.
//!
//! A fix pass is: lint, collect the edits, splice them into the source, and
//! re-parse. Nothing is written unless the spliced source parses, so a bad
//! fix can break a build at worst in the fixer's own tests, never in a repo.
//! Passes repeat until no rule offers an edit, because one edit can expose
//! another: a deleted duplicate can leave its twin unused.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const print = std.debug.print;
const Ast = std.zig.Ast;
const Config = @import("Config.zig");
const Linter = @import("Linter.zig");
const rules = @import("rules.zig");

/// Each pass strictly reduces the number of breakable spots, so this is a
/// backstop against a rule that keeps re-fixing its own output, not a budget.
const max_passes = 8;

/// Matches the read limit in main.zig. Files larger than this are not fixed.
const max_file_bytes = 16 * 1024 * 1024;

// ast-grep-ignore: public-struct-field-default -- an accumulator, started at zero
pub const Stats = struct {
    /// Diagnostics whose edits were applied, summed over passes.
    fixes_applied: usize = 0,
    /// Fix passes that changed the source.
    passes: usize = 0,
    /// The source differs from what was read from disk.
    changed: bool = false,
};

/// Which diagnostics may be fixed. Mirrors the filter the reporter uses so
/// that `--ignore` and the config file suppress edits, not just output.
// ast-grep-ignore: public-struct-field-default -- an options bag; nothing ignored by default
pub const Filter = struct {
    config: *const Config,
    ignored_rules: []const rules.Rule = &.{},

    pub fn allows(self: Filter, rule: rules.Rule) bool {
        for (self.ignored_rules) |ignored| {
            if (ignored == rule) return false;
        }
        return self.config.isRuleEnabled(rule);
    }
};

/// Fixes `path` in place. Returns stats; `changed` tells the caller whether
/// the file was rewritten.
pub fn fixFile(
    allocator: Allocator,
    io: Io,
    path: []const u8,
    filter: Filter,
) !Stats {
    const original = try Io.Dir.cwd().readFileAllocOptions(
        io,
        path,
        allocator,
        .limited(max_file_bytes),
        .@"1",
        0,
    );
    defer allocator.free(original);

    var stats: Stats = .{};
    const fixed = try fixSource(allocator, original, filter, &stats) orelse return stats;
    defer allocator.free(fixed);

    try Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = fixed });
    stats.changed = true;
    return stats;
}

/// Runs fix passes over an in-memory source and returns the new text, or null
/// when nothing changed. The caller owns the result.
pub fn fixSource(
    allocator: Allocator,
    source: [:0]const u8,
    filter: Filter,
    stats: *Stats,
) !?[:0]u8 {
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    // A file that does not parse has no reliable node positions, so every
    // rule is guessing. Leave it to the reporter.
    {
        var tree = try parseTree(arena, source) orelse return null;
        tree.deinit(arena);
    }

    // Every fix inserts `\n`, and the renderer rewrites CRLF as LF, so a fix
    // pass would convert the whole file's line endings. Skip instead.
    if (std.mem.find(u8, source, "\r\n") != null) return null;

    var current: [:0]const u8 = source;
    while (stats.passes < max_passes) {
        var linter: Linter = .init(arena, current, "", &filter.config.*);
        defer linter.deinit();
        linter.lint();

        const groups = try collectGroups(arena, linter.diagnostics.items, filter);
        if (groups.len == 0) break;

        const next = try applyGroups(arena, current, groups) orelse break;
        if (std.mem.eql(u8, next, current)) break;

        // Render before the next pass. Inserted newlines have no indentation,
        // so measuring the raw intermediate text would under-count line
        // length and leave lines long in the file that is actually written.
        current = try formatSource(arena, next) orelse next;
        stats.fixes_applied += groupFixCount(groups);
        stats.passes += 1;
    }

    // Rendering is gated on having applied a fix so `--fix` never reformats a
    // file it did not otherwise touch; that would let its bundled formatter
    // version fight whatever `zig fmt` the project runs.
    if (stats.fixes_applied == 0) return null;
    if (std.mem.eql(u8, current, source)) return null;
    const owned = try allocator.dupeSentinel(u8, current, 0);
    return owned;
}

fn parseTree(allocator: Allocator, source: [:0]const u8) !?Ast {
    var tree = Ast.parse(allocator, source, .{}) catch return null;
    if (tree.errors.len > 0) {
        tree.deinit(allocator);
        return null;
    }
    return tree;
}

/// Formats with the std renderer, which is the same code `zig fmt` runs.
/// Returns null when the source already renders to itself.
fn formatSource(allocator: Allocator, source: [:0]const u8) !?[:0]u8 {
    var tree = try parseTree(allocator, source) orelse return null;
    defer tree.deinit(allocator);

    var aw: Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    tree.render(allocator, &aw.writer, .{}) catch return null;
    if (std.mem.eql(u8, aw.written(), source)) return null;
    const owned = try aw.toOwnedSliceSentinel(0);
    return owned;
}

/// The fixes from one diagnostic, kept together so a rejected edit can be
/// dropped without dropping the rest of the file's fixes.
const Group = []const Linter.Fix;

/// Caps the greedy fallback. A file with hundreds of conflicting edits is not
/// worth one parse per edit; the pass is discarded instead.
const max_fallback_groups = 64;

/// Collects the fixes from every allowed diagnostic and drops the ones whose
/// byte ranges overlap an earlier edit. Two rules that want the same bytes is a
/// conflict; the first edit wins and the other diagnostic stays reported.
///
/// Edits stay grouped by diagnostic, because some fixes are only correct as a
/// set: renaming `print` to `writeAll` without dropping the args tuple would
/// leave a call that parses but is wrong.
fn collectGroups(
    allocator: Allocator,
    diagnostics: []const Linter.Diagnostic,
    filter: Filter,
) ![]Group {
    var tagged: std.ArrayList(TaggedFix) = .empty;
    defer tagged.deinit(allocator);

    for (diagnostics, 0..) |diagnostic, di| {
        if (diagnostic.fixes.len == 0) continue;
        if (!filter.allows(diagnostic.rule)) continue;
        for (diagnostic.fixes) |fix| {
            try tagged.append(allocator, .{ .diag = @intCast(di), .fix = fix });
        }
    }
    if (tagged.items.len == 0) return &.{};

    std.mem.sort(TaggedFix, tagged.items, {}, taggedLessThan);

    // Kept edits must stay ordered, so the overlap check runs over the sorted
    // list. Insertions are zero-width, so a run of them at one offset is fine.
    var kept: std.ArrayList(TaggedFix) = .empty;
    defer kept.deinit(allocator);
    var covered_to: u32 = 0;
    for (tagged.items) |entry| {
        if (kept.items.len > 0 and entry.fix.start < covered_to) continue;
        try kept.append(allocator, entry);
        covered_to = @max(covered_to, entry.fix.end);
    }

    // One group per diagnostic, ordered by its first surviving edit.
    const counts = try allocator.alloc(u32, diagnostics.len);
    defer allocator.free(counts);
    @memset(counts, 0);
    for (kept.items) |entry| counts[entry.diag] += 1;

    const write_at = try allocator.alloc(u32, diagnostics.len);
    defer allocator.free(write_at);
    @memset(write_at, 0);

    const built = try allocator.alloc(?[]Linter.Fix, diagnostics.len);
    defer allocator.free(built);
    @memset(built, null);

    var groups: std.ArrayList(Group) = .empty;
    errdefer groups.deinit(allocator);

    for (kept.items) |entry| {
        if (built[entry.diag] == null) {
            const slice = try allocator.alloc(Linter.Fix, counts[entry.diag]);
            built[entry.diag] = slice;
            try groups.append(allocator, slice);
        }
        built[entry.diag].?[write_at[entry.diag]] = entry.fix;
        write_at[entry.diag] += 1;
    }

    return groups.toOwnedSlice(allocator);
}

const TaggedFix = struct {
    diag: u32,
    fix: Linter.Fix,
};

fn taggedLessThan(_: void, lhs: TaggedFix, rhs: TaggedFix) bool {
    return fixLessThan({}, lhs.fix, rhs.fix);
}

fn fixLessThan(_: void, lhs: Linter.Fix, rhs: Linter.Fix) bool {
    if (lhs.start != rhs.start) return lhs.start < rhs.start;
    return lhs.end < rhs.end;
}

fn groupFixCount(groups: []const Group) usize {
    var count: usize = 0;
    for (groups) |group| count += group.len;
    return count;
}

/// Applies every group, then falls back to applying them one at a time when
/// the combined result does not parse. Returns null when no combination of
/// edits parses, which leaves the caller's source untouched.
fn applyGroups(allocator: Allocator, source: [:0]const u8, groups: []const Group) !?[:0]u8 {
    var all: std.ArrayList(Linter.Fix) = .empty;
    defer all.deinit(allocator);
    for (groups) |group| try all.appendSlice(allocator, group);
    // One diagnostic's edits can stand inside another's: `((a / b) % c) * d`.
    std.mem.sort(Linter.Fix, all.items, {}, fixLessThan);

    const combined = try applyFixes(allocator, source, all.items);
    if (try parses(allocator, combined)) return combined;
    allocator.free(combined);

    // One bad edit must not discard the rest. The fallback applies groups from
    // the end of the file backwards so earlier offsets stay valid, which is
    // only sound when the groups do not interleave. A group whose edits
    // straddle another group's edits is a rewrite in progress; skip it.
    if (groups.len <= 1 or groups.len > max_fallback_groups) return null;
    if (!groupsAreOrdered(groups)) return null;

    var current: [:0]const u8 = source;
    var applied = false;
    var i = groups.len;
    while (i > 0) {
        i -= 1;
        const candidate = try applyFixes(allocator, current, groups[i]);
        if (std.mem.eql(u8, candidate, current)) {
            allocator.free(candidate);
            continue;
        }
        if (!try parses(allocator, candidate)) {
            allocator.free(candidate);
            continue;
        }
        current = candidate;
        applied = true;
    }
    if (!applied) return null;
    return @constCast(current);
}

fn groupsAreOrdered(groups: []const Group) bool {
    var previous_end: u32 = 0;
    for (groups, 0..) |group, i| {
        if (group.len == 0) return false;
        if (i > 0 and group[0].start < previous_end) return false;
        previous_end = group[group.len - 1].end;
        // Fixes inside a group must be ascending too, or `applyFixes` skips one.
        for (group[1..], 0..) |fix, j| {
            if (fix.start < group[j].start) return false;
        }
    }
    return true;
}

fn parses(allocator: Allocator, source: [:0]const u8) !bool {
    var tree = try parseTree(allocator, source) orelse return false;
    tree.deinit(allocator);
    return true;
}

/// Splices non-overlapping, sorted fixes into `source`. Offsets past the end
/// of the source are clamped rather than trusted, so a stale fix cannot read
/// out of bounds.
fn applyFixes(allocator: Allocator, source: []const u8, fixes: []const Linter.Fix) ![:0]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, source.len);

    var cursor: usize = 0;
    for (fixes) |fix| {
        const start = @min(@as(usize, fix.start), source.len);
        const end = @min(@as(usize, fix.end), source.len);
        if (start < cursor or end < start) continue;
        try out.appendSlice(allocator, source[cursor..start]);
        try out.appendSlice(allocator, fix.replacement);
        cursor = end;
    }
    try out.appendSlice(allocator, source[cursor..]);
    return out.toOwnedSliceSentinel(allocator, 0);
}

const testing = std.testing;

fn fixWith(config: Config, source: [:0]const u8) !?[:0]u8 {
    var stats: Stats = .{};
    const filter: Filter = .{ .config = &config };
    return fixSource(testing.allocator, source, filter, &stats);
}

test "fixSource: only offers edits a rule wants, on a source it can parse and rewrite" {
    const redundant = "const x: u8 = @as(u8, 1);\n";
    const unchanged = [_]struct { Config, [:0]const u8 }{
        .{ .{}, "const x: u8 = 1;\n" },
        .{ .{}, "const x: u8 = @as(u8, 1\n" },
        .{ .{ .rules = .{ .Z018 = .{ .enabled = false } } }, redundant },
        .{ .{}, "// ziglint-ignore: Z018\n" ++ redundant },
        .{ .{}, "// ziglint-ignore-start: Z018\n" ++ redundant ++ "// ziglint-ignore-end: Z018\n" },
        // The renderer would rewrite every line ending, a bigger change than the fix.
        .{ .{}, "const x: u8 = @as(u8, 1);\r\n" },
    };
    for (unchanged) |case| try testing.expectEqual(null, try fixWith(case[0], case[1]));
}

test "fixSource: rewrites outside an ignored block, once, to zig fmt output" {
    const source =
        \\// ziglint-ignore-start: Z018
        \\const kept: u8 = @as(u8, 1);
        \\// ziglint-ignore-end: Z018
        \\const   x: u8 = @as(u8, 1);
        \\
    ;
    const fixed = (try fixWith(.{}, source)).?;
    defer testing.allocator.free(fixed);
    try testing.expectEqualStrings(
        \\// ziglint-ignore-start: Z018
        \\const kept: u8 = @as(u8, 1);
        \\// ziglint-ignore-end: Z018
        \\const x: u8 = 1;
        \\
    , fixed);
    try testing.expectEqual(null, try fixWith(.{}, fixed));
}

test "applyGroups: drops only the edit that does not parse" {
    const source = "const a = 1;\nconst b = 2;\n";
    const good: Group = &.{.{ .start = 12, .end = 12, .replacement = "\n" }};
    const bad: Group = &.{.{ .start = 0, .end = 0, .replacement = "{" }};
    const groups = [_]Group{ bad, good };

    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const applied = (try applyGroups(arena_state.allocator(), source, &groups)).?;
    try testing.expectEqualStrings("const a = 1;\n\nconst b = 2;\n", applied);
}

test "fixSource: deletes an unused import" {
    const config: Config = .{};
    const source =
        \\const std = @import("std");
        \\const unused = @import("unused.zig");
        \\pub fn main() void {
        \\    std.debug.print("hi", .{});
        \\}
        \\
    ;
    var stats: Stats = .{};
    const filter: Filter = .{ .config = &config };
    const fixed = (try fixSource(testing.allocator, source, filter, &stats)).?;
    defer testing.allocator.free(fixed);

    try testing.expectEqualStrings(
        \\const std = @import("std");
        \\pub fn main() void {
        \\    std.debug.print("hi", .{});
        \\}
        \\
    , fixed);
}

test "fixSource: deletes an unused duplicate import" {
    const config: Config = .{};
    const source =
        \\const std = @import("std");
        \\const std2 = @import("std");
        \\pub fn main() void {
        \\    std.debug.print("hi", .{});
        \\}
        \\
    ;
    var stats: Stats = .{};
    const filter: Filter = .{ .config = &config };
    const fixed = (try fixSource(testing.allocator, source, filter, &stats)).?;
    defer testing.allocator.free(fixed);

    try testing.expectEqualStrings(
        \\const std = @import("std");
        \\pub fn main() void {
        \\    std.debug.print("hi", .{});
        \\}
        \\
    , fixed);
}

test "fixSource: keeps a duplicate import whose name is used" {
    const config: Config = .{};
    const source =
        \\const std = @import("std");
        \\const std2 = @import("std");
        \\pub fn main() void {
        \\    std.debug.print("hi", .{});
        \\    std2.debug.print("hi", .{});
        \\}
        \\
    ;
    // Deleting `std2` would leave a dangling reference, so no edit is offered.
    try testing.expectEqual(null, try fixWith(config, source));
}

test "fixSource: leaves a shared-line import alone" {
    const config: Config = .{};
    const source = "const a = @import(\"a.zig\"); const b = @import(\"b.zig\");\n";
    try testing.expectEqual(null, try fixWith(config, source));
}

test "fixSource: print with a literal rewrites to writeAll" {
    const config: Config = .{};
    const source =
        \\const std = @import("std");
        \\fn render(writer: *std.Io.Writer) !void {
        \\    try writer.print("hello\n", .{});
        \\}
        \\
    ;
    var stats: Stats = .{};
    const filter: Filter = .{ .config = &config };
    const fixed = (try fixSource(testing.allocator, source, filter, &stats)).?;
    defer testing.allocator.free(fixed);

    try testing.expect(std.mem.find(u8, fixed, "writer.writeAll(\"hello\\n\");") != null);
    try testing.expect(std.mem.find(u8, fixed, ".{}") == null);
}

test "fixSource: a multi-line print collapses to one writeAll call" {
    const config: Config = .{};
    const source =
        \\const std = @import("std");
        \\fn render(writer: *std.Io.Writer) !void {
        \\    try writer.print(
        \\        "hello",
        \\        .{},
        \\    );
        \\}
        \\
    ;
    var stats: Stats = .{};
    const filter: Filter = .{ .config = &config };
    const fixed = (try fixSource(testing.allocator, source, filter, &stats)).?;
    defer testing.allocator.free(fixed);

    try testing.expect(std.mem.find(u8, fixed, "try writer.writeAll(\"hello\");") != null);
}

test "fixSource: print with placeholders is untouched" {
    const config: Config = .{};
    const source =
        \\const std = @import("std");
        \\fn render(writer: *std.Io.Writer) !void {
        \\    try writer.print("{s}", .{"x"});
        \\}
        \\
    ;
    try testing.expectEqual(null, try fixWith(config, source));
}

test "fixSource: catch returning the payload becomes try" {
    const config: Config = .{};
    const source =
        \\fn work() !u32 {
        \\    return 1;
        \\}
        \\fn run() !void {
        \\    const x = work() catch |err| return err;
        \\    _ = x;
        \\}
        \\
    ;
    var stats: Stats = .{};
    const filter: Filter = .{ .config = &config };
    const fixed = (try fixSource(testing.allocator, source, filter, &stats)).?;
    defer testing.allocator.free(fixed);

    try testing.expect(std.mem.find(u8, fixed, "const x = try work();") != null);
}

test "fixSource: catch in return position is left for the user" {
    // `return work()` may be enough here, so the Z025 fix
    // would trade one diagnostic for another.
    const config: Config = .{};
    const source =
        \\fn work() !u32 {
        \\    return 1;
        \\}
        \\fn run() !u32 {
        \\    return work() catch |err| return err;
        \\}
        \\
    ;
    try testing.expectEqual(null, try fixWith(config, source));
}

test "fixSource: catch on a binary expression is left alone" {
    // `try foo() + bar()` means `(try foo()) + bar()`, which is not the same
    // program as `(foo() + bar()) catch ...`.
    const config: Config = .{ .rules = .{ .Z039 = .{ .enabled = false } } };
    const source =
        \\fn foo() !u32 {
        \\    return 1;
        \\}
        \\fn bar() u32 {
        \\    return 2;
        \\}
        \\fn run() !u32 {
        \\    const x = foo() + bar() catch |err| return err;
        \\    return x;
        \\}
        \\
    ;
    try testing.expectEqual(null, try fixWith(config, source));
}

test "fixSource: drops a redundant @as in a declaration" {
    const config: Config = .{};
    const source =
        \\const global: u32 = @as(u32, 1);
        \\
    ;
    var stats: Stats = .{};
    const filter: Filter = .{ .config = &config };
    const fixed = (try fixSource(testing.allocator, source, filter, &stats)).?;
    defer testing.allocator.free(fixed);
    try testing.expectEqualStrings("const global: u32 = 1;\n", fixed);
}

test "fixSource: drops a redundant @as in a return" {
    const config: Config = .{};
    const source =
        \\fn ret() u32 {
        \\    return @as(u32, 42);
        \\}
        \\
    ;
    var stats: Stats = .{};
    const filter: Filter = .{ .config = &config };
    const fixed = (try fixSource(testing.allocator, source, filter, &stats)).?;
    defer testing.allocator.free(fixed);
    try testing.expect(std.mem.find(u8, fixed, "return 42;") != null);
}

test "fixSource: drops a redundant @as in a call argument" {
    const config: Config = .{};
    const source =
        \\fn take(x: u32) void {
        \\    _ = x;
        \\}
        \\fn run() void {
        \\    take(@as(u32, 7));
        \\}
        \\
    ;
    var stats: Stats = .{};
    const filter: Filter = .{ .config = &config };
    const fixed = (try fixSource(testing.allocator, source, filter, &stats)).?;
    defer testing.allocator.free(fixed);
    try testing.expect(std.mem.find(u8, fixed, "take(7);") != null);
}

test "fixSource: leaves a multi-line @as alone" {
    const config: Config = .{};
    const source =
        \\const global: u32 = @as(
        \\    u32,
        \\    1,
        \\);
        \\
    ;
    try testing.expectEqual(null, try fixWith(config, source));
}

test "fixSource: escaped braces are not rewritten to writeAll" {
    // print collapses `{{` to `{`; writeAll does not, so the output would change.
    const config: Config = .{};
    const source =
        \\const std = @import("std");
        \\fn render(writer: *std.Io.Writer) !void {
        \\    try writer.print("{{}}", .{});
        \\}
        \\
    ;
    try testing.expectEqual(null, try fixWith(config, source));
}

test "fixSource: parenthesizes nested operators in one pass" {
    const fixed = (try fixWith(.{}, "pub const x = a / 3 % 200 * 7 | b << 8;\n")).?;
    defer testing.allocator.free(fixed);
    try testing.expectEqualStrings("pub const x = (((a / 3) % 200) * 7) | (b << 8);\n", fixed);
}
