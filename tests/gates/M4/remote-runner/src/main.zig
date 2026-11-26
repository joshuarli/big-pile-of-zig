//! M4 gate: a remote runner built from exported packages.
//!
//! The client uses only the exported `ssh` and `zio` packages. A pinned
//! OpenSSH peer is started by the gate; strict host checks, key authentication,
//! client-initiated rekey, channel flow-control stalls and uncertain command
//! submission are exercised against that peer over a loopback socket. A
//! same-implementation rekey is kept as supplementary coverage after the
//! independent-peer case. The only line printed on success is the one gate.sh
//! asserts.

const std = @import("std");
const Io = std.Io;

const ssh = @import("ssh");
const zio = @import("zio");

pub const std_options: std.Options = .{ .log_level = .err };
pub const zio_options: zio.Options = .{ .scheduling = .pinned };

const success_line = "gate M4: PASS; strict host checks authentication rekey flow-control stalls and uncertain execution\n";

const max_steps = 60_000;
const deadline_ms: i64 = 90_000;
const connect_attempts: usize = 2000;
const scratch_len: usize = 64 * 1024;
const short_capture: usize = 64 * 1024;
const bulk_output: usize = 256 * 1024;
const bulk_command = "head -c 262144 /dev/zero";
const rekey_command = "head -c 163840 /dev/zero";
const small_window: u32 = 64 * 1024;
const stall_ms: i64 = 150;
const rekey_bytes: u64 = 64 * 1024;

const Scenario = enum {
    strict,
    host_key_reject,
    flow_control,
    uncertain,
    rekey,
};

const Config = struct {
    io: Io,
    allocator: std.mem.Allocator,
    host: []const u8,
    port: u16,
    username: []const u8,
    private_key: []const u8,
    host_blob: []const u8,
    scenario: Scenario,

    fn command(self: *const Config) []const u8 {
        return switch (self.scenario) {
            .flow_control => bulk_command,
            .rekey => rekey_command,
            .uncertain => "printf bpoz-72-uncertain",
            else => "true",
        };
    }

    fn captureLimit(self: *const Config) usize {
        return switch (self.scenario) {
            .flow_control => bulk_output,
            .rekey => bulk_output,
            else => short_capture,
        };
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

fn strictHostTrust(allocator: std.mem.Allocator, host: []const u8, port: u16, blob: []const u8) !void {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(blob, &digest, .{});
    var pin_buf: [43]u8 = undefined;
    const pin = std.base64.standard_no_pad.Encoder.encode(&pin_buf, &digest);
    var pin_text_buf: [64]u8 = undefined;
    const pin_text = try std.fmt.bufPrint(&pin_text_buf, "SHA256:{s}", .{pin});
    if ((try ssh.xsh_trust.parsePin(pin_text)).len != pin.len) return error.PinMismatch;
    const fingerprint: ssh.xsh_trust.Trust = .{ .fingerprint = pin };
    if (try fingerprint.decide(host, port, blob) != .trusted) return error.PinRefused;

    var endpoint_buf: [256]u8 = undefined;
    const endpoint = try ssh.xsh_trust.endpointName(&endpoint_buf, host, port);
    var encoded_buf: [4096]u8 = undefined;
    const encoded = std.base64.standard.Encoder.encode(&encoded_buf, blob);
    const known_hosts_text = try std.fmt.allocPrint(allocator, "{s} ssh-ed25519 {s}\n", .{ endpoint, encoded });
    defer allocator.free(known_hosts_text);
    const known_hosts: ssh.xsh_trust.Trust = .{ .known_hosts = try ssh.xsh_trust.KnownHosts.parse(known_hosts_text) };
    if (try known_hosts.decide(host, port, blob) != .trusted) return error.KnownHostsRefused;

    var wrong = try allocator.dupe(u8, blob);
    defer allocator.free(wrong);
    wrong[wrong.len - 1] ^= 1;
    if (try fingerprint.decide(host, port, wrong) != .changed) return error.ChangedKeyAccepted;
    if (try known_hosts.decide(host, port, wrong) != .changed) return error.ChangedKnownHostAccepted;
    const revoked_text = try std.fmt.allocPrint(allocator, "@revoked {s} ssh-ed25519 {s}\n", .{ endpoint, encoded });
    defer allocator.free(revoked_text);
    const revoked: ssh.xsh_trust.Trust = .{ .known_hosts = try ssh.xsh_trust.KnownHosts.parse(revoked_text) };
    if (try revoked.decide(host, port, blob) != .revoked) return error.RevokedKeyAccepted;
}

fn rejectChangedHostKey(allocator: std.mem.Allocator, host: []const u8, port: u16, raw: []const u8) !void {
    var wrong = try allocator.dupe(u8, raw);
    defer allocator.free(wrong);
    wrong[wrong.len - 1] ^= 1;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(wrong, &digest, .{});
    var pin_buf: [43]u8 = undefined;
    const pin = std.base64.standard_no_pad.Encoder.encode(&pin_buf, &digest);
    const trust: ssh.xsh_trust.Trust = .{ .fingerprint = pin };
    if (try trust.decide(host, port, raw) != .changed) return error.ChangedHostKeyAccepted;
}

const Driver = struct {
    config: *const Config,
    client: *ssh.SshzClient,
    transport: *Transport,
    scratch: [scratch_len]u8 = undefined,
    capture: ssh.exec.Capture,
    policy: ssh.exec.Session,
    connected: bool = false,
    host_key_checked: bool = false,
    auth_method_seen: bool = false,
    channel: ?u32 = null,
    submitted: bool = false,
    handed: bool = false,
    accepted: bool = false,
    closed: bool = false,
    exit_result: ?ssh.ChannelExitResult = null,
    end_reason: ?ssh.EndSessionReason = null,
    credited: usize = 0,
    stall_count: usize = 0,
    stall_started: ?i64 = null,
    stall_bytes: usize = 0,
    done: bool = false,

    fn init(config: *const Config, client: *ssh.SshzClient, transport: *Transport) Driver {
        return .{
            .config = config,
            .client = client,
            .transport = transport,
            .capture = ssh.exec.Capture.init(config.captureLimit()),
            .policy = ssh.exec.Session.init(config.allocator, config.captureLimit(), 2000),
        };
    }

    fn deinit(self: *Driver) void {
        self.policy.deinit();
        self.capture.deinit(self.config.allocator);
        self.* = undefined;
    }

    fn channelWindow(self: *Driver) !u32 {
        const channel = self.client.session.channel_table.findByLocalId(self.channel orelse return error.NoChannel) orelse
            return error.NoChannel;
        return channel.local_window;
    }

    fn grantCredit(self: *Driver) !void {
        const channel = self.client.session.channel_table.findByLocalId(self.channel orelse return) orelse return;
        if (channel.state == .Closed or channel.close_pending or channel.close_sent or channel.close_received) return;
        const count = self.capture.stream(.stdout).len - self.credited;
        if (count == 0) return;
        try self.client.channelReadConsumed(self.channel.?, count);
        self.credited += count;
    }

    fn noteRequest(self: *Driver) void {
        const channel = self.channel orelse return;
        const status = self.client.session.channelRequestStatus(channel) orelse return;
        if (status.kind != .exec) return;
        if (status.transmission == .HandedToTransport) self.handed = true;
        if (status.outcome == .Accepted) self.accepted = true;
    }

    fn flowControl(self: *Driver, now: i64) !void {
        if (self.config.scenario != .flow_control or self.channel == null or !self.submitted or self.closed) return;
        if (try self.channelWindow() != 0 or self.transport.readable()) return;
        const received = self.capture.stream(.stdout).len;
        if (self.stall_started == null or received != self.stall_bytes) {
            self.stall_started = now;
            self.stall_bytes = received;
            return;
        }
        if (now - self.stall_started.? < stall_ms) return;
        self.stall_count += 1;
        self.stall_started = null;
        try self.grantCredit();
    }

    fn onEvent(self: *Driver, code: anytype) !bool {
        const client = self.client;
        switch (code) {
            .ServerIdentification, .Banner => try client.clearEvent(code),
            .CheckHostKey => |info| {
                const raw = info.raw_key orelse return error.MissingHostKeyBlob;
                if (self.config.scenario == .host_key_reject) {
                    if (!std.mem.eql(u8, raw, self.config.host_blob)) return error.HostKeyMismatch;
                    try rejectChangedHostKey(self.config.allocator, self.config.host, self.config.port, raw);
                    try client.rejectHostKey();
                } else {
                    if (!std.mem.eql(u8, raw, self.config.host_blob)) return error.HostKeyMismatch;
                    self.host_key_checked = true;
                    try client.acceptHostKey();
                }
            },
            .GetPrivateKey => {
                try client.setPrivateKey(self.config.private_key);
                try client.clearEvent(code);
            },
            .GetKeyPassphrase, .GetAuthPassphrase, .KeyboardInteractive => {
                return error.UnsolicitedAuthenticationPrompt;
            },
            .AuthMethodStarted => |method| {
                if (std.mem.eql(u8, method.name(), "publickey")) self.auth_method_seen = true;
                try client.clearEvent(code);
            },
            .Connected => {
                self.connected = true;
                if (!client.session.user_authenticated) return error.NotAuthenticated;
                try client.clearEvent(code);
                switch (self.config.scenario) {
                    .strict => return true,
                    .host_key_reject => return error.HostKeyRejectConnected,
                    else => self.channel = try client.openSessionChannel(),
                }
            },
            .ChannelOpened => |id| {
                if (self.channel == null or self.channel.? != id) return error.UnexpectedChannel;
                try client.clearEvent(code);
                if (self.config.scenario == .uncertain) {
                    if (self.policy.begin(.{ .command = "printf bad\x00" })) |failure| {
                        if (failure.kind != error.Options or failure.certainty != .not_submitted)
                            return error.NotSubmittedAdmission;
                    } else return error.InvalidCommandAccepted;
                    if (self.policy.submissionCount() != 0) return error.LocalSubmission;
                    if (!self.policy.usable()) return error.PoisonedByLocalFailure;
                }
                if (self.policy.begin(.{ .command = self.config.command() })) |failure| return failure.kind;
                try client.sendChannelExecRequest(id, self.config.command(), true);
                self.policy.markFramed();
                self.submitted = true;
            },
            .ChannelOpenFailure => return error.ChannelOpenRejected,
            .RxData => |data| {
                try self.capture.append(self.config.allocator, .stdout, data.data);
                try client.clearEvent(code);
            },
            .RxExtendedData => |data| {
                try self.capture.append(self.config.allocator, .stderr, data.data);
                try client.clearEvent(code);
            },
            .ChannelEof => try client.clearEvent(code),
            .ChannelClosed => |id| {
                if (self.channel == null or self.channel.? != id) return error.UnexpectedChannel;
                self.exit_result = client.channelExitResult(id);
                self.closed = true;
                self.policy.noteTerminal(.{ .status = try self.exitStatus() });
                try client.clearEvent(code);
                return true;
            },
            .EndSession => |reason| {
                self.end_reason = reason;
                if (self.config.scenario == .host_key_reject) {
                    if (reason != .HostKeyRejected) return error.WrongEndSessionReason;
                    return true;
                }
                if (self.config.scenario == .uncertain) return true;
                return error.EarlyEndSession;
            },
            else => try client.clearEvent(code),
        }
        return false;
    }

    fn exitStatus(self: *const Driver) !u32 {
        return switch (self.exit_result orelse return error.ExitResultMissing) {
            .Status => |status| status,
            else => return error.ExitResultMissing,
        };
    }

    fn submittedHandoff(self: *const Driver) bool {
        const status = self.client.session.channelRequestStatus(self.channel orelse return false) orelse return false;
        return status.kind == .exec and status.transmission == .HandedToTransport;
    }

    fn drive(self: *Driver) !void {
        const started = Io.Clock.Timestamp.now(self.config.io, .awake);
        var steps: usize = 0;
        while (steps < max_steps and !self.done) : (steps += 1) {
            const elapsed = started.untilNow(self.config.io).raw.toMilliseconds();
            if (elapsed > deadline_ms) return error.ScenarioTimeout;
            if (self.config.scenario == .uncertain and self.submitted and self.submittedHandoff()) {
                self.transport.close();
                const failure = self.policy.noteFailure(error.Transport);
                if (failure.kind != error.Transport or failure.certainty != .submitted) return error.CertaintyMismatch;
                if (self.policy.usable() or self.policy.submissionCount() != 1) return error.SessionNotPoisoned;
                if (self.policy.begin(.{ .command = "printf bpoz-72-uncertain" })) |retry| {
                    if (retry.kind != error.Unusable or retry.certainty != .not_submitted) return error.ReplayAdmitted;
                } else return error.ReplayAdmitted;
                if (self.policy.submissionCount() != 1) return error.ReplayCountChanged;
                return;
            }
            const event = self.client.getNextEvent() catch {
                self.config.io.sleep(.fromMilliseconds(1), .awake) catch return error.SleepFailed;
                continue;
            };
            switch (event) {
                .ReadyToProduce => {
                    const bytes = self.client.peek(self.scratch.len) catch |err| switch (err) {
                        error.notProducing, error.cannotAcceptWrite => {
                            self.config.io.sleep(.fromMilliseconds(1), .awake) catch return error.SleepFailed;
                            try self.flowControl(elapsed);
                            continue;
                        },
                        else => return err,
                    };
                    try self.transport.writeAll(bytes);
                    try self.client.consumed(bytes.len);
                },
                .ReadyToConsume => |count| {
                    if (!self.transport.readable()) {
                        self.config.io.sleep(.fromMilliseconds(1), .awake) catch return error.SleepFailed;
                        try self.flowControl(elapsed);
                        continue;
                    }
                    const got = try self.transport.readSome(self.scratch[0..@min(count, self.scratch.len)]);
                    if (got == 0) return error.PeerClosedDuringScenario;
                    try self.client.write(self.scratch[0..got]);
                },
                .ReadyToConsumeAndProduce => |counts| {
                    const bytes = self.client.peek(counts.produce) catch |err| switch (err) {
                        error.notProducing, error.cannotAcceptWrite => {
                            self.config.io.sleep(.fromMilliseconds(1), .awake) catch return error.SleepFailed;
                            try self.flowControl(elapsed);
                            continue;
                        },
                        else => return err,
                    };
                    try self.transport.writeAll(bytes);
                    try self.client.consumed(bytes.len);
                    if (!self.transport.readable()) {
                        self.config.io.sleep(.fromMilliseconds(1), .awake) catch return error.SleepFailed;
                        try self.flowControl(elapsed);
                        continue;
                    }
                    const got = try self.transport.readSome(self.scratch[0..@min(counts.consume, self.scratch.len)]);
                    if (got == 0) return error.PeerClosedDuringScenario;
                    try self.client.write(self.scratch[0..got]);
                },
                .Event => |code| {
                    if (try self.onEvent(code)) self.done = true;
                },
            }
            self.noteRequest();
            if (self.config.scenario == .rekey and self.connected) try self.grantCredit();
            try self.flowControl(elapsed);
        }
        if (!self.done) return error.ScenarioStepBudgetExhausted;
    }

    fn verify(self: *const Driver) !void {
        switch (self.config.scenario) {
            .strict => {
                if (!self.connected or !self.host_key_checked or !self.auth_method_seen) return error.HandshakeIncomplete;
                if (!self.client.session.strict_kex) return error.StrictKexMissing;
                if (!self.client.session.selected_encryption_c2s.isAead()) return error.CipherNotAead;
                if (!self.client.session.selected_encryption_s2c.isAead()) return error.CipherNotAead;
                if (self.client.session.selected_hostkey_algorithm != .Ed25519) return error.WrongHostKeyAlgorithm;
                if (self.client.key_exchanges != 1) return error.WrongExchangeCount;
            },
            .host_key_reject => {
                if (self.connected) return error.HostKeyRejectConnected;
                if (self.client.session.auth_attempts_total != 0) return error.AuthAttemptedAfterReject;
                if (self.end_reason == null or self.end_reason.? != .HostKeyRejected) return error.WrongEndSessionReason;
            },
            .flow_control => {
                if (!self.connected or !self.closed or !self.submitted) return error.FlowSessionIncomplete;
                if (self.capture.stream(.stdout).len != bulk_output) return error.FlowOutputMismatch;
                if (try self.exitStatus() != 0) return error.FlowExitStatus;
                if (self.stall_count == 0) return error.NoFlowControlStall;
            },
            .uncertain => {
                if (!self.connected or !self.submitted) return error.UncertainSessionIncomplete;
            },
            .rekey => {
                if (!self.connected or !self.closed or !self.submitted or !self.handed or !self.accepted)
                    return error.RekeySessionIncomplete;
                if (!self.client.session.strict_kex) return error.StrictKexLostAtRekey;
                if (self.client.key_exchanges < 2) return error.KeyExchangeDidNotRepeat;
                const keys = self.client.keyLifetimeStatus();
                if (keys.outbound.epoch < 2 or keys.inbound.epoch < 2) return error.KeyEpochDidNotAdvance;
                const bound = self.client.session.hostkey_ks orelse return error.HostKeyNotBound;
                if (!std.mem.eql(u8, bound, self.config.host_blob)) return error.HostKeyChangedAtRekey;
                if (self.capture.stream(.stdout).len < rekey_bytes) return error.RekeyTrafficTooSmall;
                if (try self.exitStatus() != 0) return error.RekeyExitStatus;
            },
        }
    }

};

fn limitsFor(scenario: Scenario) ssh.ResourceLimits {
    var limits = ssh.ResourceLimits{};
    switch (scenario) {
        .flow_control => limits.initial_channel_window = small_window,
        .rekey => limits.key_lifetime.rekey_after_encrypted_bytes = rekey_bytes,
        else => {},
    }
    return limits;
}

fn runScenario(config: *const Config) !void {
    var transport: Transport = .{ .io = config.io, .stream = try connect(config.io, config.host, config.port) };
    defer transport.close();

    var prng = std.Random.DefaultPrng.init(4407 + @as(u64, @intFromEnum(config.scenario)));
    var client = try ssh.SshzClient.initWithLimits(prng.random(), config.username, config.allocator, limitsFor(config.scenario));
    defer client.deinit();
    try client.session.setAutoSessionEnabled(false);
    if (config.scenario == .flow_control or config.scenario == .rekey) {
        try client.session.setAutoChannelReadCreditEnabled(false);
    }

    var driver = Driver.init(config, &client, &transport);
    defer driver.deinit();
    driver.drive() catch |err| {
        std.debug.print(
            "gate M4: {s} {s} failed in state {s}, channel={?}, submitted={}, output={d}, exchanges={d}\n",
            .{
                @errorName(err),
                @tagName(config.scenario),
                @tagName(client.session.sessionState),
                driver.channel,
                driver.submitted,
                driver.capture.stream(.stdout).len,
                client.key_exchanges,
            },
        );
        return err;
    };
    try driver.verify();
}

// Supplementary only: the required rekey proof is the `.rekey` scenario
// against the pinned OpenSSH peer above. This in-process pair still covers
// both rekey directions, host-key rebinding and epoch boundaries without
// depending on a server configuration the gate does not expose.
const RekeyPeer = struct {
    io: Io,
    allocator: std.mem.Allocator,
    client: ssh.SshzClient,
    server: ssh.SshzServer,
    client_transport: Transport,
    server_transport: Transport,
    expected_blob: []u8,
    client_scratch: [scratch_len]u8 = undefined,
    server_scratch: [scratch_len]u8 = undefined,
    client_channel: ?u32 = null,
    client_connected: bool = false,
    server_connected: bool = false,
    host_key_checked: bool = false,
    auth_seen: bool = false,
    sent_bytes: usize = 0,
    received_bytes: usize = 0,

    fn init(allocator: std.mem.Allocator, io: Io, host_key_ascii: []const u8) !RekeyPeer {
        var key: ssh.openssh_key.PrivateKey = undefined;
        try ssh.openssh_key.parse(&key, allocator, host_key_ascii, null);
        const expected_blob = try allocator.dupe(u8, key.publicBlob());
        key.deinit();
        errdefer allocator.free(expected_blob);

        var limits = ssh.ResourceLimits{};
        limits.key_lifetime.rekey_after_encrypted_bytes = rekey_bytes;
        var client_prng = std.Random.DefaultPrng.init(29017);
        var server_prng = std.Random.DefaultPrng.init(71077);
        var client = try ssh.SshzClient.initWithLimits(client_prng.random(), "m4-gate", allocator, limits);
        errdefer client.deinit();
        try client.session.setTryNoneAuth(true);
        try client.session.setAutoSessionEnabled(false);
        var server = try ssh.SshzServer.initWithLimits(server_prng.random(), host_key_ascii, allocator, .{});
        errdefer server.deinit();

        const listen_address = try Io.net.IpAddress.parseLiteral("127.0.0.1:0");
        var listener = try listen_address.listen(io, .{ .mode = .stream, .reuse_address = true });
        defer listener.deinit(io);
        const client_stream = try connect(io, "127.0.0.1", listener.socket.address.getPort());
        const server_stream = try listener.accept(io);
        return .{
            .io = io,
            .allocator = allocator,
            .client = client,
            .server = server,
            .client_transport = .{ .io = io, .stream = client_stream },
            .server_transport = .{ .io = io, .stream = server_stream },
            .expected_blob = expected_blob,
        };
    }

    fn deinit(self: *RekeyPeer) void {
        self.client.deinit();
        self.server.deinit();
        self.client_transport.close();
        self.server_transport.close();
        self.allocator.free(self.expected_blob);
        self.* = undefined;
    }

    fn serviceClient(self: *RekeyPeer) !bool {
        const event = self.client.getNextEvent() catch |err| switch (err) {
            error.NotReady => return false,
            else => return err,
        };
        switch (event) {
            .ReadyToProduce => {
                const bytes = try self.client.peek(self.client_scratch.len);
                try self.client_transport.writeAll(bytes);
                try self.client.consumed(bytes.len);
            },
            .ReadyToConsume => |count| {
                if (!self.client_transport.readable()) {
                    self.io.sleep(.fromMilliseconds(1), .awake) catch return error.SleepFailed;
                    return false;
                }
                const got = try self.client_transport.readSome(self.client_scratch[0..@min(count, self.client_scratch.len)]);
                if (got == 0) return error.PeerClosedDuringRekey;
                try self.client.write(self.client_scratch[0..got]);
            },
            .ReadyToConsumeAndProduce => |counts| {
                const bytes = try self.client.peek(counts.produce);
                try self.client_transport.writeAll(bytes);
                try self.client.consumed(bytes.len);
                if (!self.client_transport.readable()) {
                    self.io.sleep(.fromMilliseconds(1), .awake) catch return error.SleepFailed;
                    return true;
                }
                const got = try self.client_transport.readSome(self.client_scratch[0..@min(counts.consume, self.client_scratch.len)]);
                if (got == 0) return error.PeerClosedDuringRekey;
                try self.client.write(self.client_scratch[0..got]);
            },
            .Event => |code| switch (code) {
                .CheckHostKey => |info| {
                    const raw = info.raw_key orelse return error.MissingHostKeyBlob;
                    if (!std.mem.eql(u8, raw, self.expected_blob)) return error.RekeyHostKeyMismatch;
                    self.host_key_checked = true;
                    try self.client.acceptHostKey();
                },
                .Connected => {
                    self.client_connected = true;
                    try self.client.clearEvent(code);
                    self.client_channel = try self.client.openSessionChannel();
                },
                .ChannelOpened => |channel| {
                    if (self.client_channel == null or self.client_channel.? != channel) return error.UnexpectedChannel;
                    try self.client.clearEvent(code);
                },
                else => try self.client.clearEvent(code),
            },
        }
        return true;
    }

    fn serviceServer(self: *RekeyPeer) !bool {
        const event = self.server.getNextEvent() catch |err| switch (err) {
            error.NotReady => return false,
            else => return err,
        };
        switch (event) {
            .ReadyToProduce => {
                const bytes = try self.server.peek(self.server_scratch.len);
                try self.server_transport.writeAll(bytes);
                try self.server.consumed(bytes.len);
            },
            .ReadyToConsume => |count| {
                if (!self.server_transport.readable()) {
                    self.io.sleep(.fromMilliseconds(1), .awake) catch return error.SleepFailed;
                    return false;
                }
                const got = try self.server_transport.readSome(self.server_scratch[0..@min(count, self.server_scratch.len)]);
                if (got == 0) return error.PeerClosedDuringRekey;
                try self.server.write(self.server_scratch[0..got]);
            },
            .ReadyToConsumeAndProduce => |counts| {
                const bytes = try self.server.peek(counts.produce);
                try self.server_transport.writeAll(bytes);
                try self.server.consumed(bytes.len);
                if (!self.server_transport.readable()) {
                    self.io.sleep(.fromMilliseconds(1), .awake) catch return error.SleepFailed;
                    return true;
                }
                const got = try self.server_transport.readSome(self.server_scratch[0..@min(counts.consume, self.server_scratch.len)]);
                if (got == 0) return error.PeerClosedDuringRekey;
                try self.server.write(self.server_scratch[0..got]);
            },
            .Event => |code| switch (code) {
                .UserAuth => {
                    self.auth_seen = true;
                    try self.server.grantAccess(true);
                    try self.server.clearEvent(code);
                },
                .Connected => {
                    self.server_connected = true;
                    try self.server.clearEvent(code);
                },
                .ChannelOpenRequest => |request| try self.server.acceptChannelOpen(request.channel),
                .RxData => |data| {
                    self.received_bytes += data.data.len;
                    try self.server.clearEvent(code);
                },
                else => try self.server.clearEvent(code),
            },
        }
        return true;
    }

    fn queueClientData(self: *RekeyPeer) !bool {
        const channel = self.client_channel orelse return false;
        const buffer = self.client.getChannelWriteBuffer(channel) catch |err| switch (err) {
            error.NotReady, error.cannotAcceptWrite => return false,
            else => return err,
        };
        if (buffer.len == 0) return false;
        const count = @min(buffer.len, 8192);
        for (buffer[0..count], 0..) |*byte, index| byte.* = @truncate(self.sent_bytes + index);
        self.client.channelWriteComplete(channel, count) catch |err| switch (err) {
            error.NotReady, error.cannotAcceptWrite => return false,
            else => return err,
        };
        self.sent_bytes += count;
        return true;
    }

    fn drive(self: *RekeyPeer) !void {
        var steps: usize = 0;
        while (steps < 200_000) : (steps += 1) {
            _ = try self.serviceClient();
            _ = try self.serviceServer();
            if (!self.client_connected or !self.server_connected or self.client_channel == null) continue;
            if (self.sent_bytes < 512 * 1024) _ = try self.queueClientData();
            const client_keys = self.client.keyLifetimeStatus();
            const server_keys = self.server.keyLifetimeStatus();
            if (client_keys.outbound.epoch >= 2 and client_keys.inbound.epoch >= 2 and
                server_keys.inbound.epoch >= 2 and @as(u64, @intCast(self.received_bytes)) >= rekey_bytes) break;
        }
        if (steps == 200_000) return error.RekeyStepBudgetExhausted;
    }

    fn verify(self: *const RekeyPeer) !void {
        if (!self.host_key_checked or !self.auth_seen) return error.RekeyHandshakeIncomplete;
        if (!self.client.session.strict_kex) return error.RekeyStrictKexLost;
        if (self.client.key_exchanges < 2) return error.RekeyNeverHappened;
        if (self.client.keyLifetimeStatus().outbound.epoch < 2) return error.RekeyEpochStalled;
        const bound = self.client.session.hostkey_ks orelse return error.HostKeyNotBound;
        if (!std.mem.eql(u8, bound, self.expected_blob)) return error.HostKeyChangedAtRekey;
        if (@as(u64, @intCast(self.received_bytes)) < rekey_bytes) return error.RekeyTrafficTooSmall;
    }
};

fn run(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const host = init.environ_map.get("BPOZ_M4_PEER_HOST") orelse return error.MissingPeerHost;
    const port_text = init.environ_map.get("BPOZ_M4_PEER_PORT") orelse return error.MissingPeerPort;
    const port = try std.fmt.parseInt(u16, port_text, 10);
    const username = init.environ_map.get("BPOZ_M4_USER") orelse return error.MissingUser;
    const key_path = init.environ_map.get("BPOZ_M4_KEY") orelse return error.MissingKey;
    const host_key_path = init.environ_map.get("BPOZ_M4_HOST_KEY") orelse return error.MissingHostKey;
    const private_key = try readFile(init.io, allocator, key_path);
    const host_blob = try hostKeyBlob(init.io, allocator, host_key_path);

    var runtime = try zio.Runtime.init(allocator, .{});
    defer runtime.deinit();
    const io = runtime.io();

    try strictHostTrust(allocator, host, port, host_blob);
    const scenarios = [_]Scenario{ .strict, .host_key_reject, .flow_control, .uncertain, .rekey };
    for (scenarios) |scenario| {
        const config: Config = .{
            .io = io,
            .allocator = allocator,
            .host = host,
            .port = port,
            .username = username,
            .private_key = private_key,
            .host_blob = host_blob,
            .scenario = scenario,
        };
        try runScenario(&config);
    }

    var rekey_peer = try RekeyPeer.init(allocator, io, private_key);
    defer rekey_peer.deinit();
    try rekey_peer.drive();
    try rekey_peer.verify();

    std.debug.print("{s}", .{success_line});
}

pub fn main(init: std.process.Init) void {
    run(init) catch |err| {
        std.debug.print("gate M4: ERROR {s}\n", .{@errorName(err)});
        std.process.exit(1);
    };
}
