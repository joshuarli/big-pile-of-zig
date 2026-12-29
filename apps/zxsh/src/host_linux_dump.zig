//! `linux.network_dump`: the kernel's links, addresses, routes and rules, read from four
//! route-netlink dumps. Each record's fields carry the names that the script reads.
const std = @import("std");
const linux = std.os.linux;
const LinuxSocket = @import("host_net.zig").LinuxSocket;
const Allocator = std.mem.Allocator;
const E = std.posix.E;

pub const Attribute = struct { data: []const u8, kind: u16 };

pub const Link = struct {
    address: ?[]const u8 = null,
    attributes: []const Attribute = &.{},
    broadcast: ?[]const u8 = null,
    flags: u32 = 0,
    hardware_type: u16 = 0,
    ifindex: i32 = 0,
    kind: ?[]const u8 = null,
    lower_ifindex: ?u32 = null,
    master_ifindex: ?u32 = null,
    mtu: ?u32 = null,
    name: ?[]const u8 = null,
    name_bytes: ?[]const u8 = null,
    operstate: ?u8 = null,
    rx_bytes: ?u64 = null,
    tx_bytes: ?u64 = null,
};

pub const Address = struct {
    address: ?[]const u8 = null,
    attributes: []const Attribute = &.{},
    broadcast: ?[]const u8 = null,
    family: []const u8 = "",
    flags: u32 = 0,
    ifindex: u32 = 0,
    label: ?[]const u8 = null,
    local: ?[]const u8 = null,
    preferred_lifetime_seconds: ?u32 = null,
    prefix_length: u8 = 0,
    scope: u8 = 0,
    valid_lifetime_seconds: ?u32 = null,
};

pub const Nexthop = struct { flags: u8, gateway: ?[]const u8 = null, hops: u8, ifindex: i32 };

pub const Route = struct {
    attributes: []const Attribute = &.{},
    destination: ?[]const u8 = null,
    destination_prefix_length: u8 = 0,
    family: []const u8 = "",
    flags: u32 = 0,
    gateway: ?[]const u8 = null,
    input_ifindex: ?u32 = null,
    nexthops: []const Nexthop = &.{},
    output_ifindex: ?u32 = null,
    preferred_source: ?[]const u8 = null,
    priority: ?u32 = null,
    protocol: u8 = 0,
    route_type: u8 = 0,
    scope: u8 = 0,
    source: ?[]const u8 = null,
    source_prefix_length: u8 = 0,
    table: u32 = 0,
    tos: u8 = 0,
};

pub const Rule = struct {
    action: u8 = 0,
    attributes: []const Attribute = &.{},
    destination: ?[]const u8 = null,
    destination_prefix_length: u8 = 0,
    family: []const u8 = "",
    flags: u32 = 0,
    fwmark: ?u32 = null,
    fwmask: ?u32 = null,
    input_name: ?[]const u8 = null,
    output_name: ?[]const u8 = null,
    priority: ?u32 = null,
    source: ?[]const u8 = null,
    source_prefix_length: u8 = 0,
    table: u32 = 0,
};

/// Something that the snapshot does not show, and why.
pub const Issue = struct { errno: ?u16 = null, error_kind: []const u8, message: []const u8, object: []const u8, state: []const u8 };

pub const Snapshot = struct {
    addresses: []const Address,
    enumeration_succeeded: bool,
    issues: []const Issue,
    links: []const Link,
    routes: []const Route,
    rules: []const Rule,
    state: []const u8,
};

const Failure = union(enum) {
    malformed: []const u8,
    limited: []const u8,
    truncated: []const u8,
    interrupted,
    deadline,
    kernel: E,
    io: E,

    fn issue(self: Failure, arena: Allocator, object: []const u8) error{OutOfMemory}!Issue {
        return switch (self) {
            .malformed => |message| .{ .error_kind = "malformed", .state = "malformed", .message = message, .object = object },
            .limited => |message| .{ .error_kind = "limit", .state = "limited", .message = message, .object = object },
            .truncated => |message| .{ .error_kind = "truncated", .state = "truncated", .message = message, .object = object },
            .interrupted => .{ .error_kind = "interrupted", .state = "interrupted", .message = "kernel interrupted the netlink dump", .object = object },
            .deadline => .{ .error_kind = "io", .state = "limited", .message = "netlink dump exceeded its three-second deadline", .object = object },
            .kernel, .io => |code| .{
                .errno = @backingInt(code),
                .error_kind = if (self == .kernel) "kernel" else "io",
                .state = switch (code) {
                    .ACCES, .PERM => "permission_denied",
                    .AFNOSUPPORT, .PROTONOSUPPORT, .NOSYS, .OPNOTSUPP => "unsupported",
                    .TIMEDOUT => "limited",
                    else => if (self == .kernel) "kernel_error" else "io_error",
                },
                .message = try std.fmt.allocPrint(arena, "{s} (os error {d})", .{ std.mem.span(strerror(@backingInt(code))), @backingInt(code) }),
                .object = object,
            },
        };
    }
};

extern "c" fn strerror(c_int) [*:0]const u8;

const header_len = 16;
const attribute_header_len = 4;
const max_datagram = 1024 * 1024;
const max_bytes = 8 * 1024 * 1024;
const max_messages = 65_536;
const max_datagrams = 4096;
const deadline_ms = 3000;
/// A dump that changes under the reader is taken once more.
const attempts = 2;
/// The largest integer that JSON readers keep exact.
const max_counter = (1 << 53) - 1;

const Kind = enum {
    link,
    address,
    route,
    rule,

    fn request(self: Kind) u16 {
        return switch (self) {
            .link => 18,
            .address => 22,
            .route => 26,
            .rule => 34,
        };
    }

    fn response(self: Kind) u16 {
        return self.request() - 2;
    }

    fn payloadLen(self: Kind) usize {
        return switch (self) {
            .link => 16,
            .address => 8,
            .route, .rule => 12,
        };
    }
};

fn half(bytes: []const u8, offset: usize) u16 {
    return std.mem.readInt(u16, bytes[offset..][0..2], .native);
}

fn word(bytes: []const u8, offset: usize) u32 {
    return std.mem.readInt(u32, bytes[offset..][0..4], .native);
}

fn padding(bytes: []const u8) bool {
    return std.mem.indexOfNone(u8, bytes, "\x00") == null;
}

/// The messages of one dump, checked as they arrive.
const Dump = struct {
    kind: Kind,
    sequence: u32,
    port: u32,
    failure: ?Failure = null,
    bytes: usize = 0,
    count: usize = 0,
    datagrams: usize = 0,
    complete: bool = false,
    interrupted: bool = false,
    payloads: std.ArrayList([]const u8) = .empty,

    fn fail(self: *Dump, failure: Failure) error{Refused} {
        self.failure = failure;
        return error.Refused;
    }

    fn malformed(self: *Dump, reason: []const u8) error{Refused} {
        return self.fail(.{ .malformed = reason });
    }

    fn push(self: *Dump, arena: Allocator, datagram: []const u8) error{ OutOfMemory, Refused }!void {
        if (self.complete) return self.malformed("data arrived after the dump terminator");
        self.datagrams += 1;
        self.bytes += datagram.len;
        if (self.datagrams > max_datagrams or self.bytes > max_bytes) return self.fail(.{ .limited = "netlink dump exceeded its size limit" });
        var rest = datagram;
        while (rest.len != 0) {
            if (self.complete) {
                if (padding(rest)) return;
                return self.malformed("data followed the netlink dump terminator");
            }
            if (rest.len < header_len) {
                if (padding(rest)) return;
                return self.malformed("netlink message header is truncated");
            }
            const length = word(rest, 0);
            if (length < header_len or length > rest.len) return self.malformed("netlink message length is invalid");
            const kind = half(rest, 4);
            const flags = half(rest, 6);
            if (word(rest, 8) != self.sequence) return self.malformed("netlink response sequence does not match");
            if (word(rest, 12) != self.port) return self.malformed("netlink response port id does not match");
            if (flags & 0x10 != 0) self.interrupted = true;
            self.count += 1;
            if (self.count > max_messages) return self.fail(.{ .limited = "netlink dump exceeded its message limit" });
            try self.message(arena, kind, flags, rest[header_len..length]);
            const aligned = std.mem.alignForward(usize, length, 4);
            if (aligned > rest.len and length != rest.len) return self.malformed("netlink message padding is truncated");
            rest = rest[@min(aligned, rest.len)..];
        }
    }

    fn message(self: *Dump, arena: Allocator, kind: u16, flags: u16, payload: []const u8) error{ OutOfMemory, Refused }!void {
        switch (kind) {
            1 => {},
            4 => return self.fail(.{ .truncated = "kernel reported a netlink receive overrun" }),
            2 => {
                if (payload.len < 20) return self.malformed("netlink error acknowledgment is truncated");
                if (half(payload, 8) != self.kind.request() or word(payload, 12) != self.sequence or word(payload, 16) != self.port)
                    return self.malformed("netlink acknowledgment does not match its request");
                try self.status(payload, "netlink error code is positive", "netlink error code is outside the supported range");
            },
            3 => {
                if (payload.len != 0) {
                    if (payload.len < 4) return self.malformed("netlink dump status is truncated");
                    try self.status(payload, "netlink dump status is positive", "netlink dump status is outside the supported range");
                }
                self.complete = true;
            },
            else => {
                if (kind != self.kind.response()) return self.malformed("unexpected message type in netlink dump");
                if (flags & 2 == 0) return self.malformed("netlink dump item is missing the multipart flag");
                try self.payloads.append(arena, try arena.dupe(u8, payload));
            },
        }
    }

    fn status(self: *Dump, payload: []const u8, positive: []const u8, range: []const u8) error{Refused}!void {
        const code: i32 = @bitCast(word(payload, 0));
        if (code == 0) return;
        if (code > 0) return self.malformed(positive);
        const number = std.math.cast(u16, @abs(code)) orelse return self.malformed(range);
        return self.fail(.{ .kernel = @fromBackingInt(@intCast(number)) });
    }
};

const Bad = error{ OutOfMemory, Malformed };

/// Reads the payload of one message; `reason` says what was wrong with it.
const Reader = struct {
    arena: Allocator,
    reason: []const u8 = "",

    fn bad(self: *Reader, reason: []const u8) error{Malformed} {
        self.reason = reason;
        return error.Malformed;
    }

    fn attributes(self: *Reader, bytes: []const u8) Bad![]const Attribute {
        var found: std.ArrayList(Attribute) = .empty;
        var rest = bytes;
        while (rest.len != 0) {
            if (rest.len < attribute_header_len) {
                if (padding(rest)) break;
                return self.bad("netlink attribute header is truncated");
            }
            const length = half(rest, 0);
            if (length < attribute_header_len or length > rest.len) return self.bad("netlink attribute length is invalid");
            try found.append(self.arena, .{ .kind = half(rest, 2), .data = rest[attribute_header_len..length] });
            const aligned = std.mem.alignForward(usize, length, 4);
            if (aligned > rest.len and length != rest.len) return self.bad("netlink attribute padding is truncated");
            rest = rest[@min(aligned, rest.len)..];
        }
        return found.items;
    }

    fn int(self: *Reader, attribute: Attribute) Bad!u32 {
        if (attribute.data.len != 4) return self.bad("integer netlink attribute has an invalid size");
        return word(attribute.data, 0);
    }

    fn checkIp(self: *Reader, family: u8, data: []const u8) Bad!void {
        if (family == linux.AF.INET and data.len != 4) return self.bad("IPv4 netlink address has an invalid size");
        if (family == linux.AF.INET6 and data.len != 16) return self.bad("IPv6 netlink address has an invalid size");
    }

    fn checkPrefix(self: *Reader, family: u8, length: u8) Bad!void {
        if (family == linux.AF.INET and length > 32) return self.bad("IPv4 prefix length exceeds 32 bits");
        if (family == linux.AF.INET6 and length > 128) return self.bad("IPv6 prefix length exceeds 128 bits");
    }

    /// The text of an address, or null for a family that has none.
    fn ipText(self: *Reader, family: u8, data: []const u8) error{OutOfMemory}!?[]const u8 {
        if (family == linux.AF.INET and data.len == 4) {
            const v4 = try std.fmt.allocPrint(self.arena, "{d}.{d}.{d}.{d}", .{ data[0], data[1], data[2], data[3] });
            return v4;
        }
        if (family == linux.AF.INET6 and data.len == 16) {
            const v6 = try std.fmt.allocPrint(self.arena, "{f}", .{std.Io.net.Ip6Address.Unresolved{ .bytes = data[0..16].*, .interface_name = null }});
            return v6;
        }
        return null;
    }

    fn ip(self: *Reader, family: u8, data: []const u8) Bad!?[]const u8 {
        try self.checkIp(family, data);
        return self.ipText(family, data);
    }

    fn familyName(self: *Reader, family: u8) error{OutOfMemory}![]const u8 {
        if (family == linux.AF.INET) return "inet";
        if (family == linux.AF.INET6) return "inet6";
        return std.fmt.allocPrint(self.arena, "af_{d}", .{family});
    }

    fn link(self: *Reader, payload: []const u8) Bad!Link {
        if (payload.len < 16) return self.bad("link message header is truncated");
        var result: Link = .{ .hardware_type = half(payload, 2), .ifindex = @bitCast(word(payload, 4)), .flags = word(payload, 8), .attributes = try self.attributes(payload[16..]) };
        for (result.attributes) |attribute| switch (attribute.kind & 0x3fff) {
            1 => result.address = attribute.data,
            2 => result.broadcast = attribute.data,
            3 => {
                if (attribute.data.len == 0) return self.bad("interface name attribute is empty");
                result.name_bytes = attribute.data;
                result.name = text(attribute.data);
            },
            4 => result.mtu = try self.int(attribute),
            5 => result.lower_ifindex = try self.int(attribute),
            10 => result.master_ifindex = try self.int(attribute),
            16 => {
                if (attribute.data.len != 1) return self.bad("interface operational-state attribute has an invalid size");
                result.operstate = attribute.data[0];
            },
            18 => for (try self.attributes(attribute.data)) |nested| if (nested.kind & 0x3fff == 1) {
                result.kind = text(nested.data);
                break;
            },
            23 => {
                if (attribute.data.len < 32) return self.bad("interface statistics attribute is truncated");
                result.rx_bytes = std.mem.readInt(u64, attribute.data[16..24], .native);
                result.tx_bytes = std.mem.readInt(u64, attribute.data[24..32], .native);
            },
            else => {},
        };
        return result;
    }

    fn address(self: *Reader, payload: []const u8) Bad!Address {
        if (payload.len < 8) return self.bad("address message header is truncated");
        const family = payload[0];
        var result: Address = .{
            .family = try self.familyName(family),
            .prefix_length = payload[1],
            .flags = payload[2],
            .scope = payload[3],
            .ifindex = word(payload, 4),
            .attributes = try self.attributes(payload[8..]),
        };
        try self.checkPrefix(family, result.prefix_length);
        for (result.attributes) |attribute| switch (attribute.kind & 0x3fff) {
            1 => result.address = try self.ip(family, attribute.data),
            2 => result.local = try self.ip(family, attribute.data),
            3 => result.label = text(attribute.data),
            4 => result.broadcast = try self.ip(family, attribute.data),
            6 => {
                if (attribute.data.len != 16) return self.bad("address cache-information attribute has an invalid size");
                result.preferred_lifetime_seconds = word(attribute.data, 0);
                result.valid_lifetime_seconds = word(attribute.data, 4);
            },
            8 => result.flags = try self.int(attribute),
            else => {},
        };
        return result;
    }

    fn route(self: *Reader, payload: []const u8) Bad!Route {
        if (payload.len < 12) return self.bad("route message header is truncated");
        const family = payload[0];
        var result: Route = .{
            .family = try self.familyName(family),
            .destination_prefix_length = payload[1],
            .source_prefix_length = payload[2],
            .tos = payload[3],
            .table = payload[4],
            .protocol = payload[5],
            .scope = payload[6],
            .route_type = payload[7],
            .flags = word(payload, 8),
            .attributes = try self.attributes(payload[12..]),
        };
        try self.checkPrefix(family, result.destination_prefix_length);
        try self.checkPrefix(family, result.source_prefix_length);
        for (result.attributes) |attribute| switch (attribute.kind & 0x3fff) {
            1 => result.destination = try self.ip(family, attribute.data),
            2 => result.source = try self.ip(family, attribute.data),
            3 => result.input_ifindex = try self.int(attribute),
            4 => result.output_ifindex = try self.int(attribute),
            5 => result.gateway = try self.ip(family, attribute.data),
            6 => result.priority = try self.int(attribute),
            7 => result.preferred_source = try self.ip(family, attribute.data),
            9 => result.nexthops = try self.nexthops(family, attribute.data),
            15 => result.table = try self.int(attribute),
            else => {},
        };
        return result;
    }

    fn nexthops(self: *Reader, family: u8, bytes: []const u8) Bad![]const Nexthop {
        var found: std.ArrayList(Nexthop) = .empty;
        var rest = bytes;
        while (rest.len != 0) {
            if (rest.len < 8) {
                if (padding(rest)) break;
                return self.bad("multipath nexthop header is truncated");
            }
            const length = half(rest, 0);
            if (length < 8 or length > rest.len) return self.bad("multipath nexthop length is invalid");
            var hop: Nexthop = .{ .flags = rest[2], .hops = rest[3], .ifindex = @bitCast(word(rest, 4)) };
            for (try self.attributes(rest[8..length])) |attribute| if (attribute.kind & 0x3fff == 5) {
                hop.gateway = try self.ip(family, attribute.data);
                break;
            };
            try found.append(self.arena, hop);
            const aligned = std.mem.alignForward(usize, length, 4);
            if (aligned > rest.len and length != rest.len) return self.bad("multipath nexthop padding is truncated");
            rest = rest[@min(aligned, rest.len)..];
        }
        return found.items;
    }

    fn rule(self: *Reader, payload: []const u8) Bad!Rule {
        if (payload.len < 12) return self.bad("rule message header is truncated");
        const family = payload[0];
        var result: Rule = .{
            .family = try self.familyName(family),
            .destination_prefix_length = payload[1],
            .source_prefix_length = payload[2],
            .table = payload[4],
            .action = payload[7],
            .flags = word(payload, 8),
            .attributes = try self.attributes(payload[12..]),
        };
        try self.checkPrefix(family, result.destination_prefix_length);
        try self.checkPrefix(family, result.source_prefix_length);
        for (result.attributes) |attribute| switch (attribute.kind & 0x3fff) {
            1 => result.destination = try self.ipText(family, attribute.data),
            2 => result.source = try self.ipText(family, attribute.data),
            3 => result.input_name = text(attribute.data),
            6 => result.priority = try self.int(attribute),
            10 => result.fwmark = try self.int(attribute),
            15 => result.table = try self.int(attribute),
            16 => result.fwmask = try self.int(attribute),
            17 => result.output_name = text(attribute.data),
            else => {},
        };
        return result;
    }
};

/// The bytes before the first NUL, or null when they are not UTF-8.
fn text(bytes: []const u8) ?[]const u8 {
    const value = std.mem.sliceTo(bytes, 0);
    return if (std.unicode.utf8ValidateSlice(value)) value else null;
}

/// What the four dumps gave. A dump that failed leaves an issue in its place.
const Collector = struct {
    arena: Allocator,
    succeeded: usize = 0,
    undecoded: bool = false,
    links: std.ArrayList(Link) = .empty,
    addresses: std.ArrayList(Address) = .empty,
    routes: std.ArrayList(Route) = .empty,
    rules: std.ArrayList(Rule) = .empty,
    issues: std.ArrayList(Issue) = .empty,

    fn refuse(self: *Collector, object: []const u8, failure: Failure) error{OutOfMemory}!void {
        try self.issues.append(self.arena, try failure.issue(self.arena, object));
    }

    fn take(self: *Collector, dump: *const Dump) error{OutOfMemory}!void {
        self.succeeded += 1;
        for (dump.payloads.items) |payload| {
            var reader: Reader = .{ .arena = self.arena };
            self.decode(&reader, dump.kind, payload) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Malformed => {
                    self.undecoded = true;
                    try self.refuse(@tagName(dump.kind), .{ .malformed = reader.reason });
                },
            };
        }
    }

    fn decode(self: *Collector, reader: *Reader, kind: Kind, payload: []const u8) Bad!void {
        switch (kind) {
            .link => {
                var link = try reader.link(payload);
                inline for (.{ "rx_bytes", "tx_bytes" }) |field| if (@field(link, field)) |counter| if (counter > max_counter) {
                    @field(link, field) = null;
                    try self.issues.append(self.arena, .{
                        .error_kind = "integer_out_of_range",
                        .message = "network counter exceeds the exact JSON integer range",
                        .object = try std.fmt.allocPrint(self.arena, "links.{d}.{s}", .{ link.ifindex, field }),
                        .state = "range_failure",
                    });
                };
                try self.links.append(self.arena, link);
            },
            .address => try self.addresses.append(self.arena, try reader.address(payload)),
            .route => try self.routes.append(self.arena, try reader.route(payload)),
            .rule => try self.rules.append(self.arena, try reader.rule(payload)),
        }
    }

    fn snapshot(self: *const Collector) Snapshot {
        const known = [_][]const u8{ "permission_denied", "unsupported", "malformed", "truncated", "limited", "interrupted" };
        const dumps = @typeInfo(Kind).@"enum".field_names.len;
        return .{
            .addresses = self.addresses.items,
            .enumeration_succeeded = self.succeeded == dumps and !self.undecoded,
            .issues = self.issues.items,
            .links = self.links.items,
            .routes = self.routes.items,
            .rules = self.rules.items,
            .state = if (self.issues.items.len == 0 and self.succeeded == dumps) "complete" else if (self.succeeded != 0) "partial" else for (known) |state| {
                if (self.issues.items.len != 0 and std.mem.eql(u8, self.issues.items[0].state, state)) break state;
            } else "failed",
        };
    }
};

/// Asks the kernel.
pub fn collect(arena: Allocator, io: std.Io) error{OutOfMemory}!Snapshot {
    var collector: Collector = .{ .arena = arena };
    const opened = LinuxSocket.openNetlink(linux.NETLINK.ROUTE, 0);
    if (linux.errno(opened) != .SUCCESS) {
        try collector.refuse("socket", .{ .io = linux.errno(opened) });
        return collector.snapshot();
    }
    const fd: i32 = @intCast(opened);
    defer _ = linux.close(fd);
    var local: linux.sockaddr.nl = undefined;
    var local_len: linux.socklen_t = @sizeOf(linux.sockaddr.nl);
    const named = linux.errno(linux.getsockname(fd, @ptrCast(&local), &local_len));
    if (named != .SUCCESS) {
        try collector.refuse("socket", .{ .io = named });
        return collector.snapshot();
    }
    const buffer = try arena.alloc(u8, max_datagram);
    for (std.enums.values(Kind), 1..) |kind, sequence| {
        for (1..attempts + 1) |attempt| {
            var dump: Dump = .{ .kind = kind, .sequence = @intCast(sequence), .port = local.pid };
            receive(arena, io, fd, &dump, buffer) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Refused => {},
            };
            const failure = dump.failure orelse if (dump.interrupted) Failure.interrupted else {
                try collector.take(&dump);
                break;
            };
            if (failure == .interrupted and attempt != attempts) continue;
            try collector.refuse(@tagName(kind), failure);
            break;
        }
    }
    return collector.snapshot();
}

fn receive(arena: Allocator, io: std.Io, fd: i32, dump: *Dump, buffer: []u8) error{ OutOfMemory, Refused }!void {
    var frame: [header_len + 16]u8 = @splat(0);
    const length = header_len + dump.kind.payloadLen();
    std.mem.writeInt(u32, frame[0..4], @intCast(length), .native);
    std.mem.writeInt(u16, frame[4..6], dump.kind.request(), .native);
    // NLM_F_REQUEST, NLM_F_ACK and NLM_F_DUMP.
    std.mem.writeInt(u16, frame[6..8], 0x305, .native);
    std.mem.writeInt(u32, frame[8..12], dump.sequence, .native);
    std.mem.writeInt(u32, frame[12..16], dump.port, .native);
    const kernel: linux.sockaddr.nl = .{ .pid = 0, .groups = 0 };
    const sent = linux.errno(linux.sendto(fd, &frame, length, 0, @ptrCast(&kernel), @sizeOf(linux.sockaddr.nl)));
    if (sent != .SUCCESS) return dump.fail(.{ .io = sent });
    const started = std.Io.Clock.Timestamp.now(io, .awake);
    while (!dump.complete) {
        const elapsed = started.durationTo(.now(io, .awake)).raw.toMilliseconds();
        if (elapsed >= deadline_ms) return dump.fail(.deadline);
        var waiting: std.posix.pollfd = .{ .fd = fd, .events = std.posix.POLL.IN, .revents = 0 };
        const ready = linux.poll(@ptrCast(&waiting), 1, @intCast(deadline_ms - elapsed));
        switch (linux.errno(ready)) {
            .SUCCESS => if (ready == 0) continue,
            .INTR => continue,
            else => |code| return dump.fail(.{ .io = code }),
        }
        var sender: linux.sockaddr.nl = undefined;
        var sender_len: linux.socklen_t = @sizeOf(linux.sockaddr.nl);
        const received = linux.recvfrom(fd, buffer.ptr, buffer.len, linux.MSG.TRUNC | linux.MSG.DONTWAIT, @ptrCast(&sender), &sender_len);
        switch (linux.errno(received)) {
            .SUCCESS => {},
            .INTR, .AGAIN => continue,
            else => |code| return dump.fail(.{ .io = code }),
        }
        if (received > buffer.len) return dump.fail(.{ .truncated = "kernel netlink datagram was truncated" });
        if (sender.pid != 0 or sender.groups != 0) return dump.malformed("netlink response sender is not the kernel");
        try dump.push(arena, buffer[0..received]);
    }
}

test "a dump keeps its messages until the terminator and names what it refuses" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var datagram: [80]u8 = @splat(0);
    std.mem.writeInt(u32, datagram[0..4], 44, .native);
    std.mem.writeInt(u16, datagram[4..6], 20, .native);
    std.mem.writeInt(u16, datagram[6..8], 2, .native);
    std.mem.writeInt(u32, datagram[8..12], 1, .native);
    std.mem.writeInt(u32, datagram[12..16], 5, .native);
    datagram[16] = linux.AF.INET;
    datagram[17] = 8;
    std.mem.writeInt(u32, datagram[20..24], 1, .native);
    for ([_]u16{ 1, 2 }, [_]usize{ 24, 32 }) |kind, at| {
        std.mem.writeInt(u16, datagram[at..][0..2], 8, .native);
        std.mem.writeInt(u16, datagram[at + 2 ..][0..2], kind, .native);
        datagram[at + 4 ..][0..4].* = .{ 127, 0, 0, 1 };
    }
    std.mem.writeInt(u16, datagram[40..42], 4, .native);
    std.mem.writeInt(u16, datagram[42..44], 99, .native);
    std.mem.writeInt(u32, datagram[44..48], 20, .native);
    std.mem.writeInt(u16, datagram[48..50], 3, .native);
    std.mem.writeInt(u16, datagram[50..52], 2, .native);
    std.mem.writeInt(u32, datagram[52..56], 1, .native);
    std.mem.writeInt(u32, datagram[56..60], 5, .native);

    var dump: Dump = .{ .kind = .address, .sequence = 1, .port = 5 };
    try dump.push(arena, &datagram);
    try std.testing.expect(dump.complete);
    var collector: Collector = .{ .arena = arena };
    try collector.take(&dump);
    const snapshot = collector.snapshot();
    try std.testing.expectEqualStrings("partial", snapshot.state);
    try std.testing.expectEqualStrings("127.0.0.1", snapshot.addresses[0].local.?);
    try std.testing.expectEqual(3, snapshot.addresses[0].attributes.len);

    var other: Dump = .{ .kind = .address, .sequence = 2, .port = 5 };
    try std.testing.expectError(error.Refused, other.push(arena, &datagram));
    try std.testing.expectEqualStrings("netlink response sequence does not match", other.failure.?.malformed);
    datagram[17] = 33;
    var wide: Dump = .{ .kind = .address, .sequence = 1, .port = 5 };
    try wide.push(arena, &datagram);
    try collector.take(&wide);
    try std.testing.expectEqualStrings("IPv4 prefix length exceeds 32 bits", collector.issues.items[0].message);
}
