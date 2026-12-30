#!/usr/bin/env bash
set -euo pipefail
mode=$1
case "$mode" in spread|cache) ;; *) exit 2 ;; esac
root=/srv/bpoz-q
fixture=bpoz-linux-fixtures
checkout="$root/bpoz"
evidence="$root/evidence"
proof="$root/pattern-proof"
ref_receipt="$checkout/apps/zxsh/compat/inventory/linux-x86-64-musl/b29303014216eda9e3ec3625f37d1b89d9003c34/reference.json"
oracle="$checkout/.work/tmp/xsh-oracle/zxsh-reference-$(sha256sum "$ref_receipt" | cut -d' ' -f1)"
refbin="$oracle/target/x86_64-unknown-linux-musl/verification"
bin="$checkout/zig-out/bin"
# The common replay fixture/admission owns this exact label and process.
label="${GITHUB_RUN_ID:?}.${GITHUB_RUN_ATTEMPT:?}.mapper"
id=$(cat "$evidence/fixture.id")
[[ "$id" =~ ^[0-9a-f]{64}$ ]]
test "$(docker inspect --format '{{.Id}} {{.Name}} {{index .Config.Labels "org.laputa.zxsh-proof"}}' "$id")" = "$id /$fixture $label"
(cd "$bin"; sha256sum -c "$evidence/products.sha256")
(cd "$refbin"; sha256sum -c "$evidence/reference-products.sha256")
rev=9ad594730c90b181fdb5d8577b4d7c68a2dcfd5e
tree=3ec92a61ba363d6cfa3023bd344c5071229c0059
zxsh=6e61f10792313be65305045abb19f258498aba3ed5df9fea9aea45fb9702d04b
zxsht=dc8dd3daa03f9a32d294afff42dda11c272cede3f60475b901de73c707af6e3c
helper=fe0eaa18e7b8a11eca55fe386276f1f7e4e11128395c0d541a3cfe32d5626cff
printf '%s  %s\n' "$zxsh" "$bin/zxsh" "$zxsht" "$bin/zxsht" "$helper" "$bin/xsh-test-helper" | sha256sum -c -
work="$root/replay-work/pattern-$mode"
receipt="$evidence/pattern-$mode"
sudo test ! -e "$work" && sudo test ! -L "$work"
test ! -e "$receipt" && test ! -L "$receipt"
status=0
docker exec --user 1000:1000 --workdir "$checkout" --env HOME=/home/compat \
  --env XSH_PREPARED_CACHE=off --env LC_ALL=C "$id" sh -ec '
    test "$(id -u):$(id -g)" = 1000:1000
    grep -Eq "^CapEff:[[:space:]]+0000000000000000$" /proc/self/status
    test "$(git -C "$2" rev-parse HEAD)" = "$7"
    test "$(git -C "$2" rev-parse HEAD^{tree})" = "$8"
    test "$(git -C "$3" rev-parse HEAD)" = b29303014216eda9e3ec3625f37d1b89d9003c34
    test "$(git -C "$2" status --porcelain --untracked-files=all)" = ""
    test "$(git -C "$3" status --porcelain --untracked-files=all)" = ""
    test "$(stat -c "%a %u:%g" /srv/bpoz-q/replay-work)" = "700 1000:1000"
    umask 0022
    case "$1" in
      spread) exec flock .work/zxsh-parity-fixture.lock python3.15 -I -B "$4/direct-gates.py" spread "$2" "$3" "$4" "$5" ;;
      cache) exec flock .work/zxsh-parity-fixture.lock "$6/xsh" "$4/text-pattern-replay.xsh" -- "$2/zig-out/bin" "$6" "$4/text-pattern-selection.json" "$3/tests/xsh/string-patterns.xsh" "$5" "$7" "$8" "$9" "${10}" "${11}" --cache-only ;;
      *) exit 2 ;;
    esac
  ' zxsh-pattern "$mode" "$checkout" "$oracle" "$proof" "$work" "$refbin" "$rev" "$tree" "$zxsh" "$zxsht" "$helper" \
  >"$evidence/pattern-$mode.stdout" 2>"$evidence/pattern-$mode.stderr" || status=$?
printf '%s\n' "$status" >"$evidence/pattern-$mode.status"
cat "$evidence/pattern-$mode.stdout" "$evidence/pattern-$mode.stderr"
# Preserve the private test subtree only after exit. No permission widening in the fixture.
if sudo test -e "$work" || sudo test -L "$work"; then
    sudo test -d "$work" && sudo test ! -L "$work"
    test -z "$(sudo find "$work" ! -type f ! -type d -print -quit)"
    sudo cp -a -- "$work" "$receipt"
    sudo chown -hR "$(id -u):$(id -g)" "$receipt"
    test -d "$receipt" && test ! -L "$receipt"
    test -z "$(find "$receipt" ! -type f ! -type d -print -quit)"
    find "$receipt" -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum >"$evidence/pattern-$mode.sha256"
else
    : >"$evidence/pattern-$mode.sha256"
fi
sha256sum "$evidence/pattern-$mode.stdout" "$evidence/pattern-$mode.stderr" "$evidence/pattern-$mode.status" >>"$evidence/pattern-$mode.sha256"
(cd "$bin"; sha256sum -c "$evidence/products.sha256")
(cd "$refbin"; sha256sum -c "$evidence/reference-products.sha256")
docker exec --user 1000:1000 "$id" sh -ec '
    test "$(git -C "$1" status --porcelain --untracked-files=all)" = ""
    test "$(git -C "$2" status --porcelain --untracked-files=all)" = ""
  ' zxsh-pattern-source "$checkout" "$oracle"
test "$status" = 0
case "$mode" in
  spread)
    jq -e --arg rev "$rev" --arg tree "$tree" '.source==$rev and .tree==$tree and .scope=="spread" and (.rows|length)==85 and ([.rows[].id]|unique|length)==85 and .strict_count==78 and .refusal_only_count==6 and .characterized_hold_count==1 and all(.rows[];.accepted==true) and .accepted_gate==true and .product_hashes_unchanged==true' "$receipt/result.json"
    test "$(wc -l < "$receipt/rows.jsonl")" = 85
    ;;
  cache)
    jq -e --arg rev "$rev" --arg tree "$tree" --arg zxsh "$zxsh" --arg zxsht "$zxsht" --arg helper "$helper" '.source==$rev and .tree==$tree and .products.zxsh==$zxsh and .products.zxsht==$zxsht and .products.helper==$helper and .cache_only==true and .cache_row=="original-01" and .cache_ok==true and .original_native_repeated==false and .direct_repeated==false and .lint_repeated==false' "$receipt/result.json"
    jq -e '.ok==true and .off=="disabled" and .cold=="miss" and .unchanged=="hit" and .cache_files>0 and .unchanged_bytes==true and .cache_mode==448' "$receipt/cache/result.json"
    cmp "$receipt/cache/cold-cache.json" "$receipt/cache/warm-cache.json"
    ;;
esac
