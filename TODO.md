Prefix: BPOZ
Next: 194

`baskingspot/bs` stays out of scope; no experimental compiler lane is planned.

### BPOZ-182 · P1 · Make the lane build and test loop efficient across worktrees

- **Area:** Campaign tooling
- **Where:** zig launcher, build.zig, apps/zxsh/build.zig, scripts/zxsh-parity.py
- **Problem:** Measured 2026-12-05 on a 10-core Mac with a dozen lanes: a fresh worktree at the commit the integration checkout had built, sharing ZIG_LOCAL_CACHE_DIR, took 147 s for its first zxsh build against 5 s for an in-place rebuild, so identical sources in another worktree miss the Zig cache. Every edit recompiles zxsh as one unit. Load average reached 80 and the full gate took over 25 minutes instead of 14. The owner asks whether `kache` can cache Zig compilation and whether the worktree optimizations of the custom git build apply.
- **Recommendation:** Measure the loop (first build, rebuild after one edit, test binary, app tests, paired selection, progress gate), find why a second worktree misses and make it hit, evaluate the self-hosted backend and incremental compilation for the development loop, evaluate kache for Zig, and parallelize or reuse runner work where that is safe. Gates keep building and checking exactly what they do now.
- **Fix with:** make-it-fast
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

### BPOZ-156 · P2 · macOS Path.read_text hangs after a FIFO writer closes

- **Area:** zxsh filesystem I/O
- **Where:** apps/zxsh/src/eval.zig path_read_text and vendor/zio/src/io.zig fileReadStreamingImpl
- **Problem:** On macOS arm64 at bed4c30b, create a fresh FIFO named input and run a script containing let text = p"input".read_text()? followed by print $text. From a second process open input for writing, write the six bytes sample, and close it. XSH at 3b22d0a44 prints sample and exits 0. zxsh remains blocked past a two-second watchdog. A process sample shows the evaluator waiting in fileReadStreamingImpl and kqueue.poll. This also prevents a native test from completing normally when its FIFO writer closes.
- **Recommendation:** Trace data and EOF delivery for the named FIFO in the streaming reader. Add a bounded macOS regression that checks the bytes and normal process exit after the writer closes, and retains the no-writer timeout test.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-171 · P2 · Launch unchanged local commands with redirected I/O

- **Area:** XSH campaign Z3
- **Where:** core/tests/test-tr.xsh, core/tests/test-echo.xsh; libs/process
- **Problem:** The tr file passes 15 IDs in Rust but none in zxsh. Its run.text and run.status calls redirect binary stdin and check stdout and failure status. The prior echo slice has 10 native matches, but those do not prove the checked write and flush failure path. Found by BPOZ-103 at 2c92eebef: plain `run NAME=value ...`, `run --accept=...` and `run --cpumax=...` take that word as the program name where Rust applies the option or overlay; and a file without the execute bit gives `spawn: AccessDenied` where Rust reports `not-executable` from its executable lookup before spawning.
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

### BPOZ-183 · P2 · Frontier and native runs time out under load on slow test files

- **Area:** Campaign tooling
- **Where:** scripts/zxsh-parity.py CHECK_TIMEOUT, TEST_TIMEOUT; core/tests/test-uniq.xsh; tests/xsh/diagnostic-rendering.xsh
- **Problem:** With the machine saturated, the 2026-12-05 gate on main failed only because `zxsht` exceeded the 60 s per-file limit on core/tests/test-uniq.xsh and tests/xsh/diagnostic-rendering.xsh, which recorded a false gap. Run alone at load 30, test-uniq takes 44 to 52 s, so it sits close to the limit even without contention. A lane also saw `native: cannot map captured test root` on test-uniq with TMPDIR inside its worktree.
- **Recommendation:** Find why zxsht needs 44 s for test-uniq (compare Rust xsht on the same file) and fix the cause in zxsh if it is a product cost. Make the runner distinguish a load timeout from a result so it cannot write a gap from one. Reproduce and fix the test-root mapping error.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-184 · P2 · A typed error constructor is refused as the failure of an [error] proc

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig; dev/source_metrics.xsh:63
- **Problem:** Found by BPOZ-177 at 2c92eebef: `proc invalid(...) [error] { Err(MetricError.Invalid(...)) }` gets check.type-mismatch "expected Error, found MetricError" in zxsh; Rust accepts it. It became visible in dev/source_metrics.xsh once `when`/`unless` modifiers stopped ending the check early, and reproduces on a minimal script.
- **Recommendation:** Pair the minimal script and its variants (typed error enum, error family, nested Result) and match Rust.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-187 · P2 · A ctx match arm with a list literal is refused against List[Str?]

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/check.zig; tests/xsh/ground-producer-contracts.xsh::test_checked_list_storage_accepts_conditional_arms_with_null_and_empty_lists
- **Problem:** Exposed by BPOZ-176 at 2c92eebef: the test now runs and differs with ERR check.type-mismatch. The cause is a `ctx "label" { ["c"] }` match arm checked against `List[Str?]`; it fails outside a try block as well. Rust accepts it. The file is in the Z3 closing set.
- **Recommendation:** Pair the arm shape (ctx block, list literal, optional element type, null and empty-list sibling arms) and match Rust; then run the file unchanged.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-189 · P2 · Match cli GNU mode for the cat and head applets

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src cli module; XSH src/modules/cli/gnu.rs; core/cat.xsh:270, core/head.xsh:187
- **Problem:** Found by BPOZ-173 at 2c92eebef: core/cat.xsh and core/head.xsh declare their command line with cli GNU mode (`gnu: {status: 1}`), which zxsh refuses. core/tests/test-bb-cat.xsh (6 IDs) and test-bb-head.xsh (3 IDs) launch those applets as child processes, so none of the nine Z3 closing IDs can pass without it. The Rust module is about 600 lines. Other refusals further into the two applets cannot be seen until this lands.
- **Recommendation:** Port GNU-mode parsing as Rust does it (option permutation, clustering, abbreviations, `--`, error text and exit status), with paired cases per rule, then run both applets unchanged and continue through whatever each next refuses until the nine IDs match or a construct owned by another ticket is reached.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-190 · P2 · Match unix.exec_env including the argv0 form

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/host.zig; core/tests/support/uu-launch.xsh:24,27
- **Problem:** Found by BPOZ-173 at 2c92eebef: the launcher the cat and head applet tests use calls `unix.exec_env`, including its `argv0:` form, which zxsh refuses. It blocks the nine Z3 closing IDs of test-bb-cat.xsh and test-bb-head.xsh together with cli GNU mode.
- **Recommendation:** Add it to the host-call table with Rust's argument binding, diagnostics and failure kinds, replacing the process image as Rust does, with paired cases (success, argv0, environment replacement, not found, not executable).
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-192 · P2 · Signal relay does not cover every form that owns a child

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/eval.zig Relay; run.stream, process.run, run.status and run.text, spawn handles, within
- **Problem:** BPOZ-119 relays SIGINT and SIGTERM to the child of `run`, `run --timeout=` and `run.bytes`. Children owned by `run.stream` (BPOZ-181), `process.run` plans (BPOZ-173), the capture forms of BPOZ-171, spawn handles (BPOZ-174) and `within` scopes landed in parallel and are not relayed. Rust also behaves differently for run.status: it exits 3 silently instead of raising `canceled`. `on SIGINT` hooks remain unsupported.
- **Recommendation:** After BPOZ-171 and BPOZ-174 merge, probe Rust for each child-owning form and extend the one signal owner to all of them, with a paired witness per form.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-193 · P2 · An if-let value with a null else arm is refused against an optional Bytes annotation

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig; core/lib/checksums.xsh:411
- **Problem:** Found while fixing the native refusal marker at 2c92eebef: `pure missing(input: Str?) -> Bool { let value: Bytes? = if let s = input { bytes.from_text(s) } else { null }; value == null }` exits 0 in Rust and gets check.type-mismatch "expected Bytes, found Null" at the `null` in zxsh. It is one of the diagnostics that refuse core/lib/checksums.xsh, behind the six checksum applet test files.
- **Recommendation:** Pair the reproduction and its variants (other optional types, if/else, match arms) and make the expected optional type reach both arms as Rust does.
- **Fix with:** reference-parity
- **Effort:** S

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

### BPOZ-180 · P3 · Match Rust diagnostics for bare name, parenthesized and word statements

- **Area:** zxsh diagnostics
- **Where:** apps/zxsh/src/check.zig statement checking; parser.zig
- **Problem:** Found by BPOZ-136 at 2c92eebef: a bare non-Unit name statement gives check.ignored-result (or exit 1 as the last line) where Rust gives check.unresolved-proc-command; a `(name)` statement gives check.redundant-parens, which Rust does not report; `foo bar` is a parse error in zxsh but a check error in Rust. Each case is refused in both (or accepted by Rust); none produces a wrong result.
- **Recommendation:** Add paired cases for each and match Rust codes and spans.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-185 · P3 · Match Rust on typed-error propagation and enum pattern diagnostics left by BPOZ-179

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, parser.zig
- **Problem:** Checked against Rust 2c92eebef by BPOZ-179 and left: propagating a Str typed error into an untyped Result is refused where Rust reports check.try-error; a typed `?` in a proc returning a non-Result value other than Unit is refused where Rust accepts it; a duplicate name in an enum payload pattern gives check.duplicate-name where Rust gives check.pattern-binding; negative literals in payload patterns are refused; on an Any subject a capitalized name that is a payload variant or no variant is refused where Rust reports check.pattern-capitalized-binding; `Err(null)` and `Err(Err(..))` without a declared type are refused where Rust accepts them.
- **Recommendation:** One paired case per item, then match Rust codes, spans and behavior.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-186 · P3 · Match the remaining run.stream forms

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/parser.zig run forms; check.zig; eval.zig
- **Problem:** BPOZ-181 landed `run.stream --text`. Still refused as `run` where Rust 2c92eebef accepts: `run.stream --bytes`, `run.stream --text --timeout=...`, environment overlays, `run.stream` in parentheses, as a `for` iterable directly, and followed by a stage pipeline. Rust reports check.pipeline-capture for `| run cat` after run.stream; zxsh refuses it as `run`.
- **Recommendation:** Extend the shared run-form grammar after BPOZ-171 lands, with a paired case per form.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-188 · P3 · zxsh accepts a try-block shape Rust refuses with compact.indexed-build

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/README.md Differences from XSH; laputa-systems/xsh
- **Problem:** Found by BPOZ-176 at 2c92eebef: a try block that assigns a `var` inside an `if` and ends with an f-string reading it fails in Rust with compact.indexed-build ("ground producer operand has no checked contract"). zxsh runs it. The paired cases avoid the shape. This is the same class as BPOZ-175: an internal-only refusal of Rust's compact IR.
- **Recommendation:** Reduce it, confirm it at the tip of the XSH default branch, and file it in laputa-systems/xsh per the bug-report skill. Integrator recommendation under the owner's 2026-12-05 standing approval: record it as a deliberate difference in the README, as BPOZ-175 was, since reproducing a compact-IR contract gap has no user value.
- **Fix with:** bug-report
- **Effort:** S

### BPOZ-191 · P3 · Match Rust on assertion-surface mismatches left by BPOZ-178 and BPOZ-173

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, parser.zig, host.zig
- **Problem:** Checked against Rust 2c92eebef and left: zxsh accepts `print $f()?` where Rust applies the `?` to the whole print and rejects it; `NetError` gives check.unknown-type where Rust accepts it; `!r` on a Result outside a condition is refused where Rust reports check.type-mismatch; `e.status` on ProcessError is refused where Rust reports check.unknown-field; `e.kind` on a process.run error gives check.error-removed where Rust accepts it and prints the kind; a pure function stored in a record with no fixed signature cannot be called after erasure; Rust's follow-on diagnostics after a Path-method binding error are not reproduced; the missing-startup-descriptor check covers stdin only; `(code)` as a proc's last value gives check.ignored-result where Rust gives check.type-mismatch.
- **Recommendation:** One paired case per item, most severe first (zxsh accepting what Rust rejects), then match Rust.
- **Fix with:** reference-parity
- **Effort:** M

