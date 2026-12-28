//! Public-key authentication built from one signer seam.
//!
//! A caller either admits an unencrypted Ed25519 key file and signs in this
//! process, or connects to an explicit agent socket and asks it to sign with
//! one requested identity. Both reach this module as a `signer.Signer`, so
//! the bytes on the wire are identical and the key never leaves its owner.

const std = @import("std");
const signer_seam = @import("signer.zig");
const wire = @import("agent_wire.zig");
const sshz = @import("sshz.zig");
const agent = @import("agent.zig");
const agent_client = @import("agent_client.zig");
const key_file = @import("key_file.zig");
const openssh_key = @import("openssh_key.zig");

pub const Error = error{
    UnsupportedAlgorithm,
    MalformedSessionId,
    MessageTooLong,
    NoSpaceLeft,
} || signer_seam.Error;

pub const max_signature_data = 4096;

pub const OptionsError = error{
    InvalidIdentity,
    MissingFingerprint,
};

/// Admits exactly one identity source, with no environment lookup.
///
/// A key file stands alone. An agent requires an explicit fingerprint, and
/// a fingerprint never selects a key file.
pub fn validateIdentity(
    key_path: ?[]const u8,
    agent_path: ?[]const u8,
    fingerprint: ?[]const u8,
) OptionsError!void {
    if (key_path != null and agent_path == null and fingerprint == null) return;
    if (key_path == null and agent_path != null and fingerprint != null) return;
    if (agent_path != null and fingerprint == null) return error.MissingFingerprint;
    return error.InvalidIdentity;
}

/// The bytes RFC 4252 section 7 covers, with the session identifier first.
pub fn signatureData(
    algorithm: []const u8,
    public_blob: []const u8,
    session_id: []const u8,
    user: []const u8,
    out: []u8,
) Error![]u8 {
    if (!std.mem.eql(u8, algorithm, "ssh-ed25519")) return error.UnsupportedAlgorithm;
    if (session_id.len == 0 or session_id.len > 64) return error.MalformedSessionId;
    var w: wire.Writer = .init(out);
    w.string(session_id) catch return error.MessageTooLong;
    w.byte(50) catch return error.MessageTooLong;
    w.string(user) catch return error.MessageTooLong;
    w.string("ssh-connection") catch return error.MessageTooLong;
    w.string("publickey") catch return error.MessageTooLong;
    w.boolean(true) catch return error.MessageTooLong;
    w.string(algorithm) catch return error.MessageTooLong;
    w.string(public_blob) catch return error.MessageTooLong;
    return w.written();
}

/// Builds the RFC 4253 section 6.6 signature blob for one publickey attempt.
pub fn signPublicKeyRequest(
    from: signer_seam.Signer,
    session_id: []const u8,
    user: []const u8,
    data_storage: []u8,
    out: []u8,
) Error![]u8 {
    const message = try signatureData(
        from.algorithm,
        from.public_blob,
        session_id,
        user,
        data_storage,
    );
    return from.sign(from.ctx, message, out);
}

/// Admits an explicit key file and returns its signer. `key_out` must outlive
/// the signer and must be wiped with `deinit` by the caller.
pub fn fromKeyFile(
    io: std.Io,
    allocator: std.mem.Allocator,
    path: []const u8,
    key_out: *openssh_key.PrivateKey,
) !signer_seam.Signer {
    try key_file.load(io, allocator, path, key_out);
    return key_out.signer();
}

/// Connects to an explicit agent socket and selects exactly one identity.
/// `client_out` must outlive the signer it gives back and must not move.
pub fn fromAgent(
    io: std.Io,
    socket_path: []const u8,
    fingerprint_text: []const u8,
    deadline: agent_client.Deadline,
    client_out: *agent_client.AgentClient,
) !void {
    try agent_client.AgentClient.connect(client_out, io, socket_path, deadline);
    _ = try agent_client.AgentClient.selectIdentity(client_out, fingerprint_text);
}

/// One duration used for the SSH connect, authentication and agent exchange.
/// The caller supplies the same clock to `SshzClient.tick`.
pub fn transportDeadlines(milliseconds: u64) sshz.DeadlineLimits {
    const ticks = milliseconds * std.time.ns_per_ms;
    return .{
        .handshake = ticks,
        .authentication = ticks,
        .idle = ticks,
        .total_session = ticks,
    };
}

/// Whether an agent fingerprint names one Ed25519 identity in XSH's format.
pub fn validIdentityFingerprint(text: []const u8) bool {
    var digest: [32]u8 = undefined;
    agent.parseFingerprint(text, &digest) catch return false;
    return true;
}

const testing = std.testing;

test "the publickey signature covers the session id and the whole request" {
    var key: openssh_key.PrivateKey = undefined;
    try openssh_key.parse(&key, testing.allocator, openssh_key.test_plain_key, null);
    defer key.deinit();

    const session_id = "0123456789abcdef0123456789abcdef";
    const user = "deploy";
    var data_storage: [max_signature_data]u8 = undefined;
    var signature_storage: [openssh_key.max_signature_bytes]u8 = undefined;
    const signature_blob = try signPublicKeyRequest(
        key.signer(),
        session_id,
        user,
        &data_storage,
        &signature_storage,
    );

    var r: wire.Reader = .init(signature_blob);
    try testing.expectEqualStrings("ssh-ed25519", try r.string());
    const raw = try r.string();
    try testing.expect(r.atEnd());
    const parsed = std.crypto.sign.Ed25519.Signature.fromBytes(raw[0..64].*);
    const message = try signatureData(
        "ssh-ed25519",
        key.publicBlob(),
        session_id,
        user,
        &data_storage,
    );
    try std.crypto.sign.Ed25519.Signature.verify(parsed, message, key.pair.public_key);
    try testing.expectError(error.UnsupportedAlgorithm, signatureData(
        "ssh-rsa",
        key.publicBlob(),
        session_id,
        user,
        &data_storage,
    ));
}

test "a key file admitted through the seam signs with its own blob" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "key", .data = openssh_key.test_plain_key });
    const rel = try std.Io.Dir.path.join(testing.allocator, &.{ ".zig-cache/tmp", &tmp.sub_path, "key" });
    defer testing.allocator.free(rel);
    try std.Io.Dir.cwd().setFilePermissions(testing.io, rel, std.Io.File.Permissions.fromMode(0o600), .{});
    var key: openssh_key.PrivateKey = undefined;
    defer key.deinit();
    const from = try fromKeyFile(testing.io, testing.allocator, rel, &key);
    var out: [openssh_key.max_signature_bytes]u8 = undefined;
    const signature = try from.sign(from.ctx, "a request", &out);
    try agent.validateSignatureBlob(signature);
}

test "identity options admit exactly one explicit source" {
    const fp = "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
    try validateIdentity("key", null, null);
    try validateIdentity(null, "socket", fp);
    try testing.expectError(error.InvalidIdentity, validateIdentity("key", "socket", fp));
    try testing.expectError(error.InvalidIdentity, validateIdentity(null, null, null));
    try testing.expectError(error.MissingFingerprint, validateIdentity(null, "socket", null));
}

test "one deadline covers every SSH phase and an agent fingerprint is explicit" {
    const limits = transportDeadlines(5000);
    try testing.expectEqual(@as(u64, 5 * std.time.ns_per_ms * 1000), limits.total_session.?);
    try testing.expect(validIdentityFingerprint("SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"));
    try testing.expect(!validIdentityFingerprint("not-a-fingerprint"));
}
