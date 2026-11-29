const std = @import("std");
const ir = @import("ir.zig");

pub const Value = union(enum) {
    missing,
    text: []const u8,
    list: []const Value,
    int: i64,
    boolean: bool,
};

pub const Result = union(enum) {
    values: []Value,
    status: u8,
};

fn upper(w: *std.Io.Writer, name: []const u8) !void {
    for (name) |c| try w.writeByte(std.ascii.toUpper(if (c == '_') '-' else c));
}

fn option(w: *std.Io.Writer, name: []const u8) !void {
    try w.writeAll("--");
    for (name) |c| try w.writeByte(if (c == '_') '-' else c);
}

fn typeName(param: ir.CliParam) []const u8 {
    if (param.item) |item| return switch (item) { .str => "List[Str]", .path => "List[Path]", .int => "List[Int]", .bool => "List[Bool]", else => unreachable };
    return switch (param.ty) {
        .str => "Str",
        .path => "Path",
        .int => "Int",
        .bool => "Bool",
        else => unreachable,
    };
}

fn parseInteger(value: []const u8) error{ InvalidCharacter, Overflow }!i64 {
    if (std.mem.indexOfScalar(u8, value, '_') != null) return error.InvalidCharacter;
    return std.fmt.parseInt(i64, value, 10);
}

fn parseBoolean(value: []const u8) ?bool {
    for ([_][]const u8{ "true", "yes", "on", "1" }) |word| if (std.mem.eql(u8, value, word)) return true;
    for ([_][]const u8{ "false", "no", "off", "0" }) |word| if (std.mem.eql(u8, value, word)) return false;
    return null;
}

fn usage(arena: std.mem.Allocator, params: []const ir.CliParam, description: []const u8, path: []const u8) ![]const u8 {
    var buf: std.Io.Writer.Allocating = .init(arena);
    const w = &buf.writer;
    if (description.len != 0) try w.print("{s}\n\n", .{description});
    const basename = std.fs.path.basename(path);
    const stem = if (std.mem.endsWith(u8, basename, ".xsh")) basename[0 .. basename.len - 4] else basename;
    try w.print("usage: {s}", .{stem});
    for (params) |param| if (param.default_text == null) {
        try w.writeAll(if (param.rest) " [..." else " ");
        try upper(w, param.name);
        if (param.rest) try w.writeByte(']');
    };
    try w.writeAll(" [OPTIONS]");
    for (params) |param| if (param.default_text == null) {
        try w.writeAll("\n\narguments:");
        break;
    };
    for (params) |param| if (param.default_text == null) {
        try w.writeAll("\n  ");
        try upper(w, param.name);
        try w.print("  {s}", .{typeName(param)});
    };
    try w.writeAll("\n\noptions:");
    const sorted = try arena.dupe(ir.CliParam, params);
    std.mem.sort(ir.CliParam, sorted, {}, struct {
        fn less(_: void, a: ir.CliParam, b: ir.CliParam) bool {
            return std.mem.lessThan(u8, a.name, b.name);
        }
    }.less);
    for (sorted) |param| if (param.default_text) |default| {
        try w.writeAll("\n  ");
        try option(w, param.name);
        if (param.ty != .bool) {
            try w.writeByte(' ');
            try upper(w, param.name);
        }
        try w.print("  {s}, default: {s}", .{ typeName(param), default });
    };
    try w.writeAll("\n  -h, --help  show this help\n");
    return buf.written();
}

fn errorResult(w: *std.Io.Writer, message: []const u8, help: []const u8) !Result {
    try w.print("{s}\n\n{s}", .{ message, help });
    try w.flush();
    return .{ .status = 2 };
}

pub fn parse(arena: std.mem.Allocator, params: []const ir.CliParam, description: []const u8, path: []const u8, args: []const []const u8, out: *std.Io.Writer, err: *std.Io.Writer) !Result {
    const help = try usage(arena, params, description, path);
    for (args) |arg| {
        if (std.mem.eql(u8, arg, "--")) break;
        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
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
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (!end_options and std.mem.eql(u8, arg, "--")) {
            end_options = true;
            continue;
        }
        if (!end_options and std.mem.startsWith(u8, arg, "-") and arg.len > 1 and !std.ascii.isDigit(arg[1])) {
            const eq = std.mem.indexOfScalar(u8, arg, '=');
            const flag = if (eq) |at| arg[0..at] else arg;
            const index = for (params, 0..) |param, k| {
                if (param.default_text == null) continue;
                var expected: std.Io.Writer.Allocating = .init(arena);
                try option(&expected.writer, param.name);
                if (std.mem.eql(u8, flag, expected.written())) break k;
            } else return errorResult(err, try std.fmt.allocPrint(arena, "unknown argument at argv[{d}]: {s}", .{ i, arg }), help);
            if (values[index] != .missing and params[index].item == null) return errorResult(err, try std.fmt.allocPrint(arena, "duplicate argument at argv[{d}]: {s}", .{ i, flag }), help);
            const param = params[index];
            const value = if (eq) |at| arg[at + 1 ..] else if (param.ty == .bool) "true" else blk: {
                if (i + 1 >= args.len or (args[i + 1].len > 1 and args[i + 1][0] == '-' and !std.ascii.isDigit(args[i + 1][1]))) return errorResult(err, try std.fmt.allocPrint(arena, "missing value for {s} at argv[{d}]", .{ flag, i }), help);
                i += 1;
                break :blk args[i];
            };
            if (param.item != null) {
                const item: Value = switch (param.item.?) {
                    .str, .path => .{ .text = value },
                    .int => .{ .int = parseInteger(value) catch return errorResult(err, try std.fmt.allocPrint(arena, "option {s} expects Int at argv[{d}], got `{s}`", .{ flag, i, value }), help) },
                    .bool => .{ .boolean = parseBoolean(value) orelse return errorResult(err, try std.fmt.allocPrint(arena, "option {s} expects Bool at argv[{d}], got `{s}`", .{ flag, i, value }), help) },
                    else => unreachable,
                };
                try lists[index].append(arena, item);
                values[index] = .{ .list = lists[index].items };
                continue;
            }
            values[index] = switch (param.ty) {
                .str, .path => .{ .text = value },
                .int => .{ .int = parseInteger(value) catch return errorResult(err, try std.fmt.allocPrint(arena, "option {s} expects Int at argv[{d}], got `{s}`", .{ flag, i, value }), help) },
                .bool => .{ .boolean = parseBoolean(value) orelse return errorResult(err, try std.fmt.allocPrint(arena, "option {s} expects Bool at argv[{d}], got `{s}`", .{ flag, i, value }), help) },
                else => unreachable,
            };
        } else {
            while (position < params.len and params[position].default_text != null) : (position += 1) {}
            if (position == params.len) return errorResult(err, try std.fmt.allocPrint(arena, "unexpected positional argument at argv[{d}]: {s}", .{ i, arg }), help);
            const param = params[position];
            if (param.rest) {
                try lists[position].append(arena, .{ .text = arg });
                values[position] = .{ .list = lists[position].items };
                continue;
            }
            var label: std.Io.Writer.Allocating = .init(arena);
            try option(&label.writer, param.name);
            values[position] = switch (param.ty) {
                .str, .path => .{ .text = arg },
                .int => .{ .int = parseInteger(arg) catch return errorResult(err, try std.fmt.allocPrint(arena, "option {s} expects Int at argv[{d}], got `{s}`", .{ label.written(), i, arg }), help) },
                .bool => .{ .boolean = parseBoolean(arg) orelse return errorResult(err, try std.fmt.allocPrint(arena, "option {s} expects Bool at argv[{d}], got `{s}`", .{ label.written(), i, arg }), help) },
                else => unreachable,
            };
            position += 1;
        }
    }
    for (params, values) |param, *value| {
        if (param.rest and value.* == .missing) value.* = .{ .list = &.{} };
        if (param.default_text == null and value.* == .missing) return errorResult(err, try std.fmt.allocPrint(arena, "missing required argument {s}", .{param.name}), help);
    }
    return .{ .values = values };
}
