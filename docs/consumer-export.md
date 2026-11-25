# External consumer packages

The developer checkout and the external distribution have separate acquisition
requirements. A small import must not download the compiler bundle or the whole
monorepo.

## Exported packages

`python3 scripts/export.py` (or `./zig build export`) writes one directory per
library under `zig-out/export/<name>/`, plus the `zio` package that `grpc`'s
real build script resolves while configuring its development benchmark wiring.
Each package contains:

- the source package's real `build.zig`, copied byte for byte,
- its production `src/` tree,
- production build inputs outside `src/`: `encoding/gen/`,
  `utf/build/pools.zig`, `tracy/vendor/tracy/`, `tls/include/`, and the three
  `tls/integrations/*/src` trees,
- its license, readme, and third-party notices,
- a `build.zig.zon` whose name, version, fingerprint, minimum Zig version, and
  lazy dependency markers are the source manifest's values.

The exporter rewrites only local dependency paths in `build.zig.zon` so they
name sibling exports. It does not generate a module wrapper. `.paths` contains
only paths copied into the export. Test fixtures, benchmarks, examples,
documentation, toolchain archives, caches, the root launcher, and unrelated
libraries are absent.

Most library build scripts continue into development wiring after registering
their production modules. Because Zig resolves a local lazy dependency when the
build script calls `lazyDependency` or `dependencyLazy`, a consumer closure can
need configure-time dependencies such as `testingx` even though no consumer
artifact compiles them. `text` is the exception for the Unicode database: its
`ucd` dependency is only resolved under the regeneration and conformance
options, so its rewritten `../ucd` path is deliberately dangling in a consumer
closure. Exporting `zio` is the same configure-time accommodation for `grpc`;
it does not make zio part of the `grpc` module's production compile graph.

25 packages are generated, about 29 MiB on disk on this host. A consumer selects
only the packages it needs, including configure-time lazy dependencies that the
selected real build scripts resolve.

## Measured acquisition

`./zig build export-check` first creates a committed-tree snapshot outside the
development checkout. The snapshot, not the author's working tree, is exported
twice and the two export trees are compared byte for byte. The compiler launcher
and the host compiler archive are copied into the consumer workspace, where the
launcher extracts and verifies its own payload; the consumer does not execute
the development checkout's compiler path.

The check copies `aho-corasick`, `bencode`, `fastmem`, `pg`, `quic`, `stdx`,
`testingx`, `tls`, and `tracy` into an isolated closure and builds the fixture
under `tests/consumer` with empty Zig caches. It proves:

- a dependency-free production leaf (`aho-corasick`),
- a shared-dependency diamond (`bencode` and `pg` both use `stdx`),
- `fastmem.copy` and `fastmem.set` execution on macOS arm64,
- a `fastmem` cross-compile for x86_64 Linux, including its dispatch objects,
- importing the `quic-io` module,
- `tracy` with its client enabled through package options,
- `tls` with the OpenSSL backend and approved-algorithm policy selected through
  package options.

The TLS lane needs the same host libcrypto and pkg-config installation as the
development TLS OpenSSL lane. On this host the selected closure builds with 458
files, **9028 KiB** acquired. Checks reject any `../..` escape in exported
manifests, any top-level `toolchain/`, `libs/`, `tests/`, `bench/`, or `benchmarks/`
directory in a package, and any compiler archive or `zig` executable in the
acquired set.

The exported packages use relative path dependencies, which is the vendoring
route for a public consumer of a private development repository. Publishing
immutable archives for external consumers requires a public artifact host.
Locally, `python3 -B scripts/archive-diamond-check.py` serves three archives
over loopback and uses URL and hash dependencies with a fresh cache. It passes a
`stdx.Uuid` from one branch to the other and verifies that the consumer acquired
exactly one `stdx` package alongside the two branches.

## Re-running

```
./zig build export
./zig build export-check
```

Both are part of `./zig build verify`.
