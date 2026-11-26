//! Unix interfaces XSH calls, grouped by its module files.

pub const poll = @import("unix/poll.zig");
pub const daemon = @import("unix/daemon.zig");
pub const sessions = @import("unix/sessions.zig");
