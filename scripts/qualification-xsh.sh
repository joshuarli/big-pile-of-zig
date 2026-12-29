#!/bin/sh
# Bootstrap the locked native Linux XSH release through Buildlib.
set -eu
die() { printf 'qualification-xsh: %s\n' "$*" >&2; exit 1; }
[ "$#" -ge 1 ] || die 'usage: qualification-xsh SCRIPT [ARG ...] | --runtime-path'
script=$1
shift
if [ "$script" = --runtime-path ]; then
    [ "$#" -eq 0 ] || die '--runtime-path accepts no arguments'
fi
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
[ "$(uname -s)" = Linux ] || die 'native Linux qualification runtime required'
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
exec "$runtime_product" "$script" -- "$@"
