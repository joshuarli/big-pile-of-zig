#!/usr/bin/env bash
set -euo pipefail
test "$#" -eq 7
driver=$(realpath "$1")
source=$(realpath "$2")
probe=$(realpath "$3")
reference=$(realpath "$4")
candidate=$(realpath "$5")
archive_dir=$(realpath "$6")
out=$7
reference_pin=b29303014216eda9e3ec3625f37d1b89d9003c34
candidate_pin=8dbf435a7395f410bd80535aa3b8144b60ff22da
source_image=sha256:61dc9a578997fdf35d5ece06cc73a49e9757a842c9ac096a250cce2760ef30ba
image=bpoz-linux-qualification:amd64
test "$(uname -s):$(uname -m)" = Linux:x86_64
test "$(git -C "$source" rev-parse HEAD)" = 8dbf435a7395f410bd80535aa3b8144b60ff22da
test "$(git -C "$source" rev-parse HEAD^{tree})" = 6cbf2fb53e5944a5047bc7dd11f5e8c81dfe6887
test -z "$(git -C "$source" status --porcelain --untracked-files=all)"
test "$(git -C "$probe" rev-parse HEAD)" = e67a4fce1bae6b1270fdfa7c69e404e6d43cabf4
test "$(git -C "$probe" rev-parse HEAD^{tree})" = 6e75547f355754382e3c38521ae69841353afccd
test -z "$(git -C "$probe" status --porcelain --untracked-files=all)"
test "$(git -C "$reference" rev-parse HEAD)" = "$reference_pin"
test "$(git -C "$reference" rev-parse HEAD^{tree})" = 0bc50ffddcef2dda4f770373a394a0fd36e72438
test "$(git -C "$candidate" rev-parse HEAD)" = "$candidate_pin"
test "$(git -C "$candidate" rev-parse HEAD^{tree})" = 6cbf2fb53e5944a5047bc7dd11f5e8c81dfe6887
test -z "$(git -C "$reference" status --porcelain --untracked-files=all)"
test -z "$(git -C "$candidate" status --porcelain --untracked-files=all)"
mkdir -p "$out/receipts" "$out/actual"
out=$(realpath "$out")
cat >"$out/receipts/source-blobs" <<'BLOBS'
5b1d125c106688faec861091af4b16d1de122b05  tests/peers/ssh/Dockerfile.openssh
02bb72e48343a497404894ab023c9c46bc4710a0  tests/gates/linux/probe.py
4b6992ce76708b40b70c545fe9bea4d4c179ad3b  tests/gates/linux/sandbox-exec
13f01ca70279e3ae6590f2edcbdcef86fb6b3a3f  tests/gates/linux/src/main.zig
01f423bbd1c5d8dab1fab137d4ec3211e5f8fca1  tests/gates/linux/container-inner.sh
cbbba941497581c342a826afcb2d6cd5e9ad43c9  scripts/gate-linux.sh
BLOBS
while read -r blob path; do
    test "$(git -C "$source" hash-object "$path")" = "$blob"
done <"$out/receipts/source-blobs"
test "$(git -C "$probe" hash-object tests/gates/linux/probe.xsh)" = 455d16efd2167ac1db605a3eced391823e9c47e3
printf '%s  %s\n' 0a6fa2bd11156e1553cbf32e0fa1f07c190f79311ee6880276d4f611411a3297 "$probe/tests/gates/linux/probe.xsh" | sha256sum -c -
test "$(docker image inspect --format '{{.Id}}' "$image")" = "$source_image"
test "$(docker image inspect --format '{{.Os}}:{{.Architecture}}' "$image")" = linux:amd64
docker image inspect --format '{{.Id}} {{.Os}} {{.Architecture}} {{.RepoTags}}' "$image" >"$out/receipts/image"
printf '%s\n' 'linux-qualification-image-amd64-45e0108b86cb868fb4246bb7d4254ca48715b3a4978bc972c2aec7b2c4a905cf' >"$out/receipts/cache-key"
uname -a >"$out/receipts/host"

rust_zip="$archive_dir/reference.zip"
zig_zip="$archive_dir/candidate.zip"
printf '%s  %s\n' \
  5ef7711bdd2defc8432443b31e52dde3505d8524bd6763ed753c272448b0c5d5 "$rust_zip" \
  17ecf9b601db66ce650fc5c03c6a0227ca3723ae9636e4279becabc65e6f1741 "$zig_zip" | sha256sum -c - | tee "$out/receipts/archives"
receipt="$candidate/apps/zxsh/compat/inventory/linux-x86-64-musl/$reference_pin/reference.json"
printf '%s  %s\n' "$(jq -er .provenance.build.dockerfile_sha256 "$receipt")" "$reference/Dockerfile.test" | sha256sum -c -
printf '%s  %s\n' "$(jq -er .provenance.build.cargo_lock_sha256 "$receipt")" "$reference/Cargo.lock" | sha256sum -c -
unzip -p "$zig_zip" reference-receipt.json >"$out/receipts/reference.json"
cmp "$receipt" "$out/receipts/reference.json"
unzip -p "$zig_zip" product.json >"$out/receipts/producer.json"
unzip -p "$zig_zip" gates.tsv >"$out/receipts/producer-gates.tsv"
unzip -p "$zig_zip" build-only.txt >"$out/receipts/producer-build-only.txt"
test "$(cat "$out/receipts/producer-gates.tsv")" = $'build\t0'
test "$(cat "$out/receipts/producer-build-only.txt")" = 'GRAPH BUILD ONLY: exact post-218 source; no native, consumer or promotion result inherited'
jq -e --arg rev "$candidate_pin" --arg pin "$reference_pin" '.revision == $rev and .tree == "6cbf2fb53e5944a5047bc7dd11f5e8c81dfe6887" and .reference == $pin and .target == "x86_64-linux-musl" and .native_tests == true and .optimize == "ReleaseSafe" and .run == "52243238517" and .attempt == "1" and .runner == "GitHub Actions 1000072491" and .mode == "first"' "$out/receipts/producer.json" >/dev/null
products=$(mktemp -d "${RUNNER_TEMP:-/tmp}/bpoz331-products.XXXXXXXX")
trap 'rm -f "$products"/rust/{xsh,xsht,xsh-test-helper} "$products"/zig/{zxsh,zxsht,xsh-test-helper}; rmdir "$products"/rust "$products"/zig "$products"' EXIT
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
(cd "$products/zig"; sha256sum -c - <<'HASHES'
97588d58439c809e3adff255b59f7530240e1a791347fc5a411fbf5988830294  zxsh
984bab0d845be39ab48cf34ce4b85baae978fe9b79172630fe66ce014c4122b1  zxsht
9260da7ad67f37372f353c6f6bd862ea98639eed0d60a60097d3cba3137a4e27  xsh-test-helper
HASHES
)
(cd "$products"; sha256sum rust/* zig/*) >"$out/receipts/products.sha256"
printf '%s\n' '17962940897 18027959571' >"$out/receipts/artifact-ids"

# Same existing qualified capability envelope as verify-linux-container.sh.
# Outer no-network is containment, not the positive proof of inner isolation.
status=0
docker run --rm --platform linux/amd64 --network none \
    --security-opt seccomp=unconfined --security-opt apparmor=unconfined \
    --cap-add=SYS_ADMIN --cap-add=NET_ADMIN \
    --env VERIFY_EXECUTION=native --env GATE_LINUX_PROFILES=isolation \
    --env TLS_INTEROP_PYTHON=/opt/laputa/cpython/bin/python3.15 \
    --mount "type=bind,source=$source,target=/src-ro,readonly" \
    --mount "type=bind,source=$driver,target=/driver,readonly" \
    --mount "type=bind,source=$probe,target=/probe-source,readonly" \
    --mount "type=bind,source=$products,target=/products,readonly" \
    --mount "type=bind,source=$out/actual,target=/out" \
    "$source_image" sh /driver/.github/proof/bpoz331-isolation-post218-x86-outer.sh >"$out/container.log" 2>&1 || status=$?
sudo chown -R "$(id -u):$(id -g)" "$out/actual"
printf '%s\n' "$status" >"$out/container.status"
(cd "$products"; sha256sum -c "$out/receipts/products.sha256")
cat "$out/container.log"
if [[ "$status" == 0 ]]; then
    test "$(cat "$out/actual/alternative/gate.complete")" = 'original-and-alternative-native-isolation-pass'
    test -s "$out/actual/linux-qualification/results.json"
fi
exit "$status"
