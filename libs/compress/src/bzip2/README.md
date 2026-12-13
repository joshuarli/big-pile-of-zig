# bzip2

Julian Seward's block-sorting format: run-length encoding, a Burrows–Wheeler
transform, move-to-front and Huffman coding. This package encodes levels 1–9,
decodes concatenated streams, and checks every block CRC and stream CRC.

```zig
const std = @import("std");
const compress = @import("compress");

fn roundTrip(alloc: std.mem.Allocator, plain: []const u8) ![]u8 {
    const encoded = try compress.bzip2.encode.compress(alloc, plain, .{ .level = 6 });
    defer alloc.free(encoded);
    return compress.bzip2.decode.decompress(alloc, encoded, .{});
}
```

`encode.compress` returns a caller-owned slice; `decode.decompress` accepts
one or more concatenated streams and returns their combined payload. Both
allocate through the caller's allocator and release everything they allocate.
`.concatenated = true` writes one independent stream per 100 KB × level block
instead of one stream with many blocks. `Writer.streamAll` and
`Reader.streamAll` are the `std.Io` forms: they pump bytes through a reader
and writer and report short reads, read failures and output failures.
`Reader.Decoder` pulls decoded bytes into caller-provided slices and retains
only block workspace between reads. Call `read` with a nonempty slice until
it returns zero to verify the final block and stream checksums, then call
`deinit` to release the workspace.

Each level sets the block size to 100 KB × level, 100 KB at level 1 through
900 KB at level 9. Compression returns `error.InvalidBlockSize` for a level
outside 1–9. Decoding returns `error.InvalidMagic`, `error.InvalidBlockSize`,
`error.UnexpectedEof`, `error.BlockCrcMismatch`, `error.StreamCrcMismatch`,
`error.TrailingData`, `error.ReadFailed` or `error.WriteFailed` rather than
producing unchecked output. `Reader.Options.diagnostics` reports the bit
offset and phase of a failure.

## Differences from XSH

- This is the codec only. XSH's format sniffing, candidate lists, pass-through
  policy and `compression.transform` effects are not in this package; a caller
  that wants them selects bzip2 explicitly.
- XSH's Rust `MultiBzDecoder` stops at each stream footer. This decoder also
  walks stream padding and concatenated streams, and rejects trailing bytes
  that are not a stream header with `error.TrailingData`.
- The donor's worker threads, progress callbacks and CLI are absent. Encoding
  and decoding are single-threaded; the qualification seam for concurrent
  scratch memory does not apply here because every call owns its state.

The codec core and its suffix-array stage are ported from
`pmarreck/bzip2z` at `ba7990d` (MIT, `provenance.json`). The nine reference
fixtures under `testdata/` were written by the system `bzip2` at levels 1–9.
