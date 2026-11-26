//! ZIP read through the central directory from seekable input. STORE and
//! DEFLATE entries are decoded; encryption and other methods are refused.

pub const Archive = @import("zip/Archive.zig");
pub const Record = @import("zip/Record.zig");
pub const Method = @import("codec.zig").Method;
