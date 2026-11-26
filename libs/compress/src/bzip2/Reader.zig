//! Streaming bzip2 decoding from an `Io.Reader`.

const std = @import("std");
const core = @import("core.zig");

pub const Diagnostics = core.Diagnostics;

pub const Options = struct {
    /// Filled on error with the failing bit offset and phase.
    diagnostics: ?*Diagnostics = null,
};

/// Reads concatenated streams from `input` until end of input, verifies every
/// CRC, and writes their combined payload to `output`. Short reads, bad CRCs
/// and trailing bytes are errors; partial output may already have been written.
pub fn streamAll(
    allocator: std.mem.Allocator,
    input: *std.Io.Reader,
    output: *std.Io.Writer,
    options: Options,
) core.Error!void {
    try core.decompressStream(allocator, input, output, .{ .diagnostics = options.diagnostics });
}
