//! Streaming bzip2 decoding from an `Io.Reader`.

const std = @import("std");
const core = @import("core.zig");

pub const Diagnostics = core.Diagnostics;

pub const Options = struct {
    /// Filled on error with the failing bit offset and phase.
    diagnostics: ?*Diagnostics = null,
};

pub const Decoder = struct {
    decompressor: core.Decompressor,
    pull: core.Decompressor.Pull,

    pub fn init(gpa: std.mem.Allocator, input: *std.Io.Reader) std.mem.Allocator.Error!Decoder {
        return .{ .decompressor = try .init(gpa), .pull = .init(input, true) };
    }

    pub fn deinit(self: *Decoder) void {
        self.decompressor.deinit();
        self.* = undefined;
    }

    /// Returns bytes before advancing to the next block. With a nonempty
    /// destination, zero means every block and stream CRC has been checked.
    pub fn read(self: *Decoder, output: []u8) core.Error!usize {
        return self.decompressor.read(&self.pull, output);
    }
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
