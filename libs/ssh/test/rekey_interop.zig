//! Independent-peer rekey driver for the pinned OpenSSH and Dropbear lanes.
//!
//! The shipped client never shells out to either peer. This driver is a test
//! consumer: it connects to a pinned server over a real loopback socket,
//! keeps a command channel busy while a key exchange completes, and asserts
//! that strict KEX stays active after the new keys are installed.
const std = @import("std");
const Io = std.Io;
const ssh = @import("ssh");

pub const std_options: std.Options = .{ .log_level = .err };

const max_steps = 400_000;
const deadline_ms: i64 = 90_000;
const rekey_bytes: u64 = 64 * 1024;
const bulk_command = "head -c 163840 /dev/zero";
const dropbear_peer_bulk_command = "head -c 1073741824 /dev/zero";
const connect_attempts: usize = 2000;

const Mode = enum {
    client,
    peer,

    fn fromName(text: []const u8) !Mode {
        if (std.mem.eql(u8, text, "client")) return .client;
        if (std.mem.eql(u8, text, "peer")) return .peer;
        return error.UnknownRekeyMode;
    }
};

const Transport = struct {
    io: Io,
    stream: Io.net.Stream,
    closed: bool = false,

    fn writeAll(self: *Transport, bytes: []const u8) !void {
        var rest = bytes;
        while (rest.len != 0) {
            const result = try self.io.operate(.{ .net_write = .{
                .socket_handle = self.stream.socket.handle,
                .header = "",
                .data = &.{rest},
                .splat = 1,
            } });
            const count = try result.net_write;
            if (count == 0) return error.PeerConnectionClosed;
            rest = rest[count..];
        }
    }

    fn readSome(self: *Transport, destination: []u8) !usize {
        var slices: [1][]u8 = .{destination};
        const result = try self.io.operate(.{ .net_read = .{
            .socket_handle = self.stream.socket.handle,
            .data = &slices,
        } });
        return (try result.net_read).data_len;
    }

    fn readable(self: *const Transport) bool {
        var descriptors = [_]std.posix.pollfd{.{
            .fd = self.stream.socket.handle,
            .events = std.posix.POLL.IN,
            .revents = 0,
        }};
        const ready = std.posix.poll(&descriptors, 0) catch return false;
        return ready != 0 and (descriptors[0].revents & std.posix.POLL.IN) != 0;
    }

    fn close(self: *Transport) void {
        if (self.closed) return;
        self.closed = true;
        self.stream.close(self.io);
    }
};

fn connect(io: Io, host: []const u8, port: u16) !Io.net.Stream {
    const address: Io.net.IpAddress = try .parse(host, port);
    for (0..connect_attempts) |_| {
        return address.connect(io, .{ .mode = .stream }) catch |err| switch (err) {
            error.ConnectionRefused => {
                io.sleep(.fromMilliseconds(25), .awake) catch return err;
                continue;
            },
            else => return err,
        };
    }
    return error.PeerNeverCameUp;
}

fn readFile(io: Io, allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(64 * 1024));
}

fn hostKeyBlob(io: Io, allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    const text = try readFile(io, allocator, path);
    var fields = std.mem.tokenizeAny(u8, text, " \t\r\n");
    _ = fields.next() orelse return error.HostKeyFileMissingType;
    const encoded = fields.next() orelse return error.HostKeyFileMissingKey;
    const length = try std.base64.standard.Decoder.calcSizeForSlice(encoded);
    const blob = try allocator.alloc(u8, length);
    try std.base64.standard.Decoder.decode(blob, encoded);
    return blob;
}

const Driver = struct {
    io: Io,
    allocator: std.mem.Allocator,
    mode: Mode,
    client: *ssh.SshzClient,
    transport: *Transport,
    expected_blob: []const u8,
    private_key: []const u8,
    command: []const u8,
    scratch: [64 * 1024]u8 = undefined,
    channel: ?u32 = null,
    connected: bool = false,
    host_key_checked: bool = false,
    auth_seen: bool = false,
    framed: bool = false,
    handed: bool = false,
    accepted: bool = false,
    closed: bool = false,
    credited: usize = 0,
    received: usize = 0,
    exit_result: ?ssh.ChannelExitResult = null,
    done: bool = false,
    peer_rekey_seen: bool = false,
    peer_initiated_confirmed: bool = false,
    previous_epoch: u64 = 1,
    last_exchanges: u16 = 1,
    last_local_pending: bool = false,

    fn grantCredit(self: *Driver) !void {
        const channel = self.channel orelse return;
        const count = self.received - self.credited;
        if (count == 0) return;
        try self.client.channelReadConsumed(channel, count);
        self.credited += count;
    }

    fn noteRequest(self: *Driver) void {
        const channel = self.channel orelse return;
        const status = self.client.session.channelRequestStatus(channel) orelse return;
        if (status.kind != .exec) return;
        if (status.transmission == .HandedToTransport) self.handed = true;
        if (status.outcome == .Accepted) self.accepted = true;
    }

    fn noteEpochs(self: *Driver) void {
        const status = self.client.keyLifetimeStatus();
        if (status.outbound.epoch > self.previous_epoch) self.previous_epoch = status.outbound.epoch;
        if (self.client.key_exchanges > self.last_exchanges) {
            if (self.mode == .peer and !self.last_local_pending) self.peer_initiated_confirmed = true;
            self.last_exchanges = self.client.key_exchanges;
        }
        self.last_local_pending = status.local_rekey_pending;
        if (self.mode == .peer and !self.peer_rekey_seen and
            status.inbound.epoch >= 2 and status.outbound.epoch >= 2)
        {
            self.peer_rekey_seen = true;
        }
    }

    fn onEvent(self: *Driver, code: anytype) !bool {
        const client = self.client;
        switch (code) {
            .ServerIdentification, .Banner => try client.clearEvent(code),
            .CheckHostKey => |info| {
                const raw = info.raw_key orelse return error.MissingHostKeyBlob;
                if (!std.mem.eql(u8, raw, self.expected_blob)) return error.HostKeyMismatch;
                self.host_key_checked = true;
                try client.acceptHostKey();
            },
            .GetPrivateKey => {
                try client.setPrivateKey(self.private_key);
                try client.clearEvent(code);
            },
            .GetKeyPassphrase, .GetAuthPassphrase, .KeyboardInteractive => {
                return error.UnsolicitedAuthenticationPrompt;
            },
            .AuthMethodStarted => |method| {
                if (std.mem.eql(u8, method.name(), "publickey")) self.auth_seen = true;
                try client.clearEvent(code);
            },
            .Connected => {
                self.connected = true;
                if (!client.session.user_authenticated) return error.NotAuthenticated;
                try client.clearEvent(code);
                self.channel = try client.openSessionChannel();
            },
            .ChannelOpened => |id| {
                if (self.channel == null or self.channel.? != id) return error.UnexpectedChannel;
                try client.clearEvent(code);
                try client.sendChannelExecRequest(id, self.command, true);
                self.framed = true;
            },
            .ChannelOpenFailure => return error.ChannelOpenRejected,
            .RxData => |data| {
                self.received += data.data.len;
                try client.clearEvent(code);
            },
            .RxExtendedData => try client.clearEvent(code),
            .ChannelEof => try client.clearEvent(code),
            .ChannelClosed => |id| {
                if (self.channel == null or self.channel.? != id) return error.UnexpectedChannel;
                self.exit_result = client.channelExitResult(id);
                self.closed = true;
                try client.clearEvent(code);
                return true;
            },
            .EndSession => return error.EarlyEndSession,
            else => try client.clearEvent(code),
        }
        return false;
    }

    fn drive(self: *Driver) !void {
        const started = Io.Clock.Timestamp.now(self.io, .awake);
        var steps: usize = 0;
        while (steps < max_steps and !self.done) : (steps += 1) {
            const elapsed = started.untilNow(self.io).raw.toMilliseconds();
            if (elapsed > deadline_ms) return error.RekeyScenarioTimeout;
            const event = self.client.getNextEvent() catch {
                self.io.sleep(.fromMilliseconds(1), .awake) catch return error.SleepFailed;
                continue;
            };
            switch (event) {
                .ReadyToProduce => {
                    const bytes = self.client.peek(self.scratch.len) catch |err| switch (err) {
                        error.notProducing, error.cannotAcceptWrite => {
                            self.io.sleep(.fromMilliseconds(1), .awake) catch return error.SleepFailed;
                            continue;
                        },
                        else => return err,
                    };
                    try self.transport.writeAll(bytes);
                    try self.client.consumed(bytes.len);
                },
                .ReadyToConsume => |count| {
                    if (!self.transport.readable()) {
                        self.io.sleep(.fromMilliseconds(1), .awake) catch return error.SleepFailed;
                        continue;
                    }
                    const got = try self.transport.readSome(self.scratch[0..@min(count, self.scratch.len)]);
                    if (got == 0) return error.PeerClosedDuringRekey;
                    try self.client.write(self.scratch[0..got]);
                },
                .ReadyToConsumeAndProduce => |counts| {
                    const bytes = self.client.peek(counts.produce) catch |err| switch (err) {
                        error.notProducing, error.cannotAcceptWrite => {
                            self.io.sleep(.fromMilliseconds(1), .awake) catch return error.SleepFailed;
                            continue;
                        },
                        else => return err,
                    };
                    try self.transport.writeAll(bytes);
                    try self.client.consumed(bytes.len);
                    if (!self.transport.readable()) {
                        self.io.sleep(.fromMilliseconds(1), .awake) catch return error.SleepFailed;
                        continue;
                    }
                    const got = try self.transport.readSome(self.scratch[0..@min(counts.consume, self.scratch.len)]);
                    if (got == 0) return error.PeerClosedDuringRekey;
                    try self.client.write(self.scratch[0..got]);
                },
                .Event => |code| {
                    if (try self.onEvent(code)) self.done = true;
                },
            }
            try self.grantCredit();
            self.noteRequest();
            self.noteEpochs();
        }
        if (!self.done) return error.RekeyStepBudgetExhausted;
    }

    fn verify(self: *const Driver) !void {
        if (!self.connected or !self.host_key_checked or !self.auth_seen or !self.framed or
            !self.handed or !self.accepted or !self.closed) return error.RekeySessionIncomplete;
        if (!self.client.session.strict_kex) return error.StrictKexLostAtRekey;
        if (self.client.key_exchanges < 2) return error.KeyExchangeDidNotRepeat;
        const status = self.client.keyLifetimeStatus();
        if (status.outbound.epoch < 2 or status.inbound.epoch < 2) return error.KeyEpochDidNotAdvance;
        if (self.mode == .peer and (!self.peer_rekey_seen or !self.peer_initiated_confirmed))
            return error.PeerRekeyNotObserved;
        const bound = self.client.session.hostkey_ks orelse return error.HostKeyNotBound;
        if (!std.mem.eql(u8, bound, self.expected_blob)) return error.HostKeyChangedAtRekey;
        if (self.received < rekey_bytes) return error.RekeyTrafficTooSmall;
        const result = self.exit_result orelse return error.RekeyExitResultMissing;
        switch (result) {
            .Status => |code| if (code != 0) return error.RekeyExitStatus,
            else => return error.RekeyExitResultMissing,
        }
    }
};

fn runScenario(
    io: Io,
    allocator: std.mem.Allocator,
    label: []const u8,
    host: []const u8,
    port: u16,
    username: []const u8,
    private_key: []const u8,
    host_blob: []const u8,
    mode: Mode,
) !void {
    var transport: Transport = .{ .io = io, .stream = try connect(io, host, port) };
    defer transport.close();

    var limits = ssh.ResourceLimits{};
    if (mode == .client) limits.key_lifetime.rekey_after_encrypted_bytes = rekey_bytes;
    var prng = std.Random.DefaultPrng.init(90210);
    var client = try ssh.SshzClient.initWithLimits(prng.random(), username, allocator, limits);
    defer client.deinit();
    try client.session.setAutoSessionEnabled(false);
    try client.session.setAutoChannelReadCreditEnabled(false);

    var driver: Driver = .{
        .io = io,
        .allocator = allocator,
        .mode = mode,
        .client = &client,
        .transport = &transport,
        .expected_blob = host_blob,
        .private_key = private_key,
        .command = if (mode == .peer and std.mem.eql(u8, label, "dropbear"))
            dropbear_peer_bulk_command
        else
            bulk_command,
    };
    driver.drive() catch |err| {
        std.debug.print(
            "ssh-rekey: drive {s} in state {s}, channel={?}, connected={}, rx={d}, exchanges={d}, epoch={d}\n",
            .{
                @errorName(err),
                @tagName(client.session.sessionState),
                driver.channel,
                driver.connected,
                driver.received,
                client.key_exchanges,
                client.keyLifetimeStatus().outbound.epoch,
            },
        );
        return err;
    };
    try driver.verify();
    std.debug.print("ssh-rekey: {s} {s}: PASS\n", .{ label, @tagName(mode) });
}

fn run(init: std.process.Init) !void {
    const argv = try init.minimal.args.toSlice(init.arena.allocator());
    if (argv.len != 9) return error.BadRekeyArguments;
    const label = argv[2];
    const host = argv[3];
    const port = try std.fmt.parseInt(u16, argv[4], 10);
    const username = argv[5];
    const allocator = init.arena.allocator();
    const private_key = try readFile(init.io, allocator, argv[6]);
    const host_blob = try hostKeyBlob(init.io, allocator, argv[7]);
    const mode = try Mode.fromName(argv[8]);
    try runScenario(init.io, allocator, label, host, port, username, private_key, host_blob, mode);
}

pub fn main(init: std.process.Init) void {
    run(init) catch |err| {
        std.debug.print("ssh-rekey: ERROR {s}\n", .{@errorName(err)});
        std.process.exit(1);
    };
}
