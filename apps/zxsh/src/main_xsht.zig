//! `zxsht test [--events-jsonl PATH] [--timeout DURATION] FILE...` runs the native tests the
//! files declare; `zxsht check FILE...` checks them and runs nothing. Each file is checked as a whole first; each test then runs
//! in a fresh evaluator after the file's top level. Discovery through
//! `xsht-config.ini` is not implemented: files are named explicitly.
//!
//! Exit status: 0 when every test passed or was skipped, 1 when one failed,
//! 2 when a file was rejected or the command line is wrong.

const std = @import("std");
const zio = @import("zio");
const zxsh = @import("zxsh.zig");

pub const std_options: std.Options = .{ .log_level = .err };

const usage = "usage: zxsht test [--keep-temp] [--events-jsonl PATH] [--timeout DURATION] FILE...\n       zxsht check FILE...\n";

pub const TestOption = enum { keep_temp, events_jsonl, timeout, unknown, file };

pub fn testOption(arg: []const u8) TestOption {
    if (std.mem.eql(u8, arg, "--keep-temp")) return .keep_temp;
    if (std.mem.eql(u8, arg, "--events-jsonl")) return .events_jsonl;
    if (std.mem.eql(u8, arg, "--timeout")) return .timeout;
    return if (std.mem.startsWith(u8, arg, "-")) .unknown else .file;
}

const Totals = struct {
    passed: u32 = 0,
    failed: u32 = 0,
    skipped: u32 = 0,
    rejected_files: u32 = 0,
};

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.gpa;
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

    const argv = try init.minimal.args.toSlice(arena);
    if (argv.len >= 3 and std.mem.eql(u8, argv[1], "check")) return check(arena, io, init.environ_map, &err.interface, argv[2..]);
    if (argv.len < 2 or !std.mem.eql(u8, argv[1], "test")) {
        try err.interface.writeAll(usage);
        return 2;
    }
    var events_path: ?[]const u8 = null;
    var keep_temp = false;
    var limit = default_test_limit;
    var files: std.ArrayList([]const u8) = .empty;
    var i: usize = 2;
    while (i < argv.len) : (i += 1) {
        const option = testOption(argv[i]);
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
        if (option == .timeout) {
            i += 1;
            if (i == argv.len) {
                try err.interface.writeAll(usage);
                return 2;
            }
            if (std.mem.eql(u8, argv[i], "none") or std.mem.eql(u8, argv[i], "0")) {
                limit = null;
            } else {
                limit = parseDuration(argv[i]) orelse {
                    try err.interface.writeAll(usage);
                    return 2;
                };
                if (limit.?.nanoseconds == 0) limit = null;
            }
            continue;
        }
        try files.append(arena, argv[i]);
    }
    if (files.items.len == 0) {
        try err.interface.writeAll(usage);
        return 2;
    }

    var events: std.Io.Writer.Allocating = .init(arena);
    const executable = std.process.executablePathAlloc(io, arena) catch "zxsht";
    // Nested scripts run with the zxsh installed beside this zxsht.
    const xsh_bin = try std.fs.path.join(arena, &.{ std.fs.path.dirname(executable) orelse ".", "zxsh" });
    const temp_base = init.environ_map.get("TMPDIR") orelse "/tmp";
    var totals: Totals = .{};
    const run_nanos = std.Io.Timestamp.now(io, .real).toNanoseconds();
    for (files.items) |path| {
        try runFile(.{
            .gpa = gpa,
            .arena = arena,
            .io = io,
            .out = &out.interface,
            .err = &err.interface,
            .events = &events.writer,
            .executable = executable,
            .env = init.environ_map,
            .xsh_bin = xsh_bin,
            .temp_base = temp_base,
            .test_limit = limit,
            .keep_temp = keep_temp,
            .run_nanos = run_nanos,
        }, path, &totals);
    }
    const verdict = if (totals.failed == 0 and totals.rejected_files == 0) "ok" else "FAILED";
    try out.interface.print("test result: {s}. {d} passed; {d} failed; {d} skipped\n", .{ verdict, totals.passed, totals.failed, totals.skipped });
    if (events_path) |path| {
        std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = events.written() }) catch |e| {
            try err.interface.print("zxsht: cannot write {s}: {s}\n", .{ path, @errorName(e) });
            return 2;
        };
    }
    if (totals.rejected_files != 0) return 2;
    return if (totals.failed == 0) 0 else 1;
}

/// Prepares each file and reports its diagnostics. Exit status 0 when all
/// check, 2 otherwise.
fn check(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, paths: []const [:0]const u8) !u8 {
    var status: u8 = 0;
    for (paths) |path| {
        const text = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(zxsh.max_source_bytes)) catch |e| {
            try err.print("zxsht: cannot read {s}: {s}\n", .{ path, @errorName(e) });
            status = 2;
            continue;
        };
        if (!std.unicode.utf8ValidateSlice(text)) {
            try err.print("zxsht: {s} is not valid UTF-8\n", .{path});
            status = 2;
            continue;
        }
        switch (zxsh.prepareScript(arena, io, env, path, text, .run) catch |e| switch (e) {
            error.VerificationFailed => {
                try err.print("zxsht: internal error: {s} failed verification\n", .{path});
                status = 2;
                continue;
            },
            else => |other| return other,
        }) {
            .rejected => |r| {
                try zxsh.diag.renderAll(err, r.source, r.diagnostics);
                status = 2;
            },
            .program => {},
        }
    }
    return status;
}

const Run = struct {
    gpa: std.mem.Allocator,
    arena: std.mem.Allocator,
    io: std.Io,
    out: *std.Io.Writer,
    err: *std.Io.Writer,
    events: *std.Io.Writer,
    executable: []const u8,
    env: *const std.process.Environ.Map,
    xsh_bin: []const u8,
    /// Where each test's temporary root is made.
    temp_base: []const u8,
    test_limit: ?std.Io.Duration,
    keep_temp: bool,
    run_nanos: i96,
};

/// XSH's default time limit for one native test.
const default_test_limit: ?std.Io.Duration = .fromSeconds(120);

/// A `--timeout` value as whole milliseconds, seconds, minutes, or hours.
fn parseDuration(text: []const u8) ?std.Io.Duration {
    const unit: i64, const digits = if (std.mem.endsWith(u8, text, "ms"))
        .{ std.time.ns_per_ms, text[0 .. text.len - 2] }
    else if (std.mem.endsWith(u8, text, "s"))
        .{ std.time.ns_per_s, text[0 .. text.len - 1] }
    else if (std.mem.endsWith(u8, text, "m"))
        .{ std.time.ns_per_min, text[0 .. text.len - 1] }
    else if (std.mem.endsWith(u8, text, "h"))
        .{ std.time.ns_per_hour, text[0 .. text.len - 1] }
    else
        return null;
    const n = std.fmt.parseInt(i64, digits, 10) catch return null;
    if (n < 0) return null;
    const ns = std.math.mul(i64, n, unit) catch return null;
    return .fromNanoseconds(ns);
}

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
    const prepared = zxsh.prepareScript(run.arena, run.io, run.env, path, text, .tests) catch |e| switch (e) {
        error.VerificationFailed => {
            try run.err.print("zxsht: internal error: {s} failed verification\n", .{path});
            totals.rejected_files += 1;
            try event(run.events, .{ .event = "file_rejected", .file = path, .reason = "internal" });
            return;
        },
        else => |other| return other,
    };
    switch (prepared) {
        .rejected => |r| {
            try zxsh.diag.renderAll(run.err, r.source, r.diagnostics);
            totals.rejected_files += 1;
            const unsupported = for (r.diagnostics) |d| {
                if (std.mem.eql(u8, d.code, "zxsh.unsupported")) break true;
            } else false;
            try event(run.events, .{ .event = "file_rejected", .file = path, .reason = if (unsupported) "unsupported" else "rejected" });
        },
        .program => |p| for (p.ir.functions, 0..) |f, index| {
            if (f.kind != .@"test") continue;
            const id = try std.fmt.allocPrint(run.arena, "{s}::{s}", .{ path, f.name });
            var captured_out: std.Io.Writer.Allocating = .init(run.gpa);
            defer captured_out.deinit();
            var captured_err: std.Io.Writer.Allocating = .init(run.gpa);
            defer captured_err.deinit();
            const temp_root = try makeTempRoot(run, f.name);
            // Removing the root is best effort: a test may leave it unremovable,
            // and its outcome is already decided.
            defer if (!run.keep_temp) { std.Io.Dir.cwd().deleteTree(run.io, temp_root) catch {}; };
            var records: std.ArrayList(zxsh.eval.InvocationRecord) = .empty;
            var clock: zxsh.eval.TestClock = .{ .started = .now(run.io, .awake), .limit = run.test_limit };
            const outcome = try zxsh.eval.runTest(run.arena, .{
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
                    .records = if (run.keep_temp) &records else null,
                    .deadline = clock.deadline(),
                    .clock = &clock,
                },
            }, p.ir, @intCast(index), f.name);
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

fn event(w: *std.Io.Writer, value: anytype) !void {
    try std.json.Stringify.value(value, .{}, w);
    try w.writeByte('\n');
}
