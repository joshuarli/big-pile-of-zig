//! A narrow, client-only TLS 1.2 handshake over the native backend.
//!
//! ECDHE with an AEAD suite, the extended master secret required, no
//! renegotiation and no static RSA key exchange. Sans-I/O: the caller feeds
//! whole records and writes the records this engine returns. RFC 5246,
//! RFC 5289, RFC 5746, RFC 7627, RFC 8422, RFC 9846.
const std = @import("std");
const testing = std.testing;

const Certificate = @import("../CertificateParser.zig");
const backend = @import("crypto");
const certificate = @import("../certificate.zig");
const kex = @import("../kex.zig");
const p256 = @import("../ec_kex.zig").p256;
const p384 = @import("../ec_kex.zig").p384;
const prf = @import("prf.zig");
const suite_mod = @import("suite.zig");
const wire = @import("../wire.zig");
const x25519 = @import("../x25519.zig");

const SignatureScheme = @import("../signature_scheme.zig").SignatureScheme;
const Suite = suite_mod.Suite;
const Reader = wire.Reader;
const Writer = wire.Writer;

pub const max_handshake_len = 32 * 1024;
pub const max_record_len = 16 * 1024;
pub const max_out_len = 5 + 8 + max_record_len + 16;

const record_handshake: u8 = 22;
const record_ccs: u8 = 20;
const record_alert: u8 = 21;
const record_app_data: u8 = 23;
const version_1_2: u16 = 0x0303;

const ext_server_name: u16 = 0x0000;
const ext_supported_groups: u16 = 0x000a;
const ext_ec_point_formats: u16 = 0x000b;
const ext_signature_algorithms: u16 = 0x000d;
const ext_alpn: u16 = 0x0010;
const ext_ems: u16 = 0x0017;
const ext_renegotiation_info: u16 = 0xff01;

const hs_hello_request: u8 = 0;
const hs_client_hello: u8 = 1;
const hs_server_hello: u8 = 2;
const hs_certificate: u8 = 11;
const hs_server_key_exchange: u8 = 12;
const hs_server_hello_done: u8 = 14;
const hs_client_key_exchange: u8 = 16;
const hs_finished: u8 = 20;

const alert_warning: u8 = 1;
const alert_close_notify: u8 = 0;
const alert_no_renegotiation: u8 = 100;

const master_secret_len = 48;
const verify_data_len = 12;

pub const Config = struct {
    host_name: []const u8,
    client_random: [32]u8,
    root_ca: ?*const Certificate.Bundle = null,
    now_sec: i64 = 0,
    alpn_protocols: []const []const u8 = &.{},
    /// Test and demo escape hatch. Never set this for a production peer.
    insecure_no_chain_anchor: bool = false,
    explicit_anchors: bool = false,
    admission: ?certificate.Admission = null,
};

pub const Error = error{
    BufferTooShort,
    UnexpectedRecord,
    UnexpectedMessage,
    DecodeError,
    IllegalParameter,
    ProtocolVersion,
    HandshakeFailure,
    BadRecordMac,
    ExtendedMasterSecretRequired,
    RenegotiationRefused,
    PeerAlert,
    ConnectionClosed,
    UnsupportedExtension,
    InternalError,
    NoSpaceLeft,
    UnexpectedEof,
} || certificate.ParseError || certificate.VerifyError || backend.aead.Error ||
    x25519.Error || p256.Error || p384.Error;

pub const Event = union(enum) {
    none,
    /// Records to write to the transport, in order, as one byte stream.
    write: []const u8,
    connected,
    application_data: []const u8,
    /// The peer sent an alert; the byte is its description.
    alert: u8,
    closed,
};

const State = enum {
    start,
    wait_server_hello,
    wait_certificate,
    wait_server_key_exchange,
    wait_server_hello_done,
    wait_ccs,
    wait_server_finished,
    connected,
    /// Our close_notify was sent; the peer's authenticated close_notify is
    /// still required before the exchange counts as closed.
    wait_peer_close,
    /// The peer's close_notify authenticated; ours is still required.
    wait_our_close,
    renegotiation_refused,
    closed,
};

const Transcript = union(suite_mod.Hash) {
    sha256: suite_mod.HashType(.sha256),
    sha384: suite_mod.HashType(.sha384),

    fn init(hash: suite_mod.Hash) Transcript {
        return switch (hash) {
            .sha256 => .{ .sha256 = suite_mod.HashType(.sha256).init(.{}) },
            .sha384 => .{ .sha384 = suite_mod.HashType(.sha384).init(.{}) },
        };
    }

    fn update(self: *Transcript, bytes: []const u8) void {
        switch (self.*) {
            inline else => |*h| h.update(bytes),
        }
    }

    /// peeking leaves the running prefix intact, so one prefix can feed both
    /// the EMS session hash and the Finished label. RFC 5246 §7.4.9.
    fn digest(self: *const Transcript, scratch: *[48]u8) []const u8 {
        switch (self.*) {
            .sha256 => |h| {
                const d = h.peek();
                @memcpy(scratch[0..d.len], &d);
                return scratch[0..d.len];
            },
            .sha384 => |h| {
                const d = h.peek();
                @memcpy(scratch[0..d.len], &d);
                return scratch[0..d.len];
            },
        }
    }
};

const NonceLayout = enum {
    /// RFC 5246 §6.3: fixed IV || explicit sequence number on the wire.
    explicit,
    /// RFC 7905 §2: fixed IV XOR (four zero bytes || sequence number).
    implicit,

    fn fromSuite(selected: Suite) NonceLayout {
        return switch (selected.aeadAlgorithm()) {
            .aes_128_gcm, .aes_256_gcm => .explicit,
            .chacha20_poly1305 => .implicit,
        };
    }
};

const Direction = struct {
    ctx: backend.aead.Context,
    /// Twelve bytes are always stored; `iv_len` says how many came from the
    /// key block. An implicit nonce XORs the sequence into all twelve.
    fixed_iv: [12]u8,
    iv_len: usize,
    layout: NonceLayout,
    seq: u64 = 0,

    fn deinit(self: *Direction) void {
        backend.aead.deinit(&self.ctx);
        std.crypto.secureZero(u8, &self.fixed_iv);
        self.* = undefined;
    }

    fn explicitLen(self: *const Direction) usize {
        return switch (self.layout) {
            .explicit => 8,
            .implicit => 0,
        };
    }

    fn buildNonce(self: *const Direction, wire_nonce: []const u8) [12]u8 {
        var nonce: [12]u8 = @splat(0);
        @memcpy(nonce[0..self.iv_len], self.fixed_iv[0..self.iv_len]);
        switch (self.layout) {
            .explicit => {
                std.debug.assert(wire_nonce.len == 8);
                @memcpy(nonce[self.iv_len..], wire_nonce);
            },
            .implicit => {
                std.debug.assert(wire_nonce.len == 0);
                var seq: [8]u8 = undefined;
                std.mem.writeInt(u64, &seq, self.seq, .big);
                for (seq, 0..) |byte, i| nonce[4 + i] ^= byte;
            },
        }
        return nonce;
    }
};

const Share = struct {
    bytes: [97]u8 = undefined,
    len: usize = 0,
};

pub const Client = struct {
    pub const max_out_len = @import("Client.zig").max_out_len;

    cfg: Config,
    state: State = .start,
    transcript: Transcript = undefined,
    handshake: [max_handshake_len]u8 = undefined,
    handshake_len: usize = 0,
    first_flight: [max_record_len]u8 = undefined,
    first_flight_len: usize = 0,
    certificate_msg: [max_handshake_len + 64]u8 = undefined,
    leaf_pub_key: [1024]u8 = undefined,
    leaf_pub_key_len: usize = 0,
    server_random: [32]u8 = undefined,
    suite: ?Suite = null,
    ems: bool = false,
    alpn: [256]u8 = undefined,
    alpn_len: usize = 0,
    premaster: [master_secret_len]u8 = @splat(0),
    master: [master_secret_len]u8 = @splat(0),
    /// The largest key block is ChaCha20-Poly1305's 88 bytes; each suite
    /// consumes only `Suite.keyBlockLen()` of it.
    key_block: [2 * 32 + 2 * 12]u8 = @splat(0),
    write_key: Direction = undefined,
    read_key: Direction = undefined,
    directions_ready: bool = false,
    last_peer_alert: u8 = 0,
    client_share: Share = .{},

    pub fn init(cfg: Config) Client {
        return .{ .cfg = cfg, .transcript = Transcript.init(.sha256) };
    }

    pub fn deinit(self: *Client) void {
        if (self.directions_ready) {
            self.write_key.deinit();
            self.read_key.deinit();
        }
        std.crypto.secureZero(u8, &self.premaster);
        std.crypto.secureZero(u8, &self.master);
        std.crypto.secureZero(u8, &self.key_block);
        std.crypto.secureZero(u8, &self.client_share.bytes);
        self.* = undefined;
    }

    pub fn isConnected(self: *const Client) bool {
        return self.state == .connected;
    }

    pub fn selectedAlpnProtocol(self: *const Client) ?[]const u8 {
        if (self.alpn_len == 0) return null;
        return self.alpn[0..self.alpn_len];
    }

    pub fn lastAlert(self: *const Client) u8 {
        return self.last_peer_alert;
    }

    /// Encrypt one application-data record under the negotiated write keys.
    pub fn sendApplicationData(self: *Client, plaintext: []const u8, out: []u8) Error![]const u8 {
        if (!self.isConnected()) return error.UnexpectedMessage;
        if (plaintext.len > max_record_len) return error.BufferTooShort;
        return sealRecord(&self.write_key, record_app_data, plaintext, out);
    }

    /// Send an authenticated close_notify (RFC 5246 §7.2.1). The exchange is
    /// closed only after both directions have sent and authenticated one.
    /// The returned record borrows `out` until the caller reuses that buffer.
    pub fn sendCloseNotify(self: *Client, out: []u8) Error![]const u8 {
        const next: State = switch (self.state) {
            .connected => .wait_peer_close,
            .wait_our_close => .closed,
            else => return error.UnexpectedMessage,
        };
        const record = try sealRecord(
            &self.write_key,
            record_alert,
            &.{ alert_warning, alert_close_notify },
            out,
        );
        self.state = next;
        return record;
    }

    /// The first flight: a complete plaintext ClientHello record.
    pub fn start(self: *Client, out: []u8) Error![]const u8 {
        if (self.state != .start) return error.UnexpectedMessage;
        var msg: [2048]u8 = undefined;
        var w: Writer = .init(&msg);
        try buildClientHello(&w, self.cfg);
        const hello = w.buffered();
        const record = try plainRecord(record_handshake, hello, out);
        try self.startOffered(hello);
        return record;
    }

    /// Retain the exact handshake bytes sent in a joint TLS 1.3/1.2 offer.
    pub fn startOffered(self: *Client, hello: []const u8) Error!void {
        if (self.state != .start) return error.UnexpectedMessage;
        if (hello.len > self.first_flight.len) return error.BufferTooShort;
        @memcpy(self.first_flight[0..hello.len], hello);
        self.first_flight_len = hello.len;
        self.state = .wait_server_hello;
    }

    /// Feed one whole TLS record; a handshake message may span records.
    /// Once protection is active every record is authenticated and decrypted
    /// before its content type or payload is interpreted (RFC 5246 §6.2.3.3).
    pub fn handleRecord(self: *Client, record: []const u8, out: []u8) Error!Event {
        if (record.len < 5) return error.UnexpectedRecord;
        if (record[1] != 0x03 or (record[2] != 0x01 and record[2] != 0x03))
            return error.ProtocolVersion;
        const body_len = (@as(usize, record[3]) << 8) | record[4];
        if (record.len != 5 + body_len) return error.UnexpectedRecord;
        if (body_len > max_record_len + 64) return error.UnexpectedRecord;

        switch (self.state) {
            .renegotiation_refused => return error.RenegotiationRefused,
            .closed => return error.ConnectionClosed,
            else => {},
        }

        var body = record[5..];
        if (self.readProtected()) {
            body = try decryptRecord(&self.read_key, record[0], body, out);
        }

        switch (self.state) {
            .connected, .wait_peer_close, .wait_our_close =>
                return self.handleConnected(record[0], body, out),
            else => {},
        }

        switch (record[0]) {
            record_ccs => {
                if (self.state != .wait_ccs or !self.directions_ready)
                    return error.UnexpectedRecord;
                if (body.len != 1 or body[0] != 1) return error.UnexpectedRecord;
                // The read keys are already installed; CCS only switches the
                // state, so no AEAD context is copied.
                self.state = .wait_server_finished;
                return .none;
            },
            record_alert => return self.peerAlert(body),
            record_handshake => return self.handleHandshake(body, out),
            else => return error.UnexpectedRecord,
        }
    }

    fn readProtected(self: *const Client) bool {
        return switch (self.state) {
            .wait_server_finished, .connected, .wait_peer_close, .wait_our_close => true,
            else => false,
        };
    }

    /// After the handshake only application data and alerts are expected. A
    /// protected HelloRequest or ServerHello is a renegotiation attempt and
    /// gets a protected `no_renegotiation` alert instead of a new handshake.
    fn handleConnected(self: *Client, content_type: u8, body: []const u8, out: []u8) Error!Event {
        switch (content_type) {
            record_app_data => {
                if (!self.isConnected() or !self.directions_ready) return error.UnexpectedMessage;
                return .{ .application_data = body };
            },
            record_alert => return self.peerAlert(body),
            record_handshake => {
                if (body.len >= 4 and (body[0] == hs_hello_request or body[0] == hs_server_hello))
                    return self.refuseRenegotiation(out);
                return error.UnexpectedMessage;
            },
            else => return error.UnexpectedRecord,
        }
    }

    fn peerAlert(self: *Client, body: []const u8) Error!Event {
        if (body.len < 2) return error.UnexpectedRecord;
        self.last_peer_alert = body[1];
        if (body[0] == alert_warning and body[1] == alert_close_notify) {
            // The peer's close_notify is only known to be authentic after
            // decryptRecord verified its tag and advanced the sequence.
            self.state = switch (self.state) {
                .wait_peer_close => .closed,
                .connected => .wait_our_close,
                else => .closed,
            };
            return .closed;
        }
        self.state = .closed;
        return .{ .alert = body[1] };
    }

    fn refuseRenegotiation(self: *Client, out: []u8) Error!Event {
        const alert = if (self.state == .connected and self.directions_ready)
            try sealRecord(
                &self.write_key,
                record_alert,
                &.{ alert_warning, alert_no_renegotiation },
                out,
            )
        else
            try plainRecord(record_alert, &.{ alert_warning, alert_no_renegotiation }, out);
        self.state = .renegotiation_refused;
        return .{ .write = alert };
    }

    fn handleHandshake(self: *Client, body: []const u8, out: []u8) Error!Event {
        if (self.handshake_len + body.len > self.handshake.len) return error.BufferTooShort;
        @memcpy(self.handshake[self.handshake_len..][0..body.len], body);
        self.handshake_len += body.len;

        var consumed: usize = 0;
        while (self.handshake_len - consumed >= 4) {
            const header = self.handshake[consumed..][0..4];
            const len = (@as(usize, header[1]) << 16) | (@as(usize, header[2]) << 8) | header[3];
            if (self.handshake_len - consumed < 4 + len) break;
            const msg = self.handshake[consumed..][0 .. 4 + len];
            const event = try self.processMessage(msg, out);
            consumed += msg.len;
            if (event != .none) {
                self.compactHandshake(consumed);
                return event;
            }
        }
        self.compactHandshake(consumed);
        return .none;
    }

    fn compactHandshake(self: *Client, consumed: usize) void {
        if (consumed == 0) return;
        const remaining = self.handshake_len - consumed;
        std.mem.copyForwards(u8, self.handshake[0..remaining], self.handshake[consumed..self.handshake_len]);
        self.handshake_len = remaining;
    }

    fn processMessage(self: *Client, msg: []const u8, out: []u8) Error!Event {
        switch (self.state) {
            .wait_server_hello => {
                if (msg[0] != hs_server_hello) return error.UnexpectedMessage;
                try self.processServerHello(msg[4..]);
                self.transcript.update(msg);
                self.state = .wait_certificate;
                return .none;
            },
            .wait_certificate => {
                if (msg[0] != hs_certificate) return error.UnexpectedMessage;
                try self.processCertificate(msg[4..]);
                self.transcript.update(msg);
                self.state = .wait_server_key_exchange;
                return .none;
            },
            .wait_server_key_exchange => {
                if (msg[0] != hs_server_key_exchange) return error.UnexpectedMessage;
                try self.processServerKeyExchange(msg[4..]);
                self.transcript.update(msg);
                self.state = .wait_server_hello_done;
                return .none;
            },
            .wait_server_hello_done => {
                if (msg[0] != hs_server_hello_done or msg.len != 4) return error.UnexpectedMessage;
                self.transcript.update(msg);
                return try self.finishClientFlight(out);
            },
            .wait_server_finished => {
                if (msg[0] != hs_finished or msg.len != 4 + verify_data_len)
                    return error.DecodeError;
                try self.verifyFinished(msg[4..], "server finished");
                self.transcript.update(msg);
                self.state = .connected;
                return .connected;
            },
            else => return error.UnexpectedMessage,
        }
    }

    fn processServerHello(self: *Client, body: []const u8) Error!void {
        var r: Reader = .init(body);
        if (try r.read(u16) != version_1_2) return error.ProtocolVersion;
        const random = try r.readSlice(32);
        @memcpy(&self.server_random, random);
        if (std.mem.eql(u8, random[24..], "DOWNGRD\x01") or
            std.mem.eql(u8, random[24..], "DOWNGRD\x00")) return error.ProtocolVersion;
        _ = try r.readSlice(try r.read(u8)); // session_id; no resumption
        const value = try r.read(u16);
        const selected = Suite.fromWire(value) orelse return error.IllegalParameter;
        if (std.mem.indexOfScalar(Suite, &suite_mod.offered, selected) == null)
            return error.IllegalParameter;
        if (try r.read(u8) != 0) return error.IllegalParameter;

        var seen: [16]u16 = undefined;
        var seen_len: usize = 0;
        var ems = false;
        var alpn: ?[]const u8 = null;
        const extensions = if (r.remaining().len == 0) &[_]u8{} else try r.readSlice(try r.read(u16));
        if (r.remaining().len != 0) return error.DecodeError;
        var e: Reader = .init(extensions);
        while (e.remaining().len != 0) {
            const kind = try e.read(u16);
            for (seen[0..seen_len]) |previous| if (previous == kind) return error.DecodeError;
            if (seen_len == seen.len) return error.DecodeError;
            seen[seen_len] = kind;
            seen_len += 1;
            const data = try e.readSlice(try e.read(u16));
            switch (kind) {
                ext_ems => {
                    if (data.len != 0) return error.IllegalParameter;
                    ems = true;
                },
                ext_renegotiation_info => {
                    if (data.len != 1 or data[0] != 0) return error.HandshakeFailure;
                },
                ext_ec_point_formats => {
                    var formats: Reader = .init(data);
                    const list = try formats.readSlice(try formats.read(u8));
                    if (std.mem.indexOfScalar(u8, list, 0) == null) return error.IllegalParameter;
                },
                ext_alpn => alpn = try selectAlpn(data, self.cfg.alpn_protocols),
                ext_supported_groups, ext_server_name => {},
                else => return error.UnsupportedExtension,
            }
        }
        // RFC 7627 §3 — a server that omits EMS must be refused rather than
        // let the handshake fall back to the weaker master-secret derivation.
        if (!ems) return error.ExtendedMasterSecretRequired;
        if (alpn) |chosen| {
            if (chosen.len > self.alpn.len) return error.BufferTooShort;
            @memcpy(self.alpn[0..chosen.len], chosen);
            self.alpn_len = chosen.len;
        }
        self.suite = selected;
        self.ems = true;
        // The hash is only known after ServerHello. Replay the ClientHello
        // into the suite's transcript before the ServerHello is absorbed.
        self.transcript = Transcript.init(selected.hash());
        self.transcript.update(self.first_flight[0..self.first_flight_len]);
    }

    fn processCertificate(self: *Client, body: []const u8) Error!void {
        // RFC 5246 §7.4.2 has no request_context and no per-certificate
        // extensions. Reframe the chain for the shared verifier: the DER
        // bytes are borrowed, only the framing is rewritten.
        var list: Reader = .init(body);
        const list_len = try list.read(u24);
        if (list_len == 0 or list_len > body.len - 3) return error.DecodeError;
        const entries_bytes = try list.readSlice(list_len);
        if (list.remaining().len != 0) return error.DecodeError;

        var entries: Reader = .init(entries_bytes);
        var w: Writer = .init(&self.certificate_msg);
        try w.append(u8, hs_certificate);
        try w.append(u24, 0);
        try w.append(u8, 0);
        try w.append(u24, list_len);
        var first = true;
        while (entries.remaining().len != 0) {
            const der = try entries.readSlice(try entries.read(u24));
            try w.append(u24, @intCast(der.len));
            try w.appendSlice(der);
            try w.append(u16, 0);
            if (first) {
                const cert: Certificate = .{ .buffer = der, .index = 0 };
                const parsed = try Certificate.parse(cert);
                const key = parsed.pubKey();
                if (key.len > self.leaf_pub_key.len) return error.BufferTooShort;
                @memcpy(self.leaf_pub_key[0..key.len], key);
                self.leaf_pub_key_len = key.len;
                try checkLeafKey(parsed, self.suite.?);
                first = false;
            }
        }
        if (first) return error.DecodeError;
        // The TLS 1.3 list length counts each certificate's two extension
        // bytes; the TLS 1.2 one does not.
        std.mem.writeInt(u24, w.buffer[5..8], @intCast(w.end - 8), .big);
        std.mem.writeInt(u24, w.buffer[1..4], @intCast(w.end - 4), .big);

        var policy: certificate.Policy = .init;
        policy.bundle = self.cfg.root_ca;
        policy.explicit_anchors = self.cfg.explicit_anchors;
        policy.admission = self.cfg.admission;
        policy.insecure_no_chain_anchor = self.cfg.insecure_no_chain_anchor;
        policy.now_sec = self.cfg.now_sec;
        policy.host_name = if (self.cfg.host_name.len == 0) null else self.cfg.host_name;
        _ = try certificate.parse(w.buffered(), policy);
    }

    fn processServerKeyExchange(self: *Client, body: []const u8) Error!void {
        var r: Reader = .init(body);
        if (try r.read(u8) != 3) return error.IllegalParameter; // named_curve
        const group: kex.NamedGroup = @enumFromInt(try r.read(u16));
        if (group != .x25519 and group != .secp256r1 and group != .secp384r1)
            return error.IllegalParameter;
        const point = try r.readSlice(try r.read(u8));
        if (point.len == 0) return error.DecodeError;
        const params_end = r.end;
        const scheme: SignatureScheme = @enumFromInt(try r.read(u16));
        const sig = try r.readSlice(try r.read(u16));
        if (r.remaining().len != 0) return error.DecodeError;

        try checkScheme(scheme, self.suite.?);
        var signed: [32 + 32 + 256]u8 = undefined;
        if (64 + params_end > signed.len) return error.BufferTooShort;
        @memcpy(signed[0..32], &self.cfg.client_random);
        @memcpy(signed[32..64], &self.server_random);
        @memcpy(signed[64..][0..params_end], body[0..params_end]);
        try certificate.verifyTls12Signature(
            scheme,
            self.leaf_pub_key[0..self.leaf_pub_key_len],
            signed[0 .. 64 + params_end],
            sig,
        );

        var secret32: [32]u8 = undefined;
        defer std.crypto.secureZero(u8, &secret32);
        switch (group) {
            .x25519 => {
                var peer: [32]u8 = undefined;
                if (point.len != peer.len) return error.IllegalParameter;
                @memcpy(&peer, point);
                var ours = x25519.KeyPair.generate();
                defer ours.secureZero();
                @memcpy(self.client_share.bytes[0..32], &ours.public_key.data);
                self.client_share.len = 32;
                try x25519.sharedSecret(ours.secret_key, .{ .data = peer }, &secret32);
                @memcpy(self.premaster[0..32], &secret32);
            },
            .secp256r1 => {
                var peer: [65]u8 = undefined;
                if (point.len != peer.len) return error.IllegalParameter;
                @memcpy(&peer, point);
                var ours = try p256.KeyPair.generate();
                defer ours.secureZero();
                @memcpy(self.client_share.bytes[0..65], &ours.public_key.data);
                self.client_share.len = 65;
                try p256.sharedSecret(ours.secret_key, .{ .data = peer }, &secret32);
                @memcpy(self.premaster[0..32], &secret32);
            },
            .secp384r1 => {
                if (point.len != 97) return error.IllegalParameter;
                var ours = try p384.KeyPair.generate();
                defer ours.secureZero();
                @memcpy(self.client_share.bytes[0..97], &ours.public_key.data);
                self.client_share.len = 97;
                try p384.sharedSecret(ours.secret_key, .{ .data = point[0..97].* }, &self.premaster);
            },
            else => unreachable,
        }

        // The premaster stays here until ClientKeyExchange is in the
        // transcript: RFC 7627 §4 hashes through CKE for the master secret.
    }

    fn finishClientFlight(self: *Client, out: []u8) Error!Event {
        const selected = self.suite orelse return error.InternalError;
        var msg: [4 + 1 + 97]u8 = undefined;
        var mw: Writer = .init(&msg);
        try mw.append(u8, hs_client_key_exchange);
        try mw.append(u24, @intCast(1 + self.client_share.len));
        try mw.append(u8, @intCast(self.client_share.len));
        try mw.appendSlice(self.client_share.bytes[0..self.client_share.len]);
        const cke = mw.buffered();
        self.transcript.update(cke);

        std.debug.assert(self.ems);
        var hash_scratch: [48]u8 = undefined;
        defer std.crypto.secureZero(u8, &hash_scratch);
        const hash = self.transcript.digest(&hash_scratch);
        prf.derive(selected.hash(), &self.premaster, "extended master secret", hash, "", &self.master);
        std.crypto.secureZero(u8, &self.premaster);
        prf.derive(
            selected.hash(),
            &self.master,
            "key expansion",
            &self.server_random,
            &self.cfg.client_random,
            self.key_block[0..selected.keyBlockLen()],
        );

        var w: Writer = .init(out);
        try appendRecord(&w, null, record_handshake, cke);
        try appendRecord(&w, null, record_ccs, &.{1});

        const key_len = selected.keyLen();
        const iv_len = selected.fixedIvLen();
        const client_key = self.key_block[0..key_len];
        const server_key = self.key_block[key_len .. 2 * key_len];
        const client_iv = self.key_block[2 * key_len ..][0..iv_len];
        const server_iv = self.key_block[2 * key_len + iv_len ..][0..iv_len];
        var client_fixed: [12]u8 = @splat(0);
        defer std.crypto.secureZero(u8, &client_fixed);
        var server_fixed: [12]u8 = @splat(0);
        defer std.crypto.secureZero(u8, &server_fixed);
        @memcpy(client_fixed[0..iv_len], client_iv);
        @memcpy(server_fixed[0..iv_len], server_iv);
        const layout = NonceLayout.fromSuite(selected);
        var write_key_ready = false;
        var read_key_ready = false;
        errdefer {
            if (read_key_ready) self.read_key.deinit();
            if (write_key_ready) self.write_key.deinit();
            self.directions_ready = false;
        }
        self.write_key = .{
            .ctx = try backend.aead.init(selected.aeadAlgorithm(), client_key),
            .fixed_iv = client_fixed,
            .iv_len = iv_len,
            .layout = layout,
        };
        write_key_ready = true;
        self.read_key = .{
            .ctx = try backend.aead.init(selected.aeadAlgorithm(), server_key),
            .fixed_iv = server_fixed,
            .iv_len = iv_len,
            .layout = layout,
        };
        read_key_ready = true;
        self.directions_ready = true;
        std.crypto.secureZero(u8, self.key_block[0..selected.keyBlockLen()]);

        var finished: [4 + verify_data_len]u8 = undefined;
        finished[0] = hs_finished;
        std.mem.writeInt(u24, finished[1..4], verify_data_len, .big);
        prf.derive(selected.hash(), &self.master, "client finished", hash, "", finished[4..]);
        self.transcript.update(&finished);
        try appendRecord(&w, &self.write_key, record_handshake, &finished);

        self.state = .wait_ccs;
        return .{ .write = w.buffered() };
    }

    fn verifyFinished(self: *Client, body: []const u8, label: []const u8) Error!void {
        var hash_scratch: [48]u8 = undefined;
        defer std.crypto.secureZero(u8, &hash_scratch);
        const hash = self.transcript.digest(&hash_scratch);
        var expected: [verify_data_len]u8 = undefined;
        defer std.crypto.secureZero(u8, &expected);
        prf.derive(self.suite.?.hash(), &self.master, label, hash, "", &expected);
        if (!std.crypto.timing_safe.eql([verify_data_len]u8, expected, body[0..verify_data_len].*))
            return error.BadRecordMac;
    }
};

fn appendRecord(w: *Writer, dir: ?*Direction, content_type: u8, body: []const u8) Error!void {
    const free = w.unusedCapacitySlice();
    const record = if (dir) |d|
        try sealRecord(d, content_type, body, free)
    else
        try plainRecord(content_type, body, free);
    w.advanceAssumeCapacity(record.len);
}

fn plainRecord(content_type: u8, body: []const u8, out: []u8) Error![]const u8 {
    if (out.len < 5 + body.len) return error.BufferTooShort;
    out[0] = content_type;
    out[1] = 0x03;
    out[2] = 0x03;
    std.mem.writeInt(u16, out[3..5], @intCast(body.len), .big);
    @memcpy(out[5..][0..body.len], body);
    return out[0 .. 5 + body.len];
}

fn sealRecord(dir: *Direction, content_type: u8, plaintext: []const u8, out: []u8) Error![]const u8 {
    const explicit_len = dir.explicitLen();
    const body_len = explicit_len + plaintext.len + backend.aead.tag_len;
    if (out.len < 5 + body_len) return error.BufferTooShort;
    out[0] = content_type;
    out[1] = 0x03;
    out[2] = 0x03;
    std.mem.writeInt(u16, out[3..5], @intCast(body_len), .big);
    var seq: [8]u8 = undefined;
    std.mem.writeInt(u64, &seq, dir.seq, .big);
    if (explicit_len != 0) @memcpy(out[5..][0..explicit_len], &seq);
    const nonce = dir.buildNonce(if (explicit_len != 0) &seq else &.{});
    const ad = additionalData(content_type, &seq, plaintext.len);
    var tag: [backend.aead.tag_len]u8 = undefined;
    const cipher_at = 5 + explicit_len;
    try backend.aead.encrypt(
        &dir.ctx,
        out[cipher_at..][0..plaintext.len],
        &tag,
        plaintext,
        &ad,
        &nonce,
    );
    @memcpy(out[cipher_at + plaintext.len ..][0..tag.len], &tag);
    dir.seq += 1;
    return out[0 .. 5 + body_len];
}

fn decryptRecord(dir: *Direction, content_type: u8, record: []const u8, out: []u8) Error![]const u8 {
    const explicit_len = dir.explicitLen();
    if (record.len < explicit_len + backend.aead.tag_len) return error.DecodeError;
    const cipher_len = record.len - explicit_len - backend.aead.tag_len;
    if (out.len < cipher_len) return error.BufferTooShort;
    const nonce = dir.buildNonce(if (explicit_len != 0) record[0..explicit_len] else &.{});
    var seq: [8]u8 = undefined;
    std.mem.writeInt(u64, &seq, dir.seq, .big);
    const ad = additionalData(content_type, &seq, cipher_len);
    const tag: *const [backend.aead.tag_len]u8 = @ptrCast(record[explicit_len + cipher_len ..][0..backend.aead.tag_len]);
    backend.aead.decrypt(
        &dir.ctx,
        out[0..cipher_len],
        record[explicit_len..][0..cipher_len],
        tag,
        &ad,
        &nonce,
    ) catch return error.BadRecordMac;
    dir.seq += 1;
    return out[0..cipher_len];
}

fn additionalData(content_type: u8, seq: *const [8]u8, plaintext_len: usize) [13]u8 {
    var ad: [13]u8 = undefined;
    @memcpy(ad[0..8], seq);
    ad[8] = content_type;
    ad[9] = 0x03;
    ad[10] = 0x03;
    std.mem.writeInt(u16, ad[11..13], @intCast(plaintext_len), .big);
    return ad;
}

fn buildClientHello(w: *Writer, cfg: Config) Error!void {
    var body: [2048]u8 = undefined;
    var b: Writer = .init(&body);
    try b.append(u16, version_1_2);
    try b.appendSlice(&cfg.client_random);
    try b.append(u8, 0); // empty session_id: no resumption
    try b.append(u16, @intCast(2 * (suite_mod.offered.len + 1)));
    for (suite_mod.offered) |s| try b.append(u16, @intFromEnum(s));
    try b.append(u16, suite_mod.empty_renegotiation_info_scsv);
    try b.append(u8, 1);
    try b.append(u8, 0); // null compression only

    var extensions: [1024]u8 = undefined;
    var e: Writer = .init(&extensions);
    if (!Certificate.Parsed.isAddressLiteral(cfg.host_name)) {
        var sni: [512]u8 = undefined;
        var s: Writer = .init(&sni);
        try s.append(u16, @intCast(cfg.host_name.len + 3));
        try s.append(u8, 0);
        try s.append(u16, @intCast(cfg.host_name.len));
        try s.appendSlice(cfg.host_name);
        try writeExtension(&e, ext_server_name, s.buffered());
    }
    try writeExtension(&e, ext_supported_groups, &.{ 0, 6, 0, 29, 0, 23, 0, 24 });
    try writeExtension(&e, ext_ec_point_formats, &.{ 1, 0 });
    try writeExtension(&e, ext_signature_algorithms, &.{
        0, 12, 0x04, 0x03, 0x05, 0x03, 0x08, 0x04, 0x08, 0x05, 0x04, 0x01, 0x05, 0x01,
    });
    try writeExtension(&e, ext_ems, &.{});
    try writeExtension(&e, ext_renegotiation_info, &.{0});
    if (cfg.alpn_protocols.len != 0) {
        var alpn: [512]u8 = undefined;
        var a: Writer = .init(&alpn);
        var list_len: usize = 0;
        for (cfg.alpn_protocols) |protocol| list_len += 1 + protocol.len;
        try a.append(u16, @intCast(list_len));
        for (cfg.alpn_protocols) |protocol| {
            try a.append(u8, @intCast(protocol.len));
            try a.appendSlice(protocol);
        }
        try writeExtension(&e, ext_alpn, a.buffered());
    }
    try b.append(u16, @intCast(e.end));
    try b.appendSlice(e.buffered());

    try w.append(u8, hs_client_hello);
    try w.append(u24, @intCast(b.end));
    try w.appendSlice(b.buffered());
}

fn writeExtension(w: *Writer, kind: u16, data: []const u8) Error!void {
    try w.append(u16, kind);
    try w.append(u16, @intCast(data.len));
    try w.appendSlice(data);
}

fn selectAlpn(data: []const u8, offered_protocols: []const []const u8) Error![]const u8 {
    var r: Reader = .init(data);
    const names = try r.readSlice(try r.read(u16));
    if (r.remaining().len != 0) return error.DecodeError;
    var list: Reader = .init(names);
    var found: ?[]const u8 = null;
    while (list.remaining().len != 0) {
        const name = try list.readSlice(try list.read(u8));
        if (name.len == 0) return error.DecodeError;
        if (found == null) {
            for (offered_protocols) |candidate| {
                if (std.mem.eql(u8, candidate, name)) {
                    found = name;
                    break;
                }
            }
        }
    }
    return found orelse error.UnexpectedMessage;
}

fn checkLeafKey(parsed: Certificate.Parsed, selected: Suite) Error!void {
    switch (selected.authentication()) {
        .rsa => switch (parsed.pub_key_algo) {
            .rsaEncryption => {},
            else => return error.IllegalParameter,
        },
        .ecdsa => switch (parsed.pub_key_algo) {
            .X9_62_id_ecPublicKey => {},
            else => return error.IllegalParameter,
        },
    }
}

fn checkScheme(scheme: SignatureScheme, selected: Suite) Error!void {
    switch (selected.authentication()) {
        .rsa => switch (scheme) {
            .rsa_pkcs1_sha256, .rsa_pkcs1_sha384, .rsa_pss_rsae_sha256,
            .rsa_pss_rsae_sha384, .rsa_pss_rsae_sha512,
            => {},
            else => return error.IllegalParameter,
        },
        .ecdsa => switch (scheme) {
            .ecdsa_secp256r1_sha256, .ecdsa_secp384r1_sha384 => {},
            else => return error.IllegalParameter,
        },
    }
}

fn testDirection(selected: Suite, key: []const u8, iv: []const u8) Error!Direction {
    var fixed: [12]u8 = @splat(0);
    @memcpy(fixed[0..iv.len], iv);
    return .{
        .ctx = try backend.aead.init(selected.aeadAlgorithm(), key),
        .fixed_iv = fixed,
        .iv_len = iv.len,
        .layout = NonceLayout.fromSuite(selected),
    };
}

fn connectedClient(selected: Suite) Error!Client {
    var c: Client = .init(.{ .host_name = "localhost", .client_random = @splat(0x11) });
    const key: [32]u8 = @splat(0x5a);
    const iv: [12]u8 = @splat(0x73);
    c.suite = selected;
    c.state = .connected;
    c.directions_ready = true;
    c.write_key = try testDirection(selected, key[0..selected.keyLen()], iv[0..selected.fixedIvLen()]);
    c.read_key = try testDirection(selected, key[0..selected.keyLen()], iv[0..selected.fixedIvLen()]);
    return c;
}

fn seqBytes(seq: u64) [8]u8 {
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &bytes, seq, .big);
    return bytes;
}

// RFC 7905 §2 — the 12-byte IV is XORed with the left-padded sequence number,
// and no explicit nonce appears in the record. The ciphertext and tag are
// computed here with std.crypto, independently of the record protection code.
test "TLS 1.2 ChaCha record layout derives the nonce from the sequence" {
    const selected = Suite.ecdhe_ecdsa_with_chacha20_poly1305_sha256;
    const key: [32]u8 = @splat(0x9c);
    const iv: [12]u8 = @splat(0x35);
    var dir = try testDirection(selected, &key, &iv);
    defer dir.deinit();
    dir.seq = 0x0102030405060708;

    const plaintext = "protected";
    var out: [max_out_len]u8 = undefined;
    const record = try sealRecord(&dir, record_app_data, plaintext, &out);
    try testing.expectEqual(@as(usize, 5 + plaintext.len + 16), record.len);
    try testing.expectEqual(@as(u8, record_app_data), record[0]);

    const seq = seqBytes(dir.seq - 1);
    var padded: [12]u8 = @splat(0);
    @memcpy(padded[4..], &seq);
    var nonce: [12]u8 = undefined;
    for (iv, padded, 0..) |a, b, i| nonce[i] = a ^ b;
    const ad = additionalData(record_app_data, &seq, plaintext.len);
    var want_cipher: [plaintext.len]u8 = undefined;
    var want_tag: [16]u8 = undefined;
    std.crypto.aead.chacha_poly.ChaCha20Poly1305.encrypt(
        &want_cipher,
        &want_tag,
        plaintext,
        &ad,
        nonce,
        key,
    );
    try testing.expectEqualSlices(u8, &want_cipher, record[5..][0..plaintext.len]);
    try testing.expectEqualSlices(u8, &want_tag, record[5 + plaintext.len ..]);
    try testing.expectEqual(@as(u64, 0x0102030405060709), dir.seq);
}

// RFC 5246 §6.3 and RFC 5288 §3 — AES-GCM is the suite that does put the
// explicit sequence number in the record body, ahead of ciphertext and tag.
test "TLS 1.2 AES-GCM record layout carries an eight-byte explicit nonce" {
    const selected = Suite.ecdhe_ecdsa_with_aes_128_gcm_sha256;
    const key: [16]u8 = @splat(0x81);
    const iv: [4]u8 = @splat(0x2c);
    var dir = try testDirection(selected, &key, &iv);
    defer dir.deinit();
    dir.seq = 0x0102030405060708;

    const plaintext = "protected";
    var out: [max_out_len]u8 = undefined;
    const record = try sealRecord(&dir, record_app_data, plaintext, &out);
    try testing.expectEqual(@as(usize, 5 + 8 + plaintext.len + 16), record.len);
    try testing.expectEqualSlices(u8, &seqBytes(dir.seq - 1), record[5..13]);

    var nonce: [12]u8 = @splat(0);
    @memcpy(nonce[0..4], &iv);
    @memcpy(nonce[4..], record[5..13]);
    const seq = seqBytes(dir.seq - 1);
    const ad = additionalData(record_app_data, &seq, plaintext.len);
    var want_cipher: [plaintext.len]u8 = undefined;
    var want_tag: [16]u8 = undefined;
    std.crypto.aead.aes_gcm.Aes128Gcm.encrypt(&want_cipher, &want_tag, plaintext, &ad, nonce, key);
    try testing.expectEqualSlices(u8, &want_cipher, record[13..][0..plaintext.len]);
    try testing.expectEqualSlices(u8, &want_tag, record[13 + plaintext.len ..]);
}

// RFC 5246 §7.2.1 and §6.2.3.3 — close_notify is only a closure proof when its
// record authenticated and the read sequence advanced before dispatch.
test "TLS 1.2 authenticated close_notify closes the client" {
    var c = try connectedClient(Suite.ecdhe_ecdsa_with_chacha20_poly1305_sha256);
    defer c.deinit();
    var out: [max_out_len]u8 = undefined;
    var record_buf: [max_out_len]u8 = undefined;
    const alert = try sealRecord(
        &c.read_key,
        record_alert,
        &.{ alert_warning, alert_close_notify },
        &record_buf,
    );
    c.read_key.seq = 0; // the test sealed the peer record with the read key
    const event = try c.handleRecord(alert, &out);
    switch (event) {
        .closed => {},
        else => return error.ExpectedAuthenticatedClosure,
    }
    try testing.expectEqual(@as(u64, 1), c.read_key.seq);
    try testing.expectEqual(@as(u8, alert_close_notify), c.lastAlert());
    try testing.expect(!c.isConnected());
    _ = try c.sendCloseNotify(&out);
    try testing.expectError(error.ConnectionClosed, c.handleRecord(alert, &out));
}

// RFC 5246 §6.2.3.3 — a tampered protected alert must not reach semantic
// dispatch, must not set the alert state, and must not advance the sequence.
test "TLS 1.2 tampered protected alert is rejected before dispatch" {
    for ([_]bool{ false, true }) |tamper_header| {
        var c = try connectedClient(Suite.ecdhe_ecdsa_with_chacha20_poly1305_sha256);
        defer c.deinit();
        var out: [max_out_len]u8 = undefined;
        var record_buf: [max_out_len]u8 = undefined;
        const alert = try sealRecord(&c.read_key, record_alert, &.{ alert_warning, 100 }, &record_buf);
        c.read_key.seq = 0; // the test sealed the peer record with the read key
        var tampered: [max_out_len]u8 = undefined;
        @memcpy(tampered[0..alert.len], alert);
        if (tamper_header) {
            tampered[0] = record_app_data;
        } else {
            tampered[alert.len - 1] ^= 1;
        }
        try testing.expectError(error.BadRecordMac, c.handleRecord(tampered[0..alert.len], &out));
        try testing.expectEqual(@as(u64, 0), c.read_key.seq);
        try testing.expectEqual(@as(u8, 0), c.lastAlert());
        try testing.expect(c.isConnected());
    }
}

// RFC 5746 §4.4 and RFC 5246 §6.2.3.3 — a post-handshake HelloRequest is
// decrypted and authenticated first, and the refusal is itself protected.
test "TLS 1.2 protected renegotiation request gets a protected refusal" {
    const selected = Suite.ecdhe_ecdsa_with_chacha20_poly1305_sha256;
    var c = try connectedClient(selected);
    defer c.deinit();
    var out: [max_out_len]u8 = undefined;
    var record_buf: [max_out_len]u8 = undefined;
    const request = try sealRecord(
        &c.read_key,
        record_handshake,
        &.{ hs_hello_request, 0, 0, 0 },
        &record_buf,
    );
    c.read_key.seq = 0; // the test sealed the peer record with the read key
    const event = try c.handleRecord(request, &out);
    const refusal = switch (event) {
        .write => |bytes| bytes,
        else => return error.ExpectedRenegotiationRefusal,
    };
    try testing.expectEqual(@as(u8, record_alert), refusal[0]);
    try testing.expectEqual(@as(usize, 5 + 2 + 16), refusal.len);
    var plain_out: [max_out_len]u8 = undefined;
    var verifier = try testDirection(selected, &@as([32]u8, @splat(0x5a)), &@as([12]u8, @splat(0x73)));
    defer verifier.deinit();
    const plain = try decryptRecord(&verifier, record_alert, refusal[5..], &plain_out);
    try testing.expectEqualSlices(u8, &.{ alert_warning, alert_no_renegotiation }, plain);
    try testing.expectEqual(@as(u64, 1), c.write_key.seq);
    try testing.expectEqual(@as(u64, 1), c.read_key.seq);
    try testing.expectError(error.RenegotiationRefused, c.handleRecord(request, &out));

    var plaintext_peer = try connectedClient(selected);
    defer plaintext_peer.deinit();
    try testing.expectError(
        error.DecodeError,
        plaintext_peer.handleRecord(&.{ 22, 3, 3, 0, 4, 0, 0, 0, 0 }, &out),
    );
}

// RFC 5246 §6.2.3.3 — AES-GCM outbound alerts keep their explicit nonce.
test "TLS 1.2 outbound AES-GCM alert is sealed with an explicit nonce" {
    var c = try connectedClient(Suite.ecdhe_ecdsa_with_aes_128_gcm_sha256);
    defer c.deinit();
    var out: [max_out_len]u8 = undefined;
    const record = try c.sendCloseNotify(&out);
    try testing.expectEqual(@as(u8, record_alert), record[0]);
    try testing.expectEqual(@as(usize, 5 + 8 + 2 + 16), record.len);
    try testing.expectEqualSlices(u8, &seqBytes(0), record[5..13]);
    try testing.expectEqual(@as(u64, 1), c.write_key.seq);
}

// RFC 5246 §7.2.1 — our close_notify and the peer's authenticated reply are
// both required; stopping after the first record is not authenticated closure.
test "TLS 1.2 close_notify needs both authenticated directions" {
    var c = try connectedClient(Suite.ecdhe_ecdsa_with_chacha20_poly1305_sha256);
    defer c.deinit();
    var out: [max_out_len]u8 = undefined;
    const ours = try c.sendCloseNotify(&out);
    try testing.expectEqual(@as(usize, 5 + 2 + 16), ours.len);

    var record_buf: [max_out_len]u8 = undefined;
    const reply = try sealRecord(
        &c.read_key,
        record_alert,
        &.{ alert_warning, alert_close_notify },
        &record_buf,
    );
    c.read_key.seq = 0; // the test sealed the peer record with the read key
    switch (try c.handleRecord(reply, &out)) {
        .closed => {},
        else => return error.ExpectedAuthenticatedClosure,
    }
    try testing.expectEqual(@as(u64, 1), c.read_key.seq);
    try testing.expectError(error.UnexpectedMessage, c.sendApplicationData("late", &out));
}
