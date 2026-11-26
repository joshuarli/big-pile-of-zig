// Zig consumer for the atomic-write crash-point scenario.
//
// It performs the same state transition as the XSH case under
// tests/conformance/cases/atomic_write/, so the same sideeye define and the
// same independent judge can be applied to both implementations. The broken
// mode deletes the destination before publishing, which is the seeded fault.

const std = @import("std");

pub fn main(init: std.process.Init) void {
    const allocator = init.arena.allocator();
    const args = init.minimal.args.toSlice(allocator) catch {
        std.debug.print("atomic-write: cannot read arguments\n", .{});
        std.process.exit(2);
    };
    const broken = args.len > 1 and std.mem.eql(u8, args[1], "--broken");
    const state = init.environ_map.get("SIDEEYE_STATE_DIR") orelse
        init.environ_map.get("BPOZ_STATE_DIR") orelse {
        std.debug.print("atomic-write: BPOZ_STATE_DIR is not set\n", .{});
        std.process.exit(2);
    };
    const destination = std.fs.path.join(allocator, &.{ state, "key.json" }) catch
        @panic("out of memory");
    const temporary = std.fs.path.join(allocator, &.{ state, "key.json.tmp" }) catch
        @panic("out of memory");

    if (broken) {
        std.Io.Dir.deleteFileAbsolute(init.io, destination) catch |err| {
            std.debug.print("atomic-write: unlink: {s}\n", .{@errorName(err)});
            std.process.exit(3);
        };
    }

    const file = std.Io.Dir.createFileAbsolute(init.io, temporary, .{}) catch |err| {
        std.debug.print("atomic-write: create: {s}\n", .{@errorName(err)});
        std.process.exit(3);
    };
    defer file.close(init.io);
    file.writePositionalAll(init.io, "k=2\n", 0) catch |err| {
        std.debug.print("atomic-write: write: {s}\n", .{@errorName(err)});
        std.process.exit(3);
    };
    file.sync(init.io) catch |err| {
        std.debug.print("atomic-write: sync: {s}\n", .{@errorName(err)});
        std.process.exit(3);
    };
    std.Io.Dir.renameAbsolute(temporary, destination, init.io) catch |err| {
        std.debug.print("atomic-write: rename: {s}\n", .{@errorName(err)});
        std.process.exit(3);
    };
}
