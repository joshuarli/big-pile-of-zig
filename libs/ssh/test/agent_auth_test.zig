//! Acceptance cases for agent identity selection, malformed replies,
//! deadlines and explicit key-file admission.
const std = @import("std");
const ssh = @import("ssh");

const testing = std.testing;
const Io = std.Io;
const wire = ssh.agent_wire;
const agent = ssh.agent;

fn ed25519Blob(out: []u8, filler: u8) ![]u8 {
    var w: wire.Writer = .init(out);
    try w.string("ssh-ed25519");
    var key: [32]u8 = undefined;
    @memset(&key, filler);
    try w.string(&key);
    return w.written();
}

fn framed(out: []u8, payload: []const u8) []const u8 {
    std.mem.writeInt(u32, out[0..4], @intCast(payload.len), .big);
    @memcpy(out[4..][0..payload.len], payload);
    return out[0 .. 4 + payload.len];
}

const FakeAgent = struct {
    path: [128:0]u8 = undefined,
    identities: [512]u8 = undefined,
    identities_len: usize = 0,
    sign_reply: [512]u8 = undefined,
    sign_reply_len: usize = 0,
    captured: [1024]u8 = undefined,
    captured_len: usize = 0,
    delay_ms: u64 = 0,
    replies_to_serve: u8 = 2,
    thread: ?std.Thread = null,

    fn run(f: *FakeAgent) void {
        const path = std.mem.sliceTo(f.path[0..f.path.len], 0);
        const address = std.Io.net.UnixAddress.init(path) catch return;
        var server = address.listen(testing.io, .{}) catch return;
        defer server.deinit(testing.io);
        var stream = server.accept(testing.io) catch return;
        defer stream.close(testing.io);
        for (0..f.replies_to_serve) |_| {
            var header: [4]u8 = undefined;
            readExact(&stream, &header) catch return;
            const len = std.mem.readInt(u32, &header, .big);
            if (len > f.captured.len) return;
            readExact(&stream, f.captured[0..len]) catch return;
            f.captured_len = len;
            if (f.delay_ms != 0) testing.io.sleep(.fromMilliseconds(@intCast(f.delay_ms)), .awake) catch return;
            const reply = switch (f.captured[0]) {
                @backingInt(agent.Id.request_identities) => f.identities[0..f.identities_len],
                @backingInt(agent.Id.sign_request) => f.sign_reply[0..f.sign_reply_len],
                else => return,
            };
            var out: [4 + 512]u8 = undefined;
            writeExact(&stream, framed(&out, reply)) catch return;
        }
    }

    fn readExact(stream: *Io.net.Stream, bytes: []u8) !void {
        var at: usize = 0;
        while (at < bytes.len) {
            var slices = [1][]u8{bytes[at..]};
            const result = try testing.io.operate(.{ .net_read = .{
                .socket_handle = stream.socket.handle,
                .data = &slices,
            } });
            const count = (try result.net_read).data_len;
            if (count == 0) return error.EndOfStream;
            at += count;
        }
    }

    fn writeExact(stream: *Io.net.Stream, bytes: []const u8) !void {
        var at: usize = 0;
        while (at < bytes.len) {
            const result = try testing.io.operate(.{ .net_write = .{
                .socket_handle = stream.socket.handle,
                .data = &.{ bytes[at..] },
            } });
            at += try result.net_write;
        }
    }
};

fn startFake(tmp: *std.testing.TmpDir, name: []const u8, fake: *FakeAgent) !void {
    const rel = try std.fs.path.join(testing.allocator, &.{ ".zig-cache/tmp", &tmp.sub_path, name });
    defer testing.allocator.free(rel);
    @memcpy(fake.path[0..rel.len], rel);
    fake.path[rel.len] = 0;
    fake.thread = try std.Thread.spawn(.{}, FakeAgent.run, .{fake});
    for (0..200) |_| {
        std.Io.Dir.cwd().access(testing.io, std.mem.sliceTo(fake.path[0..fake.path.len], 0), .{}) catch {
            testing.io.sleep(.fromMilliseconds(5), .awake) catch {};
            continue;
        };
        return;
    }
    return error.FakeAgentNotListening;
}

fn joinFake(f: *FakeAgent) void {
    if (f.thread) |thread| {
        thread.join();
        f.thread = null;
    }
}

fn makeIdentities(f: *FakeAgent, blobs: []const []const u8) !void {
    var w: wire.Writer = .init(&f.identities);
    try w.byte(@backingInt(agent.Id.identities_answer));
    try w.uint32(@intCast(blobs.len));
    for (blobs) |blob| {
        try w.string(blob);
        try w.string("an agent comment");
    }
    f.identities_len = w.written().len;
}

fn makeSignReply(f: *FakeAgent, algorithm: []const u8, raw_len: usize) !void {
    var inner_storage: [256]u8 = undefined;
    var inner: wire.Writer = .init(&inner_storage);
    try inner.string(algorithm);
    var raw: [64]u8 = undefined;
    @memset(&raw, 0x5a);
    try inner.string(raw[0..raw_len]);
    var w: wire.Writer = .init(&f.sign_reply);
    try w.byte(@backingInt(agent.Id.sign_response));
    try w.string(inner.written());
    f.sign_reply_len = w.written().len;
}

test "an agent with two keys signs only with the explicitly requested identity" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var first_storage: [64]u8 = undefined;
    var second_storage: [64]u8 = undefined;
    const first_blob = try ed25519Blob(&first_storage, 0x31);
    const second_blob = try ed25519Blob(&second_storage, 0x32);
    var fake: FakeAgent = .{};
    try makeIdentities(&fake, &.{ first_blob, second_blob });
    try makeSignReply(&fake, "ssh-ed25519", 64);
    try startFake(&tmp, "agent.sock", &fake);
    defer joinFake(&fake);

    var second_fp: [43]u8 = undefined;
    const wanted = agent.fingerprintBlob(second_blob, &second_fp);
    const printed = try std.fmt.allocPrint(
        testing.allocator,
        "{s}{s}",
        .{ agent.fingerprint_prefix, wanted },
    );
    defer testing.allocator.free(printed);

    const client = try ssh.AgentClient.create(testing.allocator);
    defer ssh.AgentClient.destroy(client, testing.allocator);
    const deadline = ssh.Deadline.fromNow(testing.io, 5000);
    try ssh.AgentClient.connect(client, testing.io, std.mem.sliceTo(fake.path[0..fake.path.len], 0), deadline);
    const selected = try ssh.AgentClient.selectIdentity(client, printed);
    try testing.expectEqualSlices(u8, second_blob, selected.key_blob);
    try testing.expectEqualSlices(u8, second_blob, client.publicBlob().?);

    var signature_storage: [256]u8 = undefined;
    const message = "the bytes RFC 4252 section 7 covers";
    const signature = try ssh.AgentClient.sign(client, message, &signature_storage);
    try agent.validateSignatureBlob(signature);

    var r: wire.Reader = .init(fake.captured[0..fake.captured_len]);
    try testing.expectEqual(@backingInt(agent.Id.sign_request), try r.byte());
    try testing.expectEqualSlices(u8, second_blob, try r.string());
    try testing.expectEqualStrings(message, try r.string());
}

test "a malformed agent signature reply fails through the client" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var blob_storage: [64]u8 = undefined;
    const blob = try ed25519Blob(&blob_storage, 0x33);
    var fake: FakeAgent = .{};
    try makeIdentities(&fake, &.{blob});
    try makeSignReply(&fake, "ssh-rsa", 64);
    try startFake(&tmp, "bad-signature.sock", &fake);
    defer joinFake(&fake);

    var encoded: [43]u8 = undefined;
    const printed = try std.fmt.allocPrint(testing.allocator, "{s}{s}", .{
        agent.fingerprint_prefix,
        agent.fingerprintBlob(blob, &encoded),
    });
    defer testing.allocator.free(printed);
    const client = try ssh.AgentClient.create(testing.allocator);
    defer ssh.AgentClient.destroy(client, testing.allocator);
    try ssh.AgentClient.connect(client, testing.io, std.mem.sliceTo(fake.path[0..fake.path.len], 0), ssh.Deadline.fromNow(testing.io, 5000));
    _ = try ssh.AgentClient.selectIdentity(client, printed);
    var out: [256]u8 = undefined;
    try testing.expectError(
        error.MalformedSignature,
        ssh.AgentClient.sign(client, "data", &out),
    );
}

test "the deadline is carried from connect into a silent exchange" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var blob_storage: [64]u8 = undefined;
    const blob = try ed25519Blob(&blob_storage, 0x34);
    var fake: FakeAgent = .{ .delay_ms = 500, .replies_to_serve = 1 };
    try makeIdentities(&fake, &.{blob});
    try makeSignReply(&fake, "ssh-ed25519", 64);
    try startFake(&tmp, "slow.sock", &fake);
    defer joinFake(&fake);

    const client = try ssh.AgentClient.create(testing.allocator);
    defer ssh.AgentClient.destroy(client, testing.allocator);
    try ssh.AgentClient.connect(client, testing.io, std.mem.sliceTo(fake.path[0..fake.path.len], 0), ssh.Deadline.fromNow(testing.io, 60));
    try testing.expectError(
        error.DeadlineExceeded,
        ssh.AgentClient.selectIdentity(client, "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"),
    );
}

fn runChild(io: Io, argv: []const []const u8, environ: ?*const std.process.Environ.Map) !void {
    var child = try std.process.spawn(io, .{
        .argv = argv,
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
        .environ_map = environ,
    });
    defer child.kill(io);
    const term = try child.wait(io);
    if (!term.success()) return error.ChildFailed;
}

fn publicBlobFromPub(allocator: std.mem.Allocator, path: []const u8, out: *[64]u8) ![]const u8 {
    const text = try std.Io.Dir.cwd().readFileAlloc(testing.io, path, allocator, .limited(8192));
    defer allocator.free(text);
    var fields = std.mem.tokenizeAny(u8, text, " \t\r\n");
    _ = fields.next() orelse return error.BadPublicKey;
    const encoded = fields.next() orelse return error.BadPublicKey;
    const decoder = std.base64.standard.Decoder;
    const len = try decoder.calcSizeForSlice(encoded);
    if (len > out.len) return error.BadPublicKey;
    try decoder.decode(out[0..len], encoded);
    return out[0..len];
}

fn waitForPath(path: []const u8) !void {
    for (0..200) |_| {
        std.Io.Dir.cwd().access(testing.io, path, .{}) catch {
            testing.io.sleep(.fromMilliseconds(10), .awake) catch {};
            continue;
        };
        return;
    }
    return error.AgentSocketMissing;
}

test "a real ssh-agent with two loaded keys signs with the requested fingerprint" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const socket_rel = try std.fs.path.join(testing.allocator, &.{ ".zig-cache/tmp", &tmp.sub_path, "agent.sock" });
    defer testing.allocator.free(socket_rel);
    const key_a = try std.fs.path.join(testing.allocator, &.{ ".zig-cache/tmp", &tmp.sub_path, "a" });
    defer testing.allocator.free(key_a);
    const key_b = try std.fs.path.join(testing.allocator, &.{ ".zig-cache/tmp", &tmp.sub_path, "b" });
    defer testing.allocator.free(key_b);

    try runChild(testing.io, &.{ "ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", key_a }, null);
    try runChild(testing.io, &.{ "ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", key_b }, null);
    try std.Io.Dir.cwd().setFilePermissions(testing.io, key_a, std.Io.File.Permissions.fromMode(0o600), .{});
    try std.Io.Dir.cwd().setFilePermissions(testing.io, key_b, std.Io.File.Permissions.fromMode(0o600), .{});

    var daemon = try std.process.spawn(testing.io, .{
        .argv = &.{ "ssh-agent", "-D", "-a", socket_rel },
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
    });
    defer daemon.kill(testing.io);
    try waitForPath(socket_rel);

    var environ = std.process.Environ.Map.init(testing.allocator);
    defer environ.deinit();
    try environ.put("SSH_AUTH_SOCK", socket_rel);
    try runChild(testing.io, &.{ "ssh-add", key_a }, &environ);
    try runChild(testing.io, &.{ "ssh-add", key_b }, &environ);

    var blob_a_storage: [64]u8 = undefined;
    var blob_b_storage: [64]u8 = undefined;
    const pub_a = try std.fmt.allocPrint(testing.allocator, "{s}.pub", .{key_a});
    defer testing.allocator.free(pub_a);
    const pub_b = try std.fmt.allocPrint(testing.allocator, "{s}.pub", .{key_b});
    defer testing.allocator.free(pub_b);
    const blob_a = try publicBlobFromPub(testing.allocator, pub_a, &blob_a_storage);
    const blob_b = try publicBlobFromPub(testing.allocator, pub_b, &blob_b_storage);

    var encoded: [43]u8 = undefined;
    const printed = try std.fmt.allocPrint(testing.allocator, "{s}{s}", .{
        agent.fingerprint_prefix,
        agent.fingerprintBlob(blob_b, &encoded),
    });
    defer testing.allocator.free(printed);

    const client = try ssh.AgentClient.create(testing.allocator);
    defer ssh.AgentClient.destroy(client, testing.allocator);
    const deadline = ssh.Deadline.fromNow(testing.io, 10_000);
    try ssh.AgentClient.connect(client, testing.io, socket_rel, deadline);
    const chosen = try ssh.AgentClient.selectIdentity(client, printed);
    try testing.expectEqualSlices(u8, blob_b, chosen.key_blob);

    var out: [256]u8 = undefined;
    const message = "one explicit identity";
    const signature = try ssh.AgentClient.sign(client, message, &out);
    try agent.validateSignatureBlob(signature);
    var r: wire.Reader = .init(signature);
    _ = try r.string();
    const raw = try r.string();
    const parsed = std.crypto.sign.Ed25519.Signature.fromBytes(raw[0..64].*);
    const key_b_pub = try std.crypto.sign.Ed25519.PublicKey.fromBytes(blob_b[19..51].*);
    const key_a_pub = try std.crypto.sign.Ed25519.PublicKey.fromBytes(blob_a[19..51].*);
    try std.crypto.sign.Ed25519.Signature.verify(parsed, message, key_b_pub);
    try testing.expectError(
        error.SignatureVerificationFailed,
        std.crypto.sign.Ed25519.Signature.verify(parsed, message, key_a_pub),
    );
}
