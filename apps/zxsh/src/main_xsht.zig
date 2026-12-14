//! `zxsht test [--events-jsonl PATH] [--timeout DURATION] [--jobs N] [FILE... | --exact-id ID...]` runs the native tests the
//! files declare, or only the tests the IDs name; `zxsht check FILE...` checks them and runs nothing. Each file is checked as a whole first; each test then runs
//! in a fresh evaluator after the file's top level, in a worker process, several at once.
//!
//! A file that fails to parse, check or satisfy the test-file top-level rules
//! is one failed case whose id is the file path, as in XSH; its diagnostics are
//! printed under `failures:`. A file zxsh refuses as unsupported, or cannot
//! read, is rejected instead.
//!
//! Exit status: 0 when every test passed or was skipped, 1 when one failed,
//! 2 when a file was rejected or the command line is wrong.

const std = @import("std");
const builtin = @import("builtin");
const zio = @import("zio");
const cli = @import("cli.zig");
const handler_tools = @import("handler_tools.zig");
const process = @import("process");
const Root = @import("rootfs").Root;
const Walk = @import("walk").xsh.Walker;
const test_select = @import("test_select.zig");
const zxsh = @import("zxsh.zig");

pub const std_options: std.Options = .{ .log_level = .err };

const usage = "usage: zxsht test [--keep-temp] [--stop-on-unsupported] [--events-jsonl PATH] [--timeout DURATION] [--jobs N] [FILE... | --exact-id ID...]\n       zxsht check [--summary] FILE...\n       zxsht lint [--only lint.dead-code] FILE...\n       zxsht lint --fix FILE\n       zxsht fmt FILE\n       zxsht trace FILE\n";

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
    std.process.exit(@intCast(128 + @intFromEnum(signal)));
}

pub const TestOption = enum { stop_on_refusal, keep_temp, events_jsonl, timeout, jobs, exact_id, exact_ids_file, list, help, unknown, file };

pub fn testOption(arg: []const u8) TestOption {
    if (std.mem.eql(u8, arg, "--stop-on-unsupported")) return .stop_on_refusal;
    if (std.mem.eql(u8, arg, "--keep-temp")) return .keep_temp;
    if (std.mem.eql(u8, arg, "--events-jsonl")) return .events_jsonl;
    if (std.mem.eql(u8, arg, "--timeout")) return .timeout;
    if (std.mem.eql(u8, arg, "--jobs")) return .jobs;
    if (std.mem.eql(u8, arg, "--exact-id")) return .exact_id;
    if (std.mem.eql(u8, arg, "--exact-ids-file")) return .exact_ids_file;
    if (std.mem.eql(u8, arg, "--list")) return .list;
    if (isHelp(arg)) return .help;
    return if (std.mem.startsWith(u8, arg, "-")) .unknown else .file;
}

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
    const commands = [_][]const u8{ "help", "fmt", "ast", "grammar", "highlight", "desugar", "profile", "runtime-stats", "api", "ir-tags", "grep", "refactor" };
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

    const argv = try argv_source.toSlice(arena);
    if (argv.len >= 2 and std.mem.eql(u8, argv[1], worker_flag)) return testWorker(gpa, arena, io, env, &err.interface, argv[2..]);
    if (argv.len == 2 and isHelp(argv[1])) return refuse(io, env, &err.interface, "`xsht --help` is not supported by zxsh yet");
    if (argv.len >= 3 and isHelp(argv[2]) and (std.mem.eql(u8, argv[1], "check") or std.mem.eql(u8, argv[1], "fmt"))) {
        return refuse(io, env, &err.interface, try std.fmt.allocPrint(arena, "`xsht {s} --help` is not supported by zxsh yet", .{argv[1]}));
    }
    if (argv.len >= 3 and std.mem.eql(u8, argv[1], "check")) for (argv[2..]) |arg| {
        if (std.mem.eql(u8, arg, "--annotate") or std.mem.startsWith(u8, arg, "--annotate=")) return refuse(io, env, &err.interface, "`xsht check --annotate` is not supported by zxsh yet");
    };
    if (argv.len >= 3 and std.mem.eql(u8, argv[1], "check")) return check(arena, io, env, &err.interface, argv[2..], .check);
    if (argv.len == 2 and std.mem.eql(u8, argv[1], "check")) {
        return refuse(io, env, &err.interface, "project discovery by `xsht check` is not supported by zxsh yet");
    }
    if (argv.len >= 2 and std.mem.eql(u8, argv[1], "lint")) {
        if (argv.len == 2) return refuse(io, env, &err.interface, "project discovery by `xsht lint` is not supported by zxsh yet");
        if (argv.len >= 5 and std.mem.eql(u8, argv[2], "--only") and std.mem.eql(u8, argv[3], "lint.dead-code")) {
            return check(arena, io, env, &err.interface, argv[4..], .lint_dead_code);
        }
        if (argv.len == 4 and std.mem.eql(u8, argv[2], "--fix") and !std.mem.startsWith(u8, argv[3], "-")) {
            return editHandlerHeaders(arena, io, env, &err.interface, .lint_fix, argv[3]);
        }
        for (argv[2..]) |arg| {
            if (std.mem.startsWith(u8, arg, "-")) return refuse(io, env, &err.interface, "`xsht lint` options are not supported by zxsh yet");
        }
        for (argv[2..]) |arg| {
            const stat = std.Io.Dir.cwd().statFile(io, arg, .{}) catch continue;
            if (stat.kind == .directory) return refuse(io, env, &err.interface, "directory discovery by `xsht lint` is not supported by zxsh yet");
        }
        return check(arena, io, env, &err.interface, argv[2..], .lint);
    }
    if (argv.len == 3 and std.mem.eql(u8, argv[1], "fmt") and !std.mem.startsWith(u8, argv[2], "-")) {
        return editHandlerHeaders(arena, io, env, &err.interface, .fmt, argv[2]);
    }
    if (argv.len >= 2 and std.mem.eql(u8, argv[1], "trace")) {
        if (argv.len != 3 or std.mem.startsWith(u8, argv[2], "-")) {
            return refuse(io, env, &err.interface, "`xsht trace` options or script arguments are not supported by zxsh yet");
        }
        return trace(arena, io, env, &err.interface, argv[2]);
    }
    if (argv.len >= 2 and unsupportedCommand(argv[1])) {
        return refuse(io, env, &err.interface, try std.fmt.allocPrint(arena, "`xsht {s}` is not supported by zxsh yet", .{argv[1]}));
    }
    if (argv.len < 2 or !std.mem.eql(u8, argv[1], "test")) {
        try err.interface.writeAll(usage);
        return 2;
    }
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
    var stop_on_refusal = false;
    var limit = default_test_limit;
    var jobs: ?usize = null;
    var files: std.ArrayList([]const u8) = .empty;
    var exact_ids: std.ArrayList([]const u8) = .empty;
    var i: usize = 2;
    while (i < argv.len) : (i += 1) {
        const option = testOption(argv[i]);
        if (option == .stop_on_refusal) {
            stop_on_refusal = true;
            continue;
        }
        if (option == .keep_temp) {
            keep_temp = true;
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
        if (option == .exact_ids_file) return refuse(io, env, &err.interface, "`xsht test --exact-ids-file` is not supported by zxsh yet");
        if (option == .list) return refuse(io, env, &err.interface, "`xsht test --list` is not supported by zxsh yet");
        if (option == .help) return refuse(io, env, &err.interface, "`xsht test --help` is not supported by zxsh yet");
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
    if (exact_ids.items.len != 0) {
        if (files.items.len != 0) {
            try err.interface.writeAll("xsht: `--exact-id` cannot combine with FILTER or `--exact`\n");
            return 2;
        }
        if (try selectExact(arena, io, env, &err.interface, exact_ids.items, &files)) |status| return status;
    } else if (files.items.len == 0) {
        if (std.Io.Dir.cwd().statFile(io, "xsht-config.ini", .{})) |stat| {
            if (stat.kind == .file) return refuse(io, env, &err.interface, "configured test discovery by `xsht test` is not supported by zxsh yet");
        } else |cause| switch (cause) {
            error.FileNotFound => {},
            else => {
                try err.interface.print("xsht: cannot inspect xsht-config.ini: {s}\n", .{@errorName(cause)});
                return 2;
            },
        }
        discoverTests(gpa, arena, io, &files) catch |cause| {
            try err.interface.print("xsht: cannot discover tests: {s}\n", .{@errorName(cause)});
            return 2;
        };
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
    // Nested scripts run with the zxsh installed beside this zxsht.
    const xsh_bin = try std.fs.path.join(arena, &.{ std.fs.path.dirname(executable) orelse ".", "zxsh" });
    const temp_base = env.get("TMPDIR") orelse "/tmp";
    var totals: Totals = .{};
    const run_nanos = std.Io.Timestamp.now(io, .real).toNanoseconds();
    for (files.items) |path| {
        runFile(.{
            .gpa = gpa,
            .arena = arena,
            .io = io,
            .out = &out.interface,
            .err = &err.interface,
            .events = if (events) |*writer| writer else null,
            .executable = executable,
            .env = env,
            .xsh_bin = xsh_bin,
            .temp_base = temp_base,
            .test_limit = limit,
            .keep_temp = keep_temp,
            .stop_on_refusal = stop_on_refusal,
            .run_nanos = run_nanos,
            .exact_ids = exact_ids.items,
            .jobs = jobs,
        }, path, &totals) catch |e| switch (e) {
            error.EventWriteFailed => {
                const cause = events.?.err orelse error.WriteFailed;
                try err.interface.print("zxsht: cannot write test events {s}: {s}\n", .{ events_path.?, @errorName(cause) });
                return 2;
            },
            else => return e,
        };
        if (zxsh.eval.native_interrupt_signal.load(.acquire) != 0) forwardNativeInterrupt(io, null);
        if (totals.invalid_selection) return 2;
        if (totals.forced) break;
    }
    if (totals.failures.items.len != 0) {
        try out.interface.writeAll("\nfailures:\n\n");
        for (totals.failures.items) |file| {
            try out.interface.print("---- {s} ----\n{s}", .{ file.id, file.message });
            if (!std.mem.endsWith(u8, file.message, "\n")) try out.interface.writeByte('\n');
            try out.interface.writeByte('\n');
        }
    }
    const incomplete = exact_ids.items.len != 0 and totals.skipped != 0;
    const verdict = if (totals.failed != 0 or totals.rejected_files != 0) "FAILED" else if (incomplete) "INCOMPLETE" else "ok";
    try out.interface.print("test result: {s}. {d} passed; {d} failed; {d} skipped\n", .{ verdict, totals.passed, totals.failed, totals.skipped });
    if (totals.forced) {
        try err.interface.writeAll("zxsht: native test thread remains running after 6s of cancellation; process shutdown is required\n");
        return 1;
    }
    if (totals.rejected_files != 0) return 2;
    return if (totals.failed != 0) 1 else if (incomplete) 2 else 0;
}

/// Checks the IDs as `xsht test --exact-id` does before anything runs, then
/// lists the files they name. A status is returned for an input error.
fn selectExact(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, ids: []const []const u8, files: *std.ArrayList([]const u8)) !?u8 {
    for (ids, 0..) |id, index| {
        if (id.len == 0) {
            try err.writeAll("xsht: exact test ID must not be empty\n");
            return 2;
        }
        for (ids[0..index]) |earlier| if (std.mem.eql(u8, earlier, id)) {
            try err.print("xsht: duplicate exact test ID: {s}\n", .{id});
            return 2;
        };
    }
    var texts: std.StringArrayHashMapUnmanaged(?[]const u8) = .empty;
    for (ids) |id| {
        const path = if (test_select.split(id)) |parts| parts.file else id;
        const entry = try texts.getOrPut(arena, path);
        // A file XSH cannot read holds no test it can discover: its IDs are missing.
        if (!entry.found_existing) entry.value_ptr.* = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(zxsh.max_source_bytes)) catch |cause| switch (cause) {
            error.OutOfMemory => return error.OutOfMemory,
            else => null,
        };
    }
    const Order = struct {
        keys: []const []const u8,
        pub fn lessThan(order: @This(), lhs: usize, rhs: usize) bool {
            return std.mem.lessThan(u8, order.keys[lhs], order.keys[rhs]);
        }
    };
    texts.sort(Order{ .keys = texts.keys() });
    var declared: std.StringHashMapUnmanaged([]const test_select.Declared) = .empty;
    for (texts.keys(), texts.values()) |path, maybe_text| {
        const text = maybe_text orelse continue;
        if (!std.unicode.utf8ValidateSlice(text)) continue;
        try declared.put(arena, path, try test_select.declaredTests(arena, path, text));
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
        try err.print("xsht: invalid selected native test module {s}:\n", .{path});
        try zxsh.diag.renderAll(err, rejected.source, rejected.diagnostics);
        try err.writeByte('\n');
        return 2;
    }
    for (ids) |id| {
        const parts = test_select.split(id);
        const tests = if (parts) |named| declared.get(named.file) orelse &.{} else &.{};
        const found = for (tests) |declaration| {
            if (declaration.kind == .@"test" and std.mem.eql(u8, declaration.name, parts.?.name)) break true;
        } else false;
        if (!found) {
            try err.print("xsht: missing exact test ID: {s}\n", .{id});
            return 2;
        }
    }
    try files.appendSlice(arena, texts.keys());
    return null;
}

fn discoverTests(gpa: std.mem.Allocator, arena: std.mem.Allocator, io: std.Io, files: *std.ArrayList([]const u8)) !void {
    const cwd = std.Io.Dir.cwd();
    const tests = cwd.statFile(io, "tests", .{}) catch |err| switch (err) {
        error.FileNotFound, error.NotDir => return,
        else => return err,
    };
    if (tests.kind != .directory) return;

    const absolute = try cwd.realPathFileAlloc(io, ".", arena);
    var ancestor: []const u8 = absolute;
    while (std.fs.path.dirname(ancestor)) |parent| {
        const git = try std.fs.path.join(arena, &.{ ancestor, ".git" });
        const jj = try std.fs.path.join(arena, &.{ ancestor, ".jj" });
        if (try markerExists(cwd, io, git) or try markerExists(cwd, io, jj)) break;
        ancestor = parent;
    }
    const cwd_relative = std.mem.trimStart(u8, absolute[ancestor.len..], "/");
    const tests_path = try std.fs.path.join(arena, &.{ cwd_relative, "tests" });
    const root = try Root.open(ancestor);
    defer root.close();

    var walker = try Walk.initSubtree(gpa, io, root, tests_path, .{ .skip_git_dir = false });
    defer walker.deinit(gpa, io);
    const prefix = if (cwd_relative.len == 0) 0 else cwd_relative.len + 1;
    while (try walker.next(gpa, io)) |entry| {
        if (zxsh.eval.native_interrupt_signal.load(.acquire) != 0) return;
        if (entry.kind != .file or !std.mem.eql(u8, std.fs.path.extension(entry.name), ".xsh")) continue;
        try files.append(arena, try arena.dupe(u8, entry.path[prefix..]));
    }
    std.mem.sort([]const u8, files.items, {}, struct {
        fn lessThan(_: void, lhs: []const u8, rhs: []const u8) bool {
            return std.mem.lessThan(u8, lhs, rhs);
        }
    }.lessThan);
}

fn markerExists(dir: std.Io.Dir, io: std.Io, path: []const u8) !bool {
    dir.access(io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    return true;
}

/// Prepares each file and reports its diagnostics. Exit 1 for lint warnings,
/// 2 for preparation errors or refusals, and 0 otherwise.
const CheckTool = enum { check, lint, lint_dead_code };

const CheckStage = enum { discover, load, check, lower, lint };

const SummaryEntry = struct { count: usize, first: []const u8 };

fn check(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, args: []const [:0]const u8, tool: CheckTool) !u8 {
    const started = std.Io.Clock.Timestamp.now(io, .awake);
    const command = if (tool == .check) "check" else "lint";
    var summary = false;
    var paths: std.ArrayList([]const u8) = .empty;
    for (args) |arg| {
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
        for ([_][]const u8{ "--annotate", "--compare-with", "--candidate-root" }) |option| {
            if (std.mem.eql(u8, arg, option) or (std.mem.startsWith(u8, arg, option) and arg[option.len] == '=')) {
                return refuse(io, env, err, try std.fmt.allocPrint(arena, "`xsht check {s}` is not supported by zxsh yet", .{option}));
            }
        }
        try err.print("xsht: unknown `xsht check` option '{s}'\n", .{arg});
        return 2;
    }
    if (paths.items.len == 0) return refuse(io, env, err, try std.fmt.allocPrint(arena, "project discovery by `xsht {s}` is not supported by zxsh yet", .{command}));
    for (paths.items) |path| {
        const stat = std.Io.Dir.cwd().statFile(io, path, .{}) catch continue;
        if (stat.kind == .directory) return refuse(io, env, err, try std.fmt.allocPrint(arena, "directory arguments to `xsht {s}` are not supported by zxsh yet", .{command}));
    }
    std.sort.pdq([]const u8, paths.items, {}, pathLessThan);
    var canonical_paths: std.StringHashMapUnmanaged(void) = .empty;
    var files: std.ArrayList([]const u8) = .empty;
    for (paths.items) |path| {
        const canonical = std.Io.Dir.cwd().realPathFileAlloc(io, path, arena) catch path;
        if ((try canonical_paths.getOrPut(arena, canonical)).found_existing) continue;
        try files.append(arena, path);
    }
    var stage_nanos: std.enums.EnumArray(CheckStage, u64) = .initFill(0);
    stage_nanos.set(.discover, elapsedNanos(io, started));
    var reached: CheckStage = .discover;
    var status: u8 = 0;
    var refused = false;
    var linted = false;
    var printed: std.StringHashMapUnmanaged(void) = .empty;
    var summaries: std.StringArrayHashMapUnmanaged(SummaryEntry) = .empty;
    const purpose: zxsh.Purpose = if (tool == .lint_dead_code) .lint_dead_code else .check;
    for (files.items) |path| {
        const load_started = std.Io.Clock.Timestamp.now(io, .awake);
        const read = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(zxsh.max_source_bytes));
        stage_nanos.getPtr(.load).* += elapsedNanos(io, load_started);
        reached = @enumFromInt(@max(@intFromEnum(reached), @intFromEnum(CheckStage.load)));
        const text = read catch |failure| {
            try writeReadFailure(err, "xsh", path, failure);
            status = 2;
            continue;
        };
        const check_started = std.Io.Clock.Timestamp.now(io, .awake);
        const preparation = zxsh.prepareScript(arena, io, env, path, text, purpose) catch |e| switch (e) {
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
        const stage: CheckStage, const source: zxsh.Source, const shown: []const zxsh.diag.Diagnostic = switch (prepared) {
            .rejected => |r| blk: {
                if (tool == .lint) {
                    for (r.diagnostics) |finding| {
                        if (finding.severity == .err) break;
                    } else {
                        linted = true;
                        break :blk .{ .lint, r.source, &.{} };
                    }
                }
                status = 2;
                if (r.hasUnsupported()) refused = true;
                if (tool == .lint and handler_tools.migrationOnly(r.diagnostics)) {
                    try handler_tools.renderMigrationWarnings(err, r.source, r.diagnostics);
                    status = 1;
                    break :blk .{ .lint, r.source, &.{} };
                }
                break :blk .{ if (parseOnly(r.diagnostics)) .load else .check, r.source, r.diagnostics };
            },
            .program => |p| blk: {
                for (p.notes) |note| if (note.severity == .warn) {
                    status = @max(status, 1);
                    break;
                };
                if (tool == .lint) linted = true;
                break :blk .{ if (tool == .check) .lower else .lint, p.source, if (tool == .lint) &.{} else p.notes };
            },
        };
        reached = @enumFromInt(@max(@intFromEnum(reached), @intFromEnum(stage)));
        var first_in_file = true;
        for (shown) |d| {
            var rendered: std.Io.Writer.Allocating = .init(arena);
            try zxsh.diag.render(&rendered.writer, source, d);
            if ((try printed.getOrPut(arena, rendered.written())).found_existing) continue;
            if (!first_in_file and tool == .check) try err.writeByte('\n');
            first_in_file = false;
            try err.writeAll(rendered.written());
            const entry = try summaries.getOrPut(arena, d.code);
            if (entry.found_existing) {
                entry.value_ptr.count += 1;
            } else {
                const pos = source.position(d.span.start);
                entry.value_ptr.* = .{ .count = 1, .first = try std.fmt.allocPrint(arena, "{s}:{d}:{d} {s}", .{ source.pathAt(d.span.start), pos.line, pos.column, d.message }) };
            }
        }
    }
    if (linted) return refuse(io, env, err, "`xsht lint` rules are not supported by zxsh yet");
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
    try err.print("xsht {s}: {d} {s} in {d:.2}s (thread time by stage: ", .{ command, files.items.len, if (files.items.len == 1) "file" else "files", inSeconds(elapsedNanos(io, started)) });
    for (0..@intFromEnum(reached) + 1) |index| {
        const stage: CheckStage = @enumFromInt(index);
        if (stage == .lower and tool != .check) continue;
        if (index != 0) try err.writeAll(", ");
        try err.print("{s} {d:.2}s", .{ @tagName(stage), inSeconds(stage_nanos.get(stage)) });
    }
    try err.writeAll(")\n");
    return status;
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

fn editHandlerHeaders(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, command: handler_tools.Command, path: []const u8) !u8 {
    return switch (try handler_tools.run(arena, io, env, err, command, path)) {
        .status => |status| @intFromEnum(status),
        .unsupported => |reason| refuse(io, env, err, reason),
    };
}

const empty_trace_summary =
    \\trace summary
    \\┌─────────────────┬─────────┐
    \\│ metric          │   value │
    \\├─────────────────┼─────────┤
    \\│ events          │       0 │
    \\├─────────────────┼─────────┤
    \\│ timed events    │       0 │
    \\├─────────────────┼─────────┤
    \\│ script duration │       - │
    \\└─────────────────┴─────────┘
    \\
    \\function calls (duration µs)
    \\┌────────┐
    \\│ status │
    \\├────────┤
    \\│ none   │
    \\└────────┘
    \\
    \\hot commands (top 10 by total ms)
    \\┌────────┐
    \\│ status │
    \\├────────┤
    \\│ none   │
    \\└────────┘
    \\
;

fn trace(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, path: []const u8) !u8 {
    const text = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(zxsh.max_source_bytes)) catch |failure| {
        try writeReadFailure(err, "xsht trace", path, failure);
        return 2;
    };
    const preparation = zxsh.prepareScript(arena, io, env, path, text, .run) catch |failure| switch (failure) {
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
    switch (prepared) {
        .program => return refuse(io, env, err, "`xsht trace` execution is not supported by zxsh yet"),
        .rejected => |rejected| {
            try zxsh.diag.renderAll(err, rejected.source, rejected.diagnostics);
            if (rejected.hasUnsupported()) {
                notePreparationRefusal(io, env, "child xsht trace preparation is not supported by zxsh yet");
                return 2;
            }
            for (rejected.diagnostics) |diagnostic| {
                if (std.mem.startsWith(u8, diagnostic.code, "source.") or std.mem.startsWith(u8, diagnostic.code, "parse.")) return 2;
            }
            try err.writeAll(empty_trace_summary);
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
    executable: []const u8,
    env: *const std.process.Environ.Map,
    xsh_bin: []const u8,
    /// Where each test's temporary root is made.
    temp_base: []const u8,
    test_limit: ?std.Io.Duration,
    keep_temp: bool,
    stop_on_refusal: bool,
    run_nanos: i96,
    /// `--exact-id` IDs; when there are any, only the tests they name are prepared.
    exact_ids: []const []const u8,
    /// `--jobs`: the most tests run at once.
    jobs: ?usize = null,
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

var next_temp: u32 = 0;

/// A fresh, empty temporary root for one test.
fn makeTempRoot(run: Run, test_name: []const u8) ![]const u8 {
    while (true) {
        const name = try std.fmt.allocPrint(run.arena, "xsh-test-{d}-{d}-{d}-{s}", .{ std.c.getpid(), run.run_nanos, next_temp, test_name });
        next_temp += 1;
        const path = try std.fs.path.join(run.arena, &.{ run.temp_base, name });
        std.Io.Dir.cwd().createDir(run.io, path, .default_dir) catch |e| switch (e) {
            error.PathAlreadyExists => continue,
            else => return e,
        };
        return path;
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

const PreparedProgram = @FieldType(zxsh.Prepared, "program");

const Verdict = enum(u8) { passed, failed, skipped, timed_out, forced };

/// One test's result as a worker reports it. A received result's slices
/// belong to the parent's arena.
const TestResult = struct {
    verdict: Verdict,
    limit_ns: u64 = 0,
    elapsed_ns: u64 = 0,
    stdout: []const u8 = "",
    stderr: []const u8 = "",
    /// The evaluator's failure report.
    failure: []const u8 = "",
    skip_reason: []const u8 = "",
};

const Selected = struct { function: u32, name: []const u8, id: []const u8 };

/// A worker process and the socket the parent drives it through.
const Slot = struct {
    child: ?process.Child = null,
    channel: std.c.fd_t = -1,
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

/// How many of a file's `count` tests run at once, as XSH schedules them:
/// `--jobs` workers, or one per CPU up to 32, and on one file at most half
/// of them, kept within 8 to 16.
fn concurrency(jobs: ?usize, count: usize) usize {
    if (count <= 1) return 1;
    const cpus = std.Thread.getCpuCount() catch 1;
    const workers = @min(jobs orelse std.math.clamp(cpus, 1, 32), count);
    if (workers <= 1) return 1;
    return @min(workers, std.math.clamp(workers / 2, 8, 16));
}

/// Runs a file's tests in worker processes of zxsht, each test in a fresh
/// evaluator, starting them in test id order as XSH does, and reports them
/// in that order: a test's result line, event and failure entry wait for
/// every test before it. Test roots are numbered in that order too, which
/// is how the native runner pairs a root with its `case_finished` event.
fn runTests(run: Run, path: []const u8, program: zxsh.ir.Program, totals: *Totals) !void {
    var selected: std.ArrayList(Selected) = .empty;
    for (program.functions, 0..) |f, index| {
        if (f.kind != .@"test") continue;
        const id = try std.fmt.allocPrint(run.arena, "{s}::{s}", .{ path, f.name });
        if (run.exact_ids.len != 0 and !exactSelected(run.exact_ids, id)) continue;
        try selected.append(run.arena, .{ .function = @intCast(index), .name = f.name, .id = id });
    }
    std.mem.sort(Selected, selected.items, {}, struct {
        fn lessThan(_: void, left: Selected, right: Selected) bool {
            return std.mem.lessThan(u8, left.id, right.id);
        }
    }.lessThan);
    const count = selected.items.len;
    if (count == 0) return;
    const results = try run.arena.alloc(?TestResult, count);
    @memset(results, null);
    const roots = try run.arena.alloc([]const u8, count);
    const slots = try run.arena.alloc(Slot, concurrency(run.jobs, count));
    @memset(slots, .{});
    defer for (slots) |*slot| retire(run, slot);
    const polled = try run.arena.alloc(std.c.pollfd, slots.len);
    const owners = try run.arena.alloc(*Slot, slots.len);

    zxsh.eval.native_supervisor_active.store(true, .release);
    defer zxsh.eval.native_supervisor_active.store(false, .release);
    var admitted: usize = 0;
    var reported: usize = 0;
    var admitting = true;
    while (true) {
        if (zxsh.eval.native_interrupt_signal.load(.acquire) != 0) interruptWorkers(run, slots);
        for (slots) |*slot| {
            if (!admitting or admitted == count) break;
            if (slot.running != null) continue;
            if (slot.child == null) try spawnWorker(run, path, slot);
            const index = admitted;
            admitted += 1;
            roots[index] = try makeTempRoot(run, selected.items[index].name);
            slot.running = index;
            sendTest(slot.channel, selected.items[index].function, roots[index]) catch {
                results[index] = try lostResult(run, slot, roots[index]);
            };
        }
        var waiting: usize = 0;
        for (slots) |*slot| if (slot.running != null) {
            polled[waiting] = .{ .fd = slot.channel, .events = std.c.POLL.IN, .revents = 0 };
            owners[waiting] = slot;
            waiting += 1;
        };
        if (waiting == 0) break;
        if (std.c.poll(polled.ptr, @intCast(waiting), 20) < 0) {
            if (std.c.errno(@as(c_int, -1)) == .INTR) continue;
            return error.SystemResources;
        }
        for (polled[0..waiting], owners[0..waiting]) |entry, slot| {
            if (entry.revents == 0) continue;
            const index = slot.running.?;
            if (readResult(run.arena, slot.channel)) |result| {
                slot.running = null;
                results[index] = result;
                if (result.verdict == .forced) {
                    admitting = false;
                    totals.forced = true;
                    retire(run, slot);
                }
            } else |_| results[index] = try lostResult(run, slot, roots[index]);
        }
        while (reported < count) : (reported += 1) {
            const result = results[reported] orelse break;
            try report(run, totals, selected.items[reported].id, result);
        }
    }
}

fn report(run: Run, totals: *Totals, id: []const u8, result: TestResult) !void {
    switch (result.verdict) {
        .passed => {
            totals.passed += 1;
            try run.out.print("{s} ... ok\n", .{id});
            try event(run.events, .{ .event = "case_finished", .case_id = id, .outcome = "passed" });
        },
        .skipped => {
            totals.skipped += 1;
            if (result.skip_reason.len == 0) {
                try run.out.print("{s} ... skipped\n", .{id});
            } else try run.out.print("{s} ... skipped: {s}\n", .{ id, result.skip_reason });
            try event(run.events, .{ .event = "case_finished", .case_id = id, .outcome = "skipped", .detail = result.skip_reason });
        },
        .failed => {
            totals.failed += 1;
            try run.out.print("{s} ... FAILED\n", .{id});
            try totals.failures.append(run.arena, .{ .id = id, .message = try failureEntry(run.arena, result, failureMessage(result.failure)) });
            try event(run.events, .{ .event = "case_finished", .case_id = id, .outcome = "failed", .detail = returnedError(result.failure) orelse try std.mem.concat(run.arena, u8, &.{ result.stderr, result.failure }) });
        },
        .timed_out, .forced => {
            totals.failed += 1;
            const limit = try formatLimit(run.arena, .fromNanoseconds(result.limit_ns));
            try run.out.print("{s} ... TIMEOUT {s}\n", .{ id, try formatLimit(run.arena, .fromNanoseconds(result.elapsed_ns)) });
            const cause = if (result.verdict == .forced) "test did not produce a result during bounded cancellation" else failureMessage(result.failure);
            const message = try std.fmt.allocPrint(run.arena, "TIMEOUT after {s}\n{s}", .{ limit, cause });
            try totals.failures.append(run.arena, .{ .id = id, .message = try failureEntry(run.arena, result, message) });
            try event(run.events, .{ .event = "case_finished", .case_id = id, .outcome = "timed_out", .detail = limit });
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

/// How long a worker may take to end once asked, before it is killed.
const worker_grace: std.Io.Timeout = .{ .duration = .{ .raw = .fromSeconds(10), .clock = .awake } };

/// A worker that ended without reporting its test failed that test; the
/// next test gets a new worker.
fn lostResult(run: Run, slot: *Slot, root: []const u8) !TestResult {
    slot.running = null;
    retire(run, slot);
    if (!run.keep_temp) std.Io.Dir.cwd().deleteTree(run.io, root) catch |e| {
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
    var pair: [2]std.c.fd_t = undefined;
    if (std.c.socketpair(std.c.AF.UNIX, std.c.SOCK.STREAM, 0, &pair) != 0) return error.SystemResources;
    errdefer _ = std.c.close(pair[0]);
    defer _ = std.c.close(pair[1]);
    for (pair) |fd| try prepareChannel(fd);
    const limit = if (run.test_limit) |duration| try std.fmt.allocPrint(run.arena, "{d}", .{duration.nanoseconds}) else "none";
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(run.arena, &.{
        run.executable,                                         worker_flag,
        try std.fmt.allocPrint(run.arena, "{d}", .{pair[1]}), path,
        limit,                                                  if (run.keep_temp) "1" else "0",
        if (run.stop_on_refusal) "1" else "0",
    });
    try argv.appendSlice(run.arena, run.exact_ids);
    slot.child = try process.Child.spawn(run.gpa, run.io, .{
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

fn prepareChannel(fd: std.c.fd_t) !void {
    if (std.c.fcntl(fd, std.c.F.SETFD, @as(c_int, std.c.FD_CLOEXEC)) < 0) return error.SystemResources;
    if (builtin.os.tag.isDarwin()) {
        const on: c_int = 1;
        if (std.c.setsockopt(fd, std.c.SOL.SOCKET, std.c.SO.NOSIGPIPE, std.mem.asBytes(&on), @sizeOf(c_int)) != 0) return error.SystemResources;
    }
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

fn sendTest(channel: std.c.fd_t, function: u32, root: []const u8) error{ChannelClosed}!void {
    var header: [8]u8 = undefined;
    std.mem.writeInt(u32, header[0..4], function, .little);
    std.mem.writeInt(u32, header[4..8], std.math.cast(u32, root.len) orelse return error.ChannelClosed, .little);
    try sendAll(channel, &header);
    try sendAll(channel, root);
}

fn sendResult(gpa: std.mem.Allocator, channel: std.c.fd_t, result: TestResult) !void {
    var frame: std.Io.Writer.Allocating = .init(gpa);
    defer frame.deinit();
    try frame.writer.writeByte(@intFromEnum(result.verdict));
    try frame.writer.writeInt(u64, result.limit_ns, .little);
    try frame.writer.writeInt(u64, result.elapsed_ns, .little);
    for ([_][]const u8{ result.stdout, result.stderr, result.failure, result.skip_reason }) |part| {
        try frame.writer.writeInt(u32, std.math.cast(u32, part.len) orelse return error.ResultTooLarge, .little);
        try frame.writer.writeAll(part);
    }
    try sendAll(channel, frame.written());
}

fn readResult(arena: std.mem.Allocator, channel: std.c.fd_t) !TestResult {
    var head: [17]u8 = undefined;
    try receiveAll(channel, &head);
    var parts: [4][]const u8 = undefined;
    for (&parts) |*part| {
        var size: [4]u8 = undefined;
        try receiveAll(channel, &size);
        const bytes = try arena.alloc(u8, std.mem.readInt(u32, &size, .little));
        try receiveAll(channel, bytes);
        part.* = bytes;
    }
    return .{
        .verdict = std.enums.fromInt(Verdict, head[0]) orelse return error.ChannelClosed,
        .limit_ns = std.mem.readInt(u64, head[1..9], .little),
        .elapsed_ns = std.mem.readInt(u64, head[9..17], .little),
        .stdout = parts[0],
        .stderr = parts[1],
        .failure = parts[2],
        .skip_reason = parts[3],
    };
}

/// `zxsht --zxsht-test-worker FD FILE LIMIT KEEP STOP [ID...]` prepares FILE
/// as `zxsht test` does, then runs each test the parent sends on the socket
/// FD and answers with its result, until the parent closes the socket.
fn testWorker(gpa: std.mem.Allocator, arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, args: []const [:0]const u8) !u8 {
    if (args.len < 5) {
        try err.writeAll(usage);
        return 2;
    }
    const channel = std.fmt.parseInt(std.c.fd_t, args[0], 10) catch {
        try err.writeAll(usage);
        return 2;
    };
    if (std.c.fcntl(channel, std.c.F.SETFD, @as(c_int, std.c.FD_CLOEXEC)) < 0) return 2;
    const action: std.posix.Sigaction = .{ .handler = .{ .handler = interruptNative }, .mask = std.posix.sigemptyset(), .flags = 0 };
    std.posix.sigaction(.INT, &action, null);
    std.posix.sigaction(.TERM, &action, null);
    const path = args[1];
    const limit: ?std.Io.Duration = if (std.mem.eql(u8, args[2], "none")) null else .fromNanoseconds(std.fmt.parseInt(i96, args[2], 10) catch return 2);
    const executable = std.process.executablePathAlloc(io, arena) catch "zxsht";
    const exact_ids = try arena.alloc([]const u8, args.len - 5);
    for (exact_ids, args[5..]) |*id, arg| id.* = arg;
    const run: Run = .{
        .gpa = gpa,
        .arena = arena,
        .io = io,
        .out = err,
        .err = err,
        .events = null,
        .executable = executable,
        .env = env,
        .xsh_bin = try std.fs.path.join(arena, &.{ std.fs.path.dirname(executable) orelse ".", "zxsh" }),
        .temp_base = "",
        .test_limit = limit,
        .keep_temp = std.mem.eql(u8, args[3], "1"),
        .stop_on_refusal = std.mem.eql(u8, args[4], "1"),
        .run_nanos = 0,
        .exact_ids = exact_ids,
    };
    const text = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(zxsh.max_source_bytes)) catch return 2;
    const display = if (std.mem.indexOfScalar(u8, path, '/') == null) try std.fmt.allocPrint(arena, "./{s}", .{path}) else path;
    const cwd = std.process.currentPathAlloc(io, arena) catch ".";
    const module_path = try zxsh.loader.childModulePath(arena, io, cwd, path, env.get("XSH_MODULE_PATH"));
    const program = switch (try prepareTests(run, path, display, text)) {
        .prepared => |script| switch (script) {
            .program => |p| p,
            .rejected => return 2,
        },
        .project_error => return 2,
    };
    while (true) {
        var header: [8]u8 = undefined;
        receiveAll(channel, &header) catch return 0;
        const root = try arena.alloc(u8, std.mem.readInt(u32, header[4..8], .little));
        receiveAll(channel, root) catch return 2;
        try runAssigned(run, program, std.mem.readInt(u32, header[0..4], .little), root, module_path, channel);
    }
}

/// Runs one test in a supervised thread, as `zxsht test` once did in its own process.
fn runAssigned(run: Run, program: PreparedProgram, function: u32, temp_root: []const u8, module_path: ?[]const u8, channel: std.c.fd_t) !void {
    const name = program.ir.functions[function].name;
    var captured_out: std.Io.Writer.Allocating = .init(run.gpa);
    defer captured_out.deinit();
    var captured_err: std.Io.Writer.Allocating = .init(run.gpa);
    defer captured_err.deinit();
    var failure: std.Io.Writer.Allocating = .init(run.gpa);
    defer failure.deinit();
    // Removing the root is best effort: a test may leave it unremovable,
    // and its outcome is already decided.
    defer if (!run.keep_temp) {
        std.Io.Dir.cwd().deleteTree(run.io, temp_root) catch {};
    };
    var records: std.ArrayList(zxsh.eval.InvocationRecord) = .empty;
    var clock = zxsh.eval.TestClock.init(run.io, run.test_limit);
    clock.supervised = true;
    const started = std.Io.Clock.Timestamp.now(run.io, .awake);
    var task: TestThread = .{ .arena = run.arena, .program = program.ir, .function = function, .name = name, .host = .{
        .gpa = run.gpa,
        .io = run.io,
        .out = &captured_out.writer,
        .err = &captured_err.writer,
        .test_failure = &failure.writer,
        .executable = run.executable,
        .args = &.{},
        .env = run.env,
        .source = program.source,
        .compile_module = zxsh.prepareModule,
        .scripts = .{
            .xsh_bin = run.xsh_bin,
            .temp_root = temp_root,
            .module_path = module_path,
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
                abandonTest(run, channel, temp_root, &clock, started);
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
    var result: TestResult = .{
        .verdict = .passed,
        .elapsed_ns = elapsed,
        .stdout = captured_out.written(),
        .stderr = captured_err.written(),
        .failure = failure.written(),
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
    try sendResult(run.gpa, channel, result);
}

/// An evaluator blocked inside an OS operation cannot be joined safely. Once
/// both cancellation grace periods have elapsed, report the timeout and end
/// the worker without freeing memory still owned by that evaluator.
fn abandonTest(run: Run, channel: std.c.fd_t, root: []const u8, clock: *zxsh.eval.TestClock, started: std.Io.Clock.Timestamp) noreturn {
    clock.stopWorkerGroups();
    const group = clock.owned_group.load(.acquire);
    if (group > 0) _ = std.c.kill(-group, .KILL);
    // A failed report or cleanup must still end the worker.
    sendResult(std.heap.page_allocator, channel, .{
        .verdict = .forced,
        .limit_ns = @intCast(clock.limit().?.nanoseconds),
        .elapsed_ns = elapsedNanos(run.io, started),
    }) catch |e| std.log.err("cannot report forced timeout: {s}", .{@errorName(e)});
    if (!run.keep_temp) std.Io.Dir.cwd().deleteTree(run.io, root) catch |e| {
        std.log.err("cannot remove test temporary directory {s}: {s}", .{ root, @errorName(e) });
    };
    std.c._exit(1);
}

fn runFile(run: Run, path: []const u8, totals: *Totals) !void {
    const text = std.Io.Dir.cwd().readFileAlloc(run.io, path, run.arena, .limited(zxsh.max_source_bytes)) catch |e| {
        try run.err.print("zxsht: cannot read {s}: {s}\n", .{ path, @errorName(e) });
        totals.rejected_files += 1;
        try event(run.events, .{ .event = "file_rejected", .file = path, .reason = "unreadable" });
        return;
    };
    if (!std.unicode.utf8ValidateSlice(text)) {
        try run.err.print("zxsht: {s} is not valid UTF-8\n", .{path});
        totals.rejected_files += 1;
        try event(run.events, .{ .event = "file_rejected", .file = path, .reason = "invalid-utf8" });
        return;
    }
    const display = if (std.mem.indexOfScalar(u8, path, '/') == null) try std.fmt.allocPrint(run.arena, "./{s}", .{path}) else path;
    const prepared = prepareTests(run, path, display, text) catch |e| switch (e) {
        error.VerificationFailed => {
            try run.err.print("zxsht: internal error: {s} failed verification\n", .{path});
            totals.rejected_files += 1;
            try event(run.events, .{ .event = "file_rejected", .file = path, .reason = "internal" });
            return;
        },
        else => |other| return other,
    };
    const script = switch (prepared) {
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
            try event(run.events, .{ .event = "case_finished", .case_id = path, .outcome = "failed", .detail = message.written() });
        },
        .program => |p| try runTests(run, path, p.ir, totals),
    }
}

/// Prepares the whole file, as XSH checks it, unless zxsh refuses part of it
/// and `--exact-id` names tests in it: then only the named tests are prepared.
fn prepareTests(run: Run, path: []const u8, display: []const u8, text: []const u8) !zxsh.ScriptPreparation {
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
    for (run.exact_ids) |id| {
        const parts = test_select.split(id) orelse continue;
        if (std.mem.eql(u8, parts.file, path)) try names.append(run.arena, parts.name);
    }
    return test_select.withOnly(run.arena, text, try test_select.declaredTests(run.arena, path, text), names.items);
}

fn event(sink: ?*std.Io.File.Writer, value: anytype) error{EventWriteFailed}!void {
    const file = sink orelse return;
    const w = &file.interface;
    std.json.Stringify.value(value, .{}, w) catch return error.EventWriteFailed;
    w.writeByte('\n') catch return error.EventWriteFailed;
    w.flush() catch return error.EventWriteFailed;
}
