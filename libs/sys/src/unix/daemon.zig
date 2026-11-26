//! `unix.daemon_start` signal and readiness contract: named signals are
//! validated before any handler is installed, and the acknowledgement byte is
//! the worker's own pre-exec status rather than a guess from the parent.

const std = @import("std");

pub const Signal = struct { name: []const u8, number: u8 };

pub const signals = [_]Signal{
    .{ .name = "HUP", .number = 1 },
    .{ .name = "INT", .number = 2 },
    .{ .name = "QUIT", .number = 3 },
    .{ .name = "ILL", .number = 4 },
    .{ .name = "TRAP", .number = 5 },
    .{ .name = "ABRT", .number = 6 },
    .{ .name = "BUS", .number = 7 },
    .{ .name = "FPE", .number = 8 },
    .{ .name = "KILL", .number = 9 },
    .{ .name = "USR1", .number = 10 },
    .{ .name = "SEGV", .number = 11 },
    .{ .name = "USR2", .number = 12 },
    .{ .name = "PIPE", .number = 13 },
    .{ .name = "ALRM", .number = 14 },
    .{ .name = "TERM", .number = 15 },
    .{ .name = "CHLD", .number = 17 },
    .{ .name = "CONT", .number = 18 },
    .{ .name = "STOP", .number = 19 },
    .{ .name = "TSTP", .number = 20 },
    .{ .name = "TTIN", .number = 21 },
    .{ .name = "TTOU", .number = 22 },
};

pub const Error = error{ UnknownSignal, UncatchableSignal, DuplicateSignal, InvalidHandle };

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

pub fn setup(names: []const []const u8) Error![]u8 {
    const numbers = std.heap.page_allocator.alloc(u8, names.len) catch return error.InvalidHandle;
    errdefer std.heap.page_allocator.free(numbers);
    for (names, 0..) |name, index| {
        const number = signalNumber(name) orelse return error.UnknownSignal;
        if (number == 9 or number == 19 or number == 17) return error.UncatchableSignal;
        for (numbers[0..index]) |previous| {
            if (previous == number) return error.DuplicateSignal;
        }
        numbers[index] = number;
    }
    return numbers;
}

pub fn freeSetup(numbers: []u8) void {
    std.heap.page_allocator.free(numbers);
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
