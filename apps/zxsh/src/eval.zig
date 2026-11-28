//! Executes a verified indexed program. Decoding trusts the invariants
//! `verify` established; nothing here re-checks operand ranges or types.

const std = @import("std");
const process = @import("process");
const diag = @import("diag.zig");
const textdiff = @import("textdiff.zig");
const ir = @import("ir.zig");
const Source = @import("source.zig").Source;

/// Open calls allowed beyond the script itself, as in XSH.
pub const max_call_depth = 100_000;
/// How many innermost callers a stack-overflow report names.
const overflow_path_calls = 5;

pub const Host = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    out: *std.Io.Writer,
    err: *std.Io.Writer,
    /// The interpreter's own path, reported in every runtime failure.
    executable: []const u8,
    args: []const []const u8,
    source: Source,
};

const Slot = union {
    int: i64,
    boolean: bool,
    str: []const u8,
    list: []const []const u8,
};

const Frame = struct {
    func: u32,
    /// Offset of this frame's slots in the machine's value stack.
    base: u32,
    pc: u32,
    /// Caller slot receiving the return value, or `ir.none`.
    ret_slot: u32,
    /// Span index of the call that created this frame.
    call_span: u32,
};

const Failure = union(enum) {
    arithmetic: struct { kind: enum { division_by_zero, overflow }, span: u32 },
    exit_status: struct { code: []const u8, span: u32 },
    type_error: struct { message: u32, span: u32 },
    assertion: struct { info: u32, span: u32 },
    command: struct { kind: Command, argv: []const []const u8, span: u32 },
    stack_overflow: struct { span: u32, callee: u32 },
    /// A function read a global whose initializer has not run.
    uninitialized: struct { global: u32, span: u32 },
    index: struct { index: i64, span: u32 },
    main_arity: struct { span: u32 },

    const Command = union(enum) {
        exited: u32,
        signal: u8,
        not_found,
        spawn: anyerror,
    };
};

pub const Error = error{ OutOfMemory, WriteFailed };

/// Runs the program and returns the script's exit status.
pub fn run(arena: std.mem.Allocator, host: Host, p: ir.Program) Error!u8 {
    var m: Machine = .{ .arena = arena, .host = host, .p = p };
    defer m.frames.deinit(host.gpa);
    defer m.stack.deinit(host.gpa);
    const status = m.execute() catch |err| switch (err) {
        error.Failed => {
            try m.report();
            return 3;
        },
        else => |e| return e,
    };
    try host.out.flush();
    try host.err.flush();
    return status;
}

const Machine = struct {
    arena: std.mem.Allocator,
    host: Host,
    p: ir.Program,
    globals: []Slot = &.{},
    /// Whether each global's initializer has run.
    initialized: []bool = &.{},
    frames: std.ArrayList(Frame) = .empty,
    stack: std.ArrayList(Slot) = .empty,
    failure: ?Failure = null,

    fn newFrame(self: *Machine, func: u32, ret_slot: u32, call_span: u32) Error!void {
        const f = self.p.functions[func];
        const base: u32 = @intCast(self.stack.items.len);
        _ = try self.stack.addManyAsSlice(self.host.gpa, f.slots.len);
        try self.frames.append(self.host.gpa, .{ .func = func, .base = base, .pc = 0, .ret_slot = ret_slot, .call_span = call_span });
    }

    fn slotsOf(self: *Machine, frame: Frame) []Slot {
        return self.stack.items[frame.base..][0..self.p.functions[frame.func].slots.len];
    }

    fn fail(self: *Machine, failure: Failure) error{Failed} {
        self.failure = failure;
        return error.Failed;
    }

    fn execute(self: *Machine) (Error || error{Failed})!u8 {
        self.globals = try self.arena.alloc(Slot, self.p.global_types.len);
        self.initialized = try self.arena.alloc(bool, self.p.global_types.len);
        @memset(self.initialized, false);
        self.globals[0] = .{ .list = self.host.args };
        self.initialized[0] = true;
        try self.newFrame(0, ir.none, ir.none);
        while (true) {
            const frame = &self.frames.items[self.frames.items.len - 1];
            const f = self.p.functions[frame.func];
            const inst = self.p.code[f.code.start + frame.pc];
            frame.pc += 1;
            const s = self.slotsOf(frame.*);
            switch (inst.op) {
                .const_int => s[inst.a] = .{ .int = self.p.ints[inst.b] },
                .const_str => s[inst.a] = .{ .str = self.p.strings[inst.b] },
                .const_bool => s[inst.a] = .{ .boolean = inst.b == 1 },
                .copy => s[inst.a] = s[inst.b],
                .load_global => {
                    // Calls check their captures, so this holds unless the
                    // entry reads a global out of order.
                    if (!self.initialized[inst.b]) return self.fail(.{ .uninitialized = .{ .global = inst.b, .span = inst.span } });
                    s[inst.a] = self.globals[inst.b];
                },
                .store_global => {
                    self.globals[inst.a] = s[inst.b];
                    self.initialized[inst.a] = true;
                },
                .add, .sub, .mul, .div, .rem => {
                    const lhs = s[inst.b].int;
                    const rhs = s[inst.c].int;
                    const result = switch (inst.op) {
                        .add => std.math.add(i64, lhs, rhs),
                        .sub => std.math.sub(i64, lhs, rhs),
                        .mul => std.math.mul(i64, lhs, rhs),
                        .div => if (rhs == 0) error.DivisionByZero else std.math.divTrunc(i64, lhs, rhs),
                        // `%` truncates toward zero like `/`, and overflows
                        // exactly where `/` would.
                        .rem => if (rhs == 0) error.DivisionByZero else if (lhs == std.math.minInt(i64) and rhs == -1) error.Overflow else @as(i64, @rem(lhs, rhs)),
                        else => unreachable,
                    } catch |err| return self.fail(.{ .arithmetic = .{
                        .kind = if (err == error.DivisionByZero) .division_by_zero else .overflow,
                        .span = inst.span,
                    } });
                    s[inst.a] = .{ .int = result };
                },
                .neg => s[inst.a] = .{ .int = std.math.negate(s[inst.b].int) catch
                    return self.fail(.{ .arithmetic = .{ .kind = .overflow, .span = inst.span } }) },
                .inc => s[inst.a] = .{ .int = std.math.add(i64, s[inst.b].int, 1) catch
                    return self.fail(.{ .arithmetic = .{ .kind = .overflow, .span = inst.span } }) },
                .concat => s[inst.a] = .{ .str = try std.mem.concat(self.arena, u8, &.{ s[inst.b].str, s[inst.c].str }) },
                .not => s[inst.a] = .{ .boolean = !s[inst.b].boolean },
                .eq, .ne => {
                    const same = self.equal(frame.*, inst.b, inst.c);
                    s[inst.a] = .{ .boolean = if (inst.op == .eq) same else !same };
                },
                .lt, .le, .gt, .ge => {
                    const ordering = self.order(frame.*, inst.b, inst.c);
                    s[inst.a] = .{ .boolean = switch (inst.op) {
                        .lt => ordering == .lt,
                        .le => ordering != .gt,
                        .gt => ordering == .gt,
                        .ge => ordering != .lt,
                        else => unreachable,
                    } };
                },
                .display => s[inst.a] = .{ .str = try self.display(frame.*, inst.b) },
                .jump => frame.pc = inst.a,
                .branch => frame.pc = if (s[inst.a].boolean) inst.b else inst.c,
                .call => {
                    if (self.frames.items.len - 1 >= max_call_depth) {
                        return self.fail(.{ .stack_overflow = .{ .span = inst.span, .callee = inst.b } });
                    }
                    const callee_info = self.p.functions[inst.b];
                    for (self.p.captures[callee_info.captures.start..][0..callee_info.captures.len]) |g| {
                        if (!self.initialized[g]) return self.fail(.{ .uninitialized = .{ .global = g, .span = inst.span } });
                    }
                    const caller = frame.*;
                    try self.newFrame(inst.b, inst.a, inst.span);
                    const callee = self.frames.items[self.frames.items.len - 1];
                    const from = self.slotsOf(caller);
                    const to = self.slotsOf(callee);
                    for (self.operands(inst.c), 0..) |arg, i| to[i] = from[arg];
                },
                .ret => {
                    const finished = self.frames.pop().?;
                    const value = if (inst.a != ir.none) self.slotsOf(finished)[inst.a] else undefined;
                    self.stack.shrinkRetainingCapacity(finished.base);
                    const caller = self.frames.items[self.frames.items.len - 1];
                    if (finished.ret_slot != ir.none) self.slotsOf(caller)[finished.ret_slot] = value;
                },
                .print => {
                    const w = if (inst.a == 0) self.host.out else self.host.err;
                    for (self.operands(inst.b), 0..) |arg, i| {
                        if (i != 0) try w.writeByte(' ');
                        try w.writeAll(s[arg].str);
                    }
                    try w.writeByte('\n');
                },
                .run => try self.runCommand(s, inst),
                .assert => return self.fail(.{ .assertion = .{ .info = inst.b, .span = inst.span } }),
                .type_error => return self.fail(.{ .type_error = .{ .message = inst.b, .span = inst.span } }),
                .exit => return self.exitStatus(s[inst.a].int, "runtime.error", inst.span),
                .halt => {
                    if (inst.a == ir.none) return 0;
                    return self.exitStatus(s[inst.a].int, "runtime.exit-status", inst.span);
                },
                .list_len => s[inst.a] = .{ .int = @intCast(s[inst.b].list.len) },
                .list_get => {
                    const list = s[inst.b].list;
                    const index = s[inst.c].int;
                    if (index < 0 or index >= list.len) return self.fail(.{ .index = .{ .index = index, .span = inst.span } });
                    s[inst.a] = .{ .str = list[@intCast(index)] };
                },
                .main_arity => if (s[inst.a].list.len != inst.b) return self.fail(.{ .main_arity = .{ .span = inst.span } }),
            }
        }
    }

    fn exitStatus(self: *Machine, status: i64, code: []const u8, span: u32) error{Failed}!u8 {
        if (status < 0 or status > 255) return self.fail(.{ .exit_status = .{ .code = code, .span = span } });
        return @intCast(status);
    }

    fn operands(self: *Machine, index: u32) []const u32 {
        const count = self.p.extra[index];
        return self.p.extra[index + 1 ..][0..count];
    }

    fn slotType(self: *Machine, frame: Frame, slot: u32) ir.Type {
        const f = self.p.functions[frame.func];
        return self.p.slot_types[f.slots.start + slot];
    }

    fn equal(self: *Machine, frame: Frame, a: u32, b: u32) bool {
        const s = self.slotsOf(frame);
        return switch (self.slotType(frame, a)) {
            .int => s[a].int == s[b].int,
            .bool => s[a].boolean == s[b].boolean,
            .str => std.mem.eql(u8, s[a].str, s[b].str),
            .unit, .list_str => unreachable,
        };
    }

    fn order(self: *Machine, frame: Frame, a: u32, b: u32) std.math.Order {
        const s = self.slotsOf(frame);
        return switch (self.slotType(frame, a)) {
            .int => std.math.order(s[a].int, s[b].int),
            .str => std.mem.order(u8, s[a].str, s[b].str),
            else => unreachable,
        };
    }

    fn display(self: *Machine, frame: Frame, slot: u32) Error![]const u8 {
        const v = self.slotsOf(frame)[slot];
        return switch (self.slotType(frame, slot)) {
            .int => std.fmt.allocPrint(self.arena, "{d}", .{v.int}),
            .bool => if (v.boolean) "true" else "false",
            .str => v.str,
            .unit, .list_str => unreachable,
        };
    }

    /// The value as an assertion report shows it: strings quoted.
    fn debug(self: *Machine, frame: Frame, slot: u32) Error![]const u8 {
        if (self.slotType(frame, slot) != .str) return self.display(frame, slot);
        var out: std.Io.Writer.Allocating = .init(self.arena);
        const w = &out.writer;
        try w.writeByte('"');
        for (self.slotsOf(frame)[slot].str) |c| switch (c) {
            '"' => try w.writeAll("\\\""),
            '\\' => try w.writeAll("\\\\"),
            '\n' => try w.writeAll("\\n"),
            '\r' => try w.writeAll("\\r"),
            '\t' => try w.writeAll("\\t"),
            else => try w.writeByte(c),
        };
        try w.writeByte('"');
        return out.written();
    }

    fn runCommand(self: *Machine, s: []const Slot, inst: ir.Inst) (Error || error{Failed})!void {
        const args = self.operands(inst.a);
        const argv = try self.arena.alloc([]const u8, args.len);
        for (args, argv) |slot, *arg| arg.* = s[slot].str;
        try self.host.out.flush();
        try self.host.err.flush();
        var child = process.Child.spawn(self.host.gpa, self.host.io, .{
            .argv = argv,
            .stdin = .inherit,
            .stdout = .inherit,
            .stderr = .inherit,
            // The child stays in the script's process group, so a terminal
            // interrupt reaches both instead of orphaning the child.
            .process_group = .inherited,
        }) catch |err| return self.fail(.{ .command = .{
            .kind = if (err == error.FileNotFound) .not_found else .{ .spawn = err },
            .argv = argv,
            .span = inst.span,
        } });
        defer child.deinit(self.host.io);
        const term = (child.wait(self.host.io, .none) catch |err| return self.fail(.{ .command = .{
            .kind = .{ .spawn = err },
            .argv = argv,
            .span = inst.span,
        } })) orelse unreachable;
        switch (term) {
            .exited => |code| if (code != 0) return self.fail(.{ .command = .{ .kind = .{ .exited = code }, .argv = argv, .span = inst.span } }),
            .signal, .stopped => |signal| return self.fail(.{ .command = .{ .kind = .{ .signal = signal }, .argv = argv, .span = inst.span } }),
        }
    }

    fn report(self: *Machine) Error!void {
        const out = self.host.out;
        const w = self.host.err;
        try out.flush();
        const source = self.host.source;
        const failure = self.failure.?;
        var call_path = false;
        var span: u32 = undefined;
        switch (failure) {
            .arithmetic => |a| {
                const message = if (a.kind == .division_by_zero) "division by zero" else "integer overflow";
                const kind = if (a.kind == .division_by_zero) "division-by-zero" else "integer-overflow";
                try diag.render(w, source, .{ .code = "runtime.error", .message = message, .span = self.p.spans[a.span], .label = "" });
                try w.print("err: {s}: {s}\n", .{ kind, message });
                span = a.span;
            },
            .exit_status => |e| {
                const message = "script exit status must be an integer from 0 to 255";
                try diag.render(w, source, .{ .code = e.code, .message = message, .span = self.p.spans[e.span], .label = "" });
                try w.print("err: exit-status: {s}\n", .{message});
                span = e.span;
            },
            .type_error => |t| {
                const message = self.p.strings[t.message];
                try diag.render(w, source, .{ .code = "runtime.error", .message = message, .span = self.p.spans[t.span], .label = "" });
                try w.print("err: type-error: {s}\n", .{message});
                span = t.span;
            },
            .uninitialized => |u| {
                const message = try std.fmt.allocPrint(self.arena, "unknown captured name `{s}`", .{self.p.global_names[u.global]});
                try diag.render(w, source, .{ .code = "runtime.error", .message = message, .span = self.p.spans[u.span], .label = "" });
                try w.print("err: unknown-name: {s}\n", .{message});
                span = u.span;
            },
            .index => |x| {
                try w.print("err: index-out-of-bounds: list index {d} is out of bounds\n", .{x.index});
                span = x.span;
                call_path = true;
            },
            .main_arity => |m| {
                const message = "proc main could not run in the compact runtime";
                try diag.render(w, source, .{ .code = "runtime.compact-unsupported-main", .message = message, .span = self.p.spans[m.span], .label = "" });
                try w.print("err: compact-unsupported-main: {s}\n", .{message});
                span = m.span;
            },
            .stack_overflow => |o| {
                var text: std.Io.Writer.Allocating = .init(self.arena);
                try text.writer.print("more than {d} calls are open; the innermost are ", .{max_call_depth});
                const open = self.frames.items[1..];
                for (open[open.len - @min(open.len, overflow_path_calls) ..]) |frame| {
                    try text.writer.print("{s} -> ", .{self.p.functions[frame.func].name});
                }
                try text.writer.writeAll(self.p.functions[o.callee].name);
                const message = text.written();
                try diag.render(w, source, .{ .code = "runtime.error", .message = message, .span = self.p.spans[o.span], .label = "" });
                try w.print("err: stack-overflow: {s}\n", .{message});
                span = o.span;
            },
            .assertion => |a| {
                const info = self.p.assertions[a.info];
                const frame = self.frames.items[self.frames.items.len - 1];
                const text = self.p.strings[info.text];
                try w.print("err: AssertionError.Failed: assertion failed: {s}", .{text[0..scalarPrefix(text, 512)]});
                if (info.message != ir.none) {
                    try w.print(": {s}", .{self.slotsOf(frame)[info.message].str});
                } else if (info.left == ir.none) {
                    try w.writeAll(": evaluated to false");
                }
                try w.writeByte('\n');
                if (info.left != ir.none) {
                    try w.print("left: {s}\nright: {s}\n", .{ try self.debug(frame, info.left), try self.debug(frame, info.right) });
                    if (self.slotType(frame, info.left) == .str) {
                        const left = self.slotsOf(frame)[info.left].str;
                        const right = self.slotsOf(frame)[info.right].str;
                        if (!std.mem.eql(u8, left, right) and left.len <= 4096 and right.len <= 4096 and
                            (std.mem.indexOfScalar(u8, left, '\n') != null or std.mem.indexOfScalar(u8, right, '\n') != null))
                        {
                            try w.writeAll("diff:\n");
                            try textdiff.write(self.arena, w, left, right);
                            try w.writeByte('\n');
                        }
                    }
                }
                span = a.span;
                call_path = true;
            },
            .command => |c| {
                const name = c.argv[0];
                switch (c.kind) {
                    .exited => |code| try w.print("err: `{s}` exited {d}\n", .{ name, code }),
                    .signal => |signal| try w.print("err: signal: `{s}` was terminated by signal {d}\n", .{ name, signal }),
                    .not_found => try w.print("err: not-found: `{s}` failed to execute: executable not found\n", .{name}),
                    .spawn => |err| try w.print("err: spawn: `{s}` failed to execute: {s}\n", .{ name, @errorName(err) }),
                }
                const cwd = std.process.currentPathAlloc(self.host.io, self.arena) catch "";
                try w.print("cwd: {s}\nargv: ", .{cwd});
                for (c.argv, 0..) |arg, i| {
                    if (i != 0) try w.writeByte(' ');
                    try writeQuoted(w, arg);
                }
                try w.writeByte('\n');
                span = c.span;
                call_path = true;
            },
        }
        try w.print("executable: {s}\nat ", .{self.host.executable});
        try diag.writeRange(w, source, self.p.spans[span]);
        try w.writeByte('\n');
        if (call_path) {
            var listed: u32 = 0;
            for (self.frames.items[1..]) |frame| {
                const f = self.p.functions[frame.func];
                if (f.kind != .proc) continue;
                if (listed == 0) try w.writeAll("call path:\n");
                listed += 1;
                try w.print("  {d}. proc {s} at ", .{ listed, f.name });
                try diag.writeRange(w, source, self.p.spans[frame.call_span]);
                try w.writeByte('\n');
            }
        }
        try w.flush();
    }
};

/// The byte length of the first `limit` Unicode scalars of `text`.
fn scalarPrefix(text: []const u8, limit: usize) usize {
    var count: usize = 0;
    for (text, 0..) |byte, i| {
        if (byte & 0xC0 != 0x80) {
            if (count == limit) return i;
            count += 1;
        }
    }
    return text.len;
}

/// Shell-quotes one argument for the `argv:` line of a command failure.
fn writeQuoted(w: *std.Io.Writer, arg: []const u8) std.Io.Writer.Error!void {
    const safe = arg.len != 0 and for (arg) |c| {
        if (!(std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, "@%+=:,./_-", c) != null)) break false;
    } else true;
    if (safe) return w.writeAll(arg);
    try w.writeByte('\'');
    for (arg) |c| {
        if (c == '\'') try w.writeAll("'\"'\"'") else try w.writeByte(c);
    }
    try w.writeByte('\'');
}
