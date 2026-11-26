//! Command-line driver for the bzip2 oracles: the reference `bzip2` and
//! `bunzip2` programs read what this port writes, and this port reads theirs.
//!
//! Usage:
//!   bzip2-oracle encode <input-file> <level> [--concatenated] > stream
//!   bzip2-oracle decode <stream-file> > out
//!
//! Exit 1 on a codec error, error name on stderr. Test tool, not codec code.

const std = @import("std");
const Io = std.Io;
const print = std.debug.print;
const compress = @import("compress");
const bzip2 = compress.bzip2;

const max_len = 1 << 26;

pub fn main(init: std.process.Init) !u8 {
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 3) {
        print("usage: bzip2-oracle encode|decode <file> [level] [--concatenated]\n", .{});
        return 1;
    }

    var read_buffer: [64 * 1024]u8 = undefined;
    const file = try Io.Dir.cwd().openFile(io, args[2], .{ .allow_directory = false, .follow_symlinks = true });
    defer file.close(io);
    var file_reader: Io.File.Reader = .init(file, io, &read_buffer);
    var write_buffer: [64 * 1024]u8 = undefined;
    var stdout_writer: Io.File.Writer = .init(.stdout(), io, &write_buffer);

    if (std.mem.eql(u8, args[1], "encode")) {
        if (args.len < 4) return error.BadArguments;
        const level = std.fmt.parseInt(u4, args[3], 10) catch return error.BadArguments;
        if (level < 1 or level > 9) return error.BadArguments;
        const source = try file_reader.interface.allocRemaining(arena, .limited(max_len));
        const concatenated = args.len >= 5 and std.mem.eql(u8, args[4], "--concatenated");
        const encoded = bzip2.encode.compress(arena, source, .{ .level = level, .concatenated = concatenated }) catch |err| {
            print("bzip2-oracle: encode: {s}\n", .{@errorName(err)});
            return 1;
        };
        try stdout_writer.interface.writeAll(encoded);
        try stdout_writer.interface.flush();
        return 0;
    }

    if (std.mem.eql(u8, args[1], "decode")) {
        const source = try file_reader.interface.allocRemaining(arena, .limited(max_len));
        const decoded = bzip2.decode.decompress(arena, source, .{}) catch |err| {
            print("bzip2-oracle: decode: {s}\n", .{@errorName(err)});
            return 1;
        };
        try stdout_writer.interface.writeAll(decoded);
        try stdout_writer.interface.flush();
        return 0;
    }

    print("bzip2-oracle: unknown mode '{s}'\n", .{args[1]});
    return 1;
}
