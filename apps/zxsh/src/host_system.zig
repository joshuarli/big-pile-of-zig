//! Host observations of the system, time and cpu modules, read as Rust XSH
//! reads them on each platform.
const std = @import("std");
const builtin = @import("builtin");

extern "c" fn sysconf(c_int) c_long;
extern "c" fn clock_getres(clockid: std.c.clockid_t, resolution: *std.c.timespec) c_int;

const nanos_per_second = 1_000_000_000;

/// A refused observation: `code` is the libc error when the message is its text.
pub const Failure = struct { kind: []const u8, message: []const u8 = "", code: ?std.posix.E = null };

pub fn Observation(comptime T: type) type {
    return union(enum) { value: T, failure: Failure };
}

pub const Memory = struct { available: i64, free: i64, swap_free: i64, swap_total: i64, total: i64 };
pub const OsRelease = struct { id: []const u8, name: []const u8, pretty_name: []const u8, version: []const u8, version_id: []const u8 };
pub const ExecutionUnits = struct { clock_ticks_per_second: i64, page_size_bytes: i64 };

const clock_ticks_query: c_int = switch (builtin.os.tag) {
    .macos => 3,
    .linux => 2,
    else => @compileError("zxsh requires macOS or Linux"),
};

const boot_clock: std.c.clockid_t = switch (builtin.os.tag) {
    .macos => .MONOTONIC,
    .linux => .BOOTTIME,
    else => @compileError("zxsh requires macOS or Linux"),
};

fn timespecNs(spec: std.c.timespec) ?i64 {
    const whole = std.math.mul(i64, @intCast(spec.sec), nanos_per_second) catch return null;
    return std.math.add(i64, whole, @intCast(spec.nsec)) catch null;
}

pub fn boottimeNs() Observation(i64) {
    var spec: std.c.timespec = undefined;
    _ = std.c.clock_gettime(boot_clock, &spec);
    const ns = timespecNs(spec) orelse return .{ .failure = .{ .kind = "time-boottime", .message = "boot clock exceeds the signed nanosecond range" } };
    return .{ .value = ns };
}

pub fn clockResolution() Observation(i64) {
    var spec: std.c.timespec = undefined;
    _ = clock_getres(.REALTIME, &spec);
    const ns = timespecNs(spec) orelse return .{ .failure = .{ .kind = "time-resolution", .message = "clock resolution out of range" } };
    return .{ .value = ns };
}

pub fn cpuCount() i64 {
    const count = std.Thread.getCpuCount() catch return 1;
    return std.math.cast(i64, count) orelse 1;
}

pub fn durationCompact(allocator: std.mem.Allocator, seconds: i64) error{OutOfMemory}![]u8 {
    var rest = @max(seconds, 0);
    const ss = @mod(rest, 60);
    rest = @divTrunc(rest, 60);
    const mm = @mod(rest, 60);
    rest = @divTrunc(rest, 60);
    const hh = @mod(rest, 24);
    const dd = @divTrunc(rest, 24);
    if (dd > 0) return std.fmt.allocPrint(allocator, "{d:>3}d{d:0>2}h", .{ dd, hh });
    if (hh > 0) return std.fmt.allocPrint(allocator, "  {d:>2}h{d:0>2}m", .{ hh, mm });
    return std.fmt.allocPrint(allocator, "   {d:>2}:{d:0>2}", .{ mm, ss });
}

pub fn executionUnits() Observation(ExecutionUnits) {
    const page_size = std.math.cast(i64, std.heap.pageSize()) orelse return .{ .failure = .{ .kind = "system-execution-units", .message = "page size exceeds the supported integer range" } };
    const ticks: i64 = sysconf(clock_ticks_query);
    if (page_size <= 0 or ticks <= 0) return .{ .failure = .{ .kind = "system-execution-units", .message = "host returned invalid page-size or clock-tick metadata" } };
    return .{ .value = .{ .clock_ticks_per_second = ticks, .page_size_bytes = page_size } };
}

fn sysctlFailure(code: std.posix.E) Failure {
    return .{ .kind = "system-sysctl", .code = code };
}

fn sysctlBytes(arena: std.mem.Allocator, name: [*:0]const u8) error{OutOfMemory}!Observation([]u8) {
    var size: usize = 0;
    if (std.c.sysctlbyname(name, null, &size, null, 0) != 0) return .{ .failure = sysctlFailure(std.posix.errno(@as(c_int, -1))) };
    const buffer = try arena.alloc(u8, size);
    if (std.c.sysctlbyname(name, buffer.ptr, &size, null, 0) != 0) return .{ .failure = sysctlFailure(std.posix.errno(@as(c_int, -1))) };
    var bytes = buffer[0..size];
    if (bytes.len != 0 and bytes[bytes.len - 1] == 0) bytes = bytes[0 .. bytes.len - 1];
    return .{ .value = bytes };
}

pub fn memory(arena: std.mem.Allocator) error{OutOfMemory}!Observation(Memory) {
    if (builtin.os.tag == .macos) {
        var total: u64 = 0;
        var size: usize = @sizeOf(u64);
        if (std.c.sysctlbyname("hw.memsize", &total, &size, null, 0) != 0) return .{ .failure = sysctlFailure(std.posix.errno(@as(c_int, -1))) };
        return .{ .value = .{ .total = @bitCast(total), .available = 0, .free = 0, .swap_total = 0, .swap_free = 0 } };
    }
    const text = switch (try readFile(arena, "/proc/meminfo")) {
        .value => |bytes| bytes,
        .failure => |failure| return .{ .failure = .{ .kind = "system-memory", .code = failure.code } },
    };
    return parseMeminfo(arena, text);
}

fn parseMeminfo(arena: std.mem.Allocator, text: []const u8) error{OutOfMemory}!Observation(Memory) {
    const names = [_][]const u8{ "MemTotal", "MemAvailable", "MemFree", "SwapTotal", "SwapFree" };
    var found: [names.len]?i64 = @splat(null);
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        const key = line[0..colon];
        var fields = std.mem.tokenizeAny(u8, line[colon + 1 ..], " \t\n\r\x0b\x0c");
        const number = fields.next() orelse continue;
        const unit = fields.next() orelse continue;
        if (!std.mem.eql(u8, unit, "kB")) continue;
        const value = std.fmt.parseInt(i64, number, 10) catch return .{ .failure = .{ .kind = "system-memory", .message = try std.fmt.allocPrint(arena, "invalid numeric value for `{s}` in /proc/meminfo", .{key}) } };
        for (names, &found) |name, *slot| {
            if (std.mem.eql(u8, name, key)) slot.* = std.math.mul(i64, value, 1024) catch if (value < 0) std.math.minInt(i64) else std.math.maxInt(i64);
        }
    }
    for (names, found) |name, slot| {
        if (slot == null) return .{ .failure = .{ .kind = "system-memory", .message = try std.fmt.allocPrint(arena, "missing `{s}` in /proc/meminfo", .{name}) } };
    }
    return .{ .value = .{ .total = found[0].?, .available = found[1].?, .free = found[2].?, .swap_total = found[3].?, .swap_free = found[4].? } };
}

pub fn osRelease(arena: std.mem.Allocator) error{OutOfMemory}!Observation(OsRelease) {
    if (builtin.os.tag == .macos) {
        const version: []const u8 = switch (try sysctlBytes(arena, "kern.osproductversion")) {
            .value => |bytes| try @import("source.zig").lossyUtf8(arena, bytes),
            .failure => "",
        };
        const pretty = if (version.len == 0) "macOS" else try std.fmt.allocPrint(arena, "macOS {s}", .{version});
        return .{ .value = .{ .name = "macOS", .pretty_name = pretty, .version = version, .version_id = version, .id = "macos" } };
    }
    const text = switch (try readFile(arena, "/etc/os-release")) {
        .value => |bytes| bytes,
        .failure => switch (try readFile(arena, "/usr/lib/os-release")) {
            .value => |bytes| bytes,
            .failure => |failure| return .{ .failure = .{ .kind = "system-os-release", .code = failure.code } },
        },
    };
    var name: ?[]const u8 = null;
    var pretty: ?[]const u8 = null;
    var version: []const u8 = "";
    var version_id: []const u8 = "";
    var id: ?[]const u8 = null;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r\x0b\x0c");
        if (line.len == 0 or line[0] == '#') continue;
        const equals = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        const key = line[0..equals];
        const value = try unquote(arena, line[equals + 1 ..]);
        if (std.mem.eql(u8, key, "NAME")) name = value;
        if (std.mem.eql(u8, key, "PRETTY_NAME")) pretty = value;
        if (std.mem.eql(u8, key, "VERSION")) version = value;
        if (std.mem.eql(u8, key, "VERSION_ID")) version_id = value;
        if (std.mem.eql(u8, key, "ID")) id = value;
    }
    const resolved = name orelse "Linux";
    return .{ .value = .{ .name = resolved, .pretty_name = pretty orelse resolved, .version = version, .version_id = version_id, .id = id orelse "linux" } };
}

fn unquote(arena: std.mem.Allocator, raw: []const u8) error{OutOfMemory}![]const u8 {
    const value = std.mem.trim(u8, raw, " \t\r\x0b\x0c");
    const lossy = @import("source.zig").lossyUtf8;
    if (value.len < 2 or !((value[0] == '"' and value[value.len - 1] == '"') or (value[0] == '\'' and value[value.len - 1] == '\''))) return lossy(arena, value);
    var out: std.ArrayList(u8) = .empty;
    var escaped = false;
    for (value[1 .. value.len - 1]) |byte| {
        if (escaped) {
            try out.append(arena, byte);
            escaped = false;
        } else if (byte == '\\') {
            escaped = true;
        } else try out.append(arena, byte);
    }
    return lossy(arena, out.items);
}

fn readFile(arena: std.mem.Allocator, path: [*:0]const u8) error{OutOfMemory}!Observation([]u8) {
    const fd = std.c.open(path, .{ .CLOEXEC = true });
    if (fd < 0) return .{ .failure = .{ .kind = "", .code = std.posix.errno(fd) } };
    defer _ = std.c.close(fd);
    var out: std.ArrayList(u8) = .empty;
    var chunk: [4096]u8 = undefined;
    while (true) {
        const count = std.c.read(fd, &chunk, chunk.len);
        const code = std.posix.errno(count);
        if (code == .INTR) continue;
        if (code != .SUCCESS) return .{ .failure = .{ .kind = "", .code = code } };
        if (count == 0) return .{ .value = out.items };
        try out.appendSlice(arena, chunk[0..@intCast(count)]);
    }
}
