//! XSH's capture-limit, timeout, capture-end and launch policy as
//! `Enforcement.kill_group`, `CaptureEnd.child_exit` and spawn errors deliver
//! it. Observed from Rust XSH at `2c92eebef`
//! (`src/runtime/process.rs`: `drain_capture_fd`, `run_capture_stdio`,
//! `wait_managed` and `map_exec_error`), and paired against it by the
//! `apps/zxsh/parity/cases/bpoz103` cases.
const std = @import("std");

const process = @import("process");
const zio = @import("zio");
const testing = std.testing;
const c = std.c;

const kill_signal: u8 = @intCast(@intFromEnum(std.posix.SIG.KILL));

fn timeout(ms: u64) std.Io.Timeout {
    return .{ .duration = .{ .raw = .fromMilliseconds(@intCast(ms)), .clock = .awake } };
}

fn now(io: std.Io) i96 {
    return std.Io.Clock.awake.now(io).nanoseconds;
}

fn elapsedMs(io: std.Io, started: i96) u64 {
    return @intCast(@divTrunc(now(io) - started, std.time.ns_per_ms));
}

fn spawnShell(io: std.Io, script: []const u8) !process.Child {
    return process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", script },
        .stdin = .ignore,
        .stdout = .pipe,
        .stderr = .pipe,
    });
}

fn groupExists(pgid: process.Pid) bool {
    return c.kill(-pgid, @enumFromInt(0)) == 0 or c.errno(@as(c_int, -1)) != .SRCH;
}

/// Whether any process is left in `pgid` after its killed members had two
/// seconds to be reaped by the parent they were orphaned to.
fn groupOutlives(io: std.Io, pgid: process.Pid) !bool {
    for (0..200) |_| {
        if (!groupExists(pgid)) return false;
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    return true;
}

fn unboundedWriter(io: std.Io, end: process.CaptureEnd) !void {
    var child = try spawnShell(io, "trap '' TERM; yes & exec yes");
    defer child.deinit(io);
    const pgid = child.status.pid;
    const started = now(io);
    var output = try child.output(testing.allocator, io, .{
        .max_bytes = 64 * 1024,
        .timeout = timeout(10_000),
        .enforcement = .kill_group,
        .end = end,
    });
    defer output.deinit(testing.allocator);
    const elapsed = elapsedMs(io, started);
    std.debug.print("unbounded writer stopped after {d} ms\n", .{elapsed});
    try testing.expect(output.stdout_truncated);
    try testing.expect(!output.timed_out);
    try testing.expectEqual(@as(usize, 64 * 1024), output.stdout.len);
    try testing.expectEqual(process.Term{ .signal = kill_signal }, output.term);
    try testing.expect(elapsed < 2000);
    try testing.expect(!try groupOutlives(io, pgid));
}

test "kill_group stops an unbounded writer and its group at the first byte past max_bytes" {
    var runtime = try zio.Runtime.init(testing.allocator, .{});
    defer runtime.deinit();
    for ([_]process.CaptureEnd{ .end_of_file, .child_exit }) |end| {
        try unboundedWriter(testing.io, end);
        try unboundedWriter(runtime.io(), end);
    }
}

test "kill_group counts each captured stream against max_bytes" {
    const io = testing.io;
    var child = try spawnShell(io, "exec yes >&2");
    defer child.deinit(io);
    var output = try child.output(testing.allocator, io, .{
        .max_bytes = 4096,
        .timeout = timeout(10_000),
        .enforcement = .kill_group,
    });
    defer output.deinit(testing.allocator);
    try testing.expect(output.stderr_truncated);
    try testing.expect(!output.stdout_truncated);
    try testing.expectEqual(process.Term{ .signal = kill_signal }, output.term);
}

test "kill_group keeps exactly max_bytes and lets the child finish" {
    const io = testing.io;
    var child = try spawnShell(io, "head -c 4096 /dev/zero");
    defer child.deinit(io);
    var output = try child.output(testing.allocator, io, .{
        .max_bytes = 4096,
        .timeout = timeout(5000),
        .enforcement = .kill_group,
    });
    defer output.deinit(testing.allocator);
    try testing.expect(!output.stdout_truncated);
    try testing.expect(!output.timed_out);
    try testing.expectEqual(@as(usize, 4096), output.stdout.len);
    try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
}

test "kill_group reports one byte past max_bytes as an overflow" {
    const io = testing.io;
    var child = try spawnShell(io, "head -c 4097 /dev/zero; sleep 30");
    defer child.deinit(io);
    var output = try child.output(testing.allocator, io, .{
        .max_bytes = 4096,
        .timeout = timeout(5000),
        .enforcement = .kill_group,
    });
    defer output.deinit(testing.allocator);
    try testing.expect(output.stdout_truncated);
    try testing.expect(!output.timed_out);
    try testing.expectEqual(process.Term{ .signal = kill_signal }, output.term);
}

test "kill_group ends a deadline with SIGKILL, never TERM" {
    const io = testing.io;
    var child = try spawnShell(io, "trap 'echo term' TERM; printf partial; sleep 30 & wait");
    defer child.deinit(io);
    const pgid = child.status.pid;
    const started = now(io);
    var output = try child.output(testing.allocator, io, .{
        .timeout = timeout(200),
        .enforcement = .kill_group,
    });
    defer output.deinit(testing.allocator);
    const elapsed = elapsedMs(io, started);
    try testing.expect(output.timed_out);
    try testing.expectEqual(process.Term{ .signal = kill_signal }, output.term);
    try testing.expectEqualStrings("partial", output.stdout);
    try testing.expect(elapsed < 2000);
    try testing.expect(!try groupOutlives(io, pgid));
}

test "kill_group kills a child that closed its outputs and outlives the deadline" {
    const io = testing.io;
    var child = try spawnShell(io, "exec >&- 2>&-; trap '' TERM; sleep 30");
    defer child.deinit(io);
    var output = try child.output(testing.allocator, io, .{
        .timeout = timeout(200),
        .enforcement = .kill_group,
    });
    defer output.deinit(testing.allocator);
    try testing.expect(output.timed_out);
    try testing.expectEqual(process.Term{ .signal = kill_signal }, output.term);
}

test "report leaves a timed-out child running for the caller" {
    const io = testing.io;
    var child = try spawnShell(io, "exec >&- 2>&-; sleep 30");
    defer child.deinit(io);
    var output = try child.output(testing.allocator, io, .{ .timeout = timeout(100) });
    defer output.deinit(testing.allocator);
    try testing.expect(output.timed_out);
    try testing.expect(child.tryWait() == null);
    try testing.expectEqual(process.Term{ .signal = kill_signal }, try child.killGroup(io));
}

test "killGroup reaches the group after its leader was reaped" {
    const io = testing.io;
    var child = try spawnShell(io, "trap '' TERM; sleep 30 & echo started");
    defer child.deinit(io);
    const pgid = child.status.pid;
    try testing.expectEqual(process.Term{ .exited = 0 }, (try child.wait(io, timeout(5000))).?);
    try testing.expect(groupExists(pgid));
    try testing.expectEqual(process.Term{ .exited = 0 }, try child.killGroup(io));
    try testing.expect(!try groupOutlives(io, pgid));
}

fn captureEndsAtExit(io: std.Io) !void {
    for (0..20) |_| {
        var child = try spawnShell(io, "sleep 30 & head -c 60000 /dev/zero");
        defer child.deinit(io);
        defer child.status.sendGroupKill();
        const started = now(io);
        var output = try child.output(testing.allocator, io, .{
            .timeout = timeout(5000),
            .enforcement = .kill_group,
            .end = .child_exit,
        });
        defer output.deinit(testing.allocator);
        try testing.expect(!output.timed_out);
        try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
        try testing.expectEqual(@as(usize, 60000), output.stdout.len);
        try testing.expect(elapsedMs(io, started) < 2000);
    }
}

test "child_exit ends capture at the child's exit, keeping what it wrote, though a descendant holds stdout" {
    try captureEndsAtExit(testing.io);
    var runtime = try zio.Runtime.init(testing.allocator, .{});
    defer runtime.deinit();
    try captureEndsAtExit(runtime.io());
}

test "child_exit reads what a child that already exited left in its pipe" {
    const io = testing.io;
    var child = try spawnShell(io, "sleep 30 & printf quick");
    defer child.deinit(io);
    defer child.status.sendGroupKill();
    try testing.expectEqual(process.Term{ .exited = 0 }, (try child.wait(io, timeout(5000))).?);
    var output = try child.output(testing.allocator, io, .{
        .timeout = timeout(5000),
        .enforcement = .kill_group,
        .end = .child_exit,
    });
    defer output.deinit(testing.allocator);
    try testing.expect(!output.timed_out);
    try testing.expectEqualStrings("quick", output.stdout);
    try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
}

test "end_of_file holds capture while a descendant keeps stdout open" {
    const io = testing.io;
    var child = try spawnShell(io, "sleep 30 & printf quick");
    defer child.deinit(io);
    defer child.status.sendGroupKill();
    var output = try child.output(testing.allocator, io, .{ .timeout = timeout(300) });
    defer output.deinit(testing.allocator);
    try testing.expect(output.timed_out);
    try testing.expectEqualStrings("quick", output.stdout);
    try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
}

test "a script without a shebang is InvalidExe and never runs through /bin/sh" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try std.fs.path.join(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer testing.allocator.free(directory);
    for ([_][]const u8{ "touch ran\n", "" }) |body| {
        try tmp.dir.writeFile(io, .{ .sub_path = "script", .data = body });
        try tmp.dir.setFilePermissions(io, "script", .fromMode(0o755), .{});
        try testing.expectError(error.InvalidExe, process.Child.spawn(testing.allocator, io, .{
            .argv = &.{"./script"},
            .cwd = directory,
        }));
        try testing.expectError(error.FileNotFound, tmp.dir.access(io, "ran", .{}));
    }
}
