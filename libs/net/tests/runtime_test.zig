const std = @import("std");
const net = @import("net");
const Io = std.Io;
const testing = std.testing;

const Gate = struct {
    entered: Io.Event = .unset,
    release: Io.Event = .unset,

    fn wait(self: *Gate, io: Io) void {
        self.entered.set(io);
        self.release.wait(io) catch {};
    }
    fn open(self: *Gate, io: Io) void {
        self.release.set(io);
    }
};

const PhaseCtx = struct {
    gates: [4]Gate = .{ .{}, .{}, .{}, .{} },
    entered: std.atomic.Value(usize) = .init(0),
    resource: usize = 0,
    closed: std.atomic.Value(usize) = .init(0),

    fn openAll(self: *PhaseCtx, io: Io) void {
        for (&self.gates) |*gate| gate.open(io);
    }

    fn steps(self: *PhaseCtx) net.Steps {
        return .{
            .ctx = self,
            .dns = dnsPhase,
            .connect = connectPhase,
            .handshake = handshakePhase,
            .transfer = transferPhase,
            .release = releaseResource,
        };
    }
};

fn waitGate(op: *net.Operation, io: Io, index: usize) void {
    const ctx: *PhaseCtx = @ptrCast(@alignCast(op.ctx));
    _ = ctx.entered.fetchAdd(1, .monotonic);
    ctx.gates[index].wait(io);
}

fn dnsPhase(op: *net.Operation, io: Io) net.PhaseError!void {
    waitGate(op, io, 0);
    const ctx: *PhaseCtx = @ptrCast(@alignCast(op.ctx));
    op.registerResource(io, @ptrCast(&ctx.resource));
}
fn connectPhase(op: *net.Operation, io: Io) net.PhaseError!void {
    waitGate(op, io, 1);
}
fn handshakePhase(op: *net.Operation, io: Io) net.PhaseError!void {
    waitGate(op, io, 2);
}
fn transferPhase(op: *net.Operation, io: Io) net.PhaseError!void {
    waitGate(op, io, 3);
}
fn releaseResource(ctx_ptr: *anyopaque, io: Io, resource: *anyopaque) void {
    _ = io;
    _ = resource;
    const ctx: *PhaseCtx = @ptrCast(@alignCast(ctx_ptr));
    _ = ctx.closed.fetchAdd(1, .monotonic);
}

fn timeout(ms: u64) Io.Timeout {
    return .{ .duration = .{ .raw = .fromMilliseconds(@intCast(ms)), .clock = .awake } };
}

fn expectFailure(result: net.Result, expected: net.Failure) !void {
    switch (result) {
        .failed => |actual| try testing.expectEqual(expected, actual),
        else => return error.UnexpectedResult,
    }
}

fn expectOk(result: net.Result) !void {
    switch (result) {
        .ok => {},
        else => return error.UnexpectedResult,
    }
}

test "a deadline in dns completes exactly once and releases all counters" {
    const io = testing.io;
    var ctx: PhaseCtx = .{};
    var rt = net.Runtime.init(testing.allocator, .{ .max_active = 2, .max_pending = 2 });
    defer rt.deinit(io);

    const handle = try rt.submit(io, ctx.steps(), timeout(5));
    try expectFailure(rt.wait(io, handle), error.OperationTimedOut);
    try expectFailure(rt.wait(io, handle), error.OperationTimedOut);
    try testing.expectEqual(@as(usize, 1), rt.counters.completionCount());
    const snap = rt.snapshot(io);
    try testing.expectEqual(@as(usize, 0), snap.admitted);
    try testing.expectEqual(@as(usize, 0), snap.active);
    try testing.expectEqual(@as(usize, 0), snap.pending);
    switch (rt.quiesceResult(io)) {
        .incomplete => |pending| try testing.expectEqual(@as(usize, 1), pending.retained),
        else => return error.UnexpectedQuiesce,
    }
    try testing.expect(rt.retire(io, handle));
    switch (rt.quiesceResult(io)) {
        .drained => {},
        else => return error.UnexpectedQuiesce,
    }
    try testing.expectEqual(@as(usize, 1), rt.counters.reclaimedCount());
    try testing.expectEqual(@as(usize, 0), rt.counters.liveTasks());
    try testing.expectEqual(@as(usize, 0), rt.counters.liveTimers());
    try testing.expectEqual(@as(usize, 0), rt.counters.liveResources());
}

test "the same deadline fires in connect, handshake and transfer" {
    const io = testing.io;
    for (1..4) |target| {
        var ctx: PhaseCtx = .{};
        var rt = net.Runtime.init(testing.allocator, .{ .max_active = 2, .max_pending = 2 });
        defer rt.deinit(io);

        for (ctx.gates[0..target]) |*gate| gate.open(io);
        const handle = try rt.submit(io, ctx.steps(), timeout(200));
        ctx.gates[target].entered.wait(io) catch {};
        try expectFailure(rt.wait(io, handle), error.OperationTimedOut);
        try testing.expectEqual(@as(usize, 1), rt.counters.completionCount());
        try testing.expectEqual(@as(net.Phase, @enumFromInt(target)), handle.completion.phase);
    }
}

test "cancellation is observed in each phase" {
    const io = testing.io;
    for (0..4) |target| {
        var ctx: PhaseCtx = .{};
        var rt = net.Runtime.init(testing.allocator, .{ .max_active = 2, .max_pending = 2 });
        defer rt.deinit(io);

        for (ctx.gates[0..target]) |*gate| gate.open(io);
        const handle = try rt.submit(io, ctx.steps(), .none);
        ctx.gates[target].entered.wait(io) catch {};
        rt.cancel(io, handle);
        rt.cancel(io, handle);
        try expectFailure(rt.wait(io, handle), error.Canceled);
        try testing.expectEqual(@as(usize, 1), rt.counters.completionCount());
        try testing.expect(rt.retire(io, handle));
        switch (rt.quiesceResult(io)) {
            .drained => {},
            else => return error.UnexpectedQuiesce,
        }
        try testing.expectEqual(@as(usize, 0), rt.counters.liveTimers());
        try testing.expectEqual(@as(usize, 0), rt.snapshot(io).admitted);
    }
}

test "a connection registered after cancellation is closed exactly once" {
    const io = testing.io;
    var ctx: PhaseCtx = .{};
    ctx.gates[0].open(io);
    var rt = net.Runtime.init(testing.allocator, .{ .max_active = 1, .max_pending = 1 });
    defer rt.deinit(io);

    const handle = try rt.submit(io, ctx.steps(), timeout(5));
    ctx.gates[1].entered.wait(io) catch {};
    try expectFailure(rt.wait(io, handle), error.OperationTimedOut);
    ctx.gates[1].open(io);
    try testing.expectEqual(@as(usize, 1), ctx.closed.load(.monotonic));
    try testing.expectEqual(@as(usize, 0), rt.counters.liveResources());
    try testing.expect(rt.retire(io, handle));
    switch (rt.quiesceResult(io)) {
        .drained => {},
        else => return error.UnexpectedQuiesce,
    }
    try testing.expectEqual(@as(usize, 0), rt.snapshot(io).retained_operations);
}

test "active and pending admission bounds reject excess work and recover" {
    const io = testing.io;
    var first: PhaseCtx = .{};
    var second: PhaseCtx = .{};
    var rt = net.Runtime.init(testing.allocator, .{ .max_active = 1, .max_pending = 1 });
    defer rt.deinit(io);

    const one = try rt.submit(io, first.steps(), .none);
    try first.gates[0].entered.wait(io);
    const two = try rt.submit(io, second.steps(), .none);
    try testing.expectError(error.AdmissionRejected, rt.submit(io, first.steps(), .none));
    try testing.expectEqual(@as(usize, 2), rt.snapshot(io).admitted);

    first.openAll(io);
    try expectOk(rt.wait(io, one));
    var third_ctx: PhaseCtx = .{};
    const three = try rt.submit(io, third_ctx.steps(), timeout(100));
    second.openAll(io);
    try expectOk(rt.wait(io, two));
    try expectFailure(rt.wait(io, three), error.OperationTimedOut);
    try testing.expectEqual(@as(usize, 0), rt.snapshot(io).admitted);
}

test "one deadline spans all four phases instead of restarting per phase" {
    const io = testing.io;

    const Opener = struct {
        ctx: *PhaseCtx,
        signals: [3]Io.Event = .{ .unset, .unset, .unset },
        io_arg: Io,

        fn run(self: *@This()) void {
            for (&self.signals, 0..) |*signal, index| {
                signal.wait(self.io_arg) catch return;
                self.ctx.gates[index].open(self.io_arg);
            }
        }
    };

    var rt = net.Runtime.init(testing.allocator, .{ .max_active = 1, .max_pending = 1 });
    defer rt.deinit(io);
    var ctx: PhaseCtx = .{};
    var opener: Opener = .{ .ctx = &ctx, .io_arg = io };
    var opening = io.concurrent(Opener.run, .{&opener}) catch return error.ConcurrencyUnavailable;
    defer opening.cancel(io);

    const handle = try rt.submit(io, ctx.steps(), timeout(1000));
    for (&opener.signals) |*signal| signal.set(io);
    ctx.gates[3].entered.wait(io) catch {};
    try expectFailure(rt.wait(io, handle), error.OperationTimedOut);
    try testing.expectEqual(net.Phase.transfer, handle.completion.phase);
    try testing.expect(ctx.entered.load(.monotonic) >= 4);
    opening.cancel(io);
}

test "allocation failure leaves the admission bounds unchanged" {
    const io = testing.io;
    var failing = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = 0 });
    var rt = net.Runtime.init(failing.allocator(), .{ .max_active = 1, .max_pending = 1 });
    defer rt.deinit(io);

    var ctx: PhaseCtx = .{};
    try testing.expectError(error.OutOfMemory, rt.submit(io, ctx.steps(), .none));
    try testing.expectEqual(@as(usize, 0), rt.snapshot(io).admitted);
    try testing.expectEqual(@as(usize, 0), rt.counters.completionCount());
}

test "phase failures are mapped to distinct terminal errors" {
    const io = testing.io;

    const Failing = struct {
        fn phase(op: *net.Operation, io_arg: Io) net.PhaseError!void {
            _ = op;
            _ = io_arg;
            return error.DnsFailed;
        }
    };

    var rt = net.Runtime.init(testing.allocator, .{ .max_active = 1, .max_pending = 1 });
    defer rt.deinit(io);
    var ctx: PhaseCtx = .{};
    var steps = ctx.steps();
    steps.dns = Failing.phase;
    const handle = try rt.submit(io, steps, .none);
    try expectFailure(rt.wait(io, handle), error.DnsFailed);
    try testing.expectEqual(net.Phase.dns, handle.completion.phase);
}

const ServerCtx = struct {
    server: Io.net.Server,

    fn serve(self: *ServerCtx, io: Io) void {
        defer self.server.deinit(io);
        const stream = self.server.accept(io) catch return;
        defer stream.close(io);

        var read_buffer: [16]u8 = undefined;
        var reader = stream.reader(io, &read_buffer);
        while (reader.interface.buffered().len == 0) reader.interface.fill(1) catch return;
        reader.interface.toss(1);

        var write_buffer: [64]u8 = undefined;
        var writer = stream.writer(io, &write_buffer);
        writer.interface.writeByte(2) catch return;
        writer.interface.writeAll("hello\n") catch return;
        writer.interface.flush() catch return;
    }
};

test "the tcp pipeline completes DNS, connect, handshake and transfer" {
    const io = testing.io;
    const any_port = Io.net.IpAddress.parseIp4("127.0.0.1", 0) catch return error.LoopbackUnavailable;
    const server = any_port.listen(io, .{ .reuse_address = true }) catch return error.LoopbackUnavailable;
    const port = Io.net.IpAddress.getPort(server.socket.address);
    var server_ctx: ServerCtx = .{ .server = server };
    var server_task = io.concurrent(ServerCtx.serve, .{ &server_ctx, io }) catch return error.ConcurrencyUnavailable;
    defer server_task.cancel(io);

    var read_buffer: [64]u8 = undefined;
    var write_buffer: [64]u8 = undefined;
    var line_buffer: [64]u8 = undefined;
    var pipeline: net.tcp.Pipeline = .{
        .host = "127.0.0.1",
        .port = port,
        .read_buffer = &read_buffer,
        .write_buffer = &write_buffer,
        .line_buffer = &line_buffer,
    };
    var rt = net.Runtime.init(testing.allocator, .{ .max_active = 1, .max_pending = 1 });
    defer rt.deinit(io);

    const handle = try rt.submit(io, pipeline.steps(), timeout(2000));
    try expectOk(rt.wait(io, handle));
    try testing.expectEqualStrings("hello", pipeline.received.?);
    try testing.expectEqual(@as(usize, 0), rt.counters.liveResources());
}

var inert_ctx: u8 = 0;

fn inertPhase(op: *net.Operation, io: Io) net.PhaseError!void {
    _ = op;
    _ = io;
}

fn inertSteps() net.Steps {
    return .{
        .ctx = &inert_ctx,
        .dns = inertPhase,
        .connect = inertPhase,
        .handshake = inertPhase,
        .transfer = inertPhase,
    };
}

test "failed dispatch restores admission and leaves no operation" {
    var threaded = Io.Threaded.init(testing.allocator, .{
        .async_limit = .nothing,
        .concurrent_limit = .nothing,
    });
    defer threaded.deinit();
    const io = threaded.io();
    var rt = net.Runtime.init(testing.allocator, .{ .max_active = 1, .max_pending = 1 });
    defer rt.deinit(io);

    try testing.expectError(error.ConcurrencyUnavailable, rt.submit(io, inertSteps(), .none));
    const snap = rt.snapshot(io);
    try testing.expectEqual(@as(usize, 0), snap.admitted);
    try testing.expectEqual(@as(usize, 0), snap.active);
    try testing.expectEqual(@as(usize, 0), snap.pending);
    try testing.expectEqual(@as(usize, 0), snap.operations);
    try testing.expectEqual(@as(usize, 0), snap.in_flight);
}

test "1000 sequential operations retain only live or retired-but-undrained state" {
    const io = testing.io;
    var rt = net.Runtime.init(testing.allocator, .{ .max_active = 1, .max_pending = 0 });
    defer rt.deinit(io);

    const retained_before = rt.snapshot(io).retained_operations;
    std.debug.print("BPOZ-77 retained before: {d}\n", .{retained_before});
    var peak: usize = 0;
    for (0..1000) |_| {
        const handle = try rt.submit(io, inertSteps(), .none);
        try expectOk(rt.wait(io, handle));
        try testing.expect(rt.retire(io, handle));
        const retained = rt.snapshot(io).retained_operations;
        peak = @max(peak, retained);
        try testing.expect(retained <= 16);
    }
    const quiesced = rt.quiesceResult(io);
    const retained_after = rt.snapshot(io).retained_operations;
    std.debug.print("BPOZ-77 retained after: {d}, peak: {d}, reclaimed: {d}\n", .{
        retained_after,
        peak,
        rt.counters.reclaimedCount(),
    });

    try testing.expectEqual(@as(usize, 0), retained_before);
    try testing.expectEqual(@as(usize, 0), retained_after);
    try testing.expectEqual(@as(usize, 1000), rt.counters.reclaimedCount());
    switch (quiesced) {
        .drained => {},
        else => return error.UnexpectedQuiesce,
    }
}

test "repeated waits stay valid until the handle is retired" {
    const io = testing.io;
    var ctx: PhaseCtx = .{};
    ctx.openAll(io);
    var rt = net.Runtime.init(testing.allocator, .{ .max_active = 1, .max_pending = 0 });
    defer rt.deinit(io);

    const handle = try rt.submit(io, ctx.steps(), .none);
    try expectOk(rt.wait(io, handle));
    try expectOk(rt.wait(io, handle));
    switch (rt.quiesceResult(io)) {
        .incomplete => |pending| try testing.expectEqual(@as(usize, 1), pending.retained),
        else => return error.UnexpectedQuiesce,
    }
    try expectOk(rt.wait(io, handle));
    try testing.expect(rt.retire(io, handle));
    try testing.expect(!rt.retire(io, handle));
    try expectFailure(rt.wait(io, handle), error.InvalidHandle);
    rt.cancel(io, handle);
    switch (rt.quiesceResult(io)) {
        .drained => {},
        else => return error.UnexpectedQuiesce,
    }
    try testing.expectEqual(@as(usize, 1), rt.counters.reclaimedCount());
}

test "quiesce reports incomplete work and an explicit timeout" {
    const io = testing.io;
    var ctx: PhaseCtx = .{};
    var rt = net.Runtime.init(testing.allocator, .{ .max_active = 1, .max_pending = 0 });
    defer rt.deinit(io);

    const handle = try rt.submit(io, ctx.steps(), .none);
    ctx.gates[0].entered.wait(io) catch {};
    switch (rt.quiesceResult(io)) {
        .timed_out => |pending| {
            try testing.expect(pending.live_tasks >= 1);
            try testing.expectEqual(@as(usize, 1), pending.retained);
        },
        else => return error.UnexpectedQuiesce,
    }

    ctx.openAll(io);
    switch (rt.quiesceResult(io)) {
        .incomplete => |pending| try testing.expectEqual(@as(usize, 1), pending.retained),
        else => return error.UnexpectedQuiesce,
    }
    try testing.expect(rt.retire(io, handle));
    switch (rt.quiesceResult(io)) {
        .drained => {},
        else => return error.UnexpectedQuiesce,
    }
    try testing.expectEqual(@as(usize, 0), rt.snapshot(io).retained_operations);
}
