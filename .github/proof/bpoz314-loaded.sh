#!/usr/bin/env bash
set -euo pipefail
test "$#" -eq 6
driver=$(realpath "$1")
reference=$(realpath "$2")
candidate_source=$(realpath "$3")
rust_zip=$(realpath "$4")
zig_zip=$(realpath "$5")
out=$6
source=f95f0d4047e7d72aabe1813d836346b7701e498c
tree=56921361d23e935d4cfc64c0764e745175f2ffc9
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
  443ed5c233e686e4986540a1f71564347d391ed0c79bc05545b2178048119901 "$zig_zip" | sha256sum -c - | tee "$out/receipts/archives"
receipt="$candidate_source/apps/zxsh/compat/inventory/linux-x86-64-musl/$target/reference.json"
test "$(jq -er .provenance.build.container_image "$receipt")" = "$image"
printf '%s  %s\n' "$(jq -er .provenance.build.dockerfile_sha256 "$receipt")" "$reference/Dockerfile.test" | sha256sum -c -
printf '%s  %s\n' "$(jq -er .provenance.build.cargo_lock_sha256 "$receipt")" "$reference/Cargo.lock" | sha256sum -c -
cp "$receipt" "$out/receipts/reference.json"
unzip -p "$zig_zip" archive.json >"$out/receipts/archive.json"
jq -e --arg source "$source" --arg tree "$tree" --arg target "$target" --arg fixture "$image" '
  .schema == 1 and .state == "staged-only" and .source == $source and .tree == $tree and
  .xsh == $target and .archive == ("zxsh-experimental-"+$source+"-x86_64-linux-musl.tar.gz") and
  .bytes == 58023545 and .sha256 == "635a23e4bd7f023c34ad050e6828c115ad929490900019ec2463cc0a378ecf92" and
  .run == "52535431224" and .attempt == "1" and .fixture == $fixture
' "$out/receipts/archive.json" >/dev/null
unzip -p "$zig_zip" manifest.json >"$out/receipts/manifest.json"
jq -e --arg source "$source" --arg target "$target" '
 .version == ("experimental-"+$source) and .xsh == $target and
 .target == "x86_64-linux-musl" and .native_tests == false and .optimize == "ReleaseSafe" and .cpu == "x86-64-v3+aes+pclmul+adx"
' "$out/receipts/manifest.json" >/dev/null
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
cleanup() { rm -rf -- "$products" "$scratch"; }
trap cleanup EXIT
mkdir "$products/rust"
chmod 755 "$products" "$products/rust"
archive_name=zxsh-experimental-f95f0d4047e7d72aabe1813d836346b7701e498c-x86_64-linux-musl.tar.gz
unzip -tq "$rust_zip" > "$out/receipts/rust-unzip.log"
unzip -tq "$zig_zip" > "$out/receipts/zig-unzip.log"
unzip -p "$zig_zip" "$archive_name" > "$products/$archive_name"
printf '%s  %s\n' 635a23e4bd7f023c34ad050e6828c115ad929490900019ec2463cc0a378ecf92 "$products/$archive_name" | sha256sum -c -
python3 -I "$candidate_source/scripts/zxsh-experimental.py" unpack "$products/$archive_name" "$products/zig" \
    --sha256 635a23e4bd7f023c34ad050e6828c115ad929490900019ec2463cc0a378ecf92 --revision "$source" --xsh "$target"
chmod 755 "$products/zig"
for name in xsh xsht xsh-test-helper; do
    unzip -p "$rust_zip" "srv/zxsh-reference/xsh/target/x86_64-unknown-linux-musl/verification/$name" >"$products/rust/$name"
    key=$(tr '-' '_' <<<"$name")_sha256
    printf '%s  %s\n' "$(jq -er --arg key "$key" '.[$key]' "$receipt")" "$products/rust/$name" | sha256sum -c -
    chmod 755 "$products/rust/$name"
done
for name in zxsh zxsht xsh-test-helper; do
    printf '%s  %s\n' "$(jq -er --arg name "$name" '.sha256[$name]' "$out/receipts/manifest.json")" "$products/zig/$name" | sha256sum -c -
done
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
uid=$(id -u)
gid=$(id -g)
test "$uid" -ne 0
printf '%s:%s\n' "$uid" "$gid" >"$out/receipts/container-user"
mkdir "$out/actual" "$out/preflight"
case_id=core/tests/test-uu-tee.xsh::test_uu_tee_linux_only_pipe_error_warn_nopipe_3
for pair in rust/xsht zig/zxsht; do
    arm=$(dirname "$pair")
    dest="$out/preflight/$arm"
    mkdir "$dest" "$scratch/$arm"
    status=0
    docker run --rm --platform linux/amd64 --network none --cpuset-cpus "$cpus" --user "$uid:$gid" \
      --env HOME=/work --env TMPDIR="/work/$arm" --env XSH_PREPARED_CACHE=off \
      --mount "type=bind,source=$reference,target=/reference,readonly" \
      --mount "type=bind,source=$products,target=/products,readonly" \
      --mount "type=bind,source=$scratch,target=/work" \
      --mount "type=bind,source=$dest,target=/evidence" \
      --workdir /reference "$image" "/products/$pair" test --exact-id "$case_id" --jobs 1 --events-jsonl /evidence/events.jsonl --keep-temp \
      >"$dest/stdout" 2>"$dest/stderr" || status=$?
    printf '%s\n' "$status" >"$dest/status"
    # Preserve private regular files on preflight refusal; never open a FIFO/socket/symlink.
    if [[ "$status" != 0 ]]; then
        mkdir "$dest/failed-fixture"
        (cd "$scratch/$arm"; find . -type f -size -16M -exec cp --parents -t "$dest/failed-fixture" -- {} +)
        echo "preflight refusal: $arm exact selection returned $status; not running loaded cohorts"
        exit "$status"
    fi
    jq -s -e --arg id "$case_id" '[.[]|select(.event=="case_finished")|{case_id,outcome}]==[{case_id:$id,outcome:"passed"}]' "$dest/events.jsonl" >/dev/null
    mapfile -t outputs < <(find "$scratch/$arm" -type f -name tee_file_out_a)
    test "${#outputs[@]}" -eq 1
    test "$(stat -c %s "${outputs[0]}")" -eq 588895
    printf '%s  %s\n' b2bc7d3f8b652d2ec96865b68ad8f80e22cca174abe1aed7889e242a747d590f "${outputs[0]}" | sha256sum -c - >"$dest/file.sha256"
done
status=0
docker run --rm --platform linux/amd64 --network none --cpuset-cpus "$cpus" --user "$uid:$gid" \
    --env HOME=/work --env TMPDIR=/work --env XSH_PREPARED_CACHE=off \
    --mount "type=bind,source=$reference,target=/reference,readonly" \
    --mount "type=bind,source=$products,target=/products,readonly" \
    --mount "type=bind,source=$driver,target=/driver,readonly" \
    --mount "type=bind,source=$scratch,target=/work" \
    --mount "type=bind,source=$out/actual,target=/evidence" \
    --workdir /reference "$image" python3.15 -I -B /driver/.github/proof/bpoz314-loaded.py >"$out/container.log" 2>&1 || status=$?
printf '%s\n' "$status" >"$out/container.status"
cat "$out/container.log"
if [[ "$status" == 0 ]]; then
    # Refuse an empty or partial pass. Python emits summary only after all
    # 160 actual selected cases were executed and authenticated.
    jq -e '.complete == true and .total == 160 and .passed == 160 and .by_arm.reference == 80 and .by_arm.candidate == 80' "$out/actual/summary.json" >/dev/null
fi
exit "$status"
