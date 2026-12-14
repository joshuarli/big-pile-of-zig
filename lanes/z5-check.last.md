I committed eight fixes on `campaign/z5-check` at `bc1f3e38`. The worktree is clean. The branch remains unpushed because the full native gate failed.

### Tickets

| Ticket | Status | Changes |
|---|---|---|
| BPOZ-287 | Partial | `7a9bf45d` checks bare record returns against the `Result` success type, and `bc1f3e38` preserves inference for optional fields in those records. `d1cc331e` joins null and value branches in `if let`. `f7e14d2c` supplies the declared enum type to conditional return branches. `99c7b83d` parses `else if` after a scalar pattern condition. `508db5be` infers `List[Path]` for environment overlays. `e0806579` checks grouping on named-method receivers in postfix context. |
| BPOZ-235 | Partial | `613e2a17` fixes item 2, inferring a proc’s result when one `if` branch returns a value and the other calls `fail`. Items 1, 3–5, and 7–10 remain open. |
| BPOZ-263 | Open | No commits. The nested empty-list and module-member probes exposed the Rust behavior below. |

Direct corpus checks cleared the `check.type-mismatch` errors in `core/lib/perm.xsh` and `core/lib/dhcp_machine.xsh`, the `check.inferred-variant` errors in `core/lib/btop_graph.xsh`, and the `check.local-inference` error in `tests/xsh/stdlib/env_path_list.xsh`. In `core/tests/test-dhcp-client.xsh`, `parse.module-load` fell from 10 diagnostics to 5.

Remaining BPOZ-287 work includes type mismatches in the `btop_model.xsh` dependency graph, optional-field narrowing in `btop_sensors.xsh`, and constructor patterns and local inference in `dhcp_net.xsh`. Several `check.unresolved-name` and `parse.expected-token` diagnostics follow unsupported match patterns, inferred signatures, codecs, or Linux modules owned by BPOZ-288, BPOZ-289, BPOZ-298, and BPOZ-300. No ticket was closed.

### Verification

Commands ran from the lane root against Rust XSH `2c92eebef`. An early parity invocation staged temporary files in the primary checkout through the runner’s default. I moved subsequent staging into the lane using `.work/tmp/z5-parity-local.py`, which calls the tracked runner.

| Command | Exit | Decisive output |
|---|---:|---|
| `./zig build zxsh-build -Doptimize=ReleaseSafe -j4 --prefix .work/tmp/base` | 0 | Base ReleaseSafe binaries built. |
| `./zig build zxsh-build -Doptimize=ReleaseSafe -j2 --prefix .work/tmp/final` | 0 | Final ReleaseSafe binaries built. |
| `zsh .work/tmp/z5-qualification selection` | 0 | `12 of 12 case(s) matched; 0 differ, 0 invalid` with `--diagnostics exact`. All 12 reproduced a difference before their respective fixes. |
| `zsh .work/tmp/z5-qualification native-only` | 0 | `487 tests in 43 files: 144 passed as recorded, 13 skipped as recorded, 330 unsupported, 0 differ, 0 in rejected files, 0 missing, 0 extra, 0 spurious`. Same counts on the base. |
| `(cd apps/zxsh && ../../zig build test -j2 --summary all)` | 0 | `17/17 steps succeeded; 546/548 tests passed (2 skipped)`. |
| `./zig build check lint -j2 --summary all` | 0 | `check: static gate passed`. `35/35 steps succeeded`. |
| `python3 -I .work/tmp/z5-parity-local.py --reference "$REFERENCE" --candidate .work/tmp/base/bin/zxsh --sweep` and `zsh .work/tmp/z5-qualification sweep` | 0 each | Both swept 1,569 files with `0 divergent, 0 invalid, 6 unmeasured`. The per-file verdict comparison also exited 0. |
| `zsh .work/tmp/z5-qualification native` with both fixtures | 143 | `core/tests/test-gnu-dd.xsh::test_gnu_dd_bytes_log: differ`. I stopped the replay while it was timing the Rust `od` suite after a candidate watchdog. The runner printed `interrupted; no result recorded`, so there is no full inventory summary. |

The scoped rerun `python3 -I .work/tmp/z5-parity-local.py --reference "$REFERENCE" --native ".work/tmp/$variant/bin/zxsht" --native-only core/tests/test-gnu-du.xsh --native-only core/tests/test-gnu-dd.xsh` exited 1 for both `variant=base` and `variant=final`. Both reported `37 tests in 2 files: 11 passed as recorded, 4 skipped as recorded, 21 unsupported, 1 differ, 0 in rejected files, 0 missing, 0 extra, 0 spurious`. The same `dd` subprocess exceeded its 20-second deadline on both binaries. The `du` path-length cleanup warning was nonfatal.

### Rust oracle defects

- `let values = [{a: []}]` followed by `assert values[0].a.len() == 0` exits 2 with `compact.indexed-build` and `ground method has no receiver contract`.
- The following exits 2 with `compact.indexed-build` and `ground producer value disagrees with its checked contract`. Passing the `Err(...)` expression inline exits 0.

  ```xsh
  proc forward(input: Result[Int]) -> Result[Int] {
    match input { Ok(value) => Ok(value), Err(failure) => Err(failure) }
  }
  let absent = Err(error.failure("missing"))
  let result = forward(absent)
  ```

- `let mode = sqlite.OpenMode.Create` exits 2 and emits the identical `check.module-member` diagnostic twice.

ACCEPTANCE: not met