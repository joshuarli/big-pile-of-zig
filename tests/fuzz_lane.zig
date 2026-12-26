//! Targets that go wrong on purpose. `test-fuzz-lane` in build.zig runs the
//! mutation lane over them and requires it to name each one and fail.
//! Each "mutation" target passes over its seed, so only mutation can find it.

const std = @import("std");
const builtin = @import("builtin");
const Smith = std.testing.Smith;

fn length(smith: *Smith) usize {
    var buf: [16]u8 = undefined;
    return smith.slice(&buf);
}

test "mutation: clean" {
    try std.testing.fuzz({}, struct {
        fn one(_: void, smith: *Smith) !void {
            try std.testing.expect(length(smith) <= 16);
        }
    }.one, .{});
}

test "mutation: returns an error" {
    try std.testing.fuzz({}, struct {
        fn one(_: void, smith: *Smith) !void {
            if (length(smith) != 0) return error.PlantedFailure;
        }
    }.one, .{});
}

test "mutation: crashes" {
    try std.testing.fuzz({}, struct {
        fn one(_: void, smith: *Smith) !void {
            if (length(smith) != 0) @trap();
        }
    }.one, .{});
}

test "mutation: hangs" {
    try std.testing.fuzz({}, struct {
        fn one(_: void, smith: *Smith) !void {
            if (length(smith) == 0) return;
            while (true) std.atomic.spinLoopHint();
        }
    }.one, .{});
}

test "mutation: never starts" {
    if (builtin.fuzz) return error.SkipZigTest;
    try std.testing.fuzz({}, struct {
        fn one(_: void, _: *Smith) !void {}
    }.one, .{});
}

test "replay: returns an error" {
    return error.PlantedFailure;
}

test "replay: crashes" {
    @trap();
}

test "replay: clean" {
    try std.testing.fuzz({}, struct {
        fn one(_: void, _: *Smith) !void {}
    }.one, .{});
}
