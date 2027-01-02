//! The caller's HTTPS download routing, following XSH's proxy variable order.
//! A selected proxy is never silently replaced by a direct connection.

const std = @import("std");
const mem = std.mem;
const ascii = std.ascii;
const Ip = std.Io.net.IpAddress;

pub const Settings = struct {
    setting: ?Setting = null,
    http_setting: ?Setting = null,
    no_proxy: []const u8 = "",

    fn first(env: anytype, names: []const []const u8) ?Setting {
        for (names) |name| {
            const value = env.get(name) orelse continue;
            if (value.len != 0) return .{ .name = name, .value = value };
        }
        return null;
    }

    pub fn read(env: anytype) Settings {
        const https = first(env, &.{ "https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY" });
        // Uppercase HTTP_PROXY is deliberately ignored (CGI request headers).
        const http = first(env, &.{ "http_proxy", "all_proxy", "ALL_PROXY" });
        return .{
            .setting = https,
            .http_setting = http,
            .no_proxy = if (https != null or http != null)
                if (first(env, &.{ "no_proxy", "NO_PROXY" })) |v| v.value else ""
            else
                "",
        };
    }

    fn same(a: ?Setting, b: ?Setting) bool {
        const left = a orelse return b == null;
        const right = b orelse return false;
        return mem.eql(u8, left.name, right.name) and mem.eql(u8, left.value, right.value);
    }

    pub fn eql(a: Settings, b: Settings) bool {
        return same(a.setting, b.setting) and same(a.http_setting, b.http_setting) and mem.eql(u8, a.no_proxy, b.no_proxy);
    }

    fn copySetting(value: ?Setting, gpa: mem.Allocator) error{OutOfMemory}!?Setting {
        var setting = value orelse return null;
        setting.value = try gpa.dupe(u8, setting.value);
        return setting;
    }

    /// Copies the environment bytes that can outlive the submitting evaluator.
    pub fn clone(self: Settings, gpa: mem.Allocator) error{OutOfMemory}!Settings {
        if (self.setting == null and self.http_setting == null) return .{};
        const https = try copySetting(self.setting, gpa);
        errdefer if (https) |v| gpa.free(v.value);
        const http = try copySetting(self.http_setting, gpa);
        errdefer if (http) |v| gpa.free(v.value);
        return .{ .setting = https, .http_setting = http, .no_proxy = try gpa.dupe(u8, self.no_proxy) };
    }

    pub fn deinit(self: Settings, gpa: mem.Allocator) void {
        if (self.setting == null and self.http_setting == null) return;
        if (self.setting) |v| gpa.free(v.value);
        if (self.http_setting) |v| gpa.free(v.value);
        gpa.free(self.no_proxy);
    }

    pub fn selectedFor(self: Settings, https: bool, host: []const u8) ?Setting {
        const setting = (if (https) self.setting else self.http_setting) orelse return null;
        return if (bypasses(host, self.no_proxy)) null else setting;
    }

    pub fn selected(self: Settings, host: []const u8) ?Setting {
        return self.selectedFor(true, host);
    }
};

const Setting = struct {
    name: []const u8,
    value: []const u8,

    pub fn parse(self: Setting) error{ InvalidProxy, UnsupportedProxy }!Endpoint {
        const rest = if (mem.find(u8, self.value, "://")) |separator| blk: {
            if (!ascii.eqlIgnoreCase(self.value[0..separator], "http")) return error.UnsupportedProxy;
            break :blk self.value[separator + 3 ..];
        } else self.value;
        const proxy_authority = rest[0 .. mem.findAny(u8, rest, "/?#") orelse rest.len];
        const at = mem.findScalarLast(u8, proxy_authority, '@');
        const target = if (at) |index| proxy_authority[index + 1 ..] else proxy_authority;
        const credentials = if (at) |index| proxy_authority[0..index] else null;
        if (target.len == 0) return error.InvalidProxy;

        // XSH accepts explicit port zero. A named endpoint at that port will
        // fail its actual TCP dial, not be interpreted as asking for port 1080.
        var host = target;
        var port: u16 = 1080;
        if (target[0] == '[') {
            const end = mem.findScalar(u8, target, ']') orelse return error.InvalidProxy;
            host = target[1..end];
            if (end + 1 < target.len) {
                if (target[end + 1] != ':') return error.InvalidProxy;
                port = parsePort(target[end + 2 ..]) orelse return error.InvalidProxy;
            }
            const ip = Ip.parse(host, 0) catch return error.InvalidProxy;
            if (ip != .ip6) return error.InvalidProxy;
        } else if (mem.findScalarLast(u8, target, ':')) |colon| {
            if (mem.findScalar(u8, target[0..colon], ':') != null) {
                // XSH treats a bare IPv6 literal as an address with the default port.
                const ip = Ip.parse(target, 0) catch return error.InvalidProxy;
                if (ip != .ip6) return error.InvalidProxy;
            } else {
                host = target[0..colon];
                port = parsePort(target[colon + 1 ..]) orelse return error.InvalidProxy;
            }
        }
        if (host.len == 0) return error.InvalidProxy;
        for (host) |byte| {
            if (!ascii.isAlphanumeric(byte) and mem.findScalar(u8, "-._:", byte) == null) return error.InvalidProxy;
        }
        return .{ .host = host, .port = port, .credentials = credentials };
    }
};

const Endpoint = struct {
    host: []const u8,
    port: u16,
    credentials: ?[]const u8,

    pub fn address(self: Endpoint, gpa: mem.Allocator) error{OutOfMemory}![]const u8 {
        return authority(gpa, self.host, self.port);
    }

    pub fn authorization(self: Endpoint, gpa: mem.Allocator) error{OutOfMemory}!?[]const u8 {
        const credentials = self.credentials orelse return null;
        const colon = mem.findScalar(u8, credentials, ':') orelse credentials.len;
        const plain = try gpa.alloc(u8, credentials.len + 1);
        defer gpa.free(plain);
        const user_len = decode(plain, credentials[0..colon]);
        plain[user_len] = ':';
        const password = if (colon < credentials.len) credentials[colon + 1 ..] else "";
        const pass_len = decode(plain[user_len + 1 ..], password);
        const contents = plain[0 .. user_len + 1 + pass_len];
        const encoder = std.base64.standard.Encoder;
        const value = try gpa.alloc(u8, "Basic ".len + encoder.calcSize(contents.len));
        @memcpy(value[0.."Basic ".len], "Basic ");
        _ = encoder.encode(value["Basic ".len..], contents);
        return value;
    }
};

pub fn authority(gpa: mem.Allocator, host: []const u8, port: u16) error{OutOfMemory}![]const u8 {
    return if (mem.findScalar(u8, host, ':') != null)
        gpa.print("[{s}]:{d}", .{ host, port })
    else
        gpa.print("{s}:{d}", .{ host, port });
}

fn parsePort(text: []const u8) ?u16 {
    const digits = if (text.len != 0 and text[0] == '+') text[1..] else text;
    if (digits.len == 0) return null;
    for (digits) |byte| if (!ascii.isDigit(byte)) return null;
    return std.fmt.parseInt(u16, digits, 10) catch null;
}

fn decode(out: []u8, input: []const u8) usize {
    var read: usize = 0;
    var written: usize = 0;
    while (read < input.len) : (written += 1) {
        if (input[read] == '%' and input.len - read >= 3) {
            const a = std.fmt.charToDigit(input[read + 1], 16);
            const b = std.fmt.charToDigit(input[read + 2], 16);
            if (a) |hi| {
                if (b) |lo| {
                    out[written] = hi * 16 + lo;
                    read += 3;
                    continue;
                } else |_| {}
            } else |_| {}
        }
        out[written] = input[read];
        read += 1;
    }
    return written;
}

const Address = union(enum) { ip4: [4]u8, ip6: [16]u8 };

fn addresses(host: []const u8, canonicalize: bool) ?Address {
    const ip = Ip.parse(host, 0) catch return null;
    return switch (ip) {
        .ip4 => |value| .{ .ip4 = value.bytes },
        .ip6 => |value| if (canonicalize and mem.eql(u8, value.bytes[0..12], &.{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255 }))
            .{ .ip4 = value.bytes[12..16].* }
        else
            .{ .ip6 = value.bytes },
    };
}

fn prefixMatches(host: []const u8, network: []const u8, mask: ?[]const u8) bool {
    const bits = if (mask) |value| std.fmt.parseInt(u8, value, 10) catch return false else host.len * 8;
    if (bits > host.len * 8) return false;
    const whole = bits / 8;
    if (!mem.eql(u8, host[0..whole], network[0..whole])) return false;
    if (bits % 8 == 0) return true;
    const last = @as(u8, 0xff) << @as(u3, @intCast(8 - bits % 8));
    return (host[whole] ^ network[whole]) & last == 0;
}

fn withoutTrailingDot(value: []const u8) []const u8 {
    return if (mem.endsWith(u8, value, ".")) value[0 .. value.len - 1] else value;
}

fn suffixMatch(host: []const u8, domain: []const u8) bool {
    if (domain.len == 0 or domain.len > host.len) return false;
    const start = host.len - domain.len;
    return (start == 0 or host[start - 1] == '.') and ascii.eqlIgnoreCase(host[start..], domain);
}

fn bypasses(host_text: []const u8, list: []const u8) bool {
    const bare = if (host_text.len >= 2 and host_text[0] == '[' and host_text[host_text.len - 1] == ']')
        host_text[1 .. host_text.len - 1]
    else
        host_text;
    const host = withoutTrailingDot(bare);
    if (mem.eql(u8, mem.trim(u8, list, " \t\r\n"), "*")) return true;
    var entries = mem.tokenizeAny(u8, list, ", \t");
    if (addresses(bare, true)) |address| {
        switch (address) {
            .ip4 => |value| if (value[0] == 127) return true,
            .ip6 => |value| if (mem.eql(u8, &value, &.{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 })) return true,
        }
        while (entries.next()) |entry| {
            const slash = mem.findScalar(u8, entry, '/');
            const network = addresses(if (slash) |index| entry[0..index] else entry, false) orelse continue;
            const mask = if (slash) |index| entry[index + 1 ..] else null;
            switch (address) {
                .ip4 => |value| if (network == .ip4 and prefixMatches(&value, &network.ip4, mask)) return true,
                .ip6 => |value| if (network == .ip6 and prefixMatches(&value, &network.ip6, mask)) return true,
            }
        }
    } else {
        if (suffixMatch(host, "localhost")) return true;
        while (entries.next()) |entry| {
            const domain = withoutTrailingDot(if (entry[0] == '.') entry[1..] else entry);
            if (suffixMatch(host, domain)) return true;
        }
    }
    return false;
}

test "proxy selection has environment precedence and loopback and NO_PROXY exclusions" {
    var env = std.process.Environ.Map.init(std.testing.allocator);
    defer env.deinit();
    try env.put("ALL_PROXY", "fallback.test");
    try env.put("HTTPS_PROXY", "upper.test:0");
    try env.put("NO_PROXY", " .example.test, 10.0.0.0/8 2001:db8::/32");
    try env.put("https_proxy", "");
    const chosen = Settings.read(&env);
    const upper = chosen.selected("remote.test").?;
    try std.testing.expectEqualStrings("HTTPS_PROXY", upper.name);
    try std.testing.expectEqual(@as(u16, 0), (try upper.parse()).port);
    for ([_][]const u8{ "EXAMPLE.TEST.", "one.example.test", "127.9.9.9", "::1", "::ffff:127.0.0.1", "a.LOCALHOST.", "10.0.0.1", "2001:db8::1" }) |host| {
        try std.testing.expect(chosen.selected(host) == null);
    }
    for ([_][]const u8{ "badexample.test", "11.0.0.1", "2001:db9::1" }) |host| {
        try std.testing.expect(chosen.selected(host) != null);
    }
    try env.put("https_proxy", "lower.test");
    try env.put("no_proxy", "*");
    const bypassed = Settings.read(&env);
    try std.testing.expectEqualStrings("https_proxy", bypassed.setting.?.name);
    try std.testing.expect(bypassed.selected("remote.test") == null);
}

fn checkOwnership(gpa: mem.Allocator) !void {
    const settings = try (Settings{ .setting = .{ .name = "https_proxy", .value = "http://us%40er:p%3Ass%zz@[::1]:3128/path" }, .http_setting = .{ .name = "all_proxy", .value = "http://same.test" }, .no_proxy = "ignored.test" }).clone(gpa);
    defer settings.deinit(gpa);
    const endpoint = try settings.selected("origin.test").?.parse();
    const printable = try endpoint.address(gpa);
    defer gpa.free(printable);
    try std.testing.expectEqualStrings("[::1]:3128", printable);
    const auth = (try endpoint.authorization(gpa)).?;
    defer gpa.free(auth);
    try std.testing.expectEqualStrings("Basic dXNAZXI6cDpzcyV6eg==", auth);
}

test "valid proxy authentication is owned, redacted from address and allocation-safe" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, checkOwnership, .{});
    const unsupported: Setting = .{ .name = "https_proxy", .value = "socks5://user:secret@proxy.test:1" };
    try std.testing.expectError(error.UnsupportedProxy, unsupported.parse());
    const malformed: Setting = .{ .name = "https_proxy", .value = "http://user:secret@proxy.test:port" };
    try std.testing.expectError(error.InvalidProxy, malformed.parse());
}

test "scheme-specific settings are selected anew for redirects and plain routes" {
    var env = std.process.Environ.Map.init(std.testing.allocator);
    defer env.deinit();
    try env.put("HTTPS_PROXY", "secure.test");
    try env.put("HTTP_PROXY", "ignored-cgi.test");
    const https_only = Settings.read(&env);
    try std.testing.expectEqualStrings("HTTPS_PROXY", https_only.selectedFor(true, "origin.test").?.name);
    try std.testing.expect(https_only.selectedFor(false, "redirect.test") == null);

    try env.put("ALL_PROXY", "all.test");
    const both = Settings.read(&env);
    try std.testing.expectEqualStrings("ALL_PROXY", both.selectedFor(false, "redirect.test").?.name);
    try std.testing.expectEqualStrings("HTTPS_PROXY", both.selectedFor(true, "origin.test").?.name);
    try env.put("http_proxy", "plain.test");
    try env.put("no_proxy", "escaped.test");
    const specific = Settings.read(&env);
    try std.testing.expectEqualStrings("http_proxy", specific.selectedFor(false, "redirect.test").?.name);
    try std.testing.expect(specific.selectedFor(false, "escaped.test") == null);
    try std.testing.expect(specific.selectedFor(true, "escaped.test") == null);
    try std.testing.expect(specific.selectedFor(false, "127.0.0.3") == null);
    try std.testing.expect(specific.selectedFor(false, "::1") == null);
}

test "only mapped IPv6 destinations are canonicalized, not NO_PROXY entries" {
    try std.testing.expect(bypasses("::ffff:192.0.2.8", "192.0.2.8"));
    try std.testing.expect(bypasses("[::ffff:192.0.2.8]", "192.0.2.0/24"));
    try std.testing.expect(!bypasses("192.0.2.8", "::ffff:192.0.2.8"));
    try std.testing.expect(!bypasses("192.0.2.8", "::ffff:192.0.2.0/120"));
    try std.testing.expect(!bypasses("::ffff:192.0.2.8", "::ffff:192.0.2.8"));
    try std.testing.expect(!bypasses("::ffff:192.0.2.8", "::ffff:192.0.2.0/120"));
}

test "proxy authorities accept a bare IPv6 literal and a plus-prefixed port" {
    const a = try (Setting{ .name = "https_proxy", .value = "http://2001:db8::1" }).parse();
    try std.testing.expectEqualStrings("2001:db8::1", a.host);
    try std.testing.expectEqual(@as(u16, 1080), a.port);
    const b = try (Setting{ .name = "https_proxy", .value = "http://[2001:db8::1]:+0" }).parse();
    try std.testing.expectEqual(@as(u16, 0), b.port);
}
