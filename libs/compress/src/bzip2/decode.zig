//! One-shot bzip2 decoding.

const std = @import("std");
const core = @import("core.zig");

pub const Options = core.DecompressOptions;
pub const Error = core.Error;
pub const Diagnostics = core.Diagnostics;

/// Decodes one or more concatenated streams from `source` into a caller-owned
/// slice. Every block and stream CRC is checked. The caller frees the result
/// with `allocator`.
pub fn decompress(allocator: std.mem.Allocator, source: []const u8, options: Options) Error![]u8 {
    return core.decompressWithOptions(allocator, source, options);
}
