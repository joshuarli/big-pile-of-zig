const std = @import("std");
const zxsh = @import("zxsh.zig");
const ir = zxsh.ir;
const verify = zxsh.verify;

const testing = std.testing;

const sample =
    \\pure add(a: Int, b: Int) -> Int {
    \\  return a + b
    \\}
    \\proc greet(name: Str) {
    \\  print "hi" $name
    \\}
    \\var total = 0
    \\while total < 3 {
    \\  total += 1
    \\}
    \\assert add(total, 1) == 4, "sum"
    \\greet("x")
    \\for arg in args {
    \\  print $arg
    \\}
    \\
;

fn prepared(arena: std.mem.Allocator, text: []const u8) !ir.Program {
    return switch (try zxsh.prepare(arena, "t.xsh", text)) {
        .program => |p| p.ir,
        .rejected => |r| {
            for (r.diagnostics) |d| std.debug.print("unexpected diagnostic {s}: {s}\n", .{ d.code, d.message });
            return error.TestUnexpectedResult;
        },
    };
}

const Mutable = struct {
    functions: []ir.Function,
    code: []ir.Inst,
    slot_types: []ir.Type,
    extra: []u32,
    assertions: []ir.Assertion,
    base: ir.Program,

    fn init(arena: std.mem.Allocator, p: ir.Program) !Mutable {
        return .{
            .functions = try arena.dupe(ir.Function, p.functions),
            .code = try arena.dupe(ir.Inst, p.code),
            .slot_types = try arena.dupe(ir.Type, p.slot_types),
            .extra = try arena.dupe(u32, p.extra),
            .assertions = try arena.dupe(ir.Assertion, p.assertions),
            .base = p,
        };
    }

    fn program(self: Mutable) ir.Program {
        var p = self.base;
        p.functions = self.functions;
        p.code = self.code;
        p.slot_types = self.slot_types;
        p.extra = self.extra;
        p.assertions = self.assertions;
        return p;
    }

    /// The absolute index of the first instruction with `op` in function `f`.
    fn find(self: Mutable, f: u32, op: ir.Op) usize {
        const range = self.functions[f].code;
        for (self.code[range.start..range.end()], range.start..) |inst, i| {
            if (inst.op == op) return i;
        }
        @panic("instruction not found");
    }
};

fn expectRejected(arena: std.mem.Allocator, p: ir.Program, reason: []const u8) !void {
    switch (try verify.verify(arena, p)) {
        .ok => {
            std.debug.print("verifier accepted a program that should fail with: {s}\n", .{reason});
            return error.TestUnexpectedResult;
        },
        .failed => |f| {
            if (std.mem.indexOf(u8, f.reason, reason) == null) {
                std.debug.print("expected reason containing '{s}', got '{s}'\n", .{ reason, f.reason });
                return error.TestUnexpectedResult;
            }
        },
    }
}

test "a lowered program verifies" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, sample);
    try testing.expectEqual(verify.Result.ok, try verify.verify(arena, p));
}

test "the verifier rejects malformed indexed programs before execution" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, sample);
    // Function 1 is `add`, function 2 is `greet`.
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(1, .add)].b = m.functions[1].slots.len;
        try expectRejected(arena, m.program(), "arithmetic on non-Int slots");
    }
    {
        var m = try Mutable.init(arena, p);
        // The entry's `print $arg` comes after the loop, so the Int read by
        // `total < 3` is written on every path to it.
        const int_slot = m.code[m.find(0, .lt)].b;
        const operands = m.code[m.find(0, .print)].b;
        m.extra[operands + 1] = int_slot;
        try expectRejected(arena, m.program(), "print argument is not Str");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(0, .jump)].a = m.functions[0].code.len + 3;
        try expectRejected(arena, m.program(), "jump target out of bounds");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(0, .branch)].c = m.functions[0].code.len;
        try expectRejected(arena, m.program(), "branch target out of bounds");
    }
    {
        var m = try Mutable.init(arena, p);
        const ret = m.find(1, .ret);
        m.code[ret] = .{ .op = .copy, .a = m.code[ret].a, .b = m.code[ret].a };
        try expectRejected(arena, m.program(), "control falls off the end");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(0, .call)].b = 0;
        try expectRejected(arena, m.program(), "not a callable function");
    }
    {
        var m = try Mutable.init(arena, p);
        const call = m.find(0, .call);
        m.extra[m.code[call].c] -= 1;
        try expectRejected(arena, m.program(), "call arity does not match");
    }
    {
        var m = try Mutable.init(arena, p);
        const call = m.find(0, .call);
        m.code[call].c = @intCast(m.extra.len);
        try expectRejected(arena, m.program(), "call operands out of bounds");
    }
    {
        var m = try Mutable.init(arena, p);
        m.functions[2].kind = .pure;
        try expectRejected(arena, m.program(), "a pure function prints");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(1, .add)].span = ir.none;
        try expectRejected(arena, m.program(), "fallible instruction has no span");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(0, .assert)].b = @intCast(m.assertions.len);
        try expectRejected(arena, m.program(), "bad assert");
    }
    {
        var m = try Mutable.init(arena, p);
        m.functions[1].code.start += 1;
        try expectRejected(arena, m.program(), "do not partition");
    }
    {
        var m = try Mutable.init(arena, p);
        m.functions[0].kind = .proc;
        try expectRejected(arena, m.program(), "not a parameterless entry");
    }
    {
        // Reading the add's own destination reads a slot no path has
        // written yet.
        var m = try Mutable.init(arena, p);
        const add = m.find(1, .add);
        m.code[add].c = m.code[add].a;
        try expectRejected(arena, m.program(), "read before it is written");
    }
}

test "an invalid later declaration rejects the whole program before any effect" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text =
        \\print "before"
        \\run touch marker
        \\pure bad() -> Int {
        \\  return "s"
        \\}
        \\
    ;
    switch (try zxsh.prepare(arena, "t.xsh", text)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("check.type-mismatch", r.diagnostics[0].code);
        },
    }
}

test "every syntax error is reported, not only the first" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    switch (try zxsh.prepare(arena, "t.xsh", "let = 1\nproc p() {\n  let = 2\n}\nlet = 3\n")) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| try testing.expectEqual(@as(usize, 3), r.diagnostics.len),
    }
}

test "unsupported syntax is refused as unsupported, never reinterpreted" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = [_][]const u8{
        "let xs = [1, 2]\n",
        "match 1 {\n}\n",
        "let p = p\"/tmp\"\n",
        "run.text ls\n",
        "print @args\n",
        "let x = 1.5\n",
        "let v = Ok(1)\n",
    };
    for (cases) |text| {
        switch (try zxsh.prepare(arena, "t.xsh", text)) {
            .program => {
                std.debug.print("accepted unsupported source: {s}\n", .{text});
                return error.TestUnexpectedResult;
            },
            .rejected => |r| try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code),
        }
    }
}

test "a stray closing brace is reported once per brace and parsing continues" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    switch (try zxsh.prepare(arena, "t.xsh", "print \"a\"\n}\n}\nlet = 1\n")) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 3), r.diagnostics.len);
            try testing.expectEqualStrings("parse.expected-expression", r.diagnostics[0].code);
            try testing.expectEqualStrings("parse.expected-expression", r.diagnostics[1].code);
            try testing.expectEqualStrings("parse.expected-ident", r.diagnostics[2].code);
        },
    }
}
