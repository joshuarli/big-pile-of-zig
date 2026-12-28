#!/usr/bin/env bash
set -euo pipefail
test "$#" -eq 3
driver=$(realpath "$1")
root=$(realpath "$2")
archive=$(realpath "$3")
candidate="$root/bpoz"
reference="$root/reference"
recipe="$root/image-recipe"
source=e1c00c0c162245b8f3a28b1155d66576f7c07e48
tree=59670b61f69b1a71d8a8db37f27159f5b6c8e00d
image=oci.17166969.xyz/xsh/test@sha256:fed05abfa97c947798fd88621278a2ecd9c7334a840ac638a2c7719b461bb0c6
test "$(uname -s):$(uname -m)" = Linux:x86_64
test "$(git -C "$candidate" rev-parse HEAD)" = "$source"
test "$(git -C "$candidate" rev-parse HEAD^{tree})" = "$tree"
test -z "$(git -C "$candidate" status --porcelain --untracked-files=all)"
test "$(git -C "$reference" rev-parse HEAD)" = 88c37ad65c5261e6b0ca11ace62347496119a425
test "$(git -C "$reference" rev-parse HEAD^{tree})" = 242997071139fae3340b1355adf6f1d22286a8fc
test "$(git -C "$recipe" rev-parse HEAD)" = 42373ea5a6f081e189c5202e5e9f3d10029bf429
test "$(git -C "$recipe" rev-parse HEAD^{tree})" = 92a8c4a10712e537eb55b1ca04f12a85055117f0
cmp "$reference/dev/images.lock" "$recipe/dev/images.lock"
test "$(sed -n 1p "$reference/dev/images.lock")" = "$image"
printf '%s  %s\n' \
  477b4f8039733e24029755d829cb04810065efdeb30da099dfd541cae15a343a "$reference/Dockerfile.test" \
  0c0e274f4dd74dfb52560684800283e154090a0599bb6652f71a316d8f5134eb "$recipe/Dockerfile.test" | sha256sum -c -
mkdir "$root/evidence" "$root/scratch" "$root/home"
out="$root/evidence"
mkdir "$out/prior"
test "$(wc -c <"$archive")" = 14184
printf '%s  %s\n' 93a8a57854ca36130d70ce6172a14171cdc76df380073d72f13fa4dd91a15721 "$archive" | sha256sum -c -
cp "$archive" "$out/prior/source-record.zip"
for name in bpoz-revision bpoz-tree foundation-revision foundation-tree \
    expected.zon oracle-record.log oracle-check.log foundation-product.sha256 \
    foundation-product-elf.txt foundation-build.log foundation-recheck-build.log \
    rustc rust-sysroot foundation-product-version.status foundation-product-version.stderr \
    mac-before.sha256 sparse-preflight.json zig-before.log zig-after.log registry.log \
    proof.status foundation-inputs.sha256 foundation-rustflags; do
    unzip -p "$archive" "$name" >"$out/prior/$name"
done
test "$(cat "$out/prior/bpoz-revision")" = 43ae88ba686bba38241a977a529f476b1ac2cc10
test "$(cat "$out/prior/bpoz-tree")" = 0dfc854d2bfb08a0ff4efbccde2100c82fbe30c8
test "$(cat "$out/prior/foundation-revision")" = 88c37ad65c5261e6b0ca11ace62347496119a425
test "$(cat "$out/prior/foundation-tree")" = 242997071139fae3340b1355adf6f1d22286a8fc
test "$(cat "$out/prior/proof.status")" = 1
grep -F 'record: 1 case(s) recorded at 88c37ad65c5261e6b0ca11ace62347496119a425' "$out/prior/oracle-record.log"
grep -F 'check: 1 case(s) verified at 88c37ad65c5261e6b0ca11ace62347496119a425' "$out/prior/oracle-check.log"
if grep -Fq 'command not found' "$out/prior/oracle-check.log"; then exit 1; fi
grep -F 'Advanced Micro Devices X86-64' "$out/prior/foundation-product-elf.txt"
if grep -Eq '^[[:space:]]*INTERP|[(]NEEDED[)]' "$out/prior/foundation-product-elf.txt"; then exit 1; fi
test "$(awk '{print $1}' "$out/prior/foundation-product.sha256")" = e2af25cc75532eae175278a00f3cb28ca0d48ee7361b3e5b13a912b3ec4e24ec
grep -F 'host: x86_64-unknown-linux-musl' "$out/prior/rustc"
grep -F 'source gap 4096..4190208' "$out/prior/zig-after.log"
grep -F 'rootfs/metadata-sparse-copy-linux passed' "$out/prior/zig-after.log"
grep -F 'expected 150, found 151' "$out/prior/registry.log"
case_path=tests/xsh-contract/rootfs/metadata-sparse-copy-linux
printf '%s  %s\n' 20858a3d8345effa6fc5eb0895411a80e71ca87616ef9970d92b76fa4387a4c1 "$out/prior/expected.zon" | sha256sum -c -
cmp "$out/prior/expected.zon" "$candidate/$case_path/expected.zon"
# Exact source, probe, oracle and rootfs implementation/registry unchanged
# from actual recorded witness; only generated observation, registry test
# count and readme changed in final source.
cat >"$out/source-blobs" <<'BLOBS'
7052fa2454f232310f0d6808fc91e893c3253511  scripts/xsh-oracle.sh
8ff7003b0084b38fd35ded506412983c9f58b283  tests/xsh-contract/rootfs/metadata-sparse-copy-linux/probe.xsh
4296ca52c827c28f5c70fecea62dc3927071e0a5  tests/xsh-contract/rootfs/metadata-sparse-copy-linux/case.zon
6c367540dbda4640953d7904b2d586dfe218231e  libs/rootfs/tests/xsh_contract.zig
097af1697a9798d56ac6103680b68facf0fa2f3c  tests/xsh-contract/registry.tsv
BLOBS
while read -r blob path; do test "$(git -C "$candidate" hash-object "$path")" = "$blob"; done <"$out/source-blobs"
printf '%s\n' "$source" >"$out/bpoz-revision"
printf '%s\n' "$tree" >"$out/bpoz-tree"
docker pull --platform linux/amd64 "$image"
docker image inspect --format '{{.Id}} {{.Os}} {{.Architecture}} {{.RepoDigests}}' "$image" >"$out/image"
test "$(docker image inspect --format '{{.Os}}:{{.Architecture}}' "$image")" = linux:amd64
jq -e --arg image "$image" '.[0].RepoDigests | index($image) != null' < <(docker image inspect "$image") >/dev/null
uname -a >"$out/host"

# No Rust rebuild, network, mounted devices, privilege or host alterations.
status=0
docker run --rm --platform linux/amd64 --network none --user "$(id -u):$(id -g)" \
    --env HOME=/proof/home --env TMPDIR=/proof/scratch \
    --mount "type=bind,source=$root,target=/proof" \
    --mount "type=bind,source=$driver,target=/driver,readonly" \
    --workdir /proof/bpoz "$image" bash /driver/.github/proof/bpoz317-replay-inner.sh \
    >"$out/replay.log" 2>&1 || status=$?
printf '%s\n' "$status" >"$out/container.status"
cat "$out/replay.log"
if [[ "$status" == 0 ]]; then
    test "$(cat "$out/gate.complete")" = 'rootfs-registry-mac-preserved'
    test "$(cat "$out/rootfs.status")" = 0
    test "$(cat "$out/registry.status")" = 0
    grep -F 'xsh-contract: case rootfs/metadata-sparse-copy-linux passed' "$out/zig-after.log"
    cmp "$out/mac-before.sha256" "$out/mac-after.sha256"
    cmp "$out/mac-before.sha256" "$out/prior/mac-before.sha256"
    test -z "$(git -C "$candidate" status --porcelain --untracked-files=all)"
fi
exit "$status"
