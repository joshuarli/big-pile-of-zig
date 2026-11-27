//! M1 gate: a process supervisor built only from exported packages.
//!
//! It drains concurrent large stdout and stderr, runs concurrent exchanges
//! through all three pipes, joins a pipeline, signals a
//! child and escalates cancellation, races several reapers against one status
//! owner, and spawns under descriptor pressure. zio is the runtime. The only
//! line printed on success is the one gate.sh asserts.

const std = @import("std");
const Io = std.Io;

const process = @import("process");
const zio = @import("zio");

pub const std_options: std.Options = .{ .log_level = .err };

const success_line = "gate M1: PASS; supervised pipeline with concurrent output signals races and descriptor pressure\n";

fn timeout(ms: u64) Io.Timeout {
    return .{ .duration = .{ .raw = .fromMilliseconds(@intCast(ms)), .clock = .awake } };
}

fn expectStrings(want: []const u8, got: []const u8) !void {
    if (!std.mem.eql(u8, want, got)) return error.Mismatch;
}

fn concurrentOutput(allocator: std.mem.Allocator, io: Io) !void {
    const script = "head -c 1048576 /dev/zero | tr '\\0' a & " ++
        "head -c 1048576 /dev/zero | tr '\\0' b >&2 & wait";
    var child = try process.Child.spawn(allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", script },
        .stdout = .pipe,
        .stderr = .pipe,
    });
    defer child.deinit(io);
    var result = try child.output(allocator, io, .{ .timeout = timeout(15000) });
    defer result.deinit(allocator);
    if (!result.succeeded()) return error.BadTerm;
    if (result.stdout.len != 1 << 20 or result.stderr.len != 1 << 20) return error.ShortOutput;
    for (result.stdout) |byte| if (byte != 'a') return error.BadOutput;
    for (result.stderr) |byte| if (byte != 'b') return error.BadOutput;
}

const Exchange = struct {
    allocator: std.mem.Allocator,
    io: Io,
    input: []const u8,
    failure: ?anyerror = null,

    fn run(self: *Exchange) void {
        self.exchange() catch |err| {
            self.failure = err;
        };
    }

    fn exchange(self: *Exchange) !void {
        var child = try process.Child.spawn(self.allocator, self.io, .{
            .argv = &.{ "/bin/sh", "-c", "tee /dev/stderr" },
            .stdin = .pipe,
            .stdout = .pipe,
            .stderr = .pipe,
        });
        defer child.deinit(self.io);
        var result = try child.exchange(self.allocator, self.io, self.input, .{
            .timeout = timeout(15000),
            .max_bytes = self.input.len,
        });
        defer result.deinit(self.allocator);
        if (!result.succeeded()) return error.BadTerm;
        if (result.stdout_truncated or result.stderr_truncated) return error.Truncated;
        if (!std.mem.eql(u8, self.input, result.stdout)) return error.BadOutput;
        if (!std.mem.eql(u8, self.input, result.stderr)) return error.BadOutput;
    }
};

/// Eight exchanges share one zio executor, each feeding stdin while both
/// outputs exceed pipe capacity and are kept at exactly their limit.
fn concurrentExchanges(allocator: std.mem.Allocator, io: Io) !void {
    const input = try allocator.alloc(u8, 512 * 1024);
    defer allocator.free(input);
    for (input, 0..) |*byte, index| byte.* = @truncate(index *% 131);
    var exchanges: [8]Exchange = undefined;
    var group: Io.Group = .init;
    for (&exchanges) |*exchange| {
        exchange.* = .{ .allocator = allocator, .io = io, .input = input };
        group.async(io, Exchange.run, .{exchange});
    }
    try group.await(io);
    for (exchanges) |exchange| if (exchange.failure) |err| return err;
}

fn pipeline(allocator: std.mem.Allocator, io: Io) !void {
    var producer = try process.Child.spawn(allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "head -c 65536 /dev/zero | tr '\\0' p" },
        .stdout = .pipe,
        .stderr = .ignore,
    });
    defer producer.deinit(io);
    var pipe_file = producer.takeStdout() orelse return error.NoPipe;

    var consumer = try process.Child.spawn(allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "wc -c | tr -cd '0-9'" },
        .stdin = .{ .file = pipe_file },
        .stdout = .pipe,
        .stderr = .ignore,
    });
    defer consumer.deinit(io);
    pipe_file.close(io);

    var out = try consumer.output(allocator, io, .{ .timeout = timeout(15000) });
    defer out.deinit(allocator);
    if (!out.succeeded()) return error.BadTerm;
    try expectStrings("65536", out.stdout);

    const producer_term = try producer.wait(io, timeout(15000));
    if (producer_term == null or !producer_term.?.succeeded()) return error.BadProducer;
}

fn signals(allocator: std.mem.Allocator, io: Io) !void {
    var child = try process.Child.spawn(allocator, io, .{
        .argv = &.{ "sleep", "30" },
        .stdout = .ignore,
        .stderr = .ignore,
    });
    defer child.deinit(io);
    if (!child.signal(@intFromEnum(std.posix.SIG.TERM))) return error.SignalFailed;
    const term = try child.wait(io, timeout(5000)) orelse return error.NoTerm;
    switch (term) {
        .signal => |number| if (number != @intFromEnum(std.posix.SIG.TERM)) return error.BadSignal,
        else => return error.BadTerm,
    }

    var victim = try process.Child.spawn(allocator, io, .{
        .argv = &.{ "sleep", "30" },
        .stdout = .ignore,
        .stderr = .ignore,
    });
    defer victim.deinit(io);
    const cancelled = try victim.cancel(io, .fromMilliseconds(100)) orelse return error.NoCancelTerm;
    if (cancelled == .exited) return error.BadCancelTerm;
}

const Race = struct {
    io: Io,
    child: *process.Child,
    term: ?process.Term = null,

    fn run(self: *Race) void {
        self.term = self.child.wait(self.io, timeout(5000)) catch null;
    }
};

fn childRaces(allocator: std.mem.Allocator, io: Io) !void {
    var children: [4]process.Child = undefined;
    var races: [4]Race = undefined;
    var group: std.Io.Group = .init;
    for (0..children.len) |index| {
        const script = try std.fmt.allocPrint(allocator, "exit {d}", .{index});
        defer allocator.free(script);
        children[index] = try process.Child.spawn(allocator, io, .{
            .argv = &.{ "/bin/sh", "-c", script },
            .stdout = .ignore,
            .stderr = .ignore,
        });
        races[index] = .{ .io = io, .child = &children[index] };
        group.async(io, Race.run, .{&races[index]});
    }
    defer for (&children) |*child| child.deinit(io);

    try group.await(io);
    for (races, 0..) |race, index| {
        const want = process.Term{ .exited = @intCast(index) };
        if (race.term == null or !std.meta.eql(race.term.?, want)) return error.BadRace;
    }
    const direct = try children[0].wait(io, timeout(5000));
    if (direct == null or !std.meta.eql(direct.?, races[0].term.?)) return error.BadRace;
}

fn sharedProcessGroup(allocator: std.mem.Allocator, io: Io) !void {
    var leader = try process.Child.spawn(allocator, io, .{
        .argv = &.{ "sleep", "30" },
        .stdout = .ignore,
        .stderr = .ignore,
    });
    defer leader.deinit(io);
    const group_id = leader.status.pid;

    var members: [2]process.Child = undefined;
    var spawned: usize = 0;
    defer for (members[0..spawned]) |*member| member.deinit(io);
    for (&members) |*member| {
        member.* = try process.Child.spawn(allocator, io, .{
            .argv = &.{ "sleep", "30" },
            .stdout = .ignore,
            .stderr = .ignore,
            .process_group = .{ .join = group_id },
        });
        spawned += 1;
    }

    for (members) |member| {
        var observed: ?process.Pid = null;
        for (0..100) |_| {
            observed = process.job.processGroup(member.status.pid);
            if (observed != null) break;
            try io.sleep(.fromMilliseconds(2), .awake);
        }
        if (observed == null or observed.? != group_id) return error.NotSameGroup;
    }

    if (!leader.signalGroup(@intFromEnum(std.posix.SIG.TERM))) return error.GroupSignalFailed;
    for (&members) |*member| {
        const term = try member.wait(io, timeout(5000)) orelse return error.MemberNotStopped;
        if (term != .signal) return error.BadMemberTerm;
    }
    const leader_term = try leader.wait(io, timeout(5000)) orelse return error.NoLeaderTerm;
    if (leader_term != .signal) return error.BadLeaderTerm;
    _ = try leader.cancelGroup(io, .fromMilliseconds(100));
}

const SameChildWaiter = struct {
    io: Io,
    child: *process.Child,
    entered: i96 = 0,
    term: ?process.Term = null,

    fn run(self: *SameChildWaiter) void {
        self.entered = std.Io.Clock.awake.now(self.io).nanoseconds;
        self.term = self.child.wait(self.io, timeout(5000)) catch null;
    }
};

fn sameChildRace(allocator: std.mem.Allocator, io: Io) !void {
    var child = try process.Child.spawn(allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "sleep 0.2; exit 6" },
        .stdout = .ignore,
        .stderr = .ignore,
    });
    defer child.deinit(io);

    const total = 4;
    const launched = std.Io.Clock.awake.now(io).nanoseconds;
    var waiters: [total]SameChildWaiter = undefined;
    var group: Io.Group = .init;
    for (&waiters) |*waiter| {
        waiter.* = .{ .io = io, .child = &child };
        group.async(io, SameChildWaiter.run, .{waiter});
    }
    try group.await(io);

    const want = process.Term{ .exited = 6 };
    for (waiters) |waiter| {
        if (waiter.entered - launched >= 100 * std.time.ns_per_ms) return error.RaceDidNotOverlap;
        if (waiter.term == null or !std.meta.eql(waiter.term.?, want)) return error.BadSameChildRace;
    }
    if (!child.status.isReaped()) return error.StatusOwnerIncomplete;
}

fn descriptorPressure(allocator: std.mem.Allocator, io: Io) !void {
    var held: [64]Io.File = undefined;
    var count: usize = 0;
    defer {
        for (held[0..count]) |file| file.close(io);
    }
    while (count < held.len) : (count += 1) {
        held[count] = try std.Io.Dir.cwd().openFile(io, "/dev/null", .{ .mode = .read_write });
    }

    var child = try process.Child.spawn(allocator, io, .{
        .argv = &.{ "/bin/sh", "-c", "printf pressured" },
        .stdout = .pipe,
        .stderr = .ignore,
    });
    defer child.deinit(io);
    var out = try child.output(allocator, io, .{ .timeout = timeout(5000) });
    defer out.deinit(allocator);
    if (!out.succeeded()) return error.BadTerm;
    try expectStrings("pressured", out.stdout);
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    var runtime = try zio.Runtime.init(allocator, .{});
    defer runtime.deinit();
    const io = runtime.io();

    try concurrentOutput(allocator, io);
    try concurrentExchanges(allocator, io);
    try pipeline(allocator, io);
    try signals(allocator, io);
    try childRaces(allocator, io);
    try sharedProcessGroup(allocator, io);
    try sameChildRace(allocator, io);
    try descriptorPressure(allocator, io);

    std.debug.print("{s}", .{success_line});
}
