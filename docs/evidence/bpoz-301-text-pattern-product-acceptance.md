# BPOZ-301 text pattern product acceptance (inert)

This is a source-bound addition to the coordinator's next shared product graph, not an independent workflow, release, or promotion. The b149 graph at `39c5d2fd75b7c6c51fde602c38d1180185b3c82f` uses `.github/workflows/zxsh-shared-focused-proof.yml` blob `83b9e91563cd4592f792c4c6ab57e736c558e23b`, `.github/proof/shared-focus/selection.json` blob `8fa0581124e36e8276c458414d69b61dc06b324c` and `prepare.sh` blob `6bf01a328c131ce5b9208c432dae13c4a69a6cc9`. Retain their product identity, source-before/after checks, immutable actual artifacts and work/fixture owner guards.

## Source and immutable inputs

- Text source `6787732fced727c883b889e1a6ace2e22cb9ef80` tree `1209810ca8289311929542593c609182dc433d04`: the b7b410a6 parser/checker/lowerer/evaluator/tooling tranche plus narrow rejected duplicate-hole diagnostic recovery, only check.zig/tests.zig changed in the successor. Exact staged source passes pinned Zig syntax checks, not full app compilation or native qualification.
- Base b7b410a6 integration receipt e3b3f2a171ed10736c9e4dc2e93f16d6711ac7d7: 6/6 actual standalone static musl matcher+wire tests, 141 frozen rows. Those timings and pass results bind the leaf only.
- Proof driver `scripts/proof/bpoz301-text-pattern-product-replay.xsh`, blob `2ce11e1b35736830e39f6fc25c84033ebb0502ad`; selection `.github/proof/shared-focus/text-pattern-selection.json`, blob `28897b8517657f990f1d473803cf0ac92402ba07`, SHA-256 `7f96d21f1aacaa4ad8857177c6fcd7e38bbd289021ccba5caec61367a6f8bdf3`, both exact readback at `8ba0acd067977b5776711c441d29f7b4b20906fc`.
- Reference revision `b29303014216eda9e3ec3625f37d1b89d9003c34`, existing independently authenticated Rust static verification trio: xsh `f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc`, xsht `31195b588f95abbe7d0a9678a82fcfe165e9e5ca032b5eac3f4054b7f39a0b6c`, xsh-test-helper `dae281e5b2e8028673de55191186ac8995d98ffb05a71364546f5fe786bc24c1`.
- Original native fixture `tests/xsh/string-patterns.xsh`, Git blob `7034c803828a29005ef4ed97af03de77f37f7a9c`, SHA-256 `b37a0db16e1f5c728a34019b3f01b1720f7f448df1a84c6e83a053cd9e825e43`. The b293 canonical inventory has exactly the 13 original IDs as passed; two historical native receipts independently recorded all 13 unsupported. Do not edit the original file, native inventory, pins, protected set, or paired selection to turn a failure green.

The exact eventual merged source/tree is not yet known. Coordinator must bind all integrated source blob hashes in the next graph and confirm the review-visible text hunks are retained, including the duplicate-recovery successor. The driver accepts only the graph's explicitly supplied exact candidate revision/tree/hash trio (clean checkout and revision banner independently checked). It does not authorize arbitrary builds, use a prior artifact, infer a text patch from ancestry, or fall back to reference as candidate.

## Shared graph changes after b149 settles

1. Append `text-pattern-selection.json.units` (15 unique items with group/source/name/compiled) to the existing named filter graph; exact declarations once, both new test imports once, inherited anonymous units and all existing filters unchanged. Reuse one shared build with pinned Zig 0.17.1, AMD64 Linux musl ReleaseSafe, native_tests=true, all three exact graph-made product binaries and shared test executable. Require compiler argv exact named-filter list, actual filter output names/ordinals and all test statuses (including verifier negative plan/type cases, allocation failure sweep, cache valid-checksum invalid/stale version, formatter and lint). These 15 are disjoint from b149's 63; future netfake/grep filters also need uniqueness checks. Do not run a second product build merely for text patterns.
2. Extend the existing focused paired invocation by exactly the eight `paired_ids` rows. These occur once in b149's 6,561-row selection (blob f4ea34aed0786063657e3522c9a5e2171b3c42b8); disjoint from the old 45 core/pattern/counted-preservation rows. Authenticate the unchanged eight source blobs in the combined candidate. Verify exact unique selected IDs, all match, zero differ/invalid/needs_environment, actual product/candidate source identity and raw invocation. Preserve every old row.
3. Run the new XSH replay on exactly that verified product trio in the already-admitted fixture under uid/gid 1000, empty effective capabilities, private non-symlink work area. Reuse the existing reference checkout and checksum-pinned products. There is **no build, provider access, package download, live device, broad host change, fallback, retry or release** in this driver. Normal fixture admission/ownership/cleanup remains the coordinator's existing graph responsibility.

### Example same-graph gate insertion (inert)

Use the existing `steps.verify.outcome == 'success'` condition. Example body below assumes the exact reviewed new candidate variables, existing fixture identity, and evidence directory from the b149 shared graph; not an independently executable workflow.

```bash
root=/srv/bpoz-q
evidence="$root/evidence"
checkout="$root/bpoz"
fixture=bpoz-linux-fixtures
bin="$checkout/zig-out/bin"
reference="$checkout/apps/zxsh/compat/inventory/linux-x86-64-musl/b29303014216eda9e3ec3625f37d1b89d9003c34/reference.json"
oracle="$checkout/.work/tmp/xsh-oracle/zxsh-reference-$(sha256sum "$reference" | cut -d' ' -f1)"
rust="$oracle/target/x86_64-unknown-linux-musl/verification"
fixture_id=$(cat "$evidence/fixture.id")
test "$(docker inspect --format '{{.Id}}' "$fixture")" = "$fixture_id"
# The enclosing prepare.sh fixture label/owner and exact product gate still
# apply; the graph must check them before this step.
test "$(git -c "safe.directory=$oracle" -C "$oracle" rev-parse HEAD)" = 'b29303014216eda9e3ec3625f37d1b89d9003c34'
test "$(git -c "safe.directory=$oracle" -C "$oracle" hash-object tests/xsh/string-patterns.xsh)" = '7034c803828a29005ef4ed97af03de77f37f7a9c'
printf '%s  %s\n' 'b37a0db16e1f5c728a34019b3f01b1720f7f448df1a84c6e83a053cd9e825e43' "$oracle/tests/xsh/string-patterns.xsh" | sha256sum -c -
test "$(git -C driver hash-object scripts/proof/bpoz301-text-pattern-product-replay.xsh)" = '2ce11e1b35736830e39f6fc25c84033ebb0502ad'
test "$(git -C driver hash-object .github/proof/shared-focus/text-pattern-selection.json)" = '28897b8517657f990f1d473803cf0ac92402ba07'
printf '%s  %s\n' '7f96d21f1aacaa4ad8857177c6fcd7e38bbd289021ccba5caec61367a6f8bdf3' driver/.github/proof/shared-focus/text-pattern-selection.json | sha256sum -c -
(cd "$bin"; sha256sum -c "$evidence/products.sha256")
install -m 0644 driver/scripts/proof/bpoz301-text-pattern-product-replay.xsh "$evidence/text-pattern-product-replay.xsh"
install -m 0644 driver/.github/proof/shared-focus/text-pattern-selection.json "$evidence/text-pattern-selection.json"
docker exec --user 1000:1000 "$fixture" sh -ec 'test "$(id -u)" = 1000; grep -Eq "^CapEff:[[:space:]]+0000000000000000$" /proc/self/status; test -r /srv/bpoz-q/evidence/text-pattern-product-replay.xsh; test -r /srv/bpoz-q/evidence/text-pattern-selection.json'
work="$root/text-pattern-direct-work"
test ! -e "$work" && test ! -L "$work"
sudo install -d -m 0700 -o 1000 -g 1000 "$work"
test "$(stat -c %u:%g "$work")" = 1000:1000
candidate_hash=$(awk '$2=="zxsh"{print $1}' "$evidence/products.sha256")
zxsht_hash=$(awk '$2=="zxsht"{print $1}' "$evidence/products.sha256")
helper_hash=$(awk '$2=="xsh-test-helper"{print $1}' "$evidence/products.sha256")
status=0
docker exec --user 1000:1000 --workdir "$checkout" "$fixture" \
  "$rust/xsh" "$evidence/text-pattern-product-replay.xsh" -- \
  "$bin" "$rust" "$evidence/text-pattern-selection.json" "$oracle/tests/xsh/string-patterns.xsh" \
  "$work/replay" "$CANDIDATE_REVISION" "$CANDIDATE_TREE" "$candidate_hash" "$zxsht_hash" "$helper_hash" \
  >"$evidence/text-pattern-direct.stdout" 2>"$evidence/text-pattern-direct.stderr" || status=$?
printf '%s\n' "$status" > "$evidence/text-pattern-direct.status"
cat "$evidence/text-pattern-direct.stdout" "$evidence/text-pattern-direct.stderr"
sudo chown -hR "$(id -u):$(id -g)" "$work"
if test -e "$work/replay" || test -L "$work/replay"; then
  test -d "$work/replay" && test ! -L "$work/replay"
  test -z "$(find "$work/replay" ! -type f ! -type d -print -quit)"
  test ! -e "$evidence/text-pattern-direct" && test ! -L "$evidence/text-pattern-direct"
  cp -a -- "$work/replay" "$evidence/text-pattern-direct"
fi
(cd "$bin"; sha256sum -c "$evidence/products.sha256")
test "$status" = 0
jq -e --arg rev "$CANDIDATE_REVISION" --arg tree "$CANDIDATE_TREE" \
  '.source==$rev and .tree==$tree and .direct_count==54 and .direct_ok and .cache_ok and .native_original_ok and .lint_required_count==5 and .lint_ok and .holds_recorded and (.native_original_ids|length)==13 and (.paired_ids|length)==8 and (.unit_names|length)==15' \
  "$evidence/text-pattern-direct/result.json"
```

Give the combined step a practical bounded enclosing timeout; direct cases use 30-second and original exact test suite 180-second process timeouts, no retries. Retain partial raw receipts if the graph is red. Only remove the existing fixture with authenticated owner/identity checks after artifacts are collected.

## Acceptance/disposition

- **Exact original native:** 13/13 on frozen Rust, 13/13 on candidate, unique selected/started/finished IDs, single coherent run ID, complete event stream and terminal status 0, each actual `case_finished.outcome == "passed"`. Exact original source copied to `tests/xsh/string-patterns.xsh` under isolated roots, original IDs preserved; no test rewriting, output pattern substitute, nested diagnostic fallback or additional independent candidate build. Reuse existing BPOZ339 exact-runner JSONL contract. Unlike ordinary `--native-only` receipts, this direct exact-ID check refuses any spurious-to-passed replay or watchdog rerun; do not duplicate candidate 13 by adding a second text-file-only native run to this same focused graph. Other prior native scopes remain exactly as they were. Future full canonical native qualification (not this gate) still uses the repository's normal entire reference inventory.
- **Direct parser/checker/runtime:** 54/54 byte-equivalent normalized results (21 success, 33 exact rejection), actual Rust recalibrated all rows and actual candidate uses same source bytes. Only exact source path replaced by `<SOURCE>`; every diagnostic code, note, span, marker, stdout, stderr and status is strict. Includes 11 original direct witnesses, 15 new duplicate recovery controls, guarded illegal textual guard-let, alias static type, optional/Any/no-hole, wildcard conversion, source-once, reordered alternatives, typed failure and original literal statement body contracts. The seven original positive direct programs are decomposed assertion checks, not original native IDs; native gate is separate.
- **Cache:** actual candidate off/first cold/unchanged warm results match frozen reference; `ZXSH_PREP_PROFILE_FILE` records disabled/miss/hit respectively; exact cache file inventory digests unchanged; unit valid-checksum malformed plan and stale version must be rejected. Product helper cannot regenerate missing input, substitute reference as candidate or use "cache output equals" as evidence of a hit.
- **Tooling:** five strict direct resolved-identity lint rows, default opt-in absence, selected byte-exact notes, zero rewrite when `--fix --only`; original native fixture independently asserts format spelling, idempotence and re-execution, and lint two notes. Exact source-bound unit tests are separately required. 
- **Explicit held cases:** mixed literal/text heterogeneous alternation is reference supported but not this source tranche; advanced duplicate-expression arithmetic cascade beyond narrow duplicate-hole diagnostic recovery remains characterized, not accepted. Lint reference advice cycles hole names after 26 and may suggest the opposite branch's prefix slice, exact upstream source exhibits these behaviors; both note-only quality gaps are characterized from actual products, not silently "fixed" or claimed desirable. Source caps suggested pieces at 4096, a known possible reference diagnostic divergence; capture raw Rust/candidate observations, never count it toward five required lint matches. Out-of-scope holds must remain visible separately, not turned into matches. 
- **No promotion:** source/binary identity and success of the exact text gate alone do not promote canonical reference, alter protected outcomes, complete Z7, or remove any older release hold.

## Evidence already obtained before graph

Actual pinned b293 Rust direct source recalibration: all 54 required and 2 characterized-hold ordinary-file reference rows matched exactly after source-only path normalization. Exact b293 `xsh <driver> -- --help` parsed/checked driver with status 0 (no gate body executed). Prior b7 native standalone leaf 6/6 remains evidence for leaf only. The duplicate recovery successor's two modified blobs were fetched using read-only authorized repository access and both passed pinned Zig ast-check; 15 direct code/span refusal controls are staged, not claimed passing. No candidate app compiled in this lane, no original native13 run yet, no workflow activated.
