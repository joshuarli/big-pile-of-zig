//! Budgets and cooperative cancellation for one extraction.
//!
//! Every charge records its first failure in `failure`, so a charge made
//! from inside an `Io.Reader` can report a coarse I/O error there and still
//! give the caller the precise reason afterwards.
const std = @import("std");
const Cancellation = @import("rootfs").transfer.Cancellation;

const gib: u64 = 1 << 30;

pub const Limits = struct {
    total_output: u64 = 256 * gib,
    entry_output: u64 = 64 * gib,
    entries: u64 = 4_194_304,
    index_bytes: u64 = 256 << 20,
    workspace_bytes: u64 = gib,
};

pub const Budget = struct {
    limits: Limits,
    total_output: u64 = 0,
    index_bytes: u64 = 0,
    workspace_bytes: u64 = 0,
    entries: u64 = 0,
    failure: ?anyerror = null,
    cancellation: ?*const Cancellation = null,
    /// Checkpoint hook for deterministic cancellation in tests.
    hook: ?*const fn (*Budget) void = null,
    hook_context: ?*anyopaque = null,

    pub fn init(limits: Limits, cancellation: ?*const Cancellation) Budget {
        return .{ .limits = limits, .cancellation = cancellation };
    }

    pub fn checkpoint(self: *Budget) !void {
        if (self.failure) |failure| return failure;
        if (self.hook) |hook| hook(self);
        if (self.cancellation) |cancellation| {
            cancellation.check() catch |err| {
                self.failure = err;
                return err;
            };
        }
    }

    pub fn chargeOutput(self: *Budget, bytes: u64) !void {
        if (self.failure) |failure| return failure;
        const total = std.math.add(u64, self.total_output, bytes) catch {
            self.failure = error.LimitExceeded;
            return error.LimitExceeded;
        };
        if (total > self.limits.total_output) {
            self.total_output = total;
            self.failure = error.LimitExceeded;
            return error.LimitExceeded;
        }
        self.total_output = total;
    }

    pub fn chargeIndex(self: *Budget, bytes: u64) !void {
        if (self.failure) |failure| return failure;
        const total = std.math.add(u64, self.index_bytes, bytes) catch {
            self.failure = error.LimitExceeded;
            return error.LimitExceeded;
        };
        if (total > self.limits.index_bytes) {
            self.index_bytes = total;
            self.failure = error.LimitExceeded;
            return error.LimitExceeded;
        }
        self.index_bytes = total;
    }

    pub fn releaseIndex(self: *Budget, bytes: u64) void {
        self.index_bytes -|= bytes;
    }

    /// Charges live extraction scratch. The charge stays until the matching
    /// `releaseWorkspace`, so `workspace_bytes` is the live total.
    pub fn chargeWorkspace(self: *Budget, bytes: u64) !void {
        if (self.failure) |failure| return failure;
        const total = std.math.add(u64, self.workspace_bytes, bytes) catch {
            self.failure = error.LimitExceeded;
            return error.LimitExceeded;
        };
        if (total > self.limits.workspace_bytes) {
            self.failure = error.LimitExceeded;
            return error.LimitExceeded;
        }
        self.workspace_bytes = total;
    }

    pub fn releaseWorkspace(self: *Budget, bytes: u64) void {
        self.workspace_bytes -|= bytes;
    }

    pub fn countEntry(self: *Budget) !void {
        if (self.failure) |failure| return failure;
        self.entries += 1;
        if (self.entries > self.limits.entries) {
            self.failure = error.LimitExceeded;
            return error.LimitExceeded;
        }
    }

    pub fn declareEntrySize(self: *Budget, size: u64) !void {
        if (size > self.limits.entry_output) {
            self.failure = error.LimitExceeded;
            return error.LimitExceeded;
        }
    }
};
