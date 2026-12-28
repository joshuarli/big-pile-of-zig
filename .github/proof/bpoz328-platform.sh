#!/usr/bin/env bash
set -euo pipefail
test "$#" -eq 6
gates=$(realpath "$1")
reference=$(realpath "$2")
candidate_receipt=$(realpath "$3")
rust_zip=$(realpath "$4")
zig_zip=$(realpath "$5")
evidence=$6
target=b29303014216eda9e3ec3625f37d1b89d9003c34
source=5ede56077bb4ad90232b7aa54f4775842647c6e4
image=oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f
test "$(uname -s):$(uname -m)" = Linux:x86_64
test "$(git -C "$gates" rev-parse HEAD)" = 96656e0af48cef1a182296dd6fe6272be16ec55a
test "$(git -C "$reference" rev-parse HEAD)" = "$target"
test -z "$(git -C "$reference" status --porcelain --untracked-files=all)"
test "$(git -C "$candidate_receipt" rev-parse HEAD)" = "$source"
test "$(git -C "$candidate_receipt" rev-parse HEAD^{tree})" = d5a3d6c3f37fd27343eae4118609bed160ac7480
test "$(sed -n 1p "$reference/dev/images.lock")" = "$image"
mkdir "$evidence"
evidence=$(realpath "$evidence")
mkdir "$evidence/receipts"
printf '%s  %s\n' 5ef7711bdd2defc8432443b31e52dde3505d8524bd6763ed753c272448b0c5d5 "$rust_zip" | sha256sum -c -
printf '%s  %s\n' 3c58434ae7423ce4f367fc4037f0921e8dce7f094e9833e6965aa6123042e5b7 "$zig_zip" | sha256sum -c -
receipt="$candidate_receipt/apps/zxsh/compat/inventory/linux-x86-64-musl/$target/reference.json"
test "$(jq -er .provenance.build.container_image "$receipt")" = "$image"
printf '%s  %s\n' "$(jq -er .provenance.build.dockerfile_sha256 "$receipt")" "$reference/Dockerfile.test" | sha256sum -c -
printf '%s  %s\n' "$(jq -er .provenance.build.cargo_lock_sha256 "$receipt")" "$reference/Cargo.lock" | sha256sum -c -
unzip -p "$zig_zip" reference-receipt.json >"$evidence/receipts/reference.json"
cmp "$receipt" "$evidence/receipts/reference.json"
unzip -p "$zig_zip" product.json >"$evidence/receipts/product.json"
jq -e --arg source "$source" --arg target "$target" '.revision == $source and .tree == "d5a3d6c3f37fd27343eae4118609bed160ac7480" and .reference == $target and .target == "x86_64-linux-musl" and .native_tests == true and .optimize == "ReleaseSafe"' "$evidence/receipts/product.json" >/dev/null
unzip -p "$zig_zip" diagnostic-comparison.txt >"$evidence/receipts/diagnostic-comparison.txt"
unzip -p "$zig_zip" product-abi.log >"$evidence/receipts/product-abi.log"

# Extract only the six exact authenticated product entries, to an isolated
# directory on the disposable runner, not to a host/system path.
products=$(mktemp -d "${RUNNER_TEMP:-/tmp}/bpoz328-products.XXXXXXXX")
cleanup() { rm -f "$products"/rust/{xsh,xsht,xsh-test-helper} "$products"/zig/{zxsh,zxsht,xsh-test-helper}; rmdir "$products"/rust "$products"/zig "$products"; }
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
(cd "$products/zig"; sha256sum -c - <<'HASHES'
85fab28c92d4d875ac0fd361abc8efed91ea7b90073271fa2d506068744fb0b8  zxsh
63c8ea5fc53674f03b084cc3e8ab0ee9d92f9331aef6f235e72187049688077e  zxsht
9f52dc6762536c848850e2abaa4876bd956c12b25c8fe6f304fad6f13f7a37b0  xsh-test-helper
HASHES
)
(cd "$products"; sha256sum rust/* zig/*) >"$evidence/receipts/binaries.sha256"
uname -a >"$evidence/receipts/host"
printf '%s\n' "$source" >"$evidence/receipts/candidate-revision"
printf '%s\n' "$target" >"$evidence/receipts/reference-revision"
docker pull --platform linux/amd64 "$image"
docker image inspect --format '{{.Id}} {{.Os}} {{.Architecture}} {{.RepoDigests}}' "$image" >"$evidence/receipts/image"
test "$(docker image inspect --format '{{.Os}}:{{.Architecture}}' "$image")" = Linux:amd64 ||
    test "$(docker image inspect --format '{{.Os}}:{{.Architecture}}' "$image")" = linux:amd64
# Evidence is private per-job and writable only to the ordinary fixture user.
# The unchanged bwrap fixture masks /run/user after ro-binding /. The pinned
# image lacks that mount-point directory, so supply an empty container-private
# tmpfs before entering the nested sandbox. No host bind, fixture change, or
# additional capabilities; this is layout only, not a qualification result.
sudo install -d -o 1000 -g 1000 -m 700 "$evidence/actual"
status=0
docker run --rm --platform linux/amd64 --network none --user 1000:1000 \
    --security-opt seccomp=unconfined --security-opt apparmor=unconfined \
    --cap-add=SYS_ADMIN --cap-add=NET_ADMIN \
    --tmpfs /run/user:rw,nosuid,nodev,noexec,mode=755 \
    --env HOME=/home/compat --env TMPDIR=/out/scratch \
    --mount "type=bind,source=$reference,target=/reference,readonly" \
    --mount "type=bind,source=$products,target=/products,readonly" \
    --mount "type=bind,source=$gates,target=/gates,readonly" \
    --mount "type=bind,source=$evidence/actual,target=/out" \
    --workdir /reference "$image" sh -eu -c '
        mkdir /out/scratch
        test -d /run/user
        printf "%s\n" "container-private empty /run/user mount target present" >/out/layout
        bwrap --version >/out/bwrap-version 2>&1 || :
        admission=0
        sh /gates/scripts/zxsh-userns-preflight.sh >/out/preflight.log 2>&1 || admission=$?
        printf "%s\n" "$admission" >/out/preflight.status
        cat /out/preflight.log
        if [ "$admission" -ne 0 ]; then exit "$admission"; fi
        file=formal/tests/scripts/test-check-fresh.xsh
        id="$file::test_real_sandbox_preserves_read_only_sources_and_hides_home"
        for runtime in rust zig; do
            case "$runtime" in rust) runner=/products/rust/xsht ;; zig) runner=/products/zig/zxsht ;; esac
            code=0
            "$runner" test --events-jsonl "/out/$runtime.jsonl" --exact-id "$id" "$file" \
                >"/out/$runtime.stdout" 2>"/out/$runtime.stderr" || code=$?
            printf "%s\n" "$code" >"/out/$runtime.status"
        done
        result=0
        python3.15 -I -B -c "
import json,sys
from pathlib import Path
case=sys.argv[1]
failure=False
for runtime in (\"rust\",\"zig\"):
    root=Path(\"/out\")
    status=int((root/(runtime+\".status\")).read_text())
    path=root/(runtime+\".jsonl\")
    events=[json.loads(line) for line in path.read_text().splitlines()] if path.is_file() else []
    finished=[event for event in events if event.get(\"event\")==\"case_finished\"]
    ok=status==0 and len(finished)==1 and finished[0].get(\"case_id\")==case and finished[0].get(\"outcome\")==\"passed\"
    print(runtime, status, [(e.get(\"case_id\"),e.get(\"outcome\")) for e in finished], \"PASS\" if ok else \"FAIL\")
    failure |= not ok
raise SystemExit(int(failure))
" "$id" >/out/result.txt 2>&1 || result=$?
        cat /out/result.txt
        exit "$result"
    ' >"$evidence/container.log" 2>&1 || status=$?
sudo chown -R "$(id -u):$(id -g)" "$evidence/actual"
printf '%s\n' "$status" >"$evidence/container.status"
cat "$evidence/container.log"
exit "$status"
