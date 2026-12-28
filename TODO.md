Prefix: BPOZ
Next: 337

`baskingspot/bs` stays out of scope.

### BPOZ-182 · P1 · Make the lane build and test loop efficient across worktrees

- **Area:** Campaign tooling
- **Where:** zig launcher, build.zig, apps/zxsh/build.zig, scripts/zxsh-parity.py
- **Problem:** Measured 2026-12-05 on a 10-core Mac with a dozen lanes: with a shared ZIG_LOCAL_CACHE_DIR, the first zxsh build in a fresh worktree took 147 s against 5 s for an in-place rebuild, because identical sources in another worktree miss the Zig cache. Every edit recompiles zxsh as one unit. The installed kache supports Rust and C/C++, not Zig. `scripts/zxsh-build-cache.py` now works around the miss for app builds and focused tests by staging them in a persistent slot (2026-12-20: 4 to 6 s for a switch against 132 s direct on a busy host, though warm returns showed no clear gain). Ordinary `./zig` builds and the gates still miss across worktrees.
- **Recommendation:** Find why a second worktree misses and make it hit, evaluate the self-hosted backend and incremental compilation for the development loop, and parallelize or reuse runner work where that is safe. Gates keep building and checking exactly what they do now.
- **Fix with:** make-it-fast
- **Effort:** L

### BPOZ-287 · P1 · zxsh reports check and parse errors on corpus files that Rust accepts

- **Area:** XSH campaign Z5
- **Where:** apps/zxsh/src/check.zig, parser.zig, infer.zig
- **Problem:** In the Linux frontier at f08f543d, 27 files still carry an `ERR` label: a program Rust prepares cleanly and zxsh rejects, or an error that follows a refusal in the same file. `ERR parse.module-load` (7 files: the lscpu, lspci, lsusb, rfkill, sensors, copied-product-smoke and public-result-errors tests) follows a refusal in a loaded module. The others include `check.type-mismatch` (5), `check.unresolved-name` and `check.local-inference` (4 each), `check.arity` (3) and `parse.expected-token` (2). `tests/xsh/stdlib/net_sockets.xsh` (31 tests) and `tests/xsh/verifier-corpus-witnesses.xsh` (26 tests) are the largest files refused as a whole. In the other direction, zxsht at a181c6c5 accepts a `loop` without `break` that Rust rejects with `check.loop-no-break`.
- **Recommendation:** For each file run `zxsht check` and reduce the first error that is not a consequence of a refusal to a minimal script; fix the rule against Rust's checker. Report errors that only follow a refusal with the label that causes them. Prove paired cases against Rust first. Close when no file in `apps/zxsh/compat/progress/linux-x86-64-musl/6aa5a740…/frontier.tsv` carries these labels and the tests they hid match Rust or are refused under a label another ticket owns.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-329 · P1 · Reduce Linux qualification hosted-runner footprint fleet-wide

- **Area:** Linux qualification CI
- **Where:** .github/workflows/ci.yml; fleet runner capacity
- **Problem:** The sharded Linux qualification layout uses 19 concurrent hosted-runner slots, about 95% of the account's stated GitHub Free concurrency. This protects one BPOZ pipeline's latency but can queue or starve unrelated fleet work. Changes to prose and tickets alone already skip the shards; every other change starts all 19.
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

### BPOZ-336 · P2 · Subtract redundant stdx implementations and exported surface

- **Area:** BPOZ modernization
- **Where:** libs/stdx, build/package catalog, docs/zig-modernization.md, docs/consumer-export.md
- **Problem:** The modernization census records about 42,600 lines, 44 public modules and 26 with no in-repository consumer. No internal use is not proof of no exported or external obligation. Duplicate standard-library or overlapping BPOZ implementations increase maintenance.
- **Recommendation:** Inventory actual BPOZ/ZXSH and fleet consumers, exported packages, exact symbols and pinned Zig 0.17.1 equivalents. Remove unjustified implementations, replace with upstream functions, consolidate overlap, or retain with concrete semantic/platform/performance evidence. Coordinate external migration or narrow compatibility where needed; do not delete based on a grep count alone.
- **Acceptance:** Publish independently verified first coherent subtraction and then continue the inventory: before/after maintained LOC, public declarations and dependency edges, targeted tests for changed behavior, exported consumer gates and relevant binary/compile/runtime comparisons. Retained custom code has explicit evidence; no silent contract or qualification changes.
- **Fix with:** simplify
- **Effort:** L

### BPOZ-11 · P2 · Native crypto technical qualification complete; owner production sign-off pending

- **Area:** XSH campaign M3
- **Where:** build.zig:5,18; libs/tls/build.zig:48-54,85-121; libs/tls/PRODUCTION_READINESS.md; libs/tls/src/crypto; docs/architecture.md; laputa-systems/graviola@6c51949
- **Problem:** The technical evidence for BPOZ-11 is now recorded on main: 4742 Wycheproof pass / 0 fail / 294 skip, 3611 graviola differential agreements, a Welch timing screen with 0 leaks, Ed25519 CertificateVerify, ReleaseFast benchmarks, and a native-root default that refuses libcrypto in release profiles. The roadmap decision requires the pure-Zig native backend for production, but the owner has not granted production approval. Formal dudect is unavailable on this host; no third-party audit or Linux native host run was performed.
- **Recommendation:** Owner reviews libs/tls/QUALIFICATION_EVIDENCE.md and the merged qualification lanes, then either grants production sign-off explicitly or records the remaining concerns. This ticket stays open until that decision; do not close on implementation presence or recorded counts alone.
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
- **Problem:** The committed foundation observation was recorded on a filesystem that reports no holes. Linux filesystems report them, so the exact-pin Rust replay still lists this case as different. The library replay now prints `skipped-target` off the recording host, and the sparse-copy tests in `tests/xsh/stdlib/fs_prims.xsh` pass on Linux. What is missing is a recorded observation for hole-reporting filesystems.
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

### BPOZ-332 · P2 · Make Linux qualification image external inputs reproducible

- **Area:** Linux qualification CI
- **Where:** tests/peers/ssh/Dockerfile.openssh; tests/gates/linux/qualification_image.py
- **Problem:** The qualification image cache key covers owned Dockerfile and script inputs. The base and tool images and the downloaded archives are pinned by digest, but `apk add` still resolves packages from a mutable Alpine repository. A cache miss can therefore build a different tool environment at the same key inputs.
- **Recommendation:** Pin the package repository snapshot or package versions in a lock-owned input, include that input in the cache key, and prove a clean rebuild produces the expected package set.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-335 · P2 · posix-regex can miss the leftmost match of a pattern with alternations

- **Area:** Correctness
- **Where:** libs/posix-regex (the TRE engine that musl also uses); libs/posix-regex/test/fuzz.zig
- **Problem:** POSIX asks for the match that starts first. With an alternation the engine can return a later one: `(b|a+)(ab|.)` on `baab` gives `aab` instead of `ba`, and `.(b|a)[^a]+(.|a?)` on `abcacb` gives `cacb` instead of `abca`. It also finds no match for `x(^)*` in `x` and for `($|.*)^` in `ba`. glibc gives the right answer each time. Rust XSH has the same engine, and its `grep -oE` prints the same wrong matches.
- **Recommendation:** Find the cause in the engine's parallel matcher, or answer such patterns with `regex`'s backtracking matcher when it agrees on the syntax. Then remove the exceptions for alternations and anchors from the fuzz target. ZXSH's `grep` changes with it, so decide first whether it may differ from Rust XSH.
- **Acceptance:** The four patterns give glibc's matches in regression tests. The fuzz target requires the leftmost match for every pattern it makes and passes 100,000 inputs in ReleaseSafe.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-17 · P3 · Curated lint-rule backlog for imported sources is unfinished

- **Area:** Lint gate
- **Where:** docs/lint.md; build.zig (the root rule list)
- **Problem:** The root lint gate enables a reduced rule set. The imported sources have not been brought under the full curated rule set, so the gate cannot be tightened yet.
- **Recommendation:** Work the rule backlog per package, then tighten the root rule list in one reviewed change with a before and after finding count.
- **Fix with:** none
- **Effort:** L

### BPOZ-18 · P3 · Documentation covers four of the 48 exported packages

- **Area:** Docs
- **Where:** build.zig (the docs sources); docs/consumer-export.md
- **Problem:** The docs step registers stdx, aho-corasick, bencode and http, now with their real source repositories and revisions. It does not document the other exported packages (docs/consumer-export.md counts 48).
- **Recommendation:** Register the remaining exported packages, and keep docs/consumer-export.md aligned with the generated set.
- **Fix with:** none
- **Effort:** M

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

