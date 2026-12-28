//! `zxsh SCRIPT [ARG...]`: checks the whole script, lowers it to indexed IR,
//! verifies that IR, and only then executes it. Exit status 2 means the
//! script was rejected before any of it ran.

const std = @import("std");
const zio = @import("zio");
const zxsh = @import("zxsh.zig");
const test_linux_fake = @import("test_linux_fake.zig");
const test_unix_fake = @import("test_unix_fake.zig");

pub const std_options: std.Options = .{ .log_level = .err };

const min_main_stack = 2 * 1024 * 1024;
const stack_room = 1024 * 1024;

/// The version, then the source revision that the build was given, as in XSH.
const version_line = "xsh 0.0.1" ++ (if (@import("zxsh_options").source_revision) |revision| " (" ++ revision ++ ")" else "") ++ "\n";

const help = @embedFile("xsht_reference/xsh-help.txt");

extern "c" fn strerror(c_int) [*:0]const u8;

fn launcherOutput(out: *@import("CheckedStdout.zig"), err: *std.Io.Writer, text: []const u8) !u8 {
    if (out.absent) return 0;
    try out.interface.writeAll(text);
    const code = out.flushChecked() orelse return 0;
    const number = @intFromEnum(code);
    err.print("xsh: failed to write stdout: {s} (os error {d})\n", .{ std.mem.span(strerror(number)), number }) catch return 1;
    err.flush() catch return 1;
    return 1;
}

fn optionError(option: []const u8) ?[]const u8 {
    const word = std.meta.stringToEnum(enum {
        @"-i", @"--interactive", @"--pid1", @"--trace", @"--raw", @"--trace-format",
        @"--trace-file", @"--syscalls", @"--trace-top-syscalls", @"--trace-limit", run, check, fmt, lint, ast, trace,
    }, option) orelse return null;
    return switch (word) {
        .@"-i", .@"--interactive" => "interactive mode moved to \x60xshi\x60; run \x60xshi\x60 instead",
        .@"--pid1" => "PID 1 mode is not supported by \x60xsh\x60",
        .@"--trace", .@"--raw", .@"--trace-format", .@"--trace-file", .@"--syscalls", .@"--trace-top-syscalls", .@"--trace-limit" =>
            "trace options moved to \x60xsht trace\x60; run \x60xsht trace SCRIPT [ARGS...]\x60",
        .run, .check, .fmt, .lint, .ast, .trace => "xsh does not take subcommands; use xsht for tools",
    };
}

fn recordShutdown(signal: std.posix.SIG) callconv(.c) void {
    const errno = std.c._errno();
    const saved_errno = errno.*;
    defer errno.* = saved_errno;
    zxsh.eval.shutdown.record(@intCast(@intFromEnum(signal)));
}

/// Inherited ignored SIGINT and SIGTERM stay ignored. SIGCHLD must retain child exit statuses.
pub fn installShutdownHandlers() void {
    zxsh.eval.shutdown.clear();
    std.posix.sigaction(.CHLD, &.{ .handler = .{ .handler = std.posix.SIG.DFL }, .mask = std.posix.sigemptyset(), .flags = 0 }, null);
    const action: std.posix.Sigaction = .{ .handler = .{ .handler = recordShutdown }, .mask = std.posix.sigemptyset(), .flags = std.posix.SA.RESTART };
    for ([_]std.posix.SIG{ .INT, .TERM }) |signal| {
        var previous: std.posix.Sigaction = undefined;
        std.posix.sigaction(signal, &action, &previous);
        if (previous.handler.handler == std.posix.SIG.IGN) std.posix.sigaction(signal, &previous, null);
    }
}

pub fn main(init: std.process.Init.Minimal) !u8 {
    return @import("cli_main.zig").run(init, run);
}

fn run(argv_source: std.process.Args, env: *std.process.Environ.Map, gpa: std.mem.Allocator) !u8 {
    return runScript(argv_source, env, gpa, false);
}

const ScriptThread = struct {
    result: anyerror!u8 = undefined,

    fn run(self: *ScriptThread, argv_source: std.process.Args, env: *std.process.Environ.Map, gpa: std.mem.Allocator, faked: bool) void {
        self.result = runScriptInner(argv_source, env, gpa, faked);
    }
};

/// Has the kernel give the main stack its room now. It grows on demand, and
/// under a memory limit that the heap has used up it can't: zxsh then died of
/// SIGSEGV on its way to report the failed allocation. Only one page is written.
fn reserveStack() void {
    const page: *volatile u8 = @ptrFromInt(@frameAddress() - stack_room);
    page.* = 0;
}

/// Runs a script as `zxsh` does. With `faked`, argv is
/// `zxsht __test-fake-run [--fake linux | --fake linux.KEY=VALUE]... SCRIPT -- [ARG...]`
/// and the script runs with the `linux` test fake installed.
pub fn runScript(argv_source: std.process.Args, env: *std.process.Environ.Map, gpa: std.mem.Allocator, faked: bool) !u8 {
    if (comptime @import("builtin").os.tag == .linux) {
        if (std.posix.getrlimit(.STACK)) |limit| {
            // Leave the inherited limit intact for the script and its subprocesses.
            if (limit.cur < min_main_stack) {
                var script: ScriptThread = .{};
                const thread = try std.Thread.spawn(.{}, ScriptThread.run, .{ &script, argv_source, env, gpa, faked });
                thread.join();
                return script.result;
            }
            reserveStack();
        } else |_| {}
    }
    return runScriptInner(argv_source, env, gpa, faked);
}

/// Pool workers only make system calls. How many of them start varies from run to run, and a limit on
/// address space (`ulimit -v`) counts their stacks in full, so what one takes has to be small.
const pool_stack = 1024 * 1024;

noinline fn runScriptInner(argv_source: std.process.Args, env: *std.process.Environ.Map, gpa: std.mem.Allocator, faked: bool) !u8 {
    installShutdownHandlers();
    const stdin_closed = try descriptorClosed(0);
    if (stdin_closed and std.c.open("/dev/null", .{ .ACCMODE = .RDONLY }) != 0) return error.Unexpected;
    const stdout_absent = try descriptorClosed(1);
    if (stdout_absent and std.c.open("/dev/null", .{ .ACCMODE = .WRONLY }) != 1) return error.Unexpected;
    const stderr_closed = try descriptorClosed(2);
    if (stderr_closed and std.c.open("/dev/null", .{ .ACCMODE = .WRONLY }) != 2) return error.Unexpected;
    const runtime = if (lowDescriptorLimit()) null else try zio.Runtime.init(gpa, .{ .thread_pool = .{ .stack_size = pool_stack } });
    defer if (runtime) |rt| rt.deinit();
    var threaded: std.Io.Threaded = if (runtime == null) .init(gpa, .{ .argv0 = .init(argv_source) }) else undefined;
    defer if (runtime == null) threaded.deinit();
    const io = if (runtime) |rt| rt.io() else threaded.io();

    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const argv = try argv_source.toSlice(arena);

    const out_buffer = try arena.alloc(u8, 64 * 1024);
    const err_buffer = try arena.alloc(u8, 16 * 1024);
    var out = std.Io.File.stdout().writerStreaming(io, out_buffer);
    var ordinary_out: @import("cli_stdout.zig") = .{ .file = &out };
    var script_out: @import("CheckedStdout.zig") = .{ .allocator = gpa, .ordinary = &ordinary_out.interface, .absent = stdout_absent };
    defer script_out.deinit();
    var err = std.Io.File.stderr().writerStreaming(io, err_buffer);

    var rest: []const [:0]const u8 = argv[@min(argv.len, @as(usize, if (faked) 2 else 1))..];
    var linux_fake: ?test_linux_fake.Fake = null;
    var unix_fake: ?test_unix_fake.Fake = null;
    if (faked) while (rest.len >= 2 and std.mem.eql(u8, rest[0], "--fake")) : (rest = rest[2..]) {
        const setting = rest[1];
        const dot = std.mem.indexOfScalar(u8, setting, '.') orelse setting.len;
        const linux = std.mem.eql(u8, setting[0..dot], "linux");
        const unix = std.mem.eql(u8, setting[0..dot], "unix");
        if (!linux and !unix) {
            try err.interface.print("xsht: unknown fake module '{s}'\n", .{setting[0..dot]});
            try err.interface.flush();
            return 2;
        }
        if (linux and linux_fake == null) linux_fake = .{};
        if (unix and unix_fake == null) unix_fake = .{};
        if (dot == setting.len) continue;
        const assignment = setting[dot + 1 ..];
        const equals = std.mem.indexOfScalar(u8, assignment, '=') orelse {
            try err.interface.print("xsht: fake setting '{s}' is not MODULE.KEY=VALUE\n", .{setting});
            try err.interface.flush();
            return 2;
        };
        const key = assignment[0..equals];
        const value = assignment[equals + 1 ..];
        const rejected = if (linux) try linux_fake.?.set(arena, key, value) else try unix_fake.?.set(arena, io, key, value);
        if (rejected) |message| {
            try err.interface.print("xsht: {s}\n", .{message});
            try err.interface.flush();
            return 2;
        }
    };
    const show_help = !faked and (rest.len == 0 or std.mem.eql(u8, rest[0], "--help") or std.mem.eql(u8, rest[0], "-h"));
    const startup = !faked and rest.len != 0 and std.mem.eql(u8, rest[0], "--startup");
    const version = !faked and rest.len != 0 and (std.mem.eql(u8, rest[0], "--version") or std.mem.eql(u8, rest[0], "-V"));
    if (show_help or startup or version) {
        for (rest, 1..) |argument, index| {
            if (std.unicode.utf8ValidateSlice(argument)) continue;
            try err.interface.print("xsh: argument {d} is not valid UTF-8\n", .{index});
            try err.interface.flush();
            return 2;
        }
        if (show_help) return launcherOutput(&script_out, &err.interface, help);
        if (rest.len != 1) {
            try err.interface.print("xsh: {s} does not take arguments\n", .{rest[0]});
            try err.interface.flush();
            return 2;
        }
        if (version) return launcherOutput(&script_out, &err.interface, version_line);
    }
    const leading_separator = rest.len != 0 and std.mem.eql(u8, rest[0], "--");
    if (leading_separator) rest = rest[1..];
    if (rest.len == 0) {
        try err.interface.writeAll(if (!faked and leading_separator) "xsh: SCRIPT is required after \x60--\x60\n" else "usage: zxsh SCRIPT [ARG...]\n");
        try err.interface.flush();
        return 2;
    }
    if (!std.unicode.utf8ValidateSlice(rest[0])) {
        try err.interface.writeAll(if (!faked and leading_separator) "xsh: argument 2 is not valid UTF-8\n" else "xsh: argument 1 is not valid UTF-8\n");
        try err.interface.flush();
        return 2;
    }
    if (!faked and !leading_separator and !startup) {
        if (optionError(rest[0])) |message| {
            try err.interface.print("xsh: {s}\n", .{message});
            try err.interface.flush();
            return 2;
        }
        if (std.mem.startsWith(u8, rest[0], "-")) {
            try err.interface.print("xsh: unknown xsh option '{s}'\n", .{rest[0]});
            try err.interface.flush();
            return 2;
        }
    }
    const operands = if (startup) rest[1..1] else if (!leading_separator and rest.len > 1 and std.mem.eql(u8, rest[1], "--")) rest[2..] else rest[1..];
    const args = try arena.alloc([]const u8, operands.len);
    for (operands, args) |a, *slot| slot.* = a;

    const observation: ?struct { file: std.Io.File, brief: bool } = if (env.get(zxsh.eval.preparation_observation_env)) |value| observation: {
        if (!std.mem.startsWith(u8, value, "fd:")) break :observation null;
        const fd = std.fmt.parseInt(std.posix.fd_t, value[3..], 10) catch break :observation null;
        const file: std.Io.File = .{ .handle = fd, .flags = .{ .nonblocking = true } };
        const header = zxsh.eval.readPreparationHeader(io, file) orelse break :observation null;
        const offset = zxsh.eval.preparation_observation_prefix.len;
        const original = try arena.alloc(u8, header.size - offset);
        const count = file.readPositionalAll(io, original, offset) catch break :observation null;
        if (count != original.len) break :observation null;
        if (original.len == 0 or (original[0] != '0' and original[0] != '1') or (original[0] == '0' and original.len != 1)) break :observation null;
        if (original[0] == '0') {
            _ = env.swapRemove(zxsh.eval.preparation_observation_env);
        } else try env.put(zxsh.eval.preparation_observation_env, original[1..]);
        break :observation .{ .file = file, .brief = header.brief };
    } else null;
    const result = zxsh.runScript(.{
        .gpa = gpa,
        .arena = arena,
        .io = io,
        .out = &script_out.interface,
        .err = &err.interface,
        .path = if (startup) "/dev/null" else rest[0],
        .args = args,
        .arg_number_start = 2,
        .env = env,
        .stdout_file = .stdout(),
        .stderr_file = .stderr(),
        .stdin_closed = stdin_closed,
        .stderr_closed = stderr_closed,
        .checked_stdout = &script_out,
        .preparation_observation = if (observation) |observed| observed.file else null,
        .brief_preparation_refusal = if (observation) |observed| observed.brief else false,
        .linux_fake = linux_fake,
        .unix_fake = unix_fake,
    }) catch |failure| switch (failure) {
        error.Canceled => @as(u8, 1),
        else => return failure,
    };
    if (unix_fake) |fake| {
        if (fake.replay) |replay| {
            if (try replay.finish(arena)) |message| {
                try err.interface.print("xsh: unix-fake-replay: {s}\n", .{message});
                try err.interface.flush();
                return @max(result, 1);
            }
        }
    }
    return result;
}

fn lowDescriptorLimit() bool {
    if (@import("builtin").os.tag != .linux) return false;
    const limit = std.posix.getrlimit(.NOFILE) catch return false;
    // Leave small descriptor budgets to the script rather than spending
    // part of them on the runtime's io_uring and notification descriptors.
    return limit.cur <= 128;
}

fn descriptorClosed(fd: std.posix.fd_t) !bool {
    return switch (std.c.errno(std.c.fcntl(fd, std.posix.F.GETFD))) {
        .SUCCESS => false,
        .BADF => true,
        else => error.Unexpected,
    };
}
