# sqlite

An optional, synchronous SQLite library: a small Zig wrapper over the
vendored SQLite 3.54.1 amalgamation in `vendor/sqlite3`, compiled by the
bundled Zig toolchain. There is no host SQLite, pkg-config discovery,
build-time download or CLI fallback. XSH's `sqlite` module (compatibility
target `95e01dd7`) is implemented above this package by a `zxsh` adapter
(BPOZ-104); its defaults, owned results and statement rules are not this
package's contract.

## Contract

- `Connection.open(path, options)` opens a file database read-only,
  read-write or read-write-create; `Connection.openMemory` opens a private
  in-memory database. Extended result codes are always on. `close` uses
  `sqlite3_close`, not the deferred `sqlite3_close_v2`: with an unfinalized
  statement it fails with `error.StatementsOutstanding` and the connection
  stays open and usable.
- `prepare` compiles exactly one statement and returns a caller-owned
  `Statement`; whitespace, semicolons and comments may follow it, while other
  trailing text is `error.MultipleStatements`
  and whitespace alone is `error.EmptyStatement`. `exec` runs one
  parameterless statement to completion. Nothing is cached.
- Values are `null`, `integer: i64`, `real: f64`, length-delimited `text`
  and `blob`; empty text and blobs stay distinct from `null`, embedded NUL
  bytes are kept, and columns are returned in their stored type with no
  conversion.
- Parameters are 1-based. A parameter never bound, or cleared, is NULL, as
  in SQLite; `bindAll` instead requires exactly one value per parameter.
  `parameterName` reports the SQLite name of a 1-based parameter, borrowing
  it until the statement is finalized; unnamed or out-of-range indexes return null.
  SQLite copies bound text and blobs, so the caller's bytes may be freed once
  `bind` returns. `reset` rewinds and keeps bindings; `clearBindings` makes
  them NULL.
- `step` returns a `Row` that borrows the statement: it and its slices are
  valid until the next `step`, `reset` or `finalize`. `Row.dupe` copies a
  value into a caller allocator. Rows are produced one at a time; nothing is
  materialized.
- `OpenOptions.double_quoted_strings` makes a connection accept
  double-quoted string literals in DML and DDL through
  `sqlite3_db_config`; by default the engine refuses them.
- `begin`, `commit` and `rollback` run transactions. A failed `commit`
  leaves the transaction open. `abandon(err)` rolls back an open transaction
  after a failure and returns `err`; a rollback failure is kept in
  `Connection.cleanup` rather than replacing it. `Connection.diagnostic`
  holds the extended code and message of the latest failure.

## Runtime and cancellation

Every call runs on the calling thread inside SQLite's blocking VFS and C
allocator. None of it is `std.Io` work, zio cannot cancel it, and it never
yields. A connection has one owner at a time and must not move while a
statement or watch refers to it.

- Lock waits are bounded by `OpenOptions.busy_timeout_ms` (default 0: fail
  with `error.Busy` at once). No unbounded busy handler is installed.
- `setWatch` installs a `Watch` with an optional absolute deadline, atomic
  cancellation flag and host cancellation predicate. A progress handler checks
  them every 1000 VM instructions on the connection's owning thread. The
  predicate must return promptly and may read external shutdown state.
  A watch ends preparation or a step with `error.DeadlineExceeded` or
  `error.Canceled`; an interrupted write inside an explicit transaction may
  already have been rolled back by SQLite. The flag is read only while the
  watch is installed, so a late cancellation cannot reach an operation
  started after `unwatch`. `sqlite3_interrupt` is not exposed. `abandon`
  suspends the watch for its rollback. A statement near completion can still
  succeed. Neither the watch nor the busy timeout bounds a single blocking
  read, write, sync or lock call in the VFS.
- `Limits` applies connection-local `sqlite3_limit` values. They bound
  string and blob length, SQL length, columns, expression depth, variables
  and similar shape; SQLite applies them to its own schema records too.
  SQLite's memory is not charged to any Zig allocator or per-connection
  budget, and no process-global `sqlite3_config` or heap limit is set.

## Filesystem boundary

File-backed APIs take a trusted, application-owned host path. SQLite's
default VFS opens that path and, by ambient path, its `-journal`, `-wal` and
`-shm` sidecars, temporary files and any attached database. This is not
`rootfs.Root` confinement, and checking the initial path does not confine the
others. No custom VFS exists. A future XSH integration must keep this
boundary explicit.

## Engine build

`vendor/sqlite3` compiles out loadable extensions, deprecated interfaces and
shared cache, and refuses double-quoted string literals unless a connection
sets `double_quoted_strings`. It compiles in FTS3/4 with parenthesized
queries, FTS5, R*Tree, the dbstat table, STAT4 and `soundex`, and LIKE
matches blobs as in SQLite's default build. Thread safety, locking,
journaling and synchronous writes keep SQLite's defaults. WAL is an explicit
`OpenOptions.journal = .wal`, verified by reading back the mode.

`PRAGMA compile_options` was compared with XSH 2c92eebef, whose rusqlite
bundles the same SQLite 3.54.1. Both report the same thread-safety, limit,
page, cache, journal, WAL and synchronous defaults. ZXSH selects
`load_extension_error = .not_authorized` so both SQL arities report the
denial at execution. The default reports a missing function at preparation.
Neither setting links an extension loader.

| Option | XSH | This build |
| --- | --- | --- |
| `COMPILER` | clang 21 | the bundled Zig clang |
| Loadable extensions | `ENABLE_LOAD_EXTENSION`, never enabled on a connection | `OMIT_LOAD_EXTENSION` |
| `DQS` | default (accepted) | `0`; the XSH adapter sets `double_quoted_strings` |
| `DEFAULT_FOREIGN_KEYS` | on | off; the XSH adapter runs `PRAGMA foreign_keys = ON` |
| `ENABLE_API_ARMOR`, `ENABLE_COLUMN_METADATA`, `HAVE_ISNAN`, `USE_URI` | on | off |
| `OMIT_DEPRECATED`, `OMIT_SHARED_CACHE`, `DEFAULT_MEMSTATUS=0` | off | on |

XSH opens files without `SQLITE_OPEN_URI`, so `USE_URI` does not make it
interpret `file:` names; both builds create a file with that literal name.

## Verification

`./zig build test-unit -Dmodule=sqlite` runs `tests/connection.zig`:
persistence and reopen, read-only refusal, a missing database, integer
extrema, NULL versus empty values, binary data, borrowed versus owned
values, reset/rebind/clear, malformed and multiple statements, rollback on a
constraint failure, live-statement close, two-connection contention within a
bounded busy wait, deadline interruption and reuse, cross-thread
cancellation with rollback, WAL sidecars and reopen, and connection limits.
Scenarios marked "Bun" are adapted from Bun `cf13671`
`test/js/bun/sqlite/sqlite.test.js`. These tests exercise the wrapper over the
real engine; they are not an audit of SQLite. No fault injection reaches
SQLite's VFS or allocator, and process-kill recovery is not tested.
`./zig build export-check` builds `tests/consumer/sqlite` from the isolated
`sqlite` and `sqlite3` exports.

## License

MIT for the wrapper. SQLite itself is public domain; see
`vendor/sqlite3/LICENSE.md`.
