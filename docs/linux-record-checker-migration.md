# Legacy Linux record checker migration (BPOZ-331)

## Current maintained entrypoints

The strict single-record checker is `tests/gates/linux/check_record.xsh`;
the separate structured shard checker is
`tests/gates/linux/check_sharded_record.xsh`. Both are used by ordinary
Linux CI through the pinned `scripts/qualification-xsh.sh` launcher.
BPOZ-341 migrated the former frozen oracle suites to maintained XSH
controls with independent equivalence evidence; the retired Python
entrypoints remain in Git history, not the current checkout.

```sh
scripts/qualification-xsh.sh tests/gates/linux/test_check_record.xsh
scripts/qualification-xsh.sh tests/gates/linux/test_check_sharded_record.xsh
# Include actual native shard receipts when available:
scripts/qualification-xsh.sh tests/gates/linux/test_check_sharded_record.xsh "$ARTIFACT_ROOT" "$REVISION"
```

The single-record suite enforces 29 exact legacy CLI controls and 64
strict malformed-record controls. The sharded suite enforces 51 historical
controls, two additional inventory controls and, with actual artifacts,
six native receipt controls. See
[oracle suite equivalence](evidence/bpoz-341/oracle-suite-equivalence.md)
and [native Linux qualification](linux-qualification.md) for current
contracts and invocation.

## Historical staged investigation (December 28)

The following records the original development state, decisions and
results before production consumer migration. At that point the Python
single-record checker remained authoritative and all callsites were
unchanged; the sharded checker had a separate integration lifecycle.

Actual read-only development used the published Linux x86-64 product
`b29303014216eda9e3ec3625f37d1b89d9003c34`, authenticated by SHA-256
`4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f`.
Both the unchanged Python checker and the actual XSH code evaluated 74
payload fixtures in memory. 64 matched in exit decision and complete
message, including all ordinary valid inputs and expected field-type,
revision, compiler and count refusals. Ten actual CLI probes for usage,
environment and missing/lexically normalized paths also matched exactly
after replacing just the distinct program names in usage text.

The 10 payload divergences are intentionally **not** waived:

- Python accepts a duplicate revision key, a positive signed-i64 sum
  overflow, an out-of-i64 count, and an out-of-i64 unknown JSON field.
  XSH rejects those rather than making an acceptance claim from them.
- Five malformed JSON inputs and a nonstandard NaN count are refused by
  both, but report different parser/error messages.
- An extreme negative sum that cannot execute any profiles retains the
  Python refusal; ordinary signed negative count combinations retain
  legacy semantics.

The historical strict comparison harness is **not** part of the current
checkout. To reproduce that pre-migration experiment using the real
temporary `results.json` inputs, use a separate checkout of exact
commit `516bad419a33ed8d74e9b393f13b03d6cb2e27d0`, where the
`tests/gates/linux/test_check_record_port.py` blob is
`ba2acec865b6ea328f3f77dd58160b3e2b97bd94`, and pass the already
authenticated release executable. The command below is for that
historical checkout only:

```sh
python3 -I tests/gates/linux/test_check_record_port.py "$XSH"
```

The migration test returns nonzero for any mismatch. It does not normalize
parser wording, bless stricter inputs, or silently switch the existing CI
entry points. The full filesystem driver itself remains unrun in the
read-only development environment. Before switching consumers, the owner
must decide whether to adopt the stricter JSON/checked-integer contract
and native diagnostic wording, or preserve the old domain exactly.

## Proposed admissible-record contract

At main `7abd9d1b`, `scripts/gate-linux.sh` supplies a Git HEAD revision,
pinned compiler, nonempty target, native/emulated execution and known
profile names. `tests/gates/linux/results.jq` creates each field once and
all execution/status counts are filtered array lengths: nonnegative and
bounded by the number of profiles. The producer cannot emit duplicate JSON
keys, overflowing profile counts or NaN counts. The CLI can request a profile
more than once; duplicate array entries are distinct from duplicate keys.
The existing gate separately rejects failed and unavailable profiles; this
legacy record checker is not a replacement for that decision or the
sharded-record consistency checker.

Recommend one explicit malformed-record contract shared with the sharded
checker: strict finite JSON with unique object keys and checked i64 integer
bounds (including separately produced capability counters), nonnegative
profile counts, and a positive executed count. A malformed record returns
1 with a stable checker/path prefix and actionable native parser detail;
CPython-specific line/column wording need not be the wire contract. Keep
valid canonical payloads and CLI behavior exactly compatible. These are
proposed constraints, not a changed production policy; coordinate with the
BPOZ-330 owner before switching or removing any caller.

## Native diagnostic dogfood (December 28)

Replayed the four unchanged producer-shaped JSON controls generated through
the actual committed `results.jq` using host jq against the staged
`check_payload` itself. The pinned published Rust b2930301 executable and
the diagnostic ZXSH build from exact BPOZ source
`5ede56077bb4ad90232b7aa54f4775842647c6e4` (tree d5a3d6c3, artifact
18023137733 from run 52228230093, ReleaseSafe/native-tests) matched 4/4 on
exit code, stdout and stderr. Both executable SHA-256 values were checked
immediately before replay: Rust
`4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f`,
ZXSH `85fab28c92d4d875ac0fd361abc8efed91ea7b90073271fa2d506068744fb0b8`.
The latter is a rebuilt diagnostic binary, **not** the byte-identical
candidate of the preceding native proof or a qualified release.

Cases: two native passing profiles, native failure, emulated unavailable,
and repeated native profile row. All retain the legacy positive executed
count decision; fail/unavailable rejection belongs to the separate producer
gate and must remain enforced. This was direct `/dev/stdin` function replay
of actual staged source, not the full real-file CLI harness, not native
qualification, and not a performance measurement. No caller or malformed
record contract changed.

Six additional direct malformed/refusal controls on those same actual
products matched exactly (rc 1, stdout empty, stderr identical): duplicate
revision key, positive executed-count sum overflow, huge integer in an
unrelated JSON field, trailing comma, zero executed profiles and boolean
native count. These are fail-closed controls for the proposed strict
emitted-record contract, not evidence that the more permissive historical
Python parser's malformed-input messages or acceptance were preserved.

## Approved strict emitted-record contract

The coordinator approved explicit malformed-record semantics. Producer-valid
records and ordinary CLI behavior still require exact legacy status/stdout/
stderr; only the program name in usage text is normalized. The two profile
counts are nonnegative signed Int values whose sum also fits Int. A negative
count or overflow is a malformed record. Duplicate JSON keys, integers
outside i64, invalid JSON syntax, missing/incorrectly typed required data
must fail closed with status 1, no stdout, a stable checker/path prefix and
actionable details. Zero executed profiles, revision/compile mismatch and the
legacy missing-file/usage behavior remain exact refusals. Unknown correctly
encoded fields are ignored, as before. Parser-specific error location prose
is not a compatibility contract.

The migration harness now deliberately distinguishes those two categories
and can exercise both the exact pinned Rust product and the diagnostic
ZXSH source-build via `--zxsh`. It still compares the unchanged legacy
checker for admitted records and CLI controls, and tests the explicit
strict malformed contract instead of preserving Python's permissive
duplicate/overflow behavior. Neither existing production caller changes.

Full writable real-file harness on both exact Rust and diagnostic products
initially yielded 89/90 controls. The sole divergence was a regular-file
leaf symlink: Python pathlib.is_file follows it, while XSH Path.is_file
explicitly tests the leaf entry itself. Use
`record.kind(follow_symlinks: true) ?? null` and admit only kind "file";
read the original path to preserve its error/report context. The pinned
XSH API documents this behavior. Added dangling-link, directory-link and
chained-file-link CLI controls. Direct bounded probes on both actual
products agreed for a regular-file symlink, directory, pipe, missing path,
directory symlink and missing component; full real-file replay is required
again before migration. No production caller change.

### Independent real-file acceptance, December 28

The coordinator independently materialized the three exact source blobs from
commit 516bad419a33ed8d74e9b393f13b03d6cb2e27d0:
legacy `723930429f5318201558a6e2787c9145744fbbac`,
XSH `acc2655639b8ce5e2f23da0c35ca4777b1ac15fd`, harness
`ba2acec865b6ea328f3f77dd58160b3e2b97bd94`. All Git blob hashes were
verified before execution. The actual writable real-file harness reported:

```
93/93 CLI contract controls; 29 exact legacy, 64 strict malformed, 0 divergences, 2 runtime(s)
```

Both runtime binary hashes were checked by the harness: pinned published
Rust b2930301 `4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f`
and experimental rebuilt ZXSH source 5ede5607
`85fab28c92d4d875ac0fd361abc8efed91ea7b90073271fa2d506068744fb0b8`.
The controls include actual files, directory refusal, regular/dangling/
directory/chained symlinks, lexical paths, malformed records,
producer-shaped inputs and exact valid/CLI legacy parity. This closes the
migration harness evidence on those exact sources/products. The diagnostic
ZXSH product is not a native promotion, and no production caller was
switched or legacy checker removed; combined source-candidate integration
and the production lifecycle remain coordinator-owned.
