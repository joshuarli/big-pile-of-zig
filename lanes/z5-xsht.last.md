The lane is committed locally on `campaign/z5-xsht` at `323c68b7`. All **5,099** cases in the whole paired selection matched, and all **85** lane-authored cases matched with exact diagnostics. The sweep and native inventory gates failed.

### Ticket status

| Ticket | Delivered | Remaining |
|---|---|---|
| **BPOZ-291 · partial** | Help, grammar, highlighting, listing, formatting, grep, literal-command AST output, runtime trace, `test.run_xsht_trace`, and `test.run_xsh` with `xsh_args:`. Commits `32fa8802`, `761f2fbb`, `12dfea09`, `b3368031`, `bb60c474`, `e8b2302c`, `665afdd4`, `323c68b7`. | General AST output, broader grep and formatting, and trace events for function calls, parallel jobs, modules, and typed errors. I replaced the uncommitted mixed-expression AST case with two successful cases for the supported output. `display-strings.xsh` and `formatter-layout.xsh` still have four formatting differences. |
| **BPOZ-302 · partial** | Directory and project discovery, configured annotation of signatures and imported values, limited `--compare-with` and `--candidate-root` reports, `lint.prefer-const`, and whole-file formatting after supported unscoped fixes. Commits `32fa8802`, `04875e78`, `28c2ac39`, `e8b2302c`. | General qualification comparisons, broader annotations and lint rules, and compatibility-vocabulary migrations. |
| **BPOZ-303 · complete** | Ported and installed all 17 `xsh-test-helper` modes beside zxsh in `14610f66`. All 19 helper pairs matched. The unchanged `core/tests/test-uu-dd-2.xsh` recorded 60 passes and eight expected skips. | Integrator closeout. |

### Qualification

Commands ran from the lane with `C="$PWD/.work/continued-release-complete/bin"`. The [qualification wrapper](/Users/josh/repos/big-pile-of-zig/.work/wt/z5-xsht/.work/tmp/foreground-qualify.sh) records the exact runner arguments, fixture wrappers, and slot commands. I reran the proofs in the foreground after finding that my initial background launcher caused the signal tests to inherit ignored SIGINT.

| Command | Exit | Decisive result |
|---|---:|---|
| `build-slot.sh ./zig build zxsh-build -Doptimize=ReleaseSafe -j2 --prefix "${C%/bin}" --summary all` | 0 | 18/18 steps succeeded |
| `sh .work/tmp/foreground-qualify.sh exact "$C/zxsh"` | 0 | **85 of 85 matched, 0 differ, 0 invalid** |
| `sh .work/tmp/foreground-qualify.sh selection "$C/zxsh"` | 0 | **5,099 of 5,099 matched, 0 differ, 0 invalid** |
| `sh .work/tmp/complete-qualify.sh app` | 0 | 546 passed, 2 skipped |
| `sh .work/tmp/complete-qualify.sh root` | 0 | `./zig build check lint` passed 37/37 steps |
| `sh .work/tmp/complete-qualify.sh focused "$C/zxsh"` | 1 | 779 tests in 39 files. 238 passed, 37 skipped, 412 unsupported, 21 differed, and 71 were in rejected files. |
| `sh .work/tmp/foreground-qualify.sh sweep "$PWD/.work/pinned-base/bin/zxsh"` | 0 | Base `d260fb91`: 1,569 files, **0 divergent**, 0 invalid, 6 unmeasured. |
| `sh .work/tmp/foreground-qualify.sh sweep "$C/zxsh"` | 1 | Final: 1,569 files, **2 divergent**, 0 invalid, 6 unmeasured. Eighteen files moved from unsupported to matched. |
| `sh .work/tmp/foreground-qualify.sh native "$C/zxsh"` | 1 | **15,877 tests in 1,072 files**. 6,853 passed, 624 skipped, 8,304 unsupported, 25 differed, and 71 were in rejected files. Zero missing, extra, or spurious. The run finished. |
| `sh .work/tmp/continued-native.sh "$C/zxsht" --native-only core/tests/test-gnu-od.xsh` | 0 | 7/7 matched on the scaled retry. Slowness reproduced in the isolated Rust run. |

The full native run gained **170** IDs and lost **zero** against the lane’s 7,307-ID baseline. The 69 absent IDs from `72ff3076` are exactly the batch-one additions that postdate this branch’s base. The two sweep divergences and both native file rejections are `check.type-mismatch` errors in `tests/xsh/dynamic-boundaries.xsh` and `tests/xsh/retry.xsh`, under BPOZ-287. The remaining native differences cover formatter layout, compatibility migrations, process operand order, stage error attribution, typed causes, btop options, and lifecycle cleanup.

**Rust defect reproduced:** At `2c92eebef`, write `run /bin/sleep 0.05 ?` to a script and run `xsht trace SCRIPT`. The text table labels hot-command totals as milliseconds while printing microsecond values. `xsht trace --trace-format jsonl SCRIPT` exposes the unit as `total_us`. Zig preserves the text heading for parity.

ACCEPTANCE: not met