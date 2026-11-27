//! An external consumer of the exported `sqlite` package: it opens a real
//! database file, inserts bound values, iterates rows, rolls back a failed
//! transaction, closes, reopens and reads the committed rows back.
const std = @import("std");
const sqlite = @import("sqlite");

fn total(db: *sqlite.Connection) !i64 {
    var statement = try db.prepare("SELECT count(*), sum(length(payload)) FROM item");
    defer statement.finalize();
    const row = (try statement.step()) orelse return error.NoRow;
    return (try row.column(0)).integer;
}

pub fn main(init: std.process.Init) !void {
    const path = "consumer.db";
    std.Io.Dir.cwd().deleteFile(init.io, path) catch |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    };

    {
        var db = try sqlite.Connection.open(path, .{});
        try db.exec("CREATE TABLE item (id INTEGER PRIMARY KEY, name TEXT NOT NULL, payload BLOB)");
        var insert = try db.prepare("INSERT INTO item (id, name, payload) VALUES (?1, ?2, ?3)");
        for ([_][3]sqlite.Value{
            .{ .{ .integer = std.math.maxInt(i64) }, .{ .text = "max" }, .{ .blob = "\x00\x01" } },
            .{ .{ .integer = -1 }, .{ .text = "" }, .{ .blob = "" } },
        }) |values| {
            try insert.bindAll(&values);
            if (try insert.step() != null) return error.UnexpectedRow;
            insert.reset();
        }

        try db.begin(.immediate);
        const failed = blk: {
            try insert.bindAll(&.{ .{ .integer = 7 }, .{ .text = "rolled back" }, .null });
            _ = insert.step() catch |err| break :blk db.abandon(err);
            insert.reset();
            try insert.bindAll(&.{ .{ .integer = 7 }, .{ .text = "duplicate" }, .null });
            _ = insert.step() catch |err| break :blk db.abandon(err);
            break :blk error.DuplicateAccepted;
        };
        insert.finalize();
        if (failed != error.Constraint) return failed;
        if (db.inTransaction() or db.cleanup != null) return error.RollbackIncomplete;
        if (try total(&db) != 2) return error.RollbackLeftRows;
        try db.close();
    }

    var db = try sqlite.Connection.open(path, .{ .mode = .read_only });
    var rows = try db.prepare("SELECT id, name, payload FROM item ORDER BY id");
    var seen: usize = 0;
    while (try rows.step()) |row| : (seen += 1) {
        const id = (try row.column(0)).integer;
        const name = (try row.column(1)).text;
        const payload = (try row.column(2)).blob;
        switch (seen) {
            0 => if (id != -1 or name.len != 0 or payload.len != 0) return error.RowMismatch,
            1 => if (id != std.math.maxInt(i64) or !std.mem.eql(u8, name, "max") or !std.mem.eql(u8, payload, "\x00\x01")) return error.RowMismatch,
            else => return error.ExtraRow,
        }
    }
    if (seen != 2) return error.MissingRows;
    rows.finalize();
    try db.close();
    std.debug.print("sqlite consumer: {s} persisted, iterated, rolled back and reopened\n", .{sqlite.version()});
}
