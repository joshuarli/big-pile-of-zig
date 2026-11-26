//! M0 gate: an h2 request over TLS, from packages exported by this repository.
//!
//! Both peers run on one zio runtime with two pinned executors. The server uses
//! the blocking `tls_std` integration and the h2 engine; the client uses the
//! exported `http.tls` connector. The only line this program prints on success
//! is the one gate.sh asserts.

const std = @import("std");
const Io = std.Io;

const http = @import("http");
const tls = @import("tls");
const tls_std = @import("tls_std");
const time = @import("stdx").time;
const zio = @import("zio");

pub const std_options: std.Options = .{ .log_level = .err };
pub const zio_options: zio.Options = .{ .scheduling = .pinned };

const success_line = "gate M0: PASS; h2 over TLS via exported tls, http and zio\n";
const response_body = "h2 over tls from an exported package\n";
const host_name = "ztls.server.test";

// The public test certificate and scalar from the tls package. Not a
// deployment identity. The client skips chain verification but still checks
// the DNS-ID against `host_name`.
const cert_b64 =
    "MIIByzCCAXKgAwIBAgIUbmarzBd+vWR/mRLY6OMXZSPvVQQwCgYIKoZIzj0EAwIwGzEZMBcGA1UEAwwQ" ++
    "enRscy5zZXJ2ZXIudGVzdDAeFw0yNjA2MDEwMTA3MzFaFw0zNjA1MjkwMTA3MzFaMBsxGTAXBgNVBAMM" ++
    "EHp0bHMuc2VydmVyLnRlc3QwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAATKaYKPBZrI1VlFanyJm97M" ++
    "16XUgwbBJkpHVern9TQuuQmG35VDsVMFA0FvUT6cigFaiHvB6NSZWczKYURvdTIlo4GTMIGQMB0GA1Ud" ++
    "DgQWBBQVmks0H0iMK08RcQYrOzH1jLnV0jAfBgNVHSMEGDAWgBQVmks0H0iMK08RcQYrOzH1jLnV0jAM" ++
    "BgNVHRMBAf8EAjAAMA4GA1UdDwEB/wQEAwIHgDATBgNVHSUEDDAKBggrBgEFBQcDATAbBgNVHREEFDAS" ++
    "ghB6dGxzLnNlcnZlci50ZXN0MAoGCCqGSM49BAMCA0cAMEQCIE7rvZ4pcB7M69DXnXztJ3RKJzHRMZg/" ++
    "jvjL7Ad2t9wZAiB7s3wziFsMpfnXGN05V/q29wgFLilNG8YQX6ssYxwWog==";
const scalar_b64 = "139HGdxmRe2N5F69cAY4IgK8B4ybwx0hgPE0siIOaeY=";

fn decodeCert(buffer: []u8) ![]const u8 {
    const len = try std.base64.standard.Decoder.calcSizeForSlice(cert_b64);
    if (len > buffer.len) return error.BufferTooSmall;
    const cert = buffer[0..len];
    try std.base64.standard.Decoder.decode(cert, cert_b64);
    return cert;
}

fn decodeScalar() ![32]u8 {
    var scalar: [32]u8 = undefined;
    try std.base64.standard.Decoder.decode(&scalar, scalar_b64);
    return scalar;
}

const Handler = http.h2.engine.Handler;

const App = struct {
    fn handler() Handler {
        return .{ .ptr = undefined, .vtable = &.{
            .handle = handle,
            .complete = Handler.noopComplete,
            .report_error = reportError,
            .policy_response = Handler.defaultPolicyResponse,
        } };
    }

    fn handle(_: *anyopaque, exchange: *http.h2.engine.Exchange) anyerror!void {
        try exchange.respond(.{
            .status = .ok,
            .content_type = "text/plain; charset=utf-8",
        }, response_body);
    }

    fn reportError(_: *anyopaque, err: anyerror) void {
        std.debug.print("gate M0: server error: {s}\n", .{@errorName(err)});
    }
};

const ServerTask = struct {
    io: Io,
    allocator: std.mem.Allocator,
    listener: *Io.net.Server,
    cert: []const u8,
    scalar: [32]u8,
    outcome: ?anyerror = null,

    fn run(self: *ServerTask) void {
        self.serve() catch |err| {
            self.outcome = err;
        };
    }

    fn serve(self: *ServerTask) !void {
        const stream = try self.listener.accept(self.io);

        var signer = try tls.signature.PrivateKey.fromP256Scalar(&self.scalar);
        defer signer.deinit();

        var conn: tls_std.Server = undefined;
        var scratch: tls_std.Server.Scratch = .init;
        try conn.accept(self.io, stream, .{
            .cert_chain = &.{self.cert},
            .signer = signer.signer(),
            .alpn = &.{"h2"},
        }, &scratch);
        defer conn.deinit();
        defer conn.close();

        const alpn = conn.selectedAlpn() orelse return error.NoAlpn;
        if (!std.mem.eql(u8, alpn, "h2")) return error.WrongAlpn;

        var read_buffer: [16 * 1024]u8 = undefined;
        var write_buffer: [1]u8 = undefined;
        try http.h2.engine.direct.serveIo(
            self.io,
            conn.reader(),
            conn.writer(),
            App.handler(),
            .{
                .allocator = self.allocator,
                .read_buffer = &read_buffer,
                .write_buffer = &write_buffer,
                .max_streams = 8,
                .wait_fd = .init(conn.socketHandle()),
                .common = .{},
            },
        );
    }
};

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    var rt = try zio.Runtime.init(allocator, .{ .executors = .exact(2) });
    defer rt.deinit();
    const io = rt.io();

    var address: Io.net.IpAddress = try .parseLiteral("127.0.0.1:0");
    var listener = try address.listen(io, .{ .mode = .stream, .reuse_address = true });
    defer listener.deinit(io);
    address.setPort(listener.socket.address.getPort());

    var cert_buffer: [1024]u8 = undefined;
    var server: ServerTask = .{
        .io = io,
        .allocator = allocator,
        .listener = &listener,
        .cert = try decodeCert(&cert_buffer),
        .scalar = try decodeScalar(),
    };
    var server_handle = try rt.spawnInto(.{ .executor = 1 }, ServerTask.run, .{&server});
    defer {
        server_handle.requestCancel();
        server_handle.join();
    }

    var url_buffer: [128]u8 = undefined;
    const url_text = try std.fmt.bufPrint(&url_buffer, "https://{s}:{d}/gate", .{ host_name, address.getPort() });
    var url = try http.client.Url.parse(allocator, url_text);
    defer url.deinit(allocator);

    const deadline = try time.OptionalTimestamp.init(.fromNanoseconds(
        @as(u64, @intCast(time.now(.awake).nanoseconds)) + 15 * std.time.ns_per_s,
    ));
    var client = try http.tls.Client.create(allocator, io, .{
        .insecure_no_chain_anchor = true,
        .alpn = &.{"h2"},
        .deadline = deadline,
    });
    var client_destroyed = false;
    defer if (!client_destroyed) client.destroy();

    var response = try client.send(url, .{ .method = .GET, .address = address });
    var body_closed = false;
    defer if (!body_closed) response.body.close();

    if (client.protocol() != .h2) return error.NotHttp2;
    var body_buffer: [256]u8 = undefined;
    var writer: Io.Writer = .fixed(&body_buffer);
    const used = try response.body.reader.streamRemaining(&writer);
    if (!std.mem.eql(u8, body_buffer[0..used], response_body)) return error.BodyMismatch;

    response.body.close();
    body_closed = true;
    client.destroy();
    client_destroyed = true;
    server_handle.join();
    if (server.outcome) |err| return err;

    std.debug.print("{s}", .{success_line});
}
