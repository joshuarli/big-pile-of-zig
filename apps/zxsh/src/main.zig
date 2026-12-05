//! `zxsh SCRIPT [ARG...]`: checks the whole script, lowers it to indexed IR,
//! verifies that IR, and only then executes it. Exit status 2 means the
//! script was rejected before any of it ran.

const std = @import("std");
const zio = @import("zio");
const zxsh = @import("zxsh.zig");

pub const std_options: std.Options = .{ .log_level = .err };

fn recordShutdown(signal: std.posix.SIG) callconv(.c) void {
    const errno = std.c._errno();
    const saved_errno = errno.*;
    defer errno.* = saved_errno;
    zxsh.eval.shutdown.record(@intCast(@intFromEnum(signal)));
}

/// XSH SPEC 12.1: inherited ignored `SIGINT` and `SIGTERM` stay ignored.
fn installShutdownHandlers() void {
    zxsh.eval.shutdown.clear();
    const action: std.posix.Sigaction = .{ .handler = .{ .handler = recordShutdown }, .mask = std.posix.sigemptyset(), .flags = std.posix.SA.RESTART };
    for ([_]std.posix.SIG{ .INT, .TERM }) |signal| {
        var previous: std.posix.Sigaction = undefined;
        std.posix.sigaction(signal, &action, &previous);
        if (previous.handler.handler == std.posix.SIG.IGN) std.posix.sigaction(signal, &previous, null);
    }
}

pub fn main(init: std.process.Init) !u8 {
    installShutdownHandlers();
    const stdin_closed = try descriptorClosed(0);
    if (stdin_closed and std.c.open("/dev/null", .{ .ACCMODE = .RDONLY }) != 0) return error.Unexpected;
    const stdout_absent = try descriptorClosed(1);
    if (stdout_absent and std.c.open("/dev/null", .{ .ACCMODE = .WRONLY }) != 1) return error.Unexpected;
    const gpa = init.gpa;
    var runtime = try zio.Runtime.init(gpa, .{});
    defer runtime.deinit();
    const io = runtime.io();

    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const argv = try init.minimal.args.toSlice(arena);

    var out_buffer: [64 * 1024]u8 = undefined;
    var err_buffer: [16 * 1024]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(io, &out_buffer);
    var ordinary_out: @import("cli_stdout.zig") = .{ .file = &out };
    var script_out: @import("CheckedStdout.zig") = .{ .allocator = gpa, .ordinary = &ordinary_out.interface, .absent = stdout_absent };
    defer script_out.deinit();
    var err = std.Io.File.stderr().writerStreaming(io, &err_buffer);

    var rest: []const [:0]const u8 = argv[@min(argv.len, 1)..];
    const leading_separator = rest.len != 0 and std.mem.eql(u8, rest[0], "--");
    if (leading_separator) rest = rest[1..];

    if (rest.len == 0) {
        try err.interface.writeAll("usage: zxsh SCRIPT [ARG...]\n");
        try err.interface.flush();
        return 2;
    }
    if (!std.unicode.utf8ValidateSlice(rest[0])) {
        try err.interface.writeAll("xsh: argument 1 is not valid UTF-8\n");
        try err.interface.flush();
        return 2;
    }
    const operands = if (!leading_separator and rest.len > 1 and std.mem.eql(u8, rest[1], "--")) rest[2..] else rest[1..];
    const args = try arena.alloc([]const u8, operands.len);
    for (operands, args) |a, *slot| slot.* = a;

    const observation: ?std.Io.File = if (init.environ_map.get(zxsh.eval.preparation_observation_env)) |value| observation: {
        if (!std.mem.startsWith(u8, value, "fd:")) break :observation null;
        const fd = std.fmt.parseInt(std.posix.fd_t, value[3..], 10) catch break :observation null;
        if (fd < 3) break :observation null;
        const flags = std.c.fcntl(fd, std.c.F.GETFL);
        const nonblocking: c_int = @bitCast(std.posix.O{ .NONBLOCK = true });
        if (flags < 0 or flags & nonblocking == 0) break :observation null;
        const file: std.Io.File = .{ .handle = fd, .flags = .{ .nonblocking = true } };
        const info = file.stat(io) catch break :observation null;
        if (info.kind != .file or info.nlink != 0 or info.size > 65536 + zxsh.eval.preparation_observation_prefix.len) break :observation null;
        const saved = try arena.alloc(u8, @intCast(info.size));
        const size = file.readPositionalAll(io, saved, 0) catch break :observation null;
        if (size != saved.len or !std.mem.startsWith(u8, saved, zxsh.eval.preparation_observation_prefix)) break :observation null;
        const original = saved[zxsh.eval.preparation_observation_prefix.len..];
        if (original.len == 0 or (original[0] != '0' and original[0] != '1') or (original[0] == '0' and original.len != 1)) break :observation null;
        if (std.c.fcntl(fd, std.c.F.SETFD, @as(c_int, std.c.FD_CLOEXEC)) < 0) break :observation null;
        if (original[0] == '0') {
            _ = init.environ_map.swapRemove(zxsh.eval.preparation_observation_env);
        } else try init.environ_map.put(zxsh.eval.preparation_observation_env, original[1..]);
        break :observation file;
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
        .env = init.environ_map,
        .stdout_file = .stdout(),
        .stdin_closed = stdin_closed,
        .checked_stdout = &script_out,
        .preparation_observation = observation,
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
