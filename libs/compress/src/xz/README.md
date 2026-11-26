# xz

`.xz` streams: one stream header, LZMA2 blocks, an index and a footer,
read as liblzma 5.8.4 reads them and written as it writes them. The codec
also reads and writes the filters liblzma puts before LZMA2 (Delta and the
eight branch converters), all four defined checks, multi-block streams and
concatenated members with four-byte stream padding.

```zig
const std = @import("std");
const compress = @import("compress");

fn roundTrip(alloc: std.mem.Allocator, plain: []const u8) ![]u8 {
    const options: compress.xz.Compressor.Options = .{
        .lzma = .preset(6, false),
        .check = .crc64,
        .block_size = 1 << 20,
    };
    var encoder = try compress.xz.Compressor.init(alloc, options);
    defer encoder.deinit();
    const packed = try alloc.alloc(u8, compress.xz.Compressor.bound(options, plain.len));
    const packed_len = try encoder.compress(plain, packed);

    const decoded = try alloc.alloc(u8, plain.len + 1);
    var decoder: compress.xz.Decompressor = .init;
    const result = try decoder.decompress(packed[0..packed_len], decoded, .{});
    return alloc.dupe(u8, decoded[0..result.out_len]);
}
```

`Compressor` and `Decompressor` are the whole-buffer forms: the caller
owns every byte of input and output, the encoder allocates its LZMA tables
and index records, and the decoder allocates nothing. `Compress` and
`Decompress` are the resumable forms over caller-owned scratch and window
buffers. `FilterReader` decodes one filter over a `std.Io.Reader`.

The encoder's `Options` take an LZMA preset (levels 0–9, with `-e` as
`extreme`), a check, up to three filters, a block size, a maximum input
used to size the tables, and `max_workspace`. `Compressor.bound` gives the
output length that always suffices. The decoder takes `streams = .one` to
stop after the first member or `.all` (the default) to walk padding and
concatenated members, and the same `max_workspace` bound.

## Differences from liblzma and XSH

- A check id xz reserves is refused with `error.InvalidStream` in every
  member, at diagnostic reason `unsupported_check`. liblzma can be asked
  to skip such a check; XSH asks it to report one, and so does this port.
- `max_workspace` bounds the dictionary, the coder's state and the check
  together, rather than the dictionary alone. A block that claims more
  than the bound fails with `error.WorkspaceExceeded` before any of its
  data is decoded. The caller's output buffer is not counted: it is the
  dictionary's bytes as they are produced.
- Reserved check ids were removed from the ported refusal corpus, since
  liblzma's recorded verdict for a skipped check cannot be a verdict for
  this port's stricter rule. The refusals are covered directly instead.

The LZMA/LZMA2 core and the captured corpora come from
`pedronaugusto/warp` at `3e4b013`; its bounded-buffer, parts, units and
state-machine helpers come from `pedronaugusto/aegis` at `4739dcc`. Both
are MIT licensed and recorded in `provenance.json`.
