#!/bin/sh
# Runs inside the digest-pinned Alpine container from verify-linux-container.sh.
set -eu

timeout 300 apk add --no-cache git ripgrep openssh-client pkgconf xz tar minisign tzdata util-linux openssh-server >/dev/null
timeout 300 apk add --no-cache jaq --repository=https://dl-cdn.alpinelinux.org/alpine/edge/testing >/dev/null
ln -s "$TLS_INTEROP_PYTHON" /usr/bin/python3

probe_dir=$(mktemp -d "${TMPDIR:-/tmp}/bpoz-outer-probe.XXXXXX")
probe_cleanup() {
    status=$1
    signal=$2
    trap - EXIT INT TERM HUP
    rm -rf "$probe_dir" || printf '%s\n' 'gate-linux: could not remove probe directory' >&2
    if [ -n "$signal" ]; then
        printf 'gate-linux: interrupted by %s\n' "$signal" >&2
        trap - "$signal"
        kill -s "$signal" "$$"
    fi
    return "$status"
}
trap 'probe_cleanup "$?" ""' EXIT
trap 'probe_cleanup 1 INT' INT
trap 'probe_cleanup 1 TERM' TERM
trap 'probe_cleanup 1 HUP' HUP
mkdir "$probe_dir/hidden"
touch "$probe_dir/hidden/marker"
mkdir -p /out/linux-qualification/logs
if ! timeout 30 /src-ro/tests/gates/linux/sandbox-exec \
    -p "(deny file-read* (subpath \"$probe_dir/hidden\"))" \
    python3 /src-ro/tests/gates/linux/probe.py "$probe_dir/hidden" \
    > /out/linux-qualification/logs/outer-isolation.log 2>&1; then
    cat /out/linux-qualification/logs/outer-isolation.log >&2
    printf '%s\n' 'gate-linux: outer container cannot enforce the inner isolation profile' >&2
    if [ -r /proc/self/attr/current ]; then cat /proc/self/attr/current >&2 || :; fi
    exit 1
fi
cat /out/linux-qualification/logs/outer-isolation.log
[ -f "$probe_dir/hidden/marker" ] || { printf '%s\n' 'gate-linux: isolation changed the outer mount' >&2; exit 1; }
probe_cleanup 0 ""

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
