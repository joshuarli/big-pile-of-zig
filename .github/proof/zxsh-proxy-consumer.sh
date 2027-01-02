#!/usr/bin/env bash
set -euo pipefail
root=$1 scope=$2 driver=$3 pinned=$4 current=$5
e="$root/evidence/consumer"
mkdir "$e"
record() {
    local name=$1 rc=0; shift
    "$@" >"$e/$name.log" 2>&1 || rc=$?
    printf '%s\n' "$rc" >"$e/$name.status"
    cat "$e/$name.log"
}
check_checkout() {
    test "$(git -C "$1" rev-parse HEAD)" = "$2"
    test -z "$(git -C "$1" status --porcelain --untracked-files=all)"
}
check_checkout "$pinned" "$(jq -er .buildlib.canonical.revision "$scope")"
check_checkout "$current" "$(jq -er .buildlib.current.revision "$scope")"
test "$(git -C "$current" rev-parse HEAD^{tree})" = "$(jq -er .buildlib.current.tree "$scope")"
for item in compare_blob:scripts/compare_zxsh.xsh differences_blob:scripts/zxsh-differences.txt install_blob:src/buildlib/xsh/install_test.xsh; do
    key=${item%%:*}; path=${item#*:}
    test "$(git hash-object "$current/$path")" = "$(jq -er --arg key "$key" '.buildlib.current[$key]' "$scope")"
done
command -v jaq >/dev/null  # provision only through the existing Buildlib setup action

for label in pinned current; do
    repo="$pinned"; [[ "$label" == pinned ]] || repo="$current"
    cache="$RUNNER_TEMP/zxsh-proxy-$label-cache"
    mkdir "$cache"
    (cd "$repo"; RUNNER_TEMP="$cache" sh bootstrap/xsh-products "$e/$label.rust.json") >"$e/$label.rust.env"
    test "$(wc -l <"$e/$label.rust.env")" = 2
    grep -Ex 'XSH=/[^[:space:]]+' "$e/$label.rust.env" >/dev/null
    grep -Ex 'XSHT=/[^[:space:]]+' "$e/$label.rust.env" >/dev/null
done
pinned_xsh=$(sed -n 's/^XSH=//p' "$e/pinned.rust.env")
rust_xsh=$(sed -n 's/^XSH=//p' "$e/current.rust.env")
rust_xsht=$(sed -n 's/^XSHT=//p' "$e/current.rust.env")
printf '%s  %s\n' "$(jq -er .buildlib.current.xsh_sha256 "$scope")" "$rust_xsh" \
    "$(jq -er .buildlib.current.xsht_sha256 "$scope")" "$rust_xsht" | sha256sum -c -
jq -e --arg rev "$(jq -er .buildlib.current.rust_revision "$scope")" '.source==$rev and .build=="release" and .target=="x86_64-unknown-linux-musl" and .linkage=="static" and .patch=="none"' "$e/current.rust.json"

# A separate list-only discovery checks the whole current comparator selection.
for suite in src/buildlib/xsh tests/xsh; do
    (cd "$current/$suite"; files=(./*_test.xsh); "$rust_xsht" test --list-json "${files[@]}") >"$e/current-${suite//\//-}.ids.json"
done
python3 -I -B - "$e" "$driver/zxsh-proxy-buildlib-ids.txt" "$scope" <<'PY'
import pathlib,json,sys
e=pathlib.Path(sys.argv[1]); expected=pathlib.Path(sys.argv[2]).read_text().splitlines()
ids=[]
for suite in ("src/buildlib/xsh","tests/xsh"):
    selected=json.loads((e/f"current-{suite.replace('/','-')}.ids.json").read_text())
    assert len(selected)==len(set(selected))
    ids.extend(suite+"/"+i.removeprefix("./") for i in selected)
assert len(ids)==len(set(ids))==json.load(open(sys.argv[3]))["buildlib"]["current"]["tests"] and sorted(ids)==expected
PY

# Unmodified actual canonical Buildlib gate and actual current comparator;
# no runtime pins, expected-difference lists, or product binaries are edited.
for arm in base head; do
    src="$root/$arm"
    (
      cd "$src"
      record "$arm-canonical-buildlib" "$pinned_xsh" "$src/scripts/zxsh-buildlib-gate.xsh" -- "$pinned" "$src/zig-out/bin/zxsh" "$src/zig-out/bin/zxsht" "$e/pinned.rust.json" "$e/pinned.rust.env"
      record "$arm-current-buildlib" "$rust_xsh" "$current/scripts/compare_zxsh.xsh" -- "$rust_xsh" "$rust_xsht" "$src/zig-out/bin/zxsh" "$src/zig-out/bin/zxsht"
      record "$arm-http-integration" ./zig build test-integration -Dmodule=http -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe -j2 --summary all
      if [[ "$arm" == head ]]; then
        record head-proxy-selector ./zig test apps/zxsh/src/download_proxy.zig -target x86_64-linux-musl -O ReleaseSafe
        cd "$src/apps/zxsh"
        record head-proxy-host ../../zig build test-focused "-Dtest-filter=download proxy refuses a would-proxy HTTP initial or redirected hop before pool admission" -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe -j2 --summary all
      fi
    )
done

# Six actual native Buildlib install tests. Fresh clone, paired product
# names, HOME/TMPDIR per arm, no outcome rewriting or omitted cases.
for arm in rust base head; do
    work="$root/consumer-install-$arm"
    mkdir -p "$work"/{home,tmp,pair}
    git clone --quiet "$current" "$work/repo"
    check_checkout "$work/repo" "$(jq -er .buildlib.current.revision "$scope")"
    if [[ "$arm" == rust ]]; then
        cp "$rust_xsh" "$work/pair/xsh"; cp "$rust_xsht" "$work/pair/xsht"
        cmp "$rust_xsh" "$work/pair/xsh"; cmp "$rust_xsht" "$work/pair/xsht"
    else
        src="$root/$arm/zig-out/bin"
        cp "$src/zxsh" "$work/pair/xsh"; cp "$src/zxsht" "$work/pair/xsht"
        cp "$src/xsh-test-helper" "$work/pair/xsh-test-helper"
        cmp "$src/zxsh" "$work/pair/xsh"; cmp "$src/zxsht" "$work/pair/xsht"
        cmp "$src/xsh-test-helper" "$work/pair/xsh-test-helper"
    fi
    (
      cd "$work/repo/src/buildlib/xsh"
      record "$arm-install" env -i PATH="$PATH" LC_ALL=C.UTF-8 TZ=UTC HOME="$work/home" TMPDIR="$work/tmp" XSH_MODULE_PATH="$PWD" "$work/pair/xsht" test --events-jsonl "$e/$arm-install.events.jsonl" -j 1 ./install_test.xsh
      # New upstream Crabc rows are measured, not waived. Separate fresh homes
      # and temp trees keep these focused witnesses apart from the install case.
      mkdir "$work"/{crabc-home,crabc-tmp}
      record "$arm-crabc" env -i PATH="$PATH" LC_ALL=C.UTF-8 TZ=UTC HOME="$work/crabc-home" TMPDIR="$work/crabc-tmp" XSH_MODULE_PATH="$PWD" "$work/pair/xsht" test --events-jsonl "$e/$arm-crabc.events.jsonl" -j 1 ./crabc_test.xsh
    )
done

# Existing application witness: pooled env overlays and a real loopback
# redirect to the refused explicit HTTPS proxy. Rust and head must match
# exact prior stdout and server observations; base witness is install test.
for arm in rust head; do
    work="$root/consumer-application-$arm"
    mkdir -p "$work"/{home,tmp}
    exe="$rust_xsh"; [[ "$arm" == rust ]] || exe="$root/head/zig-out/bin/zxsh"
    (
      cd "$work"
      # The only server is this owned local child; no alternate transport.
      env -i PATH="$PATH" LC_ALL=C.UTF-8 TZ=UTC HOME="$work/home" TMPDIR="$work/tmp" "$exe" "$driver/redirect-server.xsh" >"$e/$arm-application-server.log" 2>"$e/$arm-application-server.err" &
      server=$!
      trap 'kill "$server" 2>/dev/null || true; wait "$server" 2>/dev/null || true' EXIT
      for ((i=0;i<100;i++)); do
        [[ -s redirect.port ]] && break
        sleep 0.1
      done
      test -s redirect.port
      rc=0
      env -i PATH="$PATH" LC_ALL=C.UTF-8 TZ=UTC HOME="$work/home" TMPDIR="$work/tmp" timeout 120 "$exe" "$driver/application-proxy.xsh" >"$e/$arm-application-client.log" 2>"$e/$arm-application-client.err" || rc=$?
      printf '%s\n' "$rc" >"$e/$arm-application-client.status"
      server_rc=0; wait "$server" || server_rc=$?
      printf '%s\n' "$server_rc" >"$e/$arm-application-server.status"
      trap - EXIT
      test ! -e one.out && test ! -e two.out && test ! -e three.out && test ! -e redirect.out
    )
done

check_checkout "$pinned" "$(jq -er .buildlib.canonical.revision "$scope")"
check_checkout "$current" "$(jq -er .buildlib.current.revision "$scope")"
for arm in base head; do (cd "$root/$arm/zig-out/bin"; sha256sum -c "$root/evidence/$arm/products.sha256"); done
