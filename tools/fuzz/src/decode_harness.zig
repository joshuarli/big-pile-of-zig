//! Batch decoder harness for the differential codec fuzz lane.
//!
//! Reads a length-prefixed batch of encoded streams from stdin and writes
//! length-prefixed decode outcomes to stdout. The Python driver compares each
//! outcome with an independent reference decoder. `--plant-defect=<codec>`
//! flips one bit in the first decoded byte of that codec; it exists only so
//! the detection test can prove the driver catches a disagreeing decoder.

const std = @import("std");
const compress = @import("compress");

pub const Codec = enum(u8) {
    gzip,
    zstd,
    xz,
    lzma,
    bzip2,
};

pub const codecs = [_]Codec{ .gzip, .zstd, .xz, .lzma, .bzip2 };

pub const max_stream_len = 1 << 20;
pub const max_decoded_len = 4 << 20;
pub const max_batch = 4096;

pub const Failure = error{
    InputTooLarge,
};

/// Decodes one stream. `scratch` is caller-owned and reused across calls; the
/// result borrows it, or is allocated from `arena` for bzip2. Both stay valid
/// until the caller reuses `scratch` or deinitializes the arena. `input` is
/// borrowed. On failure nothing is returned.
pub fn decodeOne(arena: std.mem.Allocator, scratch: []u8, codec: Codec, input: []const u8) ![]u8 {
    if (input.len > max_stream_len) return Failure.InputTooLarge;
    switch (codec) {
        .gzip => {
            const len = try compress.gzip.decode.decompress(input, scratch);
            return scratch[0..len];
        },
        .zstd => {
            const len = try compress.zstd.decode.decompress(input, scratch, null);
            return scratch[0..len];
        },
        .xz => {
            var decoder: compress.xz.Decompressor = .init;
            const result = try decoder.decompress(input, scratch, .{ .streams = .one });
            return scratch[0..result.out_len];
        },
        .lzma => {
            var decoder: compress.lzma.Decompressor = .init;
            const result = try decoder.decompressAlone(input, scratch, .{});
            return scratch[0..result.out_len];
        },
        .bzip2 => return compress.bzip2.decode.decompress(arena, input, .{}),
    }
}

fn putInt(buf: []u8, value: u32) void {
    std.mem.writeInt(u32, buf[0..4], value, .little);
}

fn getInt(buf: []const u8) u32 {
    return std.mem.readInt(u32, buf[0..4], .little);
}

fn plantDefect(bytes: []u8, codec: Codec, planted: ?Codec) void {
    if (planted == null or planted.? != codec or bytes.len == 0) return;
    bytes[0] ^= 1;
}

fn runBatch(init: std.process.Init, planted: ?Codec) !void {
    const arena = init.arena.allocator();
    const io = init.io;

    var in_buffer: [64 * 1024]u8 = undefined;
    var reader = std.Io.File.stdin().reader(io, &in_buffer);
    const request = try reader.interface.allocRemaining(arena, .limited(max_batch * (max_stream_len + 8)));
    if (request.len < 4) return error.ShortRequest;
    const count = getInt(request);
    if (count > max_batch) return error.TooManyInputs;

    const scratch = try arena.alloc(u8, max_decoded_len);
    var response: std.ArrayList(u8) = .empty;
    var offset: usize = 4;
    var index: usize = 0;
    while (index < count) : (index += 1) {
        if (request.len - offset < 5) return error.ShortRequest;
        if (request[offset] >= codecs.len) return error.UnknownCodec;
        const codec: Codec = @enumFromInt(request[offset]);
        const len = getInt(request[offset + 1 ..]);
        offset += 5;
        if (len > max_stream_len or request.len - offset < len) return error.ShortRequest;
        const input = request[offset .. offset + len];
        offset += len;

        const decoded = decodeOne(arena, scratch, codec, input) catch |err| {
            const name = @errorName(err);
            try response.append(arena, 1);
            var size: [4]u8 = undefined;
            putInt(&size, @intCast(name.len));
            try response.appendSlice(arena, &size);
            try response.appendSlice(arena, name);
            continue;
        };
        plantDefect(decoded, codec, planted);
        try response.append(arena, 0);
        var size: [4]u8 = undefined;
        putInt(&size, @intCast(decoded.len));
        try response.appendSlice(arena, &size);
        try response.appendSlice(arena, decoded);
    }

    var out_buffer: [64 * 1024]u8 = undefined;
    var writer = std.Io.File.stdout().writer(io, &out_buffer);
    try writer.interface.writeAll(response.items);
    try writer.interface.flush();
}

pub fn main(init: std.process.Init) !void {
    var args = try init.minimal.args.iterateAllocator(init.gpa);
    defer args.deinit();
    _ = args.skip();

    var planted: ?Codec = null;
    while (args.next()) |arg| {
        const prefix = "--plant-defect=";
        if (!std.mem.startsWith(u8, arg, prefix)) return error.UnknownArgument;
        planted = std.meta.stringToEnum(Codec, arg[prefix.len..]) orelse return error.UnknownCodec;
    }
    try runBatch(init, planted);
}

test "decodeOne accepts every codec and plant defect changes one result" {
    var backing = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer backing.deinit();
    const arena = backing.allocator();
    const scratch = try arena.alloc(u8, max_decoded_len);
    const source = "a differential fuzz seed";

    var gzip_buf: [256]u8 = undefined;
    const gzip_len = try compress.gzip.encode.compress(source, &gzip_buf, .{});
    var zstd_buf: [256]u8 = undefined;
    const zstd_len = try compress.zstd.encode.compress(source, &zstd_buf, .{});
    const xz_options: compress.xz.Compressor.Options = .{ .lzma = .preset(6, false) };
    var xz_compressor = try compress.xz.Compressor.init(arena, xz_options);
    defer xz_compressor.deinit();
    const xz_buf = try arena.alloc(u8, compress.xz.Compressor.bound(xz_options, source.len));
    const xz_len = try xz_compressor.compress(source, xz_buf);
    var lzma_compressor = try compress.lzma.Compressor.init(arena, .preset(6, false), null);
    defer lzma_compressor.deinit();
    const lzma_buf = try arena.alloc(u8, compress.lzma.Compressor.bound(.{ .alone = .{} }, source.len));
    const lzma_len = try lzma_compressor.compress(source, lzma_buf, .{ .alone = .{} });
    const bzip2_buf = try compress.bzip2.encode.compress(arena, source, .{ .level = 9 });

    const encoded = [_]struct { codec: Codec, bytes: []const u8 }{
        .{ .codec = .gzip, .bytes = gzip_buf[0..gzip_len] },
        .{ .codec = .zstd, .bytes = zstd_buf[0..zstd_len] },
        .{ .codec = .xz, .bytes = xz_buf[0..xz_len] },
        .{ .codec = .lzma, .bytes = lzma_buf[0..lzma_len] },
        .{ .codec = .bzip2, .bytes = bzip2_buf },
    };
    for (encoded) |row| {
        const decoded = try decodeOne(arena, scratch, row.codec, row.bytes);
        try std.testing.expectEqualStrings(source, decoded);
    }

    const planted = try decodeOne(arena, scratch, .gzip, encoded[0].bytes);
    plantDefect(planted, .gzip, .gzip);
    try std.testing.expect(!std.mem.eql(u8, planted, source));
}
