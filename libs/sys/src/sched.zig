//! Scheduling and I/O priority primitives XSH calls. Policy names, ioprio
//! packing and CPU affinity masks are decoded here without a live syscall;
//! the syscall entry points are Linux-only.

const std = @import("std");
const builtin = @import("builtin");

pub const policies = [_]struct { name: []const u8, number: i32 }{
    .{ .name = "other", .number = 0 },
    .{ .name = "fifo", .number = 1 },
    .{ .name = "rr", .number = 2 },
    .{ .name = "batch", .number = 3 },
    .{ .name = "idle", .number = 5 },
    .{ .name = "deadline", .number = 6 },
    .{ .name = "ext", .number = 7 },
};

pub const io_classes = [_][]const u8{ "none", "realtime", "best-effort", "idle" };
pub const io_class_shift: u5 = 13;
pub const io_level_limit: i64 = 1 << io_class_shift;
pub const affinity_cpu_limit: i64 = 1 << 20;
pub const reset_on_fork: u32 = 0x01;
pub const policy_reset_on_fork: i32 = 0x40000000;
pub const policy_deadline: i32 = 6;

pub fn policyNumber(name: []const u8) ?i32 {
    for (policies) |policy| if (std.mem.eql(u8, policy.name, name)) return policy.number;
    return null;
}

pub fn policyName(number: i32) ?[]const u8 {
    for (policies) |policy| if (policy.number == number) return policy.name;
    return null;
}

pub const IoPriority = struct { class: usize, level: u16 };

pub fn packIoPriority(class: usize, level: u16) !u32 {
    if (class >= io_classes.len or level >= io_level_limit) return error.InvalidPriority;
    return (@as(u32, @intCast(class)) << io_class_shift) | level;
}

pub fn unpackIoPriority(value: u32) IoPriority {
    return .{
        .class = @intCast(value >> io_class_shift),
        .level = @intCast(value & (io_level_limit - 1)),
    };
}

pub fn ioClassName(class: usize) ?[]const u8 {
    if (class < io_classes.len) return io_classes[class];
    return null;
}

pub fn priorityRange(policy: i32) ?struct { min: i32, max: i32 } {
    return switch (policy) {
        0, 1, 2 => .{ .min = 0, .max = 99 },
        3, 5 => .{ .min = -20, .max = 19 },
        else => null,
    };
}

pub fn maskCpus(alloc: std.mem.Allocator, words: []const usize) ![]u32 {
    var cpus: std.ArrayList(u32) = .empty;
    errdefer cpus.deinit(alloc);
    for (words, 0..) |word, index| {
        var bits = word;
        var bit: usize = 0;
        while (bits != 0) : (bits >>= 1) {
            if (bits & 1 == 1) {
                const cpu = index * @bitSizeOf(usize) + bit;
                if (cpu >= affinity_cpu_limit) return error.InvalidPriority;
                try cpus.append(alloc, @intCast(cpu));
            }
            bit += 1;
        }
    }
    return cpus.toOwnedSlice(alloc);
}

pub const Error = error{ UnsupportedPlatform, InvalidPriority, OutOfMemory, SystemCallFailed };

fn check(rc: usize) Error!void {
    if (std.posix.errno(rc) != .SUCCESS) return error.SystemCallFailed;
}

pub fn getAffinity(words: []usize) Error!void {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    const rc = std.os.linux.sched_getaffinity(0, words.len * @sizeOf(usize), words.ptr);
    return check(rc);
}

pub fn setAffinity(alloc: std.mem.Allocator, words: []const usize) Error!void {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    _ = alloc;
    const rc = std.os.linux.sched_setaffinity(0, words.len * @sizeOf(usize), words.ptr);
    return check(rc);
}

pub fn getScheduler() Error!i32 {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    const rc = std.os.linux.syscall1(std.os.linux.SYS.sched_getscheduler, 0);
    if (std.posix.errno(rc) != .SUCCESS) return error.SystemCallFailed;
    return @intCast(rc);
}

pub fn ioPriority(which: u32, who: i32) Error!u32 {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    const rc = std.os.linux.syscall2(std.os.linux.SYS.ioprio_get, which, @as(u32, @bitCast(who)));
    if (std.posix.errno(rc) != .SUCCESS) return error.SystemCallFailed;
    return @intCast(rc);
}

pub fn setIoPriority(which: u32, who: i32, priority: u32) Error!void {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    const rc = std.os.linux.syscall3(std.os.linux.SYS.ioprio_set, which, @as(u32, @bitCast(who)), priority);
    return check(rc);
}
