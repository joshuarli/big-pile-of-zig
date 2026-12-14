**BPOZ-308 is complete.** Both commits are pushed to `origin/campaign/z5-defects`. The worktree is clean.

## Tickets

| Ticket | Commit | Result |
|---|---|---|
| BPOZ-308 | `5a49c35d` | Closed. Statement `?` after shorthand method calls now matches Rust for `print` and `run`, including diagnostics, effects and failure spans. Seven paired cases added. |
| BPOZ-311 | `98cba685` | Open. Frontier evidence retains failing test IDs and output. The intermittent `core/tests/test-cat.xsh::test_cat_keeps_carriage_returns_unless_shown` remains unresolved, as instructed. |
| BPOZ-310 | — | Deferred. Uncommitted changes removed. |

## Verification

Commands ran from the lane worktree with these settings.

```sh
export TMPDIR="$PWD/.work/tmp"
export ZIG_LOCAL_CACHE_DIR="$PWD/.work/zig-cache"
export ZIG_GLOBAL_CACHE_DIR="$PWD/.work/zig-global-cache"
R=/Users/josh/.xsh-z2-2c92eebef/target/aarch64-apple-darwin/verification/xsh
S=/Users/josh/repos/big-pile-of-zig/.work/lanes/native-slot.sh
```

**ReleaseSafe builds** — both succeeded.

```sh
./zig build zxsh-build -Doptimize=ReleaseSafe -j2 --prefix "$PWD/.work/tmp/base"
./zig build zxsh-build -Doptimize=ReleaseSafe -j2 --prefix .work/tmp/final
```

**Paired selection** — exit 0.

```sh
python3 -I scripts/zxsh-parity.py --reference "$R" --diagnostics exact \
  --case local/bpoz308/print --case local/bpoz308/run \
  --case local/bpoz308/extra --case local/bpoz308/run-ok \
  --case local/bpoz308/print-str --case local/bpoz308/effect \
  --case local/bpoz308/run-fail --candidate .work/tmp/final/bin/zxsh
```

```text
7 of 7 case(s) matched; 0 differ, 0 invalid
```

**App tests, lint and runner controls** — all exit 0.

```sh
(cd apps/zxsh && ../../zig build test -j2 --summary all)
./zig build check lint -j2
python3 -I scripts/zxsh-parity.py --self-test --reference "$R"
```

- App tests: 17/17 steps succeeded, 546/548 tests passed, two skipped.
- Runner: all 163 controls produced their expected verdicts.
- Check and lint passed.

**Affected native files** — exit 1 from two ratchet gains, zero losses.

```sh
python3 -I scripts/zxsh-parity.py --reference "$R" \
  --native .work/tmp/final/bin/zxsht \
  --native-only tests/xsh/builtin-templates.xsh \
  --native-only tests/xsh/ceremonial-propagation.xsh \
  --native-only tests/xsh/statement-propagation.xsh \
  --native-only tests/xsh/command-continuation.xsh \
  --native-only tests/xsh/effects.xsh
```

55 tests across five files, 37 passed, 18 unsupported, zero differences or rejections.

**Base and final sweeps** — both exit 0.

```sh
"$S" python3 -I scripts/zxsh-parity.py --reference "$R" --sweep --candidate .work/tmp/base/bin/zxsh
"$S" python3 -I scripts/zxsh-parity.py --reference "$R" --sweep --candidate .work/tmp/final/bin/zxsh
```

| Sweep of 1,569 XSH files | Base | Final |
|---|---:|---:|
| Executed and matched | 315 | 318 |
| Rejected as reference | 93 | 93 |
| Native files matched as scripts | 748 | 748 |
| Unsupported | 407 | 404 |
| Divergent | 0 | 0 |
| Invalid | 0 | 0 |
| Unmeasured | 6 | 6 |

Both sweeps checked 161 of 387 core commands and libraries, with 226 unsupported.

**Full native inventory** — exit 1 solely from three ratchet gains.

```sh
"$S" scripts/zxsh-ssh-fixture.sh exec scripts/zxsh-h2-fixture.sh exec \
  python3 -I scripts/zxsh-parity.py --reference "$R" \
  --native .work/tmp/final/bin/zxsht
```

```text
15877 tests in 1072 files: 6715 passed as recorded, 595 skipped as recorded, 8567 unsupported, 0 differ, 0 in rejected files, 0 missing, 0 extra, 0 spurious
ratchet: 7307 ids in the baseline, 0 lost, 3 new
```

Final receipt `20261213T024122Z-native-97973`. No run stop. An earlier `test_uu_stat_date` discrepancy passed in isolation and on the final full rerun.

The three gains for the integrator are:

- `tests/xsh/ceremonial-propagation.xsh::test_a_plain_run_statement_fails_the_same_with_and_without_propagation`
- `tests/xsh/command-continuation.xsh::test_backslash_continues_command_arguments`
- `tests/xsh/without.xsh::test_without_rejects_a_host_operation_in_the_region`

No Rust defects identified. TODO, ratchets, pins and inventories remain unchanged. The parity runner used its built-in shared temporary staging directory; source changes stayed within the lane.

**ACCEPTANCE: met**