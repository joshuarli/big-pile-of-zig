//! PID1 and subreaper supervision XSH uses: the per-process subreaper flag,
//! the parent-death signal and wait-status classification. The supervisor
//! loop drains children with `waitid` so it never reaps a process owned by a
//! different status owner.

const std = @import("std");
const builtin = @import("builtin");

pub const prctl_option = struct {
    pub const set_child_subreaper: i32 = 36;
    pub const get_child_subreaper: i32 = 37;
    pub const set_pdeathsig: i32 = 1;
};

pub const Status = struct {
    pid: i32,
    exited: bool,
    code: u8,
    signal: u8,
};

pub const Error = error{ UnsupportedPlatform, SystemCallFailed };

fn prctl(option: i32, arg2: usize) Error!i64 {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    const rc = std.os.linux.prctl(option, arg2, 0, 0, 0);
    if (std.posix.errno(rc) != .SUCCESS) return error.SystemCallFailed;
    return @intCast(rc);
}

pub fn setSubreaper(enabled: bool) Error!void {
    _ = try prctl(prctl_option.set_child_subreaper, @intFromBool(enabled));
}

pub fn isSubreaper() Error!bool {
    return (try prctl(prctl_option.get_child_subreaper, 0)) == 1;
}

pub fn setParentDeathSignal(signal: i64) Error!void {
    if (signal < 0 or signal > std.math.maxInt(i32)) return error.SystemCallFailed;
    _ = try prctl(prctl_option.set_pdeathsig, @intCast(signal));
}

pub fn statusFromWait(rc: usize, pid: i32) Status {
    const value: u32 = @truncate(rc);
    if ((value & 0x7f) == 0) return .{ .pid = pid, .exited = true, .code = @truncate(value >> 8), .signal = 0 };
    return .{ .pid = pid, .exited = false, .code = 0, .signal = @truncate(value & 0x7f) };
}

pub fn formatProbe(status: Status, writer: anytype) !void {
    if (status.exited) {
        try writer.print("child={d},exit,{d}\n", .{ status.pid, status.code });
    } else {
        try writer.print("child={d},signal,{d}\n", .{ status.pid, status.signal });
    }
}
