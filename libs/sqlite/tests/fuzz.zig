//! Values bound and read back, and the check for one statement, on Zig's
//! coverage-guided fuzzer. `zig build fuzz` runs each target once over its
//! seeds. The SQL engine itself has SQLite's own fuzzers.

const std = @import("std");
const sqlite = @import("sqlite");
const Smith = std.testing.Smith;
const gpa = std.testing.allocator;

const Values = struct {
    bytes: [4][12]u8 = undefined,
    list: [4]sqlite.Value = undefined,

    fn fill(self: *Values, smith: *Smith) []const sqlite.Value {
        const count = smith.valueRangeAtMost(u8, 1, 4);
        for (self.list[0..count], self.bytes[0..count]) |*value, *buffer| {
            value.* = switch (smith.value(std.meta.Tag(sqlite.Value))) {
                .null => .null,
                .integer => .{ .integer = smith.value(i64) },
                .real => .{ .real = smith.value(f64) },
                .text => .{ .text = buffer[0..smith.slice(buffer)] },
                .blob => .{ .blob = buffer[0..smith.slice(buffer)] },
            };
        }
        return self.list[0..count];
    }
};

fn expectValue(wanted: sqlite.Value, got: sqlite.Value) !void {
    // SQLite has no NaN: it stores one as NULL.
    if (wanted == .real and std.math.isNan(wanted.real)) return std.testing.expectEqual(.null, got);
    try std.testing.expectEqual(std.meta.activeTag(wanted), std.meta.activeTag(got));
    switch (wanted) {
        .null => {},
        .integer => |integer| try std.testing.expectEqual(integer, got.integer),
        .real => |real| try std.testing.expectEqual(real, got.real),
        .text => |text| try std.testing.expectEqualStrings(text, got.text),
        .blob => |blob| try std.testing.expectEqualStrings(blob, got.blob),
    }
}

fn storedValues(_: void, smith: *Smith) !void {
    var connection: sqlite.Connection = try .openMemory(.{});
    defer connection.close() catch unreachable;
    try connection.exec("CREATE TABLE t(a, b, c, d)");
    var insert = try connection.prepare("INSERT INTO t VALUES(?1, ?2, ?3, ?4)");
    defer insert.finalize();
    var rows: [3]Values = @splat(.{});
    var written: [3][]const sqlite.Value = undefined;
    const count = smith.valueRangeAtMost(u8, 1, rows.len);
    for (rows[0..count], written[0..count]) |*row, *values| {
        values.* = row.fill(smith);
        insert.reset();
        try std.testing.expectEqual(
            if (values.len == 4) {} else error.BindingCountMismatch,
            insert.bindAll(values.*),
        );
        // What a row leaves out is null, and not what the last row held.
        insert.clearBindings();
        for (values.*, 1..) |value, index| try insert.bind(index, value);
        try std.testing.expectEqual(null, try insert.step());
    }
    var select = try connection.prepare("SELECT a, b, c, d FROM t ORDER BY rowid");
    defer select.finalize();
    for (written[0..count]) |values| {
        const row = (try select.step()) orelse return error.RowMissing;
        for (0..row.len()) |index| {
            const wanted: sqlite.Value = if (index < values.len) values[index] else .null;
            try expectValue(wanted, try row.column(index));
            var owned = try row.dupe(gpa, index);
            defer owned.deinit(gpa);
            try expectValue(wanted, owned.value);
        }
    }
    try std.testing.expectEqual(null, try select.step());
}

fn oneStatement(_: void, smith: *Smith) !void {
    var connection: sqlite.Connection = try .openMemory(.{});
    defer connection.close() catch unreachable;
    var sql: std.ArrayList(u8) = .empty;
    defer sql.deinit(gpa);
    var statements: usize = 0;
    var ended = true;
    for (0..smith.valueRangeAtMost(u8, 0, 6)) |_| switch (smith.valueRangeAtMost(u8, 0, 6)) {
        0 => if (ended) {
            try sql.appendSlice(gpa, "SELECT 1");
            statements += 1;
            ended = false;
        },
        1 => {
            try sql.append(gpa, ';');
            ended = true;
        },
        2 => try sql.appendSlice(gpa, " \t\r\n\x0c"),
        3 => try sql.appendSlice(gpa, "-- a; SELECT 2\n"),
        4 => try sql.appendSlice(gpa, "/* a; ' \" -- */"),
        5 => try sql.appendSlice(gpa, "/**/"),
        else => {
            // A comment that nothing ends reaches the end of the text.
            try sql.appendSlice(gpa, if (smith.value(bool)) "-- ; SELECT 3" else "/* ; SELECT 3");
            break;
        },
    };
    var statement = connection.prepare(sql.items) catch |err| {
        const wanted: anyerror = if (statements == 0) error.EmptyStatement else error.MultipleStatements;
        if (statements == 1) return error.StatementRefused;
        return std.testing.expectEqual(wanted, err);
    };
    defer statement.finalize();
    try std.testing.expectEqual(1, statements);
    const row = (try statement.step()) orelse return error.RowMissing;
    try expectValue(.{ .integer = 1 }, try row.column(0));
}

test "a stored value reads back" {
    try std.testing.fuzz({}, storedValues, .{});
}

test "a text holds one statement or is refused" {
    try std.testing.fuzz({}, oneStatement, .{});
}
