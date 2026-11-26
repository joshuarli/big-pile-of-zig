#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
repo="$PWD"

milestone=${1:-}
case "$milestone" in
    M0|M1|M2|M3) ;;
    *)
        echo "gate: expected a known milestone (M0, M1, M2, M3), got '${milestone:-<none>}'" >&2
        exit 2
        ;;
esac
if [ "$#" -ne 1 ]; then
    echo "gate: usage: scripts/gate.sh M0|M1|M2|M3" >&2
    exit 2
fi

consumers=
packages=
case "$milestone" in
    M0)
        consumers="h2-tls"
        packages="http stdx tls zio"
        ;;
    M1)
        consumers="fs-tool supervisor transformer"
        packages="csv json process rootfs shakedown testingx yaml zio"
        ;;
    M2)
        consumers="unpacker"
        packages="archive compress extract fastmem rootfs shakedown zio"
        ;;
    M3)
        consumers="downloader"
        packages="archive compress digest extract fastmem http net rootfs shakedown stdx tls trust zio"
        ;;
esac

success_line_for() {
    case "$milestone:$1" in
        M0:h2-tls)
            printf '%s' 'gate M0: PASS; h2 over TLS via exported tls, http and zio'
            ;;
        M1:fs-tool)
            printf '%s' 'gate M1: PASS; rooted copy with raw names links xattrs sparse files and recovery'
            ;;
        M1:supervisor)
            printf '%s' 'gate M1: PASS; supervised pipeline with concurrent output signals races and descriptor pressure'
            ;;
        M1:transformer)
            printf '%s' 'gate M1: PASS; streaming JSON Lines CSV and YAML with backpressure and early close'
            ;;
        M2:unpacker)
            printf '%s' 'gate M2: PASS; exported gzip zstd xz and bzip2 decompression archive listing and verified rooted extraction'
            ;;
        M3:downloader)
            printf '%s' 'gate M3: PASS; pooled h2 TLS 1.2 and 1.3 downloads with trust admission DNS deadlines hash verification decompression and rooted extraction'
            ;;
        *)
            echo "gate: no success line for $milestone/$1" >&2
            return 1
            ;;
    esac
}

work=$(mktemp -d "${TMPDIR:-/tmp}/bpoz-gate-$milestone.XXXXXX")
child_pid=
remove_work() {
    if ! rm -rf "$work"; then
        echo "gate: could not remove $work" >&2
        return 1
    fi
}
cleanup() {
    status=$?
    trap - EXIT INT TERM HUP QUIT
    cd "$repo" 2>/dev/null || :
    if ! remove_work; then
        if [ "$status" -eq 0 ]; then
            status=1
        fi
    fi
    exit "$status"
}
signal_cleanup() {
    signal=$1
    echo "gate: interrupted by $signal" >&2
    trap - EXIT INT TERM HUP QUIT
    cd "$repo" 2>/dev/null || :
    if [ -n "$child_pid" ]; then
        kill -s "$signal" "$child_pid" 2>/dev/null || :
        wait "$child_pid" 2>/dev/null || :
        child_pid=
    fi
    remove_work || :
    trap - "$signal"
    kill -s "$signal" "$$"
}
trap cleanup EXIT
trap 'signal_cleanup HUP' HUP
trap 'signal_cleanup INT' INT
trap 'signal_cleanup TERM' TERM
trap 'signal_cleanup QUIT' QUIT
case "$work/" in
    "$repo/"*)
        echo "gate: workspace must live outside the checkout: $work" >&2
        exit 1
        ;;
esac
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
mkdir -p "$work/snapshot"

version=$(awk -F= '$1 == "version" { print $2; exit }' zig)
os=$(uname -s)
arch=$(uname -m)
case "$os:$arch" in
    Darwin:arm64|Darwin:aarch64) archive="zig-aarch64-macos-$version.tar.xz" ;;
    Linux:x86_64|Linux:amd64) archive="zig-x86_64-linux-$version.tar.xz" ;;
    Linux:aarch64|Linux:arm64) archive="zig-aarch64-linux-$version.tar.xz" ;;
    *) echo "gate: unsupported host: $os $arch" >&2; exit 1 ;;
esac

if ! git -C "$repo" rev-parse --verify HEAD >/dev/null 2>&1; then
    echo "gate: requires a Git checkout with a valid HEAD" >&2
    exit 1
fi
snapshot="$work/snapshot"
snapshot_archive="$work/snapshot.tar"
set -- libs vendor/zio scripts/export.py "tests/gates/$milestone" zig \
    toolchain/manifest.json toolchain/SHA256SUMS toolchain/zig.minisign.pub \
    "toolchain/$archive" "toolchain/$archive.minisig"
if ! run_child git -C "$repo" archive --format=tar -o "$snapshot_archive" HEAD -- "$@"; then
    echo "gate: git archive failed" >&2
    exit 1
fi
if ! run_child tar -xf "$snapshot_archive" -C "$snapshot"; then
    echo "gate: snapshot extraction failed" >&2
    exit 1
fi
rm "$snapshot_archive"
for consumer in $consumers; do
    if [ ! -f "$snapshot/tests/gates/$milestone/$consumer/src/main.zig" ]; then
        echo "gate: milestone $milestone has no $consumer consumer in the committed tree" >&2
        exit 1
    fi
done

run_child python3 "$snapshot/scripts/export.py"
cp -R "$snapshot/zig-out/export" "$work/first-export"
run_child python3 "$snapshot/scripts/export.py"
diff -r "$work/first-export" "$snapshot/zig-out/export"
rm -rf "$work/first-export"

ws="$work/workspace"
mkdir -p "$ws/packages" "$ws/compiler/toolchain" "$work/cache/first" "$work/cache/relocated"
for pkg in $packages; do
    cp -R "$snapshot/zig-out/export/$pkg" "$ws/packages/$pkg"
done
if [ "$milestone" = M2 ] || [ "$milestone" = M3 ]; then
    mkdir -p "$ws/packages/compress/donor"
    cp -R "$snapshot/libs/compress/donor/aegis" "$ws/packages/compress/donor/aegis"
fi
for consumer in $consumers; do
    cp -R "$snapshot/tests/gates/$milestone/$consumer" "$ws/$consumer"
done
cp "$snapshot/zig" "$ws/compiler/zig"
chmod +x "$ws/compiler/zig"
for file in manifest.json SHA256SUMS zig.minisign.pub "$archive" "$archive.minisig"; do
    cp "$snapshot/toolchain/$file" "$ws/compiler/toolchain/$file"
done

if ! command -v sandbox-exec >/dev/null 2>&1; then
    printf 'gate %s: UNAVAILABLE; sandbox-exec is absent, so this host cannot enforce the macOS-only network isolation\n' "$milestone" >&2
    exit 1
fi
sentinel="$work/sentinel"
mkdir -p "$sentinel"
for tool in curl wget ssh nc; do
    cat > "$sentinel/$tool" <<EOF
#!/bin/sh
echo "SENTINEL REACHED: $tool \$*" >> "\$SENTINEL_LOG"
echo "gate: external $tool was invoked" >&2
exit 42
EOF
    chmod +x "$sentinel/$tool"
done
SENTINEL_LOG="$work/sentinel.log"
export SENTINEL_LOG

unset ZIG_LIB_DIR ZIG_EXE ZIG_LOCAL_PKG_DIR || true

run_gate() {
    dir=$1
    cache=$2
    label=$3
    previous_dir=$PWD
    previous_path=$PATH
    printf '== gate %s (%s) ==\n' "$milestone" "$label"
    PATH="$sentinel:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    export PATH
    ZIG_GLOBAL_CACHE_DIR="$cache/global"
    ZIG_LOCAL_CACHE_DIR="$cache/local"
    export ZIG_GLOBAL_CACHE_DIR ZIG_LOCAL_CACHE_DIR

    profile='(version 1)(allow network-inbound (local ip "localhost:*"))(deny network-inbound)(allow network-outbound (remote ip "localhost:*"))(deny network-outbound)'
    profile="$profile"'(allow system-socket (socket-domain AF_UNIX))'
    if [ "$label" = relocated ]; then
        for path in libs vendor scripts tests toolchain build build.zig build.zig.zon provenance.json zig .work/toolchain .zig-cache zig-out; do
            profile="$profile(deny file-read* (subpath \"$repo/$path\"))"
        done
    fi
    profile="$profile(allow default)"
    for consumer in $consumers; do
        log="$work/$label-$consumer.log"
        cd "$dir/$consumer" || exit 1
        if run_child sandbox-exec -p "$profile" "$dir/compiler/zig" build run > "$log" 2>&1; then
            cd "$previous_dir" || exit 1
            PATH=$previous_path
            export PATH
            cat "$log"
        else
            status=$?
            cd "$previous_dir" || exit 1
            PATH=$previous_path
            export PATH
            cat "$log" >&2
            echo "gate: $label $consumer consumer failed" >&2
            exit "$status"
        fi
        line=$(success_line_for "$consumer")
        hits=$(rg -F -c "$line" "$log" || :)
        if [ "$hits" != 1 ]; then
            echo "gate: $label $consumer success-line count is '$hits', expected 1" >&2
            cat "$log" >&2
            exit 1
        fi
    done
    cached_file=$(find "$cache" -type f -print -quit)
    if [ -z "$cached_file" ]; then
        echo "gate: $label run did not populate its fresh compiler cache" >&2
        exit 1
    fi
    printf 'gate %s: %s passed with an independent cache\n' "$milestone" "$label"
}

run_gate "$ws" "$work/cache/first" fresh

relocated="$work/relocated/workspace"
mkdir -p "$work/relocated"
mv "$ws" "$relocated"
run_gate "$relocated" "$work/cache/relocated" relocated

if [ -f "$SENTINEL_LOG" ]; then
    echo "gate: FAIL; an external tool was reached" >&2
    cat "$SENTINEL_LOG" >&2
    exit 1
fi

printf 'gate %s: PASS; fresh and relocated consumers, egress denied, independent empty caches\n' "$milestone"
