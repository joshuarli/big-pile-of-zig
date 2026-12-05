Prefix: BPOZ
Next: 175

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

### BPOZ-119 · P2 · zxsh does not relay SIGTERM to a running command or clean up on cancellation

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/eval.zig runCommand; XSH docs/SPEC.md 12.1-12.3
- **Problem:** runCommand waits on its child with no signal owner. SIGTERM delivered to the zxsh process alone ends it while the `run` child, in the same process group, keeps running; XSH's cancellation and exit-status rules are not implemented. Found by the standards review of 6a3f294f.
- **Recommendation:** Probe the oracle's behavior for SIGTERM and SIGINT during `run` (delivery to the process versus its group, the child's fate, the exit status), then give the evaluator one signal owner that cancels and reaps the child and exits as XSH does, with paired-runner witnesses.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-156 · P2 · macOS Path.read_text hangs after a FIFO writer closes

- **Area:** zxsh filesystem I/O
- **Where:** apps/zxsh/src/eval.zig path_read_text and vendor/zio/src/io.zig fileReadStreamingImpl
- **Problem:** On macOS arm64 at bed4c30b, create a fresh FIFO named input and run a script containing let text = p"input".read_text()? followed by print $text. From a second process open input for writing, write the six bytes sample, and close it. XSH at 3b22d0a44 prints sample and exits 0. zxsh remains blocked past a two-second watchdog. A process sample shows the evaluator waiting in fileReadStreamingImpl and kqueue.poll. This also prevents a native test from completing normally when its FIFO writer closes.
- **Recommendation:** Trace data and EOF delivery for the named FIFO in the streaming reader. Add a bounded macOS regression that checks the bytes and normal process exit after the writer closes, and retains the no-writer timeout test.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-168 · P2 · Preserve nominal module identity across symlinked static imports

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/loader.zig:191–212, check.zig:2522–2536; Rust src/loader.rs:1362–1369
- **Problem:** Static imports of a file and a symlink to the same file in one resolution context get separate zxsh module indices. With apps/zxsh/parity/cases/enum-match-imported/{aliases,kinds}.xsh, create alias.xsh -> kinds.xsh and change the second import to use alias as right. At XSH 2c92eebef Rust exits 0; zxsh exits 2 with check.pattern-type and expected Kind, found Kind. The same-spelling paired witness cannot catch this.
- **Recommendation:** Match Rust canonical module identity without collapsing distinct modules or distinct Rust resolution contexts. Add paired enum and error-family symlink cases, with same-spelling and distinct-module controls.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-171 · P2 · Launch unchanged local commands with redirected I/O

- **Area:** XSH campaign Z3
- **Where:** core/tests/test-tr.xsh, core/tests/test-echo.xsh; libs/process
- **Problem:** The tr file passes 15 IDs in Rust but none in zxsh. Its run.text and run.status calls redirect binary stdin and check stdout and failure status. The prior echo slice has 10 native matches, but those do not prove the checked write and flush failure path.
- **Recommendation:** Match all 15 tr IDs without changing the fixtures. Preserve echo, true, and false matches and pair a checked echo output failure.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-172 · P2 · Match scoped directories and environments in local commands

- **Area:** XSH campaign Z3
- **Where:** core/tests/test-pwd.xsh; tests/xsh/generic-env-values.xsh; tests/xsh/optional-access-diagnostics.xsh
- **Problem:** pwd has three recorded macOS passes and no zxsh matches; the suite checks logical and physical cwd and behavior from a deleted cwd. Scoped cd and env remain explicit refusals in several carryovers.
- **Recommendation:** Match the three pwd IDs, then verify the unchanged scoped directory and environment consumers. Check cleanup and restoration on errors and return.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-173 · P2 · Match applet file and descriptor ownership

- **Area:** XSH campaign Z3
- **Where:** core/tests/test-bb-cat.xsh, core/tests/test-bb-head.xsh, core/tests/support/uu.xsh
- **Problem:** The two unchanged applet suites share a helper and have nine passing reference IDs but no recorded zxsh passes. Frontier labels include process.command_argv, raw Unix file I/O, descriptor redirection, and filesystem observations.
- **Recommendation:** Match all nine applet IDs; preserve byte order, short reads, and descriptor cleanup while keeping the shared helper unchanged.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-174 · P2 · Match child deadline and worker cancellation cleanup

- **Area:** XSH campaign Z3
- **Where:** core/tests/test-timeout.xsh, tests/xsh/par-map-stop.xsh, tests/xsh/error-resource-ownership.xsh; libs/process
- **Problem:** The three unchanged suites have 42 reference IDs and no zxsh matches. The frontier names spawn, run, within, and deferred expressions. Language-only worker witnesses do not cover child teardown.
- **Recommendation:** Match all 42 IDs with the original child status, escalation, and cleanup observations; start with the first missing capability in the timeout consumer.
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
- **Where:** build.zig:279-297; docs/consumer-export.md
- **Problem:** The docs step registers stdx, aho-corasick, bencode and http with https://example.invalid source URLs and the rev label integration. It does not document the other exported packages (docs/consumer-export.md counts 48) or point at their real source locations.
- **Recommendation:** Register the exported packages with stable repository URLs and rev labels, update the measured acquisition figures after the export correctness work, and keep docs/consumer-export.md aligned with the generated set.
- **Fix with:** none
- **Effort:** M

### BPOZ-106 · P3 · libs/sys lacks XSH's partition writers, block-device discovery and supervisor loop

- **Area:** XSH campaign Z6
- **Where:** libs/sys/README.md (Differences from XSH); libs/sys/src
- **Problem:** Device storage commands carry wire layouts and validation but no partition writers, fake-fixture replay or block-device discovery, and the Landlock/PID1 helpers do not fork, exec or own the supervisor's wait loop.
- **Recommendation:** Implement the operations the zxsh target's Linux scenarios call, cross-compiled and fixture-tested from macOS, and close runtime evidence on a real Linux host with the named capability.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-136 · P3 · zxsh: Unit values as data (Unit?, List[Unit], Unit arguments)

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/types.zig:244-247, verify.zig:103,160,359, infer.zig
- **Problem:** Blocked: the ticket authorizes a representation change only when a Z2 closing-set file needs it. The four current Unit-as-data frontier files are outside the fixed Z2 set; starting this work requires an owner-approved scope change or a later milestone that owns one of those consumers. The refusal is still reproduced at XSH 2c92eebef. Rust XSH types Unit as an ordinary value: `pure maybe(flag: Bool) { if flag { unit() } else { null } }` infers `Unit?`, and `pure box(value) { [value] }` accepts `box(unit())`. zxsh's typed IR rejects Unit in optionals and lists, and the verifier rejects Unit parameters, Unit value flow and Unit-call destinations. BPOZ-132 refuses these uses by name as `zxsh.unsupported` (a Unit value used as data).
- **Recommendation:** Give Unit a value representation in the typed IR and verifier (a zero-size value with a destination), then drop BPOZ-132's refusal. This changes the IR/verifier contract, so land it with verifier unit tests for each newly admitted shape. Start only when a closing-set file's frontier row names the refusal; until then it blocks nothing.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-169 · P3 · Match the pinned generic argument nesting limit

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/check.zig:19110–19119, types.zig:188; Rust src/runtime/eval/indexed/full/verify_schemes.rs:5404–5415
- **Problem:** At XSH 2c92eebef, make v0 = 0, nest list bindings let vN = [vN-1] through v139, then bind v140 = wrap(v139) with pure wrap(x) { [x] } and use v140. Rust exits 2 with compact.indexed-build: generic call argument nesting is too deep; zxsh exits 0. The 119-layer control passes both. The checked-argument walk limit (depth > 128) is distinct from the general type-depth or retired materialization-work witness.
- **Recommendation:** Find the accepted/rejected boundary with live-result controls, match the pinned refusal, and avoid narrowing the independent general type-depth contract.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-170 · P3 · Bind parity receipts to the exact reviewed source tree

- **Area:** XSH campaign Z3
- **Where:** scripts/zxsh-parity.py:718–732, docs/roadmap.md milestone gates
- **Problem:** Receipts record revision, dirty status and binary digest, but not the dirty tree or which tree produced each binary. The first final Z2 native/selection/sweep receipts name dirty 55a62369, so the receipts alone cannot qualify the exact reviewed tree.
- **Recommendation:** Record the reviewed tree ID, input manifest identities and candidate binary digests together, or require a clean-checkpoint gate run for milestone qualification. Add controls that distinguish a stale or different source tree.
- **Fix with:** none
- **Effort:** S

