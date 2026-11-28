//! A line-based unified diff in the layout XSH prints under a failed string
//! assertion: `--- original` / `+++ modified` headers, three lines of
//! context, `\ No newline at end of file` after a final line without one.

const std = @import("std");

const context = 3;

const Op = enum { equal, delete, insert };

const Edit = struct {
    op: Op,
    /// Index into the old lines for `equal` and `delete`, the new lines for `insert`.
    index: usize,
};

fn splitLines(arena: std.mem.Allocator, text: []const u8) error{OutOfMemory}![]const []const u8 {
    var lines: std.ArrayList([]const u8) = .empty;
    var start: usize = 0;
    for (text, 0..) |c, i| {
        if (c == '\n') {
            try lines.append(arena, text[start .. i + 1]);
            start = i + 1;
        }
    }
    if (start < text.len) try lines.append(arena, text[start..]);
    return lines.items;
}

/// A minimal edit script from a longest-common-subsequence table, with
/// deletions before insertions inside each change.
fn edits(arena: std.mem.Allocator, a: []const []const u8, b: []const []const u8) error{OutOfMemory}![]const Edit {
    const width = b.len + 1;
    const table = try arena.alloc(u32, (a.len + 1) * width);
    @memset(table, 0);
    var i = a.len;
    while (i > 0) {
        i -= 1;
        var j = b.len;
        while (j > 0) {
            j -= 1;
            table[i * width + j] = if (std.mem.eql(u8, a[i], b[j]))
                table[(i + 1) * width + j + 1] + 1
            else
                @max(table[(i + 1) * width + j], table[i * width + j + 1]);
        }
    }
    var out: std.ArrayList(Edit) = .empty;
    i = 0;
    var j: usize = 0;
    while (i < a.len or j < b.len) {
        if (i < a.len and j < b.len and std.mem.eql(u8, a[i], b[j])) {
            try out.append(arena, .{ .op = .equal, .index = i });
            i += 1;
            j += 1;
        } else if (j >= b.len or (i < a.len and table[(i + 1) * width + j] >= table[i * width + j + 1])) {
            try out.append(arena, .{ .op = .delete, .index = i });
            i += 1;
        } else {
            try out.append(arena, .{ .op = .insert, .index = j });
            j += 1;
        }
    }
    return out.items;
}

fn writeRange(w: *std.Io.Writer, start: usize, len: usize) std.Io.Writer.Error!void {
    if (len == 1) return w.print("{d}", .{start + 1});
    if (len == 0) return w.print("{d},0", .{start});
    try w.print("{d},{d}", .{ start + 1, len });
}

fn writeLine(w: *std.Io.Writer, prefix: u8, line: []const u8) std.Io.Writer.Error!void {
    try w.writeByte(prefix);
    try w.writeAll(line);
    if (line.len == 0 or line[line.len - 1] != '\n') try w.writeAll("\n\\ No newline at end of file\n");
}

pub fn write(arena: std.mem.Allocator, w: *std.Io.Writer, original: []const u8, modified: []const u8) (error{OutOfMemory} || std.Io.Writer.Error)!void {
    const a = try splitLines(arena, original);
    const b = try splitLines(arena, modified);
    const script = try edits(arena, a, b);
    try w.writeAll("--- original\n+++ modified\n");
    var at: usize = 0;
    while (at < script.len) {
        while (at < script.len and script[at].op == .equal) at += 1;
        if (at == script.len) break;
        // A hunk spans changes separated by at most twice the context.
        const first = at;
        var last = at;
        var scan = at;
        while (scan < script.len) {
            if (script[scan].op != .equal) {
                last = scan;
                scan += 1;
                continue;
            }
            var run = scan;
            while (run < script.len and script[run].op == .equal) run += 1;
            if (run == script.len or run - scan > 2 * context) break;
            scan = run;
        }
        const begin = first -| context;
        const end = @min(script.len, last + 1 + context);
        var old_start: usize = 0;
        var new_start: usize = 0;
        for (script[0..begin]) |e| switch (e.op) {
            .equal => {
                old_start += 1;
                new_start += 1;
            },
            .delete => old_start += 1,
            .insert => new_start += 1,
        };
        var old_len: usize = 0;
        var new_len: usize = 0;
        for (script[begin..end]) |e| switch (e.op) {
            .equal => {
                old_len += 1;
                new_len += 1;
            },
            .delete => old_len += 1,
            .insert => new_len += 1,
        };
        try w.writeAll("@@ -");
        try writeRange(w, old_start, old_len);
        try w.writeAll(" +");
        try writeRange(w, new_start, new_len);
        try w.writeAll(" @@\n");
        for (script[begin..end]) |e| switch (e.op) {
            .equal => try writeLine(w, ' ', a[e.index]),
            .delete => try writeLine(w, '-', a[e.index]),
            .insert => try writeLine(w, '+', b[e.index]),
        };
        at = end;
    }
}
