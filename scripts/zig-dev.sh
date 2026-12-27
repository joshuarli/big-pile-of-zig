#!/bin/sh
# Tests the tree with the development compiler pinned in toolchain/dev/pin.
#   fetch     download it, check its signature and digest, and lay it out
#   float     compare float parsing and formatting: stable, development, C library
#   packages  run every package's tests, and compare the failures with
#             toolchain/dev/known-failures
set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd -P)
work=$root/.work/zig-dev
pin=$root/toolchain/dev/pin
target=$(uname -m)-linux
version=$(awk '$1 == "version" { print $2 }' "$pin")
key=$(awk '$1 == "key" { print $2 }' "$pin")
sha256=$(awk -v t="$target" '$1 == "sha256" && $2 == t { print $3 }' "$pin")

development() {
    ZIG_CANDIDATE_PREFIX=$work/prefix ZIG_CANDIDATE_VERSION=$version \
        ZIG_CANDIDATE_PAYLOAD_SHA256=$(cat "$work/payload") "$root/zig" "$@"
}

fetch() {
    name=zig-$target-$version
    rm -rf "$work"
    mkdir -p "$work/prefix/bin" "$work/prefix/lib"
    cd "$work"
    for file in "$name.tar.xz" "$name.tar.xz.minisig"; do
        curl -fsSL --retry 3 -o "$file" "https://ziglang.org/builds/$file"
    done
    minisign -Vm "$name.tar.xz" -P "$key" | tee signature
    grep -q "file:$name.tar.xz" signature
    actual=$(sha256sum "$name.tar.xz")
    [ "${actual%% *}" = "$sha256" ] || {
        printf 'zig-dev: %s has sha256 %s, and the pin says %s\n' "$name" "${actual%% *}" "$sha256" >&2
        exit 1
    }
    tar -xJf "$name.tar.xz"
    mv "$name/zig" prefix/bin/zig
    mv "$name/lib" prefix/lib/zig
    (cd prefix && find . -type f -exec sha256sum {} +) | LC_ALL=C sort | sha256sum | cut -d' ' -f1 > payload
    development version
}

float() {
    cd "$work"
    for lane in stable development; do
        run=development
        [ "$lane" = development ] || run=$root/zig
        "$run" build-exe "$root/tools/qualification/float/main.zig" -lc -OReleaseSafe "-femit-bin=float-$lane"
        printf '\n%s: %s bytes\n' "$lane" "$(wc -c < "float-$lane")"
        "./float-$lane" bench
        "./float-$lane" check > "float-$lane.txt"
    done
    # The shortest forms are what the libraries write, so not one may differ.
    cmp float-stable.txt float-development.txt
    printf '\n%s shortest forms are the same in both\n' "$(wc -l < float-stable.txt)"
}

packages() {
    : > "$work/failures"
    cd "$root"
    for step in $(development build --help | awk '/^ *test-unit-[a-z]/ && $1 != "test-unit-offline" { print $1 }'); do
        name=${step#test-unit-}
        if development build "$step" --summary failures > "$work/log" 2>&1; then
            printf 'pass %s\n' "$name"
        else
            printf 'FAIL %s\n' "$name"
            grep -E 'error: |FAIL|panic' "$work/log" | sort -u | head -n 12 || :
            printf '%s\n' "$name" >> "$work/failures"
        fi
    done
    sed '/^#/d' "$root/toolchain/dev/known-failures" | cut -d' ' -f1 | LC_ALL=C sort > "$work/expected"
    LC_ALL=C sort "$work/failures" | diff "$work/expected" -
}

case "${1-}" in
    fetch | float | packages) "$1" ;;
    *) printf 'usage: zig-dev.sh fetch|float|packages\n' >&2; exit 2 ;;
esac
