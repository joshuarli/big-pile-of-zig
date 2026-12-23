//! The runtime and `tcp.Pipeline` on Marionette's simulated network, with lost
//! packets, varied delay, a server that sometimes hangs up early and a port that
//! nobody listens on. The code under test is the package's own,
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
const server_port = 7000;
const closed_port = 7001;
/// Some deadlines end before the server can answer. The test waits in this
/// order, so each deadline must be no earlier than the one before.
const cases = [_]struct { port: u16, deadline_ms: i64 }{
    .{ .port = server_port, .deadline_ms = 12 },
    .{ .port = server_port, .deadline_ms = 24 },
    .{ .port = closed_port, .deadline_ms = 24 },
    .{ .port = server_port, .deadline_ms = 40 },
};
const operations = cases.len;
/// Every way that an operation here may end.
const outcomes = [_][]const u8{
    "ok", "OperationTimedOut", "ConnectFailed", "HandshakeFailed", "TransferFailed",
};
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

        var listener = try mar.AnyNetworkControl.hostIp4(0, server_port).listen(server_io, .{});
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
        var runtime: net.runtime.Runtime = .init(testing.allocator, .{ .max_active = 3, .max_pending = 1 });
        defer runtime.deinit(io);

        var buffers: [operations][3][64]u8 = undefined;
        var pipelines: [operations]net.tcp.Pipeline = undefined;
        var handles: [operations]net.runtime.Handle = undefined;
        const started = Io.Clock.awake.now(io);
        for (&pipelines, &handles, &buffers, cases) |*pipeline, *handle, *buffer, planned| {
            pipeline.* = .{
                .host = "10.0.0.1",
                .port = planned.port,
                .read_buffer = &buffer[0],
                .write_buffer = &buffer[1],
                .line_buffer = &buffer[2],
                .greeting = greeting,
                .expected = reply,
            };
            handle.* = try runtime.submit(io, pipeline.steps(), .{ .duration = .{
                .raw = .fromMilliseconds(planned.deadline_ms),
                .clock = .awake,
            } });
        }
        for (&pipelines, handles, cases, 0..) |*pipeline, handle, planned, i| {
            app.results[i] = runtime.wait(io, handle);
            if (pipeline.received) |text| app.received[i] = std.mem.eql(u8, text, line);
            const elapsed = started.durationTo(Io.Clock.awake.now(io));
            if (elapsed.nanoseconds > planned.deadline_ms * ms) return error.FinishedAfterItsDeadline;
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
        // The simulator records this draw, so a replay makes the same one.
        var draw: [1]u8 = .{0xff};
        if (Harness.input().faulty) io.random(&draw);
        if (draw[0] < 32) return;
        var byte: [1]u8 = undefined;
        var into = [_][]u8{&byte};
        const count = stream.read(io, &into) catch return;
        if (count != 1 or byte[0] != greeting) return;
        var buffer: [64]u8 = undefined;
        var writer = stream.writer(io, &buffer);
        writer.interface.writeByte(reply) catch return;
        const cut_short = draw[0] < 64;
        writer.interface.writeAll(if (cut_short) line[0..4] else line ++ "\n") catch return;
        writer.interface.flush() catch return;
        if (cut_short) return;
        _ = stream.read(io, &into) catch return;
    }

    fn consistent(case: *const Case) !void {
        for (case.app.results, case.app.received, cases) |result, received, planned| {
            const name = switch (result) {
                .pending => return error.NoResult,
                .ok => "ok",
                .failed => |err| @errorName(err),
            };
            case.env().record("net.operation result={s}", .{name});
            for (outcomes) |known| {
                if (std.mem.eql(u8, known, name)) break;
            } else return error.UnexpectedOutcome;
            if (result == .ok) {
                if (!received) return error.SucceededWithoutTheLine;
                if (planned.port == closed_port) return error.ReachedAClosedPort;
            }
        }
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
        var seen: [outcomes.len]usize = @splat(0);
        for (0..seeds) |seed| {
            var report = try runSeed(seed, true);
            defer report.deinit();
            if (report == .failed) {
                report.failed.print();
                return error.SimulatedRunFailed;
            }
            for (&seen, outcomes) |*count, name| {
                var buffer: [64]u8 = undefined;
                const event = try std.fmt.bufPrint(&buffer, "net.operation result={s}\n", .{name});
                count.* += std.mem.count(u8, report.passed.trace, event);
            }
            if (seed == 0) try expectExactReplay(&report);
        }
        // A check on an outcome that never happens would say nothing.
        for (seen, outcomes) |count, name| {
            if (count >= 10) continue;
            std.debug.print("only {d} operations ended with {s}\n", .{ count, name });
            return error.OutcomeTooRare;
        }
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
