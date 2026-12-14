## Done

Both tickets are complete and pushed to `origin/bake/bake-astra-low`. The worktree is clean.

| Ticket | Commit | Result |
|---|---|---|
| BPOZ-184 | `b5c98b0d` | Fixed the ordinary enum failure diagnostic. Verified existing typed error-family constructors and nested Result behavior. |
| BPOZ-193 | `f70f445f` | Added regression coverage for optional Bytes, Int, ordinary if and match arms. The base already accepted the reproduction. |

## Proof

All final commands exited **0**, using the requested lane cache and temporary directory.

```sh
ref=$HOME/.xsh-z2-2c92eebef/target/aarch64-apple-darwin/verification/xsh
bin=$TMPDIR/binroot/bin

./zig build --build-file apps/zxsh/build.zig -p "$TMPDIR/binroot"

python3 -I scripts/zxsh-parity.py --reference "$ref" \
  --candidate "$bin/zxsh" \
  --case local/bpoz184/error-proc \
  --case local/bpoz193/optional-branches \
  --case local/bpoz184/enum-payload --diagnostics exact
```

`3 of 3 case(s) matched; 0 differ, 0 invalid`

The enum rejection previously exited 1 with a diagnostic difference.

```sh
python3 -I scripts/zxsh-parity.py --reference "$ref" \
  --native "$bin/zxsht" \
  --native-only dev/tests/test-source-metrics.xsh \
  --native-only dev/tests/test-ratchets.xsh \
  --native-only dev/tests/test-gates.xsh \
  --native-only core/tests/test-md5sum.xsh \
  --native-only core/tests/test-sha1sum.xsh \
  --native-only core/tests/test-sha224sum.xsh \
  --native-only core/tests/test-sha256sum.xsh \
  --native-only core/tests/test-sha384sum.xsh \
  --native-only core/tests/test-sha512sum.xsh
```

`202 tests in 9 files: 0 passed as recorded, 1 skipped as recorded, 201 unsupported, 0 differ, 0 in rejected files, 0 missing, 0 extra, 0 spurious`

`ratchet: 7307 ids in the baseline, 0 lost, 0 new`

```sh
(cd apps/zxsh && ../../zig build test --summary all)
ZIG_GLOBAL_CACHE_DIR=$PWD/.work/global ./zig build check lint -j2 --summary all
standards select --base d260fb91
```

- App suite passed 546/548 tests, with two skips.
- Check and lint passed 35/35 steps. Two earlier attempts exited 1 after I terminated stalled x86-64 cross-compilers. The private global cache resolved the stall.
- Reviewed both selected standards, `error-model` and `zig`.

## Remaining scope

The native files retain unrelated baseline refusals involving inferred stores, pipelines, schema arguments, module loading, match forms and record fields. Neither ticket has remaining reproduction failures.

No Rust defects found. Sweep and whole-native inventory were explicitly waived for this lane. TODO and ratchet files remain untouched.

ACCEPTANCE: met