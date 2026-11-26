const std = @import("std");
const t = @import("types.zig");
const parse = @import("parse.zig");

/// One delivered JSON Lines record. `events` is owned by the caller; release
/// it with `deinit` before asking the reader for the next record.
pub const Record = struct {
    line: usize,
    item: usize,
    events: t.EventList,

    pub fn deinit(self: *Record) void {
        self.events.deinit();
        self.* = undefined;
    }
};

/// Reads newline-delimited JSON values. `next` delivers one complete record at
/// a time; a malformed later record returns an error while earlier records
/// have already reached the caller. Blank lines are skipped but still counted
/// in `line`, matching XSH's line and item coordinates.
pub const Lines = struct {
    gpa: std.mem.Allocator,
    source: []const u8,
    options: t.Options,
    cursor: usize = 0,
    line_number: usize = 0,
    item: usize = 0,
    diagnostic: t.Diagnostics = .{},

    pub fn init(gpa: std.mem.Allocator, source: []const u8, options: t.Options) Lines {
        return .{ .gpa = gpa, .source = source, .options = options };
    }

    /// The failure details for the most recent `next` error.
    pub fn diagnostics(self: *const Lines) *const t.Diagnostics {
        return &self.diagnostic;
    }

    pub fn next(self: *Lines) t.Error!?Record {
        if (self.cursor > self.source.len) return null;
        if (self.cursor == self.source.len and self.options.input_limit < self.cursor) return self.fail(.limit, "codec input exceeds the configured limit");
        while (true) {
            if (self.cursor >= self.source.len) return null;
            if (self.cursor >= self.options.input_limit) return self.fail(.limit, "codec input exceeds the configured limit");
            const newline = std.mem.indexOfScalarPos(u8, self.source, self.cursor, '\n');
            const raw_end = newline orelse self.source.len;
            const consumed = if (newline != null) raw_end + 1 else raw_end;
            self.line_number += 1;
            self.cursor = consumed;
            var text = self.source[getLineStart(self.source, raw_end)..raw_end];
            if (text.len != 0 and text[text.len - 1] == '\r') text = text[0 .. text.len - 1];
            text = std.mem.trim(u8, text, " \t");
            if (text.len == 0) continue;

            self.item += 1;
            if (self.item > self.options.max_items) return self.fail(.limit, "codec sequence exceeds the item limit");
            var events = t.EventList.init(self.gpa);
            errdefer events.deinit();
            parse.parse(self.gpa, text, events.sink(), self.options, &self.diagnostic) catch |err| {
                self.diagnostic.item = self.item;
                self.diagnostic.line = self.line_number;
                return err;
            };
            return .{ .line = self.line_number, .item = self.item, .events = events };
        }
    }

    fn fail(self: *Lines, kind: t.Kind, message: []const u8) t.Error {
        self.diagnostic = .{
            .kind = kind,
            .line = self.line_number,
            .item = self.item,
            .message = message,
        };
        return switch (kind) {
            .limit => error.Limit,
            .syntax => error.Syntax,
            .duplicate_key => error.DuplicateKey,
            .overflow => error.Overflow,
            .io => error.Io,
        };
    }
};

fn getLineStart(source: []const u8, end: usize) usize {
    var start = end;
    while (start > 0 and source[start - 1] != '\n') start -= 1;
    return start;
}

/// Reads the whole source from `reader` and returns the bytes as one slice
/// owned by `gpa`. Sources longer than `options.input_limit` are rejected with
/// `error.Limit` rather than returned as a valid prefix. A read failure is
/// reported as `error.Io`; allocator failure as `error.OutOfMemory`.
pub fn readSource(
    gpa: std.mem.Allocator,
    reader: *std.Io.Reader,
    options: t.Options,
) t.Error![]u8 {
    var bytes: std.ArrayList(u8) = .empty;
    errdefer bytes.deinit(gpa);
    var buffer: [8192]u8 = undefined;
    while (true) {
        const remaining = options.input_limit - bytes.items.len;
        const room = if (remaining >= buffer.len) buffer.len else remaining + 1;
        const count = reader.readSliceShort(buffer[0..room]) catch return error.Io;
        if (count == 0) break;
        bytes.appendSlice(gpa, buffer[0..count]) catch return error.OutOfMemory;
        if (bytes.items.len > options.input_limit) return error.Limit;
        if (count < room) break;
    }
    return bytes.toOwnedSlice(gpa) catch return error.OutOfMemory;
}
