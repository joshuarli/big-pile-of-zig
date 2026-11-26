//! XSH host-key trust: explicit `SHA256:` pins and strict `known_hosts`.
//!
//! Ported from `LilithSemi/zurl` `lib/zurl-ssh/knownhosts.zig` at
//! `05e334d0dce80cd3e7ce0ca0a8392b79f746da93`, with the pattern matcher,
//! endpoint naming, pin codec and constant-time comparison kept, and with
//! XSH's record admission applied: hashed names, `@cert-authority` lines,
//! unknown markers and malformed entries are refused before any connection.

const std = @import("std");

pub const max_file_bytes = 1024 * 1024;
pub const max_line_bytes = 8 * 1024;
pub const max_patterns = 64;
pub const max_wildcards = 16;
pub const max_key_bytes = 1024;
pub const default_port: u16 = 22;

pub const Decision = enum {
    trusted,
    revoked,
    changed,
    unknown,
};

pub const ParseError = error{
    FileTooLong,
    LineTooLong,
    HashedHost,
    CertificateAuthority,
    UnknownMarker,
    MissingHostField,
    MissingKeyType,
    MissingKey,
    EmptyHostPattern,
    TooManyPatterns,
    TooManyWildcards,
    MalformedBase64,
    KeyTooLong,
    MalformedKeyBlob,
    KeyTypeMismatch,
    InvalidFingerprint,
};

pub const LoadError = std.mem.Allocator.Error || ParseError || error{
    CannotRead,
    Canceled,
    NotRegularFile,
};

pub const JudgeError = ParseError || error{
    InvalidEndpoint,
    EndpointTooLong,
};

const Entry = struct {
    host_field: []const u8,
    blob_len: usize,
    revoked: bool,
};

const LineReader = struct {
    lines: std.mem.SplitIterator(u8, .scalar),

    fn init(text: []const u8) LineReader {
        return .{ .lines = std.mem.splitScalar(u8, text, '\n') };
    }

    fn next(self: *LineReader, storage: *[max_key_bytes]u8) ParseError!?Entry {
        while (self.lines.next()) |untrimmed| {
            const line = std.mem.trim(u8, untrimmed, " \t\r");
            if (line.len == 0 or line[0] == '#') continue;
            if (line.len > max_line_bytes) return error.LineTooLong;

            var fields = std.mem.tokenizeAny(u8, line, " \t");
            var first = fields.next() orelse return error.MissingHostField;
            var revoked = false;
            if (first[0] == '@') {
                if (std.mem.eql(u8, first, "@revoked")) {
                    revoked = true;
                } else if (std.mem.eql(u8, first, "@cert-authority")) {
                    return error.CertificateAuthority;
                } else {
                    return error.UnknownMarker;
                }
                first = fields.next() orelse return error.MissingHostField;
            }
            if (first[0] == '|') return error.HashedHost;

            const key_type = fields.next() orelse return error.MissingKeyType;
            const encoded = fields.next() orelse return error.MissingKey;

            const decoder = std.base64.standard.Decoder;
            const size = decoder.calcSizeForSlice(encoded) catch return error.MalformedBase64;
            if (size == 0) return error.MalformedBase64;
            if (size > storage.len) return error.KeyTooLong;
            decoder.decode(storage[0..size], encoded) catch return error.MalformedBase64;
            const declared = keyType(storage[0..size]) catch return error.MalformedKeyBlob;
            if (!std.mem.eql(u8, declared, key_type)) return error.KeyTypeMismatch;

            var patterns = std.mem.splitScalar(u8, first, ',');
            var seen: usize = 0;
            while (patterns.next()) |pattern| {
                seen += 1;
                if (seen > max_patterns) return error.TooManyPatterns;
                if (pattern.len == 0 or std.mem.eql(u8, pattern, "!")) {
                    return error.EmptyHostPattern;
                }
                var stars: usize = 0;
                for (pattern) |byte| {
                    if (byte == '*') stars += 1;
                }
                if (stars > max_wildcards) return error.TooManyWildcards;
            }

            return .{
                .host_field = first,
                .blob_len = size,
                .revoked = revoked,
            };
        }
        return null;
    }
};

fn keyType(blob: []const u8) ParseError![]const u8 {
    if (blob.len < 4) return error.MalformedKeyBlob;
    const len = std.mem.readInt(u32, blob[0..4], .big);
    if (len > blob.len - 4) return error.MalformedKeyBlob;
    return blob[4 .. 4 + len];
}

/// A parsed `known_hosts` file. The borrowed form keeps the caller's text;
/// `load` owns its text and must be released with `deinit`.
pub const KnownHosts = struct {
    text: []const u8,
    owned_text: ?[]u8 = null,

    pub fn parse(text: []const u8) ParseError!KnownHosts {
        if (text.len > max_file_bytes) return error.FileTooLong;
        var storage: [max_key_bytes]u8 = undefined;
        var reader = LineReader.init(text);
        while (try reader.next(&storage) != null) {}
        return .{ .text = text };
    }

    pub fn load(allocator: std.mem.Allocator, io: std.Io, path: []const u8) LoadError!KnownHosts {
        const fd = std.posix.openat(
            std.posix.AT.FDCWD,
            path,
            .{ .ACCMODE = .RDONLY, .NONBLOCK = true, .CLOEXEC = true },
            0,
        ) catch return error.CannotRead;
        var file: std.Io.File = .{ .handle = fd, .flags = .{ .nonblocking = true } };
        defer file.close(io);
        const metadata = file.stat(io) catch return error.CannotRead;
        if (metadata.kind != .file) return error.NotRegularFile;
        if (metadata.size > max_file_bytes) return error.FileTooLong;

        var bytes = try allocator.alloc(u8, max_file_bytes + 1);
        errdefer allocator.free(bytes);
        var used: usize = 0;
        while (used < bytes.len) {
            const count = std.posix.read(fd, bytes[used..]) catch |err| switch (err) {
                error.Canceled => return error.Canceled,
                else => return error.CannotRead,
            };
            if (count == 0) break;
            used += count;
        }
        if (used > max_file_bytes) return error.FileTooLong;
        bytes = try allocator.realloc(bytes, used);
        var hosts = try KnownHosts.parse(bytes);
        hosts.owned_text = bytes;
        return hosts;
    }

    pub fn deinit(self: *KnownHosts, allocator: std.mem.Allocator) void {
        if (self.owned_text) |text| allocator.free(text);
        self.* = undefined;
    }

    pub fn judge(self: *const KnownHosts, host: []const u8, port: u16, blob: []const u8) JudgeError!Decision {
        var name_buf: [max_line_bytes]u8 = undefined;
        const name = try endpointName(&name_buf, host, port);
        var storage: [max_key_bytes]u8 = undefined;
        var reader = LineReader.init(self.text);
        var trusted = false;
        var named = false;
        while (try reader.next(&storage)) |entry| {
            if (!hostFieldMatches(entry.host_field, name)) continue;
            const listed = storage[0..entry.blob_len];
            if (equalConstantTime(listed, blob)) {
                if (entry.revoked) return .revoked;
                trusted = true;
            } else if (!entry.revoked) {
                named = true;
            }
        }
        if (trusted) return .trusted;
        if (named) return .changed;
        return .unknown;
    }
};

pub fn endpointName(out: []u8, host: []const u8, port: u16) error{ InvalidEndpoint, EndpointTooLong }![]const u8 {
    if (host.len == 0) return error.InvalidEndpoint;
    if (port == 0) return error.InvalidEndpoint;
    const written = if (port == default_port) blk: {
        if (host.len > out.len) return error.EndpointTooLong;
        @memcpy(out[0..host.len], host);
        break :blk out[0..host.len];
    } else std.fmt.bufPrint(out, "[{s}]:{d}", .{ host, port }) catch return error.EndpointTooLong;
    for (written) |*byte| byte.* = std.ascii.toLower(byte.*);
    return written;
}

fn hostFieldMatches(field: []const u8, name: []const u8) bool {
    var hit = false;
    var patterns = std.mem.splitScalar(u8, field, ',');
    var seen: usize = 0;
    while (patterns.next()) |pattern| {
        seen += 1;
        if (seen > max_patterns) return false;
        if (pattern[0] == '!') {
            if (glob(pattern[1..], name)) return false;
            continue;
        }
        if (glob(pattern, name)) hit = true;
    }
    return hit;
}

fn glob(pattern: []const u8, name: []const u8) bool {
    var stars: usize = 0;
    for (pattern) |byte| {
        if (byte == '*') stars += 1;
    }
    if (stars > max_wildcards) return false;

    var p: usize = 0;
    var n: usize = 0;
    var star: ?usize = null;
    var star_at: usize = 0;
    while (n < name.len) {
        if (p < pattern.len and pattern[p] == '*') {
            star = p;
            p += 1;
            star_at = n;
            continue;
        }
        if (p < pattern.len and (pattern[p] == '?' or
            std.ascii.toLower(pattern[p]) == std.ascii.toLower(name[n])))
        {
            p += 1;
            n += 1;
            continue;
        }
        const last_star = star orelse return false;
        p = last_star + 1;
        star_at += 1;
        n = star_at;
    }
    while (p < pattern.len and pattern[p] == '*') p += 1;
    return p == pattern.len;
}

/// Validates and canonicalizes the `SHA256:` fingerprint spelling XSH uses.
/// The returned slice is the unpadded base64 digest inside `text`.
pub fn parsePin(text: []const u8) ParseError![]const u8 {
    const trimmed = std.mem.trim(u8, text, " \t\r\n");
    const prefix = "SHA256:";
    if (!std.mem.startsWith(u8, trimmed, prefix)) return error.InvalidFingerprint;
    const encoded = trimmed[prefix.len..];
    const decoder = std.base64.standard_no_pad.Decoder;
    const size = decoder.calcSizeForSlice(encoded) catch return error.InvalidFingerprint;
    if (size != 32) return error.InvalidFingerprint;
    var digest: [32]u8 = undefined;
    decoder.decode(&digest, encoded) catch return error.InvalidFingerprint;
    var canonical: [43]u8 = undefined;
    const rendered = std.base64.standard_no_pad.Encoder.encode(&canonical, &digest);
    if (!std.mem.eql(u8, encoded, rendered)) return error.InvalidFingerprint;
    return encoded;
}

pub fn pinMatchesDigest(encoded: []const u8, digest: [32]u8) bool {
    var canonical: [43]u8 = undefined;
    const rendered = std.base64.standard_no_pad.Encoder.encode(&canonical, &digest);
    return equalConstantTime(encoded, rendered);
}

pub fn pinMatchesBlob(encoded: []const u8, blob: []const u8) bool {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(blob, &digest, .{});
    return pinMatchesDigest(encoded, digest);
}

fn equalConstantTime(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    var difference: u8 = 0;
    for (a, b) |left, right| difference |= left ^ right;
    return difference == 0;
}

pub const Trust = union(enum) {
    fingerprint: []const u8,
    known_hosts: KnownHosts,

    pub fn decide(self: *const Trust, host: []const u8, port: u16, blob: []const u8) JudgeError!Decision {
        return switch (self.*) {
            .fingerprint => |pin| if (pinMatchesBlob(pin, blob)) .trusted else .changed,
            .known_hosts => |*hosts| hosts.judge(host, port, blob),
        };
    }

    pub fn decideWithDigest(
        self: *const Trust,
        host: []const u8,
        port: u16,
        blob: []const u8,
        digest: [32]u8,
    ) JudgeError!Decision {
        return switch (self.*) {
            .fingerprint => |pin| if (pinMatchesDigest(pin, digest)) .trusted else .changed,
            .known_hosts => |*hosts| hosts.judge(host, port, blob),
        };
    }
};

const sample_blob_base64 = "AAAAC3NzaC1lZDI1NTE5AAAAIFzu4/7O/AmZcTgP0RyO7KzAKzQZc8nlc21X4pmVDd2y";
const sample_fingerprint = "moRo9Xfh5TVMqzcnDMFdnp9ra8zc2Ub1k1noIrv4TYs";
const sample_pin = "SHA256:" ++ sample_fingerprint;

fn sampleBlob(out: *[max_key_bytes]u8) []const u8 {
    const decoder = std.base64.standard.Decoder;
    const size = decoder.calcSizeForSlice(sample_blob_base64) catch unreachable;
    decoder.decode(out[0..size], sample_blob_base64) catch unreachable;
    return out[0..size];
}

fn labelBlob(out: *[max_key_bytes]u8, label: u8) []const u8 {
    const key_type = "ssh-ed25519";
    var offset: usize = 0;
    std.mem.writeInt(u32, out[offset..][0..4], @intCast(key_type.len), .big);
    offset += 4;
    @memcpy(out[offset..][0..key_type.len], key_type);
    offset += key_type.len;
    std.mem.writeInt(u32, out[offset..][0..4], 32, .big);
    offset += 4;
    @memset(out[offset .. offset + 32], label);
    offset += 32;
    return out[0..offset];
}

fn lineFor(buffer: []u8, hosts: []const u8, blob: []const u8) ![]const u8 {
    var encoded: [max_key_bytes * 2]u8 = undefined;
    const text = std.base64.standard.Encoder.encode(&encoded, blob);
    return std.fmt.bufPrint(buffer, "{s} ssh-ed25519 {s}\n", .{ hosts, text });
}

test "xsh known_hosts.rs::a_listed_key_is_trusted_for_its_host_only" {
    var blob_storage: [max_key_bytes]u8 = undefined;
    const blob = sampleBlob(&blob_storage);
    var buffer: [max_line_bytes]u8 = undefined;
    const text = try lineFor(&buffer, "web.example", blob);
    const hosts = try KnownHosts.parse(text);
    try std.testing.expectEqual(Decision.trusted, try hosts.judge("web.example", 22, blob));
    try std.testing.expectEqual(Decision.trusted, try hosts.judge("WEB.example", 22, blob));
    try std.testing.expectEqual(Decision.unknown, try hosts.judge("db.example", 22, blob));
}

test "xsh known_hosts.rs::a_different_key_for_a_known_host_is_a_change_not_an_unknown" {
    var blob_storage: [max_key_bytes]u8 = undefined;
    const blob = sampleBlob(&blob_storage);
    var other_storage: [max_key_bytes]u8 = undefined;
    const other = labelBlob(&other_storage, 'b');
    var buffer: [max_line_bytes]u8 = undefined;
    const hosts = try KnownHosts.parse(try lineFor(&buffer, "web.example", blob));
    try std.testing.expectEqual(Decision.changed, try hosts.judge("web.example", 22, other));
}

test "xsh known_hosts.rs::nonstandard_ports_need_the_bracket_form" {
    var blob_storage: [max_key_bytes]u8 = undefined;
    const blob = sampleBlob(&blob_storage);
    var other_storage: [max_key_bytes]u8 = undefined;
    const other = labelBlob(&other_storage, 'b');
    var buffer: [max_line_bytes]u8 = undefined;
    const plain = try lineFor(&buffer, "web.example", blob);
    var second_buffer: [max_line_bytes]u8 = undefined;
    const bracketed = try lineFor(&second_buffer, "[web.example]:2222", other);
    const combined = try std.mem.concat(std.testing.allocator, u8, &.{ plain, bracketed });
    defer std.testing.allocator.free(combined);
    const hosts = try KnownHosts.parse(combined);
    try std.testing.expectEqual(Decision.trusted, try hosts.judge("web.example", 2222, other));
    try std.testing.expectEqual(Decision.changed, try hosts.judge("web.example", 2222, blob));
    try std.testing.expectEqual(Decision.trusted, try hosts.judge("web.example", 22, blob));
    try std.testing.expectEqual(Decision.unknown, try hosts.judge("web.example", 2223, other));
}

test "xsh known_hosts.rs::wildcards_negation_and_lists_follow_openssh" {
    var blob_storage: [max_key_bytes]u8 = undefined;
    const blob = sampleBlob(&blob_storage);
    var buffer: [max_line_bytes]u8 = undefined;
    const hosts = try KnownHosts.parse(try lineFor(
        &buffer,
        "*.example,!secret.example,10.0.0.?",
        blob,
    ));
    try std.testing.expectEqual(Decision.trusted, try hosts.judge("web.example", 22, blob));
    try std.testing.expectEqual(Decision.unknown, try hosts.judge("secret.example", 22, blob));
    try std.testing.expectEqual(Decision.trusted, try hosts.judge("10.0.0.7", 22, blob));
    try std.testing.expectEqual(Decision.unknown, try hosts.judge("10.0.0.17", 22, blob));
}

test "xsh known_hosts.rs::a_revocation_overrides_a_trusting_line" {
    var blob_storage: [max_key_bytes]u8 = undefined;
    const blob = sampleBlob(&blob_storage);
    var other_storage: [max_key_bytes]u8 = undefined;
    const other = labelBlob(&other_storage, 'b');
    var buffer: [max_line_bytes]u8 = undefined;
    const plain = try lineFor(&buffer, "web.example", blob);
    var revoked_buffer: [max_line_bytes]u8 = undefined;
    const revoked = try lineFor(&revoked_buffer, "@revoked *", blob);
    const text = try std.mem.concat(std.testing.allocator, u8, &.{ plain, revoked });
    defer std.testing.allocator.free(text);
    const hosts = try KnownHosts.parse(text);
    try std.testing.expectEqual(Decision.revoked, try hosts.judge("web.example", 22, blob));
    try std.testing.expectEqual(Decision.changed, try hosts.judge("web.example", 22, other));
}

test "xsh known_hosts.rs::comments_and_blank_lines_are_ignored" {
    var blob_storage: [max_key_bytes]u8 = undefined;
    const blob = sampleBlob(&blob_storage);
    var buffer: [max_line_bytes]u8 = undefined;
    const entry = std.mem.trimEnd(u8, try lineFor(&buffer, "web.example", blob), "\n");
    const text = try std.fmt.allocPrint(std.testing.allocator, "# trusted\n\n{s}   \n", .{entry});
    defer std.testing.allocator.free(text);
    const hosts = try KnownHosts.parse(text);
    try std.testing.expectEqual(Decision.trusted, try hosts.judge("web.example", 22, blob));
}

test "xsh known_hosts.rs::hashed_and_certificate_authority_entries_are_refused" {
    var blob_storage: [max_key_bytes]u8 = undefined;
    const blob = sampleBlob(&blob_storage);
    var buffer: [max_line_bytes]u8 = undefined;
    const hashed = try lineFor(&buffer, "|1|c2FsdA==|aGFzaA==", blob);
    try std.testing.expectError(error.HashedHost, KnownHosts.parse(hashed));
    var authority_buffer: [max_line_bytes]u8 = undefined;
    const authority = try lineFor(&authority_buffer, "@cert-authority *.example", blob);
    try std.testing.expectError(error.CertificateAuthority, KnownHosts.parse(authority));
}

test "xsh known_hosts.rs::malformed_trust_material_fails_closed" {
    var blob_storage: [max_key_bytes]u8 = undefined;
    const blob = sampleBlob(&blob_storage);
    var encoded_buffer: [max_key_bytes * 2]u8 = undefined;
    const encoded = std.base64.standard.Encoder.encode(&encoded_buffer, blob);
    const mismatch = try std.fmt.allocPrint(
        std.testing.allocator,
        "web.example ssh-rsa {s}\n",
        .{encoded},
    );
    defer std.testing.allocator.free(mismatch);
    var pattern_buffer: [max_line_bytes]u8 = undefined;
    const empty_pattern = try lineFor(&pattern_buffer, "web.example,,x", blob);
    const cases = [_]struct { text: []const u8, expected: anyerror }{
        .{ .text = "web.example ssh-ed25519\n", .expected = error.MissingKey },
        .{ .text = "web.example ssh-ed25519 not*base64\n", .expected = error.MalformedBase64 },
        .{ .text = "web.example ssh-rsa AAAAC3NzaC1lZDI1NTE5AAAAIA==\n", .expected = error.KeyTypeMismatch },
        .{ .text = "@bogus web.example ssh-ed25519 AAAA\n", .expected = error.UnknownMarker },
        .{ .text = empty_pattern, .expected = error.EmptyHostPattern },
        .{ .text = mismatch, .expected = error.KeyTypeMismatch },
    };
    for (cases) |case| {
        try std.testing.expectError(case.expected, KnownHosts.parse(case.text));
    }
}

test "over-bound patterns and key blobs get named refusals" {
    var blob_storage: [max_key_bytes]u8 = undefined;
    const blob = sampleBlob(&blob_storage);
    var buffer: [max_line_bytes]u8 = undefined;
    var hosts_buf: [max_line_bytes]u8 = undefined;
    var at: usize = 0;
    for (0..max_patterns + 1) |index| {
        const piece = try std.fmt.bufPrint(hosts_buf[at..], "{s}h{d}", .{ if (index == 0) "" else ",", index });
        at += piece.len;
    }
    const many_patterns = try lineFor(&buffer, hosts_buf[0..at], blob);
    try std.testing.expectError(error.TooManyPatterns, KnownHosts.parse(many_patterns));

    var stars: [max_wildcards + 1]u8 = undefined;
    @memset(&stars, '*');
    var stars_buffer: [max_line_bytes]u8 = undefined;
    const many_stars = try lineFor(&stars_buffer, &stars, blob);
    try std.testing.expectError(error.TooManyWildcards, KnownHosts.parse(many_stars));

    var encoded: [max_key_bytes * 2]u8 = undefined;
    var big_blob: [max_key_bytes + 1]u8 = undefined;
    @memset(&big_blob, 0);
    const oversized = try std.fmt.allocPrint(
        std.testing.allocator,
        "example.com ssh-ed25519 {s}\n",
        .{std.base64.standard.Encoder.encode(&encoded, &big_blob)},
    );
    defer std.testing.allocator.free(oversized);
    try std.testing.expectError(error.KeyTooLong, KnownHosts.parse(oversized));
}

test "xsh known_hosts.rs::an_empty_file_trusts_nothing" {
    const hosts = try KnownHosts.parse("");
    var blob_storage: [max_key_bytes]u8 = undefined;
    try std.testing.expectEqual(
        Decision.unknown,
        try hosts.judge("web.example", 22, sampleBlob(&blob_storage)),
    );
}

test "the zurl pattern matcher keeps wildcard and negation precedence" {
    try std.testing.expect(glob("example.com", "example.com"));
    try std.testing.expect(glob("EXAMPLE.com", "example.COM"));
    try std.testing.expect(glob("*.example.com", "a.b.example.com"));
    try std.testing.expect(!glob("*.example.com", "example.com"));
    try std.testing.expect(glob("host?", "host1"));
    try std.testing.expect(!glob("host?", "host12"));
    try std.testing.expect(glob("a*b*c", "axxbyyc"));
    try std.testing.expect(!glob("a*b*c", "axxbyy"));
    const many = &@as([max_wildcards + 1]u8, @splat('*'));
    try std.testing.expect(!glob(many, "anything"));
    try std.testing.expect(hostFieldMatches("*.example.com,!bad.example.com", "bad.example.com") == false);
    try std.testing.expect(hostFieldMatches("*.example.com,!bad.example.com", "good.example.com"));
}

test "the zurl pin codec accepts the unpadded SSH fingerprint spelling" {
    try std.testing.expectEqualStrings(sample_fingerprint, try parsePin(sample_pin));
    try std.testing.expectError(error.InvalidFingerprint, parsePin("SHA256:AAAA="));
    try std.testing.expectError(error.InvalidFingerprint, parsePin("AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"));
    var blob_storage: [max_key_bytes]u8 = undefined;
    const blob = sampleBlob(&blob_storage);
    try std.testing.expect(pinMatchesBlob(sample_fingerprint, blob));
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(blob, &digest, .{});
    try std.testing.expect(pinMatchesDigest(sample_fingerprint, digest));
}

test "no trust on first use: an unlisted key and an empty file stay unknown" {
    var blob_storage: [max_key_bytes]u8 = undefined;
    const blob = sampleBlob(&blob_storage);
    var trust: Trust = .{ .known_hosts = try KnownHosts.parse("") };
    try std.testing.expectEqual(Decision.unknown, try trust.decide("web.example", 22, blob));
    trust = .{ .fingerprint = try parsePin(sample_pin) };
    var other_storage: [max_key_bytes]u8 = undefined;
    try std.testing.expectEqual(
        Decision.changed,
        try trust.decide("web.example", 22, labelBlob(&other_storage, 'z')),
    );
}

test "file admission reads an explicit known_hosts path and rejects a directory" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var blob_storage: [max_key_bytes]u8 = undefined;
    const blob = sampleBlob(&blob_storage);
    var buffer: [max_line_bytes]u8 = undefined;
    const text = try lineFor(&buffer, "web.example", blob);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "known_hosts", .data = text });
    const path = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache/tmp", &tmp.sub_path, "known_hosts" });
    defer std.testing.allocator.free(path);
    var hosts = try KnownHosts.load(std.testing.allocator, std.testing.io, path);
    defer hosts.deinit(std.testing.allocator);
    try std.testing.expectEqual(Decision.trusted, try hosts.judge("web.example", 22, blob));

    const dir_path = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache/tmp", &tmp.sub_path });
    defer std.testing.allocator.free(dir_path);
    try std.testing.expectError(error.NotRegularFile, KnownHosts.load(std.testing.allocator, std.testing.io, dir_path));
}

test "file admission releases its allocation when the allocator fails" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "known_hosts", .data = "" });
    const path = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache/tmp", &tmp.sub_path, "known_hosts" });
    defer std.testing.allocator.free(path);
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
    try std.testing.expectError(
        error.OutOfMemory,
        KnownHosts.load(failing.allocator(), std.testing.io, path),
    );
    try std.testing.expectEqual(@as(usize, 0), failing.allocated_bytes);
}

test "file admission refuses an over-long file and an over-long line" {
    const oversized = try std.testing.allocator.alloc(u8, max_file_bytes + 1);
    defer std.testing.allocator.free(oversized);
    @memset(oversized, '\n');
    try std.testing.expectError(error.FileTooLong, KnownHosts.parse(oversized));

    const long_line = try std.testing.allocator.alloc(u8, max_line_bytes + 1);
    defer std.testing.allocator.free(long_line);
    @memset(long_line, 'x');
    try std.testing.expectError(error.LineTooLong, KnownHosts.parse(long_line));
}
