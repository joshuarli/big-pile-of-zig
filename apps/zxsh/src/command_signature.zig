//! Pinned external-command signature policy. It sees only decoded config
//! text and statically written command words; it never consults host tools.
const std = @import("std");

const Allocator = std.mem.Allocator;
const Text = []const u8;

pub const Flags = struct {
    listed: ?Text = null,
    value_flags: ?Text = null,

    fn includes(list: ?Text, flag: Text) bool {
        var words = std.mem.splitScalar(u8, list orelse return false, '\n');
        while (words.next()) |word| if (std.mem.eql(u8, word, flag)) return true;
        return false;
    }

    fn takesValue(flags: Flags, flag: Text) bool {
        return includes(flags.value_flags, flag);
    }

    fn permits(flags: Flags, flag: Text) bool {
        return includes(flags.listed, flag) or flags.takesValue(flag);
    }
};

pub const Signature = struct {
    name: Text,
    reviewed_version: Text,
    pinned_version: Text,
    complete: bool,
    shape: union(enum) { flags: Flags, applet: Text },

    pub fn hard(signature: Signature) bool {
        return signature.complete and std.mem.eql(u8, signature.reviewed_version, signature.pinned_version);
    }

    pub fn code(signature: Signature) Text {
        return if (signature.hard()) "lint.command-signature" else "lint.command-signature-advisory";
    }

    pub fn advice(signature: Signature, arena: Allocator) !Text {
        if (!signature.complete) return "the signature is partial";
        if (!signature.hard())
            return std.fmt.allocPrint(arena, "the signature was reviewed for version {s} but version {s} is pinned", .{ signature.reviewed_version, signature.pinned_version });
        return std.fmt.allocPrint(arena, "version {s} has no such flag", .{signature.reviewed_version});
    }
};

pub const Field = struct { name: Text, value: ?Text };
pub const ConfigProblem = union(enum) {
    missing: Text,
    invalid_complete,
    unknown_key: Text,
    applet_conflict,
};
pub const Decoded = union(enum) { signature: Signature, problem: ConfigProblem };

/// Values are text, as in the fleet INI decoder. Preserve Rust's refusal
/// precedence (required keys, completeness, unknown key, shape conflict)
/// independently of the written field order.
pub fn decode(name: Text, fields: []const Field) Decoded {
    var reviewed_version: ?Text = null;
    var pinned_version: ?Text = null;
    var complete: ?Text = null;
    var flags: Flags = .{};
    var applet: ?Text = null;
    var unknown: ?Text = null;
    for (fields) |field| {
        if (std.mem.eql(u8, field.name, "reviewed-version")) {
            reviewed_version = field.value;
        } else if (std.mem.eql(u8, field.name, "pinned-version")) {
            pinned_version = field.value;
        } else if (std.mem.eql(u8, field.name, "complete")) {
            complete = field.value;
        } else if (std.mem.eql(u8, field.name, "flags")) {
            flags.listed = field.value;
        } else if (std.mem.eql(u8, field.name, "value-flags")) {
            flags.value_flags = field.value;
        } else if (std.mem.eql(u8, field.name, "applet")) {
            applet = field.value;
        } else if (unknown == null or std.mem.lessThan(u8, field.name, unknown.?)) {
            unknown = field.name;
        }
    }
    const reviewed = reviewed_version orelse return .{ .problem = .{ .missing = "reviewed-version" } };
    const pinned = pinned_version orelse return .{ .problem = .{ .missing = "pinned-version" } };
    const completeness = complete orelse return .{ .problem = .{ .missing = "complete" } };
    const is_complete = if (std.mem.eql(u8, completeness, "true"))
        true
    else if (std.mem.eql(u8, completeness, "false"))
        false
    else
        return .{ .problem = .invalid_complete };
    if (unknown) |key| return .{ .problem = .{ .unknown_key = key } };
    if (applet != null and (flags.listed != null or flags.value_flags != null))
        return .{ .problem = .applet_conflict };
    return .{ .signature = .{
        .name = name,
        .reviewed_version = reviewed,
        .pinned_version = pinned,
        .complete = is_complete,
        .shape = if (applet) |path| .{ .applet = path } else .{ .flags = flags },
    } };
}

pub const Violation = struct { argument: usize, flag: Text };

/// Match the exact flag-only signature policy. Null means a dynamic or
/// multipart argument and stops observation, not a missing flag. A pending
/// value consumes the next literal word even when that word is "--".
pub fn unknownFlags(arena: Allocator, flags: Flags, arguments: []const ?Text) ![]const Violation {
    var findings: std.ArrayList(Violation) = .empty;
    var value_pending = false;
    for (arguments, 0..) |argument, index| {
        const word = argument orelse break;
        if (value_pending) {
            value_pending = false;
            continue;
        }
        if (std.mem.eql(u8, word, "--")) break;
        if (std.mem.startsWith(u8, word, "--")) {
            const attached = std.mem.indexOfScalar(u8, word[2..], '=');
            const flag = if (attached) |at| word[0 .. at + 2] else word;
            if (!flags.permits(flag)) {
                try findings.append(arena, .{ .argument = index, .flag = flag });
            } else {
                value_pending = flags.takesValue(flag) and attached == null;
            }
        } else if (word.len > 1 and word[0] == '-') {
            const cluster = word[1..];
            if (!std.unicode.utf8ValidateSlice(cluster)) break;
            var at: usize = 0;
            while (at < cluster.len) {
                const width = std.unicode.utf8ByteSequenceLength(cluster[at]) catch unreachable;
                var buffer: [5]u8 = undefined;
                buffer[0] = '-';
                @memcpy(buffer[1 .. 1 + width], cluster[at .. at + width]);
                const flag = buffer[0 .. 1 + width];
                at += width;
                if (!flags.permits(flag)) {
                    try findings.append(arena, .{ .argument = index, .flag = try arena.dupe(u8, flag) });
                } else if (flags.takesValue(flag)) {
                    value_pending = at == cluster.len;
                    break;
                }
            }
        }
    }
    return findings.items;
}

test "signature config refusal precedence and exact advisory labels" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const base = [_]Field{
        .{ .name = "reviewed-version", .value = "9.5" },
        .{ .name = "pinned-version", .value = "9.6" },
        .{ .name = "complete", .value = "true" },
        .{ .name = "flags", .value = "-b\n--check" },
    };
    const signature = decode("sha256sum", &base).signature;
    try std.testing.expect(!signature.hard());
    try std.testing.expectEqualStrings("lint.command-signature-advisory", signature.code());
    try std.testing.expectEqualStrings("the signature was reviewed for version 9.5 but version 9.6 is pinned", try signature.advice(arena));
    var partial = signature;
    partial.complete = false;
    try std.testing.expectEqualStrings("the signature is partial", try partial.advice(arena));
    var hard = signature;
    hard.pinned_version = "9.5";
    try std.testing.expectEqualStrings("lint.command-signature", hard.code());
    try std.testing.expectEqualStrings("version 9.5 has no such flag", try hard.advice(arena));
    const missing = decode("tool", &.{.{ .name = "bogus", .value = "1" }}).problem;
    try std.testing.expectEqualStrings("reviewed-version", missing.missing);
    const unknown = decode("tool", &(base ++ [_]Field{ .{ .name = "z", .value = "1" }, .{ .name = "a", .value = "2" } })).problem;
    try std.testing.expectEqualStrings("a", unknown.unknown_key);
    const conflict = decode("tool", &(base ++ [_]Field{.{ .name = "applet", .value = "tool.xsh" }})).problem;
    try std.testing.expect(conflict == .applet_conflict);
    var invalid = base;
    invalid[2].value = "True";
    try std.testing.expect(decode("tool", &invalid).problem == .invalid_complete);
}

test "preserve exact literal option transitions, bundles and dynamic barriers" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const flags: Flags = .{ .listed = "-b\n-c\n--quiet\n--check", .value_flags = "-o\n--output" };
    const good = try unknownFlags(arena, flags, &.{ "-bc", "--quiet", "--check", "--", "--not-a-flag" });
    try std.testing.expectEqual(@as(usize, 0), good.len);
    const values = try unknownFlags(arena, flags, &.{ "-o", "-weird", "--output=-weird", "--output", "-weird", "-bo", "-weird", "file" });
    try std.testing.expectEqual(@as(usize, 0), values.len);
    const stopped = try unknownFlags(arena, flags, &.{ "-o", null, "--quite" });
    try std.testing.expectEqual(@as(usize, 0), stopped.len);
    const mismatch = try unknownFlags(arena, flags, &.{ "file", "-bqx", "--quite=bad", "-obogus", "-o", "--", "--quite", null, "--bad" });
    const expected = [_]Violation{
        .{ .argument = 1, .flag = "-q" },
        .{ .argument = 1, .flag = "-x" },
        .{ .argument = 2, .flag = "--quite" },
        .{ .argument = 6, .flag = "--quite" },
    };
    try std.testing.expectEqual(expected.len, mismatch.len);
    for (mismatch, expected) |actual, wanted| {
        try std.testing.expectEqual(wanted.argument, actual.argument);
        try std.testing.expectEqualStrings(wanted.flag, actual.flag);
    }
}

test "short flags are Unicode scalars and value flags need not be separately listed" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const flags: Flags = .{ .listed = "-b", .value_flags = "-o" };
    const found = try unknownFlags(state.allocator(), flags, &.{ "-bλx", "-o", "-anything" });
    try std.testing.expectEqual(@as(usize, 2), found.len);
    try std.testing.expectEqualStrings("-λ", found[0].flag);
    try std.testing.expectEqualStrings("-x", found[1].flag);
}
