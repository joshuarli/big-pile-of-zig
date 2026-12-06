//! Trust roots, policy and admission for XSH's Linux and portable paths.
//!
//! The library owns no transport and no event loop. A caller configures root
//! loading, creates one guard per network client, grants an admission for each
//! operation, applies the SPKI policy to a chain before TLS verification, and
//! checks roots again when the handshake completes. A change to the policy or
//! any root file permanently invalidates the guard: the next admission fails,
//! while transfers admitted before the change finish normally.

pub const anchor = @import("anchor.zig");
pub const bundle = @import("bundle.zig");
pub const policy = @import("policy.zig");
pub const spki = @import("spki.zig");
pub const guard = @import("guard.zig");
pub const lock = @import("lock.zig");
pub const secltrust = @import("secltrust.zig");
pub const job = @import("job.zig");
pub const macos = @import("macos.zig");

pub const Admission = guard.Admission;
pub const Environment = guard.Environment;
pub const Error = guard.Error;
pub const Guard = guard.Guard;
pub const Options = guard.Options;
pub const RootSource = guard.RootSource;
pub const Snapshot = guard.Snapshot;
pub const SystemRoots = guard.SystemRoots;
pub const fromEnviron = guard.fromEnviron;
pub const selectRootFiles = guard.selectRootFiles;
pub const system_files = &guard.system_files;

test {
    _ = anchor;
    _ = bundle;
    _ = policy;
    _ = spki;
    _ = guard;
    _ = lock;
    _ = secltrust;
    _ = job;
    _ = macos;
}
