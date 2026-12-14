Both ticket reproductions already passed at the assigned base. I added regression coverage and pushed two commits to `origin/bake/bake-terra-high`:

- **BPOZ-184:** `1cd4f439` covers typed error constructors, an error family, and a nested `Result`.
- **BPOZ-193:** `b9f9a42e` covers optional `Bytes` through `if let`, plus ordinary `if` and `match` variants.

Both tickets are fully covered by these cases; no checker implementation change was needed. No Rust defects were found in the tested variants.

Proof, with exit code **0** for each:

```sh
python3 -I scripts/zxsh-parity.py --candidate .work/tmp/zxsh-build/bin/zxsh \
  --reference /Users/josh/.xsh-z2-2c92eebef/target/aarch64-apple-darwin/verification/xsh \
  --reference-provenance .work/tmp/reference.json \
  --case local/bpoz184-typed-error-proc \
  --case local/bpoz193-optional-branch --diagnostics exact
# 2 of 2 case(s) matched; 0 differ, 0 invalid
# Runner classified the receipt as exploratory because the checkout was changed.

(cd apps/zxsh && ZIG_LOCAL_CACHE_DIR="$PWD/../../.work/zig-cache" \
  ZIG_GLOBAL_CACHE_DIR="$PWD/../../.work/zig-global" \
  TMPDIR="$PWD/../../.work/tmp" ../../zig build test --summary all -j2)
# 546/548 tests passed; 2 skipped

ZIG_LOCAL_CACHE_DIR="$PWD/.work/zig-cache" \
  ZIG_GLOBAL_CACHE_DIR="$PWD/.work/zig-global" \
  TMPDIR="$PWD/.work/tmp" ./zig build check lint -j2 --summary all
# 35/35 steps succeeded

standards select --base d260fb91
# No standards selected
```

No native file outcome changes because these commits add cases only. The native inventory and sweep were omitted as directed, so there are no native or sweep summary lines. Shared-host contention made the cold builds unusually slow.

**Goal:** Cover BPOZ-184 and BPOZ-193 against the pinned oracle.  
**Done:** Both cases match, checks pass, and the two commits are pushed.  
**Next:** Integrator can integrate the branch and close the tickets.  
**Needs you:** Nothing.

ACCEPTANCE: met