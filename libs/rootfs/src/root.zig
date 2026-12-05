//! Kernel-confined rooted filesystem with staged publication and
//! descriptor-based metadata preservation.
//!
//! Every lookup that names a directory goes through `openat2(RESOLVE_BENEATH)`
//! on Linux or `openat(O_RESOLVE_BENEATH)` on macOS. Leaf operations run on
//! those confined descriptors. Publication stages beside the destination and
//! publishes by rename, with replace, create and keep policies. The metadata
//! modules act on those same descriptors, so xattrs, ACLs and sparse extents
//! address the inode the rooted layer checked.
pub const confine = @import("confine.zig");
pub const Root = @import("rooted.zig").Root;
/// Collects inode metadata from a descriptor without another pathname lookup.
pub const observeDescriptor = @import("sysstat.zig").observeDescriptor;
pub const publication = @import("publication.zig");
pub const metadata = @import("metadata.zig");
pub const xattr = @import("xattr.zig");
pub const acl = @import("acl.zig");
pub const sparse = @import("sparse.zig");
pub const preservation = @import("preservation.zig");
pub const transfer = @import("transfer.zig");

test {
    _ = confine;
    _ = Root;
    _ = publication;
    _ = metadata;
    _ = xattr;
    _ = acl;
    _ = sparse;
    _ = preservation;
    _ = transfer;
}
