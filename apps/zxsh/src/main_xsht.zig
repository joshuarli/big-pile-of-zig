//! `zxsht test [--events-jsonl PATH] FILE...` runs the native tests the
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

const usage = "usage: zxsht test [--events-jsonl PATH] FILE...\n       zxsht check FILE...\n";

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
    var files: std.ArrayList([]const u8) = .empty;
    var i: usize = 2;
    while (i < argv.len) : (i += 1) {
        if (std.mem.eql(u8, argv[i], "--events-jsonl")) {
            i += 1;
            if (i == argv.len) {
                try err.interface.writeAll(usage);
                return 2;
            }
            events_path = argv[i];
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
    var totals: Totals = .{};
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
        switch (zxsh.prepareScript(arena, io, env, path, text) catch |e| switch (e) {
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
};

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
    const prepared = zxsh.prepareScript(run.arena, run.io, run.env, path, text) catch |e| switch (e) {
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
            const outcome = try zxsh.eval.runTest(run.arena, .{
                .gpa = run.gpa,
                .io = run.io,
                .out = &captured_out.writer,
                .err = &captured_err.writer,
                .executable = run.executable,
                .args = &.{},
                .env = run.env,
                .source = p.source,
            }, p.ir, @intCast(index), f.name);
            switch (outcome) {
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
