//! Owned network jobs: `net.start` admits one, and `NetJob.wait`, `NetJob.cancel`
//! or the release of its last reference consumes it. XSH admits at most 64
//! live jobs and 64 MiB of reserved response bytes per evaluator, and a job's
//! aliases share its single consumption.
const std = @import("std");

pub const max_live = 64;
pub const max_reserved_bytes: u64 = 64 * 1024 * 1024;
pub const overload_kind = "net-overload";
pub const overload_message = "network job admission or buffered-response capacity is full";
pub const not_live_kind = "net-job-not-live";

/// The message XSH gives for a job that was already consumed.
pub fn notLiveMessage(arena: std.mem.Allocator, id: u64) error{OutOfMemory}![]const u8 {
    return std.fmt.allocPrint(arena, "NetJob {d} is no longer live", .{id});
}

/// The live jobs of one evaluator. `Value` is the evaluator's value type
/// and `Transfer` its handle on a transfer still in flight; a job holds the
/// reference to its outcome or its transfer until it is consumed.
pub fn Jobs(comptime Value: type, comptime Transfer: type) type {
    return struct {
        const Self = @This();

        pub const Outcome = union(enum) { done: Value, running: Transfer };

        pub const Job = struct {
            refs: u32 = 1,
            id: u64,
            reserved: u64,
            outcome: ?Outcome,
            /// A `wait` for it goes on, or a hook has interrupted one.
            awaited: bool = false,
        };

        live: usize = 0,
        reserved: u64 = 0,
        next_id: u64 = 1,

        /// Reserves room for one job whose response may hold `reserved` bytes.
        pub fn admit(self: *Self, reserved: u64) bool {
            if (self.live >= max_live or reserved > max_reserved_bytes or reserved > max_reserved_bytes - self.reserved) return false;
            self.live += 1;
            self.reserved += reserved;
            return true;
        }

        /// Returns an admitted reservation that no job took.
        pub fn unadmit(self: *Self, reserved: u64) void {
            self.live -= 1;
            self.reserved -= reserved;
        }

        /// A job for an admitted reservation, taking the reference to `outcome`.
        pub fn create(self: *Self, gpa: std.mem.Allocator, reserved: u64, outcome: Outcome) error{OutOfMemory}!*Job {
            const job = try gpa.create(Job);
            job.* = .{ .id = self.next_id, .reserved = reserved, .outcome = outcome };
            self.next_id += 1;
            return job;
        }

        /// Consumes `job` and hands back its outcome, or null when it was
        /// already consumed.
        pub fn take(self: *Self, job: *Job) ?Outcome {
            const outcome = job.outcome orelse return null;
            job.outcome = null;
            self.unadmit(job.reserved);
            return outcome;
        }
    };
}

const TestJobs = Jobs(u8, void);

test "admission counts live jobs and reserved bytes" {
    var jobs: TestJobs = .{};
    for (0..max_live) |_| try std.testing.expect(jobs.admit(1));
    try std.testing.expect(!jobs.admit(1));
    jobs.unadmit(1);
    try std.testing.expect(jobs.admit(1));
    var bytes: TestJobs = .{};
    try std.testing.expect(!bytes.admit(max_reserved_bytes + 1));
    try std.testing.expect(bytes.admit(max_reserved_bytes - 4));
    try std.testing.expect(bytes.admit(4));
    try std.testing.expect(!bytes.admit(1));
}

test "a job is consumed once and releases its admission" {
    const gpa = std.testing.allocator;
    var jobs: TestJobs = .{};
    try std.testing.expect(jobs.admit(10));
    const job = try jobs.create(gpa, 10, .{ .done = 7 });
    defer gpa.destroy(job);
    try std.testing.expectEqual(@as(u64, 1), job.id);
    try std.testing.expectEqual(@as(?TestJobs.Outcome, .{ .done = 7 }), jobs.take(job));
    try std.testing.expectEqual(@as(?TestJobs.Outcome, null), jobs.take(job));
    try std.testing.expectEqual(@as(usize, 0), jobs.live);
    try std.testing.expectEqual(@as(u64, 0), jobs.reserved);
}
