//! Linux pthread join may return when the kernel clears the thread's TID,
//! before procfs stops listing it. Track only the workers this stage owns.

const std = @import("std");
const builtin = @import("builtin");

pub const Identity = struct {
    tid: std.Thread.Id,
    inode: std.Io.File.INode,
    task: std.Io.Dir,

    pub fn current(io: std.Io) ?Identity {
        if (builtin.os.tag != .linux) return null;
        // Keep the proc dentry alive until the stage has checked its inode.
        const task = std.Io.Dir.openDirAbsolute(io, "/proc/thread-self", .{}) catch return null;
        const stat = task.stat(io) catch {
            task.close(io);
            return null;
        };
        return .{ .tid = std.Thread.getCurrentId(), .inode = stat.inode, .task = task };
    }

    fn matches(identity: Identity, entry: std.Io.Dir.Entry) bool {
        if (identity.inode != entry.inode) return false;
        const tid = std.fmt.parseUnsigned(std.Thread.Id, entry.name, 10) catch return false;
        return identity.tid == tid;
    }
};

/// Call only after joining all supplied workers. Missing procfs does not change
/// the ordinary join contract. Once observed, an unretired worker is an error
/// rather than an unbounded wait (e.g. a debugger can hold a dying task).
pub fn wait(io: std.Io, workers: anytype) bool {
    if (builtin.os.tag != .linux) return true;
    defer for (workers) |*worker| {
        if (worker.retirement) |identity| identity.task.close(io);
    };
    return waitUntil(io, workers, 25 * std.time.ns_per_ms);
}

fn waitUntil(io: std.Io, workers: anytype, timeout_ns: i96) bool {
    if (builtin.os.tag != .linux) return true;
    for (workers) |*worker| {
        if (worker.retirement != null) break;
    } else return true;

    const tasks = std.Io.Dir.openDirAbsolute(io, "/proc/self/task", .{ .iterate = true }) catch return true;
    defer tasks.close(io);
    var entries = tasks.iterateAssumeFirstIteration();
    var started: ?std.Io.Clock.Timestamp = null;
    while (true) {
        const visible = scan: {
            while (entries.next(io) catch return started == null) |entry| {
                for (workers) |*worker| {
                    const identity = worker.retirement orelse continue;
                    if (identity.matches(entry)) break :scan true;
                }
            }
            break :scan false;
        };
        if (!visible) return true;

        const now: std.Io.Clock.Timestamp = .now(io, .awake);
        if (started) |first| {
            if (first.durationTo(now).raw.toNanoseconds() >= timeout_ns) return false;
            std.Io.sleep(io, .fromMicroseconds(50), .awake) catch return false;
        } else {
            if (timeout_ns == 0) return false;
            started = now;
            std.Thread.yield() catch {};
        }
        entries = tasks.iterate();
    }
}

test "worker retirement distinguishes a reused tid and ignores other tasks" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const io = std.Io.Threaded.global_single_threaded.io();
    const self = Identity.current(io) orelse return error.SkipZigTest;
    defer self.task.close(io);
    const Worker = struct { retirement: ?Identity };
    try std.testing.expect(!waitUntil(io, &[_]Worker{.{ .retirement = self }}, 0));
    const reused: Identity = .{ .tid = self.tid, .inode = self.inode +% 1, .task = self.task };
    try std.testing.expect(waitUntil(io, &[_]Worker{.{ .retirement = reused }}, 0));
    try std.testing.expect(waitUntil(io, &[_]Worker{.{ .retirement = null }}, 0));
}
