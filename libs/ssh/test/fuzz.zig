//! Packets, keys and host files against plain models of them, on Zig's
//! coverage-guided fuzzer. `zig build fuzz` runs each target once over its
//! seeds.
const std = @import("std");
const ssh = @import("ssh");
const Protocol = ssh.Protocol;
const Smith = std.testing.Smith;
const testing = std.testing;
const gpa = testing.allocator;

const Role = enum { client, server };

/// A client and a server after their handshake, with all they own inside, so
/// that a copy back to the same place undoes what a run did.
const Pair = struct {
    client_random: std.Random.DefaultPrng,
    server_random: std.Random.DefaultPrng,
    heap: [256 * 1024]u8,
    fixed: std.heap.FixedBufferAllocator,
    client: ssh.SshzClient,
    server: ssh.SshzServer,

    fn connect(pair: *Pair) !void {
        pair.client_random = .init(1);
        pair.server_random = .init(2);
        pair.fixed = .init(&pair.heap);
        const allocator = pair.fixed.allocator();
        pair.client = try .init(pair.client_random.random(), "user", allocator);
        pair.server = try .init(pair.server_random.random(), ssh.testkey_valid, allocator);
        var to_server: Pipe = .{};
        var to_client: Pipe = .{};
        var connected = false;
        for (0..1000) |_| {
            const moved = try step(.client, pair, &to_client, &to_server, &connected);
            if (!try step(.server, pair, &to_server, &to_client, &connected) and !moved) {
                return if (connected) {} else error.NotConnected;
            }
        }
        return error.NeverIdle;
    }

    /// One event of one side; false when it waits for bytes that are not there.
    fn step(comptime role: Role, pair: *Pair, in: *Pipe, out: *Pipe, connected: *bool) !bool {
        const side = if (role == .client) &pair.client else &pair.server;
        const wanted = switch (try side.getNextEvent()) {
            .ReadyToProduce => {
                const bytes = try side.peek(Protocol.MaxSSHPacket);
                out.put(bytes);
                try side.consumed(bytes.len);
                return true;
            },
            .ReadyToConsumeAndProduce => |both| wanted: {
                const bytes = try side.peek(Protocol.MaxSSHPacket);
                out.put(bytes);
                try side.consumed(bytes.len);
                break :wanted both.consume;
            },
            .ReadyToConsume => |count| count,
            .Event => |event| {
                switch (role) {
                    .client => switch (event) {
                        .CheckHostKey => try side.acceptHostKey(),
                        .GetAuthPassphrase => {
                            try side.session.setAuthPassphrase("secret");
                            try side.clearEvent(event);
                        },
                        .Connected => {
                            connected.* = true;
                            try side.clearEvent(event);
                        },
                        else => try side.clearEvent(event),
                    },
                    .server => switch (event) {
                        .UserAuth => {
                            try side.grantAccess(true);
                            try side.clearEvent(event);
                        },
                        .ChannelOpenRequest => |request| try side.acceptChannelOpen(request.channel),
                        .PtyRequest => |request| try side.acceptPtyRequest(request.channel),
                        else => try side.clearEvent(event),
                    },
                }
                return true;
            },
        };
        const bytes = in.take(wanted);
        if (bytes.len == 0) return false;
        try side.write(bytes);
        return true;
    }
};

const Pipe = struct {
    bytes: [64 * 1024]u8 = undefined,
    start: usize = 0,
    end: usize = 0,

    fn put(pipe: *Pipe, bytes: []const u8) void {
        @memcpy(pipe.bytes[pipe.end..][0..bytes.len], bytes);
        pipe.end += bytes.len;
    }

    fn take(pipe: *Pipe, most: usize) []const u8 {
        const from = pipe.start;
        pipe.start += @min(most, pipe.end - pipe.start);
        return pipe.bytes[from..pipe.start];
    }
};

/// The pair right after its handshake, and the one that runs use.
var fresh: Pair = undefined;
var pair_in_use: Pair = undefined;
var connected_once = false;

fn connectedPair() !*Pair {
    if (!connected_once) {
        try pair_in_use.connect();
        fresh = pair_in_use;
        connected_once = true;
    }
    pair_in_use = fresh;
    return &pair_in_use;
}

const words = [_][]const u8{ "", "TERM", "localhost", "HUP", "ls -l", "sftp", "\x01\x00\x00\x00\x03\x00", "a\x00b", "\xff", "none", "password", "ssh-connection" };
const numbers = [_]u32{ 0, 1, 2, 22, 80, 1024, 32768, 32768, 65536, 0x10_0000, 0x7fff_ffff, 0xffff_ffff };

/// Messages and their fields: a channel `c`, a number `u`, a byte `b`, a
/// string `s`, long data `d`, and the text after `=` as a string.
const shapes = [_]struct { Protocol.MsgId, []const u8 }{
    .{ .SSH_MSG_CHANNEL_DATA, "c d" },
    .{ .SSH_MSG_CHANNEL_EXTENDED_DATA, "c u d" },
    .{ .SSH_MSG_CHANNEL_WINDOW_ADJUST, "c u" },
    .{ .SSH_MSG_CHANNEL_EOF, "c" },
    .{ .SSH_MSG_CHANNEL_CLOSE, "c" },
    .{ .SSH_MSG_CHANNEL_SUCCESS, "c" },
    .{ .SSH_MSG_CHANNEL_FAILURE, "c" },
    .{ .SSH_MSG_CHANNEL_OPEN, "=session u u u" },
    .{ .SSH_MSG_CHANNEL_OPEN, "=direct-tcpip u u u s u s u" },
    .{ .SSH_MSG_CHANNEL_OPEN, "=forwarded-tcpip u u u s u s u" },
    .{ .SSH_MSG_CHANNEL_OPEN, "=auth-agent@openssh.com u u u" },
    .{ .SSH_MSG_CHANNEL_OPEN_CONFIRMATION, "c u u u" },
    .{ .SSH_MSG_CHANNEL_OPEN_FAILURE, "c u s s" },
    .{ .SSH_MSG_CHANNEL_REQUEST, "c =shell b" },
    .{ .SSH_MSG_CHANNEL_REQUEST, "c =exec b s" },
    .{ .SSH_MSG_CHANNEL_REQUEST, "c =subsystem b s" },
    .{ .SSH_MSG_CHANNEL_REQUEST, "c =env b s s" },
    .{ .SSH_MSG_CHANNEL_REQUEST, "c =pty-req b s u u u u s" },
    .{ .SSH_MSG_CHANNEL_REQUEST, "c =window-change b u u u u" },
    .{ .SSH_MSG_CHANNEL_REQUEST, "c =signal b s" },
    .{ .SSH_MSG_CHANNEL_REQUEST, "c =exit-status b u" },
    .{ .SSH_MSG_CHANNEL_REQUEST, "c =exit-signal b s b s s" },
    .{ .SSH_MSG_CHANNEL_REQUEST, "c =auth-agent-req@openssh.com b" },
    .{ .SSH_MSG_CHANNEL_REQUEST, "c s b" },
    .{ .SSH_MSG_GLOBAL_REQUEST, "=tcpip-forward b s u" },
    .{ .SSH_MSG_GLOBAL_REQUEST, "=cancel-tcpip-forward b s u" },
    .{ .SSH_MSG_GLOBAL_REQUEST, "=keepalive@openssh.com b" },
    .{ .SSH_MSG_REQUEST_SUCCESS, "" },
    .{ .SSH_MSG_REQUEST_SUCCESS, "u" },
    .{ .SSH_MSG_REQUEST_FAILURE, "" },
    .{ .SSH_MSG_IGNORE, "d" },
    .{ .SSH_MSG_DEBUG, "b s s" },
    .{ .SSH_MSG_UNIMPLEMENTED, "u" },
    .{ .SSH_MSG_DISCONNECT, "u s s" },
    .{ .SSH_MSG_SERVICE_REQUEST, "s" },
    .{ .SSH_MSG_USERAUTH_REQUEST, "s s s b s" },
    .{ .SSH_MSG_USERAUTH_BANNER, "s s" },
    .{ .SSH_MSG_KEXINIT, "u u u u s s s s s s s s s s b u" },
    .{ .SSH_MSG_NEWKEYS, "" },
};

/// A message of a known shape, and at times one that is a little off.
fn message(arena: std.mem.Allocator, smith: *Smith) ![]const u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    const w = &out.writer;
    const kind, const shape = shapes[smith.index(shapes.len)];
    try w.writeByte(@backingInt(kind));
    var fields = std.mem.tokenizeScalar(u8, shape, ' ');
    while (fields.next()) |field| switch (field[0]) {
        'c' => try w.writeInt(u32, if (smith.valueRangeAtMost(u8, 0, 7) == 7) smith.valueRangeAtMost(u32, 1, 5) else 0, .big),
        'u' => try w.writeInt(u32, numbers[smith.index(numbers.len)], .big),
        'b' => try w.writeByte(smith.valueRangeAtMost(u8, 0, 2)),
        'd' => {
            const count: u32 = smith.valueRangeAtMost(u16, 0, 3000);
            try w.writeInt(u32, count, .big);
            try w.splatByteAll('x', count);
        },
        '=', 's' => {
            const text = if (field[0] == '=') field[1..] else words[smith.index(words.len)];
            try w.writeInt(u32, @intCast(text.len), .big);
            try w.writeAll(text);
        },
        else => unreachable,
    };
    const bytes = out.written();
    switch (smith.valueRangeAtMost(u8, 0, 15)) {
        13 => return bytes[0..smith.index(bytes.len + 1)],
        14 => bytes[smith.index(bytes.len)] = smith.value(u8),
        15 => {
            try w.writeByte(smith.value(u8));
            return out.written();
        },
        else => {},
    }
    return bytes;
}

/// Feeds the stream to one side and writes down all that comes of it. Pieces
/// says how many bytes each write has at most.
fn run(comptime role: Role, pair: *Pair, stream: []const u8, pieces: ?[]const u8, log: *std.Io.Writer) !void {
    const side = if (role == .client) &pair.client else &pair.server;
    var at: usize = 0;
    var round: usize = 0;
    while (true) : (round += 1) {
        try testing.expect(round < 100_000);
        const event = side.getNextEvent() catch |err| {
            try log.print("error {t}\n", .{err});
            if (side.terminated) try testing.expectError(error.SessionTerminated, side.write("x"));
            return;
        };
        const wanted = switch (event) {
            .ReadyToProduce => {
                try drain(side, log);
                continue;
            },
            .ReadyToConsumeAndProduce => {
                try drain(side, log);
                continue;
            },
            .ReadyToConsume => |count| count,
            .Event => |code| {
                try log.print("{any}\n", .{code});
                if (code == .EndSession) return;
                answer(role, side, code) catch |err| {
                    try log.print("answer {t}\n", .{err});
                    return;
                };
                continue;
            },
        };
        try testing.expect(wanted > 0 and wanted <= Protocol.MaxSSHPacket);
        if (at == stream.len) return;
        const most = if (pieces) |sizes| @as(usize, sizes[round % sizes.len]) + 1 else wanted;
        const next = stream[at..][0..@min(wanted, most, stream.len - at)];
        at += next.len;
        side.write(next) catch |err| {
            try log.print("write {t}\n", .{err});
            return;
        };
    }
}

fn drain(side: anytype, log: *std.Io.Writer) !void {
    const bytes = try side.peek(Protocol.MaxSSHPacket);
    try log.print("sends {d} {x}\n", .{ bytes.len, std.hash.Wyhash.hash(0, bytes) });
    try side.consumed(bytes.len);
}

fn answer(comptime role: Role, side: anytype, code: anytype) !void {
    if (role == .server) switch (code) {
        .UserAuth => try side.grantAccess(false),
        .ChannelOpenRequest => |request| return side.acceptChannelOpen(request.channel),
        .PtyRequest => |request| return side.acceptPtyRequest(request.channel),
        .TcpipForward => return side.acceptTcpipForward(2222),
        .CancelTcpipForward => return side.acceptCancelTcpipForward(),
        else => {},
    };
    if (role == .client) switch (code) {
        .CheckHostKey => return side.acceptHostKey(),
        .ChannelOpenRequest => |request| return side.acceptChannelOpen(request.channel),
        else => {},
    };
    return side.clearEvent(code);
}

fn packets(comptime role: Role) fn (void, *Smith) anyerror!void {
    return struct {
        fn target(_: void, smith: *Smith) !void {
            var arena_state: std.heap.ArenaAllocator = .init(gpa);
            defer arena_state.deinit();
            const arena = arena_state.allocator();
            const pair = try connectedPair();
            var keys = if (role == .client) pair.server.session.keydata.s2c else pair.client.session.keydata.c2s;
            var prng: std.Random.DefaultPrng = .init(3);
            var random = prng.random();
            var stream: std.ArrayList(u8) = .empty;
            for (0..smith.valueRangeAtMost(u8, 1, 5)) |_| {
                var buffer: [Protocol.MaxSSHPacket]u8 = undefined;
                try stream.appendSlice(arena, try Protocol.wrapPayload(&random, true, &keys, try message(arena, smith), &buffer));
            }
            // At times one bit is wrong.
            if (smith.valueRangeAtMost(u8, 0, 7) == 7) stream.items[smith.index(stream.items.len)] ^= @as(u8, 1) << smith.value(u3);
            var pieces: [4]u8 = undefined;
            for (&pieces) |*size| size.* = smith.value(u8) >> smith.value(u3);

            var whole: std.Io.Writer.Allocating = .init(arena);
            try run(role, pair, stream.items, null, &whole.writer);
            var parts: std.Io.Writer.Allocating = .init(arena);
            try run(role, try connectedPair(), stream.items, &pieces, &parts.writer);
            try testing.expectEqualStrings(whole.written(), parts.written());
        }
    }.target;
}

test "a client takes a stream of packets the same whole and in pieces" {
    try testing.fuzz({}, packets(.client), .{});
}

test "a server takes a stream of packets the same whole and in pieces" {
    try testing.fuzz({}, packets(.server), .{});
}

/// An Ed25519 key from a seed, as the 96 bytes of its two halves.
fn keyPair(smith: *Smith) !std.crypto.sign.Ed25519.KeyPair {
    return .generateDeterministic(@splat(smith.valueRangeAtMost(u8, 1, 4)));
}

/// A private key file as `ssh-keygen` writes it, without a passphrase: the
/// key derivation is slow on purpose, and would leave few inputs.
fn keyFile(arena: std.mem.Allocator, smith: *Smith, pair: std.crypto.sign.Ed25519.KeyPair, comment: []const u8, damage: bool) ![]const u8 {
    const public = pair.public_key.toBytes();
    var blob_buffer: [64]u8 = undefined;
    var blob: ssh.agent_wire.Writer = .init(&blob_buffer);
    try blob.string("ssh-ed25519");
    try blob.string(&public);

    var secret_buffer: [1024]u8 = undefined;
    var secret: ssh.agent_wire.Writer = .init(&secret_buffer);
    const check = smith.value(u32);
    try secret.uint32(check);
    try secret.uint32(check);
    try secret.bytes(blob.written());
    try secret.string(&pair.secret_key.toBytes());
    try secret.string(comment);
    var pad: u8 = 1;
    while (secret.at % 8 != 0) : (pad += 1) try secret.byte(pad);

    var buffer: [2048]u8 = undefined;
    var file: ssh.agent_wire.Writer = .init(&buffer);
    try file.bytes("openssh-key-v1\x00");
    try file.string("none");
    try file.string("none");
    try file.string("");
    try file.uint32(1);
    try file.string(blob.written());
    try file.string(secret.written());
    var bytes = file.written();
    if (damage) switch (smith.valueRangeAtMost(u8, 0, 2)) {
        0 => bytes = bytes[0..smith.index(bytes.len)],
        1 => {
            try file.byte(smith.value(u8));
            bytes = file.written();
        },
        else => bytes[smith.index(bytes.len)] ^= @as(u8, 1) << smith.value(u3),
    };

    var text_buffer: [4096]u8 = undefined;
    const encoded = std.base64.standard.Encoder.encode(&text_buffer, bytes);
    var out: std.Io.Writer.Allocating = .init(arena);
    const end = if (smith.value(bool)) "\n" else "\r\n";
    const width: usize = smith.valueRangeAtMost(u8, 1, 80);
    try out.writer.print("-----BEGIN OPENSSH PRIVATE KEY-----{s}", .{end});
    var lines = std.mem.window(u8, encoded, width, width);
    while (lines.next()) |line| try out.writer.print("{s}{s}", .{ line, end });
    try out.writer.print("-----END OPENSSH PRIVATE KEY-----{s}", .{end});
    return out.written();
}

fn keyFiles(_: void, smith: *Smith) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const pair = try keyPair(smith);
    var comment_buffer: [300]u8 = @splat('c');
    const comment = comment_buffer[0..smith.valueRangeAtMost(u16, 0, comment_buffer.len)];
    const damaged = smith.valueRangeAtMost(u8, 0, 1) == 1;
    const text = try keyFile(arena, smith, pair, comment, damaged);

    var key: ssh.openssh_key.PrivateKey = undefined;
    const parsed = ssh.openssh_key.parse(&key, gpa, text, null);
    // The session has a reader of its own for the same files.
    var prng: std.Random.DefaultPrng = .init(3);
    const other = ssh.SshzServer.init(prng.random(), text, gpa);
    if (other) |server| {
        var session = server;
        session.deinit();
        try parsed;
    } else |err| if (!damaged) return err;
    parsed catch |err| {
        if (!damaged) return err;
        return;
    };
    defer key.deinit();
    // Whatever was damaged, a key that is read is one whose halves belong
    // together. Only its comment can have changed.
    if (!damaged) try testing.expect(std.mem.startsWith(u8, comment, key.comment()));
    try testing.expectEqualStrings("ssh-ed25519", key.algorithmName());
    const public = try ssh.Key.parsePublicKeyBlob(key.publicBlob());
    try testing.expectEqualSlices(u8, &pair.public_key.toBytes(), &public.Ed25519);
    var signature: [ssh.openssh_key.max_signature_bytes]u8 = undefined;
    try ssh.Key.verifySignature(public, try key.sign("text", &signature), "text");
}

/// A public key's wire form that parses is the only one it has.
fn keyBlobs(_: void, smith: *Smith) !void {
    var buffer: [1024]u8 = undefined;
    var w: ssh.agent_wire.Writer = .init(&buffer);
    switch (smith.valueRangeAtMost(u8, 0, 3)) {
        0 => {
            try w.string("ssh-ed25519");
            try w.string(&(try keyPair(smith)).public_key.toBytes());
        },
        inline 1, 2 => |which| {
            const Scheme = if (which == 1) ssh.Key.EcdsaP256 else ssh.Key.EcdsaP384;
            const pair = try Scheme.KeyPair.generateDeterministic(@splat(smith.valueRangeAtMost(u8, 1, 4)));
            const curve = if (which == 1) "nistp256" else "nistp384";
            try w.string("ecdsa-sha2-" ++ curve);
            try w.string(curve);
            try w.string(&pair.public_key.toUncompressedSec1());
        },
        else => {
            const modulus: [256]u8 = @splat(smith.value(u8) | 0x81);
            try w.string("ssh-rsa");
            try w.mpint(&.{ 1, 0, 1 });
            try w.mpint(&modulus);
        },
    }
    var blob: []u8 = w.written();
    if (smith.value(bool)) blob[smith.index(blob.len)] = smith.value(u8);
    if (smith.valueRangeAtMost(u8, 0, 7) == 7) blob = blob[0..smith.index(blob.len)];
    const key = ssh.Key.parsePublicKeyBlob(blob) catch return;
    var written: ssh.Key.Blob = .{};
    try testing.expectEqualSlices(u8, blob, try ssh.Key.writePublicKeyBlob(key, &written));
    // The host file's reader knows it too, by the same name.
    var reader: ssh.agent_wire.Reader = .init(blob);
    try testing.expectEqualStrings(try reader.string(), try ssh.known_hosts.keyType(blob));
}

const Line = struct { marker: enum { none, revoked, authority }, patterns: []const []const u8, key: u8 };

fn matches(pattern: []const u8, name: []const u8) bool {
    if (pattern.len == 0) return name.len == 0;
    if (pattern[0] == '*') return matches(pattern[1..], name) or (name.len > 0 and matches(pattern, name[1..]));
    if (name.len == 0) return false;
    return (pattern[0] == '?' or std.ascii.toLower(pattern[0]) == std.ascii.toLower(name[0])) and matches(pattern[1..], name[1..]);
}

fn hostFiles(_: void, smith: *Smith) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const patterns = [_][]const u8{ "a", "b", "A.b", "[a]:2222", "[a.b]:2222", "*", "?", "*.b", "!a", "[*]:2222", "a*b", "*a*", "!*.b", "*]:2222", "a?b" };
    var blobs: [3][51]u8 = undefined;
    for (&blobs, 1..) |*blob, seed| {
        var w: ssh.agent_wire.Writer = .init(blob);
        try w.string("ssh-ed25519");
        const pair: std.crypto.sign.Ed25519.KeyPair = try .generateDeterministic(@splat(@intCast(seed)));
        try w.string(&pair.public_key.toBytes());
    }
    var lines: std.ArrayList(Line) = .empty;
    var text: std.Io.Writer.Allocating = .init(arena);
    var plain = true;
    for (0..smith.valueRangeAtMost(u8, 0, 4)) |_| {
        switch (smith.valueRangeAtMost(u8, 0, 7)) {
            6 => try text.writer.writeAll("# a remark\n"),
            7 => try text.writer.writeAll(" \t\r\n"),
            else => {},
        }
        const count = smith.valueRangeAtMost(u8, 1, 3);
        const chosen = try arena.alloc([]const u8, count);
        for (chosen) |*pattern| {
            pattern.* = patterns[smith.index(patterns.len)];
            plain = plain and std.mem.indexOfAny(u8, pattern.*, "*?!") == null;
        }
        const line: Line = .{
            .marker = switch (smith.valueRangeAtMost(u8, 0, 15)) {
                13, 14 => .revoked,
                15 => .authority,
                else => .none,
            },
            .patterns = chosen,
            .key = smith.valueRangeAtMost(u8, 0, 1),
        };
        plain = plain and line.marker == .none;
        try lines.append(arena, line);
        switch (line.marker) {
            .none => {},
            .revoked => try text.writer.writeAll("@revoked "),
            .authority => try text.writer.writeAll("@cert-authority\t"),
        }
        try text.writer.print("{s}", .{try std.mem.join(arena, ",", chosen)});
        const space = if (smith.value(bool)) " " else " \t ";
        try text.writer.print("{s}ssh-ed25519{s}{b64}", .{ space, space, &blobs[line.key] });
        if (smith.value(bool)) try text.writer.writeAll(" who@where and more");
        try text.writer.writeAll(if (smith.value(bool)) "\n" else "\r\n");
    }
    const hosts = [_][]const u8{ "a", "b", "a.b", "A.B", "c" };
    const host = hosts[smith.index(hosts.len)];
    const port: u16 = if (smith.value(bool)) 22 else 2222;
    const name = if (port == 22) host else try std.fmt.allocPrint(arena, "[{s}]:{d}", .{ host, port });
    const presented = &blobs[smith.valueRangeAtMost(u8, 0, 2)];
    errdefer std.debug.print("{s} for {s}\n", .{ text.written(), name });

    const Decision = enum { revoked, trusted, changed, unknown };
    var want: Decision = .unknown;
    var refused = false;
    for (lines.items) |line| {
        if (line.marker == .authority) refused = true;
        const hit = for (line.patterns) |pattern| {
            if (pattern[0] != '!' and matches(pattern, name)) break true;
        } else false;
        const denied = for (line.patterns) |pattern| {
            if (pattern[0] == '!' and matches(pattern[1..], name)) break true;
        } else false;
        if (!hit or denied) continue;
        const same = std.mem.eql(u8, &blobs[line.key], presented);
        const says: Decision = if (line.marker == .revoked) (if (same) .revoked else continue) else if (same) .trusted else .changed;
        if (@intFromEnum(says) < @intFromEnum(want)) want = says;
    }
    const known = ssh.xsh_trust.KnownHosts.parse(text.written()) catch |err| {
        try testing.expect(refused);
        return testing.expectEqual(error.CertificateAuthority, err);
    };
    try testing.expect(!refused);
    try testing.expectEqualStrings(@tagName(want), @tagName(try known.judge(host, port, presented)));

    // The other reader knows neither markers nor wildcards, and refuses them.
    var endpoint_buffer: [64]u8 = undefined;
    const endpoint = try ssh.known_hosts.formatEndpoint(&endpoint_buffer, host, port);
    const found = ssh.known_hosts.checkContents(text.written(), endpoint, presented) catch |err| {
        errdefer std.debug.print("{t}\n", .{err});
        return testing.expect(!plain);
    };
    try testing.expect(plain);
    try testing.expectEqualStrings(if (want == .trusted) "match" else @tagName(want), @tagName(found));
}

test "a key file reads back, and a damaged one never gives another key" {
    try testing.fuzz({}, keyFiles, .{});
}

test "a public key that parses is written back as it was" {
    try testing.fuzz({}, keyBlobs, .{});
}

test "a host file decides as its lines say" {
    try testing.fuzz({}, hostFiles, .{});
}
