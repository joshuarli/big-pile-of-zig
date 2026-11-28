//! A loaded source file and the mapping from byte offsets to the one-based
//! line and Unicode-scalar column positions XSH diagnostics render.

const std = @import("std");

pub const Span = struct {
    start: u32,
    end: u32,

    pub fn join(a: Span, b: Span) Span {
        return .{ .start = @min(a.start, b.start), .end = @max(a.end, b.end) };
    }

    pub fn len(self: Span) u32 {
        return self.end - self.start;
    }
};

pub const Position = struct {
    line: u32,
    column: u32,
};

pub const Source = struct {
    /// The path exactly as the caller named it; diagnostics print it unchanged.
    path: []const u8,
    text: []const u8,
    /// Byte offset of the first byte of each line.
    line_starts: []const u32,

    pub fn init(gpa: std.mem.Allocator, path: []const u8, text: []const u8) error{ OutOfMemory, SourceTooLarge }!Source {
        if (text.len > std.math.maxInt(u32) - 1) return error.SourceTooLarge;
        var starts: std.ArrayList(u32) = .empty;
        errdefer starts.deinit(gpa);
        try starts.append(gpa, 0);
        for (text, 0..) |byte, i| {
            if (byte == '\n') try starts.append(gpa, @intCast(i + 1));
        }
        return .{ .path = path, .text = text, .line_starts = try starts.toOwnedSlice(gpa) };
    }

    pub fn deinit(self: *Source, gpa: std.mem.Allocator) void {
        gpa.free(self.line_starts);
        self.* = undefined;
    }

    pub fn lineIndex(self: Source, offset: u32) usize {
        var lo: usize = 0;
        var hi: usize = self.line_starts.len;
        while (hi - lo > 1) {
            const mid = lo + (hi - lo) / 2;
            if (self.line_starts[mid] <= offset) lo = mid else hi = mid;
        }
        return lo;
    }

    pub fn position(self: Source, offset: u32) Position {
        const index = self.lineIndex(offset);
        const start = self.line_starts[index];
        return .{
            .line = @intCast(index + 1),
            .column = @intCast(scalarCount(self.text[start..offset]) + 1),
        };
    }

    /// The text of a line without its terminator (`\n` or `\r\n`).
    pub fn lineText(self: Source, index: usize) []const u8 {
        const start = self.line_starts[index];
        var end: usize = if (index + 1 < self.line_starts.len) self.line_starts[index + 1] - 1 else self.text.len;
        if (end > start and self.text[end - 1] == '\r') end -= 1;
        return self.text[start..end];
    }

    pub fn slice(self: Source, span: Span) []const u8 {
        return self.text[span.start..span.end];
    }
};

pub fn scalarCount(bytes: []const u8) usize {
    var count: usize = 0;
    for (bytes) |byte| {
        if (byte & 0xC0 != 0x80) count += 1;
    }
    return count;
}
