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

## ZXSH orchestration controls

`scripts/qualification-xsh.sh scripts/test-zxsh-drift.xsh` tests the
Git-only threshold, exact text and JSON reports, selection drift, missing
inputs and INT/TERM cleanup. The static check runs its Git-free policy; the
offline checkout preparation runs the full controls before isolation.
`scripts/qualification-xsh.sh scripts/test-zxsh-checked-output.xsh` tests
14 byte and descriptor contracts, independent wrong-answer controls and signal
status. The static check runs these with the pinned Rust runtime as well.

`scripts/qualification-xsh.sh scripts/test-zxsh-reference-compare.xsh` tests
reference-event agreement, exact difference output, rejection of incomplete and
inconsistent ledgers, and the actual `compare-ci` entry point. Both reference
comparison commands run in pinned Rust XSH; the inventory generator and
original reference test inputs are unchanged.

The BPOZ-344 cutover removed two Python drivers and the old drift-only test:
`rg --files scripts -g '*.py' | wc -l` counts 24 Python files, of which 20
have `zxsh` in their paths. This is a file count, not a claim that the remaining
parity, build, inventory or fixture dependency closure is Python-free.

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
- The five `sys` cases whose probe prints `not-run: Linux-only observation normalized` are fixture-only in the qualification registry; a fixed not-run comparison is never behavior evidence. Capability-limited tests that print not-run and return success contribute zero executed work.
- `baskingspot/bs` is excluded; no compiler-conformance or bs dogfood lane exists.
- TLS tests use the native crypto backend and the owned Python 3.15 Rustls peer
  for TLS 1.2 interoperability.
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

## Qualification evidence

`docs/qualification.md` is the authoritative map from every contract case to
its implementation-driving runner, target and capabilities. The committed
registry is `tests/xsh-contract/registry.tsv`; `./zig build test-xsh-contract`
checks that it names every case and origin, records aggregate coverage and
rejects a fixed not-run marker in a required behavior case. Fixture validation
(`scripts/xsh-oracle.sh`) and behavior execution (the module runners) are
reported separately. `verify` invokes the required module runners, counts their
real output, and writes `qualification.json` with a status for every case and
`results.json` with the revision, host, target, compiler and execution
attestation. `testingx: N passed, F failed, S skipped` counts `N + F` minus
printed not-run lines, and build-summary `+- run test N pass (M total)` lines
count as executed tests. A fake not-run success counts as zero and fails a
required case.

`tests/xsh-contract/negative-controls.sh` proves the gate rejects a missing
runner, a fake not-run success and an unavailable required capability while
accepting legitimate skips and real runner output.
`BPOZ_QUALIFICATION_SEED=missing-runner VERIFY_EXECUTION=native ./zig build verify`
seeds the missing-runner case into the aggregate and must fail.
`.github/workflows/ci.yml` retains the Linux records and logs for the exact
revision.

`scripts/verify-linux-container.sh` reproduces the Linux gates on a macOS
host with OrbStack Docker: linux/arm64 classified native and linux/amd64
classified emulated (Rosetta). It uses `docker` from `PATH`; set `DOCKER` to
the OrbStack CLI path when it is not installed there. It builds the qualification target in `tests/peers/ssh/Dockerfile.openssh`,
mounts the owned Python runtime, and copies the checkout into the container.
The gate runs with the vendored Zig compiler and copies the `zig-out/verify`
records to the caller's output directory. The source must be a clean, fully committed
git checkout with a real `.git` directory (no uncommitted or untracked files;
a linked worktree's `.git` file is invalid inside the container), because
`verify` records HEAD and runs the lanes from a worktree of the committed
tree; the helper refuses anything else. On the linux/amd64 lane, Rosetta kills every
`zig build` invocation with `rosetta error: bss_size overflow` (SIGTRAP), so
the emulated record exists but no lane executes. x86_64 coverage comes from
the native CI runner.

`lint-proof` checks duplicate imports, a deprecated std name and malformed
source and then checks that lint passes after removing the fixtures. `offline-check` proves the
committed checkout works with empty caches, an external `zig` sentinel, and a
relocated path. It also checks rejection of a corrupted toolchain archive.

## Allocation failure

Every public function that allocates needs a test that fails each of its
allocations in turn. `std.testing.checkAllAllocationFailures` does this and
reports any memory that a failed call leaves behind:

```zig
fn decodeAndFree(gpa: std.mem.Allocator, text: []const u8) !void {
    var document = try decode(gpa, text);
    document.deinit();
}

test "a failed allocation leaves nothing behind" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, decodeAndFree, .{sample});
}
```

- Pick a sample whose lists grow while they hold strings, and one that is refused
  halfway. A small document can pass and still leave the leak in place.
- Do not write a loop over a fixed number of allocations: it stops before the
  later ones.
- Reserve the slot before you copy what goes into it: `ensureUnusedCapacity`,
  then `appendAssumeCapacity(try gpa.dupe(...))`.
- A function that may survive a failed allocation needs its own loop, which runs
  until no failure was induced, and a comment that says why.

`./zig build check` uses a cheap package-level source scan to flag allocating
packages without an allocation-failure test marker. A marker is not proof that
the test executes or covers every public allocating function; reviewers and
the native unit lanes still establish that. The checked-in
`scripts/allocation-test-debt` list records existing exceptions. CI compares
package names to the base revision, not just the count, so an entry can be
removed but never added or traded for another package.
