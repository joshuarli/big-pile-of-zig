# zxsh

A Zig implementation of XSH (`laputa-systems/xsh`), ported against the
compatibility target in `compat/pins.json`. The campaign, its milestones and
its completion claims are in `docs/roadmap.md`.

`zxsh` is an application. It depends on public BPOZ libraries (`json`,
`process`, `regex`, `sqlite`, `text`, `trust`, `zio`, `archive`, `cpio`, `compress`,
`net`) and no library depends on it. It owns syntax, checking, indexed IR,
verification, evaluation, values and XSH diagnostics.

## Commands

`zxsh [--] SCRIPT [ARG...]` runs a script. `ARG`s become the predeclared
`args: List[Str]`. Use `zxsh --help` for the invocation reference and
`zxsh --startup` to start the interpreter with an empty program. Use
`zxsht` for commands such as `check`, `test` and `trace`.

Debug builds of `zxsh` and `zxsht` detect leaks and writes after free.
Allocator reports omit the stack frames recorded at allocation and free
by default. Set `ZXSH_ALLOC_STACK_TRACES=1` to restore those frames.

If the CLI's stdout pipe closes, script output is discarded and execution
continues, including deferred actions. Help and version output report
write failures on stderr and exit with status 1. Other output errors still
propagate. Embedded writers retain their own error behavior.

`zxsht test [--keep-temp] [--stop-on-unsupported] [--events-jsonl PATH] [--timeout DURATION] [--jobs N] [FILE...]` runs the
native tests the files declare, each in a fresh evaluator after its file's
top level. As in XSH, a file's tests run at once: `--jobs N` workers, or one
per CPU up to 32, and at most half of them, kept within 8 to 16, on one
file; a file is finished before the next starts. Each worker is a `zxsht`
process that prepares the file itself and runs one test at a time, because
the evaluator owns process-wide state (the working directory, signal
dispositions, the test clock's process group). XSH prints each result as its
test finishes; zxsht prints results, events and the `failures:` entries in
declaration order, and numbers temporary roots in that order. A failure entry
shows the test's captured stdout and stderr, then an error value as
`KIND: MESSAGE` or a runtime error's report. `--events-jsonl` creates a new file and writes each event as it
occurs. An existing path is refused before the tests start. Unless
`--keep-temp` is set, a failure to remove a test directory stops admission
of new tests. Completed tests retain their outcomes. The run reports
`cleanup_failure` and exits 2, or exits 1 if a test also failed.

The default test deadline is 120 seconds. Use `--timeout` to set a whole number of
milliseconds, seconds, minutes or hours. The limit must fit in an unsigned
64-bit millisecond count. Use `--timeout none` or `--timeout 0` to disable it.
With a deadline enabled, `test.timeout(ctx, duration)` replaces the limit
measured from the start of that test. Calls and loop back-edges check the
deadline. It also bounds waits for commands and nested scripts, which are
cancelled with their process groups. Expiry reports `timed_out`.
A timed-out test's report shows where the harness canceled it: the test body's
call or statement then running. XSH reports a test canceled while it waits for
a command as `canceled: process work was canceled by signal 15`, and one
canceled in a loop of the test body at the file's first item; zxsh reports both
at the statement. A test blocked in an OS operation has six seconds to finish cancellation. If it still holds the evaluator, its worker reports the timeout and exits, no further test starts, and zxsht reports the tests already running before it exits with status 1.

The parity runner uses `--stop-on-unsupported` to finish a native case on its
first observed child preparation refusal and continue with the next case.
For a refused child script, the case result reports the first unsupported
diagnostic and suppresses the child's diagnostic list. This option
also observes a launcher that replaces itself with the same zxsh through
`unix.exec_env`. A program's own exit status 2 and stderr retain their usual
meaning.

`--keep-temp` preserves each test's temporary root under `TMPDIR`. After each test finishes, zxsh also writes `zxsh-invocations.json` in that root as a zxsh extension for the parity harness. The JSON array has one entry per completed nested invocation: `source` is its script path, `argv` contains the arguments after the script path, `termination` is `exit`, `signal`, or `stopped`, `status` is the exit code or signal number, and `stderr_hex` is the exact stderr bytes in lowercase hexadecimal. `expected_status` and `expected_stderr` record the `test.expect` requirements (null and an empty array for `test.run_script`). The record is written after the test so it cannot affect what the test observes.

`zxsht test --list` prints discovered test IDs in lexical order.
`--list-json` emits the same IDs as an array. Both read `test_roots` from
the current directory's `xsht-config.ini` and otherwise walk `tests/`.

`zxsht check [--summary] FILE...` checks files without running them, in path
order, prints a diagnostic that several files reach through one imported
module once, and ends with Rust XSH's timing line (`xsht check: N files in
...`). `--summary` adds Rust XSH's per-code summary. `--strict` and unknown
options fail with Rust XSH's messages. Directory arguments expand to scripts
under each directory. Running without paths also reads the current project's
`include` list. `--annotate` can write inferred types on supported top-level
bindings in a single script. Signature annotation and comparison reports
remain unsupported.
`zxsht lint FILE...` reports source and checker errors and flags legacy
error-handler headers with `lint.block-header`. The full lint ruleset is
unsupported.
`zxsht lint --list` prints the pinned rule catalog in text or JSON Lines.
`zxsht lint --fix FILE` can migrate legacy enum and block headers, checked
`record.require` calls and removed membership methods in imported files.
It reparses proposed edits in memory, preserves the import graph and checks
the entry and its dependencies before writing. A failed check leaves all
files in that graph unchanged. Each changed file is replaced atomically
after checking that its contents still match the input. A write failure
can leave earlier files updated. Run the command again after migrations
to apply ordinary lint fixes to the checked source. Scoped
`--only check.bool-statement,check.ignored-result --fix` applies the selected
checker edits to the named files. A selected fix can leave unrelated
diagnostics in place. The edited script is checked again before writing.
A new checker error rejects the edit, including a new effect requirement
in a caller. Removing redundant parentheses can expose another pair.
Lint checks shared imports once using each module's own settings.
When `--only` selects exclusively from
`lint.prefer-implicit-message`, `lint.positional-error-arguments` and
`lint.public-result-error`, lint follows imports and `--fix` can edit
the imported files. `zxsht lint FILE...` and
`--only lint.dead-code` end with the same timing line as `zxsht check`.
`zxsht lint --only lint.dead-code FILE...` also reports unreachable statements:
one finding for each statement sequence, at its first statement after one that
cannot complete, including a `match` whose arms all exit. It exits 1 when it reports a warning and 2 when preparation rejects a file.
`zxsht fmt [--check] [FILE...]` writes the layout of XSH's own formatter, from
the source text and not from the checked program. It leaves a file alone when
the file does not pass `zxsht check`, or when the new text is not the same
program, would not pass the check or would change again when formatted.
`--check` lists files that need formatting. Formatting discovers scripts
under directories and applies their nearest `[format]` settings.

`zxsht help` and `zxsht grammar` use the command reference and grammar emitted
by Rust XSH at `2c92eebef`. `zxsht highlight` uses the Zig lexer and emits JSON
Lines. `zxsht grep` compares supported expression patterns against parsed
source. `zxsht ast SCRIPT` reports parse errors or lists top-level declarations
with byte ranges and source excerpts. Filtered and JSON queries remain unsupported.

`zxsht trace FILE` runs the prepared script and reports preparation errors
with exit 2. In the default text format a checker error includes the empty
trace summary. Raw text and JSONL traces record signal receipt, hook entry
and exit, escalation and forwarding for registered hooks.
For a fused pipeline, the compiler records each stage's instruction range,
callback boundaries and producer in `ir.Program.trace_stages`. The verifier
checks those ranges against their containing function, slot types and
stream operations. Traces show the individual stages even when they share
a loop. A short-circuiting consumer closes the active producer. A failing
callback reports its input index and a producer error retains its detail.

`Regex.captures` returns the full match followed by its capture groups, with
empty strings for unmatched groups and an empty list for no match. Captures
and replacements use `libs/regex`. Dot and bracket classes match Unicode
scalar values, including negated classes and ranges such as
`[\x{300}-\x{36f}]`. A pattern with a backreference
or a group inside a look-around is matched by backtracking under the same step
limit as XSH; a search that exceeds it stops the script with `regex-match`.

| Exit status | Meaning |
| --- | --- |
| 0–255 | the script finished; a final top-level `Int` or `exit N` chooses it |
| 2 | the script was rejected before any of it ran, or could not be read |
| 3 | a runtime failure, reported with XSH's traceback |
| 70 | internal error: lowering produced IR the verifier refused |

## Pipeline

Each stage accepts the whole program before the next starts, so a program
with an error anywhere has no effects at all.

1. `parser.zig` builds the arena program. Command arguments (`print`,
   `eprint`, `run`) are scanned as words, not tokens. A trailing `?` after
   `$name.method()` applies to the command. Use `${name.method()?}` to
   propagate failure within the argument. Statement-level
   recovery reports every syntax error.
2. `check.zig` decides names, types, purity and grouping. It publishes
   facts keyed by expression id and does not mutate the tree.
3. `lower.zig` builds indexed IR (`ir.zig`) from those facts alone:
   fixed-size instruction rows over typed slots, with side pools for
   constants, operand lists, spans and assertions.
4. `verify.zig` authenticates the IR independently of the checker: operand
   ranges, slot types, call signatures, jump targets, terminators, purity,
   and a must-initialize dataflow pass so no slot is read before it is
   written on any path.
5. `eval.zig` runs only verified IR. It decodes without re-checking and
   keeps frames on one value stack, with XSH's limit of 100,000 open calls.

## Values

Each slot holds a tagged value, so ownership follows the value rather than
its static type, and `null` is a value of its own; an optional is not a
wrapper. The program (IR, source, string pool) lives as long as the script. Runtime
strings, lists, and constructed or propagated failures are reference-counted on the host allocator and released
when the last slot holding them is overwritten, when their frame returns,
and when the run ends, however it ends. List append copies a shared list;
field and index assignments produce updated values and preserve aliases.
On `list-append-scaling.xsh` at the target, allocation traffic is about 207
bytes per appended item (26,844, 217,551 and 1,700,783 bytes for 128, 1,024
and 8,192 items) and nothing is live at the end.

## Supported subset

- Modules: `use a.b [as alias]` resolved beside the importing file, through
  `XSH_MODULE_PATH` and through the entry's project module roots, as one
  program checked before anything runs. Lookup skips the importing path
  itself, so a script can share its name with a project module.
  `export` on callables and
  bindings, reached as `alias.f(...)` and `alias.name`; imported modules'
  top levels run first, imports before importers. An exporting module needs
  its `##!` and `##` doc comments, its top level may only declare, and a
  cycle is rejected. Standard modules need no `use`.
  A binding such as `let api: Api = imported` can check a static module
  against a `module` contract with explicitly typed functions and values.
  Calls through the binding use the implementation's defaults, and fields
  read the listed value exports. A second binding can narrow those visible
  exports.
  An `exact module` contract checks extra callable and value exports and ignores
  exported types. Rebinding an exact contract requires an exact source contract.
  `let api = module.load(path)?.require(Api)?` loads and verifies the file
  and its imports as a separate program. Loaded modules see the entry script's
  arguments as `List[Str]` or `List[Bytes]`, including across nested loads.
  The load and contract check each
  return a Result that can be stored and inspected separately. A failed
  contract check reports a schema error; a pattern such as
  `Err(is MismatchedExport)` selects the corresponding failure facet.
  A handle keeps that version alive.
  Reloading after an imported file changes picks up the new version.
  Loaded functions and procedures accept up to eight `Str`, `Int`, `Bool`,
  `Path`, `List[Int]` or `Any` parameters. Supported returns include `Str`,
  `Int`, `Bool`, `List[Int]` and a `Result` containing `Str`, `Path`, `Int`,
  `Unit` or `List[Str]`. A procedure's declared effects must match any
  explicit contract and the caller must allow them.
  A top-level `Any` parameter on either side can match a
  concrete parameter. The caller checks widened arguments against the
  implementation before dispatch. An invalid argument fails the call
  without entering the export. Return types and nested parameter types
  still have to match. Inspecting a contract with a record or callable
  parameter does not enable passing those values across a loaded module
  boundary.
  Calls accept positional or named arguments and evaluate them in source
  order. Parameter names and default presence must match the contract. An
  omitted argument uses the export's default in the loaded module's scope.
  Value exports can have type `Int`, `Str`, `Bool` or `Path`, including their
  nullable forms. A field or constant-string index reads the declared value.
  `get(key)` returns a Result, with a missing-field error when an optional
  export is absent. A loaded handle can be passed to a fixed `pure` or
  `proc` parameter annotated with the same named value-only contract.
  A directly propagated constant-key lookup such as `let f = api.get("render")?`
  retains the exported function and its module version. A constant-string
  index can also select a callable, including a function named `get`.
  The built-in `get` returns extra public values through `Result[Any]`.
  Private names produce a missing-field error. An alias can call
  `f(value)`, use `f.call(value: value)`, or pass `f` to `map`. Its
  defaults still come from that module after a reload.
  Stored load and contract Results can propagate inside a recovery block.
  Deferred cleanup can inspect a failed load. Propagating that load from
  cleanup, loading in a pure function or default, and passing argument
  spreads to a dynamic module call remain unsupported.
- Native tests: `test NAME [effects] { |ctx| ... }`, run only by
  `zxsht test`; `ctx.name`, `test.skip(message)`, `test.fail(message)`,
  `test.eq(left, right, message:)`, `test.ne(left, right, message:)`,
  `test.error_kind(value, kind, message:)`,
  `test.run_script(ctx, source, args:, env:, stdin:, name:)`,
  `test.run_xsh(ctx, source, script_args:, env:, stdin:, name:)` and
  `test.expect(ctx, source, status:, stderr:, stdout:, args:, env:, stdin:, name:)`.
  Equality and inequality assertions evaluate their operands in source order.
  A failed comparison produces `AssertionError.Failed`. Membership in an
  empty list evaluates the left operand once, including any error it raises.
  The `args:` lists for `test.run_script` and `test.expect` can contain Str and Path
  values. Both pass each argument as a single word, preserving Path bytes.
  They write the source to the test's temporary root and run it with the
  `zxsh` beside `zxsht`, with `--` between the script and its arguments. Relative paths resolve from the runner's working
  directory. The result contains the child's status, stdout and stderr. When a nested script exits
  with only `zxsh.unsupported` diagnostics and no stdout, the enclosing test
  fails with those diagnostics instead of treating the refusal as a script
  result. Nonempty `xsh_args` and Path-valued script arguments are refused. `test.temp_path(ctx, name:)`,
  `test.temp_dir(ctx, name:)?` and `test.temp_file(ctx, name:, contents:)?`
  provide paths and resources in that root, with optional names and bytes.
- Strings: `"""..."""`, `r"..."` and `r"""..."""`, with block layout.
  `Str.parse_int()` and `Str.parse_uint()` return `Result[Int]` values that
  can be stored, matched, forwarded or propagated. `parse_uint()` accepts
  unsigned decimal text within the `Int` range. A string cast with `as UInt`
  uses the same parser and produces a `UInt` value. `Str.byte_slice(offset,
  length:)` takes UTF-8 byte offsets and checks both boundaries. Omitting
  `length` takes the remainder of the string.
- Paths support `p"..."`, interpolated `fp"..."`, `Path(text)`, bytewise equality
  and display, `.bytes()`, `.name()`, `.parent()`, `.normalize()`, `.exists()?`,
  `.is_dir()?`, `.read_text()?`, `.write()`, `.write(data, mode:)`, `.write_atomic()` and
  `.mkdir()`. A direct `.exists()` or `.is_dir()` condition in `if` or
  `while` propagates a filesystem failure. A statement `match` can handle
  `.read_text()` directly. File errors include the path and available
  `errno`. Invalid UTF-8 reports the byte offset.
  `.dirname()` removes the last component without normalizing earlier
  components. `.ext_or(fallback)` on a Path or RelPath returns the extension
  or the fallback string. An extension passed to `.with_ext()` cannot
  contain a slash or NUL. Width formatting in an interpolated path counts
  display characters and keeps the original path bytes. Command arguments
  also preserve those bytes.
  `.strip_prefix(base)` returns a `Result[RelPath]` and preserves the suffix's
  lexical components. A suffix that climbs above the prefix yields an error.
  A print operand can call a method using `$name.method(...)`.
  `Path.write` accepts permission bits from `0` through `0o7777` and
  applies the exact mode before truncating an existing file. A mode outside
  that range fails without changing the file. Native test contexts expose
  `file` and `temp_root` as paths.
- Filesystem resources: `fs.open_root(path)` and `fs.tempdir()` return
  `FsRoot` handles, and `fs.lock(path, shared:, nonblocking:)` returns an
  `FsLock`. Locks can target files or existing directories. A final symlink
  is refused even with a trailing slash.
  A `with` scope acquires bindings in order and releases them in
  reverse order after the body defers. A release failure becomes the scope's
  error after normal completion. On early exit, it is printed as a cleanup
  error and the original control transfer continues.
  Root-relative operations include `chmod`, `remove`, `rename`, `stat`,
  `write_atomic`, `children` and `filesystem_stats`. `read_regular` checks
  the opened descriptor and returns its metadata with the bounded bytes.
  `write_atomic` replaces a symlink itself by default. With
  `replace: "regular_or_absent"` it checks the destination without following
  links before renaming. Concurrent writers can change the entry between
  the check and rename. Rooted `write_atomic` syncs the file before replacement
  and its parent directory afterward. It and both forms of `fsync` accept
  `durability: .Barrier` or `.Full` (default), as does `Path.write_atomic`.
  Linux uses `fsync` for both.
  macOS uses `F_BARRIERFSYNC` and `F_FULLFSYNC` respectively.
- SQLite: `sqlite.open(path)` and `sqlite.memory()` return shared database
  handles. `with name = handle { ... }` closes the handle on scope exit,
  including early return and failure; aliases observe the same close state.
  `execute`, `query`, `begin(mode:)`, `commit`, `rollback` and `close` cover
  the settings example. Connections enable foreign keys and wait up to five
  seconds for a lock. Query rows are owned and limited to one million cells
  and 16 MiB of column names, text and blob data. Unfinished transactions roll
  back when the handle closes. The vendored SQLite build lacks Rust XSH's FTS3,
  FTS5, RTree, `dbstat`, `soundex` and `sqlite_stat4`; it rejects double-quoted
  string literals and treats blobs differently under `LIKE`.
- Atomic replacement: `atomically replace DEST as NAME { BODY }` binds a
  fresh sibling path for the body. A successful body publishes it by rename
  after its defers run. Leaving the body early discards the sibling and
  preserves the destination.
- Archive creation: `archive.create(dest, root, entries, format, compression:,
  level:, collision:)` writes the named entries under `root` (`p"."` is
  every child) as a TAR with the Rust `tar` crate's GNU headers (zero times
  and owners) or a newc CPIO with the host's owners and times. It walks
  without following symlinks, orders directory children by bytes, refuses a
  symlink in a file's path, leaves the destination out of its own archive,
  and publishes a temporary file beside `dest` by rename; `.Refuse` fails
  with `Collision` when `dest` exists. Failures are `ArchiveError` variants
  with Rust's messages. Compression may be explicit or selected by suffix.
  Level-six gzip uses one final data block for archives up to 65,535 bytes.
  Larger archives use the streaming encoder. Compressed bytes can still
  vary with the encoder and input.
- Linux TCP listeners bind numeric IPv4 or IPv6 addresses. Accepted sockets
  support receive, send and a TLS 1.3 server handshake with an unencrypted
  PEM key and certificate chain. Scope cleanup closes the socket and attempts
  a nonblocking TLS close notification. Hostname binds remain unsupported.
- HTTPS requests offer TLS 1.3 and TLS 1.2 in one handshake. Explicit PEM
  anchors from `ca_certificate` or `SSL_CERT_FILE` authenticate an issuer
  by subject and signature, including a self-signed end entity. Intermediate
  certificates still need CA authorization. The client checks
  `/etc/laputa/trust-policy` before HTTPS requests, including pooled requests,
  and applies SPKI blocks during verification. Installing a policy disables
  the `tls_verify: false` opt-out. Recreate the client after a policy or
  configured root bundle change.
- Archive extraction: `archive.extract(source, dest, format, compression:,
  members:, strip_components:, collision:, links:, special:, modes:,
  ownership:, max_output:, max_entry:, max_entries:)` reads a TAR or CPIO
  from a path or Bytes, plain or behind gzip, bzip2, xz, lzma or zstd, or a
  ZIP from a path or Bytes. Entries are staged in a private
  `.xsh-archive-*` directory, every parent opened without following a
  symlink, and published only after the archive, its checksums and its
  outer decoder have been read to their ends: a new destination by one
  no-replace rename, an existing one by a conflict check and per-entry
  merge. A failure removes the stage and any parent directories it created.
  Parallel workers accept Bytes and regular files. They open paths in
  nonblocking mode and check the opened descriptor, so a FIFO without a
  writer cannot stall the stage. Extraction polls for cancellation during
  decoding, before publication and between merge entries. A merge that
  stops, canceled or failed, puts back what it changed in the existing
  destination.
  Allocation failure triggers best-effort cleanup without allocating
  diagnostics.
  The outer decoder runs over the whole compressed input before the TAR or
  CPIO reader sees it; the reader sees the decoded bytes and then the
  decoder's failure, as it would reading a stream. `archive.list` uses the
  same decoding. A `Stream[Bytes]` source is not supported yet.
- Statements: `let`, `var`, `const`, the discard `let _ =`, assignment and
  `+= -= *= /= %=`, `if`/`else if`/`else`, `loop`, `while`, `for NAME in args`,
  `break`, `continue`, `guard ... else`, `return`, `assert` (with an
  optional message), `exit`, and top-level `pure` and `proc` declarations
  with an optional return type. Their parameters can omit annotations
  where the inference rules below apply. A `return` or `fail` can use a
  trailing `when` or `unless` condition. A stream `yield` accepts both
  modifiers and skips evaluating its value when the condition excludes it.
  A `break` or `continue` can use `when`. A constant-true loop contributes a
  Unit completion when its body contains a `break` for that loop.
  `Str += Str` appends text to the target.
  An `and` or `or` assertion can mix Boolean values with comparisons and
  report the comparison that failed. An `and` chain stops at its first
  false operand and reports each skipped right operand.
  A `for` loop over Str yields Unicode scalars as Str; Bytes yields Int
  octets. Each loop retains its original source across reassignment. A
  Result-wrapped Str, Bytes or List source propagates its failure before
  iteration.
  A `for` loop can consume `range(end)` or `range(start, end)` directly.
  The loop captures the bounds once and steps toward the exclusive end.
  It enforces XSH's size limit before the first iteration.
  A `for` loop can pull items from a stream call with fixed positional
  arguments, evaluated once before iteration. An immutable entry or proc
  local can also bind that cursor for iteration. Entry cursors cannot be
  captured by a callable. A proc can also reassign a mutable local to a
  compatible producer or stream parameter. Pulling a potentially fallible
  cursor requires the error effect. Reassignment in loops and replacement
  of a potentially fallible cursor with another producer are unsupported.
  An imported `export stream` can supply `collect()` with fixed positional
  arguments.
  Each pull resumes the producer, and `producer() |> collect()` pulls to
  completion. Producers can delegate to a list, including one unwrapped
  from a typed Result, or to a direct `yield @child()`.
  `yield @path.lines()?` opens the file at the call and reads UTF-8 lines on
  demand, stripping LF and CRLF endings. Breaking, returning, or failing
  closes the cursor and runs active defers, with a delegated child closing
  before its parent.
  A private `proc` or `stream` can receive a local cursor through a fixed
  `Stream[T]` parameter. A `for` loop or `yield @source` on that parameter
  requires the `error` effect. A wrapper shares the cursor with its caller.
  Closing the wrapper after a pull also closes a producer it reads and a
  child process it delegates to; any other stream keeps its place.
  A bound cursor can feed `collect()` to drain its remaining items.
  A saved `fs.children(...)` or `fs.dirs(...)` listing starts from its first
  entry each time it is read. The other host streams are live: a second read
  continues where the first stopped, and one that was left early, or read by a
  `|>` stage, fails with `stream-canceled`. Reading on after a folder walk or
  archive listing itself failed is unsupported.
  An inferred parameter of a pure function accepts a direct stream call
  from an entry or proc caller, and the function can return the cursor to
  that caller.
  A proc can return `Result[Stream[T]]`, typed or not, by ending in
  `Ok(producer(...))` or in a call to another proc with the same return type.
  An immutable alias of a stream declaration (`let create = producer`) can
  stand in for the producer in these calls. A caller iterates the call directly, or binds the
  cursor with `let cursor = call()?` in an entry or proc. An immutable entry
  `let` annotated with `Result[Stream[T]]`, or with nested Result layers,
  can hold `Ok(producer(...))` (`Ok(Ok(producer()))` for two layers) and pass it to a
  proc parameter of that type or to an inferred parameter that a `|> collect`
  consumes. A producer opens when `Ok` is evaluated and runs only when it is
  pulled. Recursive delegation, a Result-wrapped cursor stored anywhere else,
  and cursors in other aggregate values are unsupported.
  `source |> collect` accepts a List, Set, Stream, or a Result around one of
  these, including a parameter whose type the callers supply. A Result source
  peels one layer; a failed Result stops the program with its failure where a
  pure function returns no Result. Nested Result layers are rejected with
  `check.stream-input`. A generic caller that passes Map, Str, Bytes or Any
  is rejected.
  A list loop can bind record fields with `for {name, size: bytes} in entries`.
  Nested patterns and discards use the same syntax as record bindings.
  Assignment targets may be record fields, list indexes and map keys
  rooted in a `var`, including nested paths. List indexes must be nonnegative
  and in range. A map assignment inserts or replaces the value at the key
  while existing snapshots retain the earlier value.
  A literal or comprehension building a map with `UInt` keys checks a
  signed key before evaluating the value. A negative key fails the schema
  check. A procedure with inferred Result completion or a declared
  `error` effect can propagate that failure. A caller's `try` cannot
  recover it through a plain procedure that lacks the effect.
- Expressions include `Int`, `Bool`, `Str` and `Bytes` literals.
  `b"..."` and `b"""..."""` accept byte escapes including `\xHH`.
  Triple quotes preserve line breaks and indentation. Unicode escapes
  `\u{...}` require a text literal. Use `in` and `not in` on strings, lists
  and maps. Other expressions include `f"..."` display strings, names,
  calls and `if` expressions. Operators include prefix `!` and `-`, arithmetic
  `+ - * / %` with checked overflow and truncating division, ordering,
  equality and short-circuit `and`/`or`. An `if` statement whose branches
  all end in a value is a value at the tail of a body. A callable with a
  declared Result return can end in an `if` whose branches supply either
  the success value or a Result of the declared type.
  A `UInt` can fill an `Int?` position directly. `bit_and`, `bit_or` and
  `clear_bits` accept `Int` and `UInt` operands. Negative operands fail
  with `integer-bitset`, including in pure functions.
  `Str.close_matches(candidates, limit:, cutoff:)` ranks candidates as Python's
  `difflib.get_close_matches` does.
  `Str.replace(from, with: replacement)` replaces non-overlapping matches; an
  empty pattern inserts the replacement at Unicode scalar boundaries.
  `Str.percent_decode(plus_as_space: true)` converts plus signs to spaces
  before decoding percent escapes. The default preserves plus signs.
  Malformed escapes stay literal. Invalid decoded UTF-8 produces a failure
  with a byte offset in the decoded data.
  `Str.count_chars()` counts Unicode scalar values. `Str.upper()` applies
  full Unicode uppercase mappings, including expansions.
  `Str.nfc()` and `Str.nfd()` normalize canonically. `Str.nfkc()` and
  `Str.nfkd()` include compatibility mappings. `Str.remove_combining()`
  removes scalars with nonzero canonical combining class. It leaves
  precomposed accents intact unless the caller decomposes them first.
  `Str.split(separator, maxsplit)` accepts one or two positional arguments;
  an empty separator splits at Unicode scalar boundaries.
  `collect { ... }` runs its block once and returns a list. `yield value`
  appends one item and `yield @list` appends the items in order. Each yield
  belongs to the nearest enclosing collect block. When the yield operand is
  an inferred parameter, the call must supply a storable item for `yield value`
  or a List for `yield @values`. A block with no yields
  needs a contextual list type, including through value branches. A leading
  empty list splice takes its item type from a later yield.
- Commands: `print` and `eprint` with words built from bare text, quoted
  strings, `$name`, `$call(args)`, `${expr}`, typed arguments `(expr)`,
  `f"..."` and unspaced calls; `run` with the same words, which asserts success.
  `run --timeout=DURATION WORDS` fails with `timeout` at the deadline. In an
  expression, `run.bytes WORDS` (also with `--timeout=`) is the child's
  stdout as `Bytes`, and `run.text WORDS` returns stdout as UTF-8 text.
  Capture fails with `capture-limit` past 16 MiB. `run.status WORDS` and
  plain `run WORDS` in value position return the child's `Status`.
  `run.capture --text WORDS` and `run.capture --bytes WORDS` return
  `{status, stdout, stderr}`. `--accept=[...]` validates exit statuses,
  and `NAME=WORD` sets a value in the child's environment. File redirections
  are `<`, `>`, `>>`, `2>` and `2>>`. A `b"..."` word is a typed `Bytes`
  argument, unsupported in `run` words and redirections. On macOS, `--cpumax=` checks
  that its value is positive. On Linux, it applies a cgroup v2 CPU quota.
  `run.stream --text WORDS`, with an optional trailing `?`, is a
  `Stream[Str]` of the child's stdout lines, read as each line is pulled.
  The `--bytes` form yields stdout chunks as `Bytes`. Both forms accept
  `--timeout=Duration`, child environment overlays and the redirections above. A
  line ends at `\n`, one `\r` before it is dropped, and a final unterminated
  line is still a row. A nonzero exit or signal fails on the pull after the
  last row, a line that is not UTF-8 fails with `invalid-utf8`, and more
  than 16 MiB of stdout fails with `capture-limit`. A file the
  kernel refuses to execute, such as a script without `#!`, fails with
  `exec-format` and is never run through `/bin/sh`.
- Context scopes: `cd (path) { ... }` changes the working directory for the
  body, and `env (overlay) { ... }` applies environment overrides. Both
  contexts apply to children launched within the body and are restored on
  exit. Environment overrides accept strings, paths, path lists and scalar
  values. `env.path_list(name)` reads a named variable as paths, preserving
  empty entries and path bytes; an unset or invalid name returns an error.
  `tempdir name { ... }` owns a temporary directory and removes it
  after the body defers run. In a value position, including a callable
  tail, `with`, `cd`, `env`, and `tempdir` produce a `Result` whose
  success value comes from the body. A trailing `?` unwraps that result.
  An early `return` exits the enclosing callable and leaves the scope
  with no inferred success type when the body always exits.
- Types: `Int`, `Bool`, `Str`, `Path`, `Unit`, `List[T]` of value types, nested,
  and `T?`. A `Unit` value can be bound, passed, returned, compared, held
  in a list, `Unit?` or `Ok`, and read as `Any`; a record field, map value,
  set item, stream item or enum payload of `Unit` is refused. As in XSH, a
  bare name statement outside a block tail is a proc command, so a bare
  `Unit` binding there reports `check.unresolved-proc-command`.
  The checker interns closed types in the indexed program and
  keeps open inference types separately. Types may nest up to 256 levels;
  deeper types are refused before lowering. The verifier checks the closed table.
  Enum construction refuses payload paths deeper than 256 runtime frames
  across declarations, counting the tag and its payload storage separately.
  It also refuses more than 1,000,000 expanded items. A shared child counts
  once per occurrence because equality and worker copies visit each occurrence.
- Lists: literals (an empty one takes its type from a declaration or a
  sibling list item, including through nested lists and record fields),
  `+`, `+=`, `==`, `xs[i]` with negative indexes from
  the end, `for`, `.len()`, `.is_empty()` and `.get(index)?`. An inferred
  list can use the narrower of two compatible concrete record shapes as its
  item type. Wider values keep their extra fields, including nested fields.
  On a typed list, `.push(item)` returns a new list with the item appended. A string
  list's `.join()` concatenates its items. Supply a positional separator
  or use `separator:` to put text between items. Lists are values: changing
  one never changes an alias of it. Slices `value[start..end]` accept List,
  Str and Bytes. Either bound may be omitted. Negative bounds count from
  the end and both bounds clamp. Str offsets count Unicode scalars and
  Bytes offsets count bytes.
  `bytes_value as Str` validates UTF-8 and reports the first invalid byte
  offset on failure. A `try` block can recover that error.
  A nonempty list literal can initialize a `NonEmpty[T]` binding. Such a
  binding can supply a `List[T]` parameter. Slicing it produces an ordinary
  list because the selected range can be empty. NonEmpty literal splices,
  UInt literal elements, type patterns and compound assignment remain open.
- Records: anonymous `{name: value, ...}` literals, field access (also
  `$name.field` in command words) and `==` between records of one shape.
  A typed binding can narrow an existing wider record while retaining hidden fields for
  checked dynamic lookup. Declared record types supply field types to literals.
  Fields are evaluated
  in source order and stored sorted by name. An `Int` may fill a `UInt` or
  `UInt?` field, including in nested records; a negative value fails at the
  typed boundary. A `List[Int]` variable is not a `List[UInt]` field.
  Destructuring can bind or discard fields. Spreading a record into a
  literal copies its fields. An update such as `{...config, build.jobs: 8}`
  snapshots the base and evaluates replacements in source order. Dotted
  paths must select existing fields and must be disjoint. Quote labels
  containing punctuation, as in `{"build.jobs": 7}`. A `Record` parameter
  accepts any record shape. Dot access and string indexing on that
  parameter produce `Any` and raise `missing-field` for an absent field.
  Use `.require(Schema)` to check an erased record against the fields in a
  concrete schema. A scalar expectation can supply the target for
  `value.require()?` in a typed binding or value branch. A `Result[T]` binding
  can supply the schema for `value.require()`. An explicit schema can name a
  union of scalar types. The Result from `.require(Schema)` can be stored,
  matched or propagated with `?`. Nested records, lists and optional fields
  are checked. Collection type patterns inspect the stored elements.
  Wire-enum conversion is available through `.require(Schema)`.
  `require_exact` reports the path of an unexpected field.
  `require_stripped` returns a copy containing only the schema fields,
  including in nested records. Fields typed `Any` keep their original value.
  A string key with `in` or `not in` tests whether the record has that field.
  On a checked record, a constant string key for a known field preserves
  its declared type through indexing and `.get(key)`. The method returns
  `Result[T]` for that field or `Result[Any]` for dynamic lookup.
  `row?.get(key)` skips evaluation of the key when an optional record
  binding or call result is null. A Result receiver propagates its failure
  before the lookup.
  `Map[T]` denotes a map with string keys and values of type `T`.
  `.len()` counts its entries. In a generic callable, a map lookup with
  `.get(key)` uses the key and value types of the concrete receiver. An
  empty `{}` can initialize a declared map type. After a bracketed key, an identifier label supplies a
  string key.
- Types: `type Name = T` and `export type`, hoisted, with record schemas
  `{field: T = default}`, aliases and module-qualified `alias.Name`;
  schemas are structural. Constructors take positional arguments in field
  order (refused where one value could fill two of them), then named ones
  and puns, with constant defaults. A default may compute with literals and
  with constants declared before it. A default can name an enum variant
  without a payload when its module, or one that module uses, declares a
  `const`, the rule XSH applies.
  A constant list can spread other constant lists. Enums support bare or target-typed
  variants, positional payloads and string-backed nominal variants.
  Display of string-backed variants and named payload arguments remain open.
  Record templates such as `type Box[T] = {value: T}`
  accept concrete type applications and concrete aliases for constructors.
  A generic alias can specialize another template, including a list of
  its own type parameter. Field types resolve in the declaring module.
  A field default must work for every specialization. For example,
  `List[T] = []` qualifies and `List[T] = [1]` fails at the declaration.
  A constructor can infer type arguments from its supplied fields or a
  declared destination type, including an annotated parameter default.
  A constant constructor can use other constants and their fields.
  At the pin, a forward reference inside a constructor to another
  inferred generic constructor can fail with a request for an empty
  container annotation. Declare the referenced constant first or give
  it a concrete type. Unanchored parameters require an explicit
  specialization. Nested template applications are limited to 64 levels.
  A `T?` field whose type argument is optional stays nested: `Box[Int?]`
  has an `Int??` field, as in XSH.
  Validated types are not implemented. Concrete callable contracts support
  named values and homogeneous lists; an indexed callable uses the checked
  signature and evaluates its receiver before its arguments.
- Calls: a private pure function with an inferred signature can be called
  before its declaration when its body uses values already in scope.
  A private pure function or proc can infer the element type of a final
  `...items` parameter from positional arguments at each call.
  Named arguments, puns and parameter defaults use supported
  expressions for user callables. Supplied arguments evaluate once in source
  order, then omitted defaults evaluate in parameter order. In a call to
  a nongeneric function with fixed parameters, `build(...options)` takes
  named arguments from the visible fields of a typed record. A generic
  callee also accepts the spread of a record whose fields are inferred,
  and each field unifies with its parameter. An immutable
  function alias also accepts `.call(...options)`. A private proc
  parameter can infer its concrete type from its default. The proc's effect
  clause also applies to the default expression. An inferred Unit default
  occupies its parameter slot. In a private callable with an explicit,
  concrete result type, a return inside a supported default expression
  runs its local cleanup and completes the call. Deep chains of closed
  pure zero-argument calls evaluate defaults on interpreter frames.
  When pure functions call each other in their defaults, a declared scalar
  parameter type can settle the cycle. Supplying a value at a call site
  does not settle an otherwise untyped cycle of direct default calls.
  A stream with a declared item type can participate in a default cycle
  through `first()`. Supplying the stream argument skips that default.
  Inferred stream item types and compound expressions in ungrounded
  recursive defaults remain unsupported.
  For a recursive default cycle with one literal body, the pin can reject
  the declarations with the internal diagnostic `Build(RecoveryType)`.
  Annotating the first parameter in the two-function example settles it.
  [XSH issue 51](https://github.com/laputa-systems/xsh/issues/51) records the example.
  A final typed rest
  parameter collects trailing positional arguments. Fixed arguments can be
  supplied by name or use defaults. A parameter of type `Pure` can hold
  a checked pure function with fixed positional parameters. Calling the
  handle with `.call(...)` checks the selected function's arity and argument
  types, evaluates its omitted defaults, and returns `Any`. Use
  `.require(Int)?`, for example, to recover a checked result.
  The implicit `main` entry supports
  `List[Str]` rest arguments and a sole `List[Bytes]` rest parameter for raw
  script arguments.
- Unions: `Union[...]` of two or more members, in
  written order (unions with the same members are interchangeable), and
  `value is T` tests, which narrow to the member where they pass and to the
  remaining members where they fail. A value `if` whose result is a
  union checks each branch against the union. SQLite query cells use an optional union
  of `Int`, `Float`, `Str` and `Bytes`. A union can include one nominal
  record alongside scalars. Type patterns can bind the selected member
  in an exhaustive match. Lists and structural records remain unsupported.
- Optionals: `null`, `T?`, `??` (lazy, right-associative), and narrowing as
  SPEC 5.4 states it: `x != null` and `x == null` combined with `!`, `and`
  and `or` narrow in `if`, `else if`, `else`, value `if`, `while`, after
  `guard` and `assert`, and after an `if` whose other branch leaves.
  Assigning a binding ends its facts; calling a proc ends facts about
  global `var`s, and a loop ends the facts its body could end.
  An immutable Boolean can carry a non-null field proof into a later
  top-level statement.
- Process replacement: `unix.exec(command)` inherits the scoped environment, applies command overrides and uses the target as argv[0].
  `unix.exec_env(command, environment, argv0:, block_signals:)`
  uses a `Map[Str, Str]` or `Map[Str, Bytes]` to replace the entire environment.
  It resolves bare commands through the replacement `PATH`, applies the
  command's working directory and redirections, and replaces the process
  image. The optional `argv0` overrides the first argument and
  `block_signals` sets which signals are blocked in the new image.
  Validation, executable lookup and OS failures return an `Err`.
- `unix.poll_fds` waits for up to 64 distinct descriptors and returns ready entries in request order. Omitting the timeout waits indefinitely.
- Descriptor I/O: `unix.dup_fd` flushes buffered standard output or error
  before replacing the target descriptor. `unix.poll_fd` returns readiness,
  hangup, error and invalid-descriptor events and accepts a timeout in
  milliseconds. `io.flush_stderr` makes buffered output visible before the
  next read or wait. `unix.isatty` reports false for invalid descriptors.
  Descriptor reads, writes and seeks report a bad descriptor for any standard
  descriptor that was absent at startup and has not been replaced.
- `unix.signal_setup` installs one capture per process. `unix.take_signals` drains distinct pending names in registration order. Entry-script hooks and capture are mutually exclusive.
- `unix.spawn_process_group` returns a detached child and an optional notification descriptor. Close it with `unix.notify_close`. The log variants append both output streams to a file or feed a logger in the same group. The caller owns child reaping.
- `unix.kill_process_group(pid, signal)` succeeds if the group has already exited. On permission denial it retries the individual process. Unlike the pinned XSH, both this call and `process.kill_group` reject nonzero signals to group 1 with `pid-range` because the OS treats a target of −1 as a broadcast. Signal-zero probes remain available.
- PID 1 duties: `unix.reap_child_events` reaps every child that has exited, whichever call started it. Waiting for a handle or stream whose child was reaped this way fails with `io`. `unix.pid1_setup` installs the signal handlers and makes the process a subreaper; `unix.wait_pid1_event` waits for a child, a caught signal, a readable wake descriptor or the timeout. `unix.shutdown_process_groups` sends TERM, waits, then sends KILL, and rejects group 1 before it signals any group.
- `unix.spawn_with_tty` starts a session on a terminal device. `unix.notify_ready` drains a notification descriptor without blocking. `unix.kill_all` signals the processes whose command name matches.
- `unix.daemon_start` forwards startup signals to the worker and waits for one byte on `NOTIFY_FD`. It returns null on readiness or the worker status on early exit.
- Terminals: `unix.tty_attrs(fd)` returns the descriptor's termios flag
  words, speeds, control characters and the `echo`, `raw` and `crnl`
  summaries; `unix.tty()` names the terminal on standard input. A
  descriptor that is not a terminal returns the OS error as an `Err`.
  The terminal attribute record is available under the `UnixTtyAttrs` type name.
- Trust: `net.validate_root_bundle(pem)` checks a PEM root bundle with
  `trust.bundle.check` and returns `Err(NetError.TrustStore {message, status})`
  with XSH's message, or kind `net-ca-certificate` when the script names no
  `NetError` pattern. It needs no effect and runs in `par-map` workers.
  `NetError` is recognized only as a match pattern family so far. A proc
  without a return annotation whose last statement is a fallible Unit host
  call, such as this one or `unix.close_fd`, returns that `Result`.
- `Regex.replace(text, with:)` substitutes all nonoverlapping matches with a
  replacement template. `system.long_double_precision()` reports the number
  of significand bits in the host C `long double` type.
- Results: private callables can return `Result[T]` or `Result[T, Error]`.
  A `Result` annotation in a public signature or module contract spells out
  its error type. Calls
  through a static module binding can propagate a result with `?`.
  Callables construct success with
  `Ok` in a Result-returning body, and return a message failure
  with `fail`. A statement-position
  `Result[Unit]` propagates failure; postfix `?` unwraps user-call results,
  and `??` supplies a fallback for a failed Result.
  `error.fail(message)` constructs a failed `Result[Unit]` that can be stored,
  returned, or propagated.
  A `try` block can capture an assertion failure, an explicitly propagated
  Result failure, a failed `Result[Unit]` statement, a called procedure's
  implicit error, or an aggregate producer failure as a Result. It accepts
  local bindings, assignments, assertions, expressions, `if`, `while`, `for`
  and match statements, and nested `try` blocks, with a scalar, Unit or
  Result success value. `break` and `continue` leave the block for their
  loop after running its cleanup. The captured error keeps the error family
  its failures share and is `Error` when they differ. A called procedure
  runs its deferred cleanup before an enclosing `try` captures its
  propagated error. A plain procedure has no Result for an outer caller
  to observe. Its propagated failure reaches the nearest explicit `try`
  or escapes the call chain. Fatal runtime errors still escape the block. A typed
  failure cannot yet join a called procedure whose implicit error is
  inferred later in the file.
  A single-expression `try { proc_call(args)? }` also handles a
  `Result[T, Str]`, with direct positional literal or binding arguments.
  The block handles the call's error effect and retains the string in its
  result.
  A `ctx "label" { ... }` block evaluates its label on entry. An error
  propagated through the block retains its call path and gains the label.
  Nested labels appear from the innermost context outward.
  An error family can declare fieldless variants and variants with named
  scalar fields. A function
  returning `Result[T, Family]` can construct either case, propagate a
  failure of that family with `?`, and return the success value, including
  Unit. An error constructor accepts all fields by name and evaluates
  their arguments in written order. When the expected type identifies the
  error family, `.Bad(code: 9)` constructs the variant directly, including
  inside `Err(.Bad(code: 9))`. A two-arm
  statement match can read the success value or the named error fields.
  A value-producing match accepts an `Ok` arm and an `Err` arm in either
  order. Each arm can bind its payload by name or discard it with `_`.
  The subject is evaluated once, and only the selected arm is evaluated.
  A plain success value can join a Result-valued arm when the enclosing
  return type supplies the Result contract.
  A nominal error passed as `Error` retains its message, optional errno
  and family identity through propagation and facet matching.
  A `Result[T, Str]` has a string failure payload. A contextual `Err` or
  `Ok` can construct it in an annotated binding, an argument, or a
  callable completion. Propagation preserves the string, and equality
  compares matching success or failure values.
  An unannotated `Err(null)` or `Err(inner_result)` retains its payload
  for a statement match that binds the failure.
  A proc that propagates only Str failures can infer its success type
  separately for each application.
  `is Ok(_)` and `is Err(_)` test either Result variant without binding its
  payload. An asserted failure can be inspected in a stored ordinary Result.
  For both ordinary and typed Results, a statement match can discard the
  error with `Err(_)` in either arm order and discard a success with `Ok(_)`,
  including a Unit success. The subject runs once.
  `retry [delay, ...] { ... }` evaluates its Duration expressions once in
  source order. A nonempty list requires the `time` effect. Each attempt
  gets its own cleanup scope. Explicit Result propagation and a called
  procedure's implicit error fail the attempt, and exhaustion keeps the final
  error payload. Failures of one error family keep that type; mixed failures
  join as `Error`.
  Selection patterns, backoff, nested retry or try, stream attempts,
  evaluated omitted argument defaults, and control transfers inside attempts
  remain unsupported.
  Empty schedules support one attempt and preserve outer narrowings for
  read-only use. Mutating an outer narrowed place with an empty schedule is
  unsupported because the pinned verifier can reject that combination. [XSH issue 52](https://github.com/laputa-systems/xsh/issues/52)
  A literal-pattern match evaluates its subject once and uses the first
  matching arm. Literal patterns can be joined with `|`, including a `_`
  alternative. An integer match used as a value requires a catch-all arm.
  An incomplete statement match can finish without taking an arm.
  List arms check the length before testing elements or binding captures,
  including a trailing rest binding. A guard runs with the captures in scope.
  A list match can cover every length with an unguarded catch-all or with
  unguarded `[]` and `[head, ..]` arms. List patterns can also bind Result
  payloads with `Ok(name)` and `Err(name)`. The rest of a `NonEmpty[T]` value
  has type `List[T]` and can be empty.
  Record arms and `is` can test literal fields of checked records.
  A record pattern after `is` cannot bind names.
  Alternatives can bind the fields of different error variants, as in
  `RE.B {name: x} | RE.C {title: x}` or `Err(RE.B {name: x}) | Err(Q.Z {who: x})`.
  Each alternative binds the same names with the same types. A line can end
  after `|`. `Ok` and `Err` alternatives that bind nothing can stand in one arm,
  as in `Ok(1) | Err(_)`. A guard on such an arm is refused when it would run
  twice for one value, as with `Ok(1) | Ok(_) if ready()`.
  An Int literal pattern can match a UInt.
  A two-arm Result match expression evaluates its subject once and returns
  the value of its selected arm. Both arms can bind or discard the payload.
  An arm can be another value-producing match or `if`. An arm that is `null`
  makes the value Optional. A Map or List literal in an arm takes the
  expected type, or the type of the arm before it.
  A match expression can name a variant, bind its fields and test named
  fields against Int, Str or Bool literals. A different variant or field
  value takes the `else` arm. `if let Ok(name) = result` binds the success
  value. `if let Err(name) = result` binds the failure in its branch.
  A pattern such as `Err(.Failed {message: detail})` binds the original
  payload field. Context labels decorate the reported error message and
  survive stream suspension until the producer leaves the block.
  `guard let name = value else { ... }` binds an Optional or Result
  payload for the rest of the block. A Result guard can bind the error
  with `else { |failure| ... }`. The failure branch must exit the block.
  For example, `guard let _ = file.write_atomic(text) else { return }`
  discards the successful Unit value and returns on failure. The procedure
  still needs the `fs` effect.
  A single-hole text pattern such as `if let f"{part}" as whole = value`
  binds both names to the matched string, including an empty string. An
  `Any` subject takes the else branch when it holds a different type.
  A pattern guard can produce an expression value when both branches end in
  a value. A `while let` loop evaluates its subject on each iteration and
  exits on the first failed match. Its bindings are local to the loop body.
  `env.int` and `list.get` still require postfix `?`. Pure functions can
  infer Result return types. Private procs with inferred parameters can infer
  Result returns. A propagating `run` contributes a `ProcessError` to a
  private proc's inferred return. A caller can inspect a failed command
  as `Err` after the proc's scopes and deferred actions have exited.
  `try { ... }` and `retry` capture a failed command and infer `ProcessError`
  when commands are the sole source of failure. A command failure inside
  `within` continues through the enclosing Result boundary.
  An unchecked `run.status` reports a nonzero child exit as `Status`.
  `process.run(plan)` returns `Result[Status, ProcessError]`. A rejected
  exit or signal keeps the child's status in the error. The original
  failure kind survives recovery, including when multiple kinds map to
  the same variant. The verifier checks variant names, facets, field
  types and field order before execution.
  `process.parent_pid()` requires the `process` effect and returns
  `Result[Int, Error]` with the host's parent process ID.
- Effect clauses on `proc`, with inference over the call graph: `run`
  needs `process` and `error`, `?` needs `error`, `env.int` needs `env`,
  `io` implies the host effects, and a clause bounds the body and its
  callees.
- A lexical `defer { ... }` runs when its enclosing scope exits. Actions run
  in reverse registration order and read the current bindings. Pending actions run
  across loop control, returns, script exit and language failures. A failed
  action reports a secondary diagnostic when a typed error is already
  propagating. Use `defer cleanup()?` to propagate a Result from the
  deferred call. During delegated stream closure, parent actions still run
  after a child action fails, and the first failure is reported.
- `errdefer { ... }` registers like `defer` but runs only when the scope
  exits with an error: a propagating failure, a language failure, a
  returned `Err` from a Result-returning function, or an explicit nonzero
  `exit`. Returning a nonzero script status normally skips it.
- A `try` block containing a deferred action with a direct `assert` is
  unsupported. XSH can report that cleanup assertion as secondary while
  preserving the failure already being recovered; zxsh does not yet model
  that combination.
- The final top-level `Int` or `UInt` value supplies the exit status.
- Constants: `const` initializers over `Int`, `Bool` and `Str` literals,
  other constants, unary and binary operators. A constant record can hold
  scalar fields, scalar lists and nested records. A field such as
  `defaults.jobs` can initialize another
  constant or supply a parameter default. Constants are prepared during
  checking, so an invalid one (`const bad = 1 / 0`) rejects the script
  before anything runs, and they are visible throughout their scope. A
  call, runtime binding, `f"..."`, `if` or cycle is refused as XSH refuses
  it; a constant form XSH accepts that zxsh does not implement, such as a
  constructor, is unsupported.
- Script order: a function may be called above the bindings it names, but
  XSH requires each of them to be initialized when it is called, whether
  or not the read runs; otherwise the call fails (`runtime.error`, exit 3).
- `proc main` accepts fixed `Str` and `Path` parameters, defaulted optional
  `Str`, `Path`, and `RelPath` parameters, and a final `List[Str]` rest parameter.
  Supplied `RelPath` arguments must be nonempty and relative. Component
  traversal must stay at or below the starting directory. A final top-level
  call such as `main(@args)?` replaces the implicit call.
  Otherwise, `main` runs after the top-level statements and any `Int` it returns
  supplies the exit status. Text arguments must be valid UTF-8. A sole
  `List[Bytes]` rest parameter receives the original argument bytes.
  An explicit call can infer its `proc main` parameters when a top-level
  `exit` ends the script.
- `cli.parse`, `cli.applet`, `cli.parse_full` and `cli.commands` read option
  and command descriptors. A constant descriptor types the result and is
  rejected with `check.cli-descriptor` when it is invalid. Any other
  descriptor yields an open `Record` and is validated at run time. In the
  default mode, a `?` that carries a usage or help failure out of the script
  prints it and exits `2` or `0`.
  A top-level `gnu` record on the three parsers selects GNU option scanning.
  It accepts clustered short options and unambiguous long prefixes. Options
  may follow operands until `--`, unless `permute: false` or the presence of
  `POSIXLY_CORRECT` ends scanning at the first operand. A declared stop
  option returns immediately, before assigning operands. GNU usage errors
  print the program name and help hint to stderr and exit with `gnu.status`
  (default `1`). Clearing a repeated value option with no explicit default
  sets its field to `null`. A cleared repeated flag holds `false`.
  List methods such as `.len()` resolve on the
  declared option and report a runtime type error when called on a cleared
  field. The `exists`, `file` and `dir` constraints, `cli.usage` and
  `cli.tokens` are unsupported.
- `cli main` accepts `Str`, `Path`, `Int`, `UInt` and `Bool` parameters and defaulted
  lists of those types as options, and a final rest list of strings or paths.
  A constant `with` record can set the entry's displayed name and help.
  Its `parameters` record can specify argument forms, including short and
  long option names, positional labels and rest arguments. Numeric
  parameters support `min`, including each item of a list option.
  Declare subcommands with paths such as `cli main repo check(...)`.
  Each entry parses its own arguments. Help at the root or at a group
  lists the commands below it. Parsing and help run before top-level
  statements. Omitted defaults run afterward.
  As in XSH, when the last argument is a help word or the script's leading
  comments include `# xsh: selected-cli`, an entry script whose top level
  holds only imports, `cli main` entries, constants and type declarations is
  first prepared as its interface, without entry bodies or imports. Declared
  help it answers is printed without loading the imports. Under
  `# xsh: selected-cli`, the entry the arguments select is prepared with only
  the imports its body names, in their source order.
  Test files cannot declare a CLI entry.

Anything else is refused at check time with `zxsh.unsupported` and exit
status 2. zxsh never guesses at syntax it does not implement: a name that
XSH's registry defines (`src/xsh_names.txt`) or a capitalized constructor is
unsupported, not unresolved.

## Inference

A `pure` function can omit parameter and return types. The checker checks its
body once, joins reachable returns with the tail value, and generalizes free
parameter types. A `null` return joined with `T` gives `T?`. Incompatible
returns report `check.infer-return`. Each concrete call instantiates the
signature, and lowering emits a function for each reachable instantiation.
The evaluator receives only closed types.

The checker unifies open types at non-null typed parameters, typed bindings,
declared returns, `if` value joins, list literals, boolean conditions and
operands, schema fields, and the `Path.name()` and `Path.display()` receivers.
An empty list passed to a generic function can acquire its item type from a
later use of the result, including a read of a nested record field.
At a concrete call, the checker resolves inferred field reads and simple
field assignments against the argument's record layout. Field types carry
through nested projections and calls to other inferred functions. A field
assignment ends null guards on overlapping paths and preserves guards on
sibling fields. Compound list append to an inferred
local preserves the item type and the original list's aliases.
The checker validates equality and ordering, unary negation, addition
with an `Int` operand, and subtraction with a known numeric operand.
An `Int` operand anchors inferred division and remainder. Division
can also preserve a `Duration` or produce an integer ratio of two
durations. A `UInt` binding, field, or return checks the inferred integer
at that boundary. These requirements follow generic calls.
Lookups on a typed map check inferred keys against that map's key type.
An `Int` key for a `UInt` map is checked at the lookup.
Formatting and printing can display an inferred optional payload after a
null guard proves that the value is present. A typed binding can read a
guarded field when the annotation names its payload type. With an `Int` or
`Str` default, inferred `??` validates the argument or field at
specialization and evaluates the default when the value is absent or a
`Result` has failed. When the left operand wraps a `Result`, an `Ok(...)`
fallback takes its error type from that inner `Result`. A present inner
failure remains a value. On an untyped parameter specialized to a `Result`,
an error fallback block binds the call's failure type through `{ |error| ... }`
or `.`, and its value must fit the success type. Fallback blocks on compound
open `Result` types remain unsupported. Independent operators keep their own
input requirements. A nullable local binding or fixed typed parameter can accept
a specialized present, optional, or null input while leaving its source
type available to other uses. A local `var` copied from an inferred argument
can be replaced with a record literal, integer literal, or another argument.
Unrelated immutable initializers can intervene before the replacement.
Specialization checks the arguments before choosing the
local's type. The local keeps the copied argument's optionality and uses the
replacement's field types when the copied argument is `Null`. A fixed nullable
record parameter can supply a narrower storage type. Extra fields stay in the
value and still participate in equality and reduction. Straight-line writes
share one storage type. Numeric writes from `Null` choose signed storage if any write is signed, unless a
fixed `UInt?` parameter requires unsigned storage. Writes to unsigned storage
check the value at assignment. An unsigned fallback checks its default only
when selected. Calls to a `UInt?` parameter validate an inferred `Int` at
the call. Copied lists, maps, and sets keep their element types. Shared
positional parameters can take their type from a nonempty list or a present
value when another argument is an empty list or exact `Null`. A cycle of
copied parameters shares a storage type based on the supplied arguments and
the values written into the cycle. Copied `Result` values preserve their
success and failure types. A fresh `Err` carrying text can take its success
type from another argument to the copied store. A fresh `Ok` can take its
failure type from another argument, including a named error family. When
both arguments are fresh and neither supplies a failure type, the copied
result uses ordinary `Error`.
A value-producing null guard or named presence pattern can copy and
replace a local in its matched arm. An exact `Null` guard subject skips that
arm at specialization. An immutable binding can retain exact `Null`.
When a direct null comparison on a local
binding guards a call, specialization checks its nullable argument on
paths where that binding can be present. An `if let` or `while let`
pattern can extract an optional payload and narrow its subject in the
matched body. A named pattern over an inferred local value resolves
its payload at specialization, with an absent branch for exact `Null`
when the body fixes the payload type. An `if let` expression can initialize
a typed optional local from the matched payload or the absent branch.
An `if` value guarded by `value != null` can initialize a typed optional
or supply an optional return. A conditional that selects the value when
present and `null` otherwise specializes exact `Null` inputs to the absent
branch. A list literal whose items are all `null` has type `List[Null]`.
A typed optional-item list destination can supply the item type to a fresh
literal passed positionally to an inferred call that returns the same type.
The same destination types the list-producing branches of a conditional.
Guarded `?.` record fields and
`?[...]` list indexes evaluate the receiver once. An absent optional
receiver skips the field or index, including evaluation of the index
expression. A failed `Result` propagates at its receiver.
A list of relative paths can be passed to a parameter of type `List[Path]`.
The same widening applies inside nested lists. A list of paths still needs
element validation before use as a list of relative paths.
Inferred `Path` and `RelPath` receivers support `.parent()` and `.normalize()`.
Both methods preserve the receiver type through specialization. A literal in
a `RelPath` context must be nonempty, relative, and stay within its starting
directory when resolving `..` components.
Inferred `.byte_at()` checks for a `Str` or `Bytes` receiver and an
`Int` index. An index outside the receiver produces `null`.
Inferred `.trim()` and `.count_lines()` accept `Str` and `Bytes`
receivers. `.trim()` preserves the receiver type. Using `.byte_len()` on
an inferred local or record field fixes its type to `Str`. A call can fill
that field requirement from a null guard on the same immutable argument
field.
`Str.ends_with` and `Bytes.ends_with` accept a suffix of the receiver type.
`Str.find(needle, start: 0)` returns an optional `Int` byte offset. The
start may point inside a UTF-8 character. An empty needle matches the
start, including the end of the string. Starts outside the byte range
and missing needles return `null`. Calls on an inferred receiver require
a `Str` at specialization.
Direct self-recursion in a pure function with fixed positional parameters
shares one signature while checking the body. Each concrete specialization
then calls itself with that signature. A call specialized on `Null` takes
the failure branch of a presence guard whose binder is used only as
displayed text.
Mutually recursive pure functions with fixed positional parameters infer
their signatures together. Their bodies can use operations whose types
resolve within the recursive component. Each call also checks the displayed
presence binders of its peers. A `.find()` call on a presence binder
constrains its payload to `Str`.
A proc with inferred parameters can return the result of a fixed
positional self-call. Its outer Result preserves an inner typed Result
passed as a value. An ordinary `fail` in an inferred proc can coexist with
an inferred success value. A private proc with an inferred return can end in
a direct proc call and keep the called proc's ordinary or typed `Result`.
An inferred proc can propagate an assertion failure alongside ordinary
errors. A fallible Unit method on a locally opened filesystem root can
also supply the final Result. Recursive calls that supply all positional
arguments can use a declared return type even when parameters have defaults.
A private proc can also infer exact `Null` from a literal or an
unannotated pure call with a literal tail. Records, lists and Results
retain exact `Null` in their inferred value types.
A direct `Err(...)` completion of an inferred proc can convert a
displayable payload to ordinary `Error` when another completion
establishes the success type.
A named error carried by an ordinary `Result` retains its variant and
message. An inferred pure branch can take the success type from its
other branch.
A typed `Result` annotation can supply the success type of a fresh
text `Err` passed through a direct or statically imported generic proc.
A comparison can take that type from its other operand.
Direct calls to an implicit Unit proc can use `?`. Statement
`match` arms can complete with Unit, and a match on an inferred
parameter takes its success and failure types from each call.
A private ground proc can infer a value from a final conditional
whose branches end in literals.
`error.failure(message)` produces an ordinary `Error` value.
`Err(error)` preserves that value in an ordinary `Result`. The argument of
`Err` can be any expression of the failure type, such as a call or a `match`.
A record or list literal assigned to `Any` may hold empty lists at any depth.
An Error exposes its `message` and optional `errno`.
A proc exported from a statically imported module can infer its
parameters and result. Direct calls and immutable aliases specialize it
at its argument types and retain its effects.
Mutually recursive procs with fixed positional parameters infer their
results together and propagate each peer's effects through the component.
A recursive proc call used as a statement constrains its success type
to `Unit` and propagates failure. A value-producing `if let` can infer a
pattern binder from the other branch in a function with a declared
return type.
A `null` literal passed to an open parameter in a direct self-call makes
that parameter nullable. Concrete callers can specialize its payload
independently. Calling `.byte_len()` on the nullable value requires a
presence check first.
Indexing an inferred list with an `Int` projects its element type. A
recursive numeric return can constrain that element through addition.
`Float` addition and multiplication can infer an operand from another
`Float` operand. Adding to a `Str` similarly requires a `Str` operand.
Multiplication with an `Int` operand returns `Int` for an inferred integer
operand and `Duration` for an inferred duration operand.
An immutable alias of a named pure function or proc preserves its argument
labels, defaults, rest parameters and captures. An exported alias can be
called through a static import. An alias can name a declaration in the
same module or select an export by field from a static import without a
module contract. Indexing and `.get(key)?` also select exports with a
string literal or a `const` string. The `?` form checks the enclosing
return and effect rules. Inferred callees specialize independently at
each call through the alias.
A positional call at top level or in a proc can pass a named function to
an inferred callback parameter called with zero or one argument. The
call can name that argument using the selected target's parameter name.
An inferred callback parameter can be returned as data. The result is the
selected function, so a later call through it keeps that function's labels
and defaults. A callback call can omit parameters that have defaults when
the selected function is not generic; an omitted default of a generic
callback and an omitted rest parameter stay unsupported.
A callback parameter can be compared with `null`. A call inside the matching
`if callback != null` applies only when the argument is present: a `null`
argument contributes no application, no effects and no requirements, and
the guard folds. The guard can also be forwarded through another inferred
callable. An argument can be a closed callable value such as a local of a
`proc(...)` type; its declared effect list supplies the application's
effects. Inside the guard the argument can also be an optional closed
callable. A closed callable's effects must be declared. A rejection of such
an application inside a callable body reports only the application site,
where Rust XSH also reports the declaration and each caller.
A generic callback with no deferred operations other than
display conversion specializes separately for each outer call. Repeated
uses of the same callback parameter within one call share a signature.
A proc application inherits its selected callback's declared or inferred
effects. Effect clauses constrain the callback application and its caller.
In a pure function, a call to an inferred callback in statement position
requires Unit. In a Result-returning proc, it requires `Result[Unit]` and
propagates failures through the proc's `error` effect.
An unannotated proc with a checked Unit completion supplies
`Result[Unit]` when invoked through an inferred callback parameter
if its body needs no `error` effect.
The `?` operator also propagates an inferred callback's ordinary Result.
An inferred proc can return a callback call directly or from the branches
of a final if statement. Each callback call returns an ordinary Result
directly or wraps a plain return value in a Result.
A recursive call can forward an inferred callback unchanged in the same
positional parameter. Mutually recursive procs with inferred effects
include the selected callback's effects in each application. The selected
callback's declared effects must fit each declared clause in the same
recursive component.
An inferred function or proc can forward its callback parameter to
another inferred callable. For a proc forwarding to another proc, both
effect contracts are inferred. A declared caller effect bound rejects
the unresolved callee effect at the forwarding call.
A for loop over an inferred list projects its element type for the loop
body. The inferred `.len()` method accepts Bytes, lists and maps.
An inferred `.lines()` receiver must be resolved to Str or Bytes by the
function body; its list items have the receiver type. Calls alone do not
resolve an otherwise ambiguous overload.
An immutable local initialized by an empty list can acquire its element
type from a later use in an inferred body. If the element type stays
unbound, the initializer requires an annotation. A `null` added to such a list,
alone or in a record field, does not settle the type: a later use gives the
optional type it belongs to.
A `map` block ending in an expression produces a list of the mapped
values. A following `sort` consumes the map before evaluating its
`desc` option and orders Int, Str, Bool, or Path values.
A block ending in a return can complete the enclosing function
or proc when the input list is known nonempty. Nonempty list
literals, list splices of nonempty literals, and immutable aliases
preserve that guarantee. The list is evaluated before the map block
runs, and returning runs the enclosing cleanup. A following `sort`
consumes the map before evaluating its options or a later `take`.
A following `count` returns zero for an empty list and invokes the map
block on the first item of a nonempty list.
An explicit List or Any annotation lets unreachable code type-check a
binding for the unproduced pipeline result.
The `batch` stage groups items by count, total bytes, or the current
platform's argv budget. It checks limits before pulling a live source.
`zip` collects its right input first and pairs available items as
`{left, right}` records. It stops pulling the left input when the right
side runs out. `repeat(count)` repeats the input in order. A nonpositive
count leaves a live producer unstarted. `range(start, end)` yields
integers toward the exclusive end without pulling the source.
An untyped `try` can catch a capacity failure while materializing a list
with `range` or `repeat`. The error retains its `HostIo` facet and errno.
`shuffle(seed: Int)` returns a deterministic permutation.
The `text.lines()` and `bytes.lines()` methods split Str and Bytes values
into lines without their line endings. `bytes.concat(chunks)` joins a list of byte strings in order.
`bytes.squeeze(data, byte)` returns the bytes with consecutive copies of the
selected byte collapsed. Values outside 0 through 255 return a `bytes-squeeze` error.
`Bytes.slice(offset, length:)` takes a byte range and reports invalid offsets
and negative lengths; `Bytes.base64()` encodes with standard padding.
`Bytes.lower()` changes ASCII uppercase bytes and preserves other bytes.
`Bytes.chunks(size)` returns consecutive chunks up to the given positive size.
`bytes.zero(length)` returns zero-filled bytes. `bytes.unpack_float` reads
binary16, bfloat16, binary32, or binary64 from a byte offset in the selected byte order.
`bytes.chunks(size)` splits Bytes into pieces of up to the
given positive size. `json.lines()` and `json.stream()` decode
newline-delimited JSON into `List[Any]`. These adapters begin a
structured pipeline. `json.get(value, path)` reads record or map
fields by Str key and list items by Int index. It returns a Result
containing the value or a path error. JSON numbers with a fraction or
exponent decode as floats, including negative zero.
`json.encode(value)` returns a `Result[Str]`. It encodes compatible
scalars, lists, sets and objects. Keys are sorted by default. The first
occurrence of each key in `field_order` sets its position ahead of unlisted
keys in the outer object. Use `ensure_ascii: true` for Unicode escapes and
`spaced: true` for spaces after commas and colons. `pretty: true` takes
precedence over `spaced` and uses two-space indentation. Unsupported
dynamic values and non-finite floats return a codec error.

`yaml.compose(text)?` yields a list of documents. Each document is a list
of `YamlNode` records with the root at index zero. Sequences store child
indexes in `items`, and mappings store ordered key and value indexes in
`entries`, including duplicate keys. Aliases reuse the definition's index.
`yaml.source(text)?` yields the same structure with `YamlSourceNode`
records that include anchor, tag and target fields. Each alias has its
own record pointing to its definition.
Both calls use one-based lines and character columns with exclusive ends.
Malformed input and resource limits produce typed `CodecError` failures.

The `codec.decode_all`, `codec.decode_all_bytes`, and `codec.read_all`
calls deliver JSON Lines, YAML documents, and CSV or TSV rows as streams.
Each item is a `Result[Any, CodecError]`. Invalid JSON lines and CSV or
TSV rows can be followed by valid items. A malformed YAML document or
table header ends the stream. `codec.read_all` opens a separate reader
for each call and includes the input path in codec errors.
`template.render(source, data)` parses the whole template before
rendering. Syntax and render errors carry the source line and column.
The `table.print` stage renders lists of records. It accepts an optional
`columns` list, leaves missing fields blank, and wraps cells to fit
the terminal width. It evaluates the source before its options.
An inferred parameter can supply a record or an entire list of records.
Each call checks its own record shape.
A direct zero-argument stream producer can supply records to the table.
The stage evaluates its options before pulling elements and closes the
stream before rendering.
A positional zero-argument record producer with an empty effect clause
can also supply an inferred proc parameter used only once as a
table input. The proc receives the cursor and pulls it after
evaluating table options.
The `sum` stage accepts a list of Int values, a `Set[Int]`, or a direct
Int stream. It yields zero for empty input and checks each addition for
overflow. An overflow closes a stream before the next pull. Inferred
callables check the input shape at each application. A
`Result[List[Int], Str]` source supplies the list inside `Ok` or produces
a stream-stage failure for `Err`.
`set.from` removes duplicates from a list of Int, UInt, Str, Bool, Bytes,
Path or Duration values. An explicit Set binding supplies the item type for
an empty literal or `set.empty()`. Inferring a mutable empty set’s item type
from a later `add` or `remove` call is unsupported. Sets with the same item type support
union (`|`), intersection (`&`) and difference (`-`). Each operator evaluates
its left operand first. Sets also support membership and equality.
`sum` visits the items of a `Set[Int]` in ascending order.
Parenthesize an aggregate result used as a binary operand before propagation.
The `min` and `max` stages accept lists and direct streams. A producer's
fixed positional arguments are evaluated before the first pull. A producer
can infer those parameters and its yielded item separately at each
aggregate application. A positional producer can supply an inferred
function that consumes the parameter once with `sum`, `min`, or `max`.
Supplied producer arguments are evaluated when the cursor is created.
Constant defaults prepared in the function header are validated at that
call, so an invalid UInt default can fail even if the cursor is unused.
Other omitted defaults evaluate in parameter order on the first pull,
once per cursor. The `first()` stage pulls one item from a List or stream,
closes the source, and returns a Result. An empty source produces an
empty-stream failure.
The caller owns the cursor and its cleanup scope. A `take(Int)` stage
can limit a named producer before it reaches the aggregate. A zero or
negative limit leaves the producer unstarted.
A value pipeline can place its input in one positional or named argument
with `_`. For example, `"middle" |> join("[", _, "]")` passes the string
as the second argument. The input is evaluated before the call's receiver.
An absent receiver in `input() |> receiver()?.replace(_, with: other())`
skips `other()`.
Consecutive `map` stages run their callbacks in sequence for each item
before pulling the next one.
A List can use `map(name)` or `map(block: name)` with a checked pure
function, proc or immutable callable alias. Each item supplies the first
argument and the call handles defaults and rest parameters. Result items
stay in the List as values. A callback with an implicit item can use `.` for the item or
`.field` for a projection. A nested stage or Result fallback block has
its own item. For example, `rows |> where .size > 0 |> map .name`
returns the names of rows with a positive size. Inside a pure callable,
a callback can append to its own local list. Assigning to an enclosing
variable from that callback is rejected.
A named producer can feed `map` directly, with a cursor specialized
to the application's yielded type. A trailing `take(Int)` limits callback
invocations and closes the producer after its last callback. A
nonpositive limit skips startup. A List can use `take(Int)` before or
after the callback stage. A List pipeline can end in `count()`.
A list comprehension can nest `for` clauses and filters. Each inner source
is evaluated for each outer item, and a filter runs before the remaining
clauses and projection. Loop bindings can destructure records.
`where` keeps items whose callback returns true. A terminal `flat-map`
appends each callback's List in order. Adjacent `map`, `where` and
terminal `flat-map` callbacks run for each input before pulling the next.
`any` and `all` take Bool callbacks and stop on the first true or false
respectively. A live source closes before the result is returned.
`each` runs an observer for every item. `tee` runs the observer and
forwards the original item. Either stage accepts a named callback or a
block with a Unit or Result[Unit] completion. A trailing `take` limits
`tee` before pulling the next item. An observer failure closes a live
source. A caught failure retains its message and error variant.
`fold(init)` and `reduce(init)` accept a List or named producer and a
`{ |acc, item| ... }` callback. The stage evaluates its initial value once,
then uses each callback result as the next accumulator. A Result-valued
accumulator keeps its success or error as data between callbacks. An empty input
returns the initial value. Supply it positionally, with `init:`, or
through a literal spread `...{init: value}`. A leading `take` on a live
producer collects the permitted items before initialization. On a direct
producer, callback failure runs cleanup before another pull.
`sort` accepts Int, Str, Bool, Path and records with sortable fields.
`sort-by` accepts a field, block or named callback as its key, including
an imported callback such as `sort-by(casefold.fold)`. Equal keys retain
their input order. On a live input, `sort` drains
the source before evaluating `desc:`. `sort-by` evaluates `desc:` before
the first pull and obtains one key per item.
`sort-by { {name: .name} }` projects an item field from an implicit key
block. When a callable ends by sorting a local initialized to `[]`, its
declared List result can supply the local's item type before the first append.
`count { |item| ... }` groups Int, UInt, Str or Bool keys into a
`Map[Str, Int]` by their text.
`group-by` returns `{key, items}` records in first-seen order. Items
within a group retain their input order. `unique-by` keeps the first item
per key. Both stages compare whole keys by equality, including Result
values, and close a live producer when a key callback fails.
`List.to_queue()` copies a list into a FIFO stream. Its items are scalars,
records, lists or Results.
The loop body can push more items while iterating. A push after exhaustion
fails with `stream-push`. Leaving the loop early cancels the queue, and a
later push fails with `stream-canceled`.

In `for item in work |> par-map(jobs: n) { |x| ... } { ... }`, a queue
feeds up to `n` workers. The loop receives results in completion order
and can push new work as slots become free. A nullable callback result
is unsupported. Early exit cancels outstanding work and waits for cleanup.

`par-map(jobs: 1)` accepts a block, named callback or field projection.
A List can omit the worker count or supply a positive count at runtime.
The default uses the available CPU count up to six. A value-producing block
can read captured values and call checked functions or static module
members. Workers accept ordinary values and Results and return the completed
items in input order. A failure stops the remaining workers. As in XSH, what
the workers printed is kept when the callback itself fails, and dropped after
a runtime error or a failure inside a called function. Returning an `Err` as
an item preserves the value and forwards buffered diagnostics. An explicit
callback `return` returns from its enclosing function. An `exit` ends the
script, or the deferred action the stage is in, with its status. It stops the
other workers as a failure does, no `try` catches it, and what the workers
printed is dropped, as in XSH. A callback that applies
`?` to a failed Result propagates that error to the enclosing function. A
failed item stops sibling commands and nested stages, and the stage returns
once their cleanup is done. A stopped worker is told once: its deferred
cleanup that starts after that runs to its end, commands and parallel work
included. The pinned XSH skips it and reports each skipped action. A stop
signal ends the parallel map that a deferred action waits for, as in XSH. One
that starts after the signal was answered, in a hook or in cleanup, ends only
on a second signal.
When several items fail independently, the earliest input index wins.
An earlier reserved item can finish a straight-line arithmetic or indexing
expression. Cancellation still takes effect before a new statement, a
call, a loop or a host operation.

On Linux musl, parallel workers can use `net.request`, `net.request_many`
and atomic `net.download`. Each worker has its own pools. A worker waiting
on a transfer cancels it on sibling failure or shutdown. Blocking filesystem
operations can still delay cleanup. Workers refuse non-atomic downloads
before opening the destination. With TLS verification enabled they refuse
custom trust paths, including `SSL_CERT_FILE` and `SSL_CERT_DIR`, before
reading them. These restrictions protect against blocking special files
and prevent partial writes to a shared destination.

A callback that returns its input directly accepts any positive worker count.
The stage buffers its source before calling the callback, and later stages
process its completed output. A callback cannot assign directly to a captured
binding.
`reduce-by` projects each item to a record with `key` and `value` fields.
The key can be Str, Int or Bool and becomes the text key of the result.
The stage evaluates `sum:`, `min:`, `max:` and `jobs:` in written order
before pulling a live source. Exactly one reduction mode must be enabled,
and `jobs:` must be positive. The standalone stage does its reductions
in input order. Sum adds Int and Float values and merges same-shape
records, including concatenating List fields. Min and max select by the
extrema ordering and keep the first value on ties. A mode written `true`
requires the value type to support it. A mode selected by a Bool
expression is checked as values arrive, so an unselected mode accepts any
value type and a selected one fails at run time with the sum or extrema
error. An inferred parameter can supply the source List. Use `groups[key]` to
read a group directly or `groups.get(key)` for a Result. A failed callback
or checked integer overflow runs active producer cleanup.
A producer can propagate a `Result[Unit, Family]` with `?` when every
variant has a `message: Str` field. A failure runs the producer's cleanup
and reports the typed error with its producer call site.
The extrema stages close a producer before returning a Result with the selected item
or an empty-stream failure. They compare record fields in field-name
order. A field of type `Any` uses its runtime value, and different kinds
compare by their type names. Enum values retain their tag kind when
assigned to `Any`. List and Result items tie, so `min` selects
the first and `max` selects the last. A directly following `?` propagates
the failure. In a Result match, `Err(error)` binds the failure so the
arm can read `error.message`. A `Result[T, Str]` match binds the
string directly. An `Any` list item requires validation before selection.
An all-null literal takes a null item type when used as an extrema
input, including through an inferred list parameter.
Guard-dependent local storage and inferred local `UInt?` bindings remain
unsupported, along with compound writes through inferred fields,
additional arithmetic and methods, and iteration over inferred non-list
collections.
Peer calls that infer a nullable parameter from a null argument, mutually
recursive functions with deferred field or operator requirements, forward
references to unchecked globals, indexing inferred maps, and storing
generic callable values remain unsupported. A concrete call must bind
every inferred type. Instantiation rejects nested optionals, `Null?`,
and a `Unit` value used as data in a record, map, set or union.
A proc exported from the entry module requires parameter annotations.

On macOS, the `linux` module exposes the Linux call signatures. Calls that
need the Linux kernel return the platform errors from XSH. The native test
runner's `test.linux_fake` can serve the fixed network and device observations
and replay SCSI, ATA, and NVMe replies from a JSON Lines storage fixture.
With a netlink fixture installed, macOS calls still return their platform
errors. Ordered network replay returns the Linux-only error. The fake
settings also reach scripts started by `test.run_xsh`, `test.run_script`,
and `test.expect`. The `test.unix_fake` settings reach those same scripts
and can supply simulated terminal attributes.

## Differences from XSH

- Everything outside the subset above is unsupported.
- `run` inherits the script's stdin, stdout and stderr. As in XSH, every
  `run` child leads its own process group, which takes the terminal's
  foreground while it runs when the script holds it; the capture limit and
  the deadline kill that group with `SIGKILL`, and capture ends when the
  child exits. A `run.stream` child also leads its own group; a stream whose
  consumer stops early, fails, or is dropped unfinished has that group killed
  with `SIGKILL` and the child reaped. A stream can be grouped in parentheses,
  consumed in a `for` loop, or passed into a stage with `|>`. Byte pipelines
  reject `run.stream`. A plain `run` pipeline can redirect the final
  command's stdout to a file. The statement produces `Unit` and propagates
  a failed stage.
- `spawn run`, `spawn run.status`, and `spawn plan` return `Result[ProcessHandle]`.
  A spawned run accepts one command segment with inline environment overlays
  and file redirections. A single `Bytes` value can supply stdin. An explicit
  `--timeout=` sets a deadline on the handle, and `--accept=` checks the
  child's actual exit status when waited on. On macOS, `--cpumax=` validates
  the positive limit. On Linux, it applies a cgroup v2 CPU quota. A plan built
  by `process.command_argv` keeps its working directory, environment and
  deadline. With `env_clear: true`, command execution starts with an empty
  environment and applies explicit entries before looking up the executable.
  Plan construction checks each environment list entry at runtime.
  A non-path entry or a path containing `:` fails before the plan can run.
  `wait handle` consumes a live handle and returns its `Status` in
  a `Result`, including a nonzero exit status. `wait handles` consumes a list
  of handles in order and either returns their statuses or reports the first
  error. Both forms require the `process` effect and are unavailable in pure
  code. `process.wait_timeout` waits for a child from a list of handles.
  On block exit, zxsh stops the block's unfinished process streams, then
  cancels and reaps its children before running deferred actions. Its file
  locks remain held through those actions. Assigning a resource to an outer
  binding or returning it transfers ownership to the receiving scope.
  A handle carried by an error or its cause stays live for the caller.
  The diagnostic for a process failure in a cause chain preserves the
  original command location and exit status. It names the error variant,
  such as `ProcessError.NonzeroExit`, while `.kind` retains the process
  category, such as `nonzero-exit`.
  A restored context rejects such a transfer, and discarding a secondary
  cleanup failure releases the child it owned.
- As in XSH (SPEC 12.1), `SIGINT` and `SIGTERM` sent to zxsh are recorded
  and an inherited ignored disposition stays ignored. While a command,
  capture, plan, or stream pull waits, zxsh forwards the signal to the
  child's process group. A plan that shares the caller's group receives it
  at the child PID. After 150 ms or on a second signal, zxsh sends
  `SIGKILL` if the child is still waiting. A checked command, a stream
  pull, or a propagated plan cancellation reports `canceled`. A status
  form without `--accept` exits silently with status 3 after reaping the
  child and running cleanup. `process.wait_timeout` completes its wait
  before shutdown handles any children still owned by the evaluator.
  A propagated `wait` cancellation reports `canceled`, and `time.sleep`
  observes a pending signal every 10 ms.
  With no owned children, shutdown exits silently with status 3.
  A signal that arrives while a deferred action runs lets that action and
  the remaining cleanup finish. Its hook runs inside the action (a sleep
  resumes afterwards), and the script then exits with the hook's or the
  default status.
  At entry-script top level, `on INT [effects]`
  and `on TERM [effects]` register a hook when execution reaches the
  declaration. The hook captures the current bindings, runs its own cleanup,
  and can choose the exit status with `exit`. Cancellation of an active
  stream pull reports `canceled` and exits 3 even when the hook requests
  another status. A second signal escalates shutdown. The spellings
  `SIGINT` and `SIGTERM` select the same hooks.
  Other hook signals and hook options are unsupported.
- An unreadable or non-UTF-8 script is reported with zxsh's own message.
- Rust XSH refuses a generic call argument whose traced literal shape fans
  out past a work budget sized from its own compact IR (for example, 17
  layers of `let vN = [vN-1, vN-1]` passed to `pure wrap(x) { [x] }`).
  zxsh has no such IR and accepts these programs. The owner approved this
  difference on 2026-12-05 (BPOZ-175). The separate 128-level nesting
  refusal is matched.
- Rust XSH accepts a `Pure` handle bound to a function whose parameters are
  inferred (`pure same(value) { value }`) and then fails at run time when the
  handle is called, because its compact IR keeps no checked instance for the
  call. zxsh refuses the binding before the script runs (BPOZ-191).

## Verification

- `./zig build test-unit -Dmodule=zxsh` runs `src/tests.zig`. It covers a
  lowered program verifying; the verifier refusing malformed IR before
  execution, with structural tables, ranges (overflow included) and the
  entry and global layout checked before any instruction reads another
  function's metadata; value-dependent checks (`list_get` indexes, `inc`
  overflow) failing at run time in programs the verifier accepts; a
  function that accesses a global it does not capture; whole-program
  rejection before a print and a `run`; reporting every syntax error; and
  refusing unsupported syntax; and, with a counting allocator, linear
  append traffic, release on overwrite, return, alias drop, scope exit and
  failure, and bounded peaks for strings a loop overwrites.
  `src/verify.zig` states which properties verification proves and which
  execution checks.
- `scripts/qualification-xsh.sh scripts/zxsh-checked-output.xsh --reference XSH --candidate ZXSH --echo-script XSH_TREE/core/echo.xsh` compares checked writes and flushes with the pinned executable. It exercises closed stdout and broken pipes, including the unchanged GNU helper and ordinary CLI print policy.
- `./zig build zxsh-parity` runs `scripts/zxsh-parity.py`: negative
  controls, then the selection, then the sweep. Each interpreter runs in a
  fresh directory with a sanitized environment, in its own session, under a
  watchdog, with each output stream capped at 4 MiB while it runs. A case
  matches when the termination (an exit status and death by a signal never
  compare equal), stdout, stderr, the files left in the directory and in its
  `TMPDIR`, and process cleanup all agree. Stderr is compared byte for byte
  up to its first diagnostic and structurally after it: codes and their
  line:column, runtime error kinds, `at` ranges and call-path frames
  (`--diagnostics exact` compares every byte). Effects are observed by kind
  without opening anything but regular files, so a FIFO or socket left
  behind is reported, not read. Regular files and directories include their
  permission bits. A regular file over 16 MiB makes the observation incomplete.
  Within that limit the runner hashes the entire file.
  - A reference run that timed out, crashed, overflowed its output, left
    processes or could not load a module the case imports is `invalid`:
    it cannot serve as an oracle. A reference's ordinary nonzero exit,
    including the rejection a negative test expects, is a valid outcome.
  - A case that imports user modules is staged at its path in the target
    with every module it imports, transitively, and the nearest
    `xsht-config.ini`, so both interpreters resolve imports as XSH does.
  - The controls are fake candidates and references with known verdicts:
    wrong output or status, a hang, an interpreter invoked through `PATH`,
    a leftover process, a stray file in the directory or in `TMPDIR`, a
    FIFO, output beyond the cap, SIGTERM against an ordinary exit 143,
    output or a file before an `unsupported` refusal, a reference that
    crashes or hangs, a missing case, a missing module, module staging and
    a per-case environment. Each must produce its verdict within a bound.
  - The selection (`parity/selection.tsv`) holds unchanged XSH files at the
    target and authored witnesses under `parity/cases/`, with optional
    arguments and environment. The fifth column can restrict an authored
    witness to Darwin (`darwin-script`) or a static Linux x86-64 musl
    candidate (`linux-musl-script`). A platform mismatch counts as needing
    that environment. A missing witness remains invalid on every host.
    Every case must match for full qualification. A witness that needs
    a symbolic link lists it in `parity/links.tsv` (path, then target
    relative to the link's directory); the runner stages it as a link.
  - The sweep runs every `.xsh` file at the target that is safe to run as a
    script: documentation snippets, runtime, syntax and sema fixtures,
    code-mode checks, and the native test files under `tests/xsh` and
    `core/tests` (1,556 files). Each must match, or be refused before
    running: exit 2, empty stdout, a `zxsh.unsupported` diagnostic and no
    effects. Six fixtures whose imports exist only inside their Rust tests
    are listed as unmeasured. The sweep counts files that ran and matched,
    files both interpreters rejected, and native test files that matched;
    running a native test file as a script runs only its declarations, so
    those matches execute no test body, and no native test id is counted
    as executed. Core commands, dev tooling, examples and showcases act on
    the host when run without arguments and are not swept.
  - Each run writes a receipt to `.work/tmp/zxsh-parity/receipts/`: the
    BPOZ revision, its tree ID and every change against it (untracked files
    included), the target, the case-set and binary digests with the
    candidate's origin, host and execution class, per-case verdicts, and
    paths to bounded evidence for every case that did not match. A run is
    `qualifying` when its reference was built at the target by the runner,
    or given with `--reference-provenance` naming the target, the checkout
    has no change against its commit, and the candidate is the build
    graph's own artifact (`--candidate-from-build`, which `build.zig`
    passes); otherwise it is `exploratory`. A qualifying receipt therefore
    names the exact tree that produced both the binary and the verdicts.
  - The harness kills each interpreter's process group when the case ends.
    Children `run` starts stay in that group and are covered. A descendant
    that moves itself to another process group or session escapes this
    check; no selected case does that.
- `./zig build zxsh-progress` (also run by `zxsh-parity`) checks progress
  against the baselines in `compat/progress/`. `--native` runs every native
  test file through `zxsht test` and fails when a test id in `passing.txt`
  no longer matches its recorded macOS outcome. `--frontier` runs
  `zxsht check` on every native file and its module closure and fails when
  any file's set of refused constructs differs from `frontier.tsv`. The
  parser names each refused literal, sigil and operator by its form, so
  those labels count features. `--update-baseline` records a run and refuses
  to record a lost pass or a file that no longer checks clean. `zxsht` runs
  nested scripts with the `zxsh` beside it, so `--native` refuses a
  `zxsht` with no `zxsh` in its directory. Preparation refusals remain
  observable when a launcher replaces itself with the same interpreter
  through `unix.exec_env`. The self-test's ratchet
  controls prove each failure. `docs/roadmap.md` "Progress ratchet" gives
  the workflow.
- `./zig build gate-z0` builds zxsh from its exported package closure in a
  sandbox that cannot read this checkout, with fresh caches, then relocated,
  and runs a script that checks, verifies, runs a command and prints.

### macOS arm64 verification

At BPOZ `bda619cd` and XSH `389b6ab57`, the native arm64 release passed the application suite, repository check and lint, fresh and relocated Z0 gates, 57 comparison controls and 2,343 selected pairs. The separate checked-output suite matched the reference in all ten cases. The full sweep observed 151 executed matches, 58 shared rejections, 195 native files matched as scripts, 1,155 unsupported refusals, zero divergences and six unmeasured files.

The native comparison matched 898 original IDs with zero differences, spurious outcomes or lost passes. The explicit Z2 gate exited 1 with 640 of 856 IDs and 96 of 130 whole files matching. The ten native echo tests are included in the full native comparison. Reproduce the separate milestone gate with `python3 -I scripts/zxsh-parity.py --native apps/zxsh/zig-out/bin/zxsht --milestone Z2`.

### Linux arm64 verification

At BPOZ `bda619cd` and XSH `389b6ab57`, the Linux arm64 selection matched all 2,343 cases. All 57 comparison controls and all ten checked-output comparisons passed. Both interpreters passed all ten unchanged echo tests. The application and process unit gates passed with a container init process. The unchanged random and method-effects fixtures passed all four tests.

The Linux native run matched 898 recorded macOS outcomes and classified 14,906 as unsupported. It reported no divergent, rejected, missing, extra or spurious outcomes and lost no passing IDs. Its ratchet reported 105 new passing IDs and exited 1. Pinned Linux `xsht` passed all 1,325 test bodies reached by `zxsht`. The candidate passed 898; the other 427 failed on nested unsupported operations. The Z2 closing set matched 640 of 856 tests and 96 of 130 files.

The sweep matched 150 executed scripts, 58 shared rejections and 195 native test files run as scripts. It recorded 1,155 unsupported refusals, one divergence, no invalid observations and six unmeasured files. All four divergences found at `890988d7` matched. The remaining divergence was `docs/snippets/tour/07-backup.xsh`, where concurrent GNU tar processes interleave their diagnostics. The pinned Linux reference compared against itself also differed on that case, so the strict sweep did not pass.

Reproduce the Linux run with the XSH test image from `dev/images.lock` at the pin, `oci.17166969.xyz/xsh/test@sha256:8adf5e3ff2ff0891fb6708a5116557317ab24bc53af2773b55bd807b1df75307`. Build Rust `xsh` and `xsht` with Cargo’s locked verification profile for `aarch64-unknown-linux-musl`. Build the paired Zig binaries with `./zig build --build-file apps/zxsh/build.zig -Dtarget=aarch64-linux-musl`.

Run the image with `docker run --init` so an init process reaps orphaned test children. Set `ZXSH_PARITY_EXECUTION=linux-arm64-container` and `XSH_REPO` to the reference clone. Pass the pinned binary with `--reference` and its revision metadata with `--reference-provenance`. Run `scripts/zxsh-parity.py` with `--self-test`, `--candidate ZXSH`, `--sweep --candidate ZXSH` and `--native ZXSHT`. Run Linux `xsht test --exact-ids-file IDS -j 1` at the XSH root with the finished case IDs from candidate event logs as a JSON array. Run `scripts/qualification-xsh.sh scripts/zxsh-checked-output.xsh` with both binaries and the pinned `core/echo.xsh`. Run `./zig build test-unit -Dmodule=process` and `./zig build --build-file apps/zxsh/build.zig test` in the image.
