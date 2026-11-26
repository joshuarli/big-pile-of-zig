//! CPIO newc reader and writer ported from preflight.
//!
//! The port keeps the donor's whole-buffer reader and newc writer. Later
//! commits replace the reader with a streaming implementation that accepts
//! CRC-newc and validates payloads.
pub const Kind = @import("cpio.zig").Kind;
pub const Entry = @import("cpio.zig").Entry;
pub const Reader = @import("cpio.zig").Reader;
pub const Writer = @import("cpio.zig").Writer;
pub const ReadError = @import("cpio.zig").ReadError;

test {
    _ = @import("cpio.zig");
}
