//! Bounded network runtime for the Zig ecosystem.
//!
//! It provides zio-based operations with one deadline from admission through
//! DNS, connect, handshake and transfer, active and pending bounds,
//! cancellation in every phase, and exactly one terminal completion.

pub const bounded = @import("bounded.zig");
pub const dns = @import("dns.zig");
pub const resolver = @import("resolver.zig");
pub const runtime = @import("runtime.zig");
pub const tcp = @import("tcp.zig");

pub const Config = runtime.Config;
pub const Phase = runtime.Phase;
pub const Failure = runtime.Failure;
pub const PhaseError = runtime.PhaseError;
pub const Steps = runtime.Steps;
pub const Callback = runtime.Callback;
pub const Operation = runtime.Operation;
pub const Completion = runtime.Completion;
pub const Handle = runtime.Handle;
pub const Result = runtime.Result;
pub const Counters = runtime.Counters;
pub const Snapshot = runtime.Snapshot;
pub const Runtime = runtime.Runtime;

test {
    _ = bounded;
    _ = dns;
    _ = resolver;
    _ = runtime;
    _ = tcp;
}
