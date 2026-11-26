//! TLS 1.2 client interop against an OpenSSL peer locked to TLS 1.2.
//!
//! The OpenSSL executable is an independent oracle: it parses our
//! ClientHello, signs ServerKeyExchange with the generated credential, and
//! verifies our Finished. The suite's handshake, key schedule and record
//! protection must all agree with it. RFC 5246 §7.4, RFC 5289 §2,
//! RFC 7627 §4, RFC 8422 §5.4.
const std = @import("std");
const Io = std.Io;
const testing = std.testing;

const tlsio = @import("../io.zig");
const RecordBuffer = @import("../RecordBuffer.zig");
const client_mod = @import("Client.zig");
const Client = client_mod.Client;

const host = "127.0.0.1";
const request = "GET / HTTP/1.0\r\nHost: localhost\r\n\r\n";

fn genCert(cert_path: []const u8, key_path: []const u8) !void {
    const argv = &.{
        "openssl",                 "req",     "-x509",
        "-newkey",                 "ec",      "-pkeyopt",
        "ec_paramgen_curve:P-256", "-keyout", key_path,
        "-out",                    cert_path, "-days",
        "1",                       "-nodes",  "-subj",
        "/CN=localhost",           "-addext", "subjectAltName=DNS:localhost",
    };
    var child = try std.process.spawn(testing.io, .{ .argv = argv, .stdout = .ignore, .stderr = .ignore });
    defer child.kill(testing.io);
    const term = try child.wait(testing.io);
    if (term != .exited or term.exited != 0) return error.CertGenFailed;
}

fn freePort() !u16 {
    const addr: Io.net.IpAddress = try .parse(host, 0);
    var server = try addr.listen(testing.io, .{ .reuse_address = true });
    defer server.deinit(testing.io);
    return server.socket.address.getPort();
}

fn connectWithRetry(port: u16) !Io.net.Stream {
    const addr: Io.net.IpAddress = try .parse(host, port);
    for (0..100) |_| {
        return addr.connect(testing.io, .{ .mode = .stream }) catch {
            sleep20ms();
            continue;
        };
    }
    return error.ServerNeverCameUp;
}

fn sleep20ms() void {
    testing.io.sleep(.fromNanoseconds(20 * std.time.ns_per_ms), .awake) catch return;
}

fn tmpDirPath(arena: std.mem.Allocator, tmp: anytype) ![]const u8 {
    var buf: [Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(testing.io, &buf);
    return arena.dupe(u8, buf[0..len]);
}

fn startServer(arena: std.mem.Allocator, cert_path: []const u8, key_path: []const u8, port: u16, cipher: []const u8) !std.process.Child {
    const port_str = try arena.print("{d}", .{port});
    const argv = &.{
        "openssl", "s_server", "-tls1_2", "-cipher",
        cipher,    "-key",     key_path,  "-cert",
        cert_path, "-port",    port_str,  "-www",
        "-alpn",   "http/1.1", "-quiet",
    };
    return std.process.spawn(testing.io, .{ .argv = argv, .stdout = .ignore, .stderr = .ignore });
}

fn drive(arena: std.mem.Allocator, cert_path: []const u8, key_path: []const u8, cipher: []const u8, random: [32]u8, response_buf: []u8, probe_renegotiation: bool) ![]const u8 {
    const port = try freePort();
    var server = try startServer(arena, cert_path, key_path, port, cipher);
    defer server.kill(testing.io);

    const stream = try connectWithRetry(port);
    defer stream.close(testing.io);

    var client: Client = .init(.{
        .host_name = "localhost",
        .client_random = random,
        .alpn_protocols = &.{"http/1.1"},
        .insecure_no_chain_anchor = true,
    });
    defer client.deinit();

    var out: [client_mod.max_out_len]u8 = undefined;
    var storage: [2 * RecordBuffer.min_storage]u8 = @splat(0);
    var rb: RecordBuffer = .init(&storage);

    const hello = try client.start(&out);
    try tlsio.writeAll(testing.io, stream, hello);

    while (!client.isConnected()) {
        if (try tlsio.fill(testing.io, stream, &rb) == 0) return error.ServerClosed;
        while (try rb.next()) |record| {
            const event = try client.handleRecord(record, &out);
            switch (event) {
                .write => |wire| try tlsio.writeAll(testing.io, stream, wire),
                .connected => {},
                .alert => return error.PeerAlert,
                else => {},
            }
        }
    }
    if (!std.mem.eql(u8, client.selectedAlpnProtocol() orelse return error.NoAlpn, "http/1.1"))
        return error.WrongAlpn;

    if (probe_renegotiation) {
        // RFC 5746 §4.4 — a plaintext HelloRequest after the handshake is a
        // renegotiation attempt. It gets no_renegotiation and the connection
        // is poisoned; a later record is refused outright.
        const hello_request = [_]u8{ 22, 3, 3, 0, 4, 0, 0, 0, 0 };
        const event = try client.handleRecord(&hello_request, &out);
        const wire = switch (event) {
            .write => |bytes| bytes,
            else => return error.ExpectedAlert,
        };
        try testing.expectEqualSlices(u8, &.{ 0x15, 3, 3, 0, 2, 1, 100 }, wire);
        try testing.expect(!client.isConnected());
        try testing.expectError(error.RenegotiationRefused, client.handleRecord(&hello_request, &out));
        return &.{};
    }

    const sealed = try client.sendApplicationData(request, &out);
    try tlsio.writeAll(testing.io, stream, sealed);

    const response = response_buf;
    var response_len: usize = 0;
    var done = false;
    for (0..1024) |_| {
        if (done) break;
        if (try tlsio.fill(testing.io, stream, &rb) == 0) break;
        while (try rb.next()) |record| {
            const event = try client.handleRecord(record, &out);
            switch (event) {
                .application_data => |data| {
                    if (response_len + data.len > response.len) return error.ResponseTooLong;
                    @memcpy(response[response_len..][0..data.len], data);
                    response_len += data.len;
                },
                .alert, .closed => done = true,
                else => {},
            }
        }
        if (std.mem.indexOf(u8, response[0..response_len], "hello") != null) break;
    }
    return response[0..response_len];
}

fn expectResponse(response: []const u8) !void {
    var hx: [8192]u8 = undefined;
    const digits = "0123456789abcdef";
    for (response, 0..) |b, i| { hx[2*i]=digits[b>>4]; hx[2*i+1]=digits[b&0xf]; }
    try testing.expect(std.mem.indexOf(u8, response, "HTTP/1.0 200") != null);
    // OpenSSL's -www page is version-specific; the status line and a
    // non-empty body are the stable contract.
    try testing.expect(response.len > 100);
}

// RFC 5246 §7.4 — ECDHE_ECDSA with AES-128-GCM, the extended master secret
// required, against a server that cannot negotiate TLS 1.3.
test "TLS 1.2 client completes ECDHE-ECDSA-AES128-GCM with OpenSSL s_server" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmpDirPath(arena, &tmp);
    const cert_path = try std.Io.Dir.path.join(arena, &.{ dir, "cert.pem" });
    const key_path = try std.Io.Dir.path.join(arena, &.{ dir, "key.pem" });
    try genCert(cert_path, key_path);

    const response = try drive(arena, cert_path, key_path, "ECDHE-ECDSA-AES128-GCM-SHA256", @splat(0x11), try arena.alloc(u8, 8192), false);
    try expectResponse(response);
}

// RFC 5289 §2 — the SHA-384 suite derives a different key block and a
// SHA-384 transcript, so it is a separate interop row.
test "TLS 1.2 client completes ECDHE-ECDSA-AES256-GCM-SHA384 with OpenSSL s_server" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmpDirPath(arena, &tmp);
    const cert_path = try std.Io.Dir.path.join(arena, &.{ dir, "cert.pem" });
    const key_path = try std.Io.Dir.path.join(arena, &.{ dir, "key.pem" });
    try genCert(cert_path, key_path);

    const response = try drive(arena, cert_path, key_path, "ECDHE-ECDSA-AES256-GCM-SHA384", @splat(0x22), try arena.alloc(u8, 8192), false);
    try expectResponse(response);
}


// RFC 5746 §4.4 — renegotiation is never accepted. An established client
// answers a HelloRequest with a warning `no_renegotiation` alert and refuses
// every later record.
test "TLS 1.2 client refuses renegotiation after handshake" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmpDirPath(arena, &tmp);
    const cert_path = try std.Io.Dir.path.join(arena, &.{ dir, "cert.pem" });
    const key_path = try std.Io.Dir.path.join(arena, &.{ dir, "key.pem" });
    try genCert(cert_path, key_path);

    _ = try drive(arena, cert_path, key_path, "ECDHE-ECDSA-AES128-GCM-SHA256", @splat(0x33), &.{}, true);
}
