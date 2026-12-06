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
