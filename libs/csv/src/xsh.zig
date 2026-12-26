const std = @import("std");
const common = @import("common.zig");
const writer = @import("writer.zig");

pub const Format = enum { csv, tsv };

/// Failure variants XSH reports for table codecs.
pub const Error = error{
    DuplicateKey,
    Syntax,
    Options,
    Encoding,
    UnsupportedValue,
    Limit,
    Internal,
    OutOfMemory,
    ReadFailed,
    WriteFailed,
};

pub const Options = struct {
    format: Format = .csv,
    headers: bool = true,
    /// A single ASCII byte, except NUL, CR, LF and quote. Null selects the
    /// format preset (comma for CSV, tab for TSV).
    delimiter: ?u8 = null,
    /// XSH rejects table input larger than 64 MiB.
    max_input_bytes: usize = 64 * 1024 * 1024,
    /// Wrap formula-looking fields in quotes and prefix them with an apostrophe.
    escape_formulas: bool = false,

    pub fn effectiveDelimiter(self: Options) ?u8 {
        if (self.delimiter) |d| return d;
        return switch (self.format) {
            .csv => ',',
            .tsv => '\t',
        };
    }
};

/// Validates delimiter policy shared by XSH's CSV and TSV codecs.
pub fn validateOptions(options: Options) Error!void {
    const delim = options.effectiveDelimiter().?;
    if (delim == 0 or delim == '\r' or delim == '\n' or delim == '"' or delim >= 0x80) {
        return error.Options;
    }
    var opts = common.CsvOpts{
        .column_delim = delim,
        .column_line_end_prefix = if (delim == '\r') null else '\r',
    };
    if (!opts.valid()) return error.Options;
}

/// A decoded field. XSH's TSV preset recognizes `\N` as null.
pub const Field = ?[]const u8;

/// A decoded record whose fields are owned by the allocator passed to decode.
pub const Record = struct {
    fields: []Field,

    pub fn deinit(self: Record, alloc: std.mem.Allocator) void {
        for (self.fields) |field| {
            if (field) |text| alloc.free(text);
        }
        alloc.free(self.fields);
    }
};

/// A decoded document. With headers enabled, `columns` holds the header fields
/// and `records` holds only data rows.
pub const Document = struct {
    columns: []Field = &.{},
    records: []Record = &.{},

    pub fn deinit(self: Document, alloc: std.mem.Allocator) void {
        for (self.columns) |column| {
            if (column) |text| alloc.free(text);
        }
        if (self.columns.len != 0) alloc.free(self.columns);
        for (self.records) |record| record.deinit(alloc);
        alloc.free(self.records);
    }
};

pub const Rows = struct {
    text: []const u8,
    format: Format,
    delimiter: u8,
    index: usize = 0,

    /// Input is UTF-8 and delimiter policy has already been validated by the caller.
    pub fn init(text: []const u8, format: Format, delimiter: u8) Rows {
        return .{ .text = text, .format = format, .delimiter = delimiter };
    }

    pub const Problem = struct { message: []const u8, offset: ?usize = null };

    pub const Row = union(enum) { fields: []const Field, malformed: Problem };

    /// Skips blank lines. Parsed fields can borrow input or storage in the
    /// caller's scratch arena. A malformed row leaves this decoder at its error.
    pub fn next(self: *Rows, scratch: std.mem.Allocator) error{OutOfMemory}!?Row {
        while (self.atTerminator()) self.skipTerminator();
        if (self.index == self.text.len) return null;
        const parsed = try self.row(scratch);
        return parsed;
    }

    fn atTerminator(self: *const Rows) bool {
        return self.index < self.text.len and (self.text[self.index] == '\n' or self.text[self.index] == '\r');
    }

    fn skipTerminator(self: *Rows) void {
        if (self.text[self.index] == '\r' and self.index + 1 < self.text.len and self.text[self.index + 1] == '\n') self.index += 1;
        self.index += 1;
    }

    fn row(self: *Rows, scratch: std.mem.Allocator) error{OutOfMemory}!Row {
        var fields: std.ArrayList(Field) = .empty;
        while (true) {
            const field = switch (self.format) {
                .csv => switch (try self.csvField(scratch)) {
                    .text => |text| text,
                    .malformed => |problem| return .{ .malformed = problem },
                },
                .tsv => try self.tsvField(scratch),
            };
            try fields.append(scratch, field);
            if (self.index >= self.text.len) break;
            if (self.text[self.index] == self.delimiter) {
                self.index += 1;
                continue;
            }
            self.skipTerminator();
            break;
        }
        return .{ .fields = try fields.toOwnedSlice(scratch) };
    }

    fn csvField(self: *Rows, scratch: std.mem.Allocator) error{OutOfMemory}!union(enum) { text: []const u8, malformed: Problem } {
        if (self.index < self.text.len and self.text[self.index] == '"') {
            self.index += 1;
            var out: std.ArrayList(u8) = .empty;
            while (true) {
                if (self.index >= self.text.len) return .{ .malformed = .{ .message = "unterminated quoted field" } };
                const byte = self.text[self.index];
                self.index += 1;
                if (byte != '"') {
                    try out.append(scratch, byte);
                    continue;
                }
                if (self.index < self.text.len and self.text[self.index] == '"') {
                    try out.append(scratch, '"');
                    self.index += 1;
                    continue;
                }
                break;
            }
            if (self.index < self.text.len and self.text[self.index] != self.delimiter and !self.atTerminator()) {
                return .{ .malformed = .{ .message = "unexpected character after a quoted field", .offset = self.index } };
            }
            const text = try out.toOwnedSlice(scratch);
            return .{ .text = text };
        }
        const start = self.index;
        while (self.index < self.text.len and self.text[self.index] != self.delimiter and !self.atTerminator()) : (self.index += 1) {
            if (self.text[self.index] == '"') return .{ .malformed = .{ .message = "unexpected quote in an unquoted field", .offset = self.index } };
        }
        return .{ .text = self.text[start..self.index] };
    }

    fn tsvField(self: *Rows, scratch: std.mem.Allocator) error{OutOfMemory}!Field {
        const start = self.index;
        while (self.index < self.text.len and self.text[self.index] != self.delimiter and !self.atTerminator()) self.index += 1;
        const raw = self.text[start..self.index];
        if (std.mem.eql(u8, raw, "\\N")) return null;
        if (std.mem.indexOfScalar(u8, raw, '\\') == null) return raw;
        var out: std.ArrayList(u8) = .empty;
        var at: usize = 0;
        while (at < raw.len) : (at += 1) {
            if (raw[at] != '\\' or at + 1 == raw.len) {
                try out.append(scratch, raw[at]);
                continue;
            }
            at += 1;
            try out.append(scratch, switch (raw[at]) {
                't' => '\t',
                'n' => '\n',
                'r' => '\r',
                else => raw[at],
            });
        }
        const text = try out.toOwnedSlice(scratch);
        return text;
    }
};

/// Decodes a complete CSV or TSV document into records. Input is validated as
/// strict UTF-8 before any record is delivered, matching XSH's Encoding error.
/// The returned document and its fields are owned by `alloc` and are released
/// by `Document.deinit`; no field borrows from `input`.
pub fn decode(
    alloc: std.mem.Allocator,
    input: []const u8,
    options: Options,
) Error!Document {
    try validateOptions(options);
    if (input.len > options.max_input_bytes) return error.Limit;
    if (!std.unicode.utf8ValidateSlice(input)) return error.Encoding;
    var records: std.ArrayList(Record) = .empty;
    errdefer {
        for (records.items) |record| record.deinit(alloc);
        records.deinit(alloc);
    }

    var scratch = std.heap.ArenaAllocator.init(alloc);
    defer scratch.deinit();
    const bom = "\xef\xbb\xbf";
    const payload = if (std.mem.startsWith(u8, input, bom)) input[bom.len..] else input;
    var rows = Rows.init(payload, options.format, options.effectiveDelimiter().?);
    var width: ?usize = null;
    var header: ?Record = null;
    defer if (header) |h| h.deinit(alloc);

    while (try rows.next(scratch.allocator())) |item| {
        defer _ = scratch.reset(.retain_capacity);
        const borrowed = switch (item) {
            .fields => |fields| fields,
            .malformed => return error.Syntax,
        };
        if (width) |expected| {
            if (expected != borrowed.len) return error.Syntax;
        } else width = borrowed.len;

        if (options.headers and header == null) {
            for (borrowed, 0..) |name, i| {
                if (name == null) return error.Syntax;
                for (borrowed[0..i]) |previous| {
                    if (std.mem.eql(u8, previous.?, name.?)) return error.DuplicateKey;
                }
            }
            header = try ownRow(alloc, borrowed);
        } else {
            const record = try ownRow(alloc, borrowed);
            errdefer record.deinit(alloc);
            try records.append(alloc, record);
        }
    }

    var columns: []Field = &.{};
    if (header) |h| {
        columns = h.fields;
        header = null;
    }
    errdefer {
        for (columns) |column| {
            if (column) |text| alloc.free(text);
        }
        if (columns.len != 0) alloc.free(columns);
    }
    return .{
        .columns = columns,
        .records = try records.toOwnedSlice(alloc),
    };
}

fn ownRow(alloc: std.mem.Allocator, borrowed: []const Field) Error!Record {
    const fields = try alloc.alloc(Field, borrowed.len);
    errdefer alloc.free(fields);
    var filled: usize = 0;
    errdefer for (fields[0..filled]) |field| if (field) |text| alloc.free(text);
    for (borrowed, fields) |field, *copy| {
        copy.* = if (field) |text| try alloc.dupe(u8, text) else null;
        filled += 1;
    }
    return .{ .fields = fields };
}

fn needsQuoting(field: []const u8, options: Options) bool {
    const delim = options.effectiveDelimiter().?;
    if (std.mem.indexOfScalar(u8, field, delim) != null) return true;
    if (std.mem.indexOfScalar(u8, field, '"') != null) return true;
    if (std.mem.indexOfScalar(u8, field, '\r') != null) return true;
    if (std.mem.indexOfScalar(u8, field, '\n') != null) return true;
    return options.escape_formulas and isFormula(field);
}

fn isFormula(field: []const u8) bool {
    return field.len > 0 and switch (field[0]) {
        '=', '+', '-', '@', '\t', '\r' => true,
        else => false,
    };
}

fn writeField(out: *std.Io.Writer, field: []const u8, options: Options) Error!void {
    if (options.format == .tsv) {
        for (field) |byte| switch (byte) {
            '\t' => try out.writeAll("\\t"),
            '\n' => try out.writeAll("\\n"),
            '\r' => try out.writeAll("\\r"),
            '\\' => try out.writeAll("\\\\"),
            else => try out.writeByte(byte),
        };
        return;
    }
    if (!needsQuoting(field, options)) {
        try out.writeAll(field);
        return;
    }
    try out.writeByte('"');
    if (options.escape_formulas and isFormula(field)) try out.writeByte('\'');
    for (field) |byte| {
        if (byte == '"') try out.writeByte('"');
        try out.writeByte(byte);
    }
    try out.writeByte('"');
}

/// A row with named fields, matching XSH's record rows.
pub const NamedRow = struct {
    names: []const []const u8,
    fields: []const Field,
};

fn findName(names: []const []const u8, wanted: []const u8) ?usize {
    for (names, 0..) |name, i| {
        if (std.mem.eql(u8, name, wanted)) return i;
    }
    return null;
}

/// Encodes records with optional explicit column order. When columns are
/// omitted, the first row's names are used, as in XSH. A null is an empty field
/// in CSV and `\N` in TSV. A row's only field is quoted when it is empty, since
/// a blank line is not a row. TSV has no quotes, so it can't hold such a row.
pub fn encode(
    alloc: std.mem.Allocator,
    columns: ?[]const []const u8,
    headers: bool,
    rows: []const NamedRow,
    options: Options,
) Error![]u8 {
    try validateOptions(options);
    if (columns) |names| {
        for (names, 0..) |name, i| {
            for (names[0..i]) |previous| {
                if (std.mem.eql(u8, previous, name)) return error.Options;
            }
        }
    }

    var out: std.Io.Writer.Allocating = .init(alloc);
    errdefer out.deinit();
    const delim = options.effectiveDelimiter().?;
    const output_columns = columns orelse if (rows.len != 0) rows[0].names else &.{};

    if (headers) {
        const start = out.written().len;
        for (output_columns, 0..) |name, i| {
            if (i != 0) try out.writer.writeByte(delim);
            try writeField(&out.writer, name, options);
        }
        try endRow(&out, start, output_columns.len, options);
    }

    for (rows) |row| {
        const start = out.written().len;
        if (row.names.len != row.fields.len) return error.UnsupportedValue;
        if (columns) |names| {
            if (row.names.len != names.len) return error.UnsupportedValue;
        }
        for (output_columns, 0..) |name, i| {
            if (i != 0) try out.writer.writeByte(delim);
            const index = findName(row.names, name) orelse return error.UnsupportedValue;
            if (index >= row.fields.len) return error.UnsupportedValue;
            if (columns == null and row.names.len != output_columns.len) return error.UnsupportedValue;
            if (row.fields[index]) |text| {
                try writeField(&out.writer, text, options);
            } else if (options.format == .tsv) {
                try out.writer.writeAll("\\N");
            }
        }
        try endRow(&out, start, output_columns.len, options);
    }
    return out.toOwnedSlice();
}

fn endRow(out: *std.Io.Writer.Allocating, start: usize, width: usize, options: Options) Error!void {
    if (width == 1 and out.written().len == start) {
        if (options.format == .tsv) return error.UnsupportedValue;
        try out.writer.writeAll("\"\"");
    }
    try out.writer.writeByte('\n');
}
