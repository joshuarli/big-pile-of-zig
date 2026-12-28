//! A restricted proof for unchanged pure scalar declarations, independent
//! of source positions. Complex checked-body contracts are not guessed.
const std = @import("std");

pub const Scalar = enum { inferred, int, uint, float, boolean, str, bytes, duration, path, unit };
pub const Formal = struct { name: []const u8, ty: Scalar };
pub const Body = union(enum) {
    parameter: usize,
    literal: struct { kind: []const u8, written: []const u8 },

    fn same(a: Body, b: Body) bool {
        return switch (a) {
            .parameter => |index| b == .parameter and index == b.parameter,
            .literal => |value| b == .literal and std.mem.eql(u8, value.kind, b.literal.kind) and std.mem.eql(u8, value.written, b.literal.written),
        };
    }
};
pub const Decl = struct {
    name: []const u8,
    exported: bool,
    params: []const Formal,
    ret: Scalar,
    body: Body,

    fn lessThan(_: void, a: Decl, b: Decl) bool {
        return std.mem.lessThan(u8, a.name, b.name);
    }
};
pub const Problem = struct {
    kind: enum { missing, extra, visibility },
    name: []const u8,
};
pub const Comparison = struct {
    callables: usize,
    problems: []const Problem,
};

fn compatible(old: Decl, new: Decl) bool {
    if (!old.body.same(new.body) or old.params.len != new.params.len) return false;
    var identical = old.ret == new.ret;
    for (old.params, new.params) |a, b| {
        if (!std.mem.eql(u8, a.name, b.name)) return false;
        identical = identical and a.ty == b.ty;
    }
    if (identical) return true;
    // A private unary parameter-forwarding function admits its known
    // scalar specialization after erasing both conventional annotations.
    // No other inference, effect, or checked-body equivalence is assumed.
    return !old.exported and !new.exported and old.body == .parameter and old.body.parameter == 0 and old.params.len == 1 and
        old.params[0].ty != .inferred and old.params[0].ty == old.ret and new.params[0].ty == .inferred and new.ret == .inferred;
}

/// Returns null when the input is beyond this proof domain. The caller
/// must keep its explicit unsupported result, not publish partial failures
/// or infer compatibility from equal declaration names.
pub fn compare(arena: std.mem.Allocator, original: []const Decl, candidate: []const Decl) !?Comparison {
    if (original.len == 0 or candidate.len == 0) return null;
    const before = try arena.dupe(Decl, original);
    const after = try arena.dupe(Decl, candidate);
    std.mem.sort(Decl, before, {}, Decl.lessThan);
    std.mem.sort(Decl, after, {}, Decl.lessThan);
    for ([_][]const Decl{ before, after }) |declarations| {
        for (declarations[1..], declarations[0 .. declarations.len - 1]) |item, previous|
            if (std.mem.eql(u8, item.name, previous.name)) return null;
    }
    var problems: std.ArrayList(Problem) = .empty;
    var oi: usize = 0;
    var ni: usize = 0;
    while (oi < before.len) : (oi += 1) {
        const old = before[oi];
        while (ni < after.len and std.mem.lessThan(u8, after[ni].name, old.name)) : (ni += 1) {}
        if (ni == after.len or !std.mem.eql(u8, old.name, after[ni].name)) {
            try problems.append(arena, .{ .kind = .missing, .name = old.name });
            continue;
        }
        const new = after[ni];
        if (!compatible(old, new)) return null;
        if (old.exported != new.exported) try problems.append(arena, .{ .kind = .visibility, .name = old.name });
    }
    oi = 0;
    for (after) |new| {
        while (oi < before.len and std.mem.lessThan(u8, before[oi].name, new.name)) : (oi += 1) {}
        if (oi == before.len or !std.mem.eql(u8, before[oi].name, new.name))
            try problems.append(arena, .{ .kind = .extra, .name = new.name });
    }
    var visibility = false;
    var declaration = false;
    for (problems.items) |problem| {
        if (problem.kind == .visibility) visibility = true else declaration = true;
    }
    // The entry-body visibility drift is established independently from
    // adding/removing declaration bodies. Mixed mutations remain held.
    if (visibility and declaration) return null;
    return .{ .callables = before.len, .problems = problems.items };
}

const typed_identity_formals = [_]Formal{.{ .name = "value", .ty = .int }};
const inferred_identity_formals = [_]Formal{.{ .name = "value", .ty = .inferred }};

fn identity(name: []const u8, ty: Scalar) Decl {
    return .{
        .name = name,
        .exported = false,
        .params = if (ty == .int) &typed_identity_formals else &inferred_identity_formals,
        .ret = ty,
        .body = .{ .parameter = 0 },
    };
}

test "moved declarations and a concrete unary identity specialization qualify" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const keep = identity("keep", .int);
    const other = identity("other", .int);
    const moved = (try compare(arena, &.{ keep, other }, &.{ other, keep })).?;
    try std.testing.expectEqual(@as(usize, 2), moved.callables);
    try std.testing.expectEqual(@as(usize, 0), moved.problems.len);
    const specialized = (try compare(arena, &.{keep}, &.{identity("keep", .inferred)})).?;
    try std.testing.expectEqual(@as(usize, 0), specialized.problems.len);
    try std.testing.expect((try compare(arena, &.{identity("keep", .inferred)}, &.{keep})) == null);
}

test "declaration and visibility differences are sorted without inferring body contracts" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const keep = identity("keep", .int);
    var exposed = keep;
    exposed.exported = true;
    const result = (try compare(arena, &.{ keep, identity("removed", .int) }, &.{ keep, identity("extra", .int) })).?;
    try std.testing.expectEqual(@as(usize, 2), result.problems.len);
    try std.testing.expectEqual(.missing, result.problems[0].kind);
    try std.testing.expectEqual(.extra, result.problems[1].kind);
    const visibility = (try compare(arena, &.{keep}, &.{exposed})).?;
    try std.testing.expectEqual(@as(usize, 1), visibility.problems.len);
    try std.testing.expectEqual(.visibility, visibility.problems[0].kind);
    try std.testing.expect((try compare(arena, &.{ keep, identity("removed", .int) }, &.{ exposed, identity("extra", .int) })) == null);
    var changed = keep;
    changed.body = .{ .literal = .{ .kind = "int", .written = "3" } };
    try std.testing.expect((try compare(arena, &.{keep}, &.{changed})) == null);
}
