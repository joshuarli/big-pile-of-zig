//! XSH command execution semantics over one reusable SSH connection.
//!
//! This module owns no transport. It classifies submission, replay, session
//! poisoning, cancellation cleanup and capture bounds; the embedder drives
//! `SshzClient` and feeds the observations recorded here. Every transition is
//! deterministic and never starts a second attempt at the same command.

const std = @import("std");

pub const default_max_output: usize = 16 * 1024 * 1024;
pub const default_cleanup_ticks: u64 = 2_000;
pub const max_environment: usize = 64;
pub const max_environment_name: usize = 128;
pub const max_environment_value: usize = 4096;

/// Whether a request may have reached the server. This is the value XSH
/// exposes through `ssh.certainty` and its wire spelling.
pub const Certainty = enum {
    not_submitted,
    submitted,

    pub fn wireName(self: Certainty) []const u8 {
        return switch (self) {
            .not_submitted => "not-submitted",
            .submitted => "submitted",
        };
    }
};

pub const FailureKind = error{
    Options,
    Busy,
    Unusable,
    Rejected,
    Local,
    Transport,
    Timeout,
    Canceled,
    OutputLimit,
};

pub const Failure = struct {
    kind: FailureKind,
    certainty: Certainty,
};

pub const Stream = enum { stdout, stderr };

pub const Environment = struct {
    name: []const u8,
    value: []const u8,
};

pub const Request = struct {
    command: []const u8,
    max_output: usize = default_max_output,
    timeout_ms: ?u64 = null,
    environment: []const Environment = &.{},
};

pub const Terminal = union(enum) {
    status: u32,
    signal: []const u8,
    missing: void,
};

pub const CleanupAction = enum {
    none,
    send_signal,
    send_close,
};

pub const Phase = enum {
    idle,
    not_submitted,
    in_flight,
    completed,
    poisoned,
};

fn portableName(name: []const u8) bool {
    if (name.len == 0 or name.len > max_environment_name) return false;
    const first = name[0];
    if (first != '_' and !std.ascii.isAlphabetic(first)) return false;
    for (name[1..]) |c| {
        if (c != '_' and !std.ascii.isAlphanumeric(c)) return false;
    }
    return true;
}

/// Refuses an environment before any packet is framed. XSH rejects a bad name
/// or value as an option error with `.NotSubmitted`; the command does not run.
pub fn validateEnvironment(environment: []const Environment) bool {
    if (environment.len > max_environment) return false;
    for (environment) |entry| {
        if (!portableName(entry.name)) return false;
        if (entry.value.len > max_environment_value) return false;
        if (std.mem.indexOfScalar(u8, entry.value, 0) != null) return false;
    }
    return true;
}

/// Checks every local admission rule before a request reaches the transport.
pub fn validateRequest(request: Request) bool {
    if (std.mem.indexOfScalar(u8, request.command, 0) != null) return false;
    if (request.max_output == 0) return false;
    if (request.timeout_ms) |milliseconds| {
        if (milliseconds == 0) return false;
    }
    return validateEnvironment(request.environment);
}

/// Per-stream captured output. A stream that crosses its bound is refused in
/// full: no partial bytes are retained and the caller must report
/// `OutputLimit`, which is a submitted, poisoning failure in XSH.
pub const Capture = struct {
    stdout: std.ArrayList(u8) = .empty,
    stderr: std.ArrayList(u8) = .empty,
    max_output: usize,

    pub fn init(max_output: usize) Capture {
        return .{ .max_output = max_output };
    }

    pub fn deinit(self: *Capture, allocator: std.mem.Allocator) void {
        self.stdout.deinit(allocator);
        self.stderr.deinit(allocator);
        self.* = undefined;
    }

    pub fn reset(self: *Capture) void {
        self.stdout.clearRetainingCapacity();
        self.stderr.clearRetainingCapacity();
    }

    pub fn stream(self: *const Capture, which: Stream) []const u8 {
        return switch (which) {
            .stdout => self.stdout.items,
            .stderr => self.stderr.items,
        };
    }

    pub fn append(self: *Capture, allocator: std.mem.Allocator, which: Stream, bytes: []const u8) !void {
        const target = switch (which) {
            .stdout => &self.stdout,
            .stderr => &self.stderr,
        };
        if (bytes.len > self.max_output - target.items.len) return error.OutputLimit;
        try target.appendSlice(allocator, bytes);
    }
};

/// Local cancellation budget. A cancelled command gets one remote TERM and at
/// most `default_cleanup_ticks` of waiting for an exit report. When that
/// budget expires the channel is closed; waiting never becomes unbounded and a
/// second signal is never sent.
pub const Cleanup = struct {
    active: bool = false,
    term_sent: bool = false,
    close_queued: bool = false,
    elapsed_ticks: u64 = 0,
    budget_ticks: u64,

    pub fn init(budget_ticks: u64) Cleanup {
        return .{ .budget_ticks = budget_ticks };
    }

    pub fn reset(self: *Cleanup) void {
        self.* = .{ .budget_ticks = self.budget_ticks };
    }

    pub fn begin(self: *Cleanup) CleanupAction {
        if (self.active) return .none;
        self.* = .{ .active = true, .term_sent = true, .budget_ticks = self.budget_ticks };
        return .send_signal;
    }

    pub fn stop(self: *Cleanup) void {
        self.active = false;
    }

    pub fn tick(self: *Cleanup, ticks: u64) CleanupAction {
        if (!self.active or self.close_queued) return .none;
        self.elapsed_ticks = std.math.add(u64, self.elapsed_ticks, ticks) catch self.budget_ticks;
        if (self.elapsed_ticks < self.budget_ticks) return .none;
        self.close_queued = true;
        self.active = false;
        return .send_close;
    }
};

/// The per-session command owner. One command is active at a time; concurrent
/// use is rejected rather than serialized. There is deliberately no retry
/// method: an uncertain failure poisons the session and the embedder must open
/// a new one to reconcile the command.
pub const Session = struct {
    allocator: std.mem.Allocator,
    phase: Phase = .idle,
    submission_count: u64 = 0,
    capture: Capture,
    cleanup: Cleanup,
    last_failure: ?Failure = null,

    pub fn init(allocator: std.mem.Allocator, max_output: usize, cleanup_ticks: u64) Session {
        return .{
            .allocator = allocator,
            .capture = Capture.init(max_output),
            .cleanup = Cleanup.init(cleanup_ticks),
        };
    }

    pub fn deinit(self: *Session) void {
        self.capture.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn usable(self: *const Session) bool {
        return self.phase != .poisoned;
    }

    pub fn certainty(self: *const Session) Certainty {
        return switch (self.phase) {
            .in_flight, .poisoned => .submitted,
            else => .not_submitted,
        };
    }

    pub fn submissionCount(self: *const Session) u64 {
        return self.submission_count;
    }

    /// Admits one command. Validation failures leave the session usable; a
    /// poisoned session never admits another command.
    pub fn begin(self: *Session, request: Request) ?Failure {
        if (self.phase == .poisoned) return .{ .kind = error.Unusable, .certainty = .not_submitted };
        if (self.phase == .in_flight or self.phase == .not_submitted)
            return .{ .kind = error.Busy, .certainty = .not_submitted };
        if (!validateRequest(request)) return .{ .kind = error.Options, .certainty = .not_submitted };
        self.capture.reset();
        self.cleanup.reset();
        self.last_failure = null;
        self.phase = .not_submitted;
        self.submission_count += 1;
        return null;
    }

    /// The request bytes are fully framed for the transport. From here on a
    /// lost connection means the command may have run.
    pub fn markFramed(self: *Session) void {
        if (self.phase == .not_submitted) self.phase = .in_flight;
    }

    pub fn noteAccepted(self: *Session) void {
        if (self.phase == .not_submitted) self.phase = .in_flight;
    }

    /// An explicit CHANNEL_FAILURE for the request proves the command did not
    /// run. The session stays usable and no attempt is replayed.
    pub fn noteRejected(self: *Session) Failure {
        self.phase = if (self.phase == .poisoned) .poisoned else .idle;
        self.cleanup.stop();
        self.last_failure = .{ .kind = error.Rejected, .certainty = .not_submitted };
        return self.last_failure.?;
    }

    /// Classifies a failure observed while a command is active. Only a local
    /// or explicitly rejected failure that could not have reached the server
    /// stays reusable; every uncertain outcome poisons the session.
    pub fn noteFailure(self: *Session, kind: FailureKind) Failure {
        if (kind == error.Rejected) return self.noteRejected();
        const always_local = kind == error.Options or kind == error.Busy or
            kind == error.Unusable or kind == error.Local;
        const classification: Certainty = if (always_local or self.phase == .idle or
            self.phase == .completed or self.phase == .not_submitted)
            .not_submitted
        else
            .submitted;
        if (classification == .submitted) {
            self.phase = .poisoned;
        } else if (self.phase == .not_submitted) {
            self.phase = .idle;
        }
        self.cleanup.stop();
        self.last_failure = .{ .kind = kind, .certainty = classification };
        return self.last_failure.?;
    }

    /// A server-reported terminal result is the only clean completion. It
    /// retires the cleanup budget and permits a later, distinct command.
    pub fn noteTerminal(self: *Session, terminal: Terminal) void {
        if (self.phase == .poisoned) return;
        self.phase = .completed;
        self.cleanup.stop();
        self.last_failure = null;
        _ = terminal;
    }

    /// Cancellation before framing leaves nothing on the wire. Once framed,
    /// one TERM is queued and cleanup runs under a bounded tick budget.
    pub fn cancel(self: *Session) CleanupAction {
        if (self.phase == .poisoned or self.phase == .completed or self.phase == .idle)
            return .none;
        if (self.phase == .not_submitted) {
            self.phase = .idle;
            self.cleanup.stop();
            return .none;
        }
        return self.cleanup.begin();
    }

    pub fn tickCleanup(self: *Session, ticks: u64) CleanupAction {
        const action = self.cleanup.tick(ticks);
        if (action == .send_close and self.phase != .poisoned) self.phase = .poisoned;
        return action;
    }
};

const testing = std.testing;

test "certainty carries XSH's two wire strings" {
    try testing.expectEqualStrings("not-submitted", Certainty.not_submitted.wireName());
    try testing.expectEqualStrings("submitted", Certainty.submitted.wireName());
}

test "a request is not submitted until its bytes are framed" {
    var session = Session.init(testing.allocator, 1024, default_cleanup_ticks);
    defer session.deinit();

    try testing.expect(session.usable());
    try testing.expectEqual(Certainty.not_submitted, session.certainty());
    try testing.expect(session.begin(.{ .command = "true" }) == null);
    try testing.expectEqual(@as(u64, 1), session.submissionCount());
    try testing.expectEqual(Phase.not_submitted, session.phase);
    try testing.expectEqual(Certainty.not_submitted, session.certainty());

    const lost = session.noteFailure(error.Transport);
    try testing.expectEqual(error.Transport, lost.kind);
    try testing.expectEqual(Certainty.not_submitted, lost.certainty);
    try testing.expect(session.usable());
    try testing.expectEqual(@as(u64, 1), session.submissionCount());
}

test "a connection lost right after submission reports submitted and poisons" {
    var session = Session.init(testing.allocator, 1024, default_cleanup_ticks);
    defer session.deinit();

    try testing.expect(session.begin(.{ .command = "touch /tmp/may-have-run" }) == null);
    session.markFramed();
    try testing.expectEqual(Phase.in_flight, session.phase);
    try testing.expectEqual(Certainty.submitted, session.certainty());

    const lost = session.noteFailure(error.Transport);
    try testing.expectEqual(error.Transport, lost.kind);
    try testing.expectEqual(Certainty.submitted, lost.certainty);
    try testing.expectEqual(Phase.poisoned, session.phase);
    try testing.expect(!session.usable());

    const again = session.begin(.{ .command = "touch /tmp/may-have-run" }).?;
    try testing.expectEqual(error.Unusable, again.kind);
    try testing.expectEqual(Certainty.not_submitted, again.certainty);
    try testing.expectEqual(@as(u64, 1), session.submissionCount());
}

test "a failure never triggers a replay and a clean reuse is a new command" {
    var session = Session.init(testing.allocator, 1024, default_cleanup_ticks);
    defer session.deinit();

    try testing.expect(session.begin(.{ .command = "first" }) == null);
    session.markFramed();
    session.noteTerminal(.{ .status = 0 });
    try testing.expectEqual(Phase.completed, session.phase);
    try testing.expectEqual(@as(u64, 1), session.submissionCount());

    try testing.expect(session.begin(.{ .command = "second" }) == null);
    try testing.expectEqual(@as(u64, 2), session.submissionCount());
    try testing.expectEqual(Phase.not_submitted, session.phase);
    try testing.expectEqual(
        error.Busy,
        session.begin(.{ .command = "third" }).?.kind,
    );
    try testing.expectEqual(@as(u64, 2), session.submissionCount());
}

test "a local error unrelated to a framed command does not retire it" {
    var session = Session.init(testing.allocator, 1024, default_cleanup_ticks);
    defer session.deinit();

    try testing.expect(session.begin(.{ .command = "sleep 5" }) == null);
    session.markFramed();
    const local = session.noteFailure(error.Local);
    try testing.expectEqual(Certainty.not_submitted, local.certainty);
    try testing.expectEqual(Phase.in_flight, session.phase);
    try testing.expectEqual(error.Busy, session.begin(.{ .command = "true" }).?.kind);
}

test "a refused request is not submitted and leaves the session usable" {
    var session = Session.init(testing.allocator, 1024, default_cleanup_ticks);
    defer session.deinit();

    try testing.expect(session.begin(.{ .command = "env" }) == null);
    session.markFramed();
    const rejected = session.noteRejected();
    try testing.expectEqual(error.Rejected, rejected.kind);
    try testing.expectEqual(Certainty.not_submitted, rejected.certainty);
    try testing.expect(session.usable());
    try testing.expectEqual(Phase.idle, session.phase);
    try testing.expect(session.begin(.{ .command = "true" }) == null);
    try testing.expectEqual(@as(u64, 2), session.submissionCount());
}

test "local admission failures are not submitted and do not poison" {
    var session = Session.init(testing.allocator, 1024, default_cleanup_ticks);
    defer session.deinit();

    for ([_]Request{
        .{ .command = "printf a\x00b" },
        .{ .command = "true", .max_output = 0 },
        .{ .command = "true", .timeout_ms = 0 },
        .{ .command = "true", .environment = &.{.{ .name = "1BAD", .value = "x" }} },
    }) |request| {
        try testing.expect(!validateRequest(request));
        try testing.expectEqual(error.Options, session.begin(request).?.kind);
    }
    try testing.expectEqual(@as(u64, 0), session.submissionCount());
    try testing.expect(session.usable());
    try testing.expect(validateEnvironment(&.{.{ .name = "LC_XSH", .value = "ok" }}));
    var many: [max_environment + 1]Environment = undefined;
    for (&many) |*entry| entry.* = .{ .name = "LC_OK", .value = "ok" };
    try testing.expect(!validateEnvironment(&many));
}

test "a cancelled command sends one TERM and closes after a bounded cleanup" {
    var session = Session.init(testing.allocator, 1024, 8);
    defer session.deinit();

    try testing.expect(session.begin(.{ .command = "sleep 30" }) == null);
    session.markFramed();
    try testing.expectEqual(CleanupAction.send_signal, session.cancel());
    try testing.expectEqual(CleanupAction.none, session.cancel());
    try testing.expect(session.cleanup.term_sent);
    try testing.expectEqual(CleanupAction.none, session.tickCleanup(7));
    try testing.expect(session.usable());
    try testing.expectEqual(CleanupAction.send_close, session.tickCleanup(1));
    try testing.expect(session.cleanup.close_queued);
    try testing.expect(!session.usable());
    try testing.expectEqual(CleanupAction.none, session.tickCleanup(1_000_000));
}

test "a terminal exit report stops cancellation cleanup without poisoning" {
    var session = Session.init(testing.allocator, 1024, 4);
    defer session.deinit();

    try testing.expect(session.begin(.{ .command = "sleep 30" }) == null);
    session.markFramed();
    _ = session.cancel();
    session.noteTerminal(.{ .signal = "TERM" });
    try testing.expectEqual(CleanupAction.none, session.tickCleanup(1_000));
    try testing.expect(session.usable());
    try testing.expectEqual(Phase.completed, session.phase);
}

test "capture bounds each stream independently and refuses an over-limit stream" {
    var capture = Capture.init(4);
    defer capture.deinit(testing.allocator);

    try capture.append(testing.allocator, .stdout, "out");
    try capture.append(testing.allocator, .stderr, "err!");
    try testing.expectEqualStrings("out", capture.stream(.stdout));
    try testing.expectEqualStrings("err!", capture.stream(.stderr));
    try testing.expectError(error.OutputLimit, capture.append(testing.allocator, .stdout, "12345"));
    try testing.expectEqualStrings("out", capture.stream(.stdout));
    try testing.expectError(error.OutputLimit, capture.append(testing.allocator, .stderr, "x"));
    try testing.expectEqualStrings("err!", capture.stream(.stderr));

    capture.reset();
    try capture.append(testing.allocator, .stdout, "1234");
    try testing.expectEqualStrings("1234", capture.stream(.stdout));
}

test "an output-limit failure is submitted and poisons the session" {
    var session = Session.init(testing.allocator, 4, default_cleanup_ticks);
    defer session.deinit();

    try testing.expect(session.begin(.{ .command = "head -c 100 /dev/zero" }) == null);
    session.markFramed();
    try testing.expectError(error.OutputLimit, session.capture.append(testing.allocator, .stdout, "12345"));
    const failure = session.noteFailure(error.OutputLimit);
    try testing.expectEqual(Certainty.submitted, failure.certainty);
    try testing.expect(!session.usable());
}
