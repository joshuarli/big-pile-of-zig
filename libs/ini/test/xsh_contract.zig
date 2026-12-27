const std = @import("std");
const ini = @import("ini");
const xsh = ini.xsh;

const Expected = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const struct { path: []const u8, content_hex: []const u8 },
};

fn findRepoRoot() ![]const u8 {
    for ([_][]const u8{ "tests/xsh-contract/ini", "../tests/xsh-contract/ini", "../../tests/xsh-contract/ini" }) |candidate| {
        var dir = std.Io.Dir.cwd().openDir(std.testing.io, candidate, .{}) catch continue;
        dir.close(std.testing.io);
        return candidate[0 .. candidate.len - "tests/xsh-contract/ini".len];
    }
    return error.ContractRootNotFound;
}

fn readExpected(alloc: std.mem.Allocator, path: []const u8) !Expected {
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
    return std.zon.parse.fromSlice(Expected, .{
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

fn jsonString(out: *std.Io.Writer, text: []const u8) !void {
    try out.writeByte('"');
    for (text) |byte| switch (byte) {
        '"' => try out.writeAll("\\\""),
        '\\' => try out.writeAll("\\\\"),
        '\t' => try out.writeAll("\\t"),
        '\n' => try out.writeAll("\\n"),
        '\r' => try out.writeAll("\\r"),
        else => try out.writeByte(byte),
    };
    try out.writeByte('"');
}

const JsonEntry = struct {
    name: []const u8,
    value: ?xsh.Value = null,
    fields: ?xsh.FieldMap = null,
};

fn lessJsonEntry(_: void, a: JsonEntry, b: JsonEntry) bool {
    return std.mem.order(u8, a.name, b.name) == .lt;
}

fn writeFields(alloc: std.mem.Allocator, out: *std.Io.Writer, fields: xsh.FieldMap) !void {
    var entries: std.ArrayListUnmanaged(JsonEntry) = .empty;
    defer entries.deinit(alloc);
    for (fields.keys(), fields.values()) |name, value| {
        try entries.append(alloc, .{ .name = name, .value = value });
    }
    std.mem.sort(JsonEntry, entries.items, {}, lessJsonEntry);
    for (entries.items, 0..) |entry, index| {
        if (index != 0) try out.writeByte(',');
        try jsonString(out, entry.name);
        try out.writeByte(':');
        try jsonString(out, entry.value.?.string);
    }
}

fn writeDocJson(alloc: std.mem.Allocator, out: *std.Io.Writer, doc: *const xsh.Document) !void {
    var entries: std.ArrayListUnmanaged(JsonEntry) = .empty;
    defer entries.deinit(alloc);
    for (doc.globals.keys(), doc.globals.values()) |name, value| {
        try entries.append(alloc, .{ .name = name, .value = value });
    }
    for (doc.sections.keys(), doc.sections.values()) |name, section| {
        try entries.append(alloc, .{ .name = name, .fields = section.fields });
    }
    std.mem.sort(JsonEntry, entries.items, {}, lessJsonEntry);
    try out.writeByte('{');
    for (entries.items, 0..) |entry, index| {
        if (index != 0) try out.writeByte(',');
        try jsonString(out, entry.name);
        try out.writeByte(':');
        if (entry.fields) |fields| {
            try out.writeByte('{');
            try writeFields(alloc, out, fields);
            try out.writeByte('}');
        } else {
            try jsonString(out, entry.value.?.string);
        }
    }
    try out.writeByte('}');
}

fn printJson(alloc: std.mem.Allocator, out: *std.Io.Writer, doc: *const xsh.Document) !void {
    try writeDocJson(alloc, out, doc);
    try out.writeByte('\n');
}

fn put(alloc: std.mem.Allocator, doc: *xsh.Document, name: []const u8, text: []const u8) !void {
    try doc.putGlobal(alloc, name, .{ .string = text });
}

fn putSection(
    alloc: std.mem.Allocator,
    doc: *xsh.Document,
    section: []const u8,
    name: []const u8,
    text: []const u8,
) !void {
    try doc.putSectionField(alloc, section, name, .{ .string = text });
}

fn expectDecodeError(alloc: std.mem.Allocator, input: []const u8, want: xsh.Error) !void {
    var doc = xsh.decode(alloc, input, .{}) catch |err| {
        try std.testing.expectEqual(want, err);
        return;
    };
    doc.deinit(alloc);
    return error.ExpectedDecodeError;
}

fn expectEncodeError(alloc: std.mem.Allocator, doc: *const xsh.Document, want: xsh.Error) !void {
    const encoded = xsh.encode(alloc, doc) catch |err| {
        try std.testing.expectEqual(want, err);
        return;
    };
    alloc.free(encoded);
    return error.ExpectedEncodeError;
}

fn label(out: *std.Io.Writer, text: []const u8) !void {
    try out.writeAll(text);
    try out.writeByte('\n');
}

const Observed = struct {
    stdout: []u8,
    file_content: ?[]u8 = null,
};

fn decodeDialect(alloc: std.mem.Allocator, out: *std.Io.Writer) !void {
    var doc = try xsh.decode(alloc,
        \\Host = first
        \\host = second
        \\port = 8080
        \\truth = true
        \\quoted = "  value ; # quoted  "
        \\inline = plain ; comment
        \\hash = plain # comment
        \\semicolon = one;two
        \\color = #ff0000
        \\[Section]
        \\Name = 'worker'
        \\[Section]
        \\Jobs = 2
        \\
    , .{});
    defer doc.deinit(alloc);
    try printJson(alloc, out, &doc);
    try label(out, doc.global("Host").?.string);
    try label(out, doc.global("host").?.string);
    try label(out, "case-sensitive");
}

fn decodeContinuation(alloc: std.mem.Allocator, out: *std.Io.Writer) !void {
    var doc = try xsh.decode(alloc,
        \\Global: root
        \\[server]
        \\Host = example.test
        \\message = hello
        \\  world
        \\
    , .{});
    defer doc.deinit(alloc);
    try printJson(alloc, out, &doc);

    var selected: xsh.Document = .{};
    defer selected.deinit(alloc);
    try selected.putGlobal(alloc, "Global", doc.global("Global").?);
    const server = doc.section("server").?;
    try selected.putSectionField(alloc, "server", "Host", server.fields.get("Host").?);
    try selected.putSectionField(alloc, "server", "message", server.fields.get("message").?);
    const encoded = try xsh.encode(alloc, &selected);
    defer alloc.free(encoded);
    try out.writeAll(encoded);
    try out.writeByte('\n');
    var roundtrip = try xsh.decode(alloc, encoded, .{});
    defer roundtrip.deinit(alloc);
    try printJson(alloc, out, &roundtrip);
}

fn decodeErrors(alloc: std.mem.Allocator, out: *std.Io.Writer) !void {
    try expectDecodeError(alloc, "a = first\na = second\n", error.DuplicateKey);
    try label(out, "duplicate global DuplicateKey");
    try expectDecodeError(alloc, "[s]\na = first\na = second\n", error.DuplicateKey);
    try label(out, "duplicate section DuplicateKey");
    try expectDecodeError(alloc, "[s]\na = first\n[s]\na = second\n", error.DuplicateKey);
    try label(out, "repeated section DuplicateKey");
    try expectDecodeError(alloc, "server = global\n[server]\nhost = worker\n", error.DuplicateKey);
    try label(out, "name conflict DuplicateKey");
    try expectDecodeError(alloc, "[broken", error.Syntax);
    try label(out, "broken section Syntax");
    try expectDecodeError(alloc, "bare-key\n", error.Syntax);
    try label(out, "bare key Syntax");
    try expectDecodeError(alloc, "= value\n", error.Syntax);
    try label(out, "missing key Syntax");
}

fn encodeAndPrint(alloc: std.mem.Allocator, out: *std.Io.Writer, doc: *const xsh.Document) !void {
    const encoded = try xsh.encode(alloc, doc);
    defer alloc.free(encoded);
    try out.writeAll(encoded);
    try out.writeByte('\n');
}

fn encodeOrdering(alloc: std.mem.Allocator, out: *std.Io.Writer) !void {
    {
        var doc: xsh.Document = .{};
        defer doc.deinit(alloc);
        try encodeAndPrint(alloc, out, &doc);
    }
    {
        var doc: xsh.Document = .{};
        defer doc.deinit(alloc);
        try put(alloc, &doc, "b", "2");
        try put(alloc, &doc, "a", "1");
        try encodeAndPrint(alloc, out, &doc);
    }
    {
        var doc: xsh.Document = .{};
        defer doc.deinit(alloc);
        try put(alloc, &doc, "Global", "root");
        try putSection(alloc, &doc, "server", "Host", "worker");
        try encodeAndPrint(alloc, out, &doc);
    }
    {
        var doc: xsh.Document = .{};
        defer doc.deinit(alloc);
        try putSection(alloc, &doc, "s", "Host", "1");
        try putSection(alloc, &doc, "s", "host", "2");
        try encodeAndPrint(alloc, out, &doc);
    }
    {
        var doc: xsh.Document = .{};
        defer doc.deinit(alloc);
        try putSection(alloc, &doc, "s", "host", "2");
        try putSection(alloc, &doc, "s", "Host", "1");
        try encodeAndPrint(alloc, out, &doc);
    }
    {
        var doc: xsh.Document = .{};
        defer doc.deinit(alloc);
        try putSection(alloc, &doc, "s2", "b", "2");
        try putSection(alloc, &doc, "s1", "a", "1");
        try encodeAndPrint(alloc, out, &doc);
    }
    {
        var doc: xsh.Document = .{};
        defer doc.deinit(alloc);
        const empty_section = try doc.sections.getOrPut(alloc, "s");
        if (!empty_section.found_existing) empty_section.value_ptr.* = .{};
        try encodeAndPrint(alloc, out, &doc);
    }
}

fn encodeQuoting(alloc: std.mem.Allocator, out: *std.Io.Writer) !void {
    var doc: xsh.Document = .{};
    defer doc.deinit(alloc);
    try put(alloc, &doc, "Empty", "");
    try put(alloc, &doc, "leading", " space");
    try put(alloc, &doc, "comment", "x ; y");
    try put(alloc, &doc, "quote", "\"quoted\"");
    try put(alloc, &doc, "path", "back\\slash");
    try putSection(alloc, &doc, "section", "message", "hello\nworld");
    try putSection(alloc, &doc, "section", "blanks", "x\n\ny");
    const encoded = try xsh.encode(alloc, &doc);
    defer alloc.free(encoded);
    try out.writeAll(encoded);
    try out.writeByte('\n');
    var decoded = try xsh.decode(alloc, encoded, .{});
    defer decoded.deinit(alloc);
    try printJson(alloc, out, &decoded);

    var continuation = try xsh.decode(alloc, "[s]\nmessage = hello\n    world\n", .{});
    defer continuation.deinit(alloc);
    try printJson(alloc, out, &continuation);

    var trailing: xsh.Document = .{};
    defer trailing.deinit(alloc);
    try put(alloc, &trailing, "trailing", "x\n");
    try expectEncodeError(alloc, &trailing, error.UnsupportedValue);
    try label(out, "trailing line break UnsupportedValue");
}

fn expectNameError(alloc: std.mem.Allocator, out: *std.Io.Writer, name: []const u8, label_text: []const u8) !void {
    var doc: xsh.Document = .{};
    defer doc.deinit(alloc);
    try put(alloc, &doc, name, "x");
    try expectEncodeError(alloc, &doc, error.UnsupportedValue);
    try label(out, label_text);
}

fn expectValueError(alloc: std.mem.Allocator, out: *std.Io.Writer, name: []const u8, value: xsh.Value, label_text: []const u8) !void {
    var doc: xsh.Document = .{};
    defer doc.deinit(alloc);
    try doc.putGlobal(alloc, name, value);
    try expectEncodeError(alloc, &doc, error.UnsupportedValue);
    try label(out, label_text);
}

fn encodeErrors(alloc: std.mem.Allocator, out: *std.Io.Writer) !void {
    try expectNameError(alloc, out, "", "empty name UnsupportedValue");
    try expectNameError(alloc, out, "a=b", "equals name UnsupportedValue");
    try expectNameError(alloc, out, "a:b", "colon name UnsupportedValue");
    try expectNameError(alloc, out, "[name", "bracket name UnsupportedValue");
    try expectNameError(alloc, out, "a\nb", "line break name UnsupportedValue");
    try expectValueError(alloc, out, "a", .{ .int = 1 }, "integer value UnsupportedValue");
    try expectValueError(alloc, out, "a", .{ .boolean = true }, "boolean value UnsupportedValue");
    try expectValueError(alloc, out, "a", .null, "null value UnsupportedValue");
    try expectValueError(alloc, out, "a", .{ .sequence = &.{.{ .string = "1" }} }, "sequence UnsupportedValue");

    var section_value: xsh.Document = .{};
    defer section_value.deinit(alloc);
    try section_value.putSectionField(alloc, "s", "a", .{ .int = 1 });
    try expectEncodeError(alloc, &section_value, error.UnsupportedValue);
    try label(out, "section integer UnsupportedValue");

    var section_bytes: xsh.Document = .{};
    defer section_bytes.deinit(alloc);
    try section_bytes.putSectionField(alloc, "s", "a", .{ .bytes = "bytes" });
    try expectEncodeError(alloc, &section_bytes, error.UnsupportedValue);
    try label(out, "section bytes UnsupportedValue");

    var nested: xsh.Document = .{};
    defer nested.deinit(alloc);
    try nested.putSectionField(alloc, "s", "nested", .table);
    try expectEncodeError(alloc, &nested, error.UnsupportedValue);
    try label(out, "nested section UnsupportedValue");

    var accepted: xsh.Document = .{};
    defer accepted.deinit(alloc);
    try putSection(alloc, &accepted, "s", "a[b", "1");
    try putSection(alloc, &accepted, "a]b", "name", "worker");
    const encoded = try xsh.encode(alloc, &accepted);
    defer alloc.free(encoded);
    var decoded = try xsh.decode(alloc, encoded, .{});
    defer decoded.deinit(alloc);
    try printJson(alloc, out, &decoded);
    try out.writeAll("accepted=");
    try writeDocJson(alloc, out, &accepted);
    try out.writeByte('\n');
}

fn writeRead(alloc: std.mem.Allocator, out: *std.Io.Writer) ![]u8 {
    const io = std.testing.io;
    const dir = std.Io.Dir.cwd();
    const base = ".work/tmp/ini-contract/write-read";
    try dir.deleteTree(io, base);
    try dir.createDirPath(io, base);
    const path = base ++ "/app.ini";

    var first: xsh.Document = .{};
    defer first.deinit(alloc);
    try put(alloc, &first, "Global", "root");
    try putSection(alloc, &first, "server", "Host", "example.test");
    try xsh.writeFile(alloc, io, dir, path, &first, true);
    var read_first = try xsh.readFile(alloc, io, dir, path, .{});
    defer read_first.deinit(alloc);
    try printJson(alloc, out, &read_first);

    var again: xsh.Document = .{};
    defer again.deinit(alloc);
    try put(alloc, &again, "Global", "again");
    var refused = false;
    xsh.writeFile(alloc, io, dir, path, &again, false) catch |err| {
        try std.testing.expectEqual(error.Exists, err);
        refused = true;
    };
    if (!refused) return error.ExpectedExists;

    var invalid: xsh.Document = .{};
    defer invalid.deinit(alloc);
    try invalid.putGlobal(alloc, "Global", .{ .int = 1 });
    try expectEncodeError(alloc, &invalid, error.UnsupportedValue);
    try label(out, "write guard");

    var replaced: xsh.Document = .{};
    defer replaced.deinit(alloc);
    try put(alloc, &replaced, "Global", "replaced");
    try xsh.writeFile(alloc, io, dir, path, &replaced, true);
    var read_replaced = try xsh.readFile(alloc, io, dir, path, .{});
    defer read_replaced.deinit(alloc);
    try printJson(alloc, out, &read_replaced);
    return dir.readFileAllocOptions(io, path, alloc, .limited(4096), .@"1", 0);
}

fn observed(alloc: std.mem.Allocator, name: []const u8) !Observed {
    var out: std.Io.Writer.Allocating = .init(alloc);
    errdefer out.deinit();
    var file_content: ?[]u8 = null;
    if (std.mem.eql(u8, name, "decode-dialect")) {
        try decodeDialect(alloc, &out.writer);
    } else if (std.mem.eql(u8, name, "decode-continuation")) {
        try decodeContinuation(alloc, &out.writer);
    } else if (std.mem.eql(u8, name, "decode-errors")) {
        try decodeErrors(alloc, &out.writer);
    } else if (std.mem.eql(u8, name, "encode-ordering")) {
        try encodeOrdering(alloc, &out.writer);
    } else if (std.mem.eql(u8, name, "encode-quoting")) {
        try encodeQuoting(alloc, &out.writer);
    } else if (std.mem.eql(u8, name, "encode-errors")) {
        try encodeErrors(alloc, &out.writer);
    } else if (std.mem.eql(u8, name, "write-read")) {
        file_content = try writeRead(alloc, &out.writer);
    } else {
        return error.UnknownContractCase;
    }
    return .{ .stdout = try out.toOwnedSlice(), .file_content = file_content };
}

test "ported XSH ini cases reproduce their recorded observations" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const root = try findRepoRoot();
    const cases_path = try std.fs.path.join(alloc, &.{ root, "tests/xsh-contract/ini" });
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, cases_path, .{ .iterate = true });
    defer dir.close(std.testing.io);

    var entries = dir.iterate();
    var count: usize = 0;
    while (try entries.next(std.testing.io)) |entry| {
        if (entry.kind != .directory) continue;
        const path = try std.fs.path.join(alloc, &.{ cases_path, entry.name, "expected.zon" });
        const expected = try readExpected(alloc, path);
        try std.testing.expect(std.mem.startsWith(u8, expected.origin, "tests/xsh/stdlib/ini.xsh::"));
        try std.testing.expectEqual(@as(i32, 0), expected.status);
        try std.testing.expectEqual(@as(usize, 0), expected.stderr_hex.len);
        const got = try observed(alloc, entry.name);
        const want = try decodeHex(alloc, expected.stdout_hex);
        try std.testing.expectEqualStrings(want, got.stdout);
        if (expected.effects.len == 1) {
            const effect = try decodeHex(alloc, expected.effects[0].content_hex);
            try std.testing.expectEqualStrings(effect, got.file_content.?);
        } else {
            try std.testing.expectEqual(@as(usize, 0), expected.effects.len);
            try std.testing.expect(got.file_content == null);
        }
        std.debug.print("xsh-contract: case ini/{s} pass\n", .{entry.name});
        count += 1;
    }
    try std.testing.expectEqual(@as(usize, 7), count);
}

test "a value that spans lines is refused when its first line needs quotes" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for ([_][]const u8{ "a \nb", " a\nb", "a #c\nb", "a ;c\nb", "\"x\"\nb", "'x' ;\nb", "#a\nb", ";a\nb" }) |value| {
        var document: xsh.Document = .{};
        try document.putGlobal(arena, "k", .{ .string = value });
        try std.testing.expectError(error.UnsupportedValue, xsh.encode(arena, &document));
    }
}

test "a key and a section can't share a name" {
    var document: xsh.Document = .{};
    defer document.deinit(std.testing.allocator);
    try document.putGlobal(std.testing.allocator, "a", .{ .string = "1" });
    try std.testing.expectError(error.DuplicateKey, document.putSectionField(std.testing.allocator, "a", "b", .{ .string = "2" }));
}

test "encode allocates only what it returns" {
    var document: xsh.Document = .{};
    defer document.deinit(std.testing.allocator);
    try document.putGlobal(std.testing.allocator, "lines", .{ .string = "one\n\ntwo" });
    try document.putSectionField(std.testing.allocator, "s", "quoted", .{ .string = " a\\\"b " });
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn run(gpa: std.mem.Allocator, doc: *const xsh.Document) !void {
            const text = try xsh.encode(gpa, doc);
            defer gpa.free(text);
            try std.testing.expectEqualStrings("lines = one\n\n    two\n\n[s]\nquoted = \" a\\\\\\\"b \"\n", text);
        }
    }.run, .{&document});

    for ([_][]const u8{ "bad=key\t\x01\u{200b}\"\\", "bad=\xff" }, [_][]const u8{
        "key \"bad=key\\t\\u{1}\\u{200b}\\\"\\\\\" cannot be written",
        "key bad=\xff cannot be written",
    }) |key, message| {
        var refused: xsh.Document = .{};
        defer refused.deinit(std.testing.allocator);
        try refused.putGlobal(std.testing.allocator, key, .{ .string = "v" });
        var failure: xsh.Failure = .{};
        try std.testing.expectError(error.UnsupportedValue, xsh.encodeReporting(std.testing.allocator, &refused, &failure));
        defer std.testing.allocator.free(failure.message);
        try std.testing.expectEqualStrings(message, failure.message);
    }
}
