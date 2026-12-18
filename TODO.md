Prefix: BPOZ
Next: 333

`baskingspot/bs` stays out of scope; no experimental compiler lane is planned.

### BPOZ-182 · P1 · Make the lane build and test loop efficient across worktrees

- **Area:** Campaign tooling
- **Where:** zig launcher, build.zig, apps/zxsh/build.zig, scripts/zxsh-parity.py
- **Problem:** Measured 2026-12-05 on a 10-core Mac with a dozen lanes: a fresh worktree at the commit the integration checkout had built, sharing ZIG_LOCAL_CACHE_DIR, took 147 s for its first zxsh build against 5 s for an in-place rebuild, so identical sources in another worktree miss the Zig cache. Every edit recompiles zxsh as one unit. Load average reached 80 and the full gate took over 25 minutes instead of 14. The owner asks whether `kache` can cache Zig compilation and whether the worktree optimizations of the custom git build apply. The owner unblocked development-loop performance and algorithmic qualification blockers on 2026-12-18; broad runtime optimization remains deferred.
- **Recommendation:** Measure the loop (first build, rebuild after one edit, test binary, app tests, paired selection, progress gate), find why a second worktree misses and make it hit, evaluate the self-hosted backend and incremental compilation for the development loop, evaluate kache for Zig, and parallelize or reuse runner work where that is safe. Gates keep building and checking exactly what they do now.
- **Fix with:** make-it-fast
- **Effort:** L

### BPOZ-287 · P1 · zxsh reports check and parse errors on corpus files that Rust accepts

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, parser.zig, infer.zig
- **Problem:** At the frontier of 32ef6027, 112 of the 895 Z5 closing files carry these labels. Labels: ERR check.type-mismatch (58 files), ERR check.local-inference (36), ERR check.unresolved-name (12), ERR parse.expected-token (7), and other ERR codes. Each is a program Rust prepares cleanly and zxsh rejects, or an error that follows a refusal in the same file. More false check errors found by the BPOZ-284 and BPOZ-285 lanes: core/lib/perm.xsh:162-163 (a bare record returned into Result[Owner, Error] is not wrapped in Ok as Rust does; blocks test-chroot and test-uu-chroot), core/wc.xsh (Error? against Error; test-uu-wc.xsh), and a check.type-mismatch in core/tests/test-ln.xsh. Linux Z5 audit: the native ratchet does not prove the checker frontier is clear; the as-conversion repro in BPOZ-315 still yields false errors.
- **Recommendation:** For each file run `zxsht check` and reduce the first error that is not a consequence of a refusal to a minimal script; fix the rule against Rust's checker. Report errors that only follow a refusal with the label that causes them. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-329 · P1 · Reduce Linux qualification hosted-runner footprint fleet-wide

- **Area:** Linux qualification CI
- **Where:** .github/workflows/ci.yml; fleet runner capacity
- **Problem:** The sharded Linux qualification layout uses 19 concurrent hosted-runner slots, about 95% of the account's stated GitHub Free concurrency. This protects one BPOZ pipeline's latency but can queue or starve unrelated fleet work whenever other repositories are active.
- **Recommendation:** Optimize fleet-wide throughput rather than only BPOZ latency: evaluate niceforge or other owned capacity, measure queueing and runner-minute cost across concurrent fleet consumers, and only then choose a lower-slot or external-capacity design that preserves exact qualification coverage.
- **Fix with:** architect
- **Effort:** L

### BPOZ-330 · P1 · Consume structured Linux qualification execution evidence

- **Area:** Linux qualification CI
- **Where:** build.zig; scripts/gate-linux.sh; tests/gates/linux/check_sharded_record.py
- **Problem:** Coverage validation parses human-readable Zig build summaries with regular expressions. Output meant for people is not a stable execution contract, so formatting changes can weaken or break the evidence gate without any test lane changing behavior.
- **Recommendation:** Emit machine-readable qualification execution records from the build/test runner boundary, validate their schema and exact lane coverage, and keep human-readable summaries as presentation rather than evidence.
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

### BPOZ-194 · P2 · A 262143-element comprehension into bytes.concat times out in zxsht

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/eval.zig list comprehension and bytes.concat; core/tests/test-gnu-cut.xsh
- **Problem:** Blocked: the owner deferred all performance work on 2026-12-12; unblock when the owner resumes performance work. Found by the native-runner lane at 2c92eebef: `let boundary = bytes.concat([b"a" for _ in range(262143)])` inside a test passes in Rust xsht and exceeds a 5 s limit in the debug zxsht, so the first case of core/tests/test-gnu-cut.xsh hits the 120 s file watchdog and the file is rejected. The cost is not yet attributed between the comprehension, the list growth and bytes.concat.
- **Recommendation:** Measure each of the three steps at 1e4, 1e5 and 262143 elements in debug and release builds, find the superlinear one, fix it, and pin a bounded-time app test.
- **Fix with:** make-it-fast
- **Effort:** S

### BPOZ-288 · P2 · Types, methods and match forms the corpus uses are refused

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, lower.zig, eval.zig, host.zig
- **Problem:** At the frontier of 32ef6027, 290 of the 895 Z5 closing files carry these labels. Labels: this method (110 files), this match subject (61), this type (59), `match` (39), a record field of this type (27), this FsRoot method (26), this `if let` pattern (24), this `is` pattern (16), this `for` form (12), this list pattern binding (9), this match pattern, this constant form, the `as` operator, validated types. State after the first BPOZ-288 lane (merged; report .work/tmp/codex/bpoz-288.last): done are the for index form and the enumerate stage, byte-literal match arms, target-typed variant alternatives, Path.remove_dir/unlink/touch/relative_to/components/hardlink, Path.write with a positional mode, Float.sqrt, Bytes.compare, Bytes.strings, Map.is_empty, FsRoot.read_bytes/mkdir/symlink/readlink. Still to do: `match` forms (including `match try run.capture`), the `if let`, `is` and list patterns, binding a stream with `if let`, the constant form, validated types and the `as` operator, FsRoot `glob` and the other FsRoot methods of tests/xsh/stdlib/fs_root_methods.xsh, record constructor forms (more positional arguments than fields, field defaults, schema arguments), `range` in tests/xsh/for-index.xsh, an open argument to a nullable parameter, an operator on a typed error (core/tests/test-cpio.xsh), the error constructor of tests/xsh/error-families.xsh, and Path.write_lines, which works but stays refused because enabling it makes 8 tests of checker-modules and wc differ. State after the second BPOZ-288 lane (merged; report .work/tmp/codex/bpoz-288b.last): `match` arm forms, `is` and `if let` patterns, `guard let` annotations and Path.glob/rglob are done. Left: list and record match arms (tests/xsh/match-else.xsh `[0, _] =>` with guards, nominal-types.xsh `{id: "a", ..}`), list pattern binding (`if let [Err(left), Err(right)] = ...`, inferred-require.xsh), the `is {answer}` record pattern test and qualified `p.Ready` constructor tests (pattern-tests.xsh), `if let name is Str` on Any (opaque-any.xsh; enabling it exposes false check.dynamic-boundary errors, BPOZ-287), the constant form of typed-map-keys.xsh (a patch is kept at .work/tmp/codex/bpoz-288b-typed-map-keys-const.patch: it gives 8 passes and exposes 2 to 3 differences on Int keys of Map[UInt] in functions with an inferred return, BPOZ-289), validated types and `as Port` (bounded-types.xsh), record constructor scripts, FsRoot chmod/write_atomic/children/filesystem_stats/remove/read_regular/stat/rename, Path.write_lines (enabling it makes checker-modules differ on check.module-top-level, orphan doc comments, standard-module shadow and alias, duplicate module docs, and a wc FIFO test time out), binding a stream with `if let` (rmdir files), and an operator on a typed error (test-cpio.xsh). Linux Z5 audit: the named as-operator refusal still reproduces on tests/xsh/as-conversion.xsh; see BPOZ-315 for its additional false errors.
- **Recommendation:** Break "this method" and "this type" down by receiver and type with `zxsht check` over the files, and take them in order of files unblocked; several slices are expected, one commit each. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-289 · P2 · Inferred-type forms the corpus uses are refused

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, infer.zig, lower.zig
- **Problem:** At the frontier of 32ef6027, 209 of the 895 Z5 closing files carry these labels. Labels: assignment whose target type could not be checked (52 files), a value conditional with no completing branch (30), a var store involving an inferred type (25), this compound assignment (20), a generic schema argument (11), this dynamic module signature (11), `==` on an inferred type (10), an open argument to a nullable parameter (10), and about twenty rarer inference and try-block labels. Also owned here (found by the BPOZ-285 lane in core/chroot.xsh and core/tests/test-uu-whoami.xsh:40): "this Unit and Result[Unit] type join", "named argument spreads", "recursion with an inferred signature", "forward inference with an unavailable declaration-scope name". State after the first lane (merged 2026-12-06 as 1d71b1d7, seven commits ending c87c6bb0): inference for assignments, conditionals, stores and try blocks landed; test-bb-tsort, test-bb-grep, test-tsort, test-shuf, test-egrep, test-fgrep and test-sed now run. Still open: (a) a call to a proc with no declared return type is typed Unit where Rust types it Result[Unit, Error] (blocks the rest of test-mktemp with env.path). (b) dynamic module signatures (dynamic-module-imports, system-report-collect). (c) a value conditional with no completing branch (53 core scripts). (d) require(Union[...]) and the require_stripped/require_exact generic schema arguments. (e) an inferred rest parameter (typed-callable-verifier), inferred mixed Result failure types (uu-yes), recursion with an inferred signature (uu-du-1), an inferred return type with false "expected Bytes or Path" mismatches (uu-tail-1). (f) `value += ch` on a nullable local is refused where Rust reports check.operator-type. (g) diagnostics name an error variant type `E` where Rust writes `E.Failed`. (h) false inference errors in core/stat.xsh (stat.xsh:136, 154, 646, 647: check.type-mismatch "inferred types disagree", check.local-inference) that make test-stat time out and test-uu-stat and test-gnu-stat differ once unix.open_pty is bound; and core/tests/checksums.xsh:441 and 541. (i) `Str as UInt` and parse_uint type as Int (Rust: UInt, Result[Int]); `Ok(s as UInt)` in Result[UInt] is a false check error. Report: .work/tmp/codex/bpoz-289.last. Linux Z5 audit: the UInt conversion and Result inference discrepancy in tests/xsh/as-conversion.xsh still reproduces; see BPOZ-315.
- **Recommendation:** Group the labels by the inference rule behind them (bounded checking problem, nullable storage, module signatures), read Rust's src/sema/constraints.rs for each, and implement them in order of files unblocked. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-290 · P2 · Result statements and boolean assertions used by the lint test files are refused

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, lower.zig
- **Problem:** At the frontier of 32ef6027, 35 of the 895 Z5 closing files carry these labels. Labels: a `Result` value that is not propagated with `?` (18 files, the only label on 12) and an `and` or `or` assertion (18 files, the only label on 7), mostly tests/xsh/lint*.xsh. Linux Z5 audit: bd104d80 and 54968346 landed the direct changes; all 17 BPOZ-290 selection cases match. The lint consumers still have unsupported tests, and per-label ownership and the full consumer acceptance condition have not been verified.
- **Recommendation:** Read what Rust does with an unpropagated Result statement and with `assert a and b`, pair both, then run the 19 files. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-291 · P2 · zxsht lacks trace, fmt, grammar, highlight, ast, grep, help and listing commands

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/main_xsht.zig, apps/zxsh/src/
- **Problem:** At the frontier of 32ef6027, 47 of the 895 Z5 closing files carry these labels. Labels: `test.run_xsht_trace` (18 files), child xsht preparation (13), `xsht fmt` (6), `xsht trace` execution, `xsht ast`, `xsht grammar`, `xsht grep`, `xsht help`, `xsht highlight`, `xsht test --list`, `xsht test --help`, project discovery by `xsht check` and `xsht lint`, and `test.run_xsh`. Files held from Z3 and Z4 for raw JSONL traces (try-capture.xsh, typed-causes.xsh, par-map-result.xsh, sqlite.xsh, net.xsh, fs-path-frame-oracles.xsh, expression-continuations.xsh) wait on trace. Linux Z5 audit: b3368031 added trace and nested tooling, but child xsht preparation still refuses some tests and tooling-commands.xsh remains unsupported.
- **Recommendation:** Take trace first (the event schema in the Rust xsht crate, then `test.run_xsht_trace`), then each command with paired cases in the runner's xsht modes; add a mode where the runner has none. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-301 · P2 · The sweep still refuses 1,096 inventory files outside the native tests

- **Area:** XSH campaign Z5
- **Where:** scripts/zxsh-parity.py --sweep, apps/zxsh/src
- **Problem:** The the Z2 sweep receipt (20261205T093623Z-sweep-76181.json) reported 1,096 unsupported files among the examples, snippets, showcases, benches, core commands and libraries, and six unmeasured files. Z5 closes on the whole inventory, so each must match Rust or be listed with the capability that holds it. Linux Z5 audit at 97fb9ed2: the sweep reports 363 unsupported scripts, 157 unsupported core checks, 7 divergences and 6 explicitly unmeasured files (receipt 20261214T190314Z-sweep-1908291.json). At 3a3fd451, fixture receipt 20261214T211929Z-sweep-2518292.json reports 366 unsupported scripts, 157 unsupported core checks and six unmeasured files. The sole divergence was docs/snippets/tour/14-top-cpu.xsh, which samples live /proc PID and CPU-tick state separately for each runtime; the current sweep compares those rows literally.
- **Recommendation:** Rerun the sweep on the current head, rank the refusals by label as the frontier does, and file the labels no other ticket owns. At the gate the sweep reports no unsupported file outside the committed unmeasured list. Each call or form gets paired cases proven against Rust first; the ticket closes when its labels have left apps/zxsh/compat/progress/frontier.tsv and the tests they hid match their recorded macOS outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-302 · P2 · zxsht check and lint refuse --annotate, --compare-with, directory arguments, lint rules and lint --fix of checker fixes

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/main_xsht.zig, apps/zxsh/src/
- **Problem:** The BPOZ-296 lane implemented the rest of the xsht check and lint surface that tests/xsh/tooling-check.xsh and tooling-lint.xsh use (timing line, --strict message, --summary, unknown-option message, duplicate test names, imported parse errors; report .work/tmp/codex/bpoz-296.last). These parts are refused by name with zxsh.unsupported and their tests count as unsupported: `xsht check --annotate` (8 tooling-check tests), `--compare-with` and `--candidate-root` (2), directory arguments and project discovery for check and lint (config-aware discovery through xsht-config.ini include/exclude per directory, import-graph roots for lint; 10 tests plus the earlier discovery refusals), `xsht lint` rules, and `lint --fix` of fixes carried by check diagnostics (Rust applies them with a full reformat). Known differences no consumer test reaches: "duplicate module name" for a test sharing a type or error name and for a type sharing a function name is not reported; check.standard-module-alias (`use env as x`) is missing; statement `f (1, 2)` says "expected `)`" where Rust says "expected `)` after typed command argument"; statement `f.a.b (1)` is a parse error where Rust treats it as a command; `xs |> first .name` with an unresolved receiver omits Rust's extra check.field-access; `{x, 2}` and `{x, true}` are refused rather than reported as parse.set-literal; the timing line attributes all preparation time to the check stage. Recorded by the BPOZ-183 lane for `xsht test`: a timeout's detail differs from Rust when the test was waiting on a command ("canceled: process work was canceled by signal 15" in Rust) or ran a loop directly in its body; zxsht prints results in declaration order where Rust prints them as they finish (the paired comparison sorts them); files still run one after another where Rust schedules across files. Linux Z5 audit: tooling-check.xsh and tooling-lint.xsh tally 6 and 23 unsupported IDs respectively; checked-body comparison and lint rule refusals reproduce directly.
- **Recommendation:** Read the Rust xsht crate for each option and message, pair each against Rust first (the runner's xsht modes), then implement; an option not yet implemented is refused by name as zxsh.unsupported, never run as something else. Closes when the 35 tests match their recorded outcomes or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-310 · P2 · Compound `+=` on an indexed list element copies the element, so split -n r/N is quadratic and a native test is flaky

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/lower.zig place assignment (list_place_get, list_concat, list_set)
- **Problem:** Blocked: the owner deferred all performance work on 2026-12-12; unblock when the owner resumes performance work. `buckets[slot] += [item]` lowers to list_place_get into a temporary, list_concat into a new temporary and list_set back, so the inner list is shared with its parent during the concat and every append copies it. core/split.xsh round_robin appends every input line that way: `split -n r/1` over 10,240 lines of 32 bytes takes 2.3 s in a Debug zxsh and 1.2 s in ReleaseSafe, against 0.16 s for Rust XSH (the sample is dominated by Machine.newList, memset and release). core/tests/test-uu-split-1.xsh::test_uu_split_filter_broken_pipe runs that command with a 5 s process timeout; under the native runner's 12 workers on macOS it timed out in 2 of about 10 runs (err: timeout: process timed out at core/tests/support/uu.xsh:189), so the full native run intermittently reports 1 differ. Present at least since 6d2abc90; not caused by the BPOZ-307 fixes.
- **Recommendation:** Move the element out of its parent for the duration of the compound update (a take that leaves the slot empty, then list_set), so list_concat can append in place when the element is uniquely owned; add a paired case and a timing-insensitive app test that counts element copies.
- **Fix with:** make-it-fast
- **Effort:** M

### BPOZ-311 · P2 · The frontier run intermittently records cat-test failures, failing the zxsh-parity gate

- **Area:** XSH campaign Z5
- **Where:** scripts/zxsh-parity.py --frontier; core/tests/test-cat.xsh and core/tests/test-uu-cat.xsh under zxsht
- **Problem:** On macOS under concurrent load, `stat("/dev/fd/1")` intermittently fails with EBADF while `fstat(1)` succeeds in the same process. Rust XSH's shared `core/lib/operand_io.xsh` `standard_file` stats `/dev/fd/N`, so `core/tests/test-cat.xsh::test_cat_keeps_carriage_returns_unless_shown` fails with `fs-stat: /dev/fd/1: Bad file descriptor (os error 9)` under both interpreters: 16 of 500 loaded zxsht runs and 8 of 800 loaded pinned xsht runs (z5-reliab lane, 2026-12-13). The same diagnostic hit the 1a0b35a5 integration frontier in `core/tests/test-uu-cat.xsh::test_uu_cat_no_options_big_input`; that exact test then passed 20 of 20 isolated zxsht runs, while full-file repetitions failed 5 of 50 under zxsht and 2 of 50 under pinned xsht, each with the same `/dev/fd/1` error in `textio_a1.is_unsafe_overwrite`. A frontier run that hits it records one extra gap and fails the gate's baseline comparison. Evidence retention landed in 98cba685.
- **Recommendation:** Fixed upstream in the shared core library (laputa-systems/xsh#175: decide regular-file standard descriptors without a /dev/fd path lookup), then take it with the next XSH pin. Until then, rerun an affected cat-test frontier gap alone before treating it as a regression; do not mask it in the runner.
- **Fix with:** root-cause
- **Effort:** M
- **Blocked by:** laputa-systems/xsh#175

### BPOZ-314 · P2 · test-uu-tee warn-nopipe test intermittently differs in the native run

- **Area:** XSH campaign Z5
- **Where:** core/tests/test-uu-tee.xsh::test_uu_tee_linux_only_pipe_error_warn_nopipe_3 under zxsht (pinned 2c92eebef)
- **Problem:** During the z5-small batch gate on 218553f8, one native run recorded this test as differ (ratchet lost 1 id) and one frontier run recorded a new gap 'test: FAIL without a diagnostic' in the same file. The z5-small integrator measured 1 failure in 20 runs on both the pre-merge main binary and the merged one, so it predates the lane. The test pipes 100,000 numbered lines through tee into a FIFO whose reader has already closed, with a 10 s process timeout. Not yet reproduced; whether the reference also fails is unknown. Linux Z5 audit: the prior ratchet run passed the exact ID, but no loaded paired reproduction or fix establishes that the intermittent failure is gone. Follow-up at pinned Rust 065c8f98, with the same confined Linux fixture image: 40 paired exact-ID runs at four parallel workers beside four CPU hogs passed 40/40 on each runtime (maximum harness wall time 3.117 s on ZXSH, 0.799 s on Rust). No failure was reproduced; the earlier timeout under heavier load is not ruled out. At 3a3fd451, a second confined run used 40 parallel workers and 30 CPU hogs on four CPUs. Pinned Rust and ZXSH both passed 40/40 exact-ID runs; maximum wall time was 4.462 s and 18.056 s, respectively. The historical intermittent failure remains unexplained.
- **Recommendation:** Reproduce with the loaded parity-runner loop (40 parallel runs beside 30 CPU hogs, as used for the bpoz192 cases in baffb583 and 19734d8e) on zxsht and on pinned xsht, capture the failing run's evidence, then fix the side that is wrong or report a timing-dependent test upstream. Do not mask it in the runner.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-316 · P2 · Qualify TOML calendar values at the new XSH target

- **Area:** zxsh parity
- **Where:** tests/xsh-contract/toml/input-forms and apps/zxsh TOML adapter
- **Problem:** XSH 065c8f9889fd66af89a88f73cb46bd0fcc00a312 deliberately decodes TOML calendar values as strings after a49b767da; the foundation probe still asserts CodecError.UnsupportedValue and now exits 3 at its first date-time assertion.
- **Recommendation:** Preserve the foundation observation; add and verify the compatibility target behavior before qualifying this case.
- **Fix with:** A target-scoped TOML observation and calendar-value coverage in ZXSH.
- **Effort:** M

### BPOZ-317 · P2 · Qualify sparse-copy observation by filesystem

- **Area:** zxsh parity
- **Where:** tests/xsh-contract/rootfs/metadata-sparse-copy
- **Problem:** The Linux musl replay reports source holes, retained holes and estimated hole bytes on the replay filesystem, unlike the committed foundation observation. Size and content are unchanged.
- **Recommendation:** Verify range discovery on the target filesystem and distinguish the environment-sensitive expectations without counting an unexercised environment as a pass.
- **Fix with:** Record a filesystem-qualified sparse copy observation without replacing the foundation evidence.
- **Effort:** S

### BPOZ-319 · P2 · Triage Linux musl paired selection differences at the new XSH pin

- **Area:** zxsh parity
- **Where:** apps/zxsh/parity/selection.tsv; Linux target receipt 20261214T093948Z-selection-95121
- **Problem:** Complete exact-pin selection matched 5,244/5,349 with 104 differences and one invalid Darwin-only witness. The original not-prefix and missing widening snippet differences are fixed. Follow-on ownership is BPOZ-316 and 320–328.
- **Recommendation:** Use the family tickets and the paired receipt to clear the gate without admitting unexercised fixtures.
- **Fix with:** Case-level tickets and a verified paired selection at the pin
- **Effort:** M

### BPOZ-320 · P2 · Port Linux cgroup CPU option validation and qualify enforcement

- **Area:** zxsh parity
- **Where:** local/bpoz171-cpumax-* and local/bpoz222-cpumax-*
- **Problem:** On Linux, candidate refuses the CPU limit at prepare time. Rust validates zero, negative and invalid types, and reports Permission denied creating a cgroup for valid options on this VM.
- **Recommendation:** Separate validation from enforcement and obtain a writable delegated cgroup for the latter; label enforcement Needs environment.
- **Fix with:** Exact-pin paired Linux musl evidence at the listed cases
- **Effort:** M

### BPOZ-321 · P2 · Match target module callable compatibility and local shadowing

- **Area:** zxsh parity
- **Where:** local/module-callable-alias-success, local/bpoz147-s0-{param-name,default,required}, local/static-module-rebind-narrow, local/module-dynamic-byte-entry-call, module-names, local/validated-list-widening, local/cli-descriptor-test
- **Problem:** Rust and ZXSH disagree on exported callable defaults/parameter names, rebound modules, byte argument calls or where a standard module name may be shadowed.
- **Recommendation:** Compare each with the target check and correlate module work with z5-types and z5-check without resetting existing witnesses.
- **Fix with:** Exact-pin paired Linux musl evidence at the listed cases
- **Effort:** M

### BPOZ-322 · P2 · Reconcile target process, deferred cleanup and diagnostic observations

- **Area:** zxsh parity
- **Where:** local/defer-exit-failure, local/bpoz-exit-primary-assert, local/{stream-delegated-body-error,typed-stream-late-failure,typed-stream-yield-error,parse-int-result-edges,stream-parse-unhandled,run-resolved-argv0}, local/bpoz{181,171,190,210,174,219,222,224}-*
- **Problem:** Differences include explicit status completion effects, shell execution, process signals, deferred cleanup status, trace spans and error output. CPU budget cases are tracked separately.
- **Recommendation:** Dispatch process, runtime and trace evidence to the existing owners; prove which are target changes and which are Linux environment effects before changing expectations.
- **Fix with:** Exact-pin paired Linux musl evidence at the listed cases
- **Effort:** M

### BPOZ-323 · P2 · Triage Linux archive, CLI and typed stream selection differences

- **Area:** zxsh parity
- **Where:** local/cli-gnu-reset-*, local/bpoz{243,244,251,252,253,257,258}-*
- **Problem:** Paired logs include unsupported lowered CLI methods, cpio effect digest mismatches, type/try diagnostics and typed stream or process ownership mismatches.
- **Recommendation:** Separate stable archive bytes from host metadata; reproduce the CLI and typing deltas individually and route the typed cases to their existing lane.
- **Fix with:** Exact-pin paired Linux musl evidence at the listed cases
- **Effort:** M

### BPOZ-324 · P2 · Qualify target Linux network transfer and job observations

- **Area:** zxsh parity
- **Where:** local/bpoz{246,247,248,249,259}-*
- **Problem:** Network witnesses differ on Linux for request/redirect, file, mock, job, batch and HTTP/2 outcomes. No equivalent authorized fixture pass has been established for these rows.
- **Recommendation:** Compare exact Rust and ZXSH fixture launches and transport outputs; keep unexercised fixture-dependent cases out of the pass count.
- **Fix with:** Exact-pin paired Linux musl evidence at the listed cases
- **Effort:** M

### BPOZ-325 · P2 · Qualify Linux syscall and process fixtures on the target

- **Area:** zxsh parity
- **Where:** local/bpoz300-* selection cases
- **Problem:** The native Linux paired selection shows differences for inherited macOS unsupported witnesses for file attributes, partitions, IPC, sampling, open files, chroot and sockets, as well as the fake-children probe.
- **Recommendation:** Use separate Linux fixture evidence: validate the emulated metadata test without claiming real mount, namespace or device exercise; classify the unsupported witnesses against their actual Linux reference outcomes.
- **Fix with:** Per-platform fixture receipts and authorized Linux device coverage
- **Effort:** M

### BPOZ-326 · P2 · Reconcile Linux host utility and process selection behavior

- **Area:** zxsh parity
- **Where:** local/bpoz119-term-group, local/bpoz{266,277,282,292,293,299}-*
- **Problem:** The complete Linux selection finds process and TTY differences, host observation and credential differences, symlink errno differences, and worker and native CLI differences.
- **Recommendation:** Isolate sh and host-dependent cases and compare reference vs candidate at the target before porting.
- **Fix with:** Paired exact-pin Linux witnesses
- **Effort:** M

### BPOZ-327 · P2 · Compare remaining target sweep checker differences

- **Area:** zxsh parity
- **Where:** bench/codemode/contexts/checks, docs/snippets, tests/xsh and core/lib/sort_bulk.xsh
- **Problem:** Adding the target unix.fd_info kind field fixed all 16 core check divergences rooted in operand_io.xsh. The exploratory follow-up sweep reports 43 remaining divergences, including redundant-parens in sort_bulk.xsh and differences in result typing, module-name shadowing and diagnostics.
- **Recommendation:** Batch the remaining checker causes without dropping witnesses. Route overlapping module/check work to BPOZ-321.
- **Fix with:** Zero divergent Linux sweep at the pinned target
- **Effort:** M

### BPOZ-328 · P2 · Triage exact-pin Linux native reference failures

- **Area:** zxsh parity
- **Where:** Linux target inventory tests.tsv and the corresponding XSH tests
- **Problem:** All 17,166 cases finished, with ten failures spanning sandbox namespaces, mountpoint, deep paths, unreadable du input, Unix datagram nc and cksum hardware diagnostics.
- **Recommendation:** Run namespace and mount fixtures on an authorized environment; isolate path length, utility oracles and CPU feature expectations before attributing any remaining repro to XSH.
- **Fix with:** Fixture-qualified reference results and minimal reproductions for confirmed XSH bugs
- **Effort:** M

### BPOZ-331 · P2 · Port Linux qualification helper infrastructure from Python to XSH

- **Area:** Linux qualification CI
- **Where:** tests/gates/linux/*.py; scripts/gate-linux.sh; scripts/verify-linux-container.sh
- **Problem:** The sharded qualification workflow introduced several hundred lines of Python helper and validation infrastructure. That is useful bootstrap tooling but should not become a permanent Python dependency in a repository whose owned automation direction is XSH.
- **Recommendation:** Once ZXSH supports the required filesystem, process, archive and JSON behavior with qualified Linux evidence, port the helpers to XSH, keep behavioral fixtures, and remove the Python entry points when no caller needs them.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-332 · P2 · Make Linux qualification image external inputs reproducible

- **Area:** Linux qualification CI
- **Where:** tests/peers/ssh/Dockerfile.openssh; tests/gates/linux/qualification_image.py
- **Problem:** The qualification image cache key covers owned Dockerfile and script inputs, but not mutable Alpine repository contents or package resolution. A cache miss can therefore build a different tool environment at the same key inputs.
- **Recommendation:** Pin the Alpine base and package repository snapshot or package versions in a lock-owned input, include that input in the cache key, and prove a clean rebuild produces the expected package set.
- **Fix with:** reference-parity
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

### BPOZ-305 · P3 · zxsh spends two to five times Rust XSH's CPU on list comprehensions and byte loops

- **Area:** XSH campaign Z7
- **Where:** apps/zxsh/src/eval.zig, apps/zxsh/src/lower.zig
- **Problem:** Blocked: the owner deferred all performance work on 2026-12-12; unblock when the owner resumes performance work. Measured 2026-12-06 with the debug-profile zxsh the campaign builds against the verification-profile Rust xsh: `bytes.concat([b"a" for _ in range(262143)])` takes 0.49 s against 0.09 s; core/cut.xsh on one 256 KiB line takes 3.7 s against 2.0 s with `-d é -f2` and 7.8 s against 3.7 s with `-c4`. core/tests/test-gnu-cut.xsh needed concurrent tests (BPOZ-183) to fit the 120 s native limit and still takes 34.7 s against 20.8 s.
- **Recommendation:** First measure a release-mode zxsh on the same three inputs: the campaign binaries are Debug builds, and that alone may explain the gap. If a gap remains, profile the comprehension loop (list_extend of a one-item list per element in lower.zig) and the byte-indexing path.
- **Fix with:** make-it-fast
- **Effort:** M

