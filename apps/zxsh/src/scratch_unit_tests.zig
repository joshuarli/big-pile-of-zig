//! Standalone source controls, not a shipping-product or test_paths harness.
comptime {
    // This narrow root need not call a regex wrapper, but the build includes
    // its C objects. Analyze the same module that owns their libc shims.
    _ = @import("posix-regex");
    _ = @import("runner_scratch.zig");
    _ = @import("xsht_test_options.zig");
    _ = @import("xsht_discovery.zig");
    _ = @import("main_xsht.zig");
    _ = @import("Coverage.zig");
}
