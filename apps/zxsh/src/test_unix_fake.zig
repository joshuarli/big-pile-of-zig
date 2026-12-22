const std = @import("std");
const linux_fake = @import("test_linux_fake.zig");

pub const keys = [_][]const u8{ "log", "replay", "tty", "event_kind", "signal", "pid", "child_pid", "status_kind", "status_code", "ready" };

fn keyIndex(key: []const u8) ?usize {
    for (keys, 0..) |known, index| {
        if (std.mem.eql(u8, key, known)) return index;
    }
    return null;
}

pub const Fake = struct {
    values: [keys.len]?[]const u8 = @splat(null),
    replay: ?*Replay = null,

    pub fn get(self: *const Fake, comptime key: []const u8) ?[]const u8 {
        if (self.replay) |replay| {
            if (comptime !std.mem.eql(u8, key, "log") and !std.mem.eql(u8, key, "replay"))
                return if (replay.current()) |entry| entry.results[comptime keyIndex(key).?] else null;
        }
        return self.values[comptime keyIndex(key).?];
    }

    pub fn set(self: *Fake, arena: std.mem.Allocator, io: std.Io, key: []const u8, text: []const u8) error{ OutOfMemory, Canceled }!?[]const u8 {
        const index = keyIndex(key) orelse return rejection(arena, "unknown unix fake setting `{s}`; expected one of log, replay, tty, event_kind, signal, pid, child_pid, status_kind, status_code, ready", .{key});
        if (index == 1) {
            for (self.values[1..]) |value| {
                if (value != null) return "unix fake replay cannot be combined with fixed result settings";
            }
            const source = std.Io.Dir.cwd().readFileAlloc(io, text, arena, .limited(64 * 1024 * 1024)) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Canceled => return error.Canceled,
                else => return rejection(arena, "unix fake replay `{s}` is unreadable: {s}", .{ text, switch (err) {
                    error.FileNotFound => "No such file or directory (os error 2)",
                    else => @errorName(err),
                } }),
            };
            if (!std.unicode.utf8ValidateSlice(source)) return rejection(arena, "unix fake replay `{s}` is unreadable: stream did not contain valid UTF-8", .{text});
            switch (try parseReplay(arena, source)) {
                .entries => |entries| {
                    const replay = try arena.create(Replay);
                    replay.* = .{ .entries = entries };
                    self.replay = replay;
                },
                .invalid => |message| return message,
            }
        } else if (self.replay != null and index != 0) {
            return rejection(arena, "unix fake setting `{s}` cannot be combined with a replay", .{key});
        }
        self.values[index] = try arena.dupe(u8, text);
        return null;
    }
};

const Check = struct { key: []const u8, value: []const u8 };
const Entry = struct { line: usize, op: []const u8, results: [keys.len]?[]const u8, checks: []const Check };

pub const Replay = struct {
    entries: []const Entry,
    next: std.atomic.Value(usize) = .init(0),

    fn current(self: *const Replay) ?Entry {
        const index = self.next.load(.seq_cst);
        return if (index < self.entries.len) self.entries[index] else null;
    }

    pub fn step(self: *Replay, scratch: std.mem.Allocator, op: []const u8, fields: []const linux_fake.Field) error{OutOfMemory}!?[]const u8 {
        const entry = self.current() orelse return rejection(scratch, "unexpected `{s}` after all {d} replayed observations were consumed", .{ op, self.entries.len });
        if (!std.mem.eql(u8, entry.op, op))
            return rejection(scratch, "replay line {d}: expected `{s}`, observed `{s}`", .{ entry.line, entry.op, op });
        for (requiredResults(op, entry)) |key| {
            if (entry.results[keyIndex(key).?] == null)
                return rejection(scratch, "replay line {d}: `{s}` needs result `{s}`", .{ entry.line, op, key });
        }
        for (entry.checks) |check| {
            for (fields) |field| {
                if (!std.mem.eql(u8, field.name, check.key)) continue;
                const actual = field.value.text;
                if (!std.mem.eql(u8, actual, check.value))
                    return rejection(scratch, "replay line {d}: `{s}` field `{s}` expected `{s}`, observed `{s}`", .{ entry.line, op, check.key, check.value, actual });
                break;
            } else return rejection(scratch, "replay line {d}: `{s}` has no field `{s}`", .{ entry.line, op, check.key });
        }
        _ = self.next.fetchAdd(1, .seq_cst);
        return null;
    }

    pub fn finish(self: *const Replay, scratch: std.mem.Allocator) error{OutOfMemory}!?[]const u8 {
        const entry = self.current() orelse return null;
        return rejection(scratch, "replay incomplete: line {d} `{s}` and {d} later observations were never consumed", .{ entry.line, entry.op, self.entries.len - self.next.load(.seq_cst) - 1 });
    }
};

fn requiredResults(op: []const u8, entry: Entry) []const []const u8 {
    const eql = std.mem.eql;
    if (eql(u8, op, "tty")) return &.{"tty"};
    if (eql(u8, op, "notify_ready")) return &.{"ready"};
    if (eql(u8, op, "reap_child_events")) {
        const child = entry.results[comptime keyIndex("child_pid").?] orelse "0";
        return if (eql(u8, child, "0")) &.{"child_pid"} else &.{ "child_pid", "status_kind", "status_code" };
    }
    if (eql(u8, op, "wait_pid1_event")) {
        const kind = entry.results[comptime keyIndex("event_kind").?] orelse "";
        if (eql(u8, kind, "child") or eql(u8, kind, "children")) return &.{ "event_kind", "pid", "status_kind", "status_code" };
        return if (eql(u8, kind, "signal")) &.{ "event_kind", "signal" } else &.{"event_kind"};
    }
    return &.{};
}

fn rejection(allocator: std.mem.Allocator, comptime message: []const u8, args: anytype) error{OutOfMemory}!?[]const u8 {
    const text = try std.fmt.allocPrint(allocator, message, args);
    return text;
}

fn redacted(text: []const u8) bool {
    if (text.len == 0 or text.len > 32) return false;
    for (text) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and std.mem.indexOfScalar(u8, "_.,-", byte) == null) return false;
    }
    return true;
}

fn parseReplay(arena: std.mem.Allocator, source: []const u8) error{OutOfMemory}!union(enum) { entries: []const Entry, invalid: []const u8 } {
    var entries: std.ArrayList(Entry) = .empty;
    var lines = std.mem.splitScalar(u8, source, '\n');
    var line: usize = 0;
    while (lines.next()) |raw| {
        line += 1;
        var tokens = std.mem.tokenizeAny(u8, raw, " \t\r\x0b\x0c");
        const op = tokens.next() orelse continue;
        if (op[0] == '#') continue;
        if (!redacted(op)) return .{ .invalid = try std.fmt.allocPrint(arena, "replay line {d}: `{s}` is not a redacted operation name", .{ line, op }) };
        var results: [keys.len]?[]const u8 = @splat(null);
        var checks: std.ArrayList(Check) = .empty;
        while (tokens.next()) |token| {
            const check = token[0] == '?';
            const pair = if (check) token[1..] else token;
            const equal = std.mem.indexOfScalar(u8, pair, '=') orelse
                return .{ .invalid = try std.fmt.allocPrint(arena, "replay line {d}: `{s}` is not KEY=VALUE", .{ line, token }) };
            const key = pair[0..equal];
            const value = pair[equal + 1 ..];
            if (!redacted(key) or !redacted(value))
                return .{ .invalid = try std.fmt.allocPrint(arena, "replay line {d}: `{s}` is not a redacted key and value; keys and values use [A-Za-z0-9_.,-] and at most 32 bytes", .{ line, key }) };
            if (check) {
                for (checks.items) |known| {
                    if (std.mem.eql(u8, known.key, key))
                        return .{ .invalid = try std.fmt.allocPrint(arena, "replay line {d}: duplicate check `{s}`", .{ line, key }) };
                }
                try checks.append(arena, .{ .key = key, .value = value });
            } else {
                const index = keyIndex(key) orelse 0;
                if (index < 2) return .{ .invalid = try std.fmt.allocPrint(arena, "replay line {d}: `{s}` is not a replayable result", .{ line, key }) };
                if (results[index] != null) return .{ .invalid = try std.fmt.allocPrint(arena, "replay line {d}: duplicate result `{s}`", .{ line, key }) };
                results[index] = value;
            }
        }
        try entries.append(arena, .{ .line = line, .op = op, .results = results, .checks = checks.items });
    }
    if (entries.items.len == 0) return .{ .invalid = "replay has no observations" };
    return .{ .entries = entries.items };
}
