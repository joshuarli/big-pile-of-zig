//! Ignore-aware, raw-byte directory walking and glob matching.
//!
//! The glob engine and the ignore-aware walker are ported from
//! `dmtrKovalenko/zlob@50335fe`. The XSH-aligned facade adds explicit ignore
//! precedence, byte-order traversal and structured errors.
pub const donor = @import("zlob");

pub const flags = donor.flags;
pub const fnmatch = donor.fnmatch;
pub const pattern_context = donor.pattern_context;
pub const PatternContext = donor.PatternContext;
pub const CompiledPattern = donor.CompiledPattern;
pub const compilePattern = donor.compilePattern;
pub const ZlobFlags = donor.ZlobFlags;
pub const ZlobError = donor.ZlobError;
pub const ZlobResults = donor.ZlobResults;
pub const zlob_t = donor.zlob_t;
pub const match = donor.match;
pub const matchAt = donor.matchAt;
pub const matchPaths = donor.matchPaths;
pub const matchPathIndices = donor.matchPathIndices;
pub const hasWildcards = donor.hasWildcards;
pub const analyzePattern = donor.analyzePattern;
pub const walk = donor.walk;

pub const xsh = @import("xsh.zig");

test {
    _ = donor;
    _ = xsh;
}
