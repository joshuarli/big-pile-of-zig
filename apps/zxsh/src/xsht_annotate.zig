const std = @import("std");
const zxsh = @import("zxsh.zig");
const types = @import("types.zig");
const edits = @import("handler_tools.zig");
const format = @import("xsht_format.zig");

pub const Policy = struct {
    params: bool = false,
    returns: bool = false,
    exports: bool = false,
    locals: bool = false,

    pub const defaults: Policy = .{ .params = true, .returns = true, .exports = true };
    const signatures: Policy = .{ .params = true, .returns = true };
    const all: Policy = .{ .params = true, .returns = true, .exports = true, .locals = true };

    pub fn parse(text: []const u8, separator: u8) union(enum) { valid: Policy, unknown: []const u8 } {
        var policy: Policy = .{};
        var classes = std.mem.splitScalar(u8, text, separator);
        while (classes.next()) |class| {
            const name = std.mem.trim(u8, class, " \t\r\n");
            const option = options.get(name) orelse return .{ .unknown = name };
            switch (option) {
                .empty => {},
                .none => policy = .{},
                .default => policy = defaults,
                .signatures => policy = signatures,
                .all => policy = all,
                .params => policy.params = true,
                .returns => policy.returns = true,
                .exports => policy.exports = true,
                .locals => policy.locals = true,
            }
        }
        return .{ .valid = policy };
    }
};

pub const expected_classes = "params, returns, exports, locals, default, signatures, all, or none";
const options = std.StaticStringMap(enum { empty, none, default, signatures, all, params, returns, exports, locals }).initComptime(.{
    .{ "", .empty },
    .{ "none", .none },
    .{ "default", .default },
    .{ "defaults", .default },
    .{ "signature", .signatures },
    .{ "signatures", .signatures },
    .{ "all", .all },
    .{ "params", .params },
    .{ "parameters", .params },
    .{ "return", .returns },
    .{ "returns", .returns },
    .{ "exports", .exports },
    .{ "exported", .exports },
    .{ "locals", .locals },
    .{ "local-bindings", .locals },
});

pub fn rewrite(arena: std.mem.Allocator, source: zxsh.Source, analysis: *const zxsh.Analysis, policy: Policy, width: usize) !?[]const u8 {
    const text = source.text[0..source.files[0].end];
    if (!policy.locals and !policy.exports and !policy.params and !policy.returns) return text;
    const facts = &analysis.facts;
    const table = facts.table.view();
    var changes: std.ArrayList(zxsh.diag.SourceEdit) = .empty;
    for (analysis.entry.stmts) |statement| switch (statement.kind) {
        .func => |function| {
            const index = facts.func_index.get(function) orelse continue;
            const info = &facts.funcs[index];
            if (info.scheme != null) continue;
            if (policy.params or (policy.exports and function.exported)) {
                for (function.params, info.params) |param, ty| {
                    if (param.ty != null or !nameable(table, ty, false)) continue;
                    try changes.append(arena, .{
                        .span = .{ .start = param.span.end, .end = param.span.end },
                        .replacement = try std.fmt.allocPrint(arena, ": {s}", .{try facts.table.name(arena, ty)}),
                    });
                }
            }
            if (function.ret != null or !(policy.returns or (policy.exports and function.exported))) continue;
            const inferred = table.desc(info.ret);
            const unit_proc = info.ret == .unit or (inferred == .result and inferred.result == .unit);
            const annotation = if (function.kind == .proc and function.exported and unit_proc)
                "Result[Unit, Error]"
            else if (function.kind == .pure and nameable(table, info.ret, false))
                try facts.table.name(arena, info.ret)
            else
                continue;
            const before_body = std.mem.trimEnd(u8, text[0..function.body.span.start], " \t\r\n");
            const offset: u32 = @intCast(before_body.len);
            try changes.append(arena, .{
                .span = .{ .start = offset, .end = offset },
                .replacement = try std.fmt.allocPrint(arena, " -> {s}", .{annotation}),
            });
        },
        .let => |binding| {
            if (binding.name == null or binding.ty != null or binding.fields != null or (if (binding.exported) !policy.exports else !policy.locals)) continue;
            const ref = facts.bindings.get(statement) orelse continue;
            if (ref != .global) continue;
            const ty = facts.globals.items[ref.global];
            if (!nameable(table, ty, !binding.exported)) continue;
            try changes.append(arena, .{
                .span = .{ .start = binding.name_span.end, .end = binding.name_span.end },
                .replacement = try std.fmt.allocPrint(arena, ": {s}", .{try facts.table.name(arena, ty)}),
            });
        },
        else => {},
    };
    if (changes.items.len == 0) return text;
    const changed = (try edits.applyEdits(arena, text, changes.items)) orelse return null;
    const rewritten = try zxsh.Source.init(arena, source.path, changed);
    return format.format(arena, rewritten, width);
}

fn nameable(table: types.View, ty: types.Type, nontrivial_only: bool) bool {
    return switch (table.desc(ty)) {
        .scalar => switch (ty) {
            .command => true,
            .int, .uint, .float, .str, .bytes, .path, .bool, .duration => !nontrivial_only,
            else => false,
        },
        .list, .optional, .result => |element| nameable(table, element, false),
        .map => |map| nameable(table, map.key, false) and nameable(table, map.value, false),
        else => false,
    };
}
