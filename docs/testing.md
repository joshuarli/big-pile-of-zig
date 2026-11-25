# Test accounting

## Pyramid

| Tier | Location | What it covers |
| --- | --- | --- |
| Static | `scripts/check.sh`, `./zig build graph`, `lint` | pin, local deps, no brand assets, module graph, source rules |
| Unit | each `libs/*/test/*`, `src/**` tests, `tools/*` tests | algorithms, parsers, malformed inputs, fixture replay, lint rules |
| Component | `tests/component.zig` | gzip roundtrip feeding an Aho-Corasick search in one buffer |
| Integration | `tests/integration.zig`, HTTP `test-integration` | zstd and Unicode handling, HTTP/1 and HTTP/2 engines on loopback, and the HTTP TLS adapter |
| End-to-end | `tests/e2e.zig`, HTTP `test-e2e`, `export-check`, `offline-check` | compression and search smoke test, HTTP/3 requests over loopback QUIC/TLS, external consumer, relocated checkout |
| Named extra lanes | `fuzz`, `bench`, `test-native-tools`, `lint-proof` | fuzz targets, benchmarks, Linux-only checks, dogfood wiring |

Each module keeps its own test executable. `testingx` supplies the plain-text
runner; the built-in runner remains available for fuzz mode. Fixture-relative tests
in `tls` and `docgen` set their run cwd to their package root.

`./zig build test-integration -Dmodule=http` and
`./zig build test-e2e -Dmodule=http` run the protocol tests without the root
cross-module suites. HTTP's standalone `test` step runs all three HTTP tiers.

## Inherited guards and dispositions

- Every `if (b.pkg_hash.len != 0) return;` early return was removed from active
  package `build.zig` files. Path dependencies have a package hash, so the guard
  silently omitted test registration; all intended roots now register.
- `uring` tests are Linux-only. On macOS the root reports a skip rather than
  compiling Linux `io_uring` code against Darwin headers.
- `fastmem` ELF export and x86 dispatch checks require Linux and `llvm-objdump`;
  they moved to `test-native-tools`. Its C benchmark requires the Linux link map
  and is registered only on Linux. The pure-Zig module tests run everywhere.
- Zig 0.17 removed `**` array repetition. Byte fixtures were converted to a local
  `repeat` helper or `@splat`; no test case was deleted for that change.
- `@hasDecl` now sees only `pub` declarations. A file-scope test helper in
  `image/src/Decoder.zig` was made public so its trailer hook is still detected.
- Brand images were deleted. Codec corpus images under `libs/image/corpus/` are
  decoding fixtures, not branding, and remain.
- `baskingspot/bs` is excluded; no compiler-conformance or bs dogfood lane exists.
- TLS tests use the host's OpenSSL through pkg-config. Native crypto remains a
  development backend; a pinned local production backend is an open blocker.
- Fuzz lanes preserve their seeds and reproducer artifacts; corpus replay is not
  counted as mutation fuzzing. Long fuzzing, external oracles and cloud lanes are
  named extra lanes, not part of the offline gate.

## Evidence

`VERIFY_EXECUTION=native ./zig build verify` requires `jaq` and runs the required
lanes in a temporary checkout of HEAD. It writes one
`zig-out/verify/run.*/results.json` and the corresponding lane logs per run.
The record includes the commit, host, the compiler's native target and
version, the selected `-Dcrypto` option (`auto` allows header detection),
and whether the run executed `native`ly or `emulated`. The execution
classification is a required caller attestation — the second argument to
`scripts/verify.sh` or the `VERIFY_EXECUTION` environment variable — because
a containerized x86_64 compiler cannot reliably self-classify Rosetta
emulation; verify refuses to run without a valid value. Each lane records
its exit status and the executed test count from runner output or the
executed subprocess count from the build summary.
A failed lane or zero executed work makes `verify` fail.

`scripts/verify-linux-container.sh` reproduces the Linux gates on a macOS
host with OrbStack Docker: linux/arm64 classified native and linux/amd64
classified emulated (Rosetta). It uses `docker` from `PATH`; set `DOCKER` to
the OrbStack CLI path when it is not installed there. It copies the given
checkout into a
disposable container created from the digest-pinned `alpine:3.23` image,
installs only the lane prerequisites
(`git`, `python3`, `jaq`, `ripgrep`, OpenSSL, pkgconf) — the compiler stays
the vendored toolchain — and copies the `zig-out/verify` records back to a
caller-chosen output directory. The source must be a clean, fully committed
git checkout with a real `.git` directory (no uncommitted or untracked files;
a linked worktree's `.git` file is invalid inside the container), because
`verify` records HEAD and runs the lanes from a worktree of the committed
tree; the helper refuses anything else. On the linux/amd64 lane, Rosetta kills every
`zig build` invocation with `rosetta error: bss_size overflow` (SIGTRAP), so
the emulated record exists but no lane executes; a real x86_64 host is still
required for x86_64 coverage.

`lint-proof` checks duplicate imports and malformed source and then checks
that lint passes after removing the fixtures. `offline-check` proves the
committed checkout works with empty caches, an external `zig` sentinel, and a
relocated path. It also checks rejection of a corrupted toolchain archive.
