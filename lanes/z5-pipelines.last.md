Pushed `campaign/z5-pipelines` at `6e76b963`. The final ReleaseSafe inventory completed with **0 differences, 0 rejected tests, and 50 new matching IDs** against the lane base. The base and final sweeps each found **0 divergent files**.

- **BPOZ-286 remains partial.** `bd104d80` and `6e76b963` added variable-record `batch` spreads, `|> map -.`, stream `drop`, list and stream `last()`, multi-worker `par-map` on authored streams, and finite record spreads for stage options. Mixed spreads, `take` before `par-map`, bare `table.print`, and stage-option migration tooling still leave five tests unsupported across `stage-list-stream-parity.xsh` and `stream-options.xsh`.
- **BPOZ-290’s two refusal forms are implemented.** `bd104d80` added Rust-compatible diagnostics for dropped Results and short-circuit evaluation for `and` and `or` assertions. `54968346` also cleared the 26 NVMe rejections, the 12 DHCP differences, and the reachable checker and lint differences. DHCP still reaches the existing `env(...)` refusal, NVMe reaches unsupported Linux APIs, and some lint files still require unsupported `xsht` rewrites. Formal closure awaits the integrated frontier.

The lane retains all 7,307 IDs from `d260fb91`. Compared with `main` at `72ff3076`, all 69 absent IDs came from batch 1 across seven files. Focused runs on both the lane base and final build confirmed identical outcomes for those IDs. Five apparent gains against `main` are the old `getty` and `hwclock` entries that batch 1 removed. Integration will also encounter an overlapping scalar `else if` parser edit in `99c7b83d`.

### Proof

Commands ran from the lane worktree with `TMPDIR="$PWD/.work/tmp"` and `ZIG_LOCAL_CACHE_DIR="$PWD/.work/zig-cache"`. `build_slot` and `native_slot` refer to the shared wrappers under `/Users/josh/repos/big-pile-of-zig/.work/lanes/`. `ref` is the pinned Rust `xsh` binary.

| Command | Exit | Decisive output |
|---|---:|---|
| `"$build_slot" ./zig build zxsh-build -Doptimize=ReleaseSafe --prefix "$TMPDIR/verified" --summary all` | 0 | `16/16 steps succeeded` |
| `sh .work/tmp/z5-pipelines-proof.sh pairs` | 0 | `66 of 66 case(s) matched; 0 differ, 0 invalid` with `--diagnostics exact` |
| `sh .work/tmp/z5-pipelines-proof.sh focused` | 1 | `1277 tests in 98 files: 144 passed as recorded, 2 skipped as recorded, 1131 unsupported, 0 differ, 0 in rejected files`; 50 gains |
| `(cd apps/zxsh && "$build_slot" ../../zig build test --summary all)` | 0 | `17/17 steps succeeded`; 546 passed, 2 skipped |
| `"$build_slot" ./zig build check lint --summary all` | 0 | `35/35 steps succeeded` |
| `"$native_slot" scripts/zxsh-ssh-fixture.sh exec scripts/zxsh-h2-fixture.sh exec python3 -u -I scripts/zxsh-parity.py --native "$TMPDIR/verified/bin/zxsht" --reference "$ref"` | 1 | `15877 tests in 1072 files: 6760 passed as recorded, 597 skipped as recorded, 8520 unsupported, 0 differ, 0 in rejected files, 0 missing, 0 extra, 0 spurious`; 0 lost, 50 new |
| `"$native_slot" scripts/zxsh-ssh-fixture.sh exec scripts/zxsh-h2-fixture.sh exec python3 -u -I scripts/zxsh-parity.py --sweep --candidate "$TMPDIR/base/bin/zxsh" --reference "$ref"` | 0 | `1569 XSH files`; `0 divergent, 0 invalid, 6 unmeasured` |
| `"$native_slot" scripts/zxsh-ssh-fixture.sh exec scripts/zxsh-h2-fixture.sh exec python3 -u -I scripts/zxsh-parity.py --sweep --candidate "$TMPDIR/verified/bin/zxsh" --reference "$ref"` | 0 | `1569 XSH files`; `0 divergent, 0 invalid, 6 unmeasured` |

GNU `od` matched on the runner’s scaled retry. The full inventory needed no timeout exceptions. No Rust oracle defects were confirmed.

ACCEPTANCE: met