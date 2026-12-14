//! CPIO newc and CRC-newc reading with payload validation, and newc writing.
//!
//! Readers consume `std.Io.Reader` streams: header fields are checked as they
//! arrive, names must end in one NUL, declared lengths are bounded, and a
//! CRC-newc payload is summed as it is read. Writers emit newc to a
//! `std.Io.Writer`. No other runtime is required. Reading stops at the first
//! error; entries already returned remain the caller's responsibility.
pub const Reader = @import("Reader.zig").Reader;
pub const ReadError = @import("Reader.zig").ReadError;
pub const ContentError = @import("Reader.zig").ContentError;
pub const Options = @import("Reader.zig").Options;
pub const Writer = @import("Writer.zig").Writer;
pub const WriteError = @import("Writer.zig").WriteError;
pub const Entry = @import("entry.zig").Entry;
pub const Kind = @import("entry.zig").Kind;
pub const Format = @import("entry.zig").Format;
pub const Device = @import("entry.zig").Device;
pub const format = @import("format.zig");

test {
    _ = @import("format.zig");
    _ = @import("Reader.zig");
    _ = @import("Writer.zig");
}
