//! Process-control primitives as Rust XSH's src/modules/process/prims.rs
//! defines them: the signal table, process groups and niceness.
const std = @import("std");
const builtin = @import("builtin");

extern "c" fn getpriority(which: c_int, who: c_uint) c_int;
extern "c" fn nice(increment: c_int) c_int;
extern "c" fn getpgid(pid: std.posix.pid_t) std.posix.pid_t;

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

pub fn niceBy(increment: i32) Outcome {
    errnoPtr().* = 0;
    const value = nice(increment);
    const code: std.posix.E = @enumFromInt(errnoPtr().*);
    if (code != .SUCCESS and value == -1) return .{ .errno = code };
    return .{ .value = value };
}

pub fn groupId(pid: std.posix.pid_t) Outcome {
    const value = getpgid(pid);
    if (value < 0) return .{ .errno = std.posix.errno(@as(c_int, -1)) };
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
