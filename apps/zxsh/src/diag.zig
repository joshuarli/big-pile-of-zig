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

pub const Diagnostic = struct {
    code: []const u8,
    message: []const u8,
    span: Span,
    /// Text after the marker; empty for runtime failures, which print none.
    label: []const u8,
    secondary: []const Secondary = &.{},
    note: ?[]const u8 = null,
    help: ?[]const u8 = null,
    /// XSH reports a stage's diagnostics grouped by pass: lexing before
    /// parsing; module docs and cycles, constant preparation, grouping,
    /// purity, then everything else when checking. Within a phase they keep
    /// report order.
    phase: u8 = 4,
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
    try w.print("err[{s}]: {s}\n", .{ d.code, d.message });
    if (d.secondary.len == 0) {
        try excerpt(w, source, d.span, d.label);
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
    if (d.help) |help| try w.print("help: {s}\n", .{help});
}

fn beforePrimaryLabel(secondary: Span, primary: Span) bool {
    return secondary.start < primary.start or (secondary.start == primary.start and secondary.end < primary.end);
}

/// The location, source line and marker that follow a diagnostic's header.
pub fn excerpt(w: *std.Io.Writer, source: Source, span: Span, label: []const u8) std.Io.Writer.Error!void {
    const pos = source.position(span.start);
    try w.print("  {s}:{d}:{d}\n", .{ source.pathAt(span.start), pos.line, pos.column });
    try marker(w, source, span, label, '^');
}

fn marker(w: *std.Io.Writer, source: Source, span: Span, label: []const u8, symbol: u8) std.Io.Writer.Error!void {
    const pos = source.position(span.start);
    const line_index = source.lineIndex(span.start);
    const line = source.lineText(line_index);
    try w.print("  {s}\n", .{line});
    const line_start = source.line_starts[line_index];
    const line_end = line_start + line.len;
    const marked_end = @max(@min(span.end, @as(u32, @intCast(line_end))), span.start);
    const width = @max(scalarCount(source.text[span.start..marked_end]), 1);
    try w.writeAll("  ");
    try w.splatByteAll(' ', pos.column - 1);
    try w.splatByteAll(symbol, width);
    if (label.len != 0) try w.print(" {s}", .{label});
    try w.writeByte('\n');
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
