# Conformance drivers

This subtree holds the tools that judge crash-point and terminal behavior from
outside both implementations under comparison. It owns neither XSH nor the Zig
libraries; it observes them through their executables.

## Layout

- `sideeye/` — an unmodified snapshot of `yottayoshida/sideeye` at `fdc8c9d`,
  with its shim and build. It explores real executables under process kill at
  each observed state-changing operation. It is built from this checkout by the
  lane script; the verdicts it prints are not taken from either implementation.
- `sideeye/port/` — `judge.zig` ported to a plain-data module. `classify`,
  `judgeL0` and `judgeL1` keep the donor's rules and vocabulary.
  `judgeMetadata` is the added mode-bits checker: the donor records `mode`
  but explicitly does not judge it, so a crash state whose mode matches neither
  clean run is rejected here. `main.zig` is the JSON-driven verdict driver.
- `expect/` — an unmodified snapshot of `jcollie/zig-expect` (`jeff/zig-expect`
  at `git.jcollie.dev`) at `070c621`; `expect/port/` is the Zig 0.17.1 port of
  `Session.zig` and `pty.zig`. It drives interactive children on a controlling
  terminal, with one deadline for the whole `expect` call.
- `consumer/` — the Zig implementations of the two scenarios: `atomic_write.zig`
  and `pty.zig`. The atomic consumer reads `SIDEEYE_STATE_DIR`, which sideeye
  supplies, and a `--broken` flag performs the seeded delete-before-rename fault.
- `drivers/pty_cases.zig` — runs the same four terminal cases against the pinned
  XSH binary and the Zig consumer, with identical patterns, input, resizes and
  deadlines.
- `build.zig` — a standalone build root. `./zig build --build-file
  tools/conformance/build.zig conformance` runs the ported tests and installs
  the four executables.

## How a verdict is produced

`scripts/conformance-drivers.sh` builds both tools, then for each implementation
and each mode (atomic and seeded fault):

1. sideeye explores the operation and prints PASS or FAIL, the number of worlds
   and, on FAIL, a replayable case.
2. A capture checker records each world's state independently of sideeye's own
   judge. A Python step turns those states, plus clean pre and post states, into
   JSON.
3. `conformance-judge` applies L0, L1 and the metadata checker to every
   recorded world and prints one verdict per world plus a pass count.

The terminal lane is separate: `pty-cases` asserts that both implementations
answer the identical PTY scenarios within the same whole-call deadline.

## Known differences from the donors

- The port's `zregex.zig` is a bounded byte-oriented matcher, not zregex's JIT.
  It supports literals, classes, `\w`/`\d`/`\s`, anchors, numbered groups and
  `?`/`*`/`+`. Alternation and Unicode folding are rejected rather than
  silently mis-matched; no conformance case uses them.
- The port compiles `std.Io` and allocator calls against Zig 0.17.1. `dupeZ`
  became `dupeSentinel`, `std.meta.Int` became `@Int`, and the build API changes
  are isolated to this subtree's `build.zig`.
- sideeye runs here with `--no-oracle --allow-unverified`: macOS `fs_usage`
  needs privileges the lane does not assume. Its report says so explicitly. The
  external judge is therefore the independent witness, not a second OS-level
  observation of the syscall stream. Power loss, torn writes and concurrent
  processes are out of scope, exactly as sideeye's report states.
- The ported judge reads snapshots from JSON rather than from sideeye's trace.
  That keeps it independent of both the target and sideeye's internal format.
