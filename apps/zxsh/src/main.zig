//! `zxsh SCRIPT [ARG...]`: checks the whole script, lowers it to indexed IR,
//! verifies that IR, and only then executes it. Exit status 2 means the
//! script was rejected before any of it ran.

const std = @import("std");
const zio = @import("zio");
const zxsh = @import("zxsh.zig");

pub const std_options: std.Options = .{ .log_level = .err };

pub fn main(init: std.process.Init) !u8 {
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
    var err = std.Io.File.stderr().writerStreaming(io, &err_buffer);

    // POSIX arguments arrive as raw bytes; Zig does not validate them. XSH
    // refuses a non-UTF-8 argument, script operand included, before running
    // anything, numbering arguments after the program name.
    for (argv[@min(argv.len, 1)..], 1..) |arg, number| {
        if (std.unicode.utf8ValidateSlice(arg)) continue;
        try err.interface.print("xsh: argument {d} is not valid UTF-8\n", .{number});
        try err.interface.flush();
        return 2;
    }
    var rest: []const [:0]const u8 = argv[@min(argv.len, 1)..];
    if (rest.len != 0 and std.mem.eql(u8, rest[0], "--")) rest = rest[1..];

    if (rest.len == 0) {
        try err.interface.writeAll("usage: zxsh SCRIPT [ARG...]\n");
        try err.interface.flush();
        return 2;
    }
    const args = try arena.alloc([]const u8, rest.len - 1);
    for (rest[1..], args) |a, *slot| slot.* = a;

    return zxsh.runScript(.{
        .gpa = gpa,
        .arena = arena,
        .io = io,
        .out = &out.interface,
        .err = &err.interface,
        .path = rest[0],
        .args = args,
        .env = init.environ_map,
    });
}
