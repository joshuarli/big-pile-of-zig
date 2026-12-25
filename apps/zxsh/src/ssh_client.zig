//! The blocking I/O driver for one SSH client connection: it resolves and
//! connects a TCP stream, then pumps the libs/ssh transport through key
//! exchange, host trust and publickey authentication under XSH's deadlines.
const std = @import("std");
const builtin = @import("builtin");
const process = @import("process");
const ssh = @import("ssh");
const host_ssh = @import("host_ssh.zig");
const host_stat = @import("host_stat.zig");

const Failure = host_ssh.Failure;
const Config = host_ssh.Config;

/// The least time connecting and authenticating may take in all.
const phase_deadline_ms: u64 = 30_000;
const client_software = "SSH-2.0-oxish-client_0.1.0";

/// An authenticated connection.
pub const Connection = struct {
    gpa: std.mem.Allocator,
    fd: std.c.fd_t,
    csprng: std.Random.DefaultCsprng,
    client: ssh.SshzClient,
    key: ?ssh.openssh_key.PrivateKey = null,
    host: []u8,
    user: []u8,
    port: u16,
    timeout_ms: u64,
    fingerprint: []u8,
    usable: bool = true,

    pub fn kex(self: *const Connection) []const u8 {
        return self.client.session.selected_kex_algorithm.name();
    }

    pub fn hostKeyAlgorithm(self: *const Connection) []const u8 {
        return if (self.client.session.selected_hostkey_algorithm) |algorithm| algorithm.name() else "";
    }

    pub fn cipherClientToServer(self: *const Connection) []const u8 {
        return self.client.session.selected_encryption_c2s.name();
    }

    pub fn cipherServerToClient(self: *const Connection) []const u8 {
        return self.client.session.selected_encryption_s2c.name();
    }

    /// Release the socket and every secret the connection holds.
    pub fn destroy(self: *Connection) void {
        if (self.fd >= 0) _ = std.c.close(self.fd);
        self.client.deinit();
        if (self.key) |*key| key.deinit();
        self.gpa.free(self.host);
        self.gpa.free(self.user);
        self.gpa.free(self.fingerprint);
        self.gpa.destroy(self);
    }
};

pub const Outcome = union(enum) { connection: *Connection, failure: Failure };

const Clock = struct {
    deadline: u64,
    idle_ms: u64,

    fn now() u64 {
        var spec: std.c.timespec = undefined;
        _ = std.c.clock_gettime(.MONOTONIC, &spec);
        return @as(u64, @intCast(spec.sec)) * std.time.ms_per_s + @as(u64, @intCast(spec.nsec)) / std.time.ns_per_ms;
    }

    fn wait(self: Clock) ?c_int {
        const current = now();
        if (current >= self.deadline) return null;
        return @intCast(@min(@min(self.idle_ms, self.deadline - current), std.math.maxInt(c_int)));
    }
};

const Stop = error{Stopped};

const Driver = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    config: Config,
    clock: Clock,
    failure: Failure = undefined,

    fn stop(self: *Driver, variant: host_ssh.Variant, comptime format: []const u8, args: anytype) (Stop || error{OutOfMemory}) {
        self.failure = .{ .variant = variant, .message = try std.fmt.allocPrint(self.arena, format, args) };
        return error.Stopped;
    }

    fn timeout(self: *Driver) (Stop || error{OutOfMemory}) {
        return self.stop(.Timeout, "SSH operation timed out before submission", .{});
    }

    fn transport(self: *Driver, detail: []const u8) (Stop || error{OutOfMemory}) {
        return self.stop(.Transport, "SSH transport failed before submission: {s}", .{detail});
    }
};

/// Connect, verify the host key against the configured trust and
/// authenticate. Failure messages are allocated in `arena`.
pub fn connect(gpa: std.mem.Allocator, arena: std.mem.Allocator, io: std.Io, config: Config) error{OutOfMemory}!Outcome {
    var driver: Driver = .{
        .arena = arena,
        .io = io,
        .config = config,
        .clock = .{ .deadline = Clock.now() + @max(config.timeout_ms, phase_deadline_ms), .idle_ms = config.timeout_ms },
    };
    const fd = openStream(&driver) catch |err| switch (err) {
        error.Stopped => return .{ .failure = driver.failure },
        error.OutOfMemory => return error.OutOfMemory,
    };
    const connection = gpa.create(Connection) catch |err| {
        _ = std.c.close(fd);
        return err;
    };
    connection.* = .{
        .gpa = gpa,
        .fd = fd,
        .csprng = undefined,
        .client = undefined,
        .host = &.{},
        .user = &.{},
        .port = config.port,
        .timeout_ms = config.timeout_ms,
        .fingerprint = &.{},
    };
    var seed: [std.Random.DefaultCsprng.secret_seed_length]u8 = undefined;
    io.random(&seed);
    connection.csprng = .init(seed);
    std.crypto.secureZero(u8, &seed);
    connection.client = ssh.SshzClient.init(connection.csprng.random(), config.user, gpa) catch {
        _ = std.c.close(fd);
        gpa.destroy(connection);
        return error.OutOfMemory;
    };
    establish(&driver, connection) catch |err| switch (err) {
        error.Stopped => {
            connection.destroy();
            return .{ .failure = driver.failure };
        },
        error.OutOfMemory => {
            connection.destroy();
            return error.OutOfMemory;
        },
    };
    return .{ .connection = connection };
}

fn establish(driver: *Driver, connection: *Connection) (Stop || error{OutOfMemory})!void {
    connection.host = try connection.gpa.dupe(u8, driver.config.host);
    connection.user = try connection.gpa.dupe(u8, driver.config.user);
    const client = &connection.client;
    const offers = ssh.Protocol.localAlgorithmOffers(ssh.Key.client_hostkey_algorithms);
    client.session.algorithm_offers_override = .{
        .kex = "mlkem768x25519-sha256,curve25519-sha256," ++ ssh.Protocol.kex_strict_client,
        .host_key = offers.host_key,
        .encryption_c2s = "aes128-gcm@openssh.com,chacha20-poly1305@openssh.com",
        .encryption_s2c = "aes128-gcm@openssh.com,chacha20-poly1305@openssh.com",
        .mac_c2s = offers.mac_c2s,
        .mac_s2c = offers.mac_s2c,
        .compression_c2s = offers.compression_c2s,
        .compression_s2c = offers.compression_s2c,
    };
    client.setAutoSessionEnabled(false) catch return driver.stop(.Protocol, "SSH protocol error: the transport refused its configuration", .{});
    var scratch: [16 * 1024]u8 = undefined;
    while (true) {
        const event = client.getNextEvent() catch |err| switch (err) {
            error.NotReady => {
                const wait = driver.clock.wait() orelse return driver.timeout();
                _ = try ready(driver, connection.fd, std.c.POLL.IN, @min(wait, 1));
                continue;
            },
            else => return protocolStop(driver, err),
        };
        switch (event) {
            .ReadyToProduce => |count| try produce(driver, connection, count),
            .ReadyToConsume => |count| try consume(driver, connection, &scratch, count),
            .ReadyToConsumeAndProduce => |counts| {
                try produce(driver, connection, counts.produce);
                try consume(driver, connection, &scratch, counts.consume);
            },
            .Event => |code| switch (code) {
                .CheckHostKey => |info| try judgeHostKey(driver, connection, info),
                .GetPrivateKey => {
                    try loadIdentity(driver, connection);
                    client.clearEvent(code) catch |err| return protocolStop(driver, err);
                },
                .GetKeyPassphrase => return driver.stop(.Key, "encrypted SSH keys are unsupported", .{}),
                .GetAuthPassphrase, .KeyboardInteractive => return authenticationStop(driver, connection),
                .Connected => {
                    client.clearEvent(code) catch |err| return protocolStop(driver, err);
                    return;
                },
                .EndSession => |reason| return switch (reason) {
                    .AuthFailure => authenticationStop(driver, connection),
                    .ServerDisconnect => |disconnect| driver.transport(try std.fmt.allocPrint(driver.arena, "server disconnected (reason {d}): {s}", .{ disconnect.code, disconnect.description })),
                    .HostKeyRejected, .Disconnect => driver.transport("connection closed"),
                },
                else => client.clearEvent(code) catch |err| return protocolStop(driver, err),
            },
        }
    }
}

fn protocolStop(driver: *Driver, err: anyerror) (Stop || error{OutOfMemory}) {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.AlgorithmNegotiationFailed => driver.stop(.Algorithm, "server does not support strict key exchange", .{}),
        else => driver.stop(.Protocol, "SSH protocol error: {s}", .{@errorName(err)}),
    };
}

fn authenticationStop(driver: *Driver, connection: *Connection) (Stop || error{OutOfMemory}) {
    const failure = connection.client.session.last_auth_failure orelse
        return driver.stop(.Authentication, "authentication failed: server disconnected during authentication", .{});
    var methods: std.ArrayList(u8) = .empty;
    for (failure.supportedMethods()) |method| {
        if (methods.items.len != 0) try methods.append(driver.arena, ',');
        try methods.appendSlice(driver.arena, method.name());
    }
    const other = failure.unsupportedMethodNames();
    if (other.len != 0) {
        if (methods.items.len != 0) try methods.append(driver.arena, ',');
        try methods.appendSlice(driver.arena, other);
    }
    return driver.stop(.Authentication, "authentication failed: server rejected publickey; methods={s} partial={}", .{ methods.items, failure.partial_success });
}

fn judgeHostKey(driver: *Driver, connection: *Connection, info: ssh.HostKeyInfo) (Stop || error{OutOfMemory})!void {
    const blob = info.raw_key orelse return driver.stop(.HostKeyInvalid, "host key verification failed: server sent no host key", .{});
    const fingerprint = try host_ssh.fingerprintOf(driver.arena, blob);
    switch (driver.config.trust) {
        .pin => |pin| if (!std.mem.eql(u8, pin, fingerprint))
            return driver.stop(.HostKeyMismatch, "host key mismatch: expected {s}, got {s}", .{ pin, fingerprint }),
        .known_hosts => |text| {
            const hosts = ssh.xsh_trust.KnownHosts.parse(text) catch return driver.stop(.TrustMaterial, "invalid trust material: known_hosts changed while connecting", .{});
            const decision = hosts.judge(driver.config.host, driver.config.port, blob) catch
                return driver.stop(.TrustMaterial, "invalid trust material: cannot name endpoint {s}:{d}", .{ driver.config.host, driver.config.port });
            switch (decision) {
                .trusted => {},
                .revoked => return driver.stop(.HostKeyRevoked, "host key {s} is revoked", .{fingerprint}),
                .changed => return driver.stop(.HostKeyMismatch, "host key mismatch: expected a key listed for {s}, got {s}", .{ driver.config.host, fingerprint }),
                .unknown => return driver.stop(.HostKeyUnknown, "no trusted host key for {s}; server presented {s}", .{ driver.config.host, fingerprint }),
            }
        },
    }
    connection.fingerprint = try connection.gpa.dupe(u8, fingerprint);
    connection.client.acceptHostKey() catch |err| return protocolStop(driver, err);
}

fn loadIdentity(driver: *Driver, connection: *Connection) (Stop || error{OutOfMemory})!void {
    const path = switch (driver.config.identity) {
        .key => |path| path,
        .agent => return driver.stop(.Key, "ssh-agent: agent identities are not supported by zxsh yet", .{}),
    };
    try admitKeyFile(driver, path);
    var key: ssh.openssh_key.PrivateKey = undefined;
    ssh.key_file.load(driver.io, connection.gpa, path, &key) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.PrivateKeyPassphraseRequired => return driver.stop(.Key, "encrypted SSH keys are unsupported", .{}),
        else => return driver.stop(.Key, "SSH key file: cannot parse {s}: {s}", .{ path, @errorName(err) }),
    };
    connection.key = key;
    connection.client.setSigner(connection.key.?.signer()) catch |err| return protocolStop(driver, err);
}

const max_key_bytes: u64 = 64 * 1024;

fn admitKeyFile(driver: *Driver, path: []const u8) (Stop || error{OutOfMemory})!void {
    const terminated = try driver.arena.dupeSentinel(u8, path, 0);
    const fd = while (true) {
        const opened = std.c.open(terminated, .{ .ACCMODE = .RDONLY, .NONBLOCK = true, .CLOEXEC = true });
        const code = std.posix.errno(opened);
        if (code == .INTR) continue;
        if (code != .SUCCESS) return driver.stop(.Key, "SSH key file: {s}: cannot read: {s}", .{ path, try host_ssh.osError(driver.arena, code) });
        break opened;
    };
    defer _ = std.c.close(fd);
    const stat = switch (host_stat.descriptor(fd)) {
        .stat => |stat| stat,
        .errno => |code| return driver.stop(.Key, "SSH key file: {s}: cannot read: {s}", .{ path, try host_ssh.osError(driver.arena, code) }),
    };
    if (stat.mode & std.c.S.IFMT != std.c.S.IFREG) return driver.stop(.Key, "SSH key file: {s}: not a regular file", .{path});
    if (stat.uid == std.c.getuid() and stat.mode & 0o077 != 0)
        return driver.stop(.Key, "SSH key file: {s}: permissions {o:0>4} are too open; a private key must not be accessible by group or others", .{ path, stat.mode & 0o7777 });
    if (stat.size > max_key_bytes) return driver.stop(.Key, "SSH key file: {s}: larger than {d} bytes", .{ path, max_key_bytes });
}

fn produce(driver: *Driver, connection: *Connection, count: usize) (Stop || error{OutOfMemory})!void {
    const bytes = connection.client.peek(count) catch |err| return protocolStop(driver, err);
    var sent: usize = 0;
    while (sent < bytes.len) {
        const wait = driver.clock.wait() orelse return driver.timeout();
        if (!try ready(driver, connection.fd, std.c.POLL.OUT, wait)) return driver.timeout();
        const flags: c_int = if (builtin.os.tag == .linux) std.c.MSG.NOSIGNAL else 0;
        const written = std.c.send(connection.fd, bytes[sent..].ptr, bytes.len - sent, flags);
        const code = std.posix.errno(written);
        if (code == .INTR or code == .AGAIN) continue;
        if (code != .SUCCESS) return driver.transport(try host_ssh.osError(driver.arena, code));
        sent += @intCast(written);
    }
    connection.client.consumed(bytes.len) catch |err| return protocolStop(driver, err);
}

fn consume(driver: *Driver, connection: *Connection, scratch: []u8, count: usize) (Stop || error{OutOfMemory})!void {
    while (true) {
        const wait = driver.clock.wait() orelse return driver.timeout();
        if (!try ready(driver, connection.fd, std.c.POLL.IN, wait)) return driver.timeout();
        const got = std.c.read(connection.fd, scratch.ptr, @min(count, scratch.len));
        const code = std.posix.errno(got);
        if (code == .INTR or code == .AGAIN) continue;
        if (code != .SUCCESS) return driver.transport(try host_ssh.osError(driver.arena, code));
        if (got == 0) return driver.transport("server closed the connection");
        connection.client.write(scratch[0..@intCast(got)]) catch |err| return protocolStop(driver, err);
        return;
    }
}

fn ready(driver: *Driver, fd: std.c.fd_t, events: i16, wait: c_int) (Stop || error{OutOfMemory})!bool {
    var poll = [_]std.c.pollfd{.{ .fd = fd, .events = events, .revents = 0 }};
    while (true) {
        const count = std.c.poll(&poll, 1, wait);
        const code = std.posix.errno(count);
        if (code == .INTR) continue;
        if (code != .SUCCESS) return driver.transport(try host_ssh.osError(driver.arena, code));
        return count != 0;
    }
}

extern "c" fn gai_strerror(code: c_int) [*:0]const u8;

fn openStream(driver: *Driver) (Stop || error{OutOfMemory})!std.c.fd_t {
    const host = try driver.arena.dupeSentinel(u8, driver.config.host, 0);
    const service = try std.fmt.allocPrintSentinel(driver.arena, "{d}", .{driver.config.port}, 0);
    const hints: std.c.addrinfo = .{
        .flags = .{},
        .family = std.c.AF.UNSPEC,
        .socktype = std.c.SOCK.STREAM,
        .protocol = std.c.IPPROTO.TCP,
        .addrlen = 0,
        .canonname = null,
        .addr = null,
        .next = null,
    };
    var found: ?*std.c.addrinfo = null;
    const resolved = std.c.getaddrinfo(host, service, &hints, &found);
    if (@intFromEnum(resolved) != 0) return driver.transport(try std.fmt.allocPrint(driver.arena, "failed to lookup address information: {s}", .{std.mem.span(gai_strerror(@intFromEnum(resolved)))}));
    defer if (found) |list| std.c.freeaddrinfo(list);
    var last: ?std.posix.E = null;
    var timed_out = false;
    var entry = found;
    while (entry) |address| : (entry = address.next) {
        const target = address.addr orelse continue;
        switch (try connectOne(driver, address.family, target, address.addrlen)) {
            .fd => |fd| return fd,
            .errno => |code| {
                last = code;
                timed_out = false;
            },
            .timed_out => timed_out = true,
        }
    }
    if (timed_out) return driver.timeout();
    if (last) |code| return driver.transport(try host_ssh.osError(driver.arena, code));
    return driver.transport(try std.fmt.allocPrint(driver.arena, "no address resolved for {s}:{d}", .{ driver.config.host, driver.config.port }));
}

const Attempt = union(enum) { fd: std.c.fd_t, errno: std.posix.E, timed_out };

fn connectOne(driver: *Driver, family: i32, address: *const std.c.sockaddr, length: std.c.socklen_t) (Stop || error{OutOfMemory})!Attempt {
    var fd: std.c.fd_t = undefined;
    const created = process.descriptors.socket(@intCast(family), std.c.SOCK.STREAM, std.c.IPPROTO.TCP, &fd);
    if (created != .SUCCESS) return .{ .errno = created };
    var keep = false;
    defer if (!keep) {
        _ = std.c.close(fd);
    };
    const flags = std.c.fcntl(fd, std.c.F.GETFL);
    const nonblock: c_int = @bitCast(std.c.O{ .NONBLOCK = true });
    _ = std.c.fcntl(fd, std.c.F.SETFL, flags | nonblock);
    if (builtin.os.tag.isDarwin()) {
        const one: c_int = 1;
        _ = std.c.setsockopt(fd, std.c.SOL.SOCKET, std.c.SO.NOSIGPIPE, std.mem.asBytes(&one), @sizeOf(c_int));
    }
    const started = std.posix.errno(std.c.connect(fd, address, length));
    if (started != .SUCCESS and started != .INPROGRESS and started != .INTR) return .{ .errno = started };
    if (started != .SUCCESS) {
        const wait = driver.clock.wait() orelse return .timed_out;
        if (!try ready(driver, fd, std.c.POLL.OUT, wait)) return .timed_out;
        var result: c_int = 0;
        var size: std.c.socklen_t = @sizeOf(c_int);
        _ = std.c.getsockopt(fd, std.c.SOL.SOCKET, std.c.SO.ERROR, std.mem.asBytes(&result), &size);
        if (result != 0) return .{ .errno = @enumFromInt(result) };
    }
    keep = true;
    return .{ .fd = fd };
}
