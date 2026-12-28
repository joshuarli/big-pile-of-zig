//! Linux system interfaces XSH calls, grouped by its module files.
//! Portable wire decoders remain available on every host; syscall entry
//! points return `error.UnsupportedPlatform` elsewhere.

pub const net_constants = @import("linux/net_constants.zig");
pub const netlink = @import("linux/netlink.zig");
pub const sampling = @import("linux/sampling.zig");
pub const capabilities = @import("linux/capabilities.zig");
pub const ipc = @import("linux/ipc.zig");
pub const mount = @import("linux/mount.zig");
pub const module = @import("linux/module.zig");
pub const device = @import("linux/device.zig");
pub const device_signatures = @import("linux/device_signatures.zig");
pub const blkid_tags = @import("linux/blkid_tags.zig");
pub const swap_layout = @import("linux/swap_layout.zig");
pub const partition = @import("linux/partition.zig");
pub const namespace = @import("linux/namespace.zig");
pub const cgroup = @import("linux/cgroup.zig");
pub const landlock = @import("linux/landlock.zig");
pub const pid1 = @import("linux/pid1.zig");
pub const block_discovery = @import("linux/block_discovery.zig");
