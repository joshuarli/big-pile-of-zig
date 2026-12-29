// Append this control to an isolated copy of the candidate's helper, then run
// the same pinned Linux-musl Zig test command on that copy. The candidate
// itself remains unchanged. On Linux 6.18.64 both original and appended
// tests passed; a live child was identified and the owned CLOEXEC fd closed.

test "live worker identity pins the proc entry and closes on join" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const io = std.Io.Threaded.global_single_threaded.io();
    const linux = std.os.linux;
    const Worker = struct {
        retirement: ?Identity = null,
        started: std.atomic.Value(bool) = .init(false),
        stopping: std.atomic.Value(bool) = .init(false),

        fn run(worker: *@This()) void {
            worker.retirement = Identity.current(std.Io.Threaded.global_single_threaded.io());
            worker.started.store(true, .release);
            while (!worker.stopping.load(.acquire)) std.Thread.yield() catch {};
        }
    };
    var workers = [_]Worker{.{}};
    const handle = try std.Thread.spawn(.{}, Worker.run, .{&workers[0]});
    var joined = false;
    defer if (!joined) {
        workers[0].stopping.store(true, .release);
        handle.join();
        if (workers[0].retirement) |identity| identity.task.close(io);
    };
    while (!workers[0].started.load(.acquire)) std.Thread.yield() catch {};
    const identity = workers[0].retirement orelse return error.MissingProcIdentity;
    try std.testing.expect(identity.tid != std.Thread.getCurrentId());
    try std.testing.expect(!waitUntil(io, &workers, 0));
    const flags = linux.fcntl(identity.task.handle, linux.F.GETFD, 0);
    try std.testing.expect(linux.errno(flags) == .SUCCESS);
    try std.testing.expect(flags & linux.FD_CLOEXEC != 0);
    workers[0].stopping.store(true, .release);
    handle.join();
    joined = true;
    try std.testing.expect(wait(io, &workers));
    try std.testing.expect(linux.errno(linux.fcntl(identity.task.handle, linux.F.GETFD, 0)) == .BADF);
}
