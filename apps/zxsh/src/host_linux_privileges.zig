const std = @import("std");
const linux = std.os.linux;

const CapHeader = extern struct {
    version: u32 = 0x20080522,
    pid: i32 = 0,
};

pub const securebit_names = [_][]const u8{
    "noroot",
    "noroot_locked",
    "no_setuid_fixup",
    "no_setuid_fixup_locked",
    "keep_caps",
    "keep_caps_locked",
    "no_cap_ambient_raise",
    "no_cap_ambient_raise_locked",
};

const State = struct {
    ambient: u64 = 0,
    bounding: u64 = 0,
    effective: u64,
    inheritable: u64,
    permitted: u64,
    last_capability: i64 = -1,
    no_new_privs: bool = false,
    parent_death_signal: c_int = 0,
    securebits: u32 = 0,
};

const Observation = union(enum) {
    state: State,
    failure: struct { kind: []const u8, code: std.posix.E },
};

pub fn observe() Observation {
    if (@import("builtin").os.tag != .linux) return failure("linux-privileges", .NOSYS);
    const header: CapHeader = .{};
    var data: [2]linux.cap_user_data_t = undefined;
    const status = linux.syscall2(.capget, @intFromPtr(&header), @intFromPtr(&data));
    const code = linux.errno(status);
    if (code != .SUCCESS) return failure("linux-capabilities", code);
    var state: State = .{
        .effective = mask(data[0].effective, data[1].effective),
        .permitted = mask(data[0].permitted, data[1].permitted),
        .inheritable = mask(data[0].inheritable, data[1].inheritable),
    };
    for (0..64) |cap| {
        const bounding = prctl(.CAPBSET_READ, cap, 0);
        switch (linux.errno(bounding)) {
            .SUCCESS => {},
            .INVAL => break,
            else => |err| return failure("linux-capabilities", err),
        }
        const ambient = prctl(.CAP_AMBIENT, linux.PR.CAP_AMBIENT_IS_SET, cap);
        if (linux.errno(ambient) != .SUCCESS) return failure("linux-capabilities", linux.errno(ambient));
        state.last_capability = @intCast(cap);
        const bit = @as(u64, 1) << @intCast(cap);
        if (bounding == 1) state.bounding |= bit;
        if (ambient == 1) state.ambient |= bit;
    }
    const securebits = prctl(.GET_SECUREBITS, 0, 0);
    if (linux.errno(securebits) != .SUCCESS) return failure("linux-securebits", linux.errno(securebits));
    state.securebits = @truncate(securebits);
    const no_new_privs = prctl(.GET_NO_NEW_PRIVS, 0, 0);
    if (linux.errno(no_new_privs) != .SUCCESS) return failure("linux-no-new-privs", linux.errno(no_new_privs));
    state.no_new_privs = no_new_privs == 1;
    const signal = prctl(.GET_PDEATHSIG, @intFromPtr(&state.parent_death_signal), 0);
    if (linux.errno(signal) != .SUCCESS) return failure("linux-parent-death-signal", linux.errno(signal));
    return .{ .state = state };
}

pub fn dropBounding(capability: u6) std.posix.E {
    if (@import("builtin").os.tag != .linux) return .NOSYS;
    return linux.errno(prctl(.CAPBSET_DROP, capability, 0));
}

fn mask(low: u32, high: u32) u64 {
    return (@as(u64, high) << 32) | low;
}

fn prctl(option: linux.PR, a2: usize, a3: usize) usize {
    return linux.prctl(@intFromEnum(option), a2, a3, 0, 0);
}

fn failure(kind: []const u8, code: std.posix.E) Observation {
    return .{ .failure = .{ .kind = kind, .code = code } };
}
