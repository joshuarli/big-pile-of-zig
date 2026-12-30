//! Authored source metadata only. This does not authorize execution or claim
//! coverage observations. Unknown authored/synthetic forms are refused until
//! their denominator is qualified. The collector must authenticate selected
//! code and actual events separately before using this metadata.
const std = @import("std");
const ast = @import("ast.zig");
const Source = @import("source.zig").Source;
const Span = @import("source.zig").Span;
const Allocator = std.mem.Allocator;
const Error = error{ OutOfMemory, UnsupportedCoverage };

pub const Kind = enum { @"if", loop, bool, @"try" };
pub const BranchKey = struct { start: u32, end: u32, line: u32, kind: Kind };
pub const Branch = struct {
    key: BranchKey,
    arms: u32,

    /// Canonical authored labels, independent of observed event counters.
    pub fn armName(self: Branch, arena: Allocator, index: u32) Error![]const u8 {
        if (index >= self.arms) return error.UnsupportedCoverage;
        return switch (self.key.kind) {
            .@"if" => if (self.arms < 2) error.UnsupportedCoverage else if (index == self.arms - 1) "else" else try std.fmt.allocPrint(arena, "arm:{d}", .{index}),
            .loop, .bool => if (self.arms != 2) error.UnsupportedCoverage else if (index == 0) "false" else "true",
            .@"try" => if (self.arms != 2) error.UnsupportedCoverage else if (index == 0) "continue" else "exit",
        };
    }
};
pub const Procedure = struct { name: []const u8, line: u32 };
pub const Metadata = struct {
    source_hash: [32]u8,
    lines: []const u32,
    procedures: []const Procedure,
    branches: []const Branch,
};

/// Call on a parsed source with an empty diagnostic list. The caller owns
/// the arena and must bind the identical ordered source snapshot at admission.
/// Source identity includes path and bytes with length framing, not only a
/// source-site or code-length hash.
pub fn extract(arena: Allocator, path: []const u8, text: []const u8, origin: u32, nodes: ast.Program) Error!Metadata {
    if (path.len == 0 or !std.unicode.utf8ValidateSlice(path) or !std.unicode.utf8ValidateSlice(text)) return error.UnsupportedCoverage;
    const source = Source.init(arena, path, text) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.UnsupportedCoverage,
    };
    var c: Collector = .{ .arena = arena, .source = source, .origin = origin };
    for (nodes.stmts) |s| {
        try c.linesStmt(s);
        try c.branchesStmt(s, false);
    }
    const lines = try arena.dupe(u32, c.lines.keys());
    std.mem.sort(u32, lines, {}, std.sort.asc(u32));
    const procedures = try arena.alloc(Procedure, c.procedures.count());
    var p = c.procedures.iterator();
    var i: usize = 0;
    while (p.next()) |entry| : (i += 1) procedures[i] = .{ .name = entry.key_ptr.*, .line = entry.value_ptr.* };
    std.mem.sort(Procedure, procedures, {}, procLess);
    const branches = try arena.alloc(Branch, c.branches.count());
    var b = c.branches.iterator();
    i = 0;
    while (b.next()) |entry| : (i += 1) branches[i] = .{ .key = entry.key_ptr.*, .arms = entry.value_ptr.* };
    std.mem.sort(Branch, branches, {}, branchLess);
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    hash.update("zxsh-denominator-source-v1\x00");
    for ([_][]const u8{ path, text }) |bytes| {
        var length: [8]u8 = undefined;
        std.mem.writeInt(u64, &length, bytes.len, .little);
        hash.update(&length);
        hash.update(bytes);
    }
    return .{ .source_hash = hash.finalResult(), .lines = lines, .procedures = procedures, .branches = branches };
}

fn procLess(_: void, a: Procedure, b: Procedure) bool {
    return std.mem.lessThan(u8, a.name, b.name);
}
fn branchLess(_: void, a: Branch, b: Branch) bool {
    const x = a.key;
    const y = b.key;
    if (x.start != y.start) return x.start < y.start;
    if (x.end != y.end) return x.end < y.end;
    if (x.line != y.line) return x.line < y.line;
    return std.mem.lessThan(u8, @tagName(x.kind), @tagName(y.kind));
}

const Collector = struct {
    arena: Allocator,
    source: Source,
    origin: u32,
    lines: std.AutoArrayHashMapUnmanaged(u32, void) = .empty,
    procedures: std.StringHashMapUnmanaged(u32) = .empty,
    branches: std.AutoHashMapUnmanaged(BranchKey, u32) = .empty,

    fn local(self: *const Collector, at: Span) Error!Span {
        if (at.start < self.origin or at.end < at.start or at.end - self.origin > self.source.text.len) return error.UnsupportedCoverage;
        return .{ .start = at.start - self.origin, .end = at.end - self.origin };
    }
    fn written(self: *const Collector, at: Span) Error![]const u8 {
        const s = try self.local(at);
        return self.source.text[s.start..s.end];
    }
    fn lineSpan(self: *Collector, at: Span, terminal: bool) Error!void {
        const s = try self.local(at);
        const first = self.source.position(s.start).line;
        var last = self.source.position(s.end).line;
        // Rust's ordinary statement spans retain their written terminator.
        // Conditional expression/guard spans do not acquire one here.
        const tail = std.mem.trimStart(u8, self.source.text[s.end..], " \t\r");
        if (terminal and tail.len != 0 and tail[0] == '\n') last = std.math.add(u32, last, 1) catch return error.UnsupportedCoverage;
        var line = first;
        while (true) {
            try self.lines.put(self.arena, line, {});
            if (line == last) break;
            line += 1;
        }
    }
    fn lineBlock(self: *Collector, block: *const ast.Block) Error!void {
        if (block.generated or block.comprehension) return error.UnsupportedCoverage;
        for (block.stmts) |s| try self.linesStmt(s);
    }
    fn postfix(statement: *const ast.Stmt) bool {
        if (statement.kind != .@"if") return false;
        const cond = statement.kind.@"if";
        if (cond.then.stmts.len == 1 and cond.then.stmts[0].spelling == .postfix_guard) return true;
        if (cond.otherwise) |fallback| if (fallback == .block and fallback.block.stmts.len == 1 and fallback.block.stmts[0].spelling == .postfix_guard) return true;
        return false;
    }
    fn linesStmt(self: *Collector, s: *const ast.Stmt) Error!void {
        switch (s.kind) {
            .use, .type_decl => {},
            .func => |f| {
                if (f.signal == null and f.kind != .stream) {
                    if (self.procedures.contains(f.name)) return error.UnsupportedCoverage;
                    const loc = try self.local(f.span);
                    try self.procedures.put(self.arena, try self.arena.dupe(u8, f.name), self.source.position(loc.start).line);
                }
                try self.lineBlock(f.body);
            },
            .@"if" => |condition| {
                if (condition.comprehension_filter != null) return error.UnsupportedCoverage;
                if (postfix(s)) {
                    // The original postfix action and condition occupy one
                    // authored statement; it is not an authored `if` branch.
                    return self.lineSpan(s.span, true);
                }
                try self.lineSpan(condition.cond.span, false);
                try self.lineBlock(condition.then);
                if (condition.otherwise) |other| switch (other) {
                    .block => |b| try self.lineBlock(b),
                    .@"if" => |nested| try self.linesStmt(nested),
                };
            },
            .if_let => |guard| {
                if (!guard.continuation) return error.UnsupportedCoverage;
                const other = guard.otherwise orelse return error.UnsupportedCoverage;
                try self.lineSpan(s.span, false);
                try self.lineBlock(other);
            },
            .guard => |guard| {
                try self.lineSpan(s.span, false);
                try self.lineBlock(guard.otherwise);
            },
            .@"while" => |w| {
                if (w.unconditional) return error.UnsupportedCoverage;
                try self.lineSpan(w.cond.span, false);
                try self.lineBlock(w.body);
            },
            .@"for" => |f| {
                if (f.comprehension != null or f.pipeline or f.indexed) return error.UnsupportedCoverage;
                try self.lineSpan(f.iterable.span, false);
                try self.lineBlock(f.body);
            },
            .assert => |a| {
                try self.lineSpan(a.cond.span, false);
                if (a.message) |m| try self.lineSpan(m.span, false);
            },
            .env_scope => |scope| {
                // Only the pinned, written cwd block has a qualified
                // denominator here; other resource/context sugars stay held.
                if (scope.kind != .cwd or scope.propagated) return error.UnsupportedCoverage;
                try self.lineSpan(s.span, true);
                try self.lineBlock(scope.body);
            },
            .let, .assign, .expr, .@"return", .yield, .deferred, .command, .@"break", .@"continue" => try self.lineSpan(s.span, true),
            else => return error.UnsupportedCoverage,
        }
    }

    fn branch(self: *Collector, kind: Kind, at: Span, arms: u32) Error!void {
        const s = try self.local(at);
        if (arms < 2) return error.UnsupportedCoverage;
        const key: BranchKey = .{ .start = s.start, .end = s.end, .line = self.source.position(s.start).line, .kind = kind };
        const item = try self.branches.getOrPut(self.arena, key);
        if (item.found_existing) {
            if (item.value_ptr.* != arms) return error.UnsupportedCoverage;
        } else item.value_ptr.* = arms;
    }
    fn statementIfCount(s: *const ast.Stmt) Error!u32 {
        if (s.kind != .@"if") return error.UnsupportedCoverage;
        const other = s.kind.@"if".otherwise orelse return 2;
        return if (other == .@"if") std.math.add(u32, 1, try statementIfCount(other.@"if")) catch error.UnsupportedCoverage else 2;
    }
    fn nextExpressionIf(block: *const ast.Block) ?*const ast.Expr {
        if (block.stmts.len != 1 or block.stmts[0].kind != .expr) return null;
        const value = block.stmts[0].kind.expr;
        if (value.kind != .if_expr or value.span.start != block.span.start or value.span.end != block.span.end) return null;
        return value;
    }
    fn expressionIfCount(expr: *const ast.Expr) Error!u32 {
        if (expr.kind != .if_expr) return error.UnsupportedCoverage;
        if (nextExpressionIf(expr.kind.if_expr.otherwise)) |next| return std.math.add(u32, 1, try expressionIfCount(next)) catch error.UnsupportedCoverage;
        return 2;
    }
    fn branchesBlock(self: *Collector, b: *const ast.Block) Error!void {
        if (b.generated) return error.UnsupportedCoverage;
        for (b.stmts) |s| try self.branchesStmt(s, false);
    }
    fn branchesStmt(self: *Collector, s: *const ast.Stmt, else_link: bool) Error!void {
        _ = try self.local(s.span);
        switch (s.kind) {
            .func => |f| {
                for (f.params) |param| if (param.default) |default| try self.branchesExpr(default, false);
                if (f.cli_metadata) |meta| try self.branchesExpr(meta, false);
                try self.branchesBlock(f.body);
            },
            .@"if" => |condition| {
                if (!else_link and condition.comprehension_filter == null and !postfix(s)) try self.branch(.@"if", s.span, try statementIfCount(s));
                try self.branchesExpr(condition.cond, false);
                try self.branchesBlock(condition.then);
                if (condition.otherwise) |other| switch (other) {
                    .block => |b| try self.branchesBlock(b),
                    .@"if" => |nested| try self.branchesStmt(nested, true),
                };
            },
            .@"for" => |loop| {
                if (loop.pipeline or loop.indexed) return error.UnsupportedCoverage;
                if (loop.comprehension == null) try self.branch(.loop, s.span, 2);
                try self.branchesExpr(loop.iterable, false);
                try self.branchesBlock(loop.body);
            },
            .@"while" => |loop| {
                if (loop.unconditional) return error.UnsupportedCoverage;
                try self.branch(.loop, loop.cond.span, 2);
                try self.branchesExpr(loop.cond, false);
                try self.branchesBlock(loop.body);
            },
            .if_let => |guard| {
                if (!guard.continuation) return error.UnsupportedCoverage;
                try self.children(guard);
            },
            .guard => |guard| try self.children(guard),
            .use, .type_decl => {},
            .let, .assign, .expr, .@"return", .yield, .deferred, .command, .@"break", .@"continue", .assert, .env_scope => try self.children(s.kind),
            else => return error.UnsupportedCoverage,
        }
    }
    fn branchesExpr(self: *Collector, e: *const ast.Expr, else_link: bool) Error!void {
        _ = try self.local(e.span);
        switch (e.kind) {
            .binary => |b| {
                if (b.op.isBoolean()) {
                    try self.branch(.bool, b.lhs.span, 2);
                    try self.branch(.bool, b.rhs.span, 2);
                }
                try self.branchesExpr(b.lhs, false);
                try self.branchesExpr(b.rhs, false);
            },
            .@"try" => |child| {
                // Guarded method access uses a synthetic nested `try` in
                // this AST. Its distinct written outer propagation is kept.
                if (e.propagation_span == null) try self.branch(.@"try", e.span, 2);
                try self.branchesExpr(child, false);
            },
            .if_expr => |condition| {
                if (!else_link) try self.branch(.@"if", e.span, try expressionIfCount(e));
                try self.branchesExpr(condition.cond, false);
                try self.branchesBlock(condition.then);
                if (nextExpressionIf(condition.otherwise)) |nested| try self.branchesExpr(nested, true) else try self.branchesBlock(condition.otherwise);
            },
            .int, .float, .uint, .duration, .regex, .string, .env_string, .path, .glob_literal, .bytes, .null, .boolean, .name, .variant => {},
            .fstring, .fpath, .variant_payload, .unary, .call, .block, .collect, .collect_stream, .pipeline, .paren, .list, .spread, .method, .run_capture, .index, .slice, .record, .record_spread, .field => try self.children(e.kind),
            else => return error.UnsupportedCoverage,
        }
    }
    fn children(self: *Collector, value: anytype) Error!void {
        const T = @TypeOf(value);
        if (T == *ast.Expr or T == *const ast.Expr) return self.branchesExpr(value, false);
        if (T == *ast.Block or T == *const ast.Block) return self.branchesBlock(value);
        if (T == *ast.Stmt or T == *const ast.Stmt) return self.branchesStmt(value, false);
        if (T == *ast.TypeExpr or T == *const ast.TypeExpr) return;
        if (T == *ast.Func or T == *const ast.Func) return error.UnsupportedCoverage;
        switch (@typeInfo(T)) {
            .pointer => |p| if (p.size == .slice and p.child != u8) {
                for (value) |child| try self.children(child);
            },
            .optional => if (value) |child| try self.children(child),
            .@"struct" => |s| inline for (s.field_names) |name| try self.children(@field(value, name)),
            .@"union" => |u| if (u.tag_type != null) switch (value) {
                inline else => |child| try self.children(child),
            },
            else => {},
        }
    }
};

fn parseForProof(arena: Allocator, text: []const u8) !ast.Program {
    const source = try Source.init(arena, "denominator.xsh", text);
    var diagnostics: @import("diag.zig").List = .{ .arena = arena };
    const parsed = try @import("parser.zig").parse(arena, source, &diagnostics);
    try std.testing.expectEqual(@as(usize, 0), diagnostics.items.items.len);
    return parsed;
}

test "authored denominator keeps distinct same-line definitions and full branch keys" {
    var storage: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer storage.deinit();
    const arena = storage.allocator();
    const text = "pure first() -> Int { 1 } pure second() -> Int { 2 }\n" ++
        "pure branches(a: Bool, b: Bool, c: Bool) -> Int { if a and b and c { 1 } else if b { 2 } else { 3 } }\n";
    const parsed = try parseForProof(arena, text);
    const metadata = try extract(arena, "a.xsh", text, 0, parsed);
    try std.testing.expectEqual(@as(usize, 3), metadata.procedures.len);
    try std.testing.expectEqualStrings("first", metadata.procedures[1].name);
    try std.testing.expectEqualStrings("second", metadata.procedures[2].name);
    try std.testing.expectEqual(metadata.procedures[1].line, metadata.procedures[2].line);
    try std.testing.expectEqual(@as(usize, 5), metadata.branches.len);
    var same_start = false;
    var if_arms: u32 = 0;
    for (metadata.branches, 0..) |branch, i| {
        if (branch.key.kind == .@"if") if_arms = branch.arms;
        for (metadata.branches[0..i]) |prior| if (prior.key.start == branch.key.start and prior.key.end != branch.key.end) {
            same_start = true;
        };
        try std.testing.expectError(error.UnsupportedCoverage, branch.armName(arena, branch.arms));
    }
    try std.testing.expect(same_start);
    try std.testing.expectEqual(@as(u32, 3), if_arms);
}

test "authored denominator refuses unknown branches and wrong source identity" {
    var storage: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer storage.deinit();
    const arena = storage.allocator();
    const match = "let result = match 1 { 1 => 2, else => 0 }\n";
    try std.testing.expectError(error.UnsupportedCoverage, extract(arena, "x.xsh", match, 0, try parseForProof(arena, match)));
    const text = "test one { assert 1 == 1 }\n";
    const parsed = try parseForProof(arena, text);
    try std.testing.expectError(error.UnsupportedCoverage, extract(arena, "x.xsh", text, 1, parsed));
    try std.testing.expectError(error.UnsupportedCoverage, extract(arena, "x.xsh", "", 0, parsed));
    const first = try extract(arena, "x.xsh", text, 0, parsed);
    const changed = "test one { assert 2 == 2 }\n";
    const second = try extract(arena, "x.xsh", changed, 0, try parseForProof(arena, changed));
    try std.testing.expect(!std.mem.eql(u8, &first.source_hash, &second.source_hash));
    try std.testing.expectEqualSlices(u32, first.lines, second.lines);
}
