//! The mutation lane behind `./zig build fuzz`: replays a package's tests over
//! their seed inputs, then mutates each fuzz target in a process of its own.
//!
//! Zig 0.17.1's `--fuzz=N` prints a target's failure and still exits 0
//! (ziglang/zig#37167). Its build runner counts results before it fuzzes, never
//! ends a hung target, and does not report a target that ran nothing. This
//! driver speaks the same test-runner protocol and holds every selected target
//! to its input count.
//!
//!     fuzz_lane --package NAME --out DIR [--runs N] [--seed N] [--target TEXT]
//!               [--hang-seconds N] (--tests REPLAY INSTRUMENTED)...

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const abi = std.Build.abi.fuzz;
const Client = std.zig.Client;
const Server = std.zig.Server;

const usage =
    \\usage: fuzz_lane --package NAME --out DIR [--runs N[K|M|G]] [--seed N] [--target TEXT]
    \\                 [--hang-seconds N] (--tests REPLAY INSTRUMENTED)...
    \\
;

/// How much of a failed child's stderr the report repeats.
const max_report = 16 << 10;

const Options = struct {
    package: []const u8 = "",
    out: []const u8 = "",
    /// Inputs per target. Null replays the seeds and mutates nothing.
    runs: ?u64 = null,
    /// Where the mutations start. Zig's fuzzer can still take another path from
    /// the same seed, so only a saved input reproduces a finding.
    seed: u32 = 0,
    target: []const u8 = "",
    hang_seconds: u32 = 60,
    tests: []const Tests = &.{},

    const Tests = struct { replay: []const u8, instrumented: []const u8 };
};

const Lane = struct {
    io: Io,
    arena: Allocator,
    opts: Options,
    /// The build runner. Mutation ends with it, so stopping a build stops the fuzzers.
    parent: std.posix.pid_t,

    replayed: usize = 0,
    replay_failed: usize = 0,
    skipped: usize = 0,

    fn say(lane: *const Lane, comptime format: []const u8, args: anytype) void {
        std.debug.print("fuzz {s}: " ++ format ++ "\n", .{lane.opts.package} ++ args);
    }
};

const Target = struct {
    exe: []const u8,
    name: []const u8,
    /// The child's private fuzzer cache. Each target starts from an empty one,
    /// because Zig's fuzzer otherwise resumes from the inputs of older runs.
    cache: []const u8,
    inputs: u64 = 0,
    passed: bool = false,
};

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const opts = parseOptions(arena, args[1..]) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => {
            std.debug.print("fuzz_lane: {t}\n{s}", .{ err, usage });
            return 2;
        },
    };
    var lane: Lane = .{
        .io = init.io,
        .arena = arena,
        .opts = opts,
        .parent = std.posix.getppid(),
    };
    const cache = try std.fs.path.join(arena, &.{ opts.out, ".cache", opts.package });

    var targets: std.ArrayList(Target) = .empty;
    for (opts.tests) |tests| {
        for (try replay(&lane, tests.replay, cache)) |name| try targets.append(arena, .{
            .exe = tests.instrumented,
            .name = name,
            .cache = try std.fmt.allocPrint(arena, "{s}/{d}", .{ cache, targets.items.len }),
        });
    }

    // The first line is the form tests/xsh-contract/qualification.sh counts.
    std.debug.print("{d} of {d} tests passed\n", .{
        lane.replayed -| lane.replay_failed -| lane.skipped, lane.replayed,
    });
    lane.say("replay: {d} failed, {d} skipped, {d} fuzz targets selected", .{
        lane.replay_failed, lane.skipped, targets.items.len,
    });
    if (targets.items.len == 0) {
        lane.say("error: no fuzz target matches '{s}'", .{opts.target});
        return 1;
    }
    if (opts.runs == null) {
        lane.say("no mutation: pass -Dfuzz-runs=N for N inputs per target (--fuzz=N is refused)", .{});
        return @intFromBool(lane.replay_failed != 0);
    }

    // A target is one thread's work, so several run at once.
    try Io.Dir.cwd().deleteTree(lane.io, cache);
    var group: Io.Group = .init;
    for (targets.items) |*target| group.async(lane.io, mutate, .{ &lane, target });
    try group.await(lane.io);
    try Io.Dir.cwd().deleteTree(lane.io, cache);

    var passed: usize = 0;
    var inputs: u64 = 0;
    for (targets.items) |target| {
        passed += @intFromBool(target.passed);
        inputs += target.inputs;
    }
    lane.say("mutation: {d} of {d} targets passed, {d} inputs ran, seed {d}", .{
        passed, targets.items.len, inputs, opts.seed,
    });
    if (lane.replay_failed != 0) lane.say("error: {d} tests failed in replay", .{lane.replay_failed});
    return @intFromBool(passed != targets.items.len or lane.replay_failed != 0);
}

fn parseOptions(arena: Allocator, args: []const [:0]const u8) !Options {
    var opts: Options = .{};
    var tests: std.ArrayList(Options.Tests) = .empty;
    var i: usize = 0;
    while (i < args.len) : (i += 2) {
        if (i + 1 == args.len) return error.MissingValue;
        const name = args[i];
        const value = args[i + 1];
        if (std.mem.eql(u8, name, "--package")) {
            opts.package = value;
        } else if (std.mem.eql(u8, name, "--out")) {
            opts.out = value;
        } else if (std.mem.eql(u8, name, "--runs")) {
            opts.runs = try parseRuns(value);
        } else if (std.mem.eql(u8, name, "--seed")) {
            opts.seed = try std.fmt.parseInt(u32, value, 0);
        } else if (std.mem.eql(u8, name, "--target")) {
            opts.target = value;
        } else if (std.mem.eql(u8, name, "--hang-seconds")) {
            opts.hang_seconds = try std.fmt.parseInt(u32, value, 10);
        } else if (std.mem.eql(u8, name, "--tests")) {
            if (i + 2 == args.len) return error.MissingValue;
            try tests.append(arena, .{ .replay = value, .instrumented = args[i + 2] });
            i += 1;
        } else return error.UnknownOption;
    }
    opts.tests = tests.items;
    if (opts.package.len == 0 or opts.out.len == 0 or opts.tests.len == 0) return error.MissingOption;
    return opts;
}

/// The spelling `zig build --fuzz=N` takes: a positive number with an optional
/// K, M or G.
fn parseRuns(text: []const u8) !u64 {
    if (text.len == 0) return error.InvalidRuns;
    const scale: u64 = switch (text[text.len - 1]) {
        'K' => 1000,
        'M' => 1000_000,
        'G' => 1000_000_000,
        else => 1,
    };
    const digits = if (scale == 1) text else text[0 .. text.len - 1];
    const count = std.fmt.parseInt(u64, digits, 10) catch return error.InvalidRuns;
    if (count == 0) return error.InvalidRuns;
    return std.math.mul(u64, count, scale) catch error.InvalidRuns;
}

/// Runs each test that matches `--target` once over its seeds and returns the
/// names of the ones that called `std.testing.fuzz`.
fn replay(lane: *Lane, exe: []const u8, cache: []const u8) ![]const []const u8 {
    var targets: std.ArrayList([]const u8) = .empty;
    var next: u32 = 0;
    // A test that ends the process fails alone; a new process takes the rest.
    while (true) {
        const start = next;
        const done = try replayFrom(lane, exe, cache, &next, &targets);
        if (done) return targets.items;
        if (next == start) {
            lane.replay_failed += 1;
            return targets.items;
        }
    }
}

/// Returns whether the process answered for every test from `next` on.
fn replayFrom(
    lane: *Lane,
    exe: []const u8,
    cache: []const u8,
    next: *u32,
    targets: *std.ArrayList([]const u8),
) !bool {
    const io = lane.io;
    const gpa = std.heap.smp_allocator;
    var child = spawn(lane, exe, cache, .pipe) catch |err| {
        lane.say("error: cannot start {s}: {t}", .{ exe, err });
        return false;
    };
    defer child.kill(io);

    var buffer: Io.File.MultiReader.Buffer(2) = undefined;
    var output: Io.File.MultiReader = undefined;
    output.init(gpa, io, buffer.toStreams(), &.{ child.stdout.?, child.stderr.? });
    defer output.deinit();
    var writer = child.stdin.?.writerStreaming(io, &.{});
    var client: Client = .{ .in = output.reader(0), .out = &writer.interface };

    client.serveBodylessMessage(.query_test_metadata) catch {
        lane.say("error: {s} closed its input", .{exe});
        return false;
    };
    const metadata = (try receive(lane, &client, &output, .test_metadata)) orelse {
        lane.say("error: {s} did not list its tests{f}", .{ exe, tail(output.reader(1)) });
        return false;
    };
    const names = try testNames(lane.arena, metadata);

    while (next.* < names.len) {
        const index = next.*;
        next.* += 1;
        const name = names[index];
        if (std.mem.find(u8, name, lane.opts.target) == null) continue;
        lane.replayed += 1;
        output.reader(1).tossBuffered();
        const reply = reply: {
            client.serveRunTest(index) catch break :reply null;
            break :reply try receive(lane, &client, &output, .test_results);
        } orelse {
            lane.replay_failed += 1;
            lane.say("FAILED replay of '{s}': crashed or ran over {d}s{f}", .{
                name, lane.opts.hang_seconds, tail(output.reader(1)),
            });
            return false;
        };
        const result = std.mem.bytesToValue(Server.Message.TestResults, reply);
        const flags = result.flags;
        if (flags.status == .fail or flags.leak_count != 0 or flags.log_err_count != 0) {
            lane.replay_failed += 1;
            collect(&output);
            lane.say("FAILED replay of '{s}'{f}", .{ name, tail(output.reader(1)) });
        } else if (flags.status == .skip) {
            lane.skipped += 1;
        }
        if (flags.fuzz) try targets.append(lane.arena, name);
    }
    return true;
}

/// The next message body with `tag`, in memory that lives as long as the lane.
/// Null when the process ends or stays silent past the limit.
fn receive(
    lane: *Lane,
    client: *Client,
    output: *Io.File.MultiReader,
    tag: Server.Message.Tag,
) !?[]const u8 {
    const deadline = (Io.Timeout{ .duration = seconds(lane.opts.hang_seconds) }).toDeadline(lane.io);
    while (true) {
        const header = client.receiveMessageWithMultiReader(output, deadline) catch |err| switch (err) {
            error.EndOfStream, error.Timeout => {
                collect(output);
                return null;
            },
            else => |e| return e,
        };
        const body = client.in.take(header.bytes_len) catch unreachable;
        if (header.tag != tag) continue;
        const copy = try lane.arena.dupe(u8, body);
        return copy;
    }
}

/// Takes in stderr that a child wrote about a failure but that arrives after
/// its last message.
fn collect(output: *Io.File.MultiReader) void {
    output.fillRemaining(.{ .duration = milliseconds(100) }) catch return;
}

fn testNames(arena: Allocator, body: []const u8) ![]const []const u8 {
    var in: Io.Reader = .fixed(body);
    const header = try in.takeStruct(Server.Message.TestMetadata, .little);
    const offsets = try in.readSliceEndianAlloc(arena, u32, header.tests_len, .little);
    try in.discardAll(header.tests_len * @sizeOf(u32)); // expected panic messages
    const strings = try in.take(header.string_bytes_len);
    const names = try arena.alloc([]const u8, offsets.len);
    for (names, offsets) |*name, offset| name.* = std.mem.sliceTo(strings[offset..], 0);
    return names;
}

fn mutate(lane: *const Lane, target: *Target) void {
    mutateFallible(lane, target) catch |err| {
        lane.say("FAILED '{s}': the lane stopped: {t}", .{ target.name, err });
    };
}

/// Mutates one target. It passes when it has run every input without a finding.
fn mutateFallible(lane: *const Lane, target: *Target) !void {
    const io = lane.io;
    const name = target.name;
    const runs = lane.opts.runs.?;
    var child = spawn(lane, target.exe, target.cache, .ignore) catch |err| {
        lane.say("FAILED '{s}': cannot start {s}: {t}", .{ name, target.exe, err });
        return;
    };
    defer child.kill(io);
    var buffer: Io.File.MultiReader.Buffer(1) = undefined;
    var output: Io.File.MultiReader = undefined;
    output.init(std.heap.smp_allocator, io, buffer.toStreams(), &.{child.stderr.?});
    defer output.deinit();

    // Stdin stays open: the runner takes its end as an order to panic.
    var writer = child.stdin.?.writerStreaming(io, &.{});
    const client: Client = .{ .in = undefined, .out = &writer.interface };
    client.serveRunFuzzTestMessage(&.{name}, .iterations, runs) catch |err| {
        lane.say("'{s}' does not read its input: {t}", .{ name, err });
    };

    const hung = try watch(lane, target, &output);
    const term: ?std.process.Child.Term = if (hung) null else try child.wait(io);
    child.kill(io);

    const ran = inputsRun(lane, target) orelse 0;
    target.inputs = ran;
    const clean = if (term) |t| t.success() else false;
    if (clean and ran >= runs) {
        lane.say("ok '{s}': {d} inputs", .{ name, ran });
        target.passed = true;
        return;
    }

    var reason_buf: [96]u8 = undefined;
    const reason = if (hung)
        try std.fmt.bufPrint(&reason_buf, "hung: no input finished in {d}s", .{lane.opts.hang_seconds})
    else if (clean)
        "ended early"
    else
        try std.fmt.bufPrint(&reason_buf, "{f}", .{term.?});
    lane.say("FAILED '{s}': {s} after {d} of {d} inputs{f}", .{
        name, reason, ran, runs, tail(output.reader(0)),
    });
    if (clean) return;
    if (try saveInput(lane, target)) |path| {
        lane.say("input of '{s}' saved to {s}", .{ name, path });
    } else {
        lane.say("'{s}' left no input", .{name});
    }
}

/// Waits for the child to close its stderr. Returns true when no input has
/// finished within the limit.
fn watch(lane: *const Lane, target: *const Target, output: *Io.File.MultiReader) !bool {
    const limit = seconds(lane.opts.hang_seconds);
    var deadline: Io.Clock.Timestamp = .fromNow(lane.io, limit);
    var last: ?u64 = null;
    while (true) {
        output.fill(4096, .{ .duration = milliseconds(100) }) catch |err| switch (err) {
            error.EndOfStream => return false,
            error.Timeout => {},
            else => |e| return e,
        };
        if (std.posix.getppid() != lane.parent) return error.BuildStopped;
        const stderr = output.reader(0);
        if (stderr.bufferedLen() > max_report) stderr.toss(stderr.bufferedLen() - max_report);

        const ran = inputsRun(lane, target);
        if (ran != last) {
            last = ran;
            deadline = .fromNow(lane.io, limit);
        } else if (deadline.durationFromNow(lane.io).raw.nanoseconds <= 0) {
            return true;
        }
    }
}

/// The input count in the child's coverage file, or null before it writes one.
fn inputsRun(lane: *const Lane, target: *const Target) ?u64 {
    const path = onlyFile(lane, target, "v", "") orelse return null;
    var bytes: [@sizeOf(abi.SeenPcsHeader)]u8 = undefined;
    const read = Io.Dir.cwd().readFile(lane.io, path, &bytes) catch return null;
    if (read.len != bytes.len) return null;
    return std.mem.bytesToValue(abi.SeenPcsHeader, &bytes).n_runs;
}

/// Copies the input the child was on. Its bytes are what a target's `.corpus`
/// takes. The name holds their digest, so a later finding replaces nothing.
fn saveInput(lane: *const Lane, target: *const Target) !?[]const u8 {
    const path = onlyFile(lane, target, "f", "in") orelse return null;
    const bytes = try Io.Dir.cwd().readFileAlloc(lane.io, path, lane.arena, .unlimited);
    var in: Io.Reader = .fixed(bytes);
    const header = in.takeStruct(abi.MmapInputHeader, .little) catch return null;
    const input = in.take(header.len) catch return null;

    const dir = try std.fs.path.join(lane.arena, &.{ lane.opts.out, lane.opts.package });
    try Io.Dir.cwd().createDirPath(lane.io, dir);
    const stem = try lane.arena.dupe(u8, target.name);
    for (stem) |*c| {
        if (!std.ascii.isAlphanumeric(c.*) and c.* != '.') c.* = '-';
    }
    const saved = try std.fmt.allocPrint(lane.arena, "{s}/{s}-{x:0>16}", .{
        dir, stem[0..@min(stem.len, 120)], std.hash.Wyhash.hash(0, input),
    });
    try Io.Dir.cwd().writeFile(lane.io, .{ .sub_path = saved, .data = input });
    return saved;
}

/// The one regular file under the child's cache directory `sub` whose name
/// starts with `prefix`.
fn onlyFile(lane: *const Lane, target: *const Target, sub: []const u8, prefix: []const u8) ?[]const u8 {
    var path_buf: [Io.Dir.max_path_bytes]u8 = undefined;
    const dir_path = std.fmt.bufPrint(&path_buf, "{s}/{s}", .{ target.cache, sub }) catch return null;
    var dir = Io.Dir.cwd().openDir(lane.io, dir_path, .{ .iterate = true }) catch return null;
    defer dir.close(lane.io);
    var it = dir.iterate();
    while (it.next(lane.io) catch return null) |entry| {
        if (entry.kind != .file or !std.mem.startsWith(u8, entry.name, prefix)) continue;
        return std.fmt.allocPrint(lane.arena, "{s}/{s}", .{ dir_path, entry.name }) catch null;
    }
    return null;
}

fn spawn(
    lane: *const Lane,
    exe: []const u8,
    cache: []const u8,
    stdout: std.process.SpawnOptions.StdIo,
) !std.process.Child {
    const arena = lane.arena;
    return std.process.spawn(lane.io, .{
        .argv = &.{
            exe,
            try std.fmt.allocPrint(arena, "--cache-dir={s}", .{cache}),
            try std.fmt.allocPrint(arena, "--seed={d}", .{lane.opts.seed}),
            "--listen=-",
        },
        .stdin = .pipe,
        .stdout = stdout,
        .stderr = .pipe,
    });
}

/// Formats the end of what a child wrote to stderr, on lines of its own.
const Tail = struct {
    text: []const u8,

    pub fn format(t: Tail, w: *Io.Writer) Io.Writer.Error!void {
        if (t.text.len != 0) try w.print("\n{s}", .{t.text});
    }
};

fn tail(stderr: *Io.Reader) Tail {
    const text = std.mem.trim(u8, stderr.buffered(), "\n");
    return .{ .text = text[text.len -| max_report..] };
}

fn seconds(n: u32) Io.Clock.Duration {
    return .{ .raw = .fromSeconds(n), .clock = .awake };
}

fn milliseconds(n: u32) Io.Clock.Duration {
    return .{ .raw = .fromMilliseconds(n), .clock = .awake };
}

test parseRuns {
    try std.testing.expectEqual(@as(u64, 7), try parseRuns("7"));
    try std.testing.expectEqual(@as(u64, 10_000), try parseRuns("10K"));
    try std.testing.expectEqual(@as(u64, 2_000_000), try parseRuns("2M"));
    for ([_][]const u8{ "", "0", "K", "-1", "1.5K", "99999999999G" }) |bad| {
        try std.testing.expectError(error.InvalidRuns, parseRuns(bad));
    }
}
