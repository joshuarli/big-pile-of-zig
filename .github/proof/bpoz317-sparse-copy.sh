#!/usr/bin/env bash
set -euo pipefail
test "$#" -eq 3
root=$(realpath "$1")
candidate=$(realpath "$2")
reference=$(realpath "$3")
source=43ae88ba686bba38241a977a529f476b1ac2cc10
tree=0dfc854d2bfb08a0ff4efbccde2100c82fbe30c8
foundation=88c37ad65c5261e6b0ca11ace62347496119a425
foundation_tree=242997071139fae3340b1355adf6f1d22286a8fc
image=oci.17166969.xyz/xsh/test@sha256:fed05abfa97c947798fd88621278a2ecd9c7334a840ac638a2c7719b461bb0c6
test "$(uname -s):$(uname -m)" = Linux:x86_64
test "$(git -C "$candidate" rev-parse HEAD)" = "$source"
test "$(git -C "$candidate" rev-parse HEAD^{tree})" = "$tree"
test -z "$(git -C "$candidate" status --porcelain --untracked-files=all)"
test "$(git -C "$reference" rev-parse HEAD)" = "$foundation"
test "$(git -C "$reference" rev-parse HEAD^{tree})" = "$foundation_tree"
test -z "$(git -C "$reference" status --porcelain --untracked-files=all)"
test "$(sed -n 1p "$reference/dev/images.lock")" = "$image"
recipe="$root/image-recipe"
test "$(git -C "$recipe" rev-parse HEAD)" = 42373ea5a6f081e189c5202e5e9f3d10029bf429
test "$(git -C "$recipe" rev-parse HEAD^{tree})" = 92a8c4a10712e537eb55b1ca04f12a85055117f0
cmp "$reference/dev/images.lock" "$recipe/dev/images.lock"
printf '%s  %s\n' "$(sed -n 2p "$reference/dev/images.lock")" "$recipe/Dockerfile.test" | sha256sum -c -
# Coordinator-approved historical image donor from the exact foundation
# lock. Current Dockerfile differs only in owned tools copy/PATH and git
# package removal; do not claim a fresh current-recipe reproduction.
printf '%s  %s\n' 477b4f8039733e24029755d829cb04810065efdeb30da099dfd541cae15a343a "$reference/Dockerfile.test" | sha256sum -c -
printf '%s  %s\n' 0c0e274f4dd74dfb52560684800283e154090a0599bb6652f71a316d8f5134eb "$recipe/Dockerfile.test" | sha256sum -c -
test "$candidate" = "$root/bpoz"
test "$reference" = "$root/reference"
mkdir "$root/evidence" "$root/scratch" "$root/home" "$root/cargo-home"
printf '%s\n' "$source" >"$root/evidence/bpoz-revision"
printf '%s\n' "$tree" >"$root/evidence/bpoz-tree"
printf '%s\n' "$foundation" >"$root/evidence/foundation-revision"
printf '%s\n' "$foundation_tree" >"$root/evidence/foundation-tree"
(cd "$reference"; sha256sum Cargo.lock Dockerfile.test rust-toolchain.toml dev/images.lock) >"$root/evidence/foundation-inputs.sha256"
(cd "$recipe"; sha256sum Dockerfile.test dev/images.lock) >"$root/evidence/historical-image-recipe.sha256"
printf '%s\n' 42373ea5a6f081e189c5202e5e9f3d10029bf429 >"$root/evidence/historical-image-recipe.revision"
diff -u "$recipe/Dockerfile.test" "$reference/Dockerfile.test" >"$root/evidence/foundation-image-recipe.diff" || test "$?" -eq 1
docker pull --platform linux/amd64 "$image"
docker image inspect --format '{{.Id}} {{.Os}} {{.Architecture}} {{.RepoDigests}}' "$image" >"$root/evidence/image"
test "$(docker image inspect --format '{{.Architecture}}' "$image")" = amd64
jq -e --arg image "$image" '.[0].RepoDigests | index($image) != null' < <(docker image inspect "$image") >/dev/null
uname -a >"$root/evidence/host"
# The entire write surface is a disposable runner work directory. Ordinary
# user, ordinary Linux filesystem, no caps/devices/privileged flags.
# The staged oracle explicitly selects the same native musl host target,
# keeping static-CRT/ABI target flags separate from dynamic host proc macros.
# The resulting runtime must still pass actual static-musl ELF admission.
status=0
docker run --rm -i --platform linux/amd64 --user "$(id -u):$(id -g)" \
    --env HOME=/proof/home --env TMPDIR=/proof/scratch --env CARGO_HOME=/proof/cargo-home \
    --env XSH_REPO=/proof/reference --env RUSTUP_TOOLCHAIN=nightly-2026-11-09 \
    --env CARGO_INCREMENTAL=0 \
    --env 'CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_RUSTFLAGS=-C target-feature=+crt-static -C link-arg=--defsym=__isoc23_sscanf=sscanf -C link-arg=--defsym=__isoc23_strtol=strtol' \
    --mount "type=bind,source=$root,target=/proof" \
    --workdir /proof/bpoz "$image" bash -euo pipefail -s <<'INNER' >"$root/evidence/proof.log" 2>&1 || status=$?
export PATH="/root/.rustup/toolchains/nightly-2026-11-09-x86_64-unknown-linux-musl/bin:$PATH"
evidence=/proof/evidence
case_path=tests/xsh-contract/rootfs/metadata-sparse-copy-linux
old_path=tests/xsh-contract/rootfs/metadata-sparse-copy
test "$(id -u)" -ne 0
test "$(uname -s):$(uname -m)" = Linux:x86_64
rustc -vV | tee "$evidence/rustc"
test "$(sed -n 's/^host: //p' "$evidence/rustc")" = x86_64-unknown-linux-musl
cargo -V >"$evidence/cargo"
test "$(rustc --print sysroot)" = /root/.rustup/toolchains/nightly-2026-11-09-x86_64-unknown-linux-musl
rustc --print sysroot >"$evidence/rust-sysroot"
rustc --print target-libdir >"$evidence/rust-libdir"
git --version >"$evidence/git-version"
clang-23 --version >"$evidence/clang-version"
printf '%s\n' "$CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_RUSTFLAGS" >"$evidence/foundation-rustflags"
./zig version | tee "$evidence/zig"
test "$(cat "$evidence/zig")" = 0.17.1
uname -a >"$evidence/container-host"
mkdir -p .zig-cache/tmp
test "$(stat -c %d .zig-cache/tmp)" = "$(stat -c %d "$TMPDIR")"
stat -f -c '%T %i' .zig-cache/tmp "$TMPDIR" >"$evidence/filesystem"
(cd "$old_path"; find . -type f -print | LC_ALL=C sort | xargs sha256sum) >"$evidence/mac-before.sha256"

# Independent capability check on the actual shared fixture filesystem; no
# generated expected observations. Exit 77 if the filesystem reports no hole.
python3 -I - <<'PY' >"$evidence/sparse-preflight.json"
import json, os, tempfile, errno
size=4194304
with tempfile.TemporaryDirectory() as root:
    path=os.path.join(root,"source")
    fd=os.open(path,os.O_CREAT|os.O_EXCL|os.O_RDWR,0o600)
    try:
        assert os.pwrite(fd,b"head",0)==4
        assert os.pwrite(fd,b"tail",size-4)==4
        stat=os.fstat(fd)
        try:
            hole=os.lseek(fd,0,os.SEEK_HOLE)
            data=os.lseek(fd,hole,os.SEEK_DATA)
        except OSError as error:
            if error.errno not in (errno.ENXIO,errno.EINVAL,errno.EOPNOTSUPP):
                raise
            print(json.dumps({"size":stat.st_size,"device":stat.st_dev,"errno":error.errno,"capable":False}))
            raise SystemExit(77)
        capable=stat.st_size==size and 0<hole<data<size and data-hole>size//2
        print(json.dumps({"size":stat.st_size,"device":stat.st_dev,"hole":hole,"data":data,"capable":capable}))
        if not capable:raise SystemExit(77)
    finally:
        os.close(fd)
PY
test ! -e "$case_path/expected.zon"
# This first replay must reach the actual source gap, then intentionally
# refuse the missing recording. Preserve any other failure as it happened.
rc=0
./zig build test-unit -Dmodule=rootfs -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe \
    >"$evidence/zig-before.log" 2>&1 || rc=$?
printf '%s\n' "$rc" >"$evidence/zig-before.status"
test "$rc" -ne 0
grep -F 'xsh-contract: case rootfs/metadata-sparse-copy-linux source gap ' "$evidence/zig-before.log"
grep -F 'xsh-contract: case rootfs/metadata-sparse-copy-linux missing the pinned native oracle recording' "$evidence/zig-before.log"

# The repository's actual source-only recording and check mechanism.
scripts/xsh-oracle.sh record "$case_path" >"$evidence/oracle-record.log" 2>&1 || {
    cat "$evidence/oracle-record.log"; exit 1;
}
test -f "$case_path/expected.zon"
grep -F 'record: 1 case(s) recorded at 88c37ad65c5261e6b0ca11ace62347496119a425' "$evidence/oracle-record.log"
cp "$case_path/expected.zon" "$evidence/expected.zon"
printf '%s  %s\n' 20858a3d8345effa6fc5eb0895411a80e71ca87616ef9970d92b76fa4387a4c1 "$evidence/expected.zon" | sha256sum -c -
cp .work/tmp/xsh-oracle/build.log "$evidence/foundation-build.log"
scripts/xsh-oracle.sh check "$case_path" >"$evidence/oracle-check.log" 2>&1 || {
    cat "$evidence/oracle-check.log"; exit 1;
}
grep -F 'check: 1 case(s) verified at 88c37ad65c5261e6b0ca11ace62347496119a425' "$evidence/oracle-check.log"
cmp "$case_path/expected.zon" "$evidence/expected.zon"
cp .work/tmp/xsh-oracle/build.log "$evidence/foundation-recheck-build.log"
oracle=.work/tmp/xsh-oracle/baseline
test "$(git -C "$oracle" rev-parse HEAD)" = 88c37ad65c5261e6b0ca11ace62347496119a425
test "$(git -C "$oracle" rev-parse HEAD^{tree})" = 242997071139fae3340b1355adf6f1d22286a8fc
product="$oracle/target/x86_64-unknown-linux-musl/debug/xsh"
test -x "$product"
version_status=0
"$product" --version >"$evidence/foundation-product-version.stdout" 2>"$evidence/foundation-product-version.stderr" || version_status=$?
printf '%s\n' "$version_status" >"$evidence/foundation-product-version.status"
# This older exact foundation source does not implement --version.
# Source/tree and actual Cargo build, compiler and static ELF are the identity.
test "$version_status" -eq 2
test ! -s "$evidence/foundation-product-version.stdout"
grep -Fx "xsh: unknown xsh option '--version'" "$evidence/foundation-product-version.stderr"
sha256sum "$product" >"$evidence/foundation-product.sha256"
readelf -h -l -d "$product" >"$evidence/foundation-product-elf.txt"
grep -F 'Advanced Micro Devices X86-64' "$evidence/foundation-product-elf.txt"
if grep -Eq '^[[:space:]]*INTERP|[(]NEEDED[)]' "$evidence/foundation-product-elf.txt"; then
    echo 'native foundation product is not static' >&2; exit 1
fi
./zig build test-unit -Dmodule=rootfs -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe \
    >"$evidence/zig-after.log" 2>&1 || { cat "$evidence/zig-after.log"; exit 1; }
grep -F 'xsh-contract: case rootfs/metadata-sparse-copy-linux passed' "$evidence/zig-after.log"
./zig build test-xsh-contract -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe \
    >"$evidence/registry.log" 2>&1 || { cat "$evidence/registry.log"; exit 1; }
printf '%s\n' 0 >"$evidence/registry.status"
(cd "$old_path"; find . -type f -print | LC_ALL=C sort | xargs sha256sum) >"$evidence/mac-after.sha256"
cmp "$evidence/mac-before.sha256" "$evidence/mac-after.sha256"
git diff --exit-code HEAD -- "$old_path"
test "$(git status --porcelain --untracked-files=all)" = "?? $case_path/expected.zon"
sha256sum "$case_path/expected.zon" >"$evidence/generated.sha256"
printf '%s\n' 'record-check-rootfs-registry-mac-preserved' >"$evidence/gate.complete"
INNER
printf '%s\n' "$status" >"$root/evidence/container.status"
if [[ "$status" == 0 ]]; then
    # Docker's exit status alone is not an execution attestation. Require
    # actual source record, check, independent native replay and preserved
    # old fixture. The first attempt omitted -i and returned false green.
    for file in expected.zon gate.complete sparse-preflight.json rustc rust-sysroot \
        foundation-product.sha256 foundation-product-elf.txt foundation-product-version.status \
        foundation-product-version.stderr \
        foundation-build.log foundation-recheck-build.log oracle-record.log \
        oracle-check.log zig-before.log zig-after.log registry.status \
        generated.sha256 mac-before.sha256 mac-after.sha256; do
        if [[ ! -s "$root/evidence/$file" ]]; then
            printf 'proof: missing actual execution receipt %s\n' "$file" >&2
            status=1
        fi
    done
    if [[ "$status" == 0 ]]; then
        test "$(cat "$root/evidence/gate.complete")" = record-check-rootfs-registry-mac-preserved || status=1
        test -f "$root/evidence/registry.log" && test "$(cat "$root/evidence/registry.status")" = 0 || status=1
        test -f "$root/evidence/foundation-product-version.stdout" && test "$(cat "$root/evidence/foundation-product-version.status")" = 2 || status=1
        cmp "$root/evidence/mac-before.sha256" "$root/evidence/mac-after.sha256" || status=1
        cmp "$root/evidence/expected.zon" "$candidate/tests/xsh-contract/rootfs/metadata-sparse-copy-linux/expected.zon" || status=1
        grep -F 'xsh-contract: case rootfs/metadata-sparse-copy-linux passed' "$root/evidence/zig-after.log" || status=1
    fi
fi
printf '%s\n' "$status" >"$root/evidence/proof.status"
cat "$root/evidence/proof.log"
exit "$status"
