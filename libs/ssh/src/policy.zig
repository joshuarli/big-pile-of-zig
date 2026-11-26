const std = @import("std");
const build_options = @import("sshz_build_options");
const Protocol = @import("protocol.zig");

pub const kex_algorithms = "mlkem768x25519-sha256,curve25519-sha256,curve25519-sha256@libssh.org";
pub const host_key_algorithms = "ssh-ed25519";
pub const encryption_algorithms = "aes256-gcm@openssh.com,chacha20-poly1305@openssh.com,aes128-gcm@openssh.com";
pub const compression_algorithms = "none";
pub const strict_kex_required = true;
pub const rekey_after_encrypted_bytes: u64 = 1024 * 1024 * 1024;
pub const rekey_after_encrypted_packets: u64 = 1 << 30;
pub const rekey_after_monotonic_ticks: ?u64 = null;

pub const enabled_algorithms = struct {
    pub const kex = [_][]const u8{ "mlkem768x25519-sha256", "curve25519-sha256" };
    pub const host_key = [_][]const u8{"ssh-ed25519"};
    pub const cipher = [_][]const u8{
        "aes256-gcm@openssh.com",
        "chacha20-poly1305@openssh.com",
        "aes128-gcm@openssh.com",
    };
};

pub fn isAllowedKex(name: []const u8) bool {
    inline for (std.meta.tags(Protocol.KexAlgorithm)) |alg| {
        if (alg.isEnabled() and std.mem.eql(u8, alg.name(), name)) {
            return std.mem.eql(u8, name, "mlkem768x25519-sha256") or
                std.mem.eql(u8, name, "curve25519-sha256") or
                std.mem.eql(u8, name, "curve25519-sha256@libssh.org");
        }
    }
    return false;
}

pub fn isAllowedHostKey(name: []const u8) bool {
    return std.mem.eql(u8, name, "ssh-ed25519");
}

pub fn isAllowedCipher(name: []const u8) bool {
    inline for (std.meta.tags(Protocol.CipherAlgorithm)) |alg| {
        if (alg.isEnabled() and std.mem.eql(u8, alg.name(), name)) return alg.isAead();
    }
    return false;
}

pub fn expectsStrictKex() bool {
    return build_options.trace_level.len >= 0;
}
