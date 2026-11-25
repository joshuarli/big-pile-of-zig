#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

check_no_match() {
    description=$1
    shift
    set +e
    found=$(rg -n "$@" 2>&1)
    code=$?
    set -e
    case $code in
        0)
            printf '%s\n' "$found" >&2
            printf 'check: %s\n' "$description" >&2
            exit 1
            ;;
        1) ;;
        *)
            printf '%s\n' "$found" >&2
            printf 'check: search failed\n' >&2
            exit 1
            ;;
    esac
}

manifests="build.zig.zon"
for f in libs/*/build.zig.zon tools/*/build.zig.zon vendor/*/build.zig.zon; do
    manifests="$manifests $f"
done

for f in libs/*/build.zig.zon; do
    if [ ! -f "${f%/*}/.development" ]; then
        echo "check: ${f%/*} is missing its development marker" >&2
        exit 1
    fi
done

check_no_match "active packages must pin Zig 0.17.1" \
    '\.minimum_zig_version\s*=\s*"0\.(1[0-6]|[0-9])\.' $manifests
check_no_match "active package manifests must use local path dependencies" \
    '^\s*\.url\s*=' $manifests

set +e
assets=$(rg --files -g '*.png' -g '*.svg' -g '*.jpg' -g '*.jpeg' -g '*.gif' -g '*.ico' libs tools support 2>&1)
code=$?
set -e
if [ $code -gt 1 ]; then
    printf '%s\n' "$assets" >&2
    echo "check: asset search failed" >&2
    exit 1
fi
brand=
for f in $assets; do
    case "$f" in
        */corpus/*) ;;
        *) brand="$brand $f" ;;
    esac
done
if [ -n "$brand" ]; then
    echo "check: brand image assets are excluded:$brand" >&2
    exit 1
fi

echo "check: static gate passed"
