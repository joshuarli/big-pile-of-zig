//! TLS 1.3 interop with the owned Python Rustls peer. RFC 8446 §4.1,
//! §4.2.8.2, §4.4.2–§4.4.4, §5, §6.2; RFC 7301 §3.2.
const std = @import("std");
const heap = std.heap;
const mem = std.mem;
const Io = std.Io;
const testing = std.testing;
const Child = std.process.Child;
const Allocator = mem.Allocator;
const IpAddress = Io.net.IpAddress;
const Stream = Io.net.Stream;
const Server = Io.net.Server;

const backend = @import("crypto");
const entropy = backend.entropy;
const fixtures = @import("fixtures");
const tls = @import("root.zig");

const host = "127.0.0.1";
const alpn_protocol = "http/1.1";
const response = "HTTP/1.0 200 OK\r\nContent-Length: 5\r\n\r\nhello";
const cert_path = "tests/fixtures/rustls-server.crt";
const key_path = "tests/fixtures/rustls-server.key";
const peer_path = "src/rustls_peer.py";
const server_cert_der: []const u8 = &fixtures.server_ecdsa_cert_der;
const server_scalar: []const u8 = &fixtures.server_ecdsa_scalar;
const client_cert_path = "tests/fixtures/rustls-client.crt";
const client_key_path = "tests/fixtures/rustls-client.key";
const client_cert_der: []const u8 = &fixtures.client_ecdsa_cert_der;
const client_scalar: []const u8 = &fixtures.client_ecdsa_scalar;

fn rustlsSuiteName(suite: tls.CipherSuite) []const u8 {
    return switch (suite) {
        .aes_128_gcm_sha256 => "TLS_AES_128_GCM_SHA256",
        .aes_256_gcm_sha384 => "TLS_AES_256_GCM_SHA384",
        .chacha20_poly1305_sha256 => "TLS_CHACHA20_POLY1305_SHA256",
    };
}

const Suite = struct {
    rustls_name: []const u8,
    tls_suite: tls.CipherSuite,
};

const suites = blk: {
    const advertised = tls.capabilities.cipher_suites;
    var selected: [advertised.len]Suite = undefined;
    for (advertised, 0..) |suite, i| selected[i] = .{
        .rustls_name = rustlsSuiteName(suite),
        .tls_suite = suite,
    };
    break :blk selected;
};

const Group = struct {
    rustls_name: []const u8,
    tls_group: tls.kex.NamedGroup,
};

const p384_group: Group = .{ .rustls_name = "secp384r1", .tls_group = .secp384r1 };
const hybrid_group: Group = .{ .rustls_name = "X25519MLKEM768", .tls_group = .x25519_mlkem768 };

const Listener = struct {
    server: Server,
    port: u16,

    fn init() !Listener {
        const addr: IpAddress = try .parse(host, 0);
        const server = try addr.listen(testing.io, .{ .reuse_address = true });
        return .{ .server = server, .port = server.socket.address.getPort() };
    }

    fn cancel(listener: *const Listener) void {
        const addr: IpAddress = .{ .ip4 = .loopback(listener.port) };
        const stream = addr.connect(testing.io, .{ .mode = .stream }) catch return;
        stream.close(testing.io);
    }

    fn deinit(listener: *Listener) void {
        listener.server.deinit(testing.io);
        listener.* = undefined;
    }
};

fn python(arena: Allocator) ![]const u8 {
    return testing.environ.getAlloc(arena, "TLS_INTEROP_PYTHON") catch |err| switch (err) {
        error.EnvironmentVariableMissing => "python3.15",
        else => return err,
    };
}

fn spawnPeer(argv: []const []const u8, stdin: std.process.SpawnOptions.StdIo, stdout: std.process.SpawnOptions.StdIo, stderr: std.process.SpawnOptions.StdIo) !Child {
    return std.process.spawn(testing.io, .{
        .argv = argv,
        .stdin = stdin,
        .stdout = stdout,
        .stderr = stderr,
    });
}

fn startServerPeer(arena: Allocator, port: u16, suite: []const u8, group: ?[]const u8, require_cert: bool) !Child {
    const port_text = try arena.print("{d}", .{port});
    var argc: usize = 0;
    var argv_storage: [16][]const u8 = undefined;
    argv_storage[argc] = try python(arena);
    argc += 1;
    argv_storage[argc] = peer_path;
    argc += 1;
    argv_storage[argc] = "server";
    argc += 1;
    argv_storage[argc] = port_text;
    argc += 1;
    argv_storage[argc] = "--cert";
    argc += 1;
    argv_storage[argc] = cert_path;
    argc += 1;
    argv_storage[argc] = "--key";
    argc += 1;
    argv_storage[argc] = key_path;
    argc += 1;
    argv_storage[argc] = "--suite";
    argc += 1;
    argv_storage[argc] = suite;
    argc += 1;
    argv_storage[argc] = "--alpn";
    argc += 1;
    argv_storage[argc] = alpn_protocol;
    argc += 1;
    if (group) |name| {
        argv_storage[argc] = "--group";
        argc += 1;
        argv_storage[argc] = name;
        argc += 1;
    }
    if (require_cert) {
        argv_storage[argc] = "--require-cert";
        argc += 1;
        argv_storage[argc] = "--client-ca";
        argc += 1;
        argv_storage[argc] = client_cert_path;
        argc += 1;
    }
    return spawnPeer(argv_storage[0..argc], .inherit, .ignore, .inherit);
}

fn startClientPeer(arena: Allocator, port: u16, suite: []const u8, group: ?[]const u8, alpn: []const u8, with_cert: bool) !Child {
    const port_text = try arena.print("{d}", .{port});
    var argc: usize = 0;
    var argv_storage: [16][]const u8 = undefined;
    argv_storage[argc] = try python(arena);
    argc += 1;
    argv_storage[argc] = peer_path;
    argc += 1;
    argv_storage[argc] = "client";
    argc += 1;
    argv_storage[argc] = port_text;
    argc += 1;
    argv_storage[argc] = "--suite";
    argc += 1;
    argv_storage[argc] = suite;
    argc += 1;
    argv_storage[argc] = "--alpn";
    argc += 1;
    argv_storage[argc] = alpn;
    argc += 1;
    if (group) |name| {
        argv_storage[argc] = "--group";
        argc += 1;
        argv_storage[argc] = name;
        argc += 1;
    }
    if (with_cert) {
        argv_storage[argc] = "--cert";
        argc += 1;
        argv_storage[argc] = client_cert_path;
        argc += 1;
        argv_storage[argc] = "--key";
        argc += 1;
        argv_storage[argc] = client_key_path;
        argc += 1;
    }
    return spawnPeer(argv_storage[0..argc], .inherit, .pipe, .pipe);
}

fn freePort() !u16 {
    const addr: IpAddress = try .parse(host, 0);
    var server = try addr.listen(testing.io, .{ .reuse_address = true });
    defer server.deinit(testing.io);
    return server.socket.address.getPort();
}

fn sleep20ms() void {
    testing.io.sleep(.fromNanoseconds(20 * std.time.ns_per_ms), .awake) catch return;
}

fn connectWithRetry(port: u16) !Stream {
    const addr: IpAddress = try .parse(host, port);
    for (0..100) |_| {
        return addr.connect(testing.io, .{ .mode = .stream }) catch {
            sleep20ms();
            continue;
        };
    }
    return error.ServerNeverCameUp;
}

fn killChild(child: *Child) void {
    child.kill(testing.io);
}

fn exitedZero(term: Child.Term) bool {
    return term == .exited and term.exited == 0;
}

fn keypairsFor(group: ?tls.kex.NamedGroup, kp: tls.x25519.KeyPair) !tls.ClientHandshake.KeyPairs {
    var keypairs: tls.ClientHandshake.KeyPairs = try .init(kp);
    if (group == .secp384r1 or group == .secp384r1_mlkem1024)
        keypairs.useP384(try .generate());
    return keypairs;
}

fn clientHandshake(stream: Stream, group: ?tls.kex.NamedGroup, with_credentials: bool, alert_capture: ?*?tls.alert.Alert) !tls.ClientHandshake {
    const kp: tls.x25519.KeyPair = .generate();
    var random: tls.Random = .empty;
    entropy.fill(&random.data);
    const keypairs = try keypairsFor(group, kp);
    const hybrid = if (group) |selected|
        if (selected.hybridSpec() != null) selected else null
    else
        null;
    const offered = [_]tls.kex.NamedGroup{hybrid orelse .x25519_mlkem768};
    var config: tls.ClientHandshake.Config = .{
        .keypairs = keypairs,
        .host_name = "ztls.server.test",
        .now_sec = 0,
        .random = random,
        .insecure_no_chain_anchor = true,
        .alpn_protocols = &.{alpn_protocol},
    };
    config.hybrid = if (hybrid) |selected| .{
        .supported_groups = &offered,
        .initial_key_share = selected,
    } else .empty;
    var credential_signer: ?tls.signature.PrivateKey = null;
    defer if (credential_signer) |*signer| signer.deinit();
    if (with_credentials) {
        credential_signer = try tls.signature.PrivateKey.fromP256Scalar(client_scalar[0..32]);
        config.credentials = try .init(.init(&.{client_cert_der}), credential_signer.?.signer());
    }

    var out: [4096]u8 = undefined;
    var storage: tls.RecordBuffer.Storage = .empty;
    var rb: tls.RecordBuffer = .init(&storage.buffer);
    var hs: tls.ClientHandshake = .init(config);
    errdefer hs.deinit();
    try tls.io.writeAll(testing.io, stream, try hs.start(&out));
    hs.completeWrite();
    while (!hs.isConnected()) {
        if (try tls.io.fill(testing.io, stream, &rb) == 0) return error.ServerClosed;
        while (try rb.next()) |record| switch (hs.handleRecord(record, &out) catch |err| {
            if (alert_capture) |capture| capture.* = hs.lastPeerAlert();
            return err;
        }) {
            .write => |wire| {
                try tls.io.writeAll(testing.io, stream, wire);
                hs.completeWrite();
            },
            .key_update => |update| {
                if (update.response) |wire| {
                    try tls.io.writeAll(testing.io, stream, wire);
                    hs.completeWrite();
                }
            },
            .application_data, .closed, .new_session_ticket => return error.UnexpectedDuringHandshake,
            .none => {},
        };
    }
    return hs;
}

fn finishClientExchange(hs: *tls.ClientHandshake, stream: Stream) !void {
    var out: [4096]u8 = undefined;
    var storage: tls.RecordBuffer.Storage = .empty;
    var rb: tls.RecordBuffer = .init(&storage.buffer);
    try testing.expectEqualStrings(alpn_protocol, hs.selectedAlpnProtocol().?);
    const request = try hs.sendApplicationData("GET / HTTP/1.0\r\n\r\n", &out);
    try tls.io.writeAll(testing.io, stream, request);
    hs.completeWrite();
    while (true) {
        if (try tls.io.fill(testing.io, stream, &rb) == 0) break;
        while (try rb.next()) |record| switch (try hs.handleRecord(record, &out)) {
            .application_data => |data| if (mem.startsWith(u8, data, "HTTP/1.0 200")) return,
            .write => |wire| {
                try tls.io.writeAll(testing.io, stream, wire);
                hs.completeWrite();
            },
            .key_update => |update| {
                if (update.response) |wire| {
                    try tls.io.writeAll(testing.io, stream, wire);
                    hs.completeWrite();
                }
            },
            .new_session_ticket, .none => {},
            .closed => return error.ServerClosedBeforeResponse,
        };
    }
    return error.NoHttpResponse;
}

fn runClientPeer(arena: Allocator, suite: Suite, group: ?Group, with_credentials: bool) !void {
    const port = try freePort();
    var peer = try startServerPeer(
        arena,
        port,
        suite.rustls_name,
        if (group) |selected| selected.rustls_name else null,
        with_credentials,
    );
    defer killChild(&peer);
    const stream = try connectWithRetry(port);
    defer stream.close(testing.io);
    var hs = try clientHandshake(stream, if (group) |selected| selected.tls_group else null, with_credentials, null);
    defer hs.deinit();
    try finishClientExchange(&hs, stream);
}

fn sendResponse(stream: Stream, hs: *tls.ServerHandshake, request: []const u8, out: []u8) !void {
    if (!mem.startsWith(u8, request, "GET ")) return error.UnexpectedRequest;
    const rec = try hs.sendApplicationData(response, out);
    try tls.io.writeAll(testing.io, stream, rec);
    hs.completeWrite();
    const close = try hs.sendAlert(.close_notify, out);
    try tls.io.writeAll(testing.io, stream, close);
    hs.completeWrite();
}

fn sendBestEffortAlert(hs: *tls.ServerHandshake, stream: Stream, err: anyerror, out: []u8) void {
    const description = tls.alert.alertForError(err) orelse return;
    const alert_record = hs.sendAlert(description, out) catch return;
    tls.io.writeAll(testing.io, stream, alert_record) catch return;
}

fn serveRecords(hs: *tls.ServerHandshake, stream: Stream, rb: *tls.RecordBuffer, out: *[4096]u8) !void {
    while (!hs.isConnected()) {
        if (try tls.io.fill(testing.io, stream, rb) == 0) return error.ClientClosed;
        while (try rb.next()) |record| {
            switch (try hs.handleRecord(record, out)) {
                .write => |wire| {
                    try tls.io.writeAll(testing.io, stream, wire);
                    hs.completeWrite();
                    if (try hs.sendServerFlight(out)) |flight| {
                        try tls.io.writeAll(testing.io, stream, flight);
                        hs.completeWrite();
                    }
                },
                .key_update => |update| {
                    if (update.response) |wire| {
                        try tls.io.writeAll(testing.io, stream, wire);
                        hs.completeWrite();
                    }
                },
                .none => {},
                .application_data, .closed, .new_session_ticket => return error.UnexpectedDuringHandshake,
            }
            if (hs.isConnected()) break;
        }
    }
    while (true) {
        while (try rb.next()) |record| switch (try hs.handleRecord(record, out)) {
            .application_data => |data| return sendResponse(stream, hs, data, out),
            .write => |wire| {
                try tls.io.writeAll(testing.io, stream, wire);
                hs.completeWrite();
            },
            .key_update => |update| {
                if (update.response) |wire| {
                    try tls.io.writeAll(testing.io, stream, wire);
                    hs.completeWrite();
                }
            },
            .closed => return,
            .new_session_ticket => return error.UnexpectedDuringHandshake,
            .none => {},
        };
        if (try tls.io.fill(testing.io, stream, rb) == 0) return error.ClientClosed;
    }
}

fn serve(stream: Stream, suite: tls.CipherSuite, group: ?tls.kex.NamedGroup, require_client: bool) !void {
    const server_keypair: tls.x25519.KeyPair = .generate();
    var server_random: tls.Random = .empty;
    entropy.fill(&server_random.data);
    var keypairs: tls.ServerHandshake.KeyPairs = try .init(server_keypair);
    if (group == .secp384r1 or group == .secp384r1_mlkem1024)
        keypairs.useP384(try .generate());
    const hybrid = if (group) |selected|
        if (selected.hybridSpec() != null) selected else null
    else
        null;
    const offered = [_]tls.kex.NamedGroup{hybrid orelse .x25519_mlkem768};
    const supported = [_]tls.CipherSuite{suite};
    var signer = try tls.signature.PrivateKey.fromP256Scalar(server_scalar[0..32]);
    defer signer.deinit();
    var server_config: tls.ServerHandshake.ServerConfig = .{
        .alpn_protocols = &.{alpn_protocol},
        .supported_suites = &supported,
        .credentials = .{ .single = try .init(.init(&.{server_cert_der}), signer.signer()) },
    };
    if (require_client) server_config.client_auth = .required;
    if (require_client) server_config.insecure_no_client_chain_anchor = true;
    server_config.hybrid_groups = if (hybrid != null) &offered else &.{};
    var hs: tls.ServerHandshake = .init(server_config, .{
        .keypairs = keypairs,
        .random = server_random,
    });
    defer hs.deinit();
    var storage: tls.RecordBuffer.Storage = .empty;
    var rb: tls.RecordBuffer = .init(&storage.buffer);
    var out: [4096]u8 = undefined;
    serveRecords(&hs, stream, &rb, &out) catch |err| {
        sendBestEffortAlert(&hs, stream, err, &out);
        return err;
    };
}

const ServerArgs = struct {
    suite: tls.CipherSuite,
    group: ?tls.kex.NamedGroup = null,
    require_client: bool = false,
    failure: ?anyerror = null,
};

fn serverThread(listener: *Listener, args: *ServerArgs) void {
    const stream = listener.server.accept(testing.io) catch |err| {
        args.failure = err;
        return;
    };
    defer stream.close(testing.io);
    serve(stream, args.suite, args.group, args.require_client) catch |err| {
        args.failure = err;
    };
}

const ChildOutput = struct {
    term: Child.Term,
    output_storage: [8192]u8 = undefined,
    output_len: usize = 0,
    error_storage: [8192]u8 = undefined,
    error_len: usize = 0,

    fn output(self: *const ChildOutput) []const u8 {
        return self.output_storage[0..self.output_len];
    }

    fn errors(self: *const ChildOutput) []const u8 {
        return self.error_storage[0..self.error_len];
    }
};

fn readFileAll(file: anytype, buf: []u8) !usize {
    var reader_buf: [1024]u8 = undefined;
    var reader = file.readerStreaming(testing.io, &reader_buf);
    var total: usize = 0;
    while (total < buf.len) {
        const n = try reader.interface.readSliceShort(buf[total..]);
        if (n == 0) break;
        total += n;
    }
    return total;
}

fn readChildOutput(child: *Child) !ChildOutput {
    var result: ChildOutput = .{ .term = undefined };
    result.output_len = try readFileAll(child.stdout.?, &result.output_storage);
    result.error_len = try readFileAll(child.stderr.?, &result.error_storage);
    result.term = try child.wait(testing.io);
    return result;
}

const ServerPeerResult = struct {
    failure: ?anyerror,
    outcome: ChildOutput,
};

fn runServerPeer(arena: Allocator, suite: Suite, group: ?Group, require_client: bool, client_cert: bool, alpn: []const u8) !ServerPeerResult {
    var listener: Listener = try .init();
    defer listener.deinit();
    var args: ServerArgs = .{
        .suite = suite.tls_suite,
        .group = if (group) |selected| selected.tls_group else null,
        .require_client = require_client,
    };
    const thread = try std.Thread.spawn(.{}, serverThread, .{ &listener, &args });
    var peer = try startClientPeer(
        arena,
        listener.port,
        suite.rustls_name,
        if (group) |selected| selected.rustls_name else null,
        alpn,
        client_cert,
    );
    defer killChild(&peer);
    const outcome = try readChildOutput(&peer);
    listener.cancel();
    thread.join();
    return .{ .failure = args.failure, .outcome = outcome };
}

// RFC 8446 §4.1, §4.4.2, §5 and RFC 7301 §3.2 — the independent Rustls
// server validates the engine client flight, ALPN, and encrypted response path.
test "Rustls server interoperates with tls client" {
    var arena_state: heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (suites) |suite| try runClientPeer(arena, suite, null, false);
}

test "Rustls client interoperates with tls server" {
    var arena_state: heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (suites) |suite| {
        const result = try runServerPeer(arena, suite, null, false, false, alpn_protocol);
        if (!exitedZero(result.outcome.term)) {
            std.debug.print("rustls peer stderr: {s}\n", .{result.outcome.errors()});
            return error.RustlsClientFailed;
        }
        if (result.failure) |err| if (err != error.ClientClosed) return err;
        if (mem.indexOf(u8, result.outcome.output(), "hello") == null) return error.NoServerResponse;
    }
}

// RFC 8446 §4.2.8.2, §7.4 — Rustls independently validates the engine P-384 share.
test "Rustls server negotiates P-384 with tls client" {
    if (!tls.capabilities.supportsGroup(.client, .secp384r1)) return error.SkipZigTest;
    var arena_state: heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    try runClientPeer(arena_state.allocator(), suites[0], p384_group, false);
}

// RFC 8446 §4.2.8.2, §7.4 — Rustls drives a P-384 share against the engine server.
test "Rustls client negotiates P-384 with tls server" {
    if (!tls.capabilities.supportsGroup(.server, .secp384r1)) return error.SkipZigTest;
    var arena_state: heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const result = try runServerPeer(arena_state.allocator(), suites[0], p384_group, false, false, alpn_protocol);
    if (!exitedZero(result.outcome.term)) {
        std.debug.print("rustls peer stderr: {s}\n", .{result.outcome.errors()});
        return error.RustlsClientFailed;
    }
    if (result.failure) |err| if (err != error.ClientClosed) return err;
}

// RFC 9370 §3 — Rustls independently validates the engine hybrid key share.
test "Rustls server negotiates X25519MLKEM768 with tls client" {
    if (!tls.capabilities.supportsHybridGroup(.client, .x25519_mlkem768)) return error.SkipZigTest;
    var arena_state: heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    try runClientPeer(arena_state.allocator(), suites[0], hybrid_group, false);
}

// RFC 9370 §3 — Rustls drives a hybrid key share against the engine server.
test "Rustls client negotiates X25519MLKEM768 with tls server" {
    if (!tls.capabilities.supportsHybridGroup(.server, .x25519_mlkem768)) return error.SkipZigTest;
    var arena_state: heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const result = try runServerPeer(arena_state.allocator(), suites[0], hybrid_group, false, false, alpn_protocol);
    if (!exitedZero(result.outcome.term)) {
        std.debug.print("rustls peer stderr: {s}\n", .{result.outcome.errors()});
        return error.RustlsClientFailed;
    }
    if (result.failure) |err| if (err != error.ClientClosed) return err;
}

// RFC 8446 §4.4.2–§4.4.4 — a requiring engine server accepts the Rustls
// client Certificate and verifies CertificateVerify key possession.
test "Rustls client credentials interoperate with a requiring tls server" {
    var arena_state: heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const result = try runServerPeer(arena_state.allocator(), suites[0], null, true, true, alpn_protocol);
    if (!exitedZero(result.outcome.term)) {
        std.debug.print("rustls peer stderr: {s}\n", .{result.outcome.errors()});
        return error.RustlsClientFailed;
    }
    if (result.failure) |err| if (err != error.ClientClosed) return err;
    if (mem.indexOf(u8, result.outcome.output(), "hello") == null) return error.NoServerResponse;
}

// RFC 8446 §4.4.2–§4.4.4 — a requiring Rustls server accepts the engine
// client Certificate and verifies CertificateVerify key possession.
test "tls client credentials interoperate with a requiring Rustls server" {
    var arena_state: heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    try runClientPeer(arena_state.allocator(), suites[0], null, true);
}

// RFC 8446 §4.4.2, §6.2 — Rustls sends exact fatal certificate_required
// when a required client Certificate is absent.
test "a tls client without credentials receives certificate_required from Rustls" {
    var arena_state: heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const port = try freePort();
    var peer = try startServerPeer(arena, port, suites[0].rustls_name, null, true);
    defer killChild(&peer);
    const stream = try connectWithRetry(port);
    defer stream.close(testing.io);
    var peer_alert: ?tls.alert.Alert = null;
    var hs = clientHandshake(stream, null, false, &peer_alert) catch |err| {
        try testing.expectEqual(error.PeerAlert, err);
        try testing.expectEqual(
            @as(?tls.alert.Alert, .{ .level = .fatal, .description = .certificate_required }),
            peer_alert,
        );
        return;
    };
    defer hs.deinit();
    // TLS 1.3 client authentication is rejected after the client Finished.
    // Read the post-Finished alert instead of treating local connection as success.
    var out: [4096]u8 = undefined;
    var storage: tls.RecordBuffer.Storage = .empty;
    var rb: tls.RecordBuffer = .init(&storage.buffer);
    while (peer_alert == null) {
        if (try tls.io.fill(testing.io, stream, &rb) == 0) return error.ServerClosedWithoutAlert;
        while (try rb.next()) |record| {
            _ = hs.handleRecord(record, &out) catch |err| {
                if (err == error.PeerAlert) peer_alert = hs.lastPeerAlert() else return err;
            };
        }
    }
    try testing.expectEqual(
        @as(?tls.alert.Alert, .{ .level = .fatal, .description = .certificate_required }),
        peer_alert,
    );
}

// RFC 8446 §4.4.2, §6.2 — the engine requires a client Certificate and the
// independent Rustls peer receives its fatal rejection.
test "a Rustls client without credentials is rejected by a requiring tls server" {
    var arena_state: heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const result = try runServerPeer(arena_state.allocator(), suites[0], null, true, false, alpn_protocol);
    if (exitedZero(result.outcome.term)) return error.RustlsClientUnexpectedlyConnected;
    if (result.failure) |err| {
        if (err != error.ClientCertificateRequired and err != error.ClientClosed) return err;
    } else return error.ServerDidNotRejectClient;
}

// RFC 7301 §3.2 and RFC 8446 §6.2 — disjoint ALPN is fatal; the engine
// rejects the independent Rustls offer with no_application_protocol.
test "a disjoint Rustls ALPN offer receives no_application_protocol" {
    var arena_state: heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const result = try runServerPeer(arena_state.allocator(), suites[0], null, false, false, "h2");
    if (exitedZero(result.outcome.term)) return error.RustlsClientUnexpectedlyConnected;
    if (result.failure) |err| {
        if (err != error.NoApplicationProtocol and err != error.ClientClosed) return err;
    } else return error.ServerDidNotRejectAlpn;
}
