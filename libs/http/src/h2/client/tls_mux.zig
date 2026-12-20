//! A multiplexed HTTP/2 client whose transport has one owner.
//!
//! `tls_nonblocking.SocketClient` requires every call on one connection to be
//! serial. A cleartext socket tolerates a reader on one thread and a writer on
//! another, which is what `mux` does, but a TLS record layer does not: both
//! halves share handshake state, sequence numbers, and receive buffers. This
//! multiplexer keeps all of that on one task. That task owns the TLS transport,
//! the h2 `Connection`, and the `Driver`; other tasks exchange requests and
//! response bytes with it through stream handles guarded by one mutex.
//!
//! `submit` returns a `Stream` immediately. The owner task opens the h2 stream
//! and publishes its handle state; `response`, the body reader, and the body
//! writer wait on that state through a condition. DATA is copied into the
//! owning stream's buffer on arrival. The connection window is credited at
//! once, so a reader nobody drains cannot hold up its siblings, while the
//! stream window stays charged until the caller consumes those bytes.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const mem = std.mem;
const ascii = std.ascii;

const time = @import("stdx").time;

const shared = @import("../../client/root.zig");
const transport = @import("../../client/transport.zig");
const Header = @import("../../header.zig").Header;
const Headers = @import("../../header.zig").Headers;
const Status = @import("../../status.zig").Status;
const frame = @import("../frame.zig");
const connection_mod = @import("connection.zig");
const Connection = connection_mod.Connection;
const Event = connection_mod.Event;
const Driver = @import("driver.zig").Driver;

pub const Protocol = shared.Protocol;
pub const Request = shared.Request;
pub const Response = shared.Response;
pub const ResponseHead = shared.ResponseHead;
pub const Body = shared.Body;
pub const BodyWriter = shared.BodyWriter;
pub const GoAway = shared.GoAway;

// ast-grep-ignore: public-struct-field-default -- options bag; defaults are the policy
pub const Options = struct {
    allocator: Allocator,
    max_streams: u16 = 32,
    max_header_bytes: usize = 16 * 1024,
    max_headers: usize = 128,
    /// Upper bound on request-body bytes queued for the owner but not yet
    /// sent. A writer blocks when the queue is full instead of growing it
    /// without limit.
    max_queued_body_bytes: usize = 64 * 1024,
    /// How long the owner waits for transport bytes before it checks again
    /// for work from other tasks. It also bounds the latency between a
    /// caller's write and the frame reaching the wire.
    poll_interval: u64 = 20 * std.time.ns_per_ms,
};

const OpenState = enum { pending, opened, failed };

/// One request and its response, shared between a caller and the owner task.
/// Every field except `mux` is read and written under `mux.mutex`.
pub const Stream = struct {
    mux: *Mux,
    id: u31 = 0,
    generation: u32 = 0,
    deadline: time.OptionalTimestamp,
    arena: std.heap.ArenaAllocator,
    request: connection_mod.Request,
    end_stream: bool,
    open_state: OpenState = .pending,
    open_err: ?anyerror = null,
    head: ?ResponseHead = null,
    failed: ?anyerror = null,
    reset_code: ?u32 = null,
    /// Response bytes delivered by the owner and not yet handed to the caller.
    data: std.ArrayList(u8),
    data_start: usize = 0,
    /// Bytes buffered here whose stream-window credit the peer has not got
    /// back yet. Cleared in slices as the caller reads.
    outstanding: u32 = 0,
    /// Request-body bytes the caller queued and the owner has not sent.
    out: std.ArrayList(u8),
    out_end: bool = false,
    want_cancel: bool = false,
    cancel_code: frame.ErrorCode = .cancel,
    /// Consulted at least once per poll interval while the caller waits; false
    /// resets this stream alone.
    progress: ?transport.Progress = null,
    /// Application bytes the caller consumed and the owner must credit.
    credit: u32 = 0,
    remote_end: bool = false,
    retired: bool = false,
    request_closed: bool = false,
    response_taken: bool = false,
    user_done: bool = false,
    body_outcome: ?shared.Outcome = null,
    cond: Io.Condition,
    body: Body,
    body_reader: Io.Reader,
    writer: BodyWriter,

    /// Wait for the response head.
    pub fn response(self: *Stream) !Response {
        const mux = self.mux;
        mux.mutex.lockUncancelable(mux.io);
        defer mux.mutex.unlock(mux.io);

        while (self.head == null) {
            if (self.failed) |err| return mapHeadError(err);
            if (self.open_err) |err| return err;
            if (mux.fatal) |err| return mapHeadError(err);
            try self.checkDeadlineLocked();
            self.waitLocked() catch |err| switch (err) {
                error.Timeout => {
                    self.timeoutLocked();
                    return error.TimedOut;
                },
                error.Canceled => return error.Canceled,
            };
        }
        if (self.response_taken) return error.ResponseTaken;
        self.response_taken = true;
        return .{ .head = self.head.?, .body = self.body };
    }

    /// Let `progress` stop the caller's waits on this stream. A stop resets
    /// the stream and fails the wait with `error.Canceled`.
    pub fn setProgress(self: *Stream, progress: ?transport.Progress) void {
        const mux = self.mux;
        mux.mutex.lockUncancelable(mux.io);
        defer mux.mutex.unlock(mux.io);
        self.progress = progress;
    }

    /// Replace the deadline that bounds the caller's waits from now on.
    pub fn setDeadline(self: *Stream, deadline: time.OptionalTimestamp) void {
        const mux = self.mux;
        mux.mutex.lockUncancelable(mux.io);
        defer mux.mutex.unlock(mux.io);
        self.deadline = deadline;
        mux.broadcast(self);
    }

    /// A writer for a request body after `Mux.begin`.
    pub fn bodyWriter(self: *Stream) BodyWriter {
        return self.writer;
    }

    /// Drop the exchange. The owner resets the h2 stream when it is still
    /// unfinished; siblings and the connection stay alive.
    pub fn abort(self: *Stream) void {
        const mux = self.mux;
        mux.mutex.lockUncancelable(mux.io);
        defer mux.mutex.unlock(mux.io);
        self.closeLocked();
    }

    fn mapHeadError(err: anyerror) anyerror {
        return switch (err) {
            error.Reset => error.StreamReset,
            error.GoAway => error.GoAway,
            error.EndOfStream, error.ConnectionClosed, error.ReadFailed => error.ConnectionClosed,
            else => err,
        };
    }

    fn checkDeadlineLocked(self: *Stream) !void {
        const deadline = self.deadline.get() orelse return;
        if (time.now(.awake).nanoseconds < deadline.nanoseconds) return;
        self.timeoutLocked();
        return error.TimedOut;
    }

    fn timeoutLocked(self: *Stream) void {
        self.body_outcome = .{ .local = .timed_out };
        self.failed = error.TimedOut;
        self.cancel_code = .cancel;
        self.want_cancel = true;
    }

    fn readBody(self: *Stream, w: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        const mux = self.mux;
        mux.mutex.lockUncancelable(mux.io);
        defer mux.mutex.unlock(mux.io);

        const cap = limit.minInt(std.math.maxInt(usize));
        if (cap == 0) return 0;

        while (true) {
            const available = self.data.items[self.data_start..];
            if (available.len != 0) {
                const take = available[0..@min(available.len, cap)];
                const n = w.write(take) catch return error.WriteFailed;
                if (n == 0) return error.WriteFailed;
                self.data_start += n;
                const used: u32 = @intCast(n);
                if (self.outstanding >= used) self.outstanding -= used;
                self.credit += used;
                return n;
            }
            if (self.failed) |err| return self.failBody(err);
            if (mux.fatal) |err| return self.failBody(err);
            if (self.remote_end) return error.EndOfStream;

            self.waitLocked() catch |err| switch (err) {
                error.Timeout => {
                    self.timeoutLocked();
                    return error.ReadFailed;
                },
                error.Canceled => return self.failBody(error.Canceled),
            };
        }
    }

    fn failBody(self: *Stream, err: anyerror) error{ReadFailed} {
        self.body_outcome = classify(err, self.reset_code);
        return error.ReadFailed;
    }

    fn bodyOutcome(ptr: *anyopaque) ?shared.Outcome {
        const self: *Stream = @ptrCast(@alignCast(ptr));
        return self.body_outcome;
    }

    fn writeBody(self: *Stream, bytes: []const u8) shared.BodyWriteError!void {
        const mux = self.mux;
        mux.mutex.lockUncancelable(mux.io);
        defer mux.mutex.unlock(mux.io);

        if (self.user_done or self.out_end) return error.Closed;
        self.queueBodyLocked(bytes) catch |err| return switch (err) {
            error.OutOfMemory => error.LocalOutOfMemory,
            error.TimedOut, error.Canceled, error.Reset => error.Reset,
            else => error.Truncated,
        };
    }

    /// Copy `bytes` into the bounded queue, waiting for the owner to drain it
    /// when full. Called with the mux mutex held; the wait releases it.
    fn queueBodyLocked(self: *Stream, bytes: []const u8) !void {
        const mux = self.mux;
        const cap = mux.options.max_queued_body_bytes;
        var offset: usize = 0;
        while (offset < bytes.len) {
            if (self.failed != null or self.open_err != null) return error.Reset;
            if (mux.fatal != null) return error.Truncated;
            const room = cap - @min(cap, self.out.items.len);
            if (room != 0) {
                const take = @min(room, bytes.len - offset);
                try self.out.appendSlice(mux.allocator, bytes[offset..][0..take]);
                offset += take;
                continue;
            }
            self.waitLocked() catch |err| switch (err) {
                error.Timeout => {
                    self.timeoutLocked();
                    return error.TimedOut;
                },
                error.Canceled => return error.Canceled,
            };
        }
    }

    /// Wait for the owner under the stream's deadline, and in poll-interval
    /// slices when a progress hook can stop the wait.
    fn waitLocked(self: *Stream) (error{Timeout} || error{Canceled})!void {
        const mux = self.mux;
        const progress = self.progress orelse return mux.waitLocked(&self.cond, self.deadline);
        const slice: u64 = @intCast(time.now(.awake).nanoseconds + @as(i96, @intCast(mux.options.poll_interval)));
        const deadline = self.deadline.get();
        const until = if (deadline) |ts| @min(ts.nanoseconds, slice) else slice;
        mux.waitLocked(&self.cond, .{ .nanoseconds = until }) catch |err| switch (err) {
            error.Timeout => if (deadline != null and until == deadline.?.nanoseconds) return error.Timeout,
            error.Canceled => return error.Canceled,
        };
        if (progress.run(.transfer)) return;
        if (!self.remote_end) {
            self.failed = error.Canceled;
            self.cancel_code = .cancel;
            self.want_cancel = true;
        }
        return error.Canceled;
    }

    fn closeRequestBody(self: *Stream) void {
        const mux = self.mux;
        mux.mutex.lockUncancelable(mux.io);
        defer mux.mutex.unlock(mux.io);
        if (self.user_done or self.out_end) return;
        self.out_end = true;
    }

    fn closeLocked(self: *Stream) void {
        if (self.user_done) return;
        self.user_done = true;
        if (!self.remote_end) {
            self.body_outcome = .{ .local = .canceled };
            self.failed = error.Canceled;
            self.cancel_code = .cancel;
            self.want_cancel = true;
        }
        self.mux.broadcastAllLocked();
    }
};

pub const Mux = struct {
    io: Io,
    allocator: Allocator,
    options: Options,
    transport: transport.Connection,
    conn: Connection,
    driver: Driver,
    read_buffer: [16 * 1024]u8 = undefined,
    frame_buffer: [9 + 16 * 1024]u8 = undefined,
    mutex: Io.Mutex,
    streams: std.ArrayList(*Stream),
    stopped: bool = false,
    fatal: ?anyerror = null,
    goaway: ?GoAway = null,
    thread: ?std.Thread = null,

    /// Allocate a mux and take ownership of an established h2 TLS connection.
    pub fn create(
        allocator: Allocator,
        io: Io,
        transport_connection: transport.Connection,
        options: Options,
    ) !*Mux {
        var connection = transport_connection;
        const self = try allocator.create(Mux);
        errdefer allocator.destroy(self);
        errdefer connection.deinit();
        try self.init(allocator, io, connection, options);
        return self;
    }

    /// Initialize in its final location. The owner task takes `self`, so the
    /// mux must not move afterwards.
    pub fn init(
        self: *Mux,
        allocator: Allocator,
        io: Io,
        connection: transport.Connection,
        options: Options,
    ) !void {
        const hooks = connection.readDeadline() orelse return error.DeadlineUnsupported;
        self.* = .{
            .io = io,
            .allocator = allocator,
            .options = options,
            .transport = connection,
            .conn = undefined,
            .driver = undefined,
            .mutex = .init,
            .streams = .empty,
        };
        errdefer self.streams.deinit(allocator);
        try self.conn.init(.{
            .allocator = allocator,
            .max_streams = options.max_streams,
            .max_header_bytes = options.max_header_bytes,
            .max_headers = options.max_headers,
        });
        errdefer self.conn.deinit();
        self.driver.init(
            &self.conn,
            self.transport.reader,
            self.transport.writer,
            .{
                .read_buffer = &self.read_buffer,
                .frame_buffer = &self.frame_buffer,
                .read_deadline = hooks,
            },
        );
        try self.driver.flush();
        self.thread = try .spawn(.{}, owner, .{self});
    }

    pub fn deinit(self: *Mux) void {
        self.mutex.lockUncancelable(self.io);
        self.stopped = true;
        self.broadcastAllLocked();
        self.mutex.unlock(self.io);
        // A shutdown wakes a read that the short poll deadline has not yet
        // released. Join before touching the connection: the owner is the
        // only caller of the TLS reader and writer.
        self.transport.shutdown();
        if (self.thread) |thread| thread.join();
        self.thread = null;

        const allocator = self.allocator;
        for (self.streams.items) |stream| self.destroyStream(stream);
        self.streams.deinit(allocator);
        self.conn.deinit();
        self.transport.deinit();
        self.* = undefined;
    }

    /// Free a mux made with `create`. The connection was consumed by `init`.
    pub fn destroy(self: *Mux) void {
        const allocator = self.allocator;
        self.deinit();
        allocator.destroy(self);
    }

    /// Queue a request and return its stream. Response bytes arrive on the
    /// owner task; the caller waits for them with `response` and the body
    /// reader.
    pub fn submit(self: *Mux, value: Request, deadline: time.OptionalTimestamp) !*Stream {
        const stream = try self.start(value, deadline, value.body.len);
        errdefer stream.abort();
        if (value.body.len != 0) {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            try stream.queueBodyLocked(value.body);
        }
        return stream;
    }

    /// Queue a request head without END_STREAM and return its stream. The
    /// caller writes the body through `Stream.bodyWriter` and closes it.
    pub fn begin(self: *Mux, value: Request, deadline: time.OptionalTimestamp) !*Stream {
        if (value.body.len != 0) return error.BodyNotAllowed;
        return self.start(value, deadline, 0);
    }

    /// `submit` and wait for the head in one call.
    pub fn request(self: *Mux, value: Request, deadline: time.OptionalTimestamp) !Response {
        const stream = try self.submit(value, deadline);
        errdefer stream.abort();
        return stream.response();
    }

    /// True when the connection can take another request.
    pub fn reusable(self: *const Mux) bool {
        return !self.stopped and self.fatal == null and self.goaway == null;
    }

    /// The last GOAWAY the peer sent, if any.
    pub fn goAway(self: *const Mux) ?GoAway {
        return self.goaway;
    }

    fn start(
        self: *Mux,
        value: Request,
        deadline: time.OptionalTimestamp,
        content_length: usize,
    ) !*Stream {
        if (value.authority.len == 0) return error.InvalidAuthority;
        for (value.headers) |header| {
            if (header.name.len == 0 or header.name[0] == ':') return error.InvalidHeader;
            if (ascii.eqlIgnoreCase(header.name, "host")) return error.DuplicateAuthority;
            if (!validLowerHeaderName(header.name)) return error.InvalidHeader;
        }

        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.stopped) return error.ConnectionClosed;
        if (self.fatal) |err| return err;
        if (self.goaway != null) return error.GoAway;

        var arena = std.heap.ArenaAllocator.init(self.allocator);
        errdefer arena.deinit();
        const fields = try arena.allocator().alloc(Header, value.headers.len);
        for (value.headers, 0..) |header, index| fields[index] = header;

        const stream = try self.allocator.create(Stream);
        errdefer self.allocator.destroy(stream);
        stream.* = .{
            .mux = self,
            .deadline = deadline,
            .arena = arena,
            .request = .{
                .method = value.method,
                .scheme = value.scheme,
                .authority = value.authority,
                .target = value.target,
                .headers = fields,
            },
            .end_stream = content_length == 0,
            .data = .empty,
            .out = .empty,
            .cond = .init,
            .body = undefined,
            .body_reader = undefined,
            .writer = undefined,
        };
        stream.body = .{ .ptr = stream, .vtable = &body_vtable, .reader = &stream.body_reader };
        stream.body_reader = .{
            .vtable = &body_reader_vtable,
            .buffer = &.{},
            .seek = 0,
            .end = 0,
        };
        stream.writer = .{ .ptr = stream, .vtable = &body_writer_vtable };
        self.streams.append(self.allocator, stream) catch return error.OutOfMemory;
        return stream;
    }

    // Owner task

    fn owner(self: *Mux) void {
        while (true) {
            self.step() catch |err| {
                self.fail(err);
                return;
            };
        }
    }

    /// One turn of the owner: apply caller work, flush output, drain protocol
    /// events, then wait for transport bytes. Every TLS call on this turn is
    /// on the owner task, including the deadline the driver arms.
    fn step(self: *Mux) !void {
        self.mutex.lockUncancelable(self.io);
        if (self.stopped) {
            self.mutex.unlock(self.io);
            return error.Stopped;
        }
        self.processWorkLocked();
        self.mutex.unlock(self.io);
        try self.flush();
        try self.pollEvents();

        const result = try self.driver.read(try self.pollDeadline());
        switch (result) {
            .ready, .timeout => {},
            .eof => return error.EndOfStream,
        }
    }

    fn pollDeadline(self: *Mux) !time.OptionalTimestamp {
        const now: time.Timestamp = try .fromStd(Io.Clock.now(.awake, self.io));
        return time.OptionalTimestamp.init(.fromNanoseconds(now.nanoseconds +| self.options.poll_interval));
    }

    // TLS shares a deadline between reads and writes. A read can consume its
    // whole poll slice before the next request or control frame needs a write.
    fn flush(self: *Mux) !void {
        var earliest: time.OptionalTimestamp = .none;
        self.mutex.lockUncancelable(self.io);
        for (self.streams.items) |stream| {
            if (stream.open_state != .opened or stream.user_done or stream.retired or stream.remote_end or stream.failed != null) continue;
            // An expired request resets its own stream. Passing its expired
            // deadline to TLS would fail the connection and every sibling.
            stream.checkDeadlineLocked() catch {
                self.cancelLocked(stream);
                self.broadcast(stream);
                continue;
            };
            earliest = transport.earlier(earliest, stream.deadline);
        }
        self.mutex.unlock(self.io);
        try self.transport.setDeadline(transport.earlier(earliest, try self.pollDeadline()));
        try self.driver.flush();
    }

    fn cancelLocked(self: *Mux, stream: *Stream) void {
        stream.want_cancel = false;
        // Best effort: the peer may have closed the stream between the
        // caller's abort and this turn, and the outcome is already published.
        self.conn.cancel(stream.id, stream.generation, stream.cancel_code) catch |err| ignoreError(err);
    }

    /// Every mutation of `Connection` happens here, on the owner, under the
    /// mutex that publishes results back to the stream handles.
    fn processWorkLocked(self: *Mux) void {
        for (self.streams.items) |stream| {
            if (stream.retired) continue;
            switch (stream.open_state) {
                .pending => {
                    if (stream.user_done or stream.want_cancel) {
                        stream.retired = true;
                        continue;
                    }
                    stream.checkDeadlineLocked() catch {
                        stream.retired = true;
                        self.broadcast(stream);
                        continue;
                    };
                    if (self.conn.open(stream.request, stream.end_stream)) |opened| {
                        stream.id = opened.id;
                        stream.generation = opened.generation;
                        stream.open_state = .opened;
                    } else |err| {
                        stream.open_state = .failed;
                        stream.open_err = err;
                    }
                    self.broadcast(stream);
                },
                .opened, .failed => {},
            }
            if (stream.open_state != .opened) continue;

            if (stream.want_cancel) {
                self.cancelLocked(stream);
                continue;
            }
            if (stream.credit != 0) {
                const count = stream.credit;
                stream.credit = 0;
                // Best effort: a stream reclaimed after its last read needs
                // no further WINDOW_UPDATE; the connection is ending that
                // stream anyway.
                self.conn.creditStream(stream.id, stream.generation, count) catch |err|
                    ignoreError(err);
            }
            if (stream.out.items.len != 0) {
                const accepted = self.conn.write(
                    stream.id,
                    stream.generation,
                    stream.out.items,
                    false,
                ) catch |err| blk: {
                    stream.failed = err;
                    self.broadcast(stream);
                    break :blk 0;
                };
                if (accepted != 0) {
                    mem.copyForwards(u8, stream.out.items, stream.out.items[accepted..]);
                    stream.out.items.len -= accepted;
                    self.broadcast(stream);
                }
            }
            if (stream.out.items.len == 0 and stream.out_end and !stream.request_closed) {
                stream.request_closed = true;
                _ = self.conn.write(stream.id, stream.generation, &.{}, true) catch |err| blk: {
                    stream.failed = err;
                    self.broadcast(stream);
                    break :blk 0;
                };
            }
        }
    }

    fn pollEvents(self: *Mux) !void {
        while (true) {
            self.mutex.lockUncancelable(self.io);
            const polled = self.conn.poll() catch |err| {
                self.failLocked(err);
                self.mutex.unlock(self.io);
                return err;
            };
            if (polled) |event| {
                self.dispatchLocked(event) catch |err| {
                    self.failLocked(err);
                    self.mutex.unlock(self.io);
                    return err;
                };
            }
            self.mutex.unlock(self.io);
            if (polled == null) break;
            // The writer belongs to this task and a flush can block on the
            // socket, so it runs with no lock held.
            self.flush() catch |err| {
                self.fail(err);
                return err;
            };
        }
    }

    fn dispatchLocked(self: *Mux, event: Event) !void {
        switch (event) {
            .head => |value| {
                const stream = self.findLocked(value.stream) orelse return;
                if (value.head.status.class() == .informational) return;
                if (stream.head != null) return error.UnexpectedResponse;
                stream.head = try self.snapshot(stream, value.head.headers, value.head.status);
                if (value.end_stream) stream.remote_end = true;
                self.broadcast(stream);
            },
            .data => |value| {
                const stream = self.findLocked(value.stream) orelse {
                    try value.lease.release();
                    return;
                };
                const count: u32 = @intCast(value.bytes.len);
                try stream.data.appendSlice(self.allocator, value.bytes);
                stream.outstanding += count;
                // Connection credit returns on arrival; stream credit waits
                // for the caller's body reader.
                try value.lease.buffer(count);
                self.broadcast(stream);
            },
            .trailers => |value| {
                const stream = self.findLocked(value.stream) orelse return;
                stream.remote_end = true;
                self.broadcast(stream);
            },
            .closed => |value| {
                const stream = self.findLocked(value.stream) orelse return;
                stream.remote_end = true;
                stream.outstanding = 0;
                stream.retired = true;
                switch (value.reason) {
                    .reset => |code| {
                        stream.reset_code = code;
                        stream.failed = error.Reset;
                    },
                    .goaway => stream.failed = error.GoAway,
                    .local => |cause| {
                        if (cause == .canceled and stream.failed == null) stream.failed = error.Canceled;
                    },
                    .end_stream => {},
                }
                self.broadcast(stream);
            },
            .writable => {},
            .ping_ack => {},
            .goaway => |value| {
                self.goaway = value;
                self.broadcastAllLocked();
            },
        }
    }

    fn snapshot(self: *Mux, stream: *Stream, headers: Headers, status: Status) !ResponseHead {
        if (headers.items.len > self.options.max_headers) return error.HeadersTooLarge;
        var total: usize = 0;
        for (headers.items) |header| {
            total = std.math.add(usize, total, header.name.len) catch return error.HeadersTooLarge;
            total = std.math.add(usize, total, header.value.len) catch return error.HeadersTooLarge;
        }
        if (total > self.options.max_header_bytes) return error.HeadersTooLarge;

        const arena = stream.arena.allocator();
        const items = try arena.alloc(Header, headers.items.len);
        const bytes = try arena.alloc(u8, total);
        var used: usize = 0;
        for (headers.items, 0..) |header, index| {
            @memcpy(bytes[used..][0..header.name.len], header.name);
            const name = bytes[used..][0..header.name.len];
            used += header.name.len;
            @memcpy(bytes[used..][0..header.value.len], header.value);
            const value = bytes[used..][0..header.value.len];
            used += header.value.len;
            items[index] = .{ .name = name, .value = value };
        }
        return .{
            .protocol = .h2,
            .status = status,
            .headers = .{ .items = items },
        };
    }

    fn findLocked(self: *Mux, id: u31) ?*Stream {
        for (self.streams.items) |stream| {
            if (stream.open_state == .opened and stream.id == id) return stream;
        }
        return null;
    }

    fn fail(self: *Mux, err: anyerror) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.stopped or self.fatal != null) return;
        self.failLocked(err);
    }

    fn failLocked(self: *Mux, err: anyerror) void {
        if (self.fatal == null) self.fatal = err;
        self.broadcastAllLocked();
    }

    // Shared state

    fn broadcast(self: *Mux, stream: *Stream) void {
        stream.cond.broadcast(self.io);
    }

    fn broadcastAllLocked(self: *Mux) void {
        for (self.streams.items) |stream| stream.cond.broadcast(self.io);
    }

    fn waitLocked(
        self: *Mux,
        cond: *Io.Condition,
        deadline: time.OptionalTimestamp,
    ) (error{Timeout} || error{Canceled})!void {
        const timeout: Io.Timeout = if (deadline.get()) |ts|
            .{ .deadline = .{ .raw = .{ .nanoseconds = ts.nanoseconds }, .clock = .awake } }
        else
            .none;
        cond.waitTimeout(self.io, &self.mutex, timeout) catch |err| switch (err) {
            error.Timeout => return error.Timeout,
            error.Canceled => return error.Canceled,
        };
    }

    fn destroyStream(self: *Mux, stream: *Stream) void {
        stream.out.deinit(self.allocator);
        stream.data.deinit(self.allocator);
        stream.arena.deinit();
        self.allocator.destroy(stream);
    }
};

fn classify(err: anyerror, reset_code: ?u32) shared.Outcome {
    return switch (err) {
        error.Reset => .{ .reset = reset_code orelse 0 },
        error.TimedOut => .{ .local = .timed_out },
        error.Canceled => .{ .local = .canceled },
        error.OutOfMemory => .{ .local = .out_of_memory },
        error.BufferTooSmall, error.InputFull => .{ .local = .capacity },
        else => .truncated,
    };
}

fn ignoreError(_: anyerror) void {}

fn validLowerHeaderName(name: []const u8) bool {
    if (name.len == 0 or name[0] == ':') return false;
    for (name) |byte| {
        if (byte >= 'A' and byte <= 'Z') return false;
    }
    return true;
}

const body_vtable: Body.VTable = .{
    .outcome = Stream.bodyOutcome,
    .close = bodyClose,
    .abort = bodyClose,
};

fn bodyClose(ptr: *anyopaque) void {
    const stream: *Stream = @ptrCast(@alignCast(ptr));
    stream.abort();
}

fn bodyReaderStream(
    erased: *Io.Reader,
    w: *Io.Writer,
    limit: Io.Limit,
) Io.Reader.StreamError!usize {
    const stream: *Stream = @alignCast(@fieldParentPtr("body_reader", erased));
    return stream.readBody(w, limit);
}

const body_reader_vtable: Io.Reader.VTable = .{ .stream = bodyReaderStream };

const body_writer_vtable: BodyWriter.VTable = .{
    .write = bodyWrite,
    .close = bodyWriterClose,
};

fn bodyWrite(ptr: *anyopaque, bytes: []const u8) shared.BodyWriteError!void {
    const stream: *Stream = @ptrCast(@alignCast(ptr));
    return stream.writeBody(bytes);
}

fn bodyWriterClose(ptr: *anyopaque) void {
    const stream: *Stream = @ptrCast(@alignCast(ptr));
    stream.closeRequestBody();
}

test "the h2 owner replaces an expired read deadline before writing within the stream deadline" {
    const Probe = struct {
        deadline: time.OptionalTimestamp = .fromNanosecondsComptime(0),

        fn arm(ptr: *anyopaque, deadline: time.OptionalTimestamp) error{DeadlineUnsupported}!void {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            self.deadline = deadline;
        }

        fn readDeadline(_: *anyopaque, _: time.OptionalTimestamp) void {}
        fn cause(_: *const anyopaque) ?anyerror {
            return null;
        }
    };
    const allocator = std.testing.allocator;
    var probe: Probe = .{};
    var reader = Io.Reader.fixed("");
    var out: Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    var mux: Mux = .{
        .io = std.testing.io,
        .allocator = allocator,
        .options = .{ .allocator = allocator, .poll_interval = 120 * std.time.ns_per_s },
        .transport = .{
            .ptr = &probe,
            .reader = &reader,
            .writer = &out.writer,
            .protocol = .h2,
            .vtable = &.{
                .setDeadline = Probe.arm,
                .readCause = Probe.cause,
                .writeCause = Probe.cause,
                .deinit = undefined,
                .setCancel = undefined,
            },
        },
        .conn = undefined,
        .driver = undefined,
        .mutex = .init,
        .streams = .empty,
    };
    try mux.conn.init(.{ .allocator = allocator });
    defer mux.conn.deinit();
    defer {
        for (mux.streams.items) |stream| mux.destroyStream(stream);
        mux.streams.deinit(allocator);
    }
    mux.driver.init(&mux.conn, &reader, &out.writer, .{
        .read_buffer = &mux.read_buffer,
        .frame_buffer = &mux.frame_buffer,
        .read_deadline = .{ .context = &probe, .set = Probe.readDeadline, .cause = Probe.cause },
    });
    const request: Request = .{ .method = .GET, .scheme = .https, .authority = "example.test", .target = "/" };
    const opened = try mux.submit(request, .none);
    mux.mutex.lockUncancelable(mux.io);
    mux.processWorkLocked();
    mux.mutex.unlock(mux.io);
    opened.setDeadline(.fromNanosecondsComptime(0));
    const expired = try mux.submit(request, .fromNanosecondsComptime(0));
    const now: time.Timestamp = try .fromStd(Io.Clock.now(.awake, mux.io));
    const deadline = try time.OptionalTimestamp.init(.fromNanoseconds(now.nanoseconds + 60 * std.time.ns_per_s));
    const active = try mux.submit(request, deadline);
    // One owner turn writes the request, then the empty reader signals EOF.
    try std.testing.expectError(error.EndOfStream, mux.step());
    try std.testing.expectEqual(deadline, probe.deadline);
    try std.testing.expectEqual(@as(u31, 1), opened.id);
    try std.testing.expectError(error.TimedOut, opened.response());
    try std.testing.expectEqual(@as(u31, 3), active.id);
    try std.testing.expectEqual(@as(?anyerror, null), active.failed);
    try std.testing.expectEqual(@as(u31, 0), expired.id);
    try std.testing.expectError(error.TimedOut, expired.response());
}

test "the h2 owner never opens an abandoned request with poisoned fields" {
    const PoisonOnFree = struct {
        bytes: [32]u8 = undefined,

        fn alloc(ctx: *anyopaque, len: usize, alignment: mem.Alignment, _: usize) ?[*]u8 {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            if (len > self.bytes.len or alignment != .@"1") return null;
            return &self.bytes;
        }

        fn free(_: *anyopaque, bytes: []u8, _: mem.Alignment, _: usize) void {
            @memset(bytes, ':');
        }

        const vtable: Allocator.VTable = .{
            .alloc = alloc,
            .resize = Allocator.noResize,
            .remap = Allocator.noRemap,
            .free = free,
        };
    };

    const allocator = std.testing.allocator;
    var mux: Mux = .{
        .io = std.testing.io,
        .allocator = allocator,
        .options = .{ .allocator = allocator },
        .transport = undefined,
        .conn = undefined,
        .driver = undefined,
        .mutex = .init,
        .streams = .empty,
    };
    try mux.conn.init(.{ .allocator = allocator });
    defer mux.conn.deinit();
    defer {
        for (mux.streams.items) |stream| mux.destroyStream(stream);
        mux.streams.deinit(allocator);
    }

    var storage: PoisonOnFree = .{};
    const fields: Allocator = .{ .ptr = &storage, .vtable = &PoisonOnFree.vtable };
    const name = try fields.dupe(u8, "x-request");
    const stream = try mux.submit(.{
        .method = .GET,
        .scheme = .https,
        .authority = "example.test",
        .target = "/",
        .headers = &.{.{ .name = name, .value = "one" }},
    }, .fromNanosecondsComptime(0));
    try std.testing.expectError(error.TimedOut, stream.response());
    stream.abort();
    fields.free(name);

    mux.mutex.lockUncancelable(mux.io);
    defer mux.mutex.unlock(mux.io);
    mux.processWorkLocked();
    try std.testing.expectEqual(@as(?anyerror, null), stream.open_err);
    try std.testing.expectEqual(@as(u31, 0), stream.id);
}
