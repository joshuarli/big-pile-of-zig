const std = @import("std");
const csv = @import("csv");

const Expected = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const struct { path: []const u8, content_hex: []const u8 },
};

fn findRepoRoot() ![]const u8 {
    for ([_][]const u8{ "tests/xsh-contract/csv", "../tests/xsh-contract/csv", "../../tests/xsh-contract/csv" }) |candidate| {
        var dir = std.Io.Dir.cwd().openDir(std.testing.io, candidate, .{}) catch continue;
        dir.close(std.testing.io);
        return candidate[0 .. candidate.len - "tests/xsh-contract/csv".len];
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

fn renderDocument(alloc: std.mem.Allocator, doc: csv.xsh.Document) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(alloc);
    errdefer out.deinit();
    try out.writer.writeByte('[');
    for (doc.records, 0..) |record, row_index| {
        if (row_index != 0) try out.writer.writeByte(',');
        if (doc.columns.len != 0) {
            try out.writer.writeByte('{');
            var indices: [64]usize = undefined;
            const count = @min(doc.columns.len, indices.len);
            for (0..count) |i| indices[i] = i;
            std.mem.sort(usize, indices[0..count], doc.columns, struct {
                fn lessThan(columns: []const csv.xsh.Field, a: usize, b: usize) bool {
                    return std.mem.order(u8, columns[a].?, columns[b].?) == .lt;
                }
            }.lessThan);
            for (indices[0..count], 0..) |index, i| {
                if (i != 0) try out.writer.writeByte(',');
                try jsonString(&out.writer, doc.columns[index].?);
                try out.writer.writeByte(':');
                if (index >= record.fields.len or record.fields[index] == null) {
                    try out.writer.writeAll("null");
                } else {
                    try jsonString(&out.writer, record.fields[index].?);
                }
            }
            try out.writer.writeByte('}');
        } else {
            try out.writer.writeByte('[');
            for (record.fields, 0..) |field, i| {
                if (i != 0) try out.writer.writeByte(',');
                if (field) |text| {
                    try jsonString(&out.writer, text);
                } else {
                    try out.writer.writeAll("null");
                }
            }
            try out.writer.writeByte(']');
        }
    }
    try out.writer.writeAll("]\n");
    return out.toOwnedSlice();
}

fn decodeOne(alloc: std.mem.Allocator, input: []const u8, options: csv.xsh.Options) ![]u8 {
    var doc = try csv.xsh.decode(alloc, input, options);
    defer doc.deinit(alloc);
    return renderDocument(alloc, doc);
}

fn decodeRecords(alloc: std.mem.Allocator) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(alloc);
    errdefer out.deinit();
    const sources = [_][]const u8{
        "name,age\nAda,37\n",
        "name,age\nAda,37\n",
        "name;age\nAda;37\n",
        "name,city\r\nAda,東京\r\n",
    };
    const options = [_]csv.xsh.Options{
        .{},
        .{ .headers = false },
        .{ .delimiter = ';' },
        .{},
    };
    for (sources, options) |source, opts| {
        const rendered = try decodeOne(alloc, source, opts);
        defer alloc.free(rendered);
        try out.writer.writeAll(rendered);
    }
    return out.toOwnedSlice();
}

fn malformed(alloc: std.mem.Allocator) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(alloc);
    errdefer out.deinit();
    const cases = [_]struct {
        input: []const u8,
        options: csv.xsh.Options,
        label: []const u8,
        want: csv.xsh.Error,
    }{
        .{ .input = "name,name\n", .options = .{}, .label = "duplicate", .want = error.DuplicateKey },
        .{ .input = "name,name\nAda,37\n", .options = .{}, .label = "duplicate-row", .want = error.DuplicateKey },
        .{ .input = "name,age\nAda\n", .options = .{}, .label = "width", .want = error.Syntax },
        .{ .input = "name\n\"Ada\"tail\n", .options = .{}, .label = "quote", .want = error.Syntax },
        .{ .input = "name\nAda\n", .options = .{ .delimiter = 0 }, .label = "empty-delim", .want = error.Options },
        .{ .input = "name\nAda\n", .options = .{ .delimiter = 0xc3 }, .label = "utf8-delim", .want = error.Options },
        .{ .input = "name\nAda\n", .options = .{ .delimiter = '"' }, .label = "quote-delim", .want = error.Options },
    };
    for (cases) |case| {
        var doc = csv.xsh.decode(alloc, case.input, case.options) catch |err| {
            try std.testing.expectEqual(case.want, err);
            try out.writer.print("{s}\n", .{case.label});
            continue;
        };
        doc.deinit(alloc);
        return error.ExpectedMalformedInput;
    }
    return out.toOwnedSlice();
}

fn encodeOne(
    alloc: std.mem.Allocator,
    columns: ?[]const []const u8,
    headers: bool,
    rows: []const csv.xsh.NamedRow,
    options: csv.xsh.Options,
) ![]u8 {
    return csv.xsh.encode(alloc, columns, headers, rows, options);
}

fn printEncoded(out: *std.Io.Writer, text: []const u8) !void {
    try out.writeAll(text);
    try out.writeByte('\n');
}

const ab_names = [_][]const u8{ "a", "b" };
const ba_names = [_][]const u8{ "b", "a" };

fn encodeRecords(alloc: std.mem.Allocator) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(alloc);
    errdefer out.deinit();
    const ordered = [_]csv.xsh.NamedRow{
        .{ .names = &ab_names, .fields = &[_]csv.xsh.Field{ "one", "two" } },
        .{ .names = &ab_names, .fields = &[_]csv.xsh.Field{ "three", "four" } },
    };
    try printEncoded(&out.writer, try encodeOne(alloc, &ba_names, true, &ordered, .{}));
    try printEncoded(&out.writer, try encodeOne(alloc, &ba_names, false, &ordered, .{}));

    const reordered = [_]csv.xsh.NamedRow{
        .{ .names = &ab_names, .fields = &[_]csv.xsh.Field{ "one", "two" } },
        .{ .names = &ba_names, .fields = &[_]csv.xsh.Field{ "four", "three" } },
    };
    try printEncoded(&out.writer, try encodeOne(alloc, null, true, &reordered, .{}));
    try printEncoded(&out.writer, try encodeOne(alloc, null, false, &reordered, .{}));

    const missing = [_]csv.xsh.NamedRow{
        .{ .names = &[_][]const u8{"a"}, .fields = &[_]csv.xsh.Field{"three"} },
    };
    if (encodeOne(alloc, &ab_names, false, &missing, .{})) |_| {
        return error.ExpectedUnsupportedValue;
    } else |err| {
        try std.testing.expectEqual(csv.xsh.Error.UnsupportedValue, err);
    }
    try out.writer.writeAll("missing-column\n");

    const extra = [_]csv.xsh.NamedRow{
        .{ .names = &[_][]const u8{ "a", "b", "c" }, .fields = &[_]csv.xsh.Field{ "one", "two", "three" } },
    };
    if (encodeOne(alloc, &ab_names, false, &extra, .{})) |_| {
        return error.ExpectedUnsupportedValue;
    } else |err| {
        try std.testing.expectEqual(csv.xsh.Error.UnsupportedValue, err);
    }
    try out.writer.writeAll("extra-column\n");

    const duplicate_columns = [_][]const u8{ "a", "a" };
    if (encodeOne(alloc, &duplicate_columns, true, &ordered, .{})) |_| {
        return error.ExpectedOptions;
    } else |err| {
        try std.testing.expectEqual(csv.xsh.Error.Options, err);
    }
    try out.writer.writeAll("duplicate-columns\n");
    return out.toOwnedSlice();
}

fn tsvFormulas(alloc: std.mem.Allocator) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(alloc);
    errdefer out.deinit();
    const value_names = [_][]const u8{"value"};
    const rows = [_]csv.xsh.NamedRow{
        .{ .names = &value_names, .fields = &[_]csv.xsh.Field{"=1+2"} },
    };
    try printEncoded(&out.writer, try encodeOne(alloc, null, true, &rows, .{}));
    try printEncoded(&out.writer, try encodeOne(alloc, null, true, &rows, .{ .escape_formulas = true }));

    try out.writer.writeAll(try decodeOne(alloc, "name\tvalue\nAda\tx\\ty\n", .{ .format = .tsv }));
    try out.writer.writeAll(try decodeOne(alloc, "name\tvalue\nAda\t\\N\n", .{ .format = .tsv }));

    const tsv_names = [_][]const u8{ "name", "value" };
    const tsv_row = [_]csv.xsh.NamedRow{
        .{ .names = &tsv_names, .fields = &[_]csv.xsh.Field{ "Ada", "x\ty" } },
    };
    try printEncoded(&out.writer, try encodeOne(alloc, null, true, &tsv_row, .{ .format = .tsv }));
    return out.toOwnedSlice();
}

fn strictUtf8(alloc: std.mem.Allocator) ![]u8 {
    if (csv.xsh.decode(alloc, "name\n\xff\n", .{})) |doc| {
        var value = doc;
        value.deinit(alloc);
        return error.ExpectedEncodingError;
    } else |err| {
        try std.testing.expectEqual(csv.xsh.Error.Encoding, err);
    }
    return alloc.dupe(u8, "Encoding\n");
}

fn observed(alloc: std.mem.Allocator, name: []const u8) ![]u8 {
    if (std.mem.eql(u8, name, "decode-records")) return decodeRecords(alloc);
    if (std.mem.eql(u8, name, "decode-malformed")) return malformed(alloc);
    if (std.mem.eql(u8, name, "encode-records")) return encodeRecords(alloc);
    if (std.mem.eql(u8, name, "tsv-formulas")) return tsvFormulas(alloc);
    if (std.mem.eql(u8, name, "strict-utf8")) return strictUtf8(alloc);
    return error.UnknownContractCase;
}

test "ported XSH codec-table cases reproduce their recorded observations" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const root = try findRepoRoot();
    const cases_path = try std.fs.path.join(alloc, &.{ root, "tests/xsh-contract/csv" });
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, cases_path, .{ .iterate = true });
    defer dir.close(std.testing.io);

    var entries = dir.iterate();
    var count: usize = 0;
    while (try entries.next(std.testing.io)) |entry| {
        if (entry.kind != .directory) continue;
        const path = try std.fs.path.join(alloc, &.{ cases_path, entry.name, "expected.zon" });
        const expected = try readExpected(alloc, path);
        try std.testing.expect(std.mem.startsWith(u8, expected.origin, "tests/xsh/stdlib/codec-table.xsh::"));
        try std.testing.expectEqual(@as(i32, 0), expected.status);
        try std.testing.expectEqual(@as(usize, 0), expected.stderr_hex.len);
        try std.testing.expectEqual(@as(usize, 0), expected.effects.len);
        const want = try decodeHex(alloc, expected.stdout_hex);
        const got = try observed(alloc, entry.name);
        try std.testing.expectEqualStrings(want, got);
        std.debug.print("xsh-contract: case csv/{s} pass\n", .{entry.name});
        count += 1;
    }
    try std.testing.expectEqual(@as(usize, 5), count);
}
