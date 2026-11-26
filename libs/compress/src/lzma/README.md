# lzma

Raw LZMA and LZMA2, and `.lzma` files: the streams 7-Zip stores in 7z and
zip archives and XSH writes for its `lzma` codec. Properties (lc, lp, pb),
dictionary size and known size are supplied apart from the compressed
bytes, as 7z stores them. `.lzma` files carry their 13-byte header.

```zig
const std = @import("std");
const compress = @import("compress");

fn roundTrip(alloc: std.mem.Allocator, plain: []const u8) ![]u8 {
    var encoder = try compress.lzma.Compressor.init(alloc, .preset(6, false), null);
    defer encoder.deinit();
    const packed = try alloc.alloc(u8, compress.lzma.Compressor.bound(.{ .alone = .{} }, plain.len));
    const packed_len = try encoder.compress(plain, packed, .{ .alone = .{} });

    const decoded = try alloc.alloc(u8, plain.len + 1);
    var decoder: compress.lzma.Decompressor = .init;
    const result = try decoder.decompressAlone(packed[0..packed_len], decoded, .{});
    return alloc.dupe(u8, decoded[0..result.out_len]);
}
```

`Compressor` handles presets 0–9 and the extremes; `decompressLzma1`,
`decompressLzma2` and `decompressAlone` select the read format. `Compress`
and `Decompress` are the resumable forms over a caller-owned dictionary
window. Every decoder returns the input bytes it took and the output bytes
it wrote, so a caller can find the exact stream boundary. A diagnostic
holds the byte and reason of a refusal.

`Diagnostic` names the refusal, and `memory_limit` marks a stream asking
for a window larger than the caller's buffer. No decoder allocates; the
whole-buffer encoder allocates its match finder once and reuses it.

The core comes from `pedronaugusto/warp` at `3e4b013` and its helpers from
`pedronaugusto/aegis` at `4739dcc`, both MIT licensed and recorded in
`provenance.json`. The captured liblzma and 7-Zip fixtures are a subset
within the donor's 5 MiB fixture budget.
