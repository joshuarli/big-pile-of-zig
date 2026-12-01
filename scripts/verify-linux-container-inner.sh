#!/bin/sh
set -eu

timeout 300 apk add --no-cache git ripgrep openssh-client pkgconf xz tar minisign tzdata >/dev/null
timeout 300 apk add --no-cache jaq --repository=https://dl-cdn.alpinelinux.org/alpine/edge/testing >/dev/null
ln -s "$TLS_INTEROP_PYTHON" /usr/bin/python3
cp -R /src-ro /src
ln -sf /usr/share/zoneinfo/UTC /etc/localtime
cd /src
status=0
sh scripts/verify.sh auto || status=$?
if [ ! -d zig-out/verify ]; then
    echo "verify-linux-container: verify produced no output directory" >&2
    if [ "$status" -ne 0 ]; then exit "$status"; fi
    exit 1
fi
mkdir -p /out/verify
cp -R zig-out/verify/. /out/verify/
exit "$status"
