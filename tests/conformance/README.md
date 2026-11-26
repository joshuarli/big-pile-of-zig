# Conformance cases

These cases are scenarios, not library unit tests. Each names its origin and
is driven against both Rust XSH at the pinned baseline and the Zig consumers
built from `tools/conformance`.

## `cases/atomic_write`

- Origin: XSH `88c37ad:tests/xsh/atomically.xsh`. The clean case uses
  `atomically replace`; the seeded fault unlinks the destination first, which
  is the same window sideeye's own demo plants.
- `xsh_atomic.xsh` and `xsh_broken.xsh` are the XSH operations. The lane script
  substitutes `@STATE@` with a per-run absolute state directory.
- `check.sh` is an independent invariant: the destination must hold one of the
  two clean-run values. sideeye falsifies it before every exploration.
- `check-capture.sh` records each world's state for `conformance-judge` and
  then applies `check.sh`. It skips sideeye's corruption probe.
- `expected.zon` records the observations on macOS arm64, including world and
  violation counts. Both implementations must pass the clean case and reject
  the seeded case.

## `cases/pty`

- Origin: XSH `88c37ad:tests/core_compat_extra/pty.rs`, specifically
  `env_terminal_all_streams`, `env_terminal_dimensions`,
  `cp_update_older_prompt_yes` and the `env_terminal_eot` family.
- Each `.xsh` file is the XSH side of one case; the Zig side is
  `tools/conformance/consumer/pty.zig` with the case name as its argument.
- The driver holds the terminal at 24x80, expects the first response, resizes
  to 40x100 where the case calls for it, sends input and EOF, and bounds every
  match with the same whole-call deadline.
- `expected.zon` records the case patterns and the four passes on each side.
