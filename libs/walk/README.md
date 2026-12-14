# walk

Ignore-aware, lazy directory walking and raw-byte path globbing for Zig
0.17.1. The glob engine, pattern compiler, gitignore matcher and directory
walker are ported from `dmtrKovalenko/zlob@50335fe`; the unmodified donor
license and README are in `donor/`, and `LICENSE` is exported with the package.

## Contract

- `xsh.Walker` walks a `rootfs.Root` descriptor. Every directory open and every
  stat goes through the confined descriptor; no pathname is resolved through
  the ambient filesystem after construction. The root entry is returned by
  `rootEntry()`, and `next()` reads one directory batch at a time, so a
  `where`/`take` consumer pays only for the entries it pulls. An entry's
  `path` and `name` stay valid until the next `next` or `deinit`; the walker
  frees everything it allocates from the caller's allocator. At most
  `max_open_dirs` (16) directories are open at once: opening another first
  reads the rest of the oldest open directory into memory and closes it, as
  XSH's `walkdir` does with `max_open`, so tree depth does not cost a
  descriptor per level.
- `xsh.Walker.initSubtree` traverses only the named directory. It also reads
  ignore rules from the directory's ancestors inside the confined root.
  Returned paths are relative to that root.
- Entries carry raw-byte `path` and `name` slices. Nothing is decoded as
  UTF-8, and matching is byte-wise and case-sensitive, as in XSH
  `88c37ad65c5261e6b0ca11ace62347496119a425`.
- Traversal is depth-first in directory listing order, the same as XSH's
  `laputa-ignore` walker. Glob results are sorted and deduplicated in byte
  order, as XSH's `Path.glob`/`Path.rglob` are.
- Ignore precedence, highest first: `extra_ignore`, `.fdignore`, `.ignore`,
  `.gitignore` (nearest document first), global excludes and
  `.git/info/exclude`, then inherited rules. A negation in a higher source
  overrides a lower source. `.git` is never entered. Hidden names are skipped
  unless `Options.hidden` is set.
- `xsh.glob` follows XSH's component expansion: `**` spans directories but
  never follows a symlinked directory, a literal component follows symlinks
  for descent, and a wildcard component only matches entries that do not
  start with `.` unless the pattern itself starts with `.`. Errors are
  `EmptyPattern`, `AbsolutePattern`, `NulInPattern` and `ReadFailed` with
  XSH's messages.
- `xsh.Walker.diagnostic` records the operation, confined path and error name
  when a directory read, open or stat fails.
- The unmodified zlob public API (`match`, `matchAt`, `matchPaths`, compiled
  patterns, `fnmatch`, `GitIgnore`, `walk.*`) remains available under the
  package root for callers that need it.

## Tests

- `tests/xsh_contract.zig` replays the four cases recorded under
  `tests/xsh-contract/walk` against XSH at the pinned baseline, including
  ignore precedence, hidden policy, glob components, glob errors and a
  multibyte raw-byte filename.
- `tests/non_utf8_linux.zig` replays `tests/xsh-contract/walk/linux-fixture/non-utf8-byte-name`,
  which was recorded from Alpine Linux with a filename containing real `0xff`
  and `0xfe` bytes. It reconstructs those bytes from `inputs/names.hex`
  through a confined root descriptor and skips loudly on macOS, where APFS
  rejects ill-formed UTF-8 names. The nested case directory is outside the
  oracle's default two-level glob so the portable suite stays runnable on
  macOS; run it explicitly with
  `./scripts/xsh-oracle.sh check tests/xsh-contract/walk/linux-fixture/non-utf8-byte-name`
  on Linux.
- `tests/git_compat.zig` ports zlob's `git_compat.rs` corpus: the 78 curated
  ignore patterns are compared with `git ls-files` and `git check-ignore`
  for both emitted files and per-path verdicts, plus repository exclude,
  global exclude, subtree inheritance and case-sensitivity cases from
  `git_compat_known_gaps.rs`.
- `tests/api_test.zig` checks laziness, confined symlink handling, glob
  errors and raw-byte component matching on invalid UTF-8 byte strings. It
  also checks:
  - that a walk under a leak-checking allocator frees every entry, including
    skipped ones;
  - that a 200-level tree walks and globs under a 128-descriptor limit;
  - that an entry removed after listing is reported by its own path;
  - that symlinks, including dangling ones, are reported as symlink entries.

  The last three come from Node's and Bun's readdir and glob scenarios.

## Differences from XSH

- XSH's `fs.walk` records metadata records and host paths through its value
  layer. This library returns confined paths and an `Io.File.Kind`; callers
  that need `atime`, `blocks` or `nlink` must stat the entry themselves.
- XSH's ignore crate reads parent ignore files and repository config from the
  host filesystem. Because the walk is confined, callers supply ancestor,
  global and repository-exclude rules through `Sources`; the walker never
  escapes its root to discover them.
- XSH's `fs.walk` does not sort directory entries. Callers that need stable
  ordering should sort `Entry.path` by raw bytes; the XSH contract cases do
  so in their probes.
- zlob's parallel worker API is retained but is not used by the XSH facade:
  XSH's lazy stream semantics require a single owner of the traversal state.
- The host filesystem is APFS, which rejects ill-formed UTF-8 filenames.
  The oracle fixture therefore uses a multibyte UTF-8 name; invalid byte
  strings are covered by `api_test.zig` through the raw-byte matcher and by
  zlob's ported `fnmatch` tests.

## License

MIT; see `LICENSE`.
