//! Calendar, time-zone, locale and numeric formatting adapters for XSH.
//!
//! The `zeit` snapshot is the pure-Zig calendar reference. Host adapters own
//! the behavior that depends on the platform C library: `mktime`, `localtime`,
//! `strftime`, `nl_langinfo_l` and long-double `strtold`/`snprintf`.
pub const zeit = @import("zeit.zig");
pub const host = @import("host.zig");
pub const time = @import("time.zig");
pub const locale = @import("locale.zig");
pub const numeric = @import("numeric.zig");
