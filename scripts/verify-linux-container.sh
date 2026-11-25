#!/bin/sh
set -eu

die() {
    printf 'verify-linux-container: %s\n' "$*" >&2
    exit 1
}

[ $# -eq 4 ] || die "usage: $0 <arm64|amd64> <native|emulated> <source-checkout> <output-dir>"
arch=$1
execution=$2
source=$3
outdir=$4

case "$arch" in
    arm64|amd64) ;;
    *) die "unsupported arch $arch (want arm64 or amd64)" ;;
esac
case "$execution" in
    native|emulated) ;;
    *) die "execution must be native or emulated; the caller attests how the container runtime executes linux/$arch" ;;
esac

if command -v docker >/dev/null 2>&1; then
    docker=docker
elif [ -x /Applications/OrbStack.app/Contents/MacOS/xbin/docker ]; then
    docker=/Applications/OrbStack.app/Contents/MacOS/xbin/docker
else
    die "docker CLI not found on PATH or in the OrbStack xbin directory"
fi

[ -f "$source/scripts/verify.sh" ] || die "$source is not a checkout of this repository"
if [ ! -d "$source/.git" ]; then
    die "$source must be a full git checkout with a .git directory; a worktree .git file is invalid inside the container"
fi
git -C "$source" rev-parse --verify HEAD >/dev/null 2>&1 || die "$source has no committed HEAD"
if [ -n "$(git -C "$source" status --porcelain 2>/dev/null)" ]; then
    die "$source is not clean; verify records HEAD, so the checkout must be fully committed with no untracked files"
fi
mkdir -p "$outdir" || die "cannot create $outdir"
outdir=$(CDPATH='' cd -- "$outdir" && pwd -P)
source=$(CDPATH='' cd -- "$source" && pwd -P)

"$docker" run --rm --platform "linux/$arch" --security-opt seccomp=unconfined \
    -e "VERIFY_EXECUTION=$execution" \
    -v "$source:/src-ro:ro" -v "$outdir:/out" \
    alpine:3.23@sha256:469c9ea410b9215eaee7976ba6c0639039b444be8e5d638f7abbada189971eb2 sh -c '
        set -eu
        apk add --no-cache git python3 ripgrep openssl openssl-dev pkgconf xz tar minisign >/dev/null
        apk add --no-cache jaq --repository=https://dl-cdn.alpinelinux.org/alpine/edge/testing >/dev/null
        cp -a /src-ro /src
        cd /src
        status=0
        sh scripts/verify.sh auto || status=$?
        if [ ! -d zig-out/verify ]; then
            echo "verify-linux-container: verify produced no output directory" >&2
            exit 1
        fi
        mkdir -p /out/verify
        cp -r zig-out/verify/. /out/verify/
        exit "$status"
    '
printf 'verify-linux-container: results copied to %s\n' "$outdir"
