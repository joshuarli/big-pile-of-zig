//! A blocking TLS 1.3 client over a caller-owned `std.Io.net.Stream`.
//!
//! The adapter owns TLS buffers and, when it parses PEM, the trust bundle it
//! builds; a bundle handed to it stays the caller's. The caller
//! owns the socket, its lifetime, and ALPN policy. All calls on one connection
//! must be serial. Initialize the value in its final location and do not move
//! or copy it while initialized.
const std = @import("std");
const builtin = @import("builtin");
const posix = std.posix;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const assert = std.debug.assert;
const secureZero = std.crypto.secureZero;
const testing = std.testing;
const net = Io.net;

const tls = @import("tls");
const anchors = @import("anchors.zig");
const Client = @import("Client.zig");
const Handshake = tls.ClientHandshake;
const Bundle = std.crypto.Certificate.Bundle;
const SocketClient = @This();

pub const Options = struct {
    /// How to trust the peer.
    trust: Trust = .none,
    /// Test-only chain-anchor opt-out. Hostname verification still runs.
    /// Ignored when `trust` is not `.none`.
    insecure_no_chain_anchor: bool = false,
    explicit_anchors: bool = false,
    admission: ?tls.certificate.Admission = null,
    offer_tls12: bool = false,
    /// Name for SNI and hostname verification: a DNS name or an address
    /// literal (RFC 9525 §6.2.1), which sends no SNI (RFC 6066 §3). Borrowed
    /// until `deinit`.
    host_name: []const u8,
    /// Caller clock for certificate validity checks.
    now_sec: i64,
    /// ALPN protocols to offer. The slice, entries, and bytes are borrowed
    /// until `deinit`. The adapter reports the selection without enforcing it.
    alpn: []const []const u8 = &.{},
    /// Absolute monotonic deadline for reads and writes, including the handshake.
    /// Null waits indefinitely.
    deadline_ns: ?i96 = null,
    /// Consulted between handshake steps, between application-data reads, and
    /// every 100 ms while waiting for input or output. Returning
    /// true ends the operation with `error.Canceled`. The socket stays caller-owned.
    cancel: ?Cancel = null,

    /// The trust anchors for one connection.
    pub const Trust = union(enum) {
        /// No anchors. `insecure_no_chain_anchor` must be set to connect.
        none,
        /// PEM blocks the adapter parses into a bundle it owns and frees.
        pem: []const u8,
        /// A store the caller already loaded, such as the platform store
        /// `tls_std.trust_store.loadSystem` fills. Borrowed until `deinit`:
        /// it must outlive the `SocketClient` and must not be mutated or
        /// deinitialized while it is borrowed.
        bundle: *const Bundle,
    };

    /// A caller's cancellation hook. It is consulted for the connection's
    /// lifetime, never concurrently with the TLS state, so `context` must
    /// outlive the `SocketClient`. True ends the pending operation with
    /// `error.Canceled`.
    pub const Cancel = struct {
        context: *anyopaque,
        /// True abandons the pending operation.
        shouldCancel: *const fn (context: *anyopaque) bool,
    };
};

pub const TransportReadError = net.Stream.Reader.Error;
pub const TransportWriteError = net.Stream.Writer.Error;
pub const DeadlineError = error{
    /// The absolute monotonic deadline expired during a socket operation.
    TimedOut,
};
pub const ReadError = Client.Error || TransportReadError || TransportWriteError ||
    DeadlineError || error{
    TransportClosed,
    NoReadCompletion,
    /// The Io implementation cannot wait for a socket read concurrently; the
    /// adapter's deadline and cancel poll require it.
    ConcurrencyUnavailable,
};
pub const WriteError = Client.Error || TransportWriteError || DeadlineError || error{TransportClosed};
pub const InitError = Client.InitError || ReadError || anchors.BuildError ||
    tls.p256.Error || Io.RandomSecureError;

const Life = enum { empty, initialized };
const ReceiveResult = enum { received, eof, retry };

io: Io,
allocator: Allocator,
socket: net.Stream,
client: Client = undefined,
legacy: ?*tls.tls12.Client = null,
record: [tls.RecordBuffer.min_storage]u8 = undefined,
out: [tls.frame.max_wire_record_len]u8 = undefined,
reassembly: [Handshake.recommended_handshake_storage]u8 = undefined,
bundle: Bundle = .empty,
owns_bundle: bool = false,
life: Life = .empty,
input: Io.Reader = undefined,
output: Io.Writer = undefined,
deadline_ns: ?i96 = null,
/// Defaulted so a client built by hand cannot carry an undefined hook.
cancel: ?Options.Cancel = null,
expired_flag: bool = false,
read_error: ?ReadError = null,
write_error: ?WriteError = null,
latched_peer_alert: ?tls.alert.Alert = null,
pinned: *SocketClient = undefined,

/// Complete a TLS handshake over `socket`. The socket remains caller-owned on
/// success and failure. A failed init releases every acquired TLS resource;
/// `deinit` is safe afterward, and the caller can still close or reuse `socket`.
pub fn init(
    self: *SocketClient,
    allocator: Allocator,
    io: Io,
    socket: net.Stream,
    options: Options,
) InitError!void {
    self.* = .{
        .io = io,
        .allocator = allocator,
        .socket = socket,
        .deadline_ns = options.deadline_ns,
        .cancel = options.cancel,
        .pinned = self,
    };
    errdefer self.deinit();

    if (options.trust == .pem) {
        self.bundle = try anchors.build(allocator, options.trust.pem, options.now_sec);
        self.owns_bundle = true;
    }

    var keypairs: Handshake.KeyPairs = try .init(.generate());
    defer keypairs.secureZero();
    var random: tls.Random = .empty;
    try io.randomSecure(&random.data);
    defer random.secureZero();

    const ca: ?*const Bundle = switch (options.trust) {
        .none => null,
        .pem => &self.bundle,
        .bundle => |bundle| bundle,
    };
    try self.client.init(&.{
        .ca = ca,
        .insecure_no_chain_anchor = options.insecure_no_chain_anchor,
        .host_name = options.host_name,
        .now_sec = options.now_sec,
        .alpn = options.alpn,
    }, .{
        .keypairs = keypairs,
        .host_name = options.host_name,
        .now_sec = options.now_sec,
        .random = random,
        .alpn_protocols = options.alpn,
        .reassembly = &self.reassembly,
    }, .{ .record = &self.record, .out = &self.out });
    self.life = .initialized;
    self.client.hs.policy.explicit_anchors = options.explicit_anchors;
    self.client.hs.policy.admission = options.admission;
    if (options.offer_tls12) {
        const legacy = try allocator.create(tls.tls12.Client);
        legacy.* = .init(.{
            .host_name = options.host_name,
            .client_random = random.data,
            .root_ca = ca,
            .now_sec = options.now_sec,
            .alpn_protocols = options.alpn,
            .insecure_no_chain_anchor = options.insecure_no_chain_anchor,
            .explicit_anchors = options.explicit_anchors,
            .admission = options.admission,
        });
        self.legacy = legacy;
        self.client.legacy = legacy;
        self.client.hs.core.offer_tls12 = true;
    }

    self.input = .{
        .vtable = &.{ .stream = stream, .readVec = readVec },
        .buffer = &.{},
        .seek = 0,
        .end = 0,
    };
    self.output = .{
        .vtable = &.{ .drain = drain, .flush = flush, .rebase = rebase },
        .buffer = &.{},
        .end = 0,
    };
    try self.handshake();
}

/// Release TLS state and owned trust anchors. This never closes the socket.
/// It is idempotent, including after a failed `init`.
// ziglint-ignore: Z030 -- failed-init diagnostics remain inspectable; the socket is borrowed.
pub fn deinit(self: *SocketClient) void {
    if (self.life == .empty) {
        if (self.owns_bundle) self.bundle.deinit(self.allocator);
        self.owns_bundle = false;
        return;
    }
    assert(self.pinned == self);
    self.client.deinit();
    if (self.legacy) |legacy| {
        legacy.deinit();
        self.allocator.destroy(legacy);
        self.legacy = null;
    }
    self.life = .empty;
    if (self.owns_bundle) self.bundle.deinit(self.allocator);
    self.owns_bundle = false;
    secureZero(u8, &self.record);
    secureZero(u8, &self.out);
    secureZero(u8, &self.reassembly);
}

pub fn reader(self: *SocketClient) *Io.Reader {
    assert(self.life == .initialized);
    assert(self.pinned == self);
    return &self.input;
}

pub fn writer(self: *SocketClient) *Io.Writer {
    assert(self.life == .initialized);
    assert(self.pinned == self);
    return &self.output;
}

/// The authenticated ALPN selection, borrowed until `deinit`. Requiring a
/// particular protocol is caller policy.
pub fn selectedAlpn(self: *const SocketClient) ?[]const u8 {
    return self.client.selectedAlpn();
}

/// The exact peer alert after `error.PeerAlert`, including a failed handshake.
pub fn peerAlert(self: *const SocketClient) ?tls.alert.Alert {
    return self.latched_peer_alert;
}

/// Why the most recent `reader` call failed with `ReadFailed`.
/// A new reader call clears this value before it advances TLS.
pub fn readError(self: *const SocketClient) ?ReadError {
    return self.read_error;
}

/// Why the most recent `writer` or `closeWrite` call failed with `WriteFailed`
/// or an explicit error. The value is stale after a successful call.
pub fn writeError(self: *const SocketClient) ?WriteError {
    return self.write_error;
}

/// Set the absolute monotonic deadline for reads and writes.
/// Clears the previous expiry indication.
pub fn setDeadline(self: *SocketClient, absolute_ns: ?i96) void {
    self.deadline_ns = absolute_ns;
    self.expired_flag = false;
}

/// True only when the last deadline failure was `TimedOut`. Cancellation does
/// not set this flag.
pub fn expired(self: *const SocketClient) bool {
    return self.expired_flag;
}

/// Queue and send `close_notify` after accepted application data. RX remains
/// open and the caller still owns the socket.
pub fn closeWrite(self: *SocketClient) WriteError!void {
    return self.closeWriteFallible() catch |err| self.rememberWriteError(err);
}

fn closeWriteFallible(self: *SocketClient) WriteError!void {
    while (true) {
        try self.flushSend();
        self.client.closeWrite() catch |err| switch (err) {
            error.WouldBlock => {
                try self.makeWriteProgress();
                continue;
            },
            else => {
                self.capturePeerAlert(err);
                return err;
            },
        };
        try self.flushSend();
        return;
    }
}

fn stream(
    erased: *Io.Reader,
    destination: *Io.Writer,
    limit: Io.Limit,
) Io.Reader.StreamError!usize {
    const self: *SocketClient = @alignCast(@fieldParentPtr("input", erased));
    self.read_error = null;
    const plaintext = (self.nextApplication() catch |err|
        return self.failRead(err)) orelse return error.EndOfStream;
    const accepted = try destination.write(limit.sliceConst(plaintext));
    self.client.consumeApplication(accepted);
    return accepted;
}

fn readVec(erased: *Io.Reader, iovecs: [][]u8) Io.Reader.Error!usize {
    const self: *SocketClient = @alignCast(@fieldParentPtr("input", erased));
    self.read_error = null;
    const plaintext = (self.nextApplication() catch |err|
        return self.failRead(err)) orelse return error.EndOfStream;
    const copied = copyInto(iovecs, plaintext);
    self.client.consumeApplication(copied);
    return copied;
}

fn drain(
    erased: *Io.Writer,
    data: []const []const u8,
    splat: usize,
) Io.Writer.Error!usize {
    const self: *SocketClient = @alignCast(@fieldParentPtr("output", erased));
    return self.push(erased, data, splat) catch |err| self.failWrite(err);
}

fn flush(erased: *Io.Writer) Io.Writer.Error!void {
    const self: *SocketClient = @alignCast(@fieldParentPtr("output", erased));
    self.flushSend() catch |err| return self.failWrite(err);
}

fn rebase(_: *Io.Writer, _: usize, _: usize) Io.Writer.Error!void {
    // The direct writer has no owned plaintext staging buffer to rebase.
}

fn nextApplication(self: *SocketClient) ReadError!?[]const u8 {
    while (true) {
        // The hook outlives the handshake: a caller watching a stream needs a
        // blocked application read to come back so it can stop.
        if (self.cancel) |cancel| {
            if (cancel.shouldCancel(cancel.context)) return error.Canceled;
        }
        const event = try self.step();
        switch (event) {
            .application_data => |bytes| return bytes,
            .closed => return null,
            .close_notify,
            .handshake_complete,
            .progress,
            .key_update,
            .new_session_ticket,
            => {},
            .need_output => try self.flushSend(),
            .need_input => switch (try self.readSocket()) {
                .received, .retry => {},
                .eof => self.client.endInput(),
            },
        }
    }
}

fn handshake(self: *SocketClient) ReadError!void {
    while (true) {
        // A black-holed handshake is one blocking read, so the read itself is
        // bounded by `cancel_poll_ns` below and this check runs between steps.
        if (self.cancel) |cancel| {
            if (cancel.shouldCancel(cancel.context)) return error.Canceled;
        }
        switch (try self.step()) {
            .handshake_complete => return,
            // Handshake completion must precede application data. Reject an
            // out-of-order event rather than spin on its pinned plaintext.
            .application_data => return error.UnexpectedRecord,
            .need_output => try self.flushSend(),
            .need_input => switch (try self.readSocket()) {
                .received, .retry => {},
                .eof => self.client.endInput(),
            },
            .progress, .key_update, .new_session_ticket => {},
            .close_notify, .closed => return error.UnexpectedEof,
        }
    }
}

fn step(self: *SocketClient) Client.Error!Client.Event {
    return self.client.next() catch |err| {
        self.capturePeerAlert(err);
        self.bestEffortFailureOutput(err);
        return err;
    };
}

fn capturePeerAlert(self: *SocketClient, err: Client.Error) void {
    if (err == error.PeerAlert) {
        if (self.client.lastPeerAlert()) |peer_alert|
            self.latched_peer_alert = peer_alert;
    }
}

/// A local failure can leave a record or fatal alert pending. Drain it without
/// replacing the protocol error that the caller needs to see.
fn bestEffortFailureOutput(self: *SocketClient, err: Client.Error) void {
    if (err == error.PeerAlert or err == error.Closed) return;
    self.flushSend() catch |write_err| {
        self.write_error = write_err;
        return;
    };
    if (self.client.sendBuffer().len != 0) return;
    _ = self.client.next() catch |retry_err| assert(retry_err == err);
    self.flushSend() catch |write_err| {
        self.write_error = write_err;
    };
}

fn push(
    self: *SocketClient,
    writer_interface: *Io.Writer,
    data: []const []const u8,
    splat: usize,
) WriteError!usize {
    var total: usize = 0;
    const buffered = writer_interface.buffered();
    if (buffered.len != 0) {
        total += try self.pushSlice(buffered);
    }
    for (data, 0..) |slice, index| {
        const repeat = if (index + 1 == data.len) splat else 1;
        for (0..repeat) |_| total += try self.pushSlice(slice);
    }
    return writer_interface.consume(total);
}

fn pushSlice(self: *SocketClient, plaintext: []const u8) WriteError!usize {
    var rest = plaintext;
    while (rest.len != 0) {
        const accepted = self.client.write(rest) catch |err| switch (err) {
            error.WouldBlock => {
                try self.makeWriteProgress();
                continue;
            },
            else => {
                self.capturePeerAlert(err);
                return err;
            },
        };
        rest = rest[accepted..];
        try self.flushSend();
    }
    return plaintext.len;
}

fn makeWriteProgress(self: *SocketClient) WriteError!void {
    try self.flushSend();
    if (self.client.sendBuffer().len != 0) return;
    const event = self.client.next() catch |err| {
        self.capturePeerAlert(err);
        return err;
    };
    if (event == .need_output) try self.flushSend();
}

/// A read that returns when its deadline passes, or one that returns every
/// `cancel_poll_ns` so the caller's cancel hook can run and the read can be
/// retried. Only a real deadline sets `expired_flag`.
const ReadBound = enum { deadline, cancel_poll };

/// Maximum socket wait between cancellation checks.
const cancel_poll_ns: i96 = 100 * std.time.ns_per_ms;

fn readSocket(self: *SocketClient) ReadError!ReceiveResult {
    const buffer = self.client.receiveBuffer();
    if (buffer.len == 0) {
        try self.flushSend();
        return .retry;
    }
    if (self.cancel != null) {
        return self.readSocketDeadline(buffer, self.deadline_ns, .cancel_poll);
    }
    if (self.deadline_ns) |deadline| return self.readSocketDeadline(buffer, deadline, .deadline);

    const read = try transportRead(self.io, self.socket.socket.handle, buffer);
    if (read == 0) return .eof;
    self.client.received(read);
    return .received;
}

fn readSocketDeadline(
    self: *SocketClient,
    buffer: []u8,
    deadline: ?i96,
    bound: ReadBound,
) ReadError!ReceiveResult {
    const now = Io.Clock.awake.now(self.io).nanoseconds;
    if (deadline) |at| {
        if (now >= at) return self.deadlineExpired();
    }
    // A cancel poll waits at most one slice, and never past the real deadline.
    const wait_ns: i96 = switch (bound) {
        .deadline => deadline orelse std.math.maxInt(i96),
        .cancel_poll => blk: {
            const slice = now + cancel_poll_ns;
            const at = deadline orelse break :blk slice;
            break :blk @min(at, slice);
        },
    };
    const give_up: Io.Clock.Timestamp = Io.Timestamp
        .fromNanoseconds(wait_ns)
        .withClock(Io.Clock.awake);

    var storage: [1]Io.Operation.Storage = undefined;
    var batch: Io.Batch = .init(&storage);
    var iovecs: [1][]u8 = .{buffer};
    _ = batch.add(.{ .net_read = .{
        .socket_handle = self.socket.socket.handle,
        .data = &iovecs,
    } });
    const wait_error: ?Io.Batch.AwaitConcurrentError = wait: {
        batch.awaitConcurrent(self.io, .{ .deadline = give_up }) catch |err|
            break :wait err;
        break :wait null;
    };
    // Timeout does not reap an evented read. Preserve successful racing
    // completions before this batch's stack storage goes out of scope.
    batch.cancel(self.io);
    while (batch.next()) |completion| {
        switch (completion.result) {
            .net_read => |result| {
                const ready = try result;
                if (ready.data_len != 0) self.client.received(ready.data_len);
                if (wait_error != null and wait_error.? == error.Canceled) {
                    return error.Canceled;
                }
                if (ready.data_len == 0) return .eof;
                return .received;
            },
            else => unreachable,
        }
    }
    if (wait_error) |err| return switch (err) {
        // A poll timeout is not an expiry: the handshake loop returns to
        // its cancel check and reads again.
        error.Timeout => self.timeoutResult(bound),
        error.Canceled => error.Canceled,
        error.ConcurrencyUnavailable => error.ConcurrencyUnavailable,
    };
    return error.NoReadCompletion;
}

/// What a wait's timeout means. A cancel poll timeout is a retry, not an
/// expiry: only a real deadline sets `expired_flag`.
fn timeoutResult(self: *SocketClient, bound: ReadBound) ReadError!ReceiveResult {
    return switch (bound) {
        .deadline => self.deadlineExpired(),
        .cancel_poll => .retry,
    };
}

fn deadlineExpired(self: *SocketClient) error{TimedOut} {
    self.expired_flag = true;
    return error.TimedOut;
}

fn failRead(self: *SocketClient, cause: ReadError) error{ReadFailed} {
    self.read_error = cause;
    return error.ReadFailed;
}

fn rememberWriteError(self: *SocketClient, cause: WriteError) WriteError {
    self.write_error = cause;
    return cause;
}

fn failWrite(self: *SocketClient, cause: WriteError) error{WriteFailed} {
    self.write_error = cause;
    return error.WriteFailed;
}

fn transportRead(
    io: Io,
    handle: net.Socket.Handle,
    buffer: []u8,
) TransportReadError!usize {
    var data: [1][]u8 = .{buffer};
    const result = try io.operate(.{ .net_read = .{
        .socket_handle = handle,
        .data = &data,
    } });
    const read = try result.net_read;
    return read.data_len;
}

/// Acknowledge every accepted ciphertext prefix before another socket write.
/// A later error therefore cannot duplicate an already transmitted prefix.
fn flushSend(self: *SocketClient) WriteError!void {
    while (self.client.sendBuffer().len != 0) {
        const wire = self.client.sendBuffer();
        const written = if (self.deadline_ns != null or self.cancel != null)
            try self.writeBounded(wire)
        else
            try transportWrite(self.io, self.socket.socket.handle, wire);
        if (written == 0) return error.TransportClosed;
        self.client.sent(written);
    }
}

// Readiness does not guarantee a whole record fits. Keep the send nonblocking
// without changing the caller-owned descriptor's flags.
fn writeBounded(self: *SocketClient, bytes: []const u8) WriteError!usize {
    const fd = self.socket.socket.handle;
    while (true) {
        try self.io.checkCancel();
        if (self.cancel) |cancel| {
            if (cancel.shouldCancel(cancel.context)) return error.Canceled;
        }
        if (self.deadline_ns) |at| {
            if (Io.Clock.awake.now(self.io).nanoseconds >= at) return self.deadlineExpired();
        }
        const rc = posix.system.sendto(fd, bytes.ptr, bytes.len, posix.MSG.DONTWAIT | posix.MSG.NOSIGNAL, null, 0);
        switch (posix.errno(rc)) {
            .SUCCESS => return @intCast(rc),
            .INTR => continue,
            .AGAIN => {},
            .ALREADY => return error.FastOpenAlreadyInProgress,
            .CONNRESET => return error.ConnectionResetByPeer,
            .NOBUFS, .NOMEM => return error.SystemResources,
            .PIPE, .NOTCONN => return error.SocketUnconnected,
            .AFNOSUPPORT => return error.AddressFamilyUnsupported,
            .HOSTUNREACH => return error.HostUnreachable,
            .NETUNREACH => return error.NetworkUnreachable,
            .TIMEDOUT => return error.ConnectionTimedOut,
            .NETDOWN => return error.NetworkDown,
            else => |err| return posix.unexpectedErrno(err),
        }

        var wait_ns = cancel_poll_ns;
        if (self.deadline_ns) |at| {
            const now = Io.Clock.awake.now(self.io).nanoseconds;
            if (now >= at) return self.deadlineExpired();
            wait_ns = @min(wait_ns, at - now);
        }
        // Round up the final fractional millisecond. Recheck cancellation and
        // the absolute deadline on every interruption instead of restarting poll.
        const timeout_ms: i32 = @intCast(1 + @divTrunc(wait_ns - 1, std.time.ns_per_ms));
        var poll_fds = [_]posix.pollfd{.{ .fd = fd, .events = posix.POLL.OUT, .revents = 0 }};
        switch (posix.errno(posix.system.poll(&poll_fds, 1, timeout_ms))) {
            .SUCCESS, .INTR => continue,
            .NOMEM, .AGAIN => return error.SystemResources,
            else => |err| return posix.unexpectedErrno(err),
        }
    }
}

fn transportWrite(
    io: Io,
    handle: net.Socket.Handle,
    bytes: []const u8,
) TransportWriteError!usize {
    const data: [1][]const u8 = .{bytes};
    const result = try io.operate(.{ .net_write = .{
        .socket_handle = handle,
        .header = "",
        .data = &data,
        .splat = 1,
    } });
    const written = try result.net_write;
    return written;
}

fn copyInto(iovecs: [][]u8, bytes: []const u8) usize {
    var copied: usize = 0;
    for (iovecs) |iovec| {
        if (copied == bytes.len) break;
        const count = @min(iovec.len, bytes.len - copied);
        @memcpy(iovec[0..count], bytes[copied..][0..count]);
        copied += count;
    }
    return copied;
}

// A cancel poll timeout asks the next loop iteration to try again. It is not
// evidence that time ran out, and only a real deadline sets the side channel.
test "deadline wait: a cancel poll timeout is a retry and does not expire" {
    var client: SocketClient = undefined;
    client.expired_flag = false;
    try testing.expectEqual(ReceiveResult.retry, try client.timeoutResult(.cancel_poll));
    try testing.expect(!client.expired());
    try testing.expectError(error.TimedOut, client.timeoutResult(.deadline));
    try testing.expect(client.expired());
    client.setDeadline(null);
    try testing.expect(!client.expired());
}

test "unexpected application data cannot spin the eager handshake" {
    var client: SocketClient = undefined;
    // The rest of this client is undefined on purpose; the handshake reads the
    // cancel hook before its first step.
    client.cancel = null;
    try client.client.init(&.{}, .{
        .keypairs = try .init(.generate()),
        .host_name = null,
        .now_sec = 0,
        .random = .zero,
        .reassembly = &client.reassembly,
    }, .{ .record = &client.record, .out = &client.out });
    defer client.client.deinit();
    client.client.started = true;
    client.client.pending_application = "early";
    try testing.expectError(error.UnexpectedRecord, client.handshake());
}

// A caller watching a stream has to be able to stop a read that is already
// waiting, so the hook outlives the handshake and is checked before each
// application-data step.
test "application data: a cancel hook ends a read instead of delivering it" {
    var client: SocketClient = undefined;
    client.cancel = null;
    try client.client.init(&.{}, .{
        .keypairs = try .init(.generate()),
        .host_name = null,
        .now_sec = 0,
        .random = .zero,
        .reassembly = &client.reassembly,
    }, .{ .record = &client.record, .out = &client.out });
    defer client.client.deinit();
    client.client.started = true;
    client.client.pending_application = "early";

    var state: TransferCancel = .{};
    client.cancel = .{ .context = &state, .shouldCancel = TransferCancel.shouldCancel };
    try testing.expectError(error.Canceled, client.nextApplication());
    try testing.expectEqual(@as(usize, 1), state.calls);

    // A hook that says keep going leaves the same client able to deliver the
    // plaintext it had pinned.
    state.stop = false;
    const bytes = (try client.nextApplication()).?;
    try testing.expectEqualStrings("early", bytes);
}

const TransferCancel = struct {
    stop: bool = true,
    calls: usize = 0,

    fn shouldCancel(context: *anyopaque) bool {
        const self: *TransferCancel = @ptrCast(@alignCast(context));
        self.calls += 1;
        return self.stop;
    }
};

test "deadline batches reap pending reads and preserve completions that race cancellation" {
    const Probe = @import("socket_client_test_io.zig").BatchProbe;
    const Scenario = enum {
        timeout,
        canceled,
        unsupported,
        missing,
        timeout_race,
        canceled_race,
    };
    for (std.enums.values(Scenario)) |scenario| {
        var probe: Probe = .init(
            switch (scenario) {
                .timeout, .timeout_race => error.Timeout,
                .canceled, .canceled_race => error.Canceled,
                .unsupported => error.ConcurrencyUnavailable,
                .missing => null,
            },
            switch (scenario) {
                .timeout_race, .canceled_race => 0x16,
                else => null,
            },
        );
        var vtable = testing.io.vtable.*;
        vtable.batchAwaitConcurrent = Probe.awaitConcurrent;
        vtable.batchCancel = Probe.cancel;
        vtable.now = Probe.now;
        const io: Io = .{ .userdata = &probe, .vtable = &vtable };
        var client: SocketClient = .{
            .io = io,
            .allocator = testing.allocator,
            .socket = .{ .socket = .{ .handle = -1, .address = undefined } },
        };
        try client.client.init(&.{}, .{
            .keypairs = try .init(.generate()),
            .host_name = null,
            .now_sec = 0,
            .random = .zero,
            .reassembly = &client.reassembly,
        }, .{ .record = &client.record, .out = &client.out });
        defer client.client.deinit();
        const before = client.client.receiveBuffer().len;
        const result = client.readSocketDeadline(
            client.client.receiveBuffer(),
            12345,
            .deadline,
        );
        switch (scenario) {
            .timeout => try testing.expectError(error.TimedOut, result),
            .canceled, .canceled_race => try testing.expectError(error.Canceled, result),
            .unsupported => try testing.expectError(error.ConcurrencyUnavailable, result),
            .missing => try testing.expectError(error.NoReadCompletion, result),
            .timeout_race => try testing.expectEqual(ReceiveResult.received, try result),
        }
        try testing.expect(probe.cancel_called);
        try testing.expectEqual(scenario == .timeout, client.expired());
        const accepted: usize = if (probe.complete_on_cancel != null) 1 else 0;
        try testing.expectEqual(before - accepted, client.client.receiveBuffer().len);
    }
}

// RFC 8446 §5.1. A blocked transport must retain exactly the unsent record tail.
test "a stalled peer permits cancellation and expiry after a partial write" {
    var fds: [2]posix.fd_t = undefined;
    const flags = if (builtin.os.tag == .linux) posix.SOCK.CLOEXEC else 0;
    const pair = posix.system.socketpair(posix.AF.UNIX, posix.SOCK.STREAM | flags, 0, &fds);
    try testing.expectEqual(.SUCCESS, posix.errno(pair));
    defer _ = posix.system.close(fds[0]);
    defer _ = posix.system.close(fds[1]);

    // Limit the sender so one record cannot fit. Bound even a regressed blocking send.
    const size: c_int = 1024;
    try posix.setsockopt(fds[0], posix.SOL.SOCKET, posix.SO.SNDBUF, std.mem.asBytes(&size));
    const guard: posix.timeval = .{ .sec = 2, .usec = 0 };
    try posix.setsockopt(fds[0], posix.SOL.SOCKET, posix.SO.SNDTIMEO, std.mem.asBytes(&guard));

    const Stop = struct {
        client: *const Client,
        remaining: usize = 0,

        fn check(context: *anyopaque) bool {
            const state: *@This() = @ptrCast(@alignCast(context));
            const pending = state.client.sendBuffer().len;
            if (pending == state.remaining) return true;
            state.remaining = pending;
            return false;
        }
    };
    var client: SocketClient = undefined;
    var stop: Stop = .{ .client = &client.client };
    client.io = testing.io;
    client.socket.socket.handle = fds[0];
    client.setDeadline(null);
    client.cancel = .{ .context = &stop, .shouldCancel = Stop.check };
    client.client.use_legacy = false;
    for (&client.out, 0..) |*byte, i| byte.* = @truncate(i);
    client.client.pending_send = &client.out;
    const start = Io.Clock.awake.now(testing.io).nanoseconds;
    try testing.expectError(error.Canceled, client.flushSend());
    try testing.expect(!client.expired());
    const tail = client.client.sendBuffer();
    try testing.expect(tail.len > 0);
    try testing.expect(tail.len < client.out.len);

    client.cancel = null;
    const deadline = Io.Clock.awake.now(testing.io).nanoseconds + 10 * std.time.ns_per_ms;
    client.setDeadline(deadline);
    try testing.expectError(error.TimedOut, client.flushSend());
    const finish = Io.Clock.awake.now(testing.io).nanoseconds;
    try testing.expect(finish >= deadline);
    try testing.expect(finish - start < guard.sec * std.time.ns_per_s);
    try testing.expect(client.expired());
    try testing.expectEqual(tail.len, client.client.sendBuffer().len);
    var received: [tls.frame.max_wire_record_len]u8 = undefined;
    var n: usize = 0;
    while (n < client.out.len - tail.len) {
        const rc = posix.system.recvfrom(fds[1], received[n..].ptr, received.len - n, posix.MSG.DONTWAIT, null, null);
        try testing.expectEqual(.SUCCESS, posix.errno(rc));
        try testing.expect(rc > 0);
        n += @intCast(rc);
    }
    try testing.expectEqual(client.out.len - tail.len, n);
    try testing.expectEqualSlices(u8, client.out[0..n], received[0..n]);
    try testing.expectEqualSlices(u8, client.out[n..], client.client.sendBuffer());
}
