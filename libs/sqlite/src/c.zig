//! The subset of the SQLite C API this package calls, declared against the
//! vendored `sqlite3.h` of SQLite 3.54.1. Destructor arguments are declared as
//! pointer-sized integers so `SQLITE_TRANSIENT`, `((sqlite3_destructor_type)-1)`,
//! is passed as `-1` without forming a misaligned function pointer.
pub const Db = opaque {};
pub const Stmt = opaque {};
pub const Context = opaque {};
pub const Value = opaque {};
pub const ScalarFn = *const fn (*Context, c_int, [*c]?*Value) callconv(.c) void;
pub const DIRECTONLY: c_int = 0x000080000;
pub const ProgressFn = *const fn (?*anyopaque) callconv(.c) c_int;

pub const OK = 0;
pub const ERROR = 1;
pub const INTERNAL = 2;
pub const PERM = 3;
pub const ABORT = 4;
pub const BUSY = 5;
pub const LOCKED = 6;
pub const NOMEM = 7;
pub const READONLY = 8;
pub const INTERRUPT = 9;
pub const IOERR = 10;
pub const CORRUPT = 11;
pub const NOTFOUND = 12;
pub const FULL = 13;
pub const CANTOPEN = 14;
pub const PROTOCOL = 15;
pub const EMPTY = 16;
pub const SCHEMA = 17;
pub const TOOBIG = 18;
pub const CONSTRAINT = 19;
pub const MISMATCH = 20;
pub const MISUSE = 21;
pub const NOLFS = 22;
pub const AUTH = 23;
pub const FORMAT = 24;
pub const RANGE = 25;
pub const NOTADB = 26;
pub const ROW = 100;
pub const DONE = 101;

pub const OPEN_READONLY = 0x00000001;
pub const OPEN_READWRITE = 0x00000002;
pub const OPEN_CREATE = 0x00000004;
pub const OPEN_MEMORY = 0x00000080;
pub const OPEN_PRIVATECACHE = 0x00040000;
pub const OPEN_EXRESCODE = 0x02000000;

pub const INTEGER = 1;
pub const FLOAT = 2;
pub const TEXT = 3;
pub const BLOB = 4;
pub const NULL = 5;

pub const UTF8: u8 = 1;
pub const TRANSIENT: isize = -1;

pub const LIMIT_LENGTH = 0;
pub const LIMIT_SQL_LENGTH = 1;
pub const LIMIT_COLUMN = 2;
pub const LIMIT_EXPR_DEPTH = 3;
pub const LIMIT_COMPOUND_SELECT = 4;
pub const LIMIT_VDBE_OP = 5;
pub const LIMIT_FUNCTION_ARG = 6;
pub const LIMIT_ATTACHED = 7;
pub const LIMIT_LIKE_PATTERN_LENGTH = 8;
pub const LIMIT_VARIABLE_NUMBER = 9;
pub const LIMIT_TRIGGER_DEPTH = 10;

pub extern fn sqlite3_libversion() [*:0]const u8;
pub extern fn sqlite3_sourceid() [*:0]const u8;
pub extern fn sqlite3_open_v2(filename: [*:0]const u8, db: *?*Db, flags: c_int, vfs: ?[*:0]const u8) c_int;
pub extern fn sqlite3_close(db: ?*Db) c_int;
pub extern fn sqlite3_extended_errcode(db: *Db) c_int;
pub extern fn sqlite3_errmsg(db: *Db) [*:0]const u8;
pub extern fn sqlite3_errstr(code: c_int) [*:0]const u8;
pub extern fn sqlite3_busy_timeout(db: *Db, ms: c_int) c_int;
pub extern fn sqlite3_create_function(db: *Db, name: [*:0]const u8, argc: c_int, flags: c_int, data: ?*anyopaque, scalar: ?ScalarFn, step: ?ScalarFn, final: ?*const fn (*Context) callconv(.c) void) c_int;
pub extern fn sqlite3_result_error(ctx: *Context, message: [*:0]const u8, len: c_int) void;
pub extern fn sqlite3_db_config(db: *Db, op: c_int, ...) c_int;
pub const DBCONFIG_DQS_DML = 1013;
pub const DBCONFIG_DQS_DDL = 1014;
pub extern fn sqlite3_limit(db: *Db, id: c_int, value: c_int) c_int;
pub extern fn sqlite3_progress_handler(db: *Db, instructions: c_int, callback: ?ProgressFn, context: ?*anyopaque) void;
pub extern fn sqlite3_get_autocommit(db: *Db) c_int;
pub extern fn sqlite3_changes64(db: *Db) i64;
pub extern fn sqlite3_last_insert_rowid(db: *Db) i64;
pub extern fn sqlite3_next_stmt(db: *Db, stmt: ?*Stmt) ?*Stmt;

pub extern fn sqlite3_prepare_v2(db: *Db, sql: [*]const u8, bytes: c_int, stmt: *?*Stmt, tail: ?*?[*]const u8) c_int;
pub extern fn sqlite3_finalize(stmt: ?*Stmt) c_int;
pub extern fn sqlite3_reset(stmt: *Stmt) c_int;
pub extern fn sqlite3_clear_bindings(stmt: *Stmt) c_int;
pub extern fn sqlite3_step(stmt: *Stmt) c_int;
pub extern fn sqlite3_bind_parameter_count(stmt: *Stmt) c_int;
pub extern fn sqlite3_bind_parameter_name(stmt: *Stmt, index: c_int) ?[*:0]const u8;
pub extern fn sqlite3_bind_null(stmt: *Stmt, index: c_int) c_int;
pub extern fn sqlite3_bind_int64(stmt: *Stmt, index: c_int, value: i64) c_int;
pub extern fn sqlite3_bind_double(stmt: *Stmt, index: c_int, value: f64) c_int;
pub extern fn sqlite3_bind_text64(stmt: *Stmt, index: c_int, text: [*]const u8, bytes: u64, destructor: isize, encoding: u8) c_int;
pub extern fn sqlite3_bind_blob64(stmt: *Stmt, index: c_int, blob: ?*const anyopaque, bytes: u64, destructor: isize) c_int;
pub extern fn sqlite3_bind_zeroblob(stmt: *Stmt, index: c_int, bytes: c_int) c_int;
pub extern fn sqlite3_column_count(stmt: *Stmt) c_int;
pub extern fn sqlite3_column_type(stmt: *Stmt, index: c_int) c_int;
pub extern fn sqlite3_column_int64(stmt: *Stmt, index: c_int) i64;
pub extern fn sqlite3_column_double(stmt: *Stmt, index: c_int) f64;
pub extern fn sqlite3_column_text(stmt: *Stmt, index: c_int) ?[*]const u8;
pub extern fn sqlite3_column_blob(stmt: *Stmt, index: c_int) ?[*]const u8;
pub extern fn sqlite3_column_bytes(stmt: *Stmt, index: c_int) c_int;
pub extern fn sqlite3_column_name(stmt: *Stmt, index: c_int) ?[*:0]const u8;
