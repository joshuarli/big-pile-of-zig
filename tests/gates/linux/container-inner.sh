#!/bin/sh
# Runs inside the digest-pinned Alpine container from verify-linux-container.sh.
set -eu

timeout 300 apk add --no-cache git python3 ripgrep openssl openssl-dev openssh-client pkgconf xz tar minisign tzdata util-linux openssh-server >/dev/null
timeout 300 apk add --no-cache jaq --repository=https://dl-cdn.alpinelinux.org/alpine/edge/testing >/dev/null

cp -R /src-ro /src
ln -sf /usr/share/zoneinfo/UTC /etc/localtime
cd /src
status=0
VERIFY_EXECUTION="${VERIFY_EXECUTION:-native}" sh scripts/gate-linux.sh all || status=$?
mkdir -p /out/linux-qualification
if [ -d zig-out/linux-qualification ]; then
    cp -R zig-out/linux-qualification/. /out/linux-qualification/
fi
exit "$status"
