//! Focused owned-process fixture for edit_cancel.zig; copied beside the exact
//! module in a temporary directory and never runs on a real user project.
const std = @import("std");
const cancel = @import("edit_cancel.zig");

fn say(text: []const u8) bool {
    const written = std.c.write(1, text.ptr, text.len);
    return written >= 0 and @as(usize, @intCast(written)) == text.len;
}

fn awaitOwnedRelease() bool {
    var byte: [1]u8 = undefined;
    while (true) {
        const n = std.c.read(0, &byte, byte.len);
        if (n == 1) return byte[0] == 'x';
        if (n < 0 and std.c.errno(n) == .INTR) continue;
        return false;
    }
}

pub fn main() u8 {
    const raw = std.c.getenv("EDIT_CANCEL_MODE") orelse return 10;
    const mode = std.mem.span(raw);
    const scope = cancel.Scope.begin();
    defer scope.end();
    if (std.mem.eql(u8, mode, "prepare")) {
        if (!say("read-only\n")) return 11;
        return if (awaitOwnedRelease()) 0 else 12;
    }
    if (!std.mem.eql(u8, mode, "replace") or !cancel.beginReplace()) return 13;
    {
        const fd = std.c.open("owned-pending.tmp", .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = true }, @as(std.c.mode_t, 0o600));
        if (fd < 0) return 14;
        defer _ = std.c.close(fd);
        const new = "new-complete\n";
        const written = std.c.write(fd, new.ptr, new.len);
        if (written < 0 or @as(usize, @intCast(written)) != new.len) return 15;
    }
    if (!say("atomic-replacement-admitted\n")) return 16;
    if (!awaitOwnedRelease()) return 17;
    if (std.c.rename("owned-pending.tmp", "owned-original.txt") != 0) return 18;
    cancel.endReplace();
    if (!say("after-replacement\n")) return 19;
    return 0;
}
