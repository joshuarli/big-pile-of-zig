const std = @import("std");

pub const Error = std.Io.Writer.Error || error{OutOfMemory};

pub const Column = struct { header: []const u8, right_aligned: bool };

pub fn stdoutColumns(stdout: std.Io.File) ?usize {
    var size: std.posix.winsize = undefined;
    if (std.c.ioctl(stdout.handle, @intCast(std.posix.T.IOCGWINSZ), &size) != 0 or size.col == 0) return null;
    return size.col;
}

pub fn columnsLimit(terminal: ?usize, environment: ?[]const u8) usize {
    if (terminal) |width| return @max(width, 20);
    if (environment) |text| {
        const digits = if (std.mem.startsWith(u8, text, "+")) text[1..] else text;
        for (digits) |digit| if (!std.ascii.isDigit(digit)) return 120;
        const width = std.fmt.parseInt(usize, text, 10) catch return 120;
        if (width >= 20) return width;
    }
    return 120;
}

pub fn sanitize(arena: std.mem.Allocator, text: []const u8) Error![]const u8 {
    const view = std.unicode.Utf8View.init(text) catch return "?";
    var out = std.Io.Writer.Allocating.init(arena);
    var units = view.iterator();
    var start: usize = 0;
    while (units.nextCodepoint()) |point| {
        const unit = text[start..units.i];
        start = units.i;
        switch (point) {
            '\n' => try out.writer.writeAll("\\n"),
            '\r' => try out.writer.writeAll("\\r"),
            '\t' => try out.writer.writeAll("\\t"),
            0...8, 11...12, 14...31, 127...159 => try out.writer.writeByte('?'),
            else => try out.writer.writeAll(unit),
        }
    }
    return out.written();
}

fn cellWidth(text: []const u8) usize {
    return std.unicode.utf8CountCodepoints(text) catch unreachable;
}

fn border(out: *std.Io.Writer, widths: []const usize, left: []const u8, middle: []const u8, right: []const u8) Error!void {
    try out.writeAll(left);
    for (widths, 0..) |count, index| {
        try out.splatBytesAll("─", count + 2);
        try out.writeAll(if (index + 1 == widths.len) right else middle);
    }
    try out.writeByte('\n');
}

fn row(out: *std.Io.Writer, widths: []const usize, columns: []const Column, remaining: [][]const u8) Error!void {
    while (true) {
        var has_more = false;
        try out.writeAll("│");
        for (remaining, widths, columns) |*cell, limit, column| {
            var characters = std.unicode.Utf8View.initUnchecked(cell.*).iterator();
            var used: usize = 0;
            while (used < limit and characters.nextCodepointSlice() != null) used += 1;
            const content = cell.*[0..characters.i];
            cell.* = if (limit == 0) "" else cell.*[characters.i..];
            has_more = has_more or cell.len != 0;
            try out.writeByte(' ');
            if (column.right_aligned) try out.splatByteAll(' ', limit - used);
            try out.writeAll(content);
            if (!column.right_aligned) try out.splatByteAll(' ', limit - used);
            try out.writeAll(" │");
        }
        try out.writeByte('\n');
        if (!has_more) return;
    }
}

pub fn render(arena: std.mem.Allocator, out: *std.Io.Writer, columns: []const Column, cells: []const []const u8, row_count: usize, terminal_width: usize) Error!void {
    const widths = try arena.alloc(usize, columns.len);
    const remaining = try arena.alloc([]const u8, columns.len);
    const border_width = columns.len * 3 + 1;
    var total = border_width;
    for (columns, widths, 0..) |column, *limit, index| {
        var longest = cellWidth(column.header);
        for (0..row_count) |record| longest = @max(longest, cellWidth(cells[record * columns.len + index]));
        limit.* = @min(longest, 80);
        total += limit.*;
        remaining[index] = column.header;
    }
    const target = @max(terminal_width, border_width);
    while (total > target) : (total -= 1) {
        var widest: usize = 0;
        for (widths, 0..) |limit, index| {
            if (limit >= widths[widest]) widest = index;
        }
        widths[widest] -= 1;
    }
    try border(out, widths, "┌", "┬", "┐");
    try row(out, widths, columns, remaining);
    try border(out, widths, "├", "┼", "┤");
    for (0..row_count) |record| {
        @memcpy(remaining, cells[record * columns.len ..][0..columns.len]);
        try row(out, widths, columns, remaining);
        if (record + 1 != row_count) try border(out, widths, "├", "┼", "┤");
    }
    try border(out, widths, "└", "┴", "┘");
}

test "table sanitization retains UTF-8 slices and escapes controls" {
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    try std.testing.expectEqualStrings("é\\n中?", try sanitize(arena, "é\n中\x01"));
    try std.testing.expectEqualStrings("?", try sanitize(arena, "\xff"));
}
