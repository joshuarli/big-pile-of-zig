//! XSH-facing diff and patch library. The computation is the unmodified
//! parallax snapshot; application is this library's rootfs-backed layer.
pub const parallax = @import("parallax");
pub const rootfs = @import("rootfs");
pub const xsh = @import("xsh.zig");

pub const Error = xsh.Error;
pub const errorKind = xsh.errorKind;
pub const DiffOptions = xsh.DiffOptions;
pub const DiffResult = xsh.DiffResult;
pub const diffUnified = xsh.diffUnified;
pub const ApplyOptions = xsh.ApplyOptions;
pub const ApplyResult = xsh.ApplyResult;
pub const apply = xsh.apply;
pub const applyPath = xsh.applyPath;

test {
    _ = @import("aegis");
}
