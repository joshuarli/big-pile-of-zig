//! Proof-only root; the actual selected source probe remains byte-identical.
comptime {
    // The existing app build includes the POSIX regex C objects. Analyze
    // their owning module even though the proof prepares but never runs XSH.
    _ = @import("posix-regex");
    _ = @import("selected_ir_probe.zig");
}
