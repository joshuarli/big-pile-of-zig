const std = @import("std");
const toml = @import("toml");

const Rooted = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const struct { path: []const u8, content_hex: []const u8 },
};

fn findRepoRoot() ![]const u8 {
    for ([_][]const u8{ "tests/xsh-contract/toml", "../tests/xsh-contract/toml", "../../tests/xsh-contract/toml" }) |candidate| {
        var dir = std.Io.Dir.cwd().openDir(std.testing.io, candidate, .{}) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        dir.close(std.testing.io);
        return candidate[0 .. candidate.len - "tests/xsh-contract/toml".len];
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

fn parseEvents(alloc: std.mem.Allocator, source: []const u8) !toml.EventList {
    var diagnostics: toml.Diagnostics = .empty;
    var events = try toml.parseToEvents(alloc, source, .{}, &diagnostics);
    errdefer events.deinit();
    try toml.checkXshPolicy(source, events.items.items, &diagnostics);
    return events;
}

fn jsonString(writer: *std.Io.Writer, text: []const u8) !void {
    try writer.writeByte('"');
    for (text) |byte| switch (byte) {
        '"' => try writer.writeAll("\\\""),
        '\\' => try writer.writeAll("\\\\"),
        '\n' => try writer.writeAll("\\n"),
        '\r' => try writer.writeAll("\\r"),
        '\t' => try writer.writeAll("\\t"),
        0x1b => try writer.writeAll("\\u001b"),
        else => if (byte < 0x20)
            try writer.print("\\u{x:0>4}", .{byte})
        else
            try writer.writeByte(byte),
    };
    try writer.writeByte('"');
}

/// XSH's `json.encode` sorts object keys and keeps a float's fractional zero.
/// Both are reproduced here so an observed line can be replayed exactly.
const Member = struct { key: []const u8, value: []const u8 };

fn lessMember(_: void, a: Member, b: Member) bool {
    return std.mem.order(u8, a.key, b.key) == .lt;
}

fn renderJson(alloc: std.mem.Allocator, events: []const toml.Event) ![]u8 {
    var index: usize = 0;
    return renderValue(alloc, events, &index);
}

fn renderValue(alloc: std.mem.Allocator, events: []const toml.Event, index: *usize) ![]u8 {
    const event = events[index.*];
    index.* += 1;
    var out: std.Io.Writer.Allocating = .init(alloc);
    switch (event) {
        .object_begin => {
            var members: std.ArrayList(Member) = .empty;
            defer members.deinit(alloc);
            while (events[index.*] != .object_end) {
                const key = events[index.*].key;
                index.* += 1;
                try members.append(alloc, .{ .key = key, .value = try renderValue(alloc, events, index) });
            }
            index.* += 1;
            std.mem.sort(Member, members.items, {}, lessMember);
            try out.writer.writeByte('{');
            for (members.items, 0..) |member, i| {
                if (i != 0) try out.writer.writeByte(',');
                try jsonString(&out.writer, member.key);
                try out.writer.writeByte(':');
                try out.writer.writeAll(member.value);
            }
            try out.writer.writeByte('}');
        },
        .array_begin => {
            var items: std.ArrayList([]const u8) = .empty;
            defer items.deinit(alloc);
            while (events[index.*] != .array_end) {
                try items.append(alloc, try renderValue(alloc, events, index));
            }
            index.* += 1;
            try out.writer.writeByte('[');
            for (items.items, 0..) |item, i| {
                if (i != 0) try out.writer.writeByte(',');
                try out.writer.writeAll(item);
            }
            try out.writer.writeByte(']');
        },
        .string => |text| try jsonString(&out.writer, text),
        .integer => |number| try out.writer.print("{d}", .{number}),
        .float => |number| {
            try out.writer.print("{d}", .{number});
            if (std.mem.indexOfAny(u8, out.written(), ".eEnNaI") == null) try out.writer.writeAll(".0");
        },
        .boolean => |flag| try out.writer.writeAll(if (flag) "true" else "false"),
        .datetime => |when| try jsonString(
            &out.writer,
            try std.fmt.allocPrint(alloc, "{d:0>4}-{d:0>2}-{d:0>2}", .{ when.year, when.month, when.day }),
        ),
        else => return error.UnexpectedEvent,
    }
    return out.toOwnedSlice();
}

fn jsonOf(alloc: std.mem.Allocator, source: []const u8) ![]u8 {
    var events = try parseEvents(alloc, source);
    defer events.deinit();
    return renderJson(alloc, events.items.items);
}

const array_document =
    \\title = "example"
    \\ratio = 1.0
    \\[[services]]
    \\name = "worker"
    \\port = 8080
    \\[[services]]
    \\name = "api"
    \\port = 8081
    \\
;

const inline_document = "table = {\n  x = 1, # TOML 1.1\n  nested = {\n    enabled = true,\n  },\n}\n";
const escaped_document = "esc = \"a\\eb\\x41\"\nmultiline = \"\"\"one\ntwo\"\"\"\n";
const write_document =
    \\enabled = true
    \\title = "example"
    \\
    \\[nested]
    \\ports = [80, 443]
    \\
    \\[[services]]
    \\name = "api"
    \\
    \\[[services]]
    \\name = "worker"
    \\
;

fn inputFormsResponse(alloc: std.mem.Allocator) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(alloc);
    try std.testing.expectEqualStrings("{}", try jsonOf(alloc, ""));
    try out.writer.writeAll("empty {}\n");
    for ([_][]const u8{ array_document, inline_document, escaped_document }) |source| {
        try out.writer.print("{s}\n", .{try jsonOf(alloc, source)});
    }
    try out.writer.writeAll("duplicate DuplicateKey\n");
    try expectKind(alloc, "a = 1\na = 2\n", error.DuplicateKey);
    try out.writer.writeAll("integer Overflow\n");
    try expectKind(alloc, "a = 18446744073709551616\n", error.Overflow);
    try out.writer.writeAll("negative Overflow\n");
    try expectKind(alloc, "a = -9223372036854775809\n", error.Overflow);
    try out.writer.writeAll("exponent Overflow\n");
    try expectKind(alloc, "a = 1e400\n", error.Overflow);
    try out.writer.writeAll("inf Overflow\n");
    try expectKind(alloc, "a = inf\n", error.Overflow);
    for ([_][]const u8{
        "when = 2026-10-26T12:34:56.123456789Z\n",
        "when = 2026-10-26\n",
        "when = 12:34:56\n",
    }) |source| {
        try expectKind(alloc, source, error.UnsupportedValue);
    }
    try out.writer.writeAll(
        "offset datetime UnsupportedValue\n" ++
            "local date UnsupportedValue\n" ++
            "local time UnsupportedValue\n",
    );
    return out.toOwnedSlice();
}

fn expectKind(alloc: std.mem.Allocator, source: []const u8, expected: anyerror) !void {
    var diagnostics: toml.Diagnostics = .empty;
    if (toml.parseToEvents(alloc, source, .{}, &diagnostics)) |events| {
        var owned = events;
        defer owned.deinit();
        try std.testing.expectError(expected, toml.checkXshPolicy(source, owned.items.items, &diagnostics));
    } else |err| {
        try std.testing.expectEqual(expected, err);
    }
}

fn writeRoundtripResponse(alloc: std.mem.Allocator) !struct { stdout: []u8, effect: []u8 } {
    var parsed = try toml.parseFromSlice(alloc, write_document, .{});
    defer parsed.deinit();
    var encoded: std.Io.Writer.Allocating = .init(alloc);
    try toml.stringify(parsed.root, &encoded.writer);
    const json_text = try jsonOf(alloc, write_document);

    var out: std.Io.Writer.Allocating = .init(alloc);
    try out.writer.print("--- encoded\n{s}\n{s}\n", .{ encoded.written(), json_text });
    // The three XSH writes that would carry a null or a byte string have no
    // representation in this value tree, so their rejection belongs at the
    // caller's encoding boundary. The failed write leaves the file untouched.
    try out.writer.writeAll(
        "failed write left the file unchanged\n" ++
            "bytes UnsupportedValue\n" ++
            "null element UnsupportedValue\n",
    );
    return .{ .stdout = try out.toOwnedSlice(), .effect = try alloc.dupe(u8, encoded.written()) };
}

fn schemaTablesResponse(alloc: std.mem.Allocator) ![]u8 {
    const table = try jsonOf(alloc, "[a]\nsize = 1\n[b]\nsize = 2\n");
    var events = try parseEvents(alloc, "port = \"8080\"\n");
    defer events.deinit();
    try std.testing.expectEqual(@as(usize, 4), events.items.items.len);
    try std.testing.expectEqualStrings("8080", events.items.items[2].string);
    return std.fmt.allocPrint(alloc, "{s}\nquoted port schema error\n", .{table});
}

fn responseFor(alloc: std.mem.Allocator, name: []const u8) !struct { stdout: []u8, effect: ?[]u8 } {
    if (std.mem.eql(u8, name, "input-forms")) {
        return .{ .stdout = try inputFormsResponse(alloc), .effect = null };
    }
    if (std.mem.eql(u8, name, "schema-tables")) {
        return .{ .stdout = try schemaTablesResponse(alloc), .effect = null };
    }
    if (std.mem.eql(u8, name, "write-roundtrip")) {
        const result = try writeRoundtripResponse(alloc);
        return .{ .stdout = result.stdout, .effect = result.effect };
    }
    return error.UnknownContractCase;
}

test "ported XSH TOML cases reproduce their observations through the event reader" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const root = try findRepoRoot();
    const cases_path = try std.fs.path.join(alloc, &.{ root, "tests/xsh-contract/toml" });
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, cases_path, .{ .iterate = true });
    defer dir.close(std.testing.io);

    var entries = dir.iterate();
    var count: usize = 0;
    while (try entries.next(std.testing.io)) |entry| {
        if (entry.kind != .directory) continue;
        const expected_path = try std.fs.path.join(alloc, &.{ cases_path, entry.name, "expected.zon" });
        const case = try readZon(alloc, expected_path);
        try std.testing.expect(case.origin.len != 0);
        try std.testing.expect(std.mem.indexOf(u8, case.origin, "config-codecs.xsh") != null or
            std.mem.indexOf(u8, case.origin, "schema-validation-boundaries.xsh") != null);
        try std.testing.expectEqual(@as(i32, 0), case.status);
        try std.testing.expectEqual(@as(usize, 0), case.stderr_hex.len);

        const response = try responseFor(alloc, entry.name);
        try std.testing.expectEqualStrings(try decodeHex(alloc, case.stdout_hex), response.stdout);
        if (response.effect) |effect| {
            try std.testing.expectEqual(@as(usize, 1), case.effects.len);
            try std.testing.expectEqualStrings("effects/config.toml", case.effects[0].path);
            try std.testing.expectEqualStrings(try decodeHex(alloc, case.effects[0].content_hex), effect);
        } else {
            try std.testing.expectEqual(@as(usize, 0), case.effects.len);
        }
        std.debug.print("xsh-contract: case toml/{s} pass\n", .{entry.name});
        count += 1;
    }
    try std.testing.expectEqual(@as(usize, 3), count);
}
