//! Applies parsed events to a `Vaxis`. Adapted from `handleEventGeneric` in
//! libvaxis's `src/loop.zig`, without its event loop.

const std = @import("std");

const GraphemeCache = @import("GraphemeCache.zig");
const Parser = @import("Parser.zig");
const vaxis = @import("main.zig");
const Vaxis = @import("Vaxis.zig");

const log = std.log.scoped(.vaxis);

/// Record what `event` says about the terminal on `vx`, and pass the rest to
/// `sink.postEvent`, which takes an `Event` and may fail.
///
/// `Event` is the caller's tagged union. A field with the name of a
/// `vaxis.Event` field opts into that event; events with no field are dropped.
/// Capability events are recorded and not posted, except the late ones
/// `Vaxis.queries_done` describes.
///
/// Key text is copied to `cache`, a ring that is reused, so a key stays valid
/// only while it holds. Paste and clipboard text allocated with
/// `paste_allocator` belongs to the sink once posted, and is freed here when
/// it is dropped or refused.
///
/// After a `winsize` event, `vx.state.in_band_resize` is set: the terminal
/// reports its size in the input, and SIGWINCH can be ignored.
pub fn dispatch(
    sink: anytype,
    vx: *Vaxis,
    cache: *GraphemeCache,
    Event: type,
    event: vaxis.Event,
    paste_allocator: ?std.mem.Allocator,
) !void {
    switch (event) {
        .cursor_position => {
            // Capability probe answers never get here: the parser claims them
            // under the request lock, so every report is an application's.
            if (@hasField(Event, "cursor_position")) {
                return sink.postEvent(.{ .cursor_position = event.cursor_position });
            }
        },
        .paste => |text| {
            if (@hasField(Event, "paste")) {
                errdefer if (paste_allocator) |allocator| allocator.free(text);
                return sink.postEvent(.{ .paste = text });
            }
            if (paste_allocator) |allocator| allocator.free(text);
        },
        .clipboard => |contents| {
            if (@hasField(Event, "clipboard")) {
                errdefer if (paste_allocator) |allocator| contents.deinit(allocator);
                return sink.postEvent(.{ .clipboard = contents });
            }
            if (paste_allocator) |allocator| contents.deinit(allocator);
        },
        .clipboard_types => |types| {
            if (@hasField(Event, "clipboard_types")) {
                errdefer if (paste_allocator) |allocator| types.deinit(allocator);
                return sink.postEvent(.{ .clipboard_types = types });
            }
            if (paste_allocator) |allocator| types.deinit(allocator);
        },
        .clipboard_error => |err| {
            if (@hasField(Event, "clipboard_error")) {
                return sink.postEvent(.{ .clipboard_error = err });
            }
        },
        .clipboard_write => |status| {
            if (@hasField(Event, "clipboard_write")) {
                return sink.postEvent(.{ .clipboard_write = status });
            }
        },
        .cap_clipboard => {
            log.info("clipboard capability detected", .{});
            vx.caps.clipboard = true;
        },
        .terminal_version => |identity| {
            // Stored on Vaxis.caps rather than forwarded: capability bookkeeping
            // is internal. The slice borrows the input, so there is nothing to
            // release.
            vx.setTerminalVersion(identity);
        },
        .key_press => |key| {
            if (@hasField(Event, "key_press")) {
                // The parser's text borrows the input or its own buffer.
                var mut_key = key;
                if (key.text) |text| {
                    mut_key.text = cache.put(text);
                }
                return sink.postEvent(.{ .key_press = mut_key });
            }
        },
        .key_release => |key| {
            if (@hasField(Event, "key_release")) {
                // The parser's text borrows the input or its own buffer.
                var mut_key = key;
                if (key.text) |text| {
                    mut_key.text = cache.put(text);
                }
                return sink.postEvent(.{ .key_release = mut_key });
            }
        },
        .mouse => |mouse| {
            if (@hasField(Event, "mouse")) {
                return sink.postEvent(.{ .mouse = vx.translateMouse(mouse) });
            }
        },
        .mouse_leave => {
            if (@hasField(Event, "mouse_leave")) {
                return sink.postEvent(.mouse_leave);
            }
        },
        .focus_in => {
            if (@hasField(Event, "focus_in")) {
                return sink.postEvent(.focus_in);
            }
        },
        .focus_out => {
            if (@hasField(Event, "focus_out")) {
                return sink.postEvent(.focus_out);
            }
        },
        .color_report => |report| {
            if (@hasField(Event, "color_report")) {
                return sink.postEvent(.{ .color_report = report });
            }
        },
        .color_scheme => |scheme| {
            if (@hasField(Event, "color_scheme")) {
                return sink.postEvent(.{ .color_scheme = scheme });
            }
        },
        .graphics_reply => |reply| {
            if (@hasField(Event, "graphics_reply")) {
                return sink.postEvent(.{ .graphics_reply = reply });
            }
        },
        .cap_kitty_keyboard => {
            log.info("kitty keyboard capability detected", .{});
            vx.caps.kitty_keyboard = true;
        },
        .cap_kitty_graphics => {
            if (!vx.caps.kitty_graphics) {
                log.info("kitty graphics capability detected", .{});
                vx.caps.kitty_graphics = true;
                // Wake the app to render images that arrived late
                if (@hasField(Event, "cap_kitty_graphics") and vx.queries_done.load(.unordered))
                    return sink.postEvent(.cap_kitty_graphics);
            }
        },
        .cap_kitty_graphics_features => |features| {
            vx.addGraphicsFeatures(features);
            // Wake the app for features confirmed after the queries
            if (@hasField(Event, "cap_kitty_graphics_features") and vx.queries_done.load(.unordered))
                return sink.postEvent(.{ .cap_kitty_graphics_features = features });
        },
        .cap_rgb => {
            log.info("rgb capability detected", .{});
            vx.caps.rgb = true;
        },
        .cap_unicode => {
            log.info("unicode capability detected", .{});
            vx.caps.unicode = .unicode;
            vx.screen.width_method = .unicode;
        },
        .cap_sgr_pixels => {
            log.info("pixel mouse capability detected", .{});
            vx.caps.sgr_pixels = true;
        },
        .cap_color_scheme_updates => {
            log.info("color_scheme_updates capability detected", .{});
            vx.caps.color_scheme_updates = true;
        },
        .cap_multi_cursor => {
            log.info("multi cursor capability detected", .{});
            vx.caps.multi_cursor = true;
        },
        .cap_program_status => {
            log.info("program status capability detected", .{});
            vx.caps.program_status = true;
        },
        .cap_da1 => {
            // DA1 is sent after both probes, so any probe report that
            // has not arrived by now never will.
            vx.finishQueries();
            // Stored first, so a reply that beats queryTerminal to its wait
            // still ends it.
            vx.query_futex.store(1, .release);
            std.Io.futexWake(vx.io, std.atomic.Value(u32), &vx.query_futex, 10);
        },
        .winsize => |winsize| {
            vx.state.in_band_resize = true;
            if (@hasField(Event, "winsize")) {
                return sink.postEvent(.{ .winsize = winsize });
            }
        },
    }
}

test "cursor queries deliver reports without interfering with capability probes" {
    const testing = std.testing;
    var env = try testing.environ.createMap(testing.allocator);
    defer env.deinit();
    var tty: std.Io.Writer.Allocating = .init(testing.allocator);
    defer tty.deinit();
    var vx = try vaxis.init(testing.io, testing.allocator, &env, .{});
    defer vx.deinit(testing.allocator, &tty.writer);
    const Event = union(enum) {
        cursor_position: vaxis.Screen.Cursor,
        key_press: vaxis.Key,
    };
    var sink: TestSink(Event) = .{};
    var parser: Parser = .{ .cursor_position_requests = &vx.cursor_position_requests };
    var cache: GraphemeCache = .{};

    try vx.queryTerminalSend(&tty.writer);
    try testing.expectError(error.TerminalQueriesPending, vx.queryCursorPosition(&tty.writer));
    for ([_][]const u8{ "\x1b[1;2R", "\x1b[1;3R", "\x1b[?c" }) |input|
        try feedForTest(&sink, &vx, &parser, &cache, Event, input);
    try testing.expect(vx.caps.explicit_width);
    try testing.expect(vx.caps.scaled_text);
    try testing.expectEqual(@as(usize, 0), vx.cursor_position_requests.pending());
    try testing.expectEqual(@as(?Event, null), sink.tryEvent());

    var writer: std.Io.Writer.Allocating = .init(testing.allocator);
    defer writer.deinit();
    try vx.queryCursorPosition(&writer.writer);
    try vx.queryCursorPosition(&writer.writer);
    try testing.expectEqualStrings("\x1b[6n\x1b[6n", writer.written());
    try testing.expectEqual(@as(usize, 2), vx.cursor_position_requests.pending());
    try testing.expectError(error.CursorPositionQueriesPending, vx.queryTerminalSend(&tty.writer));

    for (0..2) |_| {
        const result = try parser.parse("\x1b[12;34R", null);
        try dispatch(&sink, &vx, &cache, Event, result.event.?, null);
        const report = sink.tryEvent().?.cursor_position;
        try testing.expectEqual(@as(u16, 11), report.row);
        try testing.expectEqual(@as(u16, 33), report.col);
    }
    try testing.expectEqual(@as(usize, 0), vx.cursor_position_requests.pending());

    // Consumers that don't opt into cursor reports silently discard them.
    const KeyEvent = union(enum) { key_press: vaxis.Key };
    var key_loop: TestSink(KeyEvent) = .{};
    try vx.queryCursorPosition(&writer.writer);
    const result = try parser.parse("\x1b[1;1R", null);
    try dispatch(&key_loop, &vx, &cache, KeyEvent, result.event.?, null);
    try testing.expectEqual(@as(?KeyEvent, null), key_loop.tryEvent());
    try testing.expectEqual(@as(usize, 0), vx.cursor_position_requests.pending());

    // Expired cursor queries must not block capability discovery indefinitely.
    try vx.queryCursorPosition(&writer.writer);
    const requests = &vx.cursor_position_requests;
    requests.last_request_at = requests.last_request_at.subDuration(.fromSeconds(2));
    // A fresh query registers the two probe reports, so they are accounted for
    // instead of being inferred from a misparsed F3.
    try vx.queryTerminalSend(&tty.writer);
    try testing.expectEqual(@as(usize, 2), vx.cursor_position_requests.pending());
    try testing.expect(vx.cursor_position_requests.probe_window);
}

test "a probe report that never arrives is cancelled when the query window closes" {
    const testing = std.testing;
    var env = try testing.environ.createMap(testing.allocator);
    defer env.deinit();
    var tty: std.Io.Writer.Allocating = .init(testing.allocator);
    defer tty.deinit();
    var vx = try vaxis.init(testing.io, testing.allocator, &env, .{});
    defer vx.deinit(testing.allocator, &tty.writer);
    const Event = union(enum) {
        cursor_position: vaxis.Screen.Cursor,
        key_press: vaxis.Key,
    };
    var sink: TestSink(Event) = .{};
    var parser: Parser = .{ .cursor_position_requests = &vx.cursor_position_requests };
    var cache: GraphemeCache = .{};

    try vx.queryTerminalSend(&tty.writer);
    try testing.expectEqual(@as(usize, 2), vx.cursor_position_requests.pending());

    // Only the first probe is answered. A terminal that ignores the second one
    // must not leave a request behind that a later application report would be
    // credited against.
    try feedForTest(&sink, &vx, &parser, &cache, Event, "\x1b[1;2R");
    try testing.expectEqual(@as(usize, 1), vx.cursor_position_requests.pending());

    // DA1 closes the window and applies what the probes reported.
    try feedForTest(&sink, &vx, &parser, &cache, Event, "\x1b[?62;22c");
    try testing.expect(vx.queries_done.load(.unordered));
    try testing.expect(vx.caps.explicit_width);
    try testing.expect(!vx.caps.scaled_text);
    try testing.expectEqual(@as(usize, 0), vx.cursor_position_requests.pending());
    try testing.expectEqual(@as(?Event, null), sink.tryEvent());

    // The query window is closed, so an application query works straight away.
    var writer: std.Io.Writer.Allocating = .init(testing.allocator);
    defer writer.deinit();
    try vx.queryCursorPosition(&writer.writer);
}

test "a late probe report is still claimed" {
    const testing = std.testing;
    var env = try testing.environ.createMap(testing.allocator);
    defer env.deinit();
    var tty: std.Io.Writer.Allocating = .init(testing.allocator);
    defer tty.deinit();
    var vx = try vaxis.init(testing.io, testing.allocator, &env, .{});
    defer vx.deinit(testing.allocator, &tty.writer);
    const Event = union(enum) {
        cursor_position: vaxis.Screen.Cursor,
        key_press: vaxis.Key,
    };
    var sink: TestSink(Event) = .{};
    var parser: Parser = .{ .cursor_position_requests = &vx.cursor_position_requests };
    var cache: GraphemeCache = .{};

    try vx.queryTerminalSend(&tty.writer);
    // The terminal takes longer than the one-second request expiry to answer.
    // While the query window is open the probe requests do not expire, so the
    // parser still claims both answers instead of returning Shift+F3 and Alt+F3.
    const requests = &vx.cursor_position_requests;
    requests.last_request_at = requests.last_request_at.subDuration(.fromMilliseconds(1500));
    for ([_][]const u8{ "\x1b[1;2R", "\x1b[1;3R" }) |input| {
        const report = try parser.parse(input, null);
        try testing.expectEqual(@as(?vaxis.Event, null), report.event);
        try testing.expectEqual(input.len, report.n);
    }
    try feedForTest(&sink, &vx, &parser, &cache, Event, "\x1b[?62;22c");

    try testing.expect(vx.caps.explicit_width);
    try testing.expect(vx.caps.scaled_text);
    try testing.expectEqual(@as(?Event, null), sink.tryEvent());
}

test "a query timeout cancels the probe reports it was waiting for" {
    const testing = std.testing;
    var env = try testing.environ.createMap(testing.allocator);
    defer env.deinit();
    var tty: std.Io.Writer.Allocating = .init(testing.allocator);
    defer tty.deinit();
    var vx = try vaxis.init(testing.io, testing.allocator, &env, .{});
    defer vx.deinit(testing.allocator, &tty.writer);

    // Nothing answers, so the query times out instead of closing on DA1.
    try vx.queryTerminal(&tty.writer, .fromMilliseconds(1));
    try testing.expectEqual(@as(usize, 0), vx.cursor_position_requests.pending());

    // Within the second the stale requests would have lived, querying again
    // must work rather than fail with CursorPositionQueriesPending.
    try vx.queryTerminalSend(&tty.writer);
}

test "a DA1 that arrives before queryTerminal waits still ends the wait" {
    const testing = std.testing;
    var env = try testing.environ.createMap(testing.allocator);
    defer env.deinit();
    // The terminal's reply is dispatched from the flush that sends the query.
    const Replying = struct {
        interface: std.Io.Writer,
        vx: *Vaxis,

        fn drain(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
            w.end = 0;
            var n = data[data.len - 1].len * splat;
            for (data[0 .. data.len - 1]) |bytes| n += bytes.len;
            return n;
        }

        fn flush(w: *std.Io.Writer) std.Io.Writer.Error!void {
            w.end = 0;
            const self: *@This() = @alignCast(@fieldParentPtr("interface", w));
            var sink: TestSink(vaxis.Event) = .{};
            var cache: GraphemeCache = .{};
            dispatch(&sink, self.vx, &cache, vaxis.Event, .cap_da1, null) catch return error.WriteFailed;
        }
    };
    var buffer: [64]u8 = undefined;
    var vx = try vaxis.init(testing.io, testing.allocator, &env, .{});
    var tty: Replying = .{
        .interface = .{ .buffer = &buffer, .vtable = &.{ .drain = Replying.drain, .flush = Replying.flush } },
        .vx = &vx,
    };
    defer vx.deinit(testing.allocator, &tty.interface);

    const start: std.Io.Timestamp = .now(testing.io, .awake);
    try vx.queryTerminal(&tty.interface, .fromSeconds(20));
    try testing.expect(start.durationTo(.now(testing.io, .awake)).toSeconds() < 15);
}

test "program status reply sets the capability" {
    const testing = std.testing;
    var env = try testing.environ.createMap(testing.allocator);
    defer env.deinit();
    var tty: std.Io.Writer.Allocating = .init(testing.allocator);
    defer tty.deinit();
    var vx = try vaxis.init(testing.io, testing.allocator, &env, .{});
    defer vx.deinit(testing.allocator, &tty.writer);
    var sink: TestSink(vaxis.Event) = .{};
    var parser: Parser = .{};
    var cache: GraphemeCache = .{};

    try testing.expect(!vx.caps.program_status);
    const result = try parser.parse("\x1b]7501;?\x1b\\", null);
    try dispatch(&sink, &vx, &cache, vaxis.Event, result.event.?, null);
    try testing.expect(vx.caps.program_status);
    try testing.expectEqual(@as(?vaxis.Event, null), sink.tryEvent());
}

test "graphics replies reach apps that ask for them" {
    const testing = std.testing;
    var env = try testing.environ.createMap(testing.allocator);
    defer env.deinit();
    var tty: std.Io.Writer.Allocating = .init(testing.allocator);
    defer tty.deinit();
    var vx = try vaxis.init(testing.io, testing.allocator, &env, .{});
    defer vx.deinit(testing.allocator, &tty.writer);
    var parser: Parser = .{};
    var cache: GraphemeCache = .{};
    const reply = (try parser.parse("\x1b_Gi=9;ENOENT:gone\x1b\\", null)).event.?;

    var sink: TestSink(vaxis.Event) = .{};
    try dispatch(&sink, &vx, &cache, vaxis.Event, reply, null);
    try testing.expectEqual(
        vaxis.Event{ .graphics_reply = .{ .image_id = 9, .err = .not_found } },
        sink.tryEvent().?,
    );

    const KeysOnly = union(enum) { key_press: vaxis.Key };
    var keys_only: TestSink(KeysOnly) = .{};
    try dispatch(&keys_only, &vx, &cache, KeysOnly, reply, null);
    try testing.expectEqual(@as(?KeysOnly, null), keys_only.tryEvent());
    try testing.expect(!vx.caps.kitty_graphics);
}

test "graphics found after the queries wake the app" {
    const testing = std.testing;
    var env = try testing.environ.createMap(testing.allocator);
    defer env.deinit();
    var tty: std.Io.Writer.Allocating = .init(testing.allocator);
    defer tty.deinit();
    var vx = try vaxis.init(testing.io, testing.allocator, &env, .{});
    defer vx.deinit(testing.allocator, &tty.writer);
    const Event = union(enum) {
        key_press: vaxis.Key,
        cap_kitty_graphics,
    };
    var sink: TestSink(Event) = .{};
    var parser: Parser = .{ .cursor_position_requests = &vx.cursor_position_requests };
    var cache: GraphemeCache = .{};

    try vx.queryTerminalSend(&tty.writer);
    try feedForTest(&sink, &vx, &parser, &cache, Event, "\x1b[?62;22c");
    try testing.expect(!vx.caps.kitty_graphics);

    try feedForTest(&sink, &vx, &parser, &cache, Event, "\x1b_Gi=4294967295;OK\x1b\\");
    try testing.expect(vx.caps.kitty_graphics);
    try testing.expectEqual(@as(?Event, .cap_kitty_graphics), sink.tryEvent());
}

test "paste dispatch transfers or frees clipboard text" {
    const testing = std.testing;
    var env = try testing.environ.createMap(testing.allocator);
    defer env.deinit();
    var tty: std.Io.Writer.Allocating = .init(testing.allocator);
    defer tty.deinit();
    var vx = try vaxis.init(testing.io, testing.allocator, &env, .{});
    defer vx.deinit(testing.allocator, &tty.writer);
    var sink: TestSink(vaxis.Event) = .{};
    var cache: GraphemeCache = .{};

    const events = [_]vaxis.Event{
        .{ .key_press = .{ .codepoint = vaxis.Key.enter } },
        .{ .key_press = .{ .codepoint = vaxis.Key.enter } },
    };
    for (events) |event| try dispatch(&sink, &vx, &cache, vaxis.Event, event, testing.allocator);
    for (events) |event| try testing.expectEqualDeep(event, sink.tryEvent().?);
    try testing.expectEqual(@as(?vaxis.Event, null), sink.tryEvent());

    const text = try testing.allocator.dupe(u8, "clipboard\ntext");
    try dispatch(&sink, &vx, &cache, vaxis.Event, .{ .paste = text }, testing.allocator);
    const pasted = sink.tryEvent().?.paste;
    defer testing.allocator.free(pasted);
    try testing.expectEqualStrings("clipboard\ntext", pasted);

    const KeyEvent = union(enum) { key_press: vaxis.Key };
    var keys: TestSink(KeyEvent) = .{};
    try dispatch(
        &keys,
        &vx,
        &cache,
        KeyEvent,
        .{ .paste = try testing.allocator.dupe(u8, "ignored") },
        testing.allocator,
    );
    try testing.expectEqual(@as(?KeyEvent, null), keys.tryEvent());
}

test "a paste the sink refuses is freed" {
    const Event = union(enum) { paste: []const u8 };
    const Refusing = struct {
        fn postEvent(_: @This(), _: Event) error{Closed}!void {
            return error.Closed;
        }
    };
    var vx: Vaxis = undefined;
    var cache: GraphemeCache = .{};
    const text = try std.testing.allocator.dupe(u8, "owned paste");
    try std.testing.expectError(error.Closed, dispatch(
        Refusing{},
        &vx,
        &cache,
        Event,
        .{ .paste = text },
        std.testing.allocator,
    ));
}

test "terminal version is stored on caps and its payload is released" {
    const testing = std.testing;
    var env = try testing.environ.createMap(testing.allocator);
    defer env.deinit();
    var tty: std.Io.Writer.Allocating = .init(testing.allocator);
    defer tty.deinit();
    var vx = try vaxis.init(testing.io, testing.allocator, &env, .{});
    defer vx.deinit(testing.allocator, &tty.writer);
    var sink: TestSink(vaxis.Event) = .{};
    var cache: GraphemeCache = .{};

    // The payload borrows the input, so the handler must still work for a
    // caller that supplied no allocator at all.
    const identity = "kitty(0.42.2)";
    try dispatch(
        &sink,
        &vx,
        &cache,
        vaxis.Event,
        .{ .terminal_version = identity },
        testing.allocator,
    );

    try testing.expectEqualStrings("kitty(0.42.2)", vx.terminalVersion());
    // Capability bookkeeping stays internal; it is not posted to the sink.
    try testing.expectEqual(@as(?vaxis.Event, null), sink.tryEvent());
}

test "a duplicate DA1 does not consume an application request" {
    const testing = std.testing;
    var env = try testing.environ.createMap(testing.allocator);
    defer env.deinit();
    var tty: std.Io.Writer.Allocating = .init(testing.allocator);
    defer tty.deinit();
    var vx = try vaxis.init(testing.io, testing.allocator, &env, .{});
    defer vx.deinit(testing.allocator, &tty.writer);
    const Event = union(enum) {
        cursor_position: vaxis.Screen.Cursor,
        key_press: vaxis.Key,
    };
    var sink: TestSink(Event) = .{};
    var parser: Parser = .{ .cursor_position_requests = &vx.cursor_position_requests };
    var cache: GraphemeCache = .{};

    // A complete discovery: both probes answer and DA1 closes the window.
    try vx.queryTerminalSend(&tty.writer);
    for ([_][]const u8{ "\x1b[1;1R", "\x1b[1;1R", "\x1b[?62;22c" }) |input|
        try feedForTest(&sink, &vx, &parser, &cache, Event, input);

    // The application then queries the cursor, and the terminal repeats DA1.
    var writer: std.Io.Writer.Allocating = .init(testing.allocator);
    defer writer.deinit();
    try vx.queryCursorPosition(&writer.writer);
    try feedForTest(&sink, &vx, &parser, &cache, Event, "\x1b[?62;22c");
    try testing.expectEqual(@as(usize, 1), vx.cursor_position_requests.pending());

    // Its report still arrives as a report.
    try feedForTest(&sink, &vx, &parser, &cache, Event, "\x1b[3;4R");
    const got = sink.tryEvent().?.cursor_position;
    try testing.expectEqual(@as(u16, 2), got.row);
    try testing.expectEqual(@as(u16, 3), got.col);
}

test "a terminal without OSC 66 does not leak its probe reports as F3" {
    const testing = std.testing;
    var env = try testing.environ.createMap(testing.allocator);
    defer env.deinit();
    var tty: std.Io.Writer.Allocating = .init(testing.allocator);
    defer tty.deinit();
    var vx = try vaxis.init(testing.io, testing.allocator, &env, .{});
    defer vx.deinit(testing.allocator, &tty.writer);
    const Event = union(enum) {
        cursor_position: vaxis.Screen.Cursor,
        key_press: vaxis.Key,
    };
    var sink: TestSink(Event) = .{};
    var parser: Parser = .{ .cursor_position_requests = &vx.cursor_position_requests };
    var cache: GraphemeCache = .{};

    try vx.queryTerminalSend(&tty.writer);

    // A terminal without OSC 66 swallows both probe payloads, so both reports
    // leave the cursor on the first column. In the legacy key encoding this
    // is an unmodified F3, which must not reach the application.
    for (0..2) |_| try feedForTest(&sink, &vx, &parser, &cache, Event, "\x1b[1;1R");
    try feedForTest(&sink, &vx, &parser, &cache, Event, "\x1b[?62;22c");

    try testing.expect(!vx.caps.explicit_width);
    try testing.expect(!vx.caps.scaled_text);
    if (sink.tryEvent()) |event| {
        std.debug.print("leaked event: {any}\n", .{event});
        return error.TestUnexpectedResult;
    }
}

test "a real F3 during the query window reaches the application" {
    const testing = std.testing;
    var env = try testing.environ.createMap(testing.allocator);
    defer env.deinit();
    var tty: std.Io.Writer.Allocating = .init(testing.allocator);
    defer tty.deinit();
    var vx = try vaxis.init(testing.io, testing.allocator, &env, .{});
    defer vx.deinit(testing.allocator, &tty.writer);
    const Event = union(enum) {
        cursor_position: vaxis.Screen.Cursor,
        key_press: vaxis.Key,
    };
    var sink: TestSink(Event) = .{};
    var parser: Parser = .{ .cursor_position_requests = &vx.cursor_position_requests };
    var cache: GraphemeCache = .{};

    try vx.queryTerminalSend(&tty.writer);
    // The user presses F3 (SS3 R) before the terminal answers the probes. It
    // is not a cursor report, so it must neither be taken for a probe answer
    // nor shift the answers onto the wrong probes.
    try feedForTest(&sink, &vx, &parser, &cache, Event, "\x1bOR");
    for ([_][]const u8{ "\x1b[1;2R", "\x1b[1;3R", "\x1b[?62;22c" }) |input|
        try feedForTest(&sink, &vx, &parser, &cache, Event, input);

    const key = sink.tryEvent().?.key_press;
    try testing.expectEqual(vaxis.Key.f3, key.codepoint);
    try testing.expectEqual(@as(?Event, null), sink.tryEvent());
    try testing.expect(vx.caps.explicit_width);
    try testing.expect(vx.caps.scaled_text);
}

test "finishQueries guesses graphics features only without feature replies" {
    const testing = std.testing;
    var env = try testing.environ.createMap(testing.allocator);
    defer env.deinit();
    var tty: std.Io.Writer.Allocating = .init(testing.allocator);
    defer tty.deinit();
    const Event = union(enum) { key_press: vaxis.Key };
    for ([_]enum { none, early, late }{ .none, .early, .late }) |answered| {
        var vx = try vaxis.init(testing.io, testing.allocator, &env, .{});
        defer vx.deinit(testing.allocator, &tty.writer);
        var sink: TestSink(Event) = .{};
        var parser: Parser = .{ .cursor_position_requests = &vx.cursor_position_requests };
        var cache: GraphemeCache = .{};

        try vx.queryTerminalSend(&tty.writer);
        try feedForTest(&sink, &vx, &parser, &cache, Event, "\x1b_Gi=4294967295;OK\x1b\\");
        const reply = "\x1b_Gi=4294967294,e=p,P=1;OK\x1b\\";
        if (answered == .early) try feedForTest(&sink, &vx, &parser, &cache, Event, reply);
        vx.finishQueries();
        if (answered == .late) try feedForTest(&sink, &vx, &parser, &cache, Event, reply);

        try testing.expect(vx.caps.kitty_graphics);
        const guessed: vaxis.graphics.kitty.Features = .{ .placeholders = true, .animation = true, .compose = true };
        const confirmed: vaxis.graphics.kitty.Features = .{ .relative = true };
        try testing.expectEqual(if (answered == .none) guessed else confirmed, vx.caps.kitty_graphics_features);
        try testing.expectEqual(answered == .none, vx.caps.kitty_graphics_features_guessed);
    }
}

test "finishQueries applies the probe columns once" {
    const testing = std.testing;
    var env = try testing.environ.createMap(testing.allocator);
    defer env.deinit();
    var tty: std.Io.Writer.Allocating = .init(testing.allocator);
    defer tty.deinit();
    var vx = try vaxis.init(testing.io, testing.allocator, &env, .{});
    defer vx.deinit(testing.allocator, &tty.writer);
    const Event = union(enum) {
        cursor_position: vaxis.Screen.Cursor,
        key_press: vaxis.Key,
    };
    var sink: TestSink(Event) = .{};
    var parser: Parser = .{ .cursor_position_requests = &vx.cursor_position_requests };
    var cache: GraphemeCache = .{};

    try vx.queryTerminalSend(&tty.writer);
    for ([_][]const u8{ "\x1b[1;2R", "\x1b[1;3R" }) |input|
        try feedForTest(&sink, &vx, &parser, &cache, Event, input);
    // Nothing is applied until the window closes.
    try testing.expect(!vx.caps.explicit_width);

    vx.finishQueries();
    try testing.expect(vx.caps.explicit_width);
    try testing.expect(vx.caps.scaled_text);
    try testing.expect(vx.queries_done.load(.unordered));

    // A second close, as when DA1 races the query timeout, changes nothing.
    vx.caps.scaled_text = false;
    vx.finishQueries();
    try testing.expect(!vx.caps.scaled_text);
    try testing.expectEqual(@as(usize, 0), vx.cursor_position_requests.pending());
}

/// Keeps posted events in order, in place of an application's queue.
fn TestSink(Event: type) type {
    return struct {
        events: [8]Event = undefined,
        head: usize = 0,
        tail: usize = 0,

        fn postEvent(self: *@This(), event: Event) error{Full}!void {
            if (self.tail == self.events.len) return error.Full;
            self.events[self.tail] = event;
            self.tail += 1;
        }

        fn tryEvent(self: *@This()) ?Event {
            if (self.head == self.tail) return null;
            defer self.head += 1;
            return self.events[self.head];
        }
    };
}

/// Parse one input and dispatch its event, if any. Capability probe answers
/// are consumed by the parser and produce no event.
fn feedForTest(
    sink: anytype,
    vx: *Vaxis,
    parser: *Parser,
    cache: *GraphemeCache,
    Event: type,
    input: []const u8,
) !void {
    const result = try parser.parse(input, null);
    try std.testing.expectEqual(input.len, result.n);
    if (result.event) |event| try dispatch(sink, vx, cache, Event, event, null);
}
