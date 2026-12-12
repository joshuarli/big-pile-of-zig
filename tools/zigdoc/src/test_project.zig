//! A throwaway Zig 0.17 project for the end-to-end tests. It declares one
//! module rooted in a file `addWriteFiles` writes, one in an `addOptions`
//! file, and one only a run step produces. The build script is an embedded
//! fixture so it is edited as a file, not quoted into code.

const std = @import("std");

const build_zig = @embedFile("testdata/e2e/build.zig");
const main_zig = @embedFile("testdata/e2e/main.zig");
const gen_zig = @embedFile("testdata/e2e/gen.zig");

/// Writes the project at `path`, relative to the current directory, replacing
/// anything already there.
pub fn create(io: std.Io, path: []const u8) !void {
    remove(io, path);
    var dir = try std.Io.Dir.cwd().createDirPathOpen(io, path, .{});
    defer dir.close(io);

    try dir.writeFile(io, .{ .sub_path = "build.zig", .data = build_zig });
    try dir.writeFile(io, .{ .sub_path = "main.zig", .data = main_zig });
    try dir.writeFile(io, .{ .sub_path = "gen.zig", .data = gen_zig });
}

/// Removes the project at `path`. Cleanup of a scratch directory, so a failure
/// to remove it is not a test failure.
pub fn remove(io: std.Io, path: []const u8) void {
    std.Io.Dir.cwd().deleteTree(io, path) catch |err| {
        std.log.scoped(.test_project).debug("could not remove {s}: {t}", .{ path, err });
    };
}
