//! Calendar and time-zone primitives for XSH, built on the pinned `zeit`
//! snapshot. The host adapters for locale, mktime and long-double formatting
//! are exported separately by this package.
pub const zeit = @import("zeit.zig");
