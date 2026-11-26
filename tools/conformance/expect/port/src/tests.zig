// Conformance tests for the ported expect library. Every case drives a real
// child through a PTY. The shapes are taken from XSH
// 88c37ad:tests/core_compat_extra/pty.rs (prompt, EOT, whole-call timeout).

const std = @import("std");
const expect = @import("root.zig");

const gpa = std.testing.allocator;
const io = std.testing.io;
const Regex = expect.zregex.Regex;
const Session = expect.Session;

const Fixture = struct {
    env: std.process.Environ.Map,
    session: Session,

    fn init(f: *Fixture, buffer: []u8, script: []const u8) !void {
        f.env = try std.testing.environ.createMap(gpa);
        errdefer f.env.deinit();
        f.session = try Session.spawn(io, gpa, buffer, .{
            .argv = &.{ "/bin/sh", "-c", script },
            .environ_map = &f.env,
            .transport = .pty,
            .window = .{ .rows = 24, .cols = 80 },
        });
    }

    fn deinit(f: *Fixture) void {
        f.session.deinit();
        f.env.deinit();
    }
};

test "a prompt is matched through a PTY and a line sent back is read" {
    var buffer: [1024]u8 = undefined;
    var fixture: Fixture = undefined;
    try fixture.init(&buffer, "printf 'Name: '; read -r name; printf '\\nhello %s\\n' \"$name\"");
    defer fixture.deinit();

    var prompt = try Regex.compile(gpa, "Name: ");
    defer prompt.deinit(gpa);
    const Prompt = enum { name };
    var found = try fixture.session.expect(Prompt, &.{.{ .tag = .name, .regex = &prompt }}, expect.within(.fromSeconds(5)));
    defer found.deinit(gpa);
    try std.testing.expectEqual(Prompt.name, found.tag);

    try fixture.session.sendLine("josh");
    var reply = try Regex.compile(gpa, "(hello \\w+)\\r?\\n");
    defer reply.deinit(gpa);
    var answer = try fixture.session.expect(void, &.{.{ .tag = {}, .regex = &reply }}, expect.within(.fromSeconds(5)));
    defer answer.deinit(gpa);
    try std.testing.expectEqualStrings("hello josh", answer.group(1).?);
}

test "a whole-call timeout is enforced while a child keeps printing" {
    var buffer: [4096]u8 = undefined;
    var fixture: Fixture = undefined;
    try fixture.init(&buffer, "while :; do echo tick; sleep 0.01; done");
    defer fixture.deinit();

    var never = try Regex.compile(gpa, "tock");
    defer never.deinit(gpa);
    const began = std.Io.Clock.awake.now(io);
    const result = fixture.session.expect(void, &.{.{ .tag = {}, .regex = &never }}, expect.within(.fromMilliseconds(150)));
    if (result) |matched| {
        var value = matched;
        value.deinit(gpa);
        return error.TestUnexpectedMatch;
    } else |err| try std.testing.expectEqual(error.Timeout, err);
    const elapsed = began.durationTo(std.Io.Clock.awake.now(io));
    try std.testing.expect(elapsed.toMilliseconds() >= 140);
    try std.testing.expect(elapsed.toMilliseconds() < 2000);
}

test "EOF character ends canonical input on a terminal" {
    var buffer: [1024]u8 = undefined;
    var fixture: Fixture = undefined;
    try fixture.init(&buffer, "exec cat");
    defer fixture.deinit();

    try fixture.session.sendLine("abc");
    try fixture.session.sendEof();
    var echoed = try Regex.compile(gpa, "(abc)\\r?\\n");
    defer echoed.deinit(gpa);
    var result = try fixture.session.expect(void, &.{.{ .tag = {}, .regex = &echoed }}, expect.within(.fromSeconds(5)));
    defer result.deinit(gpa);
    try std.testing.expectEqualStrings("abc", result.group(1).?);
}

test "terminal window size is observable and resizable" {
    var buffer: [1024]u8 = undefined;
    var fixture: Fixture = undefined;
    try fixture.init(&buffer, "while :; do stty size; sleep 0.1; done");
    defer fixture.deinit();

    var size = try Regex.compile(gpa, "(\\d+) (\\d+)");
    defer size.deinit(gpa);
    var first = try fixture.session.expect(void, &.{.{ .tag = {}, .regex = &size }}, expect.within(.fromSeconds(5)));
    defer first.deinit(gpa);
    try std.testing.expectEqualStrings("24", first.group(1).?);
    try std.testing.expectEqualStrings("80", first.group(2).?);

    try fixture.session.setWindowSize(.{ .rows = 40, .cols = 100 });
    var second = try fixture.session.expect(void, &.{.{ .tag = {}, .regex = &size }}, expect.within(.fromSeconds(5)));
    defer second.deinit(gpa);
    try std.testing.expectEqualStrings("40", second.group(1).?);
    try std.testing.expectEqualStrings("100", second.group(2).?);
}
