#!/bin/sh
# Fetch and verify the pinned yaml/yaml-test-suite data tree, once.
set -eu

PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH

script_dir=$(CDPATH='' cd "$(dirname "$0")" && pwd)
repo_root=$(CDPATH='' cd "$script_dir/../../.." && pwd)
scratch="$repo_root/.work/tmp/yaml-suite"
archive="$scratch/yaml-test-suite.tar.gz"
data="$scratch/data"
url=https://github.com/yaml/yaml-test-suite/archive/6e6c296ae9c9d2d5c4134b4b64d01b29ac19ff6f.tar.gz
sha=cc4a08f9ccc1cb2e66f32b3f1192bf1f07b3175682bbb715bf709bafa70322d4

tmp=
cleanup() {
    if [ -n "$tmp" ]; then
        rm -rf "$tmp"
    fi
}
interrupted() {
    signal=$1
    trap - 0 HUP INT TERM
    cleanup
    printf 'fetch-suite: interrupted by %s\n' "$signal" >&2
    kill -s "$signal" $$
}
trap cleanup 0
trap 'interrupted HUP' HUP
trap 'interrupted INT' INT
trap 'interrupted TERM' TERM

if [ -d "$data" ]; then
    exit 0
fi

mkdir -p "$scratch"
if [ ! -f "$archive" ]; then
    timeout 120 curl -fsSL -o "$archive" "$url"
fi
sum_line=$(sha256sum "$archive")
actual=${sum_line%% *}
if [ "$actual" != "$sha" ]; then
    printf 'fetch-suite: sha256 mismatch: expected %s, got %s\n' "$sha" "$actual" >&2
    rm -f "$archive"
    exit 1
fi

tmp=$(mktemp -d "$scratch/.extract.XXXXXX")
tar -xzf "$archive" -C "$tmp"
extracted=
for candidate in "$tmp"/*; do
    if [ -d "$candidate" ]; then
        extracted=$candidate
        break
    fi
done
if [ -z "$extracted" ]; then
    printf 'fetch-suite: archive holds no data directory\n' >&2
    exit 1
fi
mv "$extracted" "$data"
tmp=
printf 'fetch-suite: yaml-test-suite at 6e6c296 -> %s\n' "$data"
