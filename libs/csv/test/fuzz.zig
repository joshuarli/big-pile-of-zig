//! The table writers against the readers, on Zig's coverage-guided fuzzer.
//! `zig build fuzz` runs each target once over its seeds.

const std = @import("std");
const csv = @import("csv");
const xsh = csv.xsh;
const Smith = std.testing.Smith;
const gpa = std.testing.allocator;

const names = [_][]const u8{ "a", "b", "c" };
const max_rows = 4;

/// A table of up to three columns, whose text is mostly the bytes that the
/// writers have to quote or escape.
const Table = struct {
    bytes: [max_rows][names.len][6]u8 = undefined,
    fields: [max_rows][names.len]xsh.Field = undefined,
    rows: usize = 0,
    columns: usize = 0,

    fn fill(self: *Table, smith: *Smith, nulls: bool) void {
        self.columns = smith.valueRangeAtMost(u8, 1, names.len);
        self.rows = smith.valueRangeAtMost(u8, 0, max_rows);
        for (self.bytes[0..self.rows], self.fields[0..self.rows]) |*row_bytes, *row| {
            for (row_bytes[0..self.columns], row[0..self.columns]) |*bytes, *field| {
                if (nulls and smith.value(bool)) {
                    field.* = null;
                    continue;
                }
                const text = bytes[0..smith.slice(bytes)];
                for (text) |*byte| byte.* = ",;\"\n\r\t a\\N'="[byte.* % 12];
                field.* = text;
            }
        }
    }
};

fn sameField(wanted: xsh.Field, got: xsh.Field) !void {
    const text = wanted orelse return std.testing.expectEqual(null, got);
    try std.testing.expectEqualStrings(text, got orelse return error.ReadAsNull);
}

fn writtenTable(_: void, smith: *Smith) !void {
    var table: Table = .{};
    table.fill(smith, true);
    const options: xsh.Options = .{
        .format = smith.value(xsh.Format),
        .headers = smith.value(bool),
    };
    const columns = names[0..table.columns];
    var rows: [max_rows]xsh.NamedRow = undefined;
    var has_blank = false;
    for (rows[0..table.rows], table.fields[0..table.rows]) |*row, *fields| {
        row.* = .{ .names = columns, .fields = fields[0..table.columns] };
        if (table.columns == 1) if (fields[0]) |text| {
            if (text.len == 0) has_blank = true;
        };
    }
    const text = xsh.encode(gpa, columns, options.headers, rows[0..table.rows], options) catch |err| {
        // Only a TSV row that would be a blank line has no form.
        if (err == error.UnsupportedValue and options.format == .tsv and has_blank) return;
        return err;
    };
    defer gpa.free(text);
    errdefer std.debug.print("{t}: {f}\n", .{ options.format, std.zig.fmtString(text) });
    try std.testing.expect(options.format == .csv or !has_blank);

    var document = try xsh.decode(gpa, text, options);
    defer document.deinit(gpa);
    if (options.headers) {
        for (columns, document.columns) |wanted, got| try sameField(wanted, got);
    }
    try std.testing.expectEqual(table.rows, document.records.len);
    for (table.fields[0..table.rows], document.records) |*fields, record| {
        for (fields[0..table.columns], record.fields) |field, got| {
            // CSV has no null: it reads back as an empty field.
            try sameField(if (options.format == .csv) field orelse "" else field, got);
        }
    }
}

/// Any text that decodes is written and decoded to the same table.
fn anyText(_: void, smith: *Smith) !void {
    var buffer: [96]u8 = undefined;
    const input = buffer[0..smith.slice(&buffer)];
    if (smith.value(bool)) {
        for (input) |*byte| byte.* = ",,\"\"\n\n\r\ta\\N\xc3\xa9"[byte.* % 14];
    }
    const options: xsh.Options = .{ .format = smith.value(xsh.Format), .headers = false };
    var first = xsh.decode(gpa, input, options) catch return;
    defer first.deinit(gpa);
    if (first.records.len == 0) return;

    var column_names: [buffer.len + 1][2]u8 = undefined;
    var columns: [buffer.len + 1][]const u8 = undefined;
    const width = first.records[0].fields.len;
    for (column_names[0..width], columns[0..width], 0..) |*name, *column, i| {
        name.* = .{ 'a' + @as(u8, @intCast(i / 26)), 'a' + @as(u8, @intCast(i % 26)) };
        column.* = name;
    }
    const rows = try gpa.alloc(xsh.NamedRow, first.records.len);
    defer gpa.free(rows);
    for (rows, first.records) |*row, record| row.* = .{ .names = columns[0..width], .fields = record.fields };
    // The reader drops a byte order mark, so a field can't start the text with one.
    if (first.records[0].fields[0]) |field| if (std.mem.startsWith(u8, field, "\xef\xbb\xbf")) return;

    const text = xsh.encode(gpa, columns[0..width], false, rows, options) catch |err| {
        if (err == error.UnsupportedValue and options.format == .tsv and width == 1) return;
        return err;
    };
    defer gpa.free(text);
    errdefer std.debug.print("{t}: {f} became {f}\n", .{ options.format, std.zig.fmtString(input), std.zig.fmtString(text) });
    var again = try xsh.decode(gpa, text, options);
    defer again.deinit(gpa);
    try std.testing.expectEqual(first.records.len, again.records.len);
    for (first.records, again.records) |wanted, got| {
        try std.testing.expectEqual(wanted.fields.len, got.fields.len);
        for (wanted.fields, got.fields) |field, other| try sameField(field, other);
    }
}

/// One quoted text through the four readers: XSH's, the slice, the stream and
/// the column parser.
fn everyReader(_: void, smith: *Smith) !void {
    var table: Table = .{};
    table.fill(smith, false);
    // The older readers see one empty field in an empty text.
    if (table.rows == 0) return;
    var output: std.Io.Writer.Allocating = .init(gpa);
    defer output.deinit();
    for (table.fields[0..table.rows]) |*fields| {
        var row: [names.len][]const u8 = undefined;
        for (row[0..table.columns], fields[0..table.columns]) |*text, field| text.* = field.?;
        try csv.writer.rowStr(&output.writer, row[0..table.columns], .{});
    }
    const text = output.written();
    errdefer std.debug.print("text: {f}\n", .{std.zig.fmtString(text)});

    var decoded = try xsh.decode(gpa, text, .{ .headers = false });
    defer decoded.deinit(gpa);
    try std.testing.expectEqual(table.rows, decoded.records.len);
    var slices = csv.zero_allocs.slice.init(text, .{});
    const reader: std.Io.Reader = .fixed(text);
    var columns = csv.allocs.column.init(gpa, reader, .{});
    var stream = csv.zero_allocs.stream.init(reader, std.Io.Writer, .{});
    for (table.fields[0..table.rows], decoded.records) |*fields, record| {
        const slice_row = slices.next() orelse return error.SliceRowMissing;
        const column_row = columns.next() orelse return error.ColumnRowMissing;
        defer column_row.deinit();
        try std.testing.expectEqual(table.columns, record.fields.len);
        try std.testing.expectEqual(table.columns, slice_row.len());
        try std.testing.expectEqual(table.columns, column_row.len());
        for (fields[0..table.columns], 0..) |field, i| {
            try sameField(field, record.fields[i]);
            var storage: [16]u8 = undefined;
            var from_slice: std.Io.Writer = .fixed(&storage);
            try (try slice_row.field(i)).decode(&from_slice);
            try std.testing.expectEqualStrings(field.?, from_slice.buffered());
            try std.testing.expectEqualStrings(field.?, (try column_row.field(i)).data());
            var streamed: [16]u8 = undefined;
            var from_stream: std.Io.Writer = .fixed(&streamed);
            try stream.next(&from_stream);
            try std.testing.expectEqualStrings(field.?, from_stream.buffered());
            try std.testing.expectEqual(i + 1 == table.columns, stream.atRowEnd());
        }
    }
    try std.testing.expect(slices.next() == null);
    try std.testing.expect(columns.next() == null);
}

/// The stream and the slice parser take the same texts for well formed, and
/// find the same fields and row ends in them.
fn sameParse(_: void, smith: *Smith) !void {
    var buffer: [200]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    for (text) |*byte| byte.* = "\",\r\nxxxxxxxx\"\",,"[byte.* % 16];
    errdefer std.debug.print("text: {f}\n", .{std.zig.fmtString(text)});

    const reader: std.Io.Reader = .fixed(text);
    var stream = csv.zero_allocs.stream.init(reader, std.Io.Writer, .{});
    var slices = csv.zero_allocs.slice.fieldsInit(text, .{});
    while (slices.next()) |wanted| {
        var storage: [buffer.len]u8 = undefined;
        var streamed: std.Io.Writer = .fixed(&storage);
        try std.testing.expect(!stream.done());
        stream.next(&streamed) catch break;
        var other: [buffer.len]u8 = undefined;
        var sliced: std.Io.Writer = .fixed(&other);
        wanted.field.decode(&sliced) catch |err| return err;
        try std.testing.expectEqualStrings(sliced.buffered(), streamed.buffered());
        try std.testing.expectEqual(wanted.row_end, stream.atRowEnd());
    }
    while (slices.next()) |_| {}
    var failed = false;
    while (!stream.done()) {
        var storage: [buffer.len]u8 = undefined;
        var streamed: std.Io.Writer = .fixed(&storage);
        stream.next(&streamed) catch {
            failed = true;
            continue;
        };
        // Fields that the slice parser didn't find are fine only before an error.
        if (slices.err == null) return error.StreamHasMore;
    }
    failed = failed or stream._erred;
    try std.testing.expectEqual(slices.err != null, failed);
}

test "fuzz a written table reads back" {
    try std.testing.fuzz({}, writtenTable, .{});
}

test "fuzz decoded text survives a second trip" {
    try std.testing.fuzz({}, anyText, .{});
}

test "fuzz every reader sees the fields that were written" {
    try std.testing.fuzz({}, everyReader, .{});
}

test "fuzz the stream and the slice parser agree on any text" {
    try std.testing.fuzz({}, sameParse, .{});
}
