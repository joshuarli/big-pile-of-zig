//! The caller's half of "UTF-8 validation is the caller's responsibility".
//!
//! A text message can split a codepoint between two frames, so a per-frame
//! check is wrong and a per-message check means buffering the whole thing.
//! `utf8.State` carries the position across frames, and `complete` answers at
//! the final frame.

const std = @import("std");
const testing = std.testing;
const utf8 = @import("stdx").utf8;
const server = @import("websocket").server;

/// Build a masked client frame in `out` and return it. The server role parses
/// masked payloads, so every frame here is masked.
fn frame(out: []u8, opcode: server.Opcode, fin: bool, payload: []const u8) []u8 {
    const mask_key = [4]u8{ 0x37, 0xFA, 0x21, 0x3D };
    var byte0: u8 = @backingInt(opcode);
    if (fin) byte0 |= 0x80;
    out[0] = byte0;
    out[1] = 0x80 | @as(u8, @intCast(payload.len));
    out[2..6].* = mask_key;
    @memcpy(out[6..][0..payload.len], payload);
    var mask: server.Mask = .init(mask_key);
    mask.apply(out[6..][0..payload.len]);
    return out[0 .. 6 + payload.len];
}

/// Feeds one frame and returns the payload chunks and the end marker.
const Collected = struct {
    data: [4][]u8 = undefined,
    data_len: usize = 0,
    ended: bool = false,
    end_opcode: server.Opcode = .continuation,
    utf8_failed_at: ?usize = null,
};

fn feedFrame(
    handler: *server.FrameHandler,
    state: *utf8.State,
    bytes: []u8,
    out: *Collected,
) !void {
    var input = bytes;
    while (true) {
        const result = handler.feed(input) catch return error.ParseFailed;
        input = input[result.consumed..];
        switch (result.message) {
            .data => |payload| {
                out.data[out.data_len] = payload;
                out.data_len += 1;
                // The library says which message this chunk belongs to, so a
                // caller does not have to remember the header.
                try testing.expectEqual(server.Opcode.text, handler.messageOpcode());
                try testing.expect(!handler.messageCompressed());
                const consumed = state.feed(payload);
                if (consumed != payload.len) {
                    out.utf8_failed_at = consumed;
                    return;
                }
            },
            .data_end => |end| {
                out.ended = true;
                out.end_opcode = end.opcode;
            },
            .need_more => return,
            else => unreachable,
        }
    }
}

test "a codepoint split between two frames is one text message" {
    var handler: server.FrameHandler = .init(.{});
    var state: utf8.State = .init;
    var out: Collected = .{};

    // U+4E2D is E4 B8 AD. The first frame takes two of its three bytes.
    var first_buf: [32]u8 = undefined;
    var second_buf: [32]u8 = undefined;
    const first = frame(&first_buf, .text, false, "\xE4\xB8");
    const second = frame(&second_buf, .continuation, true, "\xAD and caf\xC3\xA9");

    try feedFrame(&handler, &state, first, &out);
    try testing.expectEqual(@as(usize, 1), out.data_len);
    // Two bytes of a codepoint are a valid prefix, not a complete message.
    try testing.expect(state.ok());
    try testing.expectEqual(@as(u2, 2), state.partial());
    try testing.expect(!state.complete());

    try feedFrame(&handler, &state, second, &out);
    try testing.expectEqual(@as(usize, 2), out.data_len);
    try testing.expect(out.ended);
    try testing.expectEqual(server.Opcode.text, out.end_opcode);
    try testing.expect(state.complete());
}

test "a frame that breaks the sequence is rejected where it breaks" {
    var handler: server.FrameHandler = .init(.{});
    var state: utf8.State = .init;
    var out: Collected = .{};

    var buf: [32]u8 = undefined;
    // E4 opens a three-byte sequence, and `x` is not a continuation byte.
    const bytes = frame(&buf, .text, true, "caf\xE4x");
    try feedFrame(&handler, &state, bytes, &out);
    try testing.expectEqual(@as(usize, 3), out.utf8_failed_at.?);
    try testing.expect(!state.ok());
    try testing.expect(!state.complete());
}

test "a message that ends inside a codepoint is not complete" {
    var handler: server.FrameHandler = .init(.{});
    var state: utf8.State = .init;
    var out: Collected = .{};

    var buf: [32]u8 = undefined;
    // Two of U+4E2D's three bytes, and the message ends there.
    const bytes = frame(&buf, .text, true, "\xE4\xB8");
    try feedFrame(&handler, &state, bytes, &out);
    try testing.expect(out.ended);
    // Every byte extended a well-formed sequence, so the failure is the
    // missing tail, and `complete` is what reports it.
    try testing.expect(state.ok());
    try testing.expect(!state.complete());
}
