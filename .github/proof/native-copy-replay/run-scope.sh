#!/usr/bin/env bash
set -euo pipefail
mode=$1
case "$mode" in module|structural|applet) ;; *) exit 2 ;; esac
root=/srv/bpoz-q
fixture=bpoz-linux-fixtures
checkout="$root/bpoz"
receipt="$root/evidence"
driver="$root/replay-driver"
reference="$checkout/apps/zxsh/compat/inventory/linux-x86-64-musl/b29303014216eda9e3ec3625f37d1b89d9003c34/reference.json"
oracle="$checkout/.work/tmp/xsh-oracle/zxsh-reference-$(sha256sum "$reference" | cut -d' ' -f1)"
label="${GITHUB_RUN_ID:?}.${GITHUB_RUN_ATTEMPT:?}.mapper"
id=$(cat "$receipt/fixture.id")
[[ "$id" =~ ^[0-9a-f]{64}$ ]]
test "$(docker inspect --format '{{.Id}} {{.Name}} {{index .Config.Labels "org.laputa.zxsh-proof"}}' "$id")" = "$id /$fixture $label"
(cd "$checkout/zig-out/bin"; sha256sum -c "$receipt/products.sha256")
(cd "$oracle/target/x86_64-unknown-linux-musl/verification"; sha256sum -c "$receipt/reference-products.sha256")
work="$root/replay-work/$mode"
sudo test ! -e "$work" && sudo test ! -L "$work"
status=0
docker exec --user 1000:1000 --workdir "$checkout" \
  --env HOME=/home/compat --env "XSH_REPO=$oracle" \
  --env "ZXSH_PARITY_EXECUTION=linux-x86-64-fixture:$fixture" \
  "$id" sh -ec '
      test "$(id -u):$(id -g)" = 1000:1000
      grep -Eq "^CapEff:[[:space:]]+0000000000000000$" /proc/self/status
      git -C "$XSH_REPO" rev-parse --git-dir >/dev/null
      python3.15 -I -c "import ssl; assert ssl.OPENSSL_VERSION.startswith(\"Rustls \"), ssl.OPENSSL_VERSION"
      openssl version >&2
      umask 0022
      mkdir -p .work
      exec flock .work/zxsh-parity-fixture.lock python3.15 -I "$1/replay.py" "$2" "$3" "$XSH_REPO" "$1" "$4"
    ' zxsh-mapper "$driver" "$mode" "$checkout" "$root/replay-work/$mode" \
    >"$receipt/$mode.stdout" 2>"$receipt/$mode.stderr" || status=$?
printf '%s\n' "$status" >"$receipt/$mode.status"
cat "$receipt/$mode.stdout" "$receipt/$mode.stderr"
# The test's parent remains private 0700 UID1000 throughout execution.
# After the docker exec exits, copy only this exact owned subtree to the
# host-owned receipt. Never widen permissions on the live fixture area.
if sudo test -e "$work" || sudo test -L "$work"; then
    sudo test -d "$work" && sudo test ! -L "$work"
    test -z "$(sudo find "$work" ! -type f ! -type d -print -quit)"
    test ! -e "$receipt/$mode" && test ! -L "$receipt/$mode"
    sudo cp -a -- "$work" "$receipt/$mode"
    sudo chown -hR "$(id -u):$(id -g)" "$receipt/$mode"
    test -d "$receipt/$mode" && test ! -L "$receipt/$mode"
    test -z "$(find "$receipt/$mode" ! -type f ! -type d -print -quit)"
    find "$receipt/$mode" -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum >"$receipt/$mode.sha256"
else
    : >"$receipt/$mode.sha256"
fi
sha256sum "$receipt/$mode.stdout" "$receipt/$mode.stderr" "$receipt/$mode.status" >>"$receipt/$mode.sha256"
(cd "$checkout/zig-out/bin"; sha256sum -c "$receipt/products.sha256")
(cd "$oracle/target/x86_64-unknown-linux-musl/verification"; sha256sum -c "$receipt/reference-products.sha256")
docker exec --user 1000:1000 "$id" sh -ec '
    test "$(git -C "$1" status --porcelain --untracked-files=all)" = ""
    test "$(git -C "$2" status --porcelain --untracked-files=all)" = ""
' zxsh-source-check "$checkout" "$oracle"
if test "$mode" = structural; then
    jq -e '.diagnostic_partial_accepted==true and .partial.attempted==51 and .partial.intended_required==47 and .partial.intended_passed==47 and (.partial.known_attempted|length)==4 and .partial.surprise_pass_reference.passed==true and .product_hashes_unchanged==true' "$receipt/$mode/result.json"
    jq -e '(.expected|length)==51 and (.actual|length)==51' "$receipt/$mode/dispositions.json"
elif test "$mode" = module; then
    jq -e '.diagnostic_partial_accepted==true and .partial.attempted==7 and .partial.intended_required==4 and .partial.intended_passed==4 and (.partial.known_attempted|length)==3' "$receipt/$mode/result.json"
fi
test "$status" = 0
jq -e --arg mode "$mode" '.scope==$mode and .status==0 and .passed_contract==true and .product_hashes_unchanged==true' "$receipt/$mode/result.json"
