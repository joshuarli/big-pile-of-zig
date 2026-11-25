#!/bin/sh
set -eu

version=0.17.1

die() {
    printf 'zig: %s\n' "$*" >&2
    exit 1
}

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd -P) || die "cannot resolve launcher directory"
repo_root=$script_dir
[ -f "$repo_root/toolchain/manifest.json" ] || die "launcher must be run by path from its repository (no toolchain/manifest.json next to $0)"

toolchain_dir="$repo_root/toolchain"
work_dir="$repo_root/.work/toolchain"

os=$(uname -s) || die "cannot detect operating system"
arch=$(uname -m) || die "cannot detect machine architecture"

case "$os:$arch" in
    Darwin:arm64|Darwin:aarch64)
        host=darwin-arm64
        archive=zig-aarch64-macos-$version.tar.xz
        archive_root=zig-aarch64-macos-$version
        ;;
    Linux:x86_64|Linux:amd64)
        host=linux-x86_64
        archive=zig-x86_64-linux-$version.tar.xz
        archive_root=zig-x86_64-linux-$version
        ;;
    Linux:aarch64|Linux:arm64)
        host=linux-aarch64
        archive=zig-aarch64-linux-$version.tar.xz
        archive_root=zig-aarch64-linux-$version
        ;;
    *)
        die "unsupported host: $os $arch (supported: Darwin arm64, Linux x86_64, Linux aarch64)"
        ;;
esac

for tool in mkdir mv rm sleep tar awk; do
    command -v "$tool" >/dev/null 2>&1 || die "missing required tool: $tool"
done

if command -v shasum >/dev/null 2>&1; then
    sha256_file() { shasum -a 256 "$1"; }
elif command -v sha256sum >/dev/null 2>&1; then
    sha256_file() { sha256sum "$1"; }
else
    die "need shasum -a 256 or sha256sum to verify the bundled archive"
fi

sums_file="$toolchain_dir/SHA256SUMS"
[ -f "$sums_file" ] || die "missing $sums_file"
expected=$(awk -v n="$archive" '$2 == n { print $1; exit }' "$sums_file")
case "$expected" in
    ''|*[!0-9a-f]*) die "no valid sha256 for $archive in $sums_file" ;;
esac
[ "${#expected}" -eq 64 ] || die "no valid sha256 for $archive in $sums_file"

archive_path="$toolchain_dir/$archive"
[ -f "$archive_path" ] || die "missing bundled compiler archive: $archive_path"

actual=$(sha256_file "$archive_path" | awk '{ print $1 }')
[ "$actual" = "$expected" ] || die "sha256 mismatch for $archive: expected $expected, got $actual"

key_file="$toolchain_dir/zig.minisign.pub"
if command -v minisign >/dev/null 2>&1; then
    [ -f "$key_file" ] || die "minisign is installed but $key_file is missing"
    minisign -V -m "$archive_path" -x "$archive_path.minisig" -p "$key_file" >/dev/null 2>&1 ||
        die "minisign verification failed for $archive"
fi

has_payload() {
    [ -x "$1/zig" ] && [ -f "$1/lib/std/std.zig" ]
}

verify_tree() {
    has_payload "$1" || return 1
    [ -f "$1/.zig-toolchain" ] || return 1
    IFS=' ' read -r marker_version marker_hash < "$1/.zig-toolchain" || return 1
    [ "$marker_version" = "$version" ] && [ "$marker_hash" = "$expected" ]
}

target="$work_dir/$host-$version"
lock_dir="$work_dir/$host-$version.lock"
lock_held=0
tmp_dir=

release_lock() {
    [ "$lock_held" = 1 ] || return 0
    rm -f "$lock_dir/pid" 2>/dev/null || :
    rmdir "$lock_dir" 2>/dev/null || :
    lock_held=0
}

cleanup() {
    status=$?
    trap - 0 1 2 3 15
    release_lock
    [ -z "$tmp_dir" ] || rm -rf "$tmp_dir" 2>/dev/null || :
    exit "$status"
}
trap cleanup 0 1 2 3 15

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
        has_payload "$extracted" || die "$archive does not contain zig and lib/std/std.zig"
        printf '%s %s\n' "$version" "$expected" > "$extracted/.zig-toolchain" || die "cannot write extraction marker"
        [ -e "$target" ] && die "$target appeared during extraction; remove it and retry"
        mv "$extracted" "$target" || die "cannot move extracted toolchain into place"
        rmdir "$tmp_dir" 2>/dev/null || :
        tmp_dir=
    fi
    release_lock
fi

zig_exe="$target/zig"
reported=$("$zig_exe" version 2>/dev/null) || die "cannot execute bundled compiler at $zig_exe"
[ "$reported" = "$version" ] || die "$zig_exe reports version '$reported', expected '$version'"

ZIG_LIB_DIR="$target/lib"
export ZIG_LIB_DIR
ZIG_EXE="$zig_exe"
export ZIG_EXE
exec "$zig_exe" "$@"
