Prefix: BPOZ
Next: 96

`baskingspot/bs` stays out of scope; no experimental compiler lane is planned.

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
- **Where:** libs/quic/examples/hq.zig:626-658; scripts/offline-check.sh
- **Problem:** A macOS arm64 offline aggregate using Zig 0.17.1 failed the hq loopback case that drops two datagrams out of every five in each direction, with build seed 0xd7be2da6. The failure was in exchangeThrough reading the response. Running the QUIC package alone with the same sandbox and caches passed all 18 hq tests. Timing or another shared input is suspected, but the cause is unproven.
- **Recommendation:** Reproduce the failure with the aggregate under a controlled load, retain the failing relay trace, and repair the test or protocol behavior without removing the packet-loss scenario.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-92 · P2 · Process exchange polls with 1 ms sleeps, a writer thread and max_bytes preallocation

- **Area:** Bun supplement: process I/O
- **Where:** libs/process/src/root.zig:330-505 (WriteResult, collect)
- **Problem:** Each exchange spawns an OS thread that retries EAGAIN with 1 ms nanosleep, and the drain loop polls every descriptor with 1 ms Io.sleep. Each captured stream preallocates max_bytes + 1 (8 MiB default): 64 concurrent output() calls peak at about 1 GiB of allocator-live bytes on macOS arm64. Output of exactly max_bytes is reported truncated, while XSH flags only output past the limit.
- **Recommendation:** Service stdout, stderr and stdin from the calling task through one std.Io.Batch with the absolute deadline, grow capture buffers on demand up to max_bytes, and report truncation only past the limit. Keep the status owner, timeout and EPIPE policy unchanged and measure before and after.
- **Fix with:** none
- **Effort:** M

### BPOZ-93 · P2 · Extraction accepts only an in-memory archive and leaves its workspace limit uncharged

- **Area:** Bun supplement: bounded composition
- **Where:** libs/extract/src/extractor.zig:42-121; libs/extract/src/budget.zig:15
- **Problem:** extract.extract takes archive: []const u8 although its inner path is reader-based. XSH extracts from Path, Bytes and Stream[Bytes] inputs incrementally, so a path or process-stream archive must be read wholly into memory first. Limits.workspace_bytes is documented as reserved and is never charged.
- **Recommendation:** Expose a reader-based entry point with the slice API as a wrapper, charge the extraction fixed scratch against workspace_bytes without rejecting default calls, and extend the M2 and M3 consumers with an incremental source, short reads, a late corrupt trailer and cancellation.
- **Fix with:** none
- **Effort:** M

### BPOZ-95 · P2 · Add an optional SQLite library on the official amalgamation

- **Area:** Bun supplement: SQLite
- **Where:** libs/sqlite (new); vendor/sqlite (new); build/catalog.zig; build/graph_data.zig
- **Problem:** The supplement authorizes SQLite as the one new capability: an optional BPOZ library, kept out of XSH counts, milestone closures and existing state.
- **Recommendation:** Vendor a pinned current SQLite amalgamation, compile it with the bundled Zig, wrap it in a small explicit-ownership Zig API with bounded lock waits and interruption, test persistence, rollback, contention and cancellation, and add an exported-package consumer.
- **Fix with:** none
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

### BPOZ-94 · P3 · Linux file copy uses only buffered positional I/O where XSH uses copy_file_range

- **Area:** Bun supplement: file copy
- **Where:** libs/rootfs/src/transfer.zig:221-276 (copyData, copyRange)
- **Problem:** rootfs.transfer.copyData copies every data extent through a 64 KiB userspace buffer with pread and pwrite. XSH at the baseline copies Linux data extents with copy_file_range and falls back to a 64 KiB pread/pwrite loop.
- **Recommendation:** Add a bounded per-extent copy_file_range path on Linux with explicit offsets and cancellation between calls, a per-transfer fallback that resumes at the current offset, real errors propagated, and a forced-fallback seam for tests. Measure on a Linux host.
- **Fix with:** none
- **Effort:** M

