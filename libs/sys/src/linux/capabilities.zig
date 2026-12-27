//! Capability sets, securebits and the per-thread privilege controls XSH
//! exposes through `linux.privileges()` and `linux.set_*`.

const std = @import("std");
const builtin = @import("builtin");

pub const capability_bits = 64;
pub const version_3: u32 = 0x20080522;

pub const securebits = [_]struct { name: []const u8, bit: u32 }{
    .{ .name = "noroot", .bit = 1 << 0 },
    .{ .name = "noroot_locked", .bit = 1 << 1 },
    .{ .name = "no_setuid_fixup", .bit = 1 << 2 },
    .{ .name = "no_setuid_fixup_locked", .bit = 1 << 3 },
    .{ .name = "keep_caps", .bit = 1 << 4 },
    .{ .name = "keep_caps_locked", .bit = 1 << 5 },
    .{ .name = "no_cap_ambient_raise", .bit = 1 << 6 },
    .{ .name = "no_cap_ambient_raise_locked", .bit = 1 << 7 },
};

pub const prctl_option = struct {
    pub const set_pdeathsig: i32 = 1;
    pub const get_pdeathsig: i32 = 2;
    pub const set_keepcaps: i32 = 8;
    pub const capbset_read: i32 = 23;
    pub const capbset_drop: i32 = 24;
    pub const get_securebits: i32 = 27;
    pub const set_securebits: i32 = 28;
    pub const set_no_new_privs: i32 = 38;
    pub const get_no_new_privs: i32 = 39;
    pub const cap_ambient: i32 = 47;
    pub const set_ptracer: i32 = 0x59616d61;
    pub const ambient_is_set: usize = 1;
    pub const ambient_raise: usize = 2;
    pub const ambient_lower: usize = 3;
};

pub const Status = struct {
    inheritable: u64 = 0,
    permitted: u64 = 0,
    effective: u64 = 0,
    bounding: u64 = 0,
    ambient: u64 = 0,
};

pub const Error = error{
    UnsupportedPlatform,
    InvalidCapability,
    MalformedStatus,
    OutOfMemory,
    SystemCallFailed,
};

pub fn validateCapability(number: i64) Error!u32 {
    if (number < 0 or number >= capability_bits) return error.InvalidCapability;
    return @intCast(number);
}

fn hexMask(text: []const u8) Error!u64 {
    if (text.len == 0) return error.MalformedStatus;
    return std.fmt.parseInt(u64, text, 16) catch error.MalformedStatus;
}

/// Decode the five `Cap*` lines of `/proc/self/status` into one mask each.
pub fn parseStatus(text: []const u8) Error!Status {
    var result = Status{};
    var found: u8 = 0;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        const name = line[0..colon];
        const value = std.mem.trim(u8, line[colon + 1 ..], " \t\r");
        if (std.mem.eql(u8, name, "CapInh")) {
            result.inheritable = try hexMask(value);
            found |= 1;
        } else if (std.mem.eql(u8, name, "CapPrm")) {
            result.permitted = try hexMask(value);
            found |= 2;
        } else if (std.mem.eql(u8, name, "CapEff")) {
            result.effective = try hexMask(value);
            found |= 4;
        } else if (std.mem.eql(u8, name, "CapBnd")) {
            result.bounding = try hexMask(value);
            found |= 8;
        } else if (std.mem.eql(u8, name, "CapAmb")) {
            result.ambient = try hexMask(value);
            found |= 16;
        }
    }
    if (found != 31) return error.MalformedStatus;
    return result;
}

pub fn maskNumbers(writer: anytype, mask: u64) !void {
    var first = true;
    for (0..capability_bits) |bit| {
        if ((mask >> @intCast(bit)) & 1 == 0) continue;
        if (!first) try writer.writeByte(',');
        try writer.print("{d}", .{bit});
        first = false;
    }
}

pub fn securebitNames(writer: anytype, bits: u32) !void {
    var first = true;
    for (securebits) |entry| {
        if (bits & entry.bit == 0) continue;
        if (!first) try writer.writeByte(',');
        try writer.writeAll(entry.name);
        first = false;
    }
}

fn prctl(option: i32, arg2: usize, arg3: usize, arg4: usize, arg5: usize) Error!i64 {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    const rc = std.os.linux.prctl(option, arg2, arg3, arg4, arg5);
    if (std.posix.errno(rc) != .SUCCESS) return error.SystemCallFailed;
    return @intCast(rc);
}

pub const Privileges = struct {
    status: Status,
    last_capability: i64,
    securebits_names: u32,
    no_new_privs: bool,
    parent_death_signal: i64,
};

pub fn lastCapability() Error!i64 {
    var cap: i64 = 0;
    while (cap < capability_bits) : (cap += 1) {
        _ = prctl(prctl_option.capbset_read, @intCast(cap), 0, 0, 0) catch return cap - 1;
    }
    return capability_bits - 1;
}

fn readProcStatus(alloc: std.mem.Allocator) Error![]u8 {
    const rc = std.os.linux.open("/proc/self/status", .{}, 0);
    if (std.posix.errno(rc) != .SUCCESS) return error.SystemCallFailed;
    const fd: std.posix.fd_t = @intCast(rc);
    defer _ = std.os.linux.close(fd);
    var contents: std.ArrayList(u8) = .empty;
    errdefer contents.deinit(alloc);
    while (true) {
        var buffer: [4096]u8 = undefined;
        const length = std.os.linux.read(fd, &buffer, buffer.len);
        if (std.posix.errno(length) != .SUCCESS) return error.SystemCallFailed;
        if (length == 0) break;
        try contents.appendSlice(alloc, buffer[0..length]);
    }
    return contents.toOwnedSlice(alloc);
}

pub fn privileges(alloc: std.mem.Allocator) Error!Privileges {
    const last = try lastCapability();
    var status = Status{};
    var cap: i64 = 0;
    while (cap <= last) : (cap += 1) {
        const bounding = prctl(prctl_option.capbset_read, @intCast(cap), 0, 0, 0) catch return error.SystemCallFailed;
        if (bounding == 1) status.bounding |= @as(u64, 1) << @intCast(cap);
        const ambient = prctl(prctl_option.cap_ambient, prctl_option.ambient_is_set, @intCast(cap), 0, 0) catch return error.SystemCallFailed;
        if (ambient == 1) status.ambient |= @as(u64, 1) << @intCast(cap);
    }
    const proc_text = try readProcStatus(alloc);
    defer alloc.free(proc_text);
    const proc_status = parseStatus(proc_text) catch return error.SystemCallFailed;
    status.effective = proc_status.effective;
    status.permitted = proc_status.permitted;
    status.inheritable = proc_status.inheritable;
    const bits = prctl(prctl_option.get_securebits, 0, 0, 0, 0) catch return error.SystemCallFailed;
    if (bits < 0 or bits > std.math.maxInt(u32)) return error.SystemCallFailed;
    const nnp = prctl(prctl_option.get_no_new_privs, 0, 0, 0, 0) catch return error.SystemCallFailed;
    return .{
        .status = status,
        .last_capability = last,
        .securebits_names = @intCast(bits),
        .no_new_privs = nnp == 1,
        .parent_death_signal = 0,
    };
}

pub fn setNoNewPrivs() Error!void {
    _ = try prctl(prctl_option.set_no_new_privs, 1, 0, 0, 0);
}

pub fn setParentDeathSignal(signal: i64) Error!void {
    if (signal < 0 or signal > std.math.maxInt(i32)) return error.InvalidCapability;
    _ = try prctl(prctl_option.set_pdeathsig, @intCast(signal), 0, 0, 0);
}

pub fn setAmbient(number: i64, enabled: bool) Error!void {
    const cap = try validateCapability(number);
    const action = if (enabled) prctl_option.ambient_raise else prctl_option.ambient_lower;
    _ = try prctl(prctl_option.cap_ambient, action, cap, 0, 0);
}

pub fn dropBounding(number: i64) Error!void {
    const cap = try validateCapability(number);
    _ = try prctl(prctl_option.capbset_drop, cap, 0, 0, 0);
}

pub fn setSecurebits(names: []const []const u8) Error!void {
    var bits: u32 = 0;
    for (names) |name| {
        var found = false;
        for (securebits) |entry| {
            if (std.mem.eql(u8, entry.name, name)) {
                bits |= entry.bit;
                found = true;
                break;
            }
        }
        if (!found) return error.InvalidCapability;
    }
    _ = try prctl(prctl_option.set_securebits, bits, 0, 0, 0);
}
