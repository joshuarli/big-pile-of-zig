#!/bin/sh
# Builds a Rust XSH reference for ZXSH from source and runs its native suite, both in the test image
# that the XSH revision itself pins. CI does this twice and compares (.github/workflows/zxsh-reference.yml),
# so a reference needs no published binaries.
#
# usage: zxsh-reference.sh build REVISION ROOT
#        zxsh-reference.sh run REVISION ROOT NAME
#        zxsh-reference.sh compare FIRST.jsonl SECOND.jsonl
#
# ROOT is an absolute directory outside /tmp, mounted under its own name: ROOT/xsh is the clean checkout at
# REVISION, ROOT/scratch the tests' TMPDIR, ROOT/NAME.jsonl and ROOT/NAME.log what a run leaves.
set -eu

triple=x86_64-unknown-linux-musl

fail() {
    echo "zxsh-reference: $*" >&2
    exit 2
}

checkout() {
    revision=$1 root=$2
    case $root in /tmp | /tmp/*) fail "ROOT must be outside /tmp" ;; /*) ;; *) fail "ROOT must be absolute" ;; esac
    [ "$(git -C "$root/xsh" rev-parse HEAD)" = "$revision" ] || fail "$root/xsh is not at $revision"
    [ -z "$(git -C "$root/xsh" status --porcelain --untracked-files=no)" ] || fail "$root/xsh has local changes"
    image=$(sed -n 1p "$root/xsh/dev/images.lock")
    recorded=$(sed -n 2p "$root/xsh/dev/images.lock")
    [ "$recorded" = "$(sha256sum "$root/xsh/Dockerfile.test" | cut -d' ' -f1)" ] || fail "$image was built from another Dockerfile.test"
}

command=${1:-}
case $command in
build)
    [ $# = 3 ] || fail "usage: build REVISION ROOT"
    checkout "$2" "$3"
    docker run --rm --init --platform linux/amd64 -v "$root:$root" -w "$root/xsh" -e CARGO_INCREMENTAL=0 "$image" sh -ec "
        git config --global --add safe.directory '$root/xsh'
        cargo build --locked --profile verification --target $triple -p xsh -p xsht --bin xsh --bin xsht --bin xsh-test-helper
        chown -R 1000:1000 '$root'"
    (cd "$root/xsh/target/$triple/verification" && sha256sum xsh xsht xsh-test-helper)
    ;;
run)
    [ $# = 4 ] || fail "usage: run REVISION ROOT NAME"
    checkout "$2" "$3"
    name=$4
    # A default container has IPv6 off. A host without it leaves the cases that need it as failures.
    ipv6=
    if [ -e /proc/net/if_inet6 ]; then ipv6="--sysctl net.ipv6.conf.all.disable_ipv6=0 --sysctl net.ipv6.conf.default.disable_ipv6=0"; fi
    # openssl is the one fixture tool that the image leaves out.
    # shellcheck disable=SC2086
    docker run --rm --init --platform linux/amd64 -v "$root:$root" -w "$root/xsh" $ipv6 "$image" sh -ec "
        apk add --no-cache openssl=3.5.10-r0 >/dev/null
        mkdir -p '$root/scratch'
        chown -R 1000:1000 '$root'
        exec setpriv --reuid 1000 --regid 1000 --clear-groups env HOME=/home/compat USER=compat LOGNAME=compat TMPDIR='$root/scratch' \
            sh -c 'umask 0022; ./target/$triple/verification/xsht test --events-jsonl $root/$name.jsonl >$root/$name.log 2>&1 || echo \"suite exit \$?\"'"
    tail -n 1 "$root/$name.log"
    ;;
compare)
    [ $# = 3 ] || fail "usage: compare FIRST.jsonl SECOND.jsonl"
    exec python3 -I "$(dirname "$0")/zxsh-inventory.py" --compare-events "$2" "$3"
    ;;
*) fail "usage: build | run | compare" ;;
esac
