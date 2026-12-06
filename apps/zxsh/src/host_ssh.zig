//! The `ssh` module's portable surface: the `SshError` family, `ssh.Certainty`,
//! and the option admission `ssh.connect` applies before any connection.
const std = @import("std");
const ssh = @import("ssh");
const types = @import("types.zig");

/// `SshError`'s variants in XSH's declaration order.
pub const Variant = enum {
    Options,
    HostKeyMismatch,
    HostKeyUnknown,
    HostKeyRevoked,
    HostKeyInvalid,
    TrustMaterial,
    Algorithm,
    Hardware,
    Key,
    Authentication,
    Rejected,
    Channel,
    Protocol,
    Transport,
    Timeout,
    Canceled,
    OutputLimit,
    Unusable,
    Busy,
    Session,
    Local,
    Disabled,

    fn facets(variant: Variant) []const []const u8 {
        return switch (variant) {
            .Options, .TrustMaterial, .Key => &.{"InvalidData"},
            .Authentication => &.{"PermissionDenied"},
            .Timeout => &.{"Timeout"},
            .Canceled => &.{"Canceled"},
            .OutputLimit => &.{"CaptureLimit"},
            .Local => &.{ "NotFound", "PermissionDenied", "Timeout", "InvalidData", "HostIo" },
            else => &.{},
        };
    }
};

/// Whether a failed request may have reached the server.
pub const Certainty = enum { not_submitted, submitted };

pub const family_name = "SshError";
pub const certainty_name = "ssh.Certainty";
const certainty_variants = [_][]const u8{ "NotSubmitted", "Submitted" };
const certainty_wire = [_][]const u8{ "not-submitted", "submitted" };

/// A failure as XSH reports it: the variant, its message and its certainty.
pub const Failure = struct {
    variant: Variant,
    message: []const u8,
    certainty: Certainty = .not_submitted,
};

/// Intern `ssh.Certainty`, a builtin enum whose values display as their wire names.
pub fn certaintyType(table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    return table.enumeration(arena, std.math.maxInt(u32), certainty_name, &certainty_variants, &certainty_wire);
}

/// Intern `SshError`. Every variant carries `message: Str` and `certainty: ssh.Certainty`.
pub fn family(table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    const certainty = try certaintyType(table, arena);
    const payload = try arena.dupe(types.Field, &.{ .{ .name = "message", .ty = .str }, .{ .name = "certainty", .ty = certainty } });
    const fields = std.enums.values(Variant);
    const owned = try arena.alloc(types.ErrorVariant, fields.len);
    for (owned, fields) |*variant, entry| variant.* = .{ .name = @tagName(entry), .fields = payload, .facets = entry.facets() };
    return table.errorFamily(arena, .{ .module = null, .name = family_name, .variants = owned });
}

pub fn isFamily(candidate: types.ErrorFamily) bool {
    return candidate.module == null and std.mem.eql(u8, candidate.name, family_name);
}

pub fn isCertainty(module: u32, name: []const u8) bool {
    return module == std.math.maxInt(u32) and std.mem.eql(u8, name, certainty_name);
}

/// An option value as admission reads it.
pub const Value = union(enum) {
    null,
    str: []const u8,
    path: []const u8,
    int: i64,
    other,
};

pub const Option = struct { name: []const u8, value: Value };

pub const Identity = union(enum) {
    key: []const u8,
    agent: struct { socket: []const u8, fingerprint: []const u8 },
};

pub const Trust = union(enum) {
    /// The canonical `SHA256:` spelling.
    pin: []const u8,
    /// The text of a validated `known_hosts` file.
    known_hosts: []const u8,
};

pub const Config = struct {
    host: []const u8,
    port: u16,
    user: []const u8,
    timeout_ms: u64,
    identity: Identity,
    trust: Trust,
};

pub const Admission = union(enum) { config: Config, failure: Failure };

const Refusal = error{Refused};

const Reader = struct {
    arena: std.mem.Allocator,
    options: []const Option,
    failure: Failure = undefined,

    fn get(self: *const Reader, name: []const u8) ?Value {
        for (self.options) |option| if (std.mem.eql(u8, option.name, name)) return option.value;
        return null;
    }

    fn refuse(self: *Reader, variant: Variant, comptime format: []const u8, args: anytype) (Refusal || error{OutOfMemory}) {
        self.failure = .{ .variant = variant, .message = try std.fmt.allocPrint(self.arena, format, args) };
        return error.Refused;
    }

    fn text(self: *Reader, name: []const u8) (Refusal || error{OutOfMemory})![]const u8 {
        const value = self.get(name) orelse return self.refuse(.Options, "missing {s} option", .{name});
        return if (value == .str) value.str else self.refuse(.Options, "{s} must be Str", .{name});
    }

    fn optionalInt(self: *Reader, name: []const u8) (Refusal || error{OutOfMemory})!?i64 {
        const value = self.get(name) orelse return null;
        return switch (value) {
            .null => null,
            .int => |number| number,
            else => self.refuse(.Options, "{s} must be Int", .{name}),
        };
    }

    fn optionalPath(self: *Reader, name: []const u8) (Refusal || error{OutOfMemory})!?[]const u8 {
        const value = self.get(name) orelse return null;
        return switch (value) {
            .null => null,
            .path => |bytes| bytes,
            else => self.refuse(.Options, "{s} must be Path", .{name}),
        };
    }

    fn fingerprint(self: *Reader, value: []const u8) (Refusal || error{OutOfMemory})![]const u8 {
        return switch (try parseFingerprint(self.arena, value)) {
            .canonical => |canonical| canonical,
            .invalid => |detail| self.refuse(.TrustMaterial, "invalid fingerprint: {s}", .{detail}),
        };
    }
};

/// Admit `ssh.connect` options in XSH's order. A `known_hosts` file is read and
/// validated here, before any connection, relative to the process directory.
pub fn admit(arena: std.mem.Allocator, options: []const Option) error{OutOfMemory}!Admission {
    var reader: Reader = .{ .arena = arena, .options = options };
    const config = readConfig(&reader) catch |err| switch (err) {
        error.Refused => return .{ .failure = reader.failure },
        error.OutOfMemory => return error.OutOfMemory,
    };
    return .{ .config = config };
}

fn readConfig(reader: *Reader) (Refusal || error{OutOfMemory})!Config {
    const host = try reader.text("host");
    const port = (try reader.optionalInt("port")) orelse return reader.refuse(.Options, "missing port option", .{});
    if (port < 1 or port > 65535) return reader.refuse(.Options, "port must be 1..=65535", .{});
    const user = try reader.text("user");
    const timeout_ms = (try reader.optionalInt("timeout_ms")) orelse 10_000;
    if (timeout_ms <= 0) return reader.refuse(.Options, "timeout_ms must be positive", .{});
    const key = try reader.optionalPath("key");
    const agent = try reader.optionalPath("agent");
    const agent_identity = reader.get("agent_identity") orelse .null;
    const identity: Identity = if (key != null and agent == null and agent_identity == .null)
        .{ .key = key.? }
    else if (key == null and agent != null and agent_identity == .str)
        .{ .agent = .{ .socket = agent.?, .fingerprint = try reader.fingerprint(agent_identity.str) } }
    else if (key == null and agent != null)
        return reader.refuse(.Options, "agent requires agent_identity, a SHA256 fingerprint", .{})
    else
        return reader.refuse(.Options, "provide exactly one of key, or agent with agent_identity", .{});
    const pin = reader.get("host_key") orelse .null;
    const known_hosts = try reader.optionalPath("known_hosts");
    const trust: Trust = if (pin != .null and known_hosts == null) trust: {
        if (pin != .str) return reader.refuse(.Options, "host_key must be Str", .{});
        break :trust .{ .pin = try reader.fingerprint(pin.str) };
    } else if (pin == .null and known_hosts != null)
        .{ .known_hosts = try readKnownHosts(reader, known_hosts.?) }
    else
        return reader.refuse(.Options, "provide exactly one of host_key or known_hosts", .{});
    return .{ .host = host, .port = @intCast(port), .user = user, .timeout_ms = @intCast(timeout_ms), .identity = identity, .trust = trust };
}

pub const Fingerprint = union(enum) { canonical: []const u8, invalid: []const u8 };

/// Parse a `SHA256:` fingerprint as XSH does: unpadded base64 of a SHA-256 digest.
pub fn parseFingerprint(arena: std.mem.Allocator, text: []const u8) error{OutOfMemory}!Fingerprint {
    const trimmed = std.mem.trim(u8, text, " \t\r\n\x0b\x0c");
    const prefix = "SHA256:";
    if (!std.mem.startsWith(u8, trimmed, prefix)) return .{ .invalid = "fingerprint must start with SHA256:" };
    const encoded = trimmed[prefix.len..];
    const not_base64: Fingerprint = .{ .invalid = "fingerprint is not unpadded base64" };
    const decoder = std.base64.standard_no_pad.Decoder;
    const size = decoder.calcSizeForSlice(encoded) catch return not_base64;
    const decoded = try arena.alloc(u8, size);
    decoder.decode(decoded, encoded) catch return not_base64;
    const rendered = try arena.alloc(u8, std.base64.standard_no_pad.Encoder.calcSize(size));
    if (!std.mem.eql(u8, std.base64.standard_no_pad.Encoder.encode(rendered, decoded), encoded)) return not_base64;
    if (size != 32) return .{ .invalid = "fingerprint must be a SHA-256 digest" };
    return .{ .canonical = try std.fmt.allocPrint(arena, "{s}{s}", .{ prefix, encoded }) };
}

/// The fingerprint XSH prints for a host key blob.
pub fn fingerprintOf(arena: std.mem.Allocator, blob: []const u8) error{OutOfMemory}![]const u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(blob, &digest, .{});
    var encoded: [43]u8 = undefined;
    return std.fmt.allocPrint(arena, "SHA256:{s}", .{std.base64.standard_no_pad.Encoder.encode(&encoded, &digest)});
}

extern "c" fn strerror(c_int) [*:0]const u8;

/// Rust's rendering of an OS error, which XSH messages embed.
pub fn osError(arena: std.mem.Allocator, code: std.posix.E) error{OutOfMemory}![]const u8 {
    const number = @intFromEnum(code);
    return std.fmt.allocPrint(arena, "{s} (os error {d})", .{ std.mem.span(strerror(@intCast(number))), number });
}

fn readKnownHosts(reader: *Reader, path: []const u8) (Refusal || error{OutOfMemory})![]const u8 {
    const text = switch (try readFile(reader.arena, path)) {
        .bytes => |bytes| bytes,
        .errno => |code| return reader.refuse(.TrustMaterial, "invalid trust material: cannot read {s}: {s}", .{ path, try osError(reader.arena, code) }),
    };
    if (!std.unicode.utf8ValidateSlice(text)) return reader.refuse(.TrustMaterial, "invalid trust material: cannot read {s}: stream did not contain valid UTF-8", .{path});
    var lines = std.mem.splitScalar(u8, text, '\n');
    var number: usize = 0;
    while (lines.next()) |line| {
        number += 1;
        _ = ssh.xsh_trust.KnownHosts.parse(line) catch |err| {
            const unsupported = err == error.HashedHost or err == error.CertificateAuthority;
            return reader.refuse(.TrustMaterial, "{s} trust material: known_hosts line {d}: {s}", .{ if (unsupported) "unsupported" else "invalid", number, knownHostsDetail(err) });
        };
    }
    return text;
}

fn knownHostsDetail(err: ssh.xsh_trust.ParseError) []const u8 {
    return switch (err) {
        error.HashedHost => "hashed host names are not supported",
        error.CertificateAuthority => "certificate authorities are not supported",
        error.UnknownMarker => "unknown marker",
        error.MissingHostField => "marker without a host",
        error.MissingKeyType => "missing key type",
        error.MissingKey => "missing key",
        error.MalformedBase64 => "key is not base64",
        error.MalformedKeyBlob => "key blob is truncated",
        error.KeyTypeMismatch => "key type differs from the key blob",
        error.EmptyHostPattern => "empty host pattern",
        error.LineTooLong => "line is longer than 8192 bytes",
        error.TooManyPatterns => "more than 64 host patterns",
        error.TooManyWildcards => "more than 16 wildcards in a host pattern",
        error.KeyTooLong => "key is longer than 1024 bytes",
        error.FileTooLong, error.InvalidFingerprint => "file is longer than 1 MiB",
    };
}

const max_file_bytes = ssh.xsh_trust.max_file_bytes + 1;

pub const Read = union(enum) { bytes: []const u8, errno: std.posix.E };

pub fn readFile(arena: std.mem.Allocator, path: []const u8) error{OutOfMemory}!Read {
    const terminated = try arena.dupeSentinel(u8, path, 0);
    const fd = while (true) {
        const opened = std.c.open(terminated, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
        const code = std.posix.errno(opened);
        if (code == .INTR) continue;
        if (code != .SUCCESS) return .{ .errno = code };
        break opened;
    };
    defer _ = std.c.close(fd);
    var bytes: std.ArrayList(u8) = .empty;
    var chunk: [4096]u8 = undefined;
    while (bytes.items.len < max_file_bytes) {
        const count = std.c.read(fd, &chunk, chunk.len);
        const code = std.posix.errno(count);
        if (code == .INTR) continue;
        if (code != .SUCCESS) return .{ .errno = code };
        if (count == 0) break;
        try bytes.appendSlice(arena, chunk[0..@intCast(count)]);
    }
    return .{ .bytes = bytes.items };
}

const testing = std.testing;

fn expectRefusal(options: []const Option, variant: Variant, message: []const u8) !void {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const admission = try admit(arena_state.allocator(), options);
    try testing.expect(admission == .failure);
    try testing.expectEqual(variant, admission.failure.variant);
    try testing.expectEqualStrings(message, admission.failure.message);
}

test "ssh options are refused in XSH's order with its messages" {
    try expectRefusal(&.{}, .Options, "missing host option");
    try expectRefusal(&.{.{ .name = "host", .value = .{ .int = 1 } }}, .Options, "host must be Str");
    try expectRefusal(&.{.{ .name = "host", .value = .{ .str = "h" } }}, .Options, "missing port option");
    try expectRefusal(&.{ .{ .name = "host", .value = .{ .str = "h" } }, .{ .name = "port", .value = .{ .int = 0 } } }, .Options, "port must be 1..=65535");
    const base = [_]Option{ .{ .name = "host", .value = .{ .str = "h" } }, .{ .name = "port", .value = .{ .int = 22 } }, .{ .name = "user", .value = .{ .str = "u" } } };
    try expectRefusal(&base, .Options, "provide exactly one of key, or agent with agent_identity");
    try expectRefusal(&(base ++ [_]Option{.{ .name = "agent", .value = .{ .path = "/a" } }}), .Options, "agent requires agent_identity, a SHA256 fingerprint");
    const keyed = base ++ [_]Option{.{ .name = "key", .value = .{ .path = "/k" } }};
    try expectRefusal(&keyed, .Options, "provide exactly one of host_key or known_hosts");
    try expectRefusal(&(keyed ++ [_]Option{.{ .name = "host_key", .value = .{ .str = "abc" } }}), .TrustMaterial, "invalid fingerprint: fingerprint must start with SHA256:");
    try expectRefusal(&(keyed ++ [_]Option{.{ .name = "host_key", .value = .{ .str = "SHA256:abc" } }}), .TrustMaterial, "invalid fingerprint: fingerprint must be a SHA-256 digest");
    try expectRefusal(&(keyed ++ [_]Option{.{ .name = "host_key", .value = .{ .str = "SHA256:a" } }}), .TrustMaterial, "invalid fingerprint: fingerprint is not unpadded base64");
}

test "a pinned fingerprint is canonical" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const pin = "SHA256:moRo9Xfh5TVMqzcnDMFdnp9ra8zc2Ub1k1noIrv4TYs";
    const parsed = try parseFingerprint(arena_state.allocator(), " " ++ pin ++ "\n");
    try testing.expectEqualStrings(pin, parsed.canonical);
}
