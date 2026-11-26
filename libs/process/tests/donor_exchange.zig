const std = @import("std");

const process = @import("process");
const testing = std.testing;

fn timeout(ms: u64) std.Io.Timeout {
    return .{ .duration = .{ .raw = .fromMilliseconds(@intCast(ms)), .clock = .awake } };
}

fn bulk(alloc: std.mem.Allocator) ![]u8 {
    const bytes = try alloc.alloc(u8, 1 << 20);
    for (bytes, 0..) |*byte, index| byte.* = @truncate(index *% 31);
    return bytes;
}

fn spawnEcho(io: std.Io, mode: []const u8) !process.Child {
    return process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", mode },
        .stdin = .pipe,
        .stdout = .pipe,
        .stderr = .ignore,
    });
}

test "exchange writes input past a pipe while reading the same amount back" {
    const io = testing.io;
    const input = try bulk(testing.allocator);
    defer testing.allocator.free(input);
    var child = try spawnEcho(io, "cat; printf EOF");
    defer child.deinit(io);
    var result = try child.exchange(testing.allocator, io, input, .{ .timeout = timeout(10000) });
    defer result.deinit(testing.allocator);
    try testing.expectEqual(process.Term{ .exited = 0 }, result.term);
    try testing.expect(!result.timed_out);
    try testing.expect(!result.stdout_truncated);
    try testing.expectEqual(input.len + 3, result.stdout.len);
    try testing.expectEqualSlices(u8, input, result.stdout[0..input.len]);
    try testing.expectEqualStrings("EOF", result.stdout[input.len..]);
}

test "exchange with no input closes stdin and accepts an unshared arena" {
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var child = try spawnEcho(io, "printf EOF");
    defer child.deinit(io);
    var result = try child.exchange(arena.allocator(), io, "", .{ .timeout = timeout(10000) });
    defer result.deinit(arena.allocator());
    try testing.expectEqual(process.Term{ .exited = 0 }, result.term);
    try testing.expectEqualStrings("EOF", result.stdout);
}

test "exchange keeps no more than max_bytes and reports truncation" {
    const io = testing.io;
    const input = try bulk(testing.allocator);
    defer testing.allocator.free(input);
    var child = try spawnEcho(io, "cat");
    defer child.deinit(io);
    var result = try child.exchange(testing.allocator, io, input, .{
        .timeout = timeout(10000),
        .max_bytes = 100,
    });
    defer result.deinit(testing.allocator);
    try testing.expectEqual(process.Term{ .exited = 0 }, result.term);
    try testing.expect(result.stdout_truncated);
    try testing.expectEqualSlices(u8, input[0..100], result.stdout);
}

test "input a child never reads is not an error" {
    const io = testing.io;
    const input = try bulk(testing.allocator);
    defer testing.allocator.free(input);
    var child = try spawnEcho(io, "exit 0");
    defer child.deinit(io);
    var result = try child.exchange(testing.allocator, io, input, .{ .timeout = timeout(10000) });
    defer result.deinit(testing.allocator);
    try testing.expectEqual(process.Term{ .exited = 0 }, result.term);
    try testing.expect(!result.timed_out);
}

test "large simultaneous stdout and stderr drain without deadlock" {
    const io = testing.io;
    const script = "head -c 1048576 /dev/zero | tr '\\0' a & " ++
        "head -c 1048576 /dev/zero | tr '\\0' b >&2 & wait";
    var child = try process.Child.spawn(testing.allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", script },
        .stdout = .pipe,
        .stderr = .pipe,
    });
    defer child.deinit(io);
    var result = try child.output(testing.allocator, io, .{ .timeout = timeout(15000) });
    defer result.deinit(testing.allocator);
    try testing.expectEqual(process.Term{ .exited = 0 }, result.term);
    try testing.expect(!result.timed_out);
    try testing.expectEqual(@as(usize, 1 << 20), result.stdout.len);
    try testing.expectEqual(@as(usize, 1 << 20), result.stderr.len);
    try testing.expect(result.stdout[0] == 'a');
    try testing.expect(result.stderr[0] == 'b');
    for (result.stdout) |byte| try testing.expectEqual(@as(u8, 'a'), byte);
    for (result.stderr) |byte| try testing.expectEqual(@as(u8, 'b'), byte);
}
