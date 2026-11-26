//! Streaming bzip2 encoding into an `Io.Writer`.

const std = @import("std");
const core = @import("core.zig");

pub const Options = core.CompressOptions;

/// Reads all of `input` and writes one bzip2 stream to `output` (or one stream
/// per block with `.concatenated`). Working memory is allocated from
/// `allocator` for the duration of the call; output bytes are not buffered
/// beyond the writer's own buffer.
pub fn streamAll(
    allocator: std.mem.Allocator,
    input: *std.Io.Reader,
    output: *std.Io.Writer,
    options: Options,
) core.Error!void {
    try core.compressStreamWithOptions(allocator, input, output, options);
}
