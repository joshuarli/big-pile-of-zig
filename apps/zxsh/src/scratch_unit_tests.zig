//! Standalone source controls, not a shipping-product or test_paths harness.
comptime {
    _ = @import("runner_scratch.zig");
    _ = @import("xsht_test_options.zig");
    _ = @import("xsht_discovery.zig");
    _ = @import("main_xsht.zig");
    _ = @import("Coverage.zig");
}
