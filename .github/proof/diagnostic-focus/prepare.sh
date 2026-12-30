#!/usr/bin/env bash
set -euo pipefail
# One proof graph, no semantic tests and no source/pin mutation.
src=$1
ref=$2
archive=$3
driver=$4
plan=$5
root=/srv/bpoz-q
checkout=$root/bpoz
evidence=$root/evidence
test "$(uname -s):$(uname -m)" = Linux:x86_64
test ! -e "$root" && test ! -L "$root"
revision=$(jq -er .source "$plan")
tree=$(jq -er .tree "$plan")
reference=$(jq -er .reference.revision "$plan")
digest=$(jq -er .reference.archive_sha256 "$plan")
test "$(git -C "$src" rev-parse HEAD)" = "$revision"
test "$(git -C "$src" rev-parse HEAD^{tree})" = "$tree"
test "$(git -C "$ref" rev-parse HEAD)" = "$reference"
test -z "$(git -C "$src" status --porcelain --untracked-files=all)"
test -z "$(git -C "$ref" status --porcelain --untracked-files=all)"
test "$(wc -c < "$archive")" = "$(jq -er .reference.archive_bytes "$plan")"
printf '%s  %s\n' "$digest" "$archive" | sha256sum -c -
sudo install -d -m0755 -o "$(id -u)" -g "$(id -g)" "$root"
mkdir -m0755 "$evidence" "$root/proof" "$root/home" "$root/work"
mv "$src" "$checkout"
refreceipt="$checkout/apps/zxsh/compat/inventory/linux-x86-64-musl/$reference/reference.json"
oracle="$checkout/.work/tmp/xsh-oracle/zxsh-reference-$(sha256sum "$refreceipt" | cut -d' ' -f1)"
mkdir -p "$(dirname "$oracle")"
mv "$ref" "$oracle"
test "$(git -C "$oracle" rev-parse HEAD)" = "$reference"
test "$(sed -n '1p' "$oracle/dev/images.lock")" = "$(jq -er .build.fixture "$plan")"
test "$(jq -er .provenance.build.container_image "$refreceipt")" = "$(jq -er .build.fixture "$plan")"
printf '%s  %s\n' "$(jq -er .provenance.build.dockerfile_sha256 "$refreceipt")" "$oracle/Dockerfile.test" "$(jq -er .provenance.build.cargo_lock_sha256 "$refreceipt")" "$oracle/Cargo.lock" | sha256sum -c -
for f in app-build.zig admit.py run-gates.py zxsh-parity.py zxsh_native.py closed-oracle.json grouped-oracle.json spread-receipt.json text-pattern-selection.json; do
    install -m0644 "$driver/$f" "$root/proof/$f"
done
install -m0644 "$plan" "$root/proof/plan.json"
cp "$refreceipt" "$evidence/reference-receipt.json"
cp "$(dirname "$refreceipt")/tests.tsv" "$evidence/reference-tests.tsv"
printf '%s\n' "$digest" >"$evidence/reference.archive.sha256"
printf '%s\n' "$revision" >"$evidence/bpoz"
printf '%s\n' "$tree" >"$evidence/source.tree"
printf '%s\n' "$oracle" >"$evidence/oracle.path"
uname -a >"$evidence/host"
# Retain exact pinned Rust reference bytes. No Rust or candidate compilation here.
python3 -I -B - "$archive" "$oracle" "$plan" <<'PY'
import hashlib,json,pathlib,stat,sys,zipfile
archive,root,manifest=map(pathlib.Path,sys.argv[1:])
plan=json.loads(manifest.read_bytes())
target="target/x86_64-unknown-linux-musl/verification"
out=root/target
out.mkdir(parents=True)
with zipfile.ZipFile(archive) as z:
    names=z.namelist()
    assert len(names)==len(set(names)) and z.testzip() is None
    for name,digest in plan["reference"]["products"].items():
        member="srv/zxsh-reference/xsh/"+target+"/"+name
        p=out/name
        assert not p.exists() and not p.is_symlink()
        data=z.read(member)
        assert hashlib.sha256(data).hexdigest()==digest
        with p.open("xb") as f: f.write(data)
        p.chmod(0o755)
PY
for name in xsh xsht xsh-test-helper; do
    printf '%s  %s\n' "$(jq -er --arg k "$name" '.reference.products[$k]' "$plan")" "$name"
done >"$evidence/reference-products.sha256"
(cd "$oracle/target/x86_64-unknown-linux-musl/verification"; sha256sum -c "$evidence/reference-products.sha256")
test "$(git -C "$checkout" hash-object apps/zxsh/build.zig)" = "$(jq -er .source_delta.unchanged_build "$plan")"
cp "$checkout/apps/zxsh/build.zig" "$evidence/base-build.zig"
cp "$root/proof/app-build.zig" "$evidence/proof-build.zig"
(cd "$checkout"; git ls-files -z -- apps/zxsh/src apps/zxsh/build.zig libs/process libs/rootfs libs/walk | xargs -0 sha256sum) >"$evidence/source-before.sha256"
sudo chown -hR 1000:1000 "$checkout" "$root/home" "$root/work"
chmod 0755 "$evidence"
sudo chmod 0700 "$root/work"
# Build once under the same unprivileged fixture UID, but keep all host logs host-owned.
set +e
sudo setpriv --reuid 1000 --regid 1000 --clear-groups \
  env HOME="$root/home" PATH="$PATH" bash -euo pipefail -s -- "$checkout" "$evidence" "$revision" "$(jq -er .build.compiler.archive_sha256 "$plan")" "$(jq -er .build.compiler.binary_sha256 "$plan")" <<'BUILD' 2>&1 | tee "$evidence/build.log"
checkout=$1 evidence=$2 revision=$3 archive=$4 compiler=$5
cd "$checkout"
umask 022
test -z "$(git status --porcelain --untracked-files=all)"
printf '%s  %s\n' "$archive" toolchain/zig-0.17.1-x86_64-unknown-linux-musl.tar.xz | sha256sum -c -
unset ZIG_CANDIDATE_PREFIX ZIG_CANDIDATE_PAYLOAD_SHA256 ZIG_EXE ZIG_LIB_DIR
test "$(./zig version)" = 0.17.1
printf '%s  %s\n' "$compiler" "$PWD/.work/toolchain/linux-x86_64-$archive/bin/zig" | sha256sum -c -
restore_build() { cp "$evidence/base-build.zig" "$checkout/apps/zxsh/build.zig"; }
trap restore_build EXIT
cp "$evidence/proof-build.zig" apps/zxsh/build.zig
prefix=$PWD/zig-out
cd apps/zxsh
../../zig build install shared-focused-build -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe -Dnative-tests=true "-Dsource-revision=$revision" --prefix "$prefix" -j1 --summary all --color off --verbose
BUILD
statuses=("${PIPESTATUS[@]}")
set -e
printf '%s\n' "${statuses[0]}" >"$evidence/build.status"
printf '%s\n' "${statuses[1]}" >"$evidence/build.tee.status"
# Independently restore the original bytes even when compilation failed.
restore_status=0
sudo setpriv --reuid 1000 --regid 1000 --clear-groups cp "$evidence/base-build.zig" "$checkout/apps/zxsh/build.zig" || restore_status=$?
printf '%s\n' "$restore_status" >"$evidence/source-restore.status"
manifest_status=0
(cd "$checkout"; git -c "safe.directory=$checkout" ls-files -z -- apps/zxsh/src apps/zxsh/build.zig libs/process libs/rootfs libs/walk | xargs -0 sha256sum) >"$evidence/source-after.sha256" || manifest_status=$?
printf '%s\n' "$manifest_status" >"$evidence/source-manifest.status"
# Materialize every emitted ordinary product and native unit before validators.
# Their raw availability is not success; the following workflow uploads them
# even if the compiler or an admission gate fails.
mkdir "$evidence/products" "$evidence/raw-unit"
bin="$checkout/zig-out/bin"
for name in zxsh zxsht xsh-test-helper; do
    if test -f "$bin/$name" && test ! -L "$bin/$name"; then
        install -m0755 "$bin/$name" "$evidence/products/$name"
        (cd "$evidence/products"; sha256sum "$name") >>"$evidence/products.sha256"
    fi
done
if test -f "$bin/shared-focused-test" && test ! -L "$bin/shared-focused-test"; then
    install -m0755 "$bin/shared-focused-test" "$evidence/raw-unit/shared-focused-test"
    (cd "$evidence/raw-unit"; sha256sum shared-focused-test) >"$evidence/raw-unit/unit.sha256"
fi
for f in build.log build.status build.tee.status source-restore.status source-manifest.status base-build.zig proof-build.zig source-before.sha256 source-after.sha256 source.tree bpoz host reference-receipt.json reference.archive.sha256; do
    cp "$evidence/$f" "$evidence/raw-unit/$f"
done
jq -n --arg revision "$revision" --arg tree "$tree" --arg reference "$reference" --arg install "$bin" \
  --arg run "$GITHUB_RUN_ID" --arg attempt "$GITHUB_RUN_ATTEMPT" \
  '{revision:$revision,tree:$tree,reference:$reference,install_path:$install,target:"x86_64-linux-musl",optimize:"ReleaseSafe",native_tests:true,run:$run,attempt:$attempt,classification:"focused diagnostic verification only"}' >"$evidence/product.json"
test "${statuses[0]}" -eq 0
test "${statuses[1]}" -eq 0
test "$restore_status" -eq 0
test "$manifest_status" -eq 0
test -f "$evidence/raw-unit/shared-focused-test"
test "$(wc -l <"$evidence/products.sha256")" -eq 3
