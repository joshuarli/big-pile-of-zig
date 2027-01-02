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
const closed_bit: u32 = 1 << 31;
const overflow_bit: u32 = 1 << 30;
const count_mask: u32 = overflow_bit - 1;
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
    clock_domain,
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
    // Only after a final empty wait. Numeric ordinals of v1 rows stay intact.
    wait_empty_detail,
};

const Slot = struct {
    ready: Bool = .init(false),
    kind: U32 = .init(0),
    at: U64 = .init(0),
    a: U64 = .init(0),
    b: U64 = .init(0),
    c: U64 = .init(0),
};

// The reservation word atomically closes admission and captures its exact
// denominator; a handler cannot reserve a late row after sealing.
var reservation: U32 = .init(closed_bit);
var slots: [capacity]Slot = @splat(.{});

pub fn enabled() bool {
    return reservation.load(.acquire) & closed_bit == 0;
}

/// Enter once, after preparation and immediately before the script evaluator.
/// Without the dedicated descriptor this diagnostic has no output.
pub fn start(io: std.Io) void {
    const flags = std.c.fcntl(fd, std.c.F.GETFD);
    if (flags < 0) return;
    var metadata: std.os.linux.Statx = undefined;
    const mask: std.os.linux.STATX = .{ .TYPE = true, .MODE = true, .UID = true, .SIZE = true };
    // Linux statx with AT_EMPTY_PATH is the pinned fleet toolchain's FD stat.
    if (std.posix.errno(std.c.statx(fd, "", 0x1000, mask, &metadata)) != .SUCCESS) return;
    if (!metadata.mask.TYPE or !metadata.mask.MODE or !metadata.mask.UID or !metadata.mask.SIZE) return;
    if (!std.c.S.ISREG(metadata.mode) or metadata.uid != std.c.getuid() or metadata.size != admission.len) return;
    var marker: [admission.len]u8 = undefined;
    if (std.c.pread(fd, &marker, marker.len, 0) != admission.len or !std.mem.eql(u8, &marker, admission)) return;
    if (std.c.lseek(fd, admission.len, std.c.SEEK.SET) != admission.len) return;
    if (std.c.fcntl(fd, std.c.F.SETFD, flags | @as(c_int, std.c.FD_CLOEXEC)) < 0) {
        _ = std.c.close(fd);
        return;
    }
    const admitted_flags = std.c.fcntl(fd, std.c.F.GETFD);
    if (admitted_flags < 0 or admitted_flags & @as(c_int, std.c.FD_CLOEXEC) == 0) {
        _ = std.c.close(fd);
        return;
    }
    // The evaluator's .awake clock must actually share the Linux monotonic
    // domain used by shutdown.nowNs and this recorder. Bracket the exact
    // Zig timestamp between two CLOCK_MONOTONIC observations before running.
    const before = timestamp();
    const awake = deadlineNs(std.Io.Clock.Timestamp.now(io, .awake).raw.nanoseconds);
    const after = timestamp();
    reservation.store(0, .release);
    note(.begin, 0, 0, 0);
    note(.clock_domain, before, awake, after);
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

/// Emit the original wait_empty row plus one decision-only observation with
/// the same timestamp. No additional clock read or per-poll logging.
pub fn noteEmptyWait(primary: u64, relay: u64, scope_first: bool, detail: u64, suppression: u64, poll: u64) void {
    if (!enabled()) return;
    const now = timestamp();
    at(.wait_empty, now, primary, relay, @intFromBool(scope_first));
    at(.wait_empty_detail, now, detail, suppression, poll);
}

/// A handler passes its already captured monotonic clock. Atomic writes only:
/// reservation and publication are distinct, so a signal interrupting a
/// normal record takes its own unique slot and cannot race ordinary stores.
pub fn at(kind: Event, now: u64, a: u64, b: u64, c: u64) void {
    const index = reserve() orelse return;
    const slot = &slots[index];
    slot.kind.store(@intFromEnum(kind), .monotonic);
    slot.at.store(now, .monotonic);
    slot.a.store(a, .monotonic);
    slot.b.store(b, .monotonic);
    slot.c.store(c, .monotonic);
    slot.ready.store(true, .release);
}

// No allocation/lock or non-atomic shared state. Sealing and admission
// linearize on this word, so a pre-seal reservation is either ready or the
// final artifact explicitly reports it incomplete.
fn reserve() ?u32 {
    while (true) {
        const state = reservation.load(.acquire);
        if (state & closed_bit != 0 or state & overflow_bit != 0) return null;
        const index = state & count_mask;
        const next = if (index >= capacity) state | overflow_bit else state + 1;
        if (reservation.cmpxchgStrong(state, next, .acq_rel, .acquire) == null)
            return if (index >= capacity) null else index;
    }
}

pub fn seal() ?u32 {
    const state = reservation.fetchOr(closed_bit, .acq_rel);
    return if (state & closed_bit != 0) null else state;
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
pub fn finish(sealed: u32, primary: u8, escalation: u8) void {
    defer _ = std.c.close(fd);
    const count = sealed & count_mask;
    var buffer: [192]u8 = undefined;
    if (!writeAll("zxsh-ending-timing v2 CLOCK_MONOTONIC\n")) return;
    var incomplete: u32 = 0;
    var invalid_clock: u32 = 0;
    var clock_rows: u32 = 0;
    var primary_rows: u32 = 0;
    var primary_value: u64 = 0;
    var escalation_rows: u32 = 0;
    var escalation_value: u64 = 0;
    for (slots[0..@min(count, capacity)], 0..) |*slot, index| {
        if (!slot.ready.load(.acquire)) {
            incomplete += 1;
            continue;
        }
        const now = slot.at.load(.monotonic);
        if (now == 0) invalid_clock += 1;
        const event: Event = @enumFromInt(slot.kind.load(.monotonic));
        const a = slot.a.load(.monotonic);
        const b = slot.b.load(.monotonic);
        const c = slot.c.load(.monotonic);
        switch (event) {
            .clock_domain => {
                clock_rows += 1;
                if (a == 0 or a > b or b > c) invalid_clock += 1;
            },
            .primary_handler => {
                primary_rows += 1;
                primary_value = a;
            },
            .escalation_handler => {
                escalation_rows += 1;
                escalation_value = a;
            },
            else => {},
        }
        const line = std.fmt.bufPrint(&buffer, "{d}\t{d}\t{s}\t{d}\t{d}\t{d}\n", .{
            index, now, @tagName(event), a, b, c,
        }) catch return;
        if (!writeAll(line)) return;
    }
    if (clock_rows != 1) invalid_clock += 1;
    // A handler which published shutdown state just before admission sealed
    // but had not reserved its row is detected by this post-seal snapshot.
    // Any post-snapshot signal is outside the completed evaluator's window.
    const primary_ok = if (primary == 0) primary_rows == 0 else primary_rows == 1 and primary_value == primary;
    const escalation_ok = if (escalation == 0) escalation_rows == 0 else escalation_rows == 1 and escalation_value == escalation;
    const footer = std.fmt.bufPrint(&buffer, "end\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\n", .{
        count, @intFromBool(sealed & overflow_bit != 0), incomplete, invalid_clock,
        @intFromBool(!primary_ok or !escalation_ok), primary, escalation,
    }) catch return;
    _ = writeAll(footer);
}
