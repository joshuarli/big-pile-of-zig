//! The native-test double for the `linux` module that `test.linux_fake` installs, as XSH's
//! LinuxFake: its settings, the JSON line each faked call appends to the
//! `log` setting, and the fixed answers of the calls it serves.
const std = @import("std");

/// The hidden `zxsht` command that runs a native test's nested script with
/// the fake installed, as XSH's `xsht __test-fake-run`:
/// `zxsht __test-fake-run [--fake linux | --fake linux.KEY=VALUE]... SCRIPT -- [ARG...]`.
pub const run_command = "__test-fake-run";

/// The settings XSH's fake accepts, in the order its rejection lists them.
pub const keys = [_][]const u8{
    "log",
    "storage_fixture",
    "netlink_fixture",
    "network_replay",
    "root_device",
    "sysctl_value",
    "file_attrs_flags",
    "file_version",
    "file_project",
    "hwclock_epoch_ms",
};

const key_list = blk: {
    var text: []const u8 = keys[0];
    for (keys[1..]) |key| text = text ++ ", " ++ key;
    break :blk text;
};

pub const Fake = struct {
    values: [keys.len]?[]const u8 = @splat(null),

    pub fn get(self: *const Fake, comptime key: []const u8) ?[]const u8 {
        return self.values[comptime indexOf(key).?];
    }

    pub fn value(self: *const Fake, comptime key: []const u8, default: []const u8) []const u8 {
        return self.get(key) orelse default;
    }

    /// XSH's LinuxFake::set. Returns the rejection message of a setting the
    /// fake does not accept.
    pub fn set(self: *Fake, arena: std.mem.Allocator, key: []const u8, text: []const u8) error{OutOfMemory}!?[]const u8 {
        const index = indexOf(key) orelse {
            const message = try std.fmt.allocPrint(arena, "unknown linux fake setting `{s}`; expected one of {s}", .{ key, key_list });
            return message;
        };
        if (std.mem.eql(u8, key, "file_project")) {
            const project = parseUnsigned(u32, text) orelse return "linux fake file_project must fit in u32";
            self.values[index] = try std.fmt.allocPrint(arena, "{d}", .{project});
        } else self.values[index] = try arena.dupe(u8, text);
        return null;
    }
};

fn indexOf(key: []const u8) ?usize {
    for (keys, 0..) |known, index| if (std.mem.eql(u8, known, key)) return index;
    return null;
}

/// Rust's str::parse for an unsigned integer: an optional `+`, then
/// decimal digits only.
pub fn parseUnsigned(comptime T: type, text: []const u8) ?T {
    const digits = if (text.len != 0 and text[0] == '+') text[1..] else text;
    if (digits.len == 0) return null;
    var result: T = 0;
    for (digits) |c| {
        if (c < '0' or c > '9') return null;
        result = std.math.mul(T, result, 10) catch return null;
        result = std.math.add(T, result, c - '0') catch return null;
    }
    return result;
}

/// Rust's str::parse::<i64>.
pub fn parseSigned(text: []const u8) ?i64 {
    if (text.len != 0 and text[0] == '-') {
        const magnitude = parseUnsigned(u64, text[1..]) orelse return null;
        if (text.len > 1 and text[1] == '+') return null;
        if (magnitude > @as(u64, std.math.maxInt(i64)) + 1) return null;
        return @intCast(-@as(i128, magnitude));
    }
    const magnitude = parseUnsigned(u64, text) orelse return null;
    return std.math.cast(i64, magnitude);
}

pub const Field = struct {
    name: []const u8,
    value: union(enum) { text: []const u8, bytes: []const u8 },
};

/// One call-log line: a JSON object of `op` and the fields, keys in byte
/// order, text lossily decoded as UTF-8, bytes as an array of numbers, and a
/// trailing newline.
pub fn logLine(gpa: std.mem.Allocator, op: []const u8, fields: []const Field) error{OutOfMemory}![]u8 {
    var all: std.ArrayList(Field) = .empty;
    defer all.deinit(gpa);
    try all.append(gpa, .{ .name = "op", .value = .{ .text = op } });
    try all.appendSlice(gpa, fields);
    std.mem.sort(Field, all.items, {}, struct {
        fn lessThan(_: void, left: Field, right: Field) bool {
            return std.mem.lessThan(u8, left.name, right.name);
        }
    }.lessThan);
    var line: std.Io.Writer.Allocating = .init(gpa);
    errdefer line.deinit();
    const w = &line.writer;
    w.writeByte('{') catch return error.OutOfMemory;
    for (all.items, 0..) |field, index| {
        if (index != 0) w.writeByte(',') catch return error.OutOfMemory;
        writeString(w, field.name) catch return error.OutOfMemory;
        w.writeByte(':') catch return error.OutOfMemory;
        switch (field.value) {
            .text => |text| writeString(w, text) catch return error.OutOfMemory,
            .bytes => |bytes| {
                w.writeByte('[') catch return error.OutOfMemory;
                for (bytes, 0..) |byte, i| w.print("{s}{d}", .{ if (i == 0) "" else ",", byte }) catch return error.OutOfMemory;
                w.writeByte(']') catch return error.OutOfMemory;
            },
        }
    }
    w.writeAll("}\n") catch return error.OutOfMemory;
    return line.toOwnedSlice();
}

fn writeString(w: *std.Io.Writer, text: []const u8) std.Io.Writer.Error!void {
    try w.writeByte('"');
    var i: usize = 0;
    while (i < text.len) {
        const c = text[i];
        if (c >= 0x80) {
            const length = std.unicode.utf8ByteSequenceLength(c) catch 0;
            if (length != 0 and i + length <= text.len and std.unicode.utf8ValidateSlice(text[i .. i + length])) {
                try w.writeAll(text[i .. i + length]);
                i += length;
            } else {
                try w.writeAll("\u{FFFD}");
                i += invalidLength(text[i..]);
            }
            continue;
        }
        switch (c) {
            '"' => try w.writeAll("\\\""),
            '\\' => try w.writeAll("\\\\"),
            '\n' => try w.writeAll("\\n"),
            '\r' => try w.writeAll("\\r"),
            '\t' => try w.writeAll("\\t"),
            0x08 => try w.writeAll("\\b"),
            0x0c => try w.writeAll("\\f"),
            0...0x07, 0x0b, 0x0e...0x1f => try w.print("\\u{x:0>4}", .{c}),
            else => try w.writeByte(c),
        }
        i += 1;
    }
    try w.writeByte('"');
}

/// The bytes Rust's from_utf8_lossy replaces with one U+FFFD: the longest
/// prefix of a valid sequence, or one byte.
fn invalidLength(rest: []const u8) usize {
    const length = std.unicode.utf8ByteSequenceLength(rest[0]) catch return 1;
    var taken: usize = 1;
    while (taken < length and taken < rest.len) : (taken += 1) {
        const c = rest[taken];
        if (c & 0xc0 != 0x80) break;
        if (taken == 1) {
            const lead = rest[0];
            if (lead == 0xe0 and c < 0xa0) break;
            if (lead == 0xed and c > 0x9f) break;
            if (lead == 0xf0 and c < 0x90) break;
            if (lead == 0xf4 and c > 0x8f) break;
        }
    }
    return taken;
}

pub const Failure = struct { kind: []const u8, message: []const u8 };

/// The fixed partition table the fake reports.
pub const partition_table = .{
    .id = "00000000-0000-0000-0000-000000000003",
    .label = "gpt",
    .sector_size = 512,
    .partition = .{ .end = 4095, .index = 1, .name = "root", .size = 2048, .start = 2048, .type = "linux", .uuid = "00000000-0000-0000-0000-000000000004" },
};

/// The `LinuxFileAttrs` booleans of a flag word, in record field order
/// after `flags`, which sits fourth.
pub fn attributeBits(flags: i64) [13]bool {
    const masks = [13]i64{ 0x20, 0x4, 0x1_0000, 0x10, 0x1000, 0x4000, 0x80, 0x40, 0x8000, 0x1, 0x8, 0x2_0000, 0x2 };
    var bits: [13]bool = undefined;
    for (masks, &bits) |mask, *bit| bit.* = flags & mask != 0;
    return bits;
}

pub fn fitsU32(number: i64) bool {
    return number >= 0 and number <= std.math.maxInt(u32);
}

/// The flag word `linux.file_attrs` reports under the fake.
pub fn fileAttrsFlags(fake: *const Fake) union(enum) { flags: i64, failure: Failure } {
    const flags = parseSigned(fake.value("file_attrs_flags", "48")) orelse return .{ .failure = .{ .kind = "linux-file-attrs", .message = "invalid linux fake file_attrs_flags" } };
    if (!fitsU32(flags)) return .{ .failure = flags_range };
    return .{ .flags = flags };
}

/// The version `linux.file_version` reports under the fake; a bad setting
/// stops the script as a runtime error, as in XSH.
pub fn fileVersion(fake: *const Fake) union(enum) { version: i64, fatal: Failure } {
    const version = parseSigned(fake.value("file_version", "0")) orelse return .{ .fatal = .{ .kind = "linux-file-version", .message = "invalid linux fake file_version" } };
    if (!fitsU32(version)) return .{ .fatal = version_range };
    return .{ .version = version };
}

/// The project ID `linux.file_project` reports under the fake.
pub fn fileProject(fake: *const Fake) union(enum) { project: i64, fatal: Failure } {
    const project = parseSigned(fake.value("file_project", "0")) orelse return .{ .fatal = .{ .kind = "linux-file-project", .message = "invalid fake project ID" } };
    return .{ .project = project };
}

const mib = 1024 * 1024;

/// The memory figures `linux.meminfo` reports under the fake.
pub const meminfo = .{ .available = 512 * mib, .buffers = 64 * mib, .cached = 128 * mib, .free = 256 * mib, .shared = 0, .sreclaimable = 0, .swap_free = 384 * mib, .swap_total = 512 * mib, .total = 1024 * mib };

/// The one module `linux.modules` lists under the fake.
pub const module = .{ .name = "xsh_demo", .ref_count = 1, .size = 4096, .used_by = "xsh_dep" };

pub const dmesg_line = "xsh dry-run kernel message";

/// The usage `linux.disk_usage` reports for its one mount under the fake.
pub const disk_usage = .{ .available = 768 * mib, .device = "rootfs", .fstype = "tmpfs", .total = 1024 * mib, .used = 256 * mib };

pub const module_filename = "/lib/modules/dry-run/demo.ko";

/// The record `linux.modinfo` reports under the fake; a Path argument
/// names the module `path_name`.
pub const modinfo = .{
    .path_name = "demo",
    .description = "dry-run module",
    .license = "GPL",
    .version = "1",
    .param = .{ .description = "enable debug", .name = "debug", .type = "bool" },
    .fields = [_][2][]const u8{ .{ "description", "dry-run module" }, .{ "license", "GPL" }, .{ "version", "1" }, .{ "parm", "debug:enable debug" }, .{ "parmtype", "debug:bool" } },
};

pub fn boolText(value: bool) []const u8 {
    return if (value) "true" else "false";
}

/// XSH's check of a sysctl key: not empty, no NUL, no `..`, and no empty
/// dotted part or part containing `/`.
pub fn validSysctlKey(key: []const u8) bool {
    if (key.len == 0 or std.mem.indexOfScalar(u8, key, 0) != null or std.mem.indexOf(u8, key, "..") != null) return false;
    var parts = std.mem.splitScalar(u8, key, '.');
    while (parts.next()) |part| if (part.len == 0 or std.mem.indexOfScalar(u8, part, '/') != null) return false;
    return true;
}

/// XSH's check of `linux.mknod`'s kind and device numbers.
pub fn mknodFailure(kind: []const u8, major: i64, minor: i64) ?Failure {
    for ([_][]const u8{ "block", "char", "fifo" }) |known| {
        if (std.mem.eql(u8, known, kind)) break;
    } else return .{ .kind = "linux-mknod", .message = "kind must be `block`, `char`, or `fifo`" };
    if (!fitsU32(major) or !fitsU32(minor)) return .{ .kind = "linux-mknod", .message = "major and minor must be between 0 and 4294967295" };
    return null;
}

pub const sysctl_key: Failure = .{ .kind = "linux-sysctl", .message = "invalid sysctl key" };
pub const flags_range: Failure = .{ .kind = "linux-file-attrs", .message = "flags must be between 0 and 4294967295" };
pub const version_range: Failure = .{ .kind = "linux-file-version", .message = "version must be between 0 and 4294967295" };
pub const project_range: Failure = .{ .kind = "linux-file-project", .message = "project ID must fit in u32" };
pub const ipc_observation: Failure = .{ .kind = "linux-ipc-observation", .message = "IPC observation requires a real Linux IPC namespace" };

test "a log line sorts its keys and escapes as XSH's JSON encoder" {
    const gpa = std.testing.allocator;
    const line = try logLine(gpa, "file_attrs", &.{ .{ .name = "path", .value = .{ .text = "a\"b\n\x01\xff" } }, .{ .name = "source", .value = .{ .bytes = &.{ 0, 255 } } } });
    defer gpa.free(line);
    try std.testing.expectEqualStrings("{\"op\":\"file_attrs\",\"path\":\"a\\\"b\\n\\u0001\u{FFFD}\",\"source\":[0,255]}\n", line);
}

test "sysctl keys and mknod arguments follow XSH's checks" {
    try std.testing.expect(validSysctlKey("kernel.pid_max"));
    for ([_][]const u8{ "", "a..b", ".a", "a.", "a/b.c", "a\x00b" }) |key| try std.testing.expect(!validSysctlKey(key));
    try std.testing.expectEqual(null, mknodFailure("fifo", 0, 4294967295));
    try std.testing.expectEqualStrings("linux-mknod", mknodFailure("socket", 0, 0).?.kind);
    try std.testing.expect(mknodFailure("char", -1, 0) != null);
}

test "settings follow XSH's acceptance rules" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fake: Fake = .{};
    try std.testing.expectEqual(null, try fake.set(arena, "file_project", "+7"));
    try std.testing.expectEqualStrings("7", fake.get("file_project").?);
    try std.testing.expectEqualStrings("linux fake file_project must fit in u32", (try fake.set(arena, "file_project", "4294967296")).?);
    try std.testing.expect(std.mem.startsWith(u8, (try fake.set(arena, "dry_run", "1")).?, "unknown linux fake setting `dry_run`; expected one of log, storage_fixture,"));
    try std.testing.expectEqual(@as(?i64, -5), parseSigned("-5"));
    try std.testing.expectEqual(@as(?i64, null), parseSigned("1_0"));
}
