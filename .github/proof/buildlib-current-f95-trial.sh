#!/usr/bin/env bash
# One exact consumer proof. No source build or consumer lock modifications.
set -euo pipefail
test "$#" -eq 4
buildlib=$(realpath "$1")
candidate=$(realpath "$2")
package_zip=$(realpath "$3")
out=$4
mkdir -p "$out"
out=$(realpath "$out")
producer=f95f0d4047e7d72aabe1813d836346b7701e498c
producer_tree=56921361d23e935d4cfc64c0764e745175f2ffc9
target=b29303014216eda9e3ec3625f37d1b89d9003c34
source=03db65ffba87e79d87d8baa8cd0d95d4f1dc4bbc
source_tree=5bdaa0fc49507c825e2fd1e22f2683c1d5987595
rust_source=1e120b4f4ded33c6279bcdfa881cb00241e5298c
package_sha=443ed5c233e686e4986540a1f71564347d391ed0c79bc05545b2178048119901
archive_sha=635a23e4bd7f023c34ad050e6828c115ad929490900019ec2463cc0a378ecf92
artifact_name=zxsh-experimental-f95f0d4047e7d72aabe1813d836346b7701e498c-x86_64-linux-musl.tar.gz
test "$(uname -s):$(uname -m)" = Linux:x86_64
test "$(id -u)" -ne 0
test "$(git -C "$buildlib" rev-parse HEAD)" = "$source"
test "$(git -C "$buildlib" rev-parse HEAD^{tree})" = "$source_tree"
test "$(git -C "$candidate" rev-parse HEAD)" = "$producer"
test "$(git -C "$candidate" rev-parse HEAD^{tree})" = "$producer_tree"
test -z "$(git -C "$buildlib" status --porcelain --untracked-files=all)"
test -z "$(git -C "$candidate" status --porcelain --untracked-files=all)"
printf '%s\n' "$source" > "$out/buildlib-source"
printf '%s\n' "$source_tree" > "$out/buildlib-tree"
printf '%s\n' "$producer" > "$out/candidate-source"
printf '%s\n' "$producer_tree" > "$out/candidate-tree"
uname -a > "$out/host"
id > "$out/user"
mkdir "$out/receipts"
cp "$buildlib/bootstrap/zxsh.lock" "$out/receipts/zxsh.lock"
cp "$buildlib/bootstrap/xsh-runtime.lock" "$out/receipts/xsh-runtime.lock"
cp "$buildlib/bootstrap/xsht-runtime.lock" "$out/receipts/xsht-runtime.lock"
cp "$buildlib/scripts/zxsh-differences.txt" "$out/receipts/zxsh-differences.txt"
for item in \
 "76aa2f3d6b612bc979917df7fe92e2db7275090d bootstrap/zxsh.lock" \
 "9300bd259c3ad7615a2470b82e0aa9911b048b3c bootstrap/xsh-runtime.lock" \
 "fbbf4926e55d56c317d8c280bcc2360a6d284634 bootstrap/xsht-runtime.lock" \
 "5248f0a327f38678670ffefb661c0055147468e1 scripts/zxsh-differences.txt" \
 "a80fab2a0862bef047e984ed4cda51566136bb84 scripts/compare_zxsh.xsh"; do
    read -r blob path <<<"$item"
    test "$(git -C "$buildlib" hash-object "$path")" = "$blob"
    printf '%s  %s\n' "$blob" "$path" >>"$out/receipts/input-git-blobs"
done
printf '%s  %s\n' "$package_sha" "$package_zip" | sha256sum -c - >"$out/receipts/package-zip.sha256"
unzip -tq "$package_zip" >"$out/receipts/package-zip-crc"
unzip -p "$package_zip" archive.json >"$out/receipts/archive.json"
unzip -p "$package_zip" manifest.json >"$out/receipts/manifest.json"
jq -e --arg producer "$producer" --arg tree "$producer_tree" --arg target "$target" --arg archive "$artifact_name" --arg sha "$archive_sha" '
    .schema == 1 and .state == "staged-only" and .source == $producer and .tree == $tree and
    .xsh == $target and .archive == $archive and .bytes == 58023545 and .sha256 == $sha and
    .run == "52535431224" and .attempt == "1" and
    .fixture == "oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f"
' "$out/receipts/archive.json" >/dev/null
jq -e --arg producer "$producer" --arg target "$target" '
    .version == ("experimental-"+$producer) and .xsh == $target and .target == "x86_64-linux-musl" and
    .native_tests == false and .optimize == "ReleaseSafe" and .cpu == "x86-64-v3+aes+pclmul+adx"
' "$out/receipts/manifest.json" >/dev/null
work=$(mktemp -d "$RUNNER_TEMP/buildlib-current-f95.XXXXXXXX")
cleanup() { rm -rf -- "$work"; }
trap cleanup EXIT
unzip -p "$package_zip" "$artifact_name" >"$work/archive.tar.gz"
test "$(stat -c %s "$work/archive.tar.gz")" -eq 58023545
printf '%s  %s\n' "$archive_sha" "$work/archive.tar.gz" | sha256sum -c - >"$out/receipts/inner-archive.sha256"
python3 -I "$candidate/scripts/zxsh-experimental.py" unpack "$work/archive.tar.gz" "$work/zig" \
    --sha256 "$archive_sha" --revision "$producer" --xsh "$target"
for name in zxsh zxsht xsh-test-helper; do
    printf '%s  %s\n' "$(jq -er --arg name "$name" '.sha256[$name]' "$out/receipts/manifest.json")" "$work/zig/$name" | sha256sum -c -
done
mkdir -p "$buildlib/.work/tmp"
"$buildlib/bootstrap/xsh-products" "$out/receipts/rust-products.json" >"$work/rust-products.env"
. "$work/rust-products.env"
jq -e --arg source "$rust_source" '
 .source == $source and .build == "release" and .target == "x86_64-unknown-linux-musl" and .linkage == "static" and .patch == "none" and
 .sha256.xsh == "d1f1127e573f18a03a74adcb113183d681f888260be65e16df3b9751e38e9b65" and
 .sha256.xsht == "35bcf804651ef11dc349eb30c8fa6714114c7055e80d8184e0312b8e3ed43231"
' "$out/receipts/rust-products.json" >/dev/null
printf '%s  %s\n' d1f1127e573f18a03a74adcb113183d681f888260be65e16df3b9751e38e9b65 "$XSH" \
  35bcf804651ef11dc349eb30c8fa6714114c7055e80d8184e0312b8e3ed43231 "$XSHT" | sha256sum -c -
"$XSH" --version >"$out/receipts/rust-version"
"$work/zig/zxsh" --version >"$out/receipts/candidate-version"
grep -F "$rust_source" "$out/receipts/rust-version" >/dev/null
grep -F "$producer" "$out/receipts/candidate-version" >/dev/null
for pair in "rust-xsh $XSH" "rust-xsht $XSHT" "zxsh $work/zig/zxsh" "zxsht $work/zig/zxsht" "xsh-test-helper $work/zig/xsh-test-helper"; do
    read -r label binary <<<"$pair"
    elf="$out/receipts/elf-$label"
    readelf -h -l -d "$binary" >"$elf"
    grep -F 'Advanced Micro Devices X86-64' "$elf" >/dev/null
    if grep -Eq '^[[:space:]]*INTERP|[(]NEEDED[)]' "$elf"; then
        echo "not static: $label" >&2; exit 1
    fi
done
# Same final command Make's compare-zxsh invokes, with the sealed package paths instead
# of bootstrap/zxsh-products (which would compile a fresh candidate).
compare_status=0
(cd "$buildlib" && TMPDIR="$buildlib/.work/tmp" "$XSH" "$buildlib/scripts/compare_zxsh.xsh" -- "$XSH" "$XSHT" "$work/zig/zxsh" "$work/zig/zxsht") \
  >"$out/compare.stdout" 2>"$out/compare.stderr" || compare_status=$?
printf '%s\n' "$compare_status" >"$out/compare.status"
cat "$out/compare.stdout" "$out/compare.stderr"
# Observe the graph call Buildlib actually requires and the native package tests.
# The direct graph uses Buildlib's real tool_install module/import closure.
# Paired aliases follow compare_zxsh.xsh's paired(), not feature shims.
mkdir "$work/rust-pair" "$work/zig-pair"
cp "$XSH" "$work/rust-pair/xsh"
cp "$XSHT" "$work/rust-pair/xsht"
cp "$work/zig/zxsh" "$work/zig-pair/xsh"
cp "$work/zig/zxsh" "$work/zig-pair/zxsh"
cp "$work/zig/zxsht" "$work/zig-pair/xsht"
for arm in rust zig; do
    mkdir "$work/$arm-home" "$work/$arm-tmp" "$out/$arm"
    pair="$work/$arm-pair"
    status=0
    HOME="$work/$arm-home" TMPDIR="$work/$arm-tmp" "$pair/xsht" module-graph \
        --root "$buildlib/src/buildlib/xsh" --entry tool_install.xsh --format json \
        >"$out/$arm/module-graph.stdout" 2>"$out/$arm/module-graph.stderr" || status=$?
    printf '%s\n' "$status" >"$out/$arm/module-graph.status"
    status=0
    (cd "$buildlib/tests/xsh" && HOME="$work/$arm-home" TMPDIR="$work/$arm-tmp" "$pair/xsht" test \
        --jobs 1 --events-jsonl "$out/$arm/package.events.jsonl" ./package_test.xsh) \
        >"$out/$arm/package.stdout" 2>"$out/$arm/package.stderr" || status=$?
    printf '%s\n' "$status" >"$out/$arm/package.status"
    printf 'module-graph %s status: ' "$arm"; cat "$out/$arm/module-graph.status"
    printf 'package native test %s status: ' "$arm"; cat "$out/$arm/package.status"
done
graph_match=no
if [[ "$(cat "$out/rust/module-graph.status")" = 0 && "$(cat "$out/zig/module-graph.status")" = 0 ]]; then
    jq -e --arg revision "$rust_source" '.schema_version==1 and .runtime_revision==$revision and (.modules|length)>0' "$out/rust/module-graph.stdout" >/dev/null
    jq -e --arg revision "$producer" '.schema_version==1 and .runtime_revision==$revision and (.modules|length)>0' "$out/zig/module-graph.stdout" >/dev/null
    jq -S 'del(.runtime_revision)' "$out/rust/module-graph.stdout" >"$out/rust/module-graph.normalized"
    jq -S 'del(.runtime_revision)' "$out/zig/module-graph.stdout" >"$out/zig/module-graph.normalized"
    if cmp -s "$out/rust/module-graph.normalized" "$out/zig/module-graph.normalized"; then graph_match=yes; fi
fi
printf '%s\n' "$graph_match" >"$out/graph-match"
test -z "$(git -C "$buildlib" status --porcelain --untracked-files=all)"
# Preserve the original comparison status and separate direct outcomes in artifacts.
test "$compare_status" = 0 && test "$graph_match" = yes && \
  test "$(cat "$out/rust/package.status")" = 0 && test "$(cat "$out/zig/package.status")" = 0
