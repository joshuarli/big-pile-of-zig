//! `zxsht test [--events-jsonl PATH] [--timeout DURATION] [FILE... | --exact-id ID...]` runs the native tests the
//! files declare, or only the tests the IDs name; `zxsht check FILE...` checks them and runs nothing. Each file is checked as a whole first; each test then runs
//! in a fresh evaluator after the file's top level.
//!
//! A file that fails to parse, check or satisfy the test-file top-level rules
//! is one failed case whose id is the file path, as in XSH; its diagnostics are
//! printed under `failures:`. A file zxsh refuses as unsupported, or cannot
//! read, is rejected instead.
//!
//! Exit status: 0 when every test passed or was skipped, 1 when one failed,
//! 2 when a file was rejected or the command line is wrong.

const std = @import("std");
const zio = @import("zio");
const cli = @import("cli.zig");
const handler_tools = @import("handler_tools.zig");
const test_select = @import("test_select.zig");
const zxsh = @import("zxsh.zig");

pub const std_options: std.Options = .{ .log_level = .err };

const usage = "usage: zxsht test [--keep-temp] [--stop-on-unsupported] [--events-jsonl PATH] [--timeout DURATION] [FILE... | --exact-id ID...]\n       zxsht check [--summary] FILE...\n       zxsht lint [--only lint.dead-code] FILE...\n       zxsht lint --fix FILE\n       zxsht fmt FILE\n       zxsht trace FILE\n";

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

pub const TestOption = enum { stop_on_refusal, keep_temp, events_jsonl, timeout, exact_id, exact_ids_file, list, help, unknown, file };

pub fn testOption(arg: []const u8) TestOption {
    if (std.mem.eql(u8, arg, "--stop-on-unsupported")) return .stop_on_refusal;
    if (std.mem.eql(u8, arg, "--keep-temp")) return .keep_temp;
    if (std.mem.eql(u8, arg, "--events-jsonl")) return .events_jsonl;
    if (std.mem.eql(u8, arg, "--timeout")) return .timeout;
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

const InvalidFile = struct { id: []const u8, message: []const u8 };

const Totals = struct {
    passed: u32 = 0,
    failed: u32 = 0,
    skipped: u32 = 0,
    rejected_files: u32 = 0,
    invalid_selection: bool = false,
    invalid_files: std.ArrayList(InvalidFile) = .empty,
};

pub fn main(init: std.process.Init.Minimal) !u8 {
    return @import("cli_main.zig").run(init, runMain);
}

fn runMain(argv_source: std.process.Args, env: *std.process.Environ.Map, gpa: std.mem.Allocator) !u8 {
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
        discoverTests(arena, io, &files) catch |cause| {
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
    }
    if (totals.invalid_files.items.len != 0) {
        try out.interface.writeAll("\nfailures:\n\n");
        for (totals.invalid_files.items) |file| {
            try out.interface.print("---- {s} ----\n{s}", .{ file.id, file.message });
            if (!std.mem.endsWith(u8, file.message, "\n")) try out.interface.writeByte('\n');
            try out.interface.writeByte('\n');
        }
    }
    const incomplete = exact_ids.items.len != 0 and totals.skipped != 0;
    const verdict = if (totals.failed != 0 or totals.rejected_files != 0) "FAILED" else if (incomplete) "INCOMPLETE" else "ok";
    try out.interface.print("test result: {s}. {d} passed; {d} failed; {d} skipped\n", .{ verdict, totals.passed, totals.failed, totals.skipped });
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

fn discoverTests(arena: std.mem.Allocator, io: std.Io, files: *std.ArrayList([]const u8)) !void {
    const root = std.Io.Dir.cwd().openDir(io, "tests", .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound, error.NotDir => return,
        else => return err,
    };
    defer root.close(io);

    var walker = try root.walk(arena);
    defer walker.deinit();
    while (try walker.next(io)) |entry| {
        if (zxsh.eval.native_interrupt_signal.load(.acquire) != 0) return;
        if (entry.kind != .file or !std.mem.eql(u8, std.fs.path.extension(entry.basename), ".xsh")) continue;
        try files.append(arena, try std.fs.path.join(arena, &.{ "tests", entry.path }));
    }
    std.mem.sort([]const u8, files.items, {}, struct {
        fn lessThan(_: void, lhs: []const u8, rhs: []const u8) bool {
            return std.mem.lessThan(u8, lhs, rhs);
        }
    }.lessThan);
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
};

/// XSH's default time limit for one native test.
const default_test_limit: ?std.Io.Duration = .fromSeconds(120);

fn formatLimit(arena: std.mem.Allocator, limit: std.Io.Duration) ![]const u8 {
    const millis = @divTrunc(limit.nanoseconds, std.time.ns_per_ms);
    if (millis < 1000) return std.fmt.allocPrint(arena, "{d}ms", .{millis});
    const seconds = @divTrunc(millis, 1000);
    if (seconds < 60) {
        if (@mod(millis, 1000) == 0) return std.fmt.allocPrint(arena, "{d}s", .{seconds});
        return std.fmt.allocPrint(arena, "{d:.1}s", .{@as(f64, @floatFromInt(millis)) / 1000});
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

/// An evaluator blocked inside an OS operation cannot be joined safely. Once
/// both cancellation grace periods have elapsed, report the timeout and end
/// the process without freeing memory still owned by that evaluator.
fn forceTimedOut(run: Run, totals: Totals, id: []const u8, root: []const u8, clock: *zxsh.eval.TestClock) noreturn {
    clock.stopWorkerGroups();
    var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    const arena = scratch.allocator();
    const label = formatLimit(arena, clock.limit().?) catch "unknown";
    const group = clock.owned_group.load(.acquire);
    if (group > 0) _ = std.c.kill(-group, .KILL);
    // A failed report or cleanup must still end the process with timeout status.
    reportForcedTimeout(run.out, totals, id, label) catch |e| {
        std.log.err("cannot report forced timeout to stdout: {s}", .{@errorName(e)});
    };
    run.err.writeAll("zxsht: native test thread remains running after 6s of cancellation; process shutdown is required\n") catch |e| {
        std.log.err("cannot write forced timeout warning: {s}", .{@errorName(e)});
    };
    run.err.flush() catch |e| std.log.err("cannot flush forced timeout warning: {s}", .{@errorName(e)});
    event(run.events, .{ .event = "case_finished", .case_id = id, .outcome = "timed_out", .detail = label }) catch {
        const cause = run.events.?.err orelse error.WriteFailed;
        std.log.err("cannot write test timeout event: {s}", .{@errorName(cause)});
    };
    if (!run.keep_temp) std.Io.Dir.cwd().deleteTree(run.io, root) catch |e| {
        std.log.err("cannot remove test temporary directory {s}: {s}", .{ root, @errorName(e) });
    };
    std.c._exit(1);
}

fn reportForcedTimeout(out: *std.Io.Writer, totals: Totals, id: []const u8, label: []const u8) std.Io.Writer.Error!void {
    try out.print("{s} ... TIMEOUT after {s}\n", .{ id, label });
    try out.print("test result: FAILED. {d} passed; {d} failed; {d} skipped\n", .{ totals.passed, totals.failed + 1, totals.skipped });
    try out.flush();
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
    const cwd = std.process.currentPathAlloc(run.io, run.arena) catch ".";
    const child_module_path = try zxsh.loader.childModulePath(run.arena, run.io, cwd, path, run.env.get("XSH_MODULE_PATH"));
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
            try totals.invalid_files.append(run.arena, .{ .id = path, .message = message.written() });
            try run.out.print("{s} ... FAILED\n", .{path});
            try event(run.events, .{ .event = "case_finished", .case_id = path, .outcome = "failed", .detail = message.written() });
        },
        .program => |p| for (p.ir.functions, 0..) |f, index| {
            if (f.kind != .@"test") continue;
            const id = try std.fmt.allocPrint(run.arena, "{s}::{s}", .{ path, f.name });
            if (run.exact_ids.len != 0 and !exactSelected(run.exact_ids, id)) continue;
            var captured_out: std.Io.Writer.Allocating = .init(run.gpa);
            defer captured_out.deinit();
            var captured_err: std.Io.Writer.Allocating = .init(run.gpa);
            defer captured_err.deinit();
            const temp_root = try makeTempRoot(run, f.name);
            // Removing the root is best effort: a test may leave it unremovable,
            // and its outcome is already decided.
            defer if (!run.keep_temp) { std.Io.Dir.cwd().deleteTree(run.io, temp_root) catch {}; };
            var records: std.ArrayList(zxsh.eval.InvocationRecord) = .empty;
            var clock = zxsh.eval.TestClock.init(run.io, run.test_limit);
            clock.supervised = true;
            var task: TestThread = .{ .arena = run.arena, .program = p.ir, .function = @intCast(index), .name = f.name, .host = .{
                .gpa = run.gpa,
                .io = run.io,
                .out = &captured_out.writer,
                .err = &captured_err.writer,
                .executable = run.executable,
                .args = &.{},
                .env = run.env,
                .source = p.source,
                .compile_module = zxsh.prepareModule,
                .scripts = .{
                    .xsh_bin = run.xsh_bin,
                    .temp_root = temp_root,
                    .module_path = child_module_path,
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
                if (canceled_at) |started| {
                    if (std.Io.Clock.Timestamp.untilNow(started, run.io).raw.nanoseconds >= 6 * std.time.ns_per_s) {
                        forceTimedOut(run, totals.*, id, temp_root, &clock);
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
            if (run.keep_temp) try zxsh.eval.writeInvocationRecords(run.arena, run.io, temp_root, records.items);
            switch (outcome) {
                .timed_out => |limit| {
                    totals.failed += 1;
                    const label = try formatLimit(run.arena, limit);
                    try run.out.print("{s} ... TIMEOUT after {s}\n{s}", .{ id, label, captured_err.written() });
                    try event(run.events, .{ .event = "case_finished", .case_id = id, .outcome = "timed_out", .detail = label });
                },
                .passed => {
                    totals.passed += 1;
                    try run.out.print("{s} ... ok\n", .{id});
                    try event(run.events, .{ .event = "case_finished", .case_id = id, .outcome = "passed" });
                },
                .skipped => |reason| {
                    totals.skipped += 1;
                    try run.out.print("{s} ... skipped: {s}\n", .{ id, reason });
                    try event(run.events, .{ .event = "case_finished", .case_id = id, .outcome = "skipped", .detail = reason });
                },
                .failed => {
                    totals.failed += 1;
                    try run.out.print("{s} ... FAILED\n{s}", .{ id, captured_err.written() });
                    try event(run.events, .{ .event = "case_finished", .case_id = id, .outcome = "failed", .detail = captured_err.written() });
                },
            }
        },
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
