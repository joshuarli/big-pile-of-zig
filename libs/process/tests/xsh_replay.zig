const std = @import("std");

const process = @import("process");
const testing = std.testing;
const c = std.c;
const posix = std.posix;

const Recorded = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const struct {
        path: []const u8,
        content_hex: []const u8,
    },
};

fn readRecorded(name: []const u8) !Recorded {
    const alloc = testing.allocator;
    const path = try std.fmt.allocPrint(alloc, "../../tests/xsh-contract/process/{s}/expected.zon", .{name});
    defer alloc.free(path);
    const source = try std.Io.Dir.cwd().readFileAllocOptions(testing.io, path, alloc, .limited(1024 * 1024), .@"1", 0);
    defer alloc.free(source);
    const terminated = try alloc.dupeSentinel(u8, source, 0);
    defer alloc.free(terminated);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    return std.zon.parse.fromSlice(Recorded, .{
        .gpa = alloc,
        .arena = alloc,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
}

fn decode(alloc: std.mem.Allocator, hex: []const u8) ![]u8 {
    const bytes = try alloc.alloc(u8, hex.len / 2);
    errdefer alloc.free(bytes);
    _ = try std.fmt.hexToBytes(bytes, hex);
    return bytes;
}

fn expectRecord(name: []const u8, expected_stdout: []const u8) !void {
    const alloc = testing.allocator;
    const recorded = try readRecorded(name);
    defer {
        alloc.free(recorded.origin);
        alloc.free(recorded.stdout_hex);
        alloc.free(recorded.stderr_hex);
        for (recorded.effects) |effect| {
            alloc.free(effect.path);
            alloc.free(effect.content_hex);
        }
        alloc.free(recorded.effects);
    }
    const stdout = try decode(alloc, recorded.stdout_hex);
    defer alloc.free(stdout);
    const stderr = try decode(alloc, recorded.stderr_hex);
    defer alloc.free(stderr);
    try testing.expectEqual(@as(i32, 0), recorded.status);
    try testing.expectEqualStrings(expected_stdout, stdout);
    try testing.expectEqual(@as(usize, 0), stderr.len);
    try testing.expectEqual(@as(usize, 0), recorded.effects.len);
    std.debug.print("xsh-contract: case process/{s} pass\n", .{name});
}

fn timeout(ms: u64) std.Io.Timeout {
    return .{ .duration = .{ .raw = .fromMilliseconds(@intCast(ms)), .clock = .awake } };
}

test "process/stream-break-reaps replays its XSH observation" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "printf '%s\\n' $$; exec sleep 30 2>/dev/null" },
        .stdout = .pipe,
    });
    defer child.deinit(io);
    var buffer: [64]u8 = undefined;
    var reader = child.stdout.?.reader(io, &buffer);
    const line = try reader.interface.takeDelimiterExclusive('\n');
    const pid = try std.fmt.parseInt(process.Pid, line, 10);
    try testing.expect(pid > 0);
    child.closeStdin(io);

    try testing.expect(child.signal(@intFromEnum(posix.SIG.KILL)));
    try testing.expect((try child.status.wait(io, timeout(2000))) != null);
    try testing.expect(!child.signal(@as(process.Signal, 0)));
    try expectRecord("stream-break-reaps", "valid=true\ngone=true\n");
}

test "process/stream-proof-status replays its XSH observation" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "printf row; exit 0" },
    });
    defer child.deinit(io);
    var output = try child.output(testing.allocator, io, .{ .timeout = timeout(2000) });
    defer output.deinit(testing.allocator);
    try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
    try expectRecord("stream-proof-status", "row\n");
}

test "process/process-group-leader replays its XSH observation" {
    const io = testing.io;
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "sleep", "30" },
    });
    defer child.deinit(io);
    const own_group = process.job.processGroup(child.status.pid);
    const same_session = process.job.sessionId(child.status.pid) == process.job.sessionId(c.getpid());
    try testing.expectEqual(child.status.pid, own_group.?);
    try testing.expect(same_session);
    try testing.expect(child.signalGroup(@as(process.Signal, 0)));
    try testing.expect(child.signalGroup(@intFromEnum(posix.SIG.TERM)));
    const term = try child.wait(io, timeout(2000));
    try testing.expectEqual(@as(process.Term, .{ .signal = @intFromEnum(posix.SIG.TERM) }), term.?);
    try expectRecord("process-group-leader", "leader=true\nsession=true\ngroup-signalled\nsignaled=true\n");
}

test "process/failed-spawn-hygiene replays its XSH observation" {
    const result = process.Child.spawn(testing.allocator, testing.io, .{
        .argv = &.{"/definitely/not/a/real/xsh-missing-program"},
    });
    try testing.expectError(error.FileNotFound, result);
    try expectRecord("failed-spawn-hygiene", "failed\n");
}
