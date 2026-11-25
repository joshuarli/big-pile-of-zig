const std = @import("std");
const ac = @import("aho-corasick");
const bencode = @import("bencode");
const fastmem = @import("fastmem");
const pg = @import("pg");
const quic_io = @import("quic-io");
const stdx = @import("stdx");
const tracy = @import("tracy");

comptime {
    std.debug.assert(tracy.enable);
    std.debug.assert(quic_io.Sizing(.{}).allocation_bytes != 0);
}

pub fn main() !void {
    const source = [_]u8{ 'a', 'b', 'c', 'd', 'e', 'f' };
    var copied: [source.len]u8 = undefined;
    fastmem.copy(u8, &copied, &source);
    fastmem.set(u8, copied[3..], 'x');
    if (!std.mem.eql(u8, &copied, "abcxxx")) return error.FastmemCopySetMismatch;

    std.debug.print("fastmem copy/set: {s}\n", .{copied});
    std.debug.print("consumer modules: {s} {s} {s} {s}\n", .{
        @typeName(ac.Automaton),
        @typeName(bencode.Reader),
        @typeName(pg.frame.Decoder),
        @typeName(@TypeOf(stdx.base32.encode)),
    });
}
