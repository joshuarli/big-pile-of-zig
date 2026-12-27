const std = @import("std");
const regex = @import("root.zig");

const testing = std.testing;
const Span = regex.Span;

test "Python classes require explicit u, preserve ASCII folding and charge the NFA budget" {
    const a = testing.allocator;
    const opts: regex.Options = .{ .python_classes = true };
    for ([_]struct { []const u8, []const u8, bool }{
        .{ "\\w", "é", false },
        .{ "(?u)^\\w+$", "é９𐐀²Ⅷ_", true },
        .{ "(?u)\\w", "\u{301}", false },
        .{ "(?u)\\w", "\u{16ea0}", false },
        .{ "(?u)^[\\d]+$", "٣४", true },
        .{ "(?u)\\d", "²", false },
        .{ "(?u)^[^\\W\\d]+$", "é²", true },
        .{ "(?u)^\\s+$", "\u{1c}\u{1f}\u{a0}\u{3000}", true },
        .{ "(?u)\\s", "\u{200b}", false },
        .{ "(?ui)k", "K", false },
        .{ "(?u:\\w)\\w", "éé", false },
        .{ "(?u)\\w(?-u)\\w", "éa", true },
        .{ "(?u)eval\\b", "evalé", false },
        .{ "(?u)eval\\B", "evalé", true },
        .{ "(?u)eval\\b", "eval\u{301}", true },
        .{ "(?u)\\b²\\b", " ² ", true },
        .{ "(?u)\\bfoo\\b", " foo ", true },
    }) |case| {
        var re = try regex.Regex.compile(a, case[0], opts);
        defer re.deinit();
        var cache = try re.cache(a);
        defer cache.deinit();
        try testing.expectEqual(case[2], try re.isMatch(&cache, case[1]));
        try testing.expectEqual(case[2], try re.find(&cache, case[1]) != null);
    }
    var small = opts;
    small.limits.nfa = .literal("1KiB");
    try testing.expectError(error.TooLarge, regex.Regex.compile(a, "(?u)\\w", small));
}

test "class assertions report the first regex-lite class error" {
    const a = testing.allocator;
    try testing.expectEqualStrings("non-empty character class has no closing bracket", (try regex.refusal(a, "(?ui)\\A(?:^[)\\z")).?);
    try testing.expectEqualStrings("invalid escape sequence in character class", (try regex.refusal(a, "[\\z]")).?);
    try testing.expectEqualStrings("character class ranges must start and end with a single character", (try regex.refusal(a, "[a-\\z]")).?);
}

test "one scalar backreference preserves captures and branch priority" {
    const a = testing.allocator;
    const options: regex.Options = .{ .finite_backreference = true };
    var re = try regex.Regex.compile(a, "^([éx]?)(.*)(\\1)$", options);
    defer re.deinit();
    var cache = try re.cache(a);
    defer cache.deinit();
    var groups: [4]?Span = undefined;
    try testing.expectEqual(@as(usize, 4), re.captureCount());
    try testing.expect(try re.captures(&cache, "éaé", &groups));
    try testing.expectEqualDeep([4]?Span{
        .{ .start = 0, .end = 5 }, .{ .start = 0, .end = 2 }, .{ .start = 2, .end = 3 }, .{ .start = 3, .end = 5 },
    }, groups);
    try testing.expect(try re.captures(&cache, "xaé", &groups));
    try testing.expectEqualDeep([4]?Span{
        .{ .start = 0, .end = 4 }, .{ .start = 0, .end = 0 }, .{ .start = 0, .end = 4 }, .{ .start = 4, .end = 4 },
    }, groups);
    for ([_][]const u8{ "^(a)(a+)+\\1b$", "^(a)(b?)*\\1$" }) |pattern| {
        try testing.expectError(error.Invalid, regex.Regex.compile(a, pattern, options));
        try testing.expect(try regex.refusalWithOptions(a, pattern, options) == null);
    }
    var maximum = try regex.Regex.compile(a, "([abcdefghijklmnop]?)\\1", options);
    defer maximum.deinit();
    var maximum_cache = try maximum.cache(a);
    defer maximum_cache.deinit();
    const pair = (try maximum.find(&maximum_cache, "pp")).?;
    try testing.expectEqual(@as(usize, 2), pair.end);
    try testing.expect(try regex.refusalWithOptions(a, "(?P<n>x)(?P=n)", options) == null);
    try testing.expectError(error.Invalid, regex.Regex.compile(a, "(a)\\1", .{ .lookaround = true, .finite_backreference = true, .case_insensitive = true }));
    for ([_][]const u8{ "(x+)\\1", "(x)?\\1", "(x)\\1\\1", "([a-z])\\1", "(?i)(x)\\1", "(x)\\1|y", "(x)(a\\1)", "([abcdefghijklmnopq])\\1" }) |pattern| {
        try testing.expectError(error.Invalid, regex.Regex.compile(a, pattern, options));
        try testing.expect(try regex.refusalWithOptions(a, pattern, options) == null);
    }
}

test "lookaround is opt-in and lookbehind counts scalars" {
    const a = testing.allocator;
    const options: regex.Options = .{ .lookaround = true };
    for ([_][]const u8{ "(?=x)", "(?!x)", "(?<=x)", "(?<!x)" }) |pattern| {
        try testing.expectError(error.Unsupported, regex.Regex.compile(a, pattern, .{}));
        try testing.expectEqualStrings("look-around is not supported", (try regex.refusal(a, pattern)).?);
        try testing.expect(try regex.refusalWithOptions(a, pattern, options) == null);
    }
    for ([_][]const u8{ "(?<=a+)b", "(?<!a|bc)d", "(?<=é|ab)x", "(?<=(?:ab){1,2})x" }) |pattern| {
        try testing.expectError(error.Invalid, regex.Regex.compile(a, pattern, options));
        try testing.expectEqualStrings("look-behind requires fixed-width pattern", (try regex.refusalWithOptions(a, pattern, options)).?);
    }
    for ([_][]const u8{ "(?=(x))x", "(?<!(?P<z>z))x", "(x)\\1", "(?P<n>x)(?P=n)" }) |pattern| {
        if (regex.Regex.compile(a, pattern, options)) |compiled| {
            var unexpected = compiled;
            unexpected.deinit();
            return error.TestUnexpectedResult;
        } else |err| try testing.expect(err == error.Invalid or err == error.Unsupported);
        try testing.expect(try regex.refusalWithOptions(a, pattern, options) == null);
    }
    for ([_][]const u8{ "\\2(a)", "(a\\1)", "(?P=n)(?P<n>x)" }) |pattern|
        try testing.expectEqualStrings("invalid group reference", (try regex.refusalWithOptions(a, pattern, options)).?);
    var re = try regex.Regex.compile(a, "(?<=(?:é|x){2})(a)(?!b)(?=(?i)c)c", options);
    defer re.deinit();
    var cache = try re.cache(a);
    defer cache.deinit();
    var groups: [2]?Span = undefined;
    try testing.expect(try re.captures(&cache, "éxac", &groups));
    try testing.expectEqual(@as(?Span, .{ .start = 3, .end = 5 }), groups[0]);
    try testing.expectEqual(@as(?Span, .{ .start = 3, .end = 4 }), groups[1]);
    try testing.expect(!try re.isMatch(&cache, "éxaC"));
    try testing.expect(!try re.isMatch(&cache, "éac"));
    try testing.expect(try re.isMatch(&cache, "xxac"));
}

fn exerciseLookaround(allocator: std.mem.Allocator) !void {
    var re = try regex.Regex.compile(allocator, "(?<!\\S)x(?=(?!y)(?:\\s|$))", .{ .lookaround = true });
    defer re.deinit();
    var cache = try re.cache(allocator);
    defer cache.deinit();
    try testing.expect(try re.isMatch(&cache, " x "));
    try testing.expectEqual(@as(?Span, .{ .start = 3, .end = 4 }), try re.find(&cache, "ax x"));
}

test "lookaround compilation and search cache release partial allocations" {
    try testing.checkAllAllocationFailures(testing.allocator, exerciseLookaround, .{});
}

test "stored assertion rows enforce the configured oracle budget" {
    var limits = regex.regex_lite_limits;
    limits.oracle = .fromRaw(@sizeOf(usize));
    var re = try regex.Regex.compile(testing.allocator, "a(?=b)", .{ .lookaround = true, .limits = limits });
    defer re.deinit();
    var cache = try re.cache(testing.allocator);
    defer cache.deinit();
    const text: [@bitSizeOf(usize)]u8 = @splat('a');
    try testing.expectError(error.HaystackTooLong, re.find(&cache, &text));
    try testing.expect(!try re.isMatch(&cache, &text));
}

const Recorded = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const struct { path: []const u8, content_hex: []const u8 },
};

fn checkRecording(alloc: std.mem.Allocator, case: []const u8, origin: []const u8, actual: []const u8) !void {
    const path = try std.fmt.allocPrint(alloc, "tests/xsh-contract/regex/{s}/expected.zon", .{case});
    const source = try std.Io.Dir.cwd().readFileAllocOptions(
        testing.io,
        path,
        alloc,
        .limited(1024 * 1024),
        .@"1",
        0,
    );
    const terminated = try alloc.dupeSentinel(u8, source, 0);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    const recorded = try std.zon.parse.fromSlice(Recorded, .{
        .gpa = alloc,
        .arena = alloc,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
    try testing.expectEqualStrings(origin, recorded.origin);
    try testing.expectEqual(@as(i32, 0), recorded.status);
    try testing.expectEqual(@as(usize, 0), recorded.stderr_hex.len);
    try testing.expectEqual(@as(usize, 0), recorded.effects.len);
    const want = try alloc.alloc(u8, recorded.stdout_hex.len / 2);
    _ = try std.fmt.hexToBytes(want, recorded.stdout_hex);
    try testing.expectEqualStrings(want, actual);
    std.debug.print("xsh-contract: case regex/{s} pass\n", .{case});
}

fn boolText(value: bool) []const u8 {
    return if (value) "true" else "false";
}

const Found = struct {
    count: usize,
    first: ?Span,
};

fn findAllFirst(re: *const regex.Regex, cache: *regex.Cache, haystack: []const u8) !Found {
    var all = re.findAll(cache, haystack);
    var count: usize = 0;
    var first: ?Span = null;
    while (try all.next()) |span| {
        if (count == 0) first = span;
        count += 1;
    }
    return .{ .count = count, .first = first };
}

test "regex-lite scalar classes retain ASCII shorthands and folding" {
    const samples = [_]struct { pattern: []const u8, text: []const u8, matched: bool }{
        .{ .pattern = "[\\x00-\\x7f☀-♮]", .text = "♩", .matched = true },
        .{ .pattern = "[^\\x00-\\x7f🌀-🏺]", .text = "🌀", .matched = false },
        .{ .pattern = "[^\\x00-\\x7f🌀-🏺]", .text = "é", .matched = true },
        .{ .pattern = "\\xFF", .text = "ÿ", .matched = true },
        .{ .pattern = "(?-u)[☀-♮]", .text = "♩", .matched = true },
        .{ .pattern = "(?u)\\w", .text = "é", .matched = false },
        .{ .pattern = "(?u)\\ba", .text = "éa", .matched = true },
        .{ .pattern = "\\S", .text = " ", .matched = true },
        .{ .pattern = "(?i)[^aé]", .text = "A", .matched = false },
        .{ .pattern = "(?i)[^aé]", .text = "É", .matched = true },
    };
    for (samples) |sample| {
        var re = try regex.Regex.compile(testing.allocator, sample.pattern, .{});
        defer re.deinit();
        var cache = try re.cache(testing.allocator);
        defer cache.deinit();
        try testing.expectEqual(sample.matched, try re.isMatch(&cache, sample.text));
    }
    try testing.expectError(error.Invalid, regex.Regex.compile(testing.allocator, "[[☀-♮]]", .{}));
    try testing.expectError(error.Invalid, regex.Regex.compile(testing.allocator, "[a&&b]", .{}));
}

test "ported XSH case regex/module-basics matches the recorded observation" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var re = try regex.Regex.compile(a, "([A-Z]+)-(\\d+)", .{});
    defer re.deinit();
    var cache = try re.cache(a);
    defer cache.deinit();

    var groups: [3]?Span = undefined;
    _ = try re.captures(&cache, "ERR-42", &groups);
    var all = re.findAll(&cache, "ERR-42 OK-7");
    var count: usize = 0;
    var first: Span = undefined;
    while (try all.next()) |span| {
        if (count == 0) first = span;
        count += 1;
    }
    var replaced: std.Io.Writer.Allocating = .init(a);
    defer replaced.deinit();
    _ = try re.replace(&cache, &replaced.writer, "ERR-42", "$1:$2", &groups, null);

    var dynamic = try regex.Regex.compile(a, "[0-9]+", .{});
    defer dynamic.deinit();
    var dynamic_cache = try dynamic.cache(a);
    defer dynamic_cache.deinit();

    const actual = try std.fmt.allocPrint(a,
        "matches={s}\nc0={s} c1={s} c2={s}\nn={d} e0={d} s0={d}\nreplace={s}\ndynamic={s}\n",
        .{
            boolText(try re.isMatch(&cache, "ERR-42")),
            "ERR-42", "ERR", "42",
            count, first.end, first.start,
            try replaced.toOwnedSlice(),
            boolText(try dynamic.isMatch(&dynamic_cache, "42")),
        },
    );
    try checkRecording(a, "module-basics", "tests/xsh/stdlib/regex.xsh::test_regex_module_and_methods", actual);
}

test "ported XSH case regex/literals matches the recorded observation" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var re = try regex.Regex.compile(a, "(?i)^\\s*[a-z_]+=([0-9]+)$", .{});
    defer re.deinit();
    var cache = try re.cache(a);
    defer cache.deinit();
    var groups: [2]?Span = undefined;
    _ = try re.captures(&cache, "SIZE=42", &groups);
    var replaced: std.Io.Writer.Allocating = .init(a);
    defer replaced.deinit();
    _ = try re.replace(&cache, &replaced.writer, "SIZE=42", "$1", &groups, null);

    var words = try regex.Regex.compile(a, "[a-z]+", .{});
    defer words.deinit();
    var words_cache = try words.cache(a);
    defer words_cache.deinit();
    var all = words.findAll(&words_cache, "a 1 bc");
    var count: usize = 0;
    var first: Span = undefined;
    while (try all.next()) |span| {
        if (count == 0) first = span;
        count += 1;
    }

    var escaped = try regex.Regex.compile(a, "\\$\\{literal\\}", .{});
    defer escaped.deinit();
    var escaped_cache = try escaped.cache(a);
    defer escaped_cache.deinit();

    var extended = try regex.Regex.compile(a, "(?x)\n  ^ (a+) # repeated letters\n  (b+) $\n", .{});
    defer extended.deinit();
    var extended_cache = try extended.cache(a);
    defer extended_cache.deinit();

    const actual = try std.fmt.allocPrint(a,
        "size={s}\nc1={s}\nreplace={s}\nn={d} e0={d}\nescaped={s}\nextended={s}\n",
        .{
            boolText(try re.isMatch(&cache, "  SIZE=42")),
            "42",
            try replaced.toOwnedSlice(),
            count, first.end,
            boolText(try escaped.isMatch(&escaped_cache, "${literal}")),
            boolText(try extended.isMatch(&extended_cache, "aabb")),
        },
    );
    try checkRecording(a, "literals", "tests/xsh/regex-literals.xsh::test_regex_literals_preserve_raw_patterns_and_existing_operations", actual);
}

test "ported XSH case regex/utf8-defaults matches the recorded observation" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var re = try regex.Regex.compile(a, "^é+$", .{});
    defer re.deinit();
    var cache = try re.cache(a);
    defer cache.deinit();
    const found = (try re.find(&cache, "éé")).?;
    var dynamic = try regex.Regex.compile(a, "[0-9]+", .{});
    defer dynamic.deinit();
    var dynamic_cache = try dynamic.cache(a);
    defer dynamic_cache.deinit();

    const actual = try std.fmt.allocPrint(a, "utf8={s}\nend={d}\ndynamic={s}\n", .{
        boolText(try re.isMatch(&cache, "éé")),
        found.end,
        boolText(try dynamic.isMatch(&dynamic_cache, "42")),
    });
    try checkRecording(a, "utf8-defaults", "tests/xsh/regex-literals.xsh::test_regex_literal_defaults_and_dynamic_compile_errors", actual);
}

test "ported XSH case regex/ascii-classes matches the recorded observation" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var digit = try regex.Regex.compile(a, "\\d+", .{});
    defer digit.deinit();
    var digit_cache = try digit.cache(a);
    defer digit_cache.deinit();
    const d = try findAllFirst(&digit, &digit_cache, "١٢3");

    var word = try regex.Regex.compile(a, "\\w+", .{});
    defer word.deinit();
    var word_cache = try word.cache(a);
    defer word_cache.deinit();
    const w = try findAllFirst(&word, &word_cache, "éa_");

    var space = try regex.Regex.compile(a, "\\s+", .{});
    defer space.deinit();
    var space_cache = try space.cache(a);
    defer space_cache.deinit();
    const s = try findAllFirst(&space, &space_cache, "a b");
    const nbsp = try findAllFirst(&space, &space_cache, "a b");

    var ci = try regex.Regex.compile(a, "(?i)ABC", .{});
    defer ci.deinit();
    var ci_cache = try ci.cache(a);
    defer ci_cache.deinit();
    var ci_eacute = try regex.Regex.compile(a, "(?i)é", .{});
    defer ci_eacute.deinit();
    var ci_eacute_cache = try ci_eacute.cache(a);
    defer ci_eacute_cache.deinit();
    var ci_kelvin = try regex.Regex.compile(a, "(?i)k", .{});
    defer ci_kelvin.deinit();
    var ci_kelvin_cache = try ci_kelvin.cache(a);
    defer ci_kelvin_cache.deinit();

    const actual = try std.fmt.allocPrint(a,
        "digit={d}:{d}:{d}\nword={d}:{d}:{d}\nspace={d}:{d}:{d} nbsp={d}\nci_ascii={s} ci_eacute={s} ci_kelvin={s}\n",
        .{
            d.count, d.first.?.start, d.first.?.end,
            w.count, w.first.?.start, w.first.?.end,
            s.count, s.first.?.start, s.first.?.end,
            nbsp.count,
            boolText(try ci.isMatch(&ci_cache, "abc")),
            boolText(try ci_eacute.isMatch(&ci_eacute_cache, "É")),
            boolText(try ci_kelvin.isMatch(&ci_kelvin_cache, "K")),
        },
    );
    try checkRecording(a, "ascii-classes", "xsh-88c37ad::regex-lite-ascii-classes", actual);
}

test "ported XSH case regex/ascii-boundaries matches the recorded observation" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var boundary = try regex.Regex.compile(a, "\\ba", .{});
    defer boundary.deinit();
    var boundary_cache = try boundary.cache(a);
    defer boundary_cache.deinit();

    var tail = try regex.Regex.compile(a, "a\\b", .{});
    defer tail.deinit();
    var tail_cache = try tail.cache(a);
    defer tail_cache.deinit();

    var both = try regex.Regex.compile(a, "\\b\\w+\\b", .{});
    defer both.deinit();
    var both_cache = try both.cache(a);
    defer both_cache.deinit();
    const b1 = try findAllFirst(&both, &both_cache, "éa");
    const b2 = try findAllFirst(&both, &both_cache, "aé");

    var not_boundary = try regex.Regex.compile(a, "\\Bé", .{});
    defer not_boundary.deinit();
    var not_boundary_cache = try not_boundary.cache(a);
    defer not_boundary_cache.deinit();

    const actual = try std.fmt.allocPrint(a,
        "ea={s} space_a={s}\na_e={s}\nword_ea={d}:{d}:{d} word_ae={d}:{d}:{d}\nnot_boundary={s}\n",
        .{
            boolText(try boundary.isMatch(&boundary_cache, "éa")),
            boolText(try boundary.isMatch(&boundary_cache, " a")),
            boolText(try tail.isMatch(&tail_cache, "aé")),
            b1.count, b1.first.?.start, b1.first.?.end,
            b2.count, b2.first.?.start, b2.first.?.end,
            boolText(try not_boundary.isMatch(&not_boundary_cache, "aé")),
        },
    );
    try checkRecording(a, "ascii-boundaries", "xsh-88c37ad::regex-lite-ascii-word-boundaries", actual);
}

test "resource limits reject pathological patterns within a bound" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const started = std.Io.Timestamp.now(testing.io, .awake);

    var counted = try regex.Regex.compile(a, "a{1001}", .{});
    counted.deinit();
    try testing.expectError(error.TooLarge, regex.Regex.compile(a, "a{100001}", .{}));
    try testing.expectError(error.TooLarge, regex.Regex.compile(a, "(a{1000}){1000}", .{}));
    var nested: [600]u8 = undefined;
    @memset(nested[0..300], '(');
    @memset(nested[300..], ')');
    try testing.expectError(error.TooLarge, regex.Regex.compile(a, &nested, .{}));

    const haystack = a.alloc(u8, 20_000) catch unreachable;
    @memset(haystack, 'a');
    var linear = try regex.Regex.compile(a, "(a+)+", .{});
    defer linear.deinit();
    var cache = try linear.cache(a);
    defer cache.deinit();
    try testing.expect(try linear.isMatch(&cache, haystack));
    const elapsed = std.Io.Timestamp.durationTo(started, std.Io.Timestamp.now(testing.io, .awake));
    try testing.expect(elapsed.nanoseconds < 2 * std.time.ns_per_s);
}

test "checking a pattern gives compilation's verdict at every cache limit" {
    const a = testing.allocator;
    const base: regex.Options = .{ .lookaround = true, .finite_backreference = true, .python_classes = true };
    for ([_][]const u8{
        "",                    "a",                     "^release-([0-9a-f]{40})$", "(?u)^\\w+(?:::\\w+)+$",
        "(?u)[^\\W\\d]{3,40}", "(a)(b)+(?:c|d|e)\\w{3}", "(?:x|yy|zzz|[^a]){0,90}",  "[α-ωА-я]+=(é|ab)?$",
        "(?:(?u:\\s*)a|b){60}", "\\bend$",               "(?<=é|a)x(?!y)",           "^(['\"]?)([0-9]+)(\\1)$",
    }) |pattern| {
        var re = try regex.Regex.compile(a, pattern, base);
        const need = re.inner.cacheBytes();
        re.deinit();
        try regex.Regex.check(a, pattern, base);
        var tight = base;
        tight.limits.cache = .fromRaw(need);
        try regex.Regex.check(a, pattern, tight);
        tight.limits.cache = .fromRaw(need - 1);
        try testing.expectError(error.TooLarge, regex.Regex.compile(a, pattern, tight));
        try testing.expectError(error.TooLarge, regex.Regex.check(a, pattern, tight));
        // The least automaton limit that compiles, and one below it.
        var least = base;
        var low: usize = 1;
        var high: usize = base.limits.nfa.raw();
        while (low < high) {
            least.limits.nfa = .fromRaw((low + high) / 2);
            if (regex.Regex.compile(a, pattern, least)) |compiled| {
                var made = compiled;
                made.deinit();
                high = (low + high) / 2;
            } else |_| low = (low + high) / 2 + 1;
        }
        for ([_]usize{ low - 1, low, low + low / 4, 2 * low, 8 * low }) |limit| {
            least.limits.nfa = .fromRaw(limit);
            const verdict = if (regex.Regex.compile(a, pattern, least)) |compiled| blk: {
                var made = compiled;
                made.deinit();
                break :blk {};
            } else |err| err;
            try testing.expectEqual(verdict, regex.Regex.check(a, pattern, least));
        }
    }
    for ([_][]const u8{ "(", "[z-a]", "a{100001}", "(a{1000}){1000}", "\\p{L}", "(?<=é|ab)x", "*a", "(?P<n>a)(?P<n>b)" }) |pattern| {
        const refused = if (regex.Regex.compile(a, pattern, base)) |_| return error.TestUnexpectedResult else |err| err;
        try testing.expectError(refused, regex.Regex.check(a, pattern, base));
    }
}

test "regex-lite syntax gaps and invalid patterns fail to compile" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectError(error.Unsupported, regex.Regex.compile(a, "\\p{L}", .{}));
    try testing.expectError(error.Unsupported, regex.Regex.compile(a, "\\pL", .{}));
    try testing.expectError(error.Unsupported, regex.Regex.compile(a, "(?=a)a", .{}));
    try testing.expectError(error.Invalid, regex.Regex.compile(a, "(", .{}));
    var literal_backslash_p = try regex.Regex.compile(a, "\\\\p", .{});
    defer literal_backslash_p.deinit();
}

test "scoped Unicode flags keep scalar matching and ASCII character properties" {
    const a = testing.allocator;
    const cases = [_]struct {
        pattern: []const u8,
        input: []const u8,
        replacement: []const u8,
        expected: []const u8,
    }{
        .{ .pattern = "(?-u:^\\W+$)", .input = "é", .replacement = "nonword", .expected = "nonword" },
        .{ .pattern = "(?iu:k)", .input = "KK", .replacement = "X", .expected = "XK" },
    };
    for (cases) |case| {
        var compiled = try regex.Regex.compile(a, case.pattern, .{});
        defer compiled.deinit();

        var cache = try compiled.cache(a);
        defer cache.deinit();

        var output: std.Io.Writer.Allocating = .init(a);
        defer output.deinit();

        var groups: [1]?Span = undefined;
        _ = try compiled.replace(&cache, &output.writer, case.input, case.replacement, &groups, null);
        try testing.expectEqualStrings(case.expected, output.written());
    }
}

test "dot matches one scalar value outside bracket classes" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var split = try regex.Regex.compile(a, "^([0-9]*)(.*)$", .{});
    defer split.deinit();
    var cache = try split.cache(a);
    defer cache.deinit();
    var groups: [3]?regex.Span = undefined;
    try testing.expect(try split.captures(&cache, "12éb", &groups));
    try testing.expectEqual(@as(usize, 0), groups[1].?.start);
    try testing.expectEqual(@as(usize, 2), groups[1].?.end);
    try testing.expectEqual(@as(usize, 2), groups[2].?.start);
    try testing.expectEqual(@as(usize, 5), groups[2].?.end);

    var single = try regex.Regex.compile(a, "^a.b$", .{});
    defer single.deinit();
    var single_cache = try single.cache(a);
    defer single_cache.deinit();
    try testing.expect(try single.isMatch(&single_cache, "aéb"));
    try testing.expect(!(try single.isMatch(&single_cache, "a\nb")));
    try testing.expect(!(try single.isMatch(&single_cache, "aéeb")));

    var literal = try regex.Regex.compile(a, "([.])(\\.)", .{});
    defer literal.deinit();
    var literal_cache = try literal.cache(a);
    defer literal_cache.deinit();
    try testing.expect(try literal.isMatch(&literal_cache, "x.."));
    try testing.expect(!(try literal.isMatch(&literal_cache, "x.x")));
}

test "compile reports allocation failure" {
    var failing = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = 0 });
    try testing.expectError(error.OutOfMemory, regex.Regex.compile(failing.allocator(), "a+", .{}));
}

test "refusal names regex-lite's reason and accepts what compiles" {
    const a = testing.allocator;
    const cases = [_]struct { pattern: []const u8, message: ?[]const u8 }{
        .{ .pattern = "(", .message = "found open group without closing ')'" },
        .{ .pattern = ")", .message = "found closing ')' without matching '('" },
        .{ .pattern = "[", .message = "found unclosed character class" },
        .{ .pattern = "[a-", .message = "non-empty character class has no closing bracket after dash" },
        .{ .pattern = "a{2,1}", .message = "found counted repetition with a min bigger than its max" },
        .{ .pattern = "a{1,", .message = "found counted repetition operator with a comma that is unclosed" },
        .{ .pattern = "(?i", .message = "expected ':' or ')' to end inline flags, but got end of pattern" },
        .{ .pattern = "(?ii)", .message = "duplicate inline flag is not allowed" },
        .{ .pattern = "(?=a)", .message = "look-around is not supported" },
        .{ .pattern = "\\pL", .message = "Unicode character classes are not supported" },
        .{ .pattern = "\\1", .message = "backreferences are not supported" },
        .{ .pattern = "(?ms)^x.y$", .message = null },
        .{ .pattern = "(?x) a b # comment", .message = null },
    };
    for (cases) |case| {
        const message = try regex.refusal(a, case.pattern);
        if (case.message) |expected| {
            try testing.expectEqualStrings(expected, message.?);
        } else {
            try testing.expectEqual(@as(?[]const u8, null), message);
        }
    }
}

test "inline flags select multi-line, dot-all and swapped greed" {
    const a = testing.allocator;
    var multi = try regex.Regex.compile(a, "(?m)^b+", .{});
    defer multi.deinit();
    var multi_cache = try multi.cache(a);
    defer multi_cache.deinit();
    try testing.expectEqual(@as(?Span, .{ .start = 2, .end = 4 }), try multi.find(&multi_cache, "a\nbb"));
    var dot = try regex.Regex.compile(a, "(?s)a.b", .{});
    defer dot.deinit();
    var dot_cache = try dot.cache(a);
    defer dot_cache.deinit();
    try testing.expect(try dot.isMatch(&dot_cache, "a\nb"));
    var lazy = try regex.Regex.compile(a, "(?U)a+", .{});
    defer lazy.deinit();
    var lazy_cache = try lazy.cache(a);
    defer lazy_cache.deinit();
    try testing.expectEqual(@as(?Span, .{ .start = 0, .end = 1 }), try lazy.find(&lazy_cache, "aaa"));
}

/// Hands out memory full of one byte, and counts how much of the large blocks still holds it.
const Filled = struct {
    child: std.mem.Allocator,
    byte: u8,
    large: usize = 0,
    untouched: usize = 0,

    fn allocator(self: *Filled) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = std.mem.Allocator.noResize, .remap = std.mem.Allocator.noRemap, .free = free } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ra: usize) ?[*]u8 {
        const self: *Filled = @ptrCast(@alignCast(ctx));
        const memory = self.child.rawAlloc(len, alignment, ra) orelse return null;
        @memset(memory[0..len], self.byte);
        return memory;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ra: usize) void {
        const self: *Filled = @ptrCast(@alignCast(ctx));
        if (memory.len >= 128 * 1024) {
            self.large += memory.len;
            self.untouched += std.mem.count(u8, memory, &.{self.byte});
        }
        self.child.rawFree(memory, alignment, ra);
    }
};

test "a cache leaves most of its memory unwritten and never reads it first" {
    const patterns = [_][]const u8{ "[-_.]+", "^clang-?\\d+$", "(a|b)*c(d+)", "(?i)x[a-z]+\\b" };
    const long: [300][9]u8 = @splat("clang-17 ".*);
    const texts = [_][]const u8{ "", "clang-17", "abababcddd", "-- X_ray. xyz abcd", std.mem.sliceAsBytes(&long) };
    for ([_]u8{ 0x00, 0x01, 0xff }) |byte| {
        var filled: Filled = .{ .child = testing.allocator, .byte = byte };
        for (patterns) |pattern| {
            var re = try regex.Regex.compile(testing.allocator, pattern, .{});
            defer re.deinit();
            var plain = try re.cache(testing.allocator);
            defer plain.deinit();
            var cache = try re.cache(filled.allocator());
            defer cache.deinit();
            for (texts) |text| {
                var want: [3]?Span = undefined;
                var got: [3]?Span = undefined;
                const n = re.captureCount();
                try testing.expectEqual(try re.captures(&plain, text, want[0..n]), try re.captures(&cache, text, got[0..n]));
                try testing.expectEqualDeep(want[0..n], got[0..n]);
                var a = re.findAll(&plain, text);
                var b = re.findAll(&cache, text);
                while (try a.next()) |span| try testing.expectEqualDeep(@as(?Span, span), try b.next());
                try testing.expectEqual(null, try b.next());
            }
        }
        // The state tables are the exception: a cache starts with them zeroed.
        try testing.expect(filled.large > 8 << 20);
        try testing.expect(filled.untouched * 4 > filled.large * 3);
    }
}

test "a group under {0} is no group, as in regex-lite" {
    const a = testing.allocator;
    for ([_]struct { []const u8, usize }{
        .{ "b(a){0}", 1 },
        .{ "b(?:(a)|(c)){0}", 1 },
        .{ "(b)(?P<n>a){0}", 2 },
        .{ "(a){0}(b)", 3 },
        .{ "(b)(a)?", 3 },
    }) |case| {
        var re = try regex.Regex.compile(a, case[0], .{});
        defer re.deinit();
        try testing.expectEqual(case[1], re.captureCount());
        var cache = try re.cache(a);
        defer cache.deinit();
        var groups: [3]?Span = undefined;
        try testing.expect(try re.captures(&cache, "b", groups[0..case[1]]));
        try testing.expectEqual(@as(?Span, .{ .start = 0, .end = 1 }), groups[0]);
    }
}

test "a lookbehind may hold anything under {0}, as in regex-lite" {
    const a = testing.allocator;
    var re = try regex.Regex.compile(a, "(?<=x(?:a?){0})b", .{ .lookaround = true });
    defer re.deinit();
    var cache = try re.cache(a);
    defer cache.deinit();
    try testing.expectEqual(@as(?Span, .{ .start = 2, .end = 3 }), try re.find(&cache, "bxb"));
    try testing.expectError(error.Invalid, regex.Regex.compile(a, "(?<=x(?:a?){1})b", .{ .lookaround = true }));
}

test "a count after inline flags repeats what is before them, as in regex-lite" {
    const a = testing.allocator;
    var re = try regex.Regex.compile(a, "^xa(?i)(?s)*b$", .{});
    defer re.deinit();
    var cache = try re.cache(a);
    defer cache.deinit();
    for ([_][]const u8{ "xb", "xaaB" }) |text| try testing.expect(try re.isMatch(&cache, text));
    // The flag holds only after its place.
    try testing.expect(!try re.isMatch(&cache, "xaAb"));
    for ([_][]const u8{ "(?i)*", "a|(?i)*", "a(?U)*" }) |pattern| try testing.expectError(error.Invalid, regex.Regex.compile(a, pattern, .{}));
}

test "the backtracker finds what regex-lite finds" {
    const a = testing.allocator;
    const Case = struct { pattern: []const u8, text: []const u8, spans: []const ?Span };
    for ([_]Case{
        .{ .pattern = "(?<!`)(`+)(?!`)((?:(?!\n[ \t]*\n)[\\s\\S])+?)(?<!`)\\1(?!`)", .text = "a ``b ` c`` d", .spans = &.{ .{ .start = 2, .end = 11 }, .{ .start = 2, .end = 4 }, .{ .start = 4, .end = 9 } } },
        .{ .pattern = "(?!(z))(a)", .text = "a", .spans = &.{ .{ .start = 0, .end = 1 }, null, .{ .start = 0, .end = 1 } } },
        .{ .pattern = "(?=(\\d+))a?\\d", .text = "a12", .spans = &.{ .{ .start = 1, .end = 2 }, .{ .start = 1, .end = 3 } } },
        .{ .pattern = "^(a*)*\\1b", .text = "aab", .spans = &.{ .{ .start = 0, .end = 3 }, .{ .start = 2, .end = 2 } } },
        .{ .pattern = "(?i)(?P<q>ab)-(?P=q)", .text = "Ab-aB", .spans = &.{ .{ .start = 0, .end = 5 }, .{ .start = 0, .end = 2 } } },
        .{ .pattern = "(?<=\u{e9})x|(a){0}(b)\\2", .text = "xbb", .spans = &.{ .{ .start = 1, .end = 3 }, null, .{ .start = 1, .end = 2 } } },
        .{ .pattern = "(?u)(\\w+) \\1", .text = "\u{e9}t\u{e9} \u{e9}t\u{e9}", .spans = &.{ .{ .start = 0, .end = 11 }, .{ .start = 0, .end = 5 } } },
    }) |case| {
        var message: []const u8 = "";
        var program = (try regex.Backtrack.compile(a, case.pattern, &message)).?;
        defer program.deinit();
        var cache: regex.Backtrack.Cache = try .init(a, &program);
        defer cache.deinit();
        try testing.expect(try program.search(&cache, case.text, 0));
        try testing.expectEqual(case.spans.len, program.captureCount());
        for (case.spans, 0..) |span, index| try testing.expectEqual(span, cache.group(index));
    }
}

test "the backtracker replaces matches and never repeats an empty one" {
    const a = testing.allocator;
    for ([_][4][]const u8{
        .{ "(?P<c>.)(?P=c)", "aabbc dd", "$c", "abc d" },
        .{ "(?=b)", "abb", "-", "a-b-b" },
        .{ "(a)(?!b)", "ab a", "${1}1$$$2$x$1a$", "ab a1$$" },
        .{ "(a)\\1", "aa", "${+1}${++1}${01}", "aa" },
    }) |case| {
        var message: []const u8 = "";
        var program = (try regex.Backtrack.compile(a, case[0], &message)).?;
        defer program.deinit();
        var cache: regex.Backtrack.Cache = try .init(a, &program);
        defer cache.deinit();
        var output: std.Io.Writer.Allocating = .init(a);
        defer output.deinit();
        try program.replace(&cache, &output.writer, case[1], case[2]);
        try testing.expectEqualStrings(case[3], output.written());
    }
}

test "unspaced drops the spaces of counted repetitions alone" {
    const a = testing.allocator;
    const spelled = (try regex.Backtrack.unspaced(a, "(?u)[{1, 2}]a{ 1 , 2 }? b{3,}")).?;
    defer a.free(spelled);
    try testing.expectEqualStrings("(?u)[{1, 2}]a{1,2}? b{3,}", spelled);
    for ([_][]const u8{ "a{1,2} b", "a{1, 2", "a{2, 1}", "a{1, }" }) |pattern| try testing.expectEqual(null, try regex.Backtrack.unspaced(a, pattern));
}

test "the backtracker gives up on exponential work and refuses what regex-lite refuses" {
    const a = testing.allocator;
    var message: []const u8 = "";
    var program = (try regex.Backtrack.compile(a, "(a+)+\\1b", &message)).?;
    defer program.deinit();
    var cache: regex.Backtrack.Cache = try .init(a, &program);
    defer cache.deinit();
    try testing.expectError(error.BacktrackLimit, program.search(&cache, &@as([60]u8, @splat('a')), 0));
    try testing.expectEqual(null, try regex.Backtrack.compile(a, "\\(?=a", &message));
    for ([_][2][]const u8{
        .{ "(?<=a+)b", "look-behind requires fixed-width pattern" },
        .{ "(a\\1)", "invalid group reference" },
        .{ "(?=a", "found open group without closing ')'" },
        .{ "[z-a]", "invalid range in character class" },
        .{ "a{2,1}", "found counted repetition with a min bigger than its max" },
        .{ "(?:a{1000}){400}", "compiled regex exceeded size limit" },
        .{ &(@as([60]u8, @splat('(')) ++ @as([60]u8, @splat(')'))), "pattern has too much nesting" },
    }) |case| try testing.expectEqualStrings(case[1], (try regex.Backtrack.refusal(a, case[0])).?);
    try testing.checkAllAllocationFailures(a, struct {
        fn run(gpa: std.mem.Allocator) !void {
            var ignored: []const u8 = "";
            var compiled = (try regex.Backtrack.compile(gpa, "(?:a|(b)\\1)+(?<!a)", &ignored)).?;
            defer compiled.deinit();
            var state: regex.Backtrack.Cache = try .init(gpa, &compiled);
            defer state.deinit();
            try testing.expect(try compiled.search(&state, "aabb", 0));
        }
    }.run, .{});
}
