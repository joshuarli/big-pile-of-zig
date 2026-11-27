//! Verified, budgeted, rooted archive extraction.
//!
//! `extract` stages every member under a private name beside the destination
//! and publishes only after the TAR reader has validated its trailer and the
//! outer decoder has validated its checksum. Entry, output and index budgets
//! and a cancellation flag are checked while members are written; a failure
//! removes the stage before returning.
const extractor = @import("extractor.zig");

pub const budget = @import("budget.zig");
pub const policy = @import("policy.zig");
pub const extract = extractor.extract;
pub const extractFrom = extractor.extractFrom;
pub const fixed_workspace = extractor.fixed_workspace;
pub const Request = extractor.Request;
pub const Error = extractor.Error;
pub const Compression = extractor.Compression;
pub const Options = extractor.Options;
pub const Report = extractor.Report;

test {
    _ = budget;
    _ = policy;
    _ = extractor;
}
