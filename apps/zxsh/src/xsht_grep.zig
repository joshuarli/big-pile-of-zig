const std = @import("std");
const zxsh = @import("zxsh.zig");
const ast = zxsh.ast;
const surface = @import("xsht_grep_match.zig");
const Bindings = surface.Bindings;
const supported = surface.supported;
const metaName = surface.metaName;

const LoopHead = struct { index: ?[]const u8, name: []const u8, iterable: *const ast.Expr };

pub const Pattern = union(enum) { expression: *const ast.Expr, loop: LoopHead, invalid: []const u8, unsupported };

pub fn parse(arena: std.mem.Allocator, text: []const u8) !Pattern {
    const trimmed = std.mem.trimStart(u8, text, " \t\r\n");
    const loop = trimmed.len > 3 and std.mem.startsWith(u8, trimmed, "for") and std.ascii.isWhitespace(trimmed[3]);
    const wrapped = if (loop)
        try std.fmt.allocPrint(arena, "{s} {{}}", .{text})
    else
        try std.fmt.allocPrint(arena, "let _x = {s}", .{text});
    const source = try zxsh.Source.init(arena, "<pattern>", wrapped);
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    const program = try zxsh.parser.parseFile(arena, source, source.files[0], 0, &diagnostics);
    if (diagnostics.has()) return .{ .invalid = diagnostics.ordered()[0].message };
    if (program.stmts.len == 0) return .{ .invalid = "no statements" };
    const first = program.stmts[0];
    if (loop) {
        if (program.stmts.len != 1 or first.kind != .@"for") return .{ .invalid = "expected one `for` loop head" };
        const iteration = first.kind.@"for";
        const head = iteration.head(false);
        if (head.item != .name) return .{ .invalid = "a `for` pattern binds names or metavariables" };
        if (!supported(head.source) or iteration.pipeline or iteration.body.stmts.len != 0) return .unsupported;
        return .{ .loop = .{ .index = head.index, .name = head.item.name, .iterable = head.source } };
    }
    if (program.stmts.len != 1 or first.kind != .let) return .{ .invalid = "unexpected form" };
    if (!supported(first.kind.let.value)) return .unsupported;
    return .{ .expression = first.kind.let.value };
}

const Span = @import("source.zig").Span;
const Match = struct { span: Span, bindings: Bindings };

fn scopeQuery(node: *const ast.Expr) ?*const ast.Stmt {
    var expression = node;
    while (expression.kind == .paren) expression = expression.kind.paren;
    return if (expression.kind == .scope) expression.kind.scope else null;
}

fn find(arena: std.mem.Allocator, pattern: Pattern, source: zxsh.Source) ![]Match {
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    const program = try zxsh.parser.parseFile(arena, source, source.files[0], 0, &diagnostics);
    if (diagnostics.has()) return &.{};
    const nodes = try arena.alloc(?*const ast.Expr, program.expr_count);
    @memset(nodes, null);
    var loops: std.ArrayList(*const ast.Stmt) = .empty;
    var scopes: std.ArrayList(*const ast.Stmt) = .empty;
    const query_scope = if (pattern == .expression) scopeQuery(pattern.expression) else null;
    try visit(arena, program.stmts, nodes, if (pattern == .loop) &loops else null, if (query_scope != null) &scopes else null);
    var found: std.ArrayList(Match) = .empty;
    var bindings: Bindings = .empty;
    switch (pattern) {
        .expression => |query| {
            if (query_scope) |scope| {
                // Scope expressions wrap the same written statement kind as
                // direct scopes. Match that statement once by its real span.
                var seen: std.AutoHashMapUnmanaged(Span, void) = .empty;
                for (scopes.items) |statement| {
                    if ((try seen.getOrPut(arena, statement.span)).found_existing) continue;
                    bindings.clearRetainingCapacity();
                    if (try surface.matchScope(arena, source.text, &bindings, scope, statement))
                        try found.append(arena, .{ .span = statement.span, .bindings = try bindings.clone(arena) });
                }
            } else for (nodes) |maybe_expr| {
                const expr = maybe_expr orelse continue;
                if (expr.kind == .spread or expr.kind == .named_spread) continue;
                bindings.clearRetainingCapacity();
                if (try surface.matchNode(arena, source.text, &bindings, query, expr)) try found.append(arena, .{ .span = expr.span, .bindings = try bindings.clone(arena) });
            }
        },
        .loop => |query| for (loops.items) |statement| {
            const head = statement.kind.@"for".head(false);
            if ((head.index == null) != (query.index == null)) continue;
            if (query.index) |name| if (!metaName(name) and !std.mem.eql(u8, name, head.index.?)) continue;
            if (!metaName(query.name) and (head.item != .name or !std.mem.eql(u8, query.name, head.item.name))) continue;
            bindings.clearRetainingCapacity();
            if (try surface.matchNode(arena, source.text, &bindings, query.iterable, head.source)) try found.append(arena, .{ .span = statement.span, .bindings = .empty });
        },
        else => unreachable,
    }
    std.mem.sort(Match, found.items, {}, struct {
        fn lessThan(_: void, a: Match, b: Match) bool {
            return a.span.start < b.span.start or (a.span.start == b.span.start and a.span.end > b.span.end);
        }
    }.lessThan);
    return found.items;
}

pub fn matches(arena: std.mem.Allocator, pattern: Pattern, source: zxsh.Source) ![]const u32 {
    const found = try find(arena, pattern, source);
    const offsets = try arena.alloc(u32, found.len);
    for (found, offsets) |m, *offset| offset.* = m.span.start;
    return offsets;
}

pub fn replacements(arena: std.mem.Allocator, pattern: Pattern, template: []const u8, source: zxsh.Source) ![]zxsh.diag.SourceEdit {
    const prefix = "let _x = ";
    const text = try std.fmt.allocPrint(arena, "{s}{s}", .{ prefix, template });
    const replacement = try zxsh.Source.init(arena, "<replacement>", text);
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    const program = try zxsh.parser.parse(arena, replacement, &diagnostics);
    if (diagnostics.has()) return &.{};
    if (program.stmts.len != 1 or program.stmts[0].kind != .let) return &.{};
    const root = program.stmts[0].kind.let.value;
    const nodes = try arena.alloc(?*const ast.Expr, program.expr_count);
    @memset(nodes, null);
    try visit(arena, program.stmts, nodes, null, null);
    var edits: std.ArrayList(zxsh.diag.SourceEdit) = .empty;
    var end: u32 = 0;
    for (try find(arena, pattern, source)) |m| {
        if (m.span.start < end) continue;
        if (root.kind != .retry_delays and root.kind != .retry_backoff and root.kind != .scalar_match) {
            const replacement_text = (try surface.renderTemplate(arena, root, text, &m.bindings, source.text)) orelse continue;
            try edits.append(arena, .{ .span = m.span, .replacement = replacement_text });
            end = m.span.end;
            continue;
        }
        var splice: std.ArrayList(zxsh.diag.SourceEdit) = .empty;
        for (nodes) |maybe_expr| {
            const expr = maybe_expr orelse continue;
            if (expr.kind != .name) continue;
            const bound = m.bindings.get(expr.kind.name) orelse continue;
            try splice.append(arena, .{ .span = expr.span, .replacement = source.slice(bound) });
        }
        const substituted = (try @import("handler_tools.zig").applyEdits(arena, text, splice.items)) orelse continue;
        try edits.append(arena, .{ .span = m.span, .replacement = substituted[prefix.len..] });
        end = m.span.end;
    }
    return edits.items;
}

fn visit(arena: std.mem.Allocator, value: anytype, nodes: []?*const ast.Expr, loops: ?*std.ArrayList(*const ast.Stmt), scopes: ?*std.ArrayList(*const ast.Stmt)) std.mem.Allocator.Error!void {
    const T = @TypeOf(value);
    if (T == *ast.Expr or T == *const ast.Expr) {
        if (nodes[value.id] != null) return;
        nodes[value.id] = value;
    } else if (T == *ast.Stmt or T == *const ast.Stmt) {
        if (loops) |list| {
            if (value.kind == .@"for" and !value.kind.@"for".pipeline) try list.append(arena, value);
        }
        if (scopes) |list| {
            if (value.kind == .with or value.kind == .env_scope) try list.append(arena, value);
        }
    }
    switch (@typeInfo(T)) {
        .pointer => |pointer| switch (pointer.size) {
            .one => try visit(arena, value.*, nodes, loops, scopes),
            .slice => if (pointer.child != u8) {
                for (value) |child| try visit(arena, child, nodes, loops, scopes);
            },
            else => {},
        },
        .optional => if (value) |child| try visit(arena, child, nodes, loops, scopes),
        .@"struct" => |record| inline for (record.field_names) |field| {
            try visit(arena, @field(value, field), nodes, loops, scopes);
        },
        .@"union" => |info| if (info.tag_type != null) {
            switch (value) {
                inline else => |child| try visit(arena, child, nodes, loops, scopes),
            }
        },
        else => {},
    }
}

test "written structural grep reproduces pinned reference line and rewritten-byte oracles" {
    // Source and expected results are extracted from the archived actual
    // b293/6aa5 report. The two references agree on all 68 paired operations.
    const testing = std.testing;
    const Case = struct {
        name: []const u8,
        source: []const u8,
        query: []const u8,
        replacement: ?[]const u8 = null,
        after: ?[]const u8 = null,
        lines: []const usize,
        invalid: bool = false,
    };
    const cases = [_]Case{
        .{ .name = "guard-index", .source = "let a = value?[0]\nlet b = value[0]\n", .query = "EXPR?[0]", .lines = &.{1}, .replacement = "EXPR?[1]", .after = "let a = EXPR?[1]\nlet b = value[0]\n" },
        .{ .name = "plain-index", .source = "let a = value?[0]\nlet b = value[0]\n", .query = "EXPR[0]", .lines = &.{2}, .replacement = "EXPR[1]", .after = "let a = value?[0]\nlet b = EXPR[1]\n" },
        .{ .name = "guard-slice", .source = "let a = value?[1..]\nlet b = value[1..]\nlet c = value?[1..2]\n", .query = "EXPR?[1..]", .lines = &.{1}, .replacement = "EXPR?[2..]", .after = "let a = EXPR?[2..]\nlet b = value[1..]\nlet c = value?[1..2]\n" },
        .{ .name = "guard-method", .source = "let a = value?.trim()\nlet b = value.trim()\n", .query = "EXPR?.trim()", .lines = &.{1}, .replacement = "EXPR?.upper()", .after = "let a = value?.upper()\nlet b = value.trim()\n" },
        .{ .name = "list-splice", .source = "let source = [1]\nlet nested = [source]\nlet spliced = [@source]\n", .query = "[@EXPR]", .lines = &.{3}, .replacement = "[@f(EXPR)]", .after = "let source = [1]\nlet nested = [source]\nlet spliced = [@f(EXPR)]\n" },
        .{ .name = "list-plain", .source = "let source = [1]\nlet nested = [source]\nlet spliced = [@source]\n", .query = "[EXPR]", .lines = &.{ 1, 2 } },
        .{ .name = "named-record", .source = "let row = {gnu: 1, null: 2, true: 3}\nlet words = set.from([true, false])\nprint $row.null ${words.len()}\n", .query = "{gnu: FIRST, null: SECOND, true: THIRD}", .lines = &.{1}, .replacement = "{true: THIRD, null: SECOND, gnu: FIRST}", .after = "let row = {true: 3, null: 2, gnu: 1}\nlet words = set.from([true, false])\nprint $row.null ${words.len()}\n" },
        .{ .name = "map-computed", .source = "let key = \"one\"\nlet dynamic = {[key]: 1}\nlet fixed = {key: 1}\n", .query = "{[KEY]: VALUE}", .lines = &.{2}, .replacement = "{[KEY]: VALUE, [\"two\"]: 2}", .after = "let key = \"one\"\nlet dynamic = {[key]: 1, [\"two\"]: 2}\nlet fixed = {key: 1}\n" },
        .{ .name = "typed-map", .source = "var entries: Map[Int, Str] = {[20]: \"twenty\", [3]: \"three\"}\n", .query = "{[KEY]: VALUE, [OTHER]: REST}", .lines = &.{1}, .replacement = "{[OTHER]: REST, [KEY]: VALUE}", .after = "var entries: Map[Int, Str] = {[3]: \"three\", [20]: \"twenty\"}\n" },
        .{ .name = "map-mixed", .source = "let key = \"one\"\nlet dynamic = {[key]: 1, fixed: 2}\nlet fixed = {key: 1, fixed: 2}\n", .query = "{[KEY]: VALUE, fixed: OTHER}", .lines = &.{2}, .replacement = "{fixed: OTHER, [KEY]: VALUE}", .after = "let key = \"one\"\nlet dynamic = {fixed: 2, [key]: 1}\nlet fixed = {key: 1, fixed: 2}\n" },
        .{ .name = "record-update", .source = "let base = {build: {jobs: 1}}\nlet next = {...base, build.jobs: 2}\nlet literal = {\"build.jobs\": 2}\n", .query = "{...BASE, build.jobs: VALUE}", .lines = &.{2}, .replacement = "{...BASE, build.jobs: changed(VALUE)}", .after = "let base = {build: {jobs: 1}}\nlet next = {...base, build.jobs: changed(2)}\nlet literal = {\"build.jobs\": 2}\n" },
        .{ .name = "record-pun", .source = "let key = 1\nlet a = {key}\nlet b = {key: key}\n", .query = "{key}", .lines = &.{2} },
        .{ .name = "record-colon-pun", .source = "let key = 1\nlet a = {key:}\nlet b = {key: key}\n", .query = "{key:}", .lines = &.{}, .invalid = true },
        .{ .name = "named-spread", .source = "let options = {first: 1}\nf(...options)\nf(@options)\nf(options)\nf(first: options)\n", .query = "f(...EXPR)", .lines = &.{2}, .replacement = "g(...EXPR)", .after = "let options = {first: 1}\ng(...options)\nf(@options)\nf(options)\nf(first: options)\n" },
        .{ .name = "pos-spread", .source = "let options = {first: 1}\nf(...options)\nf(@options)\nf(options)\nf(first: options)\n", .query = "f(@EXPR)", .lines = &.{3}, .replacement = "g(@EXPR)", .after = "let options = {first: 1}\nf(...options)\ng(@options)\nf(options)\nf(first: options)\n" },
        .{ .name = "plain-arg", .source = "let options = {first: 1}\nf(...options)\nf(@options)\nf(options)\nf(first: options)\n", .query = "f(EXPR)", .lines = &.{4}, .replacement = "g(EXPR)", .after = "let options = {first: 1}\nf(...options)\nf(@options)\ng(options)\nf(first: options)\n" },
        .{ .name = "named-arg", .source = "let options = {first: 1}\nf(...options)\nf(@options)\nf(options)\nf(first: options)\n", .query = "f(first: EXPR)", .lines = &.{5}, .replacement = "g(first: EXPR)", .after = "let options = {first: 1}\nf(...options)\nf(@options)\nf(options)\ng(first: options)\n" },
        .{ .name = "named-order", .source = "f(1, a: 2, b: 3)\nf(1, b: 3, a: 2)\nf(a: 2, 1, b: 3)\n", .query = "f(EXPR, a: A, b: B)", .lines = &.{1}, .replacement = "g(EXPR, b: B, a: A)", .after = "g(1, b: 3, a: 2)\nf(1, b: 3, a: 2)\nf(a: 2, 1, b: 3)\n" },
        .{ .name = "named-pun", .source = "let x = 1\nf(x:)\nf(x: x)\n", .query = "f(x: ARG)", .lines = &.{ 2, 3 } },
        .{ .name = "named-spread-order", .source = "f(1, ...options)\nf(...options, 1)\nf(1, name: options)\n", .query = "f(EXPR, ...OPTIONS)", .lines = &.{1} },
        .{ .name = "typed-cause", .source = "error Outer = Failed(message: Str)\nerror Inner = Failed(message: Str)\nlet value = Err(Outer.Failed(message: \"outer\"), cause: Inner.Failed(message: \"inner\"))\n", .query = "Err(OUTER, cause: CAUSE)", .lines = &.{3}, .replacement = "Err(OUTER, cause: CAUSE)", .after = "error Outer = Failed(message: Str)\nerror Inner = Failed(message: Str)\nlet value = Err(Outer.Failed(message: \"outer\"), cause: Inner.Failed(message: \"inner\"))\n" },
        .{ .name = "nested-typed-cause", .source = "error Outer = Failed(message: Str)\nerror Inner = Failed(message: Str)\nlet value = Err(Outer.Failed(message: \"outer\"), cause: Inner.Failed(message: \"inner\"))\n", .query = "Inner.Failed(message: VALUE)", .lines = &.{3}, .replacement = "Inner.Failed(message: VALUE)", .after = "error Outer = Failed(message: Str)\nerror Inner = Failed(message: Str)\nlet value = Err(Outer.Failed(message: \"outer\"), cause: Inner.Failed(message: \"inner\"))\n" },
        .{ .name = "named-spread-operand", .source = "pure sum(first: Int, second: Int) -> Int { first + second }\npure options() -> Pair { Pair(first: 2, second: 3) }\ntype Pair = {first: Int, second: Int}\nprint ${sum(...options())}\n", .query = "options()", .lines = &.{4}, .replacement = "Pair(first: 4, second: 5)", .after = "pure sum(first: Int, second: Int) -> Int { first + second }\npure options() -> Pair { Pair(first: 2, second: 3) }\ntype Pair = {first: Int, second: Int}\nprint ${sum(...Pair(first: 4, second: 5))}\n" },
        .{ .name = "try-capture", .source = "let result = try { load(\"α\")? }\nlet other = { load(\"β\")? }\n", .query = "try { EXPR }", .lines = &.{1}, .replacement = "try { new(EXPR) }", .after = "let result = try { new(EXPR) }\nlet other = { load(\"β\")? }\n" },
        .{ .name = "ctx", .source = "let selected = ctx \"café\" { 7 }\nlet other = ctx \"other\" { 9 }\n", .query = "ctx \"café\" { BODY }", .lines = &.{1}, .replacement = "ctx \"café updated\" { BODY }", .after = "let selected = ctx \"café updated\" { 7 }\nlet other = ctx \"other\" { 9 }\n" },
        .{ .name = "record-repeat", .source = "let a = {x: 1, y: 1}\nlet b = {x: 1, y: 2}\n", .query = "{x: VALUE, y: VALUE}", .lines = &.{1} },
        .{ .name = "call-repeat", .source = "let a = f(name: 1, other: 1)\nlet b = f(name: 1, other: 2)\n", .query = "f(name: VALUE, other: VALUE)", .lines = &.{1} },
        .{ .name = "guard-nested", .source = "let a = value?[0]?.trim()\nlet b = value[0]?.trim()\n", .query = "EXPR?[0]?.trim()", .lines = &.{1} },
    };
    for (cases) |case| {
        var memory: std.heap.ArenaAllocator = .init(testing.allocator);
        defer memory.deinit();
        const arena = memory.allocator();
        const source = try zxsh.Source.init(arena, case.name, case.source);
        const pattern = try parse(arena, case.query);
        if (case.invalid) {
            try testing.expect(pattern == .invalid);
            continue;
        }
        if (pattern != .expression) {
            std.debug.print("unsupported written grep oracle: {s}\n", .{case.name});
            return error.TestUnexpectedResult;
        }
        const offsets = try matches(arena, pattern, source);
        if (offsets.len != case.lines.len) {
            std.debug.print("wrong written grep count for {s}: {d} != {d}\n", .{ case.name, offsets.len, case.lines.len });
            return error.TestExpectedEqual;
        }
        for (offsets, case.lines) |offset, line| try testing.expectEqual(line, @as(usize, @intCast(source.position(offset).line)));
        if (case.replacement) |replacement| {
            const edits = try replacements(arena, pattern, replacement, source);
            try testing.expectEqual(case.lines.len, edits.len);
            const rewritten = (try @import("handler_tools.zig").applyEdits(arena, case.source, edits)) orelse return error.TestUnexpectedResult;
            try testing.expectEqualStrings(case.after.?, rewritten);
        }
    }
}

test "written scopes match statement and value positions with exact b293 refactor output" {
    const testing = std.testing;
    const Evidence = struct {
        cases: []const struct {
            name: []const u8,
            path: []const u8,
            source: []const u8,
            query: []const u8,
            command: []const u8,
            replacement: ?[]const u8 = null,
            status: i32,
            stdout: []const u8,
            stderr: []const u8,
            after: []const u8,
        },
        reference: []const u8,
        xsht: []const u8,
    };
    var memory: std.heap.ArenaAllocator = .init(testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const evidence = try std.json.parseFromSliceLeaky(Evidence, arena, @embedFile("grep-scope-fixture/oracle.json"), .{});
    try testing.expectEqualStrings("b29303014216eda9e3ec3625f37d1b89d9003c34", evidence.reference);
    for (evidence.cases) |case| {
        const source = try zxsh.Source.init(arena, case.path, case.source);
        const pattern = try parse(arena, case.query);
        try testing.expect(pattern == .expression);
        const offsets = try matches(arena, pattern, source);
        try testing.expectEqualStrings("", case.stderr);
        try testing.expectEqual(@as(usize, @intFromBool(case.status == 0)), offsets.len);
        if (offsets.len != 0) {
            const prefix = try std.fmt.allocPrint(arena, "{s}:{d}:", .{ case.path, source.position(offsets[0]).line });
            try testing.expect(std.mem.startsWith(u8, case.stdout, prefix));
        } else try testing.expectEqualStrings("0 matches\n", case.stdout);
        if (case.replacement) |replacement| {
            const edits = try replacements(arena, pattern, replacement, source);
            if (std.mem.eql(u8, case.name, "resource-name-rewrite")) {
                // b293 actually writes unresolved metavariables here; this
                // unrelated unsafe refactor route stays held, not replicated.
                try testing.expect(std.mem.indexOf(u8, case.after, "with NAME") != null);
                try testing.expectEqual(@as(usize, 0), edits.len);
            } else {
                try testing.expectEqual(@as(usize, 1), edits.len);
                const rewritten = (try @import("handler_tools.zig").applyEdits(arena, case.source, edits)) orelse return error.TestUnexpectedResult;
                try testing.expectEqualStrings(case.after, rewritten);
            }
        }
    }
}

test "written value pipeline hole matching preserves exact b293 final source" {
    const testing = std.testing;
    const Evidence = struct {
        cases: []const struct {
            name: []const u8,
            path: []const u8,
            source: []const u8,
            query: []const u8,
            command: []const u8,
            replacement: ?[]const u8 = null,
            status: i32,
            stdout: []const u8,
            stderr: []const u8,
            after: []const u8,
            desugar: ?struct { status: i32, stdout: []const u8, stderr: []const u8 } = null,
        },
        reference: []const u8,
        xsht: []const u8,
        prior_oracle: []const u8,
    };
    var memory: std.heap.ArenaAllocator = .init(testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const evidence = try std.json.parseFromSliceLeaky(Evidence, arena, @embedFile("grep-pipeline-hole-fixture/oracle.json"), .{});
    try testing.expectEqualStrings("b29303014216eda9e3ec3625f37d1b89d9003c34", evidence.reference);
    for (evidence.cases) |case| {
        const source = try zxsh.Source.init(arena, case.path, case.source);
        const pattern = try parse(arena, case.query);
        try testing.expect(pattern == .expression);
        const offsets = try matches(arena, pattern, source);
        // Reference cross-placement matching is deliberately held; accepting
        // the synthetic hidden name as a metavariable would be unsound.
        const cross_placement = std.mem.eql(u8, case.name, "hole-position") or std.mem.eql(u8, case.name, "hole-position-refactor");
        const count: usize = @intFromBool(case.status == 0 and !cross_placement);
        try testing.expectEqual(count, offsets.len);
        if (offsets.len != 0) try testing.expectEqual(@as(u32, 1), source.position(offsets[0]).line);
        if (case.replacement) |replacement| {
            const edits = try replacements(arena, pattern, replacement, source);
            try testing.expectEqual(count, edits.len);
            if (count == 0) continue;
            const rewritten = (try @import("handler_tools.zig").applyEdits(arena, case.source, edits)) orelse return error.TestUnexpectedResult;
            try testing.expectEqualStrings(case.after, rewritten);
            const after = try zxsh.Source.init(arena, case.path, rewritten);
            var diagnostics: zxsh.diag.List = .{ .arena = arena };
            _ = try zxsh.parser.parseFile(arena, after, after.files[0], 0, &diagnostics);
            try testing.expect(!diagnostics.has());
        }
    }
}
