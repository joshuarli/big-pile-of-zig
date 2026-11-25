#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
repo="$PWD"

work=$(mktemp -d "${TMPDIR:-/tmp}/bpoz-consumer.XXXXXX")
cleanup() {
    status=$?
    trap - EXIT INT TERM
    if ! rm -rf "$work"; then
        echo "consumer-check: could not remove $work" >&2
        status=1
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -p "$work/snapshot" "$work/packages"

version=$(awk -F= '$1 == "version" { print $2; exit }' zig)
os=$(uname -s)
arch=$(uname -m)
case "$os:$arch" in
    Darwin:arm64|Darwin:aarch64) archive="zig-aarch64-macos-$version.tar.xz" ;;
    Linux:x86_64|Linux:amd64) archive="zig-x86_64-linux-$version.tar.xz" ;;
    Linux:aarch64|Linux:arm64) archive="zig-aarch64-linux-$version.tar.xz" ;;
    *) echo "consumer-check: unsupported host: $os $arch" >&2; exit 1 ;;
esac

snapshot="$work/snapshot"
if git -C "$repo" rev-parse --verify HEAD >/dev/null 2>&1; then
    set -- libs scripts/export.py tests/consumer zig \
        toolchain/manifest.json toolchain/SHA256SUMS toolchain/zig.minisign.pub \
        "toolchain/$archive" "toolchain/$archive.minisig"
    git -C "$repo" archive --format=tar HEAD "$@" | tar -x -C "$snapshot"
else
    python3 - "$repo" "$snapshot" "$archive" <<'PY'
import shutil
import sys
from pathlib import Path

repo = Path(sys.argv[1])
snapshot = Path(sys.argv[2])
archive = sys.argv[3]
ignore = shutil.ignore_patterns('.zig-cache', 'zig-cache', 'zig-out', '.zig-out', '__pycache__')
shutil.copytree(repo / 'libs', snapshot / 'libs', ignore=ignore)
shutil.copytree(repo / 'tests' / 'consumer', snapshot / 'tests' / 'consumer')
(snapshot / 'scripts').mkdir()
shutil.copy2(repo / 'scripts' / 'export.py', snapshot / 'scripts' / 'export.py')
shutil.copy2(repo / 'zig', snapshot / 'zig')
(snapshot / 'toolchain').mkdir()
for name in ('manifest.json', 'SHA256SUMS', 'zig.minisign.pub', archive, archive + '.minisig'):
    shutil.copy2(repo / 'toolchain' / name, snapshot / 'toolchain' / name)
PY
fi

python3 "$snapshot/scripts/export.py"
cp -R "$snapshot/zig-out/export" "$work/first-export"
python3 "$snapshot/scripts/export.py"
diff -r "$work/first-export" "$snapshot/zig-out/export"
rm -rf "$work/first-export"

for pkg in aho-corasick bencode fastmem pg quic stdx tls tracy; do
    cp -R "$snapshot/zig-out/export/$pkg" "$work/packages/$pkg"
    cmp "$snapshot/libs/$pkg/build.zig" "$work/packages/$pkg/build.zig"
done
cp -R "$snapshot/tests/consumer" "$work/consumer"

mkdir -p "$work/compiler/toolchain"
cp "$snapshot/zig" "$work/compiler/zig"
chmod +x "$work/compiler/zig"
for file in manifest.json SHA256SUMS zig.minisign.pub "$archive" "$archive.minisig"; do
    cp "$snapshot/toolchain/$file" "$work/compiler/toolchain/$file"
done

unset ZIG_LIB_DIR ZIG_EXE || true
run_zig() {
    (
        cd "$work/consumer"
        ZIG_GLOBAL_CACHE_DIR="$work/cache/global" \
        ZIG_LOCAL_CACHE_DIR="$work/cache/local" \
            "$work/compiler/zig" "$@"
    )
}

echo "== stdx configure without testingx =="
if [ -e "$work/packages/testingx" ]; then
    echo "consumer-check: testingx entered the acquired closure" >&2
    exit 1
fi
run_zig build stdx-probe

echo "== external consumer build: leaf, diamond, quic-io, configured tracy =="
run_zig build

echo "== external consumer build: configured tls =="
run_zig build tls-config

echo "== fastmem execution =="
case "$os:$arch" in
    Darwin:arm64|Darwin:aarch64)
        if run_zig build run > "$work/fastmem-run.log" 2>&1; then
            cat "$work/fastmem-run.log"
        else
            cat "$work/fastmem-run.log" >&2
            echo "consumer-check: native fastmem consumer failed" >&2
            exit 1
        fi
        if ! rg -Fq 'fastmem copy/set: abcxxx' "$work/fastmem-run.log"; then
            echo "consumer-check: native fastmem output mismatch" >&2
            exit 1
        fi
        ;;
    *)
        echo "consumer-check: native fastmem execution is macOS arm64-only; compiling host consumer only"
        ;;
esac

echo "== fastmem cross-compile: x86_64-linux-musl =="
run_zig build cross-fastmem

echo "== acquisition checks =="
if rg -n '\.\./\.\.' "$work/packages" --glob 'build.zig.zon'; then
    echo "consumer-check: generated packages escape their own root" >&2
    exit 1
fi
if fd --hidden --no-ignore --type d . "$work/packages" | rg '/packages/[^/]+/(toolchain|libs|tests|bench|benchmarks)$'; then
    echo "consumer-check: development payload present in export" >&2
    exit 1
fi
files=$(rg --files --hidden --no-ignore "$work/packages")
if printf '%s\n' "$files" | rg -q '(^|/)(zig|[^/]+\.tar\.xz)$'; then
    echo "consumer-check: compiler payload present in export" >&2
    exit 1
fi

count=$(printf '%s\n' "$files" | wc -l | tr -d ' ')
[ "$count" -gt 0 ] || {
    echo "consumer-check: acquired closure is empty" >&2
    exit 1
}
total=$(du -sk "$work/packages" | awk '{ print $1 }')
printf 'consumer-check: PASS; acquired %d files, %s KiB\n' "$count" "$total"
