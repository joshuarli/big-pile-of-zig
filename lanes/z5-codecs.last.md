**BPOZ-298 is complete on `campaign/z5-codecs`**, pushed through `0797e733`. The targeted frontier shows no remaining refusals for the ticket’s calls. TODO, pins, inventory, and ratchet files were left for the integrator.

| Commit | Change |
|---|---|
| `d8207c80` | Added bounded output transfer for codec writers. |
| `bcd0c022` | Shared XSH row decoding with `libs/csv`. |
| `2570f12c` | Implemented `codec.decode_all`, `codec.decode_all_bytes`, and `codec.read_all`. Enforced and paired-tested YAML sequence limits of 1,000,000 items and 128 MiB of output. |
| `e377f49e` | Implemented `template.render` with the pinned XSH template module and the language constructs it uses. |
| `5f24080f` | Implemented `json.write_lines`. Verified the existing JSON calls and CSV, INI, MIME, shlex, diff, and patch behavior. |
| `0797e733` | Fixed a regression found in the first full run. Collection type patterns now preserve enum key domains while retaining Rust’s record-to-map behavior. |

The previously integrated slices were `cb7fa499` for YAML, `f32c9958` for TOML, `6a7b8918` for ELF, and `d4508d25` for YAML sequence encoding. Remaining consumer gaps are under other labels. `codec-typed.xsh` still needs generic and validated schemas, `config-codecs.xsh` needs inferred equality, `json.xsh` needs `test.run_xsht_trace`, inferred returns, pipelines, and method support, and the core diff and patch files still hit inference, method, or `if let` gaps. No pinned Rust defects were found.

### Proof

Commands ran from the lane worktree with `B="$PWD/.work/tmp/collection-final/bin"`, `A="$PWD/.work/tmp/final-build/bin"` for base `d4508d25`, `R=/Users/josh/.xsh-z2-2c92eebef/target/aarch64-apple-darwin/verification/xsh`, and `L=/Users/josh/repos/big-pile-of-zig/.work/lanes`.

| Command | Exit and decisive output |
|---|---|
| `"$L/build-slot.sh" ./zig build zxsh-build -Doptimize=ReleaseSafe -j2 --prefix .work/tmp/collection-final --summary all` | `0` · 16/16 steps succeeded |
| `sh .work/tmp/resumed-verify-focused.sh "$B"` | Exact diagnostics selection exited `0` · **33 of 33 cases matched, 0 differ, 0 invalid**. The 27-file `--native-only` command exited `1` on ratchet gains · **248 tests, 70 passed, 1 skipped, 177 unsupported, 0 differ, 0 rejected, 0 lost, 43 new**. |
| `(cd apps/zxsh && "$L/build-slot.sh" ../../zig build test -j2 --summary all)` | `0` · 546/548 tests passed, 2 skipped |
| `"$L/build-slot.sh" ./zig build check lint -j2 --summary all` | `0` · 35/35 steps succeeded |
| `"$L/native-slot.sh" scripts/zxsh-ssh-fixture.sh exec scripts/zxsh-h2-fixture.sh exec python3 -I scripts/zxsh-parity.py --candidate "$A/zxsh" --reference "$R" --sweep` | `0` · **1,569 files, 315 executed and matched, 93 matched rejections, 749 native scripts matched, 406 unsupported, 0 divergent, 0 invalid, 6 unmeasured** |
| `"$L/native-slot.sh" scripts/zxsh-ssh-fixture.sh exec scripts/zxsh-h2-fixture.sh exec python3 -u -I scripts/zxsh-parity.py --reference "$R" --candidate "$B/zxsh" --sweep` | `0` · **1,569 files, 319 executed and matched, 93 matched rejections, 754 native scripts matched, 397 unsupported, 0 divergent, 0 invalid, 6 unmeasured** |
| `"$L/native-slot.sh" scripts/zxsh-ssh-fixture.sh exec scripts/zxsh-h2-fixture.sh exec python3 -u -I scripts/zxsh-parity.py --reference "$R" --native "$B/zxsht"` | `1` · **15,877 tests in 1,072 files, 6,754 passed, 596 skipped, 8,526 unsupported, 1 differ, 0 rejected, 0 missing, 0 extra, 0 spurious**. No run stop. |

The sole full-inventory difference was `test_tee_nopipe_mode_stops_when_stdout_and_file_fifo_readers_are_gone`. The scoped command `python3 -u -I scripts/zxsh-parity.py --reference "$R" --native "$A/zxsht" --native-only core/tests/test-tee.xsh` reproduced the same FIFO timeout and `Interrupted system call` on the unchanged base, exiting `1` with one difference. The same command with `"$B/zxsht"` exited `0`, with 12 passed, 4 skipped, and zero differences. Applying the integrator’s host-load exception gives **44 gains and zero losses** against the lane’s 7,307-ID baseline.

Against `72ff3076` and its 7,371-ID ratchet, that comparison gives **40 gains and 60 absent IDs**. All 60 were already unsupported on the lane base, across `test-gnu-join.xsh` (1), `test-join.xsh` (9), `test-uu-join.xsh` (42), and `match-else.xsh` (8).

ACCEPTANCE: met