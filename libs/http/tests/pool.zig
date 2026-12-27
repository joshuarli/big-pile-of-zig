//! Standalone consumer: the origin pool from exported modules.
//!
//! The fake connector serves scripted h1 responses and counts dials, so reuse,
//! origin isolation, bounds, stale retirement and cancellation are exact. A
//! loopback TLS server serves concurrent h2 streams so the shared-connection
//! case is exercised on the real TLS mux, not only on a seam.

const std = @import("std");
const testing = std.testing;
const Io = std.Io;
const atomic = std.atomic;

const http = @import("http");
const tls = @import("tls");
const tls_std = @import("tls_std");
const time = @import("stdx").time;

const Pool = http.client.pool.Pool;
const Limits = http.client.pool.Limits;
const transport = http.client.transport;
const RequestOptions = http.client.RequestOptions;

fn deadlineAfter(nanoseconds: u64) !time.OptionalTimestamp {
    const raw = time.now(.awake).nanoseconds;
    const at: u64 = @intCast(raw + @as(i96, @intCast(nanoseconds)));
    return time.OptionalTimestamp.init(.fromNanoseconds(at));
}

fn readBody(body: http.client.Body) ![]u8 {
    return body.reader.allocRemaining(testing.allocator, .limited(1024));
}

// A connector whose connections carry one scripted h1 response. The writer
// discards request bytes; the reader either serves the response or fails,
// which models a peer that closed a pooled connection between requests.
const Fake = struct {
    allocator: std.mem.Allocator,
    mutex: Io.Mutex = .init,
    dials: usize = 0,
    a_dials: usize = 0,
    b_dials: usize = 0,
    /// Which dial number (1-based) serves a failed read instead of a response.
    stale_at: usize = 0,
    /// Offer h2 on a socket whose peer has gone: every write fails.
    dead_h2: bool = false,
    /// The most recent connection, for tests that inspect what it was armed with.
    last: ?*State = null,

    const State = struct {
        allocator: std.mem.Allocator,
        reader: Io.Reader,
        writer: Io.Writer,
        response: [128]u8 = undefined,
        response_len: usize = 0,
        dial_index: usize = 0,
        stale_at: usize = 0,
        uses: usize = 0,
        stale: bool = false,
        deadlines: [4]time.OptionalTimestamp = undefined,
        deadline_count: usize = 0,
    };

    fn handle(self: *Fake) transport.Connector {
        return .{ .ptr = self, .vtable = &connector_vtable };
    }

    fn connect(ptr: *anyopaque, context: transport.Context) anyerror!transport.Connection {
        const self: *Fake = @ptrCast(@alignCast(ptr));
        const state = try self.allocator.create(State);
        errdefer self.allocator.destroy(state);

        self.mutex.lockUncancelable(context.io);
        self.dials += 1;
        const index = self.dials;
        if (std.mem.eql(u8, context.url.host, "a.test")) {
            self.a_dials += 1;
        } else if (std.mem.eql(u8, context.url.host, "b.test")) {
            self.b_dials += 1;
        }
        self.mutex.unlock(context.io);

        state.* = .{
            .allocator = self.allocator,
            .reader = undefined,
            .writer = .{ .vtable = &discard_vtable, .buffer = &.{} },
        };
        state.dial_index = index;
        state.stale_at = self.stale_at;
        self.last = state;
        {
            const letter: u8 = if (std.mem.eql(u8, context.url.host, "b.test")) 'B' else 'A';
            const text = std.fmt.bufPrint(&state.response,
                "HTTP/1.1 200 OK\r\nContent-Length: 1\r\n\r\n{c}", .{letter}) catch
                return error.ResponseTooLarge;
            state.response_len = text.len;
            state.reader = .{
                .vtable = &script_vtable,
                .buffer = state.response[0..text.len],
                .seek = 0,
                .end = text.len,
            };
        }
        if (self.dead_h2) {
            state.writer = .failing;
            return .{
                .reader = &state.reader,
                .writer = &state.writer,
                .protocol = .h2,
                .ptr = state,
                .vtable = &dead_h2_vtable,
            };
        }
        return .{
            .reader = &state.reader,
            .writer = &state.writer,
            .protocol = .h1,
            .ptr = state,
            .vtable = &connection_vtable,
        };
    }
};

fn discardDrain(w: *Io.Writer, data: []const []const u8, splat: usize) Io.Writer.Error!usize {
    w.end = 0;
    var total: usize = 0;
    for (data) |part| total += part.len;
    if (splat != 0 and data.len != 0) total += data[data.len - 1].len * (splat - 1);
    return total;
}

const discard_vtable: Io.Writer.VTable = .{ .drain = discardDrain };

/// Serve the same canned response again when the previous one is exhausted,
/// so a pooled h1 connection remains useful across requests.
fn scriptStream(r: *Io.Reader, w: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
    const state: *Fake.State = @fieldParentPtr("reader", r);
    if (state.stale) return error.ReadFailed;
    const available = r.buffer[r.seek..r.end];
    if (available.len != 0) {
        const take = available[0..@min(available.len, limit.minInt(std.math.maxInt(usize)))];
        const n = w.write(take) catch return error.WriteFailed;
        r.seek += n;
        return n;
    }
    // A later request on the same connection gets a fresh canned response.
    r.buffer = state.response[0..state.response_len];
    r.seek = 0;
    r.end = state.response_len;
    return 0;
}

const script_vtable: Io.Reader.VTable = .{ .stream = scriptStream };

fn connectionDeinit(ptr: *anyopaque) void {
    const state: *Fake.State = @ptrCast(@alignCast(ptr));
    state.allocator.destroy(state);
}

fn connectionSetDeadline(ptr: *anyopaque, deadline: time.OptionalTimestamp) error{DeadlineUnsupported}!void {
    const state: *Fake.State = @ptrCast(@alignCast(ptr));
    if (state.deadline_count < state.deadlines.len) state.deadlines[state.deadline_count] = deadline;
    state.deadline_count += 1;
}

fn connectionReadCause(_: *const anyopaque) ?anyerror {
    return null;
}

fn connectionWriteCause(_: *const anyopaque) ?anyerror {
    return null;
}

fn connectionSetCancel(ptr: *anyopaque, _: ?transport.Progress) void {
    const state: *Fake.State = @ptrCast(@alignCast(ptr));
    state.uses += 1;
    if (state.stale_at == state.dial_index and state.uses >= 2) {
        state.stale = true;
        state.reader = Io.Reader.failing;
    }
}

const connection_vtable: transport.Connection.VTable = .{
    .deinit = connectionDeinit,
    .setDeadline = connectionSetDeadline,
    .readCause = connectionReadCause,
    .writeCause = connectionWriteCause,
    .setCancel = connectionSetCancel,
};

const connector_vtable: transport.Connector.VTable = .{ .connect = Fake.connect };

fn fakePool(fake: *Fake, limits: Limits, poll_ns: u64) !Pool {
    var pool: Pool = undefined;
    try pool.init(.{
        .allocator = testing.allocator,
        .io = testing.io,
        .tls = fake.handle(),
        .limits = limits,
        .admission_poll_ns = poll_ns,
    });
    return pool;
}

fn expectGet(pool: *Pool, url: []const u8, want: []const u8) !void {
    var response = try pool.fetch(url, .{ .method = .GET });
    const body = try readBody(response.body);
    defer testing.allocator.free(body);
    try testing.expectEqualStrings(want, body);
    response.body.close();
}

test "invalid pool limits are rejected before any dial" {
    var fake: Fake = .{ .allocator = testing.allocator };
    var pool: Pool = undefined;
    try testing.expectError(error.InvalidConfig, pool.init(.{
        .allocator = testing.allocator,
        .io = testing.io,
        .tls = fake.handle(),
        .max_headers = 0,
    }));
    try testing.expectError(error.InvalidConfig, pool.init(.{
        .allocator = testing.allocator,
        .io = testing.io,
        .tls = fake.handle(),
        .limits = .{ .max_active_per_origin = 0 },
    }));
    try testing.expectError(error.InvalidConfig, pool.init(.{
        .allocator = testing.allocator,
        .io = testing.io,
        .tls = fake.handle(),
        .limits = .{ .idle_timeout_ns = 0 },
    }));
    try testing.expectEqual(@as(usize, 0), fake.dials);
}

test "an expired idle connection is retired before reuse" {
    var fake: Fake = .{ .allocator = testing.allocator };
    var pool = try fakePool(&fake, .{ .idle_timeout_ns = 2 * std.time.ns_per_ms }, 5 * std.time.ns_per_ms);
    defer pool.deinit();

    try expectGet(&pool, "https://a.test/fresh", "A");
    try Io.sleep(testing.io, .{ .nanoseconds = 10 * std.time.ns_per_ms }, .awake);
    try expectGet(&pool, "https://a.test/after-idle", "A");
    try testing.expectEqual(@as(usize, 2), fake.dials);
    try testing.expectEqual(@as(usize, 1), pool.stats().idle_connections);
}

test "a head timeout bounds the response head, then reads return to the exchange deadline" {
    var fake: Fake = .{ .allocator = testing.allocator };
    var pool = try fakePool(&fake, .{}, 5 * std.time.ns_per_ms);
    defer pool.deinit();

    const exchange = try deadlineAfter(60 * std.time.ns_per_s);
    const before = time.now(.awake).nanoseconds;
    var response = try pool.fetch("https://a.test/head", .{
        .method = .GET,
        .deadline = exchange,
        .head_timeout = try time.OptionalDuration.init(.fromNanoseconds(std.time.ns_per_s)),
    });
    const state = fake.last.?;
    try testing.expectEqual(@as(usize, 2), state.deadline_count);
    const head = state.deadlines[0].get().?.nanoseconds;
    try testing.expect(head >= before + std.time.ns_per_s);
    try testing.expect(head < exchange.get().?.nanoseconds);
    try testing.expectEqual(exchange.nanoseconds, state.deadlines[1].nanoseconds);

    const idle = try deadlineAfter(std.time.ns_per_s);
    try response.body.setDeadline(idle);
    try testing.expectEqual(@as(usize, 3), state.deadline_count);
    try testing.expectEqual(idle.nanoseconds, state.deadlines[2].nanoseconds);

    const body = try readBody(response.body);
    defer testing.allocator.free(body);
    try testing.expectEqualStrings("A", body);
    response.body.close();
}

test "without a head timeout one deadline covers the exchange" {
    var fake: Fake = .{ .allocator = testing.allocator };
    var pool = try fakePool(&fake, .{}, 5 * std.time.ns_per_ms);
    defer pool.deinit();

    const exchange = try deadlineAfter(60 * std.time.ns_per_s);
    var response = try pool.fetch("https://a.test/plain", .{ .method = .GET, .deadline = exchange });
    const state = fake.last.?;
    try testing.expectEqual(@as(usize, 1), state.deadline_count);
    try testing.expectEqual(exchange.nanoseconds, state.deadlines[0].nanoseconds);
    response.body.close();
}

test "sequential requests to one origin reuse one connection" {
    var fake: Fake = .{ .allocator = testing.allocator };
    var pool = try fakePool(&fake, .{}, 5 * std.time.ns_per_ms);
    defer pool.deinit();

    for (0..3) |_| try expectGet(&pool, "https://a.test/seq", "A");
    try testing.expectEqual(@as(usize, 1), fake.dials);
    try testing.expectEqual(@as(usize, 1), pool.stats().idle_connections);
    try testing.expectEqual(@as(usize, 1), pool.stats().origins);
}

test "distinct origins stay isolated" {
    var fake: Fake = .{ .allocator = testing.allocator };
    var pool = try fakePool(&fake, .{}, 5 * std.time.ns_per_ms);
    defer pool.deinit();

    try expectGet(&pool, "https://a.test/one", "A");
    try expectGet(&pool, "https://b.test/one", "B");
    try expectGet(&pool, "https://a.test/two", "A");
    try expectGet(&pool, "https://b.test/two", "B");

    try testing.expectEqual(@as(usize, 1), fake.a_dials);
    try testing.expectEqual(@as(usize, 1), fake.b_dials);
    try testing.expectEqual(@as(usize, 2), fake.dials);
    const stats = pool.stats();
    try testing.expectEqual(@as(usize, 2), stats.origins);
    try testing.expectEqual(@as(usize, 2), stats.idle_connections);
    // A different port is a different origin even with the same host.
    try expectGet(&pool, "https://a.test:8443/one", "A");
    try testing.expectEqual(@as(usize, 3), pool.stats().origins);
    try testing.expectEqual(@as(usize, 3), fake.dials);
}

const Fetcher = struct {
    pool: *Pool,
    url: []const u8,
    want: []const u8,
    err: ?anyerror = null,

    fn run(self: *Fetcher) void {
        var response = self.pool.fetch(self.url, .{ .method = .GET }) catch |err| {
            self.err = err;
            return;
        };
        const body = readBody(response.body) catch |err| {
            self.err = err;
            response.body.abort();
            return;
        };
        defer testing.allocator.free(body);
        if (!std.mem.eql(u8, body, self.want)) self.err = error.WrongBody;
        response.body.close();
    }
};

test "concurrent requests to one origin share a connection" {
    var fake: Fake = .{ .allocator = testing.allocator };
    var pool = try fakePool(&fake, .{ .max_idle_per_origin = 1, .max_active_per_origin = 1 }, 5 * std.time.ns_per_ms);
    defer pool.deinit();

    var fetchers: [8]Fetcher = undefined;
    var threads: [fetchers.len]std.Thread = undefined;
    for (&fetchers, 0..) |*fetcher, index| {
        fetcher.* = .{
            .pool = &pool,
            .url = if (index % 2 == 0) "https://a.test/concurrent" else "https://b.test/concurrent",
            .want = if (index % 2 == 0) "A" else "B",
        };
        threads[index] = try std.Thread.spawn(.{}, Fetcher.run, .{fetcher});
    }
    for (threads) |thread| thread.join();
    for (fetchers) |fetcher| {
        if (fetcher.err) |err| return err;
    }
    // One dial per origin serves all eight concurrent requests.
    try testing.expectEqual(@as(usize, 1), fake.a_dials);
    try testing.expectEqual(@as(usize, 1), fake.b_dials);
    try testing.expectEqual(@as(usize, 2), pool.stats().idle_connections);
}

test "a stale pooled connection is evicted and an idempotent request retried once" {
    var fake: Fake = .{ .allocator = testing.allocator, .stale_at = 1 };
    var pool = try fakePool(&fake, .{}, 5 * std.time.ns_per_ms);
    defer pool.deinit();

    try expectGet(&pool, "https://a.test/first", "A");
    // A request on another origin stays in flight while the stale one is
    // retired and retried; it must keep its own connection and body.
    var in_flight = try pool.fetch("https://b.test/in-flight", .{ .method = .GET });
    try expectGet(&pool, "https://a.test/retry", "A");
    const other = try readBody(in_flight.body);
    defer testing.allocator.free(other);
    try testing.expectEqualStrings("B", other);
    in_flight.body.close();
    try testing.expectEqual(@as(usize, 3), fake.dials);
    try testing.expectEqual(@as(usize, 2), pool.stats().idle_connections);
}

test "a non-idempotent request is not replayed on a stale connection" {
    var fake: Fake = .{ .allocator = testing.allocator, .stale_at = 1 };
    var pool = try fakePool(&fake, .{}, 5 * std.time.ns_per_ms);
    defer pool.deinit();

    try expectGet(&pool, "https://a.test/first", "A");
    var response = pool.fetch("https://a.test/post", .{
        .method = .POST,
        .body = "x",
    }) catch |err| {
        try testing.expectEqual(error.ReadFailed, err);
        try testing.expectEqual(@as(usize, 1), fake.dials);
        try testing.expectEqual(@as(usize, 0), pool.stats().idle_connections);
        return;
    };
    response.body.close();
    return error.TestExpectedError;
}

const Holder = struct {
    pool: *Pool,
    entered: *atomic.Value(bool),
    release: *atomic.Value(bool),
    closed: *atomic.Value(bool),
    err: ?anyerror = null,

    fn run(self: *Holder) void {
        var response = self.pool.fetch("https://a.test/hold", .{ .method = .GET }) catch |err| {
            self.err = err;
            return;
        };
        self.entered.store(true, .release);
        const body = readBody(response.body) catch |err| {
            self.err = err;
            return;
        };
        testing.allocator.free(body);
        while (!self.release.load(.acquire)) {
            std.Thread.yield() catch {};
        }
        self.closed.store(true, .release);
        response.body.close();
    }
};

fn waitFor(flag: *atomic.Value(bool)) !void {
    const limit = time.now(.awake).nanoseconds + 5 * std.time.ns_per_s;
    while (!flag.load(.acquire)) {
        if (time.now(.awake).nanoseconds >= limit) return error.WaitTimedOut;
        std.Thread.yield() catch {};
    }
}

test "an active bound queues a request until the lease is returned" {
    var fake: Fake = .{ .allocator = testing.allocator };
    var pool = try fakePool(&fake, .{ .max_idle_per_origin = 1, .max_active_per_origin = 1 }, 5 * std.time.ns_per_ms);
    defer pool.deinit();

    var entered = atomic.Value(bool).init(false);
    var release = atomic.Value(bool).init(false);
    var closed = atomic.Value(bool).init(false);
    var holder = Holder{
        .pool = &pool,
        .entered = &entered,
        .release = &release,
        .closed = &closed,
    };
    const thread = try std.Thread.spawn(.{}, Holder.run, .{&holder});
    try waitFor(&entered);

    var waiter = Waiter{
        .pool = &pool,
        .entered = atomic.Value(bool).init(false),
        .closed = &closed,
    };
    const waiter_thread = try std.Thread.spawn(.{}, Waiter.run, .{&waiter});
    try waitFor(&waiter.entered);
    release.store(true, .release);
    thread.join();
    waiter_thread.join();
    if (holder.err) |err| return err;
    if (waiter.err) |err| return err;

    try testing.expectEqual(@as(usize, 1), fake.dials);
    try testing.expectEqual(@as(usize, 1), pool.stats().idle_connections);
}

const Waiter = struct {
    pool: *Pool,
    entered: atomic.Value(bool),
    closed: *atomic.Value(bool),
    err: ?anyerror = null,

    fn run(self: *Waiter) void {
        self.entered.store(true, .release);
        var response = self.pool.fetch("https://a.test/queued", .{ .method = .GET }) catch |err| {
            self.err = err;
            return;
        };
        if (!self.closed.load(.acquire)) self.err = error.LeaseReturnedTooEarly;
        const body = readBody(response.body) catch |err| {
            self.err = err;
            response.body.abort();
            return;
        };
        testing.allocator.free(body);
        response.body.close();
    }
};

const CancelProgress = struct {
    context: *anyopaque = undefined,
    fn step(_: *anyopaque, phase: transport.Phase) bool {
        return phase == .resolve;
    }
    fn handle(self: *CancelProgress) transport.Progress {
        self.context = @ptrCast(self);
        return .{ .context = self.context, .step = step };
    }
};

test "cancellation while waiting for a lease stops the caller only" {
    var fake: Fake = .{ .allocator = testing.allocator };
    var pool = try fakePool(&fake, .{ .max_idle_per_origin = 1, .max_active_per_origin = 1 }, 2 * std.time.ns_per_ms);
    defer pool.deinit();

    var entered = atomic.Value(bool).init(false);
    var release = atomic.Value(bool).init(false);
    var closed = atomic.Value(bool).init(false);
    var holder = Holder{
        .pool = &pool,
        .entered = &entered,
        .release = &release,
        .closed = &closed,
    };
    const thread = try std.Thread.spawn(.{}, Holder.run, .{&holder});
    defer thread.join();
    try waitFor(&entered);

    var progress = CancelProgress{};
    try testing.expectError(error.Stopped, pool.fetch("https://a.test/cancelled", .{
        .method = .GET,
        .progress = progress.handle(),
    }));
    release.store(true, .release);
    try waitFor(&closed);
    if (holder.err) |err| return err;
    try testing.expectEqual(@as(usize, 1), fake.dials);
}

test "an idle bound retires the connections beyond the limit" {
    var fake: Fake = .{ .allocator = testing.allocator };
    var pool = try fakePool(&fake, .{ .max_idle_per_origin = 1, .max_active_per_origin = 4 }, 5 * std.time.ns_per_ms);
    defer pool.deinit();

    var entered: [4]atomic.Value(bool) = undefined;
    for (&entered) |*flag| flag.* = atomic.Value(bool).init(false);
    var release = atomic.Value(bool).init(false);
    var fetchers: [4]Fetcher = undefined;
    var gates: [4]GateFetcher = undefined;
    var threads: [4]std.Thread = undefined;
    for (&fetchers, &gates, &threads, 0..) |*fetcher, *gate, *thread, index| {
        fetcher.* = .{ .pool = &pool, .url = "https://a.test/bound", .want = "A" };
        gate.* = .{ .inner = fetcher, .entered = &entered[index], .release = &release };
        thread.* = try std.Thread.spawn(.{}, GateFetcher.run, .{gate});
    }
    for (&entered) |*flag| try waitFor(flag);
    try testing.expectEqual(@as(usize, 4), fake.dials);
    release.store(true, .release);
    for (threads) |thread| thread.join();
    for (fetchers) |fetcher| {
        if (fetcher.err) |err| return err;
    }
    try testing.expectEqual(@as(usize, 1), pool.stats().idle_connections);
}

const GateFetcher = struct {
    inner: *Fetcher,
    entered: *atomic.Value(bool),
    release: *atomic.Value(bool),

    fn run(self: *GateFetcher) void {
        var response = self.inner.pool.fetch(self.inner.url, .{ .method = .GET }) catch |err| {
            self.inner.err = err;
            return;
        };
        self.entered.store(true, .release);
        while (!self.release.load(.acquire)) std.Thread.yield() catch {};
        const body = readBody(response.body) catch |err| {
            self.inner.err = err;
            response.body.abort();
            return;
        };
        if (!std.mem.eql(u8, body, self.inner.want)) self.inner.err = error.WrongBody;
        testing.allocator.free(body);
        response.body.close();
    }
};

// The TLS h2 case: a loopback server accepts one connection and serves every
// stream on it. The pool must not open a second connection for any worker.
const host_name = "ztls.server.test";
const now_sec: i64 = 1_798_761_600;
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
        if (std.mem.eql(u8, path, "/stall")) {
            if (!exchange.response_started) try exchange.beginResponse(.{ .status = .ok, .content_type = "text/plain" });
            if (exchange.reset_code == null) exchange.waitForProgress();
            return;
        }
        if (std.mem.eql(u8, path, "/echo")) {
            var probe: []const u8 = "";
            for (exchange.request.head.headers.items) |field| {
                if (std.mem.eql(u8, field.name, "x-probe")) probe = field.value;
                if (std.ascii.eqlIgnoreCase(field.name, "connection")) probe = "connection";
            }
            const echoed = try std.fmt.allocPrint(exchange.arena, "{s} {s}", .{ exchange.request.head.authority orelse "", probe });
            try exchange.respond(.{ .status = .ok, .content_type = "text/plain" }, echoed);
            return;
        }
        const body = try std.fmt.allocPrint(exchange.arena, "response for {s}", .{path});
        try exchange.respond(.{ .status = .ok, .content_type = "text/plain" }, body);
    }

    fn reportError(_: *anyopaque, err: anyerror) void {
        std.debug.print("pool h2 server error: {s}\n", .{@errorName(err)});
    }
};

const ServerTask = struct {
    io: Io,
    listener: *Io.net.Server,
    cert: []const u8,
    scalar: [32]u8,
    accepted: *atomic.Value(usize),
    outcome: ?anyerror = null,

    fn run(self: *ServerTask) void {
        self.serve() catch |err| {
            self.outcome = err;
        };
    }

    fn serve(self: *ServerTask) !void {
        const stream = try self.listener.accept(self.io);
        _ = self.accepted.fetchAdd(1, .release);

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
    accepted: atomic.Value(usize) = atomic.Value(usize).init(0),
    server: ServerTask,
    thread: std.Thread,

    fn init(self: *Harness) !void {
        self.io = testing.io;
        self.accepted = atomic.Value(usize).init(0);
        const address: Io.net.IpAddress = try .parseLiteral("127.0.0.1:0");
        self.listener = try address.listen(self.io, .{ .mode = .stream, .reuse_address = true });
        self.address = address;
        self.address.setPort(self.listener.socket.address.getPort());
        const cert_len = try std.base64.standard.Decoder.calcSizeForSlice(cert_b64);
        const cert = self.cert_buffer[0..cert_len];
        try std.base64.standard.Decoder.decode(cert, cert_b64);
        var scalar: [32]u8 = undefined;
        try std.base64.standard.Decoder.decode(&scalar, scalar_b64);
        self.server = .{
            .io = self.io,
            .listener = &self.listener,
            .cert = cert,
            .scalar = scalar,
            .accepted = &self.accepted,
        };
        self.thread = try std.Thread.spawn(.{}, ServerTask.run, .{&self.server});
    }

    fn deinit(self: *Harness) void {
        self.thread.join();
        self.listener.deinit(self.io);
        if (self.server.outcome) |err| switch (err) {
            error.EndOfStream, error.ReadFailed, error.ConnectionResetByPeer, error.BrokenPipe => {},
            else => std.debug.panic("tls h2 pool server failed: {s}", .{@errorName(err)}),
        };
        self.* = undefined;
    }

    fn pool(self: *Harness, connector: *http.tls.client.Connector) !Pool {
        var result: Pool = undefined;
        try result.init(.{
            .allocator = testing.allocator,
            .io = self.io,
            .tls = connector.handle(),
            .limits = .{ .max_idle_per_origin = 2, .max_active_per_origin = 16 },
        });
        return result;
    }

    fn url(self: *Harness, buffer: []u8, path: []const u8) ![]const u8 {
        return std.fmt.bufPrint(buffer, "https://{s}:{d}{s}", .{
            host_name,
            self.address.getPort(),
            path,
        });
    }
};

const H2Fetcher = struct {
    pool: *Pool,
    url: []const u8,
    want: []const u8,
    address: Io.net.IpAddress,
    abort: bool = false,
    err: ?anyerror = null,

    fn run(self: *H2Fetcher) void {
        const deadline = deadlineAfter(10 * std.time.ns_per_s) catch |err| {
            self.err = err;
            return;
        };
        var response = self.pool.fetch(self.url, .{
            .method = .GET,
            .address = self.address,
            .deadline = deadline,
            .connect_deadline = deadline,
        }) catch |err| {
            self.err = err;
            return;
        };
        const body = readBody(response.body) catch |err| {
            self.err = err;
            response.body.abort();
            return;
        };
        defer testing.allocator.free(body);
        if (!std.mem.eql(u8, body, self.want)) self.err = error.WrongBody;
        if (self.abort) {
            response.body.abort();
        } else {
            response.body.close();
        }
    }
};

test "concurrent https h2 requests share one TLS connection" {
    var harness: Harness = undefined;
    try harness.init();
    defer harness.deinit();

    var connector = http.tls.client.Connector.init(.{
        .insecure_no_chain_anchor = true,
        .alpn = &.{"h2"},
        .now_sec = now_sec,
    });
    var pool = try harness.pool(&connector);
    defer pool.deinit();

    var fetchers: [20]H2Fetcher = undefined;
    var threads: [fetchers.len]std.Thread = undefined;
    var url_buffers: [fetchers.len][128]u8 = undefined;
    var path_buffers: [fetchers.len][32]u8 = undefined;
    var expected: [fetchers.len][32]u8 = undefined;
    for (&fetchers, &threads, &url_buffers, &path_buffers, &expected, 0..) |*fetcher, *thread, *buffer, *path, *want, index| {
        const target = try std.fmt.bufPrint(want, "response for /stream/{d}", .{index});
        const path_text = try std.fmt.bufPrint(path, "/stream/{d}", .{index});
        const url_text = try harness.url(buffer, path_text);
        fetcher.* = .{
            .pool = &pool,
            .url = url_text,
            .want = target,
            .address = harness.address,
        };
        thread.* = try std.Thread.spawn(.{}, H2Fetcher.run, .{fetcher});
    }
    for (threads) |thread| thread.join();
    for (fetchers) |fetcher| {
        if (fetcher.err) |err| return err;
    }
    try testing.expectEqual(@as(usize, 1), harness.accepted.load(.acquire));
    try testing.expectEqual(@as(usize, 1), pool.stats().shared_muxes);
    try testing.expectEqual(@as(usize, 0), pool.stats().active);
}

test "cancelling one pooled h2 stream leaves siblings and the pool usable" {
    var harness: Harness = undefined;
    try harness.init();
    defer harness.deinit();

    var connector = http.tls.client.Connector.init(.{
        .insecure_no_chain_anchor = true,
        .alpn = &.{"h2"},
        .now_sec = now_sec,
    });
    var pool = try harness.pool(&connector);
    defer pool.deinit();

    var first_buffer: [128]u8 = undefined;
    const first_url = try harness.url(&first_buffer, "/cancel");
    const first_deadline = try deadlineAfter(10 * std.time.ns_per_s);
    var response = try pool.fetch(first_url, .{
        .method = .GET,
        .address = harness.address,
        .deadline = first_deadline,
        .connect_deadline = first_deadline,
    });
    const body = try readBody(response.body);
    defer testing.allocator.free(body);
    try testing.expectEqualStrings("response for /cancel", body);
    response.body.abort();

    var second_buffer: [128]u8 = undefined;
    const second_url = try harness.url(&second_buffer, "/after-cancel");
    try expectH2(&pool, second_url, "response for /after-cancel", harness.address);
    try testing.expectEqual(@as(usize, 1), harness.accepted.load(.acquire));
    try testing.expectEqual(@as(usize, 1), pool.stats().shared_muxes);
}

test "a request written for h1 reaches an h2 origin in h2 form" {
    var harness: Harness = undefined;
    try harness.init();
    defer harness.deinit();

    var connector = http.tls.client.Connector.init(.{
        .insecure_no_chain_anchor = true,
        .now_sec = now_sec,
    });
    var pool = try harness.pool(&connector);
    defer pool.deinit();

    var buffer: [128]u8 = undefined;
    const url = try harness.url(&buffer, "/echo");
    const deadline = try deadlineAfter(10 * std.time.ns_per_s);
    const headers = [_]http.Header{
        .{ .name = "Host", .value = "alias.test" },
        .{ .name = "X-Probe", .value = "lowered" },
        .{ .name = "Connection", .value = "keep-alive" },
    };
    var response = try pool.fetch(url, .{
        .method = .GET,
        .headers = &headers,
        .caller_host = true,
        .address = harness.address,
        .deadline = deadline,
        .connect_deadline = deadline,
    });
    const body = try readBody(response.body);
    defer testing.allocator.free(body);
    response.body.close();
    try testing.expectEqual(http.client.Protocol.h2, response.head.protocol);
    try testing.expectEqualStrings("alias.test lowered", body);
}

const Stop = struct {
    stopped: atomic.Value(bool) = .init(false),

    fn progress(self: *Stop) transport.Progress {
        return .{ .context = self, .step = step };
    }

    fn step(context: *anyopaque, _: transport.Phase) bool {
        const self: *Stop = @ptrCast(@alignCast(context));
        return !self.stopped.load(.acquire);
    }
};

test "a stopped progress hook resets its own h2 stream and leaves the connection" {
    var harness: Harness = undefined;
    try harness.init();
    defer harness.deinit();

    var connector = http.tls.client.Connector.init(.{
        .insecure_no_chain_anchor = true,
        .alpn = &.{"h2"},
        .now_sec = now_sec,
    });
    var pool = try harness.pool(&connector);
    defer pool.deinit();

    var stop: Stop = .{};
    var buffer: [128]u8 = undefined;
    const url = try harness.url(&buffer, "/stall");
    const deadline = try deadlineAfter(10 * std.time.ns_per_s);
    var response = try pool.fetch(url, .{
        .method = .GET,
        .address = harness.address,
        .deadline = deadline,
        .connect_deadline = deadline,
        .progress = stop.progress(),
    });
    stop.stopped.store(true, .release);
    var chunk: [16]u8 = undefined;
    try testing.expectError(error.ReadFailed, response.body.reader.readSliceShort(&chunk));
    try testing.expectEqual(http.client.Outcome{ .local = .canceled }, response.body.outcome().?);
    try testing.expect(time.now(.awake).nanoseconds < deadline.get().?.nanoseconds);
    response.body.abort();

    var after_buffer: [128]u8 = undefined;
    const after_url = try harness.url(&after_buffer, "/after-stop");
    try expectH2(&pool, after_url, "response for /after-stop", harness.address);
    try testing.expectEqual(@as(usize, 1), harness.accepted.load(.acquire));
    try testing.expectEqual(@as(usize, 1), pool.stats().shared_muxes);
}

fn ignoreDeadline(_: *anyopaque, _: time.OptionalTimestamp) void {}

fn readDeadline(ptr: *anyopaque) transport.ReadDeadline {
    return .{ .context = ptr, .set = ignoreDeadline, .cause = connectionReadCause };
}

const dead_h2_vtable = vtable: {
    var vtable = connection_vtable;
    vtable.read_deadline = readDeadline;
    break :vtable vtable;
};

test "an h2 connection that dies before the preface is closed once" {
    var fake: Fake = .{ .allocator = testing.allocator, .dead_h2 = true };
    var pool: Pool = undefined;
    try pool.init(.{ .allocator = testing.allocator, .io = testing.io, .tls = fake.handle() });
    defer pool.deinit();
    try testing.expectError(error.WriteFailed, pool.fetch("https://a.test/", .{ .method = .GET }));
    try testing.expectEqual(@as(usize, 1), fake.dials);
    try testing.expectEqual(@as(usize, 0), pool.stats().active);
}

test "allocation failures during lease setup release each allocation once" {
    for ([_]bool{ false, true }) |dead_h2| {
        var index: usize = 0;
        while (try leaseWithFailure(index, dead_h2)) index += 1;
        try testing.expect(index > 0);
    }
}

/// Whether allocation `index` of a request was reached, and failed. The pool
/// lives without some of them, so a failure need not surface.
fn leaseWithFailure(index: usize, dead_h2: bool) !bool {
    var failing = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = index });
    const allocator = failing.allocator();
    var fake: Fake = .{ .allocator = allocator, .dead_h2 = dead_h2 };
    var pool: Pool = undefined;
    pool.init(.{
        .allocator = allocator,
        .io = testing.io,
        .tls = fake.handle(),
    }) catch return failing.has_induced_failure;
    defer pool.deinit();
    var response = pool.fetch("https://a.test/", .{ .method = .GET }) catch return failing.has_induced_failure;
    defer response.body.close();
    const body = response.body.reader.allocRemaining(allocator, .limited(1024)) catch return failing.has_induced_failure;
    allocator.free(body);
    return failing.has_induced_failure;
}

fn expectH2(pool: *Pool, url: []const u8, want: []const u8, address: Io.net.IpAddress) !void {
    const deadline = try deadlineAfter(10 * std.time.ns_per_s);
    var response = try pool.fetch(url, .{
        .method = .GET,
        .address = address,
        .deadline = deadline,
        .connect_deadline = deadline,
    });
    const body = try readBody(response.body);
    defer testing.allocator.free(body);
    try testing.expectEqualStrings(want, body);
    response.body.close();
}
