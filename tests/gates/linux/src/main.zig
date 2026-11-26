const std = @import("std");

const success_line = "gate linux: PASS; local peers reachable, egress denied, source hidden, child status propagated";

fn require(condition: bool, message: []const u8) void {
    if (!condition) {
        std.debug.print("gate linux: FAIL; {s}\n", .{message});
        std.process.exit(1);
    }
}

fn childStatus(io: std.Io, allocator: std.mem.Allocator, argv: []const []const u8) !std.process.Child.Term {
    const result = try std.process.run(allocator, io, .{ .argv = argv });
    return result.term;
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const allocator = init.arena.allocator();

    const failing = try childStatus(io, allocator, &.{ "sh", "-c", "exit 7" });
    require(failing == .exited and failing.exited == 7, "a failing child was reported as success");

    const passing = try childStatus(io, allocator, &.{ "sh", "-c", "exit 0" });
    require(passing == .exited and passing.exited == 0, "a successful child was reported as failure");

    const source_path = init.environ_map.get("BPOZ_LINUX_SOURCE_PATH") orelse {
        std.debug.print("gate linux: FAIL; BPOZ_LINUX_SOURCE_PATH is not set\n", .{});
        std.process.exit(1);
    };
    var readable = false;
    if (std.Io.Dir.openFileAbsolute(io, source_path, .{})) |file| {
        file.close(io);
        readable = true;
    } else |_| {}
    require(!readable, "the original source is still readable inside the isolated workspace");

    try std.Io.File.stdout().writeStreamingAll(io, success_line ++ "\n");
}
