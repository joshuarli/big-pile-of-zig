//! Portable attribute-name grammar, ported from
//! `pmarreck/xattr_stream@e721f36` (`src/names.zig`). Pure computation: no I/O
//! and no allocation. `raw` passes native names through with only OS limits.
const std = @import("std");

pub const Os = enum { linux, macos, windows };

pub const NameOptions = struct {
    raw: bool = false,
};

pub const Rejection = enum {
    empty,
    too_long,
    control_char,
    forbidden_char,
    reserved,
    not_utf8,
    edge_whitespace_or_dot,
    linux_namespace,
    invalid_native,
};

pub const NameError = error{InvalidName};

pub const max_logical_len = 127;
pub const linux_user_prefix = "user.";
pub const native_buf_len = 256 + 1;

const forbidden_chars = "/\\:*?\"<>|";
const windows_injection_chars = ":\\/";
const reserved_prefixes_ci = [_][]const u8{ "com.apple.", "$" };
const reserved_exact_ci = [_][]const u8{"zone.identifier"};

pub fn maxNativeLen(os: Os) usize {
    return switch (os) {
        .linux, .windows => 255,
        .macos => 127,
    };
}

pub fn validateLogical(name: []const u8) ?Rejection {
    if (name.len == 0) return .empty;
    if (name.len > max_logical_len) return .too_long;
    for (name) |c| {
        if (c < 0x20 or c == 0x7f) return .control_char;
        if (std.mem.indexOfScalar(u8, forbidden_chars, c) != null) return .forbidden_char;
    }
    if (!std.unicode.utf8ValidateSlice(name)) return .not_utf8;
    const last = name[name.len - 1];
    if (name[0] == ' ' or last == ' ' or last == '.') return .edge_whitespace_or_dot;
    if (std.ascii.startsWithIgnoreCase(name, linux_user_prefix)) return .linux_namespace;
    for (reserved_prefixes_ci) |prefix| {
        if (std.ascii.startsWithIgnoreCase(name, prefix)) return .reserved;
    }
    for (reserved_exact_ci) |exact| {
        if (std.ascii.eqlIgnoreCase(name, exact)) return .reserved;
    }
    return null;
}

pub fn classify(os: Os, name: []const u8, opts: NameOptions) ?Rejection {
    if (!opts.raw) return validateLogical(name);
    var buf: [native_buf_len]u8 = undefined;
    _ = toNative(os, name, opts, &buf) catch return .invalid_native;
    return null;
}

pub fn rejectionMessage(reason: Rejection) [:0]const u8 {
    return switch (reason) {
        .empty => "name is empty",
        .too_long => "name is longer than 127 bytes",
        .control_char => "name contains a control character or NUL",
        .forbidden_char => "name contains one of / \\ : * ? \" < > |",
        .reserved => "name is reserved by the OS ($..., com.apple..., Zone.Identifier)",
        .not_utf8 => "name is not valid UTF-8",
        .edge_whitespace_or_dot => "name has leading/trailing space or a trailing dot",
        .linux_namespace => "the user. prefix is reserved: the logical layer applies it",
        .invalid_native => "native name is empty, too long, contains NUL, or a path character",
    };
}

pub fn toNative(os: Os, name: []const u8, opts: NameOptions, buf: []u8) NameError![:0]u8 {
    if (opts.raw) {
        if (name.len == 0 or name.len > maxNativeLen(os)) return error.InvalidName;
        if (std.mem.indexOfScalar(u8, name, 0) != null) return error.InvalidName;
        if (os == .windows) {
            for (name) |c| {
                if (std.mem.indexOfScalar(u8, windows_injection_chars, c) != null) return error.InvalidName;
            }
            if (!std.unicode.utf8ValidateSlice(name)) return error.InvalidName;
        }
        return writeZ(buf, &.{name});
    }
    if (validateLogical(name) != null) return error.InvalidName;
    return switch (os) {
        .linux => writeZ(buf, &.{ linux_user_prefix, name }),
        .macos, .windows => writeZ(buf, &.{name}),
    };
}

pub fn fromNative(os: Os, native: []const u8, opts: NameOptions) ?[]const u8 {
    if (opts.raw) return native;
    const logical = switch (os) {
        .linux => if (std.mem.startsWith(u8, native, linux_user_prefix)) native[linux_user_prefix.len..] else return null,
        .macos, .windows => native,
    };
    if (validateLogical(logical) != null) return null;
    return logical;
}

fn writeZ(buf: []u8, parts: []const []const u8) NameError![:0]u8 {
    var total: usize = 0;
    for (parts) |part| total += part.len;
    if (total + 1 > buf.len) return error.InvalidName;
    var i: usize = 0;
    for (parts) |part| {
        @memcpy(buf[i..][0..part.len], part);
        i += part.len;
    }
    buf[i] = 0;
    return buf[0..i :0];
}

const long_name: [max_logical_len]u8 = @splat('a');
const too_long_name: [max_logical_len + 1]u8 = @splat('a');
const raw_256: [256]u8 = @splat('a');
const raw_128: [128]u8 = @splat('a');

const all_os = [_]Os{ .linux, .macos, .windows };
const accept_set = [_][]const u8{
    "a",
    "llc.mecha.probe",
    "user_data",
    "com.example.app",
    "x.y.z",
    "with-dash",
    "ünïcödé",
    &long_name,
    "security.selinux",
};

test "valid logical names map to native names and back" {
    var buf: [native_buf_len]u8 = undefined;
    for (accept_set) |name| {
        try std.testing.expect(validateLogical(name) == null);
        for (all_os) |os| {
            const native = try toNative(os, name, .{}, &buf);
            switch (os) {
                .linux => {
                    try std.testing.expect(std.mem.startsWith(u8, native, linux_user_prefix));
                    try std.testing.expectEqualStrings(name, native[linux_user_prefix.len..]);
                },
                .macos, .windows => try std.testing.expectEqualStrings(name, native),
            }
            try std.testing.expectEqualStrings(name, fromNative(os, native, .{}).?);
        }
    }
}

const Rejected = struct { name: []const u8, why: Rejection };
const reject_set = [_]Rejected{
    .{ .name = "", .why = .empty },
    .{ .name = "a\x00b", .why = .control_char },
    .{ .name = "a\nb", .why = .control_char },
    .{ .name = "a\x7fb", .why = .control_char },
    .{ .name = "a/b", .why = .forbidden_char },
    .{ .name = "a\\b", .why = .forbidden_char },
    .{ .name = "a:b", .why = .forbidden_char },
    .{ .name = "a*b", .why = .forbidden_char },
    .{ .name = "a?b", .why = .forbidden_char },
    .{ .name = "a\"b", .why = .forbidden_char },
    .{ .name = "a<b", .why = .forbidden_char },
    .{ .name = "a>b", .why = .forbidden_char },
    .{ .name = "a|b", .why = .forbidden_char },
    .{ .name = "user.foo", .why = .linux_namespace },
    .{ .name = "User.Foo", .why = .linux_namespace },
    .{ .name = "$DATA", .why = .reserved },
    .{ .name = "Zone.Identifier", .why = .reserved },
    .{ .name = "com.apple.quarantine", .why = .reserved },
    .{ .name = &too_long_name, .why = .too_long },
    .{ .name = "\xff\xfe", .why = .not_utf8 },
    .{ .name = "trailing.", .why = .edge_whitespace_or_dot },
    .{ .name = " leading", .why = .edge_whitespace_or_dot },
};

test "invalid logical names are rejected with their reason" {
    var buf: [native_buf_len]u8 = undefined;
    for (reject_set) |case| {
        try std.testing.expectEqual(case.why, validateLogical(case.name).?);
        for (all_os) |os| try std.testing.expectError(error.InvalidName, toNative(os, case.name, .{}, &buf));
    }
}

test "logical listings hide names the caller cannot address" {
    try std.testing.expect(fromNative(.linux, "security.selinux", .{}) == null);
    try std.testing.expect(fromNative(.linux, "trusted.x", .{}) == null);
    try std.testing.expect(fromNative(.macos, "com.apple.quarantine", .{}) == null);
    try std.testing.expect(fromNative(.windows, "$I30", .{}) == null);
}

test "raw mode enforces only OS limits" {
    var buf: [native_buf_len]u8 = undefined;
    const raw: NameOptions = .{ .raw = true };
    try std.testing.expectEqualStrings("security.selinux", try toNative(.linux, "security.selinux", raw, &buf));
    try std.testing.expectEqualStrings("com.apple.quarantine", try toNative(.macos, "com.apple.quarantine", raw, &buf));
    try std.testing.expectError(error.InvalidName, toNative(.linux, "", raw, &buf));
    try std.testing.expectError(error.InvalidName, toNative(.linux, "a\x00b", raw, &buf));
    try std.testing.expectError(error.InvalidName, toNative(.linux, &raw_256, raw, &buf));
    try std.testing.expectError(error.InvalidName, toNative(.macos, &raw_128, raw, &buf));
    try std.testing.expectError(error.InvalidName, toNative(.windows, "a:b", raw, &buf));
}

test "native names are sentinel terminated" {
    var buf: [native_buf_len]u8 = undefined;
    const native = try toNative(.linux, &long_name, .{}, &buf);
    try std.testing.expectEqual(@as(u8, 0), native[native.len]);
    try std.testing.expectEqual(linux_user_prefix.len + max_logical_len, native.len);
}
