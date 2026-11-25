Prefix: BPOZ
Next: 25

`baskingspot/bs` stays out of scope; no experimental compiler lane is planned.
### BPOZ-1 · P1 · Exported packages drop production build behavior, so tf cannot consume fastmem or multi-module packages

- **Area:** Consumer exports
- **Where:** scripts/export.py:10-45,85-122; libs/fastmem/build.zig:58-170,213-251; libs/tracy/build.zig:98-142; libs/tls/build.zig:69-148; libs/quic/build.zig:16-84; scripts/consumer-check.sh:13-74
- **Problem:** The exporter writes a uniform wrapper around src/root.zig from regex-inferred dependencies and module names. It omits fastmem_options and the target-specific dispatch objects, tracy_options and the vendored C client, tls build_options and its crypto wiring and extra modules, and exports only quic instead of quic, quic-tls and quic-io. Dependency paths resolve against the process cwd at scripts/export.py:25 instead of the manifest parent. Unproven in this session beyond source reading and the review's isolated reproduction: no external fastmem operation has been built or run.
- **Recommendation:** Share each package's real production build logic between the development checkout and exported consumption: copy the actual build inputs and rewrite only the local dependency paths. Preserve module names, source roots, options, resources, foreign sources, linkage and feature propagation. Acceptance: an external consumer outside the development checkout imports and exercises fastmem on macOS arm64, cross-compiles for Linux x86_64, consumes quic-io, and builds configurable tracy and tls modules, with the original target and dispatch settings visible in the exported build.
- **Fix with:** architect
- **Effort:** L
- **Design:** docs/rfc/BPOZ-1-consumer-export-build-semantics.md

### BPOZ-5 · P2 · External consumer proof runs inside the development checkout with its compiler

- **Area:** Consumer exports and verification
- **Where:** scripts/consumer-check.sh:1-94; build.zig:46-55
- **Problem:** The consumer is created under the original repository's .work and invokes the original repository's launcher. The four selected packages also avoid fastmem options, generated option modules, configurable backends and multi-module packages. The small measured payload proves that closure only, not that the 24 generated packages are usable.
- **Recommendation:** Build the consumer from a committed-tree snapshot outside the development graph, using a compiler path owned by the consumer, and cover the fastmem, multi-module and configurable cases. Keep the acquisition checks that reject escapes and compiler payloads.
- **Fix with:** isolate-effects
- **Effort:** M

### BPOZ-11 · P2 · Default crypto selection is host-dependent with no pinned production backend

- **Area:** Crypto and CI
- **Where:** build.zig:5,18; libs/tls/build.zig:48-54,85-121; docs/architecture.md
- **Problem:** The root defaults to crypto=.auto, so TLS translates headers and links libcrypto from the host. A macOS arm64 probe built AWS-LC 5.15.0 with the ztls recipe pinned at 4acfdd9f4669d81bce21a6928ce47049fbab15d0, selected it through PKG_CONFIG_LIBDIR, and passed the TLS lane with 1066 tests and eight skips. The repository still lacks vendored build inputs and native Linux qualification.
- **Recommendation:** Make backend selection deterministic at the root, then finish one pinned production backend, OpenSSL or AWS-LC, with its build inputs vendored and its selection recorded in the results file.
- **Fix with:** architect
- **Effort:** L

### BPOZ-12 · P2 · Native gates ran only on macOS arm64

- **Area:** Crypto and CI
- **Where:** docs/architecture.md host matrix; TODO.md (previous open work)
- **Problem:** The bundled Linux aarch64 compiler ran natively in an Alpine 3.23.8 VM. ./zig build test-unit -Dmodule=uring --summary all passed all 31 tests. The fastmem lane failed the libc resolution case tracked in BPOZ-22. The x86_64 launcher and signature path ran under emulation, and native x86_64 coverage still needs a host.
- **Recommendation:** Run the native gates on Linux x86_64 and Linux aarch64 hosts and record the results in the structured evidence file with host, target, backend and compiler.
- **Fix with:** none
- **Effort:** L

### BPOZ-14 · P2 · The repository has no active root CI workflow

- **Area:** Crypto and CI
- **Where:** .github/workflows (no active root workflow in commit 1f48184); docs/architecture.md
- **Problem:** Imported workflows under library directories do not provide repository-level CI. A passing local run is not checked on a clean Linux host, and no lane result is bound to a push.
- **Recommendation:** Add a root workflow that runs the committed-tree offline gate and, once Linux hosts are available, the native lanes, recording the structured results file as an artifact. This is filed for a later owner-directed change; no workflow was edited in the current pass.
- **Fix with:** none
- **Effort:** M

### BPOZ-21 · P2 · HTTP/3 frame mutation failure is reported as a successful build

- **Area:** HTTP fuzzing
- **Where:** libs/http/src/h3/frame.zig:431; libs/http/build.zig:403; docs/commands.md
- **Problem:** On macOS arm64 with Zig 0.17.1, ./zig build fuzz -Dmodule=http -Doptimize=ReleaseSafe --fuzz=10K --summary all reported expected 54, found 42 in h3.frame.test.fuzz parse against a bounded model, saved a crash input, then exited zero and reported 600/600 corpus tests passed. The test used seed 0x1d4ef92a. The model mismatch and its production significance still need diagnosis.
- **Recommendation:** Isolate the frame-model disagreement and retain a deterministic regression. Make the mutation lane report a nonzero outcome when a target fails, and verify that corpus replay continues to report its own result.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-22 · P2 · Fastmem libc resolution test fails on Linux aarch64 with musl

- **Area:** Native verification
- **Where:** libs/fastmem/src/bench_fastmem.zig:193; docs/architecture.md
- **Problem:** In an Alpine 3.23.8 aarch64 VM on an arm64 host, ./zig build test-unit -Dmodule=fastmem --summary all failed bench_fastmem.test.resolution rejects executable glibc and libc builtins. The affected artifact passed eight tests and skipped one. The same compiler bundle ran the uring unit lane successfully.
- **Recommendation:** Reproduce on Linux aarch64 with the bundled Zig. Identify whether the resolver or its fixture depends on glibc, correct the contract and retain coverage for both musl and glibc.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-24 · P2 · QUIC loss-recovery test failed during the fresh offline aggregate

- **Area:** QUIC verification
- **Where:** libs/quic/examples/hq.zig:626-658; scripts/offline-check.sh
- **Problem:** A macOS arm64 offline aggregate using Zig 0.17.1 failed the hq loopback case that drops two datagrams out of every five in each direction, with build seed 0xd7be2da6. The failure was in exchangeThrough reading the response. Running the QUIC package alone with the same sandbox and caches passed all 18 hq tests. Timing or another shared input is suspected, but the cause is unproven.
- **Recommendation:** Reproduce the failure with the aggregate under a controlled load, retain the failing relay trace, and repair the test or protocol behavior without removing the packet-loss scenario.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-15 · P3 · Archive-based consumer route with URL and hash is unverified

- **Area:** Consumer exports
- **Where:** docs/consumer-export.md:39-44; TODO.md (previous open work)
- **Problem:** Exports use relative path dependencies, which suits a vendored consumer of a private development repository. Fetching immutable archives with URL plus hash needs a public artifact host and has not been exercised.
- **Recommendation:** Once a public artifact host exists, publish one exported package, fetch it by URL and hash from a separate consumer, and document the route in docs/consumer-export.md.
- **Fix with:** none
- **Effort:** M

### BPOZ-17 · P3 · Curated lint-rule backlog for imported sources is unfinished

- **Area:** Lint gate
- **Where:** docs/lint.md; TODO.md (previous open work)
- **Problem:** The root lint gate enables a reduced rule set. The imported sources have not been brought under the full curated rule set, so the gate cannot be tightened yet.
- **Recommendation:** Work the rule backlog per package, then tighten the root rule list in one reviewed change with a before and after finding count.
- **Fix with:** none
- **Effort:** L

### BPOZ-18 · P3 · Documentation covers four packages with placeholder source URLs

- **Area:** Docs
- **Where:** build.zig:123-141; docs/consumer-export.md
- **Problem:** The docs step registers stdx, aho-corasick, bencode and http with https://example.invalid source URLs and the rev label integration. It does not document the 24 exported packages or point at their real source locations.
- **Recommendation:** Register the exported packages with stable repository URLs and rev labels, update the measured acquisition figures after the export correctness work, and keep docs/consumer-export.md aligned with the generated set.
- **Fix with:** none
- **Effort:** M

### BPOZ-23 · P3 · Standalone encoding benchmark still uses the old Zig optimize enum

- **Area:** Auxiliary verification
- **Where:** libs/encoding/bench/build.zig:11-15; scripts/aux-check.sh
- **Problem:** ./scripts/aux-check.sh --allow-fetch encoding-bench acquires its pinned dependencies but fails to compile build.zig with Zig 0.17.1. There is no field named ReleaseFast in lang.Optimize. The separate encoding-comptime check passed 120 tests.
- **Recommendation:** Port the standalone benchmark to the repository compiler pin while preserving its optimize option and prove that the auxiliary lane installs the benchmark driver.
- **Fix with:** none
- **Effort:** S
