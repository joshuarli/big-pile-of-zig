//! `unix.daemon_start` signal and readiness contract: named signals are
//! validated before any handler is installed, and the acknowledgement byte is
//! the worker's own pre-exec status rather than a guess from the parent.

const std = @import("std");

pub const Signal = struct { name: []const u8, number: u8 };

pub const signals = [_]Signal{
    .{ .name = "HUP", .number = @intFromEnum(std.posix.SIG.HUP) },
    .{ .name = "INT", .number = @intFromEnum(std.posix.SIG.INT) },
    .{ .name = "QUIT", .number = @intFromEnum(std.posix.SIG.QUIT) },
    .{ .name = "ILL", .number = @intFromEnum(std.posix.SIG.ILL) },
    .{ .name = "TRAP", .number = @intFromEnum(std.posix.SIG.TRAP) },
    .{ .name = "ABRT", .number = @intFromEnum(std.posix.SIG.ABRT) },
    .{ .name = "BUS", .number = @intFromEnum(std.posix.SIG.BUS) },
    .{ .name = "FPE", .number = @intFromEnum(std.posix.SIG.FPE) },
    .{ .name = "KILL", .number = @intFromEnum(std.posix.SIG.KILL) },
    .{ .name = "USR1", .number = @intFromEnum(std.posix.SIG.USR1) },
    .{ .name = "SEGV", .number = @intFromEnum(std.posix.SIG.SEGV) },
    .{ .name = "USR2", .number = @intFromEnum(std.posix.SIG.USR2) },
    .{ .name = "PIPE", .number = @intFromEnum(std.posix.SIG.PIPE) },
    .{ .name = "ALRM", .number = @intFromEnum(std.posix.SIG.ALRM) },
    .{ .name = "TERM", .number = @intFromEnum(std.posix.SIG.TERM) },
    .{ .name = "CHLD", .number = @intFromEnum(std.posix.SIG.CHLD) },
    .{ .name = "CONT", .number = @intFromEnum(std.posix.SIG.CONT) },
    .{ .name = "STOP", .number = @intFromEnum(std.posix.SIG.STOP) },
    .{ .name = "TSTP", .number = @intFromEnum(std.posix.SIG.TSTP) },
    .{ .name = "TTIN", .number = @intFromEnum(std.posix.SIG.TTIN) },
    .{ .name = "TTOU", .number = @intFromEnum(std.posix.SIG.TTOU) },
};

pub const Error = error{ UnknownSignal, UncatchableSignal, DuplicateSignal, OutOfMemory };

pub fn signalNumber(name: []const u8) ?u8 {
    const plain = if (std.mem.startsWith(u8, name, "SIG") or std.mem.startsWith(u8, name, "sig")) name[3..] else name;
    for (signals) |signal| {
        if (std.ascii.eqlIgnoreCase(signal.name, plain)) return signal.number;
    }
    return null;
}

pub fn signalName(name: []const u8) ?[]const u8 {
    const number = signalNumber(name) orelse return null;
    for (signals) |signal| if (signal.number == number) return signal.name;
    return null;
}

pub fn capturable(number: u8) bool {
    return number > 0 and number < 64 and number != @intFromEnum(std.posix.SIG.KILL) and
        number != @intFromEnum(std.posix.SIG.STOP) and number != @intFromEnum(std.posix.SIG.CHLD);
}

pub fn setup(alloc: std.mem.Allocator, names: []const []const u8) Error![]u8 {
    const numbers = try alloc.alloc(u8, names.len);
    errdefer alloc.free(numbers);
    for (names, 0..) |name, index| {
        const number = signalNumber(name) orelse return error.UnknownSignal;
        if (!capturable(number)) return error.UncatchableSignal;
        for (numbers[0..index]) |previous| {
            if (previous == number) return error.DuplicateSignal;
        }
        numbers[index] = number;
    }
    return numbers;
}

pub fn freeSetup(alloc: std.mem.Allocator, numbers: []u8) void {
    alloc.free(numbers);
}

pub const Status = union(enum) {
    exited: u8,
    signaled: u8,
    not_ready,
};

pub fn statusFromWait(status: u32) Status {
    if ((status & 0x7f) == 0) return .{ .exited = @truncate(status >> 8) };
    return .{ .signaled = @truncate(status & 0x7f) };
}

pub fn statusCode(status: Status) i32 {
    return switch (status) {
        .exited => |code| code,
        .signaled => |number| 128 + number,
        .not_ready => -1,
    };
}
