const std = @import("std");
const process = @import("process");
const test_paths = @import("test_paths");

const testing = std.testing;

extern "c" fn mkfifo(path: [*:0]const u8, mode: std.c.mode_t) c_int;

test "zxsht continues after a cooperative native timeout" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\test loop_expires { |ctx|
        \\  test.timeout(ctx, 30ms)
        \\  var n = 0
        \\  while true { n += 1 }
        \\}
        \\test finishes { |ctx|
        \\  assert true
        \\}
        \\
    ;
    const output = try runFixture(arena, tmp.dir, source, .{ .watchdog = .fromSeconds(3) });
    try testing.expectEqualStrings("", output.stderr);
    try expectOutcomes(arena, tmp.dir, &.{
        .{ .case_id = "fixture.xsh::loop_expires", .outcome = "timed_out", .detail = "30ms" },
        .{ .case_id = "fixture.xsh::finishes", .outcome = "passed" },
    });
}

test "zxsht reports forced FIFO shutdown and stops before the next test" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const dir = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const fifo = try std.fmt.allocPrintSentinel(arena, "{s}/blocked", .{dir}, 0);
    try testing.expectEqual(@as(c_int, 0), mkfifo(fifo, 0o600));

    const source =
        \\test earlier { |ctx|
        \\  assert true
        \\}
        \\test fifo_expires { |ctx|
        \\  let earlier_events = p"events.jsonl".read_text()?
        \\  assert "fixture.xsh::earlier" in earlier_events
        \\  p"started".write("ready")?
        \\  let _ = p"blocked".read_text()?
        \\}
        \\test sequel { |ctx|
        \\  p"sequel".write("unexpected")?
        \\}
        \\
    ;
    const started = std.Io.Clock.Timestamp.now(testing.io, .awake);
    const output = try runFixture(arena, tmp.dir, source, .{ .watchdog = .fromSeconds(12) });
    const elapsed = std.Io.Clock.Timestamp.untilNow(started, testing.io).raw;
    try testing.expect(elapsed.nanoseconds >= std.Io.Duration.fromSeconds(6).nanoseconds);
    try testing.expect(std.mem.indexOf(u8, output.stderr, "after 6s of cancellation; process shutdown is required") != null);
    try expectOutcomes(arena, tmp.dir, &.{
        .{ .case_id = "fixture.xsh::earlier", .outcome = "passed" },
        .{ .case_id = "fixture.xsh::fifo_expires", .outcome = "timed_out", .detail = "1s" },
    });
    const marker = try tmp.dir.readFileAlloc(testing.io, "started", arena, .limited(32));
    try testing.expectEqualStrings("ready", marker);
    try testing.expectError(error.FileNotFound, tmp.dir.access(testing.io, "sequel", .{}));
}

test "zxsht refuses existing event paths before starting a test" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const io = testing.io;
    const dir = try tmp.dir.realPathFileAlloc(io, ".", arena);
    const fifo = try std.fmt.allocPrintSentinel(arena, "{s}/events.fifo", .{dir}, 0);
    try testing.expectEqual(@as(c_int, 0), mkfifo(fifo, 0o600));
    try tmp.dir.writeFile(io, .{ .sub_path = "events.existing", .data = "keep these bytes" });
    try tmp.dir.symLink(io, "events.existing", "events.symlink", .{});

    const source =
        \\test should_not_start { |ctx|
        \\  p"started".write("unexpected")?
        \\}
        \\
    ;
    for ([_][]const u8{ "events.fifo", "events.existing", "events.symlink" }) |sink| {
        const output = try runFixture(arena, tmp.dir, source, .{
            .watchdog = .fromSeconds(3),
            .sink = sink,
            .status = 2,
        });
        try testing.expectEqualStrings("", output.stdout);
        try testing.expect(std.mem.indexOf(u8, output.stderr, "cannot create test events") != null);
        try testing.expect(std.mem.indexOf(u8, output.stderr, sink) != null);
    }
    try testing.expectError(error.FileNotFound, tmp.dir.access(io, "started", .{}));
    const fifo_stat = try tmp.dir.statFile(io, "events.fifo", .{});
    try testing.expectEqual(.named_pipe, fifo_stat.kind);
    const kept = try tmp.dir.readFileAlloc(io, "events.existing", arena, .limited(32));
    try testing.expectEqualStrings("keep these bytes", kept);
    var target: [32]u8 = undefined;
    const actual = try tmp.dir.readLink(io, "events.symlink", &target);
    try testing.expectEqualStrings("events.existing", target[0..actual]);
}

const FixtureRun = struct {
    watchdog: std.Io.Duration,
    sink: []const u8 = "events.jsonl",
    status: u8 = 1,
};

fn runFixture(arena: std.mem.Allocator, dir: std.Io.Dir, source: []const u8, options: FixtureRun) !process.Output {
    const io = testing.io;
    const cwd = try dir.realPathFileAlloc(io, ".", arena);
    const zxsht = try std.Io.Dir.cwd().realPathFileAlloc(io, test_paths.zxsht, arena);
    try dir.writeFile(io, .{ .sub_path = "fixture.xsh", .data = source });
    var env: std.process.Environ.Map = .init(arena);
    try env.put("TMPDIR", cwd);

    var child = try process.Child.spawn(arena, io, .{
        .argv = &.{ zxsht, "test", "--timeout", "1s", "--events-jsonl", options.sink, "fixture.xsh" },
        .cwd = cwd,
        .environ_map = &env,
        .stdin = .ignore,
        .process_group = .new,
    });
    defer {
        if (child.result() == null) _ = child.signalGroup(@intFromEnum(std.posix.SIG.KILL));
        child.deinit(io);
    }
    const output = try child.output(arena, io, .{
        .max_bytes = 64 * 1024,
        .timeout = .{ .duration = .{ .raw = options.watchdog, .clock = .awake } },
    });
    errdefer std.debug.print("zxsht stdout:\n{s}\nstderr:\n{s}\n", .{ output.stdout, output.stderr });
    try testing.expect(!output.timed_out);
    try testing.expectEqual(process.Term{ .exited = options.status }, output.term);
    return output;
}

const CaseOutcome = struct {
    event: []const u8 = "case_finished",
    case_id: []const u8,
    outcome: []const u8,
    detail: ?[]const u8 = null,
};

fn expectOutcomes(arena: std.mem.Allocator, dir: std.Io.Dir, expected: []const CaseOutcome) !void {
    const data = try dir.readFileAlloc(testing.io, "events.jsonl", arena, .limited(64 * 1024));
    var rows = std.mem.splitScalar(u8, data, '\n');
    var count: usize = 0;
    while (rows.next()) |row| {
        if (row.len == 0) continue;
        const actual = try std.json.parseFromSliceLeaky(CaseOutcome, arena, row, .{});
        try testing.expect(count < expected.len);
        try testing.expectEqualDeep(expected[count], actual);
        count += 1;
    }
    try testing.expectEqual(expected.len, count);
}
