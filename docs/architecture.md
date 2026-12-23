# Architecture

## Layout

- `build.zig`, `build.zig.zon` — the developer checkout's authoritative graph.
- `build/` — canonical catalog (`catalog.zig`), edge data (`graph_data.zig`), graph reporter.
- `libs/<name>/` — maintained library packages on the pinned Zig toolchain.
- `apps/zxsh/` — the Zig XSH port (see `docs/roadmap.md`).
- `tools/<name>/` — `ziglint`, `zigdoc`, `docgen`, `zzdoc`, fuzz, conformance and qualification tools, built from this tree.
- `vendor/` — pinned third-party sources: `zio` (commit `5357759`), `ucd` (UCD 18.0.0), `sqlite3`, `musl-regex`.
- `support/` — optional packaging, CI, skills and operations material, retained but not applied.
- `toolchain/` — three Zig 0.17.1 archives from `laputa-systems/zig-build` and their SHA256 manifest.
- `zig` — the repository launcher; no PATH fallback and no downloads.
- `tests/` — cross-module component, integration and end-to-end tests.
- `scripts/` — static gate, export generation, consumer, lint-proof and offline proof scripts.

`baskingspot/bs` is excluded from the tree.

## Rules

These rules came from the consolidation and still govern changes:

- **One implementation per shared dependency.** Consumers converge on the single
  local copy of `stdx`, `testingx`, TLS and compression. A second active version
  of any of them is a regression.
- **Imported libraries are maintained fork code, not exempt vendor code.** Only
  third-party inputs outside the ecosystem live under `vendor/`. Upstream bases and
  tracking are in `docs/provenance.md`.
- **One Zig version.** Every active manifest, tool and test uses Zig 0.17.1
  through `./zig`. Changing versions replaces the toolchain, manifests and launcher
  together (`docs/toolchain.md`).
- **Explicit module edges.** A library imports siblings only through named public
  modules declared as direct dependencies. There is no umbrella module and no
  import of a sibling's private file. Production, test, host-tool, benchmark and
  optional backend edges stay separate. Selecting a leaf must not build unrelated
  packages.
- **One module instance per complete build configuration.** Identical target,
  optimization, backend and feature options share an instance. Distinct
  configurations never merge.
- **The checkout is not the distribution unit.** External consumers acquire only
  generated packages and their production dependencies (`docs/consumer-export.md`).
- **Honest backend status.** Native crypto is the root default and the only
  production backend; libcrypto-family backends are test oracles and are
  refused in release profiles. Measured evidence and its limits live in
  `libs/tls/QUALIFICATION_EVIDENCE.md`. A missing prerequisite reports
  not-run, never pass.
- **Independent oracles stay independent.** An encoder or decoder oracle is never
  replaced by a roundtrip through this repository.

## Dependency graph

`./zig build graph` prints the canonical catalog and production edges. The graph is
derived from the imported `build.zig.zon` manifests; all active manifests use local
`.path` dependencies and pin Zig 0.17.1. There is one copy of each shared package
(`stdx`, `testingx`, `crypto`, TLS, compression), so dependency diamonds resolve to one module
instance per complete build configuration.

Key production edges (test-only `testingx` omitted here):

```
compress -> fastmem
encoding -> utf
grpc -> http, protobuf, compress, stdx, zio (optional evented arm)
http -> tls, quic, stdx, cli
image -> compress
pg -> stdx
protobuf -> stdx
quic -> stdx, tls
text -> ucd
tls -> crypto, stdx
tui -> text
websocket -> http
zigdoc -> ziglint
zzdoc -> datetime
ziglint -> cli, stdx
docgen -> cli, stdx
```

The generated root build passes one `crypto` backend to `tls`, `quic`, `http` and
`grpc`, keeping those four on the same TLS package identity. The default is
`native`. TLS passes that backend and the approved-only policy to `libs/crypto`.
`-Dcrypto=auto`, `openssl`, `aws-lc` and `boringssl` select test
oracles and are refused when the root build configures a release profile.

`./zig build qualification-all` runs the native qualification lanes: Wycheproof
and CAVP replay, a differential against the pinned `graviola` oracle,
dudect-style timing tests, primitive throughput and in-memory TLS 1.3 handshake
cost. The Rust oracle is imported at a pinned commit under
`tools/qualification/graviola` and is never linked into a shipped package.

## Host and backend matrix

| Capability | macOS arm64 | Linux x86_64 | Linux aarch64 |
| --- | --- | --- | --- |
| Bundled compiler execution | verified | verified on the native CI runner; Rosetta cannot run `zig build` (see below) | verified native in an OrbStack alpine container |
| Native unit/component/e2e | verified | CI runs the eight logical `qualify` profiles in shards | container gate run: unit/component/integration/e2e lanes executed |
| io_uring (`uring`) | skipped, Linux-only | declared Linux lane | 31 tests passed in the native aarch64 container |
| fastmem C bench/export checks | skipped, Linux + llvm-objdump | host prerequisites declared | libc resolution checks pass with a glibc evidence fixture; the benchmark itself requires glibc |
| TLS crypto | auto-detected host OpenSSL used in tests | OpenSSL/AWS-LC prerequisite | OpenSSL/AWS-LC prerequisite |

Under OrbStack Rosetta the vendored x86_64 compiler reports its version and
`zig build-exe` compiles and its output runs, but every `zig build` invocation
dies with `rosetta error: bss_size overflow` (SIGTRAP), even for an empty
`build.zig`. Rosetta therefore cannot host the x86_64 gate; native x86_64
coverage comes from CI. The Linux container gates also exposed two
environment-bound failures recorded in the run evidence: the `testingx` PMU
counter test panics where the container exposes no performance counters, and
`offline-check` is macOS-only because it sandboxes through `sandbox-exec`.

Native crypto is the production backend and the default in every root profile;
the host matrix rows naming OpenSSL or AWS-LC describe test-oracle
prerequisites, not production dependencies. The measured primitive, timing and
handshake evidence is in `libs/tls/QUALIFICATION_EVIDENCE.md`.

## Consumer packages

The developer checkout is not the external distribution unit. `scripts/export.py`
copies each package's real `build.zig` and production inputs under
`zig-out/export/<name>/`, then rewrites only local dependency paths in
`build.zig.zon`. Name, version, fingerprint, and lazy markers come from the
source manifest, and `.paths` names only copied paths. Compiler archives, the
root launcher, unrelated libraries, tests, benchmarks, caches, and development
payloads are excluded. Library checkouts carry a `.development` marker; the
real build scripts resolve test, benchmark, example, and other development-only
lazy packages only when that marker exists, so exported consumers never acquire
them.

`scripts/consumer-check.sh` exports a committed-tree snapshot outside the
development checkout and builds a selected external closure with a compiler
copied into the consumer workspace and an empty cache. See
`docs/consumer-export.md`.
