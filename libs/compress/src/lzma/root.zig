//! LZMA and LZMA2: raw streams with their properties given apart (as 7z
//! and zip store them) and `.lzma` files, decoded as liblzma 5.8.4 reads
//! them and encoded with its parsers and presets. `xz` wraps LZMA2.

/// Where a stream was refused, and why.
pub const Diagnostic = @import("Diagnostic.zig");
/// Whole-buffer decoding into the caller's output.
pub const Decompressor = @import("Decompressor.zig");
/// Resumable decoding.
pub const Decompress = @import("Decompress.zig");
/// Whole-buffer encoding.
pub const Compressor = @import("Compressor.zig");
/// Resumable encoding.
pub const Compress = @import("Compress.zig");
/// lc, lp and pb.
pub const Properties = Decompressor.Properties;

test {
    _ = @import("range.zig");
    _ = @import("decode.zig");
    _ = @import("encode.zig");
    _ = @import("Finder.zig");
}
