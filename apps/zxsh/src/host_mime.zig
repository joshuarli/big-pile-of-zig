//! `mime.lookup_ext`, `mime.lookup_path` and `mime.parse`: XSH's built-in
//! extension table, overlaid by the host's `/etc/mime.types` at each lookup,
//! and its media type parser.
const std = @import("std");
const types = @import("types.zig");

pub const overlay_path = "/etc/mime.types";

pub const Entry = struct { mime: []const u8, exts: []const []const u8 };

pub const Param = struct { name: []const u8, value: []const u8 };

pub const Parsed = struct { mime: []const u8, params: []const Param };

const Row = struct { mime: []const u8, exts: []const []const u8 };

const builtin = [_]Row{
    .{ .mime = "application/gzip", .exts = &.{"gz"} },
    .{ .mime = "application/json", .exts = &.{"json"} },
    .{ .mime = "application/octet-stream", .exts = &.{"bin"} },
    .{ .mime = "application/pdf", .exts = &.{"pdf"} },
    .{ .mime = "application/tar+gzip", .exts = &.{ "tar.gz", "tgz" } },
    .{ .mime = "application/x-tar", .exts = &.{"tar"} },
    .{ .mime = "application/xml", .exts = &.{"xml"} },
    .{ .mime = "application/zip", .exts = &.{"zip"} },
    .{ .mime = "image/gif", .exts = &.{"gif"} },
    .{ .mime = "image/jpeg", .exts = &.{ "jpg", "jpeg" } },
    .{ .mime = "image/png", .exts = &.{"png"} },
    .{ .mime = "image/svg+xml", .exts = &.{"svg"} },
    .{ .mime = "text/css", .exts = &.{"css"} },
    .{ .mime = "text/csv", .exts = &.{"csv"} },
    .{ .mime = "text/html", .exts = &.{ "html", "htm" } },
    .{ .mime = "text/markdown", .exts = &.{ "md", "markdown" } },
    .{ .mime = "text/plain", .exts = &.{ "txt", "text", "log" } },
    .{ .mime = "text/x-shellscript", .exts = &.{"sh"} },
};

const whitespace = " \t\n\r\x0b\x0c";

/// The entry for one extension: the last table row naming it wins, and the
/// host overlay's rows come after the built-in ones.
pub fn lookupExt(arena: std.mem.Allocator, ext: []const u8, overlay: ?[]const u8) error{OutOfMemory}!?Entry {
    const key = try normalize(arena, ext);
    if (key.len == 0) return null;
    var found: ?Entry = null;
    for (builtin) |row| if (try rowEntry(arena, row.mime, row.exts, key)) |entry| {
        found = entry;
    };
    const text = overlay orelse return found;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const raw = std.mem.trim(u8, line[0 .. std.mem.indexOfScalar(u8, line, '#') orelse line.len], whitespace);
        var words = std.mem.tokenizeAny(u8, raw, whitespace);
        const mime = words.next() orelse continue;
        var exts: std.ArrayList([]const u8) = .empty;
        while (words.next()) |word| try exts.append(arena, word);
        if (exts.items.len == 0 or try parse(arena, mime) == null) continue;
        if (try rowEntry(arena, try std.ascii.allocLowerString(arena, mime), exts.items, key)) |entry| found = entry;
    }
    return found;
}

/// Each suffix of the final component after a dot, longest first, looked up
/// until one is known.
pub fn lookupPath(arena: std.mem.Allocator, path: []const u8, overlay: ?[]const u8) error{OutOfMemory}!?Entry {
    const name = path[if (std.mem.lastIndexOfScalar(u8, path, '/')) |slash| slash + 1 else 0..];
    var dot = std.mem.indexOfScalar(u8, name, '.') orelse return null;
    while (true) {
        if (try lookupExt(arena, name[dot + 1 ..], overlay)) |entry| return entry;
        dot = std.mem.indexOfScalarPos(u8, name, dot + 1, '.') orelse return null;
    }
}

fn rowEntry(arena: std.mem.Allocator, mime: []const u8, raw: []const []const u8, key: []const u8) error{OutOfMemory}!?Entry {
    var exts: std.ArrayList([]const u8) = .empty;
    var matched = false;
    for (raw) |ext| {
        const normalized = try normalize(arena, ext);
        if (normalized.len == 0) continue;
        if (std.mem.eql(u8, normalized, key)) matched = true;
        try exts.append(arena, normalized);
    }
    if (!matched) return null;
    return .{ .mime = mime, .exts = exts.items };
}

fn normalize(arena: std.mem.Allocator, ext: []const u8) error{OutOfMemory}![]const u8 {
    return std.ascii.allocLowerString(arena, std.mem.trimStart(u8, ext, "."));
}

/// A media type with lowercase type, subtype and parameter names, its
/// parameters sorted by name with the last of a repeated name kept; null when
/// it is malformed.
pub fn parse(arena: std.mem.Allocator, value: []const u8) error{OutOfMemory}!?Parsed {
    var parts = std.mem.splitScalar(u8, value, ';');
    const mime = std.mem.trim(u8, parts.first(), whitespace);
    const slash = std.mem.indexOfScalar(u8, mime, '/') orelse return null;
    if (!isToken(mime[0..slash]) or !isToken(mime[slash + 1 ..])) return null;
    var params: std.ArrayList(Param) = .empty;
    while (parts.next()) |raw_part| {
        const part = std.mem.trim(u8, raw_part, whitespace);
        if (part.len == 0) continue;
        const equals = std.mem.indexOfScalar(u8, part, '=') orelse return null;
        const name = try std.ascii.allocLowerString(arena, std.mem.trim(u8, part[0..equals], whitespace));
        if (!isToken(name)) return null;
        const param_value = try paramValue(arena, std.mem.trim(u8, part[equals + 1 ..], whitespace)) orelse return null;
        for (params.items, 0..) |existing, index| {
            if (std.mem.eql(u8, existing.name, name)) {
                _ = params.orderedRemove(index);
                break;
            }
        }
        try params.append(arena, .{ .name = name, .value = param_value });
    }
    std.mem.sort(Param, params.items, {}, struct {
        fn less(_: void, a: Param, b: Param) bool {
            return std.mem.lessThan(u8, a.name, b.name);
        }
    }.less);
    return .{ .mime = try std.ascii.allocLowerString(arena, mime), .params = params.items };
}

fn paramValue(arena: std.mem.Allocator, value: []const u8) error{OutOfMemory}!?[]const u8 {
    if (value.len == 0 or value[0] != '"') return if (isToken(value)) value else null;
    const quoted = value[1..];
    if (quoted.len == 0 or quoted[quoted.len - 1] != '"') return null;
    var output: std.ArrayList(u8) = .empty;
    var escaped = false;
    for (quoted[0 .. quoted.len - 1]) |byte| {
        if (escaped) {
            try output.append(arena, byte);
            escaped = false;
        } else if (byte == '\\') {
            escaped = true;
        } else if (byte == '"') {
            return null;
        } else try output.append(arena, byte);
    }
    if (escaped) return null;
    return output.items;
}

fn isToken(value: []const u8) bool {
    if (value.len == 0) return false;
    for (value) |byte| switch (byte) {
        'a'...'z', 'A'...'Z', '0'...'9', '!', '#', '$', '&', '^', '_', '.', '+', '-' => {},
        else => return false,
    };
    return true;
}

/// `MimeInfo`: `{exts: List[Str], mime: Str}`.
pub fn infoType(table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    return (try table.record(arena, &.{ .{ .name = "exts", .ty = try table.list(arena, .str) }, .{ .name = "mime", .ty = .str } })).?;
}

/// `MimeParse`: `{params: Map[Str, Str], type: Str}`.
pub fn parseType(table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    return (try table.record(arena, &.{ .{ .name = "params", .ty = try table.map(arena, .str, .str) }, .{ .name = "type", .ty = .str } })).?;
}

pub fn matchesInfo(view: anytype, ty: types.Type) bool {
    const desc = view.desc(ty);
    if (desc != .record or desc.record.len != 2) return false;
    const exts = view.desc(desc.record[0].ty);
    return std.mem.eql(u8, desc.record[0].name, "exts") and exts == .list and exts.list == .str and
        std.mem.eql(u8, desc.record[1].name, "mime") and desc.record[1].ty == .str;
}

pub fn matchesParse(view: anytype, ty: types.Type) bool {
    const desc = view.desc(ty);
    if (desc != .record or desc.record.len != 2) return false;
    const params = view.desc(desc.record[0].ty);
    return std.mem.eql(u8, desc.record[0].name, "params") and params == .map and params.map.key == .str and params.map.value == .str and
        std.mem.eql(u8, desc.record[1].name, "type") and desc.record[1].ty == .str;
}

test "lookups normalize the query and prefer the longest known suffix" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try std.testing.expectEqualStrings("application/gzip", (try lookupExt(arena, "..GZ", null)).?.mime);
    try std.testing.expectEqualStrings("application/tar+gzip", (try lookupPath(arena, "dist/a.tar.gz", null)).?.mime);
    const overlaid = (try lookupExt(arena, "txt", "text/vnd.demo txt demo # note\n")).?;
    try std.testing.expectEqualStrings("text/vnd.demo", overlaid.mime);
    try std.testing.expectEqual(@as(usize, 2), overlaid.exts.len);
    const parsed = (try parse(arena, "Text/Plain; Charset=UTF-8; name=\"a b\"")).?;
    try std.testing.expectEqualStrings("text/plain", parsed.mime);
    try std.testing.expectEqualStrings("charset", parsed.params[0].name);
    try std.testing.expect(try parse(arena, "text/plain; name=\"open") == null);
}
