# External consumer packages

The developer checkout and the external distribution have separate acquisition
requirements. A small import must not download the compiler bundle or the whole
monorepo.

## Generated packages

`python3 scripts/export.py` (or `./zig build export`) writes one directory per
library under `zig-out/export/<name>/`. Each contains:

- the package's production `src/` and committed generated data (`gen/`),
- its license and third-party notices,
- a generated minimal `build.zig` and `build.zig.zon`,
- pinned local references to its direct **production** dependencies only.

Test-only dependencies (marked `.lazy` in the source manifests), benches, test
fixtures, tools, the toolchain and unrelated libraries are absent. Export
fingerprints combine the package-name CRC32 that Zig 0.17.1 validates with the
low 32 bits of the source manifest's fingerprint. `export-check` compares the
files from two exports byte for byte before building the consumer.

24 packages are generated, totalling about 23 MiB on disk. A consumer selects only
the packages it needs.

## Measured acquisition

`./zig build export-check` copies `aho-corasick`, `stdx`, `bencode` and `pg` into
an isolated directory outside the development graph, starts with empty caches and
builds a consumer that imports all four modules. The consumer exercises:

- a dependency-free leaf (`aho-corasick`),
- a leaf with a real production dependency (`bencode` → `stdx`),
- a shared-dependency diamond (`bencode` and `pg` both depend on `stdx`).

Result on this host: build succeeded; 134 files, **1792 KiB** acquired in the
selected closure. Checks reject any `../..` escape in generated manifests, any
`toolchain/`, `libs/`, `tests/`, `bench/` directory, and any compiler archive or
`zig` executable in the acquired set.

The generated packages use relative path dependencies, which is the vendoring route
for a public consumer of a private development repository. Publishing immutable
archives for external consumers requires a public artifact host. Locally,
`python3 -B scripts/archive-diamond-check.py` serves three archives over loopback
and uses URL and hash dependencies with a fresh cache. It passes a `stdx.Uuid`
from one branch to the other and verifies that the consumer acquired exactly
one `stdx` package alongside the two branches.

## Re-running

```
./zig build export
./zig build export-check
```

Both are part of `./zig build verify`.
