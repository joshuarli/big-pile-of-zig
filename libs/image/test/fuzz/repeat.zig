/// Comptime byte-string repetition: the `**` operator removed in Zig 0.17.
pub fn repeat(comptime pattern: anytype, comptime n: usize) [pattern.len * n]u8 {
    var out: [pattern.len * n]u8 = undefined;
    for (0..n) |i| {
        @memcpy(out[i * pattern.len ..][0..pattern.len], pattern[0..pattern.len]);
    }
    return out;
}
