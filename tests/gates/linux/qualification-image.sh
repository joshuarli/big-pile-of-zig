#!/bin/sh
set -eu

die() {
    printf 'qualification-image: %s\n' "$*" >&2
    exit 1
}

mode=${1:-}
case "$mode" in
    load|save) ;;
    *) printf 'usage: %s load|save\n' "$0" >&2; exit 2 ;;
esac

tar_path=${QUALIFICATION_IMAGE_TAR:-}
image=${BPOZ_LINUX_QUALIFICATION_IMAGE:-}
[ -n "$tar_path" ] || die 'QUALIFICATION_IMAGE_TAR is not set'
if [ "$mode" = save ]; then
    [ -n "$image" ] || die 'BPOZ_LINUX_QUALIFICATION_IMAGE is not set'
fi

case "$mode" in
    load)
        [ -f "$tar_path" ] || die "missing cached image tar: $tar_path"
        docker load -i "$tar_path"
        ;;
    save)
        tmp="$tar_path.tmp.$$"
        cleanup() {
            status=$?
            trap - EXIT INT TERM HUP QUIT
            rm -f "$tmp" || :
            exit "$status"
        }
        signal_cleanup() {
            signal=$1
            printf 'qualification-image: interrupted by %s\n' "$signal" >&2
            trap - EXIT INT TERM HUP QUIT
            rm -f "$tmp" || :
            trap - "$signal"
            kill -s "$signal" "$$"
        }
        trap cleanup EXIT
        trap 'signal_cleanup INT' INT
        trap 'signal_cleanup TERM' TERM
        trap 'signal_cleanup HUP' HUP
        trap 'signal_cleanup QUIT' QUIT
        docker save -o "$tmp" "$image"
        [ -s "$tmp" ] || die "docker save produced an empty image tar: $tmp"
        mv "$tmp" "$tar_path" || die "could not move the completed image tar into place: $tar_path"
        ;;
esac
