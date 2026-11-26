Prefix: BPOZ
Next: 87

`baskingspot/bs` stays out of scope; no experimental compiler lane is planned.

### BPOZ-73 · P1 · Qualification claims overstate what gates prove; contract-case mapping and negative controls are missing

- **Area:** XSH foundation repair
- **Where:** docs/roadmap.md; docs/testing.md; scripts/verify.sh; tests/xsh-contract/pilot_test.zig; scripts/gate.sh; .github/workflows
- **Problem:** Reviewed revision 4626b36e marks M0-M4 done, but implementation presence, contract behavior, independent interoperability, native platform qualification and production approval are conflated. The root test-xsh-contract lane is a pilot; some recorded cases compare a fixed not-run string; capability-limited tests can print not-run and return success; verify has no negative controls proving a broken required behavior fails the gate; GitHub has zero Actions runs and no active workflow.
- **Recommendation:** Authoritative docs mapping each required contract case to its implementation-driving runner, supported target and required capabilities. Report fixture validation separately from behavior execution. Missing capability produces a real skip/unavailable outcome; a required readiness profile fails if coverage is unavailable. Make aggregate invoke the real contract runners, fail on required cases with no runner or no execution, and add narrow negative controls where a deliberately broken required behavior makes the gate fail. Fix verify accounting so executed work is counted from real runner output; keep unrelated existing failures visible. Add active root automation retaining structured results tied to the exact revision and compiler identity. Do not close on manually printed PASS messages.
- **Fix with:** architect
- **Effort:** L

### BPOZ-85 · P1 · M1 fs-tool uses an unprefixed xattr name that Linux rejects

- **Area:** XSH foundation repair
- **Where:** tests/gates/M1/fs-tool/src/main.zig:23,70,103
- **Problem:** Native linux/arm64 M1 gate qualification failed for a real reason: the consumer sets and reads xattr name 'bpoz.gate' without a namespace, which Linux rejects with ENOTSUP. The gate passed on macOS because macOS has no xattr namespaces. BPOZ-83 recorded this as a visible failure rather than hiding it.
- **Recommendation:** Use a valid Linux xattr namespace (for example user.bpoz.gate) while keeping the gate's contract, verify the attribute is read back with the exact value on macOS and native linux/arm64, and keep the failure visible in evidence until it passes on both. Do not remove the xattr assertion to obtain a green result.
- **Fix with:** code
- **Effort:** S

### BPOZ-86 · P1 · offline-check fails deterministically on rootfs metadata setuid preservation

- **Area:** XSH foundation repair
- **Where:** libs/rootfs/src/preservation.zig:103-106; libs/rootfs/tests/xsh_contract.zig:292-324; tests/xsh-contract/rootfs/metadata-preserve-attributes; scripts/offline-check.sh
- **Problem:** Both offline-check runs fail at xsh_contract.test.recorded rootfs cases replay against the confined implementation: metadata-preserve-attributes expects six true lines but observes true,true,false,true,true,true. The third line is (stat.permissions.toMode() & 0o7777) == 0o4750; preservation.apply drops setuid/setgid (0o6000) when policy is .copy and sameOwner is false, which happens in the sandboxed git-archive snapshot but not in the ordinary working-tree test. The failure is pre-existing at 36227dae and must stay visible, not be removed from coverage.
- **Recommendation:** Diagnose with a deterministic probe why owner comparison differs in the sandboxed snapshot and whether the XSH baseline preserves setuid on a same-owner copy. Fix the root cause so offline-check passes deterministically in both checkout and relocated phases without weakening the metadata case or changing the XSH baseline. Record the exact observation and the capability boundary if a host cannot preserve setuid.
- **Fix with:** code
- **Effort:** M

### BPOZ-11 · P2 · Native crypto technical qualification complete; owner production sign-off pending

- **Area:** XSH campaign M3
- **Where:** build.zig:5,18; libs/tls/build.zig:48-54,85-121; libs/tls/PRODUCTION_READINESS.md; libs/tls/src/crypto; docs/architecture.md; laputa-systems/graviola@6c51949
- **Problem:** The technical evidence for BPOZ-11 is now recorded on main: 4742 Wycheproof pass / 0 fail / 294 skip, 3611 graviola differential agreements, a Welch timing screen with 0 leaks, Ed25519 CertificateVerify, ReleaseFast benchmarks, and a native-root default that refuses libcrypto in release profiles. The roadmap decision requires the pure-Zig native backend for production, but the owner has not granted production approval. Formal dudect is unavailable on this host; no third-party audit or Linux native host run was performed.
- **Recommendation:** Owner reviews libs/tls/QUALIFICATION_EVIDENCE.md and the merged qualification lanes, then either grants production sign-off explicitly or records the remaining concerns. This ticket stays open until that decision; do not close on implementation presence or recorded counts alone.
- **Fix with:** architect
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

### BPOZ-82 · P2 · M1 and M3 milestone scenarios do not exercise the contracts their success lines claim

- **Area:** XSH foundation repair
- **Where:** tests/gates/M1/transformer/src/main.zig; tests/gates/M3/downloader/src/main.zig
- **Problem:** M1 reads the entire source into memory and decodes a fixed in-memory string, so streaming and backpressure are not exercised. M3 drains the response body before aborting and issues sequential requests, so cancellation with a surviving sibling is not exercised; DNS results, trust admission and a single absolute deadline are not shown to drive the composed transfer. Some recorded sys cases compare a fixed not-run string.
- **Recommendation:** Make M1 exercise real reader-backed incremental behavior with no consumption at construction, bounded lookahead, first record before EOF, late malformed failure, backpressure and cleanup after early drop. Make M3 feed DNS into the connection, apply trust admission to the actual peer chain, carry one absolute deadline, run overlapping h2 streams and cancel one mid-body while a sibling continues, and verify changed peer identity and partial extraction cleanup. Audit success text against observable assertions and separate disconnected component checks from composed-transfer evidence.
- **Fix with:** code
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

