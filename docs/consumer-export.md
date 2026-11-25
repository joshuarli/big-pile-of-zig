# External consumer packages

The developer checkout and the external distribution have separate acquisition
requirements. A small import must not download the compiler bundle or the whole
monorepo.

## Exported packages

`python3 scripts/export.py` (or `./zig build export`) writes one directory per
library under `zig-out/export/<name>/`. Each package contains:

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

Every library checkout carries an empty `.development` marker at its package
root. Its real build script registers production modules, production options,
and production compile-time inputs first, then inspects that marker. Development
test, benchmark, fuzz, example, demo, probe, corpus, and conformance wiring runs
only when the marker exists. The exporter never copies it, so an exported build
returns before resolving `testingx` or any other development-only lazy package.
`text`'s Unicode database dependency is behind regeneration and conformance
development wiring, so its rewritten `../ucd` path is never resolved by an
ordinary consumer. grpc's `zio` integration benchmark dependency is likewise
development-only and is not exported merely to satisfy configure.

25 packages are generated, including `vendor/zio`, about 29 MiB on disk on this
host. A consumer selects
only the packages it needs for production modules. Lazy markers remain in the
manifest because development checkouts use the same real build scripts.

## Measured acquisition

`./zig build export-check` first creates a committed-tree snapshot outside the
development checkout. The snapshot, not the author's working tree, is exported
twice and the two export trees are compared byte for byte. The compiler launcher
and the host compiler archive are copied into the consumer workspace, where the
launcher extracts and verifies its own payload; the consumer does not execute
the development checkout's compiler path.

The check copies `aho-corasick`, `bencode`, `fastmem`, `pg`, `quic`, `stdx`,
`tls`, `tracy`, and `zio` into an isolated closure outside the development checkout,
deliberately omits `testingx`, and builds the fixture under `tests/consumer`
with empty Zig caches. It proves:

- a dependency-free production leaf (`aho-corasick`),
- a shared-dependency diamond (`bencode` and `pg` both use `stdx`),
- exported `stdx` compilation with its `../testingx` package absent,
- `fastmem.copy` and `fastmem.set` execution on macOS arm64,
- a `fastmem` cross-compile for x86_64 Linux, including its dispatch objects,
- importing the `quic-io` module,
- `tracy` with its client enabled through package options,
- `tls` with the OpenSSL backend and approved-algorithm policy selected through
  package options,
- `zio` from its exported package, where a cancelled task finishes with
  `error.Canceled`,
- an exported `http` consumer built without `quic` in its closure; its optional
  h3 edge is off by default and enabled only for the development `-Dh3` lane.

The TLS lane needs the same host libcrypto and pkg-config installation as the
development TLS OpenSSL lane. On this host the selected closure builds with 555
files, **11980 KiB** acquired. Checks reject any `../..` escape in exported
manifests, any top-level `toolchain/`, `libs/`, `tests/`, `bench/`, or
`benchmarks/` directory in a package, and any compiler archive or `zig`
executable in the acquired set. The top-level check does not reject
implementation-adjacent files inside a copied production `src/` tree, such as
`fastmem/src/tests/` or `tls/src/bench/`; those are part of the package's real
source tree, not monorepo development payload.

The exported packages use relative path dependencies, which is the vendoring
route for a public consumer of a private development repository. Publishing
immutable archives for external consumers requires a public artifact host and a
separate URL/hash manifest transformation; archiving one exported directory by
itself does not preserve its sibling dependency paths.

## Re-running

```
./zig build export
./zig build export-check
```

`export-check` is part of `./zig build verify`.
