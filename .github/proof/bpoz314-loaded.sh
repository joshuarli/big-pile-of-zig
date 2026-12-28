#!/usr/bin/env bash
set -euo pipefail
test "$#" -eq 6
driver=$(realpath "$1")
reference=$(realpath "$2")
candidate_source=$(realpath "$3")
rust_zip=$(realpath "$4")
zig_zip=$(realpath "$5")
out=$6
source=a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35
tree=5a03b1b766cc8b6379b568dc2dea16c69929cd17
target=b29303014216eda9e3ec3625f37d1b89d9003c34
image=oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f
test "$(uname -s):$(uname -m)" = Linux:x86_64
test "$(git -C "$reference" rev-parse HEAD)" = "$target"
test "$(git -C "$reference" rev-parse HEAD^{tree})" = 0bc50ffddcef2dda4f770373a394a0fd36e72438
test -z "$(git -C "$reference" status --porcelain --untracked-files=all)"
test "$(git -C "$candidate_source" rev-parse HEAD)" = "$source"
test "$(git -C "$candidate_source" rev-parse HEAD^{tree})" = "$tree"
test -z "$(git -C "$candidate_source" status --porcelain --untracked-files=all)"
test "$(sed -n 1p "$reference/dev/images.lock")" = "$image"
mkdir "$out"
out=$(realpath "$out")
mkdir "$out/receipts"
printf '%s  %s\n' \
  5ef7711bdd2defc8432443b31e52dde3505d8524bd6763ed753c272448b0c5d5 "$rust_zip" \
  18d759c712768ddff818d679f9ef0a9ef91f7e6b6b54ee53f8013d1d3b8b784d "$zig_zip" | sha256sum -c - | tee "$out/receipts/archives"
receipt="$candidate_source/apps/zxsh/compat/inventory/linux-x86-64-musl/$target/reference.json"
test "$(jq -er .provenance.build.container_image "$receipt")" = "$image"
printf '%s  %s\n' "$(jq -er .provenance.build.dockerfile_sha256 "$receipt")" "$reference/Dockerfile.test" | sha256sum -c -
printf '%s  %s\n' "$(jq -er .provenance.build.cargo_lock_sha256 "$receipt")" "$reference/Cargo.lock" | sha256sum -c -
unzip -p "$zig_zip" reference-receipt.json >"$out/receipts/reference.json"
cmp "$receipt" "$out/receipts/reference.json"
unzip -p "$zig_zip" product.json >"$out/receipts/producer.json"
jq -e --arg source "$source" --arg tree "$tree" --arg target "$target" '
 .revision == $source and .tree == $tree and .reference == $target and
 .target == "x86_64-linux-musl" and .native_tests == true and .optimize == "ReleaseSafe" and
 .run == "52231748720" and .attempt == "1" and .mode == "first" and .runner == "GitHub Actions 1000072237"
' "$out/receipts/producer.json" >/dev/null
unzip -p "$zig_zip" products.sha256 >"$out/receipts/producer-products.sha256"
unzip -p "$zig_zip" product-abi.log >"$out/receipts/producer-abi"
test "$(cat "$out/receipts/producer-abi")" = 'static Linux x86-64; zxsh and zxsht musl verified'
printf '%s\n' "$source" >"$out/receipts/candidate-revision"
printf '%s\n' "$tree" >"$out/receipts/candidate-tree"
printf '%s\n' "$target" >"$out/receipts/reference-revision"
cat >"$out/receipts/exact-inputs" <<'INPUTS'
6303f4dfefd5b4112e5a8feb91ca75391a3f9498  xsht-config.ini
b63b855acadd5be486d65fc131c005623fdf3092  core/lib/gnu.xsh
2169bd15a4ed6de92dd88b7ca909359672f9c295  core/tee.xsh
69b2969f98e01e0b5437618602bdfcb87f129784  core/tests/support/uu.xsh
69a81ed264bff925a9bc1cf61d24bef697b3bbc3  core/tests/support/uu-launch.xsh
910a9984ada21615ed865cea6347e094099a6429  core/tests/test-uu-tee.xsh
INPUTS
while read -r blob path; do
    test "$(git -C "$reference" hash-object "$path")" = "$blob"
done <"$out/receipts/exact-inputs"

products=$(mktemp -d "${RUNNER_TEMP:-/tmp}/bpoz314-products.XXXXXXXX")
scratch=$(mktemp -d "${RUNNER_TEMP:-/tmp}/bpoz314-loaded.XXXXXXXX")
cleanup() {
    rm -f "$products"/rust/{xsh,xsht,xsh-test-helper} "$products"/zig/{zxsh,zxsht,xsh-test-helper}
    rmdir "$products"/rust "$products"/zig "$products"
    # Only the private per-run scratch directory, not evidence or source.
    sudo chown -R "$(id -u):$(id -g)" "$scratch"
    rm -rf -- "$scratch"
}
trap cleanup EXIT
mkdir "$products/rust" "$products/zig"
chmod 755 "$products" "$products/rust" "$products/zig"
for name in xsh xsht xsh-test-helper; do
    unzip -p "$rust_zip" "srv/zxsh-reference/xsh/target/x86_64-unknown-linux-musl/verification/$name" >"$products/rust/$name"
    key=$(tr '-' '_' <<<"$name")_sha256
    printf '%s  %s\n' "$(jq -er --arg key "$key" '.[$key]' "$receipt")" "$products/rust/$name" | sha256sum -c -
    chmod 755 "$products/rust/$name"
done
for name in zxsh zxsht xsh-test-helper; do
    unzip -p "$zig_zip" "products/$name" >"$products/zig/$name"
    chmod 755 "$products/zig/$name"
done
(cd "$products/zig"; sha256sum -c "$out/receipts/producer-products.sha256")
(cd "$products/zig"; sha256sum -c - <<'HASHES'
41452d06980d2e1605d618783c1799c508db046ade0f26aab9d3cea62b8ddd38  zxsh
cd3507b4483619e8cbd2367183be0db7f4dba263287557719e44e578be9f251d  zxsht
9260da7ad67f37372f353c6f6bd862ea98639eed0d60a60097d3cba3137a4e27  xsh-test-helper
HASHES
)
(cd "$products"; sha256sum rust/* zig/*) >"$out/receipts/products.sha256"
for arm in rust zig; do
    for binary in "$products/$arm"/*; do
        elf="$out/receipts/elf-$arm-$(basename "$binary")"
        readelf -h -l -d "$binary" >"$elf"
        grep -F 'Advanced Micro Devices X86-64' "$elf" >/dev/null
        if grep -Eq '^[[:space:]]*INTERP|[(]NEEDED[)]' "$elf"; then
            echo 'candidate/reference product is not static' >&2; exit 1
        fi
    done
done
uname -a >"$out/receipts/host"
# This is a licensed dedicated hosted VM per job, not the shared Dot host.
# Limit only the child container's own process set; no host affinity/sysctls.
cpus=$(python3 -I - <<'PY'
import os
a=sorted(os.sched_getaffinity(0))
if len(a)<4:raise SystemExit(77)
print(",".join(map(str,a[:4])))
PY
) || { echo 'needs_environment: hosted runner has fewer than four allowed CPUs'; exit 77; }
printf '%s\n' "$cpus" >"$out/receipts/selected-cpus"
grep -E '^(Cpus_allowed_list|Mems_allowed_list):' /proc/self/status >"$out/receipts/host-affinity"
cat /proc/self/cgroup >"$out/receipts/host-cgroup"
if [[ -r /sys/fs/cgroup/cpu.max ]]; then
    cat /sys/fs/cgroup/cpu.max >"$out/receipts/host-cpu.max"
    read -r quota period <"$out/receipts/host-cpu.max"
    if [[ "$quota" != max ]] && ((quota < 4 * period)); then
        echo 'needs_environment: hosted cgroup quota less than four CPUs' >&2
        exit 77
    fi
fi
docker pull --platform linux/amd64 "$image"
docker image inspect --format '{{.Id}} {{.Os}} {{.Architecture}} {{.RepoDigests}}' "$image" >"$out/receipts/image"
test "$(docker image inspect --format '{{.Architecture}}' "$image")" = amd64
sudo install -d -o 1000 -g 1000 -m 700 "$out/actual"
sudo chown 1000:1000 "$scratch"
status=0
docker run --rm --platform linux/amd64 --network none --cpuset-cpus "$cpus" --user 1000:1000 \
    --env HOME=/work --env TMPDIR=/work --env XSH_PREPARED_CACHE=off \
    --mount "type=bind,source=$reference,target=/reference,readonly" \
    --mount "type=bind,source=$products,target=/products,readonly" \
    --mount "type=bind,source=$driver,target=/driver,readonly" \
    --mount "type=bind,source=$scratch,target=/work" \
    --mount "type=bind,source=$out/actual,target=/evidence" \
    --workdir /reference "$image" python3.15 -I -B /driver/.github/proof/bpoz314-loaded.py >"$out/container.log" 2>&1 || status=$?
sudo chown -R "$(id -u):$(id -g)" "$out/actual"
printf '%s\n' "$status" >"$out/container.status"
cat "$out/container.log"
if [[ "$status" == 0 ]]; then
    # Refuse an empty or partial pass. Python emits summary only after all
    # 160 actual selected cases were executed and authenticated.
    jq -e '.complete == true and .total == 160 and .passed == 160 and .by_arm.reference == 80 and .by_arm.candidate == 80' "$out/actual/summary.json" >/dev/null
fi
exit "$status"
