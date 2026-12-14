**BPOZ-292 and BPOZ-293 completed.** Seven commits pushed to `origin/campaign/z5-unix`, ending at `236fd26e`. The worktree is clean.

## Changes

| Commit | Ticket | Change |
|---|---|---|
| `31c03bfd` | 292, 293 | `unix.exec`, environment inheritance, argv and environment inference |
| `d6725b3b` | 293 | `unix.poll_fds` using `libs/sys` |
| `a61b3bf3` | 292 | `unix.signal_setup`, `unix.take_signals`, native macOS signal numbers in `libs/sys` |
| `b5405ef2` | 292 | Process-group spawning, logged forms, `unix.notify_close`, child ownership and descriptor inheritance in `libs/process` |
| `1189d69f` | 292 | `unix.daemon_start`, readiness, signal forwarding and early exit status |
| `3724873e` | Both | Explicit resource invalidation and lint repairs |
| `236fd26e` | Both | Preserve exec observation under low descriptor limits |

All 13 frontier files carrying the assigned labels were rechecked. **No assigned label remains.** Other refusals include `process.session_id`, `process.parent_pid`, signal hooks, compound assertions, `cpu_max`, `FsRoot` methods and unrelated Unix functions.

The integrator-owned TODO, pins, inventory and ratchet files remain untouched.

## Proof

| Check | Exit | Result |
|---|---:|---|
| ReleaseSafe build | 0 | Succeeded |
| Exact paired selection | 0 | 14/14 matched |
| Focused native | 1 | 556 tests, 24 files, 57 gains, zero losses or differences |
| Full native | 1 | 15,877 tests, 1,072 files, 57 gains, zero losses or differences |
| Base sweep | 0 | Zero divergent, zero invalid |
| Final sweep | 0 | Zero divergent, zero invalid |
| App tests | 0 | 17/17 build steps succeeded |
| `libs/process` tests | 0 | 19/19 steps succeeded |
| `libs/sys` tests | 0 | 16/16 steps succeeded |
| Check and lint | 0 | 35/35 steps succeeded |

Both native exit codes reflect the runner's ratchet policy for unrecorded gains. The integrator owns recording those gains.

**Selection**
```text
zxsh-parity: 14 of 14 case(s) matched; 0 differ, 0 invalid
```

**Full native**
```text
zxsh-parity: native tests at 2c92eebef38921a7177569b86d12e3c5a4bd7936, against recorded macOS outcomes: 15877 tests in 1072 files: 6768 passed as recorded, 596 skipped as recorded, 8513 unsupported, 0 differ, 0 in rejected files, 0 missing, 0 extra, 0 spurious
zxsh-parity: ratchet: 7307 ids in the baseline, 0 lost, 57 new
```

**Final sweep**
```text
zxsh-parity: sweep of 1569 XSH files at 2c92eebef38921a7177569b86d12e3c5a4bd7936: 315 executed and matched, 93 rejected as the reference rejects them, 749 native test files matched as scripts (no test body runs), 406 refused as unsupported, 0 divergent, 0 invalid, 6 unmeasured; of 387 core commands and libraries, 166 check as the reference checks them and 221 are refused as unsupported
```

The base sweep had 748 native scripts matched, 407 unsupported, 161 core commands and libraries checking, 226 refused, and the same six unmeasured files.

## Reproduction commands

Run from the lane root, using these abbreviations for the paths used in verification.

```sh
export ZIG_LOCAL_CACHE_DIR="$PWD/.work/zig-cache"
export TMPDIR="$PWD/.work/tmp"
B=/Users/josh/repos/big-pile-of-zig/.work/lanes/build-slot.sh
N=/Users/josh/repos/big-pile-of-zig/.work/lanes/native-slot.sh
R=/Users/josh/.xsh-z2-2c92eebef/target/aarch64-apple-darwin/verification/xsh
P=scripts/zxsh-parity.py
```

Build and repository checks, all exit 0.

```sh
"$B" ./zig build zxsh-build -j2 --prefix .work/tmp/base
"$B" ./zig build zxsh-build -Doptimize=ReleaseSafe -j2 --prefix .work/tmp/proof
(cd apps/zxsh && "$B" ../../zig build test -j2 --summary all)
"$B" ./zig build test-unit -Dmodule=process -j2 --summary all
"$B" ./zig build test-unit -Dmodule=sys -j2 --summary all
"$B" ./zig build check lint -j2 --summary all
```

The base build and sweep were run before implementation at `d260fb91`.

Paired selection, exit 0.

```sh
python3 -I "$P" --reference "$R" \
  --candidate .work/tmp/proof/bin/zxsh \
  --case local/bpoz292-exec-success \
  --case local/bpoz292-exec-failure \
  --case local/bpoz292-exec-environment \
  --case local/bpoz293-poll-fds \
  --case local/bpoz292-signals \
  --case local/bpoz292-daemon \
  --case local/bpoz292-spawn \
  --case local/bpoz292-logged \
  --case local/bpoz292-spawn-errors \
  --diagnostics exact \
  --case local/bpoz292-exec-inference \
  --case local/bpoz292-spawn-inheritance \
  --case local/bpoz292-exec-bytes \
  --case local/bpoz292-exec-invalid \
  --case local/bpoz292-exec-limits
```

Focused native, exit 1 for gains.

```sh
python3 -I "$P" --reference "$R" --native .work/tmp/proof/bin/zxsht \
  --native-only core/tests/test-coreutils.xsh \
  --native-only core/tests/test-gnu-chroot.xsh \
  --native-only core/tests/test-nice.xsh \
  --native-only core/tests/test-uu-chroot.xsh \
  --native-only core/tests/test-uu-nice.xsh \
  --native-only core/tests/test-uu-tail-2.xsh \
  --native-only core/tests/test-uu-touch.xsh \
  --native-only core/tests/test-util-linux-io-boundaries.xsh \
  --native-only tests/xsh/socket-effects.xsh \
  --native-only tests/xsh/checker-modules.xsh \
  --native-only tests/xsh/full-inference-bodies.xsh \
  --native-only tests/xsh/process-stream-ownership.xsh \
  --native-only tests/xsh/full-inference-pattern-guards.xsh \
  --native-only tests/xsh/unix-spawn-ownership.xsh \
  --native-only tests/xsh/stdlib/fs_root_command.xsh \
  --native-only tests/xsh/stdlib/process_prims.xsh \
  --native-only tests/xsh/process-failure-ownership.xsh \
  --native-only tests/xsh/stdlib/unix_daemon.xsh \
  --native-only tests/xsh/stdlib/unix_poll.xsh \
  --native-only tests/xsh/stdlib/unix_process.xsh \
  --native-only tests/xsh/stdlib/linux_capabilities.xsh \
  --native-only tests/xsh/stdlib/unix.xsh \
  --native-only tests/xsh/stdlib/process.xsh \
  --native-only core/tests/test-prlimit.xsh
```

Sweeps, both exit 0. Full native, exit 1 for gains.

```sh
"$N" python3 -I "$P" --reference "$R" \
  --sweep --candidate .work/tmp/base/bin/zxsh

"$N" python3 -I "$P" --reference "$R" \
  --sweep --candidate .work/tmp/proof/bin/zxsh

"$N" scripts/zxsh-ssh-fixture.sh exec \
  scripts/zxsh-h2-fixture.sh exec \
  python3 -I "$P" --reference "$R" \
  --native .work/tmp/proof/bin/zxsht
```

## Observations

- An earlier full run exposed a reproducible `prlimit` failure. Commit `236fd26e` fixed it.
- Under load, `test-gnu-od.xsh` timed out and one `test-tee.xsh` case differed. Both passed individually, and the repeated full inventory completed cleanly. The isolated `gnu-od` run took 262.06 seconds in Rust and 250.88 seconds in zxsh. No performance changes were made.
- Two earlier check invocations received SIGTERM. The final check and lint run succeeded.
- No Rust XSH defects were identified.

**Fully closed:** BPOZ-292, BPOZ-293. No remaining assigned labels or partial tickets. Integration and ratchet updates remain with the integrator.

ACCEPTANCE: met