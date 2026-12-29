//! Diagnostics in XSH's human format:
//!
//!     err[CODE]: MESSAGE
//!       PATH:LINE:COLUMN
//!       SOURCE LINE
//!       ^^^ LABEL
//!     note: TEXT
//!     help: TEXT
//!
//! Consecutive diagnostics are separated by one blank line.

const std = @import("std");
const Source = @import("source.zig").Source;
const Span = @import("source.zig").Span;
const scalarCount = @import("source.zig").scalarCount;

pub const Secondary = struct { span: Span, label: []const u8 };
/// `exact`: the edit is the only meaning the rejected text can have.
pub const SourceEdit = struct { span: Span, replacement: []const u8, exact: bool = false };

pub const Diagnostic = struct {
    severity: enum { err, note, warn } = .err,
    code: []const u8,
    message: []const u8,
    span: Span,
    /// Text after the marker; empty for runtime failures, which print none.
    label: []const u8,
    secondary: []const Secondary = &.{},
    note: ?[]const u8 = null,
    additional_notes: []const []const u8 = &.{},
    help: ?[]const u8 = null,
    additional_help: []const []const u8 = &.{},
    migration_edit: ?SourceEdit = null,
    fix_edit: ?SourceEdit = null,
    fix_edits: []const SourceEdit = &.{},
    primary_marker: ?u8 = null,
    /// Only the place is shown, without the source line.
    unlabeled: bool = false,
    /// XSH reports a stage's diagnostics grouped by pass: lexing before
    /// parsing; module docs and cycles, constant preparation, grouping,
    /// purity, then everything else when checking. Within a phase they keep
    /// report order.
    phase: u8 = 4,

    pub fn hasFix(self: Diagnostic) bool {
        return self.fix_edit != null or self.fix_edits.len != 0;
    }
};

pub const List = struct {
    arena: std.mem.Allocator,
    items: std.ArrayList(Diagnostic) = .empty,

    pub fn add(self: *List, d: Diagnostic) error{OutOfMemory}!void {
        try self.items.append(self.arena, d);
    }

    pub fn fmt(self: *List, comptime format: []const u8, args: anytype) error{OutOfMemory}![]const u8 {
        return std.fmt.allocPrint(self.arena, format, args);
    }

    /// Gives `finding` the edit, the help that names it and, when the edited line
    /// is still one line, the help that shows it.
    pub fn withEdit(self: *List, source: Source, finding: Diagnostic, message: []const u8, edit: SourceEdit) error{OutOfMemory}!Diagnostic {
        var edited = finding;
        edited.help = if (edit.replacement.len == 0) message else try self.fmt("{s} -> {s}", .{ message, edit.replacement });
        edited.fix_edit = edit;
        const text = source.text;
        const start = if (std.mem.lastIndexOfScalar(u8, text[0..edit.span.start], '\n')) |newline| newline + 1 else 0;
        const end = std.mem.indexOfScalarPos(u8, text, edit.span.end, '\n') orelse text.len;
        const line = std.mem.trim(u8, try self.fmt("{s}{s}{s}", .{ text[start..edit.span.start], edit.replacement, text[edit.span.end..end] }), " \t\r\n");
        if (line.len != 0 and std.mem.indexOfScalar(u8, line, '\n') == null)
            edited.additional_help = try self.arena.dupe([]const u8, &.{try self.fmt("the line becomes: `{s}`", .{line})});
        return edited;
    }

    pub fn has(self: List) bool {
        return self.items.items.len != 0;
    }

    /// The diagnostics in report order.
    pub fn ordered(self: *List) []const Diagnostic {
        std.sort.insertion(Diagnostic, self.items.items, {}, struct {
            fn lessThan(_: void, a: Diagnostic, b: Diagnostic) bool {
                return a.phase < b.phase;
            }
        }.lessThan);
        return self.items.items;
    }
};

pub fn render(w: *std.Io.Writer, source: Source, d: Diagnostic) std.Io.Writer.Error!void {
    try w.writeAll(@tagName(d.severity));
    if (d.code.len != 0) try w.print("[{s}]", .{d.code});
    try w.print(": {s}\n", .{d.message});
    if (d.unlabeled) {
        const pos = source.position(d.span.start);
        try w.print("  {s}:{d}:{d}\n", .{ source.pathAt(d.span.start), pos.line, pos.column });
    } else if (d.secondary.len == 0) {
        try excerptWithMarker(w, source, d.span, d.label, d.primary_marker orelse if (d.severity == .warn) '-' else '^');
    } else {
        const pos = source.position(d.span.start);
        try w.print("  {s}:{d}:{d}\n", .{ source.pathAt(d.span.start), pos.line, pos.column });
        for (d.secondary) |secondary| {
            if (beforePrimaryLabel(secondary.span, d.span)) try marker(w, source, secondary.span, secondary.label, '-');
        }
        try marker(w, source, d.span, d.label, '^');
        for (d.secondary) |secondary| {
            if (!beforePrimaryLabel(secondary.span, d.span)) try marker(w, source, secondary.span, secondary.label, '-');
        }
    }
    if (d.note) |note| try w.print("note: {s}\n", .{note});
    for (d.additional_notes) |note| try w.print("note: {s}\n", .{note});
    if (d.help) |help| try w.print("help: {s}\n", .{help});
    for (d.additional_help) |help| try w.print("help: {s}\n", .{help});
}

pub fn renderJson(w: *std.Io.Writer, source: Source, d: Diagnostic) std.Io.Writer.Error!void {
    var json: std.json.Stringify = .{ .writer = w };
    try json.beginObject();
    try jsonField(&json, "code", if (d.code.len == 0) null else d.code);
    try jsonField(&json, "severity", switch (d.severity) {
        .err => "error",
        .warn => "warning",
        .note => "note",
    });
    try jsonField(&json, "message", d.message);
    try jsonSpan(&json, source, d.span);
    try json.objectField("labels");
    try json.beginArray();
    try jsonLabel(&json, source, d.span, "primary", d.label);
    for (d.secondary) |secondary| try jsonLabel(&json, source, secondary.span, "secondary", secondary.label);
    try json.endArray();
    try json.objectField("notes");
    try json.beginArray();
    if (d.note) |note| try json.write(note);
    for (d.additional_notes) |note| try json.write(note);
    try json.endArray();
    try json.objectField("helps");
    try json.beginArray();
    if (d.help) |help| try json.write(helpWithoutEdit(d, help));
    for (d.additional_help) |help| try json.write(help);
    try json.endArray();
    try json.objectField("fixes");
    try json.beginArray();
    if (d.fix_edit orelse if (d.fix_edits.len == 0) d.migration_edit else null) |edit| try jsonFixEdit(&json, source, d, edit);
    for (d.fix_edits) |edit| try jsonFixEdit(&json, source, d, edit);
    try json.endArray();
    try json.endObject();
    try w.writeByte('\n');
}

/// `help` without the replacement that the text form shows after it.
fn helpWithoutEdit(d: Diagnostic, help: []const u8) []const u8 {
    const edit = d.fix_edit orelse d.migration_edit orelse return help;
    if (!std.mem.endsWith(u8, help, edit.replacement)) return help;
    const message = help[0 .. help.len - edit.replacement.len];
    return if (std.mem.endsWith(u8, message, " -> ")) message[0 .. message.len - " -> ".len] else help;
}

fn jsonFixEdit(json: *std.json.Stringify, source: Source, d: Diagnostic, edit: SourceEdit) std.Io.Writer.Error!void {
    const file = source.fileAt(edit.span.start);
    try json.beginObject();
    try jsonField(json, "message", if (d.help) |help| helpWithoutEdit(d, help) else d.message);
    try jsonSpan(json, source, edit.span);
    try jsonField(json, "start_offset", edit.span.start - file.start);
    try jsonField(json, "end_offset", edit.span.end - file.start);
    try jsonField(json, "replacement", edit.replacement);
    try json.endObject();
}

fn jsonField(json: *std.json.Stringify, key: []const u8, value: anytype) std.Io.Writer.Error!void {
    try json.objectField(key);
    try json.write(value);
}

fn jsonSpan(json: *std.json.Stringify, source: Source, span: Span) std.Io.Writer.Error!void {
    const start = source.position(span.start);
    const end = source.position(span.end);
    try jsonField(json, "file", source.pathAt(span.start));
    try jsonField(json, "start_line", start.line);
    try jsonField(json, "start_column", start.column);
    try jsonField(json, "end_line", end.line);
    try jsonField(json, "end_column", end.column);
}

fn jsonLabel(json: *std.json.Stringify, source: Source, span: Span, style: []const u8, label: []const u8) std.Io.Writer.Error!void {
    try json.beginObject();
    try jsonField(json, "style", style);
    try jsonSpan(json, source, span);
    try jsonField(json, "text", if (label.len == 0) null else label);
    try json.endObject();
}

fn beforePrimaryLabel(secondary: Span, primary: Span) bool {
    return secondary.start < primary.start or (secondary.start == primary.start and secondary.end < primary.end);
}

/// The location, source line and marker that follow a diagnostic's header.
pub fn excerpt(w: *std.Io.Writer, source: Source, span: Span, label: []const u8) std.Io.Writer.Error!void {
    try excerptWithMarker(w, source, span, label, '^');
}

fn excerptWithMarker(w: *std.Io.Writer, source: Source, span: Span, label: []const u8, symbol: u8) std.Io.Writer.Error!void {
    const pos = source.position(span.start);
    try w.print("  {s}:{d}:{d}\n", .{ source.pathAt(span.start), pos.line, pos.column });
    try marker(w, source, span, label, symbol);
}

fn marker(w: *std.Io.Writer, source: Source, span: Span, label: []const u8, symbol: u8) std.Io.Writer.Error!void {
    const pos = source.position(span.start);
    const line_index = source.lineIndex(span.start);
    const line = source.lineText(line_index);
    const line_start = source.line_starts[line_index];
    const line_end = line_start + line.len;
    const marked_end = @max(@min(span.end, @as(u32, @intCast(line_end))), span.start);
    const width = @max(scalarCount(source.text[span.start..marked_end]), 1);
    const line_width = scalarCount(line);
    const label_start = pos.column - 1;
    const virtual_width = @max(line_width, label_start + width);
    const window = 158;
    const content = window - 2;
    const first: usize, const last: usize = if (virtual_width <= window)
        .{ 0, line_width }
    else blk: {
        const before = (content - @min(width, content)) / 2;
        const begin = @min(label_start -| before, virtual_width -| content);
        break :blk .{ begin, @min(begin + content, line_width) };
    };
    const leading = first != 0;
    const trailing = last < line_width;
    const indent = @intFromBool(leading) + (label_start -| first);
    const visible = if (trailing) @max(last -| label_start, 1) else window - indent;
    const clipped = width > visible;
    const marker_width = @min(width, visible - @intFromBool(clipped and !trailing));
    try w.writeAll("  ");
    if (leading) try w.writeAll("…");
    try w.writeAll(line[scalarByteIndex(line, first)..scalarByteIndex(line, last)]);
    if (trailing) try w.writeAll("…");
    try w.writeByte('\n');
    try w.writeAll("  ");
    try w.splatByteAll(' ', indent);
    try w.splatByteAll(symbol, marker_width);
    if (clipped) try w.writeAll("…");
    if (label.len != 0) try w.print(" {s}", .{label});
    try w.writeByte('\n');
}

fn scalarByteIndex(line: []const u8, index: usize) usize {
    var count: usize = 0;
    for (line, 0..) |byte, offset| {
        if (byte & 0xc0 == 0x80) continue;
        if (count == index) return offset;
        count += 1;
    }
    return line.len;
}

pub fn renderAll(w: *std.Io.Writer, source: Source, list: []const Diagnostic) std.Io.Writer.Error!void {
    for (list, 0..) |d, i| {
        if (i != 0) try w.writeByte('\n');
        try render(w, source, d);
    }
}

/// `PATH:L:C-L:C`, the location form runtime failures print after `at`.
pub fn writeRange(w: *std.Io.Writer, source: Source, span: Span) std.Io.Writer.Error!void {
    const a = source.position(span.start);
    const b = source.position(span.end);
    try w.print("{s}:{d}:{d}-{d}:{d}", .{ source.pathAt(span.start), a.line, a.column, b.line, b.column });
}
