//! Cooperative edit cancellation at the atomic per-file replacement boundary.
//! Pure read-only planning can stop promptly even in a long lexer/checker;
//! a signal during an admitted replacement lets its owned atomic file retire
//! before stopping, never admitting a subsequent replacement.
const std = @import("std");

const Phase = enum(u8) { inactive, preparing, replacing };
const Begin = union(enum) { inactive, replacing, interrupted: u8 };

const State = struct {
    phase: std.atomic.Value(u8) = .init(@intFromEnum(Phase.inactive)),
    pending: std.atomic.Value(u8) = .init(0),
    claimed: std.atomic.Value(bool) = .init(false),

    fn start(self: *State) void {
        self.pending.store(0, .seq_cst);
        self.claimed.store(false, .seq_cst);
        self.phase.store(@intFromEnum(Phase.preparing), .seq_cst);
    }

    fn request(self: *State, signal: u8) ?u8 {
        if (self.phase.load(.seq_cst) == @intFromEnum(Phase.inactive)) return null;
        const first = self.pending.cmpxchgStrong(0, signal, .seq_cst, .seq_cst) orelse signal;
        return if (self.phase.load(.seq_cst) == @intFromEnum(Phase.preparing)) first else null;
    }

    fn beginReplace(self: *State) Begin {
        if (self.phase.cmpxchgStrong(@intFromEnum(Phase.preparing), @intFromEnum(Phase.replacing), .seq_cst, .seq_cst)) |old| {
            std.debug.assert(old == @intFromEnum(Phase.inactive));
            return .inactive;
        }
        const signal = self.pending.load(.seq_cst);
        return if (signal != 0) .{ .interrupted = signal } else .replacing;
    }

    fn endReplace(self: *State) ?u8 {
        self.phase.store(@intFromEnum(Phase.preparing), .seq_cst);
        return self.requested();
    }

    fn requested(self: *State) ?u8 {
        const signal = self.pending.load(.seq_cst);
        return if (signal == 0) null else signal;
    }

    fn claimExit(self: *State) bool {
        return self.claimed.cmpxchgStrong(false, true, .seq_cst, .seq_cst) == null;
    }
};

var state: State = .{};

/// Called only by the first claimant. This also runs from a signal handler:
/// no allocator, writer, locks, or ordinary runtime deinitialization. At
/// this point there are no live edit-owned replacement files.
fn exitClaimed(signal: u8) noreturn {
    const message: []const u8 = if (signal == @intFromEnum(std.posix.SIG.INT))
        "xsht: interrupted by SIGINT\n"
    else
        "xsht: interrupted by SIGTERM\n";
    _ = std.c.write(2, message.ptr, message.len);
    std.c._exit(128 + @as(c_int, signal));
}

fn exitRequested(signal: u8) noreturn {
    if (state.claimExit()) exitClaimed(signal);
    // Another thread is already executing the async-safe process exit.
    while (true) std.atomic.spinLoopHint();
}

fn interrupt(signal: std.posix.SIG) callconv(.c) void {
    const errno = std.c._errno();
    const saved_errno = errno.*;
    defer errno.* = saved_errno;
    const requested = state.request(@intCast(@intFromEnum(signal))) orelse return;
    if (state.claimExit()) exitClaimed(requested);
}

pub const Scope = struct {
    previous_int: std.posix.Sigaction,
    previous_term: std.posix.Sigaction,

    pub fn begin() Scope {
        state.start();
        var mask = std.posix.sigemptyset();
        std.posix.sigaddset(&mask, .INT);
        std.posix.sigaddset(&mask, .TERM);
        const action: std.posix.Sigaction = .{ .handler = .{ .handler = interrupt }, .mask = mask, .flags = 0 };
        var scope: Scope = undefined;
        std.posix.sigaction(.INT, &action, &scope.previous_int);
        std.posix.sigaction(.TERM, &action, &scope.previous_term);
        return scope;
    }

    pub fn end(self: Scope) void {
        if (state.requested()) |signal| exitRequested(signal);
        std.posix.sigaction(.INT, &self.previous_int, null);
        std.posix.sigaction(.TERM, &self.previous_term, null);
        state.phase.store(@intFromEnum(Phase.inactive), .seq_cst);
        if (state.requested()) |signal| exitRequested(signal);
    }
};

/// All edit-owned mutations pass through this single guard; other atomic
/// replacement callers are unchanged when no edit cancellation scope is live.
/// A pending signal before admission cannot create or publish a new file.
pub fn beginReplace() bool {
    return switch (state.beginReplace()) {
        .inactive => false,
        .replacing => true,
        .interrupted => |signal| exitRequested(signal),
    };
}

/// Must run after the atomic replacement and its cleanup have returned. If a
/// signal arrived during that replacement, do not admit more work.
pub fn endReplace() void {
    if (state.endReplace()) |signal| exitRequested(signal);
}

test "an edit interruption before replacement cannot admit a file" {
    var probe: State = .{};
    try std.testing.expect(probe.beginReplace() == .inactive);
    probe.start();
    try std.testing.expectEqual(@as(?u8, 15), probe.request(15));
    try std.testing.expectEqual(@as(?u8, 15), probe.request(2));
    const refused = probe.beginReplace();
    try std.testing.expect(refused == .interrupted);
    try std.testing.expectEqual(@as(u8, 15), refused.interrupted);
    try std.testing.expect(probe.claimExit());
    try std.testing.expect(!probe.claimExit());
}

test "an admitted atomic replacement retires before observing first signal" {
    var probe: State = .{};
    probe.start();
    try std.testing.expect(probe.beginReplace() == .replacing);
    try std.testing.expectEqual(@as(?u8, null), probe.request(2));
    try std.testing.expectEqual(@as(?u8, null), probe.request(15));
    try std.testing.expectEqual(@as(?u8, 2), probe.endReplace());
    const refused = probe.beginReplace();
    try std.testing.expect(refused == .interrupted);
    try std.testing.expectEqual(@as(u8, 2), refused.interrupted);
}

test "ordinary edits can replace multiple files and inactive users remain unchanged" {
    var probe: State = .{};
    try std.testing.expect(probe.beginReplace() == .inactive);
    probe.start();
    try std.testing.expect(probe.beginReplace() == .replacing);
    try std.testing.expectEqual(@as(?u8, null), probe.endReplace());
    try std.testing.expect(probe.beginReplace() == .replacing);
    try std.testing.expectEqual(@as(?u8, null), probe.endReplace());
    try std.testing.expectEqual(@as(?u8, null), probe.requested());
}
