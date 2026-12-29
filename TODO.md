Prefix: BPOZ
Next: 340

`baskingspot/bs` stays out of scope.

### BPOZ-287 · P1 · zxsh reports check and parse errors on corpus files that Rust accepts

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, parser.zig, infer.zig
- **Problem:** In the Linux frontier at f08f543d, 27 files still carry an `ERR` label: a program Rust prepares cleanly and zxsh rejects, or an error that follows a refusal in the same file. `ERR parse.module-load` (7 files: the lscpu, lspci, lsusb, rfkill, sensors, copied-product-smoke and public-result-errors tests) follows a refusal in a loaded module. The others include `check.type-mismatch` (5), `check.unresolved-name` and `check.local-inference` (4 each), `check.arity` (3) and `parse.expected-token` (2). `tests/xsh/stdlib/net_sockets.xsh` (31 tests) and `tests/xsh/verifier-corpus-witnesses.xsh` (26 tests) are the largest files refused as a whole. In the other direction, zxsht at a181c6c5 accepts a `loop` without `break` that Rust rejects with `check.loop-no-break`.
- **Recommendation:** For each file run `zxsht check` and reduce the first error that is not a consequence of a refusal to a minimal script; fix the rule against Rust's checker. Report errors that only follow a refusal with the label that causes them. Prove paired cases against Rust first. Close when no file in `apps/zxsh/compat/progress/linux-x86-64-musl/6aa5a740…/frontier.tsv` carries these labels and the tests they hid match Rust or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-11 · P2 · Native crypto technical qualification complete; owner production sign-off pending

- **Area:** XSH campaign M3
- **Where:** build.zig:5,18; libs/tls/build.zig:48-54,85-121; libs/tls/PRODUCTION_READINESS.md; libs/tls/src/crypto; docs/architecture.md; laputa-systems/graviola@6c51949
- **Problem:** Exact test-only source `479b395fc1384c5102c60571e0ad18a6bce42f1c` Linux amd64 and arm64 technical qualification passed (run 52244554668): 4742 vector pass / 0 fail / 294 explicit skips, all 3611 independent Graviola results per architecture with exact prior wire digests, native TLS and all six required peer controls. The prior Welch timing screen and ReleaseFast benchmarks are historical. A new exact native hosted screen produced all 80 finite passing rows and 32 passing same-arm controls, but only 6/20 attempts met the predeclared guest-noise admission (no admitted eight-iteration sample); quiet native timing and formal dudect/third-party audit remain unestablished. The roadmap requires the pure-Zig native backend for production, but the owner has not granted production approval.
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

### BPOZ-317 · P2 · Qualify sparse-copy observation by filesystem

- **Area:** zxsh parity
- **Where:** tests/xsh-contract/rootfs/metadata-sparse-copy
- **Problem:** The committed foundation observation was recorded on a filesystem that reports no holes. Linux filesystems report them, so the exact-pin Rust replay still lists this case as different. The library replay now prints `skipped-target` off the recording host, and the sparse-copy tests in `tests/xsh/stdlib/fs_prims.xsh` pass on Linux. What is missing is a recorded observation for hole-reporting filesystems. The sibling Linux-typed sparse fixture is staged: pinned Rust foundation recording and actual native x86-64 regular-file sparse replay, full rootfs and registry checks passed at `e1c00c0c` (run 52242561997). The original macOS fixture remains byte-identical. See `docs/evidence/bpoz-317/native-linux-sparse-copy.md`; no new macOS/ARM64 execution claim. Keep open for final integration of this exact test-only delta.
- **Recommendation:** Record that observation next to the foundation one, without counting an environment that was not exercised as a pass.
- **Fix with:** Record a filesystem-qualified sparse copy observation without replacing the foundation evidence.
- **Effort:** S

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

### BPOZ-331 · P2 · Port Linux qualification helper infrastructure from Python to XSH

- **Area:** Linux qualification CI
- **Where:** tests/gates/linux/*.py; scripts/gate-linux.sh; scripts/verify-linux-container.sh
- **Problem:** The sharded qualification workflow introduced several hundred lines of Python helper and validation infrastructure. That is useful bootstrap tooling but should not become a permanent Python dependency in a repository whose owned automation direction is XSH.
- **Recommendation:** Once ZXSH supports the required filesystem, process, archive and JSON behavior with qualified Linux evidence, port the helpers to XSH, keep behavioral fixtures, and remove the Python entry points when no caller needs them.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-335 · P2 · posix-regex misses matches with an anchor or a counted repeat inside a repeat

- **Area:** Correctness
- **Where:** libs/posix-regex/vendor/musl-regex/regcomp.c (the TRE engine that musl also uses); libs/posix-regex/test/fuzz.zig
- **Problem:** The engine finds no match for `x(^)*` in `x` and for `($|.*)^` in `ba`: it takes one way through what can match nothing, with its anchors. A counted repeat inside another repeat can match too much: `((b{2})?.){2}.` on `abbb` gives `abbb`, and only `abb` is a match. GNU grep gives the right answer each time. Rust XSH has the same engine and the same faults; XSH-718 is its ticket for the counted repeats.
- **Recommendation:** Fix Rust XSH first, because this is its engine, and import the result. Then let the fuzz target put anchors in repeats and alternations, and write counted repeats.
- **Acceptance:** The three patterns give GNU grep's matches in regression tests. The fuzz target makes anchors anywhere and counted repeats, and passes 100,000 inputs in ReleaseSafe.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-337 · P2 · Repair the pinned Dropbear peer fixture's authentication failure

- **Area:** Native SSH peer qualification
- **Where:** scripts/verify-ssh-peers.sh; tests/peers/ssh/Dockerfile.dropbear; peer entrypoint
- **Problem:** Actual focused native musl package/parser/local OpenSSH and isolated M4 gates passed. Supplemental peer test failed three Dropbear handshake/exec/cancel scenarios with AccessDenied, both pristine main a07d7a84 and the curated lint candidate; identical all nine result rows (6 pass, 3 fail, 0 skip) on the exact same image ID c046f24fa96691be1b85282e5b09ada114a0befdf258f9b67a2f28eafa9e4588 in run 52239342096. Root credential field was locked in both disposable images, but daemon logs did not establish causation; no rekey result. The staged fixture repair is independently qualified at `5e7192ae` (run 52242915728): 8 peer PASS, 1 original cancellation SKIP, 0 fail, plus 4/4 rekey. Key-only admission, host key, wrong key rejection, and special rekey identity were checked. The unresolved immediate cancellation is separately proposed as BPOZ-339; it is not resolved by the post-RxData witness. Keep this ticket open until exact integrated fixture scope is accepted; see `docs/evidence/bpoz-337-dropbear-second-proof.md`.
- **Recommendation:** Isolate and repair the disposable key-only authentication fixture, never change host accounts or enable password authentication. Preserve original scenarios and published failures; require actual pinned Dropbear handshake, exec and all applicable cancellation/rekey controls, no skip-as-pass. Evidence: docs/evidence/bpoz-17-ssh-focused-hold.md.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-338 · P2 · Review the qualified ZXSH reference promotion

- **Area:** XSH campaign · reference promotion
- **Where:** docs/zxsh-reference-refresh.md, docs/roadmap.md, https://github.com/joshuarli/big-pile-of-zig/pull/198
- **Problem:** The owner conditionally authorized the reference refresh under its documented gates. The step 5 promotion PR requires the qualifying results, the retired IDs and open gaps; the candidate remains unqualified. Until the promotion is approved, the existing reference, inventory and ratchet remain canonical.
- **Recommendation:** Prepare the exact promotion evidence and submit it for `decision:BPOZ-338/reference`; preparatory work remains governed by the existing qualification gates.
- **Blocked by:** owner: decision:BPOZ-338/reference
- **Fix with:** none
- **Effort:** S

### BPOZ-339 · P2 · Qualify immediate post-exec Dropbear cancellation without a readiness race

- **Area:** Native SSH peer qualification
- **Where:** tests/peers/ssh/src/main.zig; scripts/verify-ssh-peers.sh; pinned Dropbear 2026.91 donor
- **Problem:** After BPOZ-337 repaired key ownership and special rekey admission, actual run 52242915728 passed eight peer scenarios and all four rekey scenarios, but original immediate-on-exec-ack Dropbear cancellation still explicitly skipped. Separate diagnostic waited for actual first RxData before the same one TERM and bounded close and passed. The pinned donor's pre-exec child inherits a TERM handler that only sets server exit state, while parent can acknowledge exec before the child's execv resets the disposition; this is a strong race hypothesis, not a traced delivery proof. Current upstream 2026.95 and main 30af0777 retain the source path.
- **Recommendation:** Reproduce signal delivery before and after exec deterministically on the pinned donor, and qualify a narrowly corrected donor or applicable upstream fix through normal fleet pin policy. Preserve the original immediate cancellation case, one TERM and bounded close contract, explicit uncertainty on refusal, and all key-only/host-key/rekey controls. No account or password change, no readiness requirement substituted into the original case, no expanded timeout or skip-as-pass.
- **Acceptance:** Original immediate cancellation passes on the approved pinned peer under repeated actual native controls, including deliberate pre-exec scheduling and separate post-RxData witness. All other original peer and four rekey cases remain green, no skips. Capture exact donor source/package/image identity and before/after evidence; if upstream is not fixable, record an explicit owner disposition rather than pretending the peer qualified. Evidence: `docs/evidence/bpoz-337-dropbear-second-proof.md` and `docs/evidence/bpoz-339-dropbear-donor-provenance.md`.
- **Fix with:** root-cause
- **Effort:** M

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

