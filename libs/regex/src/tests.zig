const std = @import("std");
const regex = @import("root.zig");

const testing = std.testing;
const Span = regex.Span;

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
}

fn boolText(value: bool) []const u8 {
    return if (value) "true" else "false";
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

test "resource limits reject pathological patterns within a bound" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const started = std.Io.Timestamp.now(testing.io, .awake);

    try testing.expectError(error.TooLarge, regex.Regex.compile(a, "a{1001}", .{}));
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

test "regex-lite syntax gaps and invalid patterns fail to compile" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectError(error.Unsupported, regex.Regex.compile(a, "\\p{L}", .{}));
    try testing.expectError(error.Unsupported, regex.Regex.compile(a, "(?=a)a", .{}));
    try testing.expectError(error.Invalid, regex.Regex.compile(a, "(", .{}));
    var literal_backslash_p = try regex.Regex.compile(a, "\\\\p", .{});
    defer literal_backslash_p.deinit();
}

test "compile reports allocation failure" {
    var failing = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = 0 });
    try testing.expectError(error.OutOfMemory, regex.Regex.compile(failing.allocator(), "a+", .{}));
}
