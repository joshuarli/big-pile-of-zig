# Z3 gate review: runtime ownership and processes

Intent: Z3 adds process and resource forms to zxsh (run forms, spawn/wait/ProcessHandle, unix.exec_env, within, par-map cancellation, signal hooks, FsLock/FsRoot/tempdir, cd/env scopes). zxsh must behave observably like Rust XSH at 2c92eebef. Reviewed: `git diff 657625fc..29819665`, limited to apps/zxsh/src/eval.zig (process and resource paths), libs/process, lower.zig and check.zig where they feed those paths, main.zig, main_xsht.zig, cli_main.zig, test_heap.zig, tests.zig and scripts/zxsh-parity.py.

Verdict: **not clean.** Seven high-severity defects were demonstrated. In each one zxsh silently gives a different answer from Rust: different stdout, file effects or exit status, data loss, or a program Rust rejects is accepted.

How the evidence was gathered: every witness ran through both prebuilt binaries (.work/main-build/bin/zxsh and the 2c92eebef verification xsh), each from a fresh scratch directory, using the previous reviewer's paired runner (copied to .work/tmp/r2/pair.py). The environment was PATH=/usr/bin:/bin, LC_ALL=C and stdin=/dev/null. Signals went to the interpreter's pid after a ready file appeared. Witness sources are in .work/tmp/r2/cases/<name>.xsh. Timing-sensitive witnesses were run twice with the same result. Results are written as "xsh: exit, stdout, effects / zxsh: ...".

## Findings (most severe first)

### 1. HIGH: `spawn run` passes env overlays, redirection targets and flag values to the child as extra argv words
- lower.zig:3301-3318 (`commandOperands`) appends the timeout, accept and cpumax slots, then every redirect target, then the overlay name/value pairs, all to one operand list. lower.zig:5051-5057 uses that list for `.spawn`. eval.zig:10429-10434 (`spawnChild`) then turns every operand into argv (`for (items) |slot| try argv.append(... s[slot].str.bytes)`). The spawn path never applies overlays or redirections.
- Rust: src/runtime/eval/lower/commands.rs:479-500 lowers `spawn run` through `lower_run_operands_in_domain`, so a spawned run gets the same overlays and redirections as a plain run.
- Witnesses:
  - spawn-overlay: `let h = spawn run VALUE=underlay /bin/sh -c "printf '%s\\n' \"\$VALUE\"" ?; let _ = wait h?`
    - xsh: exit 0, stdout `underlay`
    - zxsh: exit 0, stdout is an empty line (the script received $0=VALUE, $1=underlay)
  - spawn-redirect: `let h = spawn run /bin/echo hello > log ?; let _ = wait h?; print (p"log".exists()?)`
    - xsh: `true`, log contains `hello`
    - zxsh: prints `hello log` then `false`, and no log file is created. n-spawn-status-redirect shows the same for `spawn run.status`.
  - spawn-accept: `spawn run --accept=[7] /bin/sh -c "exit 7" ?`
    - xsh: prints 7
    - zxsh: Debug panic (SIGABRT, exit -6) on `assert(t != .poison)` at lower.zig:211, reached from lower.zig:3303
  - n-spawn-cpumax: `spawn run --cpumax=1 /bin/echo hi ?`
    - xsh: prints `hi`
    - zxsh: exit 70, "indexed program failed verification ... spawn argument is not Str" (verify.zig:1979)
- Impact: the reference's own core code relies on these forms: core/xargs.xsh:424 (`spawn run $target @tail < /dev/null`) and core/lib/awk.xsh:2914 and 2925 (`spawn run.status sh -c ... > $pipe_path` and `< $pipe_path`). No parity case uses an overlay, redirect, accept or cpumax on spawn.

### 2. HIGH: an FsLock is not released when its owning scope exits
- eval.zig:2117: releasing a `.fs_lock` value only drops its path. The lock fd in `Machine.locks` is closed only by `fs.unlock`, by a `with` scope, or by Machine.deinit (eval.zig:1942).
- Rust: src/runtime/eval.rs:7541 (`push_fs_capability` records owner_scope) and eval.rs:7604-7612 (`release_owned_capabilities` unlocks every lock the scope owns when the scope exits).
- Witnesses:
  - n-loop-break-lock: `for i in [1, 2] { let held = fs.lock(p"lock", nonblocking: true)?; print $i; if i == 1 { continue } }`, then a further `fs.lock`
    - xsh: exit 0, prints `1 2 true`
    - zxsh: exit 3, prints `1`, then "err: fs-lock: Resource temporarily unavailable (os error 35)"
  - lock-scope and n-lock-named: a lock taken in a proc (`let _ =` or a named binding). After the proc returns, `fs.lock(p"lock", nonblocking: true) is Ok(_)` gives xsh `true`, zxsh `false`.
  - n-lock-block: the same lock taken inside an `if` block. xsh `true`, zxsh `false`.
- Consequence: any later lock on the same file, by this script or another process, blocks or fails until zxsh exits. A blocking `fs.lock` deadlocks.

### 3. HIGH: spawned children and run.stream producers are not cancelled when their block scope exits, and at proc exit they are cancelled after the defers rather than before
- Handles and stream cursors are released only when their frame slot is overwritten or the frame pops. popFrame (eval.zig:3321) runs after the frame's cleanups; release then calls stopHandle (eval.zig:2091-2098).
- Rust: src/runtime/eval.rs:7614-7630 (`release_owned_host_resources`): "Cancels and reaps the non-detached process handles scope_id owns ... A scope does this before its deferred actions run, so an action never finds a child the scope dropped still running." release_owned_streams does the same for streams.
- Witnesses:
  - n-if-handle (handle spawned in an `if` block, probed with `process.kill(pid, signal: "0")` after the block): xsh `false`, zxsh `true`.
  - n-loop-handles (two iterations): xsh `false false`, zxsh `false true`.
  - defer-child, n-defer-used-later, n-defer-block-child (a defer in the same scope probes the child): xsh `false`, zxsh `true`.
  - n-stream-block (an unconsumed `run.stream` inside an `if`; the producer touches `reached` after 0.3 s): xsh `false`, zxsh `true`, and the file is created.
  - n-tempdir-child (spawn inside `tempdir t { }`, the child writes into t after 0.3 s): xsh has empty stderr. In zxsh the tempdir is removed while the child is still running, and the child's "touch: .../x: No such file or directory" appears on stderr.

### 4. HIGH: a shutdown signal that arrives while a deferred cleanup is running abandons the rest of that cleanup
- eval.zig:7731 (`runInstructions`) checks `shutdownRequested()` before every instruction, including instructions inside a running defer, and returns exit 3. Nothing exempts cleanup.
- Rust: src/runtime/eval.rs:4456-4462: "A non-forced shutdown still allows deferred cleanup to run to completion" (`cleanup_depth`, set by `enter_cleanup_action` at eval.rs:4580).
- Witness n-term-in-defer-steps: `defer { p"ready".write("")?; time.sleep(400ms); p"step2".write("x")?; print "cleanup done" }; print "body"`, with TERM sent 0.1 s after ready appears.
  - xsh: exit 3, stdout `body` / `cleanup done`, step2 written
  - zxsh: exit 3, stdout `body` only, no step2
  - n-term-in-proc-defer shows the same for a proc-level defer.

### 5. HIGH: a run or process.run(plan) redirection is opened, and truncated, before the executable is resolved
- runProcess opens the redirections at eval.zig:11216-11224, before `notExecutable` at eval.zig:11240. commandPlan opens them at eval.zig:10794-10800, before Child.spawn. The comment at eval.zig:10925 says this matches Rust; it does not.
- Rust: src/runtime/process.rs:4052-4079: `command_with_stdio` receives an executable already resolved and validated by `resolve_executable` (process.rs:4151) before `apply_redirections` opens any file.
- Witnesses, each with `log` pre-seeded to `precious\n`:
  - n-redir-truncate: `let s = run.status /not-a-z3-command > log`. xsh leaves log as `precious`. zxsh leaves it empty.
  - n-plan-truncate: `process.run(process.command_argv(p"/not-a-z3-command", ["cmd"], stdout: p"log"))`. Same result.
  - redir-missing-command and redir-missing-plan: with no pre-existing file, zxsh creates an empty log and Rust creates nothing.
- This is silent data loss: both runs exit 0.

### 6. HIGH: unix.exec_env ignores the enclosing cd scope
- eval.zig:4844: the exec path saves the cwd and chdirs only when the plan has an explicit cwd (`plan[2] == .path`). The scope's `self.cwd` is used to resolve the executable, but the new image inherits the OS cwd.
- Rust: src/runtime/eval/lowered_run/module_unix.rs:447-449 passes the cwd when `plan.cwd.is_some() || PROCESS_CWD != this.cwd`.
- Witness exec-scope: `p"child".mkdir()?; cd (p"child") { unix.exec_env(process.command_argv(p"/bin/sh", ["sh", "-c", "if test -d child; then echo outer; else echo inner; fi"]), {})? }`
  - xsh: `inner`
  - zxsh: `outer`

### 7. HIGH: zxsh accepts uses of a released resource that Rust rejects at check time
- Rust: src/sema/check/resource.rs:600-640 reports check.use-after-release ("Reject use of an exact local resource after an unconditional release in its block", diagnostic/code.rs:493). zxsh's checker has no equivalent; rg finds no use-after-release anywhere in apps/zxsh/src. `wait`, `cancel` and `fs.unlock` are all new in this diff.
- Witnesses:
  - double-wait (`wait h ?` then `match wait h`): xsh exit 2 with check.use-after-release. zxsh exit 0, prints "process handle 1 is no longer live".
  - wait-after-cancel: same pattern and result.
  - lock-use-after (`fs.unlock(lock)?; print $lock.path`): xsh exit 2. zxsh exit 0, prints `lock`.

### 8. HIGH: time.sleep ignores SIGINT and SIGTERM until the full duration has passed
- eval.zig:7582-7601 (`sleepDuration`, which time.sleep lowers to as retry_sleep, lower.zig:4642-4645) waits once for the whole duration. It polls only inside par-map workers and never checks shutdown or hooks. The handler installed in main.zig only records the signal, with SA_RESTART.
- Rust: src/runtime/eval/lowered_run.rs:5962-5975 sleeps in WAIT_POLL slices, calling `service_pending_signal` and breaking on `shutting_down()`.
- Witnesses:
  - n-sleep-term (`time.sleep(3s)`, TERM at 0.1 s): xsh exits 3 after 0.27 s. zxsh exits 3 after 3.01 s.
  - n-sleep-hook-marker (an `on TERM` hook prints whether a marker file exists; the marker is created 0.6 s after the signal): xsh prints `false` (hook ran at once). zxsh prints `true` (hook ran 3 s later). Exit is 42 in both.
  - n-term-sleep-child (a live spawned child would touch `late` at 0.6 s): xsh exits at 0.33 s, the child is cancelled and there is no `late`. zxsh exits at 2.0 s and `late` exists.
  - idle-signal and signal-cleanup: same output, but zxsh takes 1-2 s against Rust's 0.2 s.
- A script sleeping for an hour cannot be stopped with Ctrl-C or TERM.

### 9. MEDIUM: par-map cancellation and within expiry SIGKILL descendants that survive SIGTERM, even after the group leader has exited
- libs/process/src/status.zig:133-141 (`cancelGroup`) always sends `kill(-pgid, KILL)` after the grace wait, including when the leader exited within the grace. It is used at eval.zig:11325 (par-map sibling stop), eval.zig:11445 (`expireRun`, within) and in commandPlan's within and timeout paths. stopHandle (`h.cancel`) does this correctly, so the cancel-descendant witness matches.
- Rust: src/runtime/process.rs:3127-3150 (`cancel_managed`), and the Cancellation tick used by run waits (process.rs:3847-3875). Both kill the group only if the leader has not been reaped by the time the grace period ends.
- Witnesses:
  - worker-grandchild: worker 2 fails at 180 ms. Worker 1 runs `sh -c "trap 'exit 0' TERM; (trap '' TERM; sleep 0.5; touch survived) & while :; do :; done"`. xsh `true true` with survived written. zxsh `true false`.
  - n-within-grandchild: the same child under `within 150ms`. Same divergence.

### 10. MEDIUM: `wait h?` interrupted by SIGTERM exits 3 with no diagnostic
- eval.zig:10594-10597 (`waitHandle`) builds the "canceled" failure without `plan_shutdown = true`; commandPlan sets it at eval.zig:10916. Because of that, `propagatingInterruptedPlan` is false. The next instruction takes the shutdown branch at eval.zig:7731-7749, finds no live handles and returns `exit 3` silently.
- Witnesses:
  - n-wait-term-plain (`let h = spawn run /bin/sleep 3 ?; ...; let st = wait h?`, TERM at 0.1 s): xsh exit 3 with stderr "err: canceled: process work was canceled by signal 15 / executable: ... / at probe.xsh:3:10-3:17". zxsh exit 3 with empty stderr.
  - n-wait-term-proc adds a call path in xsh and is silent in zxsh.
  - n-wait-ignore-term (child ignores TERM): same divergence.

### 11. MEDIUM: an unclosed temporary FsRoot is removed by pathname, so a directory that has replaced it is deleted
- eval.zig:2103-2106: the last release of an FsRoot with a temporary_path runs `deleteTree(path) catch return`. closeFsRoot (eval.zig:3592-3600) also deletes by path. Neither checks that the path still names the root's directory.
- Rust: src/modules/fs.rs:2435-2446 (`TempRoot::remove_directory`, also used by Drop at fs.rs:2480). It refuses "temporary root was moved or replaced; its directory was left in place" and empties the tree through the open descriptor.
- Witnesses:
  - n-temproot-replaced: inside a proc, `root = fs.tempdir()?`, the directory is moved away with mv, a new directory is created at the old path, and `precious` is written into it. After return, xsh `true true` (the new directory and its file survive). zxsh `false true` (the replacement and its contents were deleted).
  - n-temproot-sealed: a 0o500 subdirectory in the temp root. xsh removes the root. zxsh silently leaves it on disk.

### 12. LOW (pre-existing, narrowed by this diff): `exit` in a proc without the `process` effect is accepted
- check.zig:7877 now requires `process` for `exit` only inside signal-hook procs. Before 657625fc there was no requirement at all.
- Witness n-exit-in-proc-lock: `proc f() [fs, error] -> Result[Unit] { ...; exit 4 }`. xsh exit 2 with check.effect-violation "`exit` requires the `process` effect". zxsh runs it and exits 4.

## Areas checked and found sound
- Debug allocator (cli_main.zig, main.zig, main_xsht.zig, test_heap.zig): still SafeAllocator in Debug and ReleaseSafe. check_write_after_free keeps its default (on in Debug) and is forced on for tests. deinit still counts and logs leaks; as with start.zig before the change, leaks do not change the exit status. Only allocation stack capture is off by default (ZXSH_ALLOC_STACK_TRACES=1 restores it). Double-free detection does not depend on traces. No std.process.exit bypasses deinit in zxsh; only the xsht signal paths do.
- Value representation: the singleton reuse in .list_new (eval.zig:9701) is guarded by refs == 1. Aliasing witnesses all match: lists of lists built in loops, let/record/map snapshots, Result success boxes, nested element writes.
- libs/process capture: two 512 KiB streams through full pipes, a grandchild holding the pipe (child_exit end, nonblocking drain), and TERM/INT relay during run.text with a TERM-ignoring child, including the canceled diagnostic and cleanup.
- spawn/wait basics: wait, wait_timeout (statuses, "already requested", "no longer live", 0 ms), returning a handle from a proc, cancel escalation timing and an unknown signal, a cancel that leaves a surviving grandchild, early drop, `exit` with a live child, within around wait and wait_timeout.
- run.stream: break, and a grandchild holding stdout.
- cd and env scopes with run, redirections and spawn. exec_env with a replacement env, relative executable resolution, and exec failure restoring the caller cwd and redirection.
- Signal hooks: TERM/INT during wait_timeout, during run with a TERM-ignoring child, and during the body with defers. `with` lock scopes, multiple `with` bindings, and tempdir cleanup failure ordering (nested-cleanup) match.
- within: a deadline expiring during cleanup (cleanup-deadline). par-map worker failure stopping a sibling `run`, with defers (worker-failure).
- Runner: judge, differences and refused_unsupported in scripts/zxsh-parity.py were not loosened. The trace mode is stricter. The new native verdict counts nested preparation refusals as unsupported, which can only lower the pass count.
- tests.zig: nine refusal tests were deleted. Two of the constructs I spot-checked (multiple `with` bindings, file-backed plan stdin) are now implemented and match Rust. allocation-failure checks went from 60 to 62.
- `git diff 657625fc..29819665` on pins.json, compat/inventory and progress/*.closing.txt is empty.

## Not covered
- Linux and ReleaseSafe/ReleaseFast behaviour. No unit tests, gates, parity selection or sweep were run.
- Byte pipelines and `spawn run --timeout` (both refused as unsupported), and commands inside defer (refused).
- SQLite handle ownership. I noticed that eval.zig's `.database` release calls `close() catch unreachable` but did not probe it.
- process.list and kill_group details; handles held by module-loaded child machines; par-map with more than 128 worker threads under SafeAllocator.
- Hook escalation by a second signal during cleanup (`shutdown_force`).
- A full audit of the other seven deleted refusal tests.
- The diagnostic-code difference seen in passing (`Err("boom")?` in a proc: xsh check.try-error, zxsh check.type-mismatch). It is outside this lane.
