//! M3 gate: a package downloader built only from exported packages.
//!
//! One zio runtime drives four things together: a loopback DNS fixture behind
//! `net`'s bounded runtime, an h2-over-TLS server speaking TLS 1.3 on an
//! `http.client.pool.Pool`, a `tls.tls12.Client` conversation with a local
//! OpenSSL peer locked to TLS 1.2, and a trust guard whose root file changes
//! after an admitted transfer. The downloaded gzip member is hash-checked,
//! decompressed and extracted into a rooted destination. The only success
//! line is the one gate.sh asserts.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

const archive = @import("archive");
const compress = @import("compress");
const digest = @import("digest");
const extract = @import("extract");
const http = @import("http");
const net = @import("net");
const rootfs = @import("rootfs");
const tls = @import("tls");
const tls_std = @import("tls_std");
const time = @import("stdx").time;
const trust = @import("trust");
const zio = @import("zio");

pub const std_options: std.Options = .{ .log_level = .err };
pub const zio_options: zio.Options = .{ .scheduling = .pinned };

const success_line =
    "gate M3: PASS; pooled h2 TLS 1.2 and 1.3 downloads with trust admission DNS deadlines hash verification decompression and rooted extraction\n";

const fixture_now_sec: i64 = 1_798_761_600;

const h2_ca_pem =
    "-----BEGIN CERTIFICATE-----\n" ++
    "MIIBbzCCARSgAwIBAgIULHsEUBu1nQ6yeLnLjIStaHhri1AwCgYIKoZIzj0EAwIw\n" ++
    "FTETMBEGA1UEAwwKbTMtZ2F0ZS1jYTAeFw0yNjExMjYwODU1NDFaFw0zNjExMjMw\n" ++
    "ODU1NDFaMBUxEzARBgNVBAMMCm0zLWdhdGUtY2EwWTATBgcqhkjOPQIBBggqhkjO\n" ++
    "PQMBBwNCAAT2SIlLME85iy1jCqkzbiTsIQHJ7w86l5iWcujdnKi+bjsTuVvUy26S\n" ++
    "YEk7Iy6pizcWpLsgIww0QRbXS7GXDEzuo0IwQDAdBgNVHQ4EFgQUvUzsmYRY0wyx\n" ++
    "bNM/JjAh+Q8KkpYwDwYDVR0TAQH/BAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYI\n" ++
    "KoZIzj0EAwIDSQAwRgIhAK7dXFGZbNLOD26tM377R7vj19KpJxeAOXVjj49A1ZKx\n" ++
    "AiEA2hU2rTu0X9BnKOPztYIWNzSIfW/ul1Jkdtm3pq+PFoY=\n" ++
    "-----END CERTIFICATE-----\n";

// A CA and two leaves generated for this gate. Neither is a deployment
// identity; the connector and the TLS 1.2 client anchor the CA explicitly.
const h2_cert_b64 =
    "MIIBhDCCASqgAwIBAgIUTWxCG8wxjRUjgit5zvqZLpr8eD4wCgYIKoZIzj0EAwIwFTETMBEGA1UEAwwKbTMtZ2F0ZS1jYTAeFw0yNjExMjYwODU1NDFaFw0zNjExMjMwODU1NDFaMBsxGTAXBgNVBAMMEHp0bHMuc2VydmVyLnRlc3QwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAR7Ia491FP4wJ3I1Ctd7kqct9Y5YH6o/QlXcs9cb86IlutRwd776lIiypC+1KIDwvw1fe0zpgLjCcG4QyWuA7Zpo1IwUDAMBgNVHRMBAf8EAjAAMA4GA1UdDwEB/wQEAwIHgDAbBgNVHREEFDASghB6dGxzLnNlcnZlci50ZXN0MBMGA1UdJQQMMAoGCCsGAQUFBwMBMAoGCCqGSM49BAMCA0gAMEUCIQDiC+GTlpiUbQK4fNxr3G1ZRrNqkwQZQjjMpxLzdp+uOwIgbBkyH5sbXPCYVDlZGTyLgdkEjAwdgY+vZplvyuZwwMM=";
const h2_scalar_b64 = "z80X6wc8jY6cFF6A6LyP/5sLoQT/U0rNsljMLtpYd5k=";
const h2_host = "ztls.server.test";

// The TLS 1.2 leaf is signed by the same CA, with a test.local DNS-ID.
const tls12_cert_pem =
    "-----BEGIN CERTIFICATE-----\n" ++
    "MIIBeDCCAR6gAwIBAgIUTWxCG8wxjRUjgit5zvqZLpr8eD8wCgYIKoZIzj0EAwIw\n" ++
    "FTETMBEGA1UEAwwKbTMtZ2F0ZS1jYTAeFw0yNjExMjYwODU2MDJaFw0zNjExMjMw\n" ++
    "ODU2MDJaMBUxEzARBgNVBAMMCnRlc3QubG9jYWwwWTATBgcqhkjOPQIBBggqhkjO\n" ++
    "PQMBBwNCAAQwCDTLhZvPGj40u5ppe7iff0u7BaXizymYIjMrbXgQlBoA8kC1V/lE\n" ++
    "zExGQ02hy+hZytow+9knZwUhgofwLfNio0wwSjAMBgNVHRMBAf8EAjAAMA4GA1Ud\n" ++
    "DwEB/wQEAwIHgDAVBgNVHREEDjAMggp0ZXN0LmxvY2FsMBMGA1UdJQQMMAoGCCsG\n" ++
    "AQUFBwMBMAoGCCqGSM49BAMCA0gAMEUCIHH8j7P4/Tc88qkAiotV/ivFf11tv3nK\n" ++
    "qO9LWLCOuVhHAiEA5j+Wr+VMFi8TN/4D1A4jK9ZFTFEs3XzPaUl5c/VWQ4E=\n" ++
    "-----END CERTIFICATE-----\n";
const tls12_key_pem =
    "-----BEGIN EC PRIVATE KEY-----\n" ++
    "MHcCAQEEICXNyszeJvMHvDkUDfnnHYvDo4k+hj1lLGsZZCK0gPEYoAoGCCqGSM49\n" ++
    "AwEHoUQDQgAEMAg0y4Wbzxo+NLuaaXu4n39LuwWl4s8pmCIzK214EJQaAPJAtVf5\n" ++
    "RMxMRkNNocvoWcraMPvZJ2cFIYKH8C3zYg==\n" ++
    "-----END EC PRIVATE KEY-----\n";
const tls12_host = "test.local";
const tls12_request = "GET / HTTP/1.0\r\nHost: test.local\r\n\r\n";

const policy_text = "laputa-trust-policy-v1\ngeneration 1\n";
const roots_name = "m3-scratch/trust/roots.pem";
const policy_name = "m3-scratch/trust/policy";
const tls12_cert_name = "m3-scratch/tls12-cert.pem";
const tls12_key_name = "m3-scratch/tls12-key.pem";

const manifest_name = "pkg/manifest.txt";
const data_name = "pkg/data.bin";
const manifest_bytes = "name=bpoz-gate-m3\nversion=3\n";
const data_bytes = "m3 downloaded payload \x00\xff with bytes\n";

fn expectStrings(want: []const u8, got: []const u8) !void {
    if (!std.mem.eql(u8, want, got)) return error.Mismatch;
}

fn decodeBase64(buffer: []u8, text: []const u8) ![]const u8 {
    const len = try std.base64.standard.Decoder.calcSizeForSlice(text);
    if (len > buffer.len) return error.BufferTooSmall;
    const decoded = buffer[0..len];
    try std.base64.standard.Decoder.decode(decoded, text);
    return decoded;
}

fn deadlineAfter(nanoseconds: u64) !time.OptionalTimestamp {
    const now: u64 = @intCast(time.now(.awake).nanoseconds);
    return time.OptionalTimestamp.init(.fromNanoseconds(now + nanoseconds));
}

fn timeoutAfter(milliseconds: u64) Io.Timeout {
    return .{ .duration = .{
        .raw = .fromMilliseconds(@intCast(milliseconds)),
        .clock = .awake,
    } };
}

const Handler = http.h2.engine.Handler;
const ServerApp = struct {
    payload: []const u8,
    cancelled: []const u8,

    fn handler(self: *ServerApp) Handler {
        return .{ .ptr = self, .vtable = &.{
            .handle = handle,
            .complete = Handler.noopComplete,
            .report_error = reportError,
            .policy_response = Handler.defaultPolicyResponse,
        } };
    }

    fn handle(ptr: *anyopaque, exchange: *http.h2.engine.Exchange) anyerror!void {
        const app: *ServerApp = @ptrCast(@alignCast(ptr));
        const path = exchange.request.head.path orelse return error.NoRequestPath;
        const body = if (std.mem.endsWith(u8, path, "/payload"))
            app.payload
        else if (std.mem.endsWith(u8, path, "/cancelled"))
            app.cancelled
        else
            return error.UnknownTarget;
        try exchange.respond(.{
            .status = .ok,
            .content_type = "application/octet-stream",
        }, body);
    }

    fn reportError(_: *anyopaque, err: anyerror) void {
        std.debug.print("gate M3: server error: {s}\n", .{@errorName(err)});
    }
};

const H2Server = struct {
    io: Io,
    allocator: std.mem.Allocator,
    listener: *Io.net.Server,
    cert: []const u8,
    scalar: [32]u8,
    app: ServerApp,
    accepted: std.atomic.Value(usize) = .init(0),
    outcome: ?anyerror = null,

    fn run(self: *H2Server) void {
        self.serve() catch |err| {
            self.outcome = err;
        };
    }

    fn serve(self: *H2Server) !void {
        const stream = try self.listener.accept(self.io);
        _ = self.accepted.fetchAdd(1, .monotonic);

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
            self.app.handler(),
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

const DnsFixture = struct {
    io: Io,
    socket: Io.net.Socket,

    fn start(io: Io) !DnsFixture {
        const address = Io.net.IpAddress.parseIp4("127.0.0.1", 0) catch return error.LoopbackUnavailable;
        const socket = address.bind(io, .{ .mode = .dgram }) catch return error.LoopbackUnavailable;
        return .{ .io = io, .socket = socket };
    }

    fn serverAddress(self: *const DnsFixture) Io.net.IpAddress {
        var result = self.socket.address;
        result.ip4.port = Io.net.IpAddress.getPort(self.socket.address);
        return result;
    }

    fn serve(self: *DnsFixture) void {
        defer self.socket.close(self.io);
        var query: [net.dns.max_query_size]u8 = undefined;
        while (true) {
            const incoming = self.socket.receive(self.io, &query) catch return;
            // A separate name is answered by silence so the same fixture can
            // prove both a successful DNS phase and a deadline failure.
            if (std.mem.indexOf(u8, incoming.data, "silent") != null) continue;
            const reply = buildAResponse(incoming.data) catch return;
            self.socket.send(self.io, &incoming.from, &reply) catch return;
        }
    }
};

fn questionEnd(query: []const u8) !usize {
    if (query.len < 12) return error.ShortQuery;
    var at: usize = 12;
    while (at < query.len) {
        const length = query[at];
        if (length == 0) {
            if (at + 5 > query.len) return error.ShortQuery;
            return at + 5;
        }
        if (length & 0xc0 != 0) return error.CompressedQuestion;
        at += 1 + length;
    }
    return error.ShortQuery;
}

fn buildAResponse(query: []const u8) ![512]u8 {
    const end = try questionEnd(query);
    const header_len = 12 + (end - 12) + 10 + 4;
    if (header_len > 512) return error.QueryTooLong;
    var out: [512]u8 = @splat(0);
    @memcpy(out[0..2], query[0..2]);
    out[2] = 0x81;
    out[3] = 0x80;
    @memcpy(out[4..6], query[4..6]);
    out[7] = 1; // one answer
    @memcpy(out[12..end], query[12..end]);
    const at = end;
    out[at] = 0xc0;
    out[at + 1] = 0x0c;
    out[at + 2] = 0;
    out[at + 3] = 1; // A
    out[at + 4] = 0;
    out[at + 5] = 1; // IN
    out[at + 6] = 0;
    out[at + 7] = 0;
    out[at + 8] = 0;
    out[at + 9] = 60;
    out[at + 10] = 0;
    out[at + 11] = 4;
    out[at + 12] = 127;
    out[at + 13] = 0;
    out[at + 14] = 0;
    out[at + 15] = 1;
    return out;
}

fn expectFailure(result: net.Result, expected: net.Failure) !void {
    switch (result) {
        .failed => |actual| if (actual != expected) return error.WrongFailure,
        else => return error.UnexpectedResult,
    }
}

fn runDnsPhase(allocator: std.mem.Allocator, io: Io, fixture: *DnsFixture) !void {
    var runtime = net.Runtime.init(allocator, .{ .max_active = 2, .max_pending = 2 });
    defer runtime.deinit(io);

    var good_buffer: [net.dns.max_response_size]u8 = undefined;
    var good: net.dns.Pipeline = .{
        .allocator = allocator,
        .name = "download.gate.test",
        .kind = .a,
        .server = fixture.serverAddress(),
        .response_buffer = &good_buffer,
    };
    const answer = try runtime.submit(io, good.steps(), timeoutAfter(5000));
    if (runtime.wait(io, answer) != .ok) return error.DnsLookupFailed;
    if (good.records.len != 1) return error.DnsRecordCount;
    try expectStrings("download.gate.test", good.records[0].name);
    try expectStrings("127.0.0.1", good.records[0].value);
    net.dns.freeRecords(allocator, good.records);

    var silent_buffer: [net.dns.max_response_size]u8 = undefined;
    var silent: net.dns.Pipeline = .{
        .allocator = allocator,
        .name = "silent.gate.test",
        .kind = .aaaa,
        .server = fixture.serverAddress(),
        .response_buffer = &silent_buffer,
    };
    const timed_out = try runtime.submit(io, silent.steps(), timeoutAfter(200));
    try expectFailure(runtime.wait(io, timed_out), error.OperationTimedOut);

    const canceled = try runtime.submit(io, silent.steps(), .none);
    runtime.cancel(io, canceled);
    try expectFailure(runtime.wait(io, canceled), error.Canceled);
    runtime.quiesce(io);
    if (runtime.counters.completions.load(.monotonic) != 3) return error.CompletionCount;
}

fn makeTar(allocator: std.mem.Allocator) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    var writer: archive.tar.Writer = .init(&out.writer, &.{}, .{});
    try writer.add(.{ .entry = .{ .name = "pkg", .kind = .directory, .mode = 0o755 } }, "");
    try writer.add(.{ .entry = .{ .name = manifest_name, .size = manifest_bytes.len, .mode = 0o644 } }, manifest_bytes);
    try writer.add(.{ .entry = .{ .name = data_name, .size = data_bytes.len, .mode = 0o644 } }, data_bytes);
    try writer.finish();
    return out.toOwnedSlice();
}

fn gzipPack(allocator: std.mem.Allocator, source: []const u8) ![]u8 {
    const encoded = try allocator.alloc(u8, compress.gzip.encode.maxCompressedLength(source.len));
    errdefer allocator.free(encoded);
    const len = try compress.gzip.encode.compress(source, encoded, .{});
    return allocator.realloc(encoded, len);
}

fn verifyHash(bytes: []const u8, expected: *const [32]u8) !void {
    var actual: [32]u8 = undefined;
    digest.hash.hash(.sha256, bytes, &actual);
    if (!std.mem.eql(u8, &actual, expected)) return error.HashMismatch;
}

fn fetchBody(
    pool: *http.client.pool.Pool,
    url: []const u8,
    address: Io.net.IpAddress,
    abort_body: bool,
) ![]u8 {
    const deadline = try deadlineAfter(10 * std.time.ns_per_s);
    var response = try pool.fetch(url, .{
        .method = .GET,
        .address = address,
        .deadline = deadline,
        .connect_deadline = deadline,
    });
    var body: std.Io.Writer.Allocating = .init(pool.config.allocator);
    errdefer body.deinit();
    _ = try response.body.reader.streamRemaining(&body.writer);
    if (abort_body) {
        response.body.abort();
        body.deinit();
        return &.{};
    }
    response.body.close();
    return body.toOwnedSlice();
}

fn runPooledDownloads(
    allocator: std.mem.Allocator,
    io: Io,
    address: Io.net.IpAddress,
    payload: []const u8,
    cancelled: []const u8,
) ![]u8 {
    var listener = try address.listen(io, .{ .mode = .stream, .reuse_address = true });
    defer listener.deinit(io);
    var server_address = address;
    server_address.setPort(listener.socket.address.getPort());

    var cert_buffer: [1024]u8 = undefined;
    var server: H2Server = .{
        .io = io,
        .allocator = allocator,
        .listener = &listener,
        .cert = try decodeBase64(&cert_buffer, h2_cert_b64),
        .scalar = try decodeBase64Scalar(h2_scalar_b64),
        .app = .{ .payload = payload, .cancelled = cancelled },
    };
    const server_thread = try std.Thread.spawn(.{}, H2Server.run, .{&server});
    defer server_thread.join();

    // The connector anchors the gate CA explicitly. The leaf's DNS-ID is
    // checked against h2_host; the trust guard below owns admission, SPKI
    // policy and the root-change rule for the transfer.
    var connector = http.tls.client.Connector.init(.{
        .trust = .{ .pem = h2_ca_pem },
        .alpn = &.{"h2"},
        .now_sec = fixture_now_sec,
    });
    var pool: http.client.pool.Pool = undefined;
    try pool.init(.{
        .allocator = allocator,
        .io = io,
        .tls = connector.handle(),
        .limits = .{ .max_idle_per_origin = 2, .max_active_per_origin = 8 },
    });
    defer pool.deinit();

    var payload_url: [160]u8 = undefined;
    const payload_text = try std.fmt.bufPrint(&payload_url, "https://{s}:{d}/payload", .{ h2_host, server_address.getPort() });
    var cancel_url: [160]u8 = undefined;
    const cancel_text = try std.fmt.bufPrint(&cancel_url, "https://{s}:{d}/cancelled", .{ h2_host, server_address.getPort() });

    const first = try fetchBody(&pool, payload_text, server_address, false);
    defer allocator.free(first);
    try expectStrings(payload, first);

    // Aborting one h2 stream sends RST_STREAM; the connection and its pool
    // bucket stay usable for the sibling that follows.
    const aborted = try fetchBody(&pool, cancel_text, server_address, true);
    if (aborted.len != 0) return error.AbortedBodyNotEmpty;

    const second = try fetchBody(&pool, payload_text, server_address, false);
    defer allocator.free(second);
    try expectStrings(payload, second);

    const stats = pool.stats();
    if (stats.dials != 1 or stats.shared_muxes != 1 or stats.origins != 1) return error.PoolNotShared;
    if (server.outcome) |err| return err;

    return allocator.dupe(u8, first);
}

fn decodeBase64Scalar(text: []const u8) ![32]u8 {
    var scalar: [32]u8 = undefined;
    try std.base64.standard.Decoder.decode(&scalar, text);
    return scalar;
}

fn freePort(io: Io) !u16 {
    const address = Io.net.IpAddress.parseIp4("127.0.0.1", 0) catch return error.LoopbackUnavailable;
    var server = try address.listen(io, .{ .mode = .stream, .reuse_address = false });
    defer server.deinit(io);
    return server.socket.address.getPort();
}

fn connectWithRetry(io: Io, port: u16) !Io.net.Stream {
    const address = Io.net.IpAddress.parseIp4("127.0.0.1", port) catch return error.LoopbackUnavailable;
    for (0..200) |_| {
        if (address.connect(io, .{ .mode = .stream })) |stream| return stream else |_| {
            _ = (Io.Timeout{ .duration = .{
                .raw = .fromMilliseconds(10),
                .clock = .awake,
            } }).sleep(io) catch return error.ServerNeverCameUp;
        }
    }
    return error.ServerNeverCameUp;
}

fn runTls12Peer(
    allocator: std.mem.Allocator,
    io: Io,
    peer: []const u8,
    cert_path: []const u8,
    key_path: []const u8,
) !void {
    const port = try freePort(io);
    const port_text = try std.fmt.allocPrint(allocator, "{d}", .{port});
    defer allocator.free(port_text);
    var server = try std.process.spawn(io, .{
        .argv = &.{
            peer,      "s_server", "-tls1_2", "-cipher",
            "ECDHE-ECDSA-AES128-GCM-SHA256", "-key",    key_path,
            "-cert",   cert_path,  "-port",  port_text,
            "-www",    "-alpn",    "http/1.1", "-quiet",
        },
        .stdout = .ignore,
        .stderr = .ignore,
    });
    defer if (server.id != null) server.kill(io);

    const stream = try connectWithRetry(io, port);
    defer stream.close(io);

    var anchors = try http.tls.anchors.build(allocator, h2_ca_pem, fixture_now_sec);
    defer anchors.deinit(allocator);
    var out: [tls.tls12.Client.max_out_len]u8 = undefined;
    var storage: [2 * tls.RecordBuffer.min_storage]u8 = @splat(0);
    var rb: tls.RecordBuffer = .init(&storage);
    var client: tls.tls12.Client = .init(.{
        .host_name = tls12_host,
        .client_random = @splat(0x5a),
        .alpn_protocols = &.{"http/1.1"},
        .root_ca = &anchors,
        .now_sec = fixture_now_sec,
    });
    defer client.deinit();

    const hello = try client.start(&out);
    try tls.io.writeAll(io, stream, hello);
    var connected = false;
    for (0..512) |_| {
        if (try tls.io.fill(io, stream, &rb) == 0) return error.Tls12ServerClosed;
        while (try rb.next()) |record| {
            const event = try client.handleRecord(record, &out);
            switch (event) {
                .write => |wire| try tls.io.writeAll(io, stream, wire),
                .connected => connected = true,
                .alert => return error.Tls12PeerAlert,
                else => {},
            }
        }
        if (connected) break;
    }
    if (!client.isConnected()) return error.Tls12HandshakeIncomplete;
    const alpn = client.selectedAlpnProtocol() orelse return error.Tls12NoAlpn;
    try expectStrings("http/1.1", alpn);

    const sealed = try client.sendApplicationData(tls12_request, &out);
    try tls.io.writeAll(io, stream, sealed);
    var response: [8192]u8 = undefined;
    var used: usize = 0;
    for (0..512) |_| {
        if (try tls.io.fill(io, stream, &rb) == 0) break;
        while (try rb.next()) |record| {
            const event = try client.handleRecord(record, &out);
            switch (event) {
                .application_data => |data| {
                    if (used + data.len > response.len) return error.Tls12ResponseTooLong;
                    @memcpy(response[used..][0..data.len], data);
                    used += data.len;
                },
                .alert, .closed => {},
                else => {},
            }
        }
        if (std.mem.indexOf(u8, response[0..used], "HTTP/1.0 200") != null) break;
    }
    if (std.mem.indexOf(u8, response[0..used], "HTTP/1.0 200") == null) return error.Tls12ResponseMissing;
}

fn runTls12Client(allocator: std.mem.Allocator, io: Io, cert_path: []const u8, key_path: []const u8) !void {
    // The client requires the extended master secret (RFC 7627). Some system
    // openssl binaries are LibreSSL builds that omit it, so try the known
    // OpenSSL peers in order and require a complete conversation from one.
    const peers = if (builtin.os.tag == .macos)
        @import("peer_darwin.zig").candidates
    else if (builtin.os.tag == .linux)
        @import("peer_linux.zig").candidates
    else
        @compileError("the M3 gate supports macOS and Linux hosts only");
    var last: anyerror = error.OpenSslUnavailable;
    for (peers) |peer| {
        if (std.fs.path.isAbsolute(peer)) {
            Io.Dir.cwd().access(io, peer, .{}) catch continue;
        }
        runTls12Peer(allocator, io, peer, cert_path, key_path) catch |err| {
            last = err;
            continue;
        };
        return;
    }
    return last;
}

fn verifyExtracted(io: Io, allocator: std.mem.Allocator, root: rootfs.Root) !void {
    const manifest_path = try std.fs.path.join(allocator, &.{ "out", manifest_name });
    defer allocator.free(manifest_path);
    const manifest = try root.readAlloc(io, allocator, manifest_path, 4096);
    defer allocator.free(manifest);
    try expectStrings(manifest_bytes, manifest);

    const data_path = try std.fs.path.join(allocator, &.{ "out", data_name });
    defer allocator.free(data_path);
    const data = try root.readAlloc(io, allocator, data_path, 4096);
    defer allocator.free(data);
    try expectStrings(data_bytes, data);
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    var rt = try zio.Runtime.init(allocator, .{ .executors = .exact(2) });
    defer rt.deinit();
    const io = rt.io();

    // The h2 mux owns its TLS transport on a dedicated thread, so the pool
    // and the TLS 1.2 driver need a threaded Io. The bounded DNS phase runs
    // on zio's Io; both are part of the same consumer.
    var threaded: Io.Threaded = .init(allocator, .{});
    defer threaded.deinit();
    const net_io = threaded.io();

    const cwd = Io.Dir.cwd();
    try cwd.deleteTree(io, "m3-scratch");
    try cwd.createDirPath(io, "m3-scratch/trust");
    try cwd.writeFile(io, .{ .sub_path = roots_name, .data = h2_ca_pem });
    try cwd.writeFile(io, .{ .sub_path = policy_name, .data = policy_text });
    try cwd.writeFile(io, .{ .sub_path = tls12_cert_name, .data = tls12_cert_pem });
    try cwd.writeFile(io, .{ .sub_path = tls12_key_name, .data = tls12_key_pem });
    try cwd.deleteTree(io, "m3-root");
    try cwd.createDirPath(io, "m3-root");
    const root_path = try cwd.realPathFileAlloc(io, "m3-root", allocator);
    defer allocator.free(root_path);
    var root = try rootfs.Root.open(root_path);
    defer root.close();

    const tar = try makeTar(allocator);
    defer allocator.free(tar);
    const payload = try gzipPack(allocator, tar);
    defer allocator.free(payload);
    var expected_hash: [32]u8 = undefined;
    digest.hash.hash(.sha256, payload, &expected_hash);

    var guard = try trust.Guard.init(allocator, io, .{
        .policy_file = policy_name,
        .roots = .{ .custom = roots_name },
    });
    defer guard.deinit();
    var admission = try guard.admit();
    var der_buffer: [1024]u8 = undefined;
    const leaf = try decodeBase64(&der_buffer, h2_cert_b64);
    try admission.checkChain(leaf, &.{}, true);
    try admission.finishHandshake();

    var dns_fixture = try DnsFixture.start(io);
    var dns_task = try io.concurrent(DnsFixture.serve, .{&dns_fixture});
    defer dns_task.cancel(io);
    try runDnsPhase(allocator, io, &dns_fixture);

    const listen_address: Io.net.IpAddress = try .parseLiteral("127.0.0.1:0");
    const cancelled_bytes = "stream reset on one h2 stream\n";
    const downloaded = try runPooledDownloads(
        allocator,
        net_io,
        listen_address,
        payload,
        cancelled_bytes,
    );
    defer allocator.free(downloaded);
    try verifyHash(downloaded, &expected_hash);
    var tampered = try allocator.dupe(u8, downloaded);
    defer allocator.free(tampered);
    tampered[tampered.len / 2] ^= 0x01;
    if (verifyHash(tampered, &expected_hash)) |_| return error.HashCheckIgnored else |err| {
        if (err != error.HashMismatch) return err;
    }
    admission.complete();

    try runTls12Client(allocator, net_io, tls12_cert_name, tls12_key_name);

    const decoded = try allocator.alloc(u8, tar.len);
    defer allocator.free(decoded);
    const decoded_len = try compress.gzip.decode.decompress(downloaded, decoded);
    if (decoded_len != tar.len) return error.DecompressLengthMismatch;
    try expectStrings(tar, decoded);

    var budget = extract.budget.Budget.init(.{}, null);
    const report = try extract.extract(io, allocator, .{
        .root = root,
        .destination = "out",
        .archive = downloaded,
        .compression = .gzip,
        .budget = &budget,
    });
    if (report.entries != 3 or report.files != 2) return error.ReportMismatch;
    try verifyExtracted(io, allocator, root);

    // The admitted transfer stays valid; a later admission does not.
    const changed = h2_ca_pem ++ "changed\n";
    try cwd.writeFile(io, .{ .sub_path = roots_name, .data = changed });
    if (guard.admit()) |_| return error.RootChangeIgnored else |err| {
        if (err != error.RootsChanged) return err;
    }

    std.debug.print("{s}", .{success_line});
}
