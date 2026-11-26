const std = @import("std");
const ssh = @import("root.zig");
const Policy = @import("policy.zig");
const Protocol = @import("protocol.zig");
const Key = @import("key.zig");

test "transport policy advertises only the XSH algorithm subset" {
    try std.testing.expect(!std.mem.containsAtLeast(u8, Protocol.kex_algorithms, 1, "mlkem1024"));
    try std.testing.expect(!std.mem.containsAtLeast(u8, Protocol.kex_algorithms, 1, "nistp"));
    try std.testing.expect(!std.mem.containsAtLeast(u8, Protocol.kex_algorithms, 1, "ecdh"));
    try std.testing.expectEqualStrings("ssh-ed25519", Key.client_hostkey_algorithms);
    try std.testing.expectEqualStrings("none", Protocol.compression_algorithms);
    try std.testing.expect(Protocol.CompressionAlgorithm.fromName(Protocol.compression_zlib_openssh) == null);
    try std.testing.expect(Protocol.CipherAlgorithm.fromName("aes256-ctr") == null);
    try std.testing.expect(Key.SignatureAlgorithm.fromName("rsa-sha2-512").?.isEnabled() == false);
    try std.testing.expect(Policy.strict_kex_required);
    try std.testing.expectEqual(@as(u64, 1024 * 1024 * 1024), Policy.rekey_after_encrypted_bytes);
    try std.testing.expectEqual(@as(u64, 1 << 30), Policy.rekey_after_encrypted_packets);
}

fn clientOffers() Protocol.AlgorithmOffers {
    var offers = Protocol.localAlgorithmOffers("ssh-ed25519");
    offers.kex = Protocol.kex_algorithms_client;
    return offers;
}

fn peerKexInit(kex: []const u8) Protocol.KexInit {
    var offers = Protocol.localAlgorithmOffers("ssh-ed25519");
    offers.kex = kex;
    return .{
        .offers = offers,
        .language_c2s = "",
        .language_s2c = "",
        .first_kex_packet_follows = false,
    };
}

test "a non-strict peer is refused before any keys are installed" {
    const non_strict = peerKexInit(Protocol.kex_algorithms);
    try std.testing.expectError(
        ssh.IoError.AlgorithmNegotiationFailed,
        Protocol.negotiateAlgorithmsWithLocalOffers(non_strict, .Client, clientOffers(), .unestablished),
    );

    const wrong_role = peerKexInit("mlkem768x25519-sha256," ++ Protocol.kex_strict_client);
    try std.testing.expectError(
        ssh.IoError.AlgorithmNegotiationFailed,
        Protocol.negotiateAlgorithmsWithLocalOffers(wrong_role, .Client, clientOffers(), .unestablished),
    );

    const strict = peerKexInit("mlkem768x25519-sha256," ++ Protocol.kex_strict_server);
    const negotiated = try Protocol.negotiateAlgorithmsWithLocalOffers(strict, .Client, clientOffers(), .unestablished);
    try std.testing.expect(negotiated.strict_kex);
    try std.testing.expectEqual(Protocol.KexAlgorithm.mlkem768x25519_sha256, negotiated.kex);
    try std.testing.expectEqual(ssh.CipherAlgorithm.aes256_gcm, negotiated.encryption_c2s);
    try std.testing.expectEqual(ssh.CompressionAlgorithm.None, negotiated.compression_c2s);
}

test "an established strict KEX connection ignores markers on later exchanges" {
    // OpenSSH removes both strict pseudo-algorithms from its rekey KEXINIT.
    const openssh_rekey = peerKexInit(Protocol.kex_algorithms);
    const retained = try Protocol.negotiateAlgorithmsWithLocalOffers(
        openssh_rekey,
        .Client,
        clientOffers(),
        .established,
    );
    try std.testing.expect(retained.strict_kex);
    try std.testing.expectEqual(Protocol.KexAlgorithm.mlkem768x25519_sha256, retained.kex);

    // A peer that keeps one or both markers must not change the outcome.
    const marked_rekey = peerKexInit("mlkem768x25519-sha256," ++ Protocol.kex_strict_server);
    const marked = try Protocol.negotiateAlgorithmsWithLocalOffers(marked_rekey, .Client, clientOffers(), .established);
    try std.testing.expect(marked.strict_kex);
    const wrong_role_rekey = peerKexInit("curve25519-sha256," ++ Protocol.kex_strict_client);
    const wrong_role = try Protocol.negotiateAlgorithmsWithLocalOffers(
        wrong_role_rekey,
        .Client,
        clientOffers(),
        .established,
    );
    try std.testing.expect(wrong_role.strict_kex);
    try std.testing.expectEqual(Protocol.KexAlgorithm.curve25519_sha256, wrong_role.kex);

    // The server role retains the same connection-wide state.
    const as_server = try Protocol.negotiateAlgorithmsWithLocalOffers(
        openssh_rekey,
        .Server,
        clientOffers(),
        .established,
    );
    try std.testing.expect(as_server.strict_kex);
}

test "rekey re-verifies the host key against the initially accepted identity" {
    var prng = std.Random.DefaultPrng.init(71);
    var client = try ssh.SshzClient.init(prng.random(), "xsh", std.testing.allocator);
    defer client.deinit();

    const accepted = "accepted-ed25519-host-key";
    client.session.hostkey_ks = try std.testing.allocator.dupe(u8, accepted);
    client.session.is_rekeying = true;

    try client.session.bindVerifiedHostKey(accepted);
    try std.testing.expectError(
        ssh.IoError.HostKeyChanged,
        client.session.bindVerifiedHostKey("a-different-host-key"),
    );
    try std.testing.expectEqualStrings(accepted, client.session.hostkey_ks.?);
}
