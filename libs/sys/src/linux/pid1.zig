//! PID1 and subreaper supervision primitives: per-process flags, terminal
//! wait statuses and a pure reducer for observations of one explicitly owned
//! child. The caller owns child creation and the PID-specific wait source;
//! this module does not spawn, reap or signal a child.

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

fn querySubreaper(call: anytype) Error!bool {
    // PR_GET_CHILD_SUBREAPER writes to int *, and returns zero on success.
    var enabled: c_int = -1;
    const rc = try call(prctl_option.get_child_subreaper, @intFromPtr(&enabled));
    if (rc != 0) return error.SystemCallFailed;
    return switch (enabled) {
        0 => false,
        1 => true,
        else => error.SystemCallFailed,
    };
}

pub fn isSubreaper() Error!bool {
    return querySubreaper(prctl);
}

pub fn setParentDeathSignal(signal: i64) Error!void {
    if (signal < 0 or signal > std.math.maxInt(i32)) return error.SystemCallFailed;
    _ = try prctl(prctl_option.set_pdeathsig, @intCast(signal));
}

/// Legacy terminal-only waitpid status decoder. The caller must already know
/// this is an exited or signaled child; use OwnedChild for waitid observations.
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

/// Linux waitid si_code values, including unknown codes so the decoder can
/// explicitly refuse them rather than treating an unknown event as a death.
pub const WaitCode = enum(i32) {
    exited = 1,
    killed = 2,
    dumped = 3,
    trapped = 4,
    stopped = 5,
    continued = 6,
    _,
};

pub const Terminal = union(enum) {
    exited: u8,
    signaled: struct { signal: u8, core_dumped: bool },
};

pub const ChildState = union(enum) {
    running,
    stopped: u8,
    terminated: Terminal,
};

pub const ObserveError = error{
    InvalidPid,
    UnownedChild,
    InvalidStatus,
    UnsupportedEvent,
    AlreadyTerminated,
};

fn validSignal(status: i32) ObserveError!u8 {
    // Linux AMD64/ARM64 signals have numbers 1..64.
    if (status < 1 or status > 64) return error.InvalidStatus;
    return @intCast(status);
}

/// State for one child registered by its sole status owner. Consume only
/// successful, PID-specific waitid observations (not WNOWAIT peeks). A
/// no-event observation has si_pid=0; the remaining fields are irrelevant.
/// This is not an ownership proof for PID reuse: retire the state after
/// termination and use a fresh registration for a newly spawned child.
pub const OwnedChild = struct {
    pid: i32,
    state: ChildState = .running,

    pub fn init(pid: i32) ObserveError!OwnedChild {
        if (pid <= 0) return error.InvalidPid;
        return .{ .pid = pid };
    }

    /// False means no event. Foreign, malformed and unsupported observations
    /// leave state unchanged. A continued observation may arrive without an
    /// observed stop; notification delivery can omit intermediate states.
    pub fn observe(self: *OwnedChild, pid: i32, code: WaitCode, status: i32) ObserveError!bool {
        if (pid == 0) return false;
        if (pid < 0) return error.InvalidPid;
        if (pid != self.pid) return error.UnownedChild;
        if (self.state == .terminated) return error.AlreadyTerminated;
        const next: ChildState = switch (code) {
            .exited => blk: {
                if (status < 0 or status > 255) return error.InvalidStatus;
                break :blk .{ .terminated = .{ .exited = @intCast(status) } };
            },
            .killed, .dumped => .{ .terminated = .{ .signaled = .{
                .signal = try validSignal(status),
                .core_dumped = code == .dumped,
            } } },
            .stopped => .{ .stopped = try validSignal(status) },
            .continued => blk: {
                // SIGCONT in the Linux AMD64/ARM64 wire ABI.
                if (status != 18) return error.InvalidStatus;
                break :blk .running;
            },
            else => return error.UnsupportedEvent,
        };
        self.state = next;
        return true;
    }
};

test "subreaper query consumes the pointed-to int and checks syscall success" {
    const Mock = struct {
        fn unset(option: i32, address: usize) Error!i64 {
            if (option != prctl_option.get_child_subreaper or address == 0) return error.SystemCallFailed;
            const result: *c_int = @ptrFromInt(address);
            result.* = 0;
            return 0;
        }
        fn set(option: i32, address: usize) Error!i64 {
            if (option != prctl_option.get_child_subreaper or address == 0) return error.SystemCallFailed;
            const result: *c_int = @ptrFromInt(address);
            result.* = 1;
            return 0;
        }
        fn untouched(_: i32, _: usize) Error!i64 {
            return 0;
        }
        fn failed(_: i32, _: usize) Error!i64 {
            return error.SystemCallFailed;
        }
        fn invalid(option: i32, address: usize) Error!i64 {
            _ = try set(option, address);
            return 1;
        }
    };
    try std.testing.expect(!try querySubreaper(Mock.unset));
    try std.testing.expect(try querySubreaper(Mock.set));
    try std.testing.expectError(error.SystemCallFailed, querySubreaper(Mock.untouched));
    try std.testing.expectError(error.SystemCallFailed, querySubreaper(Mock.failed));
    try std.testing.expectError(error.SystemCallFailed, querySubreaper(Mock.invalid));
}

test "subreaper query matches a read-only current-process kernel observation" {
    if (builtin.os.tag != .linux) {
        try std.testing.expectError(error.UnsupportedPlatform, isSubreaper());
        return;
    }
    var raw: c_int = -1;
    const rc = std.os.linux.prctl(37, @intFromPtr(&raw), 0, 0, 0);
    try std.testing.expect(std.posix.errno(rc) == .SUCCESS);
    try std.testing.expect(raw == 0 or raw == 1);
    try std.testing.expectEqual(raw == 1, try isSubreaper());
}

test "owned child preserves every exit code and signal without confusing stops with death" {
    for (0..256) |code| {
        var child = try OwnedChild.init(73);
        try std.testing.expect(try child.observe(73, .exited, @intCast(code)));
        const expected: ChildState = .{ .terminated = .{ .exited = @intCast(code) } };
        try std.testing.expectEqualDeep(expected, child.state);
        try std.testing.expectError(error.AlreadyTerminated, child.observe(73, .continued, 18));
        try std.testing.expectEqualDeep(expected, child.state);
    }
    for (1..65) |number| {
        const signal: u8 = @intCast(number);
        var child = try OwnedChild.init(73);
        try std.testing.expect(try child.observe(73, .stopped, signal));
        try std.testing.expectEqualDeep(ChildState{ .stopped = signal }, child.state);
        try std.testing.expect(try child.observe(73, .continued, 18));
        try std.testing.expectEqualDeep(ChildState.running, child.state);
        for ([_]WaitCode{ .killed, .dumped }) |code| {
            var death = child;
            try std.testing.expect(try death.observe(73, code, signal));
            const expected: ChildState = .{ .terminated = .{ .signaled = .{
                .signal = signal,
                .core_dumped = code == .dumped,
            } } };
            try std.testing.expectEqualDeep(expected, death.state);
        }
    }
}

test "owned child reducer rejects foreign and invalid observations atomically" {
    try std.testing.expectError(error.InvalidPid, OwnedChild.init(0));
    try std.testing.expectError(error.InvalidPid, OwnedChild.init(-1));
    var child = try OwnedChild.init(71);
    try std.testing.expect(try child.observe(71, .continued, 18));
    try std.testing.expect(try child.observe(71, .stopped, 19));
    const before = child.state;
    try std.testing.expect(!try child.observe(0, @fromBackingInt(@intCast(-999)), -999));
    try std.testing.expectError(error.InvalidPid, child.observe(-1, .exited, 0));
    try std.testing.expectError(error.UnownedChild, child.observe(72, .exited, 0));
    try std.testing.expectError(error.UnsupportedEvent, child.observe(71, .trapped, 5));
    try std.testing.expectError(error.UnsupportedEvent, child.observe(71, @fromBackingInt(@intCast(999)), 0));
    try std.testing.expectError(error.InvalidStatus, child.observe(71, .continued, 19));
    for ([_]i32{ -1, 256 }) |status| {
        try std.testing.expectError(error.InvalidStatus, child.observe(71, .exited, status));
        try std.testing.expectEqualDeep(before, child.state);
    }
    for ([_]WaitCode{ .killed, .dumped, .stopped }) |code| {
        for ([_]i32{ -1, 0, 65, 256 }) |status| {
            try std.testing.expectError(error.InvalidStatus, child.observe(71, code, status));
            try std.testing.expectEqualDeep(before, child.state);
        }
    }
    try std.testing.expectEqualDeep(before, child.state);
    try std.testing.expect(try child.observe(71, .killed, 15));
    const dead = child.state;
    try std.testing.expect(!try child.observe(0, .exited, 0));
    try std.testing.expectError(error.AlreadyTerminated, child.observe(71, .exited, 0));
    try std.testing.expectEqualDeep(dead, child.state);
}
