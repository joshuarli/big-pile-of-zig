//! One native test root for the independent pure storage and PID1 lanes.
//! Import test-bearing declarations from the same Zig module so their
//! individual test cases remain discoverable, rather than merely exporting
//! an untested dependency.

test {
    _ = @import("pid1.zig");
    _ = @import("block_discovery.zig");
    _ = @import("partition.zig");
    _ = @import("device.zig");
    _ = @import("device_signatures.zig");
    _ = @import("blkid_tags.zig");
    _ = @import("swap_layout.zig");
}
