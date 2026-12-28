#!/usr/bin/env bash
set -euo pipefail
mode=$1
source=$2
archive=$3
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
printf '%s  %s\n' "$digest" "$archive" | sha256sum -c -
sudo install -d -o "$(id -u)" "$root"
mv "$source" "$root/bpoz"
mkdir -p "$root"/{evidence,tools,home}
cd "$root/bpoz"
revision=$(git rev-parse HEAD)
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
cp "$reference" "$root/evidence/reference-receipt.json"
cp "$(dirname "$reference")/tests.tsv" "$root/evidence/reference-tests.tsv"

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

if [[ "$mode" == first ]]; then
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
trap 'docker rm -f "$fixture" >/dev/null' EXIT
docker run -d --init --platform linux/amd64 --name "$fixture" -v "$root:$root" -w "$PWD" \
    --sysctl net.ipv6.conf.all.disable_ipv6=0 --sysctl net.ipv6.conf.default.disable_ipv6=0 \
    --security-opt apparmor=unconfined "$image" \
    sh -ec 'apk add --no-cache openssl=3.5.10-r0; touch /ready; exec tail -f /dev/null'
for ((i=0; i<90; i++)); do
    if docker exec "$fixture" test -e /ready; then break; fi
    sleep 1
done
docker exec "$fixture" test -e /ready
docker inspect --format '{{.Id}} {{.Config.Image}} {{.Image}} {{.HostConfig.SecurityOpt}}' "$fixture" >"$root/evidence/fixture"
uname -a >"$root/evidence/host"
printf '%s\n' "$revision" >"$root/evidence/bpoz"
sudo chown -R 1000:1000 "$root"
sudo setpriv --reuid 1000 --regid 1000 --groups "1000,$(stat -c %g /var/run/docker.sock)" \
    env "HOME=$root/home" "PATH=$root/tools:$PATH" "XSH_REPO=$oracle" "ZXSH_PARITY_FIXTURE_CONTAINER=$fixture" \
    bash -euo pipefail -s -- "$mode" "$root" "$revision" <<'RUN'
mode=$1 root=$2 revision=$3
test -z "$(git status --porcelain --untracked-files=all)"
options=(-Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe "-Dzxsh-source-revision=$revision")
args=(zxsh-progress)
if [[ "$mode" == first ]]; then
    docker exec --user 1000:1000 --env HOME=/home/compat --env "SYNC_XSH_CACHE=$root/tools/cache" \
        "$ZXSH_PARITY_FIXTURE_CONTAINER" "$root/tools/workflow-lint" --help >"$root/evidence/workflow-lint.log"
    args=(zxsh-qualify "-Dzxsh-buildlib=$root/buildlib" "-Dzxsh-repomod=$root/stuff" "-Dzxsh-repomod-tools=$root/tools")
fi
status=0
./zig build "${args[@]}" "${options[@]}" 2>&1 | tee "$root/evidence/qualification.log" || status=$?
cp -R .work/tmp/zxsh-parity/receipts "$root/evidence/"
for kind in buildlib repomod; do
    find .work/tmp -mindepth 2 -maxdepth 2 -path ".work/tmp/zxsh-$kind.*/*" -type f \
        \( -name '*.log' -o -name '*.sha256' -o -name '*.jsonl' -o -name 'status' -o -name 'revision' -o -name 'rust.json' \) \
        -exec cp --parents '{}' "$root/evidence/" \;
done
if [[ "$mode" == first ]]; then
    docker exec --user 1000:1000 --workdir "$PWD" --env HOME=/home/compat "$ZXSH_PARITY_FIXTURE_CONTAINER" \
        ./zig build test-unit -Dmodule=extract -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe \
        2>&1 | tee "$root/evidence/archive.log"
    docker exec --user 1000:1000 --workdir "$PWD/apps/zxsh" --env HOME=/home/compat "$ZXSH_PARITY_FIXTURE_CONTAINER" \
        ../../zig build test -Dnative-tests=true -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe "-Dsource-revision=$revision" \
        2>&1 | tee "$root/evidence/zxsh-archive.log"
    docker exec --user 1000:1000 --workdir "$PWD" --env HOME=/home/compat "$ZXSH_PARITY_FIXTURE_CONTAINER" \
        ./zig build zxsh-endings -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe "-Dzxsh-source-revision=$revision" \
        2>&1 | tee "$root/evidence/endings.log"
fi
exit "$status"
RUN
