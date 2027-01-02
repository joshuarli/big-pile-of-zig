//! Admit only an independently provable subset of changed checked
//! declarations. Both sources have already passed their real checker.
const std = @import("std");
const zxsh = @import("zxsh.zig");
const contract = @import("scalar_contract.zig");
const Allocator = std.mem.Allocator;

fn scalar(ty: ?*zxsh.ast.TypeExpr) ?contract.Scalar {
    const written = ty orelse return .inferred;
    if (written.optional or written.module != null or written.args.len != 0 or written.record != null or written.variants != null or written.callable_type != null or written.module_contract != null or written.error_variants.len != 0)
        return null;
    const known = [_]struct { []const u8, contract.Scalar }{
        .{ "Int", .int }, .{ "UInt", .uint }, .{ "Float", .float },
        .{ "Bool", .boolean }, .{ "Str", .str }, .{ "Bytes", .bytes },
        .{ "Duration", .duration }, .{ "Path", .path }, .{ "Unit", .unit },
    };
    for (known) |pair| {
        if (std.mem.eql(u8, written.name, pair[0])) return pair[1];
    }
    return null;
}

fn declarations(arena: Allocator, source: zxsh.Source) !?[]const contract.Decl {
    if (source.files.len != 1) return null;
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    const parsed = try zxsh.parser.parseFile(arena, source, source.files[0], 0, &diagnostics);
    if (diagnostics.has()) return null;
    var result: std.ArrayList(contract.Decl) = .empty;
    for (parsed.stmts) |stmt| {
        if (stmt.kind != .func) return null;
        const func = stmt.kind.func;
        if (func.kind != .pure or func.cli or func.signal != null or func.body.stmts.len != 1)
            return null;
        if (func.effects) |effects| if (effects.len != 0) return null;
        const ret = scalar(func.ret) orelse return null;
        const params = try arena.alloc(contract.Formal, func.params.len);
        for (func.params, params) |param, *formal| {
            if (param.default != null or param.rest) return null;
            formal.* = .{ .name = param.name, .ty = scalar(param.ty) orelse return null };
        }
        const statement = func.body.stmts[0];
        if (statement.kind != .expr) return null;
        const expr = statement.kind.expr;
        const body: contract.Body = switch (expr.kind) {
            .name => blk: {
                const actual = source.slice(expr.span);
                for (params, 0..) |param, index| {
                    if (std.mem.eql(u8, actual, param.name)) break :blk .{ .parameter = index };
                }
                return null;
            },
            .int, .uint, .float, .boolean, .string, .bytes, .duration, .path =>
                .{ .literal = .{ .kind = @tagName(expr.kind), .written = source.slice(expr.span) } },
            else => return null,
        };
        try result.append(arena, .{ .name = func.name, .exported = func.exported, .params = params, .ret = ret, .body = body });
    }
    return result.items;
}

pub fn compare(arena: Allocator, original: zxsh.Source, candidate: zxsh.Source) !?contract.Comparison {
    const before = (try declarations(arena, original)) orelse return null;
    const after = (try declarations(arena, candidate)) orelse return null;
    return contract.compare(arena, before, after);
}

fn appendFailure(failures: *std.Io.Writer.Allocating) !void {
    if (failures.written().len != 0) try failures.writer.writeByte('\n');
}

pub fn renderFailures(result: contract.Comparison, failures: *std.Io.Writer.Allocating, entry_relative: []const u8, entry_absolute: []const u8) !void {
    for (result.problems) |problem| {
        try appendFailure(failures);
        const message: []const u8 = switch (problem.kind) {
            .missing => "missing candidate declaration",
            .extra => "extra candidate declaration",
            .visibility => "export visibility mismatch [interface-drift]",
        };
        try failures.writer.print("entry {s}: {s}::{s}: {s}", .{ entry_relative, entry_absolute, problem.name, message });
    }
    // An export visibility change also changes the checked entry body.
    // The restricted comparator refuses mixed declaration/visibility
    // changes, so their ordering cannot obscure another body mismatch.
    for (result.problems) |problem| {
        if (problem.kind == .visibility) {
            try appendFailure(failures);
            try failures.writer.print("entry {s}: {s}::<entry>: checked body contract mismatch [checked-body-drift]", .{ entry_absolute, entry_absolute });
            return;
        }
    }
    // A missing/extra pure declaration has a corresponding checked body
    // in the original source's identity.
    for (result.problems) |problem| {
        try appendFailure(failures);
        const kind: []const u8 = if (problem.kind == .missing) "missing" else "extra";
        try failures.writer.print("entry {s}: {s}::{s}: {s} candidate checked body contract", .{ entry_absolute, entry_absolute, problem.name, kind });
    }
}
