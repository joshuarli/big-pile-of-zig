const std = @import("std");
const linux = std.os.linux;
const host_net = @import("host_net.zig");
const net = host_net.LinuxSocket;
const tls = @import("tls");
const tls_nonblocking = @import("tls_nonblocking");
const Server = tls_nonblocking.Server;
const Client = tls_nonblocking.Client;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Socket = @This();

refs: usize = 1,
fd: ?i32,
local: net.Address = .{},
peer: net.Address = .{},
secure: ?*Session = null,
/// The listening socket, which other evaluators may accept on as well.
listener: ?*SharedListener = null,
/// Another evaluator opened it: only a listener is of use here.
foreign: bool = false,

/// The most plaintext one `send_some` hands to a TLS session.
const max_queued = 64 * 1024;

/// Either side of a TLS session. What it has to send waits in `outbox`, so that it can read
/// while the peer does not.
const Session = struct {
    engine: union(enum) { server: Server, client: Client },
    legacy: tls.tls12.Client = undefined,
    offers_legacy: bool = false,
    record: [tls.RecordBuffer.min_storage]u8 = undefined,
    out: [17 * 1024]u8 = undefined,
    reassembly: [tls.ClientHandshake.recommended_handshake_storage]u8 = undefined,
    outbox: std.ArrayList(u8) = .empty,
    sent: usize = 0,
    write_closed: bool = false,
    alpn: ?[]const u8 = null,
    alpn_storage: [255]u8 = undefined,

    const Step = union(enum) { again, need_input, complete, ended, data: []const u8 };

    fn step(self: *Session, heap: Allocator) (error{OutOfMemory} || Server.Error || Client.Error)!Step {
        switch (self.engine) {
            inline else => |*engine| {
                try self.collect(heap);
                const event = engine.next() catch |err| {
                    // The alert that names the failure follows it.
                    // ziglint-ignore: Z026 -- the first failure is the one to report
                    _ = engine.next() catch {};
                    try self.collect(heap);
                    return err;
                };
                try self.collect(heap);
                return switch (event) {
                    .need_input => .need_input,
                    .application_data => |data| .{ .data = data },
                    .handshake_complete => .complete,
                    .close_notify, .closed => .ended,
                    .progress, .need_output, .key_update => .again,
                    // A ticket is of no use: no later session would redeem it.
                    else => if (@TypeOf(engine.*) == Client) .again else error.UnexpectedRecord,
                };
            },
        }
    }

    fn collect(self: *Session, heap: Allocator) error{OutOfMemory}!void {
        switch (self.engine) {
            inline else => |*engine| while (engine.sendBuffer().len != 0) {
                try self.outbox.appendSlice(heap, engine.sendBuffer());
                engine.sent(engine.sendBuffer().len);
            },
        }
    }

    fn queue(self: *Session, heap: Allocator, data: []const u8) (error{OutOfMemory} || Error)!usize {
        const taken = data[0..@min(data.len, max_queued)];
        var left = taken;
        while (left.len != 0) {
            const count = switch (self.engine) {
                inline else => |*engine| engine.write(left) catch return error.Tls,
            };
            if (count == 0) return error.Tls;
            try self.collect(heap);
            left = left[count..];
        }
        return taken.len;
    }

    /// Whether everything in the outbox reached the kernel.
    fn flush(self: *Session, fd: i32, failure: *Failure) Error!bool {
        while (self.sent != self.outbox.items.len) {
            const n = net.send(fd, self.outbox.items[self.sent..], null, linux.MSG.DONTWAIT);
            switch (linux.errno(n)) {
                .SUCCESS => self.sent += n,
                .AGAIN => return false,
                .INTR => continue,
                else => |code| return failure.system(code),
            }
        }
        self.outbox.clearRetainingCapacity();
        self.sent = 0;
        return true;
    }

    fn closeWrite(self: *Session, heap: Allocator) error{OutOfMemory}!void {
        if (self.write_closed) return;
        self.write_closed = true;
        switch (self.engine) {
            // A session whose peer already left has no notice to send.
            inline else => |*engine| engine.closeWrite() catch return,
        }
        try self.collect(heap);
    }

    fn receiveBuffer(self: *Session) []u8 {
        return switch (self.engine) {
            inline else => |*engine| engine.receiveBuffer(),
        };
    }

    fn received(self: *Session, count: usize) void {
        switch (self.engine) {
            inline else => |*engine| engine.received(count),
        }
    }

    fn consume(self: *Session, count: usize) void {
        switch (self.engine) {
            inline else => |*engine| engine.consumeApplication(count),
        }
    }

    fn destroy(self: *Session, heap: Allocator) void {
        switch (self.engine) {
            inline else => |*engine| engine.deinit(),
        }
        if (self.offers_legacy) self.legacy.deinit();
        self.outbox.deinit(heap);
        std.crypto.secureZero(u8, std.mem.asBytes(self));
        heap.destroy(self);
    }
};

/// A listening socket that several evaluators can accept on. Only one of them at a time waits on
/// it: a connection would otherwise wake them all to contend for it.
pub const SharedListener = struct {
    refs: std.atomic.Value(usize) = .init(1),
    fd: i32,
    closing: std.atomic.Value(bool) = .init(false),
    /// Held to wait on the socket, and to close it.
    turn: Io.Mutex = .init,
    /// Held to copy its descriptor, and to close it.
    use: Io.Mutex = .init,

    const heap = std.heap.smp_allocator;
    const sync = Io.Threaded.global_single_threaded.io();

    pub fn isOpen(self: *const SharedListener) bool {
        return !self.closing.load(.acquire);
    }

    fn release(self: *SharedListener) void {
        if (self.refs.fetchSub(1, .acq_rel) != 1) return;
        _ = self.close();
        heap.destroy(self);
    }

    /// Stops listening for every evaluator; false when it was already closed. Shutting it down
    /// ends the accepts that wait on it, and the listening even while a child being spawned holds
    /// a copy of the descriptor.
    pub fn close(self: *SharedListener) bool {
        if (self.closing.swap(true, .acq_rel)) return false;
        _ = linux.shutdown(self.fd, linux.SHUT.RDWR);
        self.turn.lockUncancelable(sync);
        defer self.turn.unlock(sync);
        self.use.lockUncancelable(sync);
        defer self.use.unlock(sync);
        _ = linux.close(self.fd);
        return true;
    }

    /// A copy of the descriptor, to wait on without the turn.
    fn copy(self: *SharedListener, failure: *Failure) Error!i32 {
        self.use.lockUncancelable(sync);
        defer self.use.unlock(sync);
        if (!self.isOpen()) return error.Closed;
        const result = linux.fcntl(self.fd, linux.F.DUPFD_CLOEXEC, 0);
        if (linux.errno(result) != .SUCCESS) return failure.system(linux.errno(result));
        return @intCast(result);
    }

    fn accept(self: *SharedListener, address: *net.Address, deadline: Deadline) Error!i32 {
        while (!self.turn.tryLock()) {
            if (!self.isOpen()) return error.Closed;
            try deadline.pause(5);
        }
        defer self.turn.unlock(sync);
        while (self.isOpen()) {
            const result = net.accept(self.fd, true, address);
            switch (linux.errno(result)) {
                .SUCCESS => return @intCast(result),
                .AGAIN => deadline.wait(self.fd, std.posix.POLL.IN) catch |err| return if (self.isOpen()) err else error.Closed,
                .INTR, .CONNABORTED => {},
                else => |code| return if (self.isOpen()) deadline.failure.system(code) else error.Closed,
            }
        }
        return error.Closed;
    }
};

pub const Error = error{ OutOfMemory, Timeout, IoFailure, Closed, PeerLeft, WriteClosed, Credentials, Tls, SecureAlready, Foreign, Interrupted, Unsupported };

pub const Failure = struct {
    errno: ?std.posix.E = null,
    credential: ?anyerror = null,
    /// Why a TLS handshake failed.
    handshake: ?anyerror = null,
    /// The bytes a `send` that failed had handed to the kernel.
    sent: usize = 0,

    fn system(self: *Failure, code: std.posix.E) Error {
        self.errno = code;
        return error.IoFailure;
    }

    fn protocol(self: *Failure, cause: anyerror) Error {
        if (cause == error.OutOfMemory) return error.OutOfMemory;
        self.handshake = cause;
        return error.Tls;
    }

    fn credentials(self: *Failure, cause: anyerror) Error {
        self.credential = cause;
        return error.Credentials;
    }
};

pub const Deadline = struct {
    io: Io,
    end: ?Io.Clock.Timestamp,
    failure: *Failure,

    /// Asked between the slices of a wait whether it goes on.
    context: *anyopaque,
    cancelled: *const fn (*anyopaque) bool,

    /// How long a wait may last before it looks again.
    fn slice(self: Deadline, longest: i64) Error!i32 {
        if (self.cancelled(self.context)) return error.Interrupted;
        const end = self.end orelse return @intCast(longest);
        const ns = Io.Clock.Timestamp.now(self.io, .awake).durationTo(end).raw.toNanoseconds();
        return @intCast(@min(longest, @divFloor(@max(0, ns) + 999999, 1000000)));
    }

    fn passed(self: Deadline) bool {
        const end = self.end orelse return false;
        return end.compare(.lte, .now(self.io, .awake));
    }

    /// Waits until one of `fds` has an event it asks for, a failure or a hang-up.
    fn waitAny(self: Deadline, fds: []std.posix.pollfd) Error!void {
        while (true) {
            const ms = try self.slice(50);
            const n = poll(fds, ms);
            if (n > 0) return;
            if (n < 0 and std.c.errno(n) != .INTR) return self.failure.system(std.c.errno(n));
            if (self.passed()) return error.Timeout;
        }
    }

    fn wait(self: Deadline, fd: i32, events: i16) Error!void {
        var fds = [_]std.posix.pollfd{.{ .fd = fd, .events = events, .revents = 0 }};
        return self.waitAny(&fds);
    }

    fn pause(self: Deadline, longest: i64) Error!void {
        const ms = try self.slice(longest);
        if (self.passed()) return error.Timeout;
        _ = poll(&.{}, ms);
    }
};

/// poll(2), which refuses the address of an empty slice.
fn poll(fds: []std.posix.pollfd, ms: c_int) c_int {
    var unused: [1]std.posix.pollfd = undefined;
    return std.c.poll(if (fds.len == 0) &unused else fds.ptr, @intCast(fds.len), ms);
}

extern "c" fn gai_strerror(code: c_int) [*:0]const u8;

pub const Resolution = union(enum) { addresses: []const net.Address, failure: []const u8 };

/// Every stream address `host` has, in the order the C library gives them.
pub fn resolve(arena: Allocator, host: []const u8, port: u16) error{OutOfMemory}!Resolution {
    if (std.mem.indexOfScalar(u8, host, 0) != null) return .{ .failure = "file name contained an unexpected NUL byte" };
    const hints: std.c.addrinfo = .{
        .flags = .{},
        .family = std.c.AF.UNSPEC,
        .socktype = std.c.SOCK.STREAM,
        .protocol = 0,
        .addrlen = 0,
        .canonname = null,
        .addr = null,
        .next = null,
    };
    var found: ?*std.c.addrinfo = null;
    const status = std.c.getaddrinfo(try arena.dupeSentinel(u8, host, 0), try std.fmt.allocPrintSentinel(arena, "{d}", .{port}, 0), &hints, &found);
    if (@backingInt(status) != 0) return .{ .failure = try std.fmt.allocPrint(arena, "failed to lookup address information: {s}", .{std.mem.span(gai_strerror(@backingInt(status)))}) };
    defer if (found) |list| std.c.freeaddrinfo(list);
    var addresses: std.ArrayList(net.Address) = .empty;
    var entry = found;
    while (entry) |address| : (entry = address.next) {
        const bytes: [*]const u8 = @ptrCast(address.addr orelse continue);
        if (address.addrlen > @as(net.Address, .{}).storage.len) continue;
        try addresses.append(arena, .raw(bytes[0..address.addrlen]));
    }
    return .{ .addresses = addresses.items };
}

fn open(address: *const net.Address, kind: u32, failure: *Failure) Error!i32 {
    const result = net.open(address.family(), kind | linux.SOCK.NONBLOCK, 0);
    if (linux.errno(result) != .SUCCESS) return failure.system(linux.errno(result));
    return @intCast(result);
}

/// Listens on the first of `addresses` that accepts it.
pub fn listen(addresses: []const net.Address, failure: *Failure) Error!Socket {
    for (addresses) |*address| return listenOn(address, failure) catch |err| switch (err) {
        error.IoFailure => continue,
        else => return err,
    };
    return error.IoFailure;
}

fn listenOn(address: *const net.Address, failure: *Failure) Error!Socket {
    const fd = try open(address, linux.SOCK.STREAM, failure);
    errdefer _ = linux.close(fd);
    // A port whose last connections still wait to expire can be listened on again. Two listeners
    // on one port are still refused.
    const reuse: i32 = 1;
    const allowed = linux.errno(net.setOption(fd, linux.SOL.SOCKET, linux.SO.REUSEADDR, std.mem.asBytes(&reuse)));
    if (allowed != .SUCCESS) return failure.system(allowed);
    const bound_status = linux.errno(net.bindOrConnect(fd, address, false));
    if (bound_status != .SUCCESS) return failure.system(bound_status);
    const listening = linux.errno(net.listen(fd, 128));
    if (listening != .SUCCESS) return failure.system(listening);
    var socket = try named(fd, .{}, failure);
    socket.listener = try SharedListener.heap.create(SharedListener);
    socket.listener.?.* = .{ .fd = fd };
    socket.fd = null;
    return socket;
}

fn named(fd: i32, peer: net.Address, failure: *Failure) Error!Socket {
    var socket: Socket = .{ .fd = fd, .peer = peer };
    const status = linux.errno(net.name(fd, false, &socket.local));
    return if (status == .SUCCESS) socket else failure.system(status);
}

/// Binds a datagram socket to the first of `addresses` that accepts it.
pub fn bindDatagram(addresses: []const net.Address, interface: ?[]const u8, broadcast: bool, failure: *Failure) Error!Socket {
    for (addresses) |*address| return bindDatagramOn(address, interface, broadcast, failure) catch |err| switch (err) {
        error.IoFailure => continue,
        else => return err,
    };
    return error.IoFailure;
}

fn bindDatagramOn(address: *const net.Address, interface: ?[]const u8, broadcast: bool, failure: *Failure) Error!Socket {
    const fd = try open(address, linux.SOCK.DGRAM, failure);
    errdefer _ = linux.close(fd);
    const enabled: i32 = 1;
    const steps = [_]usize{
        if (interface) |name| net.setOption(fd, linux.SOL.SOCKET, linux.SO.BINDTODEVICE, name) else 0,
        if (broadcast) net.setOption(fd, linux.SOL.SOCKET, linux.SO.BROADCAST, std.mem.asBytes(&enabled)) else 0,
        net.bindOrConnect(fd, address, false),
    };
    for (steps) |step| if (linux.errno(step) != .SUCCESS) return failure.system(linux.errno(step));
    return named(fd, .{}, failure);
}

/// Whether an operation on it can start; `error.Foreign` when another evaluator opened it.
fn descriptor(self: *const Socket) Error!i32 {
    return self.fd orelse if (self.foreign) error.Foreign else error.Closed;
}

/// The same socket for another evaluator, which can accept on a listener and use nothing else.
pub fn share(self: *const Socket) Socket {
    if (self.listener) |listener| _ = listener.refs.fetchAdd(1, .monotonic);
    return .{ .fd = null, .local = self.local, .peer = self.peer, .listener = self.listener, .foreign = true };
}

pub fn isOpen(self: *const Socket) bool {
    return if (self.listener) |listener| listener.isOpen() else self.fd != null;
}

/// What each call is given goes out without waiting for the peer to acknowledge what came before.
/// A second small write, such as the first bytes after a TLS handshake, would otherwise wait for
/// an acknowledgement that the peer delays by about 40 ms.
fn sendAtOnce(fd: i32) void {
    const enabled: i32 = 1;
    // The connection works without the option, only later.
    _ = net.setOption(fd, linux.IPPROTO.TCP, linux.TCP.NODELAY, std.mem.asBytes(&enabled));
}

pub fn sendTo(self: *Socket, data: []const u8, address: *const net.Address, deadline: Deadline) Error!usize {
    const fd = try self.descriptor();
    while (true) {
        const n = net.send(fd, data, address, linux.MSG.DONTWAIT);
        switch (linux.errno(n)) {
            .SUCCESS => return n,
            .AGAIN => try deadline.wait(fd, std.posix.POLL.OUT),
            else => |code| return deadline.failure.system(code),
        }
    }
}

/// One datagram, and the address it came from in `sender`.
pub fn receiveFrom(self: *Socket, buffer: []u8, sender: *net.Address, deadline: Deadline) Error!usize {
    const fd = try self.descriptor();
    while (true) {
        try deadline.wait(fd, std.posix.POLL.IN);
        sender.len = sender.storage.len;
        const n = linux.recvfrom(fd, buffer.ptr, buffer.len, linux.MSG.DONTWAIT, @ptrCast(&sender.storage), &sender.len);
        switch (linux.errno(n)) {
            .SUCCESS => return n,
            .AGAIN, .INTR => continue,
            else => |code| return deadline.failure.system(code),
        }
    }
}

pub fn connect(address: *const net.Address, deadline: Deadline) Error!Socket {
    const fd = try open(address, linux.SOCK.STREAM, deadline.failure);
    errdefer _ = linux.close(fd);
    sendAtOnce(fd);
    switch (linux.errno(net.bindOrConnect(fd, address, true))) {
        .SUCCESS, .INPROGRESS, .INTR => {},
        else => |code| return deadline.failure.system(code),
    }
    try deadline.wait(fd, std.posix.POLL.OUT);
    var pending: i32 = 0;
    var len: linux.socklen_t = @sizeOf(i32);
    const status = linux.errno(linux.getsockopt(fd, linux.SOL.SOCKET, linux.SO.ERROR, @ptrCast(&pending), &len));
    if (status != .SUCCESS) return deadline.failure.system(status);
    if (pending != 0) return deadline.failure.system(@fromBackingInt(@intCast(@as(u16, @intCast(pending)))));
    return named(fd, address.*, deadline.failure);
}

pub fn accept(self: *Socket, deadline: Deadline) Error!Socket {
    var address: net.Address = .{};
    const fd = try self.listener.?.accept(&address, deadline);
    errdefer _ = linux.close(fd);
    sendAtOnce(fd);
    return named(fd, address, deadline.failure);
}

/// Closes it, a listener for every evaluator that accepts on it; false when it was closed or is
/// not this evaluator's to close.
pub fn close(self: *Socket, heap: Allocator) bool {
    if (self.listener) |listener| return listener.close();
    const fd = self.fd orelse return false;
    if (self.secure) |session| {
        // A close cannot wait, and the socket closes either way.
        var ignored: Failure = .{};
        // ziglint-ignore: Z026 -- a session that cannot say goodbye closes all the same
        session.closeWrite(heap) catch {};
        _ = session.flush(fd, &ignored) catch false;
        session.destroy(heap);
        self.secure = null;
    }
    _ = linux.close(fd);
    self.fd = null;
    return true;
}

/// Gives up an evaluator's hold on it; the listener that evaluator opened closes.
pub fn deinit(self: *Socket, heap: Allocator) void {
    if (!self.foreign) _ = self.close(heap);
    if (self.listener) |listener| listener.release();
    self.* = undefined;
}

/// Reads what has arrived, or null while nothing has.
fn readNow(fd: i32, buffer: []u8, failure: *Failure) Error!?usize {
    while (true) {
        const n = linux.recvfrom(fd, buffer.ptr, buffer.len, linux.MSG.DONTWAIT, null, null);
        switch (linux.errno(n)) {
            .SUCCESS => return n,
            .AGAIN => return null,
            .INTR => continue,
            else => |code| return failure.system(code),
        }
    }
}

/// Reads records for a session, or null while none have arrived.
fn receiveRecords(fd: i32, session: *Session, failure: *Failure) Error!?void {
    const buffer = session.receiveBuffer();
    if (buffer.len == 0) return error.Tls;
    const n = try readNow(fd, buffer, failure) orelse return null;
    // A peer that left without a notice may still read what is sent.
    if (n == 0) return error.PeerLeft;
    session.received(n);
}

fn drain(fd: i32, session: *Session, deadline: Deadline) Error!void {
    while (!try session.flush(fd, deadline.failure)) try deadline.wait(fd, std.posix.POLL.OUT);
}

/// Runs the handshake of a new session and then keeps it. One that fails closes the connection,
/// so that nothing goes out in the clear afterwards.
fn establish(self: *Socket, heap: Allocator, session: *Session, deadline: Deadline) Error!void {
    const fd = self.fd.?;
    shake(heap, fd, session, deadline) catch |err| {
        if (err == error.Tls) {
            _ = session.flush(fd, deadline.failure) catch false;
            // Closing with unread input would reset the connection and lose the alert.
            _ = linux.shutdown(fd, linux.SHUT.WR);
            var rest: [4096]u8 = undefined;
            while (readNow(fd, &rest, deadline.failure) catch null) |n| if (n == 0) break;
        }
        const left = err == error.IoFailure and switch (deadline.failure.errno orelse .SUCCESS) {
            .CONNRESET, .PIPE => true,
            else => false,
        };
        _ = linux.close(fd);
        self.fd = null;
        return if (left) error.PeerLeft else err;
    };
    const selected = switch (session.engine) {
        inline else => |*engine| engine.selectedAlpn(),
    };
    if (selected) |name| {
        @memcpy(session.alpn_storage[0..name.len], name);
        session.alpn = session.alpn_storage[0..name.len];
    }
    self.secure = session;
}

fn shake(heap: Allocator, fd: i32, session: *Session, deadline: Deadline) Error!void {
    while (true) {
        const step = session.step(heap) catch |err| return deadline.failure.protocol(err);
        try drain(fd, session, deadline);
        switch (step) {
            .again => {},
            .complete => return,
            .need_input => while (try receiveRecords(fd, session, deadline.failure) == null) try deadline.wait(fd, std.posix.POLL.IN),
            .ended, .data => return error.Tls,
        }
    }
}

pub fn acceptTls(self: *Socket, heap: Allocator, scratch: Allocator, chain: []const u8, key: []const u8, alpn: []const []const u8, deadline: Deadline) Error!void {
    _ = try self.descriptor();
    if (self.secure != null) return error.SecureAlready;
    const certs = tls.CertificateChain.fromPem(chain, try scratch.alloc(u8, chain.len), try scratch.alloc([]const u8, 64)) catch |err| return deadline.failure.credentials(err);
    const leaf = certs.slice[0];
    var private: tls.signature.PrivateKey = undefined;
    var rsa: tls.signature.RsaServerKey = undefined;
    var using_rsa = false;
    const signer = if (tls.signature.PrivateKey.fromPemAuto(key)) |loaded| blk: {
        private = loaded;
        private.pairsWith(leaf) catch |err| {
            private.deinit();
            return deadline.failure.credentials(err);
        };
        break :blk private.signer();
    } else |err| switch (err) {
        error.RsaUnsupported => blk: {
            rsa.init(key, leaf) catch |cause| return deadline.failure.credentials(cause);
            using_rsa = true;
            break :blk rsa.signer();
        },
        else => return deadline.failure.credentials(err),
    };
    defer if (using_rsa) rsa.deinit() else private.deinit();
    const options: Server.Options = .{ .handshake = .{
        .credentials = .{ .single = tls.ServerHandshake.Credentials.init(certs, signer) catch |err| return deadline.failure.credentials(err) },
        .alpn_protocols = alpn,
    } };
    const work = try scratch.create(Server.HandshakeScratch);
    defer std.crypto.secureZero(u8, std.mem.asBytes(work));
    work.* = .init;
    var ephemeral: tls.x25519.KeyPair = .generate();
    defer ephemeral.secureZero();
    var pairs = tls.ServerHandshake.KeyPairs.init(ephemeral) catch return error.Tls;
    defer pairs.secureZero();
    var random: tls.Random = .empty;
    defer random.secureZero();
    deadline.io.random(&random.data);
    const session = try heap.create(Session);
    session.* = .{ .engine = .{ .server = undefined } };
    session.engine.server.init(&options, work, .{ .keypairs = pairs, .random = random }, .{ .record = &session.record, .out = &session.out }) catch |err| {
        heap.destroy(session);
        return deadline.failure.credentials(err);
    };
    errdefer session.destroy(heap);
    try self.establish(heap, session, deadline);
}

/// How a client checks the server's certificate.
pub const ClientTrust = struct {
    roots: union(enum) { pem: []const u8, bundle: *const tls.Certificate.Bundle },
    explicit_anchors: bool,
    admission: ?tls.certificate.Admission,
};

pub fn connectTls(self: *Socket, heap: Allocator, scratch: Allocator, name: []const u8, trust: ClientTrust, alpn: []const []const u8, deadline: Deadline) Error!void {
    _ = try self.descriptor();
    if (self.secure != null) return error.SecureAlready;
    const now = Io.Clock.real.now(deadline.io).toSeconds();
    var parsed: tls.Certificate.Bundle = .empty;
    const roots: *const tls.Certificate.Bundle = switch (trust.roots) {
        .bundle => |bundle| bundle,
        .pem => |pem| blk: {
            parsed = tls_nonblocking.anchors.build(scratch, pem, now) catch |err| return deadline.failure.protocol(err);
            break :blk &parsed;
        },
    };
    var pairs = tls.ClientHandshake.KeyPairs.init(.generate()) catch return error.Tls;
    defer pairs.secureZero();
    var random: tls.Random = .empty;
    defer random.secureZero();
    deadline.io.random(&random.data);
    const session = try heap.create(Session);
    session.* = .{ .engine = .{ .client = undefined } };
    const client = &session.engine.client;
    client.init(&.{ .ca = roots, .host_name = name, .now_sec = now, .alpn = alpn }, .{
        .keypairs = pairs,
        .host_name = name,
        .now_sec = now,
        .random = random,
        .alpn_protocols = alpn,
        .reassembly = &session.reassembly,
    }, .{ .record = &session.record, .out = &session.out }) catch |err| {
        heap.destroy(session);
        return deadline.failure.protocol(err);
    };
    errdefer session.destroy(heap);
    client.hs.policy.explicit_anchors = trust.explicit_anchors;
    client.hs.policy.admission = trust.admission;
    session.legacy = .init(.{
        .host_name = name,
        .client_random = random.data,
        .root_ca = roots,
        .now_sec = now,
        .alpn_protocols = alpn,
        .explicit_anchors = trust.explicit_anchors,
        .admission = trust.admission,
    });
    session.offers_legacy = true;
    client.legacy = &session.legacy;
    client.hs.core.offer_tls12 = true;
    try self.establish(heap, session, deadline);
}

/// The application protocol its TLS handshake agreed on.
pub fn alpnName(self: *const Socket) Error!?[]const u8 {
    _ = try self.descriptor();
    return if (self.secure) |session| session.alpn else null;
}

pub fn recv(self: *Socket, heap: Allocator, dst: []u8, deadline: Deadline) Error!usize {
    const fd = try self.descriptor();
    const session = self.secure orelse {
        while (true) {
            if (try readNow(fd, dst, deadline.failure)) |n| return n;
            try deadline.wait(fd, std.posix.POLL.IN);
        }
    };
    while (true) switch (session.step(heap) catch |err| return deadline.failure.protocol(err)) {
        .again => {},
        .complete => return error.Tls,
        .ended => return 0,
        .data => |data| {
            const n = @min(data.len, dst.len);
            @memcpy(dst[0..n], data[0..n]);
            session.consume(n);
            return n;
        },
        .need_input => {
            const flushed = try session.flush(fd, deadline.failure);
            if (try receiveRecords(fd, session, deadline.failure) == null)
                try deadline.wait(fd, std.posix.POLL.IN | @as(i16, if (flushed) 0 else std.posix.POLL.OUT));
        },
    };
}

pub fn shutdown(self: *Socket, heap: Allocator, how: host_net.Shutdown, deadline: Deadline) Error!void {
    const fd = try self.descriptor();
    if (how != .Read) if (self.secure) |session| {
        try session.closeWrite(heap);
        try drain(fd, session, deadline);
    };
    const status = linux.errno(linux.shutdown(fd, switch (how) {
        .Read => linux.SHUT.RD,
        .Write => linux.SHUT.WR,
        .Both => linux.SHUT.RDWR,
    }));
    if (status != .SUCCESS) return deadline.failure.system(status);
}

/// Sends the start of `data` and returns how much of it was taken.
pub fn sendSome(self: *Socket, heap: Allocator, data: []const u8, deadline: Deadline) Error!usize {
    const fd = try self.descriptor();
    if (self.secure) |session| {
        if (session.write_closed) return error.WriteClosed;
        try drain(fd, session, deadline);
        const taken = try session.queue(heap, data);
        // The next call on the session goes on with what the kernel does not take yet.
        _ = try session.flush(fd, deadline.failure);
        return taken;
    }
    while (true) {
        const n = net.send(fd, data, null, linux.MSG.DONTWAIT);
        switch (linux.errno(n)) {
            .SUCCESS => return n,
            .INTR => continue,
            .AGAIN => try deadline.wait(fd, std.posix.POLL.OUT),
            else => |code| return deadline.failure.system(code),
        }
    }
}

pub fn send(self: *Socket, heap: Allocator, data: []const u8, deadline: Deadline) Error!void {
    _ = try self.descriptor();
    if (self.secure) |session| if (session.write_closed) return error.WriteClosed;
    while (deadline.failure.sent != data.len) deadline.failure.sent += try self.sendSome(heap, data[deadline.failure.sent..], deadline);
    if (self.secure) |session| try drain(self.fd.?, session, deadline);
}

pub const Watch = struct { socket: *Socket, write: bool };

/// Waits until one of the connections or listeners can be used and says which can, connections
/// first.
pub fn waitReady(heap: Allocator, arena: Allocator, connections: []const Watch, listeners: []const *Socket, deadline: Deadline) Error![]bool {
    const ready = try arena.alloc(bool, connections.len + listeners.len);
    @memset(ready, false);
    for (connections) |watch| _ = try watch.socket.descriptor();
    const fds = try arena.alloc(std.posix.pollfd, ready.len);
    for (fds) |*entry| entry.* = .{ .fd = -1, .events = std.posix.POLL.IN, .revents = 0 };
    defer for (fds[connections.len..]) |entry| {
        if (entry.fd != -1) _ = linux.close(entry.fd);
    };
    for (listeners, fds[connections.len..]) |socket, *entry| entry.fd = try socket.listener.?.copy(deadline.failure);
    while (true) {
        var any = false;
        for (connections, fds[0..connections.len], ready[0..connections.len]) |watch, *entry, *usable| {
            const fd = watch.socket.fd.?;
            entry.* = .{ .fd = fd, .events = if (watch.write) std.posix.POLL.OUT else std.posix.POLL.IN, .revents = 0 };
            const session = watch.socket.secure orelse continue;
            // The peer may need what `send_some` left queued before it sends anything.
            const flushed = session.flush(fd, deadline.failure) catch blk: {
                usable.* = true;
                break :blk true;
            };
            if (!flushed) entry.events |= std.posix.POLL.OUT;
            if (!watch.write) while (true) switch (session.step(heap) catch .ended) {
                .again => {},
                .need_input => break,
                .complete, .ended, .data => {
                    usable.* = true;
                    break;
                },
            };
            any = any or usable.*;
        }
        if (any) _ = poll(fds, 0) else deadline.waitAny(fds) catch |err| {
            for (listeners) |socket| if (!socket.isOpen()) return error.Closed;
            return err;
        };
        for (listeners) |socket| if (!socket.isOpen()) return error.Closed;
        for (fds, ready, 0..) |entry, *usable, index| {
            var events = entry.revents;
            // Room to flush is no news of a connection that is watched for reading, and before
            // its queue is out one watched for writing takes no more.
            if (index < connections.len) if (connections[index].socket.secure) |session| {
                if (session.sent != session.outbox.items.len) events &= ~@as(i16, std.posix.POLL.OUT);
            };
            if (events != 0) usable.* = true;
            any = any or usable.*;
        }
        if (any) return ready;
    }
}
