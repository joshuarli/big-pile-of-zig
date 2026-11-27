const std = @import("std");

const process = @import("root.zig");
const testing = std.testing;
const c = std.c;

fn timeout(ms: u64) std.Io.Timeout {
    return .{ .duration = .{ .raw = .fromMilliseconds(@intCast(ms)), .clock = .awake } };
}

const cleanup_budget_ns: u64 = 100 * std.time.ns_per_ms;

/// Wakes from a timer of `ms` started with the measured operation and returns
/// when it woke. A virtualized host can deliver every timer late by more than
/// the cleanup budget, so the budget is measured from this reference wake-up
/// rather than from the nominal deadline.
fn referenceWake(io: std.Io, ms: u64) std.Io.Cancelable!i96 {
    try io.sleep(.fromMilliseconds(@intCast(ms)), .awake);
    return std.Io.Clock.awake.now(io).nanoseconds;
}

fn bulk(alloc: std.mem.Allocator, len: usize) ![]u8 {
    const bytes = try alloc.alloc(u8, len);
    errdefer alloc.free(bytes);
    for (bytes, 0..) |*byte, index| byte.* = @truncate(index *% 31);
    return bytes;
}

fn fdOpen(fd: c_int) bool {
    return c.fcntl(fd, c.F.GETFD) >= 0;
}

fn openFdCount() usize {
    var count: usize = 0;
    for (0..256) |index| {
        if (fdOpen(@intCast(index))) count += 1;
    }
    return count;
}

test "spawn reports exit status and captured streams" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "printf out; printf err >&2; exit 7" },
    });
    defer child.deinit(io);
    var output = try child.output(testing.allocator, io, .{ .timeout = timeout(2000) });
    defer output.deinit(testing.allocator);
    try testing.expectEqual(@as(u32, 7), output.term.exited);
    try testing.expectEqualStrings("out", output.stdout);
    try testing.expectEqualStrings("err", output.stderr);
}

test "spawn resolves a bare program on PATH and honours cwd" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "pwd", },
        .cwd = "/tmp",
    });
    defer child.deinit(io);
    var output = try child.output(testing.allocator, io, .{ .timeout = timeout(2000) });
    defer output.deinit(testing.allocator);
    try testing.expectEqual(@as(u32, 0), output.term.exited);
    const trimmed = std.mem.trimEnd(u8, output.stdout, "\r\n");
    try testing.expect(std.mem.eql(u8, trimmed, "/tmp") or std.mem.eql(u8, trimmed, "/private/tmp"));
}

test "failed spawn returns a typed error and leaves no child" {
    const io = testing.io;
    const result = process.Child.spawn(testing.allocator, io, .{
        .argv = &.{"/definitely/not/a/real/program"},
    });
    try testing.expectError(error.FileNotFound, result);
}

test "a deadline bounds an exchange with a child that never reads stdin" {
    const io = testing.io;
    const input = try bulk(testing.allocator, 1 << 20);
    defer testing.allocator.free(input);
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "sleep", "3" },
        .stdin = .pipe,
        .stdout = .pipe,
        .stderr = .ignore,
    });
    defer child.deinit(io);

    const started = std.Io.Clock.awake.now(io).nanoseconds;
    var reference = try io.concurrent(referenceWake, .{ io, 100 });
    var output = try child.exchange(testing.allocator, io, input, .{ .timeout = timeout(100) });
    defer output.deinit(testing.allocator);
    const finished = std.Io.Clock.awake.now(io).nanoseconds;
    const woke = try reference.await(io);
    const elapsed: u64 = @intCast(finished - started);
    std.debug.print("process deadline: {d} ms, {d} ms after the reference timer\n", .{
        elapsed / std.time.ns_per_ms,
        @divTrunc(finished - woke, std.time.ns_per_ms),
    });
    try testing.expect(output.timed_out);
    try testing.expect(elapsed >= 100 * std.time.ns_per_ms);
    try testing.expect(finished - woke < cleanup_budget_ns);
    try testing.expect(elapsed < 2 * std.time.ns_per_s);
}

test "an early stdin close abandons the input without a write error" {
    const io = testing.io;
    const input = try bulk(testing.allocator, 1 << 20);
    defer testing.allocator.free(input);
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "exit 0" },
        .stdin = .pipe,
        .stdout = .pipe,
        .stderr = .ignore,
    });
    defer child.deinit(io);

    const started = std.Io.Clock.awake.now(io).nanoseconds;
    var output = try child.exchange(testing.allocator, io, input, .{ .timeout = timeout(2000) });
    defer output.deinit(testing.allocator);
    const elapsed: u64 = @intCast(std.Io.Clock.awake.now(io).nanoseconds - started);
    try testing.expect(!output.timed_out);
    try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
    try testing.expect(elapsed < 5 * cleanup_budget_ns);
}

test "exchange writes all input when no output pipes are captured" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "wc -c | tr -d ' ' | grep -qx 5" },
        .stdin = .pipe,
        .stdout = .ignore,
        .stderr = .ignore,
    });
    defer child.deinit(io);
    var output = try child.exchange(testing.allocator, io, "hello", .{ .timeout = timeout(2000) });
    defer output.deinit(testing.allocator);
    try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
    try testing.expect(!output.timed_out);
}

test "allocation failure while arming capture settles every descriptor" {
    const io = testing.io;
    const input = try bulk(testing.allocator, 1 << 20);
    defer testing.allocator.free(input);
    const baseline = openFdCount();
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "sleep", "3" },
        .stdin = .pipe,
        .stdout = .pipe,
        .stderr = .ignore,
    });
    defer child.deinit(io);
    const stdin_fd = child.stdin.?.handle;
    const stdout_fd = child.stdout.?.handle;

    var failing_state = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = 0 });
    const failing = failing_state.allocator();
    try testing.expectError(error.OutOfMemory, child.exchange(failing, io, input, .{ .timeout = timeout(2000) }));

    try testing.expect(!fdOpen(stdin_fd));
    try testing.expect(!fdOpen(stdout_fd));
    try testing.expectEqual(baseline, openFdCount());
    try testing.expect(failing_state.has_induced_failure);
    try testing.expectEqual(@as(usize, 0), failing_state.allocated_bytes);
}
