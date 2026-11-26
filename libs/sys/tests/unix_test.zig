//! Unix-side decoding with a byte-exact utmp fixture.
const std = @import("std");
const sys = @import("sys");
const testing = std.testing;

fn padded(list: *std.ArrayList(u8), alloc: std.mem.Allocator, text: []const u8, width: usize) !void {
    try list.appendSlice(alloc, text);
    try list.appendNTimes(alloc, 0, width - text.len);
}

fn record(
    alloc: std.mem.Allocator,
    kind: i16,
    pid: i32,
    line: []const u8,
    id: []const u8,
    account: []const u8,
    host: []const u8,
    sec: i32,
    addr: [16]u8,
) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    var scratch: [4]u8 = undefined;
    std.mem.writeInt(u16, scratch[0..2], @bitCast(kind), .little);
    try out.appendSlice(alloc, scratch[0..2]);
    try out.appendNTimes(alloc, 0, 2);
    std.mem.writeInt(u32, scratch[0..4], @bitCast(pid), .little);
    try out.appendSlice(alloc, scratch[0..4]);
    try padded(&out, alloc, line, 32);
    try padded(&out, alloc, id, 4);
    try padded(&out, alloc, account, 32);
    try padded(&out, alloc, host, 256);
    std.mem.writeInt(u16, scratch[0..2], 3, .little);
    try out.appendSlice(alloc, scratch[0..2]);
    std.mem.writeInt(u16, scratch[0..2], 4, .little);
    try out.appendSlice(alloc, scratch[0..2]);
    std.mem.writeInt(u32, scratch[0..4], 77, .little);
    try out.appendSlice(alloc, scratch[0..4]);
    std.mem.writeInt(u32, scratch[0..4], @bitCast(sec), .little);
    try out.appendSlice(alloc, scratch[0..4]);
    std.mem.writeInt(u32, scratch[0..4], 250000, .little);
    try out.appendSlice(alloc, scratch[0..4]);
    try out.appendSlice(alloc, &addr);
    try out.appendNTimes(alloc, 0, 20);
    try testing.expectEqual(@as(usize, 384), out.items.len);
    return out.toOwnedSlice(alloc);
}

test "utmp records decode every field and both address families" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var v4: [16]u8 = @splat(0);
    v4[0] = 192;
    v4[1] = 0;
    v4[2] = 2;
    v4[3] = 7;
    var v6: [16]u8 = @splat(0);
    v6[0] = 32;
    v6[1] = 1;
    v6[2] = 13;
    v6[3] = 184;
    v6[15] = 1;
    var bytes: std.ArrayList(u8) = .empty;
    defer bytes.deinit(alloc);
    const boot = try record(alloc, 2, 0, "~", "~~", "reboot", "6.1.0", 1700000000, @as([16]u8, @splat(0)));
    defer alloc.free(boot);
    const user = try record(alloc, 7, 1234, "tty1", "1", "alice", "example.org", 1700000100, v4);
    defer alloc.free(user);
    const dead = try record(alloc, 8, 99, "pts/3", "ts/3", "", "", 1700000200, @as([16]u8, @splat(0)));
    defer alloc.free(dead);
    const login = try record(alloc, 6, 5, "pts/4", "ts/4", "LOGIN", "[::1]", 1700000300, v6);
    defer alloc.free(login);
    try bytes.appendSlice(alloc, boot);
    try bytes.appendSlice(alloc, user);
    try bytes.appendSlice(alloc, dead);
    try bytes.appendSlice(alloc, login);
    const records = try sys.unix.sessions.decode(alloc, bytes.items);
    try testing.expectEqual(@as(usize, 4), records.len);
    try testing.expectEqualStrings("boot_time", records[0].kind);
    try testing.expectEqualStrings("reboot", records[0].user);
    try testing.expectEqualStrings("", records[0].addr);
    try testing.expectEqualStrings("user_process", records[1].kind);
    try testing.expectEqual(@as(i32, 1234), records[1].pid);
    try testing.expectEqual(@as(i16, 3), records[1].termination);
    try testing.expectEqual(@as(i16, 4), records[1].exit_status);
    try testing.expectEqual(@as(i32, 77), records[1].session);
    try testing.expectEqual(@as(i32, 250000), records[1].time_usec);
    try testing.expectEqualStrings("192.0.2.7", records[1].addr);
    try testing.expectEqualStrings("dead_process", records[2].kind);
    try testing.expectEqualStrings("login_process", records[3].kind);
    try testing.expectEqualStrings("2001:db8::1", records[3].addr);
}

test "a partial trailing utmp record is ignored" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const full = try record(alloc, 7, 1, "tty1", "1", "a", "h", 1, @as([16]u8, @splat(0)));
    defer alloc.free(full);
    var bytes: std.ArrayList(u8) = .empty;
    defer bytes.deinit(alloc);
    try bytes.appendSlice(alloc, full);
    try bytes.appendNTimes(alloc, 0, 17);
    const records = try sys.unix.sessions.decode(alloc, bytes.items);
    try testing.expectEqual(@as(usize, 1), records.len);
}
