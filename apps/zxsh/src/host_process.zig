//! Signal names and the host process table, as XSH's `process` module
//! reports them.

const std = @import("std");
const builtin = @import("builtin");
const source = @import("source.zig");

const DarwinFdSet = [32]u32;
const darwin_fionread = 0x4004667f;
extern "c" fn select(nfds: c_int, readfds: ?*DarwinFdSet, writefds: ?*DarwinFdSet, exceptfds: ?*DarwinFdSet, timeout: *std.c.timeval) c_int;

/// Darwin poll can omit EOF readiness on a FIFO after the last writer closes.
pub fn darwinFifoReadiness(fd: std.posix.fd_t) i16 {
    if (comptime builtin.os.tag != .macos) return 0;
    const fd_count = @bitSizeOf(DarwinFdSet);
    if (fd < 0 or fd >= fd_count) return 0;
    const bit: usize = @intCast(fd);
    var readers: DarwinFdSet = @splat(0);
    readers[bit / 32] = @as(u32, 1) << @intCast(bit % 32);
    var timeout: std.c.timeval = .{ .sec = 0, .usec = 0 };
    if (select(fd + 1, &readers, null, null, &timeout) != 1) return 0;
    var buffered: c_int = 0;
    if (std.c.ioctl(fd, darwin_fionread, &buffered) == 0 and buffered > 0) return std.posix.POLL.IN;
    return std.posix.POLL.HUP;
}

pub const Signal = struct { name: []const u8, number: u8 };

pub const SignalError = error{ Empty, Unknown, OutOfRange };

const max_signal_number = 128;

const names = [_]struct { []const u8, std.posix.SIG }{
    .{ "HUP", .HUP },     .{ "INT", .INT },       .{ "QUIT", .QUIT },   .{ "ILL", .ILL },
    .{ "TRAP", .TRAP },   .{ "ABRT", .ABRT },     .{ "FPE", .FPE },     .{ "KILL", .KILL },
    .{ "BUS", .BUS },     .{ "SEGV", .SEGV },     .{ "SYS", .SYS },     .{ "PIPE", .PIPE },
    .{ "ALRM", .ALRM },   .{ "TERM", .TERM },     .{ "URG", .URG },     .{ "STOP", .STOP },
    .{ "TSTP", .TSTP },   .{ "CONT", .CONT },     .{ "CHLD", .CHLD },   .{ "TTIN", .TTIN },
    .{ "TTOU", .TTOU },   .{ "IO", .IO },         .{ "XCPU", .XCPU },   .{ "XFSZ", .XFSZ },
    .{ "VTALRM", .VTALRM }, .{ "PROF", .PROF },   .{ "WINCH", .WINCH }, .{ "USR1", .USR1 },
    .{ "USR2", .USR2 },
} ++ switch (builtin.os.tag) {
    .linux => [_]struct { []const u8, std.posix.SIG }{ .{ "STKFLT", .STKFLT }, .{ "PWR", .PWR } },
    .macos => [_]struct { []const u8, std.posix.SIG }{ .{ "EMT", .EMT }, .{ "INFO", .INFO } },
    else => [_]struct { []const u8, std.posix.SIG }{},
};

const aliases = [_]struct { []const u8, []const u8 }{ .{ "IOT", "ABRT" }, .{ "CLD", "CHLD" }, .{ "POLL", "IO" } };

fn named(name: []const u8) ?Signal {
    for (names) |entry| if (std.mem.eql(u8, entry[0], name)) return .{ .name = entry[0], .number = @intCast(@intFromEnum(entry[1])) };
    for (aliases) |alias| if (std.mem.eql(u8, alias[0], name)) return named(alias[1]);
    return null;
}

fn numbered(number: u8) ?Signal {
    for (names) |entry| if (@intFromEnum(entry[1]) == number) return .{ .name = entry[0], .number = number };
    if (builtin.os.tag == .linux) {
        const min = std.c.sigrtmin();
        const max = std.c.sigrtmax();
        if (number == min) return .{ .name = "RTMIN", .number = number };
        if (number == max) return .{ .name = "RTMAX", .number = number };
        if (number > min and number < max) return .{ .name = realtime_names[number - min], .number = number };
    }
    return null;
}

const realtime_names: [max_signal_number][]const u8 = names: {
    @setEvalBranchQuota(50_000);
    var result: [max_signal_number][]const u8 = undefined;
    for (&result, 0..) |*name, offset| name.* = std.fmt.comptimePrint("RTMIN+{d}", .{offset});
    break :names result;
};

pub fn realtimeSignalNumber(name: []const u8) ?u8 {
    if (builtin.os.tag != .linux or name.len < 5) return null;
    const from_min = std.ascii.eqlIgnoreCase(name[0..5], "RTMIN");
    if (!from_min and !std.ascii.eqlIgnoreCase(name[0..5], "RTMAX")) return null;
    const min = std.c.sigrtmin();
    const max = std.c.sigrtmax();
    if (name.len == 5) return if (from_min) min else max;
    if (name.len < 7 or name[5] != @as(u8, if (from_min) '+' else '-') or !allDigits(name[6..])) return null;
    const offset = std.fmt.parseInt(u8, name[6..], 10) catch return null;
    if (offset > max - min) return null;
    return if (from_min) min + offset else max - offset;
}

/// `text` is a name, with or without `SIG` and in any case, or a number;
/// `0` is the probe signal, named `EXIT`. A number with no name is named
/// by its digits, so the result borrows `text`.
pub fn parseSignal(text: []const u8) SignalError!Signal {
    if (text.len == 0) return error.Empty;
    if (std.ascii.isDigit(text[0]) or text[0] == '-' or text[0] == '+') {
        const number = std.fmt.parseInt(i64, text, 10) catch return if (text[0] == '-' or allDigits(text)) error.OutOfRange else error.Unknown;
        if (number < 0 or number > max_signal_number) return error.OutOfRange;
        if (number == 0) return .{ .name = "EXIT", .number = 0 };
        return numbered(@intCast(number)) orelse .{ .name = text, .number = @intCast(number) };
    }
    const bare_text = if (text.len >= 3 and std.ascii.eqlIgnoreCase(text[0..3], "SIG")) text[3..] else text;
    if (realtimeSignalNumber(bare_text)) |number| return numbered(number).?;
    var upper: [16]u8 = undefined;
    if (text.len > upper.len) return error.Unknown;
    const name = std.ascii.upperString(&upper, text);
    const bare = if (std.mem.startsWith(u8, name, "SIG")) name[3..] else name;
    if (std.mem.eql(u8, bare, "EXIT")) return .{ .name = "EXIT", .number = 0 };
    return named(bare) orelse error.Unknown;
}

test "EXIT and SIGEXIT name the probe signal" {
    for ([_][]const u8{ "EXIT", "sigexit" }) |name| {
        const signal = try parseSignal(name);
        try std.testing.expectEqualStrings("EXIT", signal.name);
        try std.testing.expectEqual(@as(u8, 0), signal.number);
    }
}

test "Linux real-time signals use their canonical names by number" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const min = std.c.sigrtmin();
    const max = std.c.sigrtmax();
    try std.testing.expectEqualStrings("RTMAX", (try parseSignal("sigrtmax")).name);
    try std.testing.expectEqual(min + 1, (try parseSignal("RTMIN+1")).number);
    try std.testing.expectEqual(max - 1, (try parseSignal("RTMAX-1")).number);
    const digits = try std.fmt.allocPrint(std.testing.allocator, "{d}", .{min + 1});
    defer std.testing.allocator.free(digits);
    try std.testing.expectEqualStrings("RTMIN+1", (try parseSignal(digits)).name);
    try std.testing.expectError(error.Unknown, parseSignal("RTMIN-1"));
    try std.testing.expectError(error.Unknown, parseSignal("RTMAX-100"));
}

fn allDigits(text: []const u8) bool {
    for (text) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

pub fn signalMessage(err: SignalError) []const u8 {
    return switch (err) {
        error.Empty => "signal cannot be empty",
        error.Unknown => "unknown signal",
        error.OutOfRange => "signal number is out of range",
    };
}

pub const Row = struct {
    pid: i64,
    parent_pid: i64,
    uid: i64,
    /// The executable's short name.
    command: []const u8,
    argv0: []const u8,
    /// Each argument preceded by a space, as XSH joins them.
    argv: []const u8,
    /// The owner's login name, or the uid's digits when it has none.
    user: []const u8,
    /// One letter: "R", "S", "Z" and so on.
    status: []const u8,
    /// Zero when the host does not report a start time.
    start_time_ms: i64,
    /// Present only where the host samples counters (Linux).
    sampling: ?Sampling,
};

/// In XSH's order: user_ticks, system_ticks, cpu_ticks, start_ticks,
/// ticks_per_second, rss_bytes, vsize_bytes, pgrp, session, tty_number,
/// nice, priority, thread_count, processor.
pub const Sampling = struct { counters: [14]i64, tty: []const u8 };

fn userName(arena: std.mem.Allocator, uid: u32) error{OutOfMemory}![]const u8 {
    var entry: std.c.passwd = undefined;
    var buffer: [4096]u8 = undefined;
    var found: ?*std.c.passwd = null;
    if (std.c.getpwuid_r(uid, &entry, &buffer, buffer.len, &found) == 0) if (found) |record| if (record.name) |name| return arena.dupe(u8, std.mem.span(name));
    return std.fmt.allocPrint(arena, "{d}", .{uid});
}

fn darwinStatus(status: u32) []const u8 {
    return switch (status) {
        1 => "I",
        2 => "R",
        3 => "S",
        4 => "T",
        5 => "Z",
        else => "?",
    };
}

/// Every process the host reports, including zombies, which have no
/// arguments. Strings are allocated in `arena`.
pub fn list(arena: std.mem.Allocator, io: std.Io) error{ OutOfMemory, Unexpected }![]Row {
    return switch (builtin.os.tag) {
        .macos => darwinList(arena),
        .linux => linuxRows(arena, io, "/proc", null, null) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.Unexpected,
        },
        else => error.Unexpected,
    };
}

extern "c" fn proc_listallpids(buffer: ?*anyopaque, size: c_int) c_int;
extern "c" fn proc_pidinfo(pid: c_int, flavor: c_int, arg: u64, buffer: ?*anyopaque, size: c_int) c_int;

const proc_pidtbsdinfo = 3;
const kern_procargs2 = 49;

const BsdInfo = extern struct {
    flags: u32,
    status: u32,
    xstatus: u32,
    pid: u32,
    ppid: u32,
    uid: u32,
    gid: u32,
    ruid: u32,
    rgid: u32,
    svuid: u32,
    svgid: u32,
    rfu_1: u32,
    comm: [16]u8,
    name: [32]u8,
    nfiles: u32,
    pgid: u32,
    pjobc: u32,
    e_tdev: u32,
    e_tpgid: u32,
    nice: i32,
    start_tvsec: u64,
    start_tvusec: u64,
};

fn darwinList(arena: std.mem.Allocator) error{ OutOfMemory, Unexpected }![]Row {
    var capacity: usize = 1024;
    const pids = while (true) {
        const buffer = try arena.alloc(c_int, capacity);
        const count = proc_listallpids(buffer.ptr, @intCast(buffer.len * @sizeOf(c_int)));
        if (count < 0) return error.Unexpected;
        if (@as(usize, @intCast(count)) < capacity) break buffer[0..@intCast(count)];
        capacity *= 2;
    };
    var rows: std.ArrayList(Row) = .empty;
    var arguments: std.ArrayList(u8) = .empty;
    for (pids) |pid| {
        var info: BsdInfo = undefined;
        if (proc_pidinfo(pid, proc_pidtbsdinfo, 0, &info, @sizeOf(BsdInfo)) != @sizeOf(BsdInfo)) continue;
        const command = try arena.dupe(u8, std.mem.sliceTo(&info.comm, 0));
        const start_time_ms = std.math.mul(i64, @intCast(info.start_tvsec), 1000) catch std.math.maxInt(i64);
        var row: Row = .{ .pid = pid, .parent_pid = info.ppid, .uid = info.uid, .command = command, .argv0 = "", .argv = "", .user = try userName(arena, info.uid), .status = darwinStatus(info.status), .start_time_ms = start_time_ms +| @as(i64, @intCast(info.start_tvusec / 1000)), .sampling = null };
        var mib = [_]c_int{ std.c.CTL.KERN, kern_procargs2, pid };
        var size: usize = 0;
        if (std.c.sysctl(&mib, mib.len, null, &size, null, 0) == 0 and size != 0) {
            try arguments.resize(arena, size);
            if (std.c.sysctl(&mib, mib.len, arguments.items.ptr, &size, null, 0) == 0 and size >= @sizeOf(c_int)) {
                const words = try darwinArguments(arena, arguments.items[0..size]);
                row.argv0 = words.argv0;
                row.argv = words.argv;
            }
        }
        if (row.argv0.len != 0) row.command = std.fs.path.basename(row.argv0);
        try rows.append(arena, row);
    }
    std.sort.pdq(Row, rows.items, {}, struct {
        fn lessThan(_: void, a: Row, b: Row) bool {
            return a.pid < b.pid;
        }
    }.lessThan);
    return rows.items;
}

fn darwinArguments(arena: std.mem.Allocator, raw: []const u8) error{OutOfMemory}!struct { argv0: []const u8, argv: []const u8 } {
    const argc = std.mem.readInt(c_int, raw[0..@sizeOf(c_int)], builtin.cpu.arch.endian());
    var at: usize = @sizeOf(c_int);
    while (at < raw.len and raw[at] != 0) at += 1;
    while (at < raw.len and raw[at] == 0) at += 1;
    var joined: std.ArrayList(u8) = .empty;
    var argv0: []const u8 = "";
    var index: c_int = 0;
    while (index < argc and at < raw.len) : (index += 1) {
        const end = std.mem.indexOfScalarPos(u8, raw, at, 0) orelse raw.len;
        if (index == 0) argv0 = try arena.dupe(u8, raw[at..end]);
        try joined.append(arena, ' ');
        try joined.appendSlice(arena, raw[at..end]);
        at = end + 1;
    }
    return .{ .argv0 = argv0, .argv = joined.items };
}

/// USER_HZ, which Linux fixes at 100 for every stat field it reports in ticks.
const linux_ticks_per_second = 100;

const ProcRead = union(enum) { text: []const u8, errno: std.posix.E, too_large };

fn readProcFile(arena: std.mem.Allocator, dir_fd: std.posix.fd_t, rel_path: []const u8, max_bytes: usize) error{OutOfMemory}!ProcRead {
    var path_buf: [128]u8 = undefined;
    if (rel_path.len >= path_buf.len) return .{ .errno = .NAMETOOLONG };
    @memcpy(path_buf[0..rel_path.len], rel_path);
    path_buf[rel_path.len] = 0;
    const fd = std.c.openat(dir_fd, path_buf[0..rel_path.len :0], .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    if (fd < 0) return .{ .errno = std.posix.errno(fd) };
    defer _ = std.c.close(fd);
    var data: std.ArrayList(u8) = .empty;
    var chunk: [4096]u8 = undefined;
    while (true) {
        const count = std.c.read(fd, &chunk, chunk.len);
        if (count < 0) {
            const code = std.posix.errno(count);
            if (code == .INTR) continue;
            return .{ .errno = code };
        }
        if (count == 0) break;
        const n: usize = @intCast(count);
        if (data.items.len + n > max_bytes) return .too_large;
        try data.appendSlice(arena, chunk[0..n]);
    }
    return .{ .text = data.items };
}

const BootTime = union(enum) { ms: i64, errno: std.posix.E, message: []const u8 };

fn linuxBootTimeMs(stat: ProcRead) BootTime {
    const text = switch (stat) {
        .text => |text| text,
        .errno => |code| return .{ .errno = code },
        .too_large => return .{ .message = "/proc/stat exceeds 1 MiB" },
    };
    if (!std.unicode.utf8ValidateSlice(text)) return .{ .message = "stream did not contain valid UTF-8" };
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| if (std.mem.startsWith(u8, line, "btime ")) {
        const seconds = std.fmt.parseInt(i64, std.mem.trim(u8, line[6..], " \t\r"), 10) catch
            return .{ .message = "could not parse /proc/stat btime" };
        return .{ .ms = seconds *| 1000 };
    };
    return .{ .message = "could not find /proc/stat btime" };
}

const LinuxStat = struct { command: []const u8, status: []const u8, parent_pid: i64, counters: [14]i64 };
const StatParse = union(enum) { exited, malformed, stat: LinuxStat };

fn decodeLinuxStat(stat: []const u8, page_size: i64, ticks: i64) StatParse {
    if (!std.unicode.utf8ValidateSlice(stat)) return .malformed;
    const close = std.mem.lastIndexOf(u8, stat, ") ") orelse return .malformed;
    if (std.mem.indexOfScalar(u8, stat[0..close], '(') == null) return .malformed;
    var words = std.mem.tokenizeAny(u8, stat[close + 2 ..], " \t\n");
    if (std.mem.eql(u8, words.next() orelse return .malformed, "X")) return .exited;
    return .{ .stat = parseLinuxStat(stat, page_size, ticks) orelse return .malformed };
}

fn parseLinuxStat(stat: []const u8, page_size: i64, ticks: i64) ?LinuxStat {
    const open = std.mem.indexOfScalar(u8, stat, '(') orelse return null;
    const close = std.mem.lastIndexOf(u8, stat, ") ") orelse return null;
    if (close <= open) return null;
    var words = std.mem.tokenizeAny(u8, stat[close + 2 ..], " \t\n");
    var fields: [37][]const u8 = undefined;
    var count: usize = 0;
    while (words.next()) |word| {
        if (count == fields.len) break;
        fields[count] = word;
        count += 1;
    }
    if (count < fields.len) return null;
    const integer = struct {
        fn at(all: []const []const u8, index: usize) ?i64 {
            return std.fmt.parseInt(i64, all[index], 10) catch null;
        }
    }.at;
    const parent_pid = integer(&fields, 1) orelse return null;
    const user_ticks = integer(&fields, 11) orelse return null;
    const system_ticks = integer(&fields, 12) orelse return null;
    const start_ticks = integer(&fields, 19) orelse return null;
    const rss_bytes = std.math.mul(i64, integer(&fields, 21) orelse return null, page_size) catch return null;
    const cpu_ticks = std.math.add(i64, user_ticks, system_ticks) catch return null;
    var counters: [14]i64 = .{ user_ticks, system_ticks, cpu_ticks, start_ticks, ticks, rss_bytes, 0, 0, 0, 0, 0, 0, 0, 0 };
    for ([_]usize{ 20, 2, 3, 4, 16, 15, 17, 36 }, 6..) |field, target| counters[target] = integer(&fields, field) orelse return null;
    for ([_]usize{ 0, 1, 2, 3, 5, 6, 7, 8, 12, 13 }) |index| if (counters[index] < 0) return null;
    return .{ .command = stat[open + 1 .. close], .status = fields[0], .parent_pid = parent_pid, .counters = counters };
}

fn linuxTtyName(arena: std.mem.Allocator, number: i64) error{OutOfMemory}![]const u8 {
    if (number == 0) return "?";
    const device: u32 = @truncate(@as(u64, @bitCast(number)));
    const major = (device >> 8) & 0xfff;
    const minor = (device & 0xff) | ((device >> 12) & 0xfff00);
    if (major == 4) return if (minor < 64) std.fmt.allocPrint(arena, "tty{d}", .{minor}) else std.fmt.allocPrint(arena, "ttyS{d}", .{minor - 64});
    if (major >= 136 and major <= 143) return std.fmt.allocPrint(arena, "pts/{d}", .{(major - 136) * 256 + minor});
    if (major == 5 and minor <= 2) return ([_][]const u8{ "tty", "console", "ptmx" })[minor];
    return std.fmt.allocPrint(arena, "{d}:{d}", .{ major, minor });
}

pub const SampleFailure = union(enum) { errno: std.posix.E, malformed_pid: i64, oversized_stat, bad_utf8 };

pub fn linuxTickRate() i64 {
    const ticks = std.c.getauxval(std.elf.AT.CLKTCK);
    return if (ticks > 0) std.math.cast(i64, ticks) orelse linux_ticks_per_second else linux_ticks_per_second;
}

pub fn linuxRows(arena: std.mem.Allocator, io: std.Io, root: []const u8, boot: ?i64, failure: ?*SampleFailure) ![]Row {
    var dir = try std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
    defer dir.close(io);
    const boot_time_ms = boot orelse switch (linuxBootTimeMs(try readProcFile(arena, dir.handle, "stat", 1 << 20))) {
        .ms => |ms| ms,
        else => return error.Unexpected,
    };
    const page_size: i64 = @intCast(std.heap.pageSize());
    const ticks = linuxTickRate();
    var rows: std.ArrayList(Row) = .empty;
    var entries = dir.iterate();
    while (try entries.next(io)) |entry| {
        const pid = std.fmt.parseInt(i64, entry.name, 10) catch continue;
        var buffer: [64]u8 = undefined;
        const stat_path = std.fmt.bufPrint(&buffer, "{s}/stat", .{entry.name}) catch continue;
        const stat_text = switch (try readProcFile(arena, dir.handle, stat_path, 1 << 16)) {
            .text => |text| text,
            .errno => |code| {
                if (failure == null or code == .NOENT or code == .SRCH or code == .ACCES or code == .PERM) continue;
                failure.?.* = .{ .errno = code };
                return error.SampleFailed;
            },
            .too_large => {
                if (failure) |detail| {
                    detail.* = .oversized_stat;
                    return error.SampleFailed;
                }
                continue;
            },
        };
        if (!std.unicode.utf8ValidateSlice(stat_text)) {
            if (failure) |detail| {
                detail.* = .bad_utf8;
                return error.SampleFailed;
            }
            continue;
        }
        const stat = switch (decodeLinuxStat(stat_text, page_size, ticks)) {
            .stat => |stat| stat,
            .exited => continue,
            .malformed => {
                if (failure) |detail| {
                    detail.* = .{ .malformed_pid = pid };
                    return error.SampleFailed;
                }
                continue;
            },
        };
        const name = std.fmt.bufPrintSentinel(&buffer, "{s}", .{entry.name}, 0) catch continue;
        var meta: std.os.linux.Statx = undefined;
        const stat_code = std.posix.errno(std.c.statx(dir.handle, name, 0, .{ .UID = true }, &meta));
        if (failure) |detail| if (stat_code != .SUCCESS) {
            if (stat_code == .NOENT or stat_code == .SRCH) continue;
            detail.* = .{ .errno = stat_code };
            return error.SampleFailed;
        };
        const uid = if (stat_code == .SUCCESS) meta.uid else 0;
        const row = try linuxRowFromStat(arena, dir.handle, name, pid, uid, stat, boot_time_ms, ticks);
        try rows.append(arena, row);
    }
    std.sort.pdq(Row, rows.items, {}, struct {
        fn lessThan(_: void, a: Row, b: Row) bool {
            return a.pid < b.pid;
        }
    }.lessThan);
    return rows.items;
}

fn linuxRowFromStat(arena: std.mem.Allocator, dir_fd: std.posix.fd_t, name: []const u8, pid: i64, uid: u32, stat: LinuxStat, boot_time_ms: i64, ticks: i64) error{OutOfMemory}!Row {
    var buffer: [128]u8 = undefined;
    var row: Row = .{ .pid = pid, .parent_pid = stat.parent_pid, .uid = uid, .command = stat.command, .argv0 = "", .argv = "", .user = try userName(arena, uid), .status = stat.status, .start_time_ms = boot_time_ms +| @divTrunc(stat.counters[3] *| 1000, ticks), .sampling = .{ .counters = stat.counters, .tty = try linuxTtyName(arena, stat.counters[9]) } };
    const cmdline_path = std.fmt.bufPrint(&buffer, "{s}/cmdline", .{name}) catch unreachable;
    const kernel_thread = std.mem.startsWith(u8, stat.command, "[") and std.mem.endsWith(u8, stat.command, "]");
    const cmdline = if (kernel_thread) "" else switch (try readProcFile(arena, dir_fd, cmdline_path, 1 << 20)) {
        .text => |text| text,
        else => "",
    };
    var joined: std.ArrayList(u8) = .empty;
    var words = std.mem.tokenizeScalar(u8, cmdline, 0);
    while (words.next()) |raw| {
        const word = try source.lossyUtf8(arena, raw);
        if (joined.items.len == 0) row.argv0 = word else try joined.append(arena, ' ');
        try joined.appendSlice(arena, word);
    }
    if (row.command.len == 0) row.command = std.fs.path.basename(row.argv0);
    if (joined.items.len == 0) row.argv0 = row.command;
    row.argv = if (joined.items.len == 0) row.command else joined.items;
    return row;
}

/// Snapshot the owners at stream creation. Only the current owner's command
/// line and sorted task IDs survive between pulls. No procfs handle escapes.
pub const Threads = struct {
    const Owner = struct { pid: i32, uid: u32 };
    /// Strings in owner borrow the cursor's arena until the next owner or
    /// deinit. status and name borrow the scratch storage supplied to step.
    pub const Thread = struct { owner: Row, id: i32, status: []const u8, name: []const u8 };
    owners: []Owner,
    index: usize = 0,
    boot_ms: i64,
    ticks: i64,
    local: std.heap.ArenaAllocator,
    owner: Row = undefined,
    tasks: []const i32 = &.{},

    fn ownerInfo(pid: i32) Owner {
        var buf: [24]u8 = undefined;
        const name = std.fmt.bufPrintSentinel(&buf, "/proc/{d}", .{pid}, 0) catch unreachable;
        var meta: std.os.linux.Statx = undefined;
        const code = std.posix.errno(std.c.statx(std.posix.AT.FDCWD, name, 0, .{ .UID = true }, &meta));
        // XSH uses zero for missing metadata. This observation is never an
        // authorization check, and the owner may exit before the first pull.
        return .{ .pid = pid, .uid = if (code == .SUCCESS and meta.mask.UID) meta.uid else 0 };
    }

    // Pinned Linux XSH flattens read_dir errors for both owners and tasks.
    // Zig reports a directory read failure for the batch, so keep entries
    // already read and stop that iterator. Cancellation must still propagate.
    fn nextId(entries: *std.Io.Dir.Iterator, io: std.Io) error{Canceled}!?i32 {
        while (entries.next(io) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            else => null,
        }) |entry| {
            return std.fmt.parseInt(i32, entry.name, 10) catch continue;
        }
        return null;
    }

    /// The shared boot clock reports process-list failures. Opening /proc
    /// for enumeration can separately fail for process-threads.
    pub fn init(heap: std.mem.Allocator, io: std.Io, pid: ?i32) !union(enum) { entries: Threads, boot_errno: std.posix.E, boot_message: []const u8 } {
        var local = std.heap.ArenaAllocator.init(heap);
        defer local.deinit();
        const boot = switch (linuxBootTimeMs(try readProcFile(local.allocator(), std.posix.AT.FDCWD, "/proc/stat", 1 << 20))) {
            .ms => |ms| ms,
            .errno => |code| return .{ .boot_errno = code },
            .message => |msg| return .{ .boot_message = msg },
        };
        var owners: std.ArrayList(Owner) = .empty;
        defer owners.deinit(heap);
        if (pid) |id| {
            try owners.append(heap, ownerInfo(id));
        } else {
            var dir = try std.Io.Dir.cwd().openDir(io, "/proc", .{ .iterate = true });
            defer dir.close(io);
            var entries = dir.iterate();
            while (try nextId(&entries, io)) |id| try owners.append(heap, ownerInfo(id));
            std.mem.sort(Owner, owners.items, {}, struct {
                fn lessThan(_: void, a: Owner, b: Owner) bool {
                    return a.pid < b.pid;
                }
            }.lessThan);
        }
        return .{ .entries = .{ .owners = try owners.toOwnedSlice(heap), .boot_ms = boot, .ticks = linuxTickRate(), .local = .init(heap) } };
    }

    pub fn deinit(self: *Threads, heap: std.mem.Allocator) void {
        self.local.deinit();
        heap.free(self.owners);
        self.* = undefined;
    }

    pub fn hasMore(self: *const Threads) bool {
        return self.tasks.len != 0 or self.index < self.owners.len;
    }

    fn readStat(self: *const Threads, arena: std.mem.Allocator, path: []const u8) !?LinuxStat {
        const text = switch (try readProcFile(arena, std.posix.AT.FDCWD, path, 1 << 16)) {
            .text => |value| value,
            else => return null,
        };
        return switch (decodeLinuxStat(text, @intCast(std.heap.pageSize()), self.ticks)) {
            .stat => |stat| stat,
            else => null,
        };
    }

    /// Advance one owner or task so the caller can check cancellation even
    /// when many processes disappear before their turn. As in XSH, an
    /// unreadable stat or task directory skips that row. A null result means
    /// no row this step. Call hasMore before each step to detect exhaustion.
    /// Supply an arena for scratch and copy borrowed strings before reset.
    pub fn step(self: *Threads, scratch: std.mem.Allocator, io: std.Io) error{ OutOfMemory, Canceled }!?Thread {
        var buf: [64]u8 = undefined;
        if (self.tasks.len != 0) {
            const id = self.tasks[0];
            self.tasks = self.tasks[1..];
            const path = std.fmt.bufPrint(&buf, "/proc/{d}/task/{d}/stat", .{ self.owner.pid, id }) catch unreachable;
            const stat = try self.readStat(scratch, path) orelse return null;
            return .{ .owner = self.owner, .id = id, .status = stat.status, .name = stat.command };
        }
        const owner = self.owners[self.index];
        self.index += 1;
        _ = self.local.reset(.free_all);
        const arena = self.local.allocator();
        const path = std.fmt.bufPrint(&buf, "/proc/{d}/stat", .{owner.pid}) catch unreachable;
        const stat = try self.readStat(arena, path) orelse return null;
        const base = path[0 .. path.len - "/stat".len];
        self.owner = try linuxRowFromStat(arena, std.posix.AT.FDCWD, base, owner.pid, owner.uid, stat, self.boot_ms, self.ticks);
        const task_path = std.fmt.bufPrint(&buf, "/proc/{d}/task", .{owner.pid}) catch unreachable;
        var dir = std.Io.Dir.cwd().openDir(io, task_path, .{ .iterate = true }) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            else => return null,
        };
        defer dir.close(io);
        var ids: std.ArrayList(i32) = .empty;
        var entries = dir.iterate();
        while (try nextId(&entries, io)) |id| try ids.append(arena, id);
        std.mem.sort(i32, ids.items, {}, std.sort.asc(i32));
        self.tasks = ids.items;
        return null;
    }
};

/// Resident and virtual size in KiB, or -1 each where procfs shows no counts.
pub const MemoryUse = struct { rss_kb: i64 = -1, vsz_kb: i64 = -1 };

pub fn linuxMemoryUse(arena: std.mem.Allocator, pid: i32) error{ OutOfMemory, BadCount, ProcessMissing }!MemoryUse {
    var buffer: [32]u8 = undefined;
    const path = std.fmt.bufPrint(&buffer, "/proc/{d}/statm", .{pid}) catch unreachable;
    const text = switch (try readProcFile(arena, std.posix.AT.FDCWD, path, 4096)) {
        .text => |text| text,
        // A missing statm means a missing process only while procfs itself
        // is mounted and the process directory is gone too.
        .errno => |code| return if (code == .NOENT and procEntry("/proc/self") == .SUCCESS and switch (procEntry(path[0 .. path.len - "/statm".len])) {
            .NOENT, .SRCH => true,
            else => false,
        }) error.ProcessMissing else .{},
        .too_large => return .{},
    };
    return parseMemoryUse(text, @intCast(std.heap.pageSize() / 1024));
}

fn parseMemoryUse(text: []const u8, page_kb: i64) error{BadCount}!MemoryUse {
    var words = std.mem.tokenizeAny(u8, text, " \t\n");
    const size = words.next() orelse return .{};
    const resident = words.next() orelse return .{};
    return .{
        .vsz_kb = (std.fmt.parseInt(i64, size, 10) catch return error.BadCount) *| page_kb,
        .rss_kb = (std.fmt.parseInt(i64, resident, 10) catch return error.BadCount) *| page_kb,
    };
}

fn procEntry(path: []const u8) std.posix.E {
    var buffer: [32]u8 = undefined;
    const name = std.fmt.bufPrintSentinel(&buffer, "{s}", .{path}, 0) catch unreachable;
    var meta: std.os.linux.Statx = undefined;
    return std.posix.errno(std.c.statx(std.posix.AT.FDCWD, name, 0, .{ .TYPE = true }, &meta));
}

const Socket = struct {
    protocol: []const u8,
    local_address: []const u8,
    local_port: u16,
    remote_address: []const u8,
    remote_port: u16,
    state: []const u8,
    inode: ?u64,
};

/// One listening TCP or bound UDP socket and one descriptor that holds it.
pub const PortRow = struct { owner: Row, fd: i64, inode: i64, socket: Socket };

pub const PortRows = union(enum) {
    rows: []const PortRow,
    errno: std.posix.E,
    message: []const u8,
    boot_errno: std.posix.E,
    boot_message: []const u8,
};

const socket_states = [_][]const u8{ "ESTABLISHED", "SYN_SENT", "SYN_RECV", "FIN_WAIT1", "FIN_WAIT2", "TIME_WAIT", "CLOSE", "CLOSE_WAIT", "LAST_ACK", "LISTEN", "CLOSING" };

const SocketError = error{ OutOfMemory, MalformedEntry, MalformedAddress, InvalidPort, InvalidIpv4, InvalidIpv6, UnknownState };

fn socketMessage(err: SocketError) error{OutOfMemory}![]const u8 {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.MalformedEntry => "malformed socket table entry",
        error.MalformedAddress => "malformed socket address",
        error.InvalidPort => "invalid socket port",
        error.InvalidIpv4 => "invalid IPv4 socket address",
        error.InvalidIpv6 => "invalid IPv6 socket address",
        error.UnknownState => "unknown TCP socket state",
    };
}

fn parseSocketEndpoint(arena: std.mem.Allocator, text: []const u8, v6: bool) SocketError!struct { []const u8, u16 } {
    const colon = std.mem.indexOfScalar(u8, text, ':') orelse return error.MalformedAddress;
    const port = std.fmt.parseInt(u16, text[colon + 1 ..], 16) catch return error.InvalidPort;
    const digits = text[0..colon];
    // Each 32-bit word is printed as a host integer, so its bytes are swapped
    // on a little-endian host. XSH decodes it as little-endian everywhere.
    var bytes: [16]u8 = undefined;
    const width: usize = if (v6) 16 else 4;
    const invalid: SocketError = if (v6) error.InvalidIpv6 else error.InvalidIpv4;
    if (digits.len != width * 2) return invalid;
    for (0..width / 4) |word| {
        const raw = std.fmt.parseInt(u32, digits[word * 8 ..][0..8], 16) catch return invalid;
        std.mem.writeInt(u32, bytes[word * 4 ..][0..4], raw, .little);
    }
    const address = if (v6)
        try std.fmt.allocPrint(arena, "{f}", .{std.Io.net.Ip6Address.Unresolved{ .bytes = bytes, .interface_name = null }})
    else
        try std.fmt.allocPrint(arena, "{d}.{d}.{d}.{d}", .{ bytes[0], bytes[1], bytes[2], bytes[3] });
    return .{ address, port };
}

fn parseSocket(arena: std.mem.Allocator, protocol: []const u8, line: []const u8) SocketError!Socket {
    var words = std.mem.tokenizeAny(u8, line, " \t\r");
    var fields: [10][]const u8 = undefined;
    for (&fields) |*field| field.* = words.next() orelse return error.MalformedEntry;
    const v6 = std.mem.endsWith(u8, protocol, "6");
    const local_address, const local_port = try parseSocketEndpoint(arena, fields[1], v6);
    const remote_address, const remote_port = try parseSocketEndpoint(arena, fields[2], v6);
    const state = if (protocol[0] == 'u') "" else state: {
        if (fields[3].len != 2 or fields[3][0] != '0') return error.UnknownState;
        const code = std.fmt.charToDigit(fields[3][1], 16) catch return error.UnknownState;
        if (code == 0 or code > socket_states.len) return error.UnknownState;
        break :state socket_states[code - 1];
    };
    return .{
        .protocol = protocol,
        .local_address = local_address,
        .local_port = local_port,
        .remote_address = remote_address,
        .remote_port = remote_port,
        .state = state,
        .inode = std.fmt.parseInt(u64, fields[9], 10) catch null,
    };
}

/// The host's listening TCP and bound UDP sockets with the processes that
/// hold them, ordered by process, protocol and descriptor. Processes whose
/// descriptors the caller may not read are left out, as in XSH.
pub fn linuxPortRows(arena: std.mem.Allocator, io: std.Io, port: ?u16, pid: ?i32) error{ OutOfMemory, Canceled }!PortRows {
    var sockets: std.ArrayList(Socket) = .empty;
    for ([_][]const u8{ "tcp", "tcp6", "udp", "udp6" }) |protocol| {
        var buffer: [16]u8 = undefined;
        const path = std.fmt.bufPrint(&buffer, "/proc/net/{s}", .{protocol}) catch unreachable;
        const text = switch (try readProcFile(arena, std.posix.AT.FDCWD, path, 64 << 20)) {
            .text => |text| text,
            .errno => |code| if (code == .NOENT) continue else return .{ .errno = code },
            .too_large => return .{ .message = "socket table exceeds 64 MiB" },
        };
        var lines = std.mem.splitScalar(u8, text, '\n');
        _ = lines.next();
        while (lines.next()) |line| {
            if (std.mem.trim(u8, line, " \t\r").len == 0) continue;
            const socket = parseSocket(arena, protocol, line) catch |err| return .{ .message = try socketMessage(err) };
            const listener = protocol[0] == 'u' or std.mem.eql(u8, socket.state, "LISTEN");
            if (!listener or socket.local_port == 0) continue;
            if (port) |wanted| if (socket.local_port != wanted) continue;
            try sockets.append(arena, socket);
        }
    }
    var by_inode: std.AutoHashMapUnmanaged(u64, std.ArrayList(usize)) = .empty;
    for (sockets.items, 0..) |socket, index| {
        const inode = socket.inode orelse continue;
        const slot = try by_inode.getOrPutValue(arena, inode, .empty);
        try slot.value_ptr.append(arena, index);
    }
    if (by_inode.count() == 0) return .{ .rows = &.{} };

    var pids: std.ArrayList(i32) = .empty;
    if (pid) |id| {
        try pids.append(arena, id);
    } else {
        var dir = std.Io.Dir.cwd().openDir(io, "/proc", .{ .iterate = true }) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            error.FileNotFound => return .{ .errno = .NOENT },
            error.AccessDenied => return .{ .errno = .ACCES },
            else => return .{ .message = @errorName(err) },
        };
        defer dir.close(io);
        var entries = dir.iterate();
        while (try Threads.nextId(&entries, io)) |id| try pids.append(arena, id);
    }
    const Holder = struct { pid: i32, fd: i32, socket: usize };
    var holders: std.ArrayList(Holder) = .empty;
    for (pids.items) |id| {
        var buffer: [32]u8 = undefined;
        const path = std.fmt.bufPrint(&buffer, "/proc/{d}/fd", .{id}) catch unreachable;
        var dir = std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true }) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            else => continue,
        };
        defer dir.close(io);
        var entries = dir.iterate();
        while (try Threads.nextId(&entries, io)) |fd| {
            const inode = socketInode(dir.handle, fd) orelse continue;
            const held = by_inode.get(inode) orelse continue;
            for (held.items) |socket| try holders.append(arena, .{ .pid = id, .fd = fd, .socket = socket });
        }
    }
    std.mem.sort(Holder, holders.items, sockets.items, struct {
        fn lessThan(all: []const Socket, a: Holder, b: Holder) bool {
            if (a.pid != b.pid) return a.pid < b.pid;
            return switch (std.mem.order(u8, all[a.socket].protocol, all[b.socket].protocol)) {
                .lt => true,
                .gt => false,
                .eq => a.fd < b.fd,
            };
        }
    }.lessThan);

    const boot_ms = switch (linuxBootTimeMs(try readProcFile(arena, std.posix.AT.FDCWD, "/proc/stat", 1 << 20))) {
        .ms => |ms| ms,
        .errno => |code| return .{ .boot_errno = code },
        .message => |message| return .{ .boot_message = message },
    };
    const ticks = linuxTickRate();
    var rows: std.ArrayList(PortRow) = .empty;
    var owner: ?Row = null;
    for (holders.items, 0..) |holder, index| {
        if (index == 0 or holders.items[index - 1].pid != holder.pid) owner = try ownerRow(arena, holder.pid, boot_ms, ticks);
        const socket = sockets.items[holder.socket];
        try rows.append(arena, .{ .owner = owner orelse continue, .fd = holder.fd, .inode = std.math.cast(i64, socket.inode.?) orelse std.math.maxInt(i64), .socket = socket });
    }
    return .{ .rows = rows.items };
}

fn ownerRow(arena: std.mem.Allocator, pid: i32, boot_ms: i64, ticks: i64) error{OutOfMemory}!?Row {
    var buffer: [64]u8 = undefined;
    const path = std.fmt.bufPrint(&buffer, "/proc/{d}/stat", .{pid}) catch unreachable;
    const text = switch (try readProcFile(arena, std.posix.AT.FDCWD, path, 1 << 16)) {
        .text => |text| text,
        else => return null,
    };
    const stat = switch (decodeLinuxStat(text, @intCast(std.heap.pageSize()), ticks)) {
        .stat => |stat| stat,
        else => return null,
    };
    const row = try linuxRowFromStat(arena, std.posix.AT.FDCWD, path[0 .. path.len - "/stat".len], pid, Threads.ownerInfo(pid).uid, stat, boot_ms, ticks);
    return row;
}

fn socketInode(dir: std.posix.fd_t, fd: i32) ?u64 {
    var name_buffer: [16]u8 = undefined;
    const name = std.fmt.bufPrintSentinel(&name_buffer, "{d}", .{fd}, 0) catch unreachable;
    var target: [64]u8 = undefined;
    const len = std.c.readlinkat(dir, name, &target, target.len);
    if (len <= 0) return null;
    const text = target[0..@intCast(len)];
    if (!std.mem.startsWith(u8, text, "socket:[") or text[text.len - 1] != ']') return null;
    return std.fmt.parseInt(u64, text["socket:[".len .. text.len - 1], 10) catch null;
}

test "Linux socket table entries decode like XSH" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const expect = std.testing.expectEqualStrings;
    const tcp = try parseSocket(arena, "tcp", "   0: 0100007F:1F90 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 4242 1");
    try expect("127.0.0.1", tcp.local_address);
    try std.testing.expectEqual(@as(u16, 8080), tcp.local_port);
    try expect("0.0.0.0", tcp.remote_address);
    try expect("LISTEN", tcp.state);
    try std.testing.expectEqual(@as(?u64, 4242), tcp.inode);
    const tail = " 00000000:00000000 00:00000000 00000000 0 0 7";
    const udp = try parseSocket(arena, "udp6", "1: 0000000000000000FFFF00000100007F:0035 00000000000000000000000001000000:0001 07" ++ tail);
    try expect("::ffff:127.0.0.1", udp.local_address);
    try expect("::1", udp.remote_address);
    try expect("", udp.state);
    try std.testing.expectError(error.MalformedEntry, parseSocket(arena, "tcp", "0: 0100007F:1F90"));
    try std.testing.expectError(error.MalformedAddress, parseSocket(arena, "tcp", "0: 0100007F 0:0 0A" ++ tail));
    try std.testing.expectError(error.InvalidPort, parseSocket(arena, "tcp", "0: 0100007F:12345 0:0 0A" ++ tail));
    try std.testing.expectError(error.InvalidIpv4, parseSocket(arena, "tcp", "0: 0100007:0001 0:0 0A" ++ tail));
    try std.testing.expectError(error.InvalidIpv6, parseSocket(arena, "tcp6", "0: 0100007F:0001 0:0 0A" ++ tail));
    for ([_][]const u8{ "00", "0C", "1A" }) |code|
        try std.testing.expectError(error.UnknownState, parseSocket(arena, "tcp", try std.mem.concat(arena, u8, &.{ "0: 0100007F:0001 00000000:0000 ", code, tail })));
}

test "Linux memory counts scale by the page size and tolerate a short file" {
    try std.testing.expectEqual(MemoryUse{ .vsz_kb = 40, .rss_kb = 12 }, try parseMemoryUse("10 3 2 1 0 4 0\n", 4));
    try std.testing.expectEqual(MemoryUse{}, try parseMemoryUse("10\n", 4));
    try std.testing.expectEqual(MemoryUse{}, try parseMemoryUse("", 4));
    try std.testing.expectEqual(std.math.maxInt(i64), (try parseMemoryUse("9223372036854775807 1", 4)).vsz_kb);
    try std.testing.expectError(error.BadCount, parseMemoryUse("ten 3", 4));
}

test "Linux process.threads boot time preserves host and parse failures" {
    const expect = std.testing.expectEqualStrings;
    try std.testing.expectEqual(std.posix.E.ACCES, linuxBootTimeMs(.{ .errno = .ACCES }).errno);
    try expect("could not find /proc/stat btime", linuxBootTimeMs(.{ .text = "cpu 1 2\n" }).message);
    try expect("could not parse /proc/stat btime", linuxBootTimeMs(.{ .text = "btime bad\n" }).message);
    try expect("stream did not contain valid UTF-8", linuxBootTimeMs(.{ .text = "btime 1\n\xff" }).message);
    try std.testing.expectEqual(@as(i64, 42000), linuxBootTimeMs(.{ .text = "cpu 1 2\nbtime 42\n" }).ms);
}

test "Linux process.threads keeps observed owners on directory failure and propagates cancellation" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const fake = struct {
        fn partial(_: ?*anyopaque, reader: *std.Io.Dir.Reader, buffer: []std.Io.Dir.Entry) std.Io.Dir.Reader.Error!usize {
            if (reader.state != .reset) return error.AccessDenied;
            reader.state = .reading;
            buffer[0] = .{ .name = "2147483647", .kind = .directory, .inode = 1 };
            return 1;
        }

        fn canceled(_: ?*anyopaque, _: *std.Io.Dir.Reader, _: []std.Io.Dir.Entry) std.Io.Dir.Reader.Error!usize {
            return error.Canceled;
        }
    };
    var vtable = std.testing.io.vtable.*;
    const io: std.Io = .{ .userdata = std.testing.io.userdata, .vtable = &vtable };
    vtable.dirRead = fake.partial;
    var threads = (try Threads.init(std.testing.allocator, io, null)).entries;
    defer threads.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 1), threads.owners.len);
    try std.testing.expectEqual(std.math.maxInt(i32), threads.owners[0].pid);
    try std.testing.expectEqual(@as(u32, 0), threads.owners[0].uid);
    vtable.dirRead = fake.canceled;
    try std.testing.expectError(error.Canceled, Threads.init(std.testing.allocator, io, null));
}
