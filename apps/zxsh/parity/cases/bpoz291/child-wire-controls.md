# Native nested coverage trace handoff

The pinned Rust XSH runtime accepts `XSH_COVERAGE_TRACE_DIR` and publishes
nested per-process JSONL coverage before the test runner cleans its temp root.
Keep this existing convention. A child process must not become implicitly
covered merely because its parent called `test.expect` successfully.

The actual pinned Rust `6aa5a740ab1fb218bad6ec161c96edbfda9d99c8` xsh
ran this source as `child.xsh` with a fresh coverage-trace directory and
exited 0:

```xsh
pure add(v: Int) -> Int { v + 1 }
assert add(2) == 3
```

The actual seven-line trace is `child-wire-rust-oracle.jsonl`, SHA-256
`8c967325e436164829c99cdee76a9e035a12efe8f66dd6a46305ffd29a51b016`.
Its call-site and definition spans differ; its final statement reaches line
3 in the source span but contributes only start line 2 to coverage.

The leaf `coverage_child_wire.zig` admits only typed source, statement and
measured procedure/lifecycle observations and validates bounded, terminated
JSONL before returning any rows. It has an exact round-trip oracle plus
malformed-record controls. It does not establish a production child route,
source identity, collection completion or branch counts on its own.

Integration sequence:

- Reuse the existing supervisor's per-test owned temp root. Allocate one
  private coverage directory before starting the test; publish complete child
  receipts exclusively, and read them before cleanup. Keep the child PID,
  invocation cwd and actual source identity associated with direct launches.
  Preserve normal stdout/stderr, test status, deadlines, process groups and
  signal handling. The coverage environment must not become an ordinary
  script-visible configuration value.
- Extend the existing optional source-site plan to real `.run` preparations,
  bypassing prepared-image reuse for an observed run only. Static top-level
  source actions and the final value must register their own real dispatch
  sites. Refuse unsupported or unmeasured control/branch/module shapes.
- Connect emitted observations to actual source identities and spans in the
  parent. Reuse the same denominator and report collector; unresolved or
  deleted sources remain explicit, and source mutation cannot authenticate
  stale hits. The wire's line/offset checks are not a replacement for checking
  the actual source snapshot. Bound aggregate rows and bytes across children.
- First qualify a direct `test.expect` child and an explicit `ctx.xsh_bin`
  script route, then nested child/multiple invocation, failed/killed/truncated
  receipt and missing source controls. The ordinary script run with coverage
  disabled retains its original prepared-cache and dispatch behavior.

Stage the codec alone for source review. Do not remove the integrated
coverage child's fail-closed admission guard until actual native paired
coverage proves end-to-end behavior.

## Focused implementation receipt

The exact codec Git blob `90b7d5f6fa63fe75f000b63bb9a1df0d20e19931`
passed both standalone tests and formatting via the pinned 0.17.1
Linux x86-64 musl Zig payload (SHA-256
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`)
with the repository launcher at `bc758a6e`, ReleaseSafe.
The actual pinned Rust seven-row trace decoded and re-encoded byte-for-byte,
and malformed/truncated/duplicate/out-of-range/unknown records refused.
The native child runtime integration is still held independently.
