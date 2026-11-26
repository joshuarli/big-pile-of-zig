//! Test doubles over real `std.Io`: fault injection, exhaustive fault sweeps
//! and the call records that make a failing seed reproducible.
//!
//! The pinned upstream snapshot is kept verbatim under `donor/`; these modules
//! are the port maintained here. They build on `zio`'s `std.Io` and need no
//! runtime or synchronization package beyond the standard library.
pub const FaultIo = @import("FaultIo.zig");
pub const Steps = @import("Steps.zig");
pub const Source = @import("Source.zig");
pub const Plan = @import("plan.zig").Plan;
pub const Match = @import("match.zig").Match;
pub const Trace = @import("trace.zig").Trace;
pub const IoCall = @import("io_call.zig").IoCall;
pub const IoFault = @import("io_call.zig").IoFault;
pub const IoEvent = @import("io_call.zig").IoEvent;

pub const everyFault = @import("every/fault.zig").everyFault;
pub const EveryFaultOptions = @import("every/fault.zig").EveryFaultOptions;
pub const EveryFaultError = @import("every/fault.zig").EveryFaultError;
pub const EveryFaultReport = @import("every/fault.zig").EveryFaultReport;
pub const Injected = @import("every/fault.zig").Injected;
pub const Shard = @import("every/fault.zig").Shard;

test {
    _ = @import("aegis.zig");
    _ = @import("FaultIo.zig");
    _ = @import("Source.zig");
    _ = @import("Steps.zig");
    _ = @import("io_call.zig");
    _ = @import("match.zig");
    _ = @import("plan.zig");
    _ = @import("trace.zig");
    _ = @import("wide.zig");
    _ = @import("ids.zig");
    _ = @import("every/fault.zig");
}
