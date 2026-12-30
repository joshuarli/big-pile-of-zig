#!/usr/bin/env bash
set -euo pipefail
mode=$1
case "$mode" in unit|grouped|closed|text|native) ;; *) exit 2 ;; esac
root=/srv/bpoz-q
evidence=$root/evidence
checkout=$root/bpoz
oracle=$(cat "$evidence/oracle.path")
fixture=bpoz-linux-fixtures
id=$(cat "$evidence/fixture.id")
[[ "$id" =~ ^[0-9a-f]{64}$ ]]
label="$GITHUB_RUN_ID.$GITHUB_RUN_ATTEMPT.diag"
test "$(docker inspect --format '{{.Id}} {{.Name}} {{index .Config.Labels "org.laputa.zxsh-proof"}}' "$id")" = "$id /$fixture $label"
test "$(docker inspect --format '{{.State.Running}}' "$id")" = true
verify_products() {
    (cd "$checkout/zig-out/bin"; sha256sum -c "$evidence/products.sha256")
    (cd "$evidence/products"; sha256sum -c "$evidence/products.sha256")
    (cd "$oracle/target/x86_64-unknown-linux-musl/verification"; sha256sum -c "$evidence/reference-products.sha256")
    test -z "$(git -c "safe.directory=$checkout" -C "$checkout" status --porcelain --untracked-files=all)"
    test -z "$(git -c "safe.directory=$oracle" -C "$oracle" status --porcelain --untracked-files=all)"
}
verify_products
status=0
if test "$mode" = unit; then
    unit="$evidence/raw-unit/shared-focused-test"
    (cd "$evidence/raw-unit"; sha256sum -c unit.sha256)
    test "$(sha256sum "$unit" | cut -d' ' -f1)" = "$(sha256sum "$checkout/zig-out/bin/shared-focused-test" | cut -d' ' -f1)"
    printf '%s\n' "$unit --seed=0x13579ace" >"$evidence/unit.argv"
    timeout --signal=TERM --kill-after=15s 6m docker exec --user 1000:1000 --workdir "$checkout/apps/zxsh" "$id" sh -ec '
      test "$(id -u):$(id -g)" = 1000:1000
      grep -Eq "^CapEff:[[:space:]]+0000000000000000$" /proc/self/status
      exec "$1" --seed=0x13579ace
    ' diag-unit "$unit" >"$evidence/unit.stdout" 2>"$evidence/unit.stderr" || status=$?
    printf '%s\n' "$status" >"$evidence/unit.status"
    cat "$evidence/unit.stdout" "$evidence/unit.stderr"
    (cd "$evidence/raw-unit"; sha256sum -c unit.sha256)
    verify_products
    if test "$status" = 124 || test "$status" = 137; then
        # If the docker exec client was interrupted, remove only the
        # admitted disposable fixture before any later scope may execute.
        docker rm -f "$id" >/dev/null
    fi
    python3 -I -B - "$evidence" "$root/proof/plan.json" <<'PY'
import json,pathlib,re,sys
from collections import Counter
evidence,plan=map(pathlib.Path,sys.argv[1:])
m=json.loads(plan.read_bytes())["gates"]["linked_unit"]
expected=[r["compiled"] for r in m["named"]]+m["anonymous"]
text=(evidence/"unit.stdout").read_text()+(evidence/"unit.stderr").read_text()
lines=[line for line in text.splitlines() if re.match(r"^[0-9]+/[0-9]+ ",line)]
actual=[re.fullmatch(r"([0-9]+)/([0-9]+) (.*)\.\.\.OK",line) for line in lines]
result={"status":(evidence/"unit.status").read_text().strip(),"expected":expected,"actual_raw":lines}
passed=(result["status"]=="0" and len(lines)==len(expected)==17 and all(actual) and
        [int(m[1]) for m in actual]==list(range(1,18)) and all(int(m[2])==17 for m in actual) and
        Counter(m[3] for m in actual)==Counter(expected) and text.splitlines().count("All 17 tests passed.")==1)
result["accepted"]=bool(passed)
(evidence/"unit.result.json").write_text(json.dumps(result,indent=2)+"\n")
assert passed
PY
    exit 0
fi
work="$root/work/$mode"
receipt="$evidence/$mode"
sudo test ! -e "$work" && sudo test ! -L "$work"
test ! -e "$receipt" && test ! -L "$receipt"
docker exec --user 1000:1000 --workdir "$checkout" "$id" sh -ec '
    test "$(id -u):$(id -g)" = 1000:1000
    grep -Eq "^CapEff:[[:space:]]+0000000000000000$" /proc/self/status
    test "$(stat -c "%a %u:%g" /srv/bpoz-q/work)" = "700 1000:1000"
    exec flock .work/zxsh-parity-fixture.lock python3.15 -I -B "$1" /srv/bpoz-q "$2" "$3"
' diag-scope "$root/proof/run-gates.py" "$mode" "$work" >"$evidence/$mode.stdout" 2>"$evidence/$mode.stderr" || status=$?
printf '%s\n' "$status" >"$evidence/$mode.status"
cat "$evidence/$mode.stdout" "$evidence/$mode.stderr"
# Only after the controlled docker exec has finished, retain its regular
# private result subtree separately from host-owned stdout/stderr/status.
if sudo test -e "$work" || sudo test -L "$work"; then
    sudo test -d "$work" && sudo test ! -L "$work"
    test -z "$(sudo find "$work" ! -type f ! -type d -print -quit)"
    sudo cp -a -- "$work" "$receipt"
    sudo chown -hR "$(id -u):$(id -g)" "$receipt"
    test -d "$receipt" && test ! -L "$receipt"
    test -z "$(find "$receipt" ! -type f ! -type d -print -quit)"
    find "$receipt" -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum >"$evidence/$mode.sha256"
else
    : >"$evidence/$mode.sha256"
fi
sha256sum "$evidence/$mode.stdout" "$evidence/$mode.stderr" "$evidence/$mode.status" >>"$evidence/$mode.sha256"
verify_products
test "$status" = 0
case "$mode" in grouped) expected=4 ;; closed) expected=12 ;; text) expected=1 ;; native) expected=2 ;; esac
jq -e --arg mode "$mode" --argjson count "$expected" --arg rev "$(jq -r .source "$root/proof/plan.json")" --arg tree "$(jq -r .tree "$root/proof/plan.json")" '.source==$rev and .tree==$tree and .scope==$mode and .attempted==$count and (.rows|length)==$count and ([.rows[].id]|unique|length)==$count and .product_hashes_unchanged and .accepted and all(.rows[];.accepted==true)' "$receipt/result.json"
