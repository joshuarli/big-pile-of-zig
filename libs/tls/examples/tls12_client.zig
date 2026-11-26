//! Minimal TLS 1.2 client over a real socket, for interop lanes.
//!
//! Usage: zig build example-tls12_client -- <host> <port>
//!
//! The peer must speak TLS 1.2 with an ECDHE-AEAD suite and acknowledge the
//! extended master secret. This example accepts any chain so that a locally
//! generated self-signed test certificate works: production callers must
//! supply a trust bundle instead. RFC 5246 §7.4.
const std = @import("std");
const Io = std.Io;
const print = std.debug.print;

const tls = @import("tls");

const request = "GET / HTTP/1.0\r\nHost: localhost\r\n\r\n";

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    var args = std.process.Args.Iterator.init(init.minimal.args);
    defer args.deinit();
    _ = args.next();
    const host = args.next() orelse "127.0.0.1";
    const port_text = args.next() orelse "8443";
    const port = try std.fmt.parseInt(u16, port_text, 10);

    const address: Io.net.IpAddress = try .parse(host, port);
    const stream = try address.connect(io, .{ .mode = .stream });
    defer stream.close(io);
    print("[tls12] connected to {s}:{d}\n", .{ host, port });

    var random: [32]u8 = undefined;
    io.random(&random);
    var client: tls.tls12.Client = .init(.{
        .host_name = if (std.mem.eql(u8, host, "127.0.0.1")) "localhost" else host,
        .client_random = random,
        .alpn_protocols = &.{"http/1.1"},
        .insecure_no_chain_anchor = true,
    });
    defer client.deinit();

    var out: [tls.tls12.Client.max_out_len]u8 = undefined;
    var storage: [2 * tls.RecordBuffer.min_storage]u8 = @splat(0);
    var rb: tls.RecordBuffer = .init(&storage);

    const hello = try client.start(&out);
    try tls.io.writeAll(io, stream, hello);
    while (!client.isConnected()) {
        if (try tls.io.fill(io, stream, &rb) == 0) return error.ServerClosedDuringHandshake;
        while (try rb.next()) |record| {
            switch (try client.handleRecord(record, &out)) {
                .write => |wire| try tls.io.writeAll(io, stream, wire),
                .connected => {},
                .alert => return error.PeerAlert,
                else => {},
            }
        }
    }
    print("[tls12] handshake complete, ALPN={s}\n", .{client.selectedAlpnProtocol() orelse "none"});

    const sealed = try client.sendApplicationData(request, &out);
    try tls.io.writeAll(io, stream, sealed);

    var response: [8192]u8 = undefined;
    var response_len: usize = 0;
    for (0..1024) |_| {
        if (try tls.io.fill(io, stream, &rb) == 0) break;
        while (try rb.next()) |record| {
            switch (try client.handleRecord(record, &out)) {
                .application_data => |data| {
                    if (response_len + data.len > response.len) return error.ResponseTooLong;
                    @memcpy(response[response_len..][0..data.len], data);
                    response_len += data.len;
                },
                .alert, .closed => break,
                else => {},
            }
        }
        if (std.mem.indexOf(u8, response[0..response_len], "HTTP/1.0") != null) break;
    }
    print("[tls12] response: {s}\n", .{response[0..response_len]});
    if (response_len == 0) return error.NoResponse;
}
