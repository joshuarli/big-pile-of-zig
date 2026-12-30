#!/usr/bin/env bash
set -euo pipefail
source_checkout=$1
reference_checkout=$2
mapper_checkout=$3
prior_checkout=$4
proof=$5
product_zip=$6
rust_zip=$7
root=/srv/bpoz-q
fixture=bpoz-linux-fixtures
image=oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f
label="${GITHUB_RUN_ID:?}.${GITHUB_RUN_ATTEMPT:?}.mapper"
test "$(uname -s):$(uname -m)" = Linux:x86_64
test ! -e "$root" && test ! -L "$root"
test "$(git -C "$source_checkout" rev-parse HEAD)" = 781550737e2086ba01a4cb55d1d56ea2b270770e
test "$(git -C "$source_checkout" rev-parse HEAD^{tree})" = 9407ff3a9ba23264cbc8702cc48478790bf074f7
test "$(git -C "$mapper_checkout" rev-parse HEAD)" = a99d749508520f62d72d8cebfd0be0602f303d28
test "$(git -C "$mapper_checkout" rev-parse HEAD^{tree})" = 4a18200d4db0002062f50fba9a1c67547442242c
test "$(git -C "$mapper_checkout" rev-parse HEAD^)" = 781550737e2086ba01a4cb55d1d56ea2b270770e
test "$(git -C "$mapper_checkout" diff --name-only HEAD^ HEAD)" = scripts/zxsh-parity.py
test "$(git -C "$mapper_checkout" hash-object scripts/zxsh-parity.py)" = 95010751685347df23dd0a6e31da2ad152a44d7c
test "$(git -C "$mapper_checkout" hash-object scripts/zxsh_native.py)" = d8cb9851ad45dbe15736bcd62c10c48e96cf7ab5
test "$(git -C "$prior_checkout" rev-parse HEAD)" = 08b36ee8cc97c77429677f7a426a3ffab59e08b8
test "$(git -C "$prior_checkout" hash-object .github/proof/shared-focus/core-runtime.py)" = 2b74eb420d251092b58781aaa399fecbe3afef96
test "$(git -C "$prior_checkout" hash-object .github/proof/shared-focus/selection.json)" = 8fa0581124e36e8276c458414d69b61dc06b324c
test "$(git -C "$reference_checkout" rev-parse HEAD)" = b29303014216eda9e3ec3625f37d1b89d9003c34
test "$(sed -n '1p' "$reference_checkout/dev/images.lock")" = "$image"
sudo install -d -m0755 -o "$(id -u)" -g "$(id -g)" "$root"
mv "$source_checkout" "$root/bpoz"
reference="$root/bpoz/apps/zxsh/compat/inventory/linux-x86-64-musl/b29303014216eda9e3ec3625f37d1b89d9003c34/reference.json"
oracle="$root/bpoz/.work/tmp/xsh-oracle/zxsh-reference-$(sha256sum "$reference" | cut -d' ' -f1)"
mkdir -p "$(dirname "$oracle")"
mv "$reference_checkout" "$oracle"
mkdir "$root/evidence" "$root/replay-driver"
for name in admit.py replay.py selection.json; do install -m0644 "$proof/$name" "$root/replay-driver/$name"; done
install -m0644 "$mapper_checkout/scripts/zxsh-parity.py" "$root/replay-driver/zxsh-parity.py"
install -m0644 "$mapper_checkout/scripts/zxsh_native.py" "$root/replay-driver/zxsh_native.py"
install -m0644 "$prior_checkout/.github/proof/shared-focus/core-runtime.py" "$root/replay-driver/core-runtime.py"
install -m0644 "$prior_checkout/.github/proof/shared-focus/selection.json" "$root/replay-driver/prior-selection.json"
python3 -I "$root/replay-driver/admit.py" "$root/bpoz" "$oracle" "$product_zip" "$rust_zip" "$root/replay-driver/selection.json" "$root/evidence"
# Same existing disposable ordinary fixture image, nonroot test user and
# container-only options. No new host sysctl, privilege or live scope.
docker run -d --init --platform linux/amd64 --name "$fixture" --label "org.laputa.zxsh-proof=$label" \
  -v "$root:$root" -w "$root/bpoz" \
  --sysctl net.ipv6.conf.all.disable_ipv6=0 --sysctl net.ipv6.conf.default.disable_ipv6=0 \
  --security-opt apparmor=unconfined "$image" \
  sh -ec 'apk add --no-cache openssl=3.5.10-r0; touch /ready; exec tail -f /dev/null' >"$root/evidence/fixture.id"
for ((i=0; i<90; i++)); do
    if docker exec "$fixture" test -e /ready; then break; fi
    sleep 1
done
docker exec "$fixture" test -e /ready
id=$(cat "$root/evidence/fixture.id")
[[ "$id" =~ ^[0-9a-f]{64}$ ]]
test "$(docker inspect --format '{{.Id}} {{.Name}} {{index .Config.Labels "org.laputa.zxsh-proof"}}' "$id")" = "$id /$fixture $label"
docker inspect --format '{{.Id}} {{.Config.Image}} {{.Image}} {{.HostConfig.SecurityOpt}}' "$id" >"$root/evidence/fixture"
uname -a >"$root/evidence/host"
sudo chown -hR 1000:1000 "$root/bpoz"
sudo install -d -m0700 -o 1000 -g 1000 "$root/replay-work"
test "$(stat -c %u:%g "$root/evidence")" = "$(id -u):$(id -g)"
docker exec --user 1000:1000 --env "XSH_REPO=$oracle" "$id" sh -ec '
    test "$(id -u):$(id -g)" = 1000:1000
    grep -Eq "^CapEff:[[:space:]]+0000000000000000$" /proc/self/status
    stat -c "%a %u:%g %n" /srv/bpoz-q/replay-work
    for f in /srv/bpoz-q/replay-driver/*.py /srv/bpoz-q/replay-driver/*.json; do test -r "$f" && test -f "$f"; done
    test -x /srv/bpoz-q/bpoz/zig-out/bin/zxsh
    test -x "$XSH_REPO/target/x86_64-unknown-linux-musl/verification/xsht"
' >"$root/evidence/fixture-admission.txt"
