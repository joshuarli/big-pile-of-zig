#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
repo="$PWD"

work=$(mktemp -d "${TMPDIR:-/tmp}/bpoz-consumer.XXXXXX")
child_pid=
run_child() {
    (
        trap - INT TERM HUP QUIT
        exec "$@"
    ) &
    child_pid=$!
    if wait "$child_pid"; then
        status=0
    else
        status=$?
    fi
    child_pid=
    return "$status"
}
remove_work() {
    if ! rm -rf "$work"; then
        echo "consumer-check: could not remove $work" >&2
        return 1
    fi
}
cleanup() {
    status=$?
    trap - EXIT INT TERM HUP QUIT
    if ! remove_work; then
        if [ "$status" -eq 0 ]; then
            status=1
        fi
    fi
    exit "$status"
}
signal_cleanup() {
    signal=$1
    echo "consumer-check: interrupted by $signal" >&2
    trap - EXIT INT TERM HUP QUIT
    if [ -n "$child_pid" ]; then
        kill -s "$signal" "$child_pid" 2>/dev/null || :
        wait "$child_pid" 2>/dev/null || :
        child_pid=
    fi
    if ! remove_work; then
        :
    fi
    trap - "$signal"
    kill -s "$signal" "$$"
}
trap cleanup EXIT
trap 'signal_cleanup HUP' HUP
trap 'signal_cleanup INT' INT
trap 'signal_cleanup TERM' TERM
trap 'signal_cleanup QUIT' QUIT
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
if ! git -C "$repo" rev-parse --verify HEAD >/dev/null 2>&1; then
    echo "consumer-check: requires a Git checkout with a valid HEAD" >&2
    exit 1
fi
set -- libs vendor/zio vendor/sqlite3 scripts/export.py tests/consumer zig \
    toolchain/manifest.json toolchain/SHA256SUMS toolchain/zig.minisign.pub \
    "toolchain/$archive" "toolchain/$archive.minisig"
snapshot_archive="$work/snapshot.tar"
if ! run_child git -C "$repo" archive --format=tar -o "$snapshot_archive" HEAD -- "$@"; then
    echo "consumer-check: git archive failed" >&2
    exit 1
fi
if ! run_child tar -xf "$snapshot_archive" -C "$snapshot"; then
    echo "consumer-check: snapshot extraction failed" >&2
    exit 1
fi
rm "$snapshot_archive"

run_child python3 "$snapshot/scripts/export.py"
cp -R "$snapshot/zig-out/export" "$work/first-export"
run_child python3 "$snapshot/scripts/export.py"
diff -r "$work/first-export" "$snapshot/zig-out/export"
rm -rf "$work/first-export"

for pkg in aho-corasick bencode fastmem pg quic stdx tls tracy zio; do
    source_dir="$snapshot/libs/$pkg"
    [ -d "$source_dir" ] || source_dir="$snapshot/vendor/$pkg"
    cp -R "$snapshot/zig-out/export/$pkg" "$work/packages/$pkg"
    cmp "$source_dir/build.zig" "$work/packages/$pkg/build.zig"
done
cp -R "$snapshot/tests/consumer" "$work/consumer"

mkdir -p "$work/packages-http"
for pkg in http stdx tls; do
    cp -R "$snapshot/zig-out/export/$pkg" "$work/packages-http/$pkg"
done

mkdir -p "$work/packages-sqlite"
for pkg in sqlite sqlite3; do
    cp -R "$snapshot/zig-out/export/$pkg" "$work/packages-sqlite/$pkg"
done

mkdir -p "$work/compiler/toolchain"
cp "$snapshot/zig" "$work/compiler/zig"
chmod +x "$work/compiler/zig"
for file in manifest.json SHA256SUMS zig.minisign.pub "$archive" "$archive.minisig"; do
    cp "$snapshot/toolchain/$file" "$work/compiler/toolchain/$file"
done

unset ZIG_LIB_DIR ZIG_EXE || true
run_zig() {
    run_zig_in "$work/consumer" "$@"
}
run_zig_in() {
    dir=$1
    shift
    (
        trap - INT TERM HUP QUIT
        cd "$dir" || exit 1
        ZIG_GLOBAL_CACHE_DIR="$work/cache/global" \
        ZIG_LOCAL_CACHE_DIR="$work/cache/local" \
            exec "$work/compiler/zig" "$@"
    ) &
    child_pid=$!
    if wait "$child_pid"; then
        status=0
    else
        status=$?
    fi
    child_pid=
    return "$status"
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

echo "== external http consumer without h3 =="
if run_zig_in "$work/consumer/noh3" build run > "$work/http-noh3.log" 2>&1; then
    cat "$work/http-noh3.log"
else
    cat "$work/http-noh3.log" >&2
    echo "consumer-check: http consumer without h3 failed" >&2
    exit 1
fi
if ! rg -Fq 'http consumer: no h3 dependency' "$work/http-noh3.log"; then
    echo "consumer-check: http consumer output mismatch" >&2
    exit 1
fi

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

echo "== zio cancellation =="
if run_zig build zio-cancel > "$work/zio-cancel.log" 2>&1; then
    cat "$work/zio-cancel.log"
else
    cat "$work/zio-cancel.log" >&2
    echo "consumer-check: zio cancellation consumer failed" >&2
    exit 1
fi
if ! rg -Fq 'zio cancel: Canceled' "$work/zio-cancel.log"; then
    echo "consumer-check: zio cancellation output mismatch" >&2
    exit 1
fi

echo "== sqlite consumer: persistence, rows, rollback, reopen =="
for required in sqlite3/src/sqlite3.c sqlite3/src/sqlite3.h sqlite3/LICENSE.md sqlite/src/root.zig; do
    if [ ! -f "$work/packages-sqlite/$required" ]; then
        echo "consumer-check: sqlite closure lacks $required" >&2
        exit 1
    fi
done
for pkg in sqlite sqlite3; do
    if [ -e "$work/packages/$pkg" ] || [ -e "$work/packages-http/$pkg" ]; then
        echo "consumer-check: $pkg entered an unrelated closure" >&2
        exit 1
    fi
done
if [ ! -d "$work/consumer/zig-out/bin" ]; then
    echo "consumer-check: the leaf consumer installed no binary to inspect" >&2
    exit 1
fi
if rg -q --binary -l 'sqlite3_open_v2' "$work/consumer/zig-out/bin"; then
    echo "consumer-check: an unrelated consumer binary links SQLite" >&2
    exit 1
fi
if run_zig_in "$work/consumer/sqlite" build run -Doptimize=ReleaseSafe > "$work/sqlite-run.log" 2>&1; then
    cat "$work/sqlite-run.log"
else
    cat "$work/sqlite-run.log" >&2
    echo "consumer-check: sqlite consumer failed" >&2
    exit 1
fi
if ! rg -Fq 'sqlite consumer: 3.54.1 persisted, iterated, rolled back and reopened' "$work/sqlite-run.log"; then
    echo "consumer-check: sqlite consumer output mismatch" >&2
    exit 1
fi
sqlite_list="$work/sqlite-files"
if ! rg --files --hidden --no-ignore "$work/packages-sqlite" > "$sqlite_list"; then
    echo "consumer-check: could not enumerate the sqlite closure" >&2
    exit 1
fi
sqlite_files=$(awk 'END { print NR }' "$sqlite_list")
if ! sqlite_du=$(du -sk "$work/packages-sqlite"); then
    echo "consumer-check: could not measure the sqlite closure" >&2
    exit 1
fi
sqlite_kib=${sqlite_du%%[[:space:]]*}
binary="$work/consumer/sqlite/zig-out/bin/sqlite-consumer"
if ! sqlite_safe=$(wc -c < "$binary"); then
    echo "consumer-check: could not measure the ReleaseSafe sqlite consumer" >&2
    exit 1
fi
run_zig_in "$work/consumer/sqlite" build -Doptimize=ReleaseSmall
if ! sqlite_small=$(wc -c < "$binary"); then
    echo "consumer-check: could not measure the ReleaseSmall sqlite consumer" >&2
    exit 1
fi
sqlite_safe=${sqlite_safe##*[[:space:]]}
sqlite_small=${sqlite_small##*[[:space:]]}
printf 'consumer-check: sqlite closure %d files, %s KiB; consumer %s bytes ReleaseSafe, %s bytes ReleaseSmall\n' \
    "$sqlite_files" "$sqlite_kib" "$sqlite_safe" "$sqlite_small"

echo "== acquisition checks =="
set +e
rg -n '\.\./\.\.' "$work/packages" --glob 'build.zig.zon'
rg_status=$?
set -e
case "$rg_status" in
    0)
        echo "consumer-check: generated packages escape their own root" >&2
        exit 1
        ;;
    1) ;;
    *)
        echo "consumer-check: could not scan generated package paths" >&2
        exit 1
        ;;
esac
for package_dir in "$work"/packages/*; do
    [ -d "$package_dir" ] || continue
    for payload in toolchain libs tests bench benchmarks; do
        if [ -d "$package_dir/$payload" ]; then
            echo "consumer-check: development payload present in export: $package_dir/$payload" >&2
            exit 1
        fi
    done
done
files_list="$work/acquired-files"
if ! rg --files --hidden --no-ignore "$work/packages" > "$files_list"; then
    echo "consumer-check: could not enumerate acquired closure" >&2
    exit 1
fi
set +e
rg -q '(^|/)(zig|[^/]+\.tar\.xz)$' "$files_list"
rg_status=$?
set -e
case "$rg_status" in
    0)
        echo "consumer-check: compiler payload present in export" >&2
        exit 1
        ;;
    1) ;;
    *)
        echo "consumer-check: could not scan acquired files for compiler payload" >&2
        exit 1
        ;;
esac

if ! count=$(awk 'END { print NR }' "$files_list"); then
    echo "consumer-check: could not count acquired files" >&2
    exit 1
fi
[ "$count" -gt 0 ] || {
    echo "consumer-check: acquired closure is empty" >&2
    exit 1
}
du_output="$work/du-output"
if ! du -sk "$work/packages" > "$du_output"; then
    echo "consumer-check: could not measure acquired closure" >&2
    exit 1
fi
if ! total=$(awk '{ print $1 }' "$du_output"); then
    echo "consumer-check: could not parse acquired closure size" >&2
    exit 1
fi
printf 'consumer-check: PASS; acquired %d files, %s KiB\n' "$count" "$total"
