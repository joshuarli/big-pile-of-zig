BPOZ-185 is closed, and BPOZ-191 is partially complete on `campaign/z5-small` at `e9ff67bb`. BPOZ-186 is uncommitted. The shared `.work/lanes/pause` flag kept all four build slots idle for more than 75 minutes. The rebuild and its follow-up proofs are still queued. The integrator controls that flag.

| Ticket | Commit | Result |
|---|---|---|
| BPOZ-184 | `6573ab81` | Closed and integrated. Added coverage for typed errors in untyped Results. |
| BPOZ-193 | `1c880d4b` | Closed and integrated. Added coverage for optional conditional values. |
| BPOZ-264 | `b7e4b008` | Closed and integrated. Recovered stream failures inside `try` and matched the typed-collection refusal. |
| BPOZ-271 | `621fe922` | Closed and integrated. zxsh now refuses all three programs Rust refuses. |
| BPOZ-283 | `89732909` | Closed and integrated. Variant tests now narrow the error variant through control flow. |
| BPOZ-185 | `0e04d9f2` | Closed. Matched enum payload patterns, duplicate-capture diagnostics, and inferred `Err(null)` and nested `Err` payloads. |
| BPOZ-191 | `e9ff67bb` | Partial. Matched output propagation, `NetError`, Result negation, `ProcessError` fields and closed stderr. Erased generic `Pure.call` remains open. |
| BPOZ-186 | Uncommitted | The first build matched 13 of 14 cases. The remaining case was an unpulled stream whose deadline had expired. The scope-cleanup fix and non-reaping child observation pass syntax checks and await runtime proof. |
| BPOZ-236, BPOZ-272, BPOZ-237, BPOZ-188 | Open | No commits. The BPOZ-236 probes confirmed existing nested-refusal propagation. The remaining runtime and checker differences await the ordered ticket work. |

### Verification

The exact selections used `python3 -I scripts/zxsh-parity.py --candidate "$BIN" --reference "$R" --case "$ID" --diagnostics exact --timeout 120`, with one `--case` per corresponding `local/bpozNNN-` selection row and `R=/Users/josh/.xsh-z2-2c92eebef/target/aarch64-apple-darwin/verification/xsh`.

- BPOZ-185, `.work/tmp/bpoz185/bin/zxsh` — exit 0, `9 of 9 case(s) matched; 0 differ, 0 invalid`.
- BPOZ-191, `.work/tmp/bpoz191/bin/zxsh` — exit 0, `10 of 10 case(s) matched; 0 differ, 0 invalid`. The exploratory selection including erased `Pure.call` exited 1 with one difference.
- BPOZ-186, first `.work/tmp/bpoz186/bin/zxsh` build — exit 1, `13 of 14 case(s) matched; 1 differ, 0 invalid`. `local/bpoz186-deadline-unpulled` exited 3 in Rust and 0 in zxsh.

The focused native runs used the SSH and H2 fixture wrappers around `python3 -I scripts/zxsh-parity.py --reference "$R" --native "$ZXSHT"`.

- BPOZ-185, `--native-only` for `tests/xsh/pattern-tests.xsh`, `tests/xsh/error-families.xsh` and `tests/xsh/implicit-result-return.xsh` — exit 0, `62 tests in 3 files: 22 passed as recorded, 0 skipped as recorded, 40 unsupported, 0 differ, 0 in rejected files`.
- BPOZ-191, `--native-only` for `tests/xsh/assertions.xsh`, `tests/xsh/stdlib/process.xsh` and `tests/xsh/stdlib/unix.xsh` — exit 0, `80 tests in 3 files: 22 passed as recorded, 0 skipped as recorded, 58 unsupported, 0 differ, 0 in rejected files`.

The resumed base at `89732909` passed the stock sweep through `native-slot.sh` and both fixture wrappers with `python3 -I scripts/zxsh-parity.py --sweep --candidate "$PWD/.work/tmp/final-build/bin/zxsh" --reference "$R"`. Exit 0. The decisive line reported `1569 XSH files`, `0 divergent, 0 invalid, 6 unmeasured`. Interim `build-slot.sh ./zig build check lint -j2` passed. Final app tests, check and lint, sweep, and the ReleaseSafe native inventory remain pending. I did not push the resumed commits.

### Pinned Rust findings

- BPOZ-188 still reproduces `compact.indexed-build` with `ground producer operand has no checked contract`. zxsh prints `after`. The observed trigger involves direct interpolation of a reassigned local `Str` or `Path` inside `try`. The full trigger remains unresolved.

  ```xsh
  let result: Result[Str] = try {
    var value = "before"
    if true { value = "after" }
    f"{value}"
  }
  print ${result ?? "error"}
  ```

- For BPOZ-272, `let _ = hash.verify_file(md5: p"absent", sha1: "abc")` reaches `compact.indexed-build` with `top_level_boundary_blocker` in Rust. zxsh refuses the checksum-labeled path during checking.
- For BPOZ-191, Rust exits 3 with `generic callable has no checked invocation instance` when an inferred `pure identity(value) { value }` is stored in a record, erased through `Any`, recovered with `.require(Pure)`, and invoked with `.call(7)`. zxsh refuses the handle during preparation.

ACCEPTANCE: not met