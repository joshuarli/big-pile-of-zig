//! Evaluator-owned bounded network runtime.
//!
//! One deadline is captured at admission and carried through DNS, connect,
//! handshake and transfer. Active and pending work is bounded; cancellation
//! is observed in every phase; each operation has exactly one terminal
//! completion. A handle owns the completed result until it is retired, and an
//! operation is reclaimed only once its work, timers, callbacks and races have
//! drained.

const std = @import("std");
const Io = std.Io;

pub const Config = struct {
    max_active: usize = 8,
    max_pending: usize = 16,
};

pub const Phase = enum { dns, connect, handshake, transfer };

pub const Failure = error{
    OutOfMemory,
    AdmissionRejected,
    ConcurrencyUnavailable,
    InvalidHandle,
    OperationTimedOut,
    Canceled,
    DnsFailed,
    ConnectFailed,
    HandshakeFailed,
    TransferFailed,
};

pub const PhaseError = error{
    OperationTimedOut,
    Canceled,
    DnsFailed,
    ConnectFailed,
    HandshakeFailed,
    TransferFailed,
};

pub const Operation = struct {
    id: u64,
    runtime: *Runtime,
    ctx: *anyopaque,
    steps: Steps,
    deadline: Io.Timeout,
    completion: Completion,
    cancel_event: Io.Event = .unset,
    terminal: std.atomic.Value(bool) = .init(false),
    resource: std.atomic.Value(?*anyopaque) = .init(null),
    active_slot: bool = false,
    refs: std.atomic.Value(usize) = .init(1),
    retired: std.atomic.Value(bool) = .init(false),
    drained: std.atomic.Value(bool) = .init(false),

    /// Registers a resource created by a phase. A registration made after
    /// terminal completion releases the resource immediately: this is how a
    /// connection that finishes after cancellation is closed.
    pub fn registerResource(self: *Operation, io: Io, resource: *anyopaque) void {
        _ = self.runtime.counters.resources_acquired.fetchAdd(1, .monotonic);

        const previous = self.resource.swap(resource, .acq_rel);
        if (previous) |old| self.runtime.releaseOne(self, io, old);
        if (self.isTerminal()) self.runtime.releaseResource(self, io);
    }

    pub fn isTerminal(self: *const Operation) bool {
        return self.terminal.load(.acquire);
    }
};

pub const Callback = *const fn (*Operation, Io) PhaseError!void;
pub const Release = *const fn (*anyopaque, Io, *anyopaque) void;

pub const Steps = struct {
    ctx: *anyopaque = undefined,
    dns: Callback,
    connect: Callback,
    handshake: Callback,
    transfer: Callback,
    release: ?Release = null,
};

pub const Result = union(enum) {
    pending,
    ok,
    failed: Failure,
};

pub const Completion = struct {
    id: u64,
    phase: Phase = .dns,
    result: Result = .pending,
    event: Io.Event = .unset,
};

/// Owns one completed result allocated by the runtime. `wait` and `cancel`
/// accept it only until `Runtime.retire` releases that ownership; stale
/// handles return `error.InvalidHandle` instead of touching reclaimed storage.
pub const Handle = struct {
    id: u64,
    completion: *Completion,
};

pub const Counters = struct {
    tasks_started: std.atomic.Value(usize) = .init(0),
    tasks_finished: std.atomic.Value(usize) = .init(0),
    timers_started: std.atomic.Value(usize) = .init(0),
    timers_finished: std.atomic.Value(usize) = .init(0),
    resources_acquired: std.atomic.Value(usize) = .init(0),
    resources_released: std.atomic.Value(usize) = .init(0),
    completions: std.atomic.Value(usize) = .init(0),
    operations_reclaimed: std.atomic.Value(usize) = .init(0),

    pub fn liveTasks(self: *const Counters) usize {
        return self.tasks_started.load(.monotonic) - self.tasks_finished.load(.monotonic);
    }
    pub fn liveTimers(self: *const Counters) usize {
        return self.timers_started.load(.monotonic) - self.timers_finished.load(.monotonic);
    }
    pub fn liveResources(self: *const Counters) usize {
        return self.resources_acquired.load(.monotonic) - self.resources_released.load(.monotonic);
    }
    pub fn completionCount(self: *const Counters) usize {
        return self.completions.load(.monotonic);
    }
    pub fn reclaimedCount(self: *const Counters) usize {
        return self.operations_reclaimed.load(.monotonic);
    }
};

pub const Snapshot = struct {
    admitted: usize,
    active: usize,
    pending: usize,
    operations: usize,
    retained_operations: usize,
    in_flight: usize,
    next_id: u64,
};

pub const QuiescePending = struct {
    retained: usize,
    live_tasks: usize,
    live_timers: usize,
    in_flight: usize,
};

pub const Quiesce = union(enum) {
    drained: struct { reclaimed: usize },
    incomplete: QuiescePending,
    timed_out: QuiescePending,
};

pub const Runtime = struct {
    allocator: std.mem.Allocator,
    config: Config,
    mutex: Io.Mutex = .init,
    permits: Io.Semaphore,
    group: Io.Group = .init,
    operations: std.AutoHashMap(u64, *Operation),
    counters: Counters = .{},
    admitted: usize = 0,
    active: usize = 0,
    pending: usize = 0,
    next_id: u64 = 1,
    in_flight: std.atomic.Value(usize) = .init(0),

    pub fn init(allocator: std.mem.Allocator, config: Config) Runtime {
        return .{
            .allocator = allocator,
            .config = config,
            .permits = .{ .permits = config.max_active },
            .operations = std.AutoHashMap(u64, *Operation).init(allocator),
        };
    }

    /// Cancels and joins every admitted operation, then releases their state.
    pub fn deinit(self: *Runtime, io: Io) void {
        var it = self.operations.iterator();
        while (it.next()) |entry| entry.value_ptr.*.cancel_event.set(io);
        self.group.cancel(io);
        it = self.operations.iterator();
        while (it.next()) |entry| self.finish(entry.value_ptr.*, io, .{ .failed = error.Canceled });
        it = self.operations.iterator();
        while (it.next()) |entry| self.allocator.destroy(entry.value_ptr.*);
        self.operations.deinit();
        self.* = undefined;
    }

    /// Admits an operation or rejects it when the active and pending bounds
    /// are full. The deadline becomes an absolute timestamp here, so a long
    /// admission queue cannot extend the operation's lifetime. Completed and
    /// retired operations whose races have drained are reclaimed first.
    /// Returns `error.ConcurrencyUnavailable` if work cannot be dispatched
    /// concurrently; no operation or admission remains in that case.
    pub fn submit(self: *Runtime, io: Io, steps: Steps, deadline: Io.Timeout) Failure!Handle {
        _ = self.collect(io);
        self.mutex.lockUncancelable(io);
        if (self.admitted >= self.config.max_active + self.config.max_pending) {
            self.mutex.unlock(io);
            return error.AdmissionRejected;
        }

        const op = self.allocator.create(Operation) catch {
            self.mutex.unlock(io);
            return error.OutOfMemory;
        };
        op.* = .{
            .id = self.next_id,
            .runtime = self,
            .ctx = steps.ctx,
            .steps = steps,
            .deadline = deadline.toDeadline(io),
            .completion = .{ .id = self.next_id },
        };
        self.operations.put(op.id, op) catch {
            self.mutex.unlock(io);
            self.allocator.destroy(op);
            return error.OutOfMemory;
        };
        self.next_id += 1;
        self.admitted += 1;
        self.pending += 1;
        const handle = Handle{ .id = op.id, .completion = &op.completion };
        self.mutex.unlock(io);
        _ = self.in_flight.fetchAdd(1, .acq_rel);
        self.group.concurrent(io, runOperation, .{ self, op, io }) catch {
            self.mutex.lockUncancelable(io);
            const removed = self.operations.remove(op.id);
            std.debug.assert(removed);
            self.admitted -= 1;
            self.pending -= 1;
            _ = self.in_flight.fetchSub(1, .acq_rel);
            self.mutex.unlock(io);
            self.allocator.destroy(op);
            return error.ConcurrencyUnavailable;
        };
        return handle;
    }

    /// Requests cancellation in the current phase. Idempotent: only the first
    /// terminal writer is observed by the caller. A retired handle is a no-op.
    pub fn cancel(self: *Runtime, io: Io, handle: Handle) void {
        const op = self.retainHandle(io, handle) orelse return;
        defer self.releaseRef(op, io);
        op.cancel_event.set(io);
        self.finish(op, io, .{ .failed = error.Canceled });
    }

    /// Relinquishes the handle's ownership of its completed result. The first
    /// call retires it; later calls and stale handles report no ownership.
    pub fn retire(self: *Runtime, io: Io, handle: Handle) bool {
        self.mutex.lockUncancelable(io);
        const op = self.operations.get(handle.id) orelse {
            self.mutex.unlock(io);
            return false;
        };
        if (op.retired.swap(true, .acq_rel)) {
            self.mutex.unlock(io);
            return false;
        }
        self.mutex.unlock(io);
        self.releaseRef(op, io);
        return true;
    }

    /// Blocks until the operation has completed. Repeated waits observe the
    /// same terminal result while the handle's ownership is valid. A retired
    /// handle reports `error.InvalidHandle` without reading reclaimed storage.
    pub fn wait(self: *Runtime, io: Io, handle: Handle) Result {
        const op = self.retainHandle(io, handle) orelse return .{ .failed = error.InvalidHandle };
        defer self.releaseRef(op, io);
        op.completion.event.wait(io) catch return .{ .failed = error.Canceled };
        return op.completion.result;
    }

    /// Reclaims every retired, terminal operation whose races have drained and
    /// waits for outstanding work and timers. Use `quiesceResult` to inspect
    /// whether cleanup completed, live handles remain, or the work did not
    /// drain within the polling budget.
    pub fn quiesce(self: *Runtime, io: Io) void {
        _ = self.quiesceResult(io);
    }

    /// Returns `drained` only when no operation is retained; live handles
    /// produce `incomplete` and an operation that does not drain within the
    /// polling budget produces `timed_out`.
    pub fn quiesceResult(self: *Runtime, io: Io) Quiesce {
        var reclaimed: usize = 0;
        for (0..200) |_| {
            reclaimed += self.collect(io);
            const detail = self.quiesceDetail(io);
            if (detail.in_flight == 0 and detail.live_tasks == 0 and detail.live_timers == 0) {
                if (detail.retained == 0) return .{ .drained = .{ .reclaimed = reclaimed } };
                return .{ .incomplete = detail };
            }
            (Io.Timeout{ .duration = .{ .raw = .fromMilliseconds(1), .clock = .awake } }).sleep(io) catch {
                return .{ .timed_out = self.quiesceDetail(io) };
            };
        }
        reclaimed += self.collect(io);
        return .{ .timed_out = self.quiesceDetail(io) };
    }

    pub fn snapshot(self: *Runtime, io: Io) Snapshot {
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);
        const count = self.operations.count();
        return .{
            .admitted = self.admitted,
            .active = self.active,
            .pending = self.pending,
            .operations = count,
            .retained_operations = count,
            .in_flight = self.in_flight.load(.acquire),
            .next_id = self.next_id,
        };
    }

    fn quiesceDetail(self: *Runtime, io: Io) QuiescePending {
        const snap = self.snapshot(io);
        return .{
            .retained = snap.operations,
            .live_tasks = self.counters.liveTasks(),
            .live_timers = self.counters.liveTimers(),
            .in_flight = snap.in_flight,
        };
    }

    fn retainHandle(self: *Runtime, io: Io, handle: Handle) ?*Operation {
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);
        const op = self.operations.get(handle.id) orelse return null;
        if (op.retired.load(.acquire)) return null;
        _ = op.refs.fetchAdd(1, .acq_rel);
        return op;
    }

    fn releaseRef(self: *Runtime, op: *Operation, io: Io) void {
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);
        const previous = op.refs.fetchSub(1, .acq_rel);
        std.debug.assert(previous != 0);
        if (previous == 1) _ = self.reclaimEligibleLocked(op);
    }

    fn drainOperation(self: *Runtime, op: *Operation, io: Io) void {
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);
        op.drained.store(true, .release);
        _ = self.in_flight.fetchSub(1, .acq_rel);
        _ = self.reclaimEligibleLocked(op);
    }

    fn collect(self: *Runtime, io: Io) usize {
        var total: usize = 0;
        while (self.collectOne(io)) total += 1;
        return total;
    }

    fn collectOne(self: *Runtime, io: Io) bool {
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);
        var it = self.operations.iterator();
        while (it.next()) |entry| {
            if (self.reclaimEligibleLocked(entry.value_ptr.*)) return true;
        }
        return false;
    }

    fn reclaimEligibleLocked(self: *Runtime, op: *Operation) bool {
        if (!op.isTerminal() or !op.drained.load(.acquire) or op.refs.load(.acquire) != 0) return false;
        _ = self.operations.remove(op.id);
        self.allocator.destroy(op);
        _ = self.counters.operations_reclaimed.fetchAdd(1, .monotonic);
        return true;
    }

    /// The single terminal writer. An atomic guard makes a deadline, a cancel
    /// and a phase failure all converge on one completion and one release.
    fn finish(self: *Runtime, op: *Operation, io: Io, result: Result) void {
        if (op.terminal.cmpxchgStrong(false, true, .acq_rel, .acquire) != null) return;
        op.completion.result = result;
        _ = self.counters.completions.fetchAdd(1, .monotonic);

        self.releaseResource(op, io);

        self.mutex.lockUncancelable(io);
        var return_permit = false;
        if (op.active_slot) {
            self.active -= 1;
            op.active_slot = false;
            return_permit = true;
        } else {
            self.pending -= 1;
        }
        self.admitted -= 1;
        self.mutex.unlock(io);
        if (return_permit) self.permits.post(io);
        op.completion.event.set(io);
    }

    fn releaseResource(self: *Runtime, op: *Operation, io: Io) void {
        if (op.resource.swap(null, .acq_rel)) |resource| self.releaseOne(op, io, resource);
    }

    fn releaseOne(self: *Runtime, op: *Operation, io: Io, resource: *anyopaque) void {
        if (op.steps.release) |release| release(op.ctx, io, resource);
        _ = self.counters.resources_released.fetchAdd(1, .monotonic);

    }

    const Race = union(enum) {
        work: void,
        deadline: Io.Cancelable!void,
        cancel: Io.Cancelable!void,
    };

    fn runOperation(self: *Runtime, op: *Operation, io: Io) void {
        defer self.drainOperation(op, io);
        var results: [3]Race = undefined;
        var race: Io.Select(Race) = .init(io, &results);

        race.concurrent(.work, workTask, .{ self, op, io }) catch {
            self.finish(op, io, .{ .failed = error.ConcurrencyUnavailable });
            return;
        };
        // An unbounded operation must not race a clock: a `.none` sleep is a
        // cancellation point, not a deadline, and a spurious wake would end
        // work the caller deliberately left unbounded.
        if (op.deadline != .none) race.concurrent(.deadline, deadlineTask, .{ self, op, io }) catch {
            self.finish(op, io, .{ .failed = error.ConcurrencyUnavailable });
            drain(&race);
            return;
        };
        race.concurrent(.cancel, cancelTask, .{ op, io }) catch {
            self.finish(op, io, .{ .failed = error.ConcurrencyUnavailable });
            drain(&race);
            return;
        };

        const first = race.await() catch {
            self.finish(op, io, .{ .failed = error.Canceled });
            drain(&race);
            return;
        };
        switch (first) {
            .work => {},
            .deadline => |slept| {
                var canceled = false;
                slept catch |err| switch (err) {
                    error.Canceled => {
                        canceled = true;
                    },
                };
                var result: Result = .{ .failed = error.OperationTimedOut };
                if (canceled) result = .{ .failed = error.Canceled };
                self.finish(op, io, result);
            },
            .cancel => |waited| {
                _ = waited catch |err| switch (err) {
                    error.Canceled => {},
                };
                self.finish(op, io, .{ .failed = error.Canceled });
            },
        }
        drain(&race);
    }

    fn workTask(self: *Runtime, op: *Operation, io: Io) void {
        _ = self.counters.tasks_started.fetchAdd(1, .monotonic);

        defer _ = self.counters.tasks_finished.fetchAdd(1, .monotonic);


        self.permits.wait(io) catch return;
        self.mutex.lockUncancelable(io);
        if (op.isTerminal()) {
            self.mutex.unlock(io);
            self.permits.post(io);
            return;
        }
        self.pending -= 1;
        self.active += 1;
        op.active_slot = true;
        self.mutex.unlock(io);

        const callbacks = [_]Callback{
            op.steps.dns,
            op.steps.connect,
            op.steps.handshake,
            op.steps.transfer,
        };
        const phases = [_]Phase{ .dns, .connect, .handshake, .transfer };
        for (callbacks, phases) |callback, phase| {
            if (op.isTerminal()) return;
            op.completion.phase = phase;
            callback(op, io) catch |err| {
                self.finish(op, io, .{ .failed = mapError(err) });
                return;
            };
        }
        self.finish(op, io, .ok);
    }

    fn deadlineTask(self: *Runtime, op: *Operation, io: Io) Io.Cancelable!void {
        _ = self.counters.timers_started.fetchAdd(1, .monotonic);

        defer _ = self.counters.timers_finished.fetchAdd(1, .monotonic);

        return op.deadline.sleep(io);
    }

    fn cancelTask(op: *Operation, io: Io) Io.Cancelable!void {
        return op.cancel_event.wait(io);
    }

    fn drain(race: *Io.Select(Race)) void {
        while (race.cancel()) |_| {}
    }

    fn mapError(err: PhaseError) Failure {
        return switch (err) {
            error.DnsFailed => error.DnsFailed,
            error.ConnectFailed => error.ConnectFailed,
            error.HandshakeFailed => error.HandshakeFailed,
            error.TransferFailed => error.TransferFailed,
            error.OperationTimedOut => error.OperationTimedOut,
            error.Canceled => error.Canceled,
        };
    }
};
