Prefix: BPOZ
Next: 283

`baskingspot/bs` stays out of scope; no experimental compiler lane is planned.

### BPOZ-182 · P1 · Make the lane build and test loop efficient across worktrees

- **Area:** Campaign tooling
- **Where:** zig launcher, build.zig, apps/zxsh/build.zig, scripts/zxsh-parity.py
- **Problem:** Measured 2026-12-05 on a 10-core Mac with a dozen lanes: a fresh worktree at the commit the integration checkout had built, sharing ZIG_LOCAL_CACHE_DIR, took 147 s for its first zxsh build against 5 s for an in-place rebuild, so identical sources in another worktree miss the Zig cache. Every edit recompiles zxsh as one unit. Load average reached 80 and the full gate took over 25 minutes instead of 14. The owner asks whether `kache` can cache Zig compilation and whether the worktree optimizations of the custom git build apply.
- **Recommendation:** Measure the loop (first build, rebuild after one edit, test binary, app tests, paired selection, progress gate), find why a second worktree misses and make it hit, evaluate the self-hosted backend and incremental compilation for the development loop, evaluate kache for Zig, and parallelize or reuse runner work where that is safe. Gates keep building and checking exactly what they do now.
- **Fix with:** make-it-fast
- **Effort:** L

### BPOZ-212 · P1 · The zxsh app test suite takes ten minutes per run

- **Area:** Campaign tooling
- **Where:** apps/zxsh/build.zig test step; apps/zxsh/src/tests.zig and the other test roots
- **Problem:** Measured by the BPOZ-182 lane: `(cd apps/zxsh && ../../zig build test --summary all)` took 636 s wall and 206 s CPU for 465 tests, of which the test runner spent nine minutes executing and one minute compiling. Every lane runs the suite at least once per slice and the integrator once per batch, so it is the largest fixed cost in the lane loop after the gates.
- **Recommendation:** Profile the suite per test (wall and CPU), find what dominates (child processes started serially, sleeps and timeouts waited out, Debug allocator cost, a few very slow tests), and cut it without removing or weakening any test: run independent tests in parallel if the runner allows, replace waited-out timeouts with event-driven waits, share expensive fixtures. Report before and after per-test distributions.
- **Fix with:** make-it-fast
- **Effort:** M

### BPOZ-213 · P1 · Three ratcheted native tests regressed on the merged Z3 head

- **Area:** XSH campaign Z3
- **Where:** tests/xsh/guarded-row-null-input.xsh, tests/xsh/full-inference-conversions.xsh, tests/xsh/full-inference-membership.xsh, tests/xsh/full-inference-pattern-guards.xsh
- **Problem:** Found by the full native run on the merged Z3 head at 2c92eebef (receipt 20261205T205441Z-native-66152.json, rerun on the files with BPOZ-210 merged: 20261205T210423Z-native-85873.json). Lost against passing.txt: guarded-row-null-input::test_guarded_row_null_inputs_preserve_scope_execution (Z2 and Z3 closing sets; zxsh now reports check.type-mismatch "completions of proc `execute` produce `Unit` and `Result[Unit, Error]`" for a script Rust runs), full-inference-conversions::test_conversion_rejects_unresolved_invalid_and_dynamic_sources and full-inference-membership::test_full_inference_membership_preserves_container_domains. Also differs: full-inference-pattern-guards::test_full_inference_guarded_payload_reaches_an_optional_annotation_through_else_if. One of the lanes merged on 2026-12-05 (scope and proc completion typing in BPOZ-172, guarded statements in BPOZ-210, else-if after if-let in BPOZ-171, Result conditions in BPOZ-208) changed the rule. The native gate fails on any differing, spurious or rejected test.
- **Recommendation:** Run each file with --native-only, reduce every failure to a minimal script that differs between the Rust binary and zxsh, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-220 · P1 · Native runner rejects a file whose reference run outlasts the watchdog, and leaves its children running

- **Area:** Campaign tooling
- **Where:** scripts/zxsh-parity.py (native file watchdog), core/tests/test-gnu-od.xsh
- **Problem:** core/tests/test-gnu-od.xsh::test_gnu_od_big_w_log pipes 12,148,002,021 bytes through Darwin `tr -s`. Measured by the BPOZ-183 follow-up lane on 2026-12-05: Debug zxsh writes the bytes in 3.35 s and pinned Rust XSH in 4.69 s, but `tr` needs about 313 CPU seconds, so the Rust reference itself was still running after 70 s and no interpreter can finish the file inside the 120 s per-file watchdog on this host. Since BPOZ-215 made the test executable in zxsh, the runner times the file out and rejects its seven tests, which fails the native gate. The watchdog also killed only zxsht: the zxsh child and `tr` kept running and used CPU until they were killed by hand.
- **Recommendation:** Keep the watchdog as the hang guard, but judge slowness against the reference: when a file exceeds the limit, time the reference xsht on the same file under the same harness; if the reference needs more than half the limit, rerun the candidate with a limit of three times the reference wall time and record the file as slow in the reference in the receipt and the summary. A candidate that exceeds the scaled limit is still rejected. Kill the whole process group when a watchdog fires. Add self-test controls for a slow reference that the candidate matches, a slow reference the candidate still outlasts, and a child left behind by a killed run.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-221 · P1 · Regressions on the merged head: two spurious passes in assertions.xsh, a deferred-result differ and a doubled diagnostic

- **Area:** XSH campaign Z3
- **Where:** tests/xsh/assertions.xsh, tests/xsh/ceremonial-propagation.xsh, apps/zxsh/parity/cases/try-retry
- **Problem:** Found by the full native and paired runs on 29819665 at 2c92eebef (receipts 20261205T215624Z-native-76312.json and 20261205T221329Z-selection-50607.json). tests/xsh/assertions.xsh::test_assertion_defers_preserve_primary_failure and ::test_unit_tail_and_non_tail_asserts_fail matched their recorded outcome at 57859281 and are now spurious passes (Z3 closing set). tests/xsh/ceremonial-propagation.xsh::test_a_deferred_result_fails_the_same_with_and_without_propagation differs. The paired case local/try-retry-module-proc differs: zxsh prints an extra `err[runtime.error]: invalid integer` diagnostic before the uncaught-error report that Rust prints alone. The lanes merged between the two heads are BPOZ-192, 213 (second commit), 215, 216 and 219 (second commit). The native gate fails on any differing, spurious or rejected test.
- **Recommendation:** Bisect over the merges between 57859281 and 29819665, fix the rule that changed, and pair each regression.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-222 · P1 · `spawn run` passes env overlays, redirection targets and flag values to the child as argv

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/lower.zig:3301-3318, apps/zxsh/src/eval.zig spawnChild (about 10429)
- **Problem:** Z3 gate review finding (runtime review of 657625fc..29819665 against Rust XSH 2c92eebef, 2026-12-05). lower.zig puts every operand of `spawn run` into one list and spawnChild turns each into an argv word; Rust (src/runtime/eval/lower/commands.rs:479-500) lowers spawn through the same operands as a plain run. `spawn run VALUE=underlay /bin/sh -c 'echo $VALUE'`: Rust prints `underlay`, zxsh an empty line. `spawn run /bin/echo hello > log`: Rust writes the file, zxsh prints `hello log`. `--accept=[7]` panics at lower.zig:211 and `--cpumax=1` exits 70 with an internal verifier error. core/xargs.xsh:424 and core/lib/awk.xsh:2914 use these forms.
- **Recommendation:** Lower spawn through the run operand model (overlays, redirections, flags) and pair each operand kind, including the flags zxsh must refuse as unsupported rather than crash on.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-223 · P1 · Block-scope exit does not release locks, spawned children or stream producers, and releases after the defers

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/eval.zig (value release about 2117, popFrame about 3321, scope exit)
- **Problem:** Z3 gate review finding (runtime review of 657625fc..29819665 against Rust XSH 2c92eebef, 2026-12-05). Rust (src/runtime/eval.rs:7541, 7604-7630) unlocks every lock a scope owns and cancels the scope's children before its deferred actions run, at the exit of every block scope. zxsh frees a lock only on unlock, a `with` scope or interpreter teardown, and stops a spawned child or an unconsumed `run.stream` producer only when its slot is overwritten or the function frame ends, after the defers. Witnesses: a loop taking the same lock each iteration exits 3 with "fs-lock: Resource temporarily unavailable" in zxsh and 0 in Rust; a child spawned in an `if` block is still alive after the block; a defer that probes the child finds it alive; an unconsumed `run.stream` in a block runs to completion and creates its file; a child spawned in a `tempdir` scope outlives the directory.
- **Recommendation:** Give each block scope ownership of the resources created in it and release them in Rust's order at every exit path (fallthrough, break, continue, return, ?, fail, cancellation); pair each witness and each exit path.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-224 · P1 · Shutdown by signal: a running defer is abandoned, `time.sleep` is not interruptible, and an interrupted `wait h?` exits silently

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/eval.zig:7731 (shutdown check), 7582-7601 (sleep), waitHandle about 10594
- **Problem:** Z3 gate review finding (runtime review of 657625fc..29819665 against Rust XSH 2c92eebef, 2026-12-05). Rust (eval.rs:4456-4462) lets deferred cleanup run to completion on a non-forced shutdown; zxsh checks for shutdown before every instruction, including inside cleanup, so a TERM during a defer skips the rest of it (Rust prints `cleanup done` and writes the file, zxsh does neither; both exit 3). Rust sleeps in short slices and handles pending signals (lowered_run.rs:5962-5975); zxsh sleeps the whole duration, so `sleep 3s` with TERM exits after 3.0 s instead of 0.27 s, a TERM hook runs late and a spawned child's side effect happens. `wait h?` interrupted by TERM exits 3 with no message; Rust prints "err: canceled: process work was canceled by signal 15" with the location (waitHandle does not mark the cancellation as a shutdown cancellation, unlike eval.zig:10916).
- **Recommendation:** Match Rust's shutdown state machine: non-forced shutdown defers to cleanup completion, a second signal forces; make every blocking primitive (sleep, wait, wait_timeout) observe pending signals and hooks; pair each with signals delivered at controlled moments.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-225 · P1 · A redirection target is truncated before the executable is resolved, and `unix.exec_env` ignores the enclosing `cd` scope

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/eval.zig:11216-11240 and 10794-10800 (redirections), 4844 (exec_env cwd)
- **Problem:** Z3 gate review finding (runtime review of 657625fc..29819665 against Rust XSH 2c92eebef, 2026-12-05). `run.status /missing > log` with an existing `log`: Rust (process.rs:4052-4079, 4151) resolves the executable before opening any redirection and leaves the file intact; zxsh opens and truncates it first, in the direct path and the plan path (a comment at eval.zig:10925 claims this matches Rust). `unix.exec_env` inside a `cd` scope: Rust (module_unix.rs:447-449) uses the scope's cwd and prints `inner`; zxsh changes directory only when the plan names a cwd and prints `outer`. The front-end review adds: the app test at apps/zxsh/src/tests.zig:7763-7767 (changed in 6ffb3b29) uses p"/bin/true", which does not exist on macOS, and so encodes zxsh opening the redirect before the lookup; Rust xsht fails that test with "executable not found" (src/runtime/process.rs:4345-4348, 4769-4773). For `process.run` with a missing executable, script mode: Rust returns Ok(status) with exit_code Err "status was not an exit", zxsh returns Err with ENOENT; xsht mode: Rust returns Err "executable not found: …", zxsh returns Ok or ENOENT (the `missing` test at tests.zig:7748 depends on this too).
- **Recommendation:** Resolve before opening in both paths, fix the comment, and apply the scope cwd in exec_env; pair not-found, not-executable and directory targets with truncating and appending redirections.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-226 · P1 · zxsh accepts uses of a released resource and `exit` without the `process` effect, which Rust rejects at check time

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/check.zig (no resource-state tracking; effect check about 7877)
- **Problem:** Z3 gate review finding (runtime review of 657625fc..29819665 against Rust XSH 2c92eebef, 2026-12-05). Rust (src/sema/check/resource.rs) reports `check.use-after-release` for a double `wait h`, `wait` after `cancel`, and `lock.path` after `fs.unlock`, and exits 2; zxsh runs the programs and exits 0. Rust also rejects `exit` in a proc without the `process` effect with `check.effect-violation`; zxsh requires the effect only in signal-hook procs and runs the proc.
- **Recommendation:** Port the resource-state analysis (released, moved, maybe-released across branches and loops) with its diagnostics and spans, and the `exit` effect rule; pair every branch of resource.rs.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-228 · P1 · A failed `run` inside a proc that returns `Result` is fatal; Rust returns `Err` to the caller

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/eval.zig:6165-6220 (recoverable, observed_error), 6387-6398 (routeFailure)
- **Problem:** Z3 gate review finding (front-end review of 657625fc..29819665 against Rust XSH 2c92eebef, 2026-12-05). `proc f() -> Result[Unit] { run false; Ok() }` then `match f() { Ok(_) => print "ok"; Err(e) => print "err" }`: Rust exits 0 and prints `err` (src/runtime/run.rs:13-23, RunErrorBoundary::propagates); zxsh exits 3 with the uncaught command failure. observed_error handles only worker_fault, assertion and propagated; command and process failures fall to `else => null` and routeFailure treats them as fatal, although `recoverable` handles them. The same holds for `let r = f()`, `f() is Err(_)`, `f()?` inside another Result proc, `run.text false`, and all of these inside `with`, `cd` and `env` scopes and under defer. `proc f() { run false }` is also not inferred as fallible (zxsh reports check.pattern-type).
- **Recommendation:** Route command and process failures through the Result boundary as Rust does, infer fallibility for procs whose body runs commands, and pair every form in the finding plus `within` and `retry` around a failing run.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-229 · P1 · The parser accepts source Rust rejects: command-word characters, `run` words closed by `]` and `)`, interpolation in expression strings, and `as _`

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/parser.zig:3335-3360 (command words), 1666 (match-arm alias); no rule for expression-string interpolation
- **Problem:** Z3 gate review finding (front-end review of 657625fc..29819665 against Rust XSH 2c92eebef, 2026-12-05). In each case Rust exits 2 and zxsh runs the program. (1) The command-word scanner adds any byte to a word (Rust src/syntax/lexer.rs:320-395): `run echo a^b`, `print a ^ b`, `run echo ~`, `run echo ~/x`, `run echo a\b`, `run echo héllo` (lex errors) and `run echo =x` (parse.expected-command-arg). (2) Inside brackets or call arguments zxsh ends a `run` word at `]` and `)` (commits b2ba446b, d00ec437): `[run.text echo a]`, `ok(run.status true)`, `[run.status true, run.status false]`, a comprehension filter `if run.status true` (Rust: parse.expected-token). (3) Interpolation in an expression string (Rust src/syntax/parser/expr.rs:1657-1676, parse.expr-string-interpolation): `let s = "a ${1}"`, in call arguments, lists and `fail`. (4) A match-arm alias `as _` (Rust src/syntax/parser/pattern.rs:270, parse.pattern-alias-name): parser.zig:1666 drops the `_`. Also: a line continuation without a space is lex.unexpected-character in Rust and parse.line-continuation in zxsh.
- **Recommendation:** Port each lexer and parser rule with its diagnostic code and span; pair every witness and the accepted neighbors of each rule so nothing valid is newly rejected; rerun the paired selection rows that use command words.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-230 · P1 · The checker rejects programs Rust accepts: a braceless `fail` match arm at a Unit tail, nested mixed value-`if`, and a value after `return`

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/check.zig:9059 (checkMatchArm), 18360-18424 (ifValueExpected), 25136-25155 (isValueIf); apps/zxsh/src/tests.zig value-conditional test
- **Problem:** Z3 gate review finding (front-end review of 657625fc..29819665 against Rust XSH 2c92eebef, 2026-12-05). `proc g() { let r: Result[Int] = Ok(1); match r { Ok(c) => fail "code"; Err(e) => fail "y" } }; g()`: Rust exits 3 with "validation: code"; zxsh exits 2 with check.type-mismatch "expected Unit, found Result[<unknown>, Error]" (scalar matches, mixed arms and `test` bodies too, so tests/xsh/fail.xsh, stdlib/source_locks.xsh and parser-diagnostics.xsh are affected). `pure f(n: Int) -> Int { if n > 0 { if n > 5 { return 1 } else { 2 } } else { 3 } }` and `pure f(flag: Bool) -> Int { if flag { return 1; 5 } else { 6 } }`: Rust exits 0; zxsh exits 2 with check.ignored-result (and check.missing-return). The app test "a value conditional with no completing branch is named as unsupported" was loosened from checking the first diagnostic to accepting any diagnostic, which hides two spurious check.ignored-result errors on a source Rust accepts.
- **Recommendation:** Fix the completion and value-position rules, restore the test to assert the exact outcome Rust gives, and pair each witness with its neighbors.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-232 · P1 · A nested `xsht check` that is partly refused counts as passed, and four runner paths have no self-test control

- **Area:** XSH campaign Z4
- **Where:** scripts/zxsh-parity.py (nested check refusal recording from 7f5830b8, judge, self-test controls)
- **Problem:** Z3 gate review finding (front-end review of 657625fc..29819665 against Rust XSH 2c92eebef, 2026-12-05). The control `check-preparation-mixed_files` expects "passed" for `xsht check lookup.xsh invalid.xsh` although zxsh refused lookup.xsh, so a test can enter the passing ratchet with half its subject unchecked; nested script runs treat the same mix as refused (2a91dae9), and captured_differences does not replay nested checks. Controls are missing for: a differing trace summary in xsht-trace mode (should be differ), a missing trace tool, the test-preparation descriptor passing through a non-zxsh process or a grandchild, and the older rule that turns a failed result containing `err[zxsh.unsupported]` into unsupported. Also recorded: judge() never looks at the Rust exit status, so a construct Rust rejects and zxsh refuses scores unsupported, and the native mode compares neither message text nor span ends.
- **Recommendation:** Make a partly refused nested check refuse the test, as nested runs do, and regenerate nothing by hand: any id that leaves passing.txt because of it is listed in the commit. Add the four controls. Decide and document the two recorded limits in docs/roadmap.md "Progress ratchet".
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-255 · P1 · Constructs merged for Z4 unmask 35 native differs

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src check, lint, CLI entry and xsht tools
- **Problem:** The native gate on a62f8f12 scored 38 differ. None passed before: batch 2 (BPOZ-245, 251, 252, 253) let these tests run further. Groups on main 675964c5: (1) 21 IDs in core/tests/test-bb-readlink.xsh, test-bb-realpath.xsh and test-gnu-readlink.xsh: the applet check reports check.redundant-parens on `match fs_misc.canonical(...) {...}` and `match Path.parse_bytes(name)?.resolve() {...}`, which Rust accepts. (2) tests/xsh/checker-commands.xsh: no check.try-context for `proc bad() [process] -> Unit { run.status false ? }`. (3) tests/xsh/full-inference-pattern-guards.xsh: two error-variant subject inference tests. (4) tests/xsh/lint-dead-code.xsh: three dead-code reports after a match or loop whose branches all exit. (5) tests/xsh/signature-cli.xsh: five tests (rest after option termination, explicit CLI help, selected CLI imports). (6) tests/xsh/without.xsh: nested without regions. (7) tests/xsh/api-tool.xsh stdin queries and tests/xsh/tooling-config.xsh `xsht test --list`. test-wget TLS and the archive-unpack cancellation test belong to BPOZ-246 and BPOZ-105.
- **Recommendation:** For each group find the Rust rule, prove a paired case against the Rust binary and implement the rule. A tool surface held for a later milestone must be refused with zxsh.unsupported so the test scores unsupported. End with 0 differ on each file under --native-only.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-262 · P1 · Third Z4 batch regresses collect, par-map-stop and a Z2 inference test

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src check.zig, lower.zig, eval.zig, main/CLI
- **Problem:** Native gate on 051292b9, reproduced on main e90e5d71. Regressions of ids that matched at b5a77b70: tests/xsh/collect.xsh (12 ids, now rejected: check.type-mismatch on `yield Err(error.failure("no"))`, check.yield "cannot yield from a retry block", check.collect-item), tests/xsh/par-map-stop.xsh (9 Z3 closing ids, rejected, and the run times out after 120 s), tests/xsh/full-inference-callable-lists.xsh::test_full_inference_reuses_call_site_with_changing_generic_target (Z2 closing id, now unsupported). New differs: tests/xsh/checker-boundaries.xsh (4: the conflicting standard record name is no longer rejected with status 2; three wide type size limit tests), tests/xsh/tooling-commands.xsh (2: `xsht test --help` and top-level help text), core/tests/test-uu-pr.xsh::test_uu_pr_offset_large_value_does_not_abort_under_memory_limit.
- **Recommendation:** Bisect each between a62f8f12 and main with --native-only on the file, name the commit, and fix the rule it broke with a paired case that fails before the fix. Z2 867 of 867 and Z3 304 of 304 must hold again; every other id ends passed or unsupported.
- **Fix with:** root-cause
- **Effort:** L

### BPOZ-268 · P1 · Non-UTF-8 path creation reports Unexpected, and test-head is rejected for an argv splice

- **Area:** XSH campaign Z4
- **Where:** vendor/zio/src/os/fs.zig errnoToFileOpenError, apps/zxsh/src fs adapter and check.zig argv conversion
- **Problem:** Native run on main 4b49ad47. (1) 24 core applet test files have ids that now run and differ: creating a file whose name is not valid UTF-8 fails in vendor/zio createat with an errno that errnoToFileOpenError sends to unexpectedError, so XSH sees "Unexpected" without an errno where the tests assert errno 84 or 92 (EILSEQ), and a debug build prints a stack trace on stderr. Files: core/tests/test-base32.xsh (1), core/tests/test-base64.xsh (1), core/tests/test-cat.xsh (1), core/tests/test-cut.xsh (1), core/tests/test-expand.xsh (1), core/tests/test-fmt.xsh (1), core/tests/test-join.xsh (1), core/tests/test-md5sum.xsh (1), core/tests/test-more.xsh (1), core/tests/test-nl.xsh (1), core/tests/test-paste.xsh (1), core/tests/test-readlink.xsh (1), core/tests/test-realpath.xsh (1), core/tests/test-shuf.xsh (1), core/tests/test-sum.xsh (1), core/tests/test-tac.xsh (2), core/tests/test-touch.xsh (1), core/tests/test-truncate.xsh (2), core/tests/test-tsort.xsh (1), core/tests/test-unexpand.xsh (1), core/tests/test-unlink.xsh (2), core/tests/test-uu-base64.xsh (1), core/tests/test-uu-dircolors.xsh (1), core/tests/test-uu-unlink.xsh (1). (2) core/tests/test-head.xsh (16 ids) is rejected: check.argv-conversion "splice item cannot convert to argv" at `run.text @args` (lines 189 and 200), which Rust accepts.
- **Recommendation:** Map EILSEQ in the zio open and create paths to a named error and carry the errno to the XSH failure as Rust does, with a unit test in the library and a paired case; find every other fs call that can meet EILSEQ. For test-head, reduce the splice to a paired case under --diagnostics exact and implement the conversion rule. End with 0 differ and 0 rejected on every listed file.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-269 · P1 · zxsht takes 58 s on checker-boundaries.xsh where Rust takes 1.6 s

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src check.zig, types.zig (type size limit, commit 80662033)
- **Problem:** On ee0d8406 `zxsht test tests/xsh/checker-boundaries.xsh` runs 58.4 s (57 s user) against 1.6 s for the Rust reference (its two wide-type tests take 220 ms and 562 ms). The frontier run stops with "zxsht crashed on tests/xsh/checker-boundaries.xsh: CRASH timed out after 60s" and cannot write frontier.tsv, which blocks the Z3 gate. The file ran for the first time after the second Z4 batch; the type size limit rule arrived in 80662033.
- **Recommendation:** Profile the file per test, find the superlinear step (type size counted by re-walking shared types, or wide record types rebuilt per field) and make it linear with a memo, keeping the limit and its diagnostics exact. Add a unit test that bounds the work, not the wall time.
- **Fix with:** make-it-fast
- **Effort:** M

### BPOZ-270 · P1 · zxsh no longer cross-builds for Linux

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src archive_extract.zig, archive_list.zig, compression.zig, eval.zig, host_http.zig and other Z4 adapter files; apps/zxsh/build.zig
- **Problem:** `cd apps/zxsh && ../../zig build -Dtarget=aarch64-linux-musl` succeeded at b5a77b70 and fails on main 40123098: "type 'void' does not support field access" and "type 'void' not a function" in archive_extract.zig, archive_list.zig, compression.zig, eval.zig:15786 and host_http.zig, and std/crypto/aes/soft.zig "variable of type comptime_int must be const or comptime". The Z4 adapters are the portable-adapters milestone, and no gate cross-builds zxsh, so the break went unseen.
- **Recommendation:** Restore the aarch64-linux-musl and x86_64-linux-musl builds: use the portable descriptors and zio calls the libraries already use on Linux, and select the AES path the way libs/tls does. Add the two cross builds to a gate step that runs in the static check so the build cannot break silently again.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-273 · P1 · The SSH submitted-transport-error witness does not run: the fixture shell leaves $PPID empty and zxsh refuses `error is .Transport {..}`

- **Area:** XSH campaign Z4
- **Where:** scripts/zxsh-ssh-fixture.sh, apps/zxsh/src/check.zig, apps/zxsh/src/lower.zig, apps/zxsh/compat/progress/Z4.witnesses.txt
- **Problem:** The Z4 gate names the SSH submitted-transport-error id as a composed witness, and tests/xsh/ssh-exec.xsh::ssh_lost_connection_after_submission_is_a_submitted_transport_error is not in Z4.witnesses.txt. Two causes, found at 32ef6027. (1) The test runs `kill -9 $PPID; sleep 5` on the peer. scripts/zxsh-ssh-fixture.sh runs sshd as the current user, whose login shell on this host (ish) does not set $PPID, so the connection survives and Rust XSH fails the test too. With `ForceCommand exec $scratch/posix-shell` in the sshd config, where posix-shell is `#!/bin/sh` followed by `exec /bin/sh -c "$SSH_ORIGINAL_COMMAND"`, the command's parent is the sshd session and Rust passes the test in 88 ms through the Transport branch. (2) zxsht then refuses the file at 436:25, `assert error is .Transport {..}`, as "this `is` pattern".
- **Recommendation:** Make the fixture run commands through /bin/sh as above and confirm the other 49 SSH witness ids still match. Support `is` with an error-variant record pattern (`.Variant {..}` and with named fields) on a typed error value, paired against Rust including a non-matching variant and a misspelt variant. Then make the unchanged id match under the fixture and add it to Z4.witnesses.txt with its fixture variables.
- **Fix with:** reference-parity
- **Effort:** M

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

### BPOZ-194 · P2 · A 262143-element comprehension into bytes.concat times out in zxsht

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/eval.zig list comprehension and bytes.concat; core/tests/test-gnu-cut.xsh
- **Problem:** Found by the native-runner lane at 2c92eebef: `let boundary = bytes.concat([b"a" for _ in range(262143)])` inside a test passes in Rust xsht and exceeds a 5 s limit in the debug zxsht, so the first case of core/tests/test-gnu-cut.xsh hits the 120 s file watchdog and the file is rejected. The cost is not yet attributed between the comprehension, the list growth and bytes.concat.
- **Recommendation:** Measure each of the three steps at 1e4, 1e5 and 262143 elements in debug and release builds, find the superlinear one, fix it, and pin a bounded-time app test.
- **Fix with:** make-it-fast
- **Effort:** S

### BPOZ-195 · P2 · Handler header, dynamic-boundary and integer-division diagnostics differ from Rust

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/parser.zig parseBlockWithPair, parseGuard, parsePatternBranch
- **Problem:** Exposed by the BPOZ-171 run forms at 2c92eebef: native tests that now reach their nested scripts differ from Rust. These are causes 1, 2, 3, 27 as numbered in the body of commit e782212e (campaign/bpoz-171), which gives the test ids, a minimal witness and both outputs for each: (1) The handler header parser expects a close pipe before it can diagnose excess parameters. (2) A legacy exterior error-handler header takes the ordinary missing-brace path. (3) List[Any].get assigned to Result[Int] misses the dynamic-boundary diagnostic. (27) A second slash in // is treated as a bare path instead of naming the unsupported integer-division operator. The native gate fails on any differing test.
- **Recommendation:** Pair each witness against the Rust binary, match Rust, then rerun the named native tests on a build that has the run forms and fix what the witness hid.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-196 · P2 · Parser diagnostics differ from Rust: bare commands, fold arity, continuations, shell tests, index dots, reserved names, empty pipes

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/lexer.zig; apps/zxsh/src/parser.zig parsePrimary, binaryOp, parseIndexSuffix, decodeBytes
- **Problem:** Exposed by the BPOZ-171 run forms at 2c92eebef: native tests that now reach their nested scripts differ from Rust. These are causes 4, 9, 11, 21, 47, 48, 50 as numbered in the body of commit e782212e (campaign/bpoz-171), which gives the test ids, a minimal witness and both outputs for each: (4) Bare proc-command heads fall back to name, arithmetic or ignored-value diagnostics. (9) A third fold-block parameter never reaches the arity diagnostic. (11) A backslash-newline in an expression falls into generic expression recovery. (21) A shell test in a condition parses as a malformed list instead of foreign syntax. (47) Separated dots in an index take the field-suffix recovery path instead of the index delimiter diagnostic. (48) The binding error omits the reserved name and its rename hint. (50) Empty pipes become an expression error instead of a block parameter diagnostic. The native gate fails on any differing test.
- **Recommendation:** Pair each witness against the Rust binary, match Rust, then rerun the named native tests on a build that has the run forms and fix what the witness hid.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-197 · P2 · Checker reports a different diagnostic than Rust for eight invalid programs

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/parser.zig parseStmt, parseFunc, parseLet, chain, record fields, scalar-match arms; apps/zxsh/src/check.zig checkListedStmt
- **Problem:** Exposed by the BPOZ-171 run forms at 2c92eebef: native tests that now reach their nested scripts differ from Rust. These are causes 5, 6, 7, 8, 10, 14, 16, 19 as numbered in the body of commit e782212e (campaign/bpoz-171), which gives the test ids, a minimal witness and both outputs for each: (5) Record construction of opaque Status misses the runtime-only diagnostic. (6) The removed record.require namespace API misses the schema migration diagnostic. (7) The invalid + operator reports a type mismatch in place of an operator-domain error. (8) reveal_type is unresolved before its intrinsic arity can be diagnosed. (10) An invalid inner iterator in a map comprehension uses the list comprehension diagnostic. (14) The removed abort diagnostic offers a rewrite in an expression and when force is present. (16) An invalid guarded return at entry lets the following diagnostic disappear. (19) A scalar tail in a pure Unit callable goes through statement discard instead of return-type checking. The native gate fails on any differing test.
- **Recommendation:** Pair each witness against the Rust binary, match Rust, then rerun the named native tests on a build that has the run forms and fix what the witness hid.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-198 · P2 · Ten accepted-or-misdiagnosed forms: print call, negative index, bytes escape, reserved callable names, erased Pure, terminal-if propagation

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/check.zig plainMethodType, checkArgAsAt, binaryType, callType, forItemType, checkBody, boolStatement
- **Problem:** Exposed by the BPOZ-171 run forms at 2c92eebef: native tests that now reach their nested scripts differ from Rust. These are causes 22, 23, 24, 25, 26, 28, 30, 32, 35, 39 as numbered in the body of commit e782212e (campaign/bpoz-171), which gives the test ids, a minimal witness and both outputs for each: (22) An unspaced print call is accepted instead of getting the command-argument rewrite. (23) The list index opcode normalizes all negative values. Rust applies from-end indexing only to negative literals (24) The bytes literal decoder accepts Unicode escapes. (25) Separated pipes miss the disallowed symbolic Boolean operator diagnostic. (26) Clause keywords are accepted as callable declaration names. (28) A doubled item dot takes generic expression recovery instead of requiring a member name. (30) A hyphenated binding name gets as far as the expected equals sign. (32) A malformed assignment to print is accepted as words in a print command. (35) Calling through erased Pure loses the unknown-effect summary across the forwarding call. (39) Terminal if branches treat explicit propagation of Result[Unit, Step] as a value to unify instead of statement The native gate fails on any differing test.
- **Recommendation:** Pair each witness against the Rust binary, match Rust, then rerun the named native tests on a build that has the run forms and fix what the witness hid.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-199 · P2 · Seven parser and checker divergences: proc signature, unterminated regex, callback fix hint, target-typed variants, block-tail grouping, pure propagation

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/check.zig checkBody, ifValueExpected, statementValue, redundantParens, parensRequired
- **Problem:** Exposed by the BPOZ-171 run forms at 2c92eebef: native tests that now reach their nested scripts differ from Rust. These are causes 33, 34, 36, 40, 42, 43, 44 as numbered in the body of commit e782212e (campaign/bpoz-171), which gives the test ids, a minimal witness and both outputs for each: (33) A proc without parentheses misses the required-signature diagnostic. (34) An unterminated regex falls back to a generic parser error. (36) The generic Bool-as-statement fix is offered for a callback argument where the edit cannot apply. (40) A later typed call does not feed its enum family back into an earlier target-typed comparison. (42) A target-typed variant can head a match arm in zxsh even though Rust forbids the syntax. (43) Grouping a bare binding at a block tail selects a value before deferred cleanup. zxsh diagnoses the grouping a (44) An inferred pure callable checks its statement propagation before resolving the Result tail. The native gate fails on any differing test.
- **Recommendation:** Pair each witness against the Rust binary, match Rust, then rerun the named native tests on a build that has the run forms and fix what the witness hid.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-200 · P2 · Control-flow, lowering and inference gaps: all-exit match, unreachable break, callback return, observer verifier, Result lifting, range stage input

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/check.zig checkEffects, callEffectsIn, valuePipelineType, binaryType, exprType, generic specialization
- **Problem:** Exposed by the BPOZ-171 run forms at 2c92eebef: native tests that now reach their nested scripts differ from Rust. These are causes 15, 17, 18, 38, 45, 49 as numbered in the body of commit e782212e (campaign/bpoz-171), which gives the test ids, a minimal witness and both outputs for each: (15) An all-exit scalar match in a plain proc leaves a poison type for lowering. (17) The always-transferring loop with an unreachable expression break is judged able to fall through. (18) A return in an eagerly collected map callback does not establish the enclosing callable return. (38) The observer propagation verifier disallows a proc with implicit Unit return and a declared error effect. (45) A typed Result[Unit, Step] from a terminal conditional is not lifted into the declared Result[Unit]. (49) The range stage does not provide an inferred contract for an empty-list input, preventing the subsequent order The native gate fails on any differing test.
- **Recommendation:** Pair each witness against the Rust binary, match Rust, then rerun the named native tests on a build that has the run forms and fix what the witness hid.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-201 · P2 · Keyword record labels, comparison-chain hint, grouped pipeline iterables and generic target variants differ from Rust

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/eval.zig reportFailure, step .list_index; apps/zxsh/src/lower.zig ifStmt, scalarMatch; apps/zxsh/src/verify.zig observer_propagate
- **Problem:** Exposed by the BPOZ-171 run forms at 2c92eebef: native tests that now reach their nested scripts differ from Rust. These are causes 29, 31, 37, 41 as numbered in the body of commit e782212e (campaign/bpoz-171), which gives the test ids, a minimal witness and both outputs for each: (29) A keyword record label is accepted as a punned name. (31) The comparison-chain hint duplicates a call in the middle operand. Rust directs the reader to bind it once. (37) Grouping around a named pipeline in a for iterable is rejected as redundant. (41) Target-typed variant selection is attempted before generic caller-specific record field types are substituted. The native gate fails on any differing test.
- **Recommendation:** Pair each witness against the Rust binary, match Rust, then rerun the named native tests on a build that has the run forms and fix what the witness hid.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-202 · P2 · Nested xsht check refusals are not recorded, and a bare check operand is not staged

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/main_xsht.zig check; scripts/zxsh-parity.py TargetTree.fixtures
- **Problem:** Exposed by the BPOZ-171 run forms at 2c92eebef: native tests that now reach their nested scripts differ from Rust. These are causes 13, 20, 46 as numbered in the body of commit e782212e (campaign/bpoz-171), which gives the test ids, a minimal witness and both outputs for each: (13) DNS built-in refusal in a nested xsht check is counted as a failure by the outer assertion. The same refusal i (20) The nested check refuses command argv splices. The outer run accept policy treats exit 2 as an ordinary discre (46) The parity runner fails to stage the bare operand of xsht check. When the fixture is present the two tools rep The native gate fails on any differing test.
- **Recommendation:** Pair each witness against the Rust binary, match Rust, then rerun the named native tests on a build that has the run forms and fix what the witness hid.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-203 · P2 · Checksum, cksum and grep applets differ on missing files

- **Area:** XSH campaign Z3
- **Where:** core/tests/test-uu-b2sum.xsh, test-uu-cksum-3.xsh, test-uu-cksum-4.xsh, test-uu-sha1sum.xsh, test-uu-sha224sum.xsh, test-uu-sha256sum.xsh, test-uu-sha384sum.xsh, test-uu-sha512sum.xsh, test-bb-grep.xsh, test-bb-find.xsh
- **Problem:** Exposed at 2c92eebef when process.command_argv plans (BPOZ-173), unix.exec_env (BPOZ-190) and cli GNU mode (BPOZ-189) let these native files run: test_uu_b2sum_b2sum_missing_file, test_uu_cksum_check_failed_to_read, test_uu_cksum_nonexisting_file_out, test_uu_cksum_one_nonexisting_file, test_uu_sha1sum_check_file_not_found_warning, the five sha*_missing_file tests, test_bb_grep_grep_exit_success_7f2ada07, the two bb-grep nofile tests, test_bb_find_find_supports_minus_xdev_7ca1b085. The native gate fails on any differing or rejected test, so these block the next green integration head.
- **Recommendation:** Run each file with --native-only, reduce every failure to a minimal script that differs between the Rust binary and zxsh, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-204 · P2 · expr, cut and dirname applet tests time out or abort in zxsht

- **Area:** XSH campaign Z3
- **Where:** core/tests/test-gnu-expr.xsh and test-uu-expr-2.xsh (each killed at the 120 s file watchdog), test-uu-dirname.xsh (killed by signal 6: a panic), test-bb-expr.xsh, test-gnu-cut.xsh
- **Problem:** Exposed at 2c92eebef when process.command_argv plans (BPOZ-173), unix.exec_env (BPOZ-190) and cli GNU mode (BPOZ-189) let these native files run: test_bb_expr_expr_big_f324ed8b differs; the other files are rejected whole. For the two timeouts find the test that hangs or is slow and why (a superlinear builtin, regex backtracking, big-integer arithmetic, or a wait that never returns); for the abort get the panic message and stack from zxsht run alone. The native gate fails on any differing or rejected test, so these block the next green integration head.
- **Recommendation:** Run each file with --native-only, reduce every failure to a minimal script that differs between the Rust binary and zxsh, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-205 · P2 · basenc, fmt, nproc, uniq, tr and pwd applet tests differ

- **Area:** XSH campaign Z3
- **Where:** core/tests/test-gnu-basenc.xsh, test-gnu-fmt.xsh, test-gnu-nproc.xsh, test-gnu-uniq.xsh, test-uu-tr-2.xsh, test-gnu-pwd.xsh
- **Problem:** Exposed at 2c92eebef when process.command_argv plans (BPOZ-173), unix.exec_env (BPOZ-190) and cli GNU mode (BPOZ-189) let these native files run: test_gnu_basenc_large_input_log, test_gnu_fmt_non_space_log, test_gnu_nproc_nproc_avail_log, test_gnu_nproc_nproc_positive_log, test_gnu_uniq_uniq_collate_log, test_uu_tr_truncate_non_utf8_set differ; test-gnu-pwd.xsh is rejected whole (find why the runner rejects it). The native gate fails on any differing or rejected test, so these block the next green integration head.
- **Recommendation:** Run each file with --native-only, reduce every failure to a minimal script that differs between the Rust binary and zxsh, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-206 · P2 · Language corpus tests differ or are rejected once process plans run

- **Area:** XSH campaign Z3
- **Where:** tests/xsh/expression-route-oracles.xsh, full-inference-procedures.xsh, statement-value-contracts.xsh, stdlib/fs_root_symlink_labels.xsh, display-strings.xsh, stdlib/bytes_views.xsh, dev/tests/test-archive-discovery.xsh
- **Problem:** Exposed at 2c92eebef when process.command_argv plans (BPOZ-173), unix.exec_env (BPOZ-190) and cli GNU mode (BPOZ-189) let these native files run: test_expr_dynamic_call, test_expr_fs_remove, test_expr_target_variant, test_full_inference_generic_proc_builds_a_process_command_from_literals, try_error_only_rejected, test_required_argument_label_diagnostic_offers_a_concrete_edit differ; display-strings.xsh, bytes_views.xsh and test-archive-discovery.xsh are rejected whole (find why the runner rejects each: a zxsht crash, a timeout, or a check failure Rust does not have). The native gate fails on any differing or rejected test, so these block the next green integration head.
- **Recommendation:** Run each file with --native-only, reduce every failure to a minimal script that differs between the Rust binary and zxsh, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-207 · P2 · par-map-result.xsh refuses assignment targets Rust accepts

- **Area:** XSH campaign Z3
- **Where:** tests/xsh/par-map-result.xsh (Z3 closing set)
- **Problem:** Found by the full native run on d4813b70 at 2c92eebef (receipt 20261205T190118Z-native-94958.json): four of its eleven tests fail: zxsh refuses "assignment to this target" and "assignment whose target type could not be checked", and one test fails without a diagnostic. The native gate fails on any differing, spurious or rejected test.
- **Recommendation:** Run each file with --native-only, reduce every failure to a minimal script that differs between the Rust binary and zxsh, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-208 · P2 · Last refusals in test-declarations, operand-order-collections and assertions

- **Area:** XSH campaign Z3
- **Where:** tests/xsh/test-declarations.xsh, tests/xsh/operand-order-collections.xsh, tests/xsh/assertions.xsh (all in the Z3 closing set)
- **Problem:** Found by the full native run on d4813b70 at 2c92eebef (receipt 20261205T190118Z-native-94958.json): test-declarations: one test refused with "propagating this typed error" (the typed-error propagation rule of BPOZ-185: implement what this file needs and pair the rule's other branches); operand-order-collections: one test refused for a `g"` string literal (implement the literal as Rust defines it: find its lexer and semantics in the Rust source); assertions: one test refused for `range`, and tests/xsh/assertions.xsh::test_assertion_aliases_dynamic_boundaries_and_integer_status passes spuriously (zxsh reports check.redundant-parens at 2:1 where Rust reports check.ignored-result at 2:2 for the nested script). The native gate fails on any differing, spurious or rejected test.
- **Recommendation:** Run each file with --native-only, reduce every failure to a minimal script that differs between the Rust binary and zxsh, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-209 · P2 · Tooling check sessions, project module paths and script paths differ from Rust

- **Area:** XSH campaign Z3
- **Where:** tests/xsh/tooling-check-session.xsh, tests/xsh/project-module-path.xsh, tests/xsh/stdlib/process_script_path.xsh
- **Problem:** Found by the full native run on d4813b70 at 2c92eebef (receipt 20261205T190118Z-native-94958.json): tooling-check-session: test_existing_unreadable_candidate_cannot_fall_through_to_a_later_file, test_invalid_utf8_import_keeps_its_source_boundary_code, test_invalid_utf8_stops_parsing_and_import_loading_in_every_tool, test_source_errors_stay_before_checking, test_unreadable_candidate_is_a_load_error_in_every_tool; project-module-path: a_malformed_project_config_stops_the_run, a_script_without_a_project_config_has_no_project_roots, the_starting_directory_is_not_a_module_root; process_script_path: test_module_initializer_sees_the_invoking_script. The native gate fails on any differing, spurious or rejected test.
- **Recommendation:** Run each file with --native-only, reduce every failure to a minimal script that differs between the Rust binary and zxsh, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-210 · P2 · Guarded statements, scope spellings, capability witnesses and boolean guards differ from Rust

- **Area:** XSH campaign Z3
- **Where:** tests/xsh/guarded-statements.xsh, tests/xsh/parser-diagnostics.xsh, tests/xsh/typing-capability-witnesses.xsh, tests/xsh/operand-order-host.xsh, tests/xsh/boolean-guards.xsh
- **Problem:** Found by the full native run on d4813b70 at 2c92eebef (receipt 20261205T190118Z-native-94958.json): guarded-statements: test_a_guarded_statement_with_an_ignored_value_has_no_discard_fix, test_guard_else_fail_without_braces_names_the_braced_form; parser-diagnostics: test_command_scope_spellings_are_rejected_with_the_call_line only (its other differing tests belong to BPOZ-196, in flight); typing-capability-witnesses: test_typing_recursive_parameter_conflicts_in_both_orders; operand-order-host: test_tempdir_scope_captures_output_and_tempdir_cleans_up; boolean-guards.xsh is rejected whole (11 tests: find why the runner rejects the file). The native gate fails on any differing, spurious or rejected test.
- **Recommendation:** Run each file with --native-only, reduce every failure to a minimal script that differs between the Rust binary and zxsh, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-211 · P2 · Showcase and repository-contract tests differ or are rejected

- **Area:** XSH campaign Z3
- **Where:** showcase/tests/test-jq.xsh, showcase/tests/test-release-pack.xsh, showcase/tests/test-wait-for.xsh, dev/tests/test-repository-contracts.xsh
- **Problem:** Found by the full native run on d4813b70 at 2c92eebef (receipt 20261205T190118Z-native-94958.json): test-jq.xsh (15 tests) and test-release-pack.xsh (4 tests) are rejected whole (find why: a zxsht crash, a timeout, or a check failure Rust does not have); test_wait_for_total_timeout_caps_long_poll_interval differs; test-repository-contracts: test_command_inventory_matches_sources_and_pinned_scope, test_core_kernel_state_uses_typed_domain_apis, test_core_options_do_not_gain_discard_buckets, test_native_origin_exclusions_are_exact_and_explained, test_native_origins_cover_the_frozen_behavior. The native gate fails on any differing, spurious or rejected test.
- **Recommendation:** Run each file with --native-only, reduce every failure to a minimal script that differs between the Rust binary and zxsh, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-214 · P2 · errdefer.xsh: six tests differ

- **Area:** XSH campaign Z3
- **Where:** tests/xsh/errdefer.xsh
- **Problem:** Found by the full native run on the merged Z3 head at 2c92eebef (receipt 20261205T205441Z-native-66152.json, rerun on the files with BPOZ-210 merged: 20261205T210423Z-native-85873.json). All six executing tests differ: test_errdefer_does_not_run_for_break_continue_or_a_block_value, test_errdefer_removes_a_partial_file_only_on_failure, test_errdefer_runs_for_every_way_a_failure_leaves, test_errdefer_runs_once_a_later_cleanup_fails, test_errdefer_runs_only_when_the_function_fails, test_errdefer_shares_one_order_with_defer. The native gate fails on any differing, spurious or rejected test.
- **Recommendation:** Run each file with --native-only, reduce every failure to a minimal script that differs between the Rust binary and zxsh, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-215 · P2 · Core applet tests differ: diff, od, seq, tee, tail

- **Area:** XSH campaign Z3
- **Where:** core/tests/test-bb-diff.xsh, core/tests/test-gnu-od.xsh, core/tests/test-gnu-seq.xsh, core/tests/test-tee.xsh, core/tests/test-uu-tail-1-native-only.xsh
- **Problem:** Found by the full native run on the merged Z3 head at 2c92eebef (receipt 20261205T205441Z-native-66152.json, rerun on the files with BPOZ-210 merged: 20261205T210423Z-native-85873.json). One test differs in each: test_bb_diff_diff_of_stdin_twice_3a25d51e, test_gnu_od_od_N_log, test_gnu_seq_seq_precision_log, test_tee_broken_stdout_pipe_modes_keep_file_writes, test_uu_tail_follow_name_shows_headers_on_creation_default_50ms. The native gate fails on any differing, spurious or rejected test.
- **Recommendation:** Run each file with --native-only, reduce every failure to a minimal script that differs between the Rust binary and zxsh, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-216 · P2 · Diagnostic tests differ: cascades, mistakes, block-parameter migration

- **Area:** XSH campaign Z3
- **Where:** tests/xsh/diagnostic-cascades.xsh, tests/xsh/mistakes.xsh, tests/xsh/block-parameters.xsh
- **Problem:** Found by the full native run on the merged Z3 head at 2c92eebef (receipt 20261205T205441Z-native-66152.json, rerun on the files with BPOZ-210 merged: 20261205T210423Z-native-85873.json). diagnostic-cascades: test_generic_body_rejection_does_not_hide_an_independent_declaration and test_generic_body_rejection_reports_one_diagnostic; mistakes: test_shell_habits_name_the_xsh_spelling (assignment without let) and test_xsh_typing_mistakes_name_the_real_cause; block-parameters: test_block_header_migration_preserves_comments_and_converges. The native gate fails on any differing, spurious or rejected test.
- **Recommendation:** Run each file with --native-only, reduce every failure to a minimal script that differs between the Rust binary and zxsh, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-217 · P2 · test-bench, operand-order-control-oracles and path_sinks_argv differ

- **Area:** XSH campaign Z3
- **Where:** dev/tests/test-bench.xsh, tests/xsh/operand-order-control-oracles.xsh, tests/xsh/stdlib/path_sinks_argv.xsh
- **Problem:** Found by the full native run on the merged Z3 head at 2c92eebef (receipt 20261205T205441Z-native-66152.json, rerun on the files with BPOZ-210 merged: 20261205T210423Z-native-85873.json). test-bench: test_bench_ceiling_area_and_exclusions and test_bench_selectors_reject_empty_unknown_and_full; operand-order-control-oracles: test_calls_methods_and_module_operations_preserve_argument_order; path_sinks_argv: test_env_path_takes_a_string_literal_as_a_path. The native gate fails on any differing, spurious or rejected test.
- **Recommendation:** Run each file with --native-only, reduce every failure to a minimal script that differs between the Rust binary and zxsh, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-218 · P2 · system-report.xsh is a rejected file

- **Area:** XSH campaign Z3
- **Where:** tests/xsh/system-report.xsh
- **Problem:** Found by the full native run on the merged Z3 head at 2c92eebef (receipt 20261205T205441Z-native-66152.json, rerun on the files with BPOZ-210 merged: 20261205T210423Z-native-85873.json). The file now gets past the unsupported refusals and is rejected as a whole: 133 tests have no verdict. Find why the runner rejects the file (a preparation diagnostic Rust does not report, a crash, a timeout or a malformed result stream) and fix that cause; then fix what differs among the tests that execute. The native gate fails on any differing, spurious or rejected test.
- **Recommendation:** Run each file with --native-only, reduce every failure to a minimal script that differs between the Rust binary and zxsh, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-219 · P2 · Last two Z3 closing tests: `wait` boundaries and `xsht trace` refusing a script

- **Area:** XSH campaign Z3
- **Where:** tests/xsh/command-operation-boundaries.xsh, tests/xsh/par-map-result.xsh
- **Problem:** Found by the full native run on the merged Z3 head at 2c92eebef (receipt 20261205T205441Z-native-66152.json, rerun on the files with BPOZ-210 merged: 20261205T210423Z-native-85873.json). command-operation-boundaries::test_display_and_wait_reject_invalid_boundaries_before_execution is refused because `wait` is not supported (the test needs the checker rules: `wait 7`, `wait` in a proc with an empty capability list, `wait` in a pure function). par-map-result::test_par_map_tracing_rejects_an_erased_write runs `xsht trace SCRIPT` on a script whose preparation fails with par-map-captured-write; zxsht has no `trace` command. Tracing a script that prepares cleanly is Z5 work; the preparation-failure path of `xsht trace` is needed now. The native gate fails on any differing, spurious or rejected test.
- **Recommendation:** Run each file with --native-only, reduce every failure to a minimal script that differs between the Rust binary and zxsh, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-227 · P2 · Group cancellation kills descendants after the leader has exited, and an unclosed temporary root is deleted by pathname

- **Area:** XSH campaign Z4
- **Where:** libs/process/src/status.zig:133-141 (cancelGroup), apps/zxsh/src/eval.zig:2103-2106 and 3592-3600
- **Problem:** Z3 gate review finding (runtime review of 657625fc..29819665 against Rust XSH 2c92eebef, 2026-12-05). Rust (process.rs:3127-3150) SIGKILLs the process group after the grace period only if the leader is still alive; cancelGroup always does, so a grandchild that ignores TERM survives par-map cancellation and `within` expiry in Rust and is killed by zxsh. A `fs.tempdir()` root that is never closed: Rust (fs.rs:2435-2446) leaves the directory in place if the root was moved or replaced; zxsh deletes whatever now sits at the path, including a new directory holding other files.
- **Recommendation:** Match the leader check in cancelGroup (libs/process contract test and a zxsh paired case); identify the temporary root by its directory identity before removing it.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-231 · P2 · Diagnostic codes, locations and message text differ from Rust in eleven places

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/check.zig, parser.zig, eval.zig diagnostics
- **Problem:** Z3 gate review finding (front-end review of 657625fc..29819665 against Rust XSH 2c92eebef, 2026-12-05). Codes or locations: `proc f() -> Int { print "x" }` (Rust check.type-mismatch at 1:19, src/sema/check/stmt.rs:4912; zxsh check.missing-return at 1:17); `spawn` in `pure` (Rust check.pure-run, src/sema/check/expr.rs:620; zxsh check.pure-command plus check.try-context); `fs.mkdir` (Rust check.removed-fs-function; zxsh check.unknown-module-api); check.match-value-exhaustive placement (Rust src/sema/check/pattern.rs:1272: scalar match at the subject 1:31, zxsh at `match` 1:25; enum match at the whole match 3:9, zxsh at the subject 3:15). Message or span text: the not-found message lacks `: "name"`; the with-resource message; the `as` label; the inferred-variant message; `.Count` instead of `Count`; spawn and wait types printed as `Result[…, Error]` instead of `ProcessError`; the assert span end (13 instead of 12 characters).
- **Recommendation:** Match each against the Rust source with --diagnostics exact paired cases.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-233 · P2 · Verifier gaps for `wait_timeout` and `signal`, and two refusal tests use constructs Rust rejects

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/verify.zig:2000-2001, apps/zxsh/src/tests.zig refusal tests
- **Problem:** Z3 gate review finding (front-end review of 657625fc..29819665 against Rust XSH 2c92eebef, 2026-12-05). `.wait_timeout` does not check that args[0] is a List[ProcessHandle] or the shape of its payload record; `.signal` checks only that the result is a record. Two refusal tests use constructs Rust rejects rather than ones it accepts: `B =>` on a payload variant (Rust: check.pattern-capitalized-binding) and `atomically {}` (Rust: parse.expected-expression).
- **Recommendation:** Add the verifier checks with ill-formed IR tests; replace the two refusal examples with constructs Rust accepts and zxsh still refuses, and pair the two Rust rejections.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-234 · P2 · Core applet tests differ or are rejected: diff, find, grep, tty, fold

- **Area:** XSH campaign Z3
- **Where:** core/tests/test-bb-diff.xsh, test-bb-find.xsh, test-bb-grep.xsh, test-tty.xsh, test-uu-tty.xsh, test-gnu-fold.xsh
- **Problem:** Found by the full native run on f76725ca at 2c92eebef (receipt 20261205T224545Z-native-16576.json), in tests that executed for the first time. Differ: test-bb-diff (test_bb_diff_diff_always_takes_context_from_old_file_93415550, test_bb_diff_diff_of_stdin_twice_3a25d51e), test-bb-find (test_bb_find_find_name_9fe1cb1f), test-bb-grep (test_bb_grep_grep_w_doesn_t_stop_on_1st_mismatch_cae47651, test_bb_grep_grep_w_str_doesn_t_match_str_not_at_the_beginning_28444e7f), test-tty (test_tty_closed_output_obeys_the_inherited_sigpipe_action), test-uu-tty (test_uu_tty_stdout_fail). test-gnu-fold.xsh is rejected as a whole file (9 tests). The native gate fails on any differing, spurious or rejected test.
- **Recommendation:** Run each file with --native-only, reduce every failure to the zxsh builtin, method or process form the applet uses, pair it, and match Rust.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-235 · P2 · Checker and parser differs left open by the Z3 gate-review fixes

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/check.zig, apps/zxsh/src/parser.zig
- **Problem:** The lanes that fixed BPOZ-222 to BPOZ-233 recorded these remaining differences from Rust XSH 2c92eebef, each outside its own ticket. (1) spawn and wait results are typed `Result[..., Error]` where Rust uses `ProcessError`; typing them as ProcessError broke 11 of 116 spawn/wait paired cases, so BPOZ-231 reverted it. (2) A proc with a `fail` branch next to a value branch written with `if` gets a wrong type error (the `match` form is a named refusal). (3) The span of a braceless `fail` arm at top level is one character short. (4) A test body with an env scope and `fail` does not fail the test. (5) Rust accepts a plain `run` under a mismatched `Result[Unit, Str]` annotation; zxsh refuses it. (6) A repeated run option is refused as unsupported where Rust reports `parse.run-option`. (7) Several diagnostics for one program print in source order where Rust prints its hash order. (8) zxsh stops at the first parse error where Rust reports follow-on `parse.expected-token` and `parse.expected-terminator` errors, e.g. `if true { atomically }`. (9) `check.unreachable-match-arm` is never emitted. (10) The command form `fs.mkdir x` is refused where Rust reports `check.removed-fs-function`.
- **Recommendation:** Take each item as one paired case with `--diagnostics exact` proven against Rust first. Do (1) as its own slice: read how Rust types spawn and wait results and move every dependent case together.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-236 · P2 · Runtime differs left open by the Z3 gate-review fixes

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/eval.zig, apps/zxsh/src/main_xsht.zig, scripts/zxsh-parity.py
- **Problem:** Recorded by the BPOZ-224, 227 and 232 lanes as outside their tickets. (1) The line Rust reports when a signal cancels a child during a proc differs from zxsh. (2) A failing top-level `defer` is reported differently. (3) The xsht test-deadline paths follow the leader-aware kill rule from BPOZ-227 but have no paired case. (4) A refusal in a zxsh grandchild is not passed up to the native runner, so the test scores differ where it should score unsupported; a self-test control pins the current behaviour.
- **Recommendation:** Pair (1) and (2) against Rust with ready files and fix them; add a paired case for (3); for (4) propagate the grandchild refusal through the nested run observation and flip the control.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-238 · P2 · The paired runner cannot select native witness IDs

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/main_xsht.zig, scripts/zxsh-parity.py, pinned XSH xsht test --exact-id
- **Problem:** The native runner prepares whole files. tests/xsh/stdlib/sqlite.xsh and tests/xsh/stdlib/net.xsh mix Z4 witnesses with raw xsht traces. Their frontier stops at `within` and other earlier forms. Whole-file preparation can reject an unrelated body before a selected witness executes.
- **Recommendation:** Add opt-in exact-ID pairing for unchanged SQLite, DNS, net and SSH files. Select the Zig test before checking unselected bodies. Compare both reports by pinned ID and require the requested fixture to execute. Keep the default whole-file preparation and closing-set gate.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-239 · P2 · zxsh lacks root-bundle validation

- **Area:** XSH campaign Z4
- **Where:** libs/trust/src/bundle.zig, libs/trust/README.md, apps/zxsh/src trust binding
- **Problem:** tests/xsh/stdlib/net_trust.xsh exposes `net.validate_root_bundle` and this match subject. The adapter must return the typed trust error for malformed material.
- **Recommendation:** Bind strict bundle validation and map acceptance and typed failures to XSH. Run both unchanged net_trust.xsh IDs, including the valid-plus-invalid PEM case.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-240 · P2 · zxsh lacks the DNS adapter

- **Area:** XSH campaign Z4
- **Where:** libs/net/src/dns.zig, libs/net/README.md, apps/zxsh/src DNS binding
- **Problem:** tests/xsh/stdlib/dns.xsh exposes `dns.lookup`, `dns.resolve_host`, `dns.reverse` and `dns.nameservers`. core/tests/test-host.xsh and core/tests/test-wget.xsh launch consumers. libs/net has explicit UDP and one-address resolution. The pinned contract also needs the full distinct host list, reverse lookup and resolver configuration.
- **Recommendation:** Add the missing host mechanisms to libs/net and bind all four XSH calls, results and errors. Run both test-host.xsh IDs plus the unchanged DNS argument, localhost and explicit-server cases with an owned fixture.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-241 · P2 · zxsh lacks the compression transform adapter

- **Area:** XSH campaign Z4
- **Where:** libs/compress, apps/zxsh/src compression module
- **Problem:** tests/xsh/stdlib/compression.xsh exposes `compression.transform` and `compression.transform` with named arguments. core/tests/test-curl.xsh launches core/curl.xsh, which uses the transform for gzip responses.
- **Recommendation:** Bind path and stdin/stdout forms, codec chains, auto-detection, pass-through and typed option failures. Run all five unchanged compression IDs and the gzip response case in test-curl.xsh. Check gzip_name with unchanged IDs in core/tests/test-compress.xsh.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-242 · P2 · zxsh lacks archive file compression

- **Area:** XSH campaign Z4
- **Where:** libs/compress, libs/rootfs, apps/zxsh/src archive codec adapter
- **Problem:** core/tests/test-tar.xsh launches core/tar.xsh, which calls archive.compress and archive.decompress_bytes. tests/xsh/stdlib/archive.xsh calls those and archive.decompress. The frontier exposes `run` forms for the applet and `cd`, `match` and `run` in the module file.
- **Recommendation:** Adapt file and byte decoding, format inference, level validation, bounds and destination collision to the codecs. Run the 10 tar IDs and unchanged archive compression and limit cases.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-243 · P2 · zxsh lacks archive creation

- **Area:** XSH campaign Z4
- **Where:** libs/archive TAR writer, libs/cpio, libs/compress, libs/rootfs, apps/zxsh/src archive writer
- **Problem:** tests/xsh/stdlib/archive.xsh and showcase/tests/test-archive-unpack.xsh call archive.create. The frontier reports `cd`, `match`, `run` and interpolation width specs before it reaches the missing archive binding.
- **Recommendation:** Bind TAR and CPIO creation with named operand order, source paths, metadata and output publication. Run the unchanged operand-order ID and the creation cases in archive.xsh. Count the shared archive IDs at BPOZ-105.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-244 · P2 · zxsh lacks archive listing

- **Area:** XSH campaign Z4
- **Where:** libs/archive TAR and ZIP readers, libs/cpio, libs/compress, apps/zxsh/src archive reader
- **Problem:** tests/xsh/stdlib/archive.xsh lists paths, bytes and process streams. `cd`, `match` and `run` appear on the frontier before archive.list. The adapter needs lazy entries, budgets, typed read errors and seekability checks.
- **Recommendation:** Adapt streaming TAR and CPIO and seekable ZIP. Run the unchanged PAX global-header listing ID first, then the stream, budget and trailer cases in archive.xsh. Count the shared archive IDs at BPOZ-105.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-245 · P2 · zxsh lacks SSH session admission and ownership

- **Area:** XSH campaign Z4
- **Where:** libs/ssh transport, xsh_trust and userauth, apps/zxsh/src SSH connection adapter
- **Problem:** tests/xsh/ssh-connect.xsh and tests/xsh/ssh-session.xsh require opaque SshSession, typed certainty and strict host and identity admission. The visible frontier labels are `match` and this `is` pattern.
- **Recommendation:** Bind ssh.connect, connect_all, info, close and certainty to the library and scope cleanup. Use the unchanged options, opacity, pin, known_hosts and admission witnesses. Enable the owned peer cases that need a session.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-246 · P2 · zxsh lacks HTTP and HTTPS transfers

- **Area:** XSH campaign Z4
- **Where:** libs/http, libs/tls, libs/trust, libs/net, libs/rootfs, apps/zxsh/src
- **Problem:** tests/xsh/stdlib/net_redirects.xsh, tests/xsh/duration-arithmetic.xsh, core/tests/test-curl.xsh, core/tests/test-wget.xsh and showcase/tests/test-wait-for.xsh need net.request and net.download. The frontier exposes `net.request`. Process forms and nested script refusals obscure the other calls.
- **Recommendation:** Map XSH requests, durations and NetError to the pooled client. Bind request, download, upload and named pool lifecycle where tests/xsh/stdlib/net.xsh exercises them. Apply redirect replay and credential rules, wire explicit and platform trust, and stage downloads. Run the five closing files (78 IDs) and the unchanged HTTP and HTTPS transport witnesses.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-247 · P2 · zxsh cannot mock native adapter calls in tests

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src test evaluator and DNS and HTTP dispatch
- **Problem:** tests/xsh/lexical-effect-bounds.xsh and tests/xsh/runtime-type-contracts.xsh need test-scoped replies and call records. The first file exposes `test.mock` and `test.calls`. The second checks preservation of a typed error returned by a DNS mock.
- **Recommendation:** Implement evaluator-owned argument matching, usage counts and call recording for the Z4 adapters. Use the 13 closing IDs and the unchanged mock cases in tests/xsh/stdlib/dns.xsh and tests/xsh/stdlib/net.xsh. Keep live transport out of mock handling.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-248 · P2 · zxsh lacks network job ownership

- **Area:** XSH campaign Z4
- **Where:** libs/net Runtime, libs/http h2.client.tls_mux, apps/zxsh/src
- **Problem:** tests/xsh/resource-ownership.xsh and tests/xsh/stdlib/net.xsh exercise net.start and NetJob wait, cancel and scope release. The frontier stops at spawn, wait, within and defer before the network job calls.
- **Recommendation:** Wrap one runtime handle per owned job. Preserve alias identity, single consumption and retirement on abandonment, cancellation and scope exit. Run the 29 closing IDs and the unchanged NetJob ownership and H2 sibling-cancellation witnesses with their fixtures.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-249 · P2 · zxsh lacks bounded network batches

- **Area:** XSH campaign Z4
- **Where:** libs/net Runtime, libs/http origin pool, apps/zxsh/src batch adapter
- **Problem:** tests/xsh/stdlib/net.xsh exercises net.request_many and net.download_many. The frontier first reports within and redirections and pipelines. The XSH adapter must preserve ordered per-item results and bound concurrent and queued work.
- **Recommendation:** Run batches over the shared transfer adapter and one absolute deadline per admitted request. Run the unchanged batch, error and HTTPS H2 cases with their fixtures.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-250 · P2 · zxsh lacks SSH command execution

- **Area:** XSH campaign Z4
- **Where:** libs/ssh exec, apps/zxsh/src SSH command driver
- **Problem:** tests/xsh/ssh-argv.xsh and tests/xsh/ssh-exec.xsh exercise ssh.exec. The frontier stops at `match`, `spawn`, `wait` and this `is` pattern. libs/ssh supplies the command state machine, and the caller owns transport I/O, deadlines and file streams.
- **Recommendation:** Drive the command over an owned session. Preserve capture and file-stream semantics, cancellation, submission certainty and the no-replay rule. Run unchanged argv, status, capture, timeout and transport-loss IDs against the owned peer.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-251 · P2 · `try` forms and `is` patterns block four Z4 closing files

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/parser.zig, check.zig, lower.zig, eval.zig
- **Problem:** On b5a77b70 the frontier records `try` as the only refusal for core/tests/test-curl.xsh, core/tests/test-wget.xsh and tests/xsh/stdlib/net_redirects.xsh, and `try` plus "this `is` pattern" for tests/xsh/runtime-type-contracts.xsh; tests/xsh/stdlib/archive.xsh also stops at "this `is` pattern". The refusals sit in the test files and in the applets they launch (core/curl.xsh stops at line 855 with parse.expected-pattern on `Ok(true)`), ahead of the net, archive and mock calls their own tickets add.
- **Recommendation:** List every refused `try` and `is` form in those five files and the applets and libraries they import, read the Rust rule for each, pair each form against Rust, and implement them. Adapter calls behind the refusals (net.*, test.mock, archive.*) stay with BPOZ-246, BPOZ-247 and BPOZ-105; record what each file refuses next.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-252 · P2 · Constructs in the tar applet and the archive tests block three Z4 closing files

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/parser.zig, check.zig, lower.zig, eval.zig
- **Problem:** On b5a77b70 core/tests/test-tar.xsh fails every test because zxsh refuses core/tar.xsh at check (18 field assignments and one typed-error `if let`, per the BPOZ-242 lane). tests/xsh/stdlib/archive.xsh is refused as a whole for `match`, `run` forms and splices, and showcase/tests/test-archive-unpack.xsh reports ERR check.inferred-variant, a checker error Rust does not report, before `archive.create`.
- **Recommendation:** Take the refusals file by file, each form paired against Rust first: field assignment on the record shapes tar.xsh uses, the typed-error `if let`, the `match`, `run` and splice forms of archive.xsh, and the inferred-variant error in archive-unpack. `is` patterns belong to the sibling ticket. Record what each file refuses next and its owner.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-253 · P2 · Constructs that block resource-ownership, duration-arithmetic, wait-for and lexical-effect-bounds

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/check.zig, lower.zig, eval.zig
- **Problem:** On b5a77b70 the frontier records for tests/xsh/resource-ownership.xsh: "`?` after a command", "assignment whose target type could not be checked" and "this `if let` pattern"; for tests/xsh/duration-arithmetic.xsh: `time.measure` and `time.seconds` beside `net.request`; for tests/xsh/lexical-effect-bounds.xsh: ERR check.local-inference, "a var store involving an inferred type", "calling a stream before stream execution is supported" and "this type" beside the net and mock calls; showcase/tests/test-wait-for.xsh checks clean and fails a test without a diagnostic.
- **Recommendation:** Pair each form against Rust and implement it; find why the wait-for test fails (the applet it launches) and fix or assign it. net.request, net.start, test.mock and test.calls stay with BPOZ-246, BPOZ-247 and BPOZ-248; record what each file refuses next.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-254 · P2 · Constructs the second Z4 wave found unowned in the closing and witness files

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src/parser.zig, check.zig, lower.zig, eval.zig
- **Problem:** After BPOZ-251 and BPOZ-253 the Z4 files still stop at constructs no ticket owns. core/lib/monotonic.xsh uses `export nominal`, which alone keeps zxsh from checking core/curl.xsh and core/wget.xsh (test-curl.xsh and test-wget.xsh, 60+ IDs). tests/xsh/runtime-type-contracts.xsh: `is` tests against module-contract types (lines 123-126) and `EnvPathList` (133), a `List[UInt?]` literal type mismatch (32), `|>` (68), `process_error.require(Str)` (102), a `module.load` type mismatch (121). tests/xsh/resource-ownership.xsh: non-scalar stream items, `|>`, Result propagation from a worker, calls through a type alias. SSH witnesses: `match` with `as`, a `??` handler block on an SSH error, `ssh.Certainty.X` as a plain value, `connect_all` given records of different shapes. `Err(.Variant {field})` with a binding in an `is` test is refused where Rust reports check.pattern-test-binding.
- **Recommendation:** Take `export nominal` first: it unblocks two applets. Then the forms file by file, each paired against Rust before it is implemented; record what each file refuses next and its owner.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-256 · P2 · curl and wget applets use constructs zxsh refuses

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src checker, lowering and host tables; core/curl.xsh, core/wget.xsh, core/lib/monotonic.xsh, core/lib/http_transfer.xsh
- **Problem:** core/tests/test-curl.xsh (39 IDs) and core/tests/test-wget.xsh (21 IDs) are in the Z4 closing set. With net.* bound (BPOZ-246) they match 6 of 60. After `export nominal` (BPOZ-254), core/curl.xsh and core/wget.xsh still refuse: time.monotonic, Float.round, Float.format, Str.words, time.from_calendar, io.stdin_line, io.stdin_text, `if let Err(_) = path.mkdir()` and `path.write()` subjects, and a constructor match on an fs write result ("constructor patterns require a Result value").
- **Recommendation:** Implement each rule from the Rust source with paired cases, then drive both test files to 60 of 60 with the TLS fixture tools the runner now names. Record TLS 1.2, h2 or trust-policy needs only if a test measures them.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-257 · P2 · Type-alias calls, module-contract is tests and optional scalar annotations are refused

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src checker and lowering; tests/xsh/runtime-type-contracts.xsh, core/curl.xsh
- **Problem:** tests/xsh/runtime-type-contracts.xsh (Z4 closing set) still refuses `loaded is <module contract type>` (lines 123-126, "a module type in this position") and test.mock with a typed failure (line 94, "erasing a typed error or Result"). Calling a type alias as a constructor (curl.xsh:895 `Request(...)`, resource-ownership `ResourceJobHolder(null)`) and `let b: UInt? = 2` are refused too. In Rust test mode `stats is Record` is false where zxsh says true.
- **Recommendation:** Implement each rule from the Rust source with paired cases and drive runtime-type-contracts.xsh to all IDs matching. Decide the `is Record` case from the Rust source: match what Rust does, and write the reproduction down if it is a Rust defect.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-258 · P2 · resource-ownership.xsh is refused by stream, schema and handle forms

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src checker, lowering, evaluator; tests/xsh/resource-ownership.xsh and fixtures/runtime/resource_producers.xsh
- **Problem:** tests/xsh/resource-ownership.xsh (29 Z4 closing IDs) matches 0 of 29 after net jobs (BPOZ-248) and the BPOZ-254 forms. The file and its fixture still refuse: non-scalar stream items and stream yields of resources (yield @children(), @roots(), fs.lock, net.start), a non-scalar error field (FsRoot), .require() with a handle type schema (ProcessHandle, NetJob), handle.cancel, a command in a defer block, calling a stream before stream execution, a proc call in a try block, a match subject at line 388, process.wait_any and process.wait_ready, and == on an inferred type.
- **Recommendation:** Take the refusals in file order. For each, implement the Rust rule with paired cases; a form Z5 owns is recorded with its owner only if no resource-ownership ID needs it. End with 29 of 29.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-259 · P2 · zxsh net transfers do not offer HTTP/2

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src host_http.zig, net_transport.zig; libs/http h2 client; scripts fixtures; apps/zxsh/compat/progress/Z4.witnesses.txt
- **Problem:** The Z4 gate uses the unchanged H2 sibling-cancellation ID in tests/xsh/stdlib/net.xsh with its fixture. The adapter offers only http/1.1 over ALPN, so request_many_https_h2, download_many_https_h2 and job_cancel_keeps_h2_siblings cannot run. They read XSH_NET_TEST_H2_URL, XSH_NET_TEST_H2_CANCEL_URL and XSH_NET_TEST_CA, which the runner does not supply.
- **Recommendation:** Offer h2 through ALPN as Rust XSH auto mode does and multiplex batch and job transfers on one connection per origin with per-stream cancellation. Add an owned fixture script in the style of scripts/zxsh-ssh-fixture.sh, record the three IDs as fixture witnesses and prove each executes in the reference before counting it.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-260 · P2 · Z4 witnesses: three DNS ids score extra and one net mock id is spurious

- **Area:** XSH campaign Z4
- **Where:** scripts/zxsh-parity.py witness mode, apps/zxsh/src check.zig, test_mock.zig
- **Problem:** On main 243a8339 `--witnesses Z4` matches 35 of 49. tests/xsh/stdlib/dns.xsh::test_dns_explicit_server_transport, test_dns_module_rejects_invalid_arguments and test_dns_module_with_mocks score extra. tests/xsh/stdlib/net.xsh::test_net_mock_empty_headers_require_a_material_response_schema is spurious: zxsh reports check.local-inference at 6:14 and check.type-mismatch at 12:63 where Rust reports check.local-inference at 2:18. The other eleven are SQLite ids (BPOZ-104).
- **Recommendation:** Find why the DNS ids are extra (exact-id selection or the recorded inventory) and fix the cause. Match the Rust diagnostic for the mock schema case with a paired case under --diagnostics exact.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-261 · P2 · Typed environment reads, functions as Proc values and Stream type tests are refused

- **Area:** XSH campaign Z4
- **Where:** apps/zxsh/src checker, lowering, evaluator; tests/xsh/runtime-type-contracts.xsh
- **Problem:** tests/xsh/runtime-type-contracts.xsh::test_runtime_stream_type_tests_and_dynamic_arguments_do_not_pull is the last of the file's 8 Z4 closing IDs. Its nested script is refused for `held is Stream[Int]` ("this type"), a function used as a value (`let callable: Proc = hold`, then `callable.call(held)?`), a stream called before stream execution, and `env.Path.NAME?`, where zxsh reports check.unresolved-name `env` and Rust accepts. tests/xsh/stdlib/env.xsh and core/ls.xsh also use typed environment reads.
- **Recommendation:** Implement each rule from the Rust source with paired cases; end with the file at 8 of 8. The stream call before execution is shared with BPOZ-258.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-264 · P2 · A stream read failure inside try ends zxsh where Rust returns an Err

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src eval.zig, lower.zig
- **Problem:** Found by BPOZ-105. Inside a `try` block a failure while reading a stream stops zxsh; Rust returns an Err to the block. Collecting a stored stream inside `try` is refused for that reason, but a `for` loop over a failing stream inside `try` runs and differs.
- **Recommendation:** Route stream read failures through the try recovery frame; paired cases for collect, for and take inside try. Until then the for form must be refused rather than differ.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-267 · P2 · Rust XSH defects found during Z4 are not filed upstream

- **Area:** XSH campaign Z4
- **Where:** laputa-systems/xsh issues; docs/roadmap.md
- **Problem:** The roadmap requires every Rust XSH defect to be filed in laputa-systems/xsh. Found and matched by zxsh, not filed: a record literal with exactly the fields blanks, blobs, code, comments built in a function body becomes LoweredValue::Stats and fails `is Record` and Map tests (src/runtime/eval.rs:2622-2660, src/runtime/eval/type_view.rs:298-304; reproduction in the BPOZ-257 lane report); par-map failure arbitration between two failing items is racy (BPOZ-254 lane report); ssh-exec lost_connection fails in Rust on this host (BPOZ-250 lane report).
- **Recommendation:** One bug-report pass: confirm each at the tip of the default branch, file it, and record the issue numbers in the roadmap.
- **Fix with:** bug-report
- **Effort:** S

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

- **Area:** XSH campaign Z4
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

### BPOZ-265 · P3 · Parity runner leaves unreadable directories in its run roots

- **Area:** Campaign tooling
- **Where:** scripts/zxsh-parity.py
- **Problem:** Paired cases that create mode-000 directories (bpoz227 temproot-close and temproot-sealed) leave them under .work/tmp/zxsh-parity/run.*. `git worktree remove` then fails halfway through a lane checkout with "Permission denied", which happened to the bpoz-227 and bpoz-105 worktrees.
- **Recommendation:** Restore owner permissions on a run directory before removing it, and remove run directories when a case ends.
- **Fix with:** root-cause
- **Effort:** S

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

