//! Process-control primitives as Rust XSH's src/modules/process/prims.rs
//! defines them: the signal table, process groups and niceness.
const std = @import("std");
const builtin = @import("builtin");
const host_process = @import("host_process.zig");

extern "c" fn getpriority(which: c_int, who: c_uint) c_int;
extern "c" fn setpriority(which: c_int, who: c_uint, value: c_int) c_int;
extern "c" fn nice(increment: c_int) c_int;
extern "c" fn getpgid(pid: std.posix.pid_t) std.posix.pid_t;
extern "c" fn setpgid(pid: std.posix.pid_t, pgid: std.posix.pid_t) c_int;
extern "c" fn getsid(pid: std.posix.pid_t) std.posix.pid_t;

pub const Signal = struct { name: []const u8, number: i64 };

const named = [_]struct { []const u8, std.posix.SIG }{
    .{ "HUP", .HUP },   .{ "INT", .INT },   .{ "QUIT", .QUIT },     .{ "ILL", .ILL },   .{ "TRAP", .TRAP },
    .{ "ABRT", .ABRT }, .{ "FPE", .FPE },   .{ "KILL", .KILL },     .{ "BUS", .BUS },   .{ "SEGV", .SEGV },
    .{ "SYS", .SYS },   .{ "PIPE", .PIPE }, .{ "ALRM", .ALRM },     .{ "TERM", .TERM }, .{ "URG", .URG },
    .{ "STOP", .STOP }, .{ "TSTP", .TSTP }, .{ "CONT", .CONT },     .{ "CHLD", .CHLD }, .{ "TTIN", .TTIN },
    .{ "TTOU", .TTOU }, .{ "IO", .IO },     .{ "XCPU", .XCPU },     .{ "XFSZ", .XFSZ }, .{ "VTALRM", .VTALRM },
    .{ "PROF", .PROF }, .{ "WINCH", .WINCH }, .{ "USR1", .USR1 }, .{ "USR2", .USR2 },
} ++ switch (builtin.os.tag) {
    .linux => [_]struct { []const u8, std.posix.SIG }{ .{ "STKFLT", .STKFLT }, .{ "PWR", .PWR } },
    else => [_]struct { []const u8, std.posix.SIG }{},
};

/// `EXIT` (0), the named signals, and `RTMIN`/`RTMAX` on Linux, by number.
pub fn signalTable(allocator: std.mem.Allocator) error{OutOfMemory}![]Signal {
    var table: std.ArrayList(Signal) = .empty;
    try table.append(allocator, .{ .name = "EXIT", .number = 0 });
    for (named) |entry| try table.append(allocator, .{ .name = entry[0], .number = @intFromEnum(entry[1]) });
    if (builtin.os.tag == .linux) {
        try table.append(allocator, .{ .name = "RTMIN", .number = std.c.sigrtmin() });
        try table.append(allocator, .{ .name = "RTMAX", .number = std.c.sigrtmax() });
    }
    std.mem.sort(Signal, table.items, {}, struct {
        fn lessThan(_: void, a: Signal, b: Signal) bool {
            return a.number < b.number;
        }
    }.lessThan);
    return table.items;
}

test "process signals can be used as named signal arguments" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    for (try signalTable(arena.allocator())) |signal| {
        const parsed = try host_process.parseSignal(signal.name);
        try std.testing.expectEqual(signal.number, @as(i64, parsed.number));
    }
}

pub const Which = enum(c_int) { process = 0, group = 1, user = 2 };

pub fn parseWhich(text: []const u8) ?Which {
    return std.meta.stringToEnum(Which, text);
}

pub const Outcome = union(enum) { value: i64, errno: std.posix.E };

fn errnoPtr() *c_int {
    return std.c._errno();
}

pub fn priority(which: Which, who: u32) Outcome {
    errnoPtr().* = 0;
    const value = getpriority(@intFromEnum(which), who);
    const code: std.posix.E = @enumFromInt(errnoPtr().*);
    if (code != .SUCCESS and value == -1) return .{ .errno = code };
    return .{ .value = value };
}

pub fn setPriority(which: Which, who: u32, value: i32) std.posix.E {
    return std.posix.errno(setpriority(@intFromEnum(which), who, value));
}

pub fn niceBy(increment: i32) Outcome {
    if (builtin.os.tag == .linux) {
        const adjusted = if (increment > -40 and increment < 40) switch (priority(.process, 0)) {
            .value => |current| current + increment,
            .errno => |code| return .{ .errno = code },
        } else increment;
        const value: c_int = @intCast(std.math.clamp(adjusted, -20, 19));
        const code = setPriority(.process, 0, value);
        return if (code == .SUCCESS) .{ .value = value } else .{ .errno = code };
    }
    errnoPtr().* = 0;
    const value = nice(increment);
    const code: std.posix.E = @enumFromInt(errnoPtr().*);
    if (code != .SUCCESS and value == -1) return .{ .errno = code };
    return .{ .value = value };
}

pub fn validSysctlKey(key: []const u8) bool {
    if (std.mem.indexOfAny(u8, key, "\x00/") != null) return false;
    var parts = std.mem.splitScalar(u8, key, '.');
    while (parts.next()) |part| if (part.len == 0) return false;
    return true;
}

pub fn readSysctl(scratch: std.mem.Allocator, key: []const u8) error{OutOfMemory}!union(enum) { text: []const u8, errno: std.posix.E, invalid_text } {
    const path = try std.mem.concatWithSentinel(scratch, u8, &.{ "/proc/sys/", key }, 0);
    std.mem.replaceScalar(u8, path, '.', '/');
    const fd = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    if (fd < 0) return .{ .errno = std.posix.errno(fd) };
    defer _ = std.c.close(fd);
    var output: std.ArrayList(u8) = .empty;
    var buffer: [4096]u8 = undefined;
    while (true) {
        const count = std.c.read(fd, &buffer, buffer.len);
        const code = std.posix.errno(count);
        if (code == .INTR) continue;
        if (code != .SUCCESS) return .{ .errno = code };
        if (count == 0) break;
        try output.appendSlice(scratch, buffer[0..@intCast(count)]);
    }
    if (!std.unicode.utf8ValidateSlice(output.items)) return .invalid_text;
    return .{ .text = std.mem.trimEnd(u8, output.items, &std.ascii.whitespace) };
}

pub fn groupId(pid: std.posix.pid_t) Outcome {
    const value = getpgid(pid);
    if (value < 0) return .{ .errno = std.posix.errno(@as(c_int, -1)) };
    return .{ .value = value };
}

pub fn setGroupId(pid: std.posix.pid_t, pgid: std.posix.pid_t) std.posix.E {
    return std.posix.errno(setpgid(pid, pgid));
}

pub fn sessionId(pid: std.posix.pid_t) Outcome {
    const value = getsid(pid);
    if (value < 0) return .{ .errno = std.posix.errno(value) };
    return .{ .value = value };
}

pub fn newSession() Outcome {
    const value = std.c.setsid();
    if (value < 0) return .{ .errno = std.posix.errno(value) };
    return .{ .value = value };
}

pub const Limit = struct { soft: ?u64, hard: ?u64 };

const Resource = std.c.rlimit_resource;

pub const resources = [_]struct { []const u8, Resource }{
    .{ "cpu", .CPU },         .{ "fsize", .FSIZE },     .{ "data", .DATA }, .{ "stack", .STACK },
    .{ "core", .CORE },       .{ "rss", .RSS },         .{ "nproc", .NPROC }, .{ "nofile", .NOFILE },
    .{ "memlock", .MEMLOCK }, .{ "as", Resource.AS },
} ++ switch (builtin.os.tag) {
    .linux => [_]struct { []const u8, Resource }{
        .{ "locks", .LOCKS }, .{ "sigpending", .SIGPENDING }, .{ "msgqueue", .MSGQUEUE },
        .{ "nice", .NICE },   .{ "rtprio", .RTPRIO },         .{ "rttime", .RTTIME },
    },
    else => [_]struct { []const u8, Resource }{},
};

pub fn resourceNamed(name: []const u8) ?Resource {
    for (resources) |entry| if (std.mem.eql(u8, entry[0], name)) return entry[1];
    return null;
}

pub const LimitOutcome = union(enum) { limit: Limit, errno: std.posix.E };

fn kept(value: u64) ?u64 {
    return if (value == std.c.RLIM.INFINITY) null else value;
}

/// Reads the limit of `resource` for `pid` (0 is this process) and, when
/// `new` is given, replaces it, returning the limit as it was before. Hosts
/// without prlimit(2) reach only the calling process.
pub fn prlimit(pid: std.posix.pid_t, resource: Resource, new: ?Limit) LimitOutcome {
    const replacement: ?std.c.rlimit = if (new) |limit| .{ .cur = limit.soft orelse std.c.RLIM.INFINITY, .max = limit.hard orelse std.c.RLIM.INFINITY } else null;
    var old: std.c.rlimit = undefined;
    if (builtin.os.tag == .linux) {
        const status = std.os.linux.prlimit(pid, resource, if (replacement) |*value| value else null, &old);
        const code = std.os.linux.errno(status);
        if (code != .SUCCESS) return .{ .errno = code };
        return .{ .limit = .{ .soft = kept(old.cur), .hard = kept(old.max) } };
    }
    if (pid != 0) return .{ .errno = .NOSYS };
    if (std.c.getrlimit(resource, &old) != 0) return .{ .errno = std.posix.errno(@as(c_int, -1)) };
    if (replacement) |*value| {
        if (std.c.setrlimit(resource, value) != 0) return .{ .errno = std.posix.errno(@as(c_int, -1)) };
    }
    return .{ .limit = .{ .soft = kept(old.cur), .hard = kept(old.max) } };
}

pub const SchedAttr = extern struct {
    size: u32 = @sizeOf(SchedAttr),
    policy: u32 = 0,
    flags: u64 = 0,
    nice: i32 = 0,
    priority: u32 = 0,
    runtime: u64 = 0,
    deadline: u64 = 0,
    period: u64 = 0,
    util_min: u32 = 0,
    util_max: u32 = 0,
};

pub const flag_reset_on_fork: u64 = 0x01;
pub const policy_reset_on_fork: i32 = 0x4000_0000;
pub const policy_deadline: i32 = 6;

pub const policies = [_]struct { []const u8, i32 }{
    .{ "other", 0 }, .{ "fifo", 1 }, .{ "rr", 2 }, .{ "batch", 3 }, .{ "idle", 5 }, .{ "deadline", 6 }, .{ "ext", 7 },
};

pub fn policyNumber(name: []const u8) ?i32 {
    for (policies) |entry| if (std.mem.eql(u8, entry[0], name)) return entry[1];
    return null;
}

pub fn policyName(number: i32) []const u8 {
    for (policies) |entry| if (entry[1] == number) return entry[0];
    return "unknown";
}

pub const ioprio_classes = [_][]const u8{ "none", "realtime", "best-effort", "idle" };
pub const ioprio_class_shift = 13;
pub const ioprio_level_limit: i64 = 1 << ioprio_class_shift;
pub const affinity_cpu_limit: i64 = 1 << 20;

pub const Status = union(enum) { value: usize, errno: std.posix.E };

/// Hosts without these Linux interfaces report ENOSYS from each call.
fn syscall(comptime number: if (builtin.os.tag == .linux) std.os.linux.SYS else void, arguments: anytype) Status {
    if (builtin.os.tag != .linux) return .{ .errno = .NOSYS };
    const linux = std.os.linux;
    var words: [arguments.len]usize = undefined;
    inline for (arguments, 0..) |argument, index| words[index] = switch (@typeInfo(@TypeOf(argument))) {
        .pointer => @intFromPtr(argument),
        .int => |int| if (int.signedness == .signed) @bitCast(@as(isize, argument)) else argument,
        .comptime_int => argument,
        else => @compileError("syscall argument"),
    };
    const status = switch (words.len) {
        1 => linux.syscall1(number, words[0]),
        2 => linux.syscall2(number, words[0], words[1]),
        3 => linux.syscall3(number, words[0], words[1], words[2]),
        4 => linux.syscall4(number, words[0], words[1], words[2], words[3]),
        else => @compileError("syscall arity"),
    };
    const code = linux.errno(status);
    if (code != .SUCCESS) return .{ .errno = code };
    return .{ .value = status };
}

fn sys(comptime name: []const u8) if (builtin.os.tag == .linux) std.os.linux.SYS else void {
    if (builtin.os.tag != .linux) return {};
    return @field(std.os.linux.SYS, name);
}

pub const Affinity = union(enum) { cpus: []i64, errno: std.posix.E };

/// The sorted CPU numbers `pid` may run on. The kernel rejects a buffer
/// smaller than its CPU mask, so the buffer doubles until it fits.
pub fn affinity(allocator: std.mem.Allocator, pid: i32) error{OutOfMemory}!Affinity {
    var words: usize = 16;
    while (true) {
        const mask = try allocator.alloc(c_ulong, words);
        @memset(mask, 0);
        switch (syscall(sys("sched_getaffinity"), .{ pid, words * @sizeOf(c_ulong), mask.ptr })) {
            .value => {
                var cpus: std.ArrayList(i64) = .empty;
                for (mask, 0..) |word, index| {
                    for (0..@bitSizeOf(c_ulong)) |bit| {
                        if (word >> @intCast(bit) & 1 == 1) try cpus.append(allocator, @intCast(index * @bitSizeOf(c_ulong) + bit));
                    }
                }
                return .{ .cpus = cpus.items };
            },
            .errno => |code| {
                if (code == .INVAL and words < 1 << 14) {
                    words *= 2;
                    continue;
                }
                return .{ .errno = code };
            },
        }
    }
}

pub fn setAffinity(pid: i32, mask: []const c_ulong) Status {
    return syscall(sys("sched_setaffinity"), .{ pid, mask.len * @sizeOf(c_ulong), mask.ptr });
}

pub fn getAttr(pid: i32, attr: *SchedAttr) Status {
    return syscall(sys("sched_getattr"), .{ pid, attr, @as(usize, @sizeOf(SchedAttr)), 0 });
}

pub fn setAttr(pid: i32, attr: *const SchedAttr) Status {
    return syscall(sys("sched_setattr"), .{ pid, attr, 0 });
}

/// The raw call, because musl's `sched_setscheduler` is a stub that always
/// fails. The kernel's struct sched_param is the priority alone.
pub fn setScheduler(pid: i32, policy: i32, priority_value: *const i32) Status {
    return syscall(sys("sched_setscheduler"), .{ pid, policy, priority_value });
}

pub const Range = union(enum) { range: struct { min: i64, max: i64 }, errno: std.posix.E };

pub fn priorityRange(policy: i32) Range {
    const min = switch (syscall(sys("sched_get_priority_min"), .{policy})) {
        .value => |value| value,
        .errno => |code| return .{ .errno = code },
    };
    const max = switch (syscall(sys("sched_get_priority_max"), .{policy})) {
        .value => |value| value,
        .errno => |code| return .{ .errno = code },
    };
    return .{ .range = .{ .min = @intCast(min), .max = @intCast(max) } };
}

pub fn ioprioGet(which: i32, who: i32) Status {
    return syscall(sys("ioprio_get"), .{ which, who });
}

pub fn ioprioSet(which: i32, who: i32, value: i32) Status {
    return syscall(sys("ioprio_set"), .{ which, who, value });
}
