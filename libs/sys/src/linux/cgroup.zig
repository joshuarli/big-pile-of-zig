//! The cgroup v2 CPU controller surface XSH's supervisor uses: `cpu.max`
//! parsing and scope creation under a caller-chosen root.

const std = @import("std");

pub const cpu_period_us: i64 = 100_000;

pub const CpuMax = struct { quota: i64, period: i64 };

pub const Error = error{ MalformedCpuMax, OutOfRange, UnsupportedPlatform, SystemCallFailed };

pub fn parseCpuMax(text: []const u8) Error!CpuMax {
    var words = std.mem.tokenizeAny(u8, text, " \t\r\n");
    const quota_text = words.next() orelse return error.MalformedCpuMax;
    const period_text = words.next() orelse return error.MalformedCpuMax;
    if (words.next() != null) return error.MalformedCpuMax;
    const quota = if (std.mem.eql(u8, quota_text, "max")) std.math.maxInt(i64) else std.fmt.parseInt(i64, quota_text, 10) catch return error.MalformedCpuMax;
    const period = std.fmt.parseInt(i64, period_text, 10) catch return error.MalformedCpuMax;
    if (quota <= 0 and quota != std.math.maxInt(i64)) return error.OutOfRange;
    if (period <= 0) return error.OutOfRange;
    return .{ .quota = quota, .period = period };
}

pub fn formatCpuMax(alloc: std.mem.Allocator, value: CpuMax) ![]const u8 {
    const quota = if (value.quota == std.math.maxInt(i64)) "max" else try std.fmt.allocPrint(alloc, "{d}", .{value.quota});
    return std.fmt.allocPrint(alloc, "{s} {d}", .{ quota, value.period });
}

pub fn cpuPercent(quota: i64) i64 {
    if (quota == std.math.maxInt(i64)) return std.math.maxInt(i64);
    const scaled = std.math.mul(i64, quota, 100) catch return std.math.maxInt(i64);
    return @divTrunc(scaled, cpu_period_us);
}

pub fn scopeName(alloc: std.mem.Allocator, prefix: []const u8, pid: i64) ![]const u8 {
    return std.fmt.allocPrint(alloc, "{s}-{d}.scope", .{ prefix, pid });
}

pub fn formatProbe(value: CpuMax, writer: anytype) !void {
    if (value.quota == std.math.maxInt(i64)) {
        try writer.print("cpu.max=max {d}\n", .{value.period});
    } else {
        try writer.print("cpu.max={d} {d}\n", .{ value.quota, value.period });
    }
}
