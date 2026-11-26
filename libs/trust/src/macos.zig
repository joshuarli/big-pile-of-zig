//! macOS verification entry point with XSH's policy ordering.
//!
//! XSH wraps the platform verifier with its Laputa policy: it checks SPKI
//! blocking on the certificates the peer presents, lets the platform decide
//! the chain, then checks that the policy and root snapshot did not change.
//! Native anchors the peer omitted are never inferred, so SPKI blocking never
//! reaches them. This module keeps that ordering and adds no portable checks
//! of its own. Configured CA files use XSH's portable root-store path instead;
//! `portableRoots` returns the filtered roots for the caller's TLS verifier
//! rather than silently substituting them for a SecTrust decision.

const std = @import("std");
const guard = @import("guard.zig");
const secltrust = @import("secltrust.zig");
const job = @import("job.zig");

pub const Error = guard.Error || secltrust.Error || job.Error || error{
    OutOfMemory,
    ConfiguredRootsUsePortablePath,
    SystemTrustUnavailable,
};

pub const Backend = enum { secltrust, portable };

pub fn backend() Backend {
    return if (secltrust.supportsNativeTrust()) .secltrust else .portable;
}

pub const Options = struct {
    /// DNS or IP name constrained by the platform SSL policy.
    hostname: ?[]const u8 = null,
    /// Unix seconds the caller chooses for this evaluation.
    validation_time: i64,
    /// Kept for XSH's disabled-verification configuration: a policy still
    /// refuses that mode. A missing policy does not turn off SecTrust here,
    /// unlike XSH's disabled verifier; the platform check stays on.
    verification_enabled: bool = true,
    limits: secltrust.Limits = .{},
};

/// Anchors from the configured roots, after the SPKI block policy, for the
/// portable TLS verifier. This is an explicit fallback, never a silent skip.
pub fn portableRoots(alloc: std.mem.Allocator, client: *guard.Guard) guard.Error![][]const u8 {
    return client.roots(alloc);
}

/// Verify one chain with the platform trust store under the guard's policy.
/// The caller owns the deadline: it chooses `validation_time` and abandons a
/// submitted job on its own schedule.
pub fn verify(
    alloc: std.mem.Allocator,
    client: *guard.Guard,
    leaf: []const u8,
    intermediates: []const []const u8,
    options: Options,
) Error!void {
    if (!secltrust.supportsNativeTrust()) return error.SystemTrustUnavailable;
    if (client.hasConfiguredRoots()) return error.ConfiguredRootsUsePortablePath;

    const admission = try client.admit();
    try admission.checkChain(leaf, intermediates, options.verification_enabled);

    const chain = try alloc.alloc([]const u8, intermediates.len + 1);
    defer alloc.free(chain);
    chain[0] = leaf;
    @memcpy(chain[1..], intermediates);

    var result = try secltrust.evaluate(alloc, .{
        .chain = chain,
        .hostname = options.hostname,
        .anchors = &.{},
        .validation_time = options.validation_time,
        .limits = options.limits,
    });
    defer result.deinit();
    try admission.finishHandshake();
}

/// Submit a native verification as a job. The returned job and the executor's
/// handle are independent; an abandoned job still reaps its late completion.
pub fn submit(
    alloc: std.mem.Allocator,
    budget: *job.Budget,
    executor: *job.Executor,
    input: job.Input,
) job.Error!job.Job {
    if (!secltrust.supportsNativeTrust()) return error.SystemTrustUnavailable;
    return job.Job.init(alloc, input, .{ .budget = budget, .executor = executor });
}
