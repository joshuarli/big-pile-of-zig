//! The frame writers against the parsers, and frames read in pieces, on Zig's
//! coverage-guided fuzzer. `zig build fuzz` runs each target once over its
//! seeds.

const std = @import("std");
const websocket = @import("websocket");
const Smith = std.testing.Smith;
const gpa = std.testing.allocator;

/// What a handler reported, one line for each message.
const Transcript = struct {
    text: std.Io.Writer.Allocating = .init(gpa),
    data: std.ArrayList(u8) = .empty,
    failed: bool = false,

    fn deinit(self: *Transcript) void {
        self.text.deinit();
        self.data.deinit(gpa);
    }

    /// Returns whether the handler wants more input.
    fn add(self: *Transcript, message: anytype) !bool {
        const out = &self.text.writer;
        switch (message) {
            // The chunks of a message follow the input's pieces.
            .data => |bytes| try self.data.appendSlice(gpa, bytes),
            .data_end => |end| {
                try out.print("{t} {} {x}\n", .{ end.opcode, end.compressed, self.data.items });
                self.data.clearRetainingCapacity();
            },
            inline .ping, .pong, .close => |bytes, tag| try out.print("{t} {x}\n", .{ tag, bytes }),
            .need_more => return true,
        }
        return false;
    }

    fn feed(self: *Transcript, handler: anytype, piece: []u8) !void {
        var input = piece;
        while (true) {
            const result = handler.feed(input) catch |err| {
                try self.text.writer.print("{t} after {x}\n", .{ err, self.data.items });
                self.failed = true;
                return;
            };
            input = input[result.consumed..];
            if (!try self.add(result.message)) continue;
            return std.testing.expectEqual(0, input.len);
        }
    }

    /// Feeds `bytes` whole, or in pieces that `smith` cuts.
    fn read(role: type, options: role.Options, bytes: []const u8, smith: ?*Smith) !Transcript {
        const copy = try gpa.dupe(u8, bytes);
        defer gpa.free(copy);
        var transcript: Transcript = .{};
        errdefer transcript.deinit();
        var handler: role.FrameHandler = .init(options);
        var rest = copy;
        while (rest.len > 0 and !transcript.failed) {
            const size = if (smith) |random| random.valueRangeAtMost(u8, 1, 9) else rest.len;
            const piece = rest[0..@min(size, rest.len)];
            try transcript.feed(&handler, piece);
            rest = rest[piece.len..];
        }
        return transcript;
    }
};

const compression: websocket.server.Extension = .{ .permessage_deflate = .init };

fn writtenMessages(comptime writer_role: type, comptime reader_role: type, smith: *Smith) !void {
    var wire: std.Io.Writer.Allocating = .init(gpa);
    defer wire.deinit();
    var expected: std.Io.Writer.Allocating = .init(gpa);
    defer expected.deinit();
    const out = &wire.writer;
    for (0..smith.valueRangeAtMost(u8, 1, 3)) |_| {
        const opcode: websocket.server.Opcode = if (smith.value(bool)) .text else .binary;
        const compressed = smith.value(bool);
        // The lengths at which the header changes its form.
        var buffer: [65540]u8 = undefined;
        const size: usize = switch (smith.valueRangeAtMost(u8, 0, 40)) {
            0 => 125,
            1 => 126,
            2 => 65535,
            3 => 65536,
            else => |len| len,
        };
        const payload = buffer[0..size];
        @memset(payload, smith.value(u8));
        _ = smith.slice(payload[0..@min(size, 40)]);
        try expected.writer.print("{t} {} {x}\n", .{ opcode, compressed, payload });
        const options: writer_role.WriteFrameOptions = .{ .opcode = opcode, .compressed = compressed };
        if (smith.value(bool)) {
            try writer_role.writeFrame(out, payload, options);
            continue;
        }
        var message: writer_role.MessageWriter = .init(out, options);
        var rest = payload;
        var pings: std.Io.Writer.Allocating = .init(gpa);
        defer pings.deinit();
        for (0..smith.valueRangeAtMost(u8, 0, 3)) |_| {
            const cut = smith.valueRangeAtMost(u16, 0, @intCast(@min(rest.len, 300)));
            try message.writeChunk(rest[0..cut]);
            rest = rest[cut..];
            // A control frame can come between two fragments.
            if (!smith.value(bool)) continue;
            var ping: [5]u8 = undefined;
            const text = ping[0..smith.slice(&ping)];
            try pings.writer.print("ping {x}\n", .{text});
            try writer_role.writePing(out, text);
        }
        try message.finish(if (rest.len == 0 and smith.value(bool)) null else rest);
        // The pings are complete before the message is.
        const line = try std.fmt.allocPrint(gpa, "{t} {} ", .{ opcode, compressed });
        defer gpa.free(line);
        const at = std.mem.findLast(u8, expected.written(), line).?;
        const done = try gpa.dupe(u8, expected.written()[at..]);
        defer gpa.free(done);
        expected.shrinkRetainingCapacity(at);
        try expected.writer.writeAll(pings.written());
        try expected.writer.writeAll(done);
    }
    var read = try Transcript.read(reader_role, .{ .extension = compression }, wire.written(), null);
    defer read.deinit();
    try std.testing.expectEqualStrings(expected.written(), read.text.written());
}

fn clientToServer(_: void, smith: *Smith) !void {
    try writtenMessages(websocket.client, websocket.server, smith);
}

fn serverToClient(_: void, smith: *Smith) !void {
    try writtenMessages(websocket.server, websocket.client, smith);
}

fn anyFrames(_: void, smith: *Smith) !void {
    var wire: std.Io.Writer.Allocating = .init(gpa);
    defer wire.deinit();
    const masked = smith.value(bool);
    for (0..smith.valueRangeAtMost(u8, 1, 5)) |_| {
        var payload: [20]u8 = undefined;
        const text = payload[0..smith.slice(&payload)];
        const header: websocket.server.FrameHeader = .{
            .fin = smith.value(bool),
            .rsv = if (smith.value(u8) == 0) @bitCast(smith.value(u3)) else .empty,
            .opcode = @fromBackingInt(@intCast(smith.value(u4))),
            .payload_len = if (smith.value(u8) == 0) smith.value(u64) else text.len,
            .mask_key = if (masked != (smith.value(u8) == 0)) smith.value([4]u8) else null,
        };
        const buffer: websocket.server.FrameHeader.Buffer = .init(header);
        try std.testing.expectEqual(header.encodedLen(), buffer.constSlice().len);
        try buffer.write(&wire.writer);
        try wire.writer.writeAll(text);
    }
    if (smith.value(bool)) wire.shrinkRetainingCapacity(wire.written().len -| smith.value(u8));
    const extension: ?websocket.server.Extension = if (smith.value(bool)) compression else null;
    inline for (.{ websocket.server, websocket.client }) |role| {
        var whole = try Transcript.read(role, .{ .extension = extension }, wire.written(), null);
        defer whole.deinit();
        var pieces = try Transcript.read(role, .{ .extension = extension }, wire.written(), smith);
        defer pieces.deinit();
        try std.testing.expectEqualStrings(whole.text.written(), pieces.text.written());
        if (!whole.failed) try std.testing.expectEqualStrings(whole.data.items, pieces.data.items);
    }
}

fn maskInPieces(_: void, smith: *Smith) !void {
    var buffer: [70]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    const key = smith.value([4]u8);
    var masked = buffer;
    var mask: websocket.server.Mask = .init(key);
    var rest = masked[0..text.len];
    while (rest.len > 0) {
        const size = smith.valueRangeAtMost(u8, 1, @intCast(rest.len));
        mask.apply(rest[0..size]);
        rest = rest[size..];
    }
    for (text, masked[0..text.len], 0..) |plain, byte, at| {
        try std.testing.expectEqual(plain ^ key[at % 4], byte);
    }
}

test "a server reads the messages a client wrote" {
    try std.testing.fuzz({}, clientToServer, .{});
}

test "a client reads the messages a server wrote" {
    try std.testing.fuzz({}, serverToClient, .{});
}

test "frames in pieces read as they do whole" {
    try std.testing.fuzz({}, anyFrames, .{});
}

test "a mask applied in pieces follows RFC 6455" {
    try std.testing.fuzz({}, maskInPieces, .{});
}
