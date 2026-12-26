//! The codec properties on Zig's coverage-guided fuzzer: test/props.zig and
//! test/adapters.zig over inputs the fuzzer picks. `zig build fuzz-zig` runs
//! each target once over its seeds.

const std = @import("std");
const encoding = @import("encoding");
const props = @import("props");
const adapters = @import("adapters");
const Encoding = encoding.Encoding;
const Smith = std.testing.Smith;

/// Enough for every split of the input; the checks take its square.
const max_input = 64;

fn anyEncoding(smith: *Smith) Encoding {
    return encoding.implemented[smith.index(encoding.implemented.len)];
}

fn decoder(_: void, smith: *Smith) !void {
    var buf: [max_input]u8 = undefined;
    const enc = anyEncoding(smith);
    const src = buf[0..smith.slice(&buf)];
    var prng: std.Random.DefaultPrng = .init(smith.value(u64));
    try props.checkDecoder(std.testing.allocator, prng.random(), enc, src, .{});
}

fn reader(_: void, smith: *Smith) !void {
    var buf: [max_input]u8 = undefined;
    const enc = anyEncoding(smith);
    const src = buf[0..smith.slice(&buf)];
    var prng: std.Random.DefaultPrng = .init(smith.value(u64));
    const rng = prng.random();
    try adapters.checkReader(std.testing.allocator, rng, enc, src, adapters.decoderOptions(rng));
}

/// Text as UTF-8 and UTF-16. An unpaired surrogate becomes a stray byte in the
/// UTF-8, and `x` ends it, so each side has one ill-formed part.
const Text = struct {
    utf8: [max_input * 4]u8 = undefined,
    len8: usize = 0,
    utf16: [max_input * 2]u16 = undefined,
    len16: usize = 0,

    fn read(smith: *Smith) !Text {
        var text: Text = .{};
        for (0..max_input) |_| {
            if (smith.eos()) break;
            const scalar = smith.valueRangeAtMost(u21, 0, 0x10FFFF);
            if (scalar >= 0xD800 and scalar <= 0xDFFF) {
                text.utf8[text.len8..][0..2].* = .{ 0x80, 'x' };
                text.len8 += 2;
                text.utf16[text.len16..][0..2].* = .{ @intCast(scalar), 'x' };
                text.len16 += 2;
                continue;
            }
            text.len8 += try std.unicode.utf8Encode(scalar, text.utf8[text.len8..]);
            var units: [2]u16 = .{ @truncate(scalar), 0 };
            const count: usize = if (scalar < 0x10000) 1 else 2;
            if (count == 2) units = .{
                @intCast(0xD800 + ((scalar - 0x10000) >> 10)),
                @intCast(0xDC00 + ((scalar - 0x10000) & 0x3FF)),
            };
            @memcpy(text.utf16[text.len16..][0..count], units[0..count]);
            text.len16 += count;
        }
        return text;
    }
};

fn encoder(_: void, smith: *Smith) !void {
    const enc = anyEncoding(smith);
    const text = try Text.read(smith);
    var prng: std.Random.DefaultPrng = .init(smith.value(u64));
    try props.checkEncoder(
        std.testing.allocator,
        prng.random(),
        enc,
        text.utf8[0..text.len8],
        text.utf16[0..text.len16],
        .{},
    );
}

fn writer(_: void, smith: *Smith) !void {
    const enc = anyEncoding(smith);
    const text = try Text.read(smith);
    var prng: std.Random.DefaultPrng = .init(smith.value(u64));
    const rng = prng.random();
    try adapters.checkWriter(std.testing.allocator, rng, enc, text.utf8[0..text.len8], adapters.encoderOptions(rng));
}

test "fuzz decoder: well-formed output that no split changes" {
    try std.testing.fuzz({}, decoder, .{});
}

test "fuzz encoder: UTF-8 and UTF-16 give the same bytes" {
    try std.testing.fuzz({}, encoder, .{});
}

test "fuzz DecodingReader against one call" {
    try std.testing.fuzz({}, reader, .{});
}

test "fuzz EncodingWriter against one call" {
    try std.testing.fuzz({}, writer, .{});
}
