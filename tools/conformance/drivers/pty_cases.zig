// Runs the same ported XSH terminal cases against two implementations.
//
//   pty-cases <xsh-binary> <case-directory> <zig-binary>
//
// The verdicts come from an expect session owned by this driver: patterns,
// input, resizes and the whole-call deadline are identical on both sides.

const std = @import("std");
const expect = @import("expect");

const Io = std.Io;
const Regex = expect.zregex.Regex;
const Session = expect.Session;

const Case = enum { tty, dimensions, prompt, eot };
const cases = [_]Case{ .tty, .dimensions, .prompt, .eot };

fn caseName(case: Case) []const u8 {
    return @tagName(case);
}

fn match(session: *Session, allocator: std.mem.Allocator, pattern: []const u8, milliseconds: u64) !void {
    var regex = try Regex.compile(allocator, pattern);
    defer regex.deinit(allocator);
    var result = try session.expect(void, &.{.{ .tag = {}, .regex = &regex }}, expect.within(.fromMilliseconds(@intCast(milliseconds))));
    result.deinit(allocator);
}

fn runCase(
    allocator: std.mem.Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    case: Case,
    argv: []const []const u8,
) !void {
    var buffer: [4096]u8 = undefined;
    var session = try Session.spawn(io, allocator, &buffer, .{
        .argv = argv,
        .environ_map = environ_map,
        .transport = .pty,
        .window = .{ .rows = 24, .cols = 80 },
    });
    defer session.deinit();

    switch (case) {
        .tty => try match(&session, allocator, "tty=true\\r?\\n", 5000),
        .dimensions => {
            try match(&session, allocator, "24 80\\r?\\n", 5000);
            try session.setWindowSize(.{ .rows = 40, .cols = 100 });
            try match(&session, allocator, "40 100\\r?\\n", 5000);
        },
        .prompt => {
            try match(&session, allocator, "Name: ", 5000);
            try session.sendLine("josh");
            try session.sendEof();
            try match(&session, allocator, "hello josh\\r?\\n", 5000);
        },
        .eot => {
            try session.sendLine("abc");
            try session.sendEof();
            try match(&session, allocator, "read 3\\r?\\n", 5000);
        },
    }
}

fn runImplementation(
    allocator: std.mem.Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    label: []const u8,
    xsh_binary: []const u8,
    case_directory: []const u8,
    zig_binary: []const u8,
    passed: *usize,
) void {
    for (cases) |case| {
        const xsh_script = std.fs.path.join(allocator, &.{ case_directory, std.fmt.allocPrint(allocator, "{s}.xsh", .{caseName(case)}) catch @panic("OOM") }) catch @panic("OOM");
        const xsh_argv = [_][]const u8{ xsh_binary, xsh_script };
        const zig_argv = [_][]const u8{ zig_binary, caseName(case) };
        const argv: []const []const u8 = if (std.mem.eql(u8, label, "xsh")) &xsh_argv else &zig_argv;
        if (runCase(allocator, io, environ_map, case, argv)) |_| {
            std.debug.print("pty {s} {s}: PASS\n", .{ label, caseName(case) });
            passed.* += 1;
        } else |err| {
            std.debug.print("pty {s} {s}: FAIL {s}\n", .{ label, caseName(case), @errorName(err) });
        }
    }
}

pub fn main(init: std.process.Init) void {
    const allocator = init.arena.allocator();
    const args = init.minimal.args.toSlice(allocator) catch {
        std.debug.print("pty-cases: cannot read arguments\n", .{});
        std.process.exit(2);
    };
    if (args.len != 4) {
        std.debug.print("usage: pty-cases <xsh-binary> <case-directory> <zig-binary>\n", .{});
        std.process.exit(2);
    }
    var passed: usize = 0;
    runImplementation(allocator, init.io, init.environ_map, "xsh", args[1], args[2], args[3], &passed);
    runImplementation(allocator, init.io, init.environ_map, "zig", args[1], args[2], args[3], &passed);
    const total = cases.len * 2;
    std.debug.print("summary: {d}/{d} PTY cases passed\n", .{ passed, total });
    std.process.exit(if (passed == total) 0 else 1);
}
