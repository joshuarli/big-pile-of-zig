//! The runtime and `tcp.Pipeline` on Marionette's simulated network, with lost
//! packets and varied delay. The code under test is the package's own,
//! unchanged, on the `std.Io` that the simulator provides.
//!
//! The build compiles this file twice. The second time, `net` is a copy with
//! `defects/late-connection-leaks.patch` applied, and the tests pass only if
//! the same checks catch it.
const std = @import("std");
const mar = @import("marionette");
const net = @import("net");
const options = @import("options");
const Io = std.Io;
const testing = std.testing;

const ms = std.time.ns_per_ms;
const seeds = 300;
/// One deadline per operation: some end before the server can answer.
const deadlines_ms = [_]i64{ 12, 24, 40 };
const operations = deadlines_ms.len;
const greeting = 1;
const reply = 2;
const line = "payload from the simulated server";

const Network = struct { faulty: bool };

const App = struct {
    const Case = mar.SimCase(@This());

    /// What each operation reported, for the check after the scenario.
    results: [operations]net.runtime.Result = @splat(.pending),
    received: [operations]bool = @splat(false),

    fn init(_: mar.Sim) App {
        return .{};
    }

    fn scenario(case: *Case) !void {
        const control = case.control();
        const server_io = (try case.sim.envForNode(0)).io();
        const client_io = (try case.sim.envForNode(1)).io();
        try control.network.setLatency(.{ .min_latency_ns = 1 * ms });
        if (Harness.input().faulty) {
            try control.network.setLatency(.{ .min_latency_ns = 1 * ms, .latency_jitter_ns = 8 * ms });
            try control.network.setLossiness(.{ .drop_rate = .percent(5) });
        }

        var listener = try mar.AnyNetworkControl.hostIp4(0, 7000).listen(server_io, .{});
        var server = try server_io.concurrent(serve, .{ server_io, &listener });
        var client = try client_io.concurrent(run, .{ &case.app, client_io });
        const outcome = client.await(client_io);
        server.cancel(server_io) catch {};
        listener.deinit(server_io);
        try outcome;
        // Every socket that either side opened must be closed by now.
        try control.checkResources();
    }

    fn run(app: *App, io: Io) anyerror!void {
        var runtime: net.runtime.Runtime = .init(testing.allocator, .{ .max_active = 2, .max_pending = 1 });
        defer runtime.deinit(io);

        var buffers: [operations][3][64]u8 = undefined;
        var pipelines: [operations]net.tcp.Pipeline = undefined;
        var handles: [operations]net.runtime.Handle = undefined;
        const started = Io.Clock.awake.now(io);
        for (&pipelines, &handles, &buffers, deadlines_ms) |*pipeline, *handle, *buffer, deadline_ms| {
            pipeline.* = .{
                .host = "10.0.0.1",
                .port = 7000,
                .read_buffer = &buffer[0],
                .write_buffer = &buffer[1],
                .line_buffer = &buffer[2],
                .greeting = greeting,
                .expected = reply,
            };
            handle.* = try runtime.submit(io, pipeline.steps(), .{ .duration = .{
                .raw = .fromMilliseconds(deadline_ms),
                .clock = .awake,
            } });
        }
        for (&pipelines, handles, deadlines_ms, 0..) |*pipeline, handle, deadline_ms, i| {
            app.results[i] = runtime.wait(io, handle);
            if (pipeline.received) |text| app.received[i] = std.mem.eql(u8, text, line);
            const elapsed = started.durationTo(Io.Clock.awake.now(io));
            if (elapsed.nanoseconds > deadline_ms * ms) return error.FinishedAfterItsDeadline;
        }
        for (handles) |handle| {
            if (!runtime.retire(io, handle)) return error.HandleLost;
        }
        if (runtime.quiesceResult(io) != .drained) return error.WorkLeftBehind;
        if (runtime.counters.completionCount() != operations) return error.NotOneResultEach;
        if (runtime.counters.liveResources() != 0) return error.ConnectionNotReleased;
    }

    fn serve(io: Io, listener: *Io.net.Server) anyerror!void {
        var group: Io.Group = .init;
        defer group.cancel(io);
        while (true) {
            const stream = try listener.accept(io);
            group.concurrent(io, answer, .{ io, stream }) catch |err| {
                stream.close(io);
                return err;
            };
        }
    }

    fn answer(io: Io, stream: Io.net.Stream) void {
        defer stream.close(io);
        var byte: [1]u8 = undefined;
        var into = [_][]u8{&byte};
        const count = stream.read(io, &into) catch return;
        if (count != 1 or byte[0] != greeting) return;
        var buffer: [64]u8 = undefined;
        var writer = stream.writer(io, &buffer);
        writer.interface.writeByte(reply) catch return;
        writer.interface.writeAll(line ++ "\n") catch return;
        writer.interface.flush() catch return;
        _ = stream.read(io, &into) catch return;
    }

    fn consistent(case: *const Case) !void {
        for (case.app.results) |result| {
            case.env().record("net.operation result={s}", .{@tagName(result)});
        }
        for (case.app.results, case.app.received) |result, received| switch (result) {
            .pending => return error.NoResult,
            .ok => if (!received) return error.SucceededWithoutTheLine,
            .failed => |err| switch (err) {
                error.OperationTimedOut, error.ConnectFailed, error.HandshakeFailed, error.TransferFailed => {},
                else => return err,
            },
        };
    }

    const Harness = mar.Harness(.{
        .Input = Network,
        .init = init,
        .scenario = scenario,
        .checks = &[_]mar.StateCheck(Case){.{ .name = "net.results", .check = consistent }},
        .simulate = mar.World.SimulateOptions{ .network = .{ .nodes = 2 }, .step_budget = 200_000 },
        .name = "net-runtime-deadline",
    });
};

fn runSeed(seed: u64, faulty: bool) !mar.RunReport {
    return App.Harness.run(testing.allocator, .{
        .seed = seed,
        .tick_ns = ms,
        .input = .{ .faulty = faulty },
    });
}

const identity: mar.ReplayIdentity = .{ .build = "libs/net tests", .sut = "net-runtime-deadline" };

/// Save the run's decisions, replay them in a new simulation, and require the
/// same decisions, trace and outcome.
fn expectExactReplay(report: *mar.RunReport) !void {
    const allocator = testing.allocator;
    const saved = try mar.ReplayCapsule.encode(allocator, report, identity);
    defer allocator.free(saved);
    var capsule = try mar.ReplayCapsule.decode(allocator, saved);
    defer capsule.deinit();
    var replayed = try App.Harness.replay(allocator, &capsule, identity);
    defer replayed.deinit();
    const again = try mar.ReplayCapsule.encode(allocator, &replayed, identity);
    defer allocator.free(again);
    try testing.expectEqualStrings(saved, again);
}

test {
    _ = if (options.planted) DefectTests else ProductionTests;
}

const ProductionTests = struct {
    test "every operation ends once, in time, and closes its connection" {
        var succeeded: usize = 0;
        for (0..seeds) |seed| {
            var report = try runSeed(seed, true);
            defer report.deinit();
            if (report == .failed) {
                report.failed.print();
                return error.SimulatedRunFailed;
            }
            succeeded += std.mem.count(u8, report.passed.trace, "net.operation result=ok");
            if (seed == 0) try expectExactReplay(&report);
        }
        // Both outcomes must be common, or the checks above say little.
        try testing.expect(succeeded > seeds / 2);
        try testing.expect(succeeded < seeds * operations - seeds / 2);
    }
};

const DefectTests = struct {
    test "a planted leak is caught under faults, and its failure replays exactly" {
        var caught: usize = 0;
        for (0..seeds) |seed| {
            // Without faults the defect stays hidden.
            var calm = try runSeed(seed, false);
            defer calm.deinit();
            try testing.expect(calm == .passed);

            var report = try runSeed(seed, true);
            defer report.deinit();
            if (report != .failed) continue;
            caught += 1;
            try testing.expectEqual(mar.RunFailureKind.scenario_error, report.failed.kind);
            try testing.expectEqualStrings("ConnectionNotReleased", report.failed.error_name.?);
            if (caught == 1) try expectExactReplay(&report);
        }
        try testing.expect(caught != 0);
    }
};
