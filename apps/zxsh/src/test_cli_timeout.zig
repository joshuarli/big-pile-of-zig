const std = @import("std");
const builtin = @import("builtin");
const process = @import("process");
const test_paths = @import("test_paths");

const testing = std.testing;

extern "c" fn mkfifo(path: [*:0]const u8, mode: std.c.mode_t) c_int;

test "zxsh retains child statuses when its parent ignored SIGCHLD" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    const alloc = testing.allocator;
    const root = try tmp.dir.realPathFileAlloc(io, ".", alloc);
    defer alloc.free(root);
    const candidate = try std.Io.Dir.cwd().realPathFileAlloc(io, test_paths.zxsh, alloc);
    defer alloc.free(candidate);
    try tmp.dir.writeFile(io, .{ .sub_path = "child.xsh", .data =
        \\let status = process.run(process.command_argv("/bin/sh", ["sh", "-c", "exit 7"]))?
        \\assert status.exited_with(7)
    });
    var child = try process.Child.spawn(alloc, io, .{
        .argv = &.{ candidate, "child.xsh" },
        .cwd = root,
        .ignored_signals = &.{@intFromEnum(std.posix.SIG.CHLD)},
        .stdin = .ignore,
    });
    defer child.deinit(io);
    var output = try child.output(alloc, io, .{ .max_bytes = 4096, .timeout = .{ .duration = .{ .raw = .fromSeconds(3), .clock = .awake } } });
    defer output.deinit(alloc);
    try testing.expect(!output.timed_out);
    try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
}

test "zxsht runs a renamed pair from a project whose tests sit in its top directory" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const io = testing.io;
    const root = try tmp.dir.realPathFileAlloc(io, ".", arena);
    const zxsht = try std.Io.Dir.cwd().realPathFileAlloc(io, test_paths.zxsht, arena);
    try std.Io.Dir.cwd().copyFile(zxsht, tmp.dir, "xsht", io, .{});
    try tmp.dir.symLink(io, try std.Io.Dir.cwd().realPathFileAlloc(io, test_paths.zxsh, arena), "xsh", .{});
    try tmp.dir.writeFile(io, .{ .sub_path = "xsht-config.ini", .data = "test_roots = .\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "one_test.xsh", .data =
        \\test nested { |ctx|
        \\  assert ctx.xsh_bin.name() == "xsh"
        \\  assert ctx.file.display() == "./one_test.xsh"
        \\  assert ctx.core_dir.resolve()? == fs.cwd()?.resolve()?
        \\  let script = test.temp_file(ctx, contents: b"exit 7\n")?
        \\  let status = process.run(process.command_argv(ctx.xsh_bin, ["xsh", script.display()]))?
        \\  assert status.exited_with(7)
        \\}
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "two.xsh", .data = "test unselected { |_| assert false }\n" });
    var env: std.process.Environ.Map = .init(arena);
    try env.put("TMPDIR", root);
    var child = try process.Child.spawn(arena, io, .{
        .argv = &.{ try std.fs.path.join(arena, &.{ root, "xsht" }), "test", "_test.xsh" },
        .cwd = root,
        .environ_map = &env,
        .stdin = .ignore,
    });
    defer child.deinit(io);
    const output = try child.output(arena, io, .{ .max_bytes = 4096, .timeout = .{ .duration = .{ .raw = .fromSeconds(10), .clock = .awake } } });
    try testing.expect(!output.timed_out);
    try testing.expectEqualStrings("running 1 tests\n./one_test.xsh::nested ... ok\ntest result: ok. 1 passed; 0 failed; 0 skipped\n", output.stdout);
    try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
}

test "xsht fmt asks the modules that a script imports to be documented, not the script" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const io = testing.io;
    const zxsht = try std.Io.Dir.cwd().realPathFileAlloc(io, test_paths.zxsht, arena);
    const entry = "## stray\nuse helper\nprint   $helper.x\n";
    const documented = "##! m\n\n## x\nexport let x   = 1\n";
    for ([_]struct { []const u8, ?[]const u8 }{
        .{ documented, null },
        .{ "##! m\n\n## stray\nlet y = 1\n\n## x\nexport let x   = 1\n", "check.orphan-doc-comment" },
        .{ "##! a\n\n" ++ documented, "check.duplicate-module-doc" },
        .{ "export let x   = 1\n", "check.missing-public-doc" },
    }) |case| {
        const helper, const finding = case;
        try tmp.dir.writeFile(io, .{ .sub_path = "helper.xsh", .data = helper });
        for ([_][]const []const u8{ &.{ "first.xsh", "second.xsh" }, &.{"helper.xsh"} }) |files| {
            for ([_][]const u8{ "first.xsh", "second.xsh" }) |name| try tmp.dir.writeFile(io, .{ .sub_path = name, .data = entry });
            const argv = try std.mem.concat(arena, []const u8, &.{ &.{ zxsht, "fmt" }, files });
            const ran = try std.process.run(arena, io, .{ .argv = argv, .cwd = .{ .dir = tmp.dir } });
            errdefer std.debug.print("{s}\n{s}\n", .{ helper, ran.stderr });
            const refused = if (files.len == 2) finding else null;
            try testing.expectEqual(std.process.Child.Term{ .exited = if (refused == null) 0 else 2 }, ran.term);
            // Two scripts import the module, and its finding is told once.
            if (refused) |code| try testing.expectEqual(@as(usize, 1), std.mem.count(u8, ran.stderr, code)) else try testing.expectEqualStrings("", ran.stderr);
            const written = try tmp.dir.readFileAlloc(io, files[0], arena, .limited(256));
            try testing.expectEqual(refused == null, std.mem.indexOf(u8, written, "   ") == null);
        }
    }
}

test "print --flush in a parallel callback shows its line ahead of buffered output" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const io = testing.io;
    const root = try tmp.dir.realPathFileAlloc(io, ".", arena);
    const zxsh = try std.Io.Dir.cwd().realPathFileAlloc(io, test_paths.zxsh, arena);
    try tmp.dir.writeFile(io, .{ .sub_path = "script.xsh", .data =
        \\print "before"
        \\let counted = [1, 2] |> par-map(jobs: 2) { |n|
        \\  if n == 1 {
        \\    print "held"
        \\    print --flush "shown"
        \\    run sh -c "echo child"
        \\  }
        \\  n
        \\} |> collect
        \\print ${counted.len()}
    });
    var child = try process.Child.spawn(arena, io, .{ .argv = &.{ zxsh, "script.xsh" }, .cwd = root, .stdin = .ignore });
    defer child.deinit(io);
    const output = try child.output(arena, io, .{ .max_bytes = 4096, .timeout = .{ .duration = .{ .raw = .fromSeconds(10), .clock = .awake } } });
    try testing.expect(!output.timed_out);
    try testing.expectEqualStrings("shown\nchild\nbefore\nheld\n2\n", output.stdout);
}

test "ordinary zxsh ignores observation variable paths without touching files" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const io = testing.io;
    const root = try tmp.dir.realPathFileAlloc(io, ".", arena);
    const candidate = try std.Io.Dir.cwd().realPathFileAlloc(io, test_paths.zxsh, arena);
    try tmp.dir.writeFile(io, .{ .sub_path = "script.xsh", .data = "print ${env.get(\"ZXSH_TEST_PREPARATION_OBSERVATION\")?}\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "ordinary", .data = "zxsh-test-preparation-v1\n0" });
    const fifo = try std.fmt.allocPrintSentinel(arena, "{s}/fifo", .{root}, 0);
    try testing.expectEqual(@as(c_int, 0), mkfifo(fifo, 0o600));
    for ([_][]const u8{ "ordinary", "fifo" }) |name| {
        const path = try std.fs.path.join(arena, &.{ root, name });
        var env: std.process.Environ.Map = .init(arena);
        try env.put("ZXSH_TEST_PREPARATION_OBSERVATION", path);
        var child = try process.Child.spawn(arena, io, .{
            .argv = &.{ candidate, "script.xsh" }, .cwd = root, .environ_map = &env,
            .stdin = .ignore,
        });
        defer child.deinit(io);
        var output = try child.output(arena, io, .{ .max_bytes = 4096, .timeout = .{ .duration = .{ .raw = .fromSeconds(3), .clock = .awake } } });
        defer output.deinit(arena);
        try testing.expect(!output.timed_out);
        try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
        try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{s}\n", .{path}), output.stdout);
        try testing.expectEqualStrings("", output.stderr);
    }
    const fd = std.c.open(fifo, .{ .ACCMODE = .RDWR, .NONBLOCK = true });
    try testing.expect(fd >= 3);
    const pipe: std.Io.File = .{ .handle = fd, .flags = .{ .nonblocking = true } };
    defer pipe.close(io);
    const bytes = "zxsh-test-preparation-v1\n0";
    try testing.expectEqual(@as(isize, bytes.len), std.c.write(fd, bytes.ptr, bytes.len));
    const fd_value = try std.fmt.allocPrint(arena, "fd:{d}", .{fd});
    var env: std.process.Environ.Map = .init(arena);
    try env.put("ZXSH_TEST_PREPARATION_OBSERVATION", fd_value);
    var child = try process.Child.spawn(arena, io, .{
        .argv = &.{ candidate, "script.xsh" }, .cwd = root, .environ_map = &env,
        .stdin = .ignore, .inherited_file = pipe,
    });
    defer child.deinit(io);
    var output = try child.output(arena, io, .{ .max_bytes = 4096, .timeout = .{ .duration = .{ .raw = .fromSeconds(3), .clock = .awake } } });
    defer output.deinit(arena);
    try testing.expect(!output.timed_out);
    try testing.expectEqual(process.Term{ .exited = 0 }, output.term);
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{s}\n", .{fd_value}), output.stdout);
    var unread: [64]u8 = undefined;
    const count = std.c.read(fd, &unread, unread.len);
    try testing.expectEqual(@as(isize, bytes.len), count);
    try testing.expectEqualStrings(bytes, unread[0..@intCast(count)]);
    const saved = try tmp.dir.readFileAlloc(io, "ordinary", arena, .limited(64));
    try testing.expectEqualStrings("zxsh-test-preparation-v1\n0", saved);
    try testing.expectEqual(.named_pipe, (try tmp.dir.statFile(io, "fifo", .{})).kind);
}

test "native parity reports requests for prepared images and frontend statistics as unsupported" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\test prepared { |ctx|
        \\  let script = test.temp_file(ctx, contents: b"print hello\n")?
        \\  let cache = fp"{ctx.temp_root}/cache"
        \\  let ran = process.run(process.command_argv(ctx.xsh_bin, [ctx.xsh_bin, script], ctx.temp_root, {XSH_PREPARED_CACHE: cache.display()}, b""))?
        \\}
        \\test statistics { |ctx|
        \\  let script = test.temp_file(ctx, contents: b"print hello\n")?
        \\  let report = run.capture --text "zxsht" "frontend-stats" "--json" script
        \\}
    ;
    _ = try runFixture(arena, tmp.dir, source, .{ .watchdog = .fromSeconds(20), .stop_on_refusal = true, .jobs = "1" });
    try expectOutcomes(arena, tmp.dir, &.{
        .{ .case_id = "fixture.xsh::prepared", .outcome = "failed", .detail = "err[zxsh.unsupported]: prepared image caching is not supported by zxsh yet\n" },
        .{ .case_id = "fixture.xsh::statistics", .outcome = "failed", .detail = "err[zxsh.unsupported]: `xsht frontend-stats` is not supported by zxsh yet\n" },
    });
}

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
        .{ .case_id = "fixture.xsh::finishes", .outcome = "passed" },
        .{ .case_id = "fixture.xsh::loop_expires", .outcome = "timed_out", .detail = "30ms" },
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
        \\  assert "case_finished" in earlier_events and "fixture.xsh::earlier" in earlier_events
        \\  p"started".write("ready")?
        \\  let _ = p"blocked".read_text()?
        \\}
        \\test sequel { |ctx|
        \\  p"sequel".write("unexpected")?
        \\}
        \\
    ;
    const started = std.Io.Clock.Timestamp.now(testing.io, .awake);
    const output = try runFixture(arena, tmp.dir, source, .{ .watchdog = .fromSeconds(12), .jobs = "1" });
    const elapsed = std.Io.Clock.Timestamp.untilNow(started, testing.io).raw;
    try testing.expect(elapsed.nanoseconds >= std.Io.Duration.fromSeconds(6).nanoseconds);
    try testing.expect(std.mem.indexOf(u8, output.stderr, "after 6s of cancellation; process shutdown is required") != null);
    try expectOutcomes(arena, tmp.dir, &.{
        .{ .case_id = "fixture.xsh::earlier", .outcome = "passed" },
        .{ .case_id = "fixture.xsh::fifo_expires", .outcome = "timed_out", .detail = "1s" },
        .{ .case_id = "fixture.xsh::sequel", .outcome = "not_executed", .detail = "stopped after the first failure" },
    });
    const marker = try tmp.dir.readFileAlloc(testing.io, "started", arena, .limited(32));
    try testing.expectEqualStrings("ready", marker);
    try testing.expectError(error.FileNotFound, tmp.dir.access(testing.io, "sequel", .{}));
}

test "zxsht runs a file's tests at once and reports them in declaration order" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\test first { |ctx|
        \\  p"first-started".write("ready")?
        \\  while p"second-started".exists()? == false { time.sleep(10ms) }
        \\  time.sleep(300ms)
        \\}
        \\test second { |ctx|
        \\  p"second-started".write("ready")?
        \\  while p"first-started".exists()? == false { time.sleep(10ms) }
        \\}
        \\
    ;
    const output = try runFixture(arena, tmp.dir, source, .{ .watchdog = .fromSeconds(10), .status = 0 });
    try testing.expectEqualStrings("fixture.xsh::first ... ok\nfixture.xsh::second ... ok\ntest result: ok. 2 passed; 0 failed; 0 skipped\n", output.stdout);
    try testing.expectEqualStrings("", output.stderr);
    try expectOutcomes(arena, tmp.dir, &.{
        .{ .case_id = "fixture.xsh::first", .outcome = "passed" },
        .{ .case_id = "fixture.xsh::second", .outcome = "passed" },
    });
}

test "zxsht admits another file within the worker budget and reports in selection order" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    for ([_][]const u8{ "1", "2" }) |jobs| {
        var tmp = testing.tmpDir(.{});
        defer tmp.cleanup();
        const parallel = jobs[0] == '2';
        const first = if (parallel)
            "test first { wait until p\"ready\".exists()? within 5s every 10ms }\n"
        else
            "test first { p\"ready\".write(\"\")? }\n";
        const second = if (parallel)
            "test second { p\"ready\".write(\"\")? }\n"
        else
            "test second { assert p\"ready\".exists()? }\n";
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "other.xsh", .data = second });
        const output = try runFixture(arena, tmp.dir, first, .{
            .selection = &.{ "fixture.xsh", "other.xsh" },
            .watchdog = .fromSeconds(10),
            .jobs = jobs,
            .status = 0,
        });
        try testing.expectEqualStrings("fixture.xsh::first ... ok\nother.xsh::second ... ok\ntest result: ok. 2 passed; 0 failed; 0 skipped\n", output.stdout);
        try expectOutcomes(arena, tmp.dir, &.{
            .{ .case_id = "fixture.xsh::first", .outcome = "passed" },
            .{ .case_id = "other.xsh::second", .outcome = "passed" },
        });
    }
}

test "discovery progress preserves explicit file stdout and lifecycle outcomes" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var stdout: []const u8 = "";
    for ([_]bool{ false, true }) |progress| {
        var tmp = testing.tmpDir(.{});
        defer tmp.cleanup();
        const output = try runFixture(arena, tmp.dir, "test pass { assert true }\n", .{
            .watchdog = .fromSeconds(10),
            .status = 0,
            .progress = progress,
        });
        if (progress) {
            try testing.expectEqualStrings(stdout, output.stdout);
            try testing.expectEqualStrings("xsht: finding native test files\nxsht: native test files to load: 1\nxsht: native test files to check: 1\nxsht: checked 1/1 native test files\n", output.stderr);
        } else {
            stdout = output.stdout;
            try testing.expectEqualStrings("", output.stderr);
        }
        try expectOutcomes(arena, tmp.dir, &.{.{ .case_id = "fixture.xsh::pass", .outcome = "passed" }});
    }
}

test "coverage records actual checkpoints up to a failing assertion and attributes helper calls" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const source =
        \\pure inc(n: Int) -> Int {
        \\  n + 1
        \\}
        \\test fail_here { |_|
        \\  assert inc(1) == 3
        \\  assert true
        \\}
        \\test other { |_| assert true }
    ;
    _ = try runFixture(arena, tmp.dir, source, .{
        .watchdog = .fromSeconds(5),
        .selection = &.{ "--cov-json", "nested/report.json", "fixture.xsh" },
        .jobs = "1",
    });
    const data = try tmp.dir.readFileAlloc(testing.io, "nested/report.json", arena, .limited(4096));
    const report = try std.json.parseFromSliceLeaky(struct {
        source_coverage: [1]struct {
            executable_line_numbers: []const u32,
            covered_lines: usize,
            covered_procs: usize,
            line_tests: std.json.ArrayHashMap([]const []const u8),
        },
    }, arena, data, .{ .ignore_unknown_fields = true });
    const file = report.source_coverage[0];
    try testing.expectEqualSlices(u32, &.{ 2, 3, 5, 6, 8 }, file.executable_line_numbers);
    try testing.expectEqual(3, file.covered_lines);
    try testing.expectEqual(3, file.covered_procs);
    try testing.expect(!file.line_tests.map.contains("6"));
    try testing.expectEqualStrings("fixture.xsh::fail_here", file.line_tests.map.get("2").?[0]);
    try testing.expectEqualStrings("fixture.xsh::other", file.line_tests.map.get("8").?[0]);
}

test "coverage write failure belongs to the run and preserves the passing case" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const output = try runFixture(arena, tmp.dir, "test pass { assert true }\n", .{
        .watchdog = .fromSeconds(5),
        .selection = &.{ "--cov-json", ".", "fixture.xsh" },
    });
    try testing.expect(std.mem.indexOf(u8, output.stdout, "coverage-json ... FAILED") != null);
    try expectOutcomes(arena, tmp.dir, &.{.{ .case_id = "fixture.xsh::pass", .outcome = "passed" }});
    const events = try tmp.dir.readFileAlloc(testing.io, "events.jsonl", arena, .limited(4096));
    const last = std.mem.trimEnd(u8, events, "\n");
    const end = try std.json.parseFromSliceLeaky(struct {
        status: u8,
        reason: struct { kind: []const u8 },
        counts: struct { passed: usize, failed: usize },
    }, arena, last[std.mem.lastIndexOfScalar(u8, last, '\n').? + 1 ..], .{ .ignore_unknown_fields = true });
    try testing.expectEqual(1, end.status);
    try testing.expectEqualStrings("coverage_failure", end.reason.kind);
    try testing.expectEqual(1, end.counts.passed);
    try testing.expectEqual(0, end.counts.failed);
}

test "coverage refuses unmeasured branches without replacing a previous report" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "report.json", .data = "previous" });
    const output = try runFixture(arena, tmp.dir, "test branch { |_| if true { assert true } }\n", .{
        .watchdog = .fromSeconds(5),
        .status = 2,
        .selection = &.{ "--cov-json", "report.json", "fixture.xsh" },
    });
    try testing.expect(std.mem.indexOf(u8, output.stderr, "err[zxsh.unsupported]") != null);
    try testing.expectEqualStrings("previous", try tmp.dir.readFileAlloc(testing.io, "report.json", arena, .limited(4096)));
}

test "filtered discovery cannot hide invalid UTF-8 when progress is enabled" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    for ([_]bool{ false, true }) |progress| {
        var tmp = testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.createDir(testing.io, "tests", .default_dir);
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "tests/bad.xsh", .data = "\xff" });
        const output = try runFixture(arena, tmp.dir, "test pass { assert true }\n", .{
            .watchdog = .fromSeconds(10),
            .status = 2,
            .progress = progress,
            .filter = "pass",
        });
        try testing.expect(std.mem.indexOf(u8, output.stderr, "tests/bad.xsh is not valid UTF-8") != null);
        try testing.expect(std.mem.indexOf(u8, output.stdout, "1 passed; 0 failed; 0 skipped") != null);
    }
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

test "zxsht check writes JSON diagnostics to stdout and rejects a repeated format" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const io = testing.io;
    const cwd = try tmp.dir.realPathFileAlloc(io, ".", arena);
    const zxsht = try std.Io.Dir.cwd().realPathFileAlloc(io, test_paths.zxsht, arena);
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.xsh", .data = "let n: Any = true\nif n { print yes }\n" });
    const cases = [_]struct { args: []const []const u8, json: bool }{
        .{ .args = &.{ zxsht, "check", "--format=json", "bad.xsh" }, .json = true },
        .{ .args = &.{ zxsht, "check", "--format", "json", "--format", "text", "bad.xsh" }, .json = false },
    };
    for (cases) |case| {
        var child = try process.Child.spawn(arena, io, .{ .argv = case.args, .cwd = cwd, .stdin = .ignore });
        defer child.deinit(io);
        var output = try child.output(arena, io, .{
            .max_bytes = 4096,
            .timeout = .{ .duration = .{ .raw = .fromSeconds(3), .clock = .awake } },
        });
        defer output.deinit(arena);
        try testing.expect(!output.timed_out);
        try testing.expectEqual(process.Term{ .exited = 2 }, output.term);
        if (case.json) {
            const diagnostic = try std.json.parseFromSliceLeaky(std.json.Value, arena, output.stdout, .{});
            try testing.expectEqualStrings("check.dynamic-boundary", diagnostic.object.get("code").?.string);
            try testing.expectEqualStrings("xsht check: ", output.stderr[0.."xsht check: ".len]);
            const fix = diagnostic.object.get("fixes").?.array.items[0].object;
            try testing.expectEqual(@as(i64, 22), fix.get("start_offset").?.integer);
            try testing.expectEqual(@as(i64, 22), fix.get("end_offset").?.integer);
            try testing.expectEqualStrings(".require(Bool)?", fix.get("replacement").?.string);
        } else {
            try testing.expectEqualStrings("", output.stdout);
            try testing.expectEqualStrings("xsht: `xsht check --format` may be given once\n", output.stderr);
        }
    }
}

test "zxsht reports a file that does not check as one failed case" {
    const cases = [_]struct { source: []const u8, diagnostics: []const u8 }{
        .{
            .source = "test mismatch { |ctx|\n  let x: Int = \"a\"\n}\n",
            .diagnostics = "err[check.type-mismatch]: type mismatch\n" ++
                "  <FILE>:2:16\n" ++
                "    let x: Int = \"a\"\n" ++
                "                 ^^^ expected Int, found Str\n",
        },
        .{
            .source = "var n = 0\ntest fine { |ctx|\n  assert true\n}\n",
            .diagnostics = "err[check.test-top-level]: test files cannot run top-level commands, mutation, or control flow\n" ++
                "  <FILE>:1:1\n" ++
                "  var n = 0\n" ++
                "  ^^^^^^^^^ not allowed at test file top level\n",
        },
        .{
            .source = "test broken { |ctx|\n  let = 1\n}\n",
            .diagnostics = "err[parse.expected-ident]: expected binding name\n" ++
                "  <FILE>:2:7\n" ++
                "    let = 1\n" ++
                "        ^ expected binding name\n",
        },
    };
    for (cases) |case| {
        var tmp = testing.tmpDir(.{});
        defer tmp.cleanup();
        var state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer state.deinit();
        const arena = state.allocator();
        const dir = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
        const file = try std.fmt.allocPrint(arena, "{s}/fixture.xsh", .{dir});
        const diagnostics = try std.mem.replaceOwned(u8, arena, case.diagnostics, "<FILE>", file);
        const output = try runFixture(arena, tmp.dir, case.source, .{ .watchdog = .fromSeconds(3) });
        try testing.expectEqualStrings("", output.stderr);
        try testing.expectEqualStrings(try std.fmt.allocPrint(
            arena,
            "fixture.xsh ... FAILED\n\nfailures:\n\n---- fixture.xsh ----\n{s}\ntest result: FAILED. 0 passed; 1 failed; 0 skipped\n",
            .{diagnostics},
        ), output.stdout);
        try expectOutcomes(arena, tmp.dir, &.{
            .{ .case_id = "fixture.xsh", .outcome = "failed", .detail = diagnostics },
        });
    }
}

test "zxsht still rejects a file zxsh refuses as unsupported" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const output = try runFixture(arena, tmp.dir, "test refused { |ctx|\n  let value = [1] |> map .to_str()\n}\n", .{
        .watchdog = .fromSeconds(3),
        .status = 2,
    });
    try testing.expectEqualStrings("test result: FAILED. 0 passed; 0 failed; 0 skipped\n", output.stdout);
    try testing.expect(std.mem.indexOf(u8, output.stderr, "err[zxsh.unsupported]") != null);
    const data = try tmp.dir.readFileAlloc(testing.io, "events.jsonl", arena, .limited(4096));
    try testing.expectEqualStrings("{\"event\":\"file_rejected\",\"file\":\"fixture.xsh\",\"reason\":\"unsupported\"}\n", data);
}

test "native parity stops the refused case and continues past an ordinary child exit two" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\test refused { |ctx|
        \\  test.timeout(ctx, 10s)
        \\  let script = test.temp_file(ctx, contents: b"let report = rx\"(?i)a{100001}\"\n")?
        \\  let log = fp"{ctx.temp_root}/err"
        \\  let ran = process.run(process.command_argv(ctx.xsh_bin, [ctx.xsh_bin, script], ctx.temp_root, {}, b"", log, log))?
        \\  p"continued-after-refusal".write("unexpected")
        \\}
        \\test ordinary { |ctx|
        \\  test.timeout(ctx, 10s)
        \\  let script = test.temp_file(ctx, contents: b"let name = system.uname()\nexit 2\n")?
        \\  let log = fp"{ctx.temp_root}/err"
        \\  let ran = process.run(process.command_argv(ctx.xsh_bin, [ctx.xsh_bin, script], ctx.temp_root, {}, b"", log, log))?
        \\  assert ran.exit_code()? == 2
        \\}
        \\
    ;
    _ = try runFixture(arena, tmp.dir, source, .{ .watchdog = .fromSeconds(20), .stop_on_refusal = true });
    try testing.expectError(error.FileNotFound, tmp.dir.access(testing.io, "continued-after-refusal", .{}));
    try expectOutcomes(arena, tmp.dir, &.{
        .{ .case_id = "fixture.xsh::ordinary", .outcome = "passed" },
        .{ .case_id = "fixture.xsh::refused", .outcome = "failed", .detail = "err[zxsh.unsupported]: this regex pattern is not supported by zxsh yet\n" },
    });
}

test "native parity ends a FIFO write when a spawned child refuses its script" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\test refused_reader { |ctx|
        \\  test.timeout(ctx, 10s)
        \\  let script = test.temp_file(ctx, contents: b"let report = rx\"(?i)a{100001}\"\n")?
        \\  let log = fp"{ctx.temp_root}/err"
        \\  let fifo = fp"{ctx.temp_root}/fifo"
        \\  fs.mkfifo(fifo, 0o600)?
        \\  let child = spawn process.command_argv(ctx.xsh_bin, [ctx.xsh_bin, script], ctx.temp_root, {}, b"", log, log)?
        \\  fifo.write("never read")
        \\  p"continued-after-refusal".write("unexpected")
        \\}
        \\test refused_process { |ctx|
        \\  test.timeout(ctx, 10s)
        \\  let script = test.temp_file(ctx, contents: b"let report = rx\"(?i)a{100002}\"\n")?
        \\  let log = fp"{ctx.temp_root}/err"
        \\  let ran = process.run(process.command_argv(ctx.xsh_bin, [ctx.xsh_bin, script], ctx.temp_root, {}, b"", log, log))?
        \\}
        \\
    ;
    _ = try runFixture(arena, tmp.dir, source, .{ .watchdog = .fromSeconds(20), .stop_on_refusal = true });
    try testing.expectError(error.FileNotFound, tmp.dir.access(testing.io, "continued-after-refusal", .{}));
    try expectOutcomes(arena, tmp.dir, &.{
        .{ .case_id = "fixture.xsh::refused_process", .outcome = "failed", .detail = "err[zxsh.unsupported]: this regex pattern is not supported by zxsh yet\n" },
        .{ .case_id = "fixture.xsh::refused_reader", .outcome = "failed", .detail = "err[zxsh.unsupported]: this regex pattern is not supported by zxsh yet\n" },
    });
}

test "a test that returns a proc's assertion error reports KIND: MESSAGE as xsht does" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\proc same(actual: Bytes) [error] -> Result[Unit, Error] {
        \\  assert actual == b"b", "differs"
        \\}
        \\
        \\test returned {
        \\  same(b"a")?
        \\}
        \\
    ;
    _ = try runFixture(arena, tmp.dir, source, .{ .watchdog = .fromSeconds(20) });
    try expectOutcomes(arena, tmp.dir, &.{
        .{ .case_id = "fixture.xsh::returned", .outcome = "failed", .detail = "AssertionError.Failed: assertion failed: actual == b\"b\": differs\nleft: [97]\nright: [98]" },
    });
}

test "native parity ends a polling sleep when a spawned child refuses its script" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\test refused_writer { |ctx|
        \\  test.timeout(ctx, 10s)
        \\  let script = test.temp_file(ctx, contents: b"let report = rx\"(?i)a{100001}\"\n")?
        \\  let log = fp"{ctx.temp_root}/err"
        \\  let child = spawn process.command_argv(ctx.xsh_bin, [ctx.xsh_bin, script], ctx.temp_root, {}, b"", log, log)?
        \\  while ! fp"{ctx.temp_root}/never".exists()? {
        \\    time.sleep(100ms)
        \\  }
        \\  p"continued-after-refusal".write("unexpected")
        \\}
        \\
    ;
    _ = try runFixture(arena, tmp.dir, source, .{ .watchdog = .fromSeconds(20), .stop_on_refusal = true });
    try testing.expectError(error.FileNotFound, tmp.dir.access(testing.io, "continued-after-refusal", .{}));
    try expectOutcomes(arena, tmp.dir, &.{
        .{ .case_id = "fixture.xsh::refused_writer", .outcome = "failed", .detail = "err[zxsh.unsupported]: this regex pattern is not supported by zxsh yet\n" },
    });
}

test "native parity reports a namespace child's refused Linux primitive as unsupported" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\test refused_in_namespace { |ctx|
        \\  test.timeout(ctx, 10s)
        \\  let script = test.temp_file(ctx, contents: b"let dump = linux.network_dump()?\n")?
        \\  let log = fp"{ctx.temp_root}/err"
        \\  let status = linux.run_in_namespaces(process.command_argv(ctx.xsh_bin, [ctx.xsh_bin, script], ctx.temp_root, {}, b"", log, log), unshare: [])?
        \\  p"continued-after-refusal".write("unexpected")
        \\}
        \\
    ;
    _ = try runFixture(arena, tmp.dir, source, .{ .watchdog = .fromSeconds(20), .stop_on_refusal = true });
    try testing.expectError(error.FileNotFound, tmp.dir.access(testing.io, "continued-after-refusal", .{}));
    try expectOutcomes(arena, tmp.dir, &.{
        .{ .case_id = "fixture.xsh::refused_in_namespace", .outcome = "failed", .detail = "err[zxsh.unsupported]: `linux.network_dump` on Linux is not supported by zxsh yet\n" },
    });
}

test "exact inventory reports skipped cases as incomplete and excludes unselected tests" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "ids.json", .data = "[\"fixture.xsh::skip\"]" });
    const output = try runFixture(arena, tmp.dir,
        \\test excluded { |_| assert false }
        \\test skip { |_| test.skip("no adapter") }
    , .{ .watchdog = .fromSeconds(5), .status = 2, .selection = &.{ "--exact-ids-file", "ids.json" } });
    try testing.expect(std.mem.startsWith(u8, output.stdout, "running 1 tests\n"));
    try expectOutcomes(arena, tmp.dir, &.{.{ .case_id = "fixture.xsh::skip", .outcome = "skipped", .detail = "no adapter" }});
}

const FixtureRun = struct {
    watchdog: std.Io.Duration,
    selection: ?[]const []const u8 = null,
    progress: bool = false,
    filter: ?[]const u8 = null,
    sink: []const u8 = "events.jsonl",
    stop_on_refusal: bool = false,
    status: u8 = 1,
    /// `--jobs`; a fixture that needs its tests one after another sets "1".
    jobs: ?[]const u8 = null,
};

fn runFixture(arena: std.mem.Allocator, dir: std.Io.Dir, source: []const u8, options: FixtureRun) !process.Output {
    const io = testing.io;
    const cwd = try dir.realPathFileAlloc(io, ".", arena);
    const emitted = try std.Io.Dir.cwd().realPathFileAlloc(io, test_paths.zxsht, arena);
    const zxsht = if (options.stop_on_refusal) bin: {
        // The test runner resolves zxsh beside itself. Zig emits the two binaries in separate cache directories.
        try std.Io.Dir.cwd().copyFile(emitted, dir, "zxsht", io, .{});
        const candidate = try std.Io.Dir.cwd().realPathFileAlloc(io, test_paths.zxsh, arena);
        try dir.symLink(io, candidate, "zxsh", .{});
        break :bin try dir.realPathFileAlloc(io, "zxsht", arena);
    } else emitted;
    try dir.writeFile(io, .{ .sub_path = if (options.filter != null) "tests/fixture.xsh" else "fixture.xsh", .data = source });
    var env: std.process.Environ.Map = .init(arena);
    try env.put("TMPDIR", cwd);
    if (options.stop_on_refusal) try env.put("PATH", cwd);

    var args: std.ArrayList([]const u8) = .empty;
    try args.appendSlice(arena, &.{ zxsht, "test", "--timeout", "1s", "--events-jsonl", options.sink });
    try args.appendSlice(arena, options.selection orelse &.{options.filter orelse "fixture.xsh"});
    if (options.stop_on_refusal) try args.append(arena, "--stop-on-unsupported");
    if (options.progress) try args.append(arena, "--progress");
    if (options.jobs) |jobs| try args.appendSlice(arena, &.{ "--jobs", jobs });
    var child = try process.Child.spawn(arena, io, .{
        .argv = args.items,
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
    const Header = struct {
        event: enum { run_started, case_started, case_finished, run_finished },
        schema: u8,
        run_id: []const u8,
        case_id: ?[]const u8 = null,
    };
    const options: std.json.ParseOptions = .{ .ignore_unknown_fields = true };
    const first = try std.json.parseFromSliceLeaky(Header, arena, rows.next().?, options);
    try testing.expectEqual(.run_started, first.event);
    try testing.expectEqual(1, first.schema);
    var count: usize = 0;
    var starts: usize = 0;
    while (rows.next()) |row| {
        const header = try std.json.parseFromSliceLeaky(Header, arena, row, options);
        try testing.expectEqualStrings(first.run_id, header.run_id);
        try testing.expectEqual(1, header.schema);
        if (header.event == .case_started) {
            try testing.expect(starts < expected.len);
            try testing.expectEqualStrings(expected[starts].case_id, header.case_id.?);
            starts += 1;
            continue;
        }
        if (header.event == .run_finished) {
            try testing.expectEqualStrings("", rows.rest());
            try testing.expectEqual(expected.len, count);
            const summary = try std.json.parseFromSliceLeaky(struct { selected: usize, completed: usize }, arena, row, options);
            try testing.expectEqual(expected.len, summary.selected);
            try testing.expectEqual(count, summary.completed);
            return;
        }
        // Native timing consumers reject extra terminal fields.
        const terminal = try std.json.parseFromSliceLeaky(struct {
            schema: u8,
            run_id: []const u8,
            event: []const u8,
            case_id: []const u8,
            outcome: []const u8,
            duration_ns: u64,
            reason: ?struct {
                kind: []const u8,
                detail: []const u8,
                limit: ?[]const u8 = null,
            },
        }, arena, row, .{});
        const actual: CaseOutcome = .{
            .event = terminal.event,
            .case_id = terminal.case_id,
            .outcome = terminal.outcome,
            .detail = if (terminal.reason) |reason| reason.limit orelse reason.detail else null,
        };
        try testing.expect(count < expected.len);
        try testing.expectEqualDeep(expected[count], actual);
        if (std.mem.eql(u8, actual.outcome, "not_executed")) {
            try testing.expect(starts <= count);
        } else try testing.expect(starts > count);
        count += 1;
    }
    return error.MissingRunSummary;
}
