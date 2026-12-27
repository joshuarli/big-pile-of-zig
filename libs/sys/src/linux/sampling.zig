//! The `/proc` counter snapshot XSH's `linux.sample(proc_root:)` reads. The
//! parser is byte oriented and works from a caller-supplied root, so a fixture
//! can be replayed on any host; only the live defaults are Linux-specific.

const std = @import("std");

pub const Error = error{
    MalformedCounter,
    MissingCounter,
    DuplicateCounter,
    MalformedProcessStat,
    MalformedDiskStats,
    MalformedUptime,
    MalformedMeminfo,
    TableTooLarge,
    UnexpectedIo,
    OutOfMemory,
};

pub const Cpu = struct {
    user: i64,
    nice: i64,
    system: i64,
    idle: i64,
    iowait: i64,
    irq: i64,
    softirq: i64,
    steal: i64,
};

pub const Memory = struct {
    total: i64,
    free: i64,
    available: i64,
    buffers: i64,
    cached: i64,
    shared: i64,
    sreclaimable: i64,
    swap_total: i64,
    swap_free: i64,
};

pub const Process = struct {
    pid: i64,
    parent_pid: i64,
    command: []const u8,
    argv: []const u8,
    user_ticks: i64,
    system_ticks: i64,
    start_ticks: i64,
    start_time_ms: i64,
    pgrp: i64,
    session: i64,
    tty_number: i64,
    tty: []const u8,
    nice: i64,
    thread_count: i64,
    processor: i64,
    rss_bytes: i64,
    vsize_bytes: i64,
    uid: i64,
    user: []const u8,
};

pub const Disk = struct {
    name: []const u8,
    major: i64,
    minor: i64,
    reads_completed: i64,
    reads_merged: i64,
    sectors_read: i64,
    read_ms: i64,
    writes_completed: i64,
    writes_merged: i64,
    sectors_written: i64,
    write_ms: i64,
    in_flight: i64,
    io_ms: i64,
    weighted_io_ms: i64,
};

pub const Sample = struct {
    uptime_ms: i64,
    sampled_at_ms: i64,
    ticks_per_second: i64,
    page_size: i64,
    cpu: Cpu,
    memory: Memory,
    processes: []Process,
    disks: []Disk,
    context_switches: i64,
    processes_created: i64,
    running: i64,
    blocked: i64,
    interrupts: i64,
    page_in_kib: i64,
    page_out_kib: i64,
    swap_in_pages: i64,
    swap_out_pages: i64,
    boot_time_ms: i64,
};

const max_table_bytes = 64 * 1024 * 1024;

pub fn counter(text: []const u8) Error!i64 {
    if (text.len == 0) return error.MalformedCounter;
    for (text) |byte| if (byte < '0' or byte > '9') return error.MalformedCounter;
    return std.fmt.parseInt(i64, text, 10) catch error.MalformedCounter;
}

pub fn uptimeMillis(text: []const u8) Error!i64 {
    var words = std.mem.tokenizeAny(u8, text, " \t\r\n");
    const first = words.next() orelse return error.MalformedUptime;
    const dot = std.mem.findScalar(u8, first, '.');
    const seconds_text = if (dot) |index| first[0..index] else first;
    const fraction = if (dot) |index| first[index + 1 ..] else "";
    for (fraction) |byte| if (byte < '0' or byte > '9') return error.MalformedUptime;
    var milliseconds: i64 = 0;
    for (fraction[0..@min(fraction.len, 3)], 0..) |byte, index| {
        milliseconds += @as(i64, byte - '0') * @as(i64, switch (index) {
            0 => 100,
            1 => 10,
            else => 1,
        });
    }
    const seconds = try counter(seconds_text);
    return std.math.add(i64, std.math.mul(i64, seconds, 1000) catch return error.MalformedUptime, milliseconds) catch error.MalformedUptime;
}

pub fn ttyName(number: i64) []const u8 {
    // The caller stores the formatted name in a fixed buffer; this helper
    // returns only the stable names, and `formatTty` covers all numbers.
    return switch (number) {
        0 => "?",
        else => "",
    };
}

pub fn formatTty(buf: []u8, number: i64) ![]const u8 {
    if (number == 0) return "?";
    const device: u32 = @truncate(@as(u64, @bitCast(number)));
    const major = (device >> 8) & 0xfff;
    const minor = (device & 0xff) | ((device >> 12) & 0xfff00);
    if (major == 4 and minor < 64) return std.mem.print(buf, "tty{d}", .{minor});
    if (major == 4) return std.mem.print(buf, "ttyS{d}", .{minor - 64});
    if (major >= 136 and major <= 143) return std.mem.print(buf, "pts/{d}", .{(major - 136) * 256 + minor});
    if (major == 5 and minor == 0) return "tty";
    if (major == 5 and minor == 1) return "console";
    if (major == 5 and minor == 2) return "ptmx";
    return std.mem.print(buf, "{d}:{d}", .{ major, minor });
}

/// `/proc/<pid>/stat`: the command is parenthesized and may contain spaces and
/// parentheses, so the split starts after the last `) `.
pub fn parseProcessStat(alloc: std.mem.Allocator, text: []const u8, pid: i64, page_size: i64, ticks: i64, boot_time_ms: i64) Error!Process {
    const open = std.mem.findScalar(u8, text, '(') orelse return error.MalformedProcessStat;
    const close = std.mem.findLast(u8, text, ") ") orelse return error.MalformedProcessStat;
    if (close < open) return error.MalformedProcessStat;
    const command = text[open + 1 .. close];
    var fields = std.mem.tokenizeAny(u8, text[close + 2 ..], " \t\r\n");
    const status = fields.next() orelse return error.MalformedProcessStat;
    if (std.mem.eql(u8, status, "X")) return error.MalformedProcessStat;
    var values: [52]i64 = undefined;
    var count: usize = 0;
    while (fields.next()) |field| {
        if (count == values.len) break;
        values[count] = std.fmt.parseInt(i64, field, 10) catch return error.MalformedProcessStat;
        count += 1;
    }
    // Fields after the command are numbered from 3 in proc(5); the array
    // index is field number minus three.
    const at = struct {
        fn get(v: [52]i64, n: usize, field: usize) Error!i64 {
            if (field < 1 or field - 1 >= n) return error.MalformedProcessStat;
            return v[field - 1];
        }
    }.get;
    const parent_pid = try at(values, count, 1);
    const pgrp = try at(values, count, 2);
    const session = try at(values, count, 3);
    const tty_number = try at(values, count, 4);
    const nice = try at(values, count, 16);
    const thread_count = try at(values, count, 17);
    const start_ticks = try at(values, count, 19);
    const vsize_bytes = try at(values, count, 20);
    const rss_pages = try at(values, count, 21);
    const processor = try at(values, count, 36);
    const user_ticks = try at(values, count, 11);
    const system_ticks = try at(values, count, 12);
    var tty_buf: [32]u8 = undefined;
    const tty = formatTty(&tty_buf, tty_number) catch return error.MalformedProcessStat;
    const tick_millis = std.math.mul(i64, start_ticks, 1000) catch return error.MalformedProcessStat;
    const start_time_ms = std.math.add(i64, boot_time_ms, @divTrunc(tick_millis, ticks)) catch return error.MalformedProcessStat;
    return .{
        .pid = pid,
        .parent_pid = parent_pid,
        .command = try alloc.dupe(u8, command),
        .argv = try alloc.dupe(u8, ""),
        .user_ticks = user_ticks,
        .system_ticks = system_ticks,
        .start_ticks = start_ticks,
        .start_time_ms = start_time_ms,
        .pgrp = pgrp,
        .session = session,
        .tty_number = tty_number,
        .tty = try alloc.dupe(u8, tty),
        .nice = nice,
        .thread_count = thread_count,
        .processor = processor,
        .rss_bytes = std.math.mul(i64, rss_pages, page_size) catch return error.MalformedProcessStat,
        .vsize_bytes = vsize_bytes,
        .uid = 0,
        .user = "",
    };
}

fn parseCmdline(alloc: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    var parts = std.mem.splitScalar(u8, bytes, 0);
    var first = true;
    while (parts.next()) |part| {
        if (part.len == 0) continue;
        if (!first) try out.append(alloc, ' ');
        try out.appendSlice(alloc, part);
        first = false;
    }
    return out.toOwnedSlice(alloc);
}

fn readBounded(alloc: std.mem.Allocator, io: std.Io, path: []const u8) Error![]u8 {
    return std.Io.Dir.cwd().readFileAllocOptions(io, path, alloc, .limited(max_table_bytes), .@"1", 0) catch error.UnexpectedIo;
}

fn rows(text: []const u8, alloc: std.mem.Allocator) Error!std.StringHashMap([]const u8) {
    var map = std.StringHashMap([]const u8).init(alloc);
    errdefer map.deinit();
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (trimmed.len == 0) continue;
        var words = std.mem.tokenizeAny(u8, trimmed, " \t");
        const raw_name = words.next() orelse continue;
        const name = std.mem.trimEnd(u8, raw_name, ":");
        const value = std.mem.trim(u8, trimmed[raw_name.len..], " \t");
        if (map.contains(name)) return error.DuplicateCounter;
        try map.put(name, value);
    }
    return map;
}

fn required(map: std.StringHashMap([]const u8), name: []const u8) Error!i64 {
    const value = map.get(name) orelse return error.MissingCounter;
    var words = std.mem.tokenizeAny(u8, value, " \t");
    return counter(words.next() orelse return error.MissingCounter);
}

pub const Options = struct {
    ticks_per_second: i64 = 100,
    page_size: i64 = 4096,
    sampled_at_ms: i64 = 0,
};

/// Read a fixture/live proc root and decode the counters XSH exposes.
pub fn sample(alloc: std.mem.Allocator, io: std.Io, root: []const u8, options: Options) Error!Sample {
    const stat_text = try readBounded(alloc, io, try std.Io.Dir.path.join(alloc, &.{ root, "stat" }));
    const uptime_text = try readBounded(alloc, io, try std.Io.Dir.path.join(alloc, &.{ root, "uptime" }));
    const vm_text = try readBounded(alloc, io, try std.Io.Dir.path.join(alloc, &.{ root, "vmstat" }));
    const mem_text = try readBounded(alloc, io, try std.Io.Dir.path.join(alloc, &.{ root, "meminfo" }));
    const disk_text = try readBounded(alloc, io, try std.Io.Dir.path.join(alloc, &.{ root, "diskstats" }));
    var stat = try rows(stat_text, alloc);
    defer stat.deinit();
    var vm = try rows(vm_text, alloc);
    defer vm.deinit();
    var mem = try rows(mem_text, alloc);
    defer mem.deinit();

    const boot_time_ms = std.math.mul(i64, try required(stat, "btime"), 1000) catch return error.MalformedCounter;
    var cpu_fields = std.mem.tokenizeAny(u8, stat.get("cpu") orelse return error.MissingCounter, " \t");
    var cpu_values: [8]i64 = undefined;
    for (&cpu_values) |*value| {
        const word = cpu_fields.next() orelse return error.MissingCounter;
        value.* = try counter(word);
    }
    var processes: std.ArrayList(Process) = .empty;
    errdefer processes.deinit(alloc);
    var dir = std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch return error.UnexpectedIo;
    defer dir.close(io);
    var iterator = dir.iterate();
    while (iterator.next(io) catch return error.UnexpectedIo) |entry| {
        if (entry.kind != .directory) continue;
        const pid = std.fmt.parseInt(i64, entry.name, 10) catch continue;
        const proc_path = try std.Io.Dir.path.join(alloc, &.{ root, entry.name, "stat" });
        const proc_text = readBounded(alloc, io, proc_path) catch continue;
        var process = try parseProcessStat(alloc, proc_text, pid, options.page_size, options.ticks_per_second, boot_time_ms);
        const cmd_path = try std.Io.Dir.path.join(alloc, &.{ root, entry.name, "cmdline" });
        if (readBounded(alloc, io, cmd_path)) |cmdline| {
            const argv = try parseCmdline(alloc, cmdline);
            alloc.free(process.argv);
            process.argv = argv;
        } else |_| {}
        try processes.append(alloc, process);
    }
    std.mem.sort(Process, processes.items, {}, struct {
        fn less(_: void, a: Process, b: Process) bool {
            return a.pid < b.pid;
        }
    }.less);

    var disks: std.ArrayList(Disk) = .empty;
    errdefer disks.deinit(alloc);
    var disk_lines = std.mem.splitScalar(u8, disk_text, '\n');
    while (disk_lines.next()) |line| {
        if (std.mem.trim(u8, line, " \t\r").len == 0) continue;
        var words = std.mem.tokenizeAny(u8, line, " \t\r");
        var numbers: [11]i64 = undefined;
        const major = try counter(words.next() orelse return error.MalformedDiskStats);
        const minor = try counter(words.next() orelse return error.MalformedDiskStats);
        const name = words.next() orelse return error.MalformedDiskStats;
        for (&numbers) |*value| value.* = try counter(words.next() orelse return error.MalformedDiskStats);
        try disks.append(alloc, .{
            .name = try alloc.dupe(u8, name),
            .major = major,
            .minor = minor,
            .reads_completed = numbers[0],
            .reads_merged = numbers[1],
            .sectors_read = numbers[2],
            .read_ms = numbers[3],
            .writes_completed = numbers[4],
            .writes_merged = numbers[5],
            .sectors_written = numbers[6],
            .write_ms = numbers[7],
            .in_flight = numbers[8],
            .io_ms = numbers[9],
            .weighted_io_ms = numbers[10],
        });
    }
    std.mem.sort(Disk, disks.items, {}, struct {
        fn less(_: void, a: Disk, b: Disk) bool {
            if (a.major != b.major) return a.major < b.major;
            return a.minor < b.minor;
        }
    }.less);

    return .{
        .uptime_ms = try uptimeMillis(uptime_text),
        .sampled_at_ms = options.sampled_at_ms,
        .ticks_per_second = options.ticks_per_second,
        .page_size = options.page_size,
        .cpu = .{
            .user = cpu_values[0], .nice = cpu_values[1], .system = cpu_values[2],
            .idle = cpu_values[3], .iowait = cpu_values[4], .irq = cpu_values[5],
            .softirq = cpu_values[6], .steal = cpu_values[7],
        },
        .memory = .{
            .total = kB(try required(mem, "MemTotal")),
            .free = kB(try required(mem, "MemFree")),
            .available = kB(try required(mem, "MemAvailable")),
            .buffers = kB(try required(mem, "Buffers")),
            .cached = kB(try required(mem, "Cached")),
            .shared = kB(try required(mem, "Shmem")),
            .sreclaimable = kB(try required(mem, "SReclaimable")),
            .swap_total = kB(try required(mem, "SwapTotal")),
            .swap_free = kB(try required(mem, "SwapFree")),
        },
        .processes = try processes.toOwnedSlice(alloc),
        .disks = try disks.toOwnedSlice(alloc),
        .context_switches = try required(stat, "ctxt"),
        .processes_created = try required(stat, "processes"),
        .running = try required(stat, "procs_running"),
        .blocked = try required(stat, "procs_blocked"),
        .interrupts = try required(stat, "intr"),
        .page_in_kib = try required(vm, "pgpgin"),
        .page_out_kib = try required(vm, "pgpgout"),
        .swap_in_pages = try required(vm, "pswpin"),
        .swap_out_pages = try required(vm, "pswpout"),
        .boot_time_ms = boot_time_ms,
    };
}

fn kB(value: i64) i64 {
    return std.math.mul(i64, value, 1024) catch std.math.maxInt(i64);
}

/// The fixed set of lines a contract probe prints; keeping formatting here
/// makes the XSH observation and the Zig replay directly comparable.
pub fn formatProbe(snapshot: Sample, writer: anytype) !void {
    try writer.print("uptime_ms={d}\n", .{snapshot.uptime_ms});
    try writer.print("cpu={d},{d},{d},{d},{d},{d},{d},{d}\n", .{
        snapshot.cpu.user, snapshot.cpu.nice, snapshot.cpu.system, snapshot.cpu.idle,
        snapshot.cpu.iowait, snapshot.cpu.irq, snapshot.cpu.softirq, snapshot.cpu.steal,
    });
    try writer.print("memory={d},{d},{d},{d},{d},{d},{d},{d},{d}\n", .{
        snapshot.memory.total, snapshot.memory.free, snapshot.memory.available, snapshot.memory.buffers,
        snapshot.memory.cached, snapshot.memory.shared, snapshot.memory.sreclaimable,
        snapshot.memory.swap_total, snapshot.memory.swap_free,
    });
    try writer.print("counters={d},{d},{d},{d},{d},{d},{d},{d},{d}\n", .{
        snapshot.context_switches, snapshot.processes_created, snapshot.running, snapshot.blocked,
        snapshot.interrupts, snapshot.page_in_kib, snapshot.page_out_kib, snapshot.swap_in_pages,
        snapshot.swap_out_pages,
    });
    for (snapshot.processes) |process| {
        try writer.print("process={d},{d},{s},{s},{d},{d},{d},{d},{d},{d},{s},{d},{d},{d},{d},{d}\n", .{
            process.pid, process.parent_pid, process.command, process.argv,
            process.user_ticks, process.system_ticks, process.start_ticks, process.start_time_ms,
            process.pgrp, process.session, process.tty, process.nice, process.thread_count,
            process.processor, process.rss_bytes, process.vsize_bytes,
        });
    }
    for (snapshot.disks) |disk| {
        try writer.print("disk={s},{d},{d},{d},{d},{d},{d},{d},{d},{d},{d},{d},{d},{d}\n", .{
            disk.name, disk.major, disk.minor, disk.reads_completed, disk.reads_merged,
            disk.sectors_read, disk.read_ms, disk.writes_completed, disk.writes_merged,
            disk.sectors_written, disk.write_ms, disk.in_flight, disk.io_ms, disk.weighted_io_ms,
        });
    }
}
