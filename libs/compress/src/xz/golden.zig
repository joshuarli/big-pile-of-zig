//! The liblzma and 7-Zip corpora captured by warp at 3e4b013, reduced to a
//! subset that fits the donor fixture budget: every xz preset, all four
//! checks, each filter chain, concatenated streams and lzma-alone, and the
//! recorded refusals. Every record is decoded to the input its spec names;
//! a failure prints the record and the diagnostic before returning it.

const std = @import("std");
const testing = std.testing;
const corpus = @import("corpus.zig");
const lzma = @import("../lzma/root.zig");
const xz = @import("Decompressor.zig");
const Diagnostic = lzma.Diagnostic;

const Error = xz.Error;

const Decoders = struct { lzma: lzma.Decompressor = .init, xz: xz = .init };

fn input(gpa: std.mem.Allocator, spec: []const u8) ![]u8 {
    return if (spec.len == 0) gpa.alloc(u8, 0) else corpus.input(gpa, spec);
}

/// A `key=value` of a format's text.
fn field(format: []const u8, comptime key: []const u8) ?[]const u8 {
    const at = (std.mem.find(u8, format, " " ++ key ++ "=") orelse return null) + key.len + 2;
    const end = std.mem.findScalarPos(u8, format, at, ' ') orelse format.len;
    return format[at..end];
}

fn number(format: []const u8, comptime key: []const u8) !u64 {
    return std.fmt.parseInt(u64, field(format, key) orelse return error.BadCorpus, 10);
}

/// `in` decoded as the record's format says; null for formats this file does not read.
fn decodeAs(d: *Decoders, format: []const u8, in: []const u8, out: []u8, diag: *Diagnostic) !?(Error!lzma.Decompressor.Result) {
    if (std.mem.eql(u8, format, "xz")) return d.xz.decompress(in, out, .{ .diagnostic = diag });
    if (std.mem.eql(u8, format, "xz one")) return d.xz.decompress(in, out, .{ .streams = .one, .diagnostic = diag });
    if (std.mem.eql(u8, format, "lzma")) return d.lzma.decompressAlone(in, out, .{ .diagnostic = diag });
    if (std.mem.startsWith(u8, format, "lzma1 ")) {
        const size = field(format, "size") orelse return error.BadCorpus;
        return d.lzma.decompressLzma1(in, out, .{
            .properties = .{ .lc = @intCast(try number(format, "lc")), .lp = @intCast(try number(format, "lp")), .pb = @intCast(try number(format, "pb")) },
            .dictionary = @intCast(try number(format, "dict")),
            .size = if (std.mem.eql(u8, size, "unknown")) null else try std.fmt.parseInt(u64, size, 10),
            .diagnostic = diag,
        });
    }
    if (std.mem.startsWith(u8, format, "lzma2 ")) return d.lzma.decompressLzma2(in, out, .{ .dictionary = @intCast(try number(format, "dict")), .diagnostic = diag });
    return null;
}

test "liblzma's LZMA, LZMA2, .lzma and .xz streams decode to their inputs" {
    try testing.expectEqual(71, try decodeWhole(corpus.streams_corpus));
}

test "7-Zip's raw LZMA and LZMA2, out of its 7z and zip archives, decode to their inputs" {
    try testing.expectEqual(42, try decodeWhole(corpus.seven_zip_corpus));
}

/// Every stream of a corpus decoded whole to its input, taking exactly
/// its `in_len`; how many there were.
fn decodeWhole(text: []const u8) !usize {
    const gpa = testing.allocator;
    var d: Decoders = .{};
    const c = try corpus.Corpus.parse(text);
    var it = c.records();
    var count: usize = 0;
    while (it.next()) |r| {
        errdefer std.debug.print("{s} {s} ({s}): {s}\n", .{ r.fields[0], r.fields[1], r.fields[2], r.fields[3] });
        const plain = try input(gpa, r.fields[3]);
        defer gpa.free(plain);
        const out = try gpa.alloc(u8, plain.len + 1);
        defer gpa.free(out);
        var diag: Diagnostic = .{};
        const result = (try decodeAs(&d, r.fields[1], r.fields[4], out, &diag)) orelse continue;
        count += 1;
        const got = result catch |err| {
            std.debug.print("{s} at {d}\n", .{ @tagName(diag.reason), diag.offset.raw() });
            return err;
        };
        try testing.expectEqual(try std.fmt.parseInt(usize, r.fields[5], 10), got.in_len);
        try testing.expectEqualSlices(u8, plain, out[0..got.out_len]);
        if (plain.len != 0) try testing.expectError(error.OutputTooSmall, (try decodeAs(&d, r.fields[1], r.fields[4], out[0 .. plain.len - 1], &diag)).?);
    }
    return count;
}

/// liblzma's verdict, as this port answers it.
fn agrees(verdict: []const u8, result: Error!lzma.Decompressor.Result, out: []const u8) !void {
    if (std.mem.startsWith(u8, verdict, "ok ")) {
        const r = try result;
        var h: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(out[0..r.out_len], &h, .{});
        var want: [32]u8 = undefined;
        _ = try std.fmt.hexToBytes(&want, verdict[3..]);
        try testing.expectEqualSlices(u8, &want, &h);
    } else if (std.mem.eql(u8, verdict, "LZMA_BUF_ERROR")) {
        try testing.expectError(error.Truncated, result);
    } else if (result) |_| return error.TestUnexpectedResult else |err| {
        try testing.expect(err == error.InvalidStream or err == error.ChecksumMismatch);
    }
}

test "liblzma's verdicts on LZMA, LZMA2 and .xz streams are this port's" {
    const gpa = testing.allocator;
    var d: Decoders = .{};
    const out = try gpa.alloc(u8, 64 << 20);
    defer gpa.free(out);
    const c = try corpus.Corpus.parse(corpus.invalid_corpus);
    var it = c.records();
    var count: usize = 0;
    while (it.next()) |r| {
        errdefer std.debug.print("{s} ({s}): {s}\n", .{ r.fields[0], r.fields[1], r.fields[3] });
        var diag: Diagnostic = .{};
        const result = (try decodeAs(&d, r.fields[1], r.fields[2], out, &diag)) orelse continue;
        count += 1;
        agrees(r.fields[3], result, out) catch |err| {
            std.debug.print("compress: {s} at {d}\n", .{ @tagName(diag.reason), diag.offset.raw() });
            return err;
        };
    }
    try testing.expectEqual(81, count);
}

/// The resumable decoder's format for a record's, null for .xz.
fn resumableFormat(format: []const u8) !?lzma.Decompress.Format {
    if (std.mem.eql(u8, format, "lzma")) return .alone;
    if (std.mem.startsWith(u8, format, "lzma1 ")) {
        const size = field(format, "size") orelse return error.BadCorpus;
        return .{ .lzma1 = .{
            .properties = .{ .lc = @intCast(try number(format, "lc")), .lp = @intCast(try number(format, "lp")), .pb = @intCast(try number(format, "pb")) },
            .dictionary = @intCast(try number(format, "dict")),
            .size = if (std.mem.eql(u8, size, "unknown")) null else try std.fmt.parseInt(u64, size, 10),
        } };
    }
    if (std.mem.startsWith(u8, format, "lzma2 ")) return .{ .lzma2 = .{ .dictionary = @intCast(try number(format, "dict")) } };
    return null;
}

/// What the resumable decoder makes of `in` given in pieces of `cut` bytes
/// into pieces of output of `out_cut` bytes.
fn streamed(gpa: std.mem.Allocator, format: lzma.Decompress.Format, in: []const u8, out: []u8, cut: usize, out_cut: usize) !lzma.Decompressor.Result {
    const window = try gpa.alloc(u8, 64 << 20);
    defer gpa.free(window);
    var z: lzma.Decompress = .init(window, format, .{});
    var ip: usize = 0;
    var op: usize = 0;
    while (true) {
        const piece = in[ip..@min(in.len, ip + if (cut == 0) in.len else cut)];
        const room = out[op..@min(out.len, op + if (out_cut == 0) out.len else out_cut)];
        const step = try z.decode(piece, room);
        ip += step.in_len;
        op += step.out_len;
        switch (step.status) {
            .end => return .{ .in_len = ip, .out_len = op },
            .output_full => if (op == out.len) return error.OutputTooSmall,
            .need_input => if (ip == in.len) {
                try z.finish();
                return .{ .in_len = ip, .out_len = op };
            },
        }
        if (step.in_len == 0 and step.out_len == 0) return error.NoProgress;
    }
}

fn decodeInPieces(text: []const u8, want: usize) !usize {
    const gpa = testing.allocator;
    const c = try corpus.Corpus.parse(text);
    var it = c.records();
    var count: usize = 0;
    while (it.next()) |r| {
        const format = try resumableFormat(r.fields[1]) orelse continue;
        errdefer std.debug.print("{s} {s} ({s}): {s}\n", .{ r.fields[0], r.fields[1], r.fields[2], r.fields[3] });
        count += 1;
        const plain = try input(gpa, r.fields[3]);
        defer gpa.free(plain);
        const out = try gpa.alloc(u8, plain.len + 1);
        defer gpa.free(out);
        const stream = r.fields[4];
        const followed = try std.mem.concat(gpa, u8, &.{ stream, "trailing" });
        defer gpa.free(followed);
        for ([_][2]usize{ .{ 1, 0 }, .{ 7, 3 }, .{ 4096, 1000 }, .{ 0, 65536 } }) |cuts| {
            if (cuts[0] == 1 and stream.len > 30_000) continue;
            const got = try streamed(gpa, format, followed, out, cuts[0], cuts[1]);
            try testing.expectEqual(try std.fmt.parseInt(usize, r.fields[5], 10), got.in_len);
            try testing.expectEqualSlices(u8, plain, out[0..got.out_len]);
        }
    }
    try testing.expectEqual(want, count);
    return count;
}

test "liblzma's LZMA, LZMA2 and .lzma streams decode in pieces to their exact end" {
    _ = try decodeInPieces(corpus.streams_corpus, 24);
}

test "7-Zip's raw LZMA and LZMA2 decode in pieces to their exact end" {
    _ = try decodeInPieces(corpus.seven_zip_corpus, 42);
}
