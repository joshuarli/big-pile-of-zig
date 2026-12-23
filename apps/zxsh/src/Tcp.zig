const std = @import("std");
const linux = std.os.linux;
const host_net = @import("host_net.zig");
const net = host_net.LinuxSocket;
const tls = @import("tls");
const Server = @import("tls_nonblocking").Server;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Socket = @This();

refs: usize = 1,
fd: ?i32,
local: net.Address = .{},
peer: net.Address = .{},
secure: ?*Session = null,

const Session = struct {
    server: Server,
    record: [tls.RecordBuffer.min_storage]u8,
    out: [17 * 1024]u8,
    write_closed: bool = false,

    fn closeWrite(self: *Session) void {
        if (self.write_closed) return;
        self.write_closed = true;
        self.server.closeWrite() catch |err| switch (err) {
            // A session whose peer already left has no notice to send.
            else => return,
        };
    }
};

pub const Error = error{ OutOfMemory, Timeout, IoFailure, Closed, PeerLeft, WriteClosed, Credentials, Tls, Interrupted, Unsupported };

pub const Failure = struct {
    errno: ?std.posix.E = null,
    credential: ?anyerror = null,
    /// The bytes a `send` that failed had handed to the kernel.
    sent: usize = 0,

    fn system(self: *Failure, code: std.posix.E) Error {
        self.errno = code;
        return error.IoFailure;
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

    cancelled: *const fn () bool,

    fn wait(self: Deadline, fd: i32, events: i16) Error!void {
        var p: std.posix.pollfd = .{ .fd = fd, .events = events, .revents = 0 };
        while (true) {
            if (self.cancelled()) return error.Interrupted;
            const interval = 50;
            const ms: i32 = if (self.end) |end| blk: {
                const ns = Io.Clock.Timestamp.now(self.io, .awake).durationTo(end).raw.toNanoseconds();
                break :blk @intCast(@min(interval, @divFloor(@max(0, ns) + 999999, 1000000)));
            } else interval;
            const n = std.c.poll(@ptrCast(&p), 1, ms);
            if (n > 0) return;
            if (n < 0 and std.c.errno(n) != .INTR) return self.failure.system(std.c.errno(n));
            if (self.end) |end| if (end.compare(.lte, .now(self.io, .awake))) return error.Timeout;
        }
    }
};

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
    if (@intFromEnum(status) != 0) return .{ .failure = try std.fmt.allocPrint(arena, "failed to lookup address information: {s}", .{std.mem.span(gai_strerror(@intFromEnum(status)))}) };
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
    return named(fd, .{}, failure);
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

pub fn sendTo(self: *Socket, data: []const u8, address: *const net.Address, deadline: Deadline) Error!usize {
    const fd = self.fd orelse return error.Closed;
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
    const fd = self.fd orelse return error.Closed;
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
    switch (linux.errno(net.bindOrConnect(fd, address, true))) {
        .SUCCESS, .INPROGRESS, .INTR => {},
        else => |code| return deadline.failure.system(code),
    }
    try deadline.wait(fd, std.posix.POLL.OUT);
    var pending: i32 = 0;
    var len: linux.socklen_t = @sizeOf(i32);
    const status = linux.errno(linux.getsockopt(fd, linux.SOL.SOCKET, linux.SO.ERROR, @ptrCast(&pending), &len));
    if (status != .SUCCESS) return deadline.failure.system(status);
    if (pending != 0) return deadline.failure.system(@enumFromInt(@as(u16, @intCast(pending))));
    return named(fd, address.*, deadline.failure);
}

pub fn accept(self: *Socket, deadline: Deadline) Error!Socket {
    const fd = self.fd orelse return error.Closed;
    var addr: net.Address = .{};
    while (true) {
        try deadline.wait(fd, std.posix.POLL.IN);
        const result = net.accept(fd, true, &addr);
        switch (linux.errno(result)) {
            .SUCCESS => {
                errdefer _ = linux.close(@intCast(result));
                return named(@intCast(result), addr, deadline.failure);
            },
            .AGAIN, .INTR => continue,
            else => |code| return deadline.failure.system(code),
        }
    }
}

pub fn close(self: *Socket, heap: Allocator) void {
    const fd = self.fd orelse return;
    if (self.secure) |session| {
        defer heap.destroy(session);
        defer std.crypto.secureZero(u8, std.mem.asBytes(session));
        defer session.server.deinit();
        if (session.server.closeWrite()) |_| {
            const bytes = session.server.sendBuffer();
            if (bytes.len != 0) _ = net.send(fd, bytes, null, linux.MSG.DONTWAIT);
        } else |_| {
            _ = linux.shutdown(fd, linux.SHUT.WR);
        }
        self.secure = null;
    }
    _ = linux.close(fd);
    self.fd = null;
}

fn read(fd: i32, dst: []u8, deadline: Deadline) Error!usize {
    while (true) {
        try deadline.wait(fd, std.posix.POLL.IN);
        const n = linux.recvfrom(fd, dst.ptr, dst.len, linux.MSG.DONTWAIT, null, null);
        switch (linux.errno(n)) {
            .SUCCESS => return n,
            .AGAIN, .INTR => continue,
            else => |code| return deadline.failure.system(code),
        }
    }
}

fn write(fd: i32, data: []const u8, deadline: Deadline) Error!usize {
    while (true) {
        try deadline.wait(fd, std.posix.POLL.OUT);
        const n = net.send(fd, data, null, linux.MSG.DONTWAIT);
        switch (linux.errno(n)) {
            .SUCCESS => return if (n == 0) error.Closed else n,
            .AGAIN, .INTR => continue,
            else => |code| return deadline.failure.system(code),
        }
    }
}

fn drain(fd: i32, server: *Server, deadline: Deadline) Error!void {
    while (server.sendBuffer().len != 0) server.sent(try write(fd, server.sendBuffer(), deadline));
}

fn advance(fd: i32, server: *Server, deadline: Deadline) Error!Server.Event {
    while (true) {
        try drain(fd, server, deadline);
        const event = server.next() catch return error.Tls;
        switch (event) {
            .need_input => {
                const buffer = server.receiveBuffer();
                if (buffer.len == 0) return error.Tls;
                const n = try read(fd, buffer, deadline);
                // A peer that left without a notice may still read what is sent.
                if (n == 0) return error.PeerLeft;
                server.received(n);
            },
            .progress, .need_output, .key_update => continue,
            .issue_ticket, .need_overflow_buffer, .early_data => return error.Tls,
            else => return event,
        }
    }
}

pub fn upgrade(self: *Socket, heap: Allocator, scratch: Allocator, chain: []const u8, key: []const u8, deadline: Deadline) Error!void {
    const fd = self.fd orelse return error.Closed;
    if (self.secure != null) return error.Tls;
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
    const options: Server.Options = .{ .handshake = .{ .credentials = .{ .single = tls.ServerHandshake.Credentials.init(certs, signer) catch |err| return deadline.failure.credentials(err) } } };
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
    errdefer heap.destroy(session);
    errdefer std.crypto.secureZero(u8, std.mem.asBytes(session));
    session.server.init(&options, work, .{ .keypairs = pairs, .random = random }, .{ .record = &session.record, .out = &session.out }) catch |err| return deadline.failure.credentials(err);
    errdefer session.server.deinit();
    errdefer self.close(heap);
    session.write_closed = false;
    const event = advance(fd, &session.server, deadline) catch |err| return switch (err) {
        error.IoFailure => switch (deadline.failure.errno orelse .SUCCESS) {
            .CONNRESET, .PIPE => error.PeerLeft,
            else => err,
        },
        else => err,
    };
    if (event != .handshake_complete) return error.Tls;
    try drain(fd, &session.server, deadline);
    self.secure = session;
}

pub fn recv(self: *Socket, dst: []u8, deadline: Deadline) Error!usize {
    const fd = self.fd orelse return error.Closed;
    const server = if (self.secure) |session| &session.server else return read(fd, dst, deadline);
    switch (try advance(fd, server, deadline)) {
        .application_data => |data| {
            const n = @min(data.len, dst.len);
            @memcpy(dst[0..n], data[0..n]);
            server.consumeApplication(n);
            return n;
        },
        .close_notify, .closed => return 0,
        else => return error.Tls,
    }
}

pub fn shutdown(self: *Socket, how: host_net.Shutdown, deadline: Deadline) Error!void {
    const fd = self.fd orelse return error.Closed;
    if (how != .Read) if (self.secure) |session| {
        try drain(fd, &session.server, deadline);
        session.closeWrite();
        try drain(fd, &session.server, deadline);
    };
    const status = linux.errno(linux.shutdown(fd, switch (how) {
        .Read => linux.SHUT.RD,
        .Write => linux.SHUT.WR,
        .Both => linux.SHUT.RDWR,
    }));
    if (status != .SUCCESS) return deadline.failure.system(status);
}

pub fn send(self: *Socket, data: []const u8, deadline: Deadline) Error!void {
    const fd = self.fd orelse return error.Closed;
    var left = data;
    if (self.secure) |session| {
        if (session.write_closed) return error.WriteClosed;
        const server = &session.server;
        try drain(fd, server, deadline);
        while (left.len != 0) {
            const n = server.write(left) catch return error.Tls;
            if (n == 0) return error.Tls;
            try drain(fd, server, deadline);
            left = left[n..];
            deadline.failure.sent = data.len - left.len;
        }
    } else while (left.len != 0) {
        left = left[try write(fd, left, deadline)..];
        deadline.failure.sent = data.len - left.len;
    }
}
