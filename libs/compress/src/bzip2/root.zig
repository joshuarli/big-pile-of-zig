//! bzip2 (Julian Seward's block-sorting format): levels 1–9, concatenated
//! streams on decode, and every block and stream CRC checked.
//!
//! The single-threaded core is ported from `pmarreck/bzip2z` at `ba7990d`;
//! its CLI, progress callbacks and worker threads are not part of this
//! package. API: `src/bzip2/README.md`.

/// One-shot and streaming encoding.
pub const encode = @import("encode.zig");
/// One-shot and streaming decoding.
pub const decode = @import("decode.zig");
/// Pumps compressed bytes into an `Io.Writer`.
pub const Writer = @import("Writer.zig");
/// Pumps an `Io.Reader` of one or more streams into an `Io.Writer`.
pub const Reader = @import("Reader.zig");
/// Where a decode failed, as a bit offset and a phase.
pub const Diagnostics = @import("core.zig").Diagnostics;
/// Errors shared by the encoder and decoder.
pub const Error = @import("core.zig").Error;

test {
    _ = @import("contract_test.zig");
    _ = @import("core.zig");
    _ = @import("golden.zig");
}
