//! Landlock ABI 6 ruleset construction used by XSH's confined runner. The
//! structure is built in a bounded buffer and passed to the syscall; file
//! paths are attached as separate rules by the caller.

const std = @import("std");
const builtin = @import("builtin");

pub const required_abi: u8 = 6;
pub const access_fs = struct {
    pub const execute: u64 = 1 << 0;
    pub const write_file: u64 = 1 << 1;
    pub const read_file: u64 = 1 << 2;
    pub const read_dir: u64 = 1 << 3;
    pub const remove_dir: u64 = 1 << 4;
    pub const remove_file: u64 = 1 << 5;
    pub const make_char: u64 = 1 << 6;
    pub const make_dir: u64 = 1 << 7;
    pub const make_reg: u64 = 1 << 8;
    pub const make_sock: u64 = 1 << 9;
    pub const make_fifo: u64 = 1 << 10;
    pub const make_block: u64 = 1 << 11;
    pub const make_sym: u64 = 1 << 12;
    pub const refer: u64 = 1 << 13;
};
pub const access_net = struct {
    pub const bind_tcp: u64 = 1 << 0;
    pub const connect_tcp: u64 = 1 << 1;
};

pub const Ruleset = extern struct {
    handled_access_fs: u64,
    handled_access_net: u64,
    scand_scope: u64 = 0,
};

pub const Error = error{ UnsupportedPlatform, AbiTooOld, InvalidAccess, SystemCallFailed };

pub fn ruleset(read_paths: bool, write_paths: bool, tcp: bool) Ruleset {
    var fs: u64 = access_fs.execute | access_fs.refer;
    if (read_paths) fs |= access_fs.read_file | access_fs.read_dir;
    if (write_paths) fs |= access_fs.write_file | access_fs.remove_dir | access_fs.remove_file |
        access_fs.make_dir | access_fs.make_reg | access_fs.make_sym;
    return .{
        .handled_access_fs = fs,
        .handled_access_net = if (tcp) access_net.bind_tcp | access_net.connect_tcp else 0,
    };
}

pub fn abi() Error!u8 {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    const rc = std.os.linux.syscall4(std.os.linux.SYS.landlock_create_ruleset, 0, 0, 1, 0);
    if (std.posix.errno(rc) != .SUCCESS) return error.SystemCallFailed;
    if (rc > std.math.maxInt(u8)) return error.SystemCallFailed;
    const value: u8 = @intCast(rc);
    if (value < required_abi) return error.AbiTooOld;
    return value;
}

pub fn createRuleset(spec: Ruleset) Error!i32 {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    const rc = std.os.linux.syscall4(
        std.os.linux.SYS.landlock_create_ruleset,
        @intFromPtr(&spec),
        @sizeOf(Ruleset),
        0,
        0,
    );
    if (std.posix.errno(rc) != .SUCCESS) return error.SystemCallFailed;
    return @intCast(rc);
}

pub fn restrictSelf(fd: i32, no_new_privs_already_set: bool) Error!void {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    if (!no_new_privs_already_set and std.os.linux.prctl(38, 1, 0, 0, 0) == std.math.maxInt(usize)) return error.SystemCallFailed;
    const rc = std.os.linux.syscall3(std.os.linux.SYS.landlock_restrict_self, @as(u32, @bitCast(fd)), 0, 0);
    if (std.posix.errno(rc) != .SUCCESS) return error.SystemCallFailed;
}
