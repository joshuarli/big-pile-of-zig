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

pub fn rewrite(arena: std.mem.Allocator, source: zxsh.Source, ir: zxsh.ir.Program, policy: Policy, width: usize) !?[]const u8 {
    const text = source.text[0..source.files[0].end];
    if (!policy.locals and !policy.exports and !policy.params and !policy.returns) return text;
    if (source.files.len != 1) return null;
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    const parsed = try zxsh.parser.parseFile(arena, source, source.files[0], 0, &diagnostics);
    if (diagnostics.has()) return null;
    const table: types.RuntimeView = .{ .descs = ir.types };
    var changes: std.ArrayList(zxsh.diag.SourceEdit) = .empty;
    for (parsed.stmts) |statement| {
        const binding = switch (statement.kind) {
            .let => |binding| binding,
            .func => {
                if (policy.params or policy.returns or policy.locals) return null;
                continue;
            },
            .use, .type_decl => continue,
            else => {
                if (policy.locals) return null;
                continue;
            },
        };
        const name = binding.name orelse continue;
        if (binding.ty != null or binding.fields != null or (if (binding.exported) !policy.exports else !policy.locals)) continue;
        const index = for (ir.global_names, 0..) |global, i| {
            if (std.mem.eql(u8, global, name)) break i;
        } else continue;
        const ty = ir.global_types[index];
        if (!nameable(table, ty, !binding.exported)) continue;
        const annotation = try table.name(arena, ty);
        try changes.append(arena, .{
            .span = .{ .start = binding.name_span.end, .end = binding.name_span.end },
            .replacement = try std.fmt.allocPrint(arena, ": {s}", .{annotation}),
        });
    }
    if (changes.items.len == 0) return text;
    const changed = (try edits.applyEdits(arena, text, changes.items)) orelse return null;
    const rewritten = try zxsh.Source.init(arena, source.path, changed);
    return format.format(arena, rewritten, width);
}

fn nameable(table: types.RuntimeView, ty: types.Type, nontrivial_only: bool) bool {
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
