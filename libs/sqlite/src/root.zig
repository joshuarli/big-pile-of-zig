//! A small synchronous wrapper over the vendored SQLite engine.
//!
//! Ownership is explicit: a `Connection` owns one `sqlite3` handle, each
//! `Statement` owns one prepared statement, and nothing is cached, pooled or
//! destroyed behind the caller's back. Every call runs on the calling thread
//! inside SQLite's own blocking VFS and C allocator; none of it is `std.Io`
//! work and none of it yields.
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const c = @import("c.zig");

/// SQLite's result, by its primary code. The extended code and message of
/// the latest failure are in `Connection.diagnostic`.
pub const Error = error{
    Sql,
    Internal,
    Permission,
    Abort,
    Busy,
    Locked,
    OutOfMemory,
    ReadOnly,
    /// Interrupted with no watch reason recorded.
    Interrupted,
    /// The watch's cancellation flag was raised.
    Canceled,
    /// The watch's deadline passed.
    DeadlineExceeded,
    IoFailed,
    Corrupt,
    NotFound,
    Full,
    CantOpen,
    Protocol,
    Schema,
    TooBig,
    Constraint,
    Mismatch,
    Misuse,
    NoLargeFiles,
    Auth,
    Format,
    Range,
    NotADatabase,
    Unexpected,
};

pub const OpenError = Error || error{
    /// Empty, `:memory:`, too long, or containing a NUL byte.
    InvalidPath,
    /// `journal = .wal` was requested and SQLite kept another mode.
    JournalModeRefused,
    /// An in-memory database was requested with a mode other than
    /// `.read_write_create`.
    UnsupportedMode,
};
pub const PrepareError = Error || error{ EmptyStatement, MultipleStatements, StatementTooLong };
pub const BindError = Error || error{ BindingCountMismatch, ParameterIndex, ValueTooLong };
pub const CloseError = error{
    /// A statement of this connection is not finalized. The connection
    /// stays open and usable; finalize the statements and close again.
    StatementsOutstanding,
};

/// The extended result code and a copy of SQLite's message for one failure.
pub const Diagnostic = struct {
    code: c_int = c.OK,
    message_buffer: [256]u8 = undefined,
    message_len: usize = 0,

    pub fn message(self: *const Diagnostic) []const u8 {
        return self.message_buffer[0..self.message_len];
    }

    fn capture(self: *Diagnostic, db: *c.Db, code: c_int) void {
        self.code = c.sqlite3_extended_errcode(db);
        if (self.code == c.OK) self.code = code;
        self.setMessage(std.mem.span(c.sqlite3_errmsg(db)));
    }

    fn setMessage(self: *Diagnostic, text: []const u8) void {
        const len = @min(text.len, self.message_buffer.len);
        @memcpy(self.message_buffer[0..len], text[0..len]);
        self.message_len = len;
    }
};

pub const Mode = enum { read_only, read_write, read_write_create };
pub const Journal = enum { default, wal };

/// Connection-local limits applied with `sqlite3_limit` at open. `null`
/// keeps the compiled default. They bound SQL text, values and statement
/// shape; they do not bound SQLite's memory use, which is not charged to any
/// Zig allocator. SQLite applies them to its own schema records too, so a
/// `length` far below a schema row's size, or a `sql_length` below SQLite's internal
/// schema query, makes the database unreadable.
pub const Limits = struct {
    length: ?u31 = null,
    sql_length: ?u31 = null,
    columns: ?u31 = null,
    expr_depth: ?u31 = null,
    compound_select: ?u31 = null,
    vdbe_ops: ?u31 = null,
    function_args: ?u31 = null,
    attached: ?u31 = null,
    like_pattern_length: ?u31 = null,
    variables: ?u31 = null,
    trigger_depth: ?u31 = null,
};

pub const OpenOptions = struct {
    mode: Mode = .read_write_create,
    /// How long a statement waits for another connection's lock before
    /// failing with `error.Busy`. Zero fails at once; there is no unbounded
    /// wait.
    busy_timeout_ms: u31 = 0,
    journal: Journal = .default,
    /// Accept double-quoted string literals in DML and DDL, as SQLite's
    /// default build does. The engine refuses them otherwise.
    double_quoted_strings: bool = false,
    /// Both policies leave extension loading compiled out.
    load_extension_error: enum { missing_function, not_authorized } = .missing_function,
    limits: Limits = .{},
    /// Receives the failure of an open that returns an error.
    diagnostic: ?*Diagnostic = null,
};

/// A watch consulted every `progress_interval` SQLite VM instructions while
/// it is installed. It ends a long preparation or step by interrupting it;
/// it does not bound a single blocking VFS read, write, sync or lock wait.
pub const Watch = struct {
    io: Io,
    /// Absolute, on the `.awake` clock.
    deadline: ?Io.Clock.Timestamp = null,
    cancel: ?*const std.atomic.Value(bool) = null,
    /// Polls a host's shutdown state while SQLite runs on this connection.
    cancel_requested: ?*const fn () bool = null,
    /// Why the watch interrupted, if it did.
    fired: ?Reason = null,

    pub const Reason = enum { canceled, deadline };

    pub fn after(io: Io, duration: Io.Duration) Watch {
        const timeout: Io.Timeout = .{ .duration = .{ .raw = duration, .clock = .awake } };
        return .{ .io = io, .deadline = timeout.toDeadline(io).deadline };
    }
};

pub const progress_interval = 1000;

pub const TransactionKind = enum { deferred, immediate, exclusive };

/// One SQLite connection with a single owner. It is not shared between
/// threads or tasks, and it must not move while a `Statement` or an
/// installed `Watch` refers to it.
pub const Connection = struct {
    db: *c.Db,
    watch: ?*Watch = null,
    diagnostic: Diagnostic = .{},
    /// A rollback failure recorded by `abandon` while it returned the
    /// primary error.
    cleanup: ?Diagnostic = null,

    /// Opens a database file. `path` is a trusted, application-owned host
    /// path: SQLite's default VFS opens it and its `-journal`, `-wal` and
    /// `-shm` sidecars, temporary files and any attached database by
    /// ambient path. This is not `rootfs.Root` confinement, and checking the
    /// initial path does not confine the others.
    pub fn open(path: []const u8, options: OpenOptions) OpenError!Connection {
        if (path.len == 0 or std.mem.eql(u8, path, ":memory:")) return error.InvalidPath;
        if (std.mem.indexOfScalar(u8, path, 0) != null) return error.InvalidPath;
        var buffer: [std.fs.max_path_bytes + 1]u8 = undefined;
        if (path.len >= buffer.len) return error.InvalidPath;
        @memcpy(buffer[0..path.len], path);
        buffer[path.len] = 0;
        const flags: c_int = switch (options.mode) {
            .read_only => c.OPEN_READONLY,
            .read_write => c.OPEN_READWRITE,
            .read_write_create => c.OPEN_READWRITE | c.OPEN_CREATE,
        };
        return openWith(buffer[0..path.len :0], flags, options);
    }

    /// Opens a private in-memory database. `options.mode` and
    /// `options.journal` other than their defaults are refused.
    pub fn openMemory(options: OpenOptions) OpenError!Connection {
        if (options.mode != .read_write_create) return error.UnsupportedMode;
        if (options.journal != .default) return error.JournalModeRefused;
        return openWith(":memory:", c.OPEN_READWRITE | c.OPEN_CREATE | c.OPEN_MEMORY, options);
    }

    fn openWith(path: [:0]const u8, flags: c_int, options: OpenOptions) OpenError!Connection {
        var handle: ?*c.Db = null;
        const rc = c.sqlite3_open_v2(path.ptr, &handle, flags | c.OPEN_EXRESCODE | c.OPEN_PRIVATECACHE, null);
        const db = handle orelse return error.OutOfMemory;
        var connection: Connection = .{ .db = db };
        errdefer if (c.sqlite3_close(db) != c.OK) unreachable;
        if (rc != c.OK) return connection.fail(rc, options.diagnostic);

        if (options.busy_timeout_ms != 0) {
            const busy = c.sqlite3_busy_timeout(db, options.busy_timeout_ms);
            if (busy != c.OK) return connection.fail(busy, options.diagnostic);
        }
        if (options.double_quoted_strings) for ([_]c_int{ c.DBCONFIG_DQS_DML, c.DBCONFIG_DQS_DDL }) |op| {
            const rc_config = c.sqlite3_db_config(db, op, @as(c_int, 1), @as(?*c_int, null));
            if (rc_config != c.OK) return connection.fail(rc_config, options.diagnostic);
        };
        if (options.load_extension_error == .not_authorized) {
            for ([_]c_int{ 1, 2 }) |arity| {
                const registered = c.sqlite3_create_function(db, "load_extension", arity, c.UTF8 | c.DIRECTONLY, null, denyExtension, null, null);
                if (registered != c.OK) return connection.fail(registered, options.diagnostic);
            }
        }
        applyLimits(db, options.limits);
        if (options.journal == .wal) connection.enableWal() catch |err| {
            if (options.diagnostic) |out| out.* = connection.diagnostic;
            return err;
        };
        return connection;
    }

    fn denyExtension(ctx: *c.Context, _: c_int, _: [*c]?*c.Value) callconv(.c) void {
        c.sqlite3_result_error(ctx, "not authorized", -1);
    }

    fn fail(self: *Connection, rc: c_int, out: ?*Diagnostic) Error {
        self.diagnostic.capture(self.db, rc);
        if (out) |diagnostic| diagnostic.* = self.diagnostic;
        return mapCode(self.diagnostic.code, null);
    }

    fn enableWal(self: *Connection) OpenError!void {
        var statement = self.prepare("PRAGMA journal_mode=WAL") catch |err| return narrowPrepare(err);
        defer statement.finalize();
        const row = (try statement.step()) orelse return error.JournalModeRefused;
        const mode = try row.column(0);
        if (mode != .text or !std.ascii.eqlIgnoreCase(mode.text, "wal")) {
            self.diagnostic.code = c.ERROR;
            self.diagnostic.setMessage("journal_mode=WAL was not applied");
            return error.JournalModeRefused;
        }
    }

    /// Closes the connection with `sqlite3_close`, never the deferred
    /// `sqlite3_close_v2`. A connection with unfinalized statements is
    /// refused and stays open.
    pub fn close(self: *Connection) CloseError!void {
        std.debug.assert(self.watch == null);
        switch (c.sqlite3_close(self.db)) {
            c.OK => self.* = undefined,
            c.BUSY => {
                self.diagnostic.capture(self.db, c.BUSY);
                return error.StatementsOutstanding;
            },
            else => unreachable,
        }
    }

    /// Installs `watch` until `unwatch`. A raised flag or passed deadline
    /// interrupts the current and every later statement of this connection
    /// until it is removed; an interruption cannot reach an operation that
    /// starts after `unwatch`, because the flag is only read while installed.
    pub fn setWatch(self: *Connection, watch: *Watch) void {
        std.debug.assert(self.watch == null);
        watch.fired = null;
        self.watch = watch;
        c.sqlite3_progress_handler(self.db, progress_interval, onProgress, watch);
    }

    pub fn unwatch(self: *Connection) void {
        c.sqlite3_progress_handler(self.db, 0, null, null);
        self.watch = null;
    }

    fn onProgress(context: ?*anyopaque) callconv(.c) c_int {
        const watch: *Watch = @ptrCast(@alignCast(context.?));
        const flag_set = if (watch.cancel) |flag| flag.load(.acquire) else false;
        const requested = if (watch.cancel_requested) |check| check() else false;
        if (flag_set or requested) {
            watch.fired = .canceled;
            return 1;
        }
        if (watch.deadline) |deadline| {
            if (Io.Clock.Timestamp.now(watch.io, deadline.clock).raw.nanoseconds >= deadline.raw.nanoseconds) {
                watch.fired = .deadline;
                return 1;
            }
        }
        return 0;
    }

    /// Prepares exactly one statement from `sql`. The returned statement is
    /// owned by the caller and must be finalized before `close`.
    pub fn prepare(self: *Connection, sql: []const u8) PrepareError!Statement {
        const len = std.math.cast(c_int, sql.len) orelse return error.StatementTooLong;
        var handle: ?*c.Stmt = null;
        var tail: ?[*]const u8 = null;
        const rc = c.sqlite3_prepare_v2(self.db, sql.ptr, len, &handle, &tail);
        if (rc != c.OK) return self.failure(rc);
        const stmt = handle orelse return error.EmptyStatement;
        const consumed = if (tail) |end| @intFromPtr(end) - @intFromPtr(sql.ptr) else sql.len;
        if (!trailingSqlIsEmpty(sql[consumed..])) {
            _ = c.sqlite3_finalize(stmt);
            return error.MultipleStatements;
        }
        return .{ .connection = self, .stmt = stmt };
    }

    /// Prepares, runs to completion and finalizes one statement without
    /// parameters. Result rows are discarded.
    pub fn exec(self: *Connection, sql: []const u8) PrepareError!void {
        var statement = try self.prepare(sql);
        defer statement.finalize();
        while (try statement.step()) |_| {}
    }

    pub fn begin(self: *Connection, kind: TransactionKind) PrepareError!void {
        try self.exec(switch (kind) {
            .deferred => "BEGIN DEFERRED",
            .immediate => "BEGIN IMMEDIATE",
            .exclusive => "BEGIN EXCLUSIVE",
        });
    }

    /// A failed commit, such as `error.Busy`, leaves the transaction open:
    /// retry the commit or `abandon` it.
    pub fn commit(self: *Connection) PrepareError!void {
        try self.exec("COMMIT");
    }

    pub fn rollback(self: *Connection) PrepareError!void {
        try self.exec("ROLLBACK");
    }

    pub fn inTransaction(self: *Connection) bool {
        return c.sqlite3_get_autocommit(self.db) == 0;
    }

    /// Rolls back an open transaction after `primary` and returns `primary`.
    /// SQLite may already have rolled back, after an interruption or a
    /// conflict resolution; then nothing runs. The rollback runs with any
    /// installed watch suspended, so the flag or deadline that ended the
    /// work cannot also stop its cleanup. A rollback failure is recorded in
    /// `cleanup` rather than replacing `primary`.
    pub fn abandon(self: *Connection, primary: anytype) @TypeOf(primary) {
        self.cleanup = null;
        if (!self.inTransaction()) return primary;
        const watch = self.watch;
        if (watch != null) c.sqlite3_progress_handler(self.db, 0, null, null);
        defer if (watch) |installed| c.sqlite3_progress_handler(self.db, progress_interval, onProgress, installed);
        const primary_diagnostic = self.diagnostic;
        self.rollback() catch {
            self.cleanup = self.diagnostic;
        };
        self.diagnostic = primary_diagnostic;
        return primary;
    }

    pub fn changes(self: *Connection) i64 {
        return c.sqlite3_changes64(self.db);
    }

    pub fn lastInsertRowId(self: *Connection) i64 {
        return c.sqlite3_last_insert_rowid(self.db);
    }

    fn failure(self: *Connection, rc: c_int) Error {
        self.diagnostic.capture(self.db, rc);
        return mapCode(self.diagnostic.code, self.watch);
    }
};

fn trailingSqlIsEmpty(sql: []const u8) bool {
    var i: usize = 0;
    while (i < sql.len) {
        if (std.mem.indexOfScalar(u8, " \t\r\n;\x0b\x0c", sql[i]) != null) {
            i += 1;
        } else if (std.mem.startsWith(u8, sql[i..], "--")) {
            i = if (std.mem.indexOfScalarPos(u8, sql, i + 2, '\n')) |end| end + 1 else sql.len;
        } else if (std.mem.startsWith(u8, sql[i..], "/*")) {
            i = if (std.mem.indexOfPos(u8, sql, i + 2, "*/")) |end| end + 2 else sql.len;
        } else return false;
    }
    return true;
}

fn narrowPrepare(err: PrepareError) OpenError {
    return switch (err) {
        error.EmptyStatement, error.MultipleStatements, error.StatementTooLong => error.Unexpected,
        else => |other| other,
    };
}

fn applyLimits(db: *c.Db, limits: Limits) void {
    const table = [_]struct { id: c_int, value: ?u31 }{
        .{ .id = c.LIMIT_LENGTH, .value = limits.length },
        .{ .id = c.LIMIT_SQL_LENGTH, .value = limits.sql_length },
        .{ .id = c.LIMIT_COLUMN, .value = limits.columns },
        .{ .id = c.LIMIT_EXPR_DEPTH, .value = limits.expr_depth },
        .{ .id = c.LIMIT_COMPOUND_SELECT, .value = limits.compound_select },
        .{ .id = c.LIMIT_VDBE_OP, .value = limits.vdbe_ops },
        .{ .id = c.LIMIT_FUNCTION_ARG, .value = limits.function_args },
        .{ .id = c.LIMIT_ATTACHED, .value = limits.attached },
        .{ .id = c.LIMIT_LIKE_PATTERN_LENGTH, .value = limits.like_pattern_length },
        .{ .id = c.LIMIT_VARIABLE_NUMBER, .value = limits.variables },
        .{ .id = c.LIMIT_TRIGGER_DEPTH, .value = limits.trigger_depth },
    };
    for (table) |limit| if (limit.value) |value| {
        _ = c.sqlite3_limit(db, limit.id, value);
    };
}

fn mapCode(code: c_int, watch: ?*const Watch) Error {
    return switch (code & 0xff) {
        c.ERROR => error.Sql,
        c.INTERNAL => error.Internal,
        c.PERM => error.Permission,
        c.ABORT => error.Abort,
        c.BUSY => error.Busy,
        c.LOCKED => error.Locked,
        c.NOMEM => error.OutOfMemory,
        c.READONLY => error.ReadOnly,
        c.INTERRUPT => if (watch) |installed| switch (installed.fired orelse return error.Interrupted) {
            .canceled => error.Canceled,
            .deadline => error.DeadlineExceeded,
        } else error.Interrupted,
        c.IOERR => error.IoFailed,
        c.CORRUPT => error.Corrupt,
        c.NOTFOUND => error.NotFound,
        c.FULL => error.Full,
        c.CANTOPEN => error.CantOpen,
        c.PROTOCOL => error.Protocol,
        c.SCHEMA => error.Schema,
        c.TOOBIG => error.TooBig,
        c.CONSTRAINT => error.Constraint,
        c.MISMATCH => error.Mismatch,
        c.MISUSE => error.Misuse,
        c.NOLFS => error.NoLargeFiles,
        c.AUTH => error.Auth,
        c.FORMAT => error.Format,
        c.RANGE => error.Range,
        c.NOTADB => error.NotADatabase,
        else => error.Unexpected,
    };
}

/// A column or parameter value. `text` and `blob` are length-delimited and
/// may hold NUL bytes; an empty `text` or `blob` is distinct from `null`.
pub const Value = union(enum) {
    null,
    integer: i64,
    real: f64,
    text: []const u8,
    blob: []const u8,
};

/// A `Value` whose `text` or `blob` bytes are owned by the allocator passed
/// to `Row.dupe`.
pub const OwnedValue = struct {
    value: Value,

    pub fn deinit(self: *OwnedValue, gpa: Allocator) void {
        switch (self.value) {
            .text, .blob => |bytes| gpa.free(bytes),
            else => {},
        }
        self.* = undefined;
    }
};

/// One prepared statement. Parameters are 1-based. A parameter that was
/// never bound, or was cleared, is NULL, as in SQLite; `bindAll` instead
/// requires a value for every parameter. Bound text and blobs are copied by
/// SQLite, so the caller's bytes may be freed once a bind returns. `reset`
/// rewinds the statement and keeps its bindings; `clearBindings` sets them
/// all to NULL.
pub const Statement = struct {
    connection: *Connection,
    stmt: *c.Stmt,

    /// Releases the statement. SQLite's return value repeats the error of
    /// the latest step, which `step` already reported.
    pub fn finalize(self: *Statement) void {
        _ = c.sqlite3_finalize(self.stmt);
        self.* = undefined;
    }

    pub fn parameterCount(self: *const Statement) usize {
        return @intCast(c.sqlite3_bind_parameter_count(self.stmt));
    }

    /// Returns a parameter's name, borrowed until the statement is finalized.
    /// Unnamed and out-of-range parameters return null.
    pub fn parameterName(self: *const Statement, index: usize) ?[]const u8 {
        if (index == 0 or index > self.parameterCount()) return null;
        const name = c.sqlite3_bind_parameter_name(self.stmt, @intCast(index)) orelse return null;
        return std.mem.span(name);
    }

    pub fn bind(self: *Statement, index: usize, value: Value) BindError!void {
        if (index == 0 or index > self.parameterCount()) return error.ParameterIndex;
        const at: c_int = @intCast(index);
        const rc = switch (value) {
            .null => c.sqlite3_bind_null(self.stmt, at),
            .integer => |integer| c.sqlite3_bind_int64(self.stmt, at, integer),
            .real => |real| c.sqlite3_bind_double(self.stmt, at, real),
            .text => |text| c.sqlite3_bind_text64(self.stmt, at, text.ptr, text.len, c.TRANSIENT, c.UTF8),
            .blob => |blob| if (blob.len == 0)
                c.sqlite3_bind_zeroblob(self.stmt, at, 0)
            else
                c.sqlite3_bind_blob64(self.stmt, at, blob.ptr, blob.len, c.TRANSIENT),
        };
        if (rc == c.TOOBIG) return error.ValueTooLong;
        if (rc != c.OK) return self.connection.failure(rc);
    }

    /// Binds `values[i]` to parameter `i + 1`; `values.len` must equal
    /// `parameterCount`.
    pub fn bindAll(self: *Statement, values: []const Value) BindError!void {
        if (values.len != self.parameterCount()) return error.BindingCountMismatch;
        for (values, 1..) |value, index| try self.bind(index, value);
    }

    pub fn clearBindings(self: *Statement) void {
        _ = c.sqlite3_clear_bindings(self.stmt);
    }

    /// Rewinds the statement so the next `step` runs it again with the same
    /// bindings. Any `Row` from it is invalidated.
    pub fn reset(self: *Statement) void {
        _ = c.sqlite3_reset(self.stmt);
    }

    /// Runs the statement to its next row. The row borrows the statement:
    /// it and every slice it returns are valid only until the next `step`,
    /// `reset` or `finalize`. `null` means the statement is done.
    pub fn step(self: *Statement) Error!?Row {
        const rc = c.sqlite3_step(self.stmt);
        return switch (rc) {
            c.ROW => .{ .stmt = self.stmt },
            c.DONE => null,
            else => {
                const err = self.connection.failure(rc);
                _ = c.sqlite3_reset(self.stmt);
                return err;
            },
        };
    }

    pub fn columnCount(self: *const Statement) usize {
        return @intCast(c.sqlite3_column_count(self.stmt));
    }

    /// Borrowed until the statement is finalized or prepared again.
    pub fn columnName(self: *const Statement, index: usize) ?[]const u8 {
        if (index >= self.columnCount()) return null;
        const name = c.sqlite3_column_name(self.stmt, @intCast(index)) orelse return null;
        return std.mem.span(name);
    }
};

/// The current row of a statement; see `Statement.step` for its lifetime.
pub const Row = struct {
    stmt: *c.Stmt,

    pub fn len(self: Row) usize {
        return @intCast(c.sqlite3_column_count(self.stmt));
    }

    /// The column's value in its stored type, with no conversion. Text and
    /// blob slices borrow the row.
    pub fn column(self: Row, index: usize) Error!Value {
        std.debug.assert(index < self.len());
        const at: c_int = @intCast(index);
        return switch (c.sqlite3_column_type(self.stmt, at)) {
            c.NULL => .null,
            c.INTEGER => .{ .integer = c.sqlite3_column_int64(self.stmt, at) },
            c.FLOAT => .{ .real = c.sqlite3_column_double(self.stmt, at) },
            c.TEXT => .{ .text = try bytesOf(self.stmt, at, c.sqlite3_column_text(self.stmt, at)) },
            c.BLOB => .{ .blob = try bytesOf(self.stmt, at, c.sqlite3_column_blob(self.stmt, at)) },
            else => error.Unexpected,
        };
    }

    /// The column's value with its bytes copied into `gpa`.
    pub fn dupe(self: Row, gpa: Allocator, index: usize) (Error || Allocator.Error)!OwnedValue {
        const value = try self.column(index);
        return .{ .value = switch (value) {
            .text => |text| .{ .text = try gpa.dupe(u8, text) },
            .blob => |blob| .{ .blob = try gpa.dupe(u8, blob) },
            else => value,
        } };
    }
};

fn bytesOf(stmt: *c.Stmt, index: c_int, pointer: ?[*]const u8) Error![]const u8 {
    const count: usize = @intCast(c.sqlite3_column_bytes(stmt, index));
    if (count == 0) return "";
    const bytes = pointer orelse return error.OutOfMemory;
    return bytes[0..count];
}

/// The linked engine's version and source id.
pub fn version() []const u8 {
    return std.mem.span(c.sqlite3_libversion());
}

pub fn sourceId() []const u8 {
    return std.mem.span(c.sqlite3_sourceid());
}

test {
    _ = c;
}
