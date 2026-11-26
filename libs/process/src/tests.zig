const std = @import("std");

const process = @import("root.zig");
const testing = std.testing;

fn timeout(ms: u64) std.Io.Timeout {
    return .{ .duration = .{ .raw = .fromMilliseconds(@intCast(ms)), .clock = .awake } };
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
