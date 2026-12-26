//! The canonical forms against plain models of them, and the presigned query
//! against the canonical request, on Zig's coverage-guided fuzzer.
//! `zig build fuzz` runs each target once over its seeds.

const std = @import("std");
const sigv4 = @import("sigv4");
const canonical = sigv4.canonical;
const signing = sigv4.signing;
const Smith = std.testing.Smith;
const gpa = std.testing.allocator;

const Texts = struct {
    buffer: [128]u8 = undefined,
    used: usize = 0,

    fn next(self: *Texts, smith: *Smith) []const u8 {
        const room = self.buffer[self.used..][0..10];
        const text = room[0..smith.slice(room)];
        self.used += text.len;
        return text;
    }

    /// Text with the bytes a path or an escape is made of.
    fn wire(self: *Texts, smith: *Smith) []const u8 {
        const room = self.buffer[self.used..][0..10];
        const size = smith.valueRangeAtMost(u8, 0, 10);
        for (room[0..size]) |*byte| {
            byte.* = if (smith.value(bool)) "%%//..2eEfF7~a+& \xff"[smith.index(18)] else smith.value(u8);
        }
        self.used += size;
        return room[0..size];
    }
};

/// The bytes that a canonical component stands for.
fn decoded(alloc: std.mem.Allocator, text: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var at: usize = 0;
    while (at < text.len) : (at += 1) {
        if (text[at] == '%' and at + 2 < text.len) {
            if (std.fmt.parseInt(u8, text[at + 1 ..][0..2], 16) catch null) |byte| {
                if (std.ascii.isHex(text[at + 1])) {
                    try out.append(alloc, byte);
                    at += 2;
                    continue;
                }
            }
        }
        try out.append(alloc, text[at]);
    }
    return out.items;
}

fn escaped(out: *std.ArrayList(u8), alloc: std.mem.Allocator, text: []const u8) !void {
    for (text) |byte| switch (byte) {
        'A'...'Z', 'a'...'z', '0'...'9', '-', '.', '_', '~' => try out.append(alloc, byte),
        else => try out.print(alloc, "%{X:0>2}", .{byte}),
    };
}

fn queries(_: void, smith: *Smith) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var texts: Texts = .{};
    var storage: [4]canonical.Param = undefined;
    const params = storage[0..smith.valueRangeAtMost(u8, 0, 4)];
    const Pair = struct {
        name: []const u8,
        value: []const u8,

        fn before(_: void, a: @This(), b: @This()) bool {
            return switch (std.mem.order(u8, a.name, b.name)) {
                .eq => std.mem.lessThan(u8, a.value, b.value),
                else => |order| order == .lt,
            };
        }
    };
    var pairs: [4]Pair = undefined;
    for (params, pairs[0..params.len]) |*param, *pair| {
        param.* = .{ .name = texts.wire(smith), .value = texts.wire(smith) };
        var name: std.ArrayList(u8) = .empty;
        try escaped(&name, arena, try decoded(arena, param.name));
        var value: std.ArrayList(u8) = .empty;
        try escaped(&value, arena, try decoded(arena, param.value));
        pair.* = .{ .name = name.items, .value = value.items };
    }
    std.mem.sort(Pair, pairs[0..params.len], {}, Pair.before);
    var expected: std.ArrayList(u8) = .empty;
    for (pairs[0..params.len], 0..) |pair, index| {
        if (index > 0) try expected.append(arena, '&');
        try expected.print(arena, "{s}={s}", .{ pair.name, pair.value });
    }
    var buffer: [512]u8 = undefined;
    try std.testing.expectEqualStrings(expected.items, try canonical.writeQuery(&buffer, params));
    // A buffer that is one byte short is refused, not overrun.
    if (expected.items.len > 0) {
        try std.testing.expectError(error.NoSpaceLeft, canonical.writeQuery(buffer[0 .. expected.items.len - 1], params));
    }
}

fn paths(_: void, smith: *Smith) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var texts: Texts = .{};
    var path: std.ArrayList(u8) = .empty;
    for (0..smith.valueRangeAtMost(u8, 0, 6)) |_| {
        try path.append(arena, '/');
        try path.appendSlice(arena, switch (smith.valueRangeAtMost(u8, 0, 3)) {
            0 => "..",
            1 => ".",
            2 => "",
            else => texts.wire(smith),
        });
    }
    var kept: std.ArrayList([]const u8) = .empty;
    var segments = std.mem.splitScalar(u8, path.items, '/');
    while (segments.next()) |segment| {
        if (std.mem.eql(u8, segment, "..")) {
            _ = kept.pop();
        } else if (segment.len > 0 and !std.mem.eql(u8, segment, ".")) try kept.append(arena, segment);
    }
    var expected: std.ArrayList(u8) = .empty;
    for (kept.items) |segment| {
        try expected.append(arena, '/');
        try escaped(&expected, arena, segment);
    }
    if (kept.items.len == 0 or std.mem.endsWith(u8, path.items, "/")) try expected.append(arena, '/');
    var buffer: [512]u8 = undefined;
    try std.testing.expectEqualStrings(expected.items, try canonical.writeUri(&buffer, path.items, .service));
}

fn headerBlock(_: void, smith: *Smith) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var texts: Texts = .{};
    var storage: [4]canonical.Header = undefined;
    const headers = storage[0..smith.valueRangeAtMost(u8, 0, 4)];
    var lines: std.array_hash_map.String(std.ArrayList(u8)) = .empty;
    const names = [_][]const u8{ "Host", "host", "x-a", "X-A", "x-ab", "x_a", "Date" };
    for (headers) |*header| {
        header.* = .{ .name = names[smith.index(names.len)], .value = texts.next(smith) };
        const name = try std.ascii.allocLowerString(arena, header.name);
        const line = try lines.getOrPut(arena, name);
        if (line.found_existing) try line.value_ptr.append(arena, ',') else line.value_ptr.* = .empty;
        var words = std.mem.tokenizeAny(u8, header.value, " \t\r\n\x0b\x0c");
        var first = true;
        while (words.next()) |word| : (first = false) {
            if (!first) try line.value_ptr.append(arena, ' ');
            try line.value_ptr.appendSlice(arena, word);
        }
    }
    const sorted = try arena.dupe([]const u8, lines.keys());
    std.mem.sort([]const u8, sorted, {}, struct {
        fn before(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.before);
    var block: std.ArrayList(u8) = .empty;
    for (sorted) |name| try block.print(arena, "{s}:{s}\n", .{ name, lines.get(name).?.items });
    var buffer: [512]u8 = undefined;
    // One header can come apart from the list, where the list has no other of
    // its name.
    var extra: ?canonical.Header = null;
    var rest = headers;
    if (headers.len > 0 and !canonical.contains(headers[1..], headers[0].name)) {
        extra = headers[0];
        rest = headers[1..];
    }
    try std.testing.expectEqualStrings(block.items, try canonical.writeHeaders(&buffer, rest, extra));
    const list = try std.mem.join(arena, ";", sorted);
    try std.testing.expectEqualStrings(list, try canonical.writeNames(&buffer, rest, extra));
}

fn presignedQuery(_: void, smith: *Smith) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var texts: Texts = .{};
    var headers = [_]canonical.Header{
        .{ .name = "Host", .value = "h.example" },
        .{ .name = "X-B", .value = texts.next(smith) },
    };
    const credentials: signing.Credentials = .{
        .access_key = "AKID/+",
        .secret_key = texts.next(smith),
        .region = "eu-1",
        .service = "service",
        .timestamp = "20260102T030405Z",
        .session_token = if (smith.value(bool)) texts.next(smith) else null,
    };
    var params: [2]canonical.Param = undefined;
    const count = smith.valueRangeAtMost(u8, 0, params.len);
    for (params[0..count]) |*param| param.* = .{ .name = texts.wire(smith), .value = texts.wire(smith) };
    const request: canonical.Request = .{
        .method = "get",
        .path = texts.wire(smith),
        .query = params[0..count],
        .headers = headers[0..smith.valueRangeAtMost(u8, 1, 2)],
        .payload_hash = canonical.empty_payload_hash,
        .path_mode = if (smith.value(bool)) .service else .unnormalized,
    };
    var out: [2048]u8 = undefined;
    const query = signing.presign(&out, request, credentials, .{ .expires_seconds = 60 }) catch |err| {
        try std.testing.expectEqual(error.ReservedQueryParameter, err);
        return;
    };

    // The receiver rebuilds the canonical request from the query it got.
    const marker = "&X-Amz-Signature=";
    const at = std.mem.find(u8, query, marker) orelse return error.NoSignature;
    var all: std.ArrayList(canonical.Param) = .empty;
    try all.appendSlice(arena, params[0..count]);
    const own = std.mem.findLast(u8, query[0..at], "X-Amz-Algorithm=").?;
    var fields = std.mem.splitScalar(u8, query[own..at], '&');
    while (fields.next()) |field| {
        const name, const value = std.mem.cutScalar(u8, field, '=').?;
        try all.append(arena, .{ .name = name, .value = value });
    }
    var received = request;
    received.query = all.items;
    var text: [2048]u8 = undefined;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(try canonical.writeRequest(&text, received), &digest, .{});
    const scope: signing.Scope = try .init(credentials.timestamp, credentials.region, credentials.service);
    const to_sign = try signing.writeStringToSign(&text, credentials.timestamp, scope, digest);
    const mac = signing.signature(signing.signingKey(credentials.secret_key, scope), to_sign);
    try std.testing.expectEqualStrings(&std.fmt.bytesToHex(mac, .lower), query[at + marker.len ..]);
}

test "a query is canonical whatever its order and its escapes" {
    try std.testing.fuzz({}, queries, .{});
}

test "a path keeps the segments that a plain walk keeps" {
    try std.testing.fuzz({}, paths, .{});
}

test "the header block has one line for each name" {
    try std.testing.fuzz({}, headerBlock, .{});
}

test "a presigned query holds what its signature covers" {
    try std.testing.fuzz({}, presignedQuery, .{});
}
