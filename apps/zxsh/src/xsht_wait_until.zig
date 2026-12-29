//! `lint.prefer-wait-until`: a `while` loop that sleeps and counts its rounds
//! is a poll with a limit, which `wait until` states. The rewrite is shown for
//! the two plain shapes that fail when they give up, and `--fix` never
//! applies it: the statement fails with `Timeout`.
const std = @import("std");
const ast = @import("ast.zig");
const diag = @import("diag.zig");
const Source = @import("source.zig").Source;
const Span = @import("source.zig").Span;

const Poll = struct {
    /// Where the `time.sleep` statement is in the body.
    sleep: usize,
    interval: *const ast.Expr,
    /// Where the statement that counts a round is in the body.
    count: usize,
    counter: []const u8,
    down: bool,
};

const Rewrite = struct { span: Span, text: []const u8 };

pub fn report(arena: std.mem.Allocator, source: Source, statements: []const *const ast.Stmt, findings: *std.ArrayList(diag.Diagnostic)) !void {
    for (statements, 0..) |stmt, index| {
        if (stmt.kind != .@"while" or stmt.kind.@"while".unconditional) continue;
        const loop = stmt.kind.@"while";
        const poll = pollingBody(loop.body.stmts) orelse continue;
        const fails_after = index + 1 < statements.len and statementFails(statements[index + 1]);
        const fails_inside = for (loop.body.stmts) |inner| {
            if (inner.kind == .@"if" and !guarded(inner) and failsInBranches(inner)) break true;
        } else false;
        const shown = try rewrite(arena, source, statements, index, loop, poll);
        if (shown == null and !testsCount(loop.cond, loop.body.stmts, poll.counter)) continue;
        try findings.append(arena, .{
            .severity = .note,
            .code = "lint.prefer-wait-until",
            .message = "this loop polls with `time.sleep` and a count; `wait until CONDITION within LIMIT every INTERVAL` states the condition and the limit",
            .span = .{ .start = stmt.span.start, .end = loop.cond.span.end },
            .label = "a polling loop with a limit",
            .primary_marker = '^',
            .note = if (shown != null)
                "`--fix` does not apply the rewrite, because it is not the same program: the statement fails with `Timeout` in place of the failure written here, and its limit is elapsed time, not a count of sleeps"
            else if (fails_after or fails_inside)
                "no rewrite is shown: the loop is not the plain test, sleep, and count with literal limits. The statement fails with `Timeout` in place of the failure written here"
            else
                "no rewrite is shown: when this loop gives up it goes on to the code after it, and `wait until` fails with `Timeout` instead, so the rewrite would change what a timeout does",
            .help = if (shown) |found| try std.fmt.allocPrint(arena, "rewrite as `wait until` -> {s}", .{found.text}) else null,
        });
    }
}

/// Whether the loop's head or a conditional exit tests the count. One kept only
/// for a log or statistics is no limit.
fn testsCount(condition: *const ast.Expr, body: []const *const ast.Stmt, counter: []const u8) bool {
    if (comparesCount(condition, counter)) return true;
    for (body) |stmt| switch (stmt.kind) {
        .@"if" => {
            var branch = stmt.kind.@"if";
            while (true) {
                if (comparesCount(branch.cond, counter) and blockLeaves(branch.then)) return true;
                branch = switch (branch.otherwise orelse break) {
                    .@"if" => |nested| nested.kind.@"if",
                    .block => break,
                };
            }
        },
        .guard => |guard| if (comparesCount(guard.cond, counter) and blockLeaves(guard.otherwise)) return true,
        else => {},
    };
    return false;
}

/// A comparison with the count, which may be part of a compound condition.
fn comparesCount(condition: *const ast.Expr, counter: []const u8) bool {
    return switch (condition.kind) {
        .paren => |inner| comparesCount(inner, counter),
        .unary => |unary| unary.op == .not and comparesCount(unary.operand, counter),
        .binary => |binary| switch (binary.op) {
            .eq, .ne, .lt, .le, .gt, .ge => isName(binary.lhs, counter) != isName(binary.rhs, counter),
            .@"and", .@"or" => comparesCount(binary.lhs, counter) or comparesCount(binary.rhs, counter),
            else => false,
        },
        else => false,
    };
}

fn blockLeaves(block: *const ast.Block) bool {
    if (block.stmts.len == 0) return false;
    const last = block.stmts[block.stmts.len - 1];
    return switch (last.kind) {
        .@"return", .@"break", .break_value, .exit => true,
        else => statementFails(last),
    };
}

/// The body's one `time.sleep(INTERVAL)` statement and its one `COUNTER += 1`
/// or `COUNTER -= 1` statement, when it has exactly those.
fn pollingBody(body: []const *const ast.Stmt) ?Poll {
    var sleep: ?struct { usize, *const ast.Expr } = null;
    var count: ?struct { usize, []const u8, bool } = null;
    for (body, 0..) |stmt, index| switch (stmt.kind) {
        .expr => |value| if (sleepInterval(value)) |interval| {
            if (sleep != null) return null;
            sleep = .{ index, interval };
        },
        .assign => |assignment| {
            if (assignment.target != null or (assignment.op != .add and assignment.op != .sub)) continue;
            if (integer(assignment.value) != 1) continue;
            if (count != null) return null;
            count = .{ index, assignment.name, assignment.op == .sub };
        },
        else => {},
    };
    const slept = sleep orelse return null;
    const counted = count orelse return null;
    return .{ .sleep = slept[0], .interval = slept[1], .count = counted[0], .counter = counted[1], .down = counted[2] };
}

/// The argument of `time.sleep(ARG)` or `time.sleep(ARG)?`.
fn sleepInterval(value: *const ast.Expr) ?*const ast.Expr {
    const call = if (value.kind == .@"try") value.kind.@"try" else value;
    if (call.kind != .method) return null;
    const method = call.kind.method;
    if (!std.mem.eql(u8, method.name, "sleep") or !isName(method.receiver, "time")) return null;
    if (method.args.len != 1 or method.named.len != 0 or method.args[0].kind == .spread) return null;
    return method.args[0];
}

fn integer(value: *const ast.Expr) ?i64 {
    return if (value.kind == .int) value.kind.int else null;
}

fn isName(value: *const ast.Expr, name: []const u8) bool {
    return value.kind == .name and std.mem.eql(u8, value.kind.name, name);
}

/// Whether the statement states a failure: `fail ...`, `return Err(...)`, or
/// a bare `Err(...)`.
fn statementFails(stmt: *const ast.Stmt) bool {
    const value = switch (stmt.kind) {
        .@"fail" => return true,
        .@"return" => |value| value orelse return false,
        .expr => |value| value,
        else => return false,
    };
    return value.kind == .call and std.mem.eql(u8, value.kind.call.callee, "Err");
}

/// Whether an `if` is written `STATEMENT when CONDITION`.
fn guarded(stmt: *const ast.Stmt) bool {
    const body = stmt.kind.@"if".then.stmts;
    return body.len == 1 and body[0].spelling == .postfix_guard;
}

fn blockFails(block: *const ast.Block) bool {
    return block.stmts.len != 0 and statementFails(block.stmts[block.stmts.len - 1]);
}

/// Whether a branch of an `if` without `else` ends with a failure.
fn failsInBranches(stmt: *const ast.Stmt) bool {
    var branch = stmt.kind.@"if";
    var fails = blockFails(branch.then);
    while (branch.otherwise) |otherwise| switch (otherwise) {
        .block => return false,
        .@"if" => |nested| {
            branch = nested.kind.@"if";
            fails = fails or blockFails(branch.then);
        },
    };
    return fails;
}

/// The statement that one of the two plain shapes is, when every limit is a
/// literal and no comment would be lost.
fn rewrite(arena: std.mem.Allocator, source: Source, statements: []const *const ast.Stmt, index: usize, loop: ast.While, poll: Poll) !?Rewrite {
    const body = loop.body.stmts;
    if (body.len != 3 or poll.sleep != 1 or poll.count != 2 or index == 0) return null;
    const declared = declaredCount(statements[index - 1], poll.counter) orelse return null;
    if (poll.interval.kind != .duration) return null;
    const start = statements[index - 1].span.start;
    var rounds = declared;
    var end = statements[index].span.end;
    var condition = if (poll.down) blk: {
        // var N = ROUNDS; while N > 0 { return when C; sleep; N -= 1 }; FAIL
        if (loop.cond.kind != .binary) return null;
        const test_ = loop.cond.kind.binary;
        if (test_.op != .gt or !isName(test_.lhs, poll.counter) or integer(test_.rhs) != 0) return null;
        const first = body[0];
        if (first.kind != .@"if" or !guarded(first)) return null;
        const inner = first.kind.@"if";
        if (inner.then.stmts[0].kind != .@"return" or inner.then.stmts[0].kind.@"return" != null) return null;
        if (!std.mem.eql(u8, std.mem.trim(u8, source.text[first.span.start..inner.cond.span.start], " \t"), "return when")) return null;
        if (index + 1 >= statements.len or !statementFails(statements[index + 1])) return null;
        end = statements[index + 1].span.end;
        break :blk inner.cond;
    } else blk: {
        // var N = 0; while ! C { if N >= ROUNDS { FAIL }; sleep; N += 1 }
        if (declared != 0 or loop.cond.kind != .unary or loop.cond.kind.unary.op != .not) return null;
        const first = body[0];
        if (first.kind != .@"if" or guarded(first)) return null;
        const branch = first.kind.@"if";
        if (branch.otherwise != null or branch.cond.kind != .binary) return null;
        const test_ = branch.cond.kind.binary;
        if (test_.op != .ge or !isName(test_.lhs, poll.counter)) return null;
        if (branch.then.stmts.len != 1 or !statementFails(branch.then.stmts[0])) return null;
        rounds = integer(test_.rhs) orelse return null;
        break :blk loop.cond.kind.unary.operand;
    };
    while (condition.kind == .paren) condition = condition.kind.paren;
    end = start + @as(u32, @intCast(std.mem.trimEnd(u8, source.text[start..end], " \t\r\n").len));
    // The limit is the interval that many times, in the interval's unit.
    const interval = source.slice(poll.interval.span);
    const digits = std.mem.indexOfNone(u8, interval, "0123456789") orelse interval.len;
    const amount = std.fmt.parseInt(u64, interval[0..digits], 10) catch return null;
    const limit = std.math.mul(u64, amount, std.math.cast(u64, rounds) orelse return null) catch return null;
    const span: Span = .{ .start = start, .end = end };
    // A comment in the loop would be dropped, and the count must not be read
    // by anything the rewrite keeps.
    if (std.mem.indexOfScalar(u8, source.slice(span), '#') != null) return null;
    const waited = source.slice(condition.span);
    const last = statements[statements.len - 1].span.end;
    if (mentions(waited, poll.counter) or (last > end and mentions(source.text[end..last], poll.counter))) return null;
    const line = if (std.mem.lastIndexOfScalar(u8, source.text[0..start], '\n')) |newline| newline + 1 else 0;
    const before = source.text[line..start];
    const indent = before[0 .. before.len - std.mem.trimStart(u8, before, " \t").len];
    return .{ .span = span, .text = try std.fmt.allocPrint(arena, "wait until {s} within {d}{s} every {s}{s}{s}{s}", .{
        waited, limit, interval[digits..], interval, if (poll.down) "\n" else "", if (poll.down) indent else "", if (poll.down) "return" else "",
    }) };
}

/// The integer that `var NAME = INT` declares.
fn declaredCount(stmt: *const ast.Stmt, name: []const u8) ?i64 {
    if (stmt.kind != .let) return null;
    const binding = stmt.kind.let;
    if (!binding.mutable or !std.mem.eql(u8, binding.name orelse return null, name)) return null;
    return integer(binding.value);
}

/// Whether `text` holds `name` as a whole word.
fn mentions(text: []const u8, name: []const u8) bool {
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, text, at, name)) |start| : (at = start + 1) {
        const end = start + name.len;
        if ((start == 0 or !isWord(text[start - 1])) and (end == text.len or !isWord(text[end]))) return true;
    }
    return false;
}

fn isWord(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_';
}
