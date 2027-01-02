#!/bin/sh
# Bootstrap the locked native Linux or Darwin XSH release through Buildlib.
set -eu
die() { printf 'qualification-xsh: %s\n' "$*" >&2; exit 1; }
[ "$#" -ge 1 ] || die 'usage: qualification-xsh SCRIPT [ARG ...] | --runtime-path | --host-libc-test'
script=$1
shift
case "$script" in
    --runtime-path|--host-libc-test)
        [ "$#" -eq 0 ] || die "$script accepts no arguments"
        ;;
esac
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
case "$(uname -s)" in Linux|Darwin) ;; *) die 'native Linux or Darwin qualification runtime required' ;; esac
# Buildlib uses sha256sum; macOS supplies the equivalent shasum by default.
if ! command -v sha256sum >/dev/null 2>&1; then
    sha256sum() { shasum -a 256 "$@"; }
fi
umask 077
stage=$(mktemp -d "${TMPDIR:-/tmp}/bpoz-qualification-xsh.XXXXXXXX")
trap 'rm -rf "$stage"' 0
trap 'exit 1' HUP INT QUIT TERM
helper=$stage/bootstrap
if [ -n "${BPOZ_BUILDLIB_BOOTSTRAP:-}" ]; then
    case "$BPOZ_BUILDLIB_BOOTSTRAP" in /*) ;; *) die 'bootstrap asset must be absolute' ;; esac
    cp -- "$BPOZ_BUILDLIB_BOOTSTRAP" "$helper"
else
    curl --fail --location --max-time 30 --proto '=https' --proto-redir '=https' \
        --max-filesize 12550 --output "$helper" \
        https://raw.githubusercontent.com/laputa-systems/buildlib/c15befa75a744f5b6f6e3b48de2b0691a8894096/bootstrap/buildlib-tasks
fi
[ "$(wc -c < "$helper")" -eq 12550 ] || die 'Buildlib bootstrap size mismatch'
digest=$(sha256sum < "$helper")
[ "${digest%% *}" = 414f5b44ba6c546fa7b5490f00bda1b2198b6ea308f6e2005bf01531ba4fd3ad ] || die 'Buildlib bootstrap SHA-256 mismatch'
buildlib_program=qualification-xsh
. "$helper"
rm -rf "$stage"
trap - 0 HUP INT QUIT TERM
select_target
parse_lock "$root/tests/gates/linux/qualification.xsh-runtime.lock"
[ -n "$runtime_url" ] || die "no XSH product pinned for $target"
select_cache
acquire_runtime "$cache"
if [ "$script" = --runtime-path ]; then
    printf '%s\n' "$runtime_product"
    exit 0
fi
unset XSH_MODULE_PATH
if [ "$script" = --host-libc-test ]; then
    # Keep this observing shell alive until the real XSH test has finished.
    status=0
    "$runtime_product" "$root/tests/gates/linux/test_host_libc.xsh" -- "/proc/$$/exe" || status=$?
    exit "$status"
fi
exec "$runtime_product" "$script" -- "$@"
