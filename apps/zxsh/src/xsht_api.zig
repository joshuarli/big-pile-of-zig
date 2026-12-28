const std = @import("std");
const isSpace = @import("text").unicode.isWhiteSpace;
const Writer = std.Io.Writer;
const Allocator = std.mem.Allocator;
const Str = []const u8;
const Strings = std.ArrayList(Str);

fn eql(a: Str, b: Str) bool {
    return std.mem.eql(u8, a, b);
}

const Item = struct {
    id: Str,
    kind: enum { language, module, @"module-function", method, @"constructor-reference", record, @"enum", @"error" },
    summary: Str,
    contract: Str,
    effects: []const Str,
    example: ?Str,
    tags: []const Str,
    signatures: []const Str,
    variants: []const struct { name: Str, payload: ?Str = null, summary: Str } = &.{},

    fn contains(self: Item, term: Str) bool {
        for ([_]Str{ self.id, self.summary, self.contract }) |field| {
            if (std.ascii.findIgnoreCase(field, term) != null) return true;
        }
        for (self.tags) |tag| if (std.ascii.findIgnoreCase(tag, term) != null) return true;
        return false;
    }

    fn render(self: Item, out: *Writer, full: bool) !void {
        try out.print("\napi: {s}\nkind: {s}\npurpose: {s}\n", .{ self.id, @tagName(self.kind), self.summary });
        if (!full) return;
        if (self.contract.len != 0) try out.print("contract: {s}\n", .{self.contract});
        try list(out, "effects", self.effects);
        for (self.signatures) |signature| try out.print("signature: {s}\n", .{signature});
        if (self.variants.len != 0) try out.print("variants: {d}\n", .{self.variants.len});
        for (self.variants) |variant| {
            try out.print("variant: {s}\n", .{variant.name});
            if (variant.payload) |payload| try out.print("variant-payload: {s}\n", .{payload});
            if (variant.summary.len != 0) try out.print("variant-purpose: {s}\n", .{variant.summary});
        }
        if (self.tags.len != 0) try list(out, "tags", self.tags);
        if (self.example) |example| {
            try out.writeAll("example:\n");
            var lines = std.mem.splitScalar(u8, example, '\n');
            while (lines.next()) |line| {
                if (line.len == 0 and lines.index == null) break;
                try out.print("  {s}\n", .{std.mem.trimEnd(u8, line, "\r")});
            }
        }
    }

    fn list(out: *Writer, key: Str, values: []const Str) !void {
        try out.print("{s}: ", .{key});
        for (values, 0..) |value, i| {
            if (i != 0) try out.writeAll(", ");
            try out.writeAll(value);
        }
        try out.writeByte('\n');
    }
};

const Entry = struct { item: Item, json: Str };
const Kind = enum { module, api, method, record, @"enum", @"error", language, search };
const Details = enum { basic, full };
const Format = enum { text, jsonl };

fn word(rest: *Str) ?Str {
    var iter = std.unicode.Utf8View.initUnchecked(rest.*).iterator();
    var start: ?usize = null;
    while (true) {
        const pos = iter.i;
        const cp = iter.nextCodepoint() orelse break;
        if (isSpace(cp)) {
            if (start != null) {
                iter.i = pos;
                break;
            }
        } else if (start == null) start = pos;
    }
    const result = if (start) |at| rest.*[at..iter.i] else null;
    rest.* = rest.*[iter.i..];
    return result;
}

fn trim(input: Str) Str {
    var rest = input;
    const first = word(&rest) orelse return "";
    const start = input.len - rest.len - first.len;
    var end = input.len - rest.len;
    while (word(&rest) != null) end = input.len - rest.len;
    return input[start..end];
}

const Query = struct {
    raw: Str,
    kind: Kind,
    id: Str,
    group: bool,

    fn parse(arena: Allocator, err: *Writer, raw: Str) !?Query {
        const colon = std.mem.indexOfScalar(u8, raw, ':') orelse return invalid(err, raw, "expected KIND:VALUE");
        const value = trim(raw[colon + 1 ..]);
        if (value.len == 0) return invalid(err, raw, "selector value is empty");
        const kind = std.meta.stringToEnum(Kind, raw[0..colon]) orelse {
            try err.print("xsht api: invalid API query '{s}'; unknown selector kind '{s}'\n", .{ raw, raw[0..colon] });
            return null;
        };
        const dot = std.mem.indexOfScalar(u8, value, '.');
        if (kind == .api or (kind == .method and dot != null)) {
            if (dot == null or dot.? == 0 or dot.? == value.len - 1 or std.mem.lastIndexOfScalar(u8, value, '.') != dot)
                return invalid(err, raw, "expected NAME.MEMBER");
        }
        return .{
            .raw = raw,
            .kind = kind,
            .id = if (kind == .search) value else try std.fmt.allocPrint(arena, "{s}.{s}", .{ if (kind == .api) "module" else @tagName(kind), value }),
            .group = switch (kind) {
                .module, .language => true,
                .method, .@"enum" => dot == null,
                else => false,
            },
        };
    }

    fn invalid(err: *Writer, raw: Str, reason: Str) !?Query {
        try err.print("xsht api: invalid API query '{s}'; {s}\n", .{ raw, reason });
        return null;
    }

    fn matches(self: Query, item: Item) bool {
        if (self.kind == .search) {
            if (item.kind == .@"enum" or item.kind == .@"error") return false;
            var rest = self.id;
            while (word(&rest)) |term| if (!item.contains(term)) return false;
            return true;
        }
        if (self.kind == .method and !self.group and item.kind != .method) return false;
        return eql(item.id, self.id) or (self.group and item.id.len > self.id.len and item.id[self.id.len] == '.' and std.mem.startsWith(u8, item.id, self.id));
    }

    fn fullDetails(self: Query, entries: []const *const Entry) bool {
        return switch (self.kind) {
            .search => false,
            .module => entries.len == 1 and entries[0].item.kind == .@"module-function",
            .method => blk: {
                if (!self.group) return true;
                for (entries) |entry| if (entry.item.kind == .@"constructor-reference") break :blk true;
                break :blk false;
            },
            else => true,
        };
    }

    fn render(self: Query, out: *Writer, format: Format, details: ?Details, entries: []const *const Entry) !void {
        const status: Str = switch (entries.len) { 0 => "missing", 1 => "exact", else => "matches" };
        if (format == .jsonl) {
            try out.writeAll("{\"schema_version\":1,\"query\":");
            try writeQueryString(out, self.raw);
            try out.print(",\"status\":\"{s}\",\"matches\":[", .{status});
            for (entries, 0..) |entry, i| {
                if (i != 0) try out.writeByte(',');
                try out.writeAll(entry.json);
            }
            try out.writeAll("]}\n");
        } else {
            const full = if (details) |level| level == .full else self.fullDetails(entries);
            try out.print("query: {s}\nstatus: {s}\n", .{ self.raw, status });
            for (entries) |entry| try entry.item.render(out, full);
        }
    }
};

fn writeQueryString(out: *Writer, raw: Str) !void {
    try out.writeByte('"');
    var iter = std.unicode.Utf8View.initUnchecked(raw).iterator();
    var start: usize = 0;
    while (true) {
        const pos = iter.i;
        const cp = iter.nextCodepoint() orelse break;
        if (cp == '\t' or cp == '\n' or cp == '\r' or !@import("text").unicode.isControl(cp)) continue;
        try std.json.Stringify.encodeJsonStringChars(raw[start..pos], .{}, out);
        try out.print("\\u{x:0>4}", .{cp});
        start = iter.i;
    }
    try std.json.Stringify.encodeJsonStringChars(raw[start..], .{}, out);
    try out.writeByte('"');
}

fn readQueries(arena: Allocator, io: std.Io, path: ?Str, queries: *Strings) !void {
    const file = if (path) |name| try std.Io.Dir.cwd().openFile(io, name, .{}) else std.Io.File.stdin();
    defer if (path != null) file.close(io);
    var buffer: [4096]u8 = undefined;
    var reader = file.readerStreaming(io, &buffer);
    const bytes = reader.interface.allocRemaining(arena, .unlimited) catch |failure| switch (failure) {
        error.ReadFailed => return reader.err.?,
        else => return failure,
    };
    if (!std.unicode.utf8ValidateSlice(bytes)) return error.InvalidUtf8;
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    while (lines.next()) |line| {
        const query = trim(line);
        if (query.len != 0) try queries.append(arena, query);
    }
}

fn usage(err: *Writer, message: Str) !u8 {
    try err.print("xsht: {s}\n", .{message});
    return 2;
}

pub fn run(arena: Allocator, io: std.Io, out: *Writer, err: *Writer, args: []const [:0]const u8) !u8 {
    var queries: Strings = .empty;
    var paths: Strings = .empty;
    var summaries: usize = 0;
    var strict = false;
    var stdin = false;
    var format_name: Str = "text";
    var details_name: ?Str = null;
    for (args, 2..) |arg, i| {
        if (!std.unicode.utf8ValidateSlice(arg)) {
            try err.print("xsht: argument {d} is not valid UTF-8\n", .{i});
            return 2;
        }
    }
    var index: usize = 0;
    while (index < args.len) : (index += 1) {
        const arg = args[index];
        if (eql(arg, "-h") or eql(arg, "--help")) {
            try out.writeAll(@import("xsht_reference.zig").help("api").?);
            return 0;
        } else if (eql(arg, "summary")) {
            summaries += 1;
        } else if (eql(arg, "--strict")) {
            strict = true;
        } else if (eql(arg, "--stdin")) {
            stdin = true;
        } else if (std.mem.startsWith(u8, arg, "-")) {
            const name = arg[0 .. std.mem.indexOfScalar(u8, arg, '=') orelse arg.len];
            const label: Str = if (eql(name, "--format")) "FORMAT" else if (eql(name, "--details")) "LEVEL" else if (eql(name, "--query-file")) "PATH" else {
                try err.print("xsht: unknown `xsht api` option '{s}'\n", .{arg});
                return 2;
            };
            const value = if (name.len < arg.len) arg[name.len + 1 ..] else blk: {
                index += 1;
                if (index == args.len) {
                    try err.print("xsht: `xsht api {s}` requires {s}\n", .{ name, label });
                    return 2;
                }
                break :blk args[index];
            };
            if (eql(name, "--format")) format_name = value else if (eql(name, "--details")) details_name = value else try paths.append(arena, value);
        } else try queries.append(arena, arg);
    }
    if (summaries > 1) return usage(err, "`xsht api` accepts `summary` at most once");
    const format = std.meta.stringToEnum(Format, format_name) orelse return usage(err, "`xsht api --format` must be text or jsonl");
    const details = if (details_name) |name| std.meta.stringToEnum(Details, name) orelse return usage(err, "`xsht api --details` must be basic or full") else null;
    for (paths.items) |path| if (path.len == 0) return usage(err, "`xsht api --query-file` requires PATH");
    if (summaries == 1) {
        if (queries.items.len != 0 or paths.items.len != 0 or stdin)
            return usage(err, "`xsht api summary` cannot be combined with selectors or query inputs");
        if (strict or details != null) {
            try err.writeAll("xsht api: `xsht api summary` accepts only the optional --format text|jsonl\n");
            return 2;
        }
        try out.writeAll(if (format == .text) @embedFile("xsht_reference/api-summary.txt") else @embedFile("xsht_reference/api-summary.json"));
        return 0;
    }

    const positional = queries.items.len;
    for (0..paths.items.len + @as(usize, @intFromBool(stdin))) |i| {
        const path = if (i < paths.items.len) paths.items[i] else null;
        readQueries(arena, io, path, &queries) catch |failure| {
            if (failure == error.OutOfMemory or failure == error.Canceled) return failure;
            if (path) |name| try err.print("xsht api: failed to read API query file '{s}': ", .{name}) else try err.writeAll("xsht api: failed to read API queries from stdin: ");
            const reason = if (failure == error.InvalidUtf8) "stream did not contain valid UTF-8" else @import("main_xsht.zig").fileErrorMessage(failure);
            try err.print("{s}\n", .{reason});
            return 1;
        };
    }
    if (queries.items.len == 0) {
        try out.writeAll(if (format == .text) @embedFile("xsht_reference/api-intro.txt") else @embedFile("xsht_reference/api-intro.json"));
        return 0;
    }
    const batch = try arena.alloc(Query, queries.items.len);
    for (queries.items, 0..) |raw, i| batch[i] = try Query.parse(arena, err, raw) orelse return if (i < positional) 2 else 1;

    var catalog: std.ArrayList(Entry) = .empty;
    var lines = std.mem.tokenizeScalar(u8, @embedFile("xsht_reference/api.jsonl"), '\n');
    while (lines.next()) |line| {
        try catalog.append(arena, .{ .item = try std.json.parseFromSliceLeaky(Item, arena, line, .{}), .json = line });
    }
    var matches: std.ArrayList(*const Entry) = .empty;
    var missing = false;
    for (batch, 0..) |query, i| {
        matches.clearRetainingCapacity();
        for (catalog.items) |*entry| if (query.matches(entry.item)) {
            try matches.append(arena, entry);
        };
        if (matches.items.len == 0) missing = true;
        if (i != 0 and format == .text) try out.writeByte('\n');
        try query.render(out, format, details, matches.items);
    }
    return @intFromBool(strict and missing);
}
