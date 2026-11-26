//! Port of squeek502/zig-std-lib-fuzzing's `zstandard-compare` harness.
//!
//! Reads one zstd frame from stdin and writes this repository's decoded bytes
//! to stdout. `scripts/corpus_check.py` supplies the reference decision from
//! the independently built zstd implementation in CPython, so the comparison
//! is the same shape as the donor's C-versus-Zig harness without depending on
//! the donor's uninitialized zstd submodule.

const std = @import("std");
const compress = @import("compress");

pub fn decode(arena: std.mem.Allocator, input: []const u8) ![]u8 {
    if (input.len > 1 << 20) return error.InputTooLarge;
    const target = try arena.alloc(u8, 4 << 20);
    const len = try compress.zstd.decode.decompress(input, target, null);
    return target[0..len];
}

pub fn main(init: std.process.Init) !u8 {
    var backing = std.heap.ArenaAllocator.init(init.gpa);
    defer backing.deinit();
    const arena = backing.allocator();
    const io = init.io;

    var in_buffer: [64 * 1024]u8 = undefined;
    var reader = std.Io.File.stdin().reader(io, &in_buffer);
    const input = reader.interface.allocRemaining(arena, .limited(1 << 20)) catch |err| {
        std.debug.print("zstd-compare: read: {s}\n", .{@errorName(err)});
        return 2;
    };
    const decoded = decode(arena, input) catch |err| {
        std.debug.print("zstd-compare: {s}\n", .{@errorName(err)});
        return 1;
    };

    var out_buffer: [64 * 1024]u8 = undefined;
    var writer = std.Io.File.stdout().writer(io, &out_buffer);
    writer.interface.writeAll(decoded) catch |err| {
        std.debug.print("zstd-compare: write: {s}\n", .{@errorName(err)});
        return 2;
    };
    writer.interface.flush() catch |err| {
        std.debug.print("zstd-compare: flush: {s}\n", .{@errorName(err)});
        return 2;
    };
    return 0;
}
