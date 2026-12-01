//! Loopback DNS fixture: response bytes and a UDP server used by both the
//! resolver unit tests and the XSH contract replay.
//!
//! The response shapes mirror the XSH baseline fixture server: a direct A or
//! AAAA answer, a two-hop CNAME chain ending in A, and a truncated answer.

const std = @import("std");
const Io = std.Io;

pub const Scenario = enum {
    a,
    aaaa,
    cname_chain,
    truncated,
    nxdomain,
    servfail,
    wrong_id,
    not_response,
    wrong_class,
};

pub fn questionEnd(query: []const u8) !usize {
    if (query.len < 12) return error.ShortQuery;
    var at: usize = 12;
    while (at < query.len) {
        const length = query[at];
        if (length == 0) {
            if (at + 5 > query.len) return error.ShortQuery;
            return at + 5;
        }
        if (length & 0xc0 != 0) return error.CompressedQuestion;
        at += 1;
        if (at + length > query.len) return error.ShortQuery;
        at += length;
    }
    return error.ShortQuery;
}

fn appendName(out: *std.ArrayList(u8), allocator: std.mem.Allocator, name: []const u8) !void {
    var labels = std.mem.splitScalar(u8, name, '.');
    while (labels.next()) |label| {
        try out.append(allocator, @intCast(label.len));
        try out.appendSlice(allocator, label);
    }
    try out.append(allocator, 0);
}

fn appendRecord(
    out: *std.ArrayList(u8),
    allocator: std.mem.Allocator,
    owner: []const u8,
    rtype: u16,
    class: u16,
    ttl: u32,
    rdata: []const u8,
) !void {
    try out.appendSlice(allocator, owner);
    const header = [8]u8{
        @truncate(rtype >> 8), @truncate(rtype),
        @truncate(class >> 8), @truncate(class),
        @truncate(ttl >> 24), @truncate(ttl >> 16), @truncate(ttl >> 8), @truncate(ttl),
    };
    try out.appendSlice(allocator, &header);
    try out.append(allocator, @truncate(rdata.len >> 8));
    try out.append(allocator, @truncate(rdata.len));
    try out.appendSlice(allocator, rdata);
}

pub fn response(
    allocator: std.mem.Allocator,
    query: []const u8,
    scenario: Scenario,
) ![]u8 {
    const end = try questionEnd(query);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, 512);

    const id = std.mem.readInt(u16, query[0..2], .big);
    const sent_id: u16 = if (scenario == .wrong_id) id +% 1 else id;
    const flags: u16 = switch (scenario) {
        .truncated => 0x8380,
        .nxdomain => 0x8183,
        .servfail => 0x8182,
        .not_response => 0x0100,
        else => 0x8180,
    };
    try out.append(allocator, @truncate(sent_id >> 8));
    try out.append(allocator, @truncate(sent_id));
    try out.append(allocator, @truncate(flags >> 8));
    try out.append(allocator, @truncate(flags));
    try out.appendSlice(allocator, query[4..6]);

    var answers: u16 = 0;
    switch (scenario) {
        .truncated, .nxdomain, .servfail, .not_response => {},
        .cname_chain => answers = 3,
        else => answers = 1,
    }
    try out.append(allocator, @truncate(answers >> 8));
    try out.append(allocator, @truncate(answers));
    try out.appendSlice(allocator, &.{ 0, 0, 0, 0 });
    try out.appendSlice(allocator, query[12..end]);

    const compressed_name = [2]u8{ 0xc0, 0x0c };
    switch (scenario) {
        .a => try appendRecord(&out, allocator, &compressed_name, 1, 1, 60, &.{ 192, 0, 2, 10 }),
        .aaaa => try appendRecord(&out, allocator, &compressed_name, 28, 1, 60, &.{
            0x20, 0x01, 0x0d, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x42,
        }),
        .cname_chain => {
            var first: std.ArrayList(u8) = .empty;
            defer first.deinit(allocator);
            try appendName(&first, allocator, "alias.test");
            try appendRecord(&out, allocator, &compressed_name, 5, 1, 60, first.items);
            var second: std.ArrayList(u8) = .empty;
            defer second.deinit(allocator);
            try appendName(&second, allocator, "edge.test");
            try appendRecord(&out, allocator, first.items, 5, 1, 60, second.items);
            try appendRecord(&out, allocator, second.items, 1, 1, 60, &.{ 192, 0, 2, 10 });
        },
        .wrong_class => try appendRecord(&out, allocator, &compressed_name, 1, 3, 60, &.{ 192, 0, 2, 10 }),
        else => {},
    }
    return out.toOwnedSlice(allocator);
}

pub const Server = struct {
    socket: Io.net.Socket,
    io: Io,
    scenario: Scenario = .a,
    silent: bool = false,
    replies: std.atomic.Value(usize) = .init(0),
    buffer: [net.dns.max_response_size]u8 = undefined,

    pub fn start(io: Io, scenario: Scenario, silent: bool) !Server {
        var bind_address = Io.net.IpAddress.parseIp4("127.0.0.1", 0) catch return error.LoopbackUnavailable;
        const socket = bind_address.bind(io, .{ .mode = .dgram }) catch return error.LoopbackUnavailable;
        return .{ .socket = socket, .io = io, .scenario = scenario, .silent = silent };
    }

    pub fn port(self: *const Server) u16 {
        return Io.net.IpAddress.getPort(self.socket.address);
    }

    pub fn address(self: *const Server) Io.net.IpAddress {
        var result = self.socket.address;
        result.ip4.port = self.port();
        return result;
    }

    pub fn serve(self: *Server) void {
        defer self.socket.close(self.io);
        while (true) self.respond() catch return;
    }

    pub fn serveOne(self: *Server) void {
        defer self.socket.close(self.io);
        self.respond() catch return;
    }

    fn respond(self: *Server) !void {
        var query: [net.dns.max_query_size]u8 = undefined;
        const incoming = try self.socket.receive(self.io, &query);
        if (self.silent) return;
        const reply = try response(testing.allocator, incoming.data, self.scenario);
        defer testing.allocator.free(reply);
        try self.socket.send(self.io, &incoming.from, reply);
        _ = self.replies.fetchAdd(1, .monotonic);
    }
};

const net = @import("net");
const testing = std.testing;
