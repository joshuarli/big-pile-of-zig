//! Client-only TLS 1.2 on the native backend. RFC 5246.
pub const Client = @import("Client.zig").Client;
pub const prf = @import("prf.zig");
pub const suite = @import("suite.zig");
