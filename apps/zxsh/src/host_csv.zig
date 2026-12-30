//! XSH's CSV and TSV table codecs: strict quoting, records keyed by a
//! header row or plain rows, and the reference's failure messages.

const std = @import("std");

const csv = @import("csv").xsh;

pub const Format = csv.Format;
pub const Field = csv.Field;
pub const Rows = csv.Rows;

pub const Failure = struct {
    kind: []const u8,
    message: []const u8,
};

pub const delimiter_message = "CSV delimiter must be one ASCII byte other than NUL, CR, LF, or quote";

pub fn defaultDelimiter(format: Format) u8 {
    return switch (format) {
        .csv => ',',
        .tsv => '\t',
    };
}

/// The delimiter a script names, or null when it is not one usable byte.
pub fn parseDelimiter(text: []const u8) ?u8 {
    if (text.len != 1) return null;
    const byte = text[0];
    if (byte >= 0x80 or byte == 0 or byte == '\r' or byte == '\n' or byte == '"') return null;
    return byte;
}

pub const Table = union(enum) {
    rows: []const []const Field,
    records: struct { columns: []const []const u8, rows: []const []const Field },
    failed: Failure,
};

fn failure(kind: []const u8, message: []const u8) Table {
    return .{ .failed = .{ .kind = kind, .message = message } };
}

fn widthFailure(arena: std.mem.Allocator, found: usize, expected: usize) error{OutOfMemory}!Table {
    return failure("CodecError.Syntax", try arena.print("record has {d} field{s}, expected {d}", .{ found, if (found == 1) "" else "s", expected }));
}

/// Decode a whole table. With headers the first row names each record's
/// fields; blank lines are skipped. Text must already be valid UTF-8.
pub fn decode(arena: std.mem.Allocator, text: []const u8, format: Format, delimiter: u8, headers: bool) error{OutOfMemory}!Table {
    const bom = "\xef\xbb\xbf";
    const payload = if (std.mem.startsWith(u8, text, bom)) text[bom.len..] else text;
    var parser = Rows.init(payload, format, delimiter);
    var rows: std.ArrayList([]const Field) = .empty;
    var width: ?usize = null;
    while (try parser.next(arena)) |row| {
        const fields = switch (row) {
            .fields => |fields| fields,
            .malformed => |problem| return failure("CodecError.Syntax", problem.message),
        };
        if (width) |expected| {
            if (fields.len != expected) return widthFailure(arena, fields.len, expected);
        } else width = fields.len;
        try rows.append(arena, fields);
    }
    if (!headers) return .{ .rows = rows.items };
    if (rows.items.len == 0) return .{ .records = .{ .columns = &.{}, .rows = &.{} } };
    const header = rows.items[0];
    const columns = try arena.alloc([]const u8, header.len);
    for (header, columns, 0..) |field, *column, index| {
        column.* = field orelse "\\N";
        for (columns[0..index]) |previous| {
            if (std.mem.eql(u8, previous, column.*)) return failure("CodecError.DuplicateKey", try arena.print("duplicate header `{s}`", .{column.*}));
        }
    }
    return .{ .records = .{ .columns = columns, .rows = rows.items[1..] } };
}

pub const Cell = union(enum) {
    text: []const u8,
    null,
    nested,
    bytes,
};

pub const Row = union(enum) {
    record: struct { names: []const []const u8, cells: []const Cell },
    list: []const Cell,
    scalar,
};

pub const EncodeOptions = struct {
    format: Format,
    delimiter: u8,
    headers: bool = true,
    columns: ?[]const []const u8 = null,
    escape_formulas: bool = false,
};

pub const Encoded = union(enum) {
    text: []const u8,
    failed: Failure,
};

fn unsupported(message: []const u8) Encoded {
    return .{ .failed = .{ .kind = "CodecError.UnsupportedValue", .message = message } };
}

fn cellFailure(arena: std.mem.Allocator, cell: Cell, format: Format) error{OutOfMemory}!?Encoded {
    return switch (cell) {
        .nested => unsupported("CSV fields cannot hold maps or sequences"),
        .bytes => unsupported(try arena.print("Bytes is not representable in {s}", .{@tagName(format)})),
        .text, .null => null,
    };
}

fn formula(text: []const u8) bool {
    return text.len != 0 and switch (text[0]) {
        '=', '+', '-', '@', '\t', '\r' => true,
        else => false,
    };
}

const Writer = struct {
    out: std.ArrayList(u8) = .empty,
    arena: std.mem.Allocator,
    options: EncodeOptions,

    fn line(self: *Writer, cells: []const Cell) error{OutOfMemory}!?Encoded {
        if (cells.len == 1 and ((cells[0] == .null and self.options.format == .csv) or (cells[0] == .text and cells[0].text.len == 0))) {
            if (self.options.format == .tsv) return unsupported("a record with a single empty field needs quotes");
            try self.out.appendSlice(self.arena, "\"\"\n");
            return null;
        }
        for (cells, 0..) |cell, index| {
            if (index != 0) try self.out.append(self.arena, self.options.delimiter);
            switch (cell) {
                .null => if (self.options.format == .tsv) try self.out.appendSlice(self.arena, "\\N"),
                .text => |text| try self.field(text),
                .nested, .bytes => unreachable,
            }
        }
        try self.out.append(self.arena, '\n');
        return null;
    }

    fn field(self: *Writer, text: []const u8) error{OutOfMemory}!void {
        if (self.options.format == .tsv) {
            for (text) |byte| switch (byte) {
                '\t' => try self.out.appendSlice(self.arena, "\\t"),
                '\n' => try self.out.appendSlice(self.arena, "\\n"),
                '\r' => try self.out.appendSlice(self.arena, "\\r"),
                '\\' => try self.out.appendSlice(self.arena, "\\\\"),
                else => try self.out.append(self.arena, byte),
            };
            return;
        }
        const escaped = self.options.escape_formulas and formula(text);
        const quoted = escaped or std.mem.findAny(u8, text, &.{ self.options.delimiter, '"', '\n', '\r' }) != null;
        if (!quoted) return self.out.appendSlice(self.arena, text);
        try self.out.append(self.arena, '"');
        if (escaped) try self.out.append(self.arena, '\'');
        for (text) |byte| {
            if (byte == '"') try self.out.append(self.arena, '"');
            try self.out.append(self.arena, byte);
        }
        try self.out.append(self.arena, '"');
    }
};

/// Encode rows, or report the first value the reference refuses. Null rows
/// mean the document is not a sequence.
pub fn encode(arena: std.mem.Allocator, rows: ?[]const Row, options: EncodeOptions) error{OutOfMemory}!Encoded {
    if (options.columns) |columns| {
        for (columns, 0..) |column, index| {
            for (columns[0..index]) |previous| {
                if (std.mem.eql(u8, previous, column)) return .{ .failed = .{ .kind = "CodecError.Options", .message = try arena.print("duplicate column `{s}`", .{column}) } };
            }
        }
    }
    const items = rows orelse return unsupported("CSV documents are sequences of records");
    var writer: Writer = .{ .arena = arena, .options = options };
    var columns: ?[]const []const u8 = options.columns;
    var list_width: ?usize = null;
    var ordered: std.ArrayList(Cell) = .empty;
    if (options.headers) if (options.columns) |names| {
        const header = try arena.alloc(Cell, names.len);
        for (header, names) |*cell, name| cell.* = .{ .text = name };
        if (try writer.line(header)) |refused| return refused;
    };
    for (items) |row| switch (row) {
        .scalar => return unsupported("CSV records must be maps or sequences"),
        .list => |cells| {
            if (options.columns != null) return unsupported("explicit CSV columns require record rows");
            for (cells) |cell| if (try cellFailure(arena, cell, options.format)) |refused| return refused;
            if (list_width) |width| {
                if (cells.len != width) return unsupported(try arena.print("record has {d} fields, expected {d}", .{ cells.len, width }));
            } else list_width = cells.len;
            if (try writer.line(cells)) |refused| return refused;
        },
        .record => |record| {
            const known = columns orelse blk: {
                for (record.names, 0..) |name, index| {
                    for (record.names[0..index]) |previous| {
                        if (std.mem.eql(u8, previous, name)) return .{ .failed = .{ .kind = "CodecError.DuplicateKey", .message = try arena.print("duplicate field `{s}`", .{name}) } };
                    }
                }
                for (record.cells) |cell| if (try cellFailure(arena, cell, options.format)) |refused| return refused;
                columns = record.names;
                if (options.headers) {
                    const header = try arena.alloc(Cell, record.names.len);
                    for (header, record.names) |*cell, name| cell.* = .{ .text = name };
                    if (try writer.line(header)) |refused| return refused;
                }
                break :blk record.names;
            };
            ordered.clearRetainingCapacity();
            try ordered.appendNTimes(arena, .null, known.len);
            const seen = try arena.alloc(bool, known.len);
            @memset(seen, false);
            for (record.names, record.cells) |name, cell| {
                const index = for (known, 0..) |column, at| {
                    if (std.mem.eql(u8, column, name)) break at;
                } else return unsupported(try arena.print("field `{s}` is not a column", .{name}));
                if (seen[index]) return .{ .failed = .{ .kind = "CodecError.DuplicateKey", .message = try arena.print("duplicate field `{s}`", .{name}) } };
                seen[index] = true;
                if (try cellFailure(arena, cell, options.format)) |refused| return refused;
                ordered.items[index] = cell;
            }
            for (seen, known) |present, name| {
                if (!present) return unsupported(try arena.print("record is missing column `{s}`", .{name}));
            }
            if (try writer.line(ordered.items)) |refused| return refused;
        },
    };
    return .{ .text = writer.out.items };
}

test "csv decodes quoted fields and reports the reference's failures" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const table = try decode(arena, "a,b\r\n\"x,\"\"y\",2\n", .csv, ',', true);
    try std.testing.expectEqualStrings("x,\"y", table.records.rows[0][0].?);
    const width = try decode(arena, "a,b\n1\n", .csv, ',', true);
    try std.testing.expectEqualStrings("record has 1 field, expected 2", width.failed.message);
    const encoded = try encode(arena, &.{.{ .list = &.{ .{ .text = "=1" }, .null } }}, .{ .format = .csv, .delimiter = ',', .escape_formulas = true });
    try std.testing.expectEqualStrings("\"'=1\",\n", encoded.text);
}

test "single null and empty text have distinct CSV and TSV record encodings" {
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const csv_options: EncodeOptions = .{ .format = .csv, .delimiter = ',' };
    const tsv_options: EncodeOptions = .{ .format = .tsv, .delimiter = '\t' };
    const null_row: []const Row = &.{.{ .list = &.{.null} }};
    const empty_row: []const Row = &.{.{ .list = &.{.{ .text = "" }} }};
    try std.testing.expectEqualStrings("\"\"\n", (try encode(arena, null_row, csv_options)).text);
    try std.testing.expectEqualStrings("\"\"\n", (try encode(arena, empty_row, csv_options)).text);
    try std.testing.expectEqualStrings("\\N\n", (try encode(arena, null_row, tsv_options)).text);
    try std.testing.expectEqualStrings("a record with a single empty field needs quotes", (try encode(arena, empty_row, tsv_options)).failed.message);
}
