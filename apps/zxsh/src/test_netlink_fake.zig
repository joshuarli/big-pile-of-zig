//! Pure replay of the pinned XSH Linux netlink test fixture. The caller
//! supplies one freshly read JSONL snapshot and authentic descriptor identity.
//! Nothing in this module creates a descriptor, opens a fixture, or reaches
//! the network. A missing/invalid response is a typed refusal, never a live
//! transport fallback. Caller owns serialization and logging.
const std = @import("std");
const fake = @import("test_linux_fake.zig");
const wire = @import("sys").linux.netlink;
const route_net = @import("host_linux_net.zig");

pub const Failure = struct { kind: []const u8, message: []const u8 };
pub fn Result(comptime T: type) type {
    return union(enum) { value: T, errno: i32, failure: Failure };
}

const AllocError = error{OutOfMemory};
const DecodeError = AllocError || error{InvalidBase64};
const fake_kind = "linux-netlink-fake";
pub const route_sequence: u32 = 1;
pub const route_port_id: u32 = 4242;
pub const max_receive: i64 = 64 * 1024 * 1024;

const Op = enum {
    genl_family,
    netlink_request,
    netlink_route_request,
    netlink_event,
    network_dump,

    fn fields(op: Op) []const []const u8 {
        return switch (op) {
            .genl_family => &.{ "op", "name", "id", "errno" },
            .netlink_request => &.{ "op", "protocol", "type", "flags", "cmd", "payload", "replies", "errno" },
            .netlink_route_request => &.{ "op", "type", "flags", "payload", "datagrams", "errno" },
            .netlink_event => &.{ "op", "type", "flags", "payload", "group", "errno" },
            .network_dump => &.{ "op", "links", "addresses", "routes", "rules" },
        };
    }
};

const ReplyBody = struct { kind: i64, flags: i64, payload: []const u8 };
const Entry = struct {
    op: Op,
    object: std.json.ObjectMap,
    payload: ?[]const u8 = null,
    replies: []const ReplyBody = &.{},
    datagrams: []const []const u8 = &.{},

    fn uint(self: Entry, key: []const u8) ?u64 {
        return uintValue(self.object.get(key));
    }

    fn text(self: Entry, key: []const u8) ?[]const u8 {
        const value = self.object.get(key) orelse return null;
        return if (value == .string) value.string else null;
    }

    fn errno(self: Entry) ?i32 {
        const value = self.uint("errno") orelse return null;
        return @bitCast(@as(u32, @truncate(value)));
    }
};

fn uintValue(optional: ?std.json.Value) ?u64 {
    const value = optional orelse return null;
    if (value != .number_string) return null;
    return fake.parseUnsigned(u64, value.number_string);
}

fn signedValue(optional: ?std.json.Value) i64 {
    return @bitCast(uintValue(optional) orelse 0);
}

fn decode(allocator: std.mem.Allocator, value: std.json.Value) DecodeError![]const u8 {
    if (value != .string) return error.InvalidBase64;
    const decoder = std.base64.standard.Decoder;
    const length = decoder.calcSizeForSlice(value.string) catch return error.InvalidBase64;
    const bytes = try allocator.alloc(u8, length);
    decoder.decode(bytes, value.string) catch return error.InvalidBase64;
    return bytes;
}

fn decodeList(allocator: std.mem.Allocator, value: std.json.Value) DecodeError![]const []const u8 {
    if (value != .array) return error.InvalidBase64;
    const list = try allocator.alloc([]const u8, value.array.items.len);
    for (value.array.items, list) |item, *bytes| bytes.* = try decode(allocator, item);
    return list;
}

pub fn encodePayload(allocator: std.mem.Allocator, payload: []const u8) AllocError![]const u8 {
    const encoder = std.base64.standard.Encoder;
    const out = try allocator.alloc(u8, encoder.calcSize(payload.len));
    return encoder.encode(out, payload);
}

fn invalid(message: []const u8) Failure {
    return .{ .kind = "invalid-argument", .message = message };
}

fn fixtureFault(allocator: std.mem.Allocator, path: []const u8, line: usize, message: []const u8) AllocError!Failure {
    return .{ .kind = fake_kind, .message = try allocator.print("{s}:{d}: {s}", .{ path, line, message }) };
}

fn jsonFault(allocator: std.mem.Allocator, path: []const u8, line: usize, scanner: *const std.json.Scanner, diagnostic: *const std.json.Diagnostics, fault: anyerror) AllocError!Failure {
    if (fault == error.OutOfMemory) return error.OutOfMemory;
    const message = if (fault == error.UnexpectedEndOfInput)
        "EndOfFile: unexpected end of file"
    else switch (scanner.state) {
        .object_start, .object_post_comma => "Syntax: expected map key",
        .value => if (scanner.cursor < scanner.input.len and std.mem.findScalar(u8, "}]", scanner.input[scanner.cursor]) != null)
            "Syntax: expected a value"
        else
            "Syntax: unexpected character",
        .post_value => if (scanner.stackHeight() == 0) "Syntax: garbage after input" else "Syntax: expected a comma",
        .number_leading_zero => "Syntax: only a single leading 0 is allowed",
        .string_backslash => "Syntax: invalid escape in string",
        else => "Syntax: unexpected character",
    };
    return fixtureFault(allocator, path, line, try allocator.print("{s} at line {d} column {d}", .{ message, diagnostic.getLine(), diagnostic.getColumn() }));
}

/// Raw line errors from every entry are checked even when the first matching
/// entry already exists. Numeric JSON is retained as text, and duplicate
/// object fields use the last value as the Rust parser does. The allocator
/// must be a caller-owned short-lived arena; source lives for the operations.
pub const Fixture = struct {
    path: []const u8,
    entries: []const Entry,

    pub fn load(allocator: std.mem.Allocator, path: []const u8, source: []const u8) AllocError!Result(Fixture) {
        var entries: std.ArrayList(Entry) = .empty;
        var input = std.mem.splitScalar(u8, source, '\n');
        var line: usize = 0;
        while (input.next()) |text| {
            line += 1;
            if (std.mem.trim(u8, text, " \t\r").len == 0) continue;
            var scanner = std.json.Scanner.initCompleteInput(allocator, text);
            defer scanner.deinit();
            var diagnostic: std.json.Diagnostics = .{};
            scanner.enableDiagnostics(&diagnostic);
            const parsed = std.json.parseFromTokenSourceLeaky(std.json.Value, allocator, &scanner, .{ .parse_numbers = false, .duplicate_field_behavior = .use_last }) catch |err|
                return .{ .failure = try jsonFault(allocator, path, line, &scanner, &diagnostic, err) };
            if (parsed != .object) return .{ .failure = try fixtureFault(allocator, path, line, "each line must be a JSON object") };
            const op_value = parsed.object.get("op") orelse return .{ .failure = try fixtureFault(allocator, path, line, "missing `op`") };
            if (op_value != .string) return .{ .failure = try fixtureFault(allocator, path, line, "missing `op`") };
            const op = std.meta.stringToEnum(Op, op_value.string) orelse
                return .{ .failure = try fixtureFault(allocator, path, line, try allocator.print("unknown op `{s}`", .{op_value.string})) };
            var entry: Entry = .{ .op = op, .object = parsed.object };
            var fields = parsed.object.iterator();
            while (fields.next()) |field| {
                const key = field.key_ptr.*;
                for (op.fields()) |allowed| {
                    if (std.mem.eql(u8, key, allowed)) break;
                } else return .{ .failure = try fixtureFault(allocator, path, line, try allocator.print("unknown field `{s}` for {s}", .{ key, @tagName(op) })) };
                if (std.mem.eql(u8, key, "payload")) entry.payload = decode(allocator, field.value_ptr.*) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.InvalidBase64 => return .{ .failure = try fixtureFault(allocator, path, line, "`payload` must be base64 text") },
                };
            }
            if (entry.object.get("datagrams")) |value| entry.datagrams = decodeList(allocator, value) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.InvalidBase64 => return .{ .failure = try fixtureFault(allocator, path, line, "`datagrams` must be a list of base64 text") },
            };
            if (op == .network_dump) {
                for (op.fields()[1..]) |key| {
                    const value = entry.object.get(key) orelse return .{ .failure = try fixtureFault(allocator, path, line, try allocator.print("`{s}` must be an errno or a list of base64 text", .{key})) };
                    if (uintValue(value) != null) continue;
                    _ = decodeList(allocator, value) catch |err| switch (err) {
                        error.OutOfMemory => return error.OutOfMemory,
                        error.InvalidBase64 => return .{ .failure = try fixtureFault(allocator, path, line, try allocator.print("`{s}` must be an errno or a list of base64 text", .{key})) },
                    };
                }
            }
            if (entry.object.get("replies")) |value| {
                if (value == .array) {
                    const replies = try allocator.alloc(ReplyBody, value.array.items.len);
                    for (value.array.items, replies) |reply, *body| {
                        if (reply != .object) return .{ .failure = try fixtureFault(allocator, path, line, "each reply must be a JSON object") };
                        body.* = .{ .kind = signedValue(reply.object.get("type")), .flags = signedValue(reply.object.get("flags")), .payload = "" };
                        var reply_fields = reply.object.iterator();
                        while (reply_fields.next()) |field| {
                            const key = field.key_ptr.*;
                            if (std.mem.eql(u8, key, "type") or std.mem.eql(u8, key, "flags")) continue;
                            if (!std.mem.eql(u8, key, "payload")) return .{ .failure = try fixtureFault(allocator, path, line, try allocator.print("unknown reply field `{s}`", .{key})) };
                            body.payload = decode(allocator, field.value_ptr.*) catch |err| switch (err) {
                                error.OutOfMemory => return error.OutOfMemory,
                                error.InvalidBase64 => return .{ .failure = try fixtureFault(allocator, path, line, "reply `payload` must be base64 text") },
                            };
                        }
                    }
                    entry.replies = replies;
                }
            }
            try entries.append(allocator, entry);
        }
        return .{ .value = .{ .path = path, .entries = entries.items } };
    }

    fn noMatch(self: Fixture, allocator: std.mem.Allocator, what: []const u8) AllocError!Failure {
        return .{ .kind = fake_kind, .message = try allocator.print("{s}: no recorded response for {s}", .{ self.path, what }) };
    }

    pub fn family(self: Fixture, allocator: std.mem.Allocator, name: []const u8) AllocError!Result(i64) {
        if (name.len == 0 or name.len >= 16 or std.mem.findScalar(u8, name, 0) != null)
            return .{ .failure = invalid("family name must be 1 to 15 bytes without NUL") };
        for (self.entries) |entry| {
            if (entry.op != .genl_family or !std.mem.eql(u8, entry.text("name") orelse continue, name)) continue;
            if (entry.errno()) |code| return .{ .errno = code };
            if (entry.uint("id")) |id| return .{ .value = @bitCast(id) };
            return .{ .failure = .{ .kind = fake_kind, .message = try allocator.print("{s}: genl_family line for `{s}` has neither `id` nor `errno`", .{ self.path, name }) } };
        }
        return .{ .failure = try self.noMatch(allocator, try allocator.print("generic-netlink family `{s}`", .{name})) };
    }

    pub fn request(self: Fixture, allocator: std.mem.Allocator, socket: *const Socket, args: Request) AllocError!Result([]const Message) {
        if (args.timeout_ms < 0) return .{ .failure = invalid("timeout_ms must be non-negative") };
        const cmd: ?u8 = if (args.payload.len > 0) args.payload[0] else null;
        for (self.entries) |entry| {
            if (entry.op != .netlink_request or !matchesNum(entry.uint("protocol"), socket.protocol) or
                !matchesNum(entry.uint("type"), args.kind) or !matchesNum(entry.uint("flags"), args.flags)) continue;
            if (entry.uint("cmd")) |expected| if (cmd == null or expected != cmd.?) continue;
            if (entry.payload) |expected| if (!std.mem.eql(u8, expected, args.payload)) continue;
            if (entry.errno()) |code| return .{ .errno = code };
            const messages = try allocator.alloc(Message, entry.replies.len);
            for (entry.replies, messages) |reply, *message| message.* = .{
                .kind = reply.kind,
                .flags = reply.flags,
                .payload = reply.payload,
                .sequence = if (args.sequence == 0) 1 else args.sequence,
                .pid = 0,
            };
            return .{ .value = messages };
        }
        const command = if (cmd) |value| try allocator.print("{d}", .{value}) else "none";
        return .{ .failure = try self.noMatch(allocator, try allocator.print("netlink request protocol {d} type {d} flags {d} cmd {s}", .{ socket.protocol, args.kind, args.flags, command })) };
    }

    pub fn route(self: Fixture, allocator: std.mem.Allocator, args: route_net.RouteRequest, timeout_ms: i64) AllocError!Result(Acknowledgement) {
        if (timeout_ms < 1 or timeout_ms > 60_000) return .{ .failure = invalid("timeout_ms must be between 1 and 60000") };
        if (try args.refusal(allocator)) |message| return .{ .failure = invalid(message) };
        const flags = sentRouteFlags(args.flags);
        for (self.entries) |entry| {
            if (entry.op != .netlink_route_request or !matchesNum(entry.uint("type"), args.kind) or !matchesNum(entry.uint("flags"), flags)) continue;
            if (entry.payload) |expected| if (!std.mem.eql(u8, expected, args.payload)) continue;
            if (entry.errno()) |code| return .{ .errno = code };
            if (entry.datagrams.len == 0) return .{ .errno = 110 }; // Linux ETIMEDOUT
            return switch (args.recordedAcknowledgement(entry.datagrams[0], route_sequence, route_port_id)) {
                .acknowledged => |ack| .{ .value = .{ .errno = ack.errno, .sequence = ack.sequence, .port_id = ack.port, .request_type = args.kind } },
                .errno => |code| .{ .errno = @backingInt(code) },
                .refused => |failure| .{ .failure = .{ .kind = failure.kind, .message = failure.message } },
            };
        }
        return .{ .failure = try self.noMatch(allocator, try allocator.print("route-netlink request type {d} flags {d}", .{ args.kind, flags })) };
    }

    pub fn receive(self: Fixture, allocator: std.mem.Allocator, socket: *Socket, max: i64) AllocError!Result(Received) {
        if (max < 1 or max > max_receive) return .{ .failure = invalid("max_bytes must be between 1 and 67108864") };
        var index: usize = 0;
        for (self.entries) |entry| {
            if (entry.op != .netlink_event) continue;
            if (entry.uint("group")) |group| if (!socket.joined(@truncate(group))) continue;
            if (index != socket.delivered) {
                index += 1;
                continue;
            }
            if (entry.errno()) |code| {
                socket.delivered += 1;
                return .{ .errno = code };
            }
            const payload = entry.payload orelse "";
            if (payload.len > std.math.maxInt(u32) - wire.header_len) {
                socket.delivered += 1;
                return .{ .errno = 90 }; // Linux EMSGSIZE
            }
            const size = wire.header_len + payload.len;
            const limit: usize = @intCast(max);
            // The returned slice owns exactly its visible bytes, including
            // when the caller requests only a prefix of the header.
            var header: [wire.header_len]u8 = undefined;
            wire.encodeHeader(&header, @truncate(entry.uint("type") orelse 0), @truncate(entry.uint("flags") orelse 0), 0, 0, payload.len) catch unreachable;
            const data = try allocator.alloc(u8, @min(size, limit));
            const header_bytes = @min(header.len, data.len);
            @memcpy(data[0..header_bytes], header[0..header_bytes]);
            if (data.len > header.len) @memcpy(data[header.len..], payload[0 .. data.len - header.len]);
            // Commit a successful observation only after its backing bytes
            // exist. A failed allocation cannot eat the caller's next event.
            socket.delivered += 1;
            return .{ .value = .{ .data = data, .size = size, .flags = if (size > limit) 0x20 else 0 } };
        }
        return .{ .errno = 11 }; // Linux EAGAIN
    }
};

fn matchesNum(expected: ?u64, actual: u64) bool {
    return expected == null or expected.? == actual;
}

pub fn sentRouteFlags(flags: u16) u16 {
    // NLM_F_REQUEST and NLM_F_ACK; same flags grafted by actual RouteRequest.send.
    return flags | 5;
}

pub const Request = struct { kind: u16, flags: u16, payload: []const u8, sequence: u32 = 0, timeout_ms: i64 = 0 };
pub const Message = struct { kind: i64, flags: i64, payload: []const u8, sequence: u32, pid: u32 };
pub const Acknowledgement = struct { errno: u32, sequence: u32, port_id: u32, request_type: u16 };
pub const Received = struct {
    /// Exactly the allocated prefix, freed using this slice's own length.
    data: []const u8,
    /// Full datagram size before applying the caller's receive bound.
    size: usize,
    flags: i64,
    // The recorded kernel origin is netlink(0,0); ancillary rights are empty.
    port: u32 = 0,
    groups: u32 = 0,
    rights_closed: u32 = 0,
};

pub const Socket = struct {
    protocol: u32,
    groups: std.ArrayList(u32) = .empty,
    delivered: usize = 0,

    fn init(allocator: std.mem.Allocator, protocol: u32, mask: u32) AllocError!Socket {
        var socket: Socket = .{ .protocol = protocol };
        errdefer socket.deinit(allocator);
        for (0..32) |i| {
            if (mask & (@as(u32, 1) << @as(u5, @intCast(i))) != 0) try socket.groups.append(allocator, @intCast(i + 1));
        }
        return socket;
    }

    fn deinit(self: *Socket, allocator: std.mem.Allocator) void {
        self.groups.deinit(allocator);
    }

    fn joined(self: Socket, group: u32) bool {
        return std.mem.findScalar(u32, self.groups.items, group) != null;
    }

    pub fn option(self: *Socket, allocator: std.mem.Allocator, level: i64, name: i64, value: i64) AllocError!Result(void) {
        if (level != 270 or (name != 1 and name != 2)) return .{ .value = {} };
        const group = std.math.cast(u32, value) orelse return .{ .failure = invalid("group must be a positive id") };
        if (std.mem.findScalar(u32, self.groups.items, group)) |index| {
            if (name == 2) _ = self.groups.orderedRemove(index);
        } else if (name == 1) try self.groups.append(allocator, group);
        return .{ .value = {} };
    }

    /// The reference fake logs the timeout, but does not wait or change event order.
    pub fn timeout(_: *Socket, _: i64) Result(void) {
        return .{ .value = {} };
    }
};

/// Actual OS acquisition/observation belongs to the future adapter. Never
/// infer fake ownership from descriptor number, name text, or host fallback.
/// Only a matching identity admitted by that adapter may access state.
pub const Identity = struct { device: u64, inode: u64 };
const Owned = struct { identity: Identity, socket: Socket };
pub const Registry = struct {
    sockets: std.AutoHashMapUnmanaged(i32, Owned) = .empty,

    pub fn deinit(self: *Registry, allocator: std.mem.Allocator) void {
        var values = self.sockets.valueIterator();
        while (values.next()) |value| value.socket.deinit(allocator);
        self.sockets.deinit(allocator);
    }

    pub fn admit(self: *Registry, allocator: std.mem.Allocator, fd: i32, identity: Identity, protocol: u32, mask: u32) AllocError!void {
        var socket = try Socket.init(allocator, protocol, mask);
        errdefer socket.deinit(allocator);
        const found = try self.sockets.getOrPut(allocator, fd);
        if (found.found_existing) found.value_ptr.socket.deinit(allocator);
        found.value_ptr.* = .{ .identity = identity, .socket = socket };
    }

    pub fn lookup(self: *Registry, fd: i32, observed: ?Identity) ?*Socket {
        const identity = observed orelse return null;
        const item = self.sockets.getPtr(fd) orelse return null;
        if (!std.meta.eql(item.identity, identity)) return null;
        return &item.socket;
    }

    pub fn forget(self: *Registry, allocator: std.mem.Allocator, fd: i32, observed: ?Identity) void {
        if (self.lookup(fd, observed) == null) return;
        var item = self.sockets.fetchRemove(fd).?.value;
        item.socket.deinit(allocator);
    }
};

const testing = std.testing;

fn parseFixtureForTest(allocator: std.mem.Allocator, source: []const u8) !Fixture {
    return switch (try Fixture.load(allocator, "fixture.jsonl", source)) {
        .value => |value| value,
        else => error.TestUnexpectedResult,
    };
}

// Exact JSON Lines constructed by the pinned tests' install() calls.
// Source: tests/xsh/stdlib/linux_netlink_fake.xsh.
const requests =
    \\{"op":"genl_family","name":"nl80211","id":28}
    \\{"op":"genl_family","name":"absent","errno":2}
    \\{"op":"netlink_request","protocol":16,"type":28,"cmd":5,"flags":773,"replies":[{"type":28,"flags":2,"payload":"AQIDBA=="},{"type":28,"payload":"BQYHCA=="}]}
    \\{"op":"netlink_request","type":28,"cmd":31,"errno":1}
    \\{"op":"netlink_request","type":28,"payload":"BQYHCA==","replies":[]}
;

test "recorded generic requests match exact protocol flags command payload order and errno" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const fixture = try parseFixtureForTest(a, requests);
    try testing.expectEqual(@as(i64, 28), (try fixture.family(a, "nl80211")).value);
    try testing.expectEqual(@as(i32, 2), (try fixture.family(a, "absent")).errno);
    const unmatched = (try fixture.family(a, "other")).failure;
    try testing.expectEqualStrings(fake_kind, unmatched.kind);
    try testing.expectEqualStrings("fixture.jsonl: no recorded response for generic-netlink family `other`", unmatched.message);
    try testing.expectEqualStrings("invalid-argument", (try fixture.family(a, "")).failure.kind);

    var socket = try Socket.init(testing.allocator, 16, 0);
    defer socket.deinit(testing.allocator);
    const messages = (try fixture.request(a, &socket, .{ .kind = 28, .flags = 773, .payload = "\x05\x00\x00\x00" })).value;
    try testing.expectEqual(@as(usize, 2), messages.len);
    try testing.expectEqual(@as(i64, 28), messages[0].kind);
    try testing.expectEqual(@as(i64, 2), messages[0].flags);
    try testing.expectEqual(@as(u32, 1), messages[0].sequence);
    try testing.expectEqual(@as(u32, 0), messages[0].pid);
    try testing.expectEqualSlices(u8, "\x01\x02\x03\x04", messages[0].payload);
    try testing.expectEqual(@as(i64, 0), messages[1].flags);
    try testing.expectEqualSlices(u8, "\x05\x06\x07\x08", messages[1].payload);
    const explicit = (try fixture.request(a, &socket, .{ .kind = 28, .flags = 773, .payload = "\x05\x00\x00\x00", .sequence = 123 })).value;
    try testing.expectEqual(@as(u32, 123), explicit[1].sequence);
    try testing.expectEqual(@as(i32, 1), (try fixture.request(a, &socket, .{ .kind = 28, .flags = 5, .payload = "\x1f\x00\x00\x00" })).errno);
    try testing.expectEqual(@as(usize, 0), (try fixture.request(a, &socket, .{ .kind = 28, .flags = 5, .payload = "\x05\x06\x07\x08" })).value.len);
    try testing.expectEqualStrings(fake_kind, (try fixture.request(a, &socket, .{ .kind = 28, .flags = 5, .payload = "\x05\x06\x07\x09" })).failure.kind);
    try testing.expectEqualStrings("BQAAAA==", try encodePayload(a, "\x05\x00\x00\x00"));
}

test "recorded parser rejects malformed unknown binary replies and later malformed lines" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rows = [_]struct { text: []const u8, message: []const u8 }{
        .{ .text = "{\"op\":\"genl_family\",\"name\":\"x\",\"bogus\":1}", .message = "unknown field `bogus` for genl_family" },
        .{ .text = "{\"op\":\"netlink_request\",\"type\":1,\"payload\":\"***\"}", .message = "`payload` must be base64 text" },
        .{ .text = "{\"op\":\"other\"}", .message = "unknown op `other`" },
        .{ .text = "{\"op\":\"netlink_route_request\",\"datagrams\":[\"***\"]}", .message = "`datagrams` must be a list of base64 text" },
        .{ .text = "{\"op\":\"netlink_route_request\",\"replies\":[]}", .message = "unknown field `replies` for netlink_route_request" },
        .{ .text = "{\"op\":\"netlink_request\",\"replies\":[1]}", .message = "each reply must be a JSON object" },
        .{ .text = "{\"op\":\"netlink_request\",\"replies\":[{\"bad\":1}]}", .message = "unknown reply field `bad`" },
        .{ .text = "{\"op\":\"netlink_request\",\"replies\":[{\"payload\":\"***\"}]}", .message = "reply `payload` must be base64 text" },
        .{ .text = "{}", .message = "missing `op`" },
        .{ .text = "[]", .message = "each line must be a JSON object" },
        .{ .text = "{\"op\":\"network_dump\"}", .message = "`links` must be an errno or a list of base64 text" },
        .{ .text = "{", .message = "EndOfFile" },
    };
    for (rows) |row| {
        const failure = (try Fixture.load(a, "fixture.jsonl", row.text)).failure;
        try testing.expectEqualStrings(fake_kind, failure.kind);
        try testing.expect(std.mem.startsWith(u8, failure.message, "fixture.jsonl:1: "));
        try testing.expect(std.mem.find(u8, failure.message, row.message) != null);
    }
    const later = (try Fixture.load(a, "fixture.jsonl", requests ++ "\n\n{\"op\":\"other\"}")).failure;
    try testing.expectEqualStrings("fixture.jsonl:7: unknown op `other`", later.message);
    const duplicate = try parseFixtureForTest(a, "{\"op\":\"genl_family\",\"name\":\"x\",\"id\":2,\"id\":3}\n{\"op\":\"genl_family\",\"name\":\"x\",\"id\":4}");
    try testing.expectEqual(@as(i64, 3), (try duplicate.family(a, "x")).value);
    const missing = try parseFixtureForTest(a, "{\"op\":\"genl_family\",\"name\":\"x\"}");
    try testing.expectEqualStrings("fixture.jsonl: genl_family line for `x` has neither `id` nor `errno`", (try missing.family(a, "x")).failure.message);
}

const events =
    \\{"op":"netlink_event","type":28,"flags":0,"payload":"AQIDBA==","group":20}
    \\{"op":"netlink_event","type":28,"flags":2,"payload":"BQYHCA==","group":21}
    \\{"op":"netlink_event","type":29,"payload":"AQIDBA=="}
    \\{"op":"netlink_event","errno":104}
;

test "recorded multicast delivery consumes per socket including errno and never reaches live transport" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const fixture = try parseFixtureForTest(a, events);
    var registry: Registry = .{};
    defer registry.deinit(testing.allocator);
    const first: Identity = .{ .device = 1, .inode = 10 };
    const other: Identity = .{ .device = 1, .inode = 11 };
    const third: Identity = .{ .device = 1, .inode = 12 };
    try registry.admit(testing.allocator, 7, first, 16, 0);
    try registry.admit(testing.allocator, 8, other, 16, 0);
    try registry.admit(testing.allocator, 9, third, 16, 524288);
    const socket = registry.lookup(7, first).?;
    _ = try socket.option(testing.allocator, 270, 1, 21);
    _ = try socket.option(testing.allocator, 270, 1, 21);
    _ = socket.timeout(1000);
    const one = (try fixture.receive(a, socket, 4096)).value;
    try testing.expectEqual(@as(usize, 20), one.data.len);
    try testing.expectEqual(@as(u16, 28), std.mem.readInt(u16, one.data[4..6], .little));
    try testing.expectEqual(@as(u16, 2), std.mem.readInt(u16, one.data[6..8], .little));
    try testing.expectEqualSlices(u8, "\x05\x06\x07\x08", one.data[16..20]);
    try testing.expectEqual(@as(u32, 0), one.port);
    try testing.expectEqual(@as(u32, 0), one.groups);
    const two = (try fixture.receive(a, socket, 4096)).value;
    try testing.expectEqual(@as(u16, 29), std.mem.readInt(u16, two.data[4..6], .little));
    try testing.expectEqual(@as(i32, 104), (try fixture.receive(a, socket, 4096)).errno);
    try testing.expectEqual(@as(i32, 11), (try fixture.receive(a, socket, 4096)).errno);
    try testing.expectEqual(@as(i32, 11), (try fixture.receive(a, socket, 4096)).errno);
    try testing.expectEqual(@as(usize, 3), socket.delivered);

    const ungrouped = (try fixture.receive(a, registry.lookup(8, other).?, 4096)).value;
    try testing.expectEqual(@as(u16, 29), std.mem.readInt(u16, ungrouped.data[4..6], .little));
    const cut = (try fixture.receive(a, registry.lookup(9, third).?, 8)).value;
    try testing.expectEqual(@as(usize, 8), cut.data.len);
    try testing.expectEqual(@as(usize, 20), cut.size);
    try testing.expectEqual(@as(i64, 32), cut.flags);

    try testing.expectEqualStrings("invalid-argument", (try fixture.receive(a, socket, 0)).failure.kind);
    try testing.expectEqualStrings("invalid-argument", (try socket.option(testing.allocator, 270, 1, -1)).failure.kind);
    _ = try socket.option(testing.allocator, 270, 2, 21);
    try testing.expect(!socket.joined(21));
    try testing.expect(registry.lookup(7, null) == null);
    try testing.expect(registry.lookup(7, other) == null);
    registry.forget(testing.allocator, 7, other);
    try testing.expect(registry.lookup(7, first) != null);
    registry.forget(testing.allocator, 7, first);
    try testing.expect(registry.lookup(7, first) == null);
    try registry.admit(testing.allocator, 7, other, 16, 0);
    try testing.expect(registry.lookup(7, first) == null);
    const reused = registry.lookup(7, other).?;
    try testing.expectEqual(@as(usize, 0), reused.delivered);
    try testing.expectEqual(@as(u16, 29), std.mem.readInt(u16, (try fixture.receive(a, reused, 4096)).value.data[4..6], .little));
}

fn replyMessage(allocator: std.mem.Allocator, kind: u16, flags: u16, seq: u32, port: u32, payload: []const u8) ![]u8 {
    const bytes = try allocator.alloc(u8, wire.header_len + payload.len);
    try wire.encodeHeader(bytes, kind, flags, seq, port, payload.len);
    @memcpy(bytes[wire.header_len..], payload);
    return bytes;
}

const address = "\x02\x18\x00\x00\x05\x00\x00\x00";
const route_args: route_net.RouteRequest = .{ .kind = 20, .flags = 1536, .payload = address };

fn ackPayload(allocator: std.mem.Allocator, code: i32, kind: u16, seq: u32, port: u32) ![]u8 {
    const payload = try allocator.alloc(u8, 20);
    std.mem.writeInt(i32, payload[0..4], code, .little);
    try wire.encodeHeader(payload[4..20], kind, 1541, seq, port, 0);
    return payload;
}

fn ackBytes(allocator: std.mem.Allocator, code: i32, kind: u16, seq: u32, port: u32) ![]u8 {
    return replyMessage(allocator, 2, 256, seq, port, try ackPayload(allocator, code, kind, seq, port));
}

fn routeFixture(allocator: std.mem.Allocator, datagram: []const u8) !Fixture {
    const text = try allocator.print("{{\"op\":\"netlink_route_request\",\"type\":20,\"flags\":1541,\"payload\":\"{s}\",\"datagrams\":[\"{s}\"]}}", .{
        try encodePayload(allocator, address), try encodePayload(allocator, datagram),
    });
    return parseFixtureForTest(allocator, text);
}

test "recorded route acknowledgement uses strict production decoder for pinned malformed and size controls" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const good = try ackBytes(a, 0, 20, 1, 4242);
    const valid = (try (try routeFixture(a, good)).route(a, route_args, 1000)).value;
    try testing.expectEqualDeep(Acknowledgement{ .errno = 0, .sequence = 1, .port_id = 4242, .request_type = 20 }, valid);
    const refused = (try (try routeFixture(a, try ackBytes(a, -17, 20, 1, 4242))).route(a, route_args, 1000)).value;
    try testing.expectEqual(@as(u32, 17), refused.errno);
    const sequence_payload = try ackPayload(a, 0, 20, 1, 4242);
    const cases = [_]struct { bytes: []const u8, kind: []const u8 }{
        .{ .bytes = try replyMessage(a, 2, 256, 2, 4242, sequence_payload), .kind = "linux-netlink-wrong-sequence" },
        .{ .bytes = try replyMessage(a, 2, 256, 1, 4242, try ackPayload(a, 0, 20, 2, 4242)), .kind = "linux-netlink-wrong-sequence" },
        .{ .bytes = try replyMessage(a, 2, 256, 1, 4243, sequence_payload), .kind = "linux-netlink-wrong-port" },
        .{ .bytes = try replyMessage(a, 2, 256, 1, 4242, try ackPayload(a, 0, 20, 1, 4243)), .kind = "linux-netlink-wrong-port" },
        .{ .bytes = try replyMessage(a, 2, 2, 1, 4242, sequence_payload), .kind = "linux-netlink-multipart-reply" },
        .{ .bytes = try replyMessage(a, 3, 0, 1, 4242, "\x00\x00\x00\x00"), .kind = "linux-netlink-multipart-reply" },
        .{ .bytes = try std.mem.concat(a, u8, &.{ good, good }), .kind = "linux-netlink-multipart-reply" },
        .{ .bytes = "", .kind = "linux-netlink-malformed-reply" },
        .{ .bytes = good[0..10], .kind = "linux-netlink-malformed-reply" },
        .{ .bytes = try replyMessage(a, 2, 256, 1, 4242, &(@as([12]u8, @splat(0)))), .kind = "linux-netlink-malformed-reply" },
        .{ .bytes = try std.mem.concat(a, u8, &.{ "\x2c\x00\x00\x00", good[4..] }), .kind = "linux-netlink-malformed-reply" },
        .{ .bytes = try std.mem.concat(a, u8, &.{ "\x08\x00\x00\x00", good[4..] }), .kind = "linux-netlink-malformed-reply" },
        .{ .bytes = try replyMessage(a, 20, 0, 1, 4242, address), .kind = "linux-netlink-malformed-reply" },
        .{ .bytes = try ackBytes(a, 17, 20, 1, 4242), .kind = "linux-netlink-malformed-reply" },
        .{ .bytes = try replyMessage(a, 2, 512, 1, 4242, sequence_payload), .kind = "linux-netlink-malformed-reply" },
        .{ .bytes = try ackBytes(a, 0, 18, 1, 4242), .kind = "linux-netlink-malformed-reply" },
        .{ .bytes = try std.mem.concat(a, u8, &.{ good, "\x01\x02" }), .kind = "linux-netlink-malformed-reply" },
    };
    for (cases) |item| try testing.expectEqualStrings(item.kind, (try (try routeFixture(a, item.bytes)).route(a, route_args, 1000)).failure.kind);
    const at_limit = try a.alloc(u8, 16 * 1024 + 20 - 16);
    @memset(at_limit, 0);
    @memcpy(at_limit[0..20], sequence_payload);
    try testing.expectEqual(@as(u32, 0), (try (try routeFixture(a, try replyMessage(a, 2, 256, 1, 4242, at_limit))).route(a, route_args, 1000)).value.errno);
    const over = try a.alloc(u8, at_limit.len + 1);
    @memset(over, 0);
    @memcpy(over[0..20], sequence_payload);
    try testing.expectEqualStrings("linux-netlink-oversized-reply", (try (try routeFixture(a, try replyMessage(a, 2, 256, 1, 4242, over))).route(a, route_args, 1000)).failure.kind);

    const silent = try parseFixtureForTest(a, "{\"op\":\"netlink_route_request\",\"type\":20,\"datagrams\":[]}");
    try testing.expectEqual(@as(i32, 110), (try silent.route(a, route_args, 1000)).errno);
    const blocked = try parseFixtureForTest(a, "{\"op\":\"netlink_route_request\",\"type\":20,\"errno\":105}");
    try testing.expectEqual(@as(i32, 105), (try blocked.route(a, route_args, 1000)).errno);
    const other = try parseFixtureForTest(a, "{\"op\":\"netlink_route_request\",\"type\":18,\"datagrams\":[]}");
    try testing.expectEqualStrings("fixture.jsonl: no recorded response for route-netlink request type 20 flags 1541", (try other.route(a, route_args, 1000)).failure.message);
    try testing.expectEqualStrings("invalid-argument", (try silent.route(a, route_args, 0)).failure.kind);
    try testing.expectEqualStrings("invalid-argument", (try silent.route(a, route_args, 60001)).failure.kind);
    try testing.expectEqualStrings("invalid-argument", (try silent.route(a, .{ .kind = 3, .flags = 0, .payload = "" }, 1000)).failure.kind);
    try testing.expectEqualStrings("invalid-argument", (try silent.route(a, .{ .kind = 20, .flags = 768, .payload = address }, 1000)).failure.kind);
    try testing.expectEqualStrings("invalid-argument", (try silent.route(a, .{ .kind = 20, .flags = 8, .payload = address }, 1000)).failure.kind);
    try testing.expectEqual(@as(u16, 1541), sentRouteFlags(route_args.flags));
}

fn fixtureUnderAllocator(allocator: std.mem.Allocator) !void {
    // All parsed values, decoded records and diagnostics belong to the
    // short-lived arena. Sweep failures in its own backing allocations and
    // require every failed parse or operation to release that arena.
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const fixture = try parseFixtureForTest(a, requests ++ "\n" ++ events);
    try testing.expectEqual(@as(i64, 28), (try fixture.family(a, "nl80211")).value);
    try testing.expectEqualStrings(fake_kind, (try fixture.family(a, "missing")).failure.kind);
    const malformed = (try Fixture.load(a, "fixture.jsonl", requests ++ "\n{")).failure;
    try testing.expect(std.mem.find(u8, malformed.message, "EndOfFile") != null);
    const unknown = (try Fixture.load(a, "fixture.jsonl", requests ++ "\n{\"op\":\"unknown\"}")).failure;
    try testing.expect(std.mem.find(u8, unknown.message, "unknown op") != null);
    const binary = (try Fixture.load(a, "fixture.jsonl", "{\"op\":\"netlink_request\",\"payload\":\"***\"}")).failure;
    try testing.expect(std.mem.find(u8, binary.message, "base64") != null);
    const good = try ackBytes(a, 0, 20, 1, 4242);
    const route_fixture = try routeFixture(a, good);
    try testing.expectEqual(@as(u32, 0), (try route_fixture.route(a, route_args, 1000)).value.errno);
    const missing_route = (try fixture.route(a, route_args, 1000)).failure;
    try testing.expectEqualStrings(fake_kind, missing_route.kind);
    const invalid_route = (try fixture.route(a, .{ .kind = 3, .flags = 0, .payload = "" }, 1000)).failure;
    try testing.expectEqualStrings("invalid-argument", invalid_route.kind);
}

test "recorded fixture arena releases all backing allocations on failure" {
    try testing.checkAllAllocationFailures(testing.allocator, fixtureUnderAllocator, .{});
}

fn registryUnderAllocator(allocator: std.mem.Allocator) !void {
    var registry: Registry = .{};
    defer registry.deinit(allocator);
    const before: Identity = .{ .device = 1, .inode = 10 };
    const after: Identity = .{ .device = 1, .inode = 11 };
    registry.admit(allocator, 7, before, 16, 524288) catch |err| {
        try testing.expect(registry.lookup(7, before) == null);
        try testing.expectEqual(@as(usize, 0), @as(usize, registry.sockets.count()));
        return err;
    };
    registry.lookup(7, before).?.delivered = 2;
    // Reusing an fd must keep the old admitted identity and event cursor
    // intact if allocating the replacement socket fails.
    registry.admit(allocator, 7, after, 16, 1048576) catch |err| {
        const original = registry.lookup(7, before).?;
        try testing.expect(original.joined(20));
        try testing.expect(!original.joined(21));
        try testing.expectEqual(@as(usize, 2), original.delivered);
        try testing.expect(registry.lookup(7, after) == null);
        return err;
    };
    const socket = registry.lookup(7, after).?;
    try testing.expectEqual(@as(usize, 0), socket.delivered);
    try testing.expect(socket.joined(21));
    try testing.expect(registry.lookup(7, before) == null);

    // Fill the existing capacity without allocating so the next novel
    // membership necessarily exercises its own allocation-failure path.
    var group: i64 = 100;
    while (socket.groups.items.len < socket.groups.capacity) : (group += 1) {
        try testing.expect((try socket.option(allocator, 270, 1, group)) == .value);
    }
    const count = socket.groups.items.len;
    const fresh_group: u32 = @intCast(group);
    const option_result = socket.option(allocator, 270, 1, group) catch |err| {
        try testing.expectEqual(count, socket.groups.items.len);
        try testing.expect(!socket.joined(fresh_group));
        try testing.expect(socket.joined(21));
        try testing.expectEqual(@as(usize, 0), socket.delivered);
        return err;
    };
    try testing.expect(option_result == .value);
    try testing.expect(socket.joined(fresh_group));
    try testing.expectEqual(count + 1, socket.groups.items.len);
    try testing.expect((try socket.option(allocator, 270, 1, group)) == .value);
    try testing.expectEqual(count + 1, socket.groups.items.len);
    registry.forget(allocator, 7, after);
    try testing.expectEqual(@as(usize, 0), @as(usize, registry.sockets.count()));
}

test "recorded registry admission replacement and membership survive allocation failure" {
    try testing.checkAllAllocationFailures(testing.allocator, registryUnderAllocator, .{});
}

fn replayUnderAllocator(allocator: std.mem.Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const fixture = try parseFixtureForTest(arena.allocator(), requests ++ "\n" ++ events);
    var socket = try Socket.init(testing.allocator, 16, 1048576);
    defer socket.deinit(testing.allocator);

    const args: Request = .{ .kind = 28, .flags = 773, .payload = "\x05\x00\x00\x00" };
    const reply = fixture.request(allocator, &socket, args) catch |err| {
        try testing.expectEqual(@as(usize, 0), socket.delivered);
        const retry = (try fixture.request(arena.allocator(), &socket, args)).value;
        try testing.expectEqual(@as(usize, 2), retry.len);
        return err;
    };
    const messages = reply.value;
    defer allocator.free(messages);
    try testing.expectEqual(@as(usize, 2), messages.len);
    try testing.expectEqual(@as(usize, 0), socket.delivered);

    const received = fixture.receive(allocator, &socket, 4096) catch |err| {
        // Allocation failure must not advance the cursor. Recover the same
        // event immediately with the independent, non-failing fixture arena.
        try testing.expectEqual(@as(usize, 0), socket.delivered);
        const retry = (try fixture.receive(arena.allocator(), &socket, 4096)).value;
        try testing.expectEqualSlices(u8, "\x05\x06\x07\x08", retry.data[16..20]);
        return err;
    };
    const first = received.value;
    defer allocator.free(first.data); // untruncated: this is the whole allocation
    try testing.expectEqualSlices(u8, "\x05\x06\x07\x08", first.data[16..20]);
    try testing.expectEqual(@as(usize, 1), socket.delivered);
    const second = fixture.receive(allocator, &socket, 4096) catch |err| {
        try testing.expectEqual(@as(usize, 1), socket.delivered);
        const retry = (try fixture.receive(arena.allocator(), &socket, 4096)).value;
        try testing.expectEqualSlices(u8, "\x01\x02\x03\x04", retry.data[16..20]);
        return err;
    };
    defer allocator.free(second.value.data);
    try testing.expectEqual(@as(usize, 2), socket.delivered);
    // A recorded errno is itself an observation, not an allocation failure.
    try testing.expectEqual(@as(i32, 104), (try fixture.receive(allocator, &socket, 4096)).errno);
    try testing.expectEqual(@as(usize, 3), socket.delivered);
    try testing.expectEqual(@as(i32, 11), (try fixture.receive(allocator, &socket, 4096)).errno);
    try testing.expectEqual(@as(usize, 3), socket.delivered);
    const encoded = try encodePayload(allocator, "\x05\x00\x00\x00");
    defer allocator.free(encoded);
    try testing.expectEqualStrings("BQAAAA==", encoded);
}

test "recorded receive request and payload allocations retain cursor and ownership on failure" {
    try testing.checkAllAllocationFailures(testing.allocator, replayUnderAllocator, .{});
}

fn expectReceivedPrefix(received: Received, limit: usize) !void {
    // Pinned recorded event: type 28, flags 2, 4 payload bytes. The message
    // length in the wire header and result size remain 20 even if the header
    // itself is truncated. The independently specified expected bytes also
    // exercise every partial-header/payload copy boundary.
    const datagram = "\x14\x00\x00\x00\x1c\x00\x02\x00\x00\x00\x00\x00\x00\x00\x00\x00\x05\x06\x07\x08";
    try testing.expectEqual(@as(usize, 20), received.size);
    try testing.expectEqualSlices(u8, datagram[0..@min(limit, datagram.len)], received.data);
    try testing.expectEqual(@as(i64, if (limit < datagram.len) 0x20 else 0), received.flags);
    try testing.expectEqual(@as(u32, 0), received.port);
    try testing.expectEqual(@as(u32, 0), received.groups);
    try testing.expectEqual(@as(u32, 0), received.rights_closed);
}

fn truncatedReceiveUnderAllocator(allocator: std.mem.Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const fixture = try parseFixtureForTest(arena.allocator(), events);
    for ([_]usize{ 1, 8, 15, 16, 17, 19, 20, 21 }) |limit| {
        var socket = try Socket.init(testing.allocator, 16, 1048576);
        defer socket.deinit(testing.allocator);
        // Validation is non-consuming, including the lower and upper bounds.
        try testing.expectEqualStrings("invalid-argument", (try fixture.receive(allocator, &socket, 0)).failure.kind);
        try testing.expectEqualStrings("invalid-argument", (try fixture.receive(allocator, &socket, max_receive + 1)).failure.kind);
        try testing.expectEqual(@as(usize, 0), socket.delivered);
        const result = fixture.receive(allocator, &socket, @intCast(limit)) catch |err| {
            try testing.expectEqual(@as(usize, 0), socket.delivered);
            // The failed prefix allocation must not consume or alter the
            // event. Retry that very receive with the independent arena.
            const retry = (try fixture.receive(arena.allocator(), &socket, @intCast(limit))).value;
            try expectReceivedPrefix(retry, limit);
            try testing.expectEqual(@as(usize, 1), socket.delivered);
            return err;
        };
        const received = result.value;
        // Free the returned visible slice directly with the failing
        // allocator. The underlying testing allocator rejects a wrong
        // allocation length, rather than the arena hiding a lost tail.
        defer allocator.free(received.data);
        try expectReceivedPrefix(received, limit);
        try testing.expectEqual(@as(usize, 1), socket.delivered);
    }
}

test "recorded truncated receive owns its exact visible prefix on allocation failure" {
    try testing.checkAllAllocationFailures(testing.allocator, truncatedReceiveUnderAllocator, .{});
}
