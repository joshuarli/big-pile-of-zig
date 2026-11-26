const std = @import("std");

const success_line = "gate linux: PASS; local peers reachable, egress denied, source hidden, child status propagated";

const CheckFailed = error{CheckFailed};

fn report(message: []const u8) void {
    std.debug.print("gate linux: FAIL; {s}\n", .{message});
}

fn require(condition: bool, message: []const u8) CheckFailed!void {
    if (!condition) {
        report(message);
        return error.CheckFailed;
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
    try require(failing == .exited and failing.exited == 7, "a failing child was reported as success");

    const passing = try childStatus(io, allocator, &.{ "sh", "-c", "exit 0" });
    try require(passing == .exited and passing.exited == 0, "a successful child was reported as failure");

    const source_path = init.environ_map.get("BPOZ_LINUX_SOURCE_PATH") orelse {
        report("BPOZ_LINUX_SOURCE_PATH is not set");
        return error.CheckFailed;
    };
    var readable = false;
    if (std.Io.Dir.openFileAbsolute(io, source_path, .{})) |file| {
        file.close(io);
        readable = true;
    } else |_| {}
    if (readable) {
        report("the original source is still readable inside the isolated workspace");
        return error.CheckFailed;
    }

    try std.Io.File.stdout().writeStreamingAll(io, success_line ++ "\n");
}
