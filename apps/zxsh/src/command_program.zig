//! The part of a verified program that one invocation can run, for the prepared cache. A script
//! with several `cli main` commands runs one of them, and most reach little of what it imports.
//! The part is a program of its own: whoever loads it verifies it like any other.

const std = @import("std");
const ir = @import("ir.zig");

/// `program` without the other commands' calls and without the functions that `selected` cannot
/// reach, or null when it has no commands. The tables that instructions index stay whole, so only
/// function numbers, and the positions of functions' code and slots, change.
pub fn command(arena: std.mem.Allocator, program: ir.Program, selected: u32) error{OutOfMemory}!?ir.Program {
    if (program.requiresModuleOrigins() or program.cli == null or selected >= program.cli_entries.len or program.exports.len != 0) return null;
    const entry = program.functions[0];
    const entry_code = try arena.dupe(ir.Inst, program.code[entry.code.start..entry.code.end()]);
    if (!skipOtherCommands(entry_code, selected)) return null;

    // Each kept function's old number, in order, and every function's new one.
    var kept: std.ArrayList(u32) = .empty;
    const numbers = try arena.alloc(u32, program.functions.len);
    @memset(numbers, ir.none);
    numbers[0] = 0;
    try kept.append(arena, 0);
    var next: usize = 0;
    while (next < kept.items.len) : (next += 1) {
        const function = program.functions[kept.items[next]];
        const code = if (next == 0) entry_code else program.code[function.code.start..function.code.end()];
        for (code) |inst| if (functionNamed(inst)) |target| try keep(arena, &kept, numbers, target);
        if (function.call_entrypoints) |range| {
            for (program.extra[range.start..range.end()]) |target| try keep(arena, &kept, numbers, target);
        }
    }

    // Trace stages are found by walking functions and stages together, so both keep their order.
    std.mem.sort(u32, kept.items, {}, std.sort.asc(u32));
    for (kept.items, 0..) |old, new| numbers[old] = @intCast(new);

    const functions = try arena.alloc(ir.Function, kept.items.len);
    const extra = try arena.dupe(u32, program.extra);
    var code: std.ArrayList(ir.Inst) = .empty;
    var slot_types: std.ArrayList(ir.Type) = .empty;
    var stages: std.ArrayList(ir.TraceStage) = .empty;
    var next_stage: usize = 0;
    for (kept.items, functions) |old, *function| {
        const original = program.functions[old];
        function.* = original;
        function.slots = .{ .start = @intCast(slot_types.items.len), .len = original.slots.len };
        try slot_types.appendSlice(arena, program.slot_types[original.slots.start..original.slots.end()]);
        function.code = .{ .start = @intCast(code.items.len), .len = original.code.len };
        try code.appendSlice(arena, if (old == 0) entry_code else program.code[original.code.start..original.code.end()]);
        for (code.items[function.code.start..]) |*inst| if (functionNamed(inst.*)) |target| nameFunction(inst, numbers[target]);
        if (original.call_entrypoints) |range| {
            for (program.extra[range.start..range.end()], extra[range.start..range.end()]) |target, *number| number.* = numbers[target];
        }
        while (next_stage < program.trace_stages.len and program.trace_stages[next_stage].start < original.code.end()) : (next_stage += 1) {
            const stage = program.trace_stages[next_stage];
            if (stage.start < original.code.start) continue;
            // A command that was skipped can have a pipeline in a parameter's default.
            if (old == 0 and !std.meta.eql(entry_code[stage.start], program.code[stage.start])) continue;
            try stages.append(arena, moveStage(stage, original.code.start, function.code.start));
        }
    }

    var part = program;
    part.functions = functions;
    part.code = code.items;
    part.slot_types = slot_types.items;
    part.extra = extra;
    part.trace_stages = stages.items;
    return part;
}

/// Whether the entry of `program` still runs the command `selected`.
pub fn runs(program: ir.Program, selected: u32) bool {
    const code = program.functions[0].code;
    for (program.code[code.start..code.end()]) |inst| {
        if (inst.op == .cli_selected and inst.b == selected) return true;
    }
    return false;
}

/// A program that only answers which command the arguments select, and never runs one.
pub fn interface(arena: std.mem.Allocator, program: ir.Program) error{OutOfMemory}!?ir.Program {
    if (program.requiresModuleOrigins() or program.cli == null) return null;
    const functions = try arena.dupe(ir.Function, &.{.{ .name = program.functions[0].name, .kind = .entry, .params = 0, .ret = .unit, .slots = .{ .start = 0, .len = 0 }, .code = .{ .start = 0, .len = 1 } }});
    return .{
        .cli = program.cli,
        .cli_entries = program.cli_entries,
        .cli_description = program.cli_description,
        .cli_name = program.cli_name,
        .cli_help = program.cli_help,
        .types = program.types,
        .module_contracts = program.module_contracts,
        .functions = functions,
        .code = try arena.dupe(ir.Inst, &.{.{ .op = .halt, .a = ir.none }}),
        .slot_types = &.{},
        .global_types = program.global_types,
        .global_names = program.global_names,
        .ints = &.{},
        .strings = &.{},
        .extra = &.{},
        .captures = &.{},
        .spans = &.{},
        .assertions = &.{},
    };
}

/// Replaces the block that runs each other command, as lowering emits it: whether the command is
/// selected, a branch on that, and the call. Positions in the function stay as they are.
fn skipOtherCommands(code: []ir.Inst, selected: u32) bool {
    var found = false;
    var at: usize = 0;
    while (at < code.len) {
        if (code[at].op != .cli_selected) {
            at += 1;
            continue;
        }
        if (at + 1 == code.len) return false;
        const branch = code[at + 1];
        if (branch.op != .branch or branch.a != code[at].a or branch.b != at + 2 or branch.c <= branch.b or branch.c >= code.len) return false;
        if (code[at].b == selected) found = true else @memset(code[at..branch.c], .{ .op = .jump, .a = branch.c });
        at = branch.c;
    }
    return found;
}

fn keep(arena: std.mem.Allocator, kept: *std.ArrayList(u32), numbers: []u32, function: u32) error{OutOfMemory}!void {
    if (numbers[function] != ir.none) return;
    numbers[function] = 0;
    try kept.append(arena, function);
}

fn moveStage(stage: ir.TraceStage, from: u32, to: u32) ir.TraceStage {
    var moved = stage;
    moved.start = stage.start - from + to;
    moved.end = stage.end - from + to;
    if (stage.item != ir.none) moved.item = stage.item - from + to;
    if (stage.item_end != ir.none) moved.item_end = stage.item_end - from + to;
    if (stage.producer != ir.none) moved.producer = stage.producer - from + to;
    return moved;
}

/// The function an instruction names. Everything else that names one is in `call_entrypoints`
/// and, for programs loaded as modules, in the exports.
fn functionNamed(inst: ir.Inst) ?u32 {
    return switch (inst.op) {
        .call, .stream_open, .register_hook, .const_closed_callable, .const_pure_handle, .const_proc_handle, .const_function_ref => inst.b,
        .par_map => inst.d,
        else => null,
    };
}

fn nameFunction(inst: *ir.Inst, function: u32) void {
    if (inst.op == .par_map) inst.d = function else inst.b = function;
}

const testing = std.testing;

const test_words =
    \\##! Words.
    \\## The usage text.
    \\export const usage = "usage: tool"
    \\## Twice `n`.
    \\export pure twice(n: Int) -> Int { n * 2 }
    \\## Adds ten or `by`.
    \\export pure plus(n: Int = 1, by: Int = 10) -> Int { n + by }
    \\## Counts up.
    \\export stream upto(last: Int) -> Stream[Int] {
    \\  for n in range(1, last + 1) { yield n }
    \\}
    \\
;

const test_tool =
    \\use words
    \\type Render = pure(n: Int) -> Int
    \\on USR1 [io] { print "signal" }
    \\pure choose(callback = words.plus) -> Pure { callback }
    \\print "start"
    \\
    \\cli main(...rest: List[Str]) with { name: "tool", help: words.usage } {
    \\  print f"root {rest.len()}"
    \\}
    \\cli main add(a: Int, b: Int = 2) {
    \\  print f"{words.twice(a) + b}"
    \\}
    \\cli main count(last: Int) {
    \\  for n in words.upto(last) { print f"{n}" }
    \\  for n in [1, 2, 3] |> par-map { |n| words.twice(n) } { print f"{n}" }
    \\}
    \\cli main handles() {
    \\  let render: Render = words.twice
    \\  print f"{render(4)}"
    \\  let handle = choose()
    \\  print ${handle.call().require(Int)?}
    \\  print ${handle.call(5).require(Int)?}
    \\}
    \\cli main refuse(message: Str) {
    \\  let missing: Int? = null
    \\  assert missing != null, message
    \\}
    \\
;

const TestTool = struct {
    const zxsh = @import("zxsh.zig");

    arena: std.mem.Allocator,
    dir: std.Io.Dir,
    path: []const u8,
    env: std.process.Environ.Map,

    fn init(arena: std.mem.Allocator, dir: std.Io.Dir) !TestTool {
        try dir.writeFile(testing.io, .{ .sub_path = "words.xsh", .data = test_words });
        try dir.writeFile(testing.io, .{ .sub_path = "tool.xsh", .data = test_tool });
        const root = try dir.realPathFileAlloc(testing.io, ".", arena);
        var env: std.process.Environ.Map = .init(arena);
        try env.put("XSH_PREPARED_CACHE", "on");
        try env.put("XSH_PREPARED_CACHE_DIR", try std.fs.path.join(arena, &.{ root, "cache" }));
        return .{ .arena = arena, .dir = dir, .path = try std.fs.path.join(arena, &.{ root, "tool.xsh" }), .env = env };
    }

    /// What a run writes, and its status.
    fn run(self: *TestTool, args: []const []const u8, cached: bool) ![]const u8 {
        const off: std.process.Environ.Map = .init(self.arena);
        var out: std.Io.Writer.Allocating = .init(self.arena);
        var err: std.Io.Writer.Allocating = .init(self.arena);
        const status = try zxsh.runScript(.{
            .gpa = testing.allocator,
            .arena = self.arena,
            .io = testing.io,
            .out = &out.writer,
            .err = &err.writer,
            .path = self.path,
            .args = args,
            .env = if (cached) &self.env else &off,
        });
        return std.fmt.allocPrint(self.arena, "{d}\n{s}{s}", .{ status, out.written(), err.written() });
    }

    fn key(self: *TestTool) !zxsh.prepared_cache.Key {
        return zxsh.prepared_cache.buildKey(self.arena, testing.io, &self.env, self.path, test_tool).?;
    }

    fn part(self: *TestTool, name: []const u8) !?zxsh.prepared_cache.CachedEntry {
        const base = try self.key();
        return zxsh.prepared_cache.load(self.arena, try base.part(self.arena, name));
    }
};

test "each command runs the same from its part of a prepared program" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var tool: TestTool = try .init(arena, tmp.dir);
    const cases = [_]struct { []const []const u8, ?[]const u8 }{
        .{ &.{ "x", "y" }, "command-0" },
        .{ &.{ "add", "3" }, "command-1" },
        .{ &.{ "add", "3", "4" }, "command-1" },
        .{ &.{ "count", "2" }, "command-2" },
        .{ &.{"handles"}, "command-3" },
        .{ &.{ "refuse", "no" }, "command-4" },
        .{ &.{"--help"}, "interface" },
        .{ &.{ "add", "--help" }, "interface" },
        .{ &.{"add"}, "interface" },
        .{ &.{ "add", "many" }, "interface" },
    };
    for (cases) |case| {
        const args, const part = case;
        const expected = try tool.run(args, false);
        // The first run prepares or cuts the part, the second loads it.
        for (0..2) |_| try testing.expectEqualStrings(expected, try tool.run(args, true));
        try testing.expect(try tool.part(part.?) != null);
    }
    try testing.expectEqualStrings("0\nstart\n8\n11\n15\n", try tool.run(&.{"handles"}, true));

    const whole = zxshLoad(&tool) orelse return error.TestUnexpectedResult;
    const add = (try tool.part("command-1")).?;
    try testing.expect(add.program.functions.len < whole.program.functions.len);
    try testing.expectEqual(whole.program.strings.len, add.program.strings.len);
    try testing.expectEqual(whole.manifest.len, add.manifest.len);

    // Runs that load a part need no other file.
    try std.Io.Dir.cwd().deleteFile(testing.io, (try tool.key()).file_path);
    try testing.expectEqualStrings("0\nstart\n8\n", try tool.run(&.{ "add", "3" }, true));
    try testing.expect(zxshLoad(&tool) == null);
}

test "a part of a prepared program is refused when an input changes or it is another command's" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var tool: TestTool = try .init(arena, tmp.dir);
    const cache = TestTool.zxsh.prepared_cache;
    try testing.expectEqualStrings("0\nstart\n8\n", try tool.run(&.{ "add", "3" }, true));
    try testing.expectEqualStrings("0\nusage: tool\n", try tool.run(&.{"--help"}, true));

    // Another command's program under this command's key verifies, but its entry would do nothing.
    const whole = zxshLoad(&tool).?;
    const key = try tool.key();
    var other = whole;
    other.program = (try command(arena, whole.program, 2)).?;
    cache.write(arena, try key.part(arena, "command-1"), other);
    try testing.expect(!runs(other.program, 1));
    try testing.expectEqualStrings("0\nstart\n8\n", try tool.run(&.{ "add", "3" }, true));
    try testing.expect(runs((try tool.part("command-1")).?.program, 1));

    // An interface that picks a command the arguments do not select.
    try testing.expectEqualStrings("0\nstart\nroot 0\n", try tool.run(&.{}, true));
    var misleading = (try tool.part("interface")).?;
    misleading.program.cli_entries = misleading.program.cli_entries[0..1];
    misleading.program.cli = misleading.program.cli.?[0..1];
    const interface_key = try key.part(arena, "interface");
    cache.write(arena, interface_key, misleading);
    try testing.expectEqualStrings("0\nstart\n8\n", try tool.run(&.{ "add", "3" }, true));

    // An imported module is an input of every part, also of those that do not reach it.
    const changed = try std.mem.replaceOwned(u8, arena, test_words, "n * 2", "n * 3");
    const renamed = try std.mem.replaceOwned(u8, arena, changed, "usage: tool", "usage: changed");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "words.xsh", .data = renamed });
    try testing.expect(try tool.part("command-1") == null);
    try testing.expectEqualStrings("0\nusage: changed\n", try tool.run(&.{"--help"}, true));
    try testing.expectEqualStrings("0\nstart\n11\n", try tool.run(&.{ "add", "3" }, true));
    try testing.expectEqualStrings("0\nstart\n11\n", try tool.run(&.{ "add", "3" }, true));
}

fn zxshLoad(tool: *TestTool) ?TestTool.zxsh.prepared_cache.CachedEntry {
    return TestTool.zxsh.prepared_cache.load(tool.arena, tool.key() catch return null);
}
