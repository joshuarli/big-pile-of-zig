#!/usr/bin/env bash
set -euo pipefail
# Isolated evidence-only driver. No reference promotion, strict gate or release.
root=/srv/bpoz-q
fixture=bpoz-zxsh-source
pin=b29303014216eda9e3ec3625f37d1b89d9003c34
image=oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f
label="${GITHUB_RUN_ID:?}.${GITHUB_RUN_ATTEMPT:?}"
driver="${PWD}/driver/.github/proof"
scope="$driver/zxsh-source-scope.json"
[[ "$(uname -sm)" == "Linux x86_64" && ! -e "$root" ]]
sudo install -d -o "$(id -u)" "$root"
mkdir "$root/evidence"
e="$root/evidence"
# Fetch only the read-only metadata and original verified Rust artifact in prior workflow step.
cp "$RUNNER_TEMP/reference-job.json" "$RUNNER_TEMP/executor-job.json" "$e/"
cp "$RUNNER_TEMP/reference-metadata.json" "$e/"
cp "$scope" "$driver/zxsh-source-capture.py" "$driver/zxsh-source-verify.py" "$driver/zxsh-source-review.py" "$driver/zxsh-source-rc2-receipt.json" "$0" "$e/"
sha256sum "$e"/zxsh-source-* >"$e/driver.sha256"
uname -a >"$e/host"
printf '%s\n' "$GITHUB_SHA" >"$e/driver-revision"
printf '%s  %s\n' "$(jq -er .reference.artifact_sha256 "$scope")" "$RUNNER_TEMP/reference.zip" | sha256sum -c -
cp "$RUNNER_TEMP/reference.zip.sha256" "$e/"  # exact downloaded ZIP digest

for arm in base head; do
    mv "$arm" "$root/$arm"
    mkdir "$e/$arm"
    rev="$BASE"; tree="$BASE_TREE"
    if [[ "$arm" == head ]]; then rev="$HEAD"; tree="$HEAD_TREE"; fi
    cd "$root/$arm"
    test "$(git rev-parse HEAD)" = "$rev"
    test "$(git rev-parse HEAD^{tree})" = "$tree"
    test -z "$(git status --porcelain --untracked-files=all)"
    test "$(git hash-object scripts/zxsh-parity.py)" = 641e54d68cf55791d545672a4e52513582728fb6
    test "$(git hash-object scripts/zxsh-parity-gate.sh)" = e1b4ea915e5ecbe0134f1b73e24506f2b3bfefc7
    test "$(git hash-object apps/zxsh/compat/pins.json)" = dcb2d3b7fc2ed91420ec5b86460fa9c1ed54548f
    ref="apps/zxsh/compat/inventory/linux-x86-64-musl/$pin/reference.json"
    test "$(git hash-object "$ref")" = b5f45051eeedbee20fa6068af67b32e9cb25efe5
    printf '%s  %s\n' "$(jq -er .inventory_sha256 "$scope")" "$(dirname "$ref")/tests.tsv" \
      "$(jq -er .passing_sha256 "$scope")" "apps/zxsh/compat/progress/linux-x86-64-musl/$pin/passing.txt" | sha256sum -c -
    git ls-tree -r HEAD >"$e/$arm/tree"
    printf '%s\n' "$rev" "$tree" >"$e/$arm/source"
    cd "$GITHUB_WORKSPACE"
done
python3 -I -B - "$scope" "$e" <<'PY'
import json, pathlib, sys
scope=json.load(open(sys.argv[1])); e=pathlib.Path(sys.argv[2])
def leaves(arm):
    return {line.split("\t",1)[1]:line.split("\t",1)[0] for line in (e/arm/"tree").read_text().splitlines()}
before,after=leaves("base"),leaves("head")
changed={p for p in before.keys()|after.keys() if before.get(p)!=after.get(p)}
assert changed == scope["changed"].keys(), changed
assert all(after[p] == f"100644 blob {blob}" for p,blob in scope["changed"].items())
PY
# Retain the exact frozen inventory bytes for independent offline replay.
cp "$root/base/apps/zxsh/compat/inventory/linux-x86-64-musl/$pin/tests.tsv" "$e/frozen-tests.tsv"
cp "$root/base/apps/zxsh/compat/progress/linux-x86-64-musl/$pin/passing.txt" "$e/frozen-passing.txt"
# Verify every recorded direct fixture blob before any execution.
cd "$root/head"
while IFS=$'\t' read -r path blob; do
    test "$(git hash-object "$path")" = "$blob"
done < <(jq -r '.direct[]|[.input,.blob]|@tsv' "$scope")

for arm in base head; do
    cd "$root/$arm"
    rev=$(git rev-parse HEAD)
    ./zig version | tee "$e/$arm/zig.version"
    grep -Fxq '0.17.1' "$e/$arm/zig.version"
    ./zig build zxsh-build -j2 -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe -Dzxsh-native-tests=true \
        "-Dzxsh-source-revision=$rev" --prefix zig-out --summary all 2>&1 | tee "$e/$arm/build.log"
    test -z "$(git status --porcelain --untracked-files=all)"
    test "$(zig-out/bin/zxsh --version)" = "xsh 0.0.1 ($rev)"
    (cd zig-out/bin; sha256sum zxsh zxsht xsh-test-helper) >"$e/$arm/products.sha256"
    mkdir "$e/$arm/products"
    cp zig-out/bin/{zxsh,zxsht,xsh-test-helper} "$e/$arm/products/"
    # Existing pinned oracle restore layout, byte-identical reference in both checkouts.
    ref="apps/zxsh/compat/inventory/linux-x86-64-musl/$pin/reference.json"
    oracle="$PWD/.work/tmp/xsh-oracle/zxsh-reference-$(sha256sum "$ref" | cut -d' ' -f1)"
    mkdir -p "$(dirname "$oracle")"
    if [[ "$arm" == base ]]; then
        git clone --quiet https://github.com/laputa-systems/xsh "$oracle"
        git -C "$oracle" checkout --quiet --detach "$pin"
        test "$(git -C "$oracle" rev-parse HEAD^{tree})" = "$(jq -er .reference.tree "$scope")"
        test "$(sed -n 1p "$oracle/dev/images.lock")" = "$image"
        test "$(jq -r .provenance.build.container_image "$ref")" = "$image"
        printf '%s  %s\n' "$(jq -r .provenance.build.dockerfile_sha256 "$ref")" "$oracle/Dockerfile.test" \
            "$(jq -r .provenance.build.cargo_lock_sha256 "$ref")" "$oracle/Cargo.lock" | sha256sum -c -
        git -C "$oracle" rev-parse --verify 'typing-inference-1040^{commit}'
        native=target/x86_64-unknown-linux-musl/verification
        mkdir -p "$oracle/$native"
        for name in xsh xsht xsh-test-helper; do
            unzip -p "$RUNNER_TEMP/reference.zip" "srv/zxsh-reference/xsh/$native/$name" >"$oracle/$native/$name"
            chmod 755 "$oracle/$native/$name"
        done
        base_oracle="$oracle"
    else
        cp -a "$base_oracle" "$oracle"
    fi
    test "$(git -C "$oracle" rev-parse HEAD)" = "$pin"
    test -z "$(git -C "$oracle" status --porcelain --untracked-files=no)"
    for name in xsh xsht xsh-test-helper; do
        key=$(tr '-' '_' <<<"$name")_sha256
        hash=$(jq -er --arg key "$key" '.[$key]' "$ref")
        test "$hash" = "$(jq -er --arg name "$name" '.reference.verification_products_sha256[$name]' "$scope")"
        printf '%s  %s\n' "$hash" "$oracle/target/x86_64-unknown-linux-musl/verification/$name" | sha256sum -c -
    done
    cp "$ref" "$e/$arm/reference.json"
    printf '%s\n' "$oracle" >"$e/$arm/oracle"
done
# One stock fixture, no privileged/security option/sysctl changes; both arms run serially as uid/gid 1000.
cp "$driver/zxsh-source-capture.py" "$root/capture.py"
sudo chown -R 1000:1000 "$root"
docker run -d --init --platform linux/amd64 --name "$fixture" --label "org.laputa.zxsh-proof=$label" \
    -v "$root:$root" -w "$root/base" "$image" \
    sh -ec 'apk add --no-cache openssl=3.5.10-r0; touch /ready; exec tail -f /dev/null' >"$RUNNER_TEMP/zxsh-source-fixture.id"
for ((i=0; i<90; i++)); do
    if docker exec "$fixture" test -e /ready; then break; fi
    sleep 1
done
docker exec "$fixture" test -e /ready
docker inspect --format '{{.Id}} {{.Config.Image}} {{.Image}} {{.HostConfig.Privileged}} {{.HostConfig.SecurityOpt}}' "$fixture" | sudo tee "$e/fixture"
test "$(docker inspect --format '{{.HostConfig.Privileged}} {{len .HostConfig.SecurityOpt}} {{len .HostConfig.Sysctls}}' "$fixture")" = "false 0 0"
docker exec --user 1000:1000 "$fixture" sh -ec 'id; uname -a; grep -E "^(Seccomp|NoNewPrivs):" /proc/self/status; openssl version' | sudo tee "$e/fixture-env"
mapfile -t files < <(jq -er '.files[]' "$scope")
test "${#files[@]}" -eq 13
native_args=()
for file in "${files[@]}"; do native_args+=(--native-only "$file"); done
for arm in base head; do
    dir="$root/$arm"; oracle=$(cat "$e/$arm/oracle")
    # Identical prelude to the stock launcher; only the sidecar captures data
    # before the original scorer would discard it. No changed scoring.
    docker exec --user 1000:1000 --workdir "$dir" "$fixture" python3.15 -I -B -c '
import sys
from pathlib import Path
sys.path.insert(0, "scripts")
from zxsh_native import require_musl, require_static_linux
require_musl(Path("zig-out/bin/zxsh"))
require_musl(Path("zig-out/bin/zxsht"))
require_static_linux(Path("zig-out/bin/xsh-test-helper"))
' | sudo tee "$e/$arm/abi"
    rc=0
    docker exec --user 1000:1000 --workdir "$dir" --env HOME=/home/compat \
        --env "XSH_REPO=$oracle" --env "ZXSH_PARITY_EXECUTION=linux-x86-64-fixture:$fixture" \
        "$fixture" sh -ec '
        test "$(id -u)" = 1000
        git -C "$XSH_REPO" rev-parse --git-dir >/dev/null
        python3.15 -I -c "import ssl; assert ssl.OPENSSL_VERSION.startswith(\"Rustls \"), ssl.OPENSSL_VERSION"
        openssl version >/dev/null
        umask 0022
        mkdir -p .work
        exec flock .work/zxsh-parity-fixture.lock python3 -I -B "$@"
    ' zxsh-source "$root/capture.py" "$e/$arm/capture" --candidate-from-build --native "$dir/zig-out/bin/zxsht" "${native_args[@]}" \
        2>&1 | sudo tee "$e/$arm/native.log" || rc=$?
    printf '%s\n' "$rc" | sudo tee "$e/$arm/native.status"
    # Archive actual runner result and bounded original evidence directories;
    # no verdict edit, no use of a preceding receipt on failure.
    receipts=("$dir"/.work/tmp/zxsh-parity/receipts/*-native-*.json)
    test "${#receipts[@]}" = 1 && test -f "${receipts[0]}"
    sudo cp "${receipts[0]}" "$e/$arm/native.json"
    rdir="$dir/.work/tmp/zxsh-parity/evidence/$(basename "${receipts[0]}" .json)"
    if [[ -d "$rdir" ]]; then sudo cp -R "$rdir" "$e/$arm/original-evidence"; fi
done
# Exact same direct fixtures, with the head checkout path used for all three arms.
# Preserve the expected rc2 negative control; do not require an artificial rc0.
rust="$(cat "$e/base/oracle")/target/x86_64-unknown-linux-musl/verification/xsh"
while IFS=$'\t' read -r name path; do
    leaf="${name//\//_}"
    for arm in rust base head; do
        exe="$rust"; [[ "$arm" == rust ]] || exe="$root/$arm/zig-out/bin/zxsh"
        dest="$e/direct/$arm/$leaf"; sudo install -d -o "$(id -u)" -g "$(id -g)" "$dest"
        scratch="$root/direct-$arm-$leaf"
        sudo install -d -o 1000 -g 1000 "$scratch" "$scratch/home" "$scratch/tmp"
        rc=0
        docker exec --user 1000:1000 --workdir "$root/head" "$fixture" timeout 120 env -i PATH=/usr/bin:/bin LC_ALL=C.UTF-8 TZ=UTC \
            "HOME=$scratch/home" "TMPDIR=$scratch/tmp" ZXSH_PARITY_SIZE=41 "$exe" "$root/head/$path" \
            > "$dest/stdout" 2> "$dest/stderr" || rc=$?
        printf '%s\n' "$rc" >"$dest/status"
    done
done < <(jq -er '.direct[]|[.id,.input]|@tsv' "$scope")
# Final source/product and reference hash checks, then verify source-only scope.
for arm in base head; do
    dir="$root/$arm"
    docker exec --user 1000:1000 --workdir "$dir" "$fixture" sh -ec 'test -z "$(git status --porcelain --untracked-files=all)"'
    (cd "$dir/zig-out/bin"; sha256sum -c "$e/$arm/products.sha256")
    oracle=$(cat "$e/$arm/oracle")
    for name in xsh xsht xsh-test-helper; do
        printf '%s  %s\n' "$(jq -er --arg name "$name" '.reference.verification_products_sha256[$name]' "$scope")" \
            "$oracle/target/x86_64-unknown-linux-musl/verification/$name" | sha256sum -c -
    done
done
sudo chown -R "$(id -u):$(id -g)" "$e"
# Preserve the original comparator's verdict, then independently replay only
# the six previously reviewed reason fingerprints and the exact rc2 witness.
# Any other failure remains fatal. A green replay is source evidence only.
raw_rc=0
python3 -I -B "$driver/zxsh-source-verify.py" "$root" "$scope" "$BASE" "$BASE_TREE" "$HEAD" "$HEAD_TREE" || raw_rc=$?
[[ "$raw_rc" == 0 || "$raw_rc" == 1 ]] || exit "$raw_rc"
test -s "$e/source-verdict.json"
printf '%s\n' "$raw_rc" > "$e/raw-verifier.status"
python3 -I -B "$driver/zxsh-source-review.py" "$e" "$scope" "$e/frozen-tests.tsv" "$e/frozen-passing.txt" "$e/zxsh-source-rc2-receipt.json" "$BASE" "$BASE_TREE" "$HEAD" "$HEAD_TREE" | tee "$e/source-review.json"
