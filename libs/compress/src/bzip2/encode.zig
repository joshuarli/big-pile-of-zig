//! One-shot bzip2 encoding.

const std = @import("std");
const core = @import("core.zig");

pub const Options = core.CompressOptions;
pub const Error = core.Error;

/// Encodes `source` into a caller-owned slice. The caller frees the result
/// with `allocator`. `options.level` is 1–9; `options.concatenated` writes
/// one independent stream per block.
pub fn compress(allocator: std.mem.Allocator, source: []const u8, options: Options) Error![]u8 {
    return core.compressWithOptions(allocator, source, options);
}
