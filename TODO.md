Prefix: BPOZ
Next: 329

`baskingspot/bs` stays out of scope; no experimental compiler lane is planned.

### BPOZ-182 · P1 · Make the lane build and test loop efficient across worktrees

- **Area:** Campaign tooling
- **Where:** zig launcher, build.zig, apps/zxsh/build.zig, scripts/zxsh-parity.py
- **Problem:** Blocked: the owner deferred all performance work on 2026-12-12; unblock when the owner resumes performance work. Measured 2026-12-05 on a 10-core Mac with a dozen lanes: a fresh worktree at the commit the integration checkout had built, sharing ZIG_LOCAL_CACHE_DIR, took 147 s for its first zxsh build against 5 s for an in-place rebuild, so identical sources in another worktree miss the Zig cache. Every edit recompiles zxsh as one unit. Load average reached 80 and the full gate took over 25 minutes instead of 14. The owner asks whether `kache` can cache Zig compilation and whether the worktree optimizations of the custom git build apply.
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
- **Problem:** During the z5-small batch gate on 218553f8, one native run recorded this test as differ (ratchet lost 1 id) and one frontier run recorded a new gap 'test: FAIL without a diagnostic' in the same file. The z5-small integrator measured 1 failure in 20 runs on both the pre-merge main binary and the merged one, so it predates the lane. The test pipes 100,000 numbered lines through tee into a FIFO whose reader has already closed, with a 10 s process timeout. Not yet reproduced; whether the reference also fails is unknown.
- **Recommendation:** Reproduce with the loaded parity-runner loop (40 parallel runs beside 30 CPU hogs, as used for the bpoz192 cases in baffb583 and 19734d8e) on zxsht and on pinned xsht, capture the failing run's evidence, then fix the side that is wrong or report a timing-dependent test upstream. Do not mask it in the runner.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-315 · P2 · zxsht check falsely rejects two constructs in as-conversion.xsh that Rust accepts

- **Area:** XSH campaign Z5
- **Where:** tests/xsh/as-conversion.xsh; zxsh checker
- **Problem:** The z5-small lane's atomically support lets the checker reach `try { "-4" as UInt }` and `(7 | 8) as lucky` in tests/xsh/as-conversion.xsh, and zxsht check now rejects both; pinned Rust XSH accepts them.
- **Recommendation:** Pair each construct with a check case against the pinned oracle, fix the checker, and confirm the file checks clean.
- **Fix with:** reference-parity
- **Effort:** S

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
- **Problem:** Complete exact-pin selection matched 5,244/5,349 with 104 differences and one invalid Darwin-only witness. The original not-prefix and missing widening snippet differences are fixed. Follow-on ownership is BPOZ-316, 320–328 and existing BPOZ-186 and BPOZ-236.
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

### BPOZ-305 · P3 · zxsh spends two to five times Rust XSH's CPU on list comprehensions and byte loops

- **Area:** XSH campaign Z7
- **Where:** apps/zxsh/src/eval.zig, apps/zxsh/src/lower.zig
- **Problem:** Blocked: the owner deferred all performance work on 2026-12-12; unblock when the owner resumes performance work. Measured 2026-12-06 with the debug-profile zxsh the campaign builds against the verification-profile Rust xsh: `bytes.concat([b"a" for _ in range(262143)])` takes 0.49 s against 0.09 s; core/cut.xsh on one 256 KiB line takes 3.7 s against 2.0 s with `-d é -f2` and 7.8 s against 3.7 s with `-c4`. core/tests/test-gnu-cut.xsh needed concurrent tests (BPOZ-183) to fit the 120 s native limit and still takes 34.7 s against 20.8 s.
- **Recommendation:** First measure a release-mode zxsh on the same three inputs: the campaign binaries are Debug builds, and that alone may explain the gap. If a gap remains, profile the comprehension loop (list_extend of a one-item list per element in lower.zig) and the byte-indexing path.
- **Fix with:** make-it-fast
- **Effort:** M

### BPOZ-313 · P4 · The HTTP/2 fixture leaves an openssl serial file in the working directory

- **Area:** XSH campaign Z5
- **Where:** scripts/zxsh-h2-fixture.sh:36
- **Problem:** The fixture signs its server certificate with `openssl x509 -req ... -CAcreateserial` and no `-CAserial`, so openssl writes the serial file `.srl` into the current directory (the repository root for every gate run), leaving an untracked file in the main checkout.
- **Recommendation:** Pass `-CAserial "$scratch/ca.srl"` (or `-set_serial`) so the serial file stays in the fixture scratch directory, and confirm a gate run leaves `git status` clean.
- **Fix with:** none
- **Effort:** S

