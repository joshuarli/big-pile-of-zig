//! Bounded UDP stub resolver for explicit A and AAAA queries.
//!
//! The wire format is the XSH baseline format: RD=1, one question, no OPT
//! record, and a response whose ID, QR bit, truncation bit and rcode are all
//! checked before any answer is used. CNAME records are skipped, so a chain
//! resolves to the owner of its terminal address record, as in XSH.
//!
//! The caller owns the response buffer and the returned records. A lookup can
//! run directly or as the DNS phase of `runtime.Runtime`, in which case it
//! receives the operation's absolute deadline.

const std = @import("std");
const Io = std.Io;
const runtime = @import("runtime.zig");

pub const max_response_size = 1232;
pub const max_query_size = 512;
pub const max_records = 64;

pub const Kind = enum(u16) {
    a = 1,
    aaaa = 28,
    _,

    pub fn fromName(text: []const u8) KindError!Kind {
        if (std.ascii.eqlIgnoreCase(text, "A")) return .a;
        if (std.ascii.eqlIgnoreCase(text, "AAAA")) return .aaaa;
        return error.InvalidRecord;
    }

    pub fn name(self: Kind) []const u8 {
        return switch (self) {
            .a => "A",
            .aaaa => "AAAA",
            else => "UNKNOWN",
        };
    }
};

pub const KindError = error{InvalidRecord};

pub const Family = enum { any, v4, v6 };

pub fn familyFromName(text: []const u8) FamilyError!Family {
    if (std.ascii.eqlIgnoreCase(text, "any")) return .any;
    if (std.ascii.eqlIgnoreCase(text, "4") or
        std.ascii.eqlIgnoreCase(text, "v4") or
        std.ascii.eqlIgnoreCase(text, "ipv4")) return .v4;
    if (std.ascii.eqlIgnoreCase(text, "6") or
        std.ascii.eqlIgnoreCase(text, "v6") or
        std.ascii.eqlIgnoreCase(text, "ipv6")) return .v6;
    return error.InvalidFamily;
}

pub const FamilyError = error{InvalidFamily};

pub const Record = struct {
    name: []u8,
    value: []u8,
    kind: Kind,
    ttl: u32,
};

/// Frees a slice and every owned field returned by `parseResponse` or `lookup`.
pub fn freeRecords(allocator: std.mem.Allocator, records: []Record) void {
    for (records) |record| {
        allocator.free(record.name);
        allocator.free(record.value);
    }
    allocator.free(records);
}

pub const BuildError = error{
    InvalidName,
    LabelTooLong,
    NameTooLong,
    QueryTooLong,
    InvalidServer,
};

pub const ParseError = error{
    OutOfMemory,
    ShortResponse,
    IdMismatch,
    NotAResponse,
    Truncated,
    NotFound,
    ServerFailure,
    ResponseCode,
    ShortName,
    InvalidNameEncoding,
    PointerOutOfRange,
    PointerLoop,
    ShortQuestion,
    ShortAnswer,
    ShortRecordData,
    AddressFormatFailed,
    TooManyRecords,
    QuestionMismatch,
};

pub const LookupError = BuildError || ParseError || error{
    InvalidServer,
    SocketFailed,
    OperationTimedOut,
    Canceled,
    PeerMismatch,
};

pub const HostError = BuildError || error{ OutOfMemory, AddressFormatFailed };

pub const HostAddress = struct {
    name: []const u8,
    value: []u8,
    family: Family,
};

/// Validates the caller-facing name the same way the XSH baseline does.
pub fn validateName(name: []const u8) BuildError!void {
    if (name.len == 0) return error.InvalidName;
    if (std.mem.indexOfScalar(u8, name, 0) != null) return error.InvalidName;
}

/// Encodes one question into `buf` and returns the bytes used.
pub fn buildQuery(buf: []u8, id: u16, name: []const u8, kind: Kind) BuildError![]u8 {
    try validateName(name);
    var end = name.len;
    while (end != 0 and name[end - 1] == '.') end -= 1;
    const text = name[0..end];
    if (text.len == 0 or text.len > 253) return error.NameTooLong;

    var at: usize = 12;
    var labels = std.mem.splitScalar(u8, text, '.');
    while (labels.next()) |label| {
        if (label.len == 0) return error.InvalidName;
        if (label.len > 63) return error.LabelTooLong;
        if (at + 1 + label.len > buf.len) return error.QueryTooLong;
        buf[at] = @intCast(label.len);
        at += 1;
        @memcpy(buf[at..][0..label.len], label);
        at += label.len;
    }
    if (at + 1 > buf.len or at + 1 - 12 > 255) return error.QueryTooLong;
    buf[at] = 0;
    at += 1;
    if (at + 4 > buf.len) return error.QueryTooLong;

    std.mem.writeInt(u16, buf[0..2], id, .big);
    std.mem.writeInt(u16, buf[2..4], 0x0100, .big);
    std.mem.writeInt(u16, buf[4..6], 1, .big);
    std.mem.writeInt(u16, buf[6..8], 0, .big);
    std.mem.writeInt(u16, buf[8..10], 0, .big);
    std.mem.writeInt(u16, buf[10..12], 0, .big);
    std.mem.writeInt(u16, buf[at..][0..2], @intFromEnum(kind), .big);
    std.mem.writeInt(u16, buf[at + 2 ..][0..2], 1, .big);
    const query = buf[0 .. at + 4];
    if (query.len > max_query_size) return error.QueryTooLong;
    return query;
}

/// Parses a DNS server literal, defaulting a bare IP to port 53. Hostnames
/// are resolved through the caller's `Io`, never through a private resolver.
pub fn parseServer(io: Io, text: []const u8) LookupError!Io.net.IpAddress {
    try validateName(text);
    if (text.len != 0 and text[0] == '[') {
        const end = std.mem.indexOfScalar(u8, text, ']') orelse return error.InvalidServer;
        if (end == text.len - 1 or text[end + 1] != ':') return error.InvalidServer;
        const port = std.fmt.parseInt(u16, text[end + 2 ..], 10) catch return error.InvalidServer;
        return .{ .ip6 = Io.net.Ip6Address.parse(text[1..end], port) catch return error.InvalidServer };
    }
    if (std.mem.indexOfScalar(u8, text, ':')) |colon| {
        const port = std.fmt.parseInt(u16, text[colon + 1 ..], 10) catch return error.InvalidServer;
        return Io.net.IpAddress.parseIp4(text[0..colon], port) catch
            return Io.net.IpAddress.parseIp6(text[0..colon], port) catch
            return error.InvalidServer;
    }
    if (Io.net.IpAddress.parseIp4(text, 53)) |address| return address else |_| {}
    if (Io.net.IpAddress.parseIp6(text, 53)) |address| return address else |_| {}
    return Io.net.IpAddress.resolve(io, text, 53) catch return error.InvalidServer;
}

fn decodeName(message: []const u8, offset: usize, out: []u8) ParseError!struct { name: []const u8, next: usize } {
    var at = offset;
    var used: usize = 0;
    var next = offset;
    var jumped = false;
    var jumps: usize = 0;
    while (true) {
        if (at >= message.len) return error.ShortName;
        const length = message[at];
        if (length & 0xc0 == 0xc0) {
            if (at + 1 >= message.len) return error.ShortName;
            const pointer = (@as(usize, length & 0x3f) << 8) | message[at + 1];
            if (pointer >= message.len) return error.PointerOutOfRange;
            if (!jumped) next = at + 2;
            jumped = true;
            jumps += 1;
            if (jumps > message.len) return error.PointerLoop;
            at = pointer;
            continue;
        }
        if (length & 0xc0 != 0) return error.InvalidNameEncoding;
        at += 1;
        if (length == 0) {
            if (!jumped) next = at;
            return .{ .name = out[0..used], .next = next };
        }
        const count: usize = length;
        if (at + count > message.len) return error.ShortName;
        if (used != 0) {
            if (used == out.len) return error.InvalidNameEncoding;
            out[used] = '.';
            used += 1;
        }
        if (used + count > out.len) return error.InvalidNameEncoding;
        @memcpy(out[used..][0..count], message[at..][0..count]);
        used += count;
        at += count;
    }
}

fn readU16(message: []const u8, at: usize) ParseError!u16 {
    if (at + 2 > message.len) return error.ShortResponse;
    return std.mem.readInt(u16, message[at..][0..2], .big);
}

fn readU32(message: []const u8, at: usize) ParseError!u32 {
    if (at + 4 > message.len) return error.ShortResponse;
    return std.mem.readInt(u32, message[at..][0..4], .big);
}

fn formatValue(allocator: std.mem.Allocator, kind: Kind, data: []const u8) ParseError![]u8 {
    switch (kind) {
        .a => {
            if (data.len != 4) return error.ShortRecordData;
            return std.fmt.allocPrint(allocator, "{d}.{d}.{d}.{d}", .{
                data[0], data[1], data[2], data[3],
            }) catch return error.OutOfMemory;
        },
        .aaaa => {
            if (data.len != 16) return error.ShortRecordData;
            var storage: [64]u8 = undefined;
            var writer = Io.Writer.fixed(&storage);
            const unresolved: Io.net.Ip6Address.Unresolved = .{
                .bytes = data[0..16].*,
                .interface_name = null,
            };
            unresolved.format(&writer) catch return error.AddressFormatFailed;

            return allocator.dupe(u8, writer.buffered()) catch return error.OutOfMemory;
        },
        else => return error.ShortRecordData,
    }
}

/// Parses a response into records allocated from `allocator`. CNAME answers
/// are skipped, so the returned name is the owner of the terminal address
/// record. The caller frees every returned record and the slice itself with
/// `freeRecords`. The result is all-or-nothing: on error nothing is returned
/// and every partial allocation is freed.
pub fn parseResponse(
    allocator: std.mem.Allocator,
    response: []const u8,
    id: u16,
    requested_name: []const u8,
    kind: Kind,
    limit: usize,
) ParseError![]Record {
    if (response.len < 12) return error.ShortResponse;
    if (try readU16(response, 0) != id) return error.IdMismatch;
    const flags = try readU16(response, 2);
    if (flags & 0x8000 == 0 or flags & 0x7800 != 0) return error.NotAResponse;
    if (flags & 0x0200 != 0) return error.Truncated;
    switch (flags & 0x000f) {
        0 => {},
        3 => return error.NotFound,
        2 => return error.ServerFailure,
        else => return error.ResponseCode,
    }

    if (try readU16(response, 4) != 1) return error.QuestionMismatch;
    const answers: usize = try readU16(response, 6);
    var question_storage: [256]u8 = undefined;
    const question = try decodeName(response, 12, &question_storage);
    var at = question.next;
    if (at + 4 > response.len) return error.ShortQuestion;
    var asked = requested_name;
    while (asked.len != 0 and asked[asked.len - 1] == '.') asked = asked[0 .. asked.len - 1];
    if (!std.ascii.eqlIgnoreCase(question.name, asked) or
        try readU16(response, at) != @intFromEnum(kind) or
        try readU16(response, at + 2) != 1) return error.QuestionMismatch;
    at += 4;

    var records: std.ArrayList(Record) = .empty;
    errdefer {
        for (records.items) |record| {
            allocator.free(record.name);
            allocator.free(record.value);
        }
        records.deinit(allocator);
    }
    var name_storage: [256]u8 = undefined;
    for (0..answers) |_| {
        const answer = try decodeName(response, at, &name_storage);
        at = answer.next;
        if (at + 10 > response.len) return error.ShortAnswer;
        const answer_kind = try readU16(response, at);
        const class = try readU16(response, at + 2);
        const ttl = try readU32(response, at + 4);
        const data_len: usize = try readU16(response, at + 8);
        at += 10;
        if (at + data_len > response.len) return error.ShortRecordData;
        const data = response[at..][0..data_len];
        at += data_len;
        if (class != 1 or answer_kind != @intFromEnum(kind)) continue;
        if (records.items.len >= limit) return error.TooManyRecords;
        const value = try formatValue(allocator, kind, data);
        const owner = if (answer.name.len == 0) requested_name else answer.name;
        const name = allocator.dupe(u8, owner) catch {
            allocator.free(value);
            return error.OutOfMemory;
        };
        records.append(allocator, .{
            .name = name,
            .value = value,
            .kind = kind,
            .ttl = ttl,
        }) catch {
            allocator.free(name);
            allocator.free(value);
            return error.OutOfMemory;
        };
    }
    if (records.items.len == 0) return error.NotFound;
    return records.toOwnedSlice(allocator) catch return error.OutOfMemory;
}

/// Sends one UDP query and parses one response. `timeout` is usually the
/// operation's absolute deadline, so queueing time cannot extend the wait.
/// The returned records and slice come from `allocator` and are freed with
/// `freeRecords`; the response buffer stays owned by the caller. A timeout or
/// a cancellation closes the socket and returns no records.
pub fn lookup(
    allocator: std.mem.Allocator,
    io: Io,
    id: u16,
    name: []const u8,
    kind: Kind,
    server: Io.net.IpAddress,
    response_buffer: []u8,
    timeout: Io.Timeout,
) LookupError![]Record {
    var query_buffer: [max_query_size]u8 = undefined;
    const query = try buildQuery(&query_buffer, id, name, kind);

    const wildcard = switch (server) {
        .ip4 => Io.net.IpAddress.parseIp4("0.0.0.0", 0) catch return error.InvalidServer,
        .ip6 => Io.net.IpAddress.parseIp6("::", 0) catch return error.InvalidServer,
    };
    const socket = wildcard.bind(io, .{ .mode = .dgram }) catch return error.SocketFailed;
    defer socket.close(io);

    socket.send(io, &server, query) catch return error.SocketFailed;
    const incoming = socket.receiveTimeout(io, response_buffer, timeout) catch |err| switch (err) {
        error.Timeout => return error.OperationTimedOut,
        error.Canceled => return error.Canceled,
        else => return error.SocketFailed,
    };
    if (!incoming.from.eql(&server)) return error.PeerMismatch;
    if (incoming.flags.trunc) return error.Truncated;
    return parseResponse(allocator, incoming.data, id, name, kind, max_records);
}

/// Host resolution is the XSH default when no server is supplied. It uses the
/// runtime's resolver and keeps the family policy explicit. The returned
/// address strings and slice come from `allocator` and are freed with
/// `freeHosts`; `name` borrows the caller's argument.
pub fn resolveHost(
    allocator: std.mem.Allocator,
    io: Io,
    name: []const u8,
    family: Family,
) HostError![]HostAddress {
    try validateName(name);
    const address = Io.net.IpAddress.resolve(io, name, 0) catch return error.InvalidName;
    const keeps = switch (family) {
        .any => true,
        .v4 => address == .ip4,
        .v6 => address == .ip6,
    };
    if (!keeps) return &.{};
    const value = switch (address) {
        .ip4 => |ip| std.fmt.allocPrint(allocator, "{d}.{d}.{d}.{d}", .{
            ip.bytes[0], ip.bytes[1], ip.bytes[2], ip.bytes[3],
        }) catch return error.OutOfMemory,
        .ip6 => |ip| blk: {
            var storage: [64]u8 = undefined;
            var writer = Io.Writer.fixed(&storage);
            const unresolved: Io.net.Ip6Address.Unresolved = .{
                .bytes = ip.bytes,
                .interface_name = null,
            };
            unresolved.format(&writer) catch return error.AddressFormatFailed;
            break :blk allocator.dupe(u8, writer.buffered()) catch return error.OutOfMemory;
        },
    };
    errdefer allocator.free(value);
    const records = allocator.alloc(HostAddress, 1) catch return error.OutOfMemory;
    records[0] = .{
        .name = name,
        .value = value,
        .family = switch (address) {
            .ip4 => .v4,
            .ip6 => .v6,
        },
    };
    return records;
}

/// Frees a slice and every owned field returned by `resolveHost`.
pub fn freeHosts(allocator: std.mem.Allocator, hosts: []HostAddress) void {
    for (hosts) |host| allocator.free(host.value);
    allocator.free(hosts);
}

/// Runs an explicit A or AAAA query as the DNS phase of `runtime.Runtime`.
/// The other three phases are idle: this pipeline is DNS only.
pub const Pipeline = struct {
    allocator: std.mem.Allocator,
    name: []const u8,
    kind: Kind,
    server: Io.net.IpAddress,
    response_buffer: []u8,
    id: u16 = 0x4d53,
    records: []Record = &.{},

    pub fn steps(self: *Pipeline) runtime.Steps {
        return .{
            .ctx = self,
            .dns = dnsPhase,
            .connect = idle,
            .handshake = idle,
            .transfer = idle,
        };
    }

    fn from(op: *runtime.Operation) *Pipeline {
        return @ptrCast(@alignCast(op.ctx));
    }
};

fn dnsPhase(op: *runtime.Operation, io: Io) runtime.PhaseError!void {
    const self = Pipeline.from(op);
    self.records = lookup(
        self.allocator,
        io,
        self.id,
        self.name,
        self.kind,
        self.server,
        self.response_buffer,
        op.deadline,
    ) catch |err| switch (err) {
        error.OperationTimedOut => return error.OperationTimedOut,
        error.Canceled => return error.Canceled,
        else => return error.DnsFailed,
    };
}

fn idle(op: *runtime.Operation, io: Io) runtime.PhaseError!void {
    _ = op;
    _ = io;
}

test "a query carries XSH's header and one question" {
    var buffer: [max_query_size]u8 = undefined;
    const query = try buildQuery(&buffer, 0x1234, "example.test", .aaaa);
    try std.testing.expectEqual(@as(usize, 12 + 14 + 4), query.len);
    try std.testing.expectEqual(@as(u16, 0x1234), std.mem.readInt(u16, query[0..2], .big));
    try std.testing.expectEqual(@as(u16, 0x0100), std.mem.readInt(u16, query[2..4], .big));
    try std.testing.expectEqual(@as(u16, 1), std.mem.readInt(u16, query[4..6], .big));
    try std.testing.expectEqual(@as(u16, 0), std.mem.readInt(u16, query[10..12], .big));
    try std.testing.expectEqual(@as(u8, 7), query[12]);
    try std.testing.expectEqualStrings("example", query[13..20]);
    try std.testing.expectEqual(@as(u16, 28), std.mem.readInt(u16, query[26..28], .big));
    try std.testing.expectEqual(@as(u16, 1), std.mem.readInt(u16, query[28..30], .big));
    var rooted: [max_query_size]u8 = undefined;
    const rooted_query = try buildQuery(&rooted, 0x1234, "example.test..", .aaaa);
    try testing.expectEqualSlices(u8, query, rooted_query);
}

test "query validation refuses empty names, empty labels, long labels and bad records" {
    var buffer: [max_query_size]u8 = undefined;
    try std.testing.expectError(error.InvalidName, buildQuery(&buffer, 1, "", .a));
    try std.testing.expectError(error.InvalidName, buildQuery(&buffer, 1, "a..test", .a));
    try std.testing.expectError(error.LabelTooLong, buildQuery(&buffer, 1, "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx", .a));
    try std.testing.expectError(error.InvalidRecord, Kind.fromName("TXT"));
    try std.testing.expectEqual(Kind.aaaa, try Kind.fromName("aaaa"));
    try std.testing.expectError(error.InvalidFamily, familyFromName("bogus"));
    try std.testing.expectEqual(Family.v4, try familyFromName("ipv4"));
}

test "server parsing keeps the explicit port and defaults a bare IP to 53" {
    const io = testing.io;
    const with_port = try parseServer(io, "127.0.0.1:5353");
    try std.testing.expectEqual(@as(u16, 5353), with_port.ip4.port);
    const bare = try parseServer(io, "192.0.2.53");
    try std.testing.expectEqual(@as(u16, 53), bare.ip4.port);
    const v6 = try parseServer(io, "[::1]:5353");
    try std.testing.expectEqual(@as(u16, 5353), v6.ip6.port);
    try std.testing.expectError(error.InvalidServer, parseServer(io, "127.0.0.1:not-a-port"));
}

const testing = std.testing;
