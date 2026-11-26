#!/bin/sh
set -eu

script_dir=$(CDPATH='' cd "$(dirname "$0")" && pwd)
repo_root=$(CDPATH='' cd "$script_dir/../../.." && pwd)
scratch="$repo_root/.work/tmp/yaml-suite"
archive="$scratch/yaml-test-suite.tar.gz"
data="$scratch/data"
url=https://github.com/yaml/yaml-test-suite/archive/6e6c296ae9c9d2d5c4134b4b64d01b29ac19ff6f.tar.gz
sha=cc4a08f9ccc1cb2e66f32b3f1192bf1f07b3175682bbb715bf709bafa70322d4

if [ -d "$data" ]; then
    exit 0
fi

if command -v sha256sum >/dev/null 2>&1; then
    sum_cmd="sha256sum"
else
    sum_cmd="shasum -a 256"
fi

mkdir -p "$scratch"
if [ ! -f "$archive" ]; then
    curl -fsSL --max-time 120 -o "$archive" "$url"
fi
actual=$($sum_cmd "$archive" | awk '{ print $1 }')
if [ "$actual" != "$sha" ]; then
    echo "fetch-suite: sha256 mismatch: expected $sha, got $actual" >&2
    exit 1
fi

tmp=$(mktemp -d "$scratch/.extract.XXXXXX")
trap 'rm -rf "$tmp"' 0 HUP INT TERM
tar -xzf "$archive" -C "$tmp"
extracted=$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -n 1)
if [ -z "$extracted" ]; then
    echo "fetch-suite: archive holds no data directory" >&2
    exit 1
fi
mv "$extracted" "$data"
trap - 0 HUP INT TERM
printf 'fetch-suite: yaml-test-suite at 6e6c296 -> %s\n' "$data"
