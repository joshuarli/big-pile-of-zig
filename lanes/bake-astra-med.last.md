**Both tickets are complete.** Pushed `bake/bake-astra-med` at `9f0444f0`. The worktree is clean.

| Ticket | Commit | Result |
|---|---|---|
| BPOZ-184 | `e9c66dfd` | Four paired cases covering nominal failures, error families, nested Results and wrong-family rejection. |
| BPOZ-193 | `9f0444f0` | Six paired cases covering optional Bytes, both branch orders, Int, ordinary if, match and nonoptional rejection. |

Both reported bugs were already fixed on the supplied base by `6e459f04` and `bcb1459f`. The new regression cases passed without compiler changes.

### Verification

All final commands exited **0**.

```sh
export ZIG_LOCAL_CACHE_DIR="$PWD/.work/zig-cache"
export TMPDIR="$PWD/.work/tmp"
ref=/Users/josh/.xsh-z2-2c92eebef/target/aarch64-apple-darwin/verification
bin=.work/tmp/zxsh-build/bin
dir=apps/zxsh/parity

./zig build zxsh-build --prefix .work/tmp/zxsh-build

args=()
for file in $dir/cases/bpoz{184,193}/*.xsh; do
  name=${file#$dir/cases/}
  args+=(--case local/${name%.xsh})
done
python3 -I scripts/zxsh-parity.py --reference "$ref/xsh" \
  --candidate "$bin/zxsh" --diagnostics exact "${args[@]}"

native_args=()
for f in dev/tests/test-{source-metrics,gates,ratchets}.xsh \
  core/tests/test-{b2,md5,sha1,sha224,sha256,sha384,sha512,ck}sum.xsh \
  core/tests/test-bb-{md5,sha1,sha256,sha512}sum.xsh \
  core/tests/test-uu-{b2,md5,sha1,sha224,sha256,sha384,sha512}sum.xsh \
  core/tests/test-uu-cksum-{1,2,3,4,5}.xsh \
  core/tests/test-gnu-cksum.xsh; do
  native_args+=(--native-only "$f")
done
python3 -I scripts/zxsh-parity.py --reference "$ref/xsh" \
  --native "$bin/zxsht" "${native_args[@]}"

(cd apps/zxsh && ../../zig build test --summary all)
ZIG_GLOBAL_CACHE_DIR="$PWD/.work/zig-global-cache" ./zig build check lint
standards select --base d260fb91
git diff --check d260fb91
```

Decisive output:

```text
zxsh-parity: 10 of 10 case(s) matched; 0 differ, 0 invalid
733 tests in 28 files: 3 passed as recorded, 5 skipped as recorded, 725 unsupported, 0 differ, 0 in rejected files, 0 missing, 0 extra, 0 spurious
zxsh-parity: ratchet: 7307 ids in the baseline, 0 lost, 0 new
Build Summary: 17/17 steps succeeded; 546/548 tests passed (2 skipped)
```

The initial shared-cache `check lint` invocation was stopped after waiting over seven minutes (exit 143). The isolated retry passed. Standards selection returned no applicable standards. Sweep and whole inventory were omitted per the bounded brief.

### Remaining unrelated refusals

Direct `zxsht check` returned 2 on both original files, with neither ticket's diagnostic present.

- `dev/source_metrics.xsh:212` — inferred var store (BPOZ-289), and lines 307 and 590 — pipeline operator (BPOZ-286).
- `core/lib/checksums.xsh:441` — record field type (BPOZ-288), and line 541 — `Result[Digest, Error]` versus `Result[Unit, Error]` (BPOZ-287).

No Rust defects found. No TODO or ratchet edits. The required parity runner automatically staged disposable run directories under the primary checkout’s `.work/tmp` and cleaned them on exit.

ACCEPTANCE: met