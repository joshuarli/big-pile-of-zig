//! `zxsh SCRIPT [ARG...]`: checks the whole script, lowers it to indexed IR,
//! verifies that IR, and only then executes it. Exit status 2 means the
//! script was rejected before any of it ran.

const std = @import("std");
const zio = @import("zio");
const zxsh = @import("zxsh.zig");
const test_linux_fake = @import("test_linux_fake.zig");

pub const std_options: std.Options = .{ .log_level = .err };

fn recordShutdown(signal: std.posix.SIG) callconv(.c) void {
    const errno = std.c._errno();
    const saved_errno = errno.*;
    defer errno.* = saved_errno;
    zxsh.eval.shutdown.record(@intCast(@intFromEnum(signal)));
}

/// XSH SPEC 12.1: inherited ignored `SIGINT` and `SIGTERM` stay ignored.
pub fn installShutdownHandlers() void {
    zxsh.eval.shutdown.clear();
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

/// Runs a script as `zxsh` does. With `faked`, argv is
/// `zxsht __test-fake-run [--fake linux | --fake linux.KEY=VALUE]... SCRIPT -- [ARG...]`
/// and the script runs with the `linux` test fake installed.
pub fn runScript(argv_source: std.process.Args, env: *std.process.Environ.Map, gpa: std.mem.Allocator, faked: bool) !u8 {
    installShutdownHandlers();
    const stdin_closed = try descriptorClosed(0);
    if (stdin_closed and std.c.open("/dev/null", .{ .ACCMODE = .RDONLY }) != 0) return error.Unexpected;
    const stdout_absent = try descriptorClosed(1);
    if (stdout_absent and std.c.open("/dev/null", .{ .ACCMODE = .WRONLY }) != 1) return error.Unexpected;
    var runtime = try zio.Runtime.init(gpa, .{});
    defer runtime.deinit();
    const io = runtime.io();

    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const argv = try argv_source.toSlice(arena);

    var out_buffer: [64 * 1024]u8 = undefined;
    var err_buffer: [16 * 1024]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(io, &out_buffer);
    var ordinary_out: @import("cli_stdout.zig") = .{ .file = &out };
    var script_out: @import("CheckedStdout.zig") = .{ .allocator = gpa, .ordinary = &ordinary_out.interface, .absent = stdout_absent };
    defer script_out.deinit();
    var err = std.Io.File.stderr().writerStreaming(io, &err_buffer);

    var rest: []const [:0]const u8 = argv[@min(argv.len, @as(usize, if (faked) 2 else 1))..];
    var linux_fake: ?test_linux_fake.Fake = null;
    if (faked) while (rest.len >= 2 and std.mem.eql(u8, rest[0], "--fake")) : (rest = rest[2..]) {
        const setting = rest[1];
        const dot = std.mem.indexOfScalar(u8, setting, '.') orelse setting.len;
        if (!std.mem.eql(u8, setting[0..dot], "linux")) {
            try err.interface.print("xsht: unknown fake module '{s}'\n", .{setting[0..dot]});
            try err.interface.flush();
            return 2;
        }
        if (linux_fake == null) linux_fake = .{};
        if (dot == setting.len) continue;
        const assignment = setting[dot + 1 ..];
        const equals = std.mem.indexOfScalar(u8, assignment, '=') orelse {
            try err.interface.print("xsht: fake setting '{s}' is not MODULE.KEY=VALUE\n", .{setting});
            try err.interface.flush();
            return 2;
        };
        if (try linux_fake.?.set(arena, assignment[0..equals], assignment[equals + 1 ..])) |message| {
            try err.interface.print("xsht: {s}\n", .{message});
            try err.interface.flush();
            return 2;
        }
    };
    const leading_separator = rest.len != 0 and std.mem.eql(u8, rest[0], "--");
    if (leading_separator) rest = rest[1..];

    if (!leading_separator) {
        const word = if (rest.len == 0) "" else rest[0];
        const startup = std.mem.eql(u8, word, "--startup");
        const help = rest.len == 0 or std.mem.eql(u8, word, "--help") or std.mem.eql(u8, word, "-h");
        if (startup or help) {
            for (rest, 1..) |argument, index| {
                if (std.unicode.utf8ValidateSlice(argument)) continue;
                try err.interface.print("xsh: argument {d} is not valid UTF-8\n", .{index});
                try err.interface.flush();
                return 2;
            }
            if (help) {
                try out.interface.writeAll(@embedFile("xsht_reference/xsh-help.txt"));
                try out.interface.flush();
            }
            return 0;
        }
        const message: ?[]const u8 = if (std.mem.eql(u8, word, "-i") or std.mem.eql(u8, word, "--interactive"))
            "interactive mode moved to `xshi`; run `xshi` instead"
        else if (std.mem.eql(u8, word, "--pid1"))
            "PID 1 mode is not supported by `xsh`"
        else if (traceOption(word))
            "trace options moved to `xsht trace`; run `xsht trace SCRIPT [ARGS...]`"
        else if (removedSubcommand(word))
            "xsh does not take subcommands; use xsht for tools"
        else
            null;
        if (message) |text| {
            try err.interface.print("xsh: {s}\n", .{text});
            try err.interface.flush();
            return 2;
        }
        if (std.unicode.utf8ValidateSlice(word) and std.mem.startsWith(u8, word, "-")) {
            try err.interface.print("xsh: unknown xsh option '{s}'\n", .{word});
            try err.interface.flush();
            return 2;
        }
    }
    if (rest.len == 0) {
        try err.interface.writeAll("xsh: SCRIPT is required after `--`\n");
        try err.interface.flush();
        return 2;
    }
    if (!std.unicode.utf8ValidateSlice(rest[0])) {
        try err.interface.print("xsh: argument {d} is not valid UTF-8\n", .{@as(usize, if (leading_separator) 2 else 1)});
        try err.interface.flush();
        return 2;
    }
    const operands = if (!leading_separator and rest.len > 1 and std.mem.eql(u8, rest[1], "--")) rest[2..] else rest[1..];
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
    return zxsh.runScript(.{
        .gpa = gpa,
        .arena = arena,
        .io = io,
        .out = &script_out.interface,
        .err = &err.interface,
        .path = rest[0],
        .args = args,
        .arg_number_start = 2,
        .env = env,
        .stdout_file = .stdout(),
        .stderr_file = .stderr(),
        .stdin_closed = stdin_closed,
        .checked_stdout = &script_out,
        .preparation_observation = if (observation) |observed| observed.file else null,
        .brief_preparation_refusal = if (observation) |observed| observed.brief else false,
        .linux_fake = linux_fake,
    }) catch |failure| switch (failure) {
        error.Canceled => 1,
        else => return failure,
    };
}

fn descriptorClosed(fd: std.posix.fd_t) !bool {
    return switch (std.c.errno(std.c.fcntl(fd, std.posix.F.GETFD))) {
        .SUCCESS => false,
        .BADF => true,
        else => error.Unexpected,
    };
}

fn traceOption(word: []const u8) bool {
    for ([_][]const u8{ "--trace", "--raw", "--trace-format", "--trace-file", "--syscalls", "--trace-top-syscalls" }) |option| {
        if (std.mem.eql(u8, word, option)) return true;
    }
    return false;
}

fn removedSubcommand(word: []const u8) bool {
    for ([_][]const u8{ "run", "check", "fmt", "lint", "ast", "trace" }) |command| {
        if (std.mem.eql(u8, word, command)) return true;
    }
    return false;
}
