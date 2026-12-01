#!/bin/sh
set -eu

die() {
    printf 'verify-linux-container: %s\n' "$*" >&2
    exit 1
}

[ $# -ge 4 ] && [ $# -le 5 ] || die "usage: $0 <arm64|amd64> <native|emulated> <source-checkout> <output-dir> [verify|qualify]"
arch=$1
execution=$2
source=$3
outdir=$4
mode=${5:-verify}
case "$mode" in
    verify|qualify) ;;
    *) die "mode must be verify or qualify" ;;
esac

case "$arch" in
    arm64|amd64) ;;
    *) die "unsupported arch $arch (want arm64 or amd64)" ;;
esac
case "$execution" in
    native|emulated) ;;
    *) die "execution must be native or emulated; the caller attests how the container runtime executes linux/$arch" ;;
esac

docker=${DOCKER:-docker}
command -v "$docker" >/dev/null 2>&1 || die "docker CLI not found; set DOCKER to its path"

[ -f "$source/scripts/verify.sh" ] || die "$source is not a checkout of this repository"
if [ ! -d "$source/.git" ]; then
    die "$source must be a full git checkout with a .git directory; a worktree .git file is invalid inside the container"
fi
git -C "$source" rev-parse --verify HEAD >/dev/null 2>&1 || die "$source has no committed HEAD"
if ! dirty=$(git -C "$source" status --porcelain 2>/dev/null); then
    die "$source is not a readable git checkout"
fi
if [ -n "$dirty" ]; then
    die "$source is not clean; verify records HEAD, so the checkout must be fully committed with no untracked files"
fi
mkdir -p "$outdir" || die "cannot create $outdir"
outdir=$(CDPATH='' cd -- "$outdir" && pwd -P)
source=$(CDPATH='' cd -- "$source" && pwd -P)
python_root=${BPOZ_LINUX_PYTHON_ROOT:-}
if [ -z "$python_root" ]; then
    python=$(command -v python3.15) || die "owned Python 3.15 is required for TLS interop"
    python_root=$("$python" -c 'import ssl, sys; sys.exit("Rustls Python required") if not ssl.OPENSSL_VERSION.startswith("Rustls ") else print(sys.prefix)') || die "owned Rustls Python is required for TLS interop"
fi
[ -x "$python_root/bin/python3.15" ] || die "missing Python 3.15 under $python_root"
python_root=$(CDPATH='' cd -- "$python_root" && pwd -P)

if [ "$mode" = qualify ]; then
    host_arch=$(uname -m)
    if [ "$arch" = amd64 ] && [ "$execution" = native ] &&
        [ "$host_arch" != x86_64 ] && [ "$host_arch" != amd64 ]; then
        printf 'verify-linux-container: linux/amd64 on %s is emulated; recording unavailable rather than native pass\n' "$host_arch" >&2
        execution=emulated
    fi
fi

if [ "$mode" = verify ]; then
    "$docker" run --rm --platform "linux/$arch" --security-opt seccomp=unconfined \
        -e "VERIFY_EXECUTION=$execution" -e TLS_INTEROP_PYTHON=/tls-python/bin/python3.15 \
        -v "$python_root:/tls-python:ro" \
        -v "$source:/src-ro:ro" -v "$outdir:/out" \
        alpine:3.23@sha256:469c9ea410b9215eaee7976ba6c0639039b444be8e5d638f7abbada189971eb2 \
        sh /src-ro/scripts/verify-linux-container-inner.sh
else
    "$docker" run --rm --platform "linux/$arch" --security-opt seccomp=unconfined \
        --cap-add=SYS_ADMIN --cap-add=NET_ADMIN \
        --security-opt apparmor=unconfined \
        -e "VERIFY_EXECUTION=$execution" -e TLS_INTEROP_PYTHON=/tls-python/bin/python3.15 \
        -v "$python_root:/tls-python:ro" \
        -v "$source:/src-ro:ro" -v "$outdir:/out" \
        alpine:3.23@sha256:469c9ea410b9215eaee7976ba6c0639039b444be8e5d638f7abbada189971eb2 \
        sh /src-ro/tests/gates/linux/container-inner.sh
fi
printf 'verify-linux-container: results copied to %s\n' "$outdir"
