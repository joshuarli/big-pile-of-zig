//! XSH's INI value policy: text-only values, case-sensitive names, duplicate
//! rejection, and sorted emission of globals followed by sections.

const std = @import("std");
const ini = @import("ini.zig");

const Allocator = std.mem.Allocator;

pub const Error = error{
    Syntax,
    DuplicateKey,
    UnsupportedValue,
    Limit,
    Encoding,
    LineTooLong,
    ReadFailed,
    WriteFailed,
    OutOfMemory,
};

pub const DecodeOptions = struct {
    max_line_bytes: usize = ini.default_max_line_bytes,
    max_document_bytes: usize = 64 * 1024 * 1024,
    failure: ?*Failure = null,
};

/// The reason a decode or encode failed, in the words XSH reports. The
/// message is allocated with the call's allocator.
pub const Failure = struct {
    message: []const u8 = "",
};

fn fail(alloc: Allocator, failure: ?*Failure, err: Error, comptime format: []const u8, args: anytype) Error {
    if (failure) |out| out.message = try std.fmt.allocPrint(alloc, format, args);
    return err;
}

fn quotedName(alloc: Allocator, text: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(alloc);
    try out.append(alloc, '"');
    const view = std.unicode.Utf8View.init(text) catch return alloc.dupe(u8, text);
    var points = view.iterator();
    while (points.nextCodepointSlice()) |slice| {
        const point = std.unicode.utf8Decode(slice) catch unreachable;
        switch (point) {
            '\\' => try out.appendSlice(alloc, "\\\\"),
            '"' => try out.appendSlice(alloc, "\\\""),
            '\n' => try out.appendSlice(alloc, "\\n"),
            '\r' => try out.appendSlice(alloc, "\\r"),
            '\t' => try out.appendSlice(alloc, "\\t"),
            0 => try out.appendSlice(alloc, "\\0"),
            0x01...0x08, 0x0b, 0x0c, 0x0e...0x1f, 0x7f...0x9f, 0xad, 0x200b...0x200f, 0x2028...0x202e, 0x2060...0x2064, 0xfeff => {
                var buffer: [16]u8 = undefined;
                try out.appendSlice(alloc, std.fmt.bufPrint(&buffer, "\\u{{{x}}}", .{point}) catch unreachable);
            },
            else => try out.appendSlice(alloc, slice),
        }
    }
    try out.append(alloc, '"');
    return out.toOwnedSlice(alloc);
}

pub const Value = union(enum) {
    string: []const u8,
    int: i64,
    boolean: bool,
    null: void,
    bytes: []const u8,
    sequence: []const Value,
    table: void,
};

pub const FieldMap = std.StringArrayHashMapUnmanaged(Value);

pub const Section = struct {
    fields: FieldMap = .empty,
};

pub const Document = struct {
    globals: FieldMap = .empty,
    sections: std.StringArrayHashMapUnmanaged(Section) = .empty,

    /// Frees the index maps. Names and text are borrowed from the caller's
    /// allocator and must outlive the document.
    pub fn deinit(self: *Document, alloc: Allocator) void {
        self.globals.deinit(alloc);
        for (self.sections.values()) |*entry| entry.fields.deinit(alloc);
        self.sections.deinit(alloc);
        self.* = undefined;
    }

    pub fn global(self: *const Document, name: []const u8) ?Value {
        return self.globals.get(name);
    }

    pub fn section(self: *const Document, name: []const u8) ?*const Section {
        return self.sections.getPtr(name);
    }

    pub fn putGlobal(self: *Document, alloc: Allocator, name: []const u8, value: Value) Error!void {
        return self.putGlobalReporting(alloc, name, value, null);
    }

    fn putGlobalReporting(self: *Document, alloc: Allocator, name: []const u8, value: Value, failure: ?*Failure) Error!void {
        if (self.sections.contains(name)) return fail(alloc, failure, error.DuplicateKey, "`{s}` is a key and a section", .{name});
        if (self.globals.contains(name)) return fail(alloc, failure, error.DuplicateKey, "duplicate key `{s}`", .{name});
        try self.globals.put(alloc, name, value);
    }

    pub fn putSectionField(
        self: *Document,
        alloc: Allocator,
        section_name: []const u8,
        name: []const u8,
        value: Value,
    ) Error!void {
        return self.putSectionFieldReporting(alloc, section_name, name, value, null);
    }

    fn putSectionFieldReporting(
        self: *Document,
        alloc: Allocator,
        section_name: []const u8,
        name: []const u8,
        value: Value,
        failure: ?*Failure,
    ) Error!void {
        if (self.globals.contains(section_name)) return fail(alloc, failure, error.DuplicateKey, "`{s}` is a key and a section", .{section_name});
        const entry = try self.sections.getOrPut(alloc, section_name);
        if (!entry.found_existing) entry.value_ptr.* = .{};
        if (entry.value_ptr.fields.contains(name)) return fail(alloc, failure, error.DuplicateKey, "duplicate key `{s}`", .{name});
        try entry.value_ptr.fields.put(alloc, name, value);
    }
};

const Pending = struct {
    section: ?[]const u8,
    name: []const u8,
    value: std.ArrayListUnmanaged(u8) = .empty,
    indent: usize,
    blanks: usize = 0,
    continued: bool = false,
};

fn isSpace(byte: u8) bool {
    return byte == ' ' or byte == '\t';
}

fn commentStart(text: []const u8) usize {
    var text_before = false;
    for (text, 0..) |byte, index| {
        const after_whitespace = index > 0 and isSpace(text[index - 1]);
        if (after_whitespace and (byte == ';' or (byte == '#' and text_before))) return index;
        if (!isSpace(byte)) text_before = true;
    }
    return text.len;
}

fn sectionClose(content: []const u8) ?usize {
    for (content, 0..) |byte, index| {
        if (byte != ']') continue;
        const rest = std.mem.trimStart(u8, content[index + 1 ..], " \t");
        if (rest.len == 0 or rest[0] == ';' or rest[0] == '#') return index;
    }
    return null;
}

fn parseValue(alloc: Allocator, raw: []const u8) ![]const u8 {
    const leading = raw.len - std.mem.trimStart(u8, raw, " \t").len;
    if (leading < raw.len and (raw[leading] == '"' or raw[leading] == '\'')) {
        const quote = raw[leading];
        var index = leading + 1;
        var escapes = false;
        while (index < raw.len) {
            if (raw[index] == '\\' and quote == '"' and index + 1 < raw.len and
                (raw[index + 1] == '"' or raw[index + 1] == '\\'))
            {
                escapes = true;
                index += 2;
                continue;
            }
            if (raw[index] == quote) break;
            index += 1;
        }
        if (index < raw.len) {
            const rest = std.mem.trimStart(u8, raw[index + 1 ..], " \t");
            if (rest.len == 0 or rest[0] == ';' or rest[0] == '#') {
                const inner = raw[leading + 1 .. index];
                if (!escapes) return alloc.dupe(u8, inner);
                var unescaped: std.ArrayListUnmanaged(u8) = .empty;
                errdefer unescaped.deinit(alloc);
                var byte_index: usize = 0;
                while (byte_index < inner.len) {
                    if (inner[byte_index] == '\\' and byte_index + 1 < inner.len) {
                        byte_index += 1;
                    }
                    try unescaped.append(alloc, inner[byte_index]);
                    byte_index += 1;
                }
                return unescaped.toOwnedSlice(alloc);
            }
        }
    }
    const end = commentStart(raw);
    const start = @min(leading, end);
    return alloc.dupe(u8, std.mem.trimEnd(u8, raw[start..end], " \t"));
}

fn finish(alloc: Allocator, doc: *Document, pending: *Pending, failure: ?*Failure) Error!void {
    const text = try pending.value.toOwnedSlice(alloc);
    const value: Value = .{ .string = text };
    if (pending.section) |section_name| {
        try doc.putSectionFieldReporting(alloc, section_name, pending.name, value, failure);
    } else {
        try doc.putGlobalReporting(alloc, pending.name, value, failure);
    }
    pending.* = undefined;
}

fn continueValue(alloc: Allocator, pending: *Pending, content: []const u8) !void {
    const text = std.mem.trimEnd(u8, content[0..commentStart(content)], " \t");
    if (pending.value.items.len != 0 or pending.continued) {
        try pending.value.appendNTimes(alloc, '\n', pending.blanks + 1);
    }
    try pending.value.appendSlice(alloc, text);
    pending.blanks = 0;
    pending.continued = true;
}

/// Decode XSH's INI dialect. Values are always text; names keep their case.
/// The document's indexes are allocated with `alloc`; its text borrows from
/// `text` and the caller's allocator, so deinitialize the document before
/// freeing that storage.
pub fn decode(alloc: Allocator, text: []const u8, options: DecodeOptions) Error!Document {
    if (text.len > options.max_document_bytes) return fail(alloc, options.failure, error.Limit, "codec input exceeds 64 MiB", .{});
    if (!std.unicode.utf8ValidateSlice(text)) return fail(alloc, options.failure, error.Encoding, "invalid UTF-8", .{});

    var reader = std.Io.Reader.fixed(if (std.mem.startsWith(u8, text, "\xef\xbb\xbf")) text[3..] else text);
    var line_writer: std.Io.Writer.Allocating = .init(alloc);
    defer line_writer.deinit();
    var doc: Document = .{};
    errdefer doc.deinit(alloc);
    var pending: ?Pending = null;
    var section_name: ?[]const u8 = null;

    while (true) {
        line_writer.clearRetainingCapacity();
        const count = try ini.readLine(&reader, &line_writer.writer, options.max_line_bytes);
        const discarded = reader.discard(.limited(1)) catch |err| switch (err) {
            error.EndOfStream => 0,
            error.ReadFailed => return error.ReadFailed,
        };
        if (count == 0 and discarded == 0) break;
        var line = line_writer.written();
        if (line.len > 0 and line[line.len - 1] == '\r') line = line[0 .. line.len - 1];

        const without_indent = std.mem.trimStart(u8, line, " \t");
        const indent = line.len - without_indent.len;
        const content = std.mem.trimEnd(u8, without_indent, " \t");
        if (content.len == 0) {
            if (pending) |*open| open.blanks += 1;
            continue;
        }
        if (content[0] == ';' or content[0] == '#') continue;

        if (pending) |*open| {
            if (indent > open.indent) {
                try continueValue(alloc, open, content);
                continue;
            }
            const completed = open.*;
            try finish(alloc, &doc, open, options.failure);
            pending = null;
            _ = completed;
        }

        if (content[0] == '[') {
            const close = sectionClose(content) orelse {
                if (std.mem.indexOfScalar(u8, content, ']') != null) return fail(alloc, options.failure, error.Syntax, "unexpected text after the section header", .{});
                return fail(alloc, options.failure, error.Syntax, "missing `]` of the section header", .{});
            };
            const name = try alloc.dupe(u8, content[1..close]);
            if (doc.globals.contains(name)) return fail(alloc, options.failure, error.DuplicateKey, "`{s}` is a key and a section", .{name});
            const new_section = try doc.sections.getOrPut(alloc, name);
            if (!new_section.found_existing) new_section.value_ptr.* = .{};
            section_name = name;
            continue;
        }

        const delimiter = std.mem.indexOfAny(u8, content, "=:") orelse return fail(alloc, options.failure, error.Syntax, "expected `=` or `:` after the key", .{});
        const key = std.mem.trimEnd(u8, content[0..delimiter], " \t");
        if (key.len == 0) return fail(alloc, options.failure, error.Syntax, "missing key before the delimiter", .{});
        pending = .{
            .section = section_name,
            .name = try alloc.dupe(u8, key),
            .value = .empty,
            .indent = indent,
        };
        const value = try parseValue(alloc, content[delimiter + 1 ..]);
        try pending.?.value.appendSlice(alloc, value);
    }

    if (pending) |*open| try finish(alloc, &doc, open, options.failure);
    return doc;
}

/// Read and decode an INI file, bounded by `options.max_document_bytes`.
/// Deinitialize the returned document before freeing `alloc`.
pub fn readFile(
    alloc: Allocator,
    io: std.Io,
    dir: std.Io.Dir,
    path: []const u8,
    options: DecodeOptions,
) !Document {
    const bytes = try dir.readFileAllocOptions(
        io,
        path,
        alloc,
        .limited(options.max_document_bytes),
        .@"1",
        0,
    );
    defer alloc.free(bytes);
    return decode(alloc, bytes, options);
}

/// Encode and write an INI file. Without `overwrite`, an existing path fails
/// with `error.Exists` before any bytes are written.
pub fn writeFile(
    alloc: Allocator,
    io: std.Io,
    dir: std.Io.Dir,
    path: []const u8,
    doc: *const Document,
    overwrite: bool,
) !void {
    if (!overwrite) {
        var exists = true;
        dir.access(io, path, .{}) catch |err| switch (err) {
            error.FileNotFound => exists = false,
            else => return err,
        };
        if (exists) return error.Exists;
    }
    const text = try encode(alloc, doc);
    defer alloc.free(text);
    try dir.writeFile(io, .{ .sub_path = path, .data = text });
}

fn writableKey(key: []const u8) bool {
    if (key.len == 0) return false;
    if (!std.mem.eql(u8, std.mem.trim(u8, key, " \t"), key)) return false;
    if (key[0] == '[' or key[0] == ';' or key[0] == '#') return false;
    if (std.mem.startsWith(u8, key, "\xef\xbb\xbf")) return false;
    return std.mem.indexOfAny(u8, key, "=:\n\r") == null;
}

fn writableSection(name: []const u8) bool {
    if (std.mem.indexOfAny(u8, name, "\n\r") != null) return false;
    for (name, 0..) |byte, index| {
        if (byte != ']') continue;
        const rest = std.mem.trimStart(u8, name[index + 1 ..], " \t");
        if (rest.len > 0 and (rest[0] == ';' or rest[0] == '#')) return false;
    }
    return true;
}

fn needsQuotes(value: []const u8) bool {
    if (value.len == 0) return false;
    return !std.mem.eql(u8, std.mem.trim(u8, value, " \t"), value) or
        commentStart(value) < value.len or
        value[0] == '"' or value[0] == '\'';
}

fn quoted(alloc: Allocator, value: []const u8) ![]const u8 {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(alloc);
    try out.append(alloc, '"');
    for (value) |byte| {
        if (byte == '\\' or byte == '"') try out.append(alloc, '\\');
        try out.append(alloc, byte);
    }
    try out.append(alloc, '"');
    return out.toOwnedSlice(alloc);
}

/// A line of a value that spans lines can't be quoted.
fn plainLine(line: []const u8) bool {
    return !needsQuotes(line) and line[0] != '#' and line[0] != ';';
}

fn continuation(alloc: Allocator, value: []const u8) Error![]const u8 {
    if (std.mem.indexOfScalar(u8, value, '\r') != null) return error.UnsupportedValue;
    var lines = std.mem.splitScalar(u8, value, '\n');
    const first = lines.next().?;
    if (first.len == 0 or !plainLine(first)) return error.UnsupportedValue;
    var out: std.ArrayListUnmanaged(u8) = .empty;
    errdefer out.deinit(alloc);
    try out.appendSlice(alloc, first);
    var last = first;
    while (lines.next()) |line| {
        last = line;
        if (line.len == 0) {
            try out.append(alloc, '\n');
            continue;
        }
        if (!plainLine(line)) return error.UnsupportedValue;
        try out.appendSlice(alloc, "\n    ");
        try out.appendSlice(alloc, line);
    }
    if (last.len == 0) return error.UnsupportedValue;
    return out.toOwnedSlice(alloc);
}

fn writeEntry(alloc: Allocator, out: *std.Io.Writer, key: []const u8, value: Value, failure: ?*Failure) Error!void {
    const text = switch (value) {
        .string => |string| string,
        .sequence => return fail(alloc, failure, error.UnsupportedValue, "INI cannot represent sequences", .{}),
        .table => return fail(alloc, failure, error.UnsupportedValue, "INI supports globals and one level of sections", .{}),
        .bytes => return fail(alloc, failure, error.UnsupportedValue, "Bytes is not representable in ini", .{}),
        .int, .boolean, .null => return fail(alloc, failure, error.UnsupportedValue, "INI fields must be strings", .{}),
    };
    if (!writableKey(key)) return fail(alloc, failure, error.UnsupportedValue, "key {s} cannot be written", .{try quotedName(alloc, key)});
    try out.print("{s} =", .{key});
    var rendered: []const u8 = undefined;
    if (std.mem.indexOfAny(u8, text, "\n\r") != null) {
        rendered = continuation(alloc, text) catch |err| switch (err) {
            error.UnsupportedValue => return fail(alloc, failure, err, "value {s} cannot be written as continuation lines", .{try quotedName(alloc, text)}),
            else => return err,
        };
    } else if (needsQuotes(text)) {
        rendered = try quoted(alloc, text);
    } else {
        rendered = text;
    }
    if (rendered.len > 0 and rendered[0] != ';') try out.writeByte(' ');
    try out.writeAll(rendered);
    try out.writeByte('\n');
}

const NamedField = struct { name: []const u8, value: Value };
const NamedSection = struct { name: []const u8, section: *const Section };

fn lessField(_: void, a: NamedField, b: NamedField) bool {
    return std.mem.order(u8, a.name, b.name) == .lt;
}

fn lessSection(_: void, a: NamedSection, b: NamedSection) bool {
    return std.mem.order(u8, a.name, b.name) == .lt;
}

fn sortedFields(alloc: Allocator, map: FieldMap) ![]NamedField {
    var items: std.ArrayListUnmanaged(NamedField) = .empty;
    errdefer items.deinit(alloc);
    for (map.keys(), map.values()) |name, value| try items.append(alloc, .{ .name = name, .value = value });
    std.mem.sort(NamedField, items.items, {}, lessField);
    return items.toOwnedSlice(alloc);
}

fn sortedSections(alloc: Allocator, map: std.StringArrayHashMapUnmanaged(Section)) ![]NamedSection {
    var items: std.ArrayListUnmanaged(NamedSection) = .empty;
    errdefer items.deinit(alloc);
    for (map.keys(), map.values()) |name, *section| try items.append(alloc, .{ .name = name, .section = section });
    std.mem.sort(NamedSection, items.items, {}, lessSection);
    return items.toOwnedSlice(alloc);
}

/// Emit XSH's INI form: sorted globals, then sorted sections, with one blank
/// line between groups. The caller owns the returned slice.
pub fn encode(alloc: Allocator, doc: *const Document) Error![]u8 {
    return encodeReporting(alloc, doc, null);
}

/// Encode as `encode` does, recording why a document cannot be written.
pub fn encodeReporting(alloc: Allocator, doc: *const Document, failure: ?*Failure) Error![]u8 {
    const globals = try sortedFields(alloc, doc.globals);
    defer alloc.free(globals);
    const sections = try sortedSections(alloc, doc.sections);
    defer alloc.free(sections);

    var discard: std.Io.Writer.Discarding = .init(&.{});
    var global_index: usize = 0;
    var section_index: usize = 0;
    while (global_index < globals.len or section_index < sections.len) {
        if (section_index == sections.len or (global_index < globals.len and std.mem.order(u8, globals[global_index].name, sections[section_index].name) == .lt)) {
            const field = globals[global_index];
            try writeEntry(alloc, &discard.writer, field.name, field.value, failure);
            global_index += 1;
            continue;
        }
        const entry = sections[section_index];
        if (!writableSection(entry.name)) return fail(alloc, failure, error.UnsupportedValue, "section {s} cannot be written", .{try quotedName(alloc, entry.name)});
        const fields = try sortedFields(alloc, entry.section.fields);
        defer alloc.free(fields);
        for (fields) |field| try writeEntry(alloc, &discard.writer, field.name, field.value, failure);
        section_index += 1;
    }

    var out: std.Io.Writer.Allocating = .init(alloc);
    errdefer out.deinit();
    for (globals) |field| try writeEntry(alloc, &out.writer, field.name, field.value, failure);
    if (globals.len > 0 and sections.len > 0) try out.writer.writeByte('\n');
    for (sections, 0..) |entry, index| {
        if (index > 0) try out.writer.writeByte('\n');
        if (!writableSection(entry.name)) return fail(alloc, failure, error.UnsupportedValue, "section {s} cannot be written", .{try quotedName(alloc, entry.name)});
        try out.writer.print("[{s}]\n", .{entry.name});
        const fields = try sortedFields(alloc, entry.section.fields);
        defer alloc.free(fields);
        for (fields) |field| try writeEntry(alloc, &out.writer, field.name, field.value, failure);
    }
    return out.toOwnedSlice();
}
