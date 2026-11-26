//! The narrow system-interface layer beneath XSH: Linux kernel facilities and
//! Unix process/account primitives, with no interpreter or value types.

pub const linux = @import("linux.zig");
pub const unix = @import("unix.zig");
pub const user = @import("user.zig");
pub const group = @import("group.zig");
pub const rlimit = @import("rlimit.zig");
pub const sched = @import("sched.zig");
pub const confinement = @import("confinement.zig");
