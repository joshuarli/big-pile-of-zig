//! M3 gate: a package downloader built only from exported packages.
//!
//! The composed transfer is one absolute deadline from DNS through connect,
//! handshake, two overlapping h2 streams and extraction: the A record from a
//! loopback DNS fixture becomes the connection address, roots released by one
//! trust admission verify the TLS peer, the chain observed from that peer is
//! checked by the same admission, one h2 stream is reset while its body is
//! still in flight and its sibling finishes, and the admitted transfer is
//! hash-checked, decompressed and extracted into a rooted destination.
//! Separate component checks cover the TLS 1.2 peer, DNS timeout and cancel,
//! a refused changed identity, a root-file change and partial-extraction
//! cleanup. The only line printed on success is the one gate.sh asserts.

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
const changed_host = "changed.server.test";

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

fn decodeBase64Scalar(text: []const u8) ![32]u8 {
    var scalar: [32]u8 = undefined;
    try std.base64.standard.Decoder.decode(&scalar, text);
    return scalar;
}

/// The one absolute instant shared by DNS, connect, handshake and transfer.
fn deadlineAfter(io: Io, nanoseconds: u64) Io.Timestamp {
    return .fromNanoseconds(Io.Timestamp.now(io, .awake).nanoseconds + @as(i96, @intCast(nanoseconds)));
}

fn dnsTimeout(at: Io.Timestamp) Io.Timeout {
    return .{ .deadline = at.withClock(.awake) };
}

fn httpDeadline(at: Io.Timestamp) !time.OptionalTimestamp {
    const nanoseconds = @as(u64, @intCast(at.nanoseconds));
    return time.OptionalTimestamp.init(.fromNanoseconds(nanoseconds));
}

/// Bundles the DER roots released by one admission, so certificate anchor
/// selection is driven by trust state rather than by a separate hard-coded PEM.
fn bundleFromRoots(
    allocator: std.mem.Allocator,
    roots: []const []const u8,
    now_sec: i64,
) !std.crypto.Certificate.Bundle {
    var bundle: std.crypto.Certificate.Bundle = .empty;
    errdefer bundle.deinit(allocator);
    for (roots) |der| {
        const at: u32 = @intCast(bundle.bytes.items.len);
        try bundle.bytes.appendSlice(allocator, der);
        try bundle.parseCert(allocator, at, now_sec);
    }
    if (bundle.map.count() == 0) return error.NoTrustAnchors;
    return bundle;
}

const Handler = http.h2.engine.Handler;
const ServerApp = struct {
    payload: []const u8,
    cancelled: []const u8,
    big: []const u8,
    tampered: []const u8,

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
        else if (std.mem.endsWith(u8, path, "/big"))
            app.big
        else if (std.mem.endsWith(u8, path, "/tampered"))
            app.tampered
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

const ConnectionWorker = struct {
    server: *H2Server,
    stream: Io.net.Stream,

    fn run(worker: *ConnectionWorker) void {
        defer worker.server.allocator.destroy(worker);
        worker.server.serveOne(worker.stream) catch |err| switch (err) {
            error.EndOfStream,
            error.ReadFailed,
            error.ConnectionResetByPeer,
            error.TlsAlertReceived,
            error.HandshakeProtocolError,
            => {},
            else => worker.server.outcome = err,
        };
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
    stopping: std.atomic.Value(bool) = .init(false),
    workers: std.ArrayList(std.Thread) = .empty,

    fn run(self: *H2Server) void {
        self.serve() catch |err| {
            self.outcome = err;
        };
    }

    fn serve(self: *H2Server) !void {
        defer {
            for (self.workers.items) |thread| thread.join();
            self.workers.deinit(self.allocator);
        }
        while (!self.stopping.load(.acquire)) {
            const stream = self.listener.accept(self.io) catch break;
            if (self.stopping.load(.acquire)) {
                stream.close(self.io);
                break;
            }
            _ = self.accepted.fetchAdd(1, .monotonic);
            const worker = try self.allocator.create(ConnectionWorker);
            errdefer self.allocator.destroy(worker);
            worker.* = .{ .server = self, .stream = stream };
            const thread = try std.Thread.spawn(.{}, ConnectionWorker.run, .{worker});
            errdefer thread.join();
            try self.workers.append(self.allocator, thread);
        }
    }

    fn serveOne(self: *H2Server, stream: Io.net.Stream) !void {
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
            // A separate name is answered by silence so a component check can
            // prove the deadline while the composed transfer uses the A answer.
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

fn expectDrained(io: Io, runtime: *net.Runtime) !void {
    switch (runtime.quiesceResult(io)) {
        .drained => {},
        .incomplete => |pending| {
            std.debug.print(
                "gate M3: quiesce incomplete: retained={d} live_tasks={d} live_timers={d} in_flight={d}\n",
                .{ pending.retained, pending.live_tasks, pending.live_timers, pending.in_flight },
            );
            return error.QuiesceIncomplete;
        },
        .timed_out => |pending| {
            std.debug.print(
                "gate M3: quiesce timed out: retained={d} live_tasks={d} live_timers={d} in_flight={d}\n",
                .{ pending.retained, pending.live_tasks, pending.live_timers, pending.in_flight },
            );
            return error.QuiesceTimedOut;
        },
    }
}

/// Composed DNS stage: the returned address is the A record value and is fed
/// into the connector as the endpoint for the h2 connection.
fn resolveTransferAddress(
    allocator: std.mem.Allocator,
    io: Io,
    fixture: *DnsFixture,
    at: Io.Timestamp,
    port: u16,
) !Io.net.IpAddress {
    var runtime = net.Runtime.init(allocator, .{ .max_active = 2, .max_pending = 2 });
    defer runtime.deinit(io);

    var answer_buffer: [net.dns.max_response_size]u8 = undefined;
    var lookup: net.dns.Pipeline = .{
        .allocator = allocator,
        .name = h2_host,
        .kind = .a,
        .server = fixture.serverAddress(),
        .response_buffer = &answer_buffer,
    };
    const handle = try runtime.submit(io, lookup.steps(), dnsTimeout(at));
    if (runtime.wait(io, handle) != .ok) return error.DnsLookupFailed;
    if (!runtime.retire(io, handle)) return error.HandleNotRetired;
    try expectDrained(io, &runtime);
    if (lookup.records.len != 1) return error.DnsRecordCount;
    try expectStrings(h2_host, lookup.records[0].name);
    const address = Io.net.IpAddress.parseIp4(lookup.records[0].value, port) catch
        return error.DnsAddressUnusable;
    net.dns.freeRecords(allocator, lookup.records);
    return address;
}

/// DNS timeout and cancellation are component checks, not transfer evidence.
fn dnsComponentChecks(allocator: std.mem.Allocator, io: Io, fixture: *DnsFixture) !void {
    var runtime = net.Runtime.init(allocator, .{ .max_active = 2, .max_pending = 2 });
    defer runtime.deinit(io);

    var silent_buffer: [net.dns.max_response_size]u8 = undefined;
    var silent: net.dns.Pipeline = .{
        .allocator = allocator,
        .name = "silent.gate.test",
        .kind = .aaaa,
        .server = fixture.serverAddress(),
        .response_buffer = &silent_buffer,
    };
    const timed_out = try runtime.submit(io, silent.steps(), dnsTimeout(deadlineAfter(io, 200 * std.time.ns_per_ms)));
    try expectFailure(runtime.wait(io, timed_out), error.OperationTimedOut);
    if (!runtime.retire(io, timed_out)) return error.HandleNotRetired;

    const canceled = try runtime.submit(io, silent.steps(), .none);
    runtime.cancel(io, canceled);
    try expectFailure(runtime.wait(io, canceled), error.Canceled);
    if (!runtime.retire(io, canceled)) return error.HandleNotRetired;
    try expectDrained(io, &runtime);
    if (runtime.counters.completions.load(.monotonic) != 2) return error.CompletionCount;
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

const ChainClient = tls_std.ClientWith(.{
    .peer_chain_storage = tls_std.core.ClientHandshake.recommended_handshake_storage,
});

fn connectChainClient(
    client: *ChainClient,
    io: Io,
    address: Io.net.IpAddress,
    host: []const u8,
    bundle: *const std.crypto.Certificate.Bundle,
) !void {
    const stream = try address.connect(io, .{ .mode = .stream });
    // `connect` takes ownership of the socket and closes it on every failure.
    try client.connect(io, stream, .{
        .host = host,
        .verify = .{ .bundle = bundle },
        .alpn = &.{"h2"},
    });
}

/// Applies the admitted policy to the chain actually presented by the peer.
fn admitObservedChain(
    io: Io,
    allocator: std.mem.Allocator,
    address: Io.net.IpAddress,
    leaf_der: []const u8,
    bundle: *const std.crypto.Certificate.Bundle,
    admission: trust.Admission,
) !void {
    var client: ChainClient = undefined;
    try connectChainClient(&client, io, address, h2_host, bundle);
    defer client.deinit();
    const info = client.info();
    if (info.peer_chain.len == 0) return error.NoObservedChain;
    try expectStrings(leaf_der, info.peer_chain[0]);

    const leaf = try allocator.dupe(u8, info.peer_chain[0]);
    defer allocator.free(leaf);
    var intermediates = try allocator.alloc([]const u8, info.peer_chain.len - 1);
    defer allocator.free(intermediates);
    var filled: usize = 0;
    defer for (intermediates[0..filled]) |cert| allocator.free(cert);
    for (info.peer_chain[1..], 0..) |cert, index| {
        intermediates[index] = try allocator.dupe(u8, cert);
        filled += 1;
    }
    try admission.checkChain(leaf, intermediates, true);
    try admission.finishHandshake();
}

/// A changed DNS-ID on the same admitted root must be refused before transfer.
fn expectRefusedIdentity(
    io: Io,
    address: Io.net.IpAddress,
    bundle: *const std.crypto.Certificate.Bundle,
) !void {
    var client: ChainClient = undefined;
    connectChainClient(&client, io, address, changed_host, bundle) catch |err| {
        if (err != error.CertificateHostMismatch) return err;
        return;
    };
    client.deinit();
    return error.ChangedIdentityAccepted;
}

fn readAll(allocator: std.mem.Allocator, body: http.client.Body) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    while (true) {
        var buffer: [4096]u8 = undefined;
        var writer: Io.Writer = .fixed(&buffer);
        const n = body.reader.stream(&writer, .limited(buffer.len)) catch |err| switch (err) {
            error.EndOfStream => break,
            else => return err,
        };
        if (n == 0) break;
        try out.appendSlice(allocator, buffer[0..n]);
    }
    return out.toOwnedSlice(allocator);
}

const Pool = http.client.pool.Pool;

fn openBody(pool: *Pool, url: []const u8, address: Io.net.IpAddress) !http.client.Response {
    // No per-request deadline: the pool's one absolute deadline covers the
    // dial, the handshake and every later read on this connection.
    return pool.fetch(url, .{ .method = .GET, .address = address });
}

/// Two overlapping streams: the sibling submits first, the doomed stream
/// reads a prefix of a large body and is reset while that body is unfinished,
/// and the sibling then completes on the surviving connection.
const Overlap = struct {
    io: Io,
    pool: *Pool,
    address: Io.net.IpAddress,
    url_payload: []const u8,
    url_big: []const u8,
    payload: []const u8,
    big_len: usize,
    submitted: std.atomic.Value(bool) = .init(false),
    canceled: *std.atomic.Value(bool),
    cancel: bool = false,
    err: ?anyerror = null,

    fn waitFor(io: Io, flag: *std.atomic.Value(bool)) !void {
        const limit = Io.Timestamp.now(io, .awake).nanoseconds + 10 * std.time.ns_per_s;
        while (!flag.load(.acquire)) {
            if (Io.Timestamp.now(io, .awake).nanoseconds > limit) return error.OverlapTimedOut;
            std.Thread.yield() catch return error.OverlapTimedOut;
        }
    }

    fn run(self: *Overlap) void {
        const url = if (self.cancel) self.url_big else self.url_payload;
        var response = openBody(self.pool, url, self.address) catch |err| {
            self.err = err;
            return;
        };
        if (self.cancel) {
            var prefix: [512]u8 = undefined;
            var writer: Io.Writer = .fixed(&prefix);
            const got = response.body.reader.stream(&writer, .limited(prefix.len)) catch |err| {
                self.err = err;
                response.body.abort();
                self.canceled.store(true, .release);
                return;
            };
            if (got != prefix.len or self.big_len <= prefix.len) {
                self.err = error.BodyNotInProgress;
            }
            response.body.abort();
            self.canceled.store(true, .release);
            return;
        }
        self.submitted.store(true, .release);
        waitFor(self.io, self.canceled) catch |err| {
            self.err = err;
            response.body.abort();
            return;
        };
        if (self.err != null) return;
        const body = readAll(self.pool.config.allocator, response.body) catch |err| {
            self.err = err;
            response.body.abort();
            return;
        };
        defer self.pool.config.allocator.free(body);
        response.body.close();
        if (!std.mem.eql(u8, body, self.payload)) self.err = error.SiblingBodyMismatch;
    }
};

/// A blocking accept in another thread is not woken by shutdown or close on
/// every supported platform. Mark the server stopping, then deliver one
/// loopback connection so accept returns and the loop observes the flag. The
/// listener stays open until the server thread has joined.
fn wakeListener(io: Io, listener: *Io.net.Server, server: *H2Server) void {
    server.stopping.store(true, .release);
    var stream: Io.net.Stream = .{
        .socket = .{ .handle = listener.socket.handle, .address = listener.socket.address },
    };
    _ = stream.shutdown(io, .both) catch null;
    var probe = listener.socket.address.connect(io, .{ .mode = .stream }) catch return;
    probe.close(io);
}

fn runPooledTransfer(
    allocator: std.mem.Allocator,
    io: Io,
    dns_io: Io,
    fixture: *DnsFixture,
    listen_address: Io.net.IpAddress,
    at: Io.Timestamp,
    payload: []const u8,
    cancelled_bytes: []const u8,
    big: []const u8,
    tampered: []const u8,
    bundle: *const std.crypto.Certificate.Bundle,
    root: rootfs.Root,
    expected_hash: *const [32]u8,
) ![]u8 {
    var listener = try listen_address.listen(io, .{ .mode = .stream, .reuse_address = true });
    var listener_open = true;
    var pool_open = false;
    var server_thread: ?std.Thread = null;
    var cleanup_done = false;
    var cert_buffer: [1024]u8 = undefined;
    var server: H2Server = .{
        .io = io,
        .allocator = allocator,
        .listener = &listener,
        .cert = try decodeBase64(&cert_buffer, h2_cert_b64),
        .scalar = try decodeBase64Scalar(h2_scalar_b64),
        .app = .{ .payload = payload, .cancelled = cancelled_bytes, .big = big, .tampered = tampered },
    };
    defer {
        if (!cleanup_done) {
            if (listener_open) wakeListener(io, &listener, &server);
            if (server_thread) |thread| thread.join();
            if (listener_open) listener.deinit(io);
        }
    }
    var bound_address = listen_address;
    bound_address.setPort(listener.socket.address.getPort());
    // The connection endpoint is the A record answered for the URL host.
    const address = try resolveTransferAddress(allocator, dns_io, fixture, at, bound_address.getPort());

    server_thread = try std.Thread.spawn(.{}, H2Server.run, .{&server});

    // The leaf the server presents, checked below against the observed chain.
    var leaf_buffer: [1024]u8 = undefined;
    const leaf_der = try decodeBase64(&leaf_buffer, h2_cert_b64);

    var connector = http.tls.client.Connector.init(.{
        .trust = .{ .bundle = bundle },
        .alpn = &.{"h2"},
        .now_sec = fixture_now_sec,
    });
    var pool: Pool = undefined;
    defer if (!cleanup_done and pool_open) pool.deinit();
    try pool.init(.{
        .allocator = allocator,
        .io = io,
        .tls = connector.handle(),
        .limits = .{ .max_idle_per_origin = 2, .max_active_per_origin = 8 },
        .deadline = try httpDeadline(at),
        .connect_deadline = try httpDeadline(at),
    });
    pool_open = true;

    var payload_url: [160]u8 = undefined;
    const payload_text = try std.fmt.bufPrint(&payload_url, "https://{s}:{d}/payload", .{ h2_host, address.getPort() });
    var big_url: [160]u8 = undefined;
    const big_text = try std.fmt.bufPrint(&big_url, "https://{s}:{d}/big", .{ h2_host, address.getPort() });
    var tampered_url: [160]u8 = undefined;
    const tampered_text = try std.fmt.bufPrint(&tampered_url, "https://{s}:{d}/tampered", .{ h2_host, address.getPort() });

    const exchange = runOverlapStage(
        allocator,
        io,
        &pool,
        address,
        leaf_der,
        bundle,
        payload_text,
        big_text,
        tampered_text,
        payload,
        big,
        root,
        expected_hash,
    );
    // The pool releases the h2 connection before the server stops accepting,
    // so each worker can finish on every path, including an early return.
    if (pool_open) {
        pool.deinit();
        pool_open = false;
    }
    if (listener_open) wakeListener(io, &listener, &server);
    if (server_thread) |thread| {
        thread.join();
        server_thread = null;
    }
    if (listener_open) {
        listener.deinit(io);
        listener_open = false;
    }
    cleanup_done = true;
    const result = try exchange;
    if (server.outcome) |err| return err;
    if (server.accepted.load(.monotonic) < 3) return error.ServerConnectionsMissing;
    return result;
}

fn runOverlapStage(
    allocator: std.mem.Allocator,
    io: Io,
    pool: *Pool,
    address: Io.net.IpAddress,
    leaf_der: []const u8,
    bundle: *const std.crypto.Certificate.Bundle,
    payload_text: []const u8,
    big_text: []const u8,
    tampered_text: []const u8,
    payload: []const u8,
    big: []const u8,
    root: rootfs.Root,
    expected_hash: *const [32]u8,
) ![]u8 {
    var first = try openBody(pool, payload_text, address);
    const first_body = try readAll(allocator, first.body);
    defer allocator.free(first_body);
    first.body.close();
    try expectStrings(payload, first_body);

    var cancel_signal = std.atomic.Value(bool).init(false);
    var sibling = Overlap{
        .io = io,
        .pool = pool,
        .address = address,
        .url_payload = payload_text,
        .url_big = big_text,
        .payload = payload,
        .big_len = big.len,
        .canceled = &cancel_signal,
    };
    var doomed = Overlap{
        .io = io,
        .pool = pool,
        .address = address,
        .url_payload = payload_text,
        .url_big = big_text,
        .payload = payload,
        .big_len = big.len,
        .canceled = &cancel_signal,
        .cancel = true,
    };
    var sibling_thread: ?std.Thread = try std.Thread.spawn(.{}, Overlap.run, .{&sibling});
    defer if (sibling_thread) |thread| thread.join();
    try Overlap.waitFor(io, &sibling.submitted);
    var doomed_thread: ?std.Thread = try std.Thread.spawn(.{}, Overlap.run, .{&doomed});
    defer if (doomed_thread) |thread| thread.join();
    sibling_thread.?.join();
    sibling_thread = null;
    doomed_thread.?.join();
    doomed_thread = null;
    if (sibling.err) |err| return err;
    if (doomed.err) |err| return err;

    // The surviving sibling is the reuse evidence: its body completed on the
    // one connection after the other stream was reset mid-body.
    const stats = pool.stats();
    if (stats.dials != 1 or stats.shared_muxes != 1 or stats.origins != 1) return error.PoolNotShared;

    try streamedExtraction(allocator, io, pool, address, payload_text, tampered_text, payload, root, expected_hash);
    const reused = pool.stats();
    if (reused.dials != 1 or reused.shared_muxes != 1) return error.PoolNotShared;

    // The chain presented by this same peer is admitted and identity-bound.
    // A second connection is only used to observe the DER chain from the wire;
    // the pooled transfer above verified it against the same admitted roots.
    var guard = try trust.Guard.init(allocator, io, .{
        .policy_file = policy_name,
        .roots = .{ .custom = roots_name },
    });
    defer guard.deinit();
    var admission = try guard.admit();
    try admitObservedChain(io, allocator, address, leaf_der, bundle, admission);
    try expectRefusedIdentity(io, address, bundle);
    admission.complete();

    return allocator.dupe(u8, first_body);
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

fn expectNoStaging(io: Io, root: rootfs.Root) !void {
    var dir: Io.Dir = .{ .handle = root.fd };
    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        if (std.mem.startsWith(u8, entry.name, ".xsh-extract-")) return error.StagingLeftBehind;
    }
}

/// Hashes a body as it is read and refuses its last byte when the digest
/// differs, so a consumer that only publishes after its source ends cleanly
/// never publishes a body that fails the check.
const Verified = struct {
    iface: Io.Reader,
    inner: *Io.Reader,
    sha: std.crypto.hash.sha2.Sha256 = .init(.{}),
    seen: usize = 0,
    expected_len: usize,
    expected: *const [32]u8,
    mismatch: bool = false,

    fn init(self: *Verified, inner: *Io.Reader, expected_len: usize, expected: *const [32]u8) void {
        self.* = .{
            .iface = .{ .vtable = &.{ .stream = stream }, .buffer = &.{}, .seek = 0, .end = 0 },
            .inner = inner,
            .expected_len = expected_len,
            .expected = expected,
        };
    }

    fn stream(reader: *Io.Reader, writer: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        const self: *Verified = @alignCast(@fieldParentPtr("iface", reader));
        var chunk: [4096]u8 = undefined;
        var into: Io.Writer = .fixed(limit.slice(&chunk));
        _ = self.inner.stream(&into, .unlimited) catch |err| switch (err) {
            error.WriteFailed => {},
            else => |other| return other,
        };
        const got = into.buffered();
        self.sha.update(got);
        self.seen += got.len;
        if (self.seen > self.expected_len) {
            self.mismatch = true;
            return error.ReadFailed;
        }
        if (self.seen == self.expected_len) {
            var actual: [32]u8 = undefined;
            self.sha.final(&actual);
            if (!std.mem.eql(u8, &actual, self.expected)) {
                self.mismatch = true;
                return error.ReadFailed;
            }
        }
        try writer.writeAll(got);
        return got.len;
    }
};

/// Streams two h2 bodies on the pooled connection through a verifying hasher
/// straight into `extract.extractFrom`: nothing holds a whole body. The good
/// body publishes `streamed`; the tampered one, whose gzip header MTIME is
/// flipped so its CRC still matches, fails the digest on its last byte and
/// publishes nothing. Its stream is abandoned and the connection keeps
/// serving.
fn streamedExtraction(
    allocator: std.mem.Allocator,
    io: Io,
    pool: *Pool,
    address: Io.net.IpAddress,
    payload_text: []const u8,
    tampered_text: []const u8,
    payload: []const u8,
    root: rootfs.Root,
    expected_hash: *const [32]u8,
) !void {
    {
        var response = try openBody(pool, payload_text, address);
        var verified: Verified = undefined;
        verified.init(response.body.reader, payload.len, expected_hash);
        var budget = extract.budget.Budget.init(.{}, null);
        const report = extract.extractFrom(io, allocator, .{
            .root = root,
            .destination = "streamed",
            .compression = .gzip,
            .budget = &budget,
        }, &verified.iface) catch |err| {
            response.body.abort();
            return err;
        };
        response.body.close();
        if (report.entries != 3 or report.files != 2) return error.ReportMismatch;
        if (verified.seen != payload.len or verified.mismatch) return error.StreamedHashMismatch;
        const manifest_path = try std.fs.path.join(allocator, &.{ "streamed", manifest_name });
        defer allocator.free(manifest_path);
        const manifest = try root.readAlloc(io, allocator, manifest_path, 4096);
        defer allocator.free(manifest);
        try expectStrings(manifest_bytes, manifest);
    }
    {
        var response = try openBody(pool, tampered_text, address);
        var verified: Verified = undefined;
        verified.init(response.body.reader, payload.len, expected_hash);
        var budget = extract.budget.Budget.init(.{}, null);
        const outcome = extract.extractFrom(io, allocator, .{
            .root = root,
            .destination = "streamed-tampered",
            .compression = .gzip,
            .budget = &budget,
        }, &verified.iface);
        response.body.abort();
        if (outcome) |_| return error.TamperedPublished else |err| switch (err) {
            error.Corrupt, error.IoFailed => {},
            else => return err,
        }
        if (!verified.mismatch) return error.HashCheckIgnored;
        if (root.exists(io, "streamed-tampered")) return error.PartialPublication;
        try expectNoStaging(io, root);
    }
    var again = try openBody(pool, payload_text, address);
    const body = try readAll(allocator, again.body);
    defer allocator.free(body);
    again.body.close();
    try expectStrings(payload, body);
}

fn expectPartialExtractionCleanup(
    io: Io,
    allocator: std.mem.Allocator,
    root: rootfs.Root,
    downloaded: []const u8,
) !void {
    const tampered = try allocator.dupe(u8, downloaded);
    defer allocator.free(tampered);
    tampered[tampered.len - 1] ^= 0x01;
    const destination = "out-partial";
    var budget = extract.budget.Budget.init(.{}, null);
    _ = extract.extract(io, allocator, .{
        .root = root,
        .destination = destination,
        .archive = tampered,
        .compression = .gzip,
        .budget = &budget,
    }) catch |err| {
        if (err != error.Corrupt) return err;
        if (root.exists(io, destination)) return error.PartialPublication;
        try expectNoStaging(io, root);
        return;
    };
    return error.PartialAccepted;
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

    const big = try allocator.alloc(u8, 256 * 1024);
    defer allocator.free(big);
    for (big, 0..) |*byte, index| byte.* = @intCast(index % 251);

    // One admission supplies the anchors used by the pooled TLS connection.
    var guard = try trust.Guard.init(allocator, io, .{
        .policy_file = policy_name,
        .roots = .{ .custom = roots_name },
    });
    defer guard.deinit();
    var admission = try guard.admit();
    const der_roots = try admission.guard.roots(allocator);
    defer {
        for (der_roots) |der| allocator.free(der);
        allocator.free(der_roots);
    }
    var bundle = try bundleFromRoots(allocator, der_roots, fixture_now_sec);
    defer bundle.deinit(allocator);

    var dns_fixture = try DnsFixture.start(io);
    var dns_task = try io.concurrent(DnsFixture.serve, .{&dns_fixture});
    defer dns_task.cancel(io);
    try dnsComponentChecks(allocator, io, &dns_fixture);

    // The single absolute deadline for DNS, connect, handshake and transfer.
    const transfer_at = deadlineAfter(io, 20 * std.time.ns_per_s);
    const listen_address: Io.net.IpAddress = try .parseLiteral("127.0.0.1:0");
    const cancelled_bytes = "stream reset on one h2 stream\n";

    const tampered_payload = try allocator.dupe(u8, payload);
    defer allocator.free(tampered_payload);
    tampered_payload[4] ^= 0x01;

    const downloaded = try runPooledTransfer(
        allocator,
        net_io,
        io,
        &dns_fixture,
        listen_address,
        transfer_at,
        payload,
        cancelled_bytes,
        big,
        tampered_payload,
        &bundle,
        root,
        &expected_hash,
    );
    defer allocator.free(downloaded);
    try verifyHash(downloaded, &expected_hash);
    var tampered = try allocator.dupe(u8, downloaded);
    defer allocator.free(tampered);
    tampered[tampered.len / 2] ^= 0x01;
    if (verifyHash(tampered, &expected_hash)) |_| return error.HashCheckIgnored else |err| {
        if (err != error.HashMismatch) return err;
    }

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
    try expectPartialExtractionCleanup(io, allocator, root, downloaded);

    // The admitted transfer stays valid; a later admission does not.
    const changed = h2_ca_pem ++ "changed\n";
    try cwd.writeFile(io, .{ .sub_path = roots_name, .data = changed });
    if (guard.admit()) |_| return error.RootChangeIgnored else |err| {
        if (err != error.RootsChanged) return err;
    }

    std.debug.print("{s}", .{success_line});
}
