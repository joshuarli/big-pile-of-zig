Prefix: BPOZ
Next: 107

`baskingspot/bs` stays out of scope; no experimental compiler lane is planned.

### BPOZ-97 · P1 · Z0: zxsh compatibility target is not frozen or inventoried

- **Area:** XSH campaign Z0
- **Where:** docs/roadmap.md (zxsh campaign); tests/xsh-contract/registry.tsv; ~/repos/laputa-systems/xsh at 95e01dd771da23df72c5e6231a18ddd18e0716b1
- **Problem:** Rust XSH 95e01dd7 is 108 commits ahead of the foundation oracle 88c37ad6 and adds a SQLite module. No manifest records the zxsh target's public APIs, test IDs, core/*.xsh and core/lib/*.xsh commands, xsht tool surface or per-case platform requirements, and the foundation cases have not been classified against the 88c37ad6..95e01dd7 delta.
- **Recommendation:** Commit a target manifest under apps/zxsh pinning both revisions and listing the surface with stable IDs and platform requirements. Classify each changed behavior between the pins as unchanged, changed or new for the foundation registry, and update affected cases deliberately with oracle evidence at the new pin, keeping 88c37ad6 provenance for unchanged ones.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-98 · P1 · Z0: no revision-bound native macOS qualification receipt since e7e91054

- **Area:** XSH campaign Z0
- **Where:** .github/workflows/qualification.yml; docs/qualification.md
- **Problem:** Every qualification workflow run from e7e91054 through c62c2e3c ended within seconds with no steps; the job annotation says the job was not started because account payments failed or the spending limit needs raising. docs/qualification.md also still says 154 cases (143 required) where the registry has 156 (145 required, 11 supplementary).
- **Recommendation:** Run VERIFY_EXECUTION=native ./zig build verify on native macOS arm64 at the Z0 starting revision and record the revision, compiler and result in docs/qualification.md. Rerun the workflow once the owner restores Actions billing.
- **Fix with:** root-cause
- **Effort:** S

### BPOZ-99 · P1 · Z0: Rust XSH reference run on macOS has no recorded failures and skips

- **Area:** XSH campaign Z0
- **Where:** scripts/xsh-oracle.sh; ~/repos/laputa-systems/xsh docs/TESTING.md at 95e01dd7
- **Problem:** The oracle script builds only the foundation baseline 88c37ad6. Nothing records how Rust XSH 95e01dd7's own corpus behaves on this macOS arm64 host, so a reference failure or host skip could later be misattributed to zxsh.
- **Recommendation:** Build XSH 95e01dd7 in a .work worktree, run its corpus through xsht on native macOS, and commit the per-test pass, fail and skip record with host, toolchain and revision alongside the target manifest. Keep 88c37ad6 buildable for the foundation cases.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-100 · P1 · Z0: apps/zxsh has no build wiring or isolated product build

- **Area:** XSH campaign Z0
- **Where:** apps/zxsh (new); build.zig; scripts/export.py; libs/sys/build.zig; libs/posix-regex/build.zig; libs/yaml/build.zig
- **Problem:** No apps/ tree exists. Nothing proves zxsh builds from exported BPOZ packages alone: libs/sys/build.zig carries test-only dependencies and external fixture paths, libs/posix-regex/build.zig reads C inputs outside its package, and YAML's development wiring has not been checked from an export.
- **Recommendation:** Add apps/zxsh with a minimal executable and a build step that copies it and its selected exported package closure outside the checkout, denies access to the original tree, and builds and runs it with fresh caches. Repair each package's export seam when that package becomes a real zxsh dependency, with an export-check regression. libs/* must never depend on apps/.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-101 · P1 · Z0: no paired runner compares Rust XSH and zxsh on the same case

- **Area:** XSH campaign Z0
- **Where:** scripts/xsh-oracle.sh; apps/zxsh (new)
- **Problem:** xsh-oracle.sh records reference observations only. Rust xsht enumerates and runs the corpus but cannot substitute a Zig evaluator, and nested test helpers and shebangs would still invoke the Rust binary.
- **Recommendation:** Build a runner that gives the reference and candidate equivalent fresh state, a watchdog, bounded output and owned cleanup, and compares stdout, stderr, exit status, file effects and leftover processes and descriptors. Negative controls must show it fails on a wrong result, a missing case, a hang and a nested helper that silently invokes the reference.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-102 · P1 · Z1: zxsh cannot check, lower, verify and execute any XSH program

- **Area:** XSH campaign Z1
- **Where:** apps/zxsh; ~/repos/laputa-systems/xsh docs/ARCHITECTURE.md at 95e01dd7
- **Problem:** Rust XSH parses with retained source structure, checks the whole program, publishes semantic facts, lowers them to indexed IR, verifies that IR and executes only the verified program. zxsh has none of these stages.
- **Recommendation:** Implement all five stages for a small instruction set end to end and grow them together. Acceptance: supported scripts match Rust through the paired runner; a program with an invalid later declaration runs no earlier print or file write; deliberately malformed indexed programs are rejected by the verifier before execution; diagnostics match Rust for the supported rejections.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-11 · P2 · Native crypto technical qualification complete; owner production sign-off pending

- **Area:** XSH campaign M3
- **Where:** build.zig:5,18; libs/tls/build.zig:48-54,85-121; libs/tls/PRODUCTION_READINESS.md; libs/tls/src/crypto; docs/architecture.md; laputa-systems/graviola@6c51949
- **Problem:** The technical evidence for BPOZ-11 is now recorded on main: 4742 Wycheproof pass / 0 fail / 294 skip, 3611 graviola differential agreements, a Welch timing screen with 0 leaks, Ed25519 CertificateVerify, ReleaseFast benchmarks, and a native-root default that refuses libcrypto in release profiles. The roadmap decision requires the pure-Zig native backend for production, but the owner has not granted production approval. Formal dudect is unavailable on this host; no third-party audit or Linux native host run was performed.
- **Recommendation:** Owner reviews libs/tls/QUALIFICATION_EVIDENCE.md and the merged qualification lanes, then either grants production sign-off explicitly or records the remaining concerns. This ticket stays open until that decision; do not close on implementation presence or recorded counts alone.
- **Fix with:** architect
- **Effort:** L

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
- **Where:** libs/quic/examples/hq.zig:626-658; libs/quic/src/io/Core.zig:1323-1344; scripts/offline-check.sh
- **Problem:** A macOS arm64 offline aggregate using Zig 0.17.1 failed the hq loopback case that drops two datagrams out of every five in each direction, with build seed 0xd7be2da6. The failure was in exchangeThrough reading the response. Running the QUIC package alone with the same sandbox and caches passed all 18 hq tests. Timing or another shared input is suspected, but the cause is unproven. A second occurrence at dd0af823 (seed 0x6103e5ec): the offline aggregate failed libs/quic/src/io/Core.zig:1344, 'RFC 9002 §6.1.2, a loss timer's STREAM data leaves in the same turn', expected .loss, found .none, consistent with the time threshold already elapsing before the acknowledgement under load. The package alone passed 8 of 8 runs.
- **Recommendation:** Reproduce the failure with the aggregate under a controlled load, retain the failing relay trace, and repair the test or protocol behavior without removing the packet-loss scenario.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-103 · P2 · Process capture overflow is only visible after collection ends

- **Area:** XSH campaign Z3
- **Where:** libs/process/src/root.zig; libs/process/README.md (Differences from XSH)
- **Problem:** BPOZ keeps draining and discarding output past the capture limit and reports truncation when collection finishes. XSH kills the process group and fails with capture-limit, so a zxsh wrapper that checks the final flag never returns for a child that writes forever. Timeout kill policy and the ENOEXEC fallback through /bin/sh are also absent.
- **Recommendation:** Add an overflow notification or equivalent bounded mechanism that lets the caller apply XSH's group-kill policy promptly, adapt timeout escalation, and decide ENOEXEC fallback, each with an XSH-witnessed test including an unbounded writer.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-104 · P2 · SQLite wrapper does not implement XSH's sqlite module contract

- **Area:** XSH campaign Z4
- **Where:** libs/sqlite/src/root.zig; libs/sqlite/README.md; ~/repos/laputa-systems/xsh docs/SPEC.md#sqlite at 95e01dd7; vendor/sqlite3
- **Problem:** XSH 95e01dd7 defaults to a 5 s busy timeout and enables foreign keys; execute rejects result-producing statements before stepping; whitespace and comments may follow the one statement; results are owned and capped at 1,000,000 cells; a caught statement error does not roll back the transaction; aliases share close state; scope cleanup never commits. libs/sqlite defaults to a 0 ms busy timeout, returns borrowed rows, treats any tail as MultipleStatements, and its engine compile options have not been compared with XSH's bundled SQLite.
- **Recommendation:** Implement the module in a zxsh adapter over libs/sqlite, changing the wrapper only where a mechanism is missing (for example tail classification), and port XSH's sqlite tests through the paired runner. Compare compile options and record every difference.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-105 · P2 · Verified extraction lacks XSH's formats, codecs, ownership and special files

- **Area:** XSH campaign Z4
- **Where:** libs/extract/README.md (Differences from XSH); libs/extract/src
- **Problem:** The verified entry point accepts TAR with plain or gzip input only. ZIP, the other outer codecs, ownership = .apply and special = .create are refused, all of which XSH supports.
- **Recommendation:** Close each difference with the XSH archive corpus at the zxsh target as the witness, keeping validation before publication.
- **Fix with:** reference-parity
- **Effort:** L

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

### BPOZ-106 · P3 · libs/sys lacks XSH's partition writers, block-device discovery and supervisor loop

- **Area:** XSH campaign Z6
- **Where:** libs/sys/README.md (Differences from XSH); libs/sys/src
- **Problem:** Device storage commands carry wire layouts and validation but no partition writers, fake-fixture replay or block-device discovery, and the Landlock/PID1 helpers do not fork, exec or own the supervisor's wait loop.
- **Recommendation:** Implement the operations the zxsh target's Linux scenarios call, cross-compiled and fixture-tested from macOS, and close runtime evidence on a real Linux host with the named capability.
- **Fix with:** reference-parity
- **Effort:** L

