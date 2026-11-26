const std = @import("std");

const process = @import("process");
const testing = std.testing;
const c = std.c;
const posix = std.posix;

extern "c" fn getpgrp() c_int;

fn timeout(ms: u64) std.Io.Timeout {
    return .{ .duration = .{ .raw = .fromMilliseconds(@intCast(ms)), .clock = .awake } };
}

fn spawnDaemon(io: std.Io) !process.Child {
    return process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "sleep 30 & echo $!; exit 0" },
        .stdout = .pipe,
        .stderr = .ignore,
    });
}

fn readDaemonPid(io: std.Io, child: *process.Child) !process.Pid {
    var buffer: [64]u8 = undefined;
    var reader = child.stdout.?.reader(io, &buffer);
    const line = try reader.interface.takeDelimiterExclusive('\n');
    return std.fmt.parseInt(process.Pid, line, 10);
}

fn alive(pid: process.Pid) bool {
    const probe: posix.SIG = @fromBackingInt(@as(u32, 0));
    return c.kill(pid, probe) == 0 or c.errno(@as(c_int, -1)) == .PERM;
}

fn reapPid(pid: process.Pid) void {
    _ = c.kill(pid, posix.SIG.KILL);
    var raw: c_int = 0;
    _ = c.waitpid(pid, &raw, 0);
}

test "normal reap leaves a detached daemon alive" {
    const io = testing.io;
    var child = try spawnDaemon(io);
    defer child.deinit(io);
    const daemon = try readDaemonPid(io, &child);
    defer reapPid(daemon);
    try testing.expect(alive(daemon));
    try testing.expectEqual(process.Term{ .exited = 0 }, (try child.wait(io, timeout(5000))).?);
    try io.sleep(.fromMilliseconds(20), .awake);
    try testing.expect(alive(daemon));
}

test "group cancellation ends the descendant along with its parent" {
    const io = testing.io;
    var child = try spawnDaemon(io);
    defer child.deinit(io);
    const daemon = try readDaemonPid(io, &child);
    defer if (alive(daemon)) reapPid(daemon);
    try testing.expect(alive(daemon));
    const term = try child.cancelGroup(io, .fromMilliseconds(50));
    try testing.expect(term != null);
    var ended = false;
    for (0..250) |_| {
        if (!alive(daemon)) {
            ended = true;
            break;
        }
        try io.sleep(.fromMilliseconds(4), .awake);
    }
    try testing.expect(ended);
}

test "a child can join an existing process group" {
    const io = testing.io;
    const pgid = getpgrp();
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "sleep 30" },
        .process_group = .{ .join = pgid },
    });
    defer child.deinit(io);
    try testing.expectEqual(pgid, process.job.processGroup(child.status.pid).?);
    _ = try child.cancel(io, .fromMilliseconds(50));
}

test "terminal handoff rejects a descriptor that is not a terminal" {
    const io = testing.io;
    const file = try std.Io.Dir.cwd().openFile(io, "/dev/null", .{ .mode = .read_write });
    defer file.close(io);
    try testing.expectError(error.NotATerminal, process.job.terminalProcessGroup(file.handle));
    try testing.expectError(error.NotATerminal, process.job.setTerminalProcessGroup(file.handle, getpgrp()));
}
