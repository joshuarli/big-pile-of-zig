const std = @import("std");
const yaml = @import("yaml");

const Rooted = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const struct { path: []const u8, content_hex: []const u8 },
};

fn findRepoRoot() ![]const u8 {
    const suffix = "tests/xsh-contract/yaml";
    for ([_][]const u8{ suffix, "../" ++ suffix, "../../" ++ suffix }) |candidate| {
        var dir = std.Io.Dir.cwd().openDir(std.testing.io, candidate, .{}) catch continue;
        dir.close(std.testing.io);
        return candidate[0 .. candidate.len - suffix.len];
    }
    return error.ContractRootNotFound;
}

fn readZon(alloc: std.mem.Allocator, path: []const u8) !Rooted {
    const source = try std.Io.Dir.cwd().readFileAllocOptions(
        std.testing.io,
        path,
        alloc,
        .limited(1024 * 1024),
        .@"1",
        0,
    );
    const terminated = try alloc.dupeSentinel(u8, source, 0);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    return std.zon.parse.fromSlice(Rooted, .{
        .gpa = alloc,
        .arena = alloc,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
}

fn decodeHex(alloc: std.mem.Allocator, hex: []const u8) ![]u8 {
    const bytes = try alloc.alloc(u8, hex.len / 2);
    _ = try std.fmt.hexToBytes(bytes, hex);
    return bytes;
}

fn one(alloc: std.mem.Allocator, text: []const u8) !yaml.xsh.Value {
    var diag: yaml.xsh.Diagnostics = .{};
    return yaml.xsh.decode(alloc, text, .{}, &diag);
}

fn kindOf(text: []const u8) !yaml.xsh.Kind {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var diag: yaml.xsh.Diagnostics = .{};
    _ = yaml.xsh.decode(arena.allocator(), text, .{}, &diag) catch return diag.kind;
    return error.ExpectedFailure;
}

fn scalars(alloc: std.mem.Allocator, w: *std.Io.Writer) !void {
    const text =
        \\name: worker
        \\quoted: "8080"
        \\port: 8080
        \\ratio: 1.0
        \\legacy: yes
        \\empty: null
        \\flags: [true, false]
        \\date: 2026-10-26
        \\data: !!binary AP9h
        \\
    ;
    const value = try one(alloc, text);
    try w.print("name={s}\n", .{(value.get("name") orelse return error.MissingKey).string});
    try w.print("quoted={s}\n", .{(value.get("quoted") orelse return error.MissingKey).string});
    try w.print("port={d}\n", .{(value.get("port") orelse return error.MissingKey).integer});
    try w.print("ratio={d}\n", .{(value.get("ratio") orelse return error.MissingKey).float});
    try w.print("legacy={s}\n", .{(value.get("legacy") orelse return error.MissingKey).string});
    try std.testing.expect((value.get("empty") orelse return error.MissingKey) == .null);
    try w.writeAll("empty null\n");
    const flags = value.get("flags") orelse return error.MissingKey;
    try w.writeAll("flags=[");
    for (flags.sequence, 0..) |item, i| {
        if (i != 0) try w.writeByte(',');
        try w.writeAll(if (item.bool) "true" else "false");
    }
    try w.writeAll("]\n");
    try w.print("date={s}\n", .{(value.get("date") orelse return error.MissingKey).string});
    const data = value.get("data") orelse return error.MissingKey;
    const encoded = std.base64.standard.Encoder.calcSize(data.bytes.len);
    const buf = try alloc.alloc(u8, encoded);
    try w.print("data={s}\n", .{std.base64.standard.Encoder.encode(buf, data.bytes)});

    const explicit = try one(alloc,
        \\%YAML 1.2
        \\---
        \\flag: !!bool true
        \\text: !!str 42
        \\
    );
    try w.print("flag={s}\n", .{if ((explicit.get("flag") orelse return error.MissingKey).bool) "true" else "false"});
    try w.print("text={s}\n", .{(explicit.get("text") orelse return error.MissingKey).string});
    try std.testing.expect((try one(alloc, "")) == .null);
    try w.writeAll("empty document null\n");
    const cases = [_]struct { text: []const u8, kind: yaml.xsh.Kind, label: []const u8 }{
        .{ .text = "%YAML 1.1\n---\nflag: yes\n", .kind = .syntax, .label = "version Syntax" },
        .{ .text = "9223372036854775808", .kind = .overflow, .label = "integer Overflow" },
        .{ .text = "!custom value", .kind = .unsupported_value, .label = "custom tag UnsupportedValue" },
        .{ .text = "value: !custom [1]", .kind = .unsupported_value, .label = "nested tag UnsupportedValue" },
        .{ .text = "!!timestamp 2026-10-26", .kind = .unsupported_value, .label = "timestamp UnsupportedValue" },
        .{ .text = "1: value", .kind = .unsupported_value, .label = "integer key UnsupportedValue" },
        .{ .text = "? [a, b]\n: value\n", .kind = .unsupported_value, .label = "collection key UnsupportedValue" },
    };
    for (cases) |case| {
        try std.testing.expectEqual(case.kind, try kindOf(case.text));
        try w.print("{s}\n", .{case.label});
    }
}

fn aliases(alloc: std.mem.Allocator, w: *std.Io.Writer) !void {
    const value = try one(alloc,
        \\base: &base {name: worker}
        \\copy: *base
        \\app: {<<: *base, jobs: 2}
        \\
    );
    const copy = value.get("copy") orelse return error.MissingKey;
    const app = value.get("app") orelse return error.MissingKey;
    try w.print("copy={s}\n", .{(copy.get("name") orelse return error.MissingKey).string});
    try w.print("merge={s}\n", .{(app.get("name") orelse return error.MissingKey).string});
    try w.print("jobs={d}\n", .{(app.get("jobs") orelse return error.MissingKey).integer});
    const explicit = try one(alloc,
        \\%YAML 1.2
        \\---
        \\a: &a {x: 1}
        \\app: {<<: *a, y: 2}
        \\
    );
    const merged = explicit.get("app") orelse return error.MissingKey;
    try w.print("explicit merge={d}\n", .{(merged.get("x") orelse return error.MissingKey).integer});
    const cases = [_]struct { text: []const u8, kind: yaml.xsh.Kind, label: []const u8 }{
        .{ .text = "a: 1\na: 2\n", .kind = .duplicate_key, .label = "duplicate key DuplicateKey" },
        .{ .text = "base: &base {a: 1}\napp: {<<: *base, a: 2}\n", .kind = .duplicate_key, .label = "merge conflict DuplicateKey" },
        .{ .text = "a: &a {x: 1}\nb: &b {x: 2}\napp: {<<: [*a, *b]}\n", .kind = .duplicate_key, .label = "merge list conflict DuplicateKey" },
        .{ .text = "cycle: &cycle [*cycle]", .kind = .syntax, .label = "alias cycle Syntax" },
        .{ .text = "missing: *missing", .kind = .syntax, .label = "undefined alias Syntax" },
        .{ .text = "--- 1\n--- 2\n", .kind = .syntax, .label = "multiple documents Syntax" },
    };
    for (cases) |case| {
        try std.testing.expectEqual(case.kind, try kindOf(case.text));
        try w.print("{s}\n", .{case.label});
    }
}

fn renderJson(alloc: std.mem.Allocator, w: *std.Io.Writer, value: yaml.xsh.Value) !void {
    switch (value) {
        .null => try w.writeAll("null"),
        .bool => |b| try w.writeAll(if (b) "true" else "false"),
        .integer => |i| try w.print("{d}", .{i}),
        .float => |f| try w.print("{d}", .{f}),
        .bytes => |bytes| {
            const size = std.base64.standard.Encoder.calcSize(bytes.len);
            const buf = try alloc.alloc(u8, size);
            try w.writeByte('"');
            try w.writeAll(std.base64.standard.Encoder.encode(buf, bytes));
            try w.writeByte('"');
        },
        .string => |s| {
            try w.writeByte('"');
            for (s) |c| switch (c) {
                '\n' => try w.writeAll("\\n"),
                '\r' => try w.writeAll("\\r"),
                '\t' => try w.writeAll("\\t"),
                '"' => try w.writeAll("\\\""),
                '\\' => try w.writeAll("\\\\"),
                else => try w.writeByte(c),
            };
            try w.writeByte('"');
        },
        .sequence => |items| {
            try w.writeByte('[');
            for (items, 0..) |item, i| {
                if (i != 0) try w.writeByte(',');
                try renderJson(alloc, w, item);
            }
            try w.writeByte(']');
        },
        .mapping => |pairs| {
            const sorted = try alloc.dupe(yaml.xsh.Value.Pair, pairs);
            std.mem.sort(yaml.xsh.Value.Pair, sorted, {}, struct {
                fn less(_: void, a: yaml.xsh.Value.Pair, b: yaml.xsh.Value.Pair) bool {
                    return std.mem.order(u8, a.key, b.key) == .lt;
                }
            }.less);
            try w.writeByte('{');
            for (sorted, 0..) |pair, i| {
                if (i != 0) try w.writeByte(',');
                try renderJson(alloc, w, .{ .string = pair.key });
                try w.writeByte(':');
                try renderJson(alloc, w, pair.value);
            }
            try w.writeByte('}');
        },
        .unsupported => return error.UnsupportedValue,
    }
}

fn streamItems(alloc: std.mem.Allocator, w: *std.Io.Writer, source: []const u8) !void {
    var reader: std.Io.Reader = .fixed(source);
    var limit_buf: [64]u8 = undefined;
    var limited = reader.limited(.limited(16 * 1024), &limit_buf);
    var stream = yaml.xsh.Stream.init(alloc, &limited.interface, .{});
    defer stream.deinit();
    var items: std.ArrayList(yaml.xsh.Item) = .empty;
    while (try stream.next()) |item| try items.append(alloc, item);
    try w.print("count {d}\n", .{items.items.len});
    for (items.items) |item| {
        if (item.value) |value| {
            try w.writeAll("ok ");
            try renderJson(alloc, w, value);
            try w.writeByte('\n');
        } else {
            try w.print("{s}\n", .{item.kind.?.name()});
        }
    }
}

fn recovery(alloc: std.mem.Allocator, w: *std.Io.Writer) !void {
    const source = "--- 1\n--- [broken\n--- 2\n";
    var reader: std.Io.Reader = .fixed(source);
    var limit_buf: [64]u8 = undefined;
    var limited = reader.limited(.limited(16 * 1024), &limit_buf);
    var stream = yaml.xsh.Stream.init(alloc, &limited.interface, .{});
    defer stream.deinit();
    const first = (try stream.next()).?;
    const second = (try stream.next()).?;
    try std.testing.expect(first.value != null);
    try std.testing.expect(second.kind == .syntax);
    try std.testing.expect((try stream.next()) == null);
    try w.writeAll("count 2\nok 1\nsyntax\n");
}

fn roundtrip(alloc: std.mem.Allocator, w: *std.Io.Writer) ![]const u8 {
    const item_values = try alloc.alloc(yaml.xsh.Value, 2);
    item_values[0] = .{ .integer = 1 };
    item_values[1] = .{ .integer = 2 };
    const nested_pairs = try alloc.alloc(yaml.xsh.Value.Pair, 2);
    nested_pairs[0] = .{ .key = "items", .value = .{ .sequence = item_values } };
    nested_pairs[1] = .{ .key = "flag", .value = .{ .bool = true } };
    const empty = try alloc.alloc(yaml.xsh.Value, 0);
    const bytes = try alloc.dupe(u8, &.{ 0, 0xff, 'a' });
    const pairs = try alloc.alloc(yaml.xsh.Value.Pair, 4);
    pairs[0] = .{ .key = "name", .value = .{ .string = "yes" } };
    pairs[1] = .{ .key = "nested", .value = .{ .mapping = nested_pairs } };
    pairs[2] = .{ .key = "empty", .value = .{ .sequence = empty } };
    pairs[3] = .{ .key = "data", .value = .{ .bytes = bytes } };
    const value = yaml.xsh.Value{ .mapping = pairs };
    const encoded = try yaml.xsh.encodeAlloc(alloc, value);
    try w.writeAll(encoded);
    try w.writeByte('\n');
    const decoded = try one(alloc, encoded);
    try w.print("name={s}\n", .{(decoded.get("name") orelse return error.MissingKey).string});
    const nested = decoded.get("nested") orelse return error.MissingKey;
    const items = nested.get("items") orelse return error.MissingKey;
    try w.writeAll("items=[");
    for (items.sequence, 0..) |item, i| {
        if (i != 0) try w.writeByte(',');
        try w.print("{d}", .{item.integer});
    }
    try w.writeAll("]\n");
    try w.print("flag={s}\n", .{if ((nested.get("flag") orelse return error.MissingKey).bool) "true" else "false"});
    try std.testing.expect((decoded.get("empty") orelse return error.MissingKey).sequence.len == 0);
    try w.writeAll("empty=[]\n");
    const data = decoded.get("data") orelse return error.MissingKey;
    const size = std.base64.standard.Encoder.calcSize(data.bytes.len);
    const buf = try alloc.alloc(u8, size);
    try w.print("data={s}\n", .{std.base64.standard.Encoder.encode(buf, data.bytes)});
    try std.testing.expectError(error.UnsupportedValue, yaml.xsh.encodeAlloc(alloc, .unsupported));
    try w.writeAll("unsupported path UnsupportedValue\n");
    return encoded;
}

fn response(alloc: std.mem.Allocator, name: []const u8, w: *std.Io.Writer, effect: *?[]const u8) !void {
    if (std.mem.eql(u8, name, "scalars-tags")) return scalars(alloc, w);
    if (std.mem.eql(u8, name, "aliases-merges")) return aliases(alloc, w);
    if (std.mem.eql(u8, name, "sequence-recovery")) return recovery(alloc, w);
    if (std.mem.eql(u8, name, "sequence-framing")) {
        const source =
            \\%YAML 1.2
            \\---
            \\text: 'quoted value'
            \\--- |
            \\  block one
            \\  block two
            \\---
            \\number: 7
            \\
        ;
        try streamItems(alloc, w, source);
        return;
    }
    if (std.mem.eql(u8, name, "encode-roundtrip")) {
        effect.* = try roundtrip(alloc, w);
        return;
    }
    return error.UnknownContractCase;
}

test "ported XSH yaml cases reproduce their observations" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const root = try findRepoRoot();
    const cases_path = try std.fs.path.join(alloc, &.{ root, "tests/xsh-contract/yaml" });
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, cases_path, .{ .iterate = true });
    defer dir.close(std.testing.io);

    var entries = dir.iterate();
    var count: usize = 0;
    while (try entries.next(std.testing.io)) |entry| {
        if (entry.kind != .directory) continue;
        const expected_path = try std.fs.path.join(alloc, &.{ cases_path, entry.name, "expected.zon" });
        const case = try readZon(alloc, expected_path);
        try std.testing.expect(std.mem.startsWith(u8, case.origin, "tests/xsh/stdlib/"));
        try std.testing.expectEqual(@as(i32, 0), case.status);
        try std.testing.expectEqual(@as(usize, 0), case.stderr_hex.len);

        var out: std.Io.Writer.Allocating = .init(alloc);
        var effect: ?[]const u8 = null;
        try response(alloc, entry.name, &out.writer, &effect);
        const want = try decodeHex(alloc, case.stdout_hex);
        try std.testing.expectEqualStrings(want, out.written());
        for (case.effects) |recorded| {
            try std.testing.expect(std.mem.eql(u8, recorded.path, "effects/config.yaml"));
            try std.testing.expectEqualStrings(try decodeHex(alloc, recorded.content_hex), effect.?);
        }
        std.debug.print("xsh-contract: case yaml/{s} pass\n", .{entry.name});
        count += 1;
    }
    try std.testing.expectEqual(@as(usize, 5), count);
}
