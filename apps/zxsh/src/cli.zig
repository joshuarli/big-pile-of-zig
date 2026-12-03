const std = @import("std");
const ir = @import("ir.zig");
const cli_form = @import("cli_form.zig");

pub const Value = union(enum) {
    missing,
    text: []const u8,
    list: []const Value,
    int: i64,
    duration: u64,
    boolean: bool,
};

pub const Result = union(enum) {
    values: []Value,
    status: u8,
};

pub const ModuleResult = union(enum) {
    values: []Value,
    failure: []const u8,
};

pub const Routing = union(enum) {
    selected: struct { index: u32, values: []Value },
    status: u8,
};

fn pathWordEqual(declared: []const u8, actual: []const u8) bool {
    if (declared.len != actual.len) return false;
    for (declared, actual) |left, right| if ((if (left == '_') @as(u8, '-') else left) != right) return false;
    return true;
}

fn pathPrefix(path: []const []const u8, words: []const []const u8) bool {
    if (path.len < words.len) return false;
    for (path[0..words.len], words) |declared, actual| if (!pathWordEqual(declared, actual)) return false;
    return true;
}

fn commandName(arena: std.mem.Allocator, path: []const u8, words: []const []const u8) ![]const u8 {
    const base = std.fs.path.basename(path);
    const stem = if (std.mem.endsWith(u8, base, ".xsh")) base[0 .. base.len - 4] else base;
    var name: std.Io.Writer.Allocating = .init(arena);
    try name.writer.writeAll(stem);
    for (words) |word| try name.writer.print(" {s}", .{word});
    return name.written();
}

fn groupUsage(arena: std.mem.Allocator, entries: []const ir.CliEntry, path: []const u8, words: []const []const u8, name: ?[]const u8, description: []const u8) ![]const u8 {
    var output: std.Io.Writer.Allocating = .init(arena);
    const w = &output.writer;
    const label = name orelse try commandName(arena, path, words);
    if (words.len == 0 and description.len != 0) try w.print("{s}\n\n", .{description});
    try w.print("usage: {s} COMMAND [ARGS]...\n\ncommands:\n", .{label});
    var width: usize = 0;
    for (entries) |entry| {
        if (entry.path.len <= words.len or !pathPrefix(entry.path, words)) continue;
        var length: usize = entry.path.len - words.len - 1;
        for (entry.path[words.len..]) |word| length += word.len;
        width = @max(width, length);
    }
    for (entries) |entry| {
        if (entry.path.len <= words.len or !pathPrefix(entry.path, words)) continue;
        try w.writeAll("  ");
        var length: usize = 0;
        for (entry.path[words.len..], 0..) |word, i| {
            if (i != 0) { try w.writeByte(' '); length += 1; }
            for (word) |c| try w.writeByte(if (c == '_') '-' else c);
            length += word.len;
        }
        const summary = entry.description[0..(std.mem.indexOfScalar(u8, entry.description, '\n') orelse entry.description.len)];
        if (summary.len != 0) {
            for (0..width - length + 2) |_| try w.writeByte(' ');
            try w.writeAll(summary);
        }
        try w.writeByte('\n');
    }
    try w.print("\nRun `{s} COMMAND --help` for the arguments of a command.\n", .{label});
    return output.written();
}

pub fn route(arena: std.mem.Allocator, params: []const ir.CliParam, entries: []const ir.CliEntry, description: []const u8, path: []const u8, args: []const []const u8, out: *std.Io.Writer, err: *std.Io.Writer) !Routing {
    var words: std.ArrayList([]const u8) = .empty;
    var at: usize = if (args.len != 0 and std.mem.eql(u8, args[0], "--")) 1 else 0;
    while (true) {
        var exact: ?u32 = null;
        var children = false;
        for (entries, 0..) |entry, i| {
            if (!pathPrefix(entry.path, words.items)) continue;
            if (entry.path.len == words.items.len) exact = @intCast(i) else children = true;
        }
        if (!children and exact != null) {
            const entry = entries[exact.?];
            const label = entry.name orelse try commandName(arena, path, words.items);
            const result = try parse(arena, params[entry.params.start..entry.params.end()], entry.description, label, entry.help, path, args[at..], out, err);
            return switch (result) {
                .status => |status| .{ .status = status },
                .values => |values| .{ .selected = .{ .index = exact.?, .values = values } },
            };
        }
        const help = at < args.len and (std.mem.eql(u8, args[at], "--help") or std.mem.eql(u8, args[at], "-h"));
        const help_word = at < args.len and std.mem.eql(u8, args[at], "help");
        if ((help or help_word) and exact != null and entries[exact.?].help != null) {
            try out.print("{s}\n", .{entries[exact.?].help.?});
            try out.flush();
            return .{ .status = 0 };
        }
        if (help and (exact == null or entries[exact.?].help == null)) {
            const text = try groupUsage(arena, entries, path, words.items, if (exact) |i| entries[i].name else null, description);
            try out.writeAll(text);
            try out.flush();
            return .{ .status = 0 };
        }
        if (at < args.len and !help) {
            const found = for (entries) |entry| {
                if (entry.path.len > words.items.len and pathPrefix(entry.path, words.items) and pathWordEqual(entry.path[words.items.len], args[at])) break true;
            } else false;
            if (found) {
                try words.append(arena, args[at]);
                at += 1;
                continue;
            }
        }
        if (exact) |i| {
            const entry = entries[i];
            if (entry.params.len == 0 and at < args.len) {
                const text = try groupUsage(arena, entries, path, words.items, entry.name, description);
                try err.print("unknown subcommand `{s}`\n\n{s}", .{ args[at], text });
                try err.flush();
                return .{ .status = 2 };
            }
            const values = try arena.alloc(Value, entry.params.len);
            if (values.len != 0) {
                const raw = args[at..];
                const items = try arena.alloc(Value, raw.len);
                for (raw, items) |word, *value| value.* = .{ .text = word };
                values[0] = .{ .list = items };
            }
            return .{ .selected = .{ .index = i, .values = values } };
        }
        const message = if (at == args.len) "missing subcommand" else try std.fmt.allocPrint(arena, "unknown subcommand `{s}`", .{args[at]});
        const text = try groupUsage(arena, entries, path, words.items, null, description);
        try err.print("{s}\n\n{s}", .{message, text});
        try err.flush();
        return .{ .status = 2 };
    }
}

fn upper(w: *std.Io.Writer, name: []const u8) !void {
    for (name) |c| try w.writeByte(std.ascii.toUpper(if (c == '_') '-' else c));
}

fn option(w: *std.Io.Writer, name: []const u8) !void {
    try w.writeAll("--");
    for (name) |c| try w.writeByte(if (c == '_') '-' else c);
}

fn isOption(param: ir.CliParam) bool {
    return switch (param.form) {
        .implicit => param.default_text != null,
        .positional => false,
        .option => true,
    };
}

fn metavar(w: *std.Io.Writer, param: ir.CliParam) !void {
    if (param.form.text()) |form| {
        try w.writeAll(if (param.rest and std.mem.startsWith(u8, form, "...")) form[3..] else form);
    } else try upper(w, param.name);
}

fn typeName(param: ir.CliParam) []const u8 {
    if (param.item) |item| return switch (item) { .str => "List[Str]", .path => "List[Path]", .int => "List[Int]", .uint => "List[UInt]", .bool => "List[Bool]", else => unreachable };
    return switch (param.ty) {
        .str => "Str",
        .path => "Path",
        .int => "Int",
        .uint => "UInt",
        .duration => "Duration",
        .bool => "Bool",
        else => unreachable,
    };
}

fn parseInteger(value: []const u8) error{ InvalidCharacter, Overflow }!i64 {
    if (std.mem.indexOfScalar(u8, value, '_') != null) return error.InvalidCharacter;
    return std.fmt.parseInt(i64, value, 10);
}

fn parseDuration(value: []const u8) ?u64 {
    const number, const multiplier: u64 = if (std.mem.endsWith(u8, value, "ms")) .{ value[0 .. value.len - 2], 1 } else if (std.mem.endsWith(u8, value, "s")) .{ value[0 .. value.len - 1], 1000 } else if (std.mem.endsWith(u8, value, "m")) .{ value[0 .. value.len - 1], 60000 } else if (std.mem.endsWith(u8, value, "h")) .{ value[0 .. value.len - 1], 3600000 } else return null;
    if (std.mem.indexOfScalar(u8, number, '_') != null or number.len == 0 or number[0] == '-') return null;
    const amount = std.fmt.parseInt(u64, number, 10) catch return null;
    return std.math.mul(u64, amount, multiplier) catch null;
}

fn parseNumber(value: []const u8, ty: ir.Type) error{ InvalidCharacter, Overflow }!i64 {
    const number = try parseInteger(value);
    if (ty == .uint and number < 0) return error.InvalidCharacter;
    return number;
}

fn minimumMessage(arena: std.mem.Allocator, param: ir.CliParam) ![]const u8 {
    const label = try cli_form.label(arena, param.form.text(), param.name, param.default_text != null);
    return std.fmt.allocPrint(arena, "option {s} expects value >= {d}", .{ label, param.minimum.? });
}

pub fn reportMinimum(arena: std.mem.Allocator, param: ir.CliParam, entry: ir.CliEntry, params: []const ir.CliParam, path: []const u8, err: *std.Io.Writer) !void {
    const words = try arena.alloc([]const u8, entry.path.len);
    for (entry.path, words) |word, *out| {
        const normalized = try arena.dupe(u8, word);
        for (normalized) |*c| if (c.* == '_') { c.* = '-'; };
        out.* = normalized;
    }
    const name = entry.name orelse try commandName(arena, path, words);
    _ = try errorResult(err, try minimumMessage(arena, param), try usage(arena, params, entry.description, name, path));
}

fn parseBoolean(value: []const u8) ?bool {
    for ([_][]const u8{ "true", "yes", "on", "1" }) |word| if (std.mem.eql(u8, value, word)) return true;
    for ([_][]const u8{ "false", "no", "off", "0" }) |word| if (std.mem.eql(u8, value, word)) return false;
    return null;
}

fn usage(arena: std.mem.Allocator, params: []const ir.CliParam, description: []const u8, name: ?[]const u8, path: []const u8) ![]const u8 {
    var buf: std.Io.Writer.Allocating = .init(arena);
    const w = &buf.writer;
    if (description.len != 0) try w.print("{s}\n\n", .{description});
    const basename = std.fs.path.basename(path);
    const stem = if (std.mem.endsWith(u8, basename, ".xsh")) basename[0 .. basename.len - 4] else basename;
    try w.print("usage: {s}", .{name orelse stem});
    for (params) |param| if (!isOption(param)) {
    try w.writeAll(if (param.rest) " [..." else if (param.default_text != null or param.api_optional) " [" else " ");
        try metavar(w, param);
        if (param.rest or param.default_text != null or param.api_optional) try w.writeByte(']');
    };
    try w.writeAll(" [OPTIONS]");
    for (params) |param| if (!isOption(param) and param.form.text() == null) {
        try w.writeAll("\n\narguments:");
        break;
    };
    for (params) |param| if (!isOption(param) and param.form.text() == null) {
        try w.writeAll("\n  ");
        try metavar(w, param);
        if (param.form.text() == null) try w.print("  {s}", .{typeName(param)});
    };
    try w.writeAll("\n\noptions:");
    const sorted = try arena.dupe(ir.CliParam, params);
    std.mem.sort(ir.CliParam, sorted, {}, struct {
        fn less(_: void, a: ir.CliParam, b: ir.CliParam) bool {
            return std.mem.lessThan(u8, a.name, b.name);
        }
    }.less);
    for (sorted) |param| if (isOption(param)) {
        try w.writeAll("\n  ");
        if (param.form.text()) |form| {
            var words = std.mem.tokenizeAny(u8, form, " \t\r\n");
            var first = true;
            while (words.next()) |word| {
                if (!first) try w.writeAll(if (word[0] == '-') ", " else " ");
                try w.writeAll(word);
                first = false;
            }
        } else {
            try option(w, param.name);
            if (param.ty != .bool) {
                try w.writeByte(' ');
                try upper(w, param.name);
            }
            try w.print("  {s}, default: {s}", .{ typeName(param), param.default_text.? });
        }
    };
    try w.writeAll("\n  -h, --help  show this help\n");
    return buf.written();
}

fn errorResult(w: *std.Io.Writer, message: []const u8, help: []const u8) !Result {
    try w.print("{s}\n\n{s}", .{ message, help });
    try w.flush();
    return .{ .status = 2 };
}

pub fn parse(arena: std.mem.Allocator, params: []const ir.CliParam, description: []const u8, name: ?[]const u8, explicit_help: ?[]const u8, path: []const u8, args: []const []const u8, out: *std.Io.Writer, err: *std.Io.Writer) !Result {
    const help = try usage(arena, params, description, name, path);
    if (explicit_help) |text| if (args.len == 1 and (std.mem.eql(u8, args[0], "help") or std.mem.eql(u8, args[0], "--help") or std.mem.eql(u8, args[0], "-h"))) {
        try out.print("{s}\n", .{text});
        try out.flush();
        return .{ .status = 0 };
    };
    for (args) |arg| {
        if (std.mem.eql(u8, arg, "--")) break;
        var requested = std.mem.eql(u8, arg, "--help");
        if (arg.len > 1 and arg[0] == '-' and arg[1] != '-' and !std.ascii.isDigit(arg[1])) {
            for (arg[1..]) |c| {
                if (c == 'h') {
                    requested = true;
                    break;
                }
                const word = [2]u8{ '-', c };
                const param = for (params) |p| {
                    if (cli_form.aliases(p.form.text(), p.name, p.default_text != null, &word)) break p;
                } else break;
                if (param.ty != .bool and param.item != .bool) break;
            }
        }
        if (requested) {
            try out.writeAll(help);
            try out.flush();
            return .{ .status = 0 };
        }
    }
    const values = try arena.alloc(Value, params.len);
    @memset(values, .missing);
    const lists = try arena.alloc(std.ArrayList(Value), params.len);
    @memset(lists, .empty);
    var position: usize = 0;
    var i: usize = 0;
    var end_options = false;
    var short_at: usize = 0;
    while (i < args.len) {
        const arg = args[i];
        if (!end_options and std.mem.eql(u8, arg, "--")) {
            end_options = true;
            i += 1;
            continue;
        }
        if (!end_options and std.mem.startsWith(u8, arg, "-") and arg.len > 1 and !std.ascii.isDigit(arg[1])) {
            const short = arg[1] != '-';
            if (short and short_at == 0) short_at = 1;
            const eq = if (short) null else std.mem.indexOfScalar(u8, arg, '=');
            const short_flag = [2]u8{ '-', if (short) arg[short_at] else 0 };
            const flag = if (short) &short_flag else if (eq) |at| arg[0..at] else arg;
            const index = search: for (params, 0..) |param, k| {
                if (!isOption(param)) continue;
                if (param.form.text()) |form| {
                    var words = std.mem.tokenizeAny(u8, form, " \t\r\n");
                    while (words.next()) |word| {
                        if (word[0] != '-') break;
                        if (std.mem.eql(u8, flag, word)) break :search k;
                    }
                    continue;
                }
                var expected: std.Io.Writer.Allocating = .init(arena);
                try option(&expected.writer, param.name);
                if (std.mem.eql(u8, flag, expected.written())) break :search k;
            } else return errorResult(err, try std.fmt.allocPrint(arena, "unknown argument at argv[{d}]: {s}", .{ i, flag }), help);
            if (values[index] != .missing and params[index].item == null) return errorResult(err, try std.fmt.allocPrint(arena, "duplicate argument at argv[{d}]: {s}", .{ i, flag }), help);
            const param = params[index];
            const boolean = param.ty == .bool or param.item == .bool;
            const value = if (eq) |at| arg[at + 1 ..] else if (short and boolean) "true" else if (short and short_at + 1 < arg.len) arg[short_at + 1 ..] else if (boolean) "true" else blk: {
                if (i + 1 >= args.len or std.mem.startsWith(u8, args[i + 1], "--")) return errorResult(err, try std.fmt.allocPrint(arena, "missing value for {s} at argv[{d}]", .{ flag, i }), help);
                i += 1;
                break :blk args[i];
            };
            var label: std.Io.Writer.Allocating = .init(arena);
            try label.writer.print("--{s}", .{param.name});
            if (param.item != null) {
                const item: Value = switch (param.item.?) {
                    .str, .path => .{ .text = value },
                    .int, .uint => |ty| .{ .int = parseNumber(value, ty) catch return errorResult(err, try std.fmt.allocPrint(arena, "option {s} expects {s} at argv[{d}], got `{s}`", .{ label.written(), if (ty == .uint) "UInt" else "Int", i, value }), help) },
                    .bool => .{ .boolean = parseBoolean(value) orelse return errorResult(err, try std.fmt.allocPrint(arena, "option {s} expects Bool at argv[{d}], got `{s}`", .{ label.written(), i, value }), help) },
                    else => unreachable,
                };
                if (param.minimum) |min| if (item == .int and item.int < min) return errorResult(err, try minimumMessage(arena, param), help);
                try lists[index].append(arena, item);
                values[index] = .{ .list = lists[index].items };
                if (short and boolean and short_at + 1 < arg.len) {
                    short_at += 1;
                } else {
                    short_at = 0;
                    i += 1;
                }
                continue;
            }
            values[index] = switch (param.ty) {
                .str, .path => .{ .text = value },
                .int, .uint => |ty| .{ .int = parseNumber(value, ty) catch return errorResult(err, try std.fmt.allocPrint(arena, "option {s} expects {s} at argv[{d}], got `{s}`", .{ label.written(), if (ty == .uint) "UInt" else "Int", i, value }), help) },
                .duration => .{ .duration = parseDuration(value) orelse return errorResult(err, try std.fmt.allocPrint(arena, "option {s} expects Duration at argv[{d}], got `{s}`", .{ label.written(), i, value }), help) },
                .bool => .{ .boolean = parseBoolean(value) orelse return errorResult(err, try std.fmt.allocPrint(arena, "option {s} expects Bool at argv[{d}], got `{s}`", .{ label.written(), i, value }), help) },
                else => unreachable,
            };
            if (param.minimum) |min| if (values[index] == .int and values[index].int < min) return errorResult(err, try minimumMessage(arena, param), help);
            if (short and boolean and short_at + 1 < arg.len) {
                short_at += 1;
                continue;
            }
            short_at = 0;
        } else {
            while (position < params.len and isOption(params[position])) : (position += 1) {}
            if (position == params.len) return errorResult(err, try std.fmt.allocPrint(arena, "unexpected positional argument at argv[{d}]: {s}", .{ i, arg }), help);
            const param = params[position];
            if (param.rest) {
                try lists[position].append(arena, .{ .text = arg });
                values[position] = .{ .list = lists[position].items };
                i += 1;
                continue;
            }
            var label: std.Io.Writer.Allocating = .init(arena);
            try label.writer.print("--{s}", .{param.name});
            values[position] = switch (param.ty) {
                .str, .path => .{ .text = arg },
                .int, .uint => |ty| .{ .int = parseNumber(arg, ty) catch return errorResult(err, try std.fmt.allocPrint(arena, "option {s} expects {s} at argv[{d}], got `{s}`", .{ label.written(), if (ty == .uint) "UInt" else "Int", i, arg }), help) },
                .duration => .{ .duration = parseDuration(arg) orelse return errorResult(err, try std.fmt.allocPrint(arena, "option {s} expects Duration at argv[{d}], got `{s}`", .{ label.written(), i, arg }), help) },
                .bool => .{ .boolean = parseBoolean(arg) orelse return errorResult(err, try std.fmt.allocPrint(arena, "option {s} expects Bool at argv[{d}], got `{s}`", .{ label.written(), i, arg }), help) },
                else => unreachable,
            };
            if (param.minimum) |min| if (values[position] == .int and values[position].int < min) return errorResult(err, try minimumMessage(arena, param), help);
            position += 1;
        }
        i += 1;
    }
    for (params, values) |param, *value| {
        if (param.rest and value.* == .missing) value.* = .{ .list = &.{} };
        if (param.default_text == null and !param.api_optional and value.* == .missing) {
            var label = param.name;
            if (param.form.text()) |form| {
                var words = std.mem.tokenizeAny(u8, form, " \t\r\n");
                label = words.next() orelse form;
                if (isOption(param)) while (words.next()) |word| {
                    if (std.mem.startsWith(u8, word, "--")) {
                        label = word;
                        break;
                    }
                };
            }
            return errorResult(err, try std.fmt.allocPrint(arena, "missing required argument {s}", .{label}), help);
        }
    }
    return .{ .values = values };
}

/// Parses a library `cli.parse` call without writing diagnostics to the host.
/// Unlike an entry CLI, descriptor defaults are values in the returned record.
pub fn parseModule(arena: std.mem.Allocator, params: []const ir.CliParam, path: []const u8, args: []const []const u8) !ModuleResult {
    var output: std.Io.Writer.Allocating = .init(arena);
    var errors: std.Io.Writer.Allocating = .init(arena);
    const result = try parse(arena, params, "", null, null, path, args, &output.writer, &errors.writer);
    switch (result) {
        .status => |status| {
            const message = if (errors.written().len != 0) errors.written() else if (output.written().len != 0) output.written() else try std.fmt.allocPrint(arena, "cli.parse failed with status {d}", .{status});
            return .{ .failure = message };
        },
        .values => |values| {
            for (params, values) |param, *value| {
                if (value.* != .missing) continue;
                if (param.default_text) |text| {
                    value.* = switch (param.ty) {
                        .str, .path => .{ .text = text },
                        .int, .uint => .{ .int = parseNumber(text, param.ty) catch return .{ .failure = try std.fmt.allocPrint(arena, "invalid default for {s}", .{param.name}) } },
                        .duration => .{ .duration = parseDuration(text) orelse return .{ .failure = try std.fmt.allocPrint(arena, "invalid default for {s}", .{param.name}) } },
                        .bool => .{ .boolean = parseBoolean(text) orelse return .{ .failure = try std.fmt.allocPrint(arena, "invalid default for {s}", .{param.name}) } },
                        else => unreachable,
                    };
                } else if (param.ty == .bool) {
                    value.* = .{ .boolean = false };
                }
            }
            return .{ .values = values };
        },
    }
}
