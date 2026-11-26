//! Privileged Linux cases. They run only when the host is Linux and the
//! process has the capability the case needs; every other host reports
//! `not-run` explicitly instead of reporting a pass.
const std = @import("std");
const builtin = @import("builtin");
const sys = @import("sys");
const testing = std.testing;

fn report(name: []const u8, reason: []const u8) void {
    std.debug.print("sys privileged {s}: not-run ({s})\n", .{ name, reason });
}

test "privileged mount and module calls" {
    if (builtin.os.tag != .linux) {
        report("mount/module", "host is not Linux");
        return;
    }
    if (std.os.linux.geteuid() != 0) {
        report("mount/module", "effective uid is not root");
        return;
    }
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const relative = try std.fs.path.join(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer testing.allocator.free(relative);
    const target = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, relative, testing.allocator);
    defer testing.allocator.free(target);

    const mounted = sys.linux.mount.mount(testing.allocator, "tmpfs", target, "tmpfs", &.{"nosuid"}) catch |err| switch (err) {
        error.PermissionDenied => {
            report("mount/module", "CAP_SYS_ADMIN unavailable");
            return;
        },
        else => return err,
    };
    _ = mounted;
    try sys.linux.mount.umount(testing.allocator, target, false);
    const removal = sys.linux.module.remove(testing.allocator, "bpoz35-no-such-module", 0) catch |err| switch (err) {
        error.SystemCallFailed => null,
        else => return err,
    };
    try testing.expect(removal == null);
    std.debug.print("sys privileged mount/module: ran\n", .{});
}

test "privileged capability and supervision observations" {
    if (builtin.os.tag != .linux) {
        report("capabilities", "host is not Linux");
        return;
    }
    const privileges = sys.linux.capabilities.privileges(testing.allocator) catch |err| switch (err) {
        error.SystemCallFailed => {
            report("capabilities", "kernel refused capability observation");
            return;
        },
        else => return err,
    };
    try testing.expect(privileges.last_capability >= 0 and privileges.last_capability < 64);
    try testing.expectEqual(@as(u64, 0), privileges.status.effective & ~privileges.status.permitted);
    try testing.expectEqual(@as(u64, 0), privileges.status.ambient & ~(privileges.status.permitted & privileges.status.inheritable));
    const namespaces = sys.linux.namespace.list(testing.allocator, testing.io, "/proc", std.os.linux.getpid()) catch |err| switch (err) {
        error.UnsupportedPlatform => {
            report("namespaces", "host is not Linux");
            return;
        },
        else => return err,
    };
    try testing.expect(namespaces.len > 0);
    for (namespaces) |entry| testing.allocator.free(entry.kind);
    testing.allocator.free(namespaces);
    std.debug.print("sys privileged capabilities: ran\n", .{});
}
