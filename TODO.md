Prefix: BPOZ
Next: 312

`baskingspot/bs` stays out of scope; no experimental compiler lane is planned.

### BPOZ-182 · P1 · Make the lane build and test loop efficient across worktrees

- **Area:** Campaign tooling
- **Where:** zig launcher, build.zig, apps/zxsh/build.zig, scripts/zxsh-parity.py
- **Problem:** Measured 2026-12-05 on a 10-core Mac with a dozen lanes: a fresh worktree at the commit the integration checkout had built, sharing ZIG_LOCAL_CACHE_DIR, took 147 s for its first zxsh build against 5 s for an in-place rebuild, so identical sources in another worktree miss the Zig cache. Every edit recompiles zxsh as one unit. Load average reached 80 and the full gate took over 25 minutes instead of 14. The owner asks whether `kache` can cache Zig compilation and whether the worktree optimizations of the custom git build apply.
- **Recommendation:** Measure the loop (first build, rebuild after one edit, test binary, app tests, paired selection, progress gate), find why a second worktree misses and make it hit, evaluate the self-hosted backend and incremental compilation for the development loop, evaluate kache for Zig, and parallelize or reuse runner work where that is safe. Gates keep building and checking exactly what they do now.
- **Fix with:** make-it-fast
- **Effort:** L

### BPOZ-287 · P1 · zxsh reports check and parse errors on corpus files that Rust accepts

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, parser.zig, infer.zig
- **Problem:** At the frontier of 32ef6027, 112 of the 895 Z5 closing files carry these labels. Labels: ERR check.type-mismatch (58 files), ERR check.local-inference (36), ERR check.unresolved-name (12), ERR parse.expected-token (7), and other ERR codes. Each is a program Rust prepares cleanly and zxsh rejects, or an error that follows a refusal in the same file. More false check errors found by the BPOZ-284 and BPOZ-285 lanes: core/lib/perm.xsh:162-163 (a bare record returned into Result[Owner, Error] is not wrapped in Ok as Rust does; blocks test-chroot and test-uu-chroot), core/wc.xsh (Error? against Error; test-uu-wc.xsh), and a check.type-mismatch in core/tests/test-ln.xsh.
- **Recommendation:** For each file run `zxsht check` and reduce the first error that is not a consequence of a refusal to a minimal script; fix the rule against Rust's checker. Report errors that only follow a refusal with the label that causes them. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-307 · P1 · With the Z5 lanes merged, eight native test files differ, time out or crash the runner

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, eval.zig, main_xsht.zig
- **Problem:** A full native run on main at 31d347b4 (logs .work/tmp/native-main2.log and native-main2.part1.log) fails in eight files that were refused before the lanes of 2026-12-06 bound the last call each was refused for. (1) Checker: zxsh reports check errors Rust does not in three core commands (the sweep now lists them: core/stat.xsh, core/unshare.xsh, core/nsenter.xsh). stat.xsh:136 `found = if index + 1 < argv.len() { {index: index + 1, offset: 0} } else { null }` reports check.type-mismatch "expected Record, found Null", with further errors at stat.xsh:154, 646 and 647 (check.type-mismatch, check.local-inference); unshare.xsh:171 `if status.kind == "exec"` reports check.field-access "field access requires a record-like value", and nsenter.xsh reports the same code. Effects: core/tests/test-uu-stat.xsh 45 tests differ, test-gnu-stat.xsh 4 differ, test-stat.xsh is rejected at the 120 s limit (the child writes its diagnostics to a pty nobody reads until it exits), test-ethtool.xsh 9 differ and test-unshare.xsh 1 differs (both run core/unshare.xsh). (2) Runtime: core/tests/test-grep.xsh::test_grep_differential_basic_selection_and_modes kills its zxsht worker: a `process.run` inside `par-map(jobs: 12)` is refused by TestClock.beginWorkerLaunch (eval.zig commandPlan), the resulting test_stop failure reaches WorkerFault.copyFailure, whose switch marks test_stop unreachable, and the worker panics ("test worker exited without a result"); the runner then stops with "native: [Errno 2] ... zxsh-invocations.json" because the test root has no invocation record. Why the launch is refused three seconds into the test is not established. (3) core/tests/test-uu-cp-5.xsh and core/tests/test-uu-tsort.xsh are killed at the 120 s native limit; the reference is not slow on them.
- **Recommendation:** Fix the checker rules against Rust with paired cases, then the worker fault and the two timeouts. Done when the sweep reports 0 divergent and a full native run reports 0 differ, 0 rejected, and does not stop.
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
- **Problem:** The lanes that fixed BPOZ-222 to BPOZ-233 recorded these remaining differences from Rust XSH 2c92eebef, each outside its own ticket. (1) spawn and wait results are typed `Result[..., Error]` where Rust uses `ProcessError`; typing them as ProcessError broke 11 of 116 spawn/wait paired cases, so BPOZ-231 reverted it. (2) A proc with a `fail` branch next to a value branch written with `if` gets a wrong type error (the `match` form is a named refusal). (3) The span of a braceless `fail` arm at top level is one character short. (4) A test body with an env scope and `fail` does not fail the test. (5) Rust accepts a plain `run` under a mismatched `Result[Unit, Str]` annotation; zxsh refuses it. (6) Fixed by BPOZ-280. (7) Several diagnostics for one program print in source order where Rust prints its hash order. (8) zxsh stops at the first parse error where Rust reports follow-on `parse.expected-token` and `parse.expected-terminator` errors, e.g. `if true { atomically }`. (9) `check.unreachable-match-arm` is never emitted. (10) The command form `fs.mkdir x` is refused where Rust reports `check.removed-fs-function`.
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
- **Problem:** Recorded by Z4 lanes and left; each accepts what Rust XSH 2c92eebef refuses, which the roadmap treats as a difference that must be removed. (1) Entries from `fs.walk(..., stat: false)` are accepted as `List[FsEntry]` where Rust fails at run time. (2) Rust bounds constant data in preparation (`check.const`, "constant data exceeds the preparation limit", constants.rs constant_size_within_limit) and zxsh does not: a 20-level nest of record constants prints check.const and check.field-access in Rust. BPOZ-279 ported the type-size part, so zxsh now rejects the same program with check.local-inference only. (3) An error family or enum whose constructor reuses a built-in name is accepted where Rust rejects the declaration.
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

### BPOZ-283 · P2 · After `assert e is .Variant {..}` Rust narrows the error to that variant and rejects a later test for another; zxsh accepts it

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig (pattern tests on a typed error value)
- **Problem:** Left open by BPOZ-273 (report .work/tmp/codex/bpoz-273.last, "Left open"). Rust XSH 2c92eebef treats the value as the tested variant after an assert or a guard with `is .Variant {..}`, and rejects a later `is` test for a different variant at check time; zxsh keeps the family type and accepts the program. Accepting what Rust refuses is a difference that must be removed.
- **Recommendation:** Read the narrowing rule in Rust's src/sema/check (pattern tests and flow facts), pair the witness from the lane report with --diagnostics exact, then narrow after assert, in the then-branch of if, and after a guard that exits.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-286 · P2 · Stage pipelines are refused in the forms the corpus uses

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/parser.zig, check.zig, lower.zig, eval.zig
- **Problem:** At the frontier of 32ef6027, 86 of the 895 Z5 closing files carry these labels. Labels: the `|>` operator (72 files), pipeline count on this input, this stream producer body, this stream binding, calling a stream before stream execution is supported. State after the BPOZ-286 lane (merged; report .work/tmp/codex/bpoz-286.last): stage pipelines over host stream inputs, operand-led item stages, suffixes after take and value-call stages, par-map with if-let and keyed host streams, and bare `|> text.lines` / `|> json.lines` are done. Left under this ticket's label: `batch(...options)` with a record held in a variable (tests/xsh/stage-list-stream-parity.xsh:218-219; needs the record's field types, so it cannot be expanded in the parser) and `|> map -.`.
- **Recommendation:** List the refused stage shapes per file, read Rust's stage typing and stream execution, and implement them in order of files unblocked. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-288 · P2 · Types, methods and match forms the corpus uses are refused

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, lower.zig, eval.zig, host.zig
- **Problem:** At the frontier of 32ef6027, 290 of the 895 Z5 closing files carry these labels. Labels: this method (110 files), this match subject (61), this type (59), `match` (39), a record field of this type (27), this FsRoot method (26), this `if let` pattern (24), this `is` pattern (16), this `for` form (12), this list pattern binding (9), this match pattern, this constant form, the `as` operator, validated types. State after the first BPOZ-288 lane (merged; report .work/tmp/codex/bpoz-288.last): done are the for index form and the enumerate stage, byte-literal match arms, target-typed variant alternatives, Path.remove_dir/unlink/touch/relative_to/components/hardlink, Path.write with a positional mode, Float.sqrt, Bytes.compare, Bytes.strings, Map.is_empty, FsRoot.read_bytes/mkdir/symlink/readlink. Still to do: `match` forms (including `match try run.capture`), the `if let`, `is` and list patterns, binding a stream with `if let`, the constant form, validated types and the `as` operator, FsRoot `glob` and the other FsRoot methods of tests/xsh/stdlib/fs_root_methods.xsh, record constructor forms (more positional arguments than fields, field defaults, schema arguments), `range` in tests/xsh/for-index.xsh, an open argument to a nullable parameter, an operator on a typed error (core/tests/test-cpio.xsh), the error constructor of tests/xsh/error-families.xsh, and Path.write_lines, which works but stays refused because enabling it makes 8 tests of checker-modules and wc differ. State after the second BPOZ-288 lane (merged; report .work/tmp/codex/bpoz-288b.last): `match` arm forms, `is` and `if let` patterns, `guard let` annotations and Path.glob/rglob are done. Left: list and record match arms (tests/xsh/match-else.xsh `[0, _] =>` with guards, nominal-types.xsh `{id: "a", ..}`), list pattern binding (`if let [Err(left), Err(right)] = ...`, inferred-require.xsh), the `is {answer}` record pattern test and qualified `p.Ready` constructor tests (pattern-tests.xsh), `if let name is Str` on Any (opaque-any.xsh; enabling it exposes false check.dynamic-boundary errors, BPOZ-287), the constant form of typed-map-keys.xsh (a patch is kept at .work/tmp/codex/bpoz-288b-typed-map-keys-const.patch: it gives 8 passes and exposes 2 to 3 differences on Int keys of Map[UInt] in functions with an inferred return, BPOZ-289), validated types and `as Port` (bounded-types.xsh), record constructor scripts, FsRoot chmod/write_atomic/children/filesystem_stats/remove/read_regular/stat/rename, Path.write_lines (enabling it makes checker-modules differ on check.module-top-level, orphan doc comments, standard-module shadow and alias, duplicate module docs, and a wc FIFO test time out), binding a stream with `if let` (rmdir files), and an operator on a typed error (test-cpio.xsh).
- **Recommendation:** Break "this method" and "this type" down by receiver and type with `zxsht check` over the files, and take them in order of files unblocked; several slices are expected, one commit each. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-289 · P2 · Inferred-type forms the corpus uses are refused

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, infer.zig, lower.zig
- **Problem:** At the frontier of 32ef6027, 209 of the 895 Z5 closing files carry these labels. Labels: assignment whose target type could not be checked (52 files), a value conditional with no completing branch (30), a var store involving an inferred type (25), this compound assignment (20), a generic schema argument (11), this dynamic module signature (11), `==` on an inferred type (10), an open argument to a nullable parameter (10), and about twenty rarer inference and try-block labels. Also owned here (found by the BPOZ-285 lane in core/chroot.xsh and core/tests/test-uu-whoami.xsh:40): "this Unit and Result[Unit] type join", "named argument spreads", "recursion with an inferred signature", "forward inference with an unavailable declaration-scope name". State after the first lane (merged 2026-12-06 as 1d71b1d7, seven commits ending c87c6bb0): inference for assignments, conditionals, stores and try blocks landed; test-bb-tsort, test-bb-grep, test-tsort, test-shuf, test-egrep, test-fgrep and test-sed now run. Still open: (a) a call to a proc with no declared return type is typed Unit where Rust types it Result[Unit, Error] (blocks the rest of test-mktemp with env.path). (b) dynamic module signatures (dynamic-module-imports, system-report-collect). (c) a value conditional with no completing branch (53 core scripts). (d) require(Union[...]) and the require_stripped/require_exact generic schema arguments. (e) an inferred rest parameter (typed-callable-verifier), inferred mixed Result failure types (uu-yes), recursion with an inferred signature (uu-du-1), an inferred return type with false "expected Bytes or Path" mismatches (uu-tail-1). (f) `value += ch` on a nullable local is refused where Rust reports check.operator-type. (g) diagnostics name an error variant type `E` where Rust writes `E.Failed`. (h) false inference errors in core/stat.xsh (stat.xsh:136, 154, 646, 647: check.type-mismatch "inferred types disagree", check.local-inference) that make test-stat time out and test-uu-stat and test-gnu-stat differ once unix.open_pty is bound; and core/tests/checksums.xsh:441 and 541. (i) `Str as UInt` and parse_uint type as Int (Rust: UInt, Result[Int]); `Ok(s as UInt)` in Result[UInt] is a false check error. Report: .work/tmp/codex/bpoz-289.last.
- **Recommendation:** Group the labels by the inference rule behind them (bounded checking problem, nullable storage, module signatures), read Rust's src/sema/constraints.rs for each, and implement them in order of files unblocked. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-290 · P2 · Result statements and boolean assertions used by the lint test files are refused

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, lower.zig
- **Problem:** At the frontier of 32ef6027, 35 of the 895 Z5 closing files carry these labels. Labels: a `Result` value that is not propagated with `?` (18 files, the only label on 12) and an `and` or `or` assertion (18 files, the only label on 7), mostly tests/xsh/lint*.xsh.
- **Recommendation:** Read what Rust does with an unpropagated Result statement and with `assert a and b`, pair both, then run the 19 files. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-291 · P2 · zxsht lacks trace, fmt, grammar, highlight, ast, grep, help and listing commands

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/main_xsht.zig, apps/zxsh/src/
- **Problem:** At the frontier of 32ef6027, 47 of the 895 Z5 closing files carry these labels. Labels: `test.run_xsht_trace` (18 files), child xsht preparation (13), `xsht fmt` (6), `xsht trace` execution, `xsht ast`, `xsht grammar`, `xsht grep`, `xsht help`, `xsht highlight`, `xsht test --list`, `xsht test --help`, project discovery by `xsht check` and `xsht lint`, and `test.run_xsh`. Files held from Z3 and Z4 for raw JSONL traces (try-capture.xsh, typed-causes.xsh, par-map-result.xsh, sqlite.xsh, net.xsh, fs-path-frame-oracles.xsh, expression-continuations.xsh) wait on trace.
- **Recommendation:** Take trace first (the event schema in the Rust xsht crate, then `test.run_xsht_trace`), then each command with paired cases in the runner's xsht modes; add a mode where the runner has none. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-292 · P2 · zxsh lacks the terminal, session and process-group functions of the unix module

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/host.zig, eval.zig, libs/process, libs/posix
- **Problem:** At the frontier of 32ef6027, 38 of the 895 Z5 closing files carry these labels. Calls: unix.open_pty (23 files), window_size, set_window_size, set_tty_attrs, tty_mode, controlling_tty, tty_session, tty_table, ttyname, foreground_group, set_foreground_group, spawn_process_group and its logged forms, daemon_start, signal_setup, take_signals, notify_close, exec. State after the BPOZ-293 lane (merged 2026-12-06 as 1fd5c348): open_pty, window_size, set_window_size, ttyname, controlling_tty, foreground_group, set_foreground_group, tty_session, tty_table, tty_mode and set_tty_attrs are bound. Still unbound: spawn_process_group and its logged forms, daemon_start, signal_setup, take_signals, notify_close, exec.
- **Recommendation:** Bind each over libs/process and libs/posix with its record types and typed errors; the pty tests need an owned pseudo-terminal, never the controlling one. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-293 · P2 · zxsh lacks the descriptor, credential and host-state functions of the unix module

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/host.zig, eval.zig
- **Problem:** At the frontier of 32ef6027, 47 of the 895 Z5 closing files carry these labels. Calls: unix.cpu_features (23 files, with the checksum applets), duplicate_fd, set_fd_flags, poll_fds, fadvise, set_credentials, set_uid, set_gid, set_groups, set_resuid, set_resgid, load_average, uptime_seconds, read_utmp, set_hostname. Also owned here (found by the BPOZ-285 lane, no other ticket names it): `unix.exec` (core/chroot.xsh, test-uu-tail-2.xsh). State after the first lane (merged 2026-12-06 as 1fd5c348; covers BPOZ-292 too): bound are unix.cpu_features, duplicate_fd, set_fd_flags, fadvise, set_credentials, set_uid, set_gid, set_groups, set_resuid, set_resgid, load_average, uptime_seconds, read_utmp, set_hostname, and for BPOZ-292 open_pty, window_size, set_window_size, ttyname, controlling_tty, foreground_group, set_foreground_group, tty_session, tty_table, tty_mode, set_tty_attrs. Still unbound: unix.poll_fds, exec, spawn_process_group and its logged forms, daemon_start, signal_setup, take_signals, notify_close. Report: .work/tmp/codex/bpoz-293.last.
- **Recommendation:** Bind each; credential changes are tested for their refusal without privilege, which must match Rust's error. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-298 · P2 · zxsh lacks the data codecs: codec, csv, yaml, ini, toml, mime, template, shlex, diff, patch, elf and three json calls

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/host.zig, eval.zig, libs/json, libs/yaml, libs/text
- **Problem:** At the frontier of 32ef6027, 41 of the 895 Z5 closing files carry these labels. Calls: json.read, json.write, json.encode_lines (21 files); codec decode and encode in all their forms, read, read_all, write (6); csv, yaml, ini, toml decode, encode, read, write; mime.lookup_ext, lookup_path, parse; template.render; shlex.join, quote; diff.unified; patch.apply; elf.inspect.
- **Recommendation:** Bind each over the library that already implements the format, and add the format where none exists; byte-exact output is the requirement, so pair encode results on awkward values (escapes, floats, key order). Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-299 · P2 · zxsh lacks the process, system, time, cpu and applet functions the corpus uses

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/host.zig, eval.zig, libs/process
- **Problem:** At the frontier of 32ef6027, 124 of the 895 Z5 closing files carry these labels. Calls: process.affinity, group_id, io_priority, new_session, nice, priority, rlimit, rlimits, scheduler, scheduler_priorities, session_id, set_affinity, set_io_priority, set_rlimit, set_scheduler, signals, spawn, and the new_session, detach and cpu_max options of process.command_argv; system.execution_units, format_long_double, hostname, locale_numeric_info, locale_time_info, memory, os_release, parse_long_double; time.boottime, clock_resolution, duration_compact; cpu.count; applet.hash_password, login_session, su_session, sulogin_session, test_host, verify_password; user.add, group.add, group.current, group.lookup; env.list, path, path_entries, path_list; utils.cache; map.empty; io.write_stderr_bytes; cli.tokens, cli.usage; the tui module (colors, cells, cursor, read_secret). (The identity calls are BPOZ-285.) Also owned here (found by the BPOZ-284 and BPOZ-296 lanes, no other ticket names them): `process.signals` (test-uu-env-1.xsh, test-uu-kill.xsh), `tui.left_pad` (test-uu-wc.xsh), `tui.red` (tests/xsh/tooling-check.xsh), `io.write_stderr_bytes` (test-gnu-printf.xsh, test-uu-printf-2.xsh). `group.current` and `group.lookup` were bound by BPOZ-285 and are no longer part of this ticket. State after the first lane (merged 2026-12-06, nine commits ending d91f656b; consumer files passed 32 to 99, skipped 23 to 50): bound are system.hostname/memory/os_release/execution_units, cpu.count, time.boottime/clock_resolution/duration_compact, the tui escape and pad calls, process.signals/group_id/priority/nice/rlimit/rlimits/set_rlimit/affinity/set_affinity/scheduler/set_scheduler/scheduler_priorities/io_priority/set_io_priority, io.write_stderr_bytes, system.locale_numeric_info/locale_time_info/parse_long_double/format_long_double, env.list/path/path_entries and cli.tokens. Still refused: (a) process.spawn, process.new_session, process.session_id and the detach, new_session and cpu_max options of process.command_argv (needs the detached-spawn path of Rust spawn_command: SpawnOptions detach/new_session/ignore_hup/same_group and the reaper hand-off). (b) tui.cell_width/cell_clip/cell_slice/cell_left_pad/cell_right_pad/safe_single_line (needs the unicode-width 0.2 string-width rules and grapheme clustering; the xenoglyph table is a different algorithm). (c) tui.read_secret and applet.test_host/verify_password/hash_password/su_session/login_session/sulogin_session; applet.test_host is cfg!(feature = "native-tests") in Rust, true in the verification build, and zxsh has no such build switch: answering true always would enable account-file overrides in production, so it needs a build option. (d) cli.usage (cli_schema.Operation is a full enum(u2); needs Rust lenient schema read). (e) utils.cache. (f) map.empty in a generic argument (checker). (g) env.path_list (the EnvPathList snapshot type). (h) user.add and group.add. (i) system.format_long_double with named arguments: with it bound, core/printf.xsh is rejected by two checker gaps (a record literal in an if-expression branch is not checked against a declared record with optional fields; a record literal returned from a Result proc is not Ok-wrapped). Report: .work/tmp/codex/bpoz-299.last.
- **Recommendation:** Several slices by module, one commit each; a call that Rust refuses on macOS must refuse the same way. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-300 · P2 · zxsh lacks the linux module as Rust XSH presents it on macOS, and test.linux_fake

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/host.zig, check.zig, eval.zig, test_mock.zig
- **Problem:** At the frontier of 32ef6027, 66 of the 895 Z5 closing files carry these labels. Labels on 46 files for about 130 linux functions (sockets, netlink, namespaces, mounts, block devices, modules, capabilities), and `test.linux_fake` on 29 files, the only label on 16. On macOS Rust checks every linux call and either skips the test, fails the call with its platform error, or serves it from the fake. Z5 owns that behaviour; Z6 owns the Linux run. Also owned here (found by the BPOZ-284 lane): `linux.run_in_namespaces` with named arguments (core/tests/test-nsenter.xsh). State after the first BPOZ-300 lane (merged; report .work/tmp/codex/bpoz-300.last): the linux file-attribute, IPC, partition, sampling, open_files, chroot, run_in_namespaces and socket calls and linux.net_constants are bound and fail on macOS as Rust does; on Linux they refuse by name (Z6). Still to do: `test.linux_fake` (34 files: a settings table, JSON call logs, netlink, network and storage replay fixtures, and propagation into test.run_xsh, test.run_script and test.expect; Rust runner.rs run_script_with_test_fakes and module_linux.rs) and `test.unix_fake` (3 files; modules/unix.rs UnixFake). State after the second lane (merged 2026-12-06 as 680d420f): test.linux_fake with its settings table, call log and propagation into child scripts is bound, with 24 linux kernel, module, clock and power calls. Still to do: the netlink, network and storage calls and the replay fixtures that serve them, linux.namespaces and linux.privileges (they block linux.xsh, linux_storage, the two linux_netlink files and linux_namespaces), and test.unix_fake. Report: .work/tmp/codex/bpoz-300b.last.
- **Recommendation:** Generate the checker signatures from crates/xsh-registry so the surface cannot drift, give every call Rust's macOS failure, then implement test.linux_fake and test.unix_fake for the calls the fakes serve. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-301 · P2 · The sweep still refuses 1,096 inventory files outside the native tests

- **Area:** XSH campaign Z5
- **Where:** scripts/zxsh-parity.py --sweep, apps/zxsh/src
- **Problem:** The the Z2 sweep receipt (20261205T093623Z-sweep-76181.json) reported 1,096 unsupported files among the examples, snippets, showcases, benches, core commands and libraries, and six unmeasured files. Z5 closes on the whole inventory, so each must match Rust or be listed with the capability that holds it.
- **Recommendation:** Rerun the sweep on the current head, rank the refusals by label as the frontier does, and file the labels no other ticket owns. At the gate the sweep reports no unsupported file outside the committed unmeasured list. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-302 · P2 · zxsht check and lint refuse --annotate, --compare-with, directory arguments, lint rules and lint --fix of checker fixes

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/main_xsht.zig, apps/zxsh/src/
- **Problem:** The BPOZ-296 lane implemented the rest of the xsht check and lint surface that tests/xsh/tooling-check.xsh and tooling-lint.xsh use (timing line, --strict message, --summary, unknown-option message, duplicate test names, imported parse errors; report .work/tmp/codex/bpoz-296.last). These parts are refused by name with zxsh.unsupported and their tests count as unsupported: `xsht check --annotate` (8 tooling-check tests), `--compare-with` and `--candidate-root` (2), directory arguments and project discovery for check and lint (config-aware discovery through xsht-config.ini include/exclude per directory, import-graph roots for lint; 10 tests plus the earlier discovery refusals), `xsht lint` rules, and `lint --fix` of fixes carried by check diagnostics (Rust applies them with a full reformat). Known differences no consumer test reaches: "duplicate module name" for a test sharing a type or error name and for a type sharing a function name is not reported; check.standard-module-alias (`use env as x`) is missing; statement `f (1, 2)` says "expected `)`" where Rust says "expected `)` after typed command argument"; statement `f.a.b (1)` is a parse error where Rust treats it as a command; `xs |> first .name` with an unresolved receiver omits Rust's extra check.field-access; `{x, 2}` and `{x, true}` are refused rather than reported as parse.set-literal; the timing line attributes all preparation time to the check stage. Recorded by the BPOZ-183 lane for `xsht test`: a timeout's detail differs from Rust when the test was waiting on a command ("canceled: process work was canceled by signal 15" in Rust) or ran a loop directly in its body; zxsht prints results in declaration order where Rust prints them as they finish (the paired comparison sorts them); files still run one after another where Rust schedules across files.
- **Recommendation:** Read the Rust xsht crate for each option and message, pair each against Rust first (the runner's xsht modes), then implement; an option not yet implemented is refused by name as zxsh.unsupported, never run as something else. Closes when the 35 tests match their recorded outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-303 · P2 · zxsh ships no xsh-test-helper, so native tests that run it are refused

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/, build.zig
- **Problem:** Rust XSH builds a small `xsh-test-helper` binary beside `xsh` (crate in the Rust checkout; modes such as fifo-write-acked) that native tests run through process.executable's directory. zxsh ships none; since BPOZ-285 a native test that runs it is refused by name ("the reference `xsh-test-helper` is not supported by zxsh yet", eval.zig refuseTestHelper) instead of failing with not-found. Five FIFO tests of core/tests/test-uu-dd-2.xsh reach it, and other files may once their other refusals are gone.
- **Recommendation:** Port the helper as a second small Zig executable installed beside zxsh under the same name, mode by mode from the Rust source, with a paired case per mode; then remove refuseTestHelper.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-310 · P2 · Compound `+=` on an indexed list element copies the element, so split -n r/N is quadratic and a native test is flaky

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/lower.zig place assignment (list_place_get, list_concat, list_set)
- **Problem:** `buckets[slot] += [item]` lowers to list_place_get into a temporary, list_concat into a new temporary and list_set back, so the inner list is shared with its parent during the concat and every append copies it. core/split.xsh round_robin appends every input line that way: `split -n r/1` over 10,240 lines of 32 bytes takes 2.3 s in a Debug zxsh and 1.2 s in ReleaseSafe, against 0.16 s for Rust XSH (the sample is dominated by Machine.newList, memset and release). core/tests/test-uu-split-1.xsh::test_uu_split_filter_broken_pipe runs that command with a 5 s process timeout; under the native runner's 12 workers on macOS it timed out in 2 of about 10 runs (err: timeout: process timed out at core/tests/support/uu.xsh:189), so the full native run intermittently reports 1 differ. Present at least since 6d2abc90; not caused by the BPOZ-307 fixes.
- **Recommendation:** Move the element out of its parent for the duration of the compound update (a take that leaves the slot empty, then list_set), so list_concat can append in place when the element is uniquely owned; add a paired case and a timing-insensitive app test that counts element copies.
- **Fix with:** make-it-fast
- **Effort:** M

### BPOZ-311 · P2 · The frontier run intermittently records a test failure in core/tests/test-cat.xsh, failing the zxsh-parity gate

- **Area:** XSH campaign Z5
- **Where:** scripts/zxsh-parity.py --frontier; core/tests/test-cat.xsh under zxsht
- **Problem:** On macOS with a ReleaseSafe zxsht at the BPOZ-307 merge, one `--frontier --update-baseline` run recorded `core/tests/test-cat.xsh\t1\ttest: FAIL without a diagnostic`; the next frontier run inside `./zig build zxsh-parity` and a later standalone frontier run recorded 0 gaps, so the gate failed on a baseline mismatch (1,907 vs 1,906 gaps). Six isolated `zxsht test core/tests/test-cat.xsh` runs passed 11 with 2 skipped. The native comparison of the same file matched in every run. Which test failed is not recorded: the frontier keeps only the label.
- **Recommendation:** Make the frontier keep the failing test id and its output under the receipt evidence, reproduce under load (for example with the frontier's concurrency), and fix the timing dependence in zxsh or report it upstream if Rust XSH shares it.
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
- **Problem:** Found while closing the Z4 gate at 32ef6027 and by its lanes; no closing test measures them. (1) The `test.expect` failure message differs from Rust's. (2) Rust reports the `print` errors that follow a duplicate record field; zxsh stops at the duplicate. (3) `check.ignored-result` prints the structural type of an archive listing (`Stream[{device_major: UInt?, ...}]`) where Rust prints `Stream[Record]`. (4) `archive.Format.Tar` used as a value reports `check.unresolved-name` where Rust reports `check.module-member` (the same form as sqlite.OpenMode in BPOZ-263). (5) A variant pattern such as `Err(.Open {message})` on the result of `archive.create` is refused as unsupported while the same pattern on `archive.list` and `archive.extract` works. (6) `Path.touch()` is refused. (7) The spawn path passes a refusal up only from a zxsh child. (8) Some failure messages carry raw non-UTF-8 bytes where Rust escapes them. Recorded by the BPOZ-279 lane: (9) `let o = if true { v } else { null }` for a record v reports check.type-mismatch "expected Record, found Null" where Rust infers an optional. (10) `Ok(v).is_ok()` is refused as an unsupported method. (11) check.argv-conversion prints the full record type where Rust prints `List[Record]`. (12) `module.load(...)?.require(C)` with a Result[Unit, Error] export is refused as "this dynamic module signature", `let c: Proc = api.settle` on a contract binding is refused, and `let c: Proc = loaded.idle` on an Any module reports check.field-access where Rust reports check.dynamic-boundary. (13) Two bpoz261 env cases differ under --diagnostics exact in the text of an internal compact.indexed-build message. Recorded by the BPOZ-280 lane: (14) statement-form `run.stream --text --accept echo hi` is refused as "`run` forms" before its options are parsed, where Rust reports the parse error. (15) `run.lines` is refused as `run` where Rust reports parse.unknown-run-form. (16) `run --accept=` at the end of a line, `--accept=$x` and `--timeout=1s-x` are refused as "this `--NAME` value" where Rust reports parse.expected-expression or passes `-x` as argv. (17) `run --accept --accept true` and an option followed by a line continuation report a different follow-on error. (18) Rust reports check.orphan-doc-comment ("doc comments must immediately precede an export or appear as the module ##! doc") for loaded and imported modules; zxsh has no orphan-doc rule and reports the missing-doc error instead. Recorded by the BPOZ-294 lane: (19) with several arguments a missing-required-parameter span underlines all of them where Rust underlines the first. (20) `fs.makedev(1,2)?` on a non-fallible host call is accepted where Rust reports check.try-result. (21) Path.read_text on a missing file lacks the NotFound facet. (22) fs.tempdir() with no TMPDIR roots in /tmp (a symlink), so close reports "moved". (23) For `let _: Bool = fs.sync()` Rust reports two type mismatches (Unit and Result[Unit, Error]) and zxsh one. Recorded by the BPOZ-286 lane: (24) `(xs |> <shape stage>).len()`: Rust reports redundant-parens, zxsh does not. (25) A multi-line `.len()` continuation after a take stage is refused. Recorded by the BPOZ-295 lane: (26) `hash.verify_file` with its path passed under a checksum label is refused by zxsh ("this named-argument form") where Rust's checker accepts it. (27) bytes.unpack_be words one arity message differently from Rust. (28) An effect error and a purity error on the same call print in a different order than Rust's.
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

### BPOZ-305 · P3 · zxsh spends two to five times Rust XSH's CPU on list comprehensions and byte loops

- **Area:** XSH campaign Z7
- **Where:** apps/zxsh/src/eval.zig, apps/zxsh/src/lower.zig
- **Problem:** Measured 2026-12-06 with the debug-profile zxsh the campaign builds against the verification-profile Rust xsh: `bytes.concat([b"a" for _ in range(262143)])` takes 0.49 s against 0.09 s; core/cut.xsh on one 256 KiB line takes 3.7 s against 2.0 s with `-d é -f2` and 7.8 s against 3.7 s with `-c4`. core/tests/test-gnu-cut.xsh needed concurrent tests (BPOZ-183) to fit the 120 s native limit and still takes 34.7 s against 20.8 s.
- **Recommendation:** First measure a release-mode zxsh on the same three inputs: the campaign binaries are Debug builds, and that alone may explain the gap. If a gap remains, profile the comprehension loop (list_extend of a one-item list per element in lower.zig) and the byte-indexing path.
- **Fix with:** make-it-fast
- **Effort:** M

### BPOZ-308 · P3 · zxsh refuses `?` after a print or run statement whose last word is a `$name.method()` shorthand

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/parser.zig (statement `?` after a command)
- **Problem:** Rust XSH at 2c92eebef ends a `$name.method(...)` shorthand before a trailing `?`, and the `?` applies to the whole print or run statement. `print $p.read_text()?` is rejected by Rust with check.display-conversion and check.try-result; `run echo $p.read_text()?` with check.argv-conversion; `print $p.read_text()? "x"` with parse.expected-terminator. zxsh now ends the shorthand at the `?` too, but then refuses the statement with zxsh.unsupported (`?` after a command is not supported by zxsh yet), so it no longer runs these programs but does not report Rust's diagnostics.
- **Recommendation:** Support `?` after a print or run statement and check the statement as Rust does, then add paired cases for the three forms with --diagnostics exact.
- **Fix with:** reference-parity
- **Effort:** S

