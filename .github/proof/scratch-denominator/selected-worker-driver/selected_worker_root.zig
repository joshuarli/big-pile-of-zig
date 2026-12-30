//! Proof-only root for the exact three selected-worker units.
comptime {
    // Analyze the owning POSIX regex C shim with the ordinary app imports.
    _ = @import("posix-regex");
    _ = @import("selected_worker_probe.zig");
}
