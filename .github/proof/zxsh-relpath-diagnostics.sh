#!/usr/bin/env bash
set -euo pipefail
root=/srv/bpoz-q
candidate="$root/bpoz"
evidence="$root/evidence"
bin="$candidate/zig-out/bin"
fixture=bpoz-linux-fixtures
target=b29303014216eda9e3ec3625f37d1b89d9003c34
base=c82af2008e17cb55f386e9540910295f32c06274
reference="$candidate/apps/zxsh/compat/inventory/linux-x86-64-musl/$target/reference.json"
oracle="$candidate/.work/tmp/xsh-oracle/zxsh-reference-$(sha256sum "$reference" | cut -d' ' -f1)"
proof="$evidence/focused"
mkdir "$proof"
git -c "safe.directory=$candidate" -C "$candidate" merge-base --is-ancestor "$base" HEAD
test "$(git -c "safe.directory=$oracle" -C "$oracle" rev-parse HEAD)" = "$target"
test "$(docker inspect --format '{{.State.Running}}' "$fixture")" = true
(cd "$bin"; sha256sum -c "$evidence/products.sha256")
git -c "safe.directory=$candidate" -C "$candidate" show "$base:apps/zxsh/parity/selection.tsv" >"$proof/selection.before"
cp "$candidate/apps/zxsh/parity/selection.tsv" "$proof/selection.after"
cat >"$proof/relpath.ids" <<'IDS'
local/bpoz301-relpath-boundaries/rel-ext
local/bpoz301-relpath-boundaries/rel-ext/frames
local/bpoz301-relpath-boundaries/path-ext
local/bpoz301-relpath-boundaries/rel-with-ext
local/bpoz301-relpath-boundaries/path-with-ext
local/bpoz301-relpath-boundaries/rel-guarded-ext
local/bpoz301-relpath-boundaries/rel-sort
local/bpoz301-relpath-boundaries/rel-sort/frames
local/bpoz301-relpath-boundaries/path-sort
local/bpoz301-relpath-boundaries/rel-union
local/bpoz301-relpath-boundaries/path-union
local/bpoz301-relpath-boundaries/rel-set-sort
local/bpoz301-relpath-boundaries/rel-sort-retains
local/bpoz301-relpath-boundaries/rel-direct-union
local/bpoz301-relpath-boundaries/rel-map-union
local/bpoz301-relpath-boundaries/rel-nested-union
local/bpoz301-relpath-boundaries/rel-union-identity
local/bpoz301-relpath-boundaries/rel-union-mutation
local/bpoz301-relpath-boundaries/rel-union-mutation/frames
local/bpoz301-relpath-boundaries/rel-union-inverse
local/bpoz301-relpath-boundaries/rel-union-int-list-invariant
local/bpoz301-relpath-boundaries/rel-union-bounded-list
local/bpoz301-relpath-boundaries/rel-sort-key-record
local/bpoz301-relpath-boundaries/rel-with-ext-invalid
local/bpoz301-relpath-boundaries/rel-with-ext-invalid/frames
local/bpoz301-relpath-boundaries/rel-with-ext-named
local/bpoz301-relpath-boundaries/rel-with-ext-noext
local/bpoz301-relpath-boundaries/rel-guarded-with-ext-simple
local/bpoz301-relpath-boundaries/rel-guarded-with-ext-simple/frames
local/bpoz301-relpath-boundaries/path-guarded-with-ext-simple
local/bpoz301-relpath-boundaries/rel-union-source-union
local/bpoz301-relpath-boundaries/rel-union-type-test
local/bpoz301-relpath-boundaries/rel-union-type-test/frames
local/bpoz301-relpath-boundaries/rel-map-union-control
local/bpoz301-relpath-boundaries/rel-union-mutation-control
local/bpoz301-relpath-boundaries/rel-union-bounded-list-control
local/bpoz301-relpath-boundaries/rel-optional-union
local/bpoz301-relpath-boundaries/rel-optional-union/frames
local/bpoz301-relpath-boundaries/rel-optional-union-inverse
local/bpoz301-relpath-boundaries/rel-optional-source-union
local/bpoz301-relpath-boundaries/rel-sort-record
local/bpoz301-relpath-boundaries/rel-sort-record/frames
local/bpoz301-relpath-boundaries/rel-sort-optional-refusal
local/bpoz301-relpath-boundaries/path-sort-record-control
local/bpoz301-relpath-boundaries/rel-parent-guard-present
local/bpoz301-relpath-boundaries/rel-parent-guard-null
local/bpoz301-relpath-boundaries/rel-validated-name-parent
local/bpoz301-relpath-boundaries/rel-validated-name-parent/frames
local/bpoz301-relpath-boundaries/rel-validated-name-normalize
local/bpoz301-relpath-boundaries/rel-validated-name-normalize/frames
local/bpoz301-relpath-boundaries/rel-validated-name-type
local/bpoz301-relpath-boundaries/rel-validated-name-display
local/bpoz301-relpath-boundaries/rel-validated-if-let
local/bpoz301-relpath-boundaries/rel-parent-field-projection
local/bpoz301-relpath-boundaries/rel-parent-field-projection/frames
local/bpoz301-relpath-boundaries/rel-parent-no-validation
local/bpoz301-relpath-boundaries/rel-normalize-proof-false
local/bpoz301-relpath-boundaries/rel-normalize-proof-false/frames
local/bpoz301-relpath-boundaries/rel-index-test
local/bpoz301-relpath-boundaries/rel-map-index-test
local/bpoz301-relpath-boundaries/rel-proc-narrow
local/bpoz301-relpath-boundaries/rel-proc-narrow/frames
local/bpoz301-relpath-boundaries/rel-nested-field-test
local/bpoz301-relpath-boundaries/rel-nested-field-test/frames
local/bpoz301-relpath-boundaries/rel-optional-combined-test
local/bpoz301-relpath-boundaries/rel-optional-field-combined-test
local/bpoz301-relpath-boundaries/rel-any-test
local/bpoz301-relpath-diagnostics/diag-overlap-relative-first
local/bpoz301-relpath-diagnostics/diag-overlap-path-first
local/bpoz301-relpath-diagnostics/diag-path-needs-validation
local/bpoz301-relpath-diagnostics/diag-list-invariance
local/bpoz301-relpath-diagnostics/diag-nonoverlap
IDS
cat >"$proof/fixture-blobs" <<'BLOBS'
5b718b5596a13f0d67ef9f9ef818b0a6f7247f45 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/path-ext.xsh
5d65b69136def96416e9a80ced58a492dfc3bea1 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/path-guarded-with-ext-simple.xsh
a582cc20964e68ba94e69ede9c65410667ba790d apps/zxsh/parity/cases/bpoz301/relpath-boundaries/path-sort-record-control.xsh
d7271a91c5e74559dbe3a7f67a92fbab43b88d63 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/path-sort.xsh
c966f3d6487900a50f5df79a3d7346937be48af5 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/path-union.xsh
be7c9bfd18ad13d6ba40cec0ee27d828ce3df226 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/path-with-ext.xsh
0cedc20d39be5eb940eeea794428d1fa524e1775 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-any-test.xsh
aee7bf29dfdb7ea3d9b524d80efac5f0ef3f51d5 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-direct-union.xsh
c5c7eca7c5267f45e7d11c38d39f47b34bc294b1 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-ext.xsh
93210837d9c70177c6776358c3ddca3d67c83302 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-guarded-ext.xsh
168592c7e15c0b17000e1150523b23c27755d79d apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-guarded-with-ext-simple.xsh
9ea2be75553c46282aae22d4fbbc1d5cbdcef4b3 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-index-test.xsh
e6c499c607a4dd54d6f8acce69949976de248dd7 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-map-index-test.xsh
fd61a9d680263fe264d2ec35330e4cc7b0a49af8 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-map-union-control.xsh
a415ea8520df35d6a893e832287b887e9f36e125 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-map-union.xsh
9c0371e8b186dc7b096e98610a54de6289b77df9 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-nested-field-test.xsh
92eb8a2181bf3997bb013a5e70bc6365b650ca9e apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-nested-union.xsh
1fe4411da5aa6d747c32cc53852f153336cddcb1 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-normalize-proof-false.xsh
01c435f01663b32795abf3686e7e7a703074ab6e apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-optional-combined-test.xsh
175f69155422aad1e2a90fbdb3a5aec73797e509 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-optional-field-combined-test.xsh
7b1ed7cb13697200b550cad1e8cac38adce7d625 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-optional-source-union.xsh
40ca9edfc105c5f2bdcd5227e3abb77db99b82c6 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-optional-union-inverse.xsh
781cd0ca8b938efdbf7ea148d1fbc23ade07ab04 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-optional-union.xsh
8bcadd3ac4ef2a773a5160e652cd3689e7d613fb apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-parent-field-projection.xsh
cd2a313d34edb444d67fd150973d4c2442903f04 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-parent-guard-null.xsh
8e12f31131e3c3fca3854f1d8ae959092fd6be28 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-parent-guard-present.xsh
00fefae10777edabbaf430707b0f9cca335d80f0 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-parent-no-validation.xsh
d3edddcbd87f8dd1c4a212040e84a66b4a5c3673 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-proc-narrow.xsh
9a6021dcdd92f1f0acf8b6e485c1af4415469e93 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-set-sort.xsh
182e3f19690bf4d240875c64fb3595cb6b03f4cd apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-sort-key-record.xsh
da170beead88ed69a3b4e82092feb52ff92b7d6c apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-sort-optional-refusal.xsh
8082bd1b27244b80ba3e3fcb957c6808fb09e267 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-sort-record.xsh
c8479ace74d8dacfc8b7d6ea0f0f80089bc868fb apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-sort-retains.xsh
300152dd238c0b6278ceb7686b70f425e67924df apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-sort.xsh
d4b73cfab241a59021b9ce1256d0ef4414715c0e apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-union-bounded-list-control.xsh
a99ab77f6d144a3c73ccf55795b96baf90b9cc40 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-union-bounded-list.xsh
a125fa7116a5edb642c4d6baf16949d8d857c335 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-union-identity.xsh
e3a3669642b954b2f755f3c9423de2aca0017e56 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-union-int-list-invariant.xsh
a513ae8c58f4c5ec51a4d340e02531cdb10a6591 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-union-inverse.xsh
261a1f1bda34e996efb9e7d355d2c78866d42fcd apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-union-mutation-control.xsh
38c24b41b191096f6b9f5314da0439bc0e8da1d5 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-union-mutation.xsh
f03baadf80aa4b0dbea05d7faaf6fe2d2795e807 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-union-source-union.xsh
df276f700908dc32a402dbf37d29c0da5170f045 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-union-type-test.xsh
6170388c414630c9b30047921c9f1b81e87e528e apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-union.xsh
536a3c549ca0873e9feda1edadce15fca0fd003a apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-validated-if-let.xsh
446e320d588bab122ebd8b2b1ef8850b47e65418 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-validated-name-display.xsh
dc36fdd16174eb6e8a3b7a4966c982127b6fb81e apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-validated-name-normalize.xsh
8bf65f701d08e1e6dc6c9890245252ce3bdda5b1 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-validated-name-parent.xsh
ee87230af6491a381872ff646f82991522cb0f09 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-validated-name-type.xsh
8cf3dac9e01e8a449f8e432e4a84f562a6ea0028 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-with-ext-invalid.xsh
75673e3ab1b6b6bfa9a449297016dd1adab3c14d apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-with-ext-named.xsh
076a9871c3bcaa2cb95fe5f9e4263f2a44fdad10 apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-with-ext-noext.xsh
1f2ee33cc98a4659e6223c441bb697c8cc694ace apps/zxsh/parity/cases/bpoz301/relpath-boundaries/rel-with-ext.xsh
ee00ca5e0d9d199129dbe009de16a6848a4ce03e apps/zxsh/parity/cases/bpoz301/relpath-diagnostics/diag-overlap-relative-first.xsh
d3f13f9c33e6bd91456b57ff78d464d97820f5bb apps/zxsh/parity/cases/bpoz301/relpath-diagnostics/diag-overlap-path-first.xsh
df9f62d988b0636693c123b8af0b06a518536583 apps/zxsh/parity/cases/bpoz301/relpath-diagnostics/diag-path-needs-validation.xsh
3a96dc9d06ab10e6d7b14a6d55ffa4f4eabcc6c6 apps/zxsh/parity/cases/bpoz301/relpath-diagnostics/diag-list-invariance.xsh
7e89ef322edccbe8ef3a1800529a1cf530024077 apps/zxsh/parity/cases/bpoz301/relpath-diagnostics/diag-nonoverlap.xsh
BLOBS
cat >"$proof/prior.tsv" <<'PRIOR'
local/bpoz301-relpath-boundaries/rel-ext	match	0
local/bpoz301-relpath-boundaries/rel-ext/frames	match	0
local/bpoz301-relpath-boundaries/path-ext	match	0
local/bpoz301-relpath-boundaries/rel-with-ext	match	0
local/bpoz301-relpath-boundaries/path-with-ext	match	0
local/bpoz301-relpath-boundaries/rel-guarded-ext	match	0
local/bpoz301-relpath-boundaries/rel-sort	match	0
local/bpoz301-relpath-boundaries/rel-sort/frames	match	0
local/bpoz301-relpath-boundaries/path-sort	match	0
local/bpoz301-relpath-boundaries/rel-union	match	0
local/bpoz301-relpath-boundaries/path-union	match	0
local/bpoz301-relpath-boundaries/rel-set-sort	match	0
local/bpoz301-relpath-boundaries/rel-sort-retains	match	0
local/bpoz301-relpath-boundaries/rel-direct-union	match	0
local/bpoz301-relpath-boundaries/rel-map-union	match	0
local/bpoz301-relpath-boundaries/rel-nested-union	match	0
local/bpoz301-relpath-boundaries/rel-union-identity	match	0
local/bpoz301-relpath-boundaries/rel-union-mutation	match	0
local/bpoz301-relpath-boundaries/rel-union-mutation/frames	match	0
local/bpoz301-relpath-boundaries/rel-union-inverse	match	2
local/bpoz301-relpath-boundaries/rel-union-int-list-invariant	match	2
local/bpoz301-relpath-boundaries/rel-union-bounded-list	match	0
local/bpoz301-relpath-boundaries/rel-sort-key-record	match	0
local/bpoz301-relpath-boundaries/rel-with-ext-invalid	match	3
local/bpoz301-relpath-boundaries/rel-with-ext-invalid/frames	match	3
local/bpoz301-relpath-boundaries/rel-with-ext-named	match	0
local/bpoz301-relpath-boundaries/rel-with-ext-noext	match	0
local/bpoz301-relpath-boundaries/rel-guarded-with-ext-simple	match	0
local/bpoz301-relpath-boundaries/rel-guarded-with-ext-simple/frames	match	0
local/bpoz301-relpath-boundaries/path-guarded-with-ext-simple	match	0
local/bpoz301-relpath-boundaries/rel-union-source-union	match	0
local/bpoz301-relpath-boundaries/rel-union-type-test	match	2
local/bpoz301-relpath-boundaries/rel-union-type-test/frames	match	2
local/bpoz301-relpath-boundaries/rel-map-union-control	match	0
local/bpoz301-relpath-boundaries/rel-union-mutation-control	match	0
local/bpoz301-relpath-boundaries/rel-union-bounded-list-control	match	0
local/bpoz301-relpath-boundaries/rel-optional-union	match	0
local/bpoz301-relpath-boundaries/rel-optional-union/frames	match	0
local/bpoz301-relpath-boundaries/rel-optional-union-inverse	match	2
local/bpoz301-relpath-boundaries/rel-optional-source-union	match	2
local/bpoz301-relpath-boundaries/rel-sort-record	match	0
local/bpoz301-relpath-boundaries/rel-sort-record/frames	match	0
local/bpoz301-relpath-boundaries/rel-sort-optional-refusal	match	2
local/bpoz301-relpath-boundaries/path-sort-record-control	match	0
local/bpoz301-relpath-boundaries/rel-parent-guard-present	match	0
local/bpoz301-relpath-boundaries/rel-parent-guard-null	match	0
local/bpoz301-relpath-boundaries/rel-validated-name-parent	match	0
local/bpoz301-relpath-boundaries/rel-validated-name-parent/frames	match	0
local/bpoz301-relpath-boundaries/rel-validated-name-normalize	match	0
local/bpoz301-relpath-boundaries/rel-validated-name-normalize/frames	match	0
local/bpoz301-relpath-boundaries/rel-validated-name-type	match	0
local/bpoz301-relpath-boundaries/rel-validated-name-display	match	0
local/bpoz301-relpath-boundaries/rel-validated-if-let	match	0
local/bpoz301-relpath-boundaries/rel-parent-field-projection	match	0
local/bpoz301-relpath-boundaries/rel-parent-field-projection/frames	match	0
local/bpoz301-relpath-boundaries/rel-parent-no-validation	match	0
local/bpoz301-relpath-boundaries/rel-normalize-proof-false	match	0
local/bpoz301-relpath-boundaries/rel-normalize-proof-false/frames	match	0
local/bpoz301-relpath-boundaries/rel-index-test	match	0
local/bpoz301-relpath-boundaries/rel-map-index-test	match	0
local/bpoz301-relpath-boundaries/rel-proc-narrow	match	0
local/bpoz301-relpath-boundaries/rel-proc-narrow/frames	match	0
local/bpoz301-relpath-boundaries/rel-nested-field-test	match	0
local/bpoz301-relpath-boundaries/rel-nested-field-test/frames	match	0
local/bpoz301-relpath-boundaries/rel-optional-combined-test	match	0
local/bpoz301-relpath-boundaries/rel-optional-field-combined-test	match	0
local/bpoz301-relpath-boundaries/rel-any-test	match	0
local/bpoz301-relpath-diagnostics/diag-overlap-relative-first	differ	2
local/bpoz301-relpath-diagnostics/diag-overlap-path-first	differ	2
local/bpoz301-relpath-diagnostics/diag-path-needs-validation	differ	2
local/bpoz301-relpath-diagnostics/diag-list-invariance	match	2
local/bpoz301-relpath-diagnostics/diag-nonoverlap	match	0
PRIOR
while read -r expected path; do
    test "$(git -c "safe.directory=$candidate" -C "$candidate" hash-object "$path")" = "$expected"
done <"$proof/fixture-blobs"
python3 - "$proof" <<'PY'
import sys
from pathlib import Path
p=Path(sys.argv[1])
def rows(path):
    result={}
    for line in path.read_bytes().splitlines():
        if not line or line.startswith(b'#'): continue
        key=line.split(b'\t',1)[0]
        assert key and key not in result, key
        result[key]=line
    return result
a,b=rows(p/'selection.before'),rows(p/'selection.after')
assert a.keys() <= b.keys() and all(b[k]==v for k,v in a.items())
ids=(p/'relpath.ids').read_bytes().splitlines()
assert len(a)==6525 and len(b)==6530 and len(ids)==len(set(ids))==72
added={i for i in ids if i.startswith(b'local/bpoz301-relpath-diagnostics/')}
old=set(ids)-added
assert len(old)==67 and len(added)==5 and old<=a.keys() and b.keys()-a.keys()==added
new=[line for line in (p/'selection.after').read_bytes().splitlines() if line.split(b'\t',1)[0] in old]
import hashlib
assert hashlib.sha256(b'\n'.join(new)+b'\n').hexdigest()=="9692f560315bb5dcc37471a1340bff6c7502d8d6b97d6d4a9da174a68da5d294"
assert len((p/'fixture-blobs').read_bytes().splitlines())==58
PY
: >"$proof/status.tsv"
gate(){
    local name=$1 status=0
    shift
    "$@" >"$proof/$name.stdout" 2>"$proof/$name.stderr" || status=$?
    printf '%s\t%s\n' "$name" "$status" >>"$proof/status.tsv"
}
gate type-leaf docker exec --user 1000:1000 --workdir "$candidate" --env HOME=/home/compat "$fixture" ./zig test -O ReleaseSafe -lc -target x86_64-linux-musl --test-filter 'validated base representations enter unions without narrowing authority' apps/zxsh/src/types.zig
mapfile -t ids <"$proof/relpath.ids"
args=()
for id in "${ids[@]}"; do args+=(--case "$id"); done
cd "$candidate"
gate selection sudo setpriv --reuid 1000 --regid 1000 --groups "1000,$(stat -c %g /var/run/docker.sock)" env "HOME=$root/home" "XSH_REPO=$oracle" "ZXSH_PARITY_FIXTURE_CONTAINER=$fixture" sh ./scripts/zxsh-parity-gate.sh --candidate-from-build --candidate "$bin/zxsh" --trace-tool "$bin/zxsht" "${args[@]}"
# Original upstream source and scope unchanged; one actual remaining semantic gap is expected.
source_file=tests/xsh/stdlib/rel_path.xsh
test "$(git -c "safe.directory=$oracle" -C "$oracle" hash-object "$source_file")" = ec9d8092b8a22fe4d1cf163d6cc9d476bf0741e6
printf '%s  %s\n' 5c89d4b863124993deb71263fac8a4f67ce0002b12a05d0f451c19d745478406 "$oracle/$source_file" | sha256sum -c -
cat >"$proof/original.ids" <<'ORIGINAL'
tests/xsh/stdlib/rel_path.xsh::test_rel_path_literals_are_judged_where_written
tests/xsh/stdlib/rel_path.xsh::test_interpolating_literal_joins_rel_paths
tests/xsh/stdlib/rel_path.xsh::test_parent_and_normalize_keep_the_guarantee
tests/xsh/stdlib/rel_path.xsh::test_other_operations_read_the_value_as_its_path
tests/xsh/stdlib/rel_path.xsh::test_validation_runs_once_at_the_explicit_boundary
tests/xsh/stdlib/rel_path.xsh::test_strip_prefix_returns_a_rel_path_or_fails
tests/xsh/stdlib/rel_path.xsh::test_fs_root_takes_a_rel_path
tests/xsh/stdlib/rel_path.xsh::test_dynamic_call_tests_the_validation_at_the_parameter
tests/xsh/stdlib/rel_path.xsh::test_literal_that_is_not_a_rel_path_is_rejected
tests/xsh/stdlib/rel_path.xsh::test_interpolating_literal_that_may_escape_is_rejected
tests/xsh/stdlib/rel_path.xsh::test_constant_that_fails_the_validation_is_rejected
tests/xsh/stdlib/rel_path.xsh::test_unvalidated_path_never_fits_rel_path
tests/xsh/stdlib/rel_path.xsh::test_rel_path_type_is_well_formed_only_where_it_can_be_checked
tests/xsh/stdlib/rel_path.xsh::test_structure_of_rel_paths_fits_the_structure_of_paths
tests/xsh/stdlib/rel_path.xsh::test_stream_and_dynamic_call_read_rel_paths_as_paths
tests/xsh/stdlib/rel_path.xsh::test_structure_of_paths_never_fits_the_structure_of_rel_paths
ORIGINAL
mapfile -t exact <"$proof/original.ids"
test "${#exact[@]}" = 16
opts=()
for id in "${exact[@]}"; do opts+=(--exact-id "$id"); done
rust="$oracle/target/x86_64-unknown-linux-musl/verification"
alias_dir="$root/focused-candidate-alias"
sudo install -d -m 0755 "$alias_dir"
for spec in 'zxsh zxsh' 'zxsh xsh' 'zxsht zxsht' 'zxsht xsht' 'xsh-test-helper xsh-test-helper'; do
    read -r from to <<<"$spec"
    sudo ln "$bin/$from" "$alias_dir/$to"
    cmp "$bin/$from" "$alias_dir/$to"
    printf '%s  %s\n' "$(sha256sum "$alias_dir/$to" | cut -d' ' -f1)" "$to"
done >"$proof/candidate-alias.sha256"
for arm in rust zig; do
    if [[ "$arm" == rust ]]; then tool="$rust/xsht"; else tool="$alias_dir/zxsht"; fi
    scratch="$root/focused-scratch/$arm"
    docker exec --user 1000:1000 "$fixture" mkdir -p "$scratch/check" "$scratch/test"
    gate "$arm-original-check" docker exec --user 1000:1000 --workdir "$oracle" --env HOME=/home/compat --env XSH_PREPARED_CACHE=off --env "TMPDIR=$scratch/check" "$fixture" "$tool" check "$source_file"
    gate "$arm-original-test" docker exec --user 1000:1000 --workdir "$oracle" --env HOME=/home/compat --env XSH_PREPARED_CACHE=off --env "TMPDIR=$scratch/test" "$fixture" "$tool" test --jobs 1 --events-jsonl "$scratch/test/events.jsonl" "${opts[@]}"
    gate "$arm-original-events" docker exec --user 1000:1000 "$fixture" cat "$scratch/test/events.jsonl"
done
mkdir "$proof/receipts"
for f in .work/tmp/zxsh-parity/receipts/*-selection-*.json; do
    [[ -f "$f" ]] || continue
    cp -- "$f" "$proof/receipts/"
    name=$(basename "$f" .json)
    if [[ -d ".work/tmp/zxsh-parity/evidence/$name" ]]; then
        sudo cp -R -- ".work/tmp/zxsh-parity/evidence/$name" "$proof/receipts/"
    fi
done
sudo chown -R "$(id -u):$(id -g)" "$proof"
(cd "$bin"; sha256sum -c "$evidence/products.sha256")
test -z "$(git -c "safe.directory=$candidate" status --porcelain --untracked-files=all)"
python3 - "$proof" "$evidence/products.sha256" <<'PY'
import sys,json
from pathlib import Path
p=Path(sys.argv[1]); hashes={n:h for h,n in (l.split() for l in Path(sys.argv[2]).read_text().splitlines())}
old={row.split('\t')[0]:row.split('\t')[1:] for row in (p/'prior.tsv').read_text().splitlines()}
record_path, = (p/'receipts').glob('*-selection-*.json')
record=json.loads(record_path.read_bytes())
current={r['id']:r['verdict'] for r in record['cases']}
assert len(current)==len(record['cases'])==len(old)==72 and current.keys()==old.keys()
assert record['candidate']['sha256']==hashes['zxsh']
assert 'trace_tools' not in record and all('trace' not in c for c in record['cases'])
assert record['reference']['sha256']=='f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc'
status=dict(line.split('\t') for line in (p/'status.tsv').read_text().splitlines())
resolved=sorted(k for k,v in current.items() if v=='match' and old[k][0]=='differ')
remaining=sorted(k for k,v in current.items() if v!='match')
regress=sorted(k for k in remaining if old[k][0]=='match')
out={'prior':{'match':69,'differ':3},'current':record['counts'],'resolved':resolved,'remaining':remaining,'regression':regress,'negative_original_ids':sorted(k for k,v in old.items() if v[1]!='0'),'statuses':status}
(p/'outcomes.json').write_text(json.dumps(out,indent=2)+'\n')
print(json.dumps(out,indent=2))
def finished(name):
    rows=[json.loads(l) for l in (p/f'{name}-original-events.stdout').read_text().splitlines()]
    done=[r for r in rows if r.get('event')=='case_finished']
    cases={r['case_id']:r['outcome'] for r in done}
    assert len(cases)==len(done)==16 and set(cases)==set((p/'original.ids').read_text().splitlines())
    return cases
rust_cases=finished('rust')
zig_cases=finished('zig')
known='tests/xsh/stdlib/rel_path.xsh::test_stream_and_dynamic_call_read_rel_paths_as_paths'
assert set(rust_cases.values())=={'passed'}
assert {k:v for k,v in zig_cases.items() if v!='passed'}=={known:'failed'}
assert 'this match subject is not supported by zxsh yet' in (p/'zig-original-test.stdout').read_text()+(p/'zig-original-test.stderr').read_text()
assert not regress and record['counts']['match']==72 and all(not record['counts'][k] for k in ('differ','invalid','needs_environment'))
assert status=={'type-leaf':'0','selection':'0','rust-original-check':'0','rust-original-test':'0','rust-original-events':'0','zig-original-check':'0','zig-original-test':'1','zig-original-events':'0'}
print('Original exact suite: Rust16/16, ZXSH15/16; one held dynamic Result identity')
PY
