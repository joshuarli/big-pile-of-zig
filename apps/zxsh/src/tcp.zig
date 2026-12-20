const std = @import("std");
const linux = std.os.linux;
const net = @import("host_net.zig").LinuxSocket;
const tls = @import("tls");
const Server = @import("tls_nonblocking").Server;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Socket = @This();

refs: usize = 1,
fd: ?i32,
port: u16 = 0,
secure: ?*Session = null,

const Session = struct {
    server: Server,
    record: [tls.RecordBuffer.min_storage]u8,
    out: [17 * 1024]u8,
};

pub const Error = error{ OutOfMemory, Timeout, IoFailure, Closed, Credentials, Tls, Interrupted, Unsupported };

pub const Deadline = struct {
    io: Io,
    end: ?Io.Clock.Timestamp,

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
            if (n < 0 and std.c.errno(n) != .INTR) return error.IoFailure;
            if (self.end) |end| if (end.compare(.lte, .now(self.io, .awake))) return error.Timeout;
        }
    }
};

pub fn listen(host: []const u8, port: u16) Error!Socket {
    const v6 = std.mem.indexOfScalar(u8, host, ':') != null;
    const addr = if (v6) net.Address.ipv6(host, port, 0) catch return error.Unsupported else net.Address.ipv4(host, port) catch return error.Unsupported;
    const result = net.open(if (v6) linux.AF.INET6 else linux.AF.INET, linux.SOCK.STREAM | linux.SOCK.NONBLOCK, 0);
    if (linux.errno(result) != .SUCCESS) return error.IoFailure;
    const fd: i32 = @intCast(result);
    errdefer _ = linux.close(fd);
    if (linux.errno(net.bindOrConnect(fd, &addr, false)) != .SUCCESS or linux.errno(net.listen(fd, 128)) != .SUCCESS) return error.IoFailure;
    var bound: net.Address = .{};
    if (linux.errno(net.name(fd, false, &bound)) != .SUCCESS or bound.len < 4) return error.IoFailure;
    return .{ .fd = fd, .port = std.mem.readInt(u16, bound.storage[2..4], .big) };
}

pub fn accept(self: *Socket, deadline: Deadline) Error!Socket {
    const fd = self.fd orelse return error.Closed;
    var addr: net.Address = .{};
    while (true) {
        try deadline.wait(fd, std.posix.POLL.IN);
        const result = net.accept(fd, true, &addr);
        switch (linux.errno(result)) {
            .SUCCESS => return .{ .fd = @intCast(result) },
            .AGAIN => continue,
            else => return error.IoFailure,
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
            else => return error.IoFailure,
        }
    }
}

fn write(fd: i32, data: []const u8, deadline: Deadline) Error!usize {
    while (true) {
        try deadline.wait(fd, std.posix.POLL.OUT);
        const n = net.send(fd, data, null, linux.MSG.DONTWAIT);
        switch (linux.errno(n)) {
            .SUCCESS => return if (n == 0) error.Closed else n,
            .AGAIN => continue,
            else => return error.IoFailure,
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
                if (n == 0) server.endInput() else server.received(n);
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
    const certs = tls.CertificateChain.fromPem(chain, try scratch.alloc(u8, chain.len), try scratch.alloc([]const u8, 64)) catch return error.Credentials;
    const leaf = certs.slice[0];
    var private: tls.signature.PrivateKey = undefined;
    var rsa: tls.signature.RsaServerKey = undefined;
    var using_rsa = false;
    const signer = if (tls.signature.PrivateKey.fromPemAuto(key)) |loaded| blk: {
        private = loaded;
        private.pairsWith(leaf) catch {
            private.deinit();
            return error.Credentials;
        };
        break :blk private.signer();
    } else |err| switch (err) {
        error.RsaUnsupported => blk: {
            rsa.init(key, leaf) catch return error.Credentials;
            using_rsa = true;
            break :blk rsa.signer();
        },
        else => return error.Credentials,
    };
    defer if (using_rsa) rsa.deinit() else private.deinit();
    const options: Server.Options = .{ .handshake = .{ .credentials = .{ .single = tls.ServerHandshake.Credentials.init(certs, signer) catch return error.Credentials } } };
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
    session.server.init(&options, work, .{ .keypairs = pairs, .random = random }, .{ .record = &session.record, .out = &session.out }) catch return error.Credentials;
    errdefer session.server.deinit();
    errdefer self.close(heap);
    if (try advance(fd, &session.server, deadline) != .handshake_complete) return error.Tls;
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

pub fn send(self: *Socket, data: []const u8, deadline: Deadline) Error!void {
    const fd = self.fd orelse return error.Closed;
    var left = data;
    if (self.secure) |session| {
        const server = &session.server;
        try drain(fd, server, deadline);
        while (left.len != 0) {
            const n = server.write(left) catch return error.Tls;
            if (n == 0) return error.Tls;
            try drain(fd, server, deadline);
            left = left[n..];
        }
    } else while (left.len != 0) {
        left = left[try write(fd, left, deadline)..];
    }
}
