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

The full unit run passes with nonzero executed tests in every registered root.
Test counts were captured from `testingx` summaries in the per-module logs kept
during migration; the current aggregate is reported by `./zig build verify`.
`lint-proof` injects two duplicate-import violations (one in a library, one in the
linter), confirms that root lint reports Z007 in both files, then restores the clean
tree. `offline-check` proves the checkout works with an external `zig` sentinel,
empty caches, a relocated path, and a deliberately corrupted toolchain archive.
