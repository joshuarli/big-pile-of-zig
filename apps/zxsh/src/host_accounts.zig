const std = @import("std");

pub const Database = enum {
    passwd,
    group,

    fn columns(self: Database) usize {
        return switch (self) { .passwd => 7, .group => 4 };
    }

    fn recordError(self: Database) []const u8 {
        return switch (self) { .passwd => "invalid passwd record", .group => "invalid group record" };
    }

    fn idError(self: Database) []const u8 {
        return switch (self) { .passwd => "invalid passwd uid", .group => "invalid group gid" };
    }
};

pub fn validField(value: []const u8) bool {
    return std.mem.indexOfAny(u8, value, ":\n\r\x00") == null;
}

pub fn validName(name: []const u8) bool {
    return name.len != 0 and name[0] != '-' and validField(name);
}

pub fn validId(id: i64) bool {
    return id >= 0 and id < std.math.maxInt(u32);
}

fn parseId(field: []const u8) ?u32 {
    const digits = if (field.len != 0 and field[0] == '+') field[1..] else field;
    if (digits.len == 0) return null;
    for (digits) |ch| if (!std.ascii.isDigit(ch)) return null;
    return std.fmt.parseInt(u32, digits, 10) catch null;
}

pub const Scan = union(enum) {
    entries: struct { exists: bool = false, maximum_id: i64 = 999 },
    invalid: []const u8,
};

pub fn scan(database: Database, text: []const u8, name: []const u8) Scan {
    var found: Scan = .{ .entries = .{} };
    if (text.len == 0) return found;
    var lines = std.mem.splitScalar(u8, text[0 .. text.len - @intFromBool(std.mem.endsWith(u8, text, "\n"))], '\n');
    while (lines.next()) |line| {
        var fields: [7][]const u8 = undefined;
        var words = std.mem.splitScalar(u8, line, ':');
        for (fields[0..database.columns()]) |*field| {
            field.* = words.next() orelse return .{ .invalid = database.recordError() };
            if (!validField(field.*)) return .{ .invalid = database.recordError() };
        }
        if (words.next() != null) return .{ .invalid = database.recordError() };
        const id = parseId(fields[2]) orelse return .{ .invalid = database.idError() };
        if (database == .passwd) {
            const gid = parseId(fields[3]) orelse return .{ .invalid = "invalid passwd gid" };
            if (!validId(gid)) return .{ .invalid = "account id is out of range" };
        }
        if (!validId(id)) return .{ .invalid = "account id is out of range" };
        found.entries.maximum_id = @max(found.entries.maximum_id, id);
        found.entries.exists = found.entries.exists or std.mem.eql(u8, fields[0], name);
    }
    return found;
}

pub fn hasShadowEntry(text: []const u8, name: []const u8) bool {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const field = line[0 .. std.mem.indexOfScalar(u8, line, ':') orelse line.len];
        if (std.mem.eql(u8, field, name)) return true;
    }
    return false;
}

pub fn appendLine(allocator: std.mem.Allocator, text: []const u8, line: []const u8) error{OutOfMemory}![]u8 {
    const separator = if (text.len == 0 or std.mem.endsWith(u8, text, "\n")) "" else "\n";
    return std.mem.concat(allocator, u8, &.{ text, separator, line, "\n" });
}
