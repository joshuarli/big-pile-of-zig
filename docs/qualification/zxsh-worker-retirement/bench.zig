const std = @import("std");
const retirement = @import("worker_retirement.zig");

const Worker = struct {
    seq: u64,
    tid: std.Thread.Id = 0,
    retirement: ?retirement.Identity = null,

    fn run(worker: *Worker, enabled: bool) void {
        worker.seq +%= 1;
        worker.tid = std.Thread.getCurrentId();
        if (enabled) worker.retirement = retirement.Identity.current(std.Io.Threaded.global_single_threaded.io());
    }
};

pub fn main(init: std.process.Init) !void {
    const io = std.Io.Threaded.global_single_threaded.io();
    var args = init.minimal.args.iterate();
    _ = args.next();
    const enabled = std.mem.eql(u8, args.next().?, "fence");
    const rounds = try std.fmt.parseUnsigned(usize, args.next().?, 10);
    const before_fd = try countFd(io);
    var residual: usize = 0;
    var missing_identity: usize = 0;
    const start = std.Io.Clock.Timestamp.now(io, .awake);
    for (0..rounds) |round| {
        var workers: [4]Worker = @splat(.{ .seq = round });
        var threads: [4]std.Thread = undefined;
        for (&workers, &threads) |*worker, *thread| thread.* = try std.Thread.spawn(.{}, Worker.run, .{ worker, enabled });
        for (threads) |thread| thread.join();
        for (&workers) |*worker| {
            if (worker.seq != round + 1) return error.WorkerData;
            if (enabled and worker.retirement == null) missing_identity += 1;
        }
        if (enabled and !retirement.wait(io, &workers)) return error.WorkerNotRetired;
        const dir = try std.Io.Dir.openDirAbsolute(io, "/proc/self/task", .{ .iterate = true });
        defer dir.close(io);
        var entries = dir.iterateAssumeFirstIteration();
        while (try entries.next(io)) |entry| {
            const tid = std.fmt.parseUnsigned(std.Thread.Id, entry.name, 10) catch continue;
            for (&workers) |*worker| if (tid == worker.tid) {
                residual += 1;
                break;
            };
        }
    }
    const elapsed = start.durationTo(.now(io, .awake)).raw.toNanoseconds();
    const after_fd = try countFd(io);
    std.debug.print("rounds={} residual={} missing_identity={} fd_before={} fd_after={} elapsed_ns={}\n", .{ rounds, residual, missing_identity, before_fd, after_fd, elapsed });
    if (before_fd != after_fd) return error.FdLeak;
    if (enabled and (residual != 0 or missing_identity != 0)) return error.FenceFailed;
}

fn countFd(io: std.Io) !usize {
    const dir = try std.Io.Dir.openDirAbsolute(io, "/proc/self/fd", .{ .iterate = true });
    defer dir.close(io);
    var entries = dir.iterateAssumeFirstIteration();
    var count: usize = 0;
    while (try entries.next(io) != null) count += 1;
    return count;
}

