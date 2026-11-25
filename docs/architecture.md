# Architecture

## Layout

- `build.zig`, `build.zig.zon` — the developer checkout's authoritative graph.
- `build/` — canonical catalog (`catalog.zig`), edge data (`graph_data.zig`), graph reporter.
- `libs/<name>/` — 24 maintained library packages (imported forks, Zig 0.17.1).
- `tools/<name>/` — `ziglint`, `zigdoc`, `docgen`, built from this tree.
- `vendor/zio`, `vendor/ucd` — pinned third-party sources (zio commit `5357759`, UCD 18.0.0).
- `support/` — optional packaging, CI, skills and operations material, retained but not applied.
- `toolchain/` — three official Zig 0.17.1 archives plus signatures, key, SHA256 manifest.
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
- **Honest backend status.** Native crypto stays a development backend until
  evidence qualifies it. A missing prerequisite reports not-run, never pass.
- **Independent oracles stay independent.** An encoder or decoder oracle is never
  replaced by a roundtrip through this repository.

## Dependency graph

`./zig build graph` prints the canonical catalog and production edges. The graph is
derived from the imported `build.zig.zon` manifests; all active manifests use local
`.path` dependencies and pin Zig 0.17.1. There is one copy of each shared package
(`stdx`, `testingx`, TLS, compression), so dependency diamonds resolve to one module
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
quic -> tls
text -> ucd
tls -> stdx
websocket -> http
zigdoc -> ziglint
docgen -> cli, stdx
```

The generated root build passes one `crypto` backend to `tls`, `quic`, `http` and
`grpc`, keeping those four on the same TLS package identity.

## Host and backend matrix

| Capability | macOS arm64 | Linux x86_64 | Linux aarch64 |
| --- | --- | --- | --- |
| Bundled compiler execution | verified | archive pinned; native gate not run | archive pinned; native gate not run |
| Native unit/component/e2e | verified | not run here | not run here |
| io_uring (`uring`) | skipped, Linux-only | declared Linux lane | declared Linux lane |
| fastmem C bench/export checks | skipped, Linux + llvm-objdump | host prerequisites declared | host prerequisites declared |
| TLS crypto | auto-detected host OpenSSL used in tests | OpenSSL/AWS-LC prerequisite | OpenSSL/AWS-LC prerequisite |

Native crypto remains a development backend. A production-intended backend needs a
pinned local OpenSSL or AWS-LC package; this checkout does not vendor one.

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
