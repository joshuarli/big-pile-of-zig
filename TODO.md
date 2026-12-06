Prefix: BPOZ
Next: 284

`baskingspot/bs` stays out of scope; no experimental compiler lane is planned.

### BPOZ-182 · P1 · Make the lane build and test loop efficient across worktrees

- **Area:** Campaign tooling
- **Where:** zig launcher, build.zig, apps/zxsh/build.zig, scripts/zxsh-parity.py
- **Problem:** Measured 2026-12-05 on a 10-core Mac with a dozen lanes: a fresh worktree at the commit the integration checkout had built, sharing ZIG_LOCAL_CACHE_DIR, took 147 s for its first zxsh build against 5 s for an in-place rebuild, so identical sources in another worktree miss the Zig cache. Every edit recompiles zxsh as one unit. Load average reached 80 and the full gate took over 25 minutes instead of 14. The owner asks whether `kache` can cache Zig compilation and whether the worktree optimizations of the custom git build apply.
- **Recommendation:** Measure the loop (first build, rebuild after one edit, test binary, app tests, paired selection, progress gate), find why a second worktree misses and make it hit, evaluate the self-hosted backend and incremental compilation for the development loop, evaluate kache for Zig, and parallelize or reuse runner work where that is safe. Gates keep building and checking exactly what they do now.
- **Fix with:** make-it-fast
- **Effort:** L

### BPOZ-278 · P1 · Unwrapping the result of a Proc value that wraps a Unit-returning function panics zxsh

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/eval.zig:11356 (result_unwrap of a Proc.call result)
- **Problem:** Z4 gate review finding 1 (front-end review of 29819665..32ef6027 against Rust XSH 2c92eebef, 2026-12-06; report .work/tmp/codex/z4-review-frontend.last). `proc hold(v: Int) [] { }`, `let c: Proc = hold`, `let r = c.call(1)?`, `print "done"`: zxsh exits 134 with "attempt to use null value" at eval.zig:11356 (undefined behaviour in a release build); Rust prints "done" and exits 0. Ok(Unit) is stored with a null success slot and the unwrap of the Result[Any] dereferences it. The same happens for a proc returning Result[Unit] and for one with [io] that prints. `let r = c.call(1)` followed by `r is Ok(_)` works. The reviewer did not check sibling unwrap sites such as a module call on a Unit export.
- **Recommendation:** Materialize Unit where a Proc.call result is unwrapped as Any, pair the three witnesses and audit every result_ok.? dereference for a Unit success.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-279 · P1 · The type-size limit is not applied to inferred types, and counts enum payloads Rust does not

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig:5036, 12144; apps/zxsh/src/types.zig:336
- **Problem:** Z4 gate review findings 2 and 3 (report .work/tmp/codex/z4-review-frontend.last). (a) zxsh measures a type only at written annotations (resolveType) and plain record literals. Rust runs check_type_size on every resolved binding and instantiation (src/sema/constraints.rs:51-54 and the calls at 2131, 4441, 4604, 4612). With R the 65,536-node record of apps/zxsh/parity/cases/bpoz262/type-size-at-limit.xsh and L5 = {a0..a3: L4}: `let xs = [v]` and `let r = Ok(v)` for v: R, a record spread of four L5 fields, and `let f = wide` for a proc with four L5 parameters are accepted by zxsh (exit 0) and rejected by Rust (exit 2, check.local-inference or check.type-size). (b) descriptorSize adds the payload sizes of an enumeration; in Rust an enum (Type::Tag) and an error family are leaves of size 1 (src/sema/types.rs:801-829). `enum E { A(L5), B(L5), C(L5), D(L5) }` used as a parameter and in List[E] is rejected by zxsh with two check.type-size errors and accepted by Rust. BPOZ-271 item 2 (nested constants) is the same rule at another site.
- **Recommendation:** Port for_each_child exactly for the size walk, then call the size check at each site Rust does, pairing every witness under --diagnostics exact. Close BPOZ-271 item 2 with it if the same call covers it.
- **Fix with:** reference-parity
- **Effort:** M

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

### BPOZ-156 · P2 · macOS Path.read_text hangs after a FIFO writer closes

- **Area:** zxsh filesystem I/O
- **Where:** apps/zxsh/src/eval.zig path_read_text and vendor/zio/src/io.zig fileReadStreamingImpl
- **Problem:** On macOS arm64 at bed4c30b, create a fresh FIFO named input and run a script containing let text = p"input".read_text()? followed by print $text. From a second process open input for writing, write the six bytes sample, and close it. XSH at 3b22d0a44 prints sample and exits 0. zxsh remains blocked past a two-second watchdog. A process sample shows the evaluator waiting in fileReadStreamingImpl and kqueue.poll. This also prevents a native test from completing normally when its FIFO writer closes.
- **Recommendation:** Trace data and EOF delivery for the named FIFO in the streaming reader. Add a bounded macOS regression that checks the bytes and normal process exit after the writer closes, and retains the no-writer timeout test.
- **Fix with:** root-cause
- **Effort:** M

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

### BPOZ-193 · P2 · An if-let value with a null else arm is refused against an optional Bytes annotation

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig; core/lib/checksums.xsh:411
- **Problem:** Found while fixing the native refusal marker at 2c92eebef: `pure missing(input: Str?) -> Bool { let value: Bytes? = if let s = input { bytes.from_text(s) } else { null }; value == null }` exits 0 in Rust and gets check.type-mismatch "expected Bytes, found Null" at the `null` in zxsh. It is one of the diagnostics that refuse core/lib/checksums.xsh, behind the six checksum applet test files.
- **Recommendation:** Pair the reproduction and its variants (other optional types, if/else, match arms) and make the expected optional type reach both arms as Rust does.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-194 · P2 · A 262143-element comprehension into bytes.concat times out in zxsht

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/eval.zig list comprehension and bytes.concat; core/tests/test-gnu-cut.xsh
- **Problem:** Found by the native-runner lane at 2c92eebef: `let boundary = bytes.concat([b"a" for _ in range(262143)])` inside a test passes in Rust xsht and exceeds a 5 s limit in the debug zxsht, so the first case of core/tests/test-gnu-cut.xsh hits the 120 s file watchdog and the file is rejected. The cost is not yet attributed between the comprehension, the list growth and bytes.concat.
- **Recommendation:** Measure each of the three steps at 1e4, 1e5 and 262143 elements in debug and release builds, find the superlinear one, fix it, and pin a bounded-time app test.
- **Fix with:** make-it-fast
- **Effort:** S

### BPOZ-235 · P2 · Checker and parser differs left open by the Z3 gate-review fixes

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, apps/zxsh/src/parser.zig
- **Problem:** The lanes that fixed BPOZ-222 to BPOZ-233 recorded these remaining differences from Rust XSH 2c92eebef, each outside its own ticket. (1) spawn and wait results are typed `Result[..., Error]` where Rust uses `ProcessError`; typing them as ProcessError broke 11 of 116 spawn/wait paired cases, so BPOZ-231 reverted it. (2) A proc with a `fail` branch next to a value branch written with `if` gets a wrong type error (the `match` form is a named refusal). (3) The span of a braceless `fail` arm at top level is one character short. (4) A test body with an env scope and `fail` does not fail the test. (5) Rust accepts a plain `run` under a mismatched `Result[Unit, Str]` annotation; zxsh refuses it. (6) A repeated run option is refused as unsupported where Rust reports `parse.run-option`. (7) Several diagnostics for one program print in source order where Rust prints its hash order. (8) zxsh stops at the first parse error where Rust reports follow-on `parse.expected-token` and `parse.expected-terminator` errors, e.g. `if true { atomically }`. (9) `check.unreachable-match-arm` is never emitted. (10) The command form `fs.mkdir x` is refused where Rust reports `check.removed-fs-function`.
- **Recommendation:** Take each item as one paired case with `--diagnostics exact` proven against Rust first. Do (1) as its own slice: read how Rust types spawn and wait results and move every dependent case together.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-236 · P2 · Runtime differs left open by the Z3 gate-review fixes

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/eval.zig, apps/zxsh/src/main_xsht.zig, scripts/zxsh-parity.py
- **Problem:** Recorded by the BPOZ-224, 227 and 232 lanes as outside their tickets. (1) The line Rust reports when a signal cancels a child during a proc differs from zxsh. (2) A failing top-level `defer` is reported differently. (3) The xsht test-deadline paths follow the leader-aware kill rule from BPOZ-227 but have no paired case. (4) A refusal in a zxsh grandchild is not passed up to the native runner, so the test scores differ where it should score unsupported; a self-test control pins the current behaviour.
- **Recommendation:** Pair (1) and (2) against Rust with ready files and fix them; add a paired case for (3); for (4) propagate the grandchild refusal through the nested run observation and flip the control.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-264 · P2 · A stream read failure inside try ends zxsh where Rust returns an Err

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src eval.zig, lower.zig
- **Problem:** Found by BPOZ-105. Inside a `try` block a failure while reading a stream stops zxsh; Rust returns an Err to the block. Collecting a stored stream inside `try` is refused for that reason, but a `for` loop over a failing stream inside `try` runs and differs.
- **Recommendation:** Route stream read failures through the try recovery frame; paired cases for collect, for and take inside try. Until then the for form must be refused rather than differ.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-271 · P2 · zxsh accepts three programs Rust refuses: walk entries without stat, an oversized nested constant, reused built-in constructor names

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, apps/zxsh/src/eval.zig
- **Problem:** Recorded by Z4 lanes and left; each accepts what Rust XSH 2c92eebef refuses, which the roadmap treats as a difference that must be removed. (1) Entries from `fs.walk(..., stat: false)` are accepted as `List[FsEntry]` where Rust fails at run time. (2) A nested constant whose type exceeds the type size limit is accepted where Rust reports `check.const`. (3) An error family or enum whose constructor reuses a built-in name is accepted where Rust rejects the declaration.
- **Recommendation:** Reduce each to a script, record Rust's exit status and diagnostic, pair it with `--diagnostics exact`, then add the rule.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-275 · P2 · Compressed archives and archive.decompress are decoded whole into memory, without cancellation, and leave a temporary file on allocation failure

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/archive_list.zig (Listing.decode, openZip), apps/zxsh/src/archive_codec.zig:220-239, 588
- **Problem:** Z4 gate review finding 2 (report .work/tmp/codex/z4-review-runtime.last). zxsh reads the whole compressed input and decodes the whole output before listing, extracting or decompressing; the only bound is the 256 GiB default. A 254 KiB .tar.gz holding one 256 MiB zero file listed with 486 MB peak memory and 1.41 s in zxsh against 22 MB and 0.06 s in Rust, which streams through its decoders under a budget (crates/xsh-archive/src/extract.rs, file.rs). The decoder does not poll cancellation, so SIGINT waits for the whole decode. In decompressFile an OutOfMemory from decode returns without discarding the pending output, leaving `.xsh-archive-out-*` beside the destination.
- **Recommendation:** Stream each codec through the reader under the budget, poll cancellation between blocks, and discard the pending file on every failure. Keep the paired corruption and limit cases matching and add a memory-bounded test for the bomb.
- **Fix with:** make-it-fast
- **Effort:** L

### BPOZ-276 · P2 · HTTP/2 request fields may be freed while the mux owner can still open the stream

- **Area:** XSH campaign Z5
- **Where:** libs/http/src/client/pool.zig:513-539, libs/http/src/h2/client/tls_mux.zig:551
- **Problem:** Z4 gate review finding 3, a supported risk that was not reproduced (report .work/tmp/codex/z4-review-runtime.last). The h2 request's header names and authority live in an arena that pool.zig frees when submit or stream.response() fails. Stream.abort only marks the stream; it stays in mux.streams, and processWorkLocked still calls conn.open(stream.request, ...) for a pending stream without checking user_done. If response() returns before the owner opens the stream (a head or total deadline already passed, or a progress hook such as NetJob.cancel stopping the first wait), the owner encodes freed bytes.
- **Recommendation:** Prove it with a unit test: hold the mux owner, make response() fail by an expired deadline, release the owner under a poisoning allocator. Then either skip pending streams whose user is done or let the mux own a copy of the request fields.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-280 · P2 · A run or spawn option written without `=` is run as a command word

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/parser.zig:3260, 6519-6524
- **Problem:** Z4 gate review finding 4 (report .work/tmp/codex/z4-review-frontend.last). zxsh recognises a run option only by the literal prefixes `--timeout=`, `--accept=` and `--cpumax=`. `run --accept true`, `run --timeout true`, `run --cpumax true`, `let t = run.text --accept echo hi` and `let h = spawn run --accept true ?` exit 3 in zxsh ("not-found: `--accept` failed to execute") and exit 2 in Rust with parse.expected-token "expected `=` after `--accept`" (src/syntax/parser/command.rs:438-470: `--`, a name, then `=`, with the tokens allowed apart). `run --accept =[1] true` is an accept option in Rust and a command in zxsh.
- **Recommendation:** Parse the option as Rust does, token by token, and pair each witness under --diagnostics exact for run, every run form and spawn.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-281 · P2 · module.load accepts a module whose exports lack doc comments

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig:2219-2220, apps/zxsh/src/eval.zig:7464
- **Problem:** Z4 gate review finding 6 (report .work/tmp/codex/z4-review-frontend.last); the gap predates the diff, and the module contracts added in Z4 build on it. checkDocs runs only for modules that are not entries, so a module.load target is never checked and the "undocumented exports" failure never fires. m.xsh = `export pure f() -> Int { 1 }`; `let loaded = module.load(p"m.xsh")?` then `print "x"`: zxsh prints x and exits 0; Rust exits 3 with "module-load: loaded module has undocumented exports: exported modules require a preceding ##! module doc comment" (src/runtime/eval/lowered_run.rs:1574). A module with `##! M.` but no `##` on the export fails in Rust with "exported declarations require preceding ## doc comments". A contract mismatch through require(C) is evaluated by zxsh where Rust never reaches it.
- **Recommendation:** Run the doc check on a loaded module and map it to the module-load failure; pair the three witnesses.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-283 · P2 · After `assert e is .Variant {..}` Rust narrows the error to that variant and rejects a later test for another; zxsh accepts it

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig (pattern tests on a typed error value)
- **Problem:** Left open by BPOZ-273 (report .work/tmp/codex/bpoz-273.last, "Left open"). Rust XSH 2c92eebef treats the value as the tested variant after an assert or a guard with `is .Variant {..}`, and rejects a later `is` test for a different variant at check time; zxsh keeps the family type and accepts the program. Accepting what Rust refuses is a difference that must be removed.
- **Recommendation:** Read the narrowing rule in Rust's src/sema/check (pattern tests and flow facts), pair the witness from the lane report with --diagnostics exact, then narrow after assert, in the then-branch of if, and after a guard that exits.
- **Fix with:** reference-parity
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

### BPOZ-237 · P3 · Constructs still refused after the Z3 gate-review fixes

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, apps/zxsh/src/parser.zig, apps/zxsh/src/lower.zig
- **Problem:** Refusals (zxsh.unsupported) the gate-review lanes met and left: commands and spawns inside a `defer` block (blocks two reviewer witnesses of BPOZ-224); fs effects inside a multi-worker par-map callback; the standard record type names such as `UnixTtyAttrs`; `let v = match ...` and `_ =>` arms; `atomically replace DEST as NAME { }` including its `parse.expected-keyword` error; list and record match patterns and `for [A, b]` destructuring; `spawn run ... $?`; an inferred `Result[Int]` proc whose `match` has a `fail` arm next to a value arm. The selected-wait, NetJob and SshSession release branches of BPOZ-226 wait on the Z4 adapters.
- **Recommendation:** Take them in the order the frontier ranks them (`frontier.tsv` counts the native tests each refusal blocks); each needs paired cases proven against Rust before it is accepted.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-263 · P3 · Checker and parser forms the Z4 lanes found accepted or worded differently from Rust

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src check.zig, parser.zig
- **Problem:** Recorded by Z4 lanes and left: Rust reports some missing module parameters as check.named-arg where zxsh says check.arity; zxsh adds parse.expected-ident on a record type annotation in a parameter; zxsh accepts `print $ssh.info(session)?.usable` (Rust: parse.expected-terminator) and `print [stats is Record]` (Rust: check.bare-print-ident); `typed.call(2)?` on a typed pure callable and `List[Pure] = [twice]` differ; sqlite.OpenMode.Create reports check.unresolved-name where Rust reports check.module-member; the named-argument binder orders diagnostics differently; Rust reports effect-violation before type-mismatch for time.monotonic and time.format; an empty list nested in a list element of a let initializer (`[{a: []}]`) is refused.
- **Recommendation:** One paired case per item under --diagnostics exact, then the rule.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-266 · P3 · Adapter behaviours the Z4 lanes left short of Rust

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src host_http.zig, net_transport.zig, sqlite adapter, host_ssh.zig, run redirection
- **Problem:** No closing test measures these: a Bytes value as `run` stdin is refused; a queued net transfer whose deadline expires reports net-timeout only when a worker picks it up, and retired pool agents are freed only at client teardown; TLS 1.2 servers are not supported; /etc/laputa/trust-policy is not read and tls_timeout is covered by the dial deadline; a pending SIGINT or SIGTERM does not interrupt a running SQLite statement; ssh.connect_all connects serially; a stats-shaped record nested in a returned list keeps its internal flag.
- **Recommendation:** Take each when a corpus file or witness measures it; write the paired case first.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-272 · P3 · Messages and refusals the Z4 gate left short of Rust: test.expect, ignored-result type text, module enum members, Path.touch

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, apps/zxsh/src/eval.zig, apps/zxsh/src/main_xsht.zig
- **Problem:** Found while closing the Z4 gate at 32ef6027 and by its lanes; no closing test measures them. (1) The `test.expect` failure message differs from Rust's. (2) Rust reports the `print` errors that follow a duplicate record field; zxsh stops at the duplicate. (3) `check.ignored-result` prints the structural type of an archive listing (`Stream[{device_major: UInt?, ...}]`) where Rust prints `Stream[Record]`. (4) `archive.Format.Tar` used as a value reports `check.unresolved-name` where Rust reports `check.module-member` (the same form as sqlite.OpenMode in BPOZ-263). (5) A variant pattern such as `Err(.Open {message})` on the result of `archive.create` is refused as unsupported while the same pattern on `archive.list` and `archive.extract` works. (6) `Path.touch()` is refused. (7) The spawn path passes a refusal up only from a zxsh child. (8) Some failure messages carry raw non-UTF-8 bytes where Rust escapes them.
- **Recommendation:** One paired case per item, proven against Rust first; (3) and (4) under `--diagnostics exact`.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-277 · P3 · Adapter differences from the Z4 gate review: non-CA trust anchor, symlink errno, gzip length, hidden-path test discovery

- **Area:** XSH campaign Z5
- **Where:** libs/tls/src/certificate_policy.zig:184, apps/zxsh/src/archive_extract.zig (openStrict), apps/zxsh/src/archive_create.zig, apps/zxsh/src/main_xsht.zig
- **Problem:** Z4 gate review findings 4 to 6 (report .work/tmp/codex/z4-review-runtime.last). (1) A self-signed leaf with CA:FALSE given as ca_certificate or through SSL_CERT_FILE is refused by zxsh ("TLS negotiation or certificate validation failed") and accepted by Rust, because the issuer CA check is also applied to the trust anchor; webpki does not check an anchor's CA bit. Stricter, so not a security defect. (2) For a symlinked path component FsRoot.extract reports os error 20 and archive.create under a root reports os error 107 where Rust reports os error 62 for both; nothing leaves the root. (3) archive.create to .tar.gz writes a gzip stream one byte longer than Rust's for the same input. (4) Rust xsht finds no tests in files under a hidden directory such as .work, and zxsht runs them.
- **Recommendation:** One paired case each; for (1) follow Rust's anchor rule and keep every negative trust case refusing.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-282 · P3 · Low findings and unproven risks of the Z4 front-end review: env read in a pure function, a dropped refusal example, worker thread safety

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, apps/zxsh/src/tests.zig, apps/zxsh/src/verify.zig:169-189, scripts/zxsh-parity.py:1419
- **Problem:** Z4 gate review findings 7 and 8 and its supported risks (report .work/tmp/codex/z4-review-frontend.last). (1) `pure f() -> Bool { let p = env.Path.HOME; p is Ok(_) }`: Rust adds check.pure-effect "environment lookup is not allowed in pure functions"; zxsh omits it. (2) After a closed FsRoot, zxsh prints check.use-after-release before check.display-conversion and Rust the reverse (probably BPOZ-235 item 7). (3) The refusal test "unsupported syntax is refused as unsupported, never reinterpreted" dropped `print @args` without a replacement of the same kind. (4) In witness mode the runner counts a candidate exit 2 as complete whenever a case_finished event exists; no path to a wrong pass was found, and the self-test covers only the skip variant. (5) par-map workers may now call ssh, net, test.mock, fs.tempdir, archive, spawn and sqlite operations; the thread safety of the mock registry, SSH sessions and the net pool with jobs above 1 was not reviewed.
- **Recommendation:** Pair (1) and (2); add the replacement refusal for (3); add a self-test control for a rejected file in witness mode for (4); for (5) read each shared structure for a lock or per-machine ownership and add a jobs: 4 paired case per adapter.
- **Fix with:** reference-parity
- **Effort:** M

