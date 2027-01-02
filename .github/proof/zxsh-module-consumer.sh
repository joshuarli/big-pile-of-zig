#!/usr/bin/env bash
set -euo pipefail
root=$1 scope=$2 driver=$3 current=$4 head=$5
e="$root/evidence/module"
mkdir "$e"
record() {
    local name=$1 rc=0; shift
    "$@" >"$e/$name.stdout" 2>"$e/$name.stderr" || rc=$?
    printf '%s\n' "$rc" >"$e/$name.status"
}
checkout() {
    test "$(git -C "$1" rev-parse HEAD)" = "$2"
    test "$(git -C "$1" rev-parse HEAD^{tree})" = "$3"
    test -z "$(git -C "$1" status --porcelain --untracked-files=all)"
}
rev=$(jq -er .candidate_commit "$scope")
tree=$(jq -er .prospective_tree "$scope")
blrev=$(jq -er .buildlib.source "$scope")
bltree=$(jq -er .buildlib.tree "$scope")
checkout "$current" "$blrev" "$bltree"
checkout "$head" "$rev" "$tree"
command -v jaq >/dev/null # existing locked Buildlib setup action
test "$(git hash-object "$current/scripts/compare_zxsh.xsh")" = "$(jq -er .buildlib.comparator "$scope")"
test "$(git hash-object "$current/scripts/zxsh-differences.txt")" = "$(jq -er .buildlib.difference_list "$scope")"
test "$(git hash-object "$head/tests/gates/zxsh-module-graph/module-graph.xsh")" = "$(jq -er .donor.original_blob "$scope")"
printf '%s\n' "$rev" "$tree" >"$e/head.source"
printf '%s\n' "$blrev" "$bltree" >"$e/buildlib.source"
git -C "$current" ls-tree -r HEAD >"$e/buildlib.tree"
cp "$current/scripts/zxsh-differences.txt" "$e/buildlib-differences.txt"
cp "$head/tests/gates/zxsh-module-graph/module-graph.xsh" "$e/old-donor.xsh"
product="$RUNNER_TEMP/zxsh-module-consumer-product"
cache="$RUNNER_TEMP/zxsh-module-buildlib-cache"
mkdir "$product" "$cache"
(
    cd "$head"
    ./zig version | tee "$e/zig.version"
    grep -Fxq 0.17.1 "$e/zig.version"
    # Separate exact consumer product: no verification feature and no stripping.
    ./zig build zxsh-build -j2 -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe \
      "-Dzxsh-source-revision=$rev" --prefix "$product" --summary all 2>&1 | tee "$e/consumer-build.log"
    test "$("$product/bin/zxsh" --version)" = "xsh 0.0.1 ($rev)"
    record unit-zxsh ./zig build test-unit-zxsh -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe -j2 --summary all
    record unit-rootfs ./zig build test-unit-rootfs -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe -j2 --summary all
)
mkdir "$e/products"
for name in zxsh zxsht xsh-test-helper; do
    exe="$product/bin/$name"
    readelf -h "$exe" >"$e/$name.elf-header"
    readelf -l "$exe" >"$e/$name.elf-segments"
    readelf -d "$exe" >"$e/$name.elf-dynamic"
    grep -q 'Advanced Micro Devices X86-64' "$e/$name.elf-header"
    ! grep -q INTERP "$e/$name.elf-segments"
    ! grep -q NEEDED "$e/$name.elf-dynamic"
    cp "$exe" "$e/products/"
done
(cd "$product/bin"; sha256sum zxsh zxsht xsh-test-helper) >"$e/products.sha256"
(cd "$current"; RUNNER_TEMP="$cache" sh bootstrap/xsh-products "$e/rust.json") >"$e/rust.env"
test "$(wc -l <"$e/rust.env")" = 2
grep -Ex 'XSH=/[^[:space:]]+' "$e/rust.env" >/dev/null
grep -Ex 'XSHT=/[^[:space:]]+' "$e/rust.env" >/dev/null
rust_xsh=$(sed -n 's/^XSH=//p' "$e/rust.env")
rust_xsht=$(sed -n 's/^XSHT=//p' "$e/rust.env")
printf '%s  %s\n' "$(jq -er .buildlib.xsh_sha256 "$scope")" "$rust_xsh" \
  "$(jq -er .buildlib.xsht_sha256 "$scope")" "$rust_xsht" | sha256sum -c -
jq -e --arg rev "$(jq -er .buildlib.runtime "$scope")" '.source==$rev and .build=="release" and .target=="x86_64-unknown-linux-musl" and .linkage=="static" and .patch=="none"' "$e/rust.json"
jq -Rsc 'split("\n")|map(select(length>0))' "$driver/zxsh-module-buildlib-ids.txt" >"$e/module-ids.json"
for suite in src/buildlib/xsh tests/xsh; do
    (cd "$current/$suite"; files=(./*_test.xsh); "$rust_xsht" test --list-json "${files[@]}") >"$e/list-${suite//\//-}.json"
done
# Run original donor and focused consumer with exact isolated pairs and real aliases.
for arm in rust head; do
    w="$RUNNER_TEMP/zxsh-module-$arm"
    mkdir -p "$w"/{pair,home,tmp,donor}
    if [[ "$arm" == rust ]]; then
        cp "$rust_xsh" "$w/pair/xsh"; cp "$rust_xsht" "$w/pair/xsht"
        cmp "$rust_xsh" "$w/pair/xsh"; cmp "$rust_xsht" "$w/pair/xsht"
    else
        for name in xsh zxsh; do cp "$product/bin/zxsh" "$w/pair/$name"; cmp "$product/bin/zxsh" "$w/pair/$name"; done
        cp "$product/bin/zxsht" "$w/pair/xsht"; cmp "$product/bin/zxsht" "$w/pair/xsht"
        cp "$product/bin/xsh-test-helper" "$w/pair/xsh-test-helper"; cmp "$product/bin/xsh-test-helper" "$w/pair/xsh-test-helper"
    fi
    git clone --quiet "$current" "$w/repo"
    checkout "$w/repo" "$blrev" "$bltree"
    mkdir -p "$w/repo/.work/tmp"
    cp "$e/old-donor.xsh" "$w/donor/module-graph.xsh"
    (
        cd "$w/donor"
        record "$arm-old-donor" env -u XSH -u XSHT PATH="$w/pair:$PATH" HOME="$w/home" XDG_CACHE_HOME="$w/home/.cache" TMPDIR="$w/tmp" LC_ALL=C.UTF-8 TZ=UTC \
            "$w/pair/xsht" test --jobs 1 --events-jsonl "$e/$arm-old-donor.events.jsonl" ./module-graph.xsh
    )
    (
        cd "$w/repo"
        record "$arm-tool" env -u XSH -u XSHT HOME="$w/home" XDG_CACHE_HOME="$w/home/.cache" TMPDIR="$w/tmp" LC_ALL=C.UTF-8 TZ=UTC "$w/pair/xsht" module-graph --root src/buildlib/xsh --entry tool_install.xsh --format json
        record "$arm-package" env -u XSH -u XSHT HOME="$w/home" XDG_CACHE_HOME="$w/home/.cache" TMPDIR="$w/tmp" LC_ALL=C.UTF-8 TZ=UTC "$w/pair/xsht" module-graph --root . --entry scripts/package_xsh.xsh --format json
        cd tests/xsh
        record "$arm-nested" env -u XSH -u XSHT PATH="$w/pair:$PATH" HOME="$w/home" XDG_CACHE_HOME="$w/home/.cache" TMPDIR="$w/repo/.work/tmp" LC_ALL=C.UTF-8 TZ=UTC \
          "$w/pair/xsht" test --jobs 1 --events-jsonl "$e/$arm-nested.events.jsonl" --exact-ids-file "$e/module-ids.json"
    )
done
# Stock direct controls, original donor sources verbatim, synthetic outside source only.
w="$RUNNER_TEMP/zxsh-module-direct"
mkdir -p "$w"/{cycle,outer/root,outer/outside,home,tmp}
printf 'use a\nprint a.value()\n' >"$w/cycle/main.xsh"
printf '##! A module of the fixture.\nuse b\n## The value.\nexport pure value() -> Str { "a" }\n' >"$w/cycle/a.xsh"
printf '##! A module of the fixture.\nuse a\n## The value.\nexport pure value() -> Str { "b" }\n' >"$w/cycle/b.xsh"
printf 'use beside\n' >"$w/outer/outside/tool"
printf '##! A module of the fixture.\n\n## The value.\nexport pure value() -> Str { "outside" }\n' >"$w/outer/outside/beside.xsh"
printf 'print 1\n' >"$w/outer/root/plain.xsh"
printf 'use tool\n' >"$w/outer/root/transitive.xsh"
ln -s plain.xsh "$w/outer/root/alias.xsh"
ln -s ../outside/tool "$w/outer/root/tool.xsh"
printf '%s\n' "$w" >"$e/direct-root"
find "$w"/cycle "$w"/outer -type f -print0 | sort -z | xargs -0 sha256sum >"$e/direct-inputs.sha256"
mkdir "$e/direct-inputs"
cp -a "$w/cycle" "$w/outer" "$e/direct-inputs/"
for arm in rust head; do
    pair="$RUNNER_TEMP/zxsh-module-$arm/pair"
    mkdir "$w/home-$arm" "$w/tmp-$arm"
    record "$arm-cycle-graph" env -i PATH="$pair:/usr/bin:/bin" HOME="$w/home-$arm" TMPDIR="$w/tmp-$arm" LC_ALL=C.UTF-8 TZ=UTC timeout 120         "$pair/xsht" module-graph --root "$w/cycle" --entry=main.xsh
    record "$arm-cycle-run" env -i PATH="$pair:/usr/bin:/bin" HOME="$w/home-$arm" TMPDIR="$w/tmp-$arm" LC_ALL=C.UTF-8 TZ=UTC timeout 120         "$pair/xsh" "$w/cycle/main.xsh"
    record "$arm-external-graph" env -i PATH="$pair:/usr/bin:/bin" HOME="$w/home-$arm" TMPDIR="$w/tmp-$arm" LC_ALL=C.UTF-8 TZ=UTC timeout 120         "$pair/xsht" module-graph --root "$w/outer/root" --entry=tool.xsh
    record "$arm-transitive-graph" env -i PATH="$pair:/usr/bin:/bin" HOME="$w/home-$arm" TMPDIR="$w/tmp-$arm" LC_ALL=C.UTF-8 TZ=UTC timeout 120         "$pair/xsht" module-graph --root "$w/outer/root" --entry=transitive.xsh
    record "$arm-contained-graph" env -i PATH="$pair:/usr/bin:/bin" HOME="$w/home-$arm" TMPDIR="$w/tmp-$arm" LC_ALL=C.UTF-8 TZ=UTC timeout 120         "$pair/xsht" module-graph --root "$w/outer/root" --entry=alias.xsh --format json
done
b293="$(cat "$root/evidence/base/oracle")/target/x86_64-unknown-linux-musl/verification/xsh"
printf '%s  %s\n' "$(jq -er .reference.verification_products_sha256.xsh "$scope")" "$b293" | sha256sum -c -
mkdir "$w/home-b293" "$w/tmp-b293"
record b293-cycle-run env -i PATH=/usr/bin:/bin HOME="$w/home-b293" TMPDIR="$w/tmp-b293" LC_ALL=C.UTF-8 TZ=UTC timeout 120 "$b293" "$w/cycle/main.xsh"
sha256sum -c "$e/direct-inputs.sha256"
# The proposed 11-case donor is not an admitted oracle. A separate reviewed
# successor can execute it only after actual accepted upstream products exist.
jq -n --arg rev "$(jq -er .donor.new_candidate "$scope")" --arg blob "$(jq -er .donor.proposed_fixture "$scope")"     '{disposition:"not-admitted-unexecuted",candidate:$rev,fixture:$blob,selected:11,executed:0,strict_release_qualified:false,merge_authorized:false}' >"$e/revised-donor-status.json"
# Use the current consumer's unchanged bootstrap to acquire the published
# f95 triplet. Its fixed lock and pinned archive/product hashes authorize only
# the existing opt-in baseline, never a new release or consumer pin.
while IFS=$'\t' read -r path blob; do
    test "$(git hash-object "$current/$path")" = "$blob"
done < <(jq -er '.buildlib.f95_input_blobs|to_entries[]|[.key,.value]|@tsv' "$scope")
f95cache="$RUNNER_TEMP/zxsh-module-f95-cache"
mkdir "$f95cache"
(cd "$current"; env -u BUILDLIB_CPUINFO -u BUILDLIB_ZXSH_RELEASE_ASSET RUNNER_TEMP="$f95cache" \
    sh bootstrap/zxsh-products "$e/f95.json") >"$e/f95.env"
test "$(wc -l <"$e/f95.env")" = 2
grep -Ex 'XSH=/[^[:space:]]+' "$e/f95.env" >/dev/null
grep -Ex 'XSHT=/[^[:space:]]+' "$e/f95.env" >/dev/null
f95_xsh=$(sed -n 's/^XSH=//p' "$e/f95.env")
f95_xsht=$(sed -n 's/^XSHT=//p' "$e/f95.env")
test "$f95_xsht" = "$(dirname "$f95_xsh")/zxsht"
test "$f95_xsh" = "$(dirname "$f95_xsh")/zxsh"
jq -e --slurpfile scope "$scope" '. == $scope[0].buildlib.f95' "$e/f95.json" >/dev/null
f95_hashes() {
    while IFS=$'\t' read -r name digest; do
        printf '%s  %s\n' "$digest" "$(dirname "$f95_xsh")/$name"
    done < <(jq -er '.buildlib.f95.sha256|to_entries[]|[.key,.value]|@tsv' "$scope") | sha256sum -c -
}
f95_hashes >"$e/f95-before.sha256-control"
# Run the unchanged comparator once for each comparison, on the same host.
# Separate homes, caches and temp roots; preserve the full baseline and
# candidate raw outcomes even if the baseline discovers a new mismatch.
for comparison in f95 head; do
    compare_home="$RUNNER_TEMP/module-compare-$comparison-home"
    mkdir "$compare_home"
    other_xsh="$f95_xsh"; other_xsht="$f95_xsht"
    if [[ "$comparison" == head ]]; then
        other_xsh="$product/bin/zxsh"; other_xsht="$product/bin/zxsht"
    fi
    capture_rc=0
    env -u XSH -u XSHT -u XSH_MODULE_PATH HOME="$compare_home" XDG_CACHE_HOME="$compare_home/.cache" LC_ALL=C.UTF-8 TZ=UTC \
        bash "$driver/zxsh-module-compare-capture.sh" "$RUNNER_TEMP/module-compare-$comparison-tmp" "$e/compare-$comparison" \
        "$rust_xsh" "$current/scripts/compare_zxsh.xsh" -- "$rust_xsh" "$rust_xsht" "$other_xsh" "$other_xsht" || capture_rc=$?
    printf '%s\n' "$capture_rc" >"$e/compare-$comparison.capture-exit"
done
f95_hashes >"$e/f95-after.sha256-control"
printf '%s  %s\n' "$(jq -er .buildlib.xsh_sha256 "$scope")" "$rust_xsh" \
    "$(jq -er .buildlib.xsht_sha256 "$scope")" "$rust_xsht" | sha256sum -c - >"$e/rust-after.sha256-control"
checkout "$current" "$blrev" "$bltree"
checkout "$head" "$rev" "$tree"
command -v jaq >/dev/null # existing locked Buildlib setup action
(cd "$product/bin"; sha256sum -c "$e/products.sha256")
