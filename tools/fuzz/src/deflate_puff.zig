//! Port of squeek502/zig-std-lib-fuzzing's `deflate-puff` harness.
//!
//! Reads one raw DEFLATE stream from stdin. Puff, Mark Adler's independent
//! reference inflater, decides accept/reject and the decoded bytes; this
//! repository's `compress.flate` decoder must agree. Exits 0 on agreement and
//! 1 on disagreement, printing the mismatch to stderr.

const std = @import("std");
const compress = @import("compress");
const c = @import("puff_c");

fn zigRejects(input: []const u8) bool {
    var tiny: [1]u8 = undefined;
    _ = compress.flate.decode.decompress(input, &tiny, null) catch return true;
    return false;
}

pub fn compare(arena: std.mem.Allocator, input: []const u8) !void {
    if (input.len > std.math.maxInt(c_ulong)) return error.InputTooLarge;

    var decoded_len: c_ulong = 0;
    var source_len: c_ulong = @intCast(input.len);
    const probe = c.puff(null, &decoded_len, input.ptr, &source_len);
    if (probe != 0) {
        if (!zigRejects(input)) return error.PuffRejectedZigAccepted;
        return;
    }
    if (decoded_len > std.math.maxInt(usize)) return error.DecodedTooLarge;

    const expected = try arena.alloc(u8, @intCast(decoded_len));
    source_len = @intCast(input.len);
    const actual = c.puff(expected.ptr, &decoded_len, input.ptr, &source_len);
    if (actual != 0) return error.PuffSecondPassFailed;

    const target = try arena.alloc(u8, expected.len);
    const got = compress.flate.decode.decompress(input, target, null) catch
        return error.PuffAcceptedZigRejected;
    if (!std.mem.eql(u8, expected, target[0..got])) return error.DecodedBytesDiffer;
}

pub fn main(init: std.process.Init) !u8 {
    var backing = std.heap.ArenaAllocator.init(init.gpa);
    defer backing.deinit();
    const arena = backing.allocator();
    const io = init.io;

    var in_buffer: [64 * 1024]u8 = undefined;
    var reader = std.Io.File.stdin().reader(io, &in_buffer);
    const input = reader.interface.allocRemaining(arena, .limited(1 << 20)) catch |err| {
        std.debug.print("deflate-puff: read: {s}\n", .{@errorName(err)});
        return 2;
    };
    compare(arena, input) catch |err| {
        std.debug.print("deflate-puff: {s}\n", .{@errorName(err)});
        return 1;
    };
    return 0;
}
