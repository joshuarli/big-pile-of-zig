#!/usr/bin/env bash
set -euo pipefail
# Inert template: all producer facts must be filled from independently
# admitted actual focus artifact bytes. Never use defaults or previous products.
[[ '18214623916' =~ ^[1-9][0-9]*$ && '53586155' =~ ^[1-9][0-9]*$ &&
   '52684470541' =~ ^[1-9][0-9]*$ && '1' =~ ^[1-9][0-9]*$ &&
   '79213440' =~ ^[1-9][0-9]*$ && '94507992' =~ ^[1-9][0-9]*$ &&
   '4744896' =~ ^[1-9][0-9]*$ ]] || { echo 'unbound graph producer identity' >&2; exit 2; }
for digest in '961ca385573db3ca99215a5abf1987cea805ac0ca4468b5909b7eeba3350897b' '71232dc7c8099f20d95e01207c5ab0bd064ae5313761c65926d93d3ebfc34935' 'd9589519a239243bc427b1ed6b9943d396ad04225ee3e72f84643788f2cdc775' 'b40829a5bc10c040b83b070e4d5b7a93e4099ee866899767dbe679609a620b21'; do
    [[ "$digest" =~ ^[0-9a-f]{64}$ ]] || { echo 'unbound graph producer digest' >&2; exit 2; }
done
phase=$1
mode=$2
case "$phase" in
    prepare) test "$#" -eq 9; source=$3; archive=$4; candidate_archive=$5; unit_archive=$6; producer_job=$7; producer_admission=$8; executor_job=$9 ;;
    native|remaining|cleanup) test "$#" -eq 2 ;;
    *) exit 2 ;;
esac
root=/srv/bpoz-q
fixture=bpoz-linux-fixtures
target=b29303014216eda9e3ec3625f37d1b89d9003c34
stuff=3bc0b34cddd332c4b0ceaaaa334e0fff2b743068
buildlib=27b1edeac487e88a971552f7f458ea6c3d38c63a
usr=1cd4f5da9084c628c09f3ff89750f17e8cbf2716
triple=x86_64-unknown-linux-musl
image=oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f
test "$(uname -s):$(uname -m)" = Linux:x86_64
case "$mode" in
    first) digest=5ef7711bdd2defc8432443b31e52dde3505d8524bd6763ed753c272448b0c5d5 ;;
    second) digest=07b94450ef87c6b143ec04d696c772ac580420223a00113c1df58467af32f754 ;;
    *) exit 2 ;;
esac
label="${GITHUB_RUN_ID:?}.${GITHUB_RUN_ATTEMPT:?}.$mode"
fixture_id_file="$root/evidence/fixture.id"
fixture_identity() {
    local id
    id=$(cat "$fixture_id_file")
    [[ "$id" =~ ^[0-9a-f]{64}$ ]] || return 1
    test "$(docker inspect --format '{{.Name}} {{index .Config.Labels "org.laputa.zxsh-proof"}}' "$id")" = "/$fixture $label"
}
if [[ "$phase" == cleanup ]]; then
    [[ -s "$fixture_id_file" ]] || exit 0
    fixture_id=$(cat "$fixture_id_file")
    [[ "$fixture_id" =~ ^[0-9a-f]{64}$ ]] || exit 1
    if docker inspect "$fixture_id" >/dev/null 2>&1; then
        fixture_identity
        docker rm -f "$fixture_id" >/dev/null
    fi
    exit 0
fi

if [[ "$phase" == prepare ]]; then
    test ! -e "$root"
printf '%s  %s\n' "$digest" "$archive" | sha256sum -c -
sudo install -d -o "$(id -u)" "$root"
mv "$source" "$root/bpoz"
mkdir -p "$root"/{evidence,tools,home}
# Preserve the actual current executor identity even if later preparation refuses.
cp "$executor_job" "$root/evidence/executor-job.json"
uname -a >"$root/evidence/executor-host"
hostname >"$root/evidence/executor-hostname"
printf '%s\n' "${RUNNER_NAME-UNSET}" >"$root/evidence/executor-runner-name"
printf '%s\n' "${GITHUB_RUN_ID-UNSET}" >"$root/evidence/executor-run-id"
printf '%s\n' "${GITHUB_RUN_ATTEMPT-UNSET}" >"$root/evidence/executor-run-attempt"
printf '%s\n' "${GITHUB_SHA-UNSET}" >"$root/evidence/executor-driver"
cd "$root/bpoz"
revision=$(git rev-parse HEAD)
test "$revision" = 6658d2f9d2384dc03c78796000cd37fecef5ead4
test "$(git rev-parse HEAD^{tree})" = 1eed10b16dc15b8e25201d6faeea6d81782d58b1
test -z "$(git status --porcelain --untracked-files=all)"
test "$(jq -r .target apps/zxsh/compat/pins.json)" = "$target"
reference=apps/zxsh/compat/inventory/linux-x86-64-musl/$target/reference.json
oracle="$PWD/.work/tmp/xsh-oracle/zxsh-reference-$(sha256sum "$reference" | cut -d' ' -f1)"
mkdir -p "$(dirname "$oracle")"
git clone --quiet https://github.com/laputa-systems/xsh "$oracle"
git -C "$oracle" checkout --quiet --detach "$target"
test "$(git -C "$oracle" rev-parse HEAD)" = "$target"
test -z "$(git -C "$oracle" status --porcelain --untracked-files=no)"
test "$(sed -n 1p "$oracle/dev/images.lock")" = "$image"
test "$(jq -r .provenance.build.container_image "$reference")" = "$image"
printf '%s  %s\n' "$(jq -r .provenance.build.dockerfile_sha256 "$reference")" "$oracle/Dockerfile.test" | sha256sum -c -
printf '%s  %s\n' "$(jq -r .provenance.build.cargo_lock_sha256 "$reference")" "$oracle/Cargo.lock" | sha256sum -c -
git -C "$oracle" rev-parse --verify 'typing-inference-1040^{commit}'
native=target/$triple/verification
bins="$oracle/$native"
mkdir -p "$bins"
for name in xsh xsht xsh-test-helper; do
    unzip -p "$archive" "srv/zxsh-reference/xsh/$native/$name" >"$bins/$name"
    chmod 755 "$bins/$name"
    key=$(tr '-' '_' <<<"$name")_sha256
    printf '%s  %s\n' "$(jq -er --arg key "$key" '.[$key]' "$reference")" "$bins/$name" | sha256sum -c -
done
unzip -p "$archive" "srv/zxsh-reference/$mode.jsonl" >"$root/evidence/reference.jsonl"
printf '%s\n' "$digest" >"$root/evidence/reference.archive.sha256"
cp "$reference" "$root/evidence/reference-receipt.json"
cp "$(dirname "$reference")/tests.tsv" "$root/evidence/reference-tests.tsv"

# Admit both original focused artifacts and exact GitHub producer job;
# no candidate build or invented old producer schema.
python3 -I -B "$producer_admission" "$candidate_archive" "$unit_archive" "$producer_job" "$root"
# Causal admission-only run52693847266 artifact18217685188 (ZIP
# 15c124e07fde329b0999b86f8cd988e356ed95365de9f88e1dc77bd1dc7612e5)
# proved hostname/uname is byte-identical across distinct official runner
# identities. Preserve both host snapshots; use stronger provider job/runner
# identity and actual process-environment agreement, not hostname inequality.
test "$(jq -er .runner_name "$root/evidence/producer-job.json")" != "${RUNNER_NAME:?}"
test "${GITHUB_RUN_ID:?}" != 52684470541
test "${GITHUB_RUN_ATTEMPT:?}" = 1
jq -e --slurpfile producer "$root/evidence/producer-job.json" \
    --arg run "$GITHUB_RUN_ID" --arg attempt "$GITHUB_RUN_ATTEMPT" \
    --arg driver "${GITHUB_SHA:?}" --arg runner "$RUNNER_NAME" --arg mode "$mode" '
    length==1 and .[0].name==("candidate-"+$mode) and
    .[0].run_id==($run|tonumber) and .[0].run_attempt==($attempt|tonumber) and
    .[0].head_sha==$driver and .[0].status=="in_progress" and .[0].conclusion==null and
    (.[0].id|type)=="number" and .[0].id>0 and
    (.[0].runner_id|type)=="number" and .[0].runner_id>0 and
    .[0].runner_name==$runner and .[0].runner_name!= $producer[0].runner_name and
    .[0].id!=$producer[0].id and .[0].runner_id!=$producer[0].runner_id and
    .[0].run_id!=$producer[0].run_id and $producer[0].runner_id==1000078191 and
    $producer[0].runner_name=="GitHub Actions 1000078191"
    ' "$root/evidence/executor-job.json" >"$root/evidence/executor-admission.status"
test "$(cat "$root/evidence/executor-hostname")" = "$(hostname)"
test "$(cat "$root/evidence/executor-runner-name")" = "$RUNNER_NAME"
test "$(cat "$root/evidence/executor-run-id")" = "$GITHUB_RUN_ID"
test "$(cat "$root/evidence/executor-run-attempt")" = "$GITHUB_RUN_ATTEMPT"
test "$(cat "$root/evidence/executor-driver")" = "$GITHUB_SHA"
mkdir -p zig-out/bin
for name in zxsh zxsht xsh-test-helper; do
    install -m 755 "$root/evidence/products/$name" "zig-out/bin/$name"
    chmod 755 "$root/evidence/products/$name"
done
(cd "$root/evidence/products"; sha256sum zxsh zxsht xsh-test-helper) >"$root/evidence/products.sha256"
cmp "$root/evidence/products.sha256" "$root/evidence/producer-products.sha256"
cmp "$root/evidence/products.sha256" - <<'HASHES'
71232dc7c8099f20d95e01207c5ab0bd064ae5313761c65926d93d3ebfc34935  zxsh
d9589519a239243bc427b1ed6b9943d396ad04225ee3e72f84643788f2cdc775  zxsht
b40829a5bc10c040b83b070e4d5b7a93e4099ee866899767dbe679609a620b21  xsh-test-helper
HASHES
(cd zig-out/bin; sha256sum -c "$root/evidence/products.sha256")

clone_exact() {
    local project=$1 commit=$2 out=$3
    git clone --quiet --filter=blob:none https://github.com/"$project" "$out"
    git -C "$out" checkout --quiet --detach "$commit"
    test "$(git -C "$out" rev-parse HEAD)" = "$commit"
}

get_locked() {
    local lock=$1 tool=$2 info repo tag asset size sha member
    info=$(jq -er --arg key "$tool" '.tools[$key] | [.repository,.tag,(.assets["x86_64-unknown-linux-musl"]|.name,.size,.sha256)] | @tsv' "$lock")
    IFS=$'\t' read -r repo tag asset size sha <<<"$info"
    curl -fsSL "https://github.com/$repo/releases/download/$tag/$asset" >"$root/$asset"
    test "$(wc -c <"$root/$asset")" -eq "$size"
    printf '%s  %s\n' "$sha" "$root/$asset" | sha256sum -c -
    member=$(tar -tf "$root/$asset" | grep -E "^(.*/)?$tool(-x86_64-unknown-linux-musl)?$")
    test "$(wc -l <<<"$member")" -eq 1
    tar -xOf "$root/$asset" "$member" >"$root/tools/$tool"
    chmod 755 "$root/tools/$tool"
    rm "$root/$asset"
}

if [[ "$mode" == second ]]; then
    clone_exact laputa-systems/stuff "$stuff" "$root/stuff"
    clone_exact laputa-systems/buildlib "$buildlib" "$root/buildlib"
    clone_exact joshuarli/usr "$usr" "$root/usr"
    get_locked "$root/stuff/docker/owned-tools/tools.lock.json" jaq
    get_locked "$root/stuff/.github/tools.lock.json" ast-grep
    test "$("$root/tools/ast-grep" --version)" = "ast-grep 0.51.3"
    ruff="$root/ruff.whl"
    curl -fsSL https://files.pythonhosted.org/packages/8b/b8/0796468423413ea4df1a6e2442ae26cf49b8f7dda0eecf246e0d5d0dde54/ruff-0.17.4-py3-none-musllinux_1_2_x86_64.whl >"$ruff"
    printf '%s  %s\n' 6007e7f3a0e55b0fbdb947af69cf24c21b4928df6be8ef3e767c69b5ccccf496 "$ruff" | sha256sum -c -
    unzip -p "$ruff" '*/scripts/ruff' >"$root/tools/ruff"
    chmod 755 "$root/tools/ruff"
    rm "$ruff"
    ln -s "$root/usr/dotfiles/base/.local/bin/workflow-lint" "$root/tools/workflow-lint"
    mkdir "$root/tools/cache"
    sha256sum "$root/tools/jaq" "$root/tools/ast-grep" "$root/tools/ruff" "$root/tools/workflow-lint" >"$root/evidence/repomod-tools.sha256"
fi

if [[ -f /proc/sys/kernel/apparmor_restrict_unprivileged_userns ]]; then
    sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0
fi
docker run -d --init --platform linux/amd64 --name "$fixture" --label "org.laputa.zxsh-proof=$label" -v "$root:$root" -w "$PWD" \
    --sysctl net.ipv6.conf.all.disable_ipv6=0 --sysctl net.ipv6.conf.default.disable_ipv6=0 \
    --security-opt apparmor=unconfined "$image" \
    sh -ec 'apk add --no-cache openssl=3.5.10-r0; touch /ready; exec tail -f /dev/null' >"$fixture_id_file"
fixture_identity
for ((i=0; i<90; i++)); do
    if docker exec "$fixture" test -e /ready; then break; fi
    sleep 1
done
docker exec "$fixture" test -e /ready
docker inspect --format '{{.Id}} {{.Config.Image}} {{.Image}} {{.HostConfig.SecurityOpt}}' "$fixture" >"$root/evidence/fixture"
uname -a >"$root/evidence/host"
cmp "$root/evidence/host" "$root/evidence/executor-host"
printf '%s\n' "$revision" >"$root/evidence/bpoz"
sudo chown -R 1000:1000 "$root"
else
    # Resume the *same* exact runner/container/worktree. Never recreate,
    # rebuild, or substitute a product in the gate phase.
    cd "$root/bpoz"
    fixture_identity
    test "$(docker inspect --format '{{.State.Running}}' "$fixture")" = true
    revision=$(git -c "safe.directory=$PWD" rev-parse HEAD)
    test "$revision" = 6658d2f9d2384dc03c78796000cd37fecef5ead4
    test "$(git -c "safe.directory=$PWD" rev-parse HEAD^{tree})" = 1eed10b16dc15b8e25201d6faeea6d81782d58b1
    test "$revision" = "$(cat "$root/evidence/bpoz")"
    reference=apps/zxsh/compat/inventory/linux-x86-64-musl/$target/reference.json
    test "$(jq -r .target apps/zxsh/compat/pins.json)" = "$target"
    oracle="$PWD/.work/tmp/xsh-oracle/zxsh-reference-$(sha256sum "$reference" | cut -d' ' -f1)"
    test "$(git -c "safe.directory=$oracle" -C "$oracle" rev-parse HEAD)" = "$target"
    cmp "$reference" "$root/evidence/reference-receipt.json"
    test "$(cat "$root/evidence/reference.archive.sha256")" = "$digest"
    sudo chown -R 1000:1000 "$root/evidence"
fi
phase_status=0
sudo setpriv --reuid 1000 --regid 1000 --groups "1000,$(stat -c %g /var/run/docker.sock)" \
    env "HOME=$root/home" "PATH=$root/tools:$PATH" "XSH_REPO=$oracle" "ZXSH_PARITY_FIXTURE_CONTAINER=$fixture" \
       "RUNNER_NAME=${RUNNER_NAME:-unknown}" "GITHUB_RUN_ID=${GITHUB_RUN_ID:-unknown}" "GITHUB_RUN_ATTEMPT=${GITHUB_RUN_ATTEMPT:-unknown}" \
    bash -euo pipefail -s -- "$mode" "$root" "$revision" "$phase" <<'RUN' || phase_status=$?
mode=$1 root=$2 revision=$3 phase=$4
test -z "$(git status --porcelain --untracked-files=all)"
options=(-Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe "-Dzxsh-source-revision=$revision")
evidence="$root/evidence"
if [[ "$phase" == prepare ]]; then
    : >"$evidence/gates.tsv"
    mkdir "$evidence/gate-receipts" "$evidence/gate-products"
elif [[ "$phase" == native ]]; then
    test "$(cat "$evidence/gates.tsv")" = $'artifact-admission\t0'
else
    # Native comparison status is retained exactly, including a genuine rc1.
    # Admission + completed native step are the only allowed previous rows.
    test "$(wc -l <"$evidence/gates.tsv")" = 2
    test "$(head -n 1 "$evidence/gates.tsv")" = $'artifact-admission\t0'
    grep -Eq $'^native\t[0-9]+$' <(tail -n 1 "$evidence/gates.tsv")
    for moment in before after; do
        cmp "$evidence/products.sha256" "$evidence/gate-products/native.$moment"
    done
    test -f "$evidence/native.log"
fi
product_failure=0

# Each gate writes its genuine status once. A native gap must not prevent
# independent evidence collection. Per-gate snapshots are immutable and
# never copy the previous gate's receipt back into a shared path.
gate() {
    local name=$1 status=0 mode='' file
    shift
    if [[ -e "$evidence/$name.log" ]]; then
        echo "duplicate gate: $name" >&2
        exit 1
    fi
    if [[ -n "${bin:-}" ]]; then
        if ! (cd "$bin"; sha256sum zxsh zxsht xsh-test-helper) >"$evidence/gate-products/$name.before" ||
                ! cmp -s "$evidence/products.sha256" "$evidence/gate-products/$name.before"; then
            echo "product binding refused before $name" | tee "$evidence/$name.log"
            printf '%s\t%s\n' "$name" 2 >>"$evidence/gates.tsv"
            product_failure=1
            return 0
        fi
    fi
    "$@" 2>&1 | tee "$evidence/$name.log" || status=$?
    printf '%s\t%s\n' "$name" "$status" >>"$evidence/gates.tsv"
    if [[ -n "${bin:-}" ]]; then
        if ! (cd "$bin"; sha256sum zxsh zxsht xsh-test-helper) >"$evidence/gate-products/$name.after" ||
                ! cmp -s "$evidence/products.sha256" "$evidence/gate-products/$name.after"; then
            echo "product binding changed after $name" >&2
            product_failure=1
        fi
    fi
    case "$name" in
        native|frontier|sweep) mode=$name ;;
        controls) mode=self-test ;;
        paired) mode=selection ;;
    esac
    if [[ -n "$mode" ]]; then
        mkdir "$evidence/gate-receipts/$name"
        for file in .work/tmp/zxsh-parity/receipts/*-"$mode"-*.json; do
            [[ -f "$file" ]] || continue
            # A fresh checkout invokes each mode exactly once. Any duplicate
            # is retained separately and rejected by the aggregate instead
            # of choosing the latest or hiding the first failure.
            cp -- "$file" "$evidence/gate-receipts/$name/"
            file=$(basename "$file" .json)
            if [[ -d ".work/tmp/zxsh-parity/evidence/$file" ]]; then
                cp -R -- ".work/tmp/zxsh-parity/evidence/$file" "$evidence/gate-receipts/$name/"
            fi
        done
    fi
    return 0
}
if [[ "$phase" == prepare ]]; then
# Admission is not a local build. Restored bytes are exactly the graph-built
# product from run 52684470541; independent fixture ABI is checked below.
bin="$(realpath zig-out/bin)"
gate artifact-admission bash -euc 'cd "$1"; sha256sum -c "$2"' verify-built-artifact "$bin" "$evidence/products.sha256"
if ! grep -qx $'artifact-admission\t0' "$evidence/gates.tsv"; then
    exit 1
fi
case $("$bin/zxsh" --version) in
    xsh*" ($revision)") ;;
    *) echo 'candidate source version mismatch' >&2; exit 1 ;;
esac
jq -n --arg revision "$revision" --arg tree "$(git rev-parse HEAD^{tree})" \
    --arg pin "$(jq -er .target apps/zxsh/compat/pins.json)" --arg install_path "$bin" \
    --arg runner "${RUNNER_NAME:-unknown}" --arg run "${GITHUB_RUN_ID:-unknown}" \
    --arg attempt "${GITHUB_RUN_ATTEMPT:-unknown}" --arg mode "$mode" \
    '{revision:$revision,tree:$tree,reference:$pin,install_path:$install_path,target:"x86_64-linux-musl",
      optimize:"ReleaseSafe",native_tests:true,origin:"restored-exact-build-artifact",producer_artifact:18214623916,runner:$runner,run:$run,attempt:$attempt,mode:$mode}' \
    >"$evidence/product.json"
    (cd "$bin"; sha256sum -c "$evidence/products.sha256")
    # Early artifact has actually passed the same ELF/musl checks used by
    # the native fixture gate, even before native semantic qualification.
    docker exec --user 1000:1000 --workdir "$PWD" "$ZXSH_PARITY_FIXTURE_CONTAINER" \
        python3.15 -I -B -c 'import sys; from pathlib import Path; sys.path.insert(0, "scripts"); from zxsh_native import require_musl, require_static_linux; require_musl(Path(sys.argv[1])); require_musl(Path(sys.argv[2])); require_static_linux(Path(sys.argv[3])); print("static Linux x86-64; zxsh and zxsht musl verified")' \
        "$bin/zxsh" "$bin/zxsht" "$bin/xsh-test-helper" >"$evidence/product-abi.log" 2>&1
    test -z "$(git status --porcelain --untracked-files=all)"
    exit 0
fi

bin="$(realpath zig-out/bin)"
jq -e --arg revision "$revision" --arg tree "$(git rev-parse HEAD^{tree})" \
    --arg pin "$(jq -er .target apps/zxsh/compat/pins.json)" --arg install_path "$bin" \
    --arg runner "$RUNNER_NAME" --arg run "$GITHUB_RUN_ID" --arg attempt "$GITHUB_RUN_ATTEMPT" --arg mode "$mode" \
    '.revision == $revision and .tree == $tree and .reference == $pin and .install_path == $install_path and
     .runner == $runner and .run == $run and .attempt == $attempt and .mode == $mode and
     .target == "x86_64-linux-musl" and .optimize == "ReleaseSafe" and .native_tests == true and
     .origin == "restored-exact-build-artifact" and .producer_artifact == 18214623916' \
    "$evidence/product.json" >/dev/null
(cd "$bin"; sha256sum -c "$evidence/products.sha256")
(cd "$evidence/products"; sha256sum -c "$evidence/products.sha256")
cmp "$evidence/products.sha256" "$evidence/producer-products.sha256"

# The same original fixture gate and strict flags; no update, drop, waiver or
# replacement of any committed protection. Native rc1 stays visible.
if [[ "$phase" == native ]]; then
    gate native sh ./scripts/zxsh-parity-gate.sh --candidate-from-build --native "$bin/zxsht"
    test -z "$(git status --porcelain --untracked-files=all)"
    (cd "$bin"; sha256sum -c "$evidence/products.sha256")
    cat "$evidence/gates.tsv"
    [[ "$product_failure" -eq 0 ]] || exit 1
    # This step only reports collection success. The raw native comparison
    # rc above is preserved and the final gate/aggregate retains it.
    exit 0
fi
gate frontier sh ./scripts/zxsh-parity-gate.sh --candidate-from-build --frontier "$bin/zxsht"
if [[ "$mode" == first ]]; then
    gate controls sh ./scripts/zxsh-parity-gate.sh --self-test --candidate-from-build --native "$bin/zxsht"
    gate paired sh ./scripts/zxsh-parity-gate.sh --candidate-from-build --candidate "$bin/zxsh" --trace-tool "$bin/zxsht"
    gate sweep sh ./scripts/zxsh-parity-gate.sh --sweep --candidate-from-build --candidate "$bin/zxsh" --trace-tool "$bin/zxsht"
    gate archive docker exec --user 1000:1000 --workdir "$PWD" --env HOME=/home/compat "$ZXSH_PARITY_FIXTURE_CONTAINER" \
        ./zig build test-unit -Dmodule=extract -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe
    gate zxsh-archive docker exec --user 1000:1000 --workdir "$PWD/apps/zxsh" --env HOME=/home/compat "$ZXSH_PARITY_FIXTURE_CONTAINER" \
        ../../zig build test -Dnative-tests=true -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe "-Dsource-revision=$revision"
    gate endings docker exec --user 1000:1000 --workdir "$PWD" --env HOME=/home/compat "$ZXSH_PARITY_FIXTURE_CONTAINER" \
        ./zig build zxsh-endings -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe "-Dzxsh-source-revision=$revision"
else
    # The second runner owns only the pinned consumer gates beyond its own
    # native/frontier checks. Prime the existing pinned workflow-lint cache.
    gate workflow-lint docker exec --user 1000:1000 --env HOME=/home/compat --env "SYNC_XSH_CACHE=$root/tools/cache" \
        "$ZXSH_PARITY_FIXTURE_CONTAINER" "$root/tools/workflow-lint" --help
    pinned_buildlib_gate() {
        local repo="$root/buildlib" prod="$evidence/buildlib-bootstrap"
        local cap="$root/home/buildlib-xsh/4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f"
        test "$(git -C "$repo" rev-parse HEAD)" = 27b1edeac487e88a971552f7f458ea6c3d38c63a || return 1
        test -z "$(git -C "$repo" status --porcelain --untracked-files=all)" || return 1
        mkdir "$prod" || return 1
        (cd "$repo"; RUNNER_TEMP="$root/home" sh bootstrap/xsh-products "$prod/rust.json") >"$prod/rust.env" || return $?
        test -x "$cap" || return 1
        "$cap" "./scripts/zxsh-buildlib-gate.xsh" -- "$repo" "$bin/zxsh" "$bin/zxsht" "$prod/rust.json" "$prod/rust.env"
    }
    gate buildlib pinned_buildlib_gate
    gate repomod sh ./scripts/zxsh-repomod-gate.sh "$root/stuff" "$root/tools" "$bin/zxsht"
    for kind in buildlib repomod; do
        find .work/tmp -mindepth 2 -maxdepth 2 -path ".work/tmp/zxsh-$kind.*/*" -type f \
            \( -name '*.log' -o -name '*.sha256' -o -name '*.jsonl' -o -name 'status' -o -name 'revision' -o -name 'rust.json' -o -name 'rust.env' -o -name 'expected-report' -o -name 'observed-report' -o -name 'stdout' -o -name 'stderr' \) \
            -exec cp --parents '{}' "$evidence/" \;
    done

fi

test -z "$(git status --porcelain --untracked-files=all)"
# Refuse mutated candidate outputs after the complete independent sequence.
(cd "$bin"; sha256sum -c "$evidence/products.sha256")
cat "$evidence/gates.tsv"
[[ "$product_failure" -eq 0 ]] || exit 1
# Preserve failing gate status at the job level. An always-run separate
# agreement job can examine complete reports, never call this a green gate.
awk -F '\t' '$2 != 0 { bad=1 } END { exit bad }' "$evidence/gates.tsv"

RUN

# Make read-only evidence accessible to the Actions artifact uploader after
# each phase, including failure. The next phase restores only evidence owner.
sudo chown -R "$(id -u):$(id -g)" "$root/evidence"
exit "$phase_status"
