Prefix: BPOZ
Next: 343

`baskingspot/bs` stays out of scope.

### BPOZ-287 · P1 · zxsh reports check and parse errors on corpus files that Rust accepts

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, parser.zig, infer.zig
- **Problem:** In the Linux frontier at f08f543d, 27 files still carry an `ERR` label: a program Rust prepares cleanly and zxsh rejects, or an error that follows a refusal in the same file. `ERR parse.module-load` (7 files: the lscpu, lspci, lsusb, rfkill, sensors, copied-product-smoke and public-result-errors tests) follows a refusal in a loaded module. The others include `check.type-mismatch` (5), `check.unresolved-name` and `check.local-inference` (4 each), `check.arity` (3) and `parse.expected-token` (2). `tests/xsh/stdlib/net_sockets.xsh` (31 tests) and `tests/xsh/verifier-corpus-witnesses.xsh` (26 tests) are the largest files refused as a whole. In the other direction, zxsht at a181c6c5 accepts a `loop` without `break` that Rust rejects with `check.loop-no-break`.
- **Recommendation:** For each file run `zxsht check` and reduce the first error that is not a consequence of a refusal to a minimal script; fix the rule against Rust's checker. Report errors that only follow a refusal with the label that causes them. Prove paired cases against Rust first. Close when no file in `apps/zxsh/compat/progress/linux-x86-64-musl/6aa5a740…/frontier.tsv` carries these labels and the tests they hid match Rust or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-339 · P1 · Implement zxsht module-graph for Buildlib's nested package trial

- **Area:** ZXSH experimental Buildlib trial · post-b293 consumer contract
- **Where:** apps/zxsh/src/main_xsht.zig, apps/zxsh/src/loader.zig, docs/buildlib-current-f95-trial.md, Buildlib docs/module-graph.md, scripts/package_xsh.xsh
- **Problem:** Exact current Buildlib 03db65ff against its pinned Rust XSH 1e120b4f and the f95 experimental package matched 577/588 native cases and 10/10 commands: 16 old difference IDs GONE but 11 NEW (seven nested package and four nested consumer bootstrap cases). Artifact 18151398676 in run 52539828907 proves direct Rust module-graph returns schema 1 and a seven-module tool_install.xsh closure, while zxsht exits 2 with unknown command. All seven direct failing package tests report that missing command; the four failed bootstrap cases share the nested packaging prerequisite. This blocks the current experimental trial, not the canonical b293 ratchet.
- **Recommendation:** Implement the native zxsht module-graph command through the existing loader with an explicit hermetic root (no ambient module path or project config), importer-near and root lookup, self-shadow exception, standard and embedded imports, deterministic sorted closure and edges, actual running runtime_revision, and accurate exit-2 diagnostics for invalid arguments, missing and unreadable imports, cycles, shadowed libraries, entry conflicts and outside-root paths. Preserve existing loader defaults; do not add a second resolver to Buildlib or waive consumer assertions.
- **Acceptance:** Use the separate post-pin oracle 1e120b4f tests/xsh/module-graph.xsh (9 cases, blob 5f5d45c39507ed0e223c0321f1ef7fd92d6f378e); prove the current actual tool_install.xsh graph including seven modules, matching schema and candidate revision identity, all 11 NEW nested package/bootstrap tests, and the unchanged Buildlib comparison at 588/588 native cases and 10/10 commands with no NEW, reconciling the observed GONE list only from actual results. Recheck and bind any newer consumer source; retain b293 canonical protection and production Rust. Experimental trial lock moves only after exact artifact publication and current consumer qualification.
- **Fix with:** reference-parity
- **Effort:** L
- **Blocked by:** BPOZ-342

### BPOZ-342 · P1 · Qualify ZXSH signal/deadline ending on a quiet native host

- **Area:** ZXSH experimental artifact release · BPOZ-339 hold
- **Where:** apps/zxsh/src/eval.zig and process/signal routes; exact ending fixture SHA-256 ac0e8f4b009e1cbab8c1738479cace69a7ba1b924bb59ecbb8ffefc398f35b37; authenticated causal handoff 075cb5e73a8fcba402fc7f45c64d085b3272fe6e, docs/evidence/bpoz-339-acf28782-{release-hold,ending-timing,causal-recorder-hold}.json
- **Problem:** The acf287828320630b8c121a94069d80538362580b experimental archive remains release-held: endings gate returned 1 (7177 scripts, one transient wrong success, correct later run does not clear it). Fixed 24-sample original cohorts reproduced status 0 with stdout s2/ge/g instead of model status 3: two acf wrong rows at 357.337/360.946 ms, then one at 357.761 ms; independent unarmed diagnostic also wrong at 360.952 ms. f95 and b293 Rust had no wrong row in those cohorts; armed diagnostic 24/24 correct, no causal trace of a failing row. This is observed product failure, not a proven new source regression, instrumentation masking effect, or lost-signal cause.
- **Recommendation:** On a quiet dedicated native x86-64 Linux host (Threadripper if available), bind actual pinned fixture OCI oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f and exact source/product identities: acf287828320630b8c121a94069d80538362580b zxsh SHA f662318fd9ccbe0779e8d2dff03606a534aa34acbd678d94d6bbb1edb158f442, f95f0d4047e7d72aabe1813d836346b7701e498c zxsh SHA ce326ec9f4feeb1425f9f288e8f6fb1a49a547516cb103e7026897e0ded7652b, b29303014216eda9e3ec3625f37d1b89d9003c34 Rust XSH SHA f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc. Predeclare one bounded interleaved original acf/f95/b293/armed/unarmed cohort using the authenticated handoff trace with CLOEXEC, seal/overflow and clock-domain checks; record topology/affinity, scheduler/load, kernel and nonroot conditions. Retain late/at-deadline handler as conditional timeout-first oracle case requiring actual b293 matched ordering; if handler and observed relay/checkpoint both predeadline yet wait/timeout gives false success, localize precise lost cancellation before changing precedence. Early kernel acceptance alone is not causal evidence.
- **Acceptance:** Retain every raw status/stdout/stderr, timestamp and product/source/fixture identity plus authenticated handler/deadline/checkpoint/relay/wait/timeout/cleanup and terminal disposition from a quiet native host. Establish actual matched-b293 ordering and correction or independently evidenced oracle disposition; if no wrong armed reproduction, missing trace or ambiguous ordering, remain HOLD. Require the unchanged release acceptance gate to actually pass with terminal raw evidence before publishing or moving trial pins. No blind full-suite reruns, deadline widening, synthetic contention, changed fixture, weakened gate, or source-only waiver.
- **Fix with:** root-cause
- **Effort:** L

### BPOZ-11 · P2 · Native crypto technical qualification complete; owner production sign-off pending

- **Area:** XSH campaign M3
- **Where:** build.zig:5,18; libs/tls/build.zig:48-54,85-121; libs/tls/PRODUCTION_READINESS.md; libs/tls/src/crypto; docs/architecture.md; laputa-systems/graviola@6c51949
- **Problem:** The technical evidence for BPOZ-11 is now recorded on main: 4742 Wycheproof pass / 0 fail / 294 skip, 3611 graviola differential agreements, a Welch timing screen with 0 leaks, Ed25519 CertificateVerify, ReleaseFast benchmarks, and a native-root default that refuses libcrypto in release profiles. The roadmap decision requires the pure-Zig native backend for production, but the owner has not granted production approval. Formal dudect is unavailable on this host; no third-party audit or Linux native host run was performed.
- **Recommendation:** Owner reviews libs/tls/QUALIFICATION_EVIDENCE.md and the merged qualification lanes for `decision:BPOZ-11/production`. This ticket stays open until that decision; do not close on implementation presence or recorded counts alone.
- **Blocked by:** owner: decision:BPOZ-11/production
- **Fix with:** architect
- **Effort:** L

### BPOZ-288 · P2 · Types, methods and match forms the corpus uses are refused

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, lower.zig, eval.zig, host.zig
- **Problem:** In the Linux frontier at f08f543d, about 42 files carry these labels: this match subject (13 files), this type (8), `match` (7), this method (6), this FsRoot method (4), this match pattern (3), `Err` with or without a payload (5), list pattern elements and bindings (2), and one or two files each for `is`, `if let`, text, type and structural-alternation patterns, an operator on a typed error, a record field of this type, the error constructor and `range`. The five `match` refusals in lscpu, lspci, lsusb, rfkill and sensors come with a failed module load.
- **Recommendation:** Break "this match subject", "this type" and "this method" down by receiver and type with `zxsht check` over the files, and take them in order of tests unblocked, one commit per slice. Prove paired cases against Rust first. Close when no file in `apps/zxsh/compat/progress/linux-x86-64-musl/6aa5a740…/frontier.tsv` carries these labels and the tests they hid match Rust or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-289 · P2 · Inferred-type forms the corpus uses are refused

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, infer.zig, lower.zig
- **Problem:** In the Linux frontier at f08f543d, 38 files carry these labels. The largest groups are an assignment whose target type could not be checked (11 files), dynamic module signatures (10) and value types (8), a var store involving an inferred type (3), an inferred return type (3), named argument spreads (3), an inferred value in nullable storage (2) and a value conditional with no completing branch (2). `tests/xsh/full-inference-bodies.xsh` alone carries about 20 rarer inference labels. `tests/xsh/typed-callable-verifier.xsh` is still refused as a whole. Also open, from `tests/xsh/verifier-corpus-witnesses.xsh`: `if let _ = path` does not narrow the tested path, two untyped empty lists do not compare equal, and `Err(...) ?? { |failure| ... }` does not take its type from the fallback. Diagnostics name an error variant type `E` where Rust writes `E.Failed`. From the lint tests: `export let public_api = helper`, where `helper` names a function, is refused and also gives false `check.unresolved-name` errors (one test of `tests/xsh/lint-dead-code.xsh`), and one test of `tests/xsh/lint-callables.xsh` fails on a nested refusal that has not been identified.
- **Recommendation:** Group the labels by the inference rule behind them (bounded checking problem, nullable storage, module signatures), read Rust's src/sema/constraints.rs for each, and implement them in order of tests unblocked. Prove paired cases against Rust first. Close when no file in `apps/zxsh/compat/progress/linux-x86-64-musl/6aa5a740…/frontier.tsv` carries these labels and the tests they hid match Rust or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-291 · P2 · zxsht lacks profile, runtime-stats, frontend-stats and ir-tags, and parts of grep and nested runs

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/main_xsht.zig, apps/zxsh/src/
- **Problem:** trace, fmt, grammar, highlight, ast, grep, api, desugar and help now run. In the Linux frontier at f08f543d, 13 files still name an xsht gap: `xsht profile` (also needed by the profile-* tests), `xsht runtime-stats`, `xsht frontend-stats`, `xsht ir-tags`, `xsht trace --syscalls`, prepared image caching in a nested run (2 files), child xsht preparation (4) and one syntax the formatter refuses. 17 tests of `tests/xsh/grep-tool.xsh` and several of the formatter and coverage tests are unsupported as well.
- **Recommendation:** Take each command with paired cases in the runner's xsht modes; add a mode where the runner has none. Start with grep and profile, which hold the most tests. Prove paired cases against Rust first. Close when no file in `apps/zxsh/compat/progress/linux-x86-64-musl/6aa5a740…/frontier.tsv` carries these labels and the tests they hid match Rust or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-301 · P2 · Close 160 unsupported Linux sweep files and the frontier labels no ticket owns

- **Area:** XSH campaign Z5
- **Where:** scripts/zxsh-parity.py --sweep, apps/zxsh/src
- **Problem:** The sweep at a181c6c5 found zero differences or invalid outcomes across 2,105 files. It refused 160 files: bench/codemode (75), core commands, libraries and tests (29), tests/xsh (31), docs/snippets (14) and tests/fixtures (11). Seven unmeasured inputs need a shared process snapshot or module fixtures supplied by Rust tests. A matching native file run as a script does not execute its test bodies. In the frontier at f08f543d, 137 files (429 failed tests) carry only `test: FAIL without a diagnostic`; 307 of those tests hit a refusal inside a nested zxsh or xsht run, so the frontier does not name the construct. These labels also have no ticket of their own: stream and pipeline forms (about 20 files), module and function values such as "a module type in this position", "a function used as a value" and "calling a local value" (16 files), single files such as `tests/xsh/run-accept-stream-capture.xsh` (20 tests) and `tests/xsh/spec/result_control.xsh` (15), and host calls such as `linux.mount`, `linux.blockdev_info`, `linux.netlink_open`, `net.connect`, `fs.watch`, `fs.scan` with named arguments and `hash.digest_stream` (13 files). Effects or nested workers in a multi-worker `par-map` callback are refused in six files; `core/tests/test-diff.xsh` holds 38 of those tests.
- **Recommendation:** Record the label of a nested refusal in the frontier first. Then rank the refusals by label, and file the labels no other ticket owns. Close when the sweep reports no unsupported file outside the committed unmeasured list and every frontier label has a ticket.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-302 · P2 · zxsht check, lint and test still differ from Rust in a few tooling cases

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/main_xsht.zig, apps/zxsh/src/
- **Problem:** `--annotate`, directory arguments, project discovery, lint rules and `lint --fix` now work, and all of tooling-lint.xsh and tooling-config.xsh matches. Compared by hand at a181c6c5 against the pinned Rust xsht, these remain. `check --compare-with` refuses two tests of `tests/xsh/tooling-check.xsh` and most of `tests/xsh/check-compare.xsh`. A test or a function that shares its name with an error type, and a function that shares its name with a type alias (`type foo = Str`), are accepted where Rust reports `check.duplicate-name`. A record type that shares its name with an error type is reported with another message and span. Statement `f.a.b (1)` is a parse error where Rust treats it as a command. `parse.set-literal` puts its caret at a different column, and an entry that is a call or an operator expression (`{x, f(2)}`) is refused as unsupported instead. `xsht test` prints results in declaration order where Rust prints them as they finish. After a timeout Rust lets a body that did not propagate the command's failure (`try run.text`, `run.status`) continue, where zxsht stops it and prints "canceled: process work was canceled by signal 15". A test that times out in a loop in its own body prints "test timed out" where Rust prints a `runtime.error` with a source span.
- **Recommendation:** Pair each case against Rust first (the runner's xsht modes), then implement it. An option not yet implemented is refused by name as zxsh.unsupported, never run as something else. Close when the listed cases match.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-314 · P2 · test-uu-tee warn-nopipe test intermittently differs in the native run

- **Area:** XSH campaign Z5
- **Where:** core/tests/test-uu-tee.xsh::test_uu_tee_linux_only_pipe_error_warn_nopipe_3 under zxsht
- **Problem:** On 2026-12-13 one native run at 218553f8 recorded this test as different, and the integrator measured 1 failure in 20 runs. The test pipes 100,000 numbered lines through tee into a FIFO whose reader has already closed, with a 10 s process timeout. It has not been reproduced since: 80 of 80 loaded paired runs passed on each runtime (the slowest zxsh run took 18.1 s with 40 workers beside 30 CPU hogs on four CPUs, Rust 4.5 s), and all native runs of 2026-12-22 passed it. The cause was never found, and a timeout under heavier load is not ruled out.
- **Recommendation:** Reproduce with the loaded parity-runner loop (40 parallel runs beside 30 CPU hogs, as used for the bpoz192 cases in baffb583 and 19734d8e) on zxsht and on pinned xsht, capture the failing run's evidence, then fix the side that is wrong or report a timing-dependent test upstream. Do not mask it in the runner.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-320 · P2 · Qualify Linux cgroup CPU limit enforcement on a delegated cgroup

- **Area:** zxsh parity
- **Where:** local/bpoz171-cpumax-*, local/bpoz222-cpumax-* and tests/xsh/run-cpumax.xsh
- **Problem:** Option validation and scope cleanup now match Rust: all 11 paired cases and both native tests pass. They point `XSH_CGROUP_ROOT` at an ordinary directory, so no run has shown that zxsh really limits CPU through a cgroup.
- **Recommendation:** On a host with a writable delegated cgroup, compare the limits Rust and zxsh write and their effect on a busy child.
- **Fix with:** Exact-pin paired Linux musl evidence at the listed cases
- **Effort:** M

### BPOZ-325 · P2 · Exercise real Linux mounts, namespaces and devices

- **Area:** zxsh parity
- **Where:** local/bpoz300-* selection cases; tests/xsh/stdlib/linux_*.xsh
- **Problem:** The Linux selection now matches Rust in 49 of the 50 bpoz300 cases; the last, `bpoz300-kernel-calls-unsupported`, needs macOS. These cases use emulated metadata and unprivileged calls. No run has exercised real mounts, namespaces or devices.
- **Recommendation:** Run the privileged operations against disposable devices on an authorized Linux host, and record which outcomes that host covers. Emulated cases do not count as device coverage.
- **Fix with:** Per-platform fixture receipts and authorized Linux device coverage
- **Effort:** M

### BPOZ-328 · P2 · One Linux reference test needs a host that allows user namespaces

- **Area:** zxsh parity
- **Where:** formal/tests/scripts/test-check-fresh.xsh::test_real_sandbox_preserves_read_only_sources_and_hides_home
- **Problem:** The 6aa5a740 Rust reference has one failure among 17,829 tests: bwrap cannot create a namespace in the fixture. The native gate reports the case as not measured. The profile deadline difference seen at 065c8f98 did not recur at this pin.
- **Recommendation:** Restore the qualified binaries with scripts/zxsh-inventory.py --restore-linux-reference and recheck this case on an authorized namespace-capable host. Keep the retained outcome intact.
- **Fix with:** Fixture-qualified reference result
- **Effort:** M

### BPOZ-335 · P2 · posix-regex misses matches with an anchor or a counted repeat inside a repeat

- **Area:** Correctness
- **Where:** libs/posix-regex/vendor/musl-regex/regcomp.c (the TRE engine that musl also uses); libs/posix-regex/test/fuzz.zig
- **Problem:** The engine finds no match for `x(^)*` in `x` and for `($|.*)^` in `ba`: it takes one way through what can match nothing, with its anchors. A counted repeat inside another repeat can match too much: `((b{2})?.){2}.` on `abbb` gives `abbb`, and only `abb` is a match. GNU grep gives the right answer each time. Rust XSH has the same engine and the same faults; XSH-718 is its ticket for the counted repeats.
- **Recommendation:** Fix Rust XSH first, because this is its engine, and import the result. Then let the fuzz target put anchors in repeats and alternations, and write counted repeats.
- **Acceptance:** The three patterns give GNU grep's matches in regression tests. The fuzz target makes anchors anywhere and counted repeats, and passes 100,000 inputs in ReleaseSafe.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-340 · P2 · Resolve pinned Dropbear immediate-cancellation fork/exec race

- **Area:** Native SSH peer qualification · post-BPOZ-337
- **Where:** libs/ssh/test; scripts/verify-ssh-peers.sh; tests/peers/ssh/Dockerfile.dropbear; Dropbear src/dbutil.c, src/svr-main.c and src/svr-chansession.c
- **Problem:** BPOZ-337 repaired the native pinned key-only authentication fixture and all four rekey cases; the integrated run 52537021661 retains the original nine peer rows (8 passed, 1 immediate-cancellation skip, 0 failed). Pinned Dropbear 2026.91-r0 can ignore the single TERM immediately after exec acknowledgement, while the distinct post-RxData readiness witness passes. The inherited server TERM-handler fork/exec race is a strong source-level hypothesis, not traced delivery proof; see docs/evidence/dropbear-immediate-cancel-followup.md and docs/evidence/bpoz-337-dropbear-second-proof.md.
- **Recommendation:** Establish an actual deterministic disposable native peer witness of pre-exec TERM delivery, then qualify a reviewed donor correction without changing host accounts, enabling password authentication, or silently replacing the pinned package. Keep the original immediate-on-exec-ack case and independent post-RxData witness distinct; do not submit upstream changes without authorization.
- **Acceptance:** The original immediate-on-exec-ack case passes on the approved native pinned/corrected peer without readiness wait, extra TERM, longer deadlines, altered bounded-close semantics or skip-as-pass; the separate post-RxData witness passes and all nine preserved peer cases and four original rekey cases pass with key-only admission and wrong-key refusal. Retain exact source, package, image, execution and raw signal-delivery identities, timeout/status evidence and the prior skip; do not claim process-group cleanup without separate proof.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-341 · P2 · Retire direct-host Python qualification helpers and frozen oracles

- **Area:** Linux qualification portability · post-BPOZ-331
- **Where:** scripts/gate-linux.sh; tests/gates/linux/probe.py, capabilities.py, check_record.py, check_sharded_record.py, qualification_image.py and their regression tests
- **Problem:** BPOZ-331 closed the admitted native Linux CI helper migration in #234/#235: pinned XSH now owns record validation, image cache, container isolation and capabilities. The explicitly distinct direct generic Linux gate still uses the legacy Python host oracle, and frozen Python validator/image tests retain acceptance. Arbitrary local libc identity is not the admitted immutable musl image contract.
- **Recommendation:** Acquire the locked XSH runtime outside isolation for direct-host calls, preserve existing generic local/non-musl behavior or explicitly define and qualify a scoped profile before narrowing it, and derive libc capability from the actual target host rather than the static interpreter. Port the frozen behavioral controls into maintained XSH tests with independent parity evidence, then remove each Python helper entry point only when its last caller and oracle requirement are gone; never replace an XSH failure with a Python fallback. Leave unrelated CPython TLS and drift fixtures alone.
- **Acceptance:** Native AMD64/ARM64 direct-host isolation and capability controls preserve local/external socket, hidden source, child status, fresh/relocated and failure semantics, including the documented generic non-musl contract or explicit reviewed profile; the #235 pinned container route remains green. Maintained XSH controls independently preserve all prior valid/strict malformed record, sharded structured-receipt, image save/load/interruption and isolation acceptance before retiring frozen Python oracles; no production helper caller or Python fallback remains in this scope, and unrelated TLS/drift tests are unchanged.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-17 · P3 · ZXSH owes imported-source lint rules

- **Area:** Lint gate
- **Where:** build/catalog.zig (`lint_debt`); docs/lint.md; apps/zxsh/src
- **Problem:** The six other curated package debt entries have been removed in this integration; ZXSH is the remaining package exemption. Exact old active experimental source a0989 had 2,462 findings across 120 files, mostly deprecated std names (Z011); source changes and convergence make that inventory historical.
- **Recommendation:** Recompute full-rule lint after exact reference/semantic/tooling integration; remove mechanical obsolete names and lint findings only while preserving verified semantics. Restore the curated catalog entries only as a genuine failure, never suppress arbitrarily; close when every applicable rule runs green without package-wide debt.
- **Fix with:** none
- **Effort:** L

### BPOZ-106 · P3 · libs/sys lacks XSH's partition writers, block-device discovery and supervisor loop

- **Area:** XSH campaign Z6
- **Where:** libs/sys/README.md (Differences from XSH); libs/sys/src
- **Problem:** libs/sys carries wire layouts and validation for device storage commands but no partition writers, fake-fixture replay or block-device discovery, and the Landlock/PID1 helpers do not fork, exec or own the supervisor's wait loop. At f08f543d zxsh still refuses the calls that need them, among them `linux.blockdev_info`, `linux.block_signatures`, `linux.mkswap`, `linux.loop_attach` and `linux.mount` in core/tests/test-storage.xsh and tests/xsh/stdlib/linux_block_control.xsh.
- **Recommendation:** Implement the operations the zxsh target's Linux scenarios call, cross-compiled and fixture-tested from macOS, and close runtime evidence on a real Linux host with the named capability.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-305 · P3 · zxsh spends 1.2 to 1.6 times Rust XSH's CPU on list comprehensions and byte loops

- **Area:** XSH campaign Z7
- **Where:** apps/zxsh/src/eval.zig, apps/zxsh/src/lower.zig
- **Problem:** docs/roadmap.md defers broad runtime optimization. Measured 2026-12-22 with the ReleaseSafe zxsh of b59c8892 against the pinned verification-profile Rust xsh, median CPU of three runs on a shared four-core host: `bytes.concat([b"a" for _ in range(262143)])` 0.31 s against 0.19 s; core/cut.xsh on one 256 KiB line 1.7 s against 1.4 s with `-d é -f2` and 3.5 s against 2.5 s with `-c4`. The larger gaps first recorded came from a Debug zxsh. Growth is linear, and 4aa8581f bounds it with a test.
- **Recommendation:** When runtime work resumes, profile the comprehension loop in lower.zig and the byte-indexing path on these three inputs.
- **Fix with:** make-it-fast
- **Effort:** M

