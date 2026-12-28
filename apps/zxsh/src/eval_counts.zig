//! Diagnostic-only, entry-thread evaluator counters.
//! Enable the build with -Deval-counters=true, and select a separate output
//! file with ZXSH_EVAL_COUNTS_FILE. No timers or allocations occur in the
//! counted dispatch/ownership paths. Default builds compile these hooks out.
const std = @import("std");
const builtin = @import("builtin");
const options = @import("zxsh_options");
const ir = @import("ir.zig");

pub const enabled = if (@hasDecl(options, "eval_counters")) options.eval_counters else false;

pub const Event = enum {
    dispatch,
    singleton_list_reuse,
    list_new_fresh_attempt,
    list_new_fresh_success,
    new_list_attempt,
    new_list_object_success,
    new_list_initialization_success,
    new_list_requested_slots,
    new_list_initial_capacity,
    extend_calls,
    extend_requested_items,
    extend_cow_attempt,
    extend_cow_success,
    extend_capacity_grew,
    stop_point_queries,
    stop_signal_pending,
    worker_stop_queries,
    worker_present,
    deadline_check_calls,
    coverage_path,
    coverage_mark,
    trace_path,
};

pub const SlotOperation = enum { store_old, share, release };
pub const SlotClass = enum { nonref_slot, borrowed_text, owned_text, other_tag };

fn fields(comptime T: type) usize {
    return @typeInfo(T).@"enum".field_names.len;
}

pub const CountSet = struct {
    events: [fields(Event)]u64 = @splat(0),
    opcodes: [fields(ir.Op)]u64 = @splat(0),
    slots: [fields(SlotOperation)][fields(SlotClass)]u64 = @splat(@splat(0)),

    fn add(self: *CountSet, comptime e: Event, amount: u64) void {
        self.events[@backingInt(e)] +|= amount;
    }

    fn dispatch(self: *CountSet, op: ir.Op) void {
        self.add(.dispatch, 1);
        self.opcodes[@backingInt(op)] +|= 1;
    }

    fn slot(self: *CountSet, comptime operation: SlotOperation, class: SlotClass) void {
        self.slots[@backingInt(operation)][@backingInt(class)] +|= 1;
    }
};

// Don't impose extra opcode-layout constraints on the feature-off build.
comptime {
    if (enabled) {
        for (@typeInfo(ir.Op).@"enum".field_values, 0..) |value, index| {
            if (value != index) @compileError("eval counters require dense opcode values");
        }
    }
}

const State = if (enabled) struct {
    threadlocal var path: ?[]const u8 = null;
    threadlocal var counts: CountSet = .{};
} else struct {};

/// Returns the owner of the current thread's outermost observed API entry.
/// Nested evaluator entries retain the original snapshot and don't close it.
pub inline fn begin(env: *const std.process.Environ.Map) bool {
    if (comptime enabled and builtin.os.tag == .linux) {
        if (State.path != null) return false;
        const path = env.get("ZXSH_EVAL_COUNTS_FILE") orelse return false;
        if (path.len == 0) return false;
        State.counts = .{};
        State.path = path;
        return true;
    }
    return false;
}

pub inline fn bump(comptime e: Event) void {
    if (comptime enabled) {
        if (State.path != null) State.counts.add(e, 1);
    }
}

pub inline fn add(comptime e: Event, amount: u64) void {
    if (comptime enabled) {
        if (State.path != null) State.counts.add(e, amount);
    }
}

pub inline fn dispatch(op: ir.Op) void {
    if (comptime enabled) {
        if (State.path != null) State.counts.dispatch(op);
    }
}

pub inline fn slot(comptime operation: SlotOperation, class: SlotClass) void {
    if (comptime enabled) {
        if (State.path != null) State.counts.slot(operation, class);
    }
}

fn writeTable(writer: *std.Io.Writer, comptime T: type, values: []const u64, nonzero_only: bool) !void {
    try writer.writeByte('{');
    var first = true;
    for (@typeInfo(T).@"enum".field_names, values) |name, value| {
        if (nonzero_only and value == 0) continue;
        if (!first) try writer.writeByte(',');
        first = false;
        try writer.print("\"{s}\":{d}", .{ name, value });
    }
    try writer.writeByte('}');
}

fn writeSnapshot(writer: *std.Io.Writer, counts: *const CountSet) !void {
    try writer.writeAll("{\"schema\":1,\"thread_scope\":\"entry-thread-only\",\"worker_threads_excluded\":true,\"events\":");
    try writeTable(writer, Event, &counts.events, false);
    try writer.writeAll(",\"opcodes\":");
    try writeTable(writer, ir.Op, &counts.opcodes, true);
    try writer.writeAll(",\"slots\":{");
    for (@typeInfo(SlotOperation).@"enum".field_names, 0..) |name, i| {
        if (i != 0) try writer.writeByte(',');
        try writer.print("\"{s}\":", .{name});
        try writeTable(writer, SlotClass, &counts.slots[i], false);
    }
    try writer.writeAll("}}\n");
}

pub inline fn finish(owner: bool) void {
    if (comptime enabled) {
        if (!owner) return;
        const path = State.path orelse return;
        State.path = null;
        if (comptime builtin.os.tag == .linux) finishLinux(path);
    }
}

// Best effort, like the existing preparation profiler: reporting never
// changes the program's stdout, stderr, status, or causal evaluation state.
// A diagnostic harness must reject an absent/incomplete record.
fn finishLinux(path: []const u8) void {
    var path_z_buf: [4096]u8 = undefined;
    if (path.len >= path_z_buf.len) return;
    @memcpy(path_z_buf[0..path.len], path);
    path_z_buf[path.len] = 0;

    var buffer: [65536]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    writeSnapshot(&writer, &State.counts) catch return;
    const bytes = writer.buffered();

    const fd = std.c.open(@ptrCast(&path_z_buf), .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = true, .NOFOLLOW = true, .CLOEXEC = true }, @as(std.c.mode_t, 0o600));
    if (fd < 0) return;
    defer _ = std.c.close(fd);
    var written: usize = 0;
    while (written < bytes.len) {
        const n = std.c.write(fd, bytes[written..].ptr, bytes.len - written);
        if (n <= 0) return;
        written += @intCast(n);
    }
}

test "counter snapshot records events, opcode counts and slot classes" {
    var counts: CountSet = .{};
    counts.dispatch(.list_new);
    counts.dispatch(.list_new);
    counts.dispatch(.bytes_get);
    counts.add(.singleton_list_reuse, 1);
    counts.add(.new_list_requested_slots, 4);
    counts.slot(.share, .owned_text);
    counts.slot(.release, .nonref_slot);
    counts.slot(.store_old, .borrowed_text);
    try std.testing.expectEqual(@as(u64, 3), counts.events[@backingInt(Event.dispatch)]);
    try std.testing.expectEqual(@as(u64, 2), counts.opcodes[@backingInt(ir.Op.list_new)]);
    try std.testing.expectEqual(@as(u64, 1), counts.slots[@backingInt(SlotOperation.share)][@backingInt(SlotClass.owned_text)]);

    var buffer: [4096]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try writeSnapshot(&writer, &counts);
    const text = writer.buffered();
    try std.testing.expectStringStartsWith(text, "{\"schema\":1,\"thread_scope\":\"entry-thread-only\",\"worker_threads_excluded\":true,");
    try std.testing.expect(std.mem.find(u8, text, "\"list_new\":2") != null);
    try std.testing.expect(std.mem.find(u8, text, "\"bytes_get\":1") != null);
    try std.testing.expect(std.mem.find(u8, text, "\"new_list_requested_slots\":4") != null);
}

test "counter arithmetic saturates and off-build hooks are no-ops" {
    var counts: CountSet = .{};
    counts.add(.dispatch, std.math.maxInt(u64));
    counts.add(.dispatch, 1);
    try std.testing.expectEqual(std.math.maxInt(u64), counts.events[@backingInt(Event.dispatch)]);
    if (comptime !enabled) {
        bump(.dispatch);
        add(.new_list_requested_slots, 1);
        dispatch(.bytes_get);
        slot(.share, .nonref_slot);
        finish(false);
    }
}

test "observer writes a fresh enabled record and never overwrites one" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const allocator = std.testing.allocator;
    const path = try std.Io.Dir.path.join(allocator, &.{ ".zig-cache/tmp", &tmp.sub_path, "counts.json" });
    defer allocator.free(path);
    var env: std.process.Environ.Map = .init(allocator);
    defer env.deinit();
    try env.put("ZXSH_EVAL_COUNTS_FILE", path);

    const owner = begin(&env);
    const nested = begin(&env);
    try std.testing.expect(!nested);
    dispatch(.list_new);
    bump(.singleton_list_reuse);
    finish(nested);
    slot(.share, .borrowed_text);
    finish(owner);
    if (comptime enabled and builtin.os.tag == .linux) {
        try std.testing.expect(owner);
        const first = try tmp.dir.readFileAlloc(std.testing.io, "counts.json", allocator, .limited(65536));
        defer allocator.free(first);
        try std.testing.expect(std.mem.find(u8, first, "\"dispatch\":1") != null);
        try std.testing.expect(std.mem.find(u8, first, "\"singleton_list_reuse\":1") != null);
        try std.testing.expect(std.mem.find(u8, first, "\"share\":{\"nonref_slot\":0,\"borrowed_text\":1") != null);
        const next = begin(&env);
        try std.testing.expect(next);
        dispatch(.bytes_get);
        finish(next);
        const second = try tmp.dir.readFileAlloc(std.testing.io, "counts.json", allocator, .limited(65536));
        defer allocator.free(second);
        try std.testing.expectEqualStrings(first, second);
    } else {
        try std.testing.expect(!owner);
        try std.testing.expectError(error.FileNotFound, tmp.dir.readFileAlloc(std.testing.io, "counts.json", allocator, .limited(65536)));
    }
}
