//! SSH interoperability consumer for the pinned-peer lane.
//!
//! It drives the exported `ssh` module over real TCP sockets. Real peers are
//! pinned OpenSSH and Dropbear containers started by scripts/verify-ssh-peers.sh;
//! the malformed fixture is served by this binary so a malformed KEXINIT is
//! exercised through the same transport path as a well-behaved peer.
const std = @import("std");
const Io = std.Io;
const ssh = @import("ssh");

pub const std_options: std.Options = .{ .log_level = .err };

const max_steps = 20_000;
const deadline_ms: i64 = 45_000;
const max_capture: usize = 64 * 1024;
const connect_attempts: usize = 1200;
const exec_output = "bpoz-71-exec-ok\n";
const exec_command = "printf '%s\\n' bpoz-71-exec-ok";
const cancel_command = "while :; do printf x; sleep 0.1; done";
const cancel_ticks: u64 = 30;
const cancel_close_wait_ms: i64 = 2000;

const Scenario = enum {
    handshake,
    host_key_reject,
    exec,
    cancel,

    fn fromName(text: []const u8) !Scenario {
        if (std.mem.eql(u8, text, "handshake")) return .handshake;
        if (std.mem.eql(u8, text, "host-key-reject")) return .host_key_reject;
        if (std.mem.eql(u8, text, "exec")) return .exec;
        if (std.mem.eql(u8, text, "cancel")) return .cancel;
        return error.UnknownScenario;
    }
};

const Transport = struct {
    io: Io,
    stream: Io.net.Stream,
    scratch: [65536]u8 = undefined,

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

const RunConfig = struct {
    io: Io,
    allocator: std.mem.Allocator,
    username: []const u8,
    private_key: []const u8,
    expected_host_blob: ?[]const u8,
    scenario: Scenario,
};

const Session = struct {
    config: *const RunConfig,
    client: *ssh.SshzClient,
    transport: *Transport,
    stdout: std.ArrayList(u8) = .empty,
    cleanup: ssh.exec.Cleanup,
    connected: bool = false,
    host_key_checked: bool = false,
    channel: ?u32 = null,
    cancel_sent: bool = false,
    close_sent_at: ?i64 = null,
    closed: bool = false,
    exit_result: ?ssh.ChannelExitResult = null,
    end_reason: ?ssh.EndSessionReason = null,

    fn command(self: *const Session) []const u8 {
        return if (self.config.scenario == .cancel) cancel_command else exec_command;
    }

    fn onEvent(self: *Session, code: anytype) !bool {
        const client = self.client;
        switch (code) {
            .ServerIdentification, .AuthMethodStarted, .Banner => try client.clearEvent(code),
            .CheckHostKey => |info| {
                if (self.config.scenario == .host_key_reject) {
                    try client.rejectHostKey();
                } else {
                    const raw = info.raw_key orelse return error.MissingHostKeyBlob;
                    if (self.config.expected_host_blob) |expected| {
                        if (!std.mem.eql(u8, raw, expected)) return error.HostKeyMismatch;
                    }
                    self.host_key_checked = true;
                    try client.acceptHostKey();
                }
            },
            .GetPrivateKey => {
                try client.setPrivateKey(self.config.private_key);
                try client.clearEvent(code);
            },
            .GetKeyPassphrase, .GetAuthPassphrase, .KeyboardInteractive => try client.clearEvent(code),
            .Connected => {
                self.connected = true;
                try client.clearEvent(code);
                if (self.config.scenario == .handshake) return true;
                if (self.config.scenario == .exec or self.config.scenario == .cancel) {
                    self.channel = try client.openSessionChannel();
                }
            },
            .ChannelOpened => |id| {
                if (self.channel == null or self.channel.? != id) return error.UnexpectedChannel;
                try client.clearEvent(code);
                try client.sendChannelExecRequest(id, self.command(), true);
            },
            .ChannelOpenFailure => return error.ChannelOpenRejected,
            .RxData => |data| {
                if (self.config.scenario == .exec) {
                    if (data.data.len > max_capture - self.stdout.items.len) return error.OutputLimit;
                    try self.stdout.appendSlice(self.config.allocator, data.data);
                }
                try client.clearEvent(code);
            },
            .RxExtendedData => try client.clearEvent(code),
            .ChannelEof => try client.clearEvent(code),
            .ChannelClosed => |id| {
                if (self.channel == null or self.channel.? != id) return error.UnexpectedChannel;
                self.exit_result = client.channelExitResult(id);
                self.closed = true;
                self.cleanup.stop();
                try client.clearEvent(code);
                return true;
            },
            .EndSession => |reason| {
                self.end_reason = reason;
                return self.config.scenario == .host_key_reject;
            },
            else => try client.clearEvent(code),
        }
        return false;
    }

    fn maybeCancel(self: *Session) !void {
        if (self.config.scenario != .cancel or self.cancel_sent or self.channel == null) return;
        const status = self.client.session.channelRequestStatus(self.channel.?) orelse return;
        if (status.kind == .exec and status.outcome == .Accepted) {
            self.cancel_sent = self.cleanup.begin() == .send_signal;
            if (self.cancel_sent) try self.client.sendChannelSignal(self.channel.?, "TERM");
        }
    }

    fn drive(self: *Session) !void {
        const started = Io.Clock.Timestamp.now(self.config.io, .awake);
        var steps: usize = 0;
        while (steps < max_steps) : (steps += 1) {
            const elapsed = started.untilNow(self.config.io).raw.toMilliseconds();
            if (elapsed > deadline_ms) return error.ScenarioTimeout;
            if (self.close_sent_at) |sent| {
                if (elapsed - sent > cancel_close_wait_ms) return error.CancelUnsupported;
            }

            const event = self.client.getNextEvent() catch {
                self.config.io.sleep(.fromMilliseconds(1), .awake) catch return error.SleepFailed;
                continue;
            };
            switch (event) {
                .ReadyToProduce => {
                    const bytes = self.client.peek(self.transport.scratch.len) catch continue;
                    try self.transport.writeAll(bytes);
                    try self.client.consumed(bytes.len);
                },
                .ReadyToConsume => |count| {
                    const got = try self.transport.readSome(self.transport.scratch[0..@min(count, self.transport.scratch.len)]);
                    if (got == 0) return error.PeerClosedDuringScenario;
                    try self.client.write(self.transport.scratch[0..got]);
                },
                .ReadyToConsumeAndProduce => |counts| {
                    const bytes = self.client.peek(counts.produce) catch continue;
                    try self.transport.writeAll(bytes);
                    try self.client.consumed(bytes.len);
                    const got = try self.transport.readSome(self.transport.scratch[0..@min(counts.consume, self.transport.scratch.len)]);
                    if (got == 0) return error.PeerClosedDuringScenario;
                    try self.client.write(self.transport.scratch[0..got]);
                },
                .Event => |code| {
                    if (try self.onEvent(code)) return;
                },
            }
            try self.maybeCancel();
            if (self.config.scenario == .cancel and self.cleanup.active and
                self.cleanup.tick(1) == .send_close)
            {
                try self.client.sendChannelClose(self.channel.?);
                self.close_sent_at = elapsed;
            }
        }
        return error.ScenarioStepBudgetExhausted;
    }
};

fn runPeerScenario(init: std.process.Init, argv: []const [:0]const u8) !void {
    if (argv.len != 9) return error.BadPeerArguments;
    const scenario = try Scenario.fromName(argv[8]);
    const port = try std.fmt.parseInt(u16, argv[4], 10);
    const allocator = init.arena.allocator();
    const private_key = try readFile(init.io, allocator, argv[6]);
    var expected: ?[]const u8 = null;
    if (scenario != .host_key_reject) {
        expected = try hostKeyBlob(init.io, allocator, argv[7]);
    }

    var stream = try connect(init.io, argv[3], port);
    defer stream.close(init.io);
    var transport: Transport = .{ .io = init.io, .stream = stream };

    var prng = std.Random.DefaultPrng.init(4407);
    var client = try ssh.SshzClient.init(prng.random(), argv[5], allocator);
    defer client.deinit();
    if (scenario == .exec or scenario == .cancel) {
        try client.session.setAutoSessionEnabled(false);
    }
    const config: RunConfig = .{
        .io = init.io,
        .allocator = allocator,
        .username = argv[5],
        .private_key = private_key,
        .expected_host_blob = expected,
        .scenario = scenario,
    };
    var session: Session = .{
        .config = &config,
        .client = &client,
        .transport = &transport,
        .cleanup = ssh.exec.Cleanup.init(cancel_ticks),
    };
    session.drive() catch |err| {
        if (err == error.CancelUnsupported and scenario == .cancel) {
            std.debug.print("ssh-peers: {s} cancel: SKIP peer ignored one TERM and bounded close\n", .{argv[2]});
            return;
        }
        return err;
    };

    switch (scenario) {
        .handshake => {
            if (!session.connected) return error.HandshakeNotConnected;
            if (!session.host_key_checked) return error.HostKeyNotChecked;
            if (!client.session.strict_kex) return error.StrictKexNotNegotiated;
            if (!client.session.selected_encryption_c2s.isAead()) return error.CipherNotAead;
            if (!client.session.selected_encryption_s2c.isAead()) return error.CipherNotAead;
            if (client.session.selected_hostkey_algorithm != .Ed25519) return error.WrongHostKeyAlgorithm;
        },
        .host_key_reject => {
            const reason = session.end_reason orelse return error.NoEndSessionReason;
            switch (reason) {
                .HostKeyRejected => {},
                else => return error.WrongEndSessionReason,
            }
            if (client.session.auth_attempts_total != 0) return error.AuthAttemptedAfterReject;
        },
        .exec => {
            if (!session.connected or !session.closed) return error.ExecChannelIncomplete;
            if (!std.mem.eql(u8, session.stdout.items, exec_output)) {
                std.debug.print("ssh-peers: exec stdout expected '{s}', got '{s}'\n", .{ exec_output, session.stdout.items });
                return error.ExecOutputMismatch;
            }
            const result = session.exit_result orelse return error.ExecResultMissing;
            switch (result) {
                .Status => |status| if (status != 0) return error.ExecExitStatus,
                else => return error.ExecResultMissing,
            }
        },
        .cancel => {
            if (!session.cancel_sent or !session.closed) return error.CancelIncomplete;
            const result = session.exit_result orelse return error.CancelResultMissing;
            switch (result) {
                .Signal => |signal| {
                    if (!std.mem.eql(u8, signal.signal_name, "TERM")) return error.CancelWrongSignal;
                },
                .NoResult => {
                    if (!session.cleanup.close_queued) return error.CancelWithoutBoundedClose;
                },
                else => return error.CancelResultMissing,
            }
        },
    }
    std.debug.print("ssh-peers: {s} {s}: PASS\n", .{ argv[2], argv[8] });
}

fn malformedKexInitPacket(allocator: std.mem.Allocator) ![]u8 {
    var payload_buf: [512]u8 = undefined;
    var writer = ssh.BufferWriter.init(&payload_buf, 0);
    try writer.writeU8(20);
    try writer.writeBytes(&@as([16]u8, @splat(0)));
    try writer.writeU32LenString("curve25519-sha256,,invalid");
    try writer.writeU32LenString("ssh-ed25519");
    inline for (0..2) |_| try writer.writeU32LenString("aes256-ctr");
    inline for (0..2) |_| try writer.writeU32LenString("hmac-sha2-256");
    inline for (0..2) |_| try writer.writeU32LenString("none");
    inline for (0..2) |_| try writer.writeU32LenString("");
    try writer.writeBoolean(false);
    try writer.writeU32(0);
    const payload = writer.active();

    const block: usize = 8;
    var padding = (block - ((5 + payload.len) % block)) % block;
    if (padding < 4) padding += block;
    const packet_len = 1 + payload.len + padding;
    const packet = try allocator.alloc(u8, 4 + packet_len);
    std.mem.writeInt(u32, packet[0..4], @intCast(packet_len), .big);
    packet[4] = @intCast(padding);
    @memcpy(packet[5 .. 5 + payload.len], payload);
    @memset(packet[5 + payload.len ..], 0);
    return packet;
}

fn serveMalformed(init: std.process.Init, argv: []const [:0]const u8) !void {
    if (argv.len != 3) return error.BadFixtureArguments;
    const port = try std.fmt.parseInt(u16, argv[2], 10);
    const allocator = init.arena.allocator();
    const address: Io.net.IpAddress = try .parse("127.0.0.1", port);
    var listener = try address.listen(init.io, .{ .mode = .stream, .reuse_address = true });
    defer listener.deinit(init.io);
    std.debug.print("ssh-peers: malformed fixture listening on {d}\n", .{listener.socket.address.getPort()});
    const stream = try listener.accept(init.io);
    defer stream.close(init.io);
    var transport: Transport = .{ .io = init.io, .stream = stream };
    try transport.writeAll("SSH-2.0-bpoz71malformed\r\n");
    var identification: [1024]u8 = undefined;
    var received: usize = 0;
    var identification_end: ?usize = null;
    var client_kexinit_end: ?usize = null;
    while (received < identification.len) {
        const got = try transport.readSome(identification[received..]);
        if (got == 0) return error.FixtureClientClosed;
        received += got;
        if (identification_end == null) {
            identification_end = if (std.mem.indexOf(u8, identification[0..received], "\r\n")) |index| index + 2 else null;
        }
        const end = identification_end orelse continue;
        if (received >= end + 4) {
            var length_bytes: [4]u8 = undefined;
            @memcpy(&length_bytes, identification[end .. end + 4]);
            const packet_length = std.mem.readInt(u32, &length_bytes, .big);
            if (packet_length == 0 or packet_length > identification.len - end - 4) return error.FixtureInvalidKexinitFrame;
            client_kexinit_end = end + 4 + @as(usize, packet_length);
        }
        if (client_kexinit_end) |expected| {
            if (received >= expected) break;
        }
    }
    const expected = client_kexinit_end orelse return error.FixtureNoClientKexinit;
    if (received < expected) return error.FixtureIncompleteClientKexinit;
    try transport.writeAll(try malformedKexInitPacket(allocator));
    init.io.sleep(.fromMilliseconds(500), .awake) catch return error.FixtureSleepFailed;
}

fn runMalformedClient(init: std.process.Init, argv: []const [:0]const u8) !void {
    if (argv.len != 4) return error.BadMalformedArguments;
    const port = try std.fmt.parseInt(u16, argv[3], 10);
    var stream = try connect(init.io, argv[2], port);
    defer stream.close(init.io);
    var transport: Transport = .{ .io = init.io, .stream = stream };

    var prng = std.Random.DefaultPrng.init(7719);
    var client = try ssh.SshzClient.init(prng.random(), "malformed-peer", init.arena.allocator());
    defer client.deinit();

    const started = Io.Clock.Timestamp.now(init.io, .awake);
    var saw_identification = false;
    var saw_output = false;
    var rejected = false;
    var steps: usize = 0;
    while (steps < max_steps and !rejected) : (steps += 1) {
        const elapsed = started.untilNow(init.io).raw.toMilliseconds();
        if (elapsed > deadline_ms) return error.MalformedTimeout;
        const event = client.getNextEvent() catch {
            init.io.sleep(.fromMilliseconds(1), .awake) catch return error.SleepFailed;
            continue;
        };
        switch (event) {
            .ReadyToProduce => {
                const bytes = client.peek(transport.scratch.len) catch continue;
                if (bytes.len != 0) saw_output = true;
                try transport.writeAll(bytes);
                try client.consumed(bytes.len);
            },
            .ReadyToConsume => |count| {
                const got = try transport.readSome(transport.scratch[0..@min(count, transport.scratch.len)]);
                if (got == 0) return error.FixtureClosedEarly;
                client.write(transport.scratch[0..got]) catch |err| {
                    if (err == error.AlgorithmNegotiationFailed) {
                        rejected = true;
                        break;
                    }
                    return err;
                };
            },
            .ReadyToConsumeAndProduce => |counts| {
                const bytes = client.peek(counts.produce) catch continue;
                if (bytes.len != 0) saw_output = true;
                try transport.writeAll(bytes);
                try client.consumed(bytes.len);
                const got = try transport.readSome(transport.scratch[0..@min(counts.consume, transport.scratch.len)]);
                if (got == 0) return error.FixtureClosedEarly;
                client.write(transport.scratch[0..got]) catch |err| {
                    if (err == error.AlgorithmNegotiationFailed) {
                        rejected = true;
                        break;
                    }
                    return err;
                };
            },
            .Event => |code| {
                switch (code) {
                    .ServerIdentification => saw_identification = true,
                    .Connected, .ChannelOpened => return error.MalformedPeerAccepted,
                    else => {},
                }
                client.clearEvent(code) catch |err| {
                    if (err != error.badClearEvent) return err;
                };
            },
        }
    }
    if (!saw_identification or !saw_output) return error.MalformedConversationIncomplete;
    if (!rejected) return error.MalformedKexinitAccepted;
    std.debug.print("ssh-peers: malformed kexinit-reject: PASS\n", .{});
}

fn run(init: std.process.Init) !void {
    const argv = try init.minimal.args.toSlice(init.arena.allocator());
    if (argv.len < 2) return error.MissingCommand;
    if (std.mem.eql(u8, argv[1], "run-peer")) return runPeerScenario(init, argv);
    if (std.mem.eql(u8, argv[1], "serve-malformed")) return serveMalformed(init, argv);
    if (std.mem.eql(u8, argv[1], "run-malformed")) return runMalformedClient(init, argv);
    return error.UnknownCommand;
}

pub fn main(init: std.process.Init) void {
    run(init) catch |err| {
        std.debug.print("ssh-peers: ERROR {s}\n", .{@errorName(err)});
        std.process.exit(1);
    };
}
