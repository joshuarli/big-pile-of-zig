# BPOZ-1: Share production build logic with exported packages

Status: accepted

## Summary

Export a package by copying its real `build.zig` and production inputs, then rewriting only its local dependency paths. A consumer of the export runs the same module configuration that the development checkout runs. Stop generating a wrapper around `src/root.zig`.

## Motivation

`tf` needs to select individual libraries from this monorepo. `scripts/export.py` currently writes one generic `build.zig` per library. That wrapper infers dependencies and module names with regular expressions and creates a module with no options. It loses behavior that the production builds depend on:

- `libs/fastmem/build.zig` creates `fastmem_options`, sets `no_builtin` and `omit_frame_pointer`, and links target-specific dispatch objects through `Fastmem.configure`.
- `libs/tracy/build.zig` supplies `tracy_options`, sets C macros, and compiles `vendor/tracy/public/TracyClient.cpp` when `enable` is true.
- `libs/tls/build.zig` supplies `build_options`, imports `stdx` and the translated crypto headers, links the selected backend, and exports `tls_nonblocking`, `tls_std` and `tls_ktls`.
- `libs/quic/build.zig` exports `quic`, `quic-tls` and `quic-io`; the generic wrapper exposes only `quic`.

The wrapper also resolves a dependency's `.path` against the process working directory at `scripts/export.py:25`, which sends `../tls` outside the export tree.

## Design

Treat the package directory as the unit of copying. For each source package under `libs/`, copy `build.zig`, `src/`, and every production input the module graph reads, including `gen/`, `vendor/`, `integrations/` and `include/` where present. Keep the license and third-party notices.

Rewrite `build.zig.zon` instead of replacing `build.zig`:

- Map each dependency path to the exported sibling package, resolved relative to the source manifest rather than the process working directory.
- Keep the `.lazy` marker on test-only dependencies. The real `build.zig` calls `b.lazyDependency` and `b.dependencyLazy`, so those entries must stay declared even though consumers never fetch them.
- Keep the source `name`, `version` and `minimum_zig_version`.
- Derive the fingerprint deterministically from the source manifest fingerprint and the package name, preserving Zig's name CRC32 contract. Never call `os.urandom`.
- List only copied paths in `.paths`.

A consumer imports a module by the name the real `build.zig` registers, for example `b.dependency("fastmem", args).module("fastmem")` or `b.dependency("quic", args).module("quic-io")`. No generated module code stands between the consumer and the package.

`scripts/consumer-check.sh` builds its consumer from a committed-tree snapshot outside the development checkout, using a compiler path the consumer owns. It covers a dependency-free leaf, a shared-dependency diamond, a real `fastmem` copy and set on macOS arm64, a cross-compile for Linux x86_64, the `quic-io` module, and a configurable `tracy` or `tls` build. It also exports the same tree twice and compares the results byte for byte.

## Alternatives considered

- Keep the wrapper and add a hand-written option and module table per package. This duplicates each `build.zig` and drifts whenever an upstream build input changes.
- Parse each `build.zig` more deeply and emit a richer wrapper. The parser still has to reproduce objects, C sources, macros and linkage, so it becomes a second build implementation.
- Export prebuilt static archives. Zig consumers need comptime configuration and target-specific dispatch, which an archive cannot preserve.
- Copy the whole package tree unmodified, including test and benchmark directories. This keeps build inputs intact but ships fixtures and benchmark data the consumer never uses.

## Open questions

- Which developer-only paths do the real `build.zig` files touch during configuration? A missing `b.path` target may be harmless until a dev step runs, but each package needs a check.
- How should a lazy dependency with a remote path, or a non-lazy dependency on a package outside `libs/`, be represented in the export set?
- Should an exported package keep the source package's fingerprint as its identity, or derive a new one that marks it as an export?
- Does any package register a step that eagerly resolves a test-only dependency, and if so, can that resolution move behind a lazy call without changing dev behavior?

## Decision

Accepted on 2026-11-25. Exported packages copy each library's real `build.zig` and production inputs and rewrite only local dependency paths; the exporter no longer generates a second build. An exported package keeps its source package's `build.zig.zon` fingerprint, because it is the same package without development files. The remaining open questions are implementation checks for the ticket, not owner decisions.
