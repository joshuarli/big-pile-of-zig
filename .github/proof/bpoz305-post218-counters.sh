#!/usr/bin/env bash
# Detached BPOZ305 diagnostic only; two actual source builds, no release.
set -euo pipefail
phase=$1
root=/srv/bpoz-q
evidence=$root/evidence
receipts=$evidence/receipts
fixture=bpoz-linux-fixtures
label="${GITHUB_RUN_ID:?}.${GITHUB_RUN_ATTEMPT:?}.bpoz305"
fixture_file=$receipts/fixture.id
fixture_identity() {
    local id
    id=$(cat "$fixture_file")
    [[ "$id" =~ ^[0-9a-f]{64}$ ]]
    test "$(docker inspect --format '{{.Name}} {{index .Config.Labels "org.laputa.zxsh-proof"}}' "$id")" = "/$fixture $label"
}
restore_evidence() {
    if [[ -d "$evidence" && ! -L "$evidence" ]]; then
        sudo chown -R "$(id -u):$(id -g)" "$evidence"
    fi
}
if [[ "$phase" == cleanup ]]; then
    [[ -s "$fixture_file" ]] || exit 0
    id=$(cat "$fixture_file")
    [[ "$id" =~ ^[0-9a-f]{64}$ ]]
    if docker inspect "$id" >/dev/null 2>&1; then
        fixture_identity
        docker rm -f "$id" >/dev/null
    fi
    exit 0
fi

test "$(uname -s):$(uname -m)" = Linux:x86_64
case "$phase" in
    builds) test "$#" -eq 5 ;;
    observe) test "$#" -eq 2 ;;
    *) exit 2 ;;
esac

if [[ "$phase" == builds ]]; then
    off=$2 on=$3 archive=$4 ref_archive=$5
    test ! -e "$root"
    sudo install -d -o "$(id -u)" "$root"
    mkdir -p "$receipts" "$root/tools"
    trap restore_evidence EXIT
    for source in "$off" "$on"; do
        test "$(git -C "$source" rev-parse HEAD)" = "$OVERLAY_REVISION"
        test "$(git -C "$source" rev-parse 'HEAD^{tree}')" = "$OVERLAY_TREE"
        test -z "$(git -C "$source" status --porcelain --untracked-files=all)"
    done
    printf '%s  %s\n' "$BASELINE_ARCHIVE_SHA256" "$archive" "$XSH_REFERENCE_ARCHIVE_SHA256" "$ref_archive" | sha256sum -c -
    printf '%s\n' "$BASELINE_ARCHIVE_SHA256" > "$receipts/baseline.archive.sha256"
    printf '%s\n' "$XSH_REFERENCE_ARCHIVE_SHA256" > "$receipts/reference.archive.sha256"
    printf '%s\n' "$BASELINE_REVISION $BASELINE_TREE" "$OVERLAY_REVISION $OVERLAY_TREE" > "$receipts/source-identities.txt"
    uname -a > "$receipts/host.txt"

    # Refuse duplicate/missing ZIP names and extract only named files, never
    # paths supplied by an archive. Baseline is the actual frozen graph build.
    member() {
        local zip=$1 name=$2 out=$3
        test "$(unzip -Z1 "$zip" | grep -Fxc "$name")" = 1
        unzip -p "$zip" "$name" > "$out"
    }
    mkdir -p "$evidence/products/baseline/bin"
    member "$archive" product.json "$receipts/baseline-product.json"
    member "$archive" products.sha256 "$receipts/baseline-products.sha256"
    member "$archive" product-abi.log "$receipts/baseline-abi.log"
    member "$archive" reference-receipt.json "$receipts/reference-receipt.json"
    member "$archive" gates.tsv "$receipts/baseline-gates.tsv"
    test "$(cat "$receipts/baseline-gates.tsv")" = $'build\t0'
    test "$(cat "$receipts/baseline-abi.log")" = 'static Linux x86-64; zxsh and zxsht musl verified'
    jq -e --arg rev "$BASELINE_REVISION" --arg tree "$BASELINE_TREE" --arg reference "$XSH_REFERENCE" '
      .revision == $rev and .tree == $tree and .reference == $reference and
      .install_path == "/srv/bpoz-q/bpoz/zig-out/bin" and .target == "x86_64-linux-musl" and
      .optimize == "ReleaseSafe" and .native_tests == true and .run == "52243238517" and .attempt == "1" and .mode == "first"
    ' "$receipts/baseline-product.json" >/dev/null
    cat > "$receipts/baseline-expected.sha256" <<'SHA'
97588d58439c809e3adff255b59f7530240e1a791347fc5a411fbf5988830294  zxsh
984bab0d845be39ab48cf34ce4b85baae978fe9b79172630fe66ce014c4122b1  zxsht
9260da7ad67f37372f353c6f6bd862ea98639eed0d60a60097d3cba3137a4e27  xsh-test-helper
SHA
    cmp "$receipts/baseline-products.sha256" "$receipts/baseline-expected.sha256"
    for name in zxsh zxsht xsh-test-helper; do
        member "$archive" "products/$name" "$evidence/products/baseline/bin/$name"
        chmod 755 "$evidence/products/baseline/bin/$name"
    done
    (cd "$evidence/products/baseline/bin"; sha256sum -c "$receipts/baseline-products.sha256")

    # Reproduce the actual source-graph working directory, HOME, user,
    # pinned reference worktree and controls of the frozen graph build.
    # No third baseline compile, no unrelated gate or host sysctl change.
    reference_rel=apps/zxsh/compat/inventory/linux-x86-64-musl/$XSH_REFERENCE/reference.json
    cmp "$off/$reference_rel" "$receipts/reference-receipt.json"
    cmp "$on/$reference_rel" "$receipts/reference-receipt.json"
    test "$(jq -er .target "$off/apps/zxsh/compat/pins.json")" = "$XSH_REFERENCE"
    git clone --quiet https://github.com/laputa-systems/xsh "$root/reference-template"
    git -C "$root/reference-template" checkout --quiet --detach "$XSH_REFERENCE"
    test "$(git -C "$root/reference-template" rev-parse HEAD)" = "$XSH_REFERENCE"
    test -z "$(git -C "$root/reference-template" status --porcelain --untracked-files=no)"
    git -C "$root/reference-template" rev-parse --verify 'typing-inference-1040^{commit}' > "$receipts/reference-branch.txt"
    test "$(sed -n 1p "$root/reference-template/dev/images.lock")" = "$FIXTURE_IMAGE"
    test "$(jq -er .provenance.build.container_image "$receipts/reference-receipt.json")" = "$FIXTURE_IMAGE"
    printf '%s  %s\n' "$(jq -er .provenance.build.dockerfile_sha256 "$receipts/reference-receipt.json")" "$root/reference-template/Dockerfile.test" | sha256sum -c -
    printf '%s  %s\n' "$(jq -er .provenance.build.cargo_lock_sha256 "$receipts/reference-receipt.json")" "$root/reference-template/Cargo.lock" | sha256sum -c -
    native=target/x86_64-unknown-linux-musl/verification
    mkdir -p "$root/reference-template/$native"
    for name in xsh xsht xsh-test-helper; do
        dest="$root/reference-template/$native/$name"
        member "$ref_archive" "srv/zxsh-reference/xsh/$native/$name" "$dest"
        key=$(tr '-' '_' <<<"$name")_sha256
        printf '%s  %s\n' "$(jq -er --arg key "$key" '.[$key]' "$receipts/reference-receipt.json")" "$dest" | sha256sum -c -
        chmod 755 "$dest"
    done
    test -z "$(git -C "$root/reference-template" status --porcelain --untracked-files=no)"
    docker info >/dev/null
    for arm in off on; do
        source=$off
        [[ "$arm" == off ]] || source=$on
        test ! -e "$root/bpoz"
        test ! -e "$root/home"
        mv "$source" "$root/bpoz"
        mkdir "$root/home"
        oracle="$root/bpoz/.work/tmp/xsh-oracle/zxsh-reference-$(sha256sum "$root/bpoz/$reference_rel" | cut -d' ' -f1)"
        mkdir -p "$(dirname "$oracle")"
        cp -a "$root/reference-template" "$oracle"
        if [[ "$arm" == off ]]; then
            docker run -d --init --platform linux/amd64 --name "$fixture" --label "org.laputa.zxsh-proof=$label" \
                -v "$root:$root" -w "$root/bpoz" "$FIXTURE_IMAGE" \
                sh -ec 'touch /ready; exec tail -f /dev/null' > "$fixture_file"
            fixture_identity
            for ((i=0; i<90; i++)); do
                if docker exec "$fixture" test -e /ready; then break; fi
                sleep 1
            done
            docker exec "$fixture" test -e /ready
            docker inspect --format '{{.Id}} {{.Config.Image}} {{.Image}} {{.HostConfig.SecurityOpt}}' "$fixture" > "$receipts/fixture.txt"
            docker exec "$fixture" sh -ec 'test "$(uname -m)" = x86_64; python3.15 --version; command -v readelf; command -v nm' > "$receipts/fixture-tools.txt"
        else
            fixture_identity
        fi
        sudo chown -R 1000:1000 "$root/bpoz" "$root/home" "$root/tools" "$evidence"
        result=0
        sudo setpriv --reuid 1000 --regid 1000 --groups "1000,$(stat -c %g /var/run/docker.sock)" \
            env "HOME=$root/home" "PATH=$root/tools:$PATH" "XSH_REPO=$oracle" "ZXSH_PARITY_FIXTURE_CONTAINER=$fixture" \
                "GITHUB_RUN_ID=${GITHUB_RUN_ID:-unknown}" "GITHUB_RUN_ATTEMPT=${GITHUB_RUN_ATTEMPT:-unknown}" "RUNNER_NAME=${RUNNER_NAME:-unknown}" \
            bash -euo pipefail -s -- "$root" "$arm" "$BASELINE_REVISION" "$OVERLAY_REVISION" "$OVERLAY_TREE" "$XSH_REFERENCE" <<'BUILD' || result=$?
root=$1 arm=$2 stamp=$3 actual=$4 tree=$5 pin=$6
cd "$root/bpoz"
receipts="$root/evidence/receipts"
test "$(id -u):$(id -g)" = 1000:1000
test "$(git rev-parse HEAD)" = "$actual"
test "$(git rev-parse 'HEAD^{tree}')" = "$tree"
test -z "$(git status --porcelain --untracked-files=all)"
test "$(./zig version)" = 0.17.1
./zig env > "$receipts/$arm-zig-env.txt"
opts=(zxsh-build -Dzxsh-native-tests=true -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe "-Dzxsh-source-revision=$stamp")
if [[ "$arm" == on ]]; then opts+=(-Dzxsh-eval-counters=true); fi
printf '%s\n' ./zig build "${opts[@]}" > "$receipts/$arm-command.txt"
status=0
./zig build "${opts[@]}" > "$receipts/$arm-build.log" 2>&1 || status=$?
printf '%s\n' "$status" > "$receipts/$arm-build.status"
cat "$receipts/$arm-build.log"
test "$status" = 0
bin=$(realpath zig-out/bin)
test "$bin" = /srv/bpoz-q/bpoz/zig-out/bin
out="$root/evidence/products/$arm/bin"
mkdir -p "$out"
for name in zxsh zxsht xsh-test-helper; do
    test -f "$bin/$name" && test -x "$bin/$name"
    cp "$bin/$name" "$out/$name"
done
(cd "$out"; sha256sum zxsh zxsht xsh-test-helper > "$receipts/$arm-products.sha256")
(cd "$bin"; sha256sum -c "$receipts/$arm-products.sha256")
"$bin/zxsh" --version > "$receipts/$arm-version.txt"
case "$(cat "$receipts/$arm-version.txt")" in xsh*" ($stamp)") ;; *) exit 1 ;; esac
jq -n --arg revision "$actual" --arg tree "$tree" --arg version_stamp "$stamp" --arg reference "$pin" --arg arm "$arm" \
    '{revision:$revision,tree:$tree,version_stamp:$version_stamp,reference:$reference,arm:$arm,install_path:"/srv/bpoz-q/bpoz/zig-out/bin",target:"x86_64-linux-musl",optimize:"ReleaseSafe",native_tests:true}' > "$receipts/$arm-product.json"
test -z "$(git status --porcelain --untracked-files=all)"
BUILD
        restore_evidence
        test "$result" = 0
        if [[ "$arm" == off ]]; then
            # The next arm must start with the same path and a fresh private
            # HOME/cache. This runner owns precisely these checked-out paths.
            test "$(sudo git -c "safe.directory=$root/bpoz" -C "$root/bpoz" rev-parse HEAD)" = "$OVERLAY_REVISION"
            sudo rm -rf -- "$root/bpoz" "$root/home"
        fi
    done
    exit 0
fi

# Observation reads the exact three products; it never rebuilds or rewrites
# them. Use the same pinned b293 fixture image as the original graph receipt.
controller=$2
fixture_identity
test "$(docker inspect --format '{{.State.Running}}' "$fixture")" = true
trap restore_evidence EXIT
for arm in baseline off on; do
    (cd "$evidence/products/$arm/bin"; sha256sum -c "$receipts/$arm-products.sha256")
done
sudo chown -R 1000:1000 "$evidence"
# The source checkout stays at the exact overlay; only the controller files
# are copied into the disposable evidence tree for the fixture to read.
sudo cp "$controller/scripts/zxsh-eval-counter-diagnostic.py" "$evidence/controller.py"
sudo cp "$controller/scripts/zxsh-eval-counter-sections.py" "$evidence/sections.py"
sudo chown 1000:1000 "$evidence/controller.py" "$evidence/sections.py"
docker exec --user 1000:1000 --workdir "$root/bpoz" "$fixture" \
    python3.15 -I -B "$evidence/sections.py" "$evidence" "$root/bpoz/scripts"
docker exec --user 1000:1000 --workdir "$root/bpoz" "$fixture" \
    python3.15 -I -B "$evidence/controller.py" "$receipts/functional" "$evidence/products"
for arm in baseline off on; do
    (cd "$evidence/products/$arm/bin"; sha256sum -c "$receipts/$arm-products.sha256")
done
python3 -I -B - "$receipts/sections.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert all(row["text_sha256"] for row in d["baseline_off_equal"].values()), "default-off code section mismatch; preserve actual functional/section receipts"
PY
