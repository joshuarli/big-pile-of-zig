//! Isolated x86-64 Linux experiment only. Never merge this diagnostic into
//! the product. A dedicated launcher supplies descriptor 191, which is
//! marked close-on-exec before execution; no environment marker is used.
//! All handler-side state is preallocated and atomic, with no lock,
//! allocation, I/O (the signal handler already obtained its timestamp),
//! or formatting. Rows are emitted only after evaluation has returned.
const std = @import("std");
const builtin = @import("builtin");

comptime {
    if (builtin.os.tag != .linux or builtin.cpu.arch != .x86_64)
        @compileError("ending timing diagnostic is isolated to native x86-64 Linux");
}

// Aligned 32/64-bit atomics are lock-free on this exact native target.
const capacity = 256;
const fd: std.posix.fd_t = 191;
const admission = "zxsh-ending-timing-ready-v1\n";
const U32 = std.atomic.Value(u32);
const U64 = std.atomic.Value(u64);
const Bool = std.atomic.Value(bool);

// The event triples are written in source call order: within_open and
// command_wait_begin carry the actual deadline; handler carries signal;
// wait_* carry primary/relay/scope-first; picked_status is
// cleanup exit/shutdown exit/chosen status (256 is absent). The isolated
// source is the authority for the remaining event arguments.
pub const Event = enum(u32) {
    begin,
    within_open,
    primary_handler,
    escalation_handler,
    command_spawn_begin,
    command_spawn_end,
    command_wait_begin,
    wait_wake_selected,
    relay_checkpoint,
    relay_forward,
    wait_term,
    wait_empty,
    command_expire_begin,
    command_expire_end,
    command_canceled,
    within_expired,
    within_unwind,
    timeout_result,
    begin_unwind,
    stop_body,
    answer_begin,
    answer_after_deadline_check,
    answer_committed,
    fail_for_shutdown,
    outcome_decided,
    picked_status,
    runtime_status,
};

const Slot = struct {
    ready: Bool = .init(false),
    kind: U32 = .init(0),
    at: U64 = .init(0),
    a: U64 = .init(0),
    b: U64 = .init(0),
    c: U64 = .init(0),
};

var active: Bool = .init(false);
var cursor: U32 = .init(0);
var overflow: Bool = .init(false);
var slots: [capacity]Slot = [_]Slot{.{}} ** capacity;

pub fn enabled() bool {
    return active.load(.acquire);
}

/// Enter once, after preparation and immediately before the script evaluator.
/// Without the dedicated descriptor this diagnostic has no output.
pub fn start() void {
    const flags = std.c.fcntl(fd, std.c.F.GETFD);
    if (flags < 0) return;
    var metadata: std.c.Stat = undefined;
    if (std.c.fstat(fd, &metadata) != 0 or !std.c.S.ISREG(metadata.mode) or metadata.uid != std.c.getuid() or metadata.size != admission.len) return;
    var marker: [admission.len]u8 = undefined;
    if (std.c.pread(fd, &marker, marker.len, 0) != admission.len or !std.mem.eql(u8, &marker, admission)) return;
    if (std.c.lseek(fd, admission.len, std.c.SEEK.SET) != admission.len) return;
    if (std.c.fcntl(fd, std.c.F.SETFD, flags | @as(c_int, std.c.FD_CLOEXEC)) < 0) {
        _ = std.c.close(fd);
        return;
    }
    active.store(true, .release);
    note(.begin, 0, 0, 0);
}

/// Convert the evaluator's own awake-clock deadline, preserving unavailable
/// or out-of-domain values as 0 for a fail-closed diagnostic validator.
pub fn deadlineNs(raw: i96) u64 {
    return std.math.cast(u64, raw) orelse 0;
}

pub fn status(value: ?u8) u64 {
    return if (value) |code| code else 256;
}

fn timestamp() u64 {
    var now: std.c.timespec = undefined;
    if (std.c.clock_gettime(.MONOTONIC, &now) != 0) return 0;
    const sec = std.math.cast(u64, now.sec) orelse return 0;
    const ns = std.math.cast(u64, now.nsec) orelse return 0;
    return sec *| std.time.ns_per_s +| ns;
}

/// Ordinary evaluator checkpoints, not the signal handler.
pub fn note(kind: Event, a: u64, b: u64, c: u64) void {
    if (!enabled()) return;
    at(kind, timestamp(), a, b, c);
}

/// A handler passes its already captured monotonic clock. Atomic writes only:
/// reservation and publication are distinct, so a signal interrupting a
/// normal record takes its own unique slot and cannot race ordinary stores.
pub fn at(kind: Event, now: u64, a: u64, b: u64, c: u64) void {
    if (!enabled()) return;
    const index = cursor.fetchAdd(1, .monotonic);
    if (index >= capacity) {
        overflow.store(true, .release);
        return;
    }
    const slot = &slots[index];
    slot.kind.store(@intFromEnum(kind), .monotonic);
    slot.at.store(now, .monotonic);
    slot.a.store(a, .monotonic);
    slot.b.store(b, .monotonic);
    slot.c.store(c, .monotonic);
    slot.ready.store(true, .release);
}

fn writeAll(text: []const u8) bool {
    var remaining = text;
    while (remaining.len != 0) {
        const n = std.c.write(fd, remaining.ptr, remaining.len);
        if (n <= 0) {
            if (n < 0 and std.c.errno(n) == .INTR) continue;
            return false;
        }
        remaining = remaining[@intCast(n)..];
    }
    return true;
}

/// No application status is changed by diagnostic failures. The consumer
/// requires the footer, all reserved slots, valid timestamps and no overflow.
pub fn finish() void {
    if (!active.swap(false, .acq_rel)) return;
    defer _ = std.c.close(fd);
    const count = cursor.load(.acquire);
    var buffer: [192]u8 = undefined;
    if (!writeAll("zxsh-ending-timing v1 CLOCK_MONOTONIC\n")) return;
    var incomplete: u32 = 0;
    var invalid_clock: u32 = 0;
    for (slots[0..@min(count, capacity)], 0..) |*slot, index| {
        if (!slot.ready.load(.acquire)) {
            incomplete += 1;
            continue;
        }
        const now = slot.at.load(.monotonic);
        if (now == 0) invalid_clock += 1;
        const event: Event = @enumFromInt(slot.kind.load(.monotonic));
        const line = std.fmt.bufPrint(&buffer, "{d}\t{d}\t{s}\t{d}\t{d}\t{d}\n", .{
            index, now, @tagName(event), slot.a.load(.monotonic), slot.b.load(.monotonic), slot.c.load(.monotonic),
        }) catch return;
        if (!writeAll(line)) return;
    }
    const footer = std.fmt.bufPrint(&buffer, "end\t{d}\t{d}\t{d}\t{d}\n", .{
        count, @intFromBool(overflow.load(.acquire)), incomplete, invalid_clock,
    }) catch return;
    _ = writeAll(footer);
}
