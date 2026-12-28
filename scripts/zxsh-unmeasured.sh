#!/bin/sh
# Runs ZXSH over the native test files whose cases many machines leave unmeasured: no IPv6, no
# /proc/modules, no `mountpoint --show`, or a CPU with AVX-512 but without VPCLMULQDQ. Fails if a case
# differs from the outcome recorded for apps/zxsh/compat/candidate.json, or is unmeasured here too.
#
# usage: zxsh-unmeasured.sh ROOT
#
# ROOT holds the reference's binaries as zxsh-reference.sh leaves them. The checkout is scratch: this names
# the candidate in its pins.json. Needs Docker and sudo.
set -eu

root=$1
triple=x86_64-unknown-linux-musl
cd "$(dirname "$0")/.."
work=$(pwd -P)
revision=$(jq -r .revision apps/zxsh/compat/candidate.json)
sed -i "s/\"target\": \"[0-9a-f]*\"/\"target\": \"$revision\"/" apps/zxsh/compat/pins.json
inventory=apps/zxsh/compat/inventory/linux-x86-64-musl/$revision/reference.json
oracle=$work/.work/tmp/xsh-oracle/zxsh-reference-$(sha256sum "$inventory" | cut -d' ' -f1)

./zig build zxsh-build -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe -Dzxsh-native-tests=true --prefix "$work/.work/unmeasured"

git clone --quiet https://github.com/laputa-systems/xsh "$oracle"
git -C "$oracle" checkout --quiet --detach "$revision"
mkdir -p "$oracle/target/$triple/verification"
cp "$root/xsh/target/$triple/verification/xsh" "$root/xsh/target/$triple/verification/xsht" \
    "$root/xsh/target/$triple/verification/xsh-test-helper" "$oracle/target/$triple/verification/"

fixture=zxsh-unmeasured-$$
trap 'docker rm -f "$fixture" >/dev/null' EXIT
docker run -d --init --platform linux/amd64 --name "$fixture" -v "$work:$work" -w "$work" \
    --sysctl net.ipv6.conf.all.disable_ipv6=0 --sysctl net.ipv6.conf.default.disable_ipv6=0 \
    --security-opt apparmor=unconfined "$(sed -n 1p "$oracle/dev/images.lock")" \
    sh -ec 'apk add --no-cache openssl=3.5.10-r0 && touch /ready; exec tail -f /dev/null'
until docker exec "$fixture" test -e /ready; do sleep 1; done

sudo chown -R 1000:1000 "$work"
set --
for name in mountpoint nc ping ping6 ss tracepath traceroute uu-cksum-1 uu-head; do
    set -- "$@" --native-only "core/tests/test-$name.xsh"
done
log=$root/unmeasured.log
# Without a baseline for the candidate the gate always exits 1, so its counts decide.
sudo setpriv --reuid 1000 --regid 1000 --groups "1000,$(stat -c %g /var/run/docker.sock)" \
    env "XSH_REPO=$oracle" "ZXSH_PARITY_FIXTURE_CONTAINER=$fixture" \
    sh scripts/zxsh-parity-gate.sh --native .work/unmeasured/bin/zxsht "$@" >"$log" 2>&1 || true
cat "$log"
grep -q ' 0 differ, 0 in rejected files, 0 missing, 0 extra, 0 spurious$' "$log" || {
    echo "zxsh-unmeasured: a case differs from the reference" >&2
    exit 1
}
grep -qx 'zxsh-parity: native cases needing environment: 0' "$log" || {
    echo "zxsh-unmeasured: this machine leaves cases unmeasured too" >&2
    exit 1
}
