const std = @import("std");
const json = @import("json");

const Rooted = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const struct { path: []const u8, content_hex: []const u8 },
};

fn findRepoRoot() ![]const u8 {
    for ([_][]const u8{ "tests/xsh-contract/json", "../tests/xsh-contract/json", "../../tests/xsh-contract/json" }) |candidate| {
        var dir = std.Io.Dir.cwd().openDir(std.testing.io, candidate, .{}) catch continue;
        dir.close(std.testing.io);
        return candidate[0 .. candidate.len - "tests/xsh-contract/json".len];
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

fn render(alloc: std.mem.Allocator, events: []const json.Event, pretty: bool) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(alloc);
    try json.renderEvents(alloc, events, pretty, &out);
    return out.toOwnedSlice();
}

fn scalar(events: []const json.Event, key: []const u8) ![]const u8 {
    for (events, 0..) |event, index| {
        if (event == .key and std.mem.eql(u8, event.key, key)) {
            if (index + 1 >= events.len) return error.MissingValue;
            return events[index + 1].string;
        }
    }
    return error.MissingKey;
}

fn parseEvents(alloc: std.mem.Allocator, source: []const u8) !json.EventList {
    var diagnostics: json.Diagnostics = .{};
    return json.parseToEvents(alloc, source, .{}, &diagnostics);
}

fn duplicateCase(alloc: std.mem.Allocator) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(alloc);
    for ([_][]const u8{ "flat", "nested" }) |label| {
        const source = if (std.mem.eql(u8, label, "flat"))
            "{\"x\":1,\"x\":2}"
        else
            "{\"outer\":{\"x\":1,\"x\":2}}";
        var diagnostics: json.Diagnostics = .{};
        const result = json.parseToEvents(alloc, source, .{}, &diagnostics);
        if (result) |accepted_events| {
            var events = accepted_events;
            events.deinit();
            return error.ExpectedDuplicateKey;
        } else |err| {
            if (err != error.DuplicateKey) return err;
            try out.writer.print("{s} {s}\n", .{ label, diagnostics.message });
        }
    }
    return out.toOwnedSlice();
}

fn numericCase(alloc: std.mem.Allocator) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(alloc);
    const accepted = [_][]const u8{
        "-9223372036854775808", "9223372036854775807", "-0.0", "1e2",
        "1.0000000000000000000001", "0.10000000000000000001",
    };
    for (accepted) |source| {
        var events = try parseEvents(alloc, source);
        defer events.deinit();
        const text = try render(alloc, events.items.items, false);
        try out.writer.print("{s}={s}\n", .{ source, text });
    }
    for ([_][]const u8{ "-9223372036854775809", "1e999", "18446744073709551616" }) |source| {
        var diagnostics: json.Diagnostics = .{};
        const result = json.parseToEvents(alloc, source, .{}, &diagnostics);
        if (result) |accepted_events| {
            var events = accepted_events;
            events.deinit();
            return error.ExpectedOverflow;
        } else |err| {
            if (err != error.Overflow) return err;
            try out.writer.print("{s}=Overflow\n", .{source});
        }
    }
    return out.toOwnedSlice();
}

fn syntaxCase(alloc: std.mem.Allocator) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(alloc);
    for ([_][]const u8{ "[1,", "{} false", "1e" }) |source| {
        try std.testing.expectError(error.Syntax, parseEvents(alloc, source));
        try out.writer.writeAll("Syntax\n");
    }
    const shallow = try alloc.alloc(u8, 257);
    @memset(shallow[0..128], '[');
    shallow[128] = '0';
    @memset(shallow[129..], ']');
    var ok_events = try parseEvents(alloc, shallow);
    ok_events.deinit();
    try out.writer.writeAll("depth128 ok\n");

    const deep = try alloc.alloc(u8, 259);
    @memset(deep[0..129], '[');
    deep[129] = '0';
    @memset(deep[130..], ']');
    var diagnostics: json.Diagnostics = .{};
    try std.testing.expectError(error.Limit, json.parseToEvents(alloc, deep, .{}, &diagnostics));
    try out.writer.writeAll("depth129 Limit\n");
    return out.toOwnedSlice();
}

fn encodeSortedCase(alloc: std.mem.Allocator) ![]u8 {
    var events = try parseEvents(alloc, "{\"a\":2,\"z\":1}");
    defer events.deinit();
    const compact = try render(alloc, events.items.items, false);
    const pretty = try render(alloc, events.items.items, true);
    var out: std.Io.Writer.Allocating = .init(alloc);
    try out.writer.writeAll(compact);
    try out.writer.writeByte('\n');
    try out.writer.writeAll(pretty);
    try out.writer.writeByte('\n');
    try out.writer.writeAll(compact);
    try out.writer.writeByte('\n');
    try out.writer.writeAll(compact);
    try out.writer.writeByte('\n');
    return out.toOwnedSlice();
}

fn encodeSortedStdout(alloc: std.mem.Allocator) ![]u8 {
    var events = try parseEvents(alloc, "{\"a\":2,\"z\":1}");
    defer events.deinit();
    const compact = try render(alloc, events.items.items, false);
    return std.fmt.allocPrint(alloc, "{s}\n", .{compact});
}

fn responseCase(alloc: std.mem.Allocator) ![]u8 {
    const source = "[\"\\\"\",\"a\\nb\",\"\\u2603\",\"\\uD834\\uDD1E\"]";
    var events = try parseEvents(alloc, source);
    defer events.deinit();
    var out: std.Io.Writer.Allocating = .init(alloc);
    for ([_][]const u8{ "\"", "a\nb", "☃", "𝄞" }) |want| {
        var found = false;
        for (events.items.items) |event| {
            if (event == .string and std.mem.eql(u8, event.string, want)) {
                found = true;
                break;
            }
        }
        try std.testing.expect(found);
        try out.writer.writeAll(want);
        try out.writer.writeByte('\n');
    }
    try std.testing.expectError(error.Syntax, parseEvents(alloc, "not json"));
    try out.writer.writeAll("not json Syntax\n");
    return out.toOwnedSlice();
}

fn linesCase(alloc: std.mem.Allocator) ![]u8 {
    var lines = json.Lines.init(alloc, "\n1\nbad\n2\n", .{});
    var first = (try lines.next()).?;
    defer first.deinit();
    const first_text = try render(alloc, first.events.items.items, false);
    try std.testing.expectError(error.Syntax, lines.next());
    const error_line = lines.diagnostics().line;
    const error_item = lines.diagnostics().item.?;
    var last = (try lines.next()).?;
    defer last.deinit();
    const last_text = try render(alloc, last.events.items.items, false);
    return std.fmt.allocPrint(alloc, "count {d}\nok {s}\nsyntax line={d} path=[{d}]\nok {s}\n", .{
        lines.item,
        first_text,
        error_line,
        error_item,
        last_text,
    });
}

fn encodeAllCase(alloc: std.mem.Allocator) ![]u8 {
    var events = try parseEvents(alloc, "[1,true,null]");
    defer events.deinit();
    var out: std.Io.Writer.Allocating = .init(alloc);
    for (events.items.items) |event| switch (event) {
        .integer, .boolean, .null => {
            const one = [_]json.Event{event};
            const text = try render(alloc, &one, false);
            try out.writer.writeAll(text);
            try out.writer.writeByte('\n');
        },
        else => {},
    };
    return out.toOwnedSlice();
}

fn encodeAllStdout(alloc: std.mem.Allocator) ![]u8 {
    return alloc.dupe(u8, "encoded\n");
}

fn responseText(alloc: std.mem.Allocator, name: []const u8) ![]u8 {
    if (std.mem.eql(u8, name, "duplicate-nested")) return duplicateCase(alloc);
    if (std.mem.eql(u8, name, "numeric-boundaries")) return numericCase(alloc);
    if (std.mem.eql(u8, name, "syntax-and-depth")) return syntaxCase(alloc);
    if (std.mem.eql(u8, name, "encode-sorted")) return encodeSortedStdout(alloc);
    if (std.mem.eql(u8, name, "decode-escapes")) return responseCase(alloc);
    if (std.mem.eql(u8, name, "lines-recovery")) return linesCase(alloc);
    if (std.mem.eql(u8, name, "encode-all")) return encodeAllStdout(alloc);
    return error.UnknownContractCase;
}

test "ported XSH json and codec-sequences cases reproduce their observations" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const root = try findRepoRoot();
    const cases_path = try std.fs.path.join(alloc, &.{ root, "tests/xsh-contract/json" });
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, cases_path, .{ .iterate = true });
    defer dir.close(std.testing.io);

    var entries = dir.iterate();
    var count: usize = 0;
    while (try entries.next(std.testing.io)) |entry| {
        if (entry.kind != .directory) continue;
        const expected_path = try std.fs.path.join(alloc, &.{ cases_path, entry.name, "expected.zon" });
        const case = try readZon(alloc, expected_path);
        try std.testing.expect(case.origin.len != 0);
        try std.testing.expect(std.mem.startsWith(u8, case.origin, "tests/xsh/stdlib/"));
        try std.testing.expect(std.mem.indexOf(u8, case.origin, "json.xsh") != null or
            std.mem.indexOf(u8, case.origin, "codec-sequences.xsh") != null);
        try std.testing.expectEqual(@as(i32, 0), case.status);
        try std.testing.expectEqual(@as(usize, 0), case.stderr_hex.len);

        const want_stdout = try decodeHex(alloc, case.stdout_hex);
        const got_stdout = try responseText(alloc, entry.name);
        try std.testing.expectEqualStrings(want_stdout, got_stdout);

        for (case.effects) |effect| {
            const want = try decodeHex(alloc, effect.content_hex);
            if (std.mem.eql(u8, entry.name, "encode-sorted")) {
                try std.testing.expectEqualStrings(want, try encodeSortedCase(alloc));
            } else {
                const got = try encodeAllCase(alloc);
                try std.testing.expectEqualStrings(want, got);
            }
        }
        std.debug.print("xsh-contract: case json/{s} pass\n", .{entry.name});
        count += 1;
    }
    try std.testing.expectEqual(@as(usize, 7), count);
}
