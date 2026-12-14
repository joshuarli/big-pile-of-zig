Both tickets are complete and pushed to `origin/bake/bake-sol-med` at `64ab5c29`. The worktree is clean.

- **BPOZ-184 · `771116dc`** — A private `[error]` proc can infer its result from a typed `Err` branch and a successful value branch in either order. The inferred result retains the error family. Paired coverage includes direct and explicit returns, faceted errors, and nested Results.
- **BPOZ-193 · `64ab5c29`** — An optional list annotation supplies the element type to an empty list in either `if let` arm. Paired coverage also confirms the original `Bytes?` case, scalar optionals, `if` and `match` arms, and the diagnostic for an incompatible payload.

| Proof command | Exit | Decisive output |
|---|---:|---|
| `./zig build zxsh-build -j2 --prefix .work/tmp/verified --summary all` | 0 | `16/16 steps succeeded` |
| `zsh .work/tmp/verify-paired.zsh` | 0 | `10 of 10 case(s) matched; 0 differ, 0 invalid` with `--diagnostics exact` |
| `zsh .work/tmp/verify-native.zsh .work/tmp/verified/bin/zxsht` | 0 | `815 tests in 33 files: 34 passed as recorded, 5 skipped as recorded, 776 unsupported, 0 differ, 0 in rejected files, 0 missing, 0 extra, 0 spurious` |
| `(cd apps/zxsh && ../../zig build test -j2 --summary all)` | 0 | `546/548 tests passed (2 skipped)` |
| `./zig build check lint -j2 --summary all` | 0 | `35/35 steps succeeded`, `lint success`, `check success`, `zxsh-cross success` |
| `standards select --base d260fb91` | 0 | Zig and error-model standards reviewed |

All 815 scoped native verdicts matched the base, with zero ratchet losses. The sweep and whole native inventory were skipped as requested.

**Remaining corpus gaps.** `dev/source_metrics.xsh` still hits inferred storage and pipeline refusals at lines 212, 307, and 590 (BPOZ-289 and BPOZ-286). `tests/xsh/private-proc-returns.xsh` retains its inference, try-block, and checker gaps (BPOZ-289 and BPOZ-287). The checksum applets retain the record-field refusal and Result assignment mismatch in `core/lib/checksums.xsh` at lines 441 and 541 (BPOZ-288 and BPOZ-289). No Rust defects were observed.

Initial parity invocations used the stock runner’s primary-checkout scratch directory. I stopped the active run and redirected subsequent staging into the lane. A shared Zig cache lock also stalled the builds, and the final commands completed with a lane-local global cache.

ACCEPTANCE: met