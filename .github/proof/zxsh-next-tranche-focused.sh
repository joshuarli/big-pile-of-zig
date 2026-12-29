#!/usr/bin/env bash
set -euo pipefail
root=/srv/bpoz-q
candidate="$root/bpoz"
evidence="$root/evidence"
bin="$candidate/zig-out/bin"
fixture=bpoz-linux-fixtures
target=b29303014216eda9e3ec3625f37d1b89d9003c34
base=4b885ddbf7ac9f9318550e5273f146de05db0b1e
reference="$candidate/apps/zxsh/compat/inventory/linux-x86-64-musl/$target/reference.json"
oracle="$candidate/.work/tmp/xsh-oracle/zxsh-reference-$(sha256sum "$reference" | cut -d' ' -f1)"
proof="$evidence/focused"
mkdir "$proof"
cp "$(cd "$(dirname "$0")" && pwd)/evidence/73ef-focused-native.json" "$proof/previous-native.json"
cp "$(cd "$(dirname "$0")" && pwd)/evidence/73ef-focused-new.ids" "$proof/previous-new.ids"
git -c "safe.directory=$candidate" -C "$candidate" merge-base --is-ancestor "$base" HEAD
test "$(git -c "safe.directory=$oracle" -C "$oracle" rev-parse HEAD)" = "$target"
test "$(docker inspect --format '{{.State.Running}}' "$fixture")" = true
(cd "$bin"; sha256sum -c "$evidence/products.sha256")
git -c "safe.directory=$candidate" -C "$candidate" show "$base:apps/zxsh/parity/selection.tsv" >"$proof/selection.before"
cp "$candidate/apps/zxsh/parity/selection.tsv" "$proof/selection.after"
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
assert a.keys() <= b.keys()
assert all(b[k]==v for k,v in a.items())
new=[k for k in b if k not in a]
prior=(p/'previous-new.ids').read_bytes().splitlines()
assert len(a)==6042 and len(b)==6458 and len(new)==416
assert len(prior)==len(set(prior))==367 and set(prior)<=set(new)
extra=set(new)-set(prior)
assert len(extra)==49 and not any(row.startswith(b"local/bpoz301-relpath-boundaries/") for row in new)
(p/'new.ids').write_bytes(b'\n'.join(new)+b'\n')
print(f'baseline={len(a)} candidate={len(b)} added={len(new)}')
PY
# Focused evidence is diagnostic only; every raw result status is retained.
: >"$proof/status.tsv"
gate(){
    local name=$1 status=0
    shift
    "$@" >"$proof/$name.stdout" 2>"$proof/$name.stderr" || status=$?
    printf '%s\t%s\n' "$name" "$status" >>"$proof/status.tsv"
}
source_file=tests/xsh/verifier-corpus-witnesses.xsh
printf '%s  %s\n' 6d3fb37c23a0ecf7ccd4b7adbbb87aa9a4df31d555b14c9b09e7eab30f686fb1 "$oracle/$source_file" | sha256sum -c -
rust="$oracle/target/x86_64-unknown-linux-musl/verification"
for arm in rust zig; do
    if [[ "$arm" == rust ]]; then tool="$rust/xsht"; else tool="$bin/zxsht"; fi
    scratch="$root/focused-scratch/$arm"
    docker exec --user 1000:1000 "$fixture" mkdir -p "$scratch/check" "$scratch/test"
    gate "$arm-check-corpus" docker exec --user 1000:1000 --workdir "$oracle" --env HOME=/home/compat --env XSH_PREPARED_CACHE=off --env "TMPDIR=$scratch/check" "$fixture" "$tool" check "$source_file"
    gate "$arm-test-corpus" docker exec --user 1000:1000 --workdir "$oracle" --env HOME=/home/compat --env XSH_PREPARED_CACHE=off --env "TMPDIR=$scratch/test" "$fixture" "$tool" test --jobs 1 --events-jsonl "$scratch/test/events.jsonl" "$source_file"
    gate "$arm-corpus-events" docker exec --user 1000:1000 "$fixture" cat "$scratch/test/events.jsonl"
done
# The exact upstream native fixtures include the map positive/negative body,
# copied nullable list and both externally signalled edit-boundary tests.
cmp <(cd "$oracle"; git hash-object tests/xsh/ground-producer-contracts.xsh tests/xsh/full-inference-bodies.xsh tests/xsh/tooling-edit-cancellation.xsh) - <<'UPSTREAM'
77e17b9e60a3a3c9ce2c4b060a38c42544f5dcf4
633042ac65ecb63dab0c2fa6f713f65267fab7af
a1abb121311b0cdfbb536d36918a859efcd3770a
UPSTREAM
# Rust's unchanged edit-cancellation tests explicitly ask for a sibling named
# xsht. Provide only hardlinks to the verified candidate executables, never a
# PATH fallback or source-dependent wrapper.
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
    docker exec --user 1000:1000 "$fixture" mkdir -p "$scratch/original"
    gate "$arm-original-targets" docker exec --user 1000:1000 --workdir "$oracle" --env HOME=/home/compat --env XSH_PREPARED_CACHE=off --env "TMPDIR=$scratch/original" "$fixture" "$tool" test --jobs 1 --events-jsonl "$scratch/original/events.jsonl" \
        --exact-id tests/xsh/ground-producer-contracts.xsh::test_map_comprehension_takes_the_wider_value_type_of_its_function \
        --exact-id tests/xsh/full-inference-bodies.xsh::test_named_generic_list_arguments_use_the_contextual_type \
        --exact-id tests/xsh/tooling-edit-cancellation.xsh::test_lint_fix_cancellation_writes_no_file \
        --exact-id tests/xsh/tooling-edit-cancellation.xsh::test_fmt_cancellation_during_one_large_file_is_prompt_and_writes_no_file
    gate "$arm-original-events" docker exec --user 1000:1000 "$fixture" cat "$scratch/original/events.jsonl"
done
gate cancellation-leaf docker exec --user 1000:1000 --workdir "$candidate" --env HOME=/home/compat "$fixture" \
    ./zig test -O ReleaseSafe -lc -target x86_64-linux-musl apps/zxsh/src/edit_cancel.zig
# Use repo's immutable fixture and actual paired runner for all *added* cases.
mapfile -t ids <"$proof/new.ids"
args=()
for id in "${ids[@]}"; do args+=(--case "$id"); done
cd "$candidate"
gate new-selection sudo setpriv --reuid 1000 --regid 1000 --groups "1000,$(stat -c %g /var/run/docker.sock)" env "HOME=$root/home" "XSH_REPO=$oracle" "ZXSH_PARITY_FIXTURE_CONTAINER=$fixture" sh ./scripts/zxsh-parity-gate.sh --candidate-from-build --candidate "$bin/zxsh" --trace-tool "$bin/zxsht" "${args[@]}"
gate targeted-native sudo setpriv --reuid 1000 --regid 1000 --groups "1000,$(stat -c %g /var/run/docker.sock)" env "HOME=$root/home" "XSH_REPO=$oracle" "ZXSH_PARITY_FIXTURE_CONTAINER=$fixture" sh ./scripts/zxsh-parity-gate.sh --candidate-from-build --native "$bin/zxsht" --native-only tests/xsh/verifier-corpus-witnesses.xsh --native-only tests/xsh/stored-callable-calls.xsh --native-only tests/xsh/ground-producer-contracts.xsh --native-only tests/xsh/test-selection-cli.xsh
mkdir "$proof/receipts"
for f in .work/tmp/zxsh-parity/receipts/*-selection-*.json .work/tmp/zxsh-parity/receipts/*-native-*.json; do
    [[ -f "$f" ]] || continue
    cp -- "$f" "$proof/receipts/"
    name=$(basename "$f" .json)
    if [[ -d ".work/tmp/zxsh-parity/evidence/$name" ]]; then
        sudo cp -R -- ".work/tmp/zxsh-parity/evidence/$name" "$proof/receipts/"
    fi
done
sudo chown -R "$(id -u):$(id -g)" "$proof"
python3 - "$proof" <<'PY'
import sys,json
from pathlib import Path
p=Path(sys.argv[1])
ids=(p/'new.ids').read_text().splitlines()
records=list((p/'receipts').glob('*-selection-*.json'))
assert len(records)==1, records
record=json.loads(records[0].read_bytes())
actual=[c['id'] for c in record['cases']]
assert len(actual)==len(set(actual)) and set(actual)==set(ids), (len(actual),len(ids))
print('actual new-case receipt:',record['counts'])
native=list((p/'receipts').glob('*-native-*.json'))
assert len(native)==1,native
record=json.loads(native[0].read_bytes())
print('targeted native receipt:',record['counts'])
PY
(cd "$bin"; sha256sum -c "$evidence/products.sha256")
test -z "$(git -c "safe.directory=$candidate" status --porcelain --untracked-files=all)"
cat "$proof/status.tsv"
# Keep genuine gates. A scoped native comparison may retain previously
# recorded unsupported IDs, never a new difference or protected loss.
python3 - "$proof" <<'PY'
import json, sys
from pathlib import Path
p = Path(sys.argv[1])
status = dict(row.split("\t") for row in (p/"status.tsv").read_text().splitlines())
assert status.get("targeted-native") in {"0", "1"}, status
assert all(value=="0" for name,value in status.items() if name!="targeted-native"), status
sel, = (p/"receipts").glob("*-selection-*.json")
n, = (p/"receipts").glob("*-native-*.json")
paired = json.loads(sel.read_bytes())
native = json.loads(n.read_bytes())
assert paired["counts"]["match"] == len((p/"new.ids").read_text().splitlines()), paired["counts"]
assert all(not paired["counts"][k] for k in ("differ", "invalid", "needs_environment"))
counts=native["counts"]
assert counts["tests"]==84 and counts["files"]==4, counts
assert all(not counts[k] for k in ("differ","rejected","missing","extra","spurious","needs_environment","upstream_race","not_ratcheted")), counts
assert counts["ratchet"] in ("held","new"), counts
assert counts["passed"] + counts["skipped"] + counts["unsupported"] == 84, counts
names = {k for case in native["cases"] for k,v in case["tests"].items() if v=="unsupported"}
# Compare absolute case identities against the retained original receipt, not a guessed waiver.
original = json.loads((p/"previous-native.json").read_bytes())
old_names = {k for case in original["cases"] for k,v in case["tests"].items() if v=="unsupported"}
assert original["bpoz"]["revision"]=="73ef7640f888135f95204c0c1908d6db9c448d5b" and len(old_names)==8
assert names <= old_names, sorted(names-old_names)
map_id = "tests/xsh/ground-producer-contracts.xsh::test_map_comprehension_takes_the_wider_value_type_of_its_function"
assert [case["tests"][map_id] for case in native["cases"] if map_id in case["tests"]]==["passed"]
for arm in ("rust","zig"):
    events=[json.loads(line) for line in (p/f"{arm}-original-events.stdout").read_text().splitlines()]
    finished=[x for x in events if x.get("event")=="case_finished"]
    assert len(finished)==4 and {x["outcome"] for x in finished}=={"passed"}, finished
    assert {x["case_id"] for x in finished}==set(["tests/xsh/ground-producer-contracts.xsh::test_map_comprehension_takes_the_wider_value_type_of_its_function","tests/xsh/full-inference-bodies.xsh::test_named_generic_list_arguments_use_the_contextual_type","tests/xsh/tooling-edit-cancellation.xsh::test_lint_fix_cancellation_writes_no_file","tests/xsh/tooling-edit-cancellation.xsh::test_fmt_cancellation_during_one_large_file_is_prompt_and_writes_no_file"]), finished
print("focused qualification only; protected sets unchanged; no full/promotion claim")
PY
