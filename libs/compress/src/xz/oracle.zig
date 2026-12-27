//! Command-line driver for the xz oracles: liblzma's `xz` CLI reads what
//! this port writes, and this port reads liblzma's and 7-Zip's streams.
//! It is a test tool, not part of the codec: it reads whole files into an
//! arena, which the codec's whole-buffer API already takes by slice.
//!
//! Usage:
//!   xz-oracle encode <input-file> <level> [block-size] > stream
//!   xz-oracle encode-filters <input-file> <chain> > stream
//!   xz-oracle encode-lzma <input-file> <level> > .lzma
//!   xz-oracle decode <stream-file> <cap-bytes> > out
//!   xz-oracle decode-lzma <file> <cap-bytes> > out
//!
//! A chain is `delta=<distance>` then branch converters by name (`x86`,
//! `powerpc`, `ia64`, `arm`, `armthumb`, `sparc`, `arm64`, `riscv`), in
//! the order they were applied. Exit 1 on a codec error, error name on stderr.

const std = @import("std");
const Io = std.Io;
const print = std.debug.print;
const compress = @import("compress");
const xz = compress.xz;
const lzma = compress.lzma;

const max_len = 1 << 30;

fn levelOf(text: []const u8) !u4 {
    const n = std.fmt.parseInt(u4, text, 10) catch return error.BadArguments;
    if (n > 9) return error.BadArguments;
    return n;
}

fn bcjOf(name: []const u8) ?xz.Bcj {
    const kinds = [_]xz.Bcj{ .x86, .powerpc, .ia64, .arm, .armthumb, .sparc, .arm64, .riscv };
    for (kinds) |kind| if (std.mem.eql(u8, @tagName(kind), name)) return kind;
    return null;
}

fn filtersOf(text: []const u8) ![]const xz.Filter {
    const arena = std.heap.page_allocator;
    var list: std.ArrayList(xz.Filter) = .empty;
    errdefer list.deinit(arena);
    var it = std.mem.splitScalar(u8, text, ',');
    while (it.next()) |part| {
        if (part.len == 0) continue;
        if (std.mem.startsWith(u8, part, "delta=")) {
            const distance = std.fmt.parseInt(u16, part["delta=".len..], 10) catch return error.BadArguments;
            try list.append(arena, .{ .delta = distance });
        } else {
            const kind = bcjOf(part) orelse return error.BadArguments;
            try list.append(arena, .{ .bcj = .{ .kind = kind, .start = 0 } });
        }
    }
    return list.toOwnedSlice(arena);
}

pub fn main(init: std.process.Init) !u8 {
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 3) {
        print("usage: xz-oracle encode|encode-filters|encode-lzma|decode|decode-lzma ...\n", .{});
        return 1;
    }

    var read_buffer: [64 * 1024]u8 = undefined;
    const file = try Io.Dir.cwd().openFile(io, args[2], .{ .allow_directory = false, .follow_symlinks = true });
    var file_reader: Io.File.Reader = .init(file, io, &read_buffer);
    var write_buffer: [64 * 1024]u8 = undefined;
    var stdout_writer: Io.File.Writer = .init(.stdout(), io, &write_buffer);

    if (std.mem.eql(u8, args[1], "encode") or std.mem.eql(u8, args[1], "encode-filters")) {
        const source = try file_reader.interface.allocRemaining(arena, .limited(max_len));
        var options: xz.Compressor.Options = if (std.mem.eql(u8, args[1], "encode"))
            .{ .lzma = .preset(try levelOf(args[3]), false) }
        else
            .{ .filters = try filtersOf(args[3]) };
        options.max_input = .fromRaw(source.len);
        if (std.mem.eql(u8, args[1], "encode") and args.len >= 5) {
            options.block_size = std.fmt.parseInt(u64, args[4], 10) catch return error.BadArguments;
        }
        const target = try arena.alloc(u8, xz.Compressor.bound(options, source.len));
        var c = xz.Compressor.init(arena, options) catch |err| {
            print("xz-oracle: init: {s}\n", .{@errorName(err)});
            return 1;
        };
        defer c.deinit();
        const len = c.compress(source, target) catch |err| {
            print("xz-oracle: {s}\n", .{@errorName(err)});
            return 1;
        };
        try stdout_writer.interface.writeAll(target[0..len]);
        try stdout_writer.interface.flush();
        return 0;
    }

    if (std.mem.eql(u8, args[1], "encode-lzma")) {
        const source = try file_reader.interface.allocRemaining(arena, .limited(max_len));
        var c = lzma.Compressor.init(arena, .preset(try levelOf(args[3]), false), null) catch |err| {
            print("xz-oracle: init: {s}\n", .{@errorName(err)});
            return 1;
        };
        defer c.deinit();
        const target = try arena.alloc(u8, lzma.Compressor.bound(.{ .alone = .{} }, source.len));
        const len = c.compress(source, target, .{ .alone = .{} }) catch |err| {
            print("xz-oracle: {s}\n", .{@errorName(err)});
            return 1;
        };
        try stdout_writer.interface.writeAll(target[0..len]);
        try stdout_writer.interface.flush();
        return 0;
    }

    if (std.mem.eql(u8, args[1], "decode") or std.mem.eql(u8, args[1], "decode-lzma")) {
        if (args.len != 4) return error.BadArguments;
        const cap = std.fmt.parseInt(usize, args[3], 10) catch return error.BadArguments;
        const source = try file_reader.interface.allocRemaining(arena, .limited(max_len));
        const target = try arena.alloc(u8, cap);
        const got = if (std.mem.eql(u8, args[1], "decode")) blk: {
            var d: xz.Decompressor = .init;
            break :blk d.decompress(source, target, .{}) catch |err| {
                print("xz-oracle: {s}\n", .{@errorName(err)});
                return 1;
            };
        } else blk: {
            var d: lzma.Decompressor = .init;
            break :blk d.decompressAlone(source, target, .{}) catch |err| {
                print("xz-oracle: {s}\n", .{@errorName(err)});
                return 1;
            };
        };
        try stdout_writer.interface.writeAll(target[0..got.out_len]);
        try stdout_writer.interface.flush();
        return 0;
    }

    print("xz-oracle: unknown mode '{s}'\n", .{args[1]});
    return 1;
}
