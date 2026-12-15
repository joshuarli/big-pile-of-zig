const std = @import("std");
const ast = @import("ast.zig");
const types = @import("types.zig");

pub const fixture = @embedFile("type_corpus_fixture.json");

pub const Summary = struct {
    total: usize = 0,
    matches: usize = 0,
    mismatches: usize = 0,
    skips: usize = 0,
};

pub const Invalid = struct {
    line: usize,
    detail: []const u8,
};

pub const Outcome = union(enum) {
    summary: Summary,
    invalid: Invalid,
};

pub fn exitStatus(summary: Summary) u8 {
    return if (summary.mismatches == 0) 0 else 1;
}

pub fn evaluateText(gpa: std.mem.Allocator, text: []const u8, out: *std.Io.Writer) !Outcome {
    var lines = std.mem.splitScalar(u8, text, '\n');
    const header = lines.next() orelse return .{ .invalid = .{ .line = 1, .detail = "missing corpus header" } };
    if (std.mem.indexOf(u8, header, "\"pairs\":[") == null) return .{ .invalid = .{ .line = 1, .detail = "missing pairs header" } };

    var summary: Summary = .{};
    var skip_counts = std.StringHashMap(u64).init(gpa);
    defer skip_counts.deinit();
    var row_arena: std.heap.ArenaAllocator = .init(gpa);
    defer row_arena.deinit();

    var line_number: usize = 1;
    while (lines.next()) |raw_line| {
        line_number += 1;
        const row_text = pairLine(raw_line) orelse continue;
        summary.total += 1;
        _ = row_arena.reset(.retain_capacity);
        const arena = row_arena.allocator();
        const parsed = std.json.parseFromSliceLeaky(std.json.Value, arena, row_text, .{}) catch return .{ .invalid = .{ .line = line_number, .detail = "invalid pair JSON" } };
        if (parsed != .array or parsed.array.items.len != 3 or parsed.array.items[2] != .bool) return .{ .invalid = .{ .line = line_number, .detail = "invalid pair row" } };
        const items = parsed.array.items;
        const upstream = items[2].bool;

        var table = try types.Table.init(arena);
        var builder: Builder = .{ .arena = arena, .table = &table };
        const actual = builder.buildType(items[0], 0) catch |failure| switch (failure) {
            error.InvalidType => return .{ .invalid = .{ .line = line_number, .detail = "invalid actual type" } },
            error.OutOfMemory => return error.OutOfMemory,
        } orelse {
            summary.skips += 1;
            try countSkip(&skip_counts, builder.unsupported.?);
            continue;
        };
        const expected = builder.buildType(items[1], 0) catch |failure| switch (failure) {
            error.InvalidType => return .{ .invalid = .{ .line = line_number, .detail = "invalid expected type" } },
            error.OutOfMemory => return error.OutOfMemory,
        } orelse {
            summary.skips += 1;
            try countSkip(&skip_counts, builder.unsupported.?);
            continue;
        };
        if (table.view().malformed()) |problem| {
            summary.skips += 1;
            try countSkip(&skip_counts, problem);
            continue;
        }

        const zxsh = table.assignable(actual, expected);
        if (zxsh == upstream) {
            summary.matches += 1;
        } else {
            summary.mismatches += 1;
            try out.print("mismatch line {d}: upstream={} zxsh={} row={s}\n", .{ line_number, upstream, zxsh, row_text });
        }
    }

    try out.print("summary: total={d} match={d} mismatch={d} skip={d}\n", .{ summary.total, summary.matches, summary.mismatches, summary.skips });
    if (summary.skips != 0) {
        var iterator = skip_counts.iterator();
        while (iterator.next()) |entry| {
            try out.print("skip reason: {s}: {d}\n", .{ entry.key_ptr.*, entry.value_ptr.* });
        }
    }
    return .{ .summary = summary };
}

fn pairLine(raw_line: []const u8) ?[]const u8 {
    const line = std.mem.trim(u8, raw_line, " \t\r");
    if (line.len == 0 or line[0] != '[') return null;
    return if (line[line.len - 1] == ',') line[0 .. line.len - 1] else line;
}

fn countSkip(counts: *std.StringHashMap(u64), reason: []const u8) error{OutOfMemory}!void {
    const entry = try counts.getOrPut(reason);
    if (!entry.found_existing) entry.value_ptr.* = 0;
    entry.value_ptr.* += 1;
}

const corpus_error_variants = [_]types.ErrorVariant{.{ .name = "_corpus", .fields = &.{} }};
const corpus_tag_variants = [_][]const u8{"_corpus"};

const Builder = struct {
    arena: std.mem.Allocator,
    table: *types.Table,
    unsupported: ?[]const u8 = null,

    fn buildType(self: *Builder, value: std.json.Value, depth: usize) error{ OutOfMemory, InvalidType }!?types.Type {
        if (depth > types.max_type_depth) return self.skip("type depth exceeds zxsh's table bound");
        switch (value) {
            .string => |name| return try self.primitive(name),
            .array => |array| {
                const items = array.items;
                if (items.len == 0) return error.InvalidType;
                const tag = try stringValue(items[0]);
                if (std.mem.eql(u8, tag, "List")) {
                    if (items.len != 2) return error.InvalidType;
                    const item = (try self.buildType(items[1], depth + 1)) orelse return null;
                    return try self.table.list(self.arena, item);
                }
                if (std.mem.eql(u8, tag, "Set")) {
                    if (items.len != 2) return error.InvalidType;
                    const item = (try self.buildType(items[1], depth + 1)) orelse return null;
                    return try self.table.set(self.arena, item);
                }
                if (std.mem.eql(u8, tag, "Stream")) {
                    if (items.len != 2) return error.InvalidType;
                    const item = (try self.buildType(items[1], depth + 1)) orelse return null;
                    return try self.table.stream(self.arena, item);
                }
                if (std.mem.eql(u8, tag, "Opt")) {
                    if (items.len != 2) return error.InvalidType;
                    const item = (try self.buildType(items[1], depth + 1)) orelse return null;
                    return try self.table.nestedOptional(self.arena, item);
                }
                if (std.mem.eql(u8, tag, "Map")) {
                    if (items.len != 3) return error.InvalidType;
                    const key = (try self.buildType(items[1], depth + 1)) orelse return null;
                    const item = (try self.buildType(items[2], depth + 1)) orelse return null;
                    return try self.table.map(self.arena, key, item);
                }
                if (std.mem.eql(u8, tag, "Result")) {
                    if (items.len != 3) return error.InvalidType;
                    const item = (try self.buildType(items[1], depth + 1)) orelse return null;
                    const failure = (try self.buildType(items[2], depth + 1)) orelse return null;
                    return try self.table.typedResult(self.arena, item, failure);
                }
                if (std.mem.eql(u8, tag, "Rec")) {
                    if (items.len != 2) return error.InvalidType;
                    const rows = try arrayValue(items[1]);
                    const fields = try self.arena.alloc(types.Field, rows.len);
                    for (rows, fields) |row, *field| {
                        const parts = try arrayValue(row);
                        if (parts.len != 2) return error.InvalidType;
                        field.* = .{
                            .name = try stringValue(parts[0]),
                            .ty = (try self.buildType(parts[1], depth + 1)) orelse return null,
                        };
                    }
                    return (try self.table.record(self.arena, fields)) orelse error.InvalidType;
                }
                if (std.mem.eql(u8, tag, "Union")) {
                    if (items.len != 2) return error.InvalidType;
                    const member_values = try arrayValue(items[1]);
                    const members = try self.arena.alloc(types.Type, member_values.len);
                    for (member_values, members) |member_value, *member| {
                        member.* = (try self.buildType(member_value, depth + 1)) orelse return null;
                    }
                    return try self.table.@"union"(self.arena, members);
                }
                if (std.mem.eql(u8, tag, "Fn")) {
                    if (items.len != 2) return error.InvalidType;
                    const kind = try stringValue(items[1]);
                    if (std.mem.eql(u8, kind, "pure")) return .pure_handle;
                    if (std.mem.eql(u8, kind, "proc")) return .proc_handle;
                    if (std.mem.eql(u8, kind, "stream")) return self.skip("stream function handles have no zxsh type");
                    return error.InvalidType;
                }
                if (std.mem.eql(u8, tag, "Callable")) {
                    if (items.len != 5) return error.InvalidType;
                    return self.callable(items, depth);
                }
                if (std.mem.eql(u8, tag, "Tag")) {
                    if (items.len != 2) return error.InvalidType;
                    return try self.table.enumeration(self.arena, 0, try stringValue(items[1]), &corpus_tag_variants, null);
                }
                if (std.mem.eql(u8, tag, "ErrFamily")) {
                    if (items.len != 2) return error.InvalidType;
                    const name = try stringValue(items[1]);
                    if (std.mem.eql(u8, name, "ProcessError")) return try self.table.processError(self.arena);
                    return try self.table.errorFamily(self.arena, .{ .module = null, .name = name, .variants = &corpus_error_variants });
                }
                if (std.mem.eql(u8, tag, "NonEmpty")) {
                    if (items.len != 2) return error.InvalidType;
                    const item = (try self.buildType(items[1], depth + 1)) orelse return null;
                    return try self.table.nonempty(self.arena, item);
                }
                if (std.mem.eql(u8, tag, "Nominal")) return self.skip("nominal record identities can collide in zxsh's interned record bases");
                if (std.mem.eql(u8, tag, "Range")) return self.skip("bounded integer validations have no zxsh type");
                if (std.mem.eql(u8, tag, "Module")) return self.skip("module contract types have no zxsh type-table form");
                if (std.mem.eql(u8, tag, "Scheme")) return self.skip("scheme callables have no zxsh type-table form");
                if (std.mem.eql(u8, tag, "ErrVariant")) return self.skip("error variant types have no zxsh type-table form");
                if (std.mem.eql(u8, tag, "ErrFacet")) return self.skip("error facet types have no zxsh type-table form");
                return error.InvalidType;
            },
            else => return error.InvalidType,
        }
    }

    fn callable(self: *Builder, items: []const std.json.Value, depth: usize) error{ OutOfMemory, InvalidType }!?types.Type {
        const kind = try stringValue(items[1]);
        const pure = if (std.mem.eql(u8, kind, "pure")) true else if (std.mem.eql(u8, kind, "proc")) false else if (std.mem.eql(u8, kind, "stream")) return self.skip("stream callable types have no zxsh type") else return error.InvalidType;
        const parameter_values = try arrayValue(items[2]);
        const params = try self.arena.alloc(types.Field, parameter_values.len);
        for (parameter_values, params) |parameter_value, *param| {
            const parts = try arrayValue(parameter_value);
            if (parts.len != 4) return error.InvalidType;
            const defaulted = try boolValue(parts[2]);
            const rest = try boolValue(parts[3]);
            if (defaulted or rest) return self.skip("callable parameter defaults and rest parameters have no zxsh callable type");
            param.* = .{
                .name = try stringValue(parts[0]),
                .ty = (try self.buildType(parts[1], depth + 1)) orelse return null,
            };
        }
        const ret = (try self.buildType(items[3], depth + 1)) orelse return null;
        const effects = switch (items[4]) {
            .null => @as(?u8, null),
            .string => |unknown| if (std.mem.eql(u8, unknown, "?")) return self.skip("symbolic callable effects have no zxsh callable type") else return error.InvalidType,
            .array => |effect_values| bits: {
                var bits: u8 = 0;
                for (effect_values.items) |effect_value| {
                    bits |= effectBit(try stringValue(effect_value)) orelse return error.InvalidType;
                }
                break :bits @as(?u8, bits);
            },
            else => return error.InvalidType,
        };
        return try self.table.closedCallable(self.arena, .{ .params = params, .ret = ret, .effects = effects, .pure = pure });
    }

    fn primitive(self: *Builder, name: []const u8) error{ OutOfMemory, InvalidType }!types.Type {
        if (std.mem.eql(u8, name, "Error")) return self.table.errorValue(self.arena);
        if (std.mem.eql(u8, name, "ProcessError")) return self.table.processError(self.arena);
        if (std.mem.eql(u8, name, "DynamicModule")) return self.table.loadedModule(self.arena);
        const simple = [_]struct { name: []const u8, ty: types.Type }{
            .{ .name = "Any", .ty = .any },
            .{ .name = "Null", .ty = .null },
            .{ .name = "Bool", .ty = .bool },
            .{ .name = "Int", .ty = .int },
            .{ .name = "UInt", .ty = .uint },
            .{ .name = "Float", .ty = .float },
            .{ .name = "Duration", .ty = .duration },
            .{ .name = "Str", .ty = .str },
            .{ .name = "Bytes", .ty = .bytes },
            .{ .name = "Digest", .ty = .digest },
            .{ .name = "Regex", .ty = .regex },
            .{ .name = "Path", .ty = .path },
            .{ .name = "ErasedRecord", .ty = .erased_record },
            .{ .name = "Status", .ty = .process_status },
            .{ .name = "EnvPathList", .ty = .env_path_list },
            .{ .name = "Command", .ty = .command },
            .{ .name = "ProcessHandle", .ty = .process_handle },
            .{ .name = "NetJob", .ty = .net_job },
            .{ .name = "FsRoot", .ty = .fs_root },
            .{ .name = "FsLock", .ty = .fs_lock },
            .{ .name = "SshSession", .ty = .ssh_session },
            .{ .name = "Unit", .ty = .unit },
            .{ .name = "RelPath", .ty = .rel_path },
        };
        for (simple) |entry| if (std.mem.eql(u8, name, entry.name)) return entry.ty;
        return error.InvalidType;
    }

    fn skip(self: *Builder, reason: []const u8) ?types.Type {
        self.unsupported = reason;
        return null;
    }
};

fn stringValue(value: std.json.Value) error{InvalidType}![]const u8 {
    return switch (value) {
        .string => |text| text,
        else => error.InvalidType,
    };
}

fn arrayValue(value: std.json.Value) error{InvalidType}![]const std.json.Value {
    return switch (value) {
        .array => |array| array.items,
        else => error.InvalidType,
    };
}

fn boolValue(value: std.json.Value) error{InvalidType}!bool {
    return switch (value) {
        .bool => |flag| flag,
        else => error.InvalidType,
    };
}

fn effectBit(name: []const u8) ?u8 {
    if (std.mem.eql(u8, name, "fs")) return @as(u8, 1) << @intFromEnum(ast.Effect.fs);
    if (std.mem.eql(u8, name, "net")) return @as(u8, 1) << @intFromEnum(ast.Effect.net);
    if (std.mem.eql(u8, name, "process")) return @as(u8, 1) << @intFromEnum(ast.Effect.process);
    if (std.mem.eql(u8, name, "env")) return @as(u8, 1) << @intFromEnum(ast.Effect.env);
    if (std.mem.eql(u8, name, "time")) return @as(u8, 1) << @intFromEnum(ast.Effect.time);
    if (std.mem.eql(u8, name, "error")) return @as(u8, 1) << @intFromEnum(ast.Effect.@"error");
    if (std.mem.eql(u8, name, "io")) return @as(u8, 1) << @intFromEnum(ast.Effect.io);
    return null;
}
