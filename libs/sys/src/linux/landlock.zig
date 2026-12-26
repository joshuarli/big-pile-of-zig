//! Landlock ABI 6 rulesets for XSH's confined runner. A ruleset handles every
//! right of that ABI, so what no rule allows is denied. The caller builds it,
//! adds a rule for each path, and the child enters it before exec.

const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;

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
    pub const truncate: u64 = 1 << 14;
    pub const ioctl_dev: u64 = 1 << 15;
    /// Every right of ABI 6.
    pub const all: u64 = (1 << 16) - 1;
    /// The rights that the kernel takes for a path that is no directory.
    pub const file = execute | write_file | read_file | truncate | ioctl_dev;
    pub const read = execute | read_file | read_dir;
};
pub const access_net = struct {
    pub const bind_tcp: u64 = 1 << 0;
    pub const connect_tcp: u64 = 1 << 1;
};

pub const scope = struct {
    pub const abstract_unix_socket: u64 = 1 << 0;
    pub const signal: u64 = 1 << 1;
};

pub const Ruleset = extern struct {
    handled_access_fs: u64,
    handled_access_net: u64,
    scoped: u64,
};

pub const Error = error{ UnsupportedPlatform, AbiTooOld, SystemCallFailed };

/// Denies all but what later rules allow: files, TCP unless `tcp`, and signals
/// and abstract sockets to processes outside the domain.
pub fn ruleset(tcp: bool) Ruleset {
    return .{
        .handled_access_fs = access_fs.all,
        .handled_access_net = if (tcp) 0 else access_net.bind_tcp | access_net.connect_tcp,
        .scoped = scope.abstract_unix_socket | scope.signal,
    };
}

/// The ABI version of the kernel, or why it has none.
pub fn probe() union(enum) { abi: usize, errno: linux.E } {
    const rc = linux.syscall3(.landlock_create_ruleset, 0, 0, 1);
    const code = linux.errno(rc);
    return if (code == .SUCCESS) .{ .abi = rc } else .{ .errno = code };
}

pub fn abi() Error!u8 {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    switch (probe()) {
        .errno => return error.SystemCallFailed,
        .abi => |value| {
            if (value < required_abi) return error.AbiTooOld;
            return std.math.cast(u8, value) orelse error.SystemCallFailed;
        },
    }
}

/// A new close-on-exec descriptor of an empty ruleset, or the errno.
pub fn createRuleset(spec: Ruleset) union(enum) { fd: i32, errno: linux.E } {
    const rc = linux.syscall3(.landlock_create_ruleset, @intFromPtr(&spec), @sizeOf(Ruleset), 0);
    const code = linux.errno(rc);
    return if (code == .SUCCESS) .{ .fd = @intCast(rc) } else .{ .errno = code };
}

// The kernel declares this structure packed: 12 bytes.
const PathBeneath = extern struct {
    allowed_access: u64 align(4),
    parent_fd: i32,
};

/// Allows `access` beneath the directory that `parent` holds. For another kind
/// of file it allows those of the rights that such a file has.
pub fn allowBeneath(ruleset_fd: i32, parent: i32, access: u64) linux.E {
    var stat: linux.Statx = undefined;
    const found = linux.errno(linux.statx(parent, "", linux.AT.EMPTY_PATH, .{ .TYPE = true }, &stat));
    if (found != .SUCCESS) return found;
    const rule: PathBeneath = .{
        .allowed_access = if (linux.S.ISDIR(stat.mode)) access else access & access_fs.file,
        .parent_fd = parent,
    };
    return linux.errno(linux.syscall4(.landlock_add_rule, @as(u32, @bitCast(ruleset_fd)), 1, @intFromPtr(&rule), 0));
}
