//! A per-origin connection pool for the client.
//!
//! `client.Client` keeps one connection and closes it before a request to
//! another origin. `Pool` keeps origin buckets instead: idle h1 connections
//! are leased one at a time, and one h2-over-TLS connection is shared by all
//! concurrent requests to its origin through `h2.client.tls_mux.Mux`. A
//! bucket has bounded idle and active counts; a caller whose bucket is full
//! waits for a lease, subject to its deadline and progress hook.
//!
//! A request reaches an h2 connection with its field names in lower case,
//! a caller's Host field as `:authority` and no connection-specific field,
//! so one request serves whichever protocol the origin negotiates. The
//! exchange's progress hook stops the waits on its own h2 stream, which
//! resets that stream and leaves its siblings and the connection alone.
//!
//! A failure before the response head on a reused connection retires that
//! connection and, for an idempotent method, retries once on a fresh dial.
//! This matches the single stale-connection retry an h1 client already does,
//! and it never replays a request whose head was delivered. A failure after
//! the head is reported through the body outcome; those bytes cannot be
//! unread from the caller.
//!
//! The URL a request was opened with is not followed across a redirect here:
//! a redirect would move the lease to a different origin than the bucket that
//! owns it. Callers resolve a `Location` and fetch the next URL themselves.

const std = @import("std");
const Io = std.Io;
const mem = std.mem;
const Allocator = mem.Allocator;

const time = @import("stdx").time;

const shared = @import("root.zig");
const Request = shared.Request;
const Response = shared.Response;
const Body = shared.Body;
const Outcome = shared.Outcome;
const Scheme = shared.Scheme;
const Client = @import("dispatch.zig").Client;
const RequestOptions = @import("dispatch.zig").RequestOptions;
const Url = @import("../uri.zig").Url;
const Header = @import("../header.zig").Header;
const plain = @import("plain.zig");
const transport = @import("transport.zig");
const tls_mux = @import("../h2/client/tls_mux.zig");

/// Bounds for one origin. `max_idle_per_origin` caps retained connections;
/// `max_active_per_origin` caps in-flight operations and is also the h2
/// stream limit of a shared connection.
pub const Limits = struct {
    max_idle_per_origin: usize = 4,
    max_active_per_origin: usize = 32,
    idle_timeout_ns: u64 = 90 * std.time.ns_per_s,

    pub fn validate(self: Limits) bool {
        return self.max_active_per_origin != 0 and
            self.max_active_per_origin <= std.math.maxInt(u16) and
            self.idle_timeout_ns != 0;
    }
};

// ast-grep-ignore: public-struct-field-default -- options bag; the limits are the policy
pub const Config = struct {
    allocator: Allocator,
    io: Io,
    /// Connector for `http` URLs.
    plain: plain.Config = .{},
    /// Connector for `https` URLs. Null makes an `https` URL
    /// `error.TlsUnsupported`. The connector must outlive the pool.
    tls: ?transport.Connector = null,
    max_header_bytes: usize = 16 * 1024,
    max_headers: usize = 128,
    limits: Limits = .{},
    /// Default deadline for every exchange.
    deadline: time.OptionalTimestamp = .none,
    /// Resolve, connect and handshake budget when an exchange sets none.
    connect_deadline: time.OptionalTimestamp = .none,
    /// How long an admission wait lasts before it rechecks the deadline and
    /// the progress hook. It bounds cancellation latency when no deadline is
    /// set.
    admission_poll_ns: u64 = 20 * std.time.ns_per_ms,
};

/// A snapshot of the pool's accounting, for diagnostics and tests.
pub const Stats = struct {
    origins: usize,
    idle_connections: usize,
    shared_muxes: usize,
    active: usize,
    dials: usize,
};

/// The origin a bucket serves. The host is copied out of the URL so a bucket
/// outlives the parsed URL and the caller's buffer.
const Key = struct {
    scheme: Scheme,
    port: u16,
    host_len: u16,
    host: [Io.net.HostName.max_len]u8,

    fn fromUrl(url: Url) ?Key {
        if (url.host.len == 0 or url.host.len > Io.net.HostName.max_len) return null;
        var key: Key = .{
            .scheme = url.scheme,
            .port = url.port,
            .host_len = @intCast(url.host.len),
            .host = undefined,
        };
        @memcpy(key.host[0..url.host.len], url.host);
        return key;
    }

    fn hostSlice(self: *const Key) []const u8 {
        return self.host[0..self.host_len];
    }

    fn eql(self: *const Key, other: *const Key) bool {
        return self.scheme == other.scheme and
            self.port == other.port and
            mem.eql(u8, self.hostSlice(), other.hostSlice());
    }
};

/// One h1 transport and its adapter. The slot is owned by the pool while idle
/// and by a `Lease` while checked out.
const Slot = struct {
    client: *Client,
    connection: transport.Connection,
    idle_since: u64,
};

const Origin = struct {
    key: Key,
    idle: std.ArrayList(*Slot) = .empty,
    mux: ?*tls_mux.Mux = null,
    active: usize = 0,
    /// One task is dialing for this bucket. Others wait rather than open a
    /// second connection to the same origin.
    dialing: bool = false,
    cond: Io.Condition = .init,
};

/// The body wrapper that returns a lease when the caller finishes it.
const Lease = struct {
    pool: *Pool,
    origin: *Origin,
    inner: Body,
    slot: ?*Slot = null,
    stream: ?*tls_mux.Stream = null,
    /// The h2 form of the request's fields, alive while the stream may read them.
    fields: ?*std.heap.ArenaAllocator = null,
    closed: bool = false,

    fn finish(self: *Lease, healthy: bool) void {
        if (self.closed) return;
        self.closed = true;
        if (healthy) {
            self.inner.close();
        } else {
            self.inner.abort();
        }
        if (self.slot) |slot| {
            if (healthy and slot.client.reusable()) {
                self.pool.retain(self.origin, slot);
            } else {
                self.pool.retireSlot(slot);
                self.pool.releaseActive(self.origin);
            }
        } else {
            self.pool.releaseActive(self.origin);
        }
        if (self.fields) |arena| freeFields(self.pool.allocator, arena);
        self.pool.allocator.destroy(self);
    }
};

fn leaseOutcome(ptr: *anyopaque) ?Outcome {
    const lease: *Lease = @ptrCast(@alignCast(ptr));
    return lease.inner.outcome();
}

fn leaseClose(ptr: *anyopaque) void {
    const lease: *Lease = @ptrCast(@alignCast(ptr));
    lease.finish(true);
}

fn leaseAbort(ptr: *anyopaque) void {
    const lease: *Lease = @ptrCast(@alignCast(ptr));
    lease.finish(false);
}

fn leaseSetDeadline(ptr: *anyopaque, deadline: time.OptionalTimestamp) error{DeadlineUnsupported}!void {
    const lease: *Lease = @ptrCast(@alignCast(ptr));
    if (lease.closed) return;
    if (lease.stream) |stream| return stream.setDeadline(deadline);
    const slot = lease.slot orelse return error.DeadlineUnsupported;
    try slot.connection.setDeadline(deadline);
}

const lease_vtable: Body.VTable = .{
    .outcome = leaseOutcome,
    .close = leaseClose,
    .abort = leaseAbort,
    .set_deadline = leaseSetDeadline,
};

fn freeFields(allocator: Allocator, arena: *std.heap.ArenaAllocator) void {
    arena.deinit();
    allocator.destroy(arena);
}

/// Fields h2 forbids because they name connection state (RFC 9113 §8.2.2).
const connection_fields = [_][]const u8{ "connection", "keep-alive", "proxy-connection", "transfer-encoding", "upgrade" };

/// The h2 form of a request written for either protocol: names in lower
/// case, a caller's Host as `:authority`, and no connection-specific field.
fn h2Request(arena: Allocator, value: Request) !Request {
    var result = value;
    const headers = try arena.alloc(Header, value.headers.len);
    var count: usize = 0;
    next: for (value.headers) |header| {
        if (std.ascii.eqlIgnoreCase(header.name, "host")) {
            if (value.caller_host) result.authority = header.value;
            continue;
        }
        for (connection_fields) |name| if (std.ascii.eqlIgnoreCase(header.name, name)) continue :next;
        if (std.ascii.eqlIgnoreCase(header.name, "te") and !std.ascii.eqlIgnoreCase(header.value, "trailers")) continue;
        headers[count] = .{ .name = try std.ascii.allocLowerString(arena, header.name), .value = header.value };
        count += 1;
    }
    result.headers = headers[0..count];
    result.caller_host = false;
    return result;
}

/// Retry only a connection-level failure that happened before a response
/// head. A body failure has already delivered bytes and is not retryable.
fn retryable(err: anyerror) bool {
    return switch (err) {
        error.EndOfStream,
        error.ConnectionClosed,
        error.ConnectionResetByPeer,
        error.ReadFailed,
        error.WriteFailed,
        error.BrokenPipe,
        error.StreamReset,
        error.GoAway,
        error.ConnectionError,
        => true,
        else => false,
    };
}

fn idempotent(method: shared.Method) bool {
    return switch (method) {
        .GET, .HEAD, .OPTIONS, .TRACE, .PUT, .DELETE => true,
        else => false,
    };
}

fn nowNs() u64 {
    return @intCast(time.now(.awake).nanoseconds);
}

fn expired(since: u64, now: u64, timeout_ns: u64) bool {
    return now >= since and now - since >= timeout_ns;
}

pub const Pool = struct {
    io: Io,
    allocator: Allocator,
    config: Config,
    /// Cleartext connector kept in place; its handle borrows this value.
    plain_transport: plain.Connector,
    mutex: Io.Mutex = .init,
    origins: std.ArrayList(*Origin) = .empty,
    dials: usize = 0,

    pub fn init(self: *Pool, config: Config) !void {
        if (config.max_headers == 0) return error.InvalidConfig;
        if (!config.limits.validate()) return error.InvalidConfig;
        self.* = .{
            .io = config.io,
            .allocator = config.allocator,
            .config = config,
            .plain_transport = plain.Connector.init(config.plain),
        };
    }

    /// Close every pooled connection. The pool must not be used afterwards.
    pub fn deinit(self: *Pool) void {
        for (self.origins.items) |origin| {
            for (origin.idle.items) |slot| self.retireSlot(slot);
            origin.idle.deinit(self.allocator);
            if (origin.mux) |mux| mux.destroy();
            self.allocator.destroy(origin);
        }
        self.origins.deinit(self.allocator);
        self.* = undefined;
    }

    /// An accounting snapshot. It takes the pool lock so it is safe to call
    /// while other tasks are checking out connections.
    pub fn stats(self: *Pool) Stats {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        var result: Stats = .{
            .origins = self.origins.items.len,
            .idle_connections = 0,
            .shared_muxes = 0,
            .active = 0,
            .dials = self.dials,
        };
        for (self.origins.items) |origin| {
            result.idle_connections += origin.idle.items.len;
            result.active += origin.active;
            if (origin.mux != null) result.shared_muxes += 1;
        }
        return result;
    }

    /// Dial and send one request to `url_text`. The response body must be
    /// closed; closing it returns the connection or h2 stream to the pool.
    pub fn fetch(self: *Pool, url_text: []const u8, options: RequestOptions) !Response {
        const allocator = self.config.allocator;
        var url = try Url.parse(allocator, url_text);
        defer url.deinit(allocator);
        const key = Key.fromUrl(url) orelse return error.UnsupportedTarget;
        const deadline = if (options.deadline.get() != null)
            options.deadline
        else
            self.config.deadline;
        const connect_deadline = if (options.connect_deadline.get() != null)
            options.connect_deadline
        else
            self.config.connect_deadline;

        var retries: u8 = 0;
        while (true) {
            var lease = try self.acquire(key, &url, deadline, connect_deadline, options);
            errdefer self.abandon(&lease);

            const response = self.exchange(&lease, &url, options, deadline) catch |err| {
                if (retries == 0 and lease.reused and retryable(err) and idempotent(options.method)) {
                    retries += 1;
                    self.abandon(&lease);
                    continue;
                }
                return err;
            };
            return response;
        }
    }

    /// Build the protocol-neutral request from a URL and the caller's fields.
    fn buildRequest(url: *const Url, options: RequestOptions) Request {
        return .{
            .method = options.method,
            .scheme = url.scheme,
            .authority = url.authority,
            .target = url.target,
            .headers = options.headers,
            .caller_host = options.caller_host,
            .body = if (options.body_reader == null) options.body else "",
        };
    }

    /// Acquire either a leased h1 slot or a shared h2 mux. On return the
    /// origin's active count has already been incremented for this caller.
    fn acquire(
        self: *Pool,
        key: Key,
        url: *const Url,
        deadline: time.OptionalTimestamp,
        connect_deadline: time.OptionalTimestamp,
        options: RequestOptions,
    ) !LeaseState {
        var retired: std.ArrayList(*Slot) = .empty;
        defer {
            for (retired.items) |slot| self.retireSlot(slot);
            retired.deinit(self.allocator);
        }
        while (true) {
            if (options.progress) |progress| {
                if (!progress.run(.resolve)) return error.Stopped;
            }
            self.mutex.lockUncancelable(self.io);
            var held = true;
            const origin = self.findOrCreateLocked(key) catch |err| {
                self.mutex.unlock(self.io);
                return err;
            };
            self.purgeIdleLocked(origin, &retired);

            var dead_mux: ?*tls_mux.Mux = null;
            if (origin.mux) |mux| {
                if (!mux.reusable()) {
                    dead_mux = mux;
                    origin.mux = null;
                }
            }

            var state: LeaseState = .{
                .origin = origin,
                .mux = null,
                .slot = null,
                .reused = false,
            };
            if (origin.mux) |mux| {
                if (origin.active < self.config.limits.max_active_per_origin) {
                    origin.active += 1;
                    state.mux = mux;
                    state.reused = true;
                }
            } else if (!origin.dialing and origin.idle.items.len != 0 and
                origin.active < self.config.limits.max_active_per_origin)
            {
                state.slot = origin.idle.pop().?;
                origin.active += 1;
                state.reused = true;
            } else if (!origin.dialing and origin.active < self.config.limits.max_active_per_origin) {
                origin.active += 1;
                origin.dialing = true;
                self.mutex.unlock(self.io);
                held = false;
                if (dead_mux) |mux| mux.destroy();
                dead_mux = null;

                var connection = self.dial(url, deadline, connect_deadline, options) catch |err| {
                    self.clearDialing(origin);
                    self.releaseActive(origin);
                    return err;
                };
                if (connection.protocol == .h2 and connection.readDeadline() != null) {
                    connection.setCancel(null);
                    const mux = tls_mux.Mux.create(
                        self.allocator,
                        self.io,
                        connection,
                        .{
                            .allocator = self.allocator,
                            .max_streams = @intCast(self.config.limits.max_active_per_origin),
                            .max_header_bytes = self.config.max_header_bytes,
                            .max_headers = self.config.max_headers,
                        },
                    ) catch |err| {
                        connection.deinit();
                        self.clearDialing(origin);
                        self.releaseActive(origin);
                        return err;
                    };
                    self.mutex.lockUncancelable(self.io);
                    origin.dialing = false;
                    origin.mux = mux;
                    self.mutex.unlock(self.io);
                    state.mux = mux;
                } else {
                    const slot = self.makeSlot(connection) catch |err| {
                        connection.deinit();
                        self.clearDialing(origin);
                        self.releaseActive(origin);
                        return err;
                    };
                    self.clearDialing(origin);
                    state.slot = slot;
                }
            }
            if (stateValid(state)) {
                if (held) self.mutex.unlock(self.io);
                if (dead_mux) |mux| mux.destroy();
                return state;
            }
            if (dead_mux) |mux| {
                self.mutex.unlock(self.io);
                mux.destroy();
                self.mutex.lockUncancelable(self.io);
            }
            std.debug.assert(held);
            const timeout = self.admissionTimeout(deadline);
            origin.cond.waitTimeout(self.io, &self.mutex, timeout) catch |err| switch (err) {
                error.Timeout => {},
                error.Canceled => {
                    self.mutex.unlock(self.io);
                    return error.Canceled;
                },
            };
            self.mutex.unlock(self.io);
            if (deadline.get()) |ts| {
                if (nowNs() >= ts.nanoseconds) return error.TimedOut;
            }
            if (options.progress) |progress| {
                if (!progress.run(.transfer)) return error.Stopped;
            }
        }
    }

    fn clearDialing(self: *Pool, origin: *Origin) void {
        self.mutex.lockUncancelable(self.io);
        origin.dialing = false;
        self.mutex.unlock(self.io);
    }

    /// Run one exchange over an acquired connection and wrap its body so a
    /// close or abort returns the lease to the pool.
    fn exchange(
        self: *Pool,
        state: *LeaseState,
        url: *const Url,
        options: RequestOptions,
        deadline: time.OptionalTimestamp,
    ) !Response {
        const value = buildRequest(url, options);
        var response: Response = undefined;
        if (state.mux) |mux| {
            const fields = try self.allocator.create(std.heap.ArenaAllocator);
            fields.* = .init(self.allocator);
            var fields_owned = true;
            defer if (fields_owned) freeFields(self.allocator, fields);
            const h2_value = try h2Request(fields.allocator(), value);
            const head_deadline = headDeadline(options.head_timeout, deadline);
            const stream = if (options.body_reader) |reader|
                try self.submitStreaming(mux, h2_value, reader, head_deadline)
            else
                try mux.submit(h2_value, head_deadline);
            errdefer stream.abort();
            stream.setProgress(options.progress);
            response = try stream.response();
            if (head_deadline.nanoseconds != deadline.nanoseconds) stream.setDeadline(deadline);
            const lease = try self.allocator.create(Lease);
            errdefer self.allocator.destroy(lease);
            lease.* = .{
                .pool = self,
                .origin = state.origin,
                .inner = response.body,
                .stream = stream,
                .fields = fields,
            };
            fields_owned = false;
            state.* = .{ .origin = state.origin, .mux = null, .slot = null, .reused = state.reused };
            return .{ .head = response.head, .body = .{
                .ptr = lease,
                .vtable = &lease_vtable,
                .reader = response.body.reader,
            } };
        }

        const slot = state.slot.?;
        slot.connection.setCancel(options.progress);
        const head_deadline = headDeadline(options.head_timeout, deadline);
        armDeadline(slot, head_deadline);
        if (options.body_reader) |reader| {
            response = try slot.client.requestStream(value, reader);
        } else {
            response = try slot.client.request(value);
        }
        if (head_deadline.nanoseconds != deadline.nanoseconds) armDeadline(slot, deadline);
        const lease = try self.allocator.create(Lease);
        errdefer self.allocator.destroy(lease);
        lease.* = .{
            .pool = self,
            .origin = state.origin,
            .inner = response.body,
            .slot = slot,
        };
        state.* = .{ .origin = state.origin, .mux = null, .slot = null, .reused = state.reused };
        return .{ .head = response.head, .body = .{
            .ptr = lease,
            .vtable = &lease_vtable,
            .reader = response.body.reader,
        } };
    }

    fn armDeadline(slot: *Slot, deadline: time.OptionalTimestamp) void {
        slot.connection.setDeadline(deadline) catch |err| switch (err) {
            // A transport without a socket deadline still bounds reads in its
            // own adapter; the error only says the raw socket cannot be armed.
            error.DeadlineUnsupported => {},
        };
    }

    fn headDeadline(head_timeout: time.OptionalDuration, deadline: time.OptionalTimestamp) time.OptionalTimestamp {
        const budget = head_timeout.get() orelse return deadline;
        const at = time.Timestamp.now(.awake).add(budget) catch return deadline;
        return transport.earlier(time.OptionalTimestamp.init(at) catch return deadline, deadline);
    }

    fn submitStreaming(
        self: *Pool,
        mux: *tls_mux.Mux,
        value: Request,
        reader: *Io.Reader,
        deadline: time.OptionalTimestamp,
    ) !*tls_mux.Stream {
        _ = self;
        const stream = try mux.begin(value, deadline);
        errdefer stream.abort();
        const writer = stream.bodyWriter();
        var buffer: [16 * 1024]u8 = undefined;
        while (true) {
            const n = reader.readSliceShort(&buffer) catch return error.ReadFailed;
            if (n == 0) break;
            try writer.write(buffer[0..n]);
        }
        writer.close();
        return stream;
    }

    /// Release an acquisition that never became a caller-visible response.
    fn abandon(self: *Pool, state: *LeaseState) void {
        if (state.mux != null) {
            self.releaseActive(state.origin);
        } else if (state.slot) |slot| {
            self.retireSlot(slot);
            self.releaseActive(state.origin);
        }
        state.* = .{ .origin = state.origin, .mux = null, .slot = null, .reused = state.reused };
    }

    fn dial(
        self: *Pool,
        url: *const Url,
        deadline: time.OptionalTimestamp,
        connect_deadline: time.OptionalTimestamp,
        options: RequestOptions,
    ) !transport.Connection {
        const connector = switch (url.scheme) {
            .http => self.plain_transport.handle(),
            .https => self.config.tls orelse return error.TlsUnsupported,
        };
        const connection = try connector.connect(.{
            .io = self.io,
            .gpa = self.config.allocator,
            .url = url.*,
            .deadline = deadline,
            .connect_deadline = connect_deadline,
            .handshake_timeout = options.handshake_timeout,
            .progress = options.progress,
            .address = options.address,
        });
        self.mutex.lockUncancelable(self.io);
        self.dials += 1;
        self.mutex.unlock(self.io);
        return connection;
    }

    fn makeSlot(self: *Pool, connection: transport.Connection) !*Slot {
        const slot = try self.allocator.create(Slot);
        errdefer self.allocator.destroy(slot);
        const client = try self.allocator.create(Client);
        errdefer self.allocator.destroy(client);
        slot.* = .{ .client = client, .connection = connection, .idle_since = nowNs() };
        try client.attached(connection.reader, connection.writer, .{
            .protocol = connection.protocol,
            .common = .{
                .allocator = self.allocator,
                .max_header_bytes = self.config.max_header_bytes,
                .max_headers = self.config.max_headers,
                .read_cause = connection.cause(),
            },
        });
        return slot;
    }

    fn retireSlot(self: *Pool, slot: *Slot) void {
        slot.client.deinit();
        self.allocator.destroy(slot.client);
        slot.connection.deinit();
        self.allocator.destroy(slot);
    }

    /// Return a healthy h1 slot to its bucket, enforcing the idle bound.
    fn retain(self: *Pool, origin: *Origin, slot: *Slot) void {
        var dropped: std.ArrayList(*Slot) = .empty;
        defer {
            for (dropped.items) |old| self.retireSlot(old);
            dropped.deinit(self.allocator);
        }
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.config.limits.max_idle_per_origin == 0) {
            dropped.append(self.allocator, slot) catch self.retireSlot(slot);
        } else {
            slot.idle_since = nowNs();
            origin.idle.append(self.allocator, slot) catch {
                dropped.append(self.allocator, slot) catch self.retireSlot(slot);
            };
            if (origin.idle.items.len > self.config.limits.max_idle_per_origin) {
                const excess = origin.idle.items.len - self.config.limits.max_idle_per_origin;
                for (0..excess) |_| {
                    const old = origin.idle.orderedRemove(0);
                    dropped.append(self.allocator, old) catch self.retireSlot(old);
                }
            }
        }
        if (origin.active > 0) origin.active -= 1;
        origin.cond.broadcast(self.io);
    }

    fn releaseActive(self: *Pool, origin: *Origin) void {
        self.mutex.lockUncancelable(self.io);
        if (origin.active > 0) origin.active -= 1;
        var dead_mux: ?*tls_mux.Mux = null;
        if (origin.mux) |mux| {
            if (!mux.reusable()) {
                dead_mux = mux;
                origin.mux = null;
            }
        }
        origin.cond.broadcast(self.io);
        self.mutex.unlock(self.io);
        if (dead_mux) |mux| mux.destroy();
    }

    fn findOrCreateLocked(self: *Pool, key: Key) !*Origin {
        for (self.origins.items) |origin| {
            if (origin.key.eql(&key)) return origin;
        }
        const origin = try self.allocator.create(Origin);
        errdefer self.allocator.destroy(origin);
        origin.* = .{ .key = key };
        try self.origins.append(self.allocator, origin);
        return origin;
    }

    fn purgeIdleLocked(self: *Pool, origin: *Origin, retired: *std.ArrayList(*Slot)) void {
        const now = nowNs();
        var index = origin.idle.items.len;
        while (index > 0) {
            index -= 1;
            const slot = origin.idle.items[index];
            if (expired(slot.idle_since, now, self.config.limits.idle_timeout_ns)) {
                _ = origin.idle.orderedRemove(index);
                retired.append(self.allocator, slot) catch self.retireSlot(slot);
            }
        }
    }

    fn admissionTimeout(self: *Pool, deadline: time.OptionalTimestamp) Io.Timeout {
        var until = nowNs() + self.config.admission_poll_ns;
        if (deadline.get()) |ts| until = @min(until, ts.nanoseconds);
        return .{ .deadline = .{
            .raw = .{ .nanoseconds = until },
            .clock = .awake,
        } };
    }
};

/// A checked-out connection: exactly one of `slot` and `mux` is set until
/// `exchange` wraps the body, when both are cleared so cleanup stays single.
const LeaseState = struct {
    origin: *Origin,
    mux: ?*tls_mux.Mux,
    slot: ?*Slot,
    reused: bool,
};

fn stateValid(state: LeaseState) bool {
    return state.mux != null or state.slot != null;
}
