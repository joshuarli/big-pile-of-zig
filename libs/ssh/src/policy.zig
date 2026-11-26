const std = @import("std");
const Protocol = @import("protocol.zig");
const Key = @import("key.zig");

pub const kex_algorithms = Protocol.kex_algorithms_client;
pub const host_key_algorithms = Key.client_hostkey_algorithms;
pub const encryption_algorithms = Protocol.encryption_algorithms;
pub const compression_algorithms = Protocol.compression_algorithms;
pub const strict_kex_required = true;
pub const rekey_after_encrypted_bytes: u64 = 1024 * 1024 * 1024;
pub const rekey_after_encrypted_packets: u64 = 1 << 30;
pub const rekey_after_monotonic_ticks: ?u64 = null;

pub const allowed_kex = [_][]const u8{
    "mlkem768x25519-sha256",
    "curve25519-sha256",
    "curve25519-sha256@libssh.org",
};
pub const allowed_host_key = [_][]const u8{"ssh-ed25519"};
pub const allowed_cipher = [_][]const u8{
    "aes256-gcm@openssh.com",
    "chacha20-poly1305@openssh.com",
    "aes128-gcm@openssh.com",
};

pub fn isAllowedKex(name: []const u8) bool {
    for (allowed_kex) |allowed| {
        if (std.mem.eql(u8, name, allowed)) return true;
    }
    return false;
}

pub fn isAllowedHostKey(name: []const u8) bool {
    for (allowed_host_key) |allowed| {
        if (std.mem.eql(u8, name, allowed)) return true;
    }
    return false;
}

pub fn isAllowedCipher(name: []const u8) bool {
    for (allowed_cipher) |allowed| {
        if (std.mem.eql(u8, name, allowed)) return true;
    }
    return false;
}
