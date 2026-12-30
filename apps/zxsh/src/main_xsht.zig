//! `zxsht test [--events-jsonl PATH] [--timeout DURATION] [--jobs N] [FILE... | --exact-id ID... | --exact-ids-file FILE]` runs the native tests the
//! files declare, or only the tests the IDs name; `zxsht check FILE...` checks them and runs nothing. Each file is checked as a whole first; each test then runs
//! in a fresh evaluator after the file's top level, in a worker process, several at once.
//!
//! A file that fails to parse, check or satisfy the test-file top-level rules
//! is one failed case whose id is the file path, as in XSH; its diagnostics are
//! printed under `failures:`. A file zxsh refuses as unsupported, or cannot
//! read, is rejected instead.
//!
//! Exit status 0 includes legacy skips. Failures return 1. Rejected files,
//! bad arguments and incomplete exact-ID runs return 2.

const std = @import("std");
const builtin = @import("builtin");
const zio = @import("zio");
const cli = @import("cli.zig");
const handler_tools = @import("handler_tools.zig");
const process = @import("process");
const rootfs = @import("rootfs");
const walk = @import("walk").xsh;
const runner_scratch = @import("runner_scratch.zig");
const test_select = @import("test_select.zig");
const Coverage = @import("Coverage.zig");
const test_identity = @import("test_identity.zig");
const child_wire = @import("coverage_child_wire.zig");
const xsht_annotate = @import("xsht_annotate.zig");
const Discovery = @import("xsht_discovery.zig").Discovery;
const xsht_exports = @import("xsht_exports.zig");
const xsht_fix = @import("xsht_fix.zig");
const xsht_lint = @import("xsht_lint.zig");
const xsht_reference = @import("xsht_reference.zig");
const zxsh = @import("zxsh.zig");

pub const std_options: std.Options = .{ .log_level = .err };

const usage = "usage: zxsht test [--keep-temp] [--stop-on-unsupported] [--events-jsonl PATH] [--timeout DURATION] [--jobs N] [FILE... | --exact-id ID... | --exact-ids-file FILE]\n       zxsht check [--summary] FILE...\n       zxsht lint [--only lint.dead-code] FILE...\n       zxsht lint --fix FILE\n       zxsht fmt FILE\n       zxsht trace FILE\n";

fn interruptNative(signal: std.posix.SIG) callconv(.c) void {
    const errno = std.c._errno();
    const saved_errno = errno.*;
    defer errno.* = saved_errno;
    if (!zxsh.eval.native_supervisor_active.load(.monotonic)) {
        const action: std.posix.Sigaction = .{ .handler = .{ .handler = std.posix.SIG.DFL }, .mask = std.posix.sigemptyset(), .flags = 0 };
        std.posix.sigaction(signal, &action, null);
        if (std.c.kill(std.c.getpid(), signal) != 0) std.c._exit(@intCast(128 + @intFromEnum(signal)));
        return;
    }
    _ = zxsh.eval.native_interrupt_signal.cmpxchgStrong(0, @intCast(@intFromEnum(signal)), .release, .monotonic);
}

fn forwardNativeInterrupt(io: std.Io, clock: ?*zxsh.eval.TestClock) noreturn {
    const signal: std.posix.SIG = @enumFromInt(zxsh.eval.native_interrupt_signal.load(.acquire));
    if (clock) |active| active.stopWorkerGroups();
    if (clock) |active| while (true) switch (active.claimInterrupt()) {
        .wait => {
            io.sleep(.fromMilliseconds(10), .awake) catch {
                // A canceled pause does not transfer ownership of the launch.
                continue;
            };
        },
        .forward => break,
        .kill_group => |group| {
            if (group > 0) _ = std.c.kill(-group, .KILL);
            break;
        }
    };
    const action: std.posix.Sigaction = .{ .handler = .{ .handler = std.posix.SIG.DFL }, .mask = std.posix.sigemptyset(), .flags = 0 };
    std.posix.sigaction(signal, &action, null);
    var unblocked = std.posix.sigemptyset();
    std.posix.sigaddset(&unblocked, signal);
    std.posix.sigprocmask(std.posix.SIG.UNBLOCK, &unblocked, null);
    _ = std.c.kill(std.c.getpid(), signal);
    std.process.exit(@intCast(128 + @backingInt(signal)));
}

const test_options = @import("xsht_test_options.zig");
pub const TestOption = test_options.TestOption;
pub const testOption = test_options.testOption;

fn notePreparationRefusal(io: std.Io, environ: *const std.process.Environ.Map, reason: []const u8) void {
    const value = environ.get(zxsh.eval.preparation_observation_env) orelse return;
    if (!std.mem.startsWith(u8, value, "fd:")) return;
    const fd = std.fmt.parseInt(std.posix.fd_t, value[3..], 10) catch return;
    const file: std.Io.File = .{ .handle = fd, .flags = .{ .nonblocking = true } };
    if (zxsh.eval.readPreparationHeader(io, file) == null) return;
    zxsh.eval.markPreparationRefusal(io, file, reason) catch return;
}

fn refuse(io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, reason: []const u8) std.Io.Writer.Error!u8 {
    notePreparationRefusal(io, env, reason);
    try err.print("err[zxsh.unsupported]: {s}\n", .{reason});
    return 2;
}

fn isHelp(arg: []const u8) bool {
    return std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help");
}

fn unsupportedCommand(command: []const u8) bool {
    const commands = [_][]const u8{ "profile", "frontend-stats", "runtime-stats", "ir-tags" };
    for (commands) |name| if (std.mem.eql(u8, command, name)) return true;
    return false;
}

/// One entry of the `failures:` block: the case id and what follows its header.
const FailureBlock = struct { id: []const u8, message: []const u8 };

const Totals = struct {
    passed: u32 = 0,
    failed: u32 = 0,
    skipped: u32 = 0,
    rejected_files: u32 = 0,
    invalid_selection: bool = false,
    summary_written: bool = false,
    cleanup_failure: ?[]const u8 = null,
    failures: std.ArrayList(FailureBlock) = .empty,
    /// A test's evaluator outlived its cancellation grace, which ends the run.
    forced: bool = false,
};

pub fn main(init: std.process.Init.Minimal) !u8 {
    return @import("cli_main.zig").run(init, runMain);
}

fn runMain(argv_source: std.process.Args, env: *std.process.Environ.Map, gpa: std.mem.Allocator) !u8 {
    {
        var probe: std.heap.ArenaAllocator = .init(gpa);
        defer probe.deinit();
        const words = try argv_source.toSlice(probe.allocator());
        if (words.len >= 2 and std.mem.eql(u8, words[1], @import("test_linux_fake.zig").run_command)) return @import("main.zig").runScript(argv_source, env, gpa, true);
    }
    var runtime = try zio.Runtime.init(gpa, .{});
    defer runtime.deinit();
    const io = runtime.io();

    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var out_buffer: [64 * 1024]u8 = undefined;
    var err_buffer: [16 * 1024]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(io, &out_buffer);
    var err = std.Io.File.stderr().writerStreaming(io, &err_buffer);
    defer out.interface.flush() catch {};
    defer err.interface.flush() catch {};

    const raw_argv = try argv_source.toSlice(arena);
    var inherited_scratch: ?runner_scratch.Context = null;
    defer if (inherited_scratch) |context| context.close();
    const argv = if (raw_argv.len >= 2 and std.mem.eql(u8, raw_argv[1], runner_scratch.nested_flag)) blk: {
        if (!runner_scratch.available or raw_argv.len < 4 or !test_options.coverageInvocation(raw_argv[3..])) return 2;
        const channel = std.fmt.parseInt(std.c.fd_t, raw_argv[2], 10) catch return 2;
        if (channel < 3) return 2;
        defer _ = std.c.close(channel);
        inherited_scratch = runner_scratch.receive(arena, io, channel, .nested) catch {
            try err.interface.writeAll("xsht: unauthenticated private scratch context\n");
            return 2;
        };
        const ordinary = try arena.alloc([:0]const u8, raw_argv.len - 2);
        ordinary[0] = raw_argv[0];
        @memcpy(ordinary[1..], raw_argv[3..]);
        break :blk ordinary;
    } else raw_argv;
    if (argv.len >= 2 and std.mem.eql(u8, argv[1], worker_flag))
        return testWorker(gpa, arena, io, env, &err.interface, argv[2..], false);
    if (argv.len >= 2 and std.mem.eql(u8, argv[1], owned_worker_flag))
        return testWorker(gpa, arena, io, env, &err.interface, argv[2..], true);
    if (argv.len < 2 or isHelp(argv[1])) {
        try out.interface.writeAll(xsht_reference.help(null).?);
        return 0;
    }
    const command = argv[1];
    const args = argv[2..];
    if (std.mem.eql(u8, command, "help")) {
        if (args.len > 1) {
            try err.interface.writeAll("xsht: `xsht help` accepts at most one command\n");
            return 2;
        }
        const topic = if (args.len == 0) null else if (isHelp(args[0])) "help" else args[0];
        const help = xsht_reference.help(topic) orelse {
            try err.interface.print("xsht: unknown command or help topic '{s}'\n", .{topic.?});
            return 2;
        };
        try out.interface.writeAll(help);
        return 0;
    }
    if (xsht_reference.help(command)) |help| {
        if (args.len != 0 and isHelp(args[0])) {
            try out.interface.writeAll(help);
            return 0;
        }
    }
    if (std.mem.eql(u8, command, "module-graph")) return @import("xsht_module_graph.zig").run(arena, io, &out.interface, &err.interface, args);
    if (std.mem.eql(u8, command, "api")) return @import("xsht_api.zig").run(arena, io, &out.interface, &err.interface, args);
    if (std.mem.eql(u8, command, "guide")) return @import("xsht_guide.zig").run(arena, &out.interface, &err.interface, args);
    if (std.mem.eql(u8, command, "grammar")) return xsht_reference.grammar(arena, &out.interface, &err.interface, args);
    if (std.mem.eql(u8, command, "highlight")) return highlight(arena, io, &out.interface, &err.interface, args);
    if (std.mem.eql(u8, command, "ast")) return inspectSyntax(arena, io, &out.interface, &err.interface, args);
    if (std.mem.eql(u8, command, "grep") or std.mem.eql(u8, command, "refactor")) return searchScripts(arena, io, env, &out.interface, &err.interface, args, std.mem.eql(u8, command, "refactor"));
    if (std.mem.eql(u8, command, "desugar")) return desugar(arena, io, env, &out.interface, &err.interface, args);
    if (std.mem.eql(u8, command, "lint")) {
        if (try lintOptions(arena, io, env, &out.interface, &err.interface, args)) |outcome| {
            switch (outcome) {
                .status => |status| return status,
                .run => |run| return check(arena, io, env, &out.interface, &err.interface, run.paths, .lint, run.only, run.deny_notes, true),
            }
        }
    }
    if (std.mem.eql(u8, command, "check")) return check(arena, io, env, &out.interface, &err.interface, args, .check, &.{}, false, false);
    if (argv.len >= 2 and std.mem.eql(u8, argv[1], "lint")) {
        if (argv.len >= 4 and std.mem.eql(u8, argv[2], "--only") and std.mem.eql(u8, argv[3], "lint.dead-code")) {
            return check(arena, io, env, &out.interface, &err.interface, argv[4..], .lint_dead_code, &.{}, false, false);
        }
        for (argv[2..]) |arg| {
            if (std.mem.startsWith(u8, arg, "-")) return refuse(io, env, &err.interface, "`xsht lint` options are not supported by zxsh yet");
        }
        return check(arena, io, env, &out.interface, &err.interface, argv[2..], .lint, &.{}, false, false);
    }
    if (std.mem.eql(u8, command, "fmt")) return formatFiles(arena, io, env, &out.interface, &err.interface, args);
    if (std.mem.eql(u8, command, "trace")) return trace(gpa, arena, io, env, &out.interface, &err.interface, argv[0], args);
    if (std.mem.eql(u8, command, "profile") and @import("profile_compare_cli.zig").selected(args)) {
        return @import("profile_compare_cli.zig").run(arena, io, &out.interface, &err.interface, args, xsht_reference.help("profile").?);
    }
    if (argv.len >= 2 and unsupportedCommand(argv[1])) {
        return refuse(io, env, &err.interface, try std.fmt.allocPrint(arena, "`xsht {s}` is not supported by zxsh yet", .{argv[1]}));
    }
    if (!std.mem.eql(u8, command, "test")) {
        try err.interface.print("xsht: unknown command '{s}'\n", .{command});
        return 2;
    }
    if (hasListOption(args)) return listTests(arena, io, env, &out.interface, &err.interface, args);
    const action: std.posix.Sigaction = .{ .handler = .{ .handler = interruptNative }, .mask = std.posix.sigemptyset(), .flags = 0 };
    var previous_int: std.posix.Sigaction = undefined;
    var previous_term: std.posix.Sigaction = undefined;
    std.posix.sigaction(.INT, &action, &previous_int);
    std.posix.sigaction(.TERM, &action, &previous_term);
    defer {
        std.posix.sigaction(.INT, &previous_int, null);
        std.posix.sigaction(.TERM, &previous_term, null);
        if (zxsh.eval.native_interrupt_signal.load(.acquire) != 0) forwardNativeInterrupt(io, null);
    }
    var events_path: ?[]const u8 = null;
    var keep_temp = false;
    var progress = false;
    var fail_fast = false;
    var nocapture = false;
    var exact = false;
    var coverage = false;
    var coverage_json: ?[]const u8 = null;
    var coverage_api = false;
    var stop_on_refusal = false;
    var limit = default_test_limit;
    var jobs: ?usize = null;
    var files: std.ArrayList([]const u8) = .empty;
    var exact_ids: std.ArrayList([]const u8) = .empty;
    var ids_file: ?[]const u8 = null;
    var options = true;
    var i: usize = 2;
    while (i < argv.len) : (i += 1) {
        if (options and std.mem.eql(u8, argv[i], "--")) {
            options = false;
            continue;
        }
        const option = if (options) testOption(argv[i]) else .file;
        if (option == .progress) {
            progress = true;
            continue;
        }
        if (option == .stop_on_refusal) {
            stop_on_refusal = true;
            continue;
        }
        if (option == .keep_temp) {
            keep_temp = true;
            continue;
        }
        if (option == .fail_fast) {
            fail_fast = true;
            continue;
        }
        if (option == .nocapture) {
            nocapture = true;
            continue;
        }
        if (option == .exact) {
            exact = true;
            continue;
        }
        if (option == .unknown) {
            try err.interface.print("xsht: unknown `xsht test` option '{s}'\n", .{argv[i]});
            return 2;
        }
        if (option == .events_jsonl) {
            i += 1;
            if (i == argv.len) {
                try err.interface.writeAll(usage);
                return 2;
            }
            events_path = argv[i];
            continue;
        }
        if (option == .jobs) {
            i += 1;
            if (i == argv.len) {
                try err.interface.writeAll("xsht: `xsht test --jobs` requires N\n");
                return 2;
            }
            jobs = positiveCount(argv[i]) orelse {
                try err.interface.writeAll("xsht: `--jobs` must be a positive integer\n");
                return 2;
            };
            continue;
        }
        if (option == .exact_ids_file) {
            i += 1;
            if (i == argv.len or ids_file != null) {
                try err.interface.writeAll("xsht: `--exact-ids-file` requires one file\n");
                return 2;
            }
            ids_file = argv[i];
            continue;
        }
        if (option == .help) return refuse(io, env, &err.interface, "`xsht test --help` is not supported by zxsh yet");
        if (option == .coverage) {
            coverage = true;
            continue;
        }
        if (option == .coverage_json) {
            i += 1;
            if (i == argv.len) {
                try err.interface.writeAll("xsht: `xsht test --cov-json` requires FILE\n");
                return 2;
            }
            coverage_json = argv[i];
            continue;
        }
        if (option == .api) {
            coverage_api = true;
            continue;
        }
        if (option == .exact_id) {
            i += 1;
            if (i == argv.len) {
                try err.interface.writeAll(usage);
                return 2;
            }
            try exact_ids.append(arena, argv[i]);
            continue;
        }
        if (option == .timeout) {
            i += 1;
            if (i == argv.len) {
                try err.interface.writeAll(usage);
                return 2;
            }
            if (std.mem.eql(u8, argv[i], "none") or std.mem.eql(u8, argv[i], "0")) {
                limit = null;
            } else {
                const millis = cli.parseDuration(argv[i]) orelse {
                    try err.interface.print("zxsht: `--timeout` expects a duration such as 30s or 5m, or 0 or none; got '{s}'\n", .{argv[i]});
                    return 2;
                };
                limit = if (millis == 0) null else .fromNanoseconds(@as(i96, millis) * std.time.ns_per_ms);
            }
            continue;
        }
        try files.append(arena, argv[i]);
    }
    if (coverage_api and !coverage) {
        try err.interface.writeAll("xsht: `--api` requires `--cov`\n");
        return 2;
    }
    if (try loadExactIds(arena, io, &err.interface, ids_file, &exact_ids, exact or files.items.len != 0)) |status| return status;
    if (exact and files.items.len == 0 and exact_ids.items.len == 0) {
        try err.interface.writeAll("xsht: `--exact` requires FILTER\n");
        return 2;
    }
    if (coverage_api) return refuse(io, env, &err.interface, "`xsht test --api` coverage is not supported by zxsh yet");
    if (progress) try findingTests(&err.interface);
    const project_filters: ?[]const []const u8 = if (exact_ids.items.len != 0) null else if (exact or files.items.len == 0) files.items else for (files.items) |path| {
        // A name that is no file is a filter, even one such as `_test.xsh`.
        const stat = std.Io.Dir.cwd().statFile(io, path, .{}) catch break files.items;
        if (stat.kind == .directory or !std.mem.eql(u8, std.fs.path.extension(path), ".xsh")) break files.items;
    } else null;
    if (exact_ids.items.len != 0) {
        if (exact or files.items.len != 0) {
            try err.interface.writeAll("xsht: `--exact-id` cannot combine with FILTER or `--exact`\n");
            return 2;
        }
    }
    var project = try Discovery.init(arena, io, &err.interface);
    project.checkTestRoots() catch |failure| switch (failure) {
        error.DiscoveryFailed => return 2,
        else => return failure,
    };
    if (exact_ids.items.len != 0) {
        if (try selectExact(arena, io, env, &err.interface, &project, exact_ids.items, &files)) |status| return status;
    } else if (project_filters != null) {
        const discovered = project.testFiles() catch |failure| switch (failure) {
            error.DiscoveryFailed => return 2,
            else => return failure,
        };
        files = .empty;
        try files.appendSlice(arena, discovered);
        std.mem.sort([]const u8, files.items, {}, pathLessThan);
    }
    if (zxsh.eval.native_interrupt_signal.load(.acquire) != 0) forwardNativeInterrupt(io, null);

    var events_buffer: [4096]u8 = undefined;
    var events: ?std.Io.File.Writer = if (events_path) |path| blk: {
        // Hold the new file throughout the run, including forced shutdown.
        const file = std.Io.Dir.cwd().createFile(io, path, .{ .exclusive = true }) catch |e| {
            try err.interface.print("zxsht: cannot create test events {s}: {s}\n", .{ path, @errorName(e) });
            return 2;
        };
        break :blk file.writerStreaming(io, &events_buffer);
    } else null;
    defer if (events) |writer| writer.file.close(io);
    const executable = std.process.executablePathAlloc(io, arena) catch "zxsht";
    const xsh_bin = try interpreterBeside(arena, io, executable);
    // Only the outer ledger consumes this private request. Workers and
    // scripts must see the same environment as an ordinary test run.
    const frontier = events != null and stop_on_refusal and std.mem.eql(u8, env.get("ZXSH_FRONTIER_FAILURES") orelse "", "1");
    if (frontier) _ = env.orderedRemove("ZXSH_FRONTIER_FAILURES");
    if (coverage or coverage_json != null) _ = env.orderedRemove(child_wire.env_name);
    const temp_base = env.get("TMPDIR") orelse "/tmp";
    var totals: Totals = .{};
    var collector: ?Coverage = if (coverage or coverage_json != null) .{
        .arena = arena,
        .path = coverage_json,
        .show_text = coverage,
    } else null;
    const run_nanos = std.Io.Timestamp.now(io, .real).toNanoseconds();
    const run: Run = .{
        .gpa = gpa,
        .arena = arena,
        .io = io,
        .out = &out.interface,
        .err = &err.interface,
        .events = if (events) |*writer| writer else null,
        .coverage = if (collector) |*value| value else null,
        .executable = executable,
        .env = env,
        .xsh_bin = xsh_bin,
        .temp_base = temp_base,
        .inherited_scratch = inherited_scratch,
        .test_limit = limit,
        .keep_temp = keep_temp,
        .stop_on_refusal = stop_on_refusal,
        .frontier = frontier,
        .run_nanos = run_nanos,
        .exact_ids = exact_ids.items,
        .jobs = if (fail_fast or nocapture) 1 else jobs,
        .fail_fast = fail_fast,
        .nocapture = nocapture,
        .filters = project_filters orelse &.{},
        .exact_filter = exact,
    };
    return executeTests(run, files.items, project_filters != null, progress, &totals) catch |failure| switch (failure) {
        error.EventWriteFailed => {
            const cause = events.?.err orelse error.WriteFailed;
            if (!totals.summary_written) try writeTestSummary(run, &totals, true);
            try err.interface.print("xsht: cannot write test events: {s}\n", .{eventWriteMessage(cause)});
            return if (totals.forced or totals.failed != 0) 1 else 2;
        },
        else => return failure,
    };
}

fn selectedScopeDisjoint(project: []const u8, scope: []const u8) bool {
    if (std.mem.eql(u8, project, scope) or std.mem.eql(u8, project, "/") or std.mem.eql(u8, scope, "/")) return false;
    if (std.mem.startsWith(u8, scope, project) and scope.len > project.len and scope[project.len] == '/') return false;
    if (std.mem.startsWith(u8, project, scope) and project.len > scope.len and project[scope.len] == '/') return false;
    return true;
}

test "selected coverage roots must be disjoint from private scratch scopes" {
    const t = std.testing;
    try t.expect(selectedScopeDisjoint("/project", "/tmp/xsh-run"));
    try t.expect(selectedScopeDisjoint("/project-a", "/project"));
    try t.expect(!selectedScopeDisjoint("/project", "/project"));
    try t.expect(!selectedScopeDisjoint("/project", "/project/tmp/xsh-run"));
    try t.expect(!selectedScopeDisjoint("/tmp/xsh-run/project", "/tmp/xsh-run"));
    try t.expect(!selectedScopeDisjoint("/", "/tmp/xsh-run"));
    try t.expect(!selectedScopeDisjoint("/project", "/"));
}

fn trySelectedCoverage(run: Run, files: []const NativeFile, totals: *const Totals, collector: *Coverage) !?*SelectedRun {
    if (comptime builtin.os.tag != .linux) return null;
    if (!collector.show_text or collector.path != null or run.keep_temp or run.nocapture or totals.rejected_files != 0 or
        totals.invalid_selection or files.len != 1 or files[0].invalid() or files[0].selected.len != 1) return null;
    if (files[0].prepared != .prepared or files[0].prepared.prepared != .program) return null;
    // Already admitted ordinary whole-program coverage keeps its original
    // path. This route is for independently proven closed selected bodies
    // in an otherwise statically refused whole file, not a generic fallback.
    const legacy = files[0].coverage orelse return null;
    if (!legacy.recorder.unsupported) return null;
    const chosen = files[0].selected[0];
    const explicitly_selected = if (run.exact_ids.len == 1 and run.filters.len == 0)
        std.mem.eql(u8, run.exact_ids[0], chosen.id)
    else if (run.exact_ids.len == 0 and run.exact_filter and run.filters.len == 1)
        std.mem.eql(u8, run.filters[0], chosen.id)
    else false;
    if (!explicitly_selected) return null;
    const root = std.process.currentPathAlloc(run.io, run.arena) catch return null;
    const own = run.scratch orelse return null;
    if (!own.current(run.arena, run.io) or !selectedScopeDisjoint(root, own.path)) return null;
    if (run.inherited_scratch) |outer| if (!selectedScopeDisjoint(root, outer.path)) return null;
    // No relevant scratch-pruning scope in this first route. Never substitute
    // an unauthenticated path list for the ordinary coverage discovery.
    var quiet: std.Io.Writer.Allocating = .init(run.gpa);
    defer quiet.deinit();
    const admission = selected_worker.prepare(run.arena, run.io, run.env, &quiet.writer, root, chosen.id) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
    if (quiet.written().len != 0 or !admission.legacy_refused or admission.plan.selected != chosen.function or
        !std.mem.eql(u8, admission.program.ir.functions[admission.plan.selected].name, chosen.name)) return null;
    // An independent selected plan must name the exact whole prepared image
    // that the ordinary file selection admitted, not a rewritten test body.
    const ordinary = files[0].prepared.prepared.program;
    const ordinary_digest = zxsh.prepared_cache.coverageProgramDigest(run.arena, ordinary.ir) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.TooLarge => return null,
    };
    if (!std.mem.eql(u8, &ordinary_digest, &admission.program_digest)) return null;
    const state = try run.arena.create(SelectedRun);
    var nonce: [32]u8 = undefined;
    run.io.random(&nonce);
    state.* = .{ .admission = admission, .request = .from(admission, nonce) };
    collector.bindSelected(root, admission) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
    return state;
}

fn executeTests(options: Run, paths_in: []const []const u8, project: bool, progress: bool, totals: *Totals) !u8 {
    var run = options;
    var files: std.ArrayList(NativeFile) = .empty;
    const paths = try selectedTestPaths(run.arena, run.io, paths_in, run.filters, run.exact_filter);
    if (progress) try reportTestPaths(run.err, paths.len);
    if (try prepareProjectTests(run, paths, &files, totals, progress)) |status| return status;
    const normalized_base = try tempBaseForCases(std.Io.Dir.cwd(), run.io, run.arena, run.temp_base, files.items);
    if (normalized_base) |base| run.temp_base = base;
    const own_scope: ?OwnedRunScope = if (normalized_base != null and runner_scratch.available) try OwnedRunScope.create(run) else null;
    defer if (own_scope) |scope| scope.finish(run);
    if (own_scope) |scope| {
        run.temp_base = scope.context.path;
        run.scratch = scope.context;
    }
    if (run.coverage) |collector| {
        run.selected_coverage = try trySelectedCoverage(run, files.items, totals, collector);
        if (run.selected_coverage == null) {
            collector.discover(run.io, run.env, run.err, run.inherited_scratch, run.scratch) catch |failure| switch (failure) {
                error.UnsupportedCoverage => return refuse(run.io, run.env, run.err, Coverage.unsupported),
                error.DiscoveryFailed => return 2,
                else => return failure,
            };
            if (totals.rejected_files != 0) return refuse(run.io, run.env, run.err, Coverage.unsupported);
            for (files.items) |file| {
                if (file.selected.len == 0 or !std.unicode.utf8ValidateSlice(file.path)) return refuse(run.io, run.env, run.err, Coverage.unsupported);
                const program = file.prepared.prepared.program;
                const bound = collector.bind(file.path, file.coverage.?, program.ir, file.selected) catch |failure| switch (failure) {
                    error.UnsupportedJsonSites => return refuse(run.io, run.env, run.err, Coverage.unsupported_json_sites),
                    else => return failure,
                };
                if (!bound) return refuse(run.io, run.env, run.err, Coverage.unsupported);
            }
        }
    }
    var ledger: Ledger = undefined;
    if (run.events) |sink| {
        ledger = .{ .sink = sink, .io = run.io, .started = .now(run.io, .awake), .run_id = try std.fmt.allocPrint(run.arena, "{d}-{d}", .{ std.c.getpid(), run.run_nanos }) };
        for (files.items) |file| {
            for (file.selected) |selection| if (!try ledger.select(run, selection.id)) return 2;
            if (file.invalid() and !try ledger.select(run, try test_identity.display(run.arena, file.path))) return 2;
        }
        // Refusals without runnable cases retain the standalone file_rejected record.
        if (ledger.cases.count() != 0 or (files.items.len == 0 and totals.rejected_files == 0)) {
            try ledger.begin(run.jobs);
            run.ledger = &ledger;
        }
    }
    if (project or run.exact_ids.len != 0) {
        var count: usize = 0;
        for (files.items) |file| count += file.selected.len + @as(usize, @intFromBool(file.invalid()));
        try run.out.print("running {d} tests\n", .{if (project) count else run.exact_ids.len});
    }
    var remaining = files.items;
    while (remaining.len != 0) {
        // Rejections report in place and can stop the run before later files.
        var count: usize = 0;
        while (count < remaining.len and remaining[count].selected.len != 0) count += 1;
        if (count == 0) {
            try reportRejectedFile(run, remaining[0], totals);
            remaining = remaining[1..];
        } else {
            try runTests(run, remaining[0..count], totals);
            remaining = remaining[count..];
        }
        if (zxsh.eval.native_interrupt_signal.load(.acquire) != 0) forwardNativeInterrupt(run.io, null);
        if (totals.invalid_selection) return 2;
        if (totals.forced or totals.cleanup_failure != null or (run.fail_fast and totals.failed != 0)) break;
    }
    const case_failed = totals.failed != 0;
    var coverage_failure: ?[]const u8 = null;
    if (run.coverage) |collector| {
        if (try collector.write(run.io)) |message| {
            coverage_failure = message;
            totals.failed += 1;
            try run.out.writeAll("test coverage-json ... FAILED\n");
            try totals.failures.append(run.arena, .{ .id = "coverage-json", .message = message });
        }
        if (collector.show_text) {
            try run.out.writeByte('\n');
            if (try collector.writeText(run.out)) |message| {
                coverage_failure = coverage_failure orelse message;
                totals.failed += 1;
                try run.out.writeAll("test coverage ... FAILED\n");
                try totals.failures.append(run.arena, .{ .id = "coverage", .message = message });
            }
        }
    }
    const incomplete = totals.cleanup_failure != null or (run.exact_ids.len != 0 and totals.skipped != 0);
    try writeTestSummary(run, totals, incomplete);
    if (totals.forced) {
        try run.err.writeAll("zxsht: native test thread remains running after 6s of cancellation; process shutdown is required\n");
    }
    const status: u8 = if (totals.forced) 1 else if (totals.rejected_files != 0) 2 else if (totals.failed != 0) 1 else if (incomplete) 2 else 0;
    if (run.ledger) |events| try events.end(run.arena, status, totals.cleanup_failure, coverage_failure, case_failed);
    return status;
}

// A failed event sink does not erase already observed case outcomes or
// failure details, but cannot admit more work or publish run_finished.
fn writeTestSummary(run: Run, totals: *Totals, incomplete: bool) !void {
    if (totals.failures.items.len != 0) {
        try run.out.writeAll("\nfailures:\n\n");
        for (totals.failures.items) |file| {
            try run.out.print("---- {s} ----\n{s}", .{ file.id, file.message });
            if (!std.mem.endsWith(u8, file.message, "\n")) try run.out.writeByte('\n');
            try run.out.writeByte('\n');
        }
    }
    if (totals.cleanup_failure) |message| try run.err.print("xsht: {s}\n", .{message});
    const verdict = if (totals.failed != 0 or totals.rejected_files != 0) "FAILED" else if (incomplete) "INCOMPLETE" else "ok";
    try run.out.print("test result: {s}. {d} passed; {d} failed; {d} skipped\n", .{ verdict, totals.passed, totals.failed, totals.skipped });
    totals.summary_written = true;
}

fn hasListOption(args: []const [:0]const u8) bool {
    var index: usize = 0;
    while (index < args.len) : (index += 1) {
        if (std.mem.eql(u8, args[index], "--")) break;
        switch (testOption(args[index])) {
            .list, .list_json => return true,
            .exact_id, .exact_ids_file, .timeout, .jobs, .events_jsonl, .coverage_json => index += 1,
            else => {},
        }
    }
    return false;
}

fn findingTests(err: *std.Io.Writer) !void {
    try err.writeAll("xsht: finding native test files\n");
    try err.flush();
}

/// The interpreter installed beside this tool, which runs nested scripts. A
/// pair installed under other names keeps them one letter apart, as `zxsh`
/// and `zxsht` are, so a tool called `xsht` runs the `xsh` beside it.
fn interpreterBeside(arena: std.mem.Allocator, io: std.Io, executable: []const u8) error{OutOfMemory}![]const u8 {
    const dir = std.fs.path.dirname(executable) orelse ".";
    const standard = try std.fs.path.join(arena, &.{ dir, "zxsh" });
    const own = std.fs.path.basename(executable);
    if (own.len < 2 or !std.mem.endsWith(u8, own, "t")) return standard;
    std.Io.Dir.cwd().access(io, standard, .{}) catch {
        const renamed = try std.fs.path.join(arena, &.{ dir, own[0 .. own.len - 1] });
        std.Io.Dir.cwd().access(io, renamed, .{}) catch return standard;
        return renamed;
    };
    return standard;
}

fn selectedTestPaths(arena: std.mem.Allocator, io: std.Io, paths: []const []const u8, filters: []const []const u8, exact: bool) ![]const []const u8 {
    if (filters.len == 0) return paths;
    var selected: std.ArrayList([]const u8) = .empty;
    for (paths) |path| {
        const shown = try test_identity.display(arena, path);
        var text: ?[]const u8 = null;
        defer if (text) |source| arena.free(source);
        for (filters) |filter| {
            if (exact) {
                if (test_identity.inFile(filter, shown)) break;
            } else if (std.mem.indexOf(u8, shown, filter) != null or std.mem.indexOfScalar(u8, shown, ':') != null) {
                break;
            } else if (std.mem.indexOfScalar(u8, filter, ':')) |separator| {
                if (std.mem.endsWith(u8, shown, filter[0..separator])) break;
            } else {
                if (text == null) text = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(zxsh.max_source_bytes)) catch |failure| switch (failure) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => break,
                };
                if (!std.unicode.utf8ValidateSlice(text.?) or std.mem.indexOf(u8, text.?, filter) != null) break;
            }
        } else continue;
        try selected.append(arena, path);
    }
    return selected.items;
}

fn reportTestPaths(err: *std.Io.Writer, count: usize) !void {
    if (count == 0) {
        try err.writeAll("xsht: no native test files selected\n");
    } else {
        try err.print("xsht: native test files to load: {d}\nxsht: native test files to check: {d}\n", .{ count, count });
    }
    try err.flush();
}

fn checkedTests(io: std.Io, err: *std.Io.Writer, last: *std.Io.Clock.Timestamp, checked: usize, total: usize) !void {
    if (checked == 0 or (checked < total and elapsedNanos(io, last.*) < std.time.ns_per_s)) return;
    try err.print("xsht: checked {d}/{d} native test files\n", .{ checked, total });
    try err.flush();
    last.* = .now(io, .awake);
}

fn listTests(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, out: *std.Io.Writer, err: *std.Io.Writer, args: []const [:0]const u8) !u8 {
    var progress = false;
    var text = false;
    var json = false;
    var exact = false;
    var coverage = false;
    var coverage_api = false;
    var events = false;
    var options = true;
    var filters: std.ArrayList([]const u8) = .empty;
    var exact_ids: std.ArrayList([]const u8) = .empty;
    var ids_file: ?[]const u8 = null;
    var index: usize = 0;
    while (index < args.len) : (index += 1) {
        const arg = args[index];
        if (options and std.mem.eql(u8, arg, "--")) {
            options = false;
            continue;
        }
        switch (if (options) testOption(arg) else .file) {
            .list => text = true,
            .list_json => json = true,
            .progress => progress = true,
            .exact => exact = true,
            .coverage => coverage = true,
            .api => coverage_api = true,
            .help => {
                try out.writeAll(xsht_reference.help("test").?);
                return 0;
            },
            .file => try filters.append(arena, arg),
            .exact_id, .exact_ids_file, .events_jsonl, .jobs, .timeout, .coverage_json => |option| {
                index += 1;
                if (index == args.len) {
                    try err.print("xsht: `xsht test {s}` requires {s}\n", .{ arg, switch (option) {
                        .exact_id => "ID",
                        .exact_ids_file => "FILE",
                        .events_jsonl => "PATH",
                        .jobs => "N",
                        .timeout => "DURATION",
                        .coverage_json => "FILE",
                        else => unreachable,
                    } });
                    return 2;
                }
                if (option == .exact_id) try exact_ids.append(arena, args[index]);
                if (option == .exact_ids_file) {
                    if (ids_file != null) {
                        try err.writeAll("xsht: `--exact-ids-file` requires one file\n");
                        return 2;
                    }
                    ids_file = args[index];
                }
                if (option == .events_jsonl) events = true;
                if (option == .jobs and positiveCount(args[index]) == null) {
                    try err.writeAll("xsht: `--jobs` must be a positive integer\n");
                    return 2;
                }
            },
            .stop_on_refusal, .keep_temp, .fail_fast, .nocapture => {},
            .unknown => {
                try err.print("xsht: unknown `xsht test` option '{s}'\n", .{arg});
                return 2;
            },
        }
    }
    if (coverage_api and !coverage) {
        try err.writeAll("xsht: `--api` requires `--cov`\n");
        return 2;
    }
    if (text and json) {
        try err.writeAll("xsht: `--list-json` cannot combine with `--list`\n");
        return 2;
    }
    if (events) {
        try err.print("xsht: `--events-jsonl` cannot combine with `{s}`\n", .{if (json) "--list-json" else "--list"});
        return 2;
    }
    if (try loadExactIds(arena, io, err, ids_file, &exact_ids, exact or filters.items.len != 0)) |status| return status;
    if (exact and filters.items.len == 0 and exact_ids.items.len == 0) {
        try err.writeAll("xsht: `--exact` requires FILTER\n");
        return 2;
    }
    var exact_paths: std.ArrayList([]const u8) = .empty;
    var project = try Discovery.init(arena, io, err);
    project.checkTestRoots() catch |failure| switch (failure) {
        error.DiscoveryFailed => return 2,
        else => return failure,
    };
    if (progress) try findingTests(err);
    const paths = if (exact_ids.items.len != 0) selected: {
        if (filters.items.len != 0 or exact) {
            try err.writeAll("xsht: `--exact-id` cannot combine with FILTER or `--exact`\n");
            return 2;
        }
        if (try selectExact(arena, io, env, err, &project, exact_ids.items, &exact_paths)) |status| return status;
        break :selected exact_paths.items;
    } else discovered: {
        break :discovered project.testFiles() catch |failure| switch (failure) {
            error.DiscoveryFailed => return 2,
            else => return failure,
        };
    };
    var ids: std.ArrayList([]const u8) = .empty;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var invalid: std.ArrayList([]const u8) = .empty;
    var duplicate: ?[]const u8 = null;
    const selected_paths = try selectedTestPaths(arena, io, paths, filters.items, exact);
    if (progress) try reportTestPaths(err, selected_paths.len);
    var last_update: std.Io.Clock.Timestamp = .now(io, .awake);
    for (selected_paths, 0..) |path, checked| {
        if (progress) try checkedTests(io, err, &last_update, checked, selected_paths.len);
        const source = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(zxsh.max_source_bytes)) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        if (exact_ids.items.len == 0) {
            const display = if (std.mem.indexOfScalar(u8, path, '/') == null) try std.fmt.allocPrint(arena, "./{s}", .{path}) else path;
            const checked_source = zxsh.prepareScript(arena, io, env, display, source, .tests) catch |failure| switch (failure) {
                error.VerificationFailed => continue,
                else => return failure,
            };
            if (checked_source == .prepared and checked_source.prepared == .rejected and !checked_source.prepared.rejected.hasUnsupported()) {
                const shown = try test_identity.display(arena, path);
                if (try selectedInvalidFile(arena, path, source, filters.items, exact)) {
                    try invalid.append(arena, shown);
                    try test_identity.recordDiscovered(arena, &seen, &duplicate, shown);
                    try ids.append(arena, shown);
                }
                continue;
            }
        }
        for (try test_select.declaredTests(arena, path, source)) |decl| {
            if (decl.kind != .@"test") continue;
            const id = try test_identity.identifier(arena, path, decl.name);
            if (exact_ids.items.len != 0 and !exactSelected(exact_ids.items, id)) continue;
            if (!matchesFilters(filters.items, exact, id)) continue;
            try test_identity.recordDiscovered(arena, &seen, &duplicate, id);
            try ids.append(arena, id);
        }
    }
    if (progress) try checkedTests(io, err, &last_update, selected_paths.len, selected_paths.len);
    if (exact) for (filters.items) |filter| {
        if (seen.contains(filter)) continue;
        for (invalid.items) |path| {
            if (test_identity.inFile(filter, path)) break;
        } else {
            try err.print("xsht: no native tests matched exact filter: {s}\n", .{filter});
            return 2;
        }
    };
    if (duplicate) |id| {
        try err.print("xsht: duplicate discovered test ID: {s}\n", .{id});
        return 2;
    }
    std.mem.sort([]const u8, ids.items, {}, struct {
        fn lessThan(_: void, left: []const u8, right: []const u8) bool {
            return std.mem.lessThan(u8, left, right);
        }
    }.lessThan);
    if (json) {
        try std.json.Stringify.value(ids.items, .{}, out);
        try out.writeByte('\n');
    } else {
        for (ids.items) |id| try out.print("{s}\n", .{id});
    }
    return 0;
}

fn scriptOperand(err: *std.Io.Writer, command: []const u8, args: []const [:0]const u8) !?[]const u8 {
    var path: ?[]const u8 = null;
    for (args) |arg| {
        if (std.mem.startsWith(u8, arg, "-")) {
            try err.print("xsht: unknown `xsht {s}` option '{s}'\n", .{ command, arg });
            return null;
        }
        if (path != null) {
            try err.print("xsht: `xsht {s}` accepts exactly one SCRIPT\n", .{command});
            return null;
        }
        path = arg;
    }
    if (path == null) try err.print("xsht: `xsht {s}` requires SCRIPT\n", .{command});
    return path;
}

fn highlight(arena: std.mem.Allocator, io: std.Io, out: *std.Io.Writer, err: *std.Io.Writer, args: []const [:0]const u8) !u8 {
    const script = (try scriptOperand(err, "highlight", args)) orelse return 2;
    const source = std.Io.Dir.cwd().readFileAlloc(io, script, arena, .limited(zxsh.max_source_bytes)) catch |failure| {
        try writeReadFailure(err, "xsht", script, failure);
        return 2;
    };
    if (!std.unicode.utf8ValidateSlice(source)) {
        try err.print("xsht: failed to read '{s}': stream did not contain valid UTF-8\n", .{script});
        return 2;
    }
    try @import("xsht_highlight.zig").render(arena, out, source);
    return 0;
}

fn inspectSyntax(arena: std.mem.Allocator, io: std.Io, out: *std.Io.Writer, err: *std.Io.Writer, args: []const [:0]const u8) !u8 {
    const script = (try scriptOperand(err, "ast", args)) orelse return 2;
    const text = std.Io.Dir.cwd().readFileAlloc(io, script, arena, .limited(zxsh.max_source_bytes)) catch |failure| {
        try writeReadFailure(err, "xsht", script, failure);
        return 2;
    };
    const source = try zxsh.Source.init(arena, script, text);
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    const program = try zxsh.parser.parseFile(arena, source, source.files[0], 0, &diagnostics);
    if (diagnostics.has()) {
        try zxsh.diag.renderAll(err, source, diagnostics.ordered());
        return 2;
    }
    try @import("xsht_ast.zig").render(out, script, source, program);
    return 0;
}

fn searchScripts(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, out: *std.Io.Writer, err: *std.Io.Writer, args: []const [:0]const u8, refactor: bool) !u8 {
    const search = @import("xsht_grep.zig");
    const tool = if (refactor) "xsht refactor" else "xsht grep";
    var paths: std.ArrayList([]const u8) = .empty;
    var pattern_arg: ?[]const u8 = null;
    var replacement: ?[]const u8 = null;
    var dry_run = false;
    for (args) |arg| {
        if (refactor and std.mem.eql(u8, arg, "--dry-run")) {
            dry_run = true;
            continue;
        }
        if (std.mem.startsWith(u8, arg, "-")) {
            try err.print("xsht: unknown `{s}` option '{s}'\n", .{ tool, arg });
            return 2;
        }
        if (pattern_arg == null) pattern_arg = arg else if (refactor and replacement == null) replacement = arg else try paths.append(arena, arg);
    }
    const pattern_text = pattern_arg orelse {
        try err.print("xsht: `{s}` requires PATTERN\n", .{tool});
        return 2;
    };
    const pattern = try search.parse(arena, pattern_text);
    switch (pattern) {
        .expression, .loop => {},
        .invalid => |message| {
            try err.print("{s}: failed to parse pattern '{s}': {s}\n", .{ tool, pattern_text, message });
            return 2;
        },
        .unsupported => return refuse(io, env, err, try std.fmt.allocPrint(arena, "this `{s}` pattern is not supported by zxsh yet", .{tool})),
    }
    if (refactor) {
        const template = replacement orelse {
            try err.writeAll("xsht: `xsht refactor` requires REPLACEMENT\n");
            return 2;
        };
        const parsed = try search.parse(arena, template);
        if (parsed == .invalid) {
            try err.print("{s}: failed to parse pattern '{s}': {s}\n", .{ tool, template, parsed.invalid });
            return 2;
        }
        if (pattern != .expression or parsed != .expression) return refuse(io, env, err, "this `xsht refactor` replacement is not supported by zxsh yet");
    }
    var discovery = try Discovery.init(arena, io, err);
    const found = discovery.scripts(paths.items, .scripts) catch |failure| switch (failure) {
        error.DiscoveryFailed => return 2,
        else => return failure,
    };
    const files = try arena.dupe([]const u8, found);
    std.mem.sort([]const u8, files, {}, pathLessThan);
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var count: usize = 0;
    var status: u8 = 0;
    for (files) |path| {
        if ((try seen.getOrPut(arena, path)).found_existing) continue;
        const text = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(zxsh.max_source_bytes)) catch |failure| {
            try writeReadFailure(err, tool, path, failure);
            status = 2;
            continue;
        };
        if (!std.unicode.utf8ValidateSlice(text)) {
            try err.print("{s}: failed to read '{s}': stream did not contain valid UTF-8\n", .{ tool, path });
            status = 2;
            continue;
        }
        const source = try zxsh.Source.init(arena, path, text);
        if (replacement) |template| {
            const edits = try search.replacements(arena, pattern, template, source);
            for (edits) |edit| {
                const offset = edit.span.start;
                try out.print("{s}:{d}: {s}\n      -> {s}\n", .{ path, source.position(offset).line, source.lineText(source.lineIndex(offset)), edit.replacement });
            }
            count += edits.len;
            if (!dry_run and edits.len != 0) {
                const rewritten = (try handler_tools.applyEdits(arena, text, edits)) orelse unreachable;
                const installed = try handler_tools.install(arena, io, .cwd(), err, path, text, rewritten);
                if (installed.status != .ok) status = 4;
            }
            continue;
        }
        for (try search.matches(arena, pattern, source)) |offset| {
            const line = source.position(offset).line;
            try out.print("{s}:{d}:{s}\n", .{ path, line, source.lineText(source.lineIndex(offset)) });
            count += 1;
        }
    }
    if (refactor) {
        try out.print("{d} change{s}{s}\n", .{ count, if (count == 1) "" else "s", if (dry_run) " (dry run)" else "" });
    } else try out.print("{d} match{s}\n", .{ count, if (count == 1) "" else "es" });
    return @max(status, @as(u8, @intFromBool(count == 0)));
}

fn desugar(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, out: *std.Io.Writer, err: *std.Io.Writer, args: []const [:0]const u8) !u8 {
    if (args.len != 1) {
        try err.writeAll("xsht: `xsht desugar` requires SCRIPT\n");
        return 2;
    }
    const path = args[0];
    const text = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(zxsh.max_source_bytes)) catch |failure| {
        try writeReadFailure(err, "xsht", path, failure);
        return 2;
    };
    if (!std.unicode.utf8ValidateSlice(text)) {
        try err.print("xsht: failed to read '{s}': stream did not contain valid UTF-8\n", .{path});
        return 2;
    }
    const source = try zxsh.Source.init(arena, path, text);
    var diagnostics: zxsh.diag.List = .{ .arena = arena };
    _ = try zxsh.parser.parse(arena, source, &diagnostics);
    if (diagnostics.has()) {
        try zxsh.diag.renderAll(err, source, diagnostics.ordered());
        return 1;
    }
    var discovery = try Discovery.init(arena, io, err);
    const width = discovery.lineWidth(path) catch |failure| switch (failure) {
        error.DiscoveryFailed => return 2,
        else => return failure,
    };
    const formatted = (try @import("xsht_format.zig").formatDesugared(arena, source, width)) orelse
        return refuse(io, env, err, "desugaring this syntax is not supported by zxsh yet");
    try out.writeAll(formatted);
    return 0;
}

/// Whether `finding` does not keep the script of `source` from being formatted.
/// As in XSH, only the modules that it imports have to be documented.
fn formatIgnores(source: zxsh.Source, finding: zxsh.diag.Diagnostic) bool {
    if (std.mem.eql(u8, finding.code, "lint.dead-code")) return true;
    if (source.fileAt(finding.span.start).start != 0) return false;
    for ([_][]const u8{
        "check.missing-module-doc", "check.duplicate-module-doc", "check.missing-public-doc", "check.orphan-doc-comment",
    }) |ignored| {
        if (std.mem.eql(u8, finding.code, ignored)) return true;
    }
    return false;
}

/// Whether `text` could stand at `path` and be formatted again as it is.
fn checksClean(io: std.Io, env: *const std.process.Environ.Map, path: []const u8, text: []const u8) !bool {
    var state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer state.deinit();
    const source, const diagnostics = switch (try zxsh.prepareScript(state.allocator(), io, env, path, text, .check)) {
        .project_error => return false,
        .prepared => |prepared| switch (prepared) {
            .program => |program| .{ program.source, program.notes },
            .rejected => |rejected| .{ rejected.source, rejected.diagnostics },
        },
    };
    for (diagnostics) |diagnostic| if (!formatIgnores(source, diagnostic)) return false;
    return true;
}

const FormatEdit = struct { path: []const u8, original: []const u8, formatted: []const u8 };

fn formatFiles(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, out: *std.Io.Writer, err: *std.Io.Writer, args: []const [:0]const u8) !u8 {
    const cancellation = @import("edit_cancel.zig").Scope.begin();
    defer cancellation.end();
    var paths: std.ArrayList([]const u8) = .empty;
    var check_only = false;
    for (args) |arg| {
        if (std.mem.eql(u8, arg, "--check")) {
            check_only = true;
        } else if (std.mem.startsWith(u8, arg, "-")) {
            try err.print("xsht: unknown `xsht fmt` option '{s}'\n", .{arg});
            return 2;
        } else try paths.append(arena, arg);
    }
    var discovery = try Discovery.init(arena, io, err);
    const discovered = discovery.scripts(paths.items, .formatting) catch |failure| switch (failure) {
        error.DiscoveryFailed => return 2,
        else => return failure,
    };
    const files = try arena.dupe([]const u8, discovered);
    std.mem.sort([]const u8, files, {}, pathLessThan);
    var changes: std.ArrayList(FormatEdit) = .empty;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var printed: std.StringHashMapUnmanaged(void) = .empty;
    var status: u8 = 0;
    // What one file needs; `arena` keeps what outlives it.
    var state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer state.deinit();
    const file = state.allocator();
    for (files) |path| {
        _ = state.reset(.{ .retain_with_limit = 64 << 20 });
        const canonical = std.Io.Dir.cwd().realPathFileAlloc(io, path, arena) catch path;
        if ((try seen.getOrPut(arena, canonical)).found_existing) continue;
        const width = discovery.lineWidth(path) catch |failure| switch (failure) {
            error.DiscoveryFailed => {
                status = 2;
                continue;
            },
            else => return failure,
        };
        const original = std.Io.Dir.cwd().readFileAlloc(io, path, file, .limited(zxsh.max_source_bytes)) catch |failure| {
            try writeReadFailure(err, "xsht", path, failure);
            status = 2;
            continue;
        };
        var analysis: zxsh.Analysis = undefined;
        const preparation = try zxsh.prepareScriptAnalyzed(file, io, env, path, original, .check, &analysis);
        const prepared = switch (preparation) {
            .project_error => |message| {
                try err.print("xsht: {s}\n", .{message});
                status = 2;
                continue;
            },
            .prepared => |value| value,
        };
        const source, const diagnostics = switch (prepared) {
            .program => |program| .{ program.source, program.notes },
            .rejected => |rejected| .{ rejected.source, rejected.diagnostics },
        };
        if (prepared == .rejected and prepared.rejected.hasUnsupported()) notePreparationRefusal(io, env, "child xsht format preparation is not supported by zxsh yet");
        var blocked = false;
        for (diagnostics) |diagnostic| {
            if (formatIgnores(source, diagnostic)) continue;
            blocked = true;
            var rendered: std.Io.Writer.Allocating = .init(file);
            try zxsh.diag.render(&rendered.writer, source, diagnostic);
            if (printed.contains(rendered.written())) continue;
            try printed.put(arena, try arena.dupe(u8, rendered.written()), {});
            try err.writeAll(rendered.written());
        }
        if (blocked) {
            status = 2;
            continue;
        }
        // Notes that formatting ignores can refuse a script that has facts too.
        const facts: ?*const zxsh.Analysis = switch (prepared) {
            .program => &analysis,
            .rejected => |*rejected| if (rejected.analysis) |*kept| kept else null,
        };
        var removals: std.ArrayList(zxsh.diag.SourceEdit) = .empty;
        if (facts) |checked| for (checked.facts.redundant_parens.items) |finding| {
            if (finding.span.end <= original.len) try handler_tools.removeParens(file, &removals, original, finding.span);
        };
        const format_source = if (removals.items.len == 0) source else rewritten: {
            const stripped = (try handler_tools.applyEdits(file, original, removals.items)) orelse
                return refuse(io, env, err, "formatting overlapping redundant parentheses is not supported by zxsh yet");
            break :rewritten try zxsh.Source.init(file, path, stripped);
        };
        const refusal = if (files.len == 1) "formatting this syntax is not supported by zxsh yet" else
            try std.fmt.allocPrint(arena, "formatting this syntax is not supported by zxsh yet: {s}", .{path});
        const formatted = (try @import("xsht_format.zig").formatFrom(file, source, format_source, width)) orelse
            return refuse(io, env, err, refusal);
        // A file that fails its check, or that the next run would change, is not written.
        if (!std.mem.eql(u8, original, formatted) and !try checksClean(io, env, path, formatted))
            return refuse(io, env, err, refusal);
        if (!std.mem.eql(u8, original, formatted)) try changes.append(arena, .{ .path = path, .original = try arena.dupe(u8, original), .formatted = try arena.dupe(u8, formatted) });
    }
    if (check_only) {
        for (changes.items) |edit| try out.print("{s}: needs formatting\n", .{edit.path});
        return @max(status, @as(u8, @intFromBool(changes.items.len != 0)));
    }
    if (status != 0) return status;
    for (changes.items) |edit| {
        const installed = try handler_tools.install(arena, io, .cwd(), err, edit.path, edit.original, edit.formatted);
        status = @max(status, @intFromEnum(installed.status));
    }
    return status;
}

const LintOutcome = union(enum) {
    status: u8,
    run: struct { paths: []const []const u8, only: []const []const u8, deny_notes: bool },
};

fn lintOptions(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, out: *std.Io.Writer, err: *std.Io.Writer, args: []const [:0]const u8) !?LintOutcome {
    var list = false;
    var other_option = false;
    var fix = false;
    var deny_notes = false;
    var unknown_option = false;
    var format: ?[]const u8 = null;
    var rules: ?[]const xsht_reference.LintRule = null;
    var only: std.ArrayList([]const u8) = .empty;
    var paths: std.ArrayList([]const u8) = .empty;
    var options = true;
    var index: usize = 0;
    while (index < args.len) : (index += 1) {
        const arg = args[index];
        if (options and std.mem.eql(u8, arg, "--")) {
            options = false;
            continue;
        }
        if (options and std.mem.eql(u8, arg, "--deny-notes")) {
            deny_notes = true;
            other_option = true;
            continue;
        }
        if (options and std.mem.eql(u8, arg, "--list")) {
            list = true;
            continue;
        }
        const name = arg[0 .. std.mem.indexOfScalar(u8, arg, '=') orelse arg.len];
        const is_format = options and std.mem.eql(u8, name, "--format");
        const is_only = options and std.mem.eql(u8, name, "--only");
        if (!is_format and !is_only) {
            other_option = true;
            if (options and std.mem.eql(u8, arg, "--fix")) {
                fix = true;
            } else if (options and std.mem.startsWith(u8, arg, "-")) {
                unknown_option = true;
            } else try paths.append(arena, arg);
            continue;
        }
        const value = if (arg.len != name.len) arg[name.len + 1 ..] else next: {
            index += 1;
            if (index == args.len) {
                try err.print("xsht: `xsht lint {s}` requires {s}\n", .{ name, if (is_format) "FORMAT" else "RULE[,RULE...]" });
                return .{ .status = 2 };
            }
            break :next args[index];
        };
        if (is_format) {
            format = value;
            continue;
        }
        other_option = true;
        if (rules == null) rules = try xsht_reference.lintRules(arena);
        var names = std.mem.splitScalar(u8, value, ',');
        while (names.next()) |rule_name| {
            for (rules.?) |rule| {
                if (std.mem.eql(u8, rule.code, rule_name)) break;
            } else if (!std.mem.eql(u8, rule_name, xsht_fix.exact_repairs)) {
                var nearest: zxsh.NearestName = .{ .unknown = rule_name };
                for (rules.?) |rule| try nearest.consider(arena, rule.code);
                try err.print("xsht: unknown lint rule '{s}' for `xsht lint --only`", .{rule_name});
                if (nearest.name) |nearby| {
                    try err.print("; did you mean '{s}'?\n", .{nearby});
                } else try err.print("; '{s}' selects every repair with one meaning\n", .{xsht_fix.exact_repairs});
                return .{ .status = 2 };
            }
            try only.append(arena, rule_name);
        }
    }
    if (list) {
        if (other_option) {
            try err.writeAll("xsht: `xsht lint --list` accepts only --format\n");
            return .{ .status = 2 };
        }
        const status = try xsht_reference.lintList(out, err, rules orelse try xsht_reference.lintRules(arena), format orelse "text");
        return .{ .status = status };
    }
    if (format != null) {
        try err.writeAll("xsht: `xsht lint --format` requires --list\n");
        return .{ .status = 2 };
    }
    if (!unknown_option) {
        var discovery = try Discovery.init(arena, io, err);
        discovery.validateCwdLintConfig() catch |failure| switch (failure) {
            error.DiscoveryFailed => return .{ .status = 2 },
            else => return failure,
        };
    }
    if (!unknown_option and fix) return .{ .status = try lintFixFiles(arena, io, env, err, paths.items, only.items, deny_notes) };
    if (!unknown_option) {
        return .{ .run = .{ .paths = try arena.dupe([]const u8, paths.items), .only = try arena.dupe([]const u8, only.items), .deny_notes = deny_notes } };
    }
    return null;
}

/// `xsht lint --fix`: each script is judged with the others as they are on
/// disk, and the fixed texts are written at the end.
fn lintFixFiles(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, paths: []const []const u8, only: []const []const u8, deny_notes: bool) !u8 {
    const cancellation = @import("edit_cancel.zig").Scope.begin();
    defer cancellation.end();
    var discovery = try Discovery.init(arena, io, err);
    const discovered = discovery.scripts(paths, .scripts) catch |failure| switch (failure) {
        error.DiscoveryFailed => return 2,
        else => return failure,
    };
    const files = try arena.dupe([]const u8, discovered);
    std.mem.sort([]const u8, files, {}, pathLessThan);
    if (try repairRejectedFiles(arena, io, err, files, only)) |status| return status;
    var named: std.StringHashMapUnmanaged(void) = .empty;
    for (files) |path| try named.put(arena, std.Io.Dir.cwd().realPathFileAlloc(io, path, arena) catch path, {});
    // Each script of the command goes before the modules that it brings.
    const scripts = try arena.dupe([]const u8, try discovery.withImports(env, files));
    var roots: std.StringHashMapUnmanaged(void) = .empty;
    for (try discovery.lintRoots(env, paths, scripts)) |root| try roots.put(arena, root, {});
    var segment: usize = 0;
    for (scripts, 0..) |path, i| {
        if (!roots.contains(path)) continue;
        std.mem.reverse([]const u8, scripts[segment .. i + 1]);
        segment = i + 1;
    }
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var shown: xsht_fix.Report = .{ .arena = arena };
    var writes: std.ArrayList(handler_tools.Write) = .empty;
    var status: handler_tools.Exit = .ok;
    const started = std.Io.Clock.Timestamp.now(io, .awake);
    var script_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer script_state.deinit();
    for (scripts) |path| {
        const canonical = std.Io.Dir.cwd().realPathFileAlloc(io, path, arena) catch path;
        if ((try seen.getOrPut(arena, canonical)).found_existing) continue;
        _ = script_state.reset(.retain_capacity);
        switch (try handler_tools.fixScript(arena, script_state.allocator(), io, env, err, path, .{ .only = only, .imported = !roots.contains(path) }, &shown, &writes)) {
            .status => |result| status = @enumFromInt(@max(@intFromEnum(status), @intFromEnum(result))),
            .unsupported => |reason| return refuse(io, env, err, reason),
        }
    }
    status = (try handler_tools.writeAll(arena, io, err, writes.items, status)).status;
    if (deny_notes and shown.notes != 0 and status == .ok) status = .findings;
    if (shown.notes != 0) {
        try err.print("xsht lint: {d} finding{s}, {d} note{s}\n", .{ shown.findings, if (shown.findings == 1) "" else "s", shown.notes, if (shown.notes == 1) "" else "s" });
    }
    const elapsed = inSeconds(elapsedNanos(io, started));
    try err.print("xsht lint: {d} {s} in {d:.2}s (thread time by stage: discover 0.00s, load 0.00s, check 0.00s, lint 0.00s, fix {d:.2}s)\n", .{ named.count(), if (named.count() == 1) "file" else "files", elapsed, elapsed });
    return @intFromEnum(status);
}

/// Repairs the rejected spellings on disk before the scripts are loaded. A script with
/// other errors keeps its repairs, and the run then reports the rest. One under an
/// invalid config stays as it is, and the run reports that.
fn repairRejectedFiles(arena: std.mem.Allocator, io: std.Io, err: *std.Io.Writer, files: []const []const u8, only: []const []const u8) !?u8 {
    var state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer state.deinit();
    for (files) |path| {
        _ = state.reset(.retain_capacity);
        const work = state.allocator();
        var silent: std.Io.Writer.Discarding = .init(&.{});
        var discovery = try Discovery.init(work, io, &silent.writer);
        // Validate config before writing, but check applet contracts after repair.
        _ = discovery.keyedRules(path, only) catch |failure| switch (failure) {
            error.DiscoveryFailed => continue,
            else => return failure,
        };
        const text = std.Io.Dir.cwd().readFileAlloc(io, path, work, .limited(zxsh.max_source_bytes)) catch continue;
        const repaired = (try xsht_fix.repairSpelling(work, path, text, only)) orelse continue;
        const result = try handler_tools.install(arena, io, .cwd(), err, path, text, repaired);
        if (result.status != .ok) return @intFromEnum(result.status);
    }
    return null;
}

fn readExactIds(arena: std.mem.Allocator, io: std.Io, path: []const u8) ![]const u8 {
    // Opening a FIFO must not wait for a writer before we check its type.
    const fd = std.c.open(try arena.dupeSentinel(u8, path, 0), .{ .ACCMODE = .RDONLY, .NONBLOCK = true, .CLOEXEC = true });
    if (fd < 0) return error.OpenFailed;
    const file: std.Io.File = .{ .handle = fd, .flags = .{ .nonblocking = true } };
    defer file.close(io);
    const stat = try file.stat(io);
    if (stat.kind != .file) return error.NotRegular;
    const limit = 16 * 1024 * 1024;
    if (stat.size > limit) return error.StreamTooLong;
    var buffer: [4096]u8 = undefined;
    var reader = file.reader(io, &buffer);
    const bytes = try reader.interface.allocRemaining(arena, .limited(limit));
    if (!std.unicode.utf8ValidateSlice(bytes)) return error.InvalidUtf8;
    return bytes;
}

fn loadExactIds(arena: std.mem.Allocator, io: std.Io, err: *std.Io.Writer, file: ?[]const u8, ids: *std.ArrayList([]const u8), conflict: bool) !?u8 {
    const path = file orelse return null;
    if (conflict or ids.items.len != 0) {
        try err.writeAll("xsht: `--exact-ids-file` cannot combine with FILTER, `--exact`, or `--exact-id`\n");
        return 2;
    }
    const bytes = readExactIds(arena, io, path) catch |cause| {
        switch (cause) {
            error.OutOfMemory => return error.OutOfMemory,
            error.NotRegular => try err.print("xsht: exact IDs file {s} must be a regular file\n", .{path}),
            error.StreamTooLong => try err.print("xsht: exact IDs file {s} exceeds 16 MiB\n", .{path}),
            else => try err.print("xsht: cannot read exact IDs file {s}: {s}\n", .{ path, @errorName(cause) }),
        }
        return 2;
    };
    const value = std.json.parseFromSliceLeaky(std.json.Value, arena, bytes, .{}) catch |cause| {
        if (cause == error.OutOfMemory) return error.OutOfMemory;
        try err.print("xsht: invalid exact IDs JSON in {s}: {s}\n", .{ path, @errorName(cause) });
        return 2;
    };
    if (value == .array and value.array.items.len != 0) {
        for (value.array.items) |id| {
            if (id != .string) break;
            try ids.append(arena, id.string);
        } else return null;
    }
    try err.writeAll("xsht: exact IDs file must contain a nonempty JSON array of strings\n");
    return 2;
}

const KeyOrder = struct {
    keys: []const []const u8,
    pub fn lessThan(order: @This(), lhs: usize, rhs: usize) bool {
        return std.mem.lessThan(u8, order.keys[lhs], order.keys[rhs]);
    }
};

/// Checks the IDs as `xsht test --exact-id` does before anything runs, then
/// lists the files they name. A status is returned for an input error.
fn selectExact(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, project: *Discovery, ids: []const []const u8, files: *std.ArrayList([]const u8)) !?u8 {
    var requested: std.StringHashMapUnmanaged(void) = .empty;
    for (ids) |id| {
        if (id.len == 0) {
            try err.writeAll("xsht: exact test ID must not be empty\n");
            return 2;
        }
        if ((try requested.getOrPut(arena, id)).found_existing) {
            try err.print("xsht: duplicate exact test ID: {s}\n", .{id});
            return 2;
        }
    }
    var paths: std.StringArrayHashMapUnmanaged(void) = .empty;
    if (test_identity.requiresInventory(ids)) {
        const discovered = project.testFiles() catch |failure| switch (failure) {
            error.DiscoveryFailed => return 2,
            else => return failure,
        };
        for (discovered) |path| {
            const shown = try test_identity.display(arena, path);
            for (ids) |id| {
                if (test_identity.inFile(id, shown)) break;
            } else continue;
            try paths.put(arena, path, {});
        }
    } else {
        for (ids) |id| {
            const path = if (test_select.split(id)) |parts| parts.file else id;
            try paths.put(arena, path, {});
        }
    }
    paths.sort(KeyOrder{ .keys = paths.keys() });
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var duplicate: ?[]const u8 = null;
    for (paths.keys()) |path| {
        // Keep the raw path for filesystem access and preparation. The ID
        // remains the lossy displayed path even if two files display alike.
        const text = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(zxsh.max_source_bytes)) catch |cause| switch (cause) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        if (!std.unicode.utf8ValidateSlice(text)) continue;
        for (try test_select.declaredTests(arena, path, text)) |declaration| {
            if (declaration.kind != .@"test") continue;
            const id = try test_identity.identifier(arena, path, declaration.name);
            if (requested.contains(id)) try test_identity.recordDiscovered(arena, &seen, &duplicate, id);
        }
        const display = if (std.mem.indexOfScalar(u8, path, '/') == null) try std.fmt.allocPrint(arena, "./{s}", .{path}) else path;
        const preparation = zxsh.prepareScript(arena, io, env, display, text, .tests) catch |e| switch (e) {
            error.VerificationFailed => continue,
            else => |other| return other,
        };
        const rejected = switch (preparation) {
            .prepared => |prepared| switch (prepared) {
                .rejected => |r| r,
                .program => continue,
            },
            .project_error => continue,
        };
        if (rejected.hasUnsupported()) continue;
        try err.print("xsht: invalid selected native test module {s}:\n", .{try test_identity.display(arena, path)});
        try zxsh.diag.renderAll(err, rejected.source, rejected.diagnostics);
        try err.writeByte('\n');
        return 2;
    }
    // Selected invalid files outrank missing IDs, and missing IDs outrank
    // duplicate discovered IDs. Listing and execution use the same check.
    for (ids) |id| {
        if (seen.contains(id)) continue;
        try err.print("xsht: missing exact test ID: {s}\n", .{id});
        return 2;
    }
    if (duplicate) |id| {
        try err.print("xsht: duplicate discovered test ID: {s}\n", .{id});
        return 2;
    }
    try files.appendSlice(arena, paths.keys());
    return null;
}

/// Prepares each file and reports its diagnostics. Exit 1 for lint warnings,
/// 2 for preparation errors or refusals, and 0 otherwise.
const CheckTool = enum { check, lint, lint_dead_code };
const AnnotationSelection = union(enum) { configured, policy: xsht_annotate.Policy };

const CheckStage = enum { discover, load, check, lower, lint };

const SummaryEntry = struct { count: usize, first: []const u8 };

/// What the findings make of the exit status: 1 for one that blocks.
fn findingsStatus(findings: []const zxsh.diag.Diagnostic, only: []const []const u8) u8 {
    var status: u8 = 0;
    for (findings) |finding| {
        if (xsht_lint.blocksLint(finding) and (only.len == 0 or namesRule(only, finding.code))) status = 1;
    }
    return status;
}

/// `linted` holds the files that the command has linted, in `kept`, with
/// whether that was as a module.
fn lintBundle(arena: std.mem.Allocator, kept: std.mem.Allocator, discovery: *Discovery, env: *const std.process.Environ.Map, source: zxsh.Source, analysis: *const zxsh.Analysis, notes: []const zxsh.diag.Diagnostic, only: []const []const u8, linted: *std.StringHashMapUnmanaged(bool)) ![]zxsh.diag.Diagnostic {
    const bundle = try xsht_lint.Findings.Bundle.init(arena, source, analysis);
    const explicit_pure = for (only) |rule| {
        if (std.mem.eql(u8, rule, "lint.prefer-inferred-pure-return")) break true;
    } else false;
    var collected: std.ArrayList(zxsh.diag.Diagnostic) = .empty;
    for (analysis.loaded.?.files, 0..) |file, index| {
        // The script itself is linted as one, whoever imports it too.
        if (file.embedded != null or (index != 0 and linted.get(file.absolute) orelse false)) continue;
        if (index != 0 or !linted.contains(file.absolute)) try linted.put(kept, try kept.dupe(u8, file.absolute), index != 0);
        const path = file.import_path;
        const infer_returns = (try discovery.inferPureReturns(path)) or (explicit_pure and !try discovery.annotateIncludesReturns(path));
        var keyed = try discovery.checkedKeyedRules(env, path, only);
        keyed.imported = index != 0;
        keyed.module = index != 0;
        const inside = try analysis.loaded.?.closure(arena, index);
        keyed.check_noted = for (notes) |note| {
            if (!std.mem.startsWith(u8, note.code, "check.")) continue;
            const at = for (source.files, 0..) |held, number| {
                if (note.span.start >= held.start and note.span.start < held.end) break number;
            } else 0;
            if (inside[at]) break true;
        } else false;
        try collected.appendSlice(arena, try bundle.collectFile(index, infer_returns, keyed, false));
    }
    try collected.appendSlice(arena, try xsht_lint.Findings.collectReachability(arena, source, analysis));
    for (notes) |note| if (std.mem.eql(u8, note.code, "lint.dead-code")) try collected.append(arena, note);
    return discovery.filterLintFindings(source, collected.items);
}

/// A finding of `xsht lint` with what puts it in its place.
const Placed = struct {
    source: zxsh.Source,
    finding: zxsh.diag.Diagnostic,
    /// The script first, then its modules by path.
    file: []const u8 = "",
    /// What the linter found, unused exports, what the check found.
    part: enum { linter, exports, check } = .linter,

    fn before(_: void, a: Placed, b: Placed) bool {
        return switch (std.mem.order(u8, a.file, b.file)) {
            .lt => true,
            .gt => false,
            .eq => @intFromEnum(a.part) < @intFromEnum(b.part),
        };
    }

    /// Every procedure that nothing calls goes with the script.
    fn fileOf(arena: std.mem.Allocator, cwd: []const u8, source: zxsh.Source, finding: zxsh.diag.Diagnostic) ![]const u8 {
        if (std.mem.eql(u8, finding.code, "lint.unused-callable")) return "";
        for (source.files[1..]) |file| {
            if (finding.span.start >= file.start and finding.span.start < file.end) return std.fs.path.resolve(arena, &.{ cwd, file.path });
        }
        return "";
    }
};

fn check(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, out: *std.Io.Writer, err: *std.Io.Writer, args: []const []const u8, tool: CheckTool, only: []const []const u8, deny_notes: bool, paths_preset: bool) !u8 {
    const started = std.Io.Clock.Timestamp.now(io, .awake);
    const command = if (tool == .check) "check" else "lint";
    var summary = false;
    const Format = enum { text, json };
    var format: ?Format = null;
    var annotate: ?AnnotationSelection = null;
    var compare_with: ?[]const u8 = null;
    var candidate_root: ?[]const u8 = null;
    var paths: std.ArrayList([]const u8) = .empty;
    var index: usize = 0;
    while (index < args.len) : (index += 1) {
        const arg = args[index];
        if (paths_preset) {
            try paths.append(arena, arg);
            continue;
        }
        if (tool != .check or !std.mem.startsWith(u8, arg, "-")) {
            try paths.append(arena, arg);
            continue;
        }
        if (std.mem.eql(u8, arg, "--summary")) {
            summary = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--strict")) {
            try err.writeAll("xsht: `xsht check --strict` was removed; dynamic boundaries are checked by default; remove `--strict`\n");
            return 2;
        }
        if (std.mem.startsWith(u8, arg, "--annotate=")) {
            const selection = arg["--annotate=".len..];
            if (std.mem.eql(u8, selection, "locals")) {
                annotate = .{ .policy = .{ .params = true, .returns = true, .exports = true, .locals = true } };
                continue;
            }
            switch (xsht_annotate.Policy.parse(selection, ',')) {
                .valid => |policy| annotate = .{ .policy = policy },
                .unknown => |name| {
                    try err.print("xsht: invalid `xsht check --annotate`: unknown annotation class '{s}' (expected {s})\n", .{ name, xsht_annotate.expected_classes });
                    return 2;
                },
            }
            continue;
        }
        if (std.mem.eql(u8, arg, "--annotate")) {
            annotate = .configured;
            continue;
        }
        const key = arg[0 .. std.mem.indexOfScalar(u8, arg, '=') orelse arg.len];
        if (std.mem.eql(u8, key, "--format")) {
            if (format != null) {
                try err.writeAll("xsht: `xsht check --format` may be given once\n");
                return 2;
            }
            const value = if (arg.len != key.len) arg[key.len + 1 ..] else next: {
                index += 1;
                if (index == args.len) {
                    try err.writeAll("xsht: `xsht check --format` requires FORMAT\n");
                    return 2;
                }
                break :next args[index];
            };
            format = std.meta.stringToEnum(Format, value) orelse {
                try err.print("xsht: `xsht check --format` must be text or json, not `{s}`\n", .{value});
                return 2;
            };
            continue;
        }
        const original = std.mem.eql(u8, key, "--compare-with");
        if (original or std.mem.eql(u8, key, "--candidate-root")) {
            const value = if (arg.len != key.len) arg[key.len + 1 ..] else next: {
                index += 1;
                if (index == args.len) {
                    try err.print("xsht: `xsht check {s}` requires {s}\n", .{ key, if (original) "ORIGINAL_ROOT" else "CANDIDATE_ROOT" });
                    return 2;
                }
                break :next args[index];
            };
            if (original) compare_with = value else candidate_root = value;
            continue;
        }
        try err.print("xsht: unknown `xsht check` option '{s}'\n", .{arg});
        return 2;
    }
    if ((compare_with == null) != (candidate_root == null)) {
        try err.writeAll("xsht: `--compare-with` and `--candidate-root` must be supplied together\n");
        return 2;
    }
    if (compare_with != null) {
        if (annotate != null or format != null or summary) {
            try err.writeAll("xsht: `--compare-with` cannot be combined with `--annotate`, `--format` or `--summary`\n");
            return 2;
        }
        if (paths.items.len == 0) {
            try err.writeAll("xsht: `--compare-with` requires candidate entry paths\n");
            return 2;
        }
        return compareQualification(arena, io, env, out, err, compare_with.?, candidate_root.?, paths.items);
    }
    var discovery = try Discovery.init(arena, io, err);
    const unsorted = discovery.scripts(paths.items, .scripts) catch |failure| switch (failure) {
        error.DiscoveryFailed => return 2,
        else => return failure,
    };
    const discovered = try arena.dupe([]const u8, unsorted);
    std.sort.pdq([]const u8, discovered, {}, pathLessThan);
    var canonical_paths: std.StringHashMapUnmanaged(void) = .empty;
    var files: std.ArrayList([]const u8) = .empty;
    for (discovered) |path| {
        const canonical = std.Io.Dir.cwd().realPathFileAlloc(io, path, arena) catch path;
        if ((try canonical_paths.getOrPut(arena, canonical)).found_existing) continue;
        try files.append(arena, path);
    }
    var stage_nanos: std.enums.EnumArray(CheckStage, u64) = .initFill(0);
    var lint_notes: usize = 0;
    var lint_findings: usize = 0;
    const entry_files = if (tool == .lint)
        try discovery.errorFamilyFiles(env, try discovery.lintRoots(env, paths.items, files.items), only)
    else
        files.items;
    stage_nanos.set(.discover, elapsedNanos(io, started));
    var reached: CheckStage = .discover;
    var status: u8 = 0;
    var refused = false;
    var annotation_edits: std.ArrayList(FormatEdit) = .empty;
    var printed: std.StringHashMapUnmanaged(void) = .empty;
    var linted: std.StringHashMapUnmanaged(bool) = .empty;
    var summaries: std.StringArrayHashMapUnmanaged(SummaryEntry) = .empty;
    const purpose: zxsh.Purpose = switch (tool) {
        .lint_dead_code => .lint_dead_code,
        .lint => .lint,
        .check => .check,
    };
    const exports_only = namesRule(only, "lint.unused-export");
    const unused_exports: []const xsht_exports.Finding = if (tool == .lint and files.items.len != 0 and (only.len == 0 or exports_only))
        try xsht_exports.collectUnusedExports(arena, env, &discovery, files.items, exports_only)
    else
        &.{};
    // Everything about one script goes with it. An edit is kept for the end.
    var script_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer script_state.deinit();
    for (entry_files) |path| {
        _ = script_state.reset(.retain_capacity);
        const work = if (annotate != null) arena else script_state.allocator();
        const load_started = std.Io.Clock.Timestamp.now(io, .awake);
        const read = std.Io.Dir.cwd().readFileAlloc(io, path, work, .limited(zxsh.max_source_bytes));
        stage_nanos.getPtr(.load).* += elapsedNanos(io, load_started);
        reached = @enumFromInt(@max(@intFromEnum(reached), @intFromEnum(CheckStage.load)));
        const text = read catch |failure| {
            try writeReadFailure(err, "xsh", path, failure);
            status = 2;
            continue;
        };
        const check_started = std.Io.Clock.Timestamp.now(io, .awake);
        var analysis: zxsh.Analysis = undefined;
        const preparation = zxsh.prepareScriptAnalyzed(work, io, env, path, text, purpose, if (annotate != null or tool == .lint) &analysis else null) catch |e| switch (e) {
            error.VerificationFailed => {
                try err.print("zxsht: internal error: {s} failed verification\n", .{path});
                status = 2;
                continue;
            },
            else => |other| return other,
        };
        stage_nanos.getPtr(.check).* += elapsedNanos(io, check_started);
        const prepared = switch (preparation) {
            .project_error => |message| {
                try err.print("xsht: {s}\n", .{message});
                status = 2;
                continue;
            },
            .prepared => |prepared| prepared,
        };
        if (tool == .check) {
            // Project loading already produced the ordinary config failure
            // if there was one. Explicit-file checks additionally validate
            // the command-signature grammar without resolving applets.
            discovery.validateCommandSignatureConfig(path) catch |failure| switch (failure) {
                error.DiscoveryFailed => return 2,
                else => return failure,
            };
        } else {
            const source = switch (prepared) {
                .program => |p| p.source,
                .rejected => |r| r.source,
            };
            discovery.validateLintConfigs(source) catch |failure| switch (failure) {
                error.DiscoveryFailed => {
                    status = @max(status, 2);
                    continue;
                },
                else => return failure,
            };
        }
        const stage: CheckStage, const source: zxsh.Source, const shown: []const zxsh.diag.Diagnostic = switch (prepared) {
            .rejected => |r| blk: {
                if (tool == .lint) {
                    if (!hasLintCheckErrors(r.diagnostics)) {
                        var lint_diagnostics_list: std.ArrayList(zxsh.diag.Diagnostic) = .empty;
                        for (r.diagnostics) |finding| {
                            if (xsht_fix.lintCode(finding.code)) |mapped| {
                                var mapped_finding = finding;
                                mapped_finding.code = mapped;
                                mapped_finding.severity = .warn;
                                mapped_finding.primary_marker = '^';
                                try lint_diagnostics_list.append(work, mapped_finding);
                            } else if (!lintHidesCheckDiagnostic(finding.code)) {
                                try lint_diagnostics_list.append(work, finding);
                            }
                        }
                        const lint_diagnostics = lint_diagnostics_list.items;
                        for (lint_diagnostics) |finding| {
                            if (finding.severity == .note) continue;
                            if (finding.severity != .err and only.len != 0 and (for (only) |rule| {
                                if (std.mem.eql(u8, rule, finding.code)) break true;
                            } else false) == false) continue;
                            status = @max(status, 1);
                            break;
                        }
                        if (r.analysis) |*rejected_analysis| {
                            const lint_started = std.Io.Clock.Timestamp.now(io, .awake);
                            const findings = lintBundle(work, arena, &discovery, env, r.source, rejected_analysis, r.diagnostics, only, &linted) catch |failure| switch (failure) {
                                error.DiscoveryFailed => {
                                    status = 2;
                                    break :blk .{ .lint, r.source, lint_diagnostics };
                                },
                                else => return failure,
                            };
                            stage_nanos.getPtr(.lint).* += elapsedNanos(io, lint_started);
                            status = @max(status, findingsStatus(findings, only));
                            const shown = try std.mem.concat(work, zxsh.diag.Diagnostic, &.{ lint_diagnostics, findings });
                            break :blk .{ .lint, r.source, shown };
                        }
                        break :blk .{ .lint, r.source, lint_diagnostics };
                    }
                }
                status = 2;
                if (r.hasUnsupported()) refused = true;
                if (tool == .lint and handler_tools.migrationOnly(r.diagnostics)) {
                    try handler_tools.renderMigrationWarnings(err, r.source, r.diagnostics);
                    status = 1;
                    break :blk .{ .lint, r.source, &.{} };
                }
                const reached_lowering = for (r.diagnostics) |finding| {
                    if (std.mem.eql(u8, finding.code, "compact.indexed-build")) break true;
                } else false;
                break :blk .{ if (parseOnly(r.diagnostics)) .load else if (reached_lowering) .lower else .check, r.source, r.diagnostics };
            },
            .program => |p| blk: {
                var visible_notes: std.ArrayList(zxsh.diag.Diagnostic) = .empty;
                for (p.notes) |note| {
                    if (tool == .check and std.mem.eql(u8, note.code, "lint.dead-code")) continue;
                    try visible_notes.append(work, note);
                }
                if (annotate) |selection| {
                    const changed = annotationEdit(work, &discovery, io, env, err, path, p.source, &analysis, selection) catch |failure| switch (failure) {
                        error.DiscoveryFailed => {
                            status = 2;
                            break :blk .{ .lower, p.source, visible_notes.items };
                        },
                        else => return failure,
                    };
                    const rewritten = changed orelse return refuse(io, env, err, "annotations for this script are not supported by zxsh yet");
                    if (!std.mem.eql(u8, text, rewritten)) try annotation_edits.append(arena, .{ .path = path, .original = text, .formatted = rewritten });
                }
                for (visible_notes.items) |note| {
                    if (note.severity != .warn) continue;
                    if (tool == .lint and only.len != 0 and (for (only) |rule| {
                        if (std.mem.eql(u8, rule, note.code)) break true;
                    } else false) == false) continue;
                    status = @max(status, 1);
                    break;
                }
                if (tool == .lint) {
                    const lint_started = std.Io.Clock.Timestamp.now(io, .awake);
                    const findings = lintBundle(work, arena, &discovery, env, p.source, &analysis, p.notes, only, &linted) catch |failure| switch (failure) {
                        error.DiscoveryFailed => {
                            status = 2;
                            break :blk .{ .lint, p.source, &.{} };
                        },
                        else => return failure,
                    };
                    stage_nanos.getPtr(.lint).* += elapsedNanos(io, lint_started);
                    status = @max(status, findingsStatus(findings, only));
                    break :blk .{ .lint, p.source, findings };
                }
                break :blk .{ if (tool == .check) .lower else .lint, p.source, visible_notes.items };
            },
        };
        reached = @enumFromInt(@max(@intFromEnum(reached), @intFromEnum(stage)));
        var first_in_file = true;
        var first_reveal = true;
        var previous_identical_arms = false;
        var placed: std.ArrayList(Placed) = .empty;
        for (shown) |d| try placed.append(work, .{ .source = source, .finding = d });
        if (tool == .lint) {
            for (placed.items) |*item| {
                item.file = try Placed.fileOf(work, discovery.cwd, source, item.finding);
                if (std.mem.startsWith(u8, item.finding.code, "check.") or std.mem.eql(u8, item.finding.code, "lint.dead-code")) item.part = .check;
            }
            for (unused_exports) |found| {
                // A script that the check refuses is not linted.
                if (!linted.contains(found.module)) continue;
                for (source.files, 0..) |file, number| {
                    if (!std.mem.eql(u8, file.path, found.source.path)) continue;
                    try placed.append(work, .{ .source = found.source, .finding = found.diagnostic, .file = if (number == 0) "" else try std.fs.path.resolve(work, &.{ discovery.cwd, file.path }), .part = .exports });
                    if (found.diagnostic.severity != .note) status = @max(status, 1);
                    break;
                }
            }
            std.mem.sort(Placed, placed.items, {}, Placed.before);
        }
        for (placed.items) |item| {
            const d = item.finding;
            if (tool == .lint and only.len != 0 and (d.severity != .err or std.mem.startsWith(u8, d.code, "lint."))) {
                const selected = for (only) |rule| {
                    if (std.mem.eql(u8, rule, d.code)) break true;
                } else false;
                if (!selected) continue;
            }
            if (tool == .lint) {
                if (d.severity == .note) lint_notes += 1 else lint_findings += 1;
            }
            const reveal_note = tool == .check and std.mem.eql(u8, d.code, "check.reveal-type") and d.severity == .note;
            if (reveal_note and annotate != null and prepared == .rejected) continue;
            var rendered: std.Io.Writer.Allocating = .init(work);
            try zxsh.diag.render(&rendered.writer, item.source, d);
            if (printed.contains(rendered.written())) continue;
            try printed.put(arena, try arena.dupe(u8, rendered.written()), {});
            if (reveal_note) {
                // The reference's type observations are stderr text even in
                // JSON mode, not machine diagnostic rows or summary counts.
                if (!first_reveal) try err.writeByte('\n');
                first_reveal = false;
                try err.writeAll(rendered.written());
                continue;
            }
            if (format == .json) {
                try zxsh.diag.renderJson(out, item.source, d);
            } else {
                const identical_arms = tool == .lint and std.mem.eql(u8, d.code, "lint.identical-match-arms");
                if ((!first_in_file and tool == .check) or (previous_identical_arms and identical_arms)) try err.writeByte('\n');
                previous_identical_arms = identical_arms;
                first_in_file = false;
                try err.writeAll(rendered.written());
            }
            const entry = try summaries.getOrPut(arena, d.code);
            if (entry.found_existing) {
                entry.value_ptr.count += 1;
            } else {
                const pos = item.source.position(d.span.start);
                entry.value_ptr.* = .{ .count = 1, .first = try std.fmt.allocPrint(arena, "{s}:{d}:{d} {s}", .{ item.source.pathAt(d.span.start), pos.line, pos.column, d.message }) };
            }
        }
    }
    for (annotation_edits.items) |edit| {
        const installed = try handler_tools.install(arena, io, .cwd(), err, edit.path, edit.original, edit.formatted);
        status = @max(status, @intFromEnum(installed.status));
    }
    if (refused) notePreparationRefusal(io, env, "child xsht preparation is not supported by zxsh yet");
    if (summary) {
        try err.writeAll("xsht check summary:\n");
        if (summaries.count() == 0) try err.writeAll("  no diagnostics\n");
        const codes = try arena.dupe([]const u8, summaries.keys());
        std.sort.pdq([]const u8, codes, {}, struct {
            fn lessThan(_: void, a: []const u8, b: []const u8) bool {
                return std.mem.lessThan(u8, a, b);
            }
        }.lessThan);
        for (codes) |code| {
            const entry = summaries.get(code).?;
            try err.print("  {s}: {d} (first: {s})\n", .{ code, entry.count, entry.first });
        }
    }
    if (files.items.len == 0) return status;
    if (tool == .lint and deny_notes and lint_notes != 0) status = @max(status, 1);
    if (tool == .lint and lint_notes != 0) {
        try err.print("xsht lint: {d} finding{s}, {d} note{s}\n", .{ lint_findings, if (lint_findings == 1) "" else "s", lint_notes, if (lint_notes == 1) "" else "s" });
    }
    try err.print("xsht {s}: {d} {s} in {d:.2}s (thread time by stage: ", .{ command, files.items.len, if (files.items.len == 1) "file" else "files", inSeconds(elapsedNanos(io, started)) });
    for (0..@intFromEnum(reached) + 1) |stage_index| {
        const stage: CheckStage = @enumFromInt(stage_index);
        if (stage == .lower and tool != .check) continue;
        if (stage_index != 0) try err.writeAll(", ");
        try err.print("{s} {d:.2}s", .{ @tagName(stage), inSeconds(stage_nanos.get(stage)) });
    }
    try err.writeAll(")\n");
    return status;
}

fn annotationEdit(arena: std.mem.Allocator, discovery: *Discovery, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, path: []const u8, source: zxsh.Source, analysis: *const zxsh.Analysis, selection: AnnotationSelection) !?[]const u8 {
    const policy = switch (selection) {
        .policy => |policy| policy,
        .configured => if (try discovery.annotationClasses(path)) |classes|
            switch (xsht_annotate.Policy.parse(classes, '\n')) {
                .valid => |policy| policy,
                .unknown => |name| {
                    try err.print("xsht: invalid xsht-config.ini check.annotate: unknown annotation class '{s}' (expected {s})\n", .{ name, xsht_annotate.expected_classes });
                    return error.DiscoveryFailed;
                },
            }
        else
            xsht_annotate.Policy.defaults,
    };
    const rewritten = (try xsht_annotate.rewrite(arena, source, analysis, policy)) orelse return null;
    if (std.mem.eql(u8, source.text[0..source.files[0].end], rewritten)) return rewritten;
    const checked = try zxsh.prepareScript(arena, io, env, path, rewritten, .check);
    if (checked != .prepared or checked.prepared != .program) return null;
    return rewritten;
}

fn namesRule(only: []const []const u8, code: []const u8) bool {
    return for (only) |rule| {
        if (std.mem.eql(u8, rule, code)) break true;
    } else false;
}

fn lintHidesCheckDiagnostic(code: []const u8) bool {
    return std.mem.eql(u8, code, "check.removed-membership");
}

fn hasLintCheckErrors(diagnostics: []const zxsh.diag.Diagnostic) bool {
    for (diagnostics) |finding| {
        if (finding.severity == .err and xsht_fix.lintCode(finding.code) == null and !lintHidesCheckDiagnostic(finding.code)) return true;
    }
    return false;
}

fn parseOnly(diagnostics: []const zxsh.diag.Diagnostic) bool {
    for (diagnostics) |d| {
        if (!std.mem.startsWith(u8, d.code, "parse.") and !std.mem.startsWith(u8, d.code, "source.")) return false;
    }
    return true;
}

fn pathLessThan(_: void, a: []const u8, b: []const u8) bool {
    var left = std.mem.tokenizeScalar(u8, a, '/');
    var right = std.mem.tokenizeScalar(u8, b, '/');
    while (true) {
        const l = left.next() orelse return right.peek() != null;
        const r = right.next() orelse return false;
        switch (std.mem.order(u8, l, r)) {
            .lt => return true,
            .gt => return false,
            .eq => {},
        }
    }
}

fn elapsedNanos(io: std.Io, since: std.Io.Clock.Timestamp) u64 {
    return @intCast(@max(0, std.Io.Clock.Timestamp.untilNow(since, io).raw.nanoseconds));
}

fn inSeconds(nanos: u64) f64 {
    return @as(f64, @floatFromInt(nanos)) / std.time.ns_per_s;
}

fn writeReadFailure(err: *std.Io.Writer, command: []const u8, path: []const u8, failure: anyerror) !void {
    const os_error: ?struct { number: std.posix.E, message: []const u8 } = switch (failure) {
        error.FileNotFound => .{ .number = .NOENT, .message = "No such file or directory" },
        error.AccessDenied => .{ .number = .ACCES, .message = "Permission denied" },
        error.IsDir => .{ .number = .ISDIR, .message = "Is a directory" },
        error.NotDir => .{ .number = .NOTDIR, .message = "Not a directory" },
        error.OutOfMemory => return error.OutOfMemory,
        else => null,
    };
    if (os_error) |detail| {
        try err.print("{s}: failed to read '{s}': {s} (os error {d})\n", .{ command, path, detail.message, @intFromEnum(detail.number) });
    } else try err.print("{s}: failed to read '{s}': {s}\n", .{ command, path, @errorName(failure) });
}

fn eventWriteMessage(failure: anyerror) []const u8 {
    return switch (failure) {
        error.FileTooBig => "File too large (os error 27)",
        error.NoSpaceLeft => "No space left on device (os error 28)",
        else => fileErrorMessage(failure),
    };
}

pub fn fileErrorMessage(failure: anyerror) []const u8 {
    return switch (failure) {
        error.FileNotFound => "No such file or directory (os error 2)",
        error.AccessDenied => "Permission denied (os error 13)",
        error.IsDir => "Is a directory (os error 21)",
        error.NotDir => "Not a directory (os error 20)",
        else => @errorName(failure),
    };
}

fn writeTraceFile(io: std.Io, err: *std.Io.Writer, file: []const u8, rendered: []const u8) !bool {
    std.Io.Dir.cwd().writeFile(io, .{ .sub_path = file, .data = rendered }) catch |failure| {
        const message = fileErrorMessage(failure);
        try err.print("xsht trace: failed to write trace file '{s}': {s}\n", .{ file, message });
        return false;
    };
    return true;
}

fn trace(gpa: std.mem.Allocator, arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, out: *std.Io.Writer, err: *std.Io.Writer, executable: []const u8, args: []const [:0]const u8) !u8 {
    const tracing = @import("xsht_trace.zig");
    const Format = tracing.Format;
    var format: Format = .text;
    var raw = false;
    var syscalls = false;
    var limit: usize = 1_000_000;
    var trace_file: ?[]const u8 = null;
    var arg_index: usize = 0;
    while (arg_index < args.len) : (arg_index += 1) {
        const arg = args[arg_index];
        if (!std.mem.startsWith(u8, arg, "-")) break;
        if (std.mem.eql(u8, arg, "--raw")) {
            raw = true;
            continue;
        }
        if (std.mem.eql(u8, arg, "--syscalls")) {
            syscalls = true;
            continue;
        }
        const option = arg;
        const value_name: []const u8 = if (std.mem.eql(u8, option, "--trace-format")) "FORMAT" else
            if (std.mem.eql(u8, option, "--trace-file")) "PATH" else
            if (std.mem.eql(u8, option, "--trace-limit") or std.mem.eql(u8, option, "--trace-top-syscalls")) "N" else {
                try err.print("xsht: unknown `xsht trace` option '{s}'\n", .{arg});
                return 2;
            };
        arg_index += 1;
        if (arg_index == args.len) {
            try err.print("xsht: `xsht trace {s}` requires {s}\n", .{ option, value_name });
            return 2;
        }
        const value = args[arg_index];
        if (std.mem.eql(u8, option, "--trace-format")) {
            format = std.meta.stringToEnum(Format, value) orelse {
                try err.writeAll("xsht: `--trace-format` must be `text`, `jsonl`, or `flamegraph`\n");
                return 2;
            };
        } else if (std.mem.eql(u8, option, "--trace-file")) {
            trace_file = value;
        } else {
            const count = positiveCount(value) orelse {
                try err.print("xsht: `{s}` must be a positive integer\n", .{option});
                return 2;
            };
            if (std.mem.eql(u8, option, "--trace-limit")) limit = count;
        }
    }
    if (arg_index == args.len) {
        try err.writeAll("xsht: `xsht trace` requires SCRIPT\n");
        return 2;
    }
    if (syscalls) {
        if (builtin.os.tag == .linux) return refuse(io, env, err, "`xsht trace --syscalls` is not supported by zxsh yet");
        try err.writeAll("xsht trace: `--syscalls` is only supported on Linux\n");
        return 2;
    }
    const path = args[arg_index];
    const text = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(zxsh.max_source_bytes)) catch |failure| {
        try writeReadFailure(err, "xsht trace", path, failure);
        return 2;
    };
    var analysis: zxsh.Analysis = undefined;
    const preparation = zxsh.prepareScriptAnalyzed(arena, io, env, path, text, .run, &analysis) catch |failure| switch (failure) {
        error.VerificationFailed => {
            try err.print("zxsht: internal error: {s} failed verification\n", .{path});
            return 2;
        },
        else => |other| return other,
    };
    const prepared = switch (preparation) {
        .project_error => |message| {
            try err.print("xsht: {s}\n", .{message});
            return 2;
        },
        .prepared => |prepared| prepared,
    };
    var events: tracing.Trace = .{
        .io = io,
        .cwd = try std.process.currentPathAlloc(io, arena),
        .output = .init(arena),
        .limit = limit,
        .format = format,
        .raw = raw,
    };
    switch (prepared) {
        .program => |program| {
            for (program.ir.code, 0..) |instruction, pc| switch (instruction.op) {
                .call, .closed_call, .proc_call, .pure_call, .cli_call => {},
                .module_load, .module_call, .host_call, .json_lines, .json_get, .json_decode, .json_edit => {},
                .spawn => return refuse(io, env, err, "trace events for spawned processes are not supported by zxsh yet"),
                .stream_open => {
                    for (program.ir.trace_stages) |stage| {
                        if (stage.producer == pc) break;
                    } else return refuse(io, env, err, "trace events for this stream producer are not supported by zxsh yet");
                },
                .par_map => {
                    for (program.ir.trace_stages) |stage| {
                        if (stage.kind == .par_map and stage.start == pc and stage.end == pc + 1) break;
                    } else return refuse(io, env, err, "trace events for this parallel stage are not supported by zxsh yet");
                },
                .tempdir_enter => if (instruction.b != zxsh.ir.none) return refuse(io, env, err, "trace events for a `tempdir` at a given path are not supported by zxsh yet"),
                else => {},
            };
            const entry = program.source.files[0];
            var span: @import("source.zig").Span = .{ .start = entry.start, .end = entry.start };
            if (analysis.entry.stmts.len != 0) {
                const first = analysis.entry.stmts[0];
                span = first.span;
                switch (first.kind) {
                    .command, .let, .use, .assert, .expr, .exit => span = program.source.statementExtent(span),
                    else => {},
                }
            }
            events.script = try events.begin("script.enter", "script", null, program.source, span, null, .none);
            var script_args = args[arg_index + 1 ..];
            if (script_args.len != 0 and std.mem.eql(u8, script_args[0], "--")) script_args = script_args[1..];
            const operands = try arena.alloc([]const u8, script_args.len);
            for (operands, script_args) |*operand, item| operand.* = item;
            @import("main.zig").installShutdownHandlers();
            const status = try zxsh.eval.run(arena, .{
                .gpa = gpa,
                .io = io,
                .out = out,
                .err = err,
                .executable = executable,
                .script_path = path,
                .args = operands,
                .env = env,
                .source = program.source,
                .stdout_file = std.Io.File.stdout(),
                .stderr_file = std.Io.File.stderr(),
                .compile_module = zxsh.prepareModule,
                .trace = &events,
            }, program.ir);
            try events.finish("script.exit", "script", null, program.source, span, events.script, .none, null);
            const rendered = try events.render();
            if (events.count > limit and (trace_file != null or format == .flamegraph)) {
                try err.print("xsht trace: trace incomplete: kept the first {d} events and dropped {d}; raise --trace-limit\n", .{ limit, events.count - limit });
            }
            if (trace_file) |file| {
                if (!try writeTraceFile(io, err, file, rendered)) return 4;
            } else try err.writeAll(rendered);
            return status;
        },
        .rejected => |rejected| {
            if (rejected.hasUnsupported()) {
                try zxsh.diag.renderAll(err, rejected.source, rejected.diagnostics);
                notePreparationRefusal(io, env, "child xsht trace preparation is not supported by zxsh yet");
                return 2;
            }
            // Parse failures precede tracing. A checked rejection has an
            // empty trace, with file errors taking precedence over diagnostics.
            const checked = for (rejected.diagnostics) |diagnostic| {
                if (std.mem.startsWith(u8, diagnostic.code, "source.") or std.mem.startsWith(u8, diagnostic.code, "parse.")) break false;
            } else true;
            if (checked and trace_file != null) {
                if (!try writeTraceFile(io, err, trace_file.?, try events.render())) return 4;
            }
            try zxsh.diag.renderAll(err, rejected.source, rejected.diagnostics);
            if (checked and trace_file == null) try err.writeAll(try events.render());
            return 2;
        },
    }
}

const Run = struct {
    gpa: std.mem.Allocator,
    arena: std.mem.Allocator,
    io: std.Io,
    out: *std.Io.Writer,
    err: *std.Io.Writer,
    events: ?*std.Io.File.Writer,
    ledger: ?*Ledger = null,
    coverage: ?*Coverage = null,
    selected_coverage: ?*SelectedRun = null,
    executable: []const u8,
    env: *const std.process.Environ.Map,
    xsh_bin: []const u8,
    /// Where each test's temporary root is made.
    temp_base: []const u8,
    /// Supervisor-owned current invocation; workers receive its descriptor.
    scratch: ?runner_scratch.Context = null,
    /// Authenticated outer invocation, only for this nested discovery.
    inherited_scratch: ?runner_scratch.Context = null,
    test_limit: ?std.Io.Duration,
    keep_temp: bool,
    stop_on_refusal: bool,
    frontier: bool = false,
    run_nanos: i96,
    /// `--exact-id` IDs; when there are any, only the tests they name are prepared.
    exact_ids: []const []const u8,
    /// `--jobs`: the most tests run at once.
    jobs: ?usize = null,
    fail_fast: bool = false,
    nocapture: bool = false,
    filters: []const []const u8 = &.{},
    exact_filter: bool = false,
};

/// XSH's default time limit for one native test.
const default_test_limit: ?std.Io.Duration = .fromSeconds(120);

fn formatLimit(arena: std.mem.Allocator, limit: std.Io.Duration) ![]const u8 {
    const millis = @divTrunc(limit.nanoseconds, std.time.ns_per_ms);
    if (millis < 1000) return std.fmt.allocPrint(arena, "{d}ms", .{millis});
    const seconds = @divTrunc(millis, 1000);
    if (seconds < 60) {
        if (@mod(millis, 1000) == 0) return std.fmt.allocPrint(arena, "{d}s", .{seconds});
        var tenths = @divTrunc(millis, 100);
        const rest = @mod(millis, 100);
        if (rest > 50 or (rest == 50 and halfRoundsUp(millis, tenths))) tenths += 1;
        return std.fmt.allocPrint(arena, "{d}.{d}s", .{ @divTrunc(tenths, 10), @mod(tenths, 10) });
    }
    const minutes = @divTrunc(seconds, 60);
    if (minutes < 60) {
        const rest = @mod(seconds, 60);
        return if (rest == 0) std.fmt.allocPrint(arena, "{d}m", .{minutes}) else std.fmt.allocPrint(arena, "{d}m{d}s", .{ minutes, rest });
    }
    const hours = @divTrunc(minutes, 60);
    const rest = @mod(minutes, 60);
    return if (rest == 0) std.fmt.allocPrint(arena, "{d}h", .{hours}) else std.fmt.allocPrint(arena, "{d}h{d}m", .{ hours, rest });
}

/// XSH prints `millis / 1000` to one decimal from the exact value of that
/// f64, a tie going to the even digit.
fn halfRoundsUp(millis: i96, tenths: i96) bool {
    const value: f64 = @as(f64, @floatFromInt(millis)) / 1000;
    const scaled = @as(f128, value) * 1000;
    const exact: f128 = @floatFromInt(millis);
    if (scaled != exact) return scaled > exact;
    return @mod(tenths, 2) == 1;
}

fn hasRunnableCases(files: []const NativeFile) bool {
    return for (files) |file| {
        if (file.selected.len != 0) break true;
    } else false;
}

test "empty and rejected native selections need no private scope" {
    const testing = std.testing;
    const empty: NativeFile = .{ .path = "missing.xsh", .prepared = .{ .project_error = "unavailable" } };
    try testing.expect(!hasRunnableCases(&.{}));
    try testing.expect(!hasRunnableCases(&.{ empty, empty }));
    var selected = empty;
    selected.selected = &.{.{ .function = 0, .name = "test_source", .id = "actual.xsh::test_source" }};
    try testing.expect(hasRunnableCases(&.{ empty, selected }));
    try testing.expect(hasListOption(&.{"--list"}));
    try testing.expect(hasListOption(&.{"--list-json"}));

    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const io = testing.io;
    const base = "not-created/child";
    try testing.expect((try tempBaseForCases(tmp.dir, io, testing.allocator, base, &.{})) == null);
    try testing.expect((try tempBaseForCases(tmp.dir, io, testing.allocator, base, &.{empty})) == null);
    try testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "not-created", .{}));
    const created = (try tempBaseForCases(tmp.dir, io, testing.allocator, base, &.{selected})).?;
    defer testing.allocator.free(created);
    try testing.expect(std.fs.path.isAbsolute(created));
    try testing.expectEqual(std.Io.File.Kind.directory, (try tmp.dir.statFile(io, base, .{})).kind);
}

fn tempBaseForCases(dir: std.Io.Dir, io: std.Io, arena: std.mem.Allocator, requested: []const u8, files: []const NativeFile) !?[:0]u8 {
    if (!hasRunnableCases(files)) return null;
    return try canonicalTempBase(dir, io, arena, requested);
}

/// The reference creates missing configured temporary path parents and
/// canonicalizes the actual per-test root. This is independent of whether
/// the base can grant private-scope authority.
/// The caller owns the allocation, including its sentinel.
fn canonicalTempBase(dir: std.Io.Dir, io: std.Io, arena: std.mem.Allocator, requested: []const u8) ![:0]u8 {
    const base = if (requested.len == 0) "." else requested;
    // Existing aliases to directories are ordinary configuration, not private
    // scope authority. Open the real directory first, creating missing paths
    // only when needed, then canonicalize the held directory.
    const target = try dir.createDirPathOpen(io, base, .{});
    defer target.close(io);
    return target.realPathFileAlloc(io, ".", arena);
}

test "scratch temp base normalization is separate from private authority" {
    const testing = std.testing;
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const cwd = try tmp.dir.realPathFileAlloc(io, ".", arena);
    try tmp.dir.createDir(io, "actual", .default_dir);
    try tmp.dir.createDir(io, "existing", .default_dir);
    try tmp.dir.symLink(io, "actual", "alias", .{});
    const actual = try std.fs.path.join(arena, &.{ cwd, "actual" });
    try testing.expectEqualStrings(actual, try canonicalTempBase(tmp.dir, io, arena, "actual"));
    try testing.expectEqualStrings(actual, try canonicalTempBase(tmp.dir, io, arena, "existing/../actual"));
    try testing.expectEqualStrings(actual, try canonicalTempBase(tmp.dir, io, arena, "alias"));
    try testing.expectEqualStrings(actual, try canonicalTempBase(tmp.dir, io, arena, actual));
    try testing.expectEqualStrings(cwd, try canonicalTempBase(tmp.dir, io, arena, ""));
    const missing = try std.fs.path.join(arena, &.{ cwd, "missing/nested" });
    try testing.expectEqualStrings(missing, try canonicalTempBase(tmp.dir, io, arena, "missing/nested"));
    const via_alias = try std.fs.path.join(arena, &.{ actual, "missing-under-alias", "nested" });
    try testing.expectEqualStrings(via_alias, try canonicalTempBase(tmp.dir, io, arena, "alias/missing-under-alias/nested"));
    try testing.expectEqual(std.Io.File.Kind.directory, (try tmp.dir.statFile(io, "actual/missing-under-alias/nested", .{})).kind);

    try tmp.dir.symLink(io, "absent-target", "dangling-alias", .{});
    if (canonicalTempBase(tmp.dir, io, arena, "dangling-alias")) |_| return error.TestUnexpectedResult else |_| {}
    try testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "absent-target", .{}));
    try testing.expectEqual(std.Io.File.Kind.sym_link, (try tmp.dir.statFile(io, "dangling-alias", .{ .follow_symlinks = false })).kind);

    try tmp.dir.writeFile(io, .{ .sub_path = "not-a-directory", .data = "untouched" });
    if (canonicalTempBase(tmp.dir, io, arena, "not-a-directory")) |_| return error.TestUnexpectedResult else |_| {}
    try tmp.dir.symLink(io, "not-a-directory", "file-alias", .{});
    try testing.expectError(error.NotDir, canonicalTempBase(tmp.dir, io, arena, "file-alias"));
    try testing.expectError(error.NotDir, canonicalTempBase(tmp.dir, io, arena, "not-a-directory/child"));
    try testing.expectEqualStrings("untouched", try tmp.dir.readFileAlloc(io, "not-a-directory", arena, .limited(32)));

    try tmp.dir.createDir(io, "unsafe", .default_dir);
    const unsafe_dir = try tmp.dir.openDir(io, "unsafe", .{});
    defer unsafe_dir.close(io);
    try unsafe_dir.setPermissions(io, .fromMode(0o777));
    const unsafe = try canonicalTempBase(tmp.dir, io, arena, "unsafe");
    if (runner_scratch.available) {
        const parent = try rootfs.Root.open(unsafe);
        defer parent.close();
        try testing.expectError(error.UnownedDirectory, walk.PrivateScope.create(arena, io, parent));
    }
    var output: std.Io.Writer.Allocating = .init(testing.allocator);
    defer output.deinit();
    var environment: std.process.Environ.Map = .init(testing.allocator);
    defer environment.deinit();
    const run: Run = .{
        .gpa = testing.allocator,
        .arena = arena,
        .io = io,
        .out = &output.writer,
        .err = &output.writer,
        .events = null,
        .executable = "",
        .env = &environment,
        .xsh_bin = "",
        .temp_base = unsafe,
        .test_limit = null,
        .keep_temp = false,
        .stop_on_refusal = false,
        .run_nanos = 0,
        .exact_ids = &.{},
    };
    const leaf = try makeTempRoot(run, "scratch_temp_base", 0);
    defer removeTestDirectory(io, leaf) catch {};
    try testing.expect(std.fs.path.isAbsolute(leaf));
    try testing.expectEqualStrings(unsafe, std.Io.Dir.path.dirname(leaf).?);
}

/// Own a stable per-run scratch ancestor. No capability is manufactured
/// from an ambient TMPDIR path; only the exclusive private directory created
/// here is eligible. An unsafe shared base preserves ordinary test behavior
/// without granting any discovery exemption.
const OwnedRunScope = struct {
    parent: rootfs.Root,
    scope: walk.PrivateScope,
    context: runner_scratch.Context,

    fn create(run: Run) !?OwnedRunScope {
        const canonical = run.temp_base;
        const enclosing = if (run.inherited_scratch) |outer|
            if (std.mem.eql(u8, std.Io.Dir.path.dirname(outer.path) orelse "", canonical)) outer else null
        else
            null;
        // Under the same configured TMPDIR, nest our fresh private scope
        // inside the retained outer scope rather than create a new sibling
        // that another concurrent nested discovery could race.
        const parent_path = if (enclosing) |outer| outer.path else canonical;
        const parent: rootfs.Root = if (enclosing) |outer| blk: {
            if (!outer.current(run.arena, run.io)) return error.UntrustedScratch;
            break :blk .{ .fd = try rootfs.confine.open(outer.fd, ".", .dir, 0, true) };
        } else try rootfs.Root.open(canonical);
        errdefer parent.close();
        const private = walk.PrivateScope.create(run.arena, run.io, parent) catch |failure| switch (failure) {
            error.UnownedDirectory => {
                parent.close();
                return null;
            },
            else => return failure,
        };
        errdefer private.close(run.arena);
        const path = try std.fs.path.join(run.arena, &.{ parent_path, private.name });
        const context = try runner_scratch.Context.fromOwned(run.arena, run.io, path, private.held, private.identity.device, private.identity.inode);
        return .{ .parent = parent, .scope = private, .context = context };
    }

    fn finish(self: OwnedRunScope, run: Run) void {
        defer self.parent.close();
        defer self.scope.close(run.arena);
        if (run.keep_temp) return;
        // All supervised worker retire/join defers have completed. Only
        // rmdir the still-bound empty ancestor, never recursively erase or
        // trust a replaced path. A nonempty or stale scope stays visible.
        _ = self.scope.bind(self.parent, self.scope.name) catch |failure| {
            std.log.err("cannot retire native scratch {s}: {s}", .{ self.context.path, @errorName(failure) });
            return;
        };
        self.parent.removeDir(run.io, self.scope.name) catch |failure| {
            std.log.err("cannot retire native scratch {s}: {s}", .{ self.context.path, @errorName(failure) });
        };
    }
};

var next_temp: usize = 0;

/// A fresh, empty temporary root for one test.
fn makeTempRoot(run: Run, test_name: []const u8, number: usize) ![]const u8 {
    var index = number;
    while (true) {
        const name = try std.fmt.allocPrint(run.arena, "xsh-test-{d}-{d}-{d}-{s}", .{ std.c.getpid(), run.run_nanos, index, test_name });
        const path = try std.fs.path.join(run.arena, &.{ run.temp_base, name });
        const created = if (run.scratch) |context| blk: {
            if (!context.current(run.arena, run.io)) return error.UntrustedScratch;
            const parent: rootfs.Root = .{ .fd = context.fd };
            break :blk parent.mkdir(run.io, name, false, std.Io.File.Permissions.default_dir.toMode());
        } else std.Io.Dir.cwd().createDir(run.io, path, .default_dir);
        created catch |e| switch (e) {
            error.PathAlreadyExists => {
                index = next_temp;
                next_temp += 1;
                continue;
            },
            else => return e,
        };
        errdefer std.Io.Dir.cwd().deleteDir(run.io, path) catch |err| {
            std.log.err("cannot remove test temporary directory {s}: {s}", .{ path, @errorName(err) });
        };
        const root = try std.Io.Dir.cwd().openDir(run.io, path, .{ .iterate = true, .follow_symlinks = false });
        defer root.close(run.io);
        const mode = (try root.stat(run.io)).permissions.toMode();
        if (mode & 0o2000 != 0) try root.setPermissions(run.io, .fromMode(mode & ~@as(std.posix.mode_t, 0o2000)));
        return root.realPathFileAlloc(run.io, ".", run.arena);
    }
}

const TestThread = struct {
    arena: std.mem.Allocator,
    host: zxsh.eval.Host,
    program: zxsh.ir.Program,
    function: u32,
    name: []const u8,
    result: ?(anyerror!zxsh.eval.TestOutcome) = null,
    done: std.atomic.Value(bool) = .init(false),

    fn run(task: *TestThread) void {
        const runtime = zio.Runtime.init(task.host.gpa, .{}) catch |err| {
            task.result = err;
            task.done.store(true, .release);
            return;
        };
        task.host.io = runtime.io();
        task.result = zxsh.eval.runTest(task.arena, task.host, task.program, task.function, task.name);
        runtime.deinit();
        task.done.store(true, .release);
    }
};

/// Makes `zxsht` a test worker; see `testWorker`.
const worker_flag = "--zxsht-test-worker";
const owned_worker_flag = "--zxsht-test-worker-owned-scratch";

const PreparedProgram = @FieldType(zxsh.Prepared, "program");
const selected_worker = @import("coverage_selected_worker.zig");
const SelectedExecution = ?*selected_worker.Execution;
const SelectedRequest = selected_worker.Request;
const SelectedRun = struct { admission: selected_worker.Admission, request: selected_worker.Request };

const Verdict = enum(u8) { passed, failed, skipped, timed_out, forced };

/// One test's result as a worker reports it. A received result's slices
/// belong to the parent's arena.
const TestResult = struct {
    verdict: Verdict,
    failure_kind: zxsh.eval.TestFailureKind = .unclassified,
    limit_ns: u64 = 0,
    elapsed_ns: u64 = 0,
    stdout: []const u8 = "",
    stderr: []const u8 = "",
    /// The evaluator's failure report.
    failure: []const u8 = "",
    skip_reason: []const u8 = "",
    cleanup_failure: []const u8 = "",
    hits: []const u8 = "",
    child_trace: []const u8 = "",
    branch_counts: []const u64 = &.{},
};

const Selected = struct { function: u32, name: []const u8, id: []const u8 };

/// A worker process and the socket the parent drives it through.
const Slot = struct {
    child: ?process.Child = null,
    channel: std.c.fd_t = -1,
    file: usize = 0,
    /// The index of the selected test it is running.
    running: ?usize = null,
};

fn positiveCount(text: []const u8) ?usize {
    const digits = if (std.mem.startsWith(u8, text, "+")) text[1..] else text;
    if (digits.len == 0) return null;
    for (digits) |byte| if (!std.ascii.isDigit(byte)) return null;
    const count = std.fmt.parseInt(usize, digits, 10) catch return null;
    return if (count == 0) null else count;
}

/// The whole run's worker budget, before the per-file limit.
fn testJobs(jobs: ?usize, count: usize) usize {
    if (count <= 1) return 1;
    const cpus = std.Thread.getCpuCount() catch 1;
    return @min(jobs orelse std.math.clamp(cpus, 1, 32), count);
}

/// At most half the workers per file, with that limit kept within 8 to 16.
fn fileLimit(workers: usize) usize {
    return @min(workers, std.math.clamp(workers / 2, 8, 16));
}

/// Freeze the selection once so the event inventory and admission agree.
fn selectTests(run: Run, path: []const u8, program: zxsh.ir.Program) ![]const Selected {
    var selected: std.ArrayList(Selected) = .empty;
    for (program.functions, 0..) |f, index| {
        if (!entryTest(f)) continue;
        const id = try test_identity.identifier(run.arena, path, f.name);
        if (run.exact_ids.len != 0 and !exactSelected(run.exact_ids, id)) continue;
        if (!matchesTestFilter(run, id)) continue;
        try selected.append(run.arena, .{ .function = @intCast(index), .name = f.name, .id = id });
    }
    std.mem.sort(Selected, selected.items, {}, struct {
        fn lessThan(_: void, left: Selected, right: Selected) bool {
            return std.mem.lessThan(u8, left.id, right.id);
        }
    }.lessThan);
    return selected.items;
}

const FileQueue = struct {
    next: usize,
    end: usize,
    active: usize = 0,

    fn ready(self: FileQueue, limit: usize) bool {
        return self.next < self.end and self.active < limit;
    }
};

/// Workers prepare one file each. Spread new workers over ready files, then
/// reuse their preparation while that file still has pending tests.
fn readyFile(queues: []const FileQueue, limit: usize, cursor: *usize, slot: *const Slot) ?usize {
    if (slot.child != null and queues[slot.file].ready(limit)) return slot.file;
    for (0..queues.len) |_| {
        const file = cursor.*;
        cursor.* = (file + 1) % queues.len;
        if (queues[file].ready(limit)) return file;
    }
    return null;
}

/// Reserve root numbers and report in selection order even when files overlap.
fn runTests(run: Run, files: []const NativeFile, totals: *Totals) !void {
    const queues = try run.arena.alloc(FileQueue, files.len);
    var count: usize = 0;
    for (files, queues) |file, *queue| {
        queue.* = .{ .next = count, .end = count + file.selected.len };
        count = queue.end;
    }
    const first_root = next_temp;
    next_temp += count;
    const Case = struct { selection: Selected, root: ?[]const u8 = null, result: ?TestResult = null };
    const cases = try run.arena.alloc(Case, count);
    const workers = testJobs(run.jobs, count);
    const limit = fileLimit(workers);
    var capacity: usize = 0;
    for (files, queues) |file, queue| {
        capacity += @min(file.selected.len, limit);
        for (cases[queue.next..queue.end], file.selected) |*item, selection| item.* = .{ .selection = selection };
    }
    const slots = try run.arena.alloc(Slot, @min(workers, capacity));
    @memset(slots, .{});
    defer for (slots) |*slot| retire(run, slot);
    const polled = try run.arena.alloc(std.c.pollfd, slots.len);
    const owners = try run.arena.alloc(*Slot, slots.len);

    zxsh.eval.native_supervisor_active.store(true, .release);
    defer zxsh.eval.native_supervisor_active.store(false, .release);
    var admitted: usize = 0;
    var cursor: usize = 0;
    var reported: usize = 0;
    var admitting = true;
    while (reported < count) {
        if (zxsh.eval.native_interrupt_signal.load(.acquire) != 0) interruptWorkers(run, slots);
        for (slots, 0..) |*slot, worker| {
            if (!admitting or admitted == count) break;
            if (slot.running != null) continue;
            const file = readyFile(queues, limit, &cursor, slot) orelse break;
            if (slot.file != file) retire(run, slot);
            slot.file = file;
            if (slot.child == null) try spawnWorker(run, files[file].path, slot);
            const queue = &queues[file];
            const index = queue.next;
            queue.next += 1;
            queue.active += 1;
            admitted += 1;
            const item = &cases[index];
            if (run.ledger) |ledger| try ledger.start(item.selection.id, worker);
            const root = try makeTempRoot(run, item.selection.name, first_root + index);
            item.root = root;
            slot.running = index;
            const child_path: ?[]const u8 = if (run.selected_coverage != null) null else if (run.coverage) |coverage| coverage.childPath(item.selection.id) orelse "" else null;
            sendTest(slot.channel, item.selection.function, root, child_path) catch {
                queue.active -= 1;
                item.result = try lostResult(run, slot, root);
                continue;
            };
            if (run.selected_coverage) |selected| selectedProofSend(slot.channel, selected.request, .ordinary) catch {
                queue.active -= 1;
                item.result = try lostResult(run, slot, root);
            };
        }
        var waiting: usize = 0;
        for (slots) |*slot| if (slot.running != null) {
            polled[waiting] = .{ .fd = slot.channel, .events = std.c.POLL.IN, .revents = 0 };
            owners[waiting] = slot;
            waiting += 1;
        };
        if (waiting != 0 and std.c.poll(polled.ptr, @intCast(waiting), 20) < 0) {
            if (std.c.errno(@as(c_int, -1)) == .INTR) continue;
            return error.SystemResources;
        }
        for (polled[0..waiting], owners[0..waiting]) |entry, slot| {
            if (entry.revents == 0) continue;
            const index = slot.running.?;
            queues[slot.file].active -= 1;
            const trace_size = if (run.selected_coverage != null) 0 else if (run.coverage) |coverage| coverage.traceSize(files[slot.file].path) else 0;
            const child_limit = if (run.coverage) |coverage| if (coverage.childPath(cases[index].selection.id) != null) coverage.remaining_child_bytes else 0 else 0;
            const branch_count = if (run.selected_coverage != null) 0 else if (run.coverage) |coverage| coverage.branchCount(files[slot.file].path) else 0;
            if (readResult(run.arena, slot.channel, trace_size, child_limit, branch_count,
                if (run.selected_coverage != null) selected_worker.max_receipt_bytes else null)) |received| {
                if (run.coverage) |coverage| coverage.remaining_child_bytes -= received.child_trace.len;
                slot.running = null;
                var result = received;
                if (result.verdict == .forced) {
                    admitting = false;
                    totals.forced = true;
                    try retireForced(run, slot, cases[index].root.?, &result);
                } else if (run.selected_coverage) |selected| {
                    const captured = if (result.verdict == .passed and result.limit_ns == 0 and result.failure_kind == .unclassified and
                        result.stdout.len == 0 and result.stderr.len == 0 and result.failure.len == 0 and
                        result.skip_reason.len == 0 and result.cleanup_failure.len == 0)
                        readSelectedRaw(run.arena, slot.channel, selected.request, selected.admission.plan) catch |failure| switch (failure) {
                            error.OutOfMemory => return error.OutOfMemory,
                            else => null,
                        }
                    else null;
                    const ended = if (captured != null) blk: {
                        selectedProofEnd(slot.channel) catch break :blk false;
                        break :blk true;
                    } else false;
                    const exited = retireSelectedWorker(run, slot);
                    if (captured != null and ended and exited) {
                        try finishSelectedCoverage(run, selected, captured.?);
                    } else run.coverage.?.incomplete = true;
                }
                cases[index].result = result;
                if (result.cleanup_failure.len != 0) {
                    admitting = false;
                    if (totals.cleanup_failure == null) totals.cleanup_failure = result.cleanup_failure;
                }
            } else |_| cases[index].result = try lostResult(run, slot, cases[index].root.?);
        }
        while (reported < count) : (reported += 1) {
            const item = &cases[reported];
            if (!admitting and item.root == null) continue;
            const result = item.result orelse break;
            try report(run, totals, item.selection.id, result);
            if (run.nocapture) try run.out.flush();
            if (run.fail_fast and totals.failed != 0) admitting = false;
        }
    }
}

fn report(run: Run, totals: *Totals, id: []const u8, result: TestResult) !void {
    if (run.coverage) |coverage| {
        // This first direct-child contract qualifies successful joined runs.
        // A failed/canceled child must not become a complete child receipt.
        if (run.selected_coverage != null) {
            if (result.verdict != .passed or (coverage.collection.map.get(id) orelse .missing) != .complete) coverage.incomplete = true;
        } else {
            const payload = if (coverage.childPath(id) != null and result.verdict != .passed) "" else result.child_trace;
            try coverage.observe(id, result.hits, payload, result.branch_counts, result.verdict == .passed);
        }
    }
    switch (result.verdict) {
        .passed => {
            totals.passed += 1;
            try run.out.print("{s} ... ok\n", .{id});
            if (run.ledger) |ledger| try ledger.finish(id, .passed, result.elapsed_ns, null, null, null);
        },
        .skipped => {
            totals.skipped += 1;
            if (result.skip_reason.len == 0) {
                try run.out.print("{s} ... skipped\n", .{id});
            } else try run.out.print("{s} ... skipped: {s}\n", .{ id, result.skip_reason });
            if (run.ledger) |ledger| try ledger.finish(id, .skipped, result.elapsed_ns, result.skip_reason, null, null);
        },
        .failed => {
            totals.failed += 1;
            try run.out.print("{s} ... FAILED\n", .{id});
            try totals.failures.append(run.arena, .{ .id = id, .message = try failureEntry(run.arena, result, failureMessage(result.failure)) });
            if (run.ledger) |ledger| try ledger.finish(id, .failed, result.elapsed_ns, returnedError(result.failure) orelse try std.mem.concat(run.arena, u8, &.{ result.stderr, result.failure }), null, if (run.frontier) result.failure_kind else null);
        },
        .timed_out, .forced => {
            totals.failed += 1;
            const limit = try formatLimit(run.arena, .fromNanoseconds(result.limit_ns));
            try run.out.print("{s} ... TIMEOUT {s}\n", .{ id, try formatLimit(run.arena, .fromNanoseconds(result.elapsed_ns)) });
            const cause = if (result.verdict == .forced) "test did not produce a result during bounded cancellation" else failureMessage(result.failure);
            const message = try std.fmt.allocPrint(run.arena, "TIMEOUT after {s}\n{s}", .{ limit, cause });
            try totals.failures.append(run.arena, .{ .id = id, .message = try failureEntry(run.arena, result, message) });
            if (run.ledger) |ledger| try ledger.finish(id, .timed_out, result.elapsed_ns, cause, limit, null);
        },
    }
}

/// A failure entry as XSH writes it: the test's captured output, then why it failed.
fn failureEntry(arena: std.mem.Allocator, result: TestResult, message: []const u8) ![]const u8 {
    var entry: std.Io.Writer.Allocating = .init(arena);
    for ([_][]const u8{ "stdout", "stderr" }, [_][]const u8{ result.stdout, result.stderr }) |label, captured| {
        if (captured.len == 0) continue;
        try entry.writer.print("{s}:\n{s}", .{ label, captured });
        if (!std.mem.endsWith(u8, captured, "\n")) try entry.writer.writeByte('\n');
    }
    try entry.writer.writeAll(message);
    return entry.written();
}

/// XSH reports a test that returned an error value as `KIND: MESSAGE`,
/// without the location and call path a script's uncaught error carries;
/// other failures keep the evaluator's report.
fn failureMessage(rendered: []const u8) []const u8 {
    return returnedError(rendered) orelse rendered;
}

/// The `KIND: MESSAGE` of a test that returned an error value, or null for
/// any other failure.
fn returnedError(rendered: []const u8) ?[]const u8 {
    const prefix = "err: ";
    if (!std.mem.startsWith(u8, rendered, prefix)) return null;
    const at = std.mem.lastIndexOf(u8, rendered, "\nexecutable: ") orelse return null;
    var lines = std.mem.splitScalar(u8, rendered[at + 1 ..], '\n');
    _ = lines.next();
    const location = lines.next() orelse return null;
    if (!std.mem.startsWith(u8, location, "at ")) return null;
    if (std.mem.eql(u8, lines.rest(), "")) return rendered[prefix.len..at];
    if (!std.mem.eql(u8, lines.next().?, "call path:")) return null;
    var listed: usize = 0;
    while (lines.next()) |line| {
        if (line.len == 0 and std.mem.eql(u8, lines.rest(), "")) break;
        if (!std.mem.startsWith(u8, line, "  ")) return null;
        listed += 1;
    }
    if (listed == 0) return null;
    return rendered[prefix.len..at];
}

/// Ends a worker's socket and the worker: one that is idle exits when its
/// socket closes, and one still running a test is killed.
fn retireSelectedWorker(run: Run, slot: *Slot) bool {
    if (slot.channel >= 0) _ = std.c.close(slot.channel);
    slot.channel = -1;
    slot.running = null;
    var child = slot.child orelse return false;
    slot.child = null;
    defer child.deinit(run.io);
    const term = (child.wait(run.io, worker_grace) catch return false) orelse return false;
    return term.succeeded();
}

fn finishSelectedCoverage(run: Run, selected: *SelectedRun, receipt: selected_worker.Receipt) !void {
    const collector = run.coverage.?;
    var quiet: std.Io.Writer.Allocating = .init(run.gpa);
    defer quiet.deinit();
    const root = std.process.currentPathAlloc(run.io, run.arena) catch {
        collector.incomplete = true;
        return;
    };
    const rechecked = selected_worker.prepare(run.arena, run.io, run.env, &quiet.writer, root, selected.request.id) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            collector.incomplete = true;
            return;
        },
    };
    if (quiet.written().len != 0) {
        collector.incomplete = true;
        return;
    }
    selected.request.matches(rechecked) catch {
        collector.incomplete = true;
        return;
    };
    try collector.observeSelected(selected.admission, selected.request, receipt);
    if (comptime @import("zxsh_options").native_tests) {
        if (!collector.incomplete and std.mem.eql(u8, run.env.get(selected_worker.proof_receipt_env) orelse "", "1")) {
            // Evidence is output only after complete admission, and is never
            // consulted by the coverage evaluator or collector.
            selected_worker.writeEvidence(run.gpa, run.io, root, selected.admission, selected.request, receipt) catch |failure|
                try run.err.print("zxsht: selected worker proof receipt: {s}\n", .{@errorName(failure)});
        }
    }
}

fn retire(run: Run, slot: *Slot) void {
    if (slot.channel >= 0) _ = std.c.close(slot.channel);
    slot.channel = -1;
    const busy = slot.running != null;
    slot.running = null;
    var child = slot.child orelse return;
    slot.child = null;
    // deinit kills a worker that is still running.
    if (!busy) _ = child.wait(run.io, worker_grace) catch null;
    child.deinit(run.io);
}

/// A forced timeout can still have an evaluator working on its temporary
/// directory. Only the parent can remove that root after the worker is reaped.
fn retireForced(run: Run, slot: *Slot, root: []const u8, result: *TestResult) !void {
    retire(run, slot);
    if (!run.keep_temp) removeTestDirectory(run.io, root) catch |failure| {
        const detail = fileErrorMessage(failure);
        result.cleanup_failure = try std.fmt.allocPrint(run.arena, "cannot remove native test directory {s}: {s}", .{ root, detail });
    };
}

test "forced native test cleanup waits for late worker writes" {
    const testing = std.testing;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const base = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    var output: std.Io.Writer.Allocating = .init(arena);
    var environment: std.process.Environ.Map = .init(arena);
    defer environment.deinit();
    var run: Run = .{
        .gpa = testing.allocator, .arena = arena, .io = testing.io,
        .out = &output.writer, .err = &output.writer, .events = null,
        .executable = "", .env = &environment, .xsh_bin = "", .temp_base = base,
        .test_limit = null, .keep_temp = false, .stop_on_refusal = false, .run_nanos = 0,
        .exact_ids = &.{},
    };

    // Simulate a worker that has reported forced timeout but has not yet
    // terminated. A premature deletion makes it recreate the root; the
    // independent done marker proves that the child reached its final write.
    for ([_]bool{ false, true }) |keep| {
        run.keep_temp = keep;
        const name = if (keep) "preserved" else "removed";
        const done_name = if (keep) "done-preserved" else "done-removed";
        try tmp.dir.createDir(testing.io, name, .default_dir);
        const root = try std.fs.path.join(arena, &.{ base, name });
        const done = try std.fs.path.join(arena, &.{ base, done_name });
        var slot: Slot = .{ .child = try process.Child.spawn(testing.allocator, testing.io, .{
            .argv = &.{ "/bin/sh", "-c", "i=0; while [ -d \"$1\" ] && [ \"$i\" -lt 20 ]; do i=$((i+1)); sleep 0.005; done; mkdir -p \"$1\" && printf late > \"$1/marker\" && printf done > \"$2\"", "late-worker", root, done },
            .stdin = .ignore, .stdout = .ignore, .stderr = .ignore,
        }) };
        defer retire(run, &slot);
        var result: TestResult = .{ .verdict = .forced };
        try retireForced(run, &slot, root, &result);
        try testing.expectEqualStrings("", result.cleanup_failure);
        try testing.expect(slot.child == null);
        try testing.expectEqualStrings("done", try tmp.dir.readFileAlloc(testing.io, done_name, arena, .limited(8)));
        if (keep) {
            const marker = try std.fs.path.join(arena, &.{ name, "marker" });
            try testing.expectEqualStrings("late", try tmp.dir.readFileAlloc(testing.io, marker, arena, .limited(8)));
        } else try testing.expectError(error.FileNotFound, tmp.dir.statFile(testing.io, name, .{}));
    }
    run.keep_temp = false;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "not-a-directory", .data = "unrelated" });
    var absent: Slot = .{};
    var result: TestResult = .{ .verdict = .forced };
    try retireForced(run, &absent, try std.fs.path.join(arena, &.{ base, "not-a-directory" }), &result);
    try testing.expect(result.cleanup_failure.len != 0);
    try testing.expectEqualStrings("unrelated", try tmp.dir.readFileAlloc(testing.io, "not-a-directory", arena, .limited(16)));
}

/// How long a worker may take to end once asked, before it is killed.
const worker_grace: std.Io.Timeout = .{ .duration = .{ .raw = .fromSeconds(10), .clock = .awake } };

/// A worker that ended without reporting its test failed that test; the
/// next test gets a new worker.
fn lostResult(run: Run, slot: *Slot, root: []const u8) !TestResult {
    slot.running = null;
    retire(run, slot);
    if (!run.keep_temp) removeTestDirectory(run.io, root) catch |e| {
        std.log.err("cannot remove test temporary directory {s}: {s}", .{ root, @errorName(e) });
    };
    return .{ .verdict = .failed, .failure = "test worker exited without a result" };
}

/// Passes an interrupt on to the workers, waits for them to end, then ends
/// zxsht by the same signal.
fn interruptWorkers(run: Run, slots: []Slot) noreturn {
    const signal: u8 = @intCast(zxsh.eval.native_interrupt_signal.load(.acquire));
    for (slots) |*slot| if (slot.child) |*child| {
        _ = child.signal(signal);
    };
    for (slots) |*slot| if (slot.child) |*child| {
        _ = child.wait(run.io, worker_grace) catch null;
        child.deinit(run.io);
        slot.child = null;
    };
    forwardNativeInterrupt(run.io, null);
}

fn spawnWorker(run: Run, path: []const u8, slot: *Slot) !void {
    if (run.nocapture) {
        try run.out.flush();
        try run.err.flush();
    }
    var pair: [2]std.c.fd_t = undefined;
    if (process.descriptors.socketPair(std.c.AF.UNIX, std.c.SOCK.STREAM, 0, &pair) != .SUCCESS) return error.SystemResources;
    errdefer _ = std.c.close(pair[0]);
    defer _ = std.c.close(pair[1]);
    if (builtin.os.tag.isDarwin()) for (pair) |fd| {
        const on: c_int = 1;
        if (std.c.setsockopt(fd, std.c.SOL.SOCKET, std.c.SO.NOSIGPIPE, std.mem.asBytes(&on), @sizeOf(c_int)) != 0) return error.SystemResources;
    };
    if (run.selected_coverage != null) {
        if (run.scratch == null) return error.UntrustedScratch;
        try setSelectedSocketInactivity(&pair);
    }
    const executable_fd = if (run.scratch) |context| blk: {
        const path_z = try run.arena.dupeSentinel(u8, run.executable, 0);
        const fd = runner_scratch.openSameNativeExecutable(path_z) orelse return error.UntrustedScratch;
        errdefer _ = std.c.close(fd);
        if (!context.current(run.arena, run.io)) return error.UntrustedScratch;
        try runner_scratch.send(run.io, pair[0], context);
        break :blk fd;
    } else null;
    defer if (executable_fd) |fd| {
        _ = std.c.close(fd);
    };
    const limit = if (run.test_limit) |duration| try std.fmt.allocPrint(run.arena, "{d}", .{duration.nanoseconds}) else "none";
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(run.arena, &.{
        run.executable,                                                     if (run.scratch != null) owned_worker_flag else worker_flag,
        try std.fmt.allocPrint(run.arena, "{d}", .{pair[1]}),               path,
        limit,                                                              if (run.keep_temp) "1" else "0",
        if (run.stop_on_refusal) "1" else "0",                              if (run.nocapture) "1" else "0",
        if (run.selected_coverage != null) selected_worker.mode_marker else if (run.coverage) |coverage| coverage.sourceHash(path) else "none",
    });
    if (run.selected_coverage) |selected| {
        try argv.append(run.arena, selected.request.id);
    } else try argv.appendSlice(run.arena, run.exact_ids);
    slot.child = try process.Child.spawn(run.gpa, run.io, .{
        .executable_fd = executable_fd,
        .argv = argv.items,
        .environ_map = run.env,
        .stdin = .inherit,
        .stdout = .inherit,
        .stderr = .inherit,
        .inherited_file = .{ .handle = pair[1], .flags = .{ .nonblocking = false } },
        .process_group = .inherited,
    });
    slot.channel = pair[0];
}

const send_flags: u32 = if (builtin.os.tag == .linux) std.c.MSG.NOSIGNAL else 0;

fn sendAll(channel: std.c.fd_t, bytes: []const u8) error{ChannelClosed}!void {
    var rest = bytes;
    while (rest.len != 0) {
        const sent = std.c.send(channel, rest.ptr, rest.len, send_flags);
        if (sent < 0) {
            if (std.c.errno(sent) == .INTR) continue;
            return error.ChannelClosed;
        }
        rest = rest[@intCast(sent)..];
    }
}

fn receiveAll(channel: std.c.fd_t, buffer: []u8) error{ChannelClosed}!void {
    var filled: usize = 0;
    while (filled < buffer.len) {
        const count = std.c.read(channel, buffer[filled..].ptr, buffer.len - filled);
        if (count < 0) {
            if (std.c.errno(count) == .INTR) continue;
            return error.ChannelClosed;
        }
        if (count == 0) return error.ChannelClosed;
        filled += @intCast(count);
    }
}

fn sendTest(channel: std.c.fd_t, function: u32, root: []const u8, child_path: ?[]const u8) error{ChannelClosed}!void {
    var header: [8]u8 = undefined;
    std.mem.writeInt(u32, header[0..4], function, .little);
    std.mem.writeInt(u32, header[4..8], std.math.cast(u32, root.len) orelse return error.ChannelClosed, .little);
    try sendAll(channel, &header);
    try sendAll(channel, root);
    if (child_path) |path| {
        var size: [4]u8 = undefined;
        std.mem.writeInt(u32, &size, std.math.cast(u32, path.len) orelse return error.ChannelClosed, .little);
        try sendAll(channel, &size);
        try sendAll(channel, path);
    }
}

fn sendResult(gpa: std.mem.Allocator, channel: std.c.fd_t, result: TestResult) !void {
    var frame: std.Io.Writer.Allocating = .init(gpa);
    defer frame.deinit();
    try frame.writer.writeByte(@intFromEnum(result.verdict));
    try frame.writer.writeInt(u64, result.limit_ns, .little);
    try frame.writer.writeInt(u64, result.elapsed_ns, .little);
    try frame.writer.writeByte(@intFromEnum(result.failure_kind));
    for ([_][]const u8{ result.stdout, result.stderr, result.failure, result.skip_reason, result.cleanup_failure }) |part| {
        try frame.writer.writeInt(u32, std.math.cast(u32, part.len) orelse return error.ResultTooLarge, .little);
        try frame.writer.writeAll(part);
    }
    // Only instrumented, joined evaluators send a bitmap.
    if (result.hits.len != 0) try frame.writer.writeInt(u32, @intCast(result.hits.len), .little);
    try sendAll(channel, frame.written());
    if (result.hits.len != 0) {
        try sendAll(channel, result.hits);
        var size: [4]u8 = undefined;
        std.mem.writeInt(u32, &size, std.math.cast(u32, result.child_trace.len) orelse return error.ResultTooLarge, .little);
        try sendAll(channel, &size);
        try sendAll(channel, result.child_trace);
        std.mem.writeInt(u32, &size, std.math.cast(u32, result.branch_counts.len) orelse return error.ResultTooLarge, .little);
        try sendAll(channel, &size);
        if (result.branch_counts.len != 0) {
            var counter_frame: std.Io.Writer.Allocating = .init(gpa);
            defer counter_frame.deinit();
            for (result.branch_counts) |count| try counter_frame.writer.writeInt(u64, count, .little);
            try sendAll(channel, counter_frame.written());
        }
    }
}

fn readResult(arena: std.mem.Allocator, channel: std.c.fd_t, trace_size: usize, child_limit: usize, branch_count: usize, selected_limit: ?usize) !TestResult {
    var head: [18]u8 = undefined;
    try receiveAll(channel, &head);
    var parts: [5][]const u8 = undefined;
    var remaining = selected_limit;
    for (&parts) |*part| {
        var size: [4]u8 = undefined;
        try receiveAll(channel, &size);
        const count = std.mem.readInt(u32, &size, .little);
        if (remaining) |budget| {
            if (count > budget) return error.ResultTooLarge;
            remaining = budget - count;
        }
        const bytes = try arena.alloc(u8, count);
        try receiveAll(channel, bytes);
        part.* = bytes;
    }
    const verdict = std.enums.fromInt(Verdict, head[0]) orelse return error.ChannelClosed;
    const hits: []const u8 = if (trace_size != 0 and verdict != .forced) blk: {
        var size: [4]u8 = undefined;
        try receiveAll(channel, &size);
        if (std.mem.readInt(u32, &size, .little) != trace_size) return error.ChannelClosed;
        const bytes = try arena.alloc(u8, trace_size);
        try receiveAll(channel, bytes);
        break :blk bytes;
    } else "";
    const child_trace: []const u8 = if (trace_size != 0 and verdict != .forced) blk: {
        var size: [4]u8 = undefined;
        try receiveAll(channel, &size);
        const count = std.mem.readInt(u32, &size, .little);
        if (count > child_limit or count > child_wire.max_trace_bytes) return error.ChannelClosed;
        const bytes = try arena.alloc(u8, count);
        try receiveAll(channel, bytes);
        break :blk bytes;
    } else "";
    const branch_counts: []const u64 = if (trace_size != 0 and verdict != .forced) blk: {
        var size: [4]u8 = undefined;
        try receiveAll(channel, &size);
        if (std.mem.readInt(u32, &size, .little) != branch_count) return error.ChannelClosed;
        const counters = try arena.alloc(u64, branch_count);
        const encoded = std.mem.sliceAsBytes(counters);
        try receiveAll(channel, encoded);
        for (counters, 0..) |*count, index|
            count.* = std.mem.readInt(u64, encoded[index * 8 ..][0..8], .little);
        break :blk counters;
    } else &.{};
    return .{
        .verdict = verdict,
        .failure_kind = std.enums.fromInt(zxsh.eval.TestFailureKind, head[17]) orelse return error.ChannelClosed,
        .limit_ns = std.mem.readInt(u64, head[1..9], .little),
        .elapsed_ns = std.mem.readInt(u64, head[9..17], .little),
        .stdout = parts[0],
        .stderr = parts[1],
        .failure = parts[2],
        .skip_reason = parts[3],
        .cleanup_failure = parts[4],
        .hits = hits,
        .child_trace = child_trace,
        .branch_counts = branch_counts,
    };
}

/// `zxsht --zxsht-test-worker FD FILE LIMIT KEEP STOP NOCAPTURE SOURCE_HASH [ID...]` prepares FILE
/// as `zxsht test` does, then runs each test the parent sends on the socket
/// FD and answers with its result, until the parent closes the socket.
fn testWorker(gpa: std.mem.Allocator, arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, args: []const [:0]const u8, owned: bool) !u8 {
    if (args.len < 7) {
        try err.writeAll(usage);
        return 2;
    }
    const channel = std.fmt.parseInt(std.c.fd_t, args[0], 10) catch {
        try err.writeAll(usage);
        return 2;
    };
    if (std.c.fcntl(channel, std.c.F.SETFD, @as(c_int, std.c.FD_CLOEXEC)) < 0) return 2;
    const scratch = if (owned) runner_scratch.receive(arena, io, channel, .worker) catch return 2 else null;
    defer if (scratch) |context| context.close();
    const action: std.posix.Sigaction = .{ .handler = .{ .handler = interruptNative }, .mask = std.posix.sigemptyset(), .flags = 0 };
    std.posix.sigaction(.INT, &action, null);
    std.posix.sigaction(.TERM, &action, null);
    const path = args[1];
    const limit: ?std.Io.Duration = if (std.mem.eql(u8, args[2], "none")) null else .fromNanoseconds(std.fmt.parseInt(i96, args[2], 10) catch return 2);
    const executable = std.process.executablePathAlloc(io, arena) catch "zxsht";
    const exact_ids = try arena.alloc([]const u8, args.len - 7);
    for (exact_ids, args[7..]) |*id, arg| id.* = arg;
    const run: Run = .{
        .gpa = gpa,
        .arena = arena,
        .io = io,
        .out = err,
        .err = err,
        .events = null,
        .executable = executable,
        .env = env,
        .xsh_bin = try interpreterBeside(arena, io, executable),
        .temp_base = "",
        .scratch = scratch,
        .test_limit = limit,
        .keep_temp = std.mem.eql(u8, args[3], "1"),
        .stop_on_refusal = std.mem.eql(u8, args[4], "1"),
        .nocapture = std.mem.eql(u8, args[5], "1"),
        .run_nanos = 0,
        .exact_ids = exact_ids,
    };
    if (std.mem.eql(u8, args[6], selected_worker.mode_marker)) {
        if (!owned or scratch == null or exact_ids.len != 1 or run.keep_temp or run.nocapture) return 2;
        runSelectedWorker(run, path, channel) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return 2,
        };
        return 0;
    }
    const text = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(zxsh.max_source_bytes)) catch return 2;
    const collect = !std.mem.eql(u8, args[6], "none");
    var coverage: zxsh.CoveragePreparation = .{};
    const display = if (std.mem.indexOfScalar(u8, path, '/') == null) try std.fmt.allocPrint(arena, "./{s}", .{path}) else path;
    const cwd = std.process.currentPathAlloc(io, arena) catch ".";
    const module_path = try zxsh.loader.childModulePath(arena, io, cwd, path, env.get("XSH_MODULE_PATH"));
    const program = switch (try prepareTests(run, path, display, text, if (collect) &coverage else null)) {
        .prepared => |script| switch (script) {
            .program => |p| p,
            .rejected => return 2,
        },
        .project_error => return 2,
    };
    var branch_pcs: []const u32 = &.{};
    const mask = if (collect) blk: {
        const plan = coverage.recorder.finish(program.ir.code.len) catch return 2;
        const identity = try Coverage.identity(arena, plan, coverage.loaded orelse return 2);
        if (!std.mem.eql(u8, args[6], &identity)) return 2;
        branch_pcs = try plan.branchPcs(arena);
        if (branch_pcs.len != 0 and plan.code_len > zxsh.coverage_sites.max_sites) return 2;
        break :blk try plan.pcMask(arena);
    } else null;
    while (true) {
        var header: [8]u8 = undefined;
        receiveAll(channel, &header) catch return 0;
        const root = try arena.alloc(u8, std.mem.readInt(u32, header[4..8], .little));
        receiveAll(channel, root) catch return 2;
        const child_path: ?[]const u8 = if (collect) blk: {
            var size: [4]u8 = undefined;
            receiveAll(channel, &size) catch return 2;
            const length = std.mem.readInt(u32, &size, .little);
            if (length > 255) return 2;
            if (length == 0) break :blk null;
            const bytes = try arena.alloc(u8, length);
            receiveAll(channel, bytes) catch return 2;
            break :blk bytes;
        } else null;
        try runAssigned(run, path, program, std.mem.readInt(u32, header[0..4], .little), root, module_path, channel, mask, child_path, branch_pcs, null);
    }
}

/// Runs one test in a supervised thread, as `zxsht test` once did in its own process.
fn runAssigned(run: Run, path: []const u8, program: PreparedProgram, function: u32, temp_root: []const u8, module_path: ?[]const u8, channel: std.c.fd_t, source_mask: ?[]const u8, child_path: ?[]const u8, branch_pcs: []const u32, selected: SelectedExecution) !void {
    if (selected) |proof| {
        if (source_mask != null or child_path != null or branch_pcs.len != 0 or module_path != null or run.keep_temp or run.nocapture or
            proof.plan.selected != function or proof.dispatch.code.ptr != program.ir.code.ptr or proof.dispatch.code.len != program.ir.code.len)
            return error.UnsupportedCoverage;
    }
    const child_directory = if (child_path != null) try std.fs.path.join(run.arena, &.{ temp_root, "coverage-child" }) else null;
    const name = program.ir.functions[function].name;
    const hits: []u8 = if (source_mask) |mask| try run.gpa.alloc(u8, mask.len) else &.{};
    defer if (source_mask != null) run.gpa.free(hits);
    if (source_mask != null) @memset(hits, 0);
    const counted: ?[]u64 = if (branch_pcs.len != 0) try run.gpa.alloc(u64, program.ir.code.len) else null;
    defer if (counted) |counts| run.gpa.free(counts);
    if (counted) |counts| @memset(counts, 0);
    var captured_out: std.Io.Writer.Allocating = .init(run.gpa);
    defer captured_out.deinit();
    var captured_err: std.Io.Writer.Allocating = .init(run.gpa);
    defer captured_err.deinit();
    var stdout = std.Io.File.stdout().writerStreaming(run.io, &.{});
    var stderr = std.Io.File.stderr().writerStreaming(run.io, &.{});
    var failure: std.Io.Writer.Allocating = .init(run.gpa);
    defer failure.deinit();
    var records: std.ArrayList(zxsh.eval.InvocationRecord) = .empty;
    var clock = zxsh.eval.TestClock.init(run.io, run.test_limit);
    clock.supervised = true;
    const started = std.Io.Clock.Timestamp.now(run.io, .awake);
    var failure_kind: zxsh.eval.TestFailureKind = .unclassified;
    var task: TestThread = .{ .arena = run.arena, .program = program.ir, .function = function, .name = name, .host = .{
        .gpa = run.gpa,
        .io = run.io,
        .out = if (run.nocapture) &stdout.interface else &captured_out.writer,
        .err = if (run.nocapture) &stderr.interface else &captured_err.writer,
        .stdout_file = if (run.nocapture) .stdout() else null,
        .stderr_file = if (run.nocapture) .stderr() else null,
        .test_failure = &failure.writer,
        .test_failure_kind = &failure_kind,
        .test_coverage = if (selected) |proof|
            .{ .code = program.ir.code, .bits = proof.dispatch.bits, .selected_dispatch = proof.dispatch }
        else if (source_mask) |mask| .{ .code = program.ir.code, .bits = hits, .source_pc_mask = mask, .source_counts = counted } else null,
        .executable = run.executable,
        .args = &.{},
        .env = run.env,
        .source = program.source,
        .compile_module = zxsh.prepareModule,
        .scripts = .{
            .xsh_bin = run.xsh_bin,
            .test_file = path,
            .temp_root = temp_root,
            .module_path = module_path,
            .coverage_child = if (child_directory) |directory| .{ .path = child_path.?, .directory = directory } else null,
            .runner_scratch = run.scratch,
            .stop_on_refusal = run.stop_on_refusal,
            .records = if (run.keep_temp or run.stop_on_refusal) &records else null,
            .deadline = clock.deadline(),
            .clock = &clock,
        },
    } };
    zxsh.eval.native_supervisor_active.store(true, .release);
    const thread = std.Thread.spawn(.{}, TestThread.run, .{&task}) catch |err| {
        zxsh.eval.native_supervisor_active.store(false, .release);
        return err;
    };
    var canceled_at: ?std.Io.Clock.Timestamp = null;
    while (true) {
        if (zxsh.eval.native_interrupt_signal.load(.acquire) != 0) forwardNativeInterrupt(run.io, &clock);
        if (task.done.load(.acquire)) break;
        if (canceled_at == null and (clock.expired.load(.acquire) or clock.elapsed(run.io))) {
            clock.expired.store(true, .release);
            canceled_at = .now(run.io, .awake);
        }
        if (canceled_at) |at| {
            if (std.Io.Clock.Timestamp.untilNow(at, run.io).raw.nanoseconds >= 6 * std.time.ns_per_s) {
                abandonTest(run, channel, &clock, started);
            }
        }
        // A canceled sleep is retried so the live evaluator is never abandoned.
        run.io.sleep(.fromMilliseconds(20), .awake) catch {
            // The evaluator still owns its arena and must be joined.
            continue;
        };
    }
    thread.join();
    zxsh.eval.native_supervisor_active.store(false, .release);
    if (zxsh.eval.native_interrupt_signal.load(.acquire) != 0) forwardNativeInterrupt(run.io, &clock);
    const evaluated = try task.result.?;
    const outcome: zxsh.eval.TestOutcome = if (clock.expired.load(.acquire)) .{ .timed_out = clock.limit().? } else evaluated;
    const elapsed = elapsedNanos(run.io, started);
    if (run.keep_temp) try zxsh.eval.writeInvocationRecords(run.arena, run.io, temp_root, records.items);
    const branch_counts: []u64 = if (branch_pcs.len != 0) try run.gpa.alloc(u64, branch_pcs.len) else &.{};
    defer if (branch_pcs.len != 0) run.gpa.free(branch_counts);
    for (branch_pcs, branch_counts) |pc, *count| count.* = counted.?[pc];
    var result: TestResult = .{
        .verdict = .passed,
        .elapsed_ns = elapsed,
        .stdout = captured_out.written(),
        .stderr = captured_err.written(),
        .failure = failure.written(),
        .failure_kind = failure_kind,
        .hits = hits,
        .child_trace = if (child_directory) |dir| try readChildTrace(run, dir) else "",
        .branch_counts = branch_counts,
    };
    switch (outcome) {
        .passed => {},
        .failed => result.verdict = .failed,
        .skipped => |reason| {
            result.verdict = .skipped;
            result.skip_reason = reason;
        },
        .timed_out => |limit| {
            result.verdict = .timed_out;
            result.limit_ns = @intCast(limit.nanoseconds);
        },
    }
    if (!run.keep_temp) removeTestDirectory(run.io, temp_root) catch |failure_cause| {
        const detail = fileErrorMessage(failure_cause);
        result.cleanup_failure = try std.fmt.allocPrint(run.arena, "cannot remove native test directory {s}: {s}", .{ temp_root, detail });
    };
    // Preserve the real ordinary verdict even if selected coverage cannot
    // publish a complete receipt. The parent reports this as incomplete.
    try sendResult(run.gpa, channel, result);
    if (selected) |proof| {
        if (result.cleanup_failure.len != 0 or result.stdout.len != 0 or result.stderr.len != 0 or result.failure.len != 0 or
            result.skip_reason.len != 0 or result.hits.len != 0 or result.branch_counts.len != 0 or records.items.len != 0) return;
        proof.plan.validate(proof.dispatch.bits, proof.dispatch.counters, proof.dispatch.invalid.load(.monotonic), result.verdict == .passed, result.child_trace) catch return;
        const header = selected_worker.encodeReceipt(proof.header());
        try sendAll(channel, &header);
        try sendAll(channel, proof.dispatch.bits);
        for (proof.dispatch.counters) |count| {
            var encoded: [8]u8 = undefined;
            std.mem.writeInt(u64, &encoded, count, .little);
            try sendAll(channel, &encoded);
        }
    }
}

fn runSelectedWorker(run: Run, path: []const u8, channel: std.c.fd_t) !void {
    const scope = run.scratch orelse return error.UntrustedScratch;
    const project = try std.process.currentPathAlloc(run.io, run.arena);
    if (!scope.current(run.arena, run.io) or !selectedScopeDisjoint(project, scope.path)) return error.UntrustedScratch;
    var first_memory: std.heap.ArenaAllocator = .init(run.gpa);
    defer first_memory.deinit();
    var final_memory: std.heap.ArenaAllocator = .init(run.gpa);
    defer final_memory.deinit();
    const a = first_memory.allocator();
    const b = final_memory.allocator();
    // Existing sendTest assignment, but the selected singleton never
    // receives a distinct-child path or sends a second assignment.
    var assignment: [8]u8 = undefined;
    try receiveAll(channel, &assignment);
    const function = std.mem.readInt(u32, assignment[0..4], .little);
    const root_len = std.mem.readInt(u32, assignment[4..8], .little);
    if (root_len == 0 or root_len > std.Io.Dir.max_path_bytes) return error.UntrustedScratch;
    const temp_root = try a.alloc(u8, root_len);
    try receiveAll(channel, temp_root);
    if (std.mem.indexOfScalar(u8, temp_root, 0) != null or
        !std.mem.eql(u8, std.fs.path.dirname(temp_root) orelse "", scope.path) or
        !std.mem.startsWith(u8, std.fs.path.basename(temp_root), "xsh-test-")) return error.UntrustedScratch;
    const held_root = try rootfs.confine.open(scope.fd, std.fs.path.basename(temp_root), .dir, 0, true);
    defer _ = std.c.close(held_root);
    const root_file: std.Io.File = .{ .handle = held_root, .flags = .{ .nonblocking = false } };
    var root_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const canonical_len = try root_file.realPath(run.io, &root_buf);
    if (!std.mem.eql(u8, temp_root, root_buf[0..canonical_len])) return error.UntrustedScratch;
    const request = try selectedReceiveRequest(a, channel);
    if (!std.mem.eql(u8, request.id, run.exact_ids[0])) return error.UnsupportedCoverage;
    var quiet: std.Io.Writer.Allocating = .init(run.gpa);
    defer quiet.deinit();
    const first = try selected_worker.prepare(a, run.io, run.env, &quiet.writer, project, request.id);
    try request.matches(first);
    const admitted = try selected_worker.prepare(b, run.io, run.env, &quiet.writer, project, request.id);
    try request.matches(admitted);
    if (first.program.ir.code.ptr == admitted.program.ir.code.ptr or quiet.written().len != 0 or function != admitted.plan.selected or
        !std.mem.eql(u8, admitted.path, try std.fs.path.resolve(a, &.{ project, path })) or
        !scope.current(run.arena, run.io)) return error.UnsupportedCoverage;
    try selected_worker.receiptBudget(admitted.plan);
    const hits = try b.alloc(u8, admitted.plan.bytes());
    @memset(hits, 0);
    const counts = try b.alloc(u64, admitted.plan.code_len);
    @memset(counts, 0);
    var invalid: std.atomic.Value(bool) = .init(false);
    var proof: selected_worker.Execution = .{
        .request = request, .plan = admitted.plan,
        .dispatch = .{ .code = admitted.program.ir.code, .bits = hits, .counters = counts, .invalid = &invalid },
    };
    var execution = run;
    execution.arena = b;
    try runAssigned(execution, path, admitted.program, function, temp_root, null, channel, null, null, &.{}, &proof);
}

fn selectedReceiveRequest(arena: std.mem.Allocator, channel: std.c.fd_t) !SelectedRequest {
    var header: [selected_worker.request_header_bytes]u8 = undefined;
    try receiveAll(channel, &header);
    const sizes = try selected_worker.requestSizes(&header);
    const id = try arena.alloc(u8, sizes.id);
    const manifest = try arena.alloc(u8, sizes.manifest);
    try receiveAll(channel, id);
    try receiveAll(channel, manifest);
    const request = try selected_worker.decodeRequest(&header, id, manifest);
    try selectedProofEnd(channel);
    return request;
}

// The following entry point is available only in a deliberately selected
// native unit test. It starts an independent worker thread with an actual
// private socket; that worker calls the same runAssigned supervisor and
// nested TestThread/eval.runTest used by the ordinary process worker.
const SelectedProofTask = if (builtin.is_test) struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    root: []const u8,
    temp_root: []const u8,
    channel: std.c.fd_t,
    result: ?(anyerror!void) = null,

    fn run(task: *@This()) void {
        defer _ = std.c.close(task.channel);
        task.result = task.execute();
    }

    fn execute(task: *@This()) !void {
        var first_memory: std.heap.ArenaAllocator = .init(task.gpa);
        defer first_memory.deinit();
        var final_memory: std.heap.ArenaAllocator = .init(task.gpa);
        defer final_memory.deinit();
        const a = first_memory.allocator();
        const b = final_memory.allocator();
        var env: std.process.Environ.Map = .init(task.gpa);
        defer env.deinit();
        var discarded: std.Io.Writer.Allocating = .init(task.gpa);
        defer discarded.deinit();
        const request = try selectedReceiveRequest(a, task.channel);
        const id = request.id;
        // Two fresh worker-owned preparations on actual discovered source.
        // Revalidate immediately before using the second code image.
        const first = try selected_worker.prepare(a, task.io, &env, &discarded.writer, task.root, id);
        try request.matches(first);
        const admitted = try selected_worker.prepare(b, task.io, &env, &discarded.writer, task.root, id);
        try request.matches(admitted);
        if (first.program.ir.code.ptr == admitted.program.ir.code.ptr or discarded.written().len != 0) return error.UnsupportedCoverage;
        try selected_worker.receiptBudget(admitted.plan);
        const hits = try b.alloc(u8, admitted.plan.bytes());
        @memset(hits, 0);
        const counts = try b.alloc(u64, admitted.plan.code_len);
        @memset(counts, 0);
        var invalid: std.atomic.Value(bool) = .init(false);
        var proof: selected_worker.Execution = .{
            .request = request, .plan = admitted.plan,
            .dispatch = .{ .code = admitted.program.ir.code, .bits = hits, .counters = counts, .invalid = &invalid },
        };
        const worker_run: Run = .{
            .gpa = task.gpa, .arena = b, .io = task.io, .out = &discarded.writer, .err = &discarded.writer,
            .events = null, .executable = "selected-worker-proof", .env = &env, .xsh_bin = "selected-worker-proof",
            .temp_base = task.temp_root, .test_limit = default_test_limit, .keep_temp = false,
            .stop_on_refusal = true, .run_nanos = 0, .exact_ids = &.{id},
        };
        try runAssigned(worker_run, admitted.path, admitted.program, admitted.plan.selected, task.temp_root, null, task.channel, null, null, &.{}, &proof);
    }
} else struct {};

test "selected worker result rejects an over-budget normal verdict field" {
    const t = std.testing;
    var pair: [2]std.c.fd_t = undefined;
    if (process.descriptors.socketPair(std.c.AF.UNIX, std.c.SOCK.STREAM, 0, &pair) != .SUCCESS) return error.SystemResources;
    defer {
        for (pair) |fd| _ = std.c.close(fd);
    }
    var header: [22]u8 = @splat(0);
    header[0] = @intFromEnum(Verdict.failed);
    std.mem.writeInt(u32, header[18..22], std.math.maxInt(u32), .little);
    try sendAll(pair[0], &header);
    if (std.c.shutdown(pair[0], std.c.SHUT.WR) != 0) return error.ChannelClosed;
    var arena_state: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena_state.deinit();
    try t.expectError(error.ResultTooLarge, readResult(arena_state.allocator(), pair[1], 0, 0, 0, selected_worker.max_receipt_bytes));
}

fn selectedProofEnd(channel: std.c.fd_t) !void {
    var byte: [1]u8 = undefined;
    while (true) {
        const n = std.c.read(channel, &byte, 1);
        if (n == 0) return;
        if (n < 0 and std.c.errno(n) == .INTR) continue;
        return error.UnsupportedCoverage;
    }
}

pub const SelectedProofReceipt = selected_worker.Receipt;

pub const SelectedRequestControl = enum { ordinary, truncate, trailing };

pub fn selectedWorkerUnitProof(gpa: std.mem.Allocator, arena: std.mem.Allocator, io: std.Io, root: []const u8, expected: SelectedRequest, plan: @import("coverage_leaf_admission.zig").Plan, control: SelectedRequestControl) !SelectedProofReceipt {
    if (!builtin.is_test) @compileError("selected worker proof is native test-only");
    // Create only an exclusive, empty child beneath the actual private test
    // fixture. The caller cannot choose an arbitrary deletion target.
    const cwd = std.Io.Dir.cwd();
    const root_path = try cwd.realPathFileAlloc(io, root, arena);
    const root_status = try cwd.statFile(io, root, .{ .follow_symlinks = false });
    if (!std.mem.eql(u8, root, root_path) or root_status.kind != .directory or root_status.permissions.toMode() & 0o777 != 0o700)
        return error.UnsupportedCoverage;
    const temp_root = try std.fs.path.join(arena, &.{ root, "selected-worker-empty" });
    try cwd.createDir(io, temp_root, .fromMode(0o700));
    const result = selectedWorkerUnitExchange(gpa, arena, io, root, temp_root, expected, plan, control);
    cwd.deleteDir(io, temp_root) catch |failure| switch (failure) {
        error.FileNotFound => {},
        else => return failure,
    };
    return result;
}

fn selectedWorkerUnitExchange(gpa: std.mem.Allocator, arena: std.mem.Allocator, io: std.Io, root: []const u8, temp_root: []const u8, expected: SelectedRequest, plan: @import("coverage_leaf_admission.zig").Plan, control: SelectedRequestControl) !SelectedProofReceipt {
    var pair: [2]std.c.fd_t = undefined;
    if (process.descriptors.socketPair(std.c.AF.UNIX, std.c.SOCK.STREAM, 0, &pair) != .SUCCESS) return error.SystemResources;
    defer _ = std.c.close(pair[0]);
    // Inactivity on either proof socket is a failure, not an unbounded read
    // or write. This does not change the normal worker test deadline.
    // A live thread still owns its arena until join; the outer proof process
    // timeout is the final bound on parser/evaluator/join hangs.
    setSelectedSocketInactivity(&pair) catch |failure| {
        _ = std.c.close(pair[1]);
        return failure;
    };
    var task: SelectedProofTask = .{ .gpa = gpa, .io = io, .root = root, .temp_root = temp_root, .channel = pair[1] };
    const thread = std.Thread.spawn(.{}, SelectedProofTask.run, .{&task}) catch |err| {
        _ = std.c.close(pair[1]);
        return err;
    };
    var joined = false;
    defer if (!joined) {
        _ = std.c.shutdown(pair[0], std.c.SHUT.RDWR);
        thread.join();
    };
    // Parent owns one endpoint; worker exclusively owns the other until
    // close. All reception errors unblock the worker via shutdown + join.
    selectedProofSend(pair[0], expected, control) catch |failure| {
        _ = std.c.shutdown(pair[0], std.c.SHUT.RDWR);
        thread.join();
        joined = true;
        if (task.result) |worker| worker catch |cause| return cause;
        return failure;
    };
    const receipt = selectedProofReceive(arena, pair[0], expected, plan);
    if (receipt) |accepted| {
        try selectedProofEnd(pair[0]);
        thread.join();
        joined = true;
        try (task.result orelse return error.UnsupportedCoverage);
        return accepted;
    } else |failure| {
        _ = std.c.shutdown(pair[0], std.c.SHUT.RDWR);
        thread.join();
        joined = true;
        if (task.result) |worker| worker catch |cause| return cause;
        return failure;
    }
}

fn setSelectedSocketInactivity(pair: *const [2]std.c.fd_t) !void {
    const inactivity: std.c.timeval = .{ .sec = 30, .usec = 0 };
    for (pair) |fd| {
        if (std.c.setsockopt(fd, std.c.SOL.SOCKET, std.c.SO.RCVTIMEO, std.mem.asBytes(&inactivity), @sizeOf(std.c.timeval)) != 0 or
            std.c.setsockopt(fd, std.c.SOL.SOCKET, std.c.SO.SNDTIMEO, std.mem.asBytes(&inactivity), @sizeOf(std.c.timeval)) != 0)
            return error.SystemResources;
    }
}

fn selectedProofSend(channel: std.c.fd_t, expected: SelectedRequest, control: SelectedRequestControl) !void {
    const header = try selected_worker.encodeRequest(expected);
    if (control == .truncate) {
        try sendAll(channel, header[0 .. header.len - 1]);
    } else {
        try sendAll(channel, &header);
        try sendAll(channel, expected.id);
        try sendAll(channel, expected.manifest);
        if (control == .trailing) try sendAll(channel, &.{1});
    }
    if (std.c.shutdown(channel, std.c.SHUT.WR) != 0) return error.ChannelClosed;
}

fn selectedProofReceive(arena: std.mem.Allocator, channel: std.c.fd_t, request: SelectedRequest, plan: @import("coverage_leaf_admission.zig").Plan) !SelectedProofReceipt {
    const result = try readResult(arena, channel, 0, 0, 0, selected_worker.max_receipt_bytes);
    if (result.verdict != .passed or result.limit_ns != 0 or result.failure_kind != .unclassified or
        result.stdout.len != 0 or result.stderr.len != 0 or result.failure.len != 0 or result.skip_reason.len != 0 or
        result.cleanup_failure.len != 0) return error.UnsupportedCoverage;
    return readSelectedRaw(arena, channel, request, plan);
}

fn readSelectedRaw(arena: std.mem.Allocator, channel: std.c.fd_t, request: SelectedRequest, plan: @import("coverage_leaf_admission.zig").Plan) !SelectedProofReceipt {
    var header_bytes: [selected_worker.receipt_header_bytes]u8 = undefined;
    try receiveAll(channel, &header_bytes);
    const header = try selected_worker.decodeReceipt(&header_bytes);
    var session: selected_worker.Session = .{ .request = request, .plan = plan };
    try session.checkHeader(header); // bounded exact lengths before any allocation
    const bits = try arena.alloc(u8, header.bits);
    try receiveAll(channel, bits);
    const counts = try arena.alloc(u64, header.counters);
    for (counts) |*count| {
        var encoded: [8]u8 = undefined;
        try receiveAll(channel, &encoded);
        count.* = std.mem.readInt(u64, &encoded, .little);
    }
    try session.finish(header, bits, counts, true, "", "");
    return .{ .header = header, .bits = bits, .counters = counts };
}

/// A single direct child publishes one bounded file after execution. Read
/// before deleting the test root; missing, extra, foreign or invalid receipts
/// remain incomplete coverage rather than changing the test's true verdict.
fn readChildTrace(run: Run, path: []const u8) ![]const u8 {
    var dir = std.Io.Dir.cwd().openDir(run.io, path, .{ .iterate = true, .follow_symlinks = false }) catch return "";
    defer dir.close(run.io);
    var iterator = dir.iterate();
    const entry = (iterator.next(run.io) catch return "") orelse return "";
    if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".jsonl")) return "";
    const name = try run.arena.dupe(u8, entry.name);
    if ((iterator.next(run.io) catch return "") != null) return "";
    return dir.readFileAlloc(run.io, name, run.arena, .limited(child_wire.max_trace_bytes)) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        else => "",
    };
}

fn removeTestDirectory(io: std.Io, root: []const u8) !void {
    const cwd = std.Io.Dir.cwd();
    // deleteTree would silently unlink a replacement regular file. As in
    // remove_dir_all, accept a symlink but never follow it into another tree.
    const stat = cwd.statFile(io, root, .{ .follow_symlinks = false }) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    if (stat.kind != .directory and stat.kind != .sym_link) return error.NotDir;
    cwd.deleteTree(io, root) catch |err| switch (err) {
        error.AccessDenied, error.PermissionDenied, error.NameTooLong, error.ProcessFdQuotaExceeded => {
            if (stat.kind != .directory) return err;
            @import("temp_root.zig").removeTestRoot(std.heap.page_allocator, root) catch |failure| switch (failure) {
                error.Os => return err,
                else => return failure,
            };
        },
        else => return err,
    };
}

/// An evaluator blocked inside an OS operation cannot be joined safely. Once
/// both cancellation grace periods have elapsed, report the timeout and end
/// the worker without freeing memory still owned by that evaluator.
fn abandonTest(run: Run, channel: std.c.fd_t, clock: *zxsh.eval.TestClock, started: std.Io.Clock.Timestamp) noreturn {
    clock.stopWorkerGroups();
    const group = clock.owned_group.load(.acquire);
    if (group > 0) _ = std.c.kill(-group, .KILL);
    // A failed report must still end the worker. The parent removes the
    // test root, if requested, only after this process has ended.
    sendResult(std.heap.page_allocator, channel, .{
        .verdict = .forced,
        .limit_ns = @intCast(clock.limit().?.nanoseconds),
        .elapsed_ns = elapsedNanos(run.io, started),
    }) catch |e| std.log.err("cannot report forced timeout: {s}", .{@errorName(e)});
    std.c._exit(1);
}

const NativeFile = struct {
    path: []const u8,
    prepared: zxsh.ScriptPreparation,
    coverage: ?*zxsh.CoveragePreparation = null,
    selected: []const Selected = &.{},

    fn invalid(self: NativeFile) bool {
        return self.prepared == .prepared and self.prepared.prepared == .rejected and !self.prepared.prepared.rejected.hasUnsupported();
    }
};

/// Invalid selected files stand in for their diagnostic, including a filter
/// matching one of their declared test names.
fn selectedInvalidFile(arena: std.mem.Allocator, path: []const u8, source: []const u8, filters: []const []const u8, exact: bool) !bool {
    if (matchesFilters(filters, exact, try test_identity.display(arena, path))) return true;
    for (try test_select.declaredTests(arena, path, source)) |declaration| {
        if (declaration.kind == .helper and !std.mem.startsWith(u8, declaration.name, "test_")) continue;
        if (matchesFilters(filters, exact, try test_identity.identifier(arena, path, declaration.name))) return true;
    }
    return false;
}

fn matchesTestFilter(run: Run, id: []const u8) bool {
    return matchesFilters(run.filters, run.exact_filter, id);
}

fn matchesFilters(filters: []const []const u8, exact: bool, id: []const u8) bool {
    return filters.len == 0 or for (filters) |filter| {
        if (if (exact) std.mem.eql(u8, id, filter) else std.mem.indexOf(u8, id, filter) != null) break true;
    } else false;
}

fn entryTest(function: zxsh.ir.Function) bool {
    return function.kind == .@"test" and std.mem.indexOfScalar(u8, function.name, '.') == null;
}

fn prepareProjectTests(run: Run, paths: []const []const u8, files: *std.ArrayList(NativeFile), totals: *Totals, progress: bool) !?u8 {
    const matched = try run.arena.alloc(bool, run.filters.len);
    @memset(matched, false);
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var duplicate: ?[]const u8 = null;
    var rejected = false;
    var last_update: std.Io.Clock.Timestamp = .now(run.io, .awake);
    for (paths, 0..) |path, checked| {
        if (progress) try checkedTests(run.io, run.err, &last_update, checked, paths.len);
        if (zxsh.eval.native_interrupt_signal.load(.acquire) != 0) forwardNativeInterrupt(run.io, null);
        const shown = try test_identity.display(run.arena, path);
        if (run.exact_filter) {
            for (run.filters) |filter| {
                if (test_identity.inFile(filter, shown)) break;
            } else continue;
        }
        var file = (try readTestFile(run, path, totals)) orelse continue;
        if (file.prepared == .prepared and file.prepared.prepared == .program) {
            file.selected = try selectTests(run, path, file.prepared.prepared.program.ir);
            if (file.selected.len == 0) continue;
        }
        if (file.selected.len == 0) {
            rejected = true;
            if (file.invalid()) try test_identity.recordDiscovered(run.arena, &seen, &duplicate, shown);
            if (run.exact_filter) for (run.filters, matched) |filter, *found| {
                if (test_identity.inFile(filter, shown)) found.* = true;
            };
        } else {
            for (file.selected) |selection| {
                try test_identity.recordDiscovered(run.arena, &seen, &duplicate, selection.id);
                for (run.filters, matched) |filter, *found| {
                    if (if (run.exact_filter) std.mem.eql(u8, selection.id, filter) else std.mem.indexOf(u8, selection.id, filter) != null) found.* = true;
                }
            }
        }
        try files.append(run.arena, file);
    }
    if (progress) try checkedTests(run.io, run.err, &last_update, paths.len, paths.len);
    if (run.exact_filter or (!rejected and totals.rejected_files == 0)) for (run.filters, matched) |filter, found| {
        if (!found) {
            try run.err.print("xsht: no native tests matched {s}filter: {s}\n", .{ if (run.exact_filter) "exact " else "", filter });
            return 2;
        }
    };
    if (duplicate) |id| {
        try run.err.print("xsht: duplicate discovered test ID: {s}\n", .{id});
        return 2;
    }
    return null;
}

fn readTestFile(run: Run, path: []const u8, totals: *Totals) !?NativeFile {
    const text = std.Io.Dir.cwd().readFileAlloc(run.io, path, run.arena, .limited(zxsh.max_source_bytes)) catch |e| {
        try run.err.print("zxsht: cannot read {s}: {s}\n", .{ path, @errorName(e) });
        totals.rejected_files += 1;
        try event(run.events, .{ .event = "file_rejected", .file = path, .reason = "unreadable" });
        return null;
    };
    if (!std.unicode.utf8ValidateSlice(text)) {
        try run.err.print("zxsht: {s} is not valid UTF-8\n", .{path});
        totals.rejected_files += 1;
        try event(run.events, .{ .event = "file_rejected", .file = path, .reason = "invalid-utf8" });
        return null;
    }
    if (!try selectedInvalidFile(run.arena, path, text, run.filters, run.exact_filter)) return null;
    const display = if (std.mem.indexOfScalar(u8, path, '/') == null) try std.fmt.allocPrint(run.arena, "./{s}", .{path}) else path;
    const coverage = if (run.coverage != null) blk: {
        const preparation = try run.arena.create(zxsh.CoveragePreparation);
        preparation.* = .{};
        break :blk preparation;
    } else null;
    const prepared = prepareTests(run, path, display, text, coverage) catch |e| switch (e) {
        error.VerificationFailed => {
            try run.err.print("zxsht: internal error: {s} failed verification\n", .{path});
            totals.rejected_files += 1;
            try event(run.events, .{ .event = "file_rejected", .file = path, .reason = "internal" });
            return null;
        },
        else => |other| return other,
    };
    return .{ .path = path, .prepared = prepared, .coverage = coverage };
}

fn reportRejectedFile(run: Run, file: NativeFile, totals: *Totals) !void {
    const path = try test_identity.display(run.arena, file.path);
    const script = switch (file.prepared) {
        .project_error => |message| {
            try run.err.print("xsht: {s}\n", .{message});
            totals.rejected_files += 1;
            try event(run.events, .{ .event = "file_rejected", .file = path, .reason = "project-config" });
            return;
        },
        .prepared => |script| script,
    };
    switch (script) {
        .rejected => |r| {
            if (r.hasUnsupported()) {
                try zxsh.diag.renderAll(run.err, r.source, r.diagnostics);
                totals.rejected_files += 1;
                try event(run.events, .{ .event = "file_rejected", .file = path, .reason = "unsupported" });
                return;
            }
            var message: std.Io.Writer.Allocating = .init(run.arena);
            try zxsh.diag.renderAll(&message.writer, r.source, r.diagnostics);
            if (run.exact_ids.len != 0) {
                try run.err.print("xsht: invalid selected native test module {s}:\n{s}\n", .{ path, message.written() });
                totals.invalid_selection = true;
                return;
            }
            totals.failed += 1;
            try totals.failures.append(run.arena, .{ .id = path, .message = message.written() });
            try run.out.print("{s} ... FAILED\n", .{path});
            if (run.ledger) |ledger| {
                try ledger.start(path, 0);
                try ledger.finish(path, .failed, 0, message.written(), null, null);
            }
        },
        .program => unreachable,
    }
}

/// Prepares the whole file, as XSH checks it, unless zxsh refuses part of it
/// and `--exact-id` names tests in it: then only the named tests are prepared.
fn prepareTests(run: Run, path: []const u8, display: []const u8, text: []const u8, coverage: ?*zxsh.CoveragePreparation) !zxsh.ScriptPreparation {
    if (coverage) |preparation| return zxsh.prepareTestCoverage(run.arena, run.io, run.env, display, text, preparation);
    const whole = try zxsh.prepareScript(run.arena, run.io, run.env, display, text, .tests);
    if (run.exact_ids.len == 0) return whole;
    switch (whole) {
        .prepared => |prepared| switch (prepared) {
            .rejected => |r| if (!r.hasUnsupported()) return whole,
            .program => return whole,
        },
        .project_error => return whole,
    }
    return zxsh.prepareScript(run.arena, run.io, run.env, display, try selectedText(run, path, text), .tests);
}

fn exactSelected(ids: []const []const u8, id: []const u8) bool {
    for (ids) |selected| if (std.mem.eql(u8, selected, id)) return true;
    return false;
}

fn selectedText(run: Run, path: []const u8, text: []const u8) ![]const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    const shown = try test_identity.display(run.arena, path);
    for (run.exact_ids) |id| {
        const parts = test_select.split(id) orelse continue;
        if (std.mem.eql(u8, parts.file, shown)) try names.append(run.arena, parts.name);
    }
    return test_select.withOnly(run.arena, text, try test_select.declaredTests(run.arena, path, text), names.items);
}

/// The supervisor owns the inventory and emits one terminal event per selection,
/// including cases that fail-fast left unstarted.
const Ledger = struct {
    const State = enum { pending, running, finished };
    const Terminal = enum { passed, failed, skipped, timed_out, not_executed };
    const Reason = struct {
        kind: enum { test_skip, test_failure, timeout, not_admitted },
        failure_kind: ?zxsh.eval.TestFailureKind,
        detail: []const u8,
        limit: ?[]const u8,

        pub fn jsonStringify(self: Reason, writer: *std.json.Stringify) std.json.Stringify.Error!void {
            if (self.limit) |limit| return writer.write(.{ .kind = self.kind, .detail = self.detail, .limit = limit });
            if (self.failure_kind) |kind| return writer.write(.{ .kind = self.kind, .detail = self.detail, .failure_kind = kind });
            try writer.write(.{ .kind = self.kind, .detail = self.detail });
        }
    };
    const Counts = struct {
        passed: usize = 0,
        failed: usize = 0,
        skipped: usize = 0,
        timed_out: usize = 0,
        cancelled: usize = 0,
        not_executed: usize = 0,
    };

    sink: *std.Io.File.Writer,
    io: std.Io,
    started: std.Io.Clock.Timestamp,
    run_id: []const u8,
    cases: std.StringArrayHashMapUnmanaged(State) = .empty,
    counts: Counts = .{},

    fn select(self: *Ledger, run: Run, id: []const u8) !bool {
        const entry = try self.cases.getOrPut(run.arena, id);
        if (entry.found_existing) {
            try run.err.print("xsht: duplicate discovered test ID: {s}\n", .{id});
            return false;
        }
        entry.value_ptr.* = .pending;
        return true;
    }

    fn begin(self: *Ledger, jobs: ?usize) !void {
        self.cases.sort(KeyOrder{ .keys = self.cases.keys() });
        try event(self.sink, .{
            .schema = 1, .run_id = self.run_id, .event = "run_started",
            .selected = self.cases.keys(), .workers = testJobs(jobs, self.cases.count()),
        });
    }

    fn start(self: *Ledger, id: []const u8, worker: usize) !void {
        const state = self.cases.getPtr(id).?;
        std.debug.assert(state.* == .pending);
        try event(self.sink, .{
            .schema = 1, .run_id = self.run_id, .event = "case_started",
            .case_id = id, .worker = worker, .start_offset_ns = elapsedNanos(self.io, self.started),
        });
        state.* = .running;
    }

    fn finish(self: *Ledger, id: []const u8, outcome: Terminal, duration: u64, detail: ?[]const u8, limit: ?[]const u8, failure_kind: ?zxsh.eval.TestFailureKind) !void {
        const state = self.cases.getPtr(id).?;
        std.debug.assert(if (outcome == .not_executed) state.* == .pending else state.* == .running);
        const reason: ?Reason = if (detail) |text| .{
            .kind = switch (outcome) {
                .passed => unreachable,
                .skipped => .test_skip,
                .failed => .test_failure,
                .timed_out => .timeout,
                .not_executed => .not_admitted,
            },
            .detail = text,
            .limit = limit,
            .failure_kind = failure_kind,
        } else null;
        try event(self.sink, .{
            .schema = 1, .run_id = self.run_id, .event = "case_finished",
            .case_id = id, .outcome = @tagName(outcome), .duration_ns = duration,
            .reason = reason,
        });
        state.* = .finished;
        switch (outcome) {
            inline else => |terminal| @field(self.counts, @tagName(terminal)) += 1,
        }
    }

    fn end(self: *Ledger, arena: std.mem.Allocator, status: u8, cleanup: ?[]const u8, coverage: ?[]const u8, case_failed: bool) !void {
        for (self.cases.keys(), self.cases.values()) |id, state| switch (state) {
            .pending => try self.finish(id, .not_executed, 0, if (cleanup != null) "worker cleanup failed" else "stopped after the first failure", null, null),
            .running => return error.MissingTestResult,
            .finished => {},
        };
        const Summary = struct { kind: enum { cleanup_failure, coverage_failure }, detail: []const u8 };
        const reason: ?Summary = if (cleanup) |message|
            if (coverage) |other|
                if (case_failed)
                    .{ .kind = .cleanup_failure, .detail = try std.fmt.allocPrint(arena, "{s}; coverage failure: {s}", .{ message, other }) }
                else
                    .{ .kind = .coverage_failure, .detail = try std.fmt.allocPrint(arena, "{s}; cleanup failure: {s}", .{ other, message }) }
            else
                .{ .kind = .cleanup_failure, .detail = message }
        else if (coverage) |message|
            .{ .kind = .coverage_failure, .detail = message }
        else null;
        try event(self.sink, .{
            .schema = 1, .run_id = self.run_id, .event = "run_finished",
            .status = status, .reason = reason,
            .counts = self.counts,
            .selected = self.cases.count(), .completed = self.cases.count(),
            .duration_ns = elapsedNanos(self.io, self.started),
        });
    }
};

fn event(sink: ?*std.Io.File.Writer, value: anytype) error{EventWriteFailed}!void {
    const file = sink orelse return;
    const w = &file.interface;
    std.json.Stringify.value(value, .{}, w) catch return error.EventWriteFailed;
    w.writeByte('\n') catch return error.EventWriteFailed;
    w.flush() catch return error.EventWriteFailed;
}

fn comparisonFailure(err: *std.Io.Writer, message: []const u8) !u8 {
    try err.print("xsht: interface qualification failed: {s}\n", .{message});
    return 2;
}

fn comparisonPath(arena: std.mem.Allocator, io: std.Io, path: []const u8, err: *std.Io.Writer) !?[]const u8 {
    return std.Io.Dir.cwd().realPathFileAlloc(io, path, arena) catch |failure| {
        if (failure == error.FileNotFound or failure == error.NotDir) {
            const reason = if (failure == error.FileNotFound) "No such file or directory (os error 2)" else "Not a directory (os error 20)";
            _ = try comparisonFailure(err, try std.fmt.allocPrint(arena, "{s}: {s}", .{ path, reason }));
            return null;
        }
        return failure;
    };
}

fn insideRoot(root: []const u8, path: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, root, "/")) return if (path.len > 1 and path[0] == '/') path[1..] else null;
    if (path.len <= root.len or path[root.len] != '/' or !std.mem.startsWith(u8, path, root)) return null;
    return path[root.len + 1 ..];
}

/// Qualification compares the checked callable contract, not whether a
/// physical entry has prose documentation. For the restricted single-entry
/// surface only, re-check a doc-only rejection with the ordinary lint
/// preparation purpose, which still checks semantics, lowers and verifies.
/// Never erase a real checker/lower failure or an unmeasured imported file.
fn comparisonPreparation(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, path: []const u8, text: []const u8, single_entry: bool) !zxsh.ScriptPreparation {
    const checked = try zxsh.prepareScript(arena, io, env, path, text, .check);
    if (!single_entry or checked != .prepared or checked.prepared != .rejected) return checked;
    const findings = checked.prepared.rejected.diagnostics;
    if (findings.len == 0) return checked;
    for (findings) |finding| {
        if (!std.mem.eql(u8, finding.code, "check.missing-module-doc") and !std.mem.eql(u8, finding.code, "check.missing-public-doc"))
            return checked;
    }
    const qualified = try zxsh.prepareScript(arena, io, env, path, text, .lint);
    if (qualified != .prepared or qualified.prepared != .program or qualified.prepared.program.source.files.len != 1) return checked;
    for (qualified.prepared.program.notes) |note| {
        if (std.mem.eql(u8, note.code, "check.reveal-type")) return checked;
    }
    return qualified;
}

fn compareQualification(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, out: *std.Io.Writer, err: *std.Io.Writer, original_arg: []const u8, candidate_arg: []const u8, paths: []const []const u8) !u8 {
    const original = (try comparisonPath(arena, io, original_arg, err)) orelse return 2;
    const candidate = (try comparisonPath(arena, io, candidate_arg, err)) orelse return 2;
    const cwd = std.Io.Dir.cwd();
    const original_stat = try cwd.statFile(io, original, .{});
    const candidate_stat = try cwd.statFile(io, candidate, .{});
    if (original_stat.kind != .directory or candidate_stat.kind != .directory) {
        return comparisonFailure(err, "original and candidate roots must be directories");
    }
    const candidate_dir = try cwd.openDir(io, candidate, .{ .iterate = true });
    defer candidate_dir.close(io);
    var walker = try candidate_dir.walkSelectively(arena);
    defer {
        while (walker.stack.items.len != 0) walker.leave(io);
        walker.deinit();
    }
    var candidate_files: std.ArrayList([]const u8) = .empty;
    while (try walker.next(io)) |entry| {
        const excluded = for ([_][]const u8{ ".git", ".work", "target", "node_modules" }) |component| {
            if (std.mem.eql(u8, component, entry.basename)) break true;
        } else false;
        if (excluded) continue;
        if (entry.kind == .directory) try walker.enter(io, entry);
        if (entry.kind == .file and std.mem.eql(u8, std.fs.path.extension(entry.basename), ".xsh")) {
            try candidate_files.append(arena, try arena.dupe(u8, entry.path));
        }
    }
    std.mem.sort([]const u8, candidate_files.items, {}, pathLessThan);
    var overlays: std.StringHashMapUnmanaged(void) = .empty;
    var changed_sources: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (candidate_files.items) |relative| {
        const mapped = try std.fs.path.join(arena, &.{ original, relative });
        const resolved = (try comparisonPath(arena, io, mapped, err)) orelse return 2;
        if (insideRoot(original, resolved) == null or (try cwd.statFile(io, resolved, .{})).kind != .file) {
            return comparisonFailure(err, try std.fmt.allocPrint(arena, "{s} must be a file inside {s}", .{ resolved, original }));
        }
        if ((try overlays.getOrPut(arena, resolved)).found_existing) {
            return comparisonFailure(err, try std.fmt.allocPrint(arena, "multiple candidate sources map to {s}", .{resolved}));
        }
        const new = try candidate_dir.readFileAlloc(io, relative, arena, .limited(zxsh.max_source_bytes));
        const old = try cwd.readFileAlloc(io, resolved, arena, .limited(zxsh.max_source_bytes));
        if (!std.mem.eql(u8, old, new)) try changed_sources.put(arena, resolved, new);
    }
    const changed_message = "qualification of changed checked bodies is not supported by zxsh yet";
    const working_dir = try std.process.currentPathAlloc(io, arena);
    const spelling = try std.fs.path.resolveAlloc(arena, &.{ working_dir, candidate_arg });
    var entries: std.StringHashMapUnmanaged(void) = .empty;
    var files: std.StringHashMapUnmanaged(void) = .empty;
    var callables: usize = 0;
    var cli_entries: usize = 0;
    var qualified_changed = false;
    var failures: std.Io.Writer.Allocating = .init(arena);
    for (paths) |path| {
        const absolute = try std.fs.path.resolveAlloc(arena, &.{ working_dir, path });
        const relative = insideRoot(spelling, absolute) orelse insideRoot(candidate, absolute) orelse
            return comparisonFailure(err, try std.fmt.allocPrint(arena, "{s} must be an entry inside {s}", .{ absolute, candidate }));
        const mapped = try std.fs.path.join(arena, &.{ original, relative });
        const original_entry = (try comparisonPath(arena, io, mapped, err)) orelse return 2;
        const candidate_entry = (try comparisonPath(arena, io, absolute, err)) orelse return 2;
        const old_relative = insideRoot(original, original_entry) orelse
            return comparisonFailure(err, try std.fmt.allocPrint(arena, "{s} must be a file inside {s}", .{ original_entry, original }));
        const new_relative = insideRoot(candidate, candidate_entry) orelse
            return comparisonFailure(err, try std.fmt.allocPrint(arena, "{s} must be a file inside {s}", .{ candidate_entry, candidate }));
        if (!std.mem.eql(u8, old_relative, new_relative)) {
            return comparisonFailure(err, try std.fmt.allocPrint(arena, "{s}: candidate entry resolution differs from the corresponding original entry", .{absolute}));
        }
        if ((try entries.getOrPut(arena, original_entry)).found_existing) continue;
        const text = try cwd.readFileAlloc(io, original_entry, arena, .limited(zxsh.max_source_bytes));
        const single_entry = paths.len == 1 and candidate_files.items.len == 1;
        const loaded = try comparisonPreparation(arena, io, env, original_entry, text, single_entry);
        const source = switch (loaded) {
            .project_error => |message| return comparisonFailure(err, message),
            .prepared => |prepared| switch (prepared) {
                .program => |program| program.source,
                .rejected => return refuse(io, env, err, "qualification requires checked declarations supported by zxsh"),
            },
        };
        if (changed_sources.count() != 0) {
            const candidate_text = try cwd.readFileAlloc(io, candidate_entry, arena, .limited(zxsh.max_source_bytes));
            const checked = try comparisonPreparation(arena, io, env, candidate_entry, candidate_text, single_entry);
            const candidate_source = switch (checked) {
                .project_error => |message| return comparisonFailure(err, message),
                .prepared => |prepared| switch (prepared) {
                    .program => |program| program.source,
                    .rejected => return refuse(io, env, err, changed_message),
                },
            };
            try compareExportedTypeNames(arena, &failures, old_relative, original, source, candidate, candidate_source);
            // Only a single paired physical entry with no imports or other
            // candidate sources can use this restricted scalar proof.
            if (single_entry) {
                const scalar_compare = @import("xsht_compare_scalar.zig");
                if (try scalar_compare.compare(arena, source, candidate_source)) |comparison| {
                    try scalar_compare.renderFailures(comparison, &failures, old_relative, original_entry);
                    callables = comparison.callables;
                    qualified_changed = true;
                }
            }
            continue;
        }
        for (source.files) |file| {
            const relative_file = insideRoot(original, file.path) orelse continue;
            if ((try files.getOrPut(arena, relative_file)).found_existing) continue;
            if (!overlays.contains(file.path)) return refuse(io, env, err, "qualification requires matching module sources in both roots");
            var diagnostics: zxsh.diag.List = .{ .arena = arena };
            const parsed = try zxsh.parser.parseFile(arena, source, file, 0, &diagnostics);
            if (diagnostics.has()) return refuse(io, env, err, "qualification requires checked declarations supported by zxsh");
            for (parsed.stmts) |statement| {
                if (statement.kind != .func) continue;
                const function = statement.kind.func;
                if (function.cli) cli_entries += 1 else if (function.kind != .@"test" and function.signal == null) {
                    callables += 1;
                }
            }
        }
    }
    if (failures.written().len != 0) return comparisonFailure(err, failures.written());
    if (changed_sources.count() != 0 and !qualified_changed) return refuse(io, env, err, changed_message);
    if (callables == 0 and cli_entries == 0) return comparisonFailure(err, "selected programs must contain callable declarations on both sides");
    try out.print("xsht check interface qualification: {d} callable, {d} CLI\n", .{ callables, cli_entries });
    return 0;
}

const ExportedType = struct {
    path: []const u8,
    name: []const u8,

    fn lessThan(_: void, a: ExportedType, b: ExportedType) bool {
        if (std.mem.eql(u8, a.path, b.path)) return std.mem.lessThan(u8, a.name, b.name);
        return pathLessThan({}, a.path, b.path);
    }
};

fn exportedTypes(arena: std.mem.Allocator, root: []const u8, source: zxsh.Source) ![]const ExportedType {
    var names: std.ArrayList(ExportedType) = .empty;
    for (source.files) |file| {
        const relative = insideRoot(root, file.path) orelse continue;
        var diagnostics: zxsh.diag.List = .{ .arena = arena };
        const parsed = try zxsh.parser.parseFile(arena, source, file, 0, &diagnostics);
        for (parsed.stmts) |statement| {
            if (statement.kind == .type_decl and statement.kind.type_decl.exported) {
                try names.append(arena, .{ .path = relative, .name = statement.kind.type_decl.name });
            }
        }
    }
    std.mem.sort(ExportedType, names.items, {}, ExportedType.lessThan);
    return names.items;
}

fn compareExportedTypeNames(arena: std.mem.Allocator, failures: *std.Io.Writer.Allocating, entry: []const u8, original_root: []const u8, original: zxsh.Source, candidate_root: []const u8, candidate: zxsh.Source) !void {
    const original_names = try exportedTypes(arena, original_root, original);
    const candidate_names = try exportedTypes(arena, candidate_root, candidate);
    for ([_][]const ExportedType{ original_names, candidate_names }, [_][]const ExportedType{ candidate_names, original_names }, [_][]const u8{ "missing", "extra" }) |names, others, kind| {
        var next: usize = 0;
        for (names) |name| {
            while (next < others.len and ExportedType.lessThan({}, others[next], name)) next += 1;
            if (next < others.len and !ExportedType.lessThan({}, name, others[next])) continue;
            if (failures.written().len != 0) try failures.writer.writeByte('\n');
            try failures.writer.print("entry {s}: {s}: public type name contract mismatch: {s} candidate exported type {s}", .{ entry, name.path, kind, name.name });
        }
    }
}
