//! The request fields, the status, the timeout, the message frame and the
//! codecs, each written and read back, on Zig's coverage-guided fuzzer.
//! `zig build fuzz` runs each target once over its seeds.

const std = @import("std");
const grpc = @import("grpc");
const Smith = std.testing.Smith;
const gpa = std.testing.allocator;

fn metadata(_: void, smith: *Smith) !void {
    const names = [_][]const u8{ "key", "Key", "key-bin", "Key-Bin", "KEY-BIN", "-bin", "grpc-x", "GRPC-X", "Grpc-X", "a.b_c-9" };
    var name_buffer: [2][6]u8 = undefined;
    var values: [2][9]u8 = undefined;
    var storage: [2]grpc.Header = undefined;
    const given = storage[0..smith.valueRangeAtMost(u8, 0, 2)];
    for (given, name_buffer[0..given.len], values[0..given.len]) |*field, *name, *value| {
        field.* = .{
            .name = if (smith.valueRangeAtMost(u8, 0, 7) == 0) name[0..smith.slice(name)] else names[smith.index(names.len)],
            .value = value[0..smith.slice(value)],
        };
        if (smith.value(bool)) for (value[0..field.value.len]) |*byte| {
            byte.* = ' ' + byte.* % 95;
        };
    }
    const nanos = smith.value(u63);
    const request: grpc.head.Request = .{
        .service = "a.B",
        .method = "C",
        .encoding = if (smith.value(bool)) "gzip" else "identity",
        .timeout = if (smith.value(bool)) try .init(.fromNanoseconds(nanos)) else .none,
        .metadata = given,
    };
    var out: [8]grpc.Header = undefined;
    var scratch: [64]u8 = undefined;
    var digits: [grpc.timeout.max_digits + 1]u8 = undefined;
    const fields = grpc.head.fields(&out, &scratch, &digits, request) catch |err| {
        for (given) |field| {
            var bad = field.name.len == 0 or std.ascii.startsWithIgnoreCase(field.name, "grpc-");
            for (field.name) |byte| if (!std.ascii.isAlphanumeric(byte) and std.mem.findScalar(u8, "-_.", byte) == null) {
                bad = true;
            };
            for (field.value) |byte| if (!std.ascii.isPrint(byte) and !std.ascii.endsWithIgnoreCase(field.name, "-bin")) {
                bad = true;
            };
            if (bad) return;
        }
        return err;
    };
    try std.testing.expectEqual(grpc.head.fieldCount(request), fields.len);
    const own = fields.len - given.len;
    for (given, fields[own..]) |field, sent| {
        try std.testing.expectEqual(field.name.len, sent.name.len);
        for (field.name, sent.name) |byte, lower| try std.testing.expectEqual(std.ascii.toLower(byte), lower);
        try std.testing.expect(!std.mem.startsWith(u8, sent.name, "grpc-"));
        for (sent.value) |byte| try std.testing.expect(std.ascii.isPrint(byte));
        // The receiver goes by the name that it sees.
        var plain: [16]u8 = undefined;
        const value = if (grpc.head.isBinary(sent.name)) try grpc.head.decodeBinary(&plain, sent.value) else sent.value;
        try std.testing.expectEqualStrings(field.value, value);
    }
}

fn timeouts(_: void, smith: *Smith) !void {
    const nanos = smith.value(u64) >> smith.value(u6);
    var out: [grpc.timeout.max_digits + 1]u8 = undefined;
    const text = grpc.timeout.encode(&out, nanos);
    const read = try grpc.timeout.parse(text);
    // The deadline is never shorter, and longer by less than its unit.
    try std.testing.expect(read.toNanos() >= nanos);
    try std.testing.expect(read.toNanos() - nanos < read.unit.nanos());

    var buffer: [11]u8 = undefined;
    const any = buffer[0..smith.valueRangeAtMost(u8, 0, buffer.len)];
    for (any) |*byte| byte.* = if (smith.valueRangeAtMost(u8, 0, 15) == 0) smith.value(u8) else "0123456789HMSmun"[smith.index(16)];
    const parsed = grpc.timeout.parse(any) catch return;
    const value = try std.fmt.parseInt(u64, any[0 .. any.len - 1], 10);
    try std.testing.expectEqual(value *| parsed.unit.nanos(), parsed.toNanos());
}

fn statuses(_: void, smith: *Smith) !void {
    var buffer: [12]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    var wire: [36]u8 = undefined;
    const encoded = try grpc.status.encodeMessage(&wire, text);
    try std.testing.expectEqual(grpc.status.encodedLen(text), encoded.len);
    for (encoded) |byte| try std.testing.expect(std.ascii.isPrint(byte));
    var plain: [12]u8 = undefined;
    try std.testing.expectEqualStrings(text, try grpc.status.decode(&plain, encoded));
    // Any text decodes to no more than its length, or not at all.
    if (grpc.status.decode(&plain, text)) |decoded| {
        try std.testing.expect(decoded.len <= grpc.status.decodedLen(text));
    } else |err| try std.testing.expectEqual(error.InvalidEscape, err);

    const code = smith.valueRangeAtMost(u16, 0, 1200);
    const digits = try std.fmt.bufPrint(&buffer, "{d}", .{code});
    const wanted: anyerror!grpc.status.Code = if (code > 999) error.InvalidCode else std.enums.fromInt(grpc.status.Code, code) orelse .unknown;
    try std.testing.expectEqual(wanted, @as(anyerror!grpc.status.Code, grpc.status.parse(digits)));
}

fn messages(_: void, smith: *Smith) !void {
    var bodies: [3][20]u8 = undefined;
    var sent: [3]grpc.message.Message = undefined;
    var wire: [80]u8 = undefined;
    var used: usize = 0;
    const count = smith.valueRangeAtMost(u8, 0, 3);
    for (sent[0..count], bodies[0..count]) |*message, *body| {
        message.* = .{ .compressed = smith.value(bool), .bytes = body[0..smith.slice(body)] };
        used += (try grpc.message.write(wire[used..], message.bytes, message.compressed)).len;
    }
    const limit = smith.valueRangeAtMost(u8, 0, 20);
    // The buffer can end anywhere: before that, the messages are whole.
    const end = if (smith.value(bool)) used else smith.index(used + 1);
    var iterator: grpc.message.Iterator = .{ .bytes = wire[0..end], .limit = limit };
    var start: usize = 0;
    for (sent[0..count]) |message| {
        if (start == end) break;
        const body = start + grpc.message.prefix_len;
        if (body <= end and message.bytes.len > limit) {
            return std.testing.expectError(error.TooLarge, iterator.next());
        }
        if (body + message.bytes.len > end) return std.testing.expectError(error.Truncated, iterator.next());
        try std.testing.expectEqualDeep(message, (try iterator.next()).?);
        start = body + message.bytes.len;
    }
    try std.testing.expectEqual(null, try iterator.next());
}

fn codecs(_: void, smith: *Smith) !void {
    const codec = grpc.compression.all[smith.index(grpc.compression.all.len)];
    try std.testing.expectEqual(codec, grpc.compression.byName(codec.name));
    var buffer: [300]u8 = undefined;
    const size = smith.valueRangeAtMost(u16, 0, buffer.len);
    @memset(&buffer, smith.value(u8));
    _ = smith.slice(buffer[0..@min(size, 60)]);
    const text = buffer[0..size];
    const encoded = try gpa.alloc(u8, codec.maxEncodedLen(text.len));
    defer gpa.free(encoded);
    const len = try codec.encode(text, encoded);
    var plain: [300]u8 = undefined;
    try std.testing.expectEqual(text.len, try codec.decode(encoded[0..len], &plain));
    try std.testing.expectEqualStrings(text, plain[0..text.len]);
    // The room for the plain text is a limit.
    if (text.len > 0) try std.testing.expectError(error.BufferTooSmall, codec.decode(encoded[0..len], plain[0 .. text.len - 1]));
    // Changed bytes give an error, or no more than there is room for.
    for (0..smith.valueRangeAtMost(u8, 1, 3)) |_| encoded[smith.index(len)] = smith.value(u8);
    if (codec.decode(encoded[0..len], &plain)) |got| try std.testing.expect(got <= plain.len) else |_| {}
}

test "metadata reads back by the names on the wire" {
    try std.testing.fuzz({}, metadata, .{});
}

test "a timeout is never shorter than what was asked" {
    try std.testing.fuzz({}, timeouts, .{});
}

test "a status reads back, and any number is a code or an error" {
    try std.testing.fuzz({}, statuses, .{});
}

test "messages come whole out of a buffer that ends anywhere" {
    try std.testing.fuzz({}, messages, .{});
}

test "a codec gives back what it took" {
    try std.testing.fuzz({}, codecs, .{});
}
