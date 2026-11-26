//! What an archive may declare before the reader refuses it.
header: u64 = 1024 * 1024,
directory: u64 = 256 * 1024 * 1024,
entries: u64 = 1 << 20,
entry: u64 = std.math.maxInt(u64),
window: u64 = 128 * 1024 * 1024,

pub fn over(limit: u64, n: u64) bool {
    return n > limit;
}

pub fn overEntries(limit: u64, n: u64) bool {
    return n > limit;
}

pub fn left(limit: u64, used: u64) u64 {
    return limit -| used;
}

pub fn full(limit: u64, n: u64) bool {
    return n >= limit;
}

const std = @import("std");
