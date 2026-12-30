// Proof-only root for the exact seven selected-worker units.
comptime {
    _ = @import("posix-regex");
    _ = @import("selected_worker_probe.zig");
    _ = @import("main_xsht.zig");
    _ = @import("Coverage.zig");
    _ = @import("coverage_selected_worker.zig");
}
