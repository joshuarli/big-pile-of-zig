//! Wrapper behavior against the vendored engine. Scenarios marked "Bun" are
//! adapted from `test/js/bun/sqlite/sqlite.test.js` at Bun `cf13671`; the
//! assertions follow this package's contract, not Bun's JavaScript API.
const std = @import("std");
const sqlite = @import("sqlite");
const testing = std.testing;
const Io = std.Io;
const Connection = sqlite.Connection;

const Scratch = struct {
    tmp: std.testing.TmpDir,
    path: [:0]u8,

    fn init() !Scratch {
        var tmp = std.testing.tmpDir(.{});
        errdefer tmp.cleanup();
        const relative = try std.fs.path.join(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
        defer testing.allocator.free(relative);
        const path = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, relative, testing.allocator);
        return .{ .tmp = tmp, .path = path };
    }

    fn file(self: *const Scratch, buffer: []u8, name: []const u8) ![]const u8 {
        return std.fmt.bufPrint(buffer, "{s}/{s}", .{ self.path, name });
    }

    fn exists(self: *const Scratch, name: []const u8) bool {
        self.tmp.dir.access(testing.io, name, .{}) catch return false;
        return true;
    }

    fn deinit(self: *Scratch) void {
        testing.allocator.free(self.path);
        self.tmp.cleanup();
    }
};

fn count(connection: *Connection, sql: []const u8) !i64 {
    var statement = try connection.prepare(sql);
    defer statement.finalize();
    const row = (try statement.step()).?;
    return (try row.column(0)).integer;
}

test "the linked engine is the vendored 3.54.1 amalgamation" {
    try testing.expectEqualStrings("3.54.1", sqlite.version());
    try testing.expect(std.mem.startsWith(u8, sqlite.sourceId(), "2026-10-16 14:45:20 555e07ef"));
}

test "the engine's SQL surface matches XSH's bundled build" {
    var db = try Connection.openMemory(.{ .double_quoted_strings = true });
    defer db.close() catch unreachable;
    try db.exec("CREATE TABLE quoted (v TEXT DEFAULT \"none\")");
    {
        var statement = try db.prepare("SELECT \"text\", x'616263' LIKE 'abc', soundex('Robert')");
        defer statement.finalize();
        const row = (try statement.step()).?;
        try testing.expectEqualStrings("text", (try row.column(0)).text);
        try testing.expectEqual(@as(i64, 1), (try row.column(1)).integer);
        try testing.expectEqualStrings("R163", (try row.column(2)).text);
    }
    for ([_][]const u8{
        "CREATE VIRTUAL TABLE r USING rtree(id, a, b)",
        "CREATE VIRTUAL TABLE f3 USING fts3(body)",
        "CREATE VIRTUAL TABLE f5 USING fts5(body)",
        "INSERT INTO f3 VALUES ('rain and snow')",
        "INSERT INTO f5 VALUES ('snow on the ground')",
        "CREATE TABLE plain (v INTEGER)",
        "CREATE INDEX plain_v ON plain (v)",
        "INSERT INTO plain VALUES (1), (2), (2)",
        "ANALYZE",
    }) |sql| try db.exec(sql);
    for ([_][]const u8{
        "SELECT count(*) FROM f3 WHERE f3 MATCH '(rain OR hail) AND snow'",
        "SELECT count(*) FROM f5 WHERE f5 MATCH 'snow'",
        "SELECT count(*) > 0 FROM sqlite_stat4",
        "SELECT count(*) > 0 FROM dbstat",
    }) |sql| {
        var statement = try db.prepare(sql);
        defer statement.finalize();
        try testing.expectEqual(@as(i64, 1), (try (try statement.step()).?.column(0)).integer);
    }
    try testing.expectError(error.Sql, db.exec("SELECT load_extension('absent')"));
    try testing.expectEqualStrings("no such function: load_extension", db.diagnostic.message());
}

test "the XSH policy denies both extension arities at execution" {
    var db = try sqlite.Connection.openMemory(.{ .load_extension_error = .not_authorized });
    defer db.close() catch unreachable;
    for ([_][]const u8{ "SELECT load_extension('absent')", "SELECT LOAD_EXTENSION('absent', 'entry')" }) |sql| {
        var statement = try db.prepare(sql);
        defer statement.finalize();
        try testing.expectError(error.Sql, statement.step());
        try testing.expectEqualStrings("not authorized", db.diagnostic.message());
    }
}

test "a database persists across close and reopen, and read-only opens refuse writes" {
    var scratch = try Scratch.init();
    defer scratch.deinit();
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path = try scratch.file(&buffer, "kept.db");

    var writer = try Connection.open(path, .{});
    try writer.exec("CREATE TABLE kv (k TEXT PRIMARY KEY, v BLOB)");
    var insert = try writer.prepare("INSERT INTO kv VALUES (?, ?)");
    try insert.bindAll(&.{ .{ .text = "a" }, .{ .blob = "\x00\x01" } });
    try testing.expectEqual(@as(?sqlite.Row, null), try insert.step());
    insert.finalize();
    try testing.expectEqual(@as(i64, 1), writer.changes());
    try writer.close();

    var reader = try Connection.open(path, .{ .mode = .read_only });
    try testing.expectEqual(@as(i64, 1), try count(&reader, "SELECT count(*) FROM kv"));
    try testing.expectError(error.ReadOnly, reader.exec("INSERT INTO kv VALUES ('b', NULL)"));
    try testing.expectEqual(sqlite.c.READONLY, reader.diagnostic.code & 0xff);
    try reader.close();
}

test "Bun: opening a missing database read-only fails with CantOpen and a diagnostic" {
    var scratch = try Scratch.init();
    defer scratch.deinit();
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path = try scratch.file(&buffer, "absent.db");
    var diagnostic: sqlite.Diagnostic = .{};
    try testing.expectError(error.CantOpen, Connection.open(path, .{ .mode = .read_only, .diagnostic = &diagnostic }));
    try testing.expectEqual(sqlite.c.CANTOPEN, diagnostic.code & 0xff);
    try testing.expect(diagnostic.message().len != 0);
    try testing.expect(!scratch.exists("absent.db"));
    try testing.expectError(error.CantOpen, Connection.open(path, .{ .mode = .read_write }));
    try testing.expectError(error.InvalidPath, Connection.open(":memory:", .{}));
    try testing.expectError(error.InvalidPath, Connection.open("", .{}));
    try testing.expectError(error.InvalidPath, Connection.open("a\x00b", .{}));
}

test "integer extrema, reals, NULL, empty and binary values keep their types" {
    var db = try Connection.openMemory(.{});
    defer db.close() catch unreachable;
    try db.exec("CREATE TABLE t (i INTEGER, r REAL, s TEXT, b BLOB)");
    var insert = try db.prepare("INSERT INTO t VALUES (?1, ?2, ?3, ?4)");
    defer insert.finalize();
    const rows = [_][4]sqlite.Value{
        .{ .{ .integer = std.math.maxInt(i64) }, .{ .real = 1.5 }, .{ .text = "" }, .{ .blob = "" } },
        .{ .{ .integer = std.math.minInt(i64) }, .{ .real = -0.0 }, .{ .text = "nul\x00inside" }, .{ .blob = "\x00\xff\x00" } },
        .{ .null, .null, .null, .null },
    };
    for (rows) |values| {
        try insert.bindAll(&values);
        try testing.expectEqual(@as(?sqlite.Row, null), try insert.step());
        insert.reset();
    }

    var select = try db.prepare("SELECT i, r, s, b, typeof(s), typeof(b) FROM t ORDER BY rowid");
    defer select.finalize();
    for (rows) |values| {
        const row = (try select.step()).?;
        for (values, 0..) |want, index| {
            const got = try row.column(index);
            try testing.expectEqual(std.meta.activeTag(want), std.meta.activeTag(got));
            switch (want) {
                .null => {},
                .integer => |integer| try testing.expectEqual(integer, got.integer),
                .real => |real| try testing.expectEqual(real, got.real),
                .text => |text| try testing.expectEqualSlices(u8, text, got.text),
                .blob => |blob| try testing.expectEqualSlices(u8, blob, got.blob),
            }
        }
        if (values[2] == .text) try testing.expectEqualStrings("text", (try row.column(4)).text);
        if (values[3] == .blob) try testing.expectEqualStrings("blob", (try row.column(5)).text);
    }
    try testing.expectEqual(@as(?sqlite.Row, null), try select.step());
}

test "borrowed row bytes are invalidated by the next step while owned copies survive" {
    var db = try Connection.openMemory(.{});
    defer db.close() catch unreachable;
    var select = try db.prepare("SELECT 'first' || x FROM (SELECT 1 AS x UNION ALL SELECT 2)");
    defer select.finalize();
    const first = (try select.step()).?;
    var owned = try first.dupe(testing.allocator, 0);
    defer owned.deinit(testing.allocator);
    try testing.expectEqualStrings("first1", (try first.column(0)).text);
    const second = (try select.step()).?;
    try testing.expectEqualStrings("first2", (try second.column(0)).text);
    try testing.expectEqualStrings("first1", owned.value.text);

    var null_copy = try second.dupe(testing.allocator, 0);
    defer null_copy.deinit(testing.allocator);
    try testing.expect(null_copy.value == .text);
}

/// The wrapper's supplied allocator is only used by Row.dupe. SQLite's own
/// allocator is independent and is not part of this failure sweep.
fn copyEveryColumn(gpa: std.mem.Allocator) !void {
    var db = try Connection.openMemory(.{});
    defer db.close() catch unreachable;
    var select = try db.prepare("SELECT CAST(X'610062' AS TEXT), X'00FF80', '', X'', 42, 1.5, NULL");
    defer select.finalize();
    const row = (try select.step()).?;
    var text = try row.dupe(gpa, 0);
    defer text.deinit(gpa);
    var blob = try row.dupe(gpa, 1);
    defer blob.deinit(gpa);
    var empty_text = try row.dupe(gpa, 2);
    defer empty_text.deinit(gpa);
    var empty_blob = try row.dupe(gpa, 3);
    defer empty_blob.deinit(gpa);
    var integer = try row.dupe(gpa, 4);
    defer integer.deinit(gpa);
    var real = try row.dupe(gpa, 5);
    defer real.deinit(gpa);
    var nothing = try row.dupe(gpa, 6);
    defer nothing.deinit(gpa);

    try testing.expectEqual(@as(?sqlite.Row, null), try select.step());
    try testing.expectEqualSlices(u8, "a\x00b", text.value.text);
    try testing.expectEqualSlices(u8, "\x00\xff\x80", blob.value.blob);
    try testing.expectEqualSlices(u8, "", empty_text.value.text);
    try testing.expectEqualSlices(u8, "", empty_blob.value.blob);
    try testing.expectEqual(@as(i64, 42), integer.value.integer);
    try testing.expectEqual(@as(f64, 1.5), real.value.real);
    try testing.expect(nothing.value == .null);
}

test "owned row values release every successful copy after an allocation failure" {
    try testing.checkAllAllocationFailures(testing.allocator, copyEveryColumn, .{});
}

test "reset keeps bindings, clearBindings makes them NULL, and bindAll checks the count" {
    var db = try Connection.openMemory(.{});
    defer db.close() catch unreachable;
    var echo = try db.prepare("SELECT ?1, ?2");
    defer echo.finalize();
    try testing.expectEqual(@as(usize, 2), echo.parameterCount());
    try testing.expectError(error.BindingCountMismatch, echo.bindAll(&.{.{ .integer = 1 }}));
    try testing.expectError(error.ParameterIndex, echo.bind(3, .null));
    try testing.expectError(error.ParameterIndex, echo.bind(0, .null));

    try echo.bindAll(&.{ .{ .integer = 7 }, .{ .text = "seven" } });
    var row = (try echo.step()).?;
    try testing.expectEqual(@as(i64, 7), (try row.column(0)).integer);
    echo.reset();
    row = (try echo.step()).?;
    try testing.expectEqualStrings("seven", (try row.column(1)).text);

    echo.reset();
    echo.clearBindings();
    row = (try echo.step()).?;
    try testing.expect((try row.column(0)) == .null);
    try testing.expect((try row.column(1)) == .null);

    echo.reset();
    try echo.bind(1, .{ .integer = 1 });
    row = (try echo.step()).?;
    try testing.expect((try row.column(1)) == .null);
}

test "Bun: whitespace-only, multiple and malformed statements fail with diagnostics" {
    var db = try Connection.openMemory(.{});
    defer db.close() catch unreachable;
    try testing.expectError(error.EmptyStatement, db.prepare("   \n"));
    try testing.expectError(error.MultipleStatements, db.prepare("SELECT 1; SELECT 2"));
    var trailing = try db.prepare("SELECT 1;  \n");
    trailing.finalize();
    var comments = try db.prepare("SELECT 1; -- comment\n /* comment */ \n");
    comments.finalize();
    try testing.expectError(error.MultipleStatements, db.prepare("SELECT 1; /* comment */ SELECT 2"));
    try testing.expectError(error.Sql, db.prepare("SELEC 1"));
    try testing.expect(std.mem.indexOf(u8, db.diagnostic.message(), "syntax error") != null);
    try testing.expectError(error.Sql, db.prepare("SELECT \"no such column\""));
}

test "Bun: a failed transaction rolls back and the primary error is kept" {
    var db = try Connection.openMemory(.{});
    defer db.close() catch unreachable;
    try db.exec("CREATE TABLE t (id INTEGER PRIMARY KEY)");
    try db.exec("INSERT INTO t VALUES (1)");

    const result = blk: {
        try db.begin(.immediate);
        db.exec("INSERT INTO t VALUES (2)") catch |err| break :blk db.abandon(err);
        db.exec("INSERT INTO t VALUES (1)") catch |err| break :blk db.abandon(err);
        break :blk db.commit();
    };
    try testing.expectError(error.Constraint, result);
    try testing.expectEqual(sqlite.c.CONSTRAINT, db.diagnostic.code & 0xff);
    try testing.expectEqual(@as(?sqlite.Diagnostic, null), db.cleanup);
    try testing.expect(!db.inTransaction());
    try testing.expectEqual(@as(i64, 1), try count(&db, "SELECT count(*) FROM t"));

    try db.begin(.deferred);
    try db.exec("INSERT INTO t VALUES (3)");
    try db.commit();
    try testing.expectEqual(@as(i64, 2), try count(&db, "SELECT count(*) FROM t"));
}

test "Bun: close refuses while a statement is live and succeeds once it is finalized" {
    var db = try Connection.openMemory(.{});
    var live = try db.prepare("SELECT 1");
    try testing.expectError(error.StatementsOutstanding, db.close());
    try testing.expectEqual(@as(i64, 1), (try (try live.step()).?.column(0)).integer);
    live.finalize();
    try db.close();
}

test "a second connection fails with Busy within its bounded lock wait" {
    var scratch = try Scratch.init();
    defer scratch.deinit();
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path = try scratch.file(&buffer, "shared.db");
    var first = try Connection.open(path, .{});
    defer first.close() catch unreachable;
    try first.exec("CREATE TABLE t (x)");
    var second = try Connection.open(path, .{ .busy_timeout_ms = 150 });
    defer second.close() catch unreachable;

    try first.begin(.immediate);
    const started = Io.Clock.awake.now(testing.io).nanoseconds;
    try testing.expectError(error.Busy, second.begin(.immediate));
    const waited = Io.Clock.awake.now(testing.io).nanoseconds - started;
    try testing.expect(waited >= 100 * std.time.ns_per_ms);
    try testing.expect(waited < 5 * std.time.ns_per_s);
    try testing.expect(!second.inTransaction());

    try first.commit();
    try second.begin(.immediate);
    try second.exec("INSERT INTO t VALUES (1)");
    try second.commit();
    try testing.expectEqual(@as(i64, 1), try count(&first, "SELECT count(*) FROM t"));
}

const endless = "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n) SELECT count(*) FROM n";

test "a deadline interrupts a long query and the connection is reused afterwards" {
    var db = try Connection.openMemory(.{});
    defer db.close() catch unreachable;
    var watch = sqlite.Watch.after(testing.io, .fromMilliseconds(100));
    db.setWatch(&watch);
    const started = Io.Clock.awake.now(testing.io).nanoseconds;
    try testing.expectError(error.DeadlineExceeded, count(&db, endless));
    const elapsed = Io.Clock.awake.now(testing.io).nanoseconds - started;
    db.unwatch();
    try testing.expectEqual(sqlite.Watch.Reason.deadline, watch.fired.?);
    try testing.expect(elapsed >= 100 * std.time.ns_per_ms);
    try testing.expect(elapsed < 2 * std.time.ns_per_s);
    try testing.expectEqual(@as(i64, 3), try count(&db, "SELECT 1 + 2"));
}

const Canceller = struct {
    flag: *std.atomic.Value(bool),
    started: *std.atomic.Value(bool),

    fn run(self: Canceller) void {
        while (!self.started.load(.acquire)) std.atomic.spinLoopHint();
        self.flag.store(true, .release);
    }
};

test "a cancellation flag raised by another thread ends a write and the rollback still runs" {
    var db = try Connection.openMemory(.{});
    defer db.close() catch unreachable;
    try db.exec("CREATE TABLE t (x)");
    try db.exec("INSERT INTO t VALUES (0)");

    var flag: std.atomic.Value(bool) = .init(false);
    var started: std.atomic.Value(bool) = .init(false);
    var watch: sqlite.Watch = .{ .io = testing.io, .cancel = &flag };
    db.setWatch(&watch);
    try db.begin(.immediate);
    try db.exec("INSERT INTO t VALUES (1)");
    const thread = try std.Thread.spawn(.{}, Canceller.run, .{Canceller{ .flag = &flag, .started = &started }});
    started.store(true, .release);
    const result = db.exec("INSERT INTO t " ++ endless[0 .. endless.len - "SELECT count(*) FROM n".len] ++ "SELECT i FROM n");
    thread.join();
    const failure = if (result) |_| return error.TestUnexpectedResult else |err| err;
    try testing.expectEqual(error.Canceled, failure);
    try testing.expectEqual(error.Canceled, db.abandon(failure));
    try testing.expectEqual(@as(?sqlite.Diagnostic, null), db.cleanup);
    try testing.expect(!db.inTransaction());
    try testing.expectError(error.Canceled, count(&db, endless));
    db.unwatch();
    try testing.expectEqual(@as(i64, 1), try count(&db, "SELECT count(*) FROM t"));
}

test "abandon rolls back a transaction an interrupted query left open and keeps the primary diagnostic" {
    var db = try Connection.openMemory(.{});
    defer db.close() catch unreachable;
    try db.exec("CREATE TABLE t (x)");
    try db.begin(.immediate);
    try db.exec("INSERT INTO t VALUES (1)");

    var flag: std.atomic.Value(bool) = .init(true);
    var watch: sqlite.Watch = .{ .io = testing.io, .cancel = &flag };
    db.setWatch(&watch);
    const failure = if (count(&db, endless)) |_| return error.TestUnexpectedResult else |err| err;
    try testing.expectEqual(error.Canceled, failure);
    try testing.expect(db.inTransaction());
    try testing.expectEqual(error.Canceled, db.abandon(failure));
    db.unwatch();
    try testing.expect(!db.inTransaction());
    try testing.expectEqual(@as(?sqlite.Diagnostic, null), db.cleanup);
    try testing.expectEqual(sqlite.c.INTERRUPT, db.diagnostic.code & 0xff);
    try testing.expectEqual(@as(i64, 0), try count(&db, "SELECT count(*) FROM t"));
}

test "Bun: WAL mode creates its sidecars and a reopen sees committed rows" {
    var scratch = try Scratch.init();
    defer scratch.deinit();
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path = try scratch.file(&buffer, "wal.db");
    var writer = try Connection.open(path, .{ .journal = .wal });
    try writer.exec("CREATE TABLE t (x)");
    try writer.exec("INSERT INTO t VALUES (42)");
    try testing.expect(scratch.exists("wal.db-wal"));
    try testing.expect(scratch.exists("wal.db-shm"));

    var reader = try Connection.open(path, .{ .mode = .read_only });
    try testing.expectEqual(@as(i64, 42), try count(&reader, "SELECT x FROM t"));
    try reader.close();
    try writer.close();
    try testing.expect(!scratch.exists("wal.db-wal"));

    var reopened = try Connection.open(path, .{ .mode = .read_write });
    try testing.expectEqual(@as(i64, 42), try count(&reopened, "SELECT x FROM t"));
    var mode = try reopened.prepare("PRAGMA journal_mode");
    try testing.expectEqualStrings("wal", (try (try mode.step()).?.column(0)).text);
    mode.finalize();
    try reopened.close();
    try testing.expectError(error.JournalModeRefused, Connection.openMemory(.{ .journal = .wal }));
    try testing.expectError(error.UnsupportedMode, Connection.openMemory(.{ .mode = .read_only }));
}

test "connection limits refuse oversized values and SQL" {
    var db = try Connection.openMemory(.{ .limits = .{ .length = 4096, .sql_length = 256, .variables = 2 } });
    defer db.close() catch unreachable;
    var statement = try db.prepare("SELECT ?1");
    defer statement.finalize();
    try testing.expectError(error.ValueTooLong, statement.bind(1, .{ .text = &@as([4097]u8, @splat('x')) }));
    try testing.expectError(error.TooBig, db.prepare("SELECT 1" ++ &@as([256]u8, @splat(' '))));
    try testing.expectError(error.Sql, db.prepare("SELECT ?1, ?2, ?3"));
    var fits = try db.prepare("SELECT length(?1)");
    defer fits.finalize();
    try fits.bind(1, .{ .text = &@as([4096]u8, @splat('y')) });
    try testing.expectEqual(@as(i64, 4096), (try (try fits.step()).?.column(0)).integer);
}

test "parameter names distinguish positional and named bindings" {
    var db = try Connection.openMemory(.{});
    defer db.close() catch unreachable;
    var statement = try db.prepare("SELECT ?, ?2, :named");
    defer statement.finalize();
    try testing.expectEqual(@as(?[]const u8, null), statement.parameterName(0));
    try testing.expectEqual(@as(?[]const u8, null), statement.parameterName(1));
    try testing.expectEqualStrings("?2", statement.parameterName(2).?);
    try testing.expectEqualStrings(":named", statement.parameterName(3).?);
    try testing.expectEqual(@as(?[]const u8, null), statement.parameterName(4));
}
