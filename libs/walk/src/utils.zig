const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Allocator = std.mem.Allocator;
const zlob_flags = @import("zlob_flags");

pub const ZlobFlags = zlob_flags.ZlobFlags;

/// Find the first index `i` such that `s[i] == '/' and s[i+1] == '/'`.
/// SIMD-accelerated lane-paired compare for inputs >= vec_len + 1.
inline fn indexOfDoubleSlash(s: []const u8) ?usize {
    if (s.len < 2) return null;

    const vec_len = std.simd.suggestVectorLength(u8) orelse 16;

    const Vec = @Vector(vec_len, u8);
    const MaskInt = @Int(.unsigned, vec_len);
    const slash_vec: Vec = @splat('/');

    if (s.len >= vec_len + 1) {
        var i: usize = 0;
        while (i + vec_len + 1 <= s.len) : (i += vec_len) {
            const cur: Vec = s[i..][0..vec_len].*;
            const nxt: Vec = s[i + 1 ..][0..vec_len].*;
            const cur_mask = @as(MaskInt, @bitCast(cur == slash_vec));
            const nxt_mask = @as(MaskInt, @bitCast(nxt == slash_vec));
            const mask = cur_mask & nxt_mask;
            if (mask != 0) return i + @ctz(mask);
        }

        var j = i;
        while (j + 1 < s.len) : (j += 1) {
            if (s[j] == '/' and s[j + 1] == '/') return j;
        }
        return null;
    }

    var j: usize = 0;
    while (j + 1 < s.len) : (j += 1) {
        if (s[j] == '/' and s[j + 1] == '/') return j;
    }
    return null;
}

/// Collapse runs of `/` in `src` into a single `/` (output <= `src.len`, so
/// `dst.len >= src.len` suffices; in-place `dst.ptr == src.ptr` is safe).
/// Fast path: no `//` run → plain `@memcpy` / no-op.
pub fn normalizeSlashes(src: []const u8, dst: []u8) []const u8 {
    std.debug.assert(dst.len >= src.len);

    const start = indexOfDoubleSlash(src) orelse {
        if (dst.ptr != src.ptr) @memcpy(dst[0..src.len], src);
        return dst[0..src.len];
    };

    if (dst.ptr != src.ptr and start > 0) {
        @memcpy(dst[0..start], src[0..start]);
    }

    var w: usize = start;
    var prev_slash = if (start > 0) src[start - 1] == '/' else false;
    for (src[start..]) |ch| {
        const is_slash = ch == '/';
        const skip = is_slash and prev_slash;
        dst[w] = ch;
        w += @intFromBool(!skip);
        prev_slash = is_slash;
    }
    return dst[0..w];
}

// Named-user lookup requires libc and a supported passwd layout.
const has_pwd = builtin.link_libc and std.c.passwd != void;

/// Build a path from directory and name components into the provided buffer.
pub fn buildPathInBuffer(buf: []u8, dir: []const u8, name: []const u8) []const u8 {
    var len: usize = 0;

    if (dir.len > 0 and !mem.eql(u8, dir, ".")) {
        @memcpy(buf[0..dir.len], dir);
        len = dir.len;
        buf[len] = '/';
        len += 1;
    }

    @memcpy(buf[len..][0..name.len], name);
    len += name.len;

    return buf[0..len];
}

/// Expand tilde (~) in patterns to home directory.
/// Returns null if ZLOB_TILDE_CHECK is set and expansion fails.
pub fn expandTilde(allocator: Allocator, pattern: [:0]const u8, flags: ZlobFlags) !?[:0]const u8 {
    if (pattern.len == 0 or pattern[0] != '~') {
        return pattern;
    }

    var username_end: usize = 1;
    while (username_end < pattern.len and pattern[username_end] != '/' and pattern[username_end] != '\\') : (username_end += 1) {}

    // Handle ~ (current user's home) vs ~username (other user's home)
    if (username_end == 1) {
        // Simple ~ expansion - get current user's home directory
        const home_dir = getHomeDirectory(allocator);
        if (home_dir) |home| {
            const rest = pattern[username_end..];
            const new_pattern = try allocator.allocSentinel(u8, home.len + rest.len, 0);
            @memcpy(new_pattern[0..home.len], home);
            @memcpy(new_pattern[home.len..][0..rest.len], rest);
            return new_pattern;
        } else {
            if (flags.tilde_check) {
                return null;
            }
            return pattern;
        }
    } else {
        if (comptime !has_pwd) return if (flags.tilde_check) null else pattern;

        const username = pattern[1..username_end];

        var username_z: [256]u8 = undefined;
        if (username.len >= 256) {
            if (flags.tilde_check) {
                return null;
            }
            return pattern;
        }
        @memcpy(username_z[0..username.len], username);
        username_z[username.len] = 0;

        const pw_entry = std.c.getpwnam(username_z[0..username.len :0]) orelse
            return if (flags.tilde_check) null else pattern;
        const home_cstr = pw_entry.dir orelse return if (flags.tilde_check) null else pattern;
        const home = mem.span(home_cstr);
        const rest = pattern[username_end..];
        const new_pattern = try allocator.allocSentinel(u8, home.len + rest.len, 0);
        @memcpy(new_pattern[0..home.len], home);
        @memcpy(new_pattern[home.len..][0..rest.len], rest);
        return new_pattern;
    }
}

/// Look up an environment variable via libc's `getenv`, returning a borrowed
/// slice. Returns null if libc is not available, the variable is unset, or
/// the name cannot be null-terminated.
fn getEnvVarBorrowed(allocator: Allocator, name: []const u8) ?[]const u8 {
    if (!builtin.link_libc) return null;
    const name_z = allocator.dupeSentinel(u8, name, 0) catch return null;
    defer allocator.free(name_z);
    const ptr = std.c.getenv(name_z.ptr) orelse return null;
    return mem.sliceTo(ptr, 0);
}

/// Get the current user's home directory as a borrowed slice from the
/// environment.
fn getHomeDirectory(allocator: Allocator) ?[]const u8 {
    return getEnvVarBorrowed(allocator, "HOME");
}
