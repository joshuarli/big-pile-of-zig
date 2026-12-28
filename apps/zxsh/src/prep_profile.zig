//! Opt-in per-stage preparation and execution attribution.
//! Active only when `ZXSH_PREP_PROFILE_FILE` is set in the environment.
//! Never alters stdout, stderr, exit status, or causal program state.

const std = @import("std");
const builtin = @import("builtin");
const eval_counts = @import("eval_counts.zig");

pub const Profile = struct {
    active: bool = false,
    path: ?[]const u8 = null,
    discover_load_cpu_ns: u64 = 0,
    parse_cpu_ns: u64 = 0,
    check_cpu_ns: u64 = 0,
    lower_cpu_ns: u64 = 0,
    verify_cpu_ns: u64 = 0,
    cache_read_cpu_ns: u64 = 0,
    cache_decode_cpu_ns: u64 = 0,
    cache_validate_cpu_ns: u64 = 0,
    eval_cpu_ns: u64 = 0,
    total_cpu_ns: u64 = 0,
    total_wall_ns: u64 = 0,
    files: usize = 0,
    source_bytes: usize = 0,
    exprs: usize = 0,
    funcs: usize = 0,
    ir_insts: usize = 0,
    ir_types: usize = 0,
    ir_strings: usize = 0,
    ir_spans: usize = 0,
    ir_extra: usize = 0,
    rss_after_load_kib: u64 = 0,
    rss_after_check_kib: u64 = 0,
    rss_after_lower_kib: u64 = 0,
    rss_after_verify_kib: u64 = 0,
    rss_after_eval_kib: u64 = 0,
    peak_rss_kib: u64 = 0,
    cache_status: []const u8 = "disabled",
};

pub threadlocal var current: Profile = .{};

pub fn begin(env: *const std.process.Environ.Map) void {
    eval_counts.begin(env);
    current = .{};
    const path = env.get("ZXSH_PREP_PROFILE_FILE") orelse return;
    if (path.len == 0) return;
    current.active = true;
    current.path = path;
}

pub fn cpuNs() u64 {
    if (comptime builtin.os.tag == .linux) {
        var ts: std.c.timespec = undefined;
        if (std.c.clock_gettime(.PROCESS_CPUTIME_ID, &ts) == 0) {
            return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
        }
    }
    return 0;
}

pub fn wallNs() u64 {
    if (comptime builtin.os.tag == .linux) {
        var ts: std.c.timespec = undefined;
        if (std.c.clock_gettime(.MONOTONIC, &ts) == 0) {
            return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
        }
    }
    return 0;
}

pub fn peakRssKib() u64 {
    if (comptime builtin.os.tag == .linux) {
        const ru = std.posix.getrusage(std.posix.rusage.SELF);
        return if (ru.maxrss > 0) @intCast(ru.maxrss) else 0;
    }
    return 0;
}

pub fn currentRssKib() u64 {
    if (comptime builtin.os.tag == .linux) {
        const fd = std.c.open("/proc/self/statm", .{ .ACCMODE = .RDONLY });
        if (fd < 0) return peakRssKib();
        defer _ = std.c.close(fd);
        var buf: [128]u8 = undefined;
        const n = std.c.read(fd, &buf, buf.len);
        if (n <= 0) return peakRssKib();
        var it = std.mem.tokenizeScalar(u8, buf[0..@intCast(n)], ' ');
        _ = it.next() orelse return peakRssKib();
        const resident_str = it.next() orelse return peakRssKib();
        const pages = std.fmt.parseInt(u64, resident_str, 10) catch return peakRssKib();
        return pages * (@as(u64, std.heap.pageSize()) / 1024);
    }
    return 0;
}

pub fn finish(start_cpu: u64, start_wall: u64) void {
    defer eval_counts.finish();
    if (!current.active) return;
    const path = current.path orelse return;
    current.total_cpu_ns = cpuNs() -| start_cpu;
    current.total_wall_ns = wallNs() -| start_wall;
    current.peak_rss_kib = peakRssKib();

    var path_z_buf: [4096]u8 = undefined;
    if (path.len >= path_z_buf.len) return;
    @memcpy(path_z_buf[0..path.len], path);
    path_z_buf[path.len] = 0;

    const fd = std.c.open(@ptrCast(&path_z_buf), .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true }, @as(std.c.mode_t, 0o600));
    if (fd < 0) return;
    defer _ = std.c.close(fd);

    var out_buf: [2048]u8 = undefined;
    const line = std.fmt.bufPrint(
        &out_buf,
        "{{\"cache_status\":\"{s}\",\"discover_load_cpu_ns\":{d},\"parse_cpu_ns\":{d},\"check_cpu_ns\":{d},\"lower_cpu_ns\":{d},\"verify_cpu_ns\":{d},\"cache_read_cpu_ns\":{d},\"cache_decode_cpu_ns\":{d},\"cache_validate_cpu_ns\":{d},\"eval_cpu_ns\":{d},\"total_cpu_ns\":{d},\"total_wall_ns\":{d},\"files\":{d},\"source_bytes\":{d},\"exprs\":{d},\"funcs\":{d},\"ir_insts\":{d},\"ir_types\":{d},\"ir_strings\":{d},\"ir_spans\":{d},\"ir_extra\":{d},\"rss_after_load_kib\":{d},\"rss_after_check_kib\":{d},\"rss_after_lower_kib\":{d},\"rss_after_verify_kib\":{d},\"rss_after_eval_kib\":{d},\"peak_rss_kib\":{d}}}\n",
        .{
            current.cache_status,
            current.discover_load_cpu_ns,
            current.parse_cpu_ns,
            current.check_cpu_ns,
            current.lower_cpu_ns,
            current.verify_cpu_ns,
            current.cache_read_cpu_ns,
            current.cache_decode_cpu_ns,
            current.cache_validate_cpu_ns,
            current.eval_cpu_ns,
            current.total_cpu_ns,
            current.total_wall_ns,
            current.files,
            current.source_bytes,
            current.exprs,
            current.funcs,
            current.ir_insts,
            current.ir_types,
            current.ir_strings,
            current.ir_spans,
            current.ir_extra,
            current.rss_after_load_kib,
            current.rss_after_check_kib,
            current.rss_after_lower_kib,
            current.rss_after_verify_kib,
            current.rss_after_eval_kib,
            current.peak_rss_kib,
        },
    ) catch return;
    var written: usize = 0;
    while (written < line.len) {
        const n = std.c.write(fd, line[written..].ptr, line.len - written);
        if (n <= 0) break;
        written += @intCast(n);
    }
}
