//! TLS 1.2 client interop with an independent Rustls peer. RFC 5246 §7.4,
//! RFC 5289 §2, RFC 7627 §4, RFC 8422 §5.4.
const std = @import("std");
const Io = std.Io;
const testing = std.testing;

const tlsio = @import("../io.zig");
const RecordBuffer = @import("../RecordBuffer.zig");
const client_mod = @import("Client.zig");
const Client = client_mod.Client;

const host = "127.0.0.1";
const request = "GET / HTTP/1.0\r\nHost: test.local\r\n\r\n";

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

fn startServer(arena: std.mem.Allocator, port: u16, cipher: []const u8) !std.process.Child {
    const port_str = try arena.print("{d}", .{port});
    const python = testing.environ.getAlloc(arena, "TLS_INTEROP_PYTHON") catch |err| switch (err) {
        error.EnvironmentVariableMissing => "python3.15",
        else => return err,
    };
    return std.process.spawn(testing.io, .{
        .argv = &.{ python, "src/tls12/interop_peer.py", port_str, cipher, "tests/fixtures/server.crt", "tests/fixtures/server.key" },
        .stdout = .ignore,
        .stderr = .inherit,
    });
}

fn drive(arena: std.mem.Allocator, cipher: []const u8, random: [32]u8, response_buf: []u8, probe_renegotiation: bool) ![]const u8 {
    const port = try freePort();
    var server = try startServer(arena, port, cipher);
    defer server.kill(testing.io);

    const stream = try connectWithRetry(port);
    defer stream.close(testing.io);

    var client: Client = .init(.{
        .host_name = "test.local",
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
        // RFC 5246 §6.2.3.3 — after encryption, a plaintext handshake record
        // is not a renegotiation request: it is rejected before dispatch. The
        // protected HelloRequest path is exercised in Client.zig and against
        // the independent tlsfuzzer/tlslite-ng peer.
        const hello_request = [_]u8{ 22, 3, 3, 0, 4, 0, 0, 0, 0 };
        try testing.expectError(error.DecodeError, client.handleRecord(&hello_request, &out));
        try testing.expect(client.isConnected());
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
    const term = try server.wait(testing.io);
    if (term != .exited or term.exited != 0) return error.PeerFailed;
    return response[0..response_len];
}

fn expectResponse(response: []const u8) !void {
    try testing.expect(std.mem.indexOf(u8, response, "HTTP/1.0 200") != null);
    try testing.expect(response.len > 100);
}

// RFC 5246 §7.4 — ECDHE_ECDSA with AES-128-GCM, the extended master secret
// required, against a server that cannot negotiate TLS 1.3.
test "TLS 1.2 client completes ECDHE-ECDSA-AES128-GCM with Rustls" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const response = try drive(arena, "ECDHE-ECDSA-AES128-GCM-SHA256", @splat(0x11), try arena.alloc(u8, 8192), false);
    try expectResponse(response);
}

// RFC 5289 §2 — the SHA-384 suite derives a different key block and a
// SHA-384 transcript, so it is a separate interop row.
test "TLS 1.2 client completes ECDHE-ECDSA-AES256-GCM-SHA384 with Rustls" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const response = try drive(arena, "ECDHE-ECDSA-AES256-GCM-SHA384", @splat(0x22), try arena.alloc(u8, 8192), false);
    try expectResponse(response);
}


// RFC 5246 §6.2.3.3 — after ChangeCipherSpec no plaintext record may be
// dispatched. A renegotiation attempt must arrive protected and authenticated;
// the protected refusal is covered in Client.zig and in the conformance lane.
test "TLS 1.2 client rejects unprotected records after handshake" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    _ = try drive(arena, "ECDHE-ECDSA-AES128-GCM-SHA256", @splat(0x33), &.{}, true);
}
