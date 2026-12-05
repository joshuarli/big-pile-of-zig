//! Text regular expressions for XSH's regex-lite dialect.
//!
//! The engine is vendored from pedronaugusto/spectra (Rust regex syntax, linear
//! time). This module fixes its dialect to Rust regex with Unicode classes,
//! boundaries and case folding disabled, refuses the constructs regex-lite does
//! not accept, and exposes a small allocation-explicit API.

const std = @import("std");
const spectra = @import("spectra");

pub const Span = spectra.Regex.Span;
pub const Input = spectra.Regex.Input;
pub const Cache = spectra.Regex.Cache;
pub const Matches = spectra.Regex.Matches;
pub const Limits = spectra.Limits;
pub const CompileError = spectra.Regex.CompileError;
pub const SearchError = spectra.Regex.SearchError;

pub const Options = struct {
    case_insensitive: bool = false,
    multi_line: bool = false,
    dot_matches_new_line: bool = false,
    limits: Limits = .{},
};

pub const Regex = struct {
    inner: spectra.Regex,

    /// Compile a UTF-8 pattern under regex-lite's syntax. `\d`, `\w`, `\s`,
    /// word boundaries and case folding use ASCII definitions regardless of
    /// what the caller's pattern asks for. A pattern outside regex-lite's
    /// syntax fails here rather than being silently given Rust's meaning.
    pub fn compile(gpa: std.mem.Allocator, pattern: []const u8, options: Options) CompileError!Regex {
        if (!Supported.check(pattern)) return error.Unsupported;
        const scalar_dots = try ScalarDot.rewrite(gpa, pattern);
        defer if (scalar_dots) |owned| gpa.free(owned);
        return .{ .inner = try spectra.Regex.compile(gpa, .init(scalar_dots orelse pattern), .{
            .syntax = .{
                .dialect = .rust,
                .case_insensitive = options.case_insensitive,
                .multi_line = options.multi_line,
                .dot_matches_new_line = options.dot_matches_new_line,
                .unicode = false,
                .utf8 = true,
            },
            .limits = options.limits,
        }) };
    }

    pub fn deinit(re: *Regex) void {
        re.inner.deinit();
        re.* = undefined;
    }

    pub fn cache(re: *const Regex, gpa: std.mem.Allocator) std.mem.Allocator.Error!Cache {
        return re.inner.cache(gpa);
    }

    pub fn isMatch(re: *const Regex, c: *Cache, haystack: []const u8) SearchError!bool {
        return re.inner.isMatch(c, haystack);
    }

    pub fn find(re: *const Regex, c: *Cache, haystack: []const u8) SearchError!?Span {
        return re.inner.find(c, .of(haystack));
    }

    pub fn captures(re: *const Regex, c: *Cache, haystack: []const u8, out: []?Span) SearchError!bool {
        return re.inner.captures(c, .of(haystack), out);
    }

    pub fn findAll(re: *const Regex, c: *Cache, haystack: []const u8) Matches {
        return re.inner.findAll(c, haystack);
    }

    pub fn captureCount(re: *const Regex) usize {
        return @intCast(re.inner.captureCount());
    }

    pub fn replace(
        re: *const Regex,
        c: *Cache,
        writer: *std.Io.Writer,
        haystack: []const u8,
        with: []const u8,
        groups: []?Span,
        limit: ?usize,
    ) (SearchError || std.Io.Writer.Error)!usize {
        return re.inner.replace(c, writer, haystack, .{ .template = with }, groups, limit);
    }
};

/// regex-lite has no Unicode property classes and no lookaround. Scan escapes
/// so `\\p{...}` (a literal backslash followed by text) stays accepted.
const Supported = struct {
    fn check(pattern: []const u8) bool {
        var i: usize = 0;
        while (i < pattern.len) : (i += 1) {
            if (pattern[i] != '\\') continue;
            if (i + 1 >= pattern.len) break;
            const next = pattern[i + 1];
            if ((next == 'p' or next == 'P') and i + 2 < pattern.len and pattern[i + 2] == '{') return false;
            i += 1;
        }
        return std.mem.indexOf(u8, pattern, "(?=") == null and
            std.mem.indexOf(u8, pattern, "(?!") == null and
            std.mem.indexOf(u8, pattern, "(?<=") == null and
            std.mem.indexOf(u8, pattern, "(?<!") == null;
    }
};

/// regex-lite's `.` matches one Unicode scalar value. With Unicode classes
/// disabled the engine's `.` matches one byte, which a UTF-8 search refuses,
/// so each `.` outside a bracket class is compiled as `(?u:.)`.
const ScalarDot = struct {
    const replacement = "(?u:.)";

    fn rewrite(gpa: std.mem.Allocator, pattern: []const u8) std.mem.Allocator.Error!?[]u8 {
        var dots: usize = 0;
        var scan: Scan = .{};
        for (pattern, 0..) |c, i| {
            if (scan.dot(pattern, i, c)) dots += 1;
        }
        if (dots == 0) return null;
        const out = try gpa.alloc(u8, pattern.len + dots * (replacement.len - 1));
        var at: usize = 0;
        scan = .{};
        for (pattern, 0..) |c, i| {
            if (scan.dot(pattern, i, c)) {
                @memcpy(out[at..][0..replacement.len], replacement);
                at += replacement.len;
            } else {
                out[at] = c;
                at += 1;
            }
        }
        return out;
    }

    const Scan = struct {
        escaped: bool = false,
        class_depth: usize = 0,
        class_start: ?usize = null,

        fn dot(scan: *Scan, pattern: []const u8, i: usize, c: u8) bool {
            if (scan.escaped) {
                scan.escaped = false;
                return false;
            }
            switch (c) {
                '\\' => scan.escaped = true,
                '[' => {
                    scan.class_depth += 1;
                    scan.class_start = i;
                },
                ']' => if (scan.class_depth != 0 and !scan.opensClass(pattern, i)) {
                    scan.class_depth -= 1;
                },
                '.' => return scan.class_depth == 0,
                else => {},
            }
            return false;
        }

        fn opensClass(scan: *const Scan, pattern: []const u8, i: usize) bool {
            const start = scan.class_start orelse return false;
            if (i == start + 1) return true;
            return i == start + 2 and pattern[start + 1] == '^';
        }
    };
};

test {
    _ = @import("tests.zig");
}
