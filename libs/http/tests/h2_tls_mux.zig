//! Standalone consumer: multiplexed h2 over TLS from exported modules.
//!
//! A loopback TLS server serves concurrent streams on one connection. The
//! client dials through `http.tls.Connector`, hands the transport to
//! `http.h2.client.tls_mux.Mux`, and drives requests from several threads.
//! Every assertion here is about observable behavior: twenty streams finish
//! on one connection, cancelling one leaves its siblings and the connection
//! usable, and a reader that stops draining its body cannot stall the others.

const std = @import("std");
const testing = std.testing;
const Io = std.Io;

const http = @import("http");
const tls = @import("tls");
const tls_std = @import("tls_std");
const time = @import("stdx").time;

const host_name = "ztls.server.test";
const now_sec: i64 = 1_798_761_600;

// Public test certificate and scalar from the tls package. Not a deployment
// identity. Chain verification is skipped; the DNS-ID check still runs.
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

const big_body = blk: {
    @setEvalBranchQuota(1_000_000);
    var bytes: [128 * 1024]u8 = undefined;
    for (&bytes, 0..) |*byte, index| byte.* = @intCast(index % 251);
    break :blk bytes;
};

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
        const path = exchange.request.head.path orelse return error.MissingPath;
        if (std.mem.eql(u8, path, "/reset")) {
            try exchange.resetStream(.cancel);
            return;
        }
        if (std.mem.eql(u8, path, "/big")) {
            try exchange.respond(.{ .status = .ok, .content_type = "application/octet-stream" }, &big_body);
            return;
        }
        const body = try std.fmt.allocPrint(exchange.arena, "response for {s}", .{path});
        try exchange.respond(.{ .status = .ok, .content_type = "text/plain" }, body);
    }

    fn reportError(_: *anyopaque, err: anyerror) void {
        std.debug.print("h2 tls mux: server error: {s}\n", .{@errorName(err)});
    }
};

const ServerTask = struct {
    io: Io,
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

        var read_buffer: [16 * 1024]u8 = undefined;
        var write_buffer: [1]u8 = undefined;
        try http.h2.engine.direct.serveIo(
            self.io,
            conn.reader(),
            conn.writer(),
            App.handler(),
            .{
                .allocator = testing.allocator,
                .read_buffer = &read_buffer,
                .write_buffer = &write_buffer,
                .max_streams = 32,
                .wait_fd = .init(conn.socketHandle()),
                .common = .{ .body_bytes = 64 * 1024 },
            },
        );
    }
};

const Harness = struct {
    io: Io,
    listener: Io.net.Server,
    address: Io.net.IpAddress,
    cert_buffer: [1024]u8 = undefined,
    server: ServerTask,
    thread: std.Thread,

    fn init(self: *Harness) !void {
        self.io = testing.io;
        const address: Io.net.IpAddress = try .parseLiteral("127.0.0.1:0");
        self.listener = try address.listen(self.io, .{ .mode = .stream, .reuse_address = true });
        self.address = address;
        self.address.setPort(self.listener.socket.address.getPort());

        self.server = .{
            .io = self.io,
            .listener = &self.listener,
            .cert = try decodeCert(&self.cert_buffer),
            .scalar = try decodeScalar(),
        };
        self.thread = try std.Thread.spawn(.{}, ServerTask.run, .{&self.server});
    }

    fn deinit(self: *Harness) void {
        self.thread.join();
        self.listener.deinit(self.io);
        if (self.server.outcome) |err| switch (err) {
            error.EndOfStream, error.ReadFailed, error.ConnectionResetByPeer, error.BrokenPipe => {},
            else => std.debug.panic("tls h2 server failed: {s}", .{@errorName(err)}),
        };
        self.* = undefined;
    }

    fn connect(self: *Harness, allocator: std.mem.Allocator) !http.client.transport.Connection {
        var url_buffer: [128]u8 = undefined;
        const url_text = try std.fmt.bufPrint(
            &url_buffer,
            "https://{s}:{d}/",
            .{ host_name, self.address.getPort() },
        );
        var url = try http.client.Url.parse(allocator, url_text);
        defer url.deinit(allocator);

        var connector = http.tls.client.Connector.init(.{
            .insecure_no_chain_anchor = true,
            .alpn = &.{"h2"},
            .now_sec = now_sec,
        });
        const deadline = try deadlineAfter(10 * std.time.ns_per_s);
        return connector.handle().connect(.{
            .io = self.io,
            .gpa = allocator,
            .url = url,
            .address = self.address,
            .deadline = deadline,
        });
    }
};

fn deadlineAfter(nanoseconds: u64) !time.OptionalTimestamp {
    const raw = time.now(.awake).nanoseconds;
    const at: u64 = @intCast(raw + @as(i96, @intCast(nanoseconds)));
    return time.OptionalTimestamp.init(.fromNanoseconds(at));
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

const Mux = http.h2.client.tls_mux.Mux;

const Worker = struct {
    mux: *Mux,
    index: usize,
    err: ?anyerror = null,

    fn run(self: *Worker) void {
        const deadline = deadlineAfter(10 * std.time.ns_per_s) catch |err| {
            self.err = err;
            return;
        };
        const target = std.fmt.allocPrint(testing.allocator, "/stream/{d}", .{self.index}) catch |err| {
            self.err = err;
            return;
        };
        defer testing.allocator.free(target);
        const stream = self.mux.submit(.{
            .method = .GET,
            .scheme = .https,
            .authority = host_name,
            .target = target,
        }, deadline) catch |err| {
            self.err = err;
            return;
        };
        var response = stream.response() catch |err| {
            self.err = err;
            return;
        };
        defer response.body.close();
        const body = readAll(testing.allocator, response.body) catch |err| {
            self.err = err;
            return;
        };
        defer testing.allocator.free(body);
        const expected = std.fmt.allocPrint(testing.allocator, "response for /stream/{d}", .{self.index}) catch |err| {
            self.err = err;
            return;
        };
        defer testing.allocator.free(expected);
        if (!std.mem.eql(u8, body, expected)) self.err = error.WrongBody;
    }
};

test "twenty concurrent streams share one TLS connection" {
    var harness: Harness = undefined;
    try harness.init();
    defer harness.deinit();

    const connection = try harness.connect(testing.allocator);
    const mux = try Mux.create(testing.allocator, harness.io, connection, .{
        .allocator = testing.allocator,
        .max_streams = 32,
    });
    defer mux.destroy();

    var workers: [20]Worker = undefined;
    var threads: [workers.len]std.Thread = undefined;
    for (&workers, 0..) |*worker, index| {
        worker.* = .{ .mux = mux, .index = index };
        threads[index] = try std.Thread.spawn(.{}, Worker.run, .{worker});
    }
    for (threads) |thread| thread.join();
    for (workers) |worker| {
        if (worker.err) |err| return err;
    }
    try testing.expect(mux.reusable());
}

test "cancelling one stream leaves siblings and the connection usable" {
    var harness: Harness = undefined;
    try harness.init();
    defer harness.deinit();

    const connection = try harness.connect(testing.allocator);
    const mux = try Mux.create(testing.allocator, harness.io, connection, .{
        .allocator = testing.allocator,
        .max_streams = 8,
    });
    defer mux.destroy();

    const deadline = try deadlineAfter(10 * std.time.ns_per_s);
    const doomed = try mux.submit(.{
        .method = .GET,
        .scheme = .https,
        .authority = host_name,
        .target = "/doomed",
    }, deadline);
    const sibling = try mux.submit(.{
        .method = .GET,
        .scheme = .https,
        .authority = host_name,
        .target = "/sibling",
    }, deadline);

    doomed.abort();
    try testing.expectError(error.Canceled, doomed.response());

    const first = try sibling.response();
    const first_body = try readAll(testing.allocator, first.body);
    defer testing.allocator.free(first_body);
    try testing.expectEqualStrings("response for /sibling", first_body);
    first.body.close();

    // The same connection still carries a fresh exchange after the reset.
    const after = try mux.request(.{
        .method = .GET,
        .scheme = .https,
        .authority = host_name,
        .target = "/after-cancel",
    }, deadline);
    const after_body = try readAll(testing.allocator, after.body);
    defer testing.allocator.free(after_body);
    try testing.expectEqualStrings("response for /after-cancel", after_body);
    after.body.close();
    try testing.expect(mux.reusable());
}

test "a peer reset ends one stream and leaves the connection usable" {
    var harness: Harness = undefined;
    try harness.init();
    defer harness.deinit();

    const connection = try harness.connect(testing.allocator);
    const mux = try Mux.create(testing.allocator, harness.io, connection, .{
        .allocator = testing.allocator,
        .max_streams = 8,
    });
    defer mux.destroy();

    const deadline = try deadlineAfter(10 * std.time.ns_per_s);
    const reset = try mux.submit(.{
        .method = .GET,
        .scheme = .https,
        .authority = host_name,
        .target = "/reset",
    }, deadline);
    const sibling = try mux.submit(.{
        .method = .GET,
        .scheme = .https,
        .authority = host_name,
        .target = "/survivor",
    }, deadline);

    try testing.expectError(error.StreamReset, reset.response());

    const head = try sibling.response();
    const body = try readAll(testing.allocator, head.body);
    defer testing.allocator.free(body);
    try testing.expectEqualStrings("response for /survivor", body);
    head.body.close();

    const after = try mux.request(.{
        .method = .GET,
        .scheme = .https,
        .authority = host_name,
        .target = "/after-reset",
    }, deadline);
    const after_body = try readAll(testing.allocator, after.body);
    defer testing.allocator.free(after_body);
    try testing.expectEqualStrings("response for /after-reset", after_body);
    after.body.close();
    try testing.expect(mux.reusable());
}

test "a stalled reader does not stall its siblings" {
    var harness: Harness = undefined;
    try harness.init();
    defer harness.deinit();

    const connection = try harness.connect(testing.allocator);
    const mux = try Mux.create(testing.allocator, harness.io, connection, .{
        .allocator = testing.allocator,
        .max_streams = 8,
    });
    defer mux.destroy();

    const deadline = try deadlineAfter(10 * std.time.ns_per_s);
    const stalled = try mux.submit(.{
        .method = .GET,
        .scheme = .https,
        .authority = host_name,
        .target = "/big",
    }, deadline);
    const sibling = try mux.submit(.{
        .method = .GET,
        .scheme = .https,
        .authority = host_name,
        .target = "/unblocked",
    }, deadline);

    // Drain the unblocked stream completely while the big response is left
    // unread. Its stream window fills; the sibling's must not.
    const head = try sibling.response();
    const body = try readAll(testing.allocator, head.body);
    defer testing.allocator.free(body);
    try testing.expectEqualStrings("response for /unblocked", body);
    head.body.close();

    // Now consume the stalled stream and verify every byte arrived intact.
    const big = try stalled.response();
    const received = try readAll(testing.allocator, big.body);
    defer testing.allocator.free(received);
    try testing.expectEqualSlices(u8, &big_body, received);
    big.body.close();
}
