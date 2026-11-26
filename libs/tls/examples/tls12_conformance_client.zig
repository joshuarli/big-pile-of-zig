//! TLS 1.2 client driver for the tlsfuzzer client-mode conversations.
//!
//! Usage: tls12_conformance_client <host> <port> <mode> [expectation]
//!
//! Modes:
//!   exchange       handshake, send "ping", read "pong", exchange authenticated
//!                  close_notify in both directions
//!   renegotiation  handshake, answer an encrypted HelloRequest with an
//!                  encrypted no_renegotiation
//!   expect-error   handshake must fail locally with the error named by the expectation
//!
//! The peer is an independently implemented TLS 1.2 server. This driver uses
//! the test-only `insecure_no_chain_anchor` opt-in because the fixtures use a
//! generated self-signed certificate. RFC 5246 §7.4.
const std = @import("std");
const Io = std.Io;
const print = std.debug.print;

const tls = @import("tls");

const Mode = enum {
    exchange,
    renegotiation,
    expect_error,
};

fn parseMode(text: []const u8) !Mode {
    if (std.mem.eql(u8, text, "exchange")) return .exchange;
    if (std.mem.eql(u8, text, "renegotiation")) return .renegotiation;
    if (std.mem.eql(u8, text, "expect-error")) return .expect_error;
    return error.UnknownMode;
}

fn reportExpectedError(err: anyerror, expectation: []const u8) !void {
    if (expectation.len == 0 or !std.mem.eql(u8, @errorName(err), expectation)) return err;
    print("[tls12-conformance] error={s}\n", .{@errorName(err)});
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    var args = std.process.Args.Iterator.init(init.minimal.args);
    defer args.deinit();
    _ = args.next();
    const host = args.next() orelse return error.MissingHost;
    const port_text = args.next() orelse return error.MissingPort;
    const mode_text = args.next() orelse return error.MissingMode;
    const expectation = args.next() orelse "";
    const mode: Mode = try parseMode(mode_text);
    const port = try std.fmt.parseInt(u16, port_text, 10);

    const address: Io.net.IpAddress = try .parse(host, port);
    const stream = try address.connect(io, .{ .mode = .stream });
    defer stream.close(io);
    print("[tls12-conformance] connected {s}:{d}\n", .{ host, port });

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
        if (try tls.io.fill(io, stream, &rb) == 0) {
            if (mode == .expect_error) {
                print("[tls12-conformance] error=UnexpectedEof\n", .{});
                if (expectation.len == 0 or !std.mem.eql(u8, expectation, "UnexpectedEof"))
                    return error.UnexpectedServerClose;
                return;
            }
            return error.ServerClosedDuringHandshake;
        }
        while (try rb.next()) |record| {
            const event = client.handleRecord(record, &out) catch |err| {
                if (mode == .expect_error) {
                    try reportExpectedError(err, expectation);
                    return;
                }
                return err;
            };
            switch (event) {
                .write => |wire| try tls.io.writeAll(io, stream, wire),
                .alert => |description| {
                    print("[tls12-conformance] alert={d}\n", .{description});
                    return error.PeerAlert;
                },
                .connected => {},
                else => {},
            }
        }
    }
    if (mode == .expect_error) return error.ExpectedHandshakeFailure;
    print(
        "[tls12-conformance] handshake complete alpn={s}\n",
        .{client.selectedAlpnProtocol() orelse "none"},
    );

    switch (mode) {
        .exchange => {
            const sealed = try client.sendApplicationData("ping", &out);
            try tls.io.writeAll(io, stream, sealed);
            var seen_pong = false;
            var authenticated_close = false;
            for (0..1024) |_| {
                if (authenticated_close) break;
                if (try tls.io.fill(io, stream, &rb) == 0) break;
                while (try rb.next()) |record| {
                    switch (try client.handleRecord(record, &out)) {
                        .application_data => |data| {
                            const is_pong = std.mem.eql(u8, data, "pong");
                            print("[tls12-conformance] app={s}\n", .{data});
                            if (is_pong and !seen_pong) {
                                seen_pong = true;
                                const close = try client.sendCloseNotify(&out);
                                try tls.io.writeAll(io, stream, close);
                            }
                        },
                        .closed => {
                            print("[tls12-conformance] closed=authenticated\n", .{});
                            authenticated_close = true;
                        },
                        .alert => |description| {
                            print("[tls12-conformance] alert={d}\n", .{description});
                            return error.PeerAlert;
                        },
                        else => {},
                    }
                }
            }
            if (!seen_pong) return error.NoApplicationData;
            if (!authenticated_close) return error.NoAuthenticatedClosure;
            return;
        },
        .renegotiation => {
            for (0..1024) |_| {
                if (try tls.io.fill(io, stream, &rb) == 0) break;
                while (try rb.next()) |record| {
                    switch (try client.handleRecord(record, &out)) {
                        .write => |wire| {
                            try tls.io.writeAll(io, stream, wire);
                            if (wire.len >= 5 and std.mem.eql(u8, wire[0..5], &.{ 0x15, 3, 3, 0, 26 })) {
                                print("[tls12-conformance] renegotiation=no_renegotiation\n", .{});
                                return;
                            }
                            return error.UnexpectedClientRecord;
                        },
                        .alert => return error.UnexpectedPeerAlert,
                        else => {},
                    }
                }
            }
            return error.NoRenegotiationRequest;
        },
        .expect_error => unreachable,
    }
}
