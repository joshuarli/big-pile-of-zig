Two commits are local on the clean `campaign/z5-types` branch. Both tickets remain open. The lane gained 60 native matches and added no sweep divergences. All eight native losses reproduced on the base build.

- **BPOZ-288 — `e2bf830e`** adds guarded list arms, nested `Ok` and `Err` captures, rest bindings, literal record arms, and record `is` tests. The gains came from `match-else.xsh` and the three join suites.
- **BPOZ-289 — `ad23659d`** gives `Str as UInt` its checked `UInt` type, infers `.require()` schemas from annotated `Result[T]` bindings, accepts explicit scalar unions in `.require()`, and handles value conditionals whose branches both exit.

### Verification

The parity wrapper changed only the runner’s scratch location to keep writes inside the lane. Both full runs used `native-slot.sh`. The full native run used the SSH and HTTP/2 fixtures.

| Command | Exit | Result |
|---|---:|---|
| `.work/tmp/lane-verify.sh selection .work/tmp/final2` | 0 | `13 of 13 case(s) matched; 0 differ, 0 invalid` |
| `(cd apps/zxsh && ../../zig build test -j2 --summary all)` | 0 | `17/17 steps succeeded; 546/548 tests passed (2 skipped)` |
| `ZIG_GLOBAL_CACHE_DIR="$PWD/.work/zig-global" ./zig build check lint -j2 --summary all` | 0 | `35/35 steps succeeded`. The isolated cache cleared a shared-cache lock wait. |
| `.work/tmp/lane-verify.sh sweep .work/tmp/base` | 0 | 1,569 files, 0 divergent, 0 invalid, 6 unmeasured. 161 of 387 core checks matched. |
| `.work/tmp/lane-verify.sh sweep .work/tmp/final2` | 0 | 1,569 files, 0 divergent, 0 invalid, 6 unmeasured. 162 of 387 core checks matched. |
| `.work/tmp/final-proof.sh .work/tmp/final2` | 1 | Targeted native run gained 60 IDs with zero losses. The full inventory completed with the result below. |

```text
15877 tests in 1072 files: 6764 passed as recorded, 595 skipped as recorded, 8510 unsupported, 1 differ, 7 in rejected files, 0 missing, 0 extra, 0 spurious
zxsh-parity: ratchet: 7307 ids in the baseline, 8 lost, 60 new
```

The single-file reruns used `.work/tmp/lane-verify.sh targeted .work/tmp/<build> --native-only core/tests/<file>.xsh`, with `base` and `final2`. All four exited 1. `test-gnu-dd.xsh` reproduced the same 20-second process timeout at lines 211–212 on both builds. `test-gnu-od.xsh` hit the 120-second candidate watchdog and the 900-second Rust watchdog on both builds.

### Remaining work

- **BPOZ-288** still includes qualified constructor and facet patterns in `pattern-tests.xsh`, nominal union forms in `nominal-types.xsh`, validated casts in `bounded-types.xsh`, constants in `typed-map-keys.xsh`, record constructor forms, the remaining `FsRoot` methods, `Path.write_lines`, and stream `if let` forms.
- **BPOZ-289** still includes implicit fallible Unit returns in `test-mktemp.xsh`, dynamic module signatures, open nullable arguments and stores, rest and recursive inference, the remaining inferred returns in the `yes`, `tail`, `stat`, and checksum files, and `require_exact` and `require_stripped` in `record-exactness.xsh`.

Pinned Rust XSH reports `err[compact.indexed-build]` with `ground expression pattern has no binding projection` for this documented record pattern:

```xsh
nominal type P = {id: Str, version: Str}
pure pick(p: P) -> Str { match p { {id: "a", version} => version, else => "no" } }
print ${pick(P(id: "a", version: "1"))}
```

ACCEPTANCE: not met