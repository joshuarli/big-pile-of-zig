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

`baskingspot/bs` is excluded from the plan and the tree.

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
generates minimal source packages under `zig-out/export/<name>/` from the same
manifests: production `src/`, generated data, license text, plus a generated wrapper
`build.zig`/`build.zig.zon`. Compiler archives, the root launcher, unrelated
libraries, tests, benchmarks and development-only dependencies are excluded.

`scripts/consumer-check.sh` copies a selected closure outside the development graph
and builds an external consumer with an empty cache. See `docs/consumer-export.md`.
