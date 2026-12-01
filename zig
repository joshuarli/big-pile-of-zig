#!/bin/sh
set -eu

version=0.17.1

die() {
    printf 'zig: %s\n' "$*" >&2
    exit 1
}

script_parent=$(dirname "$0") || die "cannot resolve launcher directory"
script_dir=$(CDPATH='' cd -- "$script_parent" 2>/dev/null && pwd -P) || die "cannot resolve launcher directory"
repo_root=$script_dir
[ -f "$repo_root/toolchain/SHA256SUMS" ] || die "launcher must be run by path from its repository (no toolchain/SHA256SUMS next to $0)"

toolchain_dir="$repo_root/toolchain"
work_dir="$repo_root/.work/toolchain"

os=$(uname -s) || die "cannot detect operating system"
arch=$(uname -m) || die "cannot detect machine architecture"

case "$os:$arch" in
    Darwin:arm64|Darwin:aarch64)
        host=darwin-arm64
        archive=zig-$version-aarch64-apple-darwin.tar.xz
        archive_root=zig-$version-aarch64-apple-darwin
        payload_digest=462363a313764caa1b01f621743307b820df26ac3b0f46f2ceb7df1e2820b3f2
        ;;
    Linux:x86_64|Linux:amd64)
        host=linux-x86_64
        archive=zig-$version-x86_64-unknown-linux-musl.tar.xz
        archive_root=zig-$version-x86_64-unknown-linux-musl
        payload_digest=aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051
        ;;
    Linux:aarch64|Linux:arm64)
        host=linux-aarch64
        archive=zig-$version-aarch64-unknown-linux-musl.tar.xz
        archive_root=zig-$version-aarch64-unknown-linux-musl
        payload_digest=eb70e183499ea1578726fb5252ecaad7218510f73277f7672dc67b10c7b01fc4
        ;;
    *)
        die "unsupported host: $os $arch (supported: Darwin arm64, Linux x86_64, Linux aarch64)"
        ;;
esac

for tool in mkdir mktemp mv rm sleep tar awk find sort; do
    command -v "$tool" >/dev/null 2>&1 || die "missing required tool: $tool"
done

if command -v sha256sum >/dev/null 2>&1; then
    sha256_tool=sha256sum
elif command -v shasum >/dev/null 2>&1; then
    sha256_tool=shasum
else
    die "need shasum -a 256 or sha256sum to verify the toolchain"
fi

sha256_file() {
    if [ "$sha256_tool" = sha256sum ]; then sha256sum "$@"; else shasum -a 256 "$@"; fi
}

has_payload() {
    [ ! -L "$1" ] && [ -x "$1/bin/zig" ] && [ -f "$1/lib/zig/std/std.zig" ]
}

verify_payload() {
    payload_checks=$(mktemp -d "$work_dir/.payload.XXXXXX") || return 1
    (
        cd "$1" || exit 1
        special=$(find . ! -type f ! -type d -print) || exit 1
        [ -z "$special" ] || exit 1
        if [ "$sha256_tool" = sha256sum ]; then
            find . -type f ! -path './.zig-toolchain' -exec sha256sum {} + > "$payload_checks/files" || exit 1
        else
            find . -type f ! -path './.zig-toolchain' -exec shasum -a 256 {} + > "$payload_checks/files" || exit 1
        fi
    ) || return 1
    LC_ALL=C sort "$payload_checks/files" > "$payload_checks/sorted" || return 1
    sums=$(sha256_file "$payload_checks/sorted") || return 1
    [ "${sums%% *}" = "$payload_digest" ] || return 1
    rm -r "$payload_checks" || return 1
    payload_checks=
}

launch() {
    ZIG_EXE=$1
    ZIG_LIB_DIR=$2
    shift 2
    export ZIG_EXE ZIG_LIB_DIR
    reported=$("$ZIG_EXE" version 2>/dev/null) || die "cannot execute compiler at $ZIG_EXE"
    [ "$reported" = "$version" ] || die "$ZIG_EXE reports version '$reported', expected '$version'"
    exec "$ZIG_EXE" "$@"
}

verify_tree() {
    has_payload "$1" || return 1
    [ -f "$1/.zig-toolchain" ] || return 1
    IFS=' ' read -r marker_version marker_hash < "$1/.zig-toolchain" || return 1
    [ "$marker_version" = "$version" ] && [ "$marker_hash" = "$expected" ] &&
        verify_payload "$1"
}

lock_held=0
tmp_dir=
payload_checks=

release_lock() {
    [ "$lock_held" = 1 ] || return 0
    rm -f "$lock_dir/pid" 2>/dev/null || :
    rmdir "$lock_dir" 2>/dev/null || :
    lock_held=0
}

cleanup() {
    status=$?
    signal=${1:-}
    trap - 0 1 2 3 15
    release_lock
    [ -z "$tmp_dir" ] || rm -rf "$tmp_dir" 2>/dev/null || :
    [ -z "$payload_checks" ] || rm -rf "$payload_checks" 2>/dev/null || :
    if [ -n "$signal" ]; then
        printf 'zig: interrupted\n' >&2
        kill -s "$signal" "$$"
    fi
    exit "$status"
}
trap cleanup 0
trap 'cleanup HUP' 1
trap 'cleanup INT' 2
trap 'cleanup QUIT' 3
trap 'cleanup TERM' 15

acquire_lock() {
    waits=0
    while :; do
        if mkdir "$lock_dir" 2>/dev/null; then
            lock_held=1
            printf '%s\n' "$$" > "$lock_dir/pid" || die "cannot write $lock_dir/pid"
            return 0
        fi
        waits=$((waits + 1))
        [ "$waits" -le 300 ] || die "timed out waiting for toolchain lock $lock_dir"
        if [ -f "$lock_dir/pid" ]; then
            IFS= read -r owner < "$lock_dir/pid" || owner=
            case "$owner" in
                ''|*[!0-9]*) stale=1 ;;
                *) if kill -0 "$owner" 2>/dev/null; then stale=0; else stale=1; fi ;;
            esac
            if [ "$stale" = 1 ]; then
                if rm -f "$lock_dir/pid" 2>/dev/null && rmdir "$lock_dir" 2>/dev/null; then
                    :
                fi
            fi
        elif [ "$waits" -gt 10 ]; then
            rmdir "$lock_dir" 2>/dev/null || :
        fi
        sleep 1
    done
}

if [ "${ZIG_CANDIDATE_PREFIX+x}${ZIG_CANDIDATE_PAYLOAD_SHA256+x}" ]; then
    candidate=${ZIG_CANDIDATE_PREFIX-}
    payload_digest=${ZIG_CANDIDATE_PAYLOAD_SHA256-}
    case "$candidate" in
        /*) ;;
        *) die "ZIG_CANDIDATE_PREFIX must be an absolute path" ;;
    esac
    case "$payload_digest" in
        ''|*[!0-9a-f]*) die "ZIG_CANDIDATE_PAYLOAD_SHA256 must be a lowercase SHA-256 digest" ;;
    esac
    [ "${#payload_digest}" -eq 64 ] || die "ZIG_CANDIDATE_PAYLOAD_SHA256 must be a lowercase SHA-256 digest"
    [ ! -L "$candidate" ] && [ -x "$candidate/bin/zig" ] &&
        [ -f "$candidate/lib/zig/std/std.zig" ] && [ ! -e "$candidate/.zig-toolchain" ] ||
        die "$candidate does not contain a Zig candidate installation"
    mkdir -p "$work_dir" || die "cannot create $work_dir"
    verify_payload "$candidate" || die "candidate payload does not match ZIG_CANDIDATE_PAYLOAD_SHA256"
    launch "$candidate/bin/zig" "$candidate/lib/zig" "$@"
fi

sums_file="$toolchain_dir/SHA256SUMS"
[ -f "$sums_file" ] || die "missing $sums_file"
expected=$(awk -v n="$archive" '$2 == n { print $1; exit }' "$sums_file")
case "$expected" in
    ''|*[!0-9a-f]*) die "no valid sha256 for $archive in $sums_file" ;;
esac
[ "${#expected}" -eq 64 ] || die "no valid sha256 for $archive in $sums_file"

target="$work_dir/$host-$expected"
lock_dir="$target.lock"
archive_path="$toolchain_dir/$archive"
[ -f "$archive_path" ] || die "missing bundled compiler archive: $archive_path"

actual=$(sha256_file "$archive_path" | awk '{ print $1 }')
[ "$actual" = "$expected" ] || die "sha256 mismatch for $archive: expected $expected, got $actual"

mkdir -p "$work_dir" || die "cannot create $work_dir"

if [ -e "$target" ]; then
    verify_tree "$target" || die "$target is missing, incomplete, or does not match $version; remove it and retry"
else
    acquire_lock
    if [ -e "$target" ]; then
        verify_tree "$target" || die "$target is missing, incomplete, or does not match $version; remove it and retry"
    else
        attempt=0
        while :; do
            tmp_dir="$work_dir/.extract-$host.$$.$attempt"
            if mkdir "$tmp_dir" 2>/dev/null; then
                break
            fi
            attempt=$((attempt + 1))
            [ "$attempt" -le 100 ] || die "cannot create a unique extraction directory under $work_dir"
        done

        tar -xJf "$archive_path" -C "$tmp_dir" || die "cannot extract $archive_path"
        extracted="$tmp_dir/$archive_root"
        has_payload "$extracted" || die "$archive does not contain bin/zig and lib/zig/std/std.zig"
        verify_payload "$extracted" || die "extracted payload does not match $archive"
        printf '%s %s\n' "$version" "$expected" > "$extracted/.zig-toolchain" || die "cannot write extraction marker"
        [ -e "$target" ] && die "$target appeared during extraction; remove it and retry"
        mv "$extracted" "$target" || die "cannot move extracted toolchain into place"
        rmdir "$tmp_dir" 2>/dev/null || :
        tmp_dir=
    fi
    release_lock
fi

launch "$target/bin/zig" "$target/lib/zig" "$@"
