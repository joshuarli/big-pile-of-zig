//! `xsht guide`: XSH's agent guide and its porting guides. The topics are the
//! agent guide's own sections, so only that page names them.
const std = @import("std");

const page = std.mem.trimEnd(u8, @embedFile("xsht_reference/guide/agent-context.md"), "\n");
const porting = [_]Topic{
    guide("shell", @embedFile("xsht_reference/guide/shell-porting-guide.md")),
    guide("python", @embedFile("xsht_reference/guide/python-porting-guide.md")),
    guide("python-cases", @embedFile("xsht_reference/guide/python-porting-cases.md")),
    guide("typescript", @embedFile("xsht_reference/guide/typescript-porting-guide.md")),
};

const Topic = struct { name: []const u8, title: []const u8, text: []const u8 };

fn guide(name: []const u8, text: []const u8) Topic {
    const end = std.mem.indexOfScalar(u8, text, '\n').?;
    return .{ .name = name, .title = text["# ".len..end], .text = std.mem.trimEnd(u8, text, "\n") };
}

/// Each section is named by the first word of its heading in lowercase.
fn topics(arena: std.mem.Allocator) ![]const Topic {
    var found: std.ArrayList(Topic) = .empty;
    var fenced = false;
    var offset: usize = 0;
    var lines = std.mem.splitScalar(u8, page, '\n');
    while (lines.next()) |line| : (offset += line.len + 1) {
        if (std.mem.startsWith(u8, line, "```")) {
            fenced = !fenced;
            continue;
        }
        if (fenced or !std.mem.startsWith(u8, line, "## ")) continue;
        if (found.items.len != 0) endSection(&found, offset);
        const title = std.mem.trimEnd(u8, line["## ".len..], " \t\r");
        const word = for (title, 0..) |c, at| {
            if (!std.ascii.isAlphanumeric(c)) break title[0..at];
        } else title;
        try found.append(arena, .{ .name = try std.ascii.allocLowerString(arena, word), .title = title, .text = page[offset..] });
    }
    try found.appendSlice(arena, &porting);
    return found.items;
}

/// Ends the last section before the one that starts at `end`.
fn endSection(found: *std.ArrayList(Topic), end: usize) void {
    const last = &found.items[found.items.len - 1];
    const start = page.len - last.text.len;
    last.text = std.mem.trimEnd(u8, page[start..end], "\n");
}

pub fn run(arena: std.mem.Allocator, out: *std.Io.Writer, err: *std.Io.Writer, args: []const [:0]const u8) !u8 {
    var names: std.ArrayList([]const u8) = .empty;
    var list = false;
    for (args) |arg| {
        if (std.mem.eql(u8, arg, "--list")) {
            list = true;
        } else if (std.mem.startsWith(u8, arg, "-")) {
            try err.print("xsht: unknown `xsht guide` option '{s}'\n", .{arg});
            return 2;
        } else try names.append(arena, arg);
    }
    const known = try topics(arena);
    if (list) {
        if (names.items.len != 0) {
            try err.writeAll("xsht: `xsht guide --list` takes no arguments\n");
            return 2;
        }
        var width: usize = 0;
        for (known) |topic| width = @max(width, topic.name.len);
        for (known) |topic| {
            try out.writeAll(topic.name);
            try out.splatByteAll(' ', width + 2 - topic.name.len);
            try out.print("{s}\n", .{topic.title});
        }
        return 0;
    }
    if (names.items.len == 0) {
        try out.print("{s}\n", .{page});
        return 0;
    }
    var texts: std.ArrayList([]const u8) = .empty;
    for (names.items) |name| {
        const topic = for (known) |topic| {
            if (std.mem.eql(u8, topic.name, name)) break topic;
        } else {
            try err.print("xsht: the guide has no topic `{s}`; topics: ", .{name});
            for (known, 0..) |topic, i| try err.print("{s}{s}", .{ if (i == 0) "" else ", ", topic.name });
            try err.writeAll("\n");
            return 2;
        };
        try texts.append(arena, topic.text);
    }
    try out.print("{s}\n", .{try std.mem.join(arena, "\n\n", texts.items)});
    return 0;
}
