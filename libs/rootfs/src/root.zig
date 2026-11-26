//! Kernel-confined rooted filesystem with staged publication.
//!
//! Every lookup that names a directory goes through `openat2(RESOLVE_BENEATH)`
//! on Linux or `openat(O_RESOLVE_BENEATH)` on macOS. Leaf operations run on
//! those confined descriptors. Publication stages beside the destination and
//! publishes by rename, with replace, create and keep policies.
pub const confine = @import("confine.zig");
pub const Root = @import("rooted.zig").Root;
pub const publication = @import("publication.zig");

test {
    _ = confine;
    _ = Root;
    _ = publication;
}
