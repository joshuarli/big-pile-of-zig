const std = @import("std");
const common = @import("common.zig");
const stream = @import("zero_allocs/stream.zig");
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

/// Rejects quote misuse before the streaming parser writes a field, since the
/// donor's zero-allocation writer assumes well-formed quoting.
fn validateQuotes(input: []const u8, delim: u8) Error!void {
    var quoted = false;
    var i: usize = 0;
    while (i < input.len) {
        const byte = input[i];
        if (quoted) {
            if (byte != '"') {
                i += 1;
                continue;
            }
            if (i + 1 < input.len and input[i + 1] == '"') {
                i += 2;
                continue;
            }
            quoted = false;
            i += 1;
            if (i < input.len and input[i] != delim and
                input[i] != '\n' and input[i] != '\r') return error.Syntax;
            continue;
        }
        if (byte == '"') {
            if (i != 0 and input[i - 1] != delim and input[i - 1] != '\n' and input[i - 1] != '\r') {
                return error.Syntax;
            }
            quoted = true;
        }
        i += 1;
    }
    if (quoted) return error.Syntax;
}

fn mapReadError(err: anyerror) Error {
    return switch (err) {
        error.UnexpectedEndOfFile,
        error.QuotePrematurelyTerminated,
        error.UnexpectedQuote,
        error.InvalidLineEnding,
        error.EndOfStream,
        => error.Syntax,
        error.InternalLimitReached => error.Limit,
        error.OutOfMemory => error.OutOfMemory,
        error.ReadFailed => error.ReadFailed,
        error.WriteFailed => error.WriteFailed,
        else => error.Internal,
    };
}

fn tsvUnescape(alloc: std.mem.Allocator, text: []const u8, format: Format) Error!Field {
    if (format != .tsv) {
        const copy = try alloc.dupe(u8, text);
        return copy;
    }
    if (std.mem.eql(u8, text, "\\N")) return null;
    if (std.mem.indexOfScalar(u8, text, '\\') == null) {
        const copy = try alloc.dupe(u8, text);
        return copy;
    }
    var out: std.Io.Writer.Allocating = .init(alloc);
    errdefer out.deinit();
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        if (text[i] == '\\' and i + 1 < text.len) {
            i += 1;
            switch (text[i]) {
                't' => try out.writer.writeByte('\t'),
                'n' => try out.writer.writeByte('\n'),
                'r' => try out.writer.writeByte('\r'),
                '\\' => try out.writer.writeByte('\\'),
                else => try out.writer.writeByte(text[i]),
            }
        } else {
            try out.writer.writeByte(text[i]);
        }
    }
    const value = try out.toOwnedSlice();
    return value;
}

fn appendField(fields: *std.ArrayList(Field), alloc: std.mem.Allocator, field: Field) Error!void {
    errdefer if (field) |text| alloc.free(text);
    try fields.append(alloc, field);
}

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
    try validateQuotes(input, options.effectiveDelimiter().?);

    var records: std.ArrayList(Record) = .empty;
    errdefer {
        for (records.items) |record| record.deinit(alloc);
        records.deinit(alloc);
    }

    var field_values: std.ArrayList(Field) = .empty;
    defer field_values.deinit(alloc);

    const reader = std.Io.Reader.fixed(input);
    var parser = stream.init(reader, std.Io.Writer, .{
        .column_delim = options.effectiveDelimiter().?,
    });

    var widths: ?usize = null;
    var header: ?Record = null;
    defer if (header) |h| h.deinit(alloc);

    while (!parser.done()) {
        var field_writer: std.Io.Writer.Allocating = .init(alloc);
        defer field_writer.deinit();
        parser.next(&field_writer.writer) catch |err| return mapReadError(err);
        const text = try field_writer.toOwnedSlice();
        errdefer alloc.free(text);
        const field = try tsvUnescape(alloc, text, options.format);
        alloc.free(text);
        try appendField(&field_values, alloc, field);

        if (!parser.atRowEnd()) continue;

        const fields = try alloc.dupe(Field, field_values.items);
        field_values.clearRetainingCapacity();
        var record = Record{ .fields = fields };
        errdefer record.deinit(alloc);

        if (widths) |width| {
            if (width != fields.len) return error.Syntax;
        } else {
            widths = fields.len;
        }

        if (options.headers and header == null) {
            for (fields, 0..) |name, i| {
                if (name == null) return error.Syntax;
                for (fields[0..i]) |previous| {
                    if (std.mem.eql(u8, previous.?, name.?)) return error.DuplicateKey;
                }
            }
            header = record;
            continue;
        }
        try records.append(alloc, record);
    }

    if (field_values.items.len != 0) {
        const fields = try alloc.dupe(Field, field_values.items);
        const record = Record{ .fields = fields };
        if (widths != null and widths.? != fields.len) {
            record.deinit(alloc);
            return error.Syntax;
        }
        try records.append(alloc, record);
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

fn needsQuoting(field: []const u8, options: Options) bool {
    const delim = options.effectiveDelimiter().?;
    if (std.mem.indexOfScalar(u8, field, delim) != null) return true;
    if (std.mem.indexOfScalar(u8, field, '"') != null) return true;
    if (std.mem.indexOfScalar(u8, field, '\r') != null) return true;
    if (std.mem.indexOfScalar(u8, field, '\n') != null) return true;
    if (options.escape_formulas and field.len > 0) {
        return switch (field[0]) {
            '=', '+', '-', '@' => true,
            else => false,
        };
    }
    return false;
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
    if (options.escape_formulas and field.len > 0 and
        (field[0] == '=' or field[0] == '+' or field[0] == '-' or field[0] == '@'))
    {
        try out.writeByte('\'');
    }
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
/// omitted, the first row's names are used, as in XSH. Null fields are written
/// as an empty field; TSV null markers are not emitted by this writer.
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
        for (output_columns, 0..) |name, i| {
            if (i != 0) try out.writer.writeByte(delim);
            try writeField(&out.writer, name, options);
        }
        try out.writer.writeByte('\n');
    }

    for (rows) |row| {
        if (row.names.len != row.fields.len) return error.UnsupportedValue;
        if (columns) |names| {
            if (row.names.len != names.len) return error.UnsupportedValue;
        }
        for (output_columns, 0..) |name, i| {
            if (i != 0) try out.writer.writeByte(delim);
            const index = findName(row.names, name) orelse return error.UnsupportedValue;
            if (index >= row.fields.len) return error.UnsupportedValue;
            if (columns == null and row.names.len != output_columns.len) return error.UnsupportedValue;
            if (row.fields[index]) |text| try writeField(&out.writer, text, options);
        }
        try out.writer.writeByte('\n');
    }
    return out.toOwnedSlice();
}
