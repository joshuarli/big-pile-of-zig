//! Signal names and the host process table, as XSH's `process` module
//! reports them.

const std = @import("std");
const builtin = @import("builtin");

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
    return null;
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
    var upper: [16]u8 = undefined;
    if (text.len > upper.len) return error.Unknown;
    const name = std.ascii.upperString(&upper, text);
    const bare = if (std.mem.startsWith(u8, name, "SIG")) name[3..] else name;
    return named(bare) orelse error.Unknown;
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
};

/// Every process the host reports, including zombies, which have no
/// arguments. Strings are allocated in `arena`.
pub fn list(arena: std.mem.Allocator, io: std.Io) error{ OutOfMemory, Unexpected }![]Row {
    return switch (builtin.os.tag) {
        .macos => darwinList(arena),
        .linux => linuxList(arena, io),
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
        var row: Row = .{ .pid = pid, .parent_pid = info.ppid, .uid = info.uid, .command = command, .argv0 = "", .argv = "" };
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

fn linuxList(arena: std.mem.Allocator, io: std.Io) error{ OutOfMemory, Unexpected }![]Row {
    var dir = std.Io.Dir.cwd().openDir(io, "/proc", .{ .iterate = true }) catch return error.Unexpected;
    defer dir.close(io);
    var rows: std.ArrayList(Row) = .empty;
    var entries = dir.iterate();
    while (entries.next(io) catch return error.Unexpected) |entry| {
        const pid = std.fmt.parseInt(i64, entry.name, 10) catch continue;
        var buffer: [64]u8 = undefined;
        const status_path = std.fmt.bufPrint(&buffer, "{s}/status", .{entry.name}) catch continue;
        const status = dir.readFileAlloc(io, status_path, arena, .limited(1 << 20)) catch continue;
        var row: Row = .{ .pid = pid, .parent_pid = 0, .uid = 0, .command = "", .argv0 = "", .argv = "" };
        var lines = std.mem.splitScalar(u8, status, '\n');
        while (lines.next()) |line| {
            if (std.mem.startsWith(u8, line, "Name:")) row.command = std.mem.trim(u8, line[5..], " \t");
            if (std.mem.startsWith(u8, line, "PPid:")) row.parent_pid = std.fmt.parseInt(i64, std.mem.trim(u8, line[5..], " \t"), 10) catch 0;
            if (std.mem.startsWith(u8, line, "Uid:")) {
                var fields = std.mem.tokenizeAny(u8, line[4..], " \t");
                row.uid = std.fmt.parseInt(i64, fields.next() orelse "0", 10) catch 0;
            }
        }
        const cmdline_path = std.fmt.bufPrint(&buffer, "{s}/cmdline", .{entry.name}) catch continue;
        const cmdline = dir.readFileAlloc(io, cmdline_path, arena, .limited(1 << 20)) catch "";
        var joined: std.ArrayList(u8) = .empty;
        if (cmdline.len != 0) {
            var words = std.mem.splitScalar(u8, std.mem.trimEnd(u8, cmdline, "\x00"), 0);
            var first = true;
            while (words.next()) |word| {
                if (first) row.argv0 = word;
                first = false;
                try joined.append(arena, ' ');
                try joined.appendSlice(arena, word);
            }
        }
        row.argv = joined.items;
        try rows.append(arena, row);
    }
    return rows.items;
}
