# sqlite3

The official SQLite 3.54.1 amalgamation (`src/sqlite3.c`, `src/sqlite3.h`),
unmodified, compiled by the bundled Zig toolchain into the static library
`sqlite3`. Source, hashes and exclusions are recorded in the
`third_party_inputs` entry `sqlite` of `provenance.json`. It is consumed only
by `libs/sqlite`; nothing uses a host SQLite.

`build.zig` compiles out loadable extensions, deprecated interfaces and
shared cache, and refuses double-quoted string literals. Threading, locking,
journaling and synchronous-write defaults are SQLite's own. No process-wide
`sqlite3_config` is applied.

License: public domain; see `LICENSE.md`.
