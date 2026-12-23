//! Text regular expressions for XSH's regex-lite dialect.
//!
//! The engine is vendored from pedronaugusto/spectra (Rust regex syntax, linear
//! time). It matches Unicode scalars with ASCII case folding and defaults to
//! ASCII shorthand classes and word boundaries.

const std = @import("std");
const spectra = @import("spectra");

/// Look-around and backreferences without the linear engine's bounds.
pub const Backtrack = @import("Backtrack.zig");
pub const Span = spectra.Regex.Span;
pub const Input = spectra.Regex.Input;
pub const Cache = spectra.Regex.Cache;
pub const Matches = spectra.Regex.Matches;
pub const Limits = spectra.Limits;
pub const CompileError = spectra.Regex.CompileError;
pub const SearchError = spectra.Regex.SearchError;

/// regex-lite bounds a counted repetition only by the compiled program's
/// size, so the count bound is the engine's largest; the automaton and cache
/// limits still bound memory, and matching stays linear.
pub const regex_lite_limits: Limits = .{ .repetition = .literal(100_000) };

pub const Options = struct {
    /// Enable capture-free assertions and fixed-scalar-width lookbehind.
    lookaround: bool = false,
    /// Expand one numbered reference to a literal or small scalar choice.
    finite_backreference: bool = false,
    /// Honor explicit `u` flags with Python shorthand and word boundary semantics.
    python_classes: bool = false,
    case_insensitive: bool = false,
    multi_line: bool = false,
    dot_matches_new_line: bool = false,
    limits: Limits = regex_lite_limits,

    fn engine(options: Options, diagnostic: ?*spectra.Regex.Diagnostic) spectra.Regex.Options {
        return .{
            .syntax = .{
                .dialect = .rust,
                .case_insensitive = options.case_insensitive,
                .multi_line = options.multi_line,
                .dot_matches_new_line = options.dot_matches_new_line,
                .regex_lite = true,
                .regex_lite_python_classes = options.python_classes,
                .regex_lite_lookaround = options.lookaround,
                .regex_lite_finite_reference = options.finite_backreference,
                .utf8 = true,
            },
            .limits = options.limits,
            .diagnostic = diagnostic,
        };
    }
};

pub const Regex = struct {
    inner: spectra.Regex,

    /// Compile a UTF-8 pattern under regex-lite's syntax. `\d`, `\w`, `\s`,
    /// and word boundaries default to ASCII. Folding is always ASCII.
    /// Unsupported syntax fails at compile time.
    pub fn compile(gpa: std.mem.Allocator, pattern: []const u8, options: Options) CompileError!Regex {
        if (Supported.outsideDialect(pattern, options) != null) return error.Unsupported;
        return .{ .inner = try spectra.Regex.compile(gpa, .init(pattern), options.engine(null)) };
    }

    /// Whether `compile` accepts `pattern`, refused with the same error, at a fraction of the
    /// cost: nothing that only a search needs is built.
    pub fn check(gpa: std.mem.Allocator, pattern: []const u8, options: Options) CompileError!void {
        if (Supported.outsideDialect(pattern, options) != null) return error.Unsupported;
        return spectra.Regex.check(gpa, .init(pattern), options.engine(null));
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

/// Why regex-lite refuses `pattern`, in regex-lite's own words, or null
/// when the pattern compiles or the refusal has no regex-lite counterpart,
/// such as a pattern over this module's resource limits.
pub fn refusal(gpa: std.mem.Allocator, pattern: []const u8) std.mem.Allocator.Error!?[]const u8 {
    return refusalWithOptions(gpa, pattern, .{});
}

pub fn refusalWithOptions(gpa: std.mem.Allocator, pattern: []const u8, options: Options) std.mem.Allocator.Error!?[]const u8 {
    if (Supported.outsideDialect(pattern, options)) |message| return message;
    var diagnostic: spectra.Regex.Diagnostic = .{};
    var compiled = spectra.Regex.compile(gpa, .init(pattern), options.engine(&diagnostic)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Invalid, error.Unsupported => return Refusal.message(pattern, diagnostic),
        error.TooLarge => return null,
    };
    compiled.deinit();
    return null;
}

const Refusal = struct {
    fn message(pattern: []const u8, diagnostic: spectra.Regex.Diagnostic) ?[]const u8 {
        const at = @min(diagnostic.span.start, pattern.len);
        const rest = pattern[at..];
        return switch (diagnostic.reason) {
            .variable_lookbehind => "look-behind requires fixed-width pattern",
            .backreference_undefined => "invalid group reference",
            .unclosed_group => if (std.mem.startsWith(u8, rest, "(?") and flagsRunToEnd(rest[2..]))
                "expected ':' or ')' to end inline flags, but got end of pattern"
            else
                "found open group without closing ')'",
            .unopened_group => "found closing ')' without matching '('",
            .unclosed_class, .empty_class => unclosedClass(rest),
            .assertion_in_class => "invalid escape sequence in character class",
            .class_range_out_of_order => "invalid range in character class",
            .class_range_bad_end => "character class ranges must start and end with a single character",
            .ascii_class_invalid => "nested character classes are not supported",
            .syntax_not_in_dialect => classOperation(rest),
            .repetition_missing => if (rest.len != 0 and rest[0] == '{')
                "counted repetition operator must be applied to a sub-expression"
            else
                "uncounted repetition operator must be applied to a sub-expression",
            .repetition_count_invalid => countedRepetition(rest),
            .repetition_count_out_of_order => "found counted repetition with a min bigger than its max",
            .escape_unexpected_end => "saw start of escape sequence, but saw end of pattern before it finished",
            .escape_unrecognized => if (rest.len > 1 and rest[0] == '\\' and std.ascii.isDigit(rest[1]))
                "backreferences are not supported"
            else
                "unrecognized escape sequence",
            .escape_hex_invalid => if (std.mem.startsWith(u8, rest, "\\x{") or std.mem.startsWith(u8, rest, "{"))
                "expected hexadecimal number in braces, but got non-hex digit"
            else
                "expected fixed length hexadecimal number, but got non-hex digit",
            .code_point_invalid => if (std.mem.indexOfScalar(u8, rest, '{') != null)
                "got invalid hexadecimal number in braces"
            else
                "got invalid fixed length hexadecimal number",
            .unicode_class_invalid, .unicode_not_allowed, .unsupported_unicode_property => "Unicode character classes are not supported",
            .flag_unrecognized => "unrecognized inline flag",
            .flag_repeated => if (rest.len != 0 and rest[0] == '-')
                "inline flag negation cannot be repeated"
            else
                "duplicate inline flag is not allowed",
            .flag_dangling_negation => "inline flags cannot end with negation directive",
            .flags_empty => "empty flag directive '(?)' is not allowed",
            .group_name_invalid => if (std.mem.startsWith(u8, rest, "<>") or std.mem.startsWith(u8, rest, ">"))
                "empty capture group names are not allowed"
            else
                "invalid group name",
            .group_name_duplicate => "duplicate capture group name",
            .nesting_too_deep => "pattern has too much nesting",
            else => null,
        };
    }

    fn flagsRunToEnd(flags: []const u8) bool {
        for (flags) |flag| if (std.mem.indexOfScalar(u8, "imsUuxR-", flag) == null) return false;
        return true;
    }

    fn unclosedClass(rest: []const u8) []const u8 {
        var body = if (rest.len != 0 and rest[0] == '[') rest[1..] else rest;
        if (body.len == 0) return "found unclosed character class";
        if (body[0] == '^') {
            body = body[1..];
            if (body.len == 0) return "negated character class has no closing bracket";
        }
        if (body[0] == ']') return "character class begins with literal ']' but has no closing bracket";
        if (body[body.len - 1] == '-') return "non-empty character class has no closing bracket after dash";
        return "non-empty character class has no closing bracket";
    }

    fn classOperation(rest: []const u8) ?[]const u8 {
        var i: usize = 0;
        while (i + 1 < rest.len) : (i += 1) {
            if (rest[i] == '\\') {
                i += 1;
                continue;
            }
            if (rest[i] == '[' and i != 0) return "nested character classes are not supported";
            if (rest[i] == '&' and rest[i + 1] == '&') return "character class intersection is not supported";
            if (rest[i] == '-' and rest[i + 1] == '-') return "character class difference is not supported";
            if (rest[i] == '~' and rest[i + 1] == '~') return "character class symmetric difference is not supported";
            if (rest[i] == ']' and i != 0) break;
        }
        return null;
    }

    fn countedRepetition(rest: []const u8) []const u8 {
        const brace = std.mem.indexOfScalar(u8, rest, '{') orelse return "found unclosed counted repetition operator";
        var i = brace + 1;
        if (i == rest.len) return "found unclosed counted repetition operator";
        const minimum = i;
        while (i < rest.len and std.ascii.isDigit(rest[i])) : (i += 1) {}
        if (i == minimum) return "expected decimal number, but found no digits";
        if (i == rest.len) return "found incomplete and unclosed counted repetition operator";
        if (rest[i] == ',') {
            i += 1;
            if (i == rest.len) return "found counted repetition operator with a comma that is unclosed";
            const maximum = i;
            while (i < rest.len and std.ascii.isDigit(rest[i])) : (i += 1) {}
            if (i == rest.len) return if (i == maximum)
                "found counted repetition operator with a comma that is unclosed"
            else
                "found counted repetition with min and max that is unclosed";
        }
        if (rest[i] != '}') return "expected closing brace for counted repetition, but got something else";
        return "got invalid decimal number";
    }
};

const Supported = struct {
    fn outsideDialect(pattern: []const u8, options: Options) ?[]const u8 {
        var i: usize = 0;
        while (i < pattern.len) : (i += 1) {
            if (pattern[i] != '\\') continue;
            if (i + 1 >= pattern.len) break;
            const next = pattern[i + 1];
            if (next == 'p' or next == 'P') return "Unicode character classes are not supported";
            i += 1;
        }
        if (options.lookaround) return null;
        for ([_][]const u8{ "(?=", "(?!", "(?<=", "(?<!" }) |look| {
            if (std.mem.indexOf(u8, pattern, look) != null) return "look-around is not supported";
        }
        return null;
    }
};

test {
    _ = @import("tests.zig");
}
