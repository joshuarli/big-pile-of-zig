//! In-memory TLS 1.3 handshake cost on the production native backend.
//!
//! The flight sequence is the same one exercised by
//! libs/tls/examples/in_memory_handshake.zig. Only the caller-owned buffers
//! are reused between iterations; every handshake creates fresh ephemeral
//! keys and a fresh transcript.
const std = @import("std");
const mem = std.mem;
const tls = @import("tls");
const fixtures = @import("fixtures");

fn handshakeOnce(io: std.Io) !void {
    var signer: tls.signature.PrivateKey = try .fromDer(
        .ecdsa_secp256r1_sha256,
        &fixtures.native_p256_pkcs8_der,
    );
    defer signer.deinit();
    const cert_der: []const u8 = &fixtures.server_cert_der;
    const signer_api = signer.signer();

    const client_keypair: tls.x25519.KeyPair = .generate();
    const server_keypair: tls.x25519.KeyPair = .generate();
    var client_random: tls.Random = undefined;
    var server_random: tls.Random = undefined;
    io.random(&client_random.data);
    io.random(&server_random.data);

    var client: tls.ClientHandshake = .init(.{
        .keypairs = try .init(client_keypair),
        .host_name = "test.local",
        .now_sec = 0,
        .random = client_random,
        .insecure_no_chain_anchor = true,
        .alpn_protocols = &.{"h2"},
    });
    defer client.deinit();
    var server: tls.ServerHandshake = .init(.{
        .alpn_protocols = &.{"h2"},
        .credentials = .{ .single = try .init(.init(&.{cert_der}), signer_api) },
    }, .{
        .keypairs = try .init(server_keypair),
        .random = server_random,
    });
    defer server.deinit();

    var client_out: tls.ClientHandshake.OutBuffer = .empty;
    var server_out: tls.ServerHandshake.OutBuffer = .empty;
    var flight: tls.ServerHandshake.FlightBuffer = .empty;

    const ch = try client.start(&client_out.buffer);
    client.completeWrite();
    const sh = try server.acceptClientHello(ch, &server_out.buffer);
    server.completeWrite();
    try client.processServerHello(sh[tls.frame.header_len..]);
    const authenticated = (try server.sendServerFlightBuffered(&flight)).?;
    const event = try client.handleRecord(authenticated, &client_out.buffer);
    const finished = switch (event) {
        .write => |w| w,
        else => return error.UnexpectedEvent,
    };
    client_out.resize(@intCast(finished.len));
    client.completeWrite();
    server.completeWrite();
    try server.processClientFinished(client_out.slice());
    if (!client.isConnected() or !server.isConnected()) return error.HandshakeIncomplete;
    if (!mem.eql(u8, client.selectedAlpnProtocol().?, "h2")) return error.AlpnMismatch;
}

fn sink(value: u64) void {
    const p: *volatile u64 = @ptrFromInt(@intFromPtr(&sink_storage));
    p.* +%= value;
}
var sink_storage: u64 = 0;

pub fn main(init: std.process.Init) !void {
    var args = std.process.Args.Iterator.init(init.minimal.args);
    defer args.deinit();
    _ = args.next();
    const iterations = try std.fmt.parseInt(usize, args.next() orelse return error.Usage, 10);
    const io = init.io;
    var warmup: usize = 0;
    while (warmup < 4) : (warmup += 1) try handshakeOnce(io);
    const before = std.Io.Timestamp.now(io, .awake);
    var i: usize = 0;
    while (i < iterations) : (i += 1) {
        try handshakeOnce(io);
        sink(@intCast(@intFromPtr(&sink_storage)));
    }
    const after = std.Io.Timestamp.now(io, .awake);
    const ns: u64 = @intCast(before.durationTo(after).toNanoseconds());
    std.debug.print(
        "qualification: bench native tls13-handshake iterations={d} total_ns={d} ns_per_handshake={d:.1}\n",
        .{ iterations, ns, @as(f64, @floatFromInt(ns)) / @as(f64, @floatFromInt(iterations)) },
    );
}
